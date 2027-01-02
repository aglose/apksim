// libeglfixture.so: native EGL, GLES and ANativeWindow as an engine uses them (Flutter's, a game's, a video player's):
// a context on a pbuffer drawn into and read back, functions found through eglGetProcAddress, calls with arguments on
// the stack (glBlitFramebuffer's ten, glTexSubImage3D's eleven), a window surface on a view's Surface whose frames the
// view shows after eglSwapBuffers, the same Surface drawn in software (ANativeWindow_lock, unlockAndPost), and a render
// thread that draws frames until it is stopped; and textures of an AHardwareBuffer (EGLImage) and of a SurfaceTexture,
// sampled with samplerExternalOES. Each check returns "ok" (the window ones "ok WIDTHxHEIGHT") or what
// went wrong. A device passes them all. The test app's NativeEglTest and its apksim://nativegl screen call them through
// EglFixture. Built by build.sh into the test app's jniLibs.
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <GLES2/gl2ext.h>
#include <android/hardware_buffer.h>
#include <android/hardware_buffer_jni.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static __thread char err[256];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

typedef struct {
  EGLDisplay display;
  EGLConfig config;
  EGLContext context;
  int initialized;
} Egl;

// With [samples] over 1, a config of that many if there is one, and else one of a single sample, as an engine asks.
static const char *egl_open_samples(Egl *e, int samples) {
  e->display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (e->display == EGL_NO_DISPLAY) FAIL("eglGetDisplay: no display (error 0x%x)", eglGetError());
  EGLint major = 0, minor = 0;
  if (!eglInitialize(e->display, &major, &minor)) FAIL("eglInitialize failed: 0x%x", eglGetError());
  e->initialized = 1;
  if (major != 1 || minor < 4) FAIL("EGL %d.%d", major, minor);
  if (!eglQueryString(e->display, EGL_EXTENSIONS) || !eglQueryString(e->display, EGL_VENDOR)) FAIL("eglQueryString is NULL");
  // What Flutter's engine asks for its window: RGBA 8888 with a stencil buffer, drawn by OpenGL ES 2 or later.
  const EGLint want[] = {EGL_SURFACE_TYPE, EGL_WINDOW_BIT | EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
                         EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
                         EGL_DEPTH_SIZE, 0, EGL_STENCIL_SIZE, 8, EGL_NONE};
  EGLint count = 0;
  // For a window, which is what a config is for when nothing is said.
  EGLint many[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8,
                   EGL_ALPHA_SIZE, 8, EGL_STENCIL_SIZE, 8, EGL_SAMPLES, samples, EGL_NONE};
  if (samples > 1 && !eglChooseConfig(e->display, many, &e->config, 1, &count)) FAIL("eglChooseConfig for %d samples: error 0x%x", samples, eglGetError());
  many[sizeof many / sizeof many[0] - 2] = 0;
  const EGLint *one = samples > 1 ? many : want;
  if (!count && (!eglChooseConfig(e->display, one, &e->config, 1, &count) || count < 1)) FAIL("eglChooseConfig: %d configs, error 0x%x", count, eglGetError());
  EGLint stencil = 0, visual = -1, surfaces = 0;
  if (!eglGetConfigAttrib(e->display, e->config, EGL_SURFACE_TYPE, &surfaces) || !(surfaces & EGL_WINDOW_BIT)) FAIL("a window's config has surface types 0x%x", surfaces);
  if (!eglGetConfigAttrib(e->display, e->config, EGL_STENCIL_SIZE, &stencil) || stencil < 8) FAIL("stencil size %d", stencil);
  if (!eglGetConfigAttrib(e->display, e->config, EGL_NATIVE_VISUAL_ID, &visual)) FAIL("no EGL_NATIVE_VISUAL_ID: 0x%x", eglGetError());
  const EGLint version[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
  e->context = eglCreateContext(e->display, e->config, EGL_NO_CONTEXT, version);
  if (e->context == EGL_NO_CONTEXT) FAIL("eglCreateContext failed: 0x%x", eglGetError());
  return NULL;
}

static const char *egl_open(Egl *e) { return egl_open_samples(e, 1); }

static void egl_close(Egl *e, EGLSurface surface) {
  eglMakeCurrent(e->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  if (surface != EGL_NO_SURFACE) eglDestroySurface(e->display, surface);
  if (e->context != EGL_NO_CONTEXT) eglDestroyContext(e->display, e->context);
  if (e->initialized) eglTerminate(e->display);  // one user less: others go on drawing
  eglReleaseThread();
}

static int is(const uint8_t *px, int r, int g, int b) {
  return abs(px[0] - r) <= 2 && abs(px[1] - g) <= 2 && abs(px[2] - b) <= 2;
}

static GLuint program(const char *vertex, const char *fragment) {
  GLuint p = glCreateProgram();
  const char *sources[2] = {vertex, fragment};
  const GLenum kinds[2] = {GL_VERTEX_SHADER, GL_FRAGMENT_SHADER};
  for (int i = 0; i < 2; i++) {
    GLuint s = glCreateShader(kinds[i]);
    glShaderSource(s, 1, &sources[i], NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) return 0;
    glAttachShader(p, s);
    glDeleteShader(s);
  }
  glBindAttribLocation(p, 0, "position");
  glLinkProgram(p);
  GLint ok = 0;
  glGetProgramiv(p, GL_LINK_STATUS, &ok);
  return ok ? p : 0;
}

// Blue, with the top left quarter red: the first row a view shows is the last one OpenGL has. [alpha] is what the clears
// leave in the alpha channel, which an opaque view ignores.
static void draw_quarters(int width, int height, float alpha) {
  glViewport(0, 0, width, height);
  glDisable(GL_SCISSOR_TEST);
  glClearColor(0, 0, 1, alpha);
  glClear(GL_COLOR_BUFFER_BIT);
  glEnable(GL_SCISSOR_TEST);
  glScissor(0, height - height / 2, width / 2, height / 2);
  glClearColor(1, 0, 0, alpha);
  glClear(GL_COLOR_BUFFER_BIT);
  glDisable(GL_SCISSOR_TEST);
}

static const char *offscreen_drawn(Egl *e, EGLSurface surface) {
  enum { N = 16 };
  if (eglGetCurrentContext() != e->context) FAIL("eglGetCurrentContext is not the context made current");
  if (eglGetCurrentSurface(EGL_DRAW) != surface || eglGetCurrentSurface(EGL_READ) != surface) FAIL("eglGetCurrentSurface is not the pbuffer");
  if (eglGetCurrentDisplay() != e->display) FAIL("eglGetCurrentDisplay is not the display");
  // eglGetError is the last call's: a failure nobody asked about is over once another call succeeds.
  EGLint id = 0;
  if (eglCreateWindowSurface(e->display, e->config, NULL, NULL) != EGL_NO_SURFACE || eglGetError() != EGL_BAD_NATIVE_WINDOW) FAIL("eglCreateWindowSurface(NULL) was not EGL_BAD_NATIVE_WINDOW");
  eglCreateWindowSurface(e->display, e->config, NULL, NULL);
  if (!eglQuerySurface(e->display, surface, EGL_CONFIG_ID, &id) || !id) FAIL("eglQuerySurface gives no config");
  EGLint left = eglGetError();
  if (left != EGL_SUCCESS) FAIL("eglGetError after a call that succeeded: 0x%x", left);
  const char *version = (const char *)glGetString(GL_VERSION);
  if (!version || strncmp(version, "OpenGL ES ", 10)) FAIL("GL_VERSION is %s", version ? version : "NULL");
  uint8_t px[N * N * 4];
  draw_quarters(N, N, 1);
  glReadPixels(0, 0, N, N, GL_RGBA, GL_UNSIGNED_BYTE, px);
  if (!is(px + ((N - 1) * N + 1) * 4, 255, 0, 0)) FAIL("the top left is not red: %d %d %d", px[((N - 1) * N + 1) * 4], px[((N - 1) * N + 1) * 4 + 1], px[((N - 1) * N + 1) * 4 + 2]);
  if (!is(px + 4, 0, 0, 255) || !is(px + ((N - 1) * N + N - 1) * 4, 0, 0, 255)) FAIL("the bottom left or top right is not blue");

  // A program, a uniform and a triangle over the whole target.
  GLuint p = program("attribute vec2 position; void main() { gl_Position = vec4(position, 0.0, 1.0); }",
                     "precision mediump float; uniform vec4 colour; void main() { gl_FragColor = colour; }");
  if (!p) FAIL("the shaders did not compile or link");
  glUseProgram(p);
  glUniform4f(glGetUniformLocation(p, "colour"), 0, 1, 0, 1);
  static const GLfloat corners[] = {-1, -1, 3, -1, -1, 3};
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, corners);
  glEnableVertexAttribArray(0);
  glDrawArrays(GL_TRIANGLES, 0, 3);
  glReadPixels(0, 0, N, N, GL_RGBA, GL_UNSIGNED_BYTE, px);
  if (!is(px + (8 * N + 8) * 4, 0, 255, 0)) FAIL("the triangle is not green: %d %d %d", px[(8 * N + 8) * 4], px[(8 * N + 8) * 4 + 1], px[(8 * N + 8) * 4 + 2]);
  glDeleteProgram(p);

  // Ten arguments, the last two on the stack: the default framebuffer's green into a texture, read back from it. Once
  // by the imported name and once through eglGetProcAddress, as engines find their functions.
  typedef void (*Blit)(GLint, GLint, GLint, GLint, GLint, GLint, GLint, GLint, GLbitfield, GLenum);
  Blit blits[2] = {glBlitFramebuffer, (Blit)eglGetProcAddress("glBlitFramebuffer")};
  if (!blits[1]) FAIL("eglGetProcAddress(glBlitFramebuffer) is NULL");
  if (!eglGetProcAddress("glClear") || !eglGetProcAddress("eglSwapBuffers")) FAIL("eglGetProcAddress(glClear or eglSwapBuffers) is NULL");
  for (int i = 0; i < 2; i++) {
    GLuint texture = 0, target = 0;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, N, N, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glGenFramebuffers(1, &target);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, target);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
    if (glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) FAIL("the texture's framebuffer is incomplete");
    glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
    blits[i](0, 0, N, N, 0, 0, N, N, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    GLenum error = glGetError();
    if (error) FAIL("glBlitFramebuffer (%s): error 0x%x", i ? "eglGetProcAddress" : "imported", error);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, target);
    memset(px, 0, sizeof px);
    glReadPixels(0, 0, N, N, GL_RGBA, GL_UNSIGNED_BYTE, px);
    if (!is(px + (8 * N + 8) * 4, 0, 255, 0)) FAIL("the blitted texture is not green (%s)", i ? "eglGetProcAddress" : "imported");
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glDeleteFramebuffers(1, &target);
    glDeleteTextures(1, &texture);
  }

  // Eleven arguments, three on the stack: one layer of a 2x2x2 array texture written, then read back.
  GLuint layers = 0, reader = 0;
  glGenTextures(1, &layers);
  glBindTexture(GL_TEXTURE_2D_ARRAY, layers);
  glTexImage3D(GL_TEXTURE_2D_ARRAY, 0, GL_RGBA8, 2, 2, 2, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
  static const uint8_t yellow[16] = {255, 255, 0, 255, 255, 255, 0, 255, 255, 255, 0, 255, 255, 255, 0, 255};
  glTexSubImage3D(GL_TEXTURE_2D_ARRAY, 0, 0, 0, 1, 2, 2, 1, GL_RGBA, GL_UNSIGNED_BYTE, yellow);
  GLenum error = glGetError();
  if (error) FAIL("glTexSubImage3D: error 0x%x", error);
  glGenFramebuffers(1, &reader);
  glBindFramebuffer(GL_FRAMEBUFFER, reader);
  glFramebufferTextureLayer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, layers, 0, 1);
  memset(px, 0, sizeof px);
  glReadPixels(0, 0, 2, 2, GL_RGBA, GL_UNSIGNED_BYTE, px);
  if (!is(px + 12, 255, 255, 0)) FAIL("the array texture's second layer is not yellow: %d %d %d", px[12], px[13], px[14]);
  glBindFramebuffer(GL_FRAMEBUFFER, 0);
  glDeleteFramebuffers(1, &reader);
  glDeleteTextures(1, &layers);
  if (!eglSwapBuffers(e->display, surface)) FAIL("eglSwapBuffers of a pbuffer failed: 0x%x", eglGetError());
  while ((error = glGetError())) FAIL("a GL error was left: 0x%x", error);
  return "ok";
}

