// Data Matrix codes with ECC 200 (ISO/IEC 16022): two dark sides that meet, the other two dark and light by turns, and larger codes made of
// several such fields.
#include "Scan.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// Rows, columns, fields down and across, words of data and of correction, and the blocks they are dealt out to (table 7).
typedef struct { uint8_t rows, columns, down, across; uint16_t data, checks; uint8_t blocks; } Size;
static const Size SIZES[] = {
    {10, 10, 1, 1, 3, 5, 1},         {12, 12, 1, 1, 5, 7, 1},         {14, 14, 1, 1, 8, 10, 1},        {16, 16, 1, 1, 12, 12, 1},       {18, 18, 1, 1, 18, 14, 1},
    {20, 20, 1, 1, 22, 18, 1},       {22, 22, 1, 1, 30, 20, 1},       {24, 24, 1, 1, 36, 24, 1},       {26, 26, 1, 1, 44, 28, 1},       {32, 32, 2, 2, 62, 36, 1},
    {36, 36, 2, 2, 86, 42, 1},       {40, 40, 2, 2, 114, 48, 1},      {44, 44, 2, 2, 144, 56, 1},      {48, 48, 2, 2, 174, 68, 1},      {52, 52, 2, 2, 204, 84, 2},
    {64, 64, 4, 4, 280, 112, 2},     {72, 72, 4, 4, 368, 144, 4},     {80, 80, 4, 4, 456, 192, 4},     {88, 88, 4, 4, 576, 224, 4},     {96, 96, 4, 4, 696, 272, 4},
    {104, 104, 4, 4, 816, 336, 6},   {120, 120, 6, 6, 1050, 408, 6},  {132, 132, 6, 6, 1304, 496, 8},  {144, 144, 6, 6, 1558, 620, 10}, {8, 18, 1, 1, 5, 7, 1},
    {8, 32, 1, 2, 10, 11, 1},        {12, 26, 1, 1, 16, 14, 1},       {12, 36, 1, 2, 22, 18, 1},       {16, 36, 1, 2, 32, 24, 1},       {16, 48, 1, 2, 49, 28, 1},
};
enum { SIZE_COUNT = sizeof SIZES / sizeof *SIZES };

// ---- Where the bits of the words lie (annex F), in the code without the borders of its fields ----
typedef struct { int rows, columns; int16_t *word; uint8_t *bit; } Places;  // word -1: none
static void put(Places *p, int row, int column, int word, int bit) {
  if (row < 0) row += p->rows, column += 4 - (p->rows + 4) % 8;
  if (column < 0) column += p->columns, row += 4 - (p->columns + 4) % 8;
  p->word[row * p->columns + column] = (int16_t)word, p->bit[row * p->columns + column] = (uint8_t)(8 - bit);
}
static void shape(Places *p, int row, int column, int word) {
  static const int8_t AT[8][2] = {{-2, -2}, {-2, -1}, {-1, -2}, {-1, -1}, {-1, 0}, {0, -2}, {0, -1}, {0, 0}};
  for (int i = 0; i < 8; i++) put(p, row + AT[i][0], column + AT[i][1], word, i + 1);
}
static void corner(Places *p, int which, int word) {  // four ways to go round it; places below 0 count from the other end
  static const int8_t AT[4][8][2] = {{{-1, 0}, {-1, 1}, {-1, 2}, {0, -2}, {0, -1}, {1, -1}, {2, -1}, {3, -1}},
                                     {{-3, 0}, {-2, 0}, {-1, 0}, {0, -4}, {0, -3}, {0, -2}, {0, -1}, {1, -1}},
                                     {{-3, 0}, {-2, 0}, {-1, 0}, {0, -2}, {0, -1}, {1, -1}, {2, -1}, {3, -1}},
                                     {{-1, 0}, {-1, -1}, {0, -3}, {0, -2}, {0, -1}, {1, -3}, {1, -2}, {1, -1}}};
  for (int i = 0; i < 8; i++) {
    int r = AT[which][i][0], c = AT[which][i][1];
    put(p, r < 0 ? r + p->rows : r, c < 0 ? c + p->columns : c, word, i + 1);
  }
}
static void lay_out(Places *p) {
  int word = 0, row = 4, column = 0, rows = p->rows, columns = p->columns;
  for (int i = 0; i < rows * columns; i++) p->word[i] = -1;
  do {
    if (row == rows && !column) corner(p, 0, word++);
    if (row == rows - 2 && !column && columns % 4) corner(p, 1, word++);
    if (row == rows - 2 && !column && columns % 8 == 4) corner(p, 2, word++);
    if (row == rows + 4 && column == 2 && columns % 8 == 0) corner(p, 3, word++);
    for (; row >= 0 && column < columns; row -= 2, column += 2)
      if (row < rows && column >= 0 && p->word[row * columns + column] < 0) shape(p, row, column, word++);
    row++, column += 3;
    for (; row < rows && column >= 0; row += 2, column -= 2)
      if (row >= 0 && column < columns && p->word[row * columns + column] < 0) shape(p, row, column, word++);
    row += 3, column++;
  } while (row < rows || column < columns);
}

