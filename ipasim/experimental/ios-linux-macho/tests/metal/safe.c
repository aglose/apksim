// What shaders, files and texts that are wrong must not do: reach memory that is not theirs, run or grow without an end, or end the process.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "bits.h"
#include "gpu_air.h"
#include "test.h"
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + (double)t.tv_nsec / 1e9; }

static void ranges(void) {
  // Memory that lies in other memory, and two from the same start.
  static uint8_t all[1000];
  apxg_memory_add(all, 1000);
  apxg_memory_add(all + 100, 50);
  check(apxg_reachable((uintptr_t)all + 200, 4) && apxg_reachable((uintptr_t)all + 100, 400), "behind a smaller piece in the middle of a larger one");
  apxg_memory_add(all, 10);
  check(apxg_reachable((uintptr_t)all + 5, 20), "two pieces from the same start, the smaller one last");
  apxg_memory_remove(all, 1000);
  check(!apxg_reachable((uintptr_t)all + 200, 4) && !apxg_reachable((uintptr_t)all + 5, 20) && apxg_reachable((uintptr_t)all + 5, 5) && apxg_reachable((uintptr_t)all + 100, 50), "the larger one is taken away, the others stay");
  check(!apxg_reachable((uintptr_t)all + 100, 51) && !apxg_reachable((uintptr_t)all + 100, SIZE_MAX), "beyond the end");
  apxg_memory_remove(all, 10);
  apxg_memory_remove(all + 100, 50);
  check(!apxg_reachable((uintptr_t)all, 1) && !apxg_reachable((uintptr_t)all + 100, 1), "all are gone");
  // The same from a program, whose machine remembers where it was allowed.
  MtLibrary *l = compile("kernel void copy(device float *a [[buffer(0)]], device float *b [[buffer(1)]], uint i [[thread_position_in_grid]]) { b[i] = a[i]; }");
  GxProgram *p = program(l, "copy");
  float *a = shared(400), *b = shared(400);
  for (int k = 0; k < 100; k++) a[k] = (float)k;
  apxg_memory_add(a + 10, 40);
  run_kernel(p, (void *[]){a, b}, 2, 100, 10);
  for (int k = 0; k < 100; k++) check(b[k] == (float)k, "copied over a piece in the middle: %d became %g", k, b[k]);
  apxg_memory_remove(a + 10, 40);
  unshared(a); unshared(b);
  apxg_forget(p); apxg_program_free(p);
  apxm_release(l);
  // A function that is called by itself, with addresses of nothing: each reads as 0, on every lane.
  l = compile("[[visible]] float wild(device const half4 *a, device const uchar *b, device const float4x4 *c, int n) { return float(a[n].x) + float(b[n]) + c[n][1].y + c[0][3].w; }");
  p = program(l, "wild");
  static const uint64_t starts[] = {0, 1, 8, 4096, 0x4ffff8000, 0x7fffffffffff, 0x800000000000, 0xbebebebebebebebe, 0x8000000000000000, (uint64_t)-1, (uint64_t)-2, (uint64_t)-8, (uint64_t)-64, (uint64_t)-4096};
  const unsigned many = sizeof starts / sizeof *starts;
  for (unsigned round = 0; round < 400; round++) {
    GxMachine *m = apxg_machine(p, 8);
    memset(m->live, 1, 8), memset(m->killed, 0, 8);
    int out = 0;
    for (int k = 0; k < p->nbindings; k++) {
      const GxBinding *q = &p->bindings[k];
      if (q->role == GX_OUT_RESULT) out = q->slot;
      for (unsigned j = 0; j < 8 && q->role == GX_IN_ARGUMENT; j++) if (q->comp) apxg_longs(m, q->slot)[j] = starts[round < many ? round : (round * 7 + j * (round / 14) + (unsigned)k) % many]; else apxg_column(m, q->slot)[j] = round & 1 ? j : 0u - j;
    }
    apxg_run(m);
    for (int j = 0; j < 8; j++) check(!m->failed && apxg_floats(m, out)[j] == 0, "addresses of nothing, round %u: %g", round, apxg_floats(m, out)[j]);
    apxg_machine_free(m);
  }
  apxg_program_free(p);
  apxm_release(l);
}


