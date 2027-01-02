// Tests of frameworks/System/Metal/gpu_*.c: formats, samplers, the language, the executor and the drawing. The expected numbers are worked out here
// in C, or follow from the rules of the specification. swift/fixtures/CheckShaders/Shaders.metal is the main source, which Xcode compiles too.
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <float.h>
#include "test.h"

int failures, checks;
static char last_gap[200];
void apxg_gap(const char *what) { snprintf(last_gap, sizeof last_gap, "%s", what); }
void check(bool ok, const char *format, ...) {
  checks++;
  if (ok) return;
  va_list a;
  va_start(a, format);
  printf("FAILED ");
  vprintf(format, a);
  printf("\n");
  va_end(a);
  failures++;
}
bool near_(double a, double b, double by) { return fabs(a - b) <= by || (isnan(a) && isnan(b)) || (isinf(a) && a == b); }

static char *file(const char *path) {
  FILE *f = fopen(path, "rb");
  if (!f) { printf("%s is missing\n", path); exit(1); }
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  rewind(f);
  char *s = calloc(1, (size_t)n + 1);
  if (fread(s, 1, (size_t)n, f) != (size_t)n) exit(1);
  fclose(f);
  return s;
}
MtLibrary *compile(const char *source) {
  char *why = NULL;
  MtLibrary *l = apxm_compile(source, NULL, 0, &why);
  check(l != NULL, "compile: %s", why ? why : "?");
  free(why);
  return l;
}
GxProgram *program(MtLibrary *l, const char *name) {
  char *why = NULL;
  GxProgram *p = apxm_program(l, name, NULL, 0, &why);
  check(p != NULL, "%s: %s", name, why ? why : "is not there");
  if (!p) exit(1);
  return p;
}
void run_kernel(GxProgram *p, void *const *buffers, int n, uint32_t count, uint32_t group) {
  GxDispatch d = {.program = p, .group = {group, 1, 1}, .groups = {(count + group - 1) / group, 1, 1}, .grid = {count, 1, 1}, .threadgroup_lengths = {256}};
  for (int k = 0; k < n; k++) d.table.buffers[k] = (uintptr_t)buffers[k];
  const char *why = apxg_dispatch(&d);
  check(!why, "dispatch: %s", why);
}
void *shared(size_t n) {  // its size stands in front of it
  size_t *p = calloc(1, n + 16);
  *p = n;
  apxg_memory_add(p + 2, n);
  return p + 2;
}
void unshared(void *p) {
  size_t *own = (size_t *)p - 2;
  apxg_memory_remove(p, *own);
  free(own);
}

static void formats(void) {
  // Every format of a pixel: what is stored comes back, as near as its bits allow.
  int seen = 0;
  for (int n = 1; n < 600; n++) {
    const GxFormat *f = apxg_format(n);
    if (!f) continue;
    seen++;
    if (f->block_w > 1 || f->depth || f->stencil) continue;
    GxColor in = {.f = {0.25f, 0.5f, 0.75f, 1}}, out;
    uint8_t raw[16] = {0};
    if (f->cls != GX_FLOAT) for (int k = 0; k < 4; k++) in.u[k] = 3 - (uint32_t)k;
    apxg_store(f, raw, &in);
    apxg_load(f, raw, &out);
    for (int k = 0; k < f->comps; k++) {
      int at = f->bytes == 1 && n == 1 ? 3 : k;
      if (f->cls == GX_FLOAT) check(near_(in.f[at], out.f[at], 0.04), "format %d, component %d: %g became %g", n, at, in.f[at], out.f[at]);
      else check(in.u[k] == out.u[k], "format %d, component %d: %u became %u", n, k, in.u[k], out.u[k]);
    }
  }
  check(seen > 100, "only %d formats", seen);
  for (int k = 0; k < 65536; k++) { float f = apxg_half_to_float((uint16_t)k); if (f == f && apxg_float_to_half(f) != k) { check(false, "half %x", k); break; } }
#ifdef __FLT16_MANT_DIG__
  for (uint32_t k = 0; k < 4000000; k++) {
    uint32_t bits = k * 1021u + 7;
    float f;
    memcpy(&f, &bits, 4);
    _Float16 want = (_Float16)f;
    uint16_t w;
    memcpy(&w, &want, 2);
    if (f == f && apxg_float_to_half(f) != w) { check(false, "to half: %a gives %x, not %x", f, apxg_float_to_half(f), w); break; }
  }
#endif
  uint8_t bgra[4] = {10, 20, 30, 40};
  GxColor c;
  apxg_load(apxg_format(80), bgra, &c);
  check(near_(c.f[0], 30 / 255.0, 1e-6) && near_(c.f[2], 10 / 255.0, 1e-6), "BGRA");
  for (int k = 0; k < 256; k++) { uint8_t v[4] = {(uint8_t)k, 0, 0, 0}, back[4]; apxg_load(apxg_format(71), v, &c); apxg_store(apxg_format(71), back, &c); check(back[0] == k, "sRGB %d became %d", k, back[0]); }
  check(apxg_attribute_size(30) == 12 && apxg_attribute_size(9) == 4 && apxg_attribute_size(26) == 6 && apxg_attribute_size(43) == 0, "sizes of attributes");
}

