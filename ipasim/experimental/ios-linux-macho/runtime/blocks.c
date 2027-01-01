// Textures in ASTC (2D blocks) and PVRTC (the first version) as RGBA8, for OpenGL ES (gles.c) and Metal (frameworks/System/Metal/MTLDevice.m):
// chapters 23 and 24 of the Khronos Data Format Specification 1.3, whose names these are.
#include "apx.h"

#include <stdbool.h>
#include <string.h>

// ---- ASTC ----
typedef struct { const uint8_t *b; int at, end; } Bits;  // from the lowest bit up; what lies behind the end is 0
static uint32_t take(Bits *s, int n) {
  uint32_t v = 0;
  for (int i = 0; i < n; i++, s->at++) if (s->at < s->end) v |= (uint32_t)(s->b[s->at >> 3] >> (s->at & 7) & 1) << i;
  return v;
}
static uint32_t bits(const uint8_t *b, int at, int n) { return take(&(Bits){b, at, 128}, n); }

typedef struct { uint8_t trits, quints, bits; } Range;  // 23.12: a trit or a quint or neither, and bits
static int length_of(Range r, int n) { return (n * 8 * r.trits + 4) / 5 + (n * 7 * r.quints + 2) / 3 + n * r.bits; }
// n values: `high` their trits or quints, `low` their bits.
static void sequence(const uint8_t *b, int at, Range r, int n, uint8_t *high, uint8_t *low) {
  Bits s = {b, at, at + length_of(r, n)};
  for (int i = 0; i < n;) {
    uint32_t m[5] = {0}, d[5] = {0};
    int group = r.trits ? 5 : r.quints ? 3 : 1;
    if (r.trits) {
      static const uint8_t PART[5] = {2, 2, 1, 2, 1};
      uint32_t t = 0;
      for (int k = 0, shift = 0; k < 5; shift += PART[k++]) m[k] = take(&s, r.bits), t |= take(&s, PART[k]) << shift;
      uint32_t c = t & 31;
      if ((t >> 2 & 7) == 7) c = (t >> 5 & 7) << 2 | (t & 3), d[4] = d[3] = 2;
      else if ((t >> 5 & 3) == 3) d[4] = 2, d[3] = t >> 7;
      else d[4] = t >> 7, d[3] = t >> 5 & 3;
      if ((c & 3) == 3) d[2] = 2, d[1] = c >> 4, d[0] = (c >> 3 & 1) << 1 | (c >> 2 & 1 & ~(c >> 3));
      else if ((c >> 2 & 3) == 3) d[2] = 2, d[1] = 2, d[0] = c & 3;
      else d[2] = c >> 4, d[1] = c >> 2 & 3, d[0] = (c >> 1 & 1) << 1 | (c & 1 & ~(c >> 1));
    } else if (r.quints) {
      static const uint8_t PART[3] = {3, 2, 2};
      uint32_t q = 0;
      for (int k = 0, shift = 0; k < 3; shift += PART[k++]) m[k] = take(&s, r.bits), q |= take(&s, PART[k]) << shift;
      if ((q >> 1 & 3) == 3 && !(q >> 5)) {
        uint32_t none = ~q & 1;
        d[2] = (q & 1) << 2 | (q >> 4 & none) << 1 | (q >> 3 & none), d[1] = d[0] = 4;
      } else {
        uint32_t c = q & 31;
        if ((q >> 1 & 3) == 3) d[2] = 4, c = (q >> 3 & 3) << 3 | (~q >> 5 & 3) << 1 | (q & 1);
        else d[2] = q >> 5;
        if ((c & 7) == 5) d[1] = 4, d[0] = c >> 3;
        else d[1] = c >> 3, d[0] = c & 7;
      }
    } else {
      m[0] = take(&s, r.bits);
    }
    for (int k = 0; k < group && i < n; k++, i++) high[i] = (uint8_t)d[k], low[i] = (uint8_t)m[k];
  }
}
static uint32_t replicated(uint32_t v, int from, int to) {
  uint32_t out = 0;
  for (int at = to - from; ; at -= from) { out |= at >= 0 ? v << at : v >> -at; if (at <= 0) return out; }
}
static uint32_t spread(const char *pattern, uint32_t m) {  // a pattern of the tables 158 and 168: `a` is the lowest bit
  uint32_t v = 0;
  for (; *pattern; pattern++) v = v << 1 | (*pattern == '0' ? 0 : m >> (*pattern - 'a') & 1);
  return v;
}
static uint8_t color_value(Range r, uint32_t high, uint32_t m) {  // 0...255
  static const struct { const char *b; uint16_t c; } T[] = {{"000000000", 204}, {"b000b0bb0", 93}, {"cb000cbcb", 44}, {"dcb000dcb", 22}, {"edcb000ed", 11}, {"fedcb000f", 5}},
    Q[] = {{"000000000", 113}, {"b0000bb00", 54}, {"cb0000cbc", 26}, {"dcb0000dc", 13}, {"edcb0000e", 6}};
  if (!r.trits && !r.quints) return (uint8_t)replicated(m, r.bits, 8);
  uint32_t a = m & 1 ? 0x1FF : 0, i = r.bits - 1u, v = high * (r.trits ? T[i].c : Q[i].c) + spread(r.trits ? T[i].b : Q[i].b, m);
  v ^= a;
  return (uint8_t)((a & 0x80) | v >> 2);
}
static uint8_t weight_value(Range r, uint32_t high, uint32_t m) {  // 0...64
  static const struct { const char *b; uint8_t c; } T[] = {{"0000000", 50}, {"b000b0b", 23}, {"cb000cb", 11}}, Q[] = {{"0000000", 28}, {"b0000b0", 13}};
  uint32_t v;
  if (!r.trits && !r.quints) v = replicated(m, r.bits, 6);
  else if (!r.bits) v = r.trits ? (const uint8_t[]){0, 32, 63}[high] : (const uint8_t[]){0, 16, 32, 47, 63}[high];
  else {
    uint32_t a = m & 1 ? 0x7F : 0, i = r.bits - 1u;
    v = high * (r.trits ? T[i].c : Q[i].c) + spread(r.trits ? T[i].b : Q[i].b, m);
    v ^= a;
    v = (a & 0x20) | v >> 2;
  }
  return (uint8_t)(v > 32 ? v + 1 : v);
}

