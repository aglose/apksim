// Works around two bugs of one ANGLE build (issue 1141: Rive drew nothing), the Android emulator's, 2.1.1 git hash
// fbf66f49c7cc, which is the GLES library most Macs here have. Its Metal back end
// 1. loses what is drawn after a glInvalidateFramebuffer, in the attachments the call names: the render pass that follows
//    is not stored, so a resolve of it (glBlitFramebuffer), a draw that samples it or a depth test in a later pass has
//    nothing of it. The call only says that what was there before may go, so it is left out.
// 2. loses a multisampled framebuffer's contents, depth and stencil too, when another framebuffer is bound for drawing, as
//    for each resolve: the pass is not stored, and the next one there does not load it. A glFlush before the other one is
//    bound makes it store them, and attaching the same renderbuffers again once it is bound again makes the next pass load them.
// Neither changes anything an app can see: its bindings, attachments and errors are as without this. Nothing is noted, so
// contexts, threads and shared renderbuffers need no care: the library is asked, at each glBindFramebuffer.
// Another library's calls are passed on. Its hash says which it is, not a test of what it does: that needs a context of
// its own and work for the GPU, and NativeEglTest and GlesTest fail with any library that has the bugs.
// Not done, as nothing is bound then: a multisampled framebuffer still loses its contents when another context is made
// current on its thread and it is drawn on afterwards, and renderbuffers lose theirs when they are detached from it, or it is
// deleted, while it is bound. Nor is a multisampled default framebuffer kept, whose attachments cannot be attached again.
// Nor in an ES 2 context whose eglSwapBuffers finds one bound: nativegl.c's read_frame binds the window's by the library itself.
// A renderbuffer deleted while attached to a framebuffer that was not bound is not attached again; if a new one has got its
// name, that one is.
// docs/internals/rendering.md "The emulator's ANGLE".
#if defined(__APPLE__) && defined(__aarch64__)
#include <stdatomic.h>
#include <stddef.h>
#include <string.h>

#include "elfloader.h"

#define BROKEN "fbf66f49c7cc"

typedef unsigned GLenum, GLuint;
typedef int GLint, GLsizei;
enum {
  GL_COLOR = 0x1800, GL_STENCIL = 0x1802, GL_VERSION = 0x1F02, GL_SAMPLES = 0x80A9, GL_DEPTH_STENCIL_ATTACHMENT = 0x821A,
  GL_DRAW_FRAMEBUFFER_BINDING = 0x8CA6, GL_READ_FRAMEBUFFER = 0x8CA8, GL_DRAW_FRAMEBUFFER = 0x8CA9, GL_READ_FRAMEBUFFER_BINDING = 0x8CAA,
  GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE = 0x8CD0, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME = 0x8CD1, GL_MAX_COLOR_ATTACHMENTS = 0x8CDF,
  GL_COLOR_ATTACHMENT0 = 0x8CE0, GL_DEPTH_ATTACHMENT = 0x8D00, GL_STENCIL_ATTACHMENT = 0x8D20, GL_FRAMEBUFFER = 0x8D40, GL_RENDERBUFFER = 0x8D41,
};

typedef void (*Invalidate)(GLenum, GLsizei, const GLenum *);
typedef void (*InvalidateSub)(GLenum, GLsizei, const GLenum *, GLint, GLint, GLsizei, GLsizei);
static struct {  // written before the one that needs them is given out; the same each time
  const unsigned char *(*glGetString)(GLenum);
  void (*glGetIntegerv)(GLenum, GLint *);
  void (*glFlush)(void);
  void (*glFramebufferRenderbuffer)(GLenum, GLenum, GLenum, GLuint);
  void (*glGetFramebufferAttachmentParameteriv)(GLenum, GLenum, GLenum, GLint *);
  unsigned char (*glIsRenderbuffer)(GLuint);
} gl;

// Whether the library is the one with the bugs. Without a context it cannot be asked, and the call does nothing anyway.
static int broken(void) {
  static _Atomic int known;  // 1: no, 2: yes
  int k = atomic_load_explicit(&known, memory_order_relaxed);
  if (!k && gles_current()) {
    const char *version = (const char *)gl.glGetString(GL_VERSION);
    if (!version) return 0;
    k = strstr(version, BROKEN) ? 2 : 1;
    atomic_store_explicit(&known, k, memory_order_relaxed);
  }
  return k == 2 && gles_current();
}

