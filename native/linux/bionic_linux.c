// The Android C library as seen by loaded ELF code (x86_64 or arm64), on top of glibc. Both sit on the same Linux
// kernel ABI and the same calling convention (SysV on x86_64, AAPCS64 with the same va_list on arm64), so most
// functions are found by name in glibc. What is here differs: Android-only functions, sysconf and getaddrinfo
// constants, addrinfo's field order, the 8-byte sigset_t, jmp_buf sizes, fortify checks glibc lacks, and on arm64
// glibc's larger pthread_mutex_t and pthread_attr_t. The macOS equivalent is ../bionic.c.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <dlfcn.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <link.h>
#include <linux/futex.h>
#include <limits.h>
#include <locale.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <semaphore.h>
#include <setjmp.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ptrace.h>
#include <sys/resource.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <unwind.h>
#include <wchar.h>

#include "../elfloader.h"
#include "../native_census.h"

#ifdef __x86_64__
void *elf_tls_get_addr(void *index);
#endif

// ---------------------------------------------------------------- Android-only

static int *s_errno(void) { return __errno_location(); }
void bionic_set_errno(int host) { errno = host; }
// Bionic's GNU strerror_r is exported as __gnu_strerror_r; under _GNU_SOURCE glibc's strerror_r has the same ABI.
static char *s_gnu_strerror_r(int errnum, char *buf, size_t len) {
  if (!buf || len == 0) return "";
  return strerror_r(errnum, buf, len);
}
// Not over 1 and 2 (bionic_common.c). A library's own dup3: rawsyscalls.c.
static int s_dup2(int from, int to) { return bionic_keeps_output(from, to) ? to : dup2(from, to); }
static int s_dup3(int from, int to, int flags) { return bionic_keeps_output(from, to) ? to : dup3(from, to, flags); }
// As Process.myTid and /proc/self/task have it (devicepaths.c): on Linux the Android main thread's kernel tid is
// swapped with pid as an involution.
static long (*thread_number)(void);
static long (*tid_swapper)(long);
__attribute__((constructor)) static void find_thread_number(void) {
  thread_number = (long (*)(void))dlsym(RTLD_DEFAULT, "apksim_thread_id");
  tid_swapper = (long (*)(long))dlsym(RTLD_DEFAULT, "apksim_tid_swap");
}
long bionic_gettid(void) { return thread_number ? thread_number() : art_guest_tid(syscall(SYS_gettid)); }
pid_t bionic_tid_swap(pid_t tid) { return tid_swapper ? (pid_t)tid_swapper((long)tid) : art_guest_tid(tid); }
// The same for the clock of one thread's CPU time, which has the thread's number in it: ~tid << 3 | 4 | a kind of 0 to 2
// (3 is a descriptor's clock). An app makes one itself from a tid; pthread_getcpuclockid's is told the same way.
clockid_t bionic_clock_swap(clockid_t clock) {
  if (clock >= 0 || !(clock & 4) || (clock & 3) == 3) return clock;
  return (clockid_t)(~(uint32_t)bionic_tid_swap((pid_t)~(clock >> 3)) << 3 | ((uint32_t)clock & 7));
}

// A container's process may not raise a thread's priority, as Android lets an app: that is accepted and changes nothing,
// as on a Mac. Flutter's engine logs an error for each thread otherwise. Lowering one works.
static int s_setpriority(int which, id_t who, int priority) {
  if (which == PRIO_PROCESS && (pid_t)who > 0) who = (id_t)bionic_tid_swap((pid_t)who);
  int before = errno;
  if (!setpriority(which, who, priority)) return 0;
  if (errno != EACCES && errno != EPERM) return -1;
  errno = before;
  return 0;
}
static int s_getpriority(int which, id_t who) {
  if (which == PRIO_PROCESS && (pid_t)who > 0) who = (id_t)bionic_tid_swap((pid_t)who);
  return getpriority(which, who);
}
static int s_sched_getaffinity(pid_t pid, size_t size, cpu_set_t *mask) {
  return sched_getaffinity(pid > 0 ? bionic_tid_swap(pid) : pid, size, mask);
}
static int s_sched_setaffinity(pid_t pid, size_t size, const cpu_set_t *mask) {
  return sched_setaffinity(pid > 0 ? bionic_tid_swap(pid) : pid, size, mask);
}
static int s_sched_getparam(pid_t pid, struct sched_param *param) {
  return sched_getparam(pid > 0 ? bionic_tid_swap(pid) : pid, param);
}
static int s_sched_setparam(pid_t pid, const struct sched_param *param) {
  return sched_setparam(pid > 0 ? bionic_tid_swap(pid) : pid, param);
}
static int s_sched_getscheduler(pid_t pid) {
  return sched_getscheduler(pid > 0 ? bionic_tid_swap(pid) : pid);
}
static int s_sched_setscheduler(pid_t pid, int policy, const struct sched_param *param) {
  return sched_setscheduler(pid > 0 ? bionic_tid_swap(pid) : pid, policy, param);
}
static int s_sched_rr_get_interval(pid_t pid, struct timespec *tp) {
  return sched_rr_get_interval(pid > 0 ? bionic_tid_swap(pid) : pid, tp);
}
static int s_clock_gettime(clockid_t clock, struct timespec *t) { return clock_gettime(clock < 0 ? bionic_clock_swap(clock) : clock, t); }
static int s_clock_getres(clockid_t clock, struct timespec *t) { return clock_getres(bionic_clock_swap(clock), t); }
static int s_clock_nanosleep(clockid_t clock, int flags, const struct timespec *t, struct timespec *left) {
  return clock_nanosleep(bionic_clock_swap(clock), flags, t, left);
}
static int s_pthread_getcpuclockid(pthread_t t, clockid_t *clock) {
  int e = pthread_getcpuclockid(t, clock);
  if (!e) *clock = bionic_clock_swap(*clock);
  return e;
}
static int s_timer_create(clockid_t clockid, struct sigevent *sevp, timer_t *timerid) {
  clockid = bionic_clock_swap(clockid);
  struct sigevent copy;
  if (sevp && sevp->sigev_notify == SIGEV_THREAD_ID && sevp->_sigev_un._tid > 0) {
    copy = *sevp;
    copy._sigev_un._tid = bionic_tid_swap(copy._sigev_un._tid);
    sevp = &copy;
  }
  return timer_create(clockid, sevp, timerid);
}
static int s_api_level(void) { return 37; }
static void s_set_abort_message(const char *m) { dprintf(bionic_log_fd(), "F/libc: %s\n", m); }
static void s_noop(void) {}
static int s_zero(void) { return 0; }

static int s_log_vprint(int prio, const char *tag, const char *f, va_list v) {
  char *text = NULL;
  if (vasprintf(&text, f, v) < 0) text = NULL;
  bionic_log(prio, tag, text);
  free(text);
  return 1;
}
static int s_log_print(int prio, const char *tag, const char *f, ...) {
  va_list v;
  va_start(v, f);
  int r = s_log_vprint(prio, tag, f, v);
  va_end(v);
  return r;
}
static int s_log_write(int prio, const char *tag, const char *msg) { return bionic_log(prio, tag, msg); }
// Android's log buffers (main, crash, ...) are all one here.
static int s_log_buf_write(int buf, int prio, const char *tag, const char *msg) { return s_log_write(prio, tag, msg); }
static int s_log_buf_print(int buf, int prio, const char *tag, const char *f, ...) {
  va_list v;
  va_start(v, f);
  int r = s_log_vprint(prio, tag, f, v);
  va_end(v);
  return r;
}
static void s_log_assert(const char *cond, const char *tag, const char *f, ...) {
  dprintf(bionic_log_fd(), "F/%s: assertion failed: %s ", tag ? tag : "", cond ? cond : "");
  if (f) {
    va_list v;
    va_start(v, f);
    vdprintf(bionic_log_fd(), f, v);
    va_end(v);
  }
  dprintf(bionic_log_fd(), "\n");
  abort();
}

// ---------------------------------------------------------------- differing constants and layouts

static long s_sysconf(int name) {
  switch (name) {
    case 0x27: case 0x28: return sysconf(_SC_PAGESIZE);
    case 0x60: return sysconf(_SC_NPROCESSORS_CONF);
    case 0x61: return sysconf(_SC_NPROCESSORS_ONLN);
    case 0x62: return sysconf(_SC_PHYS_PAGES);
    case 0x63: return sysconf(_SC_AVPHYS_PAGES);
    case 0x06: return sysconf(_SC_CLK_TCK);
    case 0x00: return sysconf(_SC_ARG_MAX);
    case 0x05: return sysconf(_SC_CHILD_MAX);
    case 0x0b: return sysconf(_SC_OPEN_MAX);
    default:
      errno = EINVAL;
      return -1;
  }
}

// Bionic's addrinfo puts ai_canonname before ai_addr; glibc the other way round. Flags and errors use BSD values.
typedef struct AAddrinfo {
  int flags, family, socktype, protocol;
  socklen_t addrlen;
  char *canonname;
  struct sockaddr *addr;
  struct AAddrinfo *next;
} AAddrinfo;

static int ai_flags_to_host(int a) {
  int h = a & (AI_PASSIVE | AI_CANONNAME | AI_NUMERICHOST);
  if (a & 0x8) h |= AI_NUMERICSERV;
  if (a & 0x100) h |= AI_ALL;
  if (a & 0x400) h |= AI_ADDRCONFIG;
  if (a & 0x800) h |= AI_V4MAPPED;
  return h;
}
static int eai_to_android(int e) {
  switch (e) {
    case 0: return 0;
    case EAI_AGAIN: return 2;
    case EAI_BADFLAGS: return 3;
    case EAI_FAIL: return 4;
    case EAI_FAMILY: return 5;
    case EAI_MEMORY: return 6;
    case EAI_NODATA: return 7;
    case EAI_NONAME: return 8;
    case EAI_SERVICE: return 9;
    case EAI_SOCKTYPE: return 10;
    case EAI_OVERFLOW: return 14;
    default: return 11;  // EAI_SYSTEM
  }
}
static int eai_to_host(int a) {
  static const int map[] = {0, EAI_ADDRFAMILY, EAI_AGAIN, EAI_BADFLAGS, EAI_FAIL, EAI_FAMILY, EAI_MEMORY, EAI_NODATA,
                            EAI_NONAME, EAI_SERVICE, EAI_SOCKTYPE, EAI_SYSTEM, EAI_BADFLAGS, EAI_SYSTEM, EAI_OVERFLOW};
  return a >= 0 && a < 15 ? map[a] : EAI_SYSTEM;
}
static int s_getaddrinfo(const char *node, const char *service, const AAddrinfo *ahints, AAddrinfo **out) {
  struct addrinfo hints, *res = NULL;
  memset(&hints, 0, sizeof hints);
  if (ahints) {
    hints.ai_flags = ai_flags_to_host(ahints->flags);
    hints.ai_family = ahints->family;
    hints.ai_socktype = ahints->socktype;
    hints.ai_protocol = ahints->protocol;
  }
  int r = getaddrinfo(node, service, ahints ? &hints : NULL, &res);
  *out = NULL;
  if (r) return eai_to_android(r);
  AAddrinfo **tail = out;
  for (struct addrinfo *h = res; h; h = h->ai_next) {
    AAddrinfo *a = calloc(1, sizeof *a + h->ai_addrlen);
    a->flags = ahints ? ahints->flags : 0;
    a->family = h->ai_family;
    a->socktype = h->ai_socktype;
    a->protocol = h->ai_protocol;
    a->addrlen = h->ai_addrlen;
    a->addr = (struct sockaddr *)(a + 1);
    memcpy(a->addr, h->ai_addr, h->ai_addrlen);
    a->canonname = h->ai_canonname ? strdup(h->ai_canonname) : NULL;
    *tail = a;
    tail = &a->next;
  }
  freeaddrinfo(res);
  return 0;
}
static void s_freeaddrinfo(AAddrinfo *a) {
  while (a) {
    AAddrinfo *n = a->next;
    free(a->canonname);
    free(a);
    a = n;
  }
}
static const char *s_gai_strerror(int e) { return gai_strerror(eai_to_host(e)); }
static int s_getnameinfo(const struct sockaddr *sa, socklen_t len, char *host, socklen_t hl, char *serv, socklen_t sl, int af) {
  int f = 0;
  if (af & 1) f |= NI_NOFQDN;
  if (af & 2) f |= NI_NUMERICHOST;
  if (af & 4) f |= NI_NAMEREQD;
  if (af & 8) f |= NI_NUMERICSERV;
  if (af & 16) f |= NI_DGRAM;
  return eai_to_android(getnameinfo(sa, len, host, hl, serv, sl, f));
}

