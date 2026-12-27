// A native library whose checks exercise what apksim's ELF loader and bionic shims must get right for Android code,
// and which the smoke tests and real apps reach only by chance: the stack protector's guard read through the thread
// pointer (rewritten on arm64), thread-local variables (TLSDESC on arm64, __tls_get_addr on x86_64) on several
// threads with registers live across the access, barriers, mutexes and condition variables placed where bionic
// allows and glibc does not (int-aligned, 4 mod 8: boxed on arm64 Linux), thread attributes (boxed on arm64 Linux;
// pthread_getattr_np, as engines read their stack bounds) and setjmp/longjmp into bionic's jmp_buf. Each check
// returns "ok" or what went wrong. A device's bionic passes them all, so they test the device's behaviour, not
// apksim's. The test app's NativeLoaderTest calls them through LoaderFixture. Built by build.sh into the test app's
// jniLibs.
#define _GNU_SOURCE
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <android/looper.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <GLES2/gl2.h>
#include <poll.h>
#include <sched.h>
#include <semaphore.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/system_properties.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

// Query a context made current by Java (#811).
JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_glVersion(JNIEnv *env, jobject self) {
  const char *version = (const char *)glGetString(GL_VERSION);
  return version ? (*env)->NewStringUTF(env, version) : NULL;
}

static char err[256];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

// Workers that meet at a barrier wait at this gate first: start_threads opens it once every one of them exists, or
// closes it if one could not be created, so the others return instead of waiting for a party that never comes.
static pthread_mutex_t gate_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t gate_cond = PTHREAD_COND_INITIALIZER;
static int gate;  // 0 shut, 1 open, -1 closed for good

static void gate_set(int v) {
  pthread_mutex_lock(&gate_lock);
  gate = v;
  pthread_cond_broadcast(&gate_cond);
  pthread_mutex_unlock(&gate_lock);
}

static int gate_wait(void) {
  pthread_mutex_lock(&gate_lock);
  while (!gate) pthread_cond_wait(&gate_cond, &gate_lock);
  int g = gate;
  pthread_mutex_unlock(&gate_lock);
  return g;
}

// Starts n threads, the i-th given arg + i * stride. If one cannot be created, the gate closes, the ones started are
// joined (nothing is left running on the caller's stack), and it returns -1.
static int start_threads(pthread_t *t, int n, void *(*fn)(void *), void *arg, size_t stride) {
  gate_set(0);
  for (int i = 0; i < n; i++) {
    if (pthread_create(&t[i], NULL, fn, (char *)arg + i * stride)) {
      gate_set(-1);
      for (int j = 0; j < i; j++) pthread_join(t[j], NULL);
      return -1;
    }
  }
  gate_set(1);
  return 0;
}

// A relocated string table in the writable LOAD after RELRO, followed by a multi-page .bss (#848).
// Keep the actual indexed loads on a native thread, even under optimization.
static const char *volatile names[] = {"first", "middle", "last"};
static volatile unsigned char tail[49153];

static void *table_thread(void *unused) {
  for (size_t i = 0; i < sizeof tail; i += 4096) {
    if (tail[i]) return "nonzero .bss";
    tail[i] = 1;
    tail[i] = 0;
  }
  for (int i = 0; i < 3; i++) {
    if (strcmp(names[i], i == 0 ? "first" : i == 1 ? "middle" : "last")) return "wrong relocated string";
  }
  return "ok";
}

static const char *check_table(void) {
  pthread_t t;
  void *result;
  if (pthread_create(&t, NULL, table_thread, NULL) || pthread_join(t, &result)) FAIL("table thread failed");
  return result;
}

// ---------------------------------------------------------------- stack guard
// The guard the stack protector compares: [thread pointer + 0x28] on both architectures.
static uintptr_t guard_word(void) {
#if defined(__aarch64__)
  return ((volatile uintptr_t *)__builtin_thread_pointer())[5];
#else
  uintptr_t g;
  __asm__ volatile("mov %%fs:0x28, %0" : "=r"(g));
  return g;
#endif
}

// Built with -fstack-protector-all: every call checks the guard on the way out, and aborts if it changed.
__attribute__((noinline)) static unsigned protected_sum(unsigned n) {
  volatile unsigned char buf[64];
  for (unsigned i = 0; i < sizeof buf; i++) buf[i] = (unsigned char)(i * n);
  unsigned s = 0;
  for (unsigned i = 0; i < sizeof buf; i++) s += buf[i];
  return s;
}

static unsigned guard_rounds(void) {
  unsigned total = 0;
  for (unsigned i = 0; i < 20000; i++) total += protected_sum(i);
  return total;
}

typedef struct { unsigned total; int moved; } GuardRun;

static void *guard_thread(void *p) {
  GuardRun *r = p;
  uintptr_t g = guard_word();
  char scratch[128];
  for (int i = 0; i < 200; i++) {
    r->total = guard_rounds();
    snprintf(scratch, sizeof scratch, "%d %f", i, i * 0.5);  // the host libc's own thread state at work meanwhile
    if (guard_word() != g) r->moved = 1;
  }
  return NULL;
}

static const char *check_stack_guard(void) {
  if (!guard_word()) FAIL("the stack guard is zero");
  unsigned want = guard_rounds();
  enum { N = 4 };
  pthread_t t[N];
  GuardRun runs[N];
  memset(runs, 0, sizeof runs);
  if (start_threads(t, N, guard_thread, runs, sizeof runs[0])) FAIL("pthread_create failed");
  for (int i = 0; i < N; i++) pthread_join(t[i], NULL);
  for (int i = 0; i < N; i++) {
    if (runs[i].moved) FAIL("thread %d: the stack guard changed under it", i);
    if (runs[i].total != want) FAIL("thread %d: sum %u, want %u", i, runs[i].total, want);
  }
  return "ok";
}

// ---------------------------------------------------------------- thread-local variables
// Exported, so preemptible: general-dynamic access (a TLSDESC relocation against the symbol on arm64).
__attribute__((visibility("default"))) __thread long tls_shared = 42;
static __thread long tls_zero[16];                  // .tbss, local-dynamic
static __thread char tls_text[8] = "fixture";       // .tdata

__attribute__((always_inline)) static inline double step(double acc, long v) { return acc * 1.0000001 + (double)v * 1e-9; }

// acc, k and m stay live across the thread-local access: the access must preserve every register but x0 (TLSDESC on
// arm64 promises all of them, vector registers included, so the compiler keeps acc in one).
__attribute__((noinline)) static double tls_step(double acc, long k, long m) {
  tls_shared += 1;
  return step(acc, tls_zero[k & 15] + tls_shared) + (double)(k ^ m) * 1e-12;
}

__attribute__((noinline)) static double plain_steps(double acc, long id, long n) {
  long shared = id;
  for (long k = 0; k < n; k++) {
    shared += 1;
    acc = step(acc, id * 100 + (k & 15) + shared) + (double)(k ^ (k * 3)) * 1e-12;
  }
  return acc;
}

typedef struct { long id; pthread_barrier_t *barrier; double acc; uintptr_t addr; int bad, serial; } TlsRun;
static _Atomic int arrived;

static void *tls_thread(void *p) {
  TlsRun *r = p;
  if (gate_wait() < 0) return NULL;
  if (tls_shared != 42) r->bad = 1;
  if (strcmp(tls_text, "fixture")) r->bad = 2;
  for (int i = 0; i < 16; i++) if (tls_zero[i]) r->bad = 3;
  tls_shared = r->id;
  for (int i = 0; i < 16; i++) tls_zero[i] = r->id * 100 + i;
  r->addr = (uintptr_t)&tls_shared;
  arrived++;
  // Every thread has written its own values before any reads them back.
  r->serial = pthread_barrier_wait(r->barrier) == PTHREAD_BARRIER_SERIAL_THREAD;
  if (arrived != 4) r->bad = 6;
  double acc = 1.0 + (double)r->id;
  for (long k = 0; k < 100000; k++) acc = tls_step(acc, k, k * 3);
  r->acc = acc;
  if (tls_shared != r->id + 100000) r->bad = 4;
  for (int i = 0; i < 16; i++) if (tls_zero[i] != r->id * 100 + i) r->bad = 5;
  return NULL;
}

static const char *check_tls(void) {
  enum { N = 4 };
  pthread_barrier_t barrier;
  if (pthread_barrier_init(&barrier, NULL, N)) FAIL("pthread_barrier_init failed");
  arrived = 0;
  pthread_t t[N];
  TlsRun runs[N];
  memset(runs, 0, sizeof runs);
  for (int i = 0; i < N; i++) {
    runs[i].id = 1000 * (i + 1);
    runs[i].barrier = &barrier;
  }
  if (start_threads(t, N, tls_thread, runs, sizeof runs[0])) {
    pthread_barrier_destroy(&barrier);
    FAIL("pthread_create failed");
  }
  for (int i = 0; i < N; i++) pthread_join(t[i], NULL);
  pthread_barrier_destroy(&barrier);
  static const char *what[] = {"", "tls_shared did not start at 42", "tls_text did not start as \"fixture\"",
                               "tls_zero did not start zeroed", "tls_shared lost updates or saw another thread's",
                               "tls_zero saw another thread's values", "pthread_barrier_wait let a thread through early"};
  int serial = 0;
  for (int i = 0; i < N; i++) {
    if (runs[i].bad) FAIL("thread %d: %s", i, what[runs[i].bad]);
    serial += runs[i].serial;
    double want = plain_steps(1.0 + (double)runs[i].id, runs[i].id, 100000);
    if (runs[i].acc != want) FAIL("thread %d: a register live across the access changed (%.17g, want %.17g)", i, runs[i].acc, want);
    for (int j = 0; j < i; j++)
      if (runs[i].addr == runs[j].addr) FAIL("threads %d and %d share tls_shared's address", j, i);
  }
  if (serial != 1) FAIL("%d threads got PTHREAD_BARRIER_SERIAL_THREAD, want 1", serial);
  if (tls_shared != 42) FAIL("this thread's tls_shared is %ld, not 42", tls_shared);
  return "ok";
}

// ---------------------------------------------------------------- mutexes and condition variables, 4 mod 8
// Bionic's pthread_mutex_t and pthread_cond_t need only int alignment; glibc's use 64-bit atomics. Zero bytes are
// bionic's static initialisers, so the statically initialised ones need no init call.
static _Alignas(8) unsigned char static_sync[4 + sizeof(pthread_mutex_t) + sizeof(pthread_cond_t) + 8];
#define STATIC_MUTEX ((pthread_mutex_t *)(static_sync + 4))
#define STATIC_COND ((pthread_cond_t *)(static_sync + 4 + sizeof(pthread_mutex_t)))

static long counter;

static void *count_thread(void *p) {
  pthread_mutex_t *m = p;
  for (int i = 0; i < 50000; i++) {
    pthread_mutex_lock(m);
    counter++;
    pthread_mutex_unlock(m);
  }
  return NULL;
}

static void *trylock_thread(void *p) {
  int r = pthread_mutex_trylock(p);
  if (r == 0) pthread_mutex_unlock(p);
  return (void *)(intptr_t)r;
}

static const char *check_mutex(void) {
  if ((uintptr_t)STATIC_MUTEX % 8 != 4) FAIL("the fixture's mutex is not at 4 mod 8");
  enum { N = 4 };
  pthread_t t[N];
  counter = 0;
  if (start_threads(t, N, count_thread, STATIC_MUTEX, 0)) FAIL("pthread_create failed");
  for (int i = 0; i < N; i++) pthread_join(t[i], NULL);
  if (counter != N * 50000L) FAIL("statically initialised mutex: counter %ld, want %ld", counter, N * 50000L);

  // A recursive mutex from an attribute, also at 4 mod 8.
  _Alignas(8) unsigned char buf[4 + sizeof(pthread_mutex_t)];
  pthread_mutex_t *m = (pthread_mutex_t *)(buf + 4);
  pthread_mutexattr_t a;
  pthread_mutexattr_init(&a);
  pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
  if (pthread_mutex_init(m, &a)) FAIL("pthread_mutex_init failed");
  pthread_mutexattr_destroy(&a);
  if (pthread_mutex_lock(m) || pthread_mutex_lock(m)) FAIL("a recursive mutex could not be locked twice");
  void *r;
  pthread_t other;
  if (pthread_create(&other, NULL, trylock_thread, m)) FAIL("pthread_create failed");
  pthread_join(other, &r);
  if ((intptr_t)r != EBUSY) FAIL("another thread's trylock of a held mutex returned %d, not EBUSY", (int)(intptr_t)r);
  pthread_mutex_unlock(m);
  pthread_mutex_unlock(m);
  if (pthread_create(&other, NULL, trylock_thread, m)) FAIL("pthread_create failed");
  pthread_join(other, &r);
  if (r) FAIL("trylock of a released mutex returned %d", (int)(intptr_t)r);
  counter = 0;
  if (start_threads(t, N, count_thread, m, 0)) FAIL("pthread_create failed");
  for (int i = 0; i < N; i++) pthread_join(t[i], NULL);
  if (counter != N * 50000L) FAIL("recursive mutex: counter %ld, want %ld", counter, N * 50000L);
  pthread_mutex_destroy(m);
  return "ok";
}

static int turn;

static void *pong_thread(void *p) {
  (void)p;
  for (int i = 0; i < 2000; i++) {
    pthread_mutex_lock(STATIC_MUTEX);
    while (turn != 1) pthread_cond_wait(STATIC_COND, STATIC_MUTEX);
    turn = 0;
    pthread_cond_broadcast(STATIC_COND);
    pthread_mutex_unlock(STATIC_MUTEX);
  }
  return NULL;
}

static double since(const struct timespec *t0) {
  struct timespec t1;
  clock_gettime(CLOCK_MONOTONIC, &t1);
  return (double)(t1.tv_sec - t0->tv_sec) + (double)(t1.tv_nsec - t0->tv_nsec) / 1e9;
}

static void add_ms(struct timespec *t, long ms) {
  t->tv_nsec += ms * 1000000L;
  t->tv_sec += t->tv_nsec / 1000000000L;
  t->tv_nsec %= 1000000000L;
}

// The monotonic static initialiser, 8-aligned and at 4 mod 8: timed waits measure their deadline on the monotonic
// clock without any init call.
static _Alignas(8) pthread_cond_t mono_aligned = PTHREAD_COND_INITIALIZER_MONOTONIC_NP;
static struct { int pad; pthread_cond_t c; } __attribute__((aligned(8))) mono_odd = {0, PTHREAD_COND_INITIALIZER_MONOTONIC_NP};

// Destroyed and initialised again for the realtime clock: the monotonic initialiser must not linger (at 4 mod 8 its
// flag is outside the slot a shim keeps its pointer in). A realtime deadline read as a monotonic one waits for decades.
static struct { int pad; pthread_cond_t c; } __attribute__((aligned(8))) mono_reinit = {0, PTHREAD_COND_INITIALIZER_MONOTONIC_NP};

static const char *monotonic_wait(pthread_cond_t *c, const char *which) {
  struct timespec t0, deadline;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  deadline = t0;
  add_ms(&deadline, 100);
  pthread_mutex_lock(STATIC_MUTEX);
  int r = pthread_cond_timedwait(c, STATIC_MUTEX, &deadline);
  pthread_mutex_unlock(STATIC_MUTEX);
  double waited = since(&t0);
  if (r != ETIMEDOUT) FAIL("%s monotonic static initialiser: timed wait returned %d, not ETIMEDOUT", which, r);
  if (waited < 0.08 || waited > 5) FAIL("%s monotonic static initialiser: timed wait took %.3f s for 0.1 s", which, waited);
  pthread_cond_signal(c);  // and the other calls take it too
  pthread_cond_broadcast(c);
  return NULL;
}

