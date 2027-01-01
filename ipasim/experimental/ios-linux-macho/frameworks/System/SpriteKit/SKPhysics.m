// The world of a scene: which bodies touch, the joints between them, gravity, fields; and what is where.
#import "SpriteKit_Private.h"

// UNDOCUMENTED: what would leave slower than kLively points per second does not bounce, so that things come to rest.
static const double kMetre = 150, kStep = 1 / 240., kLively = 15;

@interface SKPhysicsContact () {
 @public
  SKPhysicsBody *_a, *_z;
  CGPoint _at;
  CGVector _away;
  double _hit;
  int _from, _rows;
  BOOL _still, _told;
}
@end
@implementation SKPhysicsContact
- (SKPhysicsBody *)bodyA { return _a; }
- (SKPhysicsBody *)bodyB { return _z; }
- (CGPoint)contactPoint { return _at; }
- (CGFloat)collisionImpulse { return _hit; }
- (CGVector)contactNormal { return _away; }
@end

@implementation SKPhysicsWorld {
  NSMutableArray<SKPhysicsJoint *> *_joints;
  NSMutableDictionary<NSNumber *, SKPhysicsContact *> *_touching;
  NSMutableArray<SKPhysicsBody *> *_bodies;
  NSMutableArray<SKFieldNode *> *_fields;
  NSMutableArray<NSMutableData *> *_ghosts;
  NSMutableData *_rows, *_overlaps;
  int _count;
  __weak id<SKPhysicsContactDelegate> _contactDelegate;
}
typedef struct { ApxBody *a, *b; ApxV2 away; double gap; } Overlap;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) {
    _gravity = CGVectorMake(0, -9.8);
    _speed = 1;
    _joints = [NSMutableArray new];
    _touching = [NSMutableDictionary new];
    _bodies = [NSMutableArray new];
    _fields = [NSMutableArray new];
    _ghosts = [NSMutableArray new];
    _rows = [NSMutableData new];
    _overlaps = [NSMutableData new];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    CGPoint g = [coder decodeCGPointForKey:@"gravity"];
    _gravity = CGVectorMake(g.x, g.y), _speed = [coder decodeDoubleForKey:@"speed"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeCGPoint:CGPointMake(_gravity.dx, _gravity.dy) forKey:@"gravity"];
  [coder encodeDouble:_speed forKey:@"speed"];
}
- (id<SKPhysicsContactDelegate>)contactDelegate { return _contactDelegate; }
- (void)setContactDelegate:(id<SKPhysicsContactDelegate>)d { _contactDelegate = d; }
- (void)_apxWake { for (SKPhysicsBody *b in _bodies) b->_quiet = 0; }
- (void)setGravity:(CGVector)g { _gravity = g, [self _apxWake]; }

- (NSArray *)_apxJoints { return _joints; }
- (void)addJoint:(SKPhysicsJoint *)j {
  if (!j || [_joints indexOfObjectIdenticalTo:j] != NSNotFound) return;
  SKScene *scene = _scene;
  if (!scene || j.bodyA.node.scene != scene || j.bodyB.node.scene != scene)
    [NSException raise:NSInternalInconsistencyException format:@"The nodes of both bodies must be in the scene before a joint is added: %@", j];
  [_joints addObject:j];
  [self _apxWake];
}
- (void)removeJoint:(SKPhysicsJoint *)j { [_joints removeObjectIdenticalTo:j], [self _apxWake]; }
- (void)removeAllJoints { [_joints removeAllObjects], [self _apxWake]; }
- (NSArray *)_apxTouching:(SKPhysicsBody *)body {
  NSMutableArray *all = [NSMutableArray new];
  for (SKPhysicsContact *c in _touching.allValues) if (c->_a == body || c->_z == body) [all addObject:c->_a == body ? c->_z : c->_a];
  return all;
}

