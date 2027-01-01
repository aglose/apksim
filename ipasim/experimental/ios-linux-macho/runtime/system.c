// The rest of libSystem that apps import: Darwin-only string functions, regular expressions, extended attributes,
// file systems, limits, signals, Mach calls, sections of the images, malloc zones, signposts. Locales are in cxx.c. See libc.c for the rules.
#undef _FORTIFY_SOURCE
#include "host.h"

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <iconv.h>
#include <inttypes.h>
#include <libgen.h>
#include <limits.h>
#include <malloc.h>
#include <math.h>
#include <regex.h>
#include <sched.h>
#include <semaphore.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/sysinfo.h>
#include <sys/time.h>
#include <sys/times.h>
#include <sys/vfs.h>
#include <sys/xattr.h>
#include <time.h>
#include <unistd.h>

int apx_to_darwin(int e);
int sh_vformat(char **out, const char *fmt, char *ap);

// ---- Strings ----
static char *strnstr(const char *s, const char *find, size_t n) {
  size_t k = strlen(find);
  return !k ? (char *)s : memmem(s, strnlen(s, n), find, k);
}
static int memset_s(void *p, size_t cap, int c, size_t n) {
  if (!p) return 22;
  memset(p, c, n < cap ? n : cap);
  __asm__ volatile("" : : "r"(p) : "memory");  // the write stays, though nobody reads it
  return n > cap ? 84 : 0;                      // EOVERFLOW
}
static int timingsafe_bcmp(const void *a, const void *b, size_t n) {
  const volatile uint8_t *x = a, *y = b;
  uint8_t d = 0;
  while (n--) d |= *x++ ^ *y++;
  return d != 0;
}
static int fls(int v) { return v ? 32 - __builtin_clz((unsigned)v) : 0; }
static int flsl(long v) { return v ? 64 - __builtin_clzl((unsigned long)v) : 0; }
static int sh_ffsl(long v) { return __builtin_ffsl(v); }
// Darwin's return a buffer of the thread and leave the path alone.
static char *sh_basename(const char *path) {
  static __thread char out[1024];
  snprintf(out, sizeof out, "%s", path && *path ? path : ".");
  size_t n = strlen(out);
  while (n > 1 && out[n - 1] == '/') out[--n] = 0;
  char *slash = strrchr(out, '/');
  return slash && slash[1] ? slash + 1 : out;
}
static char *sh_dirname(const char *path) {
  static __thread char out[1024];
  snprintf(out, sizeof out, "%s", path && *path ? path : ".");
  return dirname(out);
}
static void *bsearch_b(const void *key, const void *base, size_t n, size_t size, void *block) {
  int (*compare)(void *, const void *, const void *) = (void *)((ApxBlock *)block)->invoke;
  for (size_t lo = 0, hi = n; lo < hi;) {
    size_t mid = lo + (hi - lo) / 2;
    const uint8_t *p = (const uint8_t *)base + mid * size;
    int c = compare(block, key, p);
    if (!c) return (void *)p;
    if (c < 0) hi = mid; else lo = mid + 1;
  }
  return NULL;
}
static int mergesort(void *base, size_t n, size_t size, int (*compare)(const void *, const void *)) {  // keeps equal ones in order
  uint8_t *from = base, *to = malloc(n * size + 1), *spare = to;
  if (!to) return -1;
  for (size_t run = 1; run < n; run *= 2) {
    for (size_t at = 0; at < n; at += 2 * run) {
      size_t a = at, mid = at + run < n ? at + run : n, b = mid, end = at + 2 * run < n ? at + 2 * run : n;
      for (size_t k = at; k < end; k++) {
        size_t *take = a < mid && (b == end || compare(from + a * size, from + b * size) <= 0) ? &a : &b;
        memcpy(to + k * size, from + *take * size, size);
        ++*take;
      }
    }
    uint8_t *t = from;
    from = to;
    to = t;
  }
  if (from != base) memcpy(base, from, n * size);
  free(spare);
  return 0;
}
static int heapsort(void *base, size_t n, size_t size, int (*compare)(const void *, const void *)) { qsort(base, n, size, compare); return 0; }

// ---- Regular expressions: Darwin's regex_t is smaller, its offsets are 64 bits wide, two flags are swapped ----
typedef struct { int magic; size_t nsub; const char *end; regex_t *re; } DarwinRegex;
typedef struct { int64_t so, eo; } DarwinMatch;
static int sh_regcomp(DarwinRegex *out, const char *pattern, int flags) {
  *out = (DarwinRegex){.re = calloc(1, sizeof(regex_t))};
  int r = regcomp(out->re, pattern, (flags & 3) | (flags & 4 ? REG_NOSUB : 0) | (flags & 8 ? REG_NEWLINE : 0));
  out->nsub = out->re->re_nsub;
  if (r) { free(out->re); out->re = NULL; }
  return r;
}
static int sh_regexec(const DarwinRegex *d, const char *s, size_t n, DarwinMatch *m, int flags) {
  if (!d->re) return REG_BADPAT;
  regmatch_t *mine = calloc(n + 1, sizeof *mine);
  if (flags & 4 && m) mine[0] = (regmatch_t){(regoff_t)m[0].so, (regoff_t)m[0].eo};  // REG_STARTEND
  int r = regexec(d->re, s, n, mine, (flags & 3) | (flags & 4 ? REG_STARTEND : 0));
  for (size_t i = 0; !r && m && i < n; i++) m[i] = (DarwinMatch){mine[i].rm_so, mine[i].rm_eo};
  free(mine);
  return r;
}
static size_t sh_regerror(int e, const DarwinRegex *d, char *out, size_t n) { return regerror(e, d ? d->re : NULL, out, n); }
static void sh_regfree(DarwinRegex *d) { if (d->re) { regfree(d->re); free(d->re); d->re = NULL; } }

// ---- Extended attributes: Linux lets a process set those that begin with "user." ----
static const char *attr(const char *name, char *out) { snprintf(out, 256, "user.%s", name); return out; }
static int attr_flags(int options) { return (options & 2 ? XATTR_CREATE : 0) | (options & 4 ? XATTR_REPLACE : 0); }
static ssize_t sh_getxattr(const char *path, const char *name, void *v, size_t n, uint32_t at, int o) {
  char b[256];
  (void)at;
  return (o & 1 ? lgetxattr : getxattr)(path, attr(name, b), v, v ? n : 0);
}
static ssize_t sh_fgetxattr(int fd, const char *name, void *v, size_t n, uint32_t at, int o) {
  char b[256];
  (void)at; (void)o;
  return fgetxattr(fd, attr(name, b), v, v ? n : 0);
}
static int sh_setxattr(const char *path, const char *name, const void *v, size_t n, uint32_t at, int o) {
  char b[256];
  (void)at;
  return (o & 1 ? lsetxattr : setxattr)(path, attr(name, b), v, n, attr_flags(o));
}
static int sh_fsetxattr(int fd, const char *name, const void *v, size_t n, uint32_t at, int o) {
  char b[256];
  (void)at;
  return fsetxattr(fd, attr(name, b), v, n, attr_flags(o));
}
static int sh_removexattr(const char *path, const char *name, int o) { char b[256]; return (o & 1 ? lremovexattr : removexattr)(path, attr(name, b)); }
static int sh_fremovexattr(int fd, const char *name, int o) { char b[256]; (void)o; return fremovexattr(fd, attr(name, b)); }
static ssize_t list_attrs(const char *all, ssize_t n, char *out, size_t cap) {
  ssize_t used = 0;
  for (const char *p = all; p < all + n; p += strlen(p) + 1) {
    if (strncmp(p, "user.", 5)) continue;
    size_t k = strlen(p + 5) + 1;
    if (out && (size_t)used + k > cap) { errno = ERANGE; return -1; }
    if (out) memcpy(out + used, p + 5, k);
    used += (ssize_t)k;
  }
  return used;
}
static ssize_t sh_listxattr(const char *path, char *out, size_t cap, int o) {
  char all[65536];
  ssize_t n = (o & 1 ? llistxattr : listxattr)(path, all, sizeof all);
  return n < 0 ? n : list_attrs(all, n, out, cap);
}
static ssize_t sh_flistxattr(int fd, char *out, size_t cap, int o) {
  char all[65536];
  (void)o;
  ssize_t n = flistxattr(fd, all, sizeof all);
  return n < 0 ? n : list_attrs(all, n, out, cap);
}

// ---- File systems, times, streams ----
typedef struct {
  uint32_t bsize; int32_t iosize; uint64_t blocks, bfree, bavail, files, ffree; int32_t fsid[2]; uint32_t owner, type, flags, subtype;
  char fstype[16], on[1024], from[1024]; uint32_t flags_ext, reserved[7];
} DarwinStatfs;
_Static_assert(sizeof(DarwinStatfs) == 2168, "struct statfs");
static int statfs_out(int r, const struct statfs *s, DarwinStatfs *d) {
  if (r) return r;
  *d = (DarwinStatfs){.bsize = (uint32_t)s->f_bsize, .iosize = 1 << 20, .blocks = s->f_blocks, .bfree = s->f_bfree, .bavail = s->f_bavail,
                      .files = s->f_files, .ffree = s->f_ffree, .type = 26, .flags = 0x04800000, .fstype = "apfs", .on = "/private/var", .from = "/dev/disk0s1s2"};
  return 0;
}
static int sh_statfs(const char *p, DarwinStatfs *d) { struct statfs s; return statfs_out(statfs(p, &s), &s, d); }
static int sh_fstatfs(int fd, DarwinStatfs *d) { struct statfs s; return statfs_out(fstatfs(fd, &s), &s, d); }
// What an app sees mounted: the read-only system and the volume with its data. NULL asks for the number.
static int sh_getfsstat(DarwinStatfs *d, int bytes, int how) {
  (void)how;
  int n = d ? bytes / (int)sizeof *d : 2;
  for (int i = 0; d && i < n && i < 2; i++) {
    if (sh_statfs("/", d + i)) return -1;
    if (!i) { strcpy(d->on, "/"); strcpy(d->from, "/dev/disk0s1s1"); d->flags |= 1; }
  }
  return n < 2 ? n : 2;
}
static const char *program, *darwin_progname;
static const char *sh_getprogname(void) { return program ?: apx_param("execName") ?: ""; }
static void sh_setprogname(const char *name) { program = strdup(name); }

