// android.app.NativeActivity's framework natives (issue 1144): one ANativeActivity and callback table per activity,
// the library's entry point called with the saved state, and the app's callbacks called from the Java lifecycle.
// The library is loaded by ElfLoader through the existing ELF loader; its Module handle is passed to create().
// No ANativeWindow, AInputQueue, AConfiguration or graphics here: the Java shadow makes those callbacks no-ops
// until those pieces exist.
#include <jni.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "elfloader.h"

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
} NativeCode;

static _Thread_local char g_error[512];

static void set_error(const char *message) { snprintf(g_error, sizeof g_error, "%s", message); }

static char *copy_string(JNIEnv *env, jstring value, const char *fallback) {
  if (value == NULL) return strdup(fallback);
  const char *chars = (*env)->GetStringUTFChars(env, value, NULL);
  if (chars == NULL) return NULL;
  char *copy = strdup(chars);
  (*env)->ReleaseStringUTFChars(env, value, chars);
  return copy;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_NativeActivityBridge_takeError(JNIEnv *env, jclass cls) {
  (void)cls;
  jstring message = (*env)->NewStringUTF(env, g_error);
  g_error[0] = 0;
  return message;
}

JNIEXPORT jlong JNICALL Java_dev_apksim_NativeActivityBridge_create(
    JNIEnv *env, jclass cls, jlong module, jstring funcName, jobject activity, jstring internalDataPath,
    jstring externalDataPath, jstring obbPath, jint sdkVersion, jobject assetManager, jbyteArray savedState) {
  (void)cls;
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
  entry(&code->activity, state, state == NULL ? 0 : (size_t)stateLength);
  if (state != NULL) (*env)->ReleaseByteArrayElements(env, savedState, state, JNI_ABORT);
  return (jlong)(intptr_t)code;

fail:
  if (code->activityRef != NULL) (*env)->DeleteGlobalRef(env, code->activityRef);
  if (code->assetManagerRef != NULL) (*env)->DeleteGlobalRef(env, code->assetManagerRef);
  free(code->internalDataPath);
  free(code->externalDataPath);
  free(code->obbPath);
  free(code);
  return 0;
}

JNIEXPORT void JNICALL Java_dev_apksim_NativeActivityBridge_destroy(JNIEnv *env, jclass cls, jlong handle) {
  (void)cls;
  NativeCode *code = (NativeCode *)(intptr_t)handle;
  if (code == NULL) return;
  if (code->callbacks.onDestroy != NULL) code->callbacks.onDestroy(&code->activity);
  if (code->activityRef != NULL) (*env)->DeleteGlobalRef(env, code->activityRef);
  if (code->assetManagerRef != NULL) (*env)->DeleteGlobalRef(env, code->assetManagerRef);
  free(code->internalDataPath);
  free(code->externalDataPath);
  free(code->obbPath);
  free(code);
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
