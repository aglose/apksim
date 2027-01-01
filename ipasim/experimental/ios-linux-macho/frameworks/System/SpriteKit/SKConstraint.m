// Limits for nodes, regions, and values that change along a line of time.
#import "SpriteKit_Private.h"

@implementation SKRange
APX_VALUE(@"lowerLimit", @"upperLimit")
- (instancetype)initWithLowerLimit:(CGFloat)low upperLimit:(CGFloat)high {
  if ((self = [super init])) _lowerLimit = low, _upperLimit = high;
  return self;
}
- (instancetype)init { return [self initWithLowerLimit:-INFINITY upperLimit:INFINITY]; }
+ (instancetype)rangeWithLowerLimit:(CGFloat)low upperLimit:(CGFloat)high { return [[self alloc] initWithLowerLimit:low upperLimit:high]; }
+ (instancetype)rangeWithValue:(CGFloat)v variance:(CGFloat)by { return [self rangeWithLowerLimit:v - by upperLimit:v + by]; }
+ (instancetype)rangeWithNoLimits { return [self new]; }
+ (instancetype)rangeWithLowerLimit:(CGFloat)low { return [self rangeWithLowerLimit:low upperLimit:INFINITY]; }
+ (instancetype)rangeWithUpperLimit:(CGFloat)high { return [self rangeWithLowerLimit:-INFINITY upperLimit:high]; }
+ (instancetype)rangeWithConstantValue:(CGFloat)v { return [self rangeWithLowerLimit:v upperLimit:v]; }
@end
static double within(SKRange *r, double v) { return r ? MAX(r.lowerLimit, MIN(r.upperLimit, v)) : v; }

@implementation SKReachConstraints
APX_VALUE(@"lowerAngleLimit", @"upperAngleLimit")
- (instancetype)initWithLowerAngleLimit:(CGFloat)low upperAngleLimit:(CGFloat)high {
  if ((self = [super init])) _lowerAngleLimit = low, _upperAngleLimit = high;
  return self;
}
- (instancetype)init { return [self initWithLowerAngleLimit:0 upperAngleLimit:2 * M_PI]; }
@end

typedef NS_ENUM(NSInteger, ApxLimit) { ApxLimitPosition, ApxLimitTurn, ApxLimitAim, ApxLimitDistance };
@interface SKConstraint ()
@property (nonatomic) NSInteger _apxKind;
@property (nonatomic, strong) SKRange *_apxFirst, *_apxSecond;
@property (nonatomic) CGPoint _apxPoint;
@property (nonatomic, strong) SKNode *_apxNode;  // that the point is in
@end
@implementation SKConstraint
APX_VALUE(@"_apxKind", @"_apxFirst", @"_apxSecond", @"_apxPoint", @"_apxNode", @"referenceNode", @"enabled")
- (instancetype)init {
  if ((self = [super init])) _enabled = YES;
  return self;
}
static id limit(Class class, ApxLimit kind, SKRange *a, SKRange *b, CGPoint p, SKNode *node) {
  SKConstraint *c = [class new];
  c._apxKind = kind, c._apxFirst = a, c._apxSecond = b, c._apxPoint = p, c._apxNode = node;
  return c;
}
+ (instancetype)positionX:(SKRange *)x Y:(SKRange *)y { return limit(self, ApxLimitPosition, x, y, CGPointZero, nil); }
+ (instancetype)positionX:(SKRange *)x { return [self positionX:x Y:nil]; }
+ (instancetype)positionY:(SKRange *)y { return [self positionX:nil Y:y]; }
+ (instancetype)zRotation:(SKRange *)r { return limit(self, ApxLimitTurn, r, nil, CGPointZero, nil); }
+ (instancetype)orientToPoint:(CGPoint)p inNode:(SKNode *)node offset:(SKRange *)r { return limit(self, ApxLimitAim, r, nil, p, node); }
+ (instancetype)orientToNode:(SKNode *)node offset:(SKRange *)r { return [self orientToPoint:CGPointZero inNode:node offset:r]; }
+ (instancetype)orientToPoint:(CGPoint)p offset:(SKRange *)r { return [self orientToPoint:p inNode:nil offset:r]; }
+ (instancetype)distance:(SKRange *)r toPoint:(CGPoint)p inNode:(SKNode *)node { return limit(self, ApxLimitDistance, r, nil, p, node); }
+ (instancetype)distance:(SKRange *)r toNode:(SKNode *)node { return [self distance:r toPoint:CGPointZero inNode:node]; }
+ (instancetype)distance:(SKRange *)r toPoint:(CGPoint)p { return [self distance:r toPoint:p inNode:nil]; }
- (void)_apxApplyTo:(SKNode *)node {
  SKNode *parent = node.parent, *space = _referenceNode ?: parent;
  if (!_enabled || !parent) return;
  if (__apxKind == ApxLimitPosition) {
    CGPoint p = space == parent ? node.position : [space convertPoint:node.position fromNode:parent], q = {within(__apxFirst, p.x), within(__apxSecond, p.y)};
    if (!CGPointEqualToPoint(p, q)) node.position = space == parent ? q : [space convertPoint:q toNode:parent];
    return;
  }
  double turn = node.zRotation;
  if (__apxKind == ApxLimitTurn) {
    double other = 0;
    if (space != parent) {
      CGT a = ApxSKToScene(parent), b = ApxSKToScene(space);
      other = atan2(a.b, a.a) - atan2(b.b, b.a);
    }
    double to = within(__apxFirst, turn + other) - other;
    if (to != turn) node.zRotation = to;
    return;
  }
  CGPoint p = __apxNode ? [parent convertPoint:__apxPoint fromNode:__apxNode] : space == parent ? __apxPoint : [parent convertPoint:__apxPoint fromNode:space], at = node.position;
  double dx = p.x - at.x, dy = p.y - at.y, far = hypot(dx, dy);
  if (__apxKind == ApxLimitDistance) {
    double to = within(__apxFirst, far);
    if (to == far || !isfinite(to)) return;
    if (!far) dx = -1, far = 1;
    node.position = CGPointMake(p.x - dx / far * to, p.y - dy / far * to);
    return;
  }
  if (!far) return;
  double aim = atan2(dy, dx), off = remainder(turn - aim, 2 * M_PI), to = within(__apxFirst, off);
  if (to != off) node.zRotation = turn + to - off;
}
@end

