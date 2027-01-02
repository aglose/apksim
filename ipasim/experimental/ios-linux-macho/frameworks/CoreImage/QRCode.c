// QR codes after ISO/IEC 18004: the bytes of a message in the smallest version that has room for them.
#include "QRCode.h"
#include "Scan.h"
#include <stdlib.h>
#include <string.h>

// By level (L, M, Q, H) and version, from the standard's table of error correction.
static const uint8_t CHECKS[4][41] = {
    {0,  7,  10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28,
     28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30},
    {0,  10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26,
     26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28},
    {0,  13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30,
     28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30},
    {0,  17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28,
     30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30}};
static const uint8_t BLOCKS[4][41] = {
    {0, 1, 1, 1,  1,  1,  2,  2,  2,  2,  4,  4,  4,  4,  4,  6,  6,  6,  6,  7, 8,
     8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25},
    {0,  1,  1,  1,  2,  2,  4,  4,  4,  5,  5,  5,  8,  9,  9,  10, 10, 11, 13, 14, 16,
     17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49},
    {0,  1,  1,  2,  2,  4,  4,  6,  6,  8,  8,  8,  10, 12, 16, 12, 17, 16, 18, 21, 20,
     23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68},
    {0,  1,  1,  2,  4,  4,  4,  5,  6,  8,  8,  11, 11, 16, 16, 18, 16, 19, 21, 25, 25,
     25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81}};

typedef struct {
  int version, side;
  uint8_t dark[APX_QR_MOST * APX_QR_MOST], fixed[APX_QR_MOST * APX_QR_MOST];  // fixed: part of a pattern, not of the data
} Code;

static int codewords(int version) {  // all that the symbol has room for
  int bits = (16 * version + 128) * version + 64;
  if (version >= 2) {
    int marks = version / 7 + 2;
    bits -= (25 * marks - 10) * marks - 55;
  }
  return (version >= 7 ? bits - 36 : bits) / 8;
}

static void set(Code *q, int x, int y, bool dark) {
  if (x < 0 || y < 0 || x >= q->side || y >= q->side) return;
  q->dark[y * q->side + x] = dark;
  q->fixed[y * q->side + x] = 1;
}
static int distance(int dx, int dy) { return abs(dx) > abs(dy) ? abs(dx) : abs(dy); }

// The 15 bits at the corners that name the level and the mask, twice.
static void name_format(Code *q, int level, int mask) {
  static const int CODE[4] = {1, 0, 3, 2};
  int data = CODE[level] << 3 | mask, rest = data, n = q->side;
  for (int i = 0; i < 10; i++) rest = rest << 1 ^ (rest >> 9) * 0x537;
  int bits = (data << 10 | rest) ^ 0x5412;
  for (int i = 0; i < 15; i++) {
    bool on = bits >> i & 1;
    set(q, 8, i < 6 ? i : i < 8 ? i + 1 : n - 15 + i, on);
    set(q, i < 8 ? n - 1 - i : i == 8 ? 7 : 14 - i, 8, on);
  }
  set(q, 8, n - 8, true);
}
int apx_qr_marks(int side, int at[7]) {
  int v = (side - 17) / 4;
  if (v < 2) return 0;
  int marks = v / 7 + 2, step = v == 32 ? 26 : (v * 4 + marks * 2 + 1) / (marks * 2 - 2) * 2;
  at[0] = 6;
  for (int i = marks - 1, p = side - 7; i > 0; i--, p -= step) at[i] = p;
  return marks;
}
static void draw_patterns(Code *q) {
  int n = q->side, v = q->version;
  for (int i = 0; i < n; i++) set(q, 6, i, i % 2 == 0), set(q, i, 6, i % 2 == 0);
  const int corners[3][2] = {{3, 3}, {n - 4, 3}, {3, n - 4}};
  for (int k = 0; k < 3; k++)
    for (int dy = -4; dy <= 4; dy++)
      for (int dx = -4; dx <= 4; dx++) {
        int d = distance(dx, dy);
        set(q, corners[k][0] + dx, corners[k][1] + dy, d != 2 && d != 4);
      }
  if (v >= 2) {
    int at[7], marks = apx_qr_marks(n, at);
    for (int i = 0; i < marks; i++)
      for (int j = 0; j < marks; j++) {
        if ((!i && !j) || (!i && j == marks - 1) || (i == marks - 1 && !j)) continue;  // a corner's place
        for (int dy = -2; dy <= 2; dy++)
          for (int dx = -2; dx <= 2; dx++) set(q, at[i] + dx, at[j] + dy, distance(dx, dy) != 1);
      }
  }
  if (v >= 7) {
    int rest = v;
    for (int i = 0; i < 12; i++) rest = rest << 1 ^ (rest >> 11) * 0x1F25;
    int bits = v << 12 | rest;
    for (int i = 0; i < 18; i++) {
      set(q, n - 11 + i % 3, i / 3, bits >> i & 1);
      set(q, i / 3, n - 11 + i % 3, bits >> i & 1);
    }
  }
  name_format(q, 0, 0);  // its place is taken; the real one comes with the mask
}