static const char *check_cond(void) {
  if ((uintptr_t)STATIC_COND % 8 != 4) FAIL("the fixture's condition variable is not at 4 mod 8");
  // Ping-pong: 2,000 hand-overs each way on a statically initialised condition variable.
  turn = 0;
  pthread_t t;
  if (pthread_create(&t, NULL, pong_thread, NULL)) FAIL("pthread_create failed");
  for (int i = 0; i < 2000; i++) {
    pthread_mutex_lock(STATIC_MUTEX);
    while (turn != 0) pthread_cond_wait(STATIC_COND, STATIC_MUTEX);
    turn = 1;
    pthread_cond_broadcast(STATIC_COND);
    pthread_mutex_unlock(STATIC_MUTEX);
  }
  pthread_join(t, NULL);

  // Timed waits: a wall-clock deadline, then one on the monotonic clock set with pthread_condattr_setclock.
  struct timespec t0, deadline;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  clock_gettime(CLOCK_REALTIME, &deadline);
  add_ms(&deadline, 100);
  pthread_mutex_lock(STATIC_MUTEX);
  int r = pthread_cond_timedwait(STATIC_COND, STATIC_MUTEX, &deadline);
  pthread_mutex_unlock(STATIC_MUTEX);
  double waited = since(&t0);
  if (r != ETIMEDOUT) FAIL("wall-clock timed wait returned %d, not ETIMEDOUT", r);
  if (waited < 0.08 || waited > 5) FAIL("wall-clock timed wait took %.3f s for 0.1 s", waited);

  _Alignas(8) unsigned char buf[4 + sizeof(pthread_cond_t)];
  pthread_cond_t *c = (pthread_cond_t *)(buf + 4);
  pthread_condattr_t ca;
  pthread_condattr_init(&ca);
  pthread_condattr_setclock(&ca, CLOCK_MONOTONIC);
  if (pthread_cond_init(c, &ca)) FAIL("pthread_cond_init failed");
  pthread_condattr_destroy(&ca);
  clock_gettime(CLOCK_MONOTONIC, &t0);
  deadline = t0;
  add_ms(&deadline, 100);
  pthread_mutex_lock(STATIC_MUTEX);
  r = pthread_cond_timedwait(c, STATIC_MUTEX, &deadline);
  pthread_mutex_unlock(STATIC_MUTEX);
  waited = since(&t0);
  pthread_cond_destroy(c);
  if (r != ETIMEDOUT) FAIL("monotonic timed wait returned %d, not ETIMEDOUT", r);
  if (waited < 0.08 || waited > 5) FAIL("monotonic timed wait took %.3f s for 0.1 s", waited);

  if ((uintptr_t)&mono_odd.c % 8 != 4) FAIL("the fixture's odd monotonic condition variable is not at 4 mod 8");
  const char *bad = monotonic_wait(&mono_aligned, "an 8-aligned");
  if (!bad) bad = monotonic_wait(&mono_odd.c, "a 4 mod 8");
  if (bad) return bad;

  pthread_cond_t *again = &mono_reinit.c;
  pthread_mutex_lock(STATIC_MUTEX);
  pthread_cond_broadcast(again);  // used once as the monotonic initialiser left it
  pthread_mutex_unlock(STATIC_MUTEX);
  pthread_cond_destroy(again);
  if (pthread_cond_init(again, NULL)) FAIL("pthread_cond_init of a destroyed condition variable failed");
  clock_gettime(CLOCK_MONOTONIC, &t0);
  clock_gettime(CLOCK_REALTIME, &deadline);
  add_ms(&deadline, 100);
  pthread_mutex_lock(STATIC_MUTEX);
  r = pthread_cond_timedwait(again, STATIC_MUTEX, &deadline);
  pthread_mutex_unlock(STATIC_MUTEX);
  waited = since(&t0);
  pthread_cond_destroy(again);
  if (r != ETIMEDOUT) FAIL("re-initialised condition variable: timed wait returned %d, not ETIMEDOUT", r);
  if (waited < 0.08 || waited > 5) FAIL("re-initialised condition variable: timed wait took %.3f s for 0.1 s", waited);
  return "ok";
}

// ---------------------------------------------------------------- thread attributes
typedef struct { size_t stack_size; int inside; int detached; uintptr_t local; } AttrSeen;

static void *attr_thread(void *p) {
  AttrSeen *s = p;
  pthread_attr_t a;
  if (pthread_getattr_np(pthread_self(), &a)) return (void *)1;
  void *base;
  size_t size;
  pthread_attr_getstack(&a, &base, &size);
  pthread_attr_getstacksize(&a, &s->stack_size);
  pthread_attr_getdetachstate(&a, &s->detached);
  pthread_attr_destroy(&a);
  char here;
  s->local = (uintptr_t)&here;
  s->inside = (uintptr_t)&here >= (uintptr_t)base && (uintptr_t)&here < (uintptr_t)base + size;
  return NULL;
}

// A detached thread reports itself detached; it hands its answer over under the gate's lock, since it cannot be joined.
static int detached_seen = -1;

static void *detached_thread(void *p) {
  (void)p;
  if (gate_wait() < 0) return NULL;
  pthread_attr_t a;
  int state = -2;
  if (!pthread_getattr_np(pthread_self(), &a)) {
    pthread_attr_getdetachstate(&a, &state);
    pthread_attr_destroy(&a);
  }
  pthread_mutex_lock(&gate_lock);
  detached_seen = state;
  pthread_cond_broadcast(&gate_cond);
  pthread_mutex_unlock(&gate_lock);
  return NULL;
}

// Many detached threads parked at once (a registry of them must not fill up): each reads its detach state, then they
// are all let go. Returns PTHREAD_CREATE_DETACHED, the first other state seen (JOINABLE is 0, so a flag says whether
// one was seen; -2 is a failed pthread_getattr_np), or MANY_NOT_STARTED if a thread could not be created.
enum { MANY = 600, MANY_NOT_STARTED = -100 };
static int many_arrived, many_wrong, many_state, many_go;

static void *many_thread(void *p) {
  (void)p;
  pthread_attr_t a;
  int state = -2;
  if (!pthread_getattr_np(pthread_self(), &a)) {
    pthread_attr_getdetachstate(&a, &state);
    pthread_attr_destroy(&a);
  }
  pthread_mutex_lock(&gate_lock);
  if (state != PTHREAD_CREATE_DETACHED && !many_wrong) {
    many_wrong = 1;
    many_state = state;
  }
  many_arrived++;
  pthread_cond_broadcast(&gate_cond);
  while (!many_go) pthread_cond_wait(&gate_cond, &gate_lock);
  many_arrived--;
  pthread_cond_broadcast(&gate_cond);
  pthread_mutex_unlock(&gate_lock);
  return NULL;
}

static int many_detached(void) {
  pthread_attr_t a;
  pthread_attr_init(&a);
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  pthread_attr_setstacksize(&a, 64 * 1024);
  pthread_mutex_lock(&gate_lock);
  many_arrived = many_wrong = many_state = many_go = 0;
  pthread_mutex_unlock(&gate_lock);
  int started = 0;
  for (; started < MANY; started++) {
    pthread_t t;
    if (pthread_create(&t, &a, many_thread, NULL)) break;
  }
  pthread_attr_destroy(&a);
  pthread_mutex_lock(&gate_lock);
  while (many_arrived < started) pthread_cond_wait(&gate_cond, &gate_lock);
  int wrong = many_wrong, state = many_state;
  many_go = 1;
  pthread_cond_broadcast(&gate_cond);
  while (many_arrived > 0) pthread_cond_wait(&gate_cond, &gate_lock);  // all past the gate's lock before it is reused
  pthread_mutex_unlock(&gate_lock);
  if (started < MANY) return MANY_NOT_STARTED;
  return wrong ? state : PTHREAD_CREATE_DETACHED;
}

static int detached_state_seen(void) {
  pthread_mutex_lock(&gate_lock);
  while (detached_seen == -1) pthread_cond_wait(&gate_cond, &gate_lock);
  int state = detached_seen;
  pthread_mutex_unlock(&gate_lock);
  return state;
}

static const char *check_detached_attr(void) {
  pthread_attr_t a;
  pthread_attr_init(&a);
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  pthread_mutex_lock(&gate_lock);
  detached_seen = -1;
  gate = 1;
  pthread_mutex_unlock(&gate_lock);
  pthread_t t;
  int r = pthread_create(&t, &a, detached_thread, NULL);
  pthread_attr_destroy(&a);
  if (r) FAIL("pthread_create of a detached thread failed");
  int state = detached_state_seen();
  if (state == -2) FAIL("pthread_getattr_np failed in a detached thread");
  if (state != PTHREAD_CREATE_DETACHED) FAIL("a detached thread's pthread_getattr_np reports detach state %d", state);

  // 600 detached threads alive at once, each checking its own state.
  state = many_detached();
  if (state == MANY_NOT_STARTED) FAIL("pthread_create of one of %d detached threads failed", MANY);
  if (state == -2) FAIL("pthread_getattr_np failed in one of %d detached threads", MANY);
  if (state != PTHREAD_CREATE_DETACHED) FAIL("one of %d detached threads reports detach state %d", MANY, state);

  // Created joinable and detached at once, before it has run any code of its own.
  for (int i = 0; i < 50; i++) {
    pthread_mutex_lock(&gate_lock);
    detached_seen = -1;
    gate = 0;
    pthread_mutex_unlock(&gate_lock);
    if (pthread_create(&t, NULL, detached_thread, NULL)) FAIL("pthread_create failed");
    if (pthread_detach(t)) FAIL("pthread_detach failed");
    gate_set(1);
    state = detached_state_seen();
    if (state != PTHREAD_CREATE_DETACHED)
      FAIL("a thread detached right after pthread_create reports detach state %d (try %d)", state, i);
  }
  return "ok";
}

static const char *check_thread_attr(void) {
  pthread_attr_t a;
  pthread_attr_init(&a);
  if (pthread_attr_setstacksize(&a, 512 * 1024)) FAIL("pthread_attr_setstacksize failed");
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_JOINABLE);
  size_t got;
  int state;
  pthread_attr_getstacksize(&a, &got);
  pthread_attr_getdetachstate(&a, &state);
  if (got != 512 * 1024) FAIL("the attribute's stack size reads back as %zu", got);
  if (state != PTHREAD_CREATE_JOINABLE) FAIL("the attribute's detach state reads back as %d", state);
  AttrSeen seen = {0};
  pthread_t t;
  if (pthread_create(&t, &a, attr_thread, &seen)) FAIL("pthread_create with an attribute failed");
  pthread_attr_destroy(&a);
  void *r;
  if (pthread_join(t, &r)) FAIL("pthread_join failed");
  if (r) FAIL("pthread_getattr_np failed in the thread");
  if (seen.stack_size < 512 * 1024) FAIL("the thread's stack is %zu bytes, asked for 512 KB", seen.stack_size);
  if (!seen.inside) FAIL("a local's address is outside the stack pthread_getattr_np reports");
  if (seen.detached != PTHREAD_CREATE_JOINABLE) FAIL("the thread reports detach state %d", seen.detached);

  // A stack the app allocates itself: the thread must run on it, not on one the host picks.
  enum { STACK = 256 * 1024 };
  void *stack;
  if (posix_memalign(&stack, 16384, STACK)) FAIL("posix_memalign failed");
  pthread_attr_init(&a);
  if (pthread_attr_setstack(&a, stack, STACK)) FAIL("pthread_attr_setstack refused a 16 KB-aligned 256 KB stack");
  void *base;
  pthread_attr_getstack(&a, &base, &got);
  if (base != stack || got != STACK) FAIL("the attribute's stack reads back as %p+%zu, set %p+%d", base, got, stack, STACK);
  memset(&seen, 0, sizeof seen);
  if (pthread_create(&t, &a, attr_thread, &seen)) FAIL("pthread_create with the app's own stack failed");
  pthread_attr_destroy(&a);
  pthread_join(t, &r);
  if (r) FAIL("pthread_getattr_np failed in a thread on the app's stack");
  if (seen.local < (uintptr_t)stack || seen.local >= (uintptr_t)stack + STACK)
    FAIL("a thread given the app's own stack did not run on it");
  if (!seen.inside) FAIL("pthread_getattr_np reports another stack than the app's");
  free(stack);
  return check_detached_attr();
}

// ---------------------------------------------------------------- barriers: reuse and teardown
enum { ROUNDS = 1000, PARTIES = 4 };
static pthread_barrier_t reused;
static _Atomic int round_arrivals[ROUNDS], serials;
static _Atomic int early;

static void *round_thread(void *p) {
  (void)p;
  if (gate_wait() < 0) return NULL;
  for (int i = 0; i < ROUNDS; i++) {
    round_arrivals[i]++;
    if (pthread_barrier_wait(&reused) == PTHREAD_BARRIER_SERIAL_THREAD) serials++;
    if (round_arrivals[i] != PARTIES) early = 1;  // released before every party of this round arrived
  }
  return NULL;
}

static void *wait_once(void *b) {
  pthread_barrier_wait(b);
  return NULL;
}

static const char *check_barrier(void) {
  // One barrier for 1,000 rounds: each releases only once all four have arrived, and names one serial thread.
  memset(round_arrivals, 0, sizeof round_arrivals);
  serials = 0;
  early = 0;
  if (pthread_barrier_init(&reused, NULL, PARTIES)) FAIL("pthread_barrier_init failed");
  pthread_t t[PARTIES];
  if (start_threads(t, PARTIES, round_thread, NULL, 0)) {
    pthread_barrier_destroy(&reused);
    FAIL("pthread_create failed");
  }
  for (int i = 0; i < PARTIES; i++) pthread_join(t[i], NULL);
  if (pthread_barrier_destroy(&reused)) FAIL("pthread_barrier_destroy failed after the rounds");
  if (early) FAIL("a reused barrier let a thread through before its round was complete");
  if (serials != ROUNDS) FAIL("%d serial threads in %d rounds", serials, ROUNDS);

  // Destroyed as soon as this thread's wait returns, while the other may still be on its way out (bionic waits for
  // it); then the memory is reused. 500 times.
  for (int i = 0; i < 500; i++) {
    _Alignas(8) unsigned char buf[sizeof(pthread_barrier_t)];
    pthread_barrier_t *b = (pthread_barrier_t *)buf;
    if (pthread_barrier_init(b, NULL, 2)) FAIL("pthread_barrier_init failed (round %d)", i);
    pthread_t other;
    if (pthread_create(&other, NULL, wait_once, b)) {
      pthread_barrier_destroy(b);
      FAIL("pthread_create failed (round %d)", i);
    }
    pthread_barrier_wait(b);
    if (pthread_barrier_destroy(b)) FAIL("pthread_barrier_destroy failed right after a round (round %d)", i);
    memset(buf, 0xa5, sizeof buf);
    pthread_join(other, NULL);
  }
  return "ok";
}

// ---------------------------------------------------------------- unnamed semaphores, 4 mod 8
// Issue 848: macOS's sem_init fails (ENOSYS), and a library that takes it as infallible saw sem_wait return at once.
// Here a thread hands another a pointer to a request on its stack and blocks in sem_wait until the other has filled
// it in and posted, 200 times; the reply must be there when the wait returns. Each request has a semaphore of its own
// on the caller's stack, destroyed as soon as the wait returns while the poster may still be leaving sem_post (as the
// app in the issue did). Bionic's sem_t is 16 bytes and needs only int alignment, so the semaphores sit at 4 mod 8
// (glibc's sem_t starts with a 64-bit atomic). The caller's waits have a deadline, so a regression fails the test
// rather than hanging the suite.
typedef struct { sem_t *done; int id, reply; } SemRequest;
static SemRequest *_Atomic sem_pending;
static sem_t *sem_ready;

