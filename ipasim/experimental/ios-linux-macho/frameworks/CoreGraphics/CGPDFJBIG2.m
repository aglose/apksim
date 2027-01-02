// JBIG2Decode: scanned pages whose letters are kept once and put where they are (ITU-T T.88, whose numbers of clauses and names these are).
// A file is not trusted: what does not fit ends the decoding, and the page is what there is by then. APX_NO_ARC
#import "CGPDFInternal.h"
#include <stdlib.h>
#include <string.h>

enum { MOST_SIDE = 1 << 16, MOST_PAST = 1 << 16, MOST_SYMBOLS = 1 << 16, OOB = INT32_MIN };
#define MOST_DOTS ((size_t)1 << 27)
#define MOST_WORK ((size_t)1 << 30)  // dots that are laid on others, for one letter can be put in the same place a million times

// ---- Bitmaps: a byte for each dot, 1 is black ----
typedef struct { int w, h; uint8_t *px; } Bitmap;
typedef struct { size_t dots, work; bool bad; } Limit;  // of all that one picture makes, for a few bytes can ask for much
static Bitmap *new_bitmap(Limit *l, int64_t w, int64_t h, int fill) {
  if (w < 0 || h < 0 || w > MOST_SIDE || h > MOST_SIDE || (l->dots += (size_t)(w * h) + 64) > MOST_DOTS * 2) { l->bad = true; return NULL; }
  Bitmap *b = malloc(sizeof *b);
  *b = (Bitmap){(int)w, (int)h, malloc((size_t)(w * h) + 1)};
  memset(b->px, fill, (size_t)(w * h) + 1);
  return b;
}
static void free_bitmap(Bitmap *b) { if (b) free(b->px), free(b); }
static inline int dot(const Bitmap *b, int x, int y) { return (unsigned)x < (unsigned)b->w && (unsigned)y < (unsigned)b->h ? b->px[(size_t)y * (size_t)b->w + (size_t)x] : 0; }
static void combine(Bitmap *to, const Bitmap *b, int64_t x, int64_t y, int how) {  // 0 or, 1 and, 2 xor, 3 xnor, 4 instead
  for (int64_t j = MAX(0, -y); b && j < b->h && y + j < to->h; j++) {
    uint8_t *t = to->px + (y + j) * to->w + x;
    const uint8_t *f = b->px + j * b->w;
    for (int64_t i = MAX(0, -x); i < b->w && x + i < to->w; i++)
      t[i] = how == 0 ? t[i] | f[i] : how == 1 ? t[i] & f[i] : how == 2 ? t[i] ^ f[i] : how == 3 ? !(t[i] ^ f[i]) : f[i];
  }
}
static bool spend(Limit *l, size_t work) { return (l->work += work) <= MOST_WORK || !(l->bad = true); }
static size_t shared_dots(const Bitmap *to, const Bitmap *b, int64_t x, int64_t y) {
  int64_t w = b ? MIN(x + b->w, to->w) - MAX(x, 0) : 0, h = b ? MIN(y + b->h, to->h) - MAX(y, 0) : 0;
  return w > 0 && h > 0 ? (size_t)(w * h) : 0;
}
static Bitmap *part_of(Limit *l, const Bitmap *b, int64_t x, int64_t y, int64_t w, int64_t h) {
  Bitmap *p = new_bitmap(l, w, h, 0);
  if (p) combine(p, b, -x, -y, 4);
  return p;
}

// ---- Arithmetic coding (annex E and A) ----
typedef struct { const uint8_t *p, *end; uint32_t c, a; int ct, past; } Arithmetic;  // past: bytes asked for beyond the end
static const struct { uint16_t qe; uint8_t mps, lps, turns; } STATES[47] = {
    {0x5601, 1, 1, 1}, {0x3401, 2, 6, 0}, {0x1801, 3, 9, 0}, {0x0AC1, 4, 12, 0}, {0x0521, 5, 29, 0}, {0x0221, 38, 33, 0}, {0x5601, 7, 6, 1}, {0x5401, 8, 14, 0},
    {0x4801, 9, 14, 0}, {0x3801, 10, 14, 0}, {0x3001, 11, 17, 0}, {0x2401, 12, 18, 0}, {0x1C01, 13, 20, 0}, {0x1601, 29, 21, 0}, {0x5601, 15, 14, 1}, {0x5401, 16, 14, 0},
    {0x5101, 17, 15, 0}, {0x4801, 18, 16, 0}, {0x3801, 19, 17, 0}, {0x3401, 20, 18, 0}, {0x3001, 21, 19, 0}, {0x2801, 22, 19, 0}, {0x2401, 23, 20, 0}, {0x2201, 24, 21, 0},
    {0x1C01, 25, 22, 0}, {0x1801, 26, 23, 0}, {0x1601, 27, 24, 0}, {0x1401, 28, 25, 0}, {0x1201, 29, 26, 0}, {0x1101, 30, 27, 0}, {0x0AC1, 31, 28, 0}, {0x09C1, 32, 29, 0},
    {0x08A1, 33, 30, 0}, {0x0521, 34, 31, 0}, {0x0441, 35, 32, 0}, {0x02A1, 36, 33, 0}, {0x0221, 37, 34, 0}, {0x0141, 38, 35, 0}, {0x0111, 39, 36, 0}, {0x0085, 40, 37, 0},
    {0x0049, 41, 38, 0}, {0x0025, 42, 39, 0}, {0x0015, 43, 40, 0}, {0x0009, 44, 41, 0}, {0x0005, 45, 42, 0}, {0x0001, 45, 43, 0}, {0x5601, 46, 46, 0}};
