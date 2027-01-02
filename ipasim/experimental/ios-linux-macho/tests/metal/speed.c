// How long a full screen takes (SPEED=1 tests/metal/run.sh): one triangle over 1179 x 2556 pixels, by fragment shaders of a few kinds, on one thread and on four.
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "test.h"
enum { WIDTH = 1179, HEIGHT = 2556 };
static const char *source =
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct V { float4 position [[position]]; float2 at; };\n"
    "vertex V all(uint i [[vertex_id]]) { V v; float2 p = float2(i == 1 ? 3 : -1, i == 2 ? 3 : -1); v.position = float4(p, 0, 1); v.at = p * 0.5f + 0.5f; return v; }\n"
    "fragment float4 plain(V v [[stage_in]]) { return float4(1, 0.5f, 0.25f, 1); }\n"
    "fragment float4 gradient(V v [[stage_in]]) { return float4(mix(float3(1, 0, 0), float3(0, 0.5f, 1), v.at.y), 1); }\n"
    "fragment half4 textured(V v [[stage_in]], texture2d<half> t [[texture(0)]]) { constexpr sampler s(filter::linear, address::repeat); return t.sample(s, v.at * 4); }\n"
    "fragment float4 waves(V v [[stage_in]]) { float a = sin(v.at.x * 40) * cos(v.at.y * 30), d = length(v.at - 0.5f); return float4(a, exp(-d * 4), smoothstep(0.2f, 0.4f, d), 1); }\n"
    "fragment float4 mandelbrot(V v [[stage_in]]) { float2 c = v.at * float2(3, 2) - float2(2, 1), z = 0; int n = 0; while (n < 64 && dot(z, z) < 4) { z = float2(z.x * z.x - z.y * z.y, 2 * z.x * z.y) + c; n++; } return float4(float(n) / 64); }\n";
typedef struct { void (*work)(void *, int); void *context; int n; _Atomic int next; } Share;
static void *part(void *x) { Share *s = x; for (int k; (k = s->next++) < s->n;) s->work(s->context, k); return NULL; }
static void four(int n, void (*work)(void *, int), void *context) {
  Share s = {work, context, n, 0};
  pthread_t t[3];
  for (int k = 0; k < 3; k++) pthread_create(&t[k], NULL, part, &s);
  part(&s);
  for (int k = 0; k < 3; k++) pthread_join(t[k], NULL);
}
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec * 1e3 + (double)t.tv_nsec / 1e6; }
void speed(void) {
  MtLibrary *l = compile(source);
  if (!l) return;
  uint8_t *pixels = calloc(WIDTH * HEIGHT, 4), *image = malloc(256 * 256 * 4);
  for (int k = 0; k < 256 * 256 * 4; k++) image[k] = (uint8_t)(k * 7 >> 3);
  GxTexture color = {.format = apxg_format(80), .type = GX_2D, .levels = 1, .samples = 1, .width = WIDTH, .height = HEIGHT, .depth = 1, .slices = 1, .swizzle = {2, 3, 4, 5}}, t = color;
  color.level[0].data = pixels, color.level[0].row = WIDTH * 4, color.level[0].image = WIDTH * HEIGHT * 4;
  t.width = t.height = 256, t.level[0].data = image, t.level[0].row = 1024, t.level[0].image = 256 * 1024;
  uint64_t handle = apxg_handle(&t);
  static const char *const names[] = {"plain", "gradient", "textured", "waves", "mandelbrot"};
  void (*before)(int, void (*)(void *, int), void *) = apxg_parallel;
  for (size_t k = 0; k < sizeof names / sizeof *names; k++) {
    GxProgram *v = program(l, "all"), *f = program(l, names[k]);
    char *why = NULL;
    GxLink *link = apxg_link(v, f, &why);
    GxDraw d = {.vertex = v, .fragment = f, .link = link, .rasterize = true, .width = WIDTH, .height = HEIGHT, .layers = 1, .samples = 1, .nviewports = 1, .viewports = {{0, 0, WIDTH, HEIGHT, 0, 1}},
                .front_clockwise = true, .depth_compare = 7, .primitive = 3, .count = 3, .instances = 1};
    d.blend[0].mask = 15, d.color[0].texture = &color, d.fragment_table.textures[0] = handle;
    double best[2] = {1e9, 1e9};
    for (int way = 0; way < 2; way++) {
      apxg_parallel = way ? four : before;
      for (int round = 0; round < 5; round++) { double from = now(); why = (char *)apxg_draw(&d); check(!why, "speed: %s", why); double took = now() - from; if (took < best[way]) best[way] = took; }
    }
    printf("%-12s %7.1f ms on one thread, %6.1f ms on four\n", names[k], best[0], best[1]);
    apxg_link_free(link); apxg_forget(v); apxg_forget(f); apxg_program_free(v); apxg_program_free(f);
  }
  apxg_parallel = before;
  apxg_handle_free(handle);
  free(pixels); free(image);
  apxm_release(l);
}
