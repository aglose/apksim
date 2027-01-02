// The known-gaps fixture's native library (scripts/known-gaps-check.py): imports nobody implements, a crash after calling
// one, and a Linux system call made with the library's own svc instruction (issue 914). Not `svc #0`, which the loader
// rewrites (native/rawsyscalls.c): Linux ignores the number in the instruction, so `svc #1` is the same call there.
#include <dlfcn.h>
#include <jni.h>
#include <stdlib.h>

int apksim_fixture_missing_one(void);
int apksim_fixture_missing_two(void);
int apksim_fixture_never_called(void);

JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_missing(JNIEnv *env, jclass cls) {
  (void) env;
  (void) cls;
  return apksim_fixture_missing_one();
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_crash(JNIEnv *env, jclass cls) {
  (void) env;
  apksim_fixture_missing_one();
  int r = apksim_fixture_missing_two();
  if (!cls) apksim_fixture_never_called();
  *(volatile int *) 16 = r;
}

// As Dart's runtime ends when a call it needs fails.
JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_abort(JNIEnv *env, jclass cls) {
  (void) env;
  (void) cls;
  if (apksim_fixture_missing_one()) abort();
}

// As a library ends that looks EGL up when it runs, as SDL does, and has no import of it.
JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_lookup(JNIEnv *env, jclass cls) {
  (void) env;
  (void) cls;
  void *egl = dlopen("libEGL.so", RTLD_NOW);
  void *(*display)(void *) = egl ? (void *(*)(void *)) dlsym(egl, "eglGetDisplay") : NULL;
  if (!display || !display(NULL)) abort();
}

JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_syscall(JNIEnv *env, jclass cls) {
  (void) env;
  (void) cls;
#ifdef __aarch64__
  // Linux takes the number from x8 (178: gettid), macOS from x16, which holds whatever the code left there: a number
  // macOS does not have, so that this always ends the same way.
  register long x8 __asm__("x8") = 178;
  register long x16 __asm__("x16") = 0x7fff;
  register long x0 __asm__("x0") = 0;
  __asm__ volatile("svc #1" : "+r"(x0) : "r"(x8), "r"(x16) : "memory", "cc");
  return (jint) x0;
#else
  return -1;
#endif
}
