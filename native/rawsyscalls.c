// Libraries that do without the C library: Go's runtime (WireGuard's libwg-go, gomobile's libgojni) makes Linux system
// calls itself, with `svc #0`, and keeps its current goroutine in a slot of the thread block, [TPIDR_EL0 + 16]
// (bionic's TLS_SLOT_APP). Neither goes through an import the loader could bind, so both instructions are rewritten as
// such a library loads, each to a branch to a thunk of its own after the library's image (docs/internals/native.md
// "Libraries that make their own system calls"):
// - `mrs xN, tpidr_el0` reads a block of this thread's, made at its first use (macOS and arm64 Linux), not the
//   read-only page other libraries see, which all their threads share.
// - `svc #0` (macOS) keeps every register but x0, as the kernel does, and runs linux_syscall on a stack of ours: a
//   goroutine's has a few hundred bytes left. macOS would take another call's number from x16, or end the process.
// - On Linux the kernel answers most system calls itself, except `dup3` over 1 or 2 (skipped here as in
//   bionic_common.c's `bionic_keeps_output`) and, when the Linux main-thread TID swap is active, TID-bearing calls,
//   PI `futex` operations, and `/proc` `openat`/`readlinkat` dispatched through `raw_linux_svc` / `raw_linux_dispatch`.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "elfloader.h"

#ifdef __aarch64__
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#ifndef __APPLE__
#include <signal.h>
#include <sys/wait.h>
#endif
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <libproc.h>
#include <os/lock.h>
#include <os/os_sync_wait_on_address.h>
#endif

// ---------------------------------------------------------------- a thread's block
// What the code's thread pointer points at (tp). The offsets are the assembly's too.
typedef struct {
  uint64_t below[16];  // bionic's slots from -1 down
  uint64_t slot[32];   // tp: TLS_SLOT_APP is 2, TLS_SLOT_STACK_GUARD 5
  uint64_t x[16];      // 256: x0 to x15 at the system call
  uint64_t x19, x30, nzcv, sp, stack, back;  // 384; stack: where linux_syscall's begins, back: the thunk's end
  uint64_t in_call, pad;  // in raw_syscall (`back` says where) or Linux raw_linux_svc; a signal handler leaving an outer call via longjmp leaves in_call at 1 so later raw calls on that thread run on the caller's stack
  __uint128_t q[32];   // 448
} Block;
#define TP_OFFSET 128
_Static_assert(offsetof(Block, slot) == TP_OFFSET && offsetof(Block, x) - TP_OFFSET == 256 && offsetof(Block, x19) - TP_OFFSET == 384
               && offsetof(Block, stack) - TP_OFFSET == 416 && offsetof(Block, back) - TP_OFFSET == 424
               && offsetof(Block, in_call) - TP_OFFSET == 432 && offsetof(Block, q) - TP_OFFSET == 448 && sizeof(Block) == 1088, "raw_enter's offsets");

enum { GUARD = 16384, STACK = 128 * 1024 };  // sendfile's shim alone has a 16 KB buffer; only touched pages cost

static pthread_key_t key;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int usable;         // the thunks can find the block
#ifndef __APPLE__
__attribute__((visibility("hidden"))) int raw_own_pid;  // raw_linux_svc's
__attribute__((visibility("hidden"))) uint64_t raw_tp_offset;  // byte offset of thread's Block* from tpidr_el0
#endif
static unsigned tp_slot;   // in units of 8 bytes from the host's thread pointer
static uintptr_t host_tp(void) {
  uintptr_t t;
#ifdef __APPLE__
  __asm__("mrs %0, tpidrro_el0" : "=r"(t));
  return t & ~(uintptr_t)7;
#else
  __asm__("mrs %0, tpidr_el0" : "=r"(t));
  return t;
#endif
}

static void block_free(void *tp) {
#ifndef __APPLE__
  ((void **)host_tp())[tp_slot] = NULL;
#endif
  munmap((char *)tp - TP_OFFSET + sizeof(Block) - STACK - GUARD, STACK + GUARD);
}

static void init(void) {
  if (pthread_key_create(&key, block_free)) return;
#ifdef __APPLE__
  // libpthread keeps the values in an array at the thread pointer (Go relies on it on macOS too). Asked, not assumed.
  static char probe;
  tp_slot = (unsigned)key;
  if (key >= 4096 || pthread_setspecific(key, &probe)) return;
  usable = ((void **)host_tp())[key] == &probe;
  pthread_setspecific(key, NULL);
#else
  // librawslot.so (native/linux/rawslot.c), beside this library.
  Dl_info here;
  char path[1024];
  const char *slash = dladdr((void *)init, &here) && here.dli_fname ? strrchr(here.dli_fname, '/') : NULL;
  if (!slash || snprintf(path, sizeof path, "%.*s/librawslot.so", (int)(slash - here.dli_fname), here.dli_fname) >= (int)sizeof path) return;
  void *lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  void **(*slot)(void) = lib ? (void **(*)(void))dlsym(lib, "apksim_raw_slot") : NULL;
  if (!slot) return;
  raw_own_pid = getpid();
  intptr_t off = (intptr_t)slot() - (intptr_t)host_tp();
  tp_slot = (unsigned)(off / 8);
  raw_tp_offset = (uint64_t)off;
  usable = off >= 0 && off % 8 == 0 && off / 8 < 4096;
#endif
}