// Bionic's setlocale: Android has only "C" and "C.UTF-8", and setting one changes nothing else. Passing it on would
// change this process's locale under the JVM's threads (macOS's setlocale is not safe against a thread formatting a
// string: see the launcher's LC_NUMERIC), and would give native code the host's decimal point.
static int b_locale_utf8 = 1;
static char *s_setlocale(int category, const char *name) {
  if (category < 0 || category > 12) { errno = EINVAL; return NULL; }  // LC_CTYPE..LC_IDENTIFICATION, LC_ALL is 6
  if (name) {
    if (*name && strcmp(name, "C") && strcmp(name, "C.UTF-8") && strcmp(name, "en_US.UTF-8") && strcmp(name, "POSIX")) {
      errno = ENOENT;
      return NULL;
    }
    b_locale_utf8 = !*name || strstr(name, "UTF-8") != NULL;
  }
  return b_locale_utf8 ? "C.UTF-8" : "C";
}
static void *s_newlocale(int mask, const char *name, void *base) { return newlocale(LC_ALL_MASK, name, base); }

static const char *s_getprogname(void) { return program_invocation_short_name; }

// Fortify checks glibc does not have.
static size_t s_strlen_chk(const char *s, size_t c) { return strlen(s); }
static char *s_strchr_chk(const char *s, int ch, size_t c) { return (char *)strchr(s, ch); }
static char *s_strrchr_chk(const char *s, int ch, size_t c) { return (char *)strrchr(s, ch); }
static size_t s_strlcpy_chk(char *d, const char *s, size_t n, size_t c) { return strlcpy(d, s, n); }
static size_t s_strlcat_chk(char *d, const char *s, size_t n, size_t c) { return strlcat(d, s, n); }
static size_t s_strlcpy(char *d, const char *s, size_t n) { return strlcpy(d, s, n); }
static size_t s_strlcat(char *d, const char *s, size_t n) { return strlcat(d, s, n); }
static void s_fd_set_chk(int fd, fd_set *s, size_t c) { FD_SET(fd, s); }
static void s_fd_clr_chk(int fd, fd_set *s, size_t c) { FD_CLR(fd, s); }
static int s_fd_isset_chk(int fd, const fd_set *s, size_t c) { return FD_ISSET(fd, s); }
static void *s_memcpy_chk(void *d, const void *s, size_t n, size_t c) { return memcpy(d, s, n); }
static long s_gettid(void) { return bionic_gettid(); }

// PTRACE_TRACEME, which libraries call to keep debuggers off, would make the launcher (or the container's init) this
// process's tracer: it waits for no stops, so the first signal would stop the JVM for good. A forked child's is real.
static pid_t own_pid;
__attribute__((constructor)) static void keep_own_pid(void) { own_pid = getpid(); }
int bionic_ptrace_is_ignored(int request) { return request == PTRACE_TRACEME && getpid() == own_pid; }
static long s_ptrace(int request, int pid, void *addr, void *data) {
  if (bionic_ptrace_is_ignored(request)) return 0;
  return ptrace(request, bionic_tid_swap(pid), addr, data);
}
// A forked child waits for the threads of its parent that it traces, by the numbers it traced them by. A child's own
// number is never one of the two that are swapped.
static pid_t s_wait4(pid_t pid, int *status, int options, struct rusage *usage) {
  return bionic_tid_swap(wait4(bionic_tid_swap(pid), status, options, usage));
}
static pid_t s_waitpid(pid_t pid, int *status, int options) { return s_wait4(pid, status, options, NULL); }
static pid_t s_wait(int *status) { return s_wait4(-1, status, 0, NULL); }
static int s_waitid(idtype_t type, id_t id, siginfo_t *info, int options) {
  int r = waitid(type, type == P_PID ? (id_t)bionic_tid_swap((pid_t)id) : id, info, options);
  if (!r && info) info->si_pid = bionic_tid_swap(info->si_pid);
  return r;
}

// PI futexes (FUTEX_LOCK_PI, FUTEX_LOCK_PI2, FUTEX_TRYLOCK_PI, FUTEX_UNLOCK_PI, FUTEX_WAIT_REQUEUE_PI, FUTEX_CMP_REQUEUE_PI)
// have the owner's tid in the word, which apps (libdispatch) compare with gettid(). The Android main thread's is pid
// there (above) and another for the kernel, which would write its own and refuse the main thread's unlock. So they are
// served here while the swap is on, in the numbers the app sees (native.md "Futexes that know their owner"):
// - with FUTEX_PRIVATE_FLAG by a queue of this process's waiters, as ../rawsyscalls.c does on macOS: the lock is handed
//   to the one that waited longest;
// - without it, the word may be other processes' too, whose waiters no queue here could hold. They sleep in the kernel, on
//   the word: whoever leaves the lock empties the word and wakes one, which takes it if nobody was faster. This takes no
//   lock of this process, so a forked child, which may have been made while another thread had one, uses it too.
#ifndef FUTEX_LOCK_PI2
#define FUTEX_LOCK_PI2 13
#endif
typedef struct PiWaiter {
  struct PiWaiter *next;
  _Atomic uint32_t *word;
  uint32_t tid, owner;
  _Atomic uint32_t mine;
} PiWaiter;
typedef struct { pthread_mutex_t lock; PiWaiter *first; } PiWaiters;
static PiWaiters pi_waiters[64];
static pthread_once_t pi_once = PTHREAD_ONCE_INIT;
static void pi_init(void) {
  for (int i = 0; i < 64; i++) pthread_mutex_init(&pi_waiters[i].lock, NULL);
}
static PiWaiters *pi_queue(const void *word) {
  pthread_once(&pi_once, pi_init);
  return &pi_waiters[((uintptr_t)word >> 2 ^ (uintptr_t)word >> 12) % 64];
}
static PiWaiter **pi_top(PiWaiters *q, const void *word) {
  PiWaiter **at = &q->first;
  while (*at && (*at)->word != word) at = &(*at)->next;
  return at;
}
static void pi_gets(PiWaiters *q, PiWaiter *w) {
  for (PiWaiter **at = &q->first; *at;) {
    if (*at == w) { *at = w->next; continue; }
    if ((*at)->word == w->word) (*at)->owner = w->tid;
    at = &(*at)->next;
  }
}
static int pi_is_time(const struct timespec *t) { return t->tv_sec >= 0 && t->tv_nsec >= 0 && t->tv_nsec < 1000000000; }
static int64_t pi_nanos_until(const struct timespec *t, clockid_t clock) {
  struct timespec now;
  clock_gettime(clock, &now);
  int64_t s = t->tv_sec - now.tv_sec, n = t->tv_nsec - now.tv_nsec;
  return s > 1000000000 ? 1000000000000000000LL : s < -1000000000 ? -1 : s * 1000000000LL + n;
}
static int pi_thread_lives(uint32_t tid) {
  if (!tid) return 0;
  int saved = errno;
  long r = syscall(SYS_tgkill, getpid(), bionic_tid_swap((pid_t)tid), 0);
  int alive = (r == 0 || errno != ESRCH);
  errno = saved;
  return alive;
}
// [waited]: stood in line for the owner before, as FUTEX_WAIT_REQUEUE_PI's have: one that has ended leaves it the lock.
static long pi_lock(_Atomic uint32_t *word, uint32_t me, int try_only, int waited, const struct timespec *until, clockid_t clock) {
  PiWaiters *q = pi_queue(word);
  PiWaiter w = {.word = word, .tid = me}, **top;
  pthread_mutex_lock(&q->lock);
  long r = 1;
  for (uint32_t v = atomic_load(word); r == 1;) {
    w.owner = v & FUTEX_TID_MASK;
    if (w.owner == me) r = -EDEADLK;
    else if (*(top = pi_top(q, word))) {
      if (w.owner == (*top)->owner || (!w.owner && (v & FUTEX_OWNER_DIED))) { w.owner = (*top)->owner; break; }
      r = -EINVAL;
    } else if (!w.owner) {
      if (atomic_compare_exchange_strong(word, &v, (v & FUTEX_OWNER_DIED) | me)) r = 0;
    } else if (atomic_compare_exchange_strong(word, &v, v | FUTEX_WAITERS)) {
      if (pi_thread_lives(w.owner)) break;
      uint32_t was = v | FUTEX_WAITERS;
      if ((v = atomic_load(word)) != was) continue;
      if (!waited) r = -ESRCH;
      else if (atomic_compare_exchange_strong(word, &v, me | FUTEX_WAITERS | FUTEX_OWNER_DIED)) r = 0;
    }
  }
  if (r == 1 && try_only) r = -EAGAIN;
  if (r == 1) {
    for (top = &q->first; *top; top = &(*top)->next) {}
    *top = &w;
  }
  pthread_mutex_unlock(&q->lock);
  while (r == 1) {
    int64_t slice = 500000000LL, left = until ? pi_nanos_until(until, clock) : slice;
    int looks = 0;
    if (left <= 0) {
      looks = 1;
    } else {
      int64_t wait_ns = left < slice ? left : slice;
      struct timespec rel = {.tv_sec = wait_ns / 1000000000LL, .tv_nsec = wait_ns % 1000000000LL};
      int saved = errno;
      long fr = syscall(SYS_futex, &w.mine, FUTEX_WAIT | FUTEX_PRIVATE_FLAG, 0, &rel, NULL, 0);
      looks = (fr < 0 && errno == ETIMEDOUT);
      errno = saved;
    }
    if (atomic_load(&w.mine)) return 0;
    if (!looks) continue;
    pthread_mutex_lock(&q->lock);
    if (atomic_load(&w.mine)) r = 0;
    else if (left <= 0) {
      for (top = &q->first; *top != &w; top = &(*top)->next) {}
      *top = w.next;
      r = -ETIMEDOUT;
    } else if (*pi_top(q, word) == &w && !pi_thread_lives(w.owner)) {
      pi_gets(q, &w);
      atomic_store(word, me | FUTEX_WAITERS | FUTEX_OWNER_DIED);
      r = 0;
    }
    pthread_mutex_unlock(&q->lock);
  }
  return r;
}
static long pi_unlock(_Atomic uint32_t *word, uint32_t me) {
  PiWaiters *q = pi_queue(word);
  pthread_mutex_lock(&q->lock);
  PiWaiter *top = *pi_top(q, word);
  uint32_t v = atomic_load(word);
  long r = -EPERM;
  while (r && (v & FUTEX_TID_MASK) == me) {
    if (top && top->owner != me) { r = -EINVAL; break; }
    if (atomic_compare_exchange_strong(word, &v, top ? top->tid | FUTEX_WAITERS : 0)) r = 0;
  }
  _Atomic uint32_t *wake = !r && top ? &top->mine : NULL;
  if (wake) pi_gets(q, top), atomic_store(wake, 1);
  pthread_mutex_unlock(&q->lock);
  if (wake) {
    int saved = errno;
    syscall(SYS_futex, wake, FUTEX_WAKE | FUTEX_PRIVATE_FLAG, 1, NULL, NULL, 0);
    errno = saved;
  }
  return r;
}

