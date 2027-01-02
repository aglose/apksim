// JNI for loaded ELF code on Linux (x86_64 or arm64). Android and the host JVM share the calling convention (SysV on
// x86_64, AAPCS64 on arm64, varargs included), so unlike ../jnibridge.c (macOS) nothing needs translating: the JVM's
// own JNI table and function pointers work, but for class lookups (install_class_lookup).
#include <dlfcn.h>
#include <jni.h>
#include <jvmti.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "../elfloader.h"
#include "../jniclasses.h"
#include "../jnifields.h"
#include "../jninames.h"
#include "../jniload.h"
#include "../jnistrings.h"
#include "criticalthunk.h"

static JavaVM *vm;
static jvmtiEnv *jvmti;
static char search[1024];
const char *elf_search_dir(void) { return search; }

// Methods currently registered to ELF code, recorded by weak class reference plus name and
// descriptor so RegisterNatives stays O(1) per entry and works on fresh, unprepared classes
// without touching JVMTI or triggering class initialization. On the rare load/map fallback when
// an ELF native tail-calls JNI (leaving the JVM wrapper's return address), jni_guest_frame
// resolves the topmost Java frame against this table.
typedef struct ElfNativeEntry {
  jweak cls;
  char *name;
  char *sig;
  uint64_t hash;
  struct ElfNativeEntry *next;
} ElfNativeEntry;

static pthread_mutex_t elf_natives_lock = PTHREAD_MUTEX_INITIALIZER;
static ElfNativeEntry **elf_natives;
static size_t elf_natives_cap, elf_natives_len;

static uint64_t elf_native_hash(const char *name, const char *sig) {
  uint64_t h = 14695981039346656037ULL;
  for (const unsigned char *p = (const unsigned char *)name; *p; p++) h = (h ^ *p) * 1099511628211ULL;
  h = (h ^ 0xffU) * 1099511628211ULL;
  for (const unsigned char *p = (const unsigned char *)sig; *p; p++) h = (h ^ *p) * 1099511628211ULL;
  return h;
}

static void elf_native_free(JNIEnv *env, ElfNativeEntry *e) {
  if (e->cls) (*env)->DeleteWeakGlobalRef(env, e->cls);
  free(e->name);
  free(e->sig);
  free(e);
}

static int elf_natives_rehash(size_t next_cap) {
  ElfNativeEntry **next = calloc(next_cap, sizeof *next);
  if (!next) return 0;
  for (size_t i = 0; i < elf_natives_cap; i++) {
    ElfNativeEntry *e = elf_natives[i];
    while (e) {
      ElfNativeEntry *after = e->next;
      size_t idx = (size_t)(e->hash & (next_cap - 1));
      e->next = next[idx];
      next[idx] = e;
      e = after;
    }
  }
  free(elf_natives);
  elf_natives = next;
  elf_natives_cap = next_cap;
  return 1;
}

static int elf_natives_empty(void) {
  pthread_mutex_lock(&elf_natives_lock);
  int empty = elf_natives_len == 0;
  pthread_mutex_unlock(&elf_natives_lock);
  return empty;
}