// Multisampled framebuffers and invalidated ones, as Rive draws with them (issue 1141). The emulator's ANGLE lost what
// was drawn after an invalidate, and what a multisampled one had once another was bound, as for a resolve (native/msaaresolve.c).
// It shows for certain on a target of this size: a small one's samples stayed in the GPU's memory by luck.
enum { MS = 600 };
typedef struct { GLuint framebuffer, colour, depth; } Target;

static Target multisampled_target(GLenum depth) {
  Target t;
  glGenFramebuffers(1, &t.framebuffer);
  glGenRenderbuffers(1, &t.colour);
  glGenRenderbuffers(1, &t.depth);
  glBindFramebuffer(GL_FRAMEBUFFER, t.framebuffer);
  glBindRenderbuffer(GL_RENDERBUFFER, t.colour);
  glRenderbufferStorageMultisample(GL_RENDERBUFFER, 4, GL_RGBA8, MS, MS);
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, t.colour);
  glBindRenderbuffer(GL_RENDERBUFFER, t.depth);
  glRenderbufferStorageMultisample(GL_RENDERBUFFER, 4, depth, MS, MS);
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, depth == GL_DEPTH_COMPONENT24 ? GL_DEPTH_ATTACHMENT : GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, t.depth);
  glBindRenderbuffer(GL_RENDERBUFFER, 0);
  return t;
}

static void target_free(Target *t) {
  glDeleteFramebuffers(1, &t->framebuffer);
  glDeleteRenderbuffers(1, &t->colour);
  glDeleteRenderbuffers(1, &t->depth);
}

// Green over the bottom half, or all of the target, at depth [z] (-1 to 1, the far end).
static void draw_green(GLuint p, float z, int half) {
  const GLfloat corners[] = {-1, -1, z, 3, -1, z, -1, 3, z};
  glUseProgram(p);
  glUniform4f(glGetUniformLocation(p, "colour"), 0, 1, 0, 1);
  glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, corners);
  glEnableVertexAttribArray(0);
  if (half) glEnable(GL_SCISSOR_TEST);
  glScissor(0, 0, MS, MS / 2);
  glDrawArrays(GL_TRIANGLES, 0, 3);
  glDisable(GL_SCISSOR_TEST);
}

// The state a resolve must leave alone: bindings, the read buffer, and what is attached to the framebuffer read.
static void state(GLint v[10]) {
  static const GLenum bound[] = {GL_DRAW_FRAMEBUFFER_BINDING, GL_READ_FRAMEBUFFER_BINDING, GL_RENDERBUFFER_BINDING, GL_TEXTURE_BINDING_2D, GL_READ_BUFFER};
  static const GLenum attached[] = {GL_COLOR_ATTACHMENT0, GL_DEPTH_ATTACHMENT, GL_STENCIL_ATTACHMENT};
  memset(v, 0, 10 * sizeof *v);
  for (int i = 0; i < 5; i++) glGetIntegerv(bound[i], &v[i]);
  for (int i = 0; i < 3; i++) glGetFramebufferAttachmentParameteriv(GL_READ_FRAMEBUFFER, attached[i], GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &v[5 + i]);
  for (int i = 0; i < 2; i++) glGetFramebufferAttachmentParameteriv(GL_READ_FRAMEBUFFER, attached[i], v[5 + i] ? GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME : GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &v[8 + i]);
}

// [from] into [to], with [from] bound again after it. 0: it changed the state.
static int resolve(GLuint from, GLuint to) {
  GLint before[10], after[10];
  glBindFramebuffer(GL_READ_FRAMEBUFFER, from);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, to);
  state(before);
  glBlitFramebuffer(0, 0, MS, MS, 0, 0, MS, MS, GL_COLOR_BUFFER_BIT, GL_NEAREST);
  state(after);
  glBindFramebuffer(GL_FRAMEBUFFER, from);
  return !memcmp(before, after, sizeof before);
}

// NULL when [framebuffer] is red but for the green half.
enum { NO_GREEN, GREEN_BELOW, GREEN_ABOVE };
static const char *halves(GLuint framebuffer, int half, const char *what) {
  uint8_t *px = calloc(MS * MS, 4);
  if (!px) FAIL("no memory");
  glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
  glReadPixels(0, 0, MS, MS, GL_RGBA, GL_UNSIGNED_BYTE, px);
  int wrong = 0, first = -1;
  for (int i = 0; i < MS * MS; i++) {
    int green = half && (half == GREEN_BELOW) == (i < MS * (MS / 2));
    if (!is(px + i * 4, green ? 0 : 255, green ? 255 : 0, 0) && !wrong++) first = i;
  }
  if (wrong) snprintf(err, sizeof err, "%s: %d of %d pixels are wrong, the first %d, %d is %d %d %d", what, wrong, MS * MS, first % MS, first / MS, px[first * 4], px[first * 4 + 1], px[first * 4 + 2]);
  free(px);
  if (wrong) return err;
  GLenum error = glGetError();
  if (error) FAIL("%s: error 0x%x", what, error);
  return NULL;
}

static const char *multisampled_drawn(Egl *e, EGLSurface surface) {
  (void)e, (void)surface;
  static const GLenum attachments[] = {GL_COLOR_ATTACHMENT0, GL_DEPTH_ATTACHMENT, GL_STENCIL_ATTACHMENT};
  const char *bad;
  GLuint p = program("attribute vec3 position; void main() { gl_Position = vec4(position, 1.0); }",
                     "precision mediump float; uniform vec4 colour; void main() { gl_FragColor = colour; }");
  GLuint sampler = program("attribute vec2 position; varying vec2 at; void main() { gl_Position = vec4(position, 0.0, 1.0); at = position * 0.5 + 0.5; }",
                           "precision mediump float; varying vec2 at; uniform sampler2D image; void main() { gl_FragColor = texture2D(image, at); }");
  if (!p || !sampler) FAIL("the shaders did not compile or link");
  GLuint textures[2], singles[2];
  glGenTextures(2, textures);
  glGenFramebuffers(2, singles);
  for (int i = 0; i < 2; i++) {
    glBindTexture(GL_TEXTURE_2D, textures[i]);
    glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, MS, MS);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glBindFramebuffer(GL_FRAMEBUFFER, singles[i]);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, textures[i], 0);
  }
  glViewport(0, 0, MS, MS);
  glClearColor(1, 0, 0, 1);

  // Invalidated, cleared and resolved, by each function that invalidates.
  typedef void (*Discard)(GLenum, GLsizei, const GLenum *);
  Discard discard = strstr((const char *)glGetString(GL_EXTENSIONS), "GL_EXT_discard_framebuffer") ? (Discard)eglGetProcAddress("glDiscardFramebufferEXT") : NULL;
  for (int i = 0; i < 4; i++) {
    static const char *const what[] = {"invalidate colour, clear, resolve", "invalidate all, clear, resolve", "invalidate a part, clear, resolve", "discard, clear, resolve"};
    if (i == 3 && !discard) continue;
    Target t = multisampled_target(GL_DEPTH24_STENCIL8);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) FAIL("the multisampled framebuffer is incomplete");
    if (i < 2) glInvalidateFramebuffer(GL_FRAMEBUFFER, i ? 3 : 1, attachments);
    if (i == 2) glInvalidateSubFramebuffer(GL_FRAMEBUFFER, 1, attachments, 0, 0, MS, MS);
    if (i == 3) discard(GL_FRAMEBUFFER, 1, attachments);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    if (!resolve(t.framebuffer, singles[0])) FAIL("%s: glBlitFramebuffer changed the context's state", what[i]);
    if ((bad = halves(singles[0], NO_GREEN, what[i]))) return bad;
    target_free(&t);
  }

  // Drawn on after a resolve: plainly, with a depth test that all passes, and behind what is in the depth buffer from
  // before the resolve (one of depth alone, then with a stencil).
  for (int i = 0; i < 4; i++) {
    static const char *const what[] = {"clear, resolve, draw half, resolve", "clear, resolve, draw half with a depth test, resolve",
                                       "half of the depth buffer near, resolve, draw behind it, resolve", "the same with a stencil buffer"};
    Target t = multisampled_target(i == 2 ? GL_DEPTH_COMPONENT24 : GL_DEPTH24_STENCIL8);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    if (i) glEnable(GL_DEPTH_TEST);
    if (i >= 2) {  // half of the depth is near, all of the colour red again
      draw_green(p, -0.5f, 1);
      glClear(GL_COLOR_BUFFER_BIT);
    }
    if (!resolve(t.framebuffer, singles[1])) FAIL("%s: glBlitFramebuffer changed the context's state", what[i]);
    draw_green(p, 0, i < 2);
    if (!resolve(t.framebuffer, singles[0])) FAIL("%s: glBlitFramebuffer changed the context's state", what[i]);
    glDisable(GL_DEPTH_TEST);
    if ((bad = halves(singles[0], i < 2 ? GREEN_BELOW : GREEN_ABOVE, what[i]))) return bad;
    target_free(&t);
  }

  // Left for another framebuffer and drawn on, with no resolve in between.
  Target left = multisampled_target(GL_DEPTH24_STENCIL8);
  glClear(GL_COLOR_BUFFER_BIT);
  glBindFramebuffer(GL_FRAMEBUFFER, singles[1]);
  draw_green(p, 0, 0);
  glBindFramebuffer(GL_FRAMEBUFFER, left.framebuffer);
  draw_green(p, 0, 1);
  if (!resolve(left.framebuffer, singles[0])) FAIL("glBlitFramebuffer changed the context's state");
  if ((bad = halves(singles[0], GREEN_BELOW, "clear, draw elsewhere, draw half, resolve"))) return bad;

  // The depth alone invalidated, then half of it near, and drawn behind that in a later pass: multisampled, and not.
  for (int i = 0; i < 2; i++) {
    static const char *const what[] = {"depth invalidated, half of it near, draw elsewhere, draw behind it", "the same, multisampled"};
    if (!i) {
      glBindFramebuffer(GL_FRAMEBUFFER, singles[0]);
      glBindRenderbuffer(GL_RENDERBUFFER, left.depth);
      glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, MS, MS);
      glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, left.depth);
      glBindRenderbuffer(GL_RENDERBUFFER, 0);
    } else {
      target_free(&left);
      left = multisampled_target(GL_DEPTH24_STENCIL8);
    }
    GLuint near = i ? left.framebuffer : singles[0];
    glInvalidateFramebuffer(GL_FRAMEBUFFER, 2, attachments + 1);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    glEnable(GL_DEPTH_TEST);
    draw_green(p, -0.5f, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glBindFramebuffer(GL_FRAMEBUFFER, singles[1]);
    draw_green(p, 0, 0);
    glBindFramebuffer(GL_FRAMEBUFFER, near);
    draw_green(p, 0, 0);
    glDisable(GL_DEPTH_TEST);
    if (i && !resolve(near, singles[0])) FAIL("%s: glBlitFramebuffer changed the context's state", what[i]);
    if ((bad = halves(singles[0], GREEN_ABOVE, what[i]))) return bad;
    glBindFramebuffer(GL_FRAMEBUFFER, singles[0]);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, 0);
  }
  target_free(&left);

  // An invalidated texture, drawn into and then sampled.
  glBindFramebuffer(GL_FRAMEBUFFER, singles[1]);
  glInvalidateFramebuffer(GL_FRAMEBUFFER, 1, attachments);
  glClear(GL_COLOR_BUFFER_BIT);
  draw_green(p, 0, 1);
  glBindFramebuffer(GL_FRAMEBUFFER, singles[0]);
  glBindTexture(GL_TEXTURE_2D, textures[1]);
  glUseProgram(sampler);
  static const GLfloat corners[] = {-1, -1, 3, -1, -1, 3};
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, corners);
  glDrawArrays(GL_TRIANGLES, 0, 3);
  if ((bad = halves(singles[0], GREEN_BELOW, "a texture invalidated, drawn into and sampled"))) return bad;

  // The library's own errors, and the app's from before, are as they were.
  Target t = multisampled_target(GL_DEPTH24_STENCIL8);
  static const GLenum wrong[] = {GL_COLOR_ATTACHMENT0, GL_COLOR};
  glInvalidateFramebuffer(GL_FRAMEBUFFER, 2, wrong);
  GLenum error = glGetError();
  if (error != GL_INVALID_ENUM) FAIL("glInvalidateFramebuffer of GL_COLOR of a framebuffer object: 0x%x", error);
  glInvalidateFramebuffer(GL_TEXTURE_2D, 1, attachments);
  if ((error = glGetError()) != GL_INVALID_ENUM) FAIL("glInvalidateFramebuffer of no framebuffer: 0x%x", error);
  glEnable(0x7fff);
  glInvalidateFramebuffer(GL_FRAMEBUFFER, 1, attachments);
  resolve(t.framebuffer, singles[0]);
  if ((error = glGetError()) != GL_INVALID_ENUM) FAIL("an error from before a resolve is 0x%x after it", error);
  target_free(&t);
  glBindFramebuffer(GL_FRAMEBUFFER, 0);
  glDeleteFramebuffers(2, singles);
  glDeleteTextures(2, textures);
  glDeleteProgram(p);
  glDeleteProgram(sampler);
  if ((error = glGetError())) FAIL("a GL error was left: 0x%x", error);
  return "ok";
}

