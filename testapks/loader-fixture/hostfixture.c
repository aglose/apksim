// Part of libloaderfixture.so: functions of bionic that macOS or glibc has under the same name, but with other
// constants, structs or types (scripts/native-census.tsv, native/bionic_libc.c), so that the host's own would answer
// wrongly or write past the caller's struct. A device passes all of it. NativeLoaderTest runs it (checkLibc).
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <fenv.h>
#include <float.h>
#include <fnmatch.h>
#include <ifaddrs.h>
#include <libgen.h>
#include <limits.h>
#include <locale.h>
#include <malloc.h>
#include <math.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <pthread.h>
#include <pwd.h>
#include <regex.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/resource.h>
#include <sys/sendfile.h>
#include <sys/socket.h>
#include <unistd.h>
#include <wchar.h>

static char err[400];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define GUARDED(T, name) struct { T v; unsigned char after[512]; } name; memset(&name, 0xA5, sizeof name)
static int intact(const unsigned char *p, size_t n) {
  for (size_t i = 0; i < n; i++) if (p[i] != 0xA5) return 0;
  return 1;
}
#define INTACT(name) intact(name.after, sizeof name.after)

// The NDK aliases strerror_r to the GNU one under _GNU_SOURCE; this is the symbol the rest of the world links.
extern int posix_strerror_r(int, char *, size_t) __asm__("strerror_r");

static void *join_itself(void *arg) { return (void *)(intptr_t)pthread_join(pthread_self(), NULL); }

