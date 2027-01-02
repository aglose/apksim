// Bionic's system calls whose structs or numbers are Linux's (macOS only: on Linux the host's are the same). By name
// they reached macOS's, which wrote its own larger structs over the caller's (a statfs is 2168 bytes there, 120 here; a
// utsname 1280 against 390) or took Linux's flags, signal and resource numbers for others.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/xattr.h>
#include <unistd.h>

#include "elfloader.h"

// A failed host call's errno, also where Android code keeps a pointer to it (bionic.c's set_errno).
static int result(int r) {
  if (r < 0) bionic_set_errno(errno);
  return r;
}
static int fail(int host_errno) {
  bionic_set_errno(host_errno);
  return -1;
}

// ---------------------------------------------------------------- uname
typedef struct { char sysname[65], nodename[65], release[65], version[65], machine[65], domainname[65]; } AUtsname;
// As `adb shell uname -a` answers (AdbShell).
static int s_uname(AUtsname *u) {
  memset(u, 0, sizeof *u);
  strlcpy(u->sysname, "Linux", sizeof u->sysname);
  strlcpy(u->nodename, "localhost", sizeof u->nodename);
  strlcpy(u->release, "6.6.0-apksim", sizeof u->release);
  strlcpy(u->version, "#1 SMP PREEMPT", sizeof u->version);
  strlcpy(u->machine, "aarch64", sizeof u->machine);
  strlcpy(u->domainname, "(none)", sizeof u->domainname);
  return 0;
}

// ---------------------------------------------------------------- statfs, statvfs
typedef struct {
  uint64_t type, bsize, blocks, bfree, bavail, files, ffree;
  int32_t fsid[2];
  uint64_t namelen, frsize, flags, spare[4];
} AStatfs;
typedef struct { uint64_t bsize, frsize, blocks, bfree, bavail, files, ffree, favail, fsid, flag, namemax; uint32_t reserved[6]; } AStatvfs;
_Static_assert(sizeof(AStatfs) == 120 && sizeof(AStatvfs) == 112, "bionic's layouts on arm64");

static uint64_t mount_flags(const struct statfs *h) {
  return (h->f_flags & MNT_RDONLY ? 1 : 0) | (h->f_flags & MNT_NOSUID ? 2 : 0) | (h->f_flags & MNT_NODEV ? 4 : 0) |
         (h->f_flags & MNT_NOEXEC ? 8 : 0);
}
static int to_statfs(int r, const struct statfs *h, AStatfs *a) {
  if (r) return result(r);
  *a = (AStatfs){.type = 0xEF53 /* ext4 */, .bsize = h->f_bsize, .blocks = h->f_blocks, .bfree = h->f_bfree, .bavail = h->f_bavail,
                 .files = h->f_files, .ffree = h->f_ffree, .fsid = {h->f_fsid.val[0], h->f_fsid.val[1]}, .namelen = 255,
                 .frsize = h->f_bsize, .flags = mount_flags(h) | 0x20 /* ST_VALID */};
  return 0;
}
// From statfs, whose counts are 64-bit (macOS's statvfs has 32-bit ones).
static int to_statvfs(int r, const struct statfs *h, AStatvfs *a) {
  if (r) return result(r);
  uint64_t fsid;
  memcpy(&fsid, &h->f_fsid, sizeof fsid);
  *a = (AStatvfs){.bsize = h->f_bsize, .frsize = h->f_bsize, .blocks = h->f_blocks, .bfree = h->f_bfree, .bavail = h->f_bavail,
                  .files = h->f_files, .ffree = h->f_ffree, .favail = h->f_ffree, .fsid = fsid, .flag = mount_flags(h), .namemax = 255};
  return 0;
}
// statfs() here goes through devicepaths.c, as every file call of this library does.
static int s_statfs(const char *p, AStatfs *a) { struct statfs h; return to_statfs(statfs(p, &h), &h, a); }
static int s_fstatfs(int fd, AStatfs *a) { struct statfs h; return to_statfs(fstatfs(fd, &h), &h, a); }
static int s_statvfs(const char *p, AStatvfs *a) { struct statfs h; return to_statvfs(statfs(p, &h), &h, a); }
static int s_fstatvfs(int fd, AStatvfs *a) { struct statfs h; return to_statvfs(fstatfs(fd, &h), &h, a); }