typedef struct { int width, height; bool dual; Range range; } Grid;
static bool grid_of(uint32_t mode, Grid *g) {  // 23.10
  uint32_t a = mode >> 5 & 3, b = mode >> 7 & 3, rho = mode >> 4 & 1, precise = mode >> 9 & 1;
  g->dual = mode >> 10 & 1;
  if (mode & 3) {
    rho |= (mode & 3) << 1;
    switch (mode >> 2 & 3) {
      case 0: g->width = (int)b + 4, g->height = (int)a + 2; break;
      case 1: g->width = (int)b + 8, g->height = (int)a + 2; break;
      case 2: g->width = (int)a + 2, g->height = (int)b + 8; break;
      default:
        if (b & 2) g->width = (int)(b & 1) + 2, g->height = (int)a + 2;
        else g->width = (int)a + 2, g->height = (int)(b & 1) + 6;
    }
  } else {
    if (!(mode & 15)) return false;
    rho |= (mode >> 2 & 3) << 1;
    if (b == 0) g->width = 12, g->height = (int)a + 2;
    else if (b == 1) g->width = (int)a + 2, g->height = 12;
    else if (b == 2) g->width = (int)a + 6, g->height = (int)(mode >> 9 & 3) + 6, g->dual = false, precise = 0;
    else if (a == 0) g->width = 6, g->height = 10;
    else if (a == 1) g->width = 10, g->height = 6;
    else return false;
  }
  static const Range R[2][6] = {{{0, 0, 1}, {1, 0, 0}, {0, 0, 2}, {0, 1, 0}, {1, 0, 1}, {0, 0, 3}}, {{0, 1, 1}, {1, 0, 2}, {0, 0, 4}, {0, 1, 2}, {1, 0, 3}, {0, 0, 5}}};
  if (rho < 2) return false;
  g->range = R[precise][rho - 2];
  return true;
}

