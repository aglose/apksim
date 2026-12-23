// libgofixture.so: what a Go library does on x86_64, where its runtime is not rewritten as arm64's is (rawfixture.c). Go's
// runtime/cgo has a function named x_cgo_inittls, by which apksim knows such a library. Written from Go 1.25's
// gcc_android.c and gomobile's start-up; not compared with a device.
#include <android/log.h>
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

void x_cgo_inittls(void) {}

#ifdef __x86_64__
static __thread char err[300];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define CHECK(x) do { if (!(x)) FAIL("line %d: %s", __LINE__, #x); } while (0)

static long raw_dup3(int from, int to) {
  long r = __NR_dup3;
  __asm__ volatile("syscall" : "+a"(r) : "D"((long)from), "S"((long)to), "d"(0L) : "rcx", "r11", "memory", "cc");
  return r;
}

// The word of the thread's block that Go would keep its goroutine in is one that nobody else uses.
static const char *slot(void) {
  // As in an app whose other libraries have taken all of glibc's keys that the search below can find.
  pthread_key_t taken[40];
  for (int i = 0; i < 40; i++) CHECK(!pthread_key_create(&taken[i], NULL));
  if (dlsym(dlopen("libc.so", RTLD_LAZY), "android_get_device_api_level")) return "it would take TLS_SLOT_APP, glibc's own";
  pthread_key_t key;
  CHECK(!pthread_key_create(&key, NULL));
  void *magic = (void *)0x23581321345589;
  pthread_setspecific(key, magic);
  int found = -1;
  for (int i = 0; i < 384 && found < 0; i++) {
    void *word;
    __asm__("movq %%fs:(%1), %0" : "=r"(word) : "r"((intptr_t)i * 8));
    if (word == magic) found = i;
  }
  pthread_setspecific(key, NULL);
  for (int i = 0; i < 40; i++) pthread_key_delete(taken[i]);
  CHECK(found >= 0);
  return "ok";
}

// gomobile's pipe over 2, by a system call of its own: a line that is logged must not go into it.
static const char *output(void) {
  dlsym(RTLD_DEFAULT, "android_get_device_api_level");  // as Go's start-up asks, ahead of the pipe
  int fds[2], saved = dup(2);
  CHECK(saved >= 0 && !pipe(fds));
  CHECK(raw_dup3(fds[1], 2) == 2);
  static char line[1000];
  memset(line, 'x', sizeof line - 1);
  for (int i = 0; i < 100; i++) __android_log_write(ANDROID_LOG_DEBUG, "gofixture", line);  // more than a pipe holds
  CHECK(raw_dup3(saved, 2) == 2);
  close(saved), close(fds[0]), close(fds[1]);
  return "ok";
}
#else
static const char *slot(void) { return "ok"; }    // rawfixture.c's threadSlot
static const char *output(void) { return "ok"; }  // rawfixture.c's output
#endif

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_GoFixture_check(JNIEnv *env, jobject self, jstring jname) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  const char *r = !strcmp(name, "slot") ? slot() : !strcmp(name, "output") ? output() : "no such check";
  (*env)->ReleaseStringUTFChars(env, jname, name);
  return (*env)->NewStringUTF(env, r);
}
