#ifndef APX_COMPLEX_H
#define APX_COMPLEX_H
#include <sys/cdefs.h>
#define complex _Complex
#define _Complex_I (__extension__ 1.0iF)
#define I _Complex_I
#define CMPLX(x, y) __builtin_complex((double)(x), (double)(y))
#define CMPLXF(x, y) __builtin_complex((float)(x), (float)(y))
__BEGIN_DECLS
#define APX_COMPLEX(name) double _Complex c##name(double _Complex); float _Complex c##name##f(float _Complex);
APX_COMPLEX(exp) APX_COMPLEX(log) APX_COMPLEX(sqrt) APX_COMPLEX(sin) APX_COMPLEX(cos) APX_COMPLEX(tan) APX_COMPLEX(sinh)
APX_COMPLEX(cosh) APX_COMPLEX(tanh)
#undef APX_COMPLEX
double cabs(double _Complex);
float cabsf(float _Complex);
double carg(double _Complex);
float cargf(float _Complex);
double creal(double _Complex);
float crealf(float _Complex);
double cimag(double _Complex);
float cimagf(float _Complex);
double _Complex conj(double _Complex);
float _Complex conjf(float _Complex);
double _Complex cpow(double _Complex, double _Complex);
float _Complex cpowf(float _Complex, float _Complex);
__END_DECLS
#endif
