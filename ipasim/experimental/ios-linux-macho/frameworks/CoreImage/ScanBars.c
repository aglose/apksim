// Codes of bars: Code 128 (ISO/IEC 15417), EAN and UPC (ISO/IEC 15420), Code 39 (ISO/IEC 16388), Code 93, interleaved 2 of 5 (ISO/IEC 16390)
// and Codabar. Many lines are laid through the picture; what several of them read alike is a code.
#include "Scan.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  const float *edge;  // where the colour changes: dark begins at the even ones
  int count, kind;
  char text[260];
  int length, end;    // the edge at which the code ends
  bool gs1;
} Line;

static double wide(const Line *l, int i) { return l->edge[i + 1] - l->edge[i]; }
// The light before and after has to be so many modules wide, or go to the edge of the picture.
static bool quiet(const Line *l, int from, int to, double least) {
  return (!from || wide(l, from - 1) >= least) && (to >= l->count - 1 || wide(l, to) >= least);
}
// How badly `n` elements from i on fit widths that are digits, in modules each on average; 9 when one is far off.
static double misfit(const Line *l, int i, const char *widths, int n) {
  double all = 0, want = 0, off = 0;
  for (int k = 0; k < n; k++) all += wide(l, i + k), want += widths[k] - '0';
  double one = all / want;
  if (one <= 0) return 9;
  for (int k = 0; k < n; k++) {
    double d = fabs(wide(l, i + k) / one - (widths[k] - '0'));
    if (d > 0.75) return 9;
    off += d;
  }
  return off / n;
}
// The one of the table, from `first` on, that fits the `n` elements from i on, or -1.
static int best_of(const Line *l, int i, const char *const *table, int first, int size, int n) {
  int best = -1;
  double least = 0.38;
  for (int k = first; k < size; k++) {
    double off = misfit(l, i, table[k], n);
    if (off < least) least = off, best = k;
  }
  return best;
}
static bool say(Line *l, int c) {
  if (l->length >= (int)sizeof l->text - 1) return false;
  l->text[l->length++] = (char)c;
  l->text[l->length] = 0;
  return true;
}

// ---- Code 128 ----
const char *const apx_code128_widths[107] = {
    "212222", "222122", "222221", "121223", "121322", "131222", "122213", "122312", "132212", "221213", "221312", "231212", "112232", "122132", "122231",
    "113222", "123122", "123221", "223211", "221132", "221231", "213212", "223112", "312131", "311222", "321122", "321221", "312212", "322112", "322211",
    "212123", "212321", "232121", "111323", "131123", "131321", "112313", "132113", "132311", "211313", "231113", "231311", "112133", "112331", "132131",
    "113123", "113321", "133121", "313121", "211331", "231131", "213113", "213311", "213131", "311123", "311321", "331121", "312113", "312311", "332111",
    "314111", "221411", "431111", "111224", "111422", "121124", "121421", "141122", "141221", "112214", "112412", "122114", "122411", "142112", "142211",
    "241211", "221114", "413111", "241112", "134111", "111242", "121142", "121241", "114212", "124112", "124211", "411212", "421112", "421211", "212141",
    "214121", "412121", "111143", "111341", "131141", "114113", "114311", "411113", "411311", "113141", "114131", "311141", "411131", "211412", "211214",
    "211232", "233111"};
