// Barcodes in a picture: what is dark in it, the squares of QR codes (ISO/IEC 18004, clause 13), and what is shared with the other kinds.
#include "Scan.h"
#include "QRCode.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static void *room(size_t count, size_t size) {
  void *p = calloc(count ? count : 1, size);
  if (!p) abort();
  return p;
}
static double far(ApxDot a, ApxDot b) { return hypot(a.x - b.x, a.y - b.y); }

void apx_code_put(ApxCode *c, int charset, const void *bytes, size_t count) {
  if (!c->count || c->piece[c->count - 1].charset != charset) {
    c->piece = realloc(c->piece, (size_t)(c->count + 1) * sizeof *c->piece);
    if (!c->piece) abort();
    c->piece[c->count++] = (ApxPiece){charset, c->length, 0};
  }
  c->message = realloc(c->message, c->length + count + 1);
  if (!c->message) abort();
  memcpy(c->message + c->length, bytes, count);
  c->length += count;
  c->piece[c->count - 1].count += count;
}
void apx_codes_free(ApxCode *c) {
  while (c) {
    ApxCode *next = c->next;
    free(c->message), free(c->piece), free(c->words), free(c);
    c = next;
  }
}

// ---- What is dark ----

float apx_scan_at(const ApxScan *s, double x, double y) {
  x -= 0.5, y -= 0.5;
  if (!(x > -1 && y > -1 && x < s->w && y < s->h)) return -1;
  int ix = (int)floor(x), iy = (int)floor(y);
  float fx = (float)(x - ix), fy = (float)(y - iy), v[4];
  if (ix >= 0 && iy >= 0 && ix + 1 < s->w && iy + 1 < s->h) {  // nearly always
    const float *p = s->dark + (long)iy * s->w + ix, *q = p + s->w;
    return (p[0] * (1 - fx) + p[1] * fx) * (1 - fy) + (q[0] * (1 - fx) + q[1] * fx) * fy;
  }
  for (int k = 0; k < 4; k++) {
    int px = ix + (k & 1), py = iy + (k >> 1);
    v[k] = px < 0 || py < 0 || px >= s->w || py >= s->h ? -64 : s->dark[py * s->w + px];
  }
  return (v[0] * (1 - fx) + v[1] * fx) * (1 - fy) + (v[2] * (1 - fx) + v[3] * fx) * fy;
}

