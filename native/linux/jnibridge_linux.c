// JNI for loaded ELF code on Linux (x86_64 or arm64). Android and the host JVM share the calling convention (SysV on
// x86_64, AAPCS64 on arm64, varargs included), so unlike ../jnibridge.c (macOS) nothing needs translating: the JVM's
// own JNI table and function pointers work, but for class lookups (install_class_lookup).
#include <jni.h>
#include <jvmti.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "../elfloader.h"
#include "../jniclasses.h"
#include "../jninames.h"
#include "../jniload.h"

static JavaVM *vm;
static jvmtiEnv *jvmti;
static char search[1024];
const char *elf_search_dir(void) { return search; }

// Methods currently registered to ELF code. When an ELF native ends in a tail call to JNI on Linux,
// its return address belongs to the JVM wrapper rather than the ELF module, so jni_guest_frame checks
// whether the topmost Java frame is one of these methods.
#define ELF_METHOD_TOMBSTONE ((jmethodID)(uintptr_t)1)
static pthread_mutex_t elf_methods_lock = PTHREAD_MUTEX_INITIALIZER;
static jmethodID *elf_methods;
static size_t elf_methods_cap, elf_methods_len, elf_methods_used;

static size_t elf_method_hash(jmethodID m) {
  uint64_t x = (uint64_t)(uintptr_t)m;
  x ^= x >> 33;
  x *= 0xff51afd7ed558ccdULL;
  x ^= x >> 33;
  return (size_t)x;
}

static int elf_methods_rehash(size_t next_cap) {
  jmethodID *next = calloc(next_cap, sizeof *next);
  if (!next) return 0;
  for (size_t i = 0; i < elf_methods_cap; i++) {
    jmethodID m = elf_methods[i];
    if (!m || m == ELF_METHOD_TOMBSTONE) continue;
    size_t idx = elf_method_hash(m) & (next_cap - 1);
    while (next[idx]) idx = (idx + 1) & (next_cap - 1);
    next[idx] = m;
  }
  free(elf_methods);
  elf_methods = next;
  elf_methods_cap = next_cap;
  elf_methods_used = elf_methods_len;
  return 1;
}

static void elf_methods_set(jmethodID m, int is_elf) {
  if (!m || m == ELF_METHOD_TOMBSTONE) return;
  pthread_mutex_lock(&elf_methods_lock);
  if (is_elf) {
    if (!elf_methods_cap || (elf_methods_used + 1) * 10 >= elf_methods_cap * 7) {
      size_t next_cap = !elf_methods_cap ? 64 : (elf_methods_len * 2 >= elf_methods_cap ? elf_methods_cap * 2 : elf_methods_cap);
      if (!elf_methods_rehash(next_cap)) {
        pthread_mutex_unlock(&elf_methods_lock);
        return;
      }
    }
    size_t idx = elf_method_hash(m) & (elf_methods_cap - 1);
    size_t tomb = elf_methods_cap;
    for (;;) {
      jmethodID cur = elf_methods[idx];
      if (cur == m) {
        pthread_mutex_unlock(&elf_methods_lock);
        return;
      }
      if (!cur) {
        if (tomb < elf_methods_cap) {
          elf_methods[tomb] = m;
        } else {
          elf_methods[idx] = m;
          elf_methods_used++;
        }
        elf_methods_len++;
        pthread_mutex_unlock(&elf_methods_lock);
        return;
      }
      if (cur == ELF_METHOD_TOMBSTONE && tomb == elf_methods_cap) tomb = idx;
      idx = (idx + 1) & (elf_methods_cap - 1);
    }
  } else if (elf_methods_cap && elf_methods_len) {
    size_t idx = elf_method_hash(m) & (elf_methods_cap - 1);
    for (;;) {
      jmethodID cur = elf_methods[idx];
      if (!cur) break;
      if (cur == m) {
        elf_methods[idx] = ELF_METHOD_TOMBSTONE;
        elf_methods_len--;
        break;
      }
      idx = (idx + 1) & (elf_methods_cap - 1);
    }
  }
  pthread_mutex_unlock(&elf_methods_lock);
}

static int elf_methods_has(jmethodID m) {
  if (!m || m == ELF_METHOD_TOMBSTONE) return 0;
  pthread_mutex_lock(&elf_methods_lock);
  int found = 0;
  if (elf_methods_cap && elf_methods_len) {
    size_t idx = elf_method_hash(m) & (elf_methods_cap - 1);
    for (;;) {
      jmethodID cur = elf_methods[idx];
      if (!cur) break;
      if (cur == m) {
        found = 1;
        break;
      }
      idx = (idx + 1) & (elf_methods_cap - 1);
    }
  }
  pthread_mutex_unlock(&elf_methods_lock);
  return found;
}