static uint8_t byte_at(const Arithmetic *d, int i) { return d->end - d->p > i ? d->p[i] : 0xFF; }
static void byte_in(Arithmetic *d) {
  if (byte_at(d, 0) == 0xFF && byte_at(d, 1) > 0x8F) {  // a marker: nothing but ones from here
    d->c += 0xFF00;
    d->ct = 8;
    if (d->past < 1 << 20) d->past++;
  } else {
    bool stuffed = byte_at(d, 0) == 0xFF;
    d->p++;
    d->c += (uint32_t)byte_at(d, 0) << (stuffed ? 9 : 8);
    d->ct = stuffed ? 7 : 8;
  }
}
static Arithmetic begin(const uint8_t *p, const uint8_t *end) {
  Arithmetic d = {p, end, 0, 0x8000, 0, 0};
  d.c = (uint32_t)byte_at(&d, 0) << 16;
  byte_in(&d);
  d.c <<= 7;
  d.ct -= 7;
  return d;
}
static int bit(Arithmetic *d, uint8_t *cx) {  // cx: the state's number, and the likelier bit in bit 0
  int i = *cx >> 1, mps = *cx & 1, out;
  uint32_t qe = STATES[i].qe;
  d->a -= qe;
  bool low = d->c >> 16 < qe;
  if (!low) {
    d->c -= qe << 16;
    if (d->a & 0x8000) return mps;
  }
  if (low == (d->a < qe)) out = mps, i = STATES[i].mps;
  else out = !mps, mps ^= STATES[i].turns, i = STATES[i].lps;
  if (low) d->a = qe;
  *cx = (uint8_t)(i << 1 | mps);
  do {
    if (!d->ct) byte_in(d);
    d->a <<= 1;
    d->c <<= 1;
    d->ct--;
  } while (!(d->a & 0x8000));
  return out;
}
enum { IADH, IADW, IAEX, IAAI, IADT, IAFS, IADS, IAIT, IARI, IARDW, IARDH, IARDX, IARDY, INTEGERS };
typedef struct { uint8_t of[INTEGERS][512], *id; } Integers;
static int32_t integer(Arithmetic *d, uint8_t cx[512]) {
  int prev = 1;
#define NEXT() ({ int b_ = bit(d, &cx[prev]); prev = prev < 256 ? prev << 1 | b_ : ((prev << 1 | b_) & 511) | 256; b_; })
  static const struct { int bits; int32_t from; } SIZES[] = {{2, 0}, {4, 4}, {6, 20}, {8, 84}, {12, 340}, {32, 4436}};
  int sign = NEXT(), k = 0;
  while (k < 5 && NEXT()) k++;
  uint32_t v = 0;
  for (int i = 0; i < SIZES[k].bits; i++) v = v << 1 | (uint32_t)NEXT();
#undef NEXT
  int64_t all = (int64_t)v + SIZES[k].from;
  if (all > INT32_MAX) all = INT32_MAX;
  return !sign ? (int32_t)all : all ? (int32_t)-all : OOB;
}
static uint32_t id_of(Arithmetic *d, uint8_t *cx, int length) {
  uint32_t prev = 1;
  for (int i = 0; i < length; i++) prev = prev << 1 | (uint32_t)bit(d, &cx[prev]);
  return prev - (1u << length);
}

// ---- Huffman coding (annex B) ----
typedef struct { int8_t length; uint8_t bits; int32_t low; } Line;  // bits 32: all beyond; LOWER, and NONE for out of band
enum { LOWER = 33, NONE = 34 };
typedef struct { const uint8_t *p; size_t n, at; } Reader;  // `at` in bits
static uint32_t bits(Reader *r, int count) {
  uint32_t v = 0;
  for (int i = 0; i < count; i++, r->at++) v = v << 1 | (r->at / 8 < r->n ? r->p[r->at / 8] >> (7 - r->at % 8) & 1u : 0);
  return v;
}
static void align(Reader *r) { r->at = (r->at + 7) & ~(size_t)7; }
typedef struct { int count; Line *at; int *order; struct { uint32_t code, count, at; } of[33]; } Table;  // of: the codes of each length follow one another
#define T(...) {.count = sizeof((Line[]){__VA_ARGS__}) / sizeof(Line), .at = (Line[]){__VA_ARGS__}}
static Table STANDARD[15] = {
    T({1, 4, 0}, {2, 8, 16}, {3, 16, 272}, {3, 32, 65808}),
    T({1, 0, 0}, {2, 0, 1}, {3, 0, 2}, {4, 3, 3}, {5, 6, 11}, {6, 32, 75}, {6, NONE, 0}),
    T({8, 8, -256}, {1, 0, 0}, {2, 0, 1}, {3, 0, 2}, {4, 3, 3}, {5, 6, 11}, {8, LOWER, -257}, {7, 32, 75}, {6, NONE, 0}),
    T({1, 0, 1}, {2, 0, 2}, {3, 0, 3}, {4, 3, 4}, {5, 6, 12}, {5, 32, 76}),
    T({7, 8, -255}, {1, 0, 1}, {2, 0, 2}, {3, 0, 3}, {4, 3, 4}, {5, 6, 12}, {7, LOWER, -256}, {6, 32, 76}),
    T({5, 10, -2048}, {4, 9, -1024}, {4, 8, -512}, {4, 7, -256}, {5, 6, -128}, {5, 5, -64}, {4, 5, -32}, {2, 7, 0}, {3, 7, 128}, {3, 8, 256}, {4, 9, 512}, {4, 10, 1024}, {6, LOWER, -2049}, {6, 32, 2048}),
    T({4, 9, -1024}, {3, 8, -512}, {4, 7, -256}, {5, 6, -128}, {5, 5, -64}, {4, 5, -32}, {4, 5, 0}, {5, 5, 32}, {5, 6, 64}, {4, 7, 128}, {3, 8, 256}, {3, 9, 512}, {3, 10, 1024}, {5, LOWER, -1025}, {5, 32, 2048}),
    T({8, 3, -15}, {9, 1, -7}, {8, 1, -5}, {9, 0, -3}, {7, 0, -2}, {4, 0, -1}, {2, 1, 0}, {5, 0, 2}, {6, 0, 3}, {3, 4, 4}, {6, 1, 20}, {4, 4, 22}, {4, 5, 38}, {5, 6, 70}, {5, 7, 134}, {6, 7, 262}, {7, 8, 390}, {6, 10, 646}, {9, LOWER, -16}, {9, 32, 1670}, {2, NONE, 0}),
    T({8, 4, -31}, {9, 2, -15}, {8, 2, -11}, {9, 1, -7}, {7, 1, -5}, {4, 1, -3}, {3, 1, -1}, {3, 1, 1}, {5, 1, 3}, {6, 1, 5}, {3, 5, 7}, {6, 2, 39}, {4, 5, 43}, {4, 6, 75}, {5, 7, 139}, {5, 8, 267}, {6, 8, 523}, {7, 9, 779}, {6, 11, 1291}, {9, LOWER, -32}, {9, 32, 3339}, {2, NONE, 0}),
    T({7, 4, -21}, {8, 0, -5}, {7, 0, -4}, {5, 0, -3}, {2, 2, -2}, {5, 0, 2}, {6, 0, 3}, {7, 0, 4}, {8, 0, 5}, {2, 6, 6}, {5, 5, 70}, {6, 5, 102}, {6, 6, 134}, {6, 7, 198}, {6, 8, 326}, {6, 9, 582}, {6, 10, 1094}, {7, 11, 2118}, {8, LOWER, -22}, {8, 32, 4166}, {2, NONE, 0}),
    T({1, 0, 1}, {2, 1, 2}, {4, 0, 4}, {4, 1, 5}, {5, 1, 7}, {5, 2, 9}, {6, 2, 13}, {7, 2, 17}, {7, 3, 21}, {7, 4, 29}, {7, 5, 45}, {7, 6, 77}, {7, 32, 141}),
    T({1, 0, 1}, {2, 0, 2}, {3, 1, 3}, {5, 0, 5}, {5, 1, 6}, {6, 1, 8}, {7, 0, 10}, {7, 1, 11}, {7, 2, 13}, {7, 3, 17}, {7, 4, 25}, {8, 5, 41}, {8, 32, 73}),
    T({1, 0, 1}, {3, 0, 2}, {4, 0, 3}, {5, 0, 4}, {4, 1, 5}, {3, 3, 7}, {6, 1, 15}, {6, 2, 17}, {6, 3, 21}, {6, 4, 29}, {6, 5, 45}, {7, 6, 77}, {7, 32, 141}),
    T({3, 0, -2}, {3, 0, -1}, {1, 0, 0}, {3, 0, 1}, {3, 0, 2}),
    T({7, 4, -24}, {6, 2, -8}, {5, 1, -4}, {4, 0, -2}, {3, 0, -1}, {1, 0, 0}, {3, 0, 1}, {4, 0, 2}, {5, 1, 3}, {6, 2, 5}, {7, 4, 9}, {7, LOWER, -25}, {7, 32, 25})};
