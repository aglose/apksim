// OpenGL ES over Mesa's software renderer, the library libOSMesa. It is not in the base image but in the plugin `opengl` (PLUGINS.md,
// frameworks/OpenGLES/README.md), and it is opened by the first EAGLContext, never by linking the framework.
//
// OSMesa gives contexts of desktop OpenGL only. Those take shaders of OpenGL ES (GL_ARB_ES2_compatibility, GL_ARB_ES3_compatibility) and
// have nearly all of its calls under the same names. What differs is below: the handful of functions named sh_.
#include "host.h"
#include "plugin.h"

#include <dlfcn.h>
#undef X
#include "../sdk/include/OpenGLES/ES3/gl.h"
#include "../sdk/include/OpenGLES/ES2/glext.h"

// Every function goes through a slot of its own. Without a context a call does nothing and answers 0, as on a device.
// SYMBOLS-BEGIN
#define GL_NAMES(X) \
  X(glActiveShaderProgramEXT) X(glActiveTexture) X(glAttachShader) X(glBeginQuery) X(glBeginQueryEXT) X(glBeginTransformFeedback) \
  X(glBindAttribLocation) X(glBindBuffer) X(glBindBufferBase) X(glBindBufferRange) X(glBindFramebuffer) X(glBindProgramPipelineEXT) \
  X(glBindRenderbuffer) X(glBindSampler) X(glBindTexture) X(glBindTransformFeedback) X(glBindVertexArray) X(glBindVertexArrayOES) \
  X(glBlendColor) X(glBlendEquation) X(glBlendEquationSeparate) X(glBlendFunc) X(glBlendFuncSeparate) X(glBlitFramebuffer) \
  X(glBufferData) X(glBufferSubData) X(glCheckFramebufferStatus) X(glClear) X(glClearBufferfi) X(glClearBufferfv) X(glClearBufferiv) \
  X(glClearBufferuiv) X(glClearColor) X(glClearDepthf) X(glClearStencil) X(glClientWaitSync) X(glClientWaitSyncAPPLE) X(glColorMask) \
  X(glCompileShader) X(glCompressedTexImage2D) X(glCompressedTexImage3D) X(glCompressedTexSubImage2D) X(glCompressedTexSubImage3D) \
  X(glCopyBufferSubData) X(glCopyTexImage2D) X(glCopyTexSubImage2D) X(glCopyTexSubImage3D) X(glCreateProgram) X(glCreateShader) \
  X(glCreateShaderProgramvEXT) X(glCullFace) X(glDeleteBuffers) X(glDeleteFramebuffers) X(glDeleteProgram) \
  X(glDeleteProgramPipelinesEXT) X(glDeleteQueries) X(glDeleteQueriesEXT) X(glDeleteRenderbuffers) X(glDeleteSamplers) \
  X(glDeleteShader) X(glDeleteSync) X(glDeleteSyncAPPLE) X(glDeleteTextures) X(glDeleteTransformFeedbacks) X(glDeleteVertexArrays) \
  X(glDeleteVertexArraysOES) X(glDepthFunc) X(glDepthMask) X(glDepthRangef) X(glDetachShader) X(glDisable) \
  X(glDisableVertexAttribArray) X(glDiscardFramebufferEXT) X(glDrawArrays) X(glDrawArraysInstanced) X(glDrawArraysInstancedEXT) \
  X(glDrawBuffers) X(glDrawElements) X(glDrawElementsInstanced) X(glDrawElementsInstancedEXT) X(glDrawRangeElements) X(glEnable) \
  X(glEnableVertexAttribArray) X(glEndQuery) X(glEndQueryEXT) X(glEndTransformFeedback) X(glFenceSync) X(glFenceSyncAPPLE) X(glFinish) \
  X(glFlush) X(glFlushMappedBufferRange) X(glFlushMappedBufferRangeEXT) X(glFramebufferRenderbuffer) X(glFramebufferTexture2D) \
  X(glFramebufferTextureLayer) X(glFrontFace) X(glGenBuffers) X(glGenFramebuffers) X(glGenProgramPipelinesEXT) X(glGenQueries) \
  X(glGenQueriesEXT) X(glGenRenderbuffers) X(glGenSamplers) X(glGenTextures) X(glGenTransformFeedbacks) X(glGenVertexArrays) \
  X(glGenVertexArraysOES) X(glGenerateMipmap) X(glGetActiveAttrib) X(glGetActiveUniform) X(glGetActiveUniformBlockName) \
  X(glGetActiveUniformBlockiv) X(glGetActiveUniformsiv) X(glGetAttachedShaders) X(glGetAttribLocation) X(glGetBooleanv) \
  X(glGetBufferParameteri64v) X(glGetBufferParameteriv) X(glGetBufferPointerv) X(glGetBufferPointervOES) X(glGetError) X(glGetFloatv) \
  X(glGetFragDataLocation) X(glGetFramebufferAttachmentParameteriv) X(glGetInteger64i_v) X(glGetInteger64v) X(glGetInteger64vAPPLE) \
  X(glGetIntegeri_v) X(glGetIntegerv) X(glGetInternalformativ) X(glGetObjectLabelEXT) X(glGetProgramBinary) X(glGetProgramInfoLog) \
  X(glGetProgramPipelineInfoLogEXT) X(glGetProgramPipelineivEXT) X(glGetProgramiv) X(glGetQueryObjectuiv) X(glGetQueryObjectuivEXT) \
  X(glGetQueryiv) X(glGetQueryivEXT) X(glGetRenderbufferParameteriv) X(glGetSamplerParameterfv) X(glGetSamplerParameteriv) \
  X(glGetShaderInfoLog) X(glGetShaderPrecisionFormat) X(glGetShaderSource) X(glGetShaderiv) X(glGetString) X(glGetStringi) \
  X(glGetSynciv) X(glGetSyncivAPPLE) X(glGetTexParameterfv) X(glGetTexParameteriv) X(glGetTransformFeedbackVarying) \
  X(glGetUniformBlockIndex) X(glGetUniformIndices) X(glGetUniformLocation) X(glGetUniformfv) X(glGetUniformiv) X(glGetUniformuiv) \
  X(glGetVertexAttribIiv) X(glGetVertexAttribIuiv) X(glGetVertexAttribPointerv) X(glGetVertexAttribfv) X(glGetVertexAttribiv) \
  X(glHint) X(glInsertEventMarkerEXT) X(glInvalidateFramebuffer) X(glInvalidateSubFramebuffer) X(glIsBuffer) X(glIsEnabled) \
  X(glIsFramebuffer) X(glIsProgram) X(glIsProgramPipelineEXT) X(glIsQuery) X(glIsQueryEXT) X(glIsRenderbuffer) X(glIsSampler) \
  X(glIsShader) X(glIsSync) X(glIsSyncAPPLE) X(glIsTexture) X(glIsTransformFeedback) X(glIsVertexArray) X(glIsVertexArrayOES) \
  X(glLabelObjectEXT) X(glLineWidth) X(glLinkProgram) X(glMapBufferOES) X(glMapBufferRange) X(glMapBufferRangeEXT) \
  X(glPauseTransformFeedback) X(glPixelStorei) X(glPolygonOffset) X(glPopGroupMarkerEXT) X(glProgramBinary) X(glProgramParameteri) \
  X(glProgramParameteriEXT) X(glProgramUniform1fEXT) X(glProgramUniform1fvEXT) X(glProgramUniform1iEXT) X(glProgramUniform1ivEXT) \
  X(glProgramUniform1uiEXT) X(glProgramUniform1uivEXT) X(glProgramUniform2fEXT) X(glProgramUniform2fvEXT) X(glProgramUniform2iEXT) \
  X(glProgramUniform2ivEXT) X(glProgramUniform2uiEXT) X(glProgramUniform2uivEXT) X(glProgramUniform3fEXT) X(glProgramUniform3fvEXT) \
  X(glProgramUniform3iEXT) X(glProgramUniform3ivEXT) X(glProgramUniform3uiEXT) X(glProgramUniform3uivEXT) X(glProgramUniform4fEXT) \
  X(glProgramUniform4fvEXT) X(glProgramUniform4iEXT) X(glProgramUniform4ivEXT) X(glProgramUniform4uiEXT) X(glProgramUniform4uivEXT) \
  X(glProgramUniformMatrix2fvEXT) X(glProgramUniformMatrix2x3fvEXT) X(glProgramUniformMatrix2x4fvEXT) X(glProgramUniformMatrix3fvEXT) \
  X(glProgramUniformMatrix3x2fvEXT) X(glProgramUniformMatrix3x4fvEXT) X(glProgramUniformMatrix4fvEXT) \
  X(glProgramUniformMatrix4x2fvEXT) X(glProgramUniformMatrix4x3fvEXT) X(glPushGroupMarkerEXT) X(glReadBuffer) X(glReadPixels) \
  X(glReleaseShaderCompiler) X(glRenderbufferStorage) X(glRenderbufferStorageMultisample) X(glRenderbufferStorageMultisampleAPPLE) \
  X(glResolveMultisampleFramebufferAPPLE) X(glResumeTransformFeedback) X(glSampleCoverage) X(glSamplerParameterf) \
  X(glSamplerParameterfv) X(glSamplerParameteri) X(glSamplerParameteriv) X(glScissor) X(glShaderBinary) X(glShaderSource) \
  X(glStencilFunc) X(glStencilFuncSeparate) X(glStencilMask) X(glStencilMaskSeparate) X(glStencilOp) X(glStencilOpSeparate) \
  X(glTexImage2D) X(glTexImage3D) X(glTexParameterf) X(glTexParameterfv) X(glTexParameteri) X(glTexParameteriv) X(glTexStorage1DEXT) \
  X(glTexStorage2D) X(glTexStorage2DEXT) X(glTexStorage3D) X(glTexStorage3DEXT) X(glTexSubImage2D) X(glTexSubImage3D) \
  X(glTextureStorage1DEXT) X(glTextureStorage2DEXT) X(glTextureStorage3DEXT) X(glTransformFeedbackVaryings) X(glUniform1f) \
  X(glUniform1fv) X(glUniform1i) X(glUniform1iv) X(glUniform1ui) X(glUniform1uiv) X(glUniform2f) X(glUniform2fv) X(glUniform2i) \
  X(glUniform2iv) X(glUniform2ui) X(glUniform2uiv) X(glUniform3f) X(glUniform3fv) X(glUniform3i) X(glUniform3iv) X(glUniform3ui) \
  X(glUniform3uiv) X(glUniform4f) X(glUniform4fv) X(glUniform4i) X(glUniform4iv) X(glUniform4ui) X(glUniform4uiv) \
  X(glUniformBlockBinding) X(glUniformMatrix2fv) X(glUniformMatrix2x3fv) X(glUniformMatrix2x4fv) X(glUniformMatrix3fv) \
  X(glUniformMatrix3x2fv) X(glUniformMatrix3x4fv) X(glUniformMatrix4fv) X(glUniformMatrix4x2fv) X(glUniformMatrix4x3fv) \
  X(glUnmapBuffer) X(glUnmapBufferOES) X(glUseProgram) X(glUseProgramStagesEXT) X(glValidateProgram) X(glValidateProgramPipelineEXT) \
  X(glVertexAttrib1f) X(glVertexAttrib1fv) X(glVertexAttrib2f) X(glVertexAttrib2fv) X(glVertexAttrib3f) X(glVertexAttrib3fv) \
  X(glVertexAttrib4f) X(glVertexAttrib4fv) X(glVertexAttribDivisor) X(glVertexAttribDivisorEXT) X(glVertexAttribI4i) \
  X(glVertexAttribI4iv) X(glVertexAttribI4ui) X(glVertexAttribI4uiv) X(glVertexAttribIPointer) X(glVertexAttribPointer) X(glViewport) \
  X(glWaitSync) X(glWaitSyncAPPLE)
