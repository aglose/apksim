#ifndef APX_SYS_UIO_H
#define APX_SYS_UIO_H
#include <sys/cdefs.h>
#include <sys/types.h>
struct iovec { void *iov_base; size_t iov_len; };
struct sf_hdtr { struct iovec *headers; int hdr_cnt; struct iovec *trailers; int trl_cnt; };
__BEGIN_DECLS
ssize_t readv(int, const struct iovec *, int), writev(int, const struct iovec *, int);
int sendfile(int, int, off_t, off_t *, struct sf_hdtr *, int);
__END_DECLS
#endif
