// UIKit Dynamics: behaviors say what acts on items, an animator moves these by Physics.c and writes their centers and
// transforms once a frame until everything rests. What a magnitude, a frequency or a density of 1 is comes from
// Apple's documentation; how a snap swings, and the last digit of a path, is ours.
#include <math.h>
#import "Dynamics_Private.h"

static void flatten(NSArray<UIDynamicBehavior *> *some, NSMutableArray<UIDynamicBehavior *> *all) {
  for (UIDynamicBehavior *b in some) {
    [all addObject:b];
    flatten(b->_children, all);
  }
}
static NSArray<id<UIDynamicItem>> *apx_items(UIDynamicBehavior *b) {  // with those of its children
  NSMutableArray<UIDynamicBehavior *> *all = [NSMutableArray array];
  NSMutableArray<id<UIDynamicItem>> *items = [NSMutableArray array];
  flatten(@[ b ], all);
  for (UIDynamicBehavior *one in all) [items addObjectsFromArray:one->_all];
  return items;
}

// The corners of a path's first part, curves in pieces.
static NSArray<NSValue *> *apx_corners(UIBezierPath *path) {
  NSMutableArray<NSValue *> *all = [NSMutableArray array];
  __block CGPoint at = CGPointZero;
  __block BOOL over = NO;
  CGPathApplyWithBlock(path.CGPath, ^(const CGPathElement *e) {
    if (over || (e->type == kCGPathElementMoveToPoint && all.count > 1)) {
      over = YES;
      return;
    }
    const CGPoint *p = e->points;
    if (e->type == kCGPathElementMoveToPoint) [all removeAllObjects];
    if (e->type == kCGPathElementCloseSubpath) {
      over = YES;
      return;
    }
    if (e->type == kCGPathElementAddQuadCurveToPoint || e->type == kCGPathElementAddCurveToPoint) {
      BOOL cubic = e->type == kCGPathElementAddCurveToPoint;
      for (int i = 1; i < 8; i++) {
        double t = i / 8.0, u = 1 - t;
        double w = cubic ? u * u * u : u * u, k = cubic ? 3 * u * u * t : 2 * u * t, l = cubic ? 3 * u * t * t : t * t,
               m = cubic ? t * t * t : 0;
        CGPoint end = cubic ? p[2] : CGPointZero;
        [all addObject:@(CGPointMake(w * at.x + k * p[0].x + l * p[1].x + m * end.x,
                                     w * at.y + k * p[0].y + l * p[1].y + m * end.y))];
      }
      at = p[cubic ? 2 : 1];
    } else {
      at = p[0];
    }
    if (!all.count || !CGPointEqualToPoint(all.lastObject.CGPointValue, at)) [all addObject:@(at)];
  });
  if (all.count > 1 && CGPointEqualToPoint(all.firstObject.CGPointValue, all.lastObject.CGPointValue))
    [all removeLastObject];
  return all;
}

@implementation ApxItem
- (void)read {
  CGPoint c = _item.center;
  CGAffineTransform t = _item.transform;
  CGSize s = _item.bounds.size;
  _b.at = (ApxV2){c.x, c.y};
  _written = _b.angle = atan2(t.b, t.a);
  _upright = CGAffineTransformConcat(t, CGAffineTransformMakeRotation(-_b.angle));
  _b.n = 0;
  UIDynamicItemCollisionBoundsType type =
      [_item respondsToSelector:@selector(collisionBoundsType)] ? _item.collisionBoundsType : 0;
  if (type == UIDynamicItemCollisionBoundsTypeEllipse) {
    _b.n = APX_SHAPE;
    for (int i = 0; i < APX_SHAPE; i++) {
      double a = 2 * M_PI * i / APX_SHAPE;
      _b.shape[i] = (ApxV2){cos(a) * s.width / 2, sin(a) * s.height / 2};
    }
  } else if (type == UIDynamicItemCollisionBoundsTypePath &&
             [_item respondsToSelector:@selector(collisionBoundingPath)]) {
    [self shapeOf:_item.collisionBoundingPath];
  }
  if (!_b.n) {
    ApxV2 r[] = {{-s.width / 2, -s.height / 2}, {s.width / 2, -s.height / 2}, {s.width / 2, s.height / 2},
                 {-s.width / 2, s.height / 2}};
    memcpy(_b.shape, r, sizeof r);
    _b.n = 4;
  }
  ApxBodyMoved(&_b);
}
- (void)shapeOf:(UIBezierPath *)path {
  NSArray<NSValue *> *points = apx_corners(path);
  NSUInteger n = points.count;
  double area = 0;
  for (NSUInteger i = 0; i < n; i++) {
    CGPoint p = points[i].CGPointValue, q = points[(i + 1) % n].CGPointValue;
    area += p.x * q.y - p.y * q.x;
  }
  if (n < 3 || area == 0) return;
  _b.n = (int)MIN(n, APX_SHAPE);
  for (int i = 0; i < _b.n; i++) {
    NSUInteger k = i * n / _b.n;
    CGPoint p = points[area > 0 ? k : n - 1 - k].CGPointValue;
    _b.shape[i] = (ApxV2){p.x, p.y};
  }
}
- (void)weigh {
  CGSize s = _item.bounds.size;
  double mass = MAX(1e-4, _density * s.width * s.height / 10000);  // 1 for 100 by 100 points
  _b.light = _anchored ? 0 : 1 / mass;
  _b.turns = _anchored || _upOnly ? 0 : 12 / (mass * MAX(1, s.width * s.width + s.height * s.height));
  if (_anchored) _b.v = (ApxV2){0, 0};
  if (!_b.turns) _b.spin = 0;
}
- (void)write {
  _item.center = CGPointMake(_b.at.x, _b.at.y);
  if (fabs(_b.angle - _written) < 1e-4) return;
  _written = _b.angle;
  _item.transform = CGAffineTransformRotate(_upright, _b.angle);
}
@end