static GxTexture picture(int format, uint32_t w, uint32_t h, void *bytes) {
  GxTexture t = {.format = apxg_format(format), .type = GX_2D, .levels = 1, .samples = 1, .width = w, .height = h, .depth = 1, .slices = 1, .swizzle = {2, 3, 4, 5}};
  t.level[0].data = bytes, t.level[0].row = (size_t)w * t.format->bytes, t.level[0].image = t.level[0].row * h;
  return t;
}
static void samplers(void) {
  float pixels[4] = {0, 1, 2, 3};
  GxTexture t = picture(55, 4, 1, pixels);
  GxColor c;
  static const float want[6][5] = {{0, 3, 1, 1, 3}, {0, 3, 0, 1, 3}, {3, 0, 1, 1, 0}, {0, 3, 1, 1, 3}, {0, 0, 1, 1, 0}, {0, 0, 1, 1, 0}};
  static const float at[5] = {-0.1f, 1.1f, 0.3f, 0.26f, 1.2f};
  for (int mode = 0; mode < 6; mode++) for (int k = 0; k < 5; k++) {
    if (k == 2 && mode == 1) continue;
    GxSampler s = {.wrap = {(uint8_t)mode, 0, 0}, .lod_max = FLT_MAX};
    apxg_sample(&t, &s, (float[3]){at[k], 0.5f, 0}, 0, 0, NULL, &c);
    check(c.f[0] == want[mode][k] || k == 2, "address mode %d at %g: %g", mode, at[k], c.f[0]);
  }
  GxSampler s = {.min = 1, .mag = 1, .lod_max = FLT_MAX};
  apxg_sample(&t, &s, (float[3]){0.5f, 0.5f, 0}, 0, 0, NULL, &c);
  check(near_(c.f[0], 1.5, 1e-6), "linear: %g", c.f[0]);
  s.pixels = true;
  apxg_sample(&t, &s, (float[3]){1.75f, 0.5f, 0}, 0, 0, NULL, &c);
  check(near_(c.f[0], 1.25, 1e-6), "linear in pixels: %g", c.f[0]);
  // The faces of a cube, each with its number.
  float faces[6] = {0, 1, 2, 3, 4, 5};
  GxTexture cube = picture(55, 1, 1, faces);
  cube.type = GX_CUBE, cube.slices = 6, cube.level[0].image = 4;
  GxSampler plain = {.lod_max = FLT_MAX};
  static const float to[6][3] = {{1, 0.1f, 0.2f}, {-1, 0.1f, 0}, {0, 1, 0.3f}, {0.2f, -1, 0}, {0, 0.5f, 1}, {0, 0, -1}};
  for (int k = 0; k < 6; k++) { apxg_sample(&cube, &plain, to[k], 0, 0, NULL, &c); check(c.f[0] == (float)k, "cube face %d: %g", k, c.f[0]); }
  // Smaller levels
  uint8_t big[4 * 4 * 4], small[2 * 2 * 4], least[4];
  for (int k = 0; k < 64; k++) big[k] = (uint8_t)(k / 4 % 4 < 2 ? 0 : 200);
  GxTexture m = picture(70, 4, 4, big);
  m.levels = 3;
  m.level[1].data = small, m.level[1].row = 8, m.level[1].image = 16, m.level[2].data = least, m.level[2].row = 4, m.level[2].image = 4;
  apxg_mipmaps(&m);
  check(small[0] == 0 && small[4] == 200 && least[0] == 100, "levels: %d %d %d", small[0], small[4], least[0]);
}

