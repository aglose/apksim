// Pixel formats: what the bytes of a pixel mean. The layouts are those that Apple's documentation of MTLPixelFormat gives in words.
#include <math.h>
#include <string.h>
#include "gpu.h"

typedef enum { U8N, S8N, U8, S8, U16N, S16N, U16, S16, F16, U32, S32, F32, A8, B5G6R5, A1BGR5, ABGR4, BGR5A1, RGB10A2, RGB10A2U, RG11B10, RGB9E5, BGR10A2, XR10, XR10A,
               D16, D32, ST8, D24S8, D32S8, X32S8, X24S8, BLOCK } GxKind;
#define F(n, kind, comps, bytes, cls, ...) {n, bytes, comps, kind, cls, 1, 1, ##__VA_ARGS__}
#define SRGB .srgb = true
#define B(n, w, h, bytes) {n, bytes, 4, BLOCK, GX_FLOAT, w, h}
#define ASTC(n) B(n, 4, 4, 16), B(n + 1, 5, 4, 16), B(n + 2, 5, 5, 16), B(n + 3, 6, 5, 16), B(n + 4, 6, 6, 16), B(n + 6, 8, 5, 16), B(n + 7, 8, 6, 16), \
    B(n + 8, 8, 8, 16), B(n + 9, 10, 5, 16), B(n + 10, 10, 6, 16), B(n + 11, 10, 8, 16), B(n + 12, 10, 10, 16), B(n + 13, 12, 10, 16), B(n + 14, 12, 12, 16)
