// Part of libloaderfixture.so: bionic calls whose structs, constants or calling convention differ from the host C
// library's, so that finding the host's function by name is wrong. Every struct a call fills is followed by guard
// bytes: the host's is often larger than Android's (a statfs of 2168 bytes against 120 on macOS), and the rest of it
// landed on whatever the caller kept next to it. Also the variadic functions (Android passes their arguments in
// registers, macOS on the stack) and dlopen's failures. A device passes all of it. NativeLoaderTest runs it.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <net/if.h>
#include <netinet/in.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <sys/timerfd.h>
#include <sys/uio.h>
#include <sys/utsname.h>
#include <termios.h>
#include <uchar.h>
#include <unistd.h>
#include <wchar.h>
#include <zlib.h>

static char err[400];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

// The struct, filled with 0xA5 like the bytes after it.
#define GUARDED(T, name) struct { T v; unsigned char after[2600]; } name; memset(&name, 0xA5, sizeof name)
#define INTACT(name) intact(name.after, sizeof name.after)
static int intact(const unsigned char *p, size_t n) {
  for (size_t i = 0; i < n; i++) if (p[i] != 0xA5) return 0;
  return 1;
}

static const char *check_uname(void) {
  GUARDED(struct utsname, u);
  if (uname(&u.v)) FAIL("uname: errno %d", errno);
  if (!INTACT(u)) FAIL("uname wrote past struct utsname");
  if (strcmp(u.v.sysname, "Linux")) FAIL("uname's sysname is \"%.60s\"", u.v.sysname);
#if defined(__aarch64__)
  if (strcmp(u.v.machine, "aarch64")) FAIL("uname's machine is \"%.60s\"", u.v.machine);
#else
  if (strcmp(u.v.machine, "x86_64")) FAIL("uname's machine is \"%.60s\"", u.v.machine);
#endif
  int major = 0, minor = -1;
  if (sscanf(u.v.release, "%d.%d", &major, &minor) != 2 || major < 3) FAIL("uname's release is \"%.60s\"", u.v.release);
  return "ok";
}

static const char *check_statfs(const char *dir) {
  int fd = open(dir, O_RDONLY | O_DIRECTORY);
  if (fd < 0) FAIL("open(%s): errno %d", dir, errno);
#define SAME(what, call, T)                                                                                       \
  do {                                                                                                            \
    GUARDED(T, s);                                                                                                \
    if (call) FAIL(what ": errno %d", errno);                                                                     \
    if (!INTACT(s)) FAIL(what " wrote past its struct");                                                          \
    if (s.v.f_bsize < 512 || s.v.f_bsize > (1 << 24) || s.v.f_frsize < 512 || s.v.f_frsize > (1 << 24))           \
      FAIL(what ": f_bsize %lu, f_frsize %lu", (unsigned long)s.v.f_bsize, (unsigned long)s.v.f_frsize);           \
    if (s.v.f_blocks * s.v.f_frsize < (1u << 24) || s.v.f_bavail > s.v.f_blocks || s.v.f_bfree > s.v.f_blocks)     \
      FAIL(what ": %lu blocks, %lu free", (unsigned long)s.v.f_blocks, (unsigned long)s.v.f_bfree);                \
  } while (0)
  SAME("statfs", statfs(dir, &s.v), struct statfs);
  SAME("statfs64", statfs64(dir, &s.v), struct statfs64);
  SAME("fstatfs", fstatfs(fd, &s.v), struct statfs);
  SAME("fstatfs64", fstatfs64(fd, &s.v), struct statfs64);
  SAME("statvfs", statvfs(dir, &s.v), struct statvfs);
  SAME("statvfs64", statvfs64(dir, &s.v), struct statvfs64);
  SAME("fstatvfs", fstatvfs(fd, &s.v), struct statvfs);
  SAME("fstatvfs64", fstatvfs64(fd, &s.v), struct statvfs64);
  struct statvfs v;
  if (statvfs(dir, &v) || v.f_namemax != 255) FAIL("statvfs: f_namemax %lu", v.f_namemax);
  errno = 0;
  if (statfs("/no/such/folder", &(struct statfs){0}) != -1 || errno != ENOENT) FAIL("statfs of no folder: errno %d", errno);
  close(fd);
  return "ok";
}

