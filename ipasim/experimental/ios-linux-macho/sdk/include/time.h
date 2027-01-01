#ifndef APX_TIME_H
#define APX_TIME_H
#include <sys/cdefs.h>
#include <sys/types.h>
struct timespec { time_t tv_sec; long tv_nsec; };
struct tm { int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst; long tm_gmtoff; char *tm_zone; };
#define CLOCKS_PER_SEC 1000000
typedef enum { CLOCK_REALTIME = 0, CLOCK_MONOTONIC = 6, CLOCK_MONOTONIC_RAW = 4, CLOCK_UPTIME_RAW = 8, CLOCK_PROCESS_CPUTIME_ID = 12, CLOCK_THREAD_CPUTIME_ID = 16 } clockid_t;
#define CLOCK_REALTIME CLOCK_REALTIME  // code asks with #ifdef
#define CLOCK_MONOTONIC CLOCK_MONOTONIC
#define CLOCK_MONOTONIC_RAW CLOCK_MONOTONIC_RAW
#define CLOCK_UPTIME_RAW CLOCK_UPTIME_RAW
__BEGIN_DECLS
time_t time(time_t *), mktime(struct tm *), timegm(struct tm *);
clock_t clock(void);
double difftime(time_t, time_t);
struct tm *gmtime(const time_t *), *localtime(const time_t *), *gmtime_r(const time_t *, struct tm *), *localtime_r(const time_t *, struct tm *);
size_t strftime(char *__restrict, size_t, const char *__restrict, const struct tm *__restrict);
int nanosleep(const struct timespec *, struct timespec *), clock_gettime(clockid_t, struct timespec *);
uint64_t clock_gettime_nsec_np(clockid_t);
void tzset(void);
char *asctime(const struct tm *), *ctime(const time_t *), *asctime_r(const struct tm *__restrict, char *__restrict), *ctime_r(const time_t *, char *), *strptime(const char *__restrict, const char *__restrict, struct tm *__restrict);
int clock_getres(clockid_t, struct timespec *);
extern char *tzname[];
extern long timezone;
extern int daylight;
__END_DECLS
#endif
