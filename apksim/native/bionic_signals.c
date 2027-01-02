// Signals, for both bionic shims (bionic.c on macOS, linux/bionic_linux.c). They belong to the JVM: a handler or a mask
// of a library's would break it. So nothing here installs a handler, changes a mask of the host's or waits for one of its
// signals (but watch, which blocks all for the moment it starts a thread of apksim's, so that the thread has them
// blocked). What an app sets is only remembered, but for Go's handler of a fault in its own code (rawsyscalls.c,
// raw_handler) and SA_ONSTACK on HotSpot's SIGPIPE or SIGXFSZ handler when a library sets SA_ONSTACK or SIG_IGN; its
// masks are kept here, for each thread, and a signal it sends to itself while it is blocked is pending here, until it
// is unblocked or taken (sigtimedwait and its kin, signalfd). docs/internals/native.md "Signals".
// Bionic's sigset_t is 8 bytes (glibc's 128, macOS's 4), and the signals' numbers in this file are Linux's.
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/syscall.h>
#endif

#include "elfloader.h"

// A failed host call's errno, also where Android code keeps a pointer to it (bionic.c's set_errno).
static int fail(int host_errno) {
  bionic_set_errno(host_errno);
  return -1;
}
static int result(int r) { return r < 0 ? fail(errno) : r; }

enum { QUIT = 3, USR1 = 10, PIPE = 13, XFSZ = 25, A_SA_ONSTACK = 0x08000000 };
static int valid(int s) { return s > 0 && s <= 64; }
#define BIT(s) (1ull << ((s) - 1))

static _Atomic char handled[65];  // has a handler of the app's (or is ignored)
static void use_alt_stack(int s);
static int s_sigaction(int s, const void *a, void *o) {
  if (o) memset(o, 0, 32);
  if (a && valid(s)) {
    uint32_t flags = *(const uint32_t *)a;
    void *handler = *(void *const *)((const char *)a + 8);  // after the flags
    handled[s] = handler != NULL;
#ifdef __APPLE__
    if (s == 7 || s == 11) raw_handler(s, handler, __builtin_return_address(0));
#endif
    if (handler == (void *)1 || ((uintptr_t)handler > 1 && handler != (void *)-1 && (flags & A_SA_ONSTACK))) {
      use_alt_stack(s);
    }
  }
  return 0;
}
static void *s_signal(int s, void *h) {
  if (valid(s)) {
    handled[s] = h != NULL;
    if (h == (void *)1) use_alt_stack(s);
  }
  return NULL;
}
static int s_sigemptyset(uint64_t *m) { *m = 0; return 0; }
static int s_sigfillset(uint64_t *m) { *m = ~0ULL; return 0; }
static int s_sigaddset(uint64_t *m, int s) { return valid(s) ? *m |= BIT(s), 0 : fail(EINVAL); }
static int s_sigdelset(uint64_t *m, int s) { return valid(s) ? *m &= ~BIT(s), 0 : fail(EINVAL); }
static int s_sigismember(const uint64_t *m, int s) { return valid(s) ? (*m & BIT(s)) != 0 : fail(EINVAL); }

// What SIGRTMIN and SIGRTMAX are: bionic keeps the first ten real-time signals (32 to 41) for itself (Android 16's; nine
// before), glibc two. As any other signal's, a handler for one is remembered and never run, on the Mac, which has no such
// signals, as on Linux: sent to this process with one set it is dropped, without one it is EINVAL on the Mac.
static int s_sigrtmin(void) { return 42; }
static int s_sigrtmax(void) { return 64; }

// Linux's signal number as the host's; -1 for one macOS lacks (SIGSTKFLT, SIGPWR, the real-time ones).
static int signal_a2d(int s) {
#ifndef __APPLE__
  return s;
#else
  switch (s) {
    case 7: return SIGBUS;
    case 10: return SIGUSR1;
    case 12: return SIGUSR2;
    case 16: case 30: return -1;
    case 17: return SIGCHLD;
    case 18: return SIGCONT;
    case 19: return SIGSTOP;
    case 20: return SIGTSTP;
    case 23: return SIGURG;
    case 29: return SIGIO;
    case 31: return SIGSYS;
    default: return s >= 0 && s < 32 ? s : -1;
  }
#endif
}
// A signal sent to this process that the app has a handler for would meet the default action here, which ends the
// process for most: it is dropped. One that ends the process on purpose still does.
#define FATAL (BIT(4) | BIT(5) | BIT(6) | BIT(7) | BIT(8) | BIT(9) | BIT(11) | BIT(15))  // ILL TRAP ABRT BUS FPE KILL SEGV TERM
static int dropped(int s) { return valid(s) && handled[s] && !(FATAL & BIT(s)); }