// ---------------------------------------------------------------- extended attributes
// macOS's calls have more arguments, other flags and ENOATTR. An app's own are the "user." ones of files and folders,
// kept by that name on the host's file, as Java's are (dev.apksim.FileAttributes, whose rules these are); the host's
// others (com.apple.quarantine) are not listed, nor apksim's own (MediaStoreProvider.markPushed): not there for the app.
#define APKSIMS "user.apksim."
enum { A_XATTR_CREATE = 1, A_XATTR_REPLACE = 2, A_XATTR_SIZE_MAX = 65536 };
enum { GET, REMOVE, SET };
typedef struct { const char *path; int fd, options; } File;  // path, or fd when there is none

static ssize_t attr_result(ssize_t r) {
  if (r < 0) bionic_set_errno(errno == ENOATTR ? ENODATA : errno == ENOTSUP ? EOPNOTSUPP : errno);
  return r;
}
// 0 when the app may have an attribute of that name on that file; else as the kernel refuses (-1, errno).
static int attr_refused(File f, const char *name, int write) {  // GET, or a REMOVE or SET
  size_t n = strlen(name);
  if (!n || n > 255) return fail(ERANGE);
  struct stat s;
  if (f.path ? f.options & XATTR_NOFOLLOW ? lstat(f.path, &s) : stat(f.path, &s) : fstat(f.fd, &s)) return result(-1);
  if (!strncmp(name, "security.", 9)) return fail(!write ? ENODATA : strcmp(name + 9, "selinux") ? EPERM : EACCES);
  if (!strncmp(name, "trusted.", 8)) return fail(write ? EPERM : ENODATA);
  if (strncmp(name, "user.", 5)) return fail(EOPNOTSUPP);
  if (!S_ISREG(s.st_mode) && !S_ISDIR(s.st_mode)) return fail(write ? EPERM : ENODATA);
  if (!strncmp(name, APKSIMS, sizeof APKSIMS - 1)) return fail(write == SET ? EPERM : ENODATA);
  return name[5] ? 0 : fail(EINVAL);
}
static ssize_t attr_get(File f, const char *name, void *v, size_t n) {
  if (attr_refused(f, name, GET)) return -1;
  if (!n) v = NULL;
  return attr_result(f.path ? getxattr(f.path, name, v, n, 0, f.options) : fgetxattr(f.fd, name, v, n, 0, 0));
}
static int attr_set(File f, const char *name, const void *v, size_t n, int flags) {
  if (flags & ~(A_XATTR_CREATE | A_XATTR_REPLACE)) return fail(EINVAL);
  if (n > A_XATTR_SIZE_MAX) return fail(E2BIG);
  if (attr_refused(f, name, SET)) return -1;
  int options = f.options | (flags & A_XATTR_CREATE ? XATTR_CREATE : 0);
  if (flags & A_XATTR_REPLACE) {
    // Both flags: there is no such file, as on Linux (macOS refuses them together).
    if (flags & A_XATTR_CREATE) return attr_get(f, name, NULL, 0) < 0 ? -1 : fail(EEXIST);
    options |= XATTR_REPLACE;
  }
  return (int)attr_result(f.path ? setxattr(f.path, name, v, n, 0, options) : fsetxattr(f.fd, name, v, n, 0, options));
}
static int attr_remove(File f, const char *name) {
  if (attr_refused(f, name, REMOVE)) return -1;
  return (int)attr_result(f.path ? removexattr(f.path, name, f.options) : fremovexattr(f.fd, name, 0));
}
static ssize_t attr_list(File f, char *out, size_t n) {
  for (;;) {
    ssize_t size = f.path ? listxattr(f.path, NULL, 0, f.options) : flistxattr(f.fd, NULL, 0, 0);
    if (size <= 0) return attr_result(size);
    char *all = malloc((size_t)size);
    if (!all) return fail(ENOMEM);
    ssize_t got = f.path ? listxattr(f.path, all, (size_t)size, f.options) : flistxattr(f.fd, all, (size_t)size, 0);
    if (got < 0) {
      int e = errno;
      free(all);
      if (e == ERANGE) continue;  // one was added meanwhile
      errno = e;
      return attr_result(-1);
    }
    size_t used = 0;
    for (char *s = all; s < all + got;) {
      size_t len = strlen(s) + 1;
      if (!strncmp(s, "user.", 5) && strncmp(s, APKSIMS, sizeof APKSIMS - 1)) memmove(all + used, s, len), used += len;
      s += len;
    }
    int fits = !n || used <= n;
    if (n && fits) memcpy(out, all, used);
    free(all);
    return fits ? (ssize_t)used : fail(ERANGE);
  }
}
#define BY_PATH(p) ((File){p, -1, 0})
#define BY_LINK(p) ((File){p, -1, XATTR_NOFOLLOW})
#define BY_FD(fd) ((File){NULL, fd, 0})
static ssize_t s_getxattr(const char *p, const char *k, void *v, size_t n) { return attr_get(BY_PATH(p), k, v, n); }
static ssize_t s_lgetxattr(const char *p, const char *k, void *v, size_t n) { return attr_get(BY_LINK(p), k, v, n); }
static ssize_t s_fgetxattr(int fd, const char *k, void *v, size_t n) { return attr_get(BY_FD(fd), k, v, n); }
static int s_setxattr(const char *p, const char *k, const void *v, size_t n, int f) { return attr_set(BY_PATH(p), k, v, n, f); }
static int s_lsetxattr(const char *p, const char *k, const void *v, size_t n, int f) { return attr_set(BY_LINK(p), k, v, n, f); }
static int s_fsetxattr(int fd, const char *k, const void *v, size_t n, int f) { return attr_set(BY_FD(fd), k, v, n, f); }
static int s_removexattr(const char *p, const char *k) { return attr_remove(BY_PATH(p), k); }
static int s_lremovexattr(const char *p, const char *k) { return attr_remove(BY_LINK(p), k); }
static int s_fremovexattr(int fd, const char *k) { return attr_remove(BY_FD(fd), k); }
static ssize_t s_listxattr(const char *p, char *o, size_t n) { return attr_list(BY_PATH(p), o, n); }
static ssize_t s_llistxattr(const char *p, char *o, size_t n) { return attr_list(BY_LINK(p), o, n); }
static ssize_t s_flistxattr(int fd, char *o, size_t n) { return attr_list(BY_FD(fd), o, n); }