// ---- Behaviors ----
@implementation UIDynamicBehavior
- (instancetype)init {
  if ((self = [super init])) {
    _children = [NSMutableArray array];
    _all = [NSMutableArray array];
  }
  return self;
}
- (NSArray *)childBehaviors { return [_children copy]; }
- (UIDynamicAnimator *)dynamicAnimator { return _animator; }
- (void)willMoveToAnimator:(UIDynamicAnimator *)animator {
}
- (void)addChildBehavior:(UIDynamicBehavior *)b {
  if (!b || [_children containsObject:b]) return;
  [_children addObject:b];
  [b _apxMove:_animator];
  [_animator _apxWake];
}
- (void)removeChildBehavior:(UIDynamicBehavior *)b {
  if (![_children containsObject:b]) return;
  [b _apxMove:nil];
  [_children removeObject:b];
  [_animator _apxLeft:apx_items(b)];
}
- (void)_apxMove:(UIDynamicAnimator *)animator {
  if (animator == _animator) return;
  [self willMoveToAnimator:animator];
  _animator = animator;
  for (UIDynamicBehavior *b in [_children copy]) [b _apxMove:animator];
}
- (void)_apxAdd:(id<UIDynamicItem>)item {
  if (!item || [_all indexOfObjectIdenticalTo:item] != NSNotFound) return;
  [_all addObject:item];
  [_animator _apxWake];
}
- (void)_apxRemove:(id<UIDynamicItem>)item {
  if (!item) return;
  [_all removeObjectIdenticalTo:item];
  [_animator _apxLeft:@[ item ]];
}
- (void)_apxDescribe:(ApxItem *)item {
}
- (void)_apxPush:(double)h {
}
- (void)_apxRule:(double)h {
}
- (void)_apxTie:(double)h {
}
@end

#define ITEMS                                                       \
  -(NSArray *)items { return [_all copy]; }                         \
  -(void)addItem : (id<UIDynamicItem>)item { [self _apxAdd:item]; } \
  -(void)removeItem : (id<UIDynamicItem>)item { [self _apxRemove:item]; }

@implementation UIGravityBehavior {
  CGVector _g;
}
@synthesize gravityDirection = _g;
ITEMS
- (instancetype)init { return [self initWithItems:nil]; }
- (instancetype)initWithItems:(NSArray<id<UIDynamicItem>> *)items {
  if ((self = [super init])) {
    [_all addObjectsFromArray:items ?: @[]];
    _g = CGVectorMake(0, 1);
  }
  return self;
}
- (void)setGravityDirection:(CGVector)g {
  _g = g;
  [_animator _apxWake];
}
- (CGFloat)angle { return atan2(_g.dy, _g.dx); }
- (CGFloat)magnitude { return hypot(_g.dx, _g.dy); }
- (void)setAngle:(CGFloat)angle { [self setAngle:angle magnitude:self.magnitude]; }
- (void)setMagnitude:(CGFloat)magnitude { [self setAngle:self.angle magnitude:magnitude]; }
- (void)setAngle:(CGFloat)angle magnitude:(CGFloat)magnitude {
  self.gravityDirection = CGVectorMake(cos(angle) * magnitude, sin(angle) * magnitude);
}
- (void)_apxPush:(double)h {
  for (id<UIDynamicItem> item in _all) {
    ApxBody *b = &[_animator _apxOf:item]->_b;
    if (!b->light) continue;
    b->v.x += _g.dx * 1000 * h;  // points per second, each second
    b->v.y += _g.dy * 1000 * h;
  }
}
@end

