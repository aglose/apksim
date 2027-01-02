// libinotifyfixture.so: Linux's inotify, as dart:io's Directory.watch and other file watchers use it. The test app's
// InotifyTest calls each check through InotifyFixture with an empty folder; "ok", or what went wrong. A device passes
// them all. With -DMAIN it is a program of its own, for a Linux machine or `adb shell` (build.sh says how). Built by
// build.sh into the test app's jniLibs.
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static __thread char err[2048];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define TRY(call) do { const char *bad = (call); if (bad) return bad; } while (0)
#define ALL (IN_CREATE | IN_MODIFY | IN_CLOSE_WRITE | IN_ATTRIB | IN_MOVE | IN_DELETE | IN_DELETE_SELF | IN_MOVE_SELF)

static const struct { uint32_t bit; const char *name; } names[] = {
    {IN_CREATE, "CREATE"}, {IN_MODIFY, "MODIFY"}, {IN_CLOSE_WRITE, "CLOSE_WRITE"}, {IN_ATTRIB, "ATTRIB"},
    {IN_MOVED_FROM, "MOVED_FROM"}, {IN_MOVED_TO, "MOVED_TO"}, {IN_DELETE, "DELETE"}, {IN_DELETE_SELF, "DELETE_SELF"},
    {IN_MOVE_SELF, "MOVE_SELF"}, {IN_IGNORED, "IGNORED"}, {IN_Q_OVERFLOW, "OVERFLOW"},
};

// Reads events until they are [want], for three seconds, then for [quiet] ms more, when nothing else may come. Each is
// "WD:NAME file", with "/" after a folder's; a repeat of the one before is left out, as a write may be several.
static const char *expect(int fd, const char *want, int quiet) {
  static __thread char got[8192];
  got[0] = 0;
  char last[400] = "";
  uint32_t from = 0;
  struct timespec start, now;
  clock_gettime(CLOCK_MONOTONIC, &start);
  int matched = !want[0];
  for (;;) {
    clock_gettime(CLOCK_MONOTONIC, &now);
    int left = (matched ? quiet : 3000) - (int)((now.tv_sec - start.tv_sec) * 1000 + (now.tv_nsec - start.tv_nsec) / 1000000);
    struct pollfd p = {fd, POLLIN, 0};
    if (left <= 0 || poll(&p, 1, left) <= 0) break;
    _Alignas(struct inotify_event) char buf[4096];
    ssize_t n = read(fd, buf, sizeof buf);
    if (n <= 0) FAIL("read answered %zd, errno %d", n, errno);
    for (char *at = buf; at < buf + n;) {
      struct inotify_event *e = (struct inotify_event *)at;
      at += sizeof *e + e->len;
      if (at > buf + n) FAIL("an event ends after the bytes read");
      const char *what = "?";
      for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) if (e->mask & names[i].bit) what = names[i].name;
      char one[400];
      snprintf(one, sizeof one, "%d:%s%s%s%s", e->wd, what, e->len ? " " : "", e->len ? e->name : "", e->mask & IN_ISDIR ? "/" : "");
      if (e->mask & IN_MOVED_FROM) from = e->cookie;
      if ((e->mask & IN_MOVED_TO) && (e->cookie == 0 || (from && e->cookie != from))) FAIL("%s has cookie %u, the MOVED_FROM before it %u", one, e->cookie, from);
      if (!(e->mask & IN_MOVE) && e->cookie) FAIL("%s has cookie %u", one, e->cookie);
      if (!strcmp(one, last)) continue;
      strcpy(last, one);
      if (strlen(got) + strlen(one) + 3 < sizeof got) strcat(strcat(got, got[0] ? ", " : ""), one);
    }
    int now_matched = !strcmp(got, want);
    if (now_matched && !matched) clock_gettime(CLOCK_MONOTONIC, &start);
    matched = now_matched;
  }
  if (strcmp(got, want)) FAIL("events '%s', not '%s'", got, want);
  return NULL;
}

