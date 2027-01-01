// ios_encoder.h for non-Apple builds: baseline JPEG, PNG and the BGRA downscale with only libc, libm and zlib.
// There is no video encoder here, so apksim_h264_available() is false and ios_protocol.c answers every codec list
// with `jpeg`. The Apple counterpart is ios_encoder.m; a runner links one of the two (this one with -lz -lm).
#ifndef __APPLE__

#include "ios_encoder.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <zlib.h>

void apksim_buf_free(ApksimBuf *buf) {
  if (!buf) return;
  free(buf->data);
  buf->data = NULL;
  buf->len = 0;
}

// ---- H.264: none ----

bool apksim_h264_available(void) {
  return false;
}

ApksimH264Encoder *apksim_h264_open(int width, int height, int bitrate_kbps) {
  (void)width;
  (void)height;
  (void)bitrate_kbps;
  return NULL;
}

int apksim_h264_width(const ApksimH264Encoder *enc) {
  (void)enc;
  return 0;
}

int apksim_h264_height(const ApksimH264Encoder *enc) {
  (void)enc;
  return 0;
}

bool apksim_h264_set_bitrate(ApksimH264Encoder *enc, int bitrate_kbps) {
  (void)enc;
  (void)bitrate_kbps;
  return false;
}

bool apksim_h264_encode(ApksimH264Encoder *enc,
                        const uint8_t *pixels,
                        int stride,
                        bool bgra,
                        int64_t pts_micros,
                        bool force_keyframe,
                        ApksimBuf *out_buf) {
  (void)enc;
  (void)pixels;
  (void)stride;
  (void)bgra;
  (void)pts_micros;
  (void)force_keyframe;
  if (out_buf) {
    out_buf->data = NULL;
    out_buf->len = 0;
  }
  return false;
}

void apksim_h264_close(ApksimH264Encoder *enc) {
  (void)enc;
}

// ---- Growing output buffer ----

typedef struct {
  uint8_t *data;
  size_t len;
  size_t cap;
  bool failed;  // out of memory: later writes are dropped and the encode reports failure
} Out;

static bool out_reserve(Out *o, size_t extra) {
  if (o->failed) return false;
  if (o->cap - o->len >= extra) return true;
  size_t cap = o->cap ? o->cap : 4096;
  while (cap - o->len < extra) {
    if (cap > SIZE_MAX / 2) {
      o->failed = true;
      return false;
    }
    cap *= 2;
  }
  uint8_t *grown = (uint8_t *)realloc(o->data, cap);
  if (!grown) {
    o->failed = true;
    return false;
  }
  o->data = grown;
  o->cap = cap;
  return true;
}

static void out_bytes(Out *o, const void *p, size_t n) {
  if (!out_reserve(o, n)) return;
  memcpy(o->data + o->len, p, n);
  o->len += n;
}

static void out_u8(Out *o, int v) {
  uint8_t b = (uint8_t)v;
  out_bytes(o, &b, 1);
}

static void out_be16(Out *o, int v) {
  uint8_t b[2] = {(uint8_t)(v >> 8), (uint8_t)v};
  out_bytes(o, b, 2);
}

static void put_be32(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)(v >> 24);
  p[1] = (uint8_t)(v >> 16);
  p[2] = (uint8_t)(v >> 8);
  p[3] = (uint8_t)v;
}

static bool out_finish(Out *o, ApksimBuf *out_buf) {
  if (o->failed || o->len == 0) {
    free(o->data);
    return false;
  }
  uint8_t *fit = (uint8_t *)realloc(o->data, o->len);
  out_buf->data = fit ? fit : o->data;
  out_buf->len = o->len;
  return true;
}

static bool valid_image(const uint8_t *pixels, int width, int height, int stride) {
  return pixels && width > 0 && height > 0 && width <= INT_MAX / 4 && stride >= width * 4;
}

// ---- JPEG: baseline, 4:2:0, the standard tables of ITU-T T.81 Annex K ----

static const uint8_t kZigzag[64] = {
    0,  1,  8,  16, 9,  2,  3,  10, 17, 24, 32, 25, 18, 11, 4,  5,  12, 19, 26, 33, 40, 48,
    41, 34, 27, 20, 13, 6,  7,  14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23,
    30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63};

