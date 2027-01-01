// Sockets with Darwin's structures and numbers, the GCD sources that watch descriptors and files, dispatch_data, and the
// libraries that are forwarded: zlib and SQLite.
#include "Check.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <glob.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/event.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <termios.h>

static int listener(struct sockaddr_in *at) {
  int fd = socket(AF_INET, SOCK_STREAM, 0), one = 1;
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  *at = (struct sockaddr_in){.sin_len = sizeof *at, .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t len = sizeof *at;
  if (bind(fd, (struct sockaddr *)at, sizeof *at) || listen(fd, 16) || getsockname(fd, (struct sockaddr *)at, &len)) return -1;
  return fd;
}
static void sockets(void) {
  struct sockaddr_in at, from;
  socklen_t len = sizeof from;
  int l = listener(&at);
  CHECK(l >= 0 && at.sin_len == 16 && at.sin_family == AF_INET && at.sin_port);
  int c = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP), v = 0;
  CHECK(connect(c, (struct sockaddr *)&at, sizeof at) == 0);
  int s = accept(l, (struct sockaddr *)&from, &len);
  CHECK(s >= 0 && len == 16 && from.sin_family == AF_INET && from.sin_addr.s_addr == htonl(INADDR_LOOPBACK));
  // Options by Darwin's numbers.
  int one = 1;
  CHECK(!setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one) && !setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one) && !setsockopt(c, IPPROTO_TCP, TCP_KEEPALIVE, &(int){60}, sizeof(int)));
  len = sizeof v;
  CHECK(!getsockopt(c, IPPROTO_TCP, TCP_KEEPALIVE, &v, &len) && v == 60);
  CHECK(!getsockopt(c, SOL_SOCKET, SO_TYPE, &v, &len) && v == SOCK_STREAM);
  CHECK(!setsockopt(c, SOL_SOCKET, SO_SNDBUF, &(int){16384}, sizeof(int)) && !getsockopt(c, SOL_SOCKET, SO_SNDBUF, &v, &len) && v == 16384);
  struct timeval tv;
  memset(&tv, 0xff, sizeof tv);  // what is in the padding must not matter
  tv.tv_sec = 0; tv.tv_usec = 20000;
  CHECK(!setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv));  // qemu does not give it back
  char buf[64];
  CHECK(recv(c, buf, sizeof buf, 0) == -1 && errno == EAGAIN && EAGAIN == 35);
  errno = 0;
  CHECK(setsockopt(c, SOL_SOCKET, 0x7777, &one, sizeof one) == -1 && errno == ENOPROTOOPT);
  CHECK(recv(c, buf, sizeof buf, MSG_DONTWAIT) == -1 && errno == EAGAIN);
  // Messages.
  CHECK(send(s, "hello", 5, 0) == 5 && recv(c, buf, sizeof buf, MSG_PEEK) == 5 && recv(c, buf, sizeof buf, 0) == 5 && !memcmp(buf, "hello", 5));
  struct iovec io[2] = {{"ab", 2}, {"cd", 2}};
  struct msghdr m = {.msg_iov = io, .msg_iovlen = 2}, r = {.msg_iov = &(struct iovec){buf, sizeof buf}, .msg_iovlen = 1};
  CHECK(sendmsg(c, &m, 0) == 4 && recvmsg(s, &r, 0) == 4 && !memcmp(buf, "abcd", 4));
  // A file, with what stands before and after it.
  char path[256];
  snprintf(path, sizeof path, "%s/sendfile-check", getenv("HOME") ?: "/tmp");
  int file = open(path, O_RDWR | O_CREAT | O_TRUNC, 0600);
  off_t sent = 0;
  CHECK(write(file, "0123456789", 10) == 10 && sendfile(file, c, 4, &sent, NULL, 0) == 0 && sent == 6 && recv(s, buf, sizeof buf, 0) == 6 && !memcmp(buf, "456789", 6));
  struct sf_hdtr around = {&(struct iovec){"<<", 2}, 1, &(struct iovec){">", 1}, 1};
  sent = 5;
  CHECK(sendfile(file, c, 1, &sent, &around, 0) == 0 && sent == 6 && recv(s, buf, sizeof buf, MSG_WAITALL | MSG_DONTWAIT) == 6 && !memcmp(buf, "<<123>", 6));
  sent = 0;
  CHECK(sendfile(file, c, -1, &sent, NULL, 0) == -1 && errno == EINVAL && sendfile(file, file, 0, &sent, NULL, 0) == -1 && errno == ENOTSOCK);
  close(file); unlink(path);
  // Waiting.
  fd_set set;
  FD_ZERO(&set); FD_SET(s, &set);
  tv.tv_sec = 0; tv.tv_usec = 5000;
  CHECK(select(s + 1, &set, NULL, NULL, &tv) == 0 && !FD_ISSET(s, &set));
  send(c, "x", 1, 0);
  FD_SET(s, &set);
  tv.tv_sec = 1;
  CHECK(select(s + 1, &set, NULL, NULL, &tv) == 1 && FD_ISSET(s, &set));
  struct pollfd p = {s, POLLIN, 0};
  CHECK(poll(&p, 1, 100) == 1 && p.revents == POLLIN && ioctl(s, FIONREAD, &v) == 0 && v == 1);
  close(c);
  CHECK(read(s, buf, sizeof buf) == 1 && read(s, buf, sizeof buf) == 0);
  // A refused connection, and its code from a connect that did not wait.
  close(s); close(l);
  c = socket(AF_INET, SOCK_STREAM, 0);
  CHECK(connect(c, (struct sockaddr *)&at, sizeof at) == -1 && errno == ECONNREFUSED && ECONNREFUSED == 61);
  close(c);
  c = socket(AF_INET, SOCK_STREAM, 0);
  fcntl(c, F_SETFL, O_NONBLOCK);
  if (connect(c, (struct sockaddr *)&at, sizeof at) == -1 && errno == EINPROGRESS) {
    p = (struct pollfd){c, POLLOUT, 0};
    poll(&p, 1, 1000);
    len = sizeof v;
    CHECK(!getsockopt(c, SOL_SOCKET, SO_ERROR, &v, &len) && v == ECONNREFUSED);
  } else CHECK(errno == ECONNREFUSED);
  close(c);
  // IPv6, whose family has another number, UDP and Unix sockets.
  struct sockaddr_in6 six = {.sin6_len = sizeof six, .sin6_family = AF_INET6, .sin6_addr = in6addr_loopback}, peer;
  int u = socket(AF_INET6, SOCK_DGRAM, 0);
  if (u >= 0 && !bind(u, (struct sockaddr *)&six, sizeof six)) {  // a container may have none
    len = sizeof six;
    CHECK(!getsockname(u, (struct sockaddr *)&six, &len) && len == 28 && six.sin6_family == AF_INET6 && six.sin6_len == 28);
    CHECK(sendto(u, "dg", 2, 0, (struct sockaddr *)&six, sizeof six) == 2);
    len = sizeof peer;
    CHECK(recvfrom(u, buf, sizeof buf, 0, (struct sockaddr *)&peer, &len) == 2 && peer.sin6_port == six.sin6_port && peer.sin6_family == AF_INET6);
  }
  close(u);
  struct sockaddr_un un = {.sun_family = AF_UNIX};
  snprintf(un.sun_path, sizeof un.sun_path, "/tmp/apx-check.%d", getpid());
  un.sun_len = (unsigned char)SUN_LEN(&un);
  l = socket(AF_UNIX, SOCK_STREAM, 0); c = socket(AF_UNIX, SOCK_STREAM, 0);
  CHECK(!bind(l, (struct sockaddr *)&un, (socklen_t)SUN_LEN(&un)) && !listen(l, 1) && !access(un.sun_path, F_OK) && !connect(c, (struct sockaddr *)&un, sizeof un));
  unlink(un.sun_path); close(l); close(c);
}
static void names(void) {
  struct addrinfo hints = {.ai_family = AF_INET, .ai_socktype = SOCK_STREAM, .ai_flags = AI_NUMERICHOST}, *found = NULL;
  CHECK(getaddrinfo("127.0.0.1", "80", &hints, &found) == 0 && found && found->ai_family == AF_INET && found->ai_addrlen == 16 && !found->ai_next);
  struct sockaddr_in *in = (struct sockaddr_in *)found->ai_addr;
  CHECK(in->sin_len == 16 && in->sin_family == AF_INET && in->sin_port == htons(80) && in->sin_addr.s_addr == inet_addr("127.0.0.1"));
  char host[NI_MAXHOST], serv[NI_MAXSERV];
  CHECK(!getnameinfo(found->ai_addr, found->ai_addrlen, host, sizeof host, serv, sizeof serv, NI_NUMERICHOST | NI_NUMERICSERV) && !strcmp(host, "127.0.0.1") && !strcmp(serv, "80"));
  freeaddrinfo(found);
  hints.ai_family = AF_INET6;
  CHECK(getaddrinfo("::1", NULL, &hints, &found) == 0 && found->ai_family == AF_INET6 && found->ai_addr->sa_family == AF_INET6 && found->ai_addrlen == 28);
  freeaddrinfo(found);
  int e = getaddrinfo("not an address", NULL, &hints, &found);
  CHECK(e == EAI_NONAME && !strcmp(gai_strerror(e), "nodename nor servname provided, or not known"));
  struct hostent *h = gethostbyname("127.0.0.1");
  CHECK(h && h->h_addrtype == AF_INET && h->h_length == 4 && *(uint32_t *)h->h_addr == htonl(INADDR_LOOPBACK));
  struct in6_addr six;
  char text[INET6_ADDRSTRLEN];
  CHECK(inet_pton(AF_INET6, "fe80::1", &six) == 1 && !strcmp(inet_ntop(AF_INET6, &six, text, sizeof text), "fe80::1") && inet_pton(10, "::1", &six) == -1);
  // What an app does to find the phone's address.
  struct ifaddrs *all = NULL;
  int loop = 0, link = 0;
  CHECK(!getifaddrs(&all) && all);
  for (struct ifaddrs *i = all; i; i = i->ifa_next) {
    if (!i->ifa_addr) continue;
    if (i->ifa_addr->sa_family == AF_INET && !strcmp(i->ifa_name, "lo0")) loop += (i->ifa_flags & IFF_LOOPBACK) && ((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr == htonl(INADDR_LOOPBACK);
    if (i->ifa_addr->sa_family == AF_LINK && !strcmp(i->ifa_name, "lo0")) link += i->ifa_data && ((struct sockaddr_dl *)i->ifa_addr)->sdl_nlen == 3 && ((struct sockaddr_dl *)i->ifa_addr)->sdl_index == if_nametoindex("lo0");
  }
  freeifaddrs(all);
  CHECK(loop == 1 && link == 1 && if_nametoindex("lo0") && !strcmp(if_indextoname(if_nametoindex("lo0"), text), "lo0"));
}

// ---- Sources ----
static dispatch_queue_t q;
static void settle(void) { usleep(30000); dispatch_sync(q, ^{}); }
static void echo_server(void) {  // as GCDAsyncSocket does it: a read and a write source on one descriptor
  struct sockaddr_in at;
  int l = listener(&at);
  __block int served = 0, ends = 0, writable = 0;
  dispatch_group_t closed = dispatch_group_create();
  dispatch_source_t accepting = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)l, 0, q);
  dispatch_source_set_event_handler(accepting, ^{
    int s = accept(l, NULL, NULL);
    fcntl(s, F_SETFL, O_NONBLOCK);
    dispatch_group_enter(closed); dispatch_group_enter(closed);
    dispatch_source_t in = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)s, 0, q), out = dispatch_source_create(DISPATCH_SOURCE_TYPE_WRITE, (uintptr_t)s, 0, q);
    dispatch_source_set_event_handler(out, ^{ writable++; if (dispatch_source_get_data(out) > 0) dispatch_suspend(out); });
    dispatch_source_set_event_handler(in, ^{
      size_t n = dispatch_source_get_data(in);
      char buf[256];
      ssize_t got = read(s, buf, sizeof buf);
      if (n && got == (ssize_t)n) { served++; write(s, buf, (size_t)got); return; }
      ends += n == 0 && got == 0;
      dispatch_source_cancel(in);
      dispatch_source_cancel(out);
      dispatch_resume(out);
    });
    dispatch_source_set_cancel_handler(in, ^{ dispatch_group_leave(closed); });
    dispatch_source_set_cancel_handler(out, ^{ close(s); dispatch_group_leave(closed); });
    dispatch_resume(in); dispatch_resume(out);
  });
  dispatch_resume(accepting);
  int good = 0;
  for (int i = 0; i < 5; i++) {
    int c = socket(AF_INET, SOCK_STREAM, 0);
    char buf[16] = "";
    if (!connect(c, (struct sockaddr *)&at, sizeof at))
      for (int k = 0; k < 4; k++) good += send(c, "ping", 4, 0) == 4 && recv(c, buf, 4, MSG_WAITALL) == 4 && !strcmp(buf, "ping");
    close(c);
  }
  settle();
  CHECK(dispatch_group_wait(closed, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0);
  CHECK(good == 20 && served == 20 && ends == 5 && writable == 5);
  dispatch_source_cancel(accepting);
  close(l);
}
static void pipes(void) {
  int fd[2];
  pipe(fd);
  int from = fd[0];
  __block int events = 0; __block size_t bytes = 0;
  dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd[0], 0, q);
  __unsafe_unretained dispatch_source_t s_ = s;
  dispatch_source_set_event_handler(s, ^{ events++; bytes = dispatch_source_get_data(s_); char b[64]; if (events != 1) read(from, b, sizeof b); });
  write(fd[1], "12345", 5);
  settle();
  CHECK(events == 0);  // not resumed
  dispatch_resume(s);
  settle();
  CHECK(events == 2 && bytes == 5);  // what is not read makes another event
  dispatch_suspend(s);
  write(fd[1], "123", 3);
  settle();
  CHECK(events == 2);
  char b[8];
  read(fd[0], b, sizeof b);
  dispatch_resume(s);
  settle();
  CHECK(events == 2);  // read by someone else meanwhile
  write(fd[1], "1", 1);
  settle();
  CHECK(events == 3 && bytes == 1);
  dispatch_source_cancel(s);
  write(fd[1], "1", 1);
  settle();
  CHECK(events == 3);
  close(fd[0]); close(fd[1]);
}
static void files(void) {  // CocoaLumberjack watches its log file so, and apps their Documents folder
  char dir[] = "/tmp/apx-watch.XXXXXX", path[80], other[80];
  mkdtemp(dir);
  snprintf(path, sizeof path, "%s/log", dir);
  snprintf(other, sizeof other, "%s/log.1", dir);
  int d = open(dir, O_EVTONLY), f = open(path, O_CREAT | O_RDWR, 0644);
  __block unsigned long seen = 0, in_dir = 0;
  dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)f, DISPATCH_VNODE_DELETE | DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_RENAME, q);
  dispatch_source_t w = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)d, DISPATCH_VNODE_WRITE, q);
  __unsafe_unretained dispatch_source_t s_ = s, w_ = w;
  dispatch_source_set_event_handler(s, ^{ seen = dispatch_source_get_data(s_); });
  dispatch_source_set_event_handler(w, ^{ in_dir += dispatch_source_get_data(w_); });
  dispatch_resume(s); dispatch_resume(w);
  write(f, "line\n", 5);
  settle();
  CHECK(seen == (DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND) && in_dir == 0);
  seen = 0;
  chmod(path, 0600);  // not asked for
  settle();
  CHECK(seen == 0);
  rename(path, other);
  settle();
  CHECK(seen == DISPATCH_VNODE_RENAME && in_dir == DISPATCH_VNODE_WRITE);
  unlink(other);
  settle();
  CHECK(seen == DISPATCH_VNODE_DELETE && in_dir == 2 * DISPATCH_VNODE_WRITE);
  dispatch_source_cancel(s); dispatch_source_cancel(w);
  close(f); close(d); rmdir(dir);
  dispatch_source_t never = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0, DISPATCH_MEMORYPRESSURE_WARN, q);
  CHECK(never != nil);
  dispatch_resume(never);
  dispatch_source_cancel(never);
}

