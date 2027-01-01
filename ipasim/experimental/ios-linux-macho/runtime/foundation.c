// What Foundation asks of the file system beyond the libc shims.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <sys/xattr.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include "host.h"

// Resolved by name, as all apx_ functions are; build.py reads them here.
// SYMBOLS-BEGIN
// X(apx_set_mtime) X(apx_set_birth) X(apx_birth) X(apx_set_file_flags) X(apx_file_flags) X(apx_disk_space) X(apx_loop_observe) X(apx_loop_main_blocks) X(apx_run_loop_pass)
// X(apx_run_loop_wakes) X(apx_run_loop_since)
// SYMBOLS-END

// Both return 0, or -1 with errno set.
int apx_set_mtime(const char *path, double seconds) {
  struct timespec t[2] = {{0, UTIME_OMIT}, {(time_t)floor(seconds), (long)((seconds - floor(seconds)) * 1e9)}};
  return utimensat(AT_FDCWD, path, t, 0);
}
// Linux has no call that sets when a file was created: an attribute of the file remembers it. False when none was set.
#define BIRTH "user.apksim.birth"
int apx_set_birth(const char *path, double seconds) { return setxattr(path, BIRTH, &seconds, sizeof seconds, 0); }
bool apx_birth(const char *path, double *seconds) { return lgetxattr(path, BIRTH, seconds, sizeof *seconds) == sizeof *seconds; }
// The same for what the Mac's chflags sets: bit 0 for a file that is not to be changed, 1 for one that may only grow.
#define FLAGS "user.apksim.flags"
int apx_set_file_flags(const char *path, unsigned flags) { return flags ? setxattr(path, FLAGS, &flags, sizeof flags, 0) : removexattr(path, FLAGS); }
unsigned apx_file_flags(const char *path) {
  unsigned flags;
  return lgetxattr(path, FLAGS, &flags, sizeof flags) == sizeof flags ? flags : 0;
}
bool apx_locked(int dir, const char *path, bool grows) {
  char at[PATH_MAX];
  if (!path) return false;
  if (dir >= 0 && *path != '/') {
    if (snprintf(at, sizeof at, "/proc/self/fd/%d/%s", dir, path) >= (int)sizeof at) return false;
    path = at;
  }
  int before = errno;
  unsigned flags = apx_file_flags(path);
  errno = before;
  if (!(flags & 1) && (grows || !(flags & 2))) return false;
  errno = EPERM;
  return true;
}
int apx_disk_space(const char *path, uint64_t out[4]) {
  struct statvfs s;
  if (statvfs(path, &s)) return -1;
  out[0] = (uint64_t)s.f_blocks * s.f_frsize;
  out[1] = (uint64_t)s.f_bavail * s.f_frsize;
  out[2] = s.f_files;
  out[3] = s.f_ffree;
  return 0;
}
