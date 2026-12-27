// libjnigraphics (the NDK's <android/bitmap.h>) for loaded ELF code, on macOS and Linux alike: AndroidBitmap_getInfo,
// lockPixels, unlockPixels, getDataSpace, getHardwareBuffer and compress. Robolectric's Bitmap gives no address for its
// pixels, so a lock copies them out through dev.apksim.NativeBitmaps into memory of ours, and the last unlock copies
// them back (copyPixelsFromBuffer, which bumps Skia's generation ID as a device's unlock does), only when they changed.
// ARGB_8888 pixels are BGRA in a Bitmap on macOS (Skia's order there) and RGBA in what native code is given, as on a
// device. Locks nest and are shared: every lock of one Bitmap, from any thread, gets the same memory until the last
// unlock. Java writes to a Bitmap while native code holds it locked are not seen until it is locked again.
// At the end, GL and EGL for that code (GLES's own functions, in the context current on the thread).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE  // dladdr on glibc
#endif
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#define PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP PTHREAD_RECURSIVE_MUTEX_INITIALIZER
#define dlsym(h, name) ((void *)GetProcAddress((HMODULE)(h), name))
#else
#include <dlfcn.h>
#endif
#include <jni.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

#include "elfloader.h"
#ifndef _WIN32
#include "gles_abi.h"
#endif

enum { RESULT_SUCCESS = 0, RESULT_BAD_PARAMETER = -1, RESULT_JNI_EXCEPTION = -2, RESULT_ALLOCATION_FAILED = -3 };

typedef struct {
  uint32_t width, height, stride;
  int32_t format;
  uint32_t flags;
} BitmapInfo;  // AndroidBitmapInfo

static JavaVM *vm;
static jclass helper;
static jmethodID m_info, m_size, m_copy_out, m_copy_in, m_data_space, m_compress;

typedef struct Locked {
  struct Locked *next;
  jobject bitmap;  // global reference
  uint8_t *pixels;  // what native code reads and writes
  uint8_t *original;  // as copied out, in the Bitmap's own byte order
  size_t size;
  int swap;  // red and blue swapped between the two
  int count;
} Locked;
static Locked *locked;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

void jnigraphics_init(void *jenv) {
  JNIEnv *env = jenv;
  if (helper) return;
  (*env)->GetJavaVM(env, &vm);
  jclass c = (*env)->FindClass(env, "dev/apksim/NativeBitmaps");
  if (!c) {
    (*env)->ExceptionClear(env);
    fprintf(stderr, "[apksim] no dev.apksim.NativeBitmaps: AndroidBitmap_* will fail\n");
    return;
  }
  m_info = (*env)->GetStaticMethodID(env, c, "info", "(Landroid/graphics/Bitmap;[I)I");
  m_size = (*env)->GetStaticMethodID(env, c, "size", "(Landroid/graphics/Bitmap;)I");
  m_copy_out = (*env)->GetStaticMethodID(env, c, "copyOut", "(Landroid/graphics/Bitmap;Ljava/nio/ByteBuffer;)I");
  m_copy_in = (*env)->GetStaticMethodID(env, c, "copyIn", "(Landroid/graphics/Bitmap;Ljava/nio/ByteBuffer;)I");
  m_data_space = (*env)->GetStaticMethodID(env, c, "dataSpace", "(Landroid/graphics/Bitmap;)I");
  m_compress = (*env)->GetStaticMethodID(env, c, "compress", "(Ljava/nio/ByteBuffer;IIIIIIII)[B");
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    return;
  }
  helper = (*env)->NewGlobalRef(env, c);
#ifndef _WIN32
  hwbuffer_init(env);
#endif
}

// A Java exception from a call of ours is reported and cleared: native code calling the NDK does not expect one.
static int threw(JNIEnv *env, const char *fn) {
  if (!(*env)->ExceptionCheck(env)) return 0;
  fprintf(stderr, "[apksim] %s: ", fn);
  (*env)->ExceptionDescribe(env);
  return 1;
}

