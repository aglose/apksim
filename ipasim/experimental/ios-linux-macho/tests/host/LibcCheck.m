// The C library beyond what HostCheck.m covers: where Darwin's values, layouts and habits differ from glibc's.
#include "Check.h"
#include <alloca.h>
#include <copyfile.h>
#include <err.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <inttypes.h>
#include <libgen.h>
#include <libkern/OSAtomic.h>
#include <libkern/OSByteOrder.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <os/log.h>
#include <os/proc.h>
#include <os/signpost.h>
#include <pwd.h>
#include <regex.h>
#include <semaphore.h>
#include <setjmp.h>
#include <signal.h>
#include <sys/attr.h>
#include <sys/clonefile.h>
#include <sys/errno.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/resource.h>
#include <sys/statvfs.h>
#include <sys/uio.h>
#include <sys/xattr.h>
#include <syslog.h>
#include <wctype.h>
#include <xlocale.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <os/lock.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>


static char dir[256];
static const char *in_dir(const char *name) { static char p[4][512]; static int i; snprintf(p[i = (i + 1) % 4], 512, "%s/%s", dir, name); return p[i]; }

static void text(void) {
  // Any int may come: code passes characters of an NSString.
  int odd = 0;
  for (int c = 128; c < 0x20000; c += 37) odd |= isalpha(c) | isdigit(c) | isspace(c) | isupper(c) | isalnum(c) | ispunct(c) | isxdigit(c) | (toupper(c) ^ c) | (tolower(c) ^ c);
  CHECK(!odd && !isspace(-1) && !isalpha(-1000000) && isalpha('a') && isdigit('7') && toupper('q') == 'Q' && !isalpha(0x7fffffff));
  char b[128], *e;
  snprintf(b, sizeof b, "%p %p", NULL, (void *)0x1f);
  CHECK(!strcmp(b, "0x0 0x1f"));
  snprintf(b, sizeof b, "%-6p|%5d", NULL, 3);
  CHECK(!strcmp(b, "0x0   |    3"));
  CHECK(!strcmp(strerror(0), "Undefined error: 0") && !strcmp(strerror(2), "No such file or directory") && !strcmp(strerror(34), "Result too large"));
  CHECK(!strcmp(strerror(60), "Operation timed out") && !strcmp(strerror(35), "Resource temporarily unavailable") && !strcmp(strerror(61), "Connection refused") && !strcmp(strerror(777), "Unknown error: 777"));
  CHECK(strerror_r(2, b, sizeof b) == 0 && strerror_r(2, b, 5) == 34 && strlen(b) == 4 && strerror_r(777, b, sizeof b) == 22);
  void *p = realloc(malloc(8), 0);
  CHECK(p != NULL);
  free(p);
  CHECK(setlocale(0, "") && !strcmp(setlocale(0, NULL), "C") && setlocale(4, "C") && setlocale(6, NULL) && !setlocale(0, "xx_YY"));
  CHECK(!strcmp(strnstr("one two", "two", 7), "two") && !strnstr("one two", "two", 6) && strnstr("x", "", 1));
  strcpy(b, "/a/b/c.txt");
  CHECK(!strcmp(basename(b), "c.txt") && !strcmp(dirname(b), "/a/b") && !strcmp(b, "/a/b/c.txt"));  // Darwin's leave their argument alone
  CHECK(fls(0) == 0 && fls(1) == 1 && fls(-1) == 32 && flsl(1l << 40) == 41 && flsll(8) == 4 && ffsl(8) == 4 && ffsll(1ll << 40) == 41);
  memset(b, 1, 8);
  CHECK(memset_s(b, 8, 0, 4) == 0 && b[3] == 0 && b[4] == 1 && timingsafe_bcmp("abc", "abc", 3) == 0 && timingsafe_bcmp("abc", "abd", 3) != 0);
  void *l = newlocale(0x3f, "C", NULL);
  CHECK(l && strtod_l("1.5x", &e, l) == 1.5 && *e == 'x' && strtod_l("2.5", NULL, NULL) == 2.5 && strtol_l("0x1f", NULL, 16, l) == 31);
  CHECK(snprintf_l(b, sizeof b, l, "%.2f %s %d", 1.25, "x", 7) == 8 && !strcmp(b, "1.25 x 7") && uselocale(NULL));
  freelocale(l);
  struct tm t = {.tm_mday = 2, .tm_year = 100};
  CHECK(strftime_l(b, sizeof b, "%Y-%m-%d %a", &t, NULL) && !strcmp(b, "2000-01-02 Sun"));
  memset(&t, 0, sizeof t);
  CHECK(strptime_l("2021-03-04", "%Y-%m-%d", &t, NULL) && t.tm_year == 121 && t.tm_mon == 2);
  time_t z = 0;
  CHECK(ctime_r(&z, b) == b && strstr(b, "1970"));
  int sorted[] = {1, 3, 5, 7}, five = 5;
  CHECK(bsearch_b(&five, sorted, 4, 4, ^(const void *a, const void *b) { return *(int *)a - *(int *)b; }) == &sorted[2]);
  regex_t re; regmatch_t m[2];
  CHECK(regcomp(&re, "([a-z]+)[0-9]", REG_EXTENDED | REG_ICASE) == 0 && re.re_nsub == 1 && regexec(&re, "--ABC1", 2, m, 0) == 0 && m[0].rm_so == 2 && m[0].rm_eo == 6 && m[1].rm_eo == 5 && regexec(&re, "--", 0, NULL, 0) == 1);
  regfree(&re);
}