static const GxFormat formats[] = {
    F(1, A8, 1, 1, GX_FLOAT), F(10, U8N, 1, 1, GX_FLOAT), F(11, U8N, 1, 1, GX_FLOAT, SRGB), F(12, S8N, 1, 1, GX_FLOAT), F(13, U8, 1, 1, GX_UINT), F(14, S8, 1, 1, GX_SINT),
    F(20, U16N, 1, 2, GX_FLOAT), F(22, S16N, 1, 2, GX_FLOAT), F(23, U16, 1, 2, GX_UINT), F(24, S16, 1, 2, GX_SINT), F(25, F16, 1, 2, GX_FLOAT),
    F(30, U8N, 2, 2, GX_FLOAT), F(31, U8N, 2, 2, GX_FLOAT, SRGB), F(32, S8N, 2, 2, GX_FLOAT), F(33, U8, 2, 2, GX_UINT), F(34, S8, 2, 2, GX_SINT),
    F(40, B5G6R5, 3, 2, GX_FLOAT), F(41, A1BGR5, 4, 2, GX_FLOAT), F(42, ABGR4, 4, 2, GX_FLOAT), F(43, BGR5A1, 4, 2, GX_FLOAT),
    F(53, U32, 1, 4, GX_UINT), F(54, S32, 1, 4, GX_SINT), F(55, F32, 1, 4, GX_FLOAT),
    F(60, U16N, 2, 4, GX_FLOAT), F(62, S16N, 2, 4, GX_FLOAT), F(63, U16, 2, 4, GX_UINT), F(64, S16, 2, 4, GX_SINT), F(65, F16, 2, 4, GX_FLOAT),
    F(70, U8N, 4, 4, GX_FLOAT), F(71, U8N, 4, 4, GX_FLOAT, SRGB), F(72, S8N, 4, 4, GX_FLOAT), F(73, U8, 4, 4, GX_UINT), F(74, S8, 4, 4, GX_SINT),
    F(80, U8N, 4, 4, GX_FLOAT, .bgra = true), F(81, U8N, 4, 4, GX_FLOAT, SRGB, .bgra = true),
    F(90, RGB10A2, 4, 4, GX_FLOAT), F(91, RGB10A2U, 4, 4, GX_UINT), F(92, RG11B10, 3, 4, GX_FLOAT), F(93, RGB9E5, 3, 4, GX_FLOAT), F(94, BGR10A2, 4, 4, GX_FLOAT),
    F(103, U32, 2, 8, GX_UINT), F(104, S32, 2, 8, GX_SINT), F(105, F32, 2, 8, GX_FLOAT),
    F(110, U16N, 4, 8, GX_FLOAT), F(112, S16N, 4, 8, GX_FLOAT), F(113, U16, 4, 8, GX_UINT), F(114, S16, 4, 8, GX_SINT), F(115, F16, 4, 8, GX_FLOAT),
    F(123, U32, 4, 16, GX_UINT), F(124, S32, 4, 16, GX_SINT), F(125, F32, 4, 16, GX_FLOAT),
    B(130, 4, 4, 8), B(131, 4, 4, 8), B(132, 4, 4, 16), B(133, 4, 4, 16), B(134, 4, 4, 16), B(135, 4, 4, 16), B(140, 4, 4, 8), B(141, 4, 4, 8), B(142, 4, 4, 16), B(143, 4, 4, 16),
    B(150, 4, 4, 16), B(151, 4, 4, 16), B(152, 4, 4, 16), B(153, 4, 4, 16),
    B(160, 8, 4, 8), B(161, 8, 4, 8), B(162, 4, 4, 8), B(163, 4, 4, 8), B(164, 8, 4, 8), B(165, 8, 4, 8), B(166, 4, 4, 8), B(167, 4, 4, 8),
    B(170, 4, 4, 8), B(172, 4, 4, 8), B(174, 4, 4, 16), B(176, 4, 4, 16), B(178, 4, 4, 16), B(179, 4, 4, 16), B(180, 4, 4, 8), B(181, 4, 4, 8), B(182, 4, 4, 8), B(183, 4, 4, 8),
    ASTC(186), ASTC(204), ASTC(222),
    F(250, D16, 1, 2, GX_FLOAT, .depth = true), F(252, D32, 1, 4, GX_FLOAT, .depth = true), F(253, ST8, 1, 1, GX_UINT, .stencil = true),
    F(255, D24S8, 1, 4, GX_FLOAT, .depth = true, .stencil = true), F(260, D32S8, 1, 8, GX_FLOAT, .depth = true, .stencil = true),
    F(261, X32S8, 1, 8, GX_UINT, .stencil = true), F(262, X24S8, 1, 4, GX_UINT, .stencil = true),
    F(552, XR10A, 4, 8, GX_FLOAT), F(553, XR10A, 4, 8, GX_FLOAT, SRGB), F(554, XR10, 3, 4, GX_FLOAT), F(555, XR10, 3, 4, GX_FLOAT, SRGB),
};
const GxFormat *apxg_format(int number) {
  for (size_t lo = 0, hi = sizeof formats / sizeof *formats; lo < hi;) {
    size_t mid = (lo + hi) / 2;
    if (formats[mid].number == number) return &formats[mid];
    if (formats[mid].number < number) lo = mid + 1; else hi = mid;
  }
  return NULL;
}

bool apxg_fixed(const GxFormat *f) { return f->kind == U8N || f->kind == U16N || (f->kind >= A8 && f->kind <= RGB10A2) || f->kind == BGR10A2; }

float apxg_half_to_float(uint16_t h) {
  uint32_t e = h >> 10 & 31, m = h & 1023, bits;
  if (e == 31) bits = 0x7f800000 | m << 13;
  else if (e) bits = (e + 112) << 23 | m << 13;
  else return (h & 0x8000 ? -1 : 1) * (float)m * 0x1p-24f;
  bits |= (uint32_t)(h & 0x8000) << 16;
  float f;
  memcpy(&f, &bits, 4);
  return f;
}
uint16_t apxg_float_to_half(float f) {  // to the nearest, the even one of two
  uint32_t b;
  memcpy(&b, &f, 4);
  uint16_t sign = b >> 16 & 0x8000;
  b &= 0x7fffffff;
  if (b >= 0x7f800000) return sign | 0x7c00 | (b > 0x7f800000 ? 0x200 | (b >> 13 & 1023) : 0);
  if (b >= 0x477ff000) return sign | 0x7c00;
  if (b < 0x38800000) return sign | (uint16_t)lrintf(fabsf(f) * 0x1p24f);
  uint32_t r = b - 0x38000000 + 0xfff + (b >> 13 & 1);
  return sign | (uint16_t)(r >> 13);
}
float apxg_from_srgb(float c) { return c <= 0.04045f ? c / 12.92f : powf((c + 0.055f) / 1.055f, 2.4f); }
float apxg_to_srgb(float c) { return c <= 0.0031308f ? c * 12.92f : 1.055f * powf(c, 1 / 2.4f) - 0.055f; }
static float srgb8[256];
static float srgb_of(uint8_t v) {  // two threads may fill the table: with the same numbers
  if (v && !srgb8[v]) srgb8[v] = apxg_from_srgb(v / 255.0f);
  return srgb8[v];
}