static uint8_t times(uint8_t a, uint8_t b) {  // in the field of 256 elements modulo x^8 + x^4 + x^3 + x^2 + 1
  int r = 0;
  for (int i = 7; i >= 0; i--) r = (r << 1 ^ (r >> 7) * 0x11D) ^ (b >> i & 1) * a;
  return (uint8_t)r;
}
static void checks_of(const uint8_t *data, int n, int count, uint8_t *out) {  // the remainder by Reed and Solomon
  uint8_t divisor[30] = {0}, root = 1;
  divisor[count - 1] = 1;
  for (int i = 0; i < count; i++, root = times(root, 2))
    for (int k = 0; k < count; k++) divisor[k] = times(divisor[k], root) ^ (k + 1 < count ? divisor[k + 1] : 0);
  memset(out, 0, (size_t)count);
  for (int i = 0; i < n; i++) {
    uint8_t factor = data[i] ^ out[0];
    memmove(out, out + 1, (size_t)count - 1);
    out[count - 1] = 0;
    for (int k = 0; k < count; k++) out[k] ^= times(divisor[k], factor);
  }
}

static void place(Code *q, uint8_t *words, int count, bool read) {  // in columns of two, up and down, from the right
  int n = q->side, bit = 0;
  for (int right = n - 1; right > 0; right -= 2) {
    if (right == 6) right = 5;
    bool up = (right + 1 & 2) == 0;
    for (int k = 0; k < n; k++)
      for (int x = right; x > right - 2; x--) {
        int y = up ? n - 1 - k : k, at = y * n + x;
        if (q->fixed[at] || bit >= count * 8) continue;
        if (read) words[bit / 8] |= (uint8_t)(q->dark[at] << (7 - bit % 8));
        else q->dark[at] = words[bit / 8] >> (7 - bit % 8) & 1;
        bit++;
      }
  }
}
static bool masked(int mask, int x, int y) {
  switch (mask) {
    case 0: return (x + y) % 2 == 0;
    case 1: return y % 2 == 0;
    case 2: return x % 3 == 0;
    case 3: return (x + y) % 3 == 0;
    case 4: return (x / 3 + y / 2) % 2 == 0;
    case 5: return x * y % 2 + x * y % 3 == 0;
    case 6: return (x * y % 2 + x * y % 3) % 2 == 0;
    default: return ((x + y) % 2 + x * y % 3) % 2 == 0;
  }
}
static void apply_mask(Code *q, int mask) {
  for (int y = 0; y < q->side; y++)
    for (int x = 0; x < q->side; x++)
      if (!q->fixed[y * q->side + x]) q->dark[y * q->side + x] ^= masked(mask, x, y);
}
// How hard to read it would be: long runs, blocks of one colour, what looks like a corner, and more of one than the other.
static long penalty(const Code *q) {
  static const uint8_t LIKE[2][11] = {{1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0}, {0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1}};
  int n = q->side, dark = 0;
  long sum = 0;
  for (int turn = 0; turn < 2; turn++)
    for (int a = 0; a < n; a++) {
      uint8_t line[APX_QR_MOST];
      for (int b = 0; b < n; b++) line[b] = q->dark[turn ? b * n + a : a * n + b];
      for (int b = 0, run = 0; b < n; b++) {
        run = b && line[b] == line[b - 1] ? run + 1 : 1;
        sum += run == 5 ? 3 : run > 5;
        for (int k = 0; k < 2; k++) sum += b + 11 <= n && !memcmp(line + b, LIKE[k], 11) ? 40 : 0;
      }
    }
  for (int y = 0; y < n; y++)
    for (int x = 0; x < n; x++) {
      const uint8_t *p = q->dark + y * n + x;
      dark += *p;
      if (x + 1 < n && y + 1 < n && p[0] == p[1] && p[0] == p[n] && p[0] == p[n + 1]) sum += 3;
    }
  return sum + abs(dark * 20 - n * n * 10) / (n * n) * 10;
}

