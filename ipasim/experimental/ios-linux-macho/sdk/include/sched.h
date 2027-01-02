#ifndef APX_SCHED_H
#define APX_SCHED_H
#include <sys/cdefs.h>
#include <sys/types.h>
struct sched_param { int sched_priority; char __opaque[4]; };
#define SCHED_OTHER 1
#define SCHED_RR 2
#define SCHED_FIFO 4
__BEGIN_DECLS
int sched_yield(void), sched_get_priority_min(int), sched_get_priority_max(int);
__END_DECLS
#endif