static __thread char p1[1024], p2[1024];
static char *in(char *buf, const char *dir, const char *name) {
  snprintf(buf, sizeof p1, "%s/%s", dir, name);
  return buf;
}
#define A(name) in(p1, dir, name)
#define B(name) in(p2, dir, name)
static int put(const char *path, int flags, const char *text) {
  int fd = open(path, O_WRONLY | O_CLOEXEC | flags, 0600);
  if (fd < 0) return -1;
  ssize_t n = write(fd, text, strlen(text));
  return close(fd) || n != (ssize_t)strlen(text) ? -1 : 0;
}
#define DO(call) do { if ((call) < 0) FAIL("%s: errno %d", #call, errno); } while (0)

// What a file in a watched folder goes through.
static const char *files(int fd, const char *dir) {
  DO(mkdir(A("w"), 0700));
  DO(mkdir(A("other"), 0700));
  DO(mkdir(A("unwatched"), 0700));
  DO(put(A("w/old"), O_CREAT, "there before"));
  DO(put(A("unwatched/in"), O_CREAT, "in"));
  int w = inotify_add_watch(fd, A("w"), ALL), o = inotify_add_watch(fd, A("other"), ALL);
  if (w != 1 || o != 2) FAIL("the first watches are %d and %d (errno %d)", w, o, errno);
  DO(put(A("w/a"), O_CREAT, "one"));
  TRY(expect(fd, "1:CREATE a, 1:MODIFY a, 1:CLOSE_WRITE a", 0));
  DO(put(A("w/a"), O_APPEND, "two"));
  TRY(expect(fd, "1:MODIFY a, 1:CLOSE_WRITE a", 0));
  DO(put(A("w/old"), O_APPEND, "more"));
  TRY(expect(fd, "1:MODIFY old, 1:CLOSE_WRITE old", 0));
  int held = open(A("w/a"), O_WRONLY | O_APPEND | O_CLOEXEC);
  DO(held);
  DO(write(held, "three", 5));
  TRY(expect(fd, "1:MODIFY a", 300));  // open for writing still
  DO(close(held));
  TRY(expect(fd, "1:CLOSE_WRITE a", 0));
  int mapped = open(A("w/a"), O_RDONLY | O_CLOEXEC);  // read, which changes no attribute
  DO(mapped);
  volatile char *text = mmap(NULL, 1, PROT_READ, MAP_SHARED, mapped, 0);
  if (text == MAP_FAILED || *text != 'o') FAIL("w/a does not map: errno %d", errno);
  munmap((void *)text, 1);
  DO(close(mapped));
  TRY(expect(fd, "", 200));
  DO(chmod(A("w/a"), 0640));
  TRY(expect(fd, "1:ATTRIB a", 0));
  DO(rename(A("w/a"), B("w/b")));
  TRY(expect(fd, "1:MOVED_FROM a, 1:MOVED_TO b", 0));
  DO(rename(A("w/b"), B("w/old")));  // over a file: that one goes without an event
  TRY(expect(fd, "1:MOVED_FROM b, 1:MOVED_TO old", 100));
  DO(rename(A("w/old"), B("other/c")));
  TRY(expect(fd, "1:MOVED_FROM old, 2:MOVED_TO c", 100));
  DO(rename(A("other/c"), B("unwatched/c")));
  TRY(expect(fd, "2:MOVED_FROM c", 100));
  DO(rename(A("unwatched/in"), B("w/in")));
  TRY(expect(fd, "1:MOVED_TO in", 100));
  DO(unlink(A("w/in")));
  TRY(expect(fd, "1:DELETE in", 0));
  DO(mkdir(A("w/d"), 0700));
  TRY(expect(fd, "1:CREATE d/", 0));
  DO(put(A("w/d/deep"), O_CREAT, "not in the watched folder itself"));
  DO(unlink(A("w/d/deep")));
  DO(rmdir(A("w/d")));
  TRY(expect(fd, "1:DELETE d/", 100));
  return NULL;
}