// This thread's pointer, as rewritten code sees it. Also what tlsdesc_resolve_c counts its offsets from.
__attribute__((visibility("hidden"))) uintptr_t raw_thread_pointer(void) {
  void *tp = pthread_getspecific(key);
  if (tp) return (uintptr_t)tp;
  int saved = errno;
  char *p = mmap(NULL, GUARD + STACK, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  Block *b = (Block *)(p + GUARD + STACK - sizeof(Block));
  tp = b->slot;
  if (p == MAP_FAILED || mprotect(p, GUARD, PROT_NONE) || pthread_setspecific(key, tp)) {
    fprintf(stderr, "[apksim] no memory for a thread of a library that makes its own system calls\n");
    abort();
  }
#ifndef __APPLE__
  ((void **)host_tp())[tp_slot] = tp;
#endif
  b->slot[5] = elf_stack_guard();
  b->stack = (uint64_t)b & ~15ull;
  errno = saved;
  return (uintptr_t)tp;
}

#ifdef __APPLE__
#define SYM(x) "_" #x
#define ELF_FUNCTION(x) ""
#else
#define SYM(x) #x
#define ELF_FUNCTION(x) ".type " #x ", %function\n"
#endif
#define SAVE_Q(op, base) \
  "  " op " q0, q1, [" base ", #0]\n  " op " q2, q3, [" base ", #32]\n  " op " q4, q5, [" base ", #64]\n  " op " q6, q7, [" base ", #96]\n" \
  "  " op " q8, q9, [" base ", #128]\n  " op " q10, q11, [" base ", #160]\n  " op " q12, q13, [" base ", #192]\n  " op " q14, q15, [" base ", #224]\n" \
  "  " op " q16, q17, [" base ", #256]\n  " op " q18, q19, [" base ", #288]\n  " op " q20, q21, [" base ", #320]\n  " op " q22, q23, [" base ", #352]\n" \
  "  " op " q24, q25, [" base ", #384]\n  " op " q26, q27, [" base ", #416]\n  " op " q28, q29, [" base ", #448]\n  " op " q30, q31, [" base ", #480]\n"

// A thunk on a thread without a block yet (x30 is the thunk's; the code's is on the stack): makes one, keeping every
// register. On the code's own stack: a thread comes to such a library from C, whose stack has the room.
void raw_first_use(void);
__asm__(".text\n.globl " SYM(raw_first_use) "\n" ELF_FUNCTION(raw_first_use) ".p2align 2\n" SYM(raw_first_use) ":\n"
    "  stp x29, x30, [sp, #-176]!\n  mov x29, sp\n"
    "  stp x0, x1, [sp, #16]\n  stp x2, x3, [sp, #32]\n  stp x4, x5, [sp, #48]\n  stp x6, x7, [sp, #64]\n"
    "  stp x8, x9, [sp, #80]\n  stp x10, x11, [sp, #96]\n  stp x12, x13, [sp, #112]\n  stp x14, x15, [sp, #128]\n"
    "  mrs x9, nzcv\n  stp x16, x17, [sp, #144]\n  str x9, [sp, #160]\n  sub sp, sp, #512\n" SAVE_Q("stp", "sp")
    "  bl " SYM(raw_thread_pointer) "\n" SAVE_Q("ldp", "sp") "  add sp, sp, #512\n"
    "  ldr x9, [sp, #160]\n  msr nzcv, x9\n  ldp x16, x17, [sp, #144]\n"
    "  ldp x14, x15, [sp, #128]\n  ldp x12, x13, [sp, #112]\n  ldp x10, x11, [sp, #96]\n  ldp x8, x9, [sp, #80]\n"
    "  ldp x6, x7, [sp, #64]\n  ldp x4, x5, [sp, #48]\n  ldp x2, x3, [sp, #32]\n  ldp x0, x1, [sp, #16]\n"
    "  ldp x29, x30, [sp], #176\n  ret\n");

#ifdef __APPLE__
// A system call: x16 is the thread's block, the code's x16 and x17 are on its stack. Goes back to the thunk's end.
void raw_enter(void);
__asm__(".text\n.p2align 2\n_raw_enter:\n"
    "  stp x0, x1, [x16, #256]\n  stp x2, x3, [x16, #272]\n  stp x4, x5, [x16, #288]\n  stp x6, x7, [x16, #304]\n"
    "  stp x8, x9, [x16, #320]\n  stp x10, x11, [x16, #336]\n  stp x12, x13, [x16, #352]\n  stp x14, x15, [x16, #368]\n"
    "  stp x19, x30, [x16, #384]\n  mrs x17, nzcv\n  mov x0, sp\n  stp x17, x0, [x16, #400]\n"
    "  add x17, x16, #448\n" SAVE_Q("stp", "x17")
    "  mov x19, x16\n  ldr x0, [x16, #416]\n  mov sp, x0\n  mov x0, x16\n  bl _raw_syscall\n  mov x16, x19\n"
    "  add x17, x16, #448\n" SAVE_Q("ldp", "x17")
    "  ldp x17, x0, [x16, #400]\n  msr nzcv, x17\n  mov sp, x0\n  ldp x19, x30, [x16, #384]\n"
    "  ldp x14, x15, [x16, #368]\n  ldp x12, x13, [x16, #352]\n  ldp x10, x11, [x16, #336]\n  ldp x8, x9, [x16, #320]\n"
    "  ldp x6, x7, [x16, #304]\n  ldp x4, x5, [x16, #288]\n  ldp x2, x3, [x16, #272]\n  ldp x0, x1, [x16, #256]\n"
    "  ldr x17, [x16, #424]\n  br x17\n");

__attribute__((visibility("hidden"), used)) void raw_syscall(uint64_t *tp) {
  uint64_t *x = tp + 256 / 8;
  // A system call reports in x0 alone. Android's errno first: asking for it brings the host's up to date with it.
  int android_saved = *bionic_errno_location(), saved = errno;
  tp[432 / 8] = 1;
#ifdef APKSIM_ART_BRIDGE
  extern int art_raw_syscall(long n, long *x, uintptr_t sp);  // artbridge.c
  if (!art_raw_syscall((long)x[8], (long *)x, (uintptr_t)tp[408 / 8]))
#endif
  x[0] = (uint64_t)linux_syscall((long)x[8], (long)x[0], (long)x[1], (long)x[2], (long)x[3], (long)x[4], (long)x[5]);
#ifdef APKSIM_ART_BRIDGE
  extern void art_raw_done(void);
  art_raw_done();
#endif
  tp[432 / 8] = 0;
  bionic_errno_restore(saved, android_saved);
}

// When the calling thread is inside a raw svc #0 syscall, returns the instruction immediately after svc #0 in the
// module (decoded from the thunk's return branch) and optionally its saved LR; else 0.
uintptr_t raw_caller_pc(uintptr_t *lr_out) {
  if (!usable) return 0;  // no library with an svc yet: the key is not made, and 0 is another owner's
  uint64_t *tp = pthread_getspecific(key);
  if (!tp || !tp[432 / 8]) return 0;
  if (lr_out) *lr_out = (uintptr_t)tp[392 / 8];
  const uint32_t *back = (const uint32_t *)(uintptr_t)tp[424 / 8];
  if (!back) return 0;
  uint32_t br = back[1];
  if ((br & 0xfc000000u) != 0x14000000u) return 0;
  int32_t imm = (int32_t)(br << 6) >> 6;
  return (uintptr_t)(back + 1 + imm);
}
#endif

#ifndef __APPLE__
static inline long linux_raw_svc6(long n, long a, long b, long c, long d, long e, long f) {
  register long x8 __asm__("x8") = n;
  register long x0 __asm__("x0") = a;
  register long x1 __asm__("x1") = b;
  register long x2 __asm__("x2") = c;
  register long x3 __asm__("x3") = d;
  register long x4 __asm__("x4") = e;
  register long x5 __asm__("x5") = f;
  __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5) : "memory", "cc");
  return x0;
}

static long proc_openat(uint64_t *x) {
  int fd = openat((int)x[0], (const char *)x[1], (int)x[2], (mode_t)x[3]);
  return fd < 0 ? -errno : fd;
}
static long proc_readlinkat(uint64_t *x) {
  return bionic_proc_readlinkat((int)x[0], (const char *)x[1], (char *)x[2], (size_t)x[3]);
}
long raw_call_on(uint64_t *x, uint64_t stack, long (*fn)(uint64_t *));
__asm__(".text\n.globl raw_call_on\n.hidden raw_call_on\n.type raw_call_on, %function\n.p2align 2\nraw_call_on:\n"
    "  stp x29, x30, [sp, #-16]!\n  mov x29, sp\n  mov sp, x1\n  blr x2\n  mov sp, x29\n  ldp x29, x30, [sp], #16\n  ret\n");
// These two have some 20 KB of paths on the stack, more than many an alternate signal stack. A handler's call, which
// stays on the stack it is on (raw_linux_svc), runs them on the lower part of the thread's block's, kept for this: with
// every signal blocked meanwhile there is one at a time. A handler without SA_ONSTACK that interrupted a raw call is on the
// block's stack itself, maybe down to that part, and goes on below its own frames.
enum { PROC_STACK = 48 * 1024 };
static long proc_call(uint64_t *x, long (*fn)(uint64_t *)) {
  uint64_t all = ~0ull, before, low = raw_thread_pointer() - TP_OFFSET + sizeof(Block) - STACK;
  if ((uint64_t)x - low < STACK) return fn(x);
  linux_raw_svc6(135 /* rt_sigprocmask */, SIG_SETMASK, (long)&all, (long)&before, 8, 0, 0);
  long r = raw_call_on(x, (low + PROC_STACK) & ~15ull, fn);
  linux_raw_svc6(135, SIG_SETMASK, (long)&before, 0, 8, 0, 0);
  return r;
}