// SYMBOLS-END
static long no_context(void) { return 0; }
#define X(n) \
  __attribute__((visibility("hidden"))) void *apx_slot_##n = (void *)no_context; \
  extern void apx_stub_##n(void) __attribute__((visibility("hidden"))); \
  __asm__(".text\n.balign 4\n.globl apx_stub_" #n "\n.hidden apx_stub_" #n "\n.type apx_stub_" #n ",%function\napx_stub_" #n ":\n" \
          "adrp x16, apx_slot_" #n "\nldr x16, [x16, :lo12:apx_slot_" #n "]\nbr x16\n");
GL_NAMES(X)
#undef X
#define X(n) {#n, (void *)apx_stub_##n, &apx_slot_##n},
static const struct { const char *name; void *stub, **slot; } table[] = {GL_NAMES(X)};
#undef X
enum { NAMES = sizeof table / sizeof *table };
void *apx_gl_stub(const char *name) {
  for (int i = 0; i < NAMES; i++)
    if (!strcmp(table[i].name, name)) return table[i].stub;
  return NULL;
}

// ---- What desktop OpenGL does otherwise ----
#define REAL(X) \
  X(glShaderSource) X(glTexImage2D) X(glCompressedTexImage2D) X(glTexSubImage2D) X(glTexImage3D) X(glTexSubImage3D) X(glCompressedTexSubImage3D) X(glBlitFramebuffer) \
  X(glTexStorage2D) X(glRenderbufferStorage) X(glRenderbufferStorageMultisample) X(glGetString) X(glGetStringi) X(glGetIntegerv) X(glGetFloatv) \
  X(glEnable) X(glGetFramebufferAttachmentParameteriv) X(glGetRenderbufferParameteriv) X(glBindRenderbuffer) X(glCreateShader) \
  X(glCompileShader) X(glCreateProgram) X(glProgramParameteri) X(glGetShaderiv) X(glAttachShader) X(glLinkProgram) X(glDetachShader) X(glDeleteShader) \
  X(glBindTexture) X(glTexStorage1D) X(glTexStorage3D) X(glFramebufferTexture2D) X(glBindFramebuffer) X(glFlush) X(glFinish) X(glCompressedTexImage3D) X(glCompressedTexSubImage2D) X(glPixelStorei) \
  X(glBindBuffer) X(glGetBufferSubData)
void glGetBufferSubData(GLenum target, GLintptr offset, GLsizeiptr size, void *to);  // not in OpenGL ES
void glTexStorage1D(GLenum target, GLsizei levels, GLenum in, GLsizei w);  // not in OpenGL ES without an extension
#define X(n) static typeof(&n) real_##n;
REAL(X)
#undef X
static _Thread_local int version;  // of the context that is current on this thread: 2 or 3

// Shaders without a #version are GLSL ES 1.00 here, and 1.10 of the desktop's to Mesa. #version may follow comments and white space only.
static bool has_version(const char *s) {
  for (;;) {
    while (*s == ' ' || (*s >= '\t' && *s <= '\r')) s++;
    if (s[0] == '/' && s[1] == '/') { while (*s && *s != '\n') s++; }
    else if (s[0] == '/' && s[1] == '*') { const char *e = strstr(s + 2, "*/"); if (!e) return false; s = e + 2; }
    else break;
  }
  if (*s++ != '#') return false;
  while (*s == ' ' || *s == '\t') s++;
  return !strncmp(s, "version", 7);
}
static char *whole_source(int count, const char *const *parts, const int *lengths) {
  static const char HEAD[] = "#version 100\n#line 1\n";
  size_t n = 0;
  for (int i = 0; i < count; i++) n += lengths && lengths[i] >= 0 ? (size_t)lengths[i] : strlen(parts[i]);
  char *all = malloc(n + sizeof HEAD), *s = all + sizeof HEAD - 1;
  n = 0;
  for (int i = 0; i < count; i++) {
    size_t one = lengths && lengths[i] >= 0 ? (size_t)lengths[i] : strlen(parts[i]);
    memcpy(s + n, parts[i], one);
    n += one;
  }
  s[n] = 0;
  if (has_version(s)) memmove(all, s, n + 1);
  else memcpy(all, HEAD, sizeof HEAD - 1);
  return all;
}
static void sh_glShaderSource(GLuint shader, GLsizei count, const GLchar *const *parts, const GLint *lengths) {
  char *all = whole_source(count, parts, lengths);
  real_glShaderSource(shader, 1, (const GLchar *const *)&all, NULL);
  free(all);
}
static GLuint sh_glCreateShaderProgramvEXT(GLenum type, GLsizei count, const GLchar *const *parts) {  // as its specification spells it out
  GLuint shader = real_glCreateShader(type), program = 0;
  if (!shader) return 0;
  sh_glShaderSource(shader, count, parts, NULL);
  real_glCompileShader(shader);
  if ((program = real_glCreateProgram())) {
    GLint ok = 0;
    real_glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    real_glProgramParameteri(program, GL_PROGRAM_SEPARABLE_EXT, 1);
    if (ok) { real_glAttachShader(program, shader); real_glLinkProgram(program); real_glDetachShader(program, shader); }
  }
  real_glDeleteShader(shader);
  return program;
}

// Compressed textures that Mesa has no decoder for: ASTC and PVRTC become RGBA8 (blocks.c).
typedef struct { int bw, bh; bool srgb, pvrtc, two, opaque; } Blocks;
static bool blocks_of(GLenum in, Blocks *b) {
  static const uint8_t SIZES[14][2] = {{4, 4}, {5, 4}, {5, 5}, {6, 5}, {6, 6}, {8, 5}, {8, 6}, {8, 8}, {10, 5}, {10, 6}, {10, 8}, {10, 10}, {12, 10}, {12, 12}};
  *b = (Blocks){0};
  if ((in >= 0x93B0 && in <= 0x93BD) || (in >= 0x93D0 && in <= 0x93DD)) {
    b->bw = SIZES[in & 15][0], b->bh = SIZES[in & 15][1], b->srgb = in >= 0x93D0;
  } else if (in >= 0x8C00 && in <= 0x8C03) {  // RGB with 4 and 2 bits, RGBA with 4 and 2
    b->pvrtc = true, b->two = in & 1, b->opaque = !(in & 2);
  } else if (in >= 0x8A54 && in <= 0x8A57) {  // GL_EXT_pvrtc_sRGB: RGB with 2 and 4 bits, RGBA with 2 and 4
    b->pvrtc = b->srgb = true, b->two = !(in & 1), b->opaque = !(in & 2);
  } else {
    return false;
  }
  return true;
}
// Decodes d pictures of w x h, and sets aside what the app has said of how its own pictures lie. false: the data has another size, which is an error.
typedef struct { GLint had[6], buffer; uint8_t *rgba; } Upload;
static const GLenum UNPACK[6] = {GL_UNPACK_ALIGNMENT, GL_UNPACK_ROW_LENGTH, GL_UNPACK_SKIP_ROWS, GL_UNPACK_SKIP_PIXELS, GL_UNPACK_IMAGE_HEIGHT, GL_UNPACK_SKIP_IMAGES};
static bool begin_upload(Upload *u, const Blocks *b, GLsizei w, GLsizei h, GLsizei d, GLsizei size, const void *p) {
  bool sane = w > 0 && h > 0 && d > 0 && w <= 1 << 15 && h <= 1 << 15 && size > 0;
  size_t wide = !sane || b->pvrtc ? 0 : ((size_t)w + (size_t)b->bw - 1) / (size_t)b->bw * 16;
  size_t each = !sane ? 0 : b->pvrtc ? apx_pvrtc_size(w, h, b->two) : wide * (((size_t)h + (size_t)b->bh - 1) / (size_t)b->bh);
  if (!each || each * (size_t)d != (size_t)size) {
    real_glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, -1, -1, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);  // for its GL_INVALID_VALUE
    return false;
  }
  uint8_t *own = NULL;
  real_glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &u->buffer);
  if (u->buffer) {  // p is a place in it
    if ((own = calloc(1, (size_t)size))) real_glGetBufferSubData(GL_PIXEL_UNPACK_BUFFER, (GLintptr)p, size, own);
    p = own;
    real_glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
  }
  for (int i = 0; i < 6; i++) real_glGetIntegerv(UNPACK[i], &u->had[i]), real_glPixelStorei(UNPACK[i], i ? 0 : 4);
  size_t stride = (size_t)w * 4;
  u->rgba = p ? calloc((size_t)h * (size_t)d, stride) : NULL;
  for (size_t k = 0; u->rgba && k < (size_t)d; k++) {
    const uint8_t *from = (const uint8_t *)p + k * each;
    uint8_t *to = u->rgba + k * stride * (size_t)h;
    if (b->pvrtc) apx_pvrtc_decode(from, w, h, b->two, b->opaque, to, stride);
    else if (apx_astc_decode(from, wide, b->bw, b->bh, w, h, b->srgb, to, stride)) apx_gap("OpenGL ES: ASTC textures in HDR");
  }
  free(own);
  return true;
}
static void end_upload(Upload *u) {
  for (int i = 0; i < 6; i++) real_glPixelStorei(UNPACK[i], u->had[i]);
  if (u->buffer) real_glBindBuffer(GL_PIXEL_UNPACK_BUFFER, (GLuint)u->buffer);
  free(u->rgba);
}

