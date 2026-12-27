// libandroid's AHardwareBuffer_* for loaded ELF code, on macOS and Linux alike: a buffer is a
// dev.apksim.video.GraphicFrame, the memory a HardwareBuffer, an Image and a SurfaceTexture hold, and its
// AHardwareBuffer is made at the first call that asks for one and goes with it. On the Mac native/externaltex.c makes
// textures of them (EGLImage). Buffers have rows without padding; their bytes run R, G, B, A, as on a device, once
// something reads them (a frame drawn here is a Bitmap's bytes, blue first on a Mac, until then). There is no fence to
// wait for, and no sending one to another process (AHardwareBuffer_sendHandleToUnixSocket is a missing import).
#include <errno.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "elfloader.h"

typedef struct {
  uint32_t width, height, layers, format;
  uint64_t usage;
  uint32_t stride, reserved0;
  uint64_t reserved1;
} BufferDesc;  // AHardwareBuffer_Desc
typedef struct {
  uint32_t count;
  struct { void *data; uint32_t pixel_stride, row_stride; } planes[4];
} BufferPlanes;  // AHardwareBuffer_Planes

enum { MAGIC = 0x41484246, FORMAT_YCBCR_420_888 = 0x23 };
struct HwBuffer {
  uint32_t magic;
  jobject frame;   // global reference to the GraphicFrame
  jobject buffer;  // global reference to its ByteBuffer. It does not keep the memory: the frame's last release may free that
  uint8_t *pixels;
  size_t size;
  BufferDesc desc;
  uint64_t id;
  int bgra;              // under `lock`, with the pixels' order
  pthread_mutex_t lock;  // held for no call of JNI: a GL thread takes it under the library's lock
};

static JavaVM *vm;
static jclass frames;
static jmethodID m_describe, m_allocated, m_peer, m_pixels, m_retain, m_release, m_to_java;

// The class only, at the load of a library: its methods are looked up, and it is initialized, at the first use.
void hwbuffer_init(void *jenv) {
  JNIEnv *env = jenv;
  if (frames) return;
  (*env)->GetJavaVM(env, &vm);
  jclass c = (*env)->FindClass(env, "dev/apksim/video/GraphicFrame");
  if (c) frames = (*env)->NewGlobalRef(env, c);
  else (*env)->ExceptionClear(env);
}

static int threw(JNIEnv *env) {
  if (!(*env)->ExceptionCheck(env)) return 0;
  fprintf(stderr, "[apksim] AHardwareBuffer: ");
  (*env)->ExceptionDescribe(env);
  return 1;
}

static pthread_key_t attached_key;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int have_methods;
static void detach_thread(void *unused) {
  (void)unused;
  (*vm)->DetachCurrentThread(vm);
}
static JNIEnv *thread_env(void) {
  JNIEnv *env = NULL;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK) return env;
  if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, NULL) != JNI_OK) return NULL;
  pthread_setspecific(attached_key, (void *)1);
  return env;
}
static void find_methods(void) {
  pthread_key_create(&attached_key, detach_thread);
  JNIEnv *env = thread_env();
  if (!env) return;
#define FRAME "Ldev/apksim/video/GraphicFrame;"
  m_describe = (*env)->GetStaticMethodID(env, frames, "describe", "(Landroid/hardware/HardwareBuffer;[J)" FRAME);
  if (m_describe) m_allocated = (*env)->GetStaticMethodID(env, frames, "allocated", "(IIIIJ[J)" FRAME);
  if (m_allocated) m_peer = (*env)->GetMethodID(env, frames, "peer", "(J)J");
  if (m_peer) m_pixels = (*env)->GetMethodID(env, frames, "pixels", "([Z)Ljava/nio/ByteBuffer;");
  if (m_pixels) m_retain = (*env)->GetMethodID(env, frames, "retain", "()" FRAME);
  if (m_retain) m_release = (*env)->GetMethodID(env, frames, "release", "()V");
  if (m_release) m_to_java = (*env)->GetMethodID(env, frames, "toHardwareBuffer", "()Landroid/hardware/HardwareBuffer;");
  have_methods = !threw(env) && m_to_java;
}
static JNIEnv *env_for_call(void) {
  if (!frames) return NULL;
  pthread_once(&once, find_methods);
  return have_methods ? thread_env() : NULL;
}