const char *check_numbers(void) {
  // Error 35 is EDEADLK here and EAGAIN on macOS.
  char text[128] = "";
  if (!strstr(strerror(EDEADLK), "eadlock")) FAIL("strerror(EDEADLK) is \"%.80s\"", strerror(EDEADLK));
  int r = posix_strerror_r(EDEADLK, text, sizeof text);
  if (r || !strstr(text, "eadlock")) FAIL("strerror_r(EDEADLK) is %d, \"%.80s\"", r, text);
  if (!posix_strerror_r(EDEADLK, text, 4)) FAIL("strerror_r into 4 bytes says nothing");
  // long double is an IEEE quad: 112 bits of fraction, in a vector register.
  char *end;
  locale_t c = newlocale(LC_ALL_MASK, "C", NULL);
  static const double values[] = {0.5, -2.5, 1.5e300, -1e-300, 4.9406564584124654e-324, 0.0};
  for (size_t i = 0; i < sizeof values / sizeof values[0]; i++) {
    char s[64];
    wchar_t w[64];
    snprintf(s, sizeof s, "%.17gx", values[i]);
    for (size_t k = 0; k <= strlen(s); k++) w[k] = (wchar_t)s[k];
    wchar_t *wend;
    if ((double)strtold(s, &end) != values[i] || *end != 'x') FAIL("strtold(\"%s\") is %.17g, strtod %.17g at \"%s\"", s, (double)strtold(s, &end), strtod(s, NULL), end);
    if ((double)strtold_l(s, NULL, c) != values[i]) FAIL("strtold_l(\"%s\") is %.17g", s, (double)strtold_l(s, NULL, c));
    if ((double)wcstold(w, &wend) != values[i] || *wend != L'x') FAIL("wcstold(L\"%s\") is %.17g", s, (double)wcstold(w, &wend));
  }
  freelocale(c);
  if (!isinf((double)strtold("-inf", NULL)) || !isnan((double)strtold("nan", NULL))) FAIL("strtold of inf or nan");
  volatile double zero = 0, nothing = NAN;
  if (ilogb(zero) != FP_ILOGB0 || ilogb(nothing) != FP_ILOGBNAN || ilogbf((float)zero) != FP_ILOGB0) FAIL("ilogb(0) is %d, of NAN %d", ilogb(zero), ilogb(nothing));
  if (ilogb(1024) != 10 || ilogbf(0.5f) != -1) FAIL("ilogb(1024) is %d", ilogb(1024));
  static const int modes[] = {FE_UPWARD, FE_DOWNWARD, FE_TOWARDZERO, FE_TONEAREST};
  static const double up[] = {2, 1, 1, 1}, down[] = {-1, -2, -1, -1};
  volatile double plus = 1.2, minus = -1.2;
  for (int i = 0; i < 4; i++) {
    if (fesetround(modes[i])) FAIL("fesetround(%d) failed", modes[i]);
    int mode = fegetround();
    double a = nearbyint(plus), b = nearbyint(minus);
    if (mode != modes[i] || a != up[i] || b != down[i]) {
      fesetround(FE_TONEAREST);
      FAIL("fesetround(%d): fegetround %d, 1.2 is %g, -1.2 is %g", modes[i], mode, a, b);
    }
  }
  struct lconv *l = localeconv();
  if (strcmp(l->decimal_point, ".") || l->int_frac_digits != CHAR_MAX || l->p_sign_posn != CHAR_MAX) FAIL("localeconv: \"%s\", %d", l->decimal_point, l->int_frac_digits);
  if (sched_get_priority_max(SCHED_FIFO) != 99 || sched_get_priority_min(SCHED_RR) != 1 || sched_get_priority_max(SCHED_OTHER)) FAIL("sched_get_priority_max(SCHED_FIFO) is %d", sched_get_priority_max(SCHED_FIFO));
  pthread_mutexattr_t attr;
  int type = -1;
  pthread_mutexattr_init(&attr);
  pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
  if (pthread_mutexattr_setprotocol(&attr, PTHREAD_PRIO_INHERIT)) FAIL("pthread_mutexattr_setprotocol failed");
  if (pthread_mutexattr_gettype(&attr, &type) || type != PTHREAD_MUTEX_RECURSIVE) FAIL("the mutex type is %d after its protocol", type);
  pthread_mutex_t m;
  pthread_mutex_init(&m, &attr);
  if (pthread_mutex_lock(&m) || pthread_mutex_trylock(&m)) FAIL("a recursive mutex with a protocol does not recurse");
  pthread_mutex_unlock(&m);
  pthread_mutex_unlock(&m);
  pthread_mutex_destroy(&m);
  pthread_t thread;
  void *joined = NULL;
  if (pthread_create(&thread, NULL, join_itself, NULL) || pthread_join(thread, &joined) || (intptr_t)joined != EDEADLK) FAIL("pthread_join of the thread itself is %ld", (long)(intptr_t)joined);
  struct passwd *pw = getpwuid(getuid());
  if (!pw || pw->pw_uid != getuid() || !pw->pw_name[0] || pw->pw_dir[0] != '/' || !strstr(pw->pw_shell, "sh")) FAIL("getpwuid(getuid()) is %s", pw ? pw->pw_name : "NULL");
  GUARDED(struct passwd, own);
  struct passwd *out = NULL;
  char buf[512];
  if (getpwuid_r(getuid(), &own.v, buf, sizeof buf, &out) || out != &own.v || strcmp(own.v.pw_name, pw->pw_name)) FAIL("getpwuid_r");
  if (!INTACT(own)) FAIL("getpwuid_r wrote past struct passwd");
  return "ok";
}

