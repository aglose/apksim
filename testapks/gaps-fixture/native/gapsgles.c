// The known-gaps fixture's library that draws with OpenGL ES and does not look at what EGL answers: where there is no
// library for it, the process ends in native code (scripts/gles-check.py --launch).
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <jni.h>
#include <stdlib.h>

static const GLubyte *renderer(void) {
  EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  eglInitialize(display, NULL, NULL);
  return glGetString(GL_RENDERER);  // NULL: no context is current, whatever the machine has
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_Main_00024Gles_crash(JNIEnv *env, jclass cls) {
  (void) env;
  (void) cls;
  const volatile GLubyte *name = renderer();
  *(volatile int *) 16 = name ? name[0] : 0;
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_Main_00024Gles_abort(JNIEnv *env, jclass cls) {
  (void) env;
  (void) cls;
  if (!renderer()) abort();
}
