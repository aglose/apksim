// Shapes that are known only when the place that they are for is: a rectangle, a capsule, a circle, a fixed rectangle, a path, or what a provider answers.
// UNDOCUMENTED, and chosen here: insets apply in the order in which they were given, after the shape is resolved; a rounded corner becomes less round by the inset;
// a path is scaled into what the insets leave of its bounds; a circle lies in the middle. A continuous curve is drawn as a circular one.
#import "UIKitCore_Private.h"
#import <UIKit/UIShape.h>
#include <math.h>

typedef enum { KRect, KCapsule, KCircle, KFixed, KPath, KProvider } Kind;

@interface UIResolvedShape () {
 @package
  UIShape *_shape;
  CGRect _rect;
  CGFloat _radius;
  UIRectCorner _corners;
  UIBezierPath *_free;  // of a path: then the radius and the corners are not used
}
@end
@interface UIShapeResolutionContext () {
 @package
  UIResolvedShape *_contentShape;
}
@end
@interface UIShape () {
 @package
  Kind _kind;
  CGRect _rect;
  CGFloat _radius;
  UICornerCurve _curve;
  UIRectCorner _corners;
  UIBezierPath *_path;
  id<UIShapeProvider> _provider;
  UIShape *_base;  // of a shape with insets
  UIEdgeInsets _insets;
}
@end

@implementation UIResolvedShape
- (instancetype)_initApx { return [super init]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (UIShape *)shape { return _shape; }
- (CGRect)boundingRect { return _rect; }
- (UIBezierPath *)path {
  if (_free) return [_free copy];
  CGFloat r = fmin(_radius, fmin(_rect.size.width, _rect.size.height) / 2);
  if (r <= 0 || !_corners) return [UIBezierPath bezierPathWithRect:_rect];
  if ((_corners & 15) == 15) return [UIBezierPath bezierPathWithRoundedRect:_rect cornerRadius:r];
  return [UIBezierPath bezierPathWithRoundedRect:_rect byRoundingCorners:_corners cornerRadii:CGSizeMake(r, r)];
}
- (UIResolvedShape *)_apxInset:(UIEdgeInsets)i shape:(UIShape *)shape {
  UIResolvedShape *r = [[UIResolvedShape alloc] _initApx];
  CGRect b = _rect;
  b = CGRectMake(b.origin.x + i.left, b.origin.y + i.top, fmax(0, b.size.width - i.left - i.right), fmax(0, b.size.height - i.top - i.bottom));
  r->_shape = shape;
  r->_rect = b;
  r->_corners = _corners;
  r->_radius = _radius > 0 ? fmax(0, _radius - fmin(fmin(i.left, i.right), fmin(i.top, i.bottom))) : 0;
  if (_free) {
    CGFloat sx = _rect.size.width > 0 ? b.size.width / _rect.size.width : 1, sy = _rect.size.height > 0 ? b.size.height / _rect.size.height : 1;
    r->_free = [_free copy];
    [r->_free applyTransform:CGAffineTransformMake(sx, 0, 0, sy, b.origin.x - _rect.origin.x * sx, b.origin.y - _rect.origin.y * sy)];
  }
  return r;
}
- (UIResolvedShape *)shapeByApplyingInsets:(UIEdgeInsets)insets { return [self _apxInset:insets shape:[_shape shapeByApplyingInsets:insets]]; }
- (UIResolvedShape *)shapeByApplyingInset:(CGFloat)i { return [self shapeByApplyingInsets:UIEdgeInsetsMake(i, i, i, i)]; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[UIResolvedShape class]]) return NO;
  UIResolvedShape *r = o;
  return CGRectEqualToRect(r->_rect, _rect) && r->_radius == _radius && r->_corners == _corners && (r->_free == _free || [r->_free isEqual:_free]);
}
- (NSUInteger)hash { return (NSUInteger)(fabs(_rect.size.width) * 31 + fabs(_rect.size.height) * 7 + _radius); }
- (NSString *)description { return [NSString stringWithFormat:@"<%@ %@ radius %g>", [self class], NSStringFromCGRect(_rect), _radius]; }
@end

@implementation UIShapeResolutionContext
- (instancetype)_initApx { return [super init]; }
- (UIResolvedShape *)contentShape { return _contentShape; }
+ (UIShapeResolutionContext *)_apxContextOfRect:(CGRect)rect {
  UIShapeResolutionContext *c = [[self alloc] _initApx];
  UIResolvedShape *r = [[UIResolvedShape alloc] _initApx];
  r->_shape = UIShape.rectShape;
  r->_rect = CGRectStandardize(rect);
  r->_corners = UIRectCornerAllCorners;
  c->_contentShape = r;
  return c;
}
@end

