// GL_TEXTURE_EXTERNAL_OES and EGLImages of AHardwareBuffers. ANGLE's Metal back end has no GL_OES_EGL_image_external;
// Mesa (Linux) has it, but no Android buffers to go with it, so both hosts have the same here. It is how a device's
// engine shows a camera, a video or an Android view: the producer's buffer is a texture of that target, sampled with a
// samplerExternalOES. Here an external texture is a GL_TEXTURE_2D whose contents are copied from the buffer
// (native/hwbuffer.c) when a device would bind the buffer to it.
//
// The functions below take the place of the library's of the same name (gles_target, dev.apksim.gl.Gl), called with
// nothing of JNI, and on a Mac with the library's lock held. Until a context uses the target they only pass the call on.
// - A shader's samplerExternalOES becomes sampler2D, and the extension's directives go: its source is as a device's
//   compiler would take it.
// - The target is GL_TEXTURE_2D in every call that takes one. A texture unit of a device has a binding for each target,
//   and code relies on that: Skia keeps count of both and binds neither again. So both are kept here for a unit that has
//   had an external one, and the right one is bound for a call on a texture (`aim`) and for a draw (`settle`), by the
//   program's external samplers.
// - A 2D texture's default filter and wrap modes, which an external one cannot have, become an external one's.
// Not done: a texture does not follow a buffer written to after it was bound, drawing into a buffer through its EGLImage,
// YUV buffers. These sample the unit's 2D texture, for want of a note that they are external: a program from
// glProgramBinary, a sampler whose type comes from a macro other than `#define NAME samplerExternalOES`.
#include "elfloader.h"
#include <jni.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned GLenum, GLuint;
typedef int GLint, GLsizei;
enum {
  T2D = 0x0DE1, EXTERNAL = 0x8D65, SAMPLER_2D = 0x8B5E, SAMPLER_EXTERNAL = 0x8D66, BINDING_2D = 0x8069, BINDING_EXTERNAL = 0x8D67,
  ACTIVE_TEXTURE = 0x84E0, TEXTURE0 = 0x84C0, CURRENT_PROGRAM = 0x8B8D, LINK_STATUS = 0x8B82, NUM_EXTENSIONS = 0x821D,
  EXTENSIONS = 0x1F03, VERSION = 0x1F02, MIN_FILTER = 0x2801, WRAP_S = 0x2802, WRAP_T = 0x2803, SWIZZLE_A = 0x8E45,
  LINEAR = 0x2601, NEAREST_MIPMAP_LINEAR = 0x2702, REPEAT = 0x2901, CLAMP_TO_EDGE = 0x812F, REQUIRED_UNITS = 0x8D68,
  UNPACK_ALIGNMENT = 0x0CF5, UNPACK_ROW_LENGTH = 0x0CF2, UNPACK_SKIP_ROWS = 0x0CF3, UNPACK_SKIP_PIXELS = 0x0CF4,
  PIXEL_UNPACK_BUFFER = 0x88EC, PIXEL_UNPACK_BUFFER_BINDING = 0x88EF, INVALID_ENUM = 0x0500, INVALID_OPERATION = 0x0502,
  SHADER_TYPE = 0x8B4F, COMPILE_STATUS = 0x8B81,
};

// ---------------------------------------------------------------- the library's own
static struct {
  void *(*eglGetCurrentContext)(void);
  void (*glGetIntegerv)(GLenum, GLint *);
  const unsigned char *(*glGetString)(GLenum);
  void (*glActiveTexture)(GLenum);
  void (*glBindTexture)(GLenum, GLuint);
  void (*glBindBuffer)(GLenum, GLuint);
  void (*glDeleteTextures)(GLsizei, const GLuint *);
  void (*glPixelStorei)(GLenum, GLint);
  void (*glTexImage2D)(GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, const void *);
  void (*glTexSubImage2D)(GLenum, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, const void *);
  void (*glTexParameteri)(GLenum, GLenum, GLint);
  void (*glGetTexParameteriv)(GLenum, GLenum, GLint *);
  void (*glShaderSource)(GLuint, GLsizei, const char *const *, const GLint *);
  GLuint (*glCreateShader)(GLenum);
  void (*glCompileShader)(GLuint);
  void (*glGetShaderiv)(GLuint, GLenum, GLint *);
  void (*glDeleteShader)(GLuint);
  void (*glLinkProgram)(GLuint);
  void (*glGetProgramiv)(GLuint, GLenum, GLint *);
  void (*glGetAttachedShaders)(GLuint, GLsizei, GLsizei *, GLuint *);
  GLint (*glGetUniformLocation)(GLuint, const char *);
  void (*glGetUniformiv)(GLuint, GLint, GLint *);
  void (*glGetActiveUniform)(GLuint, GLuint, GLsizei, GLsizei *, GLint *, GLenum *, char *);
  GLenum (*glGetError)(void);
} gl;

static int load(void) {
  static atomic_int state;  // 1: have them all
  if (atomic_load(&state)) return 1;
#define GET(name) if (!(gl.name = gles_library_function(#name))) return 0
  GET(eglGetCurrentContext); GET(glGetIntegerv); GET(glGetString); GET(glActiveTexture); GET(glBindTexture);
  GET(glBindBuffer); GET(glDeleteTextures); GET(glPixelStorei); GET(glTexImage2D); GET(glTexSubImage2D);
  GET(glTexParameteri); GET(glGetTexParameteriv); GET(glShaderSource); GET(glLinkProgram); GET(glGetProgramiv);
  GET(glGetAttachedShaders); GET(glGetUniformLocation); GET(glGetUniformiv); GET(glGetActiveUniform);
  GET(glCreateShader); GET(glCompileShader); GET(glGetShaderiv); GET(glDeleteShader); GET(glGetError);
#undef GET
  atomic_store(&state, 1);
  return 1;
}

// ---------------------------------------------------------------- what is known of contexts, shaders and programs
// Entries are only added (and used again), so a call finds whole lists without a lock; `listing` is for the changes, as on
// Linux several threads are in here at once.
static pthread_mutex_t listing = PTHREAD_MUTEX_INITIALIZER;
static atomic_int used;  // something here has had to do with an external texture