// ---------------------------------------------------------------- masks, and what is pending
// The kernel's siginfo.
typedef struct { int signo, error, code, pad, pid; unsigned uid; uint64_t value, rest[12]; } ASiginfo;
_Static_assert(sizeof(ASiginfo) == 128 && offsetof(ASiginfo, value) == 24, "Android's siginfo_t");
enum { A_SI_USER = 0, A_SI_QUEUE = -1, A_SI_TKILL = -6 };

struct Thread;
typedef struct Queued {
  struct Queued *next;
  ASiginfo info;
  struct Thread *holder;  // the thread that blocks it or waits for it; of one sent to the process, its unblocking carries it out
} Queued;
typedef struct Thread {
  struct Thread *next;
  pthread_t id;
  long tid;
  unsigned serial;  // from 1 on, never used again
  uint64_t mask, waiting;  // waiting: what a sigtimedwait of it waits for
  Queued *pending;
} Thread;

// Never blocked, waited for or pending: SIGKILL, SIGSTOP and bionic's own real-time signals (32 to 41).
#define NEVER (BIT(9) | BIT(19) | 0x3ffull << 31)
// What ART blocks in every thread (Runtime::BlockSignals), as a thread that no library's code has asked about it does.
#define ARTS (BIT(PIPE) | BIT(QUIT) | BIT(USR1))
// Sent to the process, these are carried out though the sender blocks them, unless a thread waits for them: on a device
// another thread takes them. They end the process, or have the JVM print its threads (SIGQUIT).
#define TAKEN (FATAL | BIT(QUIT))

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;
static pthread_key_t key;
static Thread *threads;  // those that have used a call of this file, or were made by one that has it in its shim
static Queued *to_process;
static int queued;
enum { MOST = 8192 };  // pending signals: a real-time signal past them is EAGAIN

static void grab(void) { pthread_mutex_lock(&lock); }
static void release(void) { pthread_mutex_unlock(&lock); }
static void thread_ends(void *);
static void in_child(void);
static void init(void) {
  pthread_key_create(&key, thread_ends);
  pthread_atfork(grab, release, in_child);  // a child sets its masks before it runs its program
}
static void enter(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, init);
  grab();
}
// HotSpot catches SIGPIPE and SIGXFSZ in user space without SA_ONSTACK, solely to ignore them and return. When a
// library asks for SA_ONSTACK or SIG_IGN on one of those two and runs on small goroutine or coroutine stacks with an
// alternate signal stack, keep the host's handler and run it on that alternate stack when the thread has one. Other
// signals (SIGSEGV, SIGBUS, SIGFPE, SIGILL, ...) are left alone so HotSpot's own fault handlers never move onto a
// library's small alternate stack.
static void use_alt_stack(int s) {
  if (s != PIPE && s != XFSZ) return;
  int h = signal_a2d(s);
  if (h <= 0) return;
  enter();
  struct sigaction host;
  if (!sigaction(h, NULL, &host)) {
    uintptr_t fn = host.sa_flags & SA_SIGINFO ? (uintptr_t)host.sa_sigaction : (uintptr_t)host.sa_handler;
    if (fn != (uintptr_t)SIG_DFL && fn != (uintptr_t)SIG_IGN && !(host.sa_flags & SA_ONSTACK)) {
      host.sa_flags |= SA_ONSTACK;
      sigaction(h, &host, NULL);
    }
  }
  release();
}

static Thread *new_thread(uint64_t mask) {
  static unsigned made;
  Thread *t = calloc(1, sizeof *t);
  if (!t) {
    dprintf(bionic_log_fd(), "[apksim] no memory for a thread's signal mask\n");
    abort();
  }
  t->mask = mask, t->serial = ++made;
  return t;
}
static long own_tid(void) {
  static _Atomic(void *) gettid_;
  if (!gettid_) gettid_ = bionic_lookup("gettid");
  return ((long (*)(void))gettid_)();
}
// The calling thread's; with the lock, as all below until "the calls".
static Thread *own(void) {
  Thread *t = pthread_getspecific(key);
  if (t) return t;
  t = new_thread(ARTS);
  t->id = pthread_self(), t->tid = own_tid();
  t->next = threads, threads = t;
  pthread_setspecific(key, t);
  return t;
}

static uint64_t bits(const Queued *q) {
  uint64_t b = 0;
  for (; q; q = q->next) b |= BIT(q->info.signo);
  return b;
}
static void append(Queued **list, Queued *q) {
  while (*list) list = &(*list)->next;
  q->next = NULL, *list = q;
}
static Queued *cut(Queued **at) {
  Queued *q = *at;
  *at = q->next, queued--;
  return q;
}