static int call_int(JNIEnv *env, const char *fn, jmethodID m, const jvalue *args) {
  jint r = (*env)->CallStaticIntMethodA(env, helper, m, args);
  return threw(env, fn) ? RESULT_JNI_EXCEPTION : r;
}

static void swap_red_blue(uint8_t *p, size_t n) {
  for (size_t i = 0; i + 3 < n; i += 4) {
    uint8_t r = p[i];
    p[i] = p[i + 2];
    p[i + 2] = r;
  }
}

static Locked *find(JNIEnv *env, jobject bitmap, Locked ***link) {
  for (Locked **l = &locked; *l; l = &(*l)->next) {
    if ((*env)->IsSameObject(env, (*l)->bitmap, bitmap)) {
      if (link) *link = l;
      return *l;
    }
  }
  return NULL;
}

static int bm_get_info(JNIEnv *env, jobject bitmap, BitmapInfo *info) {
  if (!env || !bitmap) return RESULT_BAD_PARAMETER;
  if (!helper) return RESULT_JNI_EXCEPTION;
  if (!info) return RESULT_SUCCESS;
  jintArray out = (*env)->NewIntArray(env, 5);
  if (!out) {
    threw(env, "AndroidBitmap_getInfo");
    return RESULT_ALLOCATION_FAILED;
  }
  jvalue a[2] = {{.l = bitmap}, {.l = out}};
  int r = call_int(env, "AndroidBitmap_getInfo", m_info, a);
  if (r == RESULT_SUCCESS) {
    jint v[5];
    (*env)->GetIntArrayRegion(env, out, 0, 5, v);
    if (threw(env, "AndroidBitmap_getInfo")) {
      (*env)->DeleteLocalRef(env, out);
      return RESULT_JNI_EXCEPTION;
    }
    info->width = (uint32_t)v[0];
    info->height = (uint32_t)v[1];
    info->stride = (uint32_t)v[2];
    info->format = v[3];
    info->flags = (uint32_t)v[4];
  }
  (*env)->DeleteLocalRef(env, out);
  return r;
}

static int bm_lock_pixels(JNIEnv *env, jobject bitmap, void **addr) {
  if (!env || !bitmap) return RESULT_BAD_PARAMETER;
  if (!helper) return RESULT_JNI_EXCEPTION;
  pthread_mutex_lock(&lock);
  int r = RESULT_SUCCESS;
  Locked *l = find(env, bitmap, NULL);
  if (!l) {
    jvalue a[2] = {{.l = bitmap}};
    int size = call_int(env, "AndroidBitmap_lockPixels", m_size, a);
    if (size < 0) {
      r = size;
      goto out;
    }
    l = calloc(1, sizeof *l);
    if (l) {
      l->size = (size_t)size;
      l->pixels = malloc(l->size ? l->size : 1);
      l->original = malloc(l->size ? l->size : 1);
    }
    if (!l || !l->pixels || !l->original) {
      r = RESULT_ALLOCATION_FAILED;
      goto fail;
    }
    jobject buf = (*env)->NewDirectByteBuffer(env, l->original, (jlong)l->size);
    if (!buf) {
      threw(env, "AndroidBitmap_lockPixels");
      r = RESULT_ALLOCATION_FAILED;
      goto fail;
    }
    a[1].l = buf;
    int swap = call_int(env, "AndroidBitmap_lockPixels", m_copy_out, a);
    (*env)->DeleteLocalRef(env, buf);
    if (swap < 0) {
      r = swap;
      goto fail;
    }
    l->bitmap = (*env)->NewGlobalRef(env, bitmap);
    if (!l->bitmap) {
      threw(env, "AndroidBitmap_lockPixels");
      r = RESULT_ALLOCATION_FAILED;
      goto fail;
    }
    memcpy(l->pixels, l->original, l->size);
    l->swap = swap;
    if (swap) swap_red_blue(l->pixels, l->size);
    l->next = locked;
    locked = l;
  }
  l->count++;
  if (addr) *addr = l->pixels;
  goto out;
fail:
  if (l) {
    free(l->pixels);
    free(l->original);
    free(l);
  }
out:
  pthread_mutex_unlock(&lock);
  return r;
}