static void *sem_server(void *p) {
  (void)p;
  for (int i = 0; i < 200; i++) {
    sem_wait(sem_ready);
    SemRequest *r = atomic_exchange(&sem_pending, NULL);
    if (!r) return "the server was woken without a request";
    if (i % 50 == 0) usleep(20000);  // the caller must still be waiting, its request still on its stack
    r->reply = r->id * 3 + 1;
    sem_post(r->done);
  }
  return NULL;
}

static void *sem_count_thread(void *p) {
  sem_t *s = p;
  for (int i = 0; i < 20000; i++) {
    sem_wait(s);
    counter++;
    sem_post(s);
  }
  return NULL;
}

static const char *check_sem(void) {
  _Alignas(8) unsigned char buf[4 + 3 * sizeof(sem_t)];
  sem_t *ready = (sem_t *)(buf + 4), *done = ready + 1, *lock = ready + 2;
  if ((uintptr_t)ready % 8 != 4) FAIL("the fixture's semaphore is not at 4 mod 8");
  if (sem_init(ready, 0, 0)) FAIL("sem_init failed: errno %d", errno);
  if (sem_init(done, 0, 0)) FAIL("sem_init failed: errno %d", errno);
  int v = -1;
  if (sem_getvalue(ready, &v) || v != 0) FAIL("sem_getvalue of a new semaphore: %d, want 0", v);
  errno = 0;
  if (sem_trywait(ready) != -1 || errno != EAGAIN) FAIL("sem_trywait on 0 did not fail with EAGAIN (errno %d)", errno);
  errno = 0;
  if (sem_init(lock, 0, 0x40000000u) != -1 || errno != EINVAL) FAIL("sem_init past SEM_VALUE_MAX did not fail with EINVAL");

  sem_ready = ready;
  pthread_t t;
  if (pthread_create(&t, NULL, sem_server, NULL)) FAIL("pthread_create failed");
  const char *bad = NULL;
  // Outside the loop: after a failed wait the server may still hold the request until it is joined below.
  _Alignas(8) unsigned char own[4 + sizeof(sem_t)];
  sem_t *mine = (sem_t *)(own + 4);
  SemRequest req;
  for (int i = 0; i < 200 && !bad; i++) {
    if (sem_init(mine, 0, 0)) { bad = "sem_init of a request's semaphore failed"; break; }
    req = (SemRequest){mine, i, -1};
    atomic_store(&sem_pending, &req);
    sem_post(ready);
    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    add_ms(&deadline, 10000);
    if (sem_timedwait(mine, &deadline)) bad = errno == ETIMEDOUT ? "the reply never came" : "sem_wait failed";
    else if (req.reply != i * 3 + 1) bad = "sem_wait returned before the other thread posted";
    if (!bad && sem_destroy(mine)) bad = "sem_destroy right after the wait failed";
  }
  if (bad) {
    // Let a server still waiting for requests leave: with none pending it returns at its next wake.
    atomic_store(&sem_pending, NULL);
    sem_post(ready);
  }
  void *served;
  pthread_join(t, &served);
  if (bad) FAIL("%s", bad);
  if (served) FAIL("%s", (const char *)served);

  // A count: three posts, three takes without blocking, then none.
  for (int i = 0; i < 3; i++) sem_post(done);
  if (sem_getvalue(done, &v) || v != 3) FAIL("sem_getvalue after three posts: %d", v);
  for (int i = 0; i < 3; i++)
    if (sem_trywait(done)) FAIL("sem_trywait %d of 3 failed", i + 1);
  if (sem_trywait(done) != -1) FAIL("sem_trywait took a fourth count");

  // A wall-clock deadline, and one on the monotonic clock.
  struct timespec t0, deadline;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  clock_gettime(CLOCK_REALTIME, &deadline);
  add_ms(&deadline, 100);
  errno = 0;
  int r = sem_timedwait(done, &deadline);
  double waited = since(&t0);
  if (r != -1 || errno != ETIMEDOUT) FAIL("sem_timedwait returned %d, errno %d, not ETIMEDOUT", r, errno);
  if (waited < 0.08 || waited > 5) FAIL("sem_timedwait took %.3f s for 0.1 s", waited);
  sem_post(done);
  if (sem_timedwait(done, &deadline)) FAIL("sem_timedwait past its deadline did not take an available count");
  struct timespec invalid = {0, 1000000000L};
  sem_post(done);
  if (sem_timedwait(done, &invalid)) FAIL("sem_timedwait with an invalid deadline did not take an available count");
  errno = 0;
  if (sem_timedwait(done, &invalid) != -1 || errno != EINVAL) FAIL("sem_timedwait with an invalid deadline blocked or did not fail with EINVAL");
  // SEM_VALUE_MAX is bionic's 0x3fffffff: one more post is EOVERFLOW (glibc would allow up to INT_MAX).
  sem_t *full = lock;
  if (sem_init(full, 0, 0x3fffffff)) FAIL("sem_init at SEM_VALUE_MAX failed: errno %d", errno);
  errno = 0;
  if (sem_post(full) != -1 || errno != EOVERFLOW) FAIL("sem_post past SEM_VALUE_MAX did not fail with EOVERFLOW");
  sem_destroy(full);
  clock_gettime(CLOCK_MONOTONIC, &t0);
  deadline = t0;
  add_ms(&deadline, 100);
  errno = 0;
  r = sem_timedwait_monotonic_np(done, &deadline);  // sem_clockwait is API 30, the fixture 29
  waited = since(&t0);
  if (r != -1 || errno != ETIMEDOUT) FAIL("sem_timedwait_monotonic_np returned %d, errno %d, not ETIMEDOUT", r, errno);
  if (waited < 0.08 || waited > 5) FAIL("sem_timedwait_monotonic_np took %.3f s for 0.1 s", waited);

  // As a mutex for four threads.
  if (sem_init(lock, 0, 1)) FAIL("sem_init failed: errno %d", errno);
  enum { N = 4 };
  pthread_t ts[N];
  counter = 0;
  if (start_threads(ts, N, sem_count_thread, lock, 0)) FAIL("pthread_create failed");
  for (int i = 0; i < N; i++) pthread_join(ts[i], NULL);
  if (counter != N * 20000L) FAIL("a semaphore as a mutex: counter %ld, want %ld", counter, N * 20000L);
  if (sem_destroy(ready) || sem_destroy(done) || sem_destroy(lock)) FAIL("sem_destroy failed");
  return "ok";
}

// ---------------------------------------------------------------- process-shared attributes
// libmdbx (Isar's database) and LMDB mark the mutexes of a database's lock file PTHREAD_PROCESS_SHARED and open
// nothing when that fails: on a Mac pthread_mutexattr_setpshared had no shim and answered ENOSYS. A mutex attribute's
// type, protocol and process-shared flag are set and read back in every combination and order (the Mac's shim keeps
// the three in one long), with the values bionic refuses; then a mutex, a condition variable and a rwlock made from
// shared attributes work as any other. The mutex is made over bytes that are not zeros, as in a lock file an earlier
// process left behind. Every answer here is bionic's, and glibc's.
static const char *check_pshared(void) {
  static const int types[] = {PTHREAD_MUTEX_NORMAL, PTHREAD_MUTEX_RECURSIVE, PTHREAD_MUTEX_ERRORCHECK};
  pthread_mutexattr_t a;
  int type = -1, protocol = -1, shared = -1;
  if (pthread_mutexattr_init(&a)) FAIL("pthread_mutexattr_init failed");
  if (pthread_mutexattr_getpshared(&a, &shared) || shared != PTHREAD_PROCESS_PRIVATE) FAIL("a new mutex attribute's pshared is %d", shared);
  for (int order = 0; order < 6; order++) {
    for (int n = 0; n < 12; n++) {
      int t = types[n % 3], p = n / 3 % 2 ? PTHREAD_PRIO_INHERIT : PTHREAD_PRIO_NONE;
      int s = n / 6 ? PTHREAD_PROCESS_SHARED : PTHREAD_PROCESS_PRIVATE;
      for (int step = 0; step < 3; step++) {
        int which = (order + (order < 3 ? step : 3 - step)) % 3;  // the six orders of the three setters
        int r = which == 0 ? pthread_mutexattr_settype(&a, t) : which == 1 ? pthread_mutexattr_setprotocol(&a, p) : pthread_mutexattr_setpshared(&a, s);
        if (r) FAIL("mutex attribute setter %d returned %d (type %d, protocol %d, pshared %d)", which, r, t, p, s);
      }
      if (pthread_mutexattr_gettype(&a, &type) || pthread_mutexattr_getprotocol(&a, &protocol) || pthread_mutexattr_getpshared(&a, &shared)) {
        FAIL("a mutex attribute getter failed");
      }
      if (type != t || protocol != p || shared != s) {
        FAIL("mutex attribute: type %d, protocol %d, pshared %d after setting %d, %d, %d (order %d)", type, protocol, shared, t, p, s, order);
      }
    }
  }
  // The last of them: an error-checking, priority-inheriting, shared one. What is refused changes nothing.
  int r = pthread_mutexattr_setpshared(&a, 2);
  if (r != EINVAL) FAIL("pthread_mutexattr_setpshared(2) returned %d, not EINVAL", r);
  if ((r = pthread_mutexattr_setpshared(&a, -1)) != EINVAL) FAIL("pthread_mutexattr_setpshared(-1) returned %d, not EINVAL", r);
  if ((r = pthread_mutexattr_settype(&a, 4)) != EINVAL) FAIL("pthread_mutexattr_settype(4) returned %d, not EINVAL", r);
  if ((r = pthread_mutexattr_settype(&a, -1)) != EINVAL) FAIL("pthread_mutexattr_settype(-1) returned %d, not EINVAL", r);
  if ((r = pthread_mutexattr_setprotocol(&a, 3)) != EINVAL) FAIL("pthread_mutexattr_setprotocol(3) returned %d, not EINVAL", r);
  if ((r = pthread_mutexattr_setprotocol(&a, -1)) != EINVAL) FAIL("pthread_mutexattr_setprotocol(-1) returned %d, not EINVAL", r);
  pthread_mutexattr_gettype(&a, &type);
  pthread_mutexattr_getprotocol(&a, &protocol);
  pthread_mutexattr_getpshared(&a, &shared);
  if (type != PTHREAD_MUTEX_ERRORCHECK || protocol != PTHREAD_PRIO_INHERIT || shared != PTHREAD_PROCESS_SHARED) {
    FAIL("refused values changed a mutex attribute: type %d, protocol %d, pshared %d", type, protocol, shared);
  }

  // As libmdbx makes its two: shared and error-checking, here at 4 mod 8 and over what something else left there.
  if (pthread_mutexattr_setprotocol(&a, PTHREAD_PRIO_NONE)) FAIL("pthread_mutexattr_setprotocol failed");
  _Alignas(8) unsigned char buf[4 + sizeof(pthread_mutex_t)];
  pthread_mutex_t *m = (pthread_mutex_t *)(buf + 4);
  memset(buf, 0xa5, sizeof buf);
  if ((r = pthread_mutex_init(m, &a))) FAIL("pthread_mutex_init of a shared mutex returned %d", r);
  if ((r = pthread_mutex_lock(m))) FAIL("locking a shared mutex returned %d", r);
  if ((r = pthread_mutex_lock(m)) != EDEADLK) FAIL("locking a shared error-checking mutex again returned %d, not EDEADLK", r);
  void *busy;
  pthread_t other;
  if (pthread_create(&other, NULL, trylock_thread, m)) FAIL("pthread_create failed");
  pthread_join(other, &busy);
  if ((intptr_t)busy != EBUSY) FAIL("another thread's trylock of a held shared mutex returned %d, not EBUSY", (int)(intptr_t)busy);
  if ((r = pthread_mutex_unlock(m))) FAIL("unlocking a shared mutex returned %d", r);
  if ((r = pthread_mutex_unlock(m)) != EPERM) FAIL("unlocking a shared error-checking mutex nobody holds returned %d, not EPERM", r);
  enum { N = 4 };
  pthread_t t[N];
  counter = 0;
  if (start_threads(t, N, count_thread, m, 0)) FAIL("pthread_create failed");
  for (int i = 0; i < N; i++) pthread_join(t[i], NULL);
  if (counter != N * 50000L) FAIL("shared mutex: counter %ld, want %ld", counter, N * 50000L);
  // Made again without a destroy, as by the next process to find itself alone with the file.
  if (pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE)) FAIL("pthread_mutexattr_settype failed");
  if ((r = pthread_mutex_init(m, &a))) FAIL("pthread_mutex_init over a shared mutex returned %d", r);
  if (pthread_mutex_lock(m) || pthread_mutex_lock(m) || pthread_mutex_unlock(m)) FAIL("a shared recursive mutex could not be locked twice");

  // A condition variable's flag beside its clock: a monotonic deadline is still one after the flag is set.
  pthread_condattr_t ca;
  clockid_t clk = -1;
  if (pthread_condattr_init(&ca)) FAIL("pthread_condattr_init failed");
  if (pthread_condattr_getpshared(&ca, &shared) || shared != PTHREAD_PROCESS_PRIVATE) FAIL("a new condition attribute's pshared is %d", shared);
  if (pthread_condattr_setclock(&ca, CLOCK_MONOTONIC) || pthread_condattr_setpshared(&ca, PTHREAD_PROCESS_SHARED)) {
    FAIL("setting a condition attribute's clock and pshared failed");
  }
  if ((r = pthread_condattr_setpshared(&ca, 2)) != EINVAL) FAIL("pthread_condattr_setpshared(2) returned %d, not EINVAL", r);
  if (pthread_condattr_getclock(&ca, &clk) || pthread_condattr_getpshared(&ca, &shared)) FAIL("a condition attribute getter failed");
  if (clk != CLOCK_MONOTONIC || shared != PTHREAD_PROCESS_SHARED) FAIL("condition attribute: clock %d, pshared %d", (int)clk, shared);
  if (pthread_condattr_setclock(&ca, CLOCK_REALTIME) || pthread_condattr_getpshared(&ca, &shared) || shared != PTHREAD_PROCESS_SHARED) {
    FAIL("setting a condition attribute's clock changed its pshared to %d", shared);
  }
  if (pthread_condattr_setpshared(&ca, PTHREAD_PROCESS_PRIVATE) || pthread_condattr_setclock(&ca, CLOCK_MONOTONIC) ||
      pthread_condattr_setpshared(&ca, PTHREAD_PROCESS_SHARED) || pthread_condattr_getclock(&ca, &clk) || clk != CLOCK_MONOTONIC) {
    FAIL("setting a condition attribute's pshared changed its clock to %d", (int)clk);
  }
  _Alignas(8) unsigned char cbuf[4 + sizeof(pthread_cond_t)];
  pthread_cond_t *c = (pthread_cond_t *)(cbuf + 4);
  if (pthread_cond_init(c, &ca)) FAIL("pthread_cond_init of a shared condition variable failed");
  pthread_condattr_destroy(&ca);
  struct timespec t0, deadline;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  deadline = t0;
  add_ms(&deadline, 100);
  r = pthread_cond_timedwait(c, m, &deadline);
  double waited = since(&t0);
  if (r != ETIMEDOUT) FAIL("a shared condition variable's monotonic timed wait returned %d, not ETIMEDOUT", r);
  if (waited < 0.08 || waited > 5) FAIL("a shared condition variable's monotonic timed wait took %.3f s for 0.1 s", waited);
  // And a wall-clock one, of a shared condition variable on the default clock.
  if (pthread_cond_destroy(c) || pthread_condattr_init(&ca) || pthread_condattr_setpshared(&ca, PTHREAD_PROCESS_SHARED) || pthread_cond_init(c, &ca)) {
    FAIL("making a shared condition variable on the default clock failed");
  }
  pthread_condattr_destroy(&ca);
  clock_gettime(CLOCK_MONOTONIC, &t0);
  clock_gettime(CLOCK_REALTIME, &deadline);
  add_ms(&deadline, 100);
  r = pthread_cond_timedwait(c, m, &deadline);
  waited = since(&t0);
  if (r != ETIMEDOUT) FAIL("a shared condition variable's wall-clock timed wait returned %d, not ETIMEDOUT", r);
  if (waited < 0.08 || waited > 5) FAIL("a shared condition variable's wall-clock timed wait took %.3f s for 0.1 s", waited);
  if ((r = pthread_mutex_unlock(m))) FAIL("unlocking the shared mutex after the waits returned %d", r);
  if (pthread_cond_destroy(c) || pthread_mutex_destroy(m) || pthread_mutexattr_destroy(&a)) FAIL("destroying the shared objects failed");

  // A rwlock's attribute, which the Mac had no function for at all.
  pthread_rwlockattr_t ra;
  if (pthread_rwlockattr_init(&ra)) FAIL("pthread_rwlockattr_init failed");
  if (pthread_rwlockattr_getpshared(&ra, &shared) || shared != PTHREAD_PROCESS_PRIVATE) FAIL("a new rwlock attribute's pshared is %d", shared);
  if ((r = pthread_rwlockattr_setpshared(&ra, PTHREAD_PROCESS_SHARED))) FAIL("pthread_rwlockattr_setpshared returned %d", r);
  if ((r = pthread_rwlockattr_setpshared(&ra, 2)) != EINVAL) FAIL("pthread_rwlockattr_setpshared(2) returned %d, not EINVAL", r);
  if (pthread_rwlockattr_getpshared(&ra, &shared) || shared != PTHREAD_PROCESS_SHARED) FAIL("a rwlock attribute's pshared is %d after setting it", shared);
  pthread_rwlock_t l;
  if ((r = pthread_rwlock_init(&l, &ra))) FAIL("pthread_rwlock_init of a shared rwlock returned %d", r);
  if (pthread_rwlockattr_destroy(&ra)) FAIL("pthread_rwlockattr_destroy failed");
  if (pthread_rwlock_rdlock(&l) || pthread_rwlock_tryrdlock(&l)) FAIL("a shared rwlock could not be read-locked twice");
  if ((r = pthread_rwlock_trywrlock(&l)) != EBUSY) FAIL("a write lock of a read-locked shared rwlock returned %d, not EBUSY", r);
  if (pthread_rwlock_unlock(&l) || pthread_rwlock_unlock(&l)) FAIL("unlocking a shared rwlock failed");
  if (pthread_rwlock_wrlock(&l)) FAIL("a shared rwlock could not be write-locked");
  if (pthread_rwlock_unlock(&l) || pthread_rwlock_destroy(&l)) FAIL("releasing a shared rwlock failed");
  return "ok";
}

