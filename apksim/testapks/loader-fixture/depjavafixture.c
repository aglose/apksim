// A library whose DT_NEEDED dependencies export JNI Java_* functions (and are never passed to System.loadLibrary
// themselves): on ART, FindNativeMethod resolves native methods via dlsym(handle, sym) on each library loaded in the
// class loader, and bionic's dlsym searches the library's transitive DT_NEEDED local group breadth first.
// Built six times (build.sh):
// - libdepjavagrand.so (-DGRAND), libdepjavachild.so (-DCHILD, needs grand), libdepjavaparent.so (needs child)
// - libdepjavaother.so (-DOTHER): unrelated library also exporting depjava_grand_helper (999) so dlsym(parent) must
//   search parent's local group instead of falling back to newest-first global search
// - libdepjavareg.so (-DREG) and libdepjavareguser.so (-DREGUSER, needs reg): verifies loading a dependent library does
//   not re-bind an already-loaded dependency's Java_* export over a RegisterNatives binding from its JNI_OnLoad.
#include <dlfcn.h>
#include <jni.h>
#include <stdarg.h>

#if defined(GRAND)
int depjava_grand_helper(void) { return 30; }

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_grandValue(JNIEnv *env, jclass c) {
  return depjava_grand_helper();
}
#elif defined(CHILD)
int depjava_grand_helper(void);

int depjava_child_helper(void) { return depjava_grand_helper() - 10; }

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_childValue(JNIEnv *env, jclass c) {
  return depjava_child_helper();
}

// Also exported by parent: parent's export must win in parent's local group (breadth-first order).
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_shadowedValue(JNIEnv *env, jclass c) {
  return 2;
}

// Runs when only libdepjavaparent.so is passed to System.loadLibrary: that one has none, and ART finds this (onloaddepsfixture.c).
JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/composeapp/DepJavaFixture");
  if (!c) return JNI_ERR;
  jfieldID f = (*env)->GetStaticFieldID(env, c, "childOnLoadRan", "Z");
  if (!f) return JNI_ERR;
  (*env)->SetStaticBooleanField(env, c, f, JNI_TRUE);
  return JNI_VERSION_1_6;
}
#elif defined(OTHER)
// Loaded after libdepjavaparent.so without any DT_NEEDED relation: global search finds this first (newest-first),
// while dlsym(handle_of_parent, "depjava_grand_helper") must still find libdepjavagrand.so's 30.
int depjava_grand_helper(void) { return 999; }
#elif defined(REG)
int depjava_reg_helper(void) { return 200; }

// Exported Java_* symbol overridden by RegisterNatives in JNI_OnLoad.
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_registeredOverride(JNIEnv *env, jclass c) {
  return 100;
}

static jint registered_impl(JNIEnv *env, jclass c) {
  return 200;
}

// Registered on a fresh class in JNI_OnLoad and ending in a tail call to System.load/loadLibrary.
static void registered_tail_load(JNIEnv *env, jclass c, jstring name, jboolean path) {
  jclass cls = (*env)->FindClass(env, "java/lang/System");
  if (!cls) return;
  jmethodID m = (*env)->GetStaticMethodID(env, cls, path ? "load" : "loadLibrary", "(Ljava/lang/String;)V");
  if (!m) return;
  (*env)->CallStaticVoidMethod(env, cls, m, name);
}

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/composeapp/DepJavaFixture");
  if (!c) return JNI_ERR;
  static const JNINativeMethod m = { "registeredOverride", "()I", (void *)registered_impl };
  if ((*env)->RegisterNatives(env, c, &m, 1) != 0) return JNI_ERR;
  jclass fresh = (*env)->FindClass(env, "dev/apksim/composeapp/DepJavaFreshTail");
  if (!fresh) return JNI_ERR;
  static const JNINativeMethod tail = { "tailLoad", "(Ljava/lang/String;Z)V", (void *)registered_tail_load };
  if ((*env)->RegisterNatives(env, fresh, &tail, 1) != 0) return JNI_ERR;
  return JNI_VERSION_1_6;
}
#elif defined(REGUSER)
int depjava_reg_helper(void);

// Its own, so that loading this library does not run libdepjavareg.so's again (onloaddepsfixture.c), which would put
// back a binding the load had overwritten.
JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) { return JNI_VERSION_1_6; }

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_regUserValue(JNIEnv *env, jclass c) {
  return depjava_reg_helper() + 1;
}
#else
int depjava_child_helper(void);

static void load_v(JNIEnv *env, jclass cls, jmethodID method, ...) {
  va_list ap;
  va_start(ap, method);
  (*env)->CallStaticVoidMethodV(env, cls, method, ap);
  va_end(ap);
}

static void runtime_v(JNIEnv *env, jobject rt, jmethodID method, ...) {
  va_list ap;
  va_start(ap, method);
  (*env)->CallVoidMethodV(env, rt, method, ap);
  va_end(ap);
}

