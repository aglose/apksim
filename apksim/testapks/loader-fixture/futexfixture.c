// Part of libloaderfixture.so: the futex system call's locks that name their owner (FUTEX_LOCK_PI and its kin), as libdispatch has them under Swift:
// uncontended, a thread puts its gettid in the word and takes it out again without a call. What is asked here is what
// Linux's kernel/futex/pi.c answers; on a device (and on Linux when the main-thread TID swap is inactive) the kernel
// itself does, while on macOS and on Linux with the TID swap active apksim handles PI futexes in userspace. NativeLoaderTest runs it.
#define _GNU_SOURCE
#include <android/sharedmem.h>
#include <errno.h>
#include <linux/futex.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#ifndef FUTEX_LOCK_PI2
#define FUTEX_LOCK_PI2 13
#endif

static char err[300];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

typedef _Atomic uint32_t Lock;
// The call's answer, or minus its errno.
static long pi(Lock *l, int op, const struct timespec *until) {
  errno = 0;
  long r = syscall(SYS_futex, l, op | FUTEX_PRIVATE_FLAG, 0, until, NULL, 0);
  return r == -1 ? -errno : r;
}
static uint32_t me(void) { return (uint32_t)gettid(); }
static struct timespec in_ms(int clock, long ms) {  // whole seconds when there are none left
  struct timespec t;
  clock_gettime(clock, &t);
  t.tv_sec += ms / 1000, t.tv_nsec += ms % 1000 * 1000000;
  if (t.tv_nsec >= 1000000000) t.tv_nsec -= 1000000000, t.tv_sec++;
  return t;
}
static long now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
#define EXPECT(call, want) do { long r_ = (call); if (r_ != (want)) FAIL(#call ": %ld, not %ld", r_, (long)(want)); } while (0)
#define WORD(l, want) do { uint32_t w_ = atomic_load(l), x_ = (uint32_t)(want); if (w_ != x_) FAIL("line %d: the word is %#x, not %#x", __LINE__, w_, x_); } while (0)

static void *thread_id(void *out) {
  *(uint32_t *)out = me();
  return NULL;
}
// One thread: the word's bits and the errors.
const char *check_pi_futex(void) {
  static Lock l;
  atomic_store(&l, 0);
  EXPECT(pi(&l, FUTEX_LOCK_PI, NULL), 0);
  WORD(&l, me());
  EXPECT(pi(&l, FUTEX_LOCK_PI, NULL), -EDEADLK);
  EXPECT(pi(&l, FUTEX_TRYLOCK_PI, NULL), -EDEADLK);
  EXPECT(pi(&l, FUTEX_UNLOCK_PI, NULL), 0);
  WORD(&l, 0);
  EXPECT(pi(&l, FUTEX_UNLOCK_PI, NULL), -EPERM);
  EXPECT(pi(&l, FUTEX_TRYLOCK_PI, NULL), 0);
  WORD(&l, me());
  atomic_fetch_or(&l, FUTEX_WAITERS);  // one that gave up left this behind
  EXPECT(pi(&l, FUTEX_UNLOCK_PI, NULL), 0);
  WORD(&l, 0);
  // Free, with a bit left in it: a robust lock's owner that died stays told, a waiter that is no more does not.
  atomic_store(&l, FUTEX_OWNER_DIED);
  EXPECT(pi(&l, FUTEX_LOCK_PI, NULL), 0);
  WORD(&l, me() | FUTEX_OWNER_DIED);
  EXPECT(pi(&l, FUTEX_UNLOCK_PI, NULL), 0);
  atomic_store(&l, FUTEX_WAITERS);
  EXPECT(pi(&l, FUTEX_LOCK_PI, NULL), 0);
  WORD(&l, me());
  EXPECT(pi(&l, FUTEX_UNLOCK_PI, NULL), 0);
  WORD(&l, 0);
  EXPECT(pi(&l, FUTEX_LOCK_PI, (&(struct timespec){0, 1000000000})), -EINVAL);
  EXPECT(pi(&l, FUTEX_LOCK_PI, (&(struct timespec){-1, 0})), -EINVAL);
  // A free lock is had even with a deadline that has passed: the kernel tries before it looks at the time.
  EXPECT(pi(&l, FUTEX_LOCK_PI, (&(struct timespec){1, 0})), 0);
  WORD(&l, me());
  EXPECT(pi(&l, FUTEX_UNLOCK_PI, NULL), 0);
  EXPECT(pi(&l, FUTEX_LOCK_PI | FUTEX_CLOCK_REALTIME, NULL), -ENOSYS);
  WORD(&l, 0);
  // The owner is a thread that has ended (a moment after it can be joined).
  uint32_t gone = 0;
  pthread_t t;
  if (pthread_create(&t, NULL, thread_id, &gone)) FAIL("pthread_create failed");
  pthread_join(t, NULL);
  if (!gone || gone == me()) FAIL("a thread's gettid is %u, this one's %u", gone, me());
  long r = 0;
  for (int i = 0; i < 200 && r != -ESRCH; i++) {
    atomic_store(&l, gone);
    if ((r = pi(&l, FUTEX_TRYLOCK_PI, NULL)) == -EAGAIN) usleep(10000);
    else if (r != -ESRCH) break;
  }
  EXPECT(r, -ESRCH);
  WORD(&l, gone | FUTEX_WAITERS);
  EXPECT(pi(&l, FUTEX_LOCK_PI, NULL), -ESRCH);
  return "ok";
}

