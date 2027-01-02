// A library loaded first as another's DT_NEEDED, then by the app itself (System.loadLibrary or System.load): ART runs
// its JNI_OnLoad at that second load, as the linker never does. fbjni under React Native's SoLoader is loaded that way
// (libreactnative.so needs libfbjni.so, then HybridData loads fbjni), and registers its natives in JNI_OnLoad.
// dlsym(RTLD_NEXT) from the parent (issue 875; apksim once answered with the caller's own definition). Bionic searches
// the RTLD_GLOBAL libraries loaded after the caller, then the caller's local group (its dependencies, breadth first):
// - onload_interposed: the parent's forwards to the child's, its dependency (107);
// - onload_deep: to the grandchild's, a dependency of the child only (213);
// - onload_later: to libonloadlater1.so's, which the parent opens RTLD_GLOBAL after it loaded, then libonloadlater2.so
//   (also defining it): the first loaded after the caller wins, ahead of the child's own definition (301);
// - onload_chain: a chain of interposers, parent to child to grandchild, each forwarding with RTLD_NEXT (123). The
//   child's must reach the grandchild's, never the parent's, which needs the child (that would loop forever).
// The parent has a JNI_OnLoad too, as libreactnative.so has: without one the child's would run at the parent's load
// (onloaddepsfixture.c), and childValue would be registered whether or not the child's own load ran it.
// Built five times (build.sh): libonloadgrand.so (-DGRAND), libonloadchild.so (-DCHILD), which needs it,
// libonloadlater1.so and libonloadlater2.so (-DLATER=1, 2), and libonloadparent.so, which needs the child.
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>

// Each forwarding definition counts how deep it is, so a lookup that loops fails the test instead of the stack.
static __thread int chain_depth __attribute__((unused));

#if defined(GRAND)
int onload_deep(void) { return 13; }
int onload_chain(void) { return 3; }
#elif defined(LATER)
int onload_later(void) { return LATER; }
#elif defined(CHILD)
int onload_child_value(void) { return 42; }
int onload_interposed(void) { return 7; }
int onload_later(void) { return 9; }

int onload_chain(void) {
  int (*next)(void) = (int (*)(void))dlsym(RTLD_NEXT, "onload_chain");
  if (!next) return -2;
  if (next == onload_chain) return -1;
  if (++chain_depth > 8) return -4;  // the next definition called back into this one: a loop
  int r = next();
  chain_depth--;
  return r < 0 ? r : r + 20;
}

static jint child_value(JNIEnv *env, jclass c) { return onload_child_value(); }

// FindClass from a native method, after JNI_OnLoad returned (issue 1131): the loader of the method's class is asked, and
// the class is not initialized.
JNIEXPORT jclass JNICALL Java_dev_apksim_composeapp_OnLoadFixture_findClass(JNIEnv *env, jclass c, jstring name) {
  char buf[256];
  jsize n = (*env)->GetStringUTFLength(env, name);
  if (n >= (jsize)sizeof buf) return NULL;
  (*env)->GetStringUTFRegion(env, name, 0, (*env)->GetStringLength(env, name), buf);
  buf[n] = 0;
  return (*env)->FindClass(env, buf);
}

// The same from a thread of the library's own, where no Java method is running.
struct attached { JavaVM *vm; char name[256]; int found; };

