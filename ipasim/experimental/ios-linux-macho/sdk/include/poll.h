#ifndef APX_POLL_H
#define APX_POLL_H
#include <sys/cdefs.h>
#define POLLIN 0x1
#define POLLPRI 0x2
#define POLLOUT 0x4
#define POLLERR 0x8
#define POLLHUP 0x10
#define POLLNVAL 0x20
#define POLLRDNORM 0x40
#define POLLWRNORM POLLOUT
struct pollfd { int fd; short events, revents; };
typedef unsigned int nfds_t;
__BEGIN_DECLS
int poll(struct pollfd *, nfds_t, int);
__END_DECLS
#endif
