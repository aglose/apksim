// The physics: bodies that fall, touch and rest. Each step finds the places where solids touch, then goes over all of them (and the joints) several times and
// corrects the velocities one place after the other until they agree ("sequential impulses"); overlap is taken apart by velocities of its own, which add no speed.
#import "Physics_Private.h"
enum { SUBSTEPS = 2, ROUNDS = 14, PLACES = 8, MOST_STEPS = 240 };

D33 ApxSCNTurned(D33 m, D3 by) {
  double a = simd_length(by);
  if (!(a > 1e-14) || !isfinite(a)) return m;
  D3 n = by / a, *c = m.columns;
  double s = sin(a), k = 1 - cos(a);
  for (int i = 0; i < 3; i++) { D3 x = simd_cross(n, c[i]); c[i] += x * s + simd_cross(n, x) * k; }
  c[0] = d3_unit(c[0], (D3){1, 0, 0}), c[1] = d3_unit(c[1] - c[0] * simd_dot(c[0], c[1]), d3_across(c[0])), c[2] = simd_cross(c[0], c[1]);
  return m;
}
D33 ApxSCNTurnOf(M4 m) { return d33(simd_matrix3x3(ApxSCNParts(m).turn)); }
static M4 placed(D3 at, D33 turn, V3 scale) {
  M4 m = matrix_identity_float4x4;
  for (int i = 0; i < 3; i++) m.columns[i] = (V4){turn.columns[i].x * scale[i], turn.columns[i].y * scale[i], turn.columns[i].z * scale[i], 0};
  m.columns[3] = (V4){at.x, at.y, at.z, 1};
  return m;
}
static BOOL finite(D3 v) { return isfinite(v.x) && isfinite(v.y) && isfinite(v.z); }

// ---- Bodies ----
@implementation SCNPhysicsBody
+ (instancetype)bodyWithType:(SCNPhysicsBodyType)type shape:(SCNPhysicsShape *)shape {
  SCNPhysicsBody *b = [self new];
  b.type = type, b.physicsShape = shape;
  if (type == SCNPhysicsBodyTypeStatic) b.categoryBitMask = SCNPhysicsCollisionCategoryStatic;
  if (type != SCNPhysicsBodyTypeDynamic) b.mass = 0;
  return b;
}
+ (instancetype)staticBody { return [self bodyWithType:SCNPhysicsBodyTypeStatic shape:nil]; }
+ (instancetype)dynamicBody { return [self bodyWithType:SCNPhysicsBodyTypeDynamic shape:nil]; }
+ (instancetype)kinematicBody { return [self bodyWithType:SCNPhysicsBodyTypeKinematic shape:nil]; }
- (instancetype)init {
  if ((self = [super init])) {
    static unsigned serial;
    _serial = ++serial, _type = SCNPhysicsBodyTypeDynamic, _mass = 1, _friction = .5, _restitution = .5, _damping = .1, _angularDamping = .1, _affectedByGravity = YES;
    _velocityFactor = _angularVelocityFactor = SCNVector3Make(1, 1, 1), _categoryBitMask = SCNPhysicsCollisionCategoryDefault, _collisionBitMask = ~(NSUInteger)0;
    _usesDefaultMomentOfInertia = YES, _allowsResting = YES, _turn = matrix_identity_double3x3;
    _linearRestingThreshold = .1, _angularRestingThreshold = .1;  // UNDOCUMENTED
  }
  return self;
}
APX_VALUE(@"physicsShape", @"type", @"velocityFactor", @"angularVelocityFactor", @"affectedByGravity", @"mass", @"charge", @"friction", @"rollingFriction", @"restitution", @"damping", @"angularDamping",
          @"momentOfInertia", @"usesDefaultMomentOfInertia", @"centerOfMassOffset", @"categoryBitMask", @"contactTestBitMask", @"collisionBitMask", @"continuousCollisionDetectionThreshold", @"velocity",
          @"angularVelocity", @"allowsResting", @"angularRestingThreshold", @"linearRestingThreshold")