const char *check_text(const char *dir) {
  // bionic's regex_t is 32 bytes against glibc's 64, its regmatch_t 16 against 8; REG_NEWLINE and REG_NOSUB swap.
  GUARDED(regex_t, re);
  regmatch_t m[4];
  int r = regcomp(&re.v, "^([a-z]+)=(.*)$", REG_EXTENDED | REG_NEWLINE);
  if (r || !INTACT(re)) FAIL("regcomp is %d%s", r, INTACT(re) ? "" : " and wrote past regex_t");
  if (re.v.re_nsub != 2) FAIL("re_nsub is %zu", re.v.re_nsub);
  r = regexec(&re.v, "one\nkey=value\ntwo", 4, m, 0);
  if (r || m[0].rm_so != 4 || m[0].rm_eo != 13 || m[1].rm_so != 4 || m[1].rm_eo != 7 || m[2].rm_so != 8 || m[3].rm_so != -1) FAIL("regexec is %d, %d to %d, %d to %d", r, (int)m[0].rm_so, (int)m[0].rm_eo, (int)m[1].rm_so, (int)m[1].rm_eo);
  if (regexec(&re.v, "nothing", 4, m, 0) != REG_NOMATCH) FAIL("regexec matched nothing");
  regfree(&re.v);
  r = regcomp(&re.v, "(", REG_EXTENDED);
  char text[80] = "";
  if (r != REG_EPAREN || !regerror(r, &re.v, text, sizeof text) || !text[0]) FAIL("regcomp(\"(\") is %d, \"%s\"", r, text);
  if (fnmatch("a/*", "a/b/c", FNM_PATHNAME) != FNM_NOMATCH || fnmatch("a/*", "a/b/c", 0)) FAIL("fnmatch(FNM_PATHNAME)");
  if (fnmatch("\\*", "\\x", FNM_NOESCAPE) || fnmatch("\\*", "\\x", 0) != FNM_NOMATCH) FAIL("fnmatch(FNM_NOESCAPE)");
  // In read-only memory: bionic's leave the path alone, glibc's dirname writes into it.
  if (strcmp(basename("/usr/lib/"), "lib") || strcmp(dirname("/usr/lib/"), "/usr")) FAIL("basename is \"%s\", dirname \"%s\"", basename("/usr/lib/"), dirname("/usr/lib/"));
  if (strcmp(basename("/"), "/") || strcmp(basename(""), ".") || strcmp(dirname("file"), ".") || strcmp(dirname("/file"), "/")) FAIL("basename or dirname of a short path");
  int fd = open(dir, O_RDONLY | O_DIRECTORY);
  if (pathconf(dir, _PC_NAME_MAX) != 255 || fpathconf(fd, _PC_NAME_MAX) != 255) FAIL("pathconf(_PC_NAME_MAX) is %ld", pathconf(dir, _PC_NAME_MAX));
  close(fd);
  // The streams of code built for an old Android, &__sF[0..2], each 152 bytes.
  extern char old_streams[] __asm__("__sF");
  FILE *old_in = (FILE *)old_streams, *old_err = (FILE *)(old_streams + 304);
  if (fileno(old_in) != 0 || fileno(old_err) != 2 || ferror(old_err) || fputs("", old_err) < 0 || fflush(old_err)) FAIL("__sF[2] is file %d", fileno(old_err));
  if (fileno(stdin) != 0 || fileno(stderr) != 2 || ferror(stderr) || isatty(2)) FAIL("stderr is file %d", fileno(stderr));
  return "ok";
}