// The futex system call by itself: its answer or minus its errno.
static long pi_kernel(void *addr, int operation, uint32_t val, const void *val2, void *addr2, uint32_t val3) {
  int saved = errno;
  long r = syscall(SYS_futex, addr, operation, val, val2, addr2, val3);
  if (r < 0) r = -errno;
  errno = saved;
  return r;
}
// Whether the thread with this number lives, in this process, its parent or any other. The first thread of a process
// that has ended keeps its number until somebody waits for it.
static int pi_lives_anywhere(uint32_t tid) {
  int saved = errno, lives = 1;
  pid_t t = bionic_tid_swap((pid_t)tid);
  if (syscall(SYS_tkill, t, 0)) {
    lives = errno != ESRCH;
  } else if (syscall(SYS_tgkill, getpid(), t, 0)) {
    char text[256];
    snprintf(text, sizeof text, "/proc/%d/stat", (int)t);
    int fd = (int)syscall(SYS_openat, AT_FDCWD, text, O_RDONLY | O_CLOEXEC);
    ssize_t n = fd < 0 ? 0 : read(fd, text, sizeof text - 1);
    if (fd >= 0) close(fd);
    text[n > 0 ? n : 0] = 0;
    const char *state = strrchr(text, ')');
    lives = !(state && state[1] == ' ' && (state[2] == 'Z' || state[2] == 'X'));
  }
  errno = saved;
  return lives;
}
// How many sleep on [word] while it has [v], in every process, or an error: a requeue from the word to itself, which wakes
// and moves nobody.
static long pi_asleep(_Atomic uint32_t *word, uint32_t v) {
  return pi_kernel(word, FUTEX_CMP_REQUEUE, 0, (void *)(intptr_t)INT32_MAX, word, v);
}
// [waited]: for an owner that lived. When one ends, the kernel leaves its lock to the first that waits, and the others wait
// for that one: here to whichever of them finds out.
static long pi_lock_shared(_Atomic uint32_t *word, uint32_t me, int try_only, int waited, const struct timespec *until, clockid_t clock) {
  int marked = 0;     // FUTEX_WAITERS is from here
  uint32_t dead = 0;  // an owner that had ended already, looked at again for a while after [since]
  int behind = 0;     // somebody slept for that one's lock, and is to have it first
  struct timespec since;
  for (uint32_t v = atomic_load(word);;) {
    uint32_t owner = v & FUTEX_TID_MASK;
    if (owner == me) return -EDEADLK;
    if (!owner) {
      // One that slept keeps FUTEX_WAITERS for the others that may, so that its unlock is a call too and wakes the next.
      if (atomic_compare_exchange_strong(word, &v, v | me | (waited || marked || dead ? FUTEX_WAITERS : 0))) return 0;
      continue;
    }
    if (dead && owner != dead) waited = 1;  // left to another, behind which this one stood
    // Before giving up as well: this one may have been woken in place of another that sleeps on.
    if (!(v & FUTEX_WAITERS)) {
      if (!atomic_compare_exchange_strong(word, &v, v | FUTEX_WAITERS)) continue;
      v |= FUTEX_WAITERS;
      marked = 1;
    }
    int64_t slice = 500000000, left = until ? pi_nanos_until(until, clock) : slice;
    if (!pi_lives_anywhere(owner)) {
      if (waited) {
        if (atomic_compare_exchange_strong(word, &v, me | FUTEX_WAITERS | FUTEX_OWNER_DIED)) return 0;
        continue;
      }
      long asleep = pi_asleep(word, v);
      if (asleep == -EAGAIN) {
        v = atomic_load(word);
        continue;
      }
      if (try_only && asleep > 0) return -EAGAIN;  // the lock is one of theirs for the kernel
      if (asleep <= 0 && !behind && (marked || try_only)) return -ESRCH;
      if (asleep > 0 && !behind) {  // the first of them takes it now, not at the end of its sleep
        behind = 1;
        pi_kernel(word, FUTEX_WAKE, 1, NULL, NULL, 0);
      }
      if (!dead) {
        dead = owner;
        clock_gettime(CLOCK_MONOTONIC, &since);
      }
      if (until && left <= 0) return behind ? -ETIMEDOUT : -ESRCH;
      // Nobody asleep, though somebody set FUTEX_WAITERS: long gone, or awake just now to take the lock.
      if (-pi_nanos_until(&since, CLOCK_MONOTONIC) >= (behind ? 1000000000 : 250000000)) {
        if (!behind) return -ESRCH;
        waited = 1;  // who slept has not come for it
        continue;
      }
      // Not on the lock's word, where another that came late would take this one for a waiter.
      uint32_t none = 0;
      pi_kernel(&none, FUTEX_WAIT | FUTEX_PRIVATE_FLAG, 0, &(struct timespec){.tv_nsec = until && left < 5000000 ? left : 5000000}, NULL, 0);
      v = atomic_load(word);
      continue;
    }
    if (try_only) return -EAGAIN;
    if (left <= 0) return -ETIMEDOUT;
    if (left < slice) slice = left;
    pi_kernel(word, FUTEX_WAIT, v, &(struct timespec){.tv_nsec = slice}, NULL, 0);
    waited = 1;
    v = atomic_load(word);
  }
}
static long pi_unlock_shared(_Atomic uint32_t *word, uint32_t me) {
  uint32_t v = atomic_load(word);
  do {
    if ((v & FUTEX_TID_MASK) != me) return -EPERM;
  } while (!atomic_compare_exchange_strong(word, &v, 0));
  pi_kernel(word, FUTEX_WAKE, 1, NULL, NULL, 0);
  return 0;
}
// The kernel wakes a waiter of FUTEX_WAIT_REQUEUE_PI with the second futex's lock in its hands. Here it takes the lock
// itself once it is woken, before the call returns: the same for the caller, but that all of those that
// FUTEX_CMP_REQUEUE_PI would move to the lock's queue wake to stand in it.
static long pi_wait_requeue(uint32_t *addr, int operation, uint32_t val, const struct timespec *until, uint32_t *lock, uint32_t me) {
  int flags = operation & (FUTEX_PRIVATE_FLAG | FUTEX_CLOCK_REALTIME);
  long r;
  while ((r = pi_kernel(addr, FUTEX_WAIT_BITSET | flags, val, until, NULL, FUTEX_BITSET_MATCH_ANY)) == -EINTR) {}
  if (r) return r;
  clockid_t clock = flags & FUTEX_CLOCK_REALTIME ? CLOCK_REALTIME : CLOCK_MONOTONIC;
  return (flags & FUTEX_PRIVATE_FLAG ? pi_lock : pi_lock_shared)((_Atomic uint32_t *)lock, me, 0, 1, until, clock);
}
// A futex call with the kernel's arguments (val2: a time, or FUTEX_CMP_REQUEUE_PI's second number): 1 when it is
// answered here, in [answer], minus the error's number for one; 0 when it is the kernel's to answer.
__attribute__((visibility("hidden"))) int bionic_linux_futex(uint32_t *addr, int operation, uint32_t val, const void *val2,
                                                             uint32_t *addr2, uint32_t val3, long *answer) {
  int op = operation & FUTEX_CMD_MASK, realtime = (operation & FUTEX_CLOCK_REALTIME) != 0, shared = !(operation & FUTEX_PRIVATE_FLAG);
  int requeues = op == FUTEX_WAIT_REQUEUE_PI || op == FUTEX_CMP_REQUEUE_PI;
  if (!requeues && op != FUTEX_LOCK_PI && op != FUTEX_LOCK_PI2 && op != FUTEX_TRYLOCK_PI && op != FUTEX_UNLOCK_PI) return 0;
  // A forked child's own numbers are the kernel's, but in a word it shares the parent's are not.
  pid_t pid = shared ? own_pid : getpid();
  if (bionic_tid_swap(pid) == pid) return 0;
  uint32_t me = (uint32_t)bionic_gettid() & FUTEX_TID_MASK;
  _Atomic uint32_t *word = (_Atomic uint32_t *)addr;
  const struct timespec *until = op == FUTEX_LOCK_PI || op == FUTEX_LOCK_PI2 || op == FUTEX_WAIT_REQUEUE_PI ? val2 : NULL;
  clockid_t clock = op == FUTEX_LOCK_PI || realtime ? CLOCK_REALTIME : CLOCK_MONOTONIC;
  int more = (int)(intptr_t)val2;
  if (realtime && op != FUTEX_LOCK_PI2 && op != FUTEX_WAIT_REQUEUE_PI) *answer = -ENOSYS;
  else if (((uintptr_t)addr & 3) || (until && !pi_is_time(until))) *answer = -EINVAL;
  else if (requeues && (((uintptr_t)addr2 & 3) || addr2 == addr)) *answer = -EINVAL;
  else if (requeues && !addr2) *answer = -EFAULT;
  else if (op == FUTEX_WAIT_REQUEUE_PI) *answer = pi_wait_requeue(addr, operation, val, until, addr2, me);
  else if (op == FUTEX_CMP_REQUEUE_PI)
    *answer = val != 1 || more < 0 ? -EINVAL
              : pi_kernel(addr, FUTEX_CMP_REQUEUE | (operation & FUTEX_PRIVATE_FLAG), more == INT32_MAX ? (uint32_t)more : (uint32_t)more + 1, NULL, addr2, val3);
  else if (op == FUTEX_UNLOCK_PI) *answer = (shared ? pi_unlock_shared : pi_unlock)(word, me);
  else *answer = (shared ? pi_lock_shared : pi_lock)(word, me, op == FUTEX_TRYLOCK_PI, 0, until, clock);
  return 1;
}