// ---- The message ----
typedef struct { ApxCode *c; int charset; bool high; } Out;
static void letter(Out *o, int v) {
  uint8_t byte = (uint8_t)(v + (o->high ? 128 : 0));
  o->high = false;
  apx_code_put(o->c, o->charset, &byte, 1);
}
bool apx_matrix_message(ApxCode *c, const uint8_t *w, int n) {
  Out o = {c, 0, false};
  int at = 0;
  const char *end = "";
  while (at < n) {
    int v = w[at++];
    if (!v) return false;
    if (v <= 128) letter(&o, v - 1);
    else if (v == 129) break;  // filling
    else if (v <= 229) letter(&o, '0' + (v - 130) / 10), letter(&o, '0' + (v - 130) % 10);
    else if (v == 230 || v == 239 || v == 238) {  // three letters in two words: C40, Text, X12
      int shift = 0;
      while (at + 1 < n && w[at] != 254) {
        int all = w[at] * 256 + w[at + 1] - 1, three[3] = {all / 1600, all / 40 % 40, all % 40};
        if (all < 0 || three[0] > 39) return false;
        at += 2;
        for (int i = 0; i < 3; i++) {
          int k = three[i], base = v == 239 ? 'a' : 'A';
          if (v == 238) letter(&o, k < 4 ? "\r*> "[k] : k < 14 ? '0' + k - 4 : 'A' + k - 14);
          else if (!shift && k < 3) shift = k + 1;
          else {
            if (!shift) letter(&o, k == 3 ? ' ' : k < 14 ? '0' + k - 4 : base + k - 14);
            else if (shift == 1 && k < 32) letter(&o, k);
            else if (shift == 2 && k < 27) letter(&o, k < 15 ? '!' + k : k < 22 ? ':' + k - 15 : '[' + k - 22);
            else if (shift == 2 && k == 27) letter(&o, 29);
            else if (shift == 2 && k == 30) o.high = true;
            else if (shift == 3 && k < 32) letter(&o, v == 230 ? 96 + k : !k ? '`' : k < 27 ? 'A' + k - 1 : '{' + k - 27);
            else return false;
            shift = 0;
          }
        }
      }
      if (at < n && w[at] == 254) at++;
    } else if (v == 240) {  // EDIFACT: four letters in three words
      bool more = true;
      while (more && at + 2 < n) {
        int all = w[at] << 16 | w[at + 1] << 8 | w[at + 2], used = 3;
        for (int i = 0; i < 4 && more; i++) {
          int k = all >> (18 - 6 * i) & 63;
          if (k == 31) more = false, used = i < 3 ? i + 1 : 3;
          else letter(&o, k & 32 ? k : k | 64);
        }
        at += used;
      }
    } else if (v == 231) {  // bytes, each mixed with a number that depends on its place
#define BYTE() (at++, (uint8_t)(w[at - 1] - (149 * at % 255 + 1)))
      if (at >= n) return false;
      int count = BYTE();
      if (!count) count = n - at;
      else if (count >= 250) {
        if (at >= n) return false;
        int low = BYTE();
        count = 250 * (count - 249) + low;
      }
      if (count > n - at) return false;
      for (; count > 0; count--) {
        int byte = BYTE();
        letter(&o, byte);
      }
    } else if (v == 232) {
      if (at == 1 || (at == 5 && w[0] == 233)) c->gs1 = true;
      else letter(&o, 29);
    } else if (v == 233) {  // one of several
      if (at != 1 || n < 4) return false;
      c->sequence = w[at] >> 4, c->total = 17 - (w[at] & 15), c->parity = w[at + 1] << 8 | w[at + 2];
      at += 3;
    } else if (v == 235) o.high = true;
    else if ((v == 236 || v == 237) && at == 1) {  // what goes around the message by ISO/IEC 15434
      apx_code_put(c, 0, v == 236 ? "[)>\x1e" "05\x1d" : "[)>\x1e" "06\x1d", 7);
      end = "\x1e\x04";
    } else if (v == 241) {
      if (at >= n) return false;
      int a = w[at++];
      if (a < 128) o.charset = a - 1;
      else {
        int more = a < 192 ? 1 : 2;
        if (at + more > n) return false;
        o.charset = more == 1 ? (a - 128) * 254 + w[at] - 1 + 127 : (a - 192) * 64516 + (w[at] - 1) * 254 + w[at + 1] - 1 + 16383;
        at += more;
      }
    } else if (v != 234) return false;
  }
  if (*end) apx_code_put(c, 0, end, 2);
  return true;
}