static const char *check_times(void) {
  GUARDED(struct timeval, t);
  if (gettimeofday(&t.v, NULL)) FAIL("gettimeofday: errno %d", errno);
  if (!INTACT(t)) FAIL("gettimeofday wrote past struct timeval");
  if (t.v.tv_usec < 0 || t.v.tv_usec >= 1000000) FAIL("gettimeofday gave %ld microseconds", (long)t.v.tv_usec);
  if (t.v.tv_sec < 1600000000) FAIL("gettimeofday gave %ld seconds", (long)t.v.tv_sec);
  GUARDED(struct rusage, r);
  if (getrusage(RUSAGE_SELF, &r.v)) FAIL("getrusage: errno %d", errno);
  if (!INTACT(r)) FAIL("getrusage wrote past struct rusage");
  if (r.v.ru_utime.tv_usec < 0 || r.v.ru_utime.tv_usec >= 1000000) FAIL("getrusage: ru_utime %ld us", (long)r.v.ru_utime.tv_usec);
  // Kilobytes on Linux, bytes on macOS.
  if (r.v.ru_maxrss < 1024 || r.v.ru_maxrss > 64L << 20) FAIL("getrusage: ru_maxrss %ld kB", r.v.ru_maxrss);
  return "ok";
}

// errno set to 0 and read through one pointer around a call, as the compiler does with __errno()'s answer (the function
// is const): a failure has to reach that copy.
static const char *check_socket_errno(void) {
  int *volatile where = &errno;
  int sv[2];
  char b[8];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK, 0, sv)) FAIL("socketpair: errno %d", errno);
#define FAILS(call, want) *where = 0; if ((call) != -1 || *where != (want)) FAIL(#call ": errno %d, not %d", *where, want)
  FAILS(recv(sv[0], b, sizeof b, 0), EAGAIN);
  FAILS(recvfrom(sv[0], b, sizeof b, 0, NULL, NULL), EAGAIN);
  struct iovec part = {b, sizeof b};
  FAILS(recvmsg(sv[0], &(struct msghdr){.msg_iov = &part, .msg_iovlen = 1}, 0), EAGAIN);
  FAILS(read(sv[0], b, sizeof b), EAGAIN);
  FAILS(connect(-1, (struct sockaddr *)&(struct sockaddr_in){.sin_family = AF_INET}, sizeof(struct sockaddr_in)), EBADF);
  FAILS(accept(-1, NULL, NULL), EBADF);
  FAILS(send(-1, b, 1, 0), EBADF);
  FAILS(sendmsg(-1, &(struct msghdr){.msg_iov = &part, .msg_iovlen = 1}, 0), EBADF);
  FAILS(write(-1, b, 1), EBADF);
  FAILS(getsockopt(-1, SOL_SOCKET, SO_ERROR, b, &(socklen_t){4}), EBADF);
  FAILS(getpeername(-1, (struct sockaddr *)&(struct sockaddr_storage){0}, &(socklen_t){sizeof(struct sockaddr_storage)}), EBADF);
  struct ifreq none = {.ifr_name = "nosuch0"};
  FAILS(ioctl(sv[0], SIOCGIFINDEX, &none), ENODEV);
  int timer = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK), epoll = epoll_create1(0);
  uint64_t expired;
  if (timer < 0 || epoll < 0) FAIL("timerfd_create, epoll_create1: errno %d", errno);
  FAILS(read(timer, &expired, sizeof expired), EAGAIN);
  FAILS(close(-1), EBADF);  // with an epoll instance open, which looks up every fd that closes
#undef FAILS
  close(timer);
  close(epoll);
  close(sv[0]);
  close(sv[1]);
  return "ok";
}

static const char *check_termios(void) {
  int p[2];
  if (pipe(p)) FAIL("pipe failed");
  GUARDED(struct termios, t);
  errno = 0;
  if (tcgetattr(p[0], &t.v) != -1 || errno != ENOTTY) FAIL("tcgetattr on a pipe: errno %d", errno);
  if (!INTACT(t)) FAIL("tcgetattr wrote past struct termios");
  tcgetattr(0, &t.v);  // a terminal here when apksim runs in one
  if (!INTACT(t)) FAIL("tcgetattr(0) wrote past struct termios");
  errno = 0;
  if (tcgetattr(-1, &t.v) != -1 || errno != EBADF) FAIL("tcgetattr(-1): errno %d", errno);
  close(p[0]);
  close(p[1]);
  return "ok";
}

