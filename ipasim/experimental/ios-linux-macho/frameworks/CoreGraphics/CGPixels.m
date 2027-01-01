// One pixel of the formats beside those of 8 bits a component: 16 and 32 bits, floating point, indices of a colour table, and components that
// are packed in one way or another. To cairo's, which has 8 bits of sRGB, and back. APX_NO_ARC
#import "CGInternal.h"
#include <math.h>
#include <string.h>

bool ApxPixelsDescribe(ApxPixels *f, size_t bpc, size_t bpp, ApxCGColorSpace *space, uint32_t info) {
  memset(f, 0, sizeof *f);
  CGImageAlphaInfo alpha = (CGImageAlphaInfo)(info & kCGBitmapAlphaInfoMask);
  uint32_t order = info & kCGBitmapByteOrderMask, packing = info & kCGImagePixelFormatMask;
  CGColorSpaceModel model = space ? space->model : kCGColorSpaceModelRGB;
  if (bpc < 1 || bpc > 32 || bpp < bpc || bpp > 5 * 32) return false;
  f->bits = (int)bpc, f->bpp = (int)bpp;
  f->isFloat = info & kCGBitmapFloatComponents;
  if (f->isFloat && bpc != 16 && bpc != 32) return false;
  if (!f->isFloat && bpc > 16 && bpc != 32) return false;
  switch (model) {
    case kCGColorSpaceModelMonochrome: f->colors = 1; break;
    case kCGColorSpaceModelRGB: f->colors = 3; break;
    case kCGColorSpaceModelCMYK: f->colors = 4; break;
    case kCGColorSpaceModelIndexed: f->colors = 1; break;
    default: return false;
  }
  f->space = space;
  if (alpha == kCGImageAlphaOnly) f->colors = 0;
  f->first = alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaFirst || alpha == kCGImageAlphaNoneSkipFirst;
  f->has = alpha != kCGImageAlphaNone;
  f->isReal = f->has && alpha != kCGImageAlphaNoneSkipLast && alpha != kCGImageAlphaNoneSkipFirst;
  f->premultiplied = alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaPremultipliedLast;
  int channels = f->colors + f->has;
  // Bytes are taken from the end of each unit when its order is little. UNDOCUMENTED: floats without an order are in that of the machine.
  int unit = order == kCGBitmapByteOrder32Little ? 4 : order == kCGBitmapByteOrder16Little ? 2 : !order && f->isFloat ? (int)bpc / 8 : 1;
  if (bpp % (unit * 8)) unit = 1;
  f->turn = unit - 1;
  // Where each component begins, in bits from the pixel's first
  int at = 0;
  if (packing == kCGImagePixelFormatRGBCIF10) return false;
  if (packing == kCGImagePixelFormatRGB565) {
    if (bpp != 16 || f->colors != 3 || f->has) return false;
    f->width[0] = 5, f->width[1] = 6, f->width[2] = 5;
  } else if (bpp == 32 && bpc == 10 && f->colors == 3) {  // two bits are left, which are the alpha if there is one
    f->width[0] = f->width[1] = f->width[2] = 10, f->width[3] = 2;
    if (!f->has) at = 2;
  } else if (bpp == 16 && bpc == 5 && f->colors == 3) {
    f->width[0] = f->width[1] = f->width[2] = 5, f->width[3] = 1;
    if (!f->has) at = 1;
  } else {
    if ((int)bpp < channels * (int)bpc) return false;
    for (int i = 0; i < 5; i++) f->width[i] = (int)bpc;
  }
  if (f->has && f->first) f->at[f->colors] = 0, at = f->width[f->colors];
  for (int i = 0; i < f->colors; i++) f->at[i] = at, at += f->width[i];
  if (f->has && !f->first) f->at[f->colors] = at;
  if (model == kCGColorSpaceModelIndexed && f->colors) {
    if (f->isFloat || !space->table) return false;
    f->indexed = true;
    for (size_t i = 0; i <= space->last; i++) {
      CGFloat rgba[4];
      ApxCGColorSpaceToSRGB(space, (CGFloat[]){(CGFloat)i, 1}, rgba);
      for (int k = 0; k < 3; k++) f->table[i][k] = (float)rgba[k];
    }
  }
  return true;
}

