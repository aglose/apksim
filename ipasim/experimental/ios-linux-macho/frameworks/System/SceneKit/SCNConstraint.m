// Constraints: where a node is shown, whatever its properties say.
#import "SceneKit_Private.h"

@implementation SCNConstraint
APX_ANIMATABLE
- (instancetype)init {
  if ((self = [super init])) _influenceFactor = 1, _enabled = YES;
  return self;
}
APX_ANIMATED(CGFloat, influenceFactor, setInfluenceFactor) APX_SHOWN(BOOL, enabled, setEnabled) APX_SHOWN(BOOL, incremental, setIncremental)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt { return world; }
+ (NSArray *)_apxOwnKeys { return @[]; }
+ (NSArray *)_apxKeys { return [[self _apxOwnKeys] arrayByAddingObjectsFromArray:@[@"influenceFactor", @"enabled", @"incremental"]]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone { SCNConstraint *c = [self.class new]; ApxSCNCopy(self, c); return c; }
- (instancetype)initWithCoder:(NSCoder *)coder { if ((self = [self init])) ApxSCNDecode(self, coder); return self; }
- (void)encodeWithCoder:(NSCoder *)coder { ApxSCNEncode(self, coder); }
@end
#define OWN(...) + (NSArray *)_apxOwnKeys { return @[__VA_ARGS__]; }

static M4 turned(M4 world, simd_quatf q) {  // the same place and size, another direction
  ApxPlace p = ApxSCNParts(world);
  return ApxSCNCompose(p.position, q, p.scale);
}

@implementation SCNLookAtConstraint
OWN(@"target", @"gimbalLockEnabled", @"localFront", @"targetOffset", @"worldUp")
- (instancetype)init {
  if ((self = [super init])) _localFront = SCNNode.localFront, _worldUp = SCNNode.localUp;
  return self;
}
+ (instancetype)lookAtConstraintWithTarget:(SCNNode *)target { SCNLookAtConstraint *c = [self new]; c->_target = target; return c; }
APX_SHOWN(SCNNode *, target, setTarget) APX_SHOWN(BOOL, gimbalLockEnabled, setGimbalLockEnabled) APX_ANIMATED(SCNVector3, localFront, setLocalFront) APX_ANIMATED(SCNVector3, targetOffset, setTargetOffset)
APX_ANIMATED(SCNVector3, worldUp, setWorldUp)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {
  if (!_target) return world;
  V3 d = apx_point(_target._apxWorldNow, V3From(_targetOffset)) - world.columns[3].xyz, front = V3From(_localFront);
  if (!(simd_length_squared(d) > 1e-12f) || !(simd_length_squared(front) > 0)) return world;
  if (_gimbalLockEnabled) return turned(world, ApxSCNLook(d, V3From(_worldUp), front));
  simd_quatf now = ApxSCNParts(world).turn;  // the shortest way there: no turn about the new direction
  V3 a = apx_unit(simd_act(now, front), (V3){0, 0, -1}), b = simd_normalize(d);
  if (simd_dot(a, b) < -0.9999f) return turned(world, ApxSCNLook(d, V3From(_worldUp), front));
  return turned(world, simd_normalize(simd_mul(simd_quaternion(a, b), now)));
}
@end

@implementation SCNBillboardConstraint
OWN(@"freeAxes")
- (instancetype)init {
  if ((self = [super init])) _freeAxes = SCNBillboardAxisAll;
  return self;
}
+ (instancetype)billboardConstraint { return [self new]; }
APX_SHOWN(SCNBillboardAxis, freeAxes, setFreeAxes)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {
  M4 eye = ApxSCNEyeNow;
  if (_freeAxes == SCNBillboardAxisAll) return turned(world, ApxSCNParts(eye).turn);
  V3 to = eye.columns[3].xyz - world.columns[3].xyz;
  if (_freeAxes == SCNBillboardAxisY || _freeAxes == SCNBillboardAxisX) {  // it turns about this axis of its own only
    V3 axis = apx_unit(world.columns[_freeAxes == SCNBillboardAxisY ? 1 : 0].xyz, (V3){0, 1, 0});
    V3 z = to - axis * simd_dot(to, axis);
    if (!(simd_length_squared(z) > 1e-10f)) return world;
    z = simd_normalize(z);
    V3 other = _freeAxes == SCNBillboardAxisY ? simd_cross(axis, z) : simd_cross(z, axis);
    M3 m = _freeAxes == SCNBillboardAxisY ? (M3){{other, axis, z}} : (M3){{axis, other, z}};
    return turned(world, simd_quaternion(m));
  }
  if (!(simd_length_squared(to) > 1e-10f)) return world;
  return turned(world, ApxSCNLook(to, eye.columns[1].xyz, (V3){0, 0, 1}));
}
@end

@implementation SCNTransformConstraint {
  int _kind;
  BOOL _inWorld;
  id _block;
}
+ (instancetype)_apxKind:(int)kind world:(BOOL)world block:(id)block { SCNTransformConstraint *c = [self new]; c->_kind = kind, c->_inWorld = world, c->_block = [block copy]; return c; }
+ (instancetype)transformConstraintInWorldSpace:(BOOL)world withBlock:(SCNMatrix4 (^)(SCNNode *, SCNMatrix4))block { return [self _apxKind:0 world:world block:block]; }
+ (instancetype)orientationConstraintInWorldSpace:(BOOL)world withBlock:(SCNQuaternion (^)(SCNNode *, SCNQuaternion))block { return [self _apxKind:1 world:world block:block]; }
+ (instancetype)positionConstraintInWorldSpace:(BOOL)world withBlock:(SCNVector3 (^)(SCNNode *, SCNVector3))block { return [self _apxKind:2 world:world block:block]; }
- (id)copyWithZone:(NSZone *)zone { SCNTransformConstraint *c = [super copyWithZone:zone]; c->_kind = _kind, c->_inWorld = _inWorld, c->_block = _block; return c; }
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {
  if (!_block) return world;
  M4 above = !_inWorld && node->_apxAbove ? node->_apxAbove._apxWorldNow : matrix_identity_float4x4;
  if (!(fabsf(simd_determinant(above)) > 0)) return world;
  M4 m = simd_mul(simd_inverse(above), world);
  if (_kind == 0) m = M4From(((SCNMatrix4 (^)(SCNNode *, SCNMatrix4))_block)(node, M4To(m)));
  else if (_kind == 1) {
    ApxPlace p = ApxSCNParts(m);
    V4 q = SCNVector4ToFloat4(((SCNQuaternion (^)(SCNNode *, SCNQuaternion))_block)(node, SCNVector4FromFloat4(p.turn.vector)));
    if (simd_length_squared(q) > 0) m = ApxSCNCompose(p.position, simd_quaternion(simd_normalize(q)), p.scale);
  } else m.columns[3].xyz = V3From(((SCNVector3 (^)(SCNNode *, SCNVector3))_block)(node, V3To(m.columns[3].xyz)));
  return simd_mul(above, m);
}
@end

@implementation SCNDistanceConstraint
OWN(@"target", @"minimumDistance", @"maximumDistance")
- (instancetype)init {
  if ((self = [super init])) _maximumDistance = MAXFLOAT;
  return self;
}
+ (instancetype)distanceConstraintWithTarget:(SCNNode *)target { SCNDistanceConstraint *c = [self new]; c->_target = target; return c; }
APX_SHOWN(SCNNode *, target, setTarget) APX_ANIMATED(CGFloat, minimumDistance, setMinimumDistance) APX_ANIMATED(CGFloat, maximumDistance, setMaximumDistance)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {
  if (!_target) return world;
  V3 at = _target._apxWorldNow.columns[3].xyz, d = world.columns[3].xyz - at;
  float now = simd_length(d), want = fmaxf(_minimumDistance, fminf(_maximumDistance, now));
  if (want != now) world.columns[3].xyz = at + apx_unit(d, (V3){0, 0, 1}) * want;
  return world;
}
@end

@implementation SCNReplicatorConstraint
OWN(@"target", @"replicatesPosition", @"replicatesOrientation", @"replicatesScale", @"positionOffset", @"orientationOffset", @"scaleOffset")
- (instancetype)init {
  if ((self = [super init])) _replicatesPosition = _replicatesOrientation = _replicatesScale = YES, _orientationOffset = (SCNVector4){0, 0, 0, 1}, _scaleOffset = (SCNVector3){1, 1, 1};
  return self;
}
+ (instancetype)replicatorConstraintWithTarget:(SCNNode *)target { SCNReplicatorConstraint *c = [self new]; c->_target = target; return c; }
APX_SHOWN(SCNNode *, target, setTarget) APX_SHOWN(BOOL, replicatesPosition, setReplicatesPosition) APX_SHOWN(BOOL, replicatesOrientation, setReplicatesOrientation) APX_SHOWN(BOOL, replicatesScale, setReplicatesScale)
APX_ANIMATED(SCNVector3, positionOffset, setPositionOffset) APX_ANIMATED(SCNQuaternion, orientationOffset, setOrientationOffset) APX_ANIMATED(SCNVector3, scaleOffset, setScaleOffset)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {  // UNDOCUMENTED: the offsets are added, turned after and multiplied
  if (!_target) return world;
  ApxPlace mine = ApxSCNParts(world), its = ApxSCNParts(_target._apxWorldNow);
  V4 q = SCNVector4ToFloat4(_orientationOffset);
  if (_replicatesPosition) mine.position = its.position + V3From(_positionOffset);
  if (_replicatesOrientation) mine.turn = simd_length_squared(q) > 0 ? simd_mul(its.turn, simd_quaternion(simd_normalize(q))) : its.turn;
  if (_replicatesScale) mine.scale = its.scale * V3From(_scaleOffset);
  return ApxSCNCompose(mine.position, mine.turn, mine.scale);
}
@end

@implementation SCNAccelerationConstraint {
  NSMapTable<SCNNode *, NSData *> *_states;  // position and velocity of each node
}
OWN(@"maximumLinearAcceleration", @"maximumLinearVelocity", @"decelerationDistance", @"damping")
- (instancetype)init {
  if ((self = [super init])) _maximumLinearAcceleration = _maximumLinearVelocity = MAXFLOAT, _damping = 0.1;
  return self;
}
+ (instancetype)accelerationConstraint { return [self new]; }
APX_ANIMATED(CGFloat, maximumLinearAcceleration, setMaximumLinearAcceleration) APX_ANIMATED(CGFloat, maximumLinearVelocity, setMaximumLinearVelocity) APX_ANIMATED(CGFloat, decelerationDistance, setDecelerationDistance)
APX_ANIMATED(CGFloat, damping, setDamping)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {
  if (!_states) _states = [NSMapTable weakToStrongObjectsMapTable];
  NSMutableData *d = (id)[_states objectForKey:node];
  V3 want = world.columns[3].xyz;
  if (!d) {
    d = [NSMutableData dataWithLength:2 * sizeof(SCNVector3)];
    *(SCNVector3 *)d.mutableBytes = V3To(want);
    [_states setObject:d forKey:node];
    return world;
  }
  SCNVector3 *s = d.mutableBytes;
  V3 at = V3From(s[0]), v = V3From(s[1]);
  if (dt > 0) {
    V3 left = want - at;
    float far = simd_length(left), speed = fminf(_maximumLinearVelocity, far / dt);
    if (_decelerationDistance > 0 && far < _decelerationDistance) speed *= far / _decelerationDistance;
    V3 change = apx_unit(left, (V3){0, 0, 0}) * speed - v;
    float most = fminf(MAXFLOAT, _maximumLinearAcceleration * dt), size = simd_length(change);
    v += size > most ? change / size * most : change;
    v *= (float)pow(1 - MIN(1, MAX(0, _damping)), dt);
    at += v * (float)dt;
  }
  s[0] = V3To(at), s[1] = V3To(v);
  world.columns[3].xyz = at;
  return world;
}
@end

@implementation SCNSliderConstraint
OWN(@"collisionCategoryBitMask", @"offset", @"radius")
- (instancetype)init {
  if ((self = [super init])) _radius = 1, _collisionCategoryBitMask = ~(NSUInteger)0;
  return self;
}
+ (instancetype)sliderConstraint { return [self new]; }
APX_SHOWN(NSUInteger, collisionCategoryBitMask, setCollisionCategoryBitMask) APX_ANIMATED(SCNVector3, offset, setOffset) APX_ANIMATED(CGFloat, radius, setRadius)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {  // UNDOCUMENTED: a ball about the node is pushed out of what is in its way, along six directions
  SCNNode *top = node._apxTop;
  for (int turn = 0; turn < 3; turn++) {
    V3 c = apx_point(world, V3From(_offset)), push = {0, 0, 0};
    for (int k = 0; k < 6; k++) {
      V3 d = {0, 0, 0};
      d[k / 2] = k & 1 ? -1 : 1;
      for (SCNHitTestResult *r in ApxSCNHits(top, c, c + d * (float)_radius, @{SCNHitTestOptionCategoryBitMask : @(_collisionCategoryBitMask)}, NO, 0, 1)) {
        BOOL own = NO;
        for (SCNNode *n = r.node; n; n = n->_apxAbove) own |= n == node;
        if (own) continue;
        push -= d * (float)(_radius * (1 - r._apxDistance));
        break;
      }
    }
    if (!(simd_length_squared(push) > 1e-10f)) break;
    world.columns[3].xyz += push;
  }
  return world;
}
@end

@implementation SCNAvoidOccluderConstraint
OWN(@"target", @"bias", @"occluderCategoryBitMask")
- (instancetype)init {
  if ((self = [super init])) _bias = 1e-5, _occluderCategoryBitMask = 1;
  return self;
}
+ (instancetype)avoidOccluderConstraintWithTarget:(SCNNode *)target { SCNAvoidOccluderConstraint *c = [self new]; c->_target = target; return c; }
APX_SHOWN(SCNNode *, target, setTarget) APX_ANIMATED(CGFloat, bias, setBias) APX_SHOWN(NSUInteger, occluderCategoryBitMask, setOccluderCategoryBitMask)
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {
  if (!_target) return world;
  V3 from = _target._apxWorldNow.columns[3].xyz, to = world.columns[3].xyz;
  id<SCNAvoidOccluderConstraintDelegate> d = _delegate;
  for (SCNHitTestResult *r in ApxSCNHits(node._apxTop, from, to, @{SCNHitTestOptionCategoryBitMask : @(_occluderCategoryBitMask)}, NO, 0, 1)) {
    BOOL own = NO;
    for (SCNNode *n = r.node; n; n = n->_apxAbove) own |= n == node || n == _target;
    if (own || ([d respondsToSelector:@selector(avoidOccluderConstraint:shouldAvoidOccluder:forNode:)] && ![d avoidOccluderConstraint:self shouldAvoidOccluder:r.node forNode:node])) continue;
    world.columns[3].xyz = from + (to - from) * r._apxDistance - apx_unit(to - from, (V3){0, 0, 0}) * (float)_bias;
    if ([d respondsToSelector:@selector(avoidOccluderConstraint:didAvoidOccluder:forNode:)]) [d avoidOccluderConstraint:self didAvoidOccluder:r.node forNode:node];
    break;
  }
  return world;
}
@end

@implementation SCNIKConstraint {
  NSMapTable<SCNNode *, NSNumber *> *_limits;
}
OWN(@"chainRootNode", @"targetPosition")
- (instancetype)init {
  if ((self = [super init])) _limits = [NSMapTable weakToStrongObjectsMapTable];
  return self;
}
- (instancetype)initWithChainRootNode:(SCNNode *)root {
  if ((self = [self init])) _chainRootNode = root;
  return self;
}
+ (instancetype)inverseKinematicsConstraintWithChainRootNode:(SCNNode *)root { return [[self alloc] initWithChainRootNode:root]; }
APX_ANIMATED(SCNVector3, targetPosition, setTargetPosition)
- (CGFloat)maxAllowedRotationAngleForJoint:(SCNNode *)n { NSNumber *a = n ? [_limits objectForKey:n] : nil; return a ? a.doubleValue : 180; }
- (void)setMaxAllowedRotationAngle:(CGFloat)a forJoint:(SCNNode *)n { if (n) [_limits setObject:@(MAX(0, MIN(180, a))) forKey:n], ApxSCNChanged(); }
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt {  // each joint in turn points the end at the target, from the last to the first
  NSMutableArray<SCNNode *> *joints = [NSMutableArray new];
  SCNNode *n = node->_apxAbove;
  for (; n && joints.count < 100; n = n->_apxAbove) {
    [joints addObject:n];
    if (n == _chainRootNode) break;
  }
  if (n != _chainRootNode || !joints.count) return world;
  V3 want = V3From(_targetPosition);
  NSMutableData *starts = [NSMutableData dataWithLength:joints.count * sizeof(V4)];
  for (NSUInteger k = 0; k < joints.count; k++) {
    V4 q = ApxSCNParts(joints[k]._apxLocalNow).turn.vector;
    memcpy((char *)starts.mutableBytes + k * sizeof q, &q, sizeof q);
  }
  for (int turn = 0; turn < 30; turn++) {
    if (simd_length(node._apxWorldNow.columns[3].xyz - want) < 1e-4f) break;
    for (NSUInteger k = 0; k < joints.count; k++) {
      SCNNode *j = joints[k];
      M4 m = j._apxWorldNow;
      V3 pivot = simd_mul(m, j.simdPivot.columns[3]).xyz, a = node._apxWorldNow.columns[3].xyz - pivot, b = want - pivot;
      if (!(simd_length_squared(a) > 1e-10f) || !(simd_length_squared(b) > 1e-10f)) continue;
      M4 above = j->_apxAbove ? j->_apxAbove._apxWorldNow : matrix_identity_float4x4;
      if (!(fabsf(simd_determinant(above)) > 0)) continue;
      M4 in = simd_inverse(above), local = j._apxLocalNow;
      a = apx_unit(apx_direction(in, a), (V3){1, 0, 0}), b = apx_unit(apx_direction(in, b), (V3){1, 0, 0});
      simd_quatf q = simd_dot(a, b) < -0.9999f ? simd_quaternion((float)M_PI, apx_unit(simd_cross(a, fabsf(a.x) < 0.9f ? (V3){1, 0, 0} : (V3){0, 1, 0}), (V3){0, 0, 1})) : simd_quaternion(a, b);
      ApxPlace p = ApxSCNParts(simd_mul(local, j.simdPivot));
      simd_quatf new = simd_normalize(simd_mul(q, p.turn));
      double limit = [self maxAllowedRotationAngleForJoint:j] * M_PI / 180;
      if (limit < M_PI) {
        V4 s;
        memcpy(&s, (const char *)starts.bytes + k * sizeof s, sizeof s);
        simd_quatf start = simd_quaternion(s);
        double angle = 2 * acos(MIN(1, fabsf(simd_dot(s, new.vector))));
        if (angle > limit) new = simd_slerp(start, new, limit / angle);
      }
      M4 back = j.simdPivot;
      [j _apxShow:simd_mul(ApxSCNCompose(p.position, new, p.scale), fabsf(simd_determinant(back)) > 0 ? simd_inverse(back) : matrix_identity_float4x4)];
    }
  }
  return node._apxWorldNow;
}
@end
