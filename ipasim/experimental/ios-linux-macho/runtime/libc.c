// The C library as Darwin's arm64 ABI sees it. Where both systems agree a symbol goes straight to glibc; the functions
// here translate what differs: variadic calls, long double (= double on Darwin), errno, flags, clocks and struct layouts.
// Signatures and constants follow sdk/include, which mirrors Apple's public headers.
#undef _FORTIFY_SOURCE
#include "host.h"

#include <ctype.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <locale.h>
#include <inttypes.h>
#include <malloc.h>
#include <math.h>
#include <signal.h>
#include <stdarg.h>
#include <strings.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>
#include <linux/futex.h>

extern void apx_autorelease_thread_exit(void);

// ---- errno ----
static const struct { int linux_, darwin; } errnos[] = {
    {EAGAIN, 35}, {EDEADLK, 11}, {ENAMETOOLONG, 63}, {ENOLCK, 77}, {ENOSYS, 78}, {ENOTEMPTY, 66}, {ELOOP, 62},
    {EOVERFLOW, 84}, {EILSEQ, 92}, {EUSERS, 68}, {ENOTSOCK, 38}, {EDESTADDRREQ, 39}, {EMSGSIZE, 40}, {EPROTOTYPE, 41},
    {ENOPROTOOPT, 42}, {EPROTONOSUPPORT, 43}, {ESOCKTNOSUPPORT, 44}, {EOPNOTSUPP, 45}, {EPFNOSUPPORT, 46}, {EAFNOSUPPORT, 47}, {EADDRINUSE, 48}, {EADDRNOTAVAIL, 49},
    {ENETDOWN, 50}, {ENETUNREACH, 51}, {ENETRESET, 52}, {ECONNABORTED, 53}, {ECONNRESET, 54}, {ENOBUFS, 55}, {EISCONN, 56},
    {ENOTCONN, 57}, {ESHUTDOWN, 58}, {ETIMEDOUT, 60}, {ECONNREFUSED, 61}, {EHOSTDOWN, 64}, {EHOSTUNREACH, 65}, {EALREADY, 37},
    {EINPROGRESS, 36}, {ESTALE, 70}, {EDQUOT, 69}, {ECANCELED, 89}, {EPROTO, 100}, {EBADMSG, 94},
    {ENODATA, 93 /* ENOATTR: what a missing extended attribute gives */}, {ETOOMANYREFS, 59}, {EIDRM, 90}, {ENOMSG, 91},
    {ETIME, 101}, {EOWNERDEAD, 105}, {ENOTRECOVERABLE, 104}, {EREMOTE, 71}};
int apx_to_darwin(int e) {
  for (size_t i = 0; i < sizeof errnos / sizeof *errnos; i++) if (errnos[i].linux_ == e) return errnos[i].darwin;
  return e;
}
#define to_darwin apx_to_darwin
// errno is read right after a failure and set to 0 before a call that may fail, so moving Linux's value over whenever the
// address is taken gives both.
int *sh_error(void) {
  static __thread int value;
  if (errno) { value = to_darwin(errno); errno = 0; }
  return &value;
}
static const char *const messages[] = {
    "Undefined error: 0", "Operation not permitted", "No such file or directory", "No such process", "Interrupted system call",
    "Input/output error", "Device not configured", "Argument list too long", "Exec format error", "Bad file descriptor",
    "No child processes", "Resource deadlock avoided", "Cannot allocate memory", "Permission denied", "Bad address",
    "Block device required", "Resource busy", "File exists", "Cross-device link", "Operation not supported by device",
    "Not a directory", "Is a directory", "Invalid argument", "Too many open files in system", "Too many open files",
    "Inappropriate ioctl for device", "Text file busy", "File too large", "No space left on device", "Illegal seek",
    "Read-only file system", "Too many links", "Broken pipe", "Numerical argument out of domain", "Result too large",
    "Resource temporarily unavailable", "Operation now in progress", "Operation already in progress",
    "Socket operation on non-socket", "Destination address required", "Message too long", "Protocol wrong type for socket",
    "Protocol not available", "Protocol not supported", "Socket type not supported", "Operation not supported",
    "Protocol family not supported", "Address family not supported by protocol family", "Address already in use",
    "Can't assign requested address", "Network is down", "Network is unreachable", "Network dropped connection on reset",
    "Software caused connection abort", "Connection reset by peer", "No buffer space available", "Socket is already connected",
    "Socket is not connected", "Can't send after socket shutdown", "Too many references: can't splice", "Operation timed out",
    "Connection refused", "Too many levels of symbolic links", "File name too long", "Host is down", "No route to host",
    "Directory not empty", "Too many processes", "Too many users", "Disc quota exceeded", "Stale NFS file handle",
    "Too many levels of remote in path", "RPC struct is bad", "RPC version wrong", "RPC prog. not avail",
    "Program version wrong", "Bad procedure for program", "No locks available", "Function not implemented",
    "Inappropriate file type or format", "Authentication error", "Need authenticator", "Device power is off", "Device error",
    "Value too large to be stored in data type", "Bad executable (or shared library)", "Bad CPU type in executable",
    "Shared library version mismatch", "Malformed Mach-o file", "Operation canceled", "Identifier removed",
    "No message of desired type", "Illegal byte sequence", "Attribute not found", "Bad message", "EMULTIHOP (Reserved)",
    "No message available on STREAM", "ENOLINK (Reserved)", "No STR resources", "Not a STREAM", "Protocol error",
    "STREAM ioctl timeout", "Operation not supported on socket", "Policy not found", "State not recoverable",
    "Previous owner died", "Interface output queue is full"};
enum { MESSAGES = sizeof messages / sizeof *messages };
static const int message_count = MESSAGES;
char *sh_strerror(int e) {
  static __thread char unknown[40];
  if (e >= 0 && e < MESSAGES) return (char *)messages[e];
  snprintf(unknown, sizeof unknown, "Unknown error: %d", e);
  return unknown;
}
static int sh_strerror_r(int e, char *buf, size_t n) {
  bool fits = (size_t)snprintf(buf, n, "%s", sh_strerror(e)) < n;
  return !fits ? 34 : e >= 0 && e < MESSAGES ? 0 : 22;  // ERANGE, EINVAL
}
static void sh_perror(const char *what) {
  const char *text = sh_strerror(*sh_error());
  fprintf(stderr, "%s%s%s\n", what && *what ? what : "", what && *what ? ": " : "", text);
}

// ---- printf and scanf ----
// %Lf is a double here, and %p of NULL prints 0x0. Returns fmt itself, or a copy to free, which may bring its own arguments.
static const char *fix_format(const char *fmt, char **ap, char **copy, bool scan) {
  *copy = NULL;
  if (!strpbrk(fmt, "Lp")) return fmt;
  size_t len = strlen(fmt) + 1, room = (len + 7) & ~7ul, slots = 0;
  *copy = malloc(room + len * 8);
  char *o = *copy, *args = *ap;
  bool null = false;
  for (const char *p = fmt; *p;) {
    *o++ = *p;
    if (*p++ != '%') continue;
    if (*p == '%') { *o++ = *p++; continue; }
    for (; *p && !isalpha((unsigned char)*p); p++) {
      if (*p == '*' && !scan) slots++;
      if (*p == '$') args = NULL;  // numbered arguments stay as they are
      *o++ = *p;
    }
    while (*p && strchr("hlqjzt", *p)) *o++ = *p++;
    if (*p == 'L') { p++; if (scan) *o++ = 'l'; }
    if (!*p) break;
    uint64_t *slot = !scan && args ? (uint64_t *)args + slots++ : NULL;
    if (*p == 'p' && slot && !*slot) {  // as a string, which keeps the width: argument i of the copy is argument i of ap
      if (!null) memset(*copy + room, 0, len * 8);
      null = true;
      ((const char **)(*copy + room))[slots - 1] = "0x0";
      *o++ = 's';
      p++;
    }
  }
  *o = 0;
  if (null && args) {
    uint64_t *mine = (uint64_t *)(*copy + room);
    for (size_t i = 0; i < slots; i++) if (!mine[i]) mine[i] = ((uint64_t *)args)[i];
    *ap = (char *)mine;
  }
  return *copy;
}
#define FORMATTED(call, scan)                                                                                                    \
  char *copy_;                                                                                                                   \
  const char *f = fix_format(fmt, &ap, &copy_, scan);                                                                                \
  va_list va;                                                                                                                    \
  apx_to_va(&va, ap);                                                                                                            \
  int n = call;                                                                                                                  \
  free(copy_);                                                                                                                   \
  return n
int sh_fprintf(FILE *o, const char *fmt, char *ap) { FORMATTED(vfprintf(o, f, va), false); }
int sh_vformat(char **out, const char *fmt, char *ap) { FORMATTED(vasprintf(out, f, va), false); }
int sh_printf(const char *fmt, char *ap) { return sh_fprintf(stdout, fmt, ap); }
int sh_sprintf(char *s, const char *fmt, char *ap) { FORMATTED(vsprintf(s, f, va), false); }
int sh_snprintf(char *s, size_t cap, const char *fmt, char *ap) { FORMATTED(vsnprintf(s, cap, f, va), false); }
int sh_asprintf(char **s, const char *fmt, char *ap) { FORMATTED(vasprintf(s, f, va), false); }
int sh_dprintf(int fd, const char *fmt, char *ap) { FORMATTED(vdprintf(fd, f, va), false); }
int sh_sscanf(const char *s, const char *fmt, char *ap) { FORMATTED(vsscanf(s, f, va), true); }
int sh_fscanf(FILE *s, const char *fmt, char *ap) { FORMATTED(vfscanf(s, f, va), true); }
int sh_sprintf_chk(char *s, int flag, size_t cap, const char *fmt, char *ap) { (void)flag; return sh_snprintf(s, cap, fmt, ap); }
int sh_snprintf_chk(char *s, size_t n, int flag, size_t cap, const char *fmt, char *ap) { (void)flag; return sh_snprintf(s, n < cap ? n : cap, fmt, ap); }
int sh_fprintf_chk(FILE *o, int flag, const char *fmt, char *ap) { (void)flag; return sh_fprintf(o, fmt, ap); }
int sh_printf_chk(int flag, const char *fmt, char *ap) { (void)flag; return sh_fprintf(stdout, fmt, ap); }
int sh_scanf(const char *fmt, char *ap) { return sh_fscanf(stdin, fmt, ap); }
extern void apx_va_printf(), apx_va_fprintf(), apx_va_sprintf(), apx_va_snprintf(), apx_va_asprintf(), apx_va_sscanf(),
    apx_va_fscanf(), apx_va_dprintf(), apx_va_open(), apx_va_openat(), apx_va_fcntl(), apx_va_ioctl(), apx_va_sprintf_chk(),
    apx_va_snprintf_chk(), apx_va_fprintf_chk(), apx_va_printf_chk(), apx_va_scanf();
extern int apx_setjmp(void *);
extern void apx_longjmp(void *, int);