static uint32_t unorm(float v, uint32_t max) { return v > 0 ? v >= 1 ? max : (uint32_t)(v * (float)max + 0.5f) : 0; }  // no number: 0
static int32_t snorm(float v, int32_t max) { return v != v ? 0 : (int32_t)lrintf((v < -1 ? -1 : v > 1 ? 1 : v) * (float)max); }
static float small_float(uint32_t v, int mantissa) {  // 11 and 10 bits: five of the exponent, no sign
  return apxg_half_to_float((uint16_t)(v << (10 - mantissa)));
}
static uint32_t to_small_float(float v, int mantissa) {
  if (!(v > 0)) return 0;
  uint32_t h = apxg_float_to_half(v), drop = 10 - mantissa, r = (h + (1u << (drop - 1))) >> drop, inf = 31u << mantissa;
  return isinf(v) ? inf : r >= inf ? inf - 1 : r;
}

static inline void load_n(int kind, int comps, const uint8_t *at, GxColor *o) {
  for (int k = 0; k < comps; k++) {
    uint16_t s;
    switch (kind) {
      case U8N: o->f[k] = at[k] * (1 / 255.0f); break;
      case S8N: o->f[k] = fmaxf((int8_t)at[k] / 127.0f, -1); break;
      case U8: o->u[k] = at[k]; break;
      case S8: o->i[k] = (int8_t)at[k]; break;
      case U32: case S32: case F32: memcpy(&o->u[k], at + 4 * k, 4); break;
      default:
        memcpy(&s, at + 2 * k, 2);
        if (kind == U16N) o->f[k] = s / 65535.0f;
        else if (kind == S16N) o->f[k] = fmaxf((int16_t)s / 32767.0f, -1);
        else if (kind == U16) o->u[k] = s;
        else if (kind == S16) o->i[k] = (int16_t)s;
        else o->f[k] = apxg_half_to_float(s);
    }
  }
}
static void store_n(int kind, int comps, uint8_t *at, const GxColor *c) {
  for (int k = 0; k < comps; k++) {
    uint16_t s;
    switch (kind) {
      case U8N: at[k] = (uint8_t)unorm(c->f[k], 255); break;
      case S8N: at[k] = (uint8_t)snorm(c->f[k], 127); break;
      case U8: at[k] = c->u[k] > 255 ? 255 : (uint8_t)c->u[k]; break;
      case S8: at[k] = (uint8_t)(c->i[k] < -128 ? -128 : c->i[k] > 127 ? 127 : c->i[k]); break;
      case U32: case S32: case F32: memcpy(at + 4 * k, &c->u[k], 4); break;
      default:
        if (kind == U16N) s = (uint16_t)unorm(c->f[k], 65535);
        else if (kind == S16N) s = (uint16_t)snorm(c->f[k], 32767);
        else if (kind == U16) s = c->u[k] > 65535 ? 65535 : (uint16_t)c->u[k];
        else if (kind == S16) s = (uint16_t)(c->i[k] < -32768 ? -32768 : c->i[k] > 32767 ? 32767 : c->i[k]);
        else s = apxg_float_to_half(c->f[k]);
        memcpy(at + 2 * k, &s, 2);
    }
  }
}
// Extended range: ten bits of which 384 is 0 and 894 is 1.
static float from_xr(uint32_t v) { return ((float)v - 384) / 510; }
static uint32_t to_xr(float v) { float r = v * 510 + 384; return r > 0 ? r > 1023 ? 1023 : (uint32_t)(r + 0.5f) : 0; }