// ---- Regions ----
@implementation SKRegion {
  int _kind;  // 0: a path; 1: everywhere; 2: not in _a; 3: in _a, not in _b; 4: in both; 5: in one of them
  CGPathRef _path;
  SKRegion *_a, *_b;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)dealloc { CGPathRelease(_path); }
+ (instancetype)infiniteRegion {
  SKRegion *r = [self new];
  r->_kind = 1;
  return r;
}
- (instancetype)initWithPath:(CGPathRef)path {
  if ((self = [super init])) _path = path ? CGPathCreateCopy(path) : NULL;
  return self;
}
- (instancetype)initWithSize:(CGSize)s { return [self initWithPath:[UIBezierPath bezierPathWithRect:CGRectMake(-s.width / 2, -s.height / 2, s.width, s.height)].CGPath]; }
- (instancetype)initWithRadius:(float)r { return [self initWithPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r, -r, 2 * r, 2 * r)].CGPath]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super init])) return nil;
  _kind = [coder decodeIntForKey:@"kind"];
  UIBezierPath *path = [coder decodeObjectOfClass:UIBezierPath.class forKey:@"path"];
  _path = path ? CGPathCreateCopy(path.CGPath) : NULL;
  _a = [coder decodeObjectOfClass:SKRegion.class forKey:@"a"], _b = [coder decodeObjectOfClass:SKRegion.class forKey:@"b"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInt:_kind forKey:@"kind"];
  if (_path) [coder encodeObject:[UIBezierPath bezierPathWithCGPath:_path] forKey:@"path"];
  [coder encodeObject:_a forKey:@"a"];
  [coder encodeObject:_b forKey:@"b"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }  // it never changes
static SKRegion *of(int kind, SKRegion *a, SKRegion *b) {
  SKRegion *r = [SKRegion new];
  r->_kind = kind, r->_a = a, r->_b = b;
  return r;
}
- (instancetype)inverseRegion { return of(2, self, nil); }
- (instancetype)regionByDifferenceFromRegion:(SKRegion *)r { return of(3, self, r); }
- (instancetype)regionByIntersectionWithRegion:(SKRegion *)r { return of(4, self, r); }
- (instancetype)regionByUnionWithRegion:(SKRegion *)r { return of(5, self, r); }
- (CGPathRef)path { return _path; }
- (BOOL)_apxInfinite { return _kind == 1; }
- (BOOL)containsPoint:(CGPoint)p {
  switch (_kind) {
    case 0: return _path && CGPathContainsPoint(_path, NULL, p, false);
    case 1: return YES;
    case 2: return ![_a containsPoint:p];
    case 3: return [_a containsPoint:p] && ![_b containsPoint:p];
    case 4: return [_a containsPoint:p] && [_b containsPoint:p];
  }
  return [_a containsPoint:p] || [_b containsPoint:p];
}
@end

