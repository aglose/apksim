// Whose JNI_OnLoad runs when a library that has none is loaded (issue 1135). ART looks for JNI_OnLoad with dlsym on the
// library's handle, and bionic's dlsym goes through the library and then the ones it needs, breadth first. So the first
// one found there runs, once for each library that Java loads. A Swift app's Java loads only its own library, and the
// Skip bridge it needs has the JNI_OnLoad. Built five times (build.sh), with -DNAME where the library has a JNI_OnLoad,
// which tells OnLoadDepsFixture its name:
// - libonloaddepnear.so, libonloaddepdeep.so (NAME)
// - libonloaddepmid.so: needs deep
// - libonloaddeproot.so: needs mid, then near. Breadth first that is near's, depth first it would be deep's
// - libonloaddepown.so (NAME): needs near, whose JNI_OnLoad must not run for it
#include <jni.h>

#ifdef NAME
JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/composeapp/OnLoadDepsFixture");
  jmethodID ran = c ? (*env)->GetStaticMethodID(env, c, "ran", "(Ljava/lang/String;)V") : NULL;
  if (!ran) return JNI_ERR;
  (*env)->CallStaticVoidMethod(env, c, ran, (*env)->NewStringUTF(env, NAME));
  return JNI_VERSION_1_6;
}
#else
int onloaddeps_none(void) { return 0; }
#endif