// Watches: one for each file, ended by the call, by the folder's end, and after one event.
static const char *watches(int fd, const char *dir) {
  DO(mkdir(A("w"), 0700));
  DO(put(A("w/old"), O_CREAT, "x"));
  int w = inotify_add_watch(fd, A("w"), IN_CREATE);
  if (w != 1) FAIL("the first watch is %d", w);
  if (inotify_add_watch(fd, A("w/../w"), IN_DELETE) != w) FAIL("the same folder has a second watch");
  DO(put(A("w/new"), O_CREAT, "x"));  // CREATE is no longer asked for
  DO(unlink(A("w/old")));
  TRY(expect(fd, "1:DELETE old", 100));
  if (inotify_add_watch(fd, A("w"), IN_CREATE | IN_MASK_ADD) != w) FAIL("IN_MASK_ADD made another watch");
  DO(put(A("w/a"), O_CREAT, "x"));
  TRY(expect(fd, "1:CREATE a", 100));
  int f = inotify_add_watch(fd, A("w/a"), ALL);
  if (f != 2) FAIL("a file's watch is %d", f);
  DO(put(A("w/a"), O_APPEND, "y"));
  TRY(expect(fd, "2:MODIFY, 2:CLOSE_WRITE", 0));
  DO(inotify_rm_watch(fd, f));
  TRY(expect(fd, "2:IGNORED", 0));
  if (inotify_rm_watch(fd, f) != -1 || errno != EINVAL) FAIL("removed twice: errno %d", errno);
  DO(unlink(A("w/a")));
  TRY(expect(fd, "1:DELETE a", 0));
  if (inotify_add_watch(fd, A("w"), IN_CREATE | IN_ONESHOT) != w) FAIL("IN_ONESHOT made another watch");
  DO(put(A("w/b"), O_CREAT, "x"));
  TRY(expect(fd, "1:CREATE b, 1:IGNORED", 0));
  DO(put(A("w/c"), O_CREAT, "x"));
  w = inotify_add_watch(fd, A("w"), ALL);
  if (w != 3) FAIL("a new watch after the end of the old is %d", w);
  DO(unlink(A("w/b")));
  TRY(expect(fd, "3:DELETE b", 0));
  DO(unlink(A("w/c")));
  TRY(expect(fd, "3:DELETE c", 0));
  DO(unlink(A("w/new")));
  TRY(expect(fd, "3:DELETE new", 100));
  DO(rmdir(A("w")));
  TRY(expect(fd, "3:DELETE_SELF, 3:IGNORED", 100));
  DO(put(A("once"), O_CREAT, "x"));
  if (inotify_add_watch(fd, A("once"), IN_CLOSE_WRITE | IN_ONESHOT) != 4) FAIL("a watch for one close: errno %d", errno);
  DO(put(A("once"), O_APPEND, "y"));
  TRY(expect(fd, "4:CLOSE_WRITE, 4:IGNORED", 0));
  return NULL;
}

