#ifndef APX_SYS_PARAM_H
#define APX_SYS_PARAM_H
#include <limits.h>
#include <sys/cdefs.h>
#include <sys/types.h>
#define MAXPATHLEN PATH_MAX
#ifndef MIN
#define MIN(a, b) (((a) < (b)) ? (a) : (b))
#define MAX(a, b) (((a) > (b)) ? (a) : (b))
#endif
#define howmany(x, y) (((x) + (y) - 1) / (y))
#define roundup(x, y) (howmany(x, y) * (y))
#endif