// ---- One frame ----
static void gather(SKNode *n, NSMutableArray *bodies, NSMutableArray *fields) {
  if (n.physicsBody) [bodies addObject:n.physicsBody];
  if ([n isKindOfClass:SKFieldNode.class] && ((SKFieldNode *)n).enabled) [fields addObject:n];
  for (SKNode *c in n.children) gather(c, bodies, fields);
}
- (void)_apxGather {
  [_bodies removeAllObjects];
  [_fields removeAllObjects];
  SKScene *scene = _scene;
  if (scene) gather(scene, _bodies, _fields);
  for (SKPhysicsBody *b in _bodies) [b _apxRead];
}
- (ApxRow *)_apxRoom:(int)rows {
  NSUInteger all = (_count + rows) * sizeof(ApxRow);
  if (_rows.length < all) _rows.length = all * 2;
  ApxRow *r = (ApxRow *)_rows.mutableBytes + _count;
  static ApxBody nobody;
  for (int i = 0; i < rows; i++) r[i] = (ApxRow){.a = &nobody};
  _count += rows;
  return r;
}
// A body as one that nothing moves: for the one of two that does not collide with the other.
- (ApxBody *)_apxGhost:(SKPhysicsBody *)b {
  NSMutableData *d = [NSMutableData dataWithBytes:&b->_b length:sizeof(ApxBody)];
  [_ghosts addObject:d];
  ApxBody *g = d.mutableBytes;
  g->light = g->turns = 0;
  return g;
}
- (void)_apxMeet:(SKPhysicsBody *)a with:(SKPhysicsBody *)b in:(double)h {
  BOOL aHits = a.dynamic && (a.collisionBitMask & b.categoryBitMask), bHits = b.dynamic && (b.collisionBitMask & a.categoryBitMask), solid = aHits || bHits;
  BOOL tests = (a.categoryBitMask & b.contactTestBitMask) || (b.categoryBitMask & a.contactTestBitMask);
  if (!solid && !tests) return;
  double reach = 0.5 + (solid ? h * (hypot(a->_b.v.x, a->_b.v.y) + hypot(b->_b.v.x, b->_b.v.y)) : 0);
  if (a->_left > b->_right + reach || b->_left > a->_right + reach || a->_top > b->_bottom + reach || b->_top > a->_bottom + reach) return;
  if (_joints.count) for (SKPhysicsJoint *j in _joints) if ((j.bodyA == a && j.bodyB == b) || (j.bodyA == b && j.bodyB == a)) return;  // what is joined does not collide
  ApxBody *ma = &a->_b, *mb = &b->_b;
  if (solid && !aHits && a.dynamic) ma = [self _apxGhost:a];
  if (solid && !bHits && b.dynamic) mb = [self _apxGhost:b];
  const ApxBody *p = a->_parts.bytes, *q = b->_parts.bytes;
  int first = _count;
  double nearest = HUGE_VAL;
  ApxV2 where = {0, 0}, way = {0, 1};  // the way: from a to b
  for (NSUInteger i = 0; i < a->_parts.length / sizeof *p; i++)
    for (NSUInteger k = 0; k < b->_parts.length / sizeof *q; k++) {
      BOOL turned = p[i].n < 3;  // the first one must not be an edge
      const ApxBody *x = turned ? &q[k] : &p[i], *y = turned ? &p[i] : &q[k];
      if (x->n < 3) continue;
      ApxV2 away;
      ApxHit hits[2];
      int n = ApxCollide(x, y->corner, y->n, reach, &away, hits);
      ApxBody *mx = turned ? mb : ma, *my = turned ? ma : mb;
      for (int c = 0; c < n; c++) {
        if (solid) {
          ApxRow *r = [self _apxRoom:2];
          ApxTouchRows(r, mx, my, away, hits[c], h);
          if (r->bias <= 0 && r->bias > -kLively) r->bias = fmax(0, hits[c].gap) / h;  // it may still come to the surface
          if (hits[c].gap < 0) [_overlaps appendBytes:&(Overlap){mx, my, away, hits[c].gap} length:sizeof(Overlap)];
        }
        if (hits[c].gap < nearest) nearest = hits[c].gap, where = hits[c].at, way = turned ? away : (ApxV2){-away.x, -away.y};
      }
    }
  if (nearest == HUGE_VAL) return;
  NSNumber *key = @((uint64_t)a->_number << 32 | b->_number);
  SKPhysicsContact *c = _touching[key];
  double toward = (a->_b.v.x - b->_b.v.x) * way.x + (a->_b.v.y - b->_b.v.y) * way.y;
  if (!c) {
    if (nearest - (solid ? fmax(0, toward) * h : 0) > 0.05) return;
    c = _touching[key] = [SKPhysicsContact new];
    c->_a = a, c->_z = b;
    c->_at = CGPointMake(where.x, -where.y);
    c->_away = CGVectorMake(way.x, -way.y);
    c->_from = first, c->_rows = _count - first;
    c->_still = YES;
  } else c->_still |= nearest < 0.5;
}
- (void)_apxSimulate:(double)dt {
  dt = MIN(dt, 16 * kStep) * _speed;
  [self _apxGather];
  if (!(dt > 0)) return;
  BOOL moving = NO, all = _fields.count > 0;
  for (SKPhysicsBody *b in _bodies) moving |= b.dynamic && !b.resting;
  NSMutableArray<NSArray *> *news = [NSMutableArray new];
  for (NSNumber *key in _touching.allKeys) {  // of those that left the scene nothing is said
    SKPhysicsContact *c = _touching[key];
    if ([_bodies indexOfObjectIdenticalTo:c->_a] == NSNotFound || [_bodies indexOfObjectIdenticalTo:c->_z] == NSNotFound) [_touching removeObjectForKey:key], all = YES;
  }
  if (!moving && !all) return;
  [_bodies sortUsingComparator:^(SKPhysicsBody *a, SKPhysicsBody *b) { return a->_left < b->_left ? NSOrderedAscending : a->_left > b->_left ? NSOrderedDescending : NSOrderedSame; }];
  int steps = MAX(1, MIN(16, (int)ceil(dt / kStep - 1e-6)));
  double h = dt / steps;
  for (int s = 0; s < steps; s++) {
    [_ghosts removeAllObjects];
    _count = 0;
    _overlaps.length = 0;
    double fastest = 0;
    for (SKPhysicsBody *b in _bodies) {
      if (!b.dynamic) continue;
      ApxBody *m = &b->_b;
      double push = m->light * h, gx = b.affectedByGravity && m->light ? _gravity.dx * kMetre * h : 0, gy = b.affectedByGravity && m->light ? -_gravity.dy * kMetre * h : 0;
      m->v = (ApxV2){m->v.x + b->_force.x * push + gx, m->v.y + b->_force.y * push + gy};
      m->spin += b->_torque * m->turns * h;
      [self _apxFields:b in:h];
      double slow = 1 / (1 + h * MAX(0, b.linearDamping));
      m->v = (ApxV2){m->v.x * slow, m->v.y * slow};
      m->spin /= 1 + h * MAX(0, b.angularDamping);
      fastest = fmax(fastest, hypot(m->v.x, m->v.y));
    }
    for (SKPhysicsContact *c in _touching.allValues) c->_still = NO, c->_rows = 0;
    // From left to right: a body can only touch those that begin before it ends.
    for (NSUInteger i = 0; i < _bodies.count; i++) {
      SKPhysicsBody *a = _bodies[i];
      for (NSUInteger k = i + 1; k < _bodies.count; k++) {
        SKPhysicsBody *b = _bodies[k];
        if (b->_left > a->_right + 1 + 2 * fastest * dt) break;
        if (!a.dynamic && !b.dynamic) continue;
        if (a->_number < b->_number) [self _apxMeet:a with:b in:h];
        else [self _apxMeet:b with:a in:h];
      }
    }
    for (SKPhysicsJoint *j in _joints) {
      if (![_bodies containsObject:j.bodyA] || ![_bodies containsObject:j.bodyB] || (!j.bodyA.dynamic && !j.bodyB.dynamic)) continue;
      j->_from = _count;
      [j _apxTie:self in:h];
      j->_rows = _count - j->_from;
    }
    for (int i = 0; i < 2; i++) ApxSolve(_rows.mutableBytes, _count);  // twice as many rounds, for stacks
    for (SKPhysicsJoint *j in _joints) [j _apxFelt:(const ApxRow *)_rows.bytes + j->_from in:h];
    for (SKPhysicsBody *b in _bodies) if (b.dynamic) ApxMove(&b->_b, h);
    const Overlap *o = _overlaps.bytes;
    for (NSUInteger i = 0; i < _overlaps.length / sizeof *o; i++) ApxPart(o[i].a, o[i].b, o[i].away, o[i].gap);
    for (SKPhysicsBody *b in _bodies) {
      if (!b.dynamic) continue;
      [b _apxPlace];
      b->_quiet = hypot(b->_b.v.x, b->_b.v.y) < 3 && fabs(b->_b.spin) < 0.03 ? b->_quiet + h : 0;
    }
    for (NSNumber *key in _touching.allKeys) {
      SKPhysicsContact *c = _touching[key];
      if (!c->_told) {
        const ApxRow *r = _rows.bytes;
        for (int i = 0; i < c->_rows; i++) if (!r[c->_from + i].grip) c->_hit += r[c->_from + i].sum;
        c->_told = YES;
        if ([self _apxTests:c]) [news addObject:@[c, @YES]];
      } else if (!c->_still) {
        [_touching removeObjectForKey:key];
        if ([self _apxTests:c]) [news addObject:@[c, @NO]];
      }
    }
  }
  for (SKPhysicsBody *b in _bodies) b->_force = (ApxV2){0, 0}, b->_torque = 0;
  // From the top of the tree, so that a node's parent has its new place already.
  [_bodies removeAllObjects];
  [_fields removeAllObjects];
  gather(_scene, _bodies, _fields);
  for (SKPhysicsBody *b in _bodies) [b _apxWrite];
  id<SKPhysicsContactDelegate> d = _contactDelegate;
  for (NSArray *e in news) {
    if ([e[1] boolValue]) { if ([d respondsToSelector:@selector(didBeginContact:)]) [d didBeginContact:e[0]]; }
    else if ([d respondsToSelector:@selector(didEndContact:)]) [d didEndContact:e[0]];
  }
}
- (BOOL)_apxTests:(SKPhysicsContact *)c { return (c->_a.categoryBitMask & c->_z.contactTestBitMask) || (c->_z.categoryBitMask & c->_a.contactTestBitMask); }