@implementation UIPushBehavior {
  UIPushBehaviorMode _mode;
  CGVector _push;
  BOOL _off;
  NSMapTable *_offsets;
}
@synthesize mode = _mode, pushDirection = _push;
ITEMS
- (instancetype)init { return [self initWithItems:nil mode:UIPushBehaviorModeContinuous]; }
- (instancetype)initWithItems:(NSArray<id<UIDynamicItem>> *)items mode:(UIPushBehaviorMode)mode {
  if ((self = [super init])) {
    [_all addObjectsFromArray:items ?: @[]];
    _mode = mode;
    _offsets = [NSMapTable strongToStrongObjectsMapTable];
  }
  return self;
}
- (UIOffset)targetOffsetFromCenterForItem:(id<UIDynamicItem>)item {
  return [[_offsets objectForKey:item] UIOffsetValue];
}
- (void)setTargetOffsetFromCenter:(UIOffset)o forItem:(id<UIDynamicItem>)item {
  if (item) [_offsets setObject:[NSValue valueWithUIOffset:o] forKey:item];
  [_animator _apxWake];
}
- (BOOL)active { return !_off; }
- (void)setActive:(BOOL)on {
  _off = !on;
  [_animator _apxWake];
}
- (void)setPushDirection:(CGVector)push {
  _push = push;
  [_animator _apxWake];
}
- (CGFloat)angle { return atan2(_push.dy, _push.dx); }
- (CGFloat)magnitude { return hypot(_push.dx, _push.dy); }
- (void)setAngle:(CGFloat)angle { [self setAngle:angle magnitude:self.magnitude]; }
- (void)setMagnitude:(CGFloat)magnitude { [self setAngle:self.angle magnitude:magnitude]; }
- (void)setAngle:(CGFloat)angle magnitude:(CGFloat)magnitude {
  self.pushDirection = CGVectorMake(cos(angle) * magnitude, sin(angle) * magnitude);
}
- (void)_apxPush:(double)h {
  if (_off) return;
  double k = 100 * (_mode == UIPushBehaviorModeInstantaneous ? 1 : h);  // 1 gives a mass of 1 100 points per second
  for (id<UIDynamicItem> item in _all) {
    ApxBody *b = &[_animator _apxOf:item]->_b;
    UIOffset o = [self targetOffsetFromCenterForItem:item];
    ApxV2 arm = ApxTurned((ApxV2){o.horizontal, o.vertical}, b->angle);
    b->v.x += _push.dx * k * b->light;
    b->v.y += _push.dy * k * b->light;
    b->spin += (arm.x * _push.dy - arm.y * _push.dx) * k * b->turns;
  }
  if (_mode == UIPushBehaviorModeInstantaneous) _off = YES;
}
@end

@implementation UISnapBehavior {
  CGPoint _to;
  CGFloat _damping;
}
@synthesize snapPoint = _to, damping = _damping;
- (instancetype)init { return [self initWithItem:nil snapToPoint:CGPointZero]; }
- (instancetype)initWithItem:(id<UIDynamicItem>)item snapToPoint:(CGPoint)point {
  if ((self = [super init])) {
    if (item) [_all addObject:item];
    _to = point;
    _damping = 0.5;
  }
  return self;
}
- (void)setSnapPoint:(CGPoint)p {
  _to = p;
  [_animator _apxWake];
}
- (void)_apxTie:(double)h {
  double damping = 0.3 + 0.7 * fmin(1, fmax(0, _damping));
  for (id<UIDynamicItem> item in _all) {  // to the point, and upright
    ApxBody *b = &[_animator _apxOf:item]->_b;
    ApxHoldRows([_animator _apxRoom:2], b, (ApxV2){0, 0}, NULL, (ApxV2){_to.x, _to.y}, 0, 3, damping, false, h);
    ApxAngleRow([_animator _apxRoom:1], b, NULL, 0, 3, damping, h);
  }
}
@end

@implementation UIAttachmentBehavior {
  UIAttachmentBehaviorType _type;
  UIOffset _from, _to;
  CGPoint _anchor;
  CGFloat _length, _damping, _frequency;
  double _angle;
  BOOL _rope, _fixed;
}
@synthesize attachedBehaviorType = _type, anchorPoint = _anchor, length = _length, damping = _damping,
            frequency = _frequency;
- (NSArray *)items { return [_all copy]; }
static CGPoint spot(id<UIDynamicItem> item, UIOffset o) {  // of the item, in the reference view
  CGPoint c = item.center, p = CGPointApplyAffineTransform(CGPointMake(o.horizontal, o.vertical), item.transform);
  return CGPointMake(c.x + p.x, c.y + p.y);
}
static UIOffset away(id<UIDynamicItem> item, CGPoint p) {
  CGPoint c = item.center;
  p = CGPointApplyAffineTransform(CGPointMake(p.x - c.x, p.y - c.y), CGAffineTransformInvert(item.transform));
  return UIOffsetMake(p.x, p.y);
}
- (instancetype)init { return [self initWithItem:nil attachedToAnchor:CGPointZero]; }
- (instancetype)initWithItem:(id<UIDynamicItem>)item attachedToAnchor:(CGPoint)point {
  return [self initWithItem:item offsetFromCenter:UIOffsetZero attachedToAnchor:point];
}
- (instancetype)initWithItem:(id<UIDynamicItem>)item
            offsetFromCenter:(UIOffset)offset
            attachedToAnchor:(CGPoint)point {
  if ((self = [super init])) {
    if (item) [_all addObject:item];
    _type = UIAttachmentBehaviorTypeAnchor;
    _from = offset;
    _anchor = point;
    CGPoint p = spot(item, offset);
    _length = item ? hypot(p.x - point.x, p.y - point.y) : 0;
  }
  return self;
}
- (instancetype)initWithItem:(id<UIDynamicItem>)item1 attachedToItem:(id<UIDynamicItem>)item2 {
  return [self initWithItem:item1 offsetFromCenter:UIOffsetZero attachedToItem:item2 offsetFromCenter:UIOffsetZero];
}
- (instancetype)initWithItem:(id<UIDynamicItem>)item1
            offsetFromCenter:(UIOffset)offset1
              attachedToItem:(id<UIDynamicItem>)item2
            offsetFromCenter:(UIOffset)offset2 {
  if ((self = [super init])) {
    if (item1 && item2) [_all addObjectsFromArray:@[ item1, item2 ]];
    _type = UIAttachmentBehaviorTypeItems;
    _from = offset1;
    _to = offset2;
    CGPoint p = spot(item1, offset1), q = spot(item2, offset2);
    _length = hypot(p.x - q.x, p.y - q.y);
  }
  return self;
}
+ (instancetype)limitAttachmentWithItem:(id<UIDynamicItem>)item1
                       offsetFromCenter:(UIOffset)offset1
                         attachedToItem:(id<UIDynamicItem>)item2
                       offsetFromCenter:(UIOffset)offset2 {
  UIAttachmentBehavior *b = [[self alloc] initWithItem:item1 offsetFromCenter:offset1 attachedToItem:item2
                                      offsetFromCenter:offset2];
  b->_rope = YES;
  return b;
}
+ (instancetype)pinAttachmentWithItem:(id<UIDynamicItem>)item1
                       attachedToItem:(id<UIDynamicItem>)item2
                     attachmentAnchor:(CGPoint)point {
  return [[self alloc] initWithItem:item1 offsetFromCenter:away(item1, point) attachedToItem:item2
                   offsetFromCenter:away(item2, point)];
}
+ (instancetype)fixedAttachmentWithItem:(id<UIDynamicItem>)item1
                         attachedToItem:(id<UIDynamicItem>)item2
                       attachmentAnchor:(CGPoint)point {
  UIAttachmentBehavior *b = [self pinAttachmentWithItem:item1 attachedToItem:item2 attachmentAnchor:point];
  CGAffineTransform t = item1.transform, u = item2.transform;
  b->_fixed = YES;
  b->_angle = atan2(t.b, t.a) - atan2(u.b, u.a);
  return b;
}
#define WAKES(type, Name, field)   \
  -(void)set##Name : (type)value { \
    field = value;                 \
    [_animator _apxWake];          \
  }
