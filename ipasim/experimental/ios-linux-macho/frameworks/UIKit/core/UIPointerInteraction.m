// Pointers and hovering. A phone's screen has no pointer, so nothing here is ever asked for by the system: an app may set all of it up and read it back,
// and its delegates hear nothing, as on a phone without a mouse. No gap is logged for that.
// UNDOCUMENTED, and chosen here: the default offset of an accessory, which overlays/UIKit/Pointers.swift has too.
#import "UIKitCore_Private.h"
#import <UIKit/UIPointerInteraction.h>
#import <objc/runtime.h>
#include <math.h>

#define OFFSET 12.0
#define AT(name, eighths) const UIPointerAccessoryPosition UIPointerAccessoryPosition##name = {OFFSET, M_PI_4 * eighths};
AT(Top, 0) AT(TopRight, 1) AT(Right, 2) AT(BottomRight, 3) AT(Bottom, 4) AT(BottomLeft, 5) AT(Left, 6) AT(TopLeft, 7)
NSNotificationName const UIPointerLockStateDidChangeNotification = @"UIPointerLockStateDidChangeNotification";
NSString *const UIPointerLockStateSceneUserInfoKey = @"UIPointerLockStateSceneUserInfoKey";

static BOOL same(id a, id b) { return a == b || [a isEqual:b]; }

#define PLAIN_EFFECT(name) \
  @implementation name \
  + (instancetype)effect { return [[self alloc] init]; } \
  - (id)copyWithZone:(NSZone *)zone { return self; } \
  - (BOOL)isEqual:(id)o { return [o class] == [self class]; } \
  - (NSUInteger)hash { return (NSUInteger)(__bridge void *)[self class]; } \
  @end
PLAIN_EFFECT(UIHoverAutomaticEffect)
PLAIN_EFFECT(UIHoverHighlightEffect)
PLAIN_EFFECT(UIHoverLiftEffect)

@implementation UIHoverStyle
- (instancetype)_initApx {
  if ((self = [super init])) {
    _enabled = YES;
    _effect = [UIHoverAutomaticEffect effect];
  }
  return self;
}
+ (instancetype)styleWithEffect:(id<UIHoverEffect>)effect shape:(UIShape *)shape {
  UIHoverStyle *s = [[self alloc] _initApx];
  if (effect) s.effect = effect;
  s.shape = shape;
  return s;
}
+ (instancetype)styleWithShape:(UIShape *)shape { return [self styleWithEffect:nil shape:shape]; }
+ (instancetype)automaticStyle { return [[self alloc] _initApx]; }
- (id)copyWithZone:(NSZone *)zone {
  UIHoverStyle *s = [[[self class] alloc] _initApx];
  s.effect = self.effect;
  s.shape = self.shape;
  s.enabled = self.enabled;
  return s;
}
- (BOOL)isEqual:(id)o {
  return [o class] == [self class] && same([o effect], self.effect) && same([(UIHoverStyle *)o shape], self.shape) && [(UIHoverStyle *)o isEnabled] == self.enabled;
}
- (NSUInteger)hash { return [self.effect hash]; }
@end

@implementation UIView (UIHoverStyle)
- (UIHoverStyle *)hoverStyle { return objc_getAssociatedObject(self, @selector(hoverStyle)); }
- (void)setHoverStyle:(UIHoverStyle *)style { objc_setAssociatedObject(self, @selector(hoverStyle), style, OBJC_ASSOCIATION_COPY_NONATOMIC); }
@end

@implementation UIHoverEffectLayer
- (instancetype)initWithContainerView:(UIView *)view style:(UIHoverStyle *)style {
  if ((self = [super init])) {
    _containerView = view;
    self.hoverStyle = style;
  }
  return self;
}
- (UIHoverStyle *)hoverStyle { return _hoverStyle ?: (_hoverStyle = [UIHoverStyle automaticStyle]); }
@synthesize hoverStyle = _hoverStyle;
@end

