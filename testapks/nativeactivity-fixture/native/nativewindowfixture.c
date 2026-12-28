// The NativeActivity fixture's windows (issue 1144; scripts/nativeactivity-check.py). An entry point for each alias of
// the manifest, both logging the callbacks they get. In a library of its own: the other one imports nothing of
// libandroid, and the ART interpreter's NativeActivityTest runs it.
//
// Lifecycle_onCreate ends by itself. Once the first activity has the focus it calls every ANativeActivity_* function but
// finish, and it recreates itself when the format it set there comes back as a resized window. The second sees the saved
// state and calls ANativeActivity_finish from a thread the JVM never saw once it is to draw.
//
// Window_onCreate draws: a thread of its own for each window, with a reference of its own to it, posts frames of a red
// top-left quarter on green until onNativeWindowDestroyed, which does not wait for it. It keeps the window until the
// activity stopped, then tries to draw once more. The first window's thread shows the soft keyboard, the second's hides it.
#include <android/native_activity.h>
#include <android/native_window.h>
#include <android/window.h>
#include <jni.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void say(const char *event) {
  char line[128];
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
  int restarted, helpers_called, recreating, finishing;
  pthread_t finisher;
} State;

static pthread_t main_thread;

// Every window callback comes here: its name, the window's size and format, and whether it came on another thread.
static void say_window(const char *event, ANativeWindow *window) {
  char line[128];
  snprintf(line, sizeof line, "NATIVEACTIVITY %s w=%d h=%d fmt=%d%s\n", event, ANativeWindow_getWidth(window),
           ANativeWindow_getHeight(window), ANativeWindow_getFormat(window),
           pthread_equal(pthread_self(), main_thread) ? "" : " NOT ON THE MAIN THREAD");
  write(2, line, strlen(line));
}

static void *finish_worker(void *arg) {
  ANativeActivity *activity = arg;
  ANativeActivity_finish(activity);
  return NULL;
}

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

static void log_window_attrs(ANativeActivity *activity) {
  JNIEnv *env = activity->env;
  if (env == NULL || activity->clazz == NULL) return;
  jclass act_cls = (*env)->GetObjectClass(env, activity->clazz);
  jmethodID get_win = act_cls == NULL ? NULL : (*env)->GetMethodID(env, act_cls, "getWindow", "()Landroid/view/Window;");
  jobject win = get_win == NULL ? NULL : (*env)->CallObjectMethod(env, activity->clazz, get_win);
  jclass win_cls = win == NULL ? NULL : (*env)->GetObjectClass(env, win);
  jmethodID get_attrs = win_cls == NULL ? NULL
      : (*env)->GetMethodID(env, win_cls, "getAttributes", "()Landroid/view/WindowManager$LayoutParams;");
  jobject attrs = get_attrs == NULL ? NULL : (*env)->CallObjectMethod(env, win, get_attrs);
  jclass lp_cls = attrs == NULL ? NULL : (*env)->GetObjectClass(env, attrs);
  jfieldID f_flags = lp_cls == NULL ? NULL : (*env)->GetFieldID(env, lp_cls, "flags", "I");
  jfieldID f_format = lp_cls == NULL ? NULL : (*env)->GetFieldID(env, lp_cls, "format", "I");
  if (f_flags != NULL && f_format != NULL && !(*env)->ExceptionCheck(env)) {
    jint flags = (*env)->GetIntField(env, attrs, f_flags);
    jint fmt = (*env)->GetIntField(env, attrs, f_format);
    char line[128];
    snprintf(line, sizeof line, "NATIVEACTIVITY window-attrs flags=0x%x fmt=%d\n", (unsigned)flags, (int)fmt);
    write(2, line, strlen(line));
  }
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
  }
  if (lp_cls != NULL) (*env)->DeleteLocalRef(env, lp_cls);
  if (attrs != NULL) (*env)->DeleteLocalRef(env, attrs);
  if (win_cls != NULL) (*env)->DeleteLocalRef(env, win_cls);
  if (win != NULL) (*env)->DeleteLocalRef(env, win);
  if (act_cls != NULL) (*env)->DeleteLocalRef(env, act_cls);
}

