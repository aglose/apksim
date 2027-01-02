// What moves in a scene: the shape and the mass of a node. The rows of dynamics/Physics.c do the rest, see SKPhysics.m.
#import "SpriteKit_Private.h"
#include <stdatomic.h>

// `area` is documented to be in square metres of 150 points. UNDOCUMENTED: speeds, forces and impulses are in points here,
// so that an impulse of one gives one kilogram the speed of one point per second; turning forces are in metres.
static const double kMetre = 150;
enum { kMostShapes = 4096 };
static CGFloat side(ApxV2 a, ApxV2 b, ApxV2 c) { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x); }

// ---- Shapes from paths ----
static NSData *cornersOf(CGPathRef path, BOOL *closed) {  // curves as eight lines; only the first part of the path
  NSMutableData *all = [NSMutableData new];
  __block BOOL done = NO, shut = NO;
  __block CGPoint last = CGPointZero;
  if (path) CGPathApplyWithBlock(path, ^(const CGPathElement *e) {
    if (done || all.length > kMostShapes * sizeof(ApxV2)) return;
    if (e->type == kCGPathElementCloseSubpath) { done = shut = YES; return; }
    if (e->type == kCGPathElementMoveToPoint && all.length) { done = YES; return; }
    int n = e->type == kCGPathElementAddQuadCurveToPoint ? 2 : e->type == kCGPathElementAddCurveToPoint ? 3 : 1;
    const CGPoint *q = e->points;
    for (int i = n == 1 ? 8 : 1; i <= 8; i++) {
      double t = i / 8., u = 1 - t;
      CGPoint p = n == 1 ? q[0] : n == 2 ? CGPointMake(u * u * last.x + 2 * u * t * q[0].x + t * t * q[1].x, u * u * last.y + 2 * u * t * q[0].y + t * t * q[1].y)
                                         : CGPointMake(u * u * u * last.x + 3 * u * u * t * q[0].x + 3 * u * t * t * q[1].x + t * t * t * q[2].x,
                                                       u * u * u * last.y + 3 * u * u * t * q[0].y + 3 * u * t * t * q[1].y + t * t * t * q[2].y);
      const ApxV2 *had = all.bytes;
      NSUInteger count = all.length / sizeof(ApxV2);
      ApxV2 v = {p.x, p.y};
      if (isfinite(v.x) && isfinite(v.y) && (!count || hypot(had[count - 1].x - v.x, had[count - 1].y - v.y) > 1e-3)) [all appendBytes:&v length:sizeof v];
    }
    last = q[n - 1];
  });
  ApxV2 *p = all.mutableBytes;
  NSUInteger n = all.length / sizeof(ApxV2);
  if (n > 2 && hypot(p[0].x - p[n - 1].x, p[0].y - p[n - 1].y) < 1e-3) all.length -= sizeof(ApxV2), shut = YES;
  if (closed) *closed = shut;
  return all;
}
static int byPlace(const void *a, const void *b) {
  const ApxV2 *p = a, *q = b;
  return p->x < q->x ? -1 : p->x > q->x ? 1 : p->y < q->y ? -1 : p->y > q->y;
}
// The convex shape around points, counterclockwise as y goes up, with at most as many corners as a shape may have.
static ApxShape around(const ApxV2 *given, NSUInteger n) {
  ApxShape s = {0};
  ApxV2 *p = malloc((n + 1) * sizeof *p), *hull = malloc((2 * n + 2) * sizeof *hull);
  if (n > 2 && p && hull) {
    memcpy(p, given, n * sizeof *p);
    qsort(p, n, sizeof *p, byPlace);
    long k = 0;
    for (long i = 0; i < (long)n; i++) {
      while (k > 1 && side(hull[k - 2], hull[k - 1], p[i]) <= 0) k--;
      hull[k++] = p[i];
    }
    for (long i = (long)n - 2, low = k + 1; i >= 0; i--) {
      while (k >= low && side(hull[k - 2], hull[k - 1], p[i]) <= 0) k--;
      hull[k++] = p[i];
    }
    k--;
    while (k > APX_SHAPE) {  // the corner that matters least goes
      long least = 0;
      double small = HUGE_VAL;
      for (long i = 0; i < k; i++) {
        double a = side(hull[(i + k - 1) % k], hull[i], hull[(i + 1) % k]);
        if (a < small) small = a, least = i;
      }
      memmove(hull + least, hull + least + 1, (k - least - 1) * sizeof *hull);
      k--;
    }
    if (k > 2) s.n = (int)k, memcpy(s.p, hull, k * sizeof *hull);
  }
  free(p), free(hull);
  return s;
}
static ApxShape edge(ApxV2 a, ApxV2 b) { return (ApxShape){2, {a, b}}; }