// ---- Data ----
static void data(void) {
  __block int freed = 0;
  static char one[] = "hello ", two[] = "world";
  @autoreleasepool {
    dispatch_data_t a = dispatch_data_create(one, 6, q, ^{ freed++; }), b = dispatch_data_create(two, 5, q, ^{ freed++; });
    dispatch_data_t both = dispatch_data_create_concat(a, b);
    a = b = nil;
    CHECK(dispatch_data_get_size(both) == 11);
    __block int regions = 0; __block size_t last = 0;
    CHECK(dispatch_data_apply(both, ^bool(dispatch_data_t r, size_t off, const void *p, size_t n) { regions++; last = off + n; return p == one || p == two; }) && regions == 2 && last == 11);
    CHECK(!dispatch_data_apply(both, ^bool(dispatch_data_t r, size_t off, const void *p, size_t n) { regions++; return false; }) && regions == 3);
    const void *p;
    size_t n, at;
    dispatch_data_t row = dispatch_data_create_map(both, &p, &n), part = dispatch_data_create_subrange(both, 4, 4), region = dispatch_data_copy_region(both, 8, &at);
    CHECK(n == 11 && !memcmp(p, "hello world", 11) && dispatch_data_get_size(region) == 5 && at == 6);
    dispatch_data_t part_row = dispatch_data_create_map(part, &p, &n);
    CHECK(n == 4 && !memcmp(p, "o wo", 4));
    settle();
    CHECK(freed == 0);
    dispatch_data_t copy = dispatch_data_create(one, 6, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT), mine = dispatch_data_create(strdup("heap"), 4, NULL, DISPATCH_DATA_DESTRUCTOR_FREE);
    dispatch_data_create_map(copy, &p, NULL);
    CHECK(dispatch_data_get_size(copy) == 6 && dispatch_data_get_size(mine) == 4);
    CHECK(class_getSuperclass(object_getClass(dispatch_data_empty)) == object_getClass(copy));
    CHECK(dispatch_data_get_size(dispatch_data_empty) == 0 && dispatch_data_create(one, 0, NULL, NULL) == dispatch_data_empty);
    CHECK(dispatch_data_get_size(dispatch_data_create_concat(dispatch_data_empty, copy)) == 6);
    (void)row, (void)part_row;
  }
  settle();
  CHECK(freed == 2);
}