// ---- Files ----
static int open_flags(int d) {
  int f = d & 3;
  if (d & 0x4) f |= O_NONBLOCK;
  if (d & 0x8) f |= O_APPEND;
  if (d & 0x80) f |= O_SYNC;
  if (d & 0x100) f |= O_NOFOLLOW;
  if (d & 0x200) f |= O_CREAT;
  if (d & 0x400) f |= O_TRUNC;
  if (d & 0x800) f |= O_EXCL;
  if (d & 0x100000) f |= O_DIRECTORY;
  if (d & 0x200000) f |= O_PATH | O_NOFOLLOW;  // O_SYMLINK: the link itself
  if (d & 0x1000000) f |= O_CLOEXEC;
  return f;
}
int sh_openat(int dir, const char *path, int flags, int *ap) {
  if (flags & 0x403 && apx_locked(dir, path, flags & 8 && !(flags & 0x400))) return -1;
  int fd = openat(dir == -2 ? AT_FDCWD : dir, path, open_flags(flags), flags & 0x200 ? *ap : 0);
  if (fd >= 0 && flags & 0x30 && flock(fd, (flags & 0x20 ? LOCK_EX : LOCK_SH) | (flags & 4 ? LOCK_NB : 0))) {  // O_EXLOCK, O_SHLOCK
    int e = errno;
    close(fd);
    errno = e;
    return -1;
  }
  return fd;
}
// Files that the app has marked as ones that must not change.
static FILE *sh_fopen(const char *path, const char *mode) { return strpbrk(mode, "wa+") && apx_locked(-2, path, *mode == 'a') ? NULL : fopen(path, mode); }
static FILE *sh_freopen(const char *path, const char *mode, FILE *f) {
  if (!path || !strpbrk(mode, "wa+") || !apx_locked(-2, path, *mode == 'a')) return freopen(path, mode, f);
  fclose(f);
  errno = EPERM;
  return NULL;
}
static int sh_unlink(const char *path) { return apx_locked(-2, path, false) ? -1 : unlink(path); }
static int sh_remove(const char *path) { return apx_locked(-2, path, false) ? -1 : remove(path); }
static int sh_rmdir(const char *path) { return apx_locked(-2, path, false) ? -1 : rmdir(path); }
static int sh_rename(const char *from, const char *to) { return apx_locked(-2, from, false) || apx_locked(-2, to, false) ? -1 : rename(from, to); }
static int sh_truncate(const char *path, off_t size) { return apx_locked(-2, path, false) ? -1 : truncate(path, size); }
int sh_open(const char *path, int flags, int *ap) { return sh_openat(-2, path, flags, ap); }
typedef struct { int64_t start, len; int32_t pid; int16_t type, whence; } DarwinFlock;  // types: 1 read, 2 none, 3 write
static int lock_file(int fd, int cmd, DarwinFlock *d) {
  if (d->type < 1 || d->type > 3) { errno = EINVAL; return -1; }
  struct flock l = {.l_start = d->start, .l_len = d->len, .l_whence = d->whence, .l_type = d->type == 1 ? F_RDLCK : d->type == 3 ? F_WRLCK : F_UNLCK};
  int r = fcntl(fd, cmd, &l);
  if (!r && cmd == F_GETLK) {
    if (l.l_type == F_UNLCK) d->type = 2;
    else *d = (DarwinFlock){l.l_start, l.l_len, l.l_pid, l.l_type == F_RDLCK ? 1 : 3, l.l_whence};
  }
  return r;
}
typedef struct { uint32_t flags; int32_t posmode; int64_t offset, length, allocated; } DarwinStore;
static int preallocate(int fd, DarwinStore *s) {  // from the end of the file, whose size does not change
  struct stat st;
  if (fstat(fd, &st)) return -1;
  int64_t from = s->posmode == 3 ? (int64_t)st.st_blocks * 512 : s->offset;
  if (fallocate(fd, FALLOC_FL_KEEP_SIZE, from, s->length) && errno != EOPNOTSUPP) return -1;
  s->allocated = s->length;
  return 0;
}
static int copied(int fd, int copy) { return apx_queue_copied(fd, apx_socket_copied(fd, copy)); }
static int sh_dup(int fd) { return copied(fd, dup(fd)); }
static int sh_dup2(int fd, int to) {
  if (fd != to && fcntl(fd, F_GETFD) >= 0) apx_queue_closing(to);
  return copied(fd, dup2(fd, to));
}
int sh_close(int fd) {
  apx_queue_closing(fd);
  return close(fd);
}
int sh_fcntl(int fd, int cmd, long *ap) {
  switch (cmd) {
    case 0: return copied(fd, fcntl(fd, F_DUPFD, (int)*ap));
    case 1: case 2: return fcntl(fd, cmd, (int)*ap);  // F_GETFD, F_SETFD
    case 3: {
      int f = fcntl(fd, F_GETFL);
      return f < 0 ? f : (f & 3) | (f & O_NONBLOCK ? 4 : 0) | (f & O_APPEND ? 8 : 0);
    }
    case 4: return fcntl(fd, F_SETFL, open_flags((int)*ap));
    case 51: case 85: return fsync(fd);  // F_FULLFSYNC, F_BARRIERFSYNC
    case 50: {                           // F_GETPATH
      char link[64];
      snprintf(link, sizeof link, "/proc/self/fd/%d", fd);
      ssize_t n = readlink(link, (char *)*ap, 1023);
      if (n < 0) return -1;
      ((char *)*ap)[n] = 0;
      return 0;
    }
    case 7: return lock_file(fd, F_GETLK, (DarwinFlock *)*ap);
    case 8: return lock_file(fd, F_SETLK, (DarwinFlock *)*ap);
    case 9: return lock_file(fd, F_SETLKW, (DarwinFlock *)*ap);
    case 42: return preallocate(fd, (DarwinStore *)*ap);
    case 67: return copied(fd, fcntl(fd, F_DUPFD_CLOEXEC, (int)*ap));
    // F_NOCACHE, F_RDAHEAD, F_RDADVISE, F_SETNOSIGPIPE (SIGPIPE is ignored here), F_GETNOSIGPIPE, F_SINGLE_WRITER, protection class
    case 48: case 45: case 44: case 73: case 74: case 76: case 64: return 0;
    case 63: return 4;  // F_GETPROTECTIONCLASS: none
    default: errno = EINVAL; return -1;
  }
}
int sh_ioctl(int fd, unsigned long req, void **ap) {
  if (req == 0x4004667f) return ioctl(fd, FIONREAD, *ap);
  if (req == 0x8004667e) return ioctl(fd, FIONBIO, *ap);
  if (fcntl(fd, F_GETFD) >= 0) errno = ENOTTY;  // or else EBADF
  return -1;
}
static int stat_at(int dir, const char *path, int flags, DarwinStat *d) {
  struct statx s;
  if (statx(dir, path, flags, STATX_BASIC_STATS | STATX_BTIME, &s)) return -1;
#define TIME(t) {(t).tv_sec, (t).tv_nsec}
  *d = (DarwinStat){.dev = (int32_t)(s.stx_dev_major << 24 | s.stx_dev_minor), .mode = s.stx_mode, .nlink = (uint16_t)s.stx_nlink, .ino = s.stx_ino,
                    .uid = s.stx_uid, .gid = s.stx_gid, .rdev = (int32_t)(s.stx_rdev_major << 24 | s.stx_rdev_minor),
                    .atime = TIME(s.stx_atime), .mtime = TIME(s.stx_mtime), .ctime = TIME(s.stx_ctime), .birth = TIME(s.stx_ctime),
                    .size = (int64_t)s.stx_size, .blocks = (int64_t)s.stx_blocks, .blksize = (int32_t)s.stx_blksize};
  if (s.stx_mask & STATX_BTIME) d->birth = (struct timespec)TIME(s.stx_btime);
  return 0;
}
static int sh_stat(const char *p, DarwinStat *d) { return stat_at(AT_FDCWD, p, 0, d); }
static int sh_lstat(const char *p, DarwinStat *d) { return stat_at(AT_FDCWD, p, AT_SYMLINK_NOFOLLOW, d); }
static int sh_fstat(int fd, DarwinStat *d) { return stat_at(fd, "", AT_EMPTY_PATH, d); }
static int sh_fstatat(int dir, const char *p, DarwinStat *d, int flags) { return stat_at(dir == -2 ? AT_FDCWD : dir, p, flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0, d); }
typedef struct { DIR *dir; DarwinDirent entry; } Dir;
static Dir *dir_of(DIR *d) {
  if (!d) return NULL;
  Dir *w = calloc(1, sizeof *w);
  w->dir = d;
  return w;
}
static Dir *sh_opendir(const char *path) { return dir_of(opendir(path)); }
static DarwinDirent *sh_readdir(Dir *w) {
  struct dirent *e = readdir(w->dir);
  if (!e) return NULL;
  size_t n = strlen(e->d_name);
  w->entry = (DarwinDirent){.ino = e->d_ino, .seekoff = (uint64_t)e->d_off, .namlen = (uint16_t)n, .type = e->d_type};
  w->entry.reclen = (uint16_t)((offsetof(DarwinDirent, name) + n + 8) & ~7ul);
  memcpy(w->entry.name, e->d_name, n + 1);
  return &w->entry;
}
static int sh_closedir(Dir *w) { int r = closedir(w->dir); free(w); return r; }
static void sh_rewinddir(Dir *w) { rewinddir(w->dir); }
static int sh_dirfd(Dir *w) { return dirfd(w->dir); }
static long sh_telldir(Dir *w) { return telldir(w->dir); }
static void sh_seekdir(Dir *w, long at) { seekdir(w->dir, at); }
static Dir *sh_fdopendir(int fd) { return dir_of(fdopendir(fd)); }
enum { ENTRY_HEAD = offsetof(DarwinDirent, name) };
static size_t entry_size(const DarwinDirent *e) { return (ENTRY_HEAD + e->namlen + 1u + 7) & ~7ul; }
static int sh_readdir_r(Dir *w, DarwinDirent *entry, DarwinDirent **out) {
  errno = 0;
  DarwinDirent *e = sh_readdir(w);
  int error = e ? 0 : errno;
  if (e) memcpy(entry, e, ENTRY_HEAD + e->namlen + 1u);
  *out = e ? entry : NULL;
  return to_darwin(error);
}
static int sh_alphasort(const DarwinDirent **a, const DarwinDirent **b) { return strcoll((*a)->name, (*b)->name); }
static int sh_scandir(const char *path, DarwinDirent ***out, int (*pick)(const DarwinDirent *), int (*order)(const DarwinDirent **, const DarwinDirent **)) {
  Dir *w = sh_opendir(path);
  if (!w) return -1;
  DarwinDirent **list = NULL;
  size_t n = 0;
  for (DarwinDirent *e; (e = sh_readdir(w));) {
    if (pick && !pick(e)) continue;
    list = realloc(list, (n + 1) * sizeof *list);
    list[n++] = memcpy(malloc(entry_size(e)), e, ENTRY_HEAD + e->namlen + 1u);
  }
  sh_closedir(w);
  if (n && order) qsort(list, n, sizeof *list, (int (*)(const void *, const void *))order);
  *out = list ? list : malloc(sizeof *list);
  return (int)n;
}
static int sh_mkdir(const char *p, uint16_t mode) { return mkdir(p, mode); }
static int sh_chmod(const char *p, uint16_t mode) { return chmod(p, mode); }
static void *sh_mmap(void *a, size_t n, int prot, int flags, int fd, off_t off) {
  int f = (flags & 0x13) | (flags & 0x1000 ? MAP_ANONYMOUS : 0);  // MAP_SHARED, MAP_PRIVATE and MAP_FIXED agree
  return mmap(a, n, prot, f, fd, off);
}
static int sh_msync(void *a, size_t n, int flags) { return msync(a, n, (flags & 3) | (flags & 0x10 ? MS_SYNC : 0)); }
static int sh_posix_madvise(void *a, size_t n, int advice) {  // DONTNEED is a hint on Darwin, and loses the pages on Linux
  return advice >= 0 && advice <= 3 ? posix_madvise(a, n, advice) : advice == 4 ? 0 : EINVAL;
}
static int sh_madvise(void *a, size_t n, int advice) {
  if (advice == 5 || advice == 7) { madvise(a, n, MADV_FREE); return 0; }  // MADV_FREE and FREE_REUSABLE: private memory only
  if (advice >= 0 && advice <= 3) return madvise(a, n, advice);
  return 0;  // 4 is MADV_DONTNEED, which keeps the contents, unlike Linux's
}
static long sh_sysconf(int name) {
  switch (name) {
    case 29: return sysconf(_SC_PAGESIZE);
    case 57: return sysconf(_SC_NPROCESSORS_CONF);
    case 58: return sysconf(_SC_NPROCESSORS_ONLN);
    case 200: return sysconf(_SC_PHYS_PAGES);
    case 1: return 1 << 20;  // _SC_ARG_MAX
    case 3: return 100;      // _SC_CLK_TCK
    case 71: return 4096;    // _SC_GETPW_R_SIZE_MAX
    case 5: return sysconf(_SC_OPEN_MAX);
    default: errno = EINVAL; return -1;
  }
}