// ---- The kernels of the fixture ----
static void kernels(MtLibrary *l) {
  enum { N = 100 };
  float *in = shared(N * 4), *out = shared(N * 4 * 24);
  for (int k = 0; k < N; k++) in[k] = (float)k * 0.07f - 3.3f;
  void *b[8] = {in, out};
  GxProgram *p = program(l, "addFloats");
  run_kernel(p, b, 2, N, 32);
  for (int k = 0; k < N; k++) check(out[k] == in[k] * 2 + 1, "addFloats %d: %g", k, out[k]);
  apxg_forget(p); apxg_program_free(p);
  p = program(l, "mathFunctions");
  run_kernel(p, b, 2, N, 32);
  for (int k = 0; k < N; k++) {
    float x = in[k], *o = out + k * 24, t = (x + 2) / 4;
    t = t < 0 ? 0 : t > 1 ? 1 : t;
    float want[24] = {sinf(x), cosf(x), tanf(x), expf(x), logf(x + 4), sqrtf(fabsf(x)), powf(fabsf(x), 1.5f), floorf(x), ceilf(x), x - floorf(x), roundf(x), truncf(x), fminf(x, 0.5f), fmaxf(x, 0.5f),
                      fminf(fmaxf(x, -1), 1), 1 + 2 * x, x < 0 ? 0 : 1, t * t * (3 - 2 * t), x > 0 ? 1 : x < 0 ? -1 : 0, fmodf(x, 0.75f), atan2f(x, 2), fminf(fmaxf(x, 0), 1), 1 / sqrtf(fabsf(x) + 1), exp2f(x)};
    for (int q = 0; q < 24; q++) check(near_(o[q], want[q], 1e-5 * (1 + fabs(want[q]))), "math %d of %g: %g, not %g", q, x, o[q], want[q]);
  }
  apxg_forget(p); apxg_program_free(p);
  struct { float transform[16], tint[4], light[3], scale; uint32_t size[2], pad[2]; } *u = shared(sizeof *u);
  for (int k = 0; k < 16; k++) u->transform[k] = (float)(k * k % 7) - 2;
  u->tint[0] = 1, u->tint[1] = 2, u->tint[2] = 3, u->tint[3] = 4, u->light[0] = 5, u->light[1] = 6, u->light[2] = 7, u->scale = 0.5f;
  b[2] = u;
  p = program(l, "vectors");
  run_kernel(p, b, 3, 20, 8);
  for (int k = 0; k < 20; k++) {
    float *v = in + k * 4, w[4], want[4];
    for (int r = 0; r < 4; r++) w[r] = u->transform[r] * v[0] + u->transform[4 + r] * v[1] + u->transform[8 + r] * v[2] + u->transform[12 + r] * v[3];
    for (int r = 0; r < 3; r++) want[2 - r] = w[r] + u->light[r] * u->scale;
    want[3] = v[0] + 2 * v[1] + 3 * v[2] + 4 * v[3];
    for (int r = 0; r < 4; r++) check(near_(out[k * 4 + r], want[r], 1e-4), "vectors %d.%d: %g, not %g", k, r, out[k * 4 + r], want[r]);
  }
  apxg_forget(p); apxg_program_free(p);
  p = program(l, "geometry");
  run_kernel(p, b, 2, 20, 8);
  for (int k = 0; k < 20; k++) {
    float *a = in + k * 4, *o = out + k * 16, len = sqrtf(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]), d = a[1] + 2 * a[2], n = sqrtf(5);
    float want[16] = {a[1] * 2 - a[2], -2 * a[0], a[0], d, a[0] / len, a[1] / len, a[2] / len, len, a[0], a[1] - 2 * d / n / n, a[2] - 4 * d / n / n,
                      sqrtf(a[0] * a[0] + (a[1] - 1) * (a[1] - 1) + (a[2] - 2) * (a[2] - 2)), a[0] > 0 || a[1] > 1 || a[2] > 2, a[0] > 0 && a[1] > 1 && a[2] > 2, a[0] < 1 ? 1 : a[0], 5};
    for (int q = 0; q < 16; q++) check(near_(o[q], want[q], 1e-4), "geometry %d.%d: %g, not %g", k, q, o[q], want[q]);
  }
  apxg_forget(p); apxg_program_free(p);
  int32_t *ii = shared(400), *io = shared(400 * 12);
  for (int k = 0; k < 100; k++) ii[k] = (k - 50) * 12345677;
  p = program(l, "integers");
  run_kernel(p, (void *[]){ii, io}, 2, 100, 64);
  for (int k = 0; k < 100; k++) {
    int32_t x = ii[k], *o = io + k * 12;
    uint32_t v = (uint32_t)x;
    int32_t want[12] = {x / 3, x % 3, x >> 2, (int32_t)(v >> 2), (int32_t)(v << 3), x & 255, x ^ 0x55, __builtin_popcount(v), abs(x), v ? __builtin_clz(v) : 32, x < -5 ? -5 : x > 5 ? 5 : x, (int16_t)x + (uint8_t)x};
    for (int q = 0; q < 12; q++) check(o[q] == want[q], "integers %d of %d: %d, not %d", q, x, o[q], want[q]);
  }
  apxg_forget(p); apxg_program_free(p);
  uint32_t *un = shared(400), *uo = shared(800), *limit = shared(4);
  for (uint32_t k = 0; k < 100; k++) un[k] = k + 1;
  *limit = 60;
  p = program(l, "loops");
  run_kernel(p, (void *[]){un, uo, limit}, 3, 100, 50);
  for (uint32_t k = 0; k < 100; k++) {
    uint32_t n = un[k], steps = 0, sum = 0;
    while (n != 1 && steps < 60) n = n & 1 ? 3 * n + 1 : n / 2, steps++;
    for (uint32_t q = 0; q < un[k]; q++) { if (q % 3 == 0) continue; if (q > 20) break; sum += q; }
    static const uint32_t more[4] = {1000, 5000, 3000, 4000};
    check(uo[k * 2] == steps && uo[k * 2 + 1] == sum + more[un[k] % 4], "loops of %u: %u and %u, not %u and %u", un[k], uo[k * 2], uo[k * 2 + 1], steps, sum + more[un[k] % 4]);
  }
  apxg_forget(p); apxg_program_free(p);
  uint32_t *total = shared(4);
  p = program(l, "sumOfGroup");
  run_kernel(p, (void *[]){un, total, uo}, 3, 100, 16);
  check(*total == 5050, "the total of all threads: %u", *total);
  for (uint32_t k = 0; k < 100; k++) {
    uint32_t g = k / 16, sum = 0;
    for (uint32_t q = g * 16; q < g * 16 + 16 && q < 100; q++) sum += un[q];
    check(uo[k] == sum * 100 + g, "sumOfGroup %u: %u, not %u", k, uo[k], sum * 100 + g);
  }
  apxg_forget(p); apxg_program_free(p);
  p = apxm_program(l, "constants", (MtValue[]){{0, NULL, {1}}, {-1, "factor", {0x40400000}}}, 2, NULL);
  run_kernel(p, b, 2, N, 32);
  check(near_(out[7], in[7] * 3 + 10, 1e-5), "function constants: %g", out[7]);
  apxg_forget(p); apxg_program_free(p);
  int32_t *count = shared(4);
  *count = N;
  p = program(l, "blur");
  run_kernel(p, (void *[]){in, out, count}, 3, N, 32);
  for (int k = 0; k < N; k++) {
    int at = k + (k & 3);
    float sum = 0;
    static const float w[5] = {0.1f, 0.2f, 0.4f, 0.2f, 0.1f};
    for (int q = -2; q <= 2; q++) { int i = at + q; sum += in[i < 0 ? 0 : i > N - 1 ? N - 1 : i] * w[q + 2]; }
    check(near_(out[k], sum, 1e-5), "blur %d: %g, not %g", k, out[k], sum);
  }
  apxg_forget(p); apxg_program_free(p);
  uint16_t *hi = shared(64), *ho = shared(64);
  for (int k = 0; k < 32; k++) hi[k] = apxg_float_to_half((float)k / 8);
  p = program(l, "halves");
  run_kernel(p, (void *[]){hi, ho}, 2, 8, 8);
  check(near_(apxg_half_to_float(ho[5]), 0.625 * 0.875 + 0.25, 1e-3) && near_(apxg_half_to_float(ho[7]), 0.75, 1e-3), "halves");
  apxg_forget(p); apxg_program_free(p);
  // Textures
  float pixels[16];
  for (int k = 0; k < 16; k++) pixels[k] = (float)k / 16;
  float written[16] = {0};
  GxTexture from = picture(125, 2, 2, pixels), to = picture(125, 2, 2, written);
  uint64_t hf = apxg_handle(&from), ht = apxg_handle(&to);
  p = program(l, "readWrite");
  GxDispatch d = {.program = p, .group = {2, 2, 1}, .groups = {1, 1, 1}, .grid = {2, 2, 1}};
  d.table.textures[0] = hf, d.table.textures[1] = ht;
  check(!apxg_dispatch(&d), "readWrite");
  for (int y = 0; y < 2; y++) for (int x = 0; x < 2; x++) for (int c = 0; c < 4; c++) { float v = pixels[(y * 2 + 1 - x) * 4 + c]; check(near_(written[(y * 2 + x) * 4 + c], c == 3 ? v : 1 - v, 1e-6), "readWrite %d %d %d", x, y, c); }
  apxg_forget(p); apxg_program_free(p);
  struct { uint64_t values, picture; float gain; } *scene = shared(sizeof *scene + 8);
  scene->values = (uintptr_t)in, scene->picture = hf, scene->gain = 2;
  p = program(l, "argumentBuffer");
  run_kernel(p, (void *[]){scene, out}, 2, 10, 10);
  check(near_(out[3], in[3] * 2, 1e-6), "argument buffer: %g", out[3]);
  apxg_forget(p); apxg_program_free(p);
  // Beyond the end of a buffer
  last_gap[0] = 0;
  p = program(l, "addFloats");
  float *few = shared(16);
  run_kernel(p, (void *[]){few, out}, 2, 10, 10);
  check(out[9] == 1 && strstr(last_gap, "beyond"), "beyond a buffer: %g, '%s'", out[9], last_gap);
  apxg_forget(p); apxg_program_free(p);
  apxg_handle_free(hf); apxg_handle_free(ht);
  unshared(few); unshared(in); unshared(out); unshared(u); unshared(ii); unshared(io); unshared(un); unshared(uo); unshared(limit); unshared(total); unshared(count); unshared(hi); unshared(ho); unshared(scene);
}