- (void)_apxWake { if (_resting || !_quiet) ApxSCNChanged(); _resting = NO, _quiet = 0; }
#define WAKES(type, name, set, ...) - (void)set:(type)v { _##name = v; __VA_ARGS__; [self _apxWake]; }
// What decides whom it touches is told to the world, which wakes those that rest on it.
WAKES(SCNPhysicsBodyType, type, setType, _weighed = NO, _placed = NO, _altered = YES) WAKES(CGFloat, mass, setMass, _weighed = NO) WAKES(SCNVector3, momentOfInertia, setMomentOfInertia, _weighed = NO)
WAKES(BOOL, usesDefaultMomentOfInertia, setUsesDefaultMomentOfInertia, _weighed = NO) WAKES(SCNVector3, centerOfMassOffset, setCenterOfMassOffset, _weighed = NO, _reset = YES)
WAKES(BOOL, affectedByGravity, setAffectedByGravity) WAKES(SCNVector3, velocityFactor, setVelocityFactor) WAKES(SCNVector3, angularVelocityFactor, setAngularVelocityFactor)
WAKES(NSUInteger, collisionBitMask, setCollisionBitMask, _altered = YES) WAKES(NSUInteger, categoryBitMask, setCategoryBitMask, _altered = YES)
WAKES(NSUInteger, contactTestBitMask, setContactTestBitMask, _altered = YES) WAKES(CGFloat, charge, setCharge)
- (void)setPhysicsShape:(SCNPhysicsShape *)s {
  _physicsShape = s, _apxSolid = nil, _weighed = NO, _altered = YES;
  [s _apxAt:_apxNode];
  [self _apxWake];
}
- (void)setAllowsResting:(BOOL)on { _allowsResting = on; if (!on) [self _apxWake]; }
- (SCNVector3)velocity { return v3(_v); }
- (void)setVelocity:(SCNVector3)v { D3 d = d3(v); if (finite(d)) _v = d; [self _apxWake]; }
- (SCNVector4)angularVelocity {
  double l = simd_length(_w);
  return l > 0 ? SCNVector4Make(_w.x / l, _w.y / l, _w.z / l, l) : SCNVector4Make(0, 0, 0, 0);
}
- (void)setAngularVelocity:(SCNVector4)v {
  D3 w = d3_unit((D3){v.x, v.y, v.z}, (D3){0, 0, 0}) * v.w;
  if (finite(w)) _w = w;
  [self _apxWake];
}
- (BOOL)isResting { return _resting; }
- (void)setResting:(BOOL)on {
  if (!on) return [self _apxWake];
  _resting = YES, _v = _w = (D3){0, 0, 0};
}
- (void)resetTransform { _reset = YES; [self _apxWake]; }
- (void)clearAllForces { _push = _twist = (D3){0, 0, 0}; }
- (void)_apxNode:(SCNNode *)node {
  if (node && _apxNode && _apxNode != node && _apxNode.physicsBody == self) apx_gap("SceneKit: one physics body belongs to one node");
  _apxNode = node, _placed = NO, _made = NO;
  if (!_physicsShape) _apxSolid = nil, _weighed = NO;
  [_physicsShape _apxAt:node];
  [self _apxWake];
}
- (D33)_apxTurned { return _placed || !_apxNode ? _turn : ApxSCNTurnOf(_apxNode._apxWorld); }
- (D3)_apxMoment {  // the inverse, in its axes
  [self _apxWeigh];
  return _still;
}
- (void)_apxPush:(D3)impulse at:(D3)place {
  if (_type != SCNPhysicsBodyTypeDynamic || !(_mass > 0) || !finite(impulse) || !finite(place)) return;
  D33 t = [self _apxTurned];
  _v += impulse / _mass * d3(_velocityFactor);
  _w += simd_mul(t, simd_mul(simd_transpose(t), simd_cross(place - _at, impulse)) * self._apxMoment) * d3(_angularVelocityFactor);
  [self _apxWake];
}
// UNDOCUMENTED: the direction of a force is one of the scene. Its place and a torque are of the node.
- (void)applyForce:(SCNVector3)direction impulse:(BOOL)impulse {
  if (_type != SCNPhysicsBodyTypeDynamic || !finite(d3(direction))) return;
  if (impulse) [self _apxPush:d3(direction) at:_at];
  else _push += d3(direction), [self _apxWake];
}
- (void)applyForce:(SCNVector3)direction atPosition:(SCNVector3)position impulse:(BOOL)impulse {
  if (_type != SCNPhysicsBodyTypeDynamic || !finite(d3(direction)) || !finite(d3(position))) return;
  V3 scale = _apxNode ? ApxSCNParts(_apxNode._apxWorld).scale : (V3){1, 1, 1};
  D3 arm = simd_mul([self _apxTurned], (d3(position) - d3(_centerOfMassOffset)) * d3f(scale));
  if (impulse) [self _apxPush:d3(direction) at:_at + arm];
  else _push += d3(direction), _twist += simd_cross(arm, d3(direction)), [self _apxWake];
}
- (void)applyTorque:(SCNVector4)torque impulse:(BOOL)impulse {
  D33 t = [self _apxTurned];
  D3 k = simd_mul(t, d3_unit((D3){torque.x, torque.y, torque.z}, (D3){0, 0, 0}) * torque.w);
  if (_type != SCNPhysicsBodyTypeDynamic || !finite(k)) return;
  if (impulse) _w += simd_mul(t, simd_mul(simd_transpose(t), k) * self._apxMoment) * d3(_angularVelocityFactor);
  else _twist += k;
  [self _apxWake];
}
- (void)_apxPlace {
  SCNNode *n = _apxNode;
  M4 world = _type == SCNPhysicsBodyTypeDynamic && _placed ? n._apxWorld : n._apxWorldNow;
  ApxPlace p = ApxSCNParts(world);
  _scale = p.scale, _turn = d33(simd_matrix3x3(p.turn));
  _at = d3f(p.position) + simd_mul(_turn, d3(_centerOfMassOffset) * d3f(_scale));
  _set = n->_apxLocal, _above = n->_apxAbove, _placed = YES, _reset = NO, _goal = world;
}
- (ApxPose)_apxPose { return (ApxPose){_turn, _at - simd_mul(_turn, d3(_centerOfMassOffset) * d3f(_scale))}; }
- (BOOL)_apxSolidsMade {
  if (!_apxSolid) {
    _apxSolid = _physicsShape ? _physicsShape._apxSolids : _apxNode.geometry ? [ApxSCNSolids of:_apxNode.geometry scale:ApxSCNParts(_apxNode._apxWorld).scale type:nil] : nil;
    _weighed = NO;
  }
  return _apxSolid && _apxSolid->_count > 0;
}
// The inertia about the center of mass, along the axes of the node alone: solids share the mass by their volumes.
- (void)_apxWeigh {
  if (_weighed) return;
  _weighed = YES, _still = (D3){0, 0, 0};
  if (_type != SCNPhysicsBodyTypeDynamic || !(_mass > 0)) return;
  D3 sum = {0, 0, 0};
  if (!_usesDefaultMomentOfInertia) sum = d3(_momentOfInertia);
  else {
    if (![self _apxSolidsMade]) sum = (D3){.1, .1, .1} * _mass;  // a body without a shape
    double whole = 0;
    for (int pass = 0; pass < 2; pass++)
      for (int i = 0; _apxSolid && i < _apxSolid->_count; i++) {
        const ApxSolid *s = _apxSolid->_all + i;
        double r = s->half.x, h = 2 * s->half.y, volume, across, along;
        D3 own;
        switch (s->kind) {
          case APX_BALL: volume = 4.0 / 3 * M_PI * r * r * r, own = (D3){.4, .4, .4} * r * r; break;
          case APX_CAPSULE: {
            double tube = M_PI * r * r * h, ends = 4.0 / 3 * M_PI * r * r * r;
            volume = tube + ends, along = (tube * r * r / 2 + ends * .4 * r * r) / volume;
            across = (tube * (r * r / 4 + h * h / 12) + ends * (.4 * r * r + h * h / 4 + .375 * h * r)) / volume, own = (D3){across, along, across};
            break;
          }
          case APX_CYLINDER: volume = M_PI * r * r * h, own = (D3){r * r / 4 + h * h / 12, r * r / 2, r * r / 4 + h * h / 12}; break;
          case APX_CONE: r = MAX(r, s->top), volume = M_PI * r * r * h / 2, own = (D3){.15 * r * r + h * h / 15, .3 * r * r, .15 * r * r + h * h / 15}; break;
          default: {
            ApxPose p = {matrix_identity_double3x3, {0, 0, 0}};
            ApxSolid flat = *s;
            D3 low, high;
            flat.pose = p, flat.margin = 0, apx_solid_box(&flat, &p, &low, &high);
            D3 d = simd_max(high - low, (D3){1e-3, 1e-3, 1e-3});
            volume = d.x * d.y * d.z, own = (D3){d.y * d.y + d.z * d.z, d.x * d.x + d.z * d.z, d.x * d.x + d.y * d.y} / 12;
          }
        }
        volume = MAX(volume, 1e-12);
        if (!pass) { whole += volume; continue; }
        D3 turned = {0, 0, 0}, d = s->pose.at - d3(_centerOfMassOffset) * d3f(_scale);
        for (int k = 0; k < 3; k++) for (int j = 0; j < 3; j++) turned[k] += s->pose.turn.columns[j][k] * s->pose.turn.columns[j][k] * own[j];
        sum += (turned + (D3){d.y * d.y + d.z * d.z, d.x * d.x + d.z * d.z, d.x * d.x + d.y * d.y}) * (_mass * volume / whole);
      }
  }
  for (int i = 0; i < 3; i++) _still[i] = sum[i] > 1e-12 ? 1 / sum[i] : 0;
}
- (void)_apxBounds {
  ApxPose p = self._apxPose;
  if (!_apxSolid || _apxSolid->_count == 0) { _low = _high = _at; return; }
  if (_apxSolid->_count <= 8 && _apxSolid->_all[0].kind != APX_FACES && _apxSolid->_all[0].kind != APX_HULL) {
    _low = (D3){INFINITY, INFINITY, INFINITY}, _high = -_low;
    for (int i = 0; i < _apxSolid->_count; i++) {
      D3 low, high;
      apx_solid_box(_apxSolid->_all + i, &p, &low, &high);
      _low = simd_min(_low, low), _high = simd_max(_high, high);
    }
    return;
  }
  D3 middle = apx_out(&p, (_apxSolid->_low + _apxSolid->_high) / 2), half = (_apxSolid->_high - _apxSolid->_low) / 2, reach = {0, 0, 0};
  for (int i = 0; i < 3; i++) reach += simd_abs(p.turn.columns[i]) * half[i];
  _low = middle - reach, _high = middle + reach;
}
@end