int apx_qr_code(const uint8_t *data, size_t length, int level, int mask, uint8_t *dark) {
  if (level < 0 || level > 3 || length > 2953) return 0;
  int version = 1, room = 0, head = 0;
  for (; version <= 40; version++) {
    room = codewords(version) - CHECKS[level][version] * BLOCKS[level][version];
    head = version < 10 ? 8 : 16;
    if (4 + head + (int)length * 8 <= room * 8) break;
  }
  if (version > 40) return 0;
  uint8_t *words = calloc((size_t)room + 2, 1);
  if (!words) abort();

  // The mode (bytes) in four bits, the length, the bytes, and four bits of zero, so everything stands half a byte off.
  size_t at = 0;
#define NIBBLE(v) (words[at / 2] |= (uint8_t)(((v) & 15) << (at % 2 ? 0 : 4)), at++)
  NIBBLE(4);
  for (int shift = head - 4; shift >= 0; shift -= 4) NIBBLE(length >> shift);
  for (size_t i = 0; i < length; i++) NIBBLE(data[i] >> 4), NIBBLE(data[i]);
#undef NIBBLE
  size_t used = (at + 1 + 1) / 2;
  for (int i = (int)used, k = 0; i < room; i++, k++) words[i] = k % 2 ? 0x11 : 0xEC;
  int side = apx_qr_words(words, (size_t)room, version, level, mask, dark);
  free(words);
  return side;
}

int apx_qr_words(const uint8_t *words, size_t count, int version, int level, int mask, uint8_t *dark) {
  if (version < 1 || version > 40 || level < 0 || level > 3 || mask > 7) return 0;
  int all = codewords(version), blocks = BLOCKS[level][version], checks = CHECKS[level][version];
  if (count != (size_t)(all - blocks * checks)) return 0;
  uint8_t *mixed = calloc((size_t)all, 1), *sums = malloc((size_t)(blocks * checks));
  Code *q = calloc(1, sizeof *q), *best = calloc(1, sizeof *q);
  if (!mixed || !sums || !q || !best) abort();

  // The blocks take turns, first with their data and then with their checks; the last ones may be a byte longer.
  int brief = blocks - all % blocks, size = all / blocks - checks, put = 0;
  for (int b = 0, from = 0; b < blocks; b++) {
    int own = size + (b >= brief);
    checks_of(words + from, own, checks, sums + b * checks);
    from += own;
  }
  for (int i = 0; i <= size; i++)
    for (int b = 0, from = 0; b < blocks; b++) {
      int own = size + (b >= brief);
      if (i < own) mixed[put++] = words[from + i];
      from += own;
    }
  for (int i = 0; i < checks; i++)
    for (int b = 0; b < blocks; b++) mixed[put++] = sums[b * checks + i];

  q->version = version;
  q->side = 17 + 4 * version;
  draw_patterns(q);
  place(q, mixed, all, false);
  long least = -1;
  for (int m = 0; m < 8; m++) {
    if (mask >= 0 && m != mask) continue;
    apply_mask(q, m);
    name_format(q, level, m);
    long p = penalty(q);
    if (least < 0 || p < least) least = p, *best = *q;
    apply_mask(q, m);
  }
  int side = q->side;
  memcpy(dark, best->dark, (size_t)(side * side));
  free(mixed), free(sums), free(q), free(best);
  return side;
}

