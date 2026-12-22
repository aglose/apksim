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
// Built five times (build.sh): libonloadgrand.so (-DGRAND), libonloadchild.so (-DCHILD), which needs it,
// libonloadlater1.so and libonloadlater2.so (-DLATER=1, 2), and libonloadparent.so, which needs the child.
#include <dlfcn.h>
#include <jni.h>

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