static HwBuffer *valid(HwBuffer *b) { return b && b->magic == MAGIC ? b : NULL; }

static void destroy(JNIEnv *env, HwBuffer *b) {
  b->magic = 0;
  if (b->buffer) (*env)->DeleteGlobalRef(env, b->buffer);
  if (b->frame) (*env)->DeleteGlobalRef(env, b->frame);
  pthread_mutex_destroy(&b->lock);
  free(b);
}

// The one AHardwareBuffer of a frame that Java described in [d].
static HwBuffer *of_frame(JNIEnv *env, jobject frame, jlongArray d) {
  jlong v[7];
  (*env)->GetLongArrayRegion(env, d, 0, 7, v);
  if (v[0]) return (HwBuffer *)(uintptr_t)v[0];
  HwBuffer *b = calloc(1, sizeof *b);
  if (!b) return NULL;
  pthread_mutex_init(&b->lock, NULL);
  b->desc = (BufferDesc){(uint32_t)v[1], (uint32_t)v[2], (uint32_t)v[3], (uint32_t)v[4], (uint64_t)v[5], (uint32_t)v[1], 0, 0};
  b->id = (uint64_t)v[6];
  jbooleanArray order = (*env)->NewBooleanArray(env, 1);
  jvalue pixel_args[] = {{.l = order}};
  jobject buffer = order ? (*env)->CallObjectMethodA(env, frame, m_pixels, pixel_args) : NULL;
  jboolean bgra = 0;
  if (!threw(env) && buffer) {
    (*env)->GetBooleanArrayRegion(env, order, 0, 1, &bgra);
    b->bgra = bgra;
    b->pixels = (*env)->GetDirectBufferAddress(env, buffer);
    b->size = (size_t)(*env)->GetDirectBufferCapacity(env, buffer);
    b->buffer = (*env)->NewGlobalRef(env, buffer);
    b->frame = (*env)->NewGlobalRef(env, frame);
  }
  if (order) (*env)->DeleteLocalRef(env, order);
  if (buffer) (*env)->DeleteLocalRef(env, buffer);
  if (!b->pixels || !b->buffer || !b->frame) {
    destroy(env, b);
    return NULL;
  }
  b->magic = MAGIC;
  jvalue peer_args[] = {{.j = (jlong)(uintptr_t)b}};
  jlong kept = (*env)->CallLongMethodA(env, frame, m_peer, peer_args);
  if (threw(env) || kept != (jlong)(uintptr_t)b) {  // another thread was first
    destroy(env, b);
    return (HwBuffer *)(uintptr_t)kept;
  }
  return b;
}

// Java's lock on the frame is held: the order of the pixels and what Java knows of it change together.
JNIEXPORT void JNICALL Java_dev_apksim_video_GraphicFrame_toRgba(JNIEnv *env, jclass c, jlong peer) {
  HwBuffer *b = valid((HwBuffer *)(uintptr_t)peer);
  if (!b) return;
  pthread_mutex_lock(&b->lock);
  if (b->bgra) {
    uint32_t *p = (uint32_t *)b->pixels;
    for (size_t i = 0, n = b->size / 4; i < n; i++) p[i] = (p[i] & 0xff00ff00u) | ((p[i] >> 16) & 0xff) | ((p[i] & 0xff) << 16);
    b->bgra = 0;
  }
  pthread_mutex_unlock(&b->lock);
}

JNIEXPORT void JNICALL Java_dev_apksim_video_GraphicFrame_freePeer(JNIEnv *env, jclass c, jlong peer) {
  HwBuffer *b = valid((HwBuffer *)(uintptr_t)peer);
  if (b) destroy(env, b);
}