static void files(void) {
  const char *path = in_dir("file");
  int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644);
  CHECK(fd >= 0 && write(fd, "0123456789", 10) == 10);
  size_t page = 16384;
  CHECK(ftruncate(fd, page) == 0);
  char *m = mmap(NULL, page, 3, 1, fd, 0);
  m[0] = 'x';
  CHECK(msync(m, page, 0x10) == 0);  // MS_SYNC
  CHECK(pread(fd, m + 100, 1, 0) == 1 && m[100] == 'x');
  munmap(m, page);
  m = mmap(NULL, page, 3, 0x1002, -1, 0);
  m[0] = 'y';
  CHECK(madvise(m, page, 4) == 0 && m[0] == 'y');  // MADV_DONTNEED keeps the contents
  CHECK(madvise(m, page, 3) == 0 && madvise(m, page, 1) == 0 && madvise(m, page, 5) == 0 && madvise(m, page, 8) == 0);
  munmap(m, page);
  struct { off_t start, len; pid_t pid; short type, whence; } lock = {0, 0, 0, 3 /* F_WRLCK */, 0};
  CHECK(fcntl(fd, 8 /* F_SETLK */, &lock) == 0);
  lock.type = 1;
  CHECK(fcntl(fd, 7 /* F_GETLK */, &lock) == 0 && lock.type == 2 /* F_UNLCK: our own does not count */);
  lock.type = 2;
  CHECK(fcntl(fd, 9 /* F_SETLKW */, &lock) == 0);
  CHECK(fcntl(fd, 73 /* F_SETNOSIGPIPE */, 1) == 0);
  struct { uint32_t flags; int mode; off_t offset, length, allocated; } store = {4, 3, 0, 65536, 0};
  CHECK(fcntl(fd, 42 /* F_PREALLOCATE */, &store) == 0 && store.allocated >= 65536);
  struct stat st, before;
  CHECK(fstat(fd, &before) == 0 && before.st_size == (off_t)page);
  usleep(20000);
  struct timeval tv[2] = {{1000, 5}, {2000, 250000}};
  memset((char *)&tv[0].tv_usec + 4, 0xff, 4);  // the padding after a 32-bit tv_usec
  CHECK(utimes(path, tv) == 0 && stat(path, &st) == 0 && st.st_mtimespec.tv_sec == 2000 && st.st_mtimespec.tv_nsec == 250000000);
  CHECK(futimes(fd, NULL) == 0 && fstat(fd, &st) == 0 && st.st_mtimespec.tv_sec > 1000000);
  CHECK(st.st_birthtimespec.tv_sec == before.st_birthtimespec.tv_sec && st.st_birthtimespec.tv_nsec == before.st_birthtimespec.tv_nsec && st.st_birthtimespec.tv_nsec != st.st_ctimespec.tv_nsec);
  // Extended attributes, whose names need no prefix.
  char b[256];
  CHECK(setxattr(path, "com.example.a", "value", 5, 0, 0) == 0 && getxattr(path, "com.example.a", b, sizeof b, 0, 0) == 5 && !memcmp(b, "value", 5));
  CHECK(setxattr(path, "com.example.a", "v", 1, 0, 2 /* XATTR_CREATE */) == -1 && errno == EEXIST);
  CHECK(getxattr(path, "com.example.none", b, sizeof b, 0, 0) == -1 && errno == 93 /* ENOATTR */);
  CHECK(listxattr(path, b, sizeof b, 0) == 14 && !strcmp(b, "com.example.a") && fsetxattr(fd, "b", "2", 1, 0, 0) == 0 && fgetxattr(fd, "b", NULL, 0, 0, 0) == 1);
  CHECK(removexattr(path, "com.example.a", 0) == 0 && getxattr(path, "com.example.a", NULL, 0, 0, 0) == -1);
  close(fd);
  struct statfs fs;
  memset(&fs, 0, sizeof fs);
  CHECK(statfs(dir, &fs) == 0 && fs.f_bsize >= 512 && fs.f_blocks > 0 && fs.f_bavail <= fs.f_blocks && !strcmp(fs.f_fstypename, "apfs") && fs.f_mntonname[0] == '/' && sizeof fs == 2168);
  struct statvfs vfs;
  CHECK(statvfs(dir, &vfs) == 0 && vfs.f_frsize >= 512 && vfs.f_blocks > 0 && vfs.f_namemax == 255);
  FILE *f = fopen(path, "w+");
  struct { fpos_t at; long canary; } pos = {0, 0x77};
  fputs("hello", f);
  CHECK(fgetpos(f, &pos.at) == 0 && pos.at == 5 && pos.canary == 0x77);
  fputs("more", f);
  CHECK(fsetpos(f, &pos.at) == 0 && fgetc(f) == 'm');
  fclose(f);
  CHECK(open(in_dir("none"), O_RDONLY) == -1 && errno == ENOENT && open(path, O_CREAT | O_EXCL | O_RDWR, 0600) == -1 && errno == EEXIST);
}

