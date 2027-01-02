#include "KernelLanguage.h"
#include <ctype.h>
#include <math.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Numbers are in all four lanes, so that "vector * number" needs no case of its own. Whole numbers and truths are floats, too.
enum { SLOTS = 256, SHARED = 512, SHAPES = 64, PARTS = 256, SHAPED = 32, HELD = 16384, NODES = 1 << 16, FUNCTIONS = 256, CONSTANTS = 256, DEEP = 120, CALLS = 16, STEPS = 1 << 20 };
typedef enum {
  N_CONST, N_LOCAL, N_SWIZZLE, N_INDEX, N_NEG, N_NOT, N_ADD, N_SUB, N_MUL, N_DIV, N_IDIV, N_LT, N_LE, N_GT, N_GE, N_EQ, N_NE, N_AND, N_OR, N_XOR, N_PICK,
  N_SET, N_BUILD, N_BUILTIN, N_CALL, N_INT, N_BOOL,
  N_MOD, N_BITAND, N_BITOR, N_BITXOR, N_LEFT, N_RIGHT, N_FLIP, N_BOTH, N_ELEMENT, N_COLUMN, N_PART, N_MATVEC, N_VECMAT, N_EACH, N_TURNED,  // of shaders only
  N_BLOCK, N_IF, N_LOOP, N_RETURN, N_BREAK, N_CONTINUE, N_NOP, N_DISCARD  // statements
} Kind;
typedef struct {
  uint8_t kind, type, extra, count, after;  // after: a ++ that gives the old value
  uint8_t lanes[4];
  bool shared;  // the slot is one that all functions see
  bool loose;   // a part of a value that has no place
  uint16_t slot;  // of a part: from where that begins which it is of; of an element: how many there are
  uint16_t wide, deep;  // the slots that the value takes; how many nodes are below one another
  int a, b, c, d;  // nodes; lists go on in `next`
  int next;
  F4 value;
} Node;
typedef struct {
  ApxKernelInfo info;
  char name[64];
  uint32_t out;  // which parameters give something back
  int body, slots, calls;
  bool kernel;
} Function;
typedef struct { char name[64]; uint8_t type; uint16_t slot; bool fixed, shared, only; F4 value; } Name;  // only: to be read
// The types that a shader makes, from SHAPED on: a structure, or so many (`count`) of one type.
typedef struct { char name[64]; uint8_t type; uint16_t slot; } Part;
typedef struct { char name[64]; uint8_t of; uint16_t count, wide; int first, parts; } Shape;
struct ApxKernels {
  Node *nodes;
  int n, space, functions, names;
  Function *f;
  F4 *start;  // of a shader: what its shared slots hold before main()
  int shared, given, main, shapes, parts;
  Shape shape[SHAPES];
  Part part[PARTS];
};

// ---- What the language has ----
typedef enum {
  B_RADIANS, B_DEGREES, B_SIN, B_COS, B_TAN, B_ASIN, B_ACOS, B_ATAN, B_POW, B_EXP, B_LOG, B_EXP2, B_LOG2, B_SQRT, B_INVERSESQRT, B_ABS, B_SIGN, B_FLOOR, B_CEIL,
  B_FRACT, B_MOD, B_MIN, B_MAX, B_CLAMP, B_MIX, B_STEP, B_SMOOTHSTEP, B_LENGTH, B_DISTANCE, B_DOT, B_CROSS, B_NORMALIZE, B_FACEFORWARD, B_REFLECT,
  B_LESS, B_LESSEQ, B_GREATER, B_GREATEREQ, B_EQUAL, B_NOTEQUAL, B_ANY, B_ALL, B_NOT, B_COMPARE, B_COSSIN, B_SINCOS, B_PREMULTIPLY, B_UNPREMULTIPLY,
  B_LINEAR, B_ENCODED, B_REFRACT, B_DEST, B_SAMPLE, B_COORD, B_TRANSFORM, B_EXTENT, B_ORIGIN, B_SIZE
} Builtin;
// gives: 'g' as wide as the widest argument, or its lanes. takes: 'g', 's' a sampler, or lanes.
static const struct { const char *name; Builtin is; char gives; const char *takes; } kBuiltins[] = {
    {"radians", B_RADIANS, 'g', "g"}, {"degrees", B_DEGREES, 'g', "g"}, {"sin", B_SIN, 'g', "g"}, {"cos", B_COS, 'g', "g"}, {"tan", B_TAN, 'g', "g"},
    {"sin_", B_SIN, 'g', "g"}, {"cos_", B_COS, 'g', "g"}, {"tan_", B_TAN, 'g', "g"}, {"asin", B_ASIN, 'g', "g"}, {"acos", B_ACOS, 'g', "g"},
    {"atan", B_ATAN, 'g', "g"}, {"atan", B_ATAN, 'g', "gg"}, {"pow", B_POW, 'g', "gg"}, {"exp", B_EXP, 'g', "g"}, {"log", B_LOG, 'g', "g"},
    {"exp2", B_EXP2, 'g', "g"}, {"log2", B_LOG2, 'g', "g"}, {"sqrt", B_SQRT, 'g', "g"}, {"inversesqrt", B_INVERSESQRT, 'g', "g"}, {"abs", B_ABS, 'g', "g"},
    {"sign", B_SIGN, 'g', "g"}, {"floor", B_FLOOR, 'g', "g"}, {"ceil", B_CEIL, 'g', "g"}, {"fract", B_FRACT, 'g', "g"}, {"mod", B_MOD, 'g', "gg"},
    {"min", B_MIN, 'g', "gg"}, {"max", B_MAX, 'g', "gg"}, {"clamp", B_CLAMP, 'g', "ggg"}, {"mix", B_MIX, 'g', "ggg"}, {"step", B_STEP, 'g', "gg"},
    {"smoothstep", B_SMOOTHSTEP, 'g', "ggg"}, {"length", B_LENGTH, '1', "g"}, {"distance", B_DISTANCE, '1', "gg"}, {"dot", B_DOT, '1', "gg"},
    {"cross", B_CROSS, '3', "33"}, {"normalize", B_NORMALIZE, 'g', "g"}, {"faceforward", B_FACEFORWARD, 'g', "ggg"}, {"reflect", B_REFLECT, 'g', "gg"},
    {"lessThan", B_LESS, 'g', "gg"}, {"lessThanEqual", B_LESSEQ, 'g', "gg"}, {"greaterThan", B_GREATER, 'g', "gg"}, {"greaterThanEqual", B_GREATEREQ, 'g', "gg"},
    {"equal", B_EQUAL, 'g', "gg"}, {"notEqual", B_NOTEQUAL, 'g', "gg"}, {"any", B_ANY, 'b', "g"}, {"all", B_ALL, 'b', "g"}, {"not", B_NOT, 'g', "g"},
    {"compare", B_COMPARE, 'g', "ggg"}, {"cossin", B_COSSIN, '2', "1"}, {"cossin_", B_COSSIN, '2', "1"}, {"sincos", B_SINCOS, '2', "1"}, {"sincos_", B_SINCOS, '2', "1"},
    {"premultiply", B_PREMULTIPLY, '4', "4"}, {"unpremultiply", B_UNPREMULTIPLY, '4', "4"}, {"srgb_to_linear", B_LINEAR, 'g', "g"}, {"linear_to_srgb", B_ENCODED, 'g', "g"},
    {"refract", B_REFRACT, 'g', "gg1"}, {"texture2D", B_SAMPLE, '4', "s2"}, {"texture2D", B_SAMPLE, '4', "s21"}, {"texture", B_SAMPLE, '4', "s2"},
    {"destCoord", B_DEST, '2', ""}, {"sample", B_SAMPLE, '4', "s2"}, {"samplerCoord", B_COORD, '2', "s"}, {"samplerTransform", B_TRANSFORM, '2', "s2"},
    {"samplerExtent", B_EXTENT, '4', "s"}, {"samplerOrigin", B_ORIGIN, '2', "s"}, {"samplerSize", B_SIZE, '2', "s"}};
static bool whole_type(int type) { return type == K_INT || (type >= K_IVEC2 && type <= K_IVEC4); }
static int lanes(int type) { return type >= K_VEC2 && type <= K_VEC4 ? type : type >= K_IVEC2 && type <= K_IVEC4 ? type - K_IVEC2 + 2 : 1; }
static int laned(bool whole, int n) { return n == 1 ? whole ? K_INT : K_FLOAT : whole ? K_IVEC2 + n - 2 : n; }  // the types of vectors are their sizes
// A matrix takes as many slots as it has columns, one after the other.
static int width(int type) { return type >= K_MAT2 && type <= K_MAT4 ? type - K_MAT2 + 2 : 1; }
int apx_shader_slots(ApxKernelType type) { return width(type); }
static int wide(const ApxKernels *k, int type) { return type >= SHAPED ? k->shape[type - SHAPED].wide : width(type); }
static F4 cut(F4 v, int type) { return lanes(type) == 1 && type < SHAPED ? v.xxxx : v; }

