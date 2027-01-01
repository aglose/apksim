// The shortcuts of gpu_draw.c and gpu_sample.c against ways that cannot take them, on random triangles, blends, samples, depths and stencils: the
// bytes have to be the same.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "test.h"
enum { W = 61, H = 47, SCENES = 2400 };
enum { ONCE, AT_ONCE, PICTURE, DEPTH, QUADS, STENCIL, WAYS };
static const char *const says[WAYS] = {"a function that runs once, and for every pixel", "colour and alpha at once, and one after the other", "a picture of bytes, and the same of floats",
                                       "depth alone, and with a stencil that lets everything through", "whole squares of pixels, and column by column",
                                       "a stencil's own reference, and the same given by the function"};
static const char *source =
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct V { float4 position [[position]]; float2 at; };\n"
    "vertex V all(uint i [[vertex_id]], constant float4 *p [[buffer(0)]]) { V v; v.position = p[i]; v.at = p[i].yx * 0.7f + 0.4f; return v; }\n"
    "fragment float4 plain(constant float4 &c [[buffer(0)]]) { return c; }\n"
    "fragment float4 each(V v [[stage_in]], constant float4 &c [[buffer(0)]]) { return v.position.x < -1 ? float4(0) : c; }\n"
    "fragment float4 picture(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.at); }\n"
    "struct F { float4 c [[color(0)]]; uint s [[stencil]]; };\n"
    "fragment F stencils(V v [[stage_in]], constant float4 &c [[buffer(0)]], constant uint &s [[buffer(1)]]) { F f; f.c = c; f.s = s; return f; }\n";