static const char *check_sigaltstack(void) {
  GUARDED(stack_t, old);
  if (sigaltstack(NULL, &old.v)) FAIL("sigaltstack(NULL): errno %d", errno);
  if (!INTACT(old)) FAIL("sigaltstack wrote past stack_t");
  if (old.v.ss_flags & ~(SS_DISABLE | SS_ONSTACK)) FAIL("sigaltstack: ss_flags %#x", old.v.ss_flags);
  static char stack[65536];
  stack_t ss = {.ss_sp = stack, .ss_size = sizeof stack}, now;
  if (sigaltstack(&ss, NULL)) FAIL("sigaltstack(64 KB): errno %d", errno);
  if (sigaltstack(NULL, &now) || now.ss_sp != stack || now.ss_size != sizeof stack || now.ss_flags) FAIL("the stack set is not the one reported");
  errno = 0;
  ss.ss_size = 16;
  if (sigaltstack(&ss, NULL) != -1 || errno != ENOMEM) FAIL("a 16-byte stack: errno %d", errno);
  if (sigaltstack(&old.v, NULL)) FAIL("sigaltstack (restore): errno %d", errno);
  if (sigaltstack(NULL, &now) || (now.ss_flags & SS_DISABLE) != (old.v.ss_flags & SS_DISABLE)) FAIL("the old stack was not restored");
  return "ok";
}

static const char *check_rlimits(void) {
  GUARDED(struct rlimit, files);
  if (getrlimit(RLIMIT_NOFILE, &files.v)) FAIL("getrlimit(NOFILE): errno %d", errno);
  if (!INTACT(files)) FAIL("getrlimit wrote past struct rlimit");
  if (files.v.rlim_cur < 64 || files.v.rlim_cur != (rlim_t)sysconf(_SC_OPEN_MAX))
    FAIL("getrlimit(NOFILE) is %lu, sysconf(_SC_OPEN_MAX) %ld", (unsigned long)files.v.rlim_cur, sysconf(_SC_OPEN_MAX));
  struct rlimit same = files.v, again;
  if (setrlimit(RLIMIT_NOFILE, &same)) FAIL("setrlimit(NOFILE) to itself: errno %d", errno);
  if (prlimit(0, RLIMIT_NOFILE, NULL, &again)) FAIL("prlimit(NOFILE): errno %d", errno);
  if (again.rlim_cur != files.v.rlim_cur) FAIL("prlimit(NOFILE) is %lu", (unsigned long)again.rlim_cur);
  struct rlimit as;
  if (getrlimit(RLIMIT_AS, &as)) FAIL("getrlimit(AS): errno %d", errno);
  // No limit, unless the container or shell this runs in has one; macOS's own RLIM_INFINITY is another number.
  if (as.rlim_cur == 0x7fffffffffffffffUL) FAIL("getrlimit(AS) is macOS's RLIM_INFINITY");
  errno = 0;
  if (getrlimit(99, &as) != -1 || errno != EINVAL) FAIL("getrlimit(99): errno %d", errno);
  return "ok";
}

