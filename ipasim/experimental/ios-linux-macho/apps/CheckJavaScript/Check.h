#include <stdio.h>
#include <JavaScriptCore/JavaScriptCore.h>
extern int failures, checks;
#define CHECK(...) ((void)(checks++, (__VA_ARGS__) || (failures++, printf("FAILED %s:%d: %s\n", __FILE_NAME__, __LINE__, #__VA_ARGS__), 0)))
#include <time.h>
// Of this thread's own work, so that a busy machine does not count.
static inline double seconds(void) { struct timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return (double)t.tv_sec + (double)t.tv_nsec / 1e9; }
void check_c(void);
#ifdef __OBJC__
void check_values(void);
void check_exports(void);
void check_lifetimes(void);
BOOL gives(JSContext *context, NSString *script, NSString *text);
#endif
