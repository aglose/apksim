// Aztec codes (ISO/IEC 24778): rings around the middle, a line about it that says how large the code is, and the data in layers of two
// modules that go round.
#include "Scan.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  const ApxScan *s;
  ApxMap map;  // from modules, with (0, 0) as the middle of the one in the middle
  int turns;   // quarters by which the code is turned
} Grid;
static bool dark(const Grid *g, int x, int y) {
  for (int i = 0; i < g->turns; i++) {
    int t = x;
    x = -y, y = t;
  }
  ApxDot p = apx_map(&g->map, x, y);
  return apx_scan_at(g->s, p.x, p.y) > 0;
}
// How many modules of the ring at this distance have the colour.
static double ring(const Grid *g, int r, bool want) {
  int right = 0;
  for (int i = -r; i < r; i++) right += (dark(g, i, -r) == want) + (dark(g, r, i) == want) + (dark(g, -i, r) == want) + (dark(g, -r, -i) == want);
  return right / (8.0 * r);
}

// Seven stripes of one module each around a dark place: the inner rings.
static bool stripes(const float *edge, int i) {
  double one = (edge[i + 7] - edge[i]) / 7;
  for (int k = 0; k < 7; k++) if (fabs(edge[i + k + 1] - edge[i + k] - one) > one * 0.5 + 0.3) return false;
  return true;
}
static bool upright(const ApxScan *s, double x, double *y, double size) {  // the same from top to bottom
  float edge[8];
  int at = 0;
  for (int way = -1; way <= 1; way += 2) {
    double d = 0;
    float before = apx_scan_at(s, x, *y);
    if (before <= 0) return false;
    int n = 0;
    for (d = 0.5; d < size * 1.6 + 2 && n < 4; d += 0.5) {
      float now = apx_scan_at(s, x, *y + way * d);
      if ((now > 0) != (before > 0)) {
        double e = *y + way * (d - 0.5 * (double)(now / (now - before)));
        edge[way < 0 ? 3 - n : 4 + n] = (float)e;
        n++;
      }
      before = now;
    }
    if (n < 4) return false;
    at += n;
  }
  if (at != 8 || !stripes(edge, 0)) return false;
  *y = (edge[3] + edge[4]) / 2;
  return true;
}

// ---- The message ----

typedef struct { const uint8_t *bits; int count, at; } Bits;
static int take(Bits *b, int n) {
  if (b->at + n > b->count) return -1;
  int v = 0;
  for (; n > 0; n--) v = v << 1 | b->bits[b->at++];
  return v;
}
enum { UPPER, LOWER, MIXED, DIGIT, PUNCT };
static bool read_message(ApxCode *c, const uint8_t *bits, int count) {
  static const char *const PUNCTS[32] = {0, "\r", "\r\n", ". ", ", ", ": ", "!", "\"", "#", "$", "%", "&", "'", "(", ")", "*", "+", ",", "-", ".", "/",
                                         ":", ";", "<", "=", ">", "?", "[", "]", "{", "}", 0};
  static const char MIX[28] = {0, ' ', 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 27, 28, 29, 30, 31, '@', '\\', '^', '_', '`', '|', '~', 127};
  Bits b = {bits, count, 0};
  int set = UPPER, shift = -1, charset = 0;
  for (;;) {
    // The filling, less than a word of ones. It looks like the beginning of 31 bytes when a word has 12 bits.
    if (count - b.at < 12) {
      int ones = b.at;
      while (ones < count && bits[ones]) ones++;
      if (ones == count) return true;
    }
    int now = shift >= 0 ? shift : set, v = take(&b, now == DIGIT ? 4 : 5);
    shift = -1;
    if (v < 0) return true;
    if (now != PUNCT && now != DIGIT && v == 31) {  // bytes
      int n = take(&b, 5);
      if (!n) n = (n = take(&b, 11)) < 0 ? -1 : n + 31;
      if (n < 0) return true;
      for (int i = 0; i < n; i++) {
        int byte = take(&b, 8);
        if (byte < 0) return false;
        apx_code_put(c, charset, (const uint8_t[]){(uint8_t)byte}, 1);
      }
      continue;
    }
    char one = 0;
    switch (now) {
      case UPPER:
      case LOWER:
        if (!v) shift = PUNCT;
        else if (v == 28 && now == UPPER) set = LOWER;
        else if (v == 28) shift = UPPER;
        else if (v == 29) set = MIXED;
        else if (v == 30) set = DIGIT;
        else one = v == 1 ? ' ' : (char)((now == UPPER ? 'A' : 'a') + v - 2);
        break;
      case MIXED:
        if (!v) shift = PUNCT;
        else if (v == 28) set = LOWER;
        else if (v == 29) set = UPPER;
        else if (v == 30) set = PUNCT;
        else one = MIX[v];
        break;
      case DIGIT:
        if (!v) shift = PUNCT;
        else if (v == 14) set = UPPER;
        else if (v == 15) shift = UPPER;
        else one = v == 1 ? ' ' : v == 12 ? ',' : v == 13 ? '.' : (char)('0' + v - 2);
        break;
      default:
        if (v == 31) set = UPPER;
        else if (v) apx_code_put(c, charset, PUNCTS[v], strlen(PUNCTS[v]));
        else {  // FNC1, or the number of the characters from here on
          int n = take(&b, 3);
          if (n < 0) return true;
          if (n == 7) return false;
          if (!n && !c->length && !c->gs1) c->gs1 = true;  // before everything else
          else if (!n) apx_code_put(c, charset, "\x1d", 1);
          for (int k = charset * !n; n > 0; n--) {
            int d = take(&b, 4);
            if (d < 2 || d > 11) return false;
            charset = k = k * 10 + d - 2;
          }
        }
    }
    if (one) apx_code_put(c, charset, &one, 1);
  }
}