// ---- err(3) ----
char *sh_strerror(int e);
int *sh_error(void);
void sh_exit(int code);
static FILE *err_file;
static void (*err_exit)(int);
static void err_set_file(void *f) { err_file = f; }
static void err_set_exit(void (*f)(int)) { err_exit = f; }
static void say_error(const char *reason, const char *fmt, char *ap) {
  char *s = NULL;
  if (fmt) sh_vformat(&s, fmt, ap);
  fprintf(err_file ?: stderr, "%s: %s%s%s\n", sh_getprogname(), s ?: "", s && reason ? ": " : "", reason ?: "");
  free(s);
}
static void end_with(int code) { if (err_exit) err_exit(code); sh_exit(code); }
void sh_warnc(int e, const char *fmt, char *ap) { say_error(sh_strerror(e), fmt, ap); }
void sh_warn(const char *fmt, char *ap) { sh_warnc(*sh_error(), fmt, ap); }
void sh_warnx(const char *fmt, char *ap) { say_error(NULL, fmt, ap); }
void sh_errc(int code, int e, const char *fmt, char *ap) { sh_warnc(e, fmt, ap); end_with(code); }
void sh_err(int code, const char *fmt, char *ap) { sh_errc(code, *sh_error(), fmt, ap); }
void sh_errx(int code, const char *fmt, char *ap) { sh_warnx(fmt, ap); end_with(code); }
extern void apx_va_err(), apx_va_errx(), apx_va_errc(), apx_va_warn(), apx_va_warnx(), apx_va_warnc();
static int sh_getmntinfo(DarwinStatfs **d, int how) { static DarwinStatfs all[2]; *d = all; return sh_getfsstat(all, sizeof all, how); }
typedef struct { uint64_t bsize, frsize; uint32_t blocks, bfree, bavail, files, ffree, favail; uint64_t fsid, flag, namemax; } DarwinStatvfs;
static int statvfs_out(int r, const struct statvfs *s, DarwinStatvfs *d) {
  if (r) return r;
  uint64_t by = 1;  // its counts have 32 bits: larger blocks for a larger disk
  while (s->f_blocks / by > UINT32_MAX) by *= 2;
#define SMALL(v) (uint32_t)((v) > UINT32_MAX ? UINT32_MAX : (v))
  *d = (DarwinStatvfs){.bsize = 1 << 20, .frsize = s->f_frsize * by, .blocks = SMALL(s->f_blocks / by), .bfree = SMALL(s->f_bfree / by),
                       .bavail = SMALL(s->f_bavail / by), .files = SMALL(s->f_files), .ffree = SMALL(s->f_ffree),
                       .favail = SMALL(s->f_favail), .fsid = 1, .namemax = 255};
#undef SMALL
  return 0;
}
static int sh_statvfs(const char *p, DarwinStatvfs *d) { struct statvfs s; return statvfs_out(statvfs(p, &s), &s, d); }
static int sh_fstatvfs(int fd, DarwinStatvfs *d) { struct statvfs s; return statvfs_out(fstatvfs(fd, &s), &s, d); }

typedef struct { int64_t sec; int32_t usec, pad; } DarwinTimeval;  // apps leave the padding as it was
static const struct timeval *timevals(const DarwinTimeval *t, struct timeval *v) {
  for (int i = 0; t && i < 2; i++) v[i] = (struct timeval){t[i].sec, t[i].usec};
  return t ? v : NULL;
}
static int sh_utimes(const char *p, const DarwinTimeval *t) { struct timeval v[2]; return utimes(p, timevals(t, v)); }
static int sh_lutimes(const char *p, const DarwinTimeval *t) { struct timeval v[2]; return lutimes(p, timevals(t, v)); }
static int sh_futimes(int fd, const DarwinTimeval *t) { struct timeval v[2]; return futimes(fd, timevals(t, v)); }
static const struct timespec *times_in(const struct timespec *t, struct timespec *v) {  // UTIME_NOW is -1 and UTIME_OMIT -2
  for (int i = 0; t && i < 2; i++) {
    v[i] = t[i];
    if (t[i].tv_nsec == -1) v[i].tv_nsec = UTIME_NOW;
    if (t[i].tv_nsec == -2) v[i].tv_nsec = UTIME_OMIT;
  }
  return t ? v : NULL;
}
static int at_dir(int dir) { return dir == -2 ? AT_FDCWD : dir; }
static int sh_futimens(int fd, const struct timespec *t) { struct timespec v[2]; return futimens(fd, times_in(t, v)); }
static int sh_utimensat(int dir, const char *p, const struct timespec *t, int flags) {
  struct timespec v[2];
  return utimensat(at_dir(dir), p, times_in(t, v), flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0);
}
static int sh_fchmod(int fd, uint16_t mode) { return fchmod(fd, mode); }
static int sh_fchmodat(int dir, const char *p, uint16_t mode, int flags) { return fchmodat(at_dir(dir), p, mode, flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0); }
static int sh_unlinkat(int dir, const char *p, int flags) { return apx_locked(dir, p, false) ? -1 : unlinkat(at_dir(dir), p, flags & 0x80 ? AT_REMOVEDIR : 0); }
static int sh_mkdirat(int dir, const char *p, uint16_t mode) { return mkdirat(at_dir(dir), p, mode); }
static int sh_renameat(int a, const char *from, int b, const char *to) { return apx_locked(a, from, false) || apx_locked(b, to, false) ? -1 : renameat(at_dir(a), from, at_dir(b), to); }
static int renameatx_np(int a, const char *from, int b, const char *to, unsigned flags) {  // RENAME_SWAP 2, RENAME_EXCL 4
  if (apx_locked(a, from, false) || apx_locked(b, to, false)) return -1;
  return renameat2(at_dir(a), from, at_dir(b), to, (flags & 2 ? RENAME_EXCHANGE : 0) | (flags & 4 ? RENAME_NOREPLACE : 0));
}
static int renamex_np(const char *from, const char *to, unsigned flags) { return renameatx_np(-2, from, -2, to, flags); }
// getattrlist: of what it can ask for, the identifier of the volume. An app sees one volume with its data, so there is one identifier.
typedef struct { uint16_t count, reserved; uint32_t common, volume, folder, file, fork; } DarwinAttrs;
static int attributes(const DarwinAttrs *want, void *out, size_t cap) {
  static const uint8_t volume[16] = {0xa9, 0x51, 0x3c, 0x07, 0x5d, 0x1e, 0x4b, 0x62, 0x8f, 0x30, 0x6e, 0x11, 0xd2, 0x74, 0x0b, 0x95};
  if (want->count != 5) { errno = EINVAL; return -1; }
  if (want->volume != 0x80040000u || want->common || want->folder || want->file || want->fork) {
    char what[96];
    snprintf(what, sizeof what, "getattrlist for attributes %#x %#x %#x %#x %#x", want->common, want->volume, want->folder, want->file, want->fork);
    apx_gap(what);
    errno = ENOTSUP;
    return -1;
  }
  struct { uint32_t length; uint8_t id[16]; } r = {.length = 20};
  memcpy(r.id, volume, 16);
  memcpy(out, &r, cap < sizeof r ? cap : sizeof r);  // what does not fit is left out, and the length says so
  return 0;
}
static int sh_fgetattrlist(int fd, const DarwinAttrs *want, void *out, size_t cap, unsigned long options) {
  struct stat s;
  (void)options;
  return fstat(fd, &s) ? -1 : attributes(want, out, cap);
}
static int sh_getattrlist(const char *path, const DarwinAttrs *want, void *out, size_t cap, unsigned long options) {
  struct stat s;
  (void)options;
  return stat(path, &s) ? -1 : attributes(want, out, cap);
}
static int chflags(const char *p, unsigned flags) { (void)flags; return access(p, F_OK); }
static int sh_fgetpos(FILE *f, int64_t *at) { *at = ftello(f); return *at < 0 ? -1 : 0; }
static int sh_fsetpos(FILE *f, const int64_t *at) { return fseeko(f, *at, SEEK_SET); }
static int fpurge(FILE *f) { extern void __fpurge(FILE *); __fpurge(f); return 0; }
static char *fgetln(FILE *f, size_t *n) {  // valid until the next call
  static __thread char *line;
  static __thread size_t cap;
  ssize_t k = getline(&line, &cap, f);
  *n = k > 0 ? (size_t)k : 0;
  return k > 0 ? line : NULL;
}
static int copy_data(int in, int out) {
  char buf[65536];
  for (ssize_t n; (n = read(in, buf, sizeof buf));) {
    if (n < 0) return -1;
    for (ssize_t at = 0, k; at < n; at += k) if ((k = write(out, buf + at, (size_t)(n - at))) < 0) return -1;
  }
  return 0;
}
// mkpath_np(3) gives the number of the error back instead of setting errno. A folder that is there is one: EEXIST.
static int mkpathat_np(int dir, const char *path, uint16_t mode) {
  char p[PATH_MAX];
  if (!*path) return apx_to_darwin(ENOENT);
  if (snprintf(p, sizeof p, "%s", path) >= (int)sizeof p) return apx_to_darwin(ENAMETOOLONG);
  size_t n = strlen(p);
  while (n > 1 && (p[n - 1] == '/' || (p[n - 1] == '.' && p[n - 2] == '/'))) p[--n] = 0;
  int before = errno, e = 0;
  for (char *s = p + 1; *s && !e; s++) {
    if (*s != '/') continue;
    *s = 0;
    if (mkdirat(at_dir(dir), p, 0777) && errno != EEXIST) e = errno;
    *s = '/';
  }
  if (!e && mkdirat(at_dir(dir), p, mode)) {
    e = errno;
    struct stat st;
    if (e == EEXIST && !(fstatat(at_dir(dir), p, &st, 0) == 0 && S_ISDIR(st.st_mode))) e = ENOTDIR;  // UNDOCUMENTED: which error
  }
  errno = before;
  return e ? apx_to_darwin(e) : 0;
}
static int mkpath_np(const char *path, uint16_t mode) { return mkpathat_np(-2, path, mode); }