// The kernel's, or the seals of a region of shared memory (../sharedmem.c), plus F_OWNER_TID translation.
static int s_fcntl(int fd, int cmd, long arg) {
  if (cmd == 1034 /* F_GET_SEALS */) {
    int saved = errno, seals = sharedmem_seals(fd);
    if (seals >= 0) return errno = saved, seals;
    errno = saved;
  }
  if (cmd == F_SETOWN_EX && arg) {
    const struct f_owner_ex *ex = (const struct f_owner_ex *)arg;
    if (ex->type == F_OWNER_TID && ex->pid > 0) {
      struct f_owner_ex copy = *ex;
      copy.pid = bionic_tid_swap(copy.pid);
      return fcntl(fd, cmd, &copy);
    }
  }
  int r = fcntl(fd, cmd, arg);
  if (r == 0 && cmd == F_GETOWN_EX && arg) {
    struct f_owner_ex *ex = (struct f_owner_ex *)arg;
    if (ex->type == F_OWNER_TID && ex->pid > 0) ex->pid = bionic_tid_swap(ex->pid);
  }
  return r;
}
// Whether all of [p] can be read, up to PATH_MAX: a call with a path that cannot is the kernel's, which answers EFAULT.
// rt_sigprocmask reads its 8 bytes before it refuses the first argument, and changes nothing.
static int is_readable_path(const char *p) {
  int saved = errno, readable = 0;
  for (size_t n = 0; n < PATH_MAX; n++) {
    uintptr_t at = (uintptr_t)(p + n);
    if (at < 8 || ((!n || !(at & 4095)) && syscall(SYS_rt_sigprocmask, -1, at & ~(uintptr_t)7, NULL, 8) && errno == EFAULT)) break;
    if (!p[n]) {
      readable = 1;
      break;
    }
  }
  errno = saved;
  return readable;
}
// Whether [p] is in /proc, by its name, or from the folder it starts at.
int bionic_is_proc_path(int dirfd, const char *p) {
  if (!is_readable_path(p) || !*p) return 0;
  char at[256];
  if (p[0] == '/') {
    return !strncmp(p, "/proc", 5) && (p[5] == 0 || p[5] == '/');
  } else {
    int saved = errno;
    long n;
    if (dirfd == AT_FDCWD) {
      n = syscall(SYS_getcwd, at, sizeof at);
    } else {
      char link[48];
      snprintf(link, sizeof link, "/proc/self/fd/%d", dirfd);
      n = dirfd < 0 ? -1 : syscall(SYS_readlinkat, AT_FDCWD, link, at, sizeof at - 1);
      if (n >= 0) at[n] = 0;
    }
    errno = saved;
    return n > 0 && !strncmp(at, "/proc", 5) && (at[5] == 0 || at[5] == '/');
  }
}
// readlinkat of a link in /proc: the answer or minus the error's number. The kernel copies it to [out], which may not be
// there (EFAULT), and touches nothing behind it.
long bionic_proc_readlinkat(int dirfd, const char *p, char *out, size_t size) {
  int saved = errno;
  char link[PATH_MAX];
  if ((int)size <= 0) return -EINVAL;
  long r = readlinkat(dirfd, p, link, size < sizeof link ? size : sizeof link);
  if (r < 0) r = -errno;
  if (r > 0) {
    struct iovec from = {link, (size_t)r}, to = {out, (size_t)r};
    long n = syscall(SYS_process_vm_writev, (long)getpid(), &from, 1L, &to, 1L, 0L);
    if (n < 0 && errno != EFAULT) memcpy(out, link, (size_t)r);  // a kernel or a sandbox without the call
    else if (n != r) r = -EFAULT;
  }
  errno = saved;
  return r;
}
// Whether libdevicepaths.so's functions, with some 20 KB of paths in their frames, have room where this runs: a handler on a
// small alternate signal stack has not, where the kernel's call needs next to nothing. One set with
// SS_AUTODISARM looks like none from its handler, and is not measured.
static int has_room_for_paths(void) {
  stack_t s;
  char here;
  return sigaltstack(NULL, &s) || !(s.ss_flags & SS_ONSTACK) || (uintptr_t)&here - (uintptr_t)s.ss_sp >= 40 * 1024;
}
// The kernel's, but for signals and masks (../bionic_signals.c), tid-aligned calls, /proc's files (opened and links read),
// and F_GET_SEALS.
static long s_syscall(long n, long a, long b, long c, long d, long e, long f) {
  long r;
  if (signal_syscall(n, a, b, c, d, &r)) return r < 0 ? -1 : r;
  if (n == SYS_gettid) return bionic_gettid();
  if (n == SYS_set_tid_address) {
    r = syscall(SYS_set_tid_address, a);
    return r > 0 ? bionic_tid_swap((pid_t)r) : r;
  }
  if (n == SYS_fcntl && (b == 1034 /* F_GET_SEALS */ || b == F_SETOWN_EX || b == F_GETOWN_EX)) return s_fcntl((int)a, (int)b, c);
  if (n == SYS_clock_gettime || n == SYS_clock_getres || n == SYS_clock_nanosleep || n == SYS_timer_create) a = bionic_clock_swap((clockid_t)a);
  if ((n == SYS_openat || n == SYS_readlinkat) && bionic_tid_swap(own_pid) != own_pid && has_room_for_paths() && bionic_is_proc_path((int)a, (const char *)b)) {
    if (n == SYS_openat) return openat((int)a, (const char *)b, (int)c, (mode_t)d);
    r = bionic_proc_readlinkat((int)a, (const char *)b, (char *)c, (size_t)d);
    if (r >= 0) return r;
    errno = (int)-r;
    return -1;
  }
#ifdef SYS_open  // x86_64's
  if (n == SYS_open || n == SYS_readlink) return s_syscall(n == SYS_open ? SYS_openat : SYS_readlinkat, AT_FDCWD, a, b, c, 0, 0);
#endif
  if (n == SYS_ptrace) {
    if (bionic_ptrace_is_ignored((int)a)) return 0;
    b = bionic_tid_swap((pid_t)b);
  }
  if (n == SYS_wait4) {
    r = syscall(n, bionic_tid_swap((pid_t)a), b, c, d);
    return bionic_tid_swap((pid_t)r);
  }
  if (n == SYS_waitid) {  // the kernel's has the rusage as well
    r = syscall(n, a, (int)a == P_PID ? bionic_tid_swap((pid_t)b) : b, c, d, e);
    if (!r && c) ((siginfo_t *)c)->si_pid = bionic_tid_swap(((siginfo_t *)c)->si_pid);
    return r;
  }
  if (n == SYS_timer_create && b) {
    const struct sigevent *sev = (const struct sigevent *)b;
    if (sev->sigev_notify == SIGEV_THREAD_ID && sev->_sigev_un._tid > 0) {
      struct sigevent copy = *sev;
      copy._sigev_un._tid = bionic_tid_swap(copy._sigev_un._tid);
      return syscall(n, a, (long)&copy, c, d, e, f);
    }
  }
#ifdef SYS_perf_event_open
  if (n == SYS_perf_event_open && !(e & 4 /* PERF_FLAG_PID_CGROUP */) && (pid_t)b > 0) b = bionic_tid_swap((pid_t)b);
#endif
  if ((n == SYS_setpriority || n == SYS_getpriority) && a == PRIO_PROCESS && (pid_t)b > 0) b = bionic_tid_swap((pid_t)b);
#ifdef SYS_ioprio_set
  if ((n == SYS_ioprio_set || n == SYS_ioprio_get) && a == 1 /* IOPRIO_WHO_PROCESS */ && (pid_t)b > 0) b = bionic_tid_swap((pid_t)b);
#endif
  if ((n == SYS_sched_setaffinity || n == SYS_sched_getaffinity || n == SYS_sched_getparam || n == SYS_sched_setparam ||
       n == SYS_sched_getscheduler || n == SYS_sched_setscheduler || n == SYS_sched_rr_get_interval
#ifdef SYS_sched_setattr
       || n == SYS_sched_setattr
#endif
#ifdef SYS_sched_getattr
       || n == SYS_sched_getattr
#endif
      ) && (pid_t)a > 0) a = bionic_tid_swap((pid_t)a);
  if (n == SYS_futex && bionic_linux_futex((uint32_t *)a, (int)b, (uint32_t)c, (const void *)d, (uint32_t *)e, (uint32_t)f, &r)) {
    if (r >= 0) return r;
    errno = (int)-r;
    return -1;
  }
  return syscall(n, a, b, c, d, e, f);
}

static size_t s_fwrite(const void *p, size_t a, size_t b, FILE *f) { return fwrite(p, a, b, bionic_file(f)); }
// FORTIFY's fwrite (React Native's glog writes through it): bionic aborts when the write would read past the buffer.
static size_t s_fwrite_chk(const void *p, size_t a, size_t b, FILE *f, size_t buf_size) {
  if (b && a > buf_size / b) {
    dprintf(bionic_log_fd(), "[apksim] __fwrite_chk: %zu * %zu bytes read past a %zu-byte buffer\n", a, b, buf_size);
    abort();
  }
  return s_fwrite(p, a, b, f);
}
// Bionic's fortify entry points glibc lacks or declares differently (glibc's __fgets_chk and __fread_chk take their
// arguments in another order, so finding them by name would be wrong), assert, h_errno and libandroid's ATrace
// (issue 829). Like bionic, a call that would go past the compiler's buffer size aborts.
static void fortify_fatal(const char *fn, size_t n, size_t c) {
  dprintf(bionic_log_fd(), "F/libc: FORTIFY: %s: prevented %zu-byte access past a %zu-byte buffer\n", fn, n, c);
  abort();
}
static void *s_memchr_chk(const void *s, int ch, size_t n, size_t c) {
  if (n > c) fortify_fatal("memchr", n, c);
  return memchr(s, ch, n);
}
static char *s_strncpy_chk2(char *d, const char *s, size_t n, size_t dst_len, size_t src_len) {
  if (n > dst_len) fortify_fatal("strncpy", n, dst_len);
  if (n > src_len && strnlen(s, src_len) == src_len) fortify_fatal("strncpy (read)", n, src_len);
  return strncpy(d, s, n);
}
static char *s_fgets_chk(char *d, int n, FILE *f, size_t c) {
  if (n < 0 || (size_t)n > c) fortify_fatal("fgets", (size_t)n, c);
  return fgets(d, n, bionic_file(f));
}
static size_t s_fread_chk(void *b, size_t size, size_t count, FILE *f, size_t c) {
  size_t total;
  if (__builtin_mul_overflow(size, count, &total) || total > c) fortify_fatal("fread", total, c);
  return fread(b, size, count, bionic_file(f));
}
static ssize_t s_pread_chk(int fd, void *b, size_t n, off_t off, size_t c) {
  if (n > c) fortify_fatal("pread", n, c);
  return pread(fd, b, n, off);
}
static ssize_t s_write_chk(int fd, const void *b, size_t n, size_t c) {
  if (n > c) fortify_fatal("write", n, c);
  return write(fd, b, n);
}
static ssize_t s_pwrite_chk(int fd, const void *b, size_t n, off_t off, size_t c) {
  if (n > c) fortify_fatal("pwrite", n, c);
  return pwrite(fd, b, n, off);
}
static ssize_t s_readlink_chk(const char *p, char *b, size_t n, size_t c) {
  if (n > c) fortify_fatal("readlink", n, c);
  return readlink(p, b, n);
}
// The 64-bit names and those glibc never had. Its own __poll_chk, __ppoll_chk and __recvfrom_chk take the same arguments.
static ssize_t s_sendto_chk(int fd, const void *b, size_t n, size_t c, int flags, const struct sockaddr *a, socklen_t alen) {
  if (n > c) fortify_fatal("sendto", n, c);
  return sendto(fd, b, n, flags, a, alen);
}
static void *s_memrchr_chk(const void *s, int ch, size_t n, size_t c) {
  if (n > c) fortify_fatal("memrchr", n, c);
  return memrchr(s, ch, n);
}
static mode_t s_umask_chk(mode_t m) {
  if (m & ~0777) fortify_fatal("umask", m, 0777);
  return umask(m);
}
static int s_ppoll64_chk(struct pollfd *fds, nfds_t n, const struct timespec *t, const sigset_t *mask, size_t c) {
  if (n > c / sizeof *fds) fortify_fatal("ppoll64", n * sizeof *fds, c);
  return ppoll(fds, n, t, mask);
}
static void s_assert2(const char *file, int line, const char *fn, const char *msg) {
  dprintf(bionic_log_fd(), "F/libc: %s:%d: %s: assertion \"%s\" failed\n", file, line, fn, msg);
  abort();
}
static int *s_get_h_errno(void) { return __h_errno_location(); }
static int s_fputs(const char *s, FILE *f) { return fputs(s, bionic_file(f)); }
static int s_fputc(int c, FILE *f) { return fputc(c, bionic_file(f)); }
static int s_fflush(FILE *f) { return fflush(f ? bionic_file(f) : NULL); }
static int s_vfprintf(FILE *f, const char *fmt, va_list v) { return vfprintf(bionic_file(f), fmt, v); }
static int s_fprintf(FILE *f, const char *fmt, ...) {
  va_list v;
  va_start(v, fmt);
  int r = vfprintf(bionic_file(f), fmt, v);
  va_end(v);
  return r;
}
// The rest of stdio that takes a FILE, and glibc's C99 scanf (the plain symbol reads `%as` as GNU's allocating one).
static int s_vfscanf(FILE *f, const char *fmt, va_list v) { return vfscanf(bionic_file(f), fmt, v); }
static int s_vfwprintf(FILE *f, const wchar_t *fmt, va_list v) { return vfwprintf(bionic_file(f), fmt, v); }
static int s_vfwscanf(FILE *f, const wchar_t *fmt, va_list v) { return vfwscanf(bionic_file(f), fmt, v); }
#define FORMATTED(name, C) \
  static int s_f##name(FILE *f, const C *fmt, ...) { \
    va_list v; \
    va_start(v, fmt); \
    int r = s_vf##name(f, fmt, v); \
    va_end(v); \
    return r; \
  }
