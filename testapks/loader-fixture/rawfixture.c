// librawfixture.so: what a library without the C library under it does (Go's runtime: WireGuard's libwg-go, gomobile's
// libgojni). System calls by its own instruction, a word of its own in the thread block, stacks of a few hundred bytes.
// A library of its own, as the loader rewrites only libraries that contain `svc`: libloaderfixture.so must stay one
// that does not. Written from the kernel's and bionic's documented behaviour; not compared with a device yet.
#include <android/log.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <linux/futex.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/epoll.h>
#include <sys/fsuid.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

static __thread char err[300];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define CHECK(x) do { if (!(x)) FAIL("line %d: %s", __LINE__, #x); } while (0)

static long raw(long n, long a, long b, long c, long d, long e, long f) {
#ifdef __aarch64__
  register long x8 __asm__("x8") = n;
  register long x0 __asm__("x0") = a;
  register long x1 __asm__("x1") = b;
  register long x2 __asm__("x2") = c;
  register long x3 __asm__("x3") = d;
  register long x4 __asm__("x4") = e;
  register long x5 __asm__("x5") = f;
  __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5) : "memory", "cc");
  return x0;
#else
  register long r10 __asm__("r10") = d;
  register long r8 __asm__("r8") = e;
  register long r9 __asm__("r9") = f;
  long r = n;
  __asm__ volatile("syscall" : "+a"(r) : "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8), "r"(r9) : "rcx", "r11", "memory", "cc");
  return r;
#endif
}
#define RAW_(n, a, b, c, d, e, f, ...) raw(n, (long)(a), (long)(b), (long)(c), (long)(d), (long)(e), (long)(f))
#define RAW(...) RAW_(__VA_ARGS__, 0, 0, 0, 0, 0, 0, 0)

// setresuid and setresgid are functions (Go's syscall package imports them): an app may set the ids it has, no others.
static const char *ids(void) {
  uid_t r = 7, e = 7, s = 7;
  CHECK(!getresuid(&r, &e, &s) && r == getuid() && e == geteuid() && s == getuid());
  gid_t rg = 7, eg = 7, sg = 7;
  CHECK(!getresgid(&rg, &eg, &sg) && rg == getgid() && eg == getegid() && sg == getgid());
  uid_t same = (uid_t)-1;
  CHECK(setresuid(same, same, same) == 0 && setresgid((gid_t)-1, (gid_t)-1, (gid_t)-1) == 0);
  CHECK(setresuid(getuid(), same, getuid()) == 0 && setresgid(getgid(), getgid(), (gid_t)-1) == 0);
  CHECK(RAW(__NR_setresuid, -1, -1, -1) == 0 && RAW(__NR_setresgid, getgid(), -1, -1) == 0);
  CHECK(setfsuid(same) == (int)getuid() && setfsgid((gid_t)-1) == (int)getgid());
  if (getuid() == 0) return "ok";  // in a container as root the rest would work, and change the process
  errno = 0;
  CHECK(setresuid(0, 0, 0) == -1 && errno == EPERM);
  errno = 0;
  CHECK(setresgid(same, getgid() + 1, same) == -1 && errno == EPERM);
  CHECK(RAW(__NR_setresuid, -1, 0, -1) == -EPERM);
  CHECK(setfsuid(0) == (int)r && setfsuid(same) == (int)r && RAW(__NR_setfsgid, 0) == (long)rg);
  CHECK(getuid() == r && getgid() == rg);
  return "ok";
}

#ifdef __aarch64__
// getpid with a known value in every register but the number's and x18 (the platform's), on a stack with `room` bytes
// above an unreadable page. Returns a bit per register that changed; *result is the call's.
uint64_t raw_registers(void *stack, long *result);
__asm__(".text\n.p2align 2\n.globl raw_registers\n.hidden raw_registers\n.type raw_registers, %function\nraw_registers:\n"
    "  stp x29, x30, [sp, #-160]!\n  stp x19, x20, [sp, #16]\n  stp x21, x22, [sp, #32]\n  stp x23, x24, [sp, #48]\n"
    "  stp x25, x26, [sp, #64]\n  stp x27, x28, [sp, #80]\n  stp d8, d9, [sp, #96]\n  stp d10, d11, [sp, #112]\n"
    "  stp d12, d13, [sp, #128]\n  stp d14, d15, [sp, #144]\n"
    "  mov x9, sp\n  stp x9, x1, [x0, #-16]!\n  mov sp, x0\n"
    ".irp r, 0,1,2,3,4,5,6,7,9,10,11,12,13,14,15,16,17,19,20,21,22,23,24,25,26,27,28,29,30\n  mov x\\r, #(0x1230 + \\r)\n.endr\n"
    ".irp r, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31\n  movi v\\r\\().16b, #(0x40 + \\r)\n.endr\n"
    "  mov x8, #172\n"
    "  cmp x1, x1\n"  // Z and C
    "  svc #0\n"
    "  mov x8, #0\n  b.ne 1f\n  b.cc 1f\n  b 2f\n1:\n  orr x8, x8, #1\n2:\n"
    ".irp r, 1,2,3,4,5,6,7,9,10,11,12,13,14,15,16,17,19,20,21,22,23,24,25,26,27,28,29,30\n"
    "  sub x\\r, x\\r, #0x1, lsl #12\n  sub x\\r, x\\r, #(0x230 + \\r)\n  cbz x\\r, 3f\n  orr x8, x8, #(1 << \\r)\n3:\n.endr\n"
    ".irp r, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31\n"
    "  mov x9, v\\r\\().d[0]\n  mov x10, v\\r\\().d[1]\n  mov w11, #(0x40 + \\r)\n  mov x12, #0x0101010101010101\n  mul x11, x11, x12\n"
    "  cmp x9, x11\n  ccmp x10, x11, #0, eq\n  b.eq 4f\n  orr x8, x8, #(1 << (32 + \\r))\n4:\n.endr\n"
    "  ldp x9, x1, [sp], #16\n  mov sp, x9\n  str x0, [x1]\n  mov x0, x8\n"
    "  ldp d14, d15, [sp, #144]\n  ldp d12, d13, [sp, #128]\n  ldp d10, d11, [sp, #112]\n  ldp d8, d9, [sp, #96]\n"
    "  ldp x27, x28, [sp, #80]\n  ldp x25, x26, [sp, #64]\n  ldp x23, x24, [sp, #48]\n  ldp x21, x22, [sp, #32]\n"
    "  ldp x19, x20, [sp, #16]\n  ldp x29, x30, [sp], #160\n  ret\n"
    ".size raw_registers, .-raw_registers\n");

static void **thread_slot(void) {
  char *tp;
  __asm__ volatile("mrs %0, tpidr_el0" : "=r"(tp));
  return (void **)(tp + 16);  // bionic's TLS_SLOT_APP, free for an app since Android 10
}
static uint64_t thread_guard(void) {
  char *tp;
  __asm__ volatile("mrs %0, tpidr_el0" : "=r"(tp));
  return *(uint64_t *)(tp + 40);
}
#endif

// The kernel changes x0 alone and uses none of the caller's stack.
static const char *registers(void) {
#ifdef __aarch64__
  size_t page = (size_t)sysconf(_SC_PAGESIZE);
  char *p = mmap(NULL, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  CHECK(p != MAP_FAILED && !mprotect(p, page, PROT_NONE));
  thread_guard();  // a goroutine runs on a thread that has been in the library before
  for (int i = 0; i < 1000; i++) {
    long pid = 0;
    uint64_t changed = raw_registers(p + page + 128, &pid);
    if (changed) FAIL("registers changed: x/flags 0x%x, v 0x%x", (unsigned)changed, (unsigned)(changed >> 32));
    CHECK(pid == getpid());
  }
  munmap(p, 2 * page);
#endif
  return "ok";
}

#ifdef __aarch64__
static __thread int local = 5;
static pthread_barrier_t together;
static void *slot_thread(void *arg) {
  static const char *const bad = "not this thread's";
  if (*thread_slot()) return "a new thread's slot is not empty";
  *thread_slot() = arg;
  local = (int)(intptr_t)arg;
  uint64_t guard = thread_guard();
  pthread_barrier_wait(&together);  // every thread's is written
  for (int i = 0; i < 200; i++) {
    if (*thread_slot() != arg || local != (int)(intptr_t)arg || thread_guard() != guard || !guard) return (void *)bad;
    RAW(__NR_sched_yield);
  }
  return NULL;
}
#endif

// Go keeps its current goroutine in this slot: read back on another thread, or not writable at all, it cannot run.
static const char *threadSlot(void) {
#ifdef __aarch64__
  void *before = *thread_slot();
  *thread_slot() = &local;
  pthread_t t[8];
  pthread_barrier_init(&together, NULL, 8);
  for (intptr_t i = 0; i < 8; i++) CHECK(!pthread_create(&t[i], NULL, slot_thread, (void *)(i + 100)));
  void *failed = NULL;
  for (int i = 0; i < 8; i++) {
    void *r = NULL;
    pthread_join(t[i], &r);
    if (r) failed = r;
  }
  pthread_barrier_destroy(&together);
  if (failed) FAIL("%s", (char *)failed);
  CHECK(*thread_slot() == &local && local == 5);
  *thread_slot() = before;
#endif
  return "ok";
}

static _Atomic int word;
static void *waker(void *arg) {
  struct timespec t = {0, 30000000};
  RAW(__NR_nanosleep, &t, 0);
  word = 1;
  return (void *)RAW(__NR_futex, &word, FUTEX_WAKE | FUTEX_PRIVATE_FLAG, 1);
}
static const char *futex(void) {
  word = 0;
  CHECK(RAW(__NR_futex, &word, FUTEX_WAIT | FUTEX_PRIVATE_FLAG, 1, 0) == -EAGAIN);
  struct timespec none = {0, 0}, some = {0, 20000000}, from, to;
  CHECK(RAW(__NR_futex, &word, FUTEX_WAIT | FUTEX_PRIVATE_FLAG, 0, &none) == -ETIMEDOUT);
  clock_gettime(CLOCK_MONOTONIC, &from);
  CHECK(RAW(__NR_futex, &word, FUTEX_WAIT | FUTEX_PRIVATE_FLAG, 0, &some) == -ETIMEDOUT);
  clock_gettime(CLOCK_MONOTONIC, &to);
  CHECK((to.tv_sec - from.tv_sec) * 1000000000 + to.tv_nsec - from.tv_nsec >= 19000000);
  CHECK(RAW(__NR_futex, &word, FUTEX_WAKE | FUTEX_PRIVATE_FLAG, 1) == 0);
  pthread_t t;
  CHECK(!pthread_create(&t, NULL, waker, NULL));
  while (!word) RAW(__NR_futex, &word, FUTEX_WAIT | FUTEX_PRIVATE_FLAG, 0, 0);
  pthread_join(t, NULL);
  return "ok";
}

typedef struct { uint64_t ino; int64_t off; uint16_t reclen; uint8_t type; char name[]; } Dirent;
static const char *files(const char *dir) {
  char path[600], buf[4096], folder[500];
  snprintf(folder, sizeof folder, "%s/raw", dir);
  errno = EXDEV;
  CHECK(RAW(__NR_openat, AT_FDCWD, "/no/such/file", O_RDONLY) == -ENOENT);
  CHECK(errno == EXDEV);  // the C library's, which a system call does not know
  RAW(__NR_mkdirat, AT_FDCWD, folder, 0700);
  CHECK(RAW(__NR_mkdirat, AT_FDCWD, folder, 0700) == -EEXIST);
  // Names of every length, which the host lays out otherwise: more of them than one buffer takes.
  int want = 0, seen = 0, links = 0;
  for (int i = 1; i <= 150; i++, want++) {
    memset(buf, 'a' + i % 26, (size_t)i), buf[i] = 0;
    snprintf(path, sizeof path, "%s/%s", folder, buf);
    long fd = RAW(__NR_openat, AT_FDCWD, path, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    CHECK(fd >= 0 && RAW(__NR_write, fd, "0123456789", 10) == 10);
    if (i == 1) {
      struct stat st;
      CHECK(RAW(__NR_fstat, fd, &st) == 0 && st.st_size == 10 && S_ISREG(st.st_mode));
      CHECK(RAW(__NR_lseek, fd, 4, SEEK_SET) == 4 && RAW(__NR_read, fd, buf, 100) == 6 && buf[0] == '4');
      CHECK(RAW(__NR_pread64, fd, buf, 3, 2) == 3 && buf[0] == '2');
      long copy = RAW(__NR_dup3, fd, 200, O_CLOEXEC);
      CHECK(copy == 200 && fcntl(200, F_GETFD) == FD_CLOEXEC && RAW(__NR_close, 200) == 0);
      CHECK(RAW(__NR_dup3, fd, fd, 0) == -EINVAL);
      CHECK(RAW(__NR_dup3, 1, 1, 0) == -EINVAL && RAW(__NR_dup3, 9999, 2, 0) == -EBADF);
      CHECK((RAW(__NR_fcntl, fd, F_GETFL) & O_ACCMODE) == O_RDWR && RAW(__NR_fcntl, 987, F_GETFL) == -EBADF);
    }
    CHECK(RAW(__NR_close, fd) == 0);
  }
  long d = RAW(__NR_openat, AT_FDCWD, folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC), n;
  CHECK(d >= 0);
  while ((n = RAW(__NR_getdents64, d, buf, sizeof buf)) > 0) {
    for (long at = 0; at < n;) {
      Dirent *e = (Dirent *)(buf + at);
      size_t len = strlen(e->name);
      CHECK(e->reclen >= 20 + len && e->reclen % 8 == 0 && at + e->reclen <= n);
      if (!strcmp(e->name, ".") || !strcmp(e->name, "..")) links++;
      else {
        CHECK(e->ino && e->type == 8 /* DT_REG */ && len >= 1 && len <= 150 && e->name[0] == (char)('a' + len % 26));
        snprintf(path, sizeof path, "%s/%s", folder, e->name);
        seen++;
      }
      at += e->reclen;
    }
  }
  if (n) FAIL("getdents64 returned %ld", n);
  RAW(__NR_close, d);
  if (seen != want || links != 2) FAIL("getdents64 gave %d files of %d, %d links", seen, want, links);
  CHECK(RAW(__NR_unlinkat, AT_FDCWD, path, 0) == 0 && RAW(__NR_unlinkat, AT_FDCWD, path, 0) == -ENOENT);
  long cwd = RAW(__NR_getcwd, buf, sizeof buf);
  CHECK(cwd == (long)strlen(buf) + 1 && RAW(__NR_getcwd, buf, 1) == -ERANGE);
  return "ok";
}

// Answers that are the kernel's own, not the C library's of that name; and what Go's runtime sizes itself by.
static const char *kernel(void) {
  uint64_t cpus[16] = {0};
  long n = RAW(__NR_sched_getaffinity, 0, sizeof cpus, cpus);
  CHECK(n >= 8 && n <= (long)sizeof cpus && n % 8 == 0 && cpus[0]);
  CHECK(RAW(__NR_gettid) == gettid() && RAW(__NR_getpid) == getpid() && RAW(__NR_getuid) == getuid());
  struct timespec a, b;
  CHECK(!clock_gettime(CLOCK_MONOTONIC, &a) && RAW(__NR_clock_gettime, CLOCK_MONOTONIC, &b) == 0);
  CHECK((b.tv_sec - a.tv_sec) * 1000000000 + b.tv_nsec - a.tv_nsec < 1000000000 && (b.tv_sec > a.tv_sec || b.tv_nsec >= a.tv_nsec));
  long page = sysconf(_SC_PAGESIZE);
  char *p = (char *)RAW(__NR_mmap, 0, page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  CHECK((unsigned long)p < -4096UL);
  *p = 1;
  unsigned char in_core = 0;
  CHECK(RAW(__NR_mincore, p, 1, &in_core) == 0 && (in_core & 1));
  if (page > 4096) CHECK(RAW(__NR_mincore, p + 4096, 1, &in_core) == -EINVAL && mincore(p + 4096, 1, &in_core) == -1);
  CHECK(RAW(__NR_munmap, p, page) == 0);
  long fd = RAW(__NR_openat, AT_FDCWD, "/proc/self/auxv", O_RDONLY);
  uint64_t aux[128] = {0}, auxv_page = 0, hwcap = 0;
  CHECK(fd >= 0 && RAW(__NR_read, fd, aux, sizeof aux - 16) > 0);
  for (int i = 0; aux[i]; i += 2) {
    if (aux[i] == 6) auxv_page = aux[i + 1];
    if (aux[i] == 16) hwcap = aux[i + 1];
  }
  RAW(__NR_close, fd);
  CHECK(auxv_page == (uint64_t)page && hwcap);
  struct { uint64_t handler, flags, restorer, mask; } act = {1, 1, 1, 1};
  CHECK(RAW(__NR_rt_sigaction, SIGUSR2, 0, &act, 8) == 0 && act.restorer != 1);
  CHECK(RAW(__NR_rt_sigaction, 99, 0, &act, 8) == -EINVAL);
  CHECK(RAW(499, 0) == -ENOSYS);  // none has this number
  errno = 0;
  CHECK(syscall(499) == -1 && errno == ENOSYS && syscall(__NR_getpid) == getpid());
  return "ok";
}

// A fault in Go code (a nil pointer's field) is a panic the code may recover from: the runtime's SIGSEGV handler, on the
// alternate stack the runtime set, changes the interrupted registers and returns into its panic code. The handler here
// does the same on a stack and in a context of which it checks what Go reads. Faults of other code stay the process's: a
// null pointer in Java, which the JVM finds this way.
#ifdef __aarch64__
long raw_fault(void *address);
extern char raw_fault_at[], raw_fault_handled[];
__asm__(".text\n.p2align 2\n.globl raw_fault\n.hidden raw_fault\n.type raw_fault, %function\nraw_fault:\n"
    "  mov x9, #0x1234\n.globl raw_fault_at\n.hidden raw_fault_at\nraw_fault_at:\n  ldr x0, [x0]\n  mov x0, #-1\n  ret\n"
    ".globl raw_fault_handled\n.hidden raw_fault_handled\nraw_fault_handled:\n  mov x0, x1\n  ret\n"
    ".size raw_fault, .-raw_fault\n");
static char handler_stack[65536] __attribute__((aligned(16)));
static const char *handler_failed;
static void on_fault(int sig, siginfo_t *info, void *context) {
  ucontext_t *uc = context;
  char here;
  handler_failed = sig != SIGSEGV && sig != SIGBUS ? "another signal" : info->si_signo != sig ? "si_signo"
                 : info->si_addr != (void *)16 || uc->uc_mcontext.fault_address != 16 ? "the address"
                 : &here < handler_stack || &here >= handler_stack + sizeof handler_stack ? "not on the alternate stack"
                 : uc->uc_mcontext.pc != (uintptr_t)raw_fault_at ? "pc" : uc->uc_mcontext.regs[9] != 0x1234 ? "x9"
                 : uc->uc_mcontext.regs[0] != 16 ? "x0" : RAW(__NR_getpid) != getpid() ? "a system call in the handler" : NULL;
  uc->uc_mcontext.regs[1] = 4321;
  uc->uc_mcontext.pc = (uintptr_t)raw_fault_handled;
}
static const char *fault(int own_call) {  // Go sets its handler with a system call of its own
  stack_t stack = {.ss_sp = handler_stack, .ss_size = sizeof handler_stack}, old;
  struct sigaction act, before;
  memset(&act, 0, sizeof act);
  act.sa_sigaction = on_fault;
  act.sa_flags = SA_SIGINFO | SA_ONSTACK;
  struct { void *handler; unsigned long flags; void *restorer; uint64_t mask; } raw_act = {on_fault, SA_SIGINFO | SA_ONSTACK, 0, 0}, raw_before;
  CHECK(!sigaltstack(&stack, &old));
  if (own_call) CHECK(RAW(__NR_rt_sigaction, SIGSEGV, (long)&raw_act, (long)&raw_before, 8) == 0);
  else CHECK(!sigaction(SIGSEGV, &act, &before));
  for (int i = 0; i < 100; i++) {
    long r = raw_fault((void *)16);
    if (r != 4321 || handler_failed) FAIL("round %d: returned %ld, %s", i, r, handler_failed ? handler_failed : "the handler found nothing wrong");
  }
  if (own_call) CHECK(RAW(__NR_rt_sigaction, SIGSEGV, (long)&raw_before, 0, 8) == 0);
  else CHECK(!sigaction(SIGSEGV, &before, NULL));
  old.ss_flags &= ~SS_ONSTACK;
  CHECK(!sigaltstack(&old, NULL));
  return "ok";
}
#else
static const char *fault(int own_call) { (void)own_call; return "ok"; }
#endif

// Go's network poller.
static const char *events(void) {
  long ep = RAW(__NR_epoll_create1, EPOLL_CLOEXEC), ev = RAW(__NR_eventfd2, 0, EFD_CLOEXEC | EFD_NONBLOCK);
  CHECK(ep >= 0 && ev >= 0);
  struct epoll_event in = {.events = EPOLLIN, .data.u64 = 0x123456789abcull}, out = {0};
  uint64_t v = 3;
  CHECK(RAW(__NR_epoll_ctl, ep, EPOLL_CTL_ADD, ev, &in) == 0 && RAW(__NR_epoll_ctl, ep, EPOLL_CTL_ADD, ev, &in) == -EEXIST);
  CHECK(RAW(__NR_epoll_pwait, ep, &out, 1, 0, 0) == 0 && RAW(__NR_read, ev, &v, 8) == -EAGAIN);
  CHECK(RAW(__NR_write, ev, &v, 8) == 8 && RAW(__NR_epoll_pwait, ep, &out, 1, 1000, 0) == 1 && out.data.u64 == in.data.u64);
  v = 0;
  CHECK(RAW(__NR_read, ev, &v, 8) == 8 && v == 3 && RAW(__NR_close, ev) == 0 && RAW(__NR_close, ep) == 0);
  return "ok";
}

// A library that sends its stderr to the log (gomobile's start-up does, as many an app's JNI_OnLoad): a pipe over 2, read
// by a thread that logs. Where the log is stderr itself, the line it logs goes into the pipe it came from, until the
// pipe is full and every thread that prints waits for ever.
static const char *output(void) {
  int fds[2], saved = dup(2);
  CHECK(saved >= 0 && !pipe(fds));
  CHECK(dup2(fds[1], 2) == 2);
  static char line[1000];
  memset(line, 'x', sizeof line - 1);
  for (int i = 0; i < 100; i++) __android_log_write(ANDROID_LOG_DEBUG, "rawfixture", line);  // more than a pipe holds
  CHECK(dup2(saved, 2) == 2);
  errno = 0;
  CHECK(dup2(987, 2) == -1 && errno == EBADF);
  close(saved), close(fds[0]), close(fds[1]);
  return "ok";
}

// Its own `svc` that takes execute permission from the page it is on (issue 1289): refused on a Mac, whose way back from
// the call would be a SIGBUS. The svc is written here, not in raw(), to be on this function's page.
__attribute__((noinline, aligned(16384))) static const char *mprotect_self(void) {
#ifdef __aarch64__
  long page = sysconf(_SC_PAGESIZE);
  register long x8 __asm__("x8") = 226, x0 __asm__("x0") = (long)&mprotect_self & ~(page - 1);
  register long x1 __asm__("x1") = page, x2 __asm__("x2") = PROT_READ | PROT_WRITE;
  __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory", "cc");
  long r = x0;
  if (r != -EACCES) FAIL("mprotect gave %ld", r);
#endif
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_RawFixture_check(JNIEnv *env, jobject self, jstring jname, jstring jdir) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL), *dir = (*env)->GetStringUTFChars(env, jdir, NULL);
  const char *r = "no such check";
  if (!strcmp(name, "ids")) r = ids();
  if (!strcmp(name, "registers")) r = registers();
  if (!strcmp(name, "threadSlot")) r = threadSlot();
  if (!strcmp(name, "futex")) r = futex();
  if (!strcmp(name, "files")) r = files(dir);
  if (!strcmp(name, "kernel")) r = kernel();
  if (!strcmp(name, "fault")) r = fault(0);
  if (!strcmp(name, "rawFault")) r = fault(1);
  if (!strcmp(name, "events")) r = events();
  if (!strcmp(name, "mprotectSelf")) r = mprotect_self();
  if (!strcmp(name, "output")) r = output();
  (*env)->ReleaseStringUTFChars(env, jname, name);
  (*env)->ReleaseStringUTFChars(env, jdir, dir);
  return (*env)->NewStringUTF(env, r);
}