// copyfile(3) and clonefile(2). There are no access control lists, no packed (AppleDouble) files and no owner to copy.
enum {
  COPY_STAT = 1 << 1, COPY_XATTR = 1 << 2, COPY_DATA = 1 << 3, COPY_ALL = 15, COPY_RECURSIVE = 1 << 15,
  COPY_CHECK = 1 << 16, COPY_EXCL = 1 << 17, COPY_NOFOLLOW_SRC = 1 << 18, COPY_NOFOLLOW_DST = 1 << 19,
  COPY_MOVE = 1 << 20, COPY_UNLINK = 1 << 21, COPY_PACKED = 3 << 22, COPY_CLONE = 1 << 24, COPY_CLONE_FORCE = 1 << 25
};
static int refuse(int e) { errno = e; return -1; }
static bool same_file(const struct stat *a, const struct stat *b) {
  return a->st_dev == b->st_dev && a->st_ino == b->st_ino;
}
static int copy_attrs(int in, int out) {
  char all[65536], v[65536];
  ssize_t n = flistxattr(in, all, sizeof all);
  for (const char *p = all; p < all + n; p += strlen(p) + 1) {
    ssize_t k = strncmp(p, "user.", 5) ? -2 : fgetxattr(in, p, v, sizeof v);
    if (k != -2 && (k < 0 || fsetxattr(out, p, v, (size_t)k, 0)) && errno != EOPNOTSUPP) return -1;
  }
  return 0;
}
static int fcopyfile(int in, int out, void *state, uint32_t flags) {
  (void)state;
  struct stat st, there;
  if (fstat(in, &st) || fstat(out, &there)) return -1;
  if (same_file(&st, &there)) return 0;  // it has all of it, and would be emptied below
  if (flags & COPY_DATA && !S_ISDIR(st.st_mode)) {
    if (copy_data(in, out)) return -1;
    if (S_ISREG(there.st_mode) && ftruncate(out, lseek(out, 0, SEEK_CUR))) return -1;  // it was longer before
  }
  if (flags & COPY_XATTR && copy_attrs(in, out)) return -1;
  if (flags & COPY_STAT) {  // last: the rest changes the times. As on iOS, no error
    struct timespec t[2] = {st.st_atim, st.st_mtim};
    if (fchmod(out, st.st_mode & 07777) || futimens(out, t)) errno = 0;
  }
  return 0;
}
static int copy_item(const char *from, const char *to, uint32_t flags, const struct stat *top);
static int copy_items(const char *from, const char *to, uint32_t flags, const struct stat *top) {  // those of a folder
  DIR *d = opendir(from);
  if (!d) return -1;
  int r = 0;
  if (flags & COPY_CLONE_FORCE) flags |= COPY_NOFOLLOW_SRC;  // links stay links
  for (struct dirent *e; !r && (e = readdir(d));) {
    if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
    char *a = NULL, *b = NULL;
    if (asprintf(&a, "%s/%s", from, e->d_name) < 0 || asprintf(&b, "%s/%s", to, e->d_name) < 0)
      apx_fail(134, "out of memory");
    r = copy_item(a, b, flags, top);
    int saved = errno;
    free(a);
    free(b);
    errno = saved;
  }
  int saved = errno;
  closedir(d);
  errno = saved;
  return r;
}
// top: the folder that all of the copy is in, which can be inside the original. NULL: this is the outermost item.
static int copy_item(const char *from, const char *to, uint32_t flags, const struct stat *top) {
  struct stat st, there;
  if ((flags & COPY_NOFOLLOW_SRC ? lstat : stat)(from, &st)) return -1;
  if (top && same_file(&st, top)) return 0;
  if (!S_ISREG(st.st_mode) && !S_ISDIR(st.st_mode) && !S_ISLNK(st.st_mode)) return refuse(EOPNOTSUPP);
  bool exists = !(flags & COPY_UNLINK || S_ISLNK(st.st_mode) ? lstat : stat)(to, &there);
  if (exists && same_file(&st, &there)) return flags & COPY_EXCL && !(flags & COPY_UNLINK) ? refuse(EEXIST) : 0;
  bool whole = S_ISDIR(st.st_mode) && flags & (COPY_RECURSIVE | COPY_CLONE_FORCE);
  if (whole && exists && !(flags & COPY_EXCL)) return refuse(EOPNOTSUPP);  // iOS merges the two in some way
  if (flags & COPY_UNLINK && remove(to) && errno != ENOENT) return -1;
  mode_t mode = (st.st_mode & 07777) | (flags & COPY_STAT ? S_IWUSR : 0);  // for attributes; set right after them
  if (S_ISLNK(st.st_mode)) {
    char target[PATH_MAX] = "";
    if (readlink(from, target, sizeof target - 1) < 0 || symlink(target, to)) return -1;
    struct timespec t[2] = {st.st_atim, st.st_mtim};
    if (flags & COPY_STAT && utimensat(AT_FDCWD, to, t, AT_SYMLINK_NOFOLLOW)) errno = 0;
  } else {
    int in = open(from, O_RDONLY | O_CLOEXEC), out = -1, r = -1;
    int follow = flags & COPY_NOFOLLOW_DST ? O_NOFOLLOW : 0;
    if (in < 0) return -1;
    if (!S_ISDIR(st.st_mode))
      out = open(to, O_WRONLY | O_CREAT | O_CLOEXEC | follow | (flags & COPY_EXCL ? O_EXCL : 0), mode);
    else if (!mkdir(to, mode | S_IRWXU) || (errno == EEXIST && !(flags & COPY_EXCL)))
      out = open(to, O_RDONLY | O_DIRECTORY | O_CLOEXEC | follow);
    if (out >= 0 && !fstat(out, &there) && !(whole && copy_items(from, to, flags, top ? top : &there)))
      r = fcopyfile(in, out, NULL, flags);
    int e = errno;
    close(in);
    if (out >= 0 && close(out) && !r) return -1;  // some file systems report a full disk here
    if (r) return refuse(e);
  }
  if (flags & COPY_MOVE) { int e = errno; remove(from); errno = e; }  // as on iOS, no error
  return 0;
}
static int copyfile(const char *from, const char *to, void *state, uint32_t flags) {
  (void)state;
  if (!from || (!to && !(flags & COPY_CHECK))) return refuse(EINVAL);
  if (flags & COPY_CHECK)
    return flags & COPY_XATTR && sh_listxattr(from, NULL, 0, flags & COPY_NOFOLLOW_SRC ? 1 : 0) > 0 ? COPY_XATTR : 0;
  if (flags & COPY_RECURSIVE && flags & (COPY_MOVE | COPY_UNLINK | COPY_PACKED)) return refuse(EINVAL);
  if (flags & COPY_PACKED) return refuse(EOPNOTSUPP);
  if (flags & (COPY_CLONE | COPY_CLONE_FORCE)) flags |= COPY_ALL | COPY_EXCL | COPY_NOFOLLOW_SRC;
  return copy_item(from, to, flags, NULL);
}
static void *copyfile_state_alloc(void) { return calloc(1, 64); }
static int copyfile_state_free(void *s) { free(s); return 0; }
static int clonefile(const char *from, const char *to, uint32_t flags) {  // CLONE_NOFOLLOW 1
  return copy_item(from, to, COPY_ALL | COPY_EXCL | COPY_CLONE_FORCE | (flags & 1 ? COPY_NOFOLLOW_SRC : 0), NULL);
}

// ---- Limits and usage ----
static int limit_of(int d) {
  static const int host[] = {RLIMIT_CPU, RLIMIT_FSIZE, RLIMIT_DATA, RLIMIT_STACK, RLIMIT_CORE, RLIMIT_AS, RLIMIT_MEMLOCK, RLIMIT_NPROC, RLIMIT_NOFILE};
  return (d & 0xfff) < 9 ? host[d & 0xfff] : -1;
}
static const uint64_t NO_LIMIT = INT64_MAX;
static int sh_getrlimit(int what, uint64_t *out) {
  struct rlimit r;
  if (getrlimit(limit_of(what), &r)) return -1;
  out[0] = r.rlim_cur == RLIM_INFINITY ? NO_LIMIT : r.rlim_cur;
  out[1] = r.rlim_max == RLIM_INFINITY ? NO_LIMIT : r.rlim_max;
  return 0;
}
static int sh_setrlimit(int what, const uint64_t *in) {
  struct rlimit r = {in[0] >= NO_LIMIT ? RLIM_INFINITY : in[0], in[1] >= NO_LIMIT ? RLIM_INFINITY : in[1]};
  return setrlimit(limit_of(what), &r);
}
static int sh_getrusage(int who, struct rusage *out) {
  int r = getrusage(who, out);
  if (!r) out->ru_maxrss *= 1024;  // bytes on Darwin
  return r;
}

// ---- Signals ----
// The runner reports crashes itself, so an app's handler does not replace that. It runs when the app sends the signal,
// and sigaction gives it back, as crash reporters that call the one before theirs expect.
//
// Masks and sigwait, too, are about the signals that the app sends itself; on iOS nobody else sends it any. Linux's own
// mask stays as the runner needs it, whose threads take SIGINT, SIGTERM, SIGHUP and SIGUSR2.
//
// A signal for another thread is noted in its entry here, and SIGRTMIN has that thread look; or SIGRTMIN + 1, after
// which waiting calls go on (SA_RESTART). These two run on a stack of their own: Linux would put them right below the
// thread's stack pointer, where iOS lets code keep 128 bytes.
typedef struct { void *handler; uint32_t mask; int32_t flags; } DarwinSigaction;
typedef struct SignalThread {
  pthread_t id;
  uint32_t mask, mine, awaited;  // blocked by the thread; pending for it alone; what it is in sigwait for
  void *stack;
  void *(*fn)(void *), *arg;
  struct SignalThread *next;
} SignalThread;
enum { SIGNAL_STACK = 1 << 18 };
static const uint32_t UNBLOCKABLE = 1u << 8 | 1u << 16;  // SIGKILL, SIGSTOP
// What GCD's threads block: all but these two, SIGPIPE, SIGPROF and what an instruction of the thread itself can raise.
static const uint32_t GCD_MASK = ~(0x1fd8u | 1u << 16 | 1u << 26);
static __thread SignalThread *me;  // NULL: a thread of GCD's or of the runner's, with the mask above
static pthread_mutex_t handlers_lock = PTHREAD_MUTEX_INITIALIZER;  // for the next four, and for all entries
static DarwinSigaction handlers[32];
static SignalThread *threads;      // newest first
static uint32_t pending;           // for the process
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;
static pthread_key_t leaving;