// What [drawn] says of a context on a pbuffer of its own.
static const char *offscreen(const char *(*drawn)(Egl *, EGLSurface)) {
  Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT, 0};
  const char *bad = egl_open(&e);
  if (bad) {
    egl_close(&e, EGL_NO_SURFACE);
    return bad;
  }
  const EGLint size[] = {EGL_WIDTH, 16, EGL_HEIGHT, 16, EGL_NONE};
  EGLSurface surface = eglCreatePbufferSurface(e.display, e.config, size);
  if (surface == EGL_NO_SURFACE) {
    snprintf(err, sizeof err, "eglCreatePbufferSurface failed: 0x%x", eglGetError());
    egl_close(&e, EGL_NO_SURFACE);
    return err;
  }
  const char *r;
  if (!eglMakeCurrent(e.display, surface, surface, e.context)) {
    snprintf(err, sizeof err, "eglMakeCurrent failed: 0x%x", eglGetError());
    r = err;
  } else {
    r = drawn(&e, surface);
  }
  egl_close(&e, surface);
  if (!strcmp(r, "ok") && eglGetCurrentContext() != EGL_NO_CONTEXT) return "a context is still current after it was released";
  return r;
}

// Whether this machine has an EGL for native code at all: a display that initializes. A device always has; apksim has
// where a GLES library was found (NativeEglTest skips its cases elsewhere).
JNIEXPORT jboolean JNICALL Java_dev_apksim_composeapp_EglFixture_available(JNIEnv *env, jobject self) {
  (void)env, (void)self;
  EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  EGLint major = 0, minor = 0;
  if (display == EGL_NO_DISPLAY || (intptr_t)display == -1 || eglInitialize(display, &major, &minor) != EGL_TRUE) return 0;
  eglTerminate(display);
  return major == 1;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_offscreen(JNIEnv *env, jobject self) {
  (void)self;
  return (*env)->NewStringUTF(env, offscreen(offscreen_drawn));
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_multisampled(JNIEnv *env, jobject self) {
  (void)self;
  return (*env)->NewStringUTF(env, offscreen(multisampled_drawn));
}

// Two users of the display, as two libraries of an app are: the first one's eglTerminate leaves the second's context and
// window surface drawing. With [last] (apksim, where nobody else is left) the second leaves without destroying them, and
// they are gone, as is what they held of the window. The next contexts, which may have the addresses of those, start with
// no external texture bound (native/externaltex.c keeps note of them by context).
static const char *users(JNIEnv *env, jobject surface, int last) {
  Egl a = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT, 0}, b = a;
  ANativeWindow *native = ANativeWindow_fromSurface(env, surface);
  if (!native) FAIL("ANativeWindow_fromSurface returned NULL");
  const char *r = egl_open(&a);
  if (!r) r = egl_open(&b);
  if (r) return r;
  EGLSurface egl = eglCreateWindowSurface(b.display, b.config, native, NULL);
  if (egl == EGL_NO_SURFACE) FAIL("eglCreateWindowSurface failed: 0x%x", eglGetError());
  egl_close(&a, EGL_NO_SURFACE);
  if (!eglMakeCurrent(b.display, egl, egl, b.context)) FAIL("eglMakeCurrent after another user's eglTerminate: 0x%x", eglGetError());
  draw_quarters(ANativeWindow_getWidth(native), ANativeWindow_getHeight(native), 1);
  if (!eglSwapBuffers(b.display, egl)) FAIL("eglSwapBuffers after another user's eglTerminate: 0x%x", eglGetError());
  if (!last) {
    egl_close(&b, egl);
    ANativeWindow_release(native);
    return "ok";
  }
  GLuint texture = 0;
  glGenTextures(1, &texture);
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, texture);
  eglMakeCurrent(b.display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  if (!eglTerminate(b.display)) FAIL("the last eglTerminate failed: 0x%x", eglGetError());
  if (!eglTerminate(b.display)) FAIL("eglTerminate of a display that nobody uses failed: 0x%x", eglGetError());
  EGLint width = 0;
  if (!eglInitialize(b.display, NULL, NULL)) FAIL("eglInitialize again: 0x%x", eglGetError());
  if (eglQuerySurface(b.display, egl, EGL_WIDTH, &width)) r = "the window surface outlived the display";
  else if (eglMakeCurrent(b.display, EGL_NO_SURFACE, EGL_NO_SURFACE, b.context)) r = "the context outlived the display";
  Egl next[8];
  for (int i = 0; i < 8; i++) {
    next[i] = (Egl){EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT, 0};
    const EGLint size[] = {EGL_WIDTH, 4, EGL_HEIGHT, 4, EGL_NONE};
    const char *failed = egl_open(&next[i]);
    EGLSurface small = failed ? EGL_NO_SURFACE : eglCreatePbufferSurface(b.display, next[i].config, size);
    GLint bound = -1;
    if (small != EGL_NO_SURFACE && eglMakeCurrent(b.display, small, small, next[i].context)) glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &bound);
    if (!r && bound) r = failed ? failed : "a new context has an external texture bound";
    eglMakeCurrent(b.display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    if (small != EGL_NO_SURFACE) eglDestroySurface(b.display, small);
  }
  for (int i = 0; i < 8; i++) egl_close(&next[i], EGL_NO_SURFACE);
  eglTerminate(b.display);
  ANativeWindow_release(native);
  return r ? r : "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_users(JNIEnv *env, jobject self, jobject surface, jboolean last) {
  (void)self;
  return (*env)->NewStringUTF(env, users(env, surface, last));
}

// The WINDOW_FORMAT_* of the Surface itself, with no EGL surface on it: as it is, and once [change] (a Runnable, or NULL)
// has run; -1 when setBuffersGeometry does not set another, or format 0 does not take that back.
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_EglFixture_ownFormat(JNIEnv *env, jobject self, jobject surface, jobject change) {
  (void)self;
  ANativeWindow *native = ANativeWindow_fromSurface(env, surface);
  if (!native) return -1;
  int own = ANativeWindow_getFormat(native);
  ANativeWindow_setBuffersGeometry(native, 0, 0, WINDOW_FORMAT_RGBX_8888);
  if (ANativeWindow_getFormat(native) != WINDOW_FORMAT_RGBX_8888) own = -1;
  ANativeWindow_setBuffersGeometry(native, 0, 0, 0);
  if (ANativeWindow_getFormat(native) != own) own = -1;
  if (change && own != -1) {
    (*env)->CallVoidMethod(env, change, (*env)->GetMethodID(env, (*env)->GetObjectClass(env, change), "run", "()V"));
    own = ANativeWindow_getFormat(native);
  }
  ANativeWindow_release(native);
  return own;
}

// Tidies up with an exception of the app's pending, which the caller is to get: the size and the last release.
JNIEXPORT void JNICALL Java_dev_apksim_composeapp_EglFixture_throwAndRelease(JNIEnv *env, jobject self, jobject surface) {
  (void)self;
  ANativeWindow *native = ANativeWindow_fromSurface(env, surface);
  (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalStateException"), "the app's own");
  if (!native) return;
  int32_t width = ANativeWindow_getWidth(native);
  ANativeWindow_release(native);
  if (width <= 0) (*env)->ExceptionClear(env);  // the caller then hears of no exception, and fails
}

// A window surface on [surface], with buffers of [fixed_w] x [fixed_h] (0: the window's own size): two frames of
// draw_quarters, shown by the view once eglSwapBuffers returns, which leaves the context's state as it was. They have
// the times 1 s and 1.1 s, which only an encoder's surface makes anything of (both are long past for a view's).
static const char *window(JNIEnv *env, jobject surface, int fixed_w, int fixed_h, float alpha, int samples) {
  ANativeWindow *native = ANativeWindow_fromSurface(env, surface);
  if (!native) FAIL("ANativeWindow_fromSurface returned NULL");
  ANativeWindow_acquire(native);
  ANativeWindow_release(native);
  if (fixed_w && ANativeWindow_setBuffersGeometry(native, fixed_w, fixed_h, 0)) FAIL("ANativeWindow_setBuffersGeometry(%d, %d) failed", fixed_w, fixed_h);
  int width = ANativeWindow_getWidth(native), height = ANativeWindow_getHeight(native), format = ANativeWindow_getFormat(native);
  static char result[64];
  const char *r = NULL;
  Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT, 0};
  EGLSurface egl = EGL_NO_SURFACE;
  if (width <= 0 || height <= 0) {
    snprintf(err, sizeof err, "the window is %dx%d", width, height);
    r = err;
  } else if (format != WINDOW_FORMAT_RGBA_8888 && format != WINDOW_FORMAT_RGBX_8888 && format != WINDOW_FORMAT_RGB_565) {
    snprintf(err, sizeof err, "the window's format is %d", format);
    r = err;
  } else if ((r = egl_open_samples(&e, samples)) == NULL) {
    EGLint visual = 0, w = 0, h = 0;
    eglGetConfigAttrib(e.display, e.config, EGL_NATIVE_VISUAL_ID, &visual);
    if (ANativeWindow_setBuffersGeometry(native, fixed_w, fixed_h, visual)) {
      r = "ANativeWindow_setBuffersGeometry failed";
    } else if ((egl = eglCreateWindowSurface(e.display, e.config, native, NULL)) == EGL_NO_SURFACE) {
      snprintf(err, sizeof err, "eglCreateWindowSurface failed: 0x%x", eglGetError());
      r = err;
    } else if (!eglMakeCurrent(e.display, egl, egl, e.context)) {
      snprintf(err, sizeof err, "eglMakeCurrent failed: 0x%x", eglGetError());
      r = err;
    } else if (!eglQuerySurface(e.display, egl, EGL_WIDTH, &w) || !eglQuerySurface(e.display, egl, EGL_HEIGHT, &h) || w != width || h != height) {
      snprintf(err, sizeof err, "the surface is %dx%d, the window %dx%d", w, h, width, height);
      r = err;
    } else if (eglGetCurrentSurface(EGL_DRAW) != egl) {
      r = "eglGetCurrentSurface is not the window surface";
    } else {
      GLint alignment = 0;
      PFNEGLPRESENTATIONTIMEANDROIDPROC time = (PFNEGLPRESENTATIONTIMEANDROIDPROC)eglGetProcAddress("eglPresentationTimeANDROID");
      if (!time) r = "eglGetProcAddress(eglPresentationTimeANDROID) is NULL";
      glPixelStorei(GL_PACK_ALIGNMENT, 8);  // pads the rows of an odd width, for whoever reads them
      for (int frame = 0; frame < 2 && !r; frame++) {
        draw_quarters(width, height, alpha);
        const GLenum unused[] = {GL_DEPTH, GL_STENCIL};  // as engines do before a swap: a crash with Mesa's multisampled pbuffers
        glInvalidateFramebuffer(GL_FRAMEBUFFER, 2, unused);
        if (!time(e.display, egl, 1000000000LL + frame * 100000000LL)) {
          snprintf(err, sizeof err, "eglPresentationTimeANDROID failed: 0x%x", eglGetError());
          r = err;
        } else if (!eglSwapBuffers(e.display, egl)) {
          snprintf(err, sizeof err, "eglSwapBuffers failed: 0x%x", eglGetError());
          r = err;
        }
      }
      glGetIntegerv(GL_PACK_ALIGNMENT, &alignment);
      if (!r && alignment != 8) r = "eglSwapBuffers changed GL_PACK_ALIGNMENT";
      GLenum error = glGetError();
      if (!r && error) {
        snprintf(err, sizeof err, "a GL error was left: 0x%x", error);
        r = err;
      }
    }
  }
  egl_close(&e, egl);
  ANativeWindow_release(native);
  if (r) return r;
  snprintf(result, sizeof result, "ok %dx%d", width, height);
  return result;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_window(JNIEnv *env, jobject self, jobject surface, jint width, jint height, jfloat alpha, jint samples) {
  (void)self;
  return (*env)->NewStringUTF(env, window(env, surface, width, height, alpha, samples));
}

// The same picture drawn in software into 32x24 buffers the view scales: green, with the top left quarter red. With [rgbx]
// the buffers are RGBX_8888, whose fourth byte means nothing: it is left 0.
static const char *software(JNIEnv *env, jobject surface, int rgbx) {
  int format = rgbx ? WINDOW_FORMAT_RGBX_8888 : WINDOW_FORMAT_RGBA_8888;
  enum { W = 32, H = 24 };
  ANativeWindow *native = ANativeWindow_fromSurface(env, surface);
  if (!native) FAIL("ANativeWindow_fromSurface returned NULL");
  const char *r = "ok";
  ANativeWindow_Buffer buffer;
  memset(&buffer, 0, sizeof buffer);
  if (ANativeWindow_setBuffersGeometry(native, W, H, format)) {
    r = "ANativeWindow_setBuffersGeometry failed";
  } else if (ANativeWindow_getWidth(native) != W || ANativeWindow_getHeight(native) != H) {
    snprintf(err, sizeof err, "the window is %dx%d after setBuffersGeometry(%d, %d)", ANativeWindow_getWidth(native), ANativeWindow_getHeight(native), W, H);
    r = err;
  } else if (ANativeWindow_lock(native, &buffer, NULL)) {
    r = "ANativeWindow_lock failed";
  } else {
    if (buffer.width != W || buffer.height != H || buffer.stride < W || buffer.format != format || !buffer.bits) {
      snprintf(err, sizeof err, "the buffer is %dx%d, stride %d, format %d, bits %p", buffer.width, buffer.height, buffer.stride, buffer.format, buffer.bits);
      r = err;
    } else {
      for (int y = 0; y < H; y++) {
        uint8_t *row = (uint8_t *)buffer.bits + (size_t)y * buffer.stride * 4;
        for (int x = 0; x < W; x++) {
          int red = x < W / 2 && y < H / 2;
          row[x * 4] = red ? 255 : 0;
          row[x * 4 + 1] = red ? 0 : 255;
          row[x * 4 + 2] = 0;
          row[x * 4 + 3] = rgbx ? 0 : 255;
        }
      }
    }
    if (ANativeWindow_unlockAndPost(native) && !strcmp(r, "ok")) r = "ANativeWindow_unlockAndPost failed";
  }
  ANativeWindow_release(native);
  return r;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_software(JNIEnv *env, jobject self, jobject surface, jboolean rgbx) {
  (void)self;
  return (*env)->NewStringUTF(env, software(env, surface, rgbx));
}

// One Surface is one window however often it is asked for: the same pointer, and a size or format set through one
// reference is the other's. Destroying the EGL surface on it gives it its own back (AOSP's Surface::disconnect), but not
// the last use of a reference.
static const char *same_window(JNIEnv *env, jobject surface) {
  ANativeWindow *a = ANativeWindow_fromSurface(env, surface), *b = ANativeWindow_fromSurface(env, surface);
  if (!a || !b) FAIL("ANativeWindow_fromSurface returned NULL");
  if (a != b) FAIL("two ANativeWindow_fromSurface calls for one Surface gave two windows");
  int width = ANativeWindow_getWidth(a), height = ANativeWindow_getHeight(a), own = ANativeWindow_getFormat(a);
  if (ANativeWindow_setBuffersGeometry(a, 40, 30, WINDOW_FORMAT_RGB_565)) FAIL("ANativeWindow_setBuffersGeometry failed");
  ANativeWindow_release(a);
  if (ANativeWindow_getWidth(b) != 40 || ANativeWindow_getHeight(b) != 30) FAIL("the window is %dx%d, not 40x30, once one reference is released", ANativeWindow_getWidth(b), ANativeWindow_getHeight(b));
  if (ANativeWindow_getFormat(b) != WINDOW_FORMAT_RGB_565) FAIL("the window's format is %d, not 565, once one reference is released", ANativeWindow_getFormat(b));
  Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT};
  const char *bad = egl_open(&e);
  if (bad) return bad;
  EGLint w = 0, h = 0;
  EGLSurface egl = eglCreateWindowSurface(e.display, e.config, b, NULL);
  if (egl == EGL_NO_SURFACE || !eglQuerySurface(e.display, egl, EGL_WIDTH, &w) || !eglQuerySurface(e.display, egl, EGL_HEIGHT, &h)) FAIL("no window surface: 0x%x", eglGetError());
  if (w != 40 || h != 30) FAIL("the surface is %dx%d, not 40x30", w, h);
  egl_close(&e, egl);
  w = ANativeWindow_getWidth(b), h = ANativeWindow_getHeight(b);
  if (w != width || h != height) FAIL("the window is %dx%d after eglDestroySurface, its own size is %dx%d", w, h, width, height);
  if (ANativeWindow_getFormat(b) != own) FAIL("the window's format is %d after eglDestroySurface, its own is %d", ANativeWindow_getFormat(b), own);
  ANativeWindow_release(b);
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_sameWindow(JNIEnv *env, jobject self, jobject surface) {
  (void)self;
  return (*env)->NewStringUTF(env, same_window(env, surface));
}

// Two EGL surfaces on one window, as when the next one is made while the last one's frame is still being shown: the first
// one's end takes nothing from the second. A device refuses the second (EGL_BAD_ALLOC), which is as good.
static const char *two_surfaces(JNIEnv *env, jobject surface) {
  ANativeWindow *native = ANativeWindow_fromSurface(env, surface);
  if (!native) FAIL("ANativeWindow_fromSurface returned NULL");
  int own_width = ANativeWindow_getWidth(native), own_format = ANativeWindow_getFormat(native);
  Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT};
  const char *bad = egl_open(&e);
  if (bad) return bad;
  const char *r = "ok";
  EGLSurface first = eglCreateWindowSurface(e.display, e.config, native, NULL), second = eglCreateWindowSurface(e.display, e.config, native, NULL);
  EGLint error = eglGetError();
  if (first == EGL_NO_SURFACE || (second == EGL_NO_SURFACE && error != EGL_BAD_ALLOC)) {
    snprintf(err, sizeof err, "no window surface: 0x%x", error);
    r = err;
  }
  if (second != EGL_NO_SURFACE) {
    ANativeWindow_setBuffersGeometry(native, 40, 30, WINDOW_FORMAT_RGB_565);
    eglDestroySurface(e.display, first);
    int width = ANativeWindow_getWidth(native), format = ANativeWindow_getFormat(native);
    if (width != 40 || format != WINDOW_FORMAT_RGB_565) {
      snprintf(err, sizeof err, "the window is %d wide with format %d once the first surface is gone", width, format);
      r = err;
    }
  }
  egl_close(&e, second == EGL_NO_SURFACE ? first : second);
  int width = ANativeWindow_getWidth(native), format = ANativeWindow_getFormat(native);
  if (!strcmp(r, "ok") && (width != own_width || format != own_format)) {
    snprintf(err, sizeof err, "the window is %d wide with format %d once both are gone, not %d and %d", width, format, own_width, own_format);
    r = err;
  }
  ANativeWindow_release(native);
  return r;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_twoSurfaces(JNIEnv *env, jobject self, jobject surface) {
  (void)self;
  return (*env)->NewStringUTF(env, two_surfaces(env, surface));
}

// Threads that each ask for one Surface's window, draw into it and let it go. One of them has its buffer at a time (the
// others' ANativeWindow_lock fails, as on a device), and nobody's window or pictures go while another holds it.
typedef struct {
  JavaVM *vm;
  jobject surface;
  ANativeWindow *native;
  atomic_int inside, posted;
  _Atomic(const char *) bad;
} Shared;

static void *share(void *arg) {
  Shared *s = arg;
  JNIEnv *env;
  if ((*s->vm)->AttachCurrentThread(s->vm, &env, NULL)) return NULL;
  for (int i = 0; i < 400 && !atomic_load(&s->bad); i++) {
    ANativeWindow *native = ANativeWindow_fromSurface(env, s->surface);
    ANativeWindow_Buffer buffer;
    if (!native || (s->native && native != s->native)) {
      atomic_store(&s->bad, "ANativeWindow_fromSurface gave another window");
    } else if (!ANativeWindow_lock(native, &buffer, NULL)) {
      if (atomic_fetch_add(&s->inside, 1)) atomic_store(&s->bad, "two threads had the window's buffer");
      for (int y = 0; y < buffer.height; y++) memset((uint8_t *)buffer.bits + (size_t)y * buffer.stride * 4, 255, (size_t)buffer.width * 4);
      atomic_fetch_sub(&s->inside, 1);
      if (ANativeWindow_unlockAndPost(native)) atomic_store(&s->bad, "ANativeWindow_unlockAndPost failed");
      atomic_fetch_add(&s->posted, 1);
    }
    if (native) ANativeWindow_release(native);
  }
  (*s->vm)->DetachCurrentThread(s->vm);
  return NULL;
}

// Once with a reference held all the time, and once with none, when a thread's may be the last while another asks.
static const char *shared(JNIEnv *env, jobject surface) {
  Shared s = {.surface = (*env)->NewGlobalRef(env, surface)};
  (*env)->GetJavaVM(env, &s.vm);
  ANativeWindow *native = ANativeWindow_fromSurface(env, surface);
  if (!native || ANativeWindow_setBuffersGeometry(native, 32, 24, WINDOW_FORMAT_RGBA_8888)) FAIL("no window");
  for (int held = 1; held >= 0; held--) {
    s.native = held ? native : NULL;
    if (!held) ANativeWindow_release(native);
    pthread_t threads[4];
    for (int i = 0; i < 4; i++) if (pthread_create(&threads[i], NULL, share, &s)) FAIL("no thread");
    for (int i = 0; i < 4; i++) pthread_join(threads[i], NULL);
  }
  (*env)->DeleteGlobalRef(env, s.surface);
  if (atomic_load(&s.bad)) return atomic_load(&s.bad);
  if (atomic_load(&s.posted) < 10) FAIL("only %d of 3200 frames were posted", atomic_load(&s.posted));
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_shared(JNIEnv *env, jobject self, jobject surface) {
  (void)self;
  return (*env)->NewStringUTF(env, shared(env, surface));
}

// A surface that another thread destroys while its last frame is being shown, just after the window changed size: the
// swap that was under way succeeds and leaves no error behind. "ok N of M": N of M swaps were under way.
//
// A busy computer may run neither thread for longer than a swap takes, and few swaps are met then. So both tests go on
// after their [rounds] until [wanted] have been, for half a minute at most.
static double seconds(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}
static int more_swaps(int done, int rounds, int met, int wanted, double start) {
  return done < rounds || (met < wanted && seconds() - start < 30);
}

typedef struct {
  ANativeWindow *native;
  EGLDisplay display;
  _Atomic(EGLSurface) surface;
  atomic_int swapping, swapped, during;  // the last is the round whose surface was destroyed before its swap returned
  int rounds, wanted, done, met;
  char error[256];
} Destroyed;

static void *swap_destroyed(void *arg) {
  Destroyed *d = arg;
  Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT};
  const char *bad = egl_open(&e);
  d->display = e.display;
  double start = seconds();
  for (int i = 0; !bad && more_swaps(i, d->rounds, d->met, d->wanted, start); i++) {
    ANativeWindow_setBuffersGeometry(d->native, 1024, 1024, 0);
    EGLSurface egl = eglCreateWindowSurface(e.display, e.config, d->native, NULL);
    if (egl == EGL_NO_SURFACE || !eglMakeCurrent(e.display, egl, egl, e.context)) {
      bad = "no window surface";
      break;
    }
    draw_quarters(1024, 1024, 1);
    glFinish();
    ANativeWindow_setBuffersGeometry(d->native, 1100, 1100, 0);  // before the swap, which reads the size as it begins
    eglGetError();
    atomic_store(&d->surface, egl);
    atomic_store(&d->swapping, i + 1);
    EGLBoolean ok = eglSwapBuffers(e.display, egl);
    EGLint error = eglGetError();
    atomic_store(&d->swapped, i + 1);
    // One that began after eglDestroySurface has no surface to show, which is the caller's error.
    if (ok ? error != EGL_SUCCESS : error != EGL_BAD_SURFACE) {
      snprintf(d->error, sizeof d->error, "frame %d: eglSwapBuffers returned %d and left error 0x%x", i, ok, error);
      break;
    }
    draw_quarters(1024, 1024, 1);  // still current here: legal, and shown nowhere
    glFinish();
    while (atomic_load(&d->surface)) sched_yield();
    d->met += ok && atomic_load(&d->during) == i + 1;  // one that failed had not begun
    d->done = i + 1;
    eglMakeCurrent(e.display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  }
  if (bad) snprintf(d->error, sizeof d->error, "%s (error 0x%x)", bad, eglGetError());
  atomic_store(&d->swapping, -1);
  egl_close(&e, EGL_NO_SURFACE);
  return NULL;
}

static const char *destroyed_while_swapping(JNIEnv *env, jobject surface, int rounds, int wanted) {
  static char result[64];
  Destroyed d = {.rounds = rounds, .wanted = wanted};
  d.native = ANativeWindow_fromSurface(env, surface);
  if (!d.native) FAIL("ANativeWindow_fromSurface returned NULL");
  pthread_t thread;
  if (pthread_create(&thread, NULL, swap_destroyed, &d)) FAIL("no thread");
  for (int i = 1;; i++) {
    int at;
    while ((at = atomic_load(&d.swapping)) >= 0 && at < i) sched_yield();
    if (at < 0) break;
    nanosleep(&(struct timespec){0, (i % 8) * 100000}, NULL);  // somewhere in the swap
    eglDestroySurface(d.display, atomic_load(&d.surface));
    if (atomic_load(&d.swapped) < i) atomic_store(&d.during, i);
    atomic_store(&d.surface, EGL_NO_SURFACE);
  }
  pthread_join(thread, NULL);
  ANativeWindow_release(d.native);
  if (d.error[0]) FAIL("%s", d.error);
  snprintf(result, sizeof result, "ok %d of %d", d.met, d.done);
  return result;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_destroyedWhileSwapping(JNIEnv *env, jobject self, jobject surface, jint rounds, jint wanted) {
  (void)self;
  return (*env)->NewStringUTF(env, destroyed_while_swapping(env, surface, rounds, wanted));
}

// The display ended by another thread during an eglSwapBuffers, with the window's size changed: the surface goes then, and
// the swap may fail or not. The next round opens the display again. Where nobody else has it (apksim).
typedef struct {
  ANativeWindow *native;
  _Atomic(void *) display;
  atomic_int swapping, swapped;
  int rounds, wanted, done, met;
  char error[256];
} Ended;

static void *swap_ended(void *arg) {
  Ended *d = arg;
  double start = seconds();
  for (int i = 1; !d->error[0] && more_swaps(i - 1, d->rounds, d->met, d->wanted, start); i++) {
    Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT, 0};
    ANativeWindow_setBuffersGeometry(d->native, 512, 512, 0);
    const char *bad = egl_open(&e);
    EGLSurface egl = bad ? EGL_NO_SURFACE : eglCreateWindowSurface(e.display, e.config, d->native, NULL);
    if (egl == EGL_NO_SURFACE || !eglMakeCurrent(e.display, egl, egl, e.context)) {
      snprintf(d->error, sizeof d->error, "round %d: %s (error 0x%x)", i, bad ? bad : "no window surface", eglGetError());
      break;
    }
    draw_quarters(512, 512, 1);
    ANativeWindow_setBuffersGeometry(d->native, 600, 600, 0);
    atomic_store(&d->display, e.display);
    atomic_store(&d->swapping, i);
    eglSwapBuffers(e.display, egl);
    atomic_store(&d->swapped, i);
    while (atomic_load(&d->display)) sched_yield();
    d->done = i;
    eglReleaseThread();  // and the context with it
  }
  atomic_store(&d->swapping, -1);
  return NULL;
}

static const char *ended_while_swapping(JNIEnv *env, jobject surface, int rounds, int wanted) {
  static char result[64];
  Ended d = {.rounds = rounds, .wanted = wanted};
  d.native = ANativeWindow_fromSurface(env, surface);
  if (!d.native) FAIL("ANativeWindow_fromSurface returned NULL");
  pthread_t thread;
  if (pthread_create(&thread, NULL, swap_ended, &d)) FAIL("no thread");
  for (int i = 1;; i++) {
    int at;
    while ((at = atomic_load(&d.swapping)) >= 0 && at < i) sched_yield();
    if (at < 0) break;
    nanosleep(&(struct timespec){0, (i % 16) * 50000}, NULL);  // somewhere in the swap
    eglTerminate(atomic_load(&d.display));
    if (atomic_load(&d.swapped) < i) d.met++;  // the other thread reads it once the display is NULL
    atomic_store(&d.display, NULL);
  }
  pthread_join(thread, NULL);
  ANativeWindow_release(d.native);
  if (d.error[0]) FAIL("%s", d.error);
  snprintf(result, sizeof result, "ok %d of %d", d.met, d.done);
  return result;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_endedWhileSwapping(JNIEnv *env, jobject self, jobject surface, jint rounds, jint wanted) {
  (void)self;
  return (*env)->NewStringUTF(env, ended_while_swapping(env, surface, rounds, wanted));
}

// A render thread, as an engine's: frames of draw_quarters with a white bar that moves a pixel a frame, one
// eglSwapBuffers each (which waits for the display), until stop. frames() says how many were shown.
typedef struct {
  ANativeWindow *native;
  pthread_t thread;
  atomic_int stop, frames, failed;
  float alpha;
  char error[256];
} Renderer;

static void *render(void *arg) {
  Renderer *r = arg;
  Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT, 0};
  EGLSurface egl = EGL_NO_SURFACE;
  const char *bad = egl_open(&e);
  if (!bad && (egl = eglCreateWindowSurface(e.display, e.config, r->native, NULL)) == EGL_NO_SURFACE) bad = "eglCreateWindowSurface failed";
  if (!bad && !eglMakeCurrent(e.display, egl, egl, e.context)) bad = "eglMakeCurrent failed";
  while (!bad && !atomic_load(&r->stop)) {
    // The size is read each frame: the surface follows its window, as a device's does at the next buffer.
    EGLint width = 0, height = 0;
    eglQuerySurface(e.display, egl, EGL_WIDTH, &width);
    eglQuerySurface(e.display, egl, EGL_HEIGHT, &height);
    draw_quarters(width, height, r->alpha);
    glEnable(GL_SCISSOR_TEST);
    glScissor(atomic_load(&r->frames) % (width > 8 ? width - 8 : 1), 0, 8, height / 8);
    glClearColor(1, 1, 1, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glDisable(GL_SCISSOR_TEST);
    if (!eglSwapBuffers(e.display, egl)) bad = "eglSwapBuffers failed";
    else atomic_fetch_add(&r->frames, 1);
  }
  if (bad) {
    snprintf(r->error, sizeof r->error, "%s (error 0x%x)", bad, eglGetError());
    atomic_store(&r->failed, 1);
  }
  egl_close(&e, egl);
  return NULL;
}

JNIEXPORT jlong JNICALL Java_dev_apksim_composeapp_EglFixture_start(JNIEnv *env, jobject self, jobject surface, jfloat alpha) {
  (void)self;
  Renderer *r = calloc(1, sizeof *r);
  if (!r) return 0;
  r->alpha = alpha;
  r->native = ANativeWindow_fromSurface(env, surface);
  if (!r->native || pthread_create(&r->thread, NULL, render, r)) {
    if (r->native) ANativeWindow_release(r->native);
    free(r);
    return 0;
  }
  return (jlong)(intptr_t)r;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_EglFixture_frames(JNIEnv *env, jobject self, jlong handle) {
  (void)env;
  (void)self;
  Renderer *r = (Renderer *)(intptr_t)handle;
  return !r ? -1 : atomic_load(&r->failed) ? -1 : atomic_load(&r->frames);
}

// The WINDOW_FORMAT_* its window has now: the EGL config's, RGBA_8888.
JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_EglFixture_format(JNIEnv *env, jobject self, jlong handle) {
  (void)env;
  (void)self;
  Renderer *r = (Renderer *)(intptr_t)handle;
  return r ? ANativeWindow_getFormat(r->native) : -1;
}

// Stops the thread and frees the renderer: "ok", or what its thread failed with.
JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_stop(JNIEnv *env, jobject self, jlong handle) {
  (void)self;
  Renderer *r = (Renderer *)(intptr_t)handle;
  if (!r) return (*env)->NewStringUTF(env, "no renderer");
  atomic_store(&r->stop, 1);
  pthread_join(r->thread, NULL);
  ANativeWindow_release(r->native);
  jstring result = (*env)->NewStringUTF(env, atomic_load(&r->failed) ? r->error : "ok");
  free(r);
  return result;
}

// ---------------------------------------------------------------- GL_TEXTURE_EXTERNAL_OES
enum { E_N = 16 };  // the pbuffer's sides
static const char EXTERNAL_FRAGMENT[] =
    "#extension GL_OES_EGL_image_external : require\n"
    "#ifndef GL_OES_EGL_image_external\n#error no extension\n#endif\n"
    "precision mediump float; varying vec2 at; uniform samplerExternalOES image; uniform sampler2D plain;\n"
    "void main() { gl_FragColor = texture2D(image, at) + texture2D(plain, at) * 0.0; }";
static const char PLAIN_FRAGMENT[] =
    "precision mediump float; varying vec2 at; uniform sampler2D plain; void main() { gl_FragColor = texture2D(plain, at); }";
// A 2D sampler with the name EXTERNAL_FRAGMENT's external one has.
static const char NAMESAKE_FRAGMENT[] =
    "precision mediump float; varying vec2 at; uniform sampler2D image; void main() { gl_FragColor = texture2D(image, at); }";
static const char TEXTURE_VERTEX[] =
    "attribute vec2 position; varying vec2 at; uniform mat4 matrix;\n"
    "void main() { gl_Position = vec4(position, 0.0, 1.0); at = (matrix * vec4(position * 0.5 + 0.5, 0.0, 1.0)).xy; }";

// The target filled with a program's texture, turned by [matrix], and read back.
static void sample(GLuint p, const float *matrix, uint8_t px[E_N * E_N * 4]) {
  static const GLfloat corners[] = {-1, -1, 3, -1, -1, 3};
  glViewport(0, 0, E_N, E_N);
  glClearColor(0, 0, 0, 1);
  glClear(GL_COLOR_BUFFER_BIT);
  glUseProgram(p);
  glUniformMatrix4fv(glGetUniformLocation(p, "matrix"), 1, GL_FALSE, matrix);
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, corners);
  glEnableVertexAttribArray(0);
  glDrawArrays(GL_TRIANGLES, 0, 3);
  glReadPixels(0, 0, E_N, E_N, GL_RGBA, GL_UNSIGNED_BYTE, px);
}

#define PIXEL(px, x, y) ((px) + ((E_N - 1 - (y)) * E_N + (x)) * 4)
// Blue with the top left quarter red.
static const char *quarters(const uint8_t *px, const char *what) {
  const int at[4][2] = {{3, 3}, {12, 3}, {3, 12}, {12, 12}};
  for (int i = 0; i < 4; i++) {
    const uint8_t *p = PIXEL(px, at[i][0], at[i][1]);
    if (!is(p, i ? 0 : 255, 0, i ? 255 : 0)) FAIL("%s: %d %d %d at %d, %d", what, p[0], p[1], p[2], at[i][0], at[i][1]);
  }
  return NULL;
}

static int has(const char *list, const char *name) {
  size_t n = strlen(name);
  for (const char *p = list; p && (p = strstr(p, name)); p += n) {
    if (p[n] == ' ' || !p[n]) return 1;
  }
  return 0;
}

static const float UPRIGHT[16] = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
static const float TURNED[16] = {1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 0, 1, 0, 1};  // the first row at the top

// 2x2 pixels of green, bound to GL_TEXTURE_2D.
static void green_texture(GLuint texture) {
  static const uint8_t green[16] = {0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255};
  glBindTexture(GL_TEXTURE_2D, texture);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 2, 2, 0, GL_RGBA, GL_UNSIGNED_BYTE, green);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
}

static EGLContext another_context(Egl *e, EGLContext share) {
  const EGLint version[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
  EGLSurface surface = eglGetCurrentSurface(EGL_DRAW);
  EGLContext c = eglCreateContext(e->display, e->config, share, version);
  if (c != EGL_NO_CONTEXT) eglMakeCurrent(e->display, surface, surface, c);
  return c;
}

// In a context that shares nothing, whose first program is a 2D one: its names are numbers of the other context's external
// program and shaders. The unit has an external texture too.
static const char *namesake_drawn(void) {
  uint8_t px[E_N * E_N * 4];
  GLuint p = program(TEXTURE_VERTEX, NAMESAKE_FRAGMENT), textures[2];
  if (!p) FAIL("the other context's 2D program did not link");
  glGenTextures(2, textures);
  green_texture(textures[0]);
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[1]);
  sample(p, UPRIGHT, px);
  if (!is(PIXEL(px, 8, 8), 0, 255, 0)) FAIL("the 2D texture of another context's program: %d %d %d", PIXEL(px, 8, 8)[0], PIXEL(px, 8, 8)[1], PIXEL(px, 8, 8)[2]);
  GLint uniforms = 0;
  glGetProgramiv(p, GL_ACTIVE_UNIFORMS, &uniforms);
  for (GLint i = 0; i < uniforms; i++) {
    char name[32];
    GLint size;
    GLenum type;
    glGetActiveUniform(p, (GLuint)i, sizeof name, NULL, &size, &type, name);
    if (!strcmp(name, "image") && type != GL_SAMPLER_2D) FAIL("the type of another context's 2D sampler is 0x%x", type);
  }
  return NULL;
}

// A 5x3 buffer of native code's own, written by the CPU: one colour, its rows as long as the stride says. NULL: see err.
static AHardwareBuffer *cpu_buffer(const uint8_t rgba[4]) {
#define NONE(...) do { snprintf(err, sizeof err, __VA_ARGS__); return NULL; } while (0)
  AHardwareBuffer_Desc d = {.width = 5, .height = 3, .layers = 1, .format = AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM,
                            .usage = AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN | AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE};
  AHardwareBuffer *own = NULL;
  uint8_t *bits = NULL;
  if (AHardwareBuffer_allocate(&d, &own) || !own) NONE("AHardwareBuffer_allocate failed");
  AHardwareBuffer_describe(own, &d);
  if (AHardwareBuffer_lock(own, AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN, -1, NULL, (void **)&bits) || !bits) NONE("AHardwareBuffer_lock failed");
  for (uint32_t y = 0; y < d.height; y++) {
    for (uint32_t x = 0; x < d.width; x++) memcpy(bits + (y * d.stride + x) * 4, rgba, 4);
  }
  if (AHardwareBuffer_unlock(own, NULL)) NONE("AHardwareBuffer_unlock failed");
  return own;
}

static const char *external_drawn(JNIEnv *env, Egl *e, jobject java) {
  uint8_t px[E_N * E_N * 4];
  if (!has((const char *)glGetString(GL_EXTENSIONS), "GL_OES_EGL_image_external")) FAIL("no GL_OES_EGL_image_external");
  if (!has(eglQueryString(e->display, EGL_EXTENSIONS), "EGL_ANDROID_image_native_buffer")) FAIL("no EGL_ANDROID_image_native_buffer");
  PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client = (PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC)eglGetProcAddress("eglGetNativeClientBufferANDROID");
  PFNEGLCREATEIMAGEKHRPROC create = (PFNEGLCREATEIMAGEKHRPROC)eglGetProcAddress("eglCreateImageKHR");
  PFNEGLDESTROYIMAGEKHRPROC destroy = (PFNEGLDESTROYIMAGEKHRPROC)eglGetProcAddress("eglDestroyImageKHR");
  PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target = (PFNGLEGLIMAGETARGETTEXTURE2DOESPROC)eglGetProcAddress("glEGLImageTargetTexture2DOES");
  if (!client || !create || !destroy || !target) FAIL("eglGetProcAddress lacks an EGLImage function");

  AHardwareBuffer *buffer = AHardwareBuffer_fromHardwareBuffer(env, java);
  if (!buffer) FAIL("AHardwareBuffer_fromHardwareBuffer returned NULL");
  if (AHardwareBuffer_fromHardwareBuffer(env, java) != buffer) FAIL("two AHardwareBuffers of one HardwareBuffer");
  AHardwareBuffer_Desc d;
  AHardwareBuffer_describe(buffer, &d);
  if (d.layers != 1 || !(d.usage & AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE)) FAIL("the buffer has %u layers and usage 0x%llx", d.layers, (unsigned long long)d.usage);
  int (*get_id)(const AHardwareBuffer *, uint64_t *) = (int (*)(const AHardwareBuffer *, uint64_t *))dlsym(RTLD_DEFAULT, "AHardwareBuffer_getId");
  uint64_t id = 0;
  if (get_id && (get_id(buffer, &id) || !id)) FAIL("AHardwareBuffer_getId: %llu", (unsigned long long)id);

  GLuint external = program(TEXTURE_VERTEX, EXTERNAL_FRAGMENT), plain = program(TEXTURE_VERTEX, PLAIN_FRAGMENT);
  if (!external || !plain) FAIL("a program with a %s sampler did not link", external ? "2D" : "samplerExternalOES");
  GLint uniforms = 0;
  glGetProgramiv(external, GL_ACTIVE_UNIFORMS, &uniforms);
  for (GLint i = 0; i < uniforms; i++) {
    char name[32];
    GLint size;
    GLenum type;
    glGetActiveUniform(external, (GLuint)i, sizeof name, NULL, &size, &type, name);
    if (!strcmp(name, "image") && type != GL_SAMPLER_EXTERNAL_OES) FAIL("the external sampler's type is 0x%x", type);
  }

  // Unit 0 has a green 2D texture and the buffer's external one, bound once each.
  GLuint textures[2];
  glGenTextures(2, textures);
  green_texture(textures[0]);
  const EGLint preserved[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
  EGLImageKHR image = create(e->display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client(buffer), preserved);
  if (image == EGL_NO_IMAGE_KHR) FAIL("eglCreateImageKHR failed: 0x%x", eglGetError());
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[1]);
  target(GL_TEXTURE_EXTERNAL_OES, (GLeglImageOES)image);
  if (!destroy(e->display, image)) FAIL("eglDestroyImageKHR failed: 0x%x", eglGetError());
  GLint bound[2] = {0, 0};
  glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound[0]);
  glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &bound[1]);
  if (bound[0] != (GLint)textures[0] || bound[1] != (GLint)textures[1]) FAIL("unit 0 has textures %d and %d, not %u and %u", bound[0], bound[1], textures[0], textures[1]);
  glUseProgram(external);
  glUniform1i(glGetUniformLocation(external, "image"), 0);
  glUniform1i(glGetUniformLocation(external, "plain"), 1);
  for (int round = 0; round < 2; round++) {
    sample(external, TURNED, px);
    const char *bad = quarters(px, "the external texture");
    if (bad) return bad;
    sample(plain, UPRIGHT, px);
    if (!is(PIXEL(px, 8, 8), 0, 255, 0)) FAIL("the 2D texture of the same unit: %d %d %d", PIXEL(px, 8, 8)[0], PIXEL(px, 8, 8)[1], PIXEL(px, 8, 8)[2]);
  }
  // A call on the 2D texture with the external one bound last changes the 2D one.
  static const uint8_t white[4] = {255, 255, 255, 255};
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[1]);
  glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, white);
  sample(plain, UPRIGHT, px);
  if (!is(PIXEL(px, 3, 12), 255, 255, 255)) FAIL("glTexSubImage2D went into another texture");
  sample(external, TURNED, px);
  const char *bad = quarters(px, "the external texture after glTexSubImage2D");
  if (bad) return bad;

  // Another context's program of the same number is not this one's. One that shares this one's is, also once it is all
  // that is left: the rest runs there.
  EGLSurface surface = eglGetCurrentSurface(EGL_DRAW);
  EGLContext other = another_context(e, EGL_NO_CONTEXT);
  if (other == EGL_NO_CONTEXT) FAIL("no second context");
  bad = namesake_drawn();
  eglMakeCurrent(e->display, surface, surface, e->context);
  eglDestroyContext(e->display, other);
  if (bad) return bad;
  other = another_context(e, e->context);
  if (other == EGL_NO_CONTEXT) FAIL("no context that shares");
  eglDestroyContext(e->display, e->context);
  e->context = other;
  glBindTexture(GL_TEXTURE_2D, textures[0]);
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[1]);
  sample(plain, UPRIGHT, px);
  sample(external, TURNED, px);
  bad = quarters(px, "the external texture in a context that shares it");
  if (bad) return bad;

  // A buffer of native code's own: yellow.
  AHardwareBuffer *own = cpu_buffer((uint8_t[]){255, 255, 0, 255});
  if (!own) return err;
  jobject view = AHardwareBuffer_toHardwareBuffer(env, own);
  if (!view || AHardwareBuffer_fromHardwareBuffer(env, view) != own) FAIL("AHardwareBuffer_toHardwareBuffer is not the buffer");
  image = create(e->display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client(own), preserved);
  target(GL_TEXTURE_EXTERNAL_OES, (GLeglImageOES)image);
  destroy(e->display, image);
  AHardwareBuffer_release(own);
  sample(external, TURNED, px);
  if (!is(PIXEL(px, 8, 8), 255, 255, 0)) FAIL("the buffer written by the CPU: %d %d %d", PIXEL(px, 8, 8)[0], PIXEL(px, 8, 8)[1], PIXEL(px, 8, 8)[2]);

  // What cannot be done says so. A device has textures of YUV buffers; apksim, which has not, leaves the last contents.
  image = create(e->display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, NULL, preserved);
  EGLint egl_error = eglGetError();
  if (image != EGL_NO_IMAGE_KHR || egl_error != EGL_BAD_PARAMETER) FAIL("an EGLImage of no buffer: %p, error 0x%x", (void *)image, egl_error);
  AHardwareBuffer_Desc yuv = {.width = 4, .height = 4, .layers = 1, .format = AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420,
                              .usage = AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN | AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE};
  if (AHardwareBuffer_allocate(&yuv, &own) || !own) FAIL("AHardwareBuffer_allocate failed for YUV");
  image = create(e->display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client(own), preserved);
  if (image == EGL_NO_IMAGE_KHR) FAIL("eglCreateImageKHR of a YUV buffer failed: 0x%x", eglGetError());
  target(GL_TEXTURE_EXTERNAL_OES, (GLeglImageOES)image);
  destroy(e->display, image);
  AHardwareBuffer_release(own);
  GLenum refused = glGetError();
  sample(external, TURNED, px);
  if (refused ? refused != GL_INVALID_OPERATION : is(PIXEL(px, 8, 8), 255, 255, 0)) FAIL("a YUV buffer did not become the texture, error 0x%x", refused);

  glDeleteTextures(2, textures);
  glDeleteProgram(external);
  glDeleteProgram(plain);
  GLenum error = glGetError();
  if (error) FAIL("a GL error was left: 0x%x", error);
  return "ok";
}

