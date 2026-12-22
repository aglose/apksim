// libfortifyfixture.so: the functions _FORTIFY_SOURCE makes of ordinary calls (__pread64_chk and the like), whose
// signatures are the C library's own business and in no header, and ppoll. An engine or a Rust library built with it
// imports whichever its calls became. Each call here is one that must work; one past its buffer aborts, on a device too,
// and is not tried. The test app's NativeLoaderTest calls the check through FortifyFixture; a device from Android 11 on
// passes it (the first with __mempcpy_chk). Built by build.sh into the test app's jniLibs.
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

ssize_t __pread64_chk(int, void *, size_t, off64_t, size_t);
ssize_t __pwrite64_chk(int, const void *, size_t, off64_t, size_t);
ssize_t __readlinkat_chk(int, const char *, char *, size_t, size_t);
ssize_t __recvfrom_chk(int, void *, size_t, size_t, int, struct sockaddr *, socklen_t *);
ssize_t __sendto_chk(int, const void *, size_t, size_t, int, const struct sockaddr *, socklen_t);
int __poll_chk(struct pollfd *, nfds_t, int, size_t);
int __ppoll_chk(struct pollfd *, nfds_t, const struct timespec *, const sigset_t *, size_t);
int __ppoll64_chk(struct pollfd *, nfds_t, const struct timespec *, const sigset64_t *, size_t);
void *__memrchr_chk(const void *, int, size_t, size_t);
void *__mempcpy_chk(void *, const void *, size_t, size_t);
char *__getcwd_chk(char *, size_t, size_t);
mode_t __umask_chk(mode_t);

static __thread char err[512];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

static long ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static const char *check(const char *dir) {
  char path[1024], buf[64] = "", cwd[1024], cwd2[1024];
  snprintf(path, sizeof path, "%s/fortify", dir);
  int fd = open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (fd < 0) FAIL("open: errno %d", errno);
  if (__pwrite64_chk(fd, "0123456789", 10, 5, 11) != 10) FAIL("__pwrite64_chk: errno %d", errno);
  if (__pread64_chk(fd, buf, sizeof buf, 7, sizeof buf) != 8 || strcmp(buf, "23456789")) FAIL("__pread64_chk read '%s', errno %d", buf, errno);
  close(fd);
  unlink(path);
  errno = 0;
  if (__pread64_chk(-1, buf, 1, 0, sizeof buf) != -1 || errno != EBADF) FAIL("__pread64_chk of -1: errno %d", errno);
  if (symlink("where it points", path)) FAIL("symlink: errno %d", errno);
  memset(buf, 0, sizeof buf);
  if (__readlinkat_chk(AT_FDCWD, path, buf, sizeof buf, sizeof buf) != 15 || strcmp(buf, "where it points")) FAIL("__readlinkat_chk read '%s', errno %d", buf, errno);
  unlink(path);
  if (__memrchr_chk("abcabc", 'b', 6, 7) == NULL || strcmp(__memrchr_chk("abcabc", 'b', 6, 7), "bc") || __memrchr_chk("abc", 'x', 3, 4)) FAIL("__memrchr_chk");
  volatile size_t four = 4;  // a constant one is copied in place, without the call
  if (__mempcpy_chk(buf, "xyz", four, sizeof buf) != buf + 4 || strcmp(buf, "xyz")) FAIL("__mempcpy_chk");
  if (!getcwd(cwd, sizeof cwd) || __getcwd_chk(cwd2, sizeof cwd2, sizeof cwd2) != cwd2 || strcmp(cwd, cwd2)) FAIL("__getcwd_chk");
  mode_t was = __umask_chk(077);
  if (__umask_chk(was) != 077) FAIL("__umask_chk");

  int s[2];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, s)) FAIL("socketpair: errno %d", errno);
  struct pollfd p = {s[0], POLLIN, 0};
  struct timespec none = {0, 0}, some = {0, 30 * 1000000 + 1}, bad = {0, 1000000000};
  long start = ms();
  if (ppoll(&p, 1, &some, NULL) != 0 || ms() - start < 30) FAIL("ppoll of 30 ms answered after %ld", ms() - start);
  if (__ppoll_chk(&p, 1, &none, NULL, sizeof p) != 0) FAIL("__ppoll_chk reports an empty socket");
  errno = 0;
  if (ppoll(&p, 1, &bad, NULL) != -1 || errno != EINVAL) FAIL("ppoll with a second of nanoseconds: errno %d", errno);
  if (__sendto_chk(s[1], "hello", 5, 6, 0, NULL, 0) != 5) FAIL("__sendto_chk: errno %d", errno);
  if (__poll_chk(&p, 1, 0, sizeof p) != 1 || p.revents != POLLIN) FAIL("__poll_chk: revents %d", p.revents);
  if (ppoll(&p, 1, NULL, NULL) != 1 || p.revents != POLLIN) FAIL("ppoll: revents %d", p.revents);
#if __ANDROID_API__ >= 28
  if (ppoll64(&p, 1, &some, NULL) != 1 || __ppoll64_chk(&p, 1, &none, NULL, sizeof p) != 1) FAIL("ppoll64: errno %d", errno);
#endif
  memset(buf, 0, sizeof buf);
  if (__recvfrom_chk(s[0], buf, sizeof buf, sizeof buf, 0, NULL, NULL) != 5 || strcmp(buf, "hello")) FAIL("__recvfrom_chk read '%s', errno %d", buf, errno);
  close(s[0]);
  close(s[1]);
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_FortifyFixture_check(JNIEnv *env, jobject self, jstring dir) {
  (void)self;
  const char *d = (*env)->GetStringUTFChars(env, dir, NULL);
  jstring r = (*env)->NewStringUTF(env, check(d));
  (*env)->ReleaseStringUTFChars(env, dir, d);
  return r;
}
