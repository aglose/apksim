// Part of libunwindfixture.so: the unwinder of Android's libc itself, as a library built without one uses it: a walk of the
// stack, and exceptions of its own that run the cleanups on their way, one of which raises another. NativeLoaderTest runs it.
#include <dlfcn.h>
#include <jni.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <unwind.h>

#ifdef __x86_64__
static int cleaned;
static jmp_buf out, caught;
static struct _Unwind_Exception forced, nested;

// A C function with a cleanup, whose personality is the compiler's and asks Android's libc about the frame, on the way of a
// C++ exception, whose unwinder is another (unwindfixture.cpp).
static int passed;
static void pass(int *value) { passed += *value; }
int through_c(void (*fn)(int), int value) {
  int one __attribute__((cleanup(pass))) = 1;
  fn(value);
  return passed;
}

static void clean(int *value) { cleaned = cleaned * 10 + *value; }

static _Unwind_Reason_Code until_outer(int version, _Unwind_Action actions, _Unwind_Exception_Class kind, struct _Unwind_Exception *exception,
                                       struct _Unwind_Context *context, void *frame) {
  if (_Unwind_GetCFA(context) > (uintptr_t)frame) longjmp(out, 1);
  return _URC_NO_REASON;
}
static _Unwind_Reason_Code at_once(int version, _Unwind_Action actions, _Unwind_Exception_Class kind, struct _Unwind_Exception *exception,
                                   struct _Unwind_Context *context, void *arg) {
  longjmp(caught, 1);
}
// Raises and catches another, of which the first must not be lost track.
static void clean_with_another(int *value) {
  if (!setjmp(caught)) _Unwind_ForcedUnwind(&nested, at_once, NULL);
  clean(value);
}
__attribute__((noinline)) static void inner(void *frame) {
  int value __attribute__((cleanup(clean_with_another))) = 1;
  _Unwind_ForcedUnwind(&forced, until_outer, frame);
  cleaned = 9;  // it returned
}
__attribute__((noinline)) static void middle(void *frame) {
  int value __attribute__((cleanup(clean))) = 2;
  inner(frame);
}

typedef struct { int frames, here; } Walk;
static _Unwind_Reason_Code step(struct _Unwind_Context *context, void *arg);
__attribute__((noinline)) static void walk(Walk *w) {
  _Unwind_Backtrace(step, w);
  __asm__ volatile("");  // not a tail call
}
static _Unwind_Reason_Code step(struct _Unwind_Context *context, void *arg) {
  Walk *w = arg;
  void *at = (void *)_Unwind_GetIP(context);
  w->frames++;
  if (_Unwind_FindEnclosingFunction(at) == (void *)walk) w->here = 1;
  return _URC_NO_REASON;
}
#endif

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_UnwindFixture_unwinder(JNIEnv *env, jobject self) {
  char text[100] = "arm64";
#ifdef __x86_64__
  Walk w = {0, 0};
  walk(&w);
  // Loaded after the walk, unless another test has had it: its functions are known too.
  void *later = dlsym(dlopen("libcodefixture.so", RTLD_NOW), "Java_dev_apksim_composeapp_CodeFixture_check");
  int knows = later && _Unwind_FindEnclosingFunction((char *)later + 1) == later;
  cleaned = 0;
  if (!setjmp(out)) middle(__builtin_frame_address(0));
  struct _Unwind_Exception unheard = {.exception_class = 1};  // with no handler for it on the stack
  int end = _Unwind_RaiseException(&unheard);
  _Unwind_DeleteException(&unheard);
  snprintf(text, sizeof text, "%s, cleaned %d, raised %d", !w.here ? "lost" : !knows ? "a later library lost" : w.frames > 1 ? "walked" : "one frame", cleaned, end);
#endif
  return (*env)->NewStringUTF(env, text);
}