// Another thread that owns the lock until it is told to leave it, by the call or by ending.
static struct { Lock lock; _Atomic uint32_t tid, leave; _Atomic long left; } held;
static void *holder(void *unlocks) {
  atomic_store(&held.tid, me());
  if (pi(&held.lock, FUTEX_LOCK_PI, NULL)) return "the holder did not get the lock";
  while (!atomic_load(&held.leave)) usleep(1000);
  while (!(atomic_load(&held.lock) & FUTEX_WAITERS)) usleep(1000);
  usleep(30000);
  atomic_store(&held.left, now_ms());
  return !unlocks || pi(&held.lock, FUTEX_UNLOCK_PI, NULL) == 0 ? NULL : "the holder could not unlock";
}
static const char *hold(pthread_t *t, void *unlocks) {
  atomic_store(&held.lock, 0), atomic_store(&held.leave, 0), atomic_store(&held.tid, 0);
  if (pthread_create(t, NULL, holder, unlocks)) return "pthread_create failed";
  for (int i = 0; i < 5000 && (!atomic_load(&held.tid) || atomic_load(&held.lock) != atomic_load(&held.tid)); i++) usleep(1000);
  return atomic_load(&held.lock) == atomic_load(&held.tid) ? NULL : "nobody took the lock";
}
// Tells it to leave the lock once somebody waits. The bit of those that gave up goes: nobody waits now.
static void let_go(void) {
  atomic_fetch_and(&held.lock, FUTEX_TID_MASK);
  atomic_store(&held.leave, 1);
}
#define LEAVE(...) do { atomic_store(&held.leave, 1); atomic_fetch_or(&held.lock, FUTEX_WAITERS); pthread_join(t, NULL); FAIL(__VA_ARGS__); } while (0)

static const char *times_out(int op, int clock, long ms, pthread_t t) {
  struct timespec until = in_ms(clock, ms);
  long start = now_ms(), r = pi(&held.lock, op, &until), took = now_ms() - start;
  if ((op & ~FUTEX_CLOCK_REALTIME) == FUTEX_LOCK_PI2 && r == -ENOSYS) return NULL;  // a kernel before 5.14
  if (r != -ETIMEDOUT) LEAVE("operation %d with a deadline in %ld ms: %ld", op, ms, r);
  if (took < ms - 10 || took > ms + 5000) LEAVE("operation %d with a deadline in %ld ms took %ld", op, ms, took);
  uint32_t word = atomic_load(&held.lock);
  if (word != (atomic_load(&held.tid) | FUTEX_WAITERS)) LEAVE("the word is %#x after operation %d gave up on thread %u", word, op, atomic_load(&held.tid));
  return NULL;
}
// Two threads: deadlines, the lock handed over, and an owner that ends with it.
const char *check_pi_futex_owner(void) {
  pthread_t t;
  void *bad;
  const char *no = hold(&t, "unlocks");
  if (no) return no;
  long r;
  if ((r = pi(&held.lock, FUTEX_TRYLOCK_PI, NULL)) != -EAGAIN) LEAVE("FUTEX_TRYLOCK_PI of a lock that is held: %ld", r);
  if ((r = pi(&held.lock, FUTEX_UNLOCK_PI, NULL)) != -EPERM) LEAVE("FUTEX_UNLOCK_PI of another thread's lock: %ld", r);
  // FUTEX_LOCK_PI's deadline is on CLOCK_REALTIME, FUTEX_LOCK_PI2's on CLOCK_MONOTONIC unless it says otherwise.
  if ((no = times_out(FUTEX_LOCK_PI, CLOCK_REALTIME, 80, t)) || (no = times_out(FUTEX_LOCK_PI, CLOCK_REALTIME, -1000, t)) ||
      (no = times_out(FUTEX_LOCK_PI, CLOCK_REALTIME, 700, t)) || (no = times_out(FUTEX_LOCK_PI2, CLOCK_MONOTONIC, 80, t)) ||
      (no = times_out(FUTEX_LOCK_PI2 | FUTEX_CLOCK_REALTIME, CLOCK_REALTIME, 80, t))) return no;
  let_go();
  struct timespec far = in_ms(CLOCK_REALTIME, 20000);
  r = pi(&held.lock, FUTEX_LOCK_PI, &far);
  long got = now_ms();
  pthread_join(t, &bad);
  if (bad) return bad;
  EXPECT(r, 0);
  if (got < atomic_load(&held.left)) FAIL("the lock was had %ld ms before its owner left it", atomic_load(&held.left) - got);
  WORD(&held.lock, me() | FUTEX_WAITERS);  // the kernel leaves the bit for as long as it knows of the lock
  EXPECT(pi(&held.lock, FUTEX_UNLOCK_PI, NULL), 0);
  WORD(&held.lock, 0);

  if ((no = hold(&t, NULL))) return no;
  let_go();
  far = in_ms(CLOCK_REALTIME, 20000);
  r = pi(&held.lock, FUTEX_LOCK_PI, &far);
  pthread_join(t, NULL);
  EXPECT(r, 0);
  WORD(&held.lock, me() | FUTEX_WAITERS | FUTEX_OWNER_DIED);
  EXPECT(pi(&held.lock, FUTEX_UNLOCK_PI, NULL), 0);
  WORD(&held.lock, 0);
  return "ok";
}