static const uint8_t kQuantLuma[64] = {
    16, 11, 10, 16, 24,  40,  51,  61,  12, 12, 14, 19, 26,  58,  60,  55,
    14, 13, 16, 24, 40,  57,  69,  56,  14, 17, 22, 29, 51,  87,  80,  62,
    18, 22, 37, 56, 68,  109, 103, 77,  24, 35, 55, 64, 81,  104, 113, 92,
    49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99};

static const uint8_t kQuantChroma[64] = {
    17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99,
    24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99};

// Per table: how many codes there are of each length 1..16, then the symbols in code order.
static const uint8_t kDcLumaBits[16] = {0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0};
static const uint8_t kDcChromaBits[16] = {0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0};
static const uint8_t kDcSymbols[12] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11};
static const uint8_t kAcLumaBits[16] = {0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d};
static const uint8_t kAcLumaSymbols[162] = {
    0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71,
    0x14, 0x32, 0x81, 0x91, 0xa1, 0x08, 0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72,
    0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x34, 0x35, 0x36, 0x37,
    0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
    0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x83,
    0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3,
    0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3,
    0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2,
    0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa};
static const uint8_t kAcChromaBits[16] = {0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77};
static const uint8_t kAcChromaSymbols[162] = {
    0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13, 0x22,
    0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1,
    0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x35, 0x36,
    0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
    0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a,
    0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a,
    0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba,
    0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda,
    0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa};

typedef struct {
  uint16_t code[256];
  uint8_t bits[256];
} Huff;

static void huff_build(Huff *t, const uint8_t bits[16], const uint8_t *symbols) {
  memset(t, 0, sizeof(*t));
  int code = 0, k = 0;
  for (int len = 1; len <= 16; len++, code <<= 1) {
    for (int i = 0; i < bits[len - 1]; i++, k++, code++) {
      t->code[symbols[k]] = (uint16_t)code;
      t->bits[symbols[k]] = (uint8_t)len;
    }
  }
}

typedef struct {
  uint8_t *p;    // where the next byte goes: the caller has reserved the room
  uint64_t acc;  // the low `n` bits are pending
  int n;
} Bits;

static inline void bits_put(Bits *b, uint32_t v, int count) {
  b->acc = (b->acc << count) | v;
  b->n += count;
  while (b->n >= 8) {
    uint8_t byte = (uint8_t)(b->acc >> (b->n - 8));
    *b->p++ = byte;
    if (byte == 0xff) *b->p++ = 0;  // a marker otherwise
    b->n -= 8;
  }
}

// The Arai-Agui-Nakajima DCT over the 8 columns of d, whose outputs come scaled by kAan (undone by the quantizer).
static inline void dct_columns(float d[64]) {
  for (int i = 0; i < 8; i++) {
    float *c = d + i;
    float t0 = c[0] + c[56], t7 = c[0] - c[56];
    float t1 = c[8] + c[48], t6 = c[8] - c[48];
    float t2 = c[16] + c[40], t5 = c[16] - c[40];
    float t3 = c[24] + c[32], t4 = c[24] - c[32];

    float e0 = t0 + t3, e3 = t0 - t3, e1 = t1 + t2, e2 = t1 - t2;
    float z1 = (e2 + e3) * 0.707106781f;
    c[0] = e0 + e1;
    c[32] = e0 - e1;
    c[16] = e3 + z1;
    c[48] = e3 - z1;

    float o0 = t4 + t5, o1 = t5 + t6, o2 = t6 + t7;
    float z5 = (o0 - o2) * 0.382683433f;
    float z2 = 0.541196100f * o0 + z5;
    float z4 = 1.306562965f * o2 + z5;
    float z3 = o1 * 0.707106781f;
    float z11 = t7 + z3, z13 = t7 - z3;
    c[40] = z13 + z2;
    c[24] = z13 - z2;
    c[8] = z11 + z4;
    c[56] = z11 - z4;
  }
}

static const float kAan[8] = {1.0f, 1.387039845f, 1.306562965f, 1.175875602f, 1.0f, 0.785694958f, 0.541196100f, 0.275899379f};

typedef struct {
  uint8_t q[64];     // as written in DQT, natural order
  float scale[64];   // transposed: what a DCT output (left transposed by encode_block) is multiplied by
} Quant;

static void quant_build(Quant *t, const uint8_t base[64], int quality) {
  int pct = quality < 50 ? 5000 / quality : 200 - quality * 2;
  for (int i = 0; i < 64; i++) {
    int v = (base[i] * pct + 50) / 100;
    if (v < 1) v = 1;
    if (v > 255) v = 255;
    t->q[i] = (uint8_t)v;
    int row = i >> 3, col = i & 7;
    t->scale[col * 8 + row] = 1.0f / ((float)v * kAan[row] * kAan[col] * 8.0f);
  }
}