@implementation UIShape
- (instancetype)_initApx { return [super init]; }
static UIShape *make(Class c, Kind kind, CGRect rect, CGFloat radius, UICornerCurve curve, UIRectCorner corners) {
  UIShape *s = [[c alloc] _initApx];
  s->_kind = kind;
  s->_rect = CGRectStandardize(rect);
  s->_radius = radius > 0 ? radius : 0;
  s->_curve = curve;
  s->_corners = corners;
  return s;
}
+ (UIShape *)rectShape { return make(self, KRect, CGRectZero, 0, 0, UIRectCornerAllCorners); }
+ (UIShape *)capsuleShape { return make(self, KCapsule, CGRectZero, 0, 0, UIRectCornerAllCorners); }
+ (UIShape *)circleShape { return make(self, KCircle, CGRectZero, 0, 0, UIRectCornerAllCorners); }
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)r { return [self rectShapeWithCornerRadius:r cornerCurve:0]; }
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)r cornerCurve:(UICornerCurve)c { return [self rectShapeWithCornerRadius:r cornerCurve:c maskedCorners:UIRectCornerAllCorners]; }
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)r cornerCurve:(UICornerCurve)c maskedCorners:(UIRectCorner)m { return make(self, KRect, CGRectZero, r, c, m); }
+ (instancetype)fixedRectShapeWithRect:(CGRect)rect { return [self fixedRectShapeWithRect:rect cornerRadius:0]; }
+ (instancetype)fixedRectShapeWithRect:(CGRect)rect cornerRadius:(CGFloat)r {
  return [self fixedRectShapeWithRect:rect cornerRadius:r cornerCurve:0 maskedCorners:UIRectCornerAllCorners];
}
+ (instancetype)fixedRectShapeWithRect:(CGRect)rect cornerRadius:(CGFloat)r cornerCurve:(UICornerCurve)c maskedCorners:(UIRectCorner)m {
  return make(self, KFixed, rect, r, c, m);
}
+ (instancetype)shapeWithBezierPath:(UIBezierPath *)path {
  UIShape *s = make(self, KPath, CGRectZero, 0, 0, 0);
  s->_path = [path copy];
  return s;
}
+ (instancetype)shapeWithProvider:(id<UIShapeProvider>)provider {
  UIShape *s = make(self, KProvider, CGRectZero, 0, 0, 0);
  s->_provider = provider;
  return s;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (UIShape *)shapeByApplyingInsets:(UIEdgeInsets)insets {
  UIShape *s = make([UIShape class], _kind, CGRectZero, 0, 0, 0);
  s->_base = self;
  s->_insets = insets;
  return s;
}
- (UIShape *)shapeByApplyingInset:(CGFloat)i { return [self shapeByApplyingInsets:UIEdgeInsetsMake(i, i, i, i)]; }
- (UIResolvedShape *)resolvedShapeInContext:(UIShapeResolutionContext *)context {
  if (_base) return [[_base resolvedShapeInContext:context] _apxInset:_insets shape:self];
  if (_kind == KProvider) return [_provider resolvedShapeInContext:context];
  UIResolvedShape *r = [[UIResolvedShape alloc] _initApx];
  CGRect b = context->_contentShape->_rect;
  CGFloat least = fmin(b.size.width, b.size.height);
  r->_shape = self;
  r->_corners = _corners;
  r->_radius = _radius;
  r->_rect = b;
  if (_kind == KCapsule) r->_radius = least / 2;
  if (_kind == KCircle) {
    r->_radius = least / 2;
    r->_rect = CGRectMake(CGRectGetMidX(b) - least / 2, CGRectGetMidY(b) - least / 2, least, least);
  }
  if (_kind == KFixed) r->_rect = _rect;
  if (_kind == KPath) {
    r->_free = _path;
    r->_rect = _path.bounds;
  }
  return r;
}
- (BOOL)isEqual:(id)o {
  if (self == o) return YES;
  if (![o isKindOfClass:[UIShape class]]) return NO;
  UIShape *s = o;
  if (s->_kind != _kind || !s->_base != !_base) return NO;
  if (_base) return [s->_base isEqual:_base] && UIEdgeInsetsEqualToEdgeInsets(s->_insets, _insets);
  return CGRectEqualToRect(s->_rect, _rect) && s->_radius == _radius && s->_curve == _curve && s->_corners == _corners &&
         (s->_path == _path || [s->_path isEqual:_path]) && (s->_provider == _provider || [s->_provider isEqual:_provider]);
}
- (NSUInteger)hash { return _kind * 131 + (NSUInteger)(_radius * 8); }
- (NSString *)description {
  if (_base) return [NSString stringWithFormat:@"%@ inset by %@", _base, NSStringFromUIEdgeInsets(_insets)];
  switch (_kind) {
    case KRect: return _radius > 0 ? [NSString stringWithFormat:@"rect(cornerRadius: %g)", _radius] : @"rect";
    case KCapsule: return @"capsule";
    case KCircle: return @"circle";
    case KFixed: return [NSString stringWithFormat:@"fixedRect(%@, cornerRadius: %g)", NSStringFromCGRect(_rect), _radius];
    case KPath: return [NSString stringWithFormat:@"path(%@)", _path];
    case KProvider: return [NSString stringWithFormat:@"provider(%@)", _provider];
  }
}
@end