// ---------------------------------------------------------------- times
typedef struct { int64_t sec, usec; } ATimeval;  // macOS's tv_usec is an int: the rest of Android's long stayed garbage
static int s_gettimeofday(ATimeval *t, void *zone) {
  struct timeval h;
  int r = gettimeofday(&h, zone);
  if (!r && t) *t = (ATimeval){h.tv_sec, h.tv_usec};
  return result(r);
}
typedef struct { ATimeval utime, stime; int64_t rest[14]; } ARusage;
static int s_getrusage(int who, ARusage *a) {
  struct rusage h;
  if (getrusage(who == 1 /* RUSAGE_THREAD */ ? RUSAGE_SELF : who, &h)) return result(-1);
  a->utime = (ATimeval){h.ru_utime.tv_sec, h.ru_utime.tv_usec};
  a->stime = (ATimeval){h.ru_stime.tv_sec, h.ru_stime.tv_usec};
  memcpy(a->rest, &h.ru_maxrss, sizeof a->rest);  // the same fourteen longs in the same order
  a->rest[0] /= 1024;                             // ru_maxrss: bytes on macOS, kB on Linux
  return 0;
}

// ---------------------------------------------------------------- resource limits
static int resource_a2d(int r) {
  static const signed char map[] = {RLIMIT_CPU, RLIMIT_FSIZE, RLIMIT_DATA, RLIMIT_STACK, RLIMIT_CORE,
                                    RLIMIT_RSS, RLIMIT_NPROC, RLIMIT_NOFILE, RLIMIT_MEMLOCK, RLIMIT_AS};
  return r >= 0 && r < (int)sizeof map ? map[r] : -1;
}
typedef struct { uint64_t cur, max; } ARlimit;
#define A_INFINITY (~0ULL)
static uint64_t limit_d2a(rlim_t v) { return v == RLIM_INFINITY ? A_INFINITY : v; }
static rlim_t limit_a2d(uint64_t v) { return v >= RLIM_INFINITY ? RLIM_INFINITY : v; }
static int read_limit(int resource, ARlimit *a) {
  if (resource < 0 || resource > 15) return fail(EINVAL);
  int r = resource_a2d(resource);
  struct rlimit h = {RLIM_INFINITY, RLIM_INFINITY};  // Linux's others (locks, signals, priorities): no limit
  if (r >= 0 && getrlimit(r, &h)) return result(-1);
  *a = (ARlimit){limit_d2a(h.rlim_cur), limit_d2a(h.rlim_max)};
  return 0;
}
static int copy_limit(ARlimit *a, ARlimit out) {
  // Copy through the kernel. A bad guest pointer must not fault the JVM.
  if (mach_vm_write(mach_task_self(), (mach_vm_address_t)a, (vm_offset_t)&out, sizeof out)) return fail(EFAULT);
  return 0;
}
static int s_getrlimit(int resource, ARlimit *a) {
  ARlimit out;
  return read_limit(resource, &out) ? -1 : copy_limit(a, out);
}
static int apply_limit(int resource, const ARlimit *a) {
  int r = resource_a2d(resource);
  if (r < 0) return 0;
  struct rlimit h = {limit_a2d(a->cur), limit_a2d(a->max)};
  if (!setrlimit(r, &h)) return 0;
  // macOS refuses more files than this, also where it reports no hard limit, which an app then asks for.
  int files = 0;
  size_t size = sizeof files;
  if (r == RLIMIT_NOFILE && errno == EINVAL && !sysctlbyname("kern.maxfilesperproc", &files, &size, NULL, 0) && h.rlim_cur > (rlim_t)files) {
    h.rlim_cur = (rlim_t)files;
    return result(setrlimit(r, &h));
  }
  return result(-1);
}
static int s_prlimit(int pid, int resource, const ARlimit *set, ARlimit *old) {
  if (pid && pid != getpid()) return fail(EPERM);
  if (resource < 0 || resource > 15) return fail(EINVAL);
  // Snapshot the input before returning the old limits. The two pointers can alias.
  ARlimit in;
  mach_vm_size_t got;
  if (set && (mach_vm_read_overwrite(mach_task_self(), (mach_vm_address_t)set, sizeof in,
                                      (mach_vm_address_t)&in, &got) || got != sizeof in)) return fail(EFAULT);
  if (set && in.cur > in.max) return fail(EINVAL);
  // Linux copies out the saved pair only after a successful update, even for aliasing pointers.
  ARlimit out;
  if (old && read_limit(resource, &out)) return -1;
  if (set && apply_limit(resource, &in)) return -1;
  return old ? copy_limit(old, out) : 0;
}
static int s_setrlimit(int resource, const ARlimit *a) {
  if (resource < 0 || resource > 15) return fail(EINVAL);
  if (!a) return fail(EFAULT);
  return s_prlimit(0, resource, a, NULL);
}