// ---- The picture ----
static float dark(const ApxScan *s, const ApxMap *m, double column, double row) {
  ApxDot p = apx_map(m, column + 0.5, row + 0.5);
  return apx_scan_at(s, p.x, p.y);
}
static bool map_of(const Size *z, const ApxDot corner[4], ApxMap *m) {
  return apx_map_fit((const ApxDot[4]){{0, 0}, {z->columns, 0}, {z->columns, z->rows}, {0, z->rows}}, corner, 4, m);
}
// How well the borders of all fields are where the corners put them, up to 1.
static double fits(const ApxScan *s, const Size *z, const ApxDot corner[4]) {
  ApxMap m;
  if (!map_of(z, corner, &m)) return -1;
  int high = z->rows / z->down, wide = z->columns / z->across;
  double all = 0;
#define SEE(column, row, want) all += fmax(-1, fmin(1, (double)dark(s, &m, column, row) / 24)) * ((want) ? 1 : -1)
  for (int f = 0; f < z->down; f++)
    for (int x = 0; x < z->columns; x++) {
      SEE(x, f * high, x % 2 == 0);
      SEE(x, f * high + high - 1, true);
    }
  for (int f = 0; f < z->across; f++)
    for (int y = 0; y < z->rows; y++) {
      SEE(f * wide, y, true);
      SEE(f * wide + wide - 1, y, y % 2 == 1);
    }
  return all / (2 * (z->down * z->columns + z->across * z->rows));
}
static bool read_words(const ApxScan *s, const Size *z, const ApxDot corner[4], ApxCode *c) {
  ApxMap m;
  if (!map_of(z, corner, &m)) return false;
  int high = z->rows / z->down, wide = z->columns / z->across, count = z->data + z->checks;
  Places p = {z->rows - 2 * z->down, z->columns - 2 * z->across, NULL, NULL};
  size_t cells = (size_t)(p.rows * p.columns);
  uint8_t *words = calloc((size_t)count, 1);
  p.word = malloc(cells * sizeof *p.word), p.bit = malloc(cells);
  if (!words || !p.word || !p.bit) abort();
  lay_out(&p);
  for (int y = 0; y < p.rows; y++)
    for (int x = 0; x < p.columns; x++) {
      int word = p.word[y * p.columns + x];
      if (word < 0 || word >= count) continue;
      if (dark(s, &m, x + 1 + x / (wide - 2) * 2, y + 1 + y / (high - 2) * 2) > 0) words[word] |= (uint8_t)(1 << p.bit[y * p.columns + x]);
    }
  // In the largest size two of the blocks are a word shorter. Whether the words of correction are dealt out from the first block on or go on
  // from there, writers do not agree.
  bool good = false;
  int checks = z->checks / z->blocks, odd = z->data % z->blocks;
  for (int first = 0; !good && first <= odd; first += odd ? odd : 1) {
    uint8_t right[1558];
    good = true;
    for (int b = 0; b < z->blocks && good; b++) {
      uint16_t block[256];
      int n = 0;
      for (int i = b; i < z->data; i += z->blocks) block[n++] = words[i];
      for (int i = (b - first + z->blocks) % z->blocks; i < z->checks; i += z->blocks) block[n++] = words[z->data + i];
      good = apx_rs_correct(block, n, checks, 8, 0x12D, 1) >= 0;
      for (int i = b, k = 0; i < z->data; i += z->blocks) right[i] = (uint8_t)block[k++];
    }
    if (good) memcpy(words, right, z->data);
  }
  if (good && (good = apx_matrix_message(c, words, z->data) && c->length)) {
    c->kind = APX_CODE_MATRIX, c->rows = z->rows, c->columns = z->columns;
    c->words = words, c->word_count = z->data;
    memcpy(c->corner, corner, sizeof c->corner);
    words = NULL;
  }
  free(words), free(p.word), free(p.bit);
  return good;
}

