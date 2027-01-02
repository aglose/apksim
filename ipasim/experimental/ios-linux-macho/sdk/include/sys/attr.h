#ifndef APX_SYS_ATTR_H
#define APX_SYS_ATTR_H
#include <sys/cdefs.h>
#include <sys/types.h>
// getattrlist(2). Of the attributes, only the identifier of the volume can be asked for here.
typedef uint32_t attrgroup_t;
struct attrlist {
  uint16_t bitmapcount, reserved;
  attrgroup_t commonattr, volattr, dirattr, fileattr, forkattr;
};
#define ATTR_BIT_MAP_COUNT 5
#define ATTR_VOL_INFO 0x80000000
#define ATTR_VOL_UUID 0x00040000
__BEGIN_DECLS
int getattrlist(const char *, void *, void *, size_t, unsigned), fgetattrlist(int, void *, void *, size_t, unsigned);
__END_DECLS
#endif