// Formats that only OpenGL ES has. An unsized format means what its type says: on the desktop floats would become bytes.
static GLenum type_of(GLenum type) { return type == GL_HALF_FLOAT_OES ? GL_HALF_FLOAT : type; }
static GLint inside(GLint format, GLenum type) {
  if (format == GL_BGRA_EXT || format == GL_BGRA8_EXT) return GL_RGBA8;
  Blocks b;
  if (blocks_of((GLenum)format, &b)) return b.srgb ? GL_SRGB8_ALPHA8 : GL_RGBA8;
  bool half = type == GL_HALF_FLOAT || type == GL_HALF_FLOAT_OES;
  if (!half && type != GL_FLOAT) return format;
  switch (format) {
    case GL_RGBA: return half ? GL_RGBA16F : GL_RGBA32F;
    case GL_RGB: return half ? GL_RGB16F : GL_RGB32F;
    case GL_RG: return half ? GL_RG16F : GL_RG32F;
    case GL_RED: return half ? GL_R16F : GL_R32F;
    case GL_ALPHA: return half ? 0x881C : 0x8816;            // GL_ALPHA16F_ARB, GL_ALPHA32F_ARB
    case GL_LUMINANCE: return half ? 0x881E : 0x8818;        // GL_LUMINANCE16F_ARB, GL_LUMINANCE32F_ARB
    case GL_LUMINANCE_ALPHA: return half ? 0x881F : 0x8819;  // GL_LUMINANCE_ALPHA16F_ARB, GL_LUMINANCE_ALPHA32F_ARB
  }
  return format;
}
// EXT_sRGB names the pixels as it does the texture, which the desktop knows as a texture's format only.
static GLenum outside(GLenum format) { return format == GL_SRGB_ALPHA_EXT ? GL_RGBA : format == GL_SRGB_EXT ? GL_RGB : format; }
static void sh_glTexImage2D(GLenum t, GLint level, GLint in, GLsizei w, GLsizei h, GLint border, GLenum format, GLenum type, const void *p) {
  real_glTexImage2D(t, level, inside(in, type), w, h, border, outside(format), type_of(type), p);
}
static void sh_glCompressedTexImage2D(GLenum t, GLint level, GLenum in, GLsizei w, GLsizei h, GLint border, GLsizei size, const void *p) {
  Blocks b;
  Upload u;
  if (!blocks_of(in, &b)) return real_glCompressedTexImage2D(t, level, in, w, h, border, size, p);
  if (!begin_upload(&u, &b, w, h, 1, size, p)) return;
  real_glTexImage2D(t, level, inside((GLint)in, 0), w, h, border, GL_RGBA, GL_UNSIGNED_BYTE, u.rgba);
  end_upload(&u);
}
static void sh_glCompressedTexSubImage2D(GLenum t, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum in, GLsizei size, const void *p) {
  Blocks b;
  Upload u;
  if (!blocks_of(in, &b)) return real_glCompressedTexSubImage2D(t, level, x, y, w, h, in, size, p);
  if (!begin_upload(&u, &b, w, h, 1, size, p)) return;
  if (u.rgba) real_glTexSubImage2D(t, level, x, y, w, h, GL_RGBA, GL_UNSIGNED_BYTE, u.rgba);
  end_upload(&u);
}
static void sh_glCompressedTexImage3D(GLenum t, GLint level, GLenum in, GLsizei w, GLsizei h, GLsizei d, GLint border, GLsizei size, const void *p) {
  Blocks b;
  Upload u;
  if (!blocks_of(in, &b)) return real_glCompressedTexImage3D(t, level, in, w, h, d, border, size, p);
  if (!begin_upload(&u, &b, w, h, d, size, p)) return;
  real_glTexImage3D(t, level, inside((GLint)in, 0), w, h, d, border, GL_RGBA, GL_UNSIGNED_BYTE, u.rgba);
  end_upload(&u);
}
static void sh_glTexSubImage2D(GLenum t, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLenum type, const void *p) {
  real_glTexSubImage2D(t, level, x, y, w, h, outside(format), type_of(type), p);
}
static void sh_glTexStorage2D(GLenum t, GLsizei levels, GLenum in, GLsizei w, GLsizei h) { real_glTexStorage2D(t, levels, (GLenum)inside((GLint)in, 0), w, h); }
static void sh_glTexStorage3D(GLenum t, GLsizei levels, GLenum in, GLsizei w, GLsizei h, GLsizei d) { real_glTexStorage3D(t, levels, (GLenum)inside((GLint)in, 0), w, h, d); }
// The desktop's functions without EXT take no target.
static GLint texture_at(GLenum t, GLuint name) {  // binds it, and tells what was bound
  GLint before = 0;
  real_glGetIntegerv(t == GL_TEXTURE_2D ? GL_TEXTURE_BINDING_2D : t == GL_TEXTURE_3D ? GL_TEXTURE_BINDING_3D : t == GL_TEXTURE_CUBE_MAP ? GL_TEXTURE_BINDING_CUBE_MAP
                     : t == GL_TEXTURE_2D_ARRAY ? GL_TEXTURE_BINDING_2D_ARRAY : 0x8068 /* GL_TEXTURE_BINDING_1D */, &before);
  real_glBindTexture(t, name);
  return before;
}
static void sh_glTextureStorage1DEXT(GLuint name, GLenum t, GLsizei levels, GLenum in, GLsizei w) {
  GLint before = texture_at(t, name);
  real_glTexStorage1D(t, levels, (GLenum)inside((GLint)in, 0), w);
  real_glBindTexture(t, (GLuint)before);
}
static void sh_glTextureStorage2DEXT(GLuint name, GLenum t, GLsizei levels, GLenum in, GLsizei w, GLsizei h) {
  GLint before = texture_at(t, name);
  sh_glTexStorage2D(t, levels, in, w, h);
  real_glBindTexture(t, (GLuint)before);
}
static void sh_glTextureStorage3DEXT(GLuint name, GLenum t, GLsizei levels, GLenum in, GLsizei w, GLsizei h, GLsizei d) {
  GLint before = texture_at(t, name);
  real_glTexStorage3D(t, levels, (GLenum)inside((GLint)in, 0), w, h, d);
  real_glBindTexture(t, (GLuint)before);
}
static void sh_glRenderbufferStorage(GLenum t, GLenum in, GLsizei w, GLsizei h) { real_glRenderbufferStorage(t, (GLenum)inside((GLint)in, 0), w, h); }
static void sh_glRenderbufferStorageMultisample(GLenum t, GLsizei n, GLenum in, GLsizei w, GLsizei h) {
  real_glRenderbufferStorageMultisample(t, n, (GLenum)inside((GLint)in, 0), w, h);
}