static bool read_data(const Grid *g, ApxCode *c) {
  int layers = c->layers, base = (c->compact ? 11 : 14) + layers * 4, total = ((c->compact ? 88 : 112) + 16 * layers) * layers;
  int size = layers <= 2 ? 6 : layers <= 8 ? 8 : layers <= 22 ? 10 : 12, poly = size == 6 ? 0x43 : size == 8 ? 0x12D : size == 10 ? 0x409 : 0x1069;
  int place[160], count = total / size;
  if (c->data_words >= count) return false;
  for (int i = 0; i < base; i++) {
    if (c->compact) place[i] = i - base / 2;
    else {  // every sixteenth line is only there for the alignment
      int half = base / 2, k = i < half ? half - 1 - i : i - half, off = k + k / 15 + 1;
      place[i] = i < half ? -off : off;
    }
  }
  uint8_t *bits = calloc((size_t)total, 1), *plain = malloc((size_t)total);
  uint16_t *words = calloc((size_t)count, sizeof *words);
  if (!bits || !plain || !words) abort();
  for (int layer = 0, at = 0; layer < layers; layer++) {
    int row = (layers - layer) * 4 + (c->compact ? 9 : 12), low = layer * 2, high = base - 1 - layer * 2;
    for (int j = 0; j < row; j++)
      for (int k = 0; k < 2; k++) {
        bits[at + j * 2 + k] = dark(g, place[low + k], place[low + j]);
        bits[at + row * 2 + j * 2 + k] = dark(g, place[low + j], place[high - k]);
        bits[at + row * 4 + j * 2 + k] = dark(g, place[high - k], place[high - j]);
        bits[at + row * 6 + j * 2 + k] = dark(g, place[high - j], place[low + k]);
      }
    at += row * 8;
  }
  for (int i = 0; i < count; i++)
    for (int k = 0; k < size; k++) words[i] = (uint16_t)(words[i] << 1 | bits[total % size + i * size + k]);
  bool good = apx_rs_correct(words, count, count - c->data_words, size, poly, 1) >= 0;
  int n = 0, ones = (1 << size) - 1;
  for (int i = 0; good && i < c->data_words; i++) {  // no word is all light or all dark: one that would be has another bit at its end
    int v = words[i];
    if (!v || v == ones) good = false;
    int from = size - 1, to = v == 1 || v == ones - 1 ? 1 : 0;
    for (int k = from; k >= to; k--) plain[n++] = v >> k & 1;
  }
  if (good) {
    c->word_count = (size_t)(c->data_words * size + 7) / 8;
    c->words = calloc(c->word_count, 1);
    if (!c->words) abort();
    for (int i = 0; i < c->data_words * size; i++) c->words[i / 8] |= (uint8_t)((words[i / size] >> (size - 1 - i % size) & 1) << (7 - i % 8));
    good = read_message(c, plain, n) && c->length;
  }
  free(bits), free(plain), free(words);
  return good;
}

// The line around the rings: its corners say how the code is turned, its bits how many layers and words there are.
static bool read_mode(Grid *g, ApxCode *c) {
  int r = c->compact ? 5 : 7, part = c->compact ? 7 : 10;
  const int at[12][3] = {{-r, -r, 1}, {1 - r, -r, 1}, {-r, 1 - r, 1}, {r, -r, 1}, {r, 1 - r, 1}, {r - 1, -r, 0},
                         {r, r, 0}, {r, r - 1, 1}, {r - 1, r, 0}, {-r, r, 0}, {1 - r, r, 0}, {-r, r - 1, 0}};
  int best = 0, turns = 0;
  for (g->turns = 0; g->turns < 4; g->turns++) {
    int right = 0;
    for (int i = 0; i < 12; i++) right += dark(g, at[i][0], at[i][1]) == at[i][2];
    if (right > best) best = right, turns = g->turns;
  }
  g->turns = turns;
  if (best < 10) return false;
  uint16_t words[10] = {0};
  for (int side = 0, n = 0; side < 4; side++)
    for (int i = 0; i < part; i++, n++) {
      int o = c->compact ? i - 3 : i - 5 + i / 5;
      const int x[4] = {o, r, -o, -r}, y[4] = {-r, o, r, -o};
      words[n / 4] = (uint16_t)(words[n / 4] << 1 | dark(g, x[side], y[side]));
    }
  int data = c->compact ? 2 : 4;
  if (apx_rs_correct(words, part, part - data, 4, 0x13, 1) < 0) return false;
  int v = 0;
  for (int i = 0; i < data; i++) v = v << 4 | words[i];
  c->layers = (c->compact ? v >> 6 : v >> 11) + 1;
  c->data_words = (c->compact ? v & 63 : v & 2047) + 1;
  return true;
}