// One threshold for all: the one that parts the pixels into two groups that differ most (Otsu).
static int one_threshold(const uint8_t *gray, int w, int h) {
  double count[256] = {0}, all = 0, sum = 0, low = 0, low_sum = 0, most = -1;
  for (long i = 0; i < (long)w * h; i++) count[gray[i]]++;
  for (int i = 0; i < 256; i++) all += count[i], sum += i * count[i];
  int first = 0, last = 0;
  for (int i = 0; i < 256; i++) {
    low += count[i], low_sum += i * count[i];
    if (!low || low == all) continue;
    double d = low_sum / low - (sum - low_sum) / (all - low), v = low * (all - low) * d * d;
    if (v > most * (1 + 1e-12)) most = v, first = last = i;
    else if (v >= most * (1 - 1e-12)) last = i;
  }
  return (first + last + 1) / 2;
}
// Halfway between the darkest and the lightest near each place, for light that is not even.
static void near_thresholds(const uint8_t *gray, int w, int h, float *out) {
  enum { TILE = 8 };
  int tw = (w + TILE - 1) / TILE, th = (h + TILE - 1) / TILE, around = (w > h ? w : h) / 16 / TILE + 1, all = one_threshold(gray, w, h);
  uint8_t *low = room((size_t)(tw * th), 1), *high = room((size_t)(tw * th), 1);
  float *mid = room((size_t)(tw * th), sizeof *mid);
  memset(low, 255, (size_t)(tw * th));
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      int t = y / TILE * tw + x / TILE, g = gray[y * w + x];
      if (g < low[t]) low[t] = (uint8_t)g;
      if (g > high[t]) high[t] = (uint8_t)g;
    }
  uint8_t *low_row = room((size_t)(tw * th), 1), *high_row = room((size_t)(tw * th), 1);  // first along the rows, then down
  for (int pass = 0; pass < 2; pass++)
    for (int y = 0; y < th; y++)
      for (int x = 0; x < tw; x++) {
        int l = 255, m = 0, at = pass ? y : x, end = (pass ? th : tw) - 1;
        for (int k = at > around ? at - around : 0; k <= at + around && k <= end; k++) {
          int t = pass ? k * tw + x : y * tw + k, a = pass ? low_row[t] : low[t], b = pass ? high_row[t] : high[t];
          l = a < l ? a : l, m = b > m ? b : m;
        }
        if (!pass) low_row[y * tw + x] = (uint8_t)l, high_row[y * tw + x] = (uint8_t)m;
        else mid[y * tw + x] = m - l < 24 ? (float)(m <= all ? 256 : 0) : (float)(l + m) / 2;  // of one colour: as the whole picture says
      }
  free(low_row), free(high_row);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      float u = ((float)x + 0.5f) / TILE - 0.5f, v = ((float)y + 0.5f) / TILE - 0.5f;
      u = fminf(fmaxf(u, 0), (float)(tw - 1)), v = fminf(fmaxf(v, 0), (float)(th - 1));
      int a = (int)u, b = (int)v, a1 = a + 1 < tw ? a + 1 : a, b1 = b + 1 < th ? b + 1 : b;
      float fu = u - (float)a, fv = v - (float)b;
      float t = (mid[b * tw + a] * (1 - fu) + mid[b * tw + a1] * fu) * (1 - fv) + (mid[b1 * tw + a] * (1 - fu) + mid[b1 * tw + a1] * fu) * fv;
      out[y * w + x] = t - (float)gray[y * w + x];
    }
  free(low), free(high), free(mid);
}

// ---- What was found ----

static bool inside(const ApxDot q[4], double x, double y) {
  int right = 0;
  for (int i = 0; i < 4; i++) {
    ApxDot a = q[i], b = q[(i + 1) % 4];
    right += (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x) >= 0;
  }
  return right == 0 || right == 4;
}
static ApxDot middle(const ApxCode *c) {
  ApxDot m = {0, 0};
  for (int i = 0; i < 4; i++) m.x += c->corner[i].x / 4, m.y += c->corner[i].y / 4;
  return m;
}
bool apx_scan_covered(const ApxScan *s, int kinds, double x, double y) {
  for (const ApxCode *c = s->found; c; c = c->next)
    if ((c->kind & kinds) && inside(c->corner, x, y)) return true;
  return false;
}
void apx_scan_add(ApxScan *s, ApxCode *c) {
  ApxDot m = middle(c);
  if (apx_scan_covered(s, c->kind, m.x, m.y)) {
    apx_codes_free(c);
    return;
  }
  c->next = s->found;
  s->found = c;
}

