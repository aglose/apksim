// Finds four-sided shapes: a sheet of paper on a table, a card, a frame. At several levels of gray the picture is parted into connected
// areas, light ones and dark ones; the hull of each is brought down to four sides, and those are kept along which the picture really
// changes from inside to outside. The sides are then laid through the steepest places of the full picture.
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "Scan.h"

enum { SMALL = 400, LEVELS = 9, SAMPLES = 40 };
typedef struct { int x, y; } Spot;

static double cross(ApxDot a, ApxDot b, ApxDot c) { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x); }
static double apart(ApxDot a, ApxDot b) { return hypot(a.x - b.x, a.y - b.y); }

// Between the pixels, whose middles are at .5; the edge goes on outside.
static double at(const uint8_t *g, int w, int h, double x, double y) {
  x = fmin(fmax(x - 0.5, 0), w - 1), y = fmin(fmax(y - 0.5, 0), h - 1);
  int c = (int)x, r = (int)y, c1 = c + 1 < w ? c + 1 : c, r1 = r + 1 < h ? r + 1 : r;
  double u = x - c, v = y - r;
  return (g[r * w + c] * (1 - u) + g[r * w + c1] * u) * (1 - v) + (g[r1 * w + c] * (1 - u) + g[r1 * w + c1] * u) * v;
}

static bool meeting(ApxDot a, ApxDot b, ApxDot c, ApxDot d, ApxDot *out) {  // of the lines ab and cd
  double k = (b.x - a.x) * (d.y - c.y) - (b.y - a.y) * (d.x - c.x);
  if (fabs(k) < 1e-9) return false;
  double t = ((c.x - a.x) * (d.y - c.y) - (c.y - a.y) * (d.x - c.x)) / k;
  *out = (ApxDot){a.x + t * (b.x - a.x), a.y + t * (b.y - a.y)};
  return true;
}

// The hull of points that are sorted by rows, clockwise in the picture. Returns how many corners it has.
static int hull(const Spot *in, int n, ApxDot *out) {
  int k = 0;
  for (int turn = 0; turn < 2; turn++) {
    int from = k;
    for (int j = 0; j < n; j++) {
      Spot s = in[turn ? n - 1 - j : j];
      ApxDot p = {s.x, s.y};
      while (k >= from + 2 && cross(out[k - 2], out[k - 1], p) >= 0) k--;
      out[k++] = p;
    }
    k--;  // the last point begins the next half
  }
  return k;
}

// Takes away the side whose neighbours, made longer until they meet, add the least area, until four are left.
static bool four(ApxDot *p, int n) {
  while (n > 4) {
    int which = -1;
    double least = 1e300;
    ApxDot spot = {0, 0};
    for (int i = 0; i < n; i++) {
      ApxDot a = p[(i + n - 1) % n], b = p[i], c = p[(i + 1) % n], d = p[(i + 2) % n], m;
      if (!meeting(a, b, c, d, &m)) continue;
      double side = cross(b, c, m), whole = cross(a, b, c);
      if (side * whole > 0) continue;  // they meet on the inner side
      double area = fabs(side);
      if (area < least) least = area, which = i, spot = m;
    }
    if (which < 0) return false;
    p[which] = spot;
    int gone = (which + 1) % n;
    memmove(p + gone, p + gone + 1, (size_t)(n - 1 - gone) * sizeof *p);
    n--;
  }
  return n == 4;
}

