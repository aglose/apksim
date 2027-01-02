// What Xcode compiled against what gpu_msl.c makes of the same text: every function of the fixtures, on the same numbers. The two ways have only the
// processor in common, and for the functions of the language's library also what these compute (tests of their own: test.c, whole.c).
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu_air.h"
#include "test.h"
enum { LANES = 64, EACH = 130, SIZE = 16, LEVELS = 3, ELEMENTS = 4 };
static unsigned seed;
static float number(void) { return ((float)(rand_r(&seed) % 8001) - 4000) / 1000; }
static uint32_t bits(void) { return (uint32_t)rand_r(&seed) << 16 ^ (uint32_t)rand_r(&seed); }
static bool same_float(float a, float b) { return (isnan(a) && isnan(b)) || a == b || fabsf(a - b) <= 2e-4f * (1 + fabsf(b)); }

// ---- Values by their type ----
typedef struct { uint64_t textures[8], samplers[8], buffer; int ntextures, nsamplers; } Things;
static void make(const MtType *t, uint8_t *at, Things *with) {
  switch (t->kind) {
    case MT_FLOAT: { float f = number(); memcpy(at, &f, 4); return; }
    case MT_HALF: { uint16_t h = apxg_float_to_half(number()); memcpy(at, &h, 2); return; }
    case MT_BOOL: *at = rand_r(&seed) & 1; return;
    case MT_VECTOR: for (int k = 0; k < t->n; k++) make(t->of, at + (size_t)k * t->of->size, with); return;
    case MT_MATRIX: for (int k = 0; k < t->n; k++) make(t->of, at + (size_t)k * t->of->size, with); return;
    case MT_ARRAY: for (uint32_t k = 0; k < t->count; k++) make(t->of, at + (size_t)k * t->of->size, with); return;
    case MT_STRUCT: for (int k = 0; k < t->nmembers; k++) make(t->members[k].type, at + t->members[k].offset, with); return;
    case MT_ATOMIC: make(t->of, at, with); return;
    case MT_POINTER: memcpy(at, &with->buffer, 8); return;
    case MT_TEXTURE: memcpy(at, &with->textures[with->ntextures++ % 2], 8); return;
    case MT_SAMPLER: memcpy(at, &with->samplers[0], 8); return;
    default: { uint64_t v = (uint64_t)bits() << 32 | bits(); if (rand_r(&seed) % 4 == 0) v = (uint64_t)(int64_t)(rand_r(&seed) % 5 - 2); memcpy(at, &v, t->size); return; }
  }
}
static bool equal(const MtType *t, const uint8_t *a, const uint8_t *b) {
  float x, y;
  uint16_t h, i;
  switch (t->kind) {
    case MT_FLOAT: memcpy(&x, a, 4); memcpy(&y, b, 4); return same_float(x, y);
    case MT_HALF: memcpy(&h, a, 2); memcpy(&i, b, 2); x = apxg_half_to_float(h), y = apxg_half_to_float(i); return same_float(x, y) || fabsf(x - y) <= 2e-3f * fabsf(y);
    case MT_VECTOR: case MT_MATRIX: for (int k = 0; k < t->n; k++) if (!equal(t->of, a + (size_t)k * t->of->size, b + (size_t)k * t->of->size)) return false; return true;
    case MT_ARRAY: for (uint32_t k = 0; k < t->count; k++) if (!equal(t->of, a + (size_t)k * t->of->size, b + (size_t)k * t->of->size)) return false; return true;
    case MT_STRUCT: for (int k = 0; k < t->nmembers; k++) if (!equal(t->members[k].type, a + t->members[k].offset, b + t->members[k].offset)) return false; return true;
    case MT_ATOMIC: return equal(t->of, a, b);
    case MT_POINTER: case MT_TEXTURE: case MT_SAMPLER: return true;  // each world has its own
    default: return !memcmp(a, b, t->size);
  }
}
// The same kind of thing on both sides, as reflection tells of it.
static bool alike(const MtType *a, const MtType *b, char *where, size_t room, int depth) {
  const char *what = a->kind != b->kind ? "kind" : a->size != b->size && a->kind != MT_VOID ? "size" : a->align != b->align ? "alignment" : NULL;
  if (!what && (a->kind == MT_VECTOR || a->kind == MT_MATRIX) && (a->n != b->n || a->rows != b->rows || a->packed != b->packed)) what = "shape";
  if (!what && a->kind == MT_TEXTURE && (a->dims != b->dims || a->depth != b->depth || a->access != b->access)) what = "texture";
  if (!what && a->kind == MT_ARRAY && a->count != b->count) what = "length";
  if (!what && a->kind == MT_POINTER && (a->space != b->space || a->of->constant != b->of->constant)) what = "memory";
  if (!what && a->kind == MT_STRUCT && a->nmembers != b->nmembers) what = "number of members";
  if (what) { snprintf(where, room, "%s (%d, %d bytes, %d; not %d, %d bytes, %d)", what, a->kind, a->size, a->align, b->kind, b->size, b->align); return false; }
  if (a->of && b->of && depth < 9) return alike(a->of, b->of, where, room, depth + 1);
  for (int k = 0; a->kind == MT_STRUCT && k < a->nmembers; k++) {
    const MtMember *x = &a->members[k], *y = &b->members[k];
    if (strcmp(x->name, y->name) || x->offset != y->offset) { snprintf(where, room, "the member %s at %u, not %s at %u", x->name, x->offset, y->name, y->offset); return false; }
    if (depth < 9 && !alike(x->type, y->type, where, room, depth + 1)) return false;
  }
  return true;
}