ApxCode *apx_codes_find(const uint8_t *gray, int w, int h, unsigned kinds) {
  if (w < 3 || h < 3 || w > 32768 || h > 32768) return NULL;
  int least = 255, most = 0;
  for (size_t i = 0; i < (size_t)w * (size_t)h; i++) least = gray[i] < least ? gray[i] : least, most = gray[i] > most ? gray[i] : most;
  if (most - least < 24) return NULL;  // nothing to be seen
  ApxCode *known = NULL;
  if (w > 2400 || h > 2400) {  // a camera's picture: large codes are clearer in half of it, small ones can only be read in the whole
    int hw = w / 2, hh = h / 2;
    uint8_t *small = room((size_t)hw * (size_t)hh, 1);
    for (int y = 0; y < hh; y++) {
      const uint8_t *p = gray + (size_t)(2 * y) * (size_t)w, *q = p + w;
      for (int x = 0; x < hw; x++) small[(size_t)y * (size_t)hw + (size_t)x] = (uint8_t)((p[2 * x] + p[2 * x + 1] + q[2 * x] + q[2 * x + 1] + 2) / 4);
    }
    known = apx_codes_find(small, hw, hh, kinds);
    free(small);
    for (ApxCode *c = known; c; c = c->next)
      for (int i = 0; i < 4; i++) c->corner[i].x *= 2, c->corner[i].y *= 2;
  }
  ApxScan s = {.w = w, .h = h, .kinds = kinds, .found = known, .dark = room((size_t)w * (size_t)h, sizeof(float))};
  uint8_t *soft = NULL;
  // With thresholds for each place, with one for all, smoothed against noise: what one of them misses another finds. Then light on dark.
  // What was found so far never ends the search: there may be more in the picture, in another direction, size or colour.
  for (int pass = 0; pass < 4; pass++) {
    ApxCode *before = s.found;
    size_t all = (size_t)w * (size_t)h;
    if (pass == 1) {
      int t = one_threshold(gray, w, h);
      for (size_t i = 0; i < all; i++) s.dark[i] = (float)t - (float)gray[i];
    } else if (pass == 2) {
      soft = room(all, 1);
      for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
          int sum = 0, n = 0;
          for (int v = y - 1; v <= y + 1; v++)
            for (int u = x - 1; u <= x + 1; u++)
              if (u >= 0 && v >= 0 && u < w && v < h) {
                int k = (u == x ? 2 : 1) * (v == y ? 2 : 1);
                sum += gray[v * w + u] * k, n += k;
              }
          soft[y * w + x] = (uint8_t)(sum / n);
        }
      near_thresholds(soft, w, h, s.dark);
    } else near_thresholds(gray, w, h, s.dark);
    for (size_t i = 0; pass == 3 && i < all; i++) s.dark[i] = -s.dark[i];
    if (kinds & APX_CODE_QR) apx_scan_qr(&s);
    if (kinds & APX_CODE_AZTEC) apx_scan_aztec(&s);
    if (kinds & (APX_CODE_MATRIX | APX_CODE_PDF417)) apx_scan_shapes(&s);
    if (kinds & ~(unsigned)(APX_CODE_QR | APX_CODE_AZTEC | APX_CODE_MATRIX | APX_CODE_PDF417)) apx_scan_bars(&s);
    for (ApxCode *c = s.found; c != before && pass == 3; c = c->next) c->inverted = true;
  }
  free(s.dark), free(soft);
  ApxCode *sorted = NULL;
  for (ApxCode *c = s.found, *next; c; c = next) {
    next = c->next;
    ApxCode **at = &sorted;
    ApxDot m = middle(c);
    while (*at && (middle(*at).y < m.y || (middle(*at).y == m.y && middle(*at).x < m.x))) at = &(*at)->next;
    c->next = *at;
    *at = c;
  }
  return sorted;
}

// ---- Geometry ----