static int bm_unlock_pixels(JNIEnv *env, jobject bitmap) {
  if (!env || !bitmap) return RESULT_BAD_PARAMETER;
  pthread_mutex_lock(&lock);
  int r = RESULT_SUCCESS;
  Locked **link = NULL;
  Locked *l = find(env, bitmap, &link);
  if (!l || --l->count > 0) goto out;  // a device's unlock without a lock only notifies the change
  *link = l->next;
  if (l->swap) swap_red_blue(l->pixels, l->size);
  if (memcmp(l->pixels, l->original, l->size)) {
    jobject buf = (*env)->NewDirectByteBuffer(env, l->pixels, (jlong)l->size);
    if (!buf) {
      threw(env, "AndroidBitmap_unlockPixels");
      r = RESULT_ALLOCATION_FAILED;
    } else {
      jvalue a[2] = {{.l = l->bitmap}, {.l = buf}};
      r = call_int(env, "AndroidBitmap_unlockPixels", m_copy_in, a);
      (*env)->DeleteLocalRef(env, buf);
    }
  }
  (*env)->DeleteGlobalRef(env, l->bitmap);
  free(l->pixels);
  free(l->original);
  free(l);
out:
  pthread_mutex_unlock(&lock);
  return r;
}

// An ADataSpace, not a result: ADATASPACE_UNKNOWN (0) for anything that fails.
static int32_t bm_get_data_space(JNIEnv *env, jobject bitmap) {
  if (!env || !bitmap) return 0;
  if (!helper) return 0;
  jvalue a[1] = {{.l = bitmap}};
  int r = call_int(env, "AndroidBitmap_getDataSpace", m_data_space, a);
  return r < 0 ? 0 : r;
}

// No HardwareBuffer bitmaps here: a device answers this for HARDWARE ones only.
static int bm_get_hardware_buffer(JNIEnv *env, jobject bitmap, void **out) {
  if (out) *out = NULL;
  return RESULT_BAD_PARAMETER;
}

typedef bool (*CompressWrite)(void *context, const void *data, size_t size);

static int bm_compress(const BitmapInfo *info, int32_t data_space, const void *pixels, int32_t format, int32_t quality,
                       void *context, CompressWrite write) {
  if (!info || !pixels || !write || !info->width || !info->height || !vm) return RESULT_BAD_PARAMETER;
  if (!helper) return RESULT_JNI_EXCEPTION;
  int bpp;  // bytes per pixel of the AndroidBitmapFormat
  switch (info->format) {
    case 1: case 10: bpp = 4; break;  // RGBA_8888, RGBA_1010102
    case 4: case 7: bpp = 2; break;  // RGB_565, RGBA_4444
    case 8: bpp = 1; break;  // A_8
    case 9: bpp = 8; break;  // RGBA_F16
    default: return RESULT_BAD_PARAMETER;
  }
  JNIEnv *env = NULL;
  int attached = 0;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
    if ((*vm)->AttachCurrentThread(vm, (void **)&env, NULL) != JNI_OK) return RESULT_JNI_EXCEPTION;
    attached = 1;
  }
  size_t size = (size_t)info->stride * (info->height - 1) + (size_t)info->width * bpp;
  int r;
  jobject buf = (*env)->NewDirectByteBuffer(env, (void *)pixels, (jlong)size);
  if (!buf) {
    threw(env, "AndroidBitmap_compress");
    r = RESULT_ALLOCATION_FAILED;
    goto done;
  }
  jvalue a[9] = {{.l = buf}, {.i = (jint)info->width}, {.i = (jint)info->height}, {.i = (jint)info->stride}, {.i = info->format},
                 {.i = (jint)info->flags}, {.i = data_space}, {.i = format}, {.i = quality}};
  jbyteArray out = (*env)->CallStaticObjectMethodA(env, helper, m_compress, a);
  (*env)->DeleteLocalRef(env, buf);
  if (threw(env, "AndroidBitmap_compress")) {
    r = RESULT_JNI_EXCEPTION;
  } else if (!out) {
    r = RESULT_BAD_PARAMETER;
  } else {
    jsize n = (*env)->GetArrayLength(env, out);
    jbyte *bytes = n ? (*env)->GetByteArrayElements(env, out, NULL) : NULL;
    if (n && !bytes) {
      threw(env, "AndroidBitmap_compress");
      r = RESULT_ALLOCATION_FAILED;
    } else {
      r = n && write(context, bytes, (size_t)n) ? RESULT_SUCCESS : RESULT_JNI_EXCEPTION;
    }
    if (bytes) (*env)->ReleaseByteArrayElements(env, out, bytes, JNI_ABORT);
    (*env)->DeleteLocalRef(env, out);
  }