static bool code128(Line *l, int i) {
  uint8_t v[256];
  int n = 0, at = i;
  for (; at + 6 < l->count; at += 6) {
    int k = best_of(l, at, apx_code128_widths, n ? 0 : 103, n ? 107 : 106, 6);
    if (k < 0 || n == 256 || (n && k >= 103 && k < 106)) return false;
    if (k == 106) break;
    v[n++] = (uint8_t)k;
  }
  if (n < 3 || at + 7 >= l->count || misfit(l, at, "2331112", 7) > 0.38 || !quiet(l, i, at + 7, wide(l, at + 6) * 2.5)) return false;
  int sum = v[0];
  for (int k = 1; k < n - 1; k++) sum += v[k] * k;
  if (sum % 103 != v[n - 1]) return false;
  int set = v[0] - 103, shift = -1;  // A, B, C
  bool high = false, highs = false;
  for (int k = 1; k < n - 1; k++) {
    int c = v[k], now = shift >= 0 ? shift : set;
    shift = -1;
    if (now == 2 && c < 100) {
      if (!say(l, '0' + c / 10) || !say(l, '0' + c % 10)) return false;
    } else if (now != 2 && c < 96) {
      int ch = now == 0 && c >= 64 ? c - 64 : c + 32;
      if (!say(l, high != highs ? ch + 128 : ch)) return false;
      high = false;
    } else if (c == 102) {  // FNC1: GS1 when it comes first, and a separator after that
      if (k == 1) l->gs1 = true;
      else if (!say(l, 29)) return false;
    } else if (c == 99) set = 2;
    else if (now == 2) set = c == 100 ? 1 : 0;
    else if (c == 98) shift = !now;
    else if ((c == 100 && now == 1) || (c == 101 && now == 0)) {  // FNC4: the upper half, twice for all that follow
      if (high) highs = !highs, high = false;
      else high = true;
    } else if (c == 100) set = 1;
    else if (c == 101) set = 0;
  }
  l->end = at + 7;
  return l->length > 0;
}

// ---- EAN and UPC ----
static const char *const DIGITS[20] = {"3211", "2221", "2122", "1411", "1132", "1231", "1114", "1312", "1213", "3112",
                                       "1123", "1222", "2212", "1141", "2311", "1321", "4111", "2131", "3121", "2113"};
static const uint8_t FIRST[10] = {0, 11, 13, 14, 19, 25, 28, 21, 22, 26};  // which of six digits are of the second set
static const uint8_t CHECK[10] = {0x38, 0x34, 0x32, 0x31, 0x2C, 0x26, 0x23, 0x2A, 0x29, 0x25};  // the same for UPC-E's check digit
static int parity_of(const uint8_t table[10], int bits) {
  for (int i = 0; i < 10; i++) if (table[i] == bits) return i;
  return -1;
}
static bool checked(const char *digits, int n) {
  int sum = 0;
  for (int i = 0; i < n; i++) sum += (digits[n - 1 - i] - '0') * (i % 2 ? 3 : 1);
  return sum % 10 == 0;
}
static bool guard(const Line *l, int i, int n, double one) {
  for (int k = 0; k < n; k++) if (i + k + 1 >= l->count || fabs(wide(l, i + k) - one) > one * 0.7) return false;
  return true;
}
static bool ean(Line *l, int i, int kind) {
  if (i + 4 >= l->count) return false;
  double one = (l->edge[i + 3] - l->edge[i]) / 3;
  if (!guard(l, i, 3, one)) return false;
  int half = kind == APX_CODE_EAN8 ? 4 : 6, at = i + 3, bits = 0;
  char d[14] = {0};
  int all = kind == APX_CODE_UPCE ? at + 24 + 6 : at + half * 8 + 5 + 3;
  if (all >= l->count) return false;
  double modules = kind == APX_CODE_UPCE ? 51 : kind == APX_CODE_EAN8 ? 67 : 95, unit = (l->edge[all] - l->edge[i]) / modules;
  if (fabs(unit - one) > unit * 0.45 || !quiet(l, i, all, unit * 4)) return false;
  for (int k = 0; k < half; k++, at += 4) {
    int v = best_of(l, at, DIGITS, 0, 20, 4);
    if (v < 0) return false;
    d[1 + k] = (char)('0' + v % 10);
    bits = bits << 1 | v / 10;
  }
  if (kind == APX_CODE_UPCE) {
    if (!guard(l, at, 6, unit)) return false;
    int check = parity_of(CHECK, bits), system = 0;
    if (check < 0) check = parity_of(CHECK, 63 & ~bits), system = 1;
    if (check < 0) return false;
    char *e = d + 1, last = e[5], u[32];
    if (last < '3') snprintf(u, sizeof u, "%d%.2s%c0000%.3s%d", system, e, last, e + 2, check);
    else if (last == '3') snprintf(u, sizeof u, "%d%.3s00000%.2s%d", system, e, e + 3, check);
    else if (last == '4') snprintf(u, sizeof u, "%d%.4s00000%c%d", system, e, e[4], check);
    else snprintf(u, sizeof u, "%d%.5s0000%c%d", system, e, last, check);
    if (!checked(u, 12)) return false;
    snprintf(l->text, sizeof l->text, "%d%.6s%d", system, e, check);
    l->length = 8;
    l->end = all;
    return true;
  }
  if (!guard(l, at, 5, unit)) return false;
  at += 5;
  for (int k = 0; k < half; k++, at += 4) {
    int v = best_of(l, at, DIGITS, 0, 10, 4);  // begins with a dark one, but has the widths of the first set
    if (v < 0) return false;
    d[1 + half + k] = (char)('0' + v);
  }
  if (!guard(l, at, 3, unit)) return false;
  int first = half == 6 ? parity_of(FIRST, bits) : bits ? -1 : 0;
  if (first < 0) return false;
  d[0] = (char)('0' + first);
  const char *digits = half == 6 ? d : d + 1;
  l->length = half == 6 ? 13 : 8;
  if (!checked(digits, l->length)) return false;
  memcpy(l->text, digits, (size_t)l->length + 1);
  l->end = all;
  return true;
}