const char *check_transfers(const char *dir) {
  char a[512], buf[64] = "";
  snprintf(a, sizeof a, "%s/hostfixtureXXXXXX", dir);
  int in = mkostemp(a, O_CLOEXEC | O_APPEND);
  if (in < 0) FAIL("mkostemp: errno %d", errno);
  if (!(fcntl(in, F_GETFD) & FD_CLOEXEC) || !(fcntl(in, F_GETFL) & O_APPEND)) FAIL("mkostemp: no O_CLOEXEC or O_APPEND");
  unlink(a);
  if (write(in, "0123456789", 10) != 10) FAIL("write: errno %d", errno);
  if (lseek(in, 0, SEEK_DATA) != 0 || lseek(in, 0, SEEK_HOLE) != 10) FAIL("lseek: data at %ld, a hole at %ld", (long)lseek(in, 0, SEEK_DATA), (long)lseek(in, 0, SEEK_HOLE));
  if (posix_fadvise(in, 0, 0, POSIX_FADV_SEQUENTIAL)) FAIL("posix_fadvise failed");
  // sendfile's arguments are out, in, offset, count; macOS's another order, and to a socket only.
  int pair[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) FAIL("socketpair: errno %d", errno);
  off_t at = 2;
  if (sendfile(pair[0], in, &at, 5) != 5 || at != 7 || read(pair[1], buf, sizeof buf) != 5 || memcmp(buf, "23456", 5)) FAIL("sendfile: offset %ld, \"%.5s\"", (long)at, buf);
  lseek(in, 6, SEEK_SET);
  if (sendfile(pair[0], in, NULL, 100) != 4 || lseek(in, 0, SEEK_CUR) != 10 || read(pair[1], buf, sizeof buf) != 4 || memcmp(buf, "6789", 4)) FAIL("sendfile from the position: \"%.4s\"", buf);
  close(pair[0]);
  close(pair[1]);
  if (ftruncate64(in, 4) || pread64(in, buf, sizeof buf, 1) != 3) FAIL("ftruncate64 or pread64");
  close(in);
  int event = eventfd(0, 0);
  eventfd_t count = 0;
  if (eventfd_write(event, 3) || eventfd_read(event, &count) || count != 3) FAIL("eventfd_read gave %llu", (unsigned long long)count);
  close(event);
  void *p = memalign(4096, 100);
  if (!p || (uintptr_t)p % 4096) FAIL("memalign(4096) is %p", p);
  free(p);
  if (memrchr("a/b/c", '/', 5) == NULL || *(const char *)memrchr("a/b/c", '/', 5) != '/' || memrchr("abc", '/', 3)) FAIL("memrchr");

  struct sockaddr_in6 six = {.sin6_family = AF_INET6, .sin6_port = htons(80), .sin6_addr = in6addr_loopback};
  struct sockaddr_in four = {.sin_family = AF_INET, .sin_port = htons(443), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  char host[NI_MAXHOST] = "", service[NI_MAXSERV] = "";
  int r = getnameinfo((struct sockaddr *)&six, sizeof six, host, sizeof host, service, sizeof service, NI_NUMERICHOST | NI_NUMERICSERV);
  if (r || strcmp(host, "::1") || strcmp(service, "80")) FAIL("getnameinfo(IPv6) is %d, %s, %s", r, host, service);
  r = getnameinfo((struct sockaddr *)&four, sizeof four, host, sizeof host, service, sizeof service, NI_NUMERICHOST | NI_NUMERICSERV);
  if (r || strcmp(host, "127.0.0.1") || strcmp(service, "443")) FAIL("getnameinfo(IPv4) is %d, %s, %s", r, host, service);
  struct ifaddrs *list = NULL;
  if (getifaddrs(&list)) FAIL("getifaddrs: errno %d", errno);
  int loopback = 0;
  for (struct ifaddrs *i = list; i; i = i->ifa_next) {
    if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !i->ifa_netmask) continue;
    const struct sockaddr_in *mask = (const struct sockaddr_in *)i->ifa_netmask;
    if (((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr == htonl(INADDR_LOOPBACK) && (i->ifa_flags & IFF_LOOPBACK) && (i->ifa_flags & IFF_UP) && mask->sin_family == AF_INET && mask->sin_addr.s_addr == htonl(0xff000000)) loopback = 1;
  }
  freeifaddrs(list);
  if (!loopback) FAIL("getifaddrs has no 127.0.0.1/8");

  int listener = socket(AF_INET, SOCK_STREAM, 0), client = socket(AF_INET, SOCK_STREAM, 0);
  four.sin_port = 0;
  socklen_t len = sizeof four;
  if (bind(listener, (struct sockaddr *)&four, sizeof four) || listen(listener, 1) || getsockname(listener, (struct sockaddr *)&four, &len)) FAIL("listen: errno %d", errno);
  if (connect(client, (struct sockaddr *)&four, sizeof four)) FAIL("connect: errno %d", errno);
  struct sockaddr_in peer = {0};
  len = sizeof peer;
  int server = accept4(listener, (struct sockaddr *)&peer, &len, SOCK_NONBLOCK | SOCK_CLOEXEC);
  if (server < 0 || peer.sin_family != AF_INET) FAIL("accept4: errno %d, family %d", errno, peer.sin_family);
  if (!(fcntl(server, F_GETFL) & O_NONBLOCK) || !(fcntl(server, F_GETFD) & FD_CLOEXEC)) FAIL("accept4: no SOCK_NONBLOCK or SOCK_CLOEXEC");
  close(server);
  close(client);
  close(listener);
  return "ok";
}