// The descriptor: poll, epoll and FIONREAD see its events, and a read takes whole ones.
static const char *descriptor(int fd, const char *dir) {
  char buf[4096];
  if (!(fcntl(fd, F_GETFL) & O_NONBLOCK) || !(fcntl(fd, F_GETFD) & FD_CLOEXEC)) FAIL("IN_NONBLOCK or IN_CLOEXEC did nothing");
  if (read(fd, buf, sizeof buf) != -1 || errno != EAGAIN) FAIL("a read with no event: errno %d", errno);
  if (inotify_add_watch(fd, dir, IN_CREATE | IN_ONLYDIR) != 1) FAIL("add_watch: errno %d", errno);
  int ep = epoll_create1(EPOLL_CLOEXEC);
  struct epoll_event ev = {.events = EPOLLIN, .data.fd = fd}, out;
  DO(epoll_ctl(ep, EPOLL_CTL_ADD, fd, &ev));
  if (epoll_wait(ep, &out, 1, 0) != 0) FAIL("epoll reports an instance with no event");
  DO(put(A("one"), O_CREAT, "x"));
  if (epoll_wait(ep, &out, 1, 3000) != 1 || out.data.fd != fd || !(out.events & EPOLLIN)) FAIL("epoll does not report an event");
  DO(put(A("a longer name, more than sixteen"), O_CREAT, "x"));
  int bytes = 0;
  for (int i = 0; i < 300 && bytes < 16 * 5; i++) {
    DO(ioctl(fd, FIONREAD, &bytes));
    usleep(10000);
  }
  // One event is 16 bytes and its name, with zeros up to a multiple of 16: 16 + 16 and 16 + 48.
  if (bytes != 16 + 16 + 16 + 48) FAIL("FIONREAD is %d", bytes);
  if (read(fd, buf, 20) != -1 || errno != EINVAL) FAIL("a read too short for the first event: errno %d", errno);
  ssize_t n = read(fd, buf, 60);  // the first and a part of the second: the first
  if (n != 32) FAIL("a read of 60 bytes answered %zd", n);
  n = read(fd, buf, sizeof buf);
  if (n != 64 || strcmp(buf + 16, "a longer name, more than sixteen")) FAIL("the second event is %zd bytes", n);
  close(ep);
  if (inotify_add_watch(fd, A("none"), ALL) != -1 || errno != ENOENT) FAIL("a missing file: errno %d", errno);
  if (inotify_add_watch(fd, A("one"), ALL | IN_ONLYDIR) != -1 || errno != ENOTDIR) FAIL("IN_ONLYDIR on a file: errno %d", errno);
  if (inotify_add_watch(fd, dir, 0) != -1 || errno != EINVAL) FAIL("no events asked for: errno %d", errno);
  if (inotify_add_watch(-1, dir, ALL) != -1 || errno != EBADF) FAIL("instance -1: errno %d", errno);
  int null = open("/dev/null", O_RDONLY | O_CLOEXEC);
  if (inotify_add_watch(null, dir, ALL) != -1 || errno != EINVAL) FAIL("an instance that is none: errno %d", errno);
  close(null);
  if (inotify_init1(1) != -1 || errno != EINVAL) FAIL("unknown flags: errno %d", errno);
  return NULL;
}

// Three hundred files at once, and an instance closed while its folder changes.
static const char *many(int fd, const char *dir) {
  if (inotify_add_watch(fd, dir, IN_CREATE | IN_CLOSE_WRITE) != 1) FAIL("add_watch: errno %d", errno);
  char name[32];
  for (int i = 0; i < 300; i++) {
    snprintf(name, sizeof name, "f%d", i);
    DO(put(A(name), O_CREAT, "x"));
  }
  static __thread unsigned char seen[300], closed[300];
  memset(seen, 0, sizeof seen);
  memset(closed, 0, sizeof closed);
  int made = 0, written = 0;
  while (made < 300 || written < 300) {
    struct pollfd p = {fd, POLLIN, 0};
    if (poll(&p, 1, 3000) <= 0) FAIL("%d of 300 files made and %d closed", made, written);
    _Alignas(struct inotify_event) char buf[4096];
    ssize_t n = read(fd, buf, sizeof buf);
    if (n <= 0) FAIL("read answered %zd, errno %d", n, errno);
    for (char *at = buf; at < buf + n; at += sizeof(struct inotify_event) + ((struct inotify_event *)at)->len) {
      struct inotify_event *e = (struct inotify_event *)at;
      int i = e->len ? atoi(e->name + 1) : -1;
      if (i < 0 || i >= 300) FAIL("an event 0x%x for '%s'", e->mask, e->len ? e->name : "");
      if (e->mask & IN_CREATE) made += !seen[i], seen[i] = 1;
      if (e->mask & IN_CLOSE_WRITE) written += !closed[i], closed[i] = 1;
    }
  }
  for (int i = 0; i < 50; i++) {
    int other = inotify_init();
    if (other < 0 || inotify_add_watch(other, dir, ALL) != 1) FAIL("instance %d: errno %d", i, errno);
    snprintf(name, sizeof name, "f%d", i);
    DO(unlink(A(name)));
    DO(close(other));
  }
  return NULL;
}