// ---- Pictures ----
typedef struct { GxTexture t; uint8_t *data; size_t bytes; uint64_t handle; } Picture;
static Picture picture(const MtType *t) {
  const MtKind of = t->of->kind;
  const int format = t->depth ? 252 : of == MT_FLOAT ? 125 : of == MT_HALF ? 115 : of == MT_INT ? 124 : of == MT_UINT ? 123 : of == MT_SHORT ? 114 : 113;  // MTLPixelFormat, of four numbers but for depths
  Picture p = {.t = {.format = apxg_format(format), .type = t->dims, .width = SIZE, .height = SIZE, .depth = 1, .slices = 1, .levels = LEVELS, .samples = 1, .swizzle = {2, 3, 4, 5}}};
  bool flat = t->dims == GX_1D || t->dims == GX_BUFFER;
  if (flat) p.t.height = 1, p.t.levels = 1;
  if (t->multisample) p.t.samples = 4, p.t.levels = 1;
  if (t->dims == GX_3D) p.t.depth = 8;
  if (t->dims == GX_2D_ARRAY) p.t.slices = ELEMENTS;
  if (t->dims == GX_CUBE) p.t.slices = 6;
  size_t at[LEVELS];
  for (int k = 0; k < p.t.levels; k++) {
    p.t.level[k].row = (size_t)apxg_mip(SIZE, (unsigned)k) * p.t.samples * p.t.format->bytes, p.t.level[k].image = p.t.level[k].row * apxg_mip(p.t.height, (unsigned)k);
    at[k] = p.bytes, p.bytes += p.t.level[k].image * (t->dims == GX_3D ? apxg_mip(p.t.depth, (unsigned)k) : p.t.slices);
  }
  p.data = calloc(1, p.bytes);
  for (int k = 0; k < p.t.levels; k++) p.t.level[k].data = p.data + at[k];
  for (size_t k = 0; k < p.bytes;) {
    if (of == MT_FLOAT) { float f = t->depth ? fabsf(number()) / 4 : number(); memcpy(p.data + k, &f, 4); k += 4; }
    else if (of == MT_HALF) { uint16_t h = apxg_float_to_half(number()); memcpy(p.data + k, &h, 2); k += 2; }
    else { int32_t v = rand_r(&seed) % 200 - (of == MT_INT || of == MT_SHORT ? 100 : 0); memcpy(p.data + k, &v, of == MT_INT || of == MT_UINT ? 4 : 2); k += of == MT_INT || of == MT_UINT ? 4 : 2; }
  }
  return p;
}

