// Draws: runs the vertex stage, cuts and fills triangles, lines and points, runs the fragment stage on quads of pixels, tests depth and stencil,
// blends. A pixel belongs to a triangle when its centre (or a sample) is inside, and on an edge only when that is a top or a left one: positions
// are whole 256ths of a pixel, so that triangles with a common edge neither overlap nor leave a gap.
#include <float.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu.h"

enum { LANES = 64, QUADS = LANES / 4, MAX_VARYINGS = 128, SUB = 256 };
static void in_turn(int n, void (*work)(void *, int), void *context) { for (int k = 0; k < n; k++) work(context, k); }
void (*apxg_parallel)(int, void (*)(void *, int), void *) = in_turn;

const float (*apxg_sample_positions(int samples))[2] {
  static const float one[1][2] = {{0.5f, 0.5f}}, two[2][2] = {{0.75f, 0.75f}, {0.25f, 0.25f}},
                     four[4][2] = {{0.375f, 0.125f}, {0.875f, 0.375f}, {0.125f, 0.625f}, {0.625f, 0.875f}},
                     eight[8][2] = {{0.5625f, 0.3125f}, {0.4375f, 0.6875f}, {0.8125f, 0.5625f}, {0.3125f, 0.1875f}, {0.1875f, 0.8125f}, {0.0625f, 0.4375f}, {0.6875f, 0.9375f}, {0.9375f, 0.0625f}};
  return samples == 2 ? two : samples == 4 ? four : samples == 8 ? eight : one;
}

// ---- Machines are kept, as making one costs more than a small draw ----
static pthread_mutex_t shelf_lock = PTHREAD_MUTEX_INITIALIZER;
static struct { const GxProgram *program; GxMachine *machine; } shelf[32];
static unsigned shelf_turn;
static GxMachine *take(const GxProgram *p, int lanes) {
  GxMachine *m = NULL;
  pthread_mutex_lock(&shelf_lock);
  for (int k = 0; k < 32 && !m; k++) if (shelf[k].program == p && shelf[k].machine->stride >= lanes) m = shelf[k].machine, shelf[k].program = NULL, shelf[k].machine = NULL;
  pthread_mutex_unlock(&shelf_lock);
  if (!m && !(m = apxg_machine(p, lanes))) return NULL;
  m->lanes = lanes;
  m->failed = NULL;
  for (int k = 2; k < 4; k++) m->range[k][0] = m->range[k][1] = 0;  // buffers may have gone since
  memset(m->live, 0, (size_t)m->stride * 2);
  return m;
}
static const char too_large[] = "there is not enough memory to run this shader", endless[] = "a shader ran without coming to an end";
// The time of one draw or dispatch: batches that each end just before they are stopped add up. 60 seconds of those that take more than one are enough.
static bool in_time(uint32_t *slow, const GxMachine *m) { return m->took < apxg_patience / 5 || __atomic_add_fetch(slow, (uint32_t)(m->took * 1000), __ATOMIC_RELAXED) < apxg_patience * 12000; }
static void give(GxMachine *m) {
  if (((size_t)m->program->slots * 4 + m->program->private_bytes) * (size_t)m->stride > 16 << 20) { apxg_machine_free(m); return; }  // too large to be kept
  GxMachine *old = NULL;
  pthread_mutex_lock(&shelf_lock);
  int at = -1;
  for (int k = 0; k < 32 && at < 0; k++) if (!shelf[k].machine) at = k;
  if (at < 0) at = shelf_turn++ & 31, old = shelf[at].machine;
  shelf[at].program = m->program, shelf[at].machine = m;
  pthread_mutex_unlock(&shelf_lock);
  apxg_machine_free(old);
}
void apxg_forget(const GxProgram *p) {
  GxMachine *old[32];
  int n = 0;
  pthread_mutex_lock(&shelf_lock);
  for (int k = 0; k < 32; k++) if (shelf[k].machine && shelf[k].program == p) old[n++] = shelf[k].machine, shelf[k].machine = NULL, shelf[k].program = NULL;
  pthread_mutex_unlock(&shelf_lock);
  while (n--) apxg_machine_free(old[n]);
}
static void fill64(GxMachine *m, int slot, uint64_t v) { uint64_t *c = apxg_longs(m, slot); for (int k = 0; k < m->stride; k++) c[k] = v; }
static void fill(GxMachine *m, int slot, uint32_t v) { uint32_t *c = apxg_column(m, slot); for (int k = 0; k < m->stride; k++) c[k] = v; }
static void tables(GxMachine *m, const GxTable *t) {
  for (int k = 0; k < m->program->nbindings; k++) {
    const GxBinding *b = &m->program->bindings[k];
    if (b->role == GX_IN_BUFFER) fill64(m, b->slot, b->index < 31 ? t->buffers[b->index] : 0);
    else if (b->role == GX_IN_TEXTURE) fill64(m, b->slot, b->index < 128 ? t->textures[b->index] : 0);
    else if (b->role == GX_IN_SAMPLER) fill64(m, b->slot, b->index < 16 ? t->samplers[b->index] : 0);
  }
}

// ---- What the two stages have in common ----
struct GxLink {
  int nvaryings, nclips;               // numbers that go from stage to stage
  struct { int32_t from; uint8_t mode; uint8_t at; } varying[MAX_VARYINGS];  // from: the column of the vertex stage
  int32_t to[MAX_VARYINGS];            // the column of the fragment stage
  int32_t position[4], size, clip[8], layer, viewport;
  bool per_sample;
};
GxLink *apxg_link(const GxProgram *v, const GxProgram *f, char **why) {
  GxLink *l = calloc(1, sizeof *l);
  if (!l) return NULL;
  l->size = l->layer = l->viewport = -1;
  for (int k = 0; k < 4; k++) l->position[k] = -1;
  for (int k = 0; k < 8; k++) l->clip[k] = -1;
  for (int k = 0; k < v->nbindings; k++) {
    const GxBinding *b = &v->bindings[k];
    if (b->role == GX_OUT_POSITION) { if (b->comp < 4) l->position[b->comp] = b->slot; }
    else if (b->role == GX_OUT_POINT_SIZE) l->size = b->slot;
    else if (b->role == GX_OUT_LAYER) l->layer = b->slot;
    else if (b->role == GX_OUT_VIEWPORT) l->viewport = b->slot;
    else if (b->role == GX_OUT_CLIP && b->index < 8) { l->clip[b->index] = b->slot; if ((int)b->index >= l->nclips) l->nclips = (int)b->index + 1; }
  }
  for (int k = 0; f && k < f->nbindings; k++) {
    const GxBinding *b = &f->bindings[k];
    if (b->role == GX_IN_SAMPLE_ID) l->per_sample = true;
    if (b->role != GX_IN_VARYING) continue;
    int from = -1;
    for (int j = 0; j < v->nbindings && from < 0; j++) {
      const GxBinding *o = &v->bindings[j];
      if (o->role == GX_OUT_VARYING && o->comp == b->comp && !strcmp(o->name, b->name)) from = o->slot;
    }
    if (from < 0 || l->nvaryings == MAX_VARYINGS) {
      if (why && asprintf(why, from < 0 ? "Fragment input(s) `%s` mismatching vertex shader output type(s) or not written by vertex shader" : "too many inputs of the fragment stage, at `%s`", b->name) < 0) *why = NULL;
      free(l);
      return NULL;
    }
    if (b->at == 2) l->per_sample = true;
    l->varying[l->nvaryings].from = from;
    l->varying[l->nvaryings].mode = b->cls != GX_FLOAT ? GX_FLAT : b->interpolation;
    l->varying[l->nvaryings].at = b->at;
    l->to[l->nvaryings++] = b->slot;
  }
  return l;
}
void apxg_link_free(GxLink *l) { free(l); }

// ---- Vertices ----
typedef struct { float p[4], size, clip[8]; uint32_t layer, viewport; union { float f; uint32_t u; } v[]; } Vertex;
typedef struct {
  const GxDraw *d;
  size_t vertex_size;
  int nvaryings;
  const char *failed;
  uint32_t slow;                       // milliseconds of long batches
  // Of one instance:
  char *vertices;
  uint32_t nvertices, *index, nindex, instance;
  int samples;
  const float (*sample_at)[2];
  bool monotone;                       // a pixel that is behind now will be behind later
  int bands;
} Job;
static Vertex *vertex(const Job *j, uint32_t k) { return (Vertex *)(void *)(j->vertices + j->vertex_size * k); }

