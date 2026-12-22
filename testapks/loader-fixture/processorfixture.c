// Part of libloaderfixture.so: what native libraries read about the processors (cpuinfo, in ONNX Runtime, XNNPACK and
// PyTorch, gives up without /sys/devices/system/cpu/possible and present or without /proc/cpuinfo, and ONNX Runtime
// 1.22's static initializer then ended the process: issue 1045), the questions they ask about their own memory, and
// nftw and ftw. A device passes all of it. NativeLoaderTest runs it (checkLibc).
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <unistd.h>

static char err[400];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define CPU "/sys/devices/system/cpu/"

// The file read as cpuinfo reads it: open, and read until it gives nothing. Its length, or -1.
static long slurp(const char *path, char *buf, size_t size) {
  int fd = open(path, O_RDONLY);
  if (fd < 0) return -1;
  size_t at = 0;
  ssize_t n;
  while (at + 1 < size && (n = read(fd, buf + at, size - 1 - at)) > 0) at += (size_t)n;
  close(fd);
  buf[at] = 0;
  return (long)at;
}

// How many processors a list such as "0-3,6" names, and the last of them; 0 when it is not one.
static long listed(const char *s, long *last) {
  long count = 0;
  *last = -1;
  while (*s >= '0' && *s <= '9') {
    char *e;
    long from = strtol(s, &e, 10), to = from;
    if (*e == '-') to = strtol(e + 1, &e, 10);
    if (from <= *last || to < from) return 0;
    count += to - from + 1, *last = to;
    s = *e == ',' ? e + 1 : e;
  }
  return !strcmp(s, "\n") ? count : 0;
}

const char *check_processors(void) {
  static char text[1 << 18];
  long last, online_last, counts[3], n = sysconf(_SC_NPROCESSORS_ONLN);
  static const char *const lists[] = {CPU "possible", CPU "present", CPU "online"};
  for (int i = 0; i < 3; i++) {
    if (slurp(lists[i], text, sizeof text) < 0) FAIL("open(%s): errno %d", lists[i], errno);
    if (!(counts[i] = listed(text, i ? &online_last : &last))) FAIL("%s is \"%.40s\"", lists[i], text);
    if (i && (counts[i] > counts[i - 1] || online_last > last)) FAIL("%s lists more than the one before: \"%.40s\"", lists[i], text);
  }
  if (n < 1 || n > counts[2] || sysconf(_SC_NPROCESSORS_CONF) > counts[0]) FAIL("sysconf has %ld processors online, the list %ld", n, counts[2]);
  // /proc/cpuinfo has a block for each processor that is online.
  if (slurp("/proc/cpuinfo", text, sizeof text) < 0) FAIL("open(/proc/cpuinfo): errno %d", errno);
  long blocks = 0;
  for (const char *p = text; (p = strstr(p, "processor\t")); p++) blocks += p == text || p[-1] == '\n';
  if (blocks != counts[2]) FAIL("/proc/cpuinfo has %ld processors, %ld are online", blocks, counts[2]);
#ifdef __aarch64__
  if (!strstr(text, "\nFeatures\t: fp asimd ") || !strstr(text, "\nCPU implementer\t: 0x")) FAIL("/proc/cpuinfo: \"%.200s\"", text);
#endif
  // The other ways in: stdio, stat, a folder's listing, a relative path, a system call.
  FILE *f = fopen(CPU "possible", "re");
  char line[64] = "";
  if (!f || !fgets(line, sizeof line, f) || listed(line, &last) != counts[0]) FAIL("fopen(possible) reads \"%s\"", line);
  fclose(f);
  struct stat s;
  if (stat(CPU "cpu0", &s) || !S_ISDIR(s.st_mode) || access("/proc/cpuinfo", R_OK) || stat("/proc/cpuinfo", &s) || !S_ISREG(s.st_mode)) FAIL("stat: errno %d", errno);
  if (access(CPU "../cpu/./present", R_OK) || !access(CPU "no-such-file", F_OK)) FAIL("a path with .. in it, or one that is not there");
  DIR *d = opendir("/sys/devices/system/cpu");
  if (!d) FAIL("opendir: errno %d", errno);
  long folders = 0;
  int number, end;
  for (struct dirent *e; (e = readdir(d));) folders += sscanf(e->d_name, "cpu%d%n", &number, &end) == 1 && !e->d_name[end];
  closedir(d);
  if (folders < n || folders > counts[0]) FAIL("%ld cpuN folders, %ld processors", folders, n);
  long fd = syscall(__NR_openat, AT_FDCWD, CPU "present", O_RDONLY);
  if (fd < 0 || syscall(__NR_read, fd, line, sizeof line) < 2) FAIL("the openat system call: errno %d", errno);
  close((int)fd);
  // None of it is the app's to change, by any call.
  int made = open(CPU "apksim-probe", O_WRONLY | O_CREAT, 0600);
  if (made >= 0 || !unlink(CPU "online") || !rename(CPU "online", CPU "apksim-probe") || !mkdir(CPU "apksim-folder", 0700) || !rmdir(CPU "cpu0/topology") || access(CPU "online", R_OK)) FAIL("the processors' files can be changed");
  unsigned cpu = ~0u, node = ~0u;
  int at = sched_getcpu();
  if (at < 0 || at >= counts[0]) FAIL("sched_getcpu is %d", at);
  if (syscall(__NR_getcpu, &cpu, &node, NULL) || cpu >= (unsigned)counts[0] || node == ~0u) FAIL("getcpu is %u, node %u", cpu, node);
  return "ok";
}