FORMATTED(scanf, char) FORMATTED(wprintf, wchar_t) FORMATTED(wscanf, wchar_t)
// Android's syslog goes to the log, as ../bionic.c's does; glibc's to a /dev/log no container has.
static void s_vsyslog(int priority, const char *f, va_list v) {
  static const char android[] = {7, 7, 7, 6, 5, 4, 4, 3};  // LOG_EMERG, ALERT, CRIT: FATAL ... DEBUG
  s_log_vprint(android[priority & 7], "syslog", f, v);
}
static void s_syslog(int priority, const char *f, ...) {
  va_list v;
  va_start(v, f);
  s_vsyslog(priority, f, v);
  va_end(v);
}
static void *s_null(void) { return NULL; }
// An app's descriptors are never a terminal on a device; here 0 to 2 can be. glibc's termios is 60 bytes, bionic's 36.
static int s_no_terminal(int fd) {
  if (fcntl(fd, F_GETFD) >= 0) errno = ENOTTY;
  return -1;
}

// A library's data is a copy here, not its file's pages (load_segment). MADV_DONTNEED, which on a device has them read from
// the file again when they are next used, would leave zeros: Dart's debug VM does it to the snapshot in libflutter.so. So
// the pages with bytes of a loaded file keep what they hold; the rest of a range (.bss, any other memory) is the kernel's.
static int s_madvise(void *addr, size_t len, int advice) {
  uintptr_t page = (uintptr_t)getpagesize(), at = (uintptr_t)addr, end = (at + len + page - 1) & ~(page - 1);
  if (advice != MADV_DONTNEED || at % page || end <= elf_arena_lo || at >= elf_arena_hi) return madvise(addr, len, advice);
  while (at < end) {
    uintptr_t from = end, to = end;  // the next pages to keep
    for (Module *m = elf_modules(); m; m = m->next) {
      const ElfW(Phdr) *p = m->phdr;
      for (int i = 0; i < m->phnum; i++) {
        if (p[i].p_type != PT_LOAD || !p[i].p_filesz) continue;
        uintptr_t lo = (m->base + p[i].p_vaddr) & ~(page - 1);
        uintptr_t hi = (m->base + p[i].p_vaddr + p[i].p_filesz + page - 1) & ~(page - 1);
        if (hi > at && lo < from) from = lo > at ? lo : at, to = hi;
      }
    }
    if (from > at && madvise((void *)at, from - at, advice)) return -1;
    at = to;
  }
  return 0;
}

// The kernel's, but for what a region of shared memory still allows (../sharedmem.c). A map to read of one that may no
// longer be written is made from a descriptor open for reading only, so that mprotect cannot give it back: EACCES. The
// kernel does not refuse it for a private map, nor PROT_EXEC for any.
static void *s_mmap(void *addr, size_t len, int prot, int flags, int fd, off_t off) {
  int may = flags & MAP_ANONYMOUS || fd < 0 ? PROT_WRITE : sharedmem_limit(fd, len, prot);
  if (may < 0) {
    errno = -may;
    return MAP_FAILED;
  }
  int reader = -1;
  if (!(may & PROT_WRITE)) {
    char path[32];
    snprintf(path, sizeof path, "/proc/self/fd/%d", fd);
    reader = open(path, O_RDONLY | O_CLOEXEC);
  }
  void *p = mmap(addr, len, prot, flags, reader < 0 ? fd : reader, off);
  int e = errno;
  if (reader >= 0) close(reader);
  errno = e;
  return p;
}

// setjmp: bionic's jmp_buf is 88 bytes on x86_64 and 256 on arm64, while glibc's setjmp and sigsetjmp also save the
// signal mask after the registers, 200 and 312 bytes in all: past the end of Android's buffer (libpng keeps one in its
// png_struct). glibc's _setjmp saves the registers only (68 and 180 bytes), and the mask is the JVM's anyway: the
// sigprocmask (../bionic_signals.c) never changes it. glibc has no `sigsetjmp` symbol (a macro there), so that one was missing too.
// These must be glibc's own entry points, not wrappers: setjmp returns twice into its caller's frame.
// So is this one, by name: built with FORTIFY, as Ubuntu's gcc does by default, <setjmp.h> makes longjmp __longjmp_chk, which
// aborts for a jump to another stack at a lower address: a coroutine library makes those, and so does a thread that ends on
// a stack of its own (leave_thread). Bionic has no such check.
extern void unchecked_longjmp(struct __jmp_buf_tag *there, int value) __asm__("_longjmp") __attribute__((noreturn));

// ---------------------------------------------------------------- pthread
// Android's pthread_mutex_t is 40 bytes and pthread_attr_t 56; glibc's are 48 and 64 on arm64 (on x86_64 they match,
// so glibc's functions take Android's mutexes and attributes as they are). On arm64 each such object holds a pointer
// to a real glibc one, made on first use, which also handles Android's all-zero static initialisers, as ../bionic.c
// does on macOS. Condition variables are boxed the same way on both, for alignment (below); rwlocks and barriers use
// 32-bit atomics in glibc and stay glibc's own.
typedef struct { _Atomic(void *) host; } Shell;

// Android's mutexes and condition variables are only int-aligned, while an atomic pointer must be 8-byte aligned:
// 40 bytes leave an aligned slot.
static inline Shell *shell_of(void *object) { return (Shell *)(((uintptr_t)object + 7) & ~7UL); }
static inline int is_static_init(void *p) { return (uintptr_t)p < 0x100000; }

#ifdef __aarch64__



static pthread_mutex_t *host_mutex(void *m) {
  Shell *s = shell_of(m);
  void *h = atomic_load(&s->host);
  if (!is_static_init(h)) return h;
  pthread_mutex_t *n = malloc(sizeof *n);
  pthread_mutexattr_t a;
  pthread_mutexattr_init(&a);
  // Android's static initialisers put the mutex type in the first word, in bits 14-15.
  int kind = (*(int *)m >> 14) & 3;
  pthread_mutexattr_settype(&a, kind == 1 ? PTHREAD_MUTEX_RECURSIVE : kind == 2 ? PTHREAD_MUTEX_ERRORCHECK : PTHREAD_MUTEX_NORMAL);
  pthread_mutex_init(n, &a);
  pthread_mutexattr_destroy(&a);
  if (atomic_compare_exchange_strong(&s->host, &h, n)) return n;
  pthread_mutex_destroy(n);
  free(n);
  return atomic_load(&s->host);
}
// pthread_mutexattr_t is 8 bytes on both, so the attribute is glibc's own and passes straight through.
static int s_mutex_init(void *m, const pthread_mutexattr_t *attr) {
  pthread_mutex_t *n = malloc(sizeof *n);
  int r = pthread_mutex_init(n, attr);
  atomic_store(&shell_of(m)->host, n);
  return r;
}
static int s_mutex_destroy(void *m) {
  void *h = atomic_exchange(&shell_of(m)->host, NULL);
  if (!is_static_init(h)) {
    pthread_mutex_destroy(h);
    free(h);
  }
  return 0;
}
static int s_mutex_lock(void *m) { return pthread_mutex_lock(host_mutex(m)); }
static int s_mutex_trylock(void *m) { return pthread_mutex_trylock(host_mutex(m)); }
static int s_mutex_unlock(void *m) { return pthread_mutex_unlock(host_mutex(m)); }
static int s_mutex_timedlock(void *m, const struct timespec *t) { return pthread_mutex_timedlock(host_mutex(m), t); }
static int s_mutex_clocklock(void *m, clockid_t c, const struct timespec *t) { return pthread_mutex_clocklock(host_mutex(m), c, t); }

// pthread_attr_t: Android's 56 bytes hold a pointer to a glibc attribute made by pthread_attr_init (or
// pthread_getattr_np), and freed by pthread_attr_destroy.
static pthread_attr_t *host_attr(void *a) { return a ? atomic_load(&shell_of(a)->host) : NULL; }
static int s_attr_init(void *a) {
  pthread_attr_t *h = malloc(sizeof *h);
  int r = pthread_attr_init(h);
  atomic_store(&shell_of(a)->host, h);
  return r;
}
static int s_attr_destroy(void *a) {
  pthread_attr_t *h = atomic_exchange(&shell_of(a)->host, NULL);
  if (h) {
    pthread_attr_destroy(h);
    free(h);
  }
  return 0;
}
static int s_getattr_np(pthread_t t, void *a) {
  pthread_attr_t *h = malloc(sizeof *h);
  int r = pthread_getattr_np(t, h);
  if (r) {
    free(h);
    return r;
  }
  atomic_store(&shell_of(a)->host, h);
  return 0;
}
#define ATTR1(name, T) static int s_attr_##name(void *a, T v) { return pthread_attr_##name(host_attr(a), v); }
#define ATTR2(name, T, U) static int s_attr_##name(void *a, T v, U w) { return pthread_attr_##name(host_attr(a), v, w); }
ATTR1(setdetachstate, int) ATTR1(getdetachstate, int *) ATTR1(setstacksize, size_t) ATTR1(getstacksize, size_t *)
ATTR2(setstack, void *, size_t) ATTR2(getstack, void **, size_t *) ATTR1(setguardsize, size_t) ATTR1(getguardsize, size_t *)
ATTR1(setschedparam, const struct sched_param *) ATTR1(getschedparam, struct sched_param *) ATTR1(setschedpolicy, int)
ATTR1(getschedpolicy, int *) ATTR1(setinheritsched, int) ATTR1(getinheritsched, int *) ATTR1(setscope, int) ATTR1(getscope, int *)
#endif

