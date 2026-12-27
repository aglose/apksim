// Android x86_64 uses SysV. Neither HotSpot's JNI table nor a Win32 function
// pointer is callable directly from a guest library. Keep the JVM table untouched.
#include <jni.h>
#include <jvmti.h>
#include <stdlib.h>
#include <fcntl.h>
#include <io.h>
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "../elfloader.h"
#include "../jniclasses.h"
#include "../jninames.h"
#include "../jniexports.h"
#define GUEST __attribute__((sysv_abi))
#define LOADER(n) Java_dev_apksim_ElfLoader_##n
static JavaVM *vm;
static jvmtiEnv *ti;
static __thread JNIEnv *host;
static struct JNINativeInterface_ guest;
static JNIEnv guest_env = &guest;
static struct JNIInvokeInterface_ invocations;
static JavaVM guest_vm = &invocations;
typedef struct {
  void *fn;
  unsigned char count;
  unsigned char floating[255];
} Method;
static Method slots[4096];
static unsigned used;
extern const char jni_entries[][16];
typedef struct {
  uintptr_t stack[256], gp[6], fp[8];
} GuestFrame;

JNIEnv *win_env(void) { return host; }

void *prepare_guest(unsigned index, uintptr_t *words, uintptr_t xmm2, uintptr_t xmm3, GuestFrame *frame) {
  const Method *m = slots + index;
  host = (JNIEnv *)words[0];
  frame->gp[0] = (uintptr_t)&guest_env;
  frame->gp[1] = words[1];
  int ng = 2, nf = 0, ns = 0;
  for (unsigned i = 0; i < m->count; i++) {
    uintptr_t value = words[i + 2];
    if (m->floating[i]) {
      if (i == 0) value = xmm2;
      if (i == 1) value = xmm3;
      if (nf < 8) { frame->fp[nf++] = value; continue; }
    } else if (ng < 6) {
      frame->gp[ng++] = value;
      continue;
    }
    frame->stack[ns++] = value;
  }
  return m->fn;
}
static pthread_mutex_t binding = PTHREAD_MUTEX_INITIALIZER;

static jint GUEST get_env(JavaVM *ignored, void **out, jint version) {
  if (version != JNI_VERSION_1_2 && version != JNI_VERSION_1_4 && version != JNI_VERSION_1_6)
    return JNI_EVERSION;
  jint rc = (*vm)->GetEnv(vm, (void **)&host, version);
  *out = rc == JNI_OK ? &guest_env : NULL;
  return rc;
}
static jint GUEST attach(JavaVM *ignored, void **out, void *args) {
  jint rc = (*vm)->AttachCurrentThread(vm, (void **)&host, args);
  *out = rc == JNI_OK ? &guest_env : NULL;
  return rc;
}
static jint GUEST daemon_attach(JavaVM *ignored, void **out, void *args) {
  jint rc = (*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&host, args);
  *out = rc == JNI_OK ? &guest_env : NULL;
  return rc;
}
static jint GUEST detach(JavaVM *ignored) { return (*vm)->DetachCurrentThread(vm); }
static jint GUEST no_destroy(JavaVM *ignored) { return JNI_ERR; }
static jint GUEST guest_GetJavaVM(JNIEnv *env, JavaVM **out) { *out = &guest_vm; return JNI_OK; }
static jclass GUEST guest_FindClass(JNIEnv *env, const char *name) { return s_find_class(host, name); }
static jobjectArray GUEST guest_NewObjectArray(JNIEnv *env, jsize n, jclass type, jobject obj) {
  return s_new_object_array(host, n, type, obj);
}
static jint GUEST guest_RegisterNatives(JNIEnv *, jclass, const JNINativeMethod *, jint);

// Marshal SysV varargs (including the promotion of float to double) to JNI's
// portable jvalue array. Never hand the Windows JVM a guest va_list.
static char kind(const char **p) {
  char k = *(*p)++;
  if (k == '[') {
    while (**p == '[') ++*p;
    if (**p != 'L') { ++*p; return 'L'; }
    ++*p;
    k = 'L';
  }
  if (k == 'L') {
    const char *end = strchr(*p, ';');
    if (!end) return 0;
    *p = end + 1;
  }
  return k;
}
static int unpack(jmethodID id, __builtin_sysv_va_list args, jvalue *out) {
  char *sig = NULL;
  if ((*ti)->GetMethodName(ti, id, NULL, &sig, NULL) != JVMTI_ERROR_NONE) return 0;
  const char *p = sig + 1;
  while (*p != ')') {
    switch (kind(&p)) {
      case 'J': out->j = __builtin_va_arg(args, jlong); break;
      case 'D': out->d = __builtin_va_arg(args, double); break;
      case 'F': out->f = (float)__builtin_va_arg(args, double); break;
      case 'L': out->l = __builtin_va_arg(args, jobject); break;
      default: out->i = __builtin_va_arg(args, int); break;
    }
    out++;
  }
  (*ti)->Deallocate(ti, (unsigned char *)sig);
  return 1;
}
#include "tables.h"

