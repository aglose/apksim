#ifndef APX_SYS_IOCTL_H
#define APX_SYS_IOCTL_H
#include <sys/cdefs.h>
#define FIONREAD 0x4004667fUL
#define FIONBIO 0x8004667eUL
__BEGIN_DECLS
int ioctl(int, unsigned long, ...);
__END_DECLS
#endif