done:
  if (attached) (*vm)->DetachCurrentThread(vm);
  return r;
}

// ---------------------------------------------------------------- GL
// The one place that decides what answers an app's gl* and egl* calls: the functions of the real GLES library (issues 811
// and 897), never macOS's desktop GL. A context of it is current on a thread when Java's EGL says so (dev.apksim.gl.Gl)
// or native code's own (nativegl.c); both use the same library, so a context either made is current for both. With only
// Java's EGL stand-in, or none, GL calls fail.
static __thread GlesString get_string;  // set: a real context is current on this thread
static __thread int stub_version;
static _Atomic(GlesProc) get_proc;  // the real eglGetProcAddress, once either side has loaded the library
#ifndef __APPLE__
static _Atomic(void *) egl_exports, gles_exports;  // the libEGL and libGLESv2 those functions are in
static void *library_of(void *fn) {
#ifdef _WIN32
  HMODULE module;
  if (fn && GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                              (LPCWSTR)fn, &module)) return module;
  return NULL;
#else
  Dl_info in;
  return fn && dladdr(fn, &in) && in.dli_fname ? dlopen(in.dli_fname, RTLD_LAZY | RTLD_NOLOAD) : NULL;
#endif
}
#endif

void gles_library(GlesProc proc, GlesString string) {
#ifndef __APPLE__
  if (!egl_exports) egl_exports = library_of((void *)proc);
  if (!gles_exports) gles_exports = library_of((void *)string);
#endif
  get_proc = proc;
}
#ifdef __APPLE__
// ANGLE on a Mac hears nothing of a thread that ends. A context left current there stayed so for good, and a display with
// one never ends: after the last eglTerminate its other contexts were still there. ANGLE knows a thread's context by a
// pthread key, and macOS clears a thread's keys in the order they were made, so ours is made as this library is loaded,
// which is before ANGLE is (Gl.load, nativegl_load). Not _tlv_atexit, whose functions exit() runs too.
static pthread_key_t current_key;
static void thread_ended(void *unused) {
  (void)unused;
  gles_lock();
  unsigned (*release)(void) = (unsigned (*)(void))((GlesProc)get_proc)("eglReleaseThread");
  if (release) release();
  gles_unlock();
  get_string = NULL;  // for the destructors of the app's own keys, which come after
}
__attribute__((constructor)) static void make_current_key(void) {
  if (pthread_key_create(&current_key, thread_ended)) current_key = 0;
}
#endif
void gles_set_current(GlesString string) {
  get_string = string;
#ifdef __APPLE__
  if (string && get_proc && current_key) pthread_setspecific(current_key, (void *)1);
#endif
}
int gles_current(void) { return get_string != NULL; }
int gles_stand_in(void) { return !get_string && stub_version; }

