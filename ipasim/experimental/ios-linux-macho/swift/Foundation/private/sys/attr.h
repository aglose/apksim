// The part of getattrlist(2) that swift-foundation uses, for a file's full path, type and mode. Support.m has the functions.
#pragma once
#include <stdint.h>
#include <sys/types.h>
#include <limits.h>

typedef u_int32_t attrgroup_t;
typedef u_int32_t fsobj_type_t;
struct attrlist {
  u_short bitmapcount;
  u_int16_t reserved;
  attrgroup_t commonattr, volattr, dirattr, fileattr, forkattr;
};
typedef struct attrreference {
  int32_t attr_dataoffset;
  u_int32_t attr_length;
} attrreference_t;
#define ATTR_BIT_MAP_COUNT 5
#define ATTR_CMN_OBJTYPE 0x00000008
#define ATTR_CMN_ACCESSMASK 0x00020000
#define ATTR_CMN_FULLPATH 0x08000000
#define ATTR_FILE_LINKCOUNT 0x00000001u
#define FSOPT_NOFOLLOW 0x00000001
int getattrlist(const char *path, void *list, void *buffer, size_t size, u_int32_t options) __asm("__apx_getattrlist");
int fgetattrlist(int fd, void *list, void *buffer, size_t size, u_int32_t options) __asm("__apx_fgetattrlist");