void apxg_load(const GxFormat *f, const uint8_t *at, GxColor *o) {
  uint32_t v = 0;
  uint16_t s = 0;
  if (f->cls == GX_FLOAT) o->f[0] = o->f[1] = o->f[2] = 0, o->f[3] = 1;
  else o->u[0] = o->u[1] = o->u[2] = 0, o->u[3] = 1;
  if (f->kind == U8N && f->comps == 4) {  // what most are
    int r = f->bgra ? 2 : 0;
    for (int k = 0; k < 3; k++) o->f[k] = f->srgb ? srgb_of(at[k == 1 ? 1 : k ^ r]) : at[k == 1 ? 1 : k ^ r] * (1 / 255.0f);
    o->f[3] = at[3] * (1 / 255.0f);
    return;
  }
  if (f->bytes >= 4) memcpy(&v, at, 4);
  if (f->bytes == 2) memcpy(&s, at, 2);
  switch (f->kind) {
    default:
      load_n(f->kind, f->comps, at, o);
      if (f->srgb) for (int k = 0; k < f->comps && k < 3; k++) o->f[k] = srgb_of(at[k]);
      break;
    case A8: o->f[3] = at[0] / 255.0f; break;
    case B5G6R5: o->f[2] = (s & 31) / 31.0f; o->f[1] = (s >> 5 & 63) / 63.0f; o->f[0] = (s >> 11) / 31.0f; break;
    case A1BGR5: o->f[3] = s & 1; o->f[2] = (s >> 1 & 31) / 31.0f; o->f[1] = (s >> 6 & 31) / 31.0f; o->f[0] = (s >> 11) / 31.0f; break;
    case ABGR4: for (int k = 0; k < 4; k++) o->f[3 - k] = (s >> 4 * k & 15) / 15.0f; break;
    case BGR5A1: o->f[2] = (s & 31) / 31.0f; o->f[1] = (s >> 5 & 31) / 31.0f; o->f[0] = (s >> 10 & 31) / 31.0f; o->f[3] = s >> 15; break;
    case RGB10A2: case BGR10A2:
      for (int k = 0; k < 3; k++) o->f[f->kind == BGR10A2 ? 2 - k : k] = (v >> 10 * k & 1023) / 1023.0f;
      o->f[3] = (v >> 30) / 3.0f;
      break;
    case RGB10A2U: for (int k = 0; k < 3; k++) o->u[k] = v >> 10 * k & 1023; o->u[3] = v >> 30; break;
    case RG11B10: o->f[0] = small_float(v & 2047, 6); o->f[1] = small_float(v >> 11 & 2047, 6); o->f[2] = small_float(v >> 22, 5); break;
    case RGB9E5: for (int k = 0; k < 3; k++) o->f[k] = ldexpf((float)(v >> 9 * k & 511), (int)(v >> 27) - 24); break;
    case XR10: for (int k = 0; k < 3; k++) o->f[2 - k] = from_xr(v >> 10 * k & 1023); goto linear;
    case XR10A:
      for (int k = 0; k < 4; k++) { memcpy(&s, at + 2 * k, 2); o->f[k == 3 ? 3 : 2 - k] = from_xr(s >> 6); }
    linear:
      if (f->srgb) for (int k = 0; k < 3; k++) o->f[k] = copysignf(apxg_from_srgb(fabsf(o->f[k])), o->f[k]);
      break;
    case D16: case D32: case D24S8: case D32S8: o->f[0] = apxg_load_depth(f, at); break;
    case ST8: case X32S8: case X24S8: o->u[0] = *apxg_stencil_at(f, (uint8_t *)at); break;
    case BLOCK: break;
  }
}
void apxg_store(const GxFormat *f, uint8_t *at, const GxColor *in) {
  uint32_t v = 0;
  uint16_t s = 0;
  GxColor c = *in;
  if (f->srgb) for (int k = 0; k < 3; k++) {
    if (f->kind == XR10 || f->kind == XR10A) c.f[k] = copysignf(apxg_to_srgb(fabsf(c.f[k])), c.f[k]);
    else c.f[k] = c.f[k] > 0 ? apxg_to_srgb(c.f[k] > 1 ? 1 : c.f[k]) : 0;
  }
  if (f->bgra) { float r = c.f[0]; c.f[0] = c.f[2]; c.f[2] = r; }
#define N(k, max) unorm(c.f[k], max)
  switch (f->kind) {
    default: store_n(f->kind, f->comps, at, &c); return;
    case A8: at[0] = (uint8_t)N(3, 255); return;
    case B5G6R5: s = (uint16_t)(N(2, 31) | N(1, 63) << 5 | N(0, 31) << 11); break;
    case A1BGR5: s = (uint16_t)(N(3, 1) | N(2, 31) << 1 | N(1, 31) << 6 | N(0, 31) << 11); break;
    case ABGR4: s = (uint16_t)(N(3, 15) | N(2, 15) << 4 | N(1, 15) << 8 | N(0, 15) << 12); break;
    case BGR5A1: s = (uint16_t)(N(2, 31) | N(1, 31) << 5 | N(0, 31) << 10 | N(3, 1) << 15); break;
    case RGB10A2: v = N(0, 1023) | N(1, 1023) << 10 | N(2, 1023) << 20 | N(3, 3) << 30; break;
    case BGR10A2: v = N(2, 1023) | N(1, 1023) << 10 | N(0, 1023) << 20 | N(3, 3) << 30; break;
    case RGB10A2U: for (int k = 0; k < 4; k++) { uint32_t max = k < 3 ? 1023 : 3; v |= (c.u[k] > max ? max : c.u[k]) << 10 * k; } break;
    case RG11B10: v = to_small_float(c.f[0], 6) | to_small_float(c.f[1], 6) << 11 | to_small_float(c.f[2], 5) << 22; break;
    case RGB9E5: {
      const float top = 511.0f / 512 * 65536;
      float m[3], most = 0;
      for (int k = 0; k < 3; k++) most = fmaxf(most, m[k] = c.f[k] > 0 ? fminf(c.f[k], top) : 0);
      int e = 0;
      if (most > 0) frexpf(most, &e);
      e = e < -15 ? 0 : e + 15;  // so that most is less than 2^(e - 15)
      if (lrintf(ldexpf(most, 24 - e)) > 511) e++;
      for (int k = 0; k < 3; k++) v |= (uint32_t)lrintf(ldexpf(m[k], 24 - e)) << 9 * k;
      v |= (uint32_t)e << 27;
      break;
    }
    case XR10: v = to_xr(c.f[2]) | to_xr(c.f[1]) << 10 | to_xr(c.f[0]) << 20; break;
    case XR10A: for (int k = 0; k < 4; k++) { s = (uint16_t)(to_xr(c.f[k == 3 ? 3 : 2 - k]) << 6); memcpy(at + 2 * k, &s, 2); } return;
    case D16: case D32: case D24S8: case D32S8: apxg_store_depth(f, at, c.f[0]); return;
    case ST8: case X32S8: case X24S8: *apxg_stencil_at(f, at) = (uint8_t)c.u[0]; return;
    case BLOCK: return;
  }
#undef N
  memcpy(at, f->bytes == 2 ? (void *)&s : (void *)&v, f->bytes);
}
float apxg_load_depth(const GxFormat *f, const uint8_t *at) {
  if (f->kind == D32 || f->kind == D32S8) { float z; memcpy(&z, at, 4); return z; }
  if (f->kind == D16) { uint16_t s; memcpy(&s, at, 2); return s / 65535.0f; }
  uint32_t v;
  memcpy(&v, at, 4);
  return (float)((v & 0xffffff) / 16777215.0);
}
void apxg_store_depth(const GxFormat *f, uint8_t *at, float z) {
  if (f->kind == D32 || f->kind == D32S8) { memcpy(at, &z, 4); return; }
  z = z > 0 ? z > 1 ? 1 : z : 0;
  if (f->kind == D16) { uint16_t s = (uint16_t)(z * 65535 + 0.5f); memcpy(at, &s, 2); return; }
  uint32_t v = (uint32_t)(z * 16777215.0 + 0.5);
  memcpy(at, &v, 3);
}
uint8_t *apxg_stencil_at(const GxFormat *f, uint8_t *at) {
  return f->kind == ST8 ? at : f->kind == D24S8 || f->kind == X24S8 ? at + 3 : f->kind == D32S8 || f->kind == X32S8 ? at + 4 : NULL;
}