static inline int magnitude_bits(int v) {
  return v ? 32 - __builtin_clz((unsigned)(v < 0 ? -v : v)) : 0;
}

// Encodes one 8x8 block of level-shifted samples: at most 64 codes of 26 bits, each byte possibly stuffed (416 bytes).
static void encode_block(Bits *b, float d[64], const Quant *q, const Huff *dc, const Huff *ac, int *last_dc) {
  dct_columns(d);
  float t[64];
  for (int y = 0; y < 8; y++) {
    for (int x = 0; x < 8; x++) t[x * 8 + y] = d[y * 8 + x];
  }
  dct_columns(t);

  int16_t v[64];  // transposed
  for (int i = 0; i < 64; i++) v[i] = (int16_t)((int)(t[i] * q->scale[i] + 16384.5f) - 16384);  // rounds to nearest

  int diff = v[0] - *last_dc;
  *last_dc = v[0];
  int size = magnitude_bits(diff);
  bits_put(b, dc->code[size], dc->bits[size]);
  if (size) bits_put(b, (uint32_t)(diff < 0 ? diff - 1 : diff) & ((1u << size) - 1u), size);

  int run = 0;
  for (int k = 1; k < 64; k++) {
    int z = kZigzag[k];
    int c = v[(z & 7) * 8 + (z >> 3)];
    if (c == 0) {
      run++;
      continue;
    }
    for (; run > 15; run -= 16) bits_put(b, ac->code[0xf0], ac->bits[0xf0]);
    size = magnitude_bits(c);
    int sym = run << 4 | size;
    bits_put(b, ac->code[sym], ac->bits[sym]);
    bits_put(b, (uint32_t)(c < 0 ? c - 1 : c) & ((1u << size) - 1u), size);
    run = 0;
  }
  if (run) bits_put(b, ac->code[0], ac->bits[0]);
}

static void write_dht(Out *o, int id, const uint8_t bits[16], const uint8_t *symbols, int count) {
  out_u8(o, id);
  out_bytes(o, bits, 16);
  out_bytes(o, symbols, (size_t)count);
}