// Darwin packs the arguments that do not fit in registers, Linux gives each 8 bytes. These are all the functions with more than one of them,
// except glTexImage3D, where both come to the same; a struct of 16 bytes after eight arguments lies where Darwin's caller put them.
typedef struct { GLenum format, type; const void *pixels; } Packed;
typedef struct { GLbitfield mask; GLenum filter; } PackedBlit;
static void sh_glTexSubImage3D(GLenum t, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d, Packed p) {
  real_glTexSubImage3D(t, level, x, y, z, w, h, d, p.format, type_of(p.type), p.pixels);
}
static void sh_glCompressedTexSubImage3D(GLenum t, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d, Packed p) {
  Blocks b;
  Upload u;
  if (!blocks_of(p.format, &b)) return real_glCompressedTexSubImage3D(t, level, x, y, z, w, h, d, p.format, (GLsizei)p.type, p.pixels);
  if (!begin_upload(&u, &b, w, h, d, (GLsizei)p.type, p.pixels)) return;
  if (u.rgba) real_glTexSubImage3D(t, level, x, y, z, w, h, d, GL_RGBA, GL_UNSIGNED_BYTE, u.rgba);
  end_upload(&u);
}
static void sh_glTexImage3D(GLenum t, GLint level, GLint in, GLsizei w, GLsizei h, GLsizei d, GLint border, GLenum format, GLenum type, const void *p) {
  real_glTexImage3D(t, level, inside(in, type), w, h, d, border, format, type_of(type), p);
}
static void sh_glBlitFramebuffer(GLint a, GLint b, GLint c, GLint d, GLint e, GLint f, GLint g, GLint h, PackedBlit p) {
  real_glBlitFramebuffer(a, b, c, d, e, f, g, h, p.mask, p.filter);
}