WAKES(CGPoint, AnchorPoint, _anchor)
WAKES(CGFloat, Length, _length)
WAKES(CGFloat, Damping, _damping)
WAKES(CGFloat, Frequency, _frequency)
- (void)_apxTie:(double)h {
  if (_all.count < (_type == UIAttachmentBehaviorTypeItems ? 2 : 1)) return;
  ApxBody *a = &[_animator _apxOf:_all[0]]->_b,
          *b = _type == UIAttachmentBehaviorTypeItems ? &[_animator _apxOf:_all[1]]->_b : NULL;
  ApxV2 to = b ? (ApxV2){_to.horizontal, _to.vertical} : (ApxV2){_anchor.x, _anchor.y};
  ApxHoldRows([_animator _apxRoom:2], a, (ApxV2){_from.horizontal, _from.vertical}, b, to, _length, _frequency,
              _damping, _rope, h);
  if (_fixed) ApxAngleRow([_animator _apxRoom:1], a, b, _angle, _frequency, _damping, h);
}
@end

@implementation UIDynamicItemBehavior {
  CGFloat _elasticity, _friction, _density, _resistance, _angularResistance, _charge;
  BOOL _anchored, _upOnly;
  NSMapTable *_kicks;  // velocities given before there was an animator
}
@synthesize elasticity = _elasticity, friction = _friction, density = _density, resistance = _resistance,
            angularResistance = _angularResistance, charge = _charge, anchored = _anchored;
ITEMS
- (instancetype)init { return [self initWithItems:nil]; }
- (instancetype)initWithItems:(NSArray<id<UIDynamicItem>> *)items {
  if ((self = [super init])) {
    [_all addObjectsFromArray:items ?: @[]];
    _density = 1;
    _kicks = [NSMapTable strongToStrongObjectsMapTable];
  }
  return self;
}
WAKES(CGFloat, Elasticity, _elasticity)
WAKES(CGFloat, Friction, _friction)
WAKES(CGFloat, Density, _density)
WAKES(CGFloat, Resistance, _resistance)
WAKES(CGFloat, AngularResistance, _angularResistance)
WAKES(CGFloat, Charge, _charge)
WAKES(BOOL, Anchored, _anchored)
- (BOOL)allowsRotation { return !_upOnly; }
- (void)setAllowsRotation:(BOOL)on {
  _upOnly = !on;
  [_animator _apxWake];
}
- (void)_apxKick:(id<UIDynamicItem>)item by:(CGAffineTransform)v {  // tx and ty along, a around
  if (!item) return;
  if (_animator) {
    ApxBody *b = &[_animator _apxOf:item]->_b;
    b->v.x += v.tx, b->v.y += v.ty, b->spin += v.a;
    [_animator _apxWake];
    return;
  }
  NSValue *before = [_kicks objectForKey:item];
  CGAffineTransform w = before ? before.CGAffineTransformValue : CGAffineTransformMake(0, 0, 0, 0, 0, 0);
  [_kicks setObject:[NSValue valueWithCGAffineTransform:CGAffineTransformMake(v.a + w.a, 0, 0, 0, v.tx + w.tx,
                                                                              v.ty + w.ty)]
             forKey:item];
}
- (void)addLinearVelocity:(CGPoint)v forItem:(id<UIDynamicItem>)item {
  [self _apxKick:item by:CGAffineTransformMake(0, 0, 0, 0, v.x, v.y)];
}
- (void)addAngularVelocity:(CGFloat)v forItem:(id<UIDynamicItem>)item {
  [self _apxKick:item by:CGAffineTransformMake(v, 0, 0, 0, 0, 0)];
}
- (CGPoint)linearVelocityForItem:(id<UIDynamicItem>)item {
  if (!_animator || !item) return CGPointZero;
  ApxV2 v = [_animator _apxOf:item]->_b.v;
  return CGPointMake(v.x, v.y);
}
- (CGFloat)angularVelocityForItem:(id<UIDynamicItem>)item {
  return _animator && item ? [_animator _apxOf:item]->_b.spin : 0;
}
- (void)_apxMove:(UIDynamicAnimator *)animator {
  [super _apxMove:animator];
  if (!animator) return;
  for (id<UIDynamicItem> item in _all) {
    NSValue *v = [_kicks objectForKey:item];
    if (v) [self _apxKick:item by:v.CGAffineTransformValue];
  }
  [_kicks removeAllObjects];
}
- (void)_apxDescribe:(ApxItem *)item {
  if ([_all indexOfObjectIdenticalTo:item->_item] == NSNotFound) return;
  item->_b.elasticity = _elasticity;
  item->_b.friction = _friction;
  item->_density = _density;
  item->_resistance = _resistance;
  item->_angularResistance = _angularResistance;
  item->_charge = _charge;
  item->_anchored = _anchored;
  item->_upOnly = _upOnly;
}
@end