// ---- Vertex attributes ----
static const struct { uint8_t kind, comps; } attributes[] = {
    [1] = {U8, 2}, {U8, 3}, {U8, 4}, {S8, 2}, {S8, 3}, {S8, 4}, {U8N, 2}, {U8N, 3}, {U8N, 4}, {S8N, 2}, {S8N, 3}, {S8N, 4}, {U16, 2}, {U16, 3}, {U16, 4}, {S16, 2}, {S16, 3}, {S16, 4},
    {U16N, 2}, {U16N, 3}, {U16N, 4}, {S16N, 2}, {S16N, 3}, {S16N, 4}, {F16, 2}, {F16, 3}, {F16, 4}, {F32, 1}, {F32, 2}, {F32, 3}, {F32, 4}, {S32, 1}, {S32, 2}, {S32, 3}, {S32, 4},
    {U32, 1}, {U32, 2}, {U32, 3}, {U32, 4}, [40] = {RGB10A2U, 4}, {RGB10A2, 4}, {A8, 4}, [45] = {U8, 1}, {S8, 1}, {U8N, 1}, {S8N, 1}, {U16, 1}, {S16, 1}, {U16N, 1}, {S16N, 1}, {F16, 1},
    {RG11B10, 3}, {RGB9E5, 3}};
