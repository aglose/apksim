// H264Encoder.h: by clauses 7.3 (syntax), 8.3 and 8.4 (prediction), 8.5 (transform) and 9 (codes) of ITU-T H.264 (08/2021). What an encoder chooses
// is free there, and ours: a search in small steps around the usual guesses, and a quantizer that follows how many bits the last pictures took.
#include "H264Encoder.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint8_t bits; uint16_t code; } Code;
// Table 9-5: coeff_token by [the column for nC][trailing ones][coefficients], {bits, code}.
static const Code TOKEN[4][4][17] = {
    {{{1, 1}, {6, 5}, {8, 7}, {9, 7}, {10, 7}, {11, 7}, {13, 15}, {13, 11}, {13, 8}, {14, 15}, {14, 11}, {15, 15}, {15, 11}, {16, 15}, {16, 11}, {16, 7}, {16, 4}},
     {{0, 0}, {2, 1}, {6, 4}, {8, 6}, {9, 6}, {10, 6}, {11, 6}, {13, 14}, {13, 10}, {14, 14}, {14, 10}, {15, 14}, {15, 10}, {15, 1}, {16, 14}, {16, 10}, {16, 6}},
     {{0, 0}, {0, 0}, {3, 1}, {7, 5}, {8, 5}, {9, 5}, {10, 5}, {11, 5}, {13, 13}, {13, 9}, {14, 13}, {14, 9}, {15, 13}, {15, 9}, {16, 13}, {16, 9}, {16, 5}},
     {{0, 0}, {0, 0}, {0, 0}, {5, 3}, {6, 3}, {7, 4}, {8, 4}, {9, 4}, {10, 4}, {11, 4}, {13, 12}, {14, 12}, {14, 8}, {15, 12}, {15, 8}, {16, 12}, {16, 8}}},
    {{{2, 3}, {6, 11}, {6, 7}, {7, 7}, {8, 7}, {8, 4}, {9, 7}, {11, 15}, {11, 11}, {12, 15}, {12, 11}, {12, 8}, {13, 15}, {13, 11}, {13, 7}, {14, 9}, {14, 7}},
     {{0, 0}, {2, 2}, {5, 7}, {6, 10}, {6, 6}, {7, 6}, {8, 6}, {9, 6}, {11, 14}, {11, 10}, {12, 14}, {12, 10}, {13, 14}, {13, 10}, {14, 11}, {14, 8}, {14, 6}},
     {{0, 0}, {0, 0}, {3, 3}, {6, 9}, {6, 5}, {7, 5}, {8, 5}, {9, 5}, {11, 13}, {11, 9}, {12, 13}, {12, 9}, {13, 13}, {13, 9}, {13, 6}, {14, 10}, {14, 5}},
     {{0, 0}, {0, 0}, {0, 0}, {4, 5}, {4, 4}, {5, 6}, {6, 8}, {6, 4}, {7, 4}, {9, 4}, {11, 12}, {11, 8}, {12, 12}, {13, 12}, {13, 8}, {13, 1}, {14, 4}}},
    {{{4, 15}, {6, 15}, {6, 11}, {6, 8}, {7, 15}, {7, 11}, {7, 9}, {7, 8}, {8, 15}, {8, 11}, {9, 15}, {9, 11}, {9, 8}, {10, 13}, {10, 9}, {10, 5}, {10, 1}},
     {{0, 0}, {4, 14}, {5, 15}, {5, 12}, {5, 10}, {5, 8}, {6, 14}, {6, 10}, {7, 14}, {8, 14}, {8, 10}, {9, 14}, {9, 10}, {9, 7}, {10, 12}, {10, 8}, {10, 4}},
     {{0, 0}, {0, 0}, {4, 13}, {5, 14}, {5, 11}, {5, 9}, {6, 13}, {6, 9}, {7, 13}, {7, 10}, {8, 13}, {8, 9}, {9, 13}, {9, 9}, {10, 11}, {10, 7}, {10, 3}},
     {{0, 0}, {0, 0}, {0, 0}, {4, 12}, {4, 11}, {4, 10}, {4, 9}, {4, 8}, {5, 13}, {6, 12}, {7, 12}, {8, 12}, {8, 8}, {9, 12}, {10, 10}, {10, 6}, {10, 2}}},
    {{{2, 1}, {6, 7}, {6, 4}, {6, 3}, {6, 2}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}},
     {{0, 0}, {1, 1}, {6, 6}, {7, 3}, {8, 3}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}},
     {{0, 0}, {0, 0}, {3, 1}, {7, 2}, {8, 2}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}},
     {{0, 0}, {0, 0}, {0, 0}, {6, 5}, {7, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}}},
};
// Tables 9-7 and 9-8: total_zeros by [coefficients - 1][zeros].
static const Code ZEROS[15][16] = {
    {{1, 1}, {3, 3}, {3, 2}, {4, 3}, {4, 2}, {5, 3}, {5, 2}, {6, 3}, {6, 2}, {7, 3}, {7, 2}, {8, 3}, {8, 2}, {9, 3}, {9, 2}, {9, 1}},
    {{3, 7}, {3, 6}, {3, 5}, {3, 4}, {3, 3}, {4, 5}, {4, 4}, {4, 3}, {4, 2}, {5, 3}, {5, 2}, {6, 3}, {6, 2}, {6, 1}, {6, 0}},
    {{4, 5}, {3, 7}, {3, 6}, {3, 5}, {4, 4}, {4, 3}, {3, 4}, {3, 3}, {4, 2}, {5, 3}, {5, 2}, {6, 1}, {5, 1}, {6, 0}},
    {{5, 3}, {3, 7}, {4, 5}, {4, 4}, {3, 6}, {3, 5}, {3, 4}, {4, 3}, {3, 3}, {4, 2}, {5, 2}, {5, 1}, {5, 0}},
    {{4, 5}, {4, 4}, {4, 3}, {3, 7}, {3, 6}, {3, 5}, {3, 4}, {3, 3}, {4, 2}, {5, 1}, {4, 1}, {5, 0}},
    {{6, 1}, {5, 1}, {3, 7}, {3, 6}, {3, 5}, {3, 4}, {3, 3}, {3, 2}, {4, 1}, {3, 1}, {6, 0}},
    {{6, 1}, {5, 1}, {3, 5}, {3, 4}, {3, 3}, {2, 3}, {3, 2}, {4, 1}, {3, 1}, {6, 0}},
    {{6, 1}, {4, 1}, {5, 1}, {3, 3}, {2, 3}, {2, 2}, {3, 2}, {3, 1}, {6, 0}},
    {{6, 1}, {6, 0}, {4, 1}, {2, 3}, {2, 2}, {3, 1}, {2, 1}, {5, 1}},
    {{5, 1}, {5, 0}, {3, 1}, {2, 3}, {2, 2}, {2, 1}, {4, 1}},
    {{4, 0}, {4, 1}, {3, 1}, {3, 2}, {1, 1}, {3, 3}},
    {{4, 0}, {4, 1}, {2, 1}, {1, 1}, {3, 1}},
    {{3, 0}, {3, 1}, {1, 1}, {2, 1}},
    {{2, 0}, {2, 1}, {1, 1}},
    {{1, 0}, {1, 1}},
};
// Table 9-9 (a), for the DC of chroma, and table 9-10: run_before by [zeros left, at most 7, - 1][run].
static const Code CHROMA_ZEROS[3][4] = {{{1, 1}, {2, 1}, {3, 1}, {3, 0}}, {{1, 1}, {2, 1}, {2, 0}}, {{1, 1}, {1, 0}}};
static const Code RUN[7][15] = {
    {{1, 1}, {1, 0}},
    {{1, 1}, {2, 1}, {2, 0}},
    {{2, 3}, {2, 2}, {2, 1}, {2, 0}},
    {{2, 3}, {2, 2}, {2, 1}, {3, 1}, {3, 0}},
    {{2, 3}, {2, 2}, {3, 3}, {3, 2}, {3, 1}, {3, 0}},
    {{2, 3}, {3, 0}, {3, 1}, {3, 3}, {3, 2}, {3, 5}, {3, 4}},
    {{3, 7}, {3, 6}, {3, 5}, {3, 4}, {3, 3}, {3, 2}, {3, 1}, {4, 1}, {5, 1}, {6, 1}, {7, 1}, {8, 1}, {9, 1}, {10, 1}, {11, 1}},
};
// Table 9-4 (a): codeNum of a coded_block_pattern of a predicted macroblock.
static const uint8_t PATTERN[48] = {0, 2, 3, 7, 4, 8, 17, 13, 5, 18, 9, 14, 10, 15, 16, 11, 1, 32, 33, 36, 34, 37, 44, 40, 35, 45, 38, 41, 39, 42, 43, 19, 6, 24, 25, 20, 26, 21, 46, 28, 27, 47, 22, 29, 23, 30, 31, 12};