// ---- Collisions ----
@interface ApxWall : NSObject {
 @package
  id<NSCopying> _name;
  UIBezierPath *_path;
  NSArray<NSValue *> *_corners;
  BOOL _closed;
}
@end
@implementation ApxWall
@end
@interface ApxContact : NSObject {
 @package
  id<UIDynamicItem> _item, _other;
  ApxWall *_wall;
  BOOL _still;
}
@end
@implementation ApxContact
@end

@implementation UICollisionBehavior {
  NSMutableArray<ApxWall *> *_walls;
  NSMutableDictionary<NSString *, ApxContact *> *_touching;
  UICollisionBehaviorMode _collides;
  BOOL _inside;
  UIEdgeInsets _insets;
  ApxWall *_bounds;
  __weak id<UICollisionBehaviorDelegate> _told;
}
@synthesize collisionMode = _collides, translatesReferenceBoundsIntoBoundary = _inside, collisionDelegate = _told;
ITEMS
- (instancetype)init { return [self initWithItems:nil]; }
- (instancetype)initWithItems:(NSArray<id<UIDynamicItem>> *)items {
  if ((self = [super init])) {
    [_all addObjectsFromArray:items ?: @[]];
    _walls = [NSMutableArray array];
    _touching = [NSMutableDictionary dictionary];
    _collides = UICollisionBehaviorModeEverything;
    _bounds = [ApxWall new];
    _bounds->_closed = YES;
  }
  return self;
}
WAKES(UICollisionBehaviorMode, CollisionMode, _collides)
- (void)setTranslatesReferenceBoundsIntoBoundary:(BOOL)on {
  _inside = on;
  _insets = UIEdgeInsetsZero;
  [_animator _apxWake];
}
- (void)setTranslatesReferenceBoundsIntoBoundaryWithInsets:(UIEdgeInsets)insets {
  _inside = YES;
  _insets = insets;
  [_animator _apxWake];
}
- (ApxWall *)_apxWall:(id)name {
  for (ApxWall *w in _walls)
    if ([(id)w->_name isEqual:name]) return w;
  return nil;
}
- (void)addBoundaryWithIdentifier:(id<NSCopying>)name forPath:(UIBezierPath *)path {
  [self removeBoundaryWithIdentifier:name];
  ApxWall *w = [ApxWall new];
  w->_name = [(id)name copy];
  w->_path = [path copy];
  w->_corners = apx_corners(path);
  __block BOOL closed = NO;
  CGPathApplyWithBlock(path.CGPath, ^(const CGPathElement *e) { closed |= e->type == kCGPathElementCloseSubpath; });
  w->_closed = closed;
  [_walls addObject:w];
  [_animator _apxWake];
}
- (void)addBoundaryWithIdentifier:(id<NSCopying>)name fromPoint:(CGPoint)p toPoint:(CGPoint)q {
  UIBezierPath *path = [UIBezierPath bezierPath];
  [path moveToPoint:p];
  [path addLineToPoint:q];
  [self addBoundaryWithIdentifier:name forPath:path];
}
- (UIBezierPath *)boundaryWithIdentifier:(id<NSCopying>)name {
  ApxWall *w = [self _apxWall:name];
  return w ? w->_path : nil;
}
- (void)removeBoundaryWithIdentifier:(id<NSCopying>)name {
  ApxWall *w = [self _apxWall:name];
  if (w) [_walls removeObjectIdenticalTo:w];
  [_animator _apxWake];
}
- (NSArray *)boundaryIdentifiers {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxWall *w in _walls) [all addObject:(id)w->_name];
  return all;
}
- (void)removeAllBoundaries {
  [_walls removeAllObjects];
  [_animator _apxWake];
}
- (void)_apxItem:(ApxItem *)a hits:(const ApxV2 *)shape n:(int)n of:(ApxItem *)b wall:(ApxWall *)wall in:(double)h {
  ApxV2 away;
  ApxHit hits[2];
  double speed = hypot(a->_b.v.x, a->_b.v.y) + (b ? hypot(b->_b.v.x, b->_b.v.y) : 0);
  int count = ApxCollide(&a->_b, shape, n, 1 + speed * h, &away, hits);
  if (!count) return;
  ApxV2 other = b ? b->_b.v : (ApxV2){0, 0};
  double toward = (other.x - a->_b.v.x) * away.x + (other.y - a->_b.v.y) * away.y, least = HUGE_VAL;
  CGPoint at = CGPointZero;
  for (int i = 0; i < count; i++) {
    ApxTouchRows([_animator _apxRoom:2], &a->_b, b ? &b->_b : NULL, away, hits[i], h);
    [_animator _apxApart:a from:b along:away gap:hits[i].gap];
    if (hits[i].gap < least) least = hits[i].gap, at = CGPointMake(hits[i].at.x, hits[i].at.y);
  }
  NSString *key = [NSString stringWithFormat:@"%p %p", (id)a->_item, b ? (id)b->_item : (id)wall];
  ApxContact *c = _touching[key];
  if (c) c->_still |= least < 1;
  if (c || least - toward * h > 0.05) return;
  c = _touching[key] = [ApxContact new];
  c->_item = a->_item;
  c->_other = b ? b->_item : nil;
  c->_wall = wall;
  c->_still = YES;
  __weak UICollisionBehavior *weak = self;
  [_animator _apxAfter:^{
    UICollisionBehavior *me = weak;
    id<UICollisionBehaviorDelegate> d = me ? me->_told : nil;
    if (c->_other) {
      if ([d respondsToSelector:@selector(collisionBehavior:beganContactForItem:withItem:atPoint:)])
        [d collisionBehavior:me beganContactForItem:c->_item withItem:c->_other atPoint:at];
    } else if ([d respondsToSelector:@selector(collisionBehavior:
                                         beganContactForItem:withBoundaryIdentifier:atPoint:)]) {
      [d collisionBehavior:me beganContactForItem:c->_item withBoundaryIdentifier:c->_wall->_name atPoint:at];
    }
  }];
}
- (void)_apxTie:(double)h {
  for (NSString *key in _touching) _touching[key]->_still = NO;
  if (_inside) {
    CGRect r = UIEdgeInsetsInsetRect([_animator _apxBounds], _insets);
    _bounds->_corners = @[
      @(r.origin), @(CGPointMake(CGRectGetMaxX(r), r.origin.y)), @(CGPointMake(CGRectGetMaxX(r), CGRectGetMaxY(r))),
      @(CGPointMake(r.origin.x, CGRectGetMaxY(r)))
    ];
  }
  NSArray<ApxWall *> *walls = !(_collides & UICollisionBehaviorModeBoundaries) ? @[]
                              : _inside ? [_walls arrayByAddingObject:_bounds] : _walls;
  for (NSUInteger i = 0; i < _all.count; i++) {
    ApxItem *a = [_animator _apxOf:_all[i]];
    for (ApxWall *w in walls) {
      NSUInteger n = w->_corners.count;
      for (NSUInteger k = 0; k + (w->_closed ? 0 : 1) < n; k++) {
        CGPoint p = w->_corners[k].CGPointValue, q = w->_corners[(k + 1) % n].CGPointValue;
        ApxV2 line[2] = {{p.x, p.y}, {q.x, q.y}};
        [self _apxItem:a hits:line n:2 of:nil wall:w in:h];
      }
    }
    if (!(_collides & UICollisionBehaviorModeItems)) continue;
    for (NSUInteger k = i + 1; k < _all.count; k++) {
      ApxItem *b = [_animator _apxOf:_all[k]];
      double far = hypot(a->_b.at.x - b->_b.at.x, a->_b.at.y - b->_b.at.y);
      double by = 1 + h * (hypot(a->_b.v.x, a->_b.v.y) + hypot(b->_b.v.x, b->_b.v.y));
      if (far < a->_b.reach + b->_b.reach + by) [self _apxItem:a hits:b->_b.corner n:b->_b.n of:b wall:nil in:h];
    }
  }
  for (NSString *key in _touching.allKeys) {
    ApxContact *c = _touching[key];
    if (c->_still) continue;
    [_touching removeObjectForKey:key];
    __weak UICollisionBehavior *weak = self;
    [_animator _apxAfter:^{
      UICollisionBehavior *me = weak;
      id<UICollisionBehaviorDelegate> d = me ? me->_told : nil;
      if (c->_other) {
        if ([d respondsToSelector:@selector(collisionBehavior:endedContactForItem:withItem:)])
          [d collisionBehavior:me endedContactForItem:c->_item withItem:c->_other];
      } else if ([d respondsToSelector:@selector(collisionBehavior:endedContactForItem:withBoundaryIdentifier:)]) {
        [d collisionBehavior:me endedContactForItem:c->_item withBoundaryIdentifier:c->_wall->_name];
      }
    }];
  }
}
@end