static const uint8_t bytes_of[] = {[U8N] = 1, [S8N] = 1, [U8] = 1, [S8] = 1, [U16N] = 2, [S16N] = 2, [U16] = 2, [S16] = 2, [F16] = 2, [U32] = 4, [S32] = 4, [F32] = 4};
int apxg_attribute_comps(int n) { return n > 0 && n < (int)(sizeof attributes / sizeof *attributes) ? attributes[n].comps : 0; }
int apxg_attribute_size(int n) { return !apxg_attribute_comps(n) ? 0 : attributes[n].kind > F32 ? 4 : attributes[n].comps * bytes_of[attributes[n].kind]; }
GxClass apxg_attribute_load(int n, const uint8_t *at, GxColor *o) {
  int kind = attributes[n].kind, comps = attributes[n].comps;
  if (n == 40) {  // two's complement of 10, 10, 10 and 2 bits
    int32_t v;
    memcpy(&v, at, 4);
    for (int k = 0; k < 3; k++) o->f[k] = fmaxf((float)((int32_t)((uint32_t)v << (22 - 10 * k)) >> 22) / 511.0f, -1);
    o->f[3] = fmaxf((float)(v >> 30), -1);
  } else if (n == 41 || n == 42 || kind == RG11B10 || kind == RGB9E5) {
    apxg_load(apxg_format(n == 41 ? 90 : n == 42 ? 80 : kind == RG11B10 ? 92 : 93), at, o);
  } else {
    GxClass c = kind == U8 || kind == U16 || kind == U32 ? GX_UINT : kind == S8 || kind == S16 || kind == S32 ? GX_SINT : GX_FLOAT;
    if (c == GX_FLOAT) o->f[0] = o->f[1] = o->f[2] = 0, o->f[3] = 1;
    else o->u[0] = o->u[1] = o->u[2] = 0, o->u[3] = 1;
    load_n(kind, comps, at, o);
    return c;
  }
  return GX_FLOAT;
}