static void elf_natives_set(JNIEnv *env, jclass cls, const char *name, const char *sig, int is_elf) {
  uint64_t h = elf_native_hash(name, sig);
  pthread_mutex_lock(&elf_natives_lock);
  if (is_elf) {
    if (!elf_natives_cap || (elf_natives_len + 1) * 4 >= elf_natives_cap * 3) {
      size_t next_cap = elf_natives_cap ? elf_natives_cap * 2 : 64;
      if (!elf_natives_rehash(next_cap)) {
        pthread_mutex_unlock(&elf_natives_lock);
        return;
      }
    }
    ElfNativeEntry **pp = &elf_natives[(size_t)(h & (elf_natives_cap - 1))];
    while (*pp) {
      ElfNativeEntry *e = *pp;
      if ((*env)->IsSameObject(env, e->cls, NULL)) {
        *pp = e->next;
        elf_natives_len--;
        elf_native_free(env, e);
        continue;
      }
      if (e->hash == h && !strcmp(e->name, name) && !strcmp(e->sig, sig) && (*env)->IsSameObject(env, e->cls, cls)) {
        pthread_mutex_unlock(&elf_natives_lock);
        return;
      }
      pp = &e->next;
    }
    ElfNativeEntry *e = malloc(sizeof *e);
    jweak weak = e ? (*env)->NewWeakGlobalRef(env, cls) : NULL;
    char *ncopy = weak ? strdup(name) : NULL;
    char *scopy = ncopy ? strdup(sig) : NULL;
    if (!scopy) {
      free(ncopy);
      if (weak) (*env)->DeleteWeakGlobalRef(env, weak);
      free(e);
      pthread_mutex_unlock(&elf_natives_lock);
      return;
    }
    e->cls = weak;
    e->name = ncopy;
    e->sig = scopy;
    e->hash = h;
    size_t idx = (size_t)(h & (elf_natives_cap - 1));
    e->next = elf_natives[idx];
    elf_natives[idx] = e;
    elf_natives_len++;
  } else if (elf_natives_cap && elf_natives_len) {
    ElfNativeEntry **pp = &elf_natives[(size_t)(h & (elf_natives_cap - 1))];
    while (*pp) {
      ElfNativeEntry *e = *pp;
      if ((*env)->IsSameObject(env, e->cls, NULL)) {
        *pp = e->next;
        elf_natives_len--;
        elf_native_free(env, e);
        continue;
      }
      if (e->hash == h && !strcmp(e->name, name) && !strcmp(e->sig, sig) && (*env)->IsSameObject(env, e->cls, cls)) {
        *pp = e->next;
        elf_natives_len--;
        elf_native_free(env, e);
        break;
      }
      pp = &e->next;
    }
  }
  pthread_mutex_unlock(&elf_natives_lock);
}

static void elf_natives_clear_class(JNIEnv *env, jclass cls) {
  pthread_mutex_lock(&elf_natives_lock);
  if (elf_natives_cap && elf_natives_len) {
    for (size_t i = 0; i < elf_natives_cap; i++) {
      ElfNativeEntry **pp = &elf_natives[i];
      while (*pp) {
        ElfNativeEntry *e = *pp;
        if ((*env)->IsSameObject(env, e->cls, NULL) || (*env)->IsSameObject(env, e->cls, cls)) {
          *pp = e->next;
          elf_natives_len--;
          elf_native_free(env, e);
        } else {
          pp = &e->next;
        }
      }
    }
  }
  pthread_mutex_unlock(&elf_natives_lock);
}

static int elf_natives_has(JNIEnv *env, jclass cls, const char *name, const char *sig) {
  uint64_t h = elf_native_hash(name, sig);
  int found = 0;
  pthread_mutex_lock(&elf_natives_lock);
  if (elf_natives_cap && elf_natives_len) {
    ElfNativeEntry **pp = &elf_natives[(size_t)(h & (elf_natives_cap - 1))];
    while (*pp) {
      ElfNativeEntry *e = *pp;
      if ((*env)->IsSameObject(env, e->cls, NULL)) {
        *pp = e->next;
        elf_natives_len--;
        elf_native_free(env, e);
        continue;
      }
      if (e->hash == h && !strcmp(e->name, name) && !strcmp(e->sig, sig) && (*env)->IsSameObject(env, e->cls, cls)) {
        found = 1;
        break;
      }
      pp = &e->next;
    }
  }
  pthread_mutex_unlock(&elf_natives_lock);
  return found;
}

static int jni_guest_frame(JNIEnv *env) {
  if (!jvmti || elf_natives_empty()) return 0;
  jvmtiFrameInfo frame;
  jint count = 0;
  if ((*jvmti)->GetStackTrace(jvmti, NULL, 0, 1, &frame, &count) != JVMTI_ERROR_NONE || count < 1) return 0;
  jclass declaring = NULL;
  if ((*jvmti)->GetMethodDeclaringClass(jvmti, frame.method, &declaring) != JVMTI_ERROR_NONE || !declaring) return 0;
  char *mname = NULL, *msig = NULL;
  int found = 0;
  if ((*jvmti)->GetMethodName(jvmti, frame.method, &mname, &msig, NULL) == JVMTI_ERROR_NONE && mname && msig) {
    found = elf_natives_has(env, declaring, mname, msig);
  }
  if (mname) (*jvmti)->Deallocate(jvmti, (unsigned char *)mname);
  if (msig) (*jvmti)->Deallocate(jvmti, (unsigned char *)msig);
  (*env)->DeleteLocalRef(env, declaring);
  return found;
}

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeSetFallthrough(JNIEnv *env, jclass c, jboolean on) {
  native_fallthrough = on;
}

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeSetSyslibDir(JNIEnv *env, jclass c, jstring jdir) {
  (void)c;
  const char *dir = jdir ? (*env)->GetStringUTFChars(env, jdir, NULL) : NULL;
  elf_set_syslib_dir(dir);
  if (dir) (*env)->ReleaseStringUTFChars(env, jdir, dir);
}