static const uint8_t ZIGZAG[16] = {0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15};  // figure 8-8, places as y * 4 + x
static const uint8_t SCALE[6][3] = {{10, 16, 13}, {11, 18, 14}, {13, 20, 16}, {14, 23, 18}, {16, 25, 20}, {18, 29, 23}};  // (8-315)
static const uint8_t CHROMA_QP[22] = {29, 30, 31, 32, 32, 33, 34, 34, 35, 35, 36, 36, 37, 37, 37, 38, 38, 38, 39, 39, 39, 39};  // table 8-15, from 30 on
enum { REACH = 64, LEAST_QP = 16, MOST_QP = 44 };

typedef struct { int x, y, intra; } Motion;  // in whole pixels
struct ApxH264 {
  int w, h, mw, mh, keys, matrix, level;  // mw, mh: in macroblocks
  double target;                          // bits a picture
  double qp, owed;
  int count, frame, idr;
  uint8_t *now[3], *was[3];               // what a decoder has of this picture and of the last one: Y, Cb, Cr
  uint8_t *in[3];                         // the picture that came, filled up to whole macroblocks
  uint8_t *used[3];                       // coefficients of each block of 4x4
  Motion *motion;
  uint8_t *bytes, *out;                   // before and after the bytes that keep start codes away
  size_t room, at;
  uint64_t hold;
  int held, full;
  int quant[52][3];
};