static void fetch(GxMachine *m, const GxAttribute *attributes, const GxLayout *layouts, const GxTable *t, const uint32_t *ids, uint32_t instance, uint32_t base_instance, const uint32_t (*positions)[3]) {
  for (int k = 0; k < m->program->nbindings; k++) {
    const GxBinding *b = &m->program->bindings[k];
    if (b->role != GX_IN_ATTRIBUTE) continue;
    int32_t slots[4] = {-1, -1, -1, -1};
    bool first = true;  // of its attribute: it brings all four numbers. That is not always the one of comp 0, as those that nobody reads are gone
    for (int c = 0; c < m->program->nbindings; c++) {
      const GxBinding *o = &m->program->bindings[c];
      if (o->role != GX_IN_ATTRIBUTE || o->index != b->index) continue;
      if (c < k) first = false;
      if (o->comp < 4) slots[o->comp] = o->slot;
    }
    if (!first) continue;
    static const GxAttribute none;
    const GxAttribute *a = b->index < 31 && attributes[b->index].buffer < 31 ? &attributes[b->index] : &none;
    int size = apxg_attribute_size(a->format);
    const GxLayout *l = &layouts[a->buffer];
    for (int i = 0; i < m->lanes; i++) {
      GxColor c = {.f = {0, 0, 0, b->cls == GX_FLOAT ? 1 : 0}};
      if (b->cls != GX_FLOAT) c.u[3] = 1;
      uint64_t n = l->step == 0 ? 0 : l->step == 2 ? base_instance + (l->rate ? instance / l->rate : 0) : l->step == 5 && positions ? positions[i][0] : l->step == 6 && positions ? positions[i][1] : ids[i];
      uintptr_t at = t->buffers[a->buffer] + a->offset + n * l->stride;
      if (size && t->buffers[a->buffer]) {
        uint8_t raw[16] = {0};
        if (apxg_reachable(at, (size_t)size)) memcpy(raw, (void *)at, (size_t)size);
        else apxg_gap("Metal: a vertex lies beyond its buffer: it reads as 0");
        GxClass cls = apxg_attribute_load(a->format, raw, &c);
        if (b->cls == GX_FLOAT && cls != GX_FLOAT) for (int q = 0; q < 4; q++) c.f[q] = cls == GX_UINT ? (float)c.u[q] : (float)c.i[q];
      }
      for (int q = 0; q < 4; q++) if (slots[q] >= 0) apxg_column(m, slots[q])[i] = c.u[q];
    }
  }
}
static void shade_vertices(Job *j, const uint32_t *ids, uint32_t n, uint32_t instance) {
  const GxDraw *d = j->d;
  const GxLink *l = d->link;
  GxMachine *m = take(d->vertex, LANES);
  if (!m) { j->failed = too_large; return; }
  tables(m, &d->vertex_table);
  for (uint32_t from = 0; from < n; from += LANES) {
    int count = n - from < LANES ? (int)(n - from) : LANES;
    m->lanes = count;
    memset(m->live, 1, (size_t)count);
    memset(m->killed, 0, (size_t)count);
    for (int k = 0; k < d->vertex->nbindings; k++) {
      const GxBinding *b = &d->vertex->bindings[k];
      uint32_t *c = apxg_column(m, b->slot);
      if (b->role == GX_IN_VERTEX_ID) memcpy(c, ids + from, (size_t)count * 4);
      else if (b->role == GX_IN_INSTANCE_ID) fill(m, b->slot, instance + d->base_instance);
      else if (b->role == GX_IN_BASE_INSTANCE) fill(m, b->slot, d->base_instance);
      else if (b->role == GX_IN_BASE_VERTEX) fill(m, b->slot, d->indices ? (uint32_t)d->base_vertex : d->start);
    }
    fetch(m, d->attributes, d->layouts, &d->vertex_table, ids + from, instance, d->base_instance, NULL);
    apxg_run(m);
    if (m->failed) { j->failed = m->failed; break; }
    if (!in_time(&j->slow, m)) { j->failed = endless; break; }
    for (int i = 0; i < count; i++) {
      Vertex *v = vertex(j, from + (uint32_t)i);
      for (int k = 0; k < 4; k++) v->p[k] = l->position[k] >= 0 ? apxg_floats(m, l->position[k])[i] : k == 3;
      v->size = l->size >= 0 ? apxg_floats(m, l->size)[i] : 1;
      for (int k = 0; k < l->nclips; k++) v->clip[k] = l->clip[k] >= 0 ? apxg_floats(m, l->clip[k])[i] : 0;
      v->layer = l->layer >= 0 ? apxg_column(m, l->layer)[i] : 0;
      v->viewport = l->viewport >= 0 ? apxg_column(m, l->viewport)[i] : 0;
      for (int k = 0; k < l->nvaryings; k++) v->v[k].u = apxg_column(m, l->varying[k].from)[i];
    }
  }
  give(m);
}

// ---- Pixels ----
typedef struct { double a, b, c; } Plane;  // a * x + b * y + c, from the corner of the pixel of the first vertex
typedef struct {
  Job *j;
  int top, bottom;                     // the rows of this band
  GxMachine *m;                        // NULL without a fragment stage
  int n;                               // quads
  int x[QUADS], y[QUADS];
  uint32_t cover[LANES];               // samples
  float z[LANES][8];
  bool front[LANES];
  uint32_t layer;
  uint64_t passed;
  const char *failed;
  // Of the primitive that is filled:
  double ox, oy;
  Plane pw, pz, pv[MAX_VARYINGS];
  int own[128], nown;                   // the inputs that are set for each pixel, besides those from the vertices
  bool reads;                          // it reads what is there
  const Vertex *flat;
  bool facing, is_point;
  uint32_t primitive;
  float point[3];                      // left, top, size
  // What saves work, without another result:
  bool needs_z;                        // somebody looks at the depth
  bool settled;                        // the comparison before the function runs is the only one: this draw leaves the depth as it is
  bool only_depth;                     // which is a float, and the stencil lets everything through as it is
  bool with_stencil;                   // the depth is a float or not there, and the stencil has work
  struct { int held; bool ok; uint8_t next[3]; } known[2];  // by the side: what the stencil does with the value it met last; next: when the stencil, the depth or nothing refuses
  bool plain;                          // the fragment function gives the same for every pixel: it runs once
  int ran;                             // 1: it did, 2: the tables below are made as well
  uint32_t filled;                     // pixels since then
  GxColor once[9];
  uint32_t targets;                    // bits: which colours it gives, and somebody takes
  uint8_t (*table)[4][256];            // by the target: what becomes of each byte of a pixel
  uint32_t tabled, same;               // bits: the targets that have a table, and those of them where it does not matter what was there
  uint32_t value[8];                   // what they become then
} Fill;

