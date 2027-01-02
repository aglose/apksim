// What ties bodies together: joints, and vehicles.
#import "Physics_Private.h"

@implementation SCNPhysicsBehavior
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (void)_apxRows:(ApxSCNStep *)step {}
- (void)_apxDone {}
- (BOOL)_apxWorks { return NO; }
- (BOOL)_apxKeeps:(SCNPhysicsBody *)a with:(SCNPhysicsBody *)b { return NO; }
- (NSArray<SCNPhysicsBody *> *)_apxBodies { return @[]; }
@end

static void wake(SCNPhysicsBody *a, SCNPhysicsBody *b) { [a _apxWake], [b _apxWake]; }
static D3 scaled(SCNPhysicsBody *b, SCNVector3 place) { return d3(place) * d3f(b->_scale); }
// Two frames that a joint holds together. The second one belongs to the second body, or to the scene, where it stays as it was when the joint began.
typedef struct { D3 at, arm; D33 axes; } Frame;
static Frame frame(SCNPhysicsBody *b, SCNVector3 anchor, D33 axes) {
  ApxPose p = b._apxPose;
  D3 at = apx_out(&p, scaled(b, anchor));
  return (Frame){at, at - b->_at, simd_mul(b->_turn, axes)};
}
static D33 around(SCNVector3 axis) {  // x: the axis
  D3 x = d3_unit(d3(axis), (D3){1, 0, 0}), y = d3_across(x);
  return (D33){{x, y, simd_cross(x, y)}};
}
static void pin(ApxSCNStep *s, SCNPhysicsBody *a, SCNPhysicsBody *b, const Frame *f, const Frame *g, BOOL along) {  // along: free to slide on the axis
  D3 off = f->at - g->at;
  D33 m = matrix_identity_double3x3;
  if (along) m = g->axes;
  for (int i = along; i < 3; i++) ApxSCNHold(s, a, b, m.columns[i], f->at - a->_at, b ? f->at - b->_at : (D3){0, 0, 0}, NO, simd_dot(off, m.columns[i]));
}
static void align(ApxSCNStep *s, SCNPhysicsBody *a, SCNPhysicsBody *b, const Frame *f, const Frame *g) {
  D3 off = simd_cross(g->axes.columns[0], f->axes.columns[0]);  // by which the first is turned too far
  for (int i = 1; i < 3; i++) ApxSCNHold(s, a, b, g->axes.columns[i], g->at, g->at, YES, simd_dot(off, g->axes.columns[i]));
}
// Between two limits, with `value` now: nothing in between, else a row that lets it go back only.
static void limit(ApxSCNStep *s, SCNPhysicsBody *a, SCNPhysicsBody *b, D3 n, D3 armA, D3 armB, BOOL turns, double value, double low, double high) {
  if (low > high) return;
  double h = s->_h, slack = .02;
  if (value < low + slack) {
    ApxRow *r = ApxSCNHold(s, a, b, n, armA, armB, turns, 0);
    if (r) r->low = 0, r->target = value < low ? .2 * (low - value) / h : (low - value) / h;
  }
  if (value > high - slack) {
    ApxRow *r = ApxSCNHold(s, a, b, n, armA, armB, turns, 0);
    if (r) r->high = 0, r->target = value > high ? .2 * (high - value) / h : (high - value) / h;
  }
}
static void drive(ApxSCNStep *s, SCNPhysicsBody *a, SCNPhysicsBody *b, D3 n, D3 armA, D3 armB, BOOL turns, double speed, double force) {
  if (!speed || !(force > 0)) return;
  ApxRow *r = ApxSCNHold(s, a, b, n, armA, armB, turns, 0);
  if (r) r->target = speed, r->low = -force * s->_h, r->high = force * s->_h;
}
static double turned(const Frame *f, const Frame *g) {  // of the first against the second, around the axis
  D3 y = f->axes.columns[1];
  return atan2(simd_dot(y, g->axes.columns[2]), simd_dot(y, g->axes.columns[1]));
}
#define TIES \
  - (BOOL)_apxKeeps:(SCNPhysicsBody *)a with:(SCNPhysicsBody *)b { return _bodyB && ((a == _bodyA && b == _bodyB) || (a == _bodyB && b == _bodyA)); }  /* UNDOCUMENTED */ \
  - (NSArray<SCNPhysicsBody *> *)_apxBodies { return _bodyB ? @[_bodyA, _bodyB] : @[_bodyA]; }
