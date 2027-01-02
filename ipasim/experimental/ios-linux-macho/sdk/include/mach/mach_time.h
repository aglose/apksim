#ifndef APX_MACH_MACH_TIME_H
#define APX_MACH_MACH_TIME_H
#include <stdint.h>
#include <sys/cdefs.h>
typedef struct mach_timebase_info { uint32_t numer, denom; } mach_timebase_info_data_t, *mach_timebase_info_t;
__BEGIN_DECLS
uint64_t mach_absolute_time(void);
int mach_timebase_info(mach_timebase_info_t);
uint64_t mach_continuous_time(void);
int mach_wait_until(uint64_t);
__END_DECLS
#endif
