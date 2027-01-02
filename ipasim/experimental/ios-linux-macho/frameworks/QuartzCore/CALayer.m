#import "IOSurface_Private.h"
#import "QuartzCore_Private.h"
#import <UIKit/UIView.h>
#import <objc/runtime.h>
#include <ctype.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

CALayerContentsGravity const kCAGravityCenter = @"center", kCAGravityTop = @"top", kCAGravityBottom = @"bottom",
                             kCAGravityLeft = @"left", kCAGravityRight = @"right", kCAGravityTopLeft = @"topLeft",
                             kCAGravityTopRight = @"topRight", kCAGravityBottomLeft = @"bottomLeft",
                             kCAGravityBottomRight = @"bottomRight", kCAGravityResize = @"resize",
                             kCAGravityResizeAspect = @"resizeAspect", kCAGravityResizeAspectFill = @"resizeAspectFill";
CALayerContentsFormat const kCAContentsFormatRGBA8Uint = @"RGBA8", kCAContentsFormatRGBA16Float = @"RGBAh",
                            kCAContentsFormatGray8Uint = @"Gray8";
CALayerContentsFilter const kCAFilterNearest = @"nearest", kCAFilterLinear = @"linear",
                            kCAFilterTrilinear = @"trilinear";
CALayerCornerCurve const kCACornerCurveCircular = @"circular", kCACornerCurveContinuous = @"continuous";
NSString *const kCAOnOrderIn = @"onOrderIn", *const kCAOnOrderOut = @"onOrderOut", *const kCATransition = @"transition";

@implementation NSNull (CALayerActionAdditions)
- (void)runActionForKey:(NSString *)event object:(id)anObject arguments:(NSDictionary *)dict {
}
@end

// The properties that get an implicit animation when a layer without a view changes them. path and shadowPath are not
// among them, as documented: only an explicit animation or a UIView block goes from one path to another.
static NSSet *animatableKeys(void) {
  static NSSet *keys;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    keys = [NSSet setWithArray:@[
      @"position",
      @"bounds",
      @"anchorPoint",
      @"zPosition",
      @"anchorPointZ",
      @"transform",
      @"sublayerTransform",
      @"opacity",
      @"hidden",
      @"cornerRadius",
      @"borderWidth",
      @"borderColor",
      @"backgroundColor",
      @"shadowColor",
      @"shadowOpacity",
      @"shadowOffset",
      @"shadowRadius",
      @"contents",
      @"contentsRect",
      @"contentsCenter",
      @"masksToBounds",
      @"fillColor",
      @"strokeColor",
      @"strokeStart",
      @"strokeEnd",
      @"lineWidth",
      @"lineDashPhase",
      @"miterLimit",
      @"colors",
      @"locations",
      @"startPoint",
      @"endPoint",
      @"fontSize",
      @"foregroundColor"
    ]];
  });
  return keys;
}

// The action has to be found before the change (it starts from the old value) and run after it.
static id<CAAction> willChange(CALayer *l, NSString *key) {
  if (l->_model) return nil;
  ApxLayerRemember(l);
  if (l->_view && !l->_delegateHasActions && !l->_ownActions && !(ApxViewAnimationActive && apx_is_main_thread()))
    return nil;
  if ([CATransaction disableActions]) return nil;
  id<CAAction> a = [l actionForKey:key];
  return a == (id)[NSNull null] ? nil : a;
}
id<CAAction> ApxLayerWillChange(CALayer *l, NSString *key) {
  ApxLayerRememberKind(l);
  return willChange(l, key);
}
id<CAAction> ApxLayerWillChangeExtra(CALayer *l, NSString *key) {
  ApxLayerRememberExtra(l);
  return willChange(l, key);
}
void ApxLayerDidChange(CALayer *l, NSString *key, id<CAAction> action) {
  if (action) [action runActionForKey:key object:l arguments:nil];
  if (!l->_model) ApxCASetDirty();
}
#define didChange ApxLayerDidChange

static void setColor(CGColorRef *slot, CGColorRef color) {
  CGColorRef old = *slot;
  *slot = CGColorRetain(color);
  CGColorRelease(old);
}

// Every ancestor of a layer that needs layout or display is marked, so the walk stops at the first one that is.
static void markUp(CALayer *l, BOOL layout, BOOL display) {
  for (CALayer *p = l->_superlayer; p; p = p->_superlayer) {
    if ((!layout || p->_subNeedsLayout) && (!display || p->_subNeedsDisplay)) break;
    if (layout) p->_subNeedsLayout = 1;
    if (display) p->_subNeedsDisplay = 1;
  }
}

// Layers put into a tree since the last commit: a change to one of them is not animated by itself.
static NSMutableArray<CALayer *> *gFresh;
static pthread_mutex_t gFreshLock = PTHREAD_MUTEX_INITIALIZER;
void ApxLayersCommitted(void) {
  pthread_mutex_lock(&gFreshLock);
  NSArray<CALayer *> *fresh = gFresh;
  gFresh = nil;
  pthread_mutex_unlock(&gFreshLock);
  for (CALayer *l in fresh) l->_committed = YES;
  ApxLayersForget();
}
static void addFresh(CALayer *l) {
  // Trees are also made on other threads. Nothing in one shows before its top comes into a window, so nothing in it is
  // new. The list must not have it: the main thread would let the layer go while its owner goes through the tree.
  l->_committed = !apx_is_main_thread() && !ApxLayerIsShown(l->_superlayer);
  if (l->_committed) return;
  pthread_mutex_lock(&gFreshLock);
  if (!gFresh) gFresh = [NSMutableArray array];
  [gFresh addObject:l];
  pthread_mutex_unlock(&gFreshLock);
}

CALayer *ApxLayerRoot(CALayer *l) {
  while (l->_superlayer) l = l->_superlayer;
  return l;
}
BOOL ApxLayerIsShown(CALayer *l) {
  for (; l; l = l->_superlayer) {
    if (l->_isRoot) return YES;
    if (!l->_committed) return NO;
  }
  return NO;
}

// ---- Accessors of @dynamic properties in subclasses ----
static id dynamicGet(CALayer *l, NSString *key) {
  id v = l->_extra[key];
  return v ?: [[l class] defaultValueForKey:key];
}
static void dynamicSet(CALayer *l, NSString *key, id value) {
  id<CAAction> action = ApxLayerWillChangeExtra(l, key);
  [l willChangeValueForKey:key];
  if (!l->_extra) l->_extra = [NSMutableDictionary dictionary];
  l->_extra[key] = value;
  [l didChangeValueForKey:key];
  if (!l->_model && [[l class] needsDisplayForKey:key]) [l setNeedsDisplay];
  didChange(l, key, action);
}
#define SCALAR_ACCESSOR(T, get)                                                             \
  return setter ? (id) ^ (CALayer * l, T v) { dynamicSet(l, key, @(v)); }                   \
                : (id) ^ T(CALayer * l) { return (T)[(NSNumber *)dynamicGet(l, key) get]; }
#define STRUCT_ACCESSOR(T, make, get)                                                         \
  if (strcmp(type, @encode(T)) == 0) {                                                        \
    return setter ? (id) ^ (CALayer * l, T v) { dynamicSet(l, key, [NSValue make:v]); }       \
                  : (id) ^ T(CALayer * l) { return [(NSValue *)dynamicGet(l, key) get]; };    \
  }
