// android.app.NativeActivity's framework natives and libandroid's ANativeActivity_* functions (issue 1144): one
// ANativeActivity and callback table per activity, the library's entry point called with the saved state, and the
// lifecycle and window callbacks as Java's calls come. The library is loaded by ElfLoader through the existing ELF
// loader; its Module handle is passed to create(). AInputQueue and Vulkan stay out of scope here
// (AConfiguration_* lives in aconfig.c).
//
// Every callback comes on the main thread, from the framework's own calls. The ANativeWindow is the window's Surface's
// (nativegl.c), and a reference to it is held from onNativeWindowCreated until onNativeWindowDestroyed returned, as
// AOSP does. An app's thread that keeps the window longer needs a reference of its own (ANativeWindow_acquire); that one
// stays valid, with a Surface nothing shows any more, so ANativeWindow_lock fails and a late frame goes nowhere.
#include <jni.h>
#include <limits.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "elfloader.h"
#include "jniutf.h"

typedef struct ANativeActivity ANativeActivity;

// android/native_activity.h (the NDK's ABI), copied because the host build does not include the NDK's headers.
typedef struct ANativeActivityCallbacks {
  void (*onStart)(ANativeActivity *);
  void (*onResume)(ANativeActivity *);
  void *(*onSaveInstanceState)(ANativeActivity *, size_t *);
  void (*onPause)(ANativeActivity *);
  void (*onStop)(ANativeActivity *);
  void (*onDestroy)(ANativeActivity *);
  void (*onWindowFocusChanged)(ANativeActivity *, int);
  void (*onNativeWindowCreated)(ANativeActivity *, void *);
  void (*onNativeWindowResized)(ANativeActivity *, void *);
  void (*onNativeWindowRedrawNeeded)(ANativeActivity *, void *);
  void (*onNativeWindowDestroyed)(ANativeActivity *, void *);
  void (*onInputQueueCreated)(ANativeActivity *, void *);
  void (*onInputQueueDestroyed)(ANativeActivity *, void *);
  void (*onContentRectChanged)(ANativeActivity *, const void *);
  void (*onConfigurationChanged)(ANativeActivity *);
  void (*onLowMemory)(ANativeActivity *);
} ANativeActivityCallbacks;

struct ANativeActivity {
  ANativeActivityCallbacks *callbacks;
  JavaVM *vm;
  JNIEnv *env;
  jobject clazz;
  const char *internalDataPath;
  const char *externalDataPath;
  int32_t sdkVersion;
  void *instance;
  void *assetManager;
  const char *obbPath;
};

typedef struct ARect {
  int32_t left, top, right, bottom;
} ARect;

_Static_assert(sizeof(ANativeActivity) == 80, "ANativeActivity ABI size");
_Static_assert(offsetof(ANativeActivity, callbacks) == 0, "ANativeActivity.callbacks");
_Static_assert(offsetof(ANativeActivity, vm) == 8, "ANativeActivity.vm");
_Static_assert(offsetof(ANativeActivity, env) == 16, "ANativeActivity.env");
_Static_assert(offsetof(ANativeActivity, clazz) == 24, "ANativeActivity.clazz");
_Static_assert(offsetof(ANativeActivity, internalDataPath) == 32, "ANativeActivity.internalDataPath");
_Static_assert(offsetof(ANativeActivity, sdkVersion) == 48, "ANativeActivity.sdkVersion");
_Static_assert(offsetof(ANativeActivity, instance) == 56, "ANativeActivity.instance");
_Static_assert(offsetof(ANativeActivity, assetManager) == 64, "ANativeActivity.assetManager");
_Static_assert(offsetof(ANativeActivity, obbPath) == 72, "ANativeActivity.obbPath");
_Static_assert(sizeof(ANativeActivityCallbacks) == 128, "ANativeActivityCallbacks ABI size");

typedef void (*CreateFunc)(ANativeActivity *, void *, size_t);

typedef struct NativeCode {
  ANativeActivity activity;
  ANativeActivityCallbacks callbacks;
  jobject activityRef;
  jobject assetManagerRef;
  char *internalDataPath, *externalDataPath, *obbPath;
  void *window;  // ANativeWindow, a reference of ours; NULL without a surface. Main thread
  int32_t windowWidth, windowHeight;  // AOSP's lastWindowWidth and lastWindowHeight
  struct NativeCode *next;  // under `lock`, as is refs
  int refs;  // one until destroy, one for each ANativeActivity_* call that uses it
} NativeCode;

