#ifndef APX_TGMATH_H
#define APX_TGMATH_H
#include <math.h>
#define __APX_TG1(name, x) _Generic((x), float: name##f, default: name)(x)
#define __APX_TG2(name, x, y) _Generic((x) + (y), float: name##f, default: name)(x, y)
#define floor(x) __APX_TG1(floor, x)
#define ceil(x) __APX_TG1(ceil, x)
#define round(x) __APX_TG1(round, x)
#define trunc(x) __APX_TG1(trunc, x)
#define sqrt(x) __APX_TG1(sqrt, x)
#define fabs(x) __APX_TG1(fabs, x)
#define sin(x) __APX_TG1(sin, x)
#define cos(x) __APX_TG1(cos, x)
#define tan(x) __APX_TG1(tan, x)
#define exp(x) __APX_TG1(exp, x)
#define log(x) __APX_TG1(log, x)
#define pow(x, y) __APX_TG2(pow, x, y)
#define fmod(x, y) __APX_TG2(fmod, x, y)
#define atan2(x, y) __APX_TG2(atan2, x, y)
#define fmin(x, y) __APX_TG2(fmin, x, y)
#define fmax(x, y) __APX_TG2(fmax, x, y)
#endif