// Handles intercepted arm64 Linux raw syscalls on a stack-allocated register frame (x[0..15]) without touching
// errno or other registers: dup3 (24, keeps 1/2), fcntl F_SETOWN_EX/F_GETOWN_EX (25), /proc openat/readlinkat
// (56, 78), PI futex (98, bionic_linux_futex), timer_create (107), a thread's CPU clock in clock_gettime, clock_getres and
// clock_nanosleep (113-115), ptrace (117), waitid and wait4 (95, 260), perf_event_open (241), and TID-bearing syscalls
// (gettid, set_tid_address, tkill, tgkill, rt_tgsigqueueinfo, sched_*, setpriority/getpriority, ioprio_*). Reentrant
// across signal handlers on the same thread. In a forked child as well (devicepaths.c, apksim_main_thread).
__attribute__((visibility("hidden"), used)) void raw_linux_dispatch(uint64_t *x) {
  int saved = errno;
  long n = (long)x[8];
  pid_t cur_pid = (pid_t)linux_raw_svc6(172, 0, 0, 0, 0, 0, 0);
  int swap_on = bionic_tid_swap(raw_own_pid) != raw_own_pid;
  long r;
  switch (n) {
    case 24:  // dup3
      if (cur_pid == raw_own_pid && bionic_keeps_output((int)x[0], (int)x[1])) r = (long)(int)x[1];
      else r = linux_raw_svc6(24, (long)x[0], (long)x[1], (long)x[2], 0, 0, 0);
      break;
    case 25: {  // fcntl (F_SETOWN_EX / F_GETOWN_EX)
      int cmd = (int)x[1];
      if (cmd == F_SETOWN_EX && x[2]) {
        const struct f_owner_ex *ex = (const struct f_owner_ex *)x[2];
        if (ex->type == F_OWNER_TID && ex->pid > 0) {
          struct f_owner_ex copy = *ex;
          copy.pid = bionic_tid_swap(copy.pid);
          r = linux_raw_svc6(25, (long)x[0], (long)cmd, (long)&copy, 0, 0, 0);
          break;
        }
      }
      r = linux_raw_svc6(25, (long)x[0], (long)x[1], (long)x[2], 0, 0, 0);
      if (r == 0 && cmd == F_GETOWN_EX && x[2]) {
        struct f_owner_ex *ex = (struct f_owner_ex *)x[2];
        if (ex->type == F_OWNER_TID && ex->pid > 0) ex->pid = bionic_tid_swap(ex->pid);
      }
      break;
    }
    case 56:  // openat
      if (swap_on && bionic_is_proc_path((int)x[0], (const char *)x[1])) {
        r = proc_call(x, proc_openat);
      } else {
        r = linux_raw_svc6(56, (long)x[0], (long)x[1], (long)x[2], (long)x[3], 0, 0);
      }
      break;
    case 78:  // readlinkat
      if (swap_on && bionic_is_proc_path((int)x[0], (const char *)x[1])) {
        r = proc_call(x, proc_readlinkat);
      } else {
        r = linux_raw_svc6(78, (long)x[0], (long)x[1], (long)x[2], (long)x[3], 0, 0);
      }
      break;
    case 95:  // waitid
      r = linux_raw_svc6(95, (long)x[0], (int)x[0] == P_PID ? bionic_tid_swap((pid_t)x[1]) : (long)x[1], (long)x[2], (long)x[3], (long)x[4], 0);
      if (!r && x[2]) ((siginfo_t *)x[2])->si_pid = bionic_tid_swap(((siginfo_t *)x[2])->si_pid);
      break;
    case 260:  // wait4
      r = linux_raw_svc6(260, bionic_tid_swap((pid_t)x[0]), (long)x[1], (long)x[2], (long)x[3], 0, 0);
      r = bionic_tid_swap((pid_t)r);
      break;
    case 117:  // ptrace
      r = bionic_ptrace_is_ignored((int)x[0]) ? 0 : linux_raw_svc6(117, (long)x[0], bionic_tid_swap((pid_t)x[1]), (long)x[2], (long)x[3], 0, 0);
      break;
    case 113: case 114: case 115:  // clock_gettime, clock_getres, clock_nanosleep (only with a thread's CPU clock)
      r = linux_raw_svc6(n, bionic_clock_swap((int)x[0]), (long)x[1], (long)x[2], (long)x[3], 0, 0);
      break;
    case 98:  // futex (only the PI operations reach here)
      if (!bionic_linux_futex((uint32_t *)x[0], (int)x[1], (uint32_t)x[2], (const void *)x[3], (uint32_t *)x[4], (uint32_t)x[5], &r)) {
        r = linux_raw_svc6(98, (long)x[0], (long)x[1], (long)x[2], (long)x[3], (long)x[4], (long)x[5]);
      }
      break;
    case 107: {  // timer_create
      const struct sigevent *sev = (const struct sigevent *)x[1];
      long clock = bionic_clock_swap((int)x[0]);
      if (sev && sev->sigev_notify == SIGEV_THREAD_ID && sev->_sigev_un._tid > 0) {
        struct sigevent copy = *sev;
        copy._sigev_un._tid = bionic_tid_swap(copy._sigev_un._tid);
        r = linux_raw_svc6(107, clock, (long)&copy, (long)x[2], 0, 0, 0);
      } else {
        r = linux_raw_svc6(107, clock, (long)x[1], (long)x[2], 0, 0, 0);
      }
      break;
    }
    case 178:  // gettid
      r = linux_raw_svc6(178, 0, 0, 0, 0, 0, 0);
      if (r > 0) r = bionic_tid_swap((pid_t)r);
      break;
    case 96:  // set_tid_address
      r = linux_raw_svc6(96, (long)x[0], 0, 0, 0, 0, 0);
      if (r > 0) r = bionic_tid_swap((pid_t)r);
      break;
    case 130:  // tkill
      r = linux_raw_svc6(130, (pid_t)x[0] > 0 ? bionic_tid_swap((pid_t)x[0]) : (long)x[0], (long)x[1], 0, 0, 0, 0);
      break;
    case 131:  // tgkill
      r = linux_raw_svc6(131, (long)x[0], bionic_tid_swap((pid_t)x[1]), (long)x[2], 0, 0, 0);
      break;
    case 240:  // rt_tgsigqueueinfo
      r = linux_raw_svc6(240, (long)x[0], bionic_tid_swap((pid_t)x[1]), (long)x[2], (long)x[3], 0, 0);
      break;
    case 241: {  // perf_event_open
      long pid = (!(x[4] & 4 /* PERF_FLAG_PID_CGROUP */) && (pid_t)x[1] > 0) ? bionic_tid_swap((pid_t)x[1]) : (long)x[1];
      r = linux_raw_svc6(241, (long)x[0], pid, (long)x[2], (long)x[3], (long)x[4], 0);
      break;
    }
    case 118: case 119: case 120: case 121: case 122: case 123: case 127: case 274: case 275: {
      // sched_{setparam,setscheduler,getscheduler,getparam,setaffinity,getaffinity,rr_get_interval,setattr,getattr}
      long pid = (pid_t)x[0] > 0 ? bionic_tid_swap((pid_t)x[0]) : (long)x[0];
      r = linux_raw_svc6(n, pid, (long)x[1], (long)x[2], (long)x[3], (long)x[4], (long)x[5]);
      break;
    }
    case 140: case 141: {  // setpriority, getpriority
      long who = ((int)x[0] == 0 /* PRIO_PROCESS */ && (pid_t)x[1] > 0) ? bionic_tid_swap((pid_t)x[1]) : (long)x[1];
      r = linux_raw_svc6(n, (long)x[0], who, (long)x[2], 0, 0, 0);
      break;
    }
    case 30: case 31: {  // ioprio_set, ioprio_get
      long who = ((int)x[0] == 1 /* IOPRIO_WHO_PROCESS */ && (pid_t)x[1] > 0) ? bionic_tid_swap((pid_t)x[1]) : (long)x[1];
      r = linux_raw_svc6(n, (long)x[0], who, (long)x[2], 0, 0, 0);
      break;
    }
    default:
      r = linux_raw_svc6(n, (long)x[0], (long)x[1], (long)x[2], (long)x[3], (long)x[4], (long)x[5]);
      break;
  }
  x[0] = (uint64_t)r;
  errno = saved;
}

