#ifndef APX_SYS_XATTR_H
#define APX_SYS_XATTR_H
#include <sys/cdefs.h>
#include <sys/types.h>
#define XATTR_NOFOLLOW 1
#define XATTR_CREATE 2
#define XATTR_REPLACE 4
__BEGIN_DECLS
ssize_t getxattr(const char *, const char *, void *, size_t, uint32_t position, int), fgetxattr(int, const char *, void *, size_t, uint32_t position, int), listxattr(const char *, char *, size_t, int), flistxattr(int, char *, size_t, int);
int setxattr(const char *, const char *, const void *, size_t, uint32_t position, int), fsetxattr(int, const char *, const void *, size_t, uint32_t position, int), removexattr(const char *, const char *, int), fremovexattr(int, const char *, int);
__END_DECLS
#endif