// Native code asks the app's class loader for classes by JNI name: libwebrtc for "[I" before any call to a Java
// VideoEncoder. ART's loadClass takes slashes and array descriptors, the JDK's throws, so as on the Mac the calls of
// ClassLoader.loadClass go through JniNames, for the app's loader and those it wrote (../jninames.h).
static jobject(JNICALL *call_object_method_v)(JNIEnv *, jobject, jmethodID, va_list);
static jobject(JNICALL *call_object_method_a)(JNIEnv *, jobject, jmethodID, const jvalue *);
static jobject(JNICALL *call_nonvirtual_object_method_v)(JNIEnv *, jobject, jclass, jmethodID, va_list);
static jobject(JNICALL *call_nonvirtual_object_method_a)(JNIEnv *, jobject, jclass, jmethodID, const jvalue *);

static jobject JNICALL s_call_object_method_a(JNIEnv *env, jobject o, jmethodID m, const jvalue *args) {
  jobject found;
  if (m == jni_load.class_get_loader && jni_guest_call(env, __builtin_return_address(0)))
    return jni_class_loader(env, o);
  if (jni_names_loads(m) && jni_names_load(env, o, m, 0, args, &found)) return found;
  return call_object_method_a(env, o, m, args);
}

static jobject JNICALL s_call_nonvirtual_object_method_a(JNIEnv *env, jobject o, jclass c, jmethodID m, const jvalue *args) {
  jobject found;
  if (m == jni_load.class_get_loader && jni_guest_call(env, __builtin_return_address(0)))
    return jni_class_loader(env, o);
  if (jni_names_loads(m) && jni_names_load(env, o, m, 1, args, &found)) return found;
  return call_nonvirtual_object_method_a(env, o, c, m, args);
}

// jni_names_load for a va_list, which is left as it was for the call the caller may still make.
static int load_v(JNIEnv *env, jobject o, jmethodID m, int nonvirtual, va_list args, jobject *found) {
  va_list copy;
  va_copy(copy, args);
  jvalue values[2] = {{.l = va_arg(copy, jobject)}};
  if (jni_names_resolves(m)) values[1].z = (jboolean)va_arg(copy, int);
  va_end(copy);
  return jni_names_load(env, o, m, nonvirtual, values, found);
}

static jobject s_call_object_method_from(JNIEnv *env, jobject o, jmethodID m, va_list args, const void *caller) {
  if (m == jni_load.class_get_loader && jni_guest_call(env, caller)) return jni_class_loader(env, o);
  jobject found;
  if (jni_names_loads(m) && load_v(env, o, m, 0, args, &found)) return found;
  return call_object_method_v(env, o, m, args);
}

static jobject JNICALL s_call_object_method_v(JNIEnv *env, jobject o, jmethodID m, va_list args) {
  return s_call_object_method_from(env, o, m, args, __builtin_return_address(0));
}

static jobject s_call_nonvirtual_object_method_from(JNIEnv *env, jobject o, jclass c, jmethodID m, va_list args, const void *caller) {
  if (m == jni_load.class_get_loader && jni_guest_call(env, caller)) return jni_class_loader(env, o);
  jobject found;
  if (jni_names_loads(m) && load_v(env, o, m, 1, args, &found)) return found;
  return call_nonvirtual_object_method_v(env, o, c, m, args);
}