JNIEXPORT void JNICALL Java_dev_apksim_gl_Gl_00024Native_bind(JNIEnv *env, jclass c, jlong fn, jlong proc, jint version) {
  if (proc) gles_library((GlesProc)(uintptr_t)proc, (GlesString)(uintptr_t)fn);
  stub_version = version;
  // The stand-in's contexts, and its none, leave one that native code has current on this thread alone.
  if (fn || !nativegl_current()) gles_set_current((GlesString)(uintptr_t)fn);
}

// On a Mac one call at a time goes into ANGLE, Java's and native code's alike (Gl.call says why). Not a Java monitor:
// native code may be in a critical region (GetPrimitiveArrayCritical), where it must call nothing of JNI. There it also
// holds off the collection that a Java thread holding the lock may wait for, so a native call waits 2 s and goes ahead.
#define GL_PATIENCE 2000000000  // ns
#ifdef __APPLE__
static dispatch_semaphore_t gl_free;
static pthread_once_t gl_once = PTHREAD_ONCE_INIT;
static __thread int gl_depth, gl_locked;  // a debug callback comes back here inside a call
static void gl_init(void) { gl_free = dispatch_semaphore_create(1); }
static void gl_lock(int64_t wait) {
  if (gl_depth++) return;
  pthread_once(&gl_once, gl_init);
  gl_locked = !dispatch_semaphore_wait(gl_free, wait ? dispatch_time(DISPATCH_TIME_NOW, wait) : DISPATCH_TIME_FOREVER);
}
void gles_lock(void) { gl_lock(GL_PATIENCE); }
void gles_unlock(void) {
  if (!--gl_depth && gl_locked) dispatch_semaphore_signal(gl_free);
}
#else
// Mesa takes calls from any thread, and an app's go straight to it (gles_enter, Gl.call). The lock is for what is kept
// here about its display: a swap on one thread and the end of the display on another (nativegl.c, externaltex.c).
static pthread_mutex_t gl_mutex = PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP;
static void gl_lock(int64_t wait) {
  (void)wait;
  pthread_mutex_lock(&gl_mutex);
}
void gles_lock(void) { pthread_mutex_lock(&gl_mutex); }
void gles_unlock(void) { pthread_mutex_unlock(&gl_mutex); }
#endif
// The function of this name that takes the place of the library's in Java's calls too, or 0.
JNIEXPORT jlong JNICALL Java_dev_apksim_gl_Gl_00024Native_replacement(JNIEnv *env, jclass c, jstring name, jlong string, jlong proc) {
  const char *chars = (*env)->GetStringUTFChars(env, name, NULL);
  if (!chars) return 0;
  gles_library((GlesProc)(uintptr_t)proc, (GlesString)(uintptr_t)string);
  void *ours = externaltex_function(chars);
  if (!ours) ours = msaaresolve_function(chars);
  jlong fn = (jlong)(uintptr_t)ours;
  (*env)->ReleaseStringUTFChars(env, name, chars);
  return fn;
}
JNIEXPORT void JNICALL Java_dev_apksim_gl_Gl_00024Native_lock(JNIEnv *env, jclass c) { gl_lock(0); }
JNIEXPORT void JNICALL Java_dev_apksim_gl_Gl_00024Native_unlock(JNIEnv *env, jclass c) { gles_unlock(); }

// The process has one display, Java's and every library's. As Android's libEGL does, this counts who initialized it: an
// eglTerminate before the last one's changes nothing, and the last frees the contexts and surfaces that are left.
static pthread_mutex_t users_lock = PTHREAD_MUTEX_INITIALIZER;  // inside gles_lock
static void *users_display;
static int users;

static unsigned initialize(int64_t wait, void *fn, void *display, int *major, int *minor) {
  gl_lock(wait);
  pthread_mutex_lock(&users_lock);
  unsigned ok = ((unsigned (*)(void *, int *, int *))fn)(display, major, minor);
  if (ok) {
    users = display == users_display ? users + 1 : 1;
    users_display = display;
  }
  pthread_mutex_unlock(&users_lock);
  gles_unlock();
  return ok;
}