// ---- Codes with narrow and wide elements ----

// The `n` elements from i on as bits, the first one highest, 1 for a wide one; -1 when the two are not told apart. The limit is between the
// widths: `wides` of the elements are wide, or -1 for any number.
static int bits_of(const Line *l, int i, int n, int wides) {
  double w[10], s[10];
  for (int k = 0; k < n; k++) {
    w[k] = wide(l, i + k);
    int j = k;
    for (; j > 0 && s[j - 1] > w[k]; j--) s[j] = s[j - 1];
    s[j] = w[k];
  }
  int cut = n - wides;
  if (wides < 0) {
    cut = 1;
    for (int k = 1; k < n; k++) if (s[k] / s[k - 1] > s[cut] / s[cut - 1]) cut = k;
  }
  if (s[cut] < s[cut - 1] * 1.4 || s[cut - 1] > s[0] * 2.2 || s[n - 1] > s[cut] * 2 || s[n - 1] > s[0] * 5) return -1;
  int bits = 0;
  for (int k = 0; k < n; k++) bits = bits << 1 | (w[k] >= s[cut]);
  return bits;
}
static const char LETTERS39[] = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-. $/+%*";
static const uint16_t CODE39[44] = {0x034, 0x121, 0x061, 0x160, 0x031, 0x130, 0x070, 0x025, 0x124, 0x064, 0x109, 0x049, 0x148, 0x019, 0x118,
                                    0x058, 0x00D, 0x10C, 0x04C, 0x01C, 0x103, 0x043, 0x142, 0x013, 0x112, 0x052, 0x007, 0x106, 0x046, 0x016,
                                    0x181, 0x0C1, 0x1C0, 0x091, 0x190, 0x0D0, 0x085, 0x184, 0x0C4, 0x0A8, 0x0A2, 0x08A, 0x02A, 0x094};