// Moves every side to where the full picture changes most, and says how much of the sides does.
static double settle(const uint8_t *g, int w, int h, ApxDot p[4], double reach, bool dark) {
  ApxDot from[4], to[4];
  int good = 0;
  for (int i = 0; i < 4; i++) {
    ApxDot a = p[i], b = p[(i + 1) % 4];
    double long_ = apart(a, b);
    if (long_ < 4) return 0;
    double ux = (b.x - a.x) / long_, uy = (b.y - a.y) / long_, nx = uy, ny = -ux;  // n: outside, as the corners go clockwise
    double where[SAMPLES], off[SAMPLES];
    bool use[SAMPLES] = {0};
    int count = 0;
    for (int k = 0; k < SAMPLES; k++) {
      double t = long_ * (0.04 + 0.92 * k / (SAMPLES - 1)), best = 6;  // the least step that counts, of 255
      for (double o = -reach; o <= reach; o += 0.5) {
        double x = a.x + ux * t + nx * o, y = a.y + uy * t + ny * o;
        double step = 0;
        for (int s = -2; s <= 2; s++)  // a piece of the side, so that noise counts less
          step += (at(g, w, h, x + nx + 1.5 * s * ux, y + ny + 1.5 * s * uy) - at(g, w, h, x - nx + 1.5 * s * ux, y - ny + 1.5 * s * uy)) / 5;
        if (!dark) step = -step;
        if (step > best + 0.01) best = step, off[k] = o, use[k] = true;
      }
      where[k] = t;
      count += use[k];
    }
    if (count < SAMPLES / 2) return 0;
    double m = 0, c = 0;
    for (int round = 0; round < 4; round++) {
      double s = 0, st = 0, so = 0, stt = 0, sto = 0;
      for (int k = 0; k < SAMPLES; k++)
        if (use[k]) s++, st += where[k], so += off[k], stt += where[k] * where[k], sto += where[k] * off[k];
      double d = s * stt - st * st;
      if (s < SAMPLES / 3 || fabs(d) < 1e-9) return 0;
      m = (s * sto - st * so) / d, c = (so - m * st) / s;
      double limit = round < 2 ? fmax(1.5, reach / (2 << round)) : 1;
      for (int k = 0; k < SAMPLES; k++) use[k] = use[k] && fabs(off[k] - (m * where[k] + c)) <= limit;
    }
    for (int k = 0; k < SAMPLES; k++) good += use[k];
    from[i] = (ApxDot){a.x + nx * c, a.y + ny * c};
    to[i] = (ApxDot){b.x + nx * (c + m * long_), b.y + ny * (c + m * long_)};
  }
  for (int i = 0; i < 4; i++)
    if (!meeting(from[(i + 3) % 4], to[(i + 3) % 4], from[i], to[i], &p[i])) return 0;
  return good / (4.0 * SAMPLES);
}

static bool fits(const ApxDot p[4], int w, int h, const ApxQuadRules *r) {
  double side[4];
  for (int i = 0; i < 4; i++) {
    ApxDot a = p[(i + 3) % 4], b = p[i], c = p[(i + 1) % 4];
    if (cross(a, b, c) <= 0) return false;  // not convex
    side[i] = apart(b, c);
    double cosine = ((a.x - b.x) * (c.x - b.x) + (a.y - b.y) * (c.y - b.y)) / (apart(a, b) * side[i]);
    if (fabs(acos(fmin(fmax(cosine, -1), 1)) * 180 / M_PI - 90) > r->tolerance) return false;
    if (b.x < -1 || b.y < -1 || b.x > w + 1 || b.y > h + 1) return false;
  }
  double one = (side[0] + side[2]) / 2, two = (side[1] + side[3]) / 2, ratio = fmin(one, two) / fmax(one, two);
  return ratio >= r->least_ratio && ratio <= r->most_ratio && fmin(one, two) >= r->least_size * (w < h ? w : h);
}