// Bits [at, at + n) of the row, the highest first.
static uint32_t bits(const ApxPixels *f, const uint8_t *row, size_t at, int n) {
  uint64_t v = 0;
  size_t from = at / 8, to = (at + (size_t)n + 7) / 8;
  for (size_t i = from; i < to; i++) v = v << 8 | row[i ^ (size_t)f->turn];
  v >>= to * 8 - at - (size_t)n;
  return (uint32_t)(v & (((uint64_t)1 << n) - 1));
}
static double component(const ApxPixels *f, const uint8_t *row, size_t x, int k, double *raw) {
  int n = f->width[k];
  uint32_t v = bits(f, row, x * (size_t)f->bpp + (size_t)f->at[k], n);
  if (f->isFloat) {
    float all;
    __fp16 half;
    uint16_t small = (uint16_t)v;
    if (n == 32) memcpy(&all, &v, 4); else memcpy(&half, &small, 2), all = half;
    *raw = isnan(all) ? 0 : all;
    return *raw;
  }
  *raw = v;
  return v / (double)(((uint64_t)1 << n) - 1);
}
static double inside(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
static uint8_t byte(double v) { return (uint8_t)(inside(v) * 255 + 0.5); }

void ApxPixelToCairo(const ApxPixels *f, const uint8_t *row, size_t x, const CGFloat *decode, const CGFloat *masking, uint8_t out[4]) {
  double raw[5], v[5] = {0}, unused, a = f->isReal ? inside(component(f, row, x, f->colors, &unused)) : 1;
  if (!f->colors) {
    out[0] = out[1] = out[2] = 0, out[3] = byte(a);
    return;
  }
  bool isMasked = masking;
  for (int k = 0; k < f->colors; k++) {
    v[k] = component(f, row, x, k, &raw[k]);
    if (masking) isMasked = isMasked && raw[k] >= masking[2 * k] && raw[k] <= masking[2 * k + 1];
  }
  if (isMasked) {
    memset(out, 0, 4);
    return;
  }
  CGFloat c[5], rgba[4];
  if (f->indexed) {  // 9.6.3 of the format of PDF, whose spaces these are: decoded, the sample is still an index
    double i = decode ? decode[0] + v[0] * (decode[1] - decode[0]) : raw[0];
    size_t at = i > 0 ? (size_t)fmin(i + 0.5, (double)f->space->last) : 0;
    for (int k = 0; k < 3; k++) rgba[k] = f->table[at][k];
  } else {
    for (int k = 0; k < f->colors; k++) {
      c[k] = f->premultiplied ? (a > 0 ? v[k] / a : 0) : v[k];
      if (decode) c[k] = decode[2 * k] + c[k] * (decode[2 * k + 1] - decode[2 * k]);
    }
    c[f->colors] = 1;
    ApxCGColorSpaceToSRGB(f->space, c, rgba);
  }
  for (int k = 0; k < 3; k++) out[2 - k] = byte(rgba[k] * a);
  out[3] = byte(a);
}

static void put(const ApxPixels *f, uint8_t *row, size_t x, int k, double v) {
  int n = f->width[k];
  uint32_t w;
  if (f->isFloat) {
    float all = (float)v;
    __fp16 half = (__fp16)v;
    uint16_t small;
    if (n == 32) memcpy(&w, &all, 4); else memcpy(&small, &half, 2), w = small;
  } else {
    w = (uint32_t)(inside(v) * (double)(((uint64_t)1 << n) - 1) + 0.5);
  }
  size_t at = x * (size_t)f->bpp + (size_t)f->at[k];
  for (int i = 0; i < n; i++, at++) {
    uint8_t *to = &row[(at / 8) ^ (size_t)f->turn], bit = (uint8_t)(0x80 >> (at & 7));
    *to = (uint8_t)(w >> (n - 1 - i) & 1 ? *to | bit : *to & ~bit);
  }
}
void ApxPixelFromCairo(const ApxPixels *f, uint8_t *row, size_t x, const uint8_t in[4]) {
  // What is there already says more than 8 bits do: it stays where nothing was drawn.
  uint8_t was[4];
  ApxPixelToCairo(f, row, x, NULL, NULL, was);
  if (!memcmp(was, in, 3) && (!f->isReal || was[3] == in[3])) return;
  double a = f->isReal ? in[3] / 255.0 : 1;
  CGFloat c[4] = {a > 0 ? inside(in[2] / 255.0 / a) : 0, a > 0 ? inside(in[1] / 255.0 / a) : 0, a > 0 ? inside(in[0] / 255.0 / a) : 0, 1}, own[5];
  ApxCGColorSpaceFromSRGB(f->space, c, own);
  for (int k = 0; k < f->colors; k++) put(f, row, x, k, own[k] * (f->premultiplied ? a : 1));
  if (f->has) put(f, row, x, f->colors, a);
}