// The older way to resolve samples: all of one framebuffer into the other, both bound to targets with the values of today's.
static void sh_glResolveMultisampleFramebufferAPPLE(void) {
  GLint name = 0, before = 0, w = 0, h = 0;
  real_glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &name);
  if (name == GL_RENDERBUFFER) {
    real_glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &name);
    real_glGetIntegerv(GL_RENDERBUFFER_BINDING, &before);
    real_glBindRenderbuffer(GL_RENDERBUFFER, (GLuint)name);
    real_glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &w);
    real_glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &h);
    real_glBindRenderbuffer(GL_RENDERBUFFER, (GLuint)before);
  } else {
    apx_gap("OpenGL ES: glResolveMultisampleFramebufferAPPLE into a texture");
  }
  if (w && h) real_glBlitFramebuffer(0, 0, w, h, 0, 0, w, h, GL_COLOR_BUFFER_BIT, GL_NEAREST);
}
static void nothing(void) {}  // labels and markers for a debugger
static void sh_glGetObjectLabelEXT(GLenum type, GLuint name, GLsizei room, GLsizei *length, GLchar *label) {
  (void)type, (void)name;
  if (length) *length = 0;
  if (label && room > 0) *label = 0;
}

// For those who have to know which textures are drawn into (frameworks/OpenGLES/TextureCache.m).
static _Atomic(ApxGlWatch) watch;
void apx_gl_set_watch(ApxGlWatch fn) { watch = fn; }
static void sh_glFramebufferTexture2D(GLenum t, GLenum at, GLenum kind, GLuint name, GLint level) {
  real_glFramebufferTexture2D(t, at, kind, name, level);
  ApxGlWatch fn = watch;
  if (!fn || t == GL_READ_FRAMEBUFFER) return;
  GLint frame = 0;
  real_glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &frame);
  fn(APX_GL_ATTACHED, (GLuint)frame, at, level ? 0 : name);
}
static void sh_glBindFramebuffer(GLenum t, GLuint name) {
  real_glBindFramebuffer(t, name);
  ApxGlWatch fn = watch;
  if (fn && t != GL_READ_FRAMEBUFFER) fn(APX_GL_BOUND, name, 0, 0);
}
static void drawn(void) {
  ApxGlWatch fn = watch;
  GLint frame = 0;
  if (!fn) return;
  real_glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &frame);
  fn(APX_GL_FLUSHED, (GLuint)frame, 0, 0);
}
static void sh_glFlush(void) { real_glFlush(); drawn(); }
static void sh_glFinish(void) { real_glFinish(); drawn(); }