// ---- Clocks ----
static clockid_t clock_of(int darwin) {
  return darwin == 0 ? CLOCK_REALTIME : darwin == 12 ? CLOCK_PROCESS_CPUTIME_ID : darwin == 16 ? CLOCK_THREAD_CPUTIME_ID : CLOCK_MONOTONIC;
}
static int sh_clock_gettime(int c, struct timespec *t) {
  if (c) return clock_gettime(clock_of(c), t);
  *t = apx_wall();
  return 0;
}
static int sh_timespec_get(struct timespec *t, int base) { return base == 1 && !sh_clock_gettime(0, t) ? base : 0; }  // TIME_UTC, the only one
static uint64_t sh_clock_gettime_nsec_np(int c) {
  struct timespec t;
  sh_clock_gettime(c, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}
static time_t sh_time(time_t *out) {
  time_t t = apx_wall().tv_sec;
  if (out) *out = t;
  return t;
}
static int sh_gettimeofday(struct { int64_t sec; int32_t usec; } *t, void *zone) {
  struct timespec now = apx_wall();
  if (t) { t->sec = now.tv_sec; t->usec = (int32_t)(now.tv_nsec / 1000); }
  if (zone) memset(zone, 0, 8);
  return 0;
}
static int sh_clock_getres(int c, struct timespec *t) { (void)c; if (t) *t = (struct timespec){0, 1}; return 0; }
static uint64_t mach_absolute_time(void) { return sh_clock_gettime_nsec_np(8); }
static int mach_timebase_info(uint32_t *info) { info[0] = info[1] = 1; return 0; }
static int mach_wait_until(uint64_t deadline) {
  struct timespec t = {(time_t)(deadline / 1000000000u), (long)(deadline % 1000000000u)};
  while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &t, NULL) == EINTR) {}
  return 0;
}

// ---- What device this is ----
typedef struct { char sysname[256], nodename[256], release[256], version[256], machine[256]; } DarwinUtsname;
static int sh_uname(DarwinUtsname *u) {
  memset(u, 0, sizeof *u);
  strcpy(u->sysname, "Darwin");
  strcpy(u->nodename, "iPhone");
  strcpy(u->release, "23.0.0");
  strcpy(u->version, "Darwin Kernel Version 23.0.0 (apksim)");
  strcpy(u->machine, "iPhone15,2");
  return 0;
}
static int sh_gethostname(char *out, size_t n) { snprintf(out, n, "iPhone"); return 0; }
static int sysctl_out(const void *v, size_t n, void *old, size_t *oldlen) {
  if (!oldlen) return 0;
  size_t cap = *oldlen;
  *oldlen = n;
  if (!old) return 0;
  if (cap < n) { memcpy(old, v, cap); errno = ENOMEM; return -1; }
  memcpy(old, v, n);
  return 0;
}
static int sysctlbyname(const char *name, void *old, size_t *oldlen, void *new, size_t newlen) {
  (void)new; (void)newlen;
  const struct { const char *name, *value; } strings[] = {
      {"hw.machine", "iPhone15,2"}, {"hw.model", "D73AP"}, {"kern.ostype", "Darwin"}, {"kern.osrelease", "23.0.0"},
      {"kern.osversion", "21A329"}, {"kern.osproductversion", apx_param("iosVersion") ?: APX_IOS_VERSION},
      {"kern.version", "Darwin Kernel Version 23.0.0 (apksim)"}, {"hw.targettype", "D73"}, {"kern.hostname", "iPhone"}};
  for (size_t i = 0; i < sizeof strings / sizeof *strings; i++)
    if (!strcmp(name, strings[i].name)) return sysctl_out(strings[i].value, strlen(strings[i].value) + 1, old, oldlen);
  uint64_t cpus = (uint64_t)sysconf(_SC_NPROCESSORS_ONLN), page = (uint64_t)sysconf(_SC_PAGESIZE), memory = (uint64_t)sysconf(_SC_PHYS_PAGES) * page;
  const struct { const char *name; uint64_t value; size_t size; } numbers[] = {
      {"hw.memsize", memory, 8}, {"hw.pagesize", page, 8}, {"hw.physmem", memory, 8}, {"hw.usermem", memory, 8}, {"hw.ncpu", cpus, 4},
      {"hw.activecpu", cpus, 4}, {"hw.logicalcpu", cpus, 4}, {"hw.physicalcpu", cpus, 4}, {"hw.logicalcpu_max", cpus, 4},
      {"hw.physicalcpu_max", cpus, 4}, {"hw.availcpu", cpus, 4}, {"hw.nperflevels", 1, 4}, {"hw.perflevel0.logicalcpu", cpus, 4},
      {"hw.perflevel0.physicalcpu", cpus, 4}, {"hw.packages", 1, 4}, {"hw.cputype", 0x0100000c, 4}, {"hw.cpusubtype", 2, 4},
      {"hw.cpufamily", 0xda33d83d, 4}, {"hw.cpu64bit_capable", 1, 4}, {"hw.byteorder", 1234, 4}, {"hw.cachelinesize", 128, 8},
      {"hw.l1icachesize", 196608, 8}, {"hw.l1dcachesize", 131072, 8}, {"hw.l2cachesize", 16777216, 8}, {"hw.tbfrequency", 1000000000, 8},
      {"hw.optional.arm64", 1, 4}, {"hw.optional.neon", 1, 4}, {"hw.optional.floatingpoint", 1, 4}, {"kern.argmax", 1 << 20, 4},
      {"kern.maxproc", 4000, 4}, {"kern.maxfilesperproc", 10240, 4}, {"kern.osrevision", 199506, 4}, {"kern.secure_kernel", 0, 4}};
  for (size_t i = 0; i < sizeof numbers / sizeof *numbers; i++)
    if (!strcmp(name, numbers[i].name)) return sysctl_out(&numbers[i].value, oldlen && *oldlen == 4 ? 4 : numbers[i].size, old, oldlen);
  if (!strcmp(name, "kern.boottime")) {
    struct timespec up, now = apx_wall();
    clock_gettime(CLOCK_BOOTTIME, &up);
    int64_t tv[2] = {now.tv_sec - up.tv_sec, 0};
    return sysctl_out(tv, sizeof tv, old, oldlen);
  }
  errno = ENOENT;
  return -1;
}
// What @available asks, through the copy of compiler-rt in every app: whether this system is at least `version` of its platform.
static int os_system_version_get_current_version(uint32_t out[3]);
static int sh_availability_version_check(uint32_t n, const struct { uint32_t platform, version; } *wanted) {
  uint32_t v[3];
  os_system_version_get_current_version(v);
  for (uint32_t i = 0; i < n; i++)
    if (wanted[i].platform == 2 || wanted[i].platform == 7) return wanted[i].version <= (v[0] << 16 | v[1] << 8 | v[2]);  // PLATFORM_IOS, PLATFORM_IOSSIMULATOR
  return 0;
}
static int os_system_version_get_current_version(uint32_t out[3]) {
  char text[16];
  size_t size = sizeof text;
  sysctlbyname("kern.osproductversion", text, &size, NULL, 0);
  out[0] = out[1] = out[2] = 0;
  sscanf(text, "%u.%u.%u", out, out + 1, out + 2);
  return 0;
}
// compiler-rt's own functions, for apps linked without it.
static int sh_isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t patch) {
  return sh_availability_version_check(1, (void *)(uint32_t[]){platform, major << 16 | minor << 8 | patch});
}
static int sh_isOSVersionAtLeast(int major, int minor, int patch) {
  return sh_isPlatformVersionAtLeast(2, (uint32_t)major, (uint32_t)minor, (uint32_t)patch);
}
// KERN_PROC: whether a debugger is attached (P_TRACED, never set), when the process started, its parent.
static struct timespec launched;
static int process_info(void *old, size_t *oldlen) {
  union { uint8_t bytes[648]; struct { int64_t start[2]; void *p[2]; int32_t flag; uint8_t stat; int32_t pid; } proc; } info = {0};  // struct kinfo_proc
  info.proc.start[0] = launched.tv_sec;
  info.proc.start[1] = launched.tv_nsec / 1000;
  info.proc.flag = 0x4004;  // P_LP64 | P_CONTROLT's neighbour: anything but P_TRACED (0x800)
  info.proc.stat = 2;       // SRUN
  info.proc.pid = getpid();
  int32_t parent = 1;
  memcpy(info.bytes + 560, &parent, 4);
  return sysctl_out(&info, sizeof info, old, oldlen);
}
static const struct { int a, b; const char *name; } sysctl_names[] = {
    {6, 1, "hw.machine"}, {6, 2, "hw.model"}, {6, 3, "hw.ncpu"}, {6, 7, "hw.pagesize"}, {6, 24, "hw.memsize"}, {6, 25, "hw.activecpu"},
    {6, 4, "hw.byteorder"}, {6, 5, "hw.physmem"}, {6, 6, "hw.usermem"}, {6, 16, "hw.cachelinesize"}, {6, 17, "hw.l1icachesize"},
    {6, 18, "hw.l1dcachesize"}, {6, 20, "hw.l2cachesize"}, {1, 3, "kern.osrevision"}, {1, 4, "kern.version"}, {1, 6, "kern.maxproc"},
    {1, 8, "kern.argmax"}, {1, 29, "kern.maxfilesperproc"},
    {1, 1, "kern.ostype"}, {1, 2, "kern.osrelease"}, {1, 65, "kern.osversion"}, {1, 10, "kern.hostname"}, {1, 21, "kern.boottime"}};
static _Atomic(char *) other_names[64];  // {OTHER, i}: those that have no number here, given one by sysctlnametomib
enum { OTHER = 1000 };
static int sysctl(int *mib, unsigned n, void *old, size_t *oldlen, void *new, size_t newlen) {
  if (n == 4 && mib[0] == 1 && mib[1] == 14) return process_info(old, oldlen);
  for (size_t i = 0; n >= 2 && i < sizeof sysctl_names / sizeof *sysctl_names; i++)
    if (mib[0] == sysctl_names[i].a && mib[1] == sysctl_names[i].b) return sysctlbyname(sysctl_names[i].name, old, oldlen, new, newlen);
  if (n == 2 && mib[0] == OTHER && mib[1] >= 0 && mib[1] < 64 && other_names[mib[1]]) return sysctlbyname(other_names[mib[1]], old, oldlen, new, newlen);
  errno = ENOENT;
  return -1;
}
static int sysctlnametomib(const char *name, int *mib, size_t *n) {
  size_t size = 0, k = 0, count = sizeof sysctl_names / sizeof *sysctl_names;
  if (sysctlbyname(name, NULL, &size, NULL, 0)) return -1;
  if (*n < 2) { errno = ENOMEM; return -1; }
  *n = 2;
  while (k < count && strcmp(sysctl_names[k].name, name)) k++;
  if (k < count) { mib[0] = sysctl_names[k].a; mib[1] = sysctl_names[k].b; return 0; }
  char *copy = strdup(name);
  for (int i = 0; i < 64; i++) {
    char *was = NULL;
    if (!atomic_compare_exchange_strong(&other_names[i], &was, copy) && strcmp(was, name)) continue;
    if (was) free(copy);
    mib[0] = OTHER;
    mib[1] = i;
    return 0;
  }
  free(copy);
  errno = ENOMEM;
  return -1;
}