static void *attached_main(void *p) {
  struct attached *a = p;
  JNIEnv *env;
  if ((*a->vm)->AttachCurrentThread(a->vm, &env, NULL) != JNI_OK) return NULL;
  a->found = (*env)->FindClass(env, a->name) != NULL;
  (*env)->ExceptionClear(env);
  (*a->vm)->DetachCurrentThread(a->vm);
  return NULL;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_composeapp_OnLoadFixture_findClassOnNativeThread(JNIEnv *env, jclass c, jstring name) {
  struct attached a = {0};
  pthread_t t;
  jsize n = (*env)->GetStringUTFLength(env, name);
  if (n >= (jsize)sizeof a.name || (*env)->GetJavaVM(env, &a.vm) != JNI_OK) return JNI_FALSE;
  (*env)->GetStringUTFRegion(env, name, 0, (*env)->GetStringLength(env, name), a.name);
  if (pthread_create(&t, NULL, attached_main, &a)) return JNI_FALSE;
  pthread_join(t, NULL);
  return a.found ? JNI_TRUE : JNI_FALSE;
}

// NewObjectArray of a class nothing has initialized, which must not initialize it either.
JNIEXPORT jobjectArray JNICALL Java_dev_apksim_composeapp_OnLoadFixture_newArray(JNIEnv *env, jclass c, jclass of, jint n, jobject initial) {
  return (*env)->NewObjectArray(env, n, of, initial);
}

static __thread const struct JNINativeInterface *fwd_orig;
static __thread struct JNINativeInterface *fwd_hooked;
static __thread int fwd_variadic_calls;
static __thread int fwd_object_array_calls;
static __thread int fwd_void_array_calls;

static jobject JNICALL fwd_call_static_object(JNIEnv *env, jclass cls, jmethodID mid, ...) {
  fwd_variadic_calls++;
  return NULL;
}

static jobject JNICALL fwd_call_static_object_v(JNIEnv *env, jclass cls, jmethodID mid, va_list args) {
  fwd_variadic_calls++;
  return NULL;
}

static jobject JNICALL fwd_call_static_object_a(JNIEnv *env, jclass cls, jmethodID mid, const jvalue *args) {
  fwd_object_array_calls++;
  const struct JNINativeInterface *orig = fwd_orig;
  *env = orig;
  jobject r = orig->CallStaticObjectMethodA(env, cls, mid, args);
  *env = fwd_hooked;
  return r;
}

static void JNICALL fwd_call_static_void(JNIEnv *env, jclass cls, jmethodID mid, ...) {
  fwd_variadic_calls++;
}

static void JNICALL fwd_call_static_void_v(JNIEnv *env, jclass cls, jmethodID mid, va_list args) {
  fwd_variadic_calls++;
}

static void JNICALL fwd_call_static_void_a(JNIEnv *env, jclass cls, jmethodID mid, const jvalue *args) {
  fwd_void_array_calls++;
  const struct JNINativeInterface *orig = fwd_orig;
  *env = orig;
  orig->CallStaticVoidMethodA(env, cls, mid, args);
  *env = fwd_hooked;
}

// An ELF library wrapping JNIEnv->functions with an Android-compiled forwarding table: FindClass, NewObjectArray,
// RegisterNatives (which asks Java for the class's @CriticalNative methods) and ATrace_* must call CallStatic*MethodA rather than variadic CallStatic*Method (whose ABI differs on macOS arm64).
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_forwardedJniCalls(
    JNIEnv *env, jclass c, jobject initial) {
  void *android = dlopen("libandroid.so", RTLD_LAZY);
  void *scope = android ? android : RTLD_DEFAULT;
  void (*atrace_begin)(const char *) = (void (*)(const char *))dlsym(scope, "ATrace_beginSection");
  void (*atrace_end)(void) = (void (*)(void))dlsym(scope, "ATrace_endSection");
  void (*atrace_async_begin)(const char *, int32_t) =
      (void (*)(const char *, int32_t))dlsym(scope, "ATrace_beginAsyncSection");
  void (*atrace_async_end)(const char *, int32_t) =
      (void (*)(const char *, int32_t))dlsym(scope, "ATrace_endAsyncSection");
  void (*atrace_counter)(const char *, int64_t) =
      (void (*)(const char *, int64_t))dlsym(scope, "ATrace_setCounter");
  if (!atrace_begin || !atrace_end) {
    if (android) dlclose(android);
    return -6;
  }

  const struct JNINativeInterface *orig = *env;
  struct JNINativeInterface hooked = *orig;
  hooked.CallStaticObjectMethod = fwd_call_static_object;
  hooked.CallStaticObjectMethodV = fwd_call_static_object_v;
  hooked.CallStaticObjectMethodA = fwd_call_static_object_a;
  hooked.CallStaticVoidMethod = fwd_call_static_void;
  hooked.CallStaticVoidMethodV = fwd_call_static_void_v;
  hooked.CallStaticVoidMethodA = fwd_call_static_void_a;
  fwd_orig = orig;
  fwd_hooked = &hooked;
  fwd_variadic_calls = 0;
  fwd_object_array_calls = 0;
  fwd_void_array_calls = 0;
  *env = &hooked;

  jclass found = (*env)->FindClass(env, "dev/apksim/composeapp/OnLoadFixture");
  jobjectArray arr = found ? (*env)->NewObjectArray(env, 2, found, initial) : NULL;
  JNINativeMethod again = {"childValue", "()I", (void *)child_value};
  jint registered = found ? (*env)->RegisterNatives(env, found, &again, 1) : JNI_ERR;
  atrace_begin("fwd-section");
  atrace_end();
  if (atrace_async_begin) atrace_async_begin("fwd-async", 1);
  if (atrace_async_end) atrace_async_end("fwd-async", 1);
  if (atrace_counter) atrace_counter("fwd-counter", 42);

  *env = orig;
  fwd_orig = NULL;
  fwd_hooked = NULL;
  if (android) dlclose(android);
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    return -1;
  }
  if (fwd_variadic_calls != 0) return -2;
  if (!found || !arr) return -3;
  if (registered != JNI_OK) return -7;
  if ((*env)->GetArrayLength(env, arr) != 2) return -4;
  jobject e0 = (*env)->GetObjectArrayElement(env, arr, 0);
  jobject e1 = (*env)->GetObjectArrayElement(env, arr, 1);
  if (!(*env)->IsSameObject(env, e0, initial) || !(*env)->IsSameObject(env, e1, initial)) return -5;
  return fwd_object_array_calls * 100 + fwd_void_array_calls;
}