// ---- Values along a line of time ----
@implementation SKKeyframeSequence {
  NSMutableArray *_values;
  NSMutableArray<NSNumber *> *_times;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { return [self initWithKeyframeValues:@[] times:@[]]; }
- (instancetype)initWithCapacity:(NSUInteger)n { return [self init]; }
- (instancetype)initWithKeyframeValues:(NSArray *)values times:(NSArray<NSNumber *> *)times {
  if ((self = [super init])) {
    NSUInteger n = MIN(values.count, times.count);
    _values = [[values subarrayWithRange:NSMakeRange(0, n)] mutableCopy] ?: [NSMutableArray new];
    _times = [[times subarrayWithRange:NSMakeRange(0, n)] mutableCopy] ?: [NSMutableArray new];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *kinds = [NSSet setWithObjects:NSArray.class, NSNumber.class, UIColor.class, NSValue.class, CIVector.class, SKTexture.class, nil];
  NSArray *values = [coder decodeObjectOfClasses:kinds forKey:@"values"], *times = [coder decodeObjectOfClasses:kinds forKey:@"times"];
  BOOL good = [values isKindOfClass:NSArray.class] && [times isKindOfClass:NSArray.class];
  for (id t in good ? times : @[]) good &= [t isKindOfClass:NSNumber.class];
  if ((self = [self initWithKeyframeValues:good ? values : @[] times:good ? times : @[]]))
    _interpolationMode = [coder decodeIntegerForKey:@"interpolationMode"], _repeatMode = [coder decodeIntegerForKey:@"repeatMode"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_values forKey:@"values"];
  [coder encodeObject:_times forKey:@"times"];
  [coder encodeInteger:_interpolationMode forKey:@"interpolationMode"];
  [coder encodeInteger:_repeatMode forKey:@"repeatMode"];
}
- (id)copyWithZone:(NSZone *)zone {
  SKKeyframeSequence *s = [[self.class alloc] initWithKeyframeValues:_values times:_times];
  s.interpolationMode = _interpolationMode, s.repeatMode = _repeatMode;
  return s;
}
- (NSUInteger)count { return _values.count; }
- (void)addKeyframeValue:(id)v time:(CGFloat)t {  // after all that are not later
  NSUInteger i = _times.count;
  while (i && _times[i - 1].doubleValue > t) i--;
  [_values insertObject:v atIndex:i];
  [_times insertObject:@(t) atIndex:i];
}
- (void)removeKeyframeAtIndex:(NSUInteger)i { [_values removeObjectAtIndex:i], [_times removeObjectAtIndex:i]; }
- (void)removeLastKeyframe { if (_values.count) [self removeKeyframeAtIndex:_values.count - 1]; }
- (void)setKeyframeValue:(id)v forIndex:(NSUInteger)i { _values[i] = v; }
- (void)setKeyframeTime:(CGFloat)t forIndex:(NSUInteger)i { [self setKeyframeValue:_values[i] time:t forIndex:i]; }
- (void)setKeyframeValue:(id)v time:(CGFloat)t forIndex:(NSUInteger)i {
  [self removeKeyframeAtIndex:i];
  [self addKeyframeValue:v time:t];
}
- (CGFloat)getKeyframeTimeForIndex:(NSUInteger)i { return _times[i].doubleValue; }
- (id)getKeyframeValueForIndex:(NSUInteger)i { return _values[i]; }

static int numbersOf(id v, double out[4]) {
  if ([v isKindOfClass:UIColor.class]) {
    CGFloat c[4] = {0};
    [v getRed:c green:c + 1 blue:c + 2 alpha:c + 3];
    for (int i = 0; i < 4; i++) out[i] = c[i];
    return 4;
  }
  if ([v isKindOfClass:NSNumber.class]) return out[0] = [v doubleValue], 1;
  if (![v isKindOfClass:CIVector.class]) return 0;
  int n = MIN(4, (int)[v count]);
  for (int i = 0; i < n; i++) out[i] = [v valueAtIndex:i];
  return n;
}
- (id)sampleAtTime:(CGFloat)t {
  NSUInteger n = _values.count;
  if (!n) return nil;
  double first = _times[0].doubleValue, last = _times[n - 1].doubleValue;
  if (_repeatMode == SKRepeatModeLoop && last > first) t = first + (t - first) - floor((t - first) / (last - first)) * (last - first);
  if (n == 1 || !(t > first)) return _values[0];
  if (t >= last) return _values[n - 1];
  NSUInteger i = 1;
  while (_times[i].doubleValue <= t) i++;
  double from = _times[i - 1].doubleValue, u = (t - from) / (_times[i].doubleValue - from), v[4][4], out[4];
  id near[4] = {_values[i > 1 ? i - 2 : 0], _values[i - 1], _values[i], _values[i + 1 < n ? i + 1 : i]};
  if (_interpolationMode == SKInterpolationModeStep) return near[1];
  int parts = numbersOf(near[1], v[1]);
  for (int k = 0; k < 4; k++) if (numbersOf(near[k], v[k]) != parts || !parts) return near[1];
  for (int k = 0; k < parts; k++) {
    double a = v[1][k], b = v[2][k];
    out[k] = _interpolationMode == SKInterpolationModeLinear ? a + (b - a) * u
        : a + 0.5 * u * (b - v[0][k] + u * (2 * v[0][k] - 5 * a + 4 * b - v[3][k] + u * (3 * (a - b) + v[3][k] - v[0][k])));
  }
  if ([near[1] isKindOfClass:UIColor.class]) return [UIColor colorWithRed:out[0] green:out[1] blue:out[2] alpha:out[3]];
  if ([near[1] isKindOfClass:NSNumber.class]) return @(out[0]);
  CGFloat list[4] = {out[0], out[1], out[2], out[3]};
  return [CIVector vectorWithValues:list count:parts];
}
@end