static void deliveries(int how, sigset_t *was) {
  sigset_t both;
  sigemptyset(&both);
  sigaddset(&both, SIGRTMIN);
  sigaddset(&both, SIGRTMIN + 1);
  sigaddset(&both, SIGXCPU);  // on_limit
  pthread_sigmask(how, &both, was);
}
static void lock_signals(sigset_t *was) {  // what comes meanwhile waits, because it needs the lock too
  deliveries(SIG_BLOCK, was);
  pthread_mutex_lock(&handlers_lock);
}
static void unlock_signals(const sigset_t *was) {
  pthread_mutex_unlock(&handlers_lock);
  pthread_sigmask(SIG_SETMASK, was, NULL);
}
static int sh_raise(int sig);
static int sh_kill(int pid, int sig);
// Two that the kernel raises by itself, with Darwin's numbers: SIGXFSZ in the thread that wrote too much, SIGXCPU in any one, as the process ran too long.
static void on_limit(int sig) {
  int saved = errno;
  if (sig == SIGXFSZ) sh_raise(sig);
  else sh_kill(getpid(), sig);
  errno = saved;
}
static int sh_sigaction(int sig, const DarwinSigaction *act, DarwinSigaction *old) {
  if (sig < 1 || sig > 31 || (act && (sig == 9 || sig == 17))) { errno = EINVAL; return -1; }  // SIGKILL, SIGSTOP
  sigset_t held;
  lock_signals(&held);
  DarwinSigaction was = handlers[sig];
  if (act) handlers[sig] = *act;
  if (act && (sig == SIGXFSZ || sig == SIGXCPU)) {
    struct sigaction a = {.sa_flags = SA_RESTART | SA_NODEFER};  // not kept back meanwhile: a handler may leave with longjmp
    a.sa_handler = !act->handler ? SIG_DFL : sig == SIGXCPU && act->handler == (void *)1 ? SIG_IGN : on_limit;
    sigaction(sig, &a, NULL);
  }
  unlock_signals(&held);
  if (old) *old = was;
  return 0;
}
static void *sh_signal(int sig, void *handler) {
  DarwinSigaction act = {handler, 0, 2 /* SA_RESTART */}, old;
  return sh_sigaction(sig, &act, &old) ? (void *)-1 : old.handler;
}
static int signal_of(int d) {
  static const uint8_t host[] = {0, SIGHUP, SIGINT, SIGQUIT, SIGILL, SIGTRAP, SIGABRT, 0, SIGFPE, SIGKILL, SIGBUS, SIGSEGV, SIGSYS, SIGPIPE, SIGALRM,
                                 SIGTERM, SIGURG, SIGSTOP, SIGTSTP, SIGCONT, SIGCHLD, SIGTTIN, SIGTTOU, SIGIO, SIGXCPU, SIGXFSZ, SIGVTALRM,
                                 SIGPROF, SIGWINCH, 0, SIGUSR1, SIGUSR2};
  return d >= 0 && d < 32 && (host[d] || !d) ? host[d] : -1;
}
static uint32_t bit_of(int sig) { return sig > 0 && sig < 32 ? 1u << (sig - 1) : 0; }
static bool handled(int sig) {  // by the app's own handler, called here and now
  DarwinSigaction h;
  if (sig < 1 || sig > 31 || sh_sigaction(sig, NULL, &h) || !h.handler) return false;
  if (h.handler == (void *)1) return true;  // SIG_IGN
  if (h.flags & 4) sh_signal(sig, NULL);    // SA_RESETHAND
  struct { int signo, error, code, pid; uint32_t uid; int status; uint64_t more[10]; } info = {sig, 0, 0x10001 /* SI_USER */, getpid(), getuid(), 0, {0}};
  uint64_t context[128] = {0};
  if (h.flags & 0x40) ((void (*)(int, void *, void *))h.handler)(sig, &info, context);  // SA_SIGINFO
  else ((void (*)(int))h.handler)(sig);
  return true;
}
static int take(uint32_t set) {  // the first of these that is pending for the thread, or 0; with handlers_lock
  uint32_t ready = (me->mine | pending) & set;
  if (!ready) return 0;
  uint32_t bit = ready & -ready;
  if (me->mine & bit) me->mine &= ~bit;
  else pending &= ~bit;
  return __builtin_ctz(bit) + 1;
}
static void take_unblocked(void) {
  for (int sig = 1; sig;) {
    sigset_t was;
    lock_signals(&was);
    sig = take(~me->mask);
    unlock_signals(&was);
    if (sig && !handled(sig)) raise(signal_of(sig));
  }
}
static void on_delivery(int sig, siginfo_t *info, void *context) {
  (void)sig; (void)info;
  uint64_t sp = ((const ucontext_t *)context)->uc_mcontext.sp;
  if (sp - (uint64_t)me->stack < SIGNAL_STACK) return;  // inside a handler: take_unblocked goes on after it
  int saved = errno;
  deliveries(SIG_UNBLOCK, NULL);  // now, because a handler may leave with longjmp
  take_unblocked();
  errno = saved;
}

static void enter(SignalThread *t) {  // the calling thread's entry
  stack_t s = {.ss_size = SIGNAL_STACK};
  s.ss_sp = t->stack = mmap(NULL, SIGNAL_STACK, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  sigaltstack(&s, NULL);
  pthread_setspecific(leaving, t);
  me = t;
  deliveries(SIG_UNBLOCK, NULL);
}
static void leave(void *entry) {  // at the thread's end, also after pthread_exit
  SignalThread *t = entry;
  sigset_t was;
  lock_signals(&was);
  SignalThread **at = &threads;
  while (*at != t) at = &(*at)->next;
  *at = t->next;
  unlock_signals(&was);
  stack_t none = {.ss_flags = SS_DISABLE};
  sigaltstack(&none, NULL);
  munmap(t->stack, SIGNAL_STACK);
  me = NULL;
  free(t);
}
static void need_entry(void) {
  if (me) return;
  SignalThread *t = calloc(1, sizeof *t);
  t->id = pthread_self();
  t->mask = GCD_MASK;
  enter(t);
  sigset_t was;
  lock_signals(&was);
  t->next = threads;
  threads = t;
  unlock_signals(&was);
}
static void *thread_main(void *entry) {
  SignalThread *t = entry;
  enter(t);
  return t->fn(t->arg);
}
int apx_thread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*fn)(void *), void *arg) {
  SignalThread *t = calloc(1, sizeof *t);
  *t = (SignalThread){.mask = me ? me->mask : GCD_MASK, .fn = fn, .arg = arg};
  sigset_t was;
  lock_signals(&was);  // others may send it signals as soon as they know of it
  int error = pthread_create(thread, attr, thread_main, t);
  if (!error) {
    t->id = *thread;
    t->next = threads;
    threads = t;
  }
  unlock_signals(&was);
  if (error) free(t);
  return error;
}
void apx_signals_init(void) {
  pthread_key_create(&leaving, leave);
  struct sigaction a = {.sa_sigaction = on_delivery, .sa_flags = SA_SIGINFO | SA_ONSTACK};
  sigaddset(&a.sa_mask, SIGRTMIN);  // one at a time: Linux queues these, and would put them all on the stack at once
  sigaddset(&a.sa_mask, SIGRTMIN + 1);
  sigaction(SIGRTMIN, &a, NULL);
  a.sa_flags |= SA_RESTART;
  sigaction(SIGRTMIN + 1, &a, NULL);
  need_entry();
  me->mask = 0;
}

static int send_to(SignalThread *t, int sig) {  // with handlers_lock
  void *handler = handlers[sig].handler;
  bool waits = (t->mask | t->awaited) & bit_of(sig);
  if (!waits && !handler) return pthread_kill(t->id, signal_of(sig));
  if (!waits && handler == (void *)1) return 0;  // SIG_IGN
  t->mine |= bit_of(sig);
  pthread_cond_broadcast(&arrived);
  if (!waits) pthread_kill(t->id, handlers[sig].flags & 2 ? SIGRTMIN + 1 : SIGRTMIN);  // fails when enough are queued
  return 0;
}
static int sh_raise(int sig) {
  // On a GCD thread that keeps the mask it came with, the handler runs all the same: the app did not ask for that mask.
  if (!me || me->mask == GCD_MASK || !(me->mask & bit_of(sig))) return handled(sig) ? 0 : raise(signal_of(sig));
  sigset_t was;
  lock_signals(&was);
  me->mine |= bit_of(sig);
  unlock_signals(&was);
  return 0;
}
static int sh_kill(int pid, int sig) {
  uint32_t bit = bit_of(sig);
  if (pid != getpid() || !bit) return kill(pid, signal_of(sig));
  // The calling thread takes it if it can, or else the oldest that can: the main thread, mostly.
  bool mine = !((me ? me->mask : GCD_MASK) & bit), awaited = false, done;
  SignalThread *other = NULL;
  sigset_t was;
  lock_signals(&was);
  for (SignalThread *t = threads; t; t = t->next) {
    awaited |= (t->awaited & bit) != 0;
    if (!(t->mask & bit)) other = t;
  }
  if ((done = awaited || (!mine && !other))) {
    pending |= bit;
    pthread_cond_broadcast(&arrived);
  } else if (!mine && handlers[sig].handler) {
    done = !send_to(other, sig);
  }
  unlock_signals(&was);
  return done || (mine && handled(sig)) ? 0 : kill(pid, signal_of(sig));
}
static int sh_pthread_kill(pthread_t thread, int sig) {
  if (pthread_equal(thread, pthread_self())) return sh_raise(sig) ? apx_to_darwin(errno) : 0;
  sigset_t was;
  lock_signals(&was);
  SignalThread *t = threads;
  while (t && !pthread_equal(t->id, thread)) t = t->next;
  // One without an entry never takes what it blocks.
  int error = t && bit_of(sig) ? send_to(t, sig) : pthread_kill(thread, bit_of(sig) & GCD_MASK ? 0 : signal_of(sig));
  unlock_signals(&was);
  return apx_to_darwin(error);
}
static int sh_sigmask(int how, const uint32_t *set, uint32_t *old) {
  uint32_t mask = me ? me->mask : GCD_MASK, now = mask;
  // SIG_BLOCK, SIG_UNBLOCK, SIG_SETMASK
  if (set) now = (how == 1 ? mask | *set : how == 2 ? mask & ~*set : *set) & ~UNBLOCKABLE;
  if (old) *old = mask;
  if (now == mask) return 0;
  need_entry();
  sigset_t was;
  lock_signals(&was);
  me->mask = now;
  unlock_signals(&was);
  take_unblocked();
  return 0;
}
static int sh_sigwait(const uint32_t *set, int *out) {
  uint32_t of = *set & ~UNBLOCKABLE;
  need_entry();
  sigset_t was;
  lock_signals(&was);
  me->awaited = of;
  while (!(*out = take(of))) {
    if (!(me->mine & ~me->mask)) { pthread_cond_wait(&arrived, &handlers_lock); continue; }
    me->awaited = 0;
    unlock_signals(&was);
    take_unblocked();  // others have handlers that run meanwhile
    lock_signals(&was);
    me->awaited = of;
  }
  me->awaited = 0;
  unlock_signals(&was);
  return 0;
}
static int sh_sigaltstack(const void *stack, uint64_t *old) { (void)stack; if (old) { old[0] = old[1] = 0; old[2] = 4; } return 0; }  // SS_DISABLE
static int sh_sigpending(uint32_t *set) {
  sigset_t was;
  lock_signals(&was);
  *set = pending | (me ? me->mine : 0);
  unlock_signals(&was);
  return 0;
}
static int sh_sigemptyset(uint32_t *set) { *set = 0; return 0; }
static int sh_sigfillset(uint32_t *set) { *set = ~0u; return 0; }
static int sh_sigaddset(uint32_t *set, int sig) { *set |= bit_of(sig); return bit_of(sig) ? 0 : refuse(EINVAL); }
static int sh_sigdelset(uint32_t *set, int sig) { *set &= ~bit_of(sig); return bit_of(sig) ? 0 : refuse(EINVAL); }
static int sh_sigismember(const uint32_t *set, int sig) {
  return bit_of(sig) ? (*set & bit_of(sig)) != 0 : refuse(EINVAL);
}
static const char *sh_strsignal(int sig) { return strsignal(signal_of(sig)); }
// An app may not start processes. A missing function returns 0, which fork's caller would take for being the child.
static int not_permitted(void) { errno = EPERM; return -1; }
static int spawn_not_permitted(void) { return EPERM; }
// Both end what unwinds through code that glibc knows nothing about.
static int sh_pthread_cancel(pthread_t t) { (void)t; apx_gap("pthread_cancel: the thread goes on"); return apx_to_darwin(ENOTSUP); }
static int sh_csops(void) { apx_gap("csops: the app's code signature"); errno = EPERM; return -1; }
static int sh_connectx(void) { apx_gap("connectx"); errno = EOPNOTSUPP; return -1; }
static int no_fsctl(void) { errno = ENOTTY; return -1; }
static void sh_icache(void *start, size_t length) { __builtin___clear_cache((char *)start, (char *)start + length); }
static void *no_stream(void) { errno = EPERM; return NULL; }
static int zero(void) { return 0; }