static double part_dark(const ApxScan *s, ApxDot a, ApxDot b) {
  int n = (int)hypot(b.x - a.x, b.y - a.y) + 1, some = 0;
  for (int i = 0; i <= n; i++) some += apx_scan_at(s, a.x + (b.x - a.x) * i / n, a.y + (b.y - a.y) * i / n) > 0;
  return some / (n + 1.0);
}
static ApxDot turned(double x, double y, double angle) { return (ApxDot){x * cos(angle) - y * sin(angle), x * sin(angle) + y * cos(angle)}; }
// From `at`, in the direction (x, y) and around that: the first line, going outwards, that is past everything dark.
static bool past(const ApxScan *s, ApxDot at, double x, double y, double out, ApxDot *way) {
  for (double a = -25; a <= 25; a += 0.25) {
    *way = turned(x, y, out * a * M_PI / 180);
    if (part_dark(s, at, (ApxDot){at.x + way->x, at.y + way->y}) < 0.06) return true;
  }
  return false;
}
// The two dark sides go from `c` to `a`, upwards when the code stands, and to `b`.
static bool read_from(ApxScan *s, ApxDot a, ApxDot c, ApxDot b) {
  double up = hypot(a.x - c.x, a.y - c.y), right = hypot(b.x - c.x, b.y - c.y);
  ApxDot top, side;
  // From just outside the ends of the dark sides.
  ApxDot over = {a.x + (a.x - c.x) / up * 0.7, a.y + (a.y - c.y) / up * 0.7}, beside = {b.x + (b.x - c.x) / right * 0.7, b.y + (b.y - c.y) / right * 0.7};
  if (!past(s, over, b.x - c.x, b.y - c.y, -1, &top) || !past(s, beside, a.x - c.x, a.y - c.y, 1, &side)) return false;
  double cross = top.x * side.y - top.y * side.x;
  if (fabs(cross) < up * right * 0.3) return false;
  double t = ((beside.x - over.x) * side.y - (beside.y - over.y) * side.x) / cross;
  const ApxDot last = {over.x + top.x * t, over.y + top.y * t};
  // For each size, the fourth corner somewhere about there.
  double score[SIZE_COUNT];
  ApxDot fourth[SIZE_COUNT];
  for (int i = 0; i < SIZE_COUNT; i++) {
    const Size *z = &SIZES[i];
    double shape = up / right / z->rows * z->columns;
    score[i] = -1;
    if (shape < 0.65 || shape > 1.55 || right < z->columns * 0.9 || up < z->rows * 0.9) continue;
    for (int k = 0; k < 49; k++) {
      double u = (k % 7 - 4) * 0.5 / z->columns, v = (k / 7 - 4) * 0.5 / z->rows;
      ApxDot d = {last.x + u * (b.x - c.x) + v * (a.x - c.x), last.y + u * (b.y - c.y) + v * (a.y - c.y)};
      double now = fits(s, z, (const ApxDot[4]){a, d, b, c});
      if (now > score[i]) score[i] = now, fourth[i] = d;
    }
  }
  for (int tries = 0; tries < 4; tries++) {
    int best = 0;
    for (int i = 1; i < SIZE_COUNT; i++) if (score[i] > score[best]) best = i;
    double now = score[best];
    if (now < 0.15) return false;
    score[best] = -1;
    const Size *z = &SIZES[best];
    ApxDot corner[4] = {a, fourth[best], b, c};
    double one = fmin(up / z->rows, right / z->columns);
    for (double step = one * 0.6; step > one * 0.03; step /= 2)  // moves the corners as long as that helps
      for (int round = 0; round < 4; round++) {
        bool moved = false;
        for (int i = 0; i < 16; i++) {
          ApxDot before = corner[i / 4];
          double d = i & 1 ? step : -step;
          if (i & 2) corner[i / 4].x += d;
          else corner[i / 4].y += d;
          double then = fits(s, z, corner);
          if (then > now) now = then, moved = true;
          else corner[i / 4] = before;
        }
        if (!moved) break;
      }
    if (now < 0.55) continue;
    ApxCode *code = calloc(1, sizeof *code);
    if (!code) abort();
    if (read_words(s, z, corner, code)) return apx_scan_add(s, code), true;
    apx_codes_free(code);
  }
  return false;
}