// [ended]: whether the display went, with every surface and context on it.
static unsigned terminate(int64_t wait, void *fn, void *display, int *ended) {
  void *surfaces = NULL, *images = NULL;
  unsigned ok = 1;
  gl_lock(wait);
  pthread_mutex_lock(&users_lock);
  int ours = display && display == users_display;
  if (!ours || (users && !--users)) {  // another display's answer is the library's: EGL_BAD_DISPLAY
    if (ours) surfaces = nativegl_surfaces_end();
    ok = ((unsigned (*)(void *))fn)(display);
    *ended = ok != 0;
    if (ours) images = externaltex_display_end();
  }
  pthread_mutex_unlock(&users_lock);
  gles_unlock();
  nativegl_surfaces_free(surfaces);
  externaltex_images_free(images);
  return ok;
}

unsigned gles_initialize(void *fn, void *display, int *major, int *minor) { return initialize(GL_PATIENCE, fn, display, major, minor); }
unsigned gles_terminate(void *fn, void *display, int *ended) { return terminate(GL_PATIENCE, fn, display, ended); }

// Java's wait for the lock as long as it takes, as its other calls do.
JNIEXPORT jboolean JNICALL Java_dev_apksim_gl_Gl_00024Native_initialize(JNIEnv *env, jclass c, jlong fn, jlong display, jintArray version) {
  jint v[2] = {0, 0};
  unsigned ok = initialize(0, (void *)(uintptr_t)fn, (void *)(uintptr_t)display, &v[0], &v[1]);
  (*env)->SetIntArrayRegion(env, version, 0, 2, v);
  return ok != 0;
}
// 0: failed, 1: others still use the display, 2: it ended.
JNIEXPORT jint JNICALL Java_dev_apksim_gl_Gl_00024Native_terminate(JNIEnv *env, jclass c, jlong fn, jlong display) {
  int ended = 0;
  if (!terminate(0, (void *)(uintptr_t)fn, (void *)(uintptr_t)display, &ended)) return 0;
  return ended ? 2 : 1;
}

// The library's function of this name, loading the library if native code has one of its own (nativegl.c).
// Linux's libEGL is libglvnd's, whose eglGetProcAddress makes a function that does nothing for any gl* name it does not
// know. Its libGLESv2 exports OpenGL ES 3.2, so another name is asked for only if it ends as an extension's does (OES,
// NV). Of those it may still say yes to one the driver lacks: as in EGL's specification, the extension list decides.
// EGL's own names are libEGL's exports, and an extension's come from eglGetProcAddress, which knows them.
void *gles_library_function(const char *name) {
  GlesProc proc = get_proc;
  if (!proc && nativegl_load()) proc = get_proc;
  if (!proc) return NULL;
#ifndef __APPLE__
  if (is_egl(name)) {
    void *fn = egl_exports ? dlsym(egl_exports, name) : NULL;
    if (fn) return fn;
  } else if (gles_exports) {
    void *fn = dlsym(gles_exports, name);
    if (fn || !is_extension(name)) return fn;
  }
#endif
  return proc(name);
}

#ifndef _WIN32
// What a call by that name goes to: an external texture's calls are ours (externaltex.c), and on the Mac a few framebuffer
// functions (msaaresolve.c). No name is in both.
static void *gles_function(const char *name) {
  void *ours = externaltex_function(name);
  if (!ours) ours = msaaresolve_function(name);
  return ours ? ours : gles_library_function(name);
}

int gles_has(const char *name) {
  if (name) return gles_function(name) != NULL;
  return get_proc != NULL || nativegl_load();
}

// The calls that wait for the GPU, perhaps for what another thread has yet to submit, with the number of the argument
// that asks for a flush; -1: they always flush.
static const struct { const char *name; signed char flags; } waits[] = {
    {"glFinish", -1}, {"eglWaitClient", -1}, {"eglWaitGL", -1}, {"glClientWaitSync", 1}, {"eglClientWaitSync", 2}, {"eglClientWaitSyncKHR", 2},
};