// ---------------------------------------------------------------- files
// Keep the Android errno in sync for plain path calls as for their *at counterparts.
// Call the original entry points so the Mac's device-path interposers still see them.
static int s_mkdir(const char *p, unsigned mode) { return result(mkdir(p, (mode_t)mode)); }
static int s_rmdir(const char *p) { return result(rmdir(p)); }
static int s_unlink(const char *p) { return result(unlink(p)); }
static int s_rename(const char *p, const char *q) { return result(rename(p, q)); }
static int s_link(const char *p, const char *q) { return result(link(p, q)); }
static int s_symlink(const char *target, const char *p) { return result(symlink(target, p)); }
static ssize_t s_readlink(const char *p, char *b, size_t n) {
  ssize_t r = readlink(p, b, n);
  if (r < 0) bionic_set_errno(errno);
  return r;
}
static int at_fd(int fd) { return fd == -100 ? AT_FDCWD : fd; }
static int at_flags(int a) {
  return (a & 0x100 ? AT_SYMLINK_NOFOLLOW : 0) | (a & 0x400 ? AT_SYMLINK_FOLLOW : 0);
}
static int s_unlinkat(int fd, const char *p, int flags) {
  if (flags & ~0x200) return fail(EINVAL);
  return result(unlinkat(at_fd(fd), p, flags ? AT_REMOVEDIR : 0));
}
static int s_mkdirat(int fd, const char *p, mode_t mode) { return result(mkdirat(at_fd(fd), p, mode)); }
static int s_faccessat(int fd, const char *p, int mode, int flags) {
  return result(faccessat(at_fd(fd), p, mode, at_flags(flags) | (flags & 0x200 ? AT_EACCESS : 0)));
}
static int s_fchmodat(int fd, const char *p, mode_t mode, int flags) { return result(fchmodat(at_fd(fd), p, mode, at_flags(flags))); }
static int s_fchownat(int fd, const char *p, uid_t u, gid_t g, int flags) { return result(fchownat(at_fd(fd), p, u, g, at_flags(flags))); }
static int s_linkat(int fd, const char *p, int fd2, const char *p2, int flags) {
  return result(linkat(at_fd(fd), p, at_fd(fd2), p2, at_flags(flags)));
}
static int s_symlinkat(const char *target, int fd, const char *p) { return result(symlinkat(target, at_fd(fd), p)); }
static int s_renameat(int fd, const char *p, int fd2, const char *p2) { return result(renameat(at_fd(fd), p, at_fd(fd2), p2)); }
static ssize_t s_readlinkat(int fd, const char *p, char *b, size_t n) {
  ssize_t r = readlinkat(at_fd(fd), p, b, n);
  if (r < 0) bionic_set_errno(errno);
  return r;
}
// Linux's UTIME_NOW and UTIME_OMIT are 2^30 - 1 and 2^30 - 2, macOS's -1 and -2.
static const struct timespec *file_times(const struct timespec *a, struct timespec *h) {
  if (!a) return NULL;
  for (int i = 0; i < 2; i++) {
    h[i] = a[i];
    if (a[i].tv_nsec == 0x3fffffff) h[i].tv_nsec = UTIME_NOW;
    if (a[i].tv_nsec == 0x3ffffffe) h[i].tv_nsec = UTIME_OMIT;
  }
  return h;
}
static int s_utimensat(int fd, const char *p, const struct timespec *t, int flags) {
  struct timespec h[2];
  t = file_times(t, h);
  return result(p ? utimensat(at_fd(fd), p, t, at_flags(flags)) : futimens(fd, t));
}
static int s_futimens(int fd, const struct timespec *t) {
  struct timespec h[2];
  return result(futimens(fd, file_times(t, h)));
}
// Linux's copies from in_fd at *offset, or at its position when there is none, to a file or a socket; macOS's takes
// its arguments in another order and only sockets.
static ssize_t s_sendfile(int out, int in, off_t *offset, size_t count) {
  off_t at = offset ? *offset : lseek(in, 0, SEEK_CUR);
  if (at < 0) return fail(offset ? EINVAL : errno);
  char buf[16384];
  size_t done = 0;
  int failed = 0;
  while (done < count && !failed) {
    ssize_t n = pread(in, buf, count - done < sizeof buf ? count - done : sizeof buf, at);
    if (n <= 0) {
      failed = n < 0;
      break;
    }
    for (ssize_t sent = 0; sent < n && !failed;) {
      ssize_t w = write(out, buf + sent, (size_t)(n - sent));
      if (w < 0) failed = 1;
      else sent += w, at += w, done += (size_t)w;
    }
  }
  int e = errno;
  if (offset) *offset = at;
  else lseek(in, at, SEEK_SET);
  return failed && !done ? fail(e) : (ssize_t)done;
}
// MS_ASYNC 1 and MS_INVALIDATE 2 agree; MS_SYNC is 4, macOS's MS_KILLPAGES (its own is 0x10).
static int s_msync(void *p, size_t n, int flags) {
  if ((flags & ~7) || (flags & 5) == 5) return fail(EINVAL);
  return result(msync(p, n, (flags & 3) | (flags & 4 ? MS_SYNC : 0)));
}
// An app's descriptors are never a terminal on a device; here 0 to 2 can be the one apksim was started from. As
// ioctl(TCGETS) answers (bionic.c). macOS's termios is 72 bytes, Linux's 36.
static int s_no_terminal(int fd) { return fcntl(fd, F_GETFD) < 0 ? result(-1) : fail(ENOTTY); }