// Fast-path filter for raw syscalls on arm64 Linux. Non-intercepted calls return straight to x17 (the original svc #0)
// without touching stack, other registers, or NZCV. Intercepted calls allocate a 688-byte register frame on the
// thread's Block stack (outer call, marking Block.in_call = 1 before switching sp and clearing it after restoring sp)
// or directly below the current sp (nested call from a signal handler while Block.in_call != 0), preserving every
// register and NZCV, then return to x17 + 12 (answered). A handler on the thread's alternate signal stack stays there too
// (sigaltstack, 132, says whether it is): once sp is elsewhere the kernel takes that stack for free, and starts the next
// SA_ONSTACK handler at its top, over the frames of the one that is making the call.
void raw_linux_svc(void);
__asm__(".text\n.globl raw_linux_svc\n.hidden raw_linux_svc\n.type raw_linux_svc, %function\n.p2align 2\nraw_linux_svc:\n"
    "  sub x16, x8, #24\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #25\n  cbnz x16, 2f\n"
    "  sub w16, w1, #15\n  lsr w16, w16, #1\n  cbz w16, .Lraw_linux_enter\n"
    "  br x17\n"
    "2:\n"
    "  sub x16, x8, #98\n  cbnz x16, 1f\n"
    "  and x16, x1, #0x7f\n"
    "  sub x16, x16, #6\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #3\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  br x17\n"
    "1:\n"
    "  sub x16, x8, #113\n  cbz x16, 3f\n"  // a clock: one thread's CPU time, below 0 with bit 2
    "  sub x16, x16, #1\n  cbz x16, 3f\n"
    "  sub x16, x16, #1\n  cbnz x16, 4f\n"
    "3:\n"
    "  tbz w0, #31, 5f\n  tbnz w0, #2, .Lraw_linux_enter\n"
    "5:\n"
    "  br x17\n"
    "4:\n"
    "  sub x16, x8, #56\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #78\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #107\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #178\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #130\n  lsr x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #95\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #96\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #260\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #117\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #127\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #140\n  lsr x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #30\n  lsr x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #240\n  lsr x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  sub x16, x8, #274\n  lsr x16, x16, #1\n  cbz x16, .Lraw_linux_enter\n"
    "  br x17\n"
    ".Lraw_linux_enter:\n"
    "  stp x17, x0, [sp, #-16]!\n"
    ".Lraw_linux_retry:\n"
    "  mrs x16, tpidr_el0\n"
    "  adrp x17, raw_tp_offset\n"
    "  ldr x17, [x17, :lo12:raw_tp_offset]\n"
    "  ldr x16, [x16, x17]\n"
    "  cbnz x16, .Lraw_linux_have_block\n"
    "  ldr x0, [sp, #8]\n"
    "  str x30, [sp, #-16]!\n"
    "  bl raw_first_use\n"
    "  ldr x30, [sp], #16\n"
    "  b .Lraw_linux_retry\n"
    ".Lraw_linux_have_block:\n"
    "  ldr x17, [x16, #432]\n"
    "  cbnz x17, .Lraw_linux_nested\n"
    "  sub sp, sp, #48\n  stp x1, x8, [sp]\n"
    "  mov x0, #0\n  add x1, sp, #16\n  mov x8, #132\n  svc #0\n"
    "  ldr w17, [sp, #24]\n  ldp x1, x8, [sp]\n  add sp, sp, #48\n"
    "  tbnz w17, #0, .Lraw_linux_nested\n"
    "  mov x17, #1\n"
    "  str x17, [x16, #432]\n"
    "  ldr x0, [x16, #416]\n"
    "  sub x0, x0, #688\n"
    "  mov x17, sp\n"
    "  mov sp, x0\n"
    "  str x16, [sp, #168]\n"
    "  ldp x16, x0, [x17]\n"
    "  add x16, x16, #12\n"
    "  add x17, x17, #16\n"
    "  b .Lraw_linux_save\n"
    ".Lraw_linux_nested:\n"
    "  ldp x16, x0, [sp], #16\n"
    "  add x16, x16, #12\n"
    "  mov x17, sp\n"
    "  sub sp, sp, #688\n"
    "  str xzr, [sp, #168]\n"
    ".Lraw_linux_save:\n"
    "  stp x0, x1, [sp, #0]\n  stp x2, x3, [sp, #16]\n  stp x4, x5, [sp, #32]\n  stp x6, x7, [sp, #48]\n"
    "  stp x8, x9, [sp, #64]\n  stp x10, x11, [sp, #80]\n  stp x12, x13, [sp, #96]\n  stp x14, x15, [sp, #112]\n"
    "  stp x19, x30, [sp, #128]\n"
    "  mrs x0, nzcv\n"
    "  stp x0, x17, [sp, #144]\n"
    "  str x16, [sp, #160]\n"
    "  add x17, sp, #176\n" SAVE_Q("stp", "x17")
    "  mov x0, sp\n"
    "  bl raw_linux_dispatch\n"
    "  add x17, sp, #176\n" SAVE_Q("ldp", "x17")
    "  ldp x19, x30, [sp, #128]\n"
    "  ldp x14, x15, [sp, #112]\n  ldp x12, x13, [sp, #96]\n  ldp x10, x11, [sp, #80]\n  ldp x8, x9, [sp, #64]\n"
    "  ldp x6, x7, [sp, #48]\n  ldp x4, x5, [sp, #32]\n  ldp x2, x3, [sp, #16]\n"
    "  ldr x16, [sp, #144]\n"
    "  msr nzcv, x16\n"
    "  ldr x16, [sp, #168]\n"
    "  cbz x16, .Lraw_linux_ret_nested\n"
    "  ldr x17, [sp, #152]\n"
    "  mov x0, sp\n"
    "  mov sp, x17\n"
    "  ldr x17, [x0, #160]\n"
    "  ldp x0, x1, [x0, #0]\n"
    "  str xzr, [x16, #432]\n"
    "  br x17\n"
    ".Lraw_linux_ret_nested:\n"
    "  ldr x17, [sp, #160]\n"
    "  ldp x0, x1, [sp, #0]\n"
    "  add sp, sp, #688\n"
    "  br x17\n");
#endif

// ---------------------------------------------------------------- rewriting a library
enum { THUNK = 20 };  // instructions, the two addresses at the end included
static int is_svc(uint32_t i) { return i == 0xd4000001; }
static int is_mrs(uint32_t i) { return (i & 0xffffffe0) == 0xd53bd040; }
static int is_ctr(uint32_t i) { return (i & 0xffffffe0) == 0xd53b0020; }

// How much room the thunks of code with these instructions take. A library that makes no system call of its own needs
// none: its thread pointer is for the stack guard, and stays the shared page (patch_thread_pointer).
// cache_types: reads of CTR_EL0 (raw_patch_cache_type), counted in the same pass over the code.
void raw_count(const uint8_t *code, size_t size, int *calls, int *reads, int *cache_types) {
  const uint32_t *c = (const uint32_t *)code;
  for (size_t i = 0; i < size / 4; i++) *calls += is_svc(c[i]), *reads += is_mrs(c[i]), *cache_types += is_ctr(c[i]);
}

#ifdef __APPLE__
// The cache line sizes, CTR_EL0: compiler-rt's __clear_cache reads them, so any library that writes code at run time
// has this instruction (Dart's JIT in a debug Flutter engine, libffi), and Linux lets it. macOS ends the process with
// SIGILL. `mrs xN, ctr_el0` becomes `mov xN, #0x0004000400040004`: lines of 64 bytes, which is 16 words as the register
// counts them, for both caches, and neither IDC nor DIC, so that both are cleaned. The `dc cvau` and `ic ivau` that
// follow work here. (A library that exports __clear_cache has that function replaced: patch_clear_cache.)
void raw_patch_cache_type(uint8_t *start, size_t size) {
  uint32_t *code = (uint32_t *)start;
  for (size_t i = 0; i < size / 4; i++) {
    if (is_ctr(code[i])) code[i] = 0xb20e83e0 | (code[i] & 0x1f);
  }
}
#endif
size_t raw_thunks_size(int calls, int reads) { return (size_t)(calls + reads) * THUNK * 4; }

// Offsets are in instructions.
static uint32_t branch(const uint32_t *from, const uint32_t *to) { return 0x14000000u | ((uint32_t)(to - from) & 0x3ffffff); }
static uint32_t load_literal(int reg, int distance) { return 0x58000000u | (uint32_t)distance << 5 | (uint32_t)reg; }
static uint32_t cbz(int reg, int distance) { return 0xb4000000u | (uint32_t)distance << 5 | (uint32_t)reg; }

// xN = this thread's block, or 0.
static uint32_t *emit_block(uint32_t *t, int n) {
#ifdef __APPLE__
  *t++ = 0xd53bd060u | (uint32_t)n;                               // mrs xN, tpidrro_el0
  *t++ = 0x927df000u | (uint32_t)n << 5 | (uint32_t)n;            // and xN, xN, #~7
#else
  *t++ = 0xd53bd040u | (uint32_t)n;                               // mrs xN, tpidr_el0
#endif
  *t++ = 0xf9400000u | tp_slot << 10 | (uint32_t)n << 5 | (uint32_t)n;  // ldr xN, [xN, #tp_slot * 8]
  return t;
}

// The thunk's slow path: raw_first_use, then the thunk again from `retry`.
static uint32_t *emit_first_use(uint32_t *t, const uint32_t *retry, const uint32_t *literal) {
  *t++ = 0xf81f0ffeu;                                             // str x30, [sp, #-16]!
  *t = load_literal(30, (int)(literal - t)), t++;
  *t++ = 0xd63f03c0u;                                             // blr x30
  *t++ = 0xf84107feu;                                             // ldr x30, [sp], #16
  *t = branch(t, retry), t++;
  return t;
}