// ---- Bits ----
static void put(ApxH264 *e, int n, uint32_t v) {  // n up to 32
  if (!n) return;
  e->hold = e->hold << n | (n == 32 ? v : v & ((1u << n) - 1));
  e->held += n;
  while (e->held >= 8) {
    e->held -= 8;
    if (e->at < e->room) e->bytes[e->at++] = (uint8_t)(e->hold >> e->held);
    else e->full = 1;
  }
}
static void code(ApxH264 *e, Code c) { put(e, c.bits, c.code); }
static void ue(ApxH264 *e, uint32_t v) {  // 9.1
  int n = 0;
  while ((v + 1) >> (n + 1)) n++;
  put(e, n, 0);
  put(e, n + 1, v + 1);
}
static void se(ApxH264 *e, int v) { ue(e, v > 0 ? (uint32_t)v * 2 - 1 : (uint32_t)-v * 2); }
static void begin(ApxH264 *e, int header) {
  e->at = 0, e->held = 0, e->hold = 0;
  put(e, 8, (uint32_t)header);
}
// The end of a unit: a bit, up to a whole byte; and it goes to `to` with a 3 between two zeros and what is less than 4 (7.4.1).
static size_t finish(ApxH264 *e, uint8_t *to) {
  put(e, 1, 1);
  if (e->held) put(e, 8 - e->held, 0);
  size_t n = 0;
  int zeros = 0;
  for (size_t i = 0; i < e->at; i++) {
    if (zeros == 2 && e->bytes[i] < 4) to[n++] = 3, zeros = 0;
    zeros = e->bytes[i] ? 0 : zeros + 1;
    to[n++] = e->bytes[i];
  }
  return n;
}

// ---- What a decoder has to know first ----
static size_t sequence(ApxH264 *e, uint8_t *to) {  // 7.3.2.1.1
  begin(e, 0x67);
  put(e, 8, 66);
  put(e, 8, 0xc0);
  put(e, 8, (uint32_t)e->level);
  ue(e, 0);
  ue(e, 4);  // frame_num has 8 bits
  ue(e, 2);  // pictures are shown as they come
  ue(e, 1);
  put(e, 1, 0);
  ue(e, (uint32_t)e->mw - 1);
  ue(e, (uint32_t)e->mh - 1);
  put(e, 1, 1);
  put(e, 1, 1);
  int right = (e->mw * 16 - e->w) / 2, below = (e->mh * 16 - e->h) / 2;
  put(e, 1, right || below);
  if (right || below) ue(e, 0), ue(e, (uint32_t)right), ue(e, 0), ue(e, (uint32_t)below);
  put(e, 1, 1);  // E.1.1: only the colours
  put(e, 1, 0);
  put(e, 1, 0);
  put(e, 1, 1);
  put(e, 3, 5);
  put(e, 1, 0);
  put(e, 1, 1);
  put(e, 8, (uint32_t)e->matrix), put(e, 8, (uint32_t)e->matrix), put(e, 8, (uint32_t)e->matrix);
  put(e, 5, 0);  // no place of the colours, no times, no two models of a buffer, no order of fields
  put(e, 1, 0);  // no limits
  return finish(e, to);
}
static size_t picture(ApxH264 *e, uint8_t *to) {  // 7.3.2.2
  begin(e, 0x68);
  ue(e, 0), ue(e, 0);
  put(e, 2, 0);
  ue(e, 0);
  ue(e, 0), ue(e, 0);
  put(e, 3, 0);
  se(e, 0), se(e, 0), se(e, 0);
  put(e, 3, 4);  // a slice says whether edges are smoothed: ours never are
  return finish(e, to);
}
size_t ApxH264Config(const ApxH264 *e, uint8_t *to, size_t room) {  // ISO/IEC 14496-15, 5.3.3.1
  ApxH264 own = {.w = e->w, .h = e->h, .mw = e->mw, .mh = e->mh, .matrix = e->matrix, .level = e->level};
  uint8_t bytes[128], one[256];
  own.bytes = bytes, own.room = sizeof bytes;
  size_t n = 0;
  if (room < 160) return 0;
  size_t a = sequence(&own, one);
  const uint8_t head[] = {1, 66, 0xc0, (uint8_t)e->level, 0xff, 0xe1, (uint8_t)(a >> 8), (uint8_t)a};
  memcpy(to, head, sizeof head), n = sizeof head;
  memcpy(to + n, one, a), n += a;
  size_t b = picture(&own, one);
  to[n++] = 1, to[n++] = (uint8_t)(b >> 8), to[n++] = (uint8_t)b;
  memcpy(to + n, one, b);
  return n + b;
}

// ---- Coefficients: 9.2, the other way round ----
static int levels(ApxH264 *e, const int *c, int most, int column) {  // c: in the order of the scan; column of table 9-5, 3: that of chroma's DC, 4: six bits
  int value[16], run[16], n = 0, zeros = 0, ones = 0;
  for (int i = 0; i < most; i++) {
    if (!c[i]) {
      zeros++;
      continue;
    }
    value[n] = c[i], run[n++] = zeros;
    zeros = 0;
  }
  while (ones < 3 && ones < n && abs(value[n - 1 - ones]) == 1) ones++;
  if (column == 4) put(e, 6, n ? (uint32_t)((n - 1) << 2 | ones) : 3);
  else code(e, TOKEN[column][ones][n]);
  if (!n) return 0;
  for (int i = 0; i < ones; i++) put(e, 1, value[n - 1 - i] < 0);
  int suffix = n > 10 && ones < 3;
  for (int i = ones; i < n; i++) {
    int v = value[n - 1 - i], k = v > 0 ? 2 * v - 2 : -2 * v - 1;
    if (i == ones && ones < 3) k -= 2;
    if (!suffix && k < 14) put(e, k + 1, 1);
    else if (!suffix && k < 30) put(e, 15, 1), put(e, 4, (uint32_t)(k - 14));
    else if (suffix && k < 15 << suffix) put(e, (k >> suffix) + 1, 1), put(e, suffix, (uint32_t)k);
    else put(e, 16, 1), put(e, 12, (uint32_t)(k - (suffix ? 15 << suffix : 30)));
    if (!suffix) suffix = 1;
    if (abs(v) > 3 << (suffix - 1) && suffix < 6) suffix++;
  }
  int left = 0;
  for (int i = 0; i < n; i++) left += run[i];
  if (n < most) code(e, most == 4 ? CHROMA_ZEROS[n - 1][left] : ZEROS[n - 1][left]);
  for (int i = n - 1; i > 0 && left > 0; i--) {
    code(e, RUN[left > 6 ? 6 : left - 1][run[i]]);
    left -= run[i];
  }
  return n;
}
static int columnAt(const ApxH264 *e, int plane, int x, int y) {  // x, y: of a block of 4x4 in the picture
  int wide = plane ? e->mw * 2 : e->mw * 4;
  const uint8_t *u = e->used[plane] + y * wide + x;
  int n = x && y ? (u[-1] + u[-wide] + 1) >> 1 : x ? u[-1] : y ? u[-wide] : 0;
  return n < 2 ? 0 : n < 4 ? 1 : n < 8 ? 2 : 4;
}