#ifndef __aarch64__
// glibc's own on x86_64, whose type is in __kind (the int at 16), once a static initialiser's is there: Android has it
// in bits 14-15 of the first int, which is glibc's lock word, so the first lock waited for ever. No other mutex's lock
// word is either number: it is 0 to 2, or a thread's id in one whose kind has more bits (robust, priority inheriting).
static pthread_mutex_t *host_mutex(void *m) {
  _Atomic int *lock = m, *kind = (_Atomic int *)((char *)m + 16);
  int v = atomic_load_explicit(lock, memory_order_relaxed);
  if ((v == 1 << 14 || v == 2 << 14) && !(atomic_load(kind) & ~3)) {
    atomic_store(kind, v >> 14);  // PTHREAD_MUTEX_RECURSIVE and _ERRORCHECK: 1 and 2 on both
    atomic_compare_exchange_strong(lock, &v, 0);
  }
  return m;
}
static int s_mutex_lock(void *m) { return pthread_mutex_lock(host_mutex(m)); }
static int s_mutex_trylock(void *m) { return pthread_mutex_trylock(host_mutex(m)); }
static int s_mutex_timedlock(void *m, const struct timespec *t) { return pthread_mutex_timedlock(host_mutex(m), t); }
static int s_mutex_clocklock(void *m, clockid_t c, const struct timespec *t) { return pthread_mutex_clocklock(host_mutex(m), c, t); }
#endif

// A thread has its maker's signal mask (../bionic_signals.c).
typedef struct { void *(*fn)(void *); void *arg, *signals; } ThreadStart;
// pthread_exit goes back to where the thread began. glibc's own unwinds the stack to get there, and would run the C++
// destructors and handlers on the way once libgcc knows the app's frames (know_modules); Android's runs none.
static __thread jmp_buf *beginning;
static __thread void *exit_value;
static void *thread_start(void *p) {
  ThreadStart s = *(ThreadStart *)p;
  free(p);
  signals_begin(s.signals);
  jmp_buf here;
  if (_setjmp(here)) return exit_value;
  beginning = &here;
  void *value = s.fn(s.arg);
  beginning = NULL;  // the keys' destructors run after this frame
  return value;
}
void leave_thread(void *value) {
  if (!beginning) return;
  jmp_buf *there = beginning;
  beginning = NULL;
  exit_value = value;
  unchecked_longjmp(*there, 1);
}
static int s_pthread_create(pthread_t *t, void *a, void *(*fn)(void *), void *arg) {
#ifdef __aarch64__
  const pthread_attr_t *h = host_attr(a);
#else
  const pthread_attr_t *h = a;
#endif
  ThreadStart *s = malloc(sizeof *s);
  if (!s) return EAGAIN;
  void *signals = signals_new_thread();
  *s = (ThreadStart){fn, arg, signals};
  int r = pthread_create(t, h, thread_start, s);
  signals_made(signals, r ? 0 : *t, r);
  if (r) free(s);
  return r;
}
// C11's, over the two above.
static int s_thrd_create(pthread_t *t, int (*fn)(void *), void *arg) {
  int r = s_pthread_create(t, NULL, (void *(*)(void *))fn, arg);  // thrd_join takes the low half of what it returns
  return !r ? 0 : r == ENOMEM ? 3 : 2;  // thrd_success, thrd_nomem, thrd_error, on both
}
static void s_thrd_exit(int value) { bionic_pthread_exit((void *)(uintptr_t)value); }

// pthread_cond_t is 48 bytes on both, but bionic's is only int-aligned while glibc uses 64-bit atomics on its
// sequence counters: one at an address that is 4 mod 8 (after an int in a struct) faults with SIGBUS on arm64, and on
// x86_64 when the atomic straddles a cache line (Rosetta, and kernels with split-lock detection).
// So condition variables are boxed too: a glibc one made on first use (Android's all-zero static initialiser) or
// by pthread_cond_init with its attribute (the clock), which is glibc's own (pthread_condattr_t is 8 bytes on both).
// Android's static initialisers: PTHREAD_COND_INITIALIZER is all zeros, PTHREAD_COND_INITIALIZER_MONOTONIC_NP has 2
// in its first int. That int is the host slot's low half when the object is 8-aligned (read from h, the slot's value
// already loaded atomically), else the int just before the slot, which nothing else writes.
static pthread_cond_t *host_cond(void *c) {
  Shell *s = shell_of(c);
  void *h = atomic_load(&s->host);
  if (!is_static_init(h)) return h;
  pthread_cond_t *n = malloc(sizeof *n);
  pthread_condattr_t a;
  pthread_condattr_init(&a);
  uintptr_t first = (void *)shell_of(c) == c ? (uintptr_t)h : (uint32_t)*(int *)c;
  if (first & 2) pthread_condattr_setclock(&a, CLOCK_MONOTONIC);
  pthread_cond_init(n, &a);
  pthread_condattr_destroy(&a);
  if (atomic_compare_exchange_strong(&s->host, &h, n)) return n;
  pthread_cond_destroy(n);
  free(n);
  return atomic_load(&s->host);
}
static int s_cond_init(void *c, const pthread_condattr_t *attr) {
  pthread_cond_t *n = malloc(sizeof *n);
  int r = pthread_cond_init(n, attr);
  atomic_store(&shell_of(c)->host, n);
  return r;
}
static int s_cond_destroy(void *c) {
  pthread_cond_t *h = atomic_exchange(&shell_of(c)->host, NULL);
  if (!is_static_init(h)) {
    pthread_cond_destroy(h);
    free(h);
  }
  return 0;
}
static int s_cond_signal(void *c) { return pthread_cond_signal(host_cond(c)); }
static int s_cond_broadcast(void *c) { return pthread_cond_broadcast(host_cond(c)); }
static int s_cond_wait(void *c, void *m) { return pthread_cond_wait(host_cond(c), host_mutex(m)); }
static int s_cond_timedwait(void *c, void *m, const struct timespec *t) { return pthread_cond_timedwait(host_cond(c), host_mutex(m), t); }
static int s_cond_clockwait(void *c, void *m, clockid_t k, const struct timespec *t) {
  return pthread_cond_clockwait(host_cond(c), host_mutex(m), k, t);
}
static int s_cond_timedwait_monotonic(void *c, void *m, const struct timespec *t) {
  return pthread_cond_clockwait(host_cond(c), host_mutex(m), CLOCK_MONOTONIC, t);
}

// Unnamed semaphores (issue 848): glibc's work, but bionic's sem_t is 16 bytes and only int-aligned, while glibc's
// keeps a 64-bit atomic at its start (a fault on arm64 at an address that is 4 mod 8, as for condition variables). So
// each holds a pointer to a glibc sem_t, made by sem_init or, for one left all zeros, on first use with a count of 0.
static sem_t *host_sem(void *s) {
  Shell *sh = shell_of(s);
  void *h = atomic_load(&sh->host);
  if (h) return h;
  sem_t *n = malloc(sizeof *n);
  sem_init(n, 0, 0);
  if (atomic_compare_exchange_strong(&sh->host, &h, n)) return n;
  sem_destroy(n);
  free(n);
  return atomic_load(&sh->host);
}
static int s_sem_init(void *s, int pshared, unsigned value) {
  if (value > 0x3fffffffu) {  // bionic's SEM_VALUE_MAX (glibc's is INT_MAX)
    errno = EINVAL;
    return -1;
  }
  sem_t *n = malloc(sizeof *n);
  if (sem_init(n, 0, value)) {
    free(n);
    return -1;
  }
  atomic_store(&shell_of(s)->host, n);
  return 0;
}
static int s_sem_destroy(void *s) {
  sem_t *h = atomic_exchange(&shell_of(s)->host, NULL);
  if (h) {
    sem_destroy(h);
    free(h);
  }
  return 0;
}
// bionic's limit is 0x3fffffff, glibc's INT_MAX: a post at bionic's limit fails with EOVERFLOW, as on Android. (Two
// posts racing at the limit can both pass the check; no app counts that high.)
static int s_sem_post(void *s) {
  sem_t *h = host_sem(s);
  int v;
  if (!sem_getvalue(h, &v) && v >= 0x3fffffff) {
    errno = EOVERFLOW;
    return -1;
  }
  return sem_post(h);
}
static int s_sem_wait(void *s) { return sem_wait(host_sem(s)); }
static int s_sem_trywait(void *s) { return sem_trywait(host_sem(s)); }
// As bionic, an available count is taken even when the deadline is invalid or past (glibc checks it first: EINVAL).
static int s_sem_timedwait(void *s, const struct timespec *t) {
  sem_t *h = host_sem(s);
  return sem_trywait(h) == 0 ? 0 : sem_timedwait(h, t);
}
static int s_sem_clockwait(void *s, clockid_t k, const struct timespec *t) {
  sem_t *h = host_sem(s);
  return sem_trywait(h) == 0 ? 0 : sem_clockwait(h, k, t);
}
static int s_sem_timedwait_monotonic(void *s, const struct timespec *t) { return s_sem_clockwait(s, CLOCK_MONOTONIC, t); }
static int s_sem_getvalue(void *s, int *v) { return sem_getvalue(host_sem(s), v); }
// bionic has no named semaphores; glibc's would hand back a sem_t the calls above cannot take.
static void *s_sem_open(const char *name, int flags, ...) { errno = ENOSYS; return NULL; }
static int s_sem_close(void *s) { errno = EINVAL; return -1; }
static int s_sem_unlink(const char *name) { errno = ENOENT; return -1; }


// Destructors registered by loaded code would run after the JVM has torn things down; skip them.
static int s_cxa_atexit(void (*f)(void *), void *a, void *d) { return 0; }
static int s_cxa_finalize(void *d) { return 0; }

// ---------------------------------------------------------------- dynamic loader (as in ../bionic.c)

static int s_dladdr(const void *a, Dl_info *i) {
  Module *m = elf_module_for(a);
  if (!m) return dladdr(a, i);
  i->dli_fname = m->name;
  i->dli_fbase = (void *)m->base;
  i->dli_sname = NULL;
  i->dli_saddr = NULL;
  return 1;
}
typedef struct { uint64_t addr; const char *name; const void *phdr; uint16_t phnum; } APhdrInfo;
static int s_dl_iterate_phdr(int (*cb)(APhdrInfo *, size_t, void *), void *data) {
  for (Module *m = elf_modules(); m; m = m->next) {
    APhdrInfo i = {m->base, m->name, m->phdr, (uint16_t)m->phnum};
    int r = cb(&i, sizeof i, data);
    if (r) return r;
  }
  return 0;
}

#ifdef __x86_64__
// ---------------------------------------------------------------- Go's runtime (x86_64; rawsyscalls.c has arm64's)
// Go keeps each thread's goroutine in a word of the thread's own block, found once per process (runtime/cgo's
// gcc_android.c, inittls). Where dlsym finds android_get_device_api_level, Android 10's mark, it takes bionic's
// TLS_SLOT_APP, %fs:0x10. glibc keeps a pointer to the thread there: a Go library's first call from Java took that for its
// goroutine and crashed. Told that the function is missing, Go does as it did before Android 10: it makes a pthread key and
// looks for the key's value in the 384 words from %fs:0. glibc has its first 32 keys there, and later ones elsewhere.
enum { GO_KEYS = 4 };
static pthread_key_t go_keys[GO_KEYS];
static _Atomic int go_keys_left;
FILE *_Atomic bionic_log_output;
static _Atomic int log_fd = STDERR_FILENO;
int bionic_log_fd(void) { return atomic_load(&log_fd); }

// Kept until a Go library asks, as other libraries' keys could take all the low ones by then.
__attribute__((constructor)) static void keep_go_keys(void) {
  for (int n = 0; n < GO_KEYS && !pthread_key_create(&go_keys[n], NULL); n++) go_keys_left = n + 1;
}