// ---------------------------------------------------------------- setjmp / longjmp
// Words right after the jmp_buf: a setjmp that writes past bionic's jmp_buf (glibc's saves the signal mask there)
// would change them.
#define CANARY 0xa5a5a5a55a5a5a5aUL
static struct { jmp_buf env; unsigned long after[8]; } jump;
static struct { sigjmp_buf env; unsigned long after[8]; } sigjump;

// Garbage in every callee-saved register right before the jump, so only longjmp's restore can bring the values the
// caller kept there back (the function's own epilogue, which would restore them, never runs).
#if defined(__aarch64__)
#define SCRAMBLE_CALLEE_SAVED() __asm__ volatile( \
    "movz x19, #0xdead\n mov x20, x19\n mov x21, x19\n mov x22, x19\n mov x23, x19\n" \
    "mov x24, x19\n mov x25, x19\n mov x26, x19\n mov x27, x19\n mov x28, x19\n" \
    "fmov d8, x19\n fmov d9, x19\n fmov d10, x19\n fmov d11, x19\n" \
    "fmov d12, x19\n fmov d13, x19\n fmov d14, x19\n fmov d15, x19\n" \
    ::: "x19", "x20", "x21", "x22", "x23", "x24", "x25", "x26", "x27", "x28", \
        "d8", "d9", "d10", "d11", "d12", "d13", "d14", "d15")
#else
#define SCRAMBLE_CALLEE_SAVED() __asm__ volatile( \
    "mov $0xdead, %%rbx\n mov %%rbx, %%r12\n mov %%rbx, %%r13\n mov %%rbx, %%r14\n mov %%rbx, %%r15\n" \
    ::: "rbx", "r12", "r13", "r14", "r15")
#endif

__attribute__((noinline)) static void jump_from(int depth) {
  volatile char pad[32];
  pad[0] = (char)depth;
  if (depth == 0) {
    SCRAMBLE_CALLEE_SAVED();
    longjmp(jump.env, 7);
  }
  jump_from(depth - 1);
  pad[1] = 0;
}

__attribute__((noinline)) static void sigjump_from(int depth) {
  volatile char pad[32];
  pad[0] = (char)depth;
  if (depth == 0) {
    SCRAMBLE_CALLEE_SAVED();
    siglongjmp(sigjump.env, 9);
  }
  sigjump_from(depth - 1);
  pad[1] = 0;
}

// Values the optimizer cannot see through, so a comparison after the jump is not folded away.
static inline long hide(long v) { __asm__ volatile("" : "+r"(v)); return v; }
static inline double hide_d(double v) {
#if defined(__aarch64__)
  __asm__ volatile("" : "+w"(v));
#else
  __asm__ volatile("" : "+x"(v));
#endif
  return v;
}
#define K(i) hide(seed * (31 + (i)) + (i))
#define D(i) hide_d((double)seed * (1.5 + (i)))
// Eight integers and eight doubles live across setjmp and the calls after it: on arm64 they fill x19-x28 and d8-d15,
// on x86_64 rbx and r12-r15 (the rest, and doubles, are on the stack there).
#define KEPT(k, d) (k##0 == K(0) && k##1 == K(1) && k##2 == K(2) && k##3 == K(3) && k##4 == K(4) && k##5 == K(5) && \
                    k##6 == K(6) && k##7 == K(7) && d##0 == D(0) && d##1 == D(1) && d##2 == D(2) && d##3 == D(3) && \
                    d##4 == D(4) && d##5 == D(5) && d##6 == D(6) && d##7 == D(7))

__attribute__((noinline)) static const char *check_setjmp_with(long seed) {
  for (int i = 0; i < 8; i++) jump.after[i] = sigjump.after[i] = CANARY;
  // Not changed after setjmp, so their values are defined after the jump.
  long k0 = K(0), k1 = K(1), k2 = K(2), k3 = K(3), k4 = K(4), k5 = K(5), k6 = K(6), k7 = K(7);
  double d0 = D(0), d1 = D(1), d2 = D(2), d3 = D(3), d4 = D(4), d5 = D(5), d6 = D(6), d7 = D(7);
  volatile int reached = 0;
  int r = setjmp(jump.env);
  if (r == 0) {
    reached = 1;
    jump_from(5);
    FAIL("longjmp returned");
  }
  if (r != 7) FAIL("setjmp returned %d after longjmp(env, 7)", r);
  if (reached != 1) FAIL("a volatile local lost its value across longjmp");
  if (!KEPT(k, d)) FAIL("callee-saved registers were not restored by longjmp");
  for (int i = 0; i < 8; i++) if (jump.after[i] != CANARY) FAIL("setjmp wrote past jmp_buf (word %d after it)", i);

  r = sigsetjmp(sigjump.env, 1);
  if (r == 0) {
    reached = 2;
    sigjump_from(5);
    FAIL("siglongjmp returned");
  }
  if (r != 9) FAIL("sigsetjmp returned %d after siglongjmp(env, 9)", r);
  if (reached != 2) FAIL("a volatile local lost its value across siglongjmp");
  if (!KEPT(k, d)) FAIL("callee-saved registers were not restored by siglongjmp");
  for (int i = 0; i < 8; i++) if (sigjump.after[i] != CANARY) FAIL("sigsetjmp wrote past sigjmp_buf (word %d after it)", i);
  return "ok";
}

static const char *check_setjmp(void) {
  for (long seed = 1; seed <= 1000; seed++) {
    const char *r = check_setjmp_with(seed);
    if (strcmp(r, "ok")) return r;
  }
  return "ok";
}

// ---------------------------------------------------------------- zlib (libz.so is a system library: the host's)
// Linked with -lz, so the library imports deflateInit2_, deflate, inflate... from libz.so, which the loader resolves by
// name in the host (issue 148: on Linux they fell to stubs).
static const char *check_zlib(void) {
  if (!zlibVersion() || zlibVersion()[0] < '1') FAIL("zlibVersion gave nothing");
  static unsigned char in[20000], packed[20000], out[20000];
  for (size_t i = 0; i < sizeof in; i++) in[i] = (unsigned char)("apksim zlib check "[i % 18] + (i / 1000));
  z_stream d;
  memset(&d, 0, sizeof d);
  if (deflateInit2(&d, 6, Z_DEFLATED, 15, 8, Z_DEFAULT_STRATEGY) != Z_OK) FAIL("deflateInit2 failed");
  d.next_in = in; d.avail_in = sizeof in; d.next_out = packed; d.avail_out = sizeof packed;
  int r = deflate(&d, Z_FINISH);
  size_t n = d.total_out;
  if (r != Z_STREAM_END) FAIL("deflate returned %d", r);
  if (deflateReset(&d) != Z_OK) FAIL("deflateReset failed");
  deflateEnd(&d);
  if (n >= sizeof in) FAIL("deflate did not compress (%zu bytes)", n);
  z_stream f;
  memset(&f, 0, sizeof f);
  if (inflateInit2(&f, 15) != Z_OK) FAIL("inflateInit2 failed");
  f.next_in = packed; f.avail_in = (uInt)n; f.next_out = out; f.avail_out = sizeof out;
  r = inflate(&f, Z_FINISH);
  size_t m = f.total_out;
  inflateEnd(&f);
  if (r != Z_STREAM_END) FAIL("inflate returned %d", r);
  if (m != sizeof in || memcmp(in, out, m)) FAIL("inflate gave back different bytes (%zu of %zu)", m, sizeof in);
  return "ok";
}


// ---------------------------------------------------------------- ALooper and timerfd (issue 477)
// A native thread's own looper: a periodic timerfd and a pipe watched with ALooper_addFd, run with ALooper_pollOnce,
// as native SDKs run their event loops; ALooper_wake from another thread; a callback returning 0 unregisters itself.
static int ticks;
static int on_timer(int fd, int events, void *data) {
  uint64_t n = 0;
  if (read(fd, &n, sizeof n) != sizeof n) return 1;
  ticks += (int)n;
  return ticks < 3;
}
static int pipe_hits;
static int on_pipe(int fd, int events, void *data) {
  char c;
  while (read(fd, &c, 1) == 1) pipe_hits++;
  return 1;
}
static void *wake_later(void *l) {
  struct timespec d = {0, 50 * 1000000};
  nanosleep(&d, NULL);
  ALooper_wake(l);
  return NULL;
}
static void *looper_thread(void *arg) {
  char *e = arg;
  ALooper *l = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS);
  if (!l || ALooper_forThread() != l) { strcpy(e, "ALooper_prepare gave no looper, or not the thread's"); return NULL; }
  if (ALooper_pollOnce(0, NULL, NULL, NULL) != ALOOPER_POLL_TIMEOUT) { strcpy(e, "an empty pollOnce(0) did not time out"); return NULL; }
  int t = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK | TFD_CLOEXEC);
  if (t < 0) { snprintf(e, 256, "timerfd_create: errno %d", errno); return NULL; }
  struct itimerspec spec = {{0, 20 * 1000000}, {0, 20 * 1000000}};
  if (timerfd_settime(t, 0, &spec, NULL)) { snprintf(e, 256, "timerfd_settime: errno %d", errno); return NULL; }
  if (ALooper_addFd(l, t, ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, on_timer, NULL) != 1) { strcpy(e, "addFd(timer) failed"); return NULL; }
  struct timespec start, now;
  clock_gettime(CLOCK_MONOTONIC, &start);
  while (ticks < 3) {
    int r = ALooper_pollOnce(1000, NULL, NULL, NULL);
    if (r != ALOOPER_POLL_CALLBACK) { snprintf(e, 256, "pollOnce gave %d while the timer ran (%d ticks)", r, ticks); return NULL; }
  }
  clock_gettime(CLOCK_MONOTONIC, &now);
  long ms = (now.tv_sec - start.tv_sec) * 1000 + (now.tv_nsec - start.tv_nsec) / 1000000;
  if (ms < 40 || ms > 2000) { snprintf(e, 256, "3 ticks of a 20 ms timer took %ld ms", ms); return NULL; }
  if (ALooper_removeFd(l, t) != 0) { strcpy(e, "a callback returning 0 left its fd registered"); return NULL; }
  close(t);
  // An fd without a callback: pollOnce returns its ident, fd, events and data.
  int p[2];
  if (pipe(p)) { strcpy(e, "pipe"); return NULL; }
  fcntl(p[0], F_SETFL, O_NONBLOCK);  // on_pipe reads until the pipe is empty
  ALooper_addFd(l, p[0], 7, ALOOPER_EVENT_INPUT, NULL, (void *)0x42);
  if (write(p[1], "x", 1) != 1) { strcpy(e, "write"); return NULL; }
  int fd = -1, events = 0;
  void *data = NULL;
  int r = ALooper_pollOnce(1000, &fd, &events, &data);
  if (r != 7 || fd != p[0] || !(events & ALOOPER_EVENT_INPUT) || data != (void *)0x42) {
    snprintf(e, 256, "ident fd: pollOnce gave %d fd %d events %d", r, fd, events);
    return NULL;
  }
  ALooper_removeFd(l, p[0]);
  // A callback, then a wake from another thread.
  ALooper_addFd(l, p[0], 0, ALOOPER_EVENT_INPUT, on_pipe, NULL);
  if ((r = ALooper_pollOnce(1000, NULL, NULL, NULL)) != ALOOPER_POLL_CALLBACK || pipe_hits != 1) {
    snprintf(e, 256, "pipe callback: pollOnce gave %d, %d hits", r, pipe_hits);
    return NULL;
  }
  pthread_t w;
  pthread_create(&w, NULL, wake_later, l);
  r = ALooper_pollOnce(2000, NULL, NULL, NULL);
  pthread_join(w, NULL);
  if (r != ALOOPER_POLL_WAKE) { snprintf(e, 256, "a wake from another thread: pollOnce gave %d", r); return NULL; }
  ALooper_removeFd(l, p[0]);
  close(p[0]);
  close(p[1]);
  strcpy(e, "ok");
  return NULL;
}
static const char *check_looper_thread(void) {
  pthread_t t;
  ticks = pipe_hits = 0;
  strcpy(err, "the looper thread did not finish");
  if (pthread_create(&t, NULL, looper_thread, err)) FAIL("pthread_create");
  pthread_join(t, NULL);
  return err;
}