static jobject JNICALL s_call_nonvirtual_object_method_v(JNIEnv *env, jobject o, jclass c, jmethodID m, va_list args) {
  return s_call_nonvirtual_object_method_from(env, o, c, m, args, __builtin_return_address(0));
}

static jobject JNICALL s_call_object_method(JNIEnv *env, jobject o, jmethodID m, ...) {
  va_list args;
  va_start(args, m);
  jobject r = s_call_object_method_from(env, o, m, args, __builtin_return_address(0));
  va_end(args);
  return r;
}

static jobject JNICALL s_call_nonvirtual_object_method(JNIEnv *env, jobject o, jclass c, jmethodID m, ...) {
  va_list args;
  va_start(args, m);
  jobject r = s_call_nonvirtual_object_method_from(env, o, c, m, args, __builtin_return_address(0));
  va_end(args);
  return r;
}

static void (JNICALL *call_static_void_v)(JNIEnv *, jclass, jmethodID, va_list);

static void static_void(JNIEnv *env, jclass cls, jmethodID method, va_list args, const void *caller) {
  if ((method == jni_load.system_load || method == jni_load.system_library) && jni_guest_call(env, caller)) {
    jni_redirect_load(&cls, &method);
  }
  call_static_void_v(env, cls, method, args);
}

static void JNICALL s_call_static_void_v(JNIEnv *env, jclass cls, jmethodID method, va_list args) {
  static_void(env, cls, method, args, __builtin_return_address(0));
}

static void JNICALL s_call_static_void(JNIEnv *env, jclass cls, jmethodID method, ...) {
  va_list args;
  va_start(args, method);
  static_void(env, cls, method, args, __builtin_return_address(0));
  va_end(args);
}

static jobject (JNICALL *original_StaticObject)(JNIEnv *env, jclass cls, jmethodID method, va_list args);

static jobject guest_StaticObject(JNIEnv *env, jclass cls, jmethodID method, va_list args, const void *caller) {
  jclass owner;
  jmethodID target = jni_static_object_target(method, &owner);
  if (target && jni_guest_call(env, caller)) return original_StaticObject(env, owner, target, args);
  return original_StaticObject(env, cls, method, args);
}

static jobject JNICALL guest_StaticObjectV(JNIEnv *env, jclass cls, jmethodID method, va_list args) {
  return guest_StaticObject(env, cls, method, args, __builtin_return_address(0));
}

static jobject JNICALL guest_StaticObject_args(JNIEnv *env, jclass cls, jmethodID method, ...) {
  va_list args;
  va_start(args, method);
  jobject result = guest_StaticObject(env, cls, method, args, __builtin_return_address(0));
  va_end(args);
  return result;
}

static void (JNICALL *original_Void)(JNIEnv *env, jobject obj, jmethodID method, va_list args);

static void guest_Void(JNIEnv *env, jobject obj, jmethodID method, va_list args, const void *caller) {
  jmethodID target = runtime_load_target(method);
  if (target && jni_guest_call(env, caller)) {
    call_static_void_v(env, jni_load.natives, target, args);
    return;
  }
  original_Void(env, obj, method, args);
}

static void JNICALL guest_VoidV(JNIEnv *env, jobject obj, jmethodID method, va_list args) {
  guest_Void(env, obj, method, args, __builtin_return_address(0));
}

static void JNICALL guest_Void_args(JNIEnv *env, jobject obj, jmethodID method, ...) {
  va_list args;
  va_start(args, method);
  guest_Void(env, obj, method, args, __builtin_return_address(0));
  va_end(args);
}

static void (JNICALL *original_NonvirtualVoid)(JNIEnv *env, jobject obj, jclass cls, jmethodID method, va_list args);

static void guest_NonvirtualVoid(JNIEnv *env, jobject obj, jclass cls, jmethodID method, va_list args, const void *caller) {
  jmethodID target = runtime_load_target(method);
  if (target && jni_guest_call(env, caller)) {
    call_static_void_v(env, jni_load.natives, target, args);
    return;
  }
  original_NonvirtualVoid(env, obj, cls, method, args);
}

static void JNICALL guest_NonvirtualVoidV(JNIEnv *env, jobject obj, jclass cls, jmethodID method, va_list args) {
  guest_NonvirtualVoid(env, obj, cls, method, args, __builtin_return_address(0));
}