ApxDot apx_map(const ApxMap *map, double x, double y) {
  const double *m = map->m;
  double d = m[6] * x + m[7] * y + m[8];
  return (ApxDot){(m[0] * x + m[1] * y + m[2]) / d, (m[3] * x + m[4] * y + m[5]) / d};
}
// The projection that brings `from` nearest to `to`: least squares, in numbers about 1 so that nothing is lost.
bool apx_map_fit(const ApxDot *from, const ApxDot *to, int count, ApxMap *map) {
  if (count < 4) return false;
  double mid[2][2] = {{0, 0}, {0, 0}}, size[2] = {0, 0};
  for (int k = 0; k < 2; k++) {
    const ApxDot *p = k ? to : from;
    for (int i = 0; i < count; i++) mid[k][0] += p[i].x / count, mid[k][1] += p[i].y / count;
    for (int i = 0; i < count; i++) size[k] += hypot(p[i].x - mid[k][0], p[i].y - mid[k][1]) / count;
    if (size[k] <= 0) return false;
  }
  double a[8][9] = {{0}};
  for (int i = 0; i < count; i++) {
    double x = (from[i].x - mid[0][0]) / size[0], y = (from[i].y - mid[0][1]) / size[0];
    double u = (to[i].x - mid[1][0]) / size[1], v = (to[i].y - mid[1][1]) / size[1];
    double rows[2][9] = {{x, y, 1, 0, 0, 0, -u * x, -u * y, u}, {0, 0, 0, x, y, 1, -v * x, -v * y, v}};
    for (int r = 0; r < 2; r++)
      for (int j = 0; j < 8; j++)
        for (int k = 0; k < 9; k++) a[j][k] += rows[r][j] * rows[r][k];
  }
  for (int i = 0; i < 8; i++) {
    int best = i;
    for (int j = i + 1; j < 8; j++) best = fabs(a[j][i]) > fabs(a[best][i]) ? j : best;
    if (fabs(a[best][i]) < 1e-12) return false;
    for (int k = 0; k < 9; k++) {
      double t = a[i][k];
      a[i][k] = a[best][k], a[best][k] = t;
    }
    for (int j = 0; j < 8; j++) {
      double by = j == i ? 0 : a[j][i] / a[i][i];
      for (int k = i; k < 9; k++) a[j][k] -= by * a[i][k];
    }
  }
  double g[9];
  for (int i = 0; i < 8; i++) g[i] = a[i][8] / a[i][i];
  g[8] = 1;
  for (int c = 0; c < 3; c++) {  // back to the real sizes, first of `to`, then of `from`
    g[c] = g[c] * size[1] + mid[1][0] * g[6 + c];
    g[3 + c] = g[3 + c] * size[1] + mid[1][1] * g[6 + c];
  }
  for (int r = 0; r < 3; r++) {
    double x = g[3 * r] / size[0], y = g[3 * r + 1] / size[0];
    map->m[3 * r] = x, map->m[3 * r + 1] = y;
    map->m[3 * r + 2] = g[3 * r + 2] - x * mid[0][0] - y * mid[0][1];
  }
  return true;
}

// How far it is from (x, y) in this direction to the change of colour number `skip`, or -1 when it is not within `most`.
static double reach(const ApxScan *s, double x, double y, double dx, double dy, int skip, double most) {
  double step = 0.5;
  float before = apx_scan_at(s, x, y);
  for (double d = step; d <= most; d += step) {
    float now = apx_scan_at(s, x + dx * d, y + dy * d);
    if ((now > 0) != (before > 0)) {
      if (!--skip) return d - step * (double)(now / (now - before));
    }
    before = now;
  }
  return -1;
}

static bool line_of(const ApxDot *p, int count, double out[3]) {  // a x + b y = c
  if (count < 2) return false;
  double mx = 0, my = 0, xx = 0, xy = 0, yy = 0;
  for (int i = 0; i < count; i++) mx += p[i].x / count, my += p[i].y / count;
  for (int i = 0; i < count; i++) {
    double x = p[i].x - mx, y = p[i].y - my;
    xx += x * x, xy += x * y, yy += y * y;
  }
  double turn = 0.5 * atan2(2 * xy, xx - yy);
  out[0] = -sin(turn), out[1] = cos(turn), out[2] = out[0] * mx + out[1] * my;
  return true;
}
bool apx_ring_corners(const ApxScan *s, double x, double y, int skip, double size, ApxDot corner[4]) {
  enum { RAYS = 96 };
  ApxDot p[RAYS];
  for (int i = 0; i < RAYS; i++) {
    double a = 2 * M_PI * i / RAYS, d = reach(s, x, y, cos(a), sin(a), skip, size * 2);
    if (d < 0) return false;
    p[i] = (ApxDot){x + cos(a) * d, y + sin(a) * d};
  }
  int at[4] = {0, 0, 0, 0};
  for (int i = 1; i < RAYS; i++) at[0] = far(p[i], (ApxDot){x, y}) > far(p[at[0]], (ApxDot){x, y}) ? i : at[0];
  for (int i = 1; i < RAYS; i++) at[2] = far(p[i], p[at[0]]) > far(p[at[2]], p[at[0]]) ? i : at[2];
  double low = 0, high = 0;
  for (int i = 0; i < RAYS; i++) {
    ApxDot a = p[at[0]], b = p[at[2]];
    double side = (b.x - a.x) * (p[i].y - a.y) - (b.y - a.y) * (p[i].x - a.x);
    if (side > high) high = side, at[1] = i;
    if (side < low) low = side, at[3] = i;
  }
  if (high <= 0 || low >= 0) return false;
  for (int i = 1; i < 4; i++)  // in the order of the rays
    for (int k = i; k > 0 && at[k] < at[k - 1]; k--) {
      int t = at[k];
      at[k] = at[k - 1], at[k - 1] = t;
    }
  double line[4][3];
  for (int i = 0; i < 4; i++) {
    int from = at[i], to = i < 3 ? at[i + 1] : at[0] + RAYS, n = 0, edge = (to - from) / 6 + 1;
    ApxDot side[RAYS + 1];
    for (int k = from + edge; k <= to - edge; k++) side[n++] = p[k % RAYS];
    if (!line_of(side, n, line[i])) return false;
    double off = 0;
    for (int k = 0; k < n; k++) off = fmax(off, fabs(line[i][0] * side[k].x + line[i][1] * side[k].y - line[i][2]));
    if (off > size * 0.25 + 1) return false;  // not straight
  }
  for (int i = 0; i < 4; i++) {
    const double *a = line[(i + 3) % 4], *b = line[i];
    double d = a[0] * b[1] - a[1] * b[0];
    if (fabs(d) < 0.2) return false;
    corner[i] = (ApxDot){(a[2] * b[1] - a[1] * b[2]) / d, (a[0] * b[2] - a[2] * b[0]) / d};
  }
  return true;
}