// ---- Transform and quantizer ----
static int kindOf(int i) { return i & 1 ? (i & 4 ? 1 : 2) : i & 4 ? 2 : 0; }  // of a place: which of the three factors
static void forward(const uint8_t *in, int inRow, const uint8_t *guess, int guessRow, int *d) {
  for (int y = 0; y < 4; y++) {
    int a[4];
    for (int x = 0; x < 4; x++) a[x] = in[y * inRow + x] - guess[y * guessRow + x];
    int s = a[0] + a[3], t = a[1] + a[2], u = a[1] - a[2], v = a[0] - a[3];
    d[y * 4] = s + t, d[y * 4 + 1] = 2 * v + u, d[y * 4 + 2] = s - t, d[y * 4 + 3] = v - 2 * u;
  }
  for (int x = 0; x < 4; x++) {
    int s = d[x] + d[12 + x], t = d[4 + x] + d[8 + x], u = d[4 + x] - d[8 + x], v = d[x] - d[12 + x];
    d[x] = s + t, d[4 + x] = 2 * v + u, d[8 + x] = s - t, d[12 + x] = v - 2 * u;
  }
}
static int quantize(const ApxH264 *e, int v, int qp, int kind, int extra, int intra) {
  int bits = 15 + qp / 6 + extra, n = (int)(((int64_t)abs(v) * e->quant[qp][kind] + ((int64_t)1 << bits) / (intra ? 3 : 6)) >> bits);
  if (n > 2000) n = 2000;
  return v < 0 ? -n : n;
}
static int scaled(int c, int qp, int kind) {  // 8.5.12.1
  int k = c * SCALE[qp % 6][kind] * 16;
  return qp >= 24 ? k * (1 << (qp / 6 - 4)) : (k + (1 << (3 - qp / 6))) >> (4 - qp / 6);
}
static uint8_t clip(int v) { return v < 0 ? 0 : v > 255 ? 255 : (uint8_t)v; }
static void backward(int *d, const uint8_t *guess, int guessRow, uint8_t *to, int row) {  // 8.5.12.2
  for (int y = 0; y < 4; y++) {
    int *p = d + y * 4, a = p[0] + p[2], b = p[0] - p[2], c = (p[1] >> 1) - p[3], f = p[1] + (p[3] >> 1);
    p[0] = a + f, p[1] = b + c, p[2] = b - c, p[3] = a - f;
  }
  for (int x = 0; x < 4; x++) {
    int *p = d + x, a = p[0] + p[8], b = p[0] - p[8], c = (p[4] >> 1) - p[12], f = p[4] + (p[12] >> 1);
    int v[4] = {a + f, b + c, b - c, a - f};
    for (int y = 0; y < 4; y++) to[y * row + x] = clip(guess[y * guessRow + x] + ((v[y] + 32) >> 6));
  }
}
static void corners(int *d) {  // the transform of the 16 DCs, which is its own inverse but for the size
  for (int y = 0; y < 4; y++) {
    int *p = d + y * 4, a = p[0] + p[1], b = p[0] - p[1], c = p[2] + p[3], f = p[2] - p[3];
    p[0] = a + c, p[1] = a - c, p[2] = b - f, p[3] = b + f;
  }
  for (int x = 0; x < 4; x++) {
    int *p = d + x, a = p[0] + p[4], b = p[0] - p[4], c = p[8] + p[12], f = p[8] - p[12];
    p[0] = a + c, p[4] = a - c, p[8] = b - f, p[12] = b + f;
  }
}