typedef struct { int v[4]; } Color;
static void transfer(int *a, int *b) {  // bit_transfer_signed
  *b = *b >> 1 | (*a & 0x80);
  *a = *a >> 1 & 0x3F;
  if (*a & 0x20) *a -= 0x40;
}
static Color contracted(int r, int g, int b, int a) { return (Color){{(r + b) >> 1, (g + b) >> 1, b, a}}; }
static int kept(int v) { return v < 0 ? 0 : v > 0xFFF ? 0xFFF : v; }
static void swapped(Color e[2], int with) {
  for (int i = 0; with && i < 2; i++) { int v = e[i].v[0]; e[i].v[0] = e[i].v[with], e[i].v[with] = v; }
}
static void hdr_scaled(const int *v, Color e[2]) {  // mode 7: a colour, and what the other is darker by
  static const uint8_t SHIFTS[6] = {1, 1, 2, 3, 4, 5};
  int value = (v[0] & 0xC0) >> 6 | (v[1] & 0x80) >> 5 | (v[2] & 0x80) >> 4, major = 0, mode = 5;
  if ((value & 0xC) != 0xC) major = value >> 2, mode = value & 3;
  else if (value != 0xF) major = value & 3, mode = 4;
  int c[3] = {v[0] & 0x3F, v[1] & 0x1F, v[2] & 0x1F}, scale = v[3] & 0x1F, ohm = 1 << mode;
  const int x[7] = {v[1] >> 6 & 1, v[1] >> 5 & 1, v[2] >> 6 & 1, v[2] >> 5 & 1, v[3] >> 7 & 1, v[3] >> 6 & 1, v[3] >> 5 & 1};
  if (ohm & 0x30) c[1] |= x[0] << 6, c[2] |= x[2] << 6;
  if (ohm & 0x3A) c[1] |= x[1] << 5, c[2] |= x[3] << 5;
  if (ohm & 0x3D) scale |= x[6] << 5;
  if (ohm & 0x2D) scale |= x[5] << 6;
  if (ohm & 0x04) scale |= x[4] << 7, c[0] |= x[3] << 6;
  if (ohm & 0x3B) c[0] |= x[4] << 6;
  if (ohm & 0x10) c[0] |= x[5] << 7;
  if (ohm & 0x0F) c[0] |= x[2] << 7;
  if (ohm & 0x05) c[0] |= x[1] << 8 | x[0] << 9;
  if (ohm & 0x0A) c[0] |= x[0] << 8;
  if (ohm & 0x02) c[0] |= x[6] << 9 | x[5] << 10;
  if (ohm & 0x01) c[0] |= x[3] << 10;
  for (int k = 0; k < 3; k++) c[k] <<= SHIFTS[mode];
  scale <<= SHIFTS[mode];
  if (mode != 5) c[1] = c[0] - c[1], c[2] = c[0] - c[2];
  for (int k = 0; k < 3; k++) e[1].v[k] = c[k];
  swapped(e, major);
  for (int k = 0; k < 3; k++) e[0].v[k] = kept(e[1].v[k] - scale), e[1].v[k] = kept(e[1].v[k]);
}
static int signed_of(int v, int bits) { return (int)((uint32_t)v << (32 - bits)) >> (32 - bits); }
static void hdr_colors(const int *v, Color e[2]) {  // mode 11, and what 14 and 15 begin with
  int major = v[4] >> 7 | (v[5] & 0x80) >> 6;
  if (major == 3) {
    e[0] = (Color){{v[0] << 4, v[2] << 4, (v[4] & 0x7F) << 5, 0}}, e[1] = (Color){{v[1] << 4, v[3] << 4, (v[5] & 0x7F) << 5, 0}};
    return;
  }
  static const uint8_t SIZES[8] = {7, 6, 7, 6, 5, 6, 5, 6};
  int mode = v[1] >> 7 | (v[2] & 0x80) >> 6 | (v[3] & 0x80) >> 5, ohm = 1 << mode, shift = (mode >> 1) ^ 3;
  int a = v[0] | (v[1] & 0x40) << 2, b0 = v[2] & 0x3F, b1 = v[3] & 0x3F, c = v[1] & 0x3F, d0 = signed_of(v[4], SIZES[mode]), d1 = signed_of(v[5], SIZES[mode]);
  const int x[6] = {v[2] >> 6 & 1, v[3] >> 6 & 1, v[4] >> 6 & 1, v[5] >> 6 & 1, v[4] >> 5 & 1, v[5] >> 5 & 1};
  if (ohm & 0xA4) a |= x[0] << 9;
  if (ohm & 0x08) a |= x[2] << 9;
  if (ohm & 0x50) a |= x[4] << 9 | x[5] << 10;
  if (ohm & 0xA0) a |= x[1] << 10;
  if (ohm & 0xC0) a |= x[2] << 11;
  if (ohm & 0x04) c |= x[1] << 6;
  if (ohm & 0xE8) c |= x[3] << 6;
  if (ohm & 0x20) c |= x[2] << 7;
  if (ohm & 0x5B) b0 |= x[0] << 6, b1 |= x[1] << 6;
  if (ohm & 0x12) b0 |= x[2] << 7, b1 |= x[3] << 7;
  a <<= shift, b0 <<= shift, b1 <<= shift, c <<= shift, d0 *= 1 << shift, d1 *= 1 << shift;
  e[1] = (Color){{kept(a), kept(a - b0), kept(a - b1), 0}};
  e[0] = (Color){{kept(a - c), kept(a - b0 - c - d0), kept(a - b1 - c - d1), 0}};
  swapped(e, major);
}
static void hdr_alphas(int a, int b, Color e[2]) {  // mode 15
  int mode = a >> 7 | (b & 0x80) >> 6;
  a &= 0x7F, b &= 0x7F;
  if (mode == 3) { e[0].v[3] = a << 5, e[1].v[3] = b << 5; return; }
  a |= (b << (mode + 1)) & 0x780;
  b = ((b & 0x3F >> mode) ^ 0x20 >> mode) - (0x20 >> mode);
  a <<= 4 - mode, b *= 1 << (4 - mode);
  e[0].v[3] = a, e[1].v[3] = kept(a + b);
}
enum { LDR, HDR, HDR_COLOR };  // eight bits for each component; twelve; and twelve for a colour with an alpha of eight
static int endpoints(int mode, int *v, Color e[2]) {  // 23.14
  switch (mode) {
    case 0: e[0] = (Color){{v[0], v[0], v[0], 255}}, e[1] = (Color){{v[1], v[1], v[1], 255}}; break;
    case 1: {
      int low = v[0] >> 2 | (v[1] & 0xC0), high = low + (v[1] & 0x3F);
      e[0] = (Color){{low, low, low, 255}}, e[1] = (Color){{high, high, high, 255}};
      break;
    }
    case 4: e[0] = (Color){{v[0], v[0], v[0], v[2]}}, e[1] = (Color){{v[1], v[1], v[1], v[3]}}; break;
    case 5:
      transfer(&v[1], &v[0]), transfer(&v[3], &v[2]);
      e[0] = (Color){{v[0], v[0], v[0], v[2]}}, e[1] = (Color){{v[0] + v[1], v[0] + v[1], v[0] + v[1], v[2] + v[3]}};
      break;
    case 6: case 10:
      e[0] = (Color){{v[0] * v[3] >> 8, v[1] * v[3] >> 8, v[2] * v[3] >> 8, mode == 10 ? v[4] : 255}}, e[1] = (Color){{v[0], v[1], v[2], mode == 10 ? v[5] : 255}};
      break;
    case 8: case 12: {
      int a = mode == 12 ? v[6] : 255, b = mode == 12 ? v[7] : 255;
      if (v[1] + v[3] + v[5] >= v[0] + v[2] + v[4]) e[0] = (Color){{v[0], v[2], v[4], a}}, e[1] = (Color){{v[1], v[3], v[5], b}};
      else e[0] = contracted(v[1], v[3], v[5], b), e[1] = contracted(v[0], v[2], v[4], a);
      break;
    }
    case 9: case 13: {
      transfer(&v[1], &v[0]), transfer(&v[3], &v[2]), transfer(&v[5], &v[4]);
      if (mode == 13) transfer(&v[7], &v[6]);
      int a = mode == 13 ? v[6] : 255, b = mode == 13 ? v[6] + v[7] : 255;
      if (v[1] + v[3] + v[5] >= 0) e[0] = (Color){{v[0], v[2], v[4], a}}, e[1] = (Color){{v[0] + v[1], v[2] + v[3], v[4] + v[5], b}};
      else e[0] = contracted(v[0] + v[1], v[2] + v[3], v[4] + v[5], b), e[1] = contracted(v[0], v[2], v[4], a);
      break;
    }
    case 2:
      for (int k = 0; k < 3; k++) e[0].v[k] = v[1] >= v[0] ? v[0] << 4 : (v[1] << 4) + 8, e[1].v[k] = v[1] >= v[0] ? v[1] << 4 : (v[0] << 4) - 8;
      goto hdr;
    case 3: {
      int y = v[0] & 0x80 ? (v[1] & 0xE0) << 4 | (v[0] & 0x7F) << 2 : (v[1] & 0xF0) << 4 | (v[0] & 0x7F) << 1, d = v[0] & 0x80 ? (v[1] & 0x1F) << 2 : (v[1] & 0x0F) << 1;
      for (int k = 0; k < 3; k++) e[0].v[k] = y, e[1].v[k] = kept(y + d);
      goto hdr;
    }
    case 7: hdr_scaled(v, e); goto hdr;
    case 11: hdr_colors(v, e); goto hdr;
    case 14: hdr_colors(v, e), e[0].v[3] = v[6], e[1].v[3] = v[7]; return HDR_COLOR;
    default: hdr_colors(v, e), hdr_alphas(v[6], v[7], e); return HDR;
    hdr: e[0].v[3] = e[1].v[3] = 0x780; return HDR;  // that is 1
  }
  for (int i = 0; i < 2; i++) for (int k = 0; k < 4; k++) e[i].v[k] = e[i].v[k] < 0 ? 0 : e[i].v[k] > 255 ? 255 : e[i].v[k];
  return LDR;
}
static uint32_t hash52(uint32_t p) {
  p ^= p >> 15, p -= p << 17, p += p << 7, p += p << 4;
  p ^= p >> 5, p += p << 16, p ^= p >> 7, p ^= p >> 3;
  p ^= p << 6, p ^= p >> 17;
  return p;
}
static int partition_of(int seed, int x, int y, int count, bool small) {  // 23.21, with z = 0
  if (small) x <<= 1, y <<= 1;
  seed += (count - 1) * 1024;
  uint32_t r = hash52((uint32_t)seed), s[8];
  int sh1 = seed & 1 ? (seed & 2 ? 4 : 5) : count == 3 ? 6 : 5, sh2 = seed & 1 ? (count == 3 ? 6 : 5) : seed & 2 ? 4 : 5;
  for (int i = 0; i < 8; i++) { uint32_t n = r >> 4 * i & 15; s[i] = n * n >> (i & 1 ? sh2 : sh1); }
  uint32_t v[4];
  for (int i = 0; i < 4; i++) v[i] = i < count ? (s[2 * i] * (uint32_t)x + s[2 * i + 1] * (uint32_t)y + (r >> (14 - 4 * i))) & 63 : 0;
  if (v[0] >= v[1] && v[0] >= v[2] && v[0] >= v[3]) return 0;
  return v[1] >= v[2] && v[1] >= v[3] ? 1 : v[2] >= v[3] ? 2 : 3;
}