static int elf_methods_empty(void) {
  pthread_mutex_lock(&elf_methods_lock);
  int empty = elf_methods_len == 0;
  pthread_mutex_unlock(&elf_methods_lock);
  return empty;
}

static int jni_guest_frame(void) {
  if (!jvmti || elf_methods_empty()) return 0;
  jvmtiFrameInfo frame;
  jint count = 0;
  if ((*jvmti)->GetStackTrace(jvmti, NULL, 0, 1, &frame, &count) != JVMTI_ERROR_NONE || count < 1) return 0;
  return elf_methods_has(frame.method);
}

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeSetFallthrough(JNIEnv *env, jclass c, jboolean on) {
  native_fallthrough = on;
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
  if (jni_names_loads(m) && jni_names_load(env, o, m, 0, args, &found)) return found;
  return call_object_method_a(env, o, m, args);
}

static jobject JNICALL s_call_nonvirtual_object_method_a(JNIEnv *env, jobject o, jclass c, jmethodID m, const jvalue *args) {
  jobject found;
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

static jobject JNICALL s_call_object_method_v(JNIEnv *env, jobject o, jmethodID m, va_list args) {
  jobject found;
  if (jni_names_loads(m) && load_v(env, o, m, 0, args, &found)) return found;
  return call_object_method_v(env, o, m, args);
}

static jobject JNICALL s_call_nonvirtual_object_method_v(JNIEnv *env, jobject o, jclass c, jmethodID m, va_list args) {
  jobject found;
  if (jni_names_loads(m) && load_v(env, o, m, 1, args, &found)) return found;
  return call_nonvirtual_object_method_v(env, o, c, m, args);
}

static jobject JNICALL s_call_object_method(JNIEnv *env, jobject o, jmethodID m, ...) {
  va_list args;
  va_start(args, m);
  jobject r = s_call_object_method_v(env, o, m, args);
  va_end(args);
  return r;
}

static jobject JNICALL s_call_nonvirtual_object_method(JNIEnv *env, jobject o, jclass c, jmethodID m, ...) {
  va_list args;
  va_start(args, m);
  jobject r = s_call_nonvirtual_object_method_v(env, o, c, m, args);
  va_end(args);
  return r;
}

static void (JNICALL *call_static_void_v)(JNIEnv *, jclass, jmethodID, va_list);

static void static_void(JNIEnv *env, jclass cls, jmethodID method, va_list args, const void *caller) {
  if ((method == jni_load.system_load || method == jni_load.system_library) && jni_guest_call(caller)) {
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
  if (method == jni_load.system_map && jni_guest_call(caller))
    return original_StaticObject(env, jni_load.natives, jni_load.map, args);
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
  if (target && jni_guest_call(caller)) {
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
  if (target && jni_guest_call(caller)) {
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
  jint r = orig_register_natives(env, cls, methods, n);
  if (r != JNI_OK || n <= 0 || !methods || !jvmti) return r;
  int any_elf = 0;
  for (jint i = 0; i < n; i++) {
    if (elf_module_for(methods[i].fnPtr) != NULL) {
      any_elf = 1;
      break;
    }
  }
  if (!any_elf && elf_methods_empty()) return r;
  jint mcount = 0;
  jmethodID *mids = NULL;
  if ((*jvmti)->GetClassMethods(jvmti, cls, &mcount, &mids) != JVMTI_ERROR_NONE || !mids) return r;
  for (jint j = 0; j < mcount; j++) {
    jint mods = 0;
    if ((*jvmti)->GetMethodModifiers(jvmti, mids[j], &mods) != JVMTI_ERROR_NONE || !(mods & 0x0100)) continue;
    char *mname = NULL, *msig = NULL;
    if ((*jvmti)->GetMethodName(jvmti, mids[j], &mname, &msig, NULL) != JVMTI_ERROR_NONE) continue;
    for (jint i = n - 1; i >= 0; i--) {
      if (methods[i].name && methods[i].signature && !strcmp(mname, methods[i].name) && !strcmp(msig, methods[i].signature)) {
        elf_methods_set(mids[j], elf_module_for(methods[i].fnPtr) != NULL);
        break;
      }
    }
    (*jvmti)->Deallocate(jvmti, (unsigned char *)mname);
    (*jvmti)->Deallocate(jvmti, (unsigned char *)msig);
  }
  (*jvmti)->Deallocate(jvmti, (unsigned char *)mids);
  return r;
}

static jint JNICALL s_unregister_natives(JNIEnv *env, jclass cls) {
  jint r = orig_unregister_natives(env, cls);
  if (r != JNI_OK || !jvmti || elf_methods_empty()) return r;
  jint mcount = 0;
  jmethodID *mids = NULL;
  if ((*jvmti)->GetClassMethods(jvmti, cls, &mcount, &mids) != JVMTI_ERROR_NONE || !mids) return r;
  for (jint j = 0; j < mcount; j++) elf_methods_set(mids[j], 0);
  (*jvmti)->Deallocate(jvmti, (unsigned char *)mids);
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

JNIEXPORT jlong JNICALL Java_dev_apksim_ElfLoader_nativeLoad(JNIEnv *env, jclass c, jstring jpath, jstring jdir, jlong space) {
  if (!vm) {
    (*env)->GetJavaVM(env, &vm);
    install_class_lookup(env, c);
  }
  jnigraphics_init(env);
  assets_init(env);
  alooper_init(env);
  atrace_init(env);
  nativegl_init(env);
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
  Module *m = (Module *)handle;
  if (!m->jni_onload_done) {
    m->jni_onload_done = 1;
    jint (*onload)(JavaVM *, void *) = elf_find_in_group(m, "JNI_OnLoad");
    if (onload) {
      jobject outer = onload_loader;
      onload_loader = loader;
      onload(vm, NULL);
      onload_loader = outer;
    }
  }
}

// The module and its transitive DT_NEEDED dependencies, breadth first, for binding exported Java_* symbols.
JNIEXPORT jlongArray JNICALL Java_dev_apksim_ElfLoader_nativeLocalGroup(JNIEnv *env, jclass c, jlong handle) {
  Module *group[256];
  int n = elf_local_group((Module *)handle, group, 256);
  jlongArray out = (*env)->NewLongArray(env, n);
  if (!out) return NULL;
  jlong handles[256];
  for (int i = 0; i < n; i++) handles[i] = (jlong)group[i];
  (*env)->SetLongArrayRegion(env, out, 0, n, handles);
  return out;
}

// Exported Java_* names, newline-separated, for the Java side to bind.
JNIEXPORT jstring JNICALL Java_dev_apksim_ElfLoader_nativeJavaSymbols(JNIEnv *env, jclass c, jlong handle) {
  Module *m = (Module *)handle;
  size_t start = 1, count = 0;
  if (m->gnu_hash) {
    const uint32_t *h = m->gnu_hash;
    uint32_t nbuckets = h[0], symoff = h[1], bloom = h[2];
    const uint32_t *buckets = (const uint32_t *)((const uint64_t *)(h + 4) + bloom);
    const uint32_t *chain = buckets + nbuckets;
    uint32_t last = 0;
    for (uint32_t i = 0; i < nbuckets; i++) {
      if (buckets[i] > last) last = buckets[i];
    }
    if (symoff > 1) start = symoff;
    if (last >= symoff) {
      while (!(chain[last - symoff] & 1)) last++;
      count = last + 1;
    } else {
      count = symoff;
    }
  } else if (m->sysv_hash) {
    count = m->sysv_hash[1];
  }
  typedef struct { uint32_t name; uint8_t info, other; uint16_t shndx; uint64_t value, size; } Sym;
  const Sym *syms = m->symtab;
  if (!syms || !m->strtab) count = 0;
  size_t cap = 4096, len = 0;
  char *out = malloc(cap);
  out[0] = 0;
  for (size_t i = start; i < count; i++) {
    if (!syms[i].shndx) continue;
    const char *n = m->strtab + syms[i].name;
    if (strncmp(n, "Java_", 5)) continue;
    size_t l = strlen(n);
    if (len + l + 2 > cap) {
      cap = (len + l + 2) * 2;
      out = realloc(out, cap);
    }
    memcpy(out + len, n, l);
    len += l;
    out[len++] = '\n';
    out[len] = 0;
  }
  jstring r = (*env)->NewStringUTF(env, out);
  free(out);
  return r;
}

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeBind(JNIEnv *env, jclass c, jlong handle, jclass target, jstring jname, jstring jsig, jstring jsym) {
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  const char *sig = (*env)->GetStringUTFChars(env, jsig, NULL);
  const char *sym = (*env)->GetStringUTFChars(env, jsym, NULL);
  void *fn = elf_find((Module *)handle, sym);
  if (fn) {
    JNINativeMethod method = {(char *)name, (char *)sig, fn};
    (*env)->RegisterNatives(env, target, &method, 1);
  }
  (*env)->ReleaseStringUTFChars(env, jname, name);
  (*env)->ReleaseStringUTFChars(env, jsig, sig);
  (*env)->ReleaseStringUTFChars(env, jsym, sym);
}
