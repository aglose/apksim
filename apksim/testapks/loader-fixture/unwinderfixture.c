// Part of libunwindfixture.so: the unwinder of Android's libc itself, as a library built without one uses it: a walk of the
// stack, and exceptions of its own that run the cleanups on their way, one of which raises another. NativeLoaderTest runs it.
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <unistd.h>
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

// A signal handler that asks the unwinder, as a profiler's does. By the kernel's own calls, as Go sets its handlers: one set
// with sigaction never runs in apksim.
enum { SIGNAL = 16 };  // SIGSTKFLT, which nobody else uses
static _Atomic int handled, sending, stage;  // stage: 1 once it is over, 2 if it went wrong
static char *_Atomic copies;
static long kernel(long n, long a, long b, long c, long d) {
  long r;
  register long r10 __asm__("r10") = d;
  __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10) : "rcx", "r11", "memory");
  return r;
}
__asm__(".text\n.type handler_done, @function\nhandler_done:\n  mov $15, %eax\n  syscall\n.size handler_done, .-handler_done\n");
extern void handler_done(void) __attribute__((visibility("hidden")));
static void on_signal(int signal) {
  _Unwind_FindEnclosingFunction((char *)walk + 1);
  atomic_fetch_add(&handled, 1);
}
static void *send(void *thread) {
  while (!atomic_load(&stage))
    if (atomic_load(&sending)) kernel(SYS_tgkill, getpid(), (long)thread, SIGNAL, 0);
  return NULL;
}
// After each library loaded, the first call is the one that takes the unwinder's lock.
static void *asks(void *arg) {
  pthread_t sender;
  pthread_create(&sender, NULL, send, (void *)(long)gettid());
  char path[512];
  for (int i = 0; i < 20; i++) {
    snprintf(path, sizeof path, "%s/libcopy%d.so", atomic_load(&copies), i);
    if (!dlopen(path, RTLD_NOW)) {
      atomic_store(&stage, 2);
      break;
    }
    int before = atomic_load(&handled);
    atomic_store(&sending, 1);
    _Unwind_FindEnclosingFunction((char *)walk + 1);
    while (atomic_load(&handled) == before) {}
    atomic_store(&sending, 0);
  }
  int going = 0;
  atomic_compare_exchange_strong(&stage, &going, 1);
  pthread_join(sender, NULL);
  return NULL;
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

// "handled" when a handler asked the unwinder during the first walk after each of the libraries [dir]/libcopy0.so to 19 was loaded.
JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_UnwindFixture_handler(JNIEnv *env, jobject self, jstring dir) {
  const char *text = "arm64";
#ifdef __x86_64__
  const char *path = (*env)->GetStringUTFChars(env, dir, NULL);
  atomic_store(&copies, (char *)path);
  _Unwind_FindEnclosingFunction((char *)walk + 1);  // libgcc sorts a library's functions once, with a lock of its own
  struct { void (*handler)(int); unsigned long flags; void (*restorer)(void); unsigned long mask; } mine = {on_signal, 0x04000000, handler_done, 0}, old;
  if (kernel(SYS_rt_sigaction, SIGNAL, (long)&mine, (long)&old, 8)) return (*env)->NewStringUTF(env, "no handler");
  pthread_t thread;
  pthread_create(&thread, NULL, asks, NULL);
  for (int i = 0; i < 1000 && !atomic_load(&stage); i++) usleep(10000);
  int end = atomic_load(&stage);
  if (!end) {
    atomic_store(&stage, 2);  // for the sender; what the thread that hangs uses is left to it
    return (*env)->NewStringUTF(env, "hung");
  }
  pthread_join(thread, NULL);
  kernel(SYS_rt_sigaction, SIGNAL, (long)&old, 0, 8);
  (*env)->ReleaseStringUTFChars(env, dir, path);
  text = end == 1 ? "handled" : "a copy was not loaded";
#endif
  return (*env)->NewStringUTF(env, text);
}