static void write_jpeg_header(Out *o, int width, int height, const Quant *luma, const Quant *chroma) {
  static const uint8_t kStart[] = {0xff, 0xd8, 0xff, 0xe0, 0, 16, 'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0};
  out_bytes(o, kStart, sizeof(kStart));
  out_be16(o, 0xffdb);
  out_be16(o, 2 + 2 * 65);
  const Quant *tables[2] = {luma, chroma};
  for (int t = 0; t < 2; t++) {
    out_u8(o, t);
    for (int k = 0; k < 64; k++) out_u8(o, tables[t]->q[kZigzag[k]]);
  }
  out_be16(o, 0xffc0);  // SOF0
  out_be16(o, 17);
  out_u8(o, 8);
  out_be16(o, height);
  out_be16(o, width);
  static const uint8_t kComponents[] = {3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1};
  out_bytes(o, kComponents, sizeof(kComponents));
  out_be16(o, 0xffc4);
  out_be16(o, 2 + 4 * 17 + 2 * 12 + 2 * 162);
  write_dht(o, 0x00, kDcLumaBits, kDcSymbols, 12);
  write_dht(o, 0x10, kAcLumaBits, kAcLumaSymbols, 162);
  write_dht(o, 0x01, kDcChromaBits, kDcSymbols, 12);
  write_dht(o, 0x11, kAcChromaBits, kAcChromaSymbols, 162);
  static const uint8_t kScan[] = {0xff, 0xda, 0, 12, 3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0};
  out_bytes(o, kScan, sizeof(kScan));
}

// The 16x16 pixels at (x0, y0), the last row and column repeated past the edges, as four luma blocks and, each the mean
// of 2x2 pixels, one Cb and one Cr block (JFIF's full-range BT.601), all shifted by -128.
static void load_mcu(const uint8_t *pixels, int width, int height, int stride, bool bgra, int x0, int y0,
                     float luma[4][64], float cb[64], float cr[64]) {
  const int ri = bgra ? 2 : 0, bi = bgra ? 0 : 2;
  float r[256], g[256], b[256];
  int cols = width - x0 < 16 ? width - x0 : 16;
  for (int y = 0; y < 16; y++) {
    int sy = y0 + y < height ? y0 + y : height - 1;
    const uint8_t *s = pixels + (size_t)sy * (size_t)stride + (size_t)x0 * 4u;
    float *rr = r + y * 16, *gg = g + y * 16, *bb = b + y * 16;
    for (int x = 0; x < cols; x++, s += 4) {
      rr[x] = s[ri];
      gg[x] = s[1];
      bb[x] = s[bi];
    }
    for (int x = cols; x < 16; x++) {
      rr[x] = rr[cols - 1];
      gg[x] = gg[cols - 1];
      bb[x] = bb[cols - 1];
    }
  }
  for (int y = 0; y < 16; y++) {
    float *l = luma[(y >> 3) * 2] + (y & 7) * 8, *l2 = luma[(y >> 3) * 2 + 1] + (y & 7) * 8;
    const float *rr = r + y * 16, *gg = g + y * 16, *bb = b + y * 16;
    for (int x = 0; x < 8; x++) l[x] = 0.299f * rr[x] + 0.587f * gg[x] + 0.114f * bb[x] - 128.0f;
    for (int x = 0; x < 8; x++) l2[x] = 0.299f * rr[x + 8] + 0.587f * gg[x + 8] + 0.114f * bb[x + 8] - 128.0f;
  }
  for (int y = 0; y < 8; y++) {
    for (int x = 0; x < 8; x++) {
      int i = y * 32 + x * 2;
      float rs = r[i] + r[i + 1] + r[i + 16] + r[i + 17];
      float gs = g[i] + g[i + 1] + g[i + 16] + g[i + 17];
      float bs = b[i] + b[i + 1] + b[i + 16] + b[i + 17];
      cb[y * 8 + x] = (-0.168735892f * rs - 0.331264108f * gs + 0.5f * bs) * 0.25f;
      cr[y * 8 + x] = (0.5f * rs - 0.418687589f * gs - 0.081312411f * bs) * 0.25f;
    }
  }
}

bool apksim_encode_jpeg(const uint8_t *pixels,
                        int width,
                        int height,
                        int stride,
                        bool bgra,
                        int quality,
                        ApksimBuf *out_buf) {
  if (!out_buf) return false;
  out_buf->data = NULL;
  out_buf->len = 0;
  if (!valid_image(pixels, width, height, stride) || width > 65535 || height > 65535) return false;
  if (quality < 10) quality = 10;
  if (quality > 100) quality = 100;

  Quant ql, qc;
  quant_build(&ql, kQuantLuma, quality);
  quant_build(&qc, kQuantChroma, quality);
  Huff dcl, acl, dcc, acc;
  huff_build(&dcl, kDcLumaBits, kDcSymbols);
  huff_build(&acl, kAcLumaBits, kAcLumaSymbols);
  huff_build(&dcc, kDcChromaBits, kDcSymbols);
  huff_build(&acc, kAcChromaBits, kAcChromaSymbols);

  Out o = {NULL, 0, 0, false};
  out_reserve(&o, (size_t)width * (size_t)height / 4u + 1024u);
  write_jpeg_header(&o, width, height, &ql, &qc);

  Bits bits = {NULL, 0, 0};
  int last_y = 0, last_cb = 0, last_cr = 0;
  float luma[4][64], cb[64], cr[64];
  for (int y = 0; y < height; y += 16) {
    for (int x = 0; x < width; x += 16) {
      if (!out_reserve(&o, 6 * 416 + 16)) {
        free(o.data);
        return false;
      }
      load_mcu(pixels, width, height, stride, bgra, x, y, luma, cb, cr);
      bits.p = o.data + o.len;
      for (int i = 0; i < 4; i++) encode_block(&bits, luma[i], &ql, &dcl, &acl, &last_y);
      encode_block(&bits, cb, &qc, &dcc, &acc, &last_cb);
      encode_block(&bits, cr, &qc, &dcc, &acc, &last_cr);
      o.len = (size_t)(bits.p - o.data);
    }
  }
  if (!out_reserve(&o, 4)) {
    free(o.data);
    return false;
  }
  bits.p = o.data + o.len;
  if (bits.n) bits_put(&bits, (1u << (8 - bits.n)) - 1u, 8 - bits.n);  // pad with ones
  o.len = (size_t)(bits.p - o.data);
  out_be16(&o, 0xffd9);
  return out_finish(&o, out_buf);
}

// ---- PNG ----

static void png_chunk(Out *o, const char *type, const uint8_t *data, size_t len) {
  uint8_t head[8], tail[4];
  put_be32(head, (uint32_t)len);
  memcpy(head + 4, type, 4);
  uLong crc = crc32(0L, head + 4, 4);
  if (len) crc = crc32(crc, data, (uInt)len);
  put_be32(tail, (uint32_t)crc);
  out_bytes(o, head, 8);
  out_bytes(o, data, len);
  out_bytes(o, tail, 4);
}

// One row as PNG samples. The input's color is premultiplied by its alpha, as Core Graphics takes it in ios_encoder.m;
// PNG's is not.
static void png_row(uint8_t *d, const uint8_t *s, int width, bool bgra, bool opaque) {
  const int ri = bgra ? 2 : 0, bi = bgra ? 0 : 2;
  if (opaque) {
    for (int x = 0; x < width; x++, s += 4, d += 3) {
      d[0] = s[ri];
      d[1] = s[1];
      d[2] = s[bi];
    }
    return;
  }
  for (int x = 0; x < width; x++, s += 4, d += 4) {
    unsigned a = s[3];
    for (int c = 0; c < 3; c++) {
      unsigned v = s[c == 0 ? ri : (c == 1 ? 1 : bi)];
      if (a > 0 && a < 255) v = (v * 255u + a / 2u) / a;
      d[c] = (uint8_t)(a == 0 ? 0 : (v > 255u ? 255u : v));
    }
    d[3] = (uint8_t)a;
  }
}

// Filters a row into out[1..n] with Up or Sub, whichever has the smaller sum of absolute differences, and tags it.
static void png_filter(uint8_t *out, const uint8_t *row, const uint8_t *above, size_t n, size_t bpp) {
  unsigned long up = 0, sub = 0;
  for (size_t i = 0; i < n; i++) up += (unsigned long)abs((int8_t)(uint8_t)(row[i] - above[i]));
  for (size_t i = bpp; i < n; i++) sub += (unsigned long)abs((int8_t)(uint8_t)(row[i] - row[i - bpp]));
  if (up <= sub) {
    out[0] = 2;
    for (size_t i = 0; i < n; i++) out[1 + i] = (uint8_t)(row[i] - above[i]);
  } else {
    out[0] = 1;
    memcpy(out + 1, row, bpp);
    for (size_t i = bpp; i < n; i++) out[1 + i] = (uint8_t)(row[i] - row[i - bpp]);
  }
}

bool apksim_encode_png(const uint8_t *pixels,
                       int width,
                       int height,
                       int stride,
                       bool bgra,
                       bool opaque,
                       int prefix_byte,
                       ApksimBuf *out_buf) {
  if (!out_buf) return false;
  out_buf->data = NULL;
  out_buf->len = 0;
  if (!valid_image(pixels, width, height, stride)) return false;

  const size_t bpp = opaque ? 3 : 4;
  const size_t n = (size_t)width * bpp;
  uint8_t *rows = (uint8_t *)calloc(3, n + 1);  // this row, the one above it (zeros at first), and the filtered one
  z_stream z;
  memset(&z, 0, sizeof(z));
  if (!rows || deflateInit2(&z, 3, Z_DEFLATED, 15, 9, Z_DEFAULT_STRATEGY) != Z_OK) {
    free(rows);
    return false;
  }
  uint8_t *row = rows, *above = rows + n + 1, *filtered = rows + 2 * (n + 1);

  Out o = {NULL, 0, 0, false};
  out_reserve(&o, n * (size_t)height / 16u + 4096u);
  if (prefix_byte >= 0) out_u8(&o, prefix_byte);
  static const uint8_t kSignature[8] = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'};
  out_bytes(&o, kSignature, sizeof(kSignature));
  uint8_t ihdr[13] = {0};
  put_be32(ihdr, (uint32_t)width);
  put_be32(ihdr + 4, (uint32_t)height);
  ihdr[8] = 8;
  ihdr[9] = opaque ? 2 : 6;
  png_chunk(&o, "IHDR", ihdr, sizeof(ihdr));

  uint8_t idat[8] = {0, 0, 0, 0, 'I', 'D', 'A', 'T'};
  size_t idat_at = o.len;
  out_bytes(&o, idat, 8);
  int rc = Z_OK;
  for (int y = 0; y < height && !o.failed && rc == Z_OK; y++) {
    png_row(row, pixels + (size_t)y * (size_t)stride, width, bgra, opaque);
    png_filter(filtered, row, above, n, bpp);
    uint8_t *swap = above;
    above = row;
    row = swap;
    z.next_in = filtered;
    z.avail_in = (uInt)(n + 1);
    bool last = y == height - 1;
    do {
      if (!out_reserve(&o, 4096)) break;
      size_t room = o.cap - o.len;
      z.next_out = o.data + o.len;
      z.avail_out = room > UINT_MAX ? UINT_MAX : (uInt)room;
      uInt before = z.avail_out;
      rc = deflate(&z, last ? Z_FINISH : Z_NO_FLUSH);
      o.len += before - z.avail_out;
    } while (rc == Z_OK && (last || z.avail_in > 0));
  }
  deflateEnd(&z);
  free(rows);

  size_t idat_len = o.failed ? 0 : o.len - idat_at - 8u;
  if (o.failed || rc != Z_STREAM_END || idat_len > INT32_MAX) {
    free(o.data);
    return false;
  }
  put_be32(o.data + idat_at, (uint32_t)idat_len);
  uint8_t crc[4];
  put_be32(crc, (uint32_t)crc32(0L, o.data + idat_at + 4, (uInt)idat_len + 4u));
  out_bytes(&o, crc, 4);
  png_chunk(&o, "IEND", ihdr, 0);
  return out_finish(&o, out_buf);
}

bool apksim_write_png_file(const char *path,
                           const uint8_t *pixels,
                           int width,
                           int height,
                           int stride,
                           bool bgra,
                           bool opaque) {
  if (!path || !*path) return false;
  ApksimBuf png = {NULL, 0};
  if (!apksim_encode_png(pixels, width, height, stride, bgra, opaque, -1, &png)) return false;

  static _Atomic unsigned long g_png_seq = 0;
  char tmp_path[PATH_MAX];
  int n = snprintf(tmp_path, sizeof(tmp_path), "%s.tmp.%ld.%lu", path, (long)getpid(), atomic_fetch_add(&g_png_seq, 1) + 1);
  int fd = n > 0 && (size_t)n < sizeof(tmp_path) ? open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644) : -1;
  if (fd < 0) {
    apksim_buf_free(&png);
    return false;
  }
  size_t written = 0;
  while (written < png.len) {
    ssize_t w = write(fd, png.data + written, png.len - written);
    if (w < 0 && errno == EINTR) continue;
    if (w <= 0) break;
    written += (size_t)w;
  }
  bool ok = written == png.len;
  if (close(fd) != 0) ok = false;
  apksim_buf_free(&png);
  if (!ok || rename(tmp_path, path) != 0) {
    unlink(tmp_path);
    return false;
  }
  return true;
}

