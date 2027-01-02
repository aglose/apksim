// Calls native/linux/criticalthunk.h's code as HotSpot calls a static native method (JNIEnv*, the class, the arguments)
// for signatures that fill the registers, the stack and neither, and compares what the function behind it gets, which
// has neither of the first two (critical-thunk-check.sh). Then registers one with each piece of memory it takes
// missing in turn: RegisterNatives must fail with an exception, and the function never be registered as it is.
#define _GNU_SOURCE
#include <jni.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

// The bridge's: the allocation that fails, counted from 1, or 0 for none.
static int failing;
static int fails(void) { return failing && !--failing; }
static void *check_malloc(size_t n) { return fails() ? NULL : malloc(n); }
static char *check_strdup(const char *s) { return fails() ? NULL : strdup(s); }
static void *check_mmap(void *at, size_t n, int prot, int flags, int fd, off_t off) {
  return fails() ? MAP_FAILED : mmap(at, n, prot, flags, fd, off);
}
#define malloc check_malloc
#undef strdup
#define strdup check_strdup
#define mmap check_mmap
#include "../native/elfloader.h"
#include "../native/linux/criticalthunk.h"
#undef malloc
#undef strdup
#undef mmap

uintptr_t elf_arena_lo = 0, elf_arena_hi = UINTPTR_MAX;

static char got[2000], want[2000];
static int bad;

// One case: the types of the arguments, and their values. The function prints what it got and says it was called with
// its stack aligned; the call prints the same of what it gave.
#define L(...) __VA_ARGS__
#define CASE(name, sig, params, format, names, values)                                                     \
  static double name params {                                                                              \
    snprintf(got, sizeof got, format, names);                                                              \
    return ((uintptr_t)__builtin_frame_address(0) & 15) ? -1 : 0.5;                                         \
  }                                                                                                        \
  static void name##_check(void) {                                                                         \
    void *f = critical_thunk(sig, (void *)name);                                                           \
    snprintf(want, sizeof want, format, values);                                                           \
    double r = f ? ((double (*)(void *, void *, WITHOUT params))f)((void *)0xbad, (void *)0xbad2, values) : -2; \
    if (r != 0.5 || strcmp(got, want)) bad = 1, printf("FAIL %s: %g\n  got  %s\n  want %s\n", sig, r, got, want);  \
  }
#define WITHOUT(...) __VA_ARGS__

CASE(one, "(J)D", (long a), "%ld", L(a), L(4100L))
CASE(four, "(JIJI)D", (long a, int b, long c, int d), "%ld %d %ld %d", L(a, b, c, d), L(1L << 40, -2, 3L, -4))
CASE(five, "(IJIJI)D", (int a, long b, int c, long d, int e), "%d %ld %d %ld %d", L(a, b, c, d, e), L(-1, 2L, -3, 4L, -5))
CASE(six, "(JIJIZS)D", (long a, int b, long c, int d, _Bool e, short f), "%ld %d %ld %d %d %d", L(a, b, c, d, e, f), L(1L, -2, 3L, -4, 1, -6))
CASE(seven, "(JJJJJJI)D", (long a, long b, long c, long d, long e, long f, int g), "%ld %ld %ld %ld %ld %ld %d",
     L(a, b, c, d, e, f, g), L(1L, 2L, 3L, 4L, 5L, 6L, -7))
CASE(eight, "(JJJJJJIJ)D", (long a, long b, long c, long d, long e, long f, int g, long h), "%ld %ld %ld %ld %ld %ld %d %ld",
     L(a, b, c, d, e, f, g, h), L(1L, 2L, 3L, 4L, 5L, 6L, -7, 8L))
CASE(eleven, "(JJJJJJIJIJI)D", (long a, long b, long c, long d, long e, long f, int g, long h, int i, long j, int k),
     "%ld %ld %ld %ld %ld %ld %d %ld %d %ld %d", L(a, b, c, d, e, f, g, h, i, j, k), L(1L, 2L, 3L, 4L, 5L, 6L, -7, 8L, -9, 10L, -11))
CASE(mixed, "(FJDIF)D", (float a, long b, double c, int d, float e), "%g %ld %g %d %g", L(a, b, c, d, e), L(1.5f, 2L, 3.5, -4, 5.5f))
CASE(floats, "(DDDDDDDDDFI)D", (double a, double b, double c, double d, double e, double f, double g, double h, double i, float j, int k),
     "%g %g %g %g %g %g %g %g %g %g %d", L(a, b, c, d, e, f, g, h, i, j, k), L(1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5, 9.5, 10.5f, -11))
CASE(both, "(DJDJDJDJDJDJDJDJDJD)D",
     (double a, long b, double c, long d, double e, long f, double g, long h, double i, long j, double k, long l, double m, long n, double o, long p, double q, long r, double s),
     "%g %ld %g %ld %g %ld %g %ld %g %ld %g %ld %g %ld %g %ld %g %ld %g", L(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s),
     L(1.5, 2L, 3.5, 4L, 5.5, 6L, 7.5, 8L, 9.5, 10L, 11.5, 12L, 13.5, 14L, 15.5, 16L, 17.5, 18L, 19.5))

static int seven_of_nothing(void) { return 7; }