static const char *put(const char *name, const char *text) {
  const char *path = in_dir(name);
  FILE *f = fopen(path, "w");
  fputs(text, f);
  fclose(f);
  return path;
}
static _Bool holds(const char *path, const char *text) {
  char b[64] = "";
  FILE *f = fopen(path, "r");
  if (!f) return 0;
  b[fread(b, 1, sizeof b - 1, f)] = 0;
  fclose(f);
  return !strcmp(b, text);
}
static void copies(void) {
  char a[256], b[256], c[256];
  strcpy(a, put("copy-a", "0123456789"));
  strcpy(b, in_dir("copy-b"));
  strcpy(c, in_dir("copy-c"));
  struct stat st;
  struct timeval tv[2] = {{1000, 0}, {2000, 0}};
  CHECK(chmod(a, 0440) == 0 && setxattr(a, "com.example.a", "value", 5, 0, 0) == 0 && utimes(a, tv) == 0);
  // A clone has everything the file has, and does not replace another file.
  int clone[] = {COPYFILE_CLONE, COPYFILE_CLONE_FORCE, COPYFILE_ALL};
  for (int i = 0; i < 3; i++) {
    CHECK(copyfile(a, b, NULL, clone[i]) == 0 && holds(b, "0123456789"));
    CHECK(getxattr(b, "com.example.a", NULL, 0, 0, 0) == 5);
    CHECK(stat(b, &st) == 0 && (st.st_mode & 07777) == 0440 && st.st_mtimespec.tv_sec == 2000);
    errno = 0;
    put("copy-c", "other");
    CHECK(i == 2 || (copyfile(c, b, NULL, clone[i]) == -1 && errno == EEXIST && holds(b, "0123456789")));
    CHECK(unlink(b) == 0);
  }
  CHECK(clonefile(a, b, 0) == 0 && holds(b, "0123456789") && getxattr(b, "com.example.a", NULL, 0, 0, 0) == 5);
  CHECK(clonefile(a, b, 0) == -1 && errno == EEXIST && unlink(b) == 0);
  // The volume of both has one identifier. What is not known here is said to be unsupported.
  struct attrlist want = {.bitmapcount = ATTR_BIT_MAP_COUNT, .volattr = ATTR_VOL_INFO | ATTR_VOL_UUID};
  struct { uint32_t length; uint8_t id[16]; } id1 = {0}, id2 = {0};
  int at = open(a, O_RDONLY), folder = open(in_dir("."), O_RDONLY | O_DIRECTORY);
  CHECK(fgetattrlist(at, &want, &id1, sizeof id1, 0) == 0 && id1.length == 20 && id1.id[0]);
  CHECK(getattrlist(in_dir("."), &want, &id2, sizeof id2, 0) == 0 && !memcmp(&id1, &id2, sizeof id1));
  want.volattr = 0;
  want.bitmapcount = 1;
  CHECK(getattrlist(a, &want, &id2, sizeof id2, 0) == -1 && errno == EINVAL);
  // Renaming in a folder that is open; 4: only if the name is free, 2: both change places.
  put("at-1", "one");
  put("at-2", "two");
  CHECK(renameatx_np(folder, "at-1", folder, "at-2", 4) == -1 && errno == EEXIST);
  CHECK(renameatx_np(folder, "at-1", folder, "at-2", 2) == 0 && holds(in_dir("at-1"), "two") && holds(in_dir("at-2"), "one"));
  close(at);
  close(folder);
  // Onto itself, by its own name or another one.
  chmod(a, 0644);
  CHECK(copyfile(a, a, NULL, COPYFILE_DATA) == 0 && holds(a, "0123456789"));
  CHECK(link(a, b) == 0 && copyfile(a, b, NULL, COPYFILE_ALL) == 0 && holds(a, "0123456789") && unlink(b) == 0);
  CHECK(symlink(a, b) == 0 && copyfile(a, b, NULL, COPYFILE_DATA) == 0 && holds(a, "0123456789"));
  int in = open(a, O_RDONLY), out = open(a, O_WRONLY);
  CHECK(fcopyfile(in, out, NULL, COPYFILE_DATA) == 0 && holds(a, "0123456789"));
  CHECK(copyfile(a, a, NULL, COPYFILE_DATA | COPYFILE_EXCL) == -1 && errno == EEXIST);
  // Links: the target's contents or the link itself.
  put("copy-c", "a longer text than that");
  CHECK(copyfile(b, c, NULL, COPYFILE_ALL) == 0 && holds(c, "0123456789") && lstat(c, &st) == 0 && S_ISREG(st.st_mode));
  CHECK(copyfile(b, c, NULL, COPYFILE_ALL | COPYFILE_NOFOLLOW_SRC | COPYFILE_UNLINK) == 0);
  CHECK(lstat(c, &st) == 0 && S_ISLNK(st.st_mode));
  CHECK(copyfile(put("copy-d", "new"), c, NULL, COPYFILE_DATA | COPYFILE_NOFOLLOW_DST) == -1 && holds(a, "0123456789"));
  CHECK(copyfile(in_dir("copy-d"), c, NULL, COPYFILE_DATA | COPYFILE_UNLINK) == 0);
  CHECK(holds(a, "0123456789") && holds(c, "new"));
  // Moved, looked at only.
  CHECK(copyfile(c, b, NULL, COPYFILE_ALL | COPYFILE_MOVE | COPYFILE_UNLINK) == 0);
  CHECK(holds(b, "new") && access(c, F_OK) == -1 && holds(a, "0123456789"));
  CHECK(copyfile(a, c, NULL, COPYFILE_ALL | COPYFILE_CHECK) == COPYFILE_XATTR);
  CHECK(copyfile(b, c, NULL, COPYFILE_ALL | COPYFILE_CHECK) == 0 && access(c, F_OK) == -1);
  errno = 0;
  CHECK(copyfile(NULL, c, NULL, COPYFILE_ALL) == -1 && errno == EINVAL);
  CHECK(copyfile(a, c, NULL, COPYFILE_DATA | COPYFILE_PACK) == -1 && errno == ENOTSUP && access(c, F_OK) == -1);
  // Folders: alone, or with what is in them, also when the copy is made inside.
  char inner[256];
  CHECK(mkdir(c, 0750) == 0 && mkdir(in_dir("copy-c/sub"), 0700) == 0 && symlink("one", in_dir("copy-c/link")) == 0);
  put("copy-c/one", "1");
  put("copy-c/sub/two", "2");
  CHECK(copyfile(c, in_dir("copy-e"), NULL, COPYFILE_ALL) == 0 && access(in_dir("copy-e/one"), F_OK) == -1);
  CHECK(stat(in_dir("copy-e"), &st) == 0 && (st.st_mode & 07777) == 0750);
  strcpy(inner, in_dir("copy-c/sub/copy"));
  CHECK(copyfile(c, inner, NULL, COPYFILE_ALL | COPYFILE_RECURSIVE) == 0);
  CHECK(holds(in_dir("copy-c/sub/copy/sub/two"), "2") && access(in_dir("copy-c/sub/copy/sub/copy"), F_OK) == -1);
  CHECK(clonefile(c, in_dir("copy-f"), 0) == 0 && holds(in_dir("copy-f/sub/copy/one"), "1"));
  CHECK(lstat(in_dir("copy-f/link"), &st) == 0 && S_ISLNK(st.st_mode));
  CHECK(clonefile(c, in_dir("copy-f"), 0) == -1 && errno == EEXIST);
}