// A program's sampler "tex" declared in the ways an app's shader has it: whether it is an external one is the compiler's
// say. Unit 0 has a red 2D texture and a green external one, and the one it does not sample was bound last.
#define ON "#extension GL_OES_EGL_image_external : enable\nprecision mediump float; varying vec2 at;\n"
#define DRAWN "void main() { gl_FragColor = texture2D(tex, at); }"
static const struct { const char *name, *fragment; int external; } declarations[] = {
    {"after #ifdef with the word extension in a comment",
     ON "#ifdef GL_OES_EGL_image_external // use the extension\nuniform samplerExternalOES tex;\n#endif\n" DRAWN, 1},
    {"with a comment between", ON "uniform samplerExternalOES /* video */ tex;\n" DRAWN, 1},
    {"of a macro", ON "#define SAMPLER samplerExternalOES\nuniform SAMPLER tex;\n" DRAWN, 1},
    {"of a macro of two", ON "#if 1\n#define SAMPLER samplerExternalOES\n#else\n#define SAMPLER sampler2D\n#endif\nuniform lowp SAMPLER tex;\n" DRAWN, 1},
    {"of the other macro of two", ON "#if 0\n#define SAMPLER samplerExternalOES\n#else\n#define SAMPLER sampler2D\n#endif\nuniform SAMPLER tex;\n" DRAWN, 0},
    {"in the branch that is compiled", ON "#ifndef USE_2D\nuniform samplerExternalOES tex;\n#else\nuniform sampler2D tex;\n#endif\n" DRAWN, 1},
    {"in the branch that is not", ON "#ifdef USE_OES\nuniform samplerExternalOES tex;\n#else\nuniform sampler2D tex;\n#endif\n" DRAWN, 0},
    {"in a comment", ON "// uniform samplerExternalOES tex;\nuniform sampler2D tex; /* was\nuniform samplerExternalOES tex; */\n" DRAWN, 0},
    {"in an array", ON "uniform samplerExternalOES tex[2];\nvoid main() { gl_FragColor = texture2D(tex[1], at) + texture2D(tex[0], at) * 0.0; }", 1},
};