// ---- Prediction ----
static int differs(const uint8_t *a, int aRow, const uint8_t *b, int bRow, int most) {
  int n = 0;
  for (int y = 0; y < 16 && n < most; y++, a += aRow, b += bRow)
    for (int x = 0; x < 16; x++) n += abs(a[x] - b[x]);
  return n;
}
static void flat(uint8_t *to, int row, int size, int v) {
  for (int y = 0; y < size; y++) memset(to + y * row, v, (size_t)size);
}
// 0 from above, 1 from the left: 0 when there is nothing there.
static int along(const uint8_t *now, int row, int size, int x, int y, int left, uint8_t *to) {
  if (left ? !x : !y) return 0;
  for (int i = 0; i < size; i++) {
    if (left) memset(to + i * size, now[i * row - 1], (size_t)size);
    else memcpy(to + i * size, now - row, (size_t)size);
  }
  return 1;
}
static void meanOfLuma(const uint8_t *now, int row, int x, int y, uint8_t *to) {  // 8.3.3.3
  int s = 0;
  for (int i = 0; i < 16; i++) s += (y ? now[i - row] : 0) + (x ? now[i * row - 1] : 0);
  flat(to, 16, 16, x && y ? (s + 16) >> 5 : x || y ? (s + 8) >> 4 : 128);
}
static void meanOfChroma(const uint8_t *now, int row, int x, int y, uint8_t *to) {  // 8.3.4.1 to 8.3.4.3
  for (int b = 0; b < 4; b++) {
    int bx = b & 1, by = b >> 1, above = 0, left = 0, v = 128;
    for (int i = 0; i < 4; i++) {
      if (y) above += now[bx * 4 + i - row];
      if (x) left += now[(by * 4 + i) * row - 1];
    }
    if (x && y && bx == by) v = (above + left + 4) >> 3;
    else if (y && (bx || !x || !by) && !(by && !bx && x)) v = (above + 2) >> 2;
    else if (x) v = (left + 2) >> 2;
    flat(to + by * 32 + bx * 4, 8, 4, v);
  }
}
static int inside(int v, int most) { return v < 0 ? 0 : v > most ? most : v; }
static void moved(const ApxH264 *e, int mx, int my, Motion m, uint8_t *luma, uint8_t *chroma) {  // 8.4.2.2; chroma NULL: only luma
  int w = e->mw * 16, h = e->mh * 16, x0 = mx * 16 + m.x, y0 = my * 16 + m.y;
  if (luma) {
    for (int y = 0; y < 16; y++) {
      const uint8_t *from = e->was[0] + inside(y0 + y, h - 1) * w;
      if (x0 >= 0 && x0 + 16 <= w) memcpy(luma + y * 16, from + x0, 16);
      else for (int x = 0; x < 16; x++) luma[y * 16 + x] = from[inside(x0 + x, w - 1)];
    }
  }
  if (!chroma) return;
  w /= 2, h /= 2, x0 = mx * 8 + (m.x >> 1), y0 = my * 8 + (m.y >> 1);
  int fx = (m.x & 1) * 4, fy = (m.y & 1) * 4;
  for (int p = 0; p < 2; p++)
    for (int y = 0; y < 8; y++) {
      const uint8_t *a = e->was[p + 1] + inside(y0 + y, h - 1) * w, *b = e->was[p + 1] + inside(y0 + y + 1, h - 1) * w;
      for (int x = 0; x < 8; x++) {
        int l = inside(x0 + x, w - 1), r = inside(x0 + x + 1, w - 1);
        chroma[p * 64 + y * 8 + x] = (uint8_t)(((8 - fx) * (8 - fy) * a[l] + fx * (8 - fy) * a[r] + (8 - fx) * fy * b[l] + fx * fy * b[r] + 32) >> 6);
      }
    }
}
static int middle(int a, int b, int c) { return a > b ? (b > c ? b : a > c ? c : a) : a > c ? a : b > c ? c : b; }
static Motion guessed(const ApxH264 *e, int mx, int my, int skip) {  // 8.4.1.3, and 8.4.1.1 for one that is left out
  const Motion *m = e->motion + my * e->mw + mx, none = {0, 0, 1};
  Motion a = mx ? m[-1] : none, b = my ? m[-e->mw] : none, c = my && mx + 1 < e->mw ? m[1 - e->mw] : my && mx ? m[-1 - e->mw] : none;
  if (skip && (!mx || !my || (!a.intra && !a.x && !a.y) || (!b.intra && !b.x && !b.y))) return (Motion){0, 0, 0};
  if (!my && mx) return (Motion){a.x, a.y, 0};
  int only = !a.intra + !b.intra + !c.intra;
  if (only == 1) return !a.intra ? a : !b.intra ? b : c;
  return (Motion){middle(a.x, b.x, c.x), middle(a.y, b.y, c.y), 0};
}
static Motion search(const ApxH264 *e, int mx, int my, Motion guess, int *cost) {
  const uint8_t *in = e->in[0] + my * 16 * e->mw * 16 + mx * 16;
  int w = e->mw * 16, h = e->mh * 16;
  uint8_t block[256];
  Motion best = {0, 0, 0}, first[5] = {{0, 0, 0}, guess, mx ? e->motion[my * e->mw + mx - 1] : guess, my ? e->motion[(my - 1) * e->mw + mx] : guess, guess};
  *cost = 1 << 30;
  Motion seen[2] = {{0, 0, 1}, {0, 0, 1}};
#define TRY(X, Y) do { \
    int x_ = (X), y_ = (Y), x0_ = mx * 16 + x_, y0_ = my * 16 + y_; \
    if (abs(x_) > REACH || abs(y_) > REACH) break; \
    const uint8_t *from_ = e->was[0] + (ptrdiff_t)y0_ * w + x0_; \
    int row_ = w, extra_ = (abs(x_ - guess.x) + abs(y_ - guess.y)) * 3; \
    if (x0_ < 0 || y0_ < 0 || x0_ + 16 > w || y0_ + 16 > h) moved(e, mx, my, (Motion){x_, y_, 0}, block, NULL), from_ = block, row_ = 16; \
    int c_ = differs(in, w, from_, row_, *cost) + extra_; \
    if (c_ < *cost) *cost = c_, best = (Motion){x_, y_, 0}; \
  } while (0)
  for (int i = 0; i < 4; i++) {
    if (first[i].intra || (i && first[i].x == seen[1].x && first[i].y == seen[1].y)) continue;
    TRY(first[i].x, first[i].y);
    seen[1] = first[i];
  }
  for (int step = 8; step && *cost > 256; step /= 2) {
    for (int round = 0; round < 8; round++) {
      Motion from = best;
      TRY(from.x - step, from.y);
      TRY(from.x + step, from.y);
      TRY(from.x, from.y - step);
      TRY(from.x, from.y + step);
      if (from.x == best.x && from.y == best.y) break;
    }
  }