// ---- Reading ----

static int apart(unsigned a, unsigned b) { return __builtin_popcount(a ^ b); }
// The nearest of the 32 words for level and mask in the two copies, if it is near enough to be sure.
static bool read_format(const uint8_t *dark, int n, int *level, int *mask) {
  static const int LEVEL[4] = {1, 0, 3, 2};
  unsigned copy[2] = {0, 0};
  for (int i = 0; i < 15; i++) {
    int x = i < 8 ? n - 1 - i : i == 8 ? 7 : 14 - i, y = i < 6 ? i : i < 8 ? i + 1 : n - 15 + i;
    copy[0] |= (unsigned)dark[y * n + 8] << i;
    copy[1] |= (unsigned)dark[8 * n + x] << i;
  }
  int least = 4;
  for (int data = 0; data < 32; data++) {
    int rest = data;
    for (int i = 0; i < 10; i++) rest = rest << 1 ^ (rest >> 9) * 0x537;
    unsigned word = (unsigned)((data << 10 | rest) ^ 0x5412);
    for (int k = 0; k < 2; k++)
      if (apart(word, copy[k]) < least) least = apart(word, copy[k]), *level = LEVEL[data >> 3], *mask = data & 7;
  }
  return least < 4;
}

typedef struct { const uint8_t *bytes; size_t count, at; } Bits;  // at: in bits
static long take(Bits *b, int n) {  // -1 behind the end
  if (b->at + (size_t)n > b->count * 8) return -1;
  long v = 0;
  for (; n > 0; n--, b->at++) v = v << 1 | (b->bytes[b->at / 8] >> (7 - b->at % 8) & 1);
  return v;
}
static bool read_message(ApxCode *c) {
  static const char ALPHABET[] = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";
  Bits b = {c->words, c->word_count, 0};
  int size = c->version < 10 ? 0 : c->version < 27 ? 1 : 2, charset = 0;
  for (;;) {
    long mode = take(&b, 4);
    if (mode <= 0) return true;  // the end, by its mark or for want of room
    if (mode == 7) {             // the characters from here on
      long v = take(&b, 8);
      if (v < 0) return false;
      if ((v & 0xC0) == 0x80) v = (v & 0x3F) << 8 | take(&b, 8);
      else if ((v & 0xE0) == 0xC0) v = (v & 0x1F) << 16 | take(&b, 16);
      if (v < 0) return false;
      charset = (int)v;
    } else if (mode == 3) {  // one of several codes
      c->sequence = (int)take(&b, 4), c->total = (int)take(&b, 4) + 1, c->parity = (int)take(&b, 8);
      if (c->parity < 0) return false;
    } else if (mode == 5 || mode == 9) {
      c->gs1 = true;
      if (mode == 9 && take(&b, 8) < 0) return false;
    } else if (mode == 1) {
      long n = take(&b, (const int[]){10, 12, 14}[size]);
      if (n < 0) return false;
      while (n > 0) {
        int digits = n > 3 ? 3 : (int)n;
        long v = take(&b, digits * 3 + 1);
        char text[4] = {(char)('0' + v / 100 % 10), (char)('0' + v / 10 % 10), (char)('0' + v % 10)};
        if (v < 0 || v >= (const int[]){0, 10, 100, 1000}[digits]) return false;
        apx_code_put(c, charset, text + 3 - digits, (size_t)digits);
        n -= digits;
      }
    } else if (mode == 2) {
      long n = take(&b, (const int[]){9, 11, 13}[size]);
      if (n < 0) return false;
      bool percent = false;  // the one before was one, and it is not known yet what for
      while (n > 0) {
        int letters = n > 1 ? 2 : 1;
        long v = take(&b, letters == 2 ? 11 : 6);
        if (v < 0 || v >= (letters == 2 ? 45 * 45 : 45)) return false;
        char text[2] = {ALPHABET[letters == 2 ? v / 45 : v], ALPHABET[v % 45]};
        for (int i = 0; i < letters; i++) {
          bool again = c->gs1 && text[i] == '%';  // stands for the separator of fields, twice for itself
          if (percent) apx_code_put(c, charset, again ? "%" : "\x1d", 1);
          if (!again) apx_code_put(c, charset, text + i, 1);
          percent = again && !percent;
        }
        n -= letters;
      }
      if (percent) apx_code_put(c, charset, "\x1d", 1);
    } else if (mode == 4) {
      long n = take(&b, size ? 16 : 8);
      if (n < 0 || b.at + (size_t)n * 8 > b.count * 8) return false;
      for (long i = 0; i < n; i++) {
        uint8_t v = (uint8_t)take(&b, 8);
        apx_code_put(c, charset, &v, 1);
      }
    } else if (mode == 8) {
      long n = take(&b, (const int[]){8, 10, 12}[size]);
      if (n < 0) return false;
      for (long i = 0; i < n; i++) {
        long v = take(&b, 13);
        if (v < 0) return false;
        v = v / 0xC0 << 8 | v % 0xC0;
        v += v < 0x1F00 ? 0x8140 : 0xC140;
        apx_code_put(c, 20, (const uint8_t[]){(uint8_t)(v >> 8), (uint8_t)v}, 2);  // Shift JIS
      }
    } else return false;
  }
}

