// CPU-backed NDK window for Flutter's AndroidSurfaceSoftware. The Java Surface is
// the identity, not a pointer to Android's absent native compositor.
#include <jni.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "elfloader.h"

typedef struct {
  int32_t width, height, stride, format;
  void *bits;
  uint32_t reserved[6];
} Buffer;

typedef struct {
  JavaVM *vm;
  jobject surface;
  jclass bridge;
  jmethodID size, post;
  atomic_int refs, locked;
  void *pixels;
  uint32_t *bgra;
  int width, height;
} Window;

static JNIEnv *environment(Window *w, int *attached) {
  JNIEnv *e = NULL;
  *attached = (*w->vm)->GetEnv(w->vm, (void **)&e, JNI_VERSION_1_6) == JNI_EDETACHED;
  if (*attached && (*w->vm)->AttachCurrentThreadAsDaemon(w->vm, (void **)&e, NULL)) return NULL;
  return e;
}

static Window *from_surface(JNIEnv *e, jobject surface) {
  if (!surface) return NULL;
  jclass bridge = (*e)->FindClass(e, "dev/apksim/video/VideoSurfaces");
  if (!bridge) return NULL;
  Window *w = calloc(1, sizeof *w);
  if (!w) { (*e)->DeleteLocalRef(e, bridge); return NULL; }
  (*e)->GetJavaVM(e, &w->vm);
  w->size = (*e)->GetStaticMethodID(e, bridge, "nativeSize", "(Landroid/view/Surface;)J");
  if (w->size) w->post = (*e)->GetStaticMethodID(e, bridge, "postPixels", "(Landroid/view/Surface;IILjava/nio/ByteBuffer;)V");
  if (w->post) w->bridge = (*e)->NewGlobalRef(e, bridge);
  if (w->bridge) w->surface = (*e)->NewGlobalRef(e, surface);
  (*e)->DeleteLocalRef(e, bridge);
  if (!w->surface) {
    if (w->bridge) (*e)->DeleteGlobalRef(e, w->bridge);
    free(w);
    return NULL;
  }
  atomic_init(&w->refs, 1);
  atomic_init(&w->locked, 0);
  return w;
}

static void acquire(Window *w) { if (w) atomic_fetch_add(&w->refs, 1); }
static void release(Window *w) {
  if (!w || atomic_fetch_sub(&w->refs, 1) != 1) return;
  int attached;
  JNIEnv *e = environment(w, &attached);
  if (e) {
    (*e)->DeleteGlobalRef(e, w->surface);
    (*e)->DeleteGlobalRef(e, w->bridge);
    if (attached) (*w->vm)->DetachCurrentThread(w->vm);
  }
  free(w->pixels);
  free(w->bgra);
  free(w);
}

static uint64_t size_of(Window *w) {
  if (!w) return 0;
  int attached;
  JNIEnv *e = environment(w, &attached);
  if (!e) return 0;
  jlong size = (*e)->CallStaticLongMethod(e, w->bridge, w->size, w->surface);
  if ((*e)->ExceptionCheck(e)) { (*e)->ExceptionDescribe(e); size = 0; }
  if (attached) (*w->vm)->DetachCurrentThread(w->vm);
  return size;
}
static int width(Window *w) { return size_of(w) >> 32; }
static int height(Window *w) { return (int)size_of(w); }
static int format(Window *w) { return w ? 1 : -1; } // RGBA_8888

static int lock_buffer(Window *w, Buffer *out, int32_t *dirty) {
  int expected = 0;
  if (!w || !out || !atomic_compare_exchange_strong(&w->locked, &expected, 1)) return -1;
  uint64_t size = size_of(w);
  int x = size >> 32, y = (int)size;
  if (x <= 0 || y <= 0 || x > 16384 || y > 16384 || x*y > 33554432) goto fail;
  if (w->width != x || w->height != y) {
    void *pixels = calloc(x*y, 4);
    if (!pixels) goto fail;
    uint32_t *bgra = malloc((size_t)x * y * 4);
    if (!bgra) { free(pixels); goto fail; }
    free(w->pixels);
    free(w->bgra);
    w->pixels = pixels;
    w->bgra = bgra;
    w->width = x;
    w->height = y;
  }
  if (dirty) { dirty[0] = dirty[1] = 0; dirty[2] = x; dirty[3] = y; }
  acquire(w);
  *out = (Buffer){x, y, x, 1, w->pixels, {0}};
  return 0;
fail:
  atomic_store(&w->locked, 0);
  return -1;
}

static int post_buffer(Window *w) {
  int expected = 1;
  if (!w || !atomic_compare_exchange_strong(&w->locked, &expected, 2)) return -1;
  int attached, result = -1;
  JNIEnv *e = environment(w, &attached);
  if (e) {
    // The NDK buffer is RGBA, but the Mac bitmap backend copies little-endian
    // ARGB (BGRA bytes). Preserve Flutter's buffer for partial redraws.
    const uint32_t *rgba = w->pixels;
    for (int i = 0; i < w->width * w->height; ++i) {
      uint32_t pixel = rgba[i];
      w->bgra[i] = (pixel & 0xff00ff00u) | ((pixel & 0xffu) << 16) | ((pixel >> 16) & 0xffu);
    }
    jobject data = (*e)->NewDirectByteBuffer(e, w->bgra, (jlong)w->width*w->height*4);
    if (data) {
      (*e)->CallStaticVoidMethod(e, w->bridge, w->post, w->surface, w->width, w->height, data);
      (*e)->DeleteLocalRef(e, data);
      result = 0;
    }
    if ((*e)->ExceptionCheck(e)) { (*e)->ExceptionDescribe(e); result = -1; }
    if (attached) (*w->vm)->DetachCurrentThread(w->vm);
  }
  atomic_store(&w->locked, 0);
  release(w);
  return result;
}

void *window_lookup(const char *name) {
  if (strncmp(name, "ANativeWindow_", 14) || !flutter_software_enabled()) return NULL;
  static const struct { const char *name; void *fn; } table[] = {
    {"ANativeWindow_fromSurface", (void *)from_surface}, {"ANativeWindow_acquire", (void *)acquire},
    {"ANativeWindow_release", (void *)release}, {"ANativeWindow_getWidth", (void *)width},
    {"ANativeWindow_getHeight", (void *)height}, {"ANativeWindow_getFormat", (void *)format},
    {"ANativeWindow_lock", (void *)lock_buffer}, {"ANativeWindow_unlockAndPost", (void *)post_buffer},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++)
    if (!strcmp(name, table[i].name)) return table[i].fn;
  return NULL;
}