static const char *check_multibyte(void) {
  // "a", e acute, the euro sign, an emoji outside the BMP.
  static const char text[] = "a\xc3\xa9\xe2\x82\xac\xf0\x9f\x98\x80";
  static const wchar_t wide[] = {'a', 0xe9, 0x20ac, 0x1f600, 0};
  GUARDED(mbstate_t, st);
  memset(&st.v, 0, sizeof st.v);
  const char *p = text;
  for (int i = 0; i < 4; i++) {
    wchar_t c = 0;
    size_t n = mbrtowc(&c, p, strlen(p), &st.v);
    if (n != (size_t)(i + 1) || c != wide[i]) FAIL("mbrtowc %d: %zd, U+%04x", i, n, c);
    p += n;
  }
  // A character a byte at a time: the state holds what came before.
  wchar_t c = 0;
  if (mbrtowc(&c, "\xe2", 1, &st.v) != (size_t)-2 || mbsinit(&st.v)) FAIL("mbrtowc of the first of three bytes");
  if (mbrtowc(&c, "\x82", 1, &st.v) != (size_t)-2) FAIL("mbrtowc of the second of three bytes");
  if (mbrtowc(&c, "\xac", 1, &st.v) != 1 || c != 0x20ac || !mbsinit(&st.v)) FAIL("mbrtowc of the third byte: U+%04x", c);
  errno = 0;
  if (mbrtowc(&c, "\xff", 1, &st.v) != (size_t)-1 || errno != EILSEQ) FAIL("mbrtowc of 0xff: errno %d", errno);
  memset(&st.v, 0, sizeof st.v);
  if (mbrtowc(&c, "\xc0\x80", 2, &st.v) != (size_t)-1) FAIL("mbrtowc took an overlong NUL");
  memset(&st.v, 0, sizeof st.v);
  if (mbrlen(text + 1, 8, &st.v) != 2) FAIL("mbrlen");
  if (mbrtowc(&c, "", 1, &st.v) != 0 || c != 0) FAIL("mbrtowc of NUL");
  wchar_t out[16];
  const char *src = text;
  if (mbsrtowcs(NULL, &src, 0, &st.v) != 4 || src != text) FAIL("mbsrtowcs(NULL) counts wrong");
  if (mbsrtowcs(out, &src, 16, &st.v) != 4 || src || wmemcmp(out, wide, 5)) FAIL("mbsrtowcs");
  src = text;
  if (mbsnrtowcs(out, &src, 4, 16, &st.v) != 2 || out[1] != 0xe9) FAIL("mbsnrtowcs of four bytes");
  memset(&st.v, 0, sizeof st.v);
  char mb[16];
  if (wcrtomb(mb, 0x20ac, &st.v) != 3 || memcmp(mb, "\xe2\x82\xac", 3)) FAIL("wcrtomb");
  errno = 0;
  if (wcrtomb(mb, 0x110000, &st.v) != (size_t)-1 || errno != EILSEQ) FAIL("wcrtomb past Unicode: errno %d", errno);
  const wchar_t *wsrc = wide;
  if (wcsrtombs(NULL, &wsrc, 0, &st.v) != 10) FAIL("wcsrtombs(NULL) counts wrong");
  if (wcsrtombs(mb, &wsrc, sizeof mb, &st.v) != 10 || wsrc || strcmp(mb, text)) FAIL("wcsrtombs");
  wsrc = wide;
  if (wcsrtombs(mb, &wsrc, 5, &st.v) != 3 || wsrc != wide + 2) FAIL("wcsrtombs into five bytes");
  wsrc = wide;
  if (wcsnrtombs(mb, &wsrc, 2, sizeof mb, &st.v) != 3) FAIL("wcsnrtombs of two");
  char16_t u16[2] = {0, 0};
  if (mbrtoc16(&u16[0], text + 6, 4, &st.v) != 4 || mbrtoc16(&u16[1], "x", 1, &st.v) != (size_t)-3 || u16[0] != 0xd83d || u16[1] != 0xde00)
    FAIL("mbrtoc16 gave %04x %04x", u16[0], u16[1]);
  size_t first = c16rtomb(mb, 0xd83d, &st.v);
  if (first != 0 || c16rtomb(mb, 0xde00, &st.v) != 4 || memcmp(mb, text + 6, 4)) FAIL("c16rtomb");
  char32_t u32 = 0;
  if (mbrtoc32(&u32, text + 6, 4, &st.v) != 4 || u32 != 0x1f600) FAIL("mbrtoc32");
  if (c32rtomb(mb, 0xe9, &st.v) != 2) FAIL("c32rtomb");
  if (!INTACT(st)) FAIL("a multibyte function wrote past mbstate_t");
  if (mbstowcs(out, text, 16) != 4 || wcstombs(mb, wide, sizeof mb) != 10) FAIL("mbstowcs, wcstombs");
  if (mbtowc(&c, text + 3, 3) != 3 || c != 0x20ac || wctomb(mb, 0xe9) != 2) FAIL("mbtowc, wctomb");
  return "ok";
}

