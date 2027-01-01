#ifndef APX_MATH_H
#define APX_MATH_H
#include <sys/cdefs.h>
#define M_E 2.71828182845904523536
#define M_LN2 0.693147180559945309417
#define M_LN10 2.30258509299404568402
#define M_PI 3.14159265358979323846
#define M_PI_2 1.57079632679489661923
#define M_PI_4 0.785398163397448309616
#define M_1_PI 0.318309886183790671538
#define M_SQRT2 1.41421356237309504880
#define M_SQRT1_2 0.707106781186547524401
#define HUGE_VAL __builtin_huge_val()
#define HUGE_VALF __builtin_huge_valf()
#define HUGE 0x1.fffffep+127f
#define INFINITY __builtin_inff()
#define NAN __builtin_nanf("")
#ifndef __cplusplus  // functions there, from <cmath>
#define isnan(x) __builtin_isnan(x)
#define isinf(x) __builtin_isinf(x)
#define isfinite(x) __builtin_isfinite(x)
#define signbit(x) __builtin_signbit(x)
#endif
#define HUGE_VALL __builtin_huge_vall()
#define FP_ILOGB0 (-2147483647 - 1)
#define FP_ILOGBNAN (-2147483647 - 1)
#define MATH_ERRNO 1
#define MATH_ERREXCEPT 2
#define math_errhandling 2
typedef float float_t;
typedef double double_t;
#define M_LOG2E 1.44269504088896340736
#define M_LOG10E 0.434294481903251827651
#define M_2_PI 0.636619772367581343076
#define M_2_SQRTPI 1.12837916709551257390
#define MAXFLOAT 0x1.fffffep+127f
#define FP_NAN 1
#define FP_INFINITE 2
#define FP_ZERO 3
#define FP_NORMAL 4
#define FP_SUBNORMAL 5
#ifndef __cplusplus
#define fpclassify(x) __builtin_fpclassify(FP_NAN, FP_INFINITE, FP_NORMAL, FP_SUBNORMAL, FP_ZERO, x)
#define isnormal(x) __builtin_isnormal(x)
#define isgreater(x, y) __builtin_isgreater(x, y)
#define isless(x, y) __builtin_isless(x, y)
#define isgreaterequal(x, y) __builtin_isgreaterequal(x, y)
#define islessequal(x, y) __builtin_islessequal(x, y)
#define islessgreater(x, y) __builtin_islessgreater(x, y)
#define isunordered(x, y) __builtin_isunordered(x, y)
#endif
__BEGIN_DECLS
double acos(double); float acosf(float);
double asin(double); float asinf(float);
double atan(double); float atanf(float);
double cos(double); float cosf(float);
double sin(double); float sinf(float);
double tan(double); float tanf(float);
double acosh(double); float acoshf(float);
double asinh(double); float asinhf(float);
double atanh(double); float atanhf(float);
double cosh(double); float coshf(float);
double sinh(double); float sinhf(float);
double tanh(double); float tanhf(float);
double exp(double); float expf(float);
double exp2(double); float exp2f(float);
double expm1(double); float expm1f(float);
double log(double); float logf(float);
double log10(double); float log10f(float);
double log2(double); float log2f(float);
double log1p(double); float log1pf(float);
double logb(double); float logbf(float);
double cbrt(double); float cbrtf(float);
double fabs(double); float fabsf(float);
double sqrt(double); float sqrtf(float);
double erf(double); float erff(float);
double erfc(double); float erfcf(float);
double lgamma(double); float lgammaf(float);
double tgamma(double); float tgammaf(float);
double ceil(double); float ceilf(float);
double floor(double); float floorf(float);
double nearbyint(double); float nearbyintf(float);
double rint(double); float rintf(float);
double round(double); float roundf(float);
double trunc(double); float truncf(float);
double atan2(double, double); float atan2f(float, float);
double pow(double, double); float powf(float, float);
double hypot(double, double); float hypotf(float, float);
double fmod(double, double); float fmodf(float, float);
double remainder(double, double); float remainderf(float, float);
double copysign(double, double); float copysignf(float, float);
double fdim(double, double); float fdimf(float, float);
double fmax(double, double); float fmaxf(float, float);
double fmin(double, double); float fminf(float, float);
double nextafter(double, double); float nextafterf(float, float);
double fma(double, double, double); float fmaf(float, float, float);
double modf(double, double *); float modff(float, float *);
double frexp(double, int *); float frexpf(float, int *);
double ldexp(double, int); float ldexpf(float, int);
double scalbn(double, int); float scalbnf(float, int);
long lround(double), lrint(double), lroundf(float), lrintf(float);
long long llround(double), llrint(double), llroundf(float), llrintf(float);
struct __double2 { double __sinval, __cosval; };
struct __double2 __sincos_stret(double), __sincospi_stret(double);
double lgamma_r(double, int *), __sinpi(double), __cospi(double), __tanpi(double), __exp10(double), remquo(double, double, int *);
float lgammaf_r(float, int *), __sinpif(float), __cospif(float), __tanpif(float), __exp10f(float), remquof(float, float, int *);
int ilogb(double), ilogbf(float);
double j0(double), j1(double), jn(int, double), y0(double), y1(double), yn(int, double);
long double fabsl(long double), sqrtl(long double), floorl(long double), ceill(long double), roundl(long double), powl(long double, long double), fmodl(long double, long double), fminl(long double, long double), fmaxl(long double, long double), logl(long double), expl(long double);
long double acosl(long double), asinl(long double), atanl(long double), cosl(long double), sinl(long double), tanl(long double), acoshl(long double), asinhl(long double), atanhl(long double), coshl(long double), sinhl(long double), tanhl(long double), exp2l(long double), expm1l(long double), log10l(long double), log2l(long double), log1pl(long double), logbl(long double), cbrtl(long double), erfl(long double), erfcl(long double), lgammal(long double), tgammal(long double), nearbyintl(long double), rintl(long double), truncl(long double);
long double atan2l(long double, long double), hypotl(long double, long double), remainderl(long double, long double), copysignl(long double, long double), fdiml(long double, long double), nextafterl(long double, long double);
long double fmal(long double, long double, long double), modfl(long double, long double *), frexpl(long double, int *), ldexpl(long double, int), scalbnl(long double, int);
long double scalblnl(long double, long), nexttowardl(long double, long double), remquol(long double, long double, int *), nanl(const char *);
double scalbln(double, long), nexttoward(double, long double), nan(const char *);
float scalblnf(float, long), nexttowardf(float, long double), nanf(const char *);
int ilogbl(long double);
long lroundl(long double), lrintl(long double);
long long llroundl(long double), llrintl(long double);
__END_DECLS
#endif