// ---- Fields ----
- (void)_apxFields:(SKPhysicsBody *)b in:(double)h {
  if (!_fields.count || !b->_b.light) return;
  vector_float3 all = [self _apxForceAt:CGPointMake(b->_b.at.x, -b->_b.at.y) speed:b.velocity mass:b.mass charge:b.charge mask:b.fieldBitMask dt:h];
  if (all.x || all.y) b->_quiet = 0;
  b->_b.v.x += all.x * b->_b.light * h, b->_b.v.y -= all.y * b->_b.light * h;
}
- (BOOL)_apxField:(SKFieldNode *)f holds:(CGPoint)p space:(CGT)t {
  if (!f.region || [f.region _apxInfinite]) return YES;
  return t.a * t.d - t.b * t.c && [f.region containsPoint:CGPointApplyAffineTransform(p, CGAffineTransformInvert(t))];
}
- (vector_float3)_apxForceAt:(CGPoint)p speed:(CGVector)speed mass:(double)mass charge:(double)charge mask:(uint32_t)mask dt:(double)dt {
  vector_float3 all = {0, 0, 0};
  for (SKFieldNode *f in _fields) {
    if (!(f.categoryBitMask & mask)) continue;
    CGT t = ApxSKToScene(f);
    if (![self _apxField:f holds:p space:t]) continue;
    vector_float3 v = [f _apxForceAt:p speed:speed mass:mass charge:charge dt:dt space:t];
    if (f.exclusive) { all = v; break; }
    all = all + v;
  }
  return isfinite(all.x) && isfinite(all.y) ? all : (vector_float3){0, 0, 0};
}
- (vector_float3)sampleFieldsAt:(vector_float3)at {  // what a resting body of one kilogram and one coulomb feels
  [self _apxGather];
  return [self _apxForceAt:CGPointMake(at.x, at.y) speed:CGVectorMake(0, 0) mass:1 charge:1 mask:UINT32_MAX dt:1 / 60.];
}
// UNDOCUMENTED: how fields are shown: at points of a grid a line in the way of the force, longer and redder where it is stronger.
- (void)_apxShowFields:(CGContextRef)c in:(CGRect)seen {
  [self _apxGather];
  double step = MAX(8, MAX(seen.size.width, seen.size.height) / 24);
  if (!_fields.count || !(step < 1e6)) return;
  CGContextSetLineWidth(c, MAX(1, step / 16));
  for (double y = seen.origin.y + step / 2; y < CGRectGetMaxY(seen); y += step)
    for (double x = seen.origin.x + step / 2; x < CGRectGetMaxX(seen); x += step) {
      vector_float3 f = [self _apxForceAt:CGPointMake(x, y) speed:CGVectorMake(0, 0) mass:1 charge:1 mask:UINT32_MAX dt:1 / 60.];
      double by = hypot(f.x, f.y), much = by / (by + 300);
      if (!(by > 1e-3)) continue;
      CGContextSetRGBStrokeColor(c, much, 1 - much, 0.2, 0.9);
      CGContextMoveToPoint(c, x, y), CGContextAddLineToPoint(c, x + f.x / by * step * (0.2 + 0.7 * much), y + f.y / by * step * (0.2 + 0.7 * much));
      CGContextStrokePath(c);
    }
}