static HwBuffer *hb_from_java(JNIEnv *env, jobject buffer) {
  if (!env || !buffer || !env_for_call()) return NULL;
  jlongArray d = (*env)->NewLongArray(env, 7);
  if (!d) return threw(env), NULL;
  jvalue args[] = {{.l = buffer}, {.l = d}};
  jobject frame = (*env)->CallStaticObjectMethodA(env, frames, m_describe, args);
  HwBuffer *b = threw(env) || !frame ? NULL : of_frame(env, frame, d);
  if (frame) (*env)->DeleteLocalRef(env, frame);
  (*env)->DeleteLocalRef(env, d);
  return b;
}

static jobject hb_to_java(JNIEnv *env, HwBuffer *b) {
  if (!env || !valid(b)) return NULL;
  jobject java = (*env)->CallObjectMethodA(env, b->frame, m_to_java, NULL);
  return threw(env) ? NULL : java;
}

static int hb_allocate(const BufferDesc *d, HwBuffer **out) {
  JNIEnv *env = env_for_call();
  if (!d || !out) return -EINVAL;
  *out = NULL;
  if (!env) return -ENOMEM;
  jlongArray of = (*env)->NewLongArray(env, 7);
  if (!of) return threw(env), -ENOMEM;
  jvalue args[] = {{.i = (jint)d->width}, {.i = (jint)d->height}, {.i = (jint)d->layers},
                   {.i = (jint)d->format}, {.j = (jlong)d->usage}, {.l = of}};
  jobject frame = (*env)->CallStaticObjectMethodA(env, frames, m_allocated, args);
  if (!threw(env) && frame) *out = of_frame(env, frame, of);
  if (frame) (*env)->DeleteLocalRef(env, frame);
  (*env)->DeleteLocalRef(env, of);
  return *out ? 0 : -EINVAL;
}

// References come and go while an app's own exception is pending, too: it is held during our call and thrown again after,
// as nativegl.c does.
static jthrowable hold(JNIEnv *env) {
  jthrowable app = (*env)->ExceptionOccurred(env);
  if (app) (*env)->ExceptionClear(env);
  return app;
}
static void let_go(JNIEnv *env, jthrowable app) {
  if (!app) return;
  (*env)->Throw(env, app);
  (*env)->DeleteLocalRef(env, app);
}

void hwbuffer_acquire(HwBuffer *b) {
  JNIEnv *env = env_for_call();
  if (!env || !valid(b)) return;
  jthrowable app = hold(env);
  jobject same = (*env)->CallObjectMethodA(env, b->frame, m_retain, NULL);
  if (!threw(env) && same) (*env)->DeleteLocalRef(env, same);
  let_go(env, app);
}

void hwbuffer_release(HwBuffer *b) {
  JNIEnv *env = env_for_call();
  if (!env || !valid(b)) return;
  jthrowable app = hold(env);
  jobject frame = (*env)->NewLocalRef(env, b->frame);  // the call may free b
  (*env)->CallVoidMethodA(env, frame, m_release, NULL);
  threw(env);
  (*env)->DeleteLocalRef(env, frame);
  let_go(env, app);
}

int hwbuffer_pixels(HwBuffer *b, HwPixels *out) {
  if (!valid(b)) return 0;
  pthread_mutex_lock(&b->lock);
  *out = (HwPixels){b->pixels, (int)b->desc.width, (int)b->desc.height, (int)b->desc.format, b->bgra};
  return 1;
}
void hwbuffer_pixels_done(HwBuffer *b) { pthread_mutex_unlock(&b->lock); }

static void hb_describe(const HwBuffer *b, BufferDesc *out) {
  if (out && valid((HwBuffer *)b)) *out = b->desc;
}

static int bytes_per_pixel(uint32_t format) {
  switch (format) {
    case 0x1: case 0x2: case 0x2b: case 0x31: case 0x32: case 0x33: return 4;
    case 0x3: return 3;
    case 0x4: case 0x30: return 2;
    case 0x16: case 0x34: return 8;
    case 0x21: case 0x35: case 0x38: return 1;
    default: return 0;
  }
}