#undef TRY
  return best;
}

// ---- A macroblock ----
static void macroblock(ApxH264 *e, int mx, int my, int qp, int key, int *skipped) {
  static const uint8_t bx[16] = {0, 1, 0, 1, 2, 3, 2, 3, 0, 1, 0, 1, 2, 3, 2, 3}, by[16] = {0, 0, 1, 1, 0, 0, 1, 1, 2, 2, 3, 3, 2, 2, 3, 3};  // figure 6-10
  int w = e->mw * 16, cw = w / 2, wide = e->mw * 4, half = e->mw * 2;
  uint8_t *now = e->now[0] + my * 16 * w + mx * 16;
  const uint8_t *in = e->in[0] + my * 16 * w + mx * 16;
  uint8_t luma[256], chroma[128], other[256];
  Motion *m = e->motion + my * e->mw + mx, guess = {0, 0, 0}, pass = {0, 0, 0}, best = {0, 0, 1};
  int cost = 1 << 30, intra = key, mode = 2, colour = 0;
  if (!key) {
    guess = guessed(e, mx, my, 0);
    pass = guessed(e, mx, my, 1);
    best = search(e, mx, my, guess, &cost);
    moved(e, mx, my, best, luma, chroma);
  }
  if (key || cost > 1500) {  // within the picture
    for (int i = 0; i < 3; i++) {
      if (i < 2) {
        if (!along(now, w, 16, mx, my, i, other)) continue;
      } else {
        meanOfLuma(now, w, mx, my, other);
      }
      int c = differs(in, w, other, 16, cost) + (key ? 0 : 200);
      if (c >= cost) continue;
      cost = c, intra = 1, mode = i;
      memcpy(luma, other, sizeof luma);
    }
  }
  const uint8_t *cin[2] = {e->in[1] + my * 8 * cw + mx * 8, e->in[2] + my * 8 * cw + mx * 8};
  uint8_t *cnow[2] = {e->now[1] + my * 8 * cw + mx * 8, e->now[2] + my * 8 * cw + mx * 8};
  if (intra) {
    int least = 1 << 30;
    static const uint8_t names[3] = {2, 1, 0};  // from above, from the left, the mean
    for (int i = 0; i < 3; i++) {
      uint8_t t[128];
      int c = 0;
      if (i < 2 && !(along(cnow[0], cw, 8, mx, my, i, t) && along(cnow[1], cw, 8, mx, my, i, t + 64))) continue;
      if (i == 2) meanOfChroma(cnow[0], cw, mx, my, t), meanOfChroma(cnow[1], cw, mx, my, t + 64);
      for (int p = 0; p < 2; p++)
        for (int k = 0; k < 64; k++) c += abs(cin[p][k / 8 * cw + k % 8] - t[p * 64 + k]);
      if (c >= least) continue;
      least = c, colour = names[i];
      memcpy(chroma, t, sizeof chroma);
    }
  }
  // Luma.
  int d[16][16], c[16][16], dc[16], dcs[16], pattern = 0;
  for (int b = 0; b < 16; b++) {
    int at = by[b] * 4 * w + bx[b] * 4, any = 0;
    forward(in + at, w, luma + by[b] * 64 + bx[b] * 4, 16, d[b]);
    if (intra) dc[by[b] * 4 + bx[b]] = d[b][0];
    for (int i = 0; i < 16; i++) {
      int p = ZIGZAG[i];
      c[b][i] = intra && !i ? 0 : quantize(e, d[b][p], qp, kindOf(p), 0, intra);
      any |= c[b][i];
    }
    if (any) pattern |= 1 << (b / 4);
  }
  if (intra) {
    corners(dc);
    for (int i = 0; i < 16; i++) {
      int v = dc[ZIGZAG[i]];
      dcs[i] = quantize(e, v >= 0 ? (v + 1) >> 1 : -((1 - v) >> 1), qp, 0, 1, 1);
    }
    if (pattern) pattern = 15;
  }
  // Chroma.
  int cqp = qp < 30 ? qp : CHROMA_QP[qp - 30], cd[8][16], cc[8][16], cdc[2][4], second = 0;
  for (int p = 0; p < 2; p++) {
    int v[4];
    for (int b = 0; b < 4; b++) {
      int x = (b & 1) * 4, y = (b >> 1) * 4;
      forward(cin[p] + y * cw + x, cw, chroma + p * 64 + y * 8 + x, 8, cd[p * 4 + b]);
      v[b] = cd[p * 4 + b][0];
      cc[p * 4 + b][0] = 0;
      for (int i = 1; i < 16; i++) {
        cc[p * 4 + b][i] = quantize(e, cd[p * 4 + b][ZIGZAG[i]], cqp, kindOf(ZIGZAG[i]), 0, intra);
        if (cc[p * 4 + b][i]) second = 2;
      }
    }
    int f[4] = {v[0] + v[1] + v[2] + v[3], v[0] - v[1] + v[2] - v[3], v[0] + v[1] - v[2] - v[3], v[0] - v[1] - v[2] + v[3]};
    for (int i = 0; i < 4; i++) {
      cdc[p][i] = quantize(e, f[i], cqp, 0, 1, intra);
      if (cdc[p][i] && !second) second = 1;
    }
  }
  pattern |= second << 4;

  *m = intra ? (Motion){0, 0, 1} : best;
  for (int y = 0; y < 4; y++) memset(e->used[0] + (my * 4 + y) * wide + mx * 4, 0, 4);
  for (int p = 1; p < 3; p++)
    for (int y = 0; y < 2; y++) memset(e->used[p] + (my * 2 + y) * half + mx * 2, 0, 2);
  if (!intra && !pattern && best.x == pass.x && best.y == pass.y) {
    ++*skipped;
  } else {
    if (!key) ue(e, (uint32_t)*skipped);
    *skipped = 0;
    if (intra) {
      ue(e, (uint32_t)((key ? 0 : 5) + 1 + mode + 4 * second + (pattern & 15 ? 12 : 0)));
      ue(e, (uint32_t)colour);
      se(e, 0);
    } else {
      ue(e, 0);
      se(e, (best.x - guess.x) * 4), se(e, (best.y - guess.y) * 4);
      ue(e, PATTERN[pattern]);
      if (pattern) se(e, 0);
    }
    if (intra) levels(e, dcs, 16, columnAt(e, 0, mx * 4, my * 4));
    for (int b = 0; b < 16; b++) {
      if (!(pattern >> (b / 4) & 1)) continue;
      int x = mx * 4 + bx[b], y = my * 4 + by[b], column = columnAt(e, 0, x, y);
      e->used[0][y * wide + x] = (uint8_t)(intra ? levels(e, c[b] + 1, 15, column) : levels(e, c[b], 16, column));
    }
    if (second)
      for (int p = 0; p < 2; p++) levels(e, cdc[p], 4, 3);
    for (int b = 0; b < 8 && second == 2; b++) {
      int x = mx * 2 + (b & 1), y = my * 2 + (b >> 1 & 1), p = b / 4 + 1;
      e->used[p][y * half + x] = (uint8_t)levels(e, cc[b] + 1, 15, columnAt(e, p, x, y));
    }
  }

  // What a decoder makes of it: 8.5.
  if (intra) {
    memset(dc, 0, sizeof dc);
    for (int i = 0; i < 16; i++) dc[ZIGZAG[i]] = dcs[i];
    corners(dc);
    int s = SCALE[qp % 6][0] * 16;
    for (int i = 0; i < 16; i++) dc[i] = qp >= 36 ? dc[i] * s * (1 << (qp / 6 - 6)) : (dc[i] * s + (1 << (5 - qp / 6))) >> (6 - qp / 6);
  }
  for (int b = 0; b < 16; b++) {
    int r[16];
    for (int i = 0; i < 16; i++) r[ZIGZAG[i]] = pattern >> (b / 4) & 1 ? scaled(c[b][i], qp, kindOf(ZIGZAG[i])) : 0;
    if (intra) r[0] = dc[by[b] * 4 + bx[b]];
    backward(r, luma + by[b] * 64 + bx[b] * 4, 16, now + by[b] * 4 * w + bx[b] * 4, w);
  }
  for (int p = 0; p < 2; p++) {
    const int *v = cdc[p];
    int f[4] = {v[0] + v[1] + v[2] + v[3], v[0] - v[1] + v[2] - v[3], v[0] + v[1] - v[2] - v[3], v[0] - v[1] - v[2] + v[3]};
    for (int b = 0; b < 4; b++) {
      int r[16], x = (b & 1) * 4, y = (b >> 1) * 4;
      for (int i = 0; i < 16; i++) r[ZIGZAG[i]] = second == 2 ? scaled(cc[p * 4 + b][i], cqp, kindOf(ZIGZAG[i])) : 0;
      r[0] = second ? (f[b] * SCALE[cqp % 6][0] * 16 * (1 << (cqp / 6))) >> 5 : 0;
      backward(r, chroma + p * 64 + y * 8 + x, 8, cnow[p] + y * cw + x, cw);
    }
  }
}

