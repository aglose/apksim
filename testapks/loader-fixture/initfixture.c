// Static initializers and a constructor that the DEX file declares native (translator-fixture/no-code/init/NativeInit.java).
#include <jni.h>

static void ran(JNIEnv *env, jclass c) { (*env)->SetStaticIntField(env, c, (*env)->GetStaticFieldID(env, c, "ran", "I"), 1); }

static void face(JNIEnv *env, jclass c) {
  (*env)->SetStaticObjectField(env, c, (*env)->GetStaticFieldID(env, c, "HELD", "Ljava/lang/Object;"), (*env)->NewStringUTF(env, "face"));
}

JNIEXPORT void JNICALL Java_fixture_NativeInit_00024Exported__0003cclinit_0003e(JNIEnv *env, jclass c) { ran(env, c); }

JNIEXPORT void JNICALL Java_fixture_NativeInit_00024Made__0003cinit_0003e(JNIEnv *env, jobject o, jint n) {
  (*env)->SetIntField(env, o, (*env)->GetFieldID(env, (*env)->GetObjectClass(env, o), "made", "I"), n);
}

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  JNINativeMethod init[] = {{"<clinit>", "()V", (void *)ran}, {"<clinit>", "()V", (void *)face}};
  const char *names[] = {"fixture/NativeInit$Registered", "fixture/NativeInit$Face"};
  for (int i = 0; i < 2; i++) {
    jclass c = (*env)->FindClass(env, names[i]);
    if (!c || (*env)->RegisterNatives(env, c, &init[i], 1) != JNI_OK) return JNI_ERR;
  }
  return JNI_VERSION_1_6;
}