// A Java thread's looper (the main thread, a HandlerThread): ALooper_forThread finds it without prepare, and a pipe
// added there has its callback run on that thread while its Java Looper loops.
static int java_pipe[2] = {-1, -1};
static atomic_int java_hits;
static pthread_t java_owner;
static atomic_int java_wrong_thread;
static int on_java_pipe(int fd, int events, void *data) {
  char c;
  while (read(fd, &c, 1) == 1) java_hits++;
  if (!pthread_equal(pthread_self(), java_owner)) java_wrong_thread = 1;
  return 1;
}
static const char *looper_java_add(void) {
  ALooper *l = ALooper_forThread();
  if (!l) FAIL("no ALooper for a thread with a Java Looper");
  if (pipe(java_pipe)) FAIL("pipe");
  fcntl(java_pipe[0], F_SETFL, O_NONBLOCK);
  java_hits = 0;
  java_wrong_thread = 0;
  java_owner = pthread_self();
  if (ALooper_addFd(l, java_pipe[0], ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, on_java_pipe, NULL) != 1) FAIL("addFd failed");
  return "ok";
}
static const char *looper_java_write(void) {
  if (write(java_pipe[1], "x", 1) != 1) FAIL("write");
  return "ok";
}
static const char *looper_java_remove(void) {
  ALooper *l = ALooper_forThread();
  if (!l) FAIL("no ALooper");
  if (ALooper_removeFd(l, java_pipe[0]) != 1) FAIL("removeFd found nothing");
  close(java_pipe[0]);
  close(java_pipe[1]);
  return "ok";
}
static char hits_text[64];
static const char *looper_java_hits(void) {
  snprintf(hits_text, sizeof hits_text, "%d%s", (int)java_hits, java_wrong_thread ? " (on another thread)" : "");
  return hits_text;
}


// How long after a write the main looper runs the callback of a ready fd: 100 writes 5.3 ms apart from another thread
// (looperLatencyStart on the main thread, then looperLatency until it has them all).
enum { PINGS = 100 };
static int ping_pipe[2] = {-1, -1};
static int64_t ping_late[PINGS];
static atomic_int pinged;
static int64_t mono_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}
static int on_ping(int fd, int events, void *data) {
  int64_t sent;
  while (read(fd, &sent, sizeof sent) == sizeof sent) {
    if (pinged < PINGS) ping_late[pinged++] = mono_ns() - sent;
  }
  return 1;
}
static void *pinger(void *arg) {
  for (int i = 0; i < PINGS; i++) {
    struct timespec d = {0, 5300000};
    nanosleep(&d, NULL);
    int64_t now = mono_ns();
    if (write(ping_pipe[1], &now, sizeof now) != sizeof now) break;
  }
  return NULL;
}
static const char *looper_latency_start(void) {
  pthread_t t;
  ALooper *l = ALooper_forThread();
  if (!l) FAIL("no ALooper");
  if (pipe2(ping_pipe, O_NONBLOCK | O_CLOEXEC)) FAIL("pipe2");
  pinged = 0;
  if (ALooper_addFd(l, ping_pipe[0], ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, on_ping, NULL) != 1) FAIL("addFd failed");
  if (pthread_create(&t, NULL, pinger, NULL)) FAIL("pthread_create");
  pthread_detach(t);
  return "ok";
}
static int by_value(const void *a, const void *b) {
  int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
  return x < y ? -1 : x > y;
}
static const char *looper_latency(void) {
  if (pinged < PINGS) FAIL("waiting: %d of %d", (int)pinged, PINGS);
  ALooper_removeFd(ALooper_forThread(), ping_pipe[0]);
  close(ping_pipe[0]);
  close(ping_pipe[1]);
  qsort(ping_late, PINGS, sizeof *ping_late, by_value);
  FAIL("median %lld us, p90 %lld us", (long long)ping_late[PINGS / 2] / 1000, (long long)ping_late[PINGS * 9 / 10] / 1000);
}

// ---------------------------------------------------------------- AChoreographer
// Found with dlsym, as engines find it (Flutter's, Swappy): frame callbacks on a native thread's looper and on a Java
// one's, with vsync times on CLOCK_MONOTONIC, the clock an engine measures its deadlines by.
typedef struct AChoreographer AChoreographer;
typedef struct AChoreographerFrameCallbackData FrameData;
static AChoreographer *(*ch_get)(void);
static void (*ch_post)(AChoreographer *, void (*)(int64_t, void *), void *);
static void (*ch_delayed)(AChoreographer *, void (*)(int64_t, void *), void *, uint32_t);
static void (*ch_vsync)(AChoreographer *, void (*)(const FrameData *, void *), void *);
static void (*ch_rate)(AChoreographer *, void (*)(int64_t, void *), void *);
static void (*ch_unrate)(AChoreographer *, void (*)(int64_t, void *), void *);
static int64_t (*fd_time)(const FrameData *), (*fd_deadline)(const FrameData *, size_t), (*fd_present)(const FrameData *, size_t);
static size_t (*fd_count)(const FrameData *), (*fd_preferred)(const FrameData *);
static const char *choreographer_find(void) {
  void *h = dlopen("libandroid.so", RTLD_NOW);
  if (!h) FAIL("no libandroid.so");
#define FIND(v, name) if (!(*(void **)&v = dlsym(h, name))) FAIL("no " name)
  FIND(ch_get, "AChoreographer_getInstance");
  FIND(ch_post, "AChoreographer_postFrameCallback64");
  FIND(ch_delayed, "AChoreographer_postFrameCallbackDelayed64");
  FIND(ch_vsync, "AChoreographer_postVsyncCallback");
  FIND(ch_rate, "AChoreographer_registerRefreshRateCallback");
  FIND(ch_unrate, "AChoreographer_unregisterRefreshRateCallback");
  FIND(fd_time, "AChoreographerFrameCallbackData_getFrameTimeNanos");
  FIND(fd_deadline, "AChoreographerFrameCallbackData_getFrameTimelineDeadlineNanos");
  FIND(fd_present, "AChoreographerFrameCallbackData_getFrameTimelineExpectedPresentationTimeNanos");
  FIND(fd_count, "AChoreographerFrameCallbackData_getFrameTimelinesLength");
  FIND(fd_preferred, "AChoreographerFrameCallbackData_getPreferredFrameTimelineIndex");
#undef FIND
  return NULL;
}
enum { CH_FRAMES = 20 };
static struct {
  int64_t time[CH_FRAMES], ran[CH_FRAMES];
  atomic_int n, delayed, vsyncs, rates;
  int64_t delayed_at, period;
  char bad[200];
  pthread_t owner;
} ch;
static void ch_on_frame(int64_t time, void *data) {
  int n = ch.n;
  if (data != &ch || !pthread_equal(pthread_self(), ch.owner)) strcpy(ch.bad, "a callback with other data, or on another thread");
  ch.time[n] = time;
  ch.ran[n] = mono_ns();
  if (n + 1 < CH_FRAMES) ch_post(ch_get(), ch_on_frame, &ch);
  ch.n = n + 1;
}
static void ch_on_delayed(int64_t time, void *data) { ch.delayed_at = mono_ns(); ch.delayed++; }
static void ch_on_vsync(const FrameData *d, void *data) {
  int64_t t = fd_time(d), now = mono_ns();
  size_t n = fd_count(d), i = fd_preferred(d);
  if (t > now || now - t > 500000000) snprintf(ch.bad, sizeof ch.bad, "a vsync callback's frame was %lld ns ago", (long long)(now - t));
  else if (!n || i >= n || fd_deadline(d, i) <= t || fd_present(d, i) < fd_deadline(d, i)) strcpy(ch.bad, "a vsync callback's frame timeline");
  ch.vsyncs++;
}
static void ch_on_rate(int64_t period, void *data) { ch.period = period; ch.rates++; }
static int64_t ch_started;
static const char *choreographer_start(void) {
  const char *e = choreographer_find();
  if (e) return e;
  AChoreographer *c = ch_get();
  if (!c) FAIL("no AChoreographer on a thread with a looper");
  if (c != ch_get()) FAIL("two AChoreographers for one thread");
  memset(&ch, 0, sizeof ch);
  ch.owner = pthread_self();
  ch_started = mono_ns();
  ch_rate(c, ch_on_rate, NULL);
  ch_post(c, ch_on_frame, &ch);
  ch_delayed(c, ch_on_delayed, NULL, 100);
  ch_vsync(c, ch_on_vsync, NULL);
  if (ch.n || ch.vsyncs || ch.rates) FAIL("a callback ran inside the call that posted it");
  return "ok";
}
static int ch_done(void) { return ch.n == CH_FRAMES && ch.delayed && ch.vsyncs && ch.rates; }
// Whether what was asked for has come ("waiting" before), and as it should.
static const char *choreographer_result(void) {
  if (!ch_done()) FAIL("waiting: %d frames, %d delayed, %d vsync, %d rate", (int)ch.n, (int)ch.delayed, (int)ch.vsyncs, (int)ch.rates);
  if (*ch.bad) FAIL("%s", ch.bad);
  if (ch.period < 1000000 || ch.period > 100000000) FAIL("a refresh period of %lld ns", (long long)ch.period);
  if (ch.delayed_at - ch_started < 95000000) FAIL("a callback 100 ms on came after %lld ns", (long long)(ch.delayed_at - ch_started));
  if (ch.vsyncs != 1 || ch.delayed != 1) FAIL("callbacks ran more than once");
  for (int i = 0; i < CH_FRAMES; i++) {
    int64_t age = ch.ran[i] - ch.time[i];
    if (age < 0 || age > 500000000) FAIL("frame %d ran %lld ns after its vsync, by CLOCK_MONOTONIC", i, (long long)age);
    if (i && ch.time[i] - ch.time[i - 1] < ch.period / 4) FAIL("frame %d's vsync is %lld ns after the one before", i, (long long)(ch.time[i] - ch.time[i - 1]));
  }
  return "ok";
}
// The period, the median time between two of the 20 frames, and the longest from a vsync to its callback.
static const char *choreographer_report(void) {
  if (!ch_done()) FAIL("waiting");
  int64_t gap[CH_FRAMES - 1], late = 0;
  for (int i = 0; i < CH_FRAMES; i++) {
    if (i) gap[i - 1] = ch.time[i] - ch.time[i - 1];
    if (ch.ran[i] - ch.time[i] > late) late = ch.ran[i] - ch.time[i];
  }
  qsort(gap, CH_FRAMES - 1, sizeof *gap, by_value);
  FAIL("period %lld us, median interval %lld us, latest %lld us", (long long)ch.period / 1000, (long long)gap[(CH_FRAMES - 1) / 2] / 1000, (long long)late / 1000);
}
static void *choreographer_thread(void *arg) {
  const char *e = choreographer_find();
  if (!e && ch_get()) e = "an AChoreographer on a thread with no looper";
  if (!e) {
    ALooper_prepare(0);
    e = choreographer_start();
  }
  for (int i = 0; !strcmp(e, "ok") && !ch_done() && i < 2000; i++) {
    int r = ALooper_pollOnce(1000, NULL, NULL, NULL);
    if (r != ALOOPER_POLL_CALLBACK && r != ALOOPER_POLL_WAKE) e = "a pollOnce that ran no callback for a second";
  }
  if (!strcmp(e, "ok")) e = choreographer_result();
  if (!strcmp(e, "ok")) {  // nothing is left to wait for
    ch_unrate(ch_get(), ch_on_rate, NULL);
    if (ALooper_pollOnce(50, NULL, NULL, NULL) != ALOOPER_POLL_TIMEOUT) e = "the looper woke with no frame asked for";
  }
  if (e != err) strcpy(err, e);
  return NULL;
}
static const char *check_choreographer_thread(void) {
  pthread_t t;
  if (pthread_create(&t, NULL, choreographer_thread, NULL)) FAIL("pthread_create");
  pthread_join(t, NULL);
  return err;
}
// The refresh period the last check was told, in microseconds.
static const char *choreographer_period(void) { FAIL("%lld", (long long)ch.period / 1000); }
static const char *choreographer_java_stop(void) {
  if (ch_unrate && ch_get()) ch_unrate(ch_get(), ch_on_rate, NULL);  // else no check has run
  return "ok";
}

// timerfd as Linux has it (emulated on macOS): a late read gets every expiration in one count, a non-blocking read
// with none is EAGAIN, disarming clears the count, bad times are EINVAL, and closing a timer frees it (many cycles).
static const char *check_timerfd(void) {
  int t = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK | TFD_CLOEXEC);
  if (t < 0) FAIL("timerfd_create: errno %d", errno);
  struct itimerspec spec = {{0, 10 * 1000000}, {0, 10 * 1000000}};
  struct timespec t0, t1;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  if (timerfd_settime(t, 0, &spec, NULL)) FAIL("timerfd_settime: errno %d", errno);
  struct timespec d = {0, 105 * 1000000};
  nanosleep(&d, NULL);
  uint64_t n = 0;
  ssize_t r = read(t, &n, sizeof n);
  clock_gettime(CLOCK_MONOTONIC, &t1);
  // A busy machine sleeps longer than it was asked to: no more expirations than fit in the time that really passed. More
  // than one, as one read has them all; how many more a starved machine's timer (macOS) makes of 105 ms is not promised.
  long ms = (t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000;
  if (r != sizeof n || n < 2 || (long)n > ms / 10 + 1) FAIL("a read %ld ms into a 10 ms timer gave %zd bytes, count %llu", ms, r, (unsigned long long)n);
  // Read until none is left: a busy machine may let another 10 ms pass between two reads.
  for (int i = 0; i < 20 && (r = read(t, &n, sizeof n)) == sizeof n; i++) {}
  if (r != -1 || errno != EAGAIN) FAIL("a second read at once gave %zd (errno %d), not EAGAIN", r, errno);
  nanosleep(&d, NULL);
  struct itimerspec off = {{0, 0}, {0, 0}};
  if (timerfd_settime(t, 0, &off, NULL)) FAIL("disarming: errno %d", errno);
  if (read(t, &n, sizeof n) != -1) FAIL("disarming left a count of %llu to read", (unsigned long long)n);
  struct itimerspec bad = {{0, 0}, {0, 2000000000L}};
  int bad_r = timerfd_settime(t, 0, &bad, NULL);
  if (bad_r != -1 || errno != EINVAL) FAIL("tv_nsec 2e9 gave %d (errno %d), not EINVAL", bad_r, errno);
  close(t);
  for (int i = 0; i < 200; i++) {
    int f = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC);
    if (f < 0) FAIL("timerfd_create failed after %d create/close cycles: errno %d", i, errno);
    close(f);
  }
  return "ok";
}

// Thread priorities: Flutter's engine (and others) lower or raise the priority of their threads with setpriority and
// log a failure. Android lets an app do it for its own threads, so it must succeed (here it changes nothing).
static const char *check_priority(void) {
  pid_t tid = gettid();
  if (setpriority(PRIO_PROCESS, tid, 0)) FAIL("setpriority(tid, 0): errno %d", errno);
  if (setpriority(PRIO_PROCESS, tid, 5)) FAIL("setpriority(tid, 5): errno %d", errno);
  if (setpriority(PRIO_PROCESS, tid, 0)) FAIL("setpriority(tid, back to 0): errno %d", errno);
  if (setpriority(PRIO_PROCESS, tid, -5)) FAIL("setpriority(tid, -5): errno %d", errno);  // Flutter's raster thread
  setpriority(PRIO_PROCESS, tid, 0);
  // The engine pins its raster and UI threads to the faster cores, and reads its own scheduling first.
  cpu_set_t set;
  CPU_ZERO(&set);
  if (sched_getaffinity(0, sizeof set, &set)) FAIL("sched_getaffinity: errno %d", errno);
  if (CPU_COUNT(&set) < 1) FAIL("sched_getaffinity gave no CPU");
  if (sched_setaffinity(0, sizeof set, &set)) FAIL("sched_setaffinity(all of them): errno %d", errno);
  int policy = -1;
  struct sched_param sp = {0};
  int r = pthread_getschedparam(pthread_self(), &policy, &sp);
  if (r) FAIL("pthread_getschedparam: %d", r);
  if (policy != SCHED_OTHER) FAIL("pthread_getschedparam gave policy %d, not SCHED_OTHER", policy);
  return "ok";
}