// err(3), mkpath_np, and the header of an image that dlopen gave.
int mkpath_np(const char *, mode_t), mkpathat_np(int, const char *, mode_t);
const struct mach_header *_dyld_get_dlopen_image_header(void *);
static void errors_and_paths(void) {
  char line[256] = "";
  FILE *f = fmemopen(line, sizeof line, "w");
  err_set_file(f);
  setprogname("check");
  warnx("%d of %s", 2, "three");
  errno = EAGAIN;
  warn("again %d", 1);
  warnc(ENOENT, NULL);
  fflush(f);
  CHECK(!strcmp(line, "check: 2 of three\ncheck: again 1: Resource temporarily unavailable\ncheck: No such file or directory\n"));
  err_set_file(NULL);
  fclose(f);
  struct stat st;
  errno = 0;
  CHECK(mkpath_np(in_dir("path/to/here/"), 0700) == 0 && stat(in_dir("path/to/here"), &st) == 0 && (st.st_mode & 07777) == 0700);
  CHECK(mkpath_np(in_dir("path/to/here"), 0700) == EEXIST && errno == 0);
  put("path/file", "1");
  CHECK(mkpath_np(in_dir("path/file/below"), 0700) == ENOTDIR);
  // EEXIST says that the folder is there, as the manual has it: something else in its place is an error.
  CHECK(mkpath_np(in_dir("path/file"), 0700) == ENOTDIR && mkpathat_np(AT_FDCWD, in_dir("path/file/"), 0700) == ENOTDIR);
  CHECK(symlink("here", in_dir("path/to/link")) == 0 && mkpath_np(in_dir("path/to/link"), 0700) == EEXIST);
  CHECK(symlink("nowhere", in_dir("path/to/lost")) == 0 && mkpath_np(in_dir("path/to/lost"), 0700) == ENOTDIR);
  CHECK(mkpath_np(in_dir("path/new/."), 0700) == 0 && stat(in_dir("path/new"), &st) == 0 && (st.st_mode & 07777) == 0700);
  CHECK(mkpathat_np(AT_FDCWD, in_dir("path/two"), 0755) == 0 && access(in_dir("path/two"), F_OK) == 0);
  CHECK(!_dyld_get_dlopen_image_header(NULL));
  Dl_info d = {0};
  void *self = dlopen(_dyld_get_image_name(0), RTLD_NOW);
  CHECK(dladdr((void *)errors_and_paths, &d) && self && _dyld_get_dlopen_image_header(self) == d.dli_fbase);
}
__attribute__((noinline)) static int leaf(int x) { return x * 3 + 1; }
static void devices(void) {
  char s[64]; size_t n = sizeof s; int v = 0; uint64_t big = 0;
  CHECK(sysctlbyname("hw.machine", s, &n, NULL, 0) == 0 && !strncmp(s, "iPhone", 6) && n == strlen(s) + 1);
  n = sizeof v;
  CHECK(sysctlbyname("hw.logicalcpu", &v, &n, NULL, 0) == 0 && v > 0 && n == 4);
  n = sizeof big;
  CHECK(sysctlbyname("hw.memsize", &big, &n, NULL, 0) == 0 && big > 1 << 28 && n == 8);
  n = sizeof v;
  CHECK(sysctlbyname("hw.", &v, &n, NULL, 0) == -1 && errno == ENOENT && sysctlbyname("hw.cpu", &v, &n, NULL, 0) == -1);
  n = 0;
  CHECK(sysctlbyname("hw.machine", NULL, &n, NULL, 0) == 0 && n > 6);
  n = 3;
  CHECK(sysctlbyname("hw.machine", s, &n, NULL, 0) == -1 && errno == ENOMEM);
  int mib[4] = {1, 14, 1, getpid()};  // KERN_PROC_PID: how an app asks whether a debugger is attached, or when it started
  struct { struct timeval start; void *p[2]; int flag; char stat; pid_t pid; char rest[604]; } info;
  _Static_assert(sizeof info == 648, "kinfo_proc");
  memset(&info, 0xff, sizeof info);
  n = sizeof info;
  CHECK(sysctl(mib, 4, &info, &n, NULL, 0) == 0 && n == 648 && !(info.flag & 0x800) && info.pid == getpid());
  struct timeval now;
  gettimeofday(&now, NULL);
  CHECK(now.tv_sec - info.start.tv_sec >= 0 && now.tv_sec - info.start.tv_sec < 120);
  mach_task_basic_info_data_t basic = {0};
  unsigned count = MACH_TASK_BASIC_INFO_COUNT;
  CHECK(task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&basic, &count) == 0 && basic.resident_size > 1 << 20 && basic.virtual_size >= basic.resident_size && count == 12);
  task_vm_info_data_t vm = {0};
  count = TASK_VM_INFO_COUNT;
  CHECK(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) == 0 && vm.phys_footprint > 1 << 20 && vm.resident_size > 1 << 20 && offsetof(task_vm_info_data_t, phys_footprint) == 144);
  vm_statistics64_data_t hv = {0};
  count = HOST_VM_INFO64_COUNT;
  CHECK(host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&hv, &count) == 0 && hv.free_count > 0 && sizeof hv == 152);
  size_t page = 0;
  CHECK(host_page_size(mach_host_self(), &page) == 0 && page == getpagesize() && os_proc_available_memory() > 1 << 20);
  uintptr_t at = 0;
  CHECK(vm_allocate(mach_task_self_, &at, 40000, 1) == 0 && at && !*(char *)at);
  *(char *)at = 1;
  CHECK(vm_deallocate(mach_task_self_, at, 40000) == 0);
  at = 0;
  CHECK(vm_map(mach_task_self_, &at, 1 << 20, (1 << 19) - 1, 1, 0, 0, 0, 3, 7, 1) == 0 && at && !(at & ((1 << 19) - 1)));  // as Dart takes its heap
  ((char *)at)[0] = ((char *)at)[(1 << 20) - 1] = 1;
  uintptr_t again = at;
  CHECK(vm_map(mach_task_self_, &again, 1 << 14, 0, 0, 0, 0, 0, 3, 7, 1) == 3 && again == at);  // there is something
  CHECK(vm_map(mach_task_self_, &again, 1 << 14, 5, 1, 0, 0, 0, 3, 7, 1) == 4);
  // Code at a second address, as Dart has it for its callbacks; and memory that is written to is not quietly copied.
  uintptr_t code = (uintptr_t)leaf & ~(uintptr_t)(getpagesize() - 1), length = (uintptr_t)leaf + 64 - code;
  vm_prot_t allowed = 0, most = 0;
  CHECK(vm_remap(mach_task_self_, &at, length, 0, 0x4000, mach_task_self_, code, 0, &allowed, &most, 1) == 0 && allowed == 5 && most == 5);
  CHECK(((int (*)(int))(at + ((uintptr_t)leaf - code)))(5) == 16);
  uintptr_t other = 0;
  CHECK(vm_remap(mach_task_self_, &other, 1 << 14, 0, 1, mach_task_self_, at + (1 << 19), 0, &allowed, &most, 1) == 5);
  CHECK(vm_remap(mach_task_self_, &other, 1 << 14, 0, 1, mach_task_self_, at + (1 << 19), 1, &allowed, &most, 1) == 0 && ((char *)other)[0] == 0 && other != at + (1 << 19));
  CHECK(vm_deallocate(mach_task_self_, other, 1 << 14) == 0);
  CHECK(vm_deallocate(mach_task_self_, at, 1 << 20) == 0);
  struct rusage ru;
  CHECK(getrusage(RUSAGE_SELF, &ru) == 0 && ru.ru_maxrss > 4 << 20 && sizeof ru == 144);  // bytes
  struct rlimit rl;
  CHECK(getrlimit(RLIMIT_NOFILE, &rl) == 0 && rl.rlim_cur >= 64 && rl.rlim_cur <= rl.rlim_max && setrlimit(RLIMIT_NOFILE, &rl) == 0);
  CHECK(fork() == -1);
  malloc_zone_t *zone = malloc_default_zone(); void *p = malloc_zone_malloc(zone, 100);
  CHECK(p && malloc_size(p) >= 100 && malloc_good_size(100) >= 100);
  malloc_zone_free(zone, p);
}

