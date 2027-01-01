// Textures in blocks of 4 x 4 pixels as pixels that the processor reads: BC1 to BC7, and ETC2 with EAC.
// Chapters 18 to 22 of the Khronos Data Format Specification 1.4, whose names these are; its tables are at the end of each part.
// Every block of any bytes has a meaning, or the colour that the specification gives to one that has none; nothing is read outside of it.
#include <string.h>
#include "gpu.h"

static uint32_t take(const uint8_t *b, int *at, int n) {  // from the lowest bit of the first byte up
  uint32_t v = 0;
  for (int i = 0; i < n; i++, ++*at) v |= (uint32_t)(b[*at >> 3] >> (*at & 7) & 1) << i;
  return v;
}
static int clamp(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }

// ---- BC1, BC2, BC3 (18), BC4 and BC5 (19) ----
static void bc1(const uint8_t *b, bool four, uint8_t out[16][4]) {  // four: there are always four colours
  uint32_t c0 = b[0] | (uint32_t)b[1] << 8, c1 = b[2] | (uint32_t)b[3] << 8, codes = b[4] | (uint32_t)b[5] << 8 | (uint32_t)b[6] << 16 | (uint32_t)b[7] << 24;
  uint32_t part[2][3] = {{c0 >> 11, c0 >> 5 & 63, c0 & 31}, {c1 >> 11, c1 >> 5 & 63, c1 & 31}};
  uint8_t colors[4][4];
  four |= c0 > c1;
  for (int k = 0; k < 3; k++) {
    uint32_t most = k == 1 ? 63 : 31, a = part[0][k] * 255, z = part[1][k] * 255;
    colors[0][k] = (uint8_t)((a + most / 2) / most), colors[1][k] = (uint8_t)((z + most / 2) / most);
    colors[2][k] = (uint8_t)(four ? (2 * a + z + most * 3 / 2) / (most * 3) : (a + z + most) / (most * 2));
    colors[3][k] = (uint8_t)(four ? (a + 2 * z + most * 3 / 2) / (most * 3) : 0);
  }
  for (int i = 0; i < 4; i++) colors[i][3] = i == 3 && !four ? 0 : 255;
  for (int i = 0; i < 16; i++) memcpy(out[i], colors[codes >> 2 * i & 3], 4);
}
// One number for each pixel. As a fraction of `whole`: 65535, or 32767 with a sign.
static void bc4(const uint8_t *b, bool sign, int whole, int32_t out[16]) {
  int a = sign ? (int8_t)b[0] : b[0], z = sign ? (int8_t)b[1] : b[1], most = sign ? 127 : 255, at = 16, v[8];
  bool eight = a > z;
  if (a == -128) a = -127;
  if (z == -128) z = -127;
  v[0] = a * 35, v[1] = z * 35, v[6] = sign ? -most * 35 : 0, v[7] = most * 35;  // in parts of 5 x 7
  for (int i = 2; i < (eight ? 8 : 6); i++) v[i] = eight ? ((8 - i) * a + (i - 1) * z) * 5 : ((6 - i) * a + (i - 1) * z) * 7;
  for (int i = 0; i < 16; i++) {
    int64_t n = (int64_t)v[take(b, &at, 3)] * whole, d = most * 35;
    out[i] = (int32_t)((n + (n < 0 ? -d / 2 : d / 2)) / d);
  }
}

// ---- BC7 and BC6H (20) ----
// Which of two, and of three, parts a pixel is of: one bit for each and two, the first pixel lowest. Then the pixels whose index has a bit less.
static const uint16_t TWO[64] = {
    0xcccc, 0x8888, 0xeeee, 0xecc8, 0xc880, 0xfeec, 0xfec8, 0xec80, 0xc800, 0xffec, 0xfe80, 0xe800, 0xffe8, 0xff00, 0xfff0, 0xf000,
    0xf710, 0x008e, 0x7100, 0x08ce, 0x008c, 0x7310, 0x3100, 0x8cce, 0x088c, 0x3110, 0x6666, 0x366c, 0x17e8, 0x0ff0, 0x718e, 0x399c,
    0xaaaa, 0xf0f0, 0x5a5a, 0x33cc, 0x3c3c, 0x55aa, 0x9696, 0xa55a, 0x73ce, 0x13c8, 0x324c, 0x3bdc, 0x6996, 0xc33c, 0x9966, 0x0660,
    0x0272, 0x04e4, 0x4e40, 0x2720, 0xc936, 0x936c, 0x39c6, 0x639c, 0x9336, 0x9cc6, 0x817e, 0xe718, 0xccf0, 0x0fcc, 0x7744, 0xee22};