@implementation SKPhysicsBody {
  CGFloat _density;
  __weak SKNode *_node;
  double _sx, _sy, _way;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (NSArray *)_apxKeys {
  return @[@"affectedByGravity", @"allowsRotation", @"dynamic", @"density", @"friction", @"restitution", @"linearDamping", @"angularDamping", @"categoryBitMask",
           @"collisionBitMask", @"contactTestBitMask", @"fieldBitMask", @"usesPreciseCollisionDetection", @"charge", @"pinned"];
}
- (instancetype)init { return [self _apxInit:nil surface:-1]; }
- (instancetype)_apxInit:(NSMutableData *)shapes surface:(double)surface __attribute__((objc_method_family(init))) {
  if (!(self = [super init])) return nil;
  static _Atomic uint32_t numbers;
  _number = ++numbers;
  _shapes = shapes ?: [NSMutableData new];
  if (_shapes.length > kMostShapes * sizeof(ApxShape)) _shapes.length = kMostShapes * sizeof(ApxShape);
  _affectedByGravity = _allowsRotation = YES;
  _friction = _restitution = 0.2;
  _linearDamping = _angularDamping = 0.1;
  _categoryBitMask = _collisionBitMask = _fieldBitMask = UINT32_MAX;
  _density = 1;
  // The area, its centre and how far it is spread around that.
  const ApxShape *s = _shapes.bytes;
  double all = 0, x = 0, y = 0, spread = 0;
  for (NSUInteger i = 0; i < _shapes.length / sizeof *s; i++)
    for (int k = 0; s[i].n > 2 && k < s[i].n; k++) {
      ApxV2 a = s[i].p[k], b = s[i].p[(k + 1) % s[i].n];
      double c = a.x * b.y - a.y * b.x;
      all += c / 2, x += (a.x + b.x) * c / 6, y += (a.y + b.y) * c / 6;
      spread += c * (a.x * a.x + a.x * b.x + b.x * b.x + a.y * a.y + a.y * b.y + b.y * b.y) / 12;
    }
  if (all > 0) {
    _centre = (ApxV2){x / all, y / all};
    _roundness = MAX(1e-6, spread / all - _centre.x * _centre.x - _centre.y * _centre.y);
  }
  _surface = surface > 0 ? surface : all;
  _dynamic = _surface > 0;
  return self;
}
static SKPhysicsBody *with(ApxShape s, double surface) { return [[SKPhysicsBody alloc] _apxInit:s.n ? [NSMutableData dataWithBytes:&s length:sizeof s] : nil surface:surface]; }
- (id)copyWithZone:(NSZone *)zone {
  SKPhysicsBody *b = [[SKPhysicsBody alloc] _apxInit:[_shapes mutableCopy] surface:_surface];
  ApxSKCopy(self, b);
  b->_b.v = _b.v, b->_b.spin = _b.spin;
  return b;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSData *shapes = [coder decodeObjectOfClass:NSData.class forKey:@"shapes"];
  NSMutableData *good = [NSMutableData new];
  const ApxShape *s = shapes.bytes;
  for (NSUInteger i = 0; i < shapes.length / sizeof *s; i++) if (s[i].n >= 2 && s[i].n <= APX_SHAPE) [good appendBytes:&s[i] length:sizeof *s];
  if ((self = [self _apxInit:good surface:[coder decodeDoubleForKey:@"surface"]])) ApxSKDecode(self, coder);
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_shapes forKey:@"shapes"];
  [coder encodeDouble:_surface forKey:@"surface"];
  ApxSKEncode(self, coder);
}

