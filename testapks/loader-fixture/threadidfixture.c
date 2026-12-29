// Part of librawfixture.so: calls that name a thread by its number, where the Linux image's Android main thread has
// another for the kernel than for the app (issue 1625): from a forked child that asks about its parent's threads, as a
// crash reporter does, through a lock in memory that two processes share, and in the clock of one thread's CPU time. Each
// is made as a function, by syscall() and, on arm64, with the library's own `svc`; x86_64's own instruction goes to the
// kernel as it is. What is asked is what Linux answers for a thread it knows by one number.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/futex.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "rawcall.h"

#ifndef FUTEX_LOCK_PI2
#define FUTEX_LOCK_PI2 13
#endif
#ifndef PTRACE_SEIZE
#define PTRACE_SEIZE 0x4206
#endif
#ifndef PTRACE_INTERRUPT
#define PTRACE_INTERRUPT 0x4207
#endif

enum { FUNCTION, SYSCALL, OWN,
#ifdef __aarch64__
       WAYS = 3
#else
       WAYS = 2
#endif
};
static const char *const ways[] = {"its function", "syscall()", "its own svc"};
// The answer, or minus the error's number.
static long answer(long r) { return r == -1 ? -errno : r; }
#define CALL(way, ...) ((way) == OWN ? RAW(__VA_ARGS__) : answer(syscall(__VA_ARGS__)))

typedef _Atomic uint32_t Lock;
static long futex_by(int way, Lock *l, int op, uint32_t val, const void *val2, Lock *l2, uint32_t val3) {
  return CALL(way, __NR_futex, l, op, val, val2, l2, val3);
}
static struct timespec in_ms(clockid_t clock, long ms) {
  struct timespec t;
  clock_gettime(clock, &t);
  t.tv_sec += ms / 1000, t.tv_nsec += ms % 1000 * 1000000;
  if (t.tv_nsec >= 1000000000) t.tv_nsec -= 1000000000, t.tv_sec++;
  return t;
}
static int wait_for(_Atomic int *what, int at_least) {
  for (int i = 0; i < 10000 && atomic_load(what) < at_least; i++) usleep(1000);
  return atomic_load(what) >= at_least;
}