// ---- Threads: Darwin's structs hold a signature and room; ours lives behind a pointer kept in that room ----
typedef struct { long sig; void *_Atomic host; } DarwinSync;
enum { SIG_INIT = 0x32415058 };
static pthread_mutex_t *new_mutex(int type) {
  pthread_mutex_t *m = malloc(sizeof *m);
  pthread_mutexattr_t a;
  pthread_mutexattr_init(&a);
  pthread_mutexattr_settype(&a, type == 2 ? PTHREAD_MUTEX_RECURSIVE : type == 1 ? PTHREAD_MUTEX_ERRORCHECK : PTHREAD_MUTEX_NORMAL);
  pthread_mutex_init(m, &a);
  pthread_mutexattr_destroy(&a);
  return m;
}
static void *host_of(DarwinSync *s, void *(*make)(DarwinSync *)) {
  void *h = atomic_load_explicit(&s->host, memory_order_acquire);
  if (h) return h;
  void *fresh = make(s);
  if (atomic_compare_exchange_strong(&s->host, &h, fresh)) return fresh;
  free(fresh);  // another thread was first; an unused mutex, condition or rwlock owns nothing
  return h;
}
static void *make_mutex(DarwinSync *s) { return new_mutex(s->sig == 0x32AAABA2 ? 2 : s->sig == 0x32AAABA1 ? 1 : 0); }
static void *make_cond(DarwinSync *s) { (void)s; pthread_cond_t *c = malloc(sizeof *c); pthread_cond_init(c, NULL); return c; }
static void *make_rwlock(DarwinSync *s) { (void)s; pthread_rwlock_t *l = malloc(sizeof *l); pthread_rwlock_init(l, NULL); return l; }
#define MUTEX(m) ((pthread_mutex_t *)host_of(m, make_mutex))
#define COND(c) ((pthread_cond_t *)host_of(c, make_cond))
#define RWLOCK(l) ((pthread_rwlock_t *)host_of(l, make_rwlock))
static int sh_mutexattr_init(DarwinSync *a) { a->sig = SIG_INIT; a->host = NULL; return 0; }
static int sh_mutexattr_settype(DarwinSync *a, int type) { a->host = (void *)(intptr_t)type; return 0; }
static int sh_attr_ok(void *a) { (void)a; return 0; }
static int sh_mutex_init(DarwinSync *m, DarwinSync *attr) {
  m->sig = SIG_INIT;
  atomic_store(&m->host, new_mutex(attr ? (int)(intptr_t)attr->host : 0));
  return 0;
}
static int sync_destroy(DarwinSync *s, int (*destroy)(void *)) {
  void *h = atomic_exchange(&s->host, NULL);
  s->sig = 0;
  if (h) { destroy(h); free(h); }
  return 0;
}
static int sh_mutex_destroy(DarwinSync *m) { return sync_destroy(m, (int (*)(void *))pthread_mutex_destroy); }
static int sh_mutex_lock(DarwinSync *m) { return to_darwin(pthread_mutex_lock(MUTEX(m))); }
static int sh_mutex_trylock(DarwinSync *m) { return to_darwin(pthread_mutex_trylock(MUTEX(m))); }
static int sh_mutex_unlock(DarwinSync *m) { return to_darwin(pthread_mutex_unlock(MUTEX(m))); }
static int sh_cond_init(DarwinSync *c, void *attr) { (void)attr; c->sig = SIG_INIT; atomic_store(&c->host, make_cond(c)); return 0; }
static int sh_cond_destroy(DarwinSync *c) { return sync_destroy(c, (int (*)(void *))pthread_cond_destroy); }
static int sh_cond_wait(DarwinSync *c, DarwinSync *m) { return to_darwin(pthread_cond_wait(COND(c), MUTEX(m))); }
static int cond_timedwait(DarwinSync *c, DarwinSync *m, const struct timespec *t) { return to_darwin(pthread_cond_timedwait(COND(c), MUTEX(m), t)); }
// Until a date: for as long as it is away when the wait begins, also when the clock stands still, so that every wait ends.
static int sh_cond_timedwait(DarwinSync *c, DarwinSync *m, const struct timespec *t) {
  if (!apx_clock_moved() || t->tv_nsec < 0 || t->tv_nsec > 999999999) return cond_timedwait(c, m, t);
  struct timespec wall = apx_wall(), at;
  clock_gettime(CLOCK_REALTIME, &at);
  int64_t away = t->tv_sec > wall.tv_sec + 4000000000 ? 4000000000 : t->tv_sec < wall.tv_sec - 1 ? -1 : t->tv_sec - wall.tv_sec;
  int64_t ns = at.tv_nsec + t->tv_nsec - wall.tv_nsec + 1000000000;
  at = (struct timespec){at.tv_sec + away - 1 + ns / 1000000000, ns % 1000000000};
  return cond_timedwait(c, m, &at);
}
static int sh_cond_timedwait_relative(DarwinSync *c, DarwinSync *m, const struct timespec *d) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  t.tv_sec += d->tv_sec;
  t.tv_nsec += d->tv_nsec;
  if (t.tv_nsec >= 1000000000) { t.tv_sec++; t.tv_nsec -= 1000000000; }
  return cond_timedwait(c, m, &t);
}
static int sh_cond_signal(DarwinSync *c) { return pthread_cond_signal(COND(c)); }
static int sh_cond_broadcast(DarwinSync *c) { return pthread_cond_broadcast(COND(c)); }
static int sh_rwlock_init(DarwinSync *l, void *attr) { (void)attr; l->sig = SIG_INIT; atomic_store(&l->host, make_rwlock(l)); return 0; }
static int sh_rwlock_destroy(DarwinSync *l) { return sync_destroy(l, (int (*)(void *))pthread_rwlock_destroy); }
static int sh_rwlock_rdlock(DarwinSync *l) { return to_darwin(pthread_rwlock_rdlock(RWLOCK(l))); }
static int sh_rwlock_wrlock(DarwinSync *l) { return to_darwin(pthread_rwlock_wrlock(RWLOCK(l))); }
static int sh_rwlock_tryrdlock(DarwinSync *l) { return to_darwin(pthread_rwlock_tryrdlock(RWLOCK(l))); }
static int sh_rwlock_trywrlock(DarwinSync *l) { return to_darwin(pthread_rwlock_trywrlock(RWLOCK(l))); }
static int sh_rwlock_unlock(DarwinSync *l) { return to_darwin(pthread_rwlock_unlock(RWLOCK(l))); }
static int sh_once(DarwinSync *o, void (*f)(void)) { return pthread_once((pthread_once_t *)&o->host, f); }

typedef struct { long sig; size_t stack; int detached; } DarwinAttr;
static int sh_attr_init(DarwinAttr *a) { *a = (DarwinAttr){.sig = SIG_INIT}; return 0; }
static int sh_attr_setdetachstate(DarwinAttr *a, int state) { a->detached = state == 2; return 0; }
static int sh_attr_setstacksize(DarwinAttr *a, size_t n) { a->stack = n; return 0; }
static int sh_attr_getstacksize(const DarwinAttr *a, size_t *n) { *n = a->stack ? a->stack : 512 << 10; return 0; }
static int sh_attr_getdetachstate(const DarwinAttr *a, int *state) { *state = a->detached ? 2 : 1; return 0; }
typedef struct { void *(*fn)(void *); void *arg; } Start;
static void *thread_main(void *p) {
  Start s = *(Start *)p;
  free(p);
  void *r = s.fn(s.arg);
  apx_autorelease_thread_exit();
  return r;
}
static int sh_pthread_create(pthread_t *t, const DarwinAttr *attr, void *(*fn)(void *), void *arg) {
  Start *s = malloc(sizeof *s);
  *s = (Start){fn, arg};
  pthread_attr_t a;
  pthread_attr_init(&a);
  if (attr && attr->detached) pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  if (attr && attr->stack) pthread_attr_setstacksize(&a, attr->stack < 262144 ? 262144 : attr->stack);
  int r = apx_thread_create(t, &a, thread_main, s);
  pthread_attr_destroy(&a);
  if (r) free(s);
  return to_darwin(r);
}
static int sh_pthread_join(pthread_t t, void **r) { return to_darwin(pthread_join(t, r)); }
static __thread char thread_name[64];  // Linux keeps 15 characters
static int sh_pthread_setname(const char *name) {
  snprintf(thread_name, sizeof thread_name, "%s", name ? name : "");
  char s[16];
  snprintf(s, sizeof s, "%s", thread_name);
  return pthread_setname_np(pthread_self(), s);
}
static int sh_pthread_getname(pthread_t t, char *out, size_t cap) {
  if (pthread_equal(t, pthread_self()) && *thread_name) { snprintf(out, cap, "%s", thread_name); return 0; }
  char s[16] = "";
  int r = pthread_getname_np(t, s, sizeof s);
  snprintf(out, cap, "%s", s);
  return to_darwin(r);
}
static int stack_of(pthread_t t, uint8_t **low, size_t *size) {
  pthread_attr_t a;
  int r = pthread_getattr_np(t, &a);
  if (r) return r;
  r = pthread_attr_getstack(&a, (void **)low, size);
  pthread_attr_destroy(&a);
  return r;
}
static void *pthread_get_stackaddr_np(pthread_t t) { uint8_t *low; size_t n; return stack_of(t, &low, &n) ? NULL : low + n; }  // its highest address
static size_t pthread_get_stacksize_np(pthread_t t) { uint8_t *low; size_t n; return stack_of(t, &low, &n) ? 0 : n; }
// Darwin gives keys 100 to 109 to Swift, whose support libraries in apps read them without a call: at 8 * key from the
// thread's register. On Linux that place belongs to the program's own thread-locals, so these are put there: the first
// variable of .tdata begins 16 bytes above the thread pointer. macho.c changes the register in Swift code.
enum { SWIFT_KEYS = 100, SWIFT_KEYS_END = 110 };
static __thread struct { uint8_t before[SWIFT_KEYS * 8 - 16]; void *v[SWIFT_KEYS_END - SWIFT_KEYS]; } reserved __attribute__((section(".tdata"), aligned(16))) = {{0}, {0}};
static void (*swift_destroy[SWIFT_KEYS_END - SWIFT_KEYS])(void *);
static pthread_key_t swift_key;  // set in a thread that has used one of them, whose end runs their destructors
#define IS_SWIFT_KEY(k) ((k) >= SWIFT_KEYS && (k) < SWIFT_KEYS_END)
bool apx_swift_keys_in_place(void) { return (uint8_t *)reserved.v - (uint8_t *)__builtin_thread_pointer() == SWIFT_KEYS * 8; }
static void swift_keys_end(void *unused) {
  (void)unused;
  for (int i = 0; i < SWIFT_KEYS_END - SWIFT_KEYS; i++) {
    void *v = reserved.v[i];
    reserved.v[i] = NULL;
    if (v && swift_destroy[i]) swift_destroy[i](v);
  }
}
static void make_swift_key(void) { pthread_key_create(&swift_key, swift_keys_end); }
static int pthread_key_init_np(int key, void (*destroy)(void *)) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  if (!IS_SWIFT_KEY(key)) return 22;  // EINVAL
  pthread_once(&once, make_swift_key);
  swift_destroy[key - SWIFT_KEYS] = destroy;
  return 0;
}
static void *sh_getspecific(unsigned long key) { return IS_SWIFT_KEY(key) ? reserved.v[key - SWIFT_KEYS] : pthread_getspecific((pthread_key_t)key); }
static int sh_setspecific(unsigned long key, const void *v) {
  if (!IS_SWIFT_KEY(key)) return to_darwin(pthread_setspecific((pthread_key_t)key, v));
  reserved.v[key - SWIFT_KEYS] = (void *)v;
  if (v && swift_destroy[key - SWIFT_KEYS]) pthread_setspecific(swift_key, &reserved);
  return 0;
}
static int sh_key_create(unsigned long *key, void (*destroy)(void *)) {
  pthread_key_t k;
  int r;
  do r = pthread_key_create(&k, destroy); while (!r && IS_SWIFT_KEY(k));  // such a key is not used for anything else
  *key = k;
  return to_darwin(r);
}
// glibc keeps a thread's kernel id in what a pthread_t points at, at a place found at start. Also the thread's Mach port.
static size_t tid_offset;
static uint32_t thread_id(pthread_t t) { return tid_offset ? *(uint32_t *)((uint8_t *)t + tid_offset) : 0; }
static uint32_t self_id(void) {
  static __thread uint32_t id;
  if (!id) id = (uint32_t)gettid();
  return id;
}
static int sh_threadid_np(pthread_t t, uint64_t *out) {
  if (!out) return 22;
  *out = t ? thread_id(t) : self_id();
  return 0;
}