// ---- Running ----
typedef struct { const ApxKernels *k; const ApxKernelWorld *world; float x, y; int steps, spent, flow, held; bool gone; F4 *shared, *given; } Run;
enum { GO, BROKE, CONTINUED, RETURNED };
#define EACH(f) (F4){f(a.x), f(a.y), f(a.z), f(a.w)}
#define EACH2(f) (F4){f(a.x, b.x), f(a.y, b.y), f(a.z, b.z), f(a.w, b.w)}
#define IF(test) (F4){(test(a.x, b.x)), (test(a.y, b.y)), (test(a.z, b.z)), (test(a.w, b.w))}
static inline float lt(float a, float b) { return a < b; }
static inline float le(float a, float b) { return a <= b; }
static inline float eq(float a, float b) { return a == b; }
static inline float ne(float a, float b) { return a != b; }
static inline float mod_(float a, float b) { return a - b * floorf(a / b); }
static inline float step_(float a, float b) { return b < a ? 0 : 1; }
static inline float sign_(float a) { return a > 0 ? 1 : a < 0 ? -1 : 0; }
static inline float to_linear(float v) { return v < 0 ? -to_linear(-v) : v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f); }
static inline float to_srgb(float v) { return v < 0 ? -to_srgb(-v) : v <= 0.0031308f ? v * 12.92f : 1.055f * powf(v, 1 / 2.4f) - 0.055f; }
static F4 vmin(F4 a, F4 b) { return EACH2(fminf); }
static F4 vmax(F4 a, F4 b) { return EACH2(fmaxf); }
static float dot(F4 a, F4 b, int n) {
  float s = 0;
  for (int i = 0; i < n; i++) s += a[i] * b[i];
  return s;
}
static F4 builtin(Run *r, const Node *n, const F4 *v) {
  F4 a = v[0], b = v[1], c = v[2];
  int w = n->count;  // lanes of the widest argument
  switch ((Builtin)n->extra) {
    case B_RADIANS: return a * (float)(M_PI / 180);
    case B_DEGREES: return a * (float)(180 / M_PI);
    case B_SIN: return EACH(sinf);
    case B_COS: return EACH(cosf);
    case B_TAN: return EACH(tanf);
    case B_ASIN: return EACH(asinf);
    case B_ACOS: return EACH(acosf);
    case B_ATAN: return n->after ? EACH2(atan2f) : EACH(atanf);
    case B_POW: return EACH2(powf);
    case B_EXP: return EACH(expf);
    case B_LOG: return EACH(logf);
    case B_EXP2: return EACH(exp2f);
    case B_LOG2: return EACH(log2f);
    case B_SQRT: return EACH(sqrtf);
    case B_INVERSESQRT: return 1 / EACH(sqrtf);
    case B_ABS: return EACH(fabsf);
    case B_SIGN: return EACH(sign_);
    case B_FLOOR: return EACH(floorf);
    case B_CEIL: return EACH(ceilf);
    case B_FRACT: return a - EACH(floorf);
    case B_MOD: return EACH2(mod_);
    case B_MIN: return vmin(a, b);
    case B_MAX: return vmax(a, b);
    case B_CLAMP: return vmin(vmax(a, b), c);
    case B_MIX: return a + (b - a) * c;
    case B_STEP: return EACH2(step_);
    case B_SMOOTHSTEP: { F4 t = vmin(vmax((c - a) / (b - a), (F4)0), (F4)1); return t * t * (3 - 2 * t); }
    case B_LENGTH: return (F4)sqrtf(dot(a, a, w));
    case B_DISTANCE: return (F4)sqrtf(dot(a - b, a - b, w));
    case B_DOT: return (F4)dot(a, b, w);
    case B_CROSS: return (F4){a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x, 0};
    case B_NORMALIZE: return a / sqrtf(dot(a, a, w));
    case B_FACEFORWARD: return dot(c, b, w) < 0 ? a : -a;
    case B_REFLECT: return a - 2 * dot(b, a, w) * b;
    case B_LESS: return IF(lt);
    case B_LESSEQ: return IF(le);
    case B_GREATER: { F4 t = a; a = b, b = t; return IF(lt); }
    case B_GREATEREQ: { F4 t = a; a = b, b = t; return IF(le); }
    case B_EQUAL: return IF(eq);
    case B_NOTEQUAL: return IF(ne);
    case B_ANY: for (int i = 0; i < w; i++) if (a[i] != 0) return (F4)1; return (F4)0;
    case B_ALL: for (int i = 0; i < w; i++) if (a[i] == 0) return (F4)0; return (F4)1;
    case B_NOT: b = (F4)0; return IF(eq);
    case B_COMPARE: return (F4){a.x < 0 ? b.x : c.x, a.y < 0 ? b.y : c.y, a.z < 0 ? b.z : c.z, a.w < 0 ? b.w : c.w};
    case B_COSSIN: return (F4){cosf(a.x), sinf(a.x), 0, 0};
    case B_SINCOS: return (F4){sinf(a.x), cosf(a.x), 0, 0};
    case B_PREMULTIPLY: return (F4){a.x * a.w, a.y * a.w, a.z * a.w, a.w};
    case B_UNPREMULTIPLY: return a.w > 0 ? (F4){a.x / a.w, a.y / a.w, a.z / a.w, a.w} : a;
    case B_LINEAR: return EACH(to_linear);
    case B_ENCODED: return EACH(to_srgb);
    case B_REFRACT: {
      float d = dot(b, a, w), k = 1 - c.x * c.x * (1 - d * d);
      return k < 0 ? (F4)0 : c.x * a - (c.x * d + sqrtf(k)) * b;
    }
    case B_DEST: return (F4){r->x, r->y, 0, 0};
    case B_SAMPLE: return r->world->sample(r->world->context, (int)a.x, b.x, b.y);
    case B_COORD: return r->world->place(r->world->context, (int)a.x, r->x, r->y);
    case B_TRANSFORM: return r->world->place(r->world->context, (int)a.x, b.x, b.y);
    case B_EXTENT: return r->world->extent(r->world->context, (int)a.x);
    case B_ORIGIN: return r->world->extent(r->world->context, (int)a.x).xyxy;
    case B_SIZE: return r->world->extent(r->world->context, (int)a.x).zwzw;
  }
  return (F4)0;
}
static void run(Run *r, int at, F4 *local);
static inline float divided(float a, float b) { return b != 0 ? truncf(a / b) : 0; }
static int whole(float v) { return v > -2147483000.f && v < 2147483000.f ? (int)v : 0; }
static F4 eval(Run *r, int at, F4 *local);
static void matrix(Run *r, int at, F4 *local, F4 *m);
static bool broad(const Node *n) { return n->wide > 1 || n->type >= SHAPED; }
// Room on the stack for so many slots; without it the shader comes to its end.
static bool hold(Run *r, int slots) {
  if ((r->held += slots) <= HELD) return true;
  r->steps = STEPS + 1;
  return false;
}
// Where the value of a node is; NULL for an element that is not there.
static F4 *place(Run *r, const Node *n, F4 *local) {
  if (n->kind == N_LOCAL) return (n->shared ? r->shared : local) + n->slot;
  F4 *from = place(r, r->k->nodes + n->a, local);
  if (!from || n->kind == N_PART) return from ? from + n->slot : NULL;
  int i = whole(eval(r, n->b, local).x);
  return i >= 0 && i < n->slot ? from + i * n->wide : NULL;
}
static void put(Run *r, const Node *to, const F4 *v, F4 *local) {
  bool some = to->kind == N_SWIZZLE || to->kind == N_INDEX;
  F4 *p = place(r, some ? r->k->nodes + to->a : to, local);
  if (!p) return;
  if (to->kind == N_SWIZZLE) for (int i = 0; i < to->count; i++) (*p)[to->lanes[i]] = (*v)[i];
  else if (some) {
    int i = whole(eval(r, to->b, local).x);
    if (i >= 0 && i < to->count) (*p)[i] = v->x;
  } else if (broad(to)) memmove(p, v, sizeof *v * to->wide);
  else *p = cut(*v, to->type);
}
// Calls a function; `v` gets its value.
static void call(Run *r, const Node *n, F4 *local, F4 *v) {
  const Node *all = r->k->nodes;
  const Function *f = r->k->f + n->extra;
  int room = f->slots + 1 + 24 * all[f->body].deep;  // also for how deep its nodes are in one another
  if (hold(r, room)) {
    F4 frame[f->slots + 1], *before = r->given;
    int k = 0, j = 0;
    for (int i = n->a; i >= 0; k += all[i].wide, i = all[i].next) {
      if (broad(all + i)) matrix(r, i, local, frame + k);
      else frame[k] = eval(r, i, local);
    }
    r->given = v;
    run(r, f->body, frame);
    r->given = before, r->flow = GO;
    k = 0;
    if (f->out)
      for (int i = n->a; i >= 0; k += all[i].wide, i = all[i].next, j++) if (f->out >> j & 1) put(r, all + i, frame + k, local);
  }
  r->held -= room;
}
static __attribute__((noinline)) void part(Run *r, const Node *n, F4 *local, F4 *m) {  // of a value that has no place
  const Node *from = r->k->nodes + n->a;
  if (hold(r, from->wide)) {
    F4 all[from->wide];
    matrix(r, n->a, local, all);
    int i = n->kind == N_PART ? 0 : whole(eval(r, n->b, local).x);
    if (n->kind == N_PART) memcpy(m, all + n->slot, sizeof *m * n->wide);
    else if (i >= 0 && i < n->slot) memcpy(m, all + i * n->wide, sizeof *m * n->wide);
  }
  r->held -= from->wide;
}
static bool alike(const ApxKernels *k, int type, const F4 *a, const F4 *b) {
  if (type >= SHAPED) {
    const Shape *s = k->shape + type - SHAPED;
    for (int i = 0; i < s->count; i++) if (!alike(k, s->of, a + i * wide(k, s->of), b + i * wide(k, s->of))) return false;
    for (int i = 0; i < s->parts; i++) { const Part *p = k->part + s->first + i; if (!alike(k, p->type, a + p->slot, b + p->slot)) return false; }
    return true;
  }
  int w = width(type), n = w > 1 ? w : lanes(type);
  for (int c = 0; c < w; c++) for (int i = 0; i < n; i++) if (!(a[c][i] == b[c][i])) return false;
  return true;
}
static __attribute__((noinline)) bool same(Run *r, const Node *n, F4 *local) {
  const Node *a = r->k->nodes + n->a;
  bool is = false;
  if (hold(r, 2 * a->wide)) {
    F4 x[a->wide], y[a->wide];
    matrix(r, n->a, local, x), matrix(r, n->b, local, y);
    is = alike(r->k, a->type, x, y);
  }
  r->held -= 2 * a->wide;
  return is;
}
static void matrix(Run *r, int at, F4 *local, F4 *m) {  // as many slots as its type has: a matrix its columns
  const Node *all = r->k->nodes, *n = all + at;
  int w = n->wide;
  F4 a[4], b[4];
  for (int i = 0; i < w; i++) m[i] = (F4)0;
  if ((r->steps += 1 + w / 8) > STEPS) return;
  switch ((Kind)n->kind) {
    case N_PART: case N_ELEMENT: case N_COLUMN:
      if (n->loose) { part(r, n, local, m); return; }
      __attribute__((fallthrough));  // as a variable
    case N_LOCAL: {
      const F4 *from = place(r, n, local);
      if (from) memcpy(m, from, sizeof *m * (size_t)w);
      return;
    }
    case N_BUILD:
      if (n->extra == 3) {  // of all its parts
        for (int i = n->a; i >= 0; m += all[i].wide, i = all[i].next)
          if (broad(all + i)) matrix(r, i, local, m);
          else *m = eval(r, i, local);
      } else if (n->extra == 1) {  // of one number: the diagonal
        a[0] = eval(r, n->a, local);
        for (int i = 0; i < w; i++) m[i][i] = a[0].x;
      } else if (n->extra == 2) {  // of another matrix
        int from = width(all[n->a].type);
        matrix(r, n->a, local, a);
        for (int i = 0; i < w; i++)
          for (int k = 0; k < w; k++) m[i][k] = i < from && k < from ? a[i][k] : i == k;
      } else {
        int have = 0;
        for (int i = n->a; i >= 0 && have < w * w; i = all[i].next) {
          a[0] = eval(r, i, local);
          for (int k = 0; k < lanes(all[i].type) && have < w * w; k++, have++) m[have / w][have % w] = a[0][k];
        }
      }
      return;
    case N_NEG:
      matrix(r, n->a, local, a);
      for (int i = 0; i < w; i++) m[i] = -a[i];
      return;
    case N_TURNED:
      matrix(r, n->a, local, a);
      for (int i = 0; i < w; i++) for (int k = 0; k < w; k++) m[i][k] = a[k][i];
      return;
    case N_ADD: case N_SUB: case N_MUL: case N_DIV: case N_EACH: {
      bool x = width(all[n->a].type) > 1, y = width(all[n->b].type) > 1;
      if (x) matrix(r, n->a, local, a);
      else a[0] = a[1] = a[2] = a[3] = eval(r, n->a, local);
      if (y) matrix(r, n->b, local, b);
      else b[0] = b[1] = b[2] = b[3] = eval(r, n->b, local);
      for (int i = 0; i < w; i++) {
        if (n->kind == N_MUL && x && y) for (int k = 0; k < w; k++) m[i] += a[k] * b[i][k];
        else m[i] = n->kind == N_ADD ? a[i] + b[i] : n->kind == N_SUB ? a[i] - b[i] : n->kind == N_DIV ? a[i] / b[i] : a[i] * b[i];
      }
      return;
    }
    case N_PICK: matrix(r, eval(r, n->a, local).x != 0 ? n->b : n->c, local, m); return;
    case N_SET: matrix(r, n->b, local, m), put(r, all + n->a, m, local); return;
    case N_CALL: call(r, n, local, m); return;
    case N_BOTH: eval(r, n->a, local), matrix(r, n->b, local, m); return;
    default: return;
  }
}
static F4 eval(Run *r, int at, F4 *local) {
  const Node *all = r->k->nodes, *n = all + at;
  if (++r->steps > STEPS) return (F4)0;
  F4 a, b, m[4];
  if (broad(n)) {  // for what it does, not for what it is
    if (hold(r, n->wide)) { F4 v[n->wide]; matrix(r, at, local, v), a = v[0]; } else a = (F4)0;
    r->held -= n->wide;
    return a;
  }
  switch ((Kind)n->kind) {
    case N_CONST: return n->value;
    case N_LOCAL: return (n->shared ? r->shared : local)[n->slot];
    case N_SWIZZLE:
      a = eval(r, n->a, local);
      return n->count == 1 ? (F4)a[n->lanes[0]] : (F4){a[n->lanes[0]], a[n->lanes[1]], a[n->lanes[2]], a[n->lanes[3]]};
    case N_INDEX: {
      a = eval(r, n->a, local);
      int i = (int)eval(r, n->b, local).x;
      return i >= 0 && i < n->count ? (F4)a[i] : (F4)0;
    }
    case N_NEG: return -eval(r, n->a, local);
    case N_NOT: return (F4)(float)(eval(r, n->a, local).x == 0);
    case N_ADD: a = eval(r, n->a, local); return a + eval(r, n->b, local);
    case N_SUB: a = eval(r, n->a, local); return a - eval(r, n->b, local);
    case N_MUL: a = eval(r, n->a, local); return a * eval(r, n->b, local);
    case N_DIV: a = eval(r, n->a, local); return a / eval(r, n->b, local);
    case N_IDIV: a = eval(r, n->a, local); b = eval(r, n->b, local); return (F4){divided(a.x, b.x), divided(a.y, b.y), divided(a.z, b.z), divided(a.w, b.w)};
    case N_LT: a = eval(r, n->a, local); return (F4)(float)(a.x < eval(r, n->b, local).x);
    case N_LE: a = eval(r, n->a, local); return (F4)(float)(a.x <= eval(r, n->b, local).x);
    case N_GT: a = eval(r, n->a, local); return (F4)(float)(a.x > eval(r, n->b, local).x);
    case N_GE: a = eval(r, n->a, local); return (F4)(float)(a.x >= eval(r, n->b, local).x);
    case N_EQ: case N_NE: {
      if (broad(all + n->a)) return (F4)(float)(same(r, n, local) == (n->kind == N_EQ));
      a = eval(r, n->a, local), b = eval(r, n->b, local);
      bool are = true;
      for (int i = 0; i < n->count; i++) are = are && a[i] == b[i];
      return (F4)(float)(are == (n->kind == N_EQ));
    }
    case N_AND: return (F4)(float)(eval(r, n->a, local).x != 0 && eval(r, n->b, local).x != 0);
    case N_OR: return (F4)(float)(eval(r, n->a, local).x != 0 || eval(r, n->b, local).x != 0);
    case N_XOR: a = eval(r, n->a, local); return (F4)(float)((a.x != 0) != (eval(r, n->b, local).x != 0));
    case N_PICK: return eval(r, eval(r, n->a, local).x != 0 ? n->b : n->c, local);
    case N_INT: a = eval(r, n->a, local); return EACH(truncf);
    case N_BOOL: return (F4)(float)(eval(r, n->a, local).x != 0);
    case N_SET: {
      b = eval(r, n->b, local);
      F4 old = n->after ? eval(r, n->a, local) : (F4)0;
      put(r, all + n->a, &b, local);
      return n->after ? old : b;
    }
    case N_BUILD: {
      F4 v = 0;
      int have = 0, want = lanes(n->type);
      for (int i = n->a; i >= 0 && have < want; i = all[i].next) {
        a = eval(r, i, local);
        for (int k = 0; k < lanes(all[i].type) && have < want; k++) v[have++] = a[k];
      }
      return have == 1 ? v.xxxx : v;
    }
    case N_BUILTIN: {
      F4 v[3] = {0};
      int k = 0;
      for (int i = n->a; i >= 0 && k < 3; i = all[i].next) v[k++] = eval(r, i, local);
      return cut(builtin(r, n, v), n->type);
    }
    case N_CALL: m[0] = (F4)0, call(r, n, local, m); return m[0];
#define WHOLE(f) a = eval(r, n->a, local), b = eval(r, n->b, local); return (F4){f(whole(a.x), whole(b.x)), f(whole(a.y), whole(b.y)), f(whole(a.z), whole(b.z)), f(whole(a.w), whole(b.w))}
#define REST(a, b) ((b) ? (float)((long)(a) % (b)) : 0)
#define ALSO(a, b) (float)((a) & (b))
#define ELSE(a, b) (float)((a) | (b))
#define ONE_OF(a, b) (float)((a) ^ (b))
#define LEFT(a, b) (float)(int)((unsigned)(a) << ((b) & 31))
#define RIGHT(a, b) (float)((a) >> ((b) & 31))
    case N_MOD: WHOLE(REST);
    case N_BITAND: WHOLE(ALSO);
    case N_BITOR: WHOLE(ELSE);
    case N_BITXOR: WHOLE(ONE_OF);
    case N_LEFT: WHOLE(LEFT);
    case N_RIGHT: WHOLE(RIGHT);
    case N_FLIP: a = eval(r, n->a, local); return (F4){~whole(a.x), ~whole(a.y), ~whole(a.z), ~whole(a.w)};
    case N_BOTH: eval(r, n->a, local); return eval(r, n->b, local);
    case N_PART: case N_ELEMENT: case N_COLUMN: {
      if (n->loose) { m[0] = (F4)0, part(r, n, local, m); return cut(m[0], n->type); }
      const F4 *from = place(r, n, local);
      return from ? *from : (F4)0;
    }
    case N_MATVEC:
      matrix(r, n->a, local, m), b = eval(r, n->b, local), a = (F4)0;
      for (int i = 0; i < n->count; i++) a += m[i] * b[i];
      return a;
    case N_VECMAT:
      b = eval(r, n->a, local), matrix(r, n->b, local, m), a = (F4)0;
      for (int i = 0; i < n->count; i++) a[i] = dot(b, m[i], n->count);
      return a;
    default: return (F4)0;
  }
}
static void run(Run *r, int at, F4 *local) {
  const Node *all = r->k->nodes, *n = all + at;
  switch ((Kind)n->kind) {
    case N_BLOCK:
      for (int i = n->a; i >= 0 && r->flow == GO; i = all[i].next) run(r, i, local);
      return;
    case N_IF:
      if (eval(r, n->a, local).x != 0) run(r, n->b, local);
      else if (n->c >= 0) run(r, n->c, local);
      return;
    case N_LOOP:  // a: test, b: body, c: what follows each turn; extra: the body comes first
      for (bool first = n->extra; first || n->a < 0 || eval(r, n->a, local).x != 0; first = false) {
        if (++r->steps > STEPS) return;
        run(r, n->b, local);
        if (r->flow == BROKE || r->flow == CONTINUED) {
          bool over = r->flow == BROKE;
          r->flow = GO;
          if (over) return;
        }
        if (r->flow == RETURNED) return;
        if (n->c >= 0) eval(r, n->c, local);
      }
      return;
    case N_RETURN:
      if (n->a >= 0) {
        F4 *to = r->given;
        if (broad(all + n->a)) matrix(r, n->a, local, to);
        else *to = eval(r, n->a, local);
      }
      r->flow = RETURNED;
      return;
    case N_BREAK: r->flow = BROKE; return;
    case N_CONTINUE: r->flow = CONTINUED; return;
    case N_NOP: return;
    case N_DISCARD: r->spent = r->gone ? r->spent : r->steps, r->gone = true, r->steps = STEPS, r->flow = RETURNED; return;  // with no steps left all comes to its end
    default: eval(r, at, local);
  }
}