static bool code39(Line *l, int i) {
  for (int at = i, n = 0; at + 9 < l->count; at += 10, n++) {
    int bits = bits_of(l, at, 9, 3), k = 0;
    while (k < 44 && CODE39[k] != bits) k++;
    if (k == 44 || (!n && k != 43)) return false;
    double size = l->edge[at + 9] - l->edge[at];
    if (n && k == 43) {
      l->end = at + 9;
      return l->length && quiet(l, i, l->end, size / 3);
    }
    if (n && !say(l, LETTERS39[k])) return false;
    if (at + 10 >= l->count || wide(l, at + 9) > size / 2) return false;
  }
  return false;
}
static bool codabar(Line *l, int i) {
  static const char LETTERS[] = "0123456789-$:/.+ABCD";
  static const uint8_t CODES[20] = {0x03, 0x06, 0x09, 0x60, 0x12, 0x42, 0x21, 0x24, 0x30, 0x48, 0x0C, 0x18, 0x45, 0x51, 0x54, 0x15, 0x1A, 0x29, 0x0B, 0x0E};
  for (int at = i, n = 0; at + 7 < l->count; at += 8, n++) {
    int bits = bits_of(l, at, 7, -1), k = 0;
    while (k < 20 && CODES[k] != bits) k++;
    if (k == 20 || (!n && k < 16) || !say(l, LETTERS[k])) return false;
    double size = l->edge[at + 7] - l->edge[at];
    if (n && k >= 16) {
      l->end = at + 7;
      return n > 3 && quiet(l, i, l->end, size / 2);
    }
    if (at + 8 >= l->count || wide(l, at + 7) > size / 2) return false;
  }
  return false;
}
static bool two_of_five(Line *l, int i) {
  static const uint8_t CODES[10] = {0x06, 0x11, 0x09, 0x18, 0x05, 0x14, 0x0C, 0x03, 0x12, 0x0A};
  if (i + 4 >= l->count) return false;
  double one = (l->edge[i + 4] - l->edge[i]) / 4;
  if (!guard(l, i, 4, one)) return false;
  for (int at = i + 4; at + 3 < l->count; at += 10) {
    double a = wide(l, at), b = wide(l, at + 1), c = wide(l, at + 2);
    if ((at + 3 >= l->count - 1 || wide(l, at + 3) > one * 6) && a > one * 1.5 && a < one * 4 && fabs(b - one) < one * 0.6 && fabs(c - one) < one * 0.6) {
      l->end = at + 3;
      return l->length >= 6 && quiet(l, i, l->end, one * 6);  // shorter ones are found in any row of bars
    }
    if (at + 10 >= l->count) return false;
    int both = bits_of(l, at, 10, 4);
    if (both < 0) return false;
    for (int part = 0; part < 2; part++) {
      int bits = 0, k = 0;
      for (int j = 0; j < 5; j++) bits = bits << 1 | (both >> (9 - 2 * j - part) & 1);
      while (k < 10 && CODES[k] != bits) k++;
      if (k == 10 || !say(l, '0' + k)) return false;
    }
  }
  return false;
}