static jint late_value(JNIEnv *env, jobject o) { return 77; }

// What React Native's libreactnativejni_common_so does while NativeMap's initializer runs: it finds a subclass, then
// (betweenLookups stands for the time that takes) registers the natives of a subclass of that one.
JNIEXPORT void JNICALL Java_dev_apksim_composeapp_OnLoadFixture_registerLate(JNIEnv *env, jclass c) {
  if (!(*env)->FindClass(env, "dev/apksim/composeapp/LateMiddle")) return;
  jmethodID between = (*env)->GetStaticMethodID(env, c, "betweenLookups", "()V");
  if (!between) return;
  (*env)->CallStaticVoidMethod(env, c, between);
  jclass leaf = (*env)->ExceptionCheck(env) ? NULL : (*env)->FindClass(env, "dev/apksim/composeapp/LateLeaf");
  JNINativeMethod m = {"value", "()I", (void *)late_value};
  if (leaf) (*env)->RegisterNatives(env, leaf, &m, 1);
}

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  // Resolving a class during JNI registration must not run its static initializer.
  if (!(*env)->FindClass(env, "dev/apksim/composeapp/OnLoadProbe")) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/composeapp/OnLoadFixture");
  if (!c) return JNI_ERR;
  JNINativeMethod m = {"childValue", "()I", (void *)child_value};
  if ((*env)->RegisterNatives(env, c, &m, 1) != 0) return JNI_ERR;
  return JNI_VERSION_1_6;
}
#else
int onload_child_value(void);

// Registers nothing: childValue is the child's to register.
JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) { return JNI_VERSION_1_6; }

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_parentValue(JNIEnv *env, jclass c) {
  return onload_child_value() + 1;
}

int onload_interposed(void) {
  int (*next)(void) = (int (*)(void))dlsym(RTLD_NEXT, "onload_interposed");
  if (!next) return -2;
  if (next == onload_interposed) return -1;  // calling it would recurse until the stack overflowed
  return next() + 100;
}

int onload_deep(void) {
  int (*next)(void) = (int (*)(void))dlsym(RTLD_NEXT, "onload_deep");
  if (!next) return -2;
  if (next == onload_deep) return -1;
  return next() + 200;
}

int onload_later(void) {
  int (*next)(void) = (int (*)(void))dlsym(RTLD_NEXT, "onload_later");
  if (!next) return -2;
  if (next == onload_later) return -1;
  return next() + 300;
}

int onload_chain(void) {
  int (*next)(void) = (int (*)(void))dlsym(RTLD_NEXT, "onload_chain");
  if (!next) return -2;
  if (next == onload_chain) return -1;
  if (++chain_depth > 8) return -4;
  int r = next();
  chain_depth--;
  return r < 0 ? r : r + 100;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_rtldNext(JNIEnv *env, jclass c) { return onload_interposed(); }

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_rtldNextChain(JNIEnv *env, jclass c) {
  int r = onload_chain();
  chain_depth = 0;
  return r;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_rtldNextDeep(JNIEnv *env, jclass c) { return onload_deep(); }

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_rtldNextLater(JNIEnv *env, jclass c) {
  if (!dlopen("libonloadlater1.so", RTLD_NOW | RTLD_GLOBAL) || !dlopen("libonloadlater2.so", RTLD_NOW | RTLD_GLOBAL)) return -3;
  return onload_later();
}
#endif