typedef struct { GxTable table; uint8_t *buffers[31]; const MtType *types[31]; size_t sizes[31]; Picture pictures[16]; int npictures; Things things; uint64_t given[256]; } World;  // given: the addresses among the numbers of a function that is called by itself
static World *world(const MtFunction *f, unsigned from, uint64_t how) {  // the same for the same `from`
  World *w = calloc(1, sizeof *w);
  seed = from;
  MtType four = {.kind = MT_VECTOR, .n = 4, .of = &(MtType){.kind = MT_FLOAT, .size = 4, .align = 4}, .size = 16, .align = 16};
  MtType plain = {.kind = MT_TEXTURE, .dims = GX_2D, .of = four.of};
  bool holds = false;
  for (int k = 0; k < f->narguments; k++) holds |= f->arguments[k].type->kind == MT_POINTER && f->arguments[k].type->of->kind == MT_STRUCT;
  if (holds) {
    uint8_t *more = shared(LANES * EACH * 16);
    for (int k = 0; k < LANES * EACH; k++) make(&four, more + k * 16, NULL);
    w->things.buffer = (uintptr_t)more, w->buffers[30] = more;
    for (int k = 0; k < 2; k++) { Picture *p = &w->pictures[w->npictures++]; *p = picture(&plain); w->things.textures[k] = p->handle = apxg_handle(&p->t); }
  }
  w->things.samplers[0] = how;
  for (int k = 0; k < 16; k++) w->table.samplers[k] = how;
  for (int k = 0; k < f->narguments; k++) {
    const MtMember *a = &f->arguments[k];
    const MtType *t = a->type;
    if (!strcmp(a->role, "buffer") && t->kind == MT_POINTER) {
      size_t n = LANES * EACH, size = n * t->of->size;
      uint8_t *b = shared(size);
      for (size_t q = 0; q < n; q++) make(t->of, b + q * t->of->size, &w->things);
      if (!strcmp(f->name, "loops") && a->index == 2) for (size_t q = 0; q < n; q++) b[q * 4] %= 9, b[q * 4 + 1] = b[q * 4 + 2] = b[q * 4 + 3] = 0;  // how often
      w->buffers[a->index] = b, w->types[a->index] = t->of, w->sizes[a->index] = n, w->table.buffers[a->index] = (uintptr_t)b;
    }
    for (uint32_t q = 0; !strcmp(a->role, "texture") && q < (t->kind == MT_ARRAY ? t->count : 1); q++) {
      Picture *p = &w->pictures[w->npictures++];
      *p = picture(t->kind == MT_ARRAY ? t->of : t);
      w->table.textures[a->index + (int)q] = p->handle = apxg_handle(&p->t);
    }
  }
  for (int k = 0, at = 0, next = 12; f->stage == 5 && k < f->narguments; k++) for (int c = 0; c < f->arguments[k].type->nflat; c++, at++) {
    const MtType *t = f->arguments[k].type->flat[c].type;
    if (at >= 256) break;
    if (t->kind == MT_POINTER && next < 30) {
      const MtType *of = t->of->kind == MT_VOID ? &four : t->of;
      uint8_t *b = shared(LANES * of->size);
      for (int q = 0; q < LANES; q++) make(of, b + (size_t)q * of->size, &w->things);
      w->buffers[next] = b, w->types[next] = of, w->sizes[next++] = LANES, w->given[at] = (uintptr_t)b;
    }
    if (t->kind == MT_TEXTURE && w->npictures < 16) { Picture *p = &w->pictures[w->npictures++]; *p = picture(t), w->given[at] = p->handle = apxg_handle(&p->t); }
    if (t->kind == MT_SAMPLER) w->given[at] = how;
  }
  return w;
}
static void world_end(World *w) {
  for (int k = 0; k < 31; k++) if (w->buffers[k]) unshared(w->buffers[k]);
  for (int k = 0; k < w->npictures; k++) { apxg_handle_free(w->pictures[k].handle); free(w->pictures[k].data); }
  free(w);
}
static void same_world(const char *name, const World *a, const World *b) {
  for (int k = 0; k < 30; k++) for (size_t q = 0; a->types[k] && b->types[k] && q < a->sizes[k]; q++) {
    const size_t size = a->types[k]->size;
    if (equal(b->types[k], a->buffers[k] + q * size, b->buffers[k] + q * size)) continue;
    char got[200] = "", want[200] = "";
    for (size_t j = 0; j < size && j < 16; j += 4) { float x, y; uint32_t m, n; memcpy(&x, a->buffers[k] + q * size + j, 4); memcpy(&y, b->buffers[k] + q * size + j, 4); memcpy(&m, &x, 4); memcpy(&n, &y, 4);
      snprintf(got + strlen(got), 60, " %g=%x", x, m); snprintf(want + strlen(want), 60, " %g=%x", y, n); }
    check(false, "%s: buffer %d at %zu:%s, not%s", name, k, q, got, want);
    return;
  }
  for (int k = 0; k < a->npictures; k++) if (memcmp(a->pictures[k].data, b->pictures[k].data, a->pictures[k].bytes)) { check(false, "%s: picture %d is another", name, k); return; }
  check(true, "%s", name);
}