// ---- Programs that nobody may run ----
static void programs(void) {
  static const char *const names[] = {"a column that is not there", "half a jump to nowhere", "a jump to nowhere", "an operation of textures", "a sampler", "a text", "a copy of less than nothing", "a component", "an unknown operation", "a constant's column"};
  for (int k = 0; k < 10; k++) {
    GxProgram *p = apxg_program();
    int a = apxg_slots(p, 2), last = apxg_slots(p, 1);
    apxg_bind(p, GX_IN_BUFFER, 0, 0, GX_UINT, a);
    if (k == 0) apxg_emit(p, (GxInst){.op = GX_ST32, .a = a, .b = 1000000});
    if (k == 1) apxg_emit(p, (GxInst){.op = GX_BRANCH, .a = last, .b = -1, .i = 0});
    if (k == 2) apxg_emit(p, (GxInst){.op = GX_JUMP, .i = 77});
    if (k == 3) apxg_emit(p, (GxInst){.op = GX_TEX, .i = 3});
    if (k == 4) apxg_bind(p, GX_IN_SAMPLER_CONSTANT, 5, 0, GX_UINT, a);
    if (k == 5) apxg_emit(p, (GxInst){.op = GX_GAP, .i = 9});
    if (k == 6) apxg_emit(p, (GxInst){.op = GX_COPY, .a = a, .b = a, .i = -8});
    if (k == 7) apxg_bind(p, GX_OUT_POSITION, 0, 4, GX_FLOAT, last);
    if (k == 8) apxg_emit(p, (GxInst){.op = 9999, .d = last});
    if (k == 9) apxg_emit(p, (GxInst){.op = GX_MOV, .d = -1, .a = last});
    if (k != 1 && k != 2) apxg_emit(p, (GxInst){.op = GX_RETURN});
    const char *why = apxg_finish(p);
    check(why && *why, "a program with %s was taken", names[k]);
    apxg_program_free(p);
  }
}