static void maths(void) {
  CHECK(__sinpi(1) == 0 && __cospi(0.5) == 0 && __sinpi(0.5) == 1 && __cospi(1) == -1 && __cospif(1.5f) == 0 && __sinpi(-2) == 0);
  CHECK(fabs(__sinpi(0.25) - M_SQRT1_2) < 1e-15 && fabs(__cospi(1.75) - M_SQRT1_2) < 1e-15 && isnan(__sinpi(INFINITY)));
  int sign = 0;
  CHECK(fabs(lgamma_r(-0.5, &sign) - 1.265512123484645) < 1e-12 && sign == -1);
}

static void *threads_name(void *out) {
  pthread_setname_np("a name of more than fifteen characters");
  pthread_getname_np(pthread_self(), out, 64);
  return NULL;
}
static uint32_t shared_bits;
static void threads(void) {
  uint64_t a = 0, b = 0, c = 0;
  CHECK(pthread_threadid_np(NULL, &a) == 0 && pthread_threadid_np(pthread_self(), &b) == 0 && a && a == b);
  dispatch_semaphore_t up = dispatch_semaphore_create(0), down = dispatch_semaphore_create(0);
  __block uint64_t other = 0; __block pthread_t thread;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ pthread_threadid_np(NULL, &other); thread = pthread_self(); dispatch_semaphore_signal(up); dispatch_semaphore_wait(down, DISPATCH_TIME_FOREVER); });
  dispatch_semaphore_wait(up, DISPATCH_TIME_FOREVER);
  CHECK(pthread_threadid_np(thread, &c) == 0 && c == other && c != a);
  dispatch_semaphore_signal(down);
  CHECK(pthread_mach_thread_np(pthread_self()) == mach_thread_self() && mach_thread_self());
  char name[64] = "";
  pthread_t t;
  pthread_create(&t, NULL, threads_name, name);
  pthread_join(t, NULL);
  CHECK(!strcmp(name, "a name of more than fifteen characters"));
  char *top = pthread_get_stackaddr_np(pthread_self());
  size_t size = pthread_get_stacksize_np(pthread_self());
  CHECK((char *)&name < top && (char *)&name > top - size && size >= 512 << 10);
  pthread_attr_t at;
  size_t n = 0; int d = 0;
  pthread_attr_init(&at);
  CHECK(pthread_attr_getstacksize(&at, &n) == 0 && n == 524288 && pthread_attr_getdetachstate(&at, &d) == 0 && d == PTHREAD_CREATE_JOINABLE);
  pthread_attr_setstacksize(&at, 1 << 20); pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
  CHECK(pthread_attr_getstacksize(&at, &n) == 0 && n == 1 << 20 && pthread_attr_getdetachstate(&at, &d) == 0 && d == PTHREAD_CREATE_DETACHED);
  CHECK(pthread_attr_set_qos_class_np(&at, QOS_CLASS_UTILITY, 0) == 0 && pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0) == 0);
  static pthread_mutex_t rec = PTHREAD_RECURSIVE_MUTEX_INITIALIZER, check = {0x32AAABA1, {0}}, plain = PTHREAD_MUTEX_INITIALIZER;
  static pthread_cond_t cond = PTHREAD_COND_INITIALIZER;
  CHECK(!pthread_mutex_lock(&rec) && !pthread_mutex_lock(&rec) && !pthread_mutex_unlock(&rec) && !pthread_mutex_unlock(&rec) && pthread_mutex_unlock(&rec) == EPERM);
  CHECK(!pthread_mutex_lock(&check) && pthread_mutex_lock(&check) == 11 /* EDEADLK */ && !pthread_mutex_unlock(&check));
  double start = now_ms();
  pthread_mutex_lock(&plain);
  CHECK(pthread_mutex_trylock(&plain) == 16 /* EBUSY */);
  CHECK(pthread_cond_timedwait_relative_np(&cond, &plain, &(struct timespec){0, 30000000}) == 60 /* ETIMEDOUT */ && now_ms() - start >= 29);
  pthread_mutex_unlock(&plain);
  // Locks: one that several threads fight for, and what its owner is.
  static os_unfair_lock l;
  static int spin;
  __block long guarded = 0, spun = 0;
  dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t i) {
    for (int k = 0; k < 3000; k++) { os_unfair_lock_lock(&l); guarded++; os_unfair_lock_unlock(&l); OSSpinLockLock(&spin); spun++; OSSpinLockUnlock(&spin); }
  });
  CHECK(guarded == 24000 && spun == 24000 && l._os_unfair_lock_opaque == 0 && spin == 0);
  os_unfair_lock_assert_not_owner(&l);
  CHECK(os_unfair_lock_trylock(&l) && !os_unfair_lock_trylock(&l));
  os_unfair_lock_assert_owner(&l);
  os_unfair_lock_unlock(&l);
  shared_bits = 5;
  CHECK(OSAtomicOr32(2, &shared_bits) == 7 && OSAtomicAnd32(3, &shared_bits) == 3 && OSAtomicOr32Orig(8, &shared_bits) == 3 && shared_bits == 11 && OSAtomicXor32(1, &shared_bits) == 10);
  // Bits count from the most significant one of each byte.
  shared_bits = 0;
  CHECK(!OSAtomicTestAndSetBarrier(0, &shared_bits) && shared_bits == 0x80 && OSAtomicTestAndSetBarrier(0, &shared_bits) && OSAtomicTestAndClear(0, &shared_bits) && !shared_bits);
  long word = 4; int64_t sum = 1;
  CHECK(OSAtomicCompareAndSwapLong(4, 6, &word) && !OSAtomicCompareAndSwapLong(4, 7, &word) && word == 6 && OSAtomicAdd64Barrier(4, &sum) == 5);
}