#undef T
static void give_codes(Table *t) {  // B.3
  uint32_t code = 0, n = 0;
  t->order = malloc(((size_t)t->count + 1) * sizeof *t->order);
  for (int length = 1; length <= 32; length++, code <<= 1) {
    t->of[length].code = code, t->of[length].at = n;
    for (int i = 0; i < t->count; i++) if (t->at[i].length == length) t->order[n++] = i, code++;
    t->of[length].count = n - t->of[length].at;
  }
}
static int32_t word(Reader *r, const Table *t, bool *bad) {
  uint32_t code = 0;
  for (int length = 1; length <= 32; length++) {
    code = code << 1 | bits(r, 1);
    uint32_t i = code - t->of[length].code;
    if (code >= t->of[length].code && i < t->of[length].count) {
      const Line *l = &t->at[t->order[t->of[length].at + i]];
      if (l->bits == NONE) return OOB;
      int64_t v = l->bits == LOWER ? (int64_t)l->low - bits(r, 32) : (int64_t)l->low + bits(r, l->bits);
      return (int32_t)MAX(MIN(v, INT32_MAX), INT32_MIN + 1);
    }
    if (r->at / 8 > r->n) break;
  }
  *bad = true;
  return 0;
}

// ---- Bitmaps by their neighbours (6.2 and 6.3) ----
typedef struct { int16_t x, y; } Near;
static bool is_known(Near a) { return a.y < 0 || (!a.y && a.x < 0); }  // read before the one that needs it
static void read_near(Reader *r, Near *a, int n) { for (int i = 0; i < n; i++) a[i].x = (int8_t)bits(r, 8), a[i].y = (int8_t)bits(r, 8); }
static const Near FIXED[4][16] = {  // from bit 0; {0, 0}: the next of those that can be elsewhere
    {{-1, 0}, {-2, 0}, {-3, 0}, {-4, 0}, {0, 0}, {2, -1}, {1, -1}, {0, -1}, {-1, -1}, {-2, -1}, {0, 0}, {0, 0}, {1, -2}, {0, -2}, {-1, -2}, {0, 0}},
    {{-1, 0}, {-2, 0}, {-3, 0}, {0, 0}, {2, -1}, {1, -1}, {0, -1}, {-1, -1}, {-2, -1}, {2, -2}, {1, -2}, {0, -2}, {-1, -2}},
    {{-1, 0}, {-2, 0}, {0, 0}, {1, -1}, {0, -1}, {-1, -1}, {-2, -1}, {1, -2}, {0, -2}, {-1, -2}},
    {{-1, 0}, {-2, 0}, {-3, 0}, {-4, 0}, {0, 0}, {1, -1}, {0, -1}, {-1, -1}, {-2, -1}, {-3, -1}}};