static float blend_factor(int f, int c, const GxColor *s, const GxColor *s1, const GxColor *d, const float *k) {
  switch (f) {
    case 0: return 0;
    case 1: return 1;
    case 2: return s->f[c];
    case 3: return 1 - s->f[c];
    case 4: return s->f[3];
    case 5: return 1 - s->f[3];
    case 6: return d->f[c];
    case 7: return 1 - d->f[c];
    case 8: return d->f[3];
    case 9: return 1 - d->f[3];
    case 10: return c == 3 ? 1 : fminf(s->f[3], 1 - d->f[3]);
    case 11: return k[c];
    case 12: return 1 - k[c];
    case 13: return k[3];
    case 14: return 1 - k[3];
    case 15: return s1->f[c];
    case 16: return 1 - s1->f[c];
    case 17: return s1->f[3];
    case 18: return 1 - s1->f[3];
    default: return 1;
  }
}
static float blend_op(int op, float s, float d, float sf, float df) {
  // Keep the product rounding identical to the four-channel path below.
  // Otherwise arm64 can fuse a different multiply into each addition.
  float source = s * sf, destination = d * df;
  switch (op) {
    case 1: return source - destination;
    case 2: return destination - source;
    case 3: return fminf(s, d);
    case 4: return fmaxf(s, d);
    default: return source + destination;
  }
}
typedef float Four __attribute__((vector_size(16)));
typedef int32_t FourInts __attribute__((vector_size(16)));
typedef uint8_t FourBytes __attribute__((vector_size(4)));
static void put_color(const GxDraw *d, int n, uint8_t *at, const GxColor *in, const GxColor *second) {
  const GxFormat *f = d->color[n].texture->format;
  const GxBlend *b = &d->blend[n];
  // What most are: four bytes, and a colour that was multiplied by its alpha goes over what is there, or replaces it. The sums are those below.
  if ((f->number == 80 || f->number == 70) && b->mask == 15 && (!b->blend || (!b->rgb_op && !b->alpha_op && b->src_rgb == 1 && b->src_alpha == 1 && (b->dst_rgb == 5 || b->dst_rgb == 0) && b->dst_alpha == b->dst_rgb))) {
    Four v = f->bgra ? (Four){in->f[2], in->f[1], in->f[0], in->f[3]} : (Four){in->f[0], in->f[1], in->f[2], in->f[3]};
    // Between 0 and 1, by the bits, which order floats as they order integers; what is no number is 0.
    const FourInts bits = (FourInts)v, unit = {0x3f800000, 0x3f800000, 0x3f800000, 0x3f800000};
#define UNIT(x) ((((x) & ((x) < unit)) | (unit & ((x) >= unit))))
    v = (Four)(UNIT(bits) & (bits > 0) & (bits <= 0x7f800000));
    if (b->blend && b->dst_rgb == 5 && v[3] < 1) {
      Four destination = (Four){gx_byte[at[0]], gx_byte[at[1]], gx_byte[at[2]], gx_byte[at[3]]} * (1 - v[3]);
      v += destination;
      v = (Four)UNIT((FourInts)v);
    }
    FourBytes out = __builtin_convertvector(__builtin_convertvector(v * 255 + 0.5f, FourInts), FourBytes);
    memcpy(at, &out, 4);
    return;
  }
  GxColor c = *in;
  if (!b->mask) return;
  if (f->cls == GX_FLOAT && b->blend && apxg_fixed(f)) {  // a target of 0...1 blends numbers of 0...1
    for (int k = 0; k < 4; k++) c.f[k] = c.f[k] > 0 ? c.f[k] < 1 ? c.f[k] : 1 : 0;
  }
  GxColor limited = c;
  in = &limited;
  if (f->cls == GX_FLOAT && b->blend) {
    GxColor old;
    apxg_load(f, at, &old);
    for (int k = 0; k < 4; k++) {
      bool alpha = k == 3;
      c.f[k] = blend_op(alpha ? b->alpha_op : b->rgb_op, in->f[k], old.f[k], blend_factor(alpha ? b->src_alpha : b->src_rgb, k, in, second, &old, d->blend_color),
                        blend_factor(alpha ? b->dst_alpha : b->dst_rgb, k, in, second, &old, d->blend_color));
    }
  }
  if (b->mask != 15) {  // MTLColorWriteMask: red 8, green 4, blue 2, alpha 1
    GxColor old;
    apxg_load(f, at, &old);
    for (int k = 0; k < 4; k++) if (!(b->mask >> (3 - k) & 1)) c.u[k] = old.u[k];
  }
  apxg_store(f, at, &c);
}
static uint8_t stencil_op(int op, uint8_t v, uint32_t reference) {
  switch (op) {
    case 1: return 0;
    case 2: return (uint8_t)reference;
    case 3: return v == 255 ? v : (uint8_t)(v + 1);
    case 4: return v ? (uint8_t)(v - 1) : v;
    case 5: return (uint8_t)~v;
    case 6: return (uint8_t)(v + 1);
    case 7: return (uint8_t)(v - 1);
    default: return v;
  }
}
static uint8_t *target_at(const GxTarget *t, uint32_t layer, int x, int y, int s) { return apxg_texel(t->texture, t->level, (uint32_t)x, (uint32_t)y, t->slice + layer, (unsigned)s); }
// Depth and stencil of one sample: whether it stays.
static bool test(const GxDraw *d, uint32_t layer, int x, int y, int s, float z, bool front) {
  bool ok = true;
  const GxStencil *st = front ? &d->front : &d->back;
  uint8_t *byte = NULL, held = 0;
  if (d->stencil_test && d->stencil.texture) {
    byte = apxg_stencil_at(d->stencil.texture->format, target_at(&d->stencil, layer, x, y, s));
    held = *byte;
    ok = apxg_compare(st->compare, (float)(st->reference & st->read & 255), (float)(held & st->read));
  }
  int op = ok ? st->pass : st->fail;
  if (ok && d->depth.texture) {
    const GxFormat *f = d->depth.texture->format;
    uint8_t *at = target_at(&d->depth, layer, x, y, s);
    if (d->depth_compare != 7) {
      if (f->bytes == 2 || f->number == 255) {  // compared as they are stored
        uint8_t own[8] = {0};
        apxg_store_depth(f, own, z);
        z = apxg_load_depth(f, own);
      }
      ok = apxg_compare(d->depth_compare, z, apxg_load_depth(f, at));
    }
    if (!ok) op = st->depth_fail;
    else if (d->depth_write) apxg_store_depth(f, at, z);
  }
  if (byte) *byte = (uint8_t)((held & ~st->write) | (stencil_op(op, held, st->reference) & st->write));
  return ok;
}
// Whether a batch of this draw was stopped, here or in another band: then nothing more is drawn.
static bool stopped(const Fill *f) { return f->failed || __atomic_load_n(&f->j->failed, __ATOMIC_RELAXED); }
// Colours of one pixel, for the samples in `cover`. They lie one after the other, and mostly hold the same: then it is worked out once.
static void put_samples(const GxDraw *d, int n, uint8_t *at, uint32_t cover, int samples, const GxColor *in, const GxColor *second) {
  const size_t bytes = d->color[n].texture->format->bytes;
  if (bytes == 4 && samples == 4 && cover == 15) {
    uint32_t *held = (uint32_t *)(void *)at;
    if (held[0] == held[1] && held[1] == held[2] && held[2] == held[3]) { put_color(d, n, at, in, second); held[1] = held[2] = held[3] = held[0]; return; }
  } else if (samples > 1 && cover == (1u << samples) - 1 && !memcmp(at, at + bytes, bytes * (size_t)(samples - 1))) {
    put_color(d, n, at, in, second);
    for (int s = 1; s < samples; s++) memcpy(at + bytes * (size_t)s, at, bytes);
    return;
  }
  for (int s = 0; s < samples; s++) if (cover >> s & 1) put_color(d, n, at + bytes * (size_t)s, in, second);
}
// A function that gives one colour: what is there already goes through a table for each byte, made by the way that all others take.
static bool bytewise(const GxDraw *d, int n) {
  const GxFormat *f = d->color[n].texture->format;
  const GxBlend *b = &d->blend[n];
  const int factors[] = {b->src_rgb, b->dst_rgb, b->src_alpha, b->dst_alpha};
  if (f->bytes != 4 || f->comps != 4 || (f->number != 70 && f->number != 71 && f->number != 80 && f->number != 81)) return false;
  for (int k = 0; b->blend && k < 4; k++) if (factors[k] >= 8 && factors[k] <= 10) return false;  // these look at another byte
  return true;
}
static void make_tables(Fill *f) {
  const GxDraw *d = f->j->d;
  f->ran = 2;
  for (int n = 0; n < 8; n++) if (f->targets >> n & 1 && bytewise(d, n)) {
    if (!f->table && !(f->table = malloc(sizeof *f->table * 8))) return;
    bool same = true;
    for (int v = 0; v < 256; v++) {
      uint8_t pixel[4] = {(uint8_t)v, (uint8_t)v, (uint8_t)v, (uint8_t)v};
      put_color(d, n, pixel, &f->once[n], &f->once[8]);
      for (int k = 0; k < 4; k++) f->table[n][k][v] = pixel[k], same &= pixel[k] == f->table[n][k][0];
    }
    f->tabled |= 1u << n;
    if (same) { f->same |= 1u << n; for (int k = 0; k < 4; k++) ((uint8_t *)&f->value[n])[k] = f->table[n][k][0]; }
  }
}
static void plain_pixel(Fill *f, int x, int y, uint32_t cover) {
  const GxDraw *d = f->j->d;
  const int samples = f->j->samples;
  f->passed += (uint64_t)__builtin_popcount(cover);
  if (f->ran == 1 && ++f->filled > 1024) make_tables(f);
  for (uint32_t left = f->targets; left; left &= left - 1) {
    int n = __builtin_ctz(left);
    uint8_t *at = target_at(&d->color[n], f->layer, x, y, 0);
    if (!(f->tabled >> n & 1)) { put_samples(d, n, at, cover, samples, &f->once[n], &f->once[8]); continue; }
    uint32_t *held = (uint32_t *)(void *)at;
    if (f->same >> n & 1) { for (int s = 0; s < samples; s++) if (cover >> s & 1) held[s] = f->value[n]; continue; }
    uint32_t was = 0, is = 0;
    bool any = false;
    for (int s = 0; s < samples; s++) if (cover >> s & 1) {
      if (!any || held[s] != was) {
        any = true, was = held[s];
        uint8_t (*t)[256] = f->table[n];
        is = t[0][was & 255] | (uint32_t)t[1][was >> 8 & 255] << 8 | (uint32_t)t[2][was >> 16 & 255] << 16 | (uint32_t)t[3][was >> 24] << 24;
      }
      held[s] = is;
    }
  }
}
// Runs it for the first quad, of which nothing depends on where it is.
static bool run_plain(Fill *f) {
  const GxDraw *d = f->j->d;
  const GxProgram *p = d->fragment;
  f->m->lanes = 4;
  memset(f->m->live, 1, 4);
  memset(f->m->killed, 0, 4);
  apxg_run(f->m);
  if (f->m->failed) f->failed = f->m->failed;
  else if (!in_time(&f->j->slow, f->m)) f->failed = endless;
  if (f->failed) { __atomic_store_n(&f->j->failed, f->failed, __ATOMIC_RELAXED); return false; }
  memset(f->once, 0, sizeof f->once);
  for (int k = 0; k < p->nbindings; k++) {
    const GxBinding *b = &p->bindings[k];
    if (b->role != GX_OUT_COLOR || b->index > 8 || b->comp > 3) continue;
    f->once[b->index].u[b->comp] = apxg_column(f->m, b->slot)[0];
    if (!b->comp && b->index < 8 && d->color[b->index].texture && d->blend[b->index].mask) f->targets |= 1u << b->index;
  }
  if (d->alpha_to_one) for (int n = 0; n < 9; n++) f->once[n].f[3] = 1;
  f->ran = 1;
  return true;
}
static bool is_plain(const GxDraw *d) {
  const GxProgram *p = d->fragment;
  if (!p || p->kills || p->writes_memory || p->writes_depth || p->early_tests || d->alpha_to_coverage || !d->link || d->link->per_sample) return false;
  for (int k = 0; k < p->nbindings; k++) switch (p->bindings[k].role) {
    case GX_IN_BUFFER: case GX_IN_TEXTURE: case GX_IN_SAMPLER: case GX_IN_SAMPLER_CONSTANT: case GX_OUT_COLOR: break;
    default: return false;
  }
  return true;
}
// The same as test() for the samples of one pixel, with the stencil's sums kept for the value met last, as whole areas hold one.
static uint32_t stenciled(Fill *f, const GxDraw *d, int x, int y, uint32_t cover, const float *z, bool front) {
  const GxFormat *kept = d->stencil.texture->format;
  const GxStencil *st = front ? &d->front : &d->back;
  const size_t step = kept->bytes, deep = d->depth.texture ? d->depth.texture->format->bytes : 0;
  uint8_t *byte = apxg_stencil_at(kept, target_at(&d->stencil, f->layer, x, y, 0));
  uint8_t *at = deep && (d->depth_compare != 7 || d->depth_write) ? target_at(&d->depth, f->layer, x, y, 0) : NULL;
  const int c = d->depth_compare;
  // Four samples that all hold the same depth and stencil, in eight bytes each, and stand as far as each other: one is worked out, for all.
  const bool four = step == 8 && cover == 15 && f->j->samples == 4 && (!at || (at == byte - 4 && !memcmp(&z[1], &z[0], 12)));
  uint64_t *all = (uint64_t *)(void *)(byte - 4);
  const bool one = four && all[0] == all[1] && all[1] == all[2] && all[2] == all[3];
  for (uint32_t left = one ? 1 : cover; left; left &= left - 1) {
    const int s = __builtin_ctz(left);
    const uint8_t held = byte[step * (size_t)s];
    if (f->known[front].held != held) {
      f->known[front].held = held;
      f->known[front].ok = apxg_compare(st->compare, (float)(st->reference & st->read & 255), (float)(held & st->read));
      for (int k = 0; k < 3; k++) f->known[front].next[k] = (uint8_t)((held & ~st->write) | (stencil_op(k == 0 ? st->fail : k == 1 ? st->depth_fail : st->pass, held, st->reference) & st->write));
    }
    int end = f->known[front].ok ? 2 : 0;
    if (end && at) {
      float there;
      memcpy(&there, at + deep * (size_t)s, 4);
      if (!(c == 7 || (c == 5 ? z[s] != there : (c & 1 && z[s] < there) || (c & 2 && z[s] == there) || (c & 4 && z[s] > there)))) end = 1;
      else if (d->depth_write) memcpy(at + deep * (size_t)s, &z[s], 4);
    }
    if (f->known[front].next[end] != held) byte[step * (size_t)s] = f->known[front].next[end];
    if (end != 2) cover &= one ? 0 : ~(1u << s);
  }
  if (one) all[1] = all[2] = all[3] = all[0];
  return cover;
}
// The samples in `cover` that stay. Mostly it is a depth held as a float, and a stencil that lets everything through.
static uint32_t tested(Fill *f, const GxDraw *d, int x, int y, uint32_t cover, const float *z, bool front) {
  const int samples = f->j->samples;
  if (f->with_stencil) return stenciled(f, d, x, y, cover, z, front);
  if (!f->only_depth) {
    for (int s = 0; s < samples; s++) if (cover >> s & 1 && !test(d, f->layer, x, y, s, z[s], front)) cover &= ~(1u << s);
    return cover;
  }
  const size_t bytes = d->depth.texture->format->bytes;
  uint8_t *at = target_at(&d->depth, f->layer, x, y, 0);
  uint32_t less = 0, equal = 0, more = 0;
  bool one = true;  // all samples stand as far as the first, and so does what is there
  for (int s = 1; one && s < samples; s++) one = !memcmp(&z[s], &z[0], 4) && !memcmp(at + bytes * (size_t)s, at, 4);
  if (one) {
    float held;
    memcpy(&held, at, 4);
    if (z[0] < held) less = ~0u; else if (z[0] == held) equal = ~0u; else if (z[0] > held) more = ~0u;
  } else for (int s = 0; s < samples; s++) {
    float held;
    memcpy(&held, at + bytes * (size_t)s, 4);
    less |= (uint32_t)(z[s] < held) << s, equal |= (uint32_t)(z[s] == held) << s, more |= (uint32_t)(z[s] > held) << s;
  }
  const int c = d->depth_compare;  // never, less, equal, less or equal, greater, not equal, greater or equal, always
  cover &= c == 7 ? ~0u : c == 5 ? ~equal : (c & 1 ? less : 0) | (c & 2 ? equal : 0) | (c & 4 ? more : 0);
  if (d->depth_write) for (int s = 0; s < samples; s++) if (cover >> s & 1) memcpy(at + bytes * (size_t)s, &z[s], 4);
  return cover;
}
static void flush(Fill *f) {
  if (!f->n) return;
  if (stopped(f)) { f->n = 0; return; }
  const GxDraw *d = f->j->d;
  const GxProgram *p = d->fragment;
  int lanes = f->n * 4, samples = f->j->samples;
  int32_t color[9][4], depth = -1, stencil = -1, mask = -1;
  memset(color, -1, sizeof color);
  if (p) {
    f->m->lanes = lanes;
    memset(f->m->live, 1, (size_t)lanes);
    for (int i = 0; i < lanes; i++) f->m->killed[i] = !f->cover[i];
    apxg_run(f->m);
    if (f->m->failed) f->failed = f->m->failed;
    else if (!in_time(&f->j->slow, f->m)) f->failed = endless;
    if (f->failed) { __atomic_store_n(&f->j->failed, f->failed, __ATOMIC_RELAXED); f->n = 0; return; }
    for (int k = 0; k < p->nbindings; k++) {
      const GxBinding *b = &p->bindings[k];
      if (b->role == GX_OUT_COLOR) { if (b->index < 9 && b->comp < 4) color[b->index][b->comp] = b->slot; }
      else if (b->role == GX_OUT_DEPTH) depth = b->slot;
      else if (b->role == GX_OUT_STENCIL) stencil = b->slot;
      else if (b->role == GX_OUT_SAMPLE_MASK) mask = b->slot;
    }
  }
  bool early = p && p->early_tests;
  for (int i = 0; i < lanes; i++) {
    uint32_t cover = f->cover[i];
    if (!cover || (p && f->m->killed[i])) continue;
    int x = f->x[i / 4] + (i & 1), y = f->y[i / 4] + (i >> 1 & 1);
    if (mask >= 0) cover &= apxg_column(f->m, mask)[i];
    GxColor c[9];
    memset(&c[8], 0, sizeof c[8]);  // the second colour, which not every function gives
    for (int n = 0; n < 9; n++) if (color[n][0] >= 0) for (int k = 0; k < 4; k++) c[n].u[k] = color[n][k] >= 0 ? apxg_column(f->m, color[n][k])[i] : 0;
    if (d->alpha_to_coverage && color[0][0] >= 0) {
      int keep = (int)(fminf(fmaxf(c[0].f[3], 0), 1) * (float)samples + 0.5f);
      cover &= (1u << keep) - 1;
    }
    if (d->alpha_to_one) for (int n = 0; n < 9; n++) c[n].f[3] = 1;
    if (!early && depth < 0 && stencil < 0) { if (f->needs_z && !f->settled) cover = tested(f, d, x, y, cover, f->z[i], f->front[i]); }
    else if (!early) for (int s = 0; s < samples; s++) if (cover >> s & 1) {
      float z = depth >= 0 ? fminf(fmaxf(apxg_floats(f->m, depth)[i], 0), 1) : f->z[i][s];
      GxDraw own;
      const GxDraw *use = d;
      if (stencil >= 0) own = *d, own.front.reference = own.back.reference = apxg_column(f->m, stencil)[i], use = &own;
      if (!test(use, f->layer, x, y, s, z, f->front[i])) cover &= ~(1u << s);
    }
    f->passed += (uint64_t)__builtin_popcount(cover);
    for (int n = 0; cover && n < 8; n++) if (color[n][0] >= 0 && d->color[n].texture) put_samples(d, n, target_at(&d->color[n], f->layer, x, y, 0), cover, samples, &c[n], &c[8]);
  }
  f->n = 0;
}
static inline float at_plane(const Plane *p, double x, double y) { return (float)(p->a * x + p->b * y + p->c); }