// A result of 16 bits as a half float: a part of 65536, but for the last one, rounded towards 0.
static uint16_t half_of(uint32_t c) {
  if (c == 0xFFFF) return 0x3C00;
  if (c < 4) return (uint16_t)(c << 8);
  int top = 31 - __builtin_clz(c);
  return (uint16_t)((top - 1) << 10 | ((top > 10 ? c >> (top - 10) : c << (10 - top)) & 0x3FF));
}
static uint16_t half_of_hdr(uint32_t c) {  // 23.18.2
  uint32_t m = c & 0x7FF, h = (c >> 11 << 10) + ((m < 512 ? 3 * m : m >= 1536 ? 5 * m - 2048 : 4 * m - 512) >> 3);
  return h >= 0x7C00 ? 0x7BFF : (uint16_t)h;
}
enum { ASTC_FINE, ASTC_WRONG, ASTC_HDR };
// Numbers of 16 bits, or half floats, which alone have room for blocks of HDR. `out` has the colour of an error where nothing is written.
static int astc_block(const uint8_t *b, int bw, int bh, bool srgb, bool half, uint16_t out[144][4]) {
  uint16_t one = half ? 0x3C00 : 0xFFFF;
  for (int i = 0; i < bw * bh; i++) out[i][0] = out[i][2] = out[i][3] = one, out[i][1] = 0;
  uint32_t mode = bits(b, 0, 11);
  if ((mode & 0x1FF) == 0x1FC) {  // one colour
    bool hdr = mode & 0x200;
    if (hdr && !half) return ASTC_HDR;
    if (bits(b, 10, 2) != 3) return ASTC_WRONG;
    uint32_t extent[4], every = 0x1FFF;  // from and to, across and down
    for (int i = 0; i < 4; i++) every &= extent[i] = bits(b, 12 + 13 * i, 13);
    if (every != 0x1FFF && (extent[0] >= extent[1] || extent[2] >= extent[3])) return ASTC_WRONG;
    for (int i = 0; i < bw * bh; i++) for (int k = 0; k < 4; k++) {
      uint32_t c = b[8 + 2 * k] | (uint32_t)b[9 + 2 * k] << 8;
      out[i][k] = (uint16_t)(half && !hdr ? half_of(c) : c);
    }
    return ASTC_FINE;
  }
  Grid g;
  if (!grid_of(mode, &g) || g.width > bw || g.height > bh) return ASTC_WRONG;
  int parts = (int)bits(b, 11, 2) + 1, planes = g.dual ? 2 : 1, count = g.width * g.height * planes;
  if (count > 64 || (g.dual && parts == 4)) return ASTC_WRONG;
  int taken = length_of(g.range, count);
  if (taken < 24 || taken > 96) return ASTC_WRONG;

  int kinds[4], values = 0, start = 17, below = 128 - taken;  // below: where the weights end, growing down
  kinds[0] = (int)bits(b, 13, 4);
  if (parts > 1) {
    uint32_t selector = bits(b, 23, 2), all = bits(b, 25, 4);
    start = 29;
    if (selector) {
      int more = 3 * parts - 4;
      below -= more;
      all |= bits(b, below, more) << 4;
    }
    for (int i = 0; i < parts; i++) kinds[i] = selector ? (int)((selector - 1 + (all >> i & 1)) << 2 | (all >> (parts + 2 * i) & 3)) : (int)all;
  }
  int second = -1;  // the component that has weights of its own
  if (g.dual) second = (int)bits(b, below -= 2, 2);
  for (int i = 0; i < parts; i++) values += 2 * ((kinds[i] >> 2) + 1);
  int room = below - start;
  if (values > 18 || room < (13 * values + 4) / 5) return ASTC_WRONG;
  static const Range COLORS[] = {{0, 0, 8}, {1, 0, 6}, {0, 1, 5}, {0, 0, 7}, {1, 0, 5}, {0, 1, 4}, {0, 0, 6}, {1, 0, 4}, {0, 1, 3}, {0, 0, 5},
                                 {1, 0, 3}, {0, 1, 2}, {0, 0, 4}, {1, 0, 2}, {0, 1, 1}, {0, 0, 3}, {1, 0, 1}};
  const Range *r = COLORS;
  while (length_of(*r, values) > room) r++;  // the last one fits, as was looked at above
  uint8_t high[64], low[64], weights[64], turned[16];
  int v[18];
  sequence(b, start, *r, values, high, low);
  for (int i = 0; i < values; i++) v[i] = color_value(*r, high[i], low[i]);
  Color ends[4][2];
  int depths[4];
  int result = ASTC_FINE;
  for (int i = 0, at = 0; i < parts; at += 2 * ((kinds[i++] >> 2) + 1))
    if ((depths[i] = endpoints(kinds[i], v + at, ends[i])) && !half) result = ASTC_HDR;

  for (int i = 0; i < 16; i++) {
    uint8_t x = b[15 - i], y = 0;
    for (int k = 0; k < 8; k++) y |= (uint8_t)((x >> k & 1) << (7 - k));
    turned[i] = y;
  }
  sequence(turned, 0, g.range, count, high, low);
  for (int i = 0; i < count; i++) weights[i] = weight_value(g.range, high[i], low[i]);
  int ds = (1024 + bw / 2) / (bw - 1), dt = (1024 + bh / 2) / (bh - 1);
  for (int y = 0; y < bh; y++)
    for (int x = 0; x < bw; x++) {
      uint16_t *to = out[y * bw + x];
      int part = parts > 1 ? partition_of((int)bits(b, 13, 10), x, y, parts, bw * bh < 31) : 0;
      if (depths[part] && !half) continue;
      int gs = (ds * x * (g.width - 1) + 32) >> 6, gt = (dt * y * (g.height - 1) + 32) >> 6, fs = gs & 15, ft = gt & 15, at = (gs >> 4) + (gt >> 4) * g.width;
      int w11 = (fs * ft + 8) >> 4, w10 = ft - w11, w01 = fs - w11, w00 = 16 - fs - ft + w11, weight[2];
      for (int p = 0; p < planes; p++) {
        // A weight that counts for nothing may lie outside of the grid
#define W(i, share) ((share) && (i) * planes + p < count ? weights[(i) * planes + p] * (share) : 0)
        weight[p] = (W(at, w00) + W(at + 1, w01) + W(at + g.width, w10) + W(at + g.width + 1, w11) + 8) >> 4;
#undef W
      }
      for (int k = 0; k < 4; k++) {
        int c0 = ends[part][0].v[k], c1 = ends[part][1].v[k], w = weight[k == second];
        bool hdr = depths[part] == HDR || (depths[part] && k < 3);
        if (hdr) c0 <<= 4, c1 <<= 4;
        else c0 = c0 << 8 | (srgb && k < 3 ? 0x80 : c0), c1 = c1 << 8 | (srgb && k < 3 ? 0x80 : c1);
        uint32_t c = (uint32_t)(c0 * (64 - w) + c1 * w + 32) >> 6;
        to[k] = hdr ? half_of_hdr(c) : half ? half_of(c) : (uint16_t)c;
      }
    }
  return result;
}
int apx_astc_decode(const uint8_t *blocks, size_t row, int bw, int bh, int width, int height, int srgb, uint8_t *rgba, size_t stride) {
  uint16_t out[144][4];
  int hdr = 0;
  if (bw < 4 || bh < 4 || bw > 12 || bh > 12) return 0;
  for (int y = 0; y < height; y += bh, blocks += row)
    for (int x = 0; x < width; x += bw) {
      hdr |= astc_block(blocks + (size_t)(x / bw) * 16, bw, bh, srgb, false, out) == ASTC_HDR;
      for (int k = 0; k < bh && y + k < height; k++)
        for (int i = 0; i < bw && x + i < width; i++) for (int c = 0; c < 4; c++) rgba[(size_t)(y + k) * stride + (size_t)(x + i) * 4 + (size_t)c] = (uint8_t)(out[k * bw + i][c] >> 8);
    }
  return hdr;
}
void apx_astc_decode_half(const uint8_t *blocks, size_t row, int bw, int bh, int width, int height, uint8_t *rgba, size_t stride) {
  uint16_t out[144][4];
  if (bw < 4 || bh < 4 || bw > 12 || bh > 12) return;
  for (int y = 0; y < height; y += bh, blocks += row)
    for (int x = 0; x < width; x += bw) {
      astc_block(blocks + (size_t)(x / bw) * 16, bw, bh, false, true, out);
      int w = width - x < bw ? width - x : bw;
      for (int k = 0; k < bh && y + k < height; k++) memcpy(rgba + (size_t)(y + k) * stride + (size_t)x * 8, out[k * bw], (size_t)w * 8);
    }
}