// ---- Downscale: the same arithmetic as ios_encoder.m and FrameStream.scaleBgra ----

void apksim_scale_bgra(const uint8_t *src,
                       int w,
                       int h,
                       uint8_t *dst,
                       int tw,
                       int th,
                       int k) {
  if (!src || !dst || w <= 0 || h <= 0 || tw <= 0 || th <= 0 || k < 2 || k > 16) return;
  if (tw * k > w || th * k > h) return;
  const size_t stride = (size_t)w * 4u;
  const uint32_t n = (uint32_t)(k * k);
  uint16_t sums[4];
  for (int y = 0; y < th; y++) {
    const uint8_t *row = src + (size_t)y * (size_t)k * stride;
    uint8_t *o = dst + (size_t)y * (size_t)tw * 4u;
    if (k == 2) {
      const uint8_t *a = row, *b = row + stride;
      for (int x = 0; x < tw; x++, a += 8, b += 8, o += 4) {
        for (int c = 0; c < 4; c++) o[c] = (uint8_t)((a[c] + a[c + 4] + b[c] + b[c + 4] + 2) >> 2);
      }
      continue;
    }
    for (int x = 0; x < tw; x++, o += 4) {
      const uint8_t *r = row + (size_t)x * (size_t)k * 4u;
      for (int c = 0; c < 4; c++) sums[c] = (uint16_t)(n / 2u);  // at most 16 * 16 * 255 + 128: fits
      for (int yy = 0; yy < k; yy++, r += stride) {
        for (int i = 0; i < k * 4; i += 4) {
          for (int c = 0; c < 4; c++) sums[c] = (uint16_t)(sums[c] + r[i + c]);
        }
      }
      for (int c = 0; c < 4; c++) o[c] = (uint8_t)(sums[c] / n);
    }
  }
}

#endif  // !__APPLE__
