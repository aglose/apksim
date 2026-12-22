// A library whose DT_NEEDED dependencies export JNI Java_* functions (and are never passed to System.loadLibrary
// themselves): on ART, FindNativeMethod resolves native methods via dlsym(handle, sym) on each library loaded in the
// class loader, and bionic's dlsym searches the library's transitive DT_NEEDED local group breadth first.
// Built three times (build.sh): libdepjavagrand.so (-DGRAND), libdepjavachild.so (-DCHILD, needs grand), and
// libdepjavaparent.so (needs child).
#include <dlfcn.h>
#include <jni.h>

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

// Must NOT run when only libdepjavaparent.so is passed to System.loadLibrary (matching ART).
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
#else
int depjava_child_helper(void);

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