// ---- What a crash reporter or a dependency container looks up ----
__attribute__((used, section("__DATA,apx_check"))) static long entries[3] = {11, 22, 33};
__attribute__((noinline)) void find_me(void) { __asm__ volatile(""); }
__attribute__((noinline)) static int depth(int n, void **frames) { int r = n ? depth(n - 1, frames) : backtrace(frames, 32); __asm__ volatile(""); return r; }
__attribute__((noinline)) static void images(void) {
  unsigned long n = 0;
  long *e = (long *)getsectiondata(&_mh_execute_header, "__DATA", "apx_check", &n);
  CHECK(e == entries && n == sizeof entries);
  CHECK(!getsectiondata(&_mh_execute_header, "__DATA", "none", &n) && getsegmentdata(&_mh_execute_header, "__TEXT", &n) == (void *)&_mh_execute_header && n > 1000);
  Dl_info d = {0};
  CHECK(dladdr((void *)find_me, &d) && !strcmp(d.dli_sname, "find_me") && d.dli_saddr == (void *)find_me && d.dli_fbase == &_mh_execute_header && strstr(d.dli_fname, "LibcCheck"));
  CHECK(!dladdr((void *)8, &d));
  void *frames[32];
  int k = depth(5, frames);
  CHECK(k >= 8 && k <= 32);
  char **names = backtrace_symbols(frames, k);
  CHECK(names && strstr(names[2], "LibcCheck") && strstr(names[2], "depth") && strstr(names[6], "images"));
  free(names);
}

uintptr_t _objc_rootRetainCount(id);
extern char _os_activity_none[64];
static void logging(void) {
#define LOG(...) do { char buf_[__builtin_os_log_format_buffer_size(__VA_ARGS__)]; __builtin_os_log_format(buf_, __VA_ARGS__); \
    _os_log_impl(&__dso_handle, os_log_create("dev.apksim", "check"), 0, FIRST(__VA_ARGS__, 0), (uint8_t *)buf_, sizeof buf_); } while (0)
#define FIRST(a, ...) a
  LOG("log1 %.3s|%.*s|%s", "abcdef", 2, "xyz", "end");
  errno = 2;
  LOG("log2 %d %m %d", 1, 3);
  LOG("log3 %{public}s %{private}d %llu %5.1f %%", "p", -4, 1ull << 40, 2.25);
  LOG("log4 %{public, mask.hash}s %d", "masked", 9);
  os_log_t mine = os_log_create("dev.apksim", "check"), other = os_log_create("dev.apksim", "other");
  CHECK(mine == os_log_create("dev.apksim", "check") && mine != other);
  // Static objects have no count in front of them, where it would be another variable.
  CHECK(_objc_rootRetainCount(OS_LOG_DEFAULT) == UINTPTR_MAX && _objc_rootRetainCount((__bridge id)(void *)_os_activity_none) == UINTPTR_MAX);
}