// What the context says of itself.
static const char *const EXTENSIONS[] = {
    "GL_OES_rgb8_rgba8", "GL_OES_depth24", "GL_OES_packed_depth_stencil", "GL_OES_mapbuffer", "GL_OES_vertex_array_object", "GL_OES_element_index_uint",
    "GL_OES_standard_derivatives", "GL_OES_texture_float", "GL_OES_texture_half_float", "GL_OES_texture_half_float_linear", "GL_OES_depth_texture",
    "GL_EXT_texture_format_BGRA8888", "GL_APPLE_texture_format_BGRA8888", "GL_APPLE_framebuffer_multisample", "GL_APPLE_sync", "GL_EXT_blend_minmax",
    "GL_EXT_debug_label", "GL_EXT_debug_marker", "GL_EXT_discard_framebuffer", "GL_EXT_draw_instanced", "GL_EXT_instanced_arrays", "GL_EXT_map_buffer_range",
    "GL_EXT_occlusion_query_boolean", "GL_EXT_separate_shader_objects", "GL_EXT_texture_filter_anisotropic", "GL_EXT_texture_rg", "GL_EXT_texture_storage",
    "GL_IMG_texture_compression_pvrtc", "GL_EXT_pvrtc_sRGB", "GL_KHR_texture_compression_astc_ldr"};