// One frame: 0, or the error of the call that failed. 16 or 32 bits a pixel, as the window has them.
static int draw(ANativeWindow *window) {
  ANativeWindow_Buffer buffer;
  int error = ANativeWindow_lock(window, &buffer, NULL);
  if (error != 0) return error;
  for (int y = 0; y < buffer.height; y++) {
    for (int x = 0; x < buffer.width; x++) {
      int red = x < buffer.width / 2 && y < buffer.height / 2;
      if (buffer.format == WINDOW_FORMAT_RGB_565) ((uint16_t *)buffer.bits)[y * buffer.stride + x] = red ? 0xf800 : 0x07e0;
      else ((uint32_t *)buffer.bits)[y * buffer.stride + x] = red ? 0xff0000ff : 0xff00ff00;
    }
  }
  return ANativeWindow_unlockAndPost(window);
}

static void on_start(ANativeActivity *activity) {
  (void)activity;
  say("start");
}

static void on_resume(ANativeActivity *activity) {
  (void)activity;
  say("resume");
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
  State *state = activity->instance;
  if (state != NULL && state->finishing) pthread_join(state->finisher, NULL);
  free(state);
  activity->instance = NULL;
}

static void on_window_focus_changed(ANativeActivity *activity, int focused) {
  say_int("focus", focused);
  State *state = activity->instance;
  if (focused && state != NULL && !state->restarted && !state->helpers_called) {
    state->helpers_called = 1;
    ANativeActivity_setWindowFlags(activity, AWINDOW_FLAG_KEEP_SCREEN_ON | AWINDOW_FLAG_NOT_TOUCHABLE, 0);
    ANativeActivity_setWindowFlags(activity, 0, AWINDOW_FLAG_NOT_TOUCHABLE);
    ANativeActivity_showSoftInput(activity, ANATIVEACTIVITY_SHOW_SOFT_INPUT_IMPLICIT);
    ANativeActivity_hideSoftInput(activity, 0);
    ANativeActivity_setWindowFormat(activity, WINDOW_FORMAT_RGBA_8888);
    say("asked");  // each is done by a later message: nothing may have come of it yet
  }
}

static void on_content_rect_changed(ANativeActivity *activity, const ARect *rect) {
  (void)activity;
  say_rect(rect);
}

static void on_window_created(ANativeActivity *activity, ANativeWindow *window) {
  (void)activity;
  say_window("window-created", window);
}

static void on_window_resized(ANativeActivity *activity, ANativeWindow *window) {
  say_window("window-resized", window);
  State *state = activity->instance;
  if (state == NULL || !state->helpers_called || state->recreating) return;
  state->recreating = 1;
  log_window_attrs(activity);
  call_jni_void(activity, "recreate");
}

static void on_window_redraw(ANativeActivity *activity, ANativeWindow *window) {
  say_window("window-redraw", window);
  say_int("drawn", draw(window));
  State *state = activity->instance;
  if (state == NULL || !state->restarted || state->finishing) return;
  state->finishing = pthread_create(&state->finisher, NULL, finish_worker, activity) == 0;
}

static void on_window_destroyed(ANativeActivity *activity, ANativeWindow *window) {
  (void)activity;
  say_window("window-destroyed", window);
}

// ---------------------------------------------------------------- Window_onCreate

typedef struct Drawer {
  ANativeActivity *activity;
  ANativeWindow *window;
  pthread_t thread;
  int first;
  atomic_int end;  // onNativeWindowDestroyed came
  atomic_int gone;  // and the activity stopped since
} Drawer;

static Drawer *drawer, *leaving;
static int windows;
static ANativeWindow *retained;  // main thread: keep the first window across Home, until its replacement arrives

