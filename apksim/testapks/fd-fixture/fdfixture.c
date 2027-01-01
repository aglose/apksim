// Raw file descriptors, as native code that is given one by ParcelFileDescriptor.detachFd uses them
// (DescriptorOwnershipTest, FdFixture.kt). Every answer comes from the kernel: a result, or -errno.
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#define F(name) Java_dev_apksim_composeapp_FdFixture_##name

JNIEXPORT jint JNICALL F(open)(JNIEnv *env, jobject self, jstring path) {
  const char *p = (*env)->GetStringUTFChars(env, path, NULL);
  int fd = open(p, O_RDWR | O_CLOEXEC);
  int e = errno;
  (*env)->ReleaseStringUTFChars(env, path, p);
  return fd >= 0 ? fd : -e;
}

JNIEXPORT jint JNICALL F(socket)(JNIEnv *env, jobject self) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  return fd >= 0 ? fd : -errno;
}

/** The inode the descriptor has open, or -EBADF: a closed number may be another file's at once, so ask which file. */
JNIEXPORT jlong JNICALL F(inode)(JNIEnv *env, jobject self, jint fd) {
  struct stat st;
  return fstat(fd, &st) == 0 ? (jlong)(st.st_ino & 0x7fffffffffffffffULL) : -errno;
}

/** read(2) at the descriptor's offset; null when it fails. */
JNIEXPORT jbyteArray JNICALL F(read)(JNIEnv *env, jobject self, jint fd, jint max) {
  jbyte buf[256];
  ssize_t n = read(fd, buf, max < (jint)sizeof buf ? (size_t)max : sizeof buf);
  if (n < 0) return NULL;
  jbyteArray out = (*env)->NewByteArray(env, (jsize)n);
  if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)n, buf);
  return out;
}

JNIEXPORT jint JNICALL F(write)(JNIEnv *env, jobject self, jint fd, jbyteArray bytes) {
  jsize n = (*env)->GetArrayLength(env, bytes);
  jbyte *b = (*env)->GetByteArrayElements(env, bytes, NULL);
  ssize_t w = write(fd, b, (size_t)n);
  int e = errno;
  (*env)->ReleaseByteArrayElements(env, bytes, b, JNI_ABORT);
  return w >= 0 ? (jint)w : -e;
}

JNIEXPORT jint JNICALL F(close)(JNIEnv *env, jobject self, jint fd) { return close(fd) == 0 ? 0 : -errno; }
