// libcodefixture.so: what a library that writes machine code at run time does (Dart's JIT in a debug Flutter engine,
// libffi under JNA), and lines written to Android's log from native code. A library of its own, so that a case added
// here leaves libloaderfixture.so's file alone. A device passes all of it.
#include <android/log.h>
#include <errno.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>

static char err[300];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

// The processor's cache line sizes, which compiler-rt's __clear_cache asks CTR_EL0 for (hidden in the library that uses
// it, so no symbol names it), into registers of both kinds. macOS answers the instruction with SIGILL.
static const char *cache_type(void) {
#ifdef __aarch64__
  uint64_t v[4];
  __asm__ volatile("mrs x0, ctr_el0\n  mov %0, x0\n  mrs x17, ctr_el0\n  mov %1, x17\n  mrs x28, ctr_el0\n  mov %2, x28\n  mrs %3, ctr_el0"
                   : "=&r"(v[0]), "=&r"(v[1]), "=&r"(v[2]), "=&r"(v[3]) : : "x0", "x17", "x28");
  for (int i = 0; i < 4; i++) {
    unsigned instruction = v[i] & 15, data = (v[i] >> 16) & 15;  // log2 of the words in a line
    if (v[i] != v[0]) FAIL("read %d is %llx, the first %llx", i, (unsigned long long)v[i], (unsigned long long)v[0]);
    if (instruction < 2 || instruction > 9 || data < 2 || data > 9) FAIL("CTR_EL0 is %llx", (unsigned long long)v[i]);
  }
#endif
  return "ok";
}

// Code written, run, and written again at the same address, its page writable or executable, never both: every run is of
// the code as last written.
static const char *rewritten_code(void) {
  size_t page = (size_t)sysconf(_SC_PAGESIZE);
  unsigned char *p = mmap(NULL, page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (p == MAP_FAILED) FAIL("mmap: errno %d", errno);
  size_t at = page / 2 + 64;  // not at the page's start
  for (unsigned i = 0; i < 2000; i++) {
#ifdef __aarch64__
    uint32_t code[] = {0x52800000u | i << 5, 0xd65f03c0u};  // mov w0, #i; ret
#else
    unsigned char code[] = {0xb8, (unsigned char)i, (unsigned char)(i >> 8), 0, 0, 0xc3};  // mov eax, i; ret
#endif
    if (mprotect(p, page, PROT_READ | PROT_WRITE)) FAIL("round %u, writable: errno %d", i, errno);
    memcpy(p + at, code, sizeof code);
    __builtin___clear_cache((char *)p + at, (char *)p + at + sizeof code);
    if (mprotect(p, page, PROT_READ | PROT_EXEC)) FAIL("round %u, executable: errno %d", i, errno);
    unsigned got = ((unsigned (*)(void))(p + at))();
    if (got != i) FAIL("round %u ran the code of %u", i, got);
  }
  munmap(p, page);
  return "ok";
}

// On a 16 KB page of its own, so that it can make its caller's writable and then executable again, which works: nothing
// runs there in between.
__attribute__((noinline, aligned(16384))) static int unlocks_and_locks(void *page, size_t len) {
  if (mprotect(page, len, PROT_READ | PROT_WRITE)) return errno;
  volatile char *c = page;
  *c = *c;
  return mprotect(page, len, PROT_READ | PROT_EXEC) ? errno : 0;
}

// A library that takes execute permission from the page it is running on (issue 1289): refused, as the return would be a
// SIGBUS. By the function, and by syscall().
__attribute__((noinline, aligned(16384))) static const char *mprotect_self_code(void) {
  size_t page = (size_t)sysconf(_SC_PAGESIZE);
  void *self = (void *)((uintptr_t)&mprotect_self_code & ~(page - 1));
  errno = 0;
  if (mprotect(self, page, PROT_READ | PROT_WRITE) != -1 || errno != EACCES) FAIL("mprotect of the running page: errno %d", errno);
  errno = 0;
  if (syscall(SYS_mprotect, self, page, PROT_READ | PROT_WRITE) != -1 || errno != EACCES) FAIL("syscall(SYS_mprotect) of it: errno %d", errno);
  int e = unlocks_and_locks(self, page);
  if (e) FAIL("a helper that makes it executable again: errno %d", e);
  return "ok";
}

static void *log_there(void *tag) {
  __android_log_write(ANDROID_LOG_WARN, tag, "from a thread the VM does not know");
  return NULL;
}

// One line by each function of liblog's, and one of two lines; NativeLogTest reads them back with logcat.
static const char *log_lines(const char *tag) {
  __android_log_print(ANDROID_LOG_INFO, tag, "printed %d %s", 7, "seven");
  __android_log_write(ANDROID_LOG_DEBUG, tag, "written: not a %d format");
  __android_log_buf_write(LOG_ID_MAIN, ANDROID_LOG_ERROR, tag, "to a buffer");
  __android_log_write(ANDROID_LOG_VERBOSE, tag, "first\nsecond");
  pthread_t t;
  if (pthread_create(&t, NULL, log_there, (void *)tag)) FAIL("pthread_create");
  pthread_join(t, NULL);
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_CodeFixture_check(JNIEnv *env, jobject self, jstring jname, jstring jarg) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL), *arg = (*env)->GetStringUTFChars(env, jarg, NULL);
  const char *r = !strcmp(name, "cacheType")       ? cache_type()
                  : !strcmp(name, "rewrittenCode") ? rewritten_code()
                  : !strcmp(name, "mprotectSelf")  ? mprotect_self_code()
                  : !strcmp(name, "logLines")      ? log_lines(arg)
                                                   : "no such check";
  (*env)->ReleaseStringUTFChars(env, jname, name);
  (*env)->ReleaseStringUTFChars(env, jarg, arg);
  return (*env)->NewStringUTF(env, r);
}
