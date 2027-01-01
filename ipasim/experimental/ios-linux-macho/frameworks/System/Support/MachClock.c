// Mach's clocks: the ports are the numbers of the clocks.
#include <errno.h>
#include <mach/mach.h>
#include <time.h>

enum { FIRST = 0x1c00 };
kern_return_t host_get_clock_service(host_t host, clock_id_t id, clock_serv_t *service) {
  if (id != SYSTEM_CLOCK && id != CALENDAR_CLOCK) return KERN_INVALID_ARGUMENT;
  *service = FIRST + (mach_port_t)id;
  return KERN_SUCCESS;
}
kern_return_t clock_get_time(clock_serv_t service, mach_timespec_t *now) {
  struct timespec t;
  if (clock_gettime(service == FIRST + CALENDAR_CLOCK ? CLOCK_REALTIME : CLOCK_UPTIME_RAW, &t)) return KERN_FAILURE;
  *now = (mach_timespec_t){(unsigned)t.tv_sec, (int)t.tv_nsec};
  return KERN_SUCCESS;
}