static void thread_ends(void *p) {
  Thread *t = p;
  grab();
  Thread **at = &threads;
  while (*at && *at != t) at = &(*at)->next;
  if (*at) *at = t->next;
  while (t->pending) free(cut(&t->pending));
  for (Queued *q = to_process; q; q = q->next) if (q->holder == t) q->holder = NULL;
  release();
  free(t);
}

// signalfd: a pipe that a blocked signal in the descriptor's set is written into as its record, so that read, poll,
// epoll and a looper work as with any other. What has not been read yet still counts as pending; how much that is, the
// end written to can tell on both hosts.
typedef struct {
  uint32_t signo;
  int error, code;
  uint32_t pid, uid;
  int fd;
  uint32_t tid, band, overrun, trapno;
  int status, value_int;
  uint64_t value_ptr, rest[9];
} ARecord;
_Static_assert(sizeof(ARecord) == 128 && offsetof(ARecord, value_ptr) == 48, "signalfd_siginfo");
typedef struct SignalFd {
  struct SignalFd *next;
  int end, count;           // the end written to, and how many of `sent` had not been read
  dev_t dev;
  ino_t ino;                // the app's end, by any number
  uint64_t set;
  int full;                 // had no room since the last refresh
  int watched;              // a thread waits until it has some (refill), and frees it
  struct { unsigned to; int signo; } sent[512];  // the records in the pipe, first the oldest; to: a thread's serial, 0 the process
} SignalFd;
static SignalFd *signal_fds;

// The two ends of a descriptor's pipe, the one that is written to with its flags and its room.
static int two_ends(int p[2]) {
  if (pipe(p)) return -1;
  if (fcntl(p[1], F_SETFD, FD_CLOEXEC) || fcntl(p[1], F_SETFL, O_NONBLOCK)) {
    int e = errno;
    close(p[0]), close(p[1]);
    errno = e;
    return -1;
  }
#ifdef __APPLE__
  fcntl(p[1], F_SETNOSIGPIPE, 1);  // the JVM ignores it on both, once it is up
#else
  fcntl(p[1], F_SETPIPE_SZ, (int)(sizeof ((SignalFd *)0)->sent / sizeof ((SignalFd *)0)->sent[0] * sizeof(ARecord)));  // more with large pages, and refill would not wait
#endif
  return 0;
}
// Puts `by` in the place of every number of the pipe `of`, but for two, and leaves each its close-on-exec. The number that
// could not be replaced, where it stops, or -1. flags: of the pipe, untouched if it has no number.
static int put(int by, DIR *numbers, const struct stat *of, int but, int or, int *flags) {
  struct stat s;
  rewinddir(numbers);
  for (struct dirent *e; (e = readdir(numbers));) {
    int n = atoi(e->d_name), status, close_on_exec;
    if (e->d_name[0] == '.' || n == but || n == or || fstat(n, &s) || !S_ISFIFO(s.st_mode) || s.st_ino != of->st_ino || s.st_dev != of->st_dev) continue;
    status = fcntl(n, F_GETFL), close_on_exec = fcntl(n, F_GETFD);
#ifdef O_PATH
    if (status & O_PATH) continue;  // has the pipe's inode, but only names it: nothing is read by it
#endif
    *flags = status;
    if (dup2(by, n) < 0) return n;  // above a limit that was lowered since
    fcntl(n, F_SETFD, close_on_exec);
  }
  return -1;
}
// A descriptor from before a fork reads the signals of whoever reads it, so the child gets a pipe of its own, empty, by
// the same numbers: by all of them or none. With no descriptor left for one, or a number that cannot be replaced, it goes
// on sharing its parent's.
static void own_pipe(SignalFd *f) {
#ifdef __APPLE__
  DIR *numbers = opendir("/dev/fd");
#else
  DIR *numbers = opendir("/proc/self/fd");
#endif
  int p[2], flags = -1, ignored;
  if (!numbers) return;
  if (two_ends(p)) {
    closedir(numbers);
    return;
  }
  struct stat old = {.st_dev = f->dev, .st_ino = f->ino}, mine;
  fstat(p[0], &mine);
  int left = put(p[0], numbers, &old, f->end, -1, &flags);
  if (left >= 0) {
    put(left, numbers, &mine, p[0], p[1], &ignored);  // back, from the one that still is the parent's
  } else if (flags != -1) {
    fcntl(p[0], F_SETFL, flags & O_NONBLOCK);  // of all its numbers
    f->ino = mine.st_ino, f->dev = mine.st_dev;
    if (dup2(p[1], f->end) >= 0) {
      fcntl(f->end, F_SETFD, FD_CLOEXEC);
    } else {  // its number is nobody's business but ours
      close(f->end);
      f->end = p[1], p[1] = -1;
    }
  }
  closedir(numbers);
  close(p[0]);
  if (p[1] >= 0) close(p[1]);
}