// ---- Contacts ----
@interface SCNPhysicsContact ()
- (instancetype)_apxInitWithNode:(SCNNode *)a and:(SCNNode *)b at:(D3)at normal:(D3)normal impulse:(double)impulse depth:(double)depth fraction:(double)fraction __attribute__((objc_method_family(init)));
@end
@implementation SCNPhysicsContact
- (instancetype)_apxInitWithNode:(SCNNode *)a and:(SCNNode *)b at:(D3)at normal:(D3)normal impulse:(double)impulse depth:(double)depth fraction:(double)fraction {
  if ((self = [super init])) _nodeA = a, _nodeB = b, _contactPoint = v3(at), _contactNormal = v3(normal), _collisionImpulse = impulse, _penetrationDistance = depth, _sweepTestFraction = fraction;
  return self;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; nodeA = %@; nodeB = %@; collisionImpulse = %g>", self.class, self, _nodeA, _nodeB, _collisionImpulse]; }
@end
typedef struct { D3 at, normal, own; double gap, sums[3], roll[3]; } Place;  // own: the place in the first body, by which it is known again
typedef struct {
  unsigned a, b;  // serials
  SCNPhysicsBody *__unsafe_unretained one, *__unsafe_unretained two;
  int count;
  BOOL collidesA, collidesB, told, touches, tells, seen;
  double impulse, depth;
  D3 at, normal;
  Place place[PLACES];
} Pair;

@implementation ApxSCNStep
- (void)dealloc { free(_mass), free(_rows); }
- (ApxRow *)row {
  if (_count == _room) {
    int room = _room ? _room * 2 : 256;
    ApxRow *more = room <= 1 << 20 ? realloc(_rows, room * sizeof *more) : NULL;
    if (!more) return NULL;
    _rows = more, _room = room;
  }
  ApxRow *r = _rows + _count++;
  *r = (ApxRow){.on = -1, .low = -INFINITY, .high = INFINITY, .one = YES, .two = YES};
  return r;
}
@end
static double weight(const ApxMass *m, D3 n, D3 r) { return simd_dot(n * n, m->push) + simd_dot(r, simd_mul(m->turn, r)); }
static void give(ApxMass *m, const ApxRow *r, double l, BOOL second) {
  D3 turn = second ? r->rb : r->ra;
  double s = second ? -l : l;
  m->v += r->n * m->push * s, m->w += simd_mul(m->turn, turn) * s;
}
ApxRow *ApxSCNHold(ApxSCNStep *s, SCNPhysicsBody *a, SCNPhysicsBody *b, D3 n, D3 armA, D3 armB, BOOL turns, double error) {
  ApxRow *r = [s row];
  if (!r) return NULL;
  r->a = a->_index, r->b = b ? b->_index : 0;
  if (turns) r->ra = r->rb = n;
  else r->n = n, r->ra = simd_cross(armA, n), r->rb = simd_cross(armB, n);
  double w = weight(s->_mass + r->a, r->n, r->ra) + weight(s->_mass + r->b, r->n, r->rb);
  r->mass = w > 0 ? 1 / w : 0;
  r->target = MAX(-1e4, MIN(1e4, -.2 * error / s->_h));
  return r;
}

@implementation SCNPhysicsWorld {
  __weak SCNScene *_scene;
  NSMutableArray<SCNPhysicsBehavior *> *_behaviors;
  NSArray<SCNPhysicsBody *> *_bodies;
  NSArray<SCNNode *> *_nodes, *_fields;  // of the bodies; and those with fields
  Pair *_pairs;
  int _count, _room;
  double _owed;
  BOOL _moves;
  NSMutableArray<void (^)(void)> *_later;  // what the delegate hears after the step that is computed
}
- (instancetype)init { return [self _apxInitWithScene:nil]; }
- (instancetype)_apxInitWithScene:(SCNScene *)scene {
  if ((self = [super init])) _scene = scene, _gravity = SCNVector3Make(0, -9.8, 0), _speed = 1, _timeStep = 1.0 / 60, _behaviors = [NSMutableArray new];
  return self;
}
- (void)dealloc { free(_pairs); }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    NSData *g = [c decodeObjectOfClass:NSData.class forKey:@"gravity"];
    if (g.length == sizeof _gravity) memcpy(&_gravity, g.bytes, sizeof _gravity);
    _speed = [c decodeDoubleForKey:@"speed"], _timeStep = [c decodeDoubleForKey:@"timeStep"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:[NSData dataWithBytes:&_gravity length:sizeof _gravity] forKey:@"gravity"], [c encodeDouble:_speed forKey:@"speed"], [c encodeDouble:_timeStep forKey:@"timeStep"];
}
- (void)_apxWake { for (SCNPhysicsBody *b in _bodies) if (b.type == SCNPhysicsBodyTypeDynamic) [b _apxWake]; }
- (void)setGravity:(SCNVector3)g { _gravity = g; [self _apxWake]; }
- (void)setSpeed:(CGFloat)speed { _speed = speed, ApxSCNChanged(); }
- (void)addBehavior:(SCNPhysicsBehavior *)b {
  if (!b || [_behaviors indexOfObjectIdenticalTo:b] != NSNotFound) return;
  [_behaviors addObject:b];
  [self _apxWake];
}
- (void)removeBehavior:(SCNPhysicsBehavior *)b { [_behaviors removeObjectIdenticalTo:b], [self _apxWake]; }
- (void)removeAllBehaviors { [_behaviors removeAllObjects], [self _apxWake]; }
- (NSArray<SCNPhysicsBehavior *> *)allBehaviors { return [_behaviors copy]; }
- (BOOL)_apxMoves { return _moves; }
- (double)_apxTime { SCNScene *s = _scene; return s ? s->_apxTime : 0; }

