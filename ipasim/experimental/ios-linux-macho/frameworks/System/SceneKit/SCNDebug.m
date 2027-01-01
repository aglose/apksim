// The lines that SCNDebugOptions add to a picture, but for boxes and wireframes, which SCNRender.m draws. UNDOCUMENTED: all shapes and colors.
#import "Physics_Private.h"

typedef struct { NSMutableData *points; } Lines;  // two for each line
static void line(Lines l, V3 a, V3 b) { V3 p[2] = {a, b}; [l.points appendBytes:p length:sizeof p]; }
static void loop(Lines l, M4 m, V3 middle, V3 x, V3 y, float from, float to) {  // the part of an ellipse with these half axes
  enum { STEPS = 32 };
  V3 last = {0, 0, 0};
  for (int i = 0; i <= STEPS; i++) {
    float a = from + (to - from) * i / STEPS;
    V3 p = apx_point(m, middle + x * cosf(a) + y * sinf(a));
    if (i) line(l, last, p);
    last = p;
  }
}
static void around(Lines l, M4 m, V3 middle, V3 x, V3 y) { loop(l, m, middle, x, y, 0, 2 * (float)M_PI); }
static void ball(Lines l, M4 m, V3 middle, V3 half) {
  V3 x = {half.x, 0, 0}, y = {0, half.y, 0}, z = {0, 0, half.z};
  around(l, m, middle, x, y), around(l, m, middle, y, z), around(l, m, middle, z, x);
}
static void cross(Lines l, V3 at, float size) {
  for (int i = 0; i < 3; i++) { V3 d = {0, 0, 0}; d[i] = size; line(l, at - d, at + d); }
}
static void box(Lines l, V3 corners[8]) {
  static const uint8_t sides[24] = {0, 1, 1, 3, 3, 2, 2, 0, 4, 5, 5, 7, 7, 6, 6, 4, 0, 4, 1, 5, 2, 6, 3, 7};
  for (int i = 0; i < 24; i += 2) line(l, corners[sides[i]], corners[sides[i + 1]]);
}
static void boxAt(Lines l, M4 m, V3 middle, V3 half) {
  V3 c[8];
  for (int i = 0; i < 8; i++) c[i] = apx_point(m, middle + (V3){i & 1 ? half.x : -half.x, i & 2 ? half.y : -half.y, i & 4 ? half.z : -half.z});
  box(l, c);
}
static V3 f3(D3 v) { return (V3){(float)v.x, (float)v.y, (float)v.z}; }
static void solid(Lines l, const ApxSolid *s, const ApxPose *p) {
  ApxPose at = apx_pose(p, &s->pose);
  M4 m = {{simd_make_float4(f3(at.turn.columns[0]), 0), simd_make_float4(f3(at.turn.columns[1]), 0), simd_make_float4(f3(at.turn.columns[2]), 0), simd_make_float4(f3(at.at), 1)}};
  float r = s->half.x, h = s->half.y, top = s->kind == APX_CONE ? s->top : r;
  V3 x = {1, 0, 0}, y = {0, 1, 0}, z = {0, 0, 1};
  switch (s->kind) {
    case APX_BALL: ball(l, m, (V3){0, 0, 0}, (V3){r, r, r}); break;
    case APX_BRICK: boxAt(l, m, (V3){0, 0, 0}, simd_min(f3(s->half), (V3){1e5f, 1e5f, 1e5f})); break;
    case APX_CAPSULE:
      for (int i = 0; i < 2; i++) {
        V3 side = i ? z : x;
        loop(l, m, y * h, side * r, y * r, 0, (float)M_PI), loop(l, m, y * -h, side * r, y * -r, 0, (float)M_PI);
      }  // fall through: its tube
    case APX_CYLINDER: case APX_CONE:
      around(l, m, y * -h, x * r, z * r);
      if (top > 0) around(l, m, y * h, x * top, z * top);
      for (int i = 0; i < 4; i++) { V3 d = i & 2 ? z : x; if (i & 1) d = -d; line(l, apx_point(m, d * r - y * h), apx_point(m, d * top + y * h)); }
      break;
    case APX_HULL:  // its outline along each axis
      for (int k = 0; k < 3; k++) {
        int first = -1, last = -1;
        for (int i = 0; i < 32; i++) {
          D3 way = {0, 0, 0};
          way[k] = cos(i * M_PI / 16), way[(k + 1) % 3] = sin(i * M_PI / 16);
          int best = 0;
          for (int j = 1; j < s->count; j++) if (simd_dot(s->points[j] - s->points[best], way) > 1e-9) best = j;
          if (last >= 0 && best != last) line(l, apx_point(m, f3(s->points[last])), apx_point(m, f3(s->points[best])));
          if (first < 0) first = best;
          last = best;
        }
        if (first >= 0 && last != first) line(l, apx_point(m, f3(s->points[last])), apx_point(m, f3(s->points[first])));
      }
      break;
    case APX_FACES:
      for (int i = 0; i < 3 * s->triangles; i++) line(l, apx_point(m, f3(s->points[s->corners[i]])), apx_point(m, f3(s->points[s->corners[i % 3 == 2 ? i - 2 : i + 1]])));
      break;
    default: break;
  }
}
static void constraint(Lines l, SCNConstraint *c, SCNNode *n, V3 at, float size) {
  SCNNode *target = [c respondsToSelector:@selector(target)] ? [(SCNLookAtConstraint *)c target] : nil;  // several kinds have one
  if ([c isKindOfClass:SCNIKConstraint.class]) {
    SCNIKConstraint *k = (id)c;
    V3 last = at;
    int most = 256;
    for (SCNNode *b = n; b && b != k.chainRootNode && most--; b = b->_apxAbove) {
      if (!b->_apxAbove) break;
      V3 up = b->_apxAbove._apxWorldNow.columns[3].xyz;
      line(l, last, up), last = up;
    }
    V3 to = V3From(k.targetPosition);
    line(l, at, to), cross(l, to, size);
  } else if (target) {
    M4 m = target._apxWorldNow;
    V3 to = m.columns[3].xyz;
    if ([c isKindOfClass:SCNLookAtConstraint.class]) to = apx_point(m, V3From(((SCNLookAtConstraint *)c).targetOffset));
    line(l, at, to), cross(l, to, size);
    if ([c isKindOfClass:SCNDistanceConstraint.class]) {
      SCNDistanceConstraint *d = (id)c;
      M4 there = matrix_identity_float4x4;
      there.columns[3] = simd_make_float4(to, 1);
      for (int i = 0; i < 2; i++) { float r = i ? d.maximumDistance : d.minimumDistance; if (r > 0 && r < 1e6f) ball(l, there, (V3){0, 0, 0}, (V3){r, r, r}); }
    }
  } else cross(l, at, size);
}