typedef struct { int y, from, to, up; } Run;  // dark pixels beside each other; `up`: another run of the same shape
static int root(Run *r, int i) {
  while (r[i].up != i) i = r[i].up = r[r[i].up].up;
  return i;
}
static double turn(ApxDot a, ApxDot b, ApxDot c) { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x); }
static double off(ApxDot p, ApxDot a, ApxDot b) { return fabs(turn(a, b, p)) / fmax(hypot(b.x - a.x, b.y - a.y), 1e-9); }

static void shape_found(ApxScan *s, ApxStacked *bars, const ApxDot *left, const ApxDot *right, int n) {  // the ends of its rows, from the top
  ApxDot *hull = malloc((size_t)(2 * n + 2) * sizeof *hull);
  if (!hull) abort();
  int m = 0;
  for (int i = 0; i < n; i++) {  // down the right side, up the left: clockwise as one sees it
    while (m > 1 && turn(hull[m - 2], hull[m - 1], right[i]) <= 0) m--;
    hull[m++] = right[i];
  }
  int base = m;
  for (int i = n - 1; i >= 0; i--) {
    while (m > base && turn(hull[m - 2], hull[m - 1], left[i]) <= 0) m--;
    hull[m++] = left[i];
  }
  // Sides that hardly bend are one.
  double size = hypot(hull[0].x - hull[base - 1].x, hull[0].y - hull[base - 1].y);
  for (int i = 0; i < m; i++) size = fmax(size, hypot(hull[i].x - hull[0].x, hull[i].y - hull[0].y));
  while (m > 3) {
    int least = 0;
    double by = INFINITY;
    for (int i = 0; i < m; i++) {
      double d = off(hull[i], hull[(i + m - 1) % m], hull[(i + 1) % m]);
      if (d < by) by = d, least = i;
    }
    if (by > size * 0.012 + 1) break;
    memmove(hull + least, hull + least + 1, (size_t)(m - least - 1) * sizeof *hull);
    m--;
  }
  // Where pixels have cut a corner off, the sides beside the cut meet again.
  for (int i = 0; m > 3 && i < m;) {
    ApxDot p = hull[(i + m - 1) % m], q = hull[i], r = hull[(i + 1) % m], t = hull[(i + 2) % m];
    double cut = hypot(r.x - q.x, r.y - q.y), ax = q.x - p.x, ay = q.y - p.y, bx = t.x - r.x, by = t.y - r.y, cross = ax * by - ay * bx;
    double k = ((r.x - q.x) * by - (r.y - q.y) * bx) / (cross ? cross : 1e-9), far = k * hypot(ax, ay);
    if (cut > 4 + 0.02 * size || !(far >= 0 && far <= cut * 2)) {
      i++;
      continue;
    }
    hull[i] = far <= cut * 0.8 ? (ApxDot){q.x + ax * k, q.y + ay * k} : (ApxDot){(q.x + r.x) / 2, (q.y + r.y) / 2};
    int gone = (i + 1) % m;
    memmove(hull + gone, hull + gone + 1, (size_t)(m - gone - 1) * sizeof *hull);
    m--;
    i = 0;
  }
  if (s->kinds & APX_CODE_PDF417) apx_stacked_bar(bars, s, hull, m);
  for (int i = 0; (s->kinds & APX_CODE_MATRIX) && m <= 12 && i < m; i++) {
    ApxDot b = hull[(i + m - 1) % m], c = hull[i], a = hull[(i + 1) % m];  // clockwise: along the lower side to the left, then up
    double up = hypot(a.x - c.x, a.y - c.y), across = hypot(b.x - c.x, b.y - c.y), bend = turn(b, c, a) / (up * across);
    if (up < 7 || across < 7 || bend < 0.6 || up > across * 1.6 || across > up * 6) continue;
    // Both sides are dark all along, just inside.
    double in = 0.5 + 0.002 * size;
    ApxDot u = {(a.x - c.x) / up * in, (a.y - c.y) / up * in}, r = {(b.x - c.x) / across * in, (b.y - c.y) / across * in};
    if (part_dark(s, (ApxDot){c.x + u.x + r.x, c.y + u.y + r.y}, (ApxDot){a.x - u.x + r.x, a.y - u.y + r.y}) < 0.9) continue;
    if (part_dark(s, (ApxDot){c.x + u.x + r.x, c.y + u.y + r.y}, (ApxDot){b.x + u.x - r.x, b.y + u.y - r.y}) < 0.9) continue;
    if (read_from(s, a, c, b)) break;
  }
  free(hull);
}