static const char *check_files(const char *dir) {
  char a[512], b[512];
  snprintf(a, sizeof a, "%s/libcfixture", dir);
  snprintf(b, sizeof b, "%s/libcfixture/file", dir);
  unlink(b);
  rmdir(a);
  int at = open(dir, O_RDONLY | O_DIRECTORY);
  if (at < 0) FAIL("open(%s): errno %d", dir, errno);
  if (mkdirat(at, "libcfixture", 0700)) FAIL("mkdirat: errno %d", errno);
  int fd = openat(at, "libcfixture/file", O_RDWR | O_CREAT, 0600);
  if (fd < 0) FAIL("openat: errno %d", errno);
  // Writes that msync(MS_SYNC) must keep: Linux's 4 is macOS's MS_KILLPAGES.
  size_t page = (size_t)sysconf(_SC_PAGESIZE);
  if (ftruncate(fd, (off_t)page)) FAIL("ftruncate: errno %d", errno);
  char *m = mmap(NULL, page, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (m == MAP_FAILED) FAIL("mmap: errno %d", errno);
  memset(m, 'x', page);
  if (msync(m, page, MS_SYNC)) FAIL("msync(MS_SYNC): errno %d", errno);
  if (m[0] != 'x' || m[page - 1] != 'x') FAIL("msync(MS_SYNC) lost the mapping's writes");
  char back = 0;
  if (pread(fd, &back, 1, (off_t)page - 1) != 1 || back != 'x') FAIL("msync(MS_SYNC) did not reach the file");
  errno = 0;
  if (msync(m, page, MS_SYNC | MS_ASYNC) != -1 || errno != EINVAL) FAIL("msync(MS_SYNC|MS_ASYNC): errno %d", errno);
  munmap(m, page);
  // utimensat's UTIME_OMIT and UTIME_NOW have other values on macOS, as AT_FDCWD has.
  struct timespec set[2] = {{1000, 0}, {2000, 0}}, omit[2] = {{0, UTIME_OMIT}, {3000, 0}};
  struct stat s;
  if (utimensat(AT_FDCWD, b, set, 0) || utimensat(at, "libcfixture/file", omit, 0)) FAIL("utimensat: errno %d", errno);
  if (stat(b, &s) || s.st_mtim.tv_sec != 3000) FAIL("utimensat set mtime to %ld", (long)s.st_mtim.tv_sec);
  struct timespec now[2] = {{0, UTIME_OMIT}, {0, UTIME_NOW}};
  if (futimens(fd, now) || fstat(fd, &s) || s.st_mtim.tv_sec < 1600000000) FAIL("futimens(UTIME_NOW) set mtime to %ld", (long)s.st_mtim.tv_sec);
  close(fd);
  if (faccessat(at, "libcfixture/file", R_OK, 0)) FAIL("faccessat: errno %d", errno);
  // AT_FDCWD is -100 here and -2 on macOS: a relative path is where that shows.
  errno = 0;
  if (faccessat(AT_FDCWD, "no-such-file-here", F_OK, 0) != -1 || errno != ENOENT) FAIL("faccessat(AT_FDCWD): errno %d", errno);
  errno = 0;
  if (unlinkat(AT_FDCWD, "no-such-file-here", 0) != -1 || errno != ENOENT) FAIL("unlinkat(AT_FDCWD): errno %d", errno);
  errno = 0;
  if (unlinkat(at, "libcfixture", AT_REMOVEDIR) != -1 || (errno != ENOTEMPTY && errno != EEXIST)) FAIL("unlinkat of a full folder: errno %d", errno);
  if (unlinkat(at, "libcfixture/file", 0)) FAIL("unlinkat(file): errno %d", errno);
  if (unlinkat(at, "libcfixture", AT_REMOVEDIR)) FAIL("unlinkat(AT_REMOVEDIR): errno %d", errno);
  if (!access(a, F_OK)) FAIL("unlinkat(AT_REMOVEDIR) left the folder");
  close(at);
  return "ok";
}

static void on_signal(int sig) { (void)sig; }
static const char *check_signals(void) {
  if (kill(getpid(), 0)) FAIL("kill(self, 0): errno %d", errno);
  struct sigaction sa = {.sa_handler = on_signal}, old;
  if (sigaction(SIGUSR1, &sa, &old)) FAIL("sigaction: errno %d", errno);
  // SIGUSR1 is 10 here, which macOS calls SIGBUS.
  if (raise(SIGUSR1) || kill(getpid(), SIGUSR1) || pthread_kill(pthread_self(), SIGUSR1)) FAIL("raising SIGUSR1 failed: errno %d", errno);
  sigaction(SIGUSR1, &old, NULL);
  if (raise(SIGCHLD)) FAIL("raise(SIGCHLD) failed");  // 17, macOS's SIGSTOP; ignored by default
  if (tgkill(getpid(), gettid(), 0)) FAIL("tgkill(0): errno %d", errno);
  errno = 0;
  if (tgkill(getpid(), gettid(), 99) != -1 || errno != EINVAL) FAIL("tgkill(99): errno %d", errno);
  if (pthread_kill(pthread_self(), 99) != EINVAL) FAIL("pthread_kill(99) was not EINVAL");
  // The real-time signals: bionic keeps the first for itself (seven in Android 5, ten in Android 16), glibc two.
  int first = SIGRTMIN, last = SIGRTMAX;
  if (first < 32 + 7 || first > 48 || last != 64) FAIL("SIGRTMIN is %d, SIGRTMAX %d", first, last);
  sigset_t set;
  sigemptyset(&set);
  if (sigaddset(&set, first) || sigaddset(&set, last) || !sigismember(&set, first) || !sigismember(&set, last) || sigismember(&set, first + 1)) FAIL("sigaddset(SIGRTMIN, SIGRTMAX)");
  if (sigaction(first, &sa, &old) || old.sa_handler != SIG_DFL) FAIL("sigaction(SIGRTMIN): errno %d", errno);
  int r = pthread_kill(pthread_self(), first);
  if (r || raise(first) || tgkill(getpid(), gettid(), first)) FAIL("sending SIGRTMIN with a handler set: %d, errno %d", r, errno);
  sigaction(first, &old, NULL);
  return "ok";
}

static int call_vswprintf(wchar_t *out, size_t n, const wchar_t *f, ...) {
  va_list v;
  va_start(v, f);
  int r = vswprintf(out, n, f, v);
  va_end(v);
  return r;
}
static int call_vdprintf(int fd, const char *f, ...) {
  va_list v;
  va_start(v, f);
  int r = vdprintf(fd, f, v);
  va_end(v);
  return r;
}

#pragma clang diagnostic ignored "-Wformat-truncation"
static const char *check_variadics(const char *dir) {
  wchar_t w[64];
  // More arguments than registers, integers and doubles mixed.
  int n = swprintf(w, 64, L"%d %s %ls %.2f %c %d %d %d %.1f", 7, "narrow", L"wide_", 1.5, 'z', 2, 3, 4, 9.25);
  if (n != 31 || wcscmp(w, L"7 narrow wide_ 1.50 z 2 3 4 9.2")) FAIL("swprintf gave %d characters", n);
  if (call_vswprintf(w, 64, L"%5d|%-4ls|%06.2f", 42, L"w", 3.14159) != 17 || wcscmp(w, L"   42|w   |003.14")) FAIL("vswprintf");
  if (swprintf(w, 4, L"%d", 12345) != -1) FAIL("swprintf into a short buffer was not -1");
  char s[700];
  char raw[4] = {'a', 'b', 'c', 'd'};  // no NUL: the precision bounds the read
  if (snprintf(s, sizeof s, "%.*s|%-6.3s|", 4, raw, raw) != 12 || strcmp(s, "abcd|abc   |")) FAIL("snprintf(%%.*s) gave \"%s\"", s);
  char *heap = NULL;
  if (asprintf(&heap, "%s-%d-%.3f", "asprintf", 5, 0.125) != 16 || !heap || strcmp(heap, "asprintf-5-0.125")) FAIL("asprintf gave \"%.60s\"", heap ? heap : "(null)");
  free(heap);
  int p[2];
  if (pipe(p)) FAIL("pipe failed");
  if (dprintf(p[1], "%s %d;", "dprintf", 11) != 11) FAIL("dprintf");
  if (call_vdprintf(p[1], "%s %.1f", "vdprintf", 2.5) != 12) FAIL("vdprintf");
  memset(s, 0, sizeof s);
  if (read(p[0], s, sizeof s) != 23 || strcmp(s, "dprintf 11;vdprintf 2.5")) FAIL("dprintf wrote \"%s\"", s);
  close(p[0]);
  close(p[1]);
  int a = 0, b = 0;
  wchar_t word[16];
  if (swscanf(L"12 euro 0x1f", L"%d %15ls %x", &a, word, &b) != 3 || a != 12 || b != 31 || wcscmp(word, L"euro")) FAIL("swscanf read %d and %d", a, b);
  char path[512];
  snprintf(path, sizeof path, "%s/libcfixture.txt", dir);
  FILE *f = fopen(path, "w+e");
  if (!f) FAIL("fopen: errno %d", errno);
  // Longer than any fixed buffer a formatter might use.
  static char big[9001];
  memset(big, 'b', 9000);
  if (fprintf(f, "%s", big) != 9000 || fflush(f) || ftell(f) != 9000) FAIL("fprintf of 9000 characters wrote %ld", ftell(f));
  fclose(f);
  f = fopen(path, "we");
  if (!f || fwprintf(f, L"%ls %d", L"w", 77) != 4) FAIL("fwprintf");
  fclose(f);
  memset(s, 0, sizeof s);
  f = fopen(path, "re");
  if (!f || !fgets(s, sizeof s, f) || strcmp(s, "w 77")) FAIL("fwprintf wrote \"%s\"", s);
  fclose(f);
  gzFile z = gzopen(path, "wb");
  if (!z || gzprintf(z, "%s:%d:%.1f", "gz", 3, 4.5) != 8) FAIL("gzprintf");
  gzclose(z);
  memset(s, 0, sizeof s);
  z = gzopen(path, "rb");
  if (!z || gzread(z, s, 64) != 8 || strcmp(s, "gz:3:4.5")) FAIL("gzprintf wrote \"%s\"", s);
  gzclose(z);
  unlink(path);
  errno = 0;
  if (execl("/no/such/program", "program", "one", "two", (char *)NULL) != -1 || errno != ENOENT) FAIL("execl: errno %d", errno);
  return "ok";
}

// Characters past ASCII through %ls and %lc: Android's locale is always UTF-8.
static const char *check_wide_text(void) {
  wchar_t w[16], word[16];
  char s[700];
  if (swprintf(w, 16, L"%4ls|%s", L"\u20ac", "\xc3\xa9") != 6 || wcscmp(w, L"   \u20ac|\u00e9")) FAIL("swprintf(%%ls, %%s)");
  if (snprintf(s, sizeof s, "%ls|%6.2ls|%lc", L"\u00e9\u20ac", L"abcd", (wint_t)0x20ac) != 5 + 1 + 6 + 1 + 3 ||
      strcmp(s, "\xc3\xa9\xe2\x82\xac|    ab|\xe2\x82\xac")) FAIL("snprintf(%%ls, %%lc) gave \"%s\"", s);
  static wchar_t lots[601];
  wmemset(lots, 'q', 600);
  if (snprintf(s, sizeof s, "%ls", lots) != 600 || strlen(s) != 600) FAIL("snprintf of 600 wide characters gave %zu", strlen(s));
  if (swscanf(L"\u20acuro", L"%15ls", word) != 1 || wcscmp(word, L"\u20acuro")) FAIL("swscanf(%%ls)");
  return "ok";
}

static const char *check_dlopen(const char *dir) {
  dlerror();
  void *self = dlopen(NULL, RTLD_NOW);
  if (!self || !dlsym(self, "getpid")) FAIL("dlopen(NULL) does not give the process's libraries");
  void *libc = dlopen("libc.so", RTLD_NOW);
  if (!libc || dlsym(libc, "getpid") != dlsym(RTLD_DEFAULT, "getpid")) FAIL("dlopen(libc.so)");
  // A system library's handle finds the library's own function, not one of that name an app's library defines: this one
  // defines getpagesize (loaderfixture.c, interposing it).
  Dl_info info;
  void *pagesize = dlsym(libc, "getpagesize");
  if (pagesize && dladdr(pagesize, &info) && info.dli_fname && strstr(info.dli_fname, "loaderfixture")) FAIL("dlsym(libc.so, getpagesize) is this library's own");
  static const char *system_libs[] = {"libm.so", "libdl.so", "liblog.so", "libandroid.so", "libz.so", "libEGL.so", "libGLESv2.so"};
  for (size_t i = 0; i < sizeof system_libs / sizeof system_libs[0]; i++)
    if (!dlopen(system_libs[i], RTLD_NOW)) FAIL("dlopen(%s): %s", system_libs[i], dlerror());
  // The APK's own libraries, by name and through a folder that holds no such file.
  if (!dlopen("libloaderfixture.so", RTLD_NOW | RTLD_NOLOAD)) FAIL("dlopen(libloaderfixture.so, RTLD_NOLOAD): %s", dlerror());
  if (dlerror()) FAIL("dlerror after a dlopen that worked");
  static const char *absent[] = {"libdoesnotexist.so", "libOpenCL.so", "/vendor/lib64/libOpenCL.so", "/no/such/folder/libnope.so"};
  for (size_t i = 0; i < sizeof absent / sizeof absent[0]; i++) {
    if (dlopen(absent[i], RTLD_NOW)) {
      if (i == 0 || i == 3) FAIL("dlopen(%s) gave a handle", absent[i]);
      continue;  // a device may have OpenCL
    }
    const char *e = dlerror();
    if (!e || !strstr(e, strrchr(absent[i], '/') ? strrchr(absent[i], '/') + 1 : absent[i])) FAIL("dlerror after dlopen(%s): %s", absent[i], e ? e : "NULL");
    if (dlerror()) FAIL("dlerror did not clear the error");
  }
  if (dlopen("libdoesnotexist.so", RTLD_NOW | RTLD_NOLOAD)) FAIL("dlopen(RTLD_NOLOAD) of no library gave a handle");
  if (dlsym(RTLD_DEFAULT, "no_such_symbol_here")) FAIL("dlsym found a symbol nobody has");
  dlerror();
  // Functions of macOS, glibc and the JVM that Android has not.
  static const char *hosts[] = {"mach_absolute_time", "NSLog", "gnu_get_libc_version", "JNI_CreateJavaVM"};
  for (size_t i = 0; i < sizeof hosts / sizeof hosts[0]; i++) {
    if (dlsym(RTLD_DEFAULT, hosts[i])) FAIL("dlsym found %s", hosts[i]);
    const char *why = dlerror();
    if (!why || !strstr(why, hosts[i])) FAIL("dlerror after dlsym(%s): %s", hosts[i], why ? why : "NULL");
  }
  if (dlsym(RTLD_DEFAULT, "no_such_symbol_here")) FAIL("dlsym found a symbol nobody has");
  const char *e = dlerror();
  if (!e || !strstr(e, "no_such_symbol_here")) FAIL("dlerror after dlsym: %s", e ? e : "NULL");
  (void)dir;
  return "ok";
}

// Whether a probe for a system library apksim has nothing of finds it (a device has these).
static const char *probe_unimplemented(void) {
  static const char *libs[] = {"libvulkan.so", "libaaudio.so", "libOpenSLES.so", "libneuralnetworks.so", "/system/lib64/libvulkan.so"};
  for (size_t i = 0; i < sizeof libs / sizeof libs[0]; i++)
    if (dlopen(libs[i], RTLD_NOW)) FAIL("dlopen(%s) gave a handle", libs[i]);
  return "none";
}

// hostfixture.c
const char *check_numbers(void);
const char *check_locale(void);
const char *check_glob(const char *dir);
const char *check_traceme(void);
const char *check_proc(void);
const char *check_proc_lists(const char *folder);
const char *check_java_names_last(JNIEnv *env);
const char *check_text(const char *dir);
const char *check_transfers(const char *dir);
const char *check_messages(void);
const char *check_attributes(const char *dir);
const char *check_pushed(const char *dir);
// processorfixture.c
const char *check_processors(void);
const char *check_kernel_files(void);
const char *check_own_memory(void);
const char *check_walk(const char *dir);

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_checkLibc(JNIEnv *env, jobject self, jstring jname, jstring jdir) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL), *dir = (*env)->GetStringUTFChars(env, jdir, NULL);
  const char *r = !strcmp(name, "uname")          ? check_uname()
                  : !strcmp(name, "statfs")       ? check_statfs(dir)
                  : !strcmp(name, "times")        ? check_times()
                  : !strcmp(name, "socketErrno")  ? check_socket_errno()
                  : !strcmp(name, "termios")      ? check_termios()
                  : !strcmp(name, "sigaltstack")  ? check_sigaltstack()
                  : !strcmp(name, "rlimits")      ? check_rlimits()
                  : !strcmp(name, "multibyte")    ? check_multibyte()
                  : !strcmp(name, "files")        ? check_files(dir)
                  : !strcmp(name, "signals")      ? check_signals()
                  : !strcmp(name, "variadics")    ? check_variadics(dir)
                  : !strcmp(name, "wideText")     ? check_wide_text()
                  : !strcmp(name, "numbers")      ? check_numbers()
                  : !strcmp(name, "locale")       ? check_locale()
                  : !strcmp(name, "glob")         ? check_glob(dir)
                  : !strcmp(name, "traceme")      ? check_traceme()
                  : !strcmp(name, "proc")         ? check_proc()
                  : !strcmp(name, "procLists")    ? check_proc_lists(dir)
                  : !strcmp(name, "javaNames")    ? check_java_names_last(env)
                  : !strcmp(name, "text")         ? check_text(dir)
                  : !strcmp(name, "transfers")    ? check_transfers(dir)
                  : !strcmp(name, "messages")     ? check_messages()
                  : !strcmp(name, "attributes")   ? check_attributes(dir)
                  : !strcmp(name, "pushed")       ? check_pushed(dir)
                  : !strcmp(name, "processors")   ? check_processors()
                  : !strcmp(name, "kernelFiles")  ? check_kernel_files()
                  : !strcmp(name, "ownMemory")    ? check_own_memory()
                  : !strcmp(name, "walk")         ? check_walk(dir)
                  : !strcmp(name, "dlopen")       ? check_dlopen(dir)
                  : !strcmp(name, "unimplemented") ? probe_unimplemented()
                                                  : "no such check";
  (*env)->ReleaseStringUTFChars(env, jname, name);
  (*env)->ReleaseStringUTFChars(env, jdir, dir);
  return (*env)->NewStringUTF(env, r);
}