// A file cut shorter or made longer without a write. Asked for without IN_CLOSE_WRITE where only a path is cut: apksim says it then too.
static const char *truncated(int fd, const char *dir) {
  DO(put(A("f"), O_CREAT, "some text"));
  if (inotify_add_watch(fd, dir, IN_MODIFY | IN_ATTRIB) != 1) FAIL("add_watch: errno %d", errno);
  DO(truncate(A("f"), 4));
  TRY(expect(fd, "1:MODIFY f", 200));
  DO(truncate(A("f"), 100));
  TRY(expect(fd, "1:MODIFY f", 200));
  DO(chmod(A("f"), 0640));
  TRY(expect(fd, "1:ATTRIB f", 100));
  if (inotify_add_watch(fd, dir, ALL) != 1) FAIL("add_watch: errno %d", errno);
  DO(put(A("f"), O_TRUNC, ""));
  TRY(expect(fd, "1:MODIFY f, 1:CLOSE_WRITE f", 200));
  return NULL;
}

// Renames one right after the other, and beside another change: each is told as it was, whichever is looked at first.
static const char *moves(int fd, const char *dir) {
  DO(mkdir(A("w"), 0700));
  DO(mkdir(A("o"), 0700));
  DO(put(A("w/app"), O_CREAT, "x"));
  if (inotify_add_watch(fd, A("w"), IN_MOVE | IN_CREATE) != 1 || inotify_add_watch(fd, A("o"), IN_MOVE) != 2) FAIL("add_watch: errno %d", errno);
  for (int i = 0; i < 20; i++) {  // a log's rotation
    DO(rename(A("w/app"), B("w/app.1")));
    TRY(expect(fd, "1:MOVED_FROM app, 1:MOVED_TO app.1", 0));
    DO(put(A("w/app"), O_CREAT, "x"));
    TRY(expect(fd, "1:CREATE app", 0));
    DO(rename(A("w/app.1"), B("w/app.2")));
    DO(rename(A("w/app"), B("w/app.1")));
    TRY(expect(fd, "1:MOVED_FROM app.1, 1:MOVED_TO app.2, 1:MOVED_FROM app, 1:MOVED_TO app.1", 0));
    DO(rename(A("w/app.1"), B("w/app")));
    TRY(expect(fd, "1:MOVED_FROM app.1, 1:MOVED_TO app", 0));
  }
  for (int i = 0; i < 20; i++) {  // to a folder that has just changed
    char name[32];
    snprintf(name, sizeof name, "o/new%d", i);
    DO(put(A(name), O_CREAT, "x"));
    DO(rename(A("w/app"), B("o/app")));
    TRY(expect(fd, "1:MOVED_FROM app, 2:MOVED_TO app", 0));
    DO(rename(A("o/app"), B("w/app")));
    TRY(expect(fd, "2:MOVED_FROM app, 1:MOVED_TO app", 0));
  }
  for (int i = 0; i < 20; i++) {  // another file takes the old name at once, and the new name was a file's that made room
    DO(rename(A("w/app"), B("o/app")));
    DO(put(A("w/app"), O_CREAT, "x"));
    TRY(expect(fd, "1:MOVED_FROM app, 2:MOVED_TO app, 1:CREATE app", 0));
    DO(rename(A("o/app"), B("o/app.1")));
    DO(rename(A("w/app"), B("o/app")));
    TRY(expect(fd, "2:MOVED_FROM app, 2:MOVED_TO app.1, 1:MOVED_FROM app, 2:MOVED_TO app", 0));
    DO(rename(A("o/app"), B("w/app")));
    TRY(expect(fd, "2:MOVED_FROM app, 1:MOVED_TO app", 0));
  }
  if (inotify_add_watch(fd, A("w"), IN_MOVE | IN_CLOSE_WRITE) != 1 || inotify_add_watch(fd, A("o"), IN_MOVE | IN_CLOSE_WRITE) != 2) FAIL("add_watch: errno %d", errno);
  int held = open(A("o/app.1"), O_WRONLY | O_APPEND | O_CLOEXEC);  // moved while it is open for writing
  DO(held);
  DO(write(held, "y", 1));
  DO(rename(A("o/app.1"), B("w/held")));
  TRY(expect(fd, "2:MOVED_FROM app.1, 1:MOVED_TO held", 100));
  DO(close(held));
  TRY(expect(fd, "1:CLOSE_WRITE held", 0));
  return NULL;
}

