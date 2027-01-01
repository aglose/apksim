// The shapes of bodies, and fields of forces.
#import "Physics_Private.h"

@implementation ApxSCNSolids
- (instancetype)init {
  if ((self = [super init])) _keep = [NSMutableArray new], _low = (D3){INFINITY, INFINITY, INFINITY}, _high = -_low;
  return self;
}
- (void)dealloc { free(_all); }
- (void)add:(ApxSolid)s {
  ApxSolid *more = _count < 4096 ? realloc(_all, (_count + 1) * sizeof *more) : NULL;
  if (!more) return;
  _all = more, _all[_count++] = s;
  ApxPose p = {matrix_identity_double3x3, {0, 0, 0}};
  D3 low, high;
  apx_solid_box(&s, &p, &low, &high);
  _low = simd_min(_low, low), _high = simd_max(_high, high);
}
- (ApxSCNSolids *)_apxWithin:(double)margin {
  if (!margin || !_count) return self;
  for (int i = 0; i < _count; i++) _all[i].margin += margin;
  _low -= margin, _high += margin;
  return self;
}
- (void)add:(ApxSCNSolids *)o at:(M4)place {
  if (!o || o == self) return;
  [_keep addObject:o];
  ApxPose p = {ApxSCNTurnOf(place), d3f(place.columns[3].xyz)};
  for (int i = 0; i < o->_count; i++) {
    ApxSolid s = o->_all[i];
    s.pose = apx_pose(&p, &s.pose);
    [self add:s];
  }
}
// At most 128 of the points, those that are furthest in directions all around: the hull of a finely cut shape is a little smaller than the shape.
static int outermost(const ApxMesh *m, V3 scale, D3 *out) {
  enum { MOST = 128 };
  uint32_t n = 0;
  if (m->count <= MOST) {
    for (uint32_t i = 0; i < m->count; i++) {
      D3 p = d3f(m->position[i] * scale);
      uint32_t k = 0;
      while (k < n && simd_length_squared(out[k] - p) > 1e-14) k++;
      if (k == n) out[n++] = p;
    }
    return n;
  }
  uint32_t taken[MOST];
  for (int i = 0; i < MOST; i++) {
    double y = 1 - 2 * (i + .5) / MOST, r = sqrt(1 - y * y), a = i * 2.399963229728653, most = -INFINITY;
    D3 way = {r * cos(a), y, r * sin(a)};
    if (i < 6) way = (D3){0, 0, 0}, way[i / 2] = i % 2 ? -1 : 1;
    uint32_t best = 0, k = 0;
    for (uint32_t j = 0; j < m->count; j++) { double d = simd_dot(d3f(m->position[j] * scale), way); if (d > most + 1e-9) most = d, best = j; }
    while (k < n && taken[k] != best) k++;
    if (k == n) taken[n] = best, out[n++] = d3f(m->position[best] * scale);
  }
  return n;
}
+ (ApxSCNSolids *)of:(SCNGeometry *)g scale:(V3)scale type:(NSString *)type {
  ApxSCNSolids *all = [self new];
  if (!g) return all;
  ApxSolid s = {.kind = APX_BRICK, .pose = {matrix_identity_double3x3, {0, 0, 0}}};
  V3 size = simd_abs(scale);
  BOOL round = fabsf(size.x - size.z) <= 1e-4f * size.x, even = round && fabsf(size.x - size.y) <= 1e-4f * size.x, hull = !type || [type isEqual:SCNPhysicsShapeTypeConvexHull];
  if ([g isKindOfClass:SCNFloor.class]) {  // what is below the floor is solid. UNDOCUMENTED: how deep
    SCNFloor *f = (id)g;
    s.half = (D3){f.width > 0 ? f.width / 2 * size.x : 1e4, 50, f.length > 0 ? f.length / 2 * size.z : 1e4}, s.pose.at.y = -50;
    [all add:s];
    return all;
  }
  if (hull) {
    BOOL known = YES;
    if ([g isKindOfClass:SCNBox.class]) { SCNBox *b = (id)g; s.half = (D3){b.width * size.x, b.height * size.y, b.length * size.z} / 2; }
    else if ([g isKindOfClass:SCNPlane.class]) { SCNPlane *p = (id)g; s.half = (D3){p.width * size.x / 2, p.height * size.y / 2, 1e-3}; }
    else if ([g isKindOfClass:SCNSphere.class] && even) s.kind = APX_BALL, s.half.x = ((SCNSphere *)g).radius * size.x;
    else if ([g isKindOfClass:SCNCapsule.class] && even) { SCNCapsule *c = (id)g; s.kind = APX_CAPSULE, s.half = (D3){c.capRadius * size.x, MAX(0, c.height / 2 - c.capRadius) * size.y, 0}; }
    else if ([g isKindOfClass:SCNCylinder.class] && round) { SCNCylinder *c = (id)g; s.kind = APX_CYLINDER, s.half = (D3){c.radius * size.x, c.height / 2 * size.y, 0}; }
    else if ([g isKindOfClass:SCNCone.class] && round && scale.y > 0) { SCNCone *c = (id)g; s.kind = APX_CONE, s.half = (D3){c.bottomRadius * size.x, c.height / 2 * size.y, 0}, s.top = c.topRadius * size.x; }
    else known = NO;
    if (known) { [all add:s]; return all; }
  }
  ApxSCNMesh *mesh = g._apxMade;
  const ApxMesh *m = mesh ? &mesh->m : NULL;
  if (!m || !m->count || !apx_has_box(m->box)) return all;
  D3 a = d3f(m->box.low * scale), b = d3f(m->box.high * scale);
  if ([type isEqual:SCNPhysicsShapeTypeBoundingBox]) {
    s.half = simd_max(simd_abs(b - a) / 2, (D3){1e-3, 1e-3, 1e-3}), s.pose.at = (a + b) / 2;
    [all add:s];
  } else if ([type isEqual:SCNPhysicsShapeTypeConcavePolyhedron]) {
    NSMutableData *points = [NSMutableData dataWithLength:m->count * sizeof(D3) + 16], *corners = [NSMutableData new];
    D3 *p = (D3 *)(((uintptr_t)points.mutableBytes + 15) & ~(uintptr_t)15);
    for (uint32_t i = 0; i < m->count; i++) p[i] = d3f(m->position[i] * scale);
    BOOL mirrored = scale.x * scale.y * scale.z < 0;
    for (int k = 0; k < m->parts; k++)
      for (uint32_t i = 0; m->part[k].kind == APX_TRIANGLES && i + 2 < m->part[k].count; i += 3) {
        const uint32_t *c = m->part[k].index + i;
        int t[3] = {(int)c[0], (int)c[mirrored ? 2 : 1], (int)c[mirrored ? 1 : 2]};
        if (c[0] < m->count && c[1] < m->count && c[2] < m->count) [corners appendBytes:t length:sizeof t];
      }
    if (!corners.length) return all;
    [all->_keep addObject:points], [all->_keep addObject:corners];
    s.kind = APX_FACES, s.points = p, s.count = (int)m->count, s.corners = corners.bytes, s.triangles = (int)(corners.length / 12);
    [all add:s];
  } else {
    NSMutableData *points = [NSMutableData dataWithLength:129 * sizeof(D3)];
    D3 *p = (D3 *)(((uintptr_t)points.mutableBytes + 15) & ~(uintptr_t)15);
    s.kind = APX_HULL, s.count = outermost(m, scale, p), s.points = p;
    [all->_keep addObject:points], [all add:s];
  }
  return all;
}
@end

