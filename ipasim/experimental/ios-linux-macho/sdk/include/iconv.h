#ifndef APX_ICONV_H
#define APX_ICONV_H
#include <sys/cdefs.h>
#include <sys/types.h>
typedef void *iconv_t;
__BEGIN_DECLS
iconv_t iconv_open(const char *, const char *);
size_t iconv(iconv_t, char **__restrict, size_t *__restrict, char **__restrict, size_t *__restrict);
int iconv_close(iconv_t);
__END_DECLS
#endif
