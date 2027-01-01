// The corners of a view: fixed, half as high as the view, or concentric with those of the view around it.
// UNDOCUMENTED, and chosen here: the container is the nearest view around that has a configuration or a layer with a corner radius; a concentric
// corner is less round than the container's by the larger of its two distances to it, as SwiftUI's ConcentricRectangle here; corners that are
// uniform get the largest radius of theirs; and corners that do not fit beside each other shrink together. A change is not animated when
// the corners differ from each other.
#import "UIKitCore_Private.h"
#include <math.h>

@interface UICornerRadius () {
 @package
  CGFloat _value;  // fixed, or the least
  BOOL _concentric;
}
@end
@implementation UICornerRadius
+ (instancetype)_apxValue:(CGFloat)value concentric:(BOOL)concentric {
  UICornerRadius *r = [[self alloc] _initApx];
  r->_value = value > 0 ? value : 0;
  r->_concentric = concentric;
  return r;
}
- (instancetype)_initApx { return [super init]; }
+ (instancetype)fixedRadius:(CGFloat)radius { return [self _apxValue:radius concentric:NO]; }
+ (instancetype)containerConcentricRadius { return [self _apxValue:0 concentric:YES]; }
+ (instancetype)containerConcentricRadiusWithMinimum:(CGFloat)minimum { return [self _apxValue:minimum concentric:YES]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[UICornerRadius class]] && ((UICornerRadius *)o)->_value == _value && ((UICornerRadius *)o)->_concentric == _concentric;
}
- (NSUInteger)hash { return (NSUInteger)(_value * 64) * 2 + _concentric; }
- (NSString *)description {
  if (!_concentric) return [NSString stringWithFormat:@"%g", _value];
  return _value > 0 ? [NSString stringWithFormat:@"containerConcentric(minimum: %g)", _value] : @"containerConcentric";
}
@end