static jclass bridge;  // NativeActivityBridge
static jmethodID m_request;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static NativeCode *codes;  // the activities that are not destroyed

// Main thread, before an activity's library first runs.
static int init(JNIEnv *env, jclass cls) {
  if (bridge != NULL) return 1;
  jmethodID request = (*env)->GetStaticMethodID(env, cls, "request", "(Ljava/lang/Object;III)V");
  if (request == NULL) {
    (*env)->ExceptionClear(env);
    return 0;
  }
  m_request = request;
  bridge = (*env)->NewGlobalRef(env, cls);
  return bridge != NULL;
}

// The activity's state, for this call to use until code_release; NULL for one that is destroyed.
static NativeCode *code_use(ANativeActivity *activity) {
  pthread_mutex_lock(&lock);
  NativeCode *code = codes;
  while (code != NULL && &code->activity != activity) code = code->next;
  if (code != NULL) code->refs++;
  pthread_mutex_unlock(&lock);
  return code;
}

static void code_release(JNIEnv *env, NativeCode *code) {
  pthread_mutex_lock(&lock);
  int last = --code->refs == 0;
  pthread_mutex_unlock(&lock);
  if (!last) return;
  if (code->activityRef != NULL) (*env)->DeleteGlobalRef(env, code->activityRef);
  if (code->assetManagerRef != NULL) (*env)->DeleteGlobalRef(env, code->assetManagerRef);
  free(code->internalDataPath);
  free(code->externalDataPath);
  free(code->obbPath);
  free(code);
}

static _Thread_local char g_error[512];

static void set_error(const char *message) { snprintf(g_error, sizeof g_error, "%s", message); }