enum { UNITS = 32, SAMPLERS = 16 };
typedef struct { GLuint plain, external, bound; char known; } Unit;  // what the app bound, and what is
typedef struct Context {
  struct Context *next;
  void *_Atomic egl;  // NULL: destroyed, for the next one
  int group;          // the same number: they share shaders and programs
  int version;        // of OpenGL ES, once it has been current
  int mixed;          // some unit is known
  GLenum error;       // of a call that failed here and not in the library, for the next glGetError
  Unit units[UNITS];
} Context;
static _Atomic(Context *) contexts;

// A shader's external samplers by name, and a program's with their locations (an array's elements one by one), by the
// group of the context they were made in: its number is another shader's in a context that shares nothing with it.
typedef struct Samplers {
  struct Samplers *next;
  _Atomic int group;  // 0: its contexts are gone, for the next one
  GLuint id;
  int count;
  GLint location[SAMPLERS];
  char *name[SAMPLERS];
} Samplers;
static _Atomic(Samplers *) shaders, programs;

// The entry of context [egl]; a new one shares with [share], or with none.
static Context *known(void *egl, const Context *share) {
  static int groups;
  for (Context *c = atomic_load(&contexts); c; c = c->next) {
    if (c->egl == egl) return c;
  }
  pthread_mutex_lock(&listing);
  Context *c = atomic_load(&contexts);
  while (c && c->egl) c = c->next;
  int fresh = !c;
  if (fresh) c = calloc(1, sizeof *c);
  if (c) {
    c->group = share ? share->group : ++groups;
    c->egl = egl;
  }
  if (c && fresh) {
    c->next = atomic_load(&contexts);
    atomic_store(&contexts, c);
  }
  pthread_mutex_unlock(&listing);
  return c;
}

static Context *context(void) {
  static __thread Context *last;
  void *egl = gl.eglGetCurrentContext();
  if (!egl) return NULL;
  if (last && last->egl == egl && last->version) return last;
  if (!(last = known(egl, NULL)) || last->version) return last;
  const char *version = (const char *)gl.glGetString(VERSION);
  last->version = version && !strncmp(version, "OpenGL ES ", 10) && version[10] >= '3' ? 3 : 2;
  return last;
}

static void forget(Context *c) {
  memset(c->units, 0, sizeof c->units);
  c->mixed = c->version = 0;
  c->error = 0;
  c->egl = NULL;
}

// The context [egl] is gone, NULL: all are. The library may give its address to the next one.
static void forget_context(void *egl) {
  pthread_mutex_lock(&listing);
  for (Context *c = atomic_load(&contexts); c; c = c->next) {
    if (c->egl && (!egl || c->egl == egl)) forget(c);
  }
  for (int list = 0; list < 2; list++) {
    for (Samplers *s = atomic_load(list ? &programs : &shaders); s; s = s->next) {
      Context *c = atomic_load(&contexts);
      while (c && !(c->egl && c->group == s->group)) c = c->next;
      if (!c) s->count = 0, s->group = 0;  // else still the other contexts' that share it
    }
  }
  pthread_mutex_unlock(&listing);
}

// A context was made, NULL when it was not.
void *externaltex_context(void *egl, void *share) {
  if (!egl) return NULL;
  forget_context(egl);
  known(egl, share ? known(share, NULL) : NULL);
  return egl;
}

// The active unit of the context current here, or NULL: also, without asking, in one that never bound an external texture.
static Unit *active(Context *c, int first) {
  if (!c || (!c->mixed && !first)) return NULL;
  GLint unit = 0;
  gl.glGetIntegerv(ACTIVE_TEXTURE, &unit);
  unit -= TEXTURE0;
  return unit >= 0 && unit < UNITS ? &c->units[unit] : NULL;
}

static Samplers *samplers(_Atomic(Samplers *) *list, const Context *c, GLuint id, int add) {
  if (!c) return NULL;
  for (Samplers *s = atomic_load(list); s; s = s->next) {
    if (s->id == id && s->group == c->group) return s;
  }
  if (!add) return NULL;
  pthread_mutex_lock(&listing);
  Samplers *s = atomic_load(list);
  while (s && s->group) s = s->next;
  int fresh = !s;
  if (fresh) s = calloc(1, sizeof *s);
  if (s) {
    s->id = id;
    s->group = c->group;
  }
  if (s && fresh) {
    s->next = atomic_load(list);
    atomic_store(list, s);
  }
  pthread_mutex_unlock(&listing);
  return s;
}

static void add_sampler(Samplers *s, const char *name, size_t n, GLint location) {
  if (s->count == SAMPLERS) return;
  char *copy = strndup(name, n);
  if (!copy) return;
  free(s->name[s->count]);
  s->name[s->count] = copy;
  s->location[s->count++] = location;
}

static void failed(Context *c, GLenum error) {
  atomic_store(&used, 1);
  if (c && !c->error) c->error = error;
}

static GLenum x_glGetError(void) {
  Context *c = atomic_load(&used) ? context() : NULL;
  if (!c || !c->error) return gl.glGetError();
  GLenum error = c->error;
  c->error = 0;
  return error;
}

// ---------------------------------------------------------------- bindings
// The target the library knows, with the texture bound that the app bound to [target].
static GLenum aim(GLenum target) {
  if (!atomic_load(&used) || (target != T2D && target != EXTERNAL)) return target == EXTERNAL ? T2D : target;
  Unit *u = active(context(), 0);
  if (u && u->known) {
    GLuint want = target == EXTERNAL ? u->external : u->plain;
    if (u->bound != want) gl.glBindTexture(T2D, u->bound = want);
  }
  return T2D;
}

// For a draw: each unit has the texture its program samples there.
static void settle(void) {
  if (!atomic_load(&used)) return;
  Context *c = context();
  if (!c || !c->mixed) return;
  GLint program = 0, unit = 0, active = 0;
  gl.glGetIntegerv(CURRENT_PROGRAM, &program);
  if (!program) return;
  Samplers *s = samplers(&programs, c, (GLuint)program, 0);
  uint32_t external = 0;
  for (int i = 0; s && i < s->count; i++) {
    gl.glGetUniformiv((GLuint)program, s->location[i], &unit);
    if (unit >= 0 && unit < UNITS) external |= 1u << unit;
  }
  for (int i = 0; i < UNITS; i++) {
    Unit *u = &c->units[i];
    if (!u->known) continue;
    GLuint want = external >> i & 1 ? u->external : u->plain;
    if (!want || want == u->bound) continue;
    if (!active) gl.glGetIntegerv(ACTIVE_TEXTURE, &active);
    gl.glActiveTexture(TEXTURE0 + (GLenum)i);
    gl.glBindTexture(T2D, u->bound = want);
  }
  if (active) gl.glActiveTexture((GLenum)active);
}