#define JOINT_CODED(...) TIES \
  - (instancetype)initWithCoder:(NSCoder *)c { \
    if ((self = [super initWithCoder:c])) { \
      _bodyA = [c decodeObjectOfClass:SCNPhysicsBody.class forKey:@"bodyA"], _bodyB = [c decodeObjectOfClass:SCNPhysicsBody.class forKey:@"bodyB"]; \
      if (!_bodyA) return nil; \
      ApxSCNDecode(self, c); \
    } \
    return self; \
  } \
  - (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_bodyA forKey:@"bodyA"], [c encodeObject:_bodyB forKey:@"bodyB"]; ApxSCNEncode(self, c); } \
  + (NSArray *)_apxKeys { return @[__VA_ARGS__]; }
#define SETS(type, name, set) - (void)set:(type)v { _##name = v; wake(_bodyA, _bodyB); }

@implementation SCNPhysicsBallSocketJoint { BOOL _begun; Frame _fixed; }
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)a anchorA:(SCNVector3)anchorA bodyB:(SCNPhysicsBody *)b anchorB:(SCNVector3)anchorB {
  if (!a) return nil;
  SCNPhysicsBallSocketJoint *j = [self new];
  j->_bodyA = a, j->_bodyB = b, j->_anchorA = anchorA, j->_anchorB = anchorB;
  return j;
}
+ (instancetype)jointWithBody:(SCNPhysicsBody *)a anchor:(SCNVector3)anchor { return [self jointWithBodyA:a anchorA:anchor bodyB:nil anchorB:SCNVector3Zero]; }
SETS(SCNVector3, anchorA, setAnchorA) SETS(SCNVector3, anchorB, setAnchorB)
JOINT_CODED(@"anchorA", @"anchorB")
- (void)_apxRows:(ApxSCNStep *)s {
  Frame f = frame(_bodyA, _anchorA, matrix_identity_double3x3), g = _bodyB ? frame(_bodyB, _anchorB, matrix_identity_double3x3) : _fixed;
  if (!_bodyB && !_begun) _begun = YES, g = _fixed = f;
  pin(s, _bodyA, _bodyB, &f, &g, NO);
}
@end

@implementation SCNPhysicsHingeJoint { BOOL _begun; Frame _fixed; }
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)a axisA:(SCNVector3)axisA anchorA:(SCNVector3)anchorA bodyB:(SCNPhysicsBody *)b axisB:(SCNVector3)axisB anchorB:(SCNVector3)anchorB {
  if (!a) return nil;
  SCNPhysicsHingeJoint *j = [self new];
  j->_bodyA = a, j->_bodyB = b, j->_axisA = axisA, j->_axisB = axisB, j->_anchorA = anchorA, j->_anchorB = anchorB;
  return j;
}
+ (instancetype)jointWithBody:(SCNPhysicsBody *)a axis:(SCNVector3)axis anchor:(SCNVector3)anchor { return [self jointWithBodyA:a axisA:axis anchorA:anchor bodyB:nil axisB:axis anchorB:SCNVector3Zero]; }
SETS(SCNVector3, axisA, setAxisA) SETS(SCNVector3, anchorA, setAnchorA) SETS(SCNVector3, axisB, setAxisB) SETS(SCNVector3, anchorB, setAnchorB)
JOINT_CODED(@"axisA", @"anchorA", @"axisB", @"anchorB")
- (void)_apxRows:(ApxSCNStep *)s {
  Frame f = frame(_bodyA, _anchorA, around(_axisA)), g = _bodyB ? frame(_bodyB, _anchorB, around(_axisB)) : _fixed;
  if (!_bodyB && !_begun) _begun = YES, g = _fixed = f;
  pin(s, _bodyA, _bodyB, &f, &g, NO), align(s, _bodyA, _bodyB, &f, &g);
}
@end

