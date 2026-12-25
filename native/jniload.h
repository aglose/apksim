// ELF code calling System.load or System.loadLibrary through JNI needs the same loader as translated DEX.
// The JNI table is process-wide: never change what the host's own libraries load.
#pragma once
#include <jni.h>

static struct {
  jclass natives;
  jmethodID load, library, system_load, system_library;
  void (JNICALL *original_a)(JNIEnv *, jclass, jmethodID, const jvalue *);
} jni_load;

static int jni_redirect_load(jclass *cls, jmethodID *method) {
  if (*method == jni_load.system_load) *method = jni_load.load;
  else if (*method == jni_load.system_library) *method = jni_load.library;
  else return 0;
  *cls = jni_load.natives;
  return 1;
}

static void JNICALL s_call_static_void_a(JNIEnv *env, jclass cls, jmethodID method, const jvalue *args) {
  if ((method == jni_load.system_load || method == jni_load.system_library) && elf_module_for(__builtin_return_address(0))) {
    jni_redirect_load(&cls, &method);
  }
  jni_load.original_a(env, cls, method, args);
}

static void jni_load_install(JNIEnv *env, struct JNINativeInterface_ *table) {
  jclass system = (*env)->FindClass(env, "java/lang/System");
  jclass natives = (*env)->FindClass(env, "dev/apksim/Natives");
  const char *sig = "(Ljava/lang/String;)V";
  if (!system || !natives) return;
  jni_load.natives = (*env)->NewGlobalRef(env, natives);
  jni_load.load = (*env)->GetStaticMethodID(env, natives, "load", sig);
  jni_load.library = (*env)->GetStaticMethodID(env, natives, "loadLibrary", sig);
  jni_load.system_load = (*env)->GetStaticMethodID(env, system, "load", sig);
  jni_load.system_library = (*env)->GetStaticMethodID(env, system, "loadLibrary", sig);
  jni_load.original_a = table->CallStaticVoidMethodA;
  table->CallStaticVoidMethodA = s_call_static_void_a;
}