static const int NEIGHBOURS[4] = {16, 13, 10, 10};
static Bitmap *generic(Limit *l, Arithmetic *d, uint8_t *cx, int64_t w, int64_t h, int template, bool typical, const Near *moved, const Bitmap *skip) {
  Bitmap *b = new_bitmap(l, w, h, 0);
  if (!b) return NULL;
  static const int SAME[4] = {0x9B25, 0x0795, 0x00E5, 0x0195};
  Near all[16];
  int n = NEIGHBOURS[template], left = 0, right = 0;
  for (int i = 0; i < (template ? 1 : 4); i++) if (!is_known(moved[i])) { l->bad = true; return b; }
  ptrdiff_t from[16];
  for (int i = 0; i < n; i++) {
    all[i] = FIXED[template][i].x || FIXED[template][i].y ? FIXED[template][i] : *moved++;
    left = MAX(left, -all[i].x), right = MAX(right, all[i].x);
    from[i] = (ptrdiff_t)all[i].y * b->w + all[i].x;
  }
  bool same = false;
  for (int y = 0; y < b->h; y++) {
    if (d->past > MOST_PAST) break;  // long past the end
    uint8_t *row = b->px + (size_t)y * (size_t)b->w;
    if (typical && (same ^= bit(d, &cx[SAME[template]]))) {
      if (y) memcpy(row, row - b->w, (size_t)b->w);
      continue;
    }
    bool inside = true;
    for (int i = 0; i < n; i++) inside &= y + all[i].y >= 0;
    for (int x = 0; x < b->w; x++) {
      if (skip && dot(skip, x, y)) continue;
      uint32_t c = 0;
      if (inside && x >= left && x + right < b->w) for (int i = 0; i < n; i++) c |= (uint32_t)row[x + from[i]] << i;
      else for (int i = 0; i < n; i++) c |= (uint32_t)dot(b, x + all[i].x, y + all[i].y) << i;
      row[x] = (uint8_t)bit(d, &cx[c]);
    }
  }
  return b;
}
static Bitmap *refined(Limit *l, Arithmetic *d, uint8_t *cx, int64_t w, int64_t h, int template, const Bitmap *from, int64_t dx64, int64_t dy64, bool typical, const Near moved[2]) {
  Bitmap *b = from ? new_bitmap(l, w, h, 0) : NULL;
  if (!b || llabs(dx64) > MOST_SIDE || llabs(dy64) > MOST_SIDE) { l->bad = true; return b; }
  if (!template && !is_known(moved[0])) { l->bad = true; return b; }
  int dx = (int)dx64, dy = (int)dy64;
  bool same = false;
  for (int y = 0; y < b->h; y++) {
    if (d->past > MOST_PAST) break;
    if (typical) same ^= bit(d, &cx[template ? 0x80 : 0x100]);
    for (int x = 0; x < b->w; x++) {
      int u = x - dx, v = y - dy;
      uint8_t *to = &b->px[(size_t)y * (size_t)b->w + (size_t)x];
#define R(i, j) (uint32_t)dot(from, u + (i), v + (j))
      if (same) {
        uint32_t sum = R(-1, -1) + R(0, -1) + R(1, -1) + R(-1, 0) + R(0, 0) + R(1, 0) + R(-1, 1) + R(0, 1) + R(1, 1);
        if (!sum || sum == 9) { *to = sum == 9; continue; }
      }
      uint32_t c = (uint32_t)dot(b, x - 1, y) | (uint32_t)dot(b, x + 1, y - 1) << 1 | (uint32_t)dot(b, x, y - 1) << 2;
      if (template) c |= (uint32_t)dot(b, x - 1, y - 1) << 3 | R(1, 1) << 4 | R(0, 1) << 5 | R(1, 0) << 6 | R(0, 0) << 7 | R(-1, 0) << 8 | R(0, -1) << 9;
      else c |= (uint32_t)dot(b, x + moved[0].x, y + moved[0].y) << 3 | R(1, 1) << 4 | R(0, 1) << 5 | R(-1, 1) << 6 | R(1, 0) << 7 | R(0, 0) << 8 | R(-1, 0) << 9 | R(1, -1) << 10 | R(0, -1) << 11 | R(moved[1].x, moved[1].y) << 12;
#undef R
      *to = (uint8_t)bit(d, &cx[c]);
    }
  }
  return b;
}
static Bitmap *from_rows(Limit *l, const uint8_t *rows, size_t length, int64_t w, int64_t h) {
  Bitmap *b = new_bitmap(l, w, h, 0);
  size_t row = (size_t)(w + 7) / 8;
  for (int y = 0; b && y < b->h && ((size_t)y + 1) * row <= length; y++)
    for (int x = 0; x < b->w; x++) b->px[(size_t)y * (size_t)b->w + (size_t)x] = rows[(size_t)y * row + (size_t)x / 8] >> (7 - x % 8) & 1;
  return b;
}
static Bitmap *by_fax(Limit *l, Reader *r, int64_t w, int64_t h) {
  if (w < 1 || h < 1 || w > MOST_SIDE || h > MOST_SIDE) return new_bitmap(l, w, h, 0);
  size_t used = 0, at = MIN(r->at / 8, r->n);
  NSData *rows = ApxPDFFaxRows(r->p + at, r->n - at, (int)w, (int)h, &used);
  r->at = (at + used) * 8;
  return from_rows(l, [rows bytes], [rows length], w, h);
}

// ---- Letters in their places (6.4) ----
typedef struct { int count; Bitmap **at; } Symbols;
typedef struct {
  bool huffman, refine, transposed;
  int64_t w, h;
  uint32_t instances;
  int logStrips, corner, how, fill, offset, template, codeLength;
  Near moved[2];
  const Table *fs, *ds, *dt, *rdw, *rdh, *rdx, *rdy, *size, *ids;
  Symbols symbols;
} Text;
static Bitmap *letters(Limit *l, const Text *t, Arithmetic *d, Integers *cx, uint8_t *refineCx, Reader *r) {
  Bitmap *b = new_bitmap(l, t->w, t->h, t->fill);
  if (!b) return NULL;
  bool *bad = &l->bad;
#define GET(table, kind) (t->huffman ? word(r, t->table, bad) : integer(d, cx->of[kind]))
  int strips = 1 << t->logStrips;
  int64_t stripT = -(int64_t)GET(dt, IADT) * strips, firstS = 0;
  for (uint32_t n = 0; n < t->instances && !*bad;) {
    int32_t dt = GET(dt, IADT);
    if (dt == OOB || (t->huffman ? r->at / 8 > r->n : d->past > MOST_PAST)) break;
    stripT += (int64_t)dt * strips;
    int64_t s = 0;
    for (bool first = true; !*bad; first = false) {
      int32_t ds = first ? GET(fs, IAFS) : GET(ds, IADS);
      if (ds == OOB || (!t->huffman && d->past > MOST_PAST)) break;
      if (first) s = firstS += ds;
      else s += (int64_t)ds + t->offset;
      if (n >= t->instances) { *bad = n > t->instances; break; }
      int64_t at = stripT + (strips == 1 ? 0 : t->huffman ? (int64_t)bits(r, t->logStrips) : integer(d, cx->of[IAIT]));
      uint32_t id = t->huffman ? (uint32_t)word(r, t->ids, bad) : id_of(d, cx->id, t->codeLength);
      int again = !t->refine ? 0 : t->huffman ? (int)bits(r, 1) : integer(d, cx->of[IARI]);
      if (*bad || id >= (uint32_t)t->symbols.count || !t->symbols.at[id]) { *bad = true; break; }
      Bitmap *is = t->symbols.at[id], *own = NULL;
      if (again) {
        int32_t w = GET(rdw, IARDW), h = GET(rdh, IARDH), x = GET(rdx, IARDX), y = GET(rdy, IARDY);
        if (w == OOB || h == OOB || x == OOB || y == OOB) { *bad = true; break; }
        Arithmetic inner, *with = d;
        size_t size = 0;
        if (t->huffman) {
          size = (size_t)MAX(word(r, t->size, bad), 0);
          align(r);
          size_t from = MIN(r->at / 8, r->n);
          inner = begin(r->p + from, r->p + MIN(r->n, from + size));
          with = &inner;
        }
        is = own = refined(l, with, refineCx, (int64_t)is->w + w, (int64_t)is->h + h, t->template, is, (int64_t)(w >> 1) + x, (int64_t)(h >> 1) + y, false, t->moved);
        if (t->huffman) r->at += size * 8;
        if (!is || *bad) { free_bitmap(own); break; }
      }
      bool right = t->corner & 2, top = t->corner & 1;  // 0 below left, 1 above left, 2 below right, 3 above right
      if (!t->transposed && right) s += is->w - 1;
      if (t->transposed && !top) s += is->h - 1;
      int64_t x = t->transposed ? at : s, y = t->transposed ? s : at;
      x = right ? x - is->w + 1 : x, y = top ? y : y - is->h + 1;
      if (spend(l, shared_dots(b, is, x, y) + 4)) combine(b, is, x, y, t->how);
      if (!t->transposed && !right) s += is->w - 1;
      if (t->transposed && top) s += is->h - 1;
      free_bitmap(own);
      n++;
    }
  }
#undef GET
  return b;
}

