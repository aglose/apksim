// Android's synchronization objects are initialized statically to small integers.
// Translate once into winpthreads objects in their own storage. Bionic reserves
// 40 bytes for a mutex and 48 for a condition variable on x86_64.
static void promote(intptr_t *p, intptr_t init) {
  intptr_t value = *p;
  if ((uintptr_t)value <= 0xffff)
    InterlockedCompareExchange64((LONG64 *)p, init, value);
}
static pthread_mutex_t *mutex(pthread_mutex_t *m) {
  promote(m, *m == 0x4000 ? PTHREAD_RECURSIVE_MUTEX_INITIALIZER : PTHREAD_MUTEX_INITIALIZER);
  return m;
}
static int GUEST B(pthread_mutex_init)(pthread_mutex_t *m, pthread_mutexattr_t *a) { return pthread_mutex_init(m, a); }
static int GUEST B(pthread_mutexattr_settype)(pthread_mutexattr_t *a, int type) {
  return pthread_mutexattr_settype(a, type == 1 ? PTHREAD_MUTEX_RECURSIVE : type == 2 ? PTHREAD_MUTEX_ERRORCHECK : PTHREAD_MUTEX_NORMAL);
}
static int GUEST B(pthread_mutex_lock)(pthread_mutex_t *m) { return pthread_mutex_lock(mutex(m)); }
static int GUEST B(pthread_mutex_trylock)(pthread_mutex_t *m) { return pthread_mutex_trylock(mutex(m)); }
static int GUEST B(pthread_mutex_unlock)(pthread_mutex_t *m) { return pthread_mutex_unlock(mutex(m)); }
static int GUEST B(pthread_mutex_destroy)(pthread_mutex_t *m) { return (*m == 0) ? 0 : pthread_mutex_destroy(mutex(m)); }
static pthread_rwlock_t *rw(pthread_rwlock_t *p) { promote(p, PTHREAD_RWLOCK_INITIALIZER); return p; }
static int GUEST B(pthread_rwlock_rdlock)(pthread_rwlock_t *p) { return pthread_rwlock_rdlock(rw(p)); }
static int GUEST B(pthread_rwlock_wrlock)(pthread_rwlock_t *p) { return pthread_rwlock_wrlock(rw(p)); }
static int GUEST B(pthread_rwlock_unlock)(pthread_rwlock_t *p) { return pthread_rwlock_unlock(rw(p)); }
typedef struct { pthread_cond_t c; int monotonic; } AndroidCond;
static pthread_cond_t *cond(AndroidCond *c) { promote(&c->c, PTHREAD_COND_INITIALIZER); return &c->c; }
static int GUEST B(pthread_condattr_init)(int *a) { *a = 0; return 0; }
static int GUEST B(pthread_condattr_destroy)(int *a) { return 0; }
static int GUEST B(pthread_condattr_setclock)(int *a, int clock) { *a = clock; return 0; }
static int GUEST B(pthread_cond_init)(AndroidCond *c, int *a) {
  c->monotonic = a && *a == 1;
  return pthread_cond_init(&c->c, NULL);
}
static int GUEST B(pthread_cond_destroy)(AndroidCond *c) { return c->c == 0 ? 0 : pthread_cond_destroy(cond(c)); }
static int GUEST B(pthread_cond_wait)(AndroidCond *c, pthread_mutex_t *m) { return pthread_cond_wait(cond(c), mutex(m)); }
static int GUEST B(pthread_cond_broadcast)(AndroidCond *c) { return pthread_cond_broadcast(cond(c)); }
static int GUEST B(pthread_cond_signal)(AndroidCond *c) { return pthread_cond_signal(cond(c)); }
static int GUEST B(pthread_cond_timedwait)(AndroidCond *c, pthread_mutex_t *m, const struct timespec *ts) {
  int rc;
  if (c->monotonic) {
    struct timespec now, rel;
    clock_gettime(CLOCK_MONOTONIC, &now);
    rel.tv_sec = ts->tv_sec - now.tv_sec;
    rel.tv_nsec = ts->tv_nsec - now.tv_nsec;
    if (rel.tv_nsec < 0) { rel.tv_sec--; rel.tv_nsec += 1000000000; }
    if (rel.tv_sec < 0) return 110;
    rc = pthread_cond_timedwait_relative_np(cond(c), mutex(m), &rel);
  } else rc = pthread_cond_timedwait(cond(c), mutex(m), ts);
  return rc == ETIMEDOUT ? 110 : rc;
}
static int GUEST B(pthread_once)(LONG *state, void (GUEST *run)(void)) {
  if (InterlockedCompareExchange(state, 1, 0) == 0) {
    run();
    InterlockedExchange(state, 2);
  } else while (InterlockedCompareExchange(state, 2, 2) != 2) Sleep(1);
  return 0;
}
typedef void (GUEST *Destroy)(void *);
typedef struct { void *value; Destroy destroy; } KeyValue;
static Destroy destructors[4096];
static void destroy_value(void *p) {
  KeyValue *v = p;
  if (v->destroy && v->value) v->destroy(v->value);
  free(v);
}
static int GUEST B(pthread_key_create)(unsigned *key, Destroy destroy) {
  int rc = pthread_key_create(key, destroy_value);
  if (rc) return rc;
  if (*key >= 4096) { pthread_key_delete(*key); return EAGAIN; }
  destructors[*key] = destroy;
  return 0;
}
static int GUEST B(pthread_key_delete)(unsigned key) { return pthread_key_delete(key); }
static void *GUEST B(pthread_getspecific)(unsigned key) {
  KeyValue *v = pthread_getspecific(key);
  return v ? v->value : NULL;
}
static int GUEST B(pthread_setspecific)(unsigned key, void *value) {
  if (key >= 4096) return EINVAL;
  KeyValue *v = pthread_getspecific(key);
  if (!v) {
    if (!value) return 0;
    v = calloc(1, sizeof *v);
    if (!v) return ENOMEM;
    int rc = pthread_setspecific(key, v);
    if (rc) { free(v); return rc; }
    v->destroy = destructors[key];
  }
  v->value = value;
  return 0;
}
typedef struct { size_t size; void *base; int detached; } AndroidAttr;
static int GUEST B(pthread_attr_init)(AndroidAttr *a) { *a = (AndroidAttr){.size = 2 << 20}; return 0; }
static int GUEST B(pthread_attr_destroy)(AndroidAttr *a) { return 0; }
static int GUEST B(pthread_attr_setdetachstate)(AndroidAttr *a, int value) { a->detached = value; return 0; }
static int GUEST B(pthread_attr_setstacksize)(AndroidAttr *a, size_t size) { a->size = size; return 0; }
static int GUEST B(pthread_getattr_np)(pthread_t id, AndroidAttr *a) {
  if (!pthread_equal(id, pthread_self())) return ESRCH;
  MEMORY_BASIC_INFORMATION info;
  VirtualQuery(&info, &info, sizeof info);
  a->base = info.AllocationBase;
  a->size = (uintptr_t)((NT_TIB *)NtCurrentTeb())->StackBase - (uintptr_t)a->base;
  return 0;
}
static int GUEST B(pthread_attr_getstack)(AndroidAttr *a, void **base, size_t *size) {
  *base = a->base; *size = a->size; return 0;
}
static int GUEST B(pthread_attr_getguardsize)(AndroidAttr *a, size_t *size) { *size = 4096; return 0; }
typedef void *(GUEST *Start)(void *);
typedef struct { Start start; void *arg; } Run;
static void *thread_entry(void *p) {
  Run r = *(Run *)p;
  free(p);
  return r.start(r.arg);
}
static int GUEST B(pthread_create)(pthread_t *id, AndroidAttr *a, Start start, void *arg) {
  Run *r = malloc(sizeof *r);
  if (!r) return ENOMEM;
  *r = (Run){start, arg};
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setstacksize(&attr, a && a->size > (2 << 20) ? a->size : 2 << 20);
  if (a && a->detached) pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  int rc = pthread_create(id, &attr, thread_entry, r);
  pthread_attr_destroy(&attr);
  if (rc) free(r);
  return rc;
}
static int GUEST B(pthread_setname_np)(pthread_t id, const char *name) { return pthread_setname_np(id, name); }
static int GUEST B(pthread_kill)(pthread_t id, int sig) { return sig == 0 ? pthread_kill(id, 0) : ENOTSUP; }
static int GUEST B(pthread_setschedparam)(pthread_t id, int policy, const void *params) { return EPERM; }
static int GUEST B(pthread_getschedparam)(pthread_t id, int *policy, int *params) { *policy = *params = 0; return 0; }
static int GUEST B(sched_yield)(void) { SwitchToThread(); return 0; }
