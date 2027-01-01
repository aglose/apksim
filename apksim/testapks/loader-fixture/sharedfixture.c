// Part of libloaderfixture.so: the NDK's shared memory (android/sharedmem.h, sharedmem_jni.h; issue 1173), made here and
// by android.os.SharedMemory. A device passes all of it. NativeLoaderTest runs it.
#define _GNU_SOURCE
#include <android/sharedmem.h>
#include <android/sharedmem_jni.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef F_GET_SEALS
#define F_GET_SEALS 1034
#endif
#ifndef F_SEAL_SHRINK
#define F_SEAL_SHRINK 0x02
#endif
#ifndef F_SEAL_GROW
#define F_SEAL_GROW 0x04
#endif
#ifndef F_SEAL_FUTURE_WRITE
#define F_SEAL_FUTURE_WRITE 0x10
#endif

static char err[300];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

enum { SIZE = 5000 };  // no whole number of pages
static char *map(int fd, int prot, int flags) { errno = 0; return mmap(NULL, SIZE, prot, flags, fd, 0); }

// What is left after setProt(PROT_READ), through any descriptor of the region.
static const char *read_only(int fd, const char *what) {
  if (map(fd, PROT_READ | PROT_WRITE, MAP_SHARED) != MAP_FAILED || errno != EPERM) FAIL("%s mapped to write: errno %d", what, errno);
  if (map(fd, PROT_WRITE, MAP_PRIVATE) != MAP_FAILED || errno != EPERM) FAIL("%s mapped privately to write: errno %d", what, errno);
  if (mmap64(NULL, SIZE, PROT_WRITE, MAP_SHARED, fd, 0) != MAP_FAILED || errno != EPERM) FAIL("%s mapped to write by mmap64: errno %d", what, errno);
  char *p = map(fd, PROT_READ, MAP_SHARED);
  if (p == MAP_FAILED) FAIL("%s mapped to read: errno %d", what, errno);
  char first = p[0];
  int raised = mprotect(p, SIZE, PROT_READ | PROT_WRITE), e = errno;
  munmap(p, SIZE);
  if (first != 'a') FAIL("%s reads %d", what, first);
  if (raised != -1 || e != EACCES) FAIL("a read-only map of %s was made writable: %d, errno %d", what, raised, e);
  return NULL;
}