// ---- The bodies of the scene ----
- (void)_apxGather:(BOOL)frame {
  NSMutableArray<SCNPhysicsBody *> *bodies = [NSMutableArray new];
  NSMutableArray<SCNNode *> *nodes = [NSMutableArray new], *fields = [NSMutableArray new];
  [_scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) {
    if (n.physicsBody && n.physicsBody->_apxNode == n) [bodies addObject:n.physicsBody], [nodes addObject:n];
    if (n.physicsField) [fields addObject:n];
  }];
  if (fields.count != _fields.count || (frame && fields.count)) for (SCNPhysicsBody *b in bodies) if (b.type == SCNPhysicsBodyTypeDynamic) b->_resting = NO, b->_quiet = 0;
  BOOL gone = NO;
  for (SCNPhysicsBody *b in _bodies) if (!gone && [nodes indexOfObjectIdenticalTo:b->_apxNode] == NSNotFound) gone = YES;
  _bodies = bodies, _nodes = nodes, _fields = fields;
  for (SCNPhysicsBody *b in bodies) {
    SCNNode *n = b->_apxNode;
    gone |= b->_altered;
    BOOL changed = !b->_placed || b->_reset || n->_apxAbove != b->_above || memcmp(&n->_apxLocal, &b->_set, sizeof(M4));
    if (b.type == SCNPhysicsBodyTypeDynamic) { if (changed) [b _apxPlace], [b _apxWake]; }
    else {
      M4 now = n._apxWorldNow;
      if (!b->_placed || b->_reset) [b _apxPlace], b->_ahead = NO, b->_altered = gone = YES;
      if (frame && b->_ahead) b->_at = b->_wasAt, b->_turn = b->_wasTurn, b->_ahead = NO;
      if (memcmp(&now, &b->_goal, sizeof now)) {
        if (b.type == SCNPhysicsBodyTypeStatic) [b _apxPlace], b->_altered = gone = YES;
        else if (!frame) {
          if (!b->_ahead) b->_wasAt = b->_at, b->_wasTurn = b->_turn, b->_ahead = YES;
          [b _apxPlace];
        }
        b->_goal = now;
      }
    }
    [b _apxSolidsMade], [b _apxWeigh], [b _apxBounds];
  }
  if (gone) [self _apxWake];
}
- (void)updateCollisionPairs { [self _apxGather:NO]; }