// ---- Reading ----
typedef struct {
  ApxKernels *k;
  const char *at, *end;
  char word[64];
  float number;
  enum { T_END, T_NAME, T_NUMBER, T_INT, T_SIGN } token;
  int line, names, slots, deep, calls, result, loops;
  Name name[CONSTANTS];
  bool bad, shader;
  char *message;
  const ApxShaderName *given;  // what the host has for a shader
  int givens;
} Reader;
static int fail(Reader *r, const char *format, ...) {
  if (!r->bad) {
    char text[120];
    va_list v;
    va_start(v, format);
    vsnprintf(text, sizeof text, format, v);
    va_end(v);
    snprintf(r->message, 200, "line %d: %s", r->line, text);
  }
  r->bad = true;
  r->token = T_END;
  return 0;
}
static void next(Reader *r) {
  if (r->bad) return;
  for (;;) {
    while (r->at < r->end && isspace((unsigned char)*r->at)) r->line += *r->at++ == '\n';
    if (r->end - r->at > 1 && r->at[0] == '/' && r->at[1] == '/') {
      while (r->at < r->end && *r->at != '\n') r->at++;
    } else if (r->end - r->at > 1 && r->at[0] == '/' && r->at[1] == '*') {
      for (r->at += 2; r->end - r->at > 1 && !(r->at[0] == '*' && r->at[1] == '/'); r->at++) r->line += *r->at == '\n';
      r->at = r->end - r->at > 1 ? r->at + 2 : r->end;
    } else break;
  }
  r->word[0] = 0;
  if (r->at >= r->end) { r->token = T_END; return; }
  const char *p = r->at;
  size_t n = 0;
  if (isalpha((unsigned char)*p) || *p == '_') {
    while (p < r->end && (isalnum((unsigned char)*p) || *p == '_')) p++;
    n = (size_t)(p - r->at);
    r->token = T_NAME;
  } else if (isdigit((unsigned char)*p) || (*p == '.' && p + 1 < r->end && isdigit((unsigned char)p[1]))) {
    bool whole = true;
    while (p < r->end && (isdigit((unsigned char)*p) || *p == '.' || *p == 'e' || *p == 'E' || ((*p == '-' || *p == '+') && (p[-1] == 'e' || p[-1] == 'E')))) {
      if (!isdigit((unsigned char)*p)) whole = false;
      p++;
    }
    n = (size_t)(p - r->at);
    if (n >= sizeof r->word) { fail(r, "a number that is too long"); return; }
    memcpy(r->word, r->at, n), r->word[n] = 0;
    r->number = strtof(r->word, NULL);
    if (p < r->end && (*p == 'f' || *p == 'F')) p++, whole = false;
    r->at = p;
    r->token = whole ? T_INT : T_NUMBER;
    return;
  } else {
    static const char *const two[] = {"<=", ">=", "==", "!=", "&&", "||", "^^", "++", "--", "+=", "-=", "*=", "/=", "%=", "^=", "&=", "|=", "<<", ">>"};
    n = 1;
    for (size_t i = 0; i < sizeof two / sizeof *two; i++)
      if (r->end - p > 1 && !memcmp(p, two[i], 2)) n = 2;
    if (r->end - p > 2 && (!memcmp(p, "<<=", 3) || !memcmp(p, ">>=", 3))) n = 3;
    r->token = T_SIGN;
  }
  if (n >= sizeof r->word) { fail(r, "a name that is too long"); return; }
  memcpy(r->word, r->at, n), r->word[n] = 0;
  r->at += n;
}
static bool is(Reader *r, const char *word) { return r->token != T_END && r->token != T_NUMBER && r->token != T_INT && !strcmp(r->word, word); }
static bool take(Reader *r, const char *word) { return is(r, word) ? next(r), true : false; }
static void want(Reader *r, const char *word) { if (!take(r, word)) fail(r, "\"%s\" is expected before \"%s\"", word, r->word); }
static int node(Reader *r, Kind kind, int type, int a, int b, int c) {
  ApxKernels *k = r->k;
  if (k->n >= NODES) return fail(r, "too long");
  if (k->n == k->space) {
    Node *more = realloc(k->nodes, sizeof(Node) * (size_t)(k->space = k->space ? 2 * k->space : 256));
    if (!more) return fail(r, "no memory");
    k->nodes = more;
  }
  Node *n = k->nodes + k->n;
  *n = (Node){.kind = (uint8_t)kind, .type = (uint8_t)type, .wide = (uint16_t)wide(k, type), .a = a, .b = b, .c = c, .d = -1, .next = -1};
  const int parts[] = {a, b, c};
  for (int i = 0; i < 3; i++)
    for (int p = parts[i]; p >= 0; p = (kind == N_BLOCK || kind == N_BUILD || kind == N_BUILTIN || kind == N_CALL) && !i ? k->nodes[p].next : -1)
      if (k->nodes[p].deep >= n->deep) n->deep = (uint16_t)(k->nodes[p].deep + 1);
  if (n->deep > DEEP) fail(r, "nested too deep");
  return k->n++;
}
#define AT(i) (r->k->nodes[i])
static int type_of(const Reader *r, const char *w) {
  static const struct { const char *name; int type; } all[] = {
      {"void", K_VOID}, {"float", K_FLOAT}, {"vec2", K_VEC2}, {"vec3", K_VEC3}, {"vec4", K_VEC4}, {"int", K_INT}, {"bool", K_BOOL}, {"sampler", K_SAMPLER},
      {"__color", K_COLOR}, {"__sample", K_PIXEL}, {"float2", K_VEC2}, {"float3", K_VEC3}, {"float4", K_VEC4},
      {"bvec2", K_VEC2}, {"bvec3", K_VEC3}, {"bvec4", K_VEC4}, {"mat2", K_MAT2}, {"mat3", K_MAT3}, {"mat4", K_MAT4}, {"sampler2D", K_SAMPLER}};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++)
    if (!strcmp(w, all[i].name)) return all[i].type;
  if (!r->shader) return -1;
  if (!strncmp(w, "ivec", 4) && w[4] >= '2' && w[4] <= '4' && !w[5]) return K_IVEC2 + w[4] - '2';
  for (int i = r->k->shapes - 1; i >= 0; i--) if (r->k->shape[i].name[0] && !strcmp(r->k->shape[i].name, w)) return SHAPED + i;
  return -1;
}
static bool qualifier(Reader *r) { return take(r, "lowp") || take(r, "mediump") || take(r, "highp") || take(r, "uniform") || take(r, "varying"); }
static bool number_type(int t) { return (t >= K_FLOAT && t <= K_BOOL) || whole_type(t); }
static bool matrix_type(int t) { return t >= K_MAT2 && t <= K_MAT4; }
static int as(Reader *r, int e, int type) {  // a whole number where a float is wanted, and so on
  int have = AT(e).type;
  if (r->bad || have == type) return e;
  if (lanes(have) == 1 && lanes(type) == 1 && number_type(have) && number_type(type))
    return type == K_FLOAT ? (AT(e).kind == N_LOCAL ? node(r, N_ADD, K_FLOAT, e, node(r, N_CONST, K_FLOAT, -1, -1, -1), -1) : (AT(e).type = K_FLOAT, e))
                           : node(r, type == K_INT ? N_INT : N_BOOL, type, e, -1, -1);
  return fail(r, "a value of another type is expected");
}
static int expression(Reader *r);
static int assignment(Reader *r);
static int constant(Reader *r, F4 v, int type) {
  int e = node(r, N_CONST, type, -1, -1, -1);
  if (!r->bad) AT(e).value = v;
  return e;
}
// The number that an expression without variables is; its nodes begin at `from`.
static bool known(Reader *r, int e, int from, int *number) {
  for (int i = from; i < r->k->n && !r->bad; i++) {
    const Node *n = r->k->nodes + i;
    if (n->kind == N_CALL || n->kind == N_SET || n->kind == N_LOCAL || (n->kind == N_BUILTIN && n->extra >= B_DEST)) return false;
  }
  if (r->bad) return false;
  F4 none[1] = {0};
  Run now = {.k = r->k, .shared = none};
  *number = whole(eval(&now, e, none).x);
  return true;
}
static int shape(Reader *r) {  // a new type
  ApxKernels *k = r->k;
  if (k->shapes == SHAPES) return fail(r, "too many types");
  k->shape[k->shapes] = (Shape){.first = k->parts};
  return SHAPED + k->shapes++;
}
static int many(Reader *r, int type) {  // the type that so many of one are: "[4]"
  ApxKernels *k = r->k;
  if (!r->shader || !take(r, "[")) return type;
  int from = k->n, size = as(r, expression(r), K_INT), count = 0;
  want(r, "]");
  if (r->bad) return type;
  if (!known(r, size, from, &count) || count < 1 || count > SLOTS / wide(k, type) || (type >= SHAPED && k->shape[type - SHAPED].count) || type == K_VOID || type == K_SAMPLER || is(r, "[")) return fail(r, "an array cannot be so"), type;
  for (int i = 0; i < k->shapes; i++) if (k->shape[i].count == count && k->shape[i].of == type) return SHAPED + i;
  int t = shape(r);
  if (!r->bad) k->shape[t - SHAPED].of = (uint8_t)type, k->shape[t - SHAPED].count = (uint16_t)count, k->shape[t - SHAPED].wide = (uint16_t)(count * wide(k, type));
  return r->bad ? type : t;
}
static int structure(Reader *r) {  // after "struct"
  ApxKernels *k = r->k;
  char name[64] = "";
  if (r->token == T_NAME) {
    if (type_of(r, r->word) >= 0) return fail(r, "%s is there already", r->word);
    memcpy(name, r->word, sizeof name), next(r);
  }
  want(r, "{");
  Part part[32];
  int count = 0, slots = 0;
  while (!r->bad && !is(r, "}")) {
    while (qualifier(r)) {}
    int type = r->token == T_NAME ? type_of(r, r->word) : -1;
    if (type < 0 || (type >= SHAPED ? 0 : !number_type(type) && !matrix_type(type))) return fail(r, "\"%s\" is not a type for a part", r->word);
    next(r), type = many(r, type);
    do {
      if (count == 32) return fail(r, "too many parts");
      if (r->token != T_NAME) return fail(r, "a name is expected");
      Part *p = part + count++;
      *p = (Part){.slot = (uint16_t)slots};
      memcpy(p->name, r->word, sizeof p->name), next(r);
      for (int i = 0; i + 1 < count; i++) if (!strcmp(part[i].name, p->name)) return fail(r, "%s is there already", p->name);
      p->type = (uint8_t)many(r, type), slots += wide(k, p->type);
      if (slots > SLOTS) return fail(r, "a structure that is too large");
    } while (take(r, ","));
    want(r, ";");
  }
  want(r, "}");
  if (r->bad) return 0;
  if (!count || k->parts + count > PARTS) return fail(r, "a structure cannot be so");
  int t = shape(r);
  if (r->bad) return 0;
  Shape *s = k->shape + t - SHAPED;
  memcpy(s->name, name, sizeof name), memcpy(k->part + k->parts, part, sizeof *part * (size_t)count);
  s->wide = (uint16_t)slots, s->parts = count, k->parts += count;
  return t;
}
static int arguments(Reader *r, int *count, int list[APX_KERNEL_ARGUMENTS]) {  // after "("
  *count = 0;
  take(r, "void");
  while (!r->bad && !is(r, ")")) {
    if (*count == APX_KERNEL_ARGUMENTS) return fail(r, "too many arguments");
    int e = assignment(r);
    list[(*count)++] = e;
    if (!take(r, ",")) break;
  }
  want(r, ")");
  return 0;
}
static int linked(Reader *r, int *list, int count) {
  for (int i = 0; i < count && !r->bad; i++) {
    if (AT(list[i]).next >= 0) return fail(r, "too odd");
    AT(list[i]).next = i + 1 < count ? list[i + 1] : -1;
  }
  return count ? list[0] : -1;
}
static int called(Reader *r, const char *name) {
  int count, list[APX_KERNEL_ARGUMENTS], type = type_of(r, name);
  arguments(r, &count, list);
  if (r->bad) return 0;
  if (type >= SHAPED) {
    const Shape *s = r->k->shape + type - SHAPED;
    if (count != s->parts) return fail(r, "%s has another number of parts", name);
    for (int i = 0; i < count; i++) list[i] = as(r, list[i], r->k->part[s->first + i].type);
    int e = node(r, N_BUILD, type, linked(r, list, count), -1, -1);
    if (!r->bad) AT(e).extra = 3;
    return e;
  }
  if (type >= 0 && matrix_type(type)) {
    int have = 0, w = width(type), extra = 0;
    for (int i = 0; i < count; i++) {
      if (count == 1 && matrix_type(AT(list[i]).type)) extra = 2;
      else if (!number_type(AT(list[i]).type)) return fail(r, "%s cannot be made of these", name);
      have += lanes(AT(list[i]).type);
    }
    if (count == 1 && have == 1 && !extra) extra = 1;
    if (!r->shader || (!extra && have != w * w)) return fail(r, "%s cannot be made of so many numbers", name);
    int first = linked(r, list, count), e = node(r, N_BUILD, type, first, -1, -1);
    if (!r->bad) AT(e).extra = (uint8_t)extra;
    return e;
  }
  if (r->shader && ((!strcmp(name, "matrixCompMult") && count == 2) || (!strcmp(name, "transpose") && count == 1)) && matrix_type(AT(list[0]).type)) {
    if (AT(list[0]).type != AT(list[count - 1]).type) return fail(r, "matrices of two sizes");
    return count == 2 ? node(r, N_EACH, AT(list[0]).type, list[0], list[1], -1) : node(r, N_TURNED, AT(list[0]).type, list[0], -1, -1);
  }
  if (type >= 0) {
    if (!number_type(type) || !count) return fail(r, "%s cannot be made", name);
    if (lanes(type) == 1) {
      int e = list[0];
      if (lanes(AT(e).type) > 1) {
        e = node(r, N_SWIZZLE, laned(whole_type(AT(e).type), 1), e, -1, -1);
        if (!r->bad) AT(e).count = 1;
      }
      return as(r, e, type);
    }
    int have = 0;
    bool halves = false;
    for (int i = 0; i < count; i++) {
      if (!number_type(AT(list[i]).type)) return fail(r, "%s cannot be made of these", name);
      have += lanes(AT(list[i]).type), halves = halves || !whole_type(AT(list[i]).type);
    }
    int e;
    if (count == 1 && have == 1) e = node(r, N_ADD, type, list[0], constant(r, (F4)0, K_FLOAT), -1);  // all alike
    else if (have < lanes(type)) return fail(r, "%s needs more numbers", name);
    else e = node(r, N_BUILD, type, linked(r, list, count), -1, -1);
    return halves && whole_type(type) ? node(r, N_INT, type, e, -1, -1) : e;
  }
  for (int i = r->k->functions - 1; i >= 0; i--) {
    Function *f = r->k->f + i;
    if (strcmp(f->name, name) || f->info.count != count) continue;
    bool fits = true;
    for (int k = 0; k < count; k++) {
      int have = AT(list[k]).type, takes = f->info.takes[k];
      fits = fits && (have == takes || (lanes(have) == 1 && lanes(takes) == 1 && number_type(have) && number_type(takes)));
    }
    if (!fits) continue;
    for (int k = 0; k < count; k++) {
      if (f->out >> k & 1) {
        if (AT(list[k]).d < 0 || AT(list[k]).type != f->info.takes[k]) return fail(r, "%s gives something back, for which a variable is needed", name);
      } else list[k] = as(r, list[k], f->info.takes[k]);
    }
    if (f->calls + 1 > r->calls) r->calls = f->calls + 1;
    if (r->calls > CALLS) return fail(r, "functions call too deep");
    int first = linked(r, list, count), e = node(r, N_CALL, f->info.gives, first, -1, -1);
    if (!r->bad) AT(e).extra = (uint8_t)i;
    return e;
  }
  for (size_t i = 0; i < sizeof kBuiltins / sizeof *kBuiltins; i++) {
    if (strcmp(kBuiltins[i].name, name) || (int)strlen(kBuiltins[i].takes) != count) continue;
    if (r->shader && kBuiltins[i].is >= B_COORD && kBuiltins[i].is <= B_SIZE) continue;  // a texture of a shader has no place of its own
    int wide = 1;
    bool halves = false;
    for (int k = 0; k < count; k++) {
      int have = AT(list[k]).type, n = lanes(have);
      halves = halves || (n > 1 && !whole_type(have));
      char takes = kBuiltins[i].takes[k];
      if (takes == 's' ? have != K_SAMPLER : !number_type(have)) return fail(r, "%s takes something else", name);
      if (isdigit((unsigned char)takes) && n != takes - '0') return fail(r, "%s takes a vector of another size", name);
      if (takes == 'g' && n > 1) {
        if (wide > 1 && wide != n) return fail(r, "%s takes vectors of one size", name);
        wide = n;
      }
    }
    char g = kBuiltins[i].gives;
    int gives = g == 'b' ? K_BOOL : g == 'g' ? wide : g - '0', first = linked(r, list, count);  // the vectors' types are their sizes
    if (g == 'g' && wide > 1 && !halves && (kBuiltins[i].is < B_LESS || kBuiltins[i].is > B_NOT)) gives = laned(true, wide);  // whole numbers stay so where that has a meaning, as in abs() and min()
    int e = node(r, N_BUILTIN, gives, first, -1, -1);
    if (!r->bad) AT(e).extra = (uint8_t)kBuiltins[i].is, AT(e).count = (uint8_t)wide, AT(e).after = count == 2;
    if (!r->bad && whole_type(gives)) e = node(r, N_INT, gives, e, -1, -1);
    return e;
  }
  return fail(r, "there is no %s with %d such arguments", name, count);
}
static bool placed(int kind) { return kind == N_LOCAL || kind == N_ELEMENT || kind == N_COLUMN || kind == N_PART; }
static void inherit(Reader *r, int e, int from) {  // a part can be set if the whole can be
  AT(e).loose = !placed(AT(from).kind) || AT(from).loose, AT(e).d = AT(e).loose ? -1 : AT(from).d;
}
static int primary(Reader *r) {
  if (++r->deep > DEEP) return fail(r, "nested too deep");
  int e = 0;
  if (r->token == T_NUMBER || r->token == T_INT) {
    e = constant(r, (F4)r->number, r->token == T_INT ? K_INT : K_FLOAT);
    next(r);
  } else if (take(r, "(")) {
    e = expression(r);
    want(r, ")");
    if (!r->bad && AT(e).d >= 0) AT(e).d = -1;  // "(a) = b" is not wanted
  } else if (is(r, "true") || is(r, "false")) {
    e = constant(r, (F4)(float)is(r, "true"), K_BOOL);
    next(r);
  } else if (r->token == T_NAME) {
    char name[64];
    memcpy(name, r->word, sizeof name);
    next(r);
    if (take(r, "(")) e = called(r, name);
    else {
      int i = r->names - 1;
      while (i >= 0 && strcmp(r->name[i].name, name)) i--;
      if (i < 0) return fail(r, "%s is not known", name);
      if (r->name[i].fixed) e = constant(r, r->name[i].value, r->name[i].type);
      else {
        e = node(r, N_LOCAL, r->name[i].type, -1, -1, -1);
        if (!r->bad) AT(e).slot = r->name[i].slot, AT(e).shared = r->name[i].shared, AT(e).d = r->name[i].only ? -1 : 0;  // d: it can be set
      }
    }
  } else return fail(r, "\"%s\" was not expected", r->word);
  while (!r->bad) {
    if (take(r, ".")) {
      static const char sets[] = "xyzwrgbastpq";
      int n = (int)strlen(r->word), have = lanes(AT(e).type), from = e;
      const Shape *shape = AT(e).type >= SHAPED ? r->k->shape + AT(e).type - SHAPED : NULL;
      if (shape) {
        const Part *p = r->k->part + shape->first, *end = p + shape->parts;
        while (p < end && strcmp(p->name, r->word)) p++;
        if (r->token != T_NAME || p == end) return fail(r, "\"%s\" is not part of that", r->word);
        e = node(r, N_PART, p->type, from, -1, -1);
        if (r->bad) return 0;
        AT(e).slot = p->slot, inherit(r, e, from), next(r);
        continue;
      }
      if (r->token != T_NAME || n > 4 || have < 2) return fail(r, "\"%s\" is not part of that", r->word);
      uint8_t which[4] = {0};
      bool twice = false;
      for (int i = 0; i < n; i++) {
        const char *p = strchr(sets, r->word[i]);
        if (!p || (p - sets) % 4 >= have) return fail(r, "\"%s\" is not part of that", r->word);
        which[i] = (uint8_t)((p - sets) % 4);
        for (int k = 0; k < i; k++) twice = twice || which[k] == which[i];
      }
      e = node(r, N_SWIZZLE, laned(whole_type(AT(from).type), n), from, -1, -1);
      if (r->bad) return 0;
      memcpy(AT(e).lanes, which, 4);
      AT(e).count = (uint8_t)n;
      if (AT(from).d >= 0 && placed(AT(from).kind) && !twice) AT(e).d = 0;
      next(r);
    } else if (take(r, "[")) {
      int i = as(r, expression(r), K_INT), from = e, type = r->bad ? 0 : AT(e).type, have = lanes(type);
      want(r, "]");
      if (r->bad) return 0;
      const Shape *shape = type >= SHAPED ? r->k->shape + type - SHAPED : NULL;
      if (shape ? !shape->count : have < 2 && !matrix_type(type)) return fail(r, "only vectors, matrices and arrays have parts with numbers");
      e = shape ? node(r, N_ELEMENT, shape->of, from, i, -1) : matrix_type(type) ? node(r, N_COLUMN, width(type), from, i, -1) : node(r, N_INDEX, laned(whole_type(type), 1), from, i, -1);
      if (r->bad) return 0;
      if (AT(e).kind == N_INDEX) { AT(e).count = (uint8_t)have; if (AT(from).d >= 0 && placed(AT(from).kind)) AT(e).d = 0; }
      else AT(e).slot = shape ? shape->count : (uint16_t)width(type), inherit(r, e, from);
    } else break;
  }
  r->deep--;
  return e;
}
static int twin(Reader *r, int e) {  // what a place holds, as a node of its own
  Node n = AT(e);
  int c = node(r, (Kind)n.kind, n.type, n.a, n.b, n.c);
  if (!r->bad) n.next = -1, AT(c) = n;
  return c;
}
static int vector(Reader *r, Kind kind, int type, int a, int b) {
  int e = node(r, kind, type, a, b, -1);
  if (!r->bad) AT(e).count = (uint8_t)lanes(type);
  return e;
}
static int binary(Reader *r, Kind kind, int a, int b) {
  if (r->bad) return 0;
  int x = AT(a).type, y = AT(b).type, n = lanes(x), m = lanes(y), p = matrix_type(x) ? width(x) : 1, q = matrix_type(y) ? width(y) : 1;
  if ((kind == N_EQ || kind == N_NE) && x == y && (p > 1 || x >= SHAPED)) return node(r, kind, K_BOOL, a, b, -1);
  if (p > 1 || q > 1) {
    if (kind == N_MUL && p > 1 && y == p) return vector(r, N_MATVEC, y, a, b);
    if (kind == N_MUL && q > 1 && x == q) return vector(r, N_VECMAT, x, a, b);
    if (kind < N_ADD || kind > N_DIV || (p > 1 && q > 1 ? p != q : !number_type(p > 1 ? y : x) || n > 1 || m > 1)) return fail(r, "that cannot be computed with a matrix");
    return node(r, kind, p > 1 ? x : y, a, b, -1);
  }
  if (!number_type(x) || !number_type(y)) return fail(r, "that cannot be computed with");
  if (kind >= N_LT && kind <= N_GE) return n > 1 || m > 1 ? fail(r, "vectors have no order") : node(r, kind, K_BOOL, a, b, -1);
  if (kind >= N_AND && kind <= N_XOR) return n > 1 || m > 1 ? fail(r, "a truth is expected") : node(r, kind, K_BOOL, a, b, -1);
  if (n > 1 && m > 1 && n != m) return fail(r, "vectors of two sizes");
  bool whole = whole_type(x) && whole_type(y);
  if (!whole && ((n > 1 && whole_type(x)) || (m > 1 && whole_type(y)))) return fail(r, "whole numbers and others in one calculation");
  if (kind >= N_MOD && kind <= N_RIGHT) return whole ? node(r, kind, n > 1 ? x : y, a, b, -1) : fail(r, "whole numbers are expected");
  if (kind == N_EQ || kind == N_NE) {
    if (n != m) return fail(r, "vectors of two sizes");
    int e = node(r, kind, K_BOOL, a, b, -1);
    if (!r->bad) AT(e).count = (uint8_t)n;
    return e;
  }
  int type = laned(whole, n > 1 ? n : m);
  return node(r, kind == N_DIV && whole ? N_IDIV : kind, type, a, b, -1);
}
static int set(Reader *r, int to, int value) {
  if (r->bad) return 0;
  if (AT(to).d < 0) return fail(r, "that cannot be set");
  if (lanes(AT(to).type) > 1 && AT(value).type != AT(to).type) return fail(r, "a value of another type is expected");
  value = as(r, value, AT(to).type);
  return node(r, N_SET, r->bad ? 0 : AT(to).type, to, value, -1);
}
static int unary(Reader *r) {
  if (++r->deep > DEEP) return fail(r, "nested too deep");
  int e;
  bool up = is(r, "++");
  if (take(r, "-")) {
    int a = unary(r);
    e = r->bad ? 0 : !number_type(AT(a).type) && !matrix_type(AT(a).type) ? fail(r, "that cannot be negative") : node(r, N_NEG, AT(a).type, a, -1, -1);
  } else if (take(r, "+")) e = unary(r);
  else if (r->shader && take(r, "~")) {
    int a = unary(r);
    e = r->bad ? 0 : !whole_type(AT(a).type) ? fail(r, "a whole number is expected") : node(r, N_FLIP, AT(a).type, a, -1, -1);
  }
  else if (take(r, "!")) {
    int a = unary(r);
    e = r->bad ? 0 : node(r, N_NOT, K_BOOL, as(r, a, K_BOOL), -1, -1);
  } else if (take(r, "++") || take(r, "--")) {
    int a = unary(r);
    e = r->bad ? 0 : set(r, a, binary(r, up ? N_ADD : N_SUB, twin(r, a), constant(r, (F4)1, whole_type(AT(a).type) ? K_INT : K_FLOAT)));
  } else {
    e = primary(r);
    up = is(r, "++");
    if (!r->bad && (take(r, "++") || take(r, "--"))) {
      e = set(r, e, binary(r, up ? N_ADD : N_SUB, twin(r, e), constant(r, (F4)1, whole_type(AT(e).type) ? K_INT : K_FLOAT)));
      if (!r->bad) AT(e).after = 1;
    }
  }
  r->deep--;
  return e;
}
static int climbing(Reader *r, int least) {
  static const struct { const char *sign; int level; Kind kind; } all[] = {
      {"||", 1, N_OR}, {"^^", 2, N_XOR}, {"&&", 3, N_AND}, {"|", 4, N_BITOR}, {"^", 5, N_BITXOR}, {"&", 6, N_BITAND}, {"==", 7, N_EQ}, {"!=", 7, N_NE},
      {"<", 8, N_LT}, {">", 8, N_GT}, {"<=", 8, N_LE}, {">=", 8, N_GE}, {"<<", 9, N_LEFT}, {">>", 9, N_RIGHT}, {"+", 10, N_ADD}, {"-", 10, N_SUB},
      {"*", 11, N_MUL}, {"/", 11, N_DIV}, {"%", 11, N_MOD}};
  int e = unary(r);
  while (!r->bad) {
    int found = -1;
    for (int i = 0; i < (int)(sizeof all / sizeof *all); i++)
      if (all[i].level >= least && (r->shader || all[i].kind < N_MOD) && is(r, all[i].sign)) found = i;
    if (found < 0) break;
    next(r);
    e = binary(r, all[found].kind, e, climbing(r, all[found].level + 1));
  }
  return e;
}
static int assignment(Reader *r) {
  if (++r->deep > DEEP) return fail(r, "nested too deep");
  int e = climbing(r, 1);
  if (take(r, "?")) {
    int test = as(r, e, K_BOOL), a = expression(r);
    want(r, ":");
    int b = assignment(r);
    if (r->bad) return 0;
    if (AT(a).type != AT(b).type) a = as(r, a, K_FLOAT), b = as(r, b, K_FLOAT);
    e = r->bad ? 0 : node(r, N_PICK, AT(a).type, test, a, b);
  } else if (take(r, "=")) e = set(r, e, assignment(r));
  else {
    static const struct { const char *sign; Kind kind; } all[] = {{"+=", N_ADD}, {"-=", N_SUB}, {"*=", N_MUL}, {"/=", N_DIV}, {"%=", N_MOD}, {"&=", N_BITAND}, {"|=", N_BITOR}, {"^=", N_BITXOR}, {"<<=", N_LEFT}, {">>=", N_RIGHT}};
    for (int i = 0; i < (r->shader ? 10 : 4); i++)
      if (take(r, all[i].sign)) {
        int value = assignment(r);
        e = r->bad ? 0 : set(r, e, binary(r, all[i].kind, twin(r, e), value));
        break;
      }
  }
  r->deep--;
  return e;
}
static int expression(Reader *r) {
  int e = assignment(r);
  while (r->shader && take(r, ",")) {
    int b = assignment(r);
    e = r->bad ? 0 : node(r, N_BOTH, AT(b).type, e, b, -1);
  }
  return e;
}
static Name *named(Reader *r, int type) {
  if (r->token != T_NAME || type_of(r, r->word) >= 0) return fail(r, "a name is expected"), NULL;
  if (r->names == CONSTANTS || r->slots == SLOTS) return fail(r, "too many names"), NULL;
  Name *n = &r->name[r->names];
  *n = (Name){.type = (uint8_t)type};
  memcpy(n->name, r->word, sizeof n->name);
  next(r);
  return n;
}
static int statement(Reader *r);
static int block(Reader *r) {  // after "{"
  int names = r->names, first = -1, last = -1;
  while (!r->bad && r->token != T_END && !is(r, "}")) {
    int s = statement(r);
    if (r->bad) return 0;
    if (first < 0) first = s;
    else AT(last).next = s;
    last = s;
  }
  want(r, "}");
  r->names = names;
  return node(r, N_BLOCK, K_VOID, first, -1, -1);
}
static int declaration(Reader *r, int all) {  // "float a = 1.0, b;"
  int first = -1, last = -1;
  all = many(r, all);
  if (!number_type(all) && !matrix_type(all) && all < SHAPED) return fail(r, "a variable cannot be of that type");
  do {
    Name *n = named(r, all);
    if (!n) return 0;
    if (is(r, "[") && !r->shader) return fail(r, "there are no arrays");
    n->slot = (uint16_t)r->slots;
    int type = n->type = (uint8_t)many(r, all), w = wide(r->k, type);
    if (r->bad || r->slots + w > SLOTS) return fail(r, "too many names");
    r->slots += w;
    int value = take(r, "=") ? assignment(r) : constant(r, (F4)0, type);
    r->names++;  // not known in its own value
    int to = node(r, N_LOCAL, type, -1, -1, -1);
    if (r->bad) return 0;
    AT(to).slot = n->slot, AT(to).d = 0;
    int s = set(r, to, value);
    if (r->bad) return 0;
    if (first < 0) first = s;
    else AT(last).next = s;
    last = s;
  } while (take(r, ","));
  want(r, ";");
  return node(r, N_BLOCK, K_VOID, first, -1, -1);
}
static int statement(Reader *r) {
  if (++r->deep > DEEP) return fail(r, "nested too deep");
  int s = 0;
  if (take(r, "{")) s = block(r);
  else if (take(r, ";")) s = node(r, N_NOP, K_VOID, -1, -1, -1);
  else if (take(r, "if")) {
    want(r, "(");
    int test = as(r, expression(r), K_BOOL);
    want(r, ")");
    int a = statement(r), b = take(r, "else") ? statement(r) : -1;
    s = node(r, N_IF, K_VOID, test, a, b);
  } else if (take(r, "for")) {
    int names = r->names;
    want(r, "(");
    int first = statement(r), test = -1, after = -1;
    if (!is(r, ";")) test = as(r, expression(r), K_BOOL);
    want(r, ";");
    if (!is(r, ")")) after = expression(r);
    want(r, ")");
    r->loops++;
    int body = statement(r);
    r->loops--;
    int loop = node(r, N_LOOP, K_VOID, test, body, after);
    if (r->bad) return 0;
    AT(first).next = loop;
    s = node(r, N_BLOCK, K_VOID, first, -1, -1);
    r->names = names;
  } else if (take(r, "while")) {
    want(r, "(");
    int test = as(r, expression(r), K_BOOL);
    want(r, ")");
    r->loops++;
    int body = statement(r);
    r->loops--;
    s = node(r, N_LOOP, K_VOID, test, body, -1);
  } else if (take(r, "do")) {
    r->loops++;
    int body = statement(r);
    r->loops--;
    want(r, "while"), want(r, "(");
    int test = as(r, expression(r), K_BOOL);
    want(r, ")"), want(r, ";");
    s = node(r, N_LOOP, K_VOID, test, body, -1);
    if (!r->bad) AT(s).extra = 1;
  } else if (is(r, "break") || is(r, "continue")) {
    if (!r->loops) return fail(r, "no loop is here");
    s = node(r, is(r, "break") ? N_BREAK : N_CONTINUE, K_VOID, -1, -1, -1);
    next(r), want(r, ";");
  } else if (r->shader && take(r, "discard")) {
    s = node(r, N_DISCARD, K_VOID, -1, -1, -1), want(r, ";");
  } else if (take(r, "return")) {
    int value = -1;
    if (!is(r, ";")) {
      value = expression(r);
      if (r->result == K_VOID) return fail(r, "nothing can be returned");
      if (!r->bad && (lanes(r->result) > 1 || lanes(AT(value).type) > 1) && AT(value).type != r->result) return fail(r, "a value of another type is expected");
      value = as(r, value, r->result);
    } else if (r->result != K_VOID) return fail(r, "a value is expected");
    want(r, ";");
    s = node(r, N_RETURN, K_VOID, value, -1, -1);
  } else {
    bool fixed = take(r, "const");
    while (qualifier(r)) fixed = true;
    if (r->shader && take(r, "struct")) {
      int made = structure(r);
      s = r->bad ? 0 : take(r, ";") ? node(r, N_NOP, K_VOID, -1, -1, -1) : declaration(r, made);
      r->deep--;
      return s;
    }
    int type = r->token == T_NAME ? type_of(r, r->word) : -1;
    const char *after = r->at;
    while (after < r->end && isspace((unsigned char)*after)) after++;
    if (type >= 0 && !(after < r->end && *after == '(')) next(r), s = declaration(r, type);
    else if (fixed) return fail(r, "a type is expected");
    else s = expression(r), want(r, ";");
  }
  r->deep--;
  return s;
}
static void function(Reader *r, int type, bool kernel, const char *name) {  // after "("
  ApxKernels *k = r->k;
  if (k->functions == FUNCTIONS) { fail(r, "too many functions"); return; }
  Function f = {.kernel = kernel};
  memcpy(f.name, name, sizeof f.name);
  f.info.gives = (ApxKernelType)type;
  int names = r->names;
  r->slots = r->calls = 0, r->result = type;
  if (!take(r, "void"))
    while (!r->bad && !is(r, ")")) {
      bool table = false, out = false;
      for (bool more = true; more;) {
        if (take(r, "__table")) table = true;
        else if (take(r, "out") || take(r, "inout")) out = true;
        else more = take(r, "in") || take(r, "const") || qualifier(r);
      }
      int is_a = r->token == T_NAME ? type_of(r, r->word) : -1;
      if (is_a <= K_VOID || (is_a >= K_COLOR && !kernel && !r->shader) || (r->shader && is_a >= K_COLOR && is_a <= K_PIXEL) || (out && kernel) || f.info.count == APX_KERNEL_ARGUMENTS) { fail(r, "a parameter cannot be so"); return; }
      next(r), is_a = many(r, is_a);
      Name *n = named(r, is_a == K_COLOR || is_a == K_PIXEL ? K_VEC4 : is_a);
      if (!n) return;
      if (r->shader) n->type = (uint8_t)(is_a = many(r, is_a));
      if (r->bad || r->slots + wide(k, is_a) > SLOTS) { fail(r, "too many names"); return; }
      n->slot = (uint16_t)r->slots, r->slots += wide(k, is_a);
      r->names++;
      if (out) f.out |= 1u << f.info.count;
      f.info.tables[f.info.count] = table;
      f.info.takes[f.info.count++] = (ApxKernelType)is_a;
      if (!take(r, ",")) break;
    }
  want(r, ")");
  if (take(r, ";")) { r->names = names; return; }  // told before it is written
  want(r, "{");
  f.body = block(r);
  f.slots = r->slots, f.calls = r->calls;
  r->names = names;
  if (r->bad) return;
  k->f[k->functions++] = f;
}
// A name that the host has may be told again, also among others: "uniform float u_a, u_b;". It stays the host's. Goes past it.
static bool told(Reader *r, int type) {
  int i = r->token == T_NAME ? r->givens - 1 : -1;
  while (i >= 0 && strcmp(r->given[i].name, r->word)) i--;
  if (i < 0) return false;
  if (r->given[i].type != type) return fail(r, "%s is of another type", r->word), true;
  next(r);
  return true;
}
// What a shader has outside of its functions: "float a = 1.0, b;", "uniform ...". Its value is computed now.
static void global(Reader *r, int all, Name *n, bool fixed) {
  ApxKernels *k = r->k;
  for (;;) {
    int type = many(r, all), w = wide(k, type), from = k->n;
    if (r->bad) return;
    n->type = (uint8_t)type;
    if (k->shared + w > SHARED) { fail(r, "too many names"); return; }
    F4 *value = k->start + k->shared;  // it is not known in its own value
    bool set = take(r, "=");
    if (set) {
      int e = assignment(r);
      if (!r->bad && lanes(type) > 1 && AT(e).type != type) fail(r, "a value of another type is expected");
      e = as(r, e, type);
      for (int i = from; i < k->n && !r->bad; i++) {
        const Node *p = k->nodes + i;
        if (p->kind == N_CALL || p->kind == N_SET || (p->kind == N_BUILTIN && p->extra >= B_DEST) || (p->kind == N_LOCAL && p->slot < k->given)) fail(r, "a constant is expected");
      }
      if (r->bad) return;
      F4 none[1] = {0};
      Run now = {.k = k, .shared = k->start};
      if (broad(k->nodes + e)) matrix(&now, e, none, value);
      else value[0] = eval(&now, e, none);
    }
    if (fixed && set && number_type(type)) n->value = value[0], value[0] = (F4)0, n->fixed = true;
    else {
      n->slot = (uint16_t)k->shared, n->shared = true, n->only = fixed, k->shared += w;
    }
    r->names++;
    bool more;
    while ((more = take(r, ",")) && told(r, all)) {}
    if (!more) break;
    if (!(n = named(r, all))) return;
  }
  want(r, ";");
}
static ApxKernels *program(const char *text, size_t length, const ApxShaderName *given, int count, bool shader, char message[200]) {
  message[0] = 0;
  if (length > 1 << 20) return NULL;
  Reader *r = calloc(1, sizeof *r);
  ApxKernels *k = calloc(1, sizeof *k);
  if (r && k) k->f = calloc(FUNCTIONS, sizeof *k->f), k->start = calloc(SHARED, sizeof(F4));
  if (!r || !k || !k->f || !k->start) { free(r), apx_kernels_free(k); return NULL; }
  *r = (Reader){.k = k, .at = text, .end = text + length, .line = 1, .message = message, .shader = shader, .given = given, .givens = count};
  node(r, N_NOP, K_VOID, -1, -1, -1);  // what every failure gives, so that there is always one to look at
  if (!k->nodes) { free(r), apx_kernels_free(k); return NULL; }
  for (int i = 0; i < count; i++) {
    Name *n = &r->name[r->names];
    if (strlen(given[i].name) >= sizeof n->name || r->names >= CONSTANTS / 2 || k->shared + width(given[i].type) > SHARED / 2) { fail(r, "too many names"); break; }
    *n = (Name){.type = (uint8_t)given[i].type, .slot = (uint16_t)k->shared, .shared = true, .only = !given[i].set};
    strcpy(n->name, given[i].name);
    k->shared += width(given[i].type), r->names++;
  }
  k->given = k->shared;
  next(r);
  while (!r->bad && r->token != T_END) {
    if (shader && take(r, ";")) continue;
    bool kernel = !shader && take(r, "kernel"), fixed = take(r, "const");
    while (qualifier(r)) fixed = true;
    bool made = shader && take(r, "struct");
    int type = made ? structure(r) : r->token == T_NAME ? type_of(r, r->word) : -1;
    if (r->bad || (made && take(r, ";"))) continue;
    if (type < 0 || (type > K_BOOL && !(shader && type != K_COLOR && type != K_PIXEL))) { fail(r, "\"%s\" was not expected", r->word); break; }
    if (kernel && type != K_VEC4 && type != K_VEC2) { fail(r, "a kernel gives vec4 or vec2"); break; }
    if (!made) next(r);
    type = many(r, type);
    if (r->bad) break;
    bool over = false;
    while (!over && told(r, type)) over = !take(r, ",");
    if (over) { want(r, ";"); continue; }
    char name[64];
    memcpy(name, r->word, sizeof name);
    Name *n = named(r, type);
    if (!n) break;
    if (take(r, "(")) function(r, type, kernel, name);
    else if (shader) global(r, type, n, fixed);
    else if (fixed && take(r, "=")) {  // computed now; what it is made of has values already
      int e = assignment(r);
      if (!r->bad && lanes(type) > 1 && AT(e).type != type) fail(r, "a value of another type is expected");
      e = as(r, e, type);
      want(r, ";");
      if (r->bad) break;
      bool fine = !k->functions;  // so there are no calls, either
      for (int i = 0; i <= e; i++) fine = fine && !(k->nodes[i].kind == N_BUILTIN && k->nodes[i].extra >= B_DEST);
      if (!fine) { fail(r, "constants come before functions, and are made of constants"); break; }
      F4 none[SLOTS] = {0};
      Run now = {.k = k};
      n->value = eval(&now, e, none), n->fixed = true;
      r->names++;
    } else { fail(r, "only functions and constants are outside of functions"); break; }
  }
  bool any = false;
  for (int i = 0; i < k->functions; i++) {
    bool here = shader ? !strcmp(k->f[i].name, "main") && !k->f[i].info.count && k->f[i].info.gives == K_VOID : k->f[i].kernel;
    if (here) k->main = i;
    any = any || here;
  }
  if (!r->bad && !any) fail(r, shader ? "there is no main()" : "no kernel is here");
  bool bad = r->bad;
  free(r);
  if (bad) { apx_kernels_free(k); return NULL; }
  for (int i = 0; i < k->functions; i++) k->f[i].info.name = k->f[i].name;
  return k;
}
ApxKernels *apx_kernels_read(const char *text, size_t length, char message[200]) { return program(text, length, NULL, 0, false, message); }
ApxKernels *apx_shader_read(const char *text, size_t length, const ApxShaderName *given, int count, char message[200]) {
  return program(text, length, given, count, true, message);
}
int apx_shader_start(const ApxKernels *k, F4 *shared) {
  if (shared) memcpy(shared + k->given, k->start + k->given, sizeof(F4) * (size_t)(k->shared - k->given));
  return k->shared;
}
ApxShaderEnd apx_shader_run(const ApxKernels *k, F4 *shared, const ApxKernelWorld *world, long *steps) {
  const Function *f = k->f + k->main;
  F4 frame[f->slots + 1];
  Run r = {.k = k, .world = world, .shared = shared};
  run(&r, f->body, frame);
  *steps += r.gone ? r.spent : r.steps;
  return r.gone ? APX_SHADER_GONE : r.steps > STEPS ? APX_SHADER_LONG : APX_SHADER_DRAWN;
}
void apx_kernels_free(ApxKernels *k) {
  if (!k) return;
  free(k->nodes);
  free(k->start);
  free(k->f);
  free(k);
}
static const Function *kernel_at(const ApxKernels *k, int i) {
  for (int j = 0; j < k->functions; j++)
    if (k->f[j].kernel && !i--) return &k->f[j];
  return NULL;
}
int apx_kernels_count(const ApxKernels *k) {
  int n = 0;
  while (kernel_at(k, n)) n++;
  return n;
}
const ApxKernelInfo *apx_kernels_info(const ApxKernels *k, int i) {
  const Function *f = kernel_at(k, i);
  return f ? &f->info : NULL;
}
F4 apx_kernel_run(const ApxKernels *k, int i, const F4 *arguments, const ApxKernelWorld *world, float x, float y) {
  const Function *f = kernel_at(k, i);
  if (!f) return (F4)0;
  F4 frame[f->slots + 1];
  for (int a = 0; a < f->info.count; a++) frame[a] = f->info.takes[a] == K_SAMPLER ? (F4)(float)a : arguments[a];
  F4 given = 0;
  Run r = {.k = k, .world = world, .x = x, .y = y, .given = &given};
  run(&r, f->body, frame);
  return given;
}