// Takes in a quad of which the samples in `cover` are inside.
static void quad(Fill *f, int x, int y, uint32_t cover[4]) {
  if (f->failed) return;
  const Job *j = f->j;
  const GxDraw *d = j->d;
  const GxProgram *p = d->fragment;
  int samples = j->samples;
  float z[4][8];
  bool early = p && p->early_tests, any = !f->needs_z, level = f->pz.a == 0 && f->pz.b == 0;
  if (level && f->needs_z) {
    float v = (float)f->pz.c;
    v = v > 0 ? v < 1 ? v : 1 : 0;
    for (int i = 0; i < 4; i++) for (int s = 0; s < samples; s++) z[i][s] = v;
  }
  if (f->settled) for (int i = 0; i < 4; i++) {
    if (!level && cover[i]) for (int s = 0; s < samples; s++) {
      const float *at = j->sample_at[s];
      float v = at_plane(&f->pz, x + (i & 1) + at[0] - f->ox, y + (i >> 1) + at[1] - f->oy);
      z[i][s] = v > 0 ? v < 1 ? v : 1 : 0;
    }
    if (cover[i]) cover[i] = tested(f, d, x + (i & 1), y + (i >> 1), cover[i], z[i], f->facing);
    any |= cover[i] != 0;
  }
  else for (int i = 0; f->needs_z && i < 4; i++) {
    for (int s = 0; s < samples; s++) if (cover[i] >> s & 1) {
      const float *at = j->sample_at[s];
      float v = level ? (float)f->pz.c : at_plane(&f->pz, x + (i & 1) + at[0] - f->ox, y + (i >> 1) + at[1] - f->oy);
      z[i][s] = v = v > 0 ? v < 1 ? v : 1 : 0;
      if (early ? !test(d, f->layer, x + (i & 1), y + (i >> 1), s, v, f->facing)
                : j->monotone && !apxg_compare(d->depth_compare, v, apxg_load_depth(d->depth.texture->format, target_at(&d->depth, f->layer, x + (i & 1), y + (i >> 1), s)))) cover[i] &= ~(1u << s);
    }
    any |= cover[i] != 0;
  }
  if (!any) return;
  if (!p) {
    for (int i = 0; i < 4; i++) if (cover[i]) {
      if (f->needs_z && !f->settled) cover[i] = tested(f, d, x + (i & 1), y + (i >> 1), cover[i], z[i], f->facing);
      f->passed += (uint64_t)__builtin_popcount(cover[i]);
    }
    return;
  }
  if (f->plain) {
    if (!f->ran && !run_plain(f)) return;
    for (int i = 0; i < 4; i++) {
      if (f->needs_z && !f->settled && cover[i]) cover[i] = tested(f, d, x + (i & 1), y + (i >> 1), cover[i], z[i], f->facing);
      if (cover[i]) plain_pixel(f, x + (i & 1), y + (i >> 1), cover[i]);
    }
    return;
  }
  double ax[MAX_VARYINGS][2], by[MAX_VARYINGS][2];
  const bool usual = p && !(d->link && d->link->per_sample), upright = f->pw.a == 0 && f->pw.b == 0;
  float same_w = upright ? 1 / (float)f->pw.c : 0;
  if (usual) for (int k = 0; k < d->link->nvaryings; k++) if (d->link->varying[k].mode != GX_FLAT) for (int i = 0; i < 2; i++)
    ax[k][i] = f->pv[k].a * (x + i - f->ox + 0.5), by[k][i] = f->pv[k].b * (y + i - f->oy + 0.5);
  int times = d->link && d->link->per_sample ? samples : 1;  // once for every sample, or once for the pixel
  for (int turn = 0; turn < times; turn++) {
    uint32_t mine[4];
    for (int i = 0; i < 4; i++) mine[i] = times > 1 ? cover[i] & 1u << turn : cover[i];
    if (!(mine[0] | mine[1] | mine[2] | mine[3])) continue;
    if (f->reads) for (int q = 0; q < f->n; q++) if (f->x[q] == x && f->y[q] == y) { flush(f); break; }
    if (f->n == QUADS) flush(f);
    int q = f->n++, base = q * 4;
    f->x[q] = x, f->y[q] = y;
    for (int i = 0; i < 4; i++) {
      int lane = base + i;
      f->cover[lane] = mine[i];
      f->front[lane] = f->facing;
      if (f->needs_z && !f->settled) memcpy(f->z[lane], z[i], sizeof z[i]);
      if (!p) continue;
      double px = x + (i & 1) - f->ox, py = y + (i >> 1) - f->oy;
      double cx = px + 0.5, cy = py + 0.5;  // the centre, or the sample
      if (times > 1) cx = px + j->sample_at[turn][0], cy = py + j->sample_at[turn][1];
      float iw = upright ? (float)f->pw.c : at_plane(&f->pw, cx, cy), w = upright ? same_w : 1 / iw;
      const GxLink *l = d->link;
      const bool middles = times == 1 && samples > 1 && mine[i] && mine[i] != (1u << samples) - 1;
      for (int k = 0; k < l->nvaryings; k++) {
        uint32_t *c = apxg_column(f->m, l->to[k]);
        int mode = l->varying[k].mode;
        if (mode == GX_FLAT) { c[lane] = f->flat->v[k].u; continue; }
        if (usual && !(middles && l->varying[k].at == 1)) {
          float v = (float)(ax[k][i & 1] + by[k][i >> 1] + f->pv[k].c);
          ((float *)c)[lane] = mode == GX_PERSPECTIVE && w != 1 ? v * w : v;
          continue;
        }
        double vx = cx, vy = cy;
        float vw = w;
        if (middles && l->varying[k].at == 1) {  // the middle of the samples that are inside
          double sx = 0, sy = 0;
          int n = 0;
          for (int s = 0; s < samples; s++) if (mine[i] >> s & 1) sx += j->sample_at[s][0], sy += j->sample_at[s][1], n++;
          vx = px + sx / n, vy = py + sy / n, vw = 1 / at_plane(&f->pw, vx, vy);
        }
        float v = at_plane(&f->pv[k], vx, vy);
        ((float *)c)[lane] = mode == GX_PERSPECTIVE ? v * vw : v;
      }
      for (int q = 0; q < f->nown; q++) {
        const GxBinding *b = &p->bindings[f->own[q]];
        uint32_t *c = apxg_column(f->m, b->slot);
        float *g = (float *)c;
        switch (b->role) {
          case GX_IN_POSITION: g[lane] = b->comp == 0 ? (float)(cx + f->ox) : b->comp == 1 ? (float)(cy + f->oy) : b->comp == 2 ? at_plane(&f->pz, cx, cy) : iw; break;
          case GX_IN_FRONT_FACING: c[lane] = f->facing; break;
          case GX_IN_POINT_COORD: g[lane] = f->is_point ? ((float)(b->comp ? cy + f->oy : cx + f->ox) - f->point[b->comp & 1]) / f->point[2] : 0; break;
          case GX_IN_SAMPLE_ID: c[lane] = (uint32_t)turn; break;
          case GX_IN_SAMPLE_MASK: c[lane] = mine[i]; break;
          case GX_IN_PRIMITIVE_ID: c[lane] = f->primitive; break;
          case GX_IN_LAYER: c[lane] = f->layer; break;
          case GX_IN_COLOR: {
            GxColor held = {.u = {0, 0, 0, 0}};
            const GxTarget *t = &d->color[b->index & 7];
            int cxi = x + (i & 1), cyi = y + (i >> 1);
            if (t->texture && (uint32_t)cxi < d->width && (uint32_t)cyi < d->height) apxg_load(t->texture->format, target_at(t, f->layer, cxi, cyi, turn), &held);
            c[lane] = held.u[b->comp & 3];
            break;
          }
          default: break;
        }
      }
    }
  }
}

