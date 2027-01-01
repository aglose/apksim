#ifndef APX_MACH_O_LDSYMS_H
#define APX_MACH_O_LDSYMS_H
#include <sys/cdefs.h>
#include <mach-o/loader.h>
__BEGIN_DECLS
extern const struct mach_header_64 _mh_execute_header, _mh_dylib_header;
__END_DECLS
#endif