static jstring map_v(JNIEnv *env, jclass cls, jmethodID method, ...) {
  va_list ap;
  va_start(ap, method);
  jstring result = (*env)->CallStaticObjectMethodV(env, cls, method, ap);
  va_end(ap);
  return result;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_DepJavaFixture_mapped(JNIEnv *env, jclass c, jstring name, jint form) {
  jclass cls = (*env)->FindClass(env, "java/lang/System");
  if (!cls) return NULL;
  jmethodID m = (*env)->GetStaticMethodID(env, cls, "mapLibraryName", "(Ljava/lang/String;)Ljava/lang/String;");
  if (!m) return NULL;
  jvalue arg = {.l = name};
  if (form == 0) return (*env)->CallStaticObjectMethod(env, cls, m, name);
  if (form == 1) return map_v(env, cls, m, name);
  return (*env)->CallStaticObjectMethodA(env, cls, m, &arg);
}

// Repeat the caller's load using each JNI calling convention. On Android all three are no-ops.
JNIEXPORT void JNICALL Java_dev_apksim_composeapp_DepJavaFixture_reload(JNIEnv *env, jclass c, jstring name, jboolean path) {
  jclass cls = (*env)->FindClass(env, "java/lang/System");
  if (!cls) return;
  jmethodID m = (*env)->GetStaticMethodID(env, cls, path ? "load" : "loadLibrary", "(Ljava/lang/String;)V");
  if (!m) return;
  jvalue arg = {.l = name};
  (*env)->CallStaticVoidMethod(env, cls, m, name);
  if (!(*env)->ExceptionCheck(env)) load_v(env, cls, m, name);
  if (!(*env)->ExceptionCheck(env)) (*env)->CallStaticVoidMethodA(env, cls, m, &arg);
  if ((*env)->ExceptionCheck(env)) return;
  cls = (*env)->FindClass(env, "java/lang/Runtime");
  if (!cls) return;
  jmethodID get = (*env)->GetStaticMethodID(env, cls, "getRuntime", "()Ljava/lang/Runtime;");
  if (!get) return;
  jobject rt = (*env)->CallStaticObjectMethod(env, cls, get);
  if (!rt) return;
  m = (*env)->GetMethodID(env, cls, path ? "load" : "loadLibrary", "(Ljava/lang/String;)V");
  if (!m) return;
  (*env)->CallVoidMethod(env, rt, m, name);
  if (!(*env)->ExceptionCheck(env)) runtime_v(env, rt, m, name);
  if (!(*env)->ExceptionCheck(env)) (*env)->CallVoidMethodA(env, rt, m, &arg);
  if (!(*env)->ExceptionCheck(env)) (*env)->CallNonvirtualVoidMethod(env, rt, cls, m, name);
  if (!(*env)->ExceptionCheck(env)) (*env)->CallNonvirtualVoidMethodA(env, rt, cls, m, &arg);
}

// End directly in the JNI load call so clang -O2 compiles it as a tail call (br on arm64, jmpq on x86_64).
JNIEXPORT void JNICALL Java_dev_apksim_composeapp_DepJavaFixture_tailLoad(JNIEnv *env, jclass c, jstring name, jboolean path) {
  jclass cls = (*env)->FindClass(env, "java/lang/System");
  if (!cls) return;
  jmethodID m = (*env)->GetStaticMethodID(env, cls, path ? "load" : "loadLibrary", "(Ljava/lang/String;)V");
  if (!m) return;
  (*env)->CallStaticVoidMethod(env, cls, m, name);
}

JNIEXPORT void JNICALL Java_dev_apksim_composeapp_DepJavaFixture_tailRuntimeLoad(JNIEnv *env, jclass c, jstring name, jboolean path) {
  jclass cls = (*env)->FindClass(env, "java/lang/Runtime");
  if (!cls) return;
  jmethodID get = (*env)->GetStaticMethodID(env, cls, "getRuntime", "()Ljava/lang/Runtime;");
  if (!get) return;
  jobject rt = (*env)->CallStaticObjectMethod(env, cls, get);
  if (!rt) return;
  jmethodID m = (*env)->GetMethodID(env, cls, path ? "load" : "loadLibrary", "(Ljava/lang/String;)V");
  if (!m) return;
  (*env)->CallVoidMethod(env, rt, m, name);
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_parentValue(JNIEnv *env, jclass c) {
  return depjava_child_helper() - 10;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_shadowedValue(JNIEnv *env, jclass c) {
  return 1;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_DepJavaFixture_dlsymHandleDep(JNIEnv *env, jclass c) {
  void *h = dlopen("libdepjavaparent.so", RTLD_NOW | RTLD_NOLOAD);
  if (!h) return -1;
  int (*fn)(void) = (int (*)(void))dlsym(h, "depjava_grand_helper");
  return fn ? fn() : -2;
}
#endif