@implementation SCNPhysicsSliderJoint { BOOL _begun; Frame _fixed; double _zero; }
- (instancetype)init {
  if ((self = [super init])) _minimumLinearLimit = -INFINITY, _maximumLinearLimit = INFINITY, _minimumAngularLimit = -M_PI, _maximumAngularLimit = M_PI, _motorMaximumForce = _motorMaximumTorque = 1;
  return self;
}
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)a axisA:(SCNVector3)axisA anchorA:(SCNVector3)anchorA bodyB:(SCNPhysicsBody *)b axisB:(SCNVector3)axisB anchorB:(SCNVector3)anchorB {
  if (!a) return nil;
  SCNPhysicsSliderJoint *j = [self new];
  j->_bodyA = a, j->_bodyB = b, j->_axisA = axisA, j->_axisB = axisB, j->_anchorA = anchorA, j->_anchorB = anchorB;
  return j;
}
+ (instancetype)jointWithBody:(SCNPhysicsBody *)a axis:(SCNVector3)axis anchor:(SCNVector3)anchor { return [self jointWithBodyA:a axisA:axis anchorA:anchor bodyB:nil axisB:axis anchorB:SCNVector3Zero]; }
SETS(SCNVector3, axisA, setAxisA) SETS(SCNVector3, anchorA, setAnchorA) SETS(SCNVector3, axisB, setAxisB) SETS(SCNVector3, anchorB, setAnchorB) SETS(CGFloat, minimumLinearLimit, setMinimumLinearLimit)
SETS(CGFloat, maximumLinearLimit, setMaximumLinearLimit) SETS(CGFloat, minimumAngularLimit, setMinimumAngularLimit) SETS(CGFloat, maximumAngularLimit, setMaximumAngularLimit)
SETS(CGFloat, motorTargetLinearVelocity, setMotorTargetLinearVelocity) SETS(CGFloat, motorMaximumForce, setMotorMaximumForce)
SETS(CGFloat, motorTargetAngularVelocity, setMotorTargetAngularVelocity) SETS(CGFloat, motorMaximumTorque, setMotorMaximumTorque)
JOINT_CODED(@"axisA", @"anchorA", @"axisB", @"anchorB", @"minimumLinearLimit", @"maximumLinearLimit", @"minimumAngularLimit", @"maximumAngularLimit", @"motorTargetLinearVelocity", @"motorMaximumForce",
            @"motorTargetAngularVelocity", @"motorMaximumTorque")
- (BOOL)_apxWorks { return _motorTargetLinearVelocity || _motorTargetAngularVelocity; }
- (void)_apxRows:(ApxSCNStep *)s {
  Frame f = frame(_bodyA, _anchorA, around(_axisA)), g = _bodyB ? frame(_bodyB, _anchorB, around(_axisB)) : _fixed;
  if (!_bodyB && !_begun) g = _fixed = f;
  if (!_begun) _begun = YES, _zero = turned(&f, &g);
  pin(s, _bodyA, _bodyB, &f, &g, YES), align(s, _bodyA, _bodyB, &f, &g);
  D3 n = g.axes.columns[0], armA = f.at - _bodyA->_at, armB = _bodyB ? f.at - _bodyB->_at : (D3){0, 0, 0};
  limit(s, _bodyA, _bodyB, n, armA, armB, NO, simd_dot(f.at - g.at, n), _minimumLinearLimit, _maximumLinearLimit);
  drive(s, _bodyA, _bodyB, n, armA, armB, NO, _motorTargetLinearVelocity, _motorMaximumForce);
  if (_maximumAngularLimit - _minimumAngularLimit < 2 * M_PI - 1e-6) limit(s, _bodyA, _bodyB, n, armA, armB, YES, remainder(turned(&f, &g) - _zero, 2 * M_PI), _minimumAngularLimit, _maximumAngularLimit);
  drive(s, _bodyA, _bodyB, n, armA, armB, YES, _motorTargetAngularVelocity, _motorMaximumTorque);
}
@end