static void JNICALL guest_NonvirtualVoid_args(JNIEnv *env, jobject obj, jclass cls, jmethodID method, ...) {
  va_list args;
  va_start(args, method);
  guest_NonvirtualVoid(env, obj, cls, method, args, __builtin_return_address(0));
  va_end(args);
}

static jint (JNICALL *orig_register_natives)(JNIEnv *, jclass, const JNINativeMethod *, jint);
static jint (JNICALL *orig_unregister_natives)(JNIEnv *, jclass);

static jint JNICALL s_register_natives(JNIEnv *env, jclass cls, const JNINativeMethod *methods, jint n) {
  jint r = critical_register(env, cls, methods, n, orig_register_natives);
  if (r != JNI_OK || n <= 0 || !methods) return r;
  for (jint i = 0; i < n; i++) {
    if (!methods[i].name || !methods[i].signature) continue;
    int is_elf = elf_module_for(methods[i].fnPtr) != NULL;
    if (!is_elf && elf_natives_empty()) continue;
    elf_natives_set(env, cls, hotspot_name(methods[i].name), methods[i].signature, is_elf);
  }
  return r;
}

static jint JNICALL s_unregister_natives(JNIEnv *env, jclass cls) {
  jint r = orig_unregister_natives(env, cls);
  if (r == JNI_OK) elf_natives_clear_class(env, cls);
  return r;
}

static void install_class_lookup(JNIEnv *env, jclass cls) {
  jniNativeInterface *table;
  if ((*vm)->GetEnv(vm, (void **)&jvmti, JVMTI_VERSION_1_2) != JNI_OK) {
    jvmti = NULL;
    return;
  }
  if (jni_names_init(env) && (*jvmti)->GetJNIFunctionTable(jvmti, &table) == JVMTI_ERROR_NONE) {
    jni_load_install(env, table);
    orig_register_natives = table->RegisterNatives;
    table->RegisterNatives = s_register_natives;
    orig_unregister_natives = table->UnregisterNatives;
    table->UnregisterNatives = s_unregister_natives;
    call_static_void_v = table->CallStaticVoidMethodV;
    table->CallStaticVoidMethodV = s_call_static_void_v;
    table->CallStaticVoidMethod = s_call_static_void;
    original_StaticObject = table->CallStaticObjectMethodV;
    table->CallStaticObjectMethodV = guest_StaticObjectV;
    table->CallStaticObjectMethod = guest_StaticObject_args;
    original_Void = table->CallVoidMethodV;
    table->CallVoidMethodV = guest_VoidV;
    table->CallVoidMethod = guest_Void_args;
    original_NonvirtualVoid = table->CallNonvirtualVoidMethodV;
    table->CallNonvirtualVoidMethodV = guest_NonvirtualVoidV;
    table->CallNonvirtualVoidMethod = guest_NonvirtualVoid_args;
    jni_classes_install(env, cls, table);
    jni_fields_install(env, table);
    jni_strings_install(table);
    call_object_method_a = table->CallObjectMethodA;
    table->CallObjectMethodA = s_call_object_method_a;
    call_object_method_v = table->CallObjectMethodV;
    table->CallObjectMethod = s_call_object_method;
    table->CallObjectMethodV = s_call_object_method_v;
    call_nonvirtual_object_method_a = table->CallNonvirtualObjectMethodA;
    table->CallNonvirtualObjectMethodA = s_call_nonvirtual_object_method_a;
    call_nonvirtual_object_method_v = table->CallNonvirtualObjectMethodV;
    table->CallNonvirtualObjectMethodV = s_call_nonvirtual_object_method_v;
    table->CallNonvirtualObjectMethod = s_call_nonvirtual_object_method;
    (*jvmti)->SetJNIFunctionTable(jvmti, table);
    (*jvmti)->Deallocate(jvmti, (unsigned char *)table);
  } else {
    (*jvmti)->DisposeEnvironment(jvmti);
    jvmti = NULL;
  }
}