typedef struct { int x0, y0, x1, y1; } Box;  // of pixels, without the last
static Box box_of(const Fill *f, uint32_t viewport) {
  const GxDraw *d = f->j->d;
  Box b = {0, f->top, (int)d->width, f->bottom};
  if (d->nscissors) {
    const GxScissor *s = &d->scissors[viewport < (uint32_t)d->nscissors ? viewport : 0];
    int64_t right = (int64_t)s->x + s->width, bottom = (int64_t)s->y + s->height;
    if (s->x > (uint32_t)b.x0) b.x0 = s->x < d->width ? (int)s->x : (int)d->width;
    if (s->y > (uint32_t)b.y0) b.y0 = s->y < d->height ? (int)s->y : (int)d->height;
    if (right < b.x1) b.x1 = (int)right;
    if (bottom < b.y1) b.y1 = (int)bottom;
  }
  return b;
}
typedef struct { double x, y, z, iw; const Vertex *v; } Corner;  // on the screen
static Corner corner(const GxDraw *d, const Vertex *v) {
  const GxViewport *p = &d->viewports[v->viewport < (uint32_t)d->nviewports ? v->viewport : 0];
  double iw = 1.0 / v->p[3];
  Corner c = {p->x + (v->p[0] * iw * 0.5 + 0.5) * p->width, p->y + (0.5 - v->p[1] * iw * 0.5) * p->height, p->near + v->p[2] * iw * (p->far - p->near), iw, v};
  c.x = rint(c.x * SUB) / SUB, c.y = rint(c.y * SUB) / SUB;
  return c;
}
static Plane plane(const Corner *c, double v0, double v1, double v2, double area) {
  double x1 = c[1].x - c[0].x, y1 = c[1].y - c[0].y, x2 = c[2].x - c[0].x, y2 = c[2].y - c[0].y, d1 = v1 - v0, d2 = v2 - v0;
  return (Plane){(d1 * y2 - d2 * y1) / area, (d2 * x1 - d1 * x2) / area, v0};
}
static void constant_planes(Fill *f, const Corner *c) {
  f->ox = c->x, f->oy = c->y;
  f->pw = (Plane){0, 0, c->iw}, f->pz = (Plane){0, 0, c->z};
  const GxLink *l = f->j->d->link;
  for (int k = 0; l && k < l->nvaryings; k++) f->pv[k] = (Plane){0, 0, c->v->v[k].f * (l->varying[k].mode == GX_PERSPECTIVE ? c->iw : 1)};
}
static void on_layer(Fill *f, const Vertex *v) {
  uint32_t layer = v->layer < f->j->d->layers ? v->layer : 0;
  if (layer != f->layer) flush(f), f->layer = layer;
}
static void line(Fill *f, const Vertex *a, const Vertex *b);
static void triangle(Fill *f, const Vertex *va, const Vertex *vb, const Vertex *vc, const Vertex *flat) {
  const GxDraw *d = f->j->d;
  Corner c[3] = {corner(d, va), corner(d, vb), corner(d, vc)};
  double area = (c[1].x - c[0].x) * (c[2].y - c[0].y) - (c[2].x - c[0].x) * (c[1].y - c[0].y);  // more than 0: clockwise as seen, as y goes down
  if (!(area != 0) || !isfinite(area)) return;
  bool front = (area > 0) == d->front_clockwise;
  if (d->cull == (front ? 1 : 2)) return;
  f->facing = front;
  f->flat = flat;
  f->is_point = false;
  on_layer(f, va);
  if (d->lines) { line(f, va, vb); line(f, vb, vc); line(f, vc, va); return; }
  f->ox = c[0].x, f->oy = c[0].y;
  f->pw = plane(c, c[0].iw, c[1].iw, c[2].iw, area);
  f->pz = plane(c, c[0].z, c[1].z, c[2].z, area);
  if (d->bias != 0 || d->bias_slope != 0) {
    double most = fmax(c[0].z, fmax(c[1].z, c[2].z)), unit = d->depth.texture && d->depth.texture->format->bytes == 2 ? 1 / 65535.0 : d->depth.texture && d->depth.texture->format->number == 255 ? 1 / 16777215.0 : ldexp(1, ilogb(fmax(most, 1e-30)) - 23);
    double by = d->bias * unit + d->bias_slope * fmax(fabs(f->pz.a), fabs(f->pz.b));
    if (d->bias_clamp > 0) by = fmin(by, d->bias_clamp); else if (d->bias_clamp < 0) by = fmax(by, d->bias_clamp);
    f->pz.c += by;
  }
  const GxLink *l = d->link;
  for (int k = 0; l && k < l->nvaryings; k++) {
    bool deep = l->varying[k].mode == GX_PERSPECTIVE;
    if (l->varying[k].mode != GX_FLAT)
      f->pv[k] = plane(c, c[0].v->v[k].f * (deep ? c[0].iw : 1), c[1].v->v[k].f * (deep ? c[1].iw : 1), c[2].v->v[k].f * (deep ? c[2].iw : 1), area);
  }
  // Edges in 256ths: inside is where all three are more than 0, or 0 on a top or a left edge.
  int64_t X[3], Y[3];
  for (int k = 0; k < 3; k++) { int from = area > 0 ? k : (3 - k) % 3; X[k] = (int64_t)llrint(c[from].x * SUB), Y[k] = (int64_t)llrint(c[from].y * SUB); }
  Box b = box_of(f, va->viewport);
  int64_t least_x = X[0], most_x = X[0], least_y = Y[0], most_y = Y[0];
  for (int k = 1; k < 3; k++) { least_x = X[k] < least_x ? X[k] : least_x; most_x = X[k] > most_x ? X[k] : most_x; least_y = Y[k] < least_y ? Y[k] : least_y; most_y = Y[k] > most_y ? Y[k] : most_y; }
  if (least_x >> 8 >= b.x1 || least_y >> 8 >= b.y1 || most_x >> 8 < b.x0 || most_y >> 8 < b.y0) return;  // from here on all of them fit into an int
  if (least_x >> 8 > b.x0) b.x0 = (int)(least_x >> 8);
  if (least_y >> 8 > b.y0) b.y0 = (int)(least_y >> 8);
  if ((most_x >> 8) + 1 < b.x1) b.x1 = (int)(most_x >> 8) + 1;
  if ((most_y >> 8) + 1 < b.y1) b.y1 = (int)(most_y >> 8) + 1;
  if (b.x0 >= b.x1 || b.y0 >= b.y1) return;
  int64_t dx[3], dy[3], at0[3], shift[8][3];
  int samples = f->j->samples;
  for (int k = 0; k < 3; k++) {
    int n = (k + 1) % 3;
    int64_t ex = X[n] - X[k], ey = Y[n] - Y[k];
    bool top_left = ey < 0 || (ey == 0 && ex > 0);
    dx[k] = -ey * SUB, dy[k] = ex * SUB;
    at0[k] = -(X[k]) * -ey + -(Y[k]) * ex + (top_left ? 0 : -1);  // at 0, 0; more than -1: inside
    for (int s = 0; s < samples; s++) shift[s][k] = -ey * (int64_t)(f->j->sample_at[s][0] * SUB) + ex * (int64_t)(f->j->sample_at[s][1] * SUB);
  }
  // The least that an edge can be at a sample of a quad, and the most: most quads are all inside.
  int64_t least[3], most[3];
  for (int k = 0; k < 3; k++) for (int i = 0; i < 4; i++) for (int s = 0; s < samples; s++) {
    int64_t v = dx[k] * (i & 1) + dy[k] * (i >> 1) + shift[s][k];
    if (!(i | s) || v < least[k]) least[k] = v;
    if (!(i | s) || v > most[k]) most[k] = v;
  }
  const uint32_t all = (1u << samples) - 1;
  for (int y = b.y0 & ~1; y < b.y1 && !stopped(f); y += 2) {
    // Where the row can be inside: solved for each edge, so that wide boxes of thin triangles cost little.
    double from = b.x0, to = b.x1;
    for (int k = 0; k < 3; k++) {
      double top = (double)at0[k] + (double)dy[k] * y, high = fmax(top, top + (double)dy[k] * 2);  // the most of the edge in these two rows
      if (dx[k] > 0) from = fmax(from, floor(-high / (double)dx[k]) - 2);
      else if (dx[k] < 0) to = fmin(to, ceil(high / -(double)dx[k]) + 2);
      else if (high < 0) to = from;
    }
    if (!(from < to)) continue;
    for (int x = (int)from & ~1; x < to; x += 2) {
      uint32_t cover[4] = {0, 0, 0, 0}, any = 0;
      int64_t v0 = at0[0] + dx[0] * x + dy[0] * y, v1 = at0[1] + dx[1] * x + dy[1] * y, v2 = at0[2] + dx[2] * x + dy[2] * y;
      if (((v0 + most[0]) | (v1 + most[1]) | (v2 + most[2])) < 0) continue;
      if (((v0 + least[0]) | (v1 + least[1]) | (v2 + least[2])) >= 0 && x >= b.x0 && x + 1 < b.x1 && y >= b.y0 && y + 1 < b.y1) {
        cover[0] = cover[1] = cover[2] = cover[3] = all;
        quad(f, x, y, cover);
        continue;
      }
      for (int i = 0; i < 4; i++) {
        int px = x + (i & 1), py = y + (i >> 1);
        if (px < b.x0 || px >= b.x1 || py < b.y0 || py >= b.y1) continue;
        for (int s = 0; s < samples; s++) {
          int64_t e0 = at0[0] + dx[0] * px + dy[0] * py + shift[s][0], e1 = at0[1] + dx[1] * px + dy[1] * py + shift[s][1], e2 = at0[2] + dx[2] * px + dy[2] * py + shift[s][2];
          if ((e0 | e1 | e2) >= 0) cover[i] |= 1u << s;
        }
        any |= cover[i];
      }
      if (any) quad(f, x, y, cover);
    }
  }
}
// One pixel for every step along the longer direction, without the last end.
static void line(Fill *f, const Vertex *va, const Vertex *vb) {
  const GxDraw *d = f->j->d;
  Corner a = corner(d, va), b = corner(d, vb);
  double dx = b.x - a.x, dy = b.y - a.y, len = fabs(dx) > fabs(dy) ? dx : dy, square = dx * dx + dy * dy;
  if (!(square > 0) || !isfinite(square)) return;
  bool wide = fabs(dx) > fabs(dy);
  f->ox = a.x, f->oy = a.y;
#define ALONG(v0, v1) ((Plane){((v1) - (v0)) * dx / square, ((v1) - (v0)) * dy / square, (v0)})
  f->pw = ALONG(a.iw, b.iw), f->pz = ALONG(a.z, b.z);
  const GxLink *l = d->link;
  for (int k = 0; l && k < l->nvaryings; k++) {
    bool deep = l->varying[k].mode == GX_PERSPECTIVE;
    if (l->varying[k].mode != GX_FLAT) f->pv[k] = ALONG(va->v[k].f * (deep ? a.iw : 1), vb->v[k].f * (deep ? b.iw : 1));
  }
  Box box = box_of(f, va->viewport);
  double from = wide ? a.x : a.y, to = from + len;
  int step = len > 0 ? 1 : -1, lo = wide ? box.x0 : box.y0, hi = wide ? box.x1 : box.y1;
#define WITHIN(v, least, most) ((int)fmin(fmax(v, least), most))
  int first = step > 0 ? WITHIN(ceil(from - 0.5), lo, hi) : WITHIN(floor(from - 0.5), lo - 1, hi - 1), last = step > 0 ? WITHIN(ceil(to - 0.5), lo, hi) : WITHIN(floor(to - 0.5), lo - 1, hi - 1);
  uint32_t all = (1u << f->j->samples) - 1;
  for (int k = first; (last - k) * step > 0 && !f->failed; k += step) {
    double t = (k + 0.5 - from) / len;
    int o = WITHIN(floor(wide ? a.y + dy * t : a.x + dx * t), -1, INT32_MAX - 1), x = wide ? k : o, y = wide ? o : k;
    if (x < box.x0 || x >= box.x1 || y < box.y0 || y >= box.y1) continue;
    uint32_t cover[4] = {0, 0, 0, 0};
    cover[(x & 1) | (y & 1) << 1] = all;
    quad(f, x & ~1, y & ~1, cover);
  }
}
static void point(Fill *f, const Vertex *v) {
  const GxDraw *d = f->j->d;
  if (!(v->p[3] > 0) || v->p[2] < 0 || v->p[2] > v->p[3]) return;
  Corner c = corner(d, v);
  double size = v->size > 511 ? 511 : v->size, half = size / 2;
  if (!(size > 0) || !isfinite(c.x) || !isfinite(c.y)) return;
  on_layer(f, v);
  constant_planes(f, &c);
  f->flat = v, f->facing = true, f->is_point = true;
  f->point[0] = (float)(c.x - half), f->point[1] = (float)(c.y - half), f->point[2] = (float)size;
  Box b = box_of(f, v->viewport);
  if (c.x - half - 1 > b.x0) b.x0 = (int)fmin(c.x - half - 1, b.x1);
  if (c.y - half - 1 > b.y0) b.y0 = (int)fmin(c.y - half - 1, b.y1);
  if (c.x + half + 1 < b.x1) b.x1 = (int)ceil(fmax(c.x + half + 1, b.x0));
  if (c.y + half + 1 < b.y1) b.y1 = (int)ceil(fmax(c.y + half + 1, b.y0));
  for (int y = b.y0 & ~1; y < b.y1 && !stopped(f); y += 2) for (int x = b.x0 & ~1; x < b.x1; x += 2) {
    uint32_t cover[4] = {0, 0, 0, 0}, any = 0;
    for (int i = 0; i < 4; i++) {
      int px = x + (i & 1), py = y + (i >> 1);
      if (px < b.x0 || px >= b.x1 || py < b.y0 || py >= b.y1) continue;
      for (int s = 0; s < f->j->samples; s++) {
        double sx = px + f->j->sample_at[s][0] - (c.x - half), sy = py + f->j->sample_at[s][1] - (c.y - half);
        if (sx >= 0 && sx < size && sy >= 0 && sy < size) cover[i] |= 1u << s;
      }
      any |= cover[i];
    }
    if (any) quad(f, x, y, cover);
  }
}