static Code *patterns(int side) {
  if (side < 21 || side > APX_QR_MOST || side % 4 != 1) return NULL;
  Code *q = calloc(1, sizeof *q);
  if (!q) abort();
  q->side = side;
  q->version = (side - 17) / 4;
  draw_patterns(q);
  return q;
}
int apx_qr_fixed(const uint8_t *dark, int side, int *alike) {
  Code *q = patterns(side);
  int all = 0;
  *alike = 0;
  for (int y = 0; q && y < side; y++)
    for (int x = 0; x < side; x++) {
      bool format = (y == 8 && (x < 9 || x >= side - 8)) || (x == 8 && (y < 9 || y >= side - 8));
      if (!q->fixed[y * side + x] || (format && x != 6 && y != 6)) continue;
      all++;
      *alike += q->dark[y * side + x] == dark[y * side + x];
    }
  free(q);
  return all;
}

bool apx_qr_read(const uint8_t *dark, int side, ApxCode *c) {
  int level, mask;
  Code *q = patterns(side);
  if (!q || !read_format(dark, side, &level, &mask)) return free(q), false;
  memcpy(q->dark, dark, (size_t)(side * side));
  apply_mask(q, mask);
  int all = codewords(q->version), blocks = BLOCKS[level][q->version], checks = CHECKS[level][q->version];
  int brief = blocks - all % blocks, size = all / blocks - checks, room = all - blocks * checks;
  uint8_t *mixed = calloc((size_t)all, 1);
  uint16_t block[256];
  c->words = malloc((size_t)room);
  if (!mixed || !c->words) abort();
  place(q, mixed, all, true);
  c->kind = APX_CODE_QR, c->version = q->version, c->level = level, c->mask = mask, c->word_count = (size_t)room;
  bool good = true;
  for (int b = 0, put = 0; b < blocks && good; b++) {
    int own = size + (b >= brief), n = 0;
    for (int i = 0; i < size; i++) block[n++] = mixed[i * blocks + b];
    if (own > size) block[n++] = mixed[size * blocks + b - brief];
    for (int i = 0; i < checks; i++) block[n++] = mixed[room + i * blocks + b];
    good = apx_rs_correct(block, n, checks, 8, 0x11D, 0) >= 0;
    for (int i = 0; i < own; i++) c->words[put++] = (uint8_t)block[i];
  }
  free(mixed), free(q);
  return good && read_message(c);
}