static char *copy_string(JNIEnv *env, jstring value, const char *fallback) {
  if (value == NULL) return strdup(fallback);
  const char *chars = app_string_chars(env, value);
  if (chars == NULL) return NULL;
  char *copy = strdup(chars);
  (*env)->ReleaseStringUTFChars(env, value, chars);
  return copy;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_NativeActivityBridge_takeError(JNIEnv *env, jclass cls) {
  (void)cls;
  jstring message = app_new_string(env, g_error);
  g_error[0] = 0;
  return message;
}

JNIEXPORT jlong JNICALL Java_dev_apksim_NativeActivityBridge_create(
    JNIEnv *env, jclass cls, jlong module, jstring funcName, jobject activity, jstring internalDataPath,
    jstring externalDataPath, jstring obbPath, jint sdkVersion, jobject assetManager, jbyteArray savedState) {
  if (!init(env, cls)) {
    set_error("no NativeActivityBridge");
    return 0;
  }
  Module *m = (Module *)(intptr_t)module;
  if (m == NULL) {
    set_error("no library loaded");
    return 0;
  }
  char *name = copy_string(env, funcName, "");
  if (name == NULL) {
    set_error("out of memory");
    return 0;
  }
  CreateFunc entry = (CreateFunc)elf_find_in_group(m, name);
  if (entry == NULL) {
    snprintf(g_error, sizeof g_error, "%s not found", name);
    free(name);
    return 0;
  }
  free(name);
  NativeCode *code = calloc(1, sizeof *code);
  if (code == NULL) {
    set_error("out of memory");
    return 0;
  }
  code->refs = 1;
  code->internalDataPath = copy_string(env, internalDataPath, "");
  code->externalDataPath = copy_string(env, externalDataPath, "");
  code->obbPath = copy_string(env, obbPath, "");
  if (code->internalDataPath == NULL || code->externalDataPath == NULL || code->obbPath == NULL) {
    set_error("out of memory");
    goto fail;
  }
  if ((*env)->GetJavaVM(env, &code->activity.vm) != JNI_OK) {
    set_error("GetJavaVM failed");
    goto fail;
  }
  code->activity.env = env;
  code->activityRef = (*env)->NewGlobalRef(env, activity);
  if (code->activityRef == NULL) {
    set_error("out of memory");
    goto fail;
  }
  code->activity.clazz = code->activityRef;
  code->activity.callbacks = &code->callbacks;
  code->activity.internalDataPath = code->internalDataPath;
  code->activity.externalDataPath = code->externalDataPath;
  code->activity.obbPath = code->obbPath;
  code->activity.sdkVersion = sdkVersion;
  code->activity.assetManager = assets_manager_from_java(env, assetManager);
  code->assetManagerRef = assetManager == NULL ? NULL : (*env)->NewGlobalRef(env, assetManager);
  if (assetManager != NULL && code->assetManagerRef == NULL) {
    set_error("out of memory");
    goto fail;
  }

  jbyte *state = NULL;
  jsize stateLength = 0;
  if (savedState != NULL) {
    state = (*env)->GetByteArrayElements(env, savedState, NULL);
    if (state == NULL && (*env)->ExceptionCheck(env)) {
      set_error("out of memory reading saved state");
      goto fail;
    }
    stateLength = (*env)->GetArrayLength(env, savedState);
  }
  pthread_mutex_lock(&lock);  // before the entry point, which may call ANativeActivity_* already
  code->next = codes;
  codes = code;
  pthread_mutex_unlock(&lock);
  entry(&code->activity, state, state == NULL ? 0 : (size_t)stateLength);
  if (state != NULL) (*env)->ReleaseByteArrayElements(env, savedState, state, JNI_ABORT);
  return (jlong)(intptr_t)code;

fail:
  code_release(env, code);
  return 0;
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_destroy(JNIEnv *env, jclass cls, jlong handle) {
  (void)cls;
  NativeCode *code = (NativeCode *)(intptr_t)handle;
  if (code == NULL) return;
  if (code->callbacks.onDestroy != NULL) code->callbacks.onDestroy(&code->activity);
  if (code->window != NULL) nativegl_window_release(code->window);
  pthread_mutex_lock(&lock);
  NativeCode **link = &codes;
  while (*link != code) link = &(*link)->next;
  *link = code->next;
  pthread_mutex_unlock(&lock);
  code_release(env, code);
}

#define CODE(handle) ((NativeCode *)(intptr_t)(handle))

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onStart(JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onStart != NULL) code->callbacks.onStart(&code->activity);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onResume(JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onResume != NULL) code->callbacks.onResume(&code->activity);
}

JNIEXPORT jbyteArray JNICALL Java_dev_apksim_NativeActivityBridge_onSaveInstanceState(
    JNIEnv *env, jclass cls, jlong handle) {
  (void)cls;
  NativeCode *code = CODE(handle);
  jbyteArray array = NULL;
  if (code != NULL && code->callbacks.onSaveInstanceState != NULL) {
    size_t length = 0;
    jbyte *state = (jbyte *)code->callbacks.onSaveInstanceState(&code->activity, &length);
    if (state != NULL) {
      if (length > 0 && length <= (size_t)INT_MAX) {
        array = (*env)->NewByteArray(env, (jsize)length);
        if (array != NULL) (*env)->SetByteArrayRegion(env, array, 0, (jsize)length, state);
      }
      free(state);
    }
  }
  return array;
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onPause(JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onPause != NULL) code->callbacks.onPause(&code->activity);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onStop(JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onStop != NULL) code->callbacks.onStop(&code->activity);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onConfigurationChanged(
    JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onConfigurationChanged != NULL) {
    code->callbacks.onConfigurationChanged(&code->activity);
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onLowMemory(
    JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onLowMemory != NULL) code->callbacks.onLowMemory(&code->activity);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onWindowFocusChanged(
    JNIEnv *env, jclass cls, jlong handle, jboolean focused) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onWindowFocusChanged != NULL) {
    code->callbacks.onWindowFocusChanged(&code->activity, focused ? 1 : 0);
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onContentRectChanged(
    JNIEnv *env, jclass cls, jlong handle, jint x, jint y, jint width, jint height) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL && code->callbacks.onContentRectChanged != NULL) {
    ARect rect = {x, y, x + width, y + height};
    code->callbacks.onContentRectChanged(&code->activity, &rect);
  }
}

typedef void (*WindowCallback)(ANativeActivity *, void *);

static void tell_window(NativeCode *code, WindowCallback callback, void *window) {
  if (window != NULL && callback != NULL) callback(&code->activity, window);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onSurfaceCreated(
    JNIEnv *env, jclass cls, jlong handle, jobject surface) {
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code == NULL) return;
  void *old = code->window;
  code->window = nativegl_window_from_surface(env, surface);
  if (old != NULL) nativegl_window_release(old);
  tell_window(code, code->callbacks.onNativeWindowCreated, code->window);
}

// As AOSP's onSurfaceChanged_native, which keeps the size only of a window that came with this call: one that
// onSurfaceCreated brought is resized with every change, the first one right after it was created included.
JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onSurfaceChanged(
    JNIEnv *env, jclass cls, jlong handle, jobject surface) {
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code == NULL) return;
  void *old = code->window;
  code->window = nativegl_window_from_surface(env, surface);
  if (old != code->window) {
    tell_window(code, code->callbacks.onNativeWindowDestroyed, old);
    tell_window(code, code->callbacks.onNativeWindowCreated, code->window);
    if (code->window != NULL) {
      code->windowWidth = nativegl_window_width(code->window);
      code->windowHeight = nativegl_window_height(code->window);
    }
  } else if (code->window != NULL && (nativegl_window_width(code->window) != code->windowWidth
                                      || nativegl_window_height(code->window) != code->windowHeight)) {
    tell_window(code, code->callbacks.onNativeWindowResized, code->window);
  }
  if (old != NULL) nativegl_window_release(old);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onSurfaceRedrawNeeded(
    JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code != NULL) tell_window(code, code->callbacks.onNativeWindowRedrawNeeded, code->window);
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_onSurfaceDestroyed(
    JNIEnv *env, jclass cls, jlong handle) {
  (void)env;
  (void)cls;
  NativeCode *code = CODE(handle);
  if (code == NULL || code->window == NULL) return;
  tell_window(code, code->callbacks.onNativeWindowDestroyed, code->window);
  nativegl_window_release(code->window);
  code->window = NULL;
}

// ---------------------------------------------------------------- ANativeActivity_*, called on any thread

// AOSP writes a command to a pipe the main looper reads; NativeActivityBridge.request posts it to the main looper.
static void request(ANativeActivity *activity, int command, int32_t a, int32_t b) {
  JNIEnv *env = nativegl_env_for_call();
  NativeCode *code = env != NULL ? code_use(activity) : NULL;
  if (code == NULL) return;
  // The app's own pending exception waits: no call of Java may be made with it.
  jthrowable app = (*env)->ExceptionOccurred(env);
  if (app != NULL) (*env)->ExceptionClear(env);
  jvalue args[4] = {{.l = code->activityRef}, {.i = command}, {.i = a}, {.i = b}};
  (*env)->CallStaticVoidMethodA(env, bridge, m_request, args);
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionDescribe(env);
  code_release(env, code);
  if (app != NULL) {
    (*env)->Throw(env, app);
    (*env)->DeleteLocalRef(env, app);
  }
}

// NativeActivityBridge's constants of the same names.
enum { FINISH, SET_WINDOW_FORMAT, SET_WINDOW_FLAGS, SHOW_SOFT_INPUT, HIDE_SOFT_INPUT };

static void a_finish(ANativeActivity *activity) { request(activity, FINISH, 0, 0); }
static void a_set_window_format(ANativeActivity *activity, int32_t format) {
  request(activity, SET_WINDOW_FORMAT, format, 0);
}
static void a_set_window_flags(ANativeActivity *activity, uint32_t add, uint32_t remove) {
  request(activity, SET_WINDOW_FLAGS, (int32_t)add, (int32_t)(add | remove));
}
static void a_show_soft_input(ANativeActivity *activity, uint32_t flags) {
  request(activity, SHOW_SOFT_INPUT, (int32_t)flags, 0);
}
static void a_hide_soft_input(ANativeActivity *activity, uint32_t flags) {
  request(activity, HIDE_SOFT_INPUT, (int32_t)flags, 0);
}

void *nativeactivity_lookup(const char *name) {
  if (strncmp(name, "ANativeActivity_", 16)) return NULL;
  static const struct { const char *name; void *fn; } table[] = {
      {"ANativeActivity_finish", (void *)a_finish},
      {"ANativeActivity_setWindowFormat", (void *)a_set_window_format},
      {"ANativeActivity_setWindowFlags", (void *)a_set_window_flags},
      {"ANativeActivity_showSoftInput", (void *)a_show_soft_input},
      {"ANativeActivity_hideSoftInput", (void *)a_hide_soft_input},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name, table[i].name)) return table[i].fn;
  }
  return NULL;
}
