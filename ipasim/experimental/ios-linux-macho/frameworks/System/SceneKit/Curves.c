// See Curves.h. The formulas are those that the specification of UsdGeom gives for each basis; NURBS by de Boor's algorithm.
#include "Curves.h"
#include <math.h>
#include <stddef.h>
typedef simd_float3 V3;
enum { STEPS = 8, MOST_ORDER = 16 };  // of a curved segment

static V3 point(const float *f, uint32_t i) { return (V3){f[3 * i], f[3 * i + 1], f[3 * i + 2]}; }
static uint32_t spans(const ApxCurve *c) {  // pieces of a NURBS that have a length
  uint32_t n = 0;
  if (c->order < 2 || c->order > MOST_ORDER || (uint32_t)c->order > c->count || !c->knots) return 0;
  for (uint32_t i = 0; i + 1 < c->count + (uint32_t)c->order; i++) if (!(c->knots[i + 1] >= c->knots[i]) || !isfinite(c->knots[i + 1] - c->knots[i])) return 0;
  for (uint32_t i = (uint32_t)c->order - 1; i < c->count; i++) n += c->knots[i + 1] > c->knots[i];
  return n;
}
uint32_t apx_curve_segments(const ApxCurve *c) {
  uint32_t n = c->count;
  int around = c->wrap == APX_CURVE_PERIODIC;
  switch (c->kind) {
    case APX_CURVE_LINEAR: return n < 2 ? 0 : around && n > 2 ? n : n - 1;
    case APX_CURVE_HERMITE: return n < 2 || !c->tangents ? 0 : n - 1;
    case APX_CURVE_BEZIER: return around ? n / 3 : n < 4 ? 0 : (n - 4) / 3 + 1;
    case APX_CURVE_NURBS: return spans(c);
    default: return around ? (n < 3 ? 0 : n) : c->wrap == APX_CURVE_PINNED ? (n < 2 ? 0 : n - 1) : n < 4 ? 0 : n - 3;
  }
}
static ApxCurvePoint nurbs(const ApxCurve *c, uint32_t span, double t, float along) {
  int d = c->order - 1;
  simd_double4 v[MOST_ORDER];
  for (int j = 0; j <= d; j++) {
    uint32_t i = span - (uint32_t)d + (uint32_t)j;
    double w = c->weights ? c->weights[i] : 1;
    V3 p = point(c->points, i);
    v[j] = (simd_double4){p.x * w, p.y * w, p.z * w, w};
  }
  for (int r = 1; r <= d; r++)
    for (int j = d; j >= r; j--) {
      uint32_t i = span - (uint32_t)d + (uint32_t)j;
      double low = c->knots[i], wide = c->knots[i + 1 + (uint32_t)(d - r)] - low, a = wide > 0 ? (t - low) / wide : 0;
      v[j] = v[j - 1] * (1 - a) + v[j] * a;
    }
  double w = fabs(v[d].w) > 1e-12 ? v[d].w : 1;
  double from = c->knots[d], to = c->knots[c->count], at = to > from ? (t - from) / (to - from) * (c->count - 1) : 0;
  uint32_t k = (uint32_t)fmin(c->count - 2, fmax(0, floor(at)));
  float part = (float)(at - k);
  return (ApxCurvePoint){{(float)(v[d].x / w), (float)(v[d].y / w), (float)(v[d].z / w)}, {k, k + 1, k, k}, {1 - part, part, 0, 0}, along};
}
static ApxCurvePoint sample(const ApxCurve *c, uint32_t s, float t) {
  uint32_t n = c->count;
  ApxCurvePoint p = {.along = (float)s + t};
  float u = 1 - t, *w = p.w;
  if (c->kind == APX_CURVE_LINEAR || c->kind == APX_CURVE_HERMITE) {
    p.k[0] = s, p.k[1] = (s + 1) % n, w[0] = u, w[1] = t;
    p.at = point(c->points, p.k[0]) * u + point(c->points, p.k[1]) * t;
    if (c->kind == APX_CURVE_HERMITE)
      p.at = point(c->points, s) * (2 * t * t * t - 3 * t * t + 1) + point(c->points, s + 1) * (3 * t * t - 2 * t * t * t) + point(c->tangents, s) * (t * t * t - 2 * t * t + t) + point(c->tangents, s + 1) * (t * t * t - t * t);
    return p;
  }
  if (c->kind == APX_CURVE_BEZIER) {
    for (uint32_t i = 0; i < 4; i++) p.k[i] = (3 * s + i) % n;
    w[0] = u * u * u, w[1] = 3 * u * u * t, w[2] = 3 * u * t * t, w[3] = t * t * t;
  } else {
    if (c->kind == APX_CURVE_BSPLINE) w[0] = u * u * u / 6, w[1] = (3 * t * t * t - 6 * t * t + 4) / 6, w[2] = (-3 * t * t * t + 3 * t * t + 3 * t + 1) / 6, w[3] = t * t * t / 6;
    else w[0] = (-t * t * t + 2 * t * t - t) / 2, w[1] = (3 * t * t * t - 5 * t * t + 2) / 2, w[2] = (-3 * t * t * t + 4 * t * t + t) / 2, w[3] = (t * t * t - t * t) / 2;
    if (c->wrap != APX_CURVE_PINNED) for (uint32_t i = 0; i < 4; i++) p.k[i] = (s + i) % n;
    else {  // it goes through its ends, as if there were a point more at each, as far away as the next one
      p.k[0] = s ? s - 1 : 0, p.k[1] = s, p.k[2] = s + 1, p.k[3] = s + 2 < n ? s + 2 : n - 1;
      if (!s) w[1] += 2 * w[0], w[2] -= w[0], w[0] = 0;
      if (s + 2 >= n) w[2] += 2 * w[3], w[1] -= w[3], w[3] = 0;
    }
  }
  p.at = (V3){0, 0, 0};
  for (int i = 0; i < 4; i++) p.at += point(c->points, p.k[i]) * w[i];
  return p;
}
uint32_t apx_curve_points(const ApxCurve *c, ApxCurvePoint *out, uint32_t room) {
  uint32_t segments = apx_curve_segments(c), steps = c->kind == APX_CURVE_LINEAR ? 1 : STEPS, n = 0;
  if (!segments || segments > 1u << 26) return 0;
  if (!out) return segments * steps + 1;
  if (room < segments * steps + 1) return 0;
  if (c->kind == APX_CURVE_NURBS) {
    uint32_t s = 0;
    for (uint32_t i = (uint32_t)c->order - 1; i < c->count; i++) {
      double a = c->knots[i], b = c->knots[i + 1];
      if (!(b > a)) continue;
      s++;
      for (uint32_t k = 0; k < steps + (s == segments); k++) out[n++] = nurbs(c, i, a + (b - a) * k / steps, (float)(s - 1) + (float)k / (float)steps);
    }
    return n;
  }
  for (uint32_t s = 0; s < segments; s++)
    for (uint32_t k = 0; k < steps + (s + 1 == segments); k++) out[n++] = sample(c, s, (float)k / (float)steps);
  return n;
}
static V3 unit(V3 v, V3 otherwise) { float l = simd_length(v); return l > 1e-12f && isfinite(l) ? v / l : otherwise; }
void apx_curve_tube(const ApxCurvePoint *p, const float *radius, uint32_t count, int sides, uint32_t first, float *points, float *normals, uint32_t *index) {
  V3 way = {0, 0, 0}, x = {0, 0, 0};
  for (uint32_t i = 0; i + 1 < count && !simd_any(way != 0); i++) way = unit(p[i + 1].at - p[i].at, way);
  if (!simd_any(way != 0)) way = (V3){1, 0, 0};
  x = unit(simd_cross(way, fabsf(way.x) < 0.7f ? (V3){1, 0, 0} : (V3){0, 1, 0}), (V3){0, 1, 0});
  for (uint32_t i = 0; i < count; i++) {
    V3 before = i ? unit(p[i].at - p[i - 1].at, way) : (V3){0, 0, 0}, after = i + 1 < count ? unit(p[i + 1].at - p[i].at, way) : (V3){0, 0, 0};
    way = unit(before + after, way);
    x = unit(x - way * simd_dot(x, way), unit(simd_cross(way, (V3){way.y, way.z, -way.x}), x));  // as little turned from one to the next as can be
    V3 y = simd_cross(way, x);
    for (int k = 0; k < sides; k++) {
      float a = 2 * (float)M_PI * k / sides;
      V3 n = x * cosf(a) + y * sinf(a), q = p[i].at + n * radius[i];
      size_t to = ((size_t)i * sides + k) * 3;
      for (int e = 0; e < 3; e++) points[to + e] = q[e], normals[to + e] = n[e];
      if (i + 1 == count) continue;
      uint32_t a0 = first + i * sides + k, a1 = first + i * sides + (k + 1) % sides, b0 = a0 + sides, b1 = a1 + sides, six[6] = {a0, a1, b1, a0, b1, b0};
      for (int e = 0; e < 6; e++) *index++ = six[e];
    }
  }
  for (int k = 1; k + 1 < sides; k++) {  // both ends are closed
    uint32_t end = first + (count - 1) * sides, six[6] = {first, first + k + 1, first + k, end, end + k, end + k + 1};
    for (int e = 0; e < 6; e++) *index++ = six[e];
  }
}