// ---- Running a stage by itself, on numbers that depend on what they are for ----
static unsigned mixed(const GxBinding *b, int lane) { unsigned h = 77u + b->role * 131u + b->index * 7u + b->comp * 31u + (unsigned)lane * 1009u; for (const char *s = b->name; *s; s++) h = h * 31 + (unsigned char)*s; return h; }
static GxMachine *stage(const GxProgram *p, const World *w, const char **failed) {
  GxMachine *m = apxg_machine(p, LANES);
  memset(m->live, 1, LANES);
  memset(m->killed, 0, LANES);
  for (int k = 0; k < p->nbindings; k++) {
    const GxBinding *b = &p->bindings[k];
    uint64_t *wide = apxg_longs(m, b->slot);
    uint32_t *c = apxg_column(m, b->slot);
    for (int q = 0; q < LANES; q++) {
      seed = mixed(b, b->role == GX_IN_BASE_VERTEX || b->role == GX_IN_BASE_INSTANCE ? 0 : q);
      rand_r(&seed);
      float f = number();
      uint32_t n = rand_r(&seed) % 50;
      if (b->role == GX_IN_BUFFER) wide[q] = w->table.buffers[b->index];
      else if (b->role == GX_IN_TEXTURE) wide[q] = w->table.textures[b->index];
      else if (b->role == GX_IN_SAMPLER) wide[q] = w->table.samplers[b->index];
      else if (b->role == GX_IN_ARGUMENT && b->comp) wide[q] = w->given[b->index] ? w->given[b->index] : n;
      else if (b->role == GX_IN_SAMPLER_CONSTANT || b->role >= GX_OUT_POSITION) break;
      else if (b->role == GX_IN_FRONT_FACING) c[q] = n & 1;
      else if (b->role == GX_IN_VERTEX_ID) c[q] = (uint32_t)q;
      else if (b->role == GX_IN_INSTANCE_ID) c[q] = (uint32_t)q % 4;
      else if (b->cls == GX_FLOAT) memcpy(&c[q], &f, 4);
      else c[q] = n;
    }
  }
  apxg_run(m);
  *failed = m->failed;
  return m;
}
static void same_stage(const char *name, const GxProgram *a, const GxProgram *b, GxMachine *x, GxMachine *y) {
  int outs[2] = {0, 0};
  for (int s = 0; s < 2; s++) for (int k = 0; k < (s ? b : a)->nbindings; k++) outs[s] += (s ? b : a)->bindings[k].role >= GX_OUT_POSITION;
  check(outs[0] == outs[1], "%s gives %d numbers, not %d", name, outs[0], outs[1]);
  check(!memcmp(x->killed, y->killed, LANES), "%s discards others", name);
  check(a->early_tests == b->early_tests && a->writes_depth == b->writes_depth && a->kills == b->kills, "%s: when the tests are done", name);
  for (int k = 0; k < a->nbindings; k++) {
    const GxBinding *p = &a->bindings[k], *q = NULL;
    for (int j = 0; j < b->nbindings && !q; j++) { const GxBinding *o = &b->bindings[j]; if (o->role == p->role && o->index == p->index && o->comp == p->comp && !strcmp(o->name, p->name)) q = o; }
    if (p->role == GX_IN_SAMPLER_CONSTANT) continue;
    if (p->role < GX_OUT_POSITION) { if (q) check(p->interpolation == q->interpolation && p->at == q->at && (p->cls == q->cls || p->role != GX_IN_ATTRIBUTE), "%s: the input %s: %d, %d, %d; not %d, %d, %d", name, p->name, p->interpolation, p->at, p->cls, q->interpolation, q->at, q->cls); continue; }
    check(q && q->cls == p->cls, "%s: the output %d %d %d '%s'", name, p->role, p->index, p->comp, p->name);
    if (!q) continue;
    const float *f = apxg_floats(x, p->slot), *g = apxg_floats(y, q->slot);
    int bad = -1;
    for (int j = 0; j < LANES && bad < 0; j++) if (p->cls == GX_FLOAT ? !same_float(f[j], g[j]) : memcmp(&f[j], &g[j], 4) != 0) bad = j;
    check(bad < 0, "%s: the output %d %d %d '%s' at %d: %g, not %g", name, p->role, p->index, p->comp, p->name, bad, bad < 0 ? 0 : f[bad], bad < 0 ? 0 : g[bad]);
  }
}
static void one(AirLibrary *l, MtLibrary *text, const MtFunction *want, const char *file) {
  char name[120], *why = NULL, where[200];
  snprintf(name, sizeof name, "%s in %s", want->name, file);
  static const MtValue sets[3][3] = {{{0}}, {{0, NULL, {0x40200000}}, {1, NULL, {(uint32_t)-5, 6, 7, 8}}, {2, NULL, {1}}}, {{1, "many", {1, (uint32_t)-2, 3, 4}}, {0, "useOffset", {1}}, {1, "factor", {0x40400000}}}};
  const MtFunction *have = apxa_function(l, want->name, &why);
  check(have != NULL, "%s: %s", name, why ? why : "");
  free(why), why = NULL;
  if (!have) return;
  check(have->stage == want->stage && have->early == want->early && have->total_threads == want->total_threads, "%s: stage %d, %d, %u", name, have->stage, have->early, have->total_threads);
  check(have->narguments == want->narguments || !strcmp(want->name, "chosenConstants"), "%s: %d arguments, not %d", name, have->narguments, want->narguments);
  for (int k = 0; k < have->narguments; k++) {
    const MtMember *a = &have->arguments[k], *b = NULL;
    for (int q = 0; q < want->narguments; q++) if (!strcmp(want->arguments[q].name, a->name)) b = &want->arguments[q];
    if (!b && !strcmp(want->name, "chosenConstants")) continue;
    where[0] = 0;
    check(b && !strcmp(a->role, b->role) && a->index == b->index && alike(a->type, b->type, where, sizeof where, 0), "%s: the argument %s: %s %d, %s", name, a->name, a->role, a->index, where);
  }
  check(have->ninputs == want->ninputs, "%s: %d inputs", name, have->ninputs);
  for (int k = 0; k < have->ninputs && k < want->ninputs; k++) check(have->inputs[k].index == want->inputs[k].index && !strcmp(have->inputs[k].name, want->inputs[k].name) && alike(have->inputs[k].type, want->inputs[k].type, where, sizeof where, 0), "%s: the input %s", name, have->inputs[k].name);
  const MtConstant *constants;
  int nconstants = apxa_constants(l, want->name, &constants);
  GxSampler ways[] = {{.min = 1, .mag = 1, .mip = 2, .wrap = {2, 0, 3}, .compare = 1, .lod_max = 1000}, {.mip = 1, .wrap = {0, 5, 4}, .border = 2, .compare = 6, .lod_max = 1000}};
  for (int round = 0; round < (nconstants ? 3 : 2); round++) {
    int given = nconstants && round ? 3 : 0;
    GxProgram *p = apxa_program(l, want->name, sets[given ? round : 0], given, &why);
    check(p != NULL, "%s: %s", name, why ? why : "");
    free(why), why = NULL;
    GxProgram *q = apxm_program(text, want->name, sets[given ? round : 0], given, &why);
    check(q != NULL, "%s: the text: %s", name, why ? why : "");
    free(why), why = NULL;
    if (!p || !q) { apxg_program_free(p); apxg_program_free(q); return; }
    if (getenv("DUMP") && !strcmp(getenv("DUMP"), want->name) && !round) { char *d = apxg_dump(p); puts(d); free(d); d = apxg_dump(q); puts("the text:"); puts(d); free(d); }
    uint64_t how = apxg_handle(&ways[round & 1]);
    World *x = world(want, 100 + (unsigned)round, how), *y = world(want, 100 + (unsigned)round, how);
    if (want->stage == 3) {
      GxDispatch d = {.group = {8, 1, 1}, .groups = {LANES / 8, 1, 1}, .grid = {LANES, 1, 1}, .threadgroup_lengths = {256, 256}};
      if (!strcmp(want->name, "threads") || !strcmp(want->name, "shortThreads") || !strcmp(want->name, "readWrite")) d.group[0] = 4, d.group[1] = 2, d.groups[0] = 3, d.groups[1] = 2, d.grid[0] = 11, d.grid[1] = 4;
      d.program = p, d.table = x->table;
      const char *failed = apxg_dispatch(&d);
      check(!failed, "%s: %s", name, failed ? failed : "");
      d.program = q, d.table = y->table;
      failed = apxg_dispatch(&d);
      check(!failed, "%s: the text: %s", name, failed ? failed : "");
    } else {
      const char *failed, *other;
      GxMachine *m = stage(p, x, &failed), *n = stage(q, y, &other);
      check(!failed && !other, "%s: %s %s", name, failed ? failed : "", other ? other : "");
      same_stage(name, p, q, m, n);
      apxg_machine_free(m); apxg_machine_free(n);
    }
    same_world(name, x, y);
    world_end(x); world_end(y);
    apxg_handle_free(how);
    apxg_forget(p); apxg_forget(q);
    apxg_program_free(p); apxg_program_free(q);
  }
}
void compiled(const void *bytes, size_t n, const char *source, const char *file) {
  char *why = NULL;
  AirLibrary *l = apxa_open(bytes, n, &why);
  check(l != NULL, "%s: %s", file, why ? why : "");
  free(why);
  MtLibrary *text = compile(source);
  const MtFunction *all;
  int count = text ? apxm_functions(text, &all) : 0;
  check(l && apxa_functions(l) == count, "%s: %d functions, not %d", file, l ? apxa_functions(l) : 0, count);
  for (int k = 0; l && k < count; k++) one(l, text, &all[k], file);
  printf("%s: %d functions\n", file, count);
  apxa_release(l);
  if (text) apxm_release(text);
}
