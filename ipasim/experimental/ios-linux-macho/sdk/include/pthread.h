#ifndef APX_PTHREAD_H
#define APX_PTHREAD_H
#include <sched.h>
#include <sys/qos.h>
#include <time.h>
// Darwin's sizes: the host keeps its own object behind the first bytes, made on first use.
typedef struct { long __sig; char __opaque[56]; } pthread_mutex_t, pthread_attr_t;
typedef struct { long __sig; char __opaque[40]; } pthread_cond_t;
typedef struct { long __sig; char __opaque[192]; } pthread_rwlock_t;
typedef struct { long __sig; char __opaque[8]; } pthread_mutexattr_t, pthread_condattr_t, pthread_once_t;
typedef struct __apx_pthread *pthread_t;
typedef unsigned long pthread_key_t;
typedef uint32_t mach_port_t;
#define PTHREAD_MUTEX_INITIALIZER {0x32AAABA7, {0}}
#define PTHREAD_RECURSIVE_MUTEX_INITIALIZER {0x32AAABA2, {0}}
#define PTHREAD_COND_INITIALIZER {0x3CB0B1BB, {0}}
#define PTHREAD_RWLOCK_INITIALIZER {0x2DA8B3B4, {0}}
#define PTHREAD_ONCE_INIT {0x30B1BCBA, {0}}
#define PTHREAD_MUTEX_NORMAL 0
#define PTHREAD_MUTEX_ERRORCHECK 1
#define PTHREAD_MUTEX_RECURSIVE 2
#define PTHREAD_MUTEX_DEFAULT 0
#define PTHREAD_CREATE_JOINABLE 1
#define PTHREAD_CREATE_DETACHED 2
#define PTHREAD_ERRORCHECK_MUTEX_INITIALIZER {0x32AAABA1, {0}}
#define PTHREAD_INHERIT_SCHED 1
#define PTHREAD_EXPLICIT_SCHED 2
#define PTHREAD_PRIO_INHERIT 1
#define PTHREAD_MUTEX_POLICY_FAIRSHARE_NP 1
#define PTHREAD_MUTEX_POLICY_FIRSTFIT_NP 3
__BEGIN_DECLS
int pthread_mutex_init(pthread_mutex_t *, const pthread_mutexattr_t *), pthread_mutex_destroy(pthread_mutex_t *), pthread_mutex_lock(pthread_mutex_t *), pthread_mutex_trylock(pthread_mutex_t *), pthread_mutex_unlock(pthread_mutex_t *);
int pthread_mutexattr_init(pthread_mutexattr_t *), pthread_mutexattr_settype(pthread_mutexattr_t *, int), pthread_mutexattr_destroy(pthread_mutexattr_t *);
int pthread_cond_init(pthread_cond_t *, const pthread_condattr_t *), pthread_cond_destroy(pthread_cond_t *), pthread_cond_wait(pthread_cond_t *, pthread_mutex_t *), pthread_cond_timedwait(pthread_cond_t *, pthread_mutex_t *, const struct timespec *), pthread_cond_signal(pthread_cond_t *), pthread_cond_broadcast(pthread_cond_t *), pthread_cond_timedwait_relative_np(pthread_cond_t *, pthread_mutex_t *, const struct timespec *);
int pthread_rwlock_init(pthread_rwlock_t *, const void *), pthread_rwlock_destroy(pthread_rwlock_t *), pthread_rwlock_rdlock(pthread_rwlock_t *), pthread_rwlock_wrlock(pthread_rwlock_t *), pthread_rwlock_unlock(pthread_rwlock_t *), pthread_rwlock_tryrdlock(pthread_rwlock_t *), pthread_rwlock_trywrlock(pthread_rwlock_t *);
int pthread_create(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *), pthread_join(pthread_t, void **), pthread_detach(pthread_t), pthread_equal(pthread_t, pthread_t), pthread_main_np(void), pthread_setname_np(const char *), pthread_threadid_np(pthread_t, uint64_t *);
int pthread_attr_init(pthread_attr_t *), pthread_attr_destroy(pthread_attr_t *), pthread_attr_setdetachstate(pthread_attr_t *, int), pthread_attr_setstacksize(pthread_attr_t *, size_t);
pthread_t pthread_self(void);
void pthread_exit(void *) __attribute__((noreturn));
int pthread_key_create(pthread_key_t *, void (*)(void *)), pthread_key_delete(pthread_key_t), pthread_setspecific(pthread_key_t, const void *), pthread_once(pthread_once_t *, void (*)(void));
void *pthread_getspecific(pthread_key_t);
int pthread_getname_np(pthread_t, char *, size_t), pthread_attr_getstacksize(const pthread_attr_t *, size_t *), pthread_attr_getdetachstate(const pthread_attr_t *, int *), pthread_attr_setschedparam(pthread_attr_t *, const struct sched_param *), pthread_attr_getschedparam(const pthread_attr_t *, struct sched_param *), pthread_attr_setschedpolicy(pthread_attr_t *, int), pthread_attr_setinheritsched(pthread_attr_t *, int);
int pthread_getschedparam(pthread_t, int *, struct sched_param *), pthread_setschedparam(pthread_t, int, const struct sched_param *), pthread_mutexattr_setprotocol(pthread_mutexattr_t *, int), pthread_mutexattr_setpolicy_np(pthread_mutexattr_t *, int), pthread_condattr_init(pthread_condattr_t *), pthread_condattr_destroy(pthread_condattr_t *), pthread_kill(pthread_t, int), pthread_atfork(void (*)(void), void (*)(void), void (*)(void));
int pthread_set_qos_class_self_np(unsigned, int), pthread_attr_set_qos_class_np(pthread_attr_t *, unsigned, int);
typedef struct pthread_override_s *pthread_override_t;
int pthread_get_qos_class_np(pthread_t, unsigned *, int *);
pthread_override_t pthread_override_qos_class_start_np(pthread_t, unsigned, int);
int pthread_override_qos_class_end_np(pthread_override_t);
mach_port_t pthread_mach_thread_np(pthread_t);
size_t pthread_get_stacksize_np(pthread_t);
void *pthread_get_stackaddr_np(pthread_t);
__END_DECLS
#endif