static GLenum type_of(GLuint p, const char *want) {
  GLint uniforms = 0, size;
  GLenum type = 0;
  glGetProgramiv(p, GL_ACTIVE_UNIFORMS, &uniforms);
  for (GLint i = 0; i < uniforms; i++) {
    char name[32];
    glGetActiveUniform(p, (GLuint)i, sizeof name, NULL, &size, &type, name);
    if (!strncmp(name, want, strlen(want))) return type;
  }
  return 0;
}

typedef void (*DrawArraysMany)(GLenum, GLint, GLsizei, GLsizei);
typedef void (*DrawElementsMany)(GLenum, GLsizei, GLenum, const void *, GLsizei);
typedef void (*MultiArrays)(GLenum, const GLint *, const GLsizei *, GLsizei);
typedef void (*MultiArraysMany)(GLenum, const GLint *, const GLsizei *, const GLsizei *, GLsizei);
typedef void (*MultiElements)(GLenum, const GLsizei *, GLenum, const void *const *, GLsizei);
typedef void (*MultiElementsMany)(GLenum, const GLsizei *, GLenum, const void *const *, const GLsizei *, GLsizei);

// The draws of extensions, those the library says it has (ANGLE's, on a device whose driver is ANGLE).
static int draw_by(int way) {
  static const char *const names[][2] = {
      {"GL_ANGLE_instanced_arrays", "glDrawArraysInstancedANGLE"}, {"GL_ANGLE_instanced_arrays", "glDrawElementsInstancedANGLE"},
      {"GL_ANGLE_multi_draw", "glMultiDrawArraysANGLE"}, {"GL_ANGLE_multi_draw", "glMultiDrawArraysInstancedANGLE"},
      {"GL_ANGLE_multi_draw", "glMultiDrawElementsANGLE"}, {"GL_ANGLE_multi_draw", "glMultiDrawElementsInstancedANGLE"},
  };
  static const GLushort order[] = {0, 1, 2};
  static const void *const orders[] = {order};
  static const GLint first = 0;
  static const GLsizei three = 3, one = 1;
  void *fn = has((const char *)glGetString(GL_EXTENSIONS), names[way][0]) ? (void *)eglGetProcAddress(names[way][1]) : NULL;
  if (!fn) return 0;
  switch (way) {
    case 0: ((DrawArraysMany)fn)(GL_TRIANGLES, 0, 3, 1); break;
    case 1: ((DrawElementsMany)fn)(GL_TRIANGLES, 3, GL_UNSIGNED_SHORT, order, 1); break;
    case 2: ((MultiArrays)fn)(GL_TRIANGLES, &first, &three, 1); break;
    case 3: ((MultiArraysMany)fn)(GL_TRIANGLES, &first, &three, &one, 1); break;
    case 4: ((MultiElements)fn)(GL_TRIANGLES, &three, GL_UNSIGNED_SHORT, orders, 1); break;
    default: ((MultiElementsMany)fn)(GL_TRIANGLES, &three, GL_UNSIGNED_SHORT, orders, &one, 1);
  }
  return 1;
}