// Many threads and few locks, taken as libdispatch takes its own (_dispatch_unfair_lock_lock): the call only when the
// word is not free, and none to leave it unless somebody waits.
enum { THREADS = 12, LOCKS = 3, TURNS = 6000 };
static struct { Lock lock; long count; uint32_t in; char apart[112]; } shared[LOCKS];
static _Atomic long calls;
static _Atomic int stop, started;
#define STOP(...) do { if (!atomic_exchange(&stop, 1)) snprintf(err, sizeof err, __VA_ARGS__); return NULL; } while (0)
static void *contender(void *n) {
  uint32_t self = me();
  while (!atomic_load(&started)) sched_yield();  // all at once, or each is done before the next one is there
  unsigned seed = (unsigned)(uintptr_t)n * 2654435761u + 1;
  for (int i = 0; i < TURNS && !atomic_load(&stop); i++) {
    seed = seed * 1103515245 + 12345;
    int k = (int)(seed >> 16) % LOCKS;
    uint32_t want = 0;
    if (!atomic_compare_exchange_strong(&shared[k].lock, &want, self)) {
      atomic_fetch_add(&calls, 1);
      struct timespec soon = in_ms(CLOCK_REALTIME, seed >> 8 & 1);
      long r = i % 16 == 0 ? pi(&shared[k].lock, FUTEX_TRYLOCK_PI, NULL) : i % 16 == 1 ? pi(&shared[k].lock, FUTEX_LOCK_PI, &soon) : pi(&shared[k].lock, FUTEX_LOCK_PI, NULL);
      if ((i % 16 == 0 && r == -EAGAIN) || (i % 16 == 1 && r == -ETIMEDOUT)) continue;
      if (r) STOP("turn %d: a lock's call answered %ld", i, r);
    }
    uint32_t word = atomic_load(&shared[k].lock);
    if ((word & FUTEX_TID_MASK) != self || shared[k].in) STOP("turn %d: thread %u has the lock, and so has %u (word %#x)", i, self, shared[k].in, word);
    shared[k].in = self;
    shared[k].count++;
    if (i % 64 == 0) sched_yield();
    shared[k].in = 0;
    want = self;
    if (!atomic_compare_exchange_strong(&shared[k].lock, &want, 0)) {
      long r = pi(&shared[k].lock, FUTEX_UNLOCK_PI, NULL);
      if (r) STOP("turn %d: the unlock call answered %ld", i, r);
    }
    atomic_fetch_add_explicit((_Atomic long *)n, 1, memory_order_relaxed);
  }
  return NULL;
}
const char *check_pi_futex_contended(void) {
  static struct { _Atomic long turns; char apart[120]; } done[THREADS];
  pthread_t t[THREADS];
  memset(shared, 0, sizeof shared), memset(done, 0, sizeof done), atomic_store(&calls, 0), atomic_store(&stop, 0), atomic_store(&started, 0);
  int n = 0;
  while (n < THREADS && !pthread_create(&t[n], NULL, contender, &done[n])) n++;
  atomic_store(&started, 1);
  for (int i = 0; i < n; i++) pthread_join(t[i], NULL);
  if (n < THREADS) FAIL("pthread_create failed");
  if (atomic_load(&stop)) return err;
  long turns = 0, counted = 0;
  for (int i = 0; i < THREADS; i++) turns += atomic_load(&done[i].turns);
  for (int k = 0; k < LOCKS; k++) {
    counted += shared[k].count;
    if (atomic_load(&shared[k].lock) & FUTEX_TID_MASK) FAIL("lock %d is left with %#x", k, atomic_load(&shared[k].lock));
  }
  if (counted != turns) FAIL("%ld turns under the locks, %ld counted: two threads were in at once", turns, counted);
  if (atomic_load(&calls) < THREADS) FAIL("only %ld of %ld turns had to wait: this showed nothing", atomic_load(&calls), turns);
  return "ok";
}