#ifdef APKSIM_STANDALONE_ART
// Standalone ART peer classes (NativeClass) declare native <clinit> and <init> under synthetic names because HotSpot
// forbids ACC_NATIVE on <clinit> and verified <init>. Translate RegisterNatives entries for those two once per process.
static char *art_hotspot_name(char *name) {
  if (!name) return NULL;
  if (!strcmp(name, "<clinit>")) return "$apksim$clinit";
  if (!strcmp(name, "<init>")) return "$apksim$init";
  return name;
}

static jint JNICALL art_register_natives(JNIEnv *env, jclass cls, const JNINativeMethod *methods, jint n) {
  jint i = 0;
  while (methods && i < n && art_hotspot_name(methods[i].name) == methods[i].name) i++;
  if (!methods || i >= n) return orig_register_natives(env, cls, methods, n);
  JNINativeMethod *copy = malloc(sizeof *copy * (size_t)n);
  if (!copy) {
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    jclass oom = (*env)->FindClass(env, "java/lang/OutOfMemoryError");
    if (oom) (*env)->ThrowNew(env, oom, "cannot register native initializer"), (*env)->DeleteLocalRef(env, oom);
    return JNI_ERR;
  }
  for (i = 0; i < n; i++) {
    copy[i] = methods[i];
    copy[i].name = art_hotspot_name(copy[i].name);
  }
  jint r = orig_register_natives(env, cls, copy, n);
  free(copy);
  return r;
}

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeInstallInitHook(JNIEnv *env, jclass c) {
  (void)c;
  JavaVM *jvm = NULL;
  jvmtiEnv *ti = NULL;
  jniNativeInterface *table = NULL;
  if ((*env)->GetJavaVM(env, &jvm) != JNI_OK || !jvm) return;
  if ((*jvm)->GetEnv(jvm, (void **)&ti, JVMTI_VERSION_1_2) != JNI_OK || !ti) return;
  if ((*ti)->GetJNIFunctionTable(ti, &table) == JVMTI_ERROR_NONE && table) {
    Dl_info info;
    if (dladdr((void *)art_register_natives, &info) && info.dli_fname
        && dlopen(info.dli_fname, RTLD_LAZY | RTLD_NOLOAD | RTLD_NODELETE)) {
      orig_register_natives = table->RegisterNatives;
      table->RegisterNatives = art_register_natives;
      (*ti)->SetJNIFunctionTable(ti, table);
    }
    (*ti)->Deallocate(ti, (unsigned char *)table);
  }
  (*ti)->DisposeEnvironment(ti);
}
#endif

JNIEXPORT jlong JNICALL Java_dev_apksim_ElfLoader_nativeLoad(JNIEnv *env, jclass c, jstring jpath, jstring jdir, jlong space) {
  if (!vm) {
    (*env)->GetJavaVM(env, &vm);
#ifndef APKSIM_STANDALONE_ART
    install_class_lookup(env, c);
#endif
  }
#ifndef APKSIM_STANDALONE_ART
  // The standalone DEX interpreter uses its own class loader. Leave the default runtime's
  // framework class bindings and class-lookup JNI hooks uninitialized there.
  jnigraphics_init(env);
  alooper_init(env);
  atrace_init(env);
  nativegl_init(env);
#endif
  assets_init(env);  // Standalone binds only the configuration peer in this loader.
  const char *dir = (*env)->GetStringUTFChars(env, jdir, NULL);
  strlcpy(search, dir, sizeof search);
  elf_set_search_dir(dir);
  (*env)->ReleaseStringUTFChars(env, jdir, dir);
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  char err[512] = "";
  Module *m = space ? elf_load_for((uint64_t)space, path, err, sizeof err) : elf_load(path, err, sizeof err);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (!m) {
    (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/UnsatisfiedLinkError"), err);
    return 0;
  }
  return (jlong)m;
}

// Once per library, at its first load from Java, even when it came in earlier as another's dependency: ART keeps its
// own list of libraries System.load'ed and runs JNI_OnLoad for one not on it (fbjni registers its natives there). It
// asks bionic's dlsym for it, which finds that of a library it needs when it has none (issue 1135).
JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeOnLoad(JNIEnv *env, jclass c, jlong handle, jobject loader) {
  run_onload(env, vm, (Module *)handle, loader);
}

#include "../jnibind.h"