// ---- The animator ----
@interface ApxDynamicsDriver : NSObject {  // a display link keeps its target
 @package
  __weak UIDynamicAnimator *_animator;
}
@end
@implementation ApxDynamicsDriver
- (void)frame:(CADisplayLink *)link {
  UIDynamicAnimator *a = _animator;
  if (a) [a _apxFrame:link];
  else [link invalidate];
}
@end
typedef struct { __unsafe_unretained ApxItem *a, *b; ApxV2 away; double gap; } Overlap;

@implementation UIDynamicAnimator {
  __weak UIView *_view;
  __weak UICollectionViewLayout *_layout;
  NSMutableArray<UIDynamicBehavior *> *_behaviors;
  CFMutableDictionaryRef _known;  // item: ApxItem
  NSMutableArray<dispatch_block_t> *_after;
  NSMutableData *_rows, *_overlaps;
  int _count;
  CADisplayLink *_link;
  double _elapsed, _quiet, _last, _began;
  BOOL _changed;
  __weak id<UIDynamicAnimatorDelegate> _told;
}
@synthesize referenceView = _view, elapsedTime = _elapsed, delegate = _told;
- (instancetype)init { return [self initWithReferenceView:nil]; }
- (instancetype)initWithReferenceView:(UIView *)view {
  if ((self = [super init])) {
    _view = view;
    _behaviors = [NSMutableArray array];
    _known = CFDictionaryCreateMutable(NULL, 0, NULL, &kCFTypeDictionaryValueCallBacks);
    _after = [NSMutableArray array];
    _rows = [NSMutableData data];
    _overlaps = [NSMutableData data];
  }
  return self;
}
- (instancetype)initWithCollectionViewLayout:(UICollectionViewLayout *)layout {
  if ((self = [self initWithReferenceView:nil])) _layout = layout;
  return self;
}
- (void)dealloc {
  [_link invalidate];
  for (UIDynamicBehavior *b in _behaviors) [b _apxMove:nil];
  CFRelease(_known);
}
- (NSArray *)behaviors { return [_behaviors copy]; }
- (BOOL)isRunning { return _link != nil; }
- (CGRect)_apxBounds {
  return _layout ? (CGRect){CGPointZero, _layout.collectionViewContentSize} : _view.bounds;
}
- (void)addBehavior:(UIDynamicBehavior *)b {
  if (!b || [_behaviors indexOfObjectIdenticalTo:b] != NSNotFound) return;
  if (b->_animator) [NSException raise:NSInvalidArgumentException format:@"%@ is already in an animator", b];
  [_behaviors addObject:b];
  [b _apxMove:self];
  [self _apxWake];
}
- (void)removeBehavior:(UIDynamicBehavior *)b {
  if ([_behaviors indexOfObjectIdenticalTo:b] == NSNotFound) return;
  [b _apxMove:nil];
  [_behaviors removeObjectIdenticalTo:b];
  [self _apxLeft:apx_items(b)];
}
- (void)removeAllBehaviors {
  for (UIDynamicBehavior *b in self.behaviors) [self removeBehavior:b];
}
// Items that no behavior here has any more are the app's again at once: one that comes back begins where it is then.
- (void)_apxLeft:(NSArray<id<UIDynamicItem>> *)items {
  NSMutableArray<UIDynamicBehavior *> *all = [NSMutableArray array];
  flatten(_behaviors, all);
  for (id<UIDynamicItem> item in items) {
    BOOL had = NO;
    for (UIDynamicBehavior *b in all)
      if ((had = [b->_all indexOfObjectIdenticalTo:item] != NSNotFound)) break;
    if (!had) CFDictionaryRemoveValue(_known, (__bridge void *)item);
  }
  [self _apxWake];
}
- (ApxItem *)_apxOf:(id<UIDynamicItem>)item {
  ApxItem *known = (__bridge id)CFDictionaryGetValue(_known, (__bridge void *)item);
  if (known) return known;
  known = [ApxItem new];
  known->_item = item;
  known->_density = 1;
  [known read];
  [known weigh];
  CFDictionarySetValue(_known, (__bridge void *)item, (__bridge void *)known);
  return known;
}
- (NSArray<ApxItem *> *)_apxKnown { return [(__bridge NSDictionary *)_known allValues]; }
- (NSArray<id<UIDynamicItem>> *)itemsInRect:(CGRect)rect {
  NSMutableArray *found = [NSMutableArray array];
  if (_changed) [self _apxGather];
  for (ApxItem *i in [self _apxKnown]) {
    CGRect box = CGRectNull;
    for (int k = 0; k < i->_b.n; k++)
      box = CGRectUnion(box, CGRectMake(i->_b.corner[k].x, i->_b.corner[k].y, 0, 0));
    if (CGRectIntersectsRect(box, rect)) [found addObject:i->_item];
  }
  return found;
}
- (void)updateItemUsingCurrentState:(id<UIDynamicItem>)item {
  ApxItem *i = item ? (__bridge id)CFDictionaryGetValue(_known, (__bridge void *)item) : nil;
  if (!i) return;
  [i read];
  [self _apxWake];
}
// The items of all behaviors, and what these say of them.
- (NSArray<UIDynamicBehavior *> *)_apxGather {
  NSMutableArray<UIDynamicBehavior *> *all = [NSMutableArray array];
  flatten(_behaviors, all);
  if (!_changed) return all;
  _changed = NO;
  NSMutableSet *wanted = [NSMutableSet set];
  for (UIDynamicBehavior *b in all)
    for (id<UIDynamicItem> item in b->_all) [wanted addObject:[self _apxOf:item]];
  for (ApxItem *i in [self _apxKnown]) {
    if (![wanted containsObject:i]) {
      CFDictionaryRemoveValue(_known, (__bridge void *)i->_item);
      continue;
    }
    i->_b.elasticity = i->_b.friction = i->_resistance = i->_angularResistance = i->_charge = 0;
    i->_density = 1;
    i->_anchored = i->_upOnly = NO;
    for (UIDynamicBehavior *b in all) [b _apxDescribe:i];
    [i weigh];
  }
  return all;
}
- (void)_apxWake {
  _changed = YES;
  _quiet = 0;
  if (_link || !_behaviors.count) return;
  id<UIDynamicAnimatorDelegate> d = _told;
  if ([d respondsToSelector:@selector(dynamicAnimatorWillResume:)]) [d dynamicAnimatorWillResume:self];
  ApxDynamicsDriver *driver = [ApxDynamicsDriver new];
  driver->_animator = self;
  _link = [CADisplayLink displayLinkWithTarget:driver selector:@selector(frame:)];
  _link->_apxFinite = YES;
  _began = _last = apx_now();
  [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}
- (void)_apxAfter:(dispatch_block_t)block { [_after addObject:block]; }
- (ApxRow *)_apxRoom:(int)rows {  // cleared: one that nothing is written to does nothing
  NSUInteger all = (_count + rows) * sizeof(ApxRow);
  if (_rows.length < all) _rows.length = all * 2;
  ApxRow *r = (ApxRow *)_rows.mutableBytes + _count;
  static ApxBody nobody;
  for (int i = 0; i < rows; i++) r[i] = (ApxRow){.a = &nobody};
  _count += rows;
  return r;
}
- (void)_apxApart:(ApxItem *)a from:(ApxItem *)b along:(ApxV2)away gap:(double)gap {
  if (gap < 0) [_overlaps appendBytes:&(Overlap){a, b, away, gap} length:sizeof(Overlap)];
}
- (void)_apxFrame:(CADisplayLink *)link {
  double now = apx_now(), time = ApxAnimScale > 0 ? fmin(0.25, (now - _last) / ApxAnimScale) : 20;
  _last = now;
  if (now - _began > 5) _link->_apxFinite = NO;  // what falls or swings for ever is nothing to wait for
  if (time <= 0) return;
  int steps = (int)ceil(time * 240);
  double h = time / steps;
  NSArray<UIDynamicBehavior *> *all = [self _apxGather];
  NSArray<ApxItem *> *items = [self _apxKnown];
  for (int s = 0; s < steps && _quiet < 0.25; s++) {
    for (UIDynamicBehavior *b in all) [b _apxPush:h];
    for (UIDynamicBehavior *b in all) [b _apxRule:h];
    for (ApxItem *i in items) {
      double k = 1 / (1 + h * i->_resistance);
      i->_b.v = (ApxV2){i->_b.v.x * k, i->_b.v.y * k};
      i->_b.spin /= 1 + h * i->_angularResistance;
    }
    _count = 0;
    _overlaps.length = 0;
    for (UIDynamicBehavior *b in all) [b _apxTie:h];
    ApxSolve(_rows.mutableBytes, _count);
    BOOL still = YES;
    for (ApxItem *i in items) {
      ApxMove(&i->_b, h);
      still &= hypot(i->_b.v.x, i->_b.v.y) < 2 && fabs(i->_b.spin) < 0.02;
    }
    const Overlap *o = _overlaps.bytes;
    for (NSUInteger k = 0; k < _overlaps.length / sizeof *o; k++)
      ApxPart(&o[k].a->_b, o[k].b ? &o[k].b->_b : NULL, o[k].away, o[k].gap);
    for (ApxItem *i in items) ApxBodyMoved(&i->_b);
    _elapsed += h;
    _quiet = still ? _quiet + h : 0;
  }
  [UIView performWithoutAnimation:^{
    for (ApxItem *i in items) [i write];
  }];
  [_layout invalidateLayout];
  for (UIDynamicBehavior *b in all)
    if (b.action) b.action();
  NSArray<dispatch_block_t> *after = [_after copy];
  [_after removeAllObjects];
  for (dispatch_block_t block in after) block();
  if (_quiet < 0.25 && _behaviors.count) return;
  [_link invalidate];
  _link = nil;
  if (!_behaviors.count) CFDictionaryRemoveAllValues(_known);
  id<UIDynamicAnimatorDelegate> d = _told;
  if ([d respondsToSelector:@selector(dynamicAnimatorDidPause:)]) [d dynamicAnimatorDidPause:self];
}
- (UICollectionViewLayoutAttributes *)_apxAttributes:(UICollectionElementCategory)category
                                                kind:(NSString *)kind
                                                  at:(NSIndexPath *)path {
  if (_changed) [self _apxGather];
  for (ApxItem *i in [self _apxKnown]) {
    UICollectionViewLayoutAttributes *a = (id)i->_item;
    if (![a isKindOfClass:[UICollectionViewLayoutAttributes class]]) continue;
    if (a.representedElementCategory != category) continue;
    if ([a.indexPath isEqual:path] && (!kind || [a.representedElementKind isEqualToString:kind])) return a;
  }
  return nil;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForCellAtIndexPath:(NSIndexPath *)path {
  return [self _apxAttributes:UICollectionElementCategoryCell kind:nil at:path];
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind
                                                                     atIndexPath:(NSIndexPath *)path {
  return [self _apxAttributes:UICollectionElementCategorySupplementaryView kind:kind at:path];
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForDecorationViewOfKind:(NSString *)kind
                                                                  atIndexPath:(NSIndexPath *)path {
  return [self _apxAttributes:UICollectionElementCategoryDecorationView kind:kind at:path];
}
@end
@implementation UIView (UIDynamics)
@end
@implementation UICollectionViewLayoutAttributes (UIDynamics)
@end