// UNDOCUMENTED: a frame has its twist around its x axis; the two other limits are for y and z, and there are none at first.
@implementation SCNPhysicsConeTwistJoint { BOOL _begun; Frame _fixed; }
- (instancetype)init {
  if ((self = [super init])) _maximumAngularLimit1 = _maximumAngularLimit2 = _maximumTwistAngle = M_PI;
  return self;
}
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)a frameA:(SCNMatrix4)frameA bodyB:(SCNPhysicsBody *)b frameB:(SCNMatrix4)frameB {
  if (!a) return nil;
  SCNPhysicsConeTwistJoint *j = [self new];
  j->_bodyA = a, j->_bodyB = b, j->_frameA = frameA, j->_frameB = frameB;
  return j;
}
+ (instancetype)jointWithBody:(SCNPhysicsBody *)a frame:(SCNMatrix4)frame { return [self jointWithBodyA:a frameA:frame bodyB:nil frameB:SCNMatrix4Identity]; }
SETS(SCNMatrix4, frameA, setFrameA) SETS(SCNMatrix4, frameB, setFrameB) SETS(CGFloat, maximumAngularLimit1, setMaximumAngularLimit1) SETS(CGFloat, maximumAngularLimit2, setMaximumAngularLimit2)
SETS(CGFloat, maximumTwistAngle, setMaximumTwistAngle)
JOINT_CODED(@"frameA", @"frameB", @"maximumAngularLimit1", @"maximumAngularLimit2", @"maximumTwistAngle")
static Frame framed(SCNPhysicsBody *b, SCNMatrix4 m) { return frame(b, SCNVector3Make(m.m41, m.m42, m.m43), ApxSCNTurnOf(M4From(m))); }
- (void)_apxRows:(ApxSCNStep *)s {
  Frame f = framed(_bodyA, _frameA), g = _bodyB ? framed(_bodyB, _frameB) : _fixed;
  if (!_bodyB && !_begun) _begun = YES, g = _fixed = f;
  pin(s, _bodyA, _bodyB, &f, &g, NO);
  // the swing brings one axis to the other the shortest way; what is left is the twist
  D3 x = g.axes.columns[0], to = f.axes.columns[0], axis = simd_cross(x, to), none = {0, 0, 0};
  double sine = simd_length(axis), swing = atan2(sine, simd_dot(x, to));
  axis = sine > 1e-9 ? axis / sine : g.axes.columns[1];
  double y = simd_dot(axis, g.axes.columns[1]) / MAX(1e-3, _maximumAngularLimit1), z = simd_dot(axis, g.axes.columns[2]) / MAX(1e-3, _maximumAngularLimit2), most = 1 / MAX(1e-6, sqrt(y * y + z * z));
  if (most < M_PI - 1e-6) limit(s, _bodyA, _bodyB, axis, none, none, YES, swing, -INFINITY, most);
  if (_maximumTwistAngle < M_PI - 1e-6) {
    Frame back = f;
    back.axes = ApxSCNTurned(f.axes, axis * -swing);
    limit(s, _bodyA, _bodyB, to, none, none, YES, turned(&back, &g), -_maximumTwistAngle, _maximumTwistAngle);
  }
}
@end

// ---- Vehicles ----
@interface SCNPhysicsVehicleWheel () {
 @public
  double _engine, _brake, _steer, _spin, _rate, _length;  // _length: of the suspension now
  BOOL _grounded;
}
@end
@implementation SCNPhysicsVehicleWheel
@synthesize node = _node;
- (instancetype)init {
  if ((self = [super init])) {
    _axle = SCNVector3Make(-1, 0, 0), _steeringAxis = SCNVector3Make(0, -1, 0), _frictionSlip = 1, _suspensionStiffness = 2, _suspensionCompression = 4.4, _suspensionDamping = 2.3;
    _maximumSuspensionTravel = 500, _maximumSuspensionForce = 6000, _suspensionRestLength = 1;  // UNDOCUMENTED: the last
    _length = -1;
  }
  return self;
}
+ (instancetype)wheelWithNode:(SCNNode *)node {
  if (!node) return nil;
  SCNPhysicsVehicleWheel *w = [self new];
  w->_node = node, w->_connectionPosition = node.position;
  SCNVector3 low = {0, 0, 0}, high = {0, 0, 0};
  if ([node getBoundingBoxMin:&low max:&high]) w->_radius = MAX(high.x - low.x, MAX(high.y - low.y, high.z - low.z)) / 2 * MAX(node.scale.x, MAX(node.scale.y, node.scale.z));
  return w;
}
APX_VALUE(@"node", @"connectionPosition", @"axle", @"steeringAxis", @"radius", @"frictionSlip", @"suspensionStiffness", @"suspensionCompression", @"suspensionDamping", @"maximumSuspensionTravel",
          @"maximumSuspensionForce", @"suspensionRestLength")