@implementation SCNPhysicsShape {
  id _source;
  __weak SCNNode *_near;  // the source, if a body that belongs to it has the shape: the node holds the body then
  BOOL _decoded;          // the node it was made of may not be complete yet
  ApxSCNSolids *_solids;
}
static SCNPhysicsShape *shape(Class c, id source, NSDictionary *options, NSArray *transforms) {
  SCNPhysicsShape *s = [c new];
  s->_source = source, s->_options = [options copy], s->_transforms = [transforms copy];
  return s;
}
+ (instancetype)shapeWithGeometry:(SCNGeometry *)g options:(NSDictionary *)options { return g ? shape(self, g, options, nil) : nil; }
+ (instancetype)shapeWithNode:(SCNNode *)node options:(NSDictionary *)options { return node ? shape(self, node, options, nil) : nil; }
+ (instancetype)shapeWithShapes:(NSArray<SCNPhysicsShape *> *)shapes transforms:(NSArray<NSValue *> *)transforms { return shapes ? shape(self, [shapes copy], nil, transforms) : nil; }
- (id)sourceObject { return _source ?: _near; }
- (id)copyWithZone:(NSZone *)zone {
  SCNPhysicsShape *s = shape(self.class, self.sourceObject, _options, _transforms);
  s->_solids = _solids;
  return s;
}
- (void)_apxAt:(SCNNode *)node { [self _apxAt:node depth:0]; }
- (void)_apxAt:(SCNNode *)node depth:(int)depth {
  if ([_source isKindOfClass:NSArray.class] && depth < 16) for (SCNPhysicsShape *s in _source) if ([s isKindOfClass:SCNPhysicsShape.class]) [s _apxAt:node depth:depth + 1];
  for (SCNNode *n = node; n; n = n->_apxAbove) {
    if (n != _source) continue;
    if (!_decoded) [self _apxSolids];
    _near = n, _source = nil;
    return;
  }
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:self.sourceObject forKey:@"source"], [c encodeObject:_options forKey:@"options"];
  NSMutableArray *a = [NSMutableArray new];  // of the numbers of each matrix
  for (NSValue *v in _transforms) { SCNMatrix4 m = v.SCNMatrix4Value; [a addObject:[NSData dataWithBytes:&m length:sizeof m]]; }
  if (_transforms) [c encodeObject:a forKey:@"transforms"];
  NSValue *scale = _options[SCNPhysicsShapeScaleKey];
  if (scale) { SCNVector3 s = scale.SCNVector3Value; [c encodeObject:[NSData dataWithBytes:&s length:sizeof s] forKey:@"scale"]; }
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  _source = [c decodeObjectOfClasses:ApxSCNClasses() forKey:@"source"], _decoded = YES;
  NSMutableDictionary *options = [[c decodeObjectOfClasses:ApxSCNClasses() forKey:@"options"] mutableCopy];
  NSData *scale = [c decodeObjectOfClasses:ApxSCNClasses() forKey:@"scale"];
  if ([scale isKindOfClass:NSData.class] && scale.length == sizeof(SCNVector3)) options[SCNPhysicsShapeScaleKey] = [NSValue valueWithSCNVector3:*(const SCNVector3 *)scale.bytes];
  NSMutableArray *a = nil;
  for (NSData *d in [c decodeObjectOfClasses:ApxSCNClasses() forKey:@"transforms"]) {
    SCNMatrix4 m = SCNMatrix4Identity;
    if ([d isKindOfClass:NSData.class] && d.length == sizeof m) memcpy(&m, d.bytes, sizeof m);
    if (!a) a = [NSMutableArray new];
    [a addObject:[NSValue valueWithSCNMatrix4:m]];
  }
  _options = options, _transforms = a;
  return self;
}
- (ApxSCNSolids *)_apxSolids:(int)depth {
  if (_solids) return _solids;
  id source = self.sourceObject;
  NSValue *scaled = _options[SCNPhysicsShapeScaleKey];
  V3 scale = [scaled isKindOfClass:NSValue.class] && !strcmp(scaled.objCType, @encode(SCNVector3)) ? V3From(scaled.SCNVector3Value) : (V3){1, 1, 1};
  NSString *type = _options[SCNPhysicsShapeTypeKey];
  id keepsOff = _options[SCNPhysicsShapeOptionCollisionMargin];  // UNDOCUMENTED: so far from the shape are others stopped
  double margin = [keepsOff isKindOfClass:NSNumber.class] ? [keepsOff doubleValue] : 0;
  margin = margin > 0 && margin < 1e6 ? margin : 0;
  if ([source isKindOfClass:SCNGeometry.class]) return _solids = [[ApxSCNSolids of:source scale:scale type:type] _apxWithin:margin];
  ApxSCNSolids *all = [ApxSCNSolids new];
  if ([source isKindOfClass:SCNNode.class]) {
    SCNNode *top = source;
    NSNumber *keeps = _options[SCNPhysicsShapeKeepAsCompoundKey];
    M4 in = top._apxWorld;
    in = fabsf(simd_determinant(in)) > 0 ? simd_inverse(in) : matrix_identity_float4x4;
    M4 sized = matrix_identity_float4x4;
    for (int i = 0; i < 3; i++) sized.columns[i][i] = scale[i];
    in = simd_mul(sized, in);
    ApxBox box = ApxNoBox;
    NSMutableArray<SCNNode *> *left = [NSMutableArray arrayWithObject:top];
    while (left.count) {
      SCNNode *n = left.lastObject;
      [left removeLastObject], [left addObjectsFromArray:n.childNodes];
      if (!n.geometry) continue;
      M4 place = simd_mul(in, n._apxWorld);
      if (!keeps || keeps.boolValue) [all add:[ApxSCNSolids of:n.geometry scale:ApxSCNParts(place).scale type:type] at:place];
      else box = apx_join(box, ApxSCNMoved(n.geometry._apxBox, place));
    }
    if (apx_has_box(box)) {  // one shape for all: the box about them
      ApxSolid s = {.kind = APX_BRICK, .pose = {matrix_identity_double3x3, d3f((box.low + box.high) / 2)}, .half = simd_max(d3f(box.high - box.low) / 2, (D3){1e-3, 1e-3, 1e-3})};
      [all add:s];
    }
  } else if ([source isKindOfClass:NSArray.class] && depth < 16) {
    NSUInteger i = 0;
    for (SCNPhysicsShape *s in source) {
      M4 m = i < _transforms.count ? M4From(_transforms[i].SCNMatrix4Value) : matrix_identity_float4x4;
      i++;
      if ([s isKindOfClass:SCNPhysicsShape.class]) [all add:[s _apxSolids:depth + 1] at:m];
    }
  }
  return _solids = [all _apxWithin:margin];
}
- (ApxSCNSolids *)_apxSolids { return [self _apxSolids:0]; }
@end