// Nothing is pending in a child.
static void in_child(void) {
  for (Thread *t = threads; t; t = t->next) t->pending = NULL, t->waiting = 0;  // the waiting ones are the parent's
  for (SignalFd *f = signal_fds; f; f = f->next) {
    f->watched = 0, f->count = 0;  // its thread is the parent's, and so are the records not read yet
    own_pipe(f);
  }
  to_process = NULL, queued = 0;
  Thread *t = pthread_getspecific(key);
  if (t) t->tid = own_tid();  // another number than in the parent, by which tgkill finds it
  release();
}

// Forgets the records that have been read and the descriptors that were closed.
static void refresh(void) {
  for (SignalFd **at = &signal_fds; *at;) {
    SignalFd *f = *at;
    f->full = 0;
    struct pollfd p = {f->end, POLLOUT, 0};
    if (poll(&p, 1, 0) == 1 && p.revents & (POLLERR | POLLHUP | POLLNVAL)) {
      if (f->watched) {  // refill, which this wakes, comes here again
        f->set = 0, f->ino = 0, f->count = 0;
        at = &f->next;
        continue;
      }
      close(f->end);
      *at = f->next;
      free(f);
      continue;
    }
#ifdef __APPLE__
    struct stat s;
    long bytes = fstat(f->end, &s) ? 0 : (long)s.st_size;
#else
    int bytes = 0;
    if (ioctl(f->end, FIONREAD, &bytes)) bytes = 0;
#endif
    int left = (int)((bytes + (long)sizeof(ARecord) - 1) / (long)sizeof(ARecord));
    if (left < f->count) {
      memmove(f->sent, f->sent + f->count - left, (size_t)left * sizeof f->sent[0]);
      f->count = left;
    }
    at = &f->next;
  }
}
// The signals sent to a thread, or to the process (0), that are in a descriptor and not read yet.
static uint64_t unread(unsigned to) {
  uint64_t b = 0;
  refresh();
  for (SignalFd *f = signal_fds; f; f = f->next) {
    for (int i = 0; i < f->count; i++) if (f->sent[i].to == to) b |= BIT(f->sent[i].signo);
  }
  return b;
}
static void watch(SignalFd *f);
static int write_to(SignalFd *f, unsigned to, const ASiginfo *i) {
  ARecord r = {.signo = (uint32_t)i->signo, .error = i->error, .code = i->code, .pid = (uint32_t)i->pid, .uid = i->uid,
               .value_int = (int)i->value, .value_ptr = i->value};
  if (!(f->set & BIT(i->signo))) return 0;
  if (f->full || f->count == sizeof f->sent / sizeof f->sent[0] || write(f->end, &r, sizeof r) != sizeof r) {
    f->full = 1;
    if (!f->watched) watch(f);
    return 0;
  }
  f->sent[f->count].to = to, f->sent[f->count++].signo = i->signo;
  return 1;
}
// Moves what the descriptors ask for of a list into them, but for what a thread is waking up to take. What does not fit
// stays pending, until refill or a later call.
static void move(Queued **at, unsigned to) {
  while (*at) {
    Queued *q = *at;
    SignalFd *f = q->holder && q->holder->waiting & BIT(q->info.signo) ? NULL : signal_fds;
    while (f && !write_to(f, to, &q->info)) f = f->next;
    if (f) free(cut(at));
    else at = &q->next;
  }
}
// t's signals and the process's.
static void feed(Thread *t) {
  if (!signal_fds) return;
  refresh();
  move(&t->pending, t->serial);
  move(&to_process, 0);
}

// The thread of a descriptor that was full: writes the signals left over as the app makes room, by whatever way it reads
// (a system call of its own, stdio and Java come through no shim), and ends when all are in. Every thread's, as any may
// have found it full.
static void *refill(void *arg) {
  SignalFd *f = arg;
#ifdef __APPLE__
  pthread_setname_np("apksim-signalfd");
#else
  pthread_setname_np(pthread_self(), "apksim-signalfd");
#endif
  for (int more = 1; more;) {
    struct pollfd p = {f->end, POLLOUT, 0};
    poll(&p, 1, -1);  // also ends when the app has closed it
    enter();
    refresh();
    for (Thread *t = threads; t; t = t->next) move(&t->pending, t->serial);
    move(&to_process, 0);
    more = f->full;
    if (!more) {
      f->watched = 0;
      refresh();
    }
    release();
  }
  return NULL;
}
static void watch(SignalFd *f) {
  pthread_t t;
  pthread_attr_t a;
  sigset_t all, before;
  sigfillset(&all);
  pthread_attr_init(&a);
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  pthread_sigmask(SIG_SETMASK, &all, &before);  // the process's signals are for the JVM's threads
  f->watched = !pthread_create(&t, &a, refill, f);  // without one the rest waits for another signal
  pthread_sigmask(SIG_SETMASK, &before, NULL);
  pthread_attr_destroy(&a);
}