enum { EXTENSION_COUNT = sizeof EXTENSIONS / sizeof *EXTENSIONS };
static const GLubyte *sh_glGetString(GLenum name) {
  static char all[EXTENSION_COUNT * 48];
  if (name == GL_VERSION) return (const GLubyte *)(version == 2 ? "OpenGL ES 2.0 (Mesa)" : "OpenGL ES 3.0 (Mesa)");
  if (name == GL_SHADING_LANGUAGE_VERSION) return (const GLubyte *)(version == 2 ? "OpenGL ES GLSL ES 1.00" : "OpenGL ES GLSL ES 3.00");
  if (name != GL_EXTENSIONS) return real_glGetString(name);
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  pthread_mutex_lock(&lock);
  if (!*all) for (int i = 0; i < EXTENSION_COUNT; i++) snprintf(all + strlen(all), sizeof all - strlen(all), "%s%s", i ? " " : "", EXTENSIONS[i]);
  pthread_mutex_unlock(&lock);
  return (const GLubyte *)all;
}
static const GLubyte *sh_glGetStringi(GLenum name, GLuint i) {
  return name == GL_EXTENSIONS && i < EXTENSION_COUNT ? (const GLubyte *)EXTENSIONS[i] : real_glGetStringi(name, name == GL_EXTENSIONS ? ~0u : i);
}
static int own_integer(GLenum name) {
  return name == GL_MAJOR_VERSION ? version : name == GL_MINOR_VERSION ? 0 : name == GL_NUM_EXTENSIONS ? EXTENSION_COUNT : -1;
}
static void sh_glGetIntegerv(GLenum name, GLint *to) { int own = own_integer(name); if (own < 0) real_glGetIntegerv(name, to); else *to = own; }
static void sh_glGetFloatv(GLenum name, GLfloat *to) { int own = own_integer(name); if (own < 0) real_glGetFloatv(name, to); else *to = (GLfloat)own; }

#define S(n) {#n, (void *)sh_##n}
static const struct { const char *name; void *fn; } own[] = {
    S(glShaderSource), S(glCreateShaderProgramvEXT), S(glTexImage2D), S(glTexSubImage2D), S(glCompressedTexImage2D), S(glCompressedTexSubImage2D), S(glCompressedTexImage3D), S(glTexStorage2D), S(glTexStorage3D), S(glTexImage3D), S(glTexSubImage3D),
    S(glCompressedTexSubImage3D), S(glBlitFramebuffer), S(glRenderbufferStorage), S(glRenderbufferStorageMultisample),
    S(glResolveMultisampleFramebufferAPPLE), S(glGetString), S(glGetStringi), S(glGetIntegerv), S(glGetFloatv),
    S(glTextureStorage1DEXT), S(glTextureStorage2DEXT), S(glTextureStorage3DEXT), S(glGetObjectLabelEXT), S(glFramebufferTexture2D), S(glBindFramebuffer),
    S(glFlush), S(glFinish),
    {"glTexStorage2DEXT", (void *)sh_glTexStorage2D}, {"glTexStorage3DEXT", (void *)sh_glTexStorage3D}, {"glRenderbufferStorageMultisampleAPPLE", (void *)sh_glRenderbufferStorageMultisample},
    {"glDiscardFramebufferEXT", NULL}, {"glLabelObjectEXT", (void *)nothing}, {"glInsertEventMarkerEXT", (void *)nothing},
    {"glPushGroupMarkerEXT", (void *)nothing}, {"glPopGroupMarkerEXT", (void *)nothing}};