// ---- Code 93 ----
static bool code93(Line *l, int i) {
  static const char LETTERS[] = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-. $/+%";  // then the four that shift, ($) (%) (/) (+), and the end
  static const char *const CODES[48] = {
      "131112", "111213", "111312", "111411", "121113", "121212", "121311", "111114", "131211", "141111", "211113", "211212", "211311", "221112", "221211", "231111",
      "112113", "112212", "112311", "122112", "132111", "111123", "111222", "111321", "121122", "131121", "212112", "212211", "211122", "211221", "221121", "222111",
      "112122", "112221", "122121", "123111", "121131", "311112", "311211", "321111", "112131", "113121", "211131", "121221", "312111", "311121", "122211", "111141"};
  uint8_t v[256];
  int n = 0, at = i;
  if (at + 6 >= l->count || best_of(l, at, CODES, 47, 48, 6) < 0) return false;
  for (at += 6; at + 7 < l->count; at += 6) {
    int k = best_of(l, at, CODES, 0, 48, 6);
    if (k < 0 || n == 256) return false;
    if (k == 47) break;
    v[n++] = (uint8_t)k;
  }
  double one = at + 6 < l->count ? (l->edge[at + 6] - l->edge[at]) / 9 : 0;
  if (n < 3 || at + 7 >= l->count || fabs(wide(l, at + 6) - one) > one * 0.7 || !quiet(l, i, at + 7, one * 5)) return false;
  for (int part = 0; part < 2; part++) {  // two characters check the rest, weighted from the right
    int sum = 0, last = n - 2 + part;
    for (int k = 0; k < last; k++) sum += v[k] * ((last - 1 - k) % (part ? 15 : 20) + 1);
    if (sum % 47 != v[last]) return false;
  }
  for (int k = 0; k < n - 2; k++) {
    if (v[k] < 43) {
      if (!say(l, LETTERS[v[k]])) return false;
      continue;
    }
    int shift = v[k], c = k + 1 < n - 2 && v[k + 1] >= 10 && v[k + 1] < 36 ? v[++k] - 10 : -1;  // and a letter: all of ASCII
    if (c < 0) return false;
    int out = shift == 43 ? c + 1 : shift == 46 ? c + 'a' : shift == 45 ? (c == 25 ? ':' : c + '!')
              : c < 5 ? c + 27 : c < 10 ? c + 54 : c < 15 ? c + 81 : c < 20 ? c + 108 : c == 20 ? 0 : c == 21 ? '@' : c == 22 ? '`' : 127;
    if (!say(l, out)) return false;
  }
  l->end = at + 7;
  return true;
}

static bool read_kind(Line *l, int i, int kind) {
  l->length = 0;
  l->text[0] = 0;
  l->gs1 = false;
  l->kind = kind;
  switch (kind) {
    case APX_CODE_128: return code128(l, i);
    case APX_CODE_39: return code39(l, i);
    case APX_CODE_93: return code93(l, i);
    case APX_CODE_ITF: return two_of_five(l, i);
    case APX_CODE_CODABAR: return codabar(l, i);
    default: return ean(l, i, kind);
  }
}

// ---- Lines through the picture ----

typedef struct { int kind, row, last, hits; char text[260]; int length; bool gs1; ApxDot from[2], to[2]; } Seen;  // on the first line and on the last
typedef struct { Seen *all; int count, room; } Seens;

static void note(Seens *s, const Line *l, int row, ApxDot from, ApxDot to) {
  double size = hypot(to.x - from.x, to.y - from.y);
  for (int i = 0; i < s->count; i++) {
    Seen *o = &s->all[i];
    if (o->kind != l->kind || o->length != l->length || memcmp(o->text, l->text, (size_t)l->length) || row - o->last > 12 + (o->last - o->row)) continue;
    if (hypot(o->from[1].x - from.x, o->from[1].y - from.y) > size / 2) continue;
    o->hits += row > o->last;
    o->last = row, o->from[1] = from, o->to[1] = to;
    return;
  }
  if (s->count == s->room) {
    s->room = s->room * 2 + 16;
    s->all = realloc(s->all, (size_t)s->room * sizeof *s->all);
    if (!s->all) abort();
  }
  Seen *o = &s->all[s->count++];
  *o = (Seen){.kind = l->kind, .row = row, .last = row, .hits = 1, .length = l->length, .gs1 = l->gs1, .from = {from, from}, .to = {to, to}};
  memcpy(o->text, l->text, (size_t)l->length + 1);
}