static void keep_log_output(void) {
  int fd = fcntl(STDERR_FILENO, F_DUPFD_CLOEXEC, 3);
  FILE *out = fd < 0 ? NULL : fdopen(fd, "w");
  if (out) setvbuf(out, NULL, _IONBF, 0), atomic_store(&log_fd, fd);
  atomic_store(&bionic_log_output, out);
}

int bionic_is_go_asking(const char *name, const void *caller) {
  if (!name || strcmp(name, "android_get_device_api_level")) return 0;
  Module *m = elf_module_for(caller);
  if (!m || !elf_find(m, "x_cgo_inittls")) return 0;
  // gomobile then puts a pipe over 1 and 2 with a system call of its own, which nothing here sees (bionic_keeps_output),
  // and logs what it reads from it. So from here on the log goes to a copy of the stderr there is now.
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, keep_log_output);
  // Go makes its key next, and pthread_key_create gives the lowest that is free.
  int n = atomic_fetch_sub(&go_keys_left, 1);
  if (n > 0) pthread_key_delete(go_keys[n - 1]);
  return 1;
}

// ---------------------------------------------------------------- the unwinder (x86_64)
// Android's libc has the whole of it (_Unwind_*), and a Rust or C++ library built without its own takes it from there. The
// host's, libgcc's, does the same for frames it can describe. It knows of the libraries that glibc loaded, so before it walks
// the stack it is told where each of the app's keeps its frames' descriptions.
extern void __register_frame_info(const void *frames, void *object);

// Whether the records from [at] on end as libgcc needs, with an empty one, within the module.
static int is_terminated(const Module *m, uintptr_t at) {
  uintptr_t end = m->base + m->size;
  uint32_t length;
  for (; at >= m->base && at + 4 <= end; at += 4 + (uint64_t)length) {
    memcpy(&length, (const void *)at, sizeof length);
    if (!length) return 1;
    if (length == 0xffffffff) return 0;  // a record of 4 GB or more
  }
  return 0;
}

static void know_modules(void) {
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  static Module *newest;  // a module is never unloaded once it has run, and a new one goes to the front
  Module *first = elf_modules();
  if (first == __atomic_load_n(&newest, __ATOMIC_ACQUIRE)) return;
  // A handler that runs here and walks the stack (a library's own rt_sigaction reaches the kernel) would wait for the lock
  // that its thread holds, or for libgcc's: it runs after. The JVM needs the faults.
  sigset_t held, before;
  sigfillset(&held);
  sigdelset(&held, SIGSEGV), sigdelset(&held, SIGBUS), sigdelset(&held, SIGFPE), sigdelset(&held, SIGILL);
  pthread_sigmask(SIG_BLOCK, &held, &before);
  pthread_mutex_lock(&lock);
  first = elf_modules();
  for (Module *m = first; m && m != newest; m = m->next) {
    const ElfW(Phdr) *ph = (const void *)m->phdr;
    for (int i = 0; ph && i < m->phnum; i++) {
      if (ph[i].p_type != PT_GNU_EH_FRAME) continue;
      // Version 1, and .eh_frame's place as a distance from its own field: what every linker writes.
      const uint8_t *header = (const uint8_t *)(m->base + ph[i].p_vaddr);
      if (header[0] != 1 || header[1] != 0x1b) continue;
      int32_t distance;
      memcpy(&distance, header + 4, sizeof distance);
      const uint8_t *frames = header + 4 + distance;
      uint32_t length;
      memcpy(&length, frames, sizeof length);
      void *object = length && is_terminated(m, (uintptr_t)frames) ? calloc(1, 64) : NULL;  // libgcc's struct object, 48 bytes, which it keeps
      if (object) __register_frame_info(frames, object);
    }
  }
  __atomic_store_n(&newest, first, __ATOMIC_RELEASE);
  pthread_mutex_unlock(&lock);
  pthread_sigmask(SIG_SETMASK, &before, NULL);
}

// The exceptions that this unwinder has raised on this thread and that are not over, the newest last: a cleanup may raise and
// catch one of its own. By these _Unwind_Resume tells them from those of an unwinder that a library has to itself. The oldest
// is forgotten when there are more.
// One that was caught may be gone, and its place another's, so its kind is compared too.
enum { RAISED = 16 };
typedef struct { struct _Unwind_Exception *exception; uint64_t kind; void *cleanup; } Raised;
static __thread Raised raised[RAISED];
static __thread int raised_count;

static void forget(struct _Unwind_Exception *exception) {
  int n = 0;
  for (int i = 0; i < raised_count; i++) if (raised[i].exception != exception) raised[n++] = raised[i];
  raised_count = n;
}
static void begin_unwinding(struct _Unwind_Exception *exception) {
  know_modules();
  forget(exception);
  if (raised_count == RAISED) memmove(raised, raised + 1, (size_t)--raised_count * sizeof raised[0]);
  raised[raised_count++] = (Raised){exception, exception->exception_class, (void *)exception->exception_cleanup};
}
static int was_raised(const struct _Unwind_Exception *exception) {
  for (int i = raised_count; i-- > 0;) {
    if (raised[i].exception != exception) continue;
    if (raised[i].kind != exception->exception_class || raised[i].cleanup != (void *)exception->exception_cleanup) return 0;
    return raised_count = i + 1;  // those after it are over by now
  }
  return 0;
}

// A frame's personality asks about it by these, also for an exception of an unwinder that a library has to itself, LLVM's,
// whose context is an object of its own: its first word is its class's table, in that library. libgcc's has the place of a
// register there, on the stack. Of LLVM's nothing can be said, and with no data for the frame a personality passes it by.
static int is_foreign(struct _Unwind_Context *context) { return elf_module_for(*(void **)context) != NULL; }
#define ASKS(result, name) static result s_##name(struct _Unwind_Context *c) { return is_foreign(c) ? (result)0 : _Unwind_##name(c); }
ASKS(_Unwind_Word, GetCFA) ASKS(_Unwind_Ptr, GetIP) ASKS(void *, GetLanguageSpecificData) ASKS(_Unwind_Ptr, GetRegionStart)
ASKS(_Unwind_Ptr, GetDataRelBase) ASKS(_Unwind_Ptr, GetTextRelBase)
static _Unwind_Ptr s_GetIPInfo(struct _Unwind_Context *c, int *before) { return is_foreign(c) ? (*before = 0) : _Unwind_GetIPInfo(c, before); }
static _Unwind_Word s_GetGR(struct _Unwind_Context *c, int i) { return is_foreign(c) ? 0 : _Unwind_GetGR(c, i); }
static void s_SetGR(struct _Unwind_Context *c, int i, _Unwind_Word v) { if (!is_foreign(c)) _Unwind_SetGR(c, i, v); }
static void s_SetIP(struct _Unwind_Context *c, _Unwind_Ptr v) { if (!is_foreign(c)) _Unwind_SetIP(c, v); }

static _Unwind_Reason_Code s_raise_exception(struct _Unwind_Exception *exception) {
  begin_unwinding(exception);
  return _Unwind_RaiseException(exception);
}
static _Unwind_Reason_Code s_resume_or_rethrow(struct _Unwind_Exception *exception) {
  begin_unwinding(exception);
  return _Unwind_Resume_or_Rethrow(exception);
}
static _Unwind_Reason_Code s_forced_unwind(struct _Unwind_Exception *exception, _Unwind_Stop_Fn stop, void *arg) {
  begin_unwinding(exception);
  return _Unwind_ForcedUnwind(exception, stop, arg);
}
static void s_delete_exception(struct _Unwind_Exception *exception) {
  forget(exception);
  _Unwind_DeleteException(exception);
}
static _Unwind_Reason_Code s_backtrace(_Unwind_Trace_Fn trace, void *arg) {
  know_modules();
  return _Unwind_Backtrace(trace, arg);
}
static void *s_find_enclosing_function(void *pc) {
  know_modules();
  return _Unwind_FindEnclosingFunction(pc);
}

// ---------------------------------------------------------------- C++ exceptions (x86_64)
// Android's libc has the C++ unwinder's _Unwind_Resume, and a library built without its own (React Native's Reanimated)
// imports it: its functions call it once they have cleaned up after an exception that passes through them. The host's
// (libgcc) will not do, as it would call the app's libc++_shared with frames of its own kind, and libc++_shared keeps its
// unwinder to itself. But it has what throws an exception again, from where it is called: the frames above are the same, so
// the exception goes on to the handler it was on its way to.
typedef struct { void *thrown; void *rethrow; } Rethrow;  // returned in rax and rdx

// _Unwind_Exception's first field is the exception's class: LLVM's C++, whose last byte tells an exception from a
// reference to one (std::rethrow_exception's).
#define CXX_EXCEPTION 0x434C4E47432B2B00ull  // "CLNGC++\0"

// The library's own C++ runtime, as another one may be loaded for all to see.
static void *runtime_function(Module *from, const char *name) {
  void *p = elf_find_in_group(from, name);
  return p ? p : elf_find_visible(from, name);
}

__attribute__((visibility("hidden"), used)) Rethrow bionic_rethrow(uint64_t *exception, void *caller) {
  if (was_raised((const struct _Unwind_Exception *)exception)) return (Rethrow){exception, (void *)_Unwind_Resume};  // the unwinder above goes on with its own
  static __thread void *held;
  static __thread void (*release)(void *);
  Module *from = elf_module_for(caller);
  void *(*begin)(void *) = runtime_function(from, "__cxa_begin_catch");
  void (*end)(void) = runtime_function(from, "__cxa_end_catch");
  void *(*current)(void) = runtime_function(from, "__cxa_current_primary_exception");
  void (*drop)(void *) = runtime_function(from, "__cxa_decrement_exception_refcount");
  void *rethrow = runtime_function(from, "__cxa_rethrow_primary_exception");
  int foreign = (*exception & ~0xffull) != CXX_EXCEPTION;
  if (foreign || !begin || !end || !current || !drop || !rethrow) {
    dprintf(bionic_log_fd(), "[apksim] an exception passed through %s, which uses Android's own unwinder (_Unwind_Resume), and %s\n",
            from ? from->name : "a library",
            foreign ? "it is not one of libc++'s, the only kind apksim can go on with" : "no libc++_shared.so is loaded to go on with it");
    abort();
  }
  // Caught here, which undoes the throw's count of uncaught exceptions, and kept past the catch.
  begin(exception);
  void *thrown = current();
  end();
  if (!thrown) abort();  // the class above is one libc++ keeps, so this is not reached
  // The rethrow takes a reference of its own, so this one is over once it has. It does not return, so the next exception
  // on this thread is what lets it go: before the new one is kept, as the old one's destructor can come through here too,
  // and would let that go. What it leaves here itself goes the same way.
  while (held) {
    void *old = held;
    held = NULL;
    release(old);
  }
  held = thrown;
  release = drop;
  return (Rethrow){thrown, rethrow};
}

// Leaves no frame of its own, as an unwinder that knows only the app's libraries could not pass one.
void bionic_unwind_resume(void *exception);
__asm__(
    ".text\n"
    ".hidden bionic_unwind_resume\n"
    ".globl bionic_unwind_resume\n"
    ".type bionic_unwind_resume, @function\n"
    "bionic_unwind_resume:\n"
    "  movq (%rsp), %rsi\n"
    "  subq $8, %rsp\n"
    "  call bionic_rethrow\n"
    "  addq $8, %rsp\n"
    "  movq %rax, %rdi\n"
    "  jmp *%rdx\n"
    ".size bionic_unwind_resume, .-bionic_unwind_resume\n");