static const uint32_t THREE[64] = {
    0xaa685050, 0x6a5a5040, 0x5a5a4200, 0x5450a0a8, 0xa5a50000, 0xa0a05050, 0x5555a0a0, 0x5a5a5050, 0xaa550000, 0xaa555500, 0xaaaa5500,
    0x90909090, 0x94949494, 0xa4a4a4a4, 0xa9a59450, 0x2a0a4250, 0xa5945040, 0x0a425054, 0xa5a5a500, 0x55a0a0a0, 0xa8a85454, 0x6a6a4040,
    0xa4a45000, 0x1a1a0500, 0x0050a4a4, 0xaaa59090, 0x14696914, 0x69691400, 0xa08585a0, 0xaa821414, 0x50a4a450, 0x6a5a0200, 0xa9a58000,
    0x5090a0a8, 0xa8a09050, 0x24242424, 0x00aa5500, 0x24924924, 0x24499224, 0x50a50a50, 0x500aa550, 0xaaaa4444, 0x66660000, 0xa5a0a5a0,
    0x50a050a0, 0x69286928, 0x44aaaa44, 0x66666600, 0xaa444444, 0x54a854a8, 0x95809580, 0x96969600, 0xa85454a8, 0x80959580, 0xaa141414,
    0x96960000, 0xaaaa1414, 0xa05050a0, 0xa0a5a5a0, 0x96000000, 0x40804080, 0xa9a8a9a8, 0xaaaaaa44, 0x2a4a5254};
static const uint8_t ANCHOR[64] = {
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 2, 8, 2, 2, 8, 8, 15, 2, 8, 2, 2, 8, 8, 2, 2,
    15, 15, 6, 8, 2, 8, 15, 15, 2, 8, 2, 2, 2, 15, 15, 6, 6, 2, 6, 8, 15, 15, 2, 2, 15, 15, 15, 15, 15, 2, 2, 15};
static const uint8_t ANCHOR_B[64] = {
    3, 3, 15, 15, 8, 3, 15, 15, 8, 8, 6, 6, 6, 5, 3, 3, 3, 3, 8, 15, 3, 3, 6, 10, 5, 8, 8, 6, 8, 5, 15, 15,
    8, 15, 3, 5, 6, 10, 8, 15, 15, 3, 15, 5, 15, 15, 15, 15, 3, 15, 5, 5, 5, 8, 5, 10, 5, 10, 8, 13, 15, 12, 3, 3};
static const uint8_t ANCHOR_C[64] = {
    15, 8, 8, 3, 15, 15, 3, 8, 15, 15, 15, 15, 15, 15, 15, 8, 15, 8, 15, 3, 15, 8, 15, 8, 3, 15, 6, 10, 15, 15, 10, 8,
    15, 3, 15, 10, 10, 8, 9, 10, 6, 15, 8, 15, 3, 6, 6, 8, 15, 3, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 3, 15, 15, 8};
static const uint8_t WEIGHTS[3][16] = {{0, 21, 43, 64}, {0, 9, 18, 27, 37, 46, 55, 64}, {0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64}};
static int part_of(int parts, uint32_t set, int i) { return parts == 2 ? TWO[set] >> i & 1 : parts == 3 ? THREE[set] >> 2 * i & 3 : 0; }
static bool is_anchor(int parts, uint32_t set, int i) {
  return !i || (parts == 2 && i == ANCHOR[set]) || (parts == 3 && (i == ANCHOR_B[set] || i == ANCHOR_C[set]));
}
static int between(int a, int z, int bits, uint32_t index) { int w = WEIGHTS[bits - 2][index]; return ((64 - w) * a + w * z + 32) >> 6; }

