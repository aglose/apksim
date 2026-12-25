// ELF code calling System or Runtime library methods through JNI needs the same loader as translated DEX.
// The JNI table is process-wide: never change what the host's own libraries load.
#pragma once
#include <jni.h>

static struct {
  jclass natives;
  jmethodID load, library, system_load, system_library;
  jmethodID runtime_load, runtime_library, system_map, map;
  jobject (JNICALL *object_a)(JNIEnv *, jclass, jmethodID, const jvalue *);
  void (JNICALL *void_a)(JNIEnv *, jobject, jmethodID, const jvalue *);
  void (JNICALL *nonvirtual_a)(JNIEnv *, jobject, jclass, jmethodID, const jvalue *);
  void (JNICALL *original_a)(JNIEnv *, jclass, jmethodID, const jvalue *);
} jni_load;

static int jni_redirect_load(jclass *cls, jmethodID *method) {
  if (*method == jni_load.system_load) *method = jni_load.load;
  else if (*method == jni_load.system_library) *method = jni_load.library;
  else return 0;
  *cls = jni_load.natives;
  return 1;
}

// A tail call by an ELF native has the entry trampoline's return address on Mac. On Linux,
// registered ELF natives run directly without a trampoline, so a tail call leaves the JVM
// caller's return address and is identified by resolving the topmost Java frame on this fallback.
#ifndef __APPLE__
static int jni_guest_frame(JNIEnv *env);
#endif

static int jni_guest_call(JNIEnv *env, const void *caller) {
#ifdef __APPLE__
  (void)env;
  extern char jt_return[];
  if (caller == jt_return) return 1;
#endif
  if (elf_module_for(caller) != NULL) return 1;
#ifndef __APPLE__
  return jni_guest_frame(env);
#else
  return 0;
#endif
}

static jmethodID runtime_load_target(jmethodID method) {
  if (method == jni_load.runtime_load) return jni_load.load;
  if (method == jni_load.runtime_library) return jni_load.library;
  return NULL;
}

static jobject JNICALL s_call_static_object_a(JNIEnv *env, jclass cls, jmethodID method, const jvalue *args) {
  if (method == jni_load.system_map && jni_guest_call(env, __builtin_return_address(0)))
    return jni_load.object_a(env, jni_load.natives, jni_load.map, args);
  return jni_load.object_a(env, cls, method, args);
}

static void JNICALL s_call_void_a(JNIEnv *env, jobject obj, jmethodID method, const jvalue *args) {
  jmethodID target = runtime_load_target(method);
  if (target && jni_guest_call(env, __builtin_return_address(0)))
    jni_load.original_a(env, jni_load.natives, target, args);
  else jni_load.void_a(env, obj, method, args);
}

static void JNICALL s_call_nonvirtual_void_a(JNIEnv *env, jobject obj, jclass cls, jmethodID method, const jvalue *args) {
  jmethodID target = runtime_load_target(method);
  if (target && jni_guest_call(env, __builtin_return_address(0)))
    jni_load.original_a(env, jni_load.natives, target, args);
  else jni_load.nonvirtual_a(env, obj, cls, method, args);
}

static void JNICALL s_call_static_void_a(JNIEnv *env, jclass cls, jmethodID method, const jvalue *args) {
  if ((method == jni_load.system_load || method == jni_load.system_library) && jni_guest_call(env, __builtin_return_address(0))) {
    jni_redirect_load(&cls, &method);
  }
  jni_load.original_a(env, cls, method, args);
}

static void jni_load_install(JNIEnv *env, struct JNINativeInterface_ *table) {
  jclass system = (*env)->FindClass(env, "java/lang/System");
  jclass natives = (*env)->FindClass(env, "dev/apksim/Natives");
  const char *sig = "(Ljava/lang/String;)V";
  jclass runtime = (*env)->FindClass(env, "java/lang/Runtime");
  if (!system || !natives || !runtime) return;
  jni_load.natives = (*env)->NewGlobalRef(env, natives);
  jni_load.load = (*env)->GetStaticMethodID(env, natives, "load", sig);
  jni_load.library = (*env)->GetStaticMethodID(env, natives, "loadLibrary", sig);
  jni_load.system_load = (*env)->GetStaticMethodID(env, system, "load", sig);
  jni_load.system_library = (*env)->GetStaticMethodID(env, system, "loadLibrary", sig);
  jni_load.runtime_load = (*env)->GetMethodID(env, runtime, "load", sig);
  jni_load.runtime_library = (*env)->GetMethodID(env, runtime, "loadLibrary", sig);
  const char *map_sig = "(Ljava/lang/String;)Ljava/lang/String;";
  jni_load.system_map = (*env)->GetStaticMethodID(env, system, "mapLibraryName", map_sig);
  jni_load.map = (*env)->GetStaticMethodID(env, natives, "mapLibraryName", map_sig);
  jni_load.object_a = table->CallStaticObjectMethodA;
  table->CallStaticObjectMethodA = s_call_static_object_a;
  jni_load.void_a = table->CallVoidMethodA;
  table->CallVoidMethodA = s_call_void_a;
  jni_load.nonvirtual_a = table->CallNonvirtualVoidMethodA;
  table->CallNonvirtualVoidMethodA = s_call_nonvirtual_void_a;
  jni_load.original_a = table->CallStaticVoidMethodA;
  table->CallStaticVoidMethodA = s_call_static_void_a;
}