// A library's constants after madvise(MADV_DONTNEED), as Dart's debug VM does to the snapshot it has read: the pages come
// from the file again.
static const char *check_dont_need(void) {
  static const volatile char data[3 * 16384] = {[0] = 1, [16384] = 2, [2 * 16384] = 3, [3 * 16384 - 1] = 4};
  uintptr_t from = ((uintptr_t)data + 16383) & ~(uintptr_t)16383;  // whole pages, of up to 16 KB
  size_t at = from - (uintptr_t)data, second = at ? 16384 : 0;
  if (data[second] != (second ? 2 : 1)) FAIL("the constants are not there to begin with");
  if (madvise((void *)from, 2 * 16384, MADV_DONTNEED)) FAIL("madvise(MADV_DONTNEED): errno %d", errno);
  if (data[0] != 1 || data[16384] != 2 || data[2 * 16384] != 3 || data[3 * 16384 - 1] != 4)
    FAIL("after madvise(MADV_DONTNEED): %d %d %d %d, not 1 2 3 4", data[0], data[16384], data[2 * 16384], data[3 * 16384 - 1]);
  return "ok";
}

// Memory of the library's own that its file has no bytes for (.bss) is zero again after madvise(MADV_DONTNEED), which an
// allocator with a static arena counts on; what is next to the range stays.
static const char *check_dont_need_zeroes(void) {
  static volatile char arena[3 * 16384] __attribute__((aligned(16384)));
  for (size_t i = 0; i < sizeof arena; i++) arena[i] = 7;
  if (madvise((void *)(arena + 16384), 16384, MADV_DONTNEED)) FAIL("madvise(MADV_DONTNEED): errno %d", errno);
  for (size_t i = 0; i < sizeof arena; i++) {
    int want = i / 16384 == 1 ? 0 : 7;
    if (arena[i] != want) FAIL("after madvise(MADV_DONTNEED) byte %zu of .bss is %d, not %d", i, arena[i], want);
  }
  return "ok";
}

// pipe2 with Linux's flags, as Dart's event handler makes its wake-up pipe (and every Flutter app aborts without).
static const char *check_pipe2(void) {
  int p[2];
  if (pipe2(p, O_CLOEXEC | O_NONBLOCK)) FAIL("pipe2(O_CLOEXEC | O_NONBLOCK): errno %d", errno);
  for (int i = 0; i < 2; i++) {
    if (!(fcntl(p[i], F_GETFD) & FD_CLOEXEC)) FAIL("pipe2: end %d has no FD_CLOEXEC", i);
    if (!(fcntl(p[i], F_GETFL) & O_NONBLOCK)) FAIL("pipe2: end %d is blocking", i);
  }
  char c = 0;
  if (read(p[0], &c, 1) != -1 || errno != EAGAIN) FAIL("an empty non-blocking pipe2 read was not EAGAIN (errno %d)", errno);
  if (write(p[1], "x", 1) != 1 || read(p[0], &c, 1) != 1 || c != 'x') FAIL("a byte did not go through the pipe");
  close(p[0]);
  close(p[1]);
  if (pipe2(p, 0)) FAIL("pipe2(0): errno %d", errno);
  if ((fcntl(p[0], F_GETFD) & FD_CLOEXEC) || (fcntl(p[0], F_GETFL) & O_NONBLOCK)) FAIL("pipe2(0) set flags");
  close(p[0]);
  close(p[1]);
  if (pipe2(p, O_APPEND) != -1 || errno != EINVAL) FAIL("pipe2(O_APPEND) was not EINVAL (errno %d)", errno);
  return "ok";
}

// eventfd: an 8-byte counter writes add to and a read takes (one at a time with EFD_SEMAPHORE), readable while not
// zero, as Rust's mio and other event loops wake their epoll with.
static int efd_for_thread;
static void *efd_writer(void *arg) {
  struct timespec d = {0, 50 * 1000000};
  nanosleep(&d, NULL);
  uint64_t one = 1;
  return write(efd_for_thread, &one, 8) == 8 ? NULL : (void *)1;
}
static const char *check_eventfd(void) {
  int e = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
  if (e < 0) FAIL("eventfd: errno %d", errno);
  if (!(fcntl(e, F_GETFD) & FD_CLOEXEC)) FAIL("eventfd: no FD_CLOEXEC");
  uint64_t v = 0;
  if (read(e, &v, 8) != -1 || errno != EAGAIN) FAIL("reading a zero eventfd was not EAGAIN (errno %d)", errno);
  struct pollfd pf = {e, POLLIN, 0};
  if (poll(&pf, 1, 0) != 0) FAIL("a zero eventfd polled readable");
  v = 1;
  if (write(e, &v, 8) != 8) FAIL("eventfd write 1: errno %d", errno);
  v = 2;
  if (write(e, &v, 8) != 8) FAIL("eventfd write 2: errno %d", errno);
  if (poll(&pf, 1, 0) != 1 || !(pf.revents & POLLIN)) FAIL("an eventfd at 3 did not poll readable");
  pf.events = POLLOUT;
  if (poll(&pf, 1, 0) != 1 || !(pf.revents & POLLOUT)) FAIL("an eventfd did not poll writable");
  pf.events = POLLIN;
  v = 0;
  if (read(e, &v, 8) != 8 || v != 3) FAIL("eventfd read gave %llu, not 3", (unsigned long long)v);
  if (read(e, &v, 8) != -1 || errno != EAGAIN) FAIL("a second read was not EAGAIN (errno %d)", errno);
  if (poll(&pf, 1, 0) != 0) FAIL("a drained eventfd polled readable");
  uint32_t small;
  v = 1;
  write(e, &v, 8);
  if (read(e, &small, 4) != -1 || errno != EINVAL) FAIL("a 4-byte read was not EINVAL (errno %d)", errno);
  v = UINT64_MAX;
  if (write(e, &v, 8) != -1 || errno != EINVAL) FAIL("writing 2^64-1 was not EINVAL (errno %d)", errno);
  v = UINT64_MAX - 1;  // 1 + (2^64 - 2) would pass the limit
  if (write(e, &v, 8) != -1 || errno != EAGAIN) FAIL("overflowing a non-blocking eventfd was not EAGAIN (errno %d)", errno);
  close(e);
  e = eventfd(2, EFD_SEMAPHORE | EFD_NONBLOCK);
  if (e < 0) FAIL("eventfd(2, EFD_SEMAPHORE): errno %d", errno);
  for (int i = 0; i < 2; i++)
    if (read(e, &v, 8) != 8 || v != 1) FAIL("semaphore read %d gave %llu, not 1", i, (unsigned long long)v);
  if (read(e, &v, 8) != -1 || errno != EAGAIN) FAIL("a third semaphore read was not EAGAIN (errno %d)", errno);
  close(e);
  // A blocking read waits for another thread's write.
  efd_for_thread = eventfd(0, 0);
  pthread_t t;
  if (pthread_create(&t, NULL, efd_writer, NULL)) FAIL("pthread_create failed");
  v = 0;
  ssize_t r = read(efd_for_thread, &v, 8);
  void *res;
  pthread_join(t, &res);
  close(efd_for_thread);
  if (r != 8 || v != 1 || res) FAIL("a blocking read gave %zd, value %llu", r, (unsigned long long)v);
  for (int i = 0; i < 200; i++) {
    int f = eventfd(0, EFD_CLOEXEC);
    if (f < 0) FAIL("eventfd failed after %d create/close cycles: errno %d", i, errno);
    close(f);
  }
  return "ok";
}

// epoll as Dart's event handler (level-triggered for its wake-up pipe and listening sockets, edge-triggered for the
// rest) and mio (edge-triggered, an eventfd to wake it) use it: data comes back as given, an fd's read and write
// readiness come as one event, one-shot fds wait for EPOLL_CTL_MOD, a closed writer is EPOLLHUP.
static int ep_wait(int ep, struct epoll_event *ev, int n, int ms) {
  int r;
  do r = epoll_wait(ep, ev, n, ms); while (r < 0 && errno == EINTR);
  return r;
}
static int ep_for_thread, efd_wake;
static void *ep_waker(void *arg) {
  struct timespec d = {0, 50 * 1000000};
  nanosleep(&d, NULL);
  uint64_t one = 1;
  return write(efd_wake, &one, 8) == 8 ? NULL : (void *)1;
}
static const char *check_epoll(void) {
  struct epoll_event ev[8];
  if (epoll_create1(0x1234) != -1 || errno != EINVAL) FAIL("epoll_create1(bad flags) was not EINVAL (errno %d)", errno);
  int ep = epoll_create1(EPOLL_CLOEXEC);
  if (ep < 0) FAIL("epoll_create1: errno %d", errno);
  if (!(fcntl(ep, F_GETFD) & FD_CLOEXEC)) FAIL("epoll_create1(EPOLL_CLOEXEC): no FD_CLOEXEC");
  if (epoll_wait(ep, ev, 0, 0) != -1 || errno != EINVAL) FAIL("maxevents 0 was not EINVAL (errno %d)", errno);
  // Level-triggered.
  int lt[2];
  pipe2(lt, O_NONBLOCK | O_CLOEXEC);
  struct epoll_event e = {.events = EPOLLIN, .data.u64 = 0x1122334455667788ull};
  if (epoll_ctl(ep, EPOLL_CTL_ADD, lt[0], &e)) FAIL("EPOLL_CTL_ADD: errno %d", errno);
  if (epoll_ctl(ep, EPOLL_CTL_ADD, lt[0], &e) != -1 || errno != EEXIST) FAIL("adding twice was not EEXIST (errno %d)", errno);
  if (epoll_ctl(ep, EPOLL_CTL_MOD, lt[1], &e) != -1 || errno != ENOENT) FAIL("MOD of an fd not added was not ENOENT (errno %d)", errno);
  if (epoll_ctl(ep, EPOLL_CTL_ADD, ep, &e) != -1 || errno != EINVAL) FAIL("adding the epoll fd to itself was not EINVAL (errno %d)", errno);
  if (epoll_ctl(ep, EPOLL_CTL_ADD, 9999, &e) != -1 || errno != EBADF) FAIL("adding a closed fd was not EBADF (errno %d)", errno);
  if (ep_wait(ep, ev, 8, 0) != 0) FAIL("an empty pipe was ready");
  struct timespec a, b;
  clock_gettime(CLOCK_MONOTONIC, &a);
  if (ep_wait(ep, ev, 8, 60) != 0) FAIL("a 60 ms wait on an empty pipe gave events");
  clock_gettime(CLOCK_MONOTONIC, &b);
  long ms = (b.tv_sec - a.tv_sec) * 1000 + (b.tv_nsec - a.tv_nsec) / 1000000;
  if (ms < 50 || ms > 2000) FAIL("a 60 ms epoll_wait took %ld ms", ms);
  write(lt[1], "ab", 2);
  for (int i = 0; i < 2; i++) {
    int n = ep_wait(ep, ev, 8, 1000);
    if (n != 1 || !(ev[0].events & EPOLLIN) || ev[0].data.u64 != 0x1122334455667788ull)
      FAIL("level-triggered wait %d gave %d events (0x%x, data %llx)", i, n, n > 0 ? ev[0].events : 0, n > 0 ? (unsigned long long)ev[0].data.u64 : 0ull);
  }
  char buf[16];
  read(lt[0], buf, sizeof buf);
  if (ep_wait(ep, ev, 8, 0) != 0) FAIL("a drained level-triggered pipe stayed ready");
  if (epoll_ctl(ep, EPOLL_CTL_DEL, lt[0], NULL)) FAIL("EPOLL_CTL_DEL: errno %d", errno);
  write(lt[1], "c", 1);
  if (ep_wait(ep, ev, 8, 0) != 0) FAIL("a deleted fd still gave events");
  if (epoll_ctl(ep, EPOLL_CTL_DEL, lt[0], NULL) != -1 || errno != ENOENT) FAIL("deleting twice was not ENOENT (errno %d)", errno);
  // Edge-triggered: one event per arrival, not per wait.
  e.events = EPOLLIN | EPOLLET;
  e.data.u64 = 2;
  if (epoll_ctl(ep, EPOLL_CTL_ADD, lt[0], &e)) FAIL("ADD with EPOLLET: errno %d", errno);
  if (ep_wait(ep, ev, 8, 1000) != 1 || ev[0].data.u64 != 2) FAIL("edge-triggered: data already there gave no event");
  if (ep_wait(ep, ev, 8, 0) != 0) FAIL("edge-triggered: the same data gave a second event");
  write(lt[1], "d", 1);
  if (ep_wait(ep, ev, 8, 1000) != 1) FAIL("edge-triggered: new data gave no event");
  read(lt[0], buf, sizeof buf);
  epoll_ctl(ep, EPOLL_CTL_DEL, lt[0], NULL);
  // One-shot: disabled after one event until EPOLL_CTL_MOD arms it again.
  e.events = EPOLLIN | EPOLLONESHOT;
  e.data.u64 = 3;
  if (epoll_ctl(ep, EPOLL_CTL_ADD, lt[0], &e)) FAIL("ADD with EPOLLONESHOT: errno %d", errno);
  write(lt[1], "e", 1);
  if (ep_wait(ep, ev, 8, 1000) != 1 || ev[0].data.u64 != 3) FAIL("one-shot: no first event");
  if (ep_wait(ep, ev, 8, 0) != 0) FAIL("one-shot: a second event before MOD");
  e.data.u64 = 4;
  if (epoll_ctl(ep, EPOLL_CTL_MOD, lt[0], &e)) FAIL("MOD to re-arm: errno %d", errno);
  if (ep_wait(ep, ev, 8, 1000) != 1 || ev[0].data.u64 != 4) FAIL("one-shot: MOD did not re-arm with the new data");
  if (epoll_ctl(ep, EPOLL_CTL_ADD, lt[0], &e) != -1 || errno != EEXIST) FAIL("a disarmed one-shot fd was not still added (errno %d)", errno);
  epoll_ctl(ep, EPOLL_CTL_DEL, lt[0], NULL);
  read(lt[0], buf, sizeof buf);
  // Read and write readiness of one fd come as one event.
  int sp[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, sp)) FAIL("socketpair: errno %d", errno);
  e.events = EPOLLIN | EPOLLOUT | EPOLLRDHUP;
  e.data.u64 = 5;
  epoll_ctl(ep, EPOLL_CTL_ADD, sp[0], &e);
  int n = ep_wait(ep, ev, 8, 1000);
  if (n != 1 || ev[0].events != EPOLLOUT) FAIL("an idle socket gave %d events (0x%x), not EPOLLOUT", n, n > 0 ? ev[0].events : 0);
  write(sp[1], "f", 1);
  n = ep_wait(ep, ev, 8, 1000);
  if (n != 1 || ev[0].events != (EPOLLIN | EPOLLOUT)) FAIL("a socket with data gave %d events (0x%x), not one with EPOLLIN | EPOLLOUT", n, n > 0 ? ev[0].events : 0);
  shutdown(sp[1], SHUT_WR);
  n = ep_wait(ep, ev, 8, 1000);
  if (n != 1 || !(ev[0].events & EPOLLRDHUP) || !(ev[0].events & EPOLLIN)) FAIL("a peer's shutdown gave %d events (0x%x), no EPOLLIN | EPOLLRDHUP", n, n > 0 ? ev[0].events : 0);
  close(sp[1]);
  close(sp[0]);  // closing forgets it, as epoll does once the last reference goes
  // A pipe whose writer closed: EPOLLHUP even when not asked for.
  e.events = EPOLLIN;
  e.data.u64 = 6;
  epoll_ctl(ep, EPOLL_CTL_ADD, lt[0], &e);
  close(lt[1]);
  n = ep_wait(ep, ev, 8, 1000);
  if (n != 1 || !(ev[0].events & EPOLLHUP)) FAIL("a pipe with no writer gave %d events (0x%x), no EPOLLHUP", n, n > 0 ? ev[0].events : 0);
  close(lt[0]);
  // A closed fd's number, reused, can be added again.
  int again[2];
  pipe(again);
  e.events = EPOLLIN;
  if (epoll_ctl(ep, EPOLL_CTL_ADD, again[0], &e)) FAIL("adding a reused fd number: errno %d", errno);
  close(again[0]);
  close(again[1]);
  // A blocking wait woken by an eventfd written from another thread, edge-triggered as mio's waker.
  efd_wake = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
  ep_for_thread = ep;
  e.events = EPOLLIN | EPOLLET;
  e.data.u64 = 7;
  if (epoll_ctl(ep, EPOLL_CTL_ADD, efd_wake, &e)) FAIL("adding an eventfd: errno %d", errno);
  // Every write is an edge, read or not (mio's waker writes and never reads unless a write would block).
  uint64_t one = 1;
  for (int i = 0; i < 3; i++) {
    write(efd_wake, &one, 8);
    n = ep_wait(ep, ev, 8, 1000);
    if (n != 1 || ev[0].data.u64 != 7) FAIL("edge-triggered eventfd: write %d without a read gave %d events", i, n);
  }
  if (ep_wait(ep, ev, 8, 0) != 0) FAIL("edge-triggered eventfd: an event with no new write");
  uint64_t drained;
  read(efd_wake, &drained, 8);
  // Events no filter stands for (0, EPOLLPRI alone) are taken, and report nothing.
  int quiet[2];
  pipe(quiet);
  e.events = 0;
  if (epoll_ctl(ep, EPOLL_CTL_ADD, quiet[0], &e)) FAIL("ADD with no events: errno %d", errno);
  write(quiet[1], "q", 1);
  if (ep_wait(ep, ev, 8, 0) != 0) FAIL("an fd added with no events reported one");
  close(quiet[0]);
  close(quiet[1]);
  pthread_t t;
  if (pthread_create(&t, NULL, ep_waker, NULL)) FAIL("pthread_create failed");
  do n = epoll_pwait(ep, ev, 8, 5000, NULL); while (n < 0 && errno == EINTR);
  void *res;
  pthread_join(t, &res);
  if (n != 1 || ev[0].data.u64 != 7 || res) FAIL("epoll_pwait woken by an eventfd gave %d events", n);
  close(efd_wake);
  close(ep);
  for (int i = 0; i < 200; i++) {
    int f = epoll_create1(EPOLL_CLOEXEC);
    if (f < 0) FAIL("epoll_create1 failed after %d create/close cycles: errno %d", i, errno);
    close(f);
  }
  return "ok";
}