static void bc7(const uint8_t *b, uint8_t out[16][4]) {
  static const struct { uint8_t parts, set, turn, choice, color, alpha, own, shared, index, second; } MODES[8] = {
    {3, 4, 0, 0, 4, 0, 1, 0, 3, 0}, {2, 6, 0, 0, 6, 0, 0, 1, 3, 0}, {3, 6, 0, 0, 5, 0, 0, 0, 2, 0}, {2, 6, 0, 0, 7, 0, 1, 0, 2, 0},
    {1, 0, 2, 1, 5, 6, 0, 0, 2, 3}, {1, 0, 2, 0, 7, 8, 0, 0, 2, 2}, {1, 0, 0, 0, 7, 7, 1, 0, 4, 0}, {2, 6, 0, 0, 5, 5, 1, 0, 2, 0}};
  int mode = 0, at;
  memset(out, 0, 64);
  while (mode < 8 && !(b[0] >> mode & 1)) mode++;
  if (mode == 8) return;
  typeof(*MODES) m = MODES[mode];
  at = mode + 1;
  uint32_t set = take(b, &at, m.set), turn = take(b, &at, m.turn), choice = take(b, &at, m.choice), low[6] = {0}, first[16], second[16];
  int e[6][4], ends = m.parts * 2;
  for (int k = 0; k < 4; k++) for (int i = 0; i < ends; i++) e[i][k] = (int)take(b, &at, k < 3 ? m.color : m.alpha);
  if (m.own) for (int i = 0; i < ends; i++) low[i] = take(b, &at, 1);
  if (m.shared) for (int i = 0; i < ends; i += 2) low[i] = low[i + 1] = take(b, &at, 1);
  for (int i = 0; i < ends; i++) for (int k = 0; k < 4; k++) {
    int n = k < 3 ? m.color : m.alpha;
    if (!n) { e[i][k] = 255; continue; }
    if (m.own || m.shared) e[i][k] = e[i][k] << 1 | (int)low[i], n++;
    e[i][k] = e[i][k] << (8 - n) | e[i][k] >> (2 * n - 8);
  }
  for (int i = 0; i < 16; i++) first[i] = take(b, &at, m.index - is_anchor(m.parts, set, i));
  for (int i = 0; m.second && i < 16; i++) second[i] = take(b, &at, m.second - !i);
  for (int i = 0; i < 16; i++) {
    int part = part_of(m.parts, set, i) * 2, n = m.index, an = n;
    uint32_t color = first[i], alpha = color;
    if (m.second) {
      if (choice) color = second[i], n = m.second; else alpha = second[i], an = m.second;
    }
    for (int k = 0; k < 4; k++) out[i][k] = (uint8_t)between(e[part][k], e[part + 1][k], k < 3 ? n : an, k < 3 ? color : alpha);
    if (turn) { uint8_t v = out[i][3]; out[i][3] = out[i][turn - 1], out[i][turn - 1] = v; }
  }
}

// The bits of a block's ends, after those of the mode: a component, an end, and the bits from and to, in hexadecimal; from the lower to the higher they are turned around.
static const struct { uint8_t mode; bool moved; uint8_t bits, delta[3]; const char *order; } HALVES[14] = {
    {0, true, 10, {5, 5, 5}, "g244b244b344r090g090b090r140g344g230g140b300g330b140b311b230r240b322r340b333"},
    {1, true, 7, {6, 6, 6}, "g255g344g355r060b300b311b244g060b255b322g244b060b333b355b344r150g230g150g330b150b230r250r350"},
    {2, true, 11, {5, 4, 4}, "r090g090b090r140r0aag230g130g0aab300g330b130b0aab311b230r240b322r340b333"},
    {6, true, 11, {4, 5, 4}, "r090g090b090r130r0aag344g230g140g0aag330b130b0aab311b230r230b300b322r330g244b333"},
    {10, true, 11, {4, 4, 5}, "r090g090b090r130r0aab244g230g130g0aab300g330b140b0aab230r230b311b322r330b344b333"},
    {14, true, 9, {5, 5, 5}, "r080b244g080g244b080b344r140g344g230g140b300g330b140b311b230r240b322r340b333"},
    {18, true, 8, {6, 5, 5}, "r070g344b244g070b322g244b070b333b344r150g230g140b300g330b140b311b230r250r350"},
    {22, true, 8, {5, 6, 5}, "r070b300b244g070g255g244b070g355b344r140g344g230g150g330b140b311b230r240b322r340b333"},
    {26, true, 8, {5, 5, 6}, "r070b311b244g070b255g244b070b355b344r140g344g230g140b300g330b150b230r240b322r340b333"},
    {30, false, 6, {6, 6, 6}, "r050g344b300b311b244g050g255b255b322g244b050g355b333b355b344r150g230g150g330b150b230r250r350"},
    {3, false, 10, {10, 10, 10}, "r090g090b090r190g190b190"},
    {7, true, 11, {9, 9, 9}, "r090g090b090r180r0aag180g0aab180b0aa"},
    {11, true, 12, {8, 8, 8}, "r090g090b090r170r0abg170g0abb170b0ab"},
    {15, true, 16, {4, 4, 4}, "r090g090b090r130r0afg130g0afb130b0af"}};