// The kernel's files an app on any device may read and libraries do read: one that is missing here is a fault of the kind of
// issues 1045 and 1057. Left out on purpose: /proc/self/maps and the like (storage-and-device.md says which and why).
const char *check_kernel_files(void) {
  static const char *const files[] = {
      "/proc/cpuinfo", "/proc/meminfo", "/proc/self/cmdline", "/proc/self/comm", "/proc/self/io", "/proc/self/limits", "/proc/self/stat", "/proc/self/statm", "/proc/self/status",
      CPU "kernel_max", CPU "offline", CPU "online", CPU "possible", CPU "present", CPU "cpu0/topology/core_id",
      CPU "cpu0/topology/core_siblings_list", CPU "cpu0/topology/physical_package_id", CPU "cpu0/topology/thread_siblings_list"};
  static char text[1 << 18];
  size_t at = 0;
  err[0] = 0;
  for (size_t i = 0; i < sizeof files / sizeof files[0]; i++) {
    if (slurp(files[i], text, sizeof text) <= 0 && at < sizeof err) at += (size_t)snprintf(err + at, sizeof err - at, "%s%s", at ? ", " : "missing or empty: ", files[i]);
  }
  return at ? err : "ok";
}

// ---------------------------------------------------------------- the process's own memory
const char *check_own_memory(void) {
  long page = sysconf(_SC_PAGESIZE);
  char *two = mmap(NULL, (size_t)page * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (two == MAP_FAILED || mprotect(two + page, (size_t)page, PROT_NONE)) FAIL("mmap: errno %d", errno);
  memcpy(two + page - 8, "abcdefgh", 8);
  char x[4] = "", y[8] = "";
  struct iovec to[2] = {{x, 3}, {y, 5}}, from = {two + page - 8, 8}, over = {two + page - 4, 8}, bad = {two + page, 8};
  if (process_vm_readv(getpid(), to, 2, &from, 1, 0) != 8 || memcmp(x, "abc", 3) || memcmp(y, "defgh", 5)) FAIL("process_vm_readv: errno %d, \"%.3s\" \"%.5s\"", errno, x, y);
  // Longs: the last argument is on the stack on x86_64, where an int leaves its upper half to chance.
  if (syscall(__NR_process_vm_readv, getpid(), to, 2L, &from, 1L, 0L) != 8) FAIL("the process_vm_readv system call: errno %d", errno);
  // What libunwind asks: may this address be read?
  errno = 0;
  if (process_vm_readv(getpid(), to, 2, &bad, 1, 0) != -1 || errno != EFAULT) FAIL("process_vm_readv of no access: errno %d", errno);
  long part = process_vm_readv(getpid(), to, 2, &over, 1, 0);
  if (part != 4 || memcmp(x, "efg", 3) || y[0] != 'h') FAIL("process_vm_readv into a page of no access is %ld", part);
  errno = 0;
  if (process_vm_readv(getpid(), to, 2, &from, 1, 1) != -1 || errno != EINVAL) FAIL("process_vm_readv with a flag: errno %d", errno);
  if (process_vm_writev(getpid(), to, 1, &from, 1, 0) != 3 || memcmp(two + page - 8, "efgdefgh", 8)) FAIL("process_vm_writev: errno %d", errno);
  // And newer ones, and Abseil: a signal mask at that address, with a `how` there is none of.
  errno = 0;
  if (syscall(__NR_rt_sigprocmask, ~0, two + page, NULL, 8L) != -1 || errno != EFAULT) FAIL("rt_sigprocmask of no access: errno %d", errno);
  errno = 0;
  if (syscall(__NR_rt_sigprocmask, ~0, two, NULL, 8L) != -1 || errno != EINVAL) FAIL("rt_sigprocmask of a good address: errno %d", errno);
  munmap(two, (size_t)page * 2);
  // `how` is an int: what is above it in its register is not the kernel's to read.
  uint64_t none = 0, was = 0;
  if (syscall(__NR_rt_sigprocmask, 0x7700000000L | SIG_BLOCK, &none, &was, 8L)) FAIL("rt_sigprocmask, how with a dirty upper half: errno %d", errno);
  return "ok";
}

// ---------------------------------------------------------------- nftw, ftw
static char walk_top[400], walk_log[400];
static int walk_visits, walk_nested;
static int count_visits(const char *path, const struct stat *s, int type) { return walk_visits++, type == FTW_F && s->st_size != 5 ? 1 : 0; }
static int visit(const char *path, const struct stat *s, int type, struct FTW *f) {
  size_t at = strlen(walk_log);
  snprintf(walk_log + at, sizeof walk_log - at, "%s:%d:%d:%lld ", path + f->base, type, f->level,
           type == FTW_F && S_ISREG(s->st_mode) ? (long long)s->st_size : -1);
  if (type == FTW_DP && f->level == 1 && !walk_nested) walk_nested = ftw(walk_top, count_visits, 4) ? -1 : 1;
  return 0;
}
static int stop(const char *path, const struct stat *s, int type, struct FTW *f) { return type == FTW_F ? 42 : 0; }
static int erase(const char *path, const struct stat *s, int type, struct FTW *f) { return remove(path); }

const char *check_walk(const char *dir) {
  char p[500];
  snprintf(walk_top, sizeof walk_top, "%s/walkXXXXXX", dir);
  if (!mkdtemp(walk_top)) FAIL("mkdtemp: errno %d", errno);
  snprintf(p, sizeof p, "%s/sub", walk_top);
  mkdir(p, 0700);
  static const char *const files[] = {"one", "sub/two"};
  for (int i = 0; i < 2; i++) {
    snprintf(p, sizeof p, "%s/%s", walk_top, files[i]);
    int fd = open(p, O_WRONLY | O_CREAT, 0600);
    if (fd < 0 || write(fd, "12345", 5) != 5) FAIL("write %s: errno %d", p, errno);
    close(fd);
  }
  snprintf(p, sizeof p, "%s/link", walk_top);
  if (symlink("one", p)) FAIL("symlink: errno %d", errno);
  walk_log[0] = 0, walk_visits = walk_nested = 0;
  int r = nftw(walk_top, visit, 8, FTW_DEPTH | FTW_PHYS);
  // Every folder after what is in it (3, FTW_DP), the link itself (5, FTW_SL), and a file's size.
  if (r || !strstr(walk_log, "one:0:1:5 ") || !strstr(walk_log, "two:0:2:5 sub:3:1:-1 ") || !strstr(walk_log, "link:5:1:-1 ")) FAIL("nftw is %d: %s", r, walk_log);
  if (strncmp(strrchr(walk_top, '/') + 1, strstr(walk_log, "walk"), 10) || strcmp(walk_log + strlen(walk_log) - 8, ":3:0:-1 ")) FAIL("nftw ends elsewhere: %s", walk_log);
  if (walk_nested != 1 || walk_visits != 5) FAIL("ftw in nftw's callback: %d, %d files and folders", walk_nested, walk_visits);
  if ((r = nftw(walk_top, stop, 8, 0)) != 42) FAIL("nftw is %d, its callback said 42", r);
  if (nftw(walk_top, erase, 8, FTW_DEPTH | FTW_PHYS) || !access(walk_top, F_OK)) FAIL("a folder removed by nftw is still there: errno %d", errno);
  errno = 0;
  if (nftw(walk_top, stop, 8, 0) != -1 || errno != ENOENT) FAIL("nftw of nothing: errno %d", errno);
  return "ok";
}