// ---- What is where ----
static BOOL inside(const ApxBody *b, ApxV2 p) {
  for (int i = 0; i < b->n; i++) {
    ApxV2 u = b->corner[i], w = b->corner[(i + 1) % b->n];
    if ((w.x - u.x) * (p.y - u.y) - (w.y - u.y) * (p.x - u.x) < 0) return NO;
  }
  return b->n > 2;
}
// Where a line from p by d comes into the shape, as a part of d; -1: nowhere, or it begins inside.
static double enters(const ApxBody *b, ApxV2 p, ApxV2 d, ApxV2 *normal) {
  double in = -1, out = 1;
  for (int i = 0; i < b->n; i++) {
    ApxV2 u = b->corner[i], w = b->corner[(i + 1) % b->n], o = {w.y - u.y, u.x - w.x};
    double gap = o.x * (p.x - u.x) + o.y * (p.y - u.y), by = o.x * d.x + o.y * d.y;
    if (b->n == 2) {
      double k = by ? -gap / by : -1, ex = w.x - u.x, ey = w.y - u.y;
      double at = k >= 0 && k <= 1 ? ((p.x + k * d.x - u.x) * ex + (p.y + k * d.y - u.y) * ey) / (ex * ex + ey * ey) : -1;
      if (at < 0 || at > 1) return -1;
      *normal = gap < 0 ? (ApxV2){-o.x, -o.y} : o;
      return k;
    }
    if (!by) {
      if (gap > 0) return -1;
      continue;
    }
    double k = -gap / by;
    if (by < 0) { if (k > in) in = k, *normal = o; }
    else out = fmin(out, k);
  }
  return in >= 0 && in <= out ? in : -1;
}
- (void)enumerateBodiesAlongRayStart:(CGPoint)start end:(CGPoint)end usingBlock:(void (^)(SKPhysicsBody *, CGPoint, CGVector, BOOL *))block {
  typedef struct { double at; NSUInteger body; ApxV2 normal; } Found;
  NSMutableArray<NSValue *> *all = [NSMutableArray new];
  [self _apxGather];
  NSArray<SKPhysicsBody *> *bodies = [_bodies copy];
  for (NSUInteger i = 0; i < bodies.count; i++) {
    const ApxBody *p = bodies[i]->_parts.bytes;
    Found best = {HUGE_VAL, i};
    for (NSUInteger k = 0; k < bodies[i]->_parts.length / sizeof *p; k++) {
      ApxV2 normal = {0, 0};
      double at = enters(&p[k], (ApxV2){start.x, -start.y}, (ApxV2){end.x - start.x, start.y - end.y}, &normal);
      if (at >= 0 && at < best.at) best.at = at, best.normal = normal;
    }
    if (best.at <= 1) [all addObject:[NSValue valueWithBytes:&best objCType:@encode(Found)]];
  }
  [all sortUsingComparator:^(NSValue *a, NSValue *b) {  // the nearest first
    Found x, y;
    [a getValue:&x], [b getValue:&y];
    return x.at < y.at ? NSOrderedAscending : x.at > y.at ? NSOrderedDescending : NSOrderedSame;
  }];
  BOOL stop = NO;
  for (NSValue *v in all) {
    Found f;
    [v getValue:&f];
    double l = hypot(f.normal.x, f.normal.y) ?: 1;
    block(bodies[f.body], CGPointMake(start.x + (end.x - start.x) * f.at, start.y + (end.y - start.y) * f.at), CGVectorMake(f.normal.x / l, -f.normal.y / l), &stop);
    if (stop) return;
  }
}
- (void)enumerateBodiesAtPoint:(CGPoint)point usingBlock:(void (^)(SKPhysicsBody *, BOOL *))block {
  [self _apxGather];
  BOOL stop = NO;
  for (SKPhysicsBody *b in [_bodies copy]) {
    const ApxBody *p = b->_parts.bytes;
    for (NSUInteger i = 0; i < b->_parts.length / sizeof *p; i++)
      if (inside(&p[i], (ApxV2){point.x, -point.y})) {
        block(b, &stop);
        break;
      }
    if (stop) return;
  }
}
- (void)enumerateBodiesInRect:(CGRect)r usingBlock:(void (^)(SKPhysicsBody *, BOOL *))block {
  [self _apxGather];
  r = CGRectStandardize(r);
  ApxV2 box[4] = {{r.origin.x, -CGRectGetMaxY(r)}, {CGRectGetMaxX(r), -CGRectGetMaxY(r)}, {CGRectGetMaxX(r), -r.origin.y}, {r.origin.x, -r.origin.y}};
  BOOL stop = NO;
  for (SKPhysicsBody *b in [_bodies copy]) {
    const ApxBody *p = b->_parts.bytes;
    for (NSUInteger i = 0; i < b->_parts.length / sizeof *p; i++) {
      ApxV2 away, normal;
      ApxHit hits[2];
      BOOL in = NO;
      if (p[i].n > 2) in = ApxCollide(&p[i], box, 4, 0, &away, hits) > 0;
      else {  // an edge: an end in the box, or a way into it
        ApxBody whole = {.n = 4};
        memcpy(whole.corner, box, sizeof box);
        ApxV2 u = p[i].corner[0], w = p[i].corner[1];
        in = inside(&whole, u) || inside(&whole, w) || enters(&whole, u, (ApxV2){w.x - u.x, w.y - u.y}, &normal) >= 0;
      }
      if (!in) continue;
      block(b, &stop);
      break;
    }
    if (stop) return;
  }
}
- (SKPhysicsBody *)bodyAlongRayStart:(CGPoint)start end:(CGPoint)end {
  __block SKPhysicsBody *found = nil;
  [self enumerateBodiesAlongRayStart:start end:end usingBlock:^(SKPhysicsBody *b, CGPoint p, CGVector n, BOOL *stop) { found = b, *stop = YES; }];
  return found;
}
- (SKPhysicsBody *)bodyAtPoint:(CGPoint)p {
  __block SKPhysicsBody *found = nil;
  [self enumerateBodiesAtPoint:p usingBlock:^(SKPhysicsBody *b, BOOL *stop) { found = b, *stop = YES; }];
  return found;
}
- (SKPhysicsBody *)bodyInRect:(CGRect)r {
  __block SKPhysicsBody *found = nil;
  [self enumerateBodiesInRect:r usingBlock:^(SKPhysicsBody *b, BOOL *stop) { found = b, *stop = YES; }];
  return found;
}
- (void)_apxOutline:(CGContextRef)c {  // for a view that shows the physics
  [self _apxGather];
  CGContextSetStrokeColorWithColor(c, UIColor.cyanColor.CGColor);
  CGContextSetLineWidth(c, 1);
  for (SKPhysicsBody *b in _bodies) {
    const ApxBody *p = b->_parts.bytes;
    for (NSUInteger i = 0; i < b->_parts.length / sizeof *p; i++)
      for (int k = 0; k <= p[i].n; k++) {
        ApxV2 v = p[i].corner[k % p[i].n];
        k ? CGContextAddLineToPoint(c, v.x, -v.y) : CGContextMoveToPoint(c, v.x, -v.y);
      }
  }
  CGContextStrokePath(c);
}
@end