static int extended(int v, int bits) { return (int)((uint32_t)v << (32 - bits)) >> (32 - bits); }
static int widened(int x, int bits, bool sign) {
  if (!sign) return bits >= 15 || !x ? x : x == (1 << bits) - 1 ? 0xFFFF : ((x << 15) + 0x4000) >> (bits - 1);
  if (bits >= 16 || !x) return x;
  int v = x < 0 ? -x : x;
  v = v >= (1 << (bits - 1)) - 1 ? 0x7FFF : ((v << 15) + 0x4000) >> (bits - 1);
  return x < 0 ? -v : v;
}
static int digit(char c) { return c <= '9' ? c - '0' : c - 'a' + 10; }
static void bc6(const uint8_t *b, bool sign, uint16_t out[16][4]) {
  int mode = b[0] & 3, at = 2, e[4][3] = {{0}}, m = 0;
  if (mode > 1) mode = b[0] & 31, at = 5;
  while (m < 14 && HALVES[m].mode != mode) m++;
  for (int i = 0; i < 16; i++) out[i][0] = out[i][1] = out[i][2] = 0, out[i][3] = 0x3C00;
  if (m == 14) return;
  for (const char *p = HALVES[m].order; *p; p += 4) {
    int *v = &e[p[1] - '0'][p[0] == 'r' ? 0 : p[0] == 'g' ? 1 : 2], from = digit(p[2]), to = digit(p[3]);
    if (from >= to) *v |= (int)take(b, &at, from - to + 1) << to;
    else for (int i = to; i >= from; i--) *v |= (int)take(b, &at, 1) << i;
  }
  int parts = m < 10 ? 2 : 1, bits = HALVES[m].bits, n = parts == 2 ? 3 : 4;
  uint32_t set = parts == 2 ? take(b, &at, 5) : 0;
  for (int k = 0; k < 3; k++) {
    if (sign) e[0][k] = extended(e[0][k], bits);
    for (int i = 1; i < parts * 2; i++) {
      if (sign || HALVES[m].moved) e[i][k] = extended(e[i][k], HALVES[m].delta[k]);
      if (HALVES[m].moved) e[i][k] = (e[0][k] + e[i][k]) & ((1 << bits) - 1), e[i][k] = sign ? extended(e[i][k], bits) : e[i][k];
    }
    for (int i = 0; i < parts * 2; i++) e[i][k] = widened(e[i][k], bits, sign);
  }
  for (int i = 0; i < 16; i++) {
    uint32_t index = take(b, &at, n - is_anchor(parts, set, i));
    int part = part_of(parts, set, i) * 2;
    for (int k = 0; k < 3; k++) {
      int v = between(e[part][k], e[part + 1][k], n, index);
      out[i][k] = (uint16_t)(!sign ? (v * 31) >> 6 : v < 0 ? ((-v * 31) >> 5) | 0x8000 : (v * 31) >> 5);
    }
  }
}