// ---- The user ----
typedef struct { char *name, *passwd; uint32_t uid, gid; int64_t change; char *class, *gecos, *dir, *shell; int64_t expire; int32_t fields; } DarwinPasswd;
static DarwinPasswd *mobile(void) {
  static DarwinPasswd p = {"mobile", "", 501, 501, 0, "", "Mobile User", "/var/mobile", "/bin/sh", 0, 0};
  p.uid = getuid();
  p.gid = getgid();
  return &p;
}
static DarwinPasswd *sh_getpwuid(uint32_t uid) { return uid == getuid() ? mobile() : NULL; }
static DarwinPasswd *sh_getpwnam(const char *name) { return !strcmp(name, "mobile") ? mobile() : NULL; }
static int sh_getpwuid_r(uint32_t uid, DarwinPasswd *out, char *buf, size_t n, DarwinPasswd **found) {
  (void)buf; (void)n;
  *found = NULL;
  if (uid == getuid()) { *out = *mobile(); *found = out; }
  return 0;
}
static int sh_getpwnam_r(const char *name, DarwinPasswd *out, char *buf, size_t n, DarwinPasswd **found) { return sh_getpwuid_r(strcmp(name, "mobile") ? getuid() + 1 : getuid(), out, buf, n, found); }
static size_t sh_confstr(int name, char *out, size_t n) {  // the app's own folder, its tmp and its caches
  const char *data = apx_param("dataDir"), *sub = name == 65537 ? "tmp/" : name == 65538 ? "Library/Caches/" : name == 65536 ? "" : NULL;
  if (!sub || !data) { errno = EINVAL; return 0; }
  return (size_t)snprintf(out, out ? n : 0, "%s/%s", data, sub) + 1;
}