@implementation UIPointerEffect
- (instancetype)_initApx { return [super init]; }
+ (instancetype)effectWithPreview:(UITargetedPreview *)preview {
  UIPointerEffect *e = [[self alloc] _initApx];
  e->_preview = [preview copy];
  return e;
}
- (id)copyWithZone:(NSZone *)zone { return [[self class] effectWithPreview:_preview]; }
- (BOOL)isEqual:(id)o { return [o class] == [self class] && same([o preview], _preview); }
- (NSUInteger)hash { return [_preview hash]; }
@end
@implementation UIPointerHighlightEffect
@end
@implementation UIPointerLiftEffect
@end
@implementation UIPointerHoverEffect
- (instancetype)_initApx {
  if ((self = [super _initApx])) {
    _preferredTintMode = UIPointerEffectTintModeOverlay;
    _prefersScaledContent = YES;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIPointerHoverEffect *e = [super copyWithZone:zone];
  e->_preferredTintMode = _preferredTintMode;
  e->_prefersShadow = _prefersShadow;
  e->_prefersScaledContent = _prefersScaledContent;
  return e;
}
- (BOOL)isEqual:(id)o {
  UIPointerHoverEffect *e = o;
  return [super isEqual:o] && e->_preferredTintMode == _preferredTintMode && e->_prefersShadow == _prefersShadow && e->_prefersScaledContent == _prefersScaledContent;
}
@end

@interface UIPointerShape () {
 @package
  UIBezierPath *_path;  // of a path
  CGRect _rect;
  CGFloat _radius, _length;  // a negative radius: the default one
  UIAxis _axis;              // of a beam, else none
}
@end
@implementation UIPointerShape
- (instancetype)_initApx { return [super init]; }
+ (instancetype)shapeWithPath:(UIBezierPath *)path {
  UIPointerShape *s = [[self alloc] _initApx];
  s->_path = [path copy];
  return s;
}
+ (instancetype)shapeWithRoundedRect:(CGRect)rect { return [self shapeWithRoundedRect:rect cornerRadius:-1]; }
+ (instancetype)shapeWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)radius {
  UIPointerShape *s = [[self alloc] _initApx];
  s->_rect = rect;
  s->_radius = radius;
  return s;
}
+ (instancetype)beamWithPreferredLength:(CGFloat)length axis:(UIAxis)axis {
  UIPointerShape *s = [[self alloc] _initApx];
  s->_length = length;
  s->_axis = axis;
  return s;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (UIBezierPath *)_apxPath { return _path; }
- (CGRect)_apxRect { return _rect; }
- (CGFloat)_apxRadius { return _radius; }
- (CGFloat)_apxLength { return _length; }
- (UIAxis)_apxAxis { return _axis; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[UIPointerShape class]]) return NO;
  UIPointerShape *s = o;
  return same(s->_path, _path) && CGRectEqualToRect(s->_rect, _rect) && s->_radius == _radius && s->_length == _length && s->_axis == _axis;
}
- (NSUInteger)hash { return (NSUInteger)fabs(_length + _rect.size.width) + _axis; }
@end

@implementation UIPointerAccessory
- (instancetype)_initApx { return [super init]; }
+ (instancetype)accessoryWithShape:(UIPointerShape *)shape position:(UIPointerAccessoryPosition)position {
  UIPointerAccessory *a = [[self alloc] _initApx];
  a->_shape = [shape copy];
  a->_position = position;
  return a;
}
+ (instancetype)arrowAccessoryWithPosition:(UIPointerAccessoryPosition)position {
  UIBezierPath *arrow = [UIBezierPath bezierPath];
  [arrow moveToPoint:CGPointMake(0, 5)];
  [arrow addLineToPoint:CGPointMake(5, 0)];
  [arrow addLineToPoint:CGPointMake(10, 5)];
  [arrow closePath];
  UIPointerAccessory *a = [self accessoryWithShape:[UIPointerShape shapeWithPath:arrow] position:position];
  a.orientationMatchesAngle = YES;
  return a;
}
- (id)copyWithZone:(NSZone *)zone {
  UIPointerAccessory *a = [[self class] accessoryWithShape:_shape position:_position];
  a.orientationMatchesAngle = _orientationMatchesAngle;
  return a;
}
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[UIPointerAccessory class]]) return NO;
  UIPointerAccessory *a = o;
  return same(a->_shape, _shape) && a->_position.offset == _position.offset && a->_position.angle == _position.angle && a->_orientationMatchesAngle == _orientationMatchesAngle;
}
- (NSUInteger)hash { return [_shape hash]; }
@end