+ (SKPhysicsBody *)bodyWithCircleOfRadius:(CGFloat)r { return [self bodyWithCircleOfRadius:r center:CGPointZero]; }
+ (SKPhysicsBody *)bodyWithCircleOfRadius:(CGFloat)r center:(CGPoint)c {
  ApxShape s = {APX_SHAPE};
  for (int i = 0; i < APX_SHAPE; i++) s.p[i] = (ApxV2){c.x + r * cos(2 * M_PI * i / APX_SHAPE - M_PI_2), c.y + r * sin(2 * M_PI * i / APX_SHAPE - M_PI_2)};
  return with(s, M_PI * r * r);
}
+ (SKPhysicsBody *)bodyWithRectangleOfSize:(CGSize)size { return [self bodyWithRectangleOfSize:size center:CGPointZero]; }
+ (SKPhysicsBody *)bodyWithRectangleOfSize:(CGSize)size center:(CGPoint)c {
  double w = fabs(size.width) / 2, h = fabs(size.height) / 2;
  return with((ApxShape){4, {{c.x - w, c.y - h}, {c.x + w, c.y - h}, {c.x + w, c.y + h}, {c.x - w, c.y + h}}}, 0);
}
+ (SKPhysicsBody *)bodyWithPolygonFromPath:(CGPathRef)path {  // documented to be convex: it is made so
  NSData *p = cornersOf(path, NULL);
  return with(around(p.bytes, p.length / sizeof(ApxV2)), 0);
}
+ (SKPhysicsBody *)bodyWithBodies:(NSArray<SKPhysicsBody *> *)bodies {
  NSMutableData *all = [NSMutableData new];
  double surface = 0;
  for (SKPhysicsBody *b in bodies) [all appendData:b->_shapes], surface += b->_surface;
  return [[self alloc] _apxInit:all surface:surface];
}
+ (SKPhysicsBody *)bodyWithTexture:(SKTexture *)texture size:(CGSize)size { return [self bodyWithTexture:texture alphaThreshold:0.1 size:size]; }
// The opaque pixels, in bands of rows: each band is the convex shape around its own.
+ (SKPhysicsBody *)bodyWithTexture:(SKTexture *)texture alphaThreshold:(float)threshold size:(CGSize)size {
  NSMutableData *shapes = [NSMutableData new];
  CGImageRef image = texture.CGImage;
  CGFloat scale = 1;
  enum { kGrid = 64, kBands = 8 };
  CGImageRef small = image ? ApxSKPicture(CGRectMake(0, 0, kGrid, kGrid), &scale, ^(CGContextRef c) { CGContextDrawImage(c, CGRectMake(0, 0, kGrid, kGrid), image); }) : NULL;
  NSData *pixels = small ? CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(small))) : nil;
  size_t row = small ? CGImageGetBytesPerRow(small) : 0;
  CGImageRelease(small);
  if (pixels.length >= row * kGrid && row) for (int band = 0; band < kBands; band++) {
    ApxV2 p[kGrid / kBands * 4];
    int n = 0;
    for (int y = band * kGrid / kBands; y < (band + 1) * kGrid / kBands; y++) {
      const uint8_t *q = (const uint8_t *)pixels.bytes + y * row;
      int from = 0, to = kGrid;
      while (from < kGrid && q[from * 4 + 3] <= threshold * 255) from++;
      while (to > from && q[(to - 1) * 4 + 3] <= threshold * 255) to--;
      if (from >= to) continue;
      double l = (from / (double)kGrid - 0.5) * size.width, r = (to / (double)kGrid - 0.5) * size.width;
      double top = (0.5 - y / (double)kGrid) * size.height, bottom = (0.5 - (y + 1) / (double)kGrid) * size.height;
      p[n++] = (ApxV2){l, top}, p[n++] = (ApxV2){r, top}, p[n++] = (ApxV2){l, bottom}, p[n++] = (ApxV2){r, bottom};
    }
    ApxShape s = around(p, n);
    if (s.n) [shapes appendBytes:&s length:sizeof s];
  }
  return [[self alloc] _apxInit:shapes surface:0];
}
static SKPhysicsBody *edges(CGPathRef path, BOOL loop) {
  NSData *data = cornersOf(path, NULL);
  const ApxV2 *p = data.bytes;
  NSUInteger n = data.length / sizeof *p;
  NSMutableData *all = [NSMutableData new];
  for (NSUInteger i = 0; i + (loop ? 0 : 1) < n && n > 1; i++) {
    ApxShape s = edge(p[i], p[(i + 1) % n]);
    [all appendBytes:&s length:sizeof s];
  }
  return [[SKPhysicsBody alloc] _apxInit:all surface:0];
}
+ (SKPhysicsBody *)bodyWithEdgeLoopFromRect:(CGRect)r { return edges([UIBezierPath bezierPathWithRect:r].CGPath, YES); }
+ (SKPhysicsBody *)bodyWithEdgeFromPoint:(CGPoint)a toPoint:(CGPoint)b { return with(edge((ApxV2){a.x, a.y}, (ApxV2){b.x, b.y}), 0); }
+ (SKPhysicsBody *)bodyWithEdgeLoopFromPath:(CGPathRef)path { return edges(path, YES); }
+ (SKPhysicsBody *)bodyWithEdgeChainFromPath:(CGPathRef)path {
  BOOL closed = NO;
  cornersOf(path, &closed);
  return edges(path, closed);
}