static void scan_direction(ApxScan *s, double angle) {
  double dx = cos(angle), dy = sin(angle), w = s->w, h = s->h;
  double reach = (fabs(w * dy) + fabs(h * dx)) / 2, along = (fabs(w * dx) + fabs(h * dy)) / 2;  // half of the picture, across and along
  double step = fmax(1, floor(2 * reach / 240)), start = -along;
  int most = (int)(2 * along) + 4, rows = (int)(2 * reach / step);
  float *edge = malloc((size_t)(most + 4) * 2 * sizeof *edge), *back = edge + most + 4;
  if (!edge) abort();
  Seens seen = {0};
  for (int row = 0; row < rows; row++) {
    double off = -reach + (row + 0.5) * step;
    if (step == 1 && angle == 0) off = row + 0.5 - h / 2;  // the middle of the pixels
    if (step == 1 && dx < 1e-9) off = w / 2 - row - 0.5;
    double ox = w / 2 - dy * off, oy = h / 2 + dx * off;
    int n = 0;
    float before = -1;
    for (int i = 0; i < most; i++) {
      double t = start + i + 0.5;
      float now = apx_scan_at(s, ox + dx * t, oy + dy * t);
      if ((now > 0) != (before > 0)) edge[n++] = (float)(t - (double)(now / (now - before)));
      before = now;
    }
    if (before > 0) edge[n++] = (float)(start + most);
    if (n < 12) continue;
    for (int k = 0; k < n; k++) back[k] = -edge[n - 1 - k];
    for (int way = 0; way < 2; way++) {
      Line l = {.edge = way ? back : edge, .count = n};
      for (int i = 0; i + 11 < n; i += 2)
        for (unsigned kind = APX_CODE_128; kind <= APX_CODE_CODABAR; kind <<= 1) {
          if (!(s->kinds & kind) || !read_kind(&l, i, (int)kind)) continue;
          double a = l.edge[i], b = l.edge[l.end];
          if (way) a = -a, b = -b;
          ApxDot from = {ox + dx * a, oy + dy * a}, to = {ox + dx * b, oy + dy * b};
          note(&seen, &l, row, from, to);
          i = l.end - 1 - (l.end % 2 == 0);
          break;
        }
    }
  }
  free(edge);
  for (int i = 0; i < seen.count; i++) {
    Seen *o = &seen.all[i];
    bool weak = o->kind == APX_CODE_ITF || o->kind == APX_CODE_CODABAR || o->kind == APX_CODE_39;  // nothing in them is checked
    if (o->hits < (weak ? 4 : 2) && o->hits * 2 < rows) continue;
    bool part = false;  // of a longer one, of which some lines missed an end
    for (int k = 0; weak && k < seen.count; k++) {
      Seen *p = &seen.all[k];
      part |= p->kind == o->kind && p->length > o->length && p->hits > 1 && p->row <= o->last + 12 && o->row <= p->last + 12 && strstr(p->text, o->text);
    }
    if (part) continue;
    ApxCode *c = calloc(1, sizeof *c);
    if (!c) abort();
    c->kind = o->kind, c->hits = o->hits, c->gs1 = o->gs1;
    bool latin = false;
    for (int k = 0; k < o->length; k++) latin |= (uint8_t)o->text[k] > 127;
    apx_code_put(c, latin ? 3 : 27, o->text, (size_t)o->length);
    ApxDot across = {-dy * step / 2, dx * step / 2};  // a line stands for a band
    ApxDot q[4] = {{o->from[0].x - across.x, o->from[0].y - across.y}, {o->to[0].x - across.x, o->to[0].y - across.y},
                   {o->to[1].x + across.x, o->to[1].y + across.y}, {o->from[1].x + across.x, o->from[1].y + across.y}};
    bool turned = (q[1].x - q[0].x) * (q[3].y - q[0].y) - (q[1].y - q[0].y) * (q[3].x - q[0].x) < 0;
    static const int PLACES[2][4] = {{0, 1, 2, 3}, {3, 2, 1, 0}};
    for (int k = 0; k < 4; k++) c->corner[k] = q[PLACES[turned][k]];
    apx_scan_add(s, c);
  }
  free(seen.all);
}

void apx_scan_bars(ApxScan *s) {
  static const int DEGREES[] = {0, 90, 45, 135, 15, 75, 105, 165, 30, 60, 120, 150};
  for (int i = 0; i < 12; i++) scan_direction(s, DEGREES[i] * M_PI / 180);
}