enum { TL, TR, BL, BR };
@interface UICornerConfiguration () {
 @package
  UICornerRadius *_radii[4];  // nil: square
  char _group[4];             // corners with the same number other than 0 are uniform
  BOOL _capsule;
  CGFloat _most;              // of a capsule
}
@end
@implementation UICornerConfiguration
- (instancetype)_initApx { return [super init]; }
static UICornerConfiguration *make(Class c, UICornerRadius *tl, UICornerRadius *tr, UICornerRadius *bl, UICornerRadius *br, const char *groups) {
  UICornerConfiguration *r = [[c alloc] _initApx];
  r->_radii[TL] = tl;
  r->_radii[TR] = tr;
  r->_radii[BL] = bl;
  r->_radii[BR] = br;
  for (int i = 0; i < 4; i++) r->_group[i] = groups[i] - '0';
  return r;
}
+ (instancetype)configurationWithRadius:(UICornerRadius *)r { return make(self, r, r, r, r, "0000"); }
+ (instancetype)configurationWithTopLeftRadius:(UICornerRadius *)tl topRightRadius:(UICornerRadius *)tr
                              bottomLeftRadius:(UICornerRadius *)bl bottomRightRadius:(UICornerRadius *)br {
  return make(self, tl, tr, bl, br, "0000");
}
+ (instancetype)capsuleConfiguration { return [self capsuleConfigurationWithMaximumRadius:INFINITY]; }
+ (instancetype)capsuleConfigurationWithMaximumRadius:(CGFloat)most {
  UICornerConfiguration *r = make(self, nil, nil, nil, nil, "0000");
  r->_capsule = YES;
  r->_most = most > 0 ? most : 0;
  return r;
}
+ (instancetype)configurationWithUniformRadius:(UICornerRadius *)r { return make(self, r, r, r, r, "1111"); }
+ (instancetype)configurationWithUniformLeftRadius:(UICornerRadius *)l uniformRightRadius:(UICornerRadius *)r { return make(self, l, r, l, r, "1212"); }
+ (instancetype)configurationWithUniformTopRadius:(UICornerRadius *)t uniformBottomRadius:(UICornerRadius *)b { return make(self, t, t, b, b, "1122"); }
+ (instancetype)configurationWithUniformBottomRadius:(UICornerRadius *)b topLeftRadius:(UICornerRadius *)tl topRightRadius:(UICornerRadius *)tr {
  return make(self, tl, tr, b, b, "0011");
}
+ (instancetype)configurationWithUniformLeftRadius:(UICornerRadius *)l topRightRadius:(UICornerRadius *)tr bottomRightRadius:(UICornerRadius *)br {
  return make(self, l, tr, l, br, "1010");
}
+ (instancetype)configurationWithUniformRightRadius:(UICornerRadius *)r topLeftRadius:(UICornerRadius *)tl bottomLeftRadius:(UICornerRadius *)bl {
  return make(self, tl, r, bl, r, "0101");
}
+ (instancetype)configurationWithUniformTopRadius:(UICornerRadius *)t bottomLeftRadius:(UICornerRadius *)bl bottomRightRadius:(UICornerRadius *)br {
  return make(self, t, t, bl, br, "1100");
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)other {
  if (![other isKindOfClass:[UICornerConfiguration class]]) return NO;
  UICornerConfiguration *o = other;
  if (o->_capsule != _capsule || o->_most != _most) return NO;
  for (int i = 0; i < 4; i++)
    if (o->_group[i] != _group[i] || (o->_radii[i] != _radii[i] && ![o->_radii[i] isEqual:_radii[i]])) return NO;
  return YES;
}
- (NSUInteger)hash {
  NSUInteger h = _capsule;
  for (int i = 0; i < 4; i++) h = h * 31 + _radii[i].hash + _group[i];
  return h;
}
- (NSString *)description {
  if (_capsule) return isinf(_most) ? @"capsule" : [NSString stringWithFormat:@"capsule(maximumRadius: %g)", _most];
  return [NSString stringWithFormat:@"corners(topLeft: %@, topRight: %@, bottomLeft: %@, bottomRight: %@)", _radii[TL] ?: @0, _radii[TR] ?: @0,
                                    _radii[BL] ?: @0, _radii[BR] ?: @0];
}
- (BOOL)_apxFollows {
  for (int i = 0; i < 4; i++)
    if (_radii[i] && _radii[i]->_concentric) return YES;
  return NO;
}
@end

