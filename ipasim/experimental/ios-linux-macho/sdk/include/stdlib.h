#ifndef APX_STDLIB_H
#define APX_STDLIB_H
#include <alloca.h>
#include <sys/cdefs.h>
#include <sys/types.h>
#define EXIT_SUCCESS 0
#define EXIT_FAILURE 1
#define RAND_MAX 0x7fffffff
typedef struct { int quot, rem; } div_t;
typedef struct { long quot, rem; } ldiv_t;
typedef struct { long long quot, rem; } lldiv_t;
#define MB_CUR_MAX __mb_cur_max
__BEGIN_DECLS
extern int __mb_cur_max;
long double strtold(const char *__restrict, char **__restrict);
void *malloc(size_t), *calloc(size_t, size_t), *realloc(void *, size_t), *reallocf(void *, size_t);
void free(void *);
void abort(void) __attribute__((noreturn)), exit(int) __attribute__((noreturn)), _Exit(int) __attribute__((noreturn));
int atexit(void (*)(void));
int atoi(const char *), abs(int), rand(void), rand_r(unsigned *);
long atol(const char *), labs(long), random(void);
long long atoll(const char *), llabs(long long);
double atof(const char *), strtod(const char *__restrict, char **__restrict), drand48(void);
float strtof(const char *__restrict, char **__restrict);
long strtol(const char *__restrict, char **__restrict, int);
unsigned long strtoul(const char *__restrict, char **__restrict, int);
long long strtoll(const char *__restrict, char **__restrict, int);
unsigned long long strtoull(const char *__restrict, char **__restrict, int);
void srand(unsigned), srandom(unsigned), srand48(long);
uint32_t arc4random(void), arc4random_uniform(uint32_t);
void arc4random_buf(void *, size_t);
void qsort(void *, size_t, size_t, int (*)(const void *, const void *));
void qsort_b(void *, size_t, size_t, int (^)(const void *, const void *));
void *bsearch(const void *, const void *, size_t, size_t, int (*)(const void *, const void *));
char *getenv(const char *), *realpath(const char *__restrict, char *__restrict), *mkdtemp(char *);
int setenv(const char *, const char *, int), unsetenv(const char *), mkstemp(char *);
div_t div(int, int);
ldiv_t ldiv(long, long);
void *valloc(size_t), *aligned_alloc(size_t, size_t), *bsearch_b(const void *, const void *, size_t, size_t, int (^)(const void *, const void *));
int posix_memalign(void **, size_t, size_t), system(const char *), mblen(const char *, size_t), mbtowc(wchar_t *__restrict, const char *__restrict, size_t), wctomb(char *, wchar_t), mkstemps(char *, int), getsubopt(char **, char *const *, char **), mergesort(void *, size_t, size_t, int (*)(const void *, const void *)), heapsort(void *, size_t, size_t, int (*)(const void *, const void *));
size_t mbstowcs(wchar_t *__restrict, const char *__restrict, size_t), wcstombs(char *__restrict, const wchar_t *__restrict, size_t);
long lrand48(void), nrand48(unsigned short *);
double erand48(unsigned short *);
char *initstate(unsigned, char *, size_t), *setstate(const char *);
void qsort_r(void *, size_t, size_t, void *, int (*)(void *, const void *, const void *));
lldiv_t lldiv(long long, long long);
const char *getprogname(void);
void setprogname(const char *);
__END_DECLS
#endif