static GLint get(GLenum name) {
  GLint v = 0;
  gl.glGetIntegerv(name, &v);
  return v;
}

static void (*real_glBindFramebuffer)(GLenum, GLuint);
static void x_glBindFramebuffer(GLenum target, GLuint name) {
  int other = (target == GL_FRAMEBUFFER || target == GL_DRAW_FRAMEBUFFER) && broken() && (GLuint)get(GL_DRAW_FRAMEBUFFER_BINDING) != name;
  if (other && get(GL_SAMPLES) > 0) gl.glFlush();
  real_glBindFramebuffer(target, name);
  if (!other || !name || get(GL_SAMPLES) <= 0) return;
  // Its colour attachments, then depth and stencil. They are renderbuffers: this library has no multisampled textures, and
  // does not offer GL_EXT_multisampled_render_to_texture.
  for (int i = 0, colours = get(GL_MAX_COLOR_ATTACHMENTS); i < colours + 2; i++) {
    GLenum at = i < colours ? GL_COLOR_ATTACHMENT0 + (GLenum)i : i == colours ? GL_DEPTH_ATTACHMENT : GL_STENCIL_ATTACHMENT;
    GLint type = 0, renderbuffer = 0;
    gl.glGetFramebufferAttachmentParameteriv(target, at, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &type);
    if (type != GL_RENDERBUFFER) continue;
    gl.glGetFramebufferAttachmentParameteriv(target, at, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &renderbuffer);
    if (gl.glIsRenderbuffer((GLuint)renderbuffer)) gl.glFramebufferRenderbuffer(target, at, GL_RENDERBUFFER, (GLuint)renderbuffer);
  }
}

// How many of the attachments to pass on: none, unless the library has an error for one. It still checks the rest.
static GLsizei left(GLenum target, GLsizei count, const GLenum *attachments) {
  if (count <= 0 || !attachments || !broken()) return count;
  GLint framebuffer = get(target == GL_READ_FRAMEBUFFER ? GL_READ_FRAMEBUFFER_BINDING : GL_DRAW_FRAMEBUFFER_BINDING);
  GLenum colours = framebuffer ? (GLenum)get(GL_MAX_COLOR_ATTACHMENTS) : 0;
  for (GLsizei i = 0; i < count; i++) {
    GLenum a = attachments[i];
    int known = framebuffer ? a - GL_COLOR_ATTACHMENT0 < colours || a == GL_DEPTH_ATTACHMENT || a == GL_STENCIL_ATTACHMENT || a == GL_DEPTH_STENCIL_ATTACHMENT
                            : a >= GL_COLOR && a <= GL_STENCIL;
    if (!known) return count;
  }
  return 0;
}

static Invalidate real_glInvalidateFramebuffer, real_glDiscardFramebufferEXT;
static InvalidateSub real_glInvalidateSubFramebuffer;
static void x_glInvalidateFramebuffer(GLenum target, GLsizei count, const GLenum *attachments) {
  real_glInvalidateFramebuffer(target, left(target, count, attachments), attachments);
}
static void x_glDiscardFramebufferEXT(GLenum target, GLsizei count, const GLenum *attachments) {
  real_glDiscardFramebufferEXT(target, left(target, count, attachments), attachments);
}
static void x_glInvalidateSubFramebuffer(GLenum target, GLsizei count, const GLenum *attachments, GLint x, GLint y, GLsizei w, GLsizei h) {
  real_glInvalidateSubFramebuffer(target, left(target, count, attachments), attachments, x, y, w, h);
}

void *msaaresolve_function(const char *name) {
  static const struct { const char *name; void *fn; void **real; } table[] = {
#define X(name) {#name, (void *)x_##name, (void **)&real_##name}
      X(glBindFramebuffer), X(glInvalidateFramebuffer), X(glInvalidateSubFramebuffer), X(glDiscardFramebufferEXT),
#undef X
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (strcmp(name, table[i].name)) continue;
#define GET(name) if (!(*(void **)&gl.name = gles_library_function(#name))) return NULL
    GET(glGetString); GET(glGetIntegerv); GET(glFlush); GET(glFramebufferRenderbuffer);
    GET(glGetFramebufferAttachmentParameteriv); GET(glIsRenderbuffer);
#undef GET
    return (*table[i].real = gles_library_function(name)) ? table[i].fn : NULL;
  }
  return NULL;
}
#endif