// ---- Contexts ----
typedef struct { void *mesa; int version; uint32_t pixels[16 * 16]; } Context;  // the pixels: a default framebuffer, which OpenGL ES here does not have
static void *(*mesa_create)(const int *, void *);
static unsigned char (*mesa_current)(void *, void *, GLenum, GLsizei, GLsizei);
static void (*mesa_destroy)(void *);
static bool ready;
static void open_mesa(void) {
  // The plugin that was named, and without one a libOSMesa.so.8 that somebody has installed in the system.
  void *lib = apx_plugin_for(APX_CAP_OPENGLES) ? apx_plugin_open(APX_CAP_OPENGLES, APX_API_OPENGLES) : dlopen("libOSMesa.so.8", RTLD_NOW | RTLD_LOCAL);
  if (!lib) { if (!apx_plugin_for(APX_CAP_OPENGLES)) apx_plugin_gap(APX_CAP_OPENGLES); return; }
  void *(*get)(const char *) = (typeof(get))dlsym(lib, "OSMesaGetProcAddress");
  mesa_create = (typeof(mesa_create))dlsym(lib, "OSMesaCreateContextAttribs");
  mesa_current = (typeof(mesa_current))dlsym(lib, "OSMesaMakeCurrent");
  mesa_destroy = (typeof(mesa_destroy))dlsym(lib, "OSMesaDestroyContext");
  if (!get || !mesa_create || !mesa_current || !mesa_destroy) { apx_gap("OpenGL ES (libOSMesa.so.8 lacks what is needed)"); return; }
#define X(n) if (!(real_##n = (typeof(real_##n))get(#n))) { apx_gap("OpenGL ES (libOSMesa.so.8 lacks " #n ")"); return; }
  REAL(X)
#undef X
  for (int i = 0; i < NAMES; i++) {
    const char *name = table[i].name;
    void *fn = NULL;
    for (size_t k = 0; k < sizeof own / sizeof *own && !fn; k++)
      if (!strcmp(own[k].name, name)) fn = own[k].fn;
    if (!strcmp(name, "glDiscardFramebufferEXT")) fn = get("glInvalidateFramebuffer");
    if (!fn) {  // extensions that desktop OpenGL has in its core are there under the plain name
      char plain[64];
      size_t n = strlen(name);
      int cut = n > 5 && !strcmp(name + n - 5, "APPLE") ? 5 : !strcmp(name + n - 3, "EXT") || !strcmp(name + n - 3, "OES") ? 3 : 0;
      snprintf(plain, sizeof plain, "%.*s", (int)n - cut, name);
      fn = get(plain);
    }
    *table[i].slot = fn ? fn : apx_thunk_missing(name);
  }
  ready = true;
}
void *apx_gl_create(int api, void *share) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  if (api != 2 && api != 3) {
    char what[60];
    snprintf(what, sizeof what, "EAGLContext: OpenGL ES %d is not available", api);
    apx_gap(what);
    return NULL;
  }
  pthread_once(&once, open_mesa);
  if (!ready) return NULL;
  // OSMESA_FORMAT GL_RGBA, OSMESA_PROFILE OSMESA_COMPAT_PROFILE (arrays without a buffer, GL_LUMINANCE), version 3.3
  const int want[] = {0x22, GL_RGBA, 0x33, 0x35, 0x36, 3, 0x37, 3, 0};
  Context *c = calloc(1, sizeof *c);
  c->version = api;
  c->mesa = mesa_create(want, share ? ((Context *)share)->mesa : NULL);
  if (!c->mesa) { free(c); return NULL; }
  return c;
}
int apx_gl_make_current(void *context) {
  static _Thread_local Context *now;
  Context *c = context;
  if (c == now || !ready) return 1;
  if (!mesa_current(c ? c->mesa : NULL, c ? c->pixels : NULL, GL_UNSIGNED_BYTE, c ? 16 : 0, c ? 16 : 0)) return 0;
  now = c;
  version = c ? c->version : 0;
  if (c) {  // what OpenGL ES always does, and the desktop when told: gl_PointSize, gl_PointCoord, sRGB attachments, and cubes without seams
    real_glEnable(0x8642);
    real_glEnable(0x8861);
    real_glEnable(0x8DB9);
    if (version == 3) real_glEnable(0x884F);
  }
  return 1;
}
void apx_gl_destroy(void *context) {
  if (!context) return;
  mesa_destroy(((Context *)context)->mesa);
  free(context);
}