// ---- Cutting ----
enum { PLANES = 7 + 8, MOST = 3 + PLANES };  // each plane adds a corner at most. With numbers so large that they are rounded it can be more: such a triangle is not drawn
static float side(const GxDraw *d, const Vertex *v, int n) {  // how far inside of a plane
  static const float guard = 64;  // far outside the screen, so that few are cut and all fit in the numbers of the edges
  switch (n) {
    case 0: return v->p[3] - 1e-7f;
    case 1: return d->clamp_depth ? 1 : v->p[2];
    case 2: return d->clamp_depth ? 1 : v->p[3] - v->p[2];
    case 3: return guard * v->p[3] + v->p[0];
    case 4: return guard * v->p[3] - v->p[0];
    case 5: return guard * v->p[3] + v->p[1];
    case 6: return guard * v->p[3] - v->p[1];
    default: return v->clip[n - 7];
  }
}
static void between(const Job *j, Vertex *out, const Vertex *a, const Vertex *b, float t) {
  *out = *a;
  for (int k = 0; k < 4; k++) out->p[k] = a->p[k] + (b->p[k] - a->p[k]) * t;
  for (int k = 0; k < 8; k++) out->clip[k] = a->clip[k] + (b->clip[k] - a->clip[k]) * t;
  for (int k = 0; k < j->nvaryings; k++) out->v[k].f = j->d->link->varying[k].mode == GX_FLAT ? a->v[k].f : a->v[k].f + (b->v[k].f - a->v[k].f) * t;
}
static void primitive(Fill *f, const Vertex *const *in, int corners) {
  const Job *j = f->j;
  const GxDraw *d = j->d;
  int planes = 7 + (d->link ? d->link->nclips : 0);
  unsigned out = 0;
  for (int n = 0; n < planes; n++) {
    int outside = 0;
    for (int k = 0; k < corners; k++) outside += !(side(d, in[k], n) >= 0);
    if (outside == corners) return;
    if (outside) out |= 1u << n;
  }
  if (!out) {
    if (corners == 3) triangle(f, in[0], in[1], in[2], in[0]);
    else { f->flat = in[0], f->facing = true, f->is_point = false; on_layer(f, in[0]); line(f, in[0], in[1]); }
    return;
  }
  char room[2][(sizeof(Vertex) + MAX_VARYINGS * 4) * MOST] __attribute__((aligned(16)));
#define AT(which, k) ((Vertex *)(void *)(room[which] + j->vertex_size * (size_t)(k)))
  int now = 0, n = corners;
  for (int k = 0; k < corners; k++) memcpy(AT(0, k), in[k], j->vertex_size);
  for (int p = 0; p < planes && n; p++) {
    if (!(out >> p & 1)) continue;
    int made = 0;
    for (int k = 0; k < n; k++) {
      const Vertex *a = AT(now, k), *b = AT(now, (k + 1) % n);
      float sa = side(d, a, p), sb = side(d, b, p);
      if (made > MOST - 2) return;
      if (sa >= 0 && (corners == 3 || k < 2)) memcpy(AT(!now, made++), a, j->vertex_size);
      if ((sa >= 0) != (sb >= 0) && !(corners == 2 && k == 1)) {
        Vertex *v = AT(!now, made++);
        if (sa >= 0) between(j, v, a, b, sa / (sa - sb)); else between(j, v, b, a, sb / (sb - sa));  // the same point from both sides
      }
    }
    now = !now, n = made;
  }
  if (corners == 3) for (int k = 2; k < n; k++) triangle(f, AT(now, 0), AT(now, k - 1), AT(now, k), in[0]);
  else if (n >= 2) { f->flat = in[0], f->facing = true, f->is_point = false; on_layer(f, in[0]); line(f, AT(now, 0), AT(now, 1)); }
}