// What Java and native code have is the same memory, so a lock only sees to the order of its bytes.
static int hb_lock(HwBuffer *b, uint64_t usage, int32_t fence, const void *rect, void **out) {
  (void)rect;
  (void)fence;
  if (!valid(b) || !out || !(usage & 0xff)) return -EINVAL;  // some CPU use must be asked for
  JNIEnv *env = env_for_call();
  if (!env) return -EINVAL;
  // Through Java, which keeps its own note of the order.
  static jmethodID rgba;
  if (!rgba) rgba = (*env)->GetMethodID(env, frames, "rgba", "()Ljava/nio/ByteBuffer;");
  jobject view = rgba ? (*env)->CallObjectMethodA(env, b->frame, rgba, NULL) : NULL;
  if (threw(env) || !view) return -EINVAL;
  (*env)->DeleteLocalRef(env, view);
  *out = b->pixels;
  return 0;
}

static int hb_lock_info(HwBuffer *b, uint64_t usage, int32_t fence, const void *rect, void **out, int32_t *pixel, int32_t *stride) {
  int r = hb_lock(b, usage, fence, rect, out);
  if (r) return r;
  int size = bytes_per_pixel(b->desc.format);
  if (pixel) *pixel = size ? size : -1;
  if (stride) *stride = size ? (int32_t)(size * b->desc.stride) : -1;
  return 0;
}

static int hb_lock_planes(HwBuffer *b, uint64_t usage, int32_t fence, const void *rect, BufferPlanes *out) {
  void *p;
  if (!out) return -EINVAL;
  int r = hb_lock(b, usage, fence, rect, &p);
  if (r) return r;
  uint32_t w = b->desc.width, h = b->desc.height, size = (uint32_t)bytes_per_pixel(b->desc.format);
  if (b->desc.format == FORMAT_YCBCR_420_888) {  // Y, then U and V interleaved
    uint8_t *uv = (uint8_t *)p + (size_t)w * h;
    *out = (BufferPlanes){3, {{p, 1, w}, {uv, 2, (w + 1) / 2 * 2}, {uv + 1, 2, (w + 1) / 2 * 2}}};
  } else {
    *out = (BufferPlanes){1, {{p, size, size * w}}};
  }
  return 0;
}

static int hb_unlock(HwBuffer *b, int32_t *fence) {
  if (!valid(b)) return -EINVAL;
  if (fence) *fence = -1;
  return 0;
}

static int hb_get_id(const HwBuffer *b, uint64_t *id) {
  if (!id || !valid((HwBuffer *)b)) return -EINVAL;
  *id = b->id;
  return 0;
}

static int hb_is_supported(const BufferDesc *d) {
  return d && d->width && d->height && d->layers && d->width <= 16384 && d->height <= 16384 &&
         (bytes_per_pixel(d->format) || d->format == FORMAT_YCBCR_420_888);
}

void *hwbuffer_lookup(const char *name) {
  static const struct { const char *name; void *fn; } table[] = {
      {"fromHardwareBuffer", (void *)hb_from_java}, {"toHardwareBuffer", (void *)hb_to_java}, {"allocate", (void *)hb_allocate},
      {"acquire", (void *)hwbuffer_acquire}, {"release", (void *)hwbuffer_release}, {"describe", (void *)hb_describe},
      {"lock", (void *)hb_lock}, {"lockAndGetInfo", (void *)hb_lock_info}, {"lockPlanes", (void *)hb_lock_planes},
      {"unlock", (void *)hb_unlock}, {"getId", (void *)hb_get_id}, {"isSupported", (void *)hb_is_supported},
  };
  if (!frames || strncmp(name, "AHardwareBuffer_", 16)) return NULL;
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name + 16, table[i].name)) return table[i].fn;
  }
  return NULL;
}