static long futex(_Atomic uint32_t *a, int op, uint32_t v) { return syscall(SYS_futex, a, op | FUTEX_PRIVATE_FLAG, v, NULL, NULL, 0); }
static void lock_word(_Atomic uint32_t *l) {  // OSSpinLock: 0 free, 1 held, 2 held with waiters. Any thread may unlock it.
  uint32_t c = 0;
  if (atomic_compare_exchange_strong(l, &c, 1)) return;
  if (c != 2) c = atomic_exchange(l, 2);
  while (c) { futex(l, FUTEX_WAIT, 2); c = atomic_exchange(l, 2); }
}
static int trylock_word(_Atomic uint32_t *l) { uint32_t c = 0; return atomic_compare_exchange_strong(l, &c, 1); }
static void unlock_word(_Atomic uint32_t *l) { if (atomic_exchange(l, 0) == 2) futex(l, FUTEX_WAKE, 1); }
// os_unfair_lock: 0 free, or its owner, and the top bit when others wait. Only the owner may unlock it, and not lock it again.
#define WAITERS 0x80000000u
static void os_unfair_lock_lock(_Atomic uint32_t *l) {
  uint32_t me = self_id(), c = 0;
  if (atomic_compare_exchange_strong(l, &c, me)) return;
  if ((c & ~WAITERS) == me) apx_fail(134, "BUG IN CLIENT OF LIBPLATFORM: Trying to recursively lock an os_unfair_lock");
  for (;;) {
    if (!c) { if (atomic_compare_exchange_strong(l, &c, me | WAITERS)) return; continue; }  // there may be more of them
    if (!(c & WAITERS) && !atomic_compare_exchange_strong(l, &c, c | WAITERS)) continue;
    futex(l, FUTEX_WAIT, c | WAITERS);
    c = atomic_load(l);
  }
}
static int os_unfair_lock_trylock(_Atomic uint32_t *l) { uint32_t c = 0; return atomic_compare_exchange_strong(l, &c, self_id()); }
static void os_unfair_lock_unlock(_Atomic uint32_t *l) {
  if ((atomic_load(l) & ~WAITERS) != self_id()) apx_fail(134, "BUG IN CLIENT OF LIBPLATFORM: Unlock of an os_unfair_lock not owned by current thread");
  if (atomic_exchange(l, 0) & WAITERS) futex(l, FUTEX_WAKE, 1);
}
static void os_unfair_lock_assert_owner(_Atomic uint32_t *l) {
  if ((atomic_load(l) & ~WAITERS) != self_id()) apx_fail(134, "BUG IN CLIENT OF LIBPLATFORM: Assertion failed: Lock unexpectedly not owned by current thread");
}
static void os_unfair_lock_assert_not_owner(_Atomic uint32_t *l) {
  if ((atomic_load(l) & ~WAITERS) == self_id()) apx_fail(134, "BUG IN CLIENT OF LIBPLATFORM: Assertion failed: Lock unexpectedly owned by current thread");
}
// The same, which its owner may lock again: the lock and how often it was.
typedef struct { _Atomic uint32_t lock; uint32_t again; } RecursiveLock;
static void os_unfair_recursive_lock_lock_with_options(RecursiveLock *l, uint32_t options) {
  (void)options;
  if ((atomic_load(&l->lock) & ~WAITERS) == self_id()) { l->again++; return; }
  os_unfair_lock_lock(&l->lock);
}
static void os_unfair_recursive_lock_unlock(RecursiveLock *l) {
  if (l->again && (atomic_load(&l->lock) & ~WAITERS) == self_id()) { l->again--; return; }
  os_unfair_lock_unlock(&l->lock);
}

static int32_t OSAtomicAdd32(int32_t n, _Atomic int32_t *p) { return atomic_fetch_add(p, n) + n; }
static int32_t OSAtomicIncrement32(_Atomic int32_t *p) { return atomic_fetch_add(p, 1) + 1; }
static int32_t OSAtomicDecrement32(_Atomic int32_t *p) { return atomic_fetch_sub(p, 1) - 1; }
static int64_t OSAtomicAdd64(int64_t n, _Atomic int64_t *p) { return atomic_fetch_add(p, n) + n; }
static int64_t OSAtomicIncrement64(_Atomic int64_t *p) { return atomic_fetch_add(p, 1) + 1; }
static int64_t OSAtomicDecrement64(_Atomic int64_t *p) { return atomic_fetch_sub(p, 1) - 1; }
static int OSAtomicCompareAndSwap32(int32_t old, int32_t new, _Atomic int32_t *p) { return atomic_compare_exchange_strong(p, &old, new); }
static int OSAtomicCompareAndSwap64(int64_t old, int64_t new, _Atomic int64_t *p) { return atomic_compare_exchange_strong(p, &old, new); }
static int OSAtomicCompareAndSwapInt(int old, int new, _Atomic int32_t *p) { return OSAtomicCompareAndSwap32(old, new, p); }
#define BITS(name, op)                                                                                                           \
  static int32_t OSAtomic##name##32(uint32_t mask, _Atomic uint32_t *p) { uint32_t was = atomic_fetch_##op(p, mask); return (int32_t)(name##_OF(was, mask)); } \
  static int32_t OSAtomic##name##32Orig(uint32_t mask, _Atomic uint32_t *p) { return (int32_t)atomic_fetch_##op(p, mask); }
#define Or_OF(a, b) ((a) | (b))
#define And_OF(a, b) ((a) & (b))
#define Xor_OF(a, b) ((a) ^ (b))
BITS(Or, or) BITS(And, and) BITS(Xor, xor)
// Bit n is counted from the most significant one of each byte.
static int OSAtomicTestAndSet(uint32_t n, _Atomic uint8_t *p) { uint8_t bit = (uint8_t)(0x80 >> (n & 7)); return (atomic_fetch_or(p + (n >> 3), bit) & bit) != 0; }
static int OSAtomicTestAndClear(uint32_t n, _Atomic uint8_t *p) { uint8_t bit = (uint8_t)(0x80 >> (n & 7)); return (atomic_fetch_and(p + (n >> 3), (uint8_t)~bit) & bit) != 0; }
// A stack and a queue of nodes, whose link is at an offset in each. The head's second (third) word is its lock.
static void *_Atomic *link_at(void *node, size_t offset) { return (void *_Atomic *)((uint8_t *)node + offset); }
static void OSAtomicEnqueue(void **head, void *node, size_t offset) {
  lock_word((_Atomic uint32_t *)(head + 1));
  *link_at(node, offset) = head[0];
  head[0] = node;
  unlock_word((_Atomic uint32_t *)(head + 1));
}
static void *OSAtomicDequeue(void **head, size_t offset) {
  lock_word((_Atomic uint32_t *)(head + 1));
  void *node = head[0];
  if (node) head[0] = *link_at(node, offset);
  unlock_word((_Atomic uint32_t *)(head + 1));
  return node;
}
static void OSAtomicFifoEnqueue(void **head, void *node, size_t offset) {  // first, last, lock
  lock_word((_Atomic uint32_t *)(head + 2));
  *link_at(node, offset) = NULL;
  if (head[0]) *link_at(head[1], offset) = node;
  else head[0] = node;
  head[1] = node;
  unlock_word((_Atomic uint32_t *)(head + 2));
}
static void *OSAtomicFifoDequeue(void **head, size_t offset) {
  lock_word((_Atomic uint32_t *)(head + 2));
  void *node = head[0];
  if (node) head[0] = *link_at(node, offset);
  if (!head[0]) head[1] = NULL;
  unlock_word((_Atomic uint32_t *)(head + 2));
  return node;
}
static void OSMemoryBarrier(void) { atomic_thread_fence(memory_order_seq_cst); }

