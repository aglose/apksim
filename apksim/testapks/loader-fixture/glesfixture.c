// libmissingfixture.so's GL: native code in an OpenGL ES 3 context that Java made current (EGL14), as a graphics library
// loaded by an app that has a GLSurfaceView uses it. The context is the thread's, so what it says and draws is one with
// what Java sees (issue 897: glGetStringi crashed, and then knew no extension). GlesTest compares the two.
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <dlfcn.h>
#include <jni.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static __thread char err[1500];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define NO_ERROR(what) do { GLenum e = glGetError(); if (e) FAIL("%s: GL error 0x%x", what, e); } while (0)

// What the context says of itself: its version numbers, then every extension. {"0.0"} with no context.
JNIEXPORT jobjectArray JNICALL Java_dev_apksim_composeapp_MissingFixture_glQueries(JNIEnv *env, jobject self) {
  (void)self;
  GLint major = 0, minor = 0, count = 0;
  glGetIntegerv(GL_MAJOR_VERSION, &major);
  glGetIntegerv(GL_MINOR_VERSION, &minor);
  glGetIntegerv(GL_NUM_EXTENSIONS, &count);
  jobjectArray out = (*env)->NewObjectArray(env, count + 1, (*env)->FindClass(env, "java/lang/String"), NULL);
  char version[32];
  snprintf(version, sizeof version, "%d.%d", major, minor);
  (*env)->SetObjectArrayElement(env, out, 0, (*env)->NewStringUTF(env, version));
  for (GLint i = 0; i < count; i++) {
    const char *name = (const char *)glGetStringi(GL_EXTENSIONS, (GLuint)i);
    (*env)->SetObjectArrayElement(env, out, i + 1, name ? (*env)->NewStringUTF(env, name) : NULL);
  }
  return out;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_MissingFixture_glError(JNIEnv *env, jobject self) {
  (void)env, (void)self;
  return (jint)glGetError();
}

static GLuint shader(GLenum type, const char *source) {
  GLuint s = glCreateShader(type);
  glShaderSource(s, 1, &source, NULL);
  glCompileShader(s);
  return s;
}

static uint32_t pixel(int x, int y) {
  uint8_t p[4] = {7, 7, 7, 7};
  glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, p);
  return (uint32_t)p[3] << 24 | (uint32_t)p[0] << 16 | (uint32_t)p[1] << 8 | p[2];
}