// Keeps a signal for `to`, or with to NULL for the process, if it is blocked or waited for: 1. 0: it is not, and is the
// caller's to carry out. -EAGAIN: no room.
static int keep(const ASiginfo *i, Thread *to) {
  uint64_t b = BIT(i->signo);
  Queued **list = to ? &to->pending : &to_process;
  unsigned serial = to ? to->serial : 0;
  if (!to) {
    for (to = threads; to && !(to->waiting & b); to = to->next) {}
    if (!to && !(b & TAKEN) && own()->mask & b) to = own();
    if (!to) return 0;
  } else if (!((to->mask | to->waiting) & b)) {
    return 0;
  }
  // A standard one is pending once; one that waits in a descriptor does not keep a thread from its own wait.
  if (i->signo < 32 && (bits(*list) | (to->waiting & b ? 0 : unread(serial))) & b) {
    for (Queued *q = *list; q; q = q->next) if (q->info.signo == i->signo) q->holder = to;
    return 1;
  }
  Queued *q = queued < MOST ? malloc(sizeof *q) : NULL;
  if (!q) return -EAGAIN;
  q->info = *i, q->holder = to;
  append(list, q), queued++;
  if (to->waiting & b) pthread_cond_broadcast(&arrived);
  else feed(to);
  return 1;
}

// The first pending signal of the set for t, as the kernel gives them: the thread's own, the lowest number, the oldest.
static Queued *take(Thread *t, uint64_t set) {
  Queued **lists[] = {&t->pending, &to_process};
  for (int l = 0; l < 2; l++) {
    Queued **first = NULL;
    for (Queued **at = lists[l]; *at; at = &(*at)->next) {
      if (set & BIT((*at)->info.signo) && (!first || (*at)->info.signo < (*first)->info.signo)) first = at;
    }
    if (first) return cut(first);
  }
  return NULL;
}

// What t no longer blocks, or no longer waits for: for carry_out, once the lock is let go.
static Queued *unblocked(Thread *t, uint64_t set) {
  Queued *out = NULL;
  if (!queued || !(set &= ~t->mask)) return NULL;
  Queued **lists[] = {&t->pending, &to_process};
  for (int l = 0; l < 2; l++) {
    for (Queued **at = lists[l]; *at;) {
      if (!(set & BIT((*at)->info.signo)) || (l && (*at)->holder != t)) {
        at = &(*at)->next;
        continue;
      }
      Queued *q = cut(at);
      if (!l) q->holder = NULL;
      append(&out, q);
    }
  }
  return out;
}
// No handler runs here, so one that has any is dropped, and the others meet the default action.
static void carry_out(Queued *q) {
  while (q) {
    int s = q->info.signo, h = signal_a2d(s), arts = q->holder && s == USR1;
    Queued *next = q->next;
    free(q);
    if (h > 0 && !arts && !dropped(s)) raise(h);
    q = next;
  }
}

// ---------------------------------------------------------------- the calls

// The state of a thread about to be made, which has its maker's mask; the lock is held until signals_made.
void *signals_new_thread(void) {
  enter();
  return new_thread(own()->mask);
}
void signals_made(void *state, pthread_t id, int failed) {
  Thread *t = state;
  if (failed) free(t);
  else t->id = id, t->next = threads, threads = t;
  release();
}
void signals_begin(void *state) {
  Thread *t = state;
  long tid = own_tid();
  enter();
  pthread_setspecific(key, t);
  t->tid = tid;
  release();
}

// 0 or the errno.
static int s_pthread_sigmask(int how, const uint64_t *set, uint64_t *old) {
  if (set && (how < 0 || how > 2)) return EINVAL;  // 22 on both
  uint64_t given = set ? *set & ~NEVER : 0;
  enter();
  Thread *t = own();
  uint64_t was = t->mask;
  if (set) t->mask = how == 0 ? was | given : how == 1 ? was & ~given : given;
  Queued *out = unblocked(t, was);
  release();
  if (old) *old = was;
  carry_out(out);
  return 0;
}
static int s_sigprocmask(int how, const uint64_t *set, uint64_t *old) {
  int e = s_pthread_sigmask(how, set, old);
  return e ? fail(e) : 0;
}
static int s_sigpending(uint64_t *set) {
  enter();
  Thread *t = own();
  *set = (bits(t->pending) | bits(to_process) | unread(t->serial) | unread(0)) & t->mask;
  release();
  return 0;
}