void apx_scan_shapes(ApxScan *s) {
  ApxStacked bars = {0};
  int count = 0, room = 4096, before = 0, here = 0;
  Run *run = malloc((size_t)room * sizeof *run);
  if (!run) abort();
  for (int y = 0; y < s->h; y++) {
    const float *line = s->dark + (long)y * s->w;
    int above = before;
    before = here = count;
    for (int x = 0; x < s->w; x++) {
      if (line[x] <= 0) continue;
      int from = x;
      while (x < s->w && line[x] > 0) x++;
      if (count == room) {
        run = realloc(run, (size_t)(room *= 2) * sizeof *run);
        if (!run) abort();
      }
      run[count] = (Run){y, from, x, count};
      while (above < here && run[above].to < from) above++;
      for (int k = above; k < here && run[k].from <= x; k++) {  // corners count as touching
        int a = root(run, k), b = root(run, count);
        if (a < b) run[b].up = a;
        else run[a].up = b;
      }
      count++;
    }
  }
  // The rows of each shape together, in their order.
  int *next = malloc((size_t)(count + 1) * sizeof *next), *last = malloc((size_t)(count + 1) * sizeof *last);
  ApxDot *ends = malloc((size_t)(s->h + 1) * 4 * sizeof *ends);
  if (!next || !last || !ends) abort();
  for (int i = 0; i < count; i++) {
    int r = root(run, i);
    next[i] = -1;
    if (r != i) next[last[r]] = i;
    last[r] = i;
  }
  ApxDot *left = ends, *right = ends + 2 * (s->h + 1);
  for (int i = 0; i < count; i++) {
    if (run[i].up != i) continue;
    int n = 0, low = run[i].from, high = run[i].to, tall = run[last[i]].y - run[i].y + 1;
    for (int k = i; k >= 0; k = next[k]) {
      if (run[k].from < low) low = run[k].from;
      if (run[k].to > high) high = run[k].to;
    }
    if (tall < 7 || high - low < 7) continue;
    double x = (low + high) / 2.0, y = run[i].y + tall / 2.0;
    if (apx_scan_covered(s, APX_CODE_ALL, x, y)) continue;
    for (int k = i; k >= 0;) {
      int row = run[k].y, from = run[k].from, to = run[k].to;
      for (; k >= 0 && run[k].y == row; k = next[k]) from = run[k].from < from ? run[k].from : from, to = run[k].to > to ? run[k].to : to;
      left[n] = (ApxDot){from, row}, right[n++] = (ApxDot){to, row};
      left[n] = (ApxDot){from, row + 1}, right[n++] = (ApxDot){to, row + 1};
    }
    shape_found(s, &bars, left, right, n);
  }
  free(run), free(next), free(last), free(ends);
  apx_stacked_read(&bars, s);
}
