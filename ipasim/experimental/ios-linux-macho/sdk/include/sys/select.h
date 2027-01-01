#ifndef APX_SYS_SELECT_H
#define APX_SYS_SELECT_H
#include <string.h>
#include <sys/cdefs.h>
#include <sys/time.h>
#include <sys/types.h>
#include <time.h>
#ifndef FD_SETSIZE
#define FD_SETSIZE 1024
#endif
#define NFDBITS 32
typedef int32_t fd_mask;
typedef struct fd_set { int32_t fds_bits[(FD_SETSIZE + 31) / 32]; } fd_set;
#define FD_SET(n, p) ((void)((p)->fds_bits[(unsigned long)(n) / 32] |= (int32_t)(1u << ((unsigned long)(n) % 32))))
#define FD_CLR(n, p) ((void)((p)->fds_bits[(unsigned long)(n) / 32] &= ~(int32_t)(1u << ((unsigned long)(n) % 32))))
#define FD_ISSET(n, p) (((p)->fds_bits[(unsigned long)(n) / 32] >> ((unsigned long)(n) % 32)) & 1)
#define FD_ZERO(p) memset((p), 0, sizeof *(p))
#define FD_COPY(f, t) memcpy((t), (f), sizeof *(f))
__BEGIN_DECLS
int select(int, fd_set *, fd_set *, fd_set *, struct timeval *);
int pselect(int, fd_set *, fd_set *, fd_set *, const struct timespec *, const uint32_t *);
__END_DECLS
#endif