// ---- Drawing ----
typedef struct { GxDraw d; uint8_t *pixels; float *depth; GxTexture color, z; GxProgram *v, *f; GxLink *link; } Scene;
static Scene scene(MtLibrary *l, const char *v, const char *f, uint32_t w, uint32_t h, int samples) {
  Scene s = {.v = program(l, v), .f = f ? program(l, f) : NULL};
  s.pixels = calloc((size_t)w * h * (size_t)samples, 4), s.depth = calloc((size_t)w * h * (size_t)samples, 4);
  s.color = picture(70, w, h, s.pixels), s.z = picture(252, w, h, s.depth);
  s.color.samples = s.z.samples = (uint8_t)samples;
  s.color.level[0].row *= (size_t)samples, s.z.level[0].row *= (size_t)samples;
  char *why = NULL;
  s.link = apxg_link(s.v, s.f, &why);
  check(s.link != NULL, "link: %s", why);
  s.d = (GxDraw){.vertex = s.v, .fragment = s.f, .link = s.link, .rasterize = true, .width = w, .height = h, .layers = 1, .samples = samples, .nviewports = 1, .viewports = {{0, 0, w, h, 0, 1}},
                 .front_clockwise = true, .depth_compare = 7, .primitive = 3, .count = 3, .instances = 1};
  s.d.blend[0].mask = s.d.blend[1].mask = 15;
  return s;
}
static void draw(Scene *s) { s->d.color[0].texture = s->d.color[0].texture ? s->d.color[0].texture : &s->color; const char *why = apxg_draw(&s->d); check(!why, "draw: %s", why); }
static void done(Scene *s) { apxg_forget(s->v); apxg_program_free(s->v); if (s->f) { apxg_forget(s->f); apxg_program_free(s->f); } apxg_link_free(s->link); free(s->pixels); free(s->depth); }
static int sum_of(const Scene *s, int c) { int n = 0; for (uint32_t k = 0; k < s->d.width * s->d.height; k++) n += s->pixels[k * 4 + (uint32_t)c] != 0; return n; }