static void band(void *context, int n) {
  Job *j = context;
  const GxDraw *d = j->d;
  Fill *f = malloc(sizeof *f);
  if (!f) { __atomic_store_n(&j->failed, too_large, __ATOMIC_RELAXED); return; }
  f->j = j, f->n = 0, f->layer = 0, f->passed = 0, f->failed = NULL;
  f->needs_z = (d->fragment && (d->fragment->early_tests || d->fragment->writes_depth)) || (d->stencil_test && d->stencil.texture) || (d->depth.texture && (d->depth_compare != 7 || d->depth_write));
#define IDLE(s) ((s).compare == 7 && (!(s).pass || !(s).write) && (!(s).depth_fail || !(s).write))
  const bool stencil = d->stencil_test && d->stencil.texture && !(IDLE(d->front) && IDLE(d->back));
  const GxFormat *held = d->depth.texture ? d->depth.texture->format : NULL;
  f->only_depth = !stencil && held && (held->number == 252 || held->number == 260);
  f->with_stencil = stencil && (!held || held->number == 252 || held->number == 260);
  f->known[0].held = f->known[1].held = -1;
  if (!stencil && !held && d->fragment && !d->fragment->early_tests && !d->fragment->writes_depth) f->needs_z = false;
  f->nown = 0, f->reads = false;
  for (int k = 0; d->fragment && k < d->fragment->nbindings; k++) switch (d->fragment->bindings[k].role) {
    case GX_IN_COLOR: f->reads = true;
      __attribute__((fallthrough));
    case GX_IN_POSITION: case GX_IN_FRONT_FACING: case GX_IN_POINT_COORD: case GX_IN_SAMPLE_ID: case GX_IN_SAMPLE_MASK: case GX_IN_PRIMITIVE_ID: case GX_IN_LAYER:
      if (f->nown < (int)(sizeof f->own / sizeof *f->own)) f->own[f->nown++] = k;
      break;
    default: break;
  }
  f->settled = f->only_depth && !d->depth_write && !(d->fragment && (d->fragment->early_tests || d->fragment->writes_depth));
  for (int k = 0; d->fragment && k < d->fragment->nbindings; k++) if (d->fragment->bindings[k].role == GX_OUT_STENCIL) f->settled = false;
  f->plain = is_plain(d), f->ran = 0, f->filled = f->targets = f->tabled = f->same = 0, f->table = NULL;
  int rows = ((int)d->height / j->bands + 2) & ~1;  // whole quads
  f->top = rows * n, f->bottom = n == j->bands - 1 ? (int)d->height : rows * (n + 1) < (int)d->height ? rows * (n + 1) : (int)d->height;
  f->m = d->fragment ? take(d->fragment, LANES) : NULL;
  if (f->m) tables(f->m, &d->fragment_table);
  else if (d->fragment) f->failed = too_large;
#define V(k) vertex(j, j->index[k])
  uint32_t count = j->nindex, at = 0, id = 0;
  const uint32_t restart = 0xffffffff;
  if (f->top < f->bottom) switch (d->primitive) {
    case 0: for (uint32_t k = 0; k < count && !f->failed; k++) f->primitive = k, point(f, V(k)); break;
    case 1: for (uint32_t k = 0; k + 1 < count && !f->failed; k += 2) { f->primitive = k / 2; const Vertex *v[2] = {V(k), V(k + 1)}; primitive(f, v, 2); } break;
    case 3: for (uint32_t k = 0; k + 2 < count && !f->failed; k += 3) { f->primitive = k / 3; const Vertex *v[3] = {V(k), V(k + 1), V(k + 2)}; primitive(f, v, 3); } break;
    case 2: case 4: {
      uint32_t corners = d->primitive == 2 ? 2 : 3;
      for (uint32_t k = 0; k < count && !f->failed; k++) {
        if (j->index[k] == restart) { at = 0; continue; }
        if (++at < corners) continue;
        f->primitive = id++;
        const Vertex *v[3] = {V(k - corners + 1), V(k - corners + 2), V(k)};
        if (corners == 3 && !(at & 1)) { const Vertex *t = v[1]; v[1] = v[2]; v[2] = t; }  // every other one goes round the other way
        primitive(f, v, (int)corners);
      }
      break;
    }
  }
  flush(f);
  if (f->m) give(f->m);
  if (d->visible && f->passed) __atomic_fetch_add(d->visible, f->passed, __ATOMIC_RELAXED);
  if (f->failed) __atomic_store_n(&j->failed, f->failed, __ATOMIC_RELAXED);
  free(f->table);
  free(f);
}
const char *apxg_draw(const GxDraw *d) {
  if (!d->count || !d->instances) return NULL;
  Job j = {.d = d, .samples = d->samples ? d->samples : 1};
  j.sample_at = d->sample_at ? d->sample_at : apxg_sample_positions(j.samples);
  j.nvaryings = d->link ? d->link->nvaryings : 0;
  j.vertex_size = sizeof(Vertex) + (size_t)j.nvaryings * 4;
  int c = d->depth_compare;
  j.monotone = d->depth.texture && !d->stencil_test && !(d->fragment && (d->fragment->writes_depth || d->fragment->early_tests)) && (c == 1 || c == 3 || (c < 7 && !d->depth_write)) && d->depth.texture->format->bytes >= 4 && d->depth.texture->format->number != 255;
  // Which vertices: each once, when the indices lie close together.
  static const char many[] = "there is not enough memory for the vertices of this draw";
  uint32_t *index = malloc(sizeof *index * (size_t)d->count), *ids, n = d->count;
  if (!index) return many;
  if (d->indices) {
    const bool strips = d->primitive == 2 || d->primitive == 4;  // only these begin anew at the greatest index; in a list it is one like the others
    uint32_t least = UINT32_MAX, most = 0, stop = d->index_bytes == 2 ? 0xffff : 0xffffffff;
    for (uint32_t k = 0; k < d->count; k++) {
      uint32_t v = d->index_bytes == 2 ? ((const uint16_t *)d->indices)[k] : ((const uint32_t *)d->indices)[k];
      index[k] = v == stop && strips ? 0xffffffff : v;
      if (v == stop && strips) continue;
      if (v < least) least = v;
      if (v > most) most = v;
    }
    if (least > most) { free(index); return NULL; }
#define RESTART(k) (strips && index[k] == 0xffffffff)
    if (most - least < d->count * 2ull + 64 && most - least < UINT32_MAX) {
      n = most - least + 1;
      ids = malloc(sizeof *ids * (size_t)n);
      for (uint32_t k = 0; ids && k < n; k++) ids[k] = least + k + (uint32_t)d->base_vertex;
      for (uint32_t k = 0; k < d->count; k++) if (!RESTART(k)) index[k] -= least;
    } else {
      ids = malloc(sizeof *ids * (size_t)n);
      for (uint32_t k = 0; ids && k < n; k++) { ids[k] = RESTART(k) ? least : index[k] + (uint32_t)d->base_vertex; if (!RESTART(k)) index[k] = k; }
    }
  } else {
    ids = malloc(sizeof *ids * (size_t)n);
    for (uint32_t k = 0; ids && k < n; k++) ids[k] = d->start + k, index[k] = k;
  }
  j.index = index, j.nindex = d->count, j.nvertices = n;
  j.vertices = malloc(j.vertex_size * n);
  if (!ids || !j.vertices) j.failed = many;
  for (uint32_t i = 0; i < d->instances && !j.failed; i++) {
    j.instance = i;
    shade_vertices(&j, ids, n, i);
    if (j.failed || !d->rasterize || !d->link) continue;
    // Threads only where they pay: by what the vertices span on the screen.
    float x0 = 1, x1 = -1, y0 = 1, y1 = -1;
    for (uint32_t k = 0; k < n; k++) {
      const Vertex *v = vertex(&j, k);
      if (!(v->p[3] > 0)) { x0 = y0 = -1, x1 = y1 = 1; break; }
      float x = v->p[0] / v->p[3], y = v->p[1] / v->p[3];
      x0 = fminf(x0, x), x1 = fmaxf(x1, x), y0 = fminf(y0, y), y1 = fmaxf(y1, y);
    }
    double area = fmax(0, fminf(x1, 1) - fmaxf(x0, -1)) * fmax(0, fminf(y1, 1) - fmaxf(y0, -1)) / 4 * d->width * d->height;
    j.bands = (area > 40000 || (d->fragment && area * d->fragment->ninsts > 400000)) && d->height >= 64 ? 8 : 1;  // a blur does much for few pixels
    if (j.bands > 1) apxg_parallel(j.bands, band, &j); else band(&j, 0);
  }
  free(index); free(ids); free(j.vertices);
  return j.failed;
}