// ---- One step ----
static BOOL held(SCNPhysicsBody *b) { return b.type != SCNPhysicsBodyTypeDynamic || !(b.mass > 0) || b->_resting; }
static BOOL driven(SCNPhysicsBody *b) { return b.type == SCNPhysicsBodyTypeKinematic && (simd_length(b->_v) > 0 || simd_length(b->_w) > 0); }
static int reduce(ApxTouch *all, int n) {  // the deepest, and those that are far from the ones that are kept
  int deepest = 0;
  for (int i = 1; i < n; i++) if (all[i].gap < all[deepest].gap) deepest = i;
  ApxTouch t = all[0];
  all[0] = all[deepest], all[deepest] = t;
  for (int k = 1; k < PLACES; k++) {
    int best = k;
    double most = -1;
    for (int i = k; i < n; i++) {
      double least = INFINITY;
      for (int j = 0; j < k; j++) least = MIN(least, simd_length_squared(all[i].at - all[j].at));
      if (least > most) most = least, best = i;
    }
    t = all[k], all[k] = all[best], all[best] = t;
  }
  return PLACES;
}
static int touch(SCNPhysicsBody *a, SCNPhysicsBody *b, double near, ApxTouch *all, int room) {
  ApxPose pa = a._apxPose, pb = b._apxPose;
  int n = 0;
  if (!a->_apxSolid || !b->_apxSolid) return 0;
  for (int i = 0; i < a->_apxSolid->_count; i++) {
    const ApxSolid *s = a->_apxSolid->_all + i;
    D3 low, high;
    apx_solid_box(s, &pa, &low, &high);
    if (simd_any(low > b->_high + near) || simd_any(high < b->_low - near)) continue;
    for (int k = 0; k < b->_apxSolid->_count && n < room; k++) {
      const ApxSolid *o = b->_apxSolid->_all + k;
      if (s->kind == APX_FACES && o->kind == APX_FACES) continue;
      if (b->_apxSolid->_count > 1) {
        D3 l, h;
        apx_solid_box(o, &pb, &l, &h);
        if (simd_any(low > h + near) || simd_any(high < l - near)) continue;
      }
      n += apx_touch(s, &pa, o, &pb, near, all + n, room - n);
    }
  }
  return n;
}
static int order(const void *a, const void *b) {
  const Pair *x = a, *y = b;
  return x->a != y->a ? (x->a < y->a ? -1 : 1) : x->b != y->b ? (x->b < y->b ? -1 : 1) : 0;
}
static double least(SCNPhysicsBody *b) { D3 d = b->_high - b->_low; return MAX(1e-4, MIN(MIN(d.x, d.y), d.z)); }
- (void)_apxFind {  // the pairs that touch, with what is known of them from the step before
  Pair *old = _pairs;
  int before = _count, n = (int)_bodies.count;
  _pairs = NULL, _count = _room = 0;
  SCNPhysicsBody *__unsafe_unretained *line = (SCNPhysicsBody * __unsafe_unretained *)malloc((n + 1) * sizeof(id));
  if (!line) { _pairs = old, _count = before; return; }
  [_bodies getObjects:line range:NSMakeRange(0, n)];
  qsort_b(line, n, sizeof *line, ^int(const void *a, const void *b) {
    double x = (*(SCNPhysicsBody *__unsafe_unretained const *)a)->_low.x, y = (*(SCNPhysicsBody *__unsafe_unretained const *)b)->_low.x;
    return x < y ? -1 : x > y;
  });
  ApxTouch all[64];
  for (int i = 0; i < n; i++)
    for (int k = i + 1; k < n; k++) {
      SCNPhysicsBody *a = line[i], *b = line[k];
      double near = .02 * MIN(least(a), least(b));
      if (b->_low.x > a->_high.x + near) { if (b->_low.x > a->_high.x + .05 * least(a)) break; else continue; }
      if (a.type == SCNPhysicsBodyTypeStatic && b.type == SCNPhysicsBodyTypeStatic) continue;
      if (simd_any(a->_low > b->_high + near) || simd_any(b->_low > a->_high + near)) continue;
      BOOL movesA = a.type == SCNPhysicsBodyTypeDynamic && a.mass > 0, movesB = b.type == SCNPhysicsBodyTypeDynamic && b.mass > 0;
      BOOL one = movesA && a.collisionBitMask & b.categoryBitMask, two = movesB && b.collisionBitMask & a.categoryBitMask;
      BOOL tells = (a.contactTestBitMask & b.categoryBitMask) || (b.contactTestBitMask & a.categoryBitMask);
      if (!one && !two && !tells) continue;
      BOOL kept = NO;
      for (SCNPhysicsBehavior *j in _behaviors) if ([j _apxKeeps:a with:b]) kept = YES;
      if (kept) continue;
      if (a->_serial > b->_serial) { SCNPhysicsBody *t = a; a = b, b = t; BOOL c = one; one = two, two = c; }
      Pair key = {.a = a->_serial, .b = b->_serial}, *was = before ? bsearch(&key, old, before, sizeof *old, order) : NULL;
      if (was && held(a) && held(b) && !driven(a) && !driven(b) && !a->_altered && !b->_altered) key = *was;  // at rest: nothing has changed
      else {
        key.count = touch(a, b, near, all, 64);
        if (!key.count) continue;
        if (key.count > PLACES) key.count = reduce(all, key.count);
        ApxPose pa = a._apxPose;
        double same = .05 * MIN(least(a), least(b));
        for (int j = 0; j < key.count; j++) {
          Place *p = key.place + j;
          *p = (Place){.at = all[j].at, .normal = all[j].normal, .gap = all[j].gap, .own = apx_in(&pa, all[j].at)};
          for (int q = 0; was && q < was->count; q++)
            if (simd_length(was->place[q].own - p->own) < same && simd_dot(was->place[q].normal, p->normal) > .9) { memcpy(p->sums, was->place[q].sums, sizeof p->sums), memcpy(p->roll, was->place[q].roll, sizeof p->roll); break; }
        }
        if (was) key.told = was->told, key.impulse = was->impulse, key.touches = was->touches;
      }
      key.one = a, key.two = b, key.collidesA = one, key.collidesB = two, key.tells = tells;
      if (_count == _room) {
        int room = _room ? _room * 2 : 64;
        Pair *more = room <= 1 << 18 ? realloc(_pairs, room * sizeof *more) : NULL;
        if (!more) break;
        _pairs = more, _room = room;
      }
      _pairs[_count++] = key;
      if (was) was->seen = YES;
    }
  if (_count) qsort(_pairs, _count, sizeof *_pairs, order);
  for (int i = 0; i < n; i++) line[i]->_altered = NO;
  // a pair that is gone is told once more
  for (int i = 0; i < before; i++) if (!old[i].seen && old[i].told) [self _apxEnd:old + i];
  free(old), free(line);
}
- (SCNPhysicsBody *)_apxBodyOf:(unsigned)serial {
  for (SCNPhysicsBody *b in _bodies) if (b->_serial == serial) return b;
  return nil;
}
- (SCNPhysicsContact *)_apxContact:(const Pair *)p {
  return [[SCNPhysicsContact alloc] _apxInitWithNode:p->one->_apxNode and:p->two->_apxNode at:p->at normal:p->normal impulse:p->impulse depth:p->depth fraction:0];
}
- (void)_apxEnd:(Pair *)p {
  if (![self _apxBodyOf:p->a] || ![self _apxBodyOf:p->b]) return;
  id<SCNPhysicsContactDelegate> d = self.contactDelegate;
  SCNPhysicsContact *c = [self _apxContact:p];
  if ([d respondsToSelector:@selector(physicsWorld:didEndContact:)]) [_later addObject:^{ [d physicsWorld:self didEndContact:c]; }];
}
- (void)_apxRows:(ApxSCNStep *)s {
  double g = simd_length(d3(_gravity)), h = s->_h;
  for (int i = 0; i < _count; i++) {
    Pair *p = _pairs + i;
    SCNPhysicsBody *a = p->one, *b = p->two;
    p->depth = -INFINITY;
    for (int k = 0; k < p->count; k++) if (-p->place[k].gap > p->depth) p->depth = -p->place[k].gap, p->at = p->place[k].at, p->normal = p->place[k].normal;
    p->impulse = 0;
    if ((!p->collidesA && !p->collidesB) || (held(a) && held(b))) continue;
    const ApxMass *ma = s->_mass + a->_index, *mb = s->_mass + b->_index;
    double rub = sqrt(MAX(0, a.friction) * MAX(0, b.friction)), bounce = sqrt(MAX(0, a.restitution) * MAX(0, b.restitution)), roll = sqrt(MAX(0, a.rollingFriction) * MAX(0, b.rollingFriction));  // UNDOCUMENTED: how two bodies mix
    double slop = .005 * MIN(least(a), least(b));
    for (int k = 0; k < p->count; k++) {
      Place *c = p->place + k;
      D3 ra = c->at - a->_at, rb = c->at - b->_at, along = simd_cross(d3_unit(c->normal, (D3){0, 1, 0}), d3_across(c->normal));
      along = d3_unit(along, (D3){1, 0, 0});
      D3 ways[3] = {c->normal, along, simd_cross(c->normal, along)};
      int first = s->_count;
      for (int j = 0; j < (roll > 0 ? 6 : 3); j++) {
        ApxRow *r = [s row];
        if (!r) return;
        r->a = a->_index, r->b = b->_index, r->one = p->collidesA, r->two = p->collidesB;
        if (j < 3) r->n = ways[j], r->ra = simd_cross(ra, r->n), r->rb = simd_cross(rb, r->n);
        else r->ra = r->rb = ways[j - 3];
        double w = (r->one ? weight(ma, r->n, r->ra) : 0) + (r->two ? weight(mb, r->n, r->rb) : 0);
        r->mass = w > 0 ? 1 / w : 0, r->back = j < 3 ? c->sums + j : c->roll + j - 3, r->sum = *r->back;
        if (j) { r->on = first, r->much = j < 3 ? rub : roll; continue; }
        double speed = simd_dot(r->n, ma->v - mb->v) + simd_dot(r->ra, ma->w) - simd_dot(r->rb, mb->w);
        r->low = 0, r->target = c->gap > 0 ? -c->gap / h : 0;
        if (speed < -4 * g * h - 1e-3 && c->gap + speed * h < 0) r->target = MAX(r->target, -bounce * speed);
        r->part = c->gap < -slop ? .2 * (-c->gap - slop) / h : 0;
      }
    }
  }
}
- (void)_apxSolve:(ApxSCNStep *)s {
  ApxMass *m = s->_mass;
  for (int i = 0; i < s->_count; i++) {
    ApxRow *r = s->_rows + i;
    if (!r->sum) continue;
    if (r->one) give(m + r->a, r, r->sum, NO);
    if (r->two) give(m + r->b, r, r->sum, YES);
  }
  for (int round = 0; round < ROUNDS; round++)
    for (int i = 0; i < s->_count; i++) {
      ApxRow *r = s->_rows + i;
      ApxMass *a = m + r->a, *b = m + r->b;
      double low = r->low, high = r->high;
      if (r->on >= 0) high = r->much * s->_rows[r->on].sum, low = -high;
      double speed = simd_dot(r->n, a->v - b->v) + simd_dot(r->ra, a->w) - simd_dot(r->rb, b->w), sum = MIN(high, MAX(low, r->sum + r->mass * (r->target - speed))), l = sum - r->sum;
      r->sum = sum;
      if (l && r->one) give(a, r, l, NO);
      if (l && r->two) give(b, r, l, YES);
      if (!(r->part > 0) && !r->apart) continue;
      speed = simd_dot(r->n, a->pv - b->pv) + simd_dot(r->ra, a->pw) - simd_dot(r->rb, b->pw), sum = MAX(0, r->apart + r->mass * (r->part - speed)), l = sum - r->apart, r->apart = sum;
      if (r->one) a->pv += r->n * a->push * l, a->pw += simd_mul(a->turn, r->ra) * l;
      if (r->two) b->pv -= r->n * b->push * l, b->pw -= simd_mul(b->turn, r->rb) * l;
    }
  for (int i = 0; i < s->_count; i++) if (s->_rows[i].back) *s->_rows[i].back = s->_rows[i].sum;
}
- (double)_apxWay:(SCNPhysicsBody *)b step:(D3)step {  // how much of a step a fast body can make before it meets something
  double r = least(b) / 2, l = simd_length(step), best = 1;
  if (!(l > b.continuousCollisionDetectionThreshold)) return 1;
  D3 way = step / l;
  for (SCNPhysicsBody *o in _bodies) {
    if (o == b || !o->_apxSolid || !(b.collisionBitMask & o.categoryBitMask)) continue;
    D3 low = simd_min(b->_at, b->_at + step) - r, high = simd_max(b->_at, b->_at + step) + r;
    if (simd_any(o->_low > high) || simd_any(o->_high < low)) continue;
    ApxPose p = o._apxPose;
    D3 facing;
    for (int i = 0; i < o->_apxSolid->_count; i++) {
      double t = apx_ray(o->_apxSolid->_all + i, &p, b->_at, way * (l + r), 0, &facing) * (l + r);
      if (t <= l + r) best = MIN(best, MAX(0, (t - r) / l));
    }
  }
  return best;
}
- (void)_apxSubstep:(double)h time:(double)time {
  int n = (int)_bodies.count;
  ApxSCNStep *s = [ApxSCNStep new];
  s->_h = h, s->_world = self, s->_mass = calloc(n + 1, sizeof *s->_mass);
  if (!s->_mass) return;
  [self _apxFind];
  BOOL woke = YES;
  for (int pass = 0; woke && pass < 16; pass++) {  // what moves wakes what it touches, before they push each other
    woke = NO;
    for (int k = 0; k < _count; k++) {
      Pair *p = _pairs + k;
      if (!p->collidesA && !p->collidesB) continue;
      for (int j = 0; j < 2; j++) {
        SCNPhysicsBody *a = j ? p->two : p->one, *b = j ? p->one : p->two;
        if (a->_resting && !b->_resting && b.type != SCNPhysicsBodyTypeStatic && (b.type == SCNPhysicsBodyTypeDynamic ? !b->_quiet : driven(b))) a->_resting = NO, a->_quiet = 0, woke = YES;
      }
    }
  }
  int i = 1;
  for (SCNPhysicsBody *b in _bodies) {
    b->_index = i;
    ApxMass *m = s->_mass + i++;
    if (!held(b)) {
      D3 factor = d3(b.velocityFactor), turning = d3(b.angularVelocityFactor), force = b->_push;
      if (b.affectedByGravity) force += d3(_gravity) * b.mass;
      if (_fields.count) {
        BOOL any = NO;
        force += d3f([self _apxForceAt:(V3){b->_at.x, b->_at.y, b->_at.z} velocity:(V3){b->_v.x, b->_v.y, b->_v.z} mass:b.mass charge:b.charge mask:b.categoryBitMask time:time drag:&any]);
      }
      m->push = factor / b.mass;
      D33 r = b->_turn, scaled = r;
      for (int k = 0; k < 3; k++) scaled.columns[k] *= b->_still[k];
      m->turn = simd_mul(scaled, simd_transpose(r));
      for (int k = 0; k < 3; k++) for (int j = 0; j < 3; j++) m->turn.columns[k][j] *= turning[k] * turning[j];
      b->_v = (b->_v + force * m->push * h) * pow(1 - MIN(1, MAX(0, b.damping)), h), b->_w = (b->_w + simd_mul(m->turn, b->_twist) * h) * pow(1 - MIN(1, MAX(0, b.angularDamping)), h);
      if (!finite(b->_v)) b->_v = (D3){0, 0, 0};
      if (!finite(b->_w)) b->_w = (D3){0, 0, 0};
      double fast = simd_length(b->_w) * h;
      if (fast > 1) b->_w /= fast;  // no more than about a sixth of a turn in a step
    }
    if (!b->_resting) m->v = b->_v, m->w = b->_w;
  }
  for (SCNPhysicsBehavior *j in _behaviors) {
    BOOL there = YES;
    for (SCNPhysicsBody *b in j._apxBodies) if (!b->_apxNode || [_bodies indexOfObjectIdenticalTo:b] == NSNotFound) there = NO;
    if (there) [j _apxRows:s];
  }
  [self _apxRows:s];
  [self _apxSolve:s];
  for (int k = 0; k < _count; k++) {
    Pair *p = _pairs + k;
    for (int j = 0; j < p->count; j++) p->impulse += p->collidesA || p->collidesB ? p->place[j].sums[0] : 0;
    if (p->impulse > 0 || p->depth >= 0) p->touches = YES;
  }
  i = 1;
  for (SCNPhysicsBody *b in _bodies) {
    const ApxMass *m = s->_mass + i++;
    if (b.type == SCNPhysicsBodyTypeKinematic) { b->_at += b->_v * h, b->_turn = ApxSCNTurned(b->_turn, b->_w * h), [b _apxBounds]; continue; }
    if (held(b)) continue;
    b->_v = m->v, b->_w = m->w;
    D3 step = (m->v + m->pv) * h;
    if (b.continuousCollisionDetectionThreshold > 0) step *= [self _apxWay:b step:step];
    if (finite(b->_at + step)) b->_at += step;
    b->_turn = ApxSCNTurned(b->_turn, (m->w + m->pw) * h);
    [b _apxBounds];
  }
}
// Bodies come to rest together with all that they touch.
- (void)_apxRest:(double)h {
  int n = (int)_bodies.count + 1, *group = malloc(n * sizeof *group), i = 1;
  double *quiet = malloc(n * sizeof *quiet);
  if (group && quiet) {
    int (^top)(int) = ^int(int k) { while (group[k] != k) k = group[k] = group[group[k]]; return k; };
    for (int k = 0; k < n; k++) group[k] = k, quiet[k] = INFINITY;
    for (int k = 0; k < _count; k++) {
      Pair *p = _pairs + k;
      if (!p->collidesA && !p->collidesB) continue;
      SCNPhysicsBody *a = p->one, *b = p->two;
      if (a.type == SCNPhysicsBodyTypeDynamic && b.type == SCNPhysicsBodyTypeDynamic) group[top(a->_index)] = top(b->_index);
      else for (SCNPhysicsBody *m in @[a, b]) if (driven(m)) (m == a ? b : a)->_quiet = 0;
    }
    for (SCNPhysicsBehavior *j in _behaviors) {
      SCNPhysicsBody *first = nil;
      for (SCNPhysicsBody *b in j._apxBodies) {
        if (b->_index >= n || b.type != SCNPhysicsBodyTypeDynamic) continue;
        if (j._apxWorks) b->_quiet = 0;
        if (first) group[top(b->_index)] = top(first->_index);
        first = b;
      }
    }
    for (SCNPhysicsBody *b in _bodies) {
      int k = i++;
      if (b.type != SCNPhysicsBodyTypeDynamic) continue;
      D3 size = b->_high - b->_low;
      if (!b->_resting) b->_quiet = b.allowsResting && simd_length(b->_v) < b.linearRestingThreshold * MIN(1, MAX(size.x, MAX(size.y, size.z))) && simd_length(b->_w) < b.angularRestingThreshold ? b->_quiet + h : 0;
      quiet[top(k)] = MIN(quiet[top(k)], b->_quiet);
    }
    i = 1;
    for (SCNPhysicsBody *b in _bodies) {
      int k = i++;
      if (b.type != SCNPhysicsBodyTypeDynamic) continue;
      BOOL still = quiet[top(k)] > .5;  // UNDOCUMENTED: for how long
      if (still && !b->_resting) b->_resting = YES, b->_v = b->_w = (D3){0, 0, 0};
      else if (!still && b->_resting && quiet[top(k)] == 0) b->_resting = NO, b->_quiet = 0;
    }
  }
  free(group), free(quiet);
}
- (void)_apxStep:(double)dt time:(double)time {
  if (!_scene) return;
  [self _apxGather:dt > 0];
  _moves = NO;
  if (!_bodies.count) return;
  double step = _timeStep > 1e-4 ? _timeStep : 1e-4;
  _owed += dt * MAX(0, _speed);
  int steps = (int)MIN(MOST_STEPS, floor(_owed / step + 1e-3));
  _owed = steps == MOST_STEPS ? 0 : MAX(0, _owed - steps * step);
  if (steps)
    for (SCNPhysicsBody *b in _bodies) {  // a kinematic body gets where its node is at the end, and pushes on the way
      if (b.type != SCNPhysicsBodyTypeKinematic) continue;
      ApxPlace to = ApxSCNParts(b->_goal);
      D33 turn = d33(simd_matrix3x3(to.turn)), by = simd_mul(turn, simd_transpose(b->_turn));
      D3 at = d3f(to.position) + simd_mul(turn, d3(b.centerOfMassOffset) * d3f(to.scale)), axis = {by.columns[1].z - by.columns[2].y, by.columns[2].x - by.columns[0].z, by.columns[0].y - by.columns[1].x};
      double cosine = (by.columns[0].x + by.columns[1].y + by.columns[2].z - 1) / 2, angle = atan2(simd_length(axis) / 2, cosine);
      b->_v = (at - b->_at) / (steps * step), b->_w = angle > 1e-6 ? d3_unit(axis, (D3){0, 1, 0}) * (angle / (steps * step)) : (D3){0, 0, 0};
      if (simd_length(b->_v) < 1e-9) b->_v = (D3){0, 0, 0};
      if (simd_length(b->_v) > 0 || simd_length(b->_w) > 0) _moves = YES;
    }
  for (int i = 0; i < steps; i++) {
    NSMutableArray<void (^)(void)> *outer = _later;
    _later = [NSMutableArray new];
    for (int k = 0; k < _count; k++) _pairs[k].touches = NO;
    for (int k = 0; k < SUBSTEPS; k++) [self _apxSubstep:step / SUBSTEPS time:time];
    [self _apxRest:step];
    [self _apxTell];
    NSArray<void (^)(void)> *all = _later;
    _later = outer;
    if (all.count) {
      [self show];
      for (void (^say)(void) in all) say();
      [self _apxGather:YES];
    }
  }
  // a force lasts for a frame, however many steps that has
  if (steps) for (SCNPhysicsBody *b in _bodies) [b clearAllForces];
  if (steps) for (SCNPhysicsBehavior *j in _behaviors) [j _apxDone];
  for (SCNPhysicsBody *b in _bodies) if (b.type == SCNPhysicsBodyTypeDynamic && !b->_resting && b.mass > 0) _moves = YES;
  [self show];
}
- (void)_apxTell {
  id<SCNPhysicsContactDelegate> d = self.contactDelegate;
  for (int i = 0; i < _count; i++) {
    Pair *p = _pairs + i;
    if (!p->tells) { p->told = NO; continue; }
    BOOL rests = p->told && held(p->one) && held(p->two) && !driven(p->one) && !driven(p->two);  // what touched stays so
    if (!p->touches && !rests) { if (p->told) [self _apxEnd:p], p->told = NO; continue; }
    SEL say = p->told ? @selector(physicsWorld:didUpdateContact:) : @selector(physicsWorld:didBeginContact:);
    BOOL first = !p->told;
    p->told = YES;
    if ((!first && rests) || ![d respondsToSelector:say]) continue;
    SCNPhysicsContact *c = [self _apxContact:p];
    [_later addObject:^{
      if (first) [d physicsWorld:self didBeginContact:c];
      else [d physicsWorld:self didUpdateContact:c];
    }];
  }
}
- (void)show {
  for (SCNPhysicsBody *b in _bodies) {
    SCNNode *n = b->_apxNode;
    if (b.type != SCNPhysicsBodyTypeDynamic || !n || !b->_placed || b->_reset || memcmp(&n->_apxLocal, &b->_set, sizeof(M4))) continue;
    [n _apxShowWorld:placed(b._apxPose.at, b->_turn, b->_scale)];
  }
}
- (V3)_apxForceAt:(V3)p velocity:(V3)v mass:(double)mass charge:(double)charge mask:(NSUInteger)mask time:(double)time drag:(BOOL *)any {
  V3 sum = {0, 0, 0};
  for (SCNNode *n in _fields) {
    SCNPhysicsField *f = n.physicsField;
    if (!(f.categoryBitMask & mask) || ![f _apxReaches:p of:n]) continue;
    V3 one = [f _apxForceAt:p of:n velocity:v mass:mass charge:charge time:time];
    if (!isfinite(one.x + one.y + one.z)) continue;
    *any = YES;
    if (f.exclusive) return one;
    sum += one;
  }
  return sum;
}