#endif

// ---------------------------------------------------------------- symbol table

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
static const Entry table[] = {
#ifndef __aarch64__
    E("pthread_mutex_lock", s_mutex_lock), E("pthread_mutex_trylock", s_mutex_trylock),
    E("pthread_mutex_timedlock", s_mutex_timedlock), E("pthread_mutex_clocklock", s_mutex_clocklock),
#endif
    E("__errno", s_errno), E("mmap", s_mmap), E("mmap64", s_mmap), E("madvise", s_madvise), E("dup2", s_dup2), E("dup3", s_dup3),
    E("pthread_cond_init", s_cond_init), E("pthread_cond_destroy", s_cond_destroy), E("pthread_cond_signal", s_cond_signal),
    E("pthread_cond_broadcast", s_cond_broadcast), E("pthread_cond_wait", s_cond_wait), E("pthread_cond_timedwait", s_cond_timedwait), E("pthread_cond_clockwait", s_cond_clockwait),
    E("pthread_cond_timedwait_monotonic_np", s_cond_timedwait_monotonic),
    E("sem_init", s_sem_init), E("sem_destroy", s_sem_destroy), E("sem_post", s_sem_post), E("sem_wait", s_sem_wait),
    E("sem_trywait", s_sem_trywait), E("sem_timedwait", s_sem_timedwait), E("sem_timedwait_monotonic_np", s_sem_timedwait_monotonic),
    E("sem_clockwait", s_sem_clockwait), E("sem_getvalue", s_sem_getvalue), E("sem_open", s_sem_open), E("sem_close", s_sem_close),
    E("sem_unlink", s_sem_unlink),
#ifdef __x86_64__
    E("__tls_get_addr", elf_tls_get_addr), E("_Unwind_Resume", bionic_unwind_resume),
    E("_Unwind_RaiseException", s_raise_exception), E("_Unwind_Resume_or_Rethrow", s_resume_or_rethrow),
    E("_Unwind_ForcedUnwind", s_forced_unwind), E("_Unwind_DeleteException", s_delete_exception), E("_Unwind_Backtrace", s_backtrace),
    E("_Unwind_FindEnclosingFunction", s_find_enclosing_function), E("_Unwind_GetCFA", s_GetCFA),
    E("_Unwind_GetDataRelBase", s_GetDataRelBase), E("_Unwind_GetTextRelBase", s_GetTextRelBase),
    E("_Unwind_GetGR", s_GetGR), E("_Unwind_SetGR", s_SetGR), E("_Unwind_GetIP", s_GetIP), E("_Unwind_SetIP", s_SetIP),
    E("_Unwind_GetIPInfo", s_GetIPInfo), E("_Unwind_GetLanguageSpecificData", s_GetLanguageSpecificData),
    E("_Unwind_GetRegionStart", s_GetRegionStart),
#else
    E("pthread_mutex_init", s_mutex_init), E("pthread_mutex_destroy", s_mutex_destroy), E("pthread_mutex_lock", s_mutex_lock),
    E("pthread_mutex_trylock", s_mutex_trylock), E("pthread_mutex_unlock", s_mutex_unlock),
    E("pthread_mutex_timedlock", s_mutex_timedlock), E("pthread_mutex_clocklock", s_mutex_clocklock),
    E("pthread_attr_init", s_attr_init), E("pthread_attr_destroy", s_attr_destroy), E("pthread_getattr_np", s_getattr_np),
    E("pthread_attr_setdetachstate", s_attr_setdetachstate), E("pthread_attr_getdetachstate", s_attr_getdetachstate),
    E("pthread_attr_setstacksize", s_attr_setstacksize), E("pthread_attr_getstacksize", s_attr_getstacksize),
    E("pthread_attr_setstack", s_attr_setstack), E("pthread_attr_getstack", s_attr_getstack),
    E("pthread_attr_setguardsize", s_attr_setguardsize), E("pthread_attr_getguardsize", s_attr_getguardsize),
    E("pthread_attr_setschedparam", s_attr_setschedparam), E("pthread_attr_getschedparam", s_attr_getschedparam),
    E("pthread_attr_setschedpolicy", s_attr_setschedpolicy), E("pthread_attr_getschedpolicy", s_attr_getschedpolicy),
    E("pthread_attr_setinheritsched", s_attr_setinheritsched), E("pthread_attr_getinheritsched", s_attr_getinheritsched),
    E("pthread_attr_setscope", s_attr_setscope), E("pthread_attr_getscope", s_attr_getscope),
#endif
    E("setjmp", _setjmp), E("sigsetjmp", _setjmp), E("_setjmp", _setjmp),
    E("longjmp", unchecked_longjmp), E("siglongjmp", unchecked_longjmp), E("_longjmp", unchecked_longjmp),
    E("fwrite", s_fwrite), E("__fwrite_chk", s_fwrite_chk), E("fputs", s_fputs), E("fputc", s_fputc), E("fflush", s_fflush), E("fprintf", s_fprintf),
    E("vfprintf", s_vfprintf), E("fscanf", s_fscanf), E("vfscanf", s_vfscanf), E("fwprintf", s_fwprintf), E("vfwprintf", s_vfwprintf),
    E("fwscanf", s_fwscanf),
    // By address, for the same reason: dlsym finds the plain symbol.
    E("sscanf", sscanf), E("vsscanf", vsscanf), E("swscanf", swscanf), E("vswscanf", vswscanf), E("scanf", scanf), E("vscanf", vscanf),
    E("wscanf", wscanf), E("vwscanf", vwscanf), E("vfwscanf", s_vfwscanf), E("syslog", s_syslog), E("vsyslog", s_vsyslog), E("eglGetCurrentContext", s_null),
    E("getprogname", s_getprogname), E("pthread_atfork", s_zero),
    E("android_get_device_api_level", s_api_level), E("android_set_abort_message", s_set_abort_message),
    E("android_fdsan_exchange_owner_tag", s_noop), E("android_fdsan_close_with_tag", close), E("android_fdsan_get_owner_tag", s_zero),
    E("__android_log_print", s_log_print), E("__android_log_vprint", s_log_vprint), E("__android_log_write", s_log_write),
    E("__android_log_buf_write", s_log_buf_write), E("__android_log_buf_print", s_log_buf_print), E("__android_log_assert", s_log_assert),
    E("tcgetattr", s_no_terminal), E("tcsetattr", s_no_terminal),
    E("sysconf", s_sysconf), E("getaddrinfo", s_getaddrinfo), E("freeaddrinfo", s_freeaddrinfo), E("gai_strerror", s_gai_strerror),
    E("getnameinfo", s_getnameinfo),
    E("newlocale", s_newlocale), E("setlocale", s_setlocale), E("gettid", s_gettid), E("fcntl", s_fcntl), E("syscall", s_syscall), E("pthread_create", s_pthread_create), E("thrd_create", s_thrd_create), E("thrd_exit", s_thrd_exit), E("ptrace", s_ptrace),
    E("wait", s_wait), E("waitpid", s_waitpid), E("wait4", s_wait4), E("waitid", s_waitid), E("clock_gettime", s_clock_gettime), E("clock_getres", s_clock_getres),
    E("clock_nanosleep", s_clock_nanosleep), E("pthread_getcpuclockid", s_pthread_getcpuclockid),
    E("__gnu_strerror_r", s_gnu_strerror_r),
    E("__strlen_chk", s_strlen_chk), E("__strchr_chk", s_strchr_chk), E("__strrchr_chk", s_strrchr_chk),
    E("__strlcpy_chk", s_strlcpy_chk), E("__strlcat_chk", s_strlcat_chk), E("strlcpy", s_strlcpy), E("strlcat", s_strlcat),
    E("__FD_SET_chk", s_fd_set_chk), E("__FD_CLR_chk", s_fd_clr_chk), E("__FD_ISSET_chk", s_fd_isset_chk),
    E("__memcpy_chk", s_memcpy_chk),
    E("__memchr_chk", s_memchr_chk),
    E("__strncpy_chk2", s_strncpy_chk2), E("__fgets_chk", s_fgets_chk), E("__fread_chk", s_fread_chk), E("__pread_chk", s_pread_chk),
    E("__pwrite64_chk", s_pwrite_chk), E("__sendto_chk", s_sendto_chk), E("__memrchr_chk", s_memrchr_chk), E("__umask_chk", s_umask_chk),
    E("ppoll64", ppoll), E("__ppoll64_chk", s_ppoll64_chk),
    E("__pwrite_chk", s_pwrite_chk), E("__write_chk", s_write_chk), E("__readlink_chk", s_readlink_chk), E("__assert2", s_assert2), E("__get_h_errno", s_get_h_errno),
    E("__cxa_atexit", s_cxa_atexit), E("__cxa_finalize", s_cxa_finalize), E("__cxa_thread_atexit_impl", s_cxa_atexit),
    E("dladdr", s_dladdr), E("setpriority", s_setpriority), E("getpriority", s_getpriority),
    E("sched_getaffinity", s_sched_getaffinity), E("sched_setaffinity", s_sched_setaffinity),
    E("sched_getparam", s_sched_getparam), E("sched_setparam", s_sched_setparam),
    E("sched_getscheduler", s_sched_getscheduler), E("sched_setscheduler", s_sched_setscheduler),
    E("sched_rr_get_interval", s_sched_rr_get_interval),
    E("timer_create", s_timer_create),
    E("dl_iterate_phdr", s_dl_iterate_phdr),
};

void *bionic_lookup(const char *name) {
  void *common = common_lookup(name);
  if (common) return common;
  void *wide = wchar_lookup(name);  // glibc's convert by the process's locale, "C" in the image
  if (wide) return wide;
  void *libc = libc_lookup(name);
  if (libc) return libc;
  void *fts = fts_lookup(name);
  if (fts) return fts;
  void *graphics = jnigraphics_lookup(name);
  if (graphics) return graphics;
  void *assets = assets_lookup(name);
  if (assets) return assets;
#ifndef APKSIM_STANDALONE_ART
  void *aconfig = aconfig_lookup(name);
  if (aconfig) return aconfig;
#endif
  void *looper = alooper_lookup(name);
  if (looper) return looper;
  void *atrace = atrace_lookup(name);
  if (atrace) return atrace;
  void *gl = nativegl_lookup(name);
  if (gl) return gl;
  void *na = nativeactivity_lookup(name);
  if (na) return na;
  void *shared = sharedmem_lookup(name);
  if (shared) return shared;
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(table[i].name, name)) return table[i].fn;
  }
  // Only what the census says is as Android's (../bionic.c). glibc and bionic share the kernel's structs and numbers, so
  // that is most of it; what the JVM or Robolectric's library has under this name never is.
  if (!census_host_same(name) && !native_fallthrough) return NULL;
  void *p = dlsym(RTLD_DEFAULT, name);
  if (p) return p;
  // A Temurin JVM keeps its zlib private, and its C++ library, so RTLD_DEFAULT has none of their symbols (issue 148:
  // inflate and deflate fell to the stubs). Look in the image's own, opened once.
  static const char *const files[] = {"libz.so.1", "libstdc++.so.6"};
  static _Atomic(void *) libs[2];
  for (int i = 0; i < 2; i++) {
    void *lib = atomic_load(&libs[i]);
    if (!lib) atomic_store(&libs[i], lib = dlopen(files[i], RTLD_NOW | RTLD_LOCAL));
    if (lib && (p = dlsym(lib, name))) return p;
  }
  return NULL;
}