// close of what is not a descriptor (-1, or AT_FDCWD, which Flutter's file code holds as a base folder and closes) is
// EBADF and touches nothing: the epoll shim keeps a table by descriptor, and once cleared a byte in front of it. Blocks
// of the table's size, on both sides of it, show such a write.
static const char *check_close_bad_fd(void) {
  enum { BLOCKS = 256, SIZE = 512 };
  unsigned char *near[BLOCKS];
  int fds[2], ep = -1;
  if (pipe(fds)) FAIL("pipe: errno %d", errno);
  for (int i = 0; i < BLOCKS; i++) {
    if (i == BLOCKS / 2) {
      ep = epoll_create1(EPOLL_CLOEXEC);
      struct epoll_event e = {.events = EPOLLIN};
      if (ep < 0 || epoll_ctl(ep, EPOLL_CTL_ADD, fds[0], &e)) FAIL("epoll: errno %d", errno);
    }
    if (!(near[i] = malloc(SIZE))) FAIL("malloc");
    memset(near[i], 0xee, SIZE);
  }
  if (close(AT_FDCWD) != -1 || errno != EBADF) FAIL("close(AT_FDCWD) was not EBADF (errno %d)", errno);
  int written = 0;
  for (int fd = -1; fd >= -1024; fd--)
    if (close(fd) != -1 || errno != EBADF) FAIL("close(%d) was not EBADF (errno %d)", fd, errno);
  for (int i = 0; i < BLOCKS; i++) {
    for (int j = 0; j < SIZE; j++) written += near[i][j] != 0xee;
    free(near[i]);
  }
  close(ep);
  close(fds[0]);
  close(fds[1]);
  if (written) FAIL("closing negative descriptors wrote %d bytes of other blocks", written);
  return "ok";
}

// libc entry points bionic has and macOS does not, which Dart's file code reaches first: the fortified openat
// (__openat_2, what openat without a mode compiles to), lseek64 and malloc_usable_size.
int __openat_2(int, const char *, int);
extern char *__gnu_strerror_r(int, char *, size_t);
#include <malloc.h>
static const char *check_libc_names(void) {
  int fd = __openat_2(AT_FDCWD, "/dev/null", O_RDONLY | O_CLOEXEC);
  if (fd < 0) FAIL("__openat_2(/dev/null): errno %d", errno);
  if (!(fcntl(fd, F_GETFD) & FD_CLOEXEC)) FAIL("__openat_2 lost O_CLOEXEC");
  if (lseek64(fd, 0, SEEK_SET) != 0) FAIL("lseek64(/dev/null): errno %d", errno);
  close(fd);
  int p[2];
  pipe(p);
  if (lseek64(p[0], 0, SEEK_CUR) != -1 || errno != ESPIPE) FAIL("lseek64 on a pipe was not ESPIPE (errno %d)", errno);
  close(p[0]);
  close(p[1]);
  void *m = malloc(100);
  size_t n = malloc_usable_size(m);
  free(m);
  if (n < 100 || n > 4096) FAIL("malloc_usable_size of 100 bytes gave %zu", n);
  // Bionic's GNU strerror_r (__gnu_strerror_r): returns a readable string (issue 801; missing_stub's -1 crashed).
  char ebuf[128];
  const char *enoent = __gnu_strerror_r(ENOENT, ebuf, sizeof ebuf);
  if (!enoent || !enoent[0]) FAIL("__gnu_strerror_r(ENOENT) returned empty");
  const char *eagain = __gnu_strerror_r(EAGAIN, ebuf, sizeof ebuf);
  if (!eagain || !eagain[0]) FAIL("__gnu_strerror_r(EAGAIN) returned empty");
  if (strstr(eagain, "deadlock")) FAIL("__gnu_strerror_r(EAGAIN) was not translated: %s", eagain);
  const char *unk = __gnu_strerror_r(99999, ebuf, sizeof ebuf);
  if (!unk || !strstr(unk, "99999")) FAIL("__gnu_strerror_r(99999) gave %s", unk ? unk : "NULL");
  char tiny[8];
  const char *cut = __gnu_strerror_r(99999, tiny, sizeof tiny);
  if (!cut || strlen(cut) >= sizeof tiny) FAIL("__gnu_strerror_r(99999, 8) was not truncated");
  return "ok";
}

// An interposer (issue 875): this library defines getpagesize and forwards to the next definition, as a library that
// wraps __cxa_throw or malloc does. dlsym(RTLD_NEXT) must skip the caller's own: apksim's searched every library, so
// it handed back this function, which called itself until the stack overflowed. A depth guard reports that instead.
// It is exported for the whole process: apksim binds later libraries' getpagesize imports to it (every library is global
// there), which is harmless, as it forwards to the C library's and its guard is per thread.
static __thread int pagesize_depth;
int getpagesize(void) {
  if (pagesize_depth) return -1;
  int (*next)(void) = (int (*)(void))dlsym(RTLD_NEXT, "getpagesize");
  if (!next || next == getpagesize) return -2;
  pagesize_depth = 1;
  int r = next();
  pagesize_depth = 0;
  return r;
}
static const char *check_rtld_next(void) {
  int r = getpagesize();
  if (r == -1) FAIL("dlsym(RTLD_NEXT, getpagesize) gave a function that called the interposer again");
  if (r == -2) FAIL("dlsym(RTLD_NEXT, getpagesize) gave nothing, or the caller's own definition");
  if (r < 4096 || (r & (r - 1))) FAIL("the next getpagesize returned %d", r);
  return "ok";
}

// ioctl's argument-free Linux requests (libuv's uv__cloexec): FIOCLEX and FIONCLEX take no third argument, so the
// register holds whatever was there; the shim once read through it as an interface name (issue 829: SIGSEGV). Read
// back with fcntl(F_GETFD). FIONBIO and FIONREAD keep working beside them.
#include <sys/ioctl.h>
static const char *check_ioctl(void) {
  int p[2];
  if (pipe(p)) FAIL("pipe: errno %d", errno);
  void *junk = (void *)(uintptr_t)0x80000;  // the stale value from the report: O_CLOEXEC, an unmapped address
  if (ioctl(p[0], FIOCLEX, junk) != 0) FAIL("ioctl(FIOCLEX): errno %d", errno);
  if (!(fcntl(p[0], F_GETFD) & FD_CLOEXEC)) FAIL("FIOCLEX did not set FD_CLOEXEC");
  if (ioctl(p[0], FIONCLEX, junk) != 0) FAIL("ioctl(FIONCLEX): errno %d", errno);
  if (fcntl(p[0], F_GETFD) & FD_CLOEXEC) FAIL("FIONCLEX did not clear FD_CLOEXEC");
  int on = 1;
  if (ioctl(p[0], FIONBIO, &on) != 0) FAIL("ioctl(FIONBIO): errno %d", errno);
  if (!(fcntl(p[0], F_GETFL) & O_NONBLOCK)) FAIL("FIONBIO did not set O_NONBLOCK");
  write(p[1], "abc", 3);
  int avail = -1;
  if (ioctl(p[0], FIONREAD, &avail) != 0 || avail != 3) FAIL("ioctl(FIONREAD) gave %d (errno %d)", avail, errno);
  // A request nobody handles fails with ENOTTY, not a fault, whatever the third argument holds.
  if (ioctl(p[0], 0x5401 /* TCGETS */, junk) != -1 || errno != ENOTTY) FAIL("ioctl(TCGETS) on a pipe was not ENOTTY (errno %d)", errno);
  close(p[0]);
  close(p[1]);
  return "ok";
}

// Bionic-only entry points a large libuv-based library imports (issue 829): the fortified stdio and unistd calls
// FORTIFY compiles fgets, fread, pread, pwrite, readlink and strncpy to, h_errno's accessor, and libandroid's ATrace.
// Called directly, as the compiler's fortified code calls them, in the folder the test passes (the app's cache).
char *__fgets_chk(char *, int, FILE *, size_t);
size_t __fread_chk(void *, size_t, size_t, FILE *, size_t);
ssize_t __pread_chk(int, void *, size_t, off_t, size_t);
ssize_t __pwrite_chk(int, const void *, size_t, off_t, size_t);
ssize_t __readlink_chk(const char *, char *, size_t, size_t);
void *__memchr_chk(const void *, int, size_t, size_t);
char *__strncpy_chk2(char *, const char *, size_t, size_t, size_t);
int *__get_h_errno(void);
#include <android/trace.h>
static const char *check_bionic_extras(const char *dir) {
  char path[512], link[512], got[64];
  snprintf(path, sizeof path, "%s/loaderfixture-io.txt", dir);
  snprintf(link, sizeof link, "%s/loaderfixture-io.lnk", dir);
  unlink(path);
  unlink(link);
  int fd = open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (fd < 0) FAIL("open(%s): errno %d", path, errno);
  if (__pwrite_chk(fd, "hello\nworld\n", 12, 0, 12) != 12) FAIL("__pwrite_chk: errno %d", errno);
  memset(got, 0, sizeof got);
  if (__pread_chk(fd, got, 5, 6, sizeof got) != 5 || strcmp(got, "world")) FAIL("__pread_chk read '%s' (errno %d)", got, errno);
  close(fd);
  FILE *f = fopen(path, "re");
  if (!f) FAIL("fopen(%s): errno %d", path, errno);
  if (!__fgets_chk(got, sizeof got, f, sizeof got) || strcmp(got, "hello\n")) FAIL("__fgets_chk read '%s'", got);
  memset(got, 0, sizeof got);
  if (__fread_chk(got, 1, 6, f, sizeof got) != 6 || strcmp(got, "world\n")) FAIL("__fread_chk read '%s'", got);
  fclose(f);
  if (symlink(path, link)) FAIL("symlink: errno %d", errno);
  char target[512];
  ssize_t n = __readlink_chk(link, target, sizeof target - 1, sizeof target);
  if (n < 0) FAIL("__readlink_chk: errno %d", errno);
  target[n] = 0;
  if (!strstr(target, "loaderfixture-io.txt")) FAIL("__readlink_chk gave '%s'", target);
  unlink(link);
  unlink(path);
  char dst[8];
  memset(dst, 'x', sizeof dst);
  __strncpy_chk2(dst, "abc", sizeof dst, sizeof dst, 4);
  if (strcmp(dst, "abc") || dst[7] != 0) FAIL("__strncpy_chk2 did not copy and pad");
  if (__memchr_chk(dst, 'b', 2, sizeof dst) != dst + 1 || __memchr_chk(dst, 'b', 1, sizeof dst) ||
      __memchr_chk(dst, 0, sizeof dst, sizeof dst) != dst + 3) FAIL("__memchr_chk searched the wrong range");
  int *h = __get_h_errno();
  if (!h) FAIL("__get_h_errno returned NULL");
  *h = 3;  // NO_RECOVERY: h_errno is a writable int
  if (*__get_h_errno() != 3) FAIL("h_errno did not keep its value");
  ATrace_beginSection("loader-fixture");
  ATrace_endSection();
  return "ok";
}

// JNI's IsAssignableFrom(clazz1, clazz2): whether an object of clazz1 can be cast to clazz2 (the JNI spec; ART returns
// c2->IsAssignableFrom(c1)). Issue 812 read the arguments the other way round; apksim is right, and this pins it.
static const char *check_assignable(JNIEnv *env) {
  jclass string = (*env)->FindClass(env, "java/lang/String");
  jclass object = (*env)->FindClass(env, "java/lang/Object");
  if (!string || !object) FAIL("FindClass failed");
  if (!(*env)->IsAssignableFrom(env, string, object)) FAIL("IsAssignableFrom(String, Object) was false");
  if ((*env)->IsAssignableFrom(env, object, string)) FAIL("IsAssignableFrom(Object, String) was true");
  if (!(*env)->IsAssignableFrom(env, string, string)) FAIL("IsAssignableFrom(String, String) was false");
  return "ok";
}

// System properties as native code reads them through the API-26 calls (Flutter's engine does): an absent name is
// NULL, and a property found reads back what __system_property_get gives.
static char prop_name[PROP_NAME_MAX], prop_value[PROP_VALUE_MAX];
static void on_prop(void *cookie, const char *name, const char *value, uint32_t serial) {
  ++*(int *)cookie;
  strlcpy(prop_name, name, sizeof prop_name);
  strlcpy(prop_value, value, sizeof prop_value);
}
static const char *check_properties(void) {
  if (__system_property_find("apksim.no.such.property") != NULL) FAIL("an absent property was found");
  char got[PROP_VALUE_MAX] = "?";
  if (__system_property_get("apksim.no.such.property", got) || got[0]) FAIL("an absent property is '%s'", got);
  // The NDK's __builtin_available takes any other codename for a preview, which has every version.
  if (__system_property_get("ro.build.version.codename", got) != 3 || strcmp(got, "REL")) FAIL("the codename is '%s'", got);
  int len = __system_property_get("ro.build.version.sdk", got);
  if (len != (int)strlen(got) || atoi(got) != android_get_device_api_level()) FAIL("ro.build.version.sdk is '%s' (%d)", got, len);
  const prop_info *pi = __system_property_find("ro.build.version.sdk");
  if (!pi) return "ro.build.version.sdk: __system_property_get has a value find does not find";
  len = __system_property_read(pi, prop_name, prop_value);
  if (len != (int)strlen(got) || strcmp(prop_name, "ro.build.version.sdk") || strcmp(prop_value, got))
    FAIL("read gave %s=%s (%d)", prop_name, prop_value, len);
  prop_name[0] = prop_value[0] = 0;
  int calls = 0;
  __system_property_read_callback(pi, on_prop, &calls);
  if (calls != 1) FAIL("the read callback ran %d times", calls);
  if (strcmp(prop_name, "ro.build.version.sdk") || strcmp(prop_value, got))
    FAIL("read_callback gave %s=%s, __system_property_get %s", prop_name, prop_value, got);
  return "ok";
}