// ---- Questions ----
static NSUInteger maskOf(NSDictionary *o) { NSNumber *n = o[SCNPhysicsTestOptionCollisionBitMask]; return n ? n.unsignedIntegerValue : ~(NSUInteger)0; }
static SCNPhysicsContact *between(SCNPhysicsBody *a, SCNPhysicsBody *b, const ApxTouch *t, double fraction) {
  return [[SCNPhysicsContact alloc] _apxInitWithNode:a->_apxNode and:b->_apxNode at:t->at normal:t->normal impulse:0 depth:MAX(0, -t->gap) fraction:fraction];
}
- (NSArray<SCNPhysicsContact *> *)contactTestBetweenBody:(SCNPhysicsBody *)a andBody:(SCNPhysicsBody *)b options:(NSDictionary *)options {
  if (!a || !b || a == b) return nil;
  for (SCNPhysicsBody *k in @[a, b]) {
    if (!k->_apxNode) return nil;
    if (!k->_placed || k->_reset) [k _apxPlace];
    [k _apxSolidsMade], [k _apxBounds];
  }
  ApxTouch all[64];
  int n = touch(a, b, 0, all, [options[SCNPhysicsTestOptionSearchMode] isEqual:SCNPhysicsTestSearchModeAny] ? 1 : 64);
  NSMutableArray *found = [NSMutableArray new];
  for (int i = 0; i < n; i++) if (all[i].gap <= 0) [found addObject:between(a, b, all + i, 0)];
  return found.count ? found : nil;
}
- (NSArray<SCNPhysicsContact *> *)contactTestWithBody:(SCNPhysicsBody *)body options:(NSDictionary *)options {
  [self _apxGather:NO];
  NSMutableArray *found = [NSMutableArray new];
  for (SCNPhysicsBody *b in _bodies) if (b != body && b.categoryBitMask & maskOf(options)) [found addObjectsFromArray:[self contactTestBetweenBody:body andBody:b options:options] ?: @[]];
  return found;
}
- (SCNPhysicsBody *)_apxRay:(D3)from way:(D3)way but:(SCNPhysicsBody *)not mask:(NSUInteger)mask behind:(BOOL)behind hit:(double *)t normal:(D3 *)normal each:(void (^)(SCNPhysicsBody *b, double t, D3 normal))each {
  SCNPhysicsBody *best = nil;
  D3 low = simd_min(from, from + way), high = simd_max(from, from + way);
  *t = 2;
  for (SCNPhysicsBody *b in _bodies) {
    if (b == not || !b->_apxSolid || !(b.categoryBitMask & mask) || simd_any(b->_low > high) || simd_any(b->_high < low)) continue;
    ApxPose p = b._apxPose;
    double own = 2;
    D3 facing = {0, 1, 0};
    for (int i = 0; i < b->_apxSolid->_count; i++) {
      D3 one = {0, 1, 0};
      double hit = apx_ray(b->_apxSolid->_all + i, &p, from, way, behind, &one);
      if (hit <= 1 && hit < own) own = hit, facing = one;
    }
    if (own > 1) continue;
    if (each) each(b, own, facing);
    if (own < *t) *t = own, best = b, *normal = facing;
  }
  return best;
}
- (SCNPhysicsBody *)_apxRay:(D3)from way:(D3)way but:(SCNPhysicsBody *)not hit:(double *)t normal:(D3 *)normal {
  return [self _apxRay:from way:way but:not mask:not ? not.collisionBitMask : ~(NSUInteger)0 behind:NO hit:t normal:normal each:nil];
}
- (NSArray<SCNHitTestResult *> *)rayTestWithSegmentFromPoint:(SCNVector3)origin toPoint:(SCNVector3)dest options:(NSDictionary *)options {
  [self _apxGather:NO];
  D3 from = d3(origin), way = d3(dest) - from, normal = {0, 1, 0};
  if (!finite(from) || !finite(way)) return @[];
  NSString *mode = options[SCNPhysicsTestOptionSearchMode] ?: SCNPhysicsTestSearchModeAny;
  NSNumber *culls = options[SCNPhysicsTestOptionBackfaceCulling];
  NSMutableArray<SCNHitTestResult *> *found = [NSMutableArray new];
  double t;
  [self _apxRay:from way:way but:nil mask:maskOf(options) behind:culls && !culls.boolValue hit:&t normal:&normal each:^(SCNPhysicsBody *b, double hit, D3 facing) {
    SCNNode *n = b->_apxNode;
    M4 m = n._apxWorldNow;
    if (!(fabsf(simd_determinant(m)) > 0)) return;
    D3 at = from + way * hit;
    V3 own = simd_mul(simd_transpose((M3){{m.columns[0].xyz, m.columns[1].xyz, m.columns[2].xyz}}), (V3){facing.x, facing.y, facing.z});
    [found addObject:[[SCNHitTestResult alloc] _apxInitWithNode:n part:0 face:0 at:apx_point(simd_inverse(m), (V3){at.x, at.y, at.z}) normal:apx_unit(own, (V3){0, 1, 0}) mesh:nil corners:NULL weights:(V3){0, 0, 0} distance:hit]];
  }];
  [found sortUsingComparator:^NSComparisonResult(SCNHitTestResult *a, SCNHitTestResult *b) { return a._apxDistance < b._apxDistance ? NSOrderedAscending : a._apxDistance > b._apxDistance; }];
  if (![mode isEqual:SCNPhysicsTestSearchModeAll] && found.count > 1) return @[found[0]];
  return found;
}
// The shape goes along the way in short steps; where it meets a body first is then found by halving. Its scale and turn change along the way as well.
- (NSArray<SCNPhysicsContact *> *)convexSweepTestWithShape:(SCNPhysicsShape *)shape fromTransform:(SCNMatrix4)from toTransform:(SCNMatrix4)to options:(NSDictionary *)options {
  [self _apxGather:NO];
  NSMutableArray<SCNPhysicsContact *> *found = [NSMutableArray new];
  SCNNode *node = [SCNNode node];
  SCNPhysicsBody *moving = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeKinematic shape:shape];
  moving->_apxNode = node, moving->_scale = (V3){1, 1, 1};
  if (!moving._apxSolidsMade) return found;
  ApxPlace a = ApxSCNParts(M4From(from)), b = ApxSCNParts(M4From(to));
  D3 size = moving->_apxSolid->_high - moving->_apxSolid->_low;
  double length = simd_distance(a.position, b.position) + simd_length(size) * (1 - fabs(simd_dot(a.turn.vector, b.turn.vector)));
  int steps = (int)MIN(512, MAX(1, ceil(length / MAX(1e-4, .25 * MIN(size.x, MIN(size.y, size.z))))));
  void (^go)(double) = ^(double t) {
    moving->_at = d3f(a.position) + (d3f(b.position) - d3f(a.position)) * t, moving->_turn = d33(simd_matrix3x3(simd_slerp(a.turn, b.turn, (float)t)));
    [moving _apxBounds];
  };
  NSString *mode = options[SCNPhysicsTestOptionSearchMode] ?: SCNPhysicsTestSearchModeAny;
  for (SCNPhysicsBody *o in _bodies) {
    if (!(o.categoryBitMask & maskOf(options))) continue;
    ApxTouch t;
    for (int i = 0; i <= steps; i++) {
      go((double)i / steps);
      if (!touch(moving, o, 0, &t, 1) || t.gap > 0) continue;
      double low = i ? (i - 1.0) / steps : 0, high = (double)i / steps;
      for (int k = 0; k < 16 && i; k++) {
        ApxTouch mid;
        double half = (low + high) / 2;
        go(half);
        if (touch(moving, o, 0, &mid, 1) && mid.gap <= 0) high = half, t = mid;
        else low = half;
      }
      [found addObject:between(moving, o, &t, high)];
      break;
    }
    if (found.count && [mode isEqual:SCNPhysicsTestSearchModeAny]) break;
  }
  [found sortUsingComparator:^NSComparisonResult(SCNPhysicsContact *x, SCNPhysicsContact *y) { return x.sweepTestFraction < y.sweepTestFraction ? NSOrderedAscending : x.sweepTestFraction > y.sweepTestFraction; }];
  if ([mode isEqual:SCNPhysicsTestSearchModeClosest] && found.count > 1) return @[found[0]];
  return found;
}
@end