// Renders into the current 64x64 surface with calls of every shape: floats, bytes, 64-bit sizes, pointers back, and more
// arguments than there are registers for.
static const char *draw(void) {
  while (glGetError()) {}
  GLint linked = 0, viewport[4] = {0};
  glViewport(0, 0, 64, 64);
  glGetIntegerv(GL_VIEWPORT, viewport);
  if (viewport[2] != 64) FAIL("GL_VIEWPORT is %d wide", viewport[2]);
  GLfloat colour[4] = {9, 9, 9, 9};
  glClearColor(0.25f, 0.5f, 1.0f, 0.75f);
  glGetFloatv(GL_COLOR_CLEAR_VALUE, colour);
  if (colour[0] != 0.25f || colour[1] != 0.5f || colour[2] != 1.0f || colour[3] != 0.75f) FAIL("glClearColor set %f %f %f %f", colour[0], colour[1], colour[2], colour[3]);
  glClearColor(0, 0, 1, 1);
  glClear(GL_COLOR_BUFFER_BIT);
#ifdef __aarch64__
  // A byte's register holds anything above it: only the byte counts.
  GLboolean mask = GL_TRUE;
  ((void (*)(uint64_t))glDepthMask)(0xABCD00);
  glGetBooleanv(GL_DEPTH_WRITEMASK, &mask);
  if (mask) FAIL("glDepthMask(GL_FALSE) set %d", mask);
  glDepthMask(GL_TRUE);
#endif
  NO_ERROR("state");

  // A red triangle over the lower left half, from a client array, turned into place by a matrix.
  GLuint program = glCreateProgram();
  glAttachShader(program, shader(GL_VERTEX_SHADER, "#version 300 es\nin vec2 pos; uniform mat4 turn; void main() { gl_Position = turn * vec4(pos, 0.0, 1.0); }"));
  glAttachShader(program, shader(GL_FRAGMENT_SHADER, "#version 300 es\nprecision mediump float; uniform vec4 color; out vec4 c; void main() { c = color; }"));
  glBindAttribLocation(program, 0, "pos");
  glLinkProgram(program);
  glGetProgramiv(program, GL_LINK_STATUS, &linked);
  if (!linked) {
    char log[1000] = "";
    glGetProgramInfoLog(program, sizeof log, NULL, log);
    FAIL("program: %s", log);
  }
  glUseProgram(program);
  static const GLfloat halfTurn[16] = {-1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
  static const GLfloat corners[] = {1, 1, -1, 1, 1, -1};
  glUniform4f(glGetUniformLocation(program, "color"), 1, 0, 0, 1);
  glUniformMatrix4fv(glGetUniformLocation(program, "turn"), 1, GL_FALSE, halfTurn);
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, corners);
  glEnableVertexAttribArray(0);
  glDrawArrays(GL_TRIANGLES, 0, 3);
  glDisableVertexAttribArray(0);
  if (pixel(8, 8) != 0xffff0000 || pixel(56, 56) != 0xff0000ff) FAIL("triangle: %08x in it, %08x beside it", pixel(8, 8), pixel(56, 56));
  NO_ERROR("triangle");

  // The second layer of a texture (eleven arguments), copied out over the whole surface (ten).
  GLuint texture = 0, framebuffer = 0;
  uint8_t green[2 * 2 * 4];
  for (int i = 0; i < 4; i++) memcpy(green + 4 * i, "\0\xff\0\xff", 4);
  glGenTextures(1, &texture);
  glBindTexture(GL_TEXTURE_2D_ARRAY, texture);
  glTexParameteri(GL_TEXTURE_2D_ARRAY, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  glTexImage3D(GL_TEXTURE_2D_ARRAY, 0, GL_RGBA8, 2, 2, 3, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
  glTexSubImage3D(GL_TEXTURE_2D_ARRAY, 0, 0, 0, 1, 2, 2, 1, GL_RGBA, GL_UNSIGNED_BYTE, green);
  NO_ERROR("glTexSubImage3D");
  glGenFramebuffers(1, &framebuffer);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, framebuffer);
  glFramebufferTextureLayer(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, texture, 0, 1);
  if (glCheckFramebufferStatus(GL_READ_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) FAIL("framebuffer 0x%x", glCheckFramebufferStatus(GL_READ_FRAMEBUFFER));
  glBlitFramebuffer(0, 0, 2, 2, 0, 0, 64, 64, GL_COLOR_BUFFER_BIT, GL_NEAREST);
  NO_ERROR("glBlitFramebuffer");
  glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
  if (pixel(8, 8) != 0xff00ff00 || pixel(56, 56) != 0xff00ff00) FAIL("blit: %08x, %08x", pixel(8, 8), pixel(56, 56));

  // A buffer the library maps, and a wait for the GPU.
  GLuint buffer = 0;
  glGenBuffers(1, &buffer);
  glBindBuffer(GL_ARRAY_BUFFER, buffer);
  glBufferData(GL_ARRAY_BUFFER, 16, NULL, GL_DYNAMIC_DRAW);
  char *map = glMapBufferRange(GL_ARRAY_BUFFER, 4, 8, GL_MAP_WRITE_BIT);
  if (!map) FAIL("glMapBufferRange: 0x%x", glGetError());
  memcpy(map, "mapped!", 8);
  if (!glUnmapBuffer(GL_ARRAY_BUFFER)) FAIL("glUnmapBuffer");
  map = glMapBufferRange(GL_ARRAY_BUFFER, 4, 8, GL_MAP_READ_BIT);
  if (!map || strcmp(map, "mapped!")) FAIL("mapped again: %.8s", map ? map : "NULL");
  glUnmapBuffer(GL_ARRAY_BUFFER);
  GLsync fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
  GLenum waited = glClientWaitSync(fence, GL_SYNC_FLUSH_COMMANDS_BIT, 5000000000ull);
  if (waited != GL_CONDITION_SATISFIED && waited != GL_ALREADY_SIGNALED) FAIL("glClientWaitSync: 0x%x", waited);
  glDeleteSync(fence);
  glFinish();
  NO_ERROR("buffer and fence");

  // As a library that finds its functions at run time does it.
  void *gles = dlopen("libGLESv3.so", RTLD_NOW), *egl = dlopen("libEGL.so", RTLD_NOW);
  if (!gles || !egl) FAIL("dlopen: %s", dlerror());
  void *(*lookup)(const char *) = (void *(*)(const char *))dlsym(egl, "eglGetProcAddress");
  if (!lookup) FAIL("dlsym finds no eglGetProcAddress");
  void *(*volatile direct)(const char *) = (void *(*)(const char *))eglGetProcAddress;
  if (direct("glNoSuchThing") || lookup("glNoSuchThing") || dlsym(gles, "glNoSuchThing")) FAIL("glNoSuchThing is found");
  void *found[3] = {direct("glGetStringi"), dlsym(gles, "glGetStringi"), lookup("glGetStringi")};
  for (int i = 0; i < 3; i++) {
    const char *how = i == 1 ? "dlsym" : i ? "dlsym's eglGetProcAddress" : "eglGetProcAddress";
    if (!found[i]) FAIL("%s finds no glGetStringi", how);
    const GLubyte *name = ((const GLubyte *(*)(GLenum, GLuint))found[i])(GL_EXTENSIONS, 0);
    if (!name || strncmp((const char *)name, "GL_", 3)) FAIL("%s's glGetStringi: %s", how, name ? (const char *)name : "NULL");
  }
  glDeleteBuffers(1, &buffer);
  glDeleteFramebuffers(1, &framebuffer);
  glDeleteTextures(1, &texture);
  glDeleteProgram(program);
  NO_ERROR("clean-up");
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_MissingFixture_glDraw(JNIEnv *env, jobject self) {
  (void)self;
  return (*env)->NewStringUTF(env, draw());
}
