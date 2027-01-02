// libgofixture.so: what a Go library does on x86_64, where its runtime is not rewritten as arm64's is (rawfixture.c). Go's
// runtime/cgo has a function named x_cgo_inittls, by which apksim knows such a library. Written from Go 1.25's
// gcc_android.c and gomobile's start-up; not compared with a device.
#include <android/log.h>
#include <assert.h>
#include <dlfcn.h>
#include <jni.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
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

// What apksim says itself must not go into that pipe either, above all as the process ends: nobody may read it in time.
extern void *__memchr_chk(const void *, int, size_t, size_t);
extern void android_set_abort_message(const char *);
static void die(int how) {
  struct rlimit none = {0, 0};
  setrlimit(RLIMIT_CORE, &none);
  if (how == 0) __assert2("gofixture.c", 1, "die", "gofixture: last words");
  if (how == 1) __android_log_assert("0", "gofixture", "%s", "last words");
  if (how == 2) __memchr_chk("", 0, 2, 1);
  android_set_abort_message("gofixture: last words");
  abort();
}
static const char *last_words(void) {
  dlsym(RTLD_DEFAULT, "android_get_device_api_level");
  int fds[2], saved = dup(2), ended = 0;
  CHECK(saved >= 0 && !pipe(fds) && !fcntl(fds[0], F_SETFL, O_NONBLOCK));
  CHECK(raw_dup3(fds[1], 2) == 2);
  CHECK(!dlopen("libvulkan.so", RTLD_NOW));  // which apksim has not, and says so
  for (int how = 0; how < 4; how++) {
    int status = 0;
    pid_t child = fork();
    if (!child) {
      die(how);
      _exit(0);
    }
    if (child > 0 && waitpid(child, &status, 0) == child && WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT) ended++;
  }
  CHECK(raw_dup3(saved, 2) == 2);
  static char said[4000];
  ssize_t n = read(fds[0], said, sizeof said - 1);  // another thread's lines may be there
  said[n > 0 ? n : 0] = 0;
  close(saved), close(fds[0]), close(fds[1]);
  if (ended != 4) FAIL("%d of 4 ended by abort", ended);
  if (strstr(said, "last words") || strstr(said, "FORTIFY") || strstr(said, "libvulkan.so")) FAIL("in the pipe: %.200s", said);
  return "ok";
}
#else
static const char *last_words(void) { return "ok"; }
static const char *slot(void) { return "ok"; }    // rawfixture.c's threadSlot
static const char *output(void) { return "ok"; }  // rawfixture.c's output
#endif

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_GoFixture_check(JNIEnv *env, jobject self, jstring jname) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  const char *r = !strcmp(name, "slot") ? slot() : !strcmp(name, "output") ? output() : !strcmp(name, "lastWords") ? last_words() : "no such check";
  (*env)->ReleaseStringUTFChars(env, jname, name);
  return (*env)->NewStringUTF(env, r);
}