// ---- Pictures ----
void ApxH264Free(ApxH264 *e) {
  if (!e) return;
  for (int i = 0; i < 3; i++) free(e->now[i]), free(e->was[i]), free(e->in[i]), free(e->used[i]);
  free(e->motion), free(e->bytes), free(e->out), free(e);
}
ApxH264 *ApxH264New(const ApxH264Setup *s) {
  if (s->width < 2 || s->height < 2 || (s->width | s->height) & 1 || s->width > 4096 || s->height > 4096) return NULL;
  ApxH264 *e = calloc(1, sizeof *e);
  if (!e) return NULL;
  e->w = s->width, e->h = s->height;
  e->mw = (e->w + 15) / 16, e->mh = (e->h + 15) / 16;
  e->keys = s->keys > 0 ? s->keys : 60;
  e->matrix = s->matrix == 1 ? 1 : 6;
  size_t n = (size_t)e->mw * (size_t)e->mh;
  double rate = s->rate >= 1 && s->rate <= 240 ? s->rate : 30, pixels = (double)n * 256;
  // UNDOCUMENTED: how many bits it is when nobody says it.
  e->target = (s->bits >= 1000 ? s->bits : pixels * rate * 0.4) / rate;
  e->qp = fmin(fmax(27 - 6 * log2(e->target / pixels / 0.1), LEAST_QP), MOST_QP - 6);
  static const struct { int level, macroblocks, second; } LEVELS[] = {  // table A-1
      {10, 99, 1485}, {11, 396, 3000}, {12, 396, 6000}, {13, 396, 11880}, {21, 792, 19800}, {22, 1620, 20250}, {30, 1620, 40500}, {31, 3600, 108000},
      {32, 5120, 216000}, {40, 8192, 245760}, {42, 8704, 522240}, {50, 22080, 589824}, {51, 36864, 983040}, {52, 36864, 2073600}};
  int most = e->mw > e->mh ? e->mw : e->mh;
  for (size_t i = 0; i < sizeof LEVELS / sizeof *LEVELS; i++) {
    e->level = LEVELS[i].level;
    if (n <= (size_t)LEVELS[i].macroblocks && (double)n * rate <= LEVELS[i].second && most * most <= 8 * LEVELS[i].macroblocks) break;
  }
  for (int qp = 0; qp < 52; qp++) {  // the scale of the way back, and the size of the way there (8.5.12.2's matrix) make a picture of the same size
    const uint8_t *v = SCALE[qp % 6];
    e->quant[qp][0] = (int)lround(131072.0 / v[0]), e->quant[qp][1] = (int)lround(131072.0 * 16 / 25 / v[1]), e->quant[qp][2] = (int)lround(131072.0 * 4 / 5 / v[2]);
  }
  e->room = n * 1200 + 256;  // a macroblock is never larger, as the quantizer never is so fine
  int fine = 1;
  for (int i = 0; i < 3; i++) {
    size_t size = i ? n * 64 : n * 256;
    e->now[i] = calloc(1, size), e->was[i] = calloc(1, size), e->in[i] = calloc(1, size), e->used[i] = calloc(1, i ? n * 4 : n * 16);
    fine &= e->now[i] && e->was[i] && e->in[i] && e->used[i];
  }
  e->motion = calloc(n, sizeof *e->motion);
  e->bytes = malloc(e->room), e->out = malloc(e->room * 3 / 2 + 8);
  if (fine && e->motion && e->bytes && e->out) return e;
  ApxH264Free(e);
  return NULL;
}
static void take(ApxH264 *e, const uint8_t *luma, size_t row, const uint8_t *pairs, size_t pairRow) {
  int w = e->mw * 16, h = e->mh * 16;
  for (int y = 0; y < h; y++) {
    uint8_t *to = e->in[0] + y * w;
    if (y >= e->h) {
      memcpy(to, to - w, (size_t)w);
      continue;
    }
    memcpy(to, luma + (size_t)y * row, (size_t)e->w);
    memset(to + e->w, to[e->w - 1], (size_t)(w - e->w));
  }
  int cw = (e->w + 1) / 2, ch = (e->h + 1) / 2;
  w /= 2, h /= 2;
  for (int y = 0; y < h; y++) {
    const uint8_t *from = pairs + (size_t)(y < ch ? y : ch - 1) * pairRow;
    uint8_t *u = e->in[1] + y * w, *v = e->in[2] + y * w;
    for (int x = 0; x < w; x++) {
      int at = x < cw ? x : cw - 1;
      u[x] = from[at * 2], v[x] = from[at * 2 + 1];
    }
  }
}
const uint8_t *ApxH264Encode(ApxH264 *e, const uint8_t *luma, size_t row, const uint8_t *pairs, size_t pairRow, int key, size_t *size, int *isKey) {
  take(e, luma, row, pairs, pairRow);
  key = key || !e->count || e->count >= e->keys;
  if (key) e->count = 0, e->frame = 0, e->idr = !e->idr;
  int qp = (int)lround(e->qp);
  begin(e, key ? 0x65 : 0x61);  // 7.3.3
  ue(e, 0);
  ue(e, key ? 7 : 5);
  ue(e, 0);
  put(e, 8, (uint32_t)e->frame);
  if (key) ue(e, (uint32_t)e->idr);
  if (!key) put(e, 2, 0);
  put(e, key ? 2 : 1, 0);
  se(e, qp - 26);
  ue(e, 1);
  int skipped = 0;
  for (int y = 0; y < e->mh; y++)
    for (int x = 0; x < e->mw; x++) macroblock(e, x, y, qp, key, &skipped);
  if (skipped) ue(e, (uint32_t)skipped);
  size_t n = finish(e, e->out + 4);
  if (e->full) return NULL;
  for (int i = 0; i < 4; i++) e->out[i] = (uint8_t)(n >> (24 - i * 8));
  for (int i = 0; i < 3; i++) {
    uint8_t *t = e->now[i];
    e->now[i] = e->was[i], e->was[i] = t;
  }
  e->count++;
  e->frame = (e->frame + 1) & 255;
  // A key picture may be larger; what is too much or too little is made good over the next ones.
  double bits = (double)n * 8, wanted = e->target * (key ? 5 : 1);
  e->owed = fmin(fmax(e->owed + bits - e->target, -30 * e->target), 30 * e->target);
  double off = log2(fmax(bits, 8) / wanted) + e->owed / e->target / 10;
  e->qp = fmin(fmax(e->qp + fmin(fmax(off, -2), 2), LEAST_QP), MOST_QP);
  *size = n + 4, *isKey = key;
  return e->out;
}