// ---------------------------------------------------------------- signals (the rest is in bionic_signals.c)
// A library's alternate signal stack is for its own handlers, which run for a fault in Go code alone (rawsyscalls.c). The thread's stays the one apksim gave
// it, for the JVM's (issue 876); what the library set is what it reads back.
typedef struct { void *sp; int32_t flags; size_t size; } AStack;
enum { A_SS_DISABLE = 2, A_MINSIGSTKSZ = 5120 };
static __thread AStack alt_stack;
void *bionic_alt_stack(size_t *size) { return *size = alt_stack.size, alt_stack.sp; }
static int s_sigaltstack(const AStack *set, AStack *old) {
  AStack now = alt_stack.sp ? alt_stack : (AStack){NULL, A_SS_DISABLE, 0};
  if (set) {
    if (set->flags & ~(A_SS_DISABLE | 1 /* SS_ONSTACK */)) return fail(EINVAL);
    if (!(set->flags & A_SS_DISABLE) && set->size < A_MINSIGSTKSZ) return fail(ENOMEM);
    alt_stack = set->flags & A_SS_DISABLE ? (AStack){0} : (AStack){set->sp, 0, set->size};
  }
  if (old) *old = now;
  return 0;
}

// ---------------------------------------------------------------- ids
// macOS has no saved ids to set or read by themselves. An app may set its ids to those it has (or leave them, -1) and
// no others, as on a device: nothing changes either way, so the host is not asked (Go's syscall package imports both).
static int own_ids(unsigned a, unsigned b, unsigned c, unsigned own) {
  unsigned ids[] = {a, b, c};
  for (int i = 0; i < 3; i++) {
    if (ids[i] != (unsigned)-1 && ids[i] != own) return fail(EPERM);
  }
  return 0;
}
static int s_setresuid(uid_t r, uid_t e, uid_t s) { return own_ids(r, e, s, getuid()); }
static int s_setresgid(gid_t r, gid_t e, gid_t s) { return own_ids(r, e, s, getgid()); }
static int s_getresuid(uid_t *r, uid_t *e, uid_t *s) { *r = *e = *s = getuid(); return 0; }
static int s_getresgid(gid_t *r, gid_t *e, gid_t *s) { *r = *e = *s = getgid(); return 0; }
// These report no error: the id files are opened with stays the app's own, and is the answer.
static int s_setfsuid(uid_t u) { (void)u; return (int)getuid(); }
static int s_setfsgid(gid_t g) { (void)g; return (int)getgid(); }