// More than the queue holds (on Linux 16,384 unless it is set otherwise) while nobody reads: an event says some are lost, and later ones come again.
static const char *overflow(int fd, const char *dir) {
  if (inotify_add_watch(fd, dir, IN_CREATE) != 1) FAIL("add_watch: errno %d", errno);
  int limit = 16384;
  FILE *set = fopen("/proc/sys/fs/inotify/max_queued_events", "r");  // a device may not let an app read it
  if (set) {
    if (fscanf(set, "%d", &limit) != 1) limit = 16384;
    fclose(set);
  }
  if (limit > 50000) return NULL;  // too many files to make here
  char name[32];
  for (int i = 0; i < limit + 600; i++) {
    snprintf(name, sizeof name, "f%d", i);
    DO(symlink("x", A(name)));
  }
  int quiet = 0, before = -1, bytes = 0;
  while (quiet < 5) {  // until the queue is full
    usleep(100000);
    DO(ioctl(fd, FIONREAD, &bytes));
    quiet = bytes == before ? quiet + 1 : 0;
    before = bytes;
  }
  // A Mac may still be looking at the folder (a busy one takes seconds), and what it finds has room again once this reads:
  // events may follow the one that says some are lost, until the last of the links was seen.
  int events = 0, lost = 0;
  _Alignas(struct inotify_event) char buf[4096];
  for (struct pollfd p = {fd, POLLIN, 0}; poll(&p, 1, 1000) > 0;) {
    ssize_t n = read(fd, buf, sizeof buf);
    if (n <= 0) FAIL("read answered %zd, errno %d", n, errno);
    for (char *at = buf; at < buf + n; at += sizeof(struct inotify_event) + ((struct inotify_event *)at)->len, events++)
      if (((struct inotify_event *)at)->mask & IN_Q_OVERFLOW) lost++;
  }
  if (!lost) FAIL("none of %d events is IN_Q_OVERFLOW", events);
  if (events - lost >= limit + 600) FAIL("%d events, though some are lost", events);
  DO(symlink("x", A("later")));
  return expect(fd, "1:CREATE later", 0);
}

static const struct { const char *name; const char *(*run)(int, const char *); } checks[] = {
    {"files", files}, {"watches", watches}, {"descriptor", descriptor}, {"many", many}, {"truncated", truncated}, {"moves", moves}, {"overflow", overflow}};

static const char *check(const char *name, const char *dir) {
  for (size_t i = 0; i < sizeof checks / sizeof checks[0]; i++) {
    if (strcmp(checks[i].name, name)) continue;
    int fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (fd < 0) FAIL("inotify_init1: errno %d", errno);
    const char *bad = checks[i].run(fd, dir);
    close(fd);
    return bad ? bad : "ok";
  }
  FAIL("no check '%s'", name);
}

#ifdef MAIN
int main(int argc, char **argv) {  // [CHECK]: that one alone
  int bad = 0;
  for (size_t i = 0; i < sizeof checks / sizeof checks[0]; i++) {
    if (argc > 1 && strcmp(argv[1], checks[i].name)) continue;
    char dir[] = "inotify-XXXXXX";
    const char *r = mkdtemp(dir) ? check(checks[i].name, dir) : "no folder";
    printf("%s: %s\n", checks[i].name, r);
    bad |= strcmp(r, "ok") != 0;
  }
  return bad;
}
#else
#include <jni.h>
JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_InotifyFixture_check(JNIEnv *env, jobject self, jstring name, jstring dir) {
  (void)self;
  const char *n = (*env)->GetStringUTFChars(env, name, NULL), *d = (*env)->GetStringUTFChars(env, dir, NULL);
  jstring r = (*env)->NewStringUTF(env, check(n, d));
  (*env)->ReleaseStringUTFChars(env, name, n);
  (*env)->ReleaseStringUTFChars(env, dir, d);
  return r;
}
#endif