// ---- Strings, sorting, math ----
static void memset_pattern(void *dst, const void *pat, size_t n, size_t k) {
  uint8_t *d = dst;
  for (; n >= k; n -= k, d += k) memcpy(d, pat, k);
  memcpy(d, pat, n);
}
static void memset_pattern4(void *d, const void *p, size_t n) { memset_pattern(d, p, n, 4); }
static void memset_pattern8(void *d, const void *p, size_t n) { memset_pattern(d, p, n, 8); }
static void memset_pattern16(void *d, const void *p, size_t n) { memset_pattern(d, p, n, 16); }
static void *sh_realloc(void *p, size_t n) { return realloc(p, n ? n : 1); }  // never frees: Darwin gives a small object for 0
static void *reallocf(void *p, size_t n) { void *q = sh_realloc(p, n); if (!q) free(p); return q; }
static size_t sh_strlcpy_chk(char *d, const char *s, size_t n, size_t cap) { return strlcpy(d, s, n < cap ? n : cap); }
static size_t sh_strlcat_chk(char *d, const char *s, size_t n, size_t cap) { return strlcat(d, s, n < cap ? n : cap); }
static int sh_vsnprintf_chk(char *s, size_t n, int flag, size_t cap, const char *fmt, char *ap) { (void)flag; return sh_snprintf(s, n < cap ? n : cap, fmt, ap); }
static int sh_vsprintf_chk(char *s, int flag, size_t cap, const char *fmt, char *ap) { (void)flag; return sh_snprintf(s, cap, fmt, ap); }
extern void *__memcpy_chk(void *, const void *, size_t, size_t), *__memmove_chk(void *, const void *, size_t, size_t), *__memset_chk(void *, int, size_t, size_t);
extern char *__strcpy_chk(char *, const char *, size_t), *__strcat_chk(char *, const char *, size_t), *__strncpy_chk(char *, const char *, size_t, size_t), *__strncat_chk(char *, const char *, size_t, size_t), *__stpcpy_chk(char *, const char *, size_t);
static int block_compare(const void *a, const void *b, void *block) {
  return ((int (*)(void *, const void *, const void *))(void *)((ApxBlock *)block)->invoke)(block, a, b);
}
static void qsort_b(void *base, size_t n, size_t size, void *block) { qsort_r(base, n, size, block_compare, block); }
static int darwin_compare(const void *a, const void *b, void *ctx) {
  void **c = ctx;
  return ((int (*)(void *, const void *, const void *))c[1])(c[0], a, b);
}
// Darwin's qsort_r takes the context before the comparator and passes it first.
static void sh_qsort_r(void *base, size_t n, size_t size, void *ctx, void *cmp) { void *c[] = {ctx, cmp}; qsort_r(base, n, size, darwin_compare, c); }
typedef struct { double s, c; } Double2;
typedef struct { float s, c; } Float2;
static Double2 sh_sincos(double x) { Double2 r; sincos(x, &r.s, &r.c); return r; }
static Float2 sh_sincosf(float x) { Float2 r; sincosf(x, &r.s, &r.c); return r; }
static Double2 sh_sincospi(double x) {  // exact at multiples of a half, which is what these functions are for
  double r = fmod(fabs(x), 2);  // NaN for an infinity
  int q = isnan(r) ? 0 : (int)(r * 2 + 0.5);
  Double2 t = sh_sincos(M_PI * (r - q * 0.5));
  switch (q & 3) { case 1: t = (Double2){t.c, -t.s}; break; case 2: t = (Double2){-t.s, -t.c}; break; case 3: t = (Double2){-t.c, t.s}; }
  if (signbit(x)) t.s = -t.s;
  return (Double2){t.s + 0.0, t.c + 0.0};
}
static Float2 sh_sincospif(float x) { Double2 r = sh_sincospi(x); return (Float2){(float)r.s, (float)r.c}; }
static double sh_sinpi(double x) { return sh_sincospi(x).s; }
static double sh_cospi(double x) { return sh_sincospi(x).c; }
static double sh_tanpi(double x) { Double2 t = sh_sincospi(x); return t.s / t.c; }
static float sh_tanpif(float x) { return (float)sh_tanpi(x); }
static float sh_sinpif(float x) { return (float)sh_sincospi(x).s; }
static float sh_cospif(float x) { return (float)sh_sincospi(x).c; }
static int sh_fpclassify(double x) {
  switch (fpclassify(x)) { case FP_NAN: return 1; case FP_INFINITE: return 2; case FP_ZERO: return 3; case FP_SUBNORMAL: return 5; default: return 4; }
}

static int sh_fpclassifyf(float x) { return fpclassify(x) == FP_SUBNORMAL ? 5 : sh_fpclassify((double)x); }
static int sh_isnan(double x) { return isnan(x) != 0; }
static int sh_isnanf(float x) { return isnan(x) != 0; }
static int sh_isinf(double x) { return isinf(x) != 0; }
static int sh_isfinite(double x) { return isfinite(x) != 0; }

// Apple's functions take any int, such as a character of an NSString; glibc's read a table of 384.
#define CT(n) static int sh_##n(int c) { return c >= 0 && c < 128 && n(c); }
CT(isalnum) CT(isalpha) CT(isblank) CT(iscntrl) CT(isdigit) CT(isgraph) CT(islower) CT(isprint) CT(ispunct) CT(isspace) CT(isupper) CT(isxdigit)
static int sh_tolower(int c) { return c >= 'A' && c <= 'Z' ? c + 32 : c; }
static int sh_toupper(int c) { return c >= 'a' && c <= 'z' ? c - 32 : c; }

// Apple's ctype.h reads this table inline.
static struct {
  char magic[8], encoding[32]; void *sget, *sput; int32_t invalid; uint32_t type[256]; int32_t lower[256], upper[256];
  uint8_t rest[256];
} rune_locale = {.magic = "RuneMagA"};
static void *current_rune_locale = &rune_locale;
int apx_ascii_mask(int c, unsigned long mask) { return (int)(rune_locale.type[c] & mask); }
static int sh_maskrune(int c, unsigned long mask) { return c >= 0 && c < 128 ? apx_ascii_mask(c, mask) : apx_wide_mask(c, mask); }
static int lower_rune(int c) { return c >= 0 && c < 128 ? sh_tolower(c) : apx_wide_lower(c); }
static int upper_rune(int c) { return c >= 0 && c < 128 ? sh_toupper(c) : apx_wide_upper(c); }

// ---- Process ----
void sh_exit(int code) { apx_exit_begins(code); apx_exit(code, "the app called exit"); }
static void sh_quick_exit(int code) { apx_exit(code, "the app called _exit"); }
static void sh_assert_rtn(const char *fn, const char *file, int line, const char *expr) {
  apx_fail(134, "Assertion failed: (%s), function %s, file %s, line %d.", expr, fn ? fn : "?", file, line);
}
static void sh_stack_chk_fail(void) { apx_fail(134, "stack buffer overflow"); }
static uint64_t stack_guard;
static int sh_system(const char *cmd) { (void)cmd; errno = EPERM; return -1; }
static int get_executable_path(char *buf, uint32_t *size) {
  uint32_t n = (uint32_t)strlen(apx_argv[0]) + 1;
  if (*size < n) { *size = n; return -1; }
  memcpy(buf, apx_argv[0], n);
  return 0;
}
static char ***ns_environ(void) { return &environ; }
static int *ns_argc(void) { return &apx_argc; }
static char ***ns_argv(void) { return &apx_argv; }
static uint32_t image_count(void) { return (uint32_t)apx_image_count; }
static const char *image_name(uint32_t i) { ApxImage *img = apx_image_by_index(i); return img ? img->path : NULL; }
static const void *image_header(uint32_t i) { ApxImage *img = apx_image_by_index(i); return img ? img->text : NULL; }
static intptr_t image_slide(uint32_t i) { ApxImage *img = apx_image_by_index(i); return img ? img->slide : 0; }
// UNDOCUMENTED what it says for a library that is not an image of its own here, as the system's are: nothing.
static const void *dlopen_image_header(void *handle) {
  for (int i = 0; i < apx_image_count; i++) if (apx_images[i] == handle) return apx_images[i]->text;
  return NULL;
}
static __thread char dl_error[256];
static __thread bool dl_failed;
static void *sh_dlopen(const char *path, int mode) {
  // The system's libraries are in images of ours, all of which RTLD_DEFAULT (-2) finds. JavaScriptCore is one that answers for itself.
  bool script = path && strstr(path, "/JavaScriptCore.framework/");
  if (!path || (!script && !strncmp(path, "/System/Library/Frameworks/", 27)) || !strncmp(path, "/usr/lib/", 9)) {
    if (path && !(mode & 0x10)) apx_kit_open(path);
    return (void *)-2;
  }
  void *img = apx_image_open(path, !(mode & 0x10), dl_error, sizeof dl_error);  // RTLD_NOLOAD
  if (!img) dl_failed = true;
  return img;
}
static void *sh_dlsym(void *handle, const char *name) {
  char sym[512];
  snprintf(sym, sizeof sym, "_%s", name);
  void *p = NULL;
  ApxImage *img = NULL;
  for (int i = 0; i < apx_image_count && !img; i++) if (apx_images[i] == handle) img = apx_images[i];
  if (img) {
    p = apx_image_export(img, sym);
    for (int i = 0; i < img->ndeps && !p; i++) if (img->deps[i]) p = apx_image_export(img->deps[i], sym);
  } else {
    p = apx_find_symbol(sym);
  }
  if (!p) { dl_failed = true; snprintf(dl_error, sizeof dl_error, "dlsym(%s): symbol not found", name); }
  return p;
}
static int sh_dladdr(const void *pc, Dl_info *d) {
  const char *name;
  const uint8_t *start = NULL;
  ApxImage *img = apx_image_at(pc, &name, &start);
  if (!img) return dladdr(pc, d);
  *d = (Dl_info){.dli_fname = img->path, .dli_fbase = img->text, .dli_sname = name, .dli_saddr = (void *)start};
  return 1;
}
static bool sh_dlopen_preflight(const char *path) {
  char why[8];
  return !strncmp(path, "/System/Library/Frameworks/", 27) || !strncmp(path, "/usr/lib/", 9) || !access(path, R_OK) || apx_image_open(path, false, why, sizeof why);
}
static char *sh_dlerror(void) { if (!dl_failed) return NULL; dl_failed = false; return dl_error; }
static int sh_dlclose(void *h) { (void)h; return 0; }

// ---- os_log: the compiler packs the arguments into a buffer: {flags, count}, then {kind, size, bytes} each ----
typedef struct OsLog { void *isa; const char *subsystem, *category; struct OsLog *next; } OsLog;
static OsLog os_log_default, os_log_disabled;
static void *os_log_create(const char *subsystem, const char *category) {
  extern ObjcClass *apx_os_log_class(void);
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  static OsLog *all;  // the same log for the same names, and it is never freed, as on iOS
  if (!subsystem) subsystem = "";
  if (!category) category = "";
  pthread_mutex_lock(&lock);
  OsLog *l = all;
  while (l && (strcmp(l->subsystem, subsystem) || strcmp(l->category, category))) l = l->next;
  if (!l) {
    l = (OsLog *)class_createInstance(apx_os_log_class(), sizeof *l - sizeof(void *));
    l->subsystem = strdup(subsystem);
    l->category = strdup(category);
    l->next = all;
    all = l;
  }
  pthread_mutex_unlock(&lock);
  return l;
}
static int os_log_type_enabled(void *log, uint8_t type) { (void)type; return log && log != &os_log_disabled; }
static void os_log_impl(void *dso, OsLog *log, uint8_t type, const char *fmt, const uint8_t *buf, uint32_t size) {
  (void)dso; (void)type;
  if (!log || log == &os_log_disabled) return;
  char line[4096];
  size_t n = 0;
  const uint8_t *p = buf + 2, *end = buf + size;
#define ROOM (sizeof line - n)
#define ADD(...) do { int k_ = snprintf(line + n, ROOM, __VA_ARGS__); if (k_ > 0) n += (size_t)k_ < ROOM ? (size_t)k_ : ROOM - 1; } while (0)
  if (log && log != &os_log_default && log->category) ADD("[%s:%s] ", log->subsystem, log->category);
  while (*fmt && n + 1 < sizeof line) {
    if (*fmt != '%') { line[n++] = *fmt++; line[n] = 0; continue; }
    if (fmt[1] == '%') { ADD("%%"); fmt += 2; continue; }
    char spec[64];
    size_t s = 0;
    int star = -1;
    bool wide = false;
    spec[s++] = *fmt++;
    while (p + 2 <= end && *p >> 4 == 7) p += 2 + p[1];  // how to mask the value
    if (*fmt == '{') { while (*fmt && *fmt != '}') fmt++; if (*fmt) fmt++; }
    for (; *fmt && !strchr("diouxXeEfFgGaAcCsSpP@m", *fmt); fmt++) {
      if (strchr("lqjzt", *fmt)) wide = true;
      else if (*fmt == '*') {
        if (p + 6 <= end) { memcpy(&star, p + 2, 4); p += 2 + p[1]; }
        if (star >= 0 && s < 40) s += (size_t)snprintf(spec + s, sizeof spec - s, "%d", star);
      } else if (s < 40 && !strchr("hL", *fmt)) spec[s++] = *fmt;
    }
    if (!*fmt) break;
    char c = *fmt++;
    if (p + 2 <= end && *p >> 4 == 1) p += 2 + p[1];  // a precision that the format spells out too
    if (c == 'm') { ADD("%s", sh_strerror(*sh_error())); if (p + 2 <= end) p += 2 + p[1]; continue; }
    if (p + 2 > end || p + 2 + p[1] > end) { ADD("<missing>"); continue; }
    uint8_t len = p[1];
    uint64_t v = 0;
    memcpy(&v, p + 2, len < 8 ? len : 8);
    p += 2 + len;
    if (c == '@') {
      const char *text = "(null)";
      void *pool = objc_autoreleasePoolPush();
      if (v) {
        id d = ((id (*)(id, SEL))objc_msgSend)((id)v, sel_registerName("description"));
        text = ((const char *(*)(id, SEL))objc_msgSend)(d, sel_registerName("UTF8String"));
      }
      ADD("%s", text ? text : "(null)");
      objc_autoreleasePoolPop(pool);
      continue;
    }
    if (c == 's') { spec[s++] = 's'; spec[s] = 0; ADD(spec, v ? (const char *)v : "(null)"); continue; }
    if (strchr("eEfFgGaA", c)) { double d; memcpy(&d, &v, 8); spec[s++] = c; spec[s] = 0; ADD(spec, d); continue; }
    if (c == 'p') { ADD("%#llx", (unsigned long long)v); continue; }
    if (c == 'P' || c == 'S' || c == 'C') { ADD("<%c>", c); continue; }
    if ((c == 'd' || c == 'i') && !wide && len == 4) v = (uint64_t)(int64_t)(int32_t)v;
    if (c == 'c') { ADD("%c", (int)v); continue; }
    s += (size_t)snprintf(spec + s, sizeof spec - s, "ll%c", c);
    ADD(spec, (unsigned long long)v);
  }
#undef ADD
#undef ROOM
  apx_log(line);
}