static id accessorBlock(NSString *key, const char *type, BOOL setter) {
  switch (type[0]) {
    case 'd': SCALAR_ACCESSOR(double, doubleValue);
    case 'f': SCALAR_ACCESSOR(float, floatValue);
    case 'B': SCALAR_ACCESSOR(BOOL, boolValue);
    case 'q': SCALAR_ACCESSOR(long long, longLongValue);
    case 'Q': SCALAR_ACCESSOR(unsigned long long, unsignedLongLongValue);
    case 'i': SCALAR_ACCESSOR(int, intValue);
    case 'I': SCALAR_ACCESSOR(unsigned, unsignedIntValue);
    case '^':
    case '@':
      return setter ? (id) ^ (CALayer * l, id v) { dynamicSet(l, key, v); }
                    : (id) ^ id(CALayer * l) { return dynamicGet(l, key); };
    case '{':
      STRUCT_ACCESSOR(CGPoint, valueWithCGPoint, CGPointValue)
      STRUCT_ACCESSOR(CGSize, valueWithCGSize, CGSizeValue)
      STRUCT_ACCESSOR(CGRect, valueWithCGRect, CGRectValue)
      STRUCT_ACCESSOR(CATransform3D, valueWithCATransform3D, CATransform3DValue)
  }
  return nil;
}
static BOOL addDynamicAccessor(Class cls, SEL sel) {
  const char *name = sel_getName(sel);
  const char *colon = strchr(name, ':');
  if (colon && (strncmp(name, "set", 3) != 0 || colon[1])) return NO;
  BOOL done = NO;
  for (Class c = cls; c && c != [CALayer class] && !done; c = class_getSuperclass(c)) {
    unsigned n = 0;
    objc_property_t *props = class_copyPropertyList(c, &n);
    for (unsigned i = 0; i < n && !done; i++) {
      const char *prop = property_getName(props[i]);
      char *dynamic = property_copyAttributeValue(props[i], "D");
      char *type = property_copyAttributeValue(props[i], "T");
      char *custom = property_copyAttributeValue(props[i], colon ? "S" : "G");
      BOOL match = NO;
      if (dynamic && type) {
        if (custom) {
          match = strcmp(name, custom) == 0;
        } else if (colon) {
          size_t len = strlen(prop);
          match = (size_t)(colon - name) == len + 3 && toupper(prop[0]) == name[3] &&
                  strncmp(prop + 1, name + 4, len - 1) == 0;
        } else {
          match = strcmp(name, prop) == 0;
        }
      }
      if (match) {
        id block = accessorBlock([NSString stringWithUTF8String:prop], type, colon != NULL);
        if (block) {
          size_t len = strlen(type) + 8;
          char *types = malloc(len);  // the class keeps it
          snprintf(types, len, colon ? "v@:%s" : "%s@:", type);
          done = class_addMethod(c, sel, imp_implementationWithBlock(block), types);
        } else {
          apx_gap("CALayer: a @dynamic property of a type other than numbers, objects and CG structs");
        }
      }
      free(dynamic);
      free(type);
      free(custom);
    }
    free(props);
  }
  return done;
}

static IOSurface *showing(id contents) { return [contents isKindOfClass:IOSurface.class] ? contents : nil; }  // which counts who shows it
@implementation CALayer
+ (BOOL)resolveInstanceMethod:(SEL)sel {
  if (self != [CALayer class] && addDynamicAccessor(self, sel)) return YES;
  return [super resolveInstanceMethod:sel];
}
+ (instancetype)layer {
  return [[self alloc] init];
}
+ (BOOL)supportsSecureCoding {
  return YES;
}
+ (id)defaultValueForKey:(NSString *)key {
  static NSDictionary *defaults;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    defaults = @{
      @"anchorPoint" : [NSValue valueWithCGPoint:CGPointMake(0.5, 0.5)],
      @"transform" : [NSValue valueWithCATransform3D:CATransform3DIdentity],
      @"sublayerTransform" : [NSValue valueWithCATransform3D:CATransform3DIdentity],
      @"contentsRect" : [NSValue valueWithCGRect:CGRectMake(0, 0, 1, 1)],
      @"contentsCenter" : [NSValue valueWithCGRect:CGRectMake(0, 0, 1, 1)],
      @"contentsScale" : @1,
      @"rasterizationScale" : @1,
      @"contentsGravity" : kCAGravityResize,
      @"shadowOffset" : [NSValue valueWithCGSize:CGSizeMake(0, -3)],
      @"shadowRadius" : @3,
      @"opacity" : @1,
      @"speed" : @1,
      @"doubleSided" : @YES,
      @"fillMode" : kCAFillModeRemoved,
    };
  });
  return defaults[key];
}
+ (BOOL)needsDisplayForKey:(NSString *)key {
  return NO;
}
+ (id<CAAction>)defaultActionForKey:(NSString *)event {
  return nil;
}
+ (CGFloat)cornerCurveExpansionFactor:(CALayerCornerCurve)curve {
  return [curve isEqual:kCACornerCurveContinuous] ? 1.528665 : 1;
}

- (instancetype)init {
  if ((self = [super init])) {
    _v.anchorPoint = CGPointMake(0.5, 0.5);
    _v.transform = _v.sublayerTransform = CATransform3DIdentity;
    _v.contentsRect = _v.contentsCenter = CGRectMake(0, 0, 1, 1);
    _v.contentsScale = _v.rasterizationScale = 1;
    _v.shadowRadius = 3;
    _v.shadowOffset = CGSizeMake(0, -3);
    _v.opacity = 1;
    _v.speed = 1;
    _v.maskedCorners =
        kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    _v.edgeAntialiasingMask = kCALayerLeftEdge | kCALayerRightEdge | kCALayerTopEdge | kCALayerBottomEdge;
    _v.doubleSided = 1;
    _v.allowsGroupOpacity = 1;
    static CGColorRef black;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
      black = CGColorCreate(space, (CGFloat[]){0, 0, 0, 1});
      CGColorSpaceRelease(space);
    });
    _borderColor = CGColorRetain(black);
    _shadowColor = CGColorRetain(black);
    Class c = [self class];
    if (c != [CALayer class]) {
      static IMP plain;
      if (!plain) plain = class_getMethodImplementation([CALayer class], @selector(actionForKey:));
      _ownActions = class_getMethodImplementation(c, @selector(actionForKey:)) != plain;
    }
  }
  return self;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super init])) {
    if (![layer isKindOfClass:[CALayer class]]) return self;
    CALayer *o = layer;
    _v = o->_v;
    _backgroundColor = CGColorRetain(o->_backgroundColor);
    _borderColor = CGColorRetain(o->_borderColor);
    _shadowColor = CGColorRetain(o->_shadowColor);
    _shadowPath = CGPathRetain(o->_shadowPath);
    [showing(_contents = o->_contents) _apxShown:1];
    _contentsGravity = o->_contentsGravity;
    _name = o->_name;
    _minificationFilter = o->_minificationFilter;
    _magnificationFilter = o->_magnificationFilter;
    _cornerCurve = o->_cornerCurve;
    _contentsFormat = o->_contentsFormat;
    _fillMode = o->_fillMode;
    _filters = o->_filters;
    _backgroundFilters = o->_backgroundFilters;
    _compositingFilter = o->_compositingFilter;
    _extra = [o->_extra mutableCopy];
    _mask = o->_mask;
    if (o->_backing) _backing = cairo_surface_reference(o->_backing);
  }
  return self;
}
- (BOOL)shouldArchiveValueForKey:(NSString *)key {
  return YES;
}
- (void)dealloc {
  for (CALayer *s in _sublayers) s->_superlayer = nil;
  if (_mask && _mask->_superlayer == self) _mask->_superlayer = nil;
  if (_anims.count) ApxLayerEndAll(self);
  CGColorRelease(_backgroundColor);
  CGColorRelease(_borderColor);
  CGColorRelease(_shadowColor);
  CGPathRelease(_shadowPath);
  [showing(_contents) _apxShown:-1];
  if (_backing) cairo_surface_destroy(_backing);
  if (_shadowCache) cairo_surface_destroy(_shadowCache);
  CGPathRelease(_shadowCachePath);
}

