// What becomes of a load whose JNI_OnLoad does not return a JNI version: ART throws UnsatisfiedLinkError, in place of any
// exception the function left, and again at every later load without running it again (JavaVMExt::LoadNativeLibrary). An
// exception left with a good version reaches the caller, and the library is loaded. Built four times (build.sh):
// libonloadresulterr.so (JNI_ERR), libonloadresultversion.so (JNI_VERSION_1_1, which ART does not take),
// libonloadresultthrows.so (throws and returns JNI_ERR) and libonloadresultpending.so (throws and returns 1.6).
#include <jni.h>

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/composeapp/OnLoadResultFixture");
  jmethodID ran = c ? (*env)->GetStaticMethodID(env, c, "ran", "()V") : NULL;
  if (!ran) return JNI_ERR;
  (*env)->CallStaticVoidMethod(env, c, ran);
#ifdef THROWS
  (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalStateException"), "from JNI_OnLoad");
#endif
  return RESULT;
}