// ---- On a view ----
static NSHashTable<UIView *> *gFollowing;  // those that go by the view around them
static UICornerConfiguration *own(UIView *v) { return v->_rare[@"corners"]; }
static void radiiOf(UIView *v, CGFloat out[4]);
// What the corners of the nearest rounded view around leave for this one; 0 if there is none.
static void around(UIView *v, CGFloat out[4]) {
  for (int i = 0; i < 4; i++) out[i] = 0;
  for (UIView *up = v->_superview; up; up = up->_superview) {
    if (!own(up) && up->_layer->_v.cornerRadius <= 0) continue;
    CGFloat r[4];
    radiiOf(up, r);
    CGRect f = [v convertRect:v.bounds toView:up], b = up.bounds;
    double left = CGRectGetMinX(f) - CGRectGetMinX(b), right = CGRectGetMaxX(b) - CGRectGetMaxX(f), top = CGRectGetMinY(f) - CGRectGetMinY(b),
           bottom = CGRectGetMaxY(b) - CGRectGetMaxY(f);
    double away[4] = {fmax(left, top), fmax(right, top), fmax(left, bottom), fmax(right, bottom)};
    for (int i = 0; i < 4; i++) out[i] = fmax(0, r[i] - fmax(0, away[i]));
    return;
  }
}
static void radiiOf(UIView *v, CGFloat out[4]) {
  UICornerConfiguration *c = own(v);
  CGSize z = v.bounds.size;
  double half = fmin(z.width, z.height) / 2;
  if (!c || c->_capsule) {
    CACornerMask mask = v->_layer->_v.maskedCorners;
    const CACornerMask of[] = {kCALayerMinXMinYCorner, kCALayerMaxXMinYCorner, kCALayerMinXMaxYCorner, kCALayerMaxXMaxYCorner};
    for (int i = 0; i < 4; i++) out[i] = c ? fmin(half, c->_most) : mask & of[i] ? fmin(half, v->_layer->_v.cornerRadius) : 0;
    return;
  }
  CGFloat left[4] = {0};
  if ([c _apxFollows]) around(v, left);
  for (int i = 0; i < 4; i++) {
    UICornerRadius *r = c->_radii[i];
    out[i] = !r ? 0 : fmin(r->_concentric ? fmax(r->_value, left[i]) : r->_value, fmax(z.width, z.height));  // also one that is infinite
  }
  for (int g = 1; g <= 2; g++) {
    CGFloat most = 0;
    for (int i = 0; i < 4; i++)
      if (c->_group[i] == g) most = fmax(most, out[i]);
    for (int i = 0; i < 4; i++)
      if (c->_group[i] == g) out[i] = most;
  }
  double fits = 1;
  const double sums[][2] = {{out[TL] + out[TR], z.width}, {out[BL] + out[BR], z.width}, {out[TL] + out[BL], z.height}, {out[TR] + out[BR], z.height}};
  for (int i = 0; i < 4; i++)
    if (sums[i][0] > sums[i][1]) fits = fmin(fits, fmax(0, sums[i][1]) / sums[i][0]);
  for (int i = 0; i < 4; i++) out[i] *= fits;
}
static void tellFollowers(UIView *v) {
  for (UIView *f in gFollowing.allObjects)
    if (f != v && [f isDescendantOfView:v]) ApxCornersApply(f);
}
void ApxCornersApply(UIView *v) {
  if (!own(v)) return;
  CGFloat r[4], was[4];
  radiiOf(v, r);
  [v->_layer _apxGetRadii:was];
  BOOL same = YES;
  for (int i = 0; i < 4; i++) same &= fabs(r[i] - was[i]) < 1e-9;
  if (same) return;
  [v->_layer _apxSetRadii:r];
  // Documented: who asked for the effective radius while it was laid out is laid out again.
  if (v->_rare[@"asksCorners"]) [v setNeedsLayout];
  tellFollowers(v);
}
void ApxCornersMoved(UIView *v, BOOL resized) {
  if (resized && v->_rare) ApxCornersApply(v);
  if (gFollowing.count) {
    if (!resized) ApxCornersApply(v);
    tellFollowers(v);
  }
}
void ApxCornersOfLayer(UIView *v) {
  if (gFollowing.count && !own(v)) tellFollowers(v);  // with a configuration it is not the layer's radius that counts
}

@implementation UIView (UICornerConfiguration)
- (UICornerConfiguration *)cornerConfiguration { return own(self) ?: [UICornerConfiguration configurationWithRadius:[UICornerRadius fixedRadius:0]]; }
- (void)setCornerConfiguration:(UICornerConfiguration *)c {
  if (!_rare) _rare = [NSMutableDictionary dictionary];
  _rare[@"corners"] = [c copy];
  if ([c _apxFollows]) {
    if (!gFollowing) gFollowing = [NSHashTable weakObjectsHashTable];
    [gFollowing addObject:self];
  } else {
    [gFollowing removeObject:self];
  }
  ApxCornersApply(self);
}
- (CGFloat)effectiveRadiusForCorner:(UIRectCorner)corner {
  if (!_rare) _rare = [NSMutableDictionary dictionary];
  _rare[@"asksCorners"] = @YES;
  CGFloat r[4], most = 0;
  radiiOf(self, r);
  const UIRectCorner of[] = {UIRectCornerTopLeft, UIRectCornerTopRight, UIRectCornerBottomLeft, UIRectCornerBottomRight};
  for (int i = 0; i < 4; i++)
    if (corner & of[i]) most = fmax(most, r[i]);
  return most;
}
@end
