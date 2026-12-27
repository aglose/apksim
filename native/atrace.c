// libandroid's <android/trace.h> (ATrace_*) for loaded ELF code, on macOS and Linux alike.
// ATrace_isEnabled() is a single atomic load when tracing is off, so untraced runs pay zero JNI cost.
// When tracing is active, events forward to dev.apksim.NativeTrace -> dev.apksim.trace.PerfettoTracer.
// Unattached native worker threads attach once as daemon threads and detach via a pthread_key destructor on thread
// exit, so begin/end sections stay paired on one thread track without per-call attach overhead.
#include <jni.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "elfloader.h"

static JavaVM *vm;
static jclass helper;
static jmethodID m_begin, m_end, m_async_begin, m_async_end, m_counter;
static atomic_int atrace_on = 0;
static pthread_key_t attach_key;
static pthread_once_t attach_key_once = PTHREAD_ONCE_INIT;

static void detach_native_thread(void *arg) {
  (void)arg;
  if (vm) (*vm)->DetachCurrentThread(vm);
}

static void init_attach_key(void) {
  pthread_key_create(&attach_key, detach_native_thread);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeTrace_nativeSetEnabled(JNIEnv *env, jclass c, jboolean on) {
  (void)env;
  (void)c;
  atomic_store_explicit(&atrace_on, on ? 1 : 0, memory_order_release);
}

void atrace_init(void *jenv) {
  JNIEnv *env = jenv;
  if (helper) return;
  pthread_once(&attach_key_once, init_attach_key);
  (*env)->GetJavaVM(env, &vm);
  jclass c = (*env)->FindClass(env, "dev/apksim/NativeTrace");
  if (!c) {
    (*env)->ExceptionClear(env);
    return;
  }
  m_begin = (*env)->GetStaticMethodID(env, c, "beginSection", "(Ljava/lang/String;)V");
  m_end = (*env)->GetStaticMethodID(env, c, "endSection", "()V");
  m_async_begin = (*env)->GetStaticMethodID(env, c, "beginAsyncSection", "(Ljava/lang/String;I)V");
  m_async_end = (*env)->GetStaticMethodID(env, c, "endAsyncSection", "(Ljava/lang/String;I)V");
  m_counter = (*env)->GetStaticMethodID(env, c, "setCounter", "(Ljava/lang/String;J)V");
  jmethodID m_ready = (*env)->GetStaticMethodID(env, c, "markReady", "()V");
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    return;
  }
  helper = (*env)->NewGlobalRef(env, c);
  if (m_ready) {
    (*env)->CallStaticVoidMethodA(env, helper, m_ready, NULL);
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
  }
}

static JNIEnv *acquire_env(void) {
  if (!vm || !helper) return NULL;
  JNIEnv *env = NULL;
  jint r = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
  if (r == JNI_OK) return env;
  if (r == JNI_EDETACHED) {
    JavaVMAttachArgs args = {JNI_VERSION_1_6, "native-atrace", NULL};
    if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, &args) == JNI_OK) {
      pthread_setspecific(attach_key, (void *)1);
      return env;
    }
  }
  return NULL;
}

static bool s_atrace_is_enabled(void) {
  return atomic_load_explicit(&atrace_on, memory_order_acquire) != 0;
}

static void s_atrace_begin_section(const char *section_name) {
  if (!s_atrace_is_enabled()) return;
  JNIEnv *env = acquire_env();
  if (!env) return;
  jstring name = (*env)->NewStringUTF(env, section_name ? section_name : "");
  if (name) {
    jvalue args[] = {{.l = name}};
    (*env)->CallStaticVoidMethodA(env, helper, m_begin, args);
    (*env)->DeleteLocalRef(env, name);
  }
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
}

static void s_atrace_end_section(void) {
  if (!s_atrace_is_enabled()) return;
  JNIEnv *env = acquire_env();
  if (!env) return;
  (*env)->CallStaticVoidMethodA(env, helper, m_end, NULL);
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
}

static void s_atrace_begin_async_section(const char *section_name, int32_t cookie) {
  if (!s_atrace_is_enabled()) return;
  JNIEnv *env = acquire_env();
  if (!env) return;
  jstring name = (*env)->NewStringUTF(env, section_name ? section_name : "");
  if (name) {
    jvalue args[] = {{.l = name}, {.i = (jint)cookie}};
    (*env)->CallStaticVoidMethodA(env, helper, m_async_begin, args);
    (*env)->DeleteLocalRef(env, name);
  }
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
}

static void s_atrace_end_async_section(const char *section_name, int32_t cookie) {
  if (!s_atrace_is_enabled()) return;
  JNIEnv *env = acquire_env();
  if (!env) return;
  jstring name = (*env)->NewStringUTF(env, section_name ? section_name : "");
  if (name) {
    jvalue args[] = {{.l = name}, {.i = (jint)cookie}};
    (*env)->CallStaticVoidMethodA(env, helper, m_async_end, args);
    (*env)->DeleteLocalRef(env, name);
  }
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
}

static void s_atrace_set_counter(const char *counter_name, int64_t counter_value) {
  if (!s_atrace_is_enabled()) return;
  JNIEnv *env = acquire_env();
  if (!env) return;
  jstring name = (*env)->NewStringUTF(env, counter_name ? counter_name : "counter");
  if (name) {
    jvalue args[] = {{.l = name}, {.j = (jlong)counter_value}};
    (*env)->CallStaticVoidMethodA(env, helper, m_counter, args);
    (*env)->DeleteLocalRef(env, name);
  }
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
}

void *atrace_lookup(const char *name) {
  if (!strcmp(name, "ATrace_isEnabled")) return (void *)s_atrace_is_enabled;
  if (!strcmp(name, "ATrace_beginSection")) return (void *)s_atrace_begin_section;
  if (!strcmp(name, "ATrace_endSection")) return (void *)s_atrace_end_section;
  if (!strcmp(name, "ATrace_beginAsyncSection")) return (void *)s_atrace_begin_async_section;
  if (!strcmp(name, "ATrace_endAsyncSection")) return (void *)s_atrace_end_async_section;
  if (!strcmp(name, "ATrace_setCounter")) return (void *)s_atrace_set_counter;
  return NULL;
}