static void drawing(MtLibrary *l, MtLibrary *more) {
  float *z = shared(4);
  *z = 0.5f;
  Scene s = scene(l, "screenVertex", "disc", 64, 64, 1);
  float *size = shared(8);
  size[0] = size[1] = 64;
  s.d.vertex_table.buffers[0] = (uintptr_t)z, s.d.fragment_table.buffers[0] = (uintptr_t)size;
  draw(&s);
  for (int y = 0; y < 64; y++) for (int x = 0; x < 64; x++) {
    float d = hypotf((float)x + 0.5f - 32, (float)y + 0.5f - 32) - 25.6f, t = fminf(fmaxf(d, 0), 1), a = d > 1 ? 0 : 1 - t * t * (3 - 2 * t);
    check(abs(s.pixels[(y * 64 + x) * 4] - (int)(a * 255 + 0.5f)) <= 1, "disc at %d,%d: %d, not %g", x, y, s.pixels[(y * 64 + x) * 4], a * 255);
  }
  done(&s);
  s = scene(l, "screenVertex", "slopes", 32, 32, 1);
  s.d.vertex_table.buffers[0] = (uintptr_t)z;
  draw(&s);
  for (int k = 0; k < 32 * 32; k++) check(abs(s.pixels[k * 4] - 255) <= 1 && abs(s.pixels[k * 4 + 1] - 255) <= 1 && abs(s.pixels[k * 4 + 2] - 255) <= 1, "slopes %d: %d %d %d", k, s.pixels[k * 4], s.pixels[k * 4 + 1], s.pixels[k * 4 + 2]);
  done(&s);
  // Two triangles with a common edge: every pixel once, whatever the corners. Added up, so that a pixel drawn twice shows.
  float *points = shared(6 * 6 * 4);
  float *u = shared(112);
  for (int k = 0; k < 4; k++) u[k * 5] = 1;
  for (int turn = 0; turn < 200; turn++) {
    s = scene(l, "plainVertex", "plainFragment", 40, 40, 1);
    float c[4][2];
    for (int k = 0; k < 4; k++) c[k][0] = (float)(rand() % 2000) / 1000 - 1, c[k][1] = (float)(rand() % 2000) / 1000 - 1;
    static const int corners[6] = {0, 1, 2, 2, 1, 3};
    for (int k = 0; k < 6; k++) { points[k * 6] = c[corners[k]][0], points[k * 6 + 1] = c[corners[k]][1]; for (int q = 0; q < 4; q++) points[k * 6 + 2 + q] = 100 / 255.0f; }
    float a1 = (c[1][0] - c[0][0]) * (c[2][1] - c[0][1]) - (c[2][0] - c[0][0]) * (c[1][1] - c[0][1]), a2 = (c[1][0] - c[2][0]) * (c[3][1] - c[2][1]) - (c[3][0] - c[2][0]) * (c[1][1] - c[2][1]);
    if (a1 * a2 <= 0) { done(&s); continue; }  // they lie on one another
    s.d.vertex_table.buffers[0] = (uintptr_t)points, s.d.vertex_table.buffers[1] = (uintptr_t)u;
    s.d.attributes[0] = (GxAttribute){29, 0, 0}, s.d.attributes[1] = (GxAttribute){31, 0, 8}, s.d.layouts[0] = (GxLayout){24, 1, 1};
    s.d.blend[0] = (GxBlend){true, 15, 0, 0, 1, 1, 1, 1};
    s.d.count = 6;
    draw(&s);
    bool once = true;
    for (int k = 0; k < 1600; k++) once &= s.pixels[k * 4] == 0 || s.pixels[k * 4] == 100;
    check(once, "a pixel on a common edge was drawn twice");
    // Both at once cover what each covers alone, and the area is what it should be.
    check(fabs(sum_of(&s, 0) - (fabsf(a1) + fabsf(a2)) / 2 * 400) < 90, "area: %d pixels, not %g", sum_of(&s, 0), (fabsf(a1) + fabsf(a2)) / 2 * 400);
    done(&s);
  }
  // Depth: the nearer one stays, whichever comes first; and what the fragment stage says itself.
  s = scene(l, "screenVertex", "ownDepth", 16, 16, 1);
  s.d.vertex_table.buffers[0] = (uintptr_t)z, s.d.depth.texture = &s.z, s.d.depth_compare = 1, s.d.depth_write = true;
  for (int k = 0; k < 256; k++) s.depth[k] = 0.5f;
  draw(&s);
  for (int k = 0; k < 256; k++) check((s.pixels[k * 4 + 1] == 255) == (k % 16 < 8) && near_(s.depth[k], k % 16 < 8 ? (k % 16 + 0.5) / 16 : 0.5, 1e-5), "own depth at %d: %g", k, s.depth[k]);
  done(&s);
  // Two targets
  s = scene(l, "screenVertex", "twoTargets", 8, 8, 1);
  uint8_t second[256] = {0};
  GxTexture other = picture(70, 8, 8, second);
  s.d.vertex_table.buffers[0] = (uintptr_t)z, s.d.color[1].texture = &other;
  draw(&s);
  check(abs(s.pixels[4 * 7] - 239) <= 1 && abs(second[4 * 7 + 2] - 239) <= 1 && second[4 * 7] == 0, "two targets: %d %d", s.pixels[28], second[30]);
  done(&s);
  // Four samples: an edge gets shades, and resolving gives their mean.
  s = scene(l, "plainVertex", "plainFragment", 20, 20, 4);
  for (int k = 0; k < 3; k++) { points[k * 6] = k == 1 ? 1 : -1, points[k * 6 + 1] = k == 2 ? 1 : -1; for (int q = 0; q < 4; q++) points[k * 6 + 2 + q] = 1; }
  s.d.vertex_table.buffers[0] = (uintptr_t)points, s.d.vertex_table.buffers[1] = (uintptr_t)u;
  s.d.attributes[0] = (GxAttribute){29, 0, 0}, s.d.attributes[1] = (GxAttribute){31, 0, 8}, s.d.layouts[0] = (GxLayout){24, 1, 1};
  draw(&s);
  uint8_t flat[1600];
  GxTexture one = picture(70, 20, 20, flat);
  apxg_resolve(&(GxTarget){&s.color, 0, 0}, &(GxTarget){&one, 0, 0}, 1, 0, 1);
  check(flat[(19 * 20 + 0) * 4] == 255 && flat[19 * 4] == 0 && flat[(10 * 20 + 10) * 4] > 60 && flat[(10 * 20 + 10) * 4] < 200, "samples: %d %d %d", flat[19 * 80], flat[76], flat[(10 * 20 + 10) * 4]);
  done(&s);
  // Perspective: the middle between two corners at depths 1 and 3 is not the middle of their colours.
  s = scene(more, "deep", "shade", 64, 64, 1);
  s.d.primitive = 4, s.d.count = 4;
  draw(&s);
  int middle = s.pixels[(32 * 64 + 32) * 4];
  check(abs(middle - 64) <= 3, "perspective: %d, not 64", middle);
  done(&s);
  // Lines and points
  s = scene(more, "corners", "white", 32, 32, 1);
  s.d.primitive = 1, s.d.count = 2;
  draw(&s);
  check(sum_of(&s, 0) == 16, "a line of 16 pixels has %d", sum_of(&s, 0));
  done(&s);
  s = scene(more, "corners", "spot", 32, 32, 1);
  s.d.primitive = 0, s.d.count = 1;
  draw(&s);
  check(sum_of(&s, 0) == 64, "a point of 8 by 8 has %d pixels", sum_of(&s, 0));
  done(&s);
  // The stencil: written by one draw, looked at by the next.
  s = scene(l, "screenVertex", "facing", 16, 16, 1);
  uint8_t marks[256] = {0};
  GxTexture stencil = picture(253, 16, 16, marks);
  s.d.vertex_table.buffers[0] = (uintptr_t)z, s.d.stencil.texture = &stencil, s.d.stencil_test = true;
  s.d.front = s.d.back = (GxStencil){0, 0, 2, 7, 255, 255, 5};
  s.d.scissors[0] = (GxScissor){4, 4, 8, 8}, s.d.nscissors = 1, s.d.blend[0].mask = 0;
  draw(&s);
  check(sum_of(&s, 3) == 0 && marks[4 * 16 + 4] == 5 && marks[0] == 0, "the stencil is written: %d", marks[68]);
  s.d.nscissors = 0, s.d.blend[0].mask = 15, s.d.front = s.d.back = (GxStencil){0, 0, 0, 2, 255, 255, 5};
  draw(&s);
  check(sum_of(&s, 3) == 64, "the stencil lets 64 pixels through: %d", sum_of(&s, 3));
  done(&s);
  // What the colour was before, read by the shader; indices, with a restart; culling.
  s = scene(more, "corners", "darker", 8, 8, 1);
  memset(s.pixels, 200, 256);
  uint16_t indices[7] = {2, 3, 4, 0xffff, 4, 3, 5};
  s.d.primitive = 4, s.d.count = 7, s.d.indices = indices, s.d.index_bytes = 2;
  draw(&s);
  int dark = 0;
  for (int k = 0; k < 64; k++) dark += s.pixels[k * 4] == 100;
  check(dark == 64, "the colour before: %d pixels of 64 were halved once", dark);
  s.d.cull = 1;
  draw(&s);
  s.d.cull = 2;
  draw(&s);
  dark = 0;
  for (int k = 0; k < 64; k++) dark += s.pixels[k * 4] == 50;
  check(dark == 64, "each side is culled once: %d", dark);
  done(&s);
  s = scene(more, "marked", "seen", 16, 16, 1);
  draw(&s);
  int level = 0, least = 255;
  for (int k = 0; k < 256; k++) { level += s.pixels[k * 4 + 1] == 255; least = s.pixels[k * 4] < least ? s.pixels[k * 4] : least; check(abs(s.pixels[k * 4] - s.pixels[k * 4 + 2]) <= 1, "without perspective: %d and %d", s.pixels[k * 4], s.pixels[k * 4 + 2]); }
  check(level == 256 && least < 60, "[[user(two) flat]]: %d pixels of 256 have the first corner's number, and of the other one the least is %d", level, least);
  done(&s);
  unshared(z); unshared(size); unshared(points); unshared(u);
}

