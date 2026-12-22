// libmissingfixture.so: imports apksim has no implementation of, which a device has. Each must fail as that function
// fails (NULL, 0, an error number), not with the -1 of a system call: -1 as a pointer crashed the caller in strlen
// (issue 897), and as glGetError's answer it kept an error loop going for ever. No GL context is current, so a device
// answers the GL calls with nothing too; where it has the function, its answer is taken as it is.
#include <EGL/egl.h>
#include <android/native_window_jni.h>
#include <dlfcn.h>
#include <errno.h>
#include <sys/time.h>
#include <GLES3/gl3.h>
#include <jni.h>
#include <media/NdkMediaFormat.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static char err[256];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define BAD(p) ((intptr_t)(p) == -1)

static const char *check(JNIEnv *env, jobject surface) {
  // Robolectric's library has one that crashed on a Surface with nothing behind it (issue 899).
  ANativeWindow *window = ANativeWindow_fromSurface(env, surface);
  if (BAD(window)) FAIL("ANativeWindow_fromSurface returned -1");
  if (window) ANativeWindow_release(window);
  GLint count = 0;
  glGetIntegerv(GL_NUM_EXTENSIONS, &count);
  const GLubyte *name = glGetStringi(GL_EXTENSIONS, 0);
  if (BAD(name)) FAIL("glGetStringi returned -1");
  if (name) FAIL("glGetStringi returned %p with no context", (const void *)name);
  for (GLint i = 0; i < count; i++) if (!glGetStringi(GL_EXTENSIONS, (GLuint)i)) FAIL("%d extensions, number %d is NULL", count, i);
  // Shader introspection, whose name buffer is the seventh argument (on the stack on x86_64).
  struct { GLsizei length; GLint size; GLenum type; char name[8]; char after[8]; } u = {-7, -7, 7, "garbage", "garbage"};
  glGetActiveUniform(1, 0, sizeof u.name, &u.length, &u.size, &u.type, u.name);
  if (memcmp(u.after, "garbage", 8)) FAIL("glGetActiveUniform wrote past the name");
  glGetActiveAttrib(1, 0, sizeof u.name, &u.length, &u.size, &u.type, u.name);
  if (memcmp(u.after, "garbage", 8)) FAIL("glGetActiveAttrib wrote past the name");
  int errors = 0;
  while (glGetError() != GL_NO_ERROR) if (++errors > 100) FAIL("glGetError never ends");
  if (glMapBufferRange(GL_ARRAY_BUFFER, 0, 4, GL_MAP_READ_BIT)) FAIL("glMapBufferRange returned a pointer with no context");
  EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (BAD(display)) FAIL("eglGetDisplay returned -1");
  EGLBoolean made = eglMakeCurrent(EGL_NO_DISPLAY, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  if (made != EGL_TRUE && made != EGL_FALSE) FAIL("eglMakeCurrent returned %d", (int)made);
  for (errors = 0; eglGetError() != EGL_SUCCESS;) if (++errors > 100) FAIL("eglGetError never ends");
  AMediaFormat *format = AMediaFormat_new();
  if (BAD(format)) FAIL("AMediaFormat_new returned -1");
  if (format) AMediaFormat_delete(format);
  const char *volatile *key = (const char *volatile *)&AMEDIAFORMAT_KEY_MIME;
  if (*key && (*key)[0] != 'm') FAIL("AMEDIAFORMAT_KEY_MIME is %p", (const void *)*key);
  clockid_t clock = 0;
  int r = pthread_getcpuclockid(pthread_self(), &clock);
  if (r < 0) FAIL("pthread_getcpuclockid returned %d, not an error number", r);
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_MissingFixture_check(JNIEnv *env, jobject self, jobject surface) {
  (void)self;
  return (*env)->NewStringUTF(env, check(env, surface));
}

// What an app gets for names the host has, but not as Android's are (scripts/native-census.tsv: host-differs). Only
// apksim refuses them.
static const char *refused(void) {
  struct itimerval never = {{0, 0}, {0, 0}};
  errno = 0;
  if (setitimer(ITIMER_VIRTUAL, &never, NULL) != -1 || errno != ENOSYS) FAIL("setitimer was bound (errno %d)", errno);
  static const char *names[] = {"setitimer", "alarm", "sigset", "__android_log_set_aborter", "__android_log_set_logger", "fts_open"};
  for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
    dlerror();
    if (dlsym(RTLD_DEFAULT, names[i])) FAIL("dlsym found %s", names[i]);
    const char *why = dlerror();
    if (!why || !strstr(why, names[i])) FAIL("dlerror after dlsym(%s): %s", names[i], why ? why : "NULL");
  }
  return "refused";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_MissingFixture_refused(JNIEnv *env, jobject self) {
  (void)self;
  return (*env)->NewStringUTF(env, refused());
}