// ---- Joints ----
@implementation SKPhysicsJoint {
  CGVector _pull;
  CGFloat _twist;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    _bodyA = [coder decodeObjectOfClass:SKPhysicsBody.class forKey:@"bodyA"];
    _bodyB = [coder decodeObjectOfClass:SKPhysicsBody.class forKey:@"bodyB"];
    CGPoint p = [coder decodeCGPointForKey:@"p"], q = [coder decodeCGPointForKey:@"q"];
    _p = (ApxV2){p.x, p.y}, _q = (ApxV2){q.x, q.y};
    _rest = [coder decodeDoubleForKey:@"rest"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_bodyA forKey:@"bodyA"];
  [coder encodeObject:_bodyB forKey:@"bodyB"];
  [coder encodeCGPoint:CGPointMake(_p.x, _p.y) forKey:@"p"];
  [coder encodeCGPoint:CGPointMake(_q.x, _q.y) forKey:@"q"];
  [coder encodeDouble:_rest forKey:@"rest"];
}
static id join(Class class, SKPhysicsBody *a, SKPhysicsBody *b, CGPoint p, CGPoint q) {  // the anchors are in the scene
  SKPhysicsJoint *j = [class new];
  j->_bodyA = a, j->_bodyB = b;
  [a _apxRead], [b _apxRead];
  if (!a || !b) return j;
  j->_p = ApxTurned((ApxV2){p.x - a->_b.at.x, -p.y - a->_b.at.y}, -a->_b.angle);
  j->_q = ApxTurned((ApxV2){q.x - b->_b.at.x, -q.y - b->_b.at.y}, -b->_b.angle);
  j->_rest = a->_b.angle - b->_b.angle;
  return j;
}
- (ApxV2)_apxGap {  // from b's anchor to a's
  ApxV2 p = ApxTurned(_p, _bodyA->_b.angle), q = ApxTurned(_q, _bodyB->_b.angle), a = _bodyA->_b.at, b = _bodyB->_b.at;
  return (ApxV2){a.x + p.x - b.x - q.x, a.y + p.y - b.y - q.y};
}
- (void)_apxTie:(SKPhysicsWorld *)world in:(double)h {}
- (void)_apxFelt:(const ApxRow *)r in:(double)h {
  _pull = CGVectorMake(0, 0), _twist = 0;
  for (int i = 0; i < _rows; i++) {
    if (r[i].angle) _twist -= r[i].sum / h / (kMetre * kMetre);
    else _pull.dx += r[i].along.x * r[i].sum / h, _pull.dy -= r[i].along.y * r[i].sum / h;
  }
}
- (CGVector)reactionForce { return _pull; }
- (CGFloat)reactionTorque { return _twist; }
// What lies between two limits along a line, or an angle: `value` is there now, and r measures how fast it grows.
static void between(ApxRow *r, double value, double low, double high, double h) {
  r[1] = r[0];
  r[0].bias = (value - high) / h, r[0].high = 0, r[0].low = -HUGE_VAL;
  r[1].bias = (value - low) / h, r[1].low = 0, r[1].high = HUGE_VAL;
  for (int i = 0; i < 2; i++) if (i ? r[1].bias < 0 : r[0].bias > 0) r[i].bias *= 0.2;  // beyond it: softly back
}
@end

