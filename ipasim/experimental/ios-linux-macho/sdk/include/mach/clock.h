#ifndef APX_MACH_CLOCK_H
#define APX_MACH_CLOCK_H
#include <mach/mach_types.h>
#include <sys/cdefs.h>
#define SYSTEM_CLOCK 0
#define CALENDAR_CLOCK 1
#define REALTIME_CLOCK 0
typedef mach_port_t clock_serv_t;
typedef int clock_id_t, clock_res_t;
typedef struct mach_timespec { unsigned int tv_sec; clock_res_t tv_nsec; } mach_timespec_t;
__BEGIN_DECLS
kern_return_t host_get_clock_service(host_t, clock_id_t, clock_serv_t *);
kern_return_t clock_get_time(clock_serv_t, mach_timespec_t *);
__END_DECLS
#endif
