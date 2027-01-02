// LLVM's bitcode: the functions of llvm_cases.c, translated, against the same functions compiled for this machine, on many lanes at once.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu_llvm.h"
#include "test.h"
enum { LANES = 64, IN = 16, OUT = 32 };
#define CASES(X) X(arithmetic) X(integers) X(small_integers) X(long_integers) X(conversions) X(comparisons) X(maths) X(bits) X(vectors) X(vector_memory) X(matrix) X(loops) X(mandelbrot) X(rotating) \
  X(choices) X(tables) X(structs) X(arrays) X(zeroed) X(called) X(early) X(halves) X(started) X(grouped)
typedef void Case(const float *, const int32_t *, float *, int32_t *, uint32_t);
#define X(name) Case name;
CASES(X)
#undef X
static const struct { const char *name; Case *run; } cases[] = {
#define X(name) {#name, name},
    CASES(X)
#undef X
};
float outside(float x) { return x * 3 + 1; }
bool llvm_known(LlCall *c) {  // what the module only declares
  GxProgram *p = c->program;
  static const struct { const char *name; int op; } maths[] = {{"sinf", GX_SIN}, {"powf", GX_POW}, {"fmaf", GX_FMA}, {"fminf", GX_FMIN}, {"fmaxf", GX_FMAX}, {"sqrtf", GX_FSQRT}, {"fabsf", GX_FABS}, {"floorf", GX_FFLOOR}, {"ceilf", GX_FCEIL}, {"roundf", GX_FROUND}, {"truncf", GX_FTRUNC}, {"copysignf", GX_COPYSIGN}};
  if (c->nresult != 1) return false;
  c->result[0] = apxg_slots(p, 1);
  for (size_t k = 0; k < sizeof maths / sizeof *maths; k++) if (!strcmp(maths[k].name, c->name)) {
    apxg_emit(p, (GxInst){.op = (uint16_t)maths[k].op, .d = c->result[0], .a = c->args[0], .b = c->nargs > 1 ? c->args[1] : 0, .c = c->nargs > 2 ? c->args[2] : 0});
    return true;
  }
  if (strcmp(c->name, "outside")) return false;
  apxg_emit(p, (GxInst){.op = GX_FMA, .d = c->result[0], .a = c->args[0], .b = apxg_constant(p, 0x40400000), .c = apxg_constant(p, 0x3f800000)});
  return true;
}
static int find(LlModule *m, const char *name) {
  for (int k = 0; k < apxl_functions(m); k++) { bool own; if (!strcmp(apxl_function(m, k, &own), name) && own) return k; }
  return -1;
}
static GxProgram *translated(LlModule *m, int k, int args[9], char **why) {  // f, i, out, iout: two columns each; id
  GxProgram *p = apxg_program();
  for (int a = 0; a < 5; a++) args[a] = apxg_slots(p, a < 4 ? 2 : 1), apxg_bind(p, a < 4 ? GX_IN_BUFFER : GX_IN_VERTEX_ID, (uint32_t)a, 0, GX_UINT, args[a]);
  int result[1];
  if (!apxl_translate(m, k, p, args, result, llvm_known, NULL, why)) { apxg_program_free(p); return NULL; }
  apxg_finish(p);
  return p;
}
static bool same(float a, float b, float by) { return a == b || (a != a && b != b) || fabsf(a - b) <= by * (fabsf(a) + fabsf(b)) + 1e-6f || (fabsf(a) > 1e30f && fabsf(b) > 1e30f); }
static void compare(LlModule *m, const char *from) {
  float *f = shared(sizeof(float) * LANES * IN), *out = shared(sizeof(float) * LANES * OUT), *want = calloc(LANES * OUT, sizeof *want);
  int32_t *i = shared(sizeof(int32_t) * LANES * IN), *iout = shared(sizeof(int32_t) * LANES * OUT), *iwant = calloc(LANES * OUT, sizeof *iwant);
  uint32_t seed = 7;
  for (int k = 0; k < LANES * IN; k++) {
    seed = seed * 1664525 + 1013904223;
    f[k] = (float)((int32_t)seed >> 12) / 8192;
    seed = seed * 1664525 + 1013904223;
    i[k] = k % 3 ? (int32_t)seed : (int32_t)seed >> 24;
  }
  for (size_t c = 0; c < sizeof cases / sizeof *cases; c++) {
    int k = find(m, cases[c].name), args[9];
    char *why = NULL;
    GxProgram *p = k < 0 ? NULL : translated(m, k, args, &why);
    check(p != NULL, "%s %s: %s", from, cases[c].name, k < 0 ? "is not there" : why);
    free(why);
    if (!p) continue;
    memset(out, 0, sizeof(float) * LANES * OUT); memset(iout, 0, sizeof(int32_t) * LANES * OUT);
    memset(want, 0, sizeof(float) * LANES * OUT); memset(iwant, 0, sizeof(int32_t) * LANES * OUT);
    if (getenv("DUMP") && !strcmp(getenv("DUMP"), cases[c].name)) { char *d = apxg_dump(p); puts(d); free(d); }
    GxMachine *machine = apxg_machine(p, LANES);
    uint8_t *group = shared(p->threadgroup_bytes + 16);
    check((p->threadgroup_bytes != 0) == !strcmp(cases[c].name, "grouped"), "%s: %u bytes of a group", cases[c].name, p->threadgroup_bytes);
    for (int b = 0; b < p->nbindings; b++) for (int l = 0; l < LANES; l++) {
      const void *at[] = {f + l * IN, i + l * IN, out + l * OUT, iout + l * OUT};
      if (p->bindings[b].role == GX_IN_BUFFER) apxg_longs(machine, p->bindings[b].slot)[l] = (uint64_t)(uintptr_t)at[p->bindings[b].index];
      if (p->bindings[b].role == GX_IN_THREADGROUP) apxg_longs(machine, p->bindings[b].slot)[l] = (uint64_t)(uintptr_t)(group + p->bindings[b].index - 256);
      if (p->bindings[b].role == GX_IN_VERTEX_ID) apxg_column(machine, p->bindings[b].slot)[l] = (uint32_t)l;
    }
    memset(machine->live, 1, LANES);
    apxg_run(machine);
    check(!machine->failed, "%s %s: %s", from, cases[c].name, machine->failed ? machine->failed : "");
    apxg_machine_free(machine);
    unshared(group);
    float by = strcmp(cases[c].name, "halves") ? 2e-6f : 1e-3f;  // a product of halves is not rounded to one before somebody stores it
    for (int l = 0; l < LANES; l++) cases[c].run(f + l * IN, i + l * IN, want + l * OUT, iwant + l * OUT, (uint32_t)l);
    int wrong = -1;
    for (int n = 0; n < LANES * OUT && wrong < 0; n++) {
      float a, b; memcpy(&a, &out[n], 4); memcpy(&b, &want[n], 4);
      if (memcmp(&out[n], &want[n], 4) && !same(a, b, by)) wrong = n;
      else if (iout[n] != iwant[n]) wrong = n + LANES * OUT;
    }
    if (wrong < LANES * OUT) check(wrong < 0, "%s %s: lane %d, out[%d]: %g, not %g", from, cases[c].name, wrong / OUT, wrong % OUT, wrong < 0 ? 0 : out[wrong], wrong < 0 ? 0 : want[wrong]);
    else { wrong -= LANES * OUT; check(false, "%s %s: lane %d, iout[%d]: %x, not %x", from, cases[c].name, wrong / OUT, wrong % OUT, (unsigned)iout[wrong], (unsigned)iwant[wrong]); }
    apxg_program_free(p);
  }
  unshared(f); unshared(i); unshared(out); unshared(iout);
  free(want); free(iwant);
}
static uint8_t *bytes_of(const char *path, size_t *n) {
  FILE *in = fopen(path, "rb");
  if (!in) { check(false, "%s is not there", path); return NULL; }
  fseek(in, 0, SEEK_END);
  *n = (size_t)ftell(in);
  rewind(in);
  uint8_t *b = malloc(*n + 1);
  if (fread(b, 1, *n, in) != *n) check(false, "%s cannot be read", path);
  fclose(in);
  return b;
}
void llvm(const char *folder) {
  static const char *const levels[] = {"O0", "O1", "O2", "Oz"};
  char path[512], *why;
  uint8_t *kept = NULL;
  size_t length = 0;
  for (size_t k = 0; k < sizeof levels / sizeof *levels; k++) {
    snprintf(path, sizeof path, "%s/cases-%s.bc", folder, levels[k]);
    size_t n = 0;
    uint8_t *b = bytes_of(path, &n);
    if (!b) return;
    LlModule *m = apxl_open(b, n, 0, &why);
    check(m != NULL, "%s: %s", path, why ? why : "no module");
    free(why);
    if (m) {
      compare(m, levels[k]);
      const int *nodes, *parts;
      int found = apxl_named(m, "llvm.module.flags", &nodes);
      int64_t behaviour = -1, size = -1;
      check(found > 0 && apxl_node(m, nodes[0], &parts) == 3 && apxl_integer(m, parts[0], &behaviour) && behaviour == 1 && !strcmp(apxl_string(m, parts[1]), "wchar_size") &&
                apxl_integer(m, parts[2], &size) && size == 4, "%s: metadata", path);
      check(!apxl_open(b, n, 1, &why) && !why, "%s: a second module", path);
      apxl_close(m);
    }
    free(kept);
    kept = b, length = n;
  }
  // Two modules in the middle of something else, as a file with many shaders has them.
  uint8_t *two = calloc(1, length * 2 + 300);
  memcpy(two + 101, kept, length);
  memcpy(two + 200 + length, kept, length);
  for (int k = 0; k < 3; k++) {
    LlModule *m = apxl_open(two, length * 2 + 300, k, &why);
    check((m != NULL) == (k < 2) && (!m || find(m, "vectors") >= 0), "module %d of two: %s", k, why ? why : "");
    free(why);
    apxl_close(m);
  }
  free(two);
  // Damaged files end in an answer, not in a crash.
  uint32_t seed = 99;
  int opened = 0, rounds = getenv("ROUNDS") ? atoi(getenv("ROUNDS")) : 400;
  for (int round = 0; round < rounds; round++) {
    uint8_t *b = malloc(length);
    memcpy(b, kept, length);
    size_t n = length;
    for (int k = 0; k < 1 + round % 5; k++) { seed = seed * 1664525 + 1013904223; b[8 + (seed >> 4) % (length - 8)] ^= (uint8_t)(1u << (seed & 7)); }
    if (round % 7 == 0) n = 8 + (seed >> 3) % (length - 8);
    LlModule *m = apxl_open(b, n, 0, &why);
    free(why);
    for (int k = 0; m && k < apxl_functions(m); k++) {
      bool own;
      const LlScalar *types;
      apxl_function(m, k, &own);
      static const char want[] = {LL_POINTER, LL_POINTER, LL_POINTER, LL_POINTER, LL_INT};
      bool fits = own && apxl_parameters(m, k) == 5;
      for (int a = 0; fits && a < 5; a++) fits = apxl_parameter(m, k, a, &types) == 1 && types[0].kind == want[a];
      if (!fits || apxl_parameter(m, k, -1, &types) != 0) continue;
      int args[9];
      GxProgram *p = translated(m, k, args, &why);
      free(why);
      if (p) opened++;
      apxg_program_free(p);
    }
    apxl_close(m);
    free(b);
  }
  check(opened > 100, "of the damaged files %d functions were read", opened);
  free(kept);
}