// ---- QR ----

typedef struct { ApxDot at, corner[4]; double size; bool used; } Finder;  // size: of its side

// 1 : 1 : 3 : 1 : 1 through (x, y), both ways along a direction. Gives the width of all and moves the place to its middle.
static bool is_finder(const ApxScan *s, ApxDot *at, double dx, double dy, double most, double *width) {
  double r[6];
  for (int i = 0; i < 3; i++) {
    r[3 + i] = reach(s, at->x, at->y, dx, dy, i + 1, most);
    r[2 - i] = -reach(s, at->x, at->y, -dx, -dy, i + 1, most);
    if (r[3 + i] < 0 || r[2 - i] > 0) return false;
  }
  double one = (r[5] - r[0]) / 7, slack = one * 0.55 + 0.35;
  static const int WANT[5] = {1, 1, 3, 1, 1};
  for (int i = 0; i < 5; i++)
    if (fabs(r[i + 1] - r[i] - WANT[i] * one) > slack * (WANT[i] == 3 ? 1.5 : 1)) return false;
  *width = r[5] - r[0];
  at->x += dx * (r[2] + r[3]) / 2, at->y += dy * (r[2] + r[3]) / 2;
  return true;
}

enum { MOST_FINDERS = 255 };  // of 85 codes
static int finders(const ApxScan *s, Finder *out) {
  int count = 0;
  double *edge = room((size_t)s->w + 2, sizeof *edge);
  int step = s->h / 1500 + 1;
  for (int y = 0; y < s->h && count < MOST_FINDERS; y += step) {
    const float *row = s->dark + (long)y * s->w;
    int n = 0, first = -1;  // edge[first] is where the line gets dark for the first time
    for (int x = 0; x <= s->w; x++) {
      float a = x ? row[x - 1] : -64, b = x < s->w ? row[x] : -64;
      if ((a > 0) == (b > 0)) continue;
      if (first < 0) first = 0;
      edge[n++] = x - 0.5 + (double)(a / (a - b));
    }
    for (int i = 0; i + 5 < n && count < MOST_FINDERS; i += 2) {
      double all = edge[i + 5] - edge[i], one = all / 7;
      if (fabs(edge[i + 3] - edge[i + 2] - 3 * one) > one * 1.2 + 0.5) continue;
      ApxDot at = {(edge[i + 2] + edge[i + 3]) / 2, y + 0.5};
      bool known = false;
      for (int k = 0; k < count && !known; k++) known = far(out[k].at, at) < out[k].size / 3;
      if (known) continue;
      double w, h;
      if (!is_finder(s, &at, 1, 0, all * 1.5 + 2, &w) || !is_finder(s, &at, 0, 1, w * 2.5 + 2, &h) || !is_finder(s, &at, 1, 0, w * 1.5 + 2, &w)) continue;
      Finder f = {.at = at};
      if (!apx_ring_corners(s, at.x, at.y, 3, fmax(w, h), f.corner)) continue;
      double side[4], least = 1e9, most = 0;
      for (int k = 0; k < 4; k++) {
        side[k] = far(f.corner[k], f.corner[(k + 1) % 4]);
        least = fmin(least, side[k]), most = fmax(most, side[k]);
        f.size += side[k] / 4;
      }
      if (least < most * 0.4) continue;
      for (int k = 0; k < count && !known; k++) known = far(out[k].at, at) < out[k].size / 3;
      if (!known) out[count++] = f;
    }
  }
  free(edge);
  return count;
}

