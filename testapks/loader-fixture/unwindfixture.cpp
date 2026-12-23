// libunwindfixture.so: C++ exceptions that pass through a function with something to clean up, in a library that imports
// Android's _Unwind_Resume (React Native's Reanimated does). libunwindruntime.so is the NDK's C++ runtime, with an
// unwinder that it keeps to itself, as libc++_shared.so has.
#include <jni.h>
#include <stdio.h>

extern "C" unsigned *__cxa_get_globals();  // {the caught, how many are uncaught}

static int cleaned;
static int destroyed;

struct Cleans {
  ~Cleans() { cleaned++; }
};

struct Thrown {
  int value;
  explicit Thrown(int v) : value(v) {}
  Thrown(const Thrown &o) : value(o.value) {}
  ~Thrown() { destroyed++; }
};

__attribute__((noinline)) static void fail(int value) {
  if (value) throw Thrown(value);
}

__attribute__((noinline)) static void through(int depth, int value) {
  Cleans here;
  if (depth) through(depth - 1, value);
  else fail(value);
  __asm__ volatile("");
}

__attribute__((noinline)) static void again(int value) {
  Cleans here;
  try {
    through(1, value);
  } catch (const Thrown &) {
    throw;
  }
}

// "<values caught> <cleanups> <exceptions still uncaught> <exceptions still alive>"
extern "C" JNIEXPORT jstring JNICALL
Java_dev_apksim_composeapp_UnwindFixture_exceptions(JNIEnv *env, jobject) {
#ifndef __x86_64__
  return env->NewStringUTF("arm64");  // the loader has no _Unwind_Resume there yet
#endif
  int sum = 0;
  cleaned = destroyed = 0;
  for (int i = 1; i <= 100; i++) {
    try {
      if (i % 2) through(2, i);
      else again(i);
    } catch (const Thrown &t) {
      sum += t.value;
    }
  }
  char out[96];
  snprintf(out, sizeof out, "%d %d %u %d", sum, cleaned, __cxa_get_globals()[2], 100 - destroyed);
  return env->NewStringUTF(out);
}