static void x_glBindTexture(GLenum target, GLuint texture) {
  if (target != EXTERNAL) {
    gl.glBindTexture(target, texture);
    if (target != T2D || !atomic_load(&used)) return;
    Unit *u = active(context(), 0);
    if (u && u->known) u->plain = u->bound = texture;
    return;
  }
  atomic_store(&used, 1);
  Context *c = context();
  Unit *u = active(c, 1);
  if (u && !u->known) {
    GLint plain = 0;
    gl.glGetIntegerv(BINDING_2D, &plain);
    u->plain = (GLuint)plain;
    u->known = 1;
    c->mixed = 1;
  }
  gl.glBindTexture(T2D, texture);
  if (u) u->external = u->bound = texture;
  if (!texture) return;
  GLint now = 0;
  gl.glGetTexParameteriv(T2D, MIN_FILTER, &now);
  if (now == NEAREST_MIPMAP_LINEAR) gl.glTexParameteri(T2D, MIN_FILTER, LINEAR);
  gl.glGetTexParameteriv(T2D, WRAP_S, &now);
  if (now == REPEAT) gl.glTexParameteri(T2D, WRAP_S, CLAMP_TO_EDGE);
  gl.glGetTexParameteriv(T2D, WRAP_T, &now);
  if (now == REPEAT) gl.glTexParameteri(T2D, WRAP_T, CLAMP_TO_EDGE);
}

static void x_glDeleteTextures(GLsizei n, const GLuint *textures) {
  Context *c = atomic_load(&used) && textures ? context() : NULL;
  gl.glDeleteTextures(n, textures);
  for (int i = 0; c && c->mixed && i < UNITS; i++) {
    Unit *u = &c->units[i];
    for (GLsizei t = 0; u->known && t < n; t++) {
      if (u->plain == textures[t]) u->plain = 0;
      if (u->external == textures[t]) u->external = 0;
      if (u->bound == textures[t]) u->bound = 0;
    }
  }
}

// The calls that only need the target's texture bound, or a draw's. The library's function is found at its first call.
#define REAL(name, params) typedef void (*Real) params; static Real real; if (!real && !(real = (Real)gles_library_function(#name))) return
#define TEXTURE_CALL(name, params, ...) \
  static void x_##name params { REAL(name, params); target = aim(target); real(__VA_ARGS__); }
#define DRAW_CALL(name, params, ...) \
  static void x_##name params { REAL(name, params); settle(); real(__VA_ARGS__); }

TEXTURE_CALL(glTexParameterf, (GLenum target, GLenum name, float v), target, name, v)
TEXTURE_CALL(glTexParameterfv, (GLenum target, GLenum name, const float *v), target, name, v)
TEXTURE_CALL(glTexParameteri, (GLenum target, GLenum name, GLint v), target, name, v)
TEXTURE_CALL(glTexParameteriv, (GLenum target, GLenum name, const GLint *v), target, name, v)
TEXTURE_CALL(glTexParameterIiv, (GLenum target, GLenum name, const GLint *v), target, name, v)
TEXTURE_CALL(glTexParameterIuiv, (GLenum target, GLenum name, const GLuint *v), target, name, v)
TEXTURE_CALL(glGetTexParameterfv, (GLenum target, GLenum name, float *v), target, name, v)
TEXTURE_CALL(glGetTexLevelParameteriv, (GLenum target, GLint level, GLenum name, GLint *v), target, level, name, v)
TEXTURE_CALL(glGetTexLevelParameterfv, (GLenum target, GLint level, GLenum name, float *v), target, level, name, v)
TEXTURE_CALL(glGetTexLevelParameterivANGLE, (GLenum target, GLint level, GLenum name, GLint *v), target, level, name, v)
TEXTURE_CALL(glGetTexLevelParameterfvANGLE, (GLenum target, GLint level, GLenum name, float *v), target, level, name, v)
TEXTURE_CALL(glGetTexParameterIiv, (GLenum target, GLenum name, GLint *v), target, name, v)
TEXTURE_CALL(glGetTexParameterIuiv, (GLenum target, GLenum name, GLuint *v), target, name, v)
TEXTURE_CALL(glTexImage2D, (GLenum target, GLint level, GLint internal, GLsizei w, GLsizei h, GLint border, GLenum format, GLenum type, const void *p),
             target, level, internal, w, h, border, format, type, p)
TEXTURE_CALL(glTexSubImage2D, (GLenum target, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLenum type, const void *p),
             target, level, x, y, w, h, format, type, p)
TEXTURE_CALL(glCompressedTexImage2D, (GLenum target, GLint level, GLenum internal, GLsizei w, GLsizei h, GLint border, GLsizei size, const void *p),
             target, level, internal, w, h, border, size, p)
TEXTURE_CALL(glCompressedTexSubImage2D, (GLenum target, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLsizei size, const void *p),
             target, level, x, y, w, h, format, size, p)
TEXTURE_CALL(glCopyTexImage2D, (GLenum target, GLint level, GLenum internal, GLint x, GLint y, GLsizei w, GLsizei h, GLint border),
             target, level, internal, x, y, w, h, border)
TEXTURE_CALL(glCopyTexSubImage2D, (GLenum target, GLint level, GLint tx, GLint ty, GLint x, GLint y, GLsizei w, GLsizei h),
             target, level, tx, ty, x, y, w, h)
TEXTURE_CALL(glTexStorage2D, (GLenum target, GLsizei levels, GLenum internal, GLsizei w, GLsizei h), target, levels, internal, w, h)
TEXTURE_CALL(glTexStorage2DEXT, (GLenum target, GLsizei levels, GLenum internal, GLsizei w, GLsizei h), target, levels, internal, w, h)
TEXTURE_CALL(glGenerateMipmap, (GLenum target), target)

