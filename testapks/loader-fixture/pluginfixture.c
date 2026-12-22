// The :plugin module's native libraries (testapks/composeapp/plugin), which DexLoadingTest's loaded code loads from its
// own class loader's library path: libpluginfixture.so, and (PART) the library it needs, which has the name of one of
// the test app's own on purpose (libonloadgrand.so): a loader's libraries need each other, not the app's of that name.
#include <jni.h>

#ifdef PART
int plugin_part(void) { return 40; }

JNIEXPORT jint JNICALL Java_dev_apksim_plugin_PluginNative_depAnswer(JNIEnv *env, jclass c) { return plugin_part(); }
#else
int plugin_part(void);

static int loads;

JNIEXPORT jint JNICALL Java_dev_apksim_plugin_PluginNative_answer(JNIEnv *env, jclass c) { return plugin_part() + 2; }

JNIEXPORT jint JNICALL Java_dev_apksim_plugin_PluginNative_loads(JNIEnv *env, jclass c) { return loads; }

static jint registered(JNIEnv *env, jclass c, jint n) { return n * 2; }

// As most JNI libraries start: a class of the loader that loads the library, found by name, and its natives registered.
JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  loads++;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/plugin/PluginNative");
  if (!c) return JNI_ERR;
  JNINativeMethod m = {"registered", "(I)I", (void *)registered};
  return (*env)->RegisterNatives(env, c, &m, 1) == JNI_OK ? JNI_VERSION_1_6 : JNI_ERR;
}
#endif