// ---- Compiled ones ----
static char *whole_file(const char *folder, const char *name, size_t *n) {
  char path[600];
  snprintf(path, sizeof path, "%s/%s", folder, name);
  FILE *f = fopen(path, "rb");
  check(f != NULL, "%s is missing", path);
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  *n = (size_t)ftell(f);
  rewind(f);
  char *b = malloc(*n + 1);
  if (fread(b, 1, *n, f) != *n) *n = 0;
  fclose(f);
  return b;
}
static void give(void *context, int n, GxClass cls, uint32_t *column, uint64_t *wide, int from, int count) {
  (void)n, (void)cls, (void)from;
  for (int k = 0; k < count; k++) if (wide) wide[k] = 0; else memcpy(&column[k], context, 4);
}
static void take(void *context, int n, GxClass cls, uint32_t *column, uint64_t *wide, int from, int count) { (void)cls, (void)wide, (void)count; if (!from && !n) memcpy((float *)context + 1, column, 4); }
// A function either gives this number for 2, or cannot be had, with a reason that has this in it; and either soon.
static void visible(AirLibrary *l, const char *name, const char *no, float want, const MtValue *given) {
  char *why = NULL;
  double from = now();
  GxProgram *p = apxa_program(l, name, given, given != NULL, &why);
  double took = now() - from;
  check(took < 30, "%s took %.0f s", name, took);
  if (no) check(!p && why && strstr(why, no), "%s: %s", name, p ? "was taken" : why ? why : "no reason");
  else {
    float x[2] = {2, -1};
    const char *failed = p ? apxa_call(p, 3, give, take, x) : why;
    check(!failed && x[1] == want, "%s: %s, %g, not %g", name, failed ? failed : "", x[1], want);
  }
  apxg_program_free(p);
  free(why);
}
static AirLibrary *library(const void *module, size_t n, const char *const *names, int count) {
  size_t size;
  char *why = NULL;
  uint8_t *b = metallib(module, n, names, count, &size);
  AirLibrary *l = apxa_open(b, size, &why);
  check(l != NULL, "a library: %s", why ? why : "");
  free(why); free(b);
  return l;
}
uint8_t *safe_only(const uint8_t *bytes, size_t n, const char *list, int which, size_t *size) {  // the module with one stage, as every function has one of its own
  Item *top = bits_read(bytes, n);
  check(top != NULL, "wrong.bc cannot be read");
  for (int k = 0; top && k < top->nitems; k++) for (int j = 0; j < top->items[k].nitems; j++) {
    Item *b = &top->items[k].items[j];
    char name[64] = "";
    for (int r = 0; b->block && b->code == 15 && r < b->nitems; r++) {
      Item *i = &b->items[r];
      if (i->code == 4 && i->n < 64) { for (int c = 0; c < i->n; c++) name[c] = (char)i->v[c]; name[i->n] = 0; }
      if (i->code != 10 || strncmp(name, "air.", 4) || !strcmp(name, "air.function_constants")) continue;
      if (strcmp(name, list) || which >= i->n) i->n = 0; else i->v[0] = i->v[which], i->n = 1;
    }
  }
  uint8_t *b = top ? bits_write(top, size) : NULL;
  bits_free(top);
  return b;
}
static void wrong_functions(const char *folder) {
  static const struct { const char *list; int which; const char *name, *no; float want; } cases[] = {
      {"air.visible", 0, "defined", NULL, 0}, {"air.visible", 1, "marked", NULL, 1073741824}, {"air.visible", 2, "sincos", "air.sincos", 0}, {"air.visible", 3, "expect", "llvm.expect", 0}, {"air.visible", 4, "saturated", "llvm.fptosi.sat", 0},
      {"air.visible", 5, "reduced", "llvm.vector.reduce", 0}, {"air.visible", 6, "overflow", "llvm.sadd.with.overflow", 0}, {"air.visible", 7, "nothing", NULL, 0}, {"air.visible", 8, "large", "a call with too many numbers", 0}, {"air.visible", 9, "late", NULL, 7},
      {"air.visible", 10, "exchanged", NULL, 3 << 8 | 5 << 4 | 1}, {"air.visible", 11, "empty", NULL, 2}, {"air.visible", 12, "doubled", "air.sample_texture_2d", 0}, {"air.visible", 14, "packed", "pack.unorm4x8", 0}, {"air.visible", 13, "calls", "a function of too many blocks", 0},
      {"air.vertex", 0, "position", "air.position", 0}, {"air.vertex", 1, "attribute", "air.vertex_input", 0}, {"air.fragment", 0, "color", "air.render_target", 0}, {"air.kernel", 0, "within", "a type within itself", 0}, {"air.kernel", 1, "branching", "too large", 0}};
  size_t n = 0;
  char *b = whole_file(folder, "wrong.bc", &n);
  if (!b) return;
  for (size_t k = 0; k + 5 < n; k++) if (!memcmp(b + k, "llvm_", 5)) b[k + 4] = '.';
  for (size_t k = 0; k < sizeof cases / sizeof *cases; k++) if (!getenv("CASE") || !strcmp(getenv("CASE"), cases[k].name)) {
    size_t size = 0;
    uint8_t *m = safe_only((uint8_t *)b, n, cases[k].list, cases[k].which, &size);
    AirLibrary *l = m ? library(m, size, &cases[k].name, 1) : NULL;
    if (l) visible(l, cases[k].name, cases[k].no, cases[k].want, NULL);
    if (l && !k) visible(l, cases[k].name, NULL, 1, &(MtValue){.index = 0, .bits = {0x3f800000}});
    apxa_release(l);
    free(m);
  }
  free(b);
}
// Modules that LLVM would not write. The types: 0 float, 1 an address, 2 a function that gives a float, 3 a byte, 4 many bytes, 5 an integer.
enum { FLOAT, ADDRESS, FUNCTION, BYTE, MANY, INTEGER, OWN };
static Item *module(uint64_t global, uint64_t initial, int nested) {
  Item *top = calloc(1, sizeof *top), *m = bits_add(top, true, 8, NULL, 0);
  REC(m, 1, 1);
  Item *t = bits_add(m, true, 17, NULL, 0);
  bits_add(t, false, 3, NULL, 0); REC(t, 25, 0); REC(t, 21, 0, FLOAT); REC(t, 7, 8); REC(t, 11, 100000, BYTE); REC(t, 7, 32);
  for (int k = 0; k < nested; k++) REC(t, 11, 1, k ? (uint64_t)OWN + (uint64_t)k - 1 : FLOAT);
  REC(m, 7, global, 3, initial, 0, 0);
  REC(m, 8, FUNCTION, 0, 0, 0);
  return top;
}
static void finish_module(Item *top, uint64_t code, uint64_t address, const char *name, const char *no) {
  Item *m = &top->items[0], *s = bits_add(m, true, 14, NULL, 0), *entry = REC(s, 1, 1);
  (void)entry;
  for (const char *c = "main"; *c; c++) { Item *r = &s->items[0]; r->v = realloc(r->v, 64 * sizeof *r->v); r->v[r->n++] = (uint64_t)*c; }
  Item *d = bits_add(m, true, 15, NULL, 0);
  REC(d, 2, ADDRESS, 1); bits_add(d, false, 3, NULL, 0); REC(d, 3, 1, 2, 2);
  uint64_t letters[16];
  int n = 0;
  for (const char *c = "air.visible"; *c; c++) letters[n++] = (uint64_t)*c;
  bits_add(d, false, 4, letters, n); REC(d, 10, 2);
  Item *f = bits_add(m, true, 12, NULL, 0);
  REC(f, 1, 1); REC(f, code, address, FLOAT, 0, 0); REC(f, 10, 1);
  size_t size;
  uint8_t *b = bits_write(top, &size);
  AirLibrary *l = library(b, size, (const char *[]){"main"}, 1);
  if (l) {
    char *why = NULL;
    GxProgram *p = apxa_program(l, "main", NULL, 0, &why);
    check(!p && why && strstr(why, no), "%s: %s", name, p ? "was taken" : why ? why : "no reason");
    apxg_program_free(p);
    free(why);
  }
  apxa_release(l);
  free(b);
  bits_free(top);
}
static void modules(void) {
  uint64_t *bytes = malloc(100000 * sizeof *bytes);
  for (int k = 0; k < 100000; k++) bytes[k] = 65;
  // Values: 0 the variable, 1 the function, 2 bytes, 3 the address of a byte in them, 4 a zero. What is loaded: the fourth, or the first.
  for (int k = 0; k < 2; k++) {
    Item *top = module(FLOAT, 3, 0), *c = bits_add(&top->items[0], true, 11, NULL, 0);
    REC(c, 1, MANY); bits_add(c, false, 8, bytes, 100000); REC(c, 1, ADDRESS); REC(c, 12, BYTE, MANY, 2); REC(c, 1, FLOAT); bits_add(c, false, 2, NULL, 0);
    finish_module(top, 20, k ? 5 : 2, k ? "a variable of 4 bytes that begins with 100000" : "an address made of 100000 bytes", k ? "does not fit" : "no address");
  }
  Item *top = module(OWN + 199999, 3, 200000), *c = bits_add(&top->items[0], true, 11, NULL, 0);
  REC(c, 1, OWN + 199999); bits_add(c, false, 2, NULL, 0); REC(c, 1, ADDRESS); bits_add(c, false, 2, NULL, 0); REC(c, 1, FLOAT); bits_add(c, false, 2, NULL, 0);
  finish_module(top, 20, 5, "200000 types in each other", "too deeply");
  top = module(FLOAT, 3, 0);
  REC(&top->items[0].items[1], 11, 4, 12345);
  finish_module(top, 20, 3, "a type that is not there", "an unknown type");
  // Beginnings of modules, one after the other, of which each has half of the file behind it.
  size_t many = 400000;
  uint8_t *b = calloc(1, many);
  for (size_t k = 0; k + 4 <= many; k += 4) memcpy(b + k, "BC\xC0\xDE", 4);
  AirLibrary *l = library(b, many, (const char *[]){"main"}, 1);
  double from = now();
  char *why = NULL;
  check(!l || (!apxa_function(l, "main", &why) && why), "a file of beginnings");
  check(now() - from < 40, "a file of beginnings took %.0f s", now() - from);
  apxa_release(l);
  free(why); free(b); free(bytes);
}