// ---- Mach ----
enum { KERN_SUCCESS, KERN_INVALID_ADDRESS, KERN_NO_SPACE = 3, KERN_INVALID_ARGUMENT = 4, KERN_FAILURE = 5 };
static void memory_now(uint64_t *virtual, uint64_t *resident) {
  unsigned long v = 0, r = 0;
  FILE *f = fopen("/proc/self/statm", "re");
  if (f && fscanf(f, "%lu %lu", &v, &r) != 2) v = r = 0;
  if (f) fclose(f);
  *virtual = v * (uint64_t)getpagesize();
  *resident = r * (uint64_t)getpagesize();
}
static int copy_info(void *out, uint32_t *count, const void *info, size_t size) {
  size_t cap = *count * 4ul;
  memcpy(out, info, cap < size ? cap : size);
  if (cap > size) *count = (uint32_t)(size / 4);
  return KERN_SUCCESS;
}
static int task_info(uint32_t task, uint32_t flavor, void *out, uint32_t *count) {
  (void)task;
  struct rusage u;
  uint64_t virtual, resident;
  getrusage(RUSAGE_SELF, &u);
  memory_now(&virtual, &resident);
  uint64_t peak = (uint64_t)u.ru_maxrss * 1024;
  int32_t user[2] = {(int32_t)u.ru_utime.tv_sec, (int32_t)u.ru_utime.tv_usec}, system[2] = {(int32_t)u.ru_stime.tv_sec, (int32_t)u.ru_stime.tv_usec};
  if (flavor == 20) {  // MACH_TASK_BASIC_INFO
    struct { uint64_t v, r, max; int32_t user[2], system[2], policy, suspended; } i = {virtual, resident, peak, {user[0], user[1]}, {system[0], system[1]}, 1, 0};
    return copy_info(out, count, &i, sizeof i);
  }
  if (flavor == 5 || flavor == 18) {  // TASK_BASIC_INFO_64
    struct __attribute__((packed)) { int32_t suspended; uint64_t v, r; int32_t user[2], system[2], policy; } i = {0, virtual, resident, {user[0], user[1]}, {system[0], system[1]}, 1};
    return copy_info(out, count, &i, sizeof i);
  }
  if (flavor == 22) {  // TASK_VM_INFO: what counts against the app is phys_footprint, the 19th
    uint64_t i[47] = {virtual, (uint64_t)getpagesize() << 32, resident, peak, [6] = resident, [7] = peak, [18] = resident, [19] = 0x100000000, [20] = 0x7000000000};
    return copy_info(out, count, i, sizeof i);
  }
  if (flavor == 3) {  // TASK_THREAD_TIMES_INFO
    int32_t i[4] = {user[0], user[1], system[0], system[1]};
    return copy_info(out, count, i, sizeof i);
  }
  return KERN_INVALID_ARGUMENT;
}
// Processor time of a thread: utime and stime in /proc, in ticks of a hundredth of a second.
static bool thread_ticks(uint32_t thread, unsigned long *user, unsigned long *system) {
  char path[64], line[512], *p;
  snprintf(path, sizeof path, "/proc/self/task/%u/stat", thread);
  FILE *f = fopen(path, "re");
  bool ok = f && fgets(line, sizeof line, f) && (p = strrchr(line, ')')) &&
            sscanf(p + 1, " %*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %lu %lu", user, system) == 2;
  if (f) fclose(f);
  return ok;
}
// Its share of one processor since the last question about it, in thousandths.
static int thread_usage(uint32_t thread, double busy) {
  static struct { uint32_t thread; double busy, at; } seen[64];
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  double now = (double)t.tv_sec + (double)t.tv_nsec / 1e9, share = 0;
  pthread_mutex_lock(&lock);
  __auto_type s = &seen[thread % 64];
  if (s->thread == thread && now > s->at) share = (busy - s->busy) / (now - s->at);
  s->thread = thread, s->busy = busy, s->at = now;
  pthread_mutex_unlock(&lock);
  return share < 0 ? 0 : share > 1 ? 1000 : (int)(share * 1000);
}
static int thread_info(uint32_t thread, uint32_t flavor, void *out, uint32_t *count) {  // THREAD_BASIC_INFO
  unsigned long user = 0, system = 0;
  if (flavor != 3 || !thread_ticks(thread, &user, &system)) return KERN_INVALID_ARGUMENT;
  long hz = sysconf(_SC_CLK_TCK);
  int32_t i[10] = {(int32_t)(user / hz),
                   (int32_t)(user % hz * 1000000 / hz),
                   (int32_t)(system / hz),
                   (int32_t)(system % hz * 1000000 / hz),
                   thread_usage(thread, (double)(user + system) / (double)hz),
                   1,
                   thread == (uint32_t)gettid() ? 1 : 3};
  return copy_info(out, count, i, sizeof i);
}
static int task_threads(uint32_t task, uint32_t **list,
                        uint32_t *count) {  // the caller gives the list to vm_deallocate, by its count
  (void)task;
  uint32_t n = 0, all[4096];
  *list = NULL, *count = 0;
  DIR *d = opendir("/proc/self/task");
  for (struct dirent *e; d && n < sizeof all / sizeof *all && (e = readdir(d));)
    if (isdigit((unsigned char)*e->d_name)) all[n++] = (uint32_t)atoi(e->d_name);
  if (d) closedir(d);
  if (!n) return KERN_FAILURE;
  void *room = mmap(NULL, n * sizeof *all, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (room == MAP_FAILED) return KERN_NO_SPACE;
  *list = memcpy(room, all, n * sizeof *all);
  *count = n;
  return KERN_SUCCESS;
}
static int host_info(uint32_t host, int flavor, void *out, uint32_t *count) {
  (void)host;
  if (flavor != 1) return KERN_INVALID_ARGUMENT;  // HOST_BASIC_INFO
  int cpus = (int)sysconf(_SC_NPROCESSORS_ONLN);
  uint64_t memory = (uint64_t)sysconf(_SC_PHYS_PAGES) * (uint64_t)getpagesize();
  struct { int32_t max, avail; uint32_t memory; int32_t type, subtype, threads, physical, physical_max, logical, logical_max; uint64_t max_mem; } i =
      {cpus, cpus, memory > UINT32_MAX ? UINT32_MAX : (uint32_t)memory, 0x0100000c, 2, 0, cpus, cpus, cpus, cpus, memory};
  return copy_info(out, count, &i, sizeof i);
}
static int host_statistics64(uint32_t host, int flavor, void *out, uint32_t *count) {
  (void)host;
  if (flavor == 4 || flavor == 2) {  // HOST_VM_INFO64, HOST_VM_INFO: both begin with free, active, inactive and wired pages
    struct sysinfo s;
    sysinfo(&s);
    uint64_t page = (uint64_t)getpagesize(), total = s.totalram * (uint64_t)s.mem_unit / page, unused = (s.freeram + s.bufferram) * (uint64_t)s.mem_unit / page;
    uint32_t i[38] = {(uint32_t)unused, (uint32_t)((total - unused) / 2), (uint32_t)((total - unused) / 4), (uint32_t)((total - unused) / 4)};
    return copy_info(out, count, i, flavor == 4 ? sizeof i : 15 * 4);
  }
  if (flavor != 3) return KERN_INVALID_ARGUMENT;
  unsigned long user = 0, nice = 0, system = 0, idle = 0;  // HOST_CPU_LOAD_INFO: user, system, idle, nice ticks
  FILE *f = fopen("/proc/stat", "re");
  if (f && fscanf(f, "cpu %lu %lu %lu %lu", &user, &nice, &system, &idle) != 4) user = nice = system = idle = 0;
  if (f) fclose(f);
  uint32_t i[4] = {(uint32_t)user, (uint32_t)system, (uint32_t)idle, (uint32_t)nice};
  return copy_info(out, count, i, sizeof i);
}
static int host_page_size(uint32_t host, uint64_t *size) { (void)host; *size = (uint64_t)getpagesize(); return KERN_SUCCESS; }
static int host_processor_info(uint32_t host, int flavor, uint32_t *cpus, void **info, uint32_t *count) {
  (void)host;
  *cpus = *count = 0;
  *info = NULL;
  if (flavor != 2) return KERN_INVALID_ARGUMENT;  // PROCESSOR_CPU_LOAD_INFO: user, system, idle and nice ticks of each
  long n = sysconf(_SC_NPROCESSORS_ONLN), seen = 0;
  uint32_t *all = mmap(NULL, (size_t)n * 16, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (all == MAP_FAILED) return KERN_NO_SPACE;
  char line[512];
  FILE *f = fopen("/proc/stat", "re");
  for (unsigned long t[4]; f && seen < n && fgets(line, sizeof line, f);)
    if (sscanf(line, "cpu%*d %lu %lu %lu %lu", &t[0], &t[1], &t[2], &t[3]) == 4) {
      uint32_t *at = all + 4 * seen++;
      at[0] = (uint32_t)t[0], at[1] = (uint32_t)t[2], at[2] = (uint32_t)t[3], at[3] = (uint32_t)t[1];
    }
  if (f) fclose(f);
  *cpus = (uint32_t)n;
  *info = all;
  *count = (uint32_t)n * 4;
  return KERN_SUCCESS;
}
static uint32_t mach_host_self(void) { return 2; }
static uint32_t mach_task_self(void) { return 1; }
static size_t os_proc_available_memory(void) { return (size_t)sysconf(_SC_AVPHYS_PAGES) * (size_t)getpagesize(); }
static uint64_t whole_pages(uint64_t n) { uint64_t page = (uint64_t)getpagesize(); return (n + page - 1) & ~(page - 1); }
static int vm_allocate(uint32_t task, uint64_t *addr, uint64_t size, int flags) {  // VM_FLAGS_ANYWHERE 1
  (void)task;
  void *want = flags & 1 ? NULL : (void *)*addr;
  void *p = mmap(want, whole_pages(size), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | (want ? MAP_FIXED_NOREPLACE : 0), -1, 0);
  if (p == MAP_FAILED) return KERN_NO_SPACE;
  *addr = (uint64_t)p;
  return KERN_SUCCESS;
}
// New memory at an address that has none of the bits of `mask`, as Dart takes it for its heap.
static int vm_map(uint32_t task, uint64_t *addr, uint64_t size, uint64_t mask, int flags, uint32_t object, uint64_t offset, int copy, int prot, int maximum, uint32_t inheritance) {
  (void)task; (void)offset; (void)copy; (void)maximum; (void)inheritance;
  if (object) { apx_gap("vm_map of a memory object"); return KERN_INVALID_ARGUMENT; }
  uint64_t page = (uint64_t)getpagesize(), room = whole_pages(size);
  if (!room || room < size || (mask & (mask + 1))) return KERN_INVALID_ARGUMENT;
  bool anywhere = flags & 1;
  if (!anywhere && (*addr & (mask | (page - 1)))) return KERN_INVALID_ARGUMENT;
  uint64_t more = anywhere && mask >= page ? mask + 1 : 0;
  if (room + more < room) return KERN_NO_SPACE;
  uint8_t *p = mmap(anywhere ? NULL : (void *)*addr, room + more, prot & 7, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE | (anywhere ? 0 : MAP_FIXED_NOREPLACE), -1, 0);
  if (p == MAP_FAILED) return KERN_NO_SPACE;
  uint8_t *at = more ? (uint8_t *)(((uint64_t)p + mask) & ~mask) : p;
  if (at > p) munmap(p, (size_t)(at - p));
  if (at + room < p + room + more) munmap(at + room, (size_t)(p + room + more - (at + room)));
  *addr = (uint64_t)at;
  return KERN_SUCCESS;
}
static int vm_deallocate(uint32_t task, uint64_t addr, uint64_t size) { (void)task; return !size || !munmap((void *)addr, whole_pages(size)) ? KERN_SUCCESS : KERN_INVALID_ARGUMENT; }
static int vm_protect(uint32_t task, uint64_t addr, uint64_t size, int maximum, int prot) {
  (void)task;
  return maximum || !mprotect((void *)addr, whole_pages(size), prot & 7) ? KERN_SUCCESS : KERN_FAILURE;
}
// The region at the address, or the first one after it. count: of ints, as the caller's structure has room for.
static int vm_region_64(uint32_t task, uint64_t *addr, uint64_t *size, int flavor, void *info, uint32_t *count, uint32_t *object) {
  (void)task;
  if (flavor != 9 && flavor != 10) return KERN_INVALID_ARGUMENT;
  FILE *f = fopen("/proc/self/maps", "re");
  if (!f) return KERN_FAILURE;
  char line[512], access[5];
  int found = 0;
  unsigned long from, to;
  while (!found && fgets(line, sizeof line, f)) found = sscanf(line, "%lx-%lx %4s", &from, &to, access) == 3 && to > *addr;
  fclose(f);
  if (!found) return KERN_INVALID_ADDRESS;
  int prot = (access[0] == 'r' ? 1 : 0) | (access[1] == 'w' ? 2 : 0) | (access[2] == 'x' ? 4 : 0);
  *addr = from, *size = to - from;
  if (object) *object = 0;
  struct __attribute__((packed)) { int prot, max; uint32_t inherit, shared, reserved; uint64_t offset; int behavior; uint16_t wired, pad; } wide = {
      prot, 7, 1, access[3] == 's', 0, 0, 0, 0, 0};
  struct { int prot, max; uint32_t inherit, shared, reserved, offset; int behavior; uint16_t wired, pad; } narrow = {prot, 7, 1, access[3] == 's', 0, 0, 0, 0, 0};
  return flavor == 9 ? copy_info(info, count, &wide, sizeof wide) : copy_info(info, count, &narrow, sizeof narrow);
}
// The same memory at a second address, as Dart takes it for the code behind its callbacks. Memory that nobody can write to is copied, which nobody can
// tell from sharing it; what can be written to has to be shared, which only a mapping that was made so allows.
static int vm_remap(uint32_t task, uint64_t *addr, uint64_t size, uint64_t mask, int flags, uint32_t from_task, uint64_t from, int copy, int *now, int *most, uint32_t inheritance) {
  uint64_t page = (uint64_t)getpagesize(), room = whole_pages(size);
  if (!room || room < size || from & (page - 1) || from + room < from) return KERN_INVALID_ARGUMENT;
  int prot = -1;
  for (uint64_t at = from; at < from + room;) {  // all of it has to be there, and of one kind
    struct { int prot, max; uint32_t inherit, shared, reserved, offset; int behavior; uint16_t wired, pad; } region;
    uint64_t begins = at, length = 0;
    uint32_t count = sizeof region / 4;
    if (vm_region_64(from_task, &begins, &length, 10, &region, &count, NULL) || begins > at) return KERN_INVALID_ADDRESS;
    if (prot >= 0 && prot != region.prot) { apx_gap("vm_remap of memory with several protections"); return KERN_FAILURE; }
    prot = region.prot;
    if (!(prot & 1) || (prot & 2 && !copy)) { apx_gap(prot & 1 ? "vm_remap that shares memory which can be written to" : "vm_remap of memory that cannot be read"); return KERN_FAILURE; }
    at = begins + length;
  }
  uint64_t to = *addr;
  if (!(flags & 1) && flags & 0x4000) {  // VM_FLAGS_OVERWRITE: whatever is there now
    if (to & (page - 1) || to & mask) return KERN_INVALID_ARGUMENT;
    if (mmap((void *)to, room, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) == MAP_FAILED) return KERN_NO_SPACE;
  } else {
    int failed = vm_map(task, &to, size, mask, flags, 0, 0, 0, 3, 7, inheritance);
    if (failed) return failed;
  }
  memcpy((void *)to, (const void *)from, room);
  if (prot & 4) __builtin___clear_cache((char *)to, (char *)to + room);
  if (mprotect((void *)to, room, prot)) { munmap((void *)to, room); return KERN_FAILURE; }
  *addr = to;
  if (now) *now = prot;
  if (most) *most = prot;
  return KERN_SUCCESS;
}
static int vm_read_overwrite(uint32_t task, uint64_t from, uint64_t size, uint64_t to, uint64_t *got) {  // of an address that may be bad:
  (void)task;                                                                                           // write() reports that
  int fd[2];
  uint64_t at = 0;
  if (pipe2(fd, O_CLOEXEC)) return KERN_FAILURE;
  while (at < size) {
    size_t n = size - at < 4096 ? size - at : 4096;
    ssize_t k = write(fd[1], (const void *)(from + at), n);
    if (k <= 0 || read(fd[0], (void *)(to + at), (size_t)k) != k) break;
    at += (uint64_t)k;
  }
  close(fd[0]);
  close(fd[1]);
  if (got) *got = at;
  return at == size ? KERN_SUCCESS : KERN_INVALID_ADDRESS;
}
static const char *mach_error_string(int e) {
  return !e ? "(os/kern) successful" : e == 1 ? "(os/kern) invalid address" : e == 3 ? "(os/kern) no space available" : e == 4 ? "(os/kern) invalid argument" : "(os/kern) failure";
}

// ---- The images: their sections, the function around an address ----
typedef struct { uint32_t magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved; } MachHeader;
typedef struct { uint32_t cmd, cmdsize; char segname[16]; uint64_t vmaddr, vmsize, fileoff, filesize; uint32_t maxprot, initprot, nsects, flags; } Segment;
typedef struct { char sectname[16], segname[16]; uint64_t addr, size; uint32_t offset, align, reloff, nreloc, flags, r1, r2, r3; } Section;
static ApxImage *image_at(const void *address) {
  const uint8_t *p = address;
  for (int i = 0; i < apx_image_count; i++) if (p >= apx_images[i]->base && p < apx_images[i]->base + apx_images[i]->vm_size) return apx_images[i];
  return NULL;
}
static uint64_t find_section(const MachHeader *h, const char *segment, const char *section, unsigned long *size) {  // its address in the file
  const uint8_t *c = (const uint8_t *)(h + 1);
  if (size) *size = 0;
  for (uint32_t i = 0; i < h->ncmds; i++, c += ((const Segment *)c)->cmdsize) {
    const Segment *s = (const Segment *)c;
    if (s->cmd != 0x19) continue;  // LC_SEGMENT_64
    if (!section && !strncmp(s->segname, segment, 16)) {
      if (size) *size = s->vmsize;
      return s->vmaddr;
    }
    const Section *x = (const Section *)(s + 1);
    for (uint32_t k = 0; section && k < s->nsects; k++) {
      if (strncmp(x[k].segname, segment, 16) || strncmp(x[k].sectname, section, 16)) continue;
      if (size) *size = x[k].size;
      return x[k].addr;
    }
  }
  return 0;
}
static void *in_image(const MachHeader *h, const char *segment, const char *section, unsigned long *size) {
  ApxImage *img = image_at(h);
  if (size) *size = 0;
  if (!img || (const uint8_t *)h != img->text) return NULL;
  uint64_t at = find_section(h, segment, section, size);
  return at ? (void *)(at + (uint64_t)img->slide) : NULL;
}
void *apx_image_section(ApxImage *img, const char *segment, const char *section, unsigned long *size) { return in_image((MachHeader *)img->text, segment, section, size); }
static void *getsectiondata(const MachHeader *h, const char *segment, const char *section, unsigned long *size) { return section ? in_image(h, segment, section, size) : NULL; }
static void *getsegmentdata(const MachHeader *h, const char *segment, unsigned long *size) { return in_image(h, segment, NULL, size); }
static uint64_t getsectdata(const char *segment, const char *section, unsigned long *size) {  // of the executable; the caller adds its slide
  for (int i = 0; i < apx_image_count; i++) if (((MachHeader *)apx_images[i]->text)->filetype == 2) return find_section((MachHeader *)apx_images[i]->text, segment, section, size);
  return 0;
}
static bool dyld_is_objc_constant(int kind, const void *object) {  // a string literal of an image
  ApxImage *img = kind == 0 ? image_at(object) : NULL;  // dyld_objc_string_kind
  unsigned long size;
  static const char *const segments[] = {"__DATA_CONST", "__DATA"};
  for (int i = 0; img && i < 2; i++) {
    const uint8_t *at = in_image((MachHeader *)img->text, segments[i], "__cfstring", &size);
    if (at && (const uint8_t *)object >= at && (const uint8_t *)object < at + size) return true;
  }
  return false;
}
static void *get_mach_execute_header(void) { return apx_main_image ? apx_main_image->text : NULL; }
// Follows the frame pointers, which every function of an app keeps. [0] is the caller, like Apple's. Inline, as fp is the frame of the function it is in.
static inline __attribute__((always_inline)) int callers(uint64_t *fp, void **out, int cap) {
  pthread_attr_t a;
  void *low;
  size_t size;
  if (cap <= 0 || pthread_getattr_np(pthread_self(), &a)) return 0;
  pthread_attr_getstack(&a, &low, &size);
  pthread_attr_destroy(&a);
  int n = 0;
  while (n < cap && (void *)fp >= low && (uint8_t *)fp < (uint8_t *)low + size - 16 && !((uintptr_t)fp & 15) && fp[1]) {
    out[n++] = (void *)fp[1];
    if (fp[0] <= (uint64_t)fp) break;
    fp = (uint64_t *)fp[0];
  }
  return n;
}
static int sh_backtrace(void **out, int cap) { return callers(__builtin_frame_address(0), out, cap); }
// Without the callers of an asynchronous function, and says so: the task is 0.
static size_t sh_backtrace_async(void **out, size_t cap, uint32_t *task) {
  if (task) *task = 0;
  return (size_t)callers(__builtin_frame_address(0), out, cap > INT_MAX ? INT_MAX : (int)cap);
}
static void describe(int i, void *address, char *out, size_t cap) {  // "3   Name     0x0000000100003f00 function + 32"
  const char *symbol, *file = "apksim-ios-linux", *tick;
  const uint8_t *start = NULL;
  char where[256];
  ApxImage *img = apx_image_at(address, &symbol, &start);
  if (img) file = img->name;
  if (img && symbol) snprintf(where, sizeof where, "%s + %td", symbol, (uint8_t *)address - start);
  else if (img) snprintf(where, sizeof where, "%p + %td", (void *)img->base, (uint8_t *)address - img->base);
  else {
    apx_symbolize(address, where, sizeof where);
    if ((tick = strchr(where, '`'))) memmove(where, tick + 1, strlen(tick));
  }
  snprintf(out, cap, "%-3d %-35s 0x%016lx %s", i, file, (unsigned long)address, where);
}
enum { LINE = 384 };
static char **sh_backtrace_symbols(void *const *frames, int n) {  // one block, strings and all
  if (n < 0) return NULL;
  char **out = malloc((size_t)n * (sizeof *out + LINE) + 1), *text = (char *)(out + n);
  for (int i = 0; i < n; i++, text += LINE) describe(i, frames[i], out[i] = text, LINE);
  return out;
}
static void sh_backtrace_symbols_fd(void *const *frames, int n, int fd) {
  char line[LINE];
  for (int i = 0; i < n; i++) { describe(i, frames[i], line, sizeof line); dprintf(fd, "%s\n", line); }
}

// ---- malloc zones: one, whose memory is malloc's ----
static size_t malloc_zone_size(void *z, const void *p) { (void)z; return malloc_usable_size((void *)p); }
static void *malloc_zone_malloc(void *z, size_t n) { (void)z; return malloc(n); }
static void *malloc_zone_calloc(void *z, size_t n, size_t size) { (void)z; return calloc(n, size); }
static void *malloc_zone_valloc(void *z, size_t n) { (void)z; return valloc(n); }
static void *malloc_zone_realloc(void *z, void *p, size_t n) { (void)z; return realloc(p, n ? n : 1); }
static void *malloc_zone_memalign(void *z, size_t align, size_t n) { (void)z; void *p; return posix_memalign(&p, align, n) ? NULL : p; }
static void malloc_zone_free(void *z, void *p) { (void)z; free(p); }
static void keep_zone(void *z) { (void)z; }
static struct { void *reserved[2], *functions[7]; const char *name; void *more[16]; } zone = {
    .functions = {(void *)malloc_zone_size, (void *)malloc_zone_malloc, (void *)malloc_zone_calloc, (void *)malloc_zone_valloc, (void *)malloc_zone_free,
                  (void *)malloc_zone_realloc, (void *)keep_zone},
    .name = "DefaultMallocZone"};
static void *malloc_default_zone(void) { return &zone; }
static int malloc_get_all_zones(uint32_t task, void *reader, uint64_t **zones, unsigned *count) {
  (void)task, (void)reader;
  apx_gap("malloc_get_all_zones: the heap's blocks cannot be listed");
  *zones = NULL, *count = 0;
  return KERN_FAILURE;
}
static void *malloc_create_zone(size_t start, unsigned flags) { (void)start; (void)flags; return &zone; }
static void *malloc_zone_from_ptr(const void *p) { return p ? &zone : NULL; }
static size_t malloc_good_size(size_t n) { return n ? (n + 15) & ~15ul : 16; }
static void malloc_zone_statistics(void *z, uint64_t *out) {  // blocks (32 bits), size in use, most in use, allocated
  (void)z;
  struct mallinfo2 m = mallinfo2();
  out[0] = (uint32_t)m.ordblks;
  out[1] = out[2] = m.uordblks;
  out[3] = m.arena + m.hblkhd;
}

// ---- Threads, semaphores ----
// Priorities are 0 to 63 with 31 for a new thread; setting one is accepted and does nothing.
static int lowest_priority(int policy) { (void)policy; return 15; }
static int highest_priority(int policy) { (void)policy; return 47; }
static int sh_getschedparam(pthread_t t, int *policy, int *param) { (void)t; *policy = 1; *param = 31; return 0; }  // SCHED_OTHER
static int sh_attr_getschedparam(const void *a, int *param) { (void)a; *param = 31; return 0; }
void *sh_sem_open(const char *name, int flags, uint32_t *ap) {
  sem_t *s = sem_open(name, (flags & 0x200 ? O_CREAT : 0) | (flags & 0x800 ? O_EXCL : 0), flags & 0x200 ? ap[0] : 0, flags & 0x200 ? ap[2] : 0);
  return s == SEM_FAILED ? (void *)-1 : s;
}
extern void apx_va_sem_open();
static int no_unnamed_semaphores(void) { errno = ENOSYS; return -1; }  // on Darwin too: code there falls back to another kind

// ---- syslog, signposts, activities ----
static uint64_t os_signpost_id_generate(void *log) { static _Atomic uint64_t next = 1; (void)log; return atomic_fetch_add(&next, 1); }
static uint64_t os_signpost_id_make_with_pointer(void *log, const void *p) { return p ? (uint64_t)p : os_signpost_id_generate(log); }
void sh_syslog(int priority, const char *fmt, char *ap) {
  (void)priority;
  char *line = NULL;
  if (sh_vformat(&line, fmt, ap) >= 0 && line) apx_log(line);
  free(line);
}
extern void apx_va_syslog();
static struct { void *isa; uint64_t pad[7]; } activity_current, activity_none;
static void *os_activity_create(void *dso, const char *name, void *parent, uint32_t flags) { (void)dso; (void)name; (void)parent; (void)flags; return &activity_none; }
static void os_activity_initiate(void *dso, const char *name, uint32_t flags, void *block) { (void)dso; (void)name; (void)flags; CALL_BLOCK(block); }
static void os_activity_apply(void *activity, void *block) { (void)activity; CALL_BLOCK(block); }

void apx_system_init(void) {
  extern ObjcClass *apx_os_object_class(void);
  activity_current.isa = activity_none.isa = apx_os_object_class();
  darwin_progname = strdup(apx_param("execName") ?: "");
}

// ---- uuid(3) ----
static void uuid_clear(uint8_t *u) { memset(u, 0, 16); }
static void uuid_copy(uint8_t *d, const uint8_t *s) { memcpy(d, s, 16); }
static int uuid_compare(const uint8_t *a, const uint8_t *b) { return memcmp(a, b, 16); }
static int uuid_is_null(const uint8_t *u) { static const uint8_t none[16]; return !memcmp(u, none, 16); }
static void uuid_generate(uint8_t *u) {  // version 4: random
  arc4random_buf(u, 16);
  u[6] = (u[6] & 0x0f) | 0x40;
  u[8] = (u[8] & 0x3f) | 0x80;
}
static void unparse(const uint8_t *u, char *out, const char *digits) {
  for (int i = 0; i < 16; i++) {
    if (i == 4 || i == 6 || i == 8 || i == 10) *out++ = '-';
    *out++ = digits[u[i] >> 4];
    *out++ = digits[u[i] & 15];
  }
  *out = 0;
}
static void uuid_unparse_upper(const uint8_t *u, char *out) { unparse(u, out, "0123456789ABCDEF"); }
static void uuid_unparse_lower(const uint8_t *u, char *out) { unparse(u, out, "0123456789abcdef"); }
static int uuid_parse(const char *in, uint8_t *u) {
  uint8_t v[16];
  for (int i = 0; i < 16; i++) {
    if ((i == 4 || i == 6 || i == 8 || i == 10) && *in++ != '-') return -1;
    if (!isxdigit((unsigned char)in[0]) || !isxdigit((unsigned char)in[1])) return -1;
    char byte[] = {in[0], in[1], 0};
    v[i] = strtoul(byte, NULL, 16);
    in += 2;
  }
  if (*in) return -1;
  memcpy(u, v, 16);
  return 0;
}

#define AS(name, fn) {name, (void *)fn}
const ApxSym apx_syms_system[] = {
    // SYMBOLS-BEGIN
    X(strnstr) X(memset_s) X(timingsafe_bcmp) X(fls) X(flsl) AS("_flsll", flsl), AS("_ffsl", sh_ffsl), AS("_ffsll", sh_ffsl),
    AS("_basename", sh_basename), AS("_dirname", sh_dirname), X(bsearch_b) X(mergesort) X(heapsort) X(memccpy) X(swab)
    X(iconv_open) X(iconv) X(iconv_close)
    // regular expressions
    AS("_regcomp", sh_regcomp), AS("_regexec", sh_regexec), AS("_regerror", sh_regerror), AS("_regfree", sh_regfree),
    // files
    AS("_getxattr", sh_getxattr), AS("_fgetxattr", sh_fgetxattr), AS("_setxattr", sh_setxattr), AS("_fsetxattr", sh_fsetxattr),
    AS("_removexattr", sh_removexattr), AS("_fremovexattr", sh_fremovexattr), AS("_listxattr", sh_listxattr), AS("_flistxattr", sh_flistxattr),
    AS("_getfsstat", sh_getfsstat), AS("_getmntinfo", sh_getmntinfo), AS("_getprogname", sh_getprogname), AS("_setprogname", sh_setprogname),
    AS("_statfs", sh_statfs), AS("_fstatfs", sh_fstatfs), AS("_statvfs", sh_statvfs), AS("_fstatvfs", sh_fstatvfs), AS("_utimes", sh_utimes),
    AS("_lutimes", sh_lutimes), AS("_futimes", sh_futimes), AS("_futimens", sh_futimens), AS("_utimensat", sh_utimensat), AS("_fchmod", sh_fchmod),
    AS("_fchmodat", sh_fchmodat), AS("_unlinkat", sh_unlinkat), AS("_mkdirat", sh_mkdirat), AS("_renameat", sh_renameat), X(renamex_np) X(renameatx_np) X(mkpath_np) X(mkpathat_np)
    AS("_getattrlist", sh_getattrlist), AS("_fgetattrlist", sh_fgetattrlist), X(chflags) X(chown) X(fchown) X(lchown)
    X(sync) X(fdatasync) AS("_fgetpos", sh_fgetpos), AS("_fsetpos", sh_fsetpos), X(fpurge) X(fgetln) X(getdelim) X(getw) X(putw)
    X(setbuf) X(setlinebuf) X(flockfile) X(funlockfile) X(getc_unlocked) X(putc_unlocked) X(getchar_unlocked) X(putchar_unlocked)
    X(mkstemps) X(mkostemp) X(fchdir) X(mlock) X(munlock) X(copyfile) X(fcopyfile) X(copyfile_state_alloc) X(copyfile_state_free) X(clonefile)
    AS("_err", apx_va_err), AS("_errx", apx_va_errx), AS("_errc", apx_va_errc), AS("_warn", apx_va_warn), AS("_warnx", apx_va_warnx), AS("_warnc", apx_va_warnc),
    AS("_verr", sh_err), AS("_verrx", sh_errx), AS("_verrc", sh_errc), AS("_vwarn", sh_warn), AS("_vwarnx", sh_warnx), AS("_vwarnc", sh_warnc),
    X(err_set_file) X(err_set_exit)
    // limits, process, user
    AS("_getrlimit", sh_getrlimit), AS("_setrlimit", sh_setrlimit), AS("_getrusage", sh_getrusage), X(getpriority) X(setpriority) X(times)
    AS("_signal", sh_signal), AS("_sigaction", sh_sigaction), AS("_kill", sh_kill), AS("_raise", sh_raise), AS("_pthread_kill", sh_pthread_kill),
    AS("_sigprocmask", sh_sigmask), AS("_pthread_sigmask", sh_sigmask), AS("_sigaltstack", sh_sigaltstack), AS("_sigpending", sh_sigpending),
    AS("_sigwait", sh_sigwait),
    AS("_sigemptyset", sh_sigemptyset), AS("_sigfillset", sh_sigfillset), AS("_sigaddset", sh_sigaddset), AS("_sigdelset", sh_sigdelset),
    AS("_sigismember", sh_sigismember), AS("_siginterrupt", zero), AS("_strsignal", sh_strsignal), AS("_fork", not_permitted),
    AS("_vfork", not_permitted), AS("_execv", not_permitted), AS("_execve", not_permitted), AS("_execvp", not_permitted), AS("_execl", not_permitted),
    AS("_posix_spawn", spawn_not_permitted), AS("_posix_spawnp", spawn_not_permitted), AS("_posix_spawn_file_actions_init", zero), AS("_posix_spawn_file_actions_destroy", zero), AS("_posix_spawn_file_actions_addclose", zero),
    AS("_posix_spawn_file_actions_adddup2", zero), AS("_posix_spawn_file_actions_addopen", zero), AS("_posix_spawn_file_actions_addinherit_np", zero),
    AS("_posix_spawnattr_init", zero), AS("_posix_spawnattr_destroy", zero), AS("_posix_spawnattr_setflags", zero), AS("_posix_spawnattr_setsigdefault", zero),
    AS("_posix_spawnattr_setsigmask", zero), AS("_popen", no_stream), AS("_pclose", not_permitted), X(creat) AS("_ptrace", zero),
    AS("_issetugid", zero), AS("_getpwuid", sh_getpwuid), AS("_getpwnam", sh_getpwnam), AS("_getpwuid_r", sh_getpwuid_r), AS("_getpwnam_r", sh_getpwnam_r), AS("_confstr", sh_confstr),
    X(getpgrp) X(getpgid) X(getsid) X(nrand48) X(erand48) X(initstate) X(setstate) AS("_arc4random_stir", zero), AS("_arc4random_addrandom", zero),
    X(uuid_clear) X(uuid_copy) X(uuid_compare) X(uuid_is_null) X(uuid_generate) AS("_uuid_generate_random", uuid_generate),
    AS("_uuid_generate_time", uuid_generate), X(uuid_parse) AS("_uuid_unparse", uuid_unparse_upper), X(uuid_unparse_upper) X(uuid_unparse_lower)
    X(asctime_r) X(ctime_r) X(lldiv) X(imaxabs) X(imaxdiv) X(a64l) X(l64a) X(getsubopt)
    // threads
    AS("_pthread_set_qos_class_self_np", zero), AS("_pthread_attr_set_qos_class_np", zero), AS("_pthread_attr_setschedparam", zero),
    AS("_pthread_attr_setschedpolicy", zero), AS("_pthread_attr_setinheritsched", zero), AS("_pthread_attr_setscope", zero),
    AS("_pthread_setschedparam", zero), AS("_pthread_mutexattr_setprotocol", zero), AS("_pthread_mutexattr_setpolicy_np", zero), AS("_pthread_mutexattr_setpshared", zero),
    AS("_pthread_rwlockattr_init", zero), AS("_pthread_rwlockattr_destroy", zero), AS("_pthread_rwlockattr_setpshared", zero),
    AS("_pthread_condattr_init", zero), AS("_pthread_condattr_destroy", zero), AS("_pthread_condattr_setpshared", zero),
    AS("_pthread_cancel", sh_pthread_cancel), AS("_csops", sh_csops), AS("_connectx", sh_connectx), AS("_fsctl", no_fsctl), AS("_vm_remap", vm_remap), AS("_mach_vm_remap", vm_remap), AS("_sys_icache_invalidate", sh_icache),
    AS("_setgroups", not_permitted), AS("_initgroups", not_permitted), AS("_shm_unlink", not_permitted), AS("_shm_open", not_permitted), AS("_close$NOCANCEL", sh_close),
    AS("_pthread_setcanceltype", zero), AS("_pthread_setcancelstate", zero), AS("_pthread_testcancel", zero), X(pthread_atfork)
    AS("_sched_get_priority_min", lowest_priority), AS("_sched_get_priority_max", highest_priority),
    AS("_pthread_getschedparam", sh_getschedparam), AS("_pthread_attr_getschedparam", sh_attr_getschedparam),
    AS("_sem_open", apx_va_sem_open), X(sem_close) X(sem_unlink) X(sem_wait) X(sem_trywait) X(sem_post) AS("_sem_init", no_unnamed_semaphores),
    AS("_sem_destroy", no_unnamed_semaphores), AS("_sem_getvalue", no_unnamed_semaphores),
    // Mach
    X(task_info) X(thread_info) X(task_threads) X(host_info) X(host_statistics64) AS("_host_statistics", host_statistics64), X(host_page_size)
    X(host_processor_info) X(mach_host_self) X(mach_task_self) X(os_proc_available_memory) X(vm_allocate) X(vm_map) AS("_mach_vm_map", vm_map), X(vm_deallocate) X(vm_protect) X(vm_region_64)
    X(vm_read_overwrite) AS("_mach_vm_allocate", vm_allocate), AS("_mach_vm_deallocate", vm_deallocate), AS("_mach_vm_protect", vm_protect),
    AS("_mach_vm_read_overwrite", vm_read_overwrite), X(mach_error_string) AS("_mach_port_deallocate", zero), AS("_thread_policy_set", zero),
    // images
    AS("__dyld_is_objc_constant", dyld_is_objc_constant), AS("__NSGetMachExecuteHeader", get_mach_execute_header),
    {"___progname", &darwin_progname}, X(getsectiondata) X(getsegmentdata) X(getsectdata) AS("_backtrace", sh_backtrace), AS("_backtrace_async", sh_backtrace_async),
    AS("_backtrace_symbols", sh_backtrace_symbols), AS("_backtrace_symbols_fd", sh_backtrace_symbols_fd),
    // malloc zones
    X(malloc_default_zone) X(malloc_get_all_zones) X(malloc_create_zone) AS("_malloc_destroy_zone", zero), X(malloc_zone_from_ptr) X(malloc_zone_malloc) X(malloc_zone_calloc)
    X(malloc_zone_valloc) X(malloc_zone_realloc) X(malloc_zone_memalign) X(malloc_zone_free) X(malloc_good_size) X(malloc_zone_statistics)
    AS("_malloc_set_zone_name", zero), AS("_malloc_zone_pressure_relief", zero),
    // logs
    AS("_syslog", apx_va_syslog), AS("_vsyslog", sh_syslog), AS("_openlog", zero), AS("_closelog", zero), AS("_setlogmask", zero), X(os_signpost_id_generate)
    X(os_signpost_id_make_with_pointer) AS("_os_signpost_enabled", zero), AS("__os_signpost_emit_with_name_impl", zero),
    {"__os_activity_current", &activity_current}, {"__os_activity_none", &activity_none}, AS("__os_activity_create", os_activity_create),
    AS("__os_activity_initiate", os_activity_initiate), AS("_os_activity_apply", os_activity_apply), AS("_os_activity_scope_enter", zero),
    AS("_os_activity_scope_leave", zero), AS("_os_activity_get_identifier", zero),
    // SYMBOLS-END
    {NULL, NULL}};