// Rewrites the code's sites; thunks is the next free thunk and comes back advanced. -1 when one is out of a branch's reach.
int raw_patch(uint8_t *start, size_t size, uint32_t **thunks, uint32_t *limit) {
  uint32_t *code = (uint32_t *)start;
  for (size_t i = 0; i < size / 4; i++) {
    int svc = is_svc(code[i]);
    if (!svc && !is_mrs(code[i])) continue;
    if (limit - *thunks < THUNK) return -1;
    uint32_t *t = *thunks, *end = t + THUNK, *next = &code[i + 1];
    // Both the branch to the thunk and the return to the next instruction must fit.
    if (end - &code[i] >= (1 << 25) || next - t >= (1 << 25)) return -1;
    uint64_t first = (uint64_t)&raw_first_use;
    if (!svc) {
      int n = code[i] & 0x1f;
      uint32_t *retry = t;
      t = emit_block(t, n);
      *t++ = cbz(n, 2);
      *t = branch(t, next), t++;
      t = emit_first_use(t, retry, end - 2);
    }
#ifdef __APPLE__
    else {
      *t++ = 0xa9bf47f0u;                                         // stp x16, x17, [sp, #-16]!
      uint32_t *retry = t;
      t = emit_block(t, 16);
      *t++ = cbz(16, 7);
      *t++ = 0x10000091u;                                         // adr x17, the ldp below (4 on)
      *t++ = 0xf9000000u | (424 / 8) << 10 | 16 << 5 | 17;        // str x17, [x16, #424]: Block.back
      *t = load_literal(17, (int)(end - 4 - t)), t++;
      *t++ = 0xd61f0220u;                                         // br x17: raw_enter
      *t++ = 0xa8c147f0u;                                         // ldp x16, x17, [sp], #16
      *t = branch(t, next), t++;
      t = emit_first_use(t, retry, end - 2);
      uint64_t enter = (uint64_t)&raw_enter;
      memcpy(end - 4, &enter, 8);
    }
#endif
#ifndef __APPLE__
    else {  // every register but x0 stays, and sp at the svc is the code's (rt_sigreturn, clone)
      *t++ = 0xa9bf47f0u;                                         // stp x16, x17, [sp, #-16]!
      *t++ = 0x10000071u;                                         // adr x17, the call below (3 on)
      *t = load_literal(16, (int)(end - 2 - t)), t++;
      *t++ = 0xd61f0200u;                                         // br x16: raw_linux_svc, back at x17 or 12 bytes after it
      *t++ = 0xa8c147f0u;                                         // the call: ldp x16, x17, [sp], #16
      *t++ = 0xd4000001u;                                         // svc #0
      *t = branch(t, next), t++;
      *t++ = 0xa8c147f0u;                                         // answered: ldp x16, x17, [sp], #16
      *t = branch(t, next), t++;
      first = (uint64_t)&raw_linux_svc;
    }
#endif
    memcpy(end - 2, &first, 8);
    code[i] = branch(&code[i], *thunks);
    *thunks = end;
  }
  return 0;
}

#ifdef __APPLE__
// ---------------------------------------------------------------- faults in such a library
// Go turns a nil dereference into a panic, which code recovers from (fmt prints <nil> for a nil Stringer that way): its
// SIGSEGV handler points the interrupted registers at its panic code and returns. The handlers of this process are
// HotSpot's, which needs them for its own faults all the time, so a handler the library sets is called from one in front
// of HotSpot's, and for a fault whose pc is in that library alone, with Linux's siginfo and context, on the stack
// the library set with sigaltstack (Go ends the process when it finds itself on another). Everything else goes on to HotSpot's.
#include <mach/thread_status.h>
#include <signal.h>
#include <sys/ucontext.h>

typedef struct { int signo, error, code, pad; void *addr; uint64_t rest[13]; } ASiginfo;
typedef struct {
  uint64_t flags, link;
  struct { void *sp; int flags; size_t size; } stack;
  uint64_t mask, pad[16];
  uint64_t fault_address, regs[31], sp, pc, pstate, pad2;
  uint64_t reserved[512];  // the records of the vector registers: none
} AContext;
_Static_assert(sizeof(ASiginfo) == 128 && offsetof(AContext, fault_address) == 176 && offsetof(AContext, reserved) == 464, "the kernel's layout");

static struct sigaction jvm[2];  // SIGSEGV, SIGBUS

__attribute__((noinline)) static void call_on(void *sp, void *handler, long sig, void *info, void *context) {
  register void *stack __asm__("x19") = sp;
  register long x0 __asm__("x0") = sig;
  register void *x1 __asm__("x1") = info;
  register void *x2 __asm__("x2") = context;
  register void *fn __asm__("x16") = handler;
  __asm__ volatile("mov x20, sp\n  mov sp, x19\n  blr x16\n  mov sp, x20\n"
                   : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(fn) : "r"(stack)
                   : "x3", "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "x17", "x20", "lr", "memory", "cc",
                     "v0", "v1", "v2", "v3", "v4", "v5", "v6", "v7", "v16", "v17", "v18", "v19", "v20", "v21", "v22", "v23", "v24", "v25",
                     "v26", "v27", "v28", "v29", "v30", "v31");
}

static void on_fault(int sig, siginfo_t *info, void *context) {
  int bus = sig == SIGBUS, saved = errno;
  _STRUCT_ARM_THREAD_STATE64 *s = &((ucontext_t *)context)->uc_mcontext->__ss;
  uintptr_t pc = (uintptr_t)arm_thread_state64_get_pc(*s);
  Module *m = pc >= elf_arena_lo && pc < elf_arena_hi ? elf_module_for((void *)pc) : NULL;
  void *handler = m && m->raw ? atomic_load(bus ? &m->on_bus : &m->on_segv) : NULL;
  size_t size = 0;
  char *stack = handler ? bionic_alt_stack(&size) : NULL;
  if (!stack || size < sizeof(AContext) + sizeof(ASiginfo) + 4096) {
    struct sigaction *old = &jvm[bus];
    if (old->sa_flags & SA_SIGINFO) old->sa_sigaction(sig, info, context);
    else if (old->sa_handler == SIG_DFL) signal(sig, SIG_DFL);  // faults again, and ends the process
    else if (old->sa_handler != SIG_IGN) old->sa_handler(sig);
    return;
  }
  AContext *a = (AContext *)(((uintptr_t)stack + size - sizeof *a) & ~(uintptr_t)15);
  ASiginfo *i = (ASiginfo *)a - 1;
  memset(i, 0, sizeof *i);
  memset(a, 0, offsetof(AContext, reserved) + 16);
  *i = (ASiginfo){.signo = bus ? 7 : 11, .code = info->si_code, .addr = info->si_addr};
  a->stack.sp = stack, a->stack.size = size;
  a->fault_address = (uint64_t)info->si_addr;
  for (int r = 0; r < 29; r++) a->regs[r] = s->__x[r];
  a->regs[29] = arm_thread_state64_get_fp(*s), a->regs[30] = arm_thread_state64_get_lr(*s);
  a->sp = arm_thread_state64_get_sp(*s), a->pc = pc, a->pstate = s->__cpsr;
  call_on(i, handler, i->signo, i, a);
  for (int r = 0; r < 29; r++) s->__x[r] = a->regs[r];
  arm_thread_state64_set_fp(*s, a->regs[29]);
  arm_thread_state64_set_lr_fptr(*s, (void *)a->regs[30]);
  arm_thread_state64_set_sp(*s, a->sp);
  arm_thread_state64_set_pc_fptr(*s, (void *)a->pc);
  s->__cpsr = (uint32_t)a->pstate;
  errno = saved;
}

static void in_front(void) {
  static const int sigs[] = {SIGSEGV, SIGBUS};
  for (int i = 0; i < 2; i++) {
    if (sigaction(sigs[i], NULL, &jvm[i])) continue;
    struct sigaction sa = jvm[i];
    sa.sa_sigaction = on_fault;
    sa.sa_flags = (sa.sa_flags & ~SA_RESETHAND) | SA_SIGINFO | SA_ONSTACK;
    sigaction(sigs[i], &sa, NULL);
  }
}

// caller: the code that asks; in apksim's own library for a system call, whose thunk says where it was made (nothing
// does for one through bionic's syscall(), which is not taken).
void raw_handler(int sig, void *handler, const void *caller) {
  static pthread_once_t installed = PTHREAD_ONCE_INIT;
  Module *m = elf_module_for(caller);
  if (!m && usable) {
    const uint64_t *tp = pthread_getspecific(key);
    m = tp && tp[432 / 8] ? elf_module_for((const void *)tp[424 / 8]) : NULL;
  }
  if (!m || !m->raw) return;
  atomic_store(sig == 7 ? &m->on_bus : &m->on_segv, (uintptr_t)handler > 1 ? handler : NULL);  // not SIG_DFL or SIG_IGN
  if ((uintptr_t)handler > 1) pthread_once(&installed, in_front);
}
#endif

// Whether the thunks can find a thread's block here: before a library that needs them is mapped.
int raw_ready(void) {
  pthread_once(&once, init);
  return usable;
}
#endif