// A signal of the set, or minus the errno (the host's): EAGAIN when the timeout, if any, has passed.
static int await(uint64_t set, ASiginfo *info, const struct timespec *timeout) {
  if (timeout && (timeout->tv_sec < 0 || timeout->tv_nsec < 0 || timeout->tv_nsec >= 1000000000)) return -EINVAL;
  struct timespec end;
  clock_gettime(CLOCK_MONOTONIC, &end);
  if (timeout) {
    end.tv_sec += timeout->tv_sec > 1000000000 ? 1000000000 : timeout->tv_sec, end.tv_nsec += timeout->tv_nsec;
    if (end.tv_nsec >= 1000000000) end.tv_sec++, end.tv_nsec -= 1000000000;
  }
  set &= ~NEVER;
  enter();
  Thread *t = own();
  t->waiting = set;
  Queued *q;
  while (!(q = take(t, set))) {
    if (!timeout) {
      pthread_cond_wait(&arrived, &lock);
      continue;
    }
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    struct timespec left = {end.tv_sec - now.tv_sec, end.tv_nsec - now.tv_nsec};
    if (left.tv_nsec < 0) left.tv_sec--, left.tv_nsec += 1000000000;
    if (left.tv_sec < 0 || (!left.tv_sec && !left.tv_nsec)) break;
#ifdef __APPLE__
    pthread_cond_timedwait_relative_np(&arrived, &lock, &left);
#else
    pthread_cond_clockwait(&arrived, &lock, CLOCK_MONOTONIC, &end);
#endif
  }
  t->waiting = 0;
  Queued *out = unblocked(t, set);  // more of them than it took
  feed(t);
  release();
  carry_out(out);
  if (!q) return -EAGAIN;
  int s = q->info.signo;
  if (info) *info = q->info;
  free(q);
  return s;
}
static int s_sigtimedwait(const uint64_t *set, ASiginfo *info, const struct timespec *timeout) {
  int s = await(*set, info, timeout);
  return s < 0 ? fail(-s) : s;
}
static int s_sigwaitinfo(const uint64_t *set, ASiginfo *info) { return s_sigtimedwait(set, info, NULL); }
static int s_sigwait(const uint64_t *set, int *s) {
  *s = await(*set, NULL, NULL);
  return 0;
}

static int s_signalfd(int fd, const uint64_t *set, int flags) {
  if (flags & ~(02000000 | 04000)) return fail(EINVAL);  // SFD_CLOEXEC, SFD_NONBLOCK: Linux's O_*
  SignalFd *f;
  struct stat s;
  if (fd != -1) {
    if (fstat(fd, &s)) return fail(errno);
    enter();
    refresh();  // forgets the closed ones, whose place another pipe may have
    for (f = signal_fds; f && !(S_ISFIFO(s.st_mode) && f->ino == s.st_ino && f->dev == s.st_dev); f = f->next) {}
    if (!f) return release(), fail(EINVAL);
    f->set = *set & ~NEVER;
  } else {
    int p[2];
    if (!(f = calloc(1, sizeof *f))) return fail(ENOMEM);
    if (two_ends(p)) return free(f), fail(errno);
    fd = p[0], f->end = p[1];
    if (fstat(fd, &s) || (flags & 02000000 && fcntl(fd, F_SETFD, FD_CLOEXEC)) || (flags & 04000 && fcntl(fd, F_SETFL, O_NONBLOCK))) {
      int e = errno;
      close(fd), close(f->end), free(f);
      return fail(e);
    }
    f->dev = s.st_dev, f->ino = s.st_ino, f->set = *set & ~NEVER;
    enter();
    f->next = signal_fds, signal_fds = f;
  }
  feed(own());
  release();
  return fd;
}

static ASiginfo sent_by_us(int s, int code, uint64_t value) {
#ifdef APKSIM_ART_BRIDGE
  unsigned uid = 10000;  // the app's, as the engine has it (ArmLibc)
#else
  unsigned uid = getuid();
#endif
  return (ASiginfo){.signo = s, .code = code, .pid = getpid(), .uid = uid, .value = value};
}
static int offer_process(const ASiginfo *i) {
  enter();
  int kept = keep(i, NULL);
  release();
  return kept;
}
// A thread that has no state here has ART's mask. What that blocks is lost, as nothing would ever ask for it.
static int offer_thread(const ASiginfo *i, pthread_t id) {
  enter();
  Thread *t = pthread_equal(id, pthread_self()) ? own() : threads;
  while (t && !pthread_equal(t->id, id)) t = t->next;
  int kept = t ? keep(i, t) : 0;
  release();
  if (t || !(ARTS & BIT(i->signo))) return kept;
  int e = pthread_kill(id, 0);
  return e ? -e : 1;
}
static int offer_tid(const ASiginfo *i, long tid) {
  long mine = own_tid();
  enter();
  Thread *t = tid == mine ? own() : threads;
  while (t && t->tid != tid) t = t->next;
  int kept = t ? keep(i, t) : 0;
  release();
  if (t || !(ARTS & BIT(i->signo))) return kept;
#ifdef __linux__
  if (syscall(SYS_tgkill, getpid(), bionic_tid_swap((pid_t)tid), 0)) return -errno;
#endif
  return 1;
}

