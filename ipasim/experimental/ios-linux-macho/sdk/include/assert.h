#ifndef APX_ASSERT_H
#define APX_ASSERT_H
#include <sys/cdefs.h>
__BEGIN_DECLS
void __assert_rtn(const char *, const char *, int, const char *) __attribute__((noreturn));
__END_DECLS
#ifdef NDEBUG
#define assert(e) ((void)0)
#else
#define assert(e) (__builtin_expect(!(e), 0) ? __assert_rtn(__func__, __FILE__, __LINE__, #e) : (void)0)
#endif
#ifndef __cplusplus
#define static_assert _Static_assert
#endif
#endif
