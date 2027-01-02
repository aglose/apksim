#ifndef APX_SYSLOG_H
#define APX_SYSLOG_H
#include <sys/cdefs.h>
#define LOG_EMERG 0
#define LOG_ALERT 1
#define LOG_CRIT 2
#define LOG_ERR 3
#define LOG_WARNING 4
#define LOG_NOTICE 5
#define LOG_INFO 6
#define LOG_DEBUG 7
#define LOG_PID 1
#define LOG_CONS 2
#define LOG_USER (1 << 3)
__BEGIN_DECLS
void syslog(int, const char *, ...) __attribute__((format(printf, 2, 3))), openlog(const char *, int, int), closelog(void);
int setlogmask(int);
__END_DECLS
#endif