@end
@implementation SCNPhysicsVehicle
+ (instancetype)vehicleWithChassisBody:(SCNPhysicsBody *)body wheels:(NSArray<SCNPhysicsVehicleWheel *> *)wheels {
  if (!body) return nil;
  SCNPhysicsVehicle *v = [self new];
  v->_chassisBody = body, v->_wheels = [wheels copy] ?: @[];
  return v;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _chassisBody = [c decodeObjectOfClass:SCNPhysicsBody.class forKey:@"chassisBody"];
    _wheels = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, SCNPhysicsVehicleWheel.class, nil] forKey:@"wheels"] ?: @[];
    if (!_chassisBody) return nil;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_chassisBody forKey:@"chassisBody"], [c encodeObject:_wheels forKey:@"wheels"]; }
- (NSArray<SCNPhysicsBody *> *)_apxBodies { return @[_chassisBody]; }
- (SCNPhysicsVehicleWheel *)_apxWheel:(NSInteger)i {
  if (i >= 0 && i < (NSInteger)_wheels.count) return _wheels[i];
  [NSException raise:NSRangeException format:@"SCNPhysicsVehicle: there is no wheel %ld", (long)i];
  return nil;
}
- (void)applyEngineForce:(CGFloat)value forWheelAtIndex:(NSInteger)index { [self _apxWheel:index]->_engine = value; [_chassisBody _apxWake]; }
- (void)applyBrakingForce:(CGFloat)value forWheelAtIndex:(NSInteger)index { [self _apxWheel:index]->_brake = fabs(value); [_chassisBody _apxWake]; }
- (void)setSteeringAngle:(CGFloat)value forWheelAtIndex:(NSInteger)index { [self _apxWheel:index]->_steer = value; [_chassisBody _apxWake]; }
// UNDOCUMENTED: forward is where a wheel rolls that spins around its axle by the right hand: -z with the axle at first.
static D3 ahead(SCNPhysicsVehicleWheel *w, SCNPhysicsBody *body, D3 *axle, D3 *down) {
  D3 d = d3_unit(d3(w.steeringAxis), (D3){0, -1, 0}), a = d3_unit(d3(w.axle), (D3){-1, 0, 0});
  D33 steer = ApxSCNTurned(matrix_identity_double3x3, d * w->_steer);
  *down = simd_mul(body->_turn, d.y > 0 ? -d : d), *axle = simd_mul(body->_turn, simd_mul(steer, a));
  return simd_cross(*down, *axle);
}
- (CGFloat)speedInKilometersPerHour {
  if (!_wheels.count) return 0;
  D3 axle, down;
  D3 way = simd_mul(_chassisBody->_turn, (D3){0, 0, -1});
  SCNPhysicsVehicleWheel *w = _wheels[0];
  double steer = w->_steer;
  w->_steer = 0, way = d3_unit(ahead(w, _chassisBody, &axle, &down), way), w->_steer = steer;
  return simd_dot(_chassisBody->_v, way) * 3.6;
}
- (void)_apxRows:(ApxSCNStep *)s {
  SCNPhysicsBody *b = _chassisBody;
  double h = s->_h, mass = b.mass;
  if (b.type != SCNPhysicsBodyTypeDynamic || !(mass > 0) || b->_resting) return;
  ApxMass *m = s->_mass + b->_index;
  ApxPose p = b._apxPose;
  D3 going = m->v, turning = m->w;  // the same for all wheels, so none is first
  for (SCNPhysicsVehicleWheel *w in _wheels) {
    D3 axle, down, way = ahead(w, b, &axle, &down), from = apx_out(&p, scaled(b, w.connectionPosition)), normal;
    double rest = MAX(0, w.suspensionRestLength), travel = MAX(0, w.maximumSuspensionTravel) / 100, reach = rest + w.radius, t;
    if (w->_length < 0) w->_length = rest;
    SCNPhysicsBody *ground = [s->_world _apxRay:from way:down * reach but:b hit:&t normal:&normal];
    w->_grounded = ground != nil;
    if (!ground) {
      w->_length = rest, w->_rate *= pow(.5, h);
      if (w->_brake) w->_rate = 0;
      w->_spin += w->_rate * h;
      continue;
    }
    double length = MAX(MAX(0, rest - travel), t * reach - w.radius);
    D3 at = from + down * (t * reach), arm = at - b->_at;
    D3 (^speed)(void) = ^D3 { return going + simd_cross(turning, arm) - (ground.type == SCNPhysicsBodyTypeStatic ? (D3){0, 0, 0} : ground->_v + simd_cross(ground->_w, at - ground->_at)); };
    // the spring holds the chassis up. UNDOCUMENTED: the stiffness counts for ten newtons for each meter and kilogram, the damping for the critical one of a spring of 1
    double toward = -simd_dot(speed(), normal), force = mass * (10 * w.suspensionStiffness * (rest - length) + (toward > 0 ? w.suspensionCompression : w.suspensionDamping) * toward);
    force = MIN(w.maximumSuspensionForce, MAX(0, force));
    w->_length = length;
    void (^push)(D3, SCNPhysicsBody *) = ^(D3 k, SCNPhysicsBody *ground) {
      m->v += k * m->push, m->w += simd_mul(m->turn, simd_cross(arm, k));
      if (ground.type == SCNPhysicsBodyTypeDynamic && !ground->_resting) {
        ApxMass *g = s->_mass + ground->_index;
        g->v -= k * g->push, g->w -= simd_mul(g->turn, simd_cross(at - ground->_at, k));
      }
    };
    push(normal * (force * h), ground);
    way = d3_unit(way - normal * simd_dot(way, normal), way);
    D3 side = simd_cross(normal, way), now = speed();
    double (^held)(D3) = ^double(D3 n) { D3 r = simd_cross(arm, n); return 1 / MAX(1e-9, simd_dot(n * n, m->push) + simd_dot(r, simd_mul(m->turn, r))); };  // the mass that is felt there: a push so low also turns the chassis
    double share = 1.0 / _wheels.count, across = -simd_dot(now, side) * held(side) * share, along = w->_engine * h, rolling = simd_dot(now, way);
    if (w->_brake) along = MAX(-w->_brake * h, MIN(w->_brake * h, -rolling * held(way) * share));
    double most = w.frictionSlip * force * h, whole = sqrt(across * across + along * along);
    if (whole > most) across *= most / whole, along *= most / whole;
    push(side * across + way * along, ground);
    w->_rate = w.radius > 0 ? simd_dot(speed(), way) / w.radius : 0, w->_spin = remainder(w->_spin + w->_rate * h, 2 * M_PI);
  }
}
- (void)_apxDone {  // shows the wheels; the forces were for these steps alone
  for (SCNPhysicsVehicleWheel *w in _wheels) {
    w->_engine = w->_brake = 0;
    SCNNode *n = w.node, *body = _chassisBody->_apxNode;
    if (!n || !body || w->_length < 0) continue;
    D3 down = d3_unit(d3(w.steeringAxis), (D3){0, -1, 0}), axle = d3_unit(d3(w.axle), (D3){-1, 0, 0});
    simd_quatf turn = simd_mul(simd_quaternion((float)w->_steer, (V3){down.x, down.y, down.z}), simd_quaternion((float)w->_spin, (V3){axle.x, axle.y, axle.z}));
    if (down.y > 0) down = -down;
    D3 at = d3(w.connectionPosition) + down * w->_length / MAX(1e-6, _chassisBody->_scale.y);
    ApxPlace own = ApxSCNParts(n->_apxLocal);
    M4 local = ApxSCNCompose((V3){at.x, at.y, at.z}, simd_mul(turn, own.turn), own.scale);
    if (n->_apxAbove == body) [n _apxShow:local];
    else [n _apxShowWorld:simd_mul(body._apxWorldNow, local)];
  }
}
@end
