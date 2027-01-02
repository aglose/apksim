// Blocks of pixels: a few whose pixels are worked out by hand from the specification, then sums of many blocks of any bits. The sums are those of this code
// at a time when every pixel of such blocks was the same as what other decoders make of it, but for the rounding and what the specification leaves open.
#include <string.h>
#include "apx.h"
#include "test.h"

static void one(int number, const uint8_t *block, int x, int y, const float want[4], const char *what) {
  const GxFormat *f = apxg_format(number), *plain = apxg_format(apxg_block_plain(number));
  uint8_t out[16 * 8];
  GxColor c;
  if (!f || !plain) { check(false, "%s: no format %d", what, number); return; }
  apxg_unblock(f, block, 0, 4, 4, out, 4 * plain->bytes);
  apxg_load(plain, out + (size_t)(y * 4 + x) * plain->bytes, &c);
  for (int k = 0; k < 4; k++) check(near_(c.f[k], want[k], 0.0021), "%s at %d, %d: component %d is %g, not %g", what, x, y, k, c.f[k], want[k]);
}
#define ONE(number, x, y, r, g, b, a, what, ...) one(number, (const uint8_t[16]){__VA_ARGS__}, x, y, (const float[4]){r, g, b, a}, what)

static uint32_t sum_of(const uint8_t *b, size_t n, uint32_t h) { for (size_t i = 0; i < n; i++) h = (h ^ b[i]) * 16777619; return h; }
static uint8_t many[1024 * 16], pixels[128 * 128 * 144 / 16 * 8];
static void any_bits(void) {
  uint32_t seed = 1;
  for (size_t i = 0; i < sizeof many; i++) seed = seed * 1103515245 + 12345, many[i] = (uint8_t)(seed >> 16);
}

