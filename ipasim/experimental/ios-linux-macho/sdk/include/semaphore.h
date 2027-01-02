#ifndef APX_SEMAPHORE_H
#define APX_SEMAPHORE_H
#include <sys/cdefs.h>
#include <sys/types.h>
typedef int sem_t;
#define SEM_FAILED ((sem_t *)-1)
__BEGIN_DECLS
sem_t *sem_open(const char *, int, ...);
int sem_close(sem_t *), sem_unlink(const char *), sem_wait(sem_t *), sem_trywait(sem_t *), sem_post(sem_t *);
int sem_init(sem_t *, int, unsigned), sem_destroy(sem_t *), sem_getvalue(sem_t *__restrict, int *__restrict);  // Darwin has these only to fail
__END_DECLS
#endif