static void *adapter(const char *sig, void *fn) {
  if (*sig++ != '(' || !fn) return NULL;
  Method m = {.fn = fn};
  while (*sig && *sig != ')') {
    char k = kind(&sig);
    if (!k || !strchr("ZBCSIJLFD", k) || m.count == 255) return NULL;
    m.floating[m.count++] = k == 'F' || k == 'D';
  }
  if (*sig != ')') return NULL;
  pthread_mutex_lock(&binding);
  void *entry = NULL;
  unsigned i = 0;
  while (i < used && (slots[i].fn != fn || slots[i].count != m.count
      || memcmp(slots[i].floating, m.floating, m.count))) i++;
  if (i < sizeof slots / sizeof slots[0]) {
    if (i == used) slots[used++] = m;
    entry = (void *)jni_entries[i];
  }
  pthread_mutex_unlock(&binding);
  return entry;
}
static jint GUEST guest_RegisterNatives(JNIEnv *env, jclass cls, const JNINativeMethod *methods, jint count) {
  if (count < 0 || count > 65535) return JNI_ERR;
  JNINativeMethod *table = calloc(count, sizeof(*table));
  if (!table) return JNI_ERR;
  for (int i = 0; i < count; i++) {
    table[i] = methods[i];
    table[i].fnPtr = adapter(table[i].signature, methods[i].fnPtr);
    if (!table[i].fnPtr) {
      fprintf(stderr, "[apksim] no Windows JNI adapter for %s%s\n", table[i].name, table[i].signature);
      free(table);
      return JNI_ERR;
    }
  }
  int rc = (*host)->RegisterNatives(host, cls, table, count);
  free(table);
  return rc;
}

static char *path_utf8(JNIEnv *env, jstring text) {
  const jchar *s = (*env)->GetStringChars(env, text, NULL);
  if (!s) return NULL;
  int count = (*env)->GetStringLength(env, text);
  int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, s, count, NULL, 0, NULL, NULL);
  char *p = n ? malloc(n + 1) : NULL;
  if (p) {
    WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, s, count, p, n, NULL, NULL);
    p[n] = 0;
  }
  (*env)->ReleaseStringChars(env, text, s);
  if (p) for (char *q = p; *q; q++) if (*q == '\\') *q = '/';
  return p;
}
// Windows HotSpot stores a HANDLE, leaving FileDescriptor.fd at -1. Give
// detachFd's caller an independently owned CRT descriptor for bionic read,
// lseek and close. DuplicateHandle preserves the file position and access.
// The caller holds the Java descriptor's monitor through the handoff.
JNIEXPORT jint JNICALL LOADER(nativeDetachFile)(JNIEnv *env, jclass cls, jobject file) {
  jclass type = (*env)->GetObjectClass(env, file);
  jfieldID field = (*env)->GetFieldID(env, type, "handle", "J");
  if (!field) return -1;
  jmethodID close = (*env)->GetMethodID(env, type, "close", "()V");
  if (!close) return -1;
  HANDLE original = (HANDLE)(intptr_t)(*env)->GetLongField(env, file, field);
  HANDLE process = GetCurrentProcess(), copy;
  if (!original || original == INVALID_HANDLE_VALUE ||
      !DuplicateHandle(process, original, process, &copy, 0, FALSE, DUPLICATE_SAME_ACCESS)) return -1;
  int fd = _open_osfhandle((intptr_t)copy, _O_BINARY | _O_NOINHERIT);
  if (fd < 0) {
    CloseHandle(copy);
    return -1;
  }
  // FileDescriptor.close clears the HANDLE and unregisters the JDK cleanup.
  (*env)->CallVoidMethod(env, file, close);
  if ((*env)->ExceptionCheck(env)) {
    _close(fd);
    return -1;
  }
  return fd;
}

JNIEXPORT jlong JNICALL LOADER(nativeLoad)(JNIEnv *env, jclass cls, jstring path, jstring dir, jlong space) {
  host = env;
  if (!ti) {
    (*env)->GetJavaVM(env, &vm);
    struct JNINativeInterface_ copy = **env;
    if (!jni_classes_install(env, cls, &copy) || !jni_names_init(env) ||
        (*vm)->GetEnv(vm, (void **)&ti, JVMTI_VERSION_1_2) != JNI_OK) {
      (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/UnsatisfiedLinkError"), "Cannot initialize Windows JNI bridge");
      return 0;
    }
    install_table();
    assets_init(env);
    atrace_init(env);
    jnigraphics_init(env);
    nativegl_init(env);
    alooper_init(env);
    invocations.GetEnv = (void *)get_env;
    invocations.AttachCurrentThread = (void *)attach;
    invocations.AttachCurrentThreadAsDaemon = (void *)daemon_attach;
    invocations.DetachCurrentThread = (void *)detach;
    invocations.DestroyJavaVM = (void *)no_destroy;
  }
  char *folder = path_utf8(env, dir), *file = path_utf8(env, path);
  char error[640] = "Cannot read library path";
  if (folder) elf_set_search_dir(folder);
  Module *m = file && folder ? elf_load_for(space, file, error, sizeof error) : NULL;
  free(file);
  free(folder);
  if (!m) (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/UnsatisfiedLinkError"), error);
  return (jlong)m;
}
JNIEXPORT void JNICALL LOADER(nativeOnLoad)(JNIEnv *env, jclass cls, jlong handle, jobject loader) {
  host = env;
  run_onload(env, &guest_vm, (Module *)handle, loader);
}
JNIEXPORT void JNICALL LOADER(nativeBind)(JNIEnv *env, jclass cls, jlong handle, jclass target, jstring name, jstring sig, jstring symbol) {
  host = env;
  const char *n = (*env)->GetStringUTFChars(env, name, NULL);
  const char *s = (*env)->GetStringUTFChars(env, sig, NULL);
  const char *sym = (*env)->GetStringUTFChars(env, symbol, NULL);
  JNINativeMethod entry = {(char *)n, (char *)s, elf_find((Module *)handle, sym)};
  if (entry.fnPtr) guest_RegisterNatives(&guest_env, target, &entry, 1);
  (*env)->ReleaseStringUTFChars(env, name, n);
  (*env)->ReleaseStringUTFChars(env, sig, s);
  (*env)->ReleaseStringUTFChars(env, symbol, sym);
}
