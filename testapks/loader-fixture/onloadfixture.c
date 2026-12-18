// A library loaded first as another's DT_NEEDED, then by the app itself (System.loadLibrary or System.load): ART runs
// its JNI_OnLoad at that second load, as the linker never does. fbjni under React Native's SoLoader is loaded that way
// (libreactnative.so needs libfbjni.so, then HybridData loads fbjni), and registers its natives in JNI_OnLoad.
// Both define onload_interposed: the parent's forwards to the child's with dlsym(RTLD_NEXT) (issue 875), which
// bionic finds in the caller's dependencies and apksim once answered with the parent's own definition.
// Built twice (build.sh): libonloadchild.so (-DCHILD), and libonloadparent.so, which needs it.
#include <dlfcn.h>
#include <jni.h>

#ifdef CHILD
int onload_child_value(void) { return 42; }
int onload_interposed(void) { return 7; }

static jint child_value(JNIEnv *env, jclass c) { return onload_child_value(); }

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/composeapp/OnLoadFixture");
  if (!c) return JNI_ERR;
  JNINativeMethod m = {"childValue", "()I", (void *)child_value};
  if ((*env)->RegisterNatives(env, c, &m, 1) != 0) return JNI_ERR;
  return JNI_VERSION_1_6;
}
#else
int onload_child_value(void);

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_parentValue(JNIEnv *env, jclass c) {
  return onload_child_value() + 1;
}

int onload_interposed(void) {
  int (*next)(void) = (int (*)(void))dlsym(RTLD_NEXT, "onload_interposed");
  if (!next) return -2;
  if (next == onload_interposed) return -1;  // calling it would recurse until the stack overflowed
  return next() + 100;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_OnLoadFixture_rtldNext(JNIEnv *env, jclass c) { return onload_interposed(); }
#endif