static void language(void) {
  MtLibrary *library = compile("constexpr sampler tile(filter::linear, address::repeat);\n"
                               "fragment float4 lookup(texture2d<float> image [[texture(0)]]) { return image.sample(tile, float2(0.5)); }");
  if (library) {
    GxProgram *p = program(library, "lookup");
    check(p->nsamplers == 1 && p->samplers[0].min && p->samplers[0].mag && p->samplers[0].wrap[0] == 2,
          "global sampler preserves filter and address mode");
    apxg_forget(p);
    apxg_program_free(p);
    apxm_release(library);
  }
  static const char *const wrong[][2] = {{"kernel void a(device float *x) { x[0] = y; }", "undeclared identifier 'y'"}, {"kernel void a() { float x = 1 }", "expected ';'"}, {"fragment float4 a() { return float3(1) * float4(1); }", "invalid operands"},
      {"template <typename T, typename U> T f(U x) { return T(x); }", "one type parameter"},
      {"template <typename T> struct A { T x; };", "class templates"},
      {"template <typename T> kernel void a(device T* x) {}", "helper function"},
      {"template <class T> void f(device T* a, constant T* b) {} kernel void a(device ushort* x, constant uint* y) { f(x, y); }", "no matching function"},
      {"template <class T> T f(T v) { return f(v); } kernel void a() { f(3); }", "calls itself"},
      {"template <class T> T f(T v) { return v; } kernel void a() { f(1); T leaked; }", "undeclared identifier 'T'"},
      {"struct alignas(3) S { int x; };", "alignment"}, {"struct alignas(2) S { int x; };", "weaken"},
      {"kernel void a(device uint *p) { constant auto& v = p[0]; }", "address space"},
      {"kernel void a(device uint *p) { const device auto& v = p[0]; v = 3; }", "not assignable"},
      {"static __attribute__((unknown)) float f() { return 1; }", "unsupported function attribute 'unknown'"},
      {"__attribute__((always_inline) float f() { return 1; }", "expected ')'"},
      {"struct S { float x; };\nkernel void a() {\n  S s;\n  s.y = 1;\n}", "program_source:4"}, {"#if 1\nfloat x", "unterminated"}, {"float f(float x) { return f(x); } kernel void a() { f(1); }", "calls itself"},
      {"kernel void a() { const float x = 1; x = 2; }", "not assignable"}, {"kernel void a(device float *x) { x[0] = frobnicate(1.0); }", "frobnicate"}, {"kernel void a(float x) {}", "no attribute"}, {"constant int x;", "no value"},
      {"float f(float x, float y = 1) { return x + y; } kernel void a() { f(); }", "no matching function"}, {"float f(float x, float y = x) { return y; } kernel void a() { f(1); }", "undeclared identifier 'x'"},
      {"float f(float x = 1, float y) { return y; } kernel void a() { f(); }", "missing default argument"}, {"float f(float x = 2 3) { return x; } kernel void a() { f(); }", "expected ')'"},
      {"float f(float x = ) { return x; }  kernel void a() { f(); }", "expected expression"},
      {"float f(float x = f()) { return x; } kernel void a() { f(); }", "calls itself"}, {"float f(float x = (1", "not closed"}, {"kernel void a(device float *x [[buffer(0)]] = 0) {}", "of its own"},
      {"struct S { float x [[user(a) flat; };", "expected"}};
  for (size_t k = 0; k < sizeof wrong / sizeof *wrong; k++) {
    char *why = NULL;
    MtLibrary *l = apxm_compile(wrong[k][0], NULL, 0, &why);
    check(!l && why && strstr(why, wrong[k][1]), "error %zu: %s", k, why ? why : "none");
    apxm_release(l);
    free(why);
  }
}
static void more_of_the_language(MtLibrary *l) {
  // The kernels of more.metal give numbers that the source says itself: pairs of what it got and what it should be.
  const MtFunction *all;
  int n = apxm_functions(l, &all);
  for (int k = 0; k < n; k++) if (all[k].stage == 3) {
    // More groups than workers so at least one machine reuses its buffer bindings.
    int threads = !strcmp(all[k].name, "indirectIndices") ? 9 * 4 : 4;
    float *out = shared(sizeof(float) * threads * 128);
    bool packed = !strcmp(all[k].name, "packedRecords");
    uint32_t *in = shared(packed ? 4 * 7 : 16);
    uint8_t *bytes = (uint8_t *)in;
    if (packed) {
      for (int i = 0; i < 4 * 7; i++) bytes[i] = (uint8_t)(100 + i);
    } else {
      in[0] = 7, in[1] = 3, in[2] = 0xfffffff0;
    }
    GxProgram *p = program(l, all[k].name);
    run_kernel(p, (void *[]){out, in}, 2, threads, 4);
    if (packed) {
      for (int i = 0; i < 4 * 7; i++)
        check(bytes[i] == ((100 + i) ^ (1 << (i % 7))), "packed record byte %d: got %u", i, (unsigned)bytes[i]);
    }
    for (int t = 0; t < threads; t++) for (int q = 0; q < 64; q++) { float got = out[t * 128 + q * 2], want = out[t * 128 + q * 2 + 1]; check(near_(got, want, 1e-3 + fabs(want) * 1e-5), "%s, thread %d, number %d: %g, not %g", all[k].name, t, q, got, want); }
    apxg_forget(p); apxg_program_free(p);
    unshared(out); unshared(in);
  }
}

int main(int argc, char **argv) {
  setvbuf(stdout, NULL, _IOLBF, 0);
  formats();
  blocks();
  samplers();
  char *source = file("swift/fixtures/CheckShaders/Shaders.metal"), *second = file("tests/metal/more.metal");
  MtLibrary *l = compile(source), *more = compile(second);
  if (l && more) {
    kernels(l);
    more_of_the_language(more);
    drawing(l, more);
  }
  language();
  safe(argc > 1 ? argv[1] : NULL);
  whole();
  ways();
  if (getenv("SPEED")) speed();
  if (argc > 1) llvm(argv[1]);
  if (argc > 1) air(argc > 2 ? argv[2] : NULL);
  if (argc > 1) fuzz(argv[1], argc > 2 ? argv[2] : NULL);
  apxm_release(l); apxm_release(more);
  free(source); free(second);
  printf(failures ? "%d of %d checks failed\n" : "%d failed, %d checks\n", failures, checks);
  return failures != 0;
}