@interface UIPointerStyle () {
 @package
  UIPointerShape *_pointerShape;
  UIAxis _constrained;
  int _special;  // 1: hidden, 2: the system's
}
@end
@implementation UIPointerStyle
+ (instancetype)styleWithEffect:(UIPointerEffect *)effect shape:(UIPointerShape *)shape {
  UIPointerStyle *s = [[self alloc] _initApx];
  if (effect) s.effect = effect;
  s->_pointerShape = [shape copy];
  return s;
}
+ (instancetype)styleWithShape:(UIPointerShape *)shape constrainedAxes:(UIAxis)axes {
  UIPointerStyle *s = [[self alloc] _initApx];
  s->_pointerShape = [shape copy];
  s->_constrained = axes;
  return s;
}
+ (instancetype)hiddenPointerStyle {
  UIPointerStyle *s = [[self alloc] _initApx];
  s->_special = 1;
  return s;
}
+ (instancetype)systemPointerStyle {
  UIPointerStyle *s = [[self alloc] _initApx];
  s->_special = 2;
  return s;
}
- (NSArray *)accessories { return _accessories ?: @[]; }
@synthesize accessories = _accessories;
- (id)copyWithZone:(NSZone *)zone {
  UIPointerStyle *s = [super copyWithZone:zone];
  s->_pointerShape = _pointerShape;
  s->_constrained = _constrained;
  s->_special = _special;
  s->_accessories = _accessories;
  return s;
}
- (BOOL)isEqual:(id)o {
  if (![super isEqual:o]) return NO;
  UIPointerStyle *s = o;
  return same(s->_pointerShape, _pointerShape) && s->_constrained == _constrained && s->_special == _special && [s.accessories isEqual:self.accessories];
}
@end

@implementation UIPointerRegion
- (instancetype)_initApx { return [super init]; }
+ (instancetype)regionWithRect:(CGRect)rect identifier:(id<NSObject>)identifier {
  UIPointerRegion *r = [[self alloc] _initApx];
  r->_rect = rect;
  r->_identifier = identifier;
  return r;
}
- (id)copyWithZone:(NSZone *)zone {
  UIPointerRegion *r = [[self class] regionWithRect:_rect identifier:_identifier];
  r->_latchingAxes = _latchingAxes;
  return r;
}
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[UIPointerRegion class]]) return NO;
  UIPointerRegion *r = o;
  return CGRectEqualToRect(r->_rect, _rect) && same(r->_identifier, _identifier) && r->_latchingAxes == _latchingAxes;
}
- (NSUInteger)hash { return (NSUInteger)fabs(_rect.size.width) * 31 + [_identifier hash]; }
@end
@implementation UIPointerRegionRequest
@end

@implementation UIPointerInteraction {
  __weak UIView *_view;
}
- (instancetype)initWithDelegate:(id<UIPointerInteractionDelegate>)delegate {
  if ((self = [super init])) {
    _delegate = delegate;
    _enabled = YES;
  }
  return self;
}
- (instancetype)init { return [self initWithDelegate:nil]; }
- (UIView *)view { return _view; }
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
- (void)invalidate {}
@end

@implementation UIButton (UIPointerInteraction)
- (UIButtonPointerStyleProvider)pointerStyleProvider { return objc_getAssociatedObject(self, @selector(pointerStyleProvider)); }
- (void)setPointerStyleProvider:(UIButtonPointerStyleProvider)provider {
  objc_setAssociatedObject(self, @selector(pointerStyleProvider), provider, OBJC_ASSOCIATION_COPY_NONATOMIC);
}
@end

@implementation UIPointerLockState
- (BOOL)isLocked { return NO; }
@end
@implementation UIScene (UIPointerLockState)
- (UIPointerLockState *)pointerLockState { return nil; }  // "If a scene can't lock the pointer"
@end
