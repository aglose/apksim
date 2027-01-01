// Curves of scene files as points along them.
#ifndef APX_CURVES_H
#define APX_CURVES_H
#include <stdint.h>
#include <simd/simd.h>
enum { APX_CURVE_LINEAR, APX_CURVE_BEZIER, APX_CURVE_BSPLINE, APX_CURVE_CATMULL, APX_CURVE_HERMITE, APX_CURVE_NURBS };
enum { APX_CURVE_OPEN, APX_CURVE_PERIODIC, APX_CURVE_PINNED };
typedef struct {
  simd_float3 at;
  uint32_t k[4];  // the control points that it is a mix of, within the curve, and how much of each
  float w[4];
  float along;    // in segments
} ApxCurvePoint;
typedef struct {
  int kind, wrap;
  const float *points, *tangents;  // three numbers each
  uint32_t count;
  int order;                       // of NURBS, with their knots (count + order) and, or NULL, the weight of each point
  const double *knots;
  const float *weights;
} ApxCurve;
uint32_t apx_curve_segments(const ApxCurve *c);                                       // 0: too few points
uint32_t apx_curve_points(const ApxCurve *c, ApxCurvePoint *out, uint32_t room);      // how many there are; `out` may be NULL to ask only that
// A tube around a line: `sides` points and normals for each, and three indexes for each triangle, 6 * sides * (count - 1) + 6 * (sides - 2) of them.
void apx_curve_tube(const ApxCurvePoint *p, const float *radius, uint32_t count, int sides, uint32_t first, float *points, float *normals, uint32_t *index);
#endif
