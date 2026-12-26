// Calls native/linux/criticalthunk.h's code as HotSpot calls a static native method (JNIEnv*, the class, the arguments)
// for signatures that fill the registers, the stack and neither, and compares what the function behind it gets, which
// has neither of the first two (critical-thunk-check.sh).
#define _GNU_SOURCE
#include <stdarg.h>
#include <stdio.h>

#include "../native/linux/criticalthunk.h"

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

int main(void) {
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
