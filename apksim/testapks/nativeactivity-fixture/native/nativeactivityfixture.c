// The minimal non-graphics NativeActivity fixture (issue 1144; scripts/nativeactivity-check.py). Exports
// ANativeActivity_onCreate and logs what the framework handed it and the callbacks it gets. On the first resume it
// calls onLowMemory() and onConfigurationChanged(current) through JNI, then recreate() from its content-rect
// callback; the recreated activity sees the saved state and calls finish() in onResume.
#include <android/native_activity.h>
#include <jni.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void say(const char *event) {
  char line[96];
  snprintf(line, sizeof line, "NATIVEACTIVITY %s\n", event);
  write(2, line, strlen(line));
}

static void say_int(const char *name, int value) {
  char line[96];
  snprintf(line, sizeof line, "NATIVEACTIVITY %s %d\n", name, value);
  write(2, line, strlen(line));
}

static void say_rect(const ARect *rect) {
  char line[128];
  snprintf(line, sizeof line, "NATIVEACTIVITY content-rect %d %d %d %d\n",
           rect->left, rect->top, rect->right, rect->bottom);
  write(2, line, strlen(line));
}

typedef struct State {
  int restarted, recreating;
} State;

static void call_jni_void(ANativeActivity *activity, const char *name) {
  JNIEnv *env = activity->env;
  if (env == NULL || activity->clazz == NULL) {
    say("call: no env");
    return;
  }
  jclass cls = (*env)->GetObjectClass(env, activity->clazz);
  if (cls == NULL) {
    say("call: no class");
    return;
  }
  jmethodID method = (*env)->GetMethodID(env, cls, name, "()V");
  if (method == NULL) {
    say("call: no method");
  } else {
    (*env)->CallVoidMethod(env, activity->clazz, method);
  }
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    say("call: exception");
  }
  (*env)->DeleteLocalRef(env, cls);
}

static void call_configuration_changed(ANativeActivity *activity) {
  JNIEnv *env = activity->env;
  if (env == NULL || activity->clazz == NULL) {
    say("call: no env");
    return;
  }
  jclass cls = (*env)->GetObjectClass(env, activity->clazz);
  if (cls == NULL) {
    say("call: no class");
    return;
  }
  jmethodID get_resources = (*env)->GetMethodID(env, cls, "getResources", "()Landroid/content/res/Resources;");
  jobject resources = get_resources == NULL ? NULL
      : (*env)->CallObjectMethod(env, activity->clazz, get_resources);
  jclass res_cls = resources == NULL ? NULL : (*env)->GetObjectClass(env, resources);
  jmethodID get_config = res_cls == NULL ? NULL
      : (*env)->GetMethodID(env, res_cls, "getConfiguration", "()Landroid/content/res/Configuration;");
  jobject config = get_config == NULL ? NULL : (*env)->CallObjectMethod(env, resources, get_config);
  jmethodID method = config == NULL ? NULL
      : (*env)->GetMethodID(env, cls, "onConfigurationChanged", "(Landroid/content/res/Configuration;)V");
  if (method != NULL) {
    (*env)->CallVoidMethod(env, activity->clazz, method, config);
  }
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    say("call: exception");
  }
  if (config != NULL) (*env)->DeleteLocalRef(env, config);
  if (res_cls != NULL) (*env)->DeleteLocalRef(env, res_cls);
  if (resources != NULL) (*env)->DeleteLocalRef(env, resources);
  (*env)->DeleteLocalRef(env, cls);
}

static void on_start(ANativeActivity *activity) {
  (void)activity;
  say("start");
}

static void on_resume(ANativeActivity *activity) {
  say("resume");
  State *state = activity->instance;
  if (state != NULL && state->restarted) {
    call_jni_void(activity, "finish");
    return;
  }
  call_jni_void(activity, "onLowMemory");
  call_configuration_changed(activity);
}

static void *on_save_instance_state(ANativeActivity *activity, size_t *out_size) {
  (void)activity;
  say("save");
  char *state = malloc(3);
  if (state != NULL) {
    memcpy(state, "st8", 3);
    if (out_size != NULL) *out_size = 3;
  }
  return state;
}

static void on_pause(ANativeActivity *activity) {
  (void)activity;
  say("pause");
}

static void on_stop(ANativeActivity *activity) {
  (void)activity;
  say("stop");
}

static void on_destroy(ANativeActivity *activity) {
  say("destroy");
  free(activity->instance);
  activity->instance = NULL;
}

static void on_window_focus_changed(ANativeActivity *activity, int focused) {
  (void)activity;
  say_int("focus", focused);
}

static void on_configuration_changed(ANativeActivity *activity) {
  (void)activity;
  say("configuration");
}

static void on_low_memory(ANativeActivity *activity) {
  (void)activity;
  say("low-memory");
}

static void on_content_rect_changed(ANativeActivity *activity, const ARect *rect) {
  say_rect(rect);
  State *state = activity->instance;
  if (state != NULL && !state->restarted && !state->recreating) {
    state->recreating = 1;
    call_jni_void(activity, "recreate");
  }
}

void ANativeActivity_onCreate(ANativeActivity *activity, void *saved_state, size_t saved_state_size) {
  char line[192];
  snprintf(line, sizeof line,
           "NATIVEACTIVITY create sdk=%d saved=%d internal=%d env=%d clazz=%d assets=%d\n",
           activity->sdkVersion, (int)saved_state_size,
           activity->internalDataPath != NULL && activity->internalDataPath[0] != 0,
           activity->env != NULL, activity->clazz != NULL, activity->assetManager != NULL);
  write(2, line, strlen(line));
  State *state = calloc(1, sizeof *state);
  if (state != NULL) state->restarted = saved_state_size == 3 && saved_state != NULL
      && memcmp(saved_state, "st8", 3) == 0;
  activity->instance = state;
  activity->callbacks->onStart = on_start;
  activity->callbacks->onResume = on_resume;
  activity->callbacks->onSaveInstanceState = on_save_instance_state;
  activity->callbacks->onPause = on_pause;
  activity->callbacks->onStop = on_stop;
  activity->callbacks->onDestroy = on_destroy;
  activity->callbacks->onWindowFocusChanged = on_window_focus_changed;
  activity->callbacks->onConfigurationChanged = on_configuration_changed;
  activity->callbacks->onLowMemory = on_low_memory;
  activity->callbacks->onContentRectChanged = on_content_rect_changed;
}