// The lines through the middle of a large code are dark and light by turns up to its edge. Following them outwards from the rings makes
// up for what the rings, being small, say too roughly of a slant.
static void follow(Grid *g, const ApxDot *from, const ApxDot *to, int half) {
  enum { MOST = 4 + 4 * 80 };
  ApxDot a[MOST], b[MOST];
  int n = 4;
  memcpy(a, from, 4 * sizeof *a), memcpy(b, to, 4 * sizeof *b);
  for (int k = 7; k < half; k++) {  // the edge between the modules k and k + 1
    for (int d = 0; d < 4 && n < MOST; d++) {
      int u = d == 0 ? 1 : d == 1 ? -1 : 0, v = d == 2 ? 1 : d == 3 ? -1 : 0;
      double best = 9, was = 0;
      for (int i = -10; i <= 10; i++) {
        ApxDot p = apx_map(&g->map, u * (k + 0.5 + i * 0.05), v * (k + 0.5 + i * 0.05));
        double value = apx_scan_at(g->s, p.x, p.y) * (k % 2 ? -1 : 1);  // from dark to light when k is even
        if (i > -10 && was > 0 && value <= 0) {
          double t = (i - value / (value - was)) * 0.05;
          if (fabs(t) < fabs(best)) best = t;
        }
        was = value;
      }
      if (best > 0.5) continue;
      a[n] = (ApxDot){u * (k + 0.5), v * (k + 0.5)};
      b[n++] = apx_map(&g->map, u * (k + 0.5 + best), v * (k + 0.5 + best));
    }
    ApxMap map;
    if (apx_map_fit(a, b, n, &map)) g->map = map;
  }
}

static bool read_around(ApxScan *s, double x, double y, double size) {
  for (int full = 0; full < 2; full++) {
    ApxCode *c = calloc(1, sizeof *c);
    if (!c) abort();
    c->kind = APX_CODE_AZTEC, c->compact = !full;
    Grid g = {.s = s};
    ApxDot from[4], to[4];
    // The outer edge of a ring that is light all round, so that nothing touches it: the third, or the fifth of the large kind.
    double r = full ? 5.5 : 3.5;
    bool good = apx_ring_corners(s, x, y, full ? 6 : 4, size * r / 3.5, to);
    for (int i = 0; i < 4; i++) from[i] = (ApxDot){i == 0 || i == 3 ? r : -r, i < 2 ? r : -r};  // the rays go round from the right by the bottom
    good = good && apx_map_fit(from, to, 4, &g.map) && ring(&g, 1, false) > 0.8 && ring(&g, 2, true) > 0.8 && ring(&g, 3, false) > 0.8 && ring(&g, 4, true) > 0.8;
    if (full) good = good && ring(&g, 5, false) > 0.8 && ring(&g, 6, true) > 0.8;
    if (good && read_mode(&g, c)) {
      if (full) follow(&g, from, to, 7 + 2 * c->layers + (2 * c->layers + 6) / 15);
      if (read_data(&g, c)) {
        double half = c->compact ? 5.5 + 2 * c->layers : 7.5 + 2 * c->layers + (2 * c->layers + 6) / 15;
        const double cx[4] = {-half, half, half, -half}, cy[4] = {-half, -half, half, half};
        for (int i = 0; i < 4; i++) {
          double u = cx[i], v = cy[i];
          for (int k = 0; k < g.turns; k++) {
            double t = u;
            u = -v, v = t;
          }
          c->corner[i] = apx_map(&g.map, u, v);
        }
        apx_scan_add(s, c);
        return true;
      }
    }
    apx_codes_free(c);
  }
  return false;
}

void apx_scan_aztec(ApxScan *s) {
  float *edge = malloc(((size_t)s->w + 2) * sizeof *edge);
  if (!edge) abort();
  int tries = 0;
  for (int row = 0; row < s->h && tries < 4000; row += s->h / 1500 + 1) {
    const float *line = s->dark + (long)row * s->w;
    int n = 0;
    for (int x = 0; x <= s->w; x++) {
      float a = x ? line[x - 1] : -64, b = x < s->w ? line[x] : -64;
      if ((a > 0) != (b > 0)) edge[n++] = (float)x - 0.5f + a / (a - b);
    }
    for (int i = 1; i + 7 < n && tries < 4000; i += 2) {  // begins with a light stripe
      if (!stripes(edge, i)) continue;
      double x = (edge[i + 3] + edge[i + 4]) / 2, y = row + 0.5, size = edge[i + 7] - edge[i];
      if (apx_scan_covered(s, APX_CODE_AZTEC, x, y) || !upright(s, x, &y, size)) continue;
      tries++;
      read_around(s, x, y, size);
    }
  }
  free(edge);
}
