#ifndef APX_MACH_O_GETSECT_H
#define APX_MACH_O_GETSECT_H
#include <sys/cdefs.h>
#include <mach-o/loader.h>
__BEGIN_DECLS
uint8_t *getsectiondata(const struct mach_header_64 *, const char *, const char *, unsigned long *), *getsegmentdata(const struct mach_header_64 *, const char *, unsigned long *);
char *getsectdata(const char *, const char *, unsigned long *);
__END_DECLS
#endif
