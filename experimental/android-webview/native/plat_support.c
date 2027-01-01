/*
 * Minimal Android arm64 libwebviewchromium_plat_support.so shim for the offline Android WebView
 * experiment. Standalone Android WebView APKs link against NDK libraries directly and call
 * System.loadLibrary("webviewchromium_plat_support") during WebViewChromiumFactoryProvider startup
 * to register the platform draw function tables on DrawFunctor, DrawGLFunctor and GraphicsUtils.
 *
 * Returning NULL from AwDrawSWFunctionTable.access_pixels selects Chromium's standard
 * AndroidBitmap_lockPixels + Canvas.drawBitmap software rasterization path without depending on
 * device-private libhwui.so / SkCanvas internals.
 */
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/resource.h>

static int query_render_mode(void) {
  return 0; /* AW_DRAW_FN_RENDER_MODE_OPENGL_ES */
}

static int create_functor(void *data, void *callbacks) {
  (void)data;
  (void)callbacks;
  return 0;
}

static int create_functor_v3(void *data, int version, void *callbacks) {
  (void)data;
  (void)version;
  (void)callbacks;
  return 0;
}

static void release_functor(int functor) {
  (void)functor;
}

struct aw_draw_fn_table {
  int version;
  int (*query_render_mode)(void);
  int (*create_functor)(void *, void *);
  void (*release_functor)(int);
  int (*create_functor_v3)(void *, int, void *);
};

static struct aw_draw_fn_table g_draw_fn_table = {
    3,
    query_render_mode,
    create_functor,
    release_functor,
    create_functor_v3,
};

static jlong JNICALL draw_functor_get_table(JNIEnv *env, jclass clazz) {
  (void)env;
  (void)clazz;
  return (jlong)(intptr_t)&g_draw_fn_table;
}

struct gl_functor_handle {
  void *reserved;
  jlong view_context;
};

static int g_raised_nofile;
static jlong g_draw_gl_function;

static void raise_file_number_limit(void) {
  if (g_raised_nofile) return;
  g_raised_nofile = 1;
  struct rlimit rl;
  if (getrlimit(RLIMIT_NOFILE, &rl) == 0 && rl.rlim_cur < rl.rlim_max) {
    rl.rlim_cur = rl.rlim_max;
    (void)setrlimit(RLIMIT_NOFILE, &rl);
  }
}

static jlong JNICALL create_gl_functor(JNIEnv *env, jclass clazz, jlong view_context) {
  (void)env;
  (void)clazz;
  raise_file_number_limit();
  struct gl_functor_handle *h = (struct gl_functor_handle *)calloc(1, sizeof(*h));
  if (!h) return 0;
  h->view_context = view_context;
  return (jlong)(intptr_t)h;
}

static void JNICALL destroy_gl_functor(JNIEnv *env, jclass clazz, jlong functor) {
  (void)env;
  (void)clazz;
  free((void *)(intptr_t)functor);
}

static void JNICALL set_chromium_aw_draw_gl_function(JNIEnv *env, jclass clazz, jlong fn) {
  (void)env;
  (void)clazz;
  g_draw_gl_function = fn;
}

static void *sw_access_pixels(JNIEnv *env, jobject canvas) {
  (void)env;
  (void)canvas;
  return NULL;
}

static void sw_release_pixels(void *pixels) {
  (void)pixels;
}

struct aw_draw_sw_table {
  int version;
  void *(*access_pixels)(JNIEnv *, jobject);
  void (*release_pixels)(void *);
};

static struct aw_draw_sw_table g_draw_sw_table = {
    1,
    sw_access_pixels,
    sw_release_pixels,
};

static intptr_t gb_create(int w, int h) {
  (void)w;
  (void)h;
  return 0;
}

static void gb_release(intptr_t buffer_id) {
  (void)buffer_id;
}

static int gb_map(intptr_t buffer_id, int mode, void **addr) {
  (void)buffer_id;
  (void)mode;
  (void)addr;
  return -38; /* -ENOSYS */
}

static void *gb_get_native_buffer(intptr_t buffer_id) {
  (void)buffer_id;
  return NULL;
}

static int gb_unmap(intptr_t buffer_id) {
  (void)buffer_id;
  return -38;
}

static unsigned int gb_get_stride(intptr_t buffer_id) {
  (void)buffer_id;
  return 0;
}

struct aw_draw_gl_table {
  int version;
  intptr_t (*create_graphic_buffer)(int, int);
  void (*release_graphic_buffer)(intptr_t);
  int (*map)(intptr_t, int, void **);
  void *(*get_native_buffer)(intptr_t);
  int (*unmap)(intptr_t);
  unsigned int (*get_stride)(intptr_t);
};

static struct aw_draw_gl_table g_draw_gl_table = {
    1,
    gb_create,
    gb_release,
    gb_map,
    gb_get_native_buffer,
    gb_unmap,
    gb_get_stride,
};

static jlong JNICALL get_draw_sw_table(JNIEnv *env, jclass clazz) {
  (void)env;
  (void)clazz;
  return (jlong)(intptr_t)&g_draw_sw_table;
}

static jlong JNICALL get_draw_gl_table(JNIEnv *env, jclass clazz) {
  (void)env;
  (void)clazz;
  return (jlong)(intptr_t)&g_draw_gl_table;
}

static int register_optional(JNIEnv *env, const char *name, const JNINativeMethod *methods, jint count, int required) {
  jclass clazz = (*env)->FindClass(env, name);
  if (!clazz) {
    (*env)->ExceptionClear(env);
    return required ? -1 : 0;
  }
  int rc = (*env)->RegisterNatives(env, clazz, methods, count);
  (*env)->DeleteLocalRef(env, clazz);
  return rc < 0 ? -1 : 0;
}

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
  (void)reserved;
  (void)g_draw_gl_function;
  JNIEnv *env = NULL;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_4) != JNI_OK || !env) {
    return JNI_ERR;
  }
  static const JNINativeMethod draw_functor_methods[] = {
      {"nativeGetFunctionTable", "()J", (void *)draw_functor_get_table},
  };
  static const JNINativeMethod draw_gl_functor_methods[] = {
      {"nativeCreateGLFunctor", "(J)J", (void *)create_gl_functor},
      {"nativeDestroyGLFunctor", "(J)V", (void *)destroy_gl_functor},
      {"nativeSetChromiumAwDrawGLFunction", "(J)V", (void *)set_chromium_aw_draw_gl_function},
  };
  static const JNINativeMethod graphics_utils_methods[] = {
      {"nativeGetDrawSWFunctionTable", "()J", (void *)get_draw_sw_table},
      {"nativeGetDrawGLFunctionTable", "()J", (void *)get_draw_gl_table},
  };
  if (register_optional(env, "com/android/webview/chromium/DrawFunctor", draw_functor_methods, 1, 1) < 0) {
    return JNI_ERR;
  }
  if (register_optional(env, "com/android/webview/chromium/DrawGLFunctor", draw_gl_functor_methods, 3, 0) < 0) {
    return JNI_ERR;
  }
  if (register_optional(env, "com/android/webview/chromium/GraphicsUtils", graphics_utils_methods, 2, 1) < 0) {
    return JNI_ERR;
  }
  return JNI_VERSION_1_4;
}
