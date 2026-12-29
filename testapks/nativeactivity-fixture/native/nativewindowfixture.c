// The NativeActivity fixture's windows (issue 1144; scripts/nativeactivity-check.py). An entry point for each alias of
// the manifest, each logging the callbacks they get. In a library of its own: the other one imports nothing of
// libandroid, and the ART interpreter's NativeActivityTest runs it.
//
// Lifecycle_onCreate ends by itself. Once the first activity has the focus it calls every ANativeActivity_* function but
// finish, and it recreates itself when the format it set there comes back as a resized window. The second sees the saved
// state and calls ANativeActivity_finish from a thread the JVM never saw once it is to draw.
//
// Window_onCreate draws: a thread of its own for each window, with a reference of its own to it, posts frames of a red
// top-left quarter on green (blue in landscape). It keeps the first buffer it locks after two frames until the
// activity stopped, then tries to draw once more. The first window's thread shows the soft keyboard, the second's hides it.
//
// Egl_onCreate and JavaEgl_onCreate keep a current EGL window surface through teardown, then try to swap it again.
#include <EGL/egl.h>
#include <GLES2/gl2.h>
#include <android/native_activity.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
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
  // A portrait frame stretched over the rotated window would still have the same quarters.
  int landscape = buffer.width > buffer.height;
  for (int y = 0; y < buffer.height; y++) {
    for (int x = 0; x < buffer.width; x++) {
      int red = x < buffer.width / 2 && y < buffer.height / 2;
      if (buffer.format == WINDOW_FORMAT_RGB_565) ((uint16_t *)buffer.bits)[y * buffer.stride + x] = red ? 0xf800 : landscape ? 0x001f : 0x07e0;
      else ((uint32_t *)buffer.bits)[y * buffer.stride + x] = red ? 0xff0000ff : landscape ? 0xffff0000 : 0xff00ff00;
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
  int frames = 0, locked = 0;
  while (!atomic_load(&d->end)) {
    if (draw(d->window) == 0 && ++frames == 2) {
      if (d->first) {
        ANativeWindow_Buffer buffer;
        locked = ANativeWindow_lock(d->window, &buffer, NULL) == 0;
      }
      say_int("frames", frames);
      if (d->first) ANativeActivity_showSoftInput(d->activity, 0);
      else ANativeActivity_hideSoftInput(d->activity, 0);
      if (locked) break;
    }
    usleep(16000);
  }
  while (!atomic_load(&d->gone)) usleep(1000);
  if (locked) say(ANativeWindow_unlockAndPost(d->window) < 0 ? "pending post refused" : "pending post taken");
  // The window is still this thread's, with nothing to show it: the call fails and nothing is touched after free.
  int error = draw(d->window);
  ANativeWindow_release(d->window);
  say(error < 0 ? "late frame refused" : "late frame taken");
  return NULL;
}

// A Surface given to the app belongs to it. Keep one over Home and also ask for one from the old window after resume.
static jobject saved_surface;

static void release_surface(JNIEnv *env, jobject surface) {
  jclass cls = (*env)->GetObjectClass(env, surface);
  (*env)->CallVoidMethod(env, surface, (*env)->GetMethodID(env, cls, "release", "()V"));
  (*env)->DeleteLocalRef(env, cls);
}

static int disconnected(JNIEnv *env, jobject surface, ANativeWindow *old) {
  ANativeWindow *w = surface ? ANativeWindow_fromSurface(env, surface) : NULL;
  if (!w) return 1;
  ANativeWindow_Buffer buffer;
  int locked = ANativeWindow_lock(w, &buffer, NULL) == 0;
  if (locked) ANativeWindow_unlockAndPost(w);
  int ok = !locked && (old ? w == old : ANativeWindow_toSurface(env, w) == NULL);
  ANativeWindow_release(w);
  return ok;
}

// Test the wrapper itself before converting it back into an ANativeWindow. A disconnected window
// must not fall back to a standalone texture's 1x1 canvas, even through HWUI.
static int canvas_refused(JNIEnv *env, jobject surface, const char *hardware) {
  jclass cls = (*env)->GetObjectClass(env, surface);
  jmethodID lock = hardware ? (*env)->GetMethodID(env, cls, hardware, "()Landroid/graphics/Canvas;")
      : (*env)->GetMethodID(env, cls, "lockCanvas", "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;");
  if (!lock) return 0;
  jobject canvas = hardware ? (*env)->CallObjectMethod(env, surface, lock)
                            : (*env)->CallObjectMethod(env, surface, lock, NULL);
  jthrowable error = (*env)->ExceptionOccurred(env);
  if (error) {
    (*env)->ExceptionClear(env);
    return (*env)->IsInstanceOf(env, error, (*env)->FindClass(env, "java/lang/IllegalArgumentException"));
  }
  if (canvas) {
    jmethodID post = (*env)->GetMethodID(env, cls, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V");
    (*env)->CallVoidMethod(env, surface, post, canvas);
  }
  return 0;
}

static void drawer_created(ANativeActivity *activity, ANativeWindow *window) {
  say_window("window-created", window);
  JNIEnv *env = activity->env;
  if (retained != NULL) {
    jobject stale = ANativeWindow_toSurface(env, retained);
    say(disconnected(env, stale, retained) && disconnected(env, saved_surface, retained)
        ? "roundtrip disconnected" : "roundtrip reused");
    if (stale && !(*env)->IsSameObject(env, stale, saved_surface)) release_surface(env, stale);
    say(retained != window && draw(retained) < 0 ? "retained window disconnected" : "retained window reused");
    ANativeWindow_release(retained);
    retained = NULL;
  } else {
    jobject copy = ANativeWindow_toSurface(env, window);
    saved_surface = (*env)->NewGlobalRef(env, ANativeWindow_toSurface(env, window));
    // Releasing the framework's own Surface here would tear down the window before the other checks run.
    int independent = copy && !(*env)->IsSameObject(env, copy, saved_surface);
    if (independent) release_surface(env, copy);
    ANativeWindow *same = ANativeWindow_fromSurface(env, saved_surface);
    say(independent && same == window ? "roundtrip live" : "roundtrip broken");
    if (same) ANativeWindow_release(same);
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
  say("stop");
  if (leaving == NULL) return;
  atomic_store(&leaving->gone, 1);
  pthread_join(leaving->thread, NULL);
  free(leaving);
  leaving = NULL;
  if (!retained && saved_surface) {
    // Second Home: only the first window's Java wrapper survived. Collect before reacquiring from it.
    JNIEnv *env = activity->env;
    jclass system = (*env)->FindClass(env, "java/lang/System");
    (*env)->CallStaticVoidMethod(env, system, (*env)->GetStaticMethodID(env, system, "gc", "()V"));
    say(canvas_refused(env, saved_surface, NULL) ? "canvas refused" : "canvas taken");
    say(canvas_refused(env, saved_surface, "lockHardwareCanvas") ? "hardware canvas refused" : "hardware canvas taken");
    say(canvas_refused(env, saved_surface, "lockHardwareWideColorGamutCanvas")
        ? "wide canvas refused" : "wide canvas taken");
    say(disconnected(env, saved_surface, NULL) ? "wrapper disconnected" : "wrapper revived");
    release_surface(env, saved_surface);
    (*env)->DeleteGlobalRef(env, saved_surface);
    saved_surface = NULL;
  }
}

static void drawer_destroy(ANativeActivity *activity) {
  if (saved_surface) (*activity->env)->DeleteGlobalRef(activity->env, saved_surface);
  saved_surface = NULL;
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

// ---------------------------------------------------------------- Egl_onCreate

static EGLDisplay display;
static EGLContext context;
static EGLConfig config;
static EGLSurface surface;
static int java_egl;
static jobject java_display, java_surface;

static EGLSurface java_handle(JNIEnv *env, jobject result) {
  if (!result) return NULL;
  jmethodID handle = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, result), "getNativeHandle", "()J");
  return (EGLSurface)(uintptr_t)(*env)->CallLongMethod(env, result, handle);
}

// Use the native context's config for the live window and the attempt on its disconnected wrapper.
static EGLSurface java_window(JNIEnv *env, jobject wrapper, int live) {
  jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
  jmethodID get = (*env)->GetStaticMethodID(env, egl, "eglGetDisplay", "(I)Landroid/opengl/EGLDisplay;");
  if (live) java_display = (*env)->NewGlobalRef(env, (*env)->CallStaticObjectMethod(env, egl, get, 0));
  EGLint id;
  if (!eglGetConfigAttrib(display, config, EGL_CONFIG_ID, &id)) return NULL;
  jint attrs[] = {EGL_CONFIG_ID, id, EGL_NONE};
  jintArray want = (*env)->NewIntArray(env, 3);
  (*env)->SetIntArrayRegion(env, want, 0, 3, attrs);
  jobjectArray configs = (*env)->NewObjectArray(env, 1, (*env)->FindClass(env, "android/opengl/EGLConfig"), NULL);
  jmethodID choose = (*env)->GetStaticMethodID(env, egl, "eglChooseConfig",
      "(Landroid/opengl/EGLDisplay;[II[Landroid/opengl/EGLConfig;II[II)Z");
  if (!(*env)->CallStaticBooleanMethod(env, egl, choose, java_display, want, 0, configs, 0, 1,
                                       (*env)->NewIntArray(env, 1), 0)) return NULL;
  jmethodID create = (*env)->GetStaticMethodID(env, egl, "eglCreateWindowSurface",
      "(Landroid/opengl/EGLDisplay;Landroid/opengl/EGLConfig;Ljava/lang/Object;[II)Landroid/opengl/EGLSurface;");
  jobject result = (*env)->CallStaticObjectMethod(env, egl, create, java_display,
                                                  (*env)->GetObjectArrayElement(env, configs, 0), wrapper, want, 2);
  if (live) java_surface = (*env)->NewGlobalRef(env, result);
  else {
    jfieldID none = (*env)->GetStaticFieldID(env, egl, "EGL_NO_SURFACE", "Landroid/opengl/EGLSurface;");
    if (!result || !(*env)->IsSameObject(env, result, (*env)->GetStaticObjectField(env, egl, none))) say("not EGL_NO_SURFACE");
  }
  return java_handle(env, result);
}

static int java_bind(JNIEnv *env, jobject read) {
  jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
  jmethodID get = (*env)->GetStaticMethodID(env, egl, "eglGetCurrentContext", "()Landroid/opengl/EGLContext;");
  jobject ctx = (*env)->CallStaticObjectMethod(env, egl, get);
  jmethodID bind = (*env)->GetStaticMethodID(env, egl, "eglMakeCurrent",
      "(Landroid/opengl/EGLDisplay;Landroid/opengl/EGLSurface;Landroid/opengl/EGLSurface;Landroid/opengl/EGLContext;)Z");
  return (*env)->CallStaticBooleanMethod(env, egl, bind, java_display, java_surface, read, ctx);
}

static int java_destroy(JNIEnv *env, jobject target) {
  jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
  jmethodID destroy = (*env)->GetStaticMethodID(env, egl, "eglDestroySurface",
      "(Landroid/opengl/EGLDisplay;Landroid/opengl/EGLSurface;)Z");
  return (*env)->CallStaticBooleanMethod(env, egl, destroy, java_display, target);
}

// Look up the native window through the Java APIs, without passing either one the NDK handle.
static void current_window(JNIEnv *env) {
  jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
  jmethodID get = (*env)->GetStaticMethodID(env, egl, "eglGetCurrentDisplay", "()Landroid/opengl/EGLDisplay;");
  java_display = (*env)->NewGlobalRef(env, (*env)->CallStaticObjectMethod(env, egl, get));
  get = (*env)->GetStaticMethodID(env, egl, "eglGetCurrentSurface", "(I)Landroid/opengl/EGLSurface;");
  java_surface = (*env)->NewGlobalRef(env, (*env)->CallStaticObjectMethod(env, egl, get, EGL_DRAW));
  jobject read = (*env)->CallStaticObjectMethod(env, egl, get, EGL_READ);
  say(java_handle(env, java_surface) == surface && java_handle(env, read) == surface
      ? "same current window" : "different current window");
  say(java_bind(env, read) && eglGetCurrentSurface(EGL_DRAW) == surface ? "Java bound window" : "Java bind failed");
}

#define LEGACY "Ljavax/microedition/khronos/egl/"
static void legacy_swap(JNIEnv *env, int live) {
  jclass ctx = (*env)->FindClass(env, "javax/microedition/khronos/egl/EGLContext");
  jobject api = (*env)->CallStaticObjectMethod(env, ctx, (*env)->GetStaticMethodID(env, ctx, "getEGL", "()" LEGACY "EGL;"));
  jclass egl = (*env)->GetObjectClass(env, api);
  jobject d = (*env)->CallObjectMethod(env, api, (*env)->GetMethodID(env, egl, "eglGetCurrentDisplay", "()" LEGACY "EGLDisplay;"));
  jobject s = (*env)->CallObjectMethod(env, api, (*env)->GetMethodID(env, egl, "eglGetCurrentSurface", "(I)" LEGACY "EGLSurface;"), EGL_DRAW);
  jmethodID swap = (*env)->GetMethodID(env, egl, "eglSwapBuffers", "(" LEGACY "EGLDisplay;" LEGACY "EGLSurface;)Z");
  jboolean ok = (*env)->CallBooleanMethod(env, api, swap, d, s);
  jint code = (*env)->CallIntMethod(env, api, (*env)->GetMethodID(env, egl, "eglGetError", "()I"));
  if (live) say(ok && code == EGL_SUCCESS ? "live EGL10 swap taken" : "live EGL10 swap failed check");
  else say(!ok && code == EGL_BAD_SURFACE && eglGetError() == EGL_SUCCESS
           ? "late EGL10 swap refused" : "late EGL10 swap failed check");
}

static void java_swap(JNIEnv *env, int live) {
  jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
  jmethodID swap = (*env)->GetStaticMethodID(env, egl, "eglSwapBuffers",
      "(Landroid/opengl/EGLDisplay;Landroid/opengl/EGLSurface;)Z");
  jmethodID error = (*env)->GetStaticMethodID(env, egl, "eglGetError", "()I");
  jboolean ok = (*env)->CallStaticBooleanMethod(env, egl, swap, java_display, java_surface);
  jint code = (*env)->CallStaticIntMethod(env, egl, error);
  if (live) say(ok && code == EGL_SUCCESS ? "live Java swap taken" : "live Java swap failed check");
  else {
    say(!ok && code == EGL_BAD_SURFACE && (*env)->CallStaticIntMethod(env, egl, error) == EGL_SUCCESS
        ? "late Java swap refused" : "late Java swap failed check");
    if (!java_egl) return;
    // The first query consumes the thread's error, whichever API made the failing call.
    ok = eglSwapBuffers(display, surface);
    code = (*env)->CallStaticIntMethod(env, egl, error);
    EGLint next = eglGetError();
    say(!ok && code == EGL_BAD_SURFACE && next == EGL_SUCCESS ? "Java read native error" : "Java missed native error");
    ok = (*env)->CallStaticBooleanMethod(env, egl, swap, java_display, java_surface);
    code = eglGetError();
    next = (*env)->CallStaticIntMethod(env, egl, error);
    say(!ok && code == EGL_BAD_SURFACE && next == EGL_SUCCESS ? "native read Java error" : "native missed Java error");
    // An unqueried driver error followed by a shim failure must not give two errors.
    ok = (*env)->CallStaticBooleanMethod(env, egl, swap, java_display, java_surface);
    EGLBoolean swapped = eglSwapBuffers(display, surface);
    code = eglGetError();
    next = (*env)->CallStaticIntMethod(env, egl, error);
    say(!ok && !swapped && code == EGL_BAD_SURFACE && next == EGL_SUCCESS ? "one error" : "extra error");

    // Two different failures without an intervening query, in both orders.
    EGLSurface bad = eglCreateWindowSurface(display, config, NULL, NULL);
    ok = (*env)->CallStaticBooleanMethod(env, egl, swap, java_display, java_surface);
    code = (*env)->CallStaticIntMethod(env, egl, error);
    next = eglGetError();
    say(!bad && !ok && code == EGL_BAD_SURFACE && next == EGL_SUCCESS ? "swap error last" : "wrong swap error");
    ok = (*env)->CallStaticBooleanMethod(env, egl, swap, java_display, java_surface);
    bad = eglCreateWindowSurface(display, config, NULL, NULL);
    code = eglGetError();
    next = (*env)->CallStaticIntMethod(env, egl, error);
    say(!ok && !bad && code == EGL_BAD_NATIVE_WINDOW && next == EGL_SUCCESS ? "window error last" : "wrong window error");
  }
}

// Use Java's driver before any native EGL call loads the shim's dispatch table.
static int java_first(JNIEnv *env) {
  jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
  jmethodID get = (*env)->GetStaticMethodID(env, egl, "eglGetDisplay", "(I)Landroid/opengl/EGLDisplay;");
  jobject d = (*env)->CallStaticObjectMethod(env, egl, get, 0);
  jmethodID init = (*env)->GetStaticMethodID(env, egl, "eglInitialize", "(Landroid/opengl/EGLDisplay;[II[II)Z");
  if (!(*env)->CallStaticBooleanMethod(env, egl, init, d, NULL, 0, NULL, 0)) return 0;
  jmethodID swap = (*env)->GetStaticMethodID(env, egl, "eglSwapBuffers",
      "(Landroid/opengl/EGLDisplay;Landroid/opengl/EGLSurface;)Z");
  jfieldID none = (*env)->GetStaticFieldID(env, egl, "EGL_NO_SURFACE", "Landroid/opengl/EGLSurface;");
  jmethodID error = (*env)->GetStaticMethodID(env, egl, "eglGetError", "()I");
  void *(*client)(void *) = (void *(*)(void *))eglGetProcAddress("eglGetNativeClientBufferANDROID");
  jboolean swapped = (*env)->CallStaticBooleanMethod(env, egl, swap, d, (*env)->GetStaticObjectField(env, egl, none));
  int refused = client && !client(NULL);
  jint code = (*env)->CallStaticIntMethod(env, egl, error);
  jint next = (*env)->CallStaticIntMethod(env, egl, error);
  jmethodID end = (*env)->GetStaticMethodID(env, egl, "eglTerminate", "(Landroid/opengl/EGLDisplay;)Z");
  (*env)->CallStaticBooleanMethod(env, egl, end, d);
  return !swapped && refused && code == EGL_BAD_PARAMETER && next == EGL_SUCCESS;
}

static void egl_created(ANativeActivity *activity, ANativeWindow *window) {
  int first = java_egl && java_first(activity->env);
  display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (!display || (intptr_t)display == -1) {
    say("no EGL display");
  } else {
    if (java_egl) say(first ? "Java first error ordered" : "Java first error failed");
    EGLint count = 0;
    const EGLint want[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_SURFACE_TYPE, EGL_WINDOW_BIT, EGL_NONE};
    const EGLint version[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
    if (eglInitialize(display, NULL, NULL) && eglChooseConfig(display, want, &config, 1, &count) && count) {
      context = eglCreateContext(display, config, EGL_NO_CONTEXT, version);
      JNIEnv *env = activity->env;
      saved_surface = (*env)->NewGlobalRef(env, ANativeWindow_toSurface(env, window));
      if (java_egl) {
        jobject wrapper = ANativeWindow_toSurface(env, window);
        surface = java_window(env, wrapper, 1);
        release_surface(env, wrapper);
      } else surface = eglCreateWindowSurface(display, config, window, NULL);
      if (context && surface && eglMakeCurrent(display, surface, surface, context)) {
        if (eglSwapBuffers(display, surface)) say("live swap taken");
        if (!java_egl) current_window(env);
        legacy_swap(env, 1);
        // Leave a red pbuffer current for reading. Only the draw window has the green frame.
        EGLSurface read = EGL_NO_SURFACE;
        if (!java_egl) {
          const EGLint size[] = {EGL_WIDTH, ANativeWindow_getWidth(window), EGL_HEIGHT, ANativeWindow_getHeight(window), EGL_NONE};
          read = eglCreatePbufferSurface(display, config, size);
          if (read && eglMakeCurrent(display, read, read, context)) {
            glClearColor(1, 0, 0, 1);
            glClear(GL_COLOR_BUFFER_BIT);
            if (eglMakeCurrent(display, surface, read, context)) say("separate read bound");
          }
        }
        glClearColor(0, 1, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        java_swap(env, 1);
        if (!java_egl) {
          say(read && eglGetCurrentSurface(EGL_READ) == read && eglGetCurrentSurface(EGL_DRAW) == surface
              ? "separate read restored" : "wrong read surface");
          return;  // the driver checks the pixels before asking for another frame
        }
      }
    }
  }
  ANativeActivity_finish(activity);
}

static void *destroy_read(void *read) {
  if (eglDestroySurface(display, read)) say("read destroyed");
  return NULL;
}

// Reverse the APIs. Java binds and destroys the pbuffer, the NDK swaps and releases it.
static void java_low_memory(ANativeActivity *activity) {
  JNIEnv *env = activity->env;
  EGLint width;
  const EGLint size[] = {EGL_WIDTH, 8, EGL_HEIGHT, 8, EGL_NONE};
  EGLSurface read = eglCreatePbufferSurface(display, config, size);
  if (!read || !eglMakeCurrent(display, read, read, context)) return;
  jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
  jmethodID get = (*env)->GetStaticMethodID(env, egl, "eglGetCurrentSurface", "(I)Landroid/opengl/EGLSurface;");
  jobject target = (*env)->CallStaticObjectMethod(env, egl, get, EGL_READ);
  if (!java_bind(env, target) || !java_destroy(env, target)) return;
  glClearColor(1, 1, 0, 1);
  glClear(GL_COLOR_BUFFER_BIT);
  if (!eglDestroySurface(display, read) && eglGetError() == EGL_BAD_SURFACE
      && !eglMakeCurrent(display, surface, read, context) && eglGetError() == EGL_BAD_SURFACE
      && eglSwapBuffers(display, surface) && eglGetError() == EGL_SUCCESS
      && eglGetCurrentSurface(EGL_READ) == read && eglGetCurrentSurface(EGL_DRAW) == surface
      && eglReleaseThread() && !eglQuerySurface(display, read, EGL_WIDTH, &width)
      && eglGetError() == EGL_BAD_SURFACE) say("Java read released");
  eglMakeCurrent(display, surface, surface, context);
}

// The driver has checked the green frame. Destroy the red pbuffer on another thread
// while it is still current here, then present a new colour through EGL14.
static void egl_low_memory(ANativeActivity *activity) {
  EGLSurface read = eglGetCurrentSurface(EGL_READ);
  pthread_t thread;
  if (!read || read == surface || pthread_create(&thread, NULL, destroy_read, read)) return;
  pthread_join(thread, NULL);
  glClearColor(0, 0, 1, 1);
  glClear(GL_COLOR_BUFFER_BIT);
  java_swap(activity->env, 1);
  say(eglGetCurrentSurface(EGL_READ) == read && eglGetCurrentSurface(EGL_DRAW) == surface
      && eglGetCurrentContext() == context ? "destroyed read still current" : "lost binding");
  EGLint width;
  JNIEnv *env = activity->env;
  if (java_bind(env, java_surface) && !eglQuerySurface(display, read, EGL_WIDTH, &width)
      && eglGetError() == EGL_BAD_SURFACE) say("read released");
  activity->callbacks->onLowMemory = java_low_memory;
}

static void egl_stopped(ANativeActivity *activity) {
  if (!surface) return;
  JNIEnv *env = activity->env;
  if (eglGetCurrentSurface(EGL_DRAW) == surface) {
    EGLBoolean swapped = eglSwapBuffers(display, surface);
    say(!swapped && eglGetError() == EGL_BAD_SURFACE && eglGetError() == EGL_SUCCESS
        ? "late swap refused" : "late swap failed check");
    java_swap(env, 0);
    legacy_swap(env, 0);
    EGLSurface bad = java_window(env, saved_surface, 0);
    EGLint code = eglGetError();
    jclass egl = (*env)->FindClass(env, "android/opengl/EGL14");
    jint next = (*env)->CallStaticIntMethod(env, egl, (*env)->GetStaticMethodID(env, egl, "eglGetError", "()I"));
    say(!bad && code == EGL_BAD_NATIVE_WINDOW && next == EGL_SUCCESS ? "late create refused" : "late create failed check");
  }
  eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  if (java_egl) eglDestroySurface(display, surface);
  else {
    say(java_destroy(env, java_surface) && eglGetError() == EGL_SUCCESS ? "Java destroyed window" : "Java destroy failed");
  }
  eglDestroyContext(display, context);
  eglTerminate(display);
  if (saved_surface) {
    release_surface(env, saved_surface);
    (*env)->DeleteGlobalRef(env, saved_surface);
  }
  (*env)->DeleteGlobalRef(env, java_surface);
  (*env)->DeleteGlobalRef(env, java_display);
}

void Egl_onCreate(ANativeActivity *activity, void *saved_state, size_t saved_state_size) {
  activity->callbacks->onNativeWindowCreated = egl_created;
  activity->callbacks->onStop = egl_stopped;
  if (!java_egl) activity->callbacks->onLowMemory = egl_low_memory;
}

void JavaEgl_onCreate(ANativeActivity *activity, void *saved_state, size_t saved_state_size) {
  java_egl = 1;
  Egl_onCreate(activity, saved_state, saved_state_size);
}