static void sample(const ApxScan *s, const ApxMap *map, int side, uint8_t *dark) {
  for (int y = 0; y < side; y++)
    for (int x = 0; x < side; x++) {
      ApxDot p = apx_map(map, x + 0.5, y + 0.5);
      dark[y * side + x] = apx_scan_at(s, p.x, p.y) > 0;
    }
}
// Looks for the small square whose middle should be at (x, y), up to `around` modules away. How many of its 25 modules are right.
static int find_mark(const ApxScan *s, const ApxMap *map, double x, double y, double around, ApxDot *at) {
  int best = 0, ties = 0;
  double nearest = 1e9;
  ApxDot sum = {0, 0}, base = apx_map(map, x, y);
  ApxDot u = apx_map(map, x + 1, y), v = apx_map(map, x, y + 1);  // one module to the right and down
  u.x -= base.x, u.y -= base.y, v.x -= base.x, v.y -= base.y;
  double step = fmax(0.2, fmin(0.5, 0.5 / fmax(hypot(u.x, u.y), 0.1)));
  for (double dy = -around; dy <= around; dy += step)
    for (double dx = -around; dx <= around; dx += step) {
      int right = 0;
      ApxDot o = {base.x + u.x * dx + v.x * dy, base.y + u.y * dx + v.y * dy};
      for (int k = 0; k < 25 && right + 25 - k >= best; k++) {
        int i = k % 5 - 2, j = k / 5 - 2;
        bool dark = (abs(i) > abs(j) ? abs(i) : abs(j)) != 1;
        right += (apx_scan_at(s, o.x + u.x * i + v.x * j, o.y + u.y * i + v.y * j) > 0) == dark;
      }
      double off = hypot(dx, dy);
      if (right > best) best = right, ties = 0, nearest = off, sum = (ApxDot){0, 0};
      if (right < best) continue;
      if (ties && far((ApxDot){sum.x / ties, sum.y / ties}, o) > 1.2 * hypot(u.x, u.y)) {  // another place that is as good
        if (off >= nearest) continue;
        ties = 0, sum = (ApxDot){0, 0};
      }
      nearest = fmin(nearest, off);
      sum.x += o.x, sum.y += o.y, ties++;
    }
  if (ties) *at = (ApxDot){sum.x / ties, sum.y / ties};
  return best;
}

// The part of the modules between the finders that are dark and light by turns, as they are in every code.
static double turns(const ApxScan *s, const ApxMap *map, int side) {
  int right = 0;
  for (int i = 8; i < side - 8; i++) {
    ApxDot p = apx_map(map, i + 0.5, 6.5), q = apx_map(map, 6.5, i + 0.5);
    right += ((apx_scan_at(s, p.x, p.y) > 0) == !(i & 1)) + ((apx_scan_at(s, q.x, q.y) > 0) == !(i & 1));
  }
  return right / (2.0 * (side - 16));
}