DRAW_CALL(glDrawArrays, (GLenum mode, GLint first, GLsizei n), mode, first, n)
DRAW_CALL(glDrawElements, (GLenum mode, GLsizei n, GLenum type, const void *i), mode, n, type, i)
DRAW_CALL(glDrawRangeElements, (GLenum mode, GLuint from, GLuint to, GLsizei n, GLenum type, const void *i), mode, from, to, n, type, i)
DRAW_CALL(glDrawArraysInstanced, (GLenum mode, GLint first, GLsizei n, GLsizei many), mode, first, n, many)
DRAW_CALL(glDrawArraysInstancedEXT, (GLenum mode, GLint first, GLsizei n, GLsizei many), mode, first, n, many)
DRAW_CALL(glDrawArraysInstancedANGLE, (GLenum mode, GLint first, GLsizei n, GLsizei many), mode, first, n, many)
DRAW_CALL(glDrawElementsInstanced, (GLenum mode, GLsizei n, GLenum type, const void *i, GLsizei many), mode, n, type, i, many)
DRAW_CALL(glDrawElementsInstancedEXT, (GLenum mode, GLsizei n, GLenum type, const void *i, GLsizei many), mode, n, type, i, many)
DRAW_CALL(glDrawElementsInstancedANGLE, (GLenum mode, GLsizei n, GLenum type, const void *i, GLsizei many), mode, n, type, i, many)
DRAW_CALL(glDrawElementsBaseVertex, (GLenum mode, GLsizei n, GLenum type, const void *i, GLint base), mode, n, type, i, base)
DRAW_CALL(glDrawRangeElementsBaseVertex, (GLenum mode, GLuint from, GLuint to, GLsizei n, GLenum type, const void *i, GLint base),
          mode, from, to, n, type, i, base)
DRAW_CALL(glDrawElementsInstancedBaseVertex, (GLenum mode, GLsizei n, GLenum type, const void *i, GLsizei many, GLint base), mode, n, type, i, many, base)
DRAW_CALL(glDrawArraysIndirect, (GLenum mode, const void *i), mode, i)
DRAW_CALL(glDrawElementsIndirect, (GLenum mode, GLenum type, const void *i), mode, type, i)
DRAW_CALL(glMultiDrawArraysANGLE, (GLenum mode, const GLint *first, const GLsizei *n, GLsizei draws), mode, first, n, draws)
DRAW_CALL(glMultiDrawArraysInstancedANGLE, (GLenum mode, const GLint *first, const GLsizei *n, const GLsizei *many, GLsizei draws),
          mode, first, n, many, draws)
DRAW_CALL(glMultiDrawElementsANGLE, (GLenum mode, const GLsizei *n, GLenum type, const void *const *i, GLsizei draws), mode, n, type, i, draws)
DRAW_CALL(glMultiDrawElementsInstancedANGLE, (GLenum mode, const GLsizei *n, GLenum type, const void *const *i, const GLsizei *many, GLsizei draws),
          mode, n, type, i, many, draws)
DRAW_CALL(glMultiDrawArraysIndirectEXT, (GLenum mode, const void *i, GLsizei draws, GLsizei stride), mode, i, draws, stride)
DRAW_CALL(glMultiDrawElementsIndirectEXT, (GLenum mode, GLenum type, const void *i, GLsizei draws, GLsizei stride), mode, type, i, draws, stride)
DRAW_CALL(glDispatchCompute, (GLuint x, GLuint y, GLuint z), x, y, z)
DRAW_CALL(glDispatchComputeIndirect, (intptr_t at), at)

static void x_glGetTexParameteriv(GLenum target, GLenum name, GLint *v) {
  if (target == EXTERNAL && name == REQUIRED_UNITS && v) *v = 1;
  else gl.glGetTexParameteriv(aim(target), name, v);
}

// ---------------------------------------------------------------- shaders and programs
static const char SAMPLER[] = "samplerExternalOES", EXTENSION[] = "GL_OES_EGL_image_external";