// ---------------------------------------------------------------- Linux system calls (macOS)
#ifdef __APPLE__
#include <sys/attr.h>
#include <sys/types.h>

// The kernel's answer is a result or a negative error number of Linux's; errno is nobody's business.
static long failed(void) { return -(long)bionic_errno_to_android(errno); }
enum { A_EPERM = 1, A_ESRCH = 3, A_EAGAIN = 11, A_EFAULT = 14, A_EINVAL = 22, A_ENOSYS = 38, A_ERANGE = 34, A_ENOTDIR = 20, A_EDEADLK = 35, A_ETIMEDOUT = 110 };

// The BITSET ones are Rust's (std's parking, mutexes and condition variables: every tokio worker) and take a deadline on
// CLOCK_MONOTONIC, or on CLOCK_REALTIME with that flag, where FUTEX_WAIT takes a time from now. Their bits are not
// looked at: a wake reaches every waiter of the word, and one nobody meant is allowed.
enum { FUTEX_WAIT = 0, FUTEX_WAKE = 1, FUTEX_WAIT_BITSET = 9, FUTEX_WAKE_BITSET = 10, FUTEX_CMD_MASK = 0x7f, FUTEX_CLOCK_REALTIME = 256 };

// The app's clock_gettime. Looked up once, as ART's bridge asks Java for a name.
static int gettime(int clock, struct timespec *now) {
  static int (*_Atomic known)(int, struct timespec *);
  int (*f)(int, struct timespec *) = atomic_load_explicit(&known, memory_order_acquire);
  if (!f) atomic_store_explicit(&known, f = bionic_lookup("clock_gettime"), memory_order_release);
  return f(clock, now);
}

static int is_time(const struct timespec *t) { return t->tv_sec >= 0 && t->tv_nsec >= 0 && t->tv_nsec < 1000000000; }
// Nanoseconds in `s` seconds and `n` more, at most some 30 years, less than none if that has passed.
static int64_t nanos(int64_t s, int64_t n) { return s > 1000000000 ? 1000000000000000000 : s < -1000000000 ? -1 : s * 1000000000 + n; }
// Those from now to `t` on Android's clock number `clock`, as the app reads it: its deadline is from there.
static int64_t nanos_until(const struct timespec *t, int clock) {
  struct timespec now;
  gettime(clock, &now);
  return nanos(t->tv_sec - now.tv_sec, t->tv_nsec - now.tv_nsec);
}

// The locks whose word names their owner (issue 1166), as libdispatch's own are under Swift. An uncontended one is taken
// and left without a call: the caller puts its tid (gettid's) in the word and takes it out. The calls are for the rest, by
// the rules of Linux's kernel/futex/pi.c: a waiter sets FUTEX_WAITERS, so that the owner has to call FUTEX_UNLOCK_PI,
// which hands the lock to the one that has waited longest by putting its tid in the word. Not done: priorities (no owner
// runs faster for its waiters), a word shared with another process, and a word at a bad address, a crash and not EFAULT.
enum { FUTEX_LOCK_PI = 6, FUTEX_UNLOCK_PI = 7, FUTEX_TRYLOCK_PI = 8, FUTEX_LOCK_PI2 = 13, FUTEX_TID_MASK = 0x3fffffff, FUTEX_OWNER_DIED = 0x40000000 };
#define FUTEX_WAITERS 0x80000000u
typedef struct PiWaiter {
  struct PiWaiter *next;
  _Atomic uint32_t *word;
  uint32_t tid, owner;    // owner: whom it waits for, as the word must have it too
  _Atomic uint32_t mine;  // 1 once the lock is its own; what it sleeps on
} PiWaiter;
typedef struct { os_unfair_lock lock; PiWaiter *first; } PiWaiters;
static PiWaiters pi_waiters[64];  // by the word's address
static PiWaiters *pi_queue(const void *word) { return &pi_waiters[((uintptr_t)word >> 2 ^ (uintptr_t)word >> 12) % 64]; }

/** Where the longest waiter for `word` is linked, or the list's end. */
static PiWaiter **pi_top(PiWaiters *q, const void *word) {
  PiWaiter **at = &q->first;
  while (*at && (*at)->word != word) at = &(*at)->next;
  return at;
}
/** Takes `w` off the list: it has the lock now, which the others wait for it to leave. */
static void pi_gets(PiWaiters *q, PiWaiter *w) {
  for (PiWaiter **at = &q->first; *at;) {
    if (*at == w) { *at = w->next; continue; }
    if ((*at)->word == w->word) (*at)->owner = w->tid;
    at = &(*at)->next;
  }
}
/** Whether there is a thread the app knows by this number. A number that did not fit the word cannot be looked up. */
static int thread_lives(uint32_t tid) {
#ifdef APKSIM_ART_BRIDGE
  extern int art_tid_lives(long tid);
  return tid == (uint32_t)getpid() || art_tid_lives(tid);
#endif
  static _Atomic(void *) known;  // devicepaths.c's, which gave the thread its number
  if (!known) known = dlsym(RTLD_DEFAULT, "apksim_has_thread");
  if (known) return ((int (*)(long))known)(tid);
  struct proc_threadinfo t;
  uint64_t me = 0;
  pthread_threadid_np(NULL, &me);
  return tid == (uint32_t)getpid() || me > FUTEX_TID_MASK || proc_pidinfo(getpid(), PROC_PIDTHREADID64INFO, tid, &t, sizeof t) == (int)sizeof t || errno != ESRCH;
}

static long lock_pi(_Atomic uint32_t *word, uint32_t me, int try, const struct timespec *until, int clock) {
  PiWaiters *q = pi_queue(word);
  PiWaiter w = {.word = word, .tid = me}, **top;
  os_unfair_lock_lock(&q->lock);
  long r = 1;  // to wait
  for (uint32_t v = atomic_load(word); r == 1;) {
    w.owner = v & FUTEX_TID_MASK;
    if (w.owner == me) r = -A_EDEADLK;
    else if (*(top = pi_top(q, word))) {
      // Somebody wrote another owner over the one they wait for (or none, but for one that says it died).
      if (w.owner == (*top)->owner || (!w.owner && v & FUTEX_OWNER_DIED)) { w.owner = (*top)->owner; break; }
      r = -A_EINVAL;
    } else if (!w.owner) {
      if (atomic_compare_exchange_strong(word, &v, (v & FUTEX_OWNER_DIED) | me)) r = 0;
    } else if (atomic_compare_exchange_strong(word, &v, v | FUTEX_WAITERS)) {
      if (thread_lives(w.owner)) break;
      uint32_t was = v | FUTEX_WAITERS;
      if ((v = atomic_load(word)) == was) r = -A_ESRCH;
    }
  }
  if (r == 1 && try) r = -A_EAGAIN;
  if (r == 1) {
    for (top = &q->first; *top; top = &(*top)->next) {}
    *top = &w;
  }
  os_unfair_lock_unlock(&q->lock);
  while (r == 1) {
    // Twice a second the longest waiter looks whether the owner is still there: the kernel hands on the lock of a
    // thread that ends with it. A deadline on the wall clock, which can be set, is looked at again as often.
    int64_t slice = 500000000, left = until ? nanos_until(until, clock) : slice;
    int looks = left <= 0 || (os_sync_wait_on_address_with_timeout(&w.mine, 0, 4, OS_SYNC_WAIT_ON_ADDRESS_NONE, OS_CLOCK_MACH_ABSOLUTE_TIME,
                                                                  (uint64_t)(left < slice ? left : slice)) < 0 && errno == ETIMEDOUT);
    if (atomic_load(&w.mine)) return 0;
    if (!looks) continue;
    os_unfair_lock_lock(&q->lock);
    if (atomic_load(&w.mine)) r = 0;
    else if (left <= 0) {
      for (top = &q->first; *top != &w; top = &(*top)->next) {}
      *top = w.next;
      r = -A_ETIMEDOUT;
    } else if (*pi_top(q, word) == &w && !thread_lives(w.owner)) {
      pi_gets(q, &w);
      atomic_store(word, me | FUTEX_WAITERS | FUTEX_OWNER_DIED);
      r = 0;
    }
    os_unfair_lock_unlock(&q->lock);
  }
  return r;
}