// ---- What it is made of ----
#define SET(type, name, set) - (void)set:(type)v { _##name = v, _quiet = 0; }
SET(BOOL, affectedByGravity, setAffectedByGravity)
SET(BOOL, allowsRotation, setAllowsRotation)
SET(uint32_t, categoryBitMask, setCategoryBitMask)
SET(uint32_t, collisionBitMask, setCollisionBitMask)
SET(uint32_t, contactTestBitMask, setContactTestBitMask)
SET(uint32_t, fieldBitMask, setFieldBitMask)
SET(BOOL, pinned, setPinned)
SET(CGFloat, charge, setCharge)
- (void)setDynamic:(BOOL)on { _dynamic = on && _surface > 0, _quiet = 0; }  // an edge never moves
- (CGFloat)area { return _surface / (kMetre * kMetre); }
- (CGFloat)density { return _density; }
- (void)setDensity:(CGFloat)d { _density = MAX(1e-9, d), _quiet = 0; }
- (CGFloat)mass { return _density * self.area; }
- (void)setMass:(CGFloat)m { if (_surface > 0) self.density = m / self.area; }
- (SKNode *)node { return _node; }
- (void)setNode:(SKNode *)node { _node = node, _last = (CGT){0}, _quiet = 0; }
- (CGVector)velocity { return CGVectorMake(_b.v.x, -_b.v.y); }
- (void)setVelocity:(CGVector)v { if (isfinite(v.dx) && isfinite(v.dy)) _b.v = (ApxV2){v.dx, -v.dy}, _quiet = 0; }
- (CGFloat)angularVelocity { return -_b.spin; }
- (void)setAngularVelocity:(CGFloat)s { if (isfinite(s)) _b.spin = -s, _quiet = 0; }
- (BOOL)isResting { return _quiet >= 0.5; }
- (void)setResting:(BOOL)on {
  _quiet = on ? 1 : 0;
  if (on) _b.v = (ApxV2){0, 0}, _b.spin = 0;
}
- (void)applyForce:(CGVector)f { if (_dynamic) _force.x += f.dx, _force.y -= f.dy, _quiet = 0; }
- (void)applyTorque:(CGFloat)t { if (_dynamic) _torque -= t * kMetre * kMetre, _quiet = 0; }
- (void)applyForce:(CGVector)f atPoint:(CGPoint)p {
  if (!_dynamic) return;
  [self _apxRead];
  [self applyForce:f];
  _torque += (p.x - _b.at.x) * -f.dy - (-p.y - _b.at.y) * f.dx;
}
- (void)applyImpulse:(CGVector)i {
  double m = self.mass;
  if (_dynamic && !_pinned && m > 0) _b.v.x += i.dx / m, _b.v.y -= i.dy / m, _quiet = 0;
}
- (void)_apxSpin:(double)i { if (_dynamic && _allowsRotation && self.mass > 0) _b.spin += i / (self.mass * _roundness), _quiet = 0; }
- (void)applyAngularImpulse:(CGFloat)i { [self _apxSpin:-i * kMetre * kMetre]; }
- (void)applyImpulse:(CGVector)i atPoint:(CGPoint)p {
  [self _apxRead];
  [self applyImpulse:i];
  [self _apxSpin:(p.x - _b.at.x) * -i.dy - (-p.y - _b.at.y) * i.dx];
}
- (NSArray *)joints {
  NSMutableArray *mine = [NSMutableArray new];
  for (SKPhysicsJoint *j in [_node.scene.physicsWorld _apxJoints]) if (j.bodyA == self || j.bodyB == self) [mine addObject:j];
  return mine;
}
- (NSArray *)allContactedBodies { return [_node.scene.physicsWorld _apxTouching:self] ?: @[]; }