// ---- Computing ----
typedef struct { const GxDispatch *d; const char *failed; uint64_t total; uint32_t slow; } Groups;
static void run_all(Groups *g, GxMachine *m, uint64_t from, uint64_t to, uint8_t *group, size_t shared, uint32_t (*at)[3], uint32_t *ids);
static void run_groups(void *context, int part) {
  Groups *g = context;
  const GxDispatch *d = g->d;
  const GxProgram *p = d->program;
  int lanes = (int)(d->group[0] * d->group[1] * d->group[2]);
  GxMachine *m = take(p, lanes);
  if (!m) { __atomic_store_n(&g->failed, too_large, __ATOMIC_RELAXED); return; }
  tables(m, &d->table);
  size_t shared = (p->threadgroup_bytes + 15) & ~15u, places[31];
  for (int k = 0; k < 31; k++) places[k] = shared, shared += ((size_t)d->threadgroup_lengths[k] + 15) & ~(size_t)15;
  uint8_t *group = shared ? aligned_alloc(16, shared) : NULL;
  if (group) apxg_memory_add(group, shared);
  for (int k = 0; k < p->nbindings; k++) if (p->bindings[k].role == GX_IN_THREADGROUP) {
    uint32_t i = p->bindings[k].index;  // from 256 on: the program's own, at this place
    fill64(m, p->bindings[k].slot, !group ? 0 : (uintptr_t)group + (i >= 256 ? i - 256 : i < 31 ? places[i] : 0));
  }
  uint32_t (*at)[3] = malloc(sizeof *at * (size_t)lanes), *ids = calloc((size_t)lanes, 4);
  if (!at || !ids || (shared && !group)) __atomic_store_n(&g->failed, too_large, __ATOMIC_RELAXED);
  else run_all(g, m, g->total / 8 * (uint32_t)part + g->total % 8 * (uint32_t)part / 8, g->total / 8 * ((uint32_t)part + 1) + g->total % 8 * ((uint32_t)part + 1) / 8, group, shared, at, ids);
  give(m);
  if (group) apxg_memory_remove(group, shared);
  free(group); free(at); free(ids);
}
static void run_all(Groups *g, GxMachine *m, uint64_t from, uint64_t to, uint8_t *group, size_t shared, uint32_t (*at)[3], uint32_t *ids) {
  const GxDispatch *d = g->d;
  const GxProgram *p = d->program;
  for (uint64_t n = from; n < to && !__atomic_load_n(&g->failed, __ATOMIC_RELAXED); n++) {
    uint32_t place[3] = {(uint32_t)(n % d->groups[0]), (uint32_t)(n / d->groups[0] % d->groups[1]), (uint32_t)(n / d->groups[0] / d->groups[1])};
    uint32_t size[3];
    for (int k = 0; k < 3; k++) { uint32_t left = d->grid[k] - place[k] * d->group[k]; size[k] = left < d->group[k] ? left : d->group[k]; }  // the last groups may be smaller
    int count = (int)(size[0] * size[1] * size[2]);
    m->lanes = count;
    memset(m->live, 1, (size_t)count);
    memset(m->killed, 0, (size_t)count);
    if (group) memset(group, 0, shared);
    for (int i = 0; i < count; i++) {
      uint32_t in[3] = {(uint32_t)i % size[0], (uint32_t)i / size[0] % size[1], (uint32_t)i / size[0] / size[1]};
      for (int k = 0; k < 3; k++) at[i][k] = place[k] * d->group[k] + in[k];
      ids[i] = at[i][0];
    }
    for (int k = 0; k < p->nbindings; k++) {
      const GxBinding *b = &p->bindings[k];
      uint32_t *c = apxg_column(m, b->slot);
      int q = b->comp < 3 ? b->comp : 0;
      switch (b->role) {
        case GX_IN_THREAD_POSITION: for (int i = 0; i < count; i++) c[i] = at[i][q]; break;
        case GX_IN_THREAD_IN_GROUP: for (int i = 0; i < count; i++) c[i] = at[i][q] - place[q] * d->group[q]; break;
        case GX_IN_THREAD_INDEX: for (int i = 0; i < count; i++) c[i] = (uint32_t)i; break;
        case GX_IN_GROUP_POSITION: fill(m, b->slot, place[q]); break;
        case GX_IN_GRID_SIZE: fill(m, b->slot, d->grid[q]); break;
        case GX_IN_GROUP_SIZE: fill(m, b->slot, b->index ? size[q] : d->group[q]); break;  // index 1: of this group
        case GX_IN_GROUP_COUNT: fill(m, b->slot, d->groups[q]); break;
        default: break;
      }
    }
    if (d->stage_in[0] || d->stage_in[1] || d->stage_in[2]) for (int i = 0; i < count; i++) {
      for (int k = 0; k < 3; k++) at[i][k] += d->stage_in[k];
      ids[i] = at[i][0];
    }
    fetch(m, d->attributes, d->layouts, &d->table, ids, 0, 0, (const uint32_t (*)[3])at);
    apxg_run(m);
    const char *failed = m->failed ? m->failed : in_time(&g->slow, m) ? NULL : endless;
    if (failed) __atomic_store_n(&g->failed, failed, __ATOMIC_RELAXED);
  }
}
const char *apxg_dispatch(const GxDispatch *d) {
  if (!d->group[0] || !d->group[1] || !d->group[2] || !d->groups[0] || !d->groups[1] || !d->groups[2]) return NULL;
  if ((double)d->group[0] * d->group[1] * d->group[2] > GX_MAX_LANES) return "a group of more threads than there can be";
  if ((double)d->groups[0] * d->groups[1] * d->groups[2] > 0x1p60) return "more groups of threads than there can be";
  Groups g = {d, NULL, (uint64_t)d->groups[0] * d->groups[1] * d->groups[2], 0};
  if (g.total >= 8) apxg_parallel(8, run_groups, &g);
  else for (int k = 0; k < 8; k++) run_groups(&g, k);
  return g.failed;
}

// ---- Whole targets ----
void apxg_clear(const GxTarget *t, uint32_t layers, const GxColor *color, double depth, uint32_t stencil, int what) {
  const GxTexture *x = t->texture;
  uint32_t w = apxg_mip(x->width, t->level) * x->samples, h = apxg_mip(x->height, t->level);
  size_t bytes = x->format->bytes;
  for (uint32_t l = 0; l < layers; l++) {
    uint8_t *first = apxg_texel(x, t->level, 0, 0, t->slice + l, 0);
    uint8_t value[16] = {0};
    if (bytes == 8 && !(what & 1) && (what & 6) != 6) {  // the depth or the stencil of a format that has both: the other stays
      const float z = (float)depth;
      for (uint32_t y = 0; y < h; y++) {
        uint8_t *row = first + x->level[t->level].row * y;
        if (what & 2 && x->format->depth) for (uint32_t k = 0; k < w; k++) memcpy(row + 8 * (size_t)k, &z, 4);
        if (what & 4) for (uint32_t k = 0; k < w; k++) row[8 * (size_t)k + 4] = (uint8_t)stencil;
      }
      continue;
    }
    bool whole = what & 1 || (what & 2 && !x->format->stencil) || (what & 6) == 6 || (what & 4 && !x->format->depth && bytes == 1);
    if (what & 1) apxg_store(x->format, value, color);
    if (what & 2) apxg_store_depth(x->format, value, (float)depth);
    if (what & 4) *apxg_stencil_at(x->format, value) = (uint8_t)stencil;
    for (uint32_t k = 0; k < w; k++) {
      if (whole) memcpy(first + bytes * k, value, bytes);
      else {
        if (what & 2) apxg_store_depth(x->format, first + bytes * k, (float)depth);
        if (what & 4) *apxg_stencil_at(x->format, first + bytes * k) = (uint8_t)stencil;
      }
    }
    for (uint32_t y = 1; y < h; y++) {
      uint8_t *row = first + x->level[t->level].row * y;
      if (whole) memcpy(row, first, bytes * w);
      else for (uint32_t k = 0; k < w; k++) {
        if (what & 2) apxg_store_depth(x->format, row + bytes * k, (float)depth);
        if (what & 4) *apxg_stencil_at(x->format, row + bytes * k) = (uint8_t)stencil;
      }
    }
  }
}
typedef struct { const GxTarget *from, *to; uint32_t layers; int filter, what, bands; } Resolve;
static void resolve_band(void *context, int band) {
  const Resolve *r = context;
  const GxTarget *from = r->from, *to = r->to;
  const uint32_t layers = r->layers;
  const int filter = r->filter, what = r->what;
  const GxTexture *a = from->texture, *b = to->texture;
  uint32_t w = apxg_mip(b->width, to->level), h = apxg_mip(b->height, to->level);
  if (w > a->width) w = a->width;
  if (h > a->height) h = a->height;
  const bool four = what == 1 && a->format == b->format && a->format->bytes == 4 && a->samples == 4;
  for (uint32_t l = 0; l < layers; l++) for (uint32_t y = h * (uint32_t)band / (uint32_t)r->bands; y < h * (uint32_t)(band + 1) / (uint32_t)r->bands; y++) for (uint32_t x = 0; x < w; x++) {
    if (four) {  // samples that are all the same, as inside of most things: a row of them at once
      const uint32_t *in = (const uint32_t *)(void *)apxg_texel(a, from->level, x, y, from->slice + l, 0);
      uint32_t *out = (uint32_t *)(void *)apxg_texel(b, to->level, x, y, to->slice + l, 0);
      for (; x < w && in[0] == in[1] && in[1] == in[2] && in[2] == in[3]; x++, in += 4) *out++ = in[0];
      if (x == w) break;
    }
    uint8_t *in = apxg_texel(a, from->level, x, y, from->slice + l, 0), *out = apxg_texel(b, to->level, x, y, to->slice + l, 0);
    if (what & 2) {
      float z = apxg_load_depth(a->format, in);
      for (int s = 1; filter && s < a->samples; s++) { float v = apxg_load_depth(a->format, in + a->format->bytes * s); z = filter == 1 ? fminf(z, v) : fmaxf(z, v); }
      apxg_store_depth(b->format, out, z);
    }
    if (what & 4) *apxg_stencil_at(b->format, out) = *apxg_stencil_at(a->format, in);
    if (what & 1) {
      if (a->format == b->format && !memcmp(in, in + a->format->bytes, a->format->bytes * (size_t)(a->samples - 1))) { memcpy(out, in, a->format->bytes); continue; }
      GxColor sum, one;
      apxg_load(a->format, in, &sum);
      if (a->format->cls == GX_FLOAT) {
        for (int s = 1; s < a->samples; s++) { apxg_load(a->format, in + a->format->bytes * s, &one); for (int k = 0; k < 4; k++) sum.f[k] += one.f[k]; }
        for (int k = 0; k < 4; k++) sum.f[k] /= (float)a->samples;
      }
      apxg_store(b->format, out, &sum);
    }
  }
}
void apxg_resolve(const GxTarget *from, const GxTarget *to, uint32_t layers, int filter, int what) {
  const GxTexture *b = to->texture;
  Resolve r = {from, to, layers, filter, what, (uint64_t)apxg_mip(b->width, to->level) * apxg_mip(b->height, to->level) > 40000 ? 8 : 1};
  if (r.bands > 1) apxg_parallel(r.bands, resolve_band, &r); else resolve_band(&r, 0);
}
void apxg_mipmaps(const GxTexture *t) {
  for (int l = 1; l < t->levels; l++) {
    uint32_t w = apxg_mip(t->width, l), h = apxg_mip(t->height, l), z = t->type == GX_3D ? apxg_mip(t->depth, l) : t->slices;
    uint32_t pw = apxg_mip(t->width, l - 1), ph = apxg_mip(t->height, l - 1), pz = t->type == GX_3D ? apxg_mip(t->depth, l - 1) : 1;
    for (uint32_t k = 0; k < z; k++) for (uint32_t y = 0; y < h; y++) for (uint32_t x = 0; x < w; x++) {
      // The mean of what lies under the pixel: two by two, or up to three where the size is odd.
      GxColor sum = {.f = {0, 0, 0, 0}}, one;
      float total = 0;
      double x0 = (double)x * pw / w, x1 = (double)(x + 1) * pw / w, y0 = (double)y * ph / h, y1 = (double)(y + 1) * ph / h;
      double z0 = t->type == GX_3D ? (double)k * pz / z : 0, z1 = t->type == GX_3D ? (double)(k + 1) * pz / z : 1;
      for (uint32_t c = (uint32_t)z0; c < z1; c++) for (uint32_t b = (uint32_t)y0; b < y1; b++) for (uint32_t a = (uint32_t)x0; a < x1; a++) {
        float share = (float)((fmin(a + 1, x1) - fmax(a, x0)) * (fmin(b + 1, y1) - fmax(b, y0)) * (fmin(c + 1, z1) - fmax(c, z0)));
        apxg_load(t->format, apxg_texel(t, (unsigned)l - 1, a, b, t->type == GX_3D ? c : k, 0), &one);
        for (int n = 0; n < 4; n++) sum.f[n] += one.f[n] * share;
        total += share;
      }
      for (int n = 0; n < 4; n++) sum.f[n] /= total;
      apxg_store(t->format, apxg_texel(t, (unsigned)l, x, y, k, 0), &sum);
    }
  }
}