// ---- Forwarded libraries, declared as the SDK's headers do ----
typedef struct { const void *next_in; unsigned avail_in; unsigned long total_in; void *next_out; unsigned avail_out; unsigned long total_out; const char *msg; void *state, *zalloc, *zfree, *opaque; int data_type; unsigned long adler, reserved; } z_stream;
extern int deflateInit2_(z_stream *, int, int, int, int, int, const char *, int), deflate(z_stream *, int), deflateEnd(z_stream *), inflateInit2_(z_stream *, int, const char *, int), inflate(z_stream *, int), inflateEnd(z_stream *);
extern unsigned long crc32(unsigned long, const void *, unsigned);
extern int sqlite3_open(const char *, void **), sqlite3_exec(void *, const char *, int (*)(void *, int, char **, char **), void *, char **), sqlite3_close(void *), sqlite3_config(int, ...), sqlite3_db_config(void *, int, ...);
extern char *sqlite3_mprintf(const char *, ...), *sqlite3_snprintf(int, char *, const char *, ...);
extern void sqlite3_free(void *);
extern int sqlite3_prepare_v2(void *, const char *, int, void **, const char **), sqlite3_step(void *), sqlite3_finalize(void *), sqlite3_bind_text(void *, int, const char *, int, void (*)(void *)), sqlite3_bind_double(void *, int, double);
extern const unsigned char *sqlite3_column_text(void *, int);
extern double sqlite3_column_double(void *, int);
static int row(void *sum, int n, char **values, char **names) { *(int *)sum += atoi(values[0]) * (n == 1 && !strcmp(names[0], "a")); return 0; }
static void libraries(void) {
  char text[2000], small[200], back[2000];
  for (size_t i = 0; i < sizeof text; i++) text[i] = "compress me "[i % 12];
  z_stream z = {.next_in = text, .avail_in = sizeof text, .next_out = small, .avail_out = sizeof small};
  CHECK(deflateInit2_(&z, 9, 8, 31, 8, 0, "1.2.11", sizeof z) == 0 && deflate(&z, 4) == 1 && deflateEnd(&z) == 0);  // gzip, as AFNetworking and ASIHTTPRequest ask for
  z_stream u = {.next_in = small, .avail_in = (unsigned)z.total_out, .next_out = back, .avail_out = sizeof back};
  CHECK(inflateInit2_(&u, 47, "1.2.11", sizeof u) == 0 && inflate(&u, 4) == 1 && u.total_out == sizeof text && !memcmp(text, back, sizeof text) && inflateEnd(&u) == 0);
  CHECK(crc32(0, "123456789", 9) == 0xcbf43926);
  void *db, *st;
  char path[60], *why = NULL, *sql, fixed[8];
  int sum = 0, on = -1;
  snprintf(path, sizeof path, "/tmp/apx-check.%d.sqlite", getpid());
  CHECK(sqlite3_config(3) == 0);  // SQLITE_CONFIG_SERIALIZED
  CHECK(sqlite3_open(path, &db) == 0 && sqlite3_db_config(db, 1002, 1, &on) == 0 && on == 1);  // foreign keys
  sql = sqlite3_mprintf("create table t(a, b); insert into t values(%d, %Q); insert into t values(%lld, '%q')", 40, "it's", 2ll, "x'y");
  CHECK(sqlite3_exec(db, sql, NULL, NULL, &why) == 0 && sqlite3_exec(db, "select a from t", row, &sum, &why) == 0 && sum == 42);
  sqlite3_free(sql);
  CHECK(sqlite3_exec(db, "bad", NULL, NULL, &why) == 1 && why && strstr(why, "syntax error"));
  sqlite3_free(why);
  CHECK(sqlite3_prepare_v2(db, "select b, ?2 from t where b = ?1", -1, &st, NULL) == 0 && sqlite3_bind_text(st, 1, "it's", -1, (void (*)(void *))-1) == 0 && sqlite3_bind_double(st, 2, 2.5) == 0);
  CHECK(sqlite3_step(st) == 100 && !strcmp((const char *)sqlite3_column_text(st, 0), "it's") && sqlite3_column_double(st, 1) == 2.5 && sqlite3_step(st) == 101 && sqlite3_finalize(st) == 0);
  CHECK(!strcmp(sqlite3_snprintf(sizeof fixed, fixed, "%s-%d", "abcdef", 12345), "abcdef-"));
  CHECK(sqlite3_close(db) == 0);
  unlink(path);
}
extern int semaphore_create(unsigned, unsigned *, int, int), semaphore_signal(unsigned), semaphore_wait(unsigned), semaphore_destroy(unsigned, unsigned);
extern long double sinl(long double), powl(long double, long double);
extern int getopt(int, char *const *, const char *);
extern char *optarg;
static void small_things(void) {
  CHECK(fnmatch("*.txt", "a/b.txt", FNM_PATHNAME) == FNM_NOMATCH && fnmatch("*.TXT", "b.txt", FNM_CASEFOLD) == 0 && fnmatch("a\\*", "a*", 0) == 0 && fnmatch("a\\*", "a\\b", FNM_NOESCAPE) == 0);
  glob_t g;
  CHECK(glob("/us[r]", GLOB_MARK, NULL, &g) == 0 && g.gl_pathc == 1 && !strcmp(g.gl_pathv[0], "/usr/"));
  globfree(&g);
  CHECK(glob("/no-such-*", 0, NULL, &g) == GLOB_NOMATCH);
  unsigned s = 0;
  CHECK(!semaphore_create(0, &s, 0, 0) && s);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC), q, ^{ semaphore_signal(s); });
  CHECK(!semaphore_wait(s) && !semaphore_destroy(0, s) && semaphore_wait(s) == 15);
  CHECK(sinl(1) == __builtin_sin(1.0) && powl(2, 10) == 1024);
  char *args[] = {"x", "-f", "file", NULL};
  CHECK(getopt(3, args, "f:") == 'f' && !strcmp(optarg, "file"));
}