// The finders at the upper left, upper right and lower left. When less than `least` of what is between them is right, nothing more is tried.
enum { READ, NO_CODE, UNLIKELY };
static int read_square(ApxScan *s, Finder *f[3], uint8_t *dark, double least) {
  ApxDot a = f[0]->at, u = {f[1]->at.x - a.x, f[1]->at.y - a.y}, v = {f[2]->at.x - a.x, f[2]->at.y - a.y};
  double area = u.x * v.y - u.y * v.x;
  ApxDot place[3][4], to[15 + 49];  // of each finder, the corners at upper left, upper right, lower right, lower left
  double wide = 0, high = 0;
  for (int k = 0; k < 3; k++) {
    bool have[4] = {false};
    for (int i = 0; i < 4; i++) {
      ApxDot d = {f[k]->corner[i].x - f[k]->at.x, f[k]->corner[i].y - f[k]->at.y};
      double x = (d.x * v.y - d.y * v.x) / area, y = (u.x * d.y - u.y * d.x) / area;
      int q = y < 0 ? (x < 0 ? 0 : 1) : (x < 0 ? 3 : 2);
      if (have[q]) return NO_CODE;
      have[q] = true, place[k][q] = f[k]->corner[i];
      wide += fabs(x) / 6, high += fabs(y) / 6;  // twelve corners, each half a finder away
    }
  }
  // The finders' width is 7 modules, their middles are the side less 7 apart.
  double guess = (7 / wide + 7 / high) / 2 + 7;
  int sides[2] = {0, 0};
  double good[2] = {0, 0};
  ApxMap maps[2];
  bool likely = false;
  for (int side = 21; side <= APX_QR_MOST; side += 4) {
    if (fabs(side - guess) > 4 + guess * 0.12) continue;
    ApxDot from[15];
    int n = 0;
    for (int k = 0; k < 3; k++) {
      double x = k == 1 ? side - 7 : 0, y = k == 2 ? side - 7 : 0;
      const ApxDot square[5] = {{x, y}, {x + 7, y}, {x + 7, y + 7}, {x, y + 7}, {x + 3.5, y + 3.5}};
      for (int i = 0; i < 5; i++) from[n] = square[i], to[n++] = i < 4 ? place[k][i] : f[k]->at;
    }
    ApxMap map;
    if (!apx_map_fit(from, to, n, &map) || turns(s, &map, side) < least) continue;
    likely = true;
    sample(s, &map, side, dark);
    int alike, all = apx_qr_fixed(dark, side, &alike);
    double part = (double)alike / all;
    int slot = part > good[0] ? 0 : part > good[1] ? 1 : 2;
    if (!slot) sides[1] = sides[0], good[1] = good[0], maps[1] = maps[0];
    if (slot < 2) sides[slot] = side, good[slot] = part, maps[slot] = map;
  }
  for (int t = 0; t < 2; t++) {
    int side = sides[t], at[7], marks = side ? apx_qr_marks(side, at) : 0, n = 0;
    if (!side || good[t] < 0.75) continue;
    ApxDot from[15 + 49];
    for (int k = 0; k < 3; k++) {
      double x = k == 1 ? side - 7 : 0, y = k == 2 ? side - 7 : 0;
      const ApxDot square[5] = {{x, y}, {x + 7, y}, {x + 7, y + 7}, {x, y + 7}, {x + 3.5, y + 3.5}};
      for (int i = 0; i < 5; i++) from[n] = square[i], to[n++] = i < 4 ? place[k][i] : f[k]->at;
    }
    ApxMap map = maps[t];
    if (marks) {  // the one opposite of the corner first: nothing has said yet where that side is
      ApxDot p;
      if (find_mark(s, &map, side - 6.5, side - 6.5, 1.5 + side / 25.0, &p) >= 22) {
        from[n] = (ApxDot){side - 6.5, side - 6.5}, to[n++] = p;
        if (!apx_map_fit(from, to, n, &map)) continue;
      }
      for (int i = 0; i < marks; i++)
        for (int j = 0; j < marks; j++) {
          bool corner = (!i && !j) || (!i && j == marks - 1) || (i == marks - 1 && !j) || (i == marks - 1 && j == marks - 1);
          if (corner || find_mark(s, &map, at[i] + 0.5, at[j] + 0.5, 1.5, &p) < 23) continue;
          from[n] = (ApxDot){at[i] + 0.5, at[j] + 0.5}, to[n++] = p;
        }
      if (!apx_map_fit(from, to, n, &map)) continue;
    }
    for (int again = 0; again < (marks ? 2 : 1); again++) {
      const ApxMap *m = again ? &maps[t] : &map;
      sample(s, m, side, dark);
      ApxCode *c = room(1, sizeof *c);
      if (apx_qr_read(dark, side, c)) {
        const int x[4] = {0, side, side, 0}, y[4] = {0, 0, side, side};
        for (int i = 0; i < 4; i++) c->corner[i] = apx_map(m, x[i], y[i]);
        apx_scan_add(s, c);
        return READ;
      }
      apx_codes_free(c);
    }
  }
  return likely ? NO_CODE : UNLIKELY;
}