// ---- Segments (7) ----
typedef struct Segment {
  uint32_t number;
  int type;
  uint32_t *others;
  uint32_t otherCount;
  const uint8_t *data;
  size_t length;
  Symbols symbols;  // of a dictionary, those that it gives to others; also of patterns
  Bitmap *bitmap;   // of a region that only others use
  Table table;
  uint8_t *kept, *keptRefined;  // contexts for the next dictionary
} Segment;
typedef struct { Limit limit; Segment *at; int count, room; Bitmap *page; int64_t pageHeight; int fill; bool grows; } File;
static Segment *segment(File *f, uint32_t number) {
  if (!spend(&f->limit, (size_t)f->count)) return NULL;
  for (int i = f->count - 1; i >= 0; i--) if (f->at[i].number == number) return &f->at[i];
  return NULL;
}
static int log_up(uint32_t n) { int k = 0; while (k < 31 && 1u << k < n) k++; return k; }
static const Table *own_table(File *f, const Segment *s, int *used) {  // the next of the tables it refers to
  int k = 0;
  for (uint32_t i = 0; i < s->otherCount; i++) {
    Segment *o = segment(f, s->others[i]);
    if (o && o->type == 53 && k++ == *used) { ++*used; return &o->table; }
  }
  f->limit.bad = true;
  return &STANDARD[0];
}
static Symbols symbols_for(File *f, const Segment *s, int more) {  // borrowed ones, with room for more
  Symbols all = {0, NULL};
  int64_t n = 0;
  for (uint32_t i = 0; i < s->otherCount; i++) { Segment *o = segment(f, s->others[i]); if (o && o->type == 0) n += o->symbols.count; }
  if (n + more > MOST_SYMBOLS) { f->limit.bad = true; return all; }
  all.at = calloc((size_t)(n + more) + 1, sizeof *all.at);
  for (uint32_t i = 0; i < s->otherCount; i++) {
    Segment *o = segment(f, s->others[i]);
    for (int k = 0; o && o->type == 0 && k < o->symbols.count; k++) all.at[all.count++] = o->symbols.at[k];
  }
  return all;
}
static Bitmap *copy_of(Limit *l, const Bitmap *b) { return b ? part_of(l, b, 0, 0, b->w, b->h) : NULL; }
static void read_symbols(File *f, Segment *s) {
  Reader r = {s->data, s->length, 0};
  Limit *l = &f->limit;
  uint32_t flags = bits(&r, 16);
  bool huffman = flags & 1, refine = flags >> 1 & 1;
  int template = flags >> 10 & 3, refineTemplate = flags >> 12 & 1, used = 0;
#define PICK(bits_, a, b, c) (((bits_) & 3) == 0 ? &STANDARD[(a) - 1] : ((bits_) & 3) == 1 ? &STANDARD[(b) - 1] : ((bits_) & 3) == 2 && (c) ? &STANDARD[(c) - 1] : own_table(f, s, &used))
  const Table *dh = NULL, *dw = NULL, *size = NULL, *times = NULL;
  if (huffman) {
    dh = PICK(flags >> 2, 4, 5, 0);
    dw = PICK(flags >> 4, 2, 3, 0);
    size = flags >> 6 & 1 ? own_table(f, s, &used) : &STANDARD[0];
    times = flags >> 7 & 1 ? own_table(f, s, &used) : &STANDARD[0];
  }
  Near moved[4] = {{0}}, movedRefined[2] = {{0}};
  if (!huffman) read_near(&r, moved, template ? 1 : 4);
  if (refine && !refineTemplate) read_near(&r, movedRefined, 2);
  uint32_t given = bits(&r, 32), fresh = bits(&r, 32);
  if (fresh > MOST_SYMBOLS || given > MOST_SYMBOLS || l->bad) { l->bad = true; return; }
  Symbols all = symbols_for(f, s, (int)fresh);
  if (l->bad) return;
  int old = all.count;
  int codeLength = MAX(log_up((uint32_t)old + fresh), huffman ? 1 : 0);
  Integers *cx = calloc(1, sizeof *cx);
  cx->id = calloc((size_t)1 << codeLength, 1);
  uint8_t *gb = calloc(1 << 16, 1), *gr = calloc(1 << 13, 1);
  if (flags >> 8 & 1)
    for (uint32_t i = s->otherCount; i-- > 0;) {
      Segment *o = segment(f, s->others[i]);
      if (!o || o->type) continue;
      if (o->kept) memcpy(gb, o->kept, 1 << 16), memcpy(gr, o->keptRefined, 1 << 13);
      break;
    }
  Arithmetic d = begin(s->data + MIN(r.at / 8, s->length), s->data + s->length);
  Line *idLines = NULL;
  Text t = {.huffman = huffman, .refine = true, .corner = 1, .template = refineTemplate, .codeLength = codeLength, .fs = &STANDARD[5], .ds = &STANDARD[7], .dt = &STANDARD[10],
            .rdw = &STANDARD[14], .rdh = &STANDARD[14], .rdx = &STANDARD[14], .rdy = &STANDARD[14], .size = &STANDARD[0]};
  memcpy(t.moved, movedRefined, sizeof t.moved);
  Table ids = {0};
  if (huffman && refine) {  // each symbol by its number
    idLines = calloc((size_t)old + fresh, sizeof *idLines);
    for (uint32_t i = 0; i < (uint32_t)old + fresh; i++) idLines[i] = (Line){(int8_t)codeLength, 0, (int32_t)i};
    ids = (Table){.count = old + (int)fresh, .at = idLines};
    give_codes(&ids);
  }
  t.ids = &ids;
  int *widths = calloc(fresh + 1, sizeof *widths);
  int64_t height = 0;
  while (all.count < old + (int)fresh && !l->bad) {
    int32_t more = huffman ? word(&r, dh, &l->bad) : integer(&d, cx->of[IADH]);
    if (more == OOB || (height += more) < 0 || height > MOST_SIDE || (huffman ? r.at / 8 > r.n : d.past > MOST_PAST)) { l->bad = true; break; }
    int64_t width = 0, total = 0;
    int first = all.count;
    while (!l->bad) {
      int32_t wider = huffman ? word(&r, dw, &l->bad) : integer(&d, cx->of[IADW]);
      if (wider == OOB || l->bad) break;
      if (all.count >= old + (int)fresh || (width += wider) < 0 || width > MOST_SIDE) { l->bad = true; break; }
      total += width;
      Bitmap *b = NULL;
      if (huffman && !refine) {
        widths[all.count - old] = (int)width;
      } else if (!refine) {
        b = generic(l, &d, gb, width, height, template, false, moved, NULL);
      } else {
        int32_t n = huffman ? word(&r, times, &l->bad) : integer(&d, cx->of[IAAI]);
        t.symbols = all;
        t.w = width, t.h = height;
        if (n > 1) {
          t.instances = (uint32_t)n;
          b = letters(l, &t, &d, cx, gr, &r);
        } else {
          uint32_t id = huffman ? bits(&r, codeLength) : id_of(&d, cx->id, codeLength);
          int32_t x = huffman ? word(&r, &STANDARD[14], &l->bad) : integer(&d, cx->of[IARDX]), y = huffman ? word(&r, &STANDARD[14], &l->bad) : integer(&d, cx->of[IARDY]);
          if (id >= (uint32_t)all.count || x == OOB || y == OOB || l->bad) { l->bad = true; break; }
          Arithmetic inner, *with = &d;
          size_t length = 0;
          if (huffman) {
            length = (size_t)MAX(word(&r, &STANDARD[0], &l->bad), 0);
            align(&r);
            size_t from = MIN(r.at / 8, r.n);
            inner = begin(r.p + from, r.p + MIN(r.n, from + length));
            with = &inner;
          }
          b = refined(l, with, gr, width, height, refineTemplate, all.at[id], x, y, false, movedRefined);
          r.at += length * 8;
        }
      }
      all.at[all.count++] = b;
    }
    if (huffman && !refine && !l->bad) {  // the letters of one height are beside each other in one bitmap
      size_t length = (size_t)MAX(word(&r, size, &l->bad), 0);
      align(&r);
      size_t from = MIN(r.at / 8, r.n);
      Bitmap *row;
      if (length) {
        Reader in = {r.p + from, MIN(length, r.n - from), 0};
        row = by_fax(l, &in, total, height);
      } else {
        length = (size_t)((total + 7) / 8 * height);
        row = from_rows(l, r.p + from, r.n - from, total, height);
      }
      r.at += length * 8;
      int64_t x = 0;
      for (int i = first; i < all.count; i++) {
        all.at[i] = row ? part_of(l, row, x, 0, widths[i - old], height) : NULL;
        x += widths[i - old];
      }
      free_bitmap(row);
    }
  }
  // 6.5.10: runs of those that stay here and those that are given, by turns
  s->symbols.at = calloc((size_t)given + 1, sizeof *s->symbols.at);
  bool out = false;
  for (int64_t i = 0, zeros = 0; i < all.count && !l->bad; out = !out) {
    int32_t run = huffman ? word(&r, &STANDARD[0], &l->bad) : integer(&d, cx->of[IAEX]);
    if (run < 0 || i + run > all.count || (zeros = run ? 0 : zeros + 1) > 4) { l->bad = true; break; }
    for (int64_t k = i; out && k < i + run && s->symbols.count < (int)given; k++) s->symbols.at[s->symbols.count++] = copy_of(l, all.at[k]);
    i += run;
  }
  if (flags >> 9 & 1) s->kept = gb, s->keptRefined = gr;
  else free(gb), free(gr);
  for (int i = old; i < all.count; i++) free_bitmap(all.at[i]);
  free(all.at);
  free(widths);
  free(idLines);
  free(ids.order);
  free(cx->id);
  free(cx);
}
typedef struct { int64_t w, h, x, y; int how; } Region;
static Region region(Reader *r) {
  Region a = {bits(r, 32), bits(r, 32), (int32_t)bits(r, 32), (int32_t)bits(r, 32), 0};
  a.how = bits(r, 8) & 7;
  return a;
}
static Bitmap *read_text(File *f, Segment *s, Reader *r, const Region *a) {
  Limit *l = &f->limit;
  uint32_t flags = bits(r, 16), codes = 0;
  int used = 0;
  Text t = {.huffman = flags & 1, .refine = flags >> 1 & 1, .logStrips = flags >> 2 & 3, .corner = flags >> 4 & 3, .transposed = flags >> 6 & 1, .how = flags >> 7 & 3, .fill = flags >> 9 & 1,
            .offset = (int)(flags >> 10 & 31), .template = flags >> 15 & 1, .w = a->w, .h = a->h};
  if (t.offset > 15) t.offset -= 32;
  if (t.huffman) {
    codes = bits(r, 16);
    t.fs = PICK(codes, 6, 7, 0);
    t.ds = PICK(codes >> 2, 8, 9, 10);
    t.dt = PICK(codes >> 4, 11, 12, 13);
    t.rdw = PICK(codes >> 6, 14, 15, 0);
    t.rdh = PICK(codes >> 8, 14, 15, 0);
    t.rdx = PICK(codes >> 10, 14, 15, 0);
    t.rdy = PICK(codes >> 12, 14, 15, 0);
    t.size = codes >> 14 & 1 ? own_table(f, s, &used) : &STANDARD[0];
  }
  if (t.refine && !t.template) read_near(r, t.moved, 2);
  t.instances = bits(r, 32);
  t.symbols = symbols_for(f, s, 0);
  Bitmap *b = NULL;
  Line *lines = NULL;
  Table ids = {.count = t.symbols.count};
  if (!l->bad && t.huffman) {  // 7.4.3.1.7: how long the code of each symbol is, itself coded
    Line runs[35];
    for (int i = 0; i < 35; i++) runs[i] = (Line){(int8_t)bits(r, 4), 0, i};
    Table by = {.count = 35, .at = runs};
    give_codes(&by);
    ids.at = lines = calloc((size_t)ids.count + 1, sizeof *lines);
    for (int i = 0; i < ids.count && !l->bad;) {
      int32_t v = word(r, &by, &l->bad), times = 1, length = v;
      if (v == 32) times = (int32_t)bits(r, 2) + 3, length = i ? lines[i - 1].length : 0;
      else if (v == 33) times = (int32_t)bits(r, 3) + 3, length = 0;
      else if (v == 34) times = (int32_t)bits(r, 7) + 11, length = 0;
      for (; times-- && i < ids.count; i++) lines[i] = (Line){(int8_t)length, 0, i};
    }
    free(by.order);
    align(r);
    give_codes(&ids);
    t.ids = &ids;
  }
  if (!l->bad) {
    Integers *cx = calloc(1, sizeof *cx);
    t.codeLength = log_up((uint32_t)t.symbols.count);
    cx->id = calloc((size_t)1 << t.codeLength, 1);
    uint8_t *gr = calloc(1 << 13, 1);
    Arithmetic d = begin(r->p + MIN(r->at / 8, r->n), r->p + r->n);
    b = letters(l, &t, &d, cx, gr, r);
    free(gr);
    free(cx->id);
    free(cx);
  }
  free(lines);
  free(ids.order);
  free(t.symbols.at);
  return b;
}
#undef PICK
static Bitmap *read_generic(File *f, Reader *r, const Region *a) {
  uint32_t flags = bits(r, 8);
  int template = flags >> 1 & 3;
  if (flags & 1) return by_fax(&f->limit, r, a->w, a->h);
  if (flags >> 4 & 1 && !template) { apx_gap("CGPDFDocument: JBIG2 pictures with twelve pixels that move"); f->limit.bad = true; return NULL; }
  Near moved[4] = {{0}};
  read_near(r, moved, template ? 1 : 4);
  uint8_t *cx = calloc(1 << 16, 1);
  Arithmetic d = begin(r->p + MIN(r->at / 8, r->n), r->p + r->n);
  Bitmap *b = generic(&f->limit, &d, cx, a->w, a->h, template, flags >> 3 & 1, moved, NULL);
  free(cx);
  return b;
}
static void read_patterns(File *f, Segment *s) {
  Reader r = {s->data, s->length, 0};
  uint32_t flags = bits(&r, 8), w = bits(&r, 8), h = bits(&r, 8), most = bits(&r, 32);
  int template = flags >> 1 & 3;
  if (most >= MOST_SYMBOLS || !w || !h || (uint64_t)(most + 1) * w > (1u << 24)) { f->limit.bad = true; return; }
  s->symbols.at = calloc((size_t)most + 1, sizeof *s->symbols.at);
  // Beside each other in one bitmap, which may be wider than a page: it is read by parts of it where the coding allows
  Bitmap *all;
  if ((most + 1) * w > MOST_SIDE) { f->limit.bad = true; return; }
  if (flags & 1) {
    all = by_fax(&f->limit, &r, (int64_t)(most + 1) * w, h);
  } else {
    uint8_t *cx = calloc(1 << 16, 1);
    Arithmetic d = begin(s->data + MIN(r.at / 8, s->length), s->data + s->length);
    all = generic(&f->limit, &d, cx, (int64_t)(most + 1) * w, h, template, false, (Near[]){{(int16_t)-(int)w, 0}, {-3, -1}, {2, -2}, {-2, -2}}, NULL);
    free(cx);
  }
  for (uint32_t i = 0; all && i <= most; i++) s->symbols.at[s->symbols.count++] = part_of(&f->limit, all, (int64_t)i * w, 0, w, h);
  free_bitmap(all);
}
static Bitmap *read_halftone(File *f, Segment *s, Reader *r, const Region *a) {
  uint32_t flags = bits(r, 8);
  int template = flags >> 1 & 3;
  int64_t w = bits(r, 32), h = bits(r, 32), x0 = (int32_t)bits(r, 32), y0 = (int32_t)bits(r, 32), dx = bits(r, 16), dy = bits(r, 16);
  Segment *of = s->otherCount ? segment(f, s->others[0]) : NULL;
  if (!of || of->type != 16 || !of->symbols.count || w > MOST_SIDE || h > MOST_SIDE) { f->limit.bad = true; return NULL; }
  Limit *l = &f->limit;
  const Bitmap *one = of->symbols.at[0];
  Bitmap *b = new_bitmap(l, a->w, a->h, flags >> 7 & 1), *skip = NULL, *above = NULL, *gray = new_bitmap(l, w, h, 0);
  uint32_t *value = calloc((size_t)(w * h) + 1, sizeof *value);
#define X(m, n) ((x0 + (m) * dy + (n) * dx) >> 8)
#define Y(m, n) ((y0 + (m) * dx - (n) * dy) >> 8)
  if (flags >> 3 & 1 && one && b && (skip = new_bitmap(l, w, h, 0)))
    for (int64_t m = 0; m < h; m++)
      for (int64_t n = 0; n < w; n++) skip->px[m * w + n] = X(m, n) + one->w <= 0 || X(m, n) >= b->w || Y(m, n) + one->h <= 0 || Y(m, n) >= b->h;
  uint8_t *cx = calloc(1 << 16, 1);
  Arithmetic d = begin(r->p + MIN(r->at / 8, r->n), r->p + r->n);
  for (int plane = log_up((uint32_t)of->symbols.count) - 1; plane >= 0 && !l->bad; plane--) {  // annex C.5: the planes of a Gray code
    Bitmap *p = flags & 1 ? by_fax(l, r, w, h) : generic(l, &d, cx, w, h, template, false, (Near[]){{template <= 1 ? 3 : 2, -1}, {-3, -1}, {2, -2}, {-2, -2}}, skip);
    if (p && above) combine(p, above, 0, 0, 2);
    for (int64_t i = 0; p && i < w * h; i++) value[i] = value[i] << 1 | p->px[i];
    free_bitmap(above);
    above = p;
  }
  for (int64_t m = 0; b && !l->bad && m < h; m++)
    for (int64_t n = 0; n < w; n++)
      if (!skip || !skip->px[m * w + n]) {
        const Bitmap *p = of->symbols.at[MIN(value[m * w + n], (uint32_t)of->symbols.count - 1)];
        if (!spend(l, shared_dots(b, p, X(m, n), Y(m, n)) + 4)) break;
        combine(b, p, X(m, n), Y(m, n), flags >> 4 & 7);
      }
#undef X
#undef Y
  free(cx);
  free(value);
  free_bitmap(above);
  free_bitmap(gray);
  free_bitmap(skip);
  return b;
}
static Bitmap *read_refinement(File *f, Segment *s, Reader *r, const Region *a) {
  uint32_t flags = bits(r, 8);
  Near moved[2] = {{0}};
  if (!(flags & 1)) read_near(r, moved, 2);
  Bitmap *from = NULL, *own = NULL;
  for (uint32_t i = 0; i < s->otherCount && !from; i++) { Segment *o = segment(f, s->others[i]); if (o) from = o->bitmap; }
  if (!from && f->page) from = own = part_of(&f->limit, f->page, a->x, a->y, a->w, a->h);
  uint8_t *cx = calloc(1 << 13, 1);
  Arithmetic d = begin(r->p + MIN(r->at / 8, r->n), r->p + r->n);
  Bitmap *b = refined(&f->limit, &d, cx, a->w, a->h, flags & 1, from, 0, 0, flags >> 1 & 1, moved);
  free(cx);
  free_bitmap(own);
  return b;
}
static void read_table(File *f, Segment *s) {  // B.2
  Reader r = {s->data, s->length, 0};
  uint32_t flags = bits(&r, 8);
  int prefix = (flags >> 1 & 7) + 1, range = (flags >> 4 & 7) + 1;
  int64_t low = (int32_t)bits(&r, 32), high = (int32_t)bits(&r, 32), at = low;
  s->table.at = calloc(4100, sizeof(Line));
  int n = 0;
  while (at < high && n < 4096 && r.at / 8 <= r.n) {
    int length = (int)bits(&r, prefix), size = (int)bits(&r, range);
    if (size > 32) { f->limit.bad = true; break; }
    s->table.at[n++] = (Line){(int8_t)length, (uint8_t)size, (int32_t)at};
    at += (int64_t)1 << size;
  }
  s->table.at[n++] = (Line){(int8_t)bits(&r, prefix), LOWER, (int32_t)(low - 1)};
  s->table.at[n++] = (Line){(int8_t)bits(&r, prefix), 32, (int32_t)high};
  if (flags & 1) s->table.at[n++] = (Line){(int8_t)bits(&r, prefix), NONE, 0};
  s->table.count = n;
  give_codes(&s->table);
}
static void grow_page(File *f, int64_t height) {
  if (!f->page || !f->grows || height <= f->page->h) return;
  Bitmap *b = new_bitmap(&f->limit, f->page->w, height, f->fill);
  if (!b) return;
  combine(b, f->page, 0, 0, 4);
  free_bitmap(f->page);
  f->page = b;
}
static void read_segment(File *f, Segment *s, int64_t width, int64_t height) {
  Reader r = {s->data, s->length, 0};
  if (s->type == 0) { read_symbols(f, s); return; }
  if (s->type == 16) { read_patterns(f, s); return; }
  if (s->type == 53) { read_table(f, s); return; }
  if (s->type == 48 && !f->page) {
    int64_t w = bits(&r, 32), h = bits(&r, 32);
    bits(&r, 32), bits(&r, 32);  // dots to a metre
    f->fill = bits(&r, 8) >> 2 & 1;
    f->grows = h == 0xFFFFFFFF;
    f->page = new_bitmap(&f->limit, w, f->grows ? MIN(height, MOST_SIDE) : h, f->fill);
    return;
  }
  if (s->type == 50) { grow_page(f, (int64_t)bits(&r, 32) + 1); return; }
  bool isRegion = s->type == 4 || s->type == 6 || s->type == 7 || (s->type >= 20 && s->type <= 23) || (s->type >= 36 && s->type <= 43);
  if (!isRegion) return;
  Region a = region(&r);
  if (a.w > MOST_SIDE || a.h > MOST_SIDE) { f->limit.bad = true; return; }
  Bitmap *b = s->type < 8 ? read_text(f, s, &r, &a) : s->type < 24 ? read_halftone(f, s, &r, &a) : s->type < 40 ? read_generic(f, &r, &a) : read_refinement(f, s, &r, &a);
  if (s->type == 4 || s->type == 20 || s->type == 36 || s->type == 40) { s->bitmap = b; return; }
  if (!f->page) f->page = new_bitmap(&f->limit, width, height, 0);
  grow_page(f, a.y + a.h);
  if (f->page && b && llabs(a.x) <= MOST_SIDE && llabs(a.y) <= MOST_SIDE) combine(f->page, b, a.x, a.y, a.how);
  free_bitmap(b);
}
static void read_segments(File *f, const uint8_t *p, size_t n, int64_t width, int64_t height) {
  Reader r = {p, n, 0};
  while (!f->limit.bad && r.at / 8 + 11 <= n && f->count < 65536) {
    Segment s = {.number = bits(&r, 32)};
    uint32_t flags = bits(&r, 8);
    s.type = flags & 63;
    uint32_t count = bits(&r, 3);
    if (count == 7) { count = bits(&r, 29); r.at += ((size_t)count + 8) / 8 * 8; }
    else bits(&r, 5);
    int size = s.number <= 256 ? 8 : s.number <= 65536 ? 16 : 32;
    if (count > n) return;
    s.others = calloc((size_t)count + 1, sizeof *s.others);
    for (s.otherCount = 0; s.otherCount < count; s.otherCount++) s.others[s.otherCount] = bits(&r, size);
    bits(&r, flags >> 6 & 1 ? 32 : 8);
    uint32_t length = bits(&r, 32);
    size_t at = MIN(r.at / 8, n), left = n - at;
    s.data = p + at;
    if (length == UINT32_MAX && s.type == 38) {  // 7.2.7: it ends with two bytes, and then says how high it is
      const uint8_t *d = s.data;
      size_t i = 18;
      bool fax = left > 17 && d[17] & 1;
      while (i + 6 <= left && !(d[i] == (fax ? 0 : 0xFF) && d[i + 1] == (fax ? 0 : 0xAC))) i++;
      uint8_t *own = NULL;
      if (i + 6 <= left) {
        own = malloc(i + 6);
        memcpy(own, d, i + 6);
        memcpy(own + 4, d + i + 2, 4);
        length = (uint32_t)i + 6;
        s.data = [[NSData dataWithBytesNoCopy:own length:i + 6 freeWhenDone:YES] bytes];  // the pool has it
      }
    }
    s.length = MIN((size_t)length, left);
    r.at = (at + s.length) * 8;
    if (f->count == f->room) f->at = realloc(f->at, (size_t)(f->room = f->room * 2 + 16) * sizeof *f->at);
    f->at[f->count++] = s;
    read_segment(f, &f->at[f->count - 1], width, height);
  }
}
NSData *ApxPDFJBIG2(const uint8_t *p, size_t n, NSData *shared, PDFDict *image) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ for (int i = 0; i < 15; i++) give_codes(&STANDARD[i]); });
  int64_t width = (int64_t)ApxPDFNumber(ApxPDFGetEither(image, "Width", "W"), 0), height = (int64_t)ApxPDFNumber(ApxPDFGetEither(image, "Height", "H"), 0);
  if (width < 1 || height < 1 || width > MOST_SIDE || height > MOST_SIDE) return nil;
  File f = {{0}};
  if ([shared length]) read_segments(&f, [shared bytes], [shared length], width, height);
  read_segments(&f, p, n, width, height);
  size_t row = (size_t)(width + 7) / 8;
  NSMutableData *out = [NSMutableData dataWithLength:row * (size_t)height];
  uint8_t *o = [out mutableBytes];
  memset(o, 255, row * (size_t)height);  // a filter gives 0 for black
  for (int y = 0; f.page && y < f.page->h && y < height; y++)
    for (int x = 0; x < f.page->w && x < width; x++) if (f.page->px[(size_t)y * (size_t)f.page->w + (size_t)x]) o[(size_t)y * row + (size_t)x / 8] ^= (uint8_t)(128 >> x % 8);
  for (int i = 0; i < f.count; i++) {
    Segment *s = &f.at[i];
    for (int k = 0; k < s->symbols.count; k++) free_bitmap(s->symbols.at[k]);
    free(s->symbols.at);
    free_bitmap(s->bitmap);
    free(s->table.at);
    free(s->table.order);
    free(s->kept);
    free(s->keptRefined);
    free(s->others);
  }
  free(f.at);
  free_bitmap(f.page);
  return out;
}