static FILE *file_in, *file_out, *file_err;
static uint32_t mach_task_self_ = 1;
static uint64_t vm_page_size;
__attribute__((constructor)) static void init(void) {
  file_in = stdin; file_out = stdout; file_err = stderr;
  vm_page_size = (uint64_t)sysconf(_SC_PAGESIZE);
  clock_gettime(CLOCK_REALTIME, &launched);
  for (size_t i = 64; i < 1024 && !tid_offset; i += 4) if (*(uint32_t *)((uint8_t *)pthread_self() + i) == (uint32_t)gettid()) tid_offset = i;
  if (getrandom(&stack_guard, sizeof stack_guard, 0) != sizeof stack_guard) stack_guard = 0x5a17c3;
  stack_guard &= ~0xffull;  // a string overrun stops at the zero
  for (int c = 0; c < 256; c++) {
    uint32_t t = 0;
    if (c < 128) {
      if (isalpha(c)) t |= 0x100;
      if (iscntrl(c)) t |= 0x200;
      if (isdigit(c)) t |= 0x400 | 0x400000 | (uint32_t)(c - '0');
      if (isgraph(c)) t |= 0x800;
      if (islower(c)) t |= 0x1000;
      if (ispunct(c)) t |= 0x2000;
      if (isspace(c)) t |= 0x4000;
      if (isupper(c)) t |= 0x8000;
      if (isxdigit(c)) t |= 0x10000;
      if (isblank(c)) t |= 0x20000;
      if (isprint(c)) t |= 0x40000;
    }
    rune_locale.type[c] = t;
    rune_locale.lower[c] = c < 128 ? tolower(c) : c;
    rune_locale.upper[c] = c < 128 ? toupper(c) : c;
  }
}
// Probes nothing: Linux grows the main stack by itself, and thread stacks are mapped whole. Must keep every register.
__asm__(".text\n.type sh_chkstk, %function\nsh_chkstk: ret\n");
extern void sh_chkstk(void);