static long unlock_pi(_Atomic uint32_t *word, uint32_t me) {
  PiWaiters *q = pi_queue(word);
  os_unfair_lock_lock(&q->lock);
  PiWaiter *top = *pi_top(q, word);
  uint32_t v = atomic_load(word);
  long r = -A_EPERM;
  while (r && (v & FUTEX_TID_MASK) == me) {
    if (top && top->owner != me) { r = -A_EINVAL; break; }
    if (atomic_compare_exchange_strong(word, &v, top ? top->tid | FUTEX_WAITERS : 0)) r = 0;
  }
  _Atomic uint32_t *wake = !r && top ? &top->mine : NULL;
  if (wake) pi_gets(q, top), atomic_store(wake, 1);
  os_unfair_lock_unlock(&q->lock);
  // The waiter may have left by now, and its stack with it: this is an address to look for sleepers by, not one to read.
  if (wake) os_sync_wake_by_address_any(wake, 4, OS_SYNC_WAKE_BY_ADDRESS_NONE);
  return r;
}

static long futex_pi(uint32_t *addr, int operation, const struct timespec *until) {
  int op = operation & FUTEX_CMD_MASK, realtime = (operation & FUTEX_CLOCK_REALTIME) != 0;
  if (realtime && op != FUTEX_LOCK_PI2) return -A_ENOSYS;
  int waits = op == FUTEX_LOCK_PI || op == FUTEX_LOCK_PI2;
  if ((uintptr_t)addr & 3 || (waits && until && !is_time(until))) return -A_EINVAL;
  uint32_t me = (uint32_t)linux_syscall(178, 0, 0, 0, 0, 0, 0) & FUTEX_TID_MASK;  // gettid, which the app compares the word with
  if (op == FUTEX_UNLOCK_PI) return unlock_pi((_Atomic uint32_t *)addr, me);
  // FUTEX_LOCK_PI's deadline is always on CLOCK_REALTIME; FUTEX_LOCK_PI2's (Linux 5.14) on CLOCK_MONOTONIC without that flag.
  return lock_pi((_Atomic uint32_t *)addr, me, !waits, waits ? until : NULL, op == FUTEX_LOCK_PI || realtime ? 0 : 1);
}

static long futex(uint32_t *addr, int operation, uint32_t value, const struct timespec *timeout) {
  int op = operation & FUTEX_CMD_MASK;
  if ((op >= FUTEX_LOCK_PI && op <= FUTEX_TRYLOCK_PI) || op == FUTEX_LOCK_PI2) return futex_pi(addr, operation, timeout);
  if (op == FUTEX_WAKE || op == FUTEX_WAKE_BITSET) {
    if ((int)value < 1) return 0;
    // How many woke is not known; callers only ask whether one did.
    return (value == 1 ? os_sync_wake_by_address_any(addr, 4, OS_SYNC_WAKE_BY_ADDRESS_NONE)
                       : os_sync_wake_by_address_all(addr, 4, OS_SYNC_WAKE_BY_ADDRESS_NONE)) == 0;
  }
  if (op != FUTEX_WAIT && op != FUTEX_WAIT_BITSET) return -A_ENOSYS;
  if (atomic_load((_Atomic uint32_t *)addr) != value) return -A_EAGAIN;
  if (timeout && !is_time(timeout)) return -A_EINVAL;
  // The same struct as Linux arm64's. macOS refuses a wait of nothing.
  int64_t ns = !timeout ? 0 : op == FUTEX_WAIT ? nanos(timeout->tv_sec, timeout->tv_nsec) : nanos_until(timeout, operation & FUTEX_CLOCK_REALTIME ? 0 : 1);
  if (timeout && ns <= 0) return -A_ETIMEDOUT;
  int r = timeout ? os_sync_wait_on_address_with_timeout(addr, value, 4, OS_SYNC_WAIT_ON_ADDRESS_NONE, OS_CLOCK_MACH_ABSOLUTE_TIME, (uint64_t)ns)
                  : os_sync_wait_on_address(addr, value, 4, OS_SYNC_WAIT_ON_ADDRESS_NONE);
  return r < 0 ? failed() : 0;  // a spurious return is allowed: callers check the word again
}

// The entries of a folder, as `struct linux_dirent64`.
typedef struct { uint64_t ino; int64_t off; uint16_t reclen; uint8_t type; char name[]; } ADirent;
extern ssize_t __getdirentries64(int fd, void *buf, size_t n, off_t *base);  // what readdir calls
static long getdents(int fd, char *out, size_t n) {
  // An entry is at most 4 bytes longer there than macOS's, of 24 and up: what is read always fits.
  size_t want = n / 28 * 24;
  if (want < 1024) return -A_EINVAL;  // macOS's least
  if (want > 32768) want = 32768;
  char *buf = malloc(want);
  if (!buf) return -12;
  long done = 0;
  while (!done) {
    off_t base;
    ssize_t got = __getdirentries64(fd, buf, want, &base);
    if (got <= 0) {
      done = got < 0 ? failed() : 0;
      break;
    }
    for (ssize_t at = 0; at < got;) {
      const struct dirent *d = (const struct dirent *)(buf + at);
      if (d->d_ino && d->d_reclen) {
        ADirent *a = (ADirent *)(out + done);
        uint16_t length = (uint16_t)((offsetof(ADirent, name) + d->d_namlen + 1 + 7) & ~7u);
        a->ino = d->d_ino, a->off = (int64_t)d->d_seekoff, a->reclen = length, a->type = d->d_type;
        memcpy(a->name, d->d_name, d->d_namlen);
        memset(a->name + d->d_namlen, 0, length - offsetof(ADirent, name) - d->d_namlen);
        done += length;
      }
      if (!d->d_reclen) break;
      at += d->d_reclen;
    }
  }
  free(buf);
  return done;
}

static long sleep_until(int clock, int absolute, const struct timespec *t, struct timespec *left) {
  if (t->tv_nsec < 0 || t->tv_nsec >= 1000000000 || t->tv_sec < 0) return -A_EINVAL;
  struct timespec rel = *t, now;
  if (absolute) {
    if (gettime(clock, &now)) return failed();
    rel.tv_sec -= now.tv_sec, rel.tv_nsec -= now.tv_nsec;
    if (rel.tv_nsec < 0) rel.tv_sec--, rel.tv_nsec += 1000000000;
    if (rel.tv_sec < 0) return 0;
  }
  return nanosleep(&rel, absolute ? NULL : left) ? failed() : 0;
}