// ---- Between the node and the body ----
- (void)_apxRead {
  SKNode *node = _node;
  if (!node) return;
  double m = _dynamic ? self.mass : 0;
  _b.light = m > 0 && !_pinned ? 1 / m : 0;
  _b.turns = m > 0 && _allowsRotation ? 1 / (m * _roundness) : 0;
  _b.elasticity = _restitution, _b.friction = _friction;
  if (!_dynamic) _b.v = (ApxV2){0, 0}, _b.spin = 0;
  if (_pinned) _b.v = (ApxV2){0, 0};
  if (!_allowsRotation) _b.spin = 0;
  CGT t = ApxSKToScene(node);
  if (_parts && CGAffineTransformEqualToTransform(t, _last)) return;
  double sx = hypot(t.a, t.b), sy = sx ? (t.a * t.d - t.b * t.c) / sx : 0;
  const ApxShape *s = _shapes.bytes;
  NSUInteger count = _shapes.length / sizeof *s;
  if (!_parts || fabs(sx - _sx) > 1e-9 || fabs(sy - _sy) > 1e-9) {
    _sx = sx, _sy = sy;
    _parts = [NSMutableData dataWithLength:count * sizeof(ApxBody)];
    ApxBody *b = _parts.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) {
      b[i].n = s[i].n;
      // Counterclockwise with y going up is clockwise with y going down, unless the node is a mirror.
      for (int k = 0; k < s[i].n; k++) {
        ApxV2 p = s[i].p[sx * sy > 0 ? s[i].n - 1 - k : k];
        b[i].shape[k] = (ApxV2){(p.x - _centre.x) * sx, -(p.y - _centre.y) * sy};
      }
    }
  }
  CGPoint at = CGPointApplyAffineTransform(CGPointMake(_centre.x, _centre.y), t);
  if (!isfinite(at.x) || !isfinite(at.y)) return;
  _way = atan2(t.b, t.a);
  _b.at = (ApxV2){at.x, -at.y};
  _b.angle = -_way;
  _last = t;
  _quiet = 0;
  [self _apxPlace];
}
- (void)_apxPlace {
  _left = _top = HUGE_VAL, _right = _bottom = -HUGE_VAL;
  ApxBody *p = _parts.mutableBytes;
  for (NSUInteger i = 0; i < _parts.length / sizeof *p; i++) {
    p[i].at = _b.at, p[i].angle = _b.angle, p[i].v = _b.v;
    ApxBodyMoved(&p[i]);
    for (int k = 0; k < p[i].n; k++) {
      ApxV2 c = p[i].corner[k];
      _left = fmin(_left, c.x), _right = fmax(_right, c.x), _top = fmin(_top, c.y), _bottom = fmax(_bottom, c.y);
    }
  }
}
- (void)_apxWrite {
  SKNode *node = _node;
  if (!node || !_dynamic) return;
  if (!isfinite(_b.at.x + _b.at.y + _b.angle)) {  // thrown out of the world: it stays where it was
    _b.v = (ApxV2){0, 0}, _b.spin = 0, _last = (CGT){0};
    return;
  }
  double c = cos(-_b.angle), s = sin(-_b.angle), x = _centre.x * _sx, y = _centre.y * _sy;
  CGPoint at = CGPointMake(_b.at.x - (x * c - y * s), -_b.at.y - (x * s + y * c));
  CGT up = ApxSKToScene(node.parent);
  if (up.a * up.d - up.b * up.c) at = CGPointApplyAffineTransform(at, CGAffineTransformInvert(up));
  CGPoint was = node.position;
  double turn = -_b.angle - _way;
  if (hypot(at.x - was.x, at.y - was.y) > 1e-3) node.position = at;
  if (fabs(turn) > 1e-5) node.zRotation += turn, _way += turn;
  _last = ApxSKToScene(node);
}
@end