// ---- Presentation ----
- (instancetype)presentationLayer {
  if (_model) return self;
  if (!ApxLayerIsShown(self)) return nil;
  CALayer *p = _anims.count ? ApxLayerForRender(self, CACurrentMediaTime()) : self;
  if (p == self) {
    p = [[[self class] alloc] initWithLayer:self];
    p->_model = self;
  }
  return p;
}
- (instancetype)modelLayer {
  return _model ?: self;
}

// ---- Geometry ----
static void checkFinite(CALayer *l, const char *what, double a, double b, double c, double d) {
  if (isnan(a) || isnan(b) || isnan(c) || isnan(d)) {
    [NSException raise:@"CALayerInvalidGeometry"
                format:@"CALayer %s contains NaN: [%g %g; %g %g]. Layer: %@", what, a, b, c, d, l];
  }
}
- (CGRect)bounds {
  return _v.bounds;
}
- (void)setBounds:(CGRect)b {
  CGRect old = _v.bounds;
  if (CGRectEqualToRect(old, b)) return;
  checkFinite(self, "bounds", b.origin.x, b.origin.y, b.size.width, b.size.height);
  if (_model) {
    _v.bounds = b;
    return;
  }
  id<CAAction> action = willChange(self, @"bounds");
  _v.bounds = b;
  BOOL resized = !CGSizeEqualToSize(old.size, b.size);
  _needsLayout = 1;
  if (resized && _superlayer && !_superlayer->_inLayout) _superlayer->_needsLayout = 1;
  markUp(self, YES, NO);
  if (resized && _v.needsDisplayOnBoundsChange) [self setNeedsDisplay];
  if (_view) ApxViewLayerGeometryChanged(_view, self, old, YES);
  didChange(self, @"bounds", action);
}
- (CGPoint)position {
  return _v.position;
}
- (void)setPosition:(CGPoint)p {
  if (CGPointEqualToPoint(_v.position, p)) return;
  checkFinite(self, "position", p.x, p.y, 0, 0);
  id<CAAction> action = willChange(self, @"position");
  _v.position = p;
  if (_view && !_model && !_movesFirst) ApxViewLayerGeometryChanged(_view, self, _v.bounds, NO);
  didChange(self, @"position", action);
}
#define VALUE(type, name, Name, same) VALUE_THEN(type, name, Name, same, )
#define VALUE_THEN(type, name, Name, same, then)     \
  -(type)name {                                      \
    return _v.name;                                  \
  }                                                  \
  -(void)set##Name : (type)value {                   \
    if (same) return;                                \
    id<CAAction> action = willChange(self, @ #name); \
    _v.name = value;                                 \
    didChange(self, @ #name, action);                \
    then                                             \
  }
#define SCALAR_VALUE(type, name, Name) VALUE(type, name, Name, _v.name == value)
SCALAR_VALUE(CGFloat, zPosition, ZPosition)
SCALAR_VALUE(CGFloat, anchorPointZ, AnchorPointZ)
#define ROUNDED if (_view && !_model) ApxViewLayerRounded(_view, self);
VALUE_THEN(CGFloat, cornerRadius, CornerRadius, _v.cornerRadius == value, ROUNDED)
SCALAR_VALUE(CGFloat, borderWidth, BorderWidth)
SCALAR_VALUE(CGFloat, shadowRadius, ShadowRadius)
SCALAR_VALUE(float, opacity, Opacity)
SCALAR_VALUE(float, shadowOpacity, ShadowOpacity)
SCALAR_VALUE(CGFloat, rasterizationScale, RasterizationScale)
SCALAR_VALUE(float, minificationFilterBias, MinificationFilterBias)
VALUE_THEN(CACornerMask, maskedCorners, MaskedCorners, _v.maskedCorners == value, ROUNDED)
SCALAR_VALUE(CAEdgeAntialiasingMask, edgeAntialiasingMask, EdgeAntialiasingMask)
// Of a view with a corner configuration. Corners that are alike are a cornerRadius, which animates as any.
- (void)_apxGetRadii:(CGFloat *)r {
  for (int i = 0; i < 4; i++) r[i] = _v.ownRadii ? _v.radii[i] : _v.cornerRadius;
}
- (void)_apxSetRadii:(const CGFloat *)r {
  BOOL same = r[0] == r[1] && r[1] == r[2] && r[2] == r[3];
  id<CAAction> action = willChange(self, @"_apxRadii");
  for (int i = 0; i < 4; i++) _v.radii[i] = r[i];
  _v.ownRadii = !same;
  didChange(self, @"_apxRadii", action);
  self.cornerRadius = same ? r[0] : 0;
}
VALUE(CGPoint, anchorPoint, AnchorPoint, CGPointEqualToPoint(_v.anchorPoint, value))
VALUE(CGSize, shadowOffset, ShadowOffset, CGSizeEqualToSize(_v.shadowOffset, value))
VALUE(CGRect, contentsRect, ContentsRect, CGRectEqualToRect(_v.contentsRect, value))
VALUE(CGRect, contentsCenter, ContentsCenter, CGRectEqualToRect(_v.contentsCenter, value))
#define BOOL_VALUE(getter, name, Name)               \
  -(BOOL)getter {                                    \
    return _v.name;                                  \
  }                                                  \
  -(void)set##Name : (BOOL)value {                   \
    if (_v.name == value) return;                    \
    id<CAAction> action = willChange(self, @ #name); \
    _v.name = value;                                 \
    didChange(self, @ #name, action);                \
  }
BOOL_VALUE(isDoubleSided, doubleSided, DoubleSided)
BOOL_VALUE(isGeometryFlipped, geometryFlipped, GeometryFlipped)
BOOL_VALUE(masksToBounds, masksToBounds, MasksToBounds)
BOOL_VALUE(isOpaque, opaque, Opaque)
BOOL_VALUE(needsDisplayOnBoundsChange, needsDisplayOnBoundsChange, NeedsDisplayOnBoundsChange)
BOOL_VALUE(drawsAsynchronously, drawsAsynchronously, DrawsAsynchronously)
BOOL_VALUE(allowsEdgeAntialiasing, allowsEdgeAntialiasing, AllowsEdgeAntialiasing)
BOOL_VALUE(allowsGroupOpacity, allowsGroupOpacity, AllowsGroupOpacity)
BOOL_VALUE(shouldRasterize, shouldRasterize, ShouldRasterize)
- (BOOL)isHidden {
  return _v.hidden;
}
- (void)setHidden:(BOOL)hidden {
  if (_v.hidden == hidden) return;
  id<CAAction> action = willChange(self, @"hidden");
  _v.hidden = hidden;
  // Display skips hidden layers and forgets the way to them.
  if (!hidden && (_needsDisplay || _subNeedsDisplay)) markUp(self, NO, YES);
  didChange(self, @"hidden", action);
}
- (BOOL)contentsAreFlipped {
  return NO;
}
- (CATransform3D)transform {
  return _v.transform;
}
- (void)setTransform:(CATransform3D)t {
  if (CATransform3DEqualToTransform(_v.transform, t)) return;
  id<CAAction> action = willChange(self, @"transform");
  _v.transform = t;
  _v.hasTransform = !CATransform3DIsIdentity(t);
  if (_view && !_model) ApxViewLayerGeometryChanged(_view, self, _v.bounds, NO);
  didChange(self, @"transform", action);
}
- (CGAffineTransform)affineTransform {
  return CATransform3DGetAffineTransform(_v.transform);
}
- (void)setAffineTransform:(CGAffineTransform)m {
  self.transform = CATransform3DMakeAffineTransform(m);
}
- (CATransform3D)sublayerTransform {
  return _v.sublayerTransform;
}
- (void)setSublayerTransform:(CATransform3D)t {
  if (CATransform3DEqualToTransform(_v.sublayerTransform, t)) return;
  id<CAAction> action = willChange(self, @"sublayerTransform");
  _v.sublayerTransform = t;
  _v.hasSublayerTransform = !CATransform3DIsIdentity(t);
  didChange(self, @"sublayerTransform", action);
}
- (CGRect)frame {
  CGSize s = _v.bounds.size;
  CGRect r = CGRectMake(-_v.anchorPoint.x * s.width, -_v.anchorPoint.y * s.height, s.width, s.height);
  if (_v.hasTransform) r = CGRectApplyAffineTransform(r, CATransform3DGetAffineTransform(_v.transform));
  r.origin.x += _v.position.x;
  r.origin.y += _v.position.y;
  return r;
}
- (void)setFrame:(CGRect)f {
  checkFinite(self, "frame", f.origin.x, f.origin.y, f.size.width, f.size.height);
  f = CGRectStandardize(f);
  CGRect b = _v.bounds;
  b.size = f.size;
  CGPoint a = _v.anchorPoint;
  CGPoint p = CGPointMake(f.origin.x + a.x * f.size.width, f.origin.y + a.y * f.size.height);
  if (_v.hasTransform) {
    CGAffineTransform t = CATransform3DGetAffineTransform(_v.transform);
    if (t.a * t.d - t.b * t.c != 0) {
      b.size =
          CGRectApplyAffineTransform(CGRectMake(0, 0, f.size.width, f.size.height), CGAffineTransformInvert(t)).size;
    }
    CGRect r = CGRectMake(-a.x * b.size.width, -a.y * b.size.height, b.size.width, b.size.height);
    r = CGRectApplyAffineTransform(r, t);
    p = CGPointMake(f.origin.x - r.origin.x, f.origin.y - r.origin.y);
  }
  // The view hears of the new position together with the new size: safe areas and the like must not follow a frame that
  // never was.
  _movesFirst = !CGRectEqualToRect(b, _v.bounds);
  self.position = p;
  _movesFirst = 0;
  self.bounds = b;
}
- (CGFloat)contentsScale {
  return _v.contentsScale;
}
- (void)setContentsScale:(CGFloat)scale {
  if (_v.contentsScale == scale) return;
  ApxLayerRemember(self);
  _v.contentsScale = scale;
  if (_backing) [self setNeedsDisplay];
  ApxCASetDirty();
}

// ---- Object properties ----
#define COLOR(name, Name)                                                    \
  -(CGColorRef)name {                                                        \
    return _##name;                                                          \
  }                                                                          \
  -(void)set##Name : (CGColorRef)color {                                     \
    if (color == _##name) return;                                            \
    if (color && _##name && CGColorEqualToColor(color, _##name)) return;     \
    id<CAAction> action = willChange(self, @ #name);                         \
    setColor(&_##name, color);                                               \
    didChange(self, @ #name, action);                                        \
  }
COLOR(backgroundColor, BackgroundColor)
COLOR(borderColor, BorderColor)
COLOR(shadowColor, ShadowColor)
- (CGPathRef)shadowPath {
  return _shadowPath;
}
- (void)setShadowPath:(CGPathRef)path {
  if (path == _shadowPath) return;
  id<CAAction> action = willChange(self, @"shadowPath");
  CGPathRef copy = path ? CGPathCreateCopy(path) : NULL;
  CGPathRelease(_shadowPath);
  _shadowPath = copy;
  if (_shadowCache) cairo_surface_destroy(_shadowCache);
  _shadowCache = NULL;
  didChange(self, @"shadowPath", action);
}
- (id)contents {
  if (_contents || !_backing) return _contents;
  return CFBridgingRelease(ApxCGImageCreateWithSurface(_backing));  // what was drawn, which another layer may show too
}
- (void)setContents:(id)contents {
  if (contents == _contents && !_backing) {
    if (showing(contents)) _needsDisplay = 0, ApxCASetDirty();  // its pixels may be others now. GUESS
    return;
  }
  id<CAAction> action = willChange(self, @"contents");
  [showing(contents) _apxShown:1];
  [showing(_contents) _apxShown:-1];
  _contents = contents;
  if (_backing) {
    cairo_surface_destroy(_backing);
    _backing = NULL;
  }
  _needsDisplay = 0;
  didChange(self, @"contents", action);
}
#define OBJECT(type, name, Name, dflt) \
  -(type)name {                        \
    return _##name ?: dflt;            \
  }                                    \
  -(void)set##Name : (type)value {     \
    ApxLayerRemember(self);            \
    _##name = [value copy];            \
    ApxCASetDirty();                   \
  }
OBJECT(CALayerContentsGravity, contentsGravity, ContentsGravity, kCAGravityResize)
OBJECT(CALayerContentsFormat, contentsFormat, ContentsFormat, kCAContentsFormatRGBA8Uint)
OBJECT(CALayerContentsFilter, minificationFilter, MinificationFilter, kCAFilterLinear)
OBJECT(CALayerContentsFilter, magnificationFilter, MagnificationFilter, kCAFilterLinear)
OBJECT(CALayerCornerCurve, cornerCurve, CornerCurve, kCACornerCurveCircular)
OBJECT(CAMediaTimingFillMode, fillMode, FillMode, kCAFillModeRemoved)
OBJECT(NSString *, name, Name, nil)
OBJECT(NSDictionary *, style, Style, nil)
- (NSArray *)filters {
  return _filters;
}
- (void)setFilters:(NSArray *)filters {
  if (!ApxCAKnowsFilters(filters)) apx_gap("CALayer.filters");
  _filters = filters.count ? [filters copy] : nil;
  ApxCASetDirty();
}
- (NSArray *)backgroundFilters {
  return _backgroundFilters;
}
- (void)setBackgroundFilters:(NSArray *)filters {
  if (!ApxCAKnowsFilters(filters)) apx_gap("CALayer.backgroundFilters");
  _backgroundFilters = filters.count ? [filters copy] : nil;
  ApxCASetDirty();
}
- (id)compositingFilter {
  return _compositingFilter;
}
- (void)setCompositingFilter:(id)filter {
  if (filter && !ApxCAKnowsCompositing(filter)) apx_gap("CALayer.compositingFilter");
  _compositingFilter = filter;
  ApxCASetDirty();
}
- (NSDictionary *)actions {
  return _actions;
}
- (void)setActions:(NSDictionary *)actions {
  _actions = [actions copy];
}
- (id<CALayerDelegate>)delegate {
  return _view ?: (id)_delegate;
}
- (void)setDelegate:(id<CALayerDelegate>)delegate {
  BOOL view = [(id)delegate isKindOfClass:[UIView class]];
  _view = view ? (UIView *)delegate : nil;
  _delegate = view ? nil : delegate;
  _delegateHasActions = 0;
  if (view) {
    static IMP plain;
    if (!plain) plain = class_getMethodImplementation([UIView class], @selector(actionForLayer:forKey:));
    _delegateHasActions = class_getMethodImplementation(object_getClass(delegate), @selector(actionForLayer:
                                                                                                     forKey:)) != plain;
  }
}
- (CALayer *)mask {
  return _mask;
}
- (void)setMask:(CALayer *)mask {
  if (mask == _mask) return;
  for (CALayer *l = mask ? self : nil; l; l = l->_superlayer) if (l == mask) return;  // it cannot be in itself
  ApxLayerRemember(self);
  if (_mask) ApxLayerRemember(_mask);
  if (mask) ApxLayerRemember(mask);
  if (_mask) {
    _mask->_superlayer = nil;
    _mask->_isMask = 0;
  }
  if (mask && mask->_superlayer) [mask removeFromSuperlayer];
  _mask = mask;
  if (mask) {
    mask->_superlayer = self;
    mask->_isMask = 1;
    markUp(mask, mask->_needsLayout || mask->_subNeedsLayout, mask->_needsDisplay || mask->_subNeedsDisplay);
    addFresh(mask);
  }
  ApxCASetDirty();
}

// ---- Tree ----
- (CALayer *)superlayer {
  return _model ? [_model->_superlayer presentationLayer] : _superlayer;
}
- (NSArray<CALayer *> *)sublayers {
  if (!_model) return _sublayers.count ? [_sublayers copy] : nil;
  NSArray *subs = _model->_sublayers;
  if (!subs.count) return nil;
  NSMutableArray *out = [NSMutableArray arrayWithCapacity:subs.count];
  for (CALayer *s in subs) {
    CALayer *p = [s presentationLayer];
    if (p) [out addObject:p];
  }
  return out;
}
- (void)setSublayers:(NSArray<CALayer *> *)sublayers {
  NSArray *next = [sublayers copy];
  for (CALayer *s in [_sublayers copy]) [s removeFromSuperlayer];
  for (CALayer *s in next) [self addSublayer:s];
}
- (void)_apxInsert:(CALayer *)layer at:(NSUInteger)index {
  if (!layer) return;
  for (CALayer *p = self; p; p = p->_superlayer) {
    if (p == layer) {
      [NSException raise:@"CALayerInvalid" format:@"layer %@ is a part of cycle in its layer tree", layer];
    }
  }
  ApxLayerRememberTree(self);
  ApxLayerRemember(layer);
  if (!_sublayers) _sublayers = [NSMutableArray array];
  if (layer->_superlayer == self && !layer->_isMask) {
    NSUInteger now = [_sublayers indexOfObjectIdenticalTo:layer];
    if (now < index) index--;
    if (now == index) return;
    [_sublayers removeObjectAtIndex:now];
    [_sublayers insertObject:layer atIndex:MIN(index, _sublayers.count)];
    ApxCASetDirty();
    return;
  }
  if (layer->_superlayer) [layer removeFromSuperlayer];
  [_sublayers insertObject:layer atIndex:MIN(index, _sublayers.count)];
  layer->_superlayer = self;
  addFresh(layer);
  layer->_needsLayout = 1;
  if (!_inLayout) _needsLayout = 1;
  markUp(layer, YES, layer->_needsDisplay || layer->_subNeedsDisplay);
  if (!layer->_view && (layer->_ownActions || layer->_delegate || layer->_actions)) {
    id<CAAction> action = willChange(layer, kCAOnOrderIn);
    if (action) [action runActionForKey:kCAOnOrderIn object:layer arguments:nil];
  }
  ApxCASetDirty();
}
- (void)addSublayer:(CALayer *)layer {
  [self _apxInsert:layer at:_sublayers.count];
}
- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)idx {
  [self _apxInsert:layer at:idx];
}
- (void)insertSublayer:(CALayer *)layer below:(CALayer *)sibling {
  NSUInteger i = sibling && _sublayers ? [_sublayers indexOfObjectIdenticalTo:sibling] : NSNotFound;
  [self _apxInsert:layer at:i == NSNotFound ? 0 : i];
}
- (void)insertSublayer:(CALayer *)layer above:(CALayer *)sibling {
  NSUInteger i = sibling && _sublayers ? [_sublayers indexOfObjectIdenticalTo:sibling] : NSNotFound;
  [self _apxInsert:layer at:i == NSNotFound ? _sublayers.count : i + 1];
}
- (void)replaceSublayer:(CALayer *)old with:(CALayer *)layer {
  if (old == layer || !_sublayers) return;
  NSUInteger i = [_sublayers indexOfObjectIdenticalTo:old];
  if (i == NSNotFound) return;
  if (layer) [self _apxInsert:layer at:i];
  [old removeFromSuperlayer];
}
- (void)removeFromSuperlayer {
  CALayer *parent = _superlayer, *keep = self;
  if (!parent) return;
  if (_isMask) {
    parent.mask = nil;
    return;
  }
  if (!_view && (_ownActions || _delegate || _actions)) {
    id<CAAction> action = willChange(self, kCAOnOrderOut);
    if (action) [action runActionForKey:kCAOnOrderOut object:self arguments:nil];
  }
  ApxLayerRememberTree(parent);
  ApxLayerRemember(self);
  _superlayer = nil;
  [parent->_sublayers removeObjectIdenticalTo:keep];
  if (!parent->_inLayout) {
    parent->_needsLayout = 1;
    markUp(parent, YES, NO);
  }
  ApxCASetDirty();
}

NSArray<CALayer *> *ApxLayerSorted(CALayer *layer) {
  NSArray<CALayer *> *subs = layer->_model ? layer->_model->_sublayers : layer->_sublayers;
  for (CALayer *s in subs) {
    if (s->_v.zPosition == 0) continue;
    return [subs sortedArrayWithOptions:NSSortStable
                        usingComparator:^NSComparisonResult(CALayer *a, CALayer *b) {
                          if (a->_v.zPosition < b->_v.zPosition) return NSOrderedAscending;
                          return a->_v.zPosition > b->_v.zPosition ? NSOrderedDescending : NSOrderedSame;
                        }];
  }
  return subs;
}

// ---- Coordinates ----
static CGPoint project(CATransform3D m, CGFloat x, CGFloat y) {
  double w = x * m.m14 + y * m.m24 + m.m44;
  if (w == 0) w = 1e-9;
  return CGPointMake((x * m.m11 + y * m.m21 + m.m41) / w, (x * m.m12 + y * m.m22 + m.m42) / w);
}
static CGPoint anchorOf(const ApxLayerValues *v) {
  return CGPointMake(v->bounds.origin.x + v->anchorPoint.x * v->bounds.size.width,
                     v->bounds.origin.y + v->anchorPoint.y * v->bounds.size.height);
}
static const ApxLayerValues *sublayerTransformAbove(CALayer *l) {
  CALayer *parent = l->_model ? l->_model->_superlayer : l->_superlayer;
  return parent && parent->_v.hasSublayerTransform && !l->_isMask ? &parent->_v : NULL;
}
// The way to the superlayer's space.
static CATransform3D intoParent(const ApxLayerValues *v, const ApxLayerValues *above) {
  CGPoint a = anchorOf(v);
  CATransform3D m = CATransform3DConcat(CATransform3DMakeTranslation(-a.x, -a.y, -v->anchorPointZ), v->transform);
  m = CATransform3DConcat(m, CATransform3DMakeTranslation(v->position.x, v->position.y, v->zPosition));
  if (above) {
    CGPoint c = anchorOf(above);
    m = CATransform3DConcat(m, CATransform3DMakeTranslation(-c.x, -c.y, 0));
    m = CATransform3DConcat(m, above->sublayerTransform);
    m = CATransform3DConcat(m, CATransform3DMakeTranslation(c.x, c.y, 0));
  }
  return m;
}
CATransform3D ApxLayerDeepToParent(CALayer *l) { return intoParent(&l->_v, sublayerTransformAbove(l)); }
// To its plane: a layer has no depth there, so what concerns z is left out.
static CATransform3D toParent(const ApxLayerValues *v, const ApxLayerValues *above) {
  CATransform3D m = intoParent(v, above);
  m.m13 = m.m23 = m.m43 = m.m31 = m.m32 = m.m34 = 0;
  m.m33 = 1;
  return m;
}
static BOOL divides(const CATransform3D *t) { return t->m14 != 0 || t->m24 != 0 || t->m34 != 0; }
BOOL ApxLayerPerspective(CALayer *l, CATransform3D *m) {
  const ApxLayerValues *v = &l->_v, *above = sublayerTransformAbove(l);
  if (!(v->hasTransform && divides(&v->transform)) && !(above && divides(&above->sublayerTransform))) return NO;
  *m = toParent(v, above);
  return m->m14 != 0 || m->m24 != 0;
}
CGAffineTransform ApxLayerToParent(CALayer *l) {
  const ApxLayerValues *v = &l->_v, *above = sublayerTransformAbove(l);
  CGPoint a = anchorOf(v);
  if (!v->hasTransform && !above) return CGAffineTransformMakeTranslation(v->position.x - a.x, v->position.y - a.y);
  if (!above && !divides(&v->transform) && v->transform.m44 == 1) {
    CGAffineTransform t = CATransform3DGetAffineTransform(v->transform);
    t.tx += v->position.x - (a.x * t.a + a.y * t.c);
    t.ty += v->position.y - (a.x * t.b + a.y * t.d);
    return t;
  }
  CATransform3D m = toParent(v, above);
  CGPoint p0 = project(m, a.x, a.y), p1 = project(m, a.x + 1, a.y), p2 = project(m, a.x, a.y + 1);
  CGAffineTransform t = {p1.x - p0.x, p1.y - p0.y, p2.x - p0.x, p2.y - p0.y, 0, 0};
  t.tx = p0.x - (a.x * t.a + a.y * t.c);
  t.ty = p0.y - (a.x * t.b + a.y * t.d);
  return t;
}

// From one layer's plane to another's: affine, or `m` when a layer on the way is seen in perspective.
typedef struct { CGAffineTransform t; BOOL deep; CATransform3D m; } Way;
static Way wayUp(CALayer *l) {
  Way w;
  w.deep = ApxLayerPerspective(l, &w.m);
  if (!w.deep) w.t = ApxLayerToParent(l);
  return w;
}
static Way straight(void) { return (Way){.t = CGAffineTransformIdentity}; }
static CATransform3D matrixOf(Way w) { return w.deep ? w.m : CATransform3DMakeAffineTransform(w.t); }
static Way join(Way a, Way b) {
  if (!a.deep && !b.deep) return (Way){.t = CGAffineTransformConcat(a.t, b.t)};
  return (Way){.deep = YES, .m = CATransform3DConcat(matrixOf(a), matrixOf(b))};
}
static Way back(Way w) {
  if (!w.deep) return (Way){.t = CGAffineTransformInvert(w.t)};
  return (Way){.deep = YES, .m = CATransform3DInvert(w.m)};
}
static CGPoint pointOn(Way w, CGPoint p) {
  return w.deep ? project(w.m, p.x, p.y) : CGPointApplyAffineTransform(p, w.t);
}
static CGRect rectOn(Way w, CGRect r) {
  if (!w.deep) return CGRectApplyAffineTransform(r, w.t);
  if (CGRectIsNull(r)) return r;
  r = CGRectStandardize(r);
  double x0 = INFINITY, y0 = INFINITY, x1 = -INFINITY, y1 = -INFINITY;
  for (int i = 0; i < 4; i++) {
    CGPoint p = project(w.m, r.origin.x + (i & 1) * r.size.width, r.origin.y + (i >> 1) * r.size.height);
    x0 = fmin(x0, p.x), x1 = fmax(x1, p.x), y0 = fmin(y0, p.y), y1 = fmax(y1, p.y);
  }
  return CGRectMake(x0, y0, x1 - x0, y1 - y0);
}
CGRect ApxLayerRectToParent(CALayer *l, CGRect r) { return rectOn(wayUp(l), r); }
static Way toRoot(CALayer *l, CALayer *__strong *root) {
  Way w = straight();
  while (l) {
    CALayer *up = l->_model ? l->_model->_superlayer : l->_superlayer;
    if (!up) break;
    w = join(w, wayUp(l));
    l = l->_model ? ([up presentationLayer] ?: up) : up;
  }
  *root = l;
  return w;
}
static CALayer *modelOf(CALayer *l) { return l && l->_model ? l->_model : l; }
static Way between(CALayer *from, CALayer *to) {
  if (from == to) return straight();
  if (from && to && from->_superlayer == to && !from->_model && !to->_model) return wayUp(from);
  CALayer *a, *b;
  Way s = toRoot(from, &a), t = toRoot(to, &b);
  if (modelOf(a) != modelOf(b)) {  // two trees, or no layer: what the roots' positions are in
    if (a) s = join(s, wayUp(a));
    if (b) t = join(t, wayUp(b));
  }
  return join(s, back(t));
}
- (CGPoint)convertPoint:(CGPoint)p fromLayer:(CALayer *)l {
  return pointOn(between(l, self), p);
}
- (CGPoint)convertPoint:(CGPoint)p toLayer:(CALayer *)l {
  return pointOn(between(self, l), p);
}
- (CGRect)convertRect:(CGRect)r fromLayer:(CALayer *)l {
  return rectOn(between(l, self), r);
}
- (CGRect)convertRect:(CGRect)r toLayer:(CALayer *)l {
  return rectOn(between(self, l), r);
}
- (BOOL)containsPoint:(CGPoint)p {
  return CGRectContainsPoint(_v.bounds, p);
}
- (CALayer *)hitTest:(CGPoint)p {
  if (_v.hidden || _v.opacity <= 0) return nil;
  CGPoint q = pointOn(back(wayUp(self)), p);
  BOOL inside = [self containsPoint:q];
  if (_v.masksToBounds && !inside) return nil;
  if (_mask && ![_mask hitTest:q]) return nil;
  for (CALayer *s in [(_model ? self.sublayers : ApxLayerSorted(self)) reverseObjectEnumerator]) {
    CALayer *hit = [s hitTest:q];
    if (hit) return hit;
  }
  return inside ? self : nil;
}

// ---- Layout ----
- (void)setNeedsLayout {
  if (_model) return;
  _needsLayout = 1;
  markUp(self, YES, NO);
  ApxCASetDirty();
}
- (BOOL)needsLayout {
  return _needsLayout;
}
- (void)layoutSublayers {
  id d = _view ?: (id)_delegate;
  if ([d respondsToSelector:@selector(layoutSublayersOfLayer:)]) [d layoutSublayersOfLayer:self];
}
// A layer that asks for its layout again from inside of it gets it, as it may need a few to come to rest, but not for
// ever, and what is around it does not multiply that. One that came to no rest gets only a few in each run after that: on a
// screen that never settles every frame and every touch would cost a hundred layouts. It may have changed and need more
// than those, though: the first times the rest follows in the next runs, and later each eighth run is a long one again.
enum { LAYOUTS = 100, LAYOUTS_AGAIN = 4, REST_FOLLOWS = 3, LONG_RUN = 8 };
static _Atomic unsigned gRuns;
static __thread unsigned gRun;  // one ApxCALayoutTree: an app may measure with one cell a thousand times, each a run of its own
static __thread char gNames[400];  // of the layers that did not settle in this one, or of their views
static __thread void *gRest;  // NSMutableArray of layers  // whose layout goes on in the next run
static void neverSettles(CALayer *l) {
  if (l->_restless) return;
  l->_restless = 1;
  const char *name = object_getClassName(l->_view ?: (id)l);
  size_t n = strlen(gNames);
  if (!strstr(gNames, name) && n + strlen(name) + 3 < sizeof gNames) snprintf(gNames + n, sizeof gNames - n, "%s%s", n ? ", " : "", name);
}
static void layoutOne(CALayer *l) {
  if (l->_layoutRun != gRun) {
    if (!l->_cut) l->_restless = l->_cuts = 0;
    l->_cut = 0;
    l->_layoutRun = gRun;
    l->_layouts = 0;
  }
  if (l->_layouts >= (l->_restless && (l->_cuts + 1) % LONG_RUN ? LAYOUTS_AGAIN : LAYOUTS)) {
    l->_needsLayout = 0;
    if (!l->_cut && l->_restless) {
      l->_cuts = l->_cuts < 2 * LONG_RUN - 1 ? l->_cuts + 1 : LONG_RUN;
      if (l->_cuts <= REST_FOLLOWS) [(__bridge NSMutableArray *)(gRest ?: (gRest = (__bridge_retained void *)[NSMutableArray array])) addObject:l];
    }
    l->_cut = 1;
    neverSettles(l);
    return;
  }
  l->_layouts++;
  apx_count(APX_COUNT_layouts);
  l->_needsLayout = 0;
  BOOL outer = l->_inLayout;
  l->_inLayout = 1;
  [l layoutSublayers];
  l->_inLayout = outer;
}
// Top down: a layer, then all its sublayers, and only then what is in those. So by the time a view's subviews are laid
// out its siblings have their own in place, which views that talk to a sibling from down there rely on.
static void layoutTree(CALayer *l) {
  for (int pass = 0; l->_needsLayout || l->_subNeedsLayout; pass++) {
    if (pass == 10 * LAYOUTS) {  // runs in runs, which begin to count again
      l->_needsLayout = l->_subNeedsLayout = 0;
      return neverSettles(l);
    }
    if (l->_needsLayout) layoutOne(l);
    if (l->_subNeedsLayout) {
      l->_subNeedsLayout = 0;
      for (CALayer *s in [l->_sublayers copy]) {
        if (s->_needsLayout && s->_superlayer == l) layoutOne(s);
      }
      for (CALayer *s in [l->_sublayers copy]) {
        if ((s->_needsLayout || s->_subNeedsLayout) && s->_superlayer == l) layoutTree(s);
      }
      if (l->_mask) layoutTree(l->_mask);
    }
  }
}
void ApxCALayoutTree(CALayer *l) {
  unsigned outer = gRun;
  gRun = ++gRuns;
  layoutTree(l);
  gRun = outer;
  if (outer) return;
  if (gRest) {
    NSArray *rest = (__bridge_transfer NSArray *)gRest;
    gRest = nil;
    for (CALayer *r in rest) [r setNeedsLayout];
  }
  if (!*gNames) return;
  apx_gap("a layout that never settles (setNeedsLayout from its own layoutSubviews)");
  static _Atomic int told;
  if (told++ < 5) apx_log([NSString stringWithFormat:@"asking for layout again and again: %s", gNames].UTF8String);
  *gNames = 0;
}
- (void)layoutIfNeeded {
  CALayer *top = self;
  while (top->_superlayer && top->_superlayer->_needsLayout && !top->_superlayer->_inLayout) top = top->_superlayer;
  if (top->_needsLayout || top->_subNeedsLayout) ApxCALayoutTree(top);
}
- (CGSize)preferredFrameSize {
  return _v.bounds.size;
}

// ---- Display ----
BOOL ApxLayerHasDrawing(CALayer *l) {
  static IMP draw, display;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    draw = class_getMethodImplementation([CALayer class], @selector(drawInContext:));
    display = class_getMethodImplementation([CALayer class], @selector(display));
  });
  id d = l->_delegate;
  if (l->_view) {
    if ([(id<ApxLayerView>)l->_view _apxDrawsLayer]) return YES;
  } else if ([d respondsToSelector:@selector(displayLayer:)] || [d respondsToSelector:@selector(drawLayer:
                                                                                                inContext:)]) {
    return YES;
  }
  Class c = object_getClass(l);
  return class_getMethodImplementation(c, @selector(drawInContext:)) != draw ||
         class_getMethodImplementation(c, @selector(display)) != display;
}
- (void)setNeedsDisplay {
  if (_model) return;
  _needsDisplay = 1;
  markUp(self, NO, YES);
  ApxCASetDirty();
}
- (void)setNeedsDisplayInRect:(CGRect)r {
  [self setNeedsDisplay];
}
- (BOOL)needsDisplay {
  return _needsDisplay;
}
- (void)displayIfNeeded {
  if (!_needsDisplay) return;
  _needsDisplay = 0;
  if (ApxLayerHasDrawing(self)) [self display];
  ApxCANeedsRender();
}
void ApxCADisplayTree(CALayer *l) {
  if (l->_v.hidden) return;
  if (l->_needsDisplay) [l displayIfNeeded];
  if (!l->_subNeedsDisplay) return;
  l->_subNeedsDisplay = 0;
  for (CALayer *s in [l->_sublayers copy]) {
    if ((s->_needsDisplay || s->_subNeedsDisplay) && !s->_v.hidden) ApxCADisplayTree(s);
  }
  if (l->_mask) ApxCADisplayTree(l->_mask);
}
- (void)display {
  id d = _view ?: (id)_delegate;
  if ([d respondsToSelector:@selector(displayLayer:)]) {
    [d displayLayer:self];
    return;
  }
  apx_count(APX_COUNT_displays);
  ApxLayerRemember(self);
  double scale = _v.contentsScale;
  int w = (int)ceil(_v.bounds.size.width * scale - 0.01), h = (int)ceil(_v.bounds.size.height * scale - 0.01);
  if (_backing) cairo_surface_destroy(_backing);
  _backing = NULL;
  [showing(_contents) _apxShown:-1];
  _contents = nil;
  if (w <= 0 || h <= 0) return;
  if (w > 16384 || h > 16384) {
    apx_gap("CALayer: a backing store over 16384 pixels wide or high");
    return;
  }
  // Drawing may ask for another display, so the surface belongs to the layer only when it is done.
  cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cairo_t *cr = cairo_create(surface);
  cairo_scale(cr, scale, scale);
  cairo_translate(cr, -_v.bounds.origin.x, -_v.bounds.origin.y);
  CGContextRef ctx = ApxCGContextCreateWithCairo(cr, scale);
  if ([d respondsToSelector:@selector(layerWillDraw:)]) [d layerWillDraw:self];
  [self drawInContext:ctx];
  CGContextRelease(ctx);
  cairo_destroy(cr);
  cairo_surface_flush(surface);
  if (_backing) cairo_surface_destroy(_backing);
  _backing = surface;
  _needsDisplay =
      0;  // asked for while drawing, it counts as done: a label that marks a link as it draws would never end
}
- (void)drawInContext:(CGContextRef)ctx {
  id d = _view ?: (id)_delegate;
  if ([d respondsToSelector:@selector(drawLayer:inContext:)]) [d drawLayer:self inContext:ctx];
}
// Layers are drawn with cairo, in its byte order. A bitmap with another one gets a picture of what was drawn.
static BOOL isCairoOrder(CGContextRef ctx) {
  if (!CGBitmapContextGetWidth(ctx)) return YES;  // not a bitmap: made around a cairo context
  uint32_t info = CGBitmapContextGetBitmapInfo(ctx), alpha = info & kCGBitmapAlphaInfoMask;
  return CGBitmapContextGetBitsPerPixel(ctx) == 32 && CGBitmapContextGetBitsPerComponent(ctx) == 8 &&
         (info & kCGBitmapByteOrderMask) == kCGBitmapByteOrder32Little &&
         (alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaNoneSkipFirst);
}
- (void)renderInContext:(CGContextRef)ctx {
  if (!ctx) return;
  ApxCADisplayTree(_model ?: self);
  cairo_t *cr = ApxCGContextGetCairo(ctx);
  CGAffineTransform m = CGContextGetCTM(ctx);
  if (isCairoOrder(ctx)) {
    cairo_save(cr);
    ApxCARenderInContext(self, cr);
    cairo_restore(cr);
    return;
  }
  cairo_matrix_t user;
  cairo_get_matrix(cr, &user);
  int w = (int)CGBitmapContextGetWidth(ctx), h = (int)CGBitmapContextGetHeight(ctx);
  cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cairo_t *own = cairo_create(surface);
  cairo_set_matrix(own, &user);
  ApxCARenderInContext(self, own);
  cairo_destroy(own);
  cairo_surface_flush(surface);
  CGImageRef image = ApxCGImageCreateWithSurface(surface);
  cairo_surface_destroy(surface);
  CGContextSaveGState(ctx);
  CGContextConcatCTM(ctx, CGAffineTransformInvert(m));
  CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
  CGContextRestoreGState(ctx);
  CGImageRelease(image);
}
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
}
- (BOOL)_apxHasOwnContent {
  return NO;
}
- (CGRect)_apxContentReach {
  return _v.bounds;
}

// ---- Actions ----
- (id<CAAction>)actionForKey:(NSString *)event {
  id d = _view ?: (id)_delegate;
  if ([d respondsToSelector:@selector(actionForLayer:forKey:)]) {
    id<CAAction> a = [d actionForLayer:self forKey:event];
    if (a) return a == (id)[NSNull null] ? nil : a;
  }
  id<CAAction> a = _actions[event] ?: ((NSDictionary *)_style[@"actions"])[event];
  if (!a) a = [[self class] defaultActionForKey:event];
  if (a) return a == (id)[NSNull null] ? nil : a;
  if (![animatableKeys() containsObject:event] || !ApxLayerIsShown(self)) return nil;
  CABasicAnimation *basic = [CABasicAnimation animationWithKeyPath:event];
  basic.fromValue = ApxLayerValueToAnimate(_anims.count ? [self presentationLayer] : self, event);
  basic.duration = [CATransaction animationDuration];
  basic.timingFunction =
      [CATransaction animationTimingFunction] ?: [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionDefault];
  return basic;
}

// ---- Timing ----
#define TIMING(type, name, Name)   \
  -(type)name {                    \
    return _v.name;                \
  }                                \
  -(void)set##Name : (type)value { \
    _v.name = value;               \
    ApxCASetDirty();               \
  }