// ---- Texts ----
static void texts(void) {
  static const struct { const char *text, *no; } cases[] = {
      {"constant float a[1048577][4096] = {{0},{1,2,3}};", "more than 256 MB"},
      {"struct S { float x; S a; };\nkernel void k() {}", "not complete"}, {"struct S { sampler s; device float *p[struct S {}]; };\nkernel void k() {}", "not complete"}, {"struct S { int a, b[S(1).a]; };\nkernel void k() {}", "not complete"}, {"struct S { int a, b[((device S *)0)->a]; };\nkernel void k() {}", ""}, {"struct S { S a[3]; };\nkernel void k() {}", "not complete"}, {"struct S { device array<S, 3> *a; };\nkernel void k() {}", "not complete"}, {"struct S { device S *next; float x; }; kernel void k(device S *s [[buffer(0)]]) { s->x = s->next->x; }", "*"},
      {"kernel void k(array<texture2d<float>, 3000> t, device float *o) { o[0] = 1; }", "more textures"},
      {"struct S { array<array<texture2d<float>, 100>, 100> t; }; kernel void k(constant S &s [[buffer(0)]]) {}", "*"},
      {"#define F(a,b,c,d,e,f,g,h,...) a\nkernel void k() {}", "more than 8 parameters"},
      {"kernel void k(depth2d<float4x4> t [[texture(0)]], device float *o [[buffer(0)]]) { o[0] = float(t.read(uint2(0))[0][0]); }", "texture of 'float4x4'"},
      {"kernel void k(device uint *o [[buffer(0)]]) { o[0] = pack_float_to_unorm10a2(1.0f); }", "takes a vector of 4"},
      {"kernel void k(device uint *o [[buffer(0)]]) { o[0] = pack_float_to_unorm4x8(float2(1.0f)); }", "takes a vector of 4"},
      {"kernel void k(device float4 *o [[buffer(0)]]) { o[0] = unpack_unorm4x8_to_float(uint2(1)); }", "takes one number"},
      {"#include <metal_stdlib>\nusing namespace metal", "expected ';'"}, {"typedef float X", ""}, {"static_assert(1", "expected ';'"}, {"constant int a = 1", "';'"}, {"struct S { float x;", ""}, {"enum E { A, B", ""},
      {"kernel void k(", ""}, {"kernel void k() { if (", ""}, {"kernel void k() { float a[", ""}, {"#define A(x", "*"}, {"#define F(x) x\nkernel void k() { F(", ""}, {"#if", ""}, {"#if (", ""}, {"#define", "*"}, {"#undef", "*"},
      {"struct I { float4x4 m [[attribute(0)]]; }; vertex float4 v(I i [[stage_in]]) { return i.m[0]; }", "[[attribute]] of type 'float4x4'"},
      {"struct I { float m[64] [[attribute(0)]]; }; vertex float4 v(I i [[stage_in]]) { return i.m[9]; }", "[[attribute]] of type 'float[64]'"},
      {"struct O { float4x4 c [[color(8)]]; }; fragment O f() { O o; o.c = float4x4(1); return o; }", "[[color]] of type 'float4x4'"},
      {"struct O { float4x4 p [[position]]; }; vertex O v() { O o; o.p = float4x4(1); return o; }", "[[position]] of type 'float4x4'"},
      {"struct O { float4 p [[position]]; float c[20] [[clip_distance]]; }; vertex O v() { O o; o.p = 0; return o; }", "[[clip_distance]] of type 'float[20]'"},
      {"fragment float4 f(float4x4 c [[color(0)]]) { return c[0]; }", "[[color]] of type 'float4x4'"},
      {"constant int a = 1 / 0;\nkernel void k(device int *o [[buffer(0)]]) { o[0] = a; }", NULL}, {"#if (-9223372036854775807 - 1) / -1\n#endif\nkernel void k() {}", NULL}, {"#if (-9223372036854775807 - 1) % -1\n#endif\nkernel void k() {}", NULL},
      {"constant int a[a[0]] = {1};", ""}, {"constant int n = n; kernel void k(device int *o [[buffer(0)]]) { o[0] = n; }", ""},
      {"kernel void k(device int *o [[buffer(0)]]) { int a = as_type<int>(sampler()); }", ""},
      {"kernel void k(device int *o [[buffer(0)]]) { o[0] = extract_bits(1); }", ""}, {"kernel void k(device int *o [[buffer(0)]]) { o[0] = insert_bits(1, 2); }", ""}, {"kernel void k(device int *o [[buffer(0)]]) { o[0] = mad24(1, 2); }", ""},
      {"kernel void k(device float *o [[buffer(0)]]) { o[0] = select(1.0f); }", ""}, {"kernel void k(device atomic_int *o [[buffer(0)]]) { atomic_compare_exchange_weak_explicit(o, 1, 2, memory_order_relaxed, memory_order_relaxed); }", ""},
      {"kernel void k(device float *o [[buffer(0)]]) { o[0] = sincos(1.0f, 2.0f); }", ""},
      {"kernel void k() { float x = 1; \xc3\xa9 }", "unexpected character '\xc3\xa9'"}, {"kernel void k() { \xe2\x82\xac }", "unexpected character '\xe2\x82\xac'"}, {"kernel void k() { \xc3( }", "'\\xc3'"}, {"kernel void k() { \xff }", "'\\xff'"},
  };
  for (size_t k = 0; k < sizeof cases / sizeof *cases; k++) {
    char *why = NULL;
    double from = now();
    MtLibrary *l = apxm_compile(cases[k].text, NULL, 0, &why);
    const MtFunction *f;
    if (l && apxm_functions(l, &f)) { GxProgram *p = apxm_program(l, f[0].name, NULL, 0, &why); if (!p) { apxm_release(l); l = NULL; } apxg_program_free(p); }
    if (cases[k].no && *cases[k].no == '*') check(true, "either");
    else if (cases[k].no) check(!l && why && strstr(why, cases[k].no), "%s: %s", cases[k].text, why ? why : "was taken"); else check(l != NULL, "%s: %s", cases[k].text, why ? why : "no reason");
    for (const char *c = why; c && *c;) { int n = apxg_utf8(c, strlen(c)); check(n > 0, "%s: the reason is not UTF-8", cases[k].text); c += n ? n : 1; }
    check(now() - from < 30, "%s took %.0f s", cases[k].text, now() - from);
    apxm_release(l);
    free(why);
  }
}
// Loops at each place among the instructions, whose list moves when it grows.
static void loops(void) {
  char s[4000];
  float *o = shared(64);
  for (int k = 0; k < 90; k++) {
    int n = sprintf(s, "kernel void k(device float *o [[buffer(0)]]) { float a = 0; ");
    for (int j = 0; j < k; j++) n += sprintf(s + n, "-a; ");  // one instruction each
    sprintf(s + n, " for (int i = 0; i < 5; i++) { a += 1; } while (a < 9) { a += 1; } do { a += 2; } while (a < 19); switch (int(a)) { case 19: a += 1; break; default: a = 0; } if (a > 1) { a += 1; } else { a = 7; } o[0] = a; }");
    MtLibrary *l = compile(s);
    GxProgram *p = program(l, "k");
    o[0] = 0;
    run_kernel(p, (void *[]){o}, 1, 1, 1);
    check(o[0] == 21, "loops after %d instructions: %g", k, o[0]);
    apxg_forget(p); apxg_program_free(p);
    apxm_release(l);
  }
  unshared(o);
}
// Texts that are small and ask for much: brackets in brackets, functions that call the next one twice, macros that name the last one twice, long lists.
static void large_texts(void) {
  static const char *const names[] = {"brackets", "signs", "blocks", "calls", "macros", "conditions", "types", "arrays", "blocks in a row", "macros in a row", "a long name in a message", "choices"};
  enum { ROOM = 1 << 20 };
  char *s = malloc(ROOM);
  for (int k = 0; k < 12; k++) {
    size_t n = 0;
    int few = k == 3 || k == 4 ? 60 : 50000;
#define PUT(...) (n += (size_t)snprintf(s + n, ROOM - n, __VA_ARGS__))
    if (k == 0) { PUT("constant int a = "); for (int j = 0; j < few; j++) PUT("("); }
    if (k == 1) { PUT("constant int a = "); for (int j = 0; j < few; j++) PUT("- "); PUT("1; kernel void k(device int *o [[buffer(0)]]) { o[0] = a; }"); }
    if (k == 2) { PUT("kernel void k() "); for (int j = 0; j < few; j++) PUT("{"); }
    if (k == 3) { PUT("void f0() {} "); for (int j = 1; j < few; j++) PUT("void f%d() { f%d(); f%d(); } ", j, j - 1, j - 1); PUT("kernel void k() { f%d(); }", few - 1); }
    if (k == 4) { PUT("#define m0 1 +\n"); for (int j = 1; j < few; j++) PUT("#define m%d m%d m%d\n", j, j - 1, j - 1); PUT("constant int a = m%d 1;", few - 1); }
    if (k == 5) { PUT("#if "); for (int j = 0; j < few; j++) PUT("!"); PUT("1\n#endif\n"); }
    if (k == 6) { PUT("typedef "); for (int j = 0; j < few; j++) PUT("array<"); }
    if (k == 7) { PUT("constant float a"); for (int j = 0; j < few; j++) PUT("[1]"); PUT(" = 1;"); }
    if (k == 8) { PUT("kernel void k(device int *o [[buffer(0)]]) {"); for (int j = 0; j < 20000; j++) PUT("if (o[%d]) o[0]++;", j); PUT("}"); }
    if (k == 9) { for (int j = 0; j < 20000; j++) PUT("#define n%d n%d\n", j + 1, j); PUT("constant int a = n20000;"); }
    if (k == 10) { PUT("kernel void k() { return "); for (int j = 0; j < 399; j++) PUT("x"); PUT("; }  \"\xc3\xa9"); for (int j = 0; j < 300; j++) PUT("\xe2\x82\xac"); PUT("\""); }
    if (k == 11) { PUT("constant int a = "); for (int j = 0; j < few / 2; j++) PUT("1?1:"); PUT("1; kernel void k(device int *o [[buffer(0)]]) { o[0] = a; }"); }
    char *why = NULL;
    double from = now();
    MtLibrary *l = apxm_compile(s, NULL, 0, &why);
    GxProgram *p = l && (k == 3 || k == 8) ? apxm_program(l, "k", NULL, 0, &why) : NULL;
    check(why && !p && (!l || k == 3 || k == 8), "%s: %s", names[k], why ? why : "taken");
    check(now() - from < 30, "%s took %.0f s", names[k], now() - from);
    for (const char *c = why; c && *c;) { int whole = apxg_utf8(c, strlen(c)); if (!whole) { check(false, "%s: the reason is not UTF-8", names[k]); break; } c += whole; }
    apxg_program_free(p);
    apxm_release(l);
    free(why);
  }
  free(s);
}
static void own_columns(void) {  // what is assigned is made of the columns that it goes to
  static const struct { const char *text; float want[4]; } cases[] = {{"a.xy = a.yx;", {2, 1, 3, 4}}, {"a = float4(a.y, a.z, a.w, a.x);", {2, 3, 4, 1}}, {"a = a.wzyx;", {4, 3, 2, 1}}, {"a.zw = a.xz;", {1, 2, 1, 3}}, {"a.yzw = a.xyz;", {1, 1, 2, 3}},
      {"S s; s.a = a.x; s.b = a.y; s = S{s.b, s.a}; a.x = s.a; a.y = s.b;", {2, 1, 3, 4}}, {"float2x2 m = float2x2(a.xy, a.zw); m = float2x2(m[1], m[0]); a = float4(m[0], m[1]);", {3, 4, 1, 2}}, {"float2x2 m = float2x2(a.xy, a.zw); m[0] = m[0].yx; a.xy = m[0];", {2, 1, 3, 4}},
      {"int j = int(a.x); a[j] = a.x; a[j - 1] = a[j + 1];", {3, 1, 3, 4}}, {"a.xy += a.yx;", {3, 3, 3, 4}}, {"a.xyz = a.zxy * 1.0f;", {3, 1, 2, 4}}};
  for (size_t k = 0; k < sizeof cases / sizeof *cases; k++) {
    char source[600];
    snprintf(source, sizeof source, "struct S { float a, b; };\nkernel void k(device float4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { float4 a = o[i]; %s o[i] = a; }", cases[k].text);
    MtLibrary *l = compile(source);
    if (!l) continue;
    GxProgram *p = program(l, "k");
    float *o = shared(16);
    for (int j = 0; j < 4; j++) o[j] = (float)j + 1;
    run_kernel(p, (void *[]){o}, 1, 1, 1);
    check(!memcmp(o, cases[k].want, 16), "%s: %g %g %g %g", cases[k].text, o[0], o[1], o[2], o[3]);
    unshared(o);
    apxg_forget(p); apxg_program_free(p);
    apxm_release(l);
  }
}