// ---------------------------------------------------------------- process_vm_readv, process_vm_writev
// Of this process only, as an app may (any other is EPERM). Libraries ask for their own memory to find out whether an
// address can be read: LLVM's libunwind does at the end of each C++ unwind, and a bad one is EFAULT, not a fault.
static long own_memory(int pid, const struct iovec *to, unsigned long to_n, const struct iovec *from, unsigned long from_n,
                       const struct iovec *remote, unsigned long flags) {
  if (flags || to_n > IOV_MAX || from_n > IOV_MAX) return fail(EINVAL);
  if (pid != getpid()) return fail(kill(pid, 0) && errno == ESRCH ? ESRCH : EPERM);
  long done = 0;
  size_t t = 0, f = 0, t_at = 0, f_at = 0;
  while (t < to_n && f < from_n) {
    size_t left = to[t].iov_len - t_at, n = from[f].iov_len - f_at;
    if (!left) { t++, t_at = 0; continue; }
    if (!n) { f++, f_at = 0; continue; }
    // A page of the other side at a time: the kernel answers with what came before the first it cannot reach.
    uintptr_t other = remote == to ? (uintptr_t)to[t].iov_base + t_at : (uintptr_t)from[f].iov_base + f_at;
    size_t page = 16384 - (other & 16383);
    if (n > left) n = left;
    if (n > page) n = page;
    mach_vm_size_t got = 0;
    if (mach_vm_read_overwrite(mach_task_self(), (mach_vm_address_t)from[f].iov_base + f_at, n,
                               (mach_vm_address_t)to[t].iov_base + t_at, &got)) return done ? done : fail(EFAULT);
    done += (long)n, t_at += n, f_at += n;
  }
  return done;
}
static long s_process_vm_readv(int pid, const struct iovec *l, unsigned long ln, const struct iovec *r, unsigned long rn, unsigned long flags) {
  return own_memory(pid, l, ln, r, rn, r, flags);
}
static long s_process_vm_writev(int pid, const struct iovec *l, unsigned long ln, const struct iovec *r, unsigned long rn, unsigned long flags) {
  return own_memory(pid, r, rn, l, ln, r, flags);
}

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
// Room for `n` bytes of the file from `at`, set aside so that writing there cannot find the disk full (a mapped file's
// writer gets no error to look at: Realm's and other databases' files), and the file at least that long unless `keep`.
// A host errno, or 0; the order of the checks is Linux's (vfs_fallocate). macOS sets room aside only past what a file
// has: holes inside it stay holes, as they do on a volume that cannot set any aside (exFAT, a network's).
// The file grows by a 0 written at its new end, as with glibc's stand-in for file systems without fallocate, and not by
// ftruncate: that would cut off what another thread wrote past the end since the length was read. The mutex keeps the 0
// of one call off what was written once another call had grown the file. Left of the race: a write of another thread to
// that very byte, between the fstat and the pwrite.
static int set_aside(int fd, int keep, off_t at, off_t n) {
  static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER;
  int flags = fcntl(fd, F_GETFL);
  if (flags < 0) return errno;
  if (at < 0 || n <= 0) return EINVAL;
  if ((flags & O_ACCMODE) == O_RDONLY) return EBADF;
  struct stat s;
  if (fstat(fd, &s)) return errno;
  if (S_ISFIFO(s.st_mode)) return ESPIPE;
  if (!S_ISREG(s.st_mode)) return ENODEV;
  off_t end;
  if (__builtin_add_overflow(at, n, &end)) return EFBIG;
  int e = 0;
  pthread_mutex_lock(&one);
  if (fstat(fd, &s)) e = errno;
  off_t has = s.st_blocks * 512 > s.st_size ? s.st_blocks * 512 : s.st_size;
  fstore_t room = {.fst_flags = F_ALLOCATEALL, .fst_posmode = F_PEOFPOSMODE, .fst_length = end - has};
  if (!e && end > has && fcntl(fd, F_PREALLOCATE, &room) && errno != ENOTSUP && errno != EOPNOTSUPP) e = errno;
  if (!e && !keep && (fstat(fd, &s) || (end > s.st_size && pwrite(fd, "", 1, end - 1) < 0))) e = errno;
  pthread_mutex_unlock(&one);
  return e;
}
enum { A_FALLOC_FL_KEEP_SIZE = 1 };  // the other modes (punching holes and the like) are EOPNOTSUPP, as on a file system without them
static int s_fallocate(int fd, int mode, off_t at, off_t n) {
  int e = fcntl(fd, F_GETFD) < 0 ? EBADF : at < 0 || n <= 0 ? EINVAL : mode & ~A_FALLOC_FL_KEEP_SIZE ? EOPNOTSUPP : set_aside(fd, mode, at, n);
  return e ? fail(e) : 0;
}
// The error is the answer; errno is as it was.
static int s_posix_fallocate(int fd, off_t at, off_t n) {
  int was = errno, e = set_aside(fd, 0, at, n);
  errno = was;
  return bionic_errno_to_android(e);
}
void *sys_lookup(const char *name) {
  static const Entry table[] = {
      E("uname", s_uname), E("statfs", s_statfs), E("statfs64", s_statfs), E("fstatfs", s_fstatfs), E("fstatfs64", s_fstatfs),
      E("statvfs", s_statvfs), E("statvfs64", s_statvfs), E("fstatvfs", s_fstatvfs), E("fstatvfs64", s_fstatvfs),
      E("getxattr", s_getxattr), E("lgetxattr", s_lgetxattr), E("fgetxattr", s_fgetxattr), E("setxattr", s_setxattr),
      E("lsetxattr", s_lsetxattr), E("fsetxattr", s_fsetxattr), E("removexattr", s_removexattr), E("lremovexattr", s_lremovexattr),
      E("fremovexattr", s_fremovexattr), E("listxattr", s_listxattr), E("llistxattr", s_llistxattr), E("flistxattr", s_flistxattr),
      E("gettimeofday", s_gettimeofday), E("getrusage", s_getrusage),
      E("getrlimit", s_getrlimit), E("getrlimit64", s_getrlimit), E("setrlimit", s_setrlimit), E("setrlimit64", s_setrlimit),
      E("prlimit", s_prlimit), E("prlimit64", s_prlimit),
      E("mkdir", s_mkdir), E("rmdir", s_rmdir), E("unlink", s_unlink), E("rename", s_rename),
      E("link", s_link), E("symlink", s_symlink), E("readlink", s_readlink),
      E("unlinkat", s_unlinkat), E("mkdirat", s_mkdirat), E("faccessat", s_faccessat), E("fchmodat", s_fchmodat),
      E("fchownat", s_fchownat), E("linkat", s_linkat), E("symlinkat", s_symlinkat), E("renameat", s_renameat),
      E("readlinkat", s_readlinkat), E("utimensat", s_utimensat), E("futimens", s_futimens), E("msync", s_msync),
      E("sendfile", s_sendfile), E("sendfile64", s_sendfile), E("fallocate", s_fallocate), E("fallocate64", s_fallocate),
      E("posix_fallocate", s_posix_fallocate), E("posix_fallocate64", s_posix_fallocate),
      E("tcgetattr", s_no_terminal), E("tcsetattr", s_no_terminal),
      E("sigaltstack", s_sigaltstack),
      E("process_vm_readv", s_process_vm_readv), E("process_vm_writev", s_process_vm_writev),
      E("setresuid", s_setresuid), E("setresgid", s_setresgid), E("getresuid", s_getresuid), E("getresgid", s_getresgid),
      E("setfsuid", s_setfsuid), E("setfsgid", s_setfsgid),
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(table[i].name, name)) return table[i].fn;
  }
  return NULL;
}