// ---- ETC2 (21, 22) and EAC ----
static uint64_t word(const uint8_t *b) { uint64_t v = 0; for (int i = 0; i < 8; i++) v = v << 8 | b[i]; return v; }
#define BITS(hi, lo) ((int)(w >> (lo) & ((1u << ((hi) - (lo) + 1)) - 1)))
static int wide4(int v) { return v << 4 | v; }
static int wide5(int v) { return v << 3 | v >> 2; }
static int wide6(int v) { return v << 2 | v >> 4; }
static int wide7(int v) { return v << 1 | v >> 6; }
// clear: a format with a bit that says whether all of a block is opaque, where others have the one between two modes.
static void etc2(const uint8_t *b, bool clear, uint8_t out[16][4]) {
  static const uint8_t TABLES[8][2] = {{2, 8}, {5, 17}, {9, 29}, {13, 42}, {18, 60}, {24, 80}, {33, 106}, {47, 183}}, FAR[8] = {3, 6, 11, 16, 23, 32, 41, 64};
  uint64_t w = word(b);
  bool flag = w >> 33 & 1, holes = clear && !flag, flip = w >> 32 & 1;
  int base[2][3], paint[4][3];
  bool painted = false;
  if (!clear && !flag) {
    for (int k = 0; k < 3; k++) base[0][k] = wide4(BITS(63 - 8 * k, 60 - 8 * k)), base[1][k] = wide4(BITS(59 - 8 * k, 56 - 8 * k));
  } else {
    int sum[3];
    for (int k = 0; k < 3; k++) {
      int v = BITS(63 - 8 * k, 59 - 8 * k);
      sum[k] = v + extended(BITS(58 - 8 * k, 56 - 8 * k), 3);
      base[0][k] = wide5(v), base[1][k] = wide5(sum[k] & 31);
    }
    if (sum[0] < 0 || sum[0] > 31) {  // T
      int d = FAR[BITS(35, 34) << 1 | BITS(32, 32)];
      int one[3] = {wide4(BITS(60, 59) << 2 | BITS(57, 56)), wide4(BITS(55, 52)), wide4(BITS(51, 48))}, two[3] = {wide4(BITS(47, 44)), wide4(BITS(43, 40)), wide4(BITS(39, 36))};
      for (int k = 0; k < 3; k++) paint[0][k] = one[k], paint[1][k] = two[k] + d, paint[2][k] = two[k], paint[3][k] = two[k] - d;
      painted = true;
    } else if (sum[1] < 0 || sum[1] > 31) {  // H
      int one[3] = {BITS(62, 59), BITS(58, 56) << 1 | BITS(52, 52), BITS(51, 51) << 3 | BITS(49, 47)}, two[3] = {BITS(46, 43), BITS(42, 39), BITS(38, 35)};
      int least = (one[0] << 8 | one[1] << 4 | one[2]) >= (two[0] << 8 | two[1] << 4 | two[2]), d = FAR[BITS(34, 34) << 2 | BITS(32, 32) << 1 | least];
      for (int k = 0; k < 3; k++) paint[0][k] = wide4(one[k]) + d, paint[1][k] = wide4(one[k]) - d, paint[2][k] = wide4(two[k]) + d, paint[3][k] = wide4(two[k]) - d;
      painted = true;
    } else if (sum[2] < 0 || sum[2] > 31) {  // planar
      int o[3] = {wide6(BITS(62, 57)), wide7(BITS(56, 56) << 6 | BITS(54, 49)), wide6(BITS(48, 48) << 5 | BITS(44, 43) << 3 | BITS(41, 39))};
      int h[3] = {wide6(BITS(38, 34) << 1 | BITS(32, 32)), wide7(BITS(31, 25)), wide6(BITS(24, 19))}, v[3] = {wide6(BITS(18, 13)), wide7(BITS(12, 6)), wide6(BITS(5, 0))};
      for (int i = 0; i < 16; i++) {
        for (int k = 0; k < 3; k++) out[i][k] = (uint8_t)clamp(((i & 3) * (h[k] - o[k]) + (i >> 2) * (v[k] - o[k]) + 4 * o[k] + 2) >> 2, 0, 255);
        out[i][3] = 255;
      }
      return;
    }
  }
  for (int i = 0; i < 16; i++) {
    int x = i & 3, y = i >> 2, at = x * 4 + y, code = (int)(w >> (at + 16) & 1) << 1 | (int)(w >> at & 1);
    if (holes && code == 2) { memset(out[i], 0, 4); continue; }
    int part = (flip ? y : x) >> 1, table = part ? BITS(36, 34) : BITS(39, 37), add = TABLES[table][code & 1];
    if (holes && !code) add = 0;
    if (code & 2) add = -add;
    for (int k = 0; k < 3; k++) out[i][k] = (uint8_t)clamp(painted ? paint[code][k] : base[part][k] + add, 0, 255);
    out[i][3] = 255;
  }
}
static const int8_t EAC[16][8] = {
    {-3, -6, -9, -15, 2, 5, 8, 14}, {-3, -7, -10, -13, 2, 6, 9, 12}, {-2, -5, -8, -13, 1, 4, 7, 12}, {-2, -4, -6, -13, 1, 3, 5, 12},
    {-3, -6, -8, -12, 2, 5, 7, 11}, {-3, -7, -9, -11, 2, 6, 8, 10}, {-4, -7, -8, -11, 3, 6, 7, 10}, {-3, -5, -8, -11, 2, 4, 7, 10},
    {-2, -6, -8, -10, 1, 5, 7, 9}, {-2, -5, -8, -10, 1, 4, 7, 9}, {-2, -4, -8, -10, 1, 3, 7, 9}, {-2, -5, -7, -10, 1, 4, 6, 9},
    {-3, -4, -7, -10, 2, 3, 6, 9}, {-1, -2, -3, -10, 0, 1, 2, 9}, {-4, -6, -8, -9, 3, 5, 7, 8}, {-3, -5, -7, -9, 2, 4, 6, 8}};