// A signal to this process that nobody blocks: 0, or -1 with errno.
static int act_process(int s) {
  if (dropped(s) || s == USR1) return 0;  // ART's signal catcher takes SIGUSR1, to collect garbage
  int h = signal_a2d(s);
  return h < 0 ? fail(EINVAL) : result(kill(getpid(), h));
}
static int s_kill(int pid, int s) {
  if (s < 0 || s > 64) return fail(EINVAL);
  if (pid == getpid() && s) {
    ASiginfo i = sent_by_us(s, A_SI_USER, 0);
    int kept = offer_process(&i);
    return kept < 0 ? fail(-kept) : kept ? 0 : act_process(s);
  }
  int h = signal_a2d(s);
  return h < 0 ? fail(EINVAL) : result(kill(pid, h));
}
static int s_raise(int s) {
  if (s < 0 || s > 64) return fail(EINVAL);
  if (s) {
    ASiginfo i = sent_by_us(s, A_SI_TKILL, 0);
    int kept = offer_thread(&i, pthread_self());
    if (kept) return kept < 0 ? fail(-kept) : 0;
  }
  if (dropped(s)) return 0;
  int h = signal_a2d(s);
  return h < 0 ? fail(EINVAL) : result(raise(h));
}
// 0 or Android's error number.
static int to_thread(pthread_t t, int s, int code, uint64_t value) {
  if (s < 0 || s > 64) return EINVAL;  // 22 on both
  if (s) {
    ASiginfo i = sent_by_us(s, code, value);
    int kept = offer_thread(&i, t);
    if (kept) return kept < 0 ? bionic_errno_to_android(-kept) : 0;
  }
  if (dropped(s)) return 0;
  int h = signal_a2d(s);
  return h < 0 ? EINVAL : bionic_errno_to_android(pthread_kill(t, h));
}
static int s_pthread_kill(pthread_t t, int s) { return to_thread(t, s, A_SI_TKILL, 0); }
static int s_pthread_sigqueue(pthread_t t, int s, uint64_t value) { return to_thread(t, s, A_SI_QUEUE, value); }
// macOS has no tgkill, and no thread for a Linux tid: nothing is sent there but what is kept.
static int to_tid(int tgid, int tid, const ASiginfo *i) {
  int s = i->signo;
  if (s < 0 || s > 64) return fail(EINVAL);
  if (tgid == getpid() && s) {
    int kept = offer_tid(i, tid);
    if (kept) return kept < 0 ? fail(-kept) : 0;
  }
#ifdef __linux__
  if (tgid != getpid() || !dropped(s)) {
    return result((int)syscall(SYS_tgkill, tgid, bionic_tid_swap((pid_t)tid), s));
  }
#endif
  return 0;
}
static int s_tgkill(int tgid, int tid, int s) {
  ASiginfo i = sent_by_us(s, A_SI_TKILL, 0);
  return to_tid(tgid, tid, &i);
}

// sigqueue. An app may send nothing to another process; the host's sigqueue is never called.
static int queue_to(int pid, const ASiginfo *i) {
  int s = i->signo;
  if (pid != getpid() && (pid <= 0 || (kill(pid, 0) && errno == ESRCH))) return fail(ESRCH);
  if (s < 0 || s > 64) return fail(EINVAL);
  if (pid != getpid()) return fail(EPERM);
  int kept = s ? offer_process(i) : 1;
  return kept < 0 ? fail(-kept) : kept ? 0 : act_process(s);
}
static int s_sigqueue(int pid, int s, uint64_t value) {
  ASiginfo i = sent_by_us(s, A_SI_QUEUE, value);
  return queue_to(pid, &i);
}