// ---- Fields ----
typedef NS_ENUM(NSInteger, ApxFieldKind) { ApxDrag, ApxVortex, ApxRadial, ApxLinear, ApxNoise, ApxTurbulence, ApxSpring, ApxElectric, ApxMagnetic, ApxCustom };
@interface SCNPhysicsField ()
@property(nonatomic) NSInteger _apxKind;
@property(nonatomic) CGFloat _apxSmoothness, _apxSpeed;
@property(nonatomic, copy) SCNFieldForceEvaluator _apxForce;
@end
@implementation SCNPhysicsField
- (instancetype)init {
  if ((self = [super init])) _halfExtent = SCNVector3Make(INFINITY, INFINITY, INFINITY), _direction = SCNVector3Make(0, -1, 0), _strength = 1, _minimumDistance = 1e-6, _active = YES, _categoryBitMask = ~(NSUInteger)0;
  return self;
}
static SCNPhysicsField *field(ApxFieldKind kind, double falloff) {
  SCNPhysicsField *f = [SCNPhysicsField new];
  f._apxKind = kind, f.falloffExponent = falloff;
  return f;
}
+ (SCNPhysicsField *)dragField { return field(ApxDrag, 0); }
+ (SCNPhysicsField *)vortexField { return field(ApxVortex, 0); }
+ (SCNPhysicsField *)radialGravityField { return field(ApxRadial, 2); }
+ (SCNPhysicsField *)linearGravityField { return field(ApxLinear, 0); }
+ (SCNPhysicsField *)springField { return field(ApxSpring, 1); }
+ (SCNPhysicsField *)electricField { return field(ApxElectric, 2); }
+ (SCNPhysicsField *)magneticField { return field(ApxMagnetic, 2); }
+ (SCNPhysicsField *)noiseFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed {
  SCNPhysicsField *f = field(ApxNoise, 0);
  f._apxSmoothness = smoothness, f._apxSpeed = speed;
  return f;
}
+ (SCNPhysicsField *)turbulenceFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed {
  SCNPhysicsField *f = [self noiseFieldWithSmoothness:smoothness animationSpeed:speed];
  f._apxKind = ApxTurbulence;
  return f;
}
+ (SCNPhysicsField *)customFieldWithEvaluationBlock:(SCNFieldForceEvaluator)block {
  SCNPhysicsField *f = field(ApxCustom, 0);
  f._apxForce = block;
  return f;
}
APX_SHOWN(CGFloat, strength, setStrength) APX_SHOWN(BOOL, active, setActive) APX_SHOWN(SCNVector3, direction, setDirection)
APX_VALUE(@"halfExtent", @"scope", @"usesEllipsoidalExtent", @"offset", @"direction", @"strength", @"falloffExponent", @"minimumDistance", @"active", @"exclusive", @"categoryBitMask", @"_apxKind",
          @"_apxSmoothness", @"_apxSpeed")
