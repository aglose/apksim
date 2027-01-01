#ifndef APX_SYS_CLONEFILE_H
#define APX_SYS_CLONEFILE_H
#include <sys/cdefs.h>
#include <sys/types.h>
#define CLONE_NOFOLLOW 1
__BEGIN_DECLS
int clonefile(const char *, const char *, uint32_t);
__END_DECLS
#endif