TIMING(CFTimeInterval, beginTime, BeginTime)
TIMING(CFTimeInterval, duration, Duration)
TIMING(CFTimeInterval, timeOffset, TimeOffset)
TIMING(CFTimeInterval, repeatDuration, RepeatDuration)
TIMING(float, speed, Speed)
TIMING(float, repeatCount, RepeatCount)
TIMING(BOOL, autoreverses, Autoreverses)
double ApxLayerTime(CALayer *l, double t) {
  if (l->_superlayer) t = ApxLayerTime(l->_superlayer, t);
  return (t - l->_v.beginTime) * l->_v.speed + l->_v.timeOffset;
}
static double globalTime(CALayer *l, double t) {
  double speed = l->_v.speed != 0 ? l->_v.speed : 1;
  t = (t - l->_v.timeOffset) / speed + l->_v.beginTime;
  return l->_superlayer ? globalTime(l->_superlayer, t) : t;
}
- (CFTimeInterval)convertTime:(CFTimeInterval)t fromLayer:(CALayer *)l {
  return ApxLayerTime(_model ?: self, l ? globalTime(l->_model ?: l, t) : t);
}
- (CFTimeInterval)convertTime:(CFTimeInterval)t toLayer:(CALayer *)l {
  double g = globalTime(_model ?: self, t);
  return l ? ApxLayerTime(l->_model ?: l, g) : g;
}

// ---- Scrolling ----
- (void)scrollPoint:(CGPoint)p {
  for (CALayer *l = self; l; l = l->_superlayer) {
    if (![l isKindOfClass:[CAScrollLayer class]]) continue;
    [(CAScrollLayer *)l scrollToPoint:[self convertPoint:p toLayer:l]];
    return;
  }
}
- (void)scrollRectToVisible:(CGRect)r {
  for (CALayer *l = self; l; l = l->_superlayer) {
    if (![l isKindOfClass:[CAScrollLayer class]]) continue;
    [(CAScrollLayer *)l scrollToRect:[self convertRect:r toLayer:l]];
    return;
  }
}
- (CGRect)visibleRect {
  CGRect r = _v.bounds;
  for (CALayer *p = _superlayer; p; p = p->_superlayer) {
    if (p->_v.masksToBounds || !p->_superlayer) r = CGRectIntersection(r, [self convertRect:p->_v.bounds fromLayer:p]);
  }
  return CGRectIsNull(r) ? CGRectZero : r;
}

- (NSString *)description {
  if (_name) return [NSString stringWithFormat:@"<%@:%p; name = %@>", [self class], self, _name];
  return [NSString stringWithFormat:@"<%@: %p>", [self class], self];
}
@end