static void events(void) {
  int kq = kqueue(), p[2];
  struct kevent e, got[4];
  struct timespec none = {0, 0}, soon = {1, 0};
  CHECK(kq >= 0 && !pipe(p));
  EV_SET(&e, p[0], EVFILT_READ, EV_ADD, 0, 0, (void *)7);
  CHECK(kevent(kq, &e, 1, NULL, 0, NULL) == 0 && kevent(kq, NULL, 0, got, 4, &none) == 0);
  CHECK(write(p[1], "abc", 3) == 3 && kevent(kq, NULL, 0, got, 4, &soon) == 1);
  CHECK(got[0].ident == (uintptr_t)p[0] && got[0].filter == EVFILT_READ && got[0].data == 3 && got[0].udata == (void *)7 && !(got[0].flags & EV_EOF));
  CHECK(kevent(kq, NULL, 0, got, 4, &soon) == 1);  // it still can be read
  close(p[1]);
  CHECK(kevent(kq, NULL, 0, got, 4, &soon) == 1 && got[0].flags & EV_EOF);
  EV_SET(&e, p[0], EVFILT_READ, EV_DELETE, 0, 0, NULL);
  CHECK(!kevent(kq, &e, 1, NULL, 0, NULL) && kevent(kq, &e, 1, NULL, 0, NULL) == -1 && errno == ENOENT);
  CHECK(kevent(kq, &e, 1, got, 4, NULL) == 1 && got[0].flags & EV_ERROR && got[0].data == ENOENT);
  close(p[0]);

  int s[2];
  CHECK(!socketpair(AF_UNIX, SOCK_STREAM, 0, s));
  struct kevent both[2];
  EV_SET(&both[0], s[0], EVFILT_READ, EV_ADD, 0, 0, NULL);
  EV_SET(&both[1], s[0], EVFILT_WRITE, EV_ADD | EV_ONESHOT, 0, 0, NULL);
  CHECK(kevent(kq, both, 2, got, 4, &soon) == 1 && got[0].filter == EVFILT_WRITE && got[0].data > 0);
  CHECK(kevent(kq, NULL, 0, got, 4, &none) == 0);
  CHECK(write(s[1], "x", 1) == 1 && kevent(kq, NULL, 0, got, 4, &soon) == 1 && got[0].filter == EVFILT_READ);
  close(s[0]);
  close(s[1]);

  EV_SET(&e, 1, EVFILT_TIMER, EV_ADD, 0, 20, NULL);
  double from = now_ms();
  CHECK(!kevent(kq, &e, 1, NULL, 0, NULL) && kevent(kq, NULL, 0, got, 4, &soon) == 1 && got[0].filter == EVFILT_TIMER && got[0].data >= 1 && now_ms() - from > 15);
  CHECK(kevent(kq, NULL, 0, got, 4, &soon) == 1);
  EV_SET(&e, 1, EVFILT_TIMER, EV_DELETE, 0, 0, NULL);
  CHECK(!kevent(kq, &e, 1, NULL, 0, NULL));
  EV_SET(&e, 9, EVFILT_USER, EV_ADD | EV_CLEAR, NOTE_FFCOPY | 5, 0, NULL);
  CHECK(!kevent(kq, &e, 1, NULL, 0, NULL) && kevent(kq, NULL, 0, got, 4, &none) == 0);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC), q, ^{
    struct kevent t;
    EV_SET(&t, 9, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
    kevent(kq, &t, 1, NULL, 0, NULL);
  });
  CHECK(kevent(kq, NULL, 0, got, 4, &soon) == 1 && got[0].filter == EVFILT_USER && got[0].ident == 9 && got[0].fflags == 5);
  CHECK(kevent(kq, NULL, 0, got, 4, &none) == 0);
  int copy = fcntl(kq, F_DUPFD_CLOEXEC, 3), third = dup(copy);  // of the same queue, as tokio wakes its own
  EV_SET(&e, 9, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
  CHECK(!kevent(copy, &e, 1, NULL, 0, NULL) && kevent(kq, NULL, 0, got, 4, &soon) == 1 && got[0].ident == 9);
  close(kq);
  CHECK(kevent(kq, NULL, 0, got, 4, &none) == -1 && errno == EBADF);
  CHECK(!kevent(copy, &e, 1, NULL, 0, NULL) && kevent(third, NULL, 0, got, 4, &soon) == 1 && got[0].ident == 9);
  close(copy);
  close(third);
  CHECK(kevent(third, NULL, 0, got, 4, &none) == -1 && errno == EBADF);

  // More is ready than fits into the list, and each is told only once.
  enum { MANY = 40 };
  int pairs[MANY][2], size, times;
  struct kevent list[64];
  for (int both = 0; both < 2; both++) {
    size = both ? 64 : 32;
    kq = kqueue();
    for (int i = 0; i < MANY; i++) {
      CHECK(!socketpair(AF_UNIX, SOCK_STREAM, 0, pairs[i]) && write(pairs[i][1], "x", 1) == 1);
      EV_SET(&e, pairs[i][0], EVFILT_READ, EV_ADD | EV_CLEAR, 0, 0, NULL);
      CHECK(!kevent(kq, &e, 1, NULL, 0, NULL));
      EV_SET(&e, pairs[i][0], EVFILT_WRITE, EV_ADD | EV_CLEAR, 0, 0, NULL);
      if (both) CHECK(!kevent(kq, &e, 1, NULL, 0, NULL));
    }
    int reads = 0, writes = 0;
    for (times = 0; times < 20; times++) {
      int n = kevent(kq, NULL, 0, list, size, &none);
      if (n <= 0) break;
      for (int i = 0; i < n; i++) if (list[i].filter == EVFILT_READ) reads++; else writes++;
    }
    CHECK(reads == MANY && writes >= (both ? MANY : 0) && times < 20);
    for (int i = 0; i < MANY; i++) close(pairs[i][0]), close(pairs[i][1]);
    close(kq);
  }

  // A file can always be read, which does not hide the others, and is forgotten when it is closed.
  kq = kqueue();
  char path[1024];
  snprintf(path, sizeof path, "%s/kevent.txt", getenv("TMPDIR") ?: "/tmp");
  int document = open(path, O_RDWR | O_CREAT | O_TRUNC, 0600);
  CHECK(document >= 0 && write(document, "text", 4) == 4 && !lseek(document, 0, SEEK_SET) && !pipe(p) && write(p[1], "abc", 3) == 3);
  EV_SET(&both[0], document, EVFILT_READ, EV_ADD, 0, 0, NULL);
  EV_SET(&both[1], p[0], EVFILT_READ, EV_ADD, 0, 0, NULL);
  CHECK(!kevent(kq, both, 2, NULL, 0, NULL) && kevent(kq, NULL, 0, got, 4, &soon) == 2 && got[0].ident != got[1].ident);
  int kept = dup(p[0]);  // the pipe stays open, but not under the number that was asked about
  close(p[0]);
  CHECK(kevent(kq, NULL, 0, got, 4, &none) == 1 && got[0].ident == (uintptr_t)document && got[0].data == 4);
  close(document);
  CHECK(kevent(kq, NULL, 0, got, 4, &none) == 0);
  int opened = open(path, O_RDONLY);
  CHECK(opened == p[0] || opened == document);
  CHECK(kevent(kq, NULL, 0, got, 4, &none) == 0);  // nobody asked about this one
  EV_SET(&e, opened, EVFILT_READ, EV_ADD, 0, 0, NULL);
  CHECK(!kevent(kq, &e, 1, NULL, 0, NULL) && kevent(kq, NULL, 0, got, 4, &none) == 1);
  CHECK(!socketpair(AF_UNIX, SOCK_STREAM, 0, s) && dup2(s[0], opened) == opened && kevent(kq, NULL, 0, got, 4, &none) == 0);
  CHECK(!kevent(kq, &e, 1, NULL, 0, NULL) && kevent(kq, NULL, 0, got, 4, &none) == 0);
  CHECK(write(s[1], "x", 1) == 1 && kevent(kq, NULL, 0, got, 4, &soon) == 1 && got[0].data == 1);
  FILE *stream = fopen(path, "r");  // closed by a library, not by close
  EV_SET(&e, fileno(stream), EVFILT_READ, EV_ADD, 0, 0, NULL);
  CHECK(!kevent(kq, &e, 1, NULL, 0, NULL) && kevent(kq, NULL, 0, got, 4, &none) == 2);
  fclose(stream);
  CHECK(kevent(kq, NULL, 0, got, 4, &none) == 1);
  close(kept), close(p[1]), close(opened), close(s[0]), close(s[1]), close(kq);
  unlink(path);

  struct termios t = {.c_lflag = ECHO | ICANON, .c_oflag = OPOST};
  int file = open("/dev/null", O_RDWR);
  CHECK(tcgetattr(file, &t) == -1 && errno == ENOTTY);
  close(file);
  cfmakeraw(&t);
  CHECK(!t.c_lflag && !t.c_oflag && (t.c_cflag & CSIZE) == CS8 && t.c_cc[VMIN] == 1);
}

int main(void) {
  q = dispatch_queue_create("net.check", DISPATCH_QUEUE_SERIAL);
  sockets();
  names();
  echo_server();
  pipes();
  files();
  data();
  libraries();
  small_things();
  events();
  done();
}