void blocks(void) {
  // Red to blue, and the pixels of the first row: the ends and what lies between them
  ONE(130, 0, 0, 1, 0, 0, 1, "BC1", 0x00, 0xF8, 0x1F, 0x00, 0xE4);
  ONE(130, 1, 0, 0, 0, 1, 1, "BC1", 0x00, 0xF8, 0x1F, 0x00, 0xE4);
  ONE(130, 2, 0, 2 / 3.f, 0, 1 / 3.f, 1, "BC1", 0x00, 0xF8, 0x1F, 0x00, 0xE4);
  ONE(130, 2, 0, .5f, 0, .5f, 1, "BC1 of three colours", 0x1F, 0x00, 0x00, 0xF8, 0xE4);
  ONE(130, 3, 0, 0, 0, 0, 0, "BC1, clear", 0x1F, 0x00, 0x00, 0xF8, 0xE4);
  ONE(132, 3, 0, 2 / 3.f, 0, 1 / 3.f, 4 / 15.f, "BC2", 0x21, 0x43, 0, 0, 0, 0, 0, 0, 0x1F, 0x00, 0x00, 0xF8, 0xE4);
  ONE(134, 1, 0, 0, 0, 1, 1 / 7.f * 6, "BC3", 255, 0, 0x10, 0, 0, 0, 0, 0, 0x00, 0xF8, 0x1F, 0x00, 0xE4);
  ONE(140, 0, 0, 3 / 5.f * 100 / 255 + 2 / 5.f * 200 / 255, 0, 0, 1, "BC4", 100, 200, 0x3B);
  ONE(140, 1, 0, 1, 0, 0, 1, "BC4, 1", 100, 200, 0x3B);
  ONE(141, 0, 0, -1, 0, 0, 1, "BC4 with a sign", 0x80, 0x7F, 0x30);
  ONE(141, 1, 0, -1, 0, 0, 1, "BC4 with a sign, -1", 0x80, 0x7F, 0x30);
  ONE(142, 0, 0, 1, 20 / 255.f, 0, 1, "BC5", 255, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0);
  // BC7's mode 6: 7 bits and one more for each component, first those of red
  ONE(152, 0, 0, 1, 1 / 255.f, 1, 1, "BC7", 0xC0, 0x3F, 0x00, 0x00, 0xFE, 0xFF, 0xFF, 0x80, 0);
  ONE(152, 0, 0, 0, 0, 0, 0, "BC7 of no mode", 0x00, 0xFF, 0xFF);
  // BC6H's mode 3: ten bits for each component, 0x3FF is the greatest number there is
  ONE(151, 0, 0, 65504, 0, 0, 1, "BC6H", 0xE3, 0x7F);
  ONE(151, 0, 0, 0, 0, 0, 1, "BC6H of no mode", 0xFF, 0xFF, 0xFF);
  // ETC2 with a colour for each half, 0x88 and 0x44, and 2 or 8 more or less
  ONE(180, 0, 0, 0x8A / 255.f, 0x8A / 255.f, 0x8A / 255.f, 1, "ETC2", 0x84, 0x84, 0x84, 0x00);
  ONE(180, 3, 3, 0x46 / 255.f, 0x46 / 255.f, 0x46 / 255.f, 1, "ETC2, the other half", 0x84, 0x84, 0x84, 0x00);
  ONE(180, 0, 0, 0x80 / 255.f, 0x80 / 255.f, 0x80 / 255.f, 1, "ETC2, darker", 0x84, 0x84, 0x84, 0x00, 0x00, 0x01, 0x00, 0x01);
  ONE(182, 0, 0, 0, 0, 0, 0, "ETC2, clear", 0x80, 0x80, 0x80, 0x00, 0x00, 0x01, 0x00, 0x00);
  ONE(170, 0, 0, (100 * 8 + 4 - 3 * 8) / 2047.f, 0, 0, 1, "EAC", 100, 0x10, 0);
  ONE(172, 0, 0, (-100 * 8 - 3 * 8) / 1023.f, 0, 0, 1, "EAC with a sign", 0x9C, 0x10, 0);
  ONE(178, 0, 0, 0x8A / 255.f, 0x8A / 255.f, 0x8A / 255.f, 97 / 255.f, "ETC2 with EAC", 100, 0x10, 0, 0, 0, 0, 0, 0, 0x84, 0x84, 0x84, 0x00);

  static const struct { int number; uint32_t sum; } SUMS[] = {{130, 0xb870b128}, {132, 0xea986dc9}, {134, 0xc107980c}, {140, 0x8056a380}, {141, 0x7c84cb15}, {142, 0x8ce2c6ba}, {150, 0x38fb7c9a}, {151, 0x12baae99},
    {152, 0x932824eb}, {170, 0x0e67b415}, {172, 0x7f3fd995}, {174, 0xc09a2164}, {178, 0x2ac0b502}, {180, 0x968b983f}, {182, 0xb128331d}};
  any_bits();
  for (size_t i = 0; i < sizeof SUMS / sizeof *SUMS; i++) {
    const GxFormat *f = apxg_format(SUMS[i].number), *plain = apxg_format(apxg_block_plain(f->number));
    memset(pixels, 0, sizeof pixels);
    apxg_unblock(f, many, 32 * f->bytes, 127, 125, pixels, 128 * plain->bytes);  // the last blocks stand out of the picture
    uint32_t sum = sum_of(pixels, 128 * 128 * plain->bytes, 2166136261);
    check(sum == SUMS[i].sum, "blocks of format %d have the sum 0x%08x", SUMS[i].number, sum);
  }
  static const struct { int w, h; uint32_t half, bytes; } ASTC[] = {{4, 4, 0x336a152f, 0x5f8c2262}, {6, 5, 0x7c260854, 0x67d1b51f}, {8, 8, 0xb611fb8f, 0xa3351fb0}, {12, 12, 0xc79a2b0d, 0xcabd80fb}};
  for (size_t i = 0; i < 1024; i++) if (i & 3) many[i * 16] |= 1, many[i * 16 + 1] &= 0xF9;  // more of them have a grid that fits
  for (size_t i = 0; i < 4; i++) {
    int w = ASTC[i].w, h = ASTC[i].h;
    memset(pixels, 0, sizeof pixels);
    apx_astc_decode_half(many, 512, w, h, w * 32, h * 32, pixels, (size_t)w * 256);
    uint32_t half = sum_of(pixels, (size_t)(w * h) * 1024 * 8, 2166136261);
    apx_astc_decode(many, 512, w, h, w * 32, h * 32, 0, pixels, (size_t)w * 128);
    uint32_t bytes = sum_of(pixels, (size_t)(w * h) * 1024 * 4, 2166136261);
    check(half == ASTC[i].half && bytes == ASTC[i].bytes, "ASTC of %d x %d has the sums 0x%08x and 0x%08x", w, h, half, bytes);
  }
}