static int eac_at(uint64_t w, int i) { return EAC[BITS(51, 48)][w >> (45 - 3 * ((i & 3) * 4 + (i >> 2))) & 7]; }
static void eac8(const uint8_t *b, uint8_t out[16][4]) {
  uint64_t w = word(b);
  for (int i = 0; i < 16; i++) out[i][3] = (uint8_t)clamp(BITS(63, 56) + eac_at(w, i) * BITS(55, 52), 0, 255);
}
static void eac11(const uint8_t *b, bool sign, int32_t out[16]) {  // as numbers of 16 bits
  uint64_t w = word(b);
  int base = sign ? (int8_t)b[0] : b[0], times = BITS(55, 52) ? BITS(55, 52) * 8 : 1;
  if (base == -128) base = -127;
  for (int i = 0; i < 16; i++) {
    int v = sign ? clamp(base * 8 + eac_at(w, i) * times, -1023, 1023) : clamp(base * 8 + 4 + eac_at(w, i) * times, 0, 2047), size = v < 0 ? -v : v;
    out[i] = !sign ? v << 5 | v >> 6 : v < 0 ? -(size << 5 | size >> 5) : size << 5 | size >> 5;
  }
}

int apxg_block_plain(int n) {
  switch (n) {
    case 130: case 132: case 134: case 152: case 178: case 180: case 182: return 70;
    case 131: case 133: case 135: case 153: case 179: case 181: case 183: return 71;
    case 140: case 170: return 20;
    case 141: case 172: return 22;
    case 142: case 174: return 60;
    case 143: case 176: return 62;
    case 150: case 151: return 115;
    default: return 0;
  }
}
static int block(int n, const uint8_t *b, uint8_t out[16][8]) {  // how many bytes a pixel has
  uint8_t c[16][4];
  uint16_t h[16][4];
  int32_t v[2][16];
  switch (n) {
    case 130: case 131: bc1(b, false, c); break;
    case 132: case 133:
      bc1(b + 8, true, c);
      for (int i = 0; i < 16; i++) c[i][3] = (uint8_t)((b[i >> 1] >> 4 * (i & 1) & 15) * 17);
      break;
    case 134: case 135:
      bc1(b + 8, true, c);
      bc4(b, false, 255, v[0]);
      for (int i = 0; i < 16; i++) c[i][3] = (uint8_t)v[0][i];
      break;
    case 152: case 153: bc7(b, c); break;
    case 178: case 179: etc2(b + 8, false, c), eac8(b, c); break;
    case 180: case 181: etc2(b, false, c); break;
    case 182: case 183: etc2(b, true, c); break;
    case 150: case 151:
      bc6(b, n == 150, h);
      memcpy(out, h, sizeof h);
      return 8;
    default: {
      bool eac = n >= 170, sign = n == 141 || n == 143 || n == 172 || n == 176;
      int parts = n == 142 || n == 143 || n == 174 || n == 176 ? 2 : 1;
      for (int k = 0; k < parts; k++) if (eac) eac11(b + 8 * k, sign, v[k]); else bc4(b + 8 * k, sign, sign ? 32767 : 65535, v[k]);
      for (int i = 0; i < 16; i++) for (int k = 0; k < parts; k++) { uint16_t s = (uint16_t)v[k][i]; memcpy(out[i] + 2 * k, &s, 2); }
      return 2 * parts;
    }
  }
  for (int i = 0; i < 16; i++) memcpy(out[i], c[i], 4);
  return 4;
}
void apxg_unblock(const GxFormat *f, const uint8_t *blocks, size_t row, int width, int height, uint8_t *to, size_t stride) {
  uint8_t out[16][8];
  if (!apxg_block_plain(f->number)) return;
  for (int y = 0; y < height; y += 4, blocks += row)
    for (int x = 0; x < width; x += 4) {
      int bytes = block(f->number, blocks + (size_t)(x / 4) * f->bytes, out);
      for (int k = 0; k < 16; k++) if (x + (k & 3) < width && y + (k >> 2) < height) memcpy(to + (size_t)(y + (k >> 2)) * stride + (size_t)(x + (k & 3)) * (size_t)bytes, out[k], (size_t)bytes);
    }
}