// The system calls of these functions, by the kernel's numbers: 1 with the answer (minus the host's errno for a
// failure), 0 for another call. On the Mac the rest are in rawsyscalls.c's table, by their functions' names.
#ifdef __APPLE__
enum { SYS_signalfd4 = 74, SYS_rt_sigtimedwait = 137, SYS_rt_sigqueueinfo = 138, SYS_rt_tgsigqueueinfo = 240 };  // arm64's
#endif
int signal_syscall(long n, long a, long b, long c, long d, long *answer) {
  int r, size_ok = (n == SYS_signalfd4 ? c : d) == 8;
  ASiginfo i;
  switch (n) {
    case SYS_signalfd4: r = size_ok ? s_signalfd((int)a, (const uint64_t *)b, (int)d) : fail(EINVAL); break;
    case SYS_rt_sigtimedwait: r = size_ok ? s_sigtimedwait((const uint64_t *)a, (ASiginfo *)b, (const struct timespec *)c) : fail(EINVAL); break;
    case SYS_rt_sigqueueinfo:
      i = *(const ASiginfo *)c, i.signo = (int)b;
      r = queue_to((int)a, &i);
      break;
    case SYS_rt_tgsigqueueinfo:
      i = *(const ASiginfo *)d, i.signo = (int)c;
      r = to_tid((int)a, (int)b, &i);
      break;
#ifdef __linux__
    case SYS_rt_sigprocmask:
      if (d != 8 || (b && ((int)a < 0 || (int)a > 2))) return 0;  // changes nothing: the kernel's own answer
      r = s_sigprocmask((int)a, (const uint64_t *)b, (uint64_t *)c);
      break;
    case SYS_rt_sigpending:
      if (b != 8) return 0;
      r = s_sigpending((uint64_t *)a);
      break;
    case SYS_tkill: {  // any process's thread, unlike tgkill: a forked child's parent's too
      int saved = errno, own = !syscall(SYS_tgkill, getpid(), bionic_tid_swap((pid_t)a), 0) || errno != ESRCH;
      errno = saved;
      r = own ? s_tgkill(getpid(), (int)a, (int)b) : result((int)syscall(SYS_tkill, bionic_tid_swap((pid_t)a), (int)b));
      break;
    }
    case SYS_tgkill: r = s_tgkill((int)a, (int)b, (int)c); break;
#endif
    default: return 0;
  }
  *answer = r < 0 ? -errno : r;
  return 1;
}

static const char *const signal_names[65] = {
    [1] = "HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "BUS", "FPE", "KILL", "USR1", "SEGV", "USR2", "PIPE", "ALRM", "TERM",
    "STKFLT", "CHLD", "CONT", "STOP", "TSTP", "TTIN", "TTOU", "URG", "XCPU", "XFSZ", "VTALRM", "PROF", "WINCH", "IO", "PWR", "SYS"};
static const char *const signal_texts[65] = {
    [1] = "Hangup", "Interrupt", "Quit", "Illegal instruction", "Trap", "Aborted", "Bus error", "Floating point exception",
    "Killed", "User signal 1", "Segmentation fault", "User signal 2", "Broken pipe", "Alarm clock", "Terminated", "Stack fault",
    "Child exited", "Continue", "Stopped (signal)", "Stopped", "Stopped (tty input)", "Stopped (tty output)",
    "Urgent I/O condition", "CPU time limit exceeded", "File size limit exceeded", "Virtual timer expired",
    "Profiling timer expired", "Window size changed", "I/O possible", "Power failure", "Bad system call"};
static char *s_strsignal(int s) {
  static __thread char text[32];
  if (s > 0 && s < 32) return (char *)signal_texts[s];
  snprintf(text, sizeof text, s >= 32 && s <= 64 ? "Real-time signal %d" : "Unknown signal %d", s >= 32 && s <= 64 ? s - 32 : s);
  return text;
}

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
void *signals_lookup(const char *name) {
  static const Entry table[] = {
      E("sigaction", s_sigaction), E("sigaction64", s_sigaction), E("signal", s_signal), E("bsd_signal", s_signal),
      E("sigemptyset", s_sigemptyset), E("sigemptyset64", s_sigemptyset), E("sigfillset", s_sigfillset), E("sigfillset64", s_sigfillset),
      E("sigaddset", s_sigaddset), E("sigaddset64", s_sigaddset), E("sigdelset", s_sigdelset), E("sigdelset64", s_sigdelset),
      E("sigismember", s_sigismember), E("sigismember64", s_sigismember), E("sigpending", s_sigpending), E("sigpending64", s_sigpending),
      E("sigprocmask", s_sigprocmask), E("sigprocmask64", s_sigprocmask), E("pthread_sigmask", s_pthread_sigmask), E("pthread_sigmask64", s_pthread_sigmask),
      E("sigtimedwait", s_sigtimedwait), E("sigtimedwait64", s_sigtimedwait), E("sigwaitinfo", s_sigwaitinfo), E("sigwaitinfo64", s_sigwaitinfo),
      E("sigwait", s_sigwait), E("sigwait64", s_sigwait), E("signalfd", s_signalfd), E("signalfd64", s_signalfd),
      E("sigqueue", s_sigqueue), E("pthread_sigqueue", s_pthread_sigqueue),
      E("kill", s_kill), E("raise", s_raise), E("pthread_kill", s_pthread_kill), E("tgkill", s_tgkill), E("strsignal", s_strsignal),
      E("__libc_current_sigrtmin", s_sigrtmin), E("__libc_current_sigrtmax", s_sigrtmax),
      E("sys_siglist", signal_texts), E("sys_signame", signal_names),
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(table[i].name, name)) return table[i].fn;
  }
  return NULL;
}