static unsigned seed;
static int below(int n) { return (int)(rand_r(&seed) % (unsigned)n); }
static uint8_t some(int n) { return (uint8_t)below(n); }
static float number(void) { return below(5) ? (float)(below(2001) - 500) / 1000 : (float)below(2); }
static GxTexture texture(int format, int samples, const GxTexture *like) {
  const GxFormat *f = apxg_format(format);
  GxTexture t = {.format = f, .type = samples > 1 ? GX_2D_MS : GX_2D, .levels = 1, .samples = (uint8_t)samples, .width = W, .height = H, .depth = 1, .slices = 1, .swizzle = {2, 3, 4, 5}};
  t.level[0].row = (size_t)W * (size_t)samples * f->bytes, t.level[0].image = t.level[0].row * H;
  t.level[0].data = calloc(1, t.level[0].image);
  if (like) memcpy(t.level[0].data, like->level[0].data, t.level[0].image);
  if (like) return t;
  if (f->depth) for (size_t k = 0; k < t.level[0].image; k += f->bytes) apxg_store_depth(f, t.level[0].data + k, (float)below(3) / 2);
  else if (f->bytes == 4) for (size_t k = 0; k < t.level[0].image; k++) t.level[0].data[k] = some(256);
  return t;
}
static bool same(const GxTexture *a, const GxTexture *b) { return !memcmp(a->level[0].data, b->level[0].data, a->level[0].image); }
void ways(void) {
  MtLibrary *l = compile(source);
  if (!l) return;
  GxProgram *v = program(l, "all"), *p[4] = {program(l, "plain"), program(l, "each"), program(l, "picture"), program(l, "stencils")};
  GxLink *link[4];
  for (int k = 0; k < 4; k++) {
    char *why = NULL;
    link[k] = apxg_link(v, p[k], &why);
    check(link[k] != NULL, "ways: %s", why ? why : "");
    free(why);
    if (!link[k]) return;
  }
  float (*corners)[4] = shared(12 * 16), *color = shared(16);
  uint32_t *reference = shared(16);
  static const int formats[] = {80, 70, 81, 71, 115, 10, 90}, depths[] = {252, 260, 250}, stencils[] = {260, 260, 253}, counts[] = {1, 2, 4, 8};
  int bad[WAYS] = {0}, failed = 0;
  uint64_t drawn[WAYS] = {0};
  for (int n = 0; n < SCENES; n++) {
    seed = (unsigned)n + 1;
    const int way = n % WAYS, samples = counts[below(4)];
    GxTexture a = texture(formats[below(way == AT_ONCE ? 2 : 7)], samples, NULL), b = texture(a.format->number, samples, &a);
    GxTexture z = texture(way == DEPTH ? 260 : way == STENCIL ? stencils[below(3)] : depths[below(3)], samples, NULL), y = texture(z.format->number, samples, &z);
    if (way == STENCIL) for (size_t k = 0; k < z.level[0].image; k += z.format->bytes) *apxg_stencil_at(z.format, z.level[0].data + k) = *apxg_stencil_at(y.format, y.level[0].data + k) = some(4);
    GxTexture bytes = texture(formats[below(2)], 1, NULL), floats = texture(125, 1, NULL);
    for (size_t k = 0; k < W * H; k++) {
      GxColor c;
      apxg_load(bytes.format, bytes.level[0].data + 4 * k, &c);
      memcpy(floats.level[0].data + 16 * k, &c, 16);
    }
    GxSampler how = {.min = 1, .mag = 1, .wrap = {some(4), some(4), 0}, .lod_max = 10};
    const uint64_t sampler = apxg_handle(&how), pictures[2] = {apxg_handle(&bytes), apxg_handle(&floats)};
    uint64_t passed[2] = {0, 0};
    for (int draw = 0; draw < 3; draw++) {
      const bool level = below(2);
      for (int k = 0; k < 12; k++) {
        corners[k][0] = (float)(below(3001) - 1500) / 1000, corners[k][1] = (float)(below(3001) - 1500) / 1000;
        corners[k][2] = level ? 0.5f : (float)below(1001) / 1000, corners[k][3] = below(3) ? 1 : 0.6f + (float)below(1000) / 1000;
      }
      for (int k = 0; k < 4; k++) color[k] = number();
      GxDraw d = {.vertex = v, .rasterize = true, .width = W, .height = H, .layers = 1, .samples = samples, .nviewports = 1, .viewports = {{0, 0, W, H, 0, 1}},
                  .front_clockwise = below(2), .depth_compare = 7, .primitive = below(6) ? 3 : some(5), .count = 3 * (1 + (uint32_t)below(4)), .instances = 1, .alpha_to_one = !below(8)};
      if (way == DEPTH || below(4)) {
        d.depth = (GxTarget){.texture = &z}, d.depth_compare = some(8), d.depth_write = below(2) && way != AT_ONCE;  // the second time nothing would come through
        if (z.format->stencil && way != DEPTH && way != AT_ONCE) {
          d.stencil = d.depth, d.stencil_test = true;
          d.front = d.back = (GxStencil){some(8), some(8), some(8), some(8), 255, (uint32_t)below(256), (uint32_t)below(256)};
        }
      }
      if (way == STENCIL) {
        d.stencil = (GxTarget){.texture = &z}, d.stencil_test = true;
        if (!z.format->depth) d.depth = (GxTarget){0};
        *reference = (uint32_t)below(4);  // the picture has few values, so that they meet
        for (int k = 0; k < 2; k++) *(k ? &d.front : &d.back) = (GxStencil){some(8), some(8), some(8), below(3) ? some(8) : 7, below(2) ? 255 : (uint32_t)below(256), below(2) ? 255 : (uint32_t)below(256), *reference};
        d.fragment_table.buffers[1] = (uintptr_t)reference;
      }
      if (way == AT_ONCE) d.blend[0] = (GxBlend){.mask = 15, .blend = below(4), .src_rgb = 1, .src_alpha = 1, .dst_rgb = 5, .dst_alpha = 5};
      else d.blend[0] = (GxBlend){.mask = below(3) ? 15 : some(16), .blend = below(3), .rgb_op = some(5), .alpha_op = some(5), .src_rgb = some(15), .dst_rgb = some(15), .src_alpha = some(15), .dst_alpha = some(15)};
      for (int k = 0; k < 4; k++) d.blend_color[k] = number();
      d.vertex_table.buffers[0] = (uintptr_t)corners, d.fragment_table.buffers[0] = (uintptr_t)color, d.fragment_table.samplers[0] = sampler;
      const int any = below(3);
      for (int side = 0; side < 2; side++) {
        const int which = way == ONCE ? side : way == AT_ONCE ? 1 : way == PICTURE ? 2 : way == STENCIL ? (side ? 3 : any % 2) : any;
        uint64_t seen = 0;
        d.fragment = p[which], d.link = link[which], d.fragment_table.textures[0] = pictures[way == PICTURE && side], d.visible = &seen;
        d.color[0] = (GxTarget){.texture = side ? &b : &a};
        if (d.depth.texture) d.depth.texture = side ? &y : &z;
        if (d.stencil.texture) d.stencil.texture = side ? &y : &z;
        if (way == AT_ONCE && side) {
          d.blend[0].mask = 14;
          failed += apxg_draw(&d) != NULL;
          d.blend[0].mask = 1, seen = 0;
        }
        if (way == DEPTH && side) d.stencil = d.depth, d.stencil_test = true, d.front = d.back = (GxStencil){.compare = 7, .fail = 2, .depth_fail = 2, .pass = 2, .read = 255, .write = 255};  // puts the 0 that is there
        if (way == QUADS && side) {
          uint64_t sum = 0;
          for (uint32_t x = 0; x < W; x++) {
            d.nscissors = 1, d.scissors[0] = (GxScissor){x, 0, 1, H}, seen = 0;
            failed += apxg_draw(&d) != NULL;
            sum += seen;
          }
          seen = sum;
        } else {
          failed += apxg_draw(&d) != NULL;
        }
        passed[side] += seen;
      }
    }
    drawn[way] += passed[0];
    if ((!same(&a, &b) || !same(&z, &y) || passed[0] != passed[1]) && !bad[way]++)
      printf("ways: scene %d, format %d, %d samples: colours %d, depth %d, %llu and %llu passed\n", n, a.format->number, samples, same(&a, &b), same(&z, &y), (unsigned long long)passed[0], (unsigned long long)passed[1]);
    GxTexture *all[] = {&a, &b, &z, &y, &bytes, &floats};
    for (int k = 0; k < 6; k++) free(all[k]->level[0].data);
    apxg_handle_free(sampler), apxg_handle_free(pictures[0]), apxg_handle_free(pictures[1]);
  }
  for (int k = 0; k < WAYS; k++) check(!bad[k] && drawn[k] > 100000, "%s: %d scenes differ, %llu samples drawn", says[k], bad[k], (unsigned long long)drawn[k]);
  check(!failed, "ways: %d draws failed", failed);
  unshared(corners), unshared(color), unshared(reference);
  for (int k = 0; k < 4; k++) apxg_link_free(link[k]), apxg_forget(p[k]), apxg_program_free(p[k]);
  apxg_forget(v), apxg_program_free(v);
  apxm_release(l);
}
