// Which vsyncs a native thread's AChoreographer callbacks run at, on displays of several rates (scripts/choreographer-check.sh):
// native/alooper.c itself, with a clock that moves only when told to and a Java side that answers as
// dev.apksim.NativeVsync does. No JVM and no waiting, so a busy machine changes nothing.
#include <jni.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static int64_t fake_now = 1000000000000;
static int fake_gettime(clockid_t id, struct timespec *t) {
  *t = (struct timespec){fake_now / 1000000000, fake_now % 1000000000};
  return 0;
}
#define clock_gettime fake_gettime
#ifdef __APPLE__
#define clock_gettime_nsec_np(id) ((uint64_t)fake_now)
#endif
#include "alooper.c"

// ---------------------------------------------------------------- NativeVsync's answers
static int64_t display_period, anchor = 1000000123456;  // the followed display's; a period of 0 is no display
static int cap = 120, hosted = 0;
static int64_t java_next(void) {
  if (display_period && cap >= 120) return fake_now + ((anchor - fake_now) % display_period + display_period) % display_period;
  return anchor + ((fake_now - anchor) * cap / 1000000000 + 1) * 1000000000 / cap;
}
static jlong JNICALL call_long(JNIEnv *e, jclass c, jmethodID m, const jvalue *a) {
  const char *name = (const char *)m;
  if (!strcmp(name, "nextVsync")) return java_next();
  if (!strcmp(name, "framePeriod")) return 1000000000 / cap;
  if (!strcmp(name, "vsyncStep")) return display_period && cap >= 120 ? display_period : 1000000000 / cap;
  return 1000000000 / 120;
}
static jboolean JNICALL call_boolean(JNIEnv *e, jclass c, jmethodID m, const jvalue *a) { return (jboolean)hosted; }
static jmethodID JNICALL method(JNIEnv *e, jclass c, const char *name, const char *sig) { return (jmethodID)name; }
static jclass JNICALL find_class(JNIEnv *e, const char *name) { return (jclass)name; }
static jobject JNICALL global_ref(JNIEnv *e, jobject o) { return o; }
static jboolean JNICALL no_exception(JNIEnv *e) { return JNI_FALSE; }
static void JNICALL nothing(JNIEnv *e) {}
static jint JNICALL register_natives(JNIEnv *e, jclass c, const JNINativeMethod *m, jint n) { return 0; }
static jint JNICALL java_vm(JNIEnv *e, JavaVM **vm);
static const struct JNINativeInterface_ env_table = {
    .CallStaticLongMethodA = call_long, .CallStaticBooleanMethodA = call_boolean, .GetStaticMethodID = method, .FindClass = find_class,
    .NewGlobalRef = global_ref, .ExceptionCheck = no_exception, .ExceptionClear = nothing, .ExceptionDescribe = nothing,
    .RegisterNatives = register_natives, .GetJavaVM = java_vm};
static JNIEnv the_env = &env_table;
static __thread int is_attached;
static atomic_int attaches, detaches;
static jint JNICALL get_env(JavaVM *v, void **env, jint version) {
  *env = is_attached ? &the_env : NULL;
  return is_attached ? JNI_OK : JNI_EDETACHED;
}
static jint JNICALL attach(JavaVM *v, void **env, void *args) {
  attaches++;
  is_attached = 1;
  *env = &the_env;
  return JNI_OK;
}
static jint JNICALL detach(JavaVM *v) {
  detaches++;
  is_attached = 0;
  return JNI_OK;
}
static const struct JNIInvokeInterface_ vm_table = {.GetEnv = get_env, .AttachCurrentThreadAsDaemon = attach, .DetachCurrentThread = detach};
static JavaVM the_vm = &vm_table;
static jint JNICALL java_vm(JNIEnv *e, JavaVM **v) {
  *v = &the_vm;
  return 0;
}

// ---------------------------------------------------------------- the checks
static int fails;
static void check(int ok, const char *what) {
  printf("%s %s\n", ok ? "ok  " : "FAIL", what);
  fails += !ok;
}

static Looper *looper;
static int ran, astray;
static int64_t vsync_period;  // of the display's, or of the grid
static void on_frame(int64_t time, void *data) {
  int64_t off = ((time - anchor) % vsync_period + vsync_period) % vsync_period;
  if (off > vsync_period / 2) off = vsync_period - off;
  astray += off > 20000;
  ran++;
  frame_post(looper, on_frame, NULL, NULL, 0);
}

// Ten seconds of a thread that asks for its next frame in each one, woken up to 0.6 ms late.
static void paced(int display_hz, int cap_hz, int want) {
  looper = looper_new(0, NULL, &the_env);
  display_period = display_hz ? 1000000000 / display_hz : 0;
  cap = cap_hz;
  vsync_period = display_period && cap >= 120 ? display_period : 1000000000 / cap;
  ran = astray = 0;
  int64_t end = fake_now + 10000000000;
  frame_post(looper, on_frame, NULL, NULL, 0);
  for (unsigned r = 1; fake_now < end; r = r * 1103515245 + 12345) {
    if (looper->vsync_at > fake_now) fake_now = looper->vsync_at;
    fake_now += (r >> 16) % 600000;
    vsync_reached(looper, looper->vsync_at);
  }
  char display[40] = "no display", what[200];
  if (display_hz) snprintf(display, sizeof display, "a %d Hz display", display_hz);
  snprintf(what, sizeof what, "%s, at most %d frames a second: %.1f callbacks a second (%d expected), %d of %d off a vsync", display, cap_hz, ran / 10.0,
           want, astray, ran);
  check(ran >= want * 10 - 12 && ran <= want * 10 + 12 && !astray, what);
}

// An engine's thread that Java has not seen posts to the main thread's choreographer, whose vsyncs Host gives.
static void *posts(void *unused) {
  for (int i = 0; i < 1000; i++) frame_post(looper, on_frame, NULL, NULL, 0);
  return NULL;
}
static void one_attach(void) {
  looper = looper_new(0, NULL, &the_env);
  looper->jlooper = (jobject) "main";
  hosted = 1;
  attaches = detaches = 0;
  pthread_t t;
  pthread_create(&t, NULL, posts, NULL);
  pthread_join(t, NULL);
  char what[200];
  snprintf(what, sizeof what, "1000 posts from a thread Java has not seen: attached %d times, detached %d", (int)attaches, (int)detaches);
  check(attaches == 1 && detaches == 1, what);
}

int main(void) {
  is_attached = 1;
  alooper_init(&the_env);
  paced(0, 120, 120);
  paced(120, 120, 120);
  paced(60, 120, 60);
  paced(75, 120, 75);
  paced(144, 120, 120);
  paced(240, 120, 120);
  paced(0, 60, 60);
  paced(144, 60, 60);
  one_attach();
  return fails != 0;
}
