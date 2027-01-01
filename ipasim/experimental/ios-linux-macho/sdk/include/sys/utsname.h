#ifndef APX_SYS_UTSNAME_H
#define APX_SYS_UTSNAME_H
#include <sys/cdefs.h>
struct utsname { char sysname[256], nodename[256], release[256], version[256], machine[256]; };
__BEGIN_DECLS
int uname(struct utsname *);
__END_DECLS
#endif