// GL needs a context current on this thread. Without one a device ignores the call; ANGLE crashed on a thread that had
// never called EGL, whose state its GL functions read unchecked. EGL needs only the library.
void *gles_target(const char *name, GlesCall *call) {
  if (is_gl(name) ? !get_string : !nativegl_load()) return NULL;
  void *fn = call->fn;
  if (!fn) {
    call->args = gles_args(name);
    for (size_t i = 0; i < sizeof waits / sizeof waits[0]; i++) {
      if (!strcmp(name, waits[i].name)) call->waits = (char)(i + 1);
    }
    fn = gles_function(name);
    call->fn = fn ? fn : (void *)-1;
  }
  return fn == (void *)-1 ? NULL : fn;
}

// The arguments as the host's C code takes them. Linux has Android's calling convention. macOS wants an argument
// narrower than an int extended to one, where Android leaves the rest of its register alone, and packs what goes on the
// stack, where Android gives each eight bytes; gles_args has the functions this matters for (native/gles_abi.h).
int gles_enter(const GlesCall *call, uint64_t *x, const uint64_t *stack, uint64_t *out) {
#ifdef __APPLE__
  if (call->args) {
    size_t n = 0, at = 0;
    for (const char *a = call->args; *a; a++) {
      if (*a == 'f') continue;  // in a register of its own
      uint64_t v = n < STUB_REGISTERS ? x[n] : stack[n - STUB_REGISTERS];
      size_t size = *a == 'p' ? 8 : *a == 'i' ? 4 : *a == 'h' || *a == 's' ? 2 : 1;
      v = *a == 'b' ? (uint8_t)v : *a == 'c' ? (uint32_t)(int8_t)v : *a == 'h' ? (uint16_t)v : *a == 's' ? (uint32_t)(int16_t)v : v;
      if (n < STUB_REGISTERS) {
        x[n++] = v;
        continue;
      }
      n++;
      at = (at + size - 1) & ~(size - 1);
      memcpy((char *)out + at, &v, size);
      at += size;
    }
  } else
#endif
  memcpy(out, stack, GLES_STACK * sizeof *out);
#ifdef __APPLE__
  gles_lock();
  if (!call->waits) return 1;
  // Only their flush is locked (Gl.call does the same).
  int flags = waits[call->waits - 1].flags;
  void (*flush)(void) = (void (*)(void))((GlesProc)get_proc)("glFlush");
  if ((flags < 0 || (x[flags] & 1 /* GL_SYNC_FLUSH_COMMANDS_BIT, and EGL's */)) && get_string && flush) flush();
  if (flags >= 0) x[flags] &= ~1ull;
  gles_unlock();
#endif
  return 0;
}

// Its strings are the real library's. With the EGL stand-in only GL_VERSION is known.
static const unsigned char *gl_get_string(unsigned name) {
  if (get_string) return externaltex_string(name, get_string(name));
  if (name != 0x1f02 /* GL_VERSION */) return NULL;
  if (stub_version == 2) return (const unsigned char *)"OpenGL ES 2.0 (apksim stub)";
  if (stub_version == 3) return (const unsigned char *)"OpenGL ES 3.0 (apksim stub)";
  return NULL;
}

#endif
void *jnigraphics_lookup(const char *name) {
#ifndef _WIN32
  if (!strcmp(name, "glGetString")) return (void *)gl_get_string;
  void *buffers = hwbuffer_lookup(name);
  if (buffers) return buffers;
#endif
  if (strncmp(name, "AndroidBitmap_", 14)) return NULL;
  static const struct { const char *name; void *fn; } table[] = {
      {"getInfo", (void *)bm_get_info}, {"lockPixels", (void *)bm_lock_pixels}, {"unlockPixels", (void *)bm_unlock_pixels},
      {"getDataSpace", (void *)bm_get_data_space}, {"getHardwareBuffer", (void *)bm_get_hardware_buffer},
      {"compress", (void *)bm_compress},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name + 14, table[i].name)) return table[i].fn;
  }
  return NULL;
}