// What a forked child and its parent both see. A child says what is wrong in `err` and ends.
typedef struct {
  char err[300], comm[64];
  Lock lock, seq;
  _Atomic int step, child_step, signals, on_main, ready, had, early, watcher, untraceable;
  long count;
} Shared;
static Shared *shared;
static const char *share(void) {
  if (!shared) shared = mmap(NULL, sizeof *shared, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
  if (shared == MAP_FAILED) return shared = NULL, "no shared memory";
  memset(shared, 0, sizeof *shared);
  return NULL;
}
#define CHILD_FAIL(...) do { snprintf(shared->err, sizeof shared->err, __VA_ARGS__); _exit(1); } while (0)
#define CHILD_CHECK(x) do { if (!(x)) CHILD_FAIL("child, line %d (%s): %s, errno %d", __LINE__, ways[way], #x, errno); } while (0)

// Ends a child that hangs: the main thread cannot, stopped by it or waiting for it.
static struct { _Atomic pid_t pid; _Atomic int over; } watched;
static void *watch(void *arg) {
  (void)arg;
  atomic_store(&shared->watcher, gettid());
  for (int i = 0; i < 3000 && !atomic_load(&watched.over); i++) usleep(10000);
  if (!atomic_load(&watched.over)) kill(atomic_load(&watched.pid), SIGKILL);
  return NULL;
}
static const char *finish(pid_t child, pthread_t watcher) {
  int status = -1;
  pid_t got;
  while ((got = waitpid(child, &status, 0)) == -1 && errno == EINTR) {}
  atomic_store(&watched.over, 1);
  pthread_join(watcher, NULL);
  if (shared->err[0]) FAIL("%s", shared->err);
  if (got != child || status) FAIL("the child %d: waitpid %d, status %#x", child, got, status);
  return NULL;
}
static const char *start_watch(pid_t child, pthread_t *watcher) {
  atomic_store(&watched.pid, child), atomic_store(&watched.over, 0);
  if (!pthread_create(watcher, NULL, watch, NULL)) return NULL;
  kill(child, SIGKILL);
  waitpid(child, NULL, 0);
  return "pthread_create failed";
}

// ---------------------------------------------------------------- a child and its parent's main thread

static __thread int this_is_main;
static void on_urg(int s) {
  (void)s;
  if (shared) atomic_store(&shared->on_main, this_is_main), atomic_fetch_add(&shared->signals, 1);
}
#ifdef __x86_64__
#define RESTORER 0x04000000
void raw_sigreturn_trampoline(void);  // rawfixture.c
#endif
typedef struct { void *handler; unsigned long flags; void *restorer; uint64_t mask; } Action;
static long set_handler(int s, void (*fn)(int), unsigned long flags, Action *old) {
#ifdef __x86_64__
  Action a = {fn, flags | RESTORER, raw_sigreturn_trampoline, 0};
#else
  Action a = {fn, flags, NULL, 0};
#endif
  return RAW(__NR_rt_sigaction, s, &a, old, 8);
}

static long trace(int way, int request, pid_t pid, void *addr, void *data) {
  return way == FUNCTION ? answer(ptrace(request, pid, addr, data)) : CALL(way, __NR_ptrace, request, pid, addr, data);
}
static long wait_by(int way, pid_t pid, int *status) {
  return way == FUNCTION ? answer(waitpid(pid, status, __WALL)) : CALL(way, __NR_wait4, pid, status, __WALL, NULL);
}
static ssize_t slurp(int way, const char *path, char *out, size_t size) {
  long fd = way == FUNCTION ? answer(open(path, O_RDONLY | O_CLOEXEC)) : way == SYSCALL ? answer(syscall(__NR_openat, AT_FDCWD, path, O_RDONLY | O_CLOEXEC))
                            : RAW(__NR_openat, AT_FDCWD, path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return fd;
  ssize_t n = read((int)fd, out, size - 1);
  close((int)fd);
  out[n > 0 ? n : 0] = 0;
  return n;
}
// In the child. [here]: an address on the stack of the parent's main thread.
static void look_at_parent(uintptr_t here) {
  pid_t parent = getppid();
  for (int way = 0; way < WAYS; way++) {
    CHILD_CHECK(gettid() == getpid() && getpid() != parent);
    // A signal to the thread, and its files.
    int before = atomic_load(&shared->signals);
    CHILD_CHECK((way == FUNCTION ? answer(tgkill(parent, parent, SIGURG)) : CALL(way, __NR_tgkill, parent, parent, SIGURG)) == 0);
    CHILD_CHECK(wait_for(&shared->signals, before + 1) && atomic_load(&shared->on_main));
    CHILD_CHECK(CALL(way == FUNCTION ? SYSCALL : way, __NR_tkill, parent, SIGURG) == 0);
    CHILD_CHECK(wait_for(&shared->signals, before + 2) && atomic_load(&shared->on_main));
    char path[96], text[512], want[32];
    snprintf(path, sizeof path, "/proc/%d/task/%d/comm", parent, parent);
    CHILD_CHECK(slurp(way, path, text, sizeof text) > 0 && !strcmp(text, shared->comm));
    snprintf(path, sizeof path, "/proc/%d/task/%d/stat", parent, parent);
    snprintf(want, sizeof want, "%d (", parent);
    CHILD_CHECK(slurp(way, path, text, sizeof text) > 0 && !strncmp(text, want, strlen(want)));
    // Traced: the thread that stops is the one with this stack. PTRACE_SEIZE sends no SIGSTOP, which could stay behind.
    if (atomic_load(&shared->untraceable)) continue;
    long r = trace(way, PTRACE_SEIZE, parent, NULL, NULL);
    if (r == -EPERM || r == -ENOSYS) {
      // Some hosts let nobody trace (Yama's ptrace_scope 2 and 3, a seccomp profile, qemu-user): then it is refused as
      // well for a thread whose number is the same for the app and the kernel.
      CHILD_CHECK(wait_for(&shared->watcher, 1));
      if (trace(way, PTRACE_SEIZE, atomic_load(&shared->watcher), NULL, NULL) == r) {
        atomic_store(&shared->untraceable, (int)-r);
        continue;
      }
    }
    if (r) CHILD_FAIL("PTRACE_SEIZE of the parent's main thread by %s: %ld", ways[way], r);
    CHILD_CHECK(trace(way, PTRACE_INTERRUPT, parent, NULL, NULL) == 0);
    if (way == SYSCALL) {
      siginfo_t info = {0};
      CHILD_CHECK(waitid(P_PID, (id_t)parent, &info, WSTOPPED | WNOWAIT | __WALL) == 0 && info.si_pid == parent);
      memset(&info, 0, sizeof info);
      CHILD_CHECK(answer(syscall(__NR_waitid, P_PID, parent, &info, WSTOPPED | WNOWAIT | __WALL, NULL)) == 0 && info.si_pid == parent);
    } else if (way == OWN) {
      siginfo_t info = {0};
      CHILD_CHECK(RAW(__NR_waitid, P_PID, parent, &info, WSTOPPED | WNOWAIT | __WALL) == 0 && info.si_pid == parent);
    }
    int status = 0;
    // The second way waits for any: the answer is the number it traced.
    r = wait_by(way, way == SYSCALL ? -1 : parent, &status);
    if (r != parent || !WIFSTOPPED(status)) CHILD_FAIL("waiting for thread %d by %s: %ld, status %#x", parent, ways[way], r, status);
#ifdef __aarch64__
    struct user_pt_regs regs;
#else
    struct user_regs_struct regs;
#endif
    struct iovec io = {&regs, sizeof regs};
    CHILD_CHECK(trace(way, PTRACE_GETREGSET, parent, (void *)(uintptr_t)NT_PRSTATUS, &io) == 0);
#ifdef __aarch64__
    uintptr_t sp = regs.sp;
#else
    uintptr_t sp = regs.rsp;
#endif
    CHILD_CHECK(trace(way, PTRACE_DETACH, parent, NULL, NULL) == 0);
    if (sp > here || here - sp > 1 << 20) CHILD_FAIL("traced by %s, thread %d has its stack at %#lx, the main thread at %#lx", ways[way], parent, (long)sp, (long)here);
  }
  _exit(0);
}
static const char *child_and_parent(void) {
  const char *no = share();
  if (no) return no;
  CHECK(gettid() == getpid());
  char path[96];
  snprintf(path, sizeof path, "/proc/self/task/%d/comm", getpid());
  CHECK(slurp(FUNCTION, path, shared->comm, sizeof shared->comm) > 0);
  uint64_t urg = 1ull << (SIGURG - 1), mask = 0;
  Action old = {0};
  CHECK(!RAW(__NR_rt_sigprocmask, SIG_UNBLOCK, &urg, &mask, 8) && !set_handler(SIGURG, on_urg, SA_RESTART, &old));
  this_is_main = 1;
  prctl(PR_SET_PTRACER, PR_SET_PTRACER_ANY, 0, 0, 0);
  pid_t child = fork();
  if (!child) look_at_parent((uintptr_t)&path);
  pthread_t watcher;
  if (child < 0) no = "fork failed";
  else if (!(no = start_watch(child, &watcher))) no = finish(child, watcher);
  prctl(PR_SET_PTRACER, 0, 0, 0, 0);
  this_is_main = 0;
  RAW(__NR_rt_sigaction, SIGURG, &old, 0, 8);
  RAW(__NR_rt_sigprocmask, SIG_SETMASK, &mask, 0, 8);
  if (atomic_load(&shared->untraceable)) fprintf(stderr, "threadidfixture: this host lets no process trace another (%s): that part was not checked\n", strerror(atomic_load(&shared->untraceable)));
  return no ? no : "ok";
}

// ---------------------------------------------------------------- locks that two processes share

static int child_step(int n) { return wait_for(&shared->child_step, n); }
static void child_with_locks(void) {
  uint32_t me = (uint32_t)gettid(), parent = (uint32_t)getppid();
  for (int way = SYSCALL; way < WAYS; way++) {
    int at = (way - SYSCALL) * 10;
    // 1: the parent's main thread has the lock.
    CHILD_CHECK(wait_for(&shared->step, at + 1));
    CHILD_CHECK((atomic_load(&shared->lock) & FUTEX_TID_MASK) == parent);
    CHILD_CHECK(futex_by(way, &shared->lock, FUTEX_TRYLOCK_PI, 0, NULL, NULL, 0) == -EAGAIN);
    CHILD_CHECK(futex_by(way, &shared->lock, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0) == -EPERM);
    struct timespec soon = in_ms(CLOCK_REALTIME, 50), far = in_ms(CLOCK_REALTIME, 10000);
    CHILD_CHECK(futex_by(way, &shared->lock, FUTEX_LOCK_PI, 0, &soon, NULL, 0) == -ETIMEDOUT);
    atomic_store(&shared->child_step, at + 1);
    long r = futex_by(way, &shared->lock, FUTEX_LOCK_PI, 0, &far, NULL, 0);
    if (r) CHILD_FAIL("a child waiting for its parent's lock by %s: %ld, the word is %#x", ways[way], r, atomic_load(&shared->lock));
    CHILD_CHECK((atomic_load(&shared->lock) & FUTEX_TID_MASK) == me);
    // 2: the parent waits for this process's.
    atomic_store(&shared->child_step, at + 2);
    CHILD_CHECK(wait_for(&shared->step, at + 2));
    usleep(50000);
    CHILD_CHECK(futex_by(way, &shared->lock, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0) == 0);
    CHILD_CHECK(wait_for(&shared->step, at + 3));
  }
  // Ends with the lock while the parent waits for it.
  int way = SYSCALL;
  CHILD_CHECK(futex_by(way, &shared->lock, FUTEX_LOCK_PI, 0, NULL, NULL, 0) == 0);
  atomic_store(&shared->child_step, 100);
  for (int i = 0; i < 10000 && !(atomic_load(&shared->lock) & FUTEX_WAITERS); i++) usleep(1000);
  usleep(300000);  // from the bit to asleep, on a busy machine too
  _exit(0);
}
// FUTEX_LOCK_PI or FUTEX_TRYLOCK_PI for the lock of one that has ended while another waits. From its end until that one has run, which puts its
// number in the word, the kernel has no owner to wait for and says EINVAL: then again.
static long lock_late(int operation, Lock *l, const struct timespec *until) {
  long r = -EINVAL;
  for (int i = 0; i < 10000 && (r = futex_by(SYSCALL, l, operation, 0, until, NULL, 0)) == -EINVAL; i++) usleep(500);
  return r;
}
// Comes for the lock of a child that has ended while another still waits for it: the lock is that one's, then this one's.
static void *come_late(void *child) {
  siginfo_t info;
  while (waitid(P_PID, (id_t)(intptr_t)child, &info, WEXITED | WNOWAIT) == -1 && errno == EINTR) {}
  // Without a time to give up at, as most wait.
  long r = lock_late(FUTEX_LOCK_PI, &shared->lock, NULL);
  return (void *)(r ? r : futex_by(SYSCALL, &shared->lock, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0));
}
static const char *with_child(void) {
  Lock *l = &shared->lock;
  uint32_t me = (uint32_t)gettid();
  for (int way = SYSCALL; way < WAYS; way++) {
    int at = (way - SYSCALL) * 10;
    // Taken as an app takes it, without a call.
    uint32_t want = 0;
    CHECK(atomic_compare_exchange_strong(l, &want, me));
    CHECK(futex_by(way, l, FUTEX_LOCK_PI, 0, NULL, NULL, 0) == -EDEADLK);
    atomic_store(&shared->step, at + 1);
    CHECK(child_step(at + 1));
    usleep(50000);
    CHECK(atomic_load(l) == (me | FUTEX_WAITERS));
    CHECK(futex_by(way, l, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0) == 0);
    if (!child_step(at + 2)) FAIL("the child did not get the lock its parent left by %s", ways[way]);
    CHECK((atomic_load(l) & FUTEX_TID_MASK) != me);
    struct timespec far = in_ms(CLOCK_REALTIME, 10000);
    atomic_store(&shared->step, at + 2);
    long r = futex_by(way, l, FUTEX_LOCK_PI, 0, &far, NULL, 0);
    if (r) FAIL("waiting for a child's lock by %s: %ld, the word is %#x", ways[way], r, atomic_load(l));
    CHECK((atomic_load(l) & FUTEX_TID_MASK) == me);
    CHECK(futex_by(way, l, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0) == 0 && !(atomic_load(l) & FUTEX_TID_MASK));
    atomic_store(&shared->step, at + 3);
  }
  CHECK(child_step(100));
  uint32_t child = atomic_load(l) & FUTEX_TID_MASK;
  struct timespec far = in_ms(CLOCK_REALTIME, 10000);
  pthread_t late;
  void *later = NULL;
  CHECK(!pthread_create(&late, NULL, come_late, (void *)(intptr_t)child));
  long r = futex_by(SYSCALL, l, FUTEX_LOCK_PI, 0, &far, NULL, 0);
  uint32_t word = atomic_load(l);
  long left = r ? 0 : futex_by(SYSCALL, l, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0);
  pthread_join(late, &later);
  if (r) FAIL("waiting for the lock of a child that ends: %ld, the word is %#x", r, word);
  CHECK(word == (me | FUTEX_WAITERS | FUTEX_OWNER_DIED) && left == 0);
  if (later) FAIL("another thread that came for the lock once the child had ended got %ld", (long)later);
  // It has ended and nobody waited for it yet: its number is still taken, by no thread that will ever leave a lock.
  atomic_store(l, child);
  CHECK(futex_by(SYSCALL, l, FUTEX_LOCK_PI, 0, NULL, NULL, 0) == -ESRCH);
  atomic_store(l, 0);
  return NULL;
}

// Turns at one lock by threads of this process and by forked children, taken as libdispatch takes its own.
enum { TURNS = 4000, CHILDREN = 3, THREADS = 3 };
static long take_turns(void) {
  uint32_t me = (uint32_t)gettid();
  for (int i = 0; i < TURNS; i++) {
    uint32_t want = 0;
    if (!atomic_compare_exchange_strong(&shared->lock, &want, me)) {
      struct timespec far = in_ms(CLOCK_REALTIME, 20000);
      long r = futex_by(SYSCALL, &shared->lock, FUTEX_LOCK_PI, 0, &far, NULL, 0);
      if (r) return r;
    }
    if ((atomic_load(&shared->lock) & FUTEX_TID_MASK) != me) return -1000;
    long n = shared->count;
    if (i % 64 == 0) sched_yield();
    shared->count = n + 1;
    want = me;
    if (!atomic_compare_exchange_strong(&shared->lock, &want, 0)) {
      long r = futex_by(SYSCALL, &shared->lock, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0);
      if (r) return r - 2000;
    }
  }
  return 0;
}
static void *turns_thread(void *arg) { return (void)arg, (void *)take_turns(); }
static const char *contended(void) {
  pid_t child[CHILDREN];
  pthread_t t[THREADS];
  int threads = 0;
  for (int i = 0; i < CHILDREN; i++) {
    if (!(child[i] = fork())) {
      long r = take_turns();
      if (r) snprintf(shared->err, sizeof shared->err, "a child's turns ended with %ld", r);
      _exit(r != 0);
    }
  }
  while (threads < THREADS && !pthread_create(&t[threads], NULL, turns_thread, NULL)) threads++;
  long bad = take_turns();
  for (int i = 0; i < threads; i++) {
    void *r;
    pthread_join(t[i], &r);
    if (r) bad = (long)r;
  }
  int failed = threads < THREADS;
  for (int i = 0; i < CHILDREN; i++) {
    int status = -1;
    while (child[i] > 0 && waitpid(child[i], &status, 0) == -1 && errno == EINTR) {}
    if (status) failed = 1;
  }
  if (bad) FAIL("a thread's turns at the shared lock ended with %ld", bad);
  if (shared->err[0]) FAIL("%s", shared->err);
  if (failed) return "a thread or a child was not there";
  long want = (long)TURNS * (CHILDREN + THREADS + 1);
  if (shared->count != want) FAIL("%ld turns counted under the shared lock, not %ld", shared->count, want);
  if (atomic_load(&shared->lock) & FUTEX_TID_MASK) FAIL("the shared lock is left with %#x", atomic_load(&shared->lock));
  return NULL;
}
static const char *pi_processes(void) {
  const char *no = share();
  if (no) return no;
  CHECK(gettid() == getpid());
  pid_t child = fork();
  if (!child) child_with_locks();
  CHECK(child > 0);
  pthread_t watcher;
  if ((no = start_watch(child, &watcher))) return no;
  no = with_child();
  static char said[300];
  if (no) snprintf(said, sizeof said, "%s", no), kill(child, SIGKILL);
  const char *ended = finish(child, watcher);
  if (shared->err[0]) return ended;
  if (no) return said;
  if (ended) return ended;
  return (no = share()) || (no = contended()) ? no : "ok";
}

// ---------------------------------------------------------------- waiters moved to a lock

static struct { Lock *seq, *lock; int flag, way; _Atomic(const char *) bad; } rq;
static void bad(const char *what) {
  const char *none = NULL;
  atomic_compare_exchange_strong(&rq.bad, &none, what);
}
// As a condition variable waits: with the lock, then without it until told, then with it.
static void wait_told(int clock_flag) {
  uint32_t me = (uint32_t)gettid();
  int way = rq.way;
  if (futex_by(way, rq.lock, FUTEX_LOCK_PI | rq.flag, 0, NULL, NULL, 0)) return bad("a waiter's FUTEX_LOCK_PI failed");
  uint32_t seq = atomic_load(rq.seq);
  atomic_fetch_add(&shared->ready, 1);
  if (futex_by(way, rq.lock, FUTEX_UNLOCK_PI | rq.flag, 0, NULL, NULL, 0)) return bad("a waiter's FUTEX_UNLOCK_PI failed");
  struct timespec far = in_ms(clock_flag ? CLOCK_REALTIME : CLOCK_MONOTONIC, 10000);
  long r = futex_by(way, rq.seq, FUTEX_WAIT_REQUEUE_PI | rq.flag | clock_flag, seq, &far, rq.lock, 0);
  if (r == -EAGAIN) return atomic_store(&shared->early, 1);  // told before it slept: the round is not one
  if (r) return bad(r == -ETIMEDOUT ? "FUTEX_WAIT_REQUEUE_PI timed out" : "FUTEX_WAIT_REQUEUE_PI failed");
  if ((atomic_load(rq.lock) & FUTEX_TID_MASK) != me) return bad("a waiter came back without the lock's word saying it has it");
  long n = shared->count;
  usleep(2000);
  shared->count = n + 1;
  atomic_fetch_add(&shared->had, 1);
  if (futex_by(way, rq.lock, FUTEX_UNLOCK_PI | rq.flag, 0, NULL, NULL, 0)) bad("a waiter's last FUTEX_UNLOCK_PI failed");
}
static void *wait_thread(void *flag) { return wait_told((int)(intptr_t)flag), NULL; }
static int tell_after_ms;
static void *tell_thread(void *many) {
  int waiters = (int)(intptr_t)many, way = rq.way;
  if (!wait_for(&shared->ready, waiters)) return bad("the waiters did not come"), NULL;
  usleep(tell_after_ms * 1000);  // from the unlock to asleep
  if (futex_by(way, rq.lock, FUTEX_LOCK_PI | rq.flag, 0, NULL, NULL, 0)) return bad("the teller's FUTEX_LOCK_PI failed"), NULL;
  uint32_t seq = atomic_fetch_add(rq.seq, 1) + 1;
  long wrong = futex_by(way, rq.seq, FUTEX_CMP_REQUEUE_PI | rq.flag, 1, (void *)(intptr_t)INT_MAX, rq.lock, seq + 1);
  long two = futex_by(way, rq.seq, FUTEX_CMP_REQUEUE_PI | rq.flag, 2, (void *)(intptr_t)INT_MAX, rq.lock, seq);
  long one = futex_by(way, rq.seq, FUTEX_CMP_REQUEUE_PI | rq.flag, 1, 0, rq.lock, seq);
  long rest = futex_by(way, rq.seq, FUTEX_CMP_REQUEUE_PI | rq.flag, 1, (void *)(intptr_t)INT_MAX, rq.lock, seq);
  usleep(20000);
  if (wrong != -EAGAIN || two != -EINVAL) bad("FUTEX_CMP_REQUEUE_PI with another value or two to wake");
  if (one != 1 || rest != waiters - 1) bad("FUTEX_CMP_REQUEUE_PI did not say how many it woke and moved");
  if (atomic_load(&shared->had)) bad("a waiter came back while the teller had the lock");
  if (futex_by(way, rq.lock, FUTEX_UNLOCK_PI | rq.flag, 0, NULL, NULL, 0)) bad("the teller's FUTEX_UNLOCK_PI failed");
  return NULL;
}
static const char *requeue_round(int way, int flag) {
  static Lock mine[2];
  const char *no = share();
  if (no) return no;
  atomic_store(&mine[0], 7), atomic_store(&mine[1], 0), atomic_store(&shared->seq, 7), atomic_store(&rq.bad, NULL);
  rq.way = way, rq.flag = flag;
  rq.seq = flag ? &mine[0] : &shared->seq, rq.lock = flag ? &mine[1] : &shared->lock;
  struct timespec past = in_ms(CLOCK_MONOTONIC, 30);
  CHECK(futex_by(way, rq.seq, FUTEX_WAIT_REQUEUE_PI | flag, 8, NULL, rq.lock, 0) == -EAGAIN);
  CHECK(futex_by(way, rq.seq, FUTEX_WAIT_REQUEUE_PI | flag, 7, NULL, rq.seq, 0) == -EINVAL);
  CHECK(futex_by(way, rq.seq, FUTEX_WAIT_REQUEUE_PI | flag, 7, &past, rq.lock, 0) == -ETIMEDOUT && !atomic_load(rq.lock));
  // This thread, two others and, for a lock in shared memory, a child.
  int waiters = flag ? 3 : 4;
  pid_t child = 0;
  if (!flag && !(child = fork())) {
    wait_told(0);
    if (atomic_load(&rq.bad)) snprintf(shared->err, sizeof shared->err, "in a child: %s", atomic_load(&rq.bad));
    _exit(shared->err[0] != 0);
  }
  pthread_t t[3];
  int n = 0;
  if (!pthread_create(&t[n], NULL, wait_thread, NULL)) n++;
  if (!pthread_create(&t[n], NULL, wait_thread, (void *)(intptr_t)FUTEX_CLOCK_REALTIME)) n++;
  if (!pthread_create(&t[n], NULL, tell_thread, (void *)(intptr_t)waiters)) n++;
  if (n < 3) bad("pthread_create failed");
  else wait_told(0);
  while (n) pthread_join(t[--n], NULL);
  int status = 0;
  while (child > 0 && waitpid(child, &status, 0) == -1 && errno == EINTR) {}
  if (atomic_load(&shared->early)) return "a waiter was told before it slept";
  if (atomic_load(&rq.bad)) FAIL("%s lock, %s: %s", flag ? "private" : "shared", ways[way], atomic_load(&rq.bad));
  if (shared->err[0]) FAIL("%s", shared->err);
  if (child < 0 || status) FAIL("the child ended with %#x", status);
  if (shared->count != waiters || atomic_load(&shared->had) != waiters) FAIL("%ld of %d waiters had the lock alone", shared->count, waiters);
  if (atomic_load(rq.lock) & FUTEX_TID_MASK) FAIL("the lock is left with %#x", atomic_load(rq.lock));
  return NULL;
}
static const char *pi_requeue(void) {
  CHECK(gettid() == getpid());
  for (int way = SYSCALL; way < WAYS; way++) {
    for (int shares = 0; shares < 2; shares++) {
      const char *no = NULL;
      tell_after_ms = 100;
      do no = requeue_round(way, shares ? 0 : FUTEX_PRIVATE_FLAG);
      while (no && shared && atomic_load(&shared->early) && (tell_after_ms *= 2) <= 1600);
      if (no) return no;
    }
  }
  return "ok";
}

// ---------------------------------------------------------------- owners that end while others come and wait

// A child has the lock and ends while another waits, which gets it and ends with it as well, once the main thread has come:
// that one waits behind it for the kernel, so the lock is its own then. [short_first]: it comes with little time before.
static const char *late_round(int short_first) {
  const char *no = share();
  if (no) return no;
  Lock *l = &shared->lock;
  pid_t first = fork();
  if (!first) {
    if (!futex_by(SYSCALL, l, FUTEX_LOCK_PI, 0, NULL, NULL, 0)) atomic_store(&shared->ready, 1), wait_for(&shared->step, 1);
    _exit(0);
  }
  int held = first > 0 && wait_for(&shared->ready, 1);
  pid_t second = held ? fork() : -1;
  if (!second) {
    struct timespec far = in_ms(CLOCK_REALTIME, 10000);
    atomic_store(&shared->had, futex_by(SYSCALL, l, FUTEX_LOCK_PI, 0, &far, NULL, 0) ? -1 : 1);
    wait_for(&shared->step, 2);
    usleep(150000);
    _exit(0);
  }
  for (int i = 0; second > 0 && i < 10000 && !(atomic_load(l) & FUTEX_WAITERS); i++) usleep(1000);
  usleep(200000);  // asleep by now, and not about to wake: it looks twice a second
  atomic_store(&shared->step, 1);
  siginfo_t info;
  while (first > 0 && waitid(P_PID, (id_t)first, &info, WEXITED | WNOWAIT) == -1 && errno == EINTR) {}
  long r = 0, quick = 0, tried = -EAGAIN;
  if (short_first) {
    tried = lock_late(FUTEX_TRYLOCK_PI, l, NULL);
    struct timespec soon = in_ms(CLOCK_REALTIME, 20);
    quick = lock_late(FUTEX_LOCK_PI, l, &soon);
    if (!quick) r = futex_by(SYSCALL, l, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0);
  }
  atomic_store(&shared->step, 2);
  struct timespec far = in_ms(CLOCK_REALTIME, 10000);
  if (!r) r = lock_late(FUTEX_LOCK_PI, l, &far);
  if (!r) r = futex_by(SYSCALL, l, FUTEX_UNLOCK_PI, 0, NULL, NULL, 0);
  while (first > 0 && waitpid(first, NULL, 0) == -1 && errno == EINTR) {}
  while (second > 0 && waitpid(second, NULL, 0) == -1 && errno == EINTR) {}
  if (!held || second < 0) return "the children did not come";
  if (tried != -EAGAIN) FAIL("a try for a lock that a waiter is to have after its owner ended: %ld", tried);
  if (quick && quick != -ETIMEDOUT) FAIL("20 ms for a lock that a waiter is to have after its owner ended: %ld", quick);
  if (r) FAIL("behind a waiter that got the lock of an owner that ended, and ended too: %ld, the word is %#x", r, atomic_load(l));
  if (atomic_load(&shared->had) != 1) return "the one that waited first did not get the lock";
  return NULL;
}

// The teller ends with the lock right after FUTEX_CMP_REQUEUE_PI. Both are on one processor, where the waiter's turn comes
// once the teller is gone.
static struct { Lock *seq, *lock; int flag, cpu, moved; } end;
enum { SCHED_WHEN_IDLE = 5 };
static void on_one_cpu(void) {
  unsigned long mask[16] = {0};
  mask[end.cpu / 64] = 1ul << end.cpu % 64;
  syscall(__NR_sched_setaffinity, 0, sizeof mask, mask);
}
static void *end_waiter(void *arg) {
  uint32_t seq = atomic_load(end.seq);
  int none = 0;
  on_one_cpu();
  atomic_store(&shared->step, gettid());
  syscall(__NR_sched_setscheduler, 0, SCHED_WHEN_IDLE, &none);
  atomic_store(&shared->ready, 1);
  struct timespec far = in_ms(CLOCK_MONOTONIC, 20000);
  long r = futex_by(SYSCALL, end.seq, FUTEX_WAIT_REQUEUE_PI | end.flag, seq, &far, end.lock, 0);
  if (!r) r = futex_by(SYSCALL, end.lock, FUTEX_UNLOCK_PI | end.flag, 0, NULL, NULL, 0) ? -1000 : 0;
  shared->count = r;
  atomic_store(&shared->had, 1);
  return arg;
}
static void *end_teller(void *arg) {
  on_one_cpu();
  if (futex_by(SYSCALL, end.lock, FUTEX_LOCK_PI | end.flag, 0, NULL, NULL, 0)) return arg;
  uint32_t seq = atomic_fetch_add(end.seq, 1) + 1;
  futex_by(SYSCALL, end.seq, FUTEX_CMP_REQUEUE_PI | end.flag, 1, (void *)(intptr_t)INT_MAX, end.lock, seq);
  return arg;
}
static const char *teller_ends(int flag) {
  static Lock mine[2];
  const char *no = share();
  if (no) return no;
  atomic_store(&mine[0], 7), atomic_store(&mine[1], 0), atomic_store(&shared->seq, 7);
  end.seq = flag ? &mine[0] : &shared->seq, end.lock = flag ? &mine[1] : &shared->lock, end.flag = flag;
  unsigned long mask[16] = {0};
  if (syscall(__NR_sched_getaffinity, 0, sizeof mask, mask) < 0) return "sched_getaffinity failed";
  for (end.cpu = 0; end.cpu < 1023 && !(mask[end.cpu / 64] >> end.cpu % 64 & 1);) end.cpu++;
  pthread_t waiter, teller;  // threads for a shared lock too: a process takes longer to end, and the waiter runs before
  CHECK(!pthread_create(&waiter, NULL, end_waiter, NULL));
  if (!wait_for(&shared->ready, 1)) return "the waiter did not come";
  usleep(30000);
  int made = !pthread_create(&teller, NULL, end_teller, NULL);
  if (made) pthread_join(teller, NULL);
  syscall(__NR_sched_setaffinity, atomic_load(&shared->step), sizeof mask, mask);  // giving up SCHED_IDLE takes a privilege
  pthread_join(waiter, NULL);
  if (!made) return "the teller did not come";
  if (shared->count == -EAGAIN) return NULL;  // told before it slept
  end.moved++;
  if (!atomic_load(&shared->had) || shared->count)
    FAIL("FUTEX_WAIT_REQUEUE_PI, a %s lock, its owner ended after FUTEX_CMP_REQUEUE_PI: %ld", flag ? "private" : "shared", shared->count);
  return NULL;
}
static const char *pi_owners_end(void) {
  CHECK(gettid() == getpid());
  const char *no;
  if ((no = late_round(0)) || (no = late_round(1))) return no;
  for (int flag = 0; flag <= FUTEX_PRIVATE_FLAG; flag += FUTEX_PRIVATE_FLAG) {
    end.moved = 0;
    for (int i = 0; i < 100 && end.moved < 8; i++) if ((no = teller_ends(flag))) return no;
    if (!end.moved) return "no waiter slept in time to be moved";
  }
  return "ok";
}

// ---------------------------------------------------------------- /proc by a call of one's own

// What a handler on an alternate signal stack of [size] gets; the stack ends in a page nobody may touch.
static struct { char link[64]; long dir, comm, n; } by_handler;
static void on_proc(int s) {
  (void)s;
  by_handler.dir = answer(syscall(__NR_openat, AT_FDCWD, "/proc/self/task", O_RDONLY | O_DIRECTORY | O_CLOEXEC));
  by_handler.comm = answer(syscall(__NR_openat, AT_FDCWD, "/proc/thread-self/comm", O_RDONLY | O_CLOEXEC));
  by_handler.n = answer(syscall(__NR_readlinkat, AT_FDCWD, "/proc/thread-self", by_handler.link, sizeof by_handler.link - 1));
}
static const char *proc_in_handler(size_t size, const char *thread_self) {
  enum { GUARD = 65536 };
  char *map = mmap(NULL, GUARD + size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  CHECK(map != MAP_FAILED && !mprotect(map, GUARD, PROT_NONE));
  uint64_t urg = 1ull << (SIGURG - 1), mask = 0;
  stack_t ss = {.ss_sp = map + GUARD, .ss_size = size}, old_ss;
  Action old = {0};
  memset(&by_handler, 0, sizeof by_handler);
  int bad = RAW(__NR_rt_sigprocmask, SIG_UNBLOCK, &urg, &mask, 8) || RAW(__NR_sigaltstack, &ss, &old_ss) || set_handler(SIGURG, on_proc, SA_ONSTACK | SA_RESTART, &old);
  if (!bad) tgkill(getpid(), gettid(), SIGURG);
  RAW(__NR_rt_sigaction, SIGURG, &old, 0, 8);
  RAW(__NR_sigaltstack, &old_ss, NULL);
  RAW(__NR_rt_sigprocmask, SIG_SETMASK, &mask, 0, 8);
  munmap(map, GUARD + size);
  if (by_handler.dir >= 0) close((int)by_handler.dir);
  if (by_handler.comm >= 0) close((int)by_handler.comm);
  CHECK(!bad);
  if (by_handler.dir < 0 || by_handler.comm < 0 || by_handler.n <= 0)
    FAIL("a handler with %zu bytes of stack: /proc/self/task %ld, /proc/thread-self/comm %ld, the link %ld", size, by_handler.dir, by_handler.comm, by_handler.n);
  if (thread_self && strcmp(by_handler.link, thread_self)) FAIL("/proc/thread-self is %s in a handler with %zu bytes of stack, not %s", by_handler.link, size, thread_self);
  return NULL;
}
static const char *proc_paths(void) {
  CHECK(gettid() == getpid());
  char want[64], comm_path[96], comm[64], text[64];
  snprintf(want, sizeof want, "%d/task/%d", getpid(), getpid());
  snprintf(comm_path, sizeof comm_path, "/proc/self/task/%d/comm", getpid());
  CHECK(slurp(FUNCTION, comm_path, comm, sizeof comm) > 0);
  long page = sysconf(_SC_PAGESIZE);
  char *map = mmap(NULL, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  CHECK(map != MAP_FAILED && !mprotect(map + page, page, PROT_NONE));
  char *gone = map + page, *cut = gone - strlen(comm_path), *whole = cut - 1;
  for (int way = SYSCALL; way < WAYS; way++) {
    memset(text, 0, sizeof text);
    CHECK(CALL(way, __NR_readlinkat, AT_FDCWD, "/proc/thread-self", text, sizeof text - 1) == (long)strlen(want) && !strcmp(text, want));
    CHECK(slurp(way, comm_path, text, sizeof text) > 0 && !strcmp(text, comm));
    // A path that cannot be read, or whose end cannot, and a place for the answer that cannot be written.
    const char *bad_paths[] = {NULL, (const char *)3, gone, cut};
    memcpy(cut, comm_path, strlen(comm_path));
    for (int i = 0; i < 4; i++) {
      long opened = CALL(way, __NR_openat, AT_FDCWD, bad_paths[i], O_RDONLY | O_CLOEXEC), read = CALL(way, __NR_readlinkat, AT_FDCWD, bad_paths[i], text, sizeof text);
      if (opened != -EFAULT || read != -EFAULT) FAIL("path %d that cannot be read, by %s: openat %ld, readlinkat %ld", i, ways[way], opened, read);
    }
    CHECK(CALL(way, __NR_readlinkat, AT_FDCWD, "/proc/thread-self", gone, 64) == -EFAULT);
    CHECK(CALL(way, __NR_readlinkat, AT_FDCWD, "/proc/thread-self", text, 0) == -EINVAL);
    // One that ends with the last byte that can be read.
    strcpy(whole, comm_path);
    CHECK(slurp(way, whole, text, sizeof text) > 0 && !strcmp(text, comm));
  }
#ifdef __NR_open
  long fd = answer(syscall(__NR_open, comm_path, O_RDONLY | O_CLOEXEC));
  CHECK(fd >= 0);
  long n = read((int)fd, text, sizeof text - 1);
  close((int)fd);
  CHECK(n > 0 && (text[n] = 0, !strcmp(text, comm)));
  CHECK(answer(syscall(__NR_open, gone, O_RDONLY | O_CLOEXEC)) == -EFAULT);
#endif
#ifdef __NR_readlink
  memset(text, 0, sizeof text);
  CHECK(answer(syscall(__NR_readlink, "/proc/thread-self", text, sizeof text - 1)) == (long)strlen(want) && !strcmp(text, want));
  CHECK(answer(syscall(__NR_readlink, "/proc/thread-self", gone, 64)) == -EFAULT);
#endif
  munmap(map, 2 * page);
  const char *no;
  if ((no = proc_in_handler(128 * 1024, want)) || (no = proc_in_handler(16384, NULL))) return no;
  return "ok";
}

// ---------------------------------------------------------------- the clock of a thread's CPU time

static long clock_by(int way, long n, clockid_t clock, struct timespec *t) {
  if (way == FUNCTION) return answer(n == __NR_clock_gettime ? clock_gettime(clock, t) : clock_getres(clock, t));
  return CALL(way, n, clock, t);
}
static long long cpu_ns(struct timespec t) { return t.tv_sec * 1000000000LL + t.tv_nsec; }
static void burn(long long ns) {
  struct timespec t;
  clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
  long long until = cpu_ns(t) + ns;
  while (cpu_ns(t) < until) clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
}
static const char *thread_clock(void) {
  CHECK(gettid() == getpid());
  // By dlsym: macOS has none of these, and the loader's tests count the imports it lacks.
  int (*id_of)(pthread_t, clockid_t *) = dlsym(RTLD_DEFAULT, "pthread_getcpuclockid");
  int (*sleep_on)(clockid_t, int, const struct timespec *, struct timespec *) = dlsym(RTLD_DEFAULT, "clock_nanosleep");
  CHECK(id_of && sleep_on);
  clockid_t mine = (clockid_t)(~(unsigned)gettid() << 3 | 6), told = 0;
  CHECK(id_of(pthread_self(), &told) == 0);
  if (told != mine) FAIL("pthread_getcpuclockid says %#x, the clock of thread %d is %#x", told, gettid(), mine);
  struct timespec one = {0, 1};
  for (int way = 0; way < WAYS; way++) {
    struct timespec before, clock, after, res = {9, 9};
    burn(30000000);
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &before);
    long r = clock_by(way, __NR_clock_gettime, mine, &clock);
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &after);
    if (r || cpu_ns(clock) < cpu_ns(before) || cpu_ns(clock) > cpu_ns(after))
      FAIL("the thread's clock by %s: %ld, %lld ns, between %lld and %lld", ways[way], r, cpu_ns(clock), cpu_ns(before), cpu_ns(after));
    CHECK(clock_by(way, __NR_clock_getres, mine, &res) == 0 && res.tv_sec == 0);
    // A thread cannot sleep on its own: another's time that has passed already would be 0.
    r = way == FUNCTION ? -sleep_on(mine, TIMER_ABSTIME, &one, NULL) : CALL(way, __NR_clock_nanosleep, mine, TIMER_ABSTIME, &one, NULL);
    if (r != -EINVAL) FAIL("sleeping on the thread's own clock by %s: %ld", ways[way], r);
    // A timer on it runs out once the thread has used that time.
    int timer = -1;
    struct sigevent none = {.sigev_notify = SIGEV_NONE};
    struct itimerspec in20 = {.it_value = {0, 20000000}}, left = {0};
    CHECK(CALL(way == FUNCTION ? SYSCALL : way, __NR_timer_create, mine, &none, &timer) == 0);
    CHECK(syscall(__NR_timer_settime, timer, 0, &in20, NULL) == 0);
    burn(40000000);
    CHECK(syscall(__NR_timer_gettime, timer, &left) == 0);
    syscall(__NR_timer_delete, timer);
    if (cpu_ns(left.it_value)) FAIL("a timer for 20 ms of the thread's time by %s has %lld ns left after 40", ways[way], cpu_ns(left.it_value));
  }
  return "ok";
}

// ---------------------------------------------------------------- a handler on the alternate signal stack

#ifdef __aarch64__
enum { ALT = 128 * 1024, SMALL = 16384, PAD = 32768, DEEP = 84 * 1024 };
static struct {
  char *stack;
  size_t size;
  Lock lock;
  _Atomic int depth, nested, held;
  long got;
  int changed, nested_above, files, deep;
  char copy[ALT];
} alt;
__attribute__((noinline)) static void outer_handler(void) {
  // The frames of this handler and of what it interrupted, from `pad` up. A nested handler's belong below; one that
  // starts at the top writes over them, and only the copy brings this one back to say so.
  volatile char pad[PAD];
  for (int i = 0; i < PAD; i++) pad[i] = (char)i;
  char *from = (char *)pad;
  __asm__("" : "+r"(from));  // or the compiler sees a copy to `pad` alone, which nobody reads
  size_t n = (size_t)(alt.stack + alt.size - from);
  memcpy(alt.copy, from, n);
  alt.got = RAW(__NR_futex, &alt.lock, FUTEX_LOCK_PI | FUTEX_PRIVATE_FLAG, 0, NULL, 0, 0);
  alt.changed = memcmp(alt.copy, from, n) != 0;
  if (alt.changed) memcpy(from, alt.copy, n);
  __asm__ volatile("" : : "r"(from) : "memory");
}
static void on_alt(int s) {
  (void)s;
  char here;
  if (atomic_fetch_add(&alt.depth, 1)) {
    alt.nested_above = &here > alt.stack + alt.size - PAD;
    atomic_store(&alt.nested, 1);
  } else {
    outer_handler();
  }
}
static void *alt_holder(void *arg) {
  long main_thread = (long)(intptr_t)arg;
  RAW(__NR_futex, &alt.lock, FUTEX_LOCK_PI | FUTEX_PRIVATE_FLAG, 0, NULL, 0, 0);
  atomic_store(&alt.held, 1);
  // The handler waits for the lock in its raw call, and another signal comes.
  for (int i = 0; i < 5000 && !(atomic_load(&alt.lock) & FUTEX_WAITERS); i++) usleep(1000);
  usleep(20000);
  RAW(__NR_tgkill, getpid(), main_thread, SIGURG);
  wait_for(&alt.nested, 1);
  usleep(20000);
  RAW(__NR_futex, &alt.lock, FUTEX_UNLOCK_PI | FUTEX_PRIVATE_FLAG, 0, NULL, 0, 0);
  return NULL;
}
// What a crash handler reads, with as much stack as SIGSTKSZ gives it: the shim's own frames for these have more.
static void on_small(int s) {
  (void)s;
  char name[32], text[64];
  long task = RAW(__NR_openat, AT_FDCWD, "/proc/self/task", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  snprintf(name, sizeof name, "%ld/comm", RAW(__NR_gettid));
  long fd = RAW(__NR_openat, task, name, O_RDONLY | O_CLOEXEC);
  long n = RAW(__NR_read, fd, text, sizeof text), link = RAW(__NR_readlinkat, AT_FDCWD, "/proc/thread-self", text, sizeof text);
  RAW(__NR_close, fd), RAW(__NR_close, task);
  alt.files += n > 0 && link > 0;
}
// The same where the interrupted raw call is, on the stack apksim runs those on: below frames that take most of it.
static void on_deep(int s) {
  volatile char pad[DEEP];
  for (int i = 0; i < DEEP; i++) pad[i] = (char)(i * 7);
  int before = alt.files, same = 1;
  on_small(s);
  for (int i = 0; i < DEEP; i++) same &= pad[i] == (char)(i * 7);
  alt.deep = same && alt.files == before + 1;
  atomic_store(&alt.nested, 1);
}
static const char *signal_stack(void) {
  memset(&alt, 0, sizeof alt);
  char *map = mmap(NULL, ALT + SMALL, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  CHECK(map != MAP_FAILED && !mprotect(map, SMALL, PROT_NONE));
  alt.stack = map + SMALL, alt.size = ALT;
  uint64_t urg = 1ull << (SIGURG - 1), mask = 0;
  stack_t ss = {.ss_sp = alt.stack, .ss_size = ALT}, old_ss;
  Action old = {0};
  CHECK(!RAW(__NR_rt_sigprocmask, SIG_UNBLOCK, &urg, &mask, 8) && !RAW(__NR_sigaltstack, &ss, &old_ss));
  CHECK(!set_handler(SIGURG, on_alt, SA_ONSTACK | SA_NODEFER | SA_RESTART, &old));
  long me = RAW(__NR_gettid);
  pthread_t t;
  int made = !pthread_create(&t, NULL, alt_holder, (void *)(intptr_t)me);
  // By the function: a signal that comes during a raw call of this thread is a case of its own ("reentrant").
  if (made && wait_for(&alt.held, 1)) tgkill(getpid(), (pid_t)me, SIGURG);
  if (made) pthread_join(t, NULL);
  long left = RAW(__NR_futex, &alt.lock, FUTEX_UNLOCK_PI | FUTEX_PRIVATE_FLAG, 0, NULL, 0, 0);
  ss.ss_size = SMALL;
  int over = alt.nested_above || alt.changed;
  long small = RAW(__NR_sigaltstack, &ss, NULL);
  if (!over && !small && !(small = set_handler(SIGURG, on_small, SA_ONSTACK | SA_RESTART, NULL))) {
    tgkill(getpid(), (pid_t)me, SIGURG);
    RAW(__NR_tgkill, getpid(), me, SIGURG);  // arrives in this call
  }
  int files = alt.files, deep = 0;
  if (!over && !small && !set_handler(SIGURG, on_deep, SA_RESTART, NULL)) {
    atomic_store(&alt.lock, 0), atomic_store(&alt.nested, 0), atomic_store(&alt.held, 0);
    if (!pthread_create(&t, NULL, alt_holder, (void *)(intptr_t)me)) {
      deep = wait_for(&alt.held, 1) && !RAW(__NR_futex, &alt.lock, FUTEX_LOCK_PI | FUTEX_PRIVATE_FLAG, 0, NULL, 0, 0) && alt.deep;
      pthread_join(t, NULL);
    }
  }
  RAW(__NR_rt_sigaction, SIGURG, &old, 0, 8);
  RAW(__NR_sigaltstack, &old_ss, NULL);
  RAW(__NR_rt_sigprocmask, SIG_SETMASK, &mask, 0, 8);
  munmap(map, ALT + SMALL);
  CHECK(made && atomic_load(&alt.nested) && alt.got == 0 && left == 0);
  if (over) return "a signal during a handler's raw call started a handler over the frames of the first";
  CHECK(!small && files == 2);
  if (!deep) return "a handler deep in the stack of the raw call it interrupted lost its frames, or the files it read";
  return "ok";
}
#else
static const char *signal_stack(void) { return "ok"; }
#endif

const char *check_thread_ids(const char *name) {
  return !strcmp(name, "childAndParent") ? child_and_parent()
         : !strcmp(name, "piProcesses")  ? pi_processes()
         : !strcmp(name, "piRequeue")    ? pi_requeue()
         : !strcmp(name, "piOwnersEnd")  ? pi_owners_end()
         : !strcmp(name, "procPaths")    ? proc_paths()
         : !strcmp(name, "threadClock")  ? thread_clock()
         : !strcmp(name, "signalStack")  ? signal_stack()
                                         : "no such check";
}