void ApxSCNOutlines(SCNNode *n, SCNDebugOptions what, M4 world, SCNNode *eye, void (^draw)(NSData *points, UIColor *color)) {
  V3 at = world.columns[3].xyz;
  void (^each)(SCNDebugOptions, UIColor *, void (^)(Lines)) = ^(SCNDebugOptions which, UIColor *color, void (^add)(Lines)) {
    if (!(what & which)) return;
    Lines l = {[NSMutableData new]};
    add(l);
    if (l.points.length) draw(l.points, color);
  };
  M4 plain = matrix_identity_float4x4;  // the node without its scale
  ApxPlace parts = ApxSCNParts(world);
  plain = ApxSCNCompose(at, parts.turn, (V3){1, 1, 1});
  static const float SIZE = .25f;  // of a mark
  if (n.light) {
    SCNLight *light = n.light;
    BOOL spot = [light.type isEqual:SCNLightTypeSpot], omni = [light.type isEqual:SCNLightTypeOmni];
    each(SCNDebugOptionShowLightInfluences, UIColor.yellowColor, ^(Lines l) {
      cross(l, at, SIZE);
      if (spot || [light.type isEqual:SCNLightTypeDirectional] || [light.type isEqual:SCNLightTypeArea] || [light.type isEqual:SCNLightTypeIES]) line(l, at, apx_point(plain, (V3){0, 0, -4 * SIZE}));
    });
    each(SCNDebugOptionShowLightExtents, UIColor.yellowColor, ^(Lines l) {  // without an end to its light an omni has no extent to show, and a spot has that of its shadow
      float end = light.attenuationEndDistance;
      if (omni && end > 0) ball(l, plain, (V3){0, 0, 0}, (V3){end, end, end});
      if (!spot) return;
      if (!(end > 0)) end = light.zFar;
      float r = end * tanf(MIN(179, MAX(0, light.spotOuterAngle)) * (float)M_PI / 360);
      around(l, plain, (V3){0, 0, -end}, (V3){r, 0, 0}, (V3){0, r, 0});
      for (int i = 0; i < 4; i++) line(l, at, apx_point(plain, (V3){i < 2 ? (i ? r : -r) : 0, i > 1 ? (i > 2 ? r : -r) : 0, -end}));
    });
  }
  if (n.camera && n != eye)
    each(SCNDebugOptionShowCameras, UIColor.cyanColor, ^(Lines l) {
      M4 back = [n.camera _apxProjection:CGSizeMake(4, 3)];  // nobody knows the size of its picture
      if (!(fabsf(simd_determinant(back)) > 0)) return;
      back = simd_inverse(back);
      V3 c[8];
      for (int i = 0; i < 8; i++) {
        V4 p = simd_mul(back, (V4){i & 1 ? 1 : -1, i & 2 ? 1 : -1, i & 4 ? 1 : -1, 1});
        c[i] = apx_point(plain, p.xyz / p.w);
      }
      box(l, c), cross(l, at, SIZE);
    });
  if (n.physicsBody)
    each(SCNDebugOptionShowPhysicsShapes, UIColor.greenColor, ^(Lines l) {
      SCNPhysicsBody *b = n.physicsBody;
      if (![b _apxSolidsMade]) return;
      ApxPose p = {ApxSCNTurnOf(world), d3f(at)};
      for (int i = 0; i < b->_apxSolid->_count; i++) solid(l, b->_apxSolid->_all + i, &p);
    });
  if (n.physicsField)
    each(SCNDebugOptionShowPhysicsFields, UIColor.magentaColor, ^(Lines l) {
      SCNPhysicsField *f = n.physicsField;
      V3 half = simd_abs(V3From(f.halfExtent)), middle = V3From(f.offset);
      cross(l, apx_point(world, middle), SIZE);
      if (simd_any(half > (V3){1e6f, 1e6f, 1e6f})) return;  // it has no end
      if (f.usesEllipsoidalExtent) ball(l, world, middle, half);
      else boxAt(l, world, middle, half);
    });
  if (n.skinner)
    each(SCNDebugOptionShowSkeletons, UIColor.redColor, ^(Lines l) {
      NSSet<SCNNode *> *bones = [NSSet setWithArray:n.skinner.bones];
      for (SCNNode *b in bones) {
        V3 joint = b._apxWorldNow.columns[3].xyz;
        SCNNode *up = b->_apxAbove;
        while (up && ![bones containsObject:up]) up = up->_apxAbove;
        if (up) line(l, up._apxWorldNow.columns[3].xyz, joint);
        cross(l, joint, SIZE / 4);
      }
    });
  if (n.constraints.count)
    each(SCNDebugOptionShowConstraints, UIColor.blueColor, ^(Lines l) { for (SCNConstraint *c in n.constraints) if (c.enabled) constraint(l, c, n, at, SIZE); });
  if (n.geometry.edgeCreasesElement)
    each(SCNDebugOptionShowCreases, UIColor.redColor, ^(Lines l) {
      SCNGeometry *g = n.geometry;
      ApxSCNMesh *mesh = g._apxMade;
      NSData *d = mesh ? [g _apxCreasesOf:mesh] : nil;
      const ApxCrease *c = d.bytes;
      for (size_t i = 0; i < d.length / sizeof *c; i++)
        if (c[i].a < mesh->m.count && c[i].b < mesh->m.count) line(l, apx_point(world, mesh->m.position[c[i].a]), apx_point(world, mesh->m.position[c[i].b]));
    });
}