// ---- POSIX that the SDK declares ----
static jmp_buf place;
static int by_name(const struct dirent **a, const struct dirent **b) { return alphasort(a, b); }
static int visible(const struct dirent *e) { return e->d_name[0] != '.'; }
static _Atomic int signalled;
static void on_signal(int sig) { signalled = sig; }
static void on_info(int sig, siginfo_t *info, void *context) { signalled = info->si_signo * 100 + (context != NULL); }
__attribute__((noinline, noreturn)) static void jump(int with) { longjmp(place, with); }
typedef struct { sigset_t set; int got[3]; long canary; _Atomic int count; } Waited;
static void *wait_for_signals(void *p) {
  Waited *w = p;
  for (int i = 0; i < 2; i++) { w->got[0] = sigwait(&w->set, w->got + 1 + i); w->count++; }
  return NULL;
}
static _Bool counted(Waited *w, int n) {
  for (int i = 0; i < 1000 && w->count < n; i++) usleep(5000);
  return w->count == n;
}
static void signals(void) {
  // A thread that waits for signals gets Darwin's numbers, of a mask of 4 bytes, and before a handler does.
  static Waited w;
  signalled = 0;
  w.canary = -1;
  sigset_t old, pending;
  pthread_t t;
  CHECK(!sigemptyset(&w.set) && !sigaddset(&w.set, SIGUSR1));
  CHECK(!sigaddset(&w.set, SIGBUS) && !sigaddset(&w.set, SIGURG));
  CHECK(signal(SIGUSR1, on_signal) != SIG_ERR && !pthread_sigmask(SIG_BLOCK, &w.set, &old));
  CHECK(!pthread_create(&t, NULL, wait_for_signals, &w));
  CHECK(!kill(getpid(), SIGUSR1) && counted(&w, 1) && w.got[0] == 0 && w.got[1] == SIGUSR1 && signalled == 0);
  CHECK(!pthread_kill(t, SIGBUS) && counted(&w, 2) && w.got[2] == SIGBUS && w.canary == -1);
  if (w.count == 2) pthread_join(t, NULL);
  // Blocked, it is pending; unblocked, it comes.
  CHECK(!raise(SIGUSR1) && !signalled && !sigpending(&pending) && pending == 1u << (SIGUSR1 - 1));
  CHECK(!pthread_sigmask(SIG_SETMASK, &old, NULL) && signalled == SIGUSR1 && !sigpending(&pending) && !pending);
  int got = 0;
  CHECK(!pthread_sigmask(SIG_BLOCK, &w.set, NULL) && !kill(getpid(), SIGURG));
  CHECK(!sigwait(&w.set, &got) && got == SIGURG);
  pthread_sigmask(SIG_SETMASK, &old, NULL);
  errno = 0;
  CHECK(sigaddset(&w.set, 0) == -1 && errno == EINVAL);
  CHECK(sigdelset(&w.set, NSIG) == -1 && sigismember(&w.set, -1) == -1);
  signal(SIGUSR1, SIG_DFL);
}
// Signals for another thread, which has them for itself. Without the mask or the handler they would end the process.
typedef struct { sigset_t set; int got, more; _Atomic int step; int pipe[2]; ssize_t red; int error; } Target;
static _Atomic pthread_t interrupted;
static void on_interrupt(int sig) { interrupted = pthread_self(); signalled = sig; }
static _Bool reached(Target *t, int step) {
  for (int i = 0; i < 2000 && t->step < step; i++) usleep(5000);
  return t->step >= step;
}
static void *busy_first(void *p) {  // in sigwait only after the signals were sent
  Target *t = p;
  t->step = 1;
  while (t->step < 2) usleep(1000);
  sigwait(&t->set, &t->got);
  sigwait(&t->set, &t->more);
  return NULL;
}
static void *reads_pipe(void *p) {
  Target *t = p;
  char c;
  t->step = 1;
  t->red = read(t->pipe[0], &c, 1);
  t->error = errno;
  t->step = 2;
  return NULL;
}
static long kept_below(long n) {  // for a while, below the stack pointer, where iOS lets a function keep 128 bytes
  __asm__("str %0, [sp, #-16]\n mov x9, #500\n 1: subs x9, x9, #1\n b.ne 1b\n ldr %0, [sp, #-16]"
          : "+r"(n) : : "x9", "cc", "memory");
  return n;
}
static void *keeps_below(void *p) {
  Target *t = p;
  t->more = 0;
  t->step = 1;
  for (long n = 0; t->step < 2; n++) t->more += kept_below(n) != n;
  return NULL;
}
static void *exits_in_handler(void *p) { ((Target *)p)->step = 1; for (;;) usleep(1000); }
static void on_exit_thread(int sig) { pthread_exit((void *)(intptr_t)sig); }
static void signals_for_threads(void) {
  static Target t;
  sigset_t old, pending;
  pthread_t thread = NULL;
  signalled = 0;
  sigemptyset(&t.set);
  sigaddset(&t.set, SIGUSR1);
  sigaddset(&t.set, SIGUSR2);
  // To a thread that has them blocked, at once after its start and before it waits; they are pending for it alone.
  CHECK(!pthread_sigmask(SIG_BLOCK, &t.set, &old) && !pthread_create(&thread, NULL, busy_first, &t));
  CHECK(!pthread_kill(thread, SIGUSR1) && reached(&t, 1) && !pthread_kill(thread, SIGUSR2));
  CHECK(!sigpending(&pending) && !pending);
  t.step = 2;
  CHECK(!pthread_join(thread, NULL) && t.got + t.more == SIGUSR1 + SIGUSR2);
  // To the process, of whose threads none takes it: GCD's do not either.
  dispatch_semaphore_t sent = dispatch_semaphore_create(0);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ kill(getpid(), SIGUSR1); dispatch_semaphore_signal(sent); });
  dispatch_semaphore_wait(sent, DISPATCH_TIME_FOREVER);
  CHECK(!sigpending(&pending) && pending == 1u << (SIGUSR1 - 1) && !sigwait(&t.set, &t.got) && t.got == SIGUSR1);
  pthread_sigmask(SIG_SETMASK, &old, NULL);
  // The main thread takes it: its handler runs there.
  signal(SIGUSR1, on_interrupt);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ kill(getpid(), SIGUSR1); });
  for (int i = 0; i < 2000 && !signalled; i++) usleep(5000);
  CHECK(signalled == SIGUSR1 && interrupted == pthread_self());
  // A handler runs in the thread that the signal is for, and a call that waits there ends, without SA_RESTART.
  struct sigaction act = {.sa_handler = on_interrupt};
  t.step = 0;
  CHECK(!pipe(t.pipe) && !sigaction(SIGUSR1, &act, NULL));
  CHECK(!pthread_create(&thread, NULL, reads_pipe, &t) && reached(&t, 1));
  for (int i = 0; i < 1000 && t.step < 2; i++) { pthread_kill(thread, SIGUSR1); usleep(10000); }
  CHECK(t.step == 2 && t.red == -1 && t.error == EINTR && interrupted == thread);
  if (t.step < 2) write(t.pipe[1], "", 1);
  // One that is ignored is nothing to a thread, and one with SA_RESTART does not end the call.
  signal(SIGUSR1, SIG_IGN);
  signal(SIGUSR2, on_interrupt);
  pthread_join(thread, NULL);
  t.step = signalled = 0;
  CHECK(!pthread_create(&thread, NULL, reads_pipe, &t) && reached(&t, 1) && !pthread_kill(thread, SIGUSR1));
  usleep(20000);
  CHECK(!pthread_kill(thread, SIGUSR2));
  for (int i = 0; i < 2000 && !signalled; i++) usleep(5000);
  CHECK(signalled == SIGUSR2 && interrupted == thread && t.step == 1);
  CHECK(write(t.pipe[1], "", 1) == 1 && !pthread_join(thread, NULL) && t.red == 1);
  // Many at once leave the thread's own work and its stack alone.
  t.step = 0;
  signal(SIGUSR1, on_interrupt);
  CHECK(!pthread_create(&thread, NULL, keeps_below, &t) && reached(&t, 1));
  int refused = 0;
  for (int i = 0; i < 5000; i++) refused += pthread_kill(thread, i & 1 ? SIGUSR1 : SIGUSR2) != 0;
  t.step = 2;
  CHECK(!pthread_join(thread, NULL) && !refused && !t.more);
  // A handler may end its thread.
  void *result = NULL;
  t.step = 0;
  signal(SIGUSR1, on_exit_thread);
  CHECK(!pthread_create(&thread, NULL, exits_in_handler, &t) && reached(&t, 1) && !pthread_kill(thread, SIGUSR1));
  CHECK(!pthread_join(thread, &result) && result == (void *)SIGUSR1);
  close(t.pipe[0]);
  close(t.pipe[1]);
  signal(SIGUSR1, SIG_DFL);
  signal(SIGUSR2, SIG_DFL);
}
static void posix(void) {
  volatile int kept = 1; double volatile d = 1.5;
  int how = setjmp(place);
  if (how < 2) { kept += 10; d *= 2; jump(how ? 5 : 0); }  // longjmp(0) arrives as 1
  CHECK(how == 5 && kept == 21 && d == 6 && sizeof(jmp_buf) == 192 && sizeof(sigjmp_buf) == 196);
  sigjmp_buf other;
  if (!sigsetjmp(other, 1)) siglongjmp(other, 3); else kept = 99;
  CHECK(kept == 99);

  char *text = NULL, *line = NULL; size_t size = 0, cap = 0;
  FILE *f = open_memstream(&text, &size);
  fprintf(f, "one\ntwo;three"); fclose(f);
  CHECK(size == 13 && !strcmp(text, "one\ntwo;three"));
  f = fmemopen(text, size, "r");
  CHECK(getline(&line, &cap, f) == 4 && !strcmp(line, "one\n") && getdelim(&line, &cap, ';', f) == 4 && !strcmp(line, "two;"));
  CHECK(fgetln(f, &size) && size == 5 && getline(&line, &cap, f) == -1);
  fclose(f); free(text); free(line);
  struct tm tm = {0};
  CHECK(strptime("2021-03-04 05:06:07", "%Y-%m-%d %H:%M:%S", &tm) && tm.tm_year == 121 && tm.tm_mon == 2 && tm.tm_yday == 62 && timegm(&tm) == 1614834367);
  CHECK(PATH_MAX == 1024 && sched_yield() == 0 && sched_get_priority_min(SCHED_FIFO) == 15 && sched_get_priority_max(SCHED_RR) == 47);
  struct sched_param sp = {0}; int policy = 0;
  CHECK(!pthread_getschedparam(pthread_self(), &policy, &sp) && policy == SCHED_OTHER && sp.sched_priority == 31);
  char number[40];
  snprintf(number, sizeof number, "%" PRId64 "|%" PRIx32 "|%" PRIuPTR, INT64_MIN, 255u, (uintptr_t)7);
  CHECK(!strcmp(number, "-9223372036854775808|ff|7"));

  OSQueueHead stack = OS_ATOMIC_QUEUE_INIT; OSFifoQueueHead queue = OS_ATOMIC_FIFO_QUEUE_INIT;
  struct node { int n; struct node *next; } nodes[3] = {{1}, {2}, {3}};
  for (int i = 0; i < 3; i++) OSAtomicEnqueue(&stack, nodes + i, offsetof(struct node, next));
  int order = 0;
  for (struct node *n; (n = OSAtomicDequeue(&stack, offsetof(struct node, next)));) order = order * 10 + n->n;
  for (int i = 0; i < 3; i++) OSAtomicFifoEnqueue(&queue, nodes + i, offsetof(struct node, next));
  for (struct node *n; (n = OSAtomicFifoDequeue(&queue, offsetof(struct node, next)));) order = order * 10 + n->n;
  CHECK(order == 321123);

  sem_t unnamed;
  CHECK(sem_init(&unnamed, 0, 1) == -1 && errno == ENOSYS);  // as on a device, where code falls back to sem_open
  sem_t *sem = sem_open("/apx-check", O_CREAT, 0600, 1);
  CHECK(sem != SEM_FAILED && !sem_wait(sem) && sem_trywait(sem) == -1 && errno == EAGAIN && !sem_post(sem) && !sem_close(sem) && !sem_unlink("/apx-check"));

  for (int i = 0; i < 3; i++) fclose(fopen(in_dir((const char *[]){"scan/b", "scan/a", "scan/.c"}[(mkdir(in_dir("scan"), 0755), i)]), "w"));
  struct dirent **list = NULL;
  CHECK(scandir(in_dir("scan"), &list, visible, by_name) == 2 && !strcmp(list[0]->d_name, "a") && !strcmp(list[1]->d_name, "b"));
  struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
  int fd = open(in_dir("scan/a"), O_RDWR);
  CHECK(!fcntl(fd, F_SETLK, &lock) && !(lock.l_type = F_RDLCK, fcntl(fd, F_GETLK, &lock)) && lock.l_type == F_UNLCK);
  close(fd);

  // The app's handler is called when the app raises the signal, and given back to the next one that installs its own.
  CHECK(signal(SIGUSR1, on_signal) == SIG_DFL && !raise(SIGUSR1) && signalled == SIGUSR1);
  struct sigaction act = {.sa_sigaction = on_info, .sa_flags = SA_SIGINFO}, old;
  CHECK(!sigaction(SIGUSR1, &act, &old) && old.sa_handler == on_signal && !kill(getpid(), SIGUSR1) && signalled == SIGUSR1 * 100 + 1);
  CHECK(signal(SIGKILL, on_signal) == SIG_ERR);
  // One that the kernel raises: a file that reaches the limit. Handled or ignored, the write says so.
  struct rlimit had, little = {10, 0};
  CHECK(!getrlimit(RLIMIT_FSIZE, &had));
  little.rlim_max = had.rlim_max;
  fd = open(in_dir("scan/b"), O_WRONLY | O_TRUNC);
  signal(SIGXFSZ, on_signal);
  CHECK(!setrlimit(RLIMIT_FSIZE, &little) && write(fd, "0123456789", 10) == 10 && write(fd, "x", 1) == -1 && errno == EFBIG && signalled == SIGXFSZ);
  signalled = 0;
  signal(SIGXFSZ, SIG_IGN);
  CHECK(write(fd, "x", 1) == -1 && errno == EFBIG && !signalled && !setrlimit(RLIMIT_FSIZE, &had) && write(fd, "x", 1) == 1);
  signal(SIGXFSZ, SIG_DFL);
  close(fd);
  // The processor's time: the handler is called, though the signal was ignored before, and the app goes on.
  CHECK(!getrlimit(RLIMIT_CPU, &had));
  little = (struct rlimit){1, had.rlim_max};
  signal(SIGXCPU, SIG_IGN), signal(SIGXCPU, on_signal);
  signalled = 0;
  CHECK(!setrlimit(RLIMIT_CPU, &little));
  for (time_t end = time(NULL) + 60; !signalled && time(NULL) < end;) {}
  CHECK(signalled == SIGXCPU && !setrlimit(RLIMIT_CPU, &had));
  signal(SIGXCPU, SIG_DFL);
  sigset_t set, was;
  sigemptyset(&set); sigaddset(&set, SIGPIPE);
  CHECK(!pthread_sigmask(SIG_BLOCK, &set, &was) && !pthread_sigmask(SIG_SETMASK, &was, &set) && sigismember(&set, SIGPIPE) && set == 1u << 12);

  int mib[4]; size_t count = 4;
  CHECK(!sysctlnametomib("hw.cputype", mib, &count) && count == 2);
  int type = 0; size = 4;
  CHECK(!sysctl(mib, 2, &type, &size, NULL, 0) && type == 0x0100000c && sysctlnametomib("no.such", mib, &count) == -1 && errno == ENOENT);
  struct kinfo_proc self; size = sizeof self;
  CHECK(!sysctl((int[]){CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()}, 4, &self, &size, NULL, 0) && !(self.kp_proc.p_flag & P_TRACED) && self.kp_proc.p_pid == getpid() && self.kp_eproc.e_ppid == 1);
  os_log(OS_LOG_DEFAULT, "from the header: %d", 1);
}

static void ended(void) { write(1, "atexit ran\n", 11); }
int main(void) {
  if (crash_wanted("unfair")) { static os_unfair_lock l; os_unfair_lock_lock(&l); os_unfair_lock_lock(&l); }
  if (crash_wanted("raise")) raise(6);
  if (crash_wanted("errx")) { atexit(ended); errx(3, "no %s", "way"); }
  snprintf(dir, sizeof dir, "%s/libc-check", getenv("HOME") ? getenv("HOME") : "/tmp");
  mkdir(dir, 0755);
  text();
  files();
  copies();
  errors_and_paths();
  devices();
  maths();
  threads();
  images();
  signals();
  signals_for_threads();
  posix();
  logging();
  atexit(ended);
  done();
}