// As much of a JNIEnv as the registration calls. The exception is its text; "two(JI)J" is all that is @CriticalNative.
static char thrown[512];
static jint registered;
static void *function;  // what HotSpot was given for two
static void *init;      // and for the name of a native <clinit>
static jthrowable JNICALL e_occurred(JNIEnv *e) { return thrown[0] ? (jthrowable)thrown : NULL; }
static jboolean JNICALL e_check(JNIEnv *e) { return thrown[0] != 0; }
static void JNICALL e_clear(JNIEnv *e) { thrown[0] = 0; }
static jint JNICALL e_throw(JNIEnv *e, jthrowable t) { return strcpy(thrown, "left"), JNI_OK; }
static jint JNICALL e_throw_new(JNIEnv *e, jclass c, const char *text) { return snprintf(thrown, sizeof thrown, "%s: %s", (char *)c, text), JNI_OK; }
static jclass JNICALL e_find(JNIEnv *e, const char *name) { return (jclass)name; }
static jmethodID JNICALL e_method(JNIEnv *e, jclass c, const char *name, const char *sig) { return (jmethodID)name; }
static jobject JNICALL e_call(JNIEnv *e, jclass c, jmethodID m, const jvalue *args) {
  return fails() ? strcpy(thrown, "java/lang/OutOfMemoryError"), NULL : (jobject)"two(JI)J\n";
}
static const char *JNICALL e_chars(JNIEnv *e, jstring s, jboolean *copied) { return (const char *)s; }
static void JNICALL e_release(JNIEnv *e, jstring s, const char *chars) {}
static void JNICALL e_delete(JNIEnv *e, jobject o) {}
static jint JNICALL hotspot_register(JNIEnv *e, jclass c, const JNINativeMethod *m, jint n) {
  registered = n;
  for (jint i = 0; i < n; i++) {
    if (!strcmp(m[i].name, "two")) function = m[i].fnPtr;
    if (!strcmp(m[i].name, "$apksim$clinit")) init = m[i].fnPtr;
  }
  return JNI_OK;
}
static jlong two(jlong a, jint b) { return a * 1000 + b; }
static jint plain(JNIEnv *e, jclass c) { return 1; }

#define REFUSED "java/lang/UnsatisfiedLinkError: cannot register "

static void registering(void) {
  static const struct JNINativeInterface_ table = {
      .ExceptionOccurred = e_occurred, .ExceptionCheck = e_check, .ExceptionClear = e_clear, .Throw = e_throw, .ThrowNew = e_throw_new,
      .FindClass = e_find, .GetStaticMethodID = e_method, .CallStaticObjectMethodA = e_call, .GetStringUTFChars = e_chars,
      .ReleaseStringUTFChars = e_release, .DeleteLocalRef = e_delete};
  JNIEnv env = &table;
  jni_classes.elf_loader = (jclass) "ElfLoader";
  int refused = 0;
  // Each allocation in turn: Java's of the list, the list, the array, memory for the code, and its record. A method of its own each time, as one that
  // has its code needs no more. The memory for the code is there from the fifth on, so one refusal fewer than twice the five.
  for (int which = 1; which < 20; which++) {
    for (int left = 0; left < 2; left++) {  // with an exception of the library's own pending or not
      JNINativeMethod m[] = {{"plain", "()I", (void *)plain}, {"two", "(JI)J", (char *)two + 1 + which * 2 + left}};
      strcpy(thrown, left ? "left" : ""), registered = 0, function = NULL, failing = which;
      jint r = critical_register(&env, (jclass) "C", m, 2, hotspot_register);
      int hit = !failing;
      failing = 0;
      if (hit) {
        refused++;
        if (r != JNI_ERR || registered || function || strncmp(thrown, REFUSED, sizeof REFUSED - 1))
          bad = 1, printf("FAIL: allocation %d missing: %d, %d registered, exception \"%s\"\n", which, r, registered, thrown);
      } else if (r != JNI_OK || registered != 2 || !function || function == m[1].fnPtr || strcmp(thrown, left ? "left" : "")) {
        bad = 1, printf("FAIL: registering: %d, %d registered, exception \"%s\"\n", r, registered, thrown);
      }
    }
  }
  if (refused != 9) bad = 1, printf("FAIL: %d registrations refused, not 9\n", refused);
  JNINativeMethod m = {"two", "(JI)J", (void *)two};
  thrown[0] = 0, function = NULL;
  if (critical_register(&env, (jclass) "C", &m, 1, hotspot_register) || !function ||
      ((jlong(*)(JNIEnv *, jclass, jlong, jint))function)(&env, (jclass) "C", 4100, 2) != 4100002) bad = 1, printf("FAIL: two, registered\n");
  // Not in the array of the library, and with nothing @CriticalNative beside it.
  JNINativeMethod clinit = {"<clinit>", "()V", (void *)plain};
  if (critical_register(&env, (jclass) "C", &clinit, 1, hotspot_register) || init != (void *)plain || strcmp(clinit.name, "<clinit>"))
    bad = 1, printf("FAIL: a native <clinit>\n");
}

int main(void) {
  registering();
  one_check(), four_check(), five_check(), six_check(), seven_check(), eight_check(), eleven_check(), mixed_check(), floats_check(), both_check();
  int (*none)(void *, void *) = (int (*)(void *, void *))critical_thunk("()I", (void *)seven_of_nothing);
  if (!none || none(NULL, NULL) != 7) bad = 1, printf("FAIL ()I\n");
  if (critical_thunk("(Ljava/lang/String;)V", (void *)one)) bad = 1, printf("FAIL: a method that takes an object\n");
  char most[CRITICAL_ARGS + 4] = "(";
  memset(most + 1, 'J', CRITICAL_ARGS), strcpy(most + 1 + CRITICAL_ARGS, ")V");
  if (critical_thunk(most, (void *)one) != critical_thunk(most, (void *)one)) bad = 1, printf("FAIL: two thunks for one method\n");
  for (long i = 0; i < 40; i++) if (!critical_thunk(most, (char *)one + i)) bad = 1;  // past one piece of memory
  printf(bad ? "critical-thunk-check: failed\n" : "critical-thunk-check: ok\n");
  return bad;
}