// Smooth noise from -1 to 1: values at whole places, mixed in between.
static double at(int x, int y, int z, int t, int which) {
  uint32_t h = (uint32_t)x * 374761393u + (uint32_t)y * 668265263u + (uint32_t)z * 2147483647u + (uint32_t)t * 1274126177u + (uint32_t)which * 3266489917u;
  h = (h ^ h >> 13) * 1274126177u, h ^= h >> 16, h *= 2246822519u, h ^= h >> 13;
  return h / 2147483647.5 - 1;
}
static double noise(D3 p, double t, int which) {
  double v[4] = {p.x, p.y, p.z, t}, part[4], sum = 0;
  int whole[4];
  for (int i = 0; i < 4; i++) {
    if (!(fabs(v[i]) < 1e9)) return 0;
    whole[i] = (int)floor(v[i]), part[i] = v[i] - whole[i], part[i] = part[i] * part[i] * (3 - 2 * part[i]);
  }
  for (int c = 0; c < 16; c++) {
    double w = 1;
    for (int i = 0; i < 4; i++) w *= c >> i & 1 ? part[i] : 1 - part[i];
    sum += w * at(whole[0] + (c & 1), whole[1] + (c >> 1 & 1), whole[2] + (c >> 2 & 1), whole[3] + (c >> 3), which);
  }
  return sum;
}
- (BOOL)_apxReaches:(V3)p of:(SCNNode *)n {
  if (!_active || !n) return NO;
  M4 m = n._apxWorldNow;
  if (!(fabsf(simd_determinant(m)) > 0)) return NO;
  V3 q = apx_point(simd_inverse(m), p) - V3From(_offset), half = simd_abs(V3From(_halfExtent)), of = {0, 0, 0};
  for (int i = 0; i < 3; i++) of[i] = isinf(half[i]) ? 0 : half[i] > 0 ? fabsf(q[i]) / half[i] : q[i] ? INFINITY : 0;
  BOOL inside = _usesEllipsoidalExtent ? simd_length(of) <= 1 : of.x <= 1 && of.y <= 1 && of.z <= 1;
  return inside == (_scope == SCNPhysicsFieldScopeInsideExtent);
}
- (V3)_apxForceAt:(V3)p of:(SCNNode *)n velocity:(V3)v mass:(double)mass charge:(double)charge time:(double)time {
  M4 m = n._apxWorldNow;
  if (__apxKind == ApxCustom) {  // in the coordinates of the node
    if (!__apxForce) return (V3){0, 0, 0};
    M4 in = simd_inverse(m);
    return apx_direction(m, V3From(__apxForce(V3To(apx_point(in, p) - V3From(_offset)), V3To(apx_direction(in, v)), mass, charge, time)));
  }
  D3 way = d3_unit(d3f(apx_direction(m, V3From(_direction))), (D3){0, -1, 0}), d = d3f(p - apx_point(m, V3From(_offset))), speed = d3f(v), f = {0, 0, 0};
  if (__apxKind == ApxVortex || __apxKind == ApxMagnetic) d -= way * simd_dot(d, way);  // from the axis
  double far = simd_length(d), beyond = MAX(1, far - _minimumDistance), k = _strength * (far <= _minimumDistance ? 1 : pow(beyond, -_falloffExponent));  // UNDOCUMENTED: no stronger than at full strength
  D3 out = d3_unit(d, (D3){0, 0, 0});
  switch ((ApxFieldKind)__apxKind) {
    case ApxDrag: f = speed * -k; break;
    case ApxVortex: f = simd_cross(way, out) * k * mass; break;
    case ApxRadial: f = out * -k * mass; break;
    case ApxLinear: f = way * k * mass; break;
    case ApxElectric: f = out * k * charge; break;
    case ApxMagnetic: f = simd_cross(speed, simd_cross(way, out)) * k * charge; break;
    case ApxSpring: f = d * -_strength * pow(beyond, 1 - _falloffExponent); break;  // as far as it is from the center, with the exponent that a spring has at first
    case ApxNoise: case ApxTurbulence: {
      double t = time * __apxSpeed, rough = 1 - MIN(1, MAX(0, __apxSmoothness));
      D3 q = d3f(p) * (0.5 + rough);  // UNDOCUMENTED: how fine it is
      f = (D3){noise(q, t, 1), noise(q, t, 2), noise(q, t, 3)} * (k * rough * (__apxKind == ApxTurbulence ? simd_length(speed) : 1));
      break;
    }
    default: break;
  }
  return (V3){f.x, f.y, f.z};
}
@end
