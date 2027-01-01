// Solid shapes and how two of them touch. Everything here is convex, except for lists of triangles, which are taken one triangle at a time.
#ifndef APX_BODIES_H
#define APX_BODIES_H
#include <simd/simd.h>
typedef simd_double3 D3;
typedef simd_double3x3 D33;
typedef struct { D33 turn; D3 at; } ApxPose;
enum { APX_BALL, APX_BRICK, APX_CAPSULE, APX_CYLINDER, APX_CONE, APX_HULL, APX_FACES };
typedef struct {
  int kind;
  ApxPose pose;      // in the body
  D3 half;           // of a brick; else x: the radius, y: half of the height
  double top;        // the upper radius of a cone
  const D3 *points;  // of a hull or a list of triangles
  int count;
  const int *corners;  // three for each triangle
  int triangles;
  double margin;     // how far from it others stay
} ApxSolid;
typedef struct { D3 at, normal; double gap; } ApxTouch;  // normal: from the second to the first; gap: negative inside each other
static inline D3 apx_out(const ApxPose *p, D3 v) { return simd_mul(p->turn, v) + p->at; }
static inline D3 apx_in(const ApxPose *p, D3 v) { return simd_mul(simd_transpose(p->turn), v - p->at); }
ApxPose apx_pose(const ApxPose *outer, const ApxPose *inner);
void apx_solid_box(const ApxSolid *s, const ApxPose *p, D3 *low, D3 *high);
// The places where two solids touch or nearly do (within `near`): at most `room`, 4 are enough for a pair of convex ones.
int apx_touch(const ApxSolid *a, const ApxPose *pa, const ApxSolid *b, const ApxPose *pb, double near, ApxTouch *out, int room);
// How far along `way` from `from` a ray meets it, from 0 to 1, or 2. faces: triangles are met from behind too.
double apx_ray(const ApxSolid *s, const ApxPose *p, D3 from, D3 way, int behind, D3 *normal);
#endif