// The calls bionic has a function for with the same arguments: that function, as native code importing it gets it. Its
// first `args` arguments are the caller's, the rest 0 (an older call without its flags leaves anything there).
typedef struct { const char *name; char args; } Call;
static const Call calls[] = {
    [5] = {"setxattr", 5}, [6] = {"lsetxattr", 5}, [7] = {"fsetxattr", 5}, [8] = {"getxattr", 4}, [9] = {"lgetxattr", 4}, [10] = {"fgetxattr", 4},
    [11] = {"listxattr", 3}, [12] = {"llistxattr", 3}, [13] = {"flistxattr", 3}, [14] = {"removexattr", 2}, [15] = {"lremovexattr", 2}, [16] = {"fremovexattr", 2},
    [19] = {"eventfd", 2}, [20] = {"epoll_create1", 1}, [21] = {"epoll_ctl", 4}, [22] = {"epoll_pwait", 5}, [23] = {"dup", 1},
    [24] = {"dup3", 3}, [25] = {"fcntl", 3}, [29] = {"ioctl", 3}, [32] = {"flock", 2}, [34] = {"mkdirat", 3}, [35] = {"unlinkat", 3},
    [36] = {"symlinkat", 3}, [37] = {"linkat", 5}, [38] = {"renameat", 4}, [43] = {"statfs", 2}, [44] = {"fstatfs", 2},
    [45] = {"truncate", 2}, [46] = {"ftruncate", 2}, [47] = {"fallocate", 4}, [48] = {"faccessat", 3}, [49] = {"chdir", 1}, [50] = {"fchdir", 1},
    [52] = {"fchmod", 2}, [53] = {"fchmodat", 3}, [54] = {"fchownat", 5}, [55] = {"fchown", 3}, [56] = {"openat", 4},
    [57] = {"close", 1}, [59] = {"pipe2", 2}, [62] = {"lseek", 3}, [63] = {"read", 3}, [64] = {"write", 3}, [65] = {"readv", 3},
    [66] = {"writev", 3}, [67] = {"pread", 4}, [68] = {"pwrite", 4}, [69] = {"preadv", 4}, [70] = {"pwritev", 4}, [71] = {"sendfile", 4},
    [78] = {"readlinkat", 4}, [79] = {"fstatat", 4}, [80] = {"fstat", 2}, [81] = {"sync", 0}, [82] = {"fsync", 1}, [83] = {"fdatasync", 1},
    [88] = {"utimensat", 4}, [101] = {"nanosleep", 2}, [113] = {"clock_gettime", 2}, [114] = {"clock_getres", 2},
    [122] = {"sched_setaffinity", 3}, [124] = {"sched_yield", 0}, [129] = {"kill", 2}, [131] = {"tgkill", 3}, [132] = {"sigaltstack", 2},
    [135] = {"sigprocmask", 3}, [136] = {"sigpending", 1}, [140] = {"setpriority", 3}, [143] = {"setregid", 2}, [144] = {"setgid", 1},
    [145] = {"setreuid", 2}, [146] = {"setuid", 1}, [147] = {"setresuid", 3}, [148] = {"getresuid", 3}, [149] = {"setresgid", 3},
    [150] = {"getresgid", 3}, [151] = {"setfsuid", 1}, [152] = {"setfsgid", 1}, [155] = {"getpgid", 1}, [156] = {"getsid", 1}, [158] = {"getgroups", 2}, [159] = {"setgroups", 2},
    [160] = {"uname", 1}, [163] = {"getrlimit", 2}, [164] = {"setrlimit", 2}, [165] = {"getrusage", 2}, [166] = {"umask", 1},
    [167] = {"prctl", 5}, [169] = {"gettimeofday", 2}, [172] = {"getpid", 0}, [173] = {"getppid", 0}, [174] = {"getuid", 0},
    [175] = {"geteuid", 0}, [176] = {"getgid", 0}, [177] = {"getegid", 0}, [178] = {"gettid", 0}, [198] = {"socket", 3},
    [199] = {"socketpair", 4}, [200] = {"bind", 3}, [201] = {"listen", 2}, [202] = {"accept", 3}, [203] = {"connect", 3},
    [204] = {"getsockname", 3}, [205] = {"getpeername", 3}, [206] = {"sendto", 6}, [207] = {"recvfrom", 6}, [208] = {"setsockopt", 5},
    [209] = {"getsockopt", 5}, [210] = {"shutdown", 2}, [211] = {"sendmsg", 3}, [212] = {"recvmsg", 3}, [215] = {"munmap", 2},
    [216] = {"mremap", 5}, [222] = {"mmap", 6}, [226] = {"mprotect", 3}, [227] = {"msync", 3}, [228] = {"mlock", 2}, [229] = {"munlock", 2},
    [232] = {"mincore", 3}, [233] = {"madvise", 3}, [242] = {"accept4", 4}, [243] = {"recvmmsg", 5}, [261] = {"prlimit", 4}, [269] = {"sendmmsg", 4}, [270] = {"process_vm_readv", 6}, [271] = {"process_vm_writev", 6}, [278] = {"getrandom", 3},
    [439] = {"faccessat", 4},
};
enum { CALLS = sizeof calls / sizeof calls[0] };
// These answer with more than an int; the others' upper half is not theirs to set.
static int is_long(long n) {
  return n == 62 || (n >= 63 && n <= 71) || n == 78 || n == 206 || n == 207 || n == 211 || n == 212 || n == 178 || n == 216 || n == 222 || n == 270 || n == 271 || n == 278;
}

static long unsupported(long n) {
  // What Go asks at every start whether the kernel has it, and does without: clone (with CLONE_PIDFD), pidfd_open.
  // A child process of Go code's fails with ENOSYS, which its error says.
  if (n == 220 || n == 434) return -A_ENOSYS;
  static _Atomic unsigned char said[512];
  if (n < 0 || n >= 512 || !atomic_exchange(&said[n], 1)) {
    fprintf(stderr, "[apksim] native code made a Linux system call nothing here implements: number %ld (arm64's); it gets ENOSYS\n", n);
  }
  return -A_ENOSYS;
}

// A system call by arm64 Linux's number, for a library's own `svc` and for bionic's syscall().
long linux_syscall(long n, long a, long b, long c, long d, long e, long f) {
  long answer;
  if (signal_syscall(n, a, b, c, d, &answer)) return answer < 0 ? failed() : answer;
  switch (n) {
    case 98: return futex((uint32_t *)a, (int)b, (uint32_t)c, (const struct timespec *)d);
    case 17: {  // getcwd: the length, not the pointer
      if (!getcwd((char *)a, (size_t)b)) return failed();
      return (long)strlen((char *)a) + 1;
    }
    case 61: return getdents((int)a, (char *)b, (size_t)(unsigned)c);
    case 73: {  // ppoll. The signal mask is the JVM's
      const struct timespec *t = (const struct timespec *)c;
      int (*poll_)(void *, unsigned, int) = bionic_lookup("poll");
      int ms = !t ? -1 : t->tv_sec > 2000000 ? 2000000000 : (int)(t->tv_sec * 1000 + (t->tv_nsec + 999999) / 1000000);
      int r = poll_((void *)a, (unsigned)b, ms);
      return r < 0 ? failed() : r;
    }
    case 94: {  // exit_group
      char line[96];
      int k = snprintf(line, sizeof line, "[apksim] exit %d: native code ended the process (the exit_group system call)\n", (int)a & 255);
      (void)!write(2, line, (size_t)k);
      _exit((int)a & 255);
    }
    case 96: case 99:  // set_tid_address, set_robust_list
      return n == 96 ? linux_syscall(178, 0, 0, 0, 0, 0, 0) : 0;
    case 115: return sleep_until((int)a, (int)b & 1, (const struct timespec *)c, (struct timespec *)d);
    case 123: {  // sched_getaffinity: the bytes written
      if ((unsigned)b < 8 || (b & 7)) return -A_EINVAL;
      int (*get)(int, size_t, void *) = bionic_lookup("sched_getaffinity");
      return get((int)a, 8, (void *)c) ? failed() : 8;
    }
    case 130: return linux_syscall(131, getpid(), a, b, 0, 0, 0);  // tkill
    case 134: {  // rt_sigaction: the kernel's struct has the handler first. The old one is the same 32 zeros.
      struct { int flags; uint64_t handler, mask, restorer; } act;
      if (a < 1 || a > 64) return -A_EINVAL;
      if (b) act.flags = (int)((uint64_t *)b)[1], act.handler = ((uint64_t *)b)[0], act.mask = ((uint64_t *)b)[3], act.restorer = 0;
      int (*set)(int, const void *, void *) = bionic_lookup("sigaction");
      return set((int)a, b ? &act : NULL, (void *)c) ? failed() : 0;
    }
    case 135:  // rt_sigprocmask
      if (d != 8) return -A_EINVAL;
      // With a `how` there is none of, a question whether the mask's address can be read (LLVM's libunwind, Abseil's
      // AddressIsReadable): the kernel copies the mask before it looks at `how`, an int: the register's upper half is
      // whatever the caller left there.
      if (b && ((int)a < 0 || (int)a > 2)) {
        uint64_t mask;
        long to[2] = {(long)&mask, 8}, from[2] = {b, 8};
        return linux_syscall(270, getpid(), (long)to, 1, (long)from, 1, 0) == 8 ? -A_EINVAL : -A_EFAULT;
      }
      break;
    case 141: return 20;  // getpriority: 20 less the nice value
    case 168:  // getcpu
      if (a) *(unsigned *)a = (unsigned)((int (*)(void))bionic_lookup("sched_getcpu"))();
      if (b) *(unsigned *)b = 0;
      return 0;
    case 223: return 0;   // fadvise64
    case 276:             // renameat2
      return e ? -A_EINVAL : linux_syscall(38, a, b, c, d, 0, 0);
  }
  if (n < 0 || n >= CALLS || !calls[n].name) return unsupported(n);
  static _Atomic(void *) found[CALLS];
  void *fn = atomic_load_explicit(&found[n], memory_order_acquire);
  if (!fn) {
    if (!(fn = bionic_lookup(calls[n].name))) return unsupported(n);
    atomic_store_explicit(&found[n], fn, memory_order_release);
  }
  int args = calls[n].args;
  long r = ((long (*)(long, long, long, long, long, long))fn)(a, args > 1 ? b : 0, args > 2 ? c : 0, args > 3 ? d : 0, args > 4 ? e : 0, args > 5 ? f : 0);
  if (!is_long(n)) r = n >= 174 && n <= 177 ? (long)(unsigned)r : (int)r;
  return r == -1 ? failed() : r;
}
#endif