static const char *programs_drawn(JNIEnv *env, Egl *e, jobject java) {
  (void)env;
  (void)java;
  static char all[1024];  // every one that is wrong
  size_t at = 0;
  all[0] = 0;
#define WRONG(...) do { if (at < sizeof all) at += (size_t)snprintf(all + at, sizeof all - at, __VA_ARGS__); } while (0)
  uint8_t px[E_N * E_N * 4];
  const uint8_t *p = PIXEL(px, 8, 8);
  static const uint8_t red[4] = {255, 0, 0, 255};
  PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client = (PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC)eglGetProcAddress("eglGetNativeClientBufferANDROID");
  PFNEGLCREATEIMAGEKHRPROC create = (PFNEGLCREATEIMAGEKHRPROC)eglGetProcAddress("eglCreateImageKHR");
  PFNEGLDESTROYIMAGEKHRPROC destroy = (PFNEGLDESTROYIMAGEKHRPROC)eglGetProcAddress("eglDestroyImageKHR");
  PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target = (PFNGLEGLIMAGETARGETTEXTURE2DOESPROC)eglGetProcAddress("glEGLImageTargetTexture2DOES");
  AHardwareBuffer *green = cpu_buffer((uint8_t[]){0, 255, 0, 255});
  if (!green) return err;
  GLuint textures[2];
  glGenTextures(2, textures);
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[1]);
  EGLImageKHR image = create(e->display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client(green), NULL);
  target(GL_TEXTURE_EXTERNAL_OES, (GLeglImageOES)image);
  destroy(e->display, image);
  AHardwareBuffer_release(green);
  glBindTexture(GL_TEXTURE_2D, textures[0]);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, red);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);

  for (size_t i = 0; i < sizeof declarations / sizeof declarations[0]; i++) {
    const char *name = declarations[i].name;
    int external = declarations[i].external;
    GLuint drawn = program(TEXTURE_VERTEX, declarations[i].fragment);
    if (!drawn) {
      WRONG("a sampler %s: no program; ", name);
      continue;
    }
    GLenum type = type_of(drawn, "tex");
    if (type != (external ? GL_SAMPLER_EXTERNAL_OES : GL_SAMPLER_2D)) WRONG("a sampler %s: type 0x%x; ", name, type);
    glUseProgram(drawn);
    if (strstr(name, "array")) glUniform1i(glGetUniformLocation(drawn, "tex[0]"), 1);  // and [1] stays at unit 0
    glBindTexture(external ? GL_TEXTURE_2D : GL_TEXTURE_EXTERNAL_OES, textures[!external]);
    sample(drawn, UPRIGHT, px);
    if (!is(p, external ? 0 : 255, external ? 255 : 0, 0)) WRONG("a sampler %s: %d %d %d; ", name, p[0], p[1], p[2]);
    glDeleteProgram(drawn);
  }

  GLuint external = program(TEXTURE_VERTEX, declarations[1].fragment), plain = program(TEXTURE_VERTEX, declarations[7].fragment);
  if (!external || !plain) FAIL("%sno program", all);
  sample(external, UPRIGHT, px);  // for its matrix and corners
  for (int way = 0; way < 6; way++) {
    glClear(GL_COLOR_BUFFER_BIT);
    glBindTexture(GL_TEXTURE_2D, textures[0]);
    if (!draw_by(way)) continue;
    glReadPixels(0, 0, E_N, E_N, GL_RGBA, GL_UNSIGNED_BYTE, px);
    if (!is(p, 0, 255, 0)) WRONG("draw %d: %d %d %d; ", way, p[0], p[1], p[2]);
  }
  void (*level)(GLenum, GLint, GLenum, GLfloat *) = has((const char *)glGetString(GL_EXTENSIONS), "GL_ANGLE_get_tex_level_parameter")
      ? (void (*)(GLenum, GLint, GLenum, GLfloat *))eglGetProcAddress("glGetTexLevelParameterfvANGLE") : NULL;
  if (level) {
    GLfloat width = 0;
    glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[1]);
    level(GL_TEXTURE_2D, 0, 0x1000 /* GL_TEXTURE_WIDTH */, &width);
    if (width != 1) WRONG("the 2D texture's width is %g; ", width);
  }

  // The number of an external program with a 2D one's binary in it.
  GLint formats = 0, size = 0;
  GLenum format = 0;
  glGetIntegerv(GL_NUM_PROGRAM_BINARY_FORMATS, &formats);
  glGetProgramiv(plain, GL_PROGRAM_BINARY_LENGTH, &size);
  void *binary = formats > 0 && size > 0 ? malloc((size_t)size) : NULL;
  if (binary) {
    glGetProgramBinary(plain, size, NULL, &format, binary);
    glProgramBinary(external, format, binary, size);
    free(binary);
    glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[1]);
    sample(external, UPRIGHT, px);
    if (!is(p, 255, 0, 0)) WRONG("a 2D program from its binary: %d %d %d; ", p[0], p[1], p[2]);
  }
  glDeleteProgram(external);
  glDeleteProgram(plain);
  glDeleteTextures(2, textures);
  GLenum error = glGetError();
  if (error) WRONG("a GL error was left: 0x%x", error);
  return at ? all : "ok";
}