// The APK's assets through libandroid's AAssetManager_* and AAsset_* (Flutter's engine reads flutter_assets this way):
// loader-fixture/text.txt (compressed in the APK: 1000 lines "apksim asset line NNNN\n"), stored.ogg (stored: byte i
// is i*7+3) and sub/inner.txt. Lengths, the whole buffer, read, seek and what is left, a missing asset, a folder's
// files without its subfolders, a file descriptor for the stored asset only, and an open on a thread the JVM never saw.
static int text_byte_ok(const uint8_t *b, size_t n, size_t from) {
  char line[32];
  for (size_t i = 0; i < n; i++) {
    size_t at = from + i;
    snprintf(line, sizeof line, "apksim asset line %04zu\n", at / 23);
    if (b[i] != (uint8_t)line[at % 23]) return 0;
  }
  return 1;
}
static const char *assets_on(AAssetManager *am) {
  AAsset *a = AAssetManager_open(am, "loader-fixture/text.txt", AASSET_MODE_BUFFER);
  if (!a) return "AAssetManager_open(loader-fixture/text.txt) gave NULL";
  if (AAsset_getLength(a) != 23000 || AAsset_getLength64(a) != 23000) FAIL("text.txt is %ld bytes, not 23000", (long)AAsset_getLength(a));
  if (AAsset_getRemainingLength(a) != 23000) FAIL("a new asset has %ld bytes left", (long)AAsset_getRemainingLength(a));
  const uint8_t *buf = AAsset_getBuffer(a);
  if (!buf) FAIL("AAsset_getBuffer gave NULL");
  if (!text_byte_ok(buf, 23000, 0)) FAIL("text.txt's buffer is not its contents");
  uint8_t got[100];
  if (AAsset_read(a, got, 30) != 30 || !text_byte_ok(got, 30, 0)) FAIL("the first read was wrong");
  if (AAsset_getRemainingLength64(a) != 23000 - 30) FAIL("after 30 bytes %ld are left", (long)AAsset_getRemainingLength64(a));
  if (AAsset_seek(a, 100, SEEK_CUR) != 130) FAIL("SEEK_CUR +100 did not give 130");
  if (AAsset_read(a, got, 5) != 5 || !text_byte_ok(got, 5, 130)) FAIL("a read after SEEK_CUR was wrong");
  if (AAsset_seek64(a, -10, SEEK_END) != 22990) FAIL("SEEK_END -10 did not give 22990");
  if (AAsset_read(a, got, 100) != 10 || !text_byte_ok(got, 10, 22990)) FAIL("the read at the end was not the last 10 bytes");
  if (AAsset_read(a, got, 100) != 0) FAIL("a read at the end did not give 0");
  if (AAsset_seek(a, 23001, SEEK_SET) != -1) FAIL("a seek past the end did not fail");
  if (AAsset_seek(a, -1, SEEK_SET) != -1) FAIL("a seek before the start did not fail");
  if (AAsset_seek(a, 46, SEEK_SET) != 46 || AAsset_read(a, got, 23) != 23 || !text_byte_ok(got, 23, 46)) FAIL("SEEK_SET 46 read wrong");
  off_t start = -1, len = -1;
  int fd = AAsset_openFileDescriptor(a, &start, &len);
  if (fd >= 0) {
    close(fd);
    FAIL("a compressed asset gave a file descriptor");
  }
  AAsset_close(a);

  if (AAssetManager_open(am, "loader-fixture/no-such-file", AASSET_MODE_STREAMING)) FAIL("a missing asset opened");
  if (AAssetManager_open(am, "loader-fixture/sub", AASSET_MODE_STREAMING)) FAIL("a folder opened as an asset");

  a = AAssetManager_open(am, "loader-fixture/stored.ogg", AASSET_MODE_RANDOM);
  if (!a) return "AAssetManager_open(loader-fixture/stored.ogg) gave NULL";
  if (AAsset_getLength(a) != 5000) FAIL("stored.ogg is %ld bytes, not 5000", (long)AAsset_getLength(a));
  buf = AAsset_getBuffer(a);
  for (int i = 0; buf && i < 5000; i++) {
    if (buf[i] != (uint8_t)(i * 7 + 3)) FAIL("stored.ogg's byte %d is %d", i, buf[i]);
  }
  if (!buf) FAIL("AAsset_getBuffer(stored.ogg) gave NULL");
  off64_t start64 = -1, len64 = -1;
  fd = AAsset_openFileDescriptor64(a, &start64, &len64);
  if (fd < 0) FAIL("a stored asset gave no file descriptor");
  if (len64 != 5000) FAIL("its descriptor's length is %lld", (long long)len64);
  uint8_t chunk[16];
  if (pread(fd, chunk, 16, start64 + 100) != 16) FAIL("pread at its start gave errno %d", errno);
  close(fd);
  if (memcmp(chunk, buf + 100, 16)) FAIL("the descriptor's bytes are not the asset's");
  AAsset_close(a);

  AAssetDir *d = AAssetManager_openDir(am, "loader-fixture");
  if (!d) return "AAssetManager_openDir gave NULL";
  int text = 0, stored = 0;
  for (int pass = 0; pass < 2; pass++) {
    const char *n;
    while ((n = AAssetDir_getNextFileName(d))) {
      if (!strcmp(n, "text.txt")) text++;
      else if (!strcmp(n, "stored.ogg")) stored++;
      else { AAssetDir_close(d); FAIL("openDir listed %s", n); }
    }
    AAssetDir_rewind(d);
  }
  AAssetDir_close(d);
  if (text != 2 || stored != 2) FAIL("openDir twice listed text.txt %d times, stored.ogg %d times", text, stored);
  d = AAssetManager_openDir(am, "loader-fixture/no-such-folder");  // an empty folder (NULL allowed too)
  if (d && AAssetDir_getNextFileName(d)) FAIL("a missing folder listed a file");
  if (d) AAssetDir_close(d);
  return "ok";
}
static void *assets_thread(void *am) { return (void *)assets_on(am); }
static const char *check_assets(JNIEnv *env, jobject jam) {
  AAssetManager *am = AAssetManager_fromJava(env, jam);
  if (!am) return "AAssetManager_fromJava gave NULL";
  if (AAssetManager_fromJava(env, jam) != am) return "AAssetManager_fromJava gave another pointer for the same AssetManager";
  const char *r = assets_on(am);
  if (strcmp(r, "ok")) return r;
  pthread_t t;
  void *out;
  if (pthread_create(&t, NULL, assets_thread, am)) return "pthread_create failed";
  pthread_join(t, &out);
  return out;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_assets(JNIEnv *env, jobject self, jobject am) {
  (void)self;
  return (*env)->NewStringUTF(env, check_assets(env, am));
}

// ---------------------------------------------------------------- JNI
JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_bionicExtras(JNIEnv *env, jobject self, jstring jdir) {
  (void)self;
  const char *dir = (*env)->GetStringUTFChars(env, jdir, NULL);
  const char *r = check_bionic_extras(dir);
  (*env)->ReleaseStringUTFChars(env, jdir, dir);
  return (*env)->NewStringUTF(env, r);
}

// Overloaded natives, so each is bound by its long name (issue 813): the first one's signature names a nested class,
// whose '$' the name spells _00024 (JNI escapes every character but [A-Za-z0-9] as _0xxxx).
JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_overloaded__Ldev_apksim_composeapp_LoaderFixture_00024Callback_2(
    JNIEnv *env, jobject self, jobject cb) {
  (void)self;
  return (*env)->NewStringUTF(env, cb ? "callback" : "null callback");
}
JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_overloaded__I(JNIEnv *env, jobject self, jint n) {
  (void)self;
  char b[32];
  snprintf(b, sizeof b, "int %d", n);
  return (*env)->NewStringUTF(env, b);
}

// Recurses until the thread's stack runs out (NativeLoaderTest.nativeStackOverflowIsReported, issue 876): 4 KB of
// locals a frame, kept by the volatile writes and the call that is not in tail position. The bound is never reached.
static volatile int overflow_limit = 1 << 30;
static int __attribute__((noinline)) overflow(volatile char *prev, int n) {
  volatile char buf[4096];
  buf[0] = (char)n;
  buf[4095] = prev ? prev[0] : 0;
  if (n >= overflow_limit) return buf[0];
  return overflow(buf, n + 1) + buf[100];
}
static void *overflow_thread(void *unused) {
  (void)unused;
  return (void *)(intptr_t)overflow(NULL, 0);
}
// On the calling Java thread, or on a thread of the library's own (pthread_create, not attached to the VM).
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_overflowStack(JNIEnv *env, jobject self, jboolean own) {
  (void)env;
  (void)self;
  if (!own) return overflow(NULL, 0);
  pthread_t t;
  void *r = NULL;
  if (pthread_create(&t, NULL, overflow_thread, NULL)) return -1;
  pthread_join(t, &r);
  return (jint)(intptr_t)r;
}

// Six integer registers after env and self, then two packed ints on the Mac and two 8-byte slots on Android.
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_stackArgs(
    JNIEnv *env, jobject self, jint a, jint b, jint c, jint d, jint e, jint f, jint g, jint h) {
  return a + b + c + d + e + f + 10 * g + h;
}

// Keep the last call in tail position: on arm64 clang branches to the JNI entry with the JVM's return address.
JNIEXPORT jclass JNICALL Java_dev_apksim_composeapp_LoaderFixture_load(JNIEnv *env, jobject self, jobject loader, jstring name) {
  jclass cls = (*env)->GetObjectClass(env, loader);
  jmethodID load = (*env)->GetMethodID(env, cls, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
  return (jclass)(*env)->CallObjectMethod(env, loader, load, name);
}

JNIEXPORT jclass JNICALL Java_dev_apksim_composeapp_LoaderFixture_loadA(JNIEnv *env, jobject self, jobject loader, jstring name) {
  jclass cls = (*env)->GetObjectClass(env, loader);
  jmethodID load = (*env)->GetMethodID(env, cls, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
  jvalue args[] = {{.l = name}};
  return (jclass)(*env)->CallObjectMethodA(env, loader, load, args);
}

// The other ways native code has to a loader's loadClass (issue 1097), by [form]: 0 varargs, 1 va_list, 2 jvalue[]. Not
// virtual means ClassLoader's own method, whatever the loader overrides; [resolve] the protected overload, with true.
// A virtual call takes its method id from the loader's class, or by forms 3 to 5 from ClassLoader.
static jobject load_v(JNIEnv *env, jobject loader, jclass cls, jmethodID load, ...) {
  va_list args;
  va_start(args, load);
  jobject r = cls ? (*env)->CallNonvirtualObjectMethodV(env, loader, cls, load, args) : (*env)->CallObjectMethodV(env, loader, load, args);
  va_end(args);
  return r;
}

JNIEXPORT jclass JNICALL Java_dev_apksim_composeapp_LoaderFixture_loadBy(
    JNIEnv *env, jobject self, jobject loader, jstring name, jboolean virt, jboolean resolve, jint form) {
  (void)self;
  jclass base = (*env)->FindClass(env, "java/lang/ClassLoader"), cls = virt ? NULL : base;
  jmethodID load = (*env)->GetMethodID(env, virt && form < 3 ? (*env)->GetObjectClass(env, loader) : base, "loadClass",
                                       resolve ? "(Ljava/lang/String;Z)Ljava/lang/Class;" : "(Ljava/lang/String;)Ljava/lang/Class;");
  jvalue args[] = {{.l = name}, {.z = JNI_TRUE}};  // the (String) method does not look at the second
  switch (form % 3) {
    case 0:
      return (jclass)(virt ? (*env)->CallObjectMethod(env, loader, load, name, JNI_TRUE)
                           : (*env)->CallNonvirtualObjectMethod(env, loader, cls, load, name, JNI_TRUE));
    case 1: return (jclass)load_v(env, loader, cls, load, name, JNI_TRUE);
    default:
      return (jclass)(virt ? (*env)->CallObjectMethodA(env, loader, load, args)
                           : (*env)->CallNonvirtualObjectMethodA(env, loader, cls, load, args));
  }
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_check(JNIEnv *env, jobject self, jstring jname) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  const char *r = !strcmp(name, "stackGuard") ? check_stack_guard()
                  : !strcmp(name, "table")    ? check_table()
                  : !strcmp(name, "tls")      ? check_tls()
                  : !strcmp(name, "mutex")    ? check_mutex()
                  : !strcmp(name, "cond")     ? check_cond()
                  : !strcmp(name, "threadAttr") ? check_thread_attr()
                  : !strcmp(name, "barrier")  ? check_barrier()
                  : !strcmp(name, "sem")      ? check_sem()
                  : !strcmp(name, "pshared")  ? check_pshared()
                  : !strcmp(name, "setjmp")   ? check_setjmp()
                  : !strcmp(name, "zlib")     ? check_zlib()
                  : !strcmp(name, "timerfd")  ? check_timerfd()
                  : !strcmp(name, "priority") ? check_priority()
                  : !strcmp(name, "dontNeed") ? check_dont_need()
                  : !strcmp(name, "dontNeedZeroes") ? check_dont_need_zeroes()
                  : !strcmp(name, "pipe2")    ? check_pipe2()
                  : !strcmp(name, "eventfd")  ? check_eventfd()
                  : !strcmp(name, "epoll")    ? check_epoll()
                  : !strcmp(name, "closebadfd") ? check_close_bad_fd()
                  : !strcmp(name, "properties") ? check_properties()
                  : !strcmp(name, "libcNames") ? check_libc_names()
                  : !strcmp(name, "ioctl")    ? check_ioctl()
                  : !strcmp(name, "rtldNext") ? check_rtld_next()
                  : !strcmp(name, "assignable") ? check_assignable(env)
                  : !strcmp(name, "looperThread") ? check_looper_thread()
                  : !strcmp(name, "looperLatencyStart") ? looper_latency_start()
                  : !strcmp(name, "looperLatency") ? looper_latency()
                  : !strcmp(name, "choreographerThread") ? check_choreographer_thread()
                  : !strcmp(name, "choreographerStart") ? choreographer_start()
                  : !strcmp(name, "choreographerResult") ? choreographer_result()
                  : !strcmp(name, "choreographerReport") ? choreographer_report()
                  : !strcmp(name, "choreographerPeriod") ? choreographer_period()
                  : !strcmp(name, "choreographerStop") ? choreographer_java_stop()
                  : !strcmp(name, "looperJavaAdd") ? looper_java_add()
                  : !strcmp(name, "looperJavaWrite") ? looper_java_write()
                  : !strcmp(name, "looperJavaHits") ? looper_java_hits()
                  : !strcmp(name, "looperJavaRemove") ? looper_java_remove()
                                              : "no such check";
  (*env)->ReleaseStringUTFChars(env, jname, name);
  return (*env)->NewStringUTF(env, r);
}
