// Linux host ABI, no glibc dependency. Resolve these imports in the Android ELF loader.
#define _GNU_SOURCE
#include <jni.h>
#include <pthread.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <unistd.h>

extern int pthread_gettid_np(pthread_t);

JNIEXPORT jint JNICALL Java_dev_apksim_issues_NativeIds_nativeTid(JNIEnv *env, jclass cls) {
  int tid = gettid();
  if (tid != syscall(SYS_gettid) || tid != pthread_gettid_np(pthread_self())) return -1;
  char path[64];
  snprintf(path, sizeof(path), "/proc/self/task/%d", tid);
  return access(path, F_OK) == 0 ? tid : -2;
}

// #1366. Older NDK targets read the SDK property inline, before registering JNI methods.
extern int __system_property_get(const char *, char *);
extern const void *__system_property_find(const char *);
extern void __system_property_read_callback(const void *, void (*)(void *, const char *, const char *, unsigned), void *);
extern int android_get_device_api_level(void);

static void read_sdk(void *cookie, const char *name, const char *value, unsigned serial) {
  *(int *)cookie = (value[0] - '0') * 10 + value[1] - '0';
}

JNIEXPORT jint JNICALL Java_dev_apksim_issues_NativeIds_nativeSdk(JNIEnv *env, jclass cls) {
  const char *key = "ro.build.version.sdk";
  char value[92] = {0};
  if (__system_property_get(key, value) != 2) return -1;
  int sdk = (value[0] - '0') * 10 + value[1] - '0';
  const void *info = __system_property_find(key);
  if (!info) return -2;
  int found = 0;
  __system_property_read_callback(info, read_sdk, &found);
  return found == sdk && sdk == android_get_device_api_level() ? sdk : -3;
}