// A SurfaceTexture with a frame in its queue, attached to a texture of this context, as an engine's raster thread does.
static const char *surface_texture_drawn(JNIEnv *env, Egl *e, jobject java) {
  (void)e;
  uint8_t px[E_N * E_N * 4];
  jclass c = (*env)->GetObjectClass(env, java);
  jmethodID attach = (*env)->GetMethodID(env, c, "attachToGLContext", "(I)V"), update = (*env)->GetMethodID(env, c, "updateTexImage", "()V");
  jmethodID matrix = (*env)->GetMethodID(env, c, "getTransformMatrix", "([F)V"), detach = (*env)->GetMethodID(env, c, "detachFromGLContext", "()V");
  GLuint external = program(TEXTURE_VERTEX, EXTERNAL_FRAGMENT), texture = 0;
  if (!external) FAIL("a program with a samplerExternalOES did not link");
  glGenTextures(1, &texture);
  (*env)->CallVoidMethod(env, java, attach, (jint)texture);
  if (!(*env)->ExceptionCheck(env)) (*env)->CallVoidMethod(env, java, update);
  if ((*env)->ExceptionCheck(env)) return "attachToGLContext or updateTexImage threw";
  GLint bound = 0;
  glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &bound);
  if (bound != (GLint)texture) FAIL("updateTexImage left texture %d bound, not %u", bound, texture);
  jfloatArray array = (*env)->NewFloatArray(env, 16);
  float m[16];
  (*env)->CallVoidMethod(env, java, matrix, array);
  if ((*env)->ExceptionCheck(env)) return "getTransformMatrix threw";
  (*env)->GetFloatArrayRegion(env, array, 0, 16, m);
  glUseProgram(external);
  glUniform1i(glGetUniformLocation(external, "image"), 0);
  glUniform1i(glGetUniformLocation(external, "plain"), 1);
  sample(external, m, px);
  const char *bad = quarters(px, "the SurfaceTexture's frame");
  if (bad) return bad;
  (*env)->CallVoidMethod(env, java, detach);
  if ((*env)->ExceptionCheck(env)) return "detachFromGLContext threw";
  if (glIsTexture(texture)) FAIL("detachFromGLContext left the texture");
  glDeleteProgram(external);
  GLenum error = glGetError();
  if (error) FAIL("a GL error was left: 0x%x", error);
  return "ok";
}

