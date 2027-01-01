#include "Ink.h"
#include <math.h>

static double cell(int x, int y, uint32_t seed) {
  uint32_t h = (uint32_t)x * 0x9E3779B1u ^ (uint32_t)y * 0x85EBCA77u ^ seed * 0xC2B2AE3Du;
  h ^= h >> 15;
  h *= 0x2C1B3C6Du;
  h ^= h >> 12;
  h *= 0x297A2D39u;
  h ^= h >> 15;
  return (h & 0xFFFF) / 65535.0;
}
static double noise(double x, double y, uint32_t seed) {
  double fx = floor(x), fy = floor(y), u = x - fx, v = y - fy;
  int i = (int)fx, j = (int)fy;
  u = u * u * (3 - 2 * u);
  v = v * v * (3 - 2 * v);
  double a = cell(i, j, seed), b = cell(i + 1, j, seed), c = cell(i, j + 1, seed), d = cell(i + 1, j + 1, seed);
  return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v;
}

void apx_ink_line(ApxInkMask *m, ApxInkDot a, ApxInkDot b, const ApxInkLook *look) {
  if (!(isfinite(a.x) && isfinite(a.y) && isfinite(b.x) && isfinite(b.y))) return;
  double reach = fmax(fmax(a.w, a.h), fmax(b.w, b.h)) / 2 + 1.5;
  double left = fmin(a.x, b.x) - reach - m->x, right = fmax(a.x, b.x) + reach - m->x;
  double top = fmin(a.y, b.y) - reach - m->y, bottom = fmax(a.y, b.y) + reach - m->y;
  if (right < 0 || bottom < 0 || left >= m->w || top >= m->h) return;
  int x0 = left < 0 ? 0 : (int)left, x1 = right >= m->w ? m->w : (int)right + 1;
  int y0 = top < 0 ? 0 : (int)top, y1 = bottom >= m->h ? m->h : (int)bottom + 1;
  // Measured where the nib is a circle: turned, and stretched across.
  double cosine = cos(a.angle), sine = sin(a.angle);
  double w = fmax(a.w + b.w, 0.02), h = fmax(a.h + b.h, 0.02), k = w / h;
  double dx = b.x - a.x, dy = b.y - a.y, ux = dx * cosine + dy * sine, uy = (dy * cosine - dx * sine) * k, uu = ux * ux + uy * uy;
  for (int y = y0; y < y1; y++) {
    for (int x = x0; x < x1; x++) {
      double px = x + 0.5 + m->x - a.x, py = y + 0.5 + m->y - a.y;
      double qx = px * cosine + py * sine, qy = (py * cosine - px * sine) * k;
      double t = uu > 0 ? (qx * ux + qy * uy) / uu : 0;
      t = t < 0 ? 0 : t > 1 ? 1 : t;
      double rx = qx - t * ux, ry = qy - t * uy, d = sqrt(rx * rx + ry * ry);
      double r = (a.w + (b.w - a.w) * t) / 2;
      double slope = d > 1e-6 ? sqrt(rx * rx + ry * ry * k * k) / d : 1;  // of d, for each pixel
      double c = (r - d) / slope + 0.5;
      // Thinner than a pixel, it is lighter instead.
      if (r < 0.5) c = (1 - d / slope) * 2 * r;
      if (c <= 0) continue;
      if (c > 1) c = 1;
      if (look->soft > 0 && r > 0) {
        double e = d / r, s = 1 - look->soft;
        if (e > s) c *= 1 - (e - s) / (1 - s + 1e-9) * 0.85;
        if (c <= 0) continue;
      }
      c *= a.opacity + (b.opacity - a.opacity) * t;
      if (look->grain > 0) {
        double n = noise((x + m->x - look->gx) / look->grainScale, (y + m->y - look->gy) / look->grainScale, look->seed);
        c *= 1 - look->grain * (n < 0.35 ? 1 : n > 0.65 ? 0 : (0.65 - n) / 0.3);
      }
      int v = (int)(c * 255 + 0.5);
      uint8_t *at = &m->a[(size_t)y * m->w + x];
      if (v > *at) *at = v > 255 ? 255 : v;
    }
  }
  if (m->x1 <= m->x0) {
    m->x0 = x0, m->y0 = y0, m->x1 = x1, m->y1 = y1;
  } else {
    if (x0 < m->x0) m->x0 = x0;
    if (y0 < m->y0) m->y0 = y0;
    if (x1 > m->x1) m->x1 = x1;
    if (y1 > m->y1) m->y1 = y1;
  }
}

static uint32_t times(uint32_t a, uint32_t b) {
  uint32_t t = a * b + 128;
  return (t + (t >> 8)) >> 8;
}
void apx_ink_over(uint8_t *bgra, const ApxInkMask *m, const double rgba[4]) {
  uint32_t full[4];
  for (int i = 0; i < 4; i++) {
    double v = i == 3 ? rgba[3] : rgba[2 - i] * rgba[3];
    full[i] = v <= 0 ? 0 : v >= 1 ? 255 : (uint32_t)(v * 255 + 0.5);
  }
  for (int y = m->y0; y < m->y1; y++) {
    const uint8_t *a = &m->a[(size_t)y * m->w];
    uint8_t *p = &bgra[((size_t)y * m->w + m->x0) * 4];
    for (int x = m->x0; x < m->x1; x++, p += 4) {
      if (!a[x]) continue;
      uint32_t rest = 255 - times(full[3], a[x]);
      for (int i = 0; i < 4; i++) p[i] = times(full[i], a[x]) + times(p[i], rest);
    }
  }
}
void apx_ink_away(uint8_t *bgra, const ApxInkMask *m) {
  for (int y = m->y0; y < m->y1; y++) {
    const uint8_t *a = &m->a[(size_t)y * m->w];
    uint8_t *p = &bgra[((size_t)y * m->w + m->x0) * 4];
    for (int x = m->x0; x < m->x1; x++, p += 4) {
      if (!a[x]) continue;
      for (int i = 0; i < 4; i++) p[i] = times(p[i], 255 - a[x]);
    }
  }
}