// ---- PVRTC ----
typedef struct { const uint8_t *data; int wide, high, bw; } Words;  // bw: 4 at four bits for a pixel, 8 at two
static const uint8_t *word_at(const Words *p, int x, int y) {
  uint32_t X = (uint32_t)x & ((uint32_t)p->wide - 1), Y = (uint32_t)y & ((uint32_t)p->high - 1), least = (uint32_t)(p->wide < p->high ? p->wide : p->high), at = 0;
  int shift = 0;
  for (uint32_t mask = 1; mask < least; mask <<= 1) at |= ((Y & mask) | (X & mask) << 1) << shift++;
  at |= (X | Y) >> shift << shift * 2;
  return p->data + (size_t)at * 8;
}
static uint32_t le32(const uint8_t *p) { return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }
static void low_color(const uint8_t *word, bool second, int c[4]) {  // 5 bits for a colour, 4 for the alpha
  uint32_t v = le32(word + 4);
  v = second ? v >> 16 : v & 0xFFFE;
  if (v & 0x8000) {
    c[0] = v >> 10 & 31, c[1] = v >> 5 & 31, c[2] = v & 31, c[3] = 15;
    if (!second) c[2] = (v >> 1 & 15) << 1 | (v >> 4 & 1);
  } else {
    c[0] = v >> 8 & 15, c[1] = v >> 4 & 15, c[3] = (v >> 12 & 7) << 1;
    c[0] = c[0] << 1 | c[0] >> 3, c[1] = c[1] << 1 | c[1] >> 3;
    c[2] = second ? (v & 15) << 1 | (v >> 3 & 1) : (v >> 1 & 7) << 2 | (v >> 2 & 3);
  }
}
// The weight of a pixel that has one in its word. The specification's text gives the two bits of the smaller format the weights of the flag in the larger one,
// 0, 4, 4 and 8. Decoders that exist give 0, 3, 5 and 8, and no pixel is clear by that: so it is here.
static int stored(const Words *p, int x, int y, bool *clear) {
  const uint8_t *word = word_at(p, x >> (p->bw == 8 ? 3 : 2), y >> 2);
  uint32_t m = le32(word), value;
  bool flag = word[4] & 1;
  x &= p->bw - 1, y &= 3;
  if (p->bw == 4) {
    value = m >> (y * 8 + x * 2) & 3;
    if (!flag) return (const uint8_t[]){0, 3, 5, 8}[value];
  } else {
    if (!flag) return m >> (y * 8 + x) & 1 ? 8 : 0;
    int at = y * 8 + (x >> 1) * 2;
    value = m >> at & 3;
    if (!at || (at == 20 && m & 1)) value = value >> 1 ? 3 : 0;  // the lower bit is a flag
  }
  if (p->bw == 8) return (const uint8_t[]){0, 3, 5, 8}[value];
  if (value == 2 && clear) *clear = true;
  return (const uint8_t[]){0, 4, 4, 8}[value];
}
static int weight_at(const Words *p, int x, int y, bool *clear) {
  const uint8_t *word = word_at(p, x >> (p->bw == 8 ? 3 : 2), y >> 2);
  if (p->bw == 4 || !(word[4] & 1) || !((x ^ y) & 1)) return stored(p, x, y, clear);
  int left = 0, up = 0;
  bool one = word[0] & 1, vertical = word[2] >> 4 & 1;
  // The word wraps around at the edges, and so do these: a multiple of the size keeps them above 0
  x += p->wide * 8, y += p->high * 4;
  if (!one || !vertical) left = stored(p, x - 1, y, NULL) + stored(p, x + 1, y, NULL);
  if (!one || vertical) up = stored(p, x, y - 1, NULL) + stored(p, x, y + 1, NULL);
  return one ? (left + up + 1) / 2 : (left + up + 2) / 4;
}
static bool power_of_two(int n) { return n > 0 && !(n & (n - 1)); }
size_t apx_pvrtc_size(int width, int height, int two) {
  if (!power_of_two(width) || !power_of_two(height) || width > 1 << 15 || height > 1 << 15) return 0;
  int bw = two ? 8 : 4, wide = width / bw, high = height / 4;
  return (size_t)(wide < 2 ? 2 : wide) * (size_t)(high < 2 ? 2 : high) * 8;
}
void apx_pvrtc_decode(const uint8_t *data, int width, int height, int two, int opaque, uint8_t *rgba, size_t stride) {
  if (!apx_pvrtc_size(width, height, two)) return;
  int bw = two ? 8 : 4;
  Words p = {data, width / bw < 2 ? 2 : width / bw, height / 4 < 2 ? 2 : height / 4, bw};
  for (int y = 0; y < height; y++) {
    int yl = (y + 2) / 4 - 1, yr = (y + 2) % 4, had = -2, c[4][2][4];
    for (int x = 0; x < width; x++) {
      int xl = (x + bw / 2) / bw - 1, xr = (x + bw / 2) % bw;
      if (xl != had) for (int k = 0; k < 4; k++) for (int i = 0; i < 2; i++) low_color(word_at(&p, xl + (k & 1), yl + (k >> 1)), i, c[k][i]);
      had = xl;
      bool clear = false;
      int w = weight_at(&p, x, y, &clear), e = two ? 1 : 0;
      uint8_t *to = rgba + (size_t)y * stride + (size_t)x * 4;
      for (int k = 0; k < 4; k++) {
        int v[2];
        for (int i = 0; i < 2; i++) {
          int sum = (c[0][i][k] * (bw - xr) + c[1][i][k] * xr) * (4 - yr) + (c[2][i][k] * (bw - xr) + c[3][i][k] * xr) * yr;
          v[i] = k < 3 ? (sum >> (1 + e)) + (sum >> (6 + e)) : (sum >> e) + (sum >> (4 + e));
        }
        to[k] = (uint8_t)((v[0] * (8 - w) + v[1] * w) / 8);
      }
      if (clear) to[3] = 0;
      if (opaque) to[3] = 255;
    }
  }
}
