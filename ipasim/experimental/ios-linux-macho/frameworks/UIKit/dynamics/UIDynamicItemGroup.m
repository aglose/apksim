// Several items that move as one stiff thing. For collisions the group is the tight outline around the corners of all
// its items: UNDOCUMENTED, and what lies between them counts as inside.
#import "Dynamics_Private.h"

@implementation UIDynamicItemGroup {
  NSArray<id<UIDynamicItem>> *_items;
  NSMutableArray<NSValue *> *_centers, *_turns;  // of the items, from the group's center, before _transform
  NSMutableArray<NSValue *> *_corners;           // of all, likewise
  CGPoint _center;
  CGRect _bounds;
  CGAffineTransform _transform;
}
- (instancetype)init { return [self initWithItems:@[]]; }
- (instancetype)initWithItems:(NSArray<id<UIDynamicItem>> *)items {
  if ((self = [super init])) {
    _items = [items copy];
    for (id item in _items)
      if ([item isKindOfClass:UIDynamicItemGroup.class])
        [NSException raise:NSInvalidArgumentException format:@"A group cannot contain another group"];
    [self _apxTake];
  }
  return self;
}
- (NSArray *)items { return _items; }
- (void)_apxTake {  // the group as its items lie now
  _centers = [NSMutableArray array];
  _turns = [NSMutableArray array];
  _corners = [NSMutableArray array];
  _transform = CGAffineTransformIdentity;
  CGRect all = CGRectNull;
  for (id<UIDynamicItem> item in _items) {
    CGPoint c = item.center;
    CGSize s = item.bounds.size;
    CGAffineTransform t = item.transform;
    [_centers addObject:@(c)];
    [_turns addObject:[NSValue valueWithCGAffineTransform:t]];
    for (int k = 0; k < 4; k++) {
      CGPoint p = CGPointApplyAffineTransform(
          CGPointMake((k & 1 ? 0.5 : -0.5) * s.width, (k & 2 ? 0.5 : -0.5) * s.height), t);
      p.x += c.x, p.y += c.y;
      [_corners addObject:@(p)];
      all = CGRectUnion(all, (CGRect){p, CGSizeZero});
    }
  }
  if (CGRectIsNull(all)) all = CGRectZero;
  _center = CGPointMake(CGRectGetMidX(all), CGRectGetMidY(all));
  _bounds = (CGRect){CGPointZero, all.size};
  for (NSMutableArray<NSValue *> *some in @[ _centers, _corners ])
    for (NSUInteger i = 0; i < some.count; i++) {
      CGPoint p = some[i].CGPointValue;
      some[i] = @(CGPointMake(p.x - _center.x, p.y - _center.y));
    }
}
- (CGPoint)_apxPlace:(NSUInteger)i {
  CGPoint p = CGPointApplyAffineTransform(_centers[i].CGPointValue, _transform);
  return CGPointMake(p.x + _center.x, p.y + _center.y);
}
- (void)_apxPut {
  for (NSUInteger i = 0; i < _items.count; i++) {
    _items[i].center = [self _apxPlace:i];
    _items[i].transform = CGAffineTransformConcat(_turns[i].CGAffineTransformValue, _transform);
  }
}
- (void)_apxLook {  // the app may have moved an item
  for (NSUInteger i = 0; i < _items.count; i++) {
    CGPoint is = _items[i].center, was = [self _apxPlace:i];
    if (fabs(is.x - was.x) + fabs(is.y - was.y) < 0.01) continue;
    [self _apxTake];
    return;
  }
}
- (CGPoint)center {
  [self _apxLook];
  return _center;
}
- (void)setCenter:(CGPoint)center {
  [self _apxLook];
  _center = center;
  [self _apxPut];
}
- (CGRect)bounds {
  [self _apxLook];
  return _bounds;
}
- (CGAffineTransform)transform { return _transform; }
- (void)setTransform:(CGAffineTransform)t {
  [self _apxLook];
  _transform = t;
  [self _apxPut];
}
- (UIDynamicItemCollisionBoundsType)collisionBoundsType { return UIDynamicItemCollisionBoundsTypePath; }
- (UIBezierPath *)collisionBoundingPath {
  NSArray<NSValue *> *sorted = [_corners sortedArrayUsingComparator:^(NSValue *a, NSValue *b) {
    CGPoint p = a.CGPointValue, q = b.CGPointValue;
    double d = p.x == q.x ? p.y - q.y : p.x - q.x;
    return d < 0 ? NSOrderedAscending : d > 0 ? NSOrderedDescending : NSOrderedSame;
  }];
  NSMutableArray<NSValue *> *hull = [NSMutableArray array];
  for (int side = 0; side < 2; side++) {
    NSUInteger base = hull.count;
    for (NSValue *v in side ? sorted.reverseObjectEnumerator.allObjects : sorted) {
      CGPoint r = v.CGPointValue;
      while (hull.count >= base + 2) {
        CGPoint p = hull[hull.count - 2].CGPointValue, q = hull.lastObject.CGPointValue;
        if ((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) > 0) break;
        [hull removeLastObject];
      }
      [hull addObject:v];
    }
    if (hull.count) [hull removeLastObject];  // the first of the other side
  }
  UIBezierPath *path = [UIBezierPath bezierPath];
  for (NSValue *v in hull) {
    if (path.empty) [path moveToPoint:v.CGPointValue];
    else [path addLineToPoint:v.CGPointValue];
  }
  if (hull.count) [path closePath];
  return path;
}
@end