#define AS(name, fn) {name, (void *)fn}
#define FF(n) X(n) X(n##f)
const ApxSym apx_syms_libc[] = {
    // SYMBOLS-BEGIN
    // ctype
    AS("_isalnum", sh_isalnum), AS("_isalpha", sh_isalpha), X(isascii) AS("_isblank", sh_isblank), AS("_iscntrl", sh_iscntrl),
    AS("_isdigit", sh_isdigit), AS("_isgraph", sh_isgraph), AS("_islower", sh_islower), AS("_isprint", sh_isprint),
    AS("_ispunct", sh_ispunct), AS("_isspace", sh_isspace), AS("_isupper", sh_isupper), AS("_isxdigit", sh_isxdigit),
    AS("_isnumber", sh_isdigit), AS("_ishexnumber", sh_isxdigit), AS("_tolower", sh_tolower), AS("_toupper", sh_toupper),
    AS("___tolower", lower_rune), AS("___toupper", upper_rune), AS("___maskrune", sh_maskrune), {"__DefaultRuneLocale", &rune_locale},
    {"__CurrentRuneLocale", &current_rune_locale},
    // string
    X(memcpy) X(memmove) X(memset) X(memchr) X(memmem) X(memcmp) X(strcmp) X(strncmp) X(strcasecmp) X(strncasecmp)
    X(strcoll) X(strlen) X(strnlen) X(strspn) X(strcspn) X(strlcpy) X(strlcat) X(strcpy) X(strncpy) X(strcat) X(strncat)
    X(strchr) X(strrchr) X(strstr) X(strcasestr) X(strpbrk) X(strdup) X(strndup) X(strtok) X(strtok_r) X(strsep) X(stpcpy)
    X(stpncpy) X(strxfrm) AS("_strerror", sh_strerror), AS("_strerror_r", sh_strerror_r), X(bzero) AS("___bzero", bzero),
    X(bcmp) X(bcopy) X(index) X(rindex) X(ffs)
    X(memset_pattern4) X(memset_pattern8) X(memset_pattern16) X(__memcpy_chk) X(__memmove_chk) X(__memset_chk)
    X(__strcpy_chk) X(__strcat_chk) X(__strncpy_chk) X(__strncat_chk) X(__stpcpy_chk) AS("___strlcpy_chk", sh_strlcpy_chk),
    AS("___strlcat_chk", sh_strlcat_chk),
    // stdio
    {"___stdinp", &file_in}, {"___stdoutp", &file_out}, {"___stderrp", &file_err},
    AS("_printf", apx_va_printf), AS("_fprintf", apx_va_fprintf), AS("_sprintf", apx_va_sprintf),
    AS("_snprintf", apx_va_snprintf), AS("_asprintf", apx_va_asprintf), AS("_sscanf", apx_va_sscanf),
    AS("_fscanf", apx_va_fscanf), AS("_dprintf", apx_va_dprintf), AS("_scanf", apx_va_scanf),
    AS("_vfscanf", sh_fscanf), AS("_vscanf", sh_scanf), AS("_vdprintf", sh_dprintf), AS("___sprintf_chk", apx_va_sprintf_chk),
    AS("___snprintf_chk", apx_va_snprintf_chk), AS("___fprintf_chk", apx_va_fprintf_chk), AS("___printf_chk", apx_va_printf_chk),
    AS("_vprintf", sh_printf), AS("_vfprintf", sh_fprintf), AS("_vsprintf", sh_sprintf), AS("_vsnprintf", sh_snprintf),
    AS("_vasprintf", sh_asprintf), AS("_vsscanf", sh_sscanf), AS("___vsnprintf_chk", sh_vsnprintf_chk),
    AS("___vsprintf_chk", sh_vsprintf_chk),
    X(puts) X(putchar) X(fputs) X(fputc) X(putc) AS("_fopen", sh_fopen), X(fdopen) AS("_fopen$DARWIN_EXTSN", sh_fopen), AS("_fdopen$DARWIN_EXTSN", fdopen), AS("_freopen", sh_freopen), X(fclose) X(fflush) X(feof) X(ferror) X(clearerr)
    X(fseek) X(fseeko) X(fgetc) X(getc) X(getchar) X(ungetc) X(fileno) X(ftell) X(ftello) X(rewind) AS("_perror", sh_perror), X(fread) X(fwrite)
    X(fgets) X(getline) AS("_remove", sh_remove), AS("_rename", sh_rename), X(setvbuf) X(tmpfile) X(fmemopen) X(open_memstream)
    // stdlib
    X(malloc) X(calloc) AS("_realloc", sh_realloc), X(reallocf) X(free) X(posix_memalign) X(aligned_alloc) X(valloc)
    AS("_malloc_size", malloc_usable_size), X(abort) AS("_exit", sh_exit), AS("__Exit", sh_quick_exit), X(atoi) X(atol) X(atoll) X(atof)
    X(abs) X(labs) X(llabs) X(rand) X(rand_r) X(random) X(drand48) X(lrand48) X(srand) X(srandom) X(srand48) X(strtod) X(strtof)
    X(strtol) X(strtoul) X(strtoll) X(strtoull) X(strtoimax) X(strtoumax) X(arc4random) X(arc4random_uniform) X(arc4random_buf)
    X(getentropy) X(qsort) X(qsort_b) AS("_qsort_r", sh_qsort_r), X(bsearch) X(getenv) X(setenv) X(unsetenv) X(realpath)
    AS("_realpath$DARWIN_EXTSN", realpath), X(mkdtemp) X(mkstemp) X(div) X(ldiv) AS("_system", sh_system),
    // errno, files
    {"_sys_errlist", (void *)messages}, {"_sys_nerr", (void *)&message_count}, AS("___error", sh_error), AS("_open", apx_va_open), AS("_openat", apx_va_openat), AS("_fcntl", apx_va_fcntl),
    AS("_ioctl", apx_va_ioctl), AS("_close", sh_close), AS("_unlink", sh_unlink), AS("_rmdir", sh_rmdir), X(link) X(symlink) X(readlink) X(access) X(fsync) X(ftruncate) AS("_truncate", sh_truncate),
    X(chdir) X(isatty) AS("_gethostname", sh_gethostname), X(read) X(write) X(pread) X(pwrite) X(readv) X(writev) X(lseek) AS("_dup", sh_dup), AS("_dup2", sh_dup2), X(pipe)
    X(getcwd) X(umask) AS("_stat", sh_stat), AS("_lstat", sh_lstat), AS("_fstat", sh_fstat), AS("_fstatat", sh_fstatat), AS("_mkdir", sh_mkdir),
    AS("_chmod", sh_chmod), AS("_opendir", sh_opendir), AS("_readdir", sh_readdir), AS("_closedir", sh_closedir),
    AS("_rewinddir", sh_rewinddir), AS("_dirfd", sh_dirfd), AS("_telldir", sh_telldir), AS("_seekdir", sh_seekdir), AS("_fdopendir", sh_fdopendir),
    AS("_readdir_r", sh_readdir_r), AS("_alphasort", sh_alphasort), AS("_scandir", sh_scandir), AS("_mmap", sh_mmap), X(munmap) X(mprotect) AS("_madvise", sh_madvise), AS("_posix_madvise", sh_posix_madvise), AS("_msync", sh_msync),
    AS("_sysconf", sh_sysconf), X(getpagesize) {"_vm_page_size", &vm_page_size}, X(flock)
    // process
    X(getpid) X(getppid) X(getuid) X(geteuid) X(getgid) X(getegid) AS("__exit", sh_quick_exit), X(usleep) X(sleep)
    AS("___assert_rtn", sh_assert_rtn), AS("___stack_chk_fail", sh_stack_chk_fail), {"___stack_chk_guard", &stack_guard},
    AS("___chkstk_darwin", sh_chkstk), {"_environ", &environ},
    AS("__NSGetExecutablePath", get_executable_path), AS("__NSGetEnviron", ns_environ), AS("__NSGetArgc", ns_argc),
    AS("__NSGetArgv", ns_argv), AS("__dyld_image_count", image_count), AS("__dyld_get_image_name", image_name),
    AS("__dyld_get_image_header", image_header), AS("__dyld_get_dlopen_image_header", dlopen_image_header), AS("__dyld_get_image_vmaddr_slide", image_slide),
    AS("_dlopen", sh_dlopen), AS("_dlsym", sh_dlsym), AS("_dlerror", sh_dlerror), AS("_dlclose", sh_dlclose), AS("_dladdr", sh_dladdr),
    AS("_dlopen_preflight", sh_dlopen_preflight),
    AS("_setjmp", apx_setjmp), AS("__setjmp", apx_setjmp), AS("_longjmp", apx_longjmp), AS("__longjmp", apx_longjmp),
    AS("_sigsetjmp", apx_setjmp), AS("_siglongjmp", apx_longjmp),
    // time, device
    AS("_time", sh_time), X(mktime) X(timegm) X(clock) X(difftime) X(gmtime) X(localtime) X(gmtime_r) X(localtime_r) X(strftime) X(strptime)
    X(nanosleep) X(tzset) AS("_gettimeofday", sh_gettimeofday), X(asctime) X(ctime) AS("_clock_gettime", sh_clock_gettime), AS("_timespec_get", sh_timespec_get), AS("_clock_getres", sh_clock_getres),
    {"_timezone", &timezone}, {"_daylight", &daylight}, {"_tzname", tzname},
    AS("_clock_gettime_nsec_np", sh_clock_gettime_nsec_np), X(mach_absolute_time) AS("_mach_continuous_time", mach_absolute_time),
    X(mach_timebase_info) X(mach_wait_until) {"_mach_task_self_", &mach_task_self_}, X(sysctl) X(sysctlbyname) X(sysctlnametomib)
    AS("__availability_version_check", sh_availability_version_check), AS("___isPlatformVersionAtLeast", sh_isPlatformVersionAtLeast),
    AS("___isOSVersionAtLeast", sh_isOSVersionAtLeast), X(os_system_version_get_current_version)
    AS("_uname", sh_uname),
    // threads, locks, atomics
    AS("_pthread_mutex_init", sh_mutex_init), AS("_pthread_mutex_destroy", sh_mutex_destroy), AS("_pthread_mutex_lock", sh_mutex_lock),
    AS("_pthread_mutex_trylock", sh_mutex_trylock), AS("_pthread_mutex_unlock", sh_mutex_unlock),
    AS("_pthread_mutexattr_init", sh_mutexattr_init), AS("_pthread_mutexattr_settype", sh_mutexattr_settype),
    AS("_pthread_mutexattr_destroy", sh_attr_ok), AS("_pthread_cond_init", sh_cond_init), AS("_pthread_cond_destroy", sh_cond_destroy),
    AS("_pthread_cond_wait", sh_cond_wait), AS("_pthread_cond_timedwait", sh_cond_timedwait),
    AS("_pthread_cond_timedwait_relative_np", sh_cond_timedwait_relative), AS("_pthread_cond_signal", sh_cond_signal),
    AS("_pthread_cond_broadcast", sh_cond_broadcast), AS("_pthread_rwlock_init", sh_rwlock_init),
    AS("_pthread_rwlock_destroy", sh_rwlock_destroy), AS("_pthread_rwlock_rdlock", sh_rwlock_rdlock),
    AS("_pthread_rwlock_wrlock", sh_rwlock_wrlock), AS("_pthread_rwlock_tryrdlock", sh_rwlock_tryrdlock),
    AS("_pthread_rwlock_trywrlock", sh_rwlock_trywrlock), AS("_pthread_rwlock_unlock", sh_rwlock_unlock),
    AS("_pthread_once", sh_once), AS("_pthread_create", sh_pthread_create), AS("_pthread_join", sh_pthread_join), X(pthread_detach)
    X(pthread_equal) X(pthread_self) X(pthread_exit) AS("_pthread_main_np", apx_is_main_thread), AS("_pthread_setname_np", sh_pthread_setname),
    AS("_pthread_getname_np", sh_pthread_getname), AS("_pthread_mach_thread_np", thread_id), AS("_mach_thread_self", self_id),
    X(pthread_get_stackaddr_np) X(pthread_get_stacksize_np) AS("_pthread_attr_getstacksize", sh_attr_getstacksize),
    AS("_pthread_attr_getdetachstate", sh_attr_getdetachstate),
    AS("_pthread_threadid_np", sh_threadid_np), AS("_pthread_attr_init", sh_attr_init), AS("_pthread_attr_destroy", sh_attr_ok),
    AS("_pthread_attr_setdetachstate", sh_attr_setdetachstate), AS("_pthread_attr_setstacksize", sh_attr_setstacksize),
    AS("_pthread_key_create", sh_key_create), X(pthread_key_delete) X(pthread_key_init_np) AS("_pthread_setspecific", sh_setspecific),
    AS("_pthread_getspecific", sh_getspecific), X(sched_yield) AS("_pthread_yield_np", sched_yield),
    X(os_unfair_lock_lock) X(os_unfair_lock_trylock) X(os_unfair_lock_unlock)
    AS("_os_unfair_lock_lock_with_options", os_unfair_lock_lock),
    X(os_unfair_recursive_lock_lock_with_options) X(os_unfair_recursive_lock_unlock)
    X(os_unfair_lock_assert_owner) X(os_unfair_lock_assert_not_owner)
    AS("_OSSpinLockLock", lock_word), AS("_OSSpinLockTry", trylock_word), AS("_OSSpinLockUnlock", unlock_word),
    X(OSAtomicAdd32) X(OSAtomicIncrement32) X(OSAtomicDecrement32) X(OSAtomicAdd64) X(OSAtomicIncrement64) X(OSAtomicDecrement64)
    X(OSAtomicCompareAndSwap32) X(OSAtomicCompareAndSwap64) X(OSMemoryBarrier) AS("_OSAtomicAdd32Barrier", OSAtomicAdd32),
    AS("_OSAtomicAdd64Barrier", OSAtomicAdd64), X(OSAtomicCompareAndSwapInt) AS("_OSAtomicCompareAndSwapIntBarrier", OSAtomicCompareAndSwapInt),
    AS("_OSAtomicCompareAndSwapLong", OSAtomicCompareAndSwap64), AS("_OSAtomicCompareAndSwapLongBarrier", OSAtomicCompareAndSwap64),
    X(OSAtomicOr32) X(OSAtomicOr32Orig) X(OSAtomicAnd32) X(OSAtomicAnd32Orig) X(OSAtomicXor32) X(OSAtomicXor32Orig)
    AS("_OSAtomicOr32Barrier", OSAtomicOr32), AS("_OSAtomicOr32OrigBarrier", OSAtomicOr32Orig), AS("_OSAtomicAnd32Barrier", OSAtomicAnd32),
    AS("_OSAtomicAnd32OrigBarrier", OSAtomicAnd32Orig), AS("_OSAtomicXor32Barrier", OSAtomicXor32),
    AS("_OSAtomicXor32OrigBarrier", OSAtomicXor32Orig), X(OSAtomicTestAndSet) X(OSAtomicTestAndClear)
    X(OSAtomicEnqueue) X(OSAtomicDequeue) X(OSAtomicFifoEnqueue) X(OSAtomicFifoDequeue)
    AS("_OSAtomicTestAndSetBarrier", OSAtomicTestAndSet), AS("_OSAtomicTestAndClearBarrier", OSAtomicTestAndClear),
    AS("_OSAtomicIncrement32Barrier", OSAtomicIncrement32), AS("_OSAtomicDecrement32Barrier", OSAtomicDecrement32),
    AS("_OSAtomicIncrement64Barrier", OSAtomicIncrement64), AS("_OSAtomicDecrement64Barrier", OSAtomicDecrement64),
    AS("_OSAtomicCompareAndSwap32Barrier", OSAtomicCompareAndSwap32), AS("_OSAtomicCompareAndSwap64Barrier", OSAtomicCompareAndSwap64),
    AS("_OSAtomicCompareAndSwapPtr", OSAtomicCompareAndSwap64), AS("_OSAtomicCompareAndSwapPtrBarrier", OSAtomicCompareAndSwap64),
    // math
    FF(acos) FF(asin) FF(atan) FF(cos) FF(sin) FF(tan) FF(acosh) FF(asinh) FF(atanh) FF(cosh) FF(sinh) FF(tanh) FF(exp) FF(exp2)
    FF(expm1) FF(log) FF(log10) FF(log2) FF(log1p) FF(logb) FF(cbrt) FF(fabs) FF(sqrt) FF(erf) FF(erfc) FF(lgamma) FF(tgamma)
    FF(ceil) FF(floor) FF(nearbyint) FF(rint) FF(round) FF(trunc) FF(atan2) FF(pow) FF(hypot) FF(fmod) FF(remainder) FF(copysign)
    FF(fdim) FF(fmax) FF(fmin) FF(nextafter) FF(fma) FF(modf) FF(frexp) FF(ldexp) FF(scalbn) FF(lround) FF(lrint) FF(llround) FF(llrint)
    FF(ilogb) FF(remquo) AS("___exp10", exp10), AS("___exp10f", exp10f),
    AS("___sincos_stret", sh_sincos), AS("___sincosf_stret", sh_sincosf), AS("___sincospi_stret", sh_sincospi),
    AS("___sincospif_stret", sh_sincospif), AS("___sinpi", sh_sinpi), AS("___cospi", sh_cospi), AS("___tanpi", sh_tanpi), AS("___tanpif", sh_tanpif), AS("___sinpif", sh_sinpif), AS("___cospif", sh_cospif), X(lgamma_r) X(lgammaf_r)
    AS("___fpclassifyd", sh_fpclassify),
    AS("___fpclassifyf", sh_fpclassifyf), AS("___isnand", sh_isnan), AS("___isnanf", sh_isnanf), AS("___isinfd", sh_isinf), AS("___isfinited", sh_isfinite), AS("_isnan", sh_isnan), AS("_isinf", sh_isinf),
    AS("_fabsl", fabs), AS("_sqrtl", sqrt), AS("_floorl", floor), AS("_ceill", ceil), AS("_roundl", round), AS("_powl", pow),
    AS("_fmodl", fmod), AS("_fminl", fmin), AS("_fmaxl", fmax), AS("_logl", log), AS("_expl", exp), AS("_strtold", strtod),
    // os_log
    {"__os_log_default", &os_log_default}, {"__os_log_disabled", &os_log_disabled}, X(os_log_create) X(os_log_type_enabled) AS("__os_log_impl", os_log_impl),
    AS("__os_log_debug_impl", os_log_impl), AS("__os_log_error_impl", os_log_impl), AS("__os_log_fault_impl", os_log_impl),
    AS("__os_log_info_impl", os_log_impl),
    // SYMBOLS-END
    {NULL, NULL}};
void apx_libc_init(void) {
  struct timespec now;
  clock_gettime(CLOCK_REALTIME, &now);
  if (apx_clock_moved()) launched.tv_sec += apx_wall().tv_sec - now.tv_sec;  // it began on the app's clock too
  extern ObjcClass *apx_os_log_class(void);
  extern void apx_system_init(void);
  os_log_default.isa = os_log_disabled.isa = apx_os_log_class();
  apx_system_init();
}