// ---- Running and drawing ----
static void machines(void) {
  // A machine that is used again has memory for all lanes that it runs.
  MtLibrary *l = compile("kernel void own(device float *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { float a[8]; for (int k = 0; k < 8; k++) a[(k + i) % 8] = k + i; float s = 0; for (int k = 0; k < 8; k++) s += a[k]; o[i] = s; }\n"
                         "kernel void before(device float *o [[buffer(0)]], device float *none [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = none[-1 - int(i)]; none[-1 - int(i)] = 3; }\n"
                         "struct A { texture2d<float> t [[id(0)]]; texture2d<float, access::write> w [[id(1)]]; };\n"
                         "kernel void reads(constant A &a [[buffer(0)]], device float4 *o [[buffer(1)]]) { o[0] = a.t.read(uint2(0)); a.w.write(float4(1), uint2(0)); }\n"
                         "kernel void ends(device int *o [[buffer(0)]]) { while (o[0] == 0) o[1]++; }");
  if (!l) return;
  GxProgram *p = program(l, "own");
  float *o = shared(64 * sizeof *o);
  for (int round = 0; round < 3; round++) {
    uint32_t n = (uint32_t[]){1, 5, 8}[round];
    memset(o, 0, 64 * sizeof *o);
    run_kernel(p, (void *[]){o}, 1, n, n);
    for (uint32_t k = 0; k < n; k++) check(o[k] == 28 + 8 * (float)k, "lane %u of %u has %g", k, n, o[k]);
  }
  apxg_forget(p); apxg_program_free(p);
  p = program(l, "before");
  o[0] = o[1] = 5;
  run_kernel(p, (void *[]){o, NULL}, 2, 2, 2);
  check(o[0] == 0 && o[1] == 0, "before the first address: %g %g", o[0], o[1]);
  apxg_forget(p); apxg_program_free(p);
  // The number of a sampler where a texture should be, and any other.
  GxSampler s = {.lod_max = 1000};
  uint64_t *handles = shared(2 * sizeof *handles), own = apxg_handle(&s);
  p = program(l, "reads");
  for (int k = 0; k < 4; k++) {
    handles[0] = handles[1] = k == 0 ? own : k == 1 ? own + 1 : k == 2 ? ~0ull : own | 1ull << 40;
    o[0] = 9;
    run_kernel(p, (void *[]){handles, o}, 2, 1, 1);
    check(o[0] == 0, "a texture that is none: %g", o[0]);
  }
  apxg_handle_free(own + 12345), apxg_handle_free(~0ull);
  apxg_handle_free(own);
  unshared(handles);
  apxg_forget(p); apxg_program_free(p);
  p = program(l, "ends");
  GxDispatch d = {.program = p, .group = {8, 1, 1}, .groups = {4, 1, 1}, .grid = {32, 1, 1}, .table.buffers = {(uintptr_t)o}};
  memset(o, 0, 8);
  double from = now();
  const char *why = apxg_dispatch(&d);
  check(why && now() - from < 12, "a kernel without an end: %s after %.0f s", why ? why : "nothing", now() - from);
  d.group[0] = 0xffffffff, d.group[1] = d.group[2] = 0xffffffff;
  check((why = apxg_dispatch(&d)) != NULL, "a group of 2^96 threads");
  unshared(o);
  apxg_forget(p); apxg_program_free(p);
  apxm_release(l);
}
enum { SIDE = 16 };
typedef struct { GxDraw d; GxTexture color; uint8_t pixels[SIDE * SIDE * 4]; GxProgram *v, *f; GxLink *link; } Scene;
static Scene *scene(MtLibrary *l, const char *v, const char *f) {
  Scene *s = calloc(1, sizeof *s);
  char *why = NULL;
  s->v = program(l, v), s->f = program(l, f);
  s->color = (GxTexture){.format = apxg_format(70), .type = GX_2D, .levels = 1, .samples = 1, .width = SIDE, .height = SIDE, .depth = 1, .slices = 1, .swizzle = {2, 3, 4, 5}};
  s->color.level[0].data = s->pixels, s->color.level[0].row = SIDE * 4, s->color.level[0].image = SIDE * SIDE * 4;
  s->link = apxg_link(s->v, s->f, &why);
  check(s->link != NULL, "link: %s", why ? why : "");
  s->d = (GxDraw){.vertex = s->v, .fragment = s->f, .link = s->link, .rasterize = true, .width = SIDE, .height = SIDE, .layers = 1, .samples = 1, .nviewports = 1, .viewports = {{0, 0, SIDE, SIDE, 0, 1}}, .front_clockwise = true, .depth_compare = 7,
                  .primitive = 3, .count = 3, .instances = 1};
  s->d.blend[0].mask = 15, s->d.color[0].texture = &s->color;
  return s;
}
static void scene_end(Scene *s) { apxg_link_free(s->link); apxg_forget(s->v); apxg_forget(s->f); apxg_program_free(s->v); apxg_program_free(s->f); free(s); }
static int filled(const Scene *s) { int n = 0; for (int k = 0; k < SIDE * SIDE; k++) n += s->pixels[k * 4] != 0; return n; }
static void drawing(void) {
  static const char source[] = "struct V { float4 position [[position]]; };\n"
      "vertex V all(uint i [[vertex_id]]) { V v; v.position = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); return v; }\n"
      "fragment float4 red() { return float4(1); }\nfragment float4 ends(V v [[stage_in]]) { while (v.position.x > 0) {} return float4(1); }\n"
      "struct I { float2 uv [[attribute(0)]]; }; struct U { float4 position [[position]]; float y; };\n"
      "vertex U half_of(I in [[stage_in]], uint i [[vertex_id]]) { U v; v.position = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); v.y = in.uv.y; return v; }\n"
      "fragment float4 shown(U u [[stage_in]]) { return float4(u.y); }\n"
      "struct C { float4 position [[position]]; float cut [[clip_distance]] [8]; float4 a, b, c, d, e, f, g, h, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16, a17, a18, a19, a20, a21, a22, a23; };\n"
      "vertex C cut(uint i [[vertex_id]], constant float *n [[buffer(0)]]) { C v; v.position = float4(n[i * 12], n[i * 12 + 1], n[i * 12 + 2], n[i * 12 + 3]); for (int k = 0; k < 8; k++) v.cut[k] = n[i * 12 + 4 + k]; v.a = v.b = v.c = v.d = v.e = v.f = v.g = v.h = v.a0 = v.a1 = v.a2 = v.a3 = v.a4 = v.a5 = v.a6 = v.a7 = v.a8 = v.a9 = v.a10 = v.a11 = v.a12 = v.a13 = v.a14 = v.a15 = v.a16 = v.a17 = v.a18 = v.a19 = v.a20 = v.a21 = v.a22 = v.a23 = v.position; return v; }\n"
      "struct D { float4 a, b, c, d, e, f, g, h, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16, a17, a18, a19, a20, a21, a22, a23; };\nfragment float4 cuts(D v [[stage_in]]) { return v.a + v.b + v.c + v.d + v.e + v.f + v.g + v.h + v.a0 + v.a1 + v.a2 + v.a3 + v.a4 + v.a5 + v.a6 + v.a7 + v.a8 + v.a9 + v.a10 + v.a11 + v.a12 + v.a13 + v.a14 + v.a15 + v.a16 + v.a17 + v.a18 + v.a19 + v.a20 + v.a21 + v.a22 + v.a23; }\n";
  MtLibrary *l = compile(source);
  if (!l) return;
  // A number that starts strips anew is an ordinary one in a list: of a vertex far away.
  static const uint16_t indices[6] = {0, 1, 2, 0, 1, 65535};
  static const uint32_t wide[6] = {0, 1, 2, 0, 1, 0xffffffff};
  for (int k = 0; k < 10; k++) {
    Scene *s = scene(l, "all", "red");
    s->d.primitive = k / 2, s->d.count = 6, s->d.indices = k & 1 ? (const void *)wide : indices, s->d.index_bytes = k & 1 ? 4 : 2;
    const char *why = apxg_draw(&s->d);
    check(!why && (k / 2 < 3 || filled(s) == SIDE * SIDE), "the last index in primitives of the kind %d: %s, %d", k / 2, why ? why : "", filled(s));
    scene_end(s);
  }
  // Of an attribute only the second number is used.
  Scene *s = scene(l, "half_of", "shown");
  float *in = shared(6 * sizeof *in);
  for (int k = 0; k < 6; k++) in[k] = k & 1;
  s->d.attributes[0].format = 29, s->d.layouts[0] = (GxLayout){.stride = 8, .rate = 1, .step = 1}, s->d.vertex_table.buffers[0] = (uintptr_t)in;
  const char *why = apxg_draw(&s->d);
  check(!why && s->pixels[0] == 255, "the second number of an attribute: %s, %d", why ? why : "", s->pixels[0]);
  scene_end(s);
  unshared(in);
  // Triangles that are cut by planes whose distances are beyond what floats can add.
  s = scene(l, "cut", "cuts");
  float *at = shared(36 * sizeof *at);
  s->d.vertex_table.buffers[0] = (uintptr_t)at;
  static const float some[] = {1e30f, -3e38f, 10, -1, 1, 3e38f, -1e-30f, 0, -1e30f, 0.5f, INFINITY, NAN};
  static const float known[36] = {-3, 1e30f, 2, 0, -1e-30f, -10, -1e30f, -1e30f, -1e30f, -3, -10, -0.5f, -3e38f, 3e38f, 1e30f, 10, -0.5f, -1e30f, -3e38f, -3e38f, -3e38f, -1e30f, -3e38f, -3e38f, 0, 1e30f, 10, 1e30f, 1e-30f, 0.5f, 10, 2, 1, 1e-30f, 1e-30f, 0};  // makes 26 corners of 3
  memcpy(at, known, sizeof known);
  why = apxg_draw(&s->d);
  check(!why, "cut: %s", why);
  unsigned seed = 5;
  for (int round = 0; round < 3000; round++) {
    for (int k = 0; k < 36; k++) at[k] = some[(unsigned)rand_r(&seed) % (round % 4 ? 10 : 12)];
    for (int k = 0; k < 3 && round % 2; k++) at[k * 12] = k == 1 ? 3 : -1, at[k * 12 + 1] = k == 2 ? 3 : -1, at[k * 12 + 2] = 0, at[k * 12 + 3] = 1;
    why = apxg_draw(&s->d);
    if (why) { check(false, "cut: %s", why); break; }
  }
  check(true, "cut");
  scene_end(s);
  unshared(at);
  s = scene(l, "all", "ends");
  double from = now();
  why = apxg_draw(&s->d);
  check(why && now() - from < 12, "a fragment stage without an end: %s after %.0f s", why ? why : "nothing", now() - from);
  scene_end(s);
  apxm_release(l);
}

void safe(const char *folder) {
  static const struct { const char *name; void (*run)(void); } parts[] = {{"ranges", ranges}, {"programs", programs}, {"modules", modules}, {"texts", texts}, {"large_texts", large_texts}, {"loops", loops}, {"own_columns", own_columns}, {"machines", machines}, {"drawing", drawing}};
  const char *only = getenv("PART");
  for (size_t k = 0; k < sizeof parts / sizeof *parts; k++) if (!only || !strcmp(only, parts[k].name)) parts[k].run();
  if (folder && (!only || !strcmp(only, "functions"))) wrong_functions(folder);
}