static int word(char c) { return c == '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }

static void replace(char *at, size_t n, const char *with) {
  size_t m = strlen(with);
  memcpy(at, with, m);
  memset(at + m, ' ', n - m);
}

static const char *find_word(const char *p, const char *text, const char *name) {
  size_t n = strlen(name);
  for (; (p = strstr(p, name)); p += n) {
    if ((p == text || !word(p[-1])) && !word(p[n])) return p;
  }
  return NULL;
}

// The word before [p], with only space between; "" when there is none.
static const char *word_before(const char *p, const char *text) {
  if (!*p) return p;
  while (p > text && strchr(" \t\r\n", p[-1])) p--;
  const char *end = p;
  while (p > text && word(p[-1])) p--;
  return p < end ? p : "";
}

static int is_word(const char *p, const char *name) {
  size_t n = strlen(name);
  return !strncmp(p, name, n) && !word(p[n]);
}

// `uniform [precision]` before a type.
static int uniform(const char *type, const char *text) {
  const char *before = word_before(type, text);
  return is_word(before, "uniform") || is_word(word_before(before, text), "uniform");
}

// The names of a declaration, from after its type to its semicolon.
static void declared(Samplers *s, const char *p) {
  while (*p && *p != ';' && *p != ')' && *p != '(') {
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r' || *p == ',') p++;
    const char *name = p;
    while (word(*p)) p++;
    if (p == name) return;
    add_sampler(s, name, (size_t)(p - name), -1);
    while (*p && *p != ',' && *p != ';' && *p != ')') p++;  // an array's size
  }
}

// Comments become spaces, so that what they say is not taken for code. One of a line goes on after a backslash.
static void blank_comments(char *p) {
  while ((p = strchr(p, '/'))) {
    char kind = p[1];
    if (kind != '/' && kind != '*') {
      p++;
      continue;
    }
    char *end = kind == '*' ? strstr(p + 2, "*/") : p + 2;
    if (!end) return;
    if (kind == '*') end += 2;
    else while (*end && (*end != '\n' || end[-1] == '\\')) end++;
    for (; p < end; p++) if (*p != '\n' && *p != '\r') *p = ' ';
  }
}

// Whether the compiler comes to the external sampler at [at] of [source], and not in a branch the preprocessor drops:
// with a type nobody knows there it fails.
static int reached(GLenum kind, char *source, char *at) {
  static const char nobodys[] = "samplerNobodys";
  char was[sizeof nobodys - 1];
  memcpy(was, at, sizeof was);
  memcpy(at, nobodys, sizeof was);
  GLint compiles = 0;
  GLuint trial = gl.glCreateShader(kind);
  gl.glShaderSource(trial, 1, (const char *const *)&source, NULL);
  gl.glCompileShader(trial);
  gl.glGetShaderiv(trial, COMPILE_STATUS, &compiles);
  gl.glDeleteShader(trial);
  memcpy(at, was, sizeof was);
  return !compiles;
}

// In place, and no line moves: a compiler's messages name the app's lines. Read from a copy without comments.
static void rewrite(GLenum kind, char *source, Samplers *s) {
  char *code = strdup(source);
  if (!code) return;
  blank_comments(code);
  int branches = 0;
  for (char *line = code; *line;) {
    size_t n = strcspn(line, "\r\n");
    char end = line[n];
    line[n] = 0;
    char *p = line + strspn(line, " \t");
    if (*p == '#') {
      p += 1 + strspn(p + 1, " \t");
      branches |= !strncmp(p, "if", 2);
      char *name = strstr(p, EXTENSION);
      if (name && is_word(p, "extension")) {
        for (size_t i = 0; i < n; i++) if (line[i] != ' ') source[line - code + (ptrdiff_t)i] = ' ';  // but a comment after it
        name = NULL;
      }
      // #ifdef and defined(): as where there is the extension. GL_ES is always defined.
      for (; name; name = strstr(name, EXTENSION)) {
        size_t m = sizeof EXTENSION - 1;
        while (word(name[m])) m++;
        replace(source + (name - code), m, "GL_ES");
        name += m;
      }
    }
    line[n] = end;
    line += n + (end != 0);
  }
  size_t n = sizeof SAMPLER - 1;
  for (const char *p = code; (p = find_word(p, code, SAMPLER)); p += n) replace(source + (p - code), n, "sampler2D");
  for (const char *p = code; s && (p = find_word(p, code, SAMPLER)); p += n) {
    const char *before = word_before(p, code);
    char macro[64];
    int named = is_word(word_before(before, code), "define") && sscanf(before, "%63[A-Za-z0-9_]", macro) == 1;
    if (!named && !uniform(p, code)) continue;
    if (branches && !reached(kind, source, source + (p - code))) continue;
    if (!named) declared(s, p + n);
    for (const char *type = code; named && (type = find_word(type, code, macro)); type += strlen(macro)) {
      if (uniform(type, code)) declared(s, type + strlen(macro));
    }
  }
  free(code);
}

static void x_glShaderSource(GLuint shader, GLsizei count, const char *const *strings, const GLint *lengths) {
  size_t size = 0;
  for (GLsizei i = 0; strings && i < count; i++) size += lengths && lengths[i] >= 0 ? (size_t)lengths[i] : strings[i] ? strlen(strings[i]) : 0;
  char *source = strings && count > 0 ? malloc(size + 1) : NULL;
  size_t at = 0;
  for (GLsizei i = 0; source && i < count; i++) {
    size_t n = lengths && lengths[i] >= 0 ? (size_t)lengths[i] : strings[i] ? strlen(strings[i]) : 0;
    memcpy(source + at, strings[i], n);
    at += n;
  }
  if (source) source[at] = 0;
  int external = source && (strstr(source, SAMPLER) || strstr(source, EXTENSION));
  if (external) atomic_store(&used, 1);
  // A shader's number may be one that had such a source.
  if (atomic_load(&used)) {
    Samplers *s = samplers(&shaders, context(), shader, external);
    if (s) s->count = 0;
    GLint kind = 0;  // none for a number that is no shader's
    if (external) gl.glGetShaderiv(shader, SHADER_TYPE, &kind);
    if (external) rewrite((GLenum)kind, source, kind ? s : NULL);
  }
  if (external) gl.glShaderSource(shader, 1, (const char *const *)&source, NULL);
  else gl.glShaderSource(shader, count, strings, lengths);
  free(source);
}

static void x_glLinkProgram(GLuint program) {
  gl.glLinkProgram(program);
  if (!atomic_load(&used)) return;
  Context *c = context();
  GLuint attached[8];
  GLsizei n = 0;
  gl.glGetAttachedShaders(program, 8, &n, attached);
  int external = 0;
  for (GLsizei i = 0; i < n; i++) {
    Samplers *s = samplers(&shaders, c, attached[i], 0);
    external |= s && s->count;
  }
  Samplers *p = samplers(&programs, c, program, external);
  if (!p) return;
  p->count = 0;
  GLint linked = 0;
  if (external) gl.glGetProgramiv(program, LINK_STATUS, &linked);
  for (GLsizei i = 0; linked && i < n; i++) {
    Samplers *s = samplers(&shaders, c, attached[i], 0);
    for (int j = 0; s && j < s->count; j++) {
      char element[256];
      GLint location = gl.glGetUniformLocation(program, s->name[j]);
      for (int k = 1; location >= 0; k++) {
        add_sampler(p, s->name[j], strlen(s->name[j]), location);
        snprintf(element, sizeof element, "%s[%d]", s->name[j], k);
        location = gl.glGetUniformLocation(program, element);
      }
    }
  }
}

// Nothing says which of a binary's samplers are external: none is, whatever the program was before.
static void x_glProgramBinary(GLuint program, GLenum format, const void *binary, GLsizei length) {
  REAL(glProgramBinary, (GLuint, GLenum, const void *, GLsizei));
  real(program, format, binary, length);
  Samplers *s = atomic_load(&used) ? samplers(&programs, context(), program, 0) : NULL;
  if (s) s->count = 0;
}

static void x_glGetActiveUniform(GLuint program, GLuint index, GLsizei size, GLsizei *length, GLint *count, GLenum *type, char *name) {
  gl.glGetActiveUniform(program, index, size, length, count, type, name);
  if (!atomic_load(&used) || !type || *type != SAMPLER_2D || !name || size < 1) return;
  Samplers *s = samplers(&programs, context(), program, 0);
  for (int i = 0; s && i < s->count; i++) {
    size_t n = strlen(s->name[i]);
    if (!strncmp(name, s->name[i], n) && (!name[n] || name[n] == '[')) *type = SAMPLER_EXTERNAL;
  }
}

// ---------------------------------------------------------------- what the library says it has
static const char *const added[] = {"GL_OES_EGL_image", "GL_OES_EGL_image_external", "GL_OES_EGL_image_external_essl3"};
enum { ADDED = sizeof added / sizeof added[0] };

static int in_list(const char *list, const char *name) {
  size_t n = strlen(name);
  for (const char *p = list; p && (p = strstr(p, name)); p += n) {
    if ((p == list || p[-1] == ' ') && (!p[n] || p[n] == ' ')) return 1;
  }
  return 0;
}

// The names of ours that the library's own list lacks, in [out]; how many. Mesa has them all, ANGLE on Metal none.
static int lacks(const char *out[ADDED]) {
  const char *list = (const char *)gl.glGetString(EXTENSIONS);
  int n = 0;
  for (int i = 0; list && i < ADDED; i++) {
    if (!in_list(list, added[i])) out[n++] = added[i];
  }
  return n;
}

// The list with what is ours. A list lives as long as the context's own; there are as many as kinds of context.
static const char *longer(const char *list, const char *const *names, int count) {
  static struct { const char *from, *to; } known[16];
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;  // glGetString comes here without the library's lock
  if (!list) return NULL;
  pthread_mutex_lock(&lock);
  const char *found = NULL;
  for (int i = 0; !found && i < 16 && known[i].from; i++) {
    if (!strcmp(known[i].from, list)) found = known[i].to;
  }
  if (found) return pthread_mutex_unlock(&lock), found;
  size_t size = strlen(list) + 1;
  for (int i = 0; i < count; i++) size += strlen(names[i]) + 1;
  char *to = malloc(size + 1), *from = strdup(list);
  if (!to || !from) return pthread_mutex_unlock(&lock), free(to), free(from), list;
  strcpy(to, list);
  for (int i = 0; i < count; i++) {
    if (in_list(list, names[i])) continue;
    size_t n = strlen(to);
    snprintf(to + n, size + 1 - n, "%s%s", n && to[n - 1] != ' ' ? " " : "", names[i]);
  }
  for (int i = 0; i < 16; i++) {
    if (known[i].from) continue;
    known[i].to = to;
    known[i].from = from;
    break;
  }
  pthread_mutex_unlock(&lock);
  return to;
}

const unsigned char *externaltex_string(GLenum name, const unsigned char *s) {
  return name == EXTENSIONS ? (const unsigned char *)longer((const char *)s, added, ADDED) : s;
}
static const unsigned char *x_glGetString(GLenum name) { return externaltex_string(name, gl.glGetString(name)); }

static const unsigned char *x_glGetStringi(GLenum name, GLuint i) {
  static const unsigned char *(*real)(GLenum, GLuint);
  if (!real && !(real = (const unsigned char *(*)(GLenum, GLuint))gles_library_function("glGetStringi"))) return NULL;
  const char *more[ADDED];
  GLint n = 0;
  if (name == EXTENSIONS) gl.glGetIntegerv(NUM_EXTENSIONS, &n);
  return n > 0 && i >= (GLuint)n && i - (GLuint)n < (GLuint)lacks(more) ? (const unsigned char *)more[i - (GLuint)n] : real(name, i);
}

static void x_glGetIntegerv(GLenum name, GLint *v) {
  if (v && (name == BINDING_EXTERNAL || (name == BINDING_2D && atomic_load(&used)))) {
    Unit *u = active(context(), 0);
    if (u && u->known) *v = (GLint)(name == BINDING_2D ? u->plain : u->external);
    else if (name == BINDING_2D) gl.glGetIntegerv(name, v);
    else *v = 0;
    return;
  }
  gl.glGetIntegerv(name, v);
  const char *more[ADDED];
  if (name == NUM_EXTENSIONS && v && *v > 0) *v += lacks(more);
}

// ---------------------------------------------------------------- contents
// The bound texture's new contents, leaving the context's state as it was. 0: not of this format.
static int upload(Context *c, const HwPixels *p, int again) {
  int es3 = c && c->version == 3, bytes = 4;
  GLint internal = 0x1908 /* RGBA */;
  GLenum format = 0x1908, type = 0x1401 /* UNSIGNED_BYTE */;
  switch (p->format) {
    case 1: case 2:
      if (p->bgra) internal = (GLint)(format = 0x80E1 /* BGRA_EXT */);
      break;
    case 3: internal = (GLint)(format = 0x1907 /* RGB */), bytes = 3; break;
    case 4: internal = (GLint)(format = 0x1907), type = 0x8363 /* UNSIGNED_SHORT_5_6_5 */, bytes = 2; break;
    case 0x16: internal = 0x881A /* RGBA16F */, type = 0x140B /* HALF_FLOAT */, bytes = 8; break;
    case 0x2b: internal = 0x8059 /* RGB10_A2 */, type = 0x8368 /* UNSIGNED_INT_2_10_10_10_REV */; break;
    case 0x38: internal = 0x8229 /* R8 */, format = 0x1903 /* RED */, bytes = 1; break;
    default: bytes = 0;
  }
  if (!bytes || (!es3 && p->format > 4)) {
    static int said;
    if (!said) fprintf(stderr, "[apksim] a hardware buffer of format 0x%x is not a texture here\n", p->format);
    said = 1;
    return 0;
  }
  static const GLenum state[] = {UNPACK_ALIGNMENT, UNPACK_ROW_LENGTH, UNPACK_SKIP_ROWS, UNPACK_SKIP_PIXELS};
  GLint was[4] = {4, 0, 0, 0}, want[4] = {bytes >= 4 ? 4 : bytes == 2 ? 2 : 1, 0, 0, 0}, buffer = 0;
  int n = es3 ? 4 : 1;
  for (int i = 0; i < n; i++) {
    gl.glGetIntegerv(state[i], &was[i]);
    if (was[i] != want[i]) gl.glPixelStorei(state[i], want[i]);
  }
  if (es3) gl.glGetIntegerv(PIXEL_UNPACK_BUFFER_BINDING, &buffer);
  if (buffer) gl.glBindBuffer(PIXEL_UNPACK_BUFFER, 0);
  if (again) gl.glTexSubImage2D(T2D, 0, 0, 0, p->width, p->height, format, type, p->pixels);
  else gl.glTexImage2D(T2D, 0, internal, p->width, p->height, 0, format, type, p->pixels);
  if (es3 && !again) gl.glTexParameteri(T2D, SWIZZLE_A, p->format == 2 ? 1 /* ONE: RGBX */ : 0x1906 /* ALPHA */);
  if (buffer) gl.glBindBuffer(PIXEL_UNPACK_BUFFER, (GLuint)buffer);
  for (int i = 0; i < n; i++) {
    if (was[i] != want[i]) gl.glPixelStorei(state[i], was[i]);
  }
  return 1;
}

// SurfaceTexture.updateTexImage, on the thread that has the context (dev.apksim.video.GraphicFrame).
JNIEXPORT void JNICALL Java_dev_apksim_video_GraphicFrame_upload(JNIEnv *env, jclass cls, jint texture, jobject pixels, jint w, jint h,
                                                                 jint format, jboolean bgra, jboolean again) {
  HwPixels p = {(*env)->GetDirectBufferAddress(env, pixels), w, h, format, bgra};
  if (!gles_current() || !p.pixels) return;
  gles_lock();
  if (load()) {
    x_glBindTexture(EXTERNAL, (GLuint)texture);
    upload(context(), &p, again);
  }
  gles_unlock();
}

JNIEXPORT void JNICALL Java_dev_apksim_video_GraphicFrame_bind(JNIEnv *env, jclass cls, jint texture) {
  if (!gles_current()) return;
  gles_lock();
  if (load()) x_glBindTexture(EXTERNAL, (GLuint)texture);
  gles_unlock();
}

JNIEXPORT void JNICALL Java_dev_apksim_video_GraphicFrame_delete(JNIEnv *env, jclass cls, jint texture) {
  if (!gles_current()) return;
  gles_lock();
  if (load()) x_glDeleteTextures(1, (GLuint *)&texture);
  gles_unlock();
}

// ---------------------------------------------------------------- EGLImages
// Of an AHardwareBuffer ours, which holds the buffer; of a texture the library's own.
typedef struct Image {
  struct Image *next;
  HwBuffer *buffer;
} Image;
static Image *images;
static pthread_mutex_t images_lock = PTHREAD_MUTEX_INITIALIZER;
enum { NATIVE_BUFFER = 0x3140, BAD_PARAMETER = 0x300C };

// Where the list has [image], under its lock; NULL: it is not ours.
static Image **listed(void *image) {
  Image **i = &images;
  while (*i && *i != image) i = &(*i)->next;
  return *i ? i : NULL;
}

static void *create_image(HwBuffer *buffer) {
  HwPixels p;
  nativegl_error(0);
  if (!hwbuffer_pixels(buffer, &p)) return nativegl_error(BAD_PARAMETER), NULL;
  hwbuffer_pixels_done(buffer);
  Image *i = calloc(1, sizeof *i);
  if (!i) return NULL;
  hwbuffer_acquire(buffer);
  i->buffer = buffer;
  pthread_mutex_lock(&images_lock);
  i->next = images;
  images = i;
  pthread_mutex_unlock(&images_lock);
  return i;
}

#define LIBRARY(name, type) ((type)gles_library_function(name))
static void *e_create_image_khr(void *display, void *context, GLenum target, void *buffer, const GLint *attributes) {
  if (target == NATIVE_BUFFER) return create_image(buffer);
  nativegl_error(0);
  void *(*real)(void *, void *, GLenum, void *, const GLint *) = LIBRARY("eglCreateImageKHR", void *(*)(void *, void *, GLenum, void *, const GLint *));
  if (!real) return NULL;
  gles_lock();
  void *image = real(display, context, target, buffer, attributes);
  gles_unlock();
  return image;
}

static void *e_create_image(void *display, void *context, GLenum target, void *buffer, const intptr_t *attributes) {
  if (target == NATIVE_BUFFER) return create_image(buffer);
  nativegl_error(0);
  void *(*real)(void *, void *, GLenum, void *, const intptr_t *) = LIBRARY("eglCreateImage", void *(*)(void *, void *, GLenum, void *, const intptr_t *));
  if (!real) return NULL;
  gles_lock();
  void *image = real(display, context, target, buffer, attributes);
  gles_unlock();
  return image;
}

static unsigned e_destroy_image(void *display, void *image) {
  nativegl_error(0);
  pthread_mutex_lock(&images_lock);
  Image **i = listed(image), *ours = i ? *i : NULL;
  if (ours) *i = ours->next;
  pthread_mutex_unlock(&images_lock);
  if (ours) {
    hwbuffer_release(ours->buffer);
    free(ours);
    return 1;
  }
  unsigned (*real)(void *, void *) = LIBRARY("eglDestroyImageKHR", unsigned (*)(void *, void *));
  if (!real) return 0;
  gles_lock();
  unsigned r = real(display, image);
  gles_unlock();
  return r;
}

static void *e_native_client_buffer(HwBuffer *buffer) {
  nativegl_error(buffer ? 0 : BAD_PARAMETER);
  return buffer;
}

// Strips EGL_ANGLE_platform_angle* client extensions for the experimental Android WebView provider so Chromium opens
// ANGLE as an ordinary EGL display rather than requesting nested ANGLE platform attributes.
static const char *without_platform_angle(const char *s) {
  static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
  static const char *cached_in;
  static char *cached_out;
  if (!s || !strstr(s, "EGL_ANGLE_platform_angle")) return s;
  pthread_mutex_lock(&mu);
  if (s == cached_in && cached_out) {
    const char *r = cached_out;
    pthread_mutex_unlock(&mu);
    return r;
  }
  char *buf = malloc(strlen(s) + 1);
  if (!buf) {
    pthread_mutex_unlock(&mu);
    return s;
  }
  char *dst = buf;
  for (const char *p = s; *p;) {
    while (*p == ' ') p++;
    if (!*p) break;
    const char *end = p;
    while (*end && *end != ' ') end++;
    size_t len = (size_t)(end - p);
    if (len < 24 || strncmp(p, "EGL_ANGLE_platform_angle", 24)) {
      if (dst != buf) *dst++ = ' ';
      memcpy(dst, p, len);
      dst += len;
    }
    p = end;
  }
  *dst = 0;
  free(cached_out);
  cached_in = s;
  cached_out = buf;
  pthread_mutex_unlock(&mu);
  return buf;
}

static const char *e_query_string(void *display, GLint name) {
  static const char *const ours[] = {"EGL_KHR_image_base", "EGL_ANDROID_image_native_buffer", "EGL_ANDROID_get_native_client_buffer"};
  const char *(*real)(void *, GLint) = LIBRARY("eglQueryString", const char *(*)(void *, GLint));
  nativegl_error(0);
  if (!real) return NULL;
  gles_lock();
  const char *s = real(display, name);
  if (display && name == 0x3055 /* EGL_EXTENSIONS */) s = longer(s, ours, 3);
  else if (native_webview_provider && !display && name == 0x3055 /* EGL_EXTENSIONS */) s = without_platform_angle(s);
  gles_unlock();
  return s;
}

static void x_glEGLImageTargetTexture2DOES(GLenum target, void *image) {
  GLenum real_target = aim(target);
  // Held for the upload: an eglDestroyImage on another thread lets go of the buffer, and maybe its memory, after it.
  pthread_mutex_lock(&images_lock);
  Image **i = listed(image);
  if (!i) {
    pthread_mutex_unlock(&images_lock);
    REAL(glEGLImageTargetTexture2DOES, (GLenum, void *));
    real(real_target, image);
    return;
  }
  Context *c = context();
  HwBuffer *b = (*i)->buffer;
  HwPixels p;
  if (target != T2D && target != EXTERNAL) {
    failed(c, INVALID_ENUM);
  } else if (hwbuffer_pixels(b, &p)) {
    if (!upload(c, &p, 0)) failed(c, INVALID_OPERATION);
    hwbuffer_pixels_done(b);
  }
  pthread_mutex_unlock(&images_lock);
}

static void *x_eglCreateContext(void *display, void *config, void *share, const GLint *attributes) {
  static void *(*real)(void *, void *, void *, const GLint *);
  if (!real && !(real = LIBRARY("eglCreateContext", void *(*)(void *, void *, void *, const GLint *)))) return NULL;
  return externaltex_context(real(display, config, share, attributes), share);
}

static unsigned x_eglDestroyContext(void *display, void *egl) {
  static unsigned (*real)(void *, void *);
  if (!real && !(real = LIBRARY("eglDestroyContext", unsigned (*)(void *, void *)))) return 0;
  if (egl) forget_context(egl);
  return real(display, egl);
}

void *externaltex_display_end(void) {
  forget_context(NULL);
  pthread_mutex_lock(&images_lock);
  Image *all = images;
  images = NULL;
  pthread_mutex_unlock(&images_lock);
  return all;
}

void externaltex_images_free(void *all) {
  for (Image *i = all, *next; i; i = next) {
    next = i->next;
    hwbuffer_release(i->buffer);
    free(i);
  }
}

// ---------------------------------------------------------------- lookup
void *externaltex_function(const char *name) {
  static const struct { const char *name; void *fn; } table[] = {
#define X(name) {#name, (void *)x_##name}
      X(glBindTexture), X(glDeleteTextures), X(glTexParameterf), X(glTexParameterfv), X(glTexParameteri),
      X(glTexParameteriv), X(glTexParameterIiv), X(glTexParameterIuiv), X(glGetTexParameterfv), X(glGetTexParameteriv),
      X(glGetTexLevelParameteriv), X(glGetTexLevelParameterfv), X(glGetTexLevelParameterivANGLE),
      X(glGetTexLevelParameterfvANGLE), X(glGetTexParameterIiv), X(glGetTexParameterIuiv), X(glTexImage2D),
      X(glTexSubImage2D), X(glCompressedTexImage2D), X(glCompressedTexSubImage2D), X(glCopyTexImage2D),
      X(glCopyTexSubImage2D), X(glTexStorage2D), X(glTexStorage2DEXT), X(glGenerateMipmap), X(glDrawArrays),
      X(glDrawElements), X(glDrawRangeElements), X(glDrawArraysInstanced), X(glDrawArraysInstancedEXT),
      X(glDrawElementsInstanced), X(glDrawElementsInstancedEXT), X(glDrawElementsBaseVertex),
      X(glDrawElementsInstancedBaseVertex), X(glDrawArraysIndirect), X(glDrawElementsIndirect),
      X(glDrawArraysInstancedANGLE), X(glDrawElementsInstancedANGLE), X(glDrawRangeElementsBaseVertex),
      X(glMultiDrawArraysANGLE), X(glMultiDrawArraysInstancedANGLE), X(glMultiDrawElementsANGLE),
      X(glMultiDrawElementsInstancedANGLE), X(glMultiDrawArraysIndirectEXT), X(glMultiDrawElementsIndirectEXT),
      X(glDispatchCompute), X(glDispatchComputeIndirect), X(glShaderSource), X(glLinkProgram), X(glProgramBinary),
      X(glGetActiveUniform), X(glGetString), X(glGetStringi), X(glGetIntegerv), X(glEGLImageTargetTexture2DOES),
      X(eglCreateContext), X(eglDestroyContext), X(glGetError),
      {"glProgramBinaryOES", (void *)x_glProgramBinary},
#undef X
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name, table[i].name)) return load() && gles_library_function(name) ? table[i].fn : NULL;
  }
  return NULL;
}

void *externaltex_egl(const char *name) {
  static const struct { const char *name; void *fn; } table[] = {
      {"eglCreateImageKHR", (void *)e_create_image_khr}, {"eglCreateImage", (void *)e_create_image},
      {"eglDestroyImageKHR", (void *)e_destroy_image}, {"eglDestroyImage", (void *)e_destroy_image},
      {"eglGetNativeClientBufferANDROID", (void *)e_native_client_buffer}, {"eglQueryString", (void *)e_query_string},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name, table[i].name)) return table[i].fn;
  }
  return NULL;
}