// Shared PI futex (without FUTEX_PRIVATE_FLAG) across two distinct MAP_SHARED mappings of the same shared-memory
// object at different page offsets: unlocking through mapping A must wake a waiter sleeping on mapping B.
static long pi_shared(Lock *l, int op, const struct timespec *until) {
  errno = 0;
  long r = syscall(SYS_futex, l, op, 0, until, NULL, 0);
  return r == -1 ? -errno : r;
}
static struct { Lock *lockB; _Atomic int done; const char *err; } alias_pi;
static void *alias_waiter(void *arg) {
  (void)arg;
  uint32_t self = me();
  struct timespec far = in_ms(CLOCK_REALTIME, 5000);
  long r = pi_shared(alias_pi.lockB, FUTEX_LOCK_PI, &far);
  if (r != 0) {
    alias_pi.err = r == -ETIMEDOUT ? "waiter on alias mapping B timed out when owner unlocked mapping A" : "waiter FUTEX_LOCK_PI failed";
  } else if ((atomic_load(alias_pi.lockB) & FUTEX_TID_MASK) != self) {
    alias_pi.err = "waiter on alias mapping B got wrong owner tid";
  } else if (pi_shared(alias_pi.lockB, FUTEX_UNLOCK_PI, NULL) != 0) {
    alias_pi.err = "waiter FUTEX_UNLOCK_PI on mapping B failed";
  }
  atomic_store(&alias_pi.done, 1);
  return NULL;
}
const char *check_pi_futex_shared(void) {
  long page = sysconf(_SC_PAGESIZE);
  int fd = ASharedMemory_create("pi-alias", (size_t)(2 * page));
  if (fd < 0) FAIL("ASharedMemory_create: errno %d", errno);
  char *mapA = mmap(NULL, (size_t)(2 * page), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  char *mapB = mmap(NULL, (size_t)page, PROT_READ | PROT_WRITE, MAP_SHARED, fd, page);
  close(fd);
  if (mapA == MAP_FAILED || mapB == MAP_FAILED) {
    if (mapA != MAP_FAILED) munmap(mapA, (size_t)(2 * page));
    if (mapB != MAP_FAILED) munmap(mapB, (size_t)page);
    FAIL("mmap: errno %d", errno);
  }
  Lock *lockA = (Lock *)(mapA + page + 64);
  Lock *lockB = (Lock *)(mapB + 64);
  if (lockA == lockB) {
    munmap(mapA, (size_t)(2 * page)), munmap(mapB, (size_t)page);
    FAIL("aliased mappings returned identical address");
  }
  atomic_store(lockA, me());
  if (atomic_load(lockB) != me()) {
    munmap(mapA, (size_t)(2 * page)), munmap(mapB, (size_t)page);
    FAIL("aliased mappings do not share memory");
  }
  alias_pi.lockB = lockB;
  atomic_store(&alias_pi.done, 0);
  alias_pi.err = NULL;
  pthread_t t;
  if (pthread_create(&t, NULL, alias_waiter, NULL)) {
    munmap(mapA, (size_t)(2 * page)), munmap(mapB, (size_t)page);
    FAIL("pthread_create failed");
  }
  for (int i = 0; i < 5000 && !(atomic_load(lockA) & FUTEX_WAITERS) && !atomic_load(&alias_pi.done); i++) usleep(1000);
  long ur = pi_shared(lockA, FUTEX_UNLOCK_PI, NULL);
  pthread_join(t, NULL);
  uint32_t leftover = atomic_load(lockA);
  munmap(mapA, (size_t)(2 * page)), munmap(mapB, (size_t)page);
  if (ur != 0) FAIL("shared FUTEX_UNLOCK_PI on mapping A returned %ld", ur);
  if (alias_pi.err) return alias_pi.err;
  if (leftover != 0) FAIL("shared alias lock left at %#x", leftover);
  return "ok";
}
