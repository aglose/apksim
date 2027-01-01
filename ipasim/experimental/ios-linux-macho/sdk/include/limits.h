// Clang's own has the C types' limits; this adds POSIX's.
#if __has_include_next(<limits.h>)  // clang's own, which may also be what includes this one
#include_next <limits.h>
#endif
#ifndef APX_LIMITS_H
#define APX_LIMITS_H
#include <sys/syslimits.h>
#undef MB_LEN_MAX
#define MB_LEN_MAX 6
#define SSIZE_MAX LONG_MAX
#define SIZE_T_MAX ULONG_MAX
#define UQUAD_MAX ULLONG_MAX
#define QUAD_MAX LLONG_MAX
#define PTHREAD_KEYS_MAX 512
#define PTHREAD_STACK_MIN 16384
#endif