static void *drawer_run(void *arg) {
  Drawer *d = arg;
  int frames = 0;
  while (!atomic_load(&d->end)) {
    if (draw(d->window) == 0 && ++frames == 2) {
      say_int("frames", frames);
      if (d->first) ANativeActivity_showSoftInput(d->activity, 0);
      else ANativeActivity_hideSoftInput(d->activity, 0);
    }
    usleep(16000);
  }
  while (!atomic_load(&d->gone)) usleep(1000);
  // The window is still this thread's, with nothing to show it: the call fails and nothing is touched after free.
  int error = draw(d->window);
  ANativeWindow_release(d->window);
  say(error < 0 ? "late frame refused" : "late frame taken");
  return NULL;
}

static void drawer_created(ANativeActivity *activity, ANativeWindow *window) {
  say_window("window-created", window);
  if (retained != NULL) {
    say(retained != window && draw(retained) < 0 ? "retained window disconnected" : "retained window reused");
    ANativeWindow_release(retained);
    retained = NULL;
  }
  Drawer *d = calloc(1, sizeof *d);
  d->activity = activity;
  d->window = window;
  d->first = windows++ == 0;
  ANativeWindow_acquire(window);
  pthread_create(&d->thread, NULL, drawer_run, d);
  drawer = d;
}

static void drawer_destroyed(ANativeActivity *activity, ANativeWindow *window) {
  (void)activity;
  say_window("window-destroyed", window);
  if (drawer->first) {
    retained = window;
    ANativeWindow_acquire(retained);
    // A fixed buffer size must not let a detached window lock again.
    if (ANativeWindow_setBuffersGeometry(retained, 40, 30, 0)) say("geometry failed");
  }
  atomic_store(&drawer->end, 1);
  leaving = drawer;
  drawer = NULL;
}

static void drawer_stop(ANativeActivity *activity) {
  (void)activity;
  say("stop");
  if (leaving == NULL) return;
  atomic_store(&leaving->gone, 1);
  pthread_join(leaving->thread, NULL);
  free(leaving);
  leaving = NULL;
}

static void drawer_destroy(ANativeActivity *activity) {
  if (retained != NULL) ANativeWindow_release(retained);
  retained = NULL;
  on_destroy(activity);
}

static void only_focus(ANativeActivity *activity, int focused) {
  (void)activity;
  say_int("focus", focused);
}

static void only_redraw(ANativeActivity *activity, ANativeWindow *window) {
  (void)activity;
  say_window("window-redraw", window);
  if (drawer == NULL || drawer->window != window) say("unexpected redraw window");
}

static void only_resized(ANativeActivity *activity, ANativeWindow *window) {
  (void)activity;
  say_window("window-resized", window);
  if (drawer == NULL || drawer->window != window) say("unexpected resize window");
}

void Window_onCreate(ANativeActivity *activity, void *saved_state, size_t saved_state_size) {
  (void)saved_state;
  (void)saved_state_size;
  main_thread = pthread_self();
  say("create-window");
  ANativeActivityCallbacks *to = activity->callbacks;
  to->onStart = on_start;
  to->onResume = on_resume;
  to->onPause = on_pause;
  to->onStop = drawer_stop;
  to->onDestroy = drawer_destroy;
  to->onWindowFocusChanged = only_focus;
  to->onContentRectChanged = on_content_rect_changed;
  to->onNativeWindowCreated = drawer_created;
  to->onNativeWindowResized = only_resized;
  to->onNativeWindowRedrawNeeded = only_redraw;
  to->onNativeWindowDestroyed = drawer_destroyed;
}

void Lifecycle_onCreate(ANativeActivity *activity, void *saved_state, size_t saved_state_size) {
  char line[64];
  snprintf(line, sizeof line, "NATIVEACTIVITY create saved=%d\n", (int)saved_state_size);
  write(2, line, strlen(line));
  main_thread = pthread_self();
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
  activity->callbacks->onContentRectChanged = on_content_rect_changed;
  activity->callbacks->onNativeWindowCreated = on_window_created;
  activity->callbacks->onNativeWindowResized = on_window_resized;
  activity->callbacks->onNativeWindowRedrawNeeded = on_window_redraw;
  activity->callbacks->onNativeWindowDestroyed = on_window_destroyed;
}