typedef struct { uint8_t f[3], done; float off; } Triple;
static int by_off(const void *a, const void *b) {
  float x = ((const Triple *)a)->off, y = ((const Triple *)b)->off;
  return x < y ? -1 : x > y;
}
void apx_scan_qr(ApxScan *s) {
  Finder *f = room(MOST_FINDERS, sizeof *f);
  int n = finders(s, f);
  size_t count = 0, space = 0;
  Triple *all = NULL;
  for (int a = 0; a < n; a++) f[a].used = apx_scan_covered(s, APX_CODE_QR, f[a].at.x, f[a].at.y);
  for (int a = 0; a < n; a++)
    for (int b = 0; b < n && !f[a].used; b++) {
      ApxDot u = {f[b].at.x - f[a].at.x, f[b].at.y - f[a].at.y};
      double lu = hypot(u.x, u.y);
      if (a == b || f[b].used || lu < f[a].size * 1.4 || lu > f[a].size * 2 * 28) continue;
      for (int c = b + 1; c < n; c++) {
        if (a == c || f[c].used) continue;
        ApxDot v = {f[c].at.x - f[a].at.x, f[c].at.y - f[a].at.y};
        double lv = hypot(v.x, v.y);
        if (lv < lu * 0.44 || lv > lu * 2.3) continue;
        double slant = fabs(u.x * v.x + u.y * v.y) / (lu * lv), legs = fabs(log(lu / lv));
        double small = fmin(f[a].size, fmin(f[b].size, f[c].size)), large = fmax(f[a].size, fmax(f[b].size, f[c].size));
        if (slant > 0.6 || legs > 0.8 || large > small * 2 || fmin(lu, lv) < large * 1.4 || fmax(lu, lv) > large * 28) continue;
        if (count == space) {
          space = space * 2 + 256;
          all = realloc(all, space * sizeof *all);
          if (!all) abort();
        }
        // Between codes in rows and columns the finders of different ones stand as evenly as those of one, but not nearer together.
        all[count++] = (Triple){{(uint8_t)a, (uint8_t)b, (uint8_t)c}, 0, (float)(slant + legs + log(large / small) * 2 + 0.05 * fmax(lu, lv) / large)};
      }
    }
  if (count) qsort(all, count, sizeof *all, by_off);
  uint8_t *dark = room(APX_QR_MOST * APX_QR_MOST, 1);
  // First those between which there is what has to be, then the best of the others, as that part may be damaged. Only the ones that were
  // sampled count against the limits.
  for (int round = 0; round < 2; round++)
    for (size_t i = 0, tries = 0; i < count && tries < (round ? 200 : 2000); i++) {
      Finder *a = &f[all[i].f[0]], *b = &f[all[i].f[1]], *c = &f[all[i].f[2]];
      if (all[i].done || a->used || b->used || c->used) continue;
      bool turned = (b->at.x - a->at.x) * (c->at.y - a->at.y) - (b->at.y - a->at.y) * (c->at.x - a->at.x) < 0;
      Finder *way[3] = {a, turned ? c : b, turned ? b : c}, *mirrored[3] = {a, way[2], way[1]};
      int one = read_square(s, way, dark, round ? 0 : 0.8), other = one == READ ? NO_CODE : read_square(s, mirrored, dark, round ? 0 : 0.8);
      if (one == READ || other == READ) a->used = b->used = c->used = true;
      all[i].done = one != UNLIKELY || other != UNLIKELY;
      tries += all[i].done;
    }
  free(f), free(all), free(dark);
}
