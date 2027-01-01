#ifndef APX_SYS_MOUNT_H
#define APX_SYS_MOUNT_H
#include <sys/cdefs.h>
#include <sys/types.h>
typedef struct { int32_t val[2]; } fsid_t;
struct statfs {
  uint32_t f_bsize; int32_t f_iosize; uint64_t f_blocks, f_bfree, f_bavail, f_files, f_ffree; fsid_t f_fsid; uid_t f_owner; uint32_t f_type, f_flags, f_fssubtype;
  char f_fstypename[16], f_mntonname[1024], f_mntfromname[1024]; uint32_t f_flags_ext, f_reserved[7];
};
#define MNT_WAIT 1
#define MNT_NOWAIT 2
#define MNT_RDONLY 0x1
__BEGIN_DECLS
int statfs(const char *, struct statfs *), fstatfs(int, struct statfs *), getmntinfo(struct statfs **, int), getfsstat(struct statfs *, int bytes, int);
__END_DECLS
#endif