@implementation SKPhysicsJointFixed
+ (SKPhysicsJointFixed *)jointWithBodyA:(SKPhysicsBody *)a bodyB:(SKPhysicsBody *)b anchor:(CGPoint)p { return join(self, a, b, p, p); }
- (void)_apxTie:(SKPhysicsWorld *)world in:(double)h {
  ApxHoldRows([world _apxRoom:2], &self.bodyA->_b, _p, &self.bodyB->_b, _q, 0, 0, 0, false, h);
  ApxAngleRow([world _apxRoom:1], &self.bodyA->_b, &self.bodyB->_b, _rest, 0, 0, h);
}
@end
@implementation SKPhysicsJointLimit
+ (SKPhysicsJointLimit *)jointWithBodyA:(SKPhysicsBody *)a bodyB:(SKPhysicsBody *)b anchorA:(CGPoint)p anchorB:(CGPoint)q {
  SKPhysicsJointLimit *j = join(self, a, b, p, q);
  j->_maxLength = hypot(p.x - q.x, p.y - q.y);
  return j;
}
- (void)_apxTie:(SKPhysicsWorld *)world in:(double)h { ApxHoldRows([world _apxRoom:2], &self.bodyA->_b, _p, &self.bodyB->_b, _q, MAX(0, _maxLength), 0, 0, true, h); }
@end
// UNDOCUMENTED: angles are those of A as B sees it, and the motor turns A forwards.
@implementation SKPhysicsJointPin
+ (SKPhysicsJointPin *)jointWithBodyA:(SKPhysicsBody *)a bodyB:(SKPhysicsBody *)b anchor:(CGPoint)p { return join(self, a, b, p, p); }
- (void)_apxTie:(SKPhysicsWorld *)world in:(double)h {
  ApxBody *a = &self.bodyA->_b, *b = &self.bodyB->_b;
  ApxHoldRows([world _apxRoom:2], a, _p, b, _q, 0, 0, 0, false, h);
  double angle = a->angle - b->angle - _rest;  // y goes down here: forwards is less
  if (_rotationSpeed || _frictionTorque > 0) {
    ApxRow *r = [world _apxRoom:1];
    ApxAngleRow(r, a, b, 0, 0, 0, h);
    r->bias = _rotationSpeed;
    if (_frictionTorque > 0) r->high = _frictionTorque * kMetre * kMetre * h, r->low = -r->high;
  }
  if (_shouldEnableLimits) {  // after the motor, which is weaker
    ApxRow *r = [world _apxRoom:2];
    ApxAngleRow(r, a, b, 0, 0, 0, h);
    between(r, angle, -_upperAngleLimit, -_lowerAngleLimit, h);
  }
}
@end
@implementation SKPhysicsJointSliding {
  ApxV2 _axis;  // seen from B
}
+ (SKPhysicsJointSliding *)jointWithBodyA:(SKPhysicsBody *)a bodyB:(SKPhysicsBody *)b anchor:(CGPoint)p axis:(CGVector)axis {
  SKPhysicsJointSliding *j = join(self, a, b, p, p);
  double l = hypot(axis.dx, axis.dy);
  j->_axis = ApxTurned(l > 0 ? (ApxV2){axis.dx / l, -axis.dy / l} : (ApxV2){1, 0}, b ? -b->_b.angle : 0);
  return j;
}
- (void)_apxTie:(SKPhysicsWorld *)world in:(double)h {
  ApxBody *a = &self.bodyA->_b, *b = &self.bodyB->_b;
  ApxAngleRow([world _apxRoom:1], a, b, _rest, 0, 0, h);
  ApxV2 gap = [self _apxGap], along = ApxTurned(_axis, b->angle), across = {-along.y, along.x}, arm = ApxTurned(_p, a->angle);
  ApxV2 at = {a->at.x + arm.x, a->at.y + arm.y};
  ApxRow *r = [world _apxRoom:3];
  ApxTouchRows(r, a, b, across, (ApxHit){at, 0}, h);
  r[0].low = -HUGE_VAL, r[0].high = HUGE_VAL;
  r[0].bias = 0.2 * (gap.x * across.x + gap.y * across.y) / h;
  r[1] = r[2];
  if (!_shouldEnableLimits) return;
  ApxRow line[2];
  ApxTouchRows(line, a, b, along, (ApxHit){at, 0}, h);
  between(line, gap.x * along.x + gap.y * along.y, _lowerDistanceLimit, _upperDistanceLimit, h);
  r[1] = line[0], r[2] = line[1];
}
@end
@implementation SKPhysicsJointSpring {
  double _length;
}
+ (SKPhysicsJointSpring *)jointWithBodyA:(SKPhysicsBody *)a bodyB:(SKPhysicsBody *)b anchorA:(CGPoint)p anchorB:(CGPoint)q {
  SKPhysicsJointSpring *j = join(self, a, b, p, q);
  j->_length = hypot(p.x - q.x, p.y - q.y);
  return j;
}
- (void)_apxTie:(SKPhysicsWorld *)world in:(double)h { ApxHoldRows([world _apxRoom:2], &self.bodyA->_b, _p, &self.bodyB->_b, _q, _length, _frequency, _damping, false, h); }
@end