int apx_quads_find(const uint8_t *gray, int w, int h, const ApxQuadRules *rules, ApxQuad *out, int most) {
  if (w < 8 || h < 8 || most <= 0) return 0;
  double scale = fmax(1, (w > h ? w : h) / (double)SMALL);
  int sw = (int)ceil(w / scale), sh = (int)ceil(h / scale), all = sw * sh, count = 0;
  uint8_t *g = malloc((size_t)all), *seen = malloc((size_t)all);
  Spot *stack = malloc((size_t)all * sizeof *stack), *edge = malloc((size_t)sh * 2 * sizeof *edge);
  int *left = malloc((size_t)sh * sizeof *left), *right = malloc((size_t)sh * sizeof *right);
  ApxDot *round = malloc(((size_t)sh * 4 + 8) * sizeof *round);
  if (!g || !seen || !stack || !edge || !left || !right || !round) abort();
  int low = 255, high = 0;
  for (int y = 0; y < sh; y++)
    for (int x = 0; x < sw; x++) {
      int x0 = (int)(x * scale), y0 = (int)(y * scale), x1 = (int)((x + 1) * scale), y1 = (int)((y + 1) * scale), n = 0;
      long sum = 0;
      if (x1 > w) x1 = w;
      if (y1 > h) y1 = h;
      for (int r = y0; r < y1; r++)
        for (int c = x0; c < x1; c++) sum += gray[r * w + c], n++;
      int v = n ? (int)(sum / n) : gray[(y0 < h ? y0 : h - 1) * w + (x0 < w ? x0 : w - 1)];
      g[y * sw + x] = (uint8_t)v;
      if (v < low) low = v;
      if (v > high) high = v;
    }
  double least = fmax(4, rules->least_size * (w < h ? w : h) / scale * 0.8);  // the box around it is not smaller than its short side
  for (int level = 1; level <= LEVELS && high - low >= 12; level++) {
    int split = low + (high - low) * level / (LEVELS + 1);
    memset(seen, 0, (size_t)all);
    for (int start = 0; start < all; start++) {
      if (seen[start]) continue;
      bool dark = g[start] <= split;
      int depth = 0, x0 = sw, x1 = 0, y0 = sh, y1 = 0;
      stack[depth++] = (Spot){start % sw, start / sw};
      seen[start] = 1;
      while (depth) {
        Spot s = stack[--depth];
        if (s.y < y0 || s.y > y1) {  // a new row, which may be some rows away from none that was seen: they are filled one by one
          if (y0 > y1) y0 = y1 = s.y, left[s.y] = right[s.y] = s.x;
          else if (s.y < y0) y0 = s.y, left[s.y] = right[s.y] = s.x;
          else y1 = s.y, left[s.y] = right[s.y] = s.x;
        }
        if (s.x < left[s.y]) left[s.y] = s.x;
        if (s.x > right[s.y]) right[s.y] = s.x;
        if (s.x < x0) x0 = s.x;
        if (s.x > x1) x1 = s.x;
        for (int d = 0; d < 4; d++) {
          int x = s.x + (d == 0) - (d == 1), y = s.y + (d == 2) - (d == 3);
          if (x < 0 || y < 0 || x >= sw || y >= sh || seen[y * sw + x] || (g[y * sw + x] <= split) != dark) continue;
          seen[y * sw + x] = 1;
          stack[depth++] = (Spot){x, y};
        }
      }
      if (x0 == 0 || y0 == 0 || x1 == sw - 1 || y1 == sh - 1) continue;  // not wholly in the picture
      if (x1 - x0 + 1 < least || y1 - y0 + 1 < least) continue;
      int n = 0;  // the corners of pixels, sorted by rows
      Spot *e = realloc(edge, (size_t)(y1 - y0 + 1) * 4 * sizeof *edge);
      if (!e) abort();
      edge = e;
      for (int y = y0; y <= y1 + 1; y++) {
        int l = y > y1 ? left[y1] : y > y0 && left[y - 1] < left[y] ? left[y - 1] : left[y];
        int r = y > y1 ? right[y1] : y > y0 && right[y - 1] > right[y] ? right[y - 1] : right[y];
        edge[n++] = (Spot){l, y}, edge[n++] = (Spot){r + 1, y};
      }
      n = hull(edge, n, round);
      if (n < 4) continue;
      double inner = 0, outer = 0;
      for (int i = 1; i + 1 < n; i++) inner += cross(round[0], round[i], round[i + 1]) / 2;
      if (inner < 0) {  // clockwise in the picture means a positive area here
        for (int i = 0; i < n / 2; i++) {
          ApxDot t = round[i];
          round[i] = round[n - 1 - i], round[n - 1 - i] = t;
        }
        inner = -inner;
      }
      if (!four(round, n)) continue;
      outer = (cross(round[0], round[1], round[2]) + cross(round[0], round[2], round[3])) / 2;
      if (outer <= 0 || inner / outer < 0.85) continue;
      ApxQuad q = {.area = 0};
      int first = 0;
      for (int i = 0; i < 4; i++) {
        round[i].x *= scale, round[i].y *= scale;
        if (round[i].x + round[i].y < round[first].x + round[first].y) first = i;
      }
      for (int i = 0; i < 4; i++) q.corner[i] = round[(first + i) % 4];
      double good = settle(gray, w, h, q.corner, 2 * scale + 1, dark);
      if (good > 0) good = settle(gray, w, h, q.corner, scale + 1, dark);
      if (good < 0.7 || good < rules->confidence || !fits(q.corner, w, h, rules)) continue;
      q.confidence = good;
      q.area = (cross(q.corner[0], q.corner[1], q.corner[2]) + cross(q.corner[0], q.corner[2], q.corner[3])) / 2;
      bool twice = false;
      double near = fmax(3 * scale, sqrt(q.area) * 0.05);  // the two edges of a frame's line are one shape
      for (int i = 0; i < count && !twice; i++) {
        bool same = false;
        for (int turn = 0; turn < 4 && !same; turn++) {  // the first corner may be another one, at 45 degrees
          same = true;
          for (int k = 0; k < 4 && same; k++) same = apart(out[i].corner[k], q.corner[(k + turn) % 4]) < near;
        }
        if (same && (twice = true) && (q.confidence > out[i].confidence + 0.02 || (q.confidence > out[i].confidence - 0.02 && q.area > out[i].area * 1.01))) {
          // the clearer one stays, or the outer one
          memmove(out + i, out + i + 1, (size_t)(count - i - 1) * sizeof *out);
          count--, twice = false, i--;
        }
      }
      if (twice) continue;
      int place = 0;
      while (place < count && out[place].area >= q.area) place++;
      if (place >= most) continue;
      if (count == most) count--;
      memmove(out + place + 1, out + place, (size_t)(count - place) * sizeof *out);
      out[place] = q, count++;
    }
  }
  free(g), free(seen), free(stack), free(edge), free(left), free(right), free(round);
  return count;
}