static const char *with_context(JNIEnv *env, jobject java, const char *(*body)(JNIEnv *, Egl *, jobject)) {
  Egl e = {EGL_NO_DISPLAY, NULL, EGL_NO_CONTEXT};
  const char *r = egl_open(&e);
  if (r) return r;
  const EGLint size[] = {EGL_WIDTH, E_N, EGL_HEIGHT, E_N, EGL_NONE};
  EGLSurface surface = eglCreatePbufferSurface(e.display, e.config, size);
  if (surface == EGL_NO_SURFACE || !eglMakeCurrent(e.display, surface, surface, e.context)) r = "no pbuffer";
  else r = body(env, &e, java);
  egl_close(&e, surface);
  return r;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_external(JNIEnv *env, jobject self, jobject buffer) {
  (void)self;
  const char *r = with_context(env, buffer, external_drawn);
  return (*env)->ExceptionCheck(env) ? NULL : (*env)->NewStringUTF(env, r);
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_externalPrograms(JNIEnv *env, jobject self) {
  (void)self;
  return (*env)->NewStringUTF(env, with_context(env, NULL, programs_drawn));
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EglFixture_surfaceTexture(JNIEnv *env, jobject self, jobject texture) {
  (void)self;
  const char *r = with_context(env, texture, surface_texture_drawn);
  return (*env)->ExceptionCheck(env) ? NULL : (*env)->NewStringUTF(env, r);
}
