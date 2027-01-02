// The parts of a view by name. UNDOCUMENTED: where the region of a bar is, and how thick; here it begins at the safe area's edge, goes from side to side of the
// safe area, and is 44 points thick unless the app says it.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

@interface UIViewLayoutRegion ()
- (instancetype)_apxInitKind:(int)kind __attribute__((objc_method_family(init)));
@end
@implementation UIViewLayoutRegion {
  int _kind;             // 0 safe area, 1 margins, 2 readable, 3 a bar
  NSUInteger _edge;      // one bit: UIRectEdge's
  BOOL _directional;     // left and right are leading and trailing
  double _extent;
}
- (instancetype)_apxInitKind:(int)kind {
  if ((self = [super init])) _kind = kind;
  return self;
}
static UIViewLayoutRegion *region(int kind) { return [[UIViewLayoutRegion alloc] _apxInitKind:kind]; }
static UIViewLayoutRegion *bar(NSUInteger edge, BOOL directional, double extent) {
  if (!edge || edge > UIRectEdgeRight || edge & (edge - 1)) [NSException raise:NSInvalidArgumentException format:@"A layout region for a bar is on one edge, not %lu", (unsigned long)edge];
  UIViewLayoutRegion *r = region(3);
  r->_edge = edge, r->_directional = directional, r->_extent = isfinite(extent) ? fmax(0, extent) : 44;
  return r;
}
+ (UIViewLayoutRegion *)layoutRegionForBarOnEdge:(UIRectEdge)edge { return bar(edge, NO, 44); }
+ (UIViewLayoutRegion *)layoutRegionForBarOnEdge:(UIRectEdge)edge extent:(CGFloat)extent { return bar(edge, NO, extent); }
+ (UIViewLayoutRegion *)layoutRegionForBarOnDirectionalEdge:(NSDirectionalRectEdge)edge { return bar(edge, YES, 44); }
+ (UIViewLayoutRegion *)layoutRegionForBarOnDirectionalEdge:(NSDirectionalRectEdge)edge extent:(CGFloat)extent { return bar(edge, YES, extent); }
+ (UIViewLayoutRegion *)marginsLayoutRegionWithCornerAdaptation:(UIViewLayoutRegionAdaptivityAxis)axis { return region(1); }
+ (UIViewLayoutRegion *)readableContentLayoutRegionWithCornerAdaptation:(UIViewLayoutRegionAdaptivityAxis)axis { return region(2); }
+ (UIViewLayoutRegion *)safeAreaLayoutRegionWithCornerAdaptation:(UIViewLayoutRegionAdaptivityAxis)axis { return region(0); }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)_apxKey { return [NSString stringWithFormat:@"%d %lu %d %g", _kind, (unsigned long)_edge, _directional, _extent]; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[UIViewLayoutRegion class]] && [[self _apxKey] isEqual:[o _apxKey]]; }
- (NSUInteger)hash { return [self _apxKey].hash; }

static NSUInteger edgeIn(UIViewLayoutRegion *r, UIView *v) {  // of the screen
  BOOL turned = r->_directional && v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
  return !turned ? r->_edge : r->_edge == UIRectEdgeLeft ? UIRectEdgeRight : r->_edge == UIRectEdgeRight ? UIRectEdgeLeft : r->_edge;
}
- (UILayoutGuide *)_apxGuideIn:(UIView *)v {
  if (_kind < 3) return _kind == 0 ? v.safeAreaLayoutGuide : _kind == 1 ? v.layoutMarginsGuide : v.readableContentGuide;
  static char all;
  NSMutableDictionary<NSString *, UILayoutGuide *> *guides = objc_getAssociatedObject(v, &all);
  if (!guides) objc_setAssociatedObject(v, &all, guides = [NSMutableDictionary dictionary], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  UILayoutGuide *g = guides[[self _apxKey]];
  if (g.owningView == v) return g;
  g = guides[[self _apxKey]] = [UILayoutGuide new];
  [v addLayoutGuide:g];
  UILayoutGuide *safe = v.safeAreaLayoutGuide;
  // A bar's leading edge is one of the constraints' own, so that it follows a change of the direction.
  NSMutableArray *k = [NSMutableArray array];
  BOOL flat = _edge == UIRectEdgeTop || _edge == UIRectEdgeBottom;
  [k addObject:flat ? [g.heightAnchor constraintEqualToConstant:_extent] : [g.widthAnchor constraintEqualToConstant:_extent]];
  if (flat || _edge == UIRectEdgeLeft) [k addObject:_directional ? [g.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor] : [g.leftAnchor constraintEqualToAnchor:safe.leftAnchor]];
  if (flat || _edge == UIRectEdgeRight) [k addObject:_directional ? [g.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor] : [g.rightAnchor constraintEqualToAnchor:safe.rightAnchor]];
  if (!flat || _edge == UIRectEdgeTop) [k addObject:[g.topAnchor constraintEqualToAnchor:safe.topAnchor]];
  if (!flat || _edge == UIRectEdgeBottom) [k addObject:[g.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]];
  [NSLayoutConstraint activateConstraints:k];
  return g;
}
- (UIEdgeInsets)_apxInsetsIn:(UIView *)v {
  if (_kind == 1) return v.layoutMargins;
  UIEdgeInsets i = v.safeAreaInsets;
  CGSize s = v.bounds.size;
  if (_kind == 2) {
    CGRect r = v.readableContentGuide.layoutFrame, b = v.bounds;
    return UIEdgeInsetsMake(CGRectGetMinY(r) - CGRectGetMinY(b), CGRectGetMinX(r) - CGRectGetMinX(b), CGRectGetMaxY(b) - CGRectGetMaxY(r), CGRectGetMaxX(b) - CGRectGetMaxX(r));
  }
  if (_kind == 3) {
    NSUInteger edge = edgeIn(self, v);
    if (edge == UIRectEdgeTop) i.bottom = s.height - i.top - _extent;
    if (edge == UIRectEdgeBottom) i.top = s.height - i.bottom - _extent;
    if (edge == UIRectEdgeLeft) i.right = s.width - i.left - _extent;
    if (edge == UIRectEdgeRight) i.left = s.width - i.right - _extent;
  }
  return i;
}
@end

@implementation UIView (UIViewLayoutRegion)
- (UILayoutGuide *)layoutGuideForLayoutRegion:(UIViewLayoutRegion *)region { return [region _apxGuideIn:self]; }
- (UIEdgeInsets)edgeInsetsForLayoutRegion:(UIViewLayoutRegion *)region { return [region _apxInsetsIn:self]; }
- (NSDirectionalEdgeInsets)directionalEdgeInsetsForLayoutRegion:(UIViewLayoutRegion *)region {
  UIEdgeInsets i = [region _apxInsetsIn:self];
  BOOL turned = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
  return NSDirectionalEdgeInsetsMake(i.top, turned ? i.right : i.left, i.bottom, turned ? i.left : i.right);
}
@end