const char *check_shared_memory(void) {
  const char *bad;
  int none = ASharedMemory_create("none", 0);
  if (none != -EINVAL) FAIL("a region of 0 bytes is %d", none);
  int fd = ASharedMemory_create("apksim fixture", SIZE), unnamed = ASharedMemory_create(NULL, 1);
  if (fd < 0 || unnamed < 0) FAIL("ASharedMemory_create: %d and %d, errno %d", fd, unnamed, errno);
  if (!(fcntl(fd, F_GETFD) & FD_CLOEXEC)) FAIL("a region's descriptor is not close-on-exec");
  if (ASharedMemory_getSize(fd) != SIZE || ASharedMemory_getSize(unnamed) != 1) FAIL("sizes %zu and %zu", ASharedMemory_getSize(fd), ASharedMemory_getSize(unnamed));
  close(unnamed);
  char *one = map(fd, PROT_READ | PROT_WRITE, MAP_SHARED), *two = map(fd, PROT_READ | PROT_WRITE, MAP_SHARED);
  if (one == MAP_FAILED || two == MAP_FAILED) FAIL("mmap: errno %d", errno);
  for (int i = 0; i < SIZE; i++) if (one[i]) FAIL("byte %d of a new region is %d", i, one[i]);
  one[0] = 'a', one[SIZE - 1] = 'z';
  if (two[0] != 'a' || two[SIZE - 1] != 'z') FAIL("the second map does not see the first's bytes");
  errno = 0;
  if (mmap(NULL, 1 << 20, PROT_READ, MAP_SHARED, fd, 0) != MAP_FAILED || errno != EINVAL) FAIL("a map larger than the region: errno %d", errno);

  // Protection only goes away, for the region: every descriptor of it, and maps made from then on.
  int memfd = access("/dev/ashmem", F_OK) != 0, fixed = F_SEAL_SHRINK | F_SEAL_GROW, sealed = fixed | F_SEAL_FUTURE_WRITE;
  int copy = dup(fd);
  if (memfd && (fcntl(fd, F_GET_SEALS) != fixed || syscall(SYS_fcntl, fd, F_GET_SEALS, 0) != fixed)) {
    FAIL("seals of a writable region: %d, errno %d", fcntl(fd, F_GET_SEALS), errno);
  }
  if (ASharedMemory_setProt(fd, PROT_READ | PROT_WRITE)) FAIL("setProt(read, write): errno %d", errno);
  if (memfd && fcntl(copy, F_GET_SEALS) != fixed) FAIL("seals after setProt(read, write): %d", fcntl(copy, F_GET_SEALS));
  if (ASharedMemory_setProt(copy, PROT_READ)) FAIL("setProt(read): errno %d", errno);
  errno = ENOENT;
  if (memfd && (fcntl(fd, F_GET_SEALS) != sealed || fcntl(copy, F_GET_SEALS) != sealed || errno != ENOENT
                || syscall(SYS_fcntl, copy, F_GET_SEALS, 0) != sealed)) {
    FAIL("seals after setProt(read): %d and %d, errno %d", fcntl(fd, F_GET_SEALS), fcntl(copy, F_GET_SEALS), errno);
  }
  if ((bad = read_only(fd, "a region")) || (bad = read_only(copy, "a duplicate"))) return bad;
  errno = 0;
  if (ASharedMemory_setProt(fd, PROT_READ | PROT_WRITE) != -1 || errno != EINVAL) FAIL("protection given back: errno %d", errno);
  one[1] = 'b';
  if (two[1] != 'b') FAIL("the maps made before are not shared any more");
  close(fd);
  if (ASharedMemory_getSize(copy) != SIZE) FAIL("the size through the duplicate is %zu", ASharedMemory_getSize(copy));
  if (ASharedMemory_setProt(copy, PROT_NONE) || map(copy, PROT_READ, MAP_SHARED) != MAP_FAILED || errno != EPERM) FAIL("setProt(PROT_NONE): errno %d", errno);
  if (memfd && fcntl(copy, F_GET_SEALS) != sealed) FAIL("seals after setProt(PROT_NONE): %d", fcntl(copy, F_GET_SEALS));
  close(copy);
  // The next region may have the closed one's number, and its file's place on the disk.
  fd = ASharedMemory_create("next", SIZE);
  char *fresh = map(fd, PROT_READ | PROT_WRITE, MAP_SHARED);
  if (fresh == MAP_FAILED || fresh[0]) FAIL("a region made after a read-only one: errno %d", errno);
  munmap(fresh, SIZE), munmap(one, SIZE), munmap(two, SIZE);
  close(fd);

  int p[2];
  if (pipe(p)) FAIL("pipe");
  int closed_fd = dup(p[0]);
  if (closed_fd < 0) FAIL("dup");
  close(closed_fd);
  size_t pipe_size = ASharedMemory_getSize(p[0]), closed = ASharedMemory_getSize(closed_fd);
  errno = 0;
  int pipe_seals = fcntl(p[0], F_GET_SEALS), pipe_err = errno;
  errno = 0;
  int closed_seals = fcntl(closed_fd, F_GET_SEALS), closed_err = errno;
  close(p[0]), close(p[1]);
  if (pipe_size || closed) FAIL("the size of a pipe is %zu, of a closed descriptor %zu", pipe_size, closed);
  if (pipe_seals != -1 || pipe_err != EINVAL) FAIL("seals of a pipe: %d, errno %d", pipe_seals, pipe_err);
  if (closed_seals != -1 || closed_err != EBADF) FAIL("seals of a closed descriptor: %d, errno %d", closed_seals, closed_err);
  return "ok";
}

// ASharedMemory_dupFromJava, and the region of a descriptor: bytes, or errno.
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_sharedFromJava(JNIEnv *env, jobject self, jobject memory) {
  int fd = ASharedMemory_dupFromJava(env, memory);
  return fd < 0 || (fcntl(fd, F_GETFD) & FD_CLOEXEC) ? fd : -100;
}
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_sharedCreate(JNIEnv *env, jobject self, jint size) { return ASharedMemory_create("native", (size_t)size); }
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_sharedSize(JNIEnv *env, jobject self, jint fd) { return (jint)ASharedMemory_getSize(fd); }
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_sharedProtect(JNIEnv *env, jobject self, jint fd, jint prot) {
  return ASharedMemory_setProt(fd, prot) ? errno : 0;
}
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_sharedSeals(JNIEnv *env, jobject self, jint fd) {
  int s = fcntl(fd, F_GET_SEALS);
  return s < 0 ? -errno : s;
}
// Maps it to read, or with a value to write there too: the first byte as it was, or minus the errno.
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_sharedByte(JNIEnv *env, jobject self, jint fd, jint value) {
  char *p = mmap(NULL, 1, value ? PROT_READ | PROT_WRITE : PROT_READ, MAP_SHARED, fd, 0);
  if (p == MAP_FAILED) return -errno;
  int was = p[0];
  if (value) p[0] = (char)value;
  munmap(p, 1);
  return was;
}
