// libandroid's shared memory (the NDK's <android/sharedmem.h>, sharedmem_jni.h) for loaded ELF code, on macOS and Linux
// alike: ASharedMemory_create, getSize, setProt and dupFromJava, with ashmem's rules (the kernel's ashmem.c). A region is
// a file, as Robolectric's android.os.SharedMemory is. What its maps may do from now on is the last three of the file's
// permission bits, and the others say that it is a region: so every descriptor of it has the same answer, and Java
// (dev.apksim.ShadowSimSharedMemory, which writes and reads the same bits) and native code agree. mmap asks
// sharedmem_limit. docs/internals/native.md "Shared memory".
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include "elfloader.h"

enum { MARK = 0630, ALL = PROT_READ | PROT_WRITE | PROT_EXEC };

static mode_t mode_of(int prot) {
  return MARK | (prot & PROT_READ ? 4 : 0) | (prot & PROT_WRITE ? 2 : 0) | (prot & PROT_EXEC ? 1 : 0);
}

// What maps of the region may do, and its size; -1 with errno for a descriptor that is not one's.
static int region(int fd, size_t *size) {
  struct stat s;
  if (fstat(fd, &s)) return -1;
  if (!S_ISREG(s.st_mode) || (s.st_mode & 07770) != MARK) {
    errno = ENOTTY;  // what ashmem's ioctls get from another file
    return -1;
  }
  *size = (size_t)s.st_size;
  return (s.st_mode & 4 ? PROT_READ : 0) | (s.st_mode & 2 ? PROT_WRITE : 0) | (s.st_mode & 1 ? PROT_EXEC : 0);
}

// For mmap of a descriptor: minus the errno (the host's) it fails with, else what the map may ever do.
int sharedmem_limit(int fd, size_t length, int prot) {
  size_t size, page = (size_t)getpagesize();
  int saved = errno, may = region(fd, &size);
  errno = saved;
  if (may < 0) return ALL;  // another file, or none
  if (length > ((size + page - 1) & ~(page - 1))) return -EINVAL;
  return prot & ALL & ~may ? -EPERM : may;
}

// F_GET_SEALS of a region: F_SEAL_SHRINK | F_SEAL_GROW, and F_SEAL_FUTURE_WRITE once PROT_WRITE is gone; -1 with errno
// (EBADF, or EINVAL for another file) otherwise.
int sharedmem_seals(int fd) {
  size_t size;
  int saved = errno, may = region(fd, &size);
  if (may >= 0) return errno = saved, 0x02 | 0x04 | (may & PROT_WRITE ? 0 : 0x10);
  if (errno == ENOTTY) errno = EINVAL;
  return -1;
}

static char folder[PATH_MAX] = "/tmp";

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeSetScratch(JNIEnv *env, jclass c, jstring scratch) {
  const char *path = (*env)->GetStringUTFChars(env, scratch, NULL);
  if (!path) return;
  snprintf(folder, sizeof folder, "%s", path);
  (*env)->ReleaseStringUTFChars(env, scratch, path);
}

static int create(const char *name, size_t size) {
  if (!size) return -EINVAL;
  if (size > LONG_MAX) return bionic_set_errno(EINVAL), -1;
  char path[PATH_MAX + 20];
  snprintf(path, sizeof path, "%s/sharedmem-XXXXXX", folder);
  int fd = mkstemp(path);
  if (fd < 0) return bionic_set_errno(errno), -1;
  unlink(path);
  if (ftruncate(fd, (off_t)size) || fchmod(fd, mode_of(ALL)) || fcntl(fd, F_SETFD, FD_CLOEXEC)) {
    int e = errno;
    close(fd);
    return bionic_set_errno(e), -1;
  }
  return fd;
}

static size_t get_size(int fd) {
  size_t size;
  return region(fd, &size) < 0 ? 0 : size;
}

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

// A device ends the process for a descriptor that is not a region's; here it is an error.
static int set_prot(int fd, int prot) {
  size_t size;
  pthread_mutex_lock(&lock);
  int may = region(fd, &size), e = may < 0 ? errno : prot & ~may ? EINVAL : fchmod(fd, mode_of(prot)) ? errno : 0;
  pthread_mutex_unlock(&lock);
  return e ? bionic_set_errno(e), -1 : 0;
}

// By the class's name, not FindClass, which asks the caller's class loader. The class is final.
static int dup_from_java(JNIEnv *env, jobject memory) {
  if (!env || !memory) return -1;
  jclass c = (*env)->GetObjectClass(env, memory), meta = (*env)->GetObjectClass(env, c);
  jstring name = (*env)->CallObjectMethodA(env, c, (*env)->GetMethodID(env, meta, "getName", "()Ljava/lang/String;"), NULL);
  const char *text = name ? (*env)->GetStringUTFChars(env, name, NULL) : NULL;
  int fd = -1;
  if (text && !strcmp(text, "android.os.SharedMemory")) {
    jmethodID get = (*env)->GetMethodID(env, c, "getFd", "()I");
    fd = get ? (*env)->CallIntMethodA(env, memory, get, NULL) : -1;
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env), fd = -1;
  }
  if (text) (*env)->ReleaseStringUTFChars(env, name, text);
  (*env)->DeleteLocalRef(env, name);
  (*env)->DeleteLocalRef(env, meta);
  (*env)->DeleteLocalRef(env, c);
  int copy = fd < 0 ? -1 : fcntl(fd, F_DUPFD_CLOEXEC, 0);
  if (fd >= 0 && copy < 0) bionic_set_errno(errno);
  return copy;
}

void *sharedmem_lookup(const char *name) {
  static const struct { const char *name; void *fn; } table[] = {
      {"ASharedMemory_create", (void *)create}, {"ASharedMemory_getSize", (void *)get_size},
      {"ASharedMemory_setProt", (void *)set_prot}, {"ASharedMemory_dupFromJava", (void *)dup_from_java},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(table[i].name, name)) return table[i].fn;
  }
  return NULL;
}
