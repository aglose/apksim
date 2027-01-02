// Layers, animations and emitter cells in archives: each property under its name, and the values a layer or an animation keeps for
// keys it does not know. No format is documented, so the keys are our own choice. Not in an archive (UNDOCUMENTED): the delegate, the
// running animations, and what a layer's own drawing made, which is drawn again after reading.
#import "../ImageIO/ImageIO_Private.h"
#import "QuartzCore_Private.h"
#import <CoreText/CoreText.h>
#import <UIKit/UIFont.h>
#import <UIKit/UIImage.h>
#import <objc/runtime.h>
#include <math.h>
#include <string.h>

enum { kDeep = 32 };  // arrays in arrays

// ---- Values without a coding of their own: colours, paths, pictures and CATransform3D ----
@interface ApxCAValue : NSObject <NSSecureCoding> {
 @package
  id _value;
}
@end
static BOOL is(id value, CFTypeID type) { return value && CFGetTypeID((__bridge CFTypeRef)value) == type; }
typedef struct { NSMutableData *data; } Elements;
static void append(void *info, const CGPathElement *e) {
  static const int points[] = {1, 1, 2, 3, 0};
  double row[7] = {e->type};
  for (int i = 0; i < points[e->type]; i++) row[1 + 2 * i] = e->points[i].x, row[2 + 2 * i] = e->points[i].y;
  [((Elements *)info)->data appendBytes:row length:sizeof row];
}
static CGPathRef CF_RETURNS_RETAINED pathFrom(NSData *data) {
  CGMutablePathRef p = CGPathCreateMutable();
  double r[7];
  for (NSUInteger at = 0; at + sizeof r <= data.length; at += sizeof r) {
    [data getBytes:r range:NSMakeRange(at, sizeof r)];
    for (int i = 1; i < 7; i++) if (!isfinite(r[i])) r[i] = 0;
    if (r[0] == kCGPathElementMoveToPoint) CGPathMoveToPoint(p, NULL, r[1], r[2]);
    if (CGPathIsEmpty(p)) continue;  // without a point to start from
    if (r[0] == kCGPathElementAddLineToPoint) CGPathAddLineToPoint(p, NULL, r[1], r[2]);
    if (r[0] == kCGPathElementAddQuadCurveToPoint) CGPathAddQuadCurveToPoint(p, NULL, r[1], r[2], r[3], r[4]);
    if (r[0] == kCGPathElementAddCurveToPoint) CGPathAddCurveToPoint(p, NULL, r[1], r[2], r[3], r[4], r[5], r[6]);
    if (r[0] == kCGPathElementCloseSubpath) CGPathCloseSubpath(p);
  }
  return p;
}
@implementation ApxCAValue
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  if (is(_value, CGColorGetTypeID())) {
    CGColorRef color = (__bridge CGColorRef)_value;
    CGColorSpaceRef space = CGColorGetColorSpace(color);
    NSString *name = (__bridge NSString *)CGColorSpaceGetName(space);
    size_t n = CGColorGetNumberOfComponents(color);
    CGFloat rgba[4];
    const CGFloat *v = CGColorGetComponents(color);
    BOOL plain = v && !CGColorGetPattern(color) && CGColorSpaceGetModel(space) <= kCGColorSpaceModelCMYK;
    // Of a pattern its average is left, of a space that has no name the colour in sRGB.
    if (!plain || (!name && CGColorSpaceGetModel(space) == kCGColorSpaceModelRGB)) ApxCGColorGetRGBA(color, rgba), v = rgba, n = 4, name = nil;
    NSMutableArray *numbers = [NSMutableArray array];
    for (size_t i = 0; i < n; i++) [numbers addObject:@(v[i])];
    [c encodeObject:numbers forKey:@"color"];
    [c encodeObject:name forKey:@"space"];
  } else if (is(_value, CGPathGetTypeID())) {
    Elements e = {[NSMutableData data]};
    CGPathApply((__bridge CGPathRef)_value, &e, append);
    [c encodeObject:[e.data copy] forKey:@"path"];
  } else if (is(_value, CGImageGetTypeID())) {
    [c encodeObject:UIImagePNGRepresentation([UIImage imageWithCGImage:(__bridge CGImageRef)_value]) forKey:@"image"];
  } else {
    CATransform3D t = [_value CATransform3DValue];
    [c encodeObject:[NSData dataWithBytes:&t length:sizeof t] forKey:@"transform"];
  }
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  NSArray *color = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSNumber class], nil] forKey:@"color"];
  NSData *path = [c decodeObjectOfClass:[NSData class] forKey:@"path"], *image = [c decodeObjectOfClass:[NSData class] forKey:@"image"],
         *transform = [c decodeObjectOfClass:[NSData class] forKey:@"transform"];
  if ([color isKindOfClass:[NSArray class]]) {
    CGFloat v[5] = {0};
    NSUInteger n = color.count;
    for (NSUInteger i = 0; i < MIN(n, 5); i++) if ([color[i] isKindOfClass:[NSNumber class]]) v[i] = [color[i] doubleValue];
    NSString *name = [c decodeObjectOfClass:[NSString class] forKey:@"space"];
    CGColorSpaceRef space = name ? CGColorSpaceCreateWithName((__bridge CFStringRef)name) : NULL;
    if (!space || CGColorSpaceGetNumberOfComponents(space) + 1 != n) {
      CGColorSpaceRelease(space);
      space = n == 2 ? CGColorSpaceCreateDeviceGray() : n == 5 ? CGColorSpaceCreateDeviceCMYK() : CGColorSpaceCreateDeviceRGB();
    }
    _value = CFBridgingRelease(CGColorCreate(space, v));
    CGColorSpaceRelease(space);
  } else if ([path isKindOfClass:[NSData class]]) {
    _value = CFBridgingRelease(pathFrom(path));
  } else if ([image isKindOfClass:[NSData class]]) {
    _value = CFBridgingRelease(ApxImageDecode(image, NULL));
  } else if ([transform isKindOfClass:[NSData class]] && transform.length == sizeof(CATransform3D)) {
    CATransform3D t;
    [transform getBytes:&t length:sizeof t];
    _value = [NSValue valueWithCATransform3D:t];
  }
  return _value ? self : nil;
}
@end

// What an archive with secure coding may have in it.
static NSSet<Class> *allowed(void) {
  static NSSet *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    all = [NSSet setWithObjects:[NSArray class], [NSDictionary class], [NSString class], [NSNumber class], [NSValue class], [NSData class], [NSDate class],
                                [NSNull class], [NSAttributedString class], [UIFont class], [ApxCAValue class], [CALayer class], [CAAnimation class],
                                [CAEmitterCell class], [CAMediaTimingFunction class], [CAValueFunction class], [UIColor class], [UIImage class], [NSURL class],
                                [NSUUID class], [NSSet class], nil];
  });
  return all;
}
// What stands for a value in the archive; nil for one that cannot be in it.
static id pack(id v, int depth, BOOL secure) {
  if (!v) return [NSNull null];  // it may have another value in a new object
  if (depth > kDeep) return nil;
  if ([v isKindOfClass:[NSArray class]]) {
    NSMutableArray *all = [NSMutableArray array];
    for (id o in v) {
      id p = pack(o, depth + 1, secure);
      if (p) [all addObject:p];
    }
    return all;
  }
  if ([v isKindOfClass:[NSDictionary class]]) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (id key in v) {
      id p = [key isKindOfClass:[NSString class]] ? pack(v[key], depth + 1, secure) : nil;
      if (p) all[key] = p;
    }
    return all;
  }
  if (is(v, CGColorGetTypeID()) || is(v, CGPathGetTypeID()) || is(v, CGImageGetTypeID()) ||
      ([v isKindOfClass:[NSValue class]] && !strncmp([v objCType], "{CATransform3D", 14))) {
    ApxCAValue *p = [ApxCAValue new];
    p->_value = v;
    return p;
  }
  if (![v conformsToProtocol:@protocol(NSCoding)]) return nil;
  if (!secure) return v;
  for (Class cls in allowed()) if ([v isKindOfClass:cls]) return v;
  return nil;  // it could not be read again, and all the rest with it
}
static id unpack(id p, int depth) {
  static __thread int left;  // an archive can name one array in many others
  if (!depth) left = 1 << 20;
  if (--left < 0) return nil;
  if (depth > kDeep) return nil;
  if ([p isKindOfClass:[ApxCAValue class]]) return ((ApxCAValue *)p)->_value;
  if ([p isKindOfClass:[NSArray class]]) {
    NSMutableArray *all = [NSMutableArray array];
    for (id o in p) {
      id v = unpack(o, depth + 1);
      if (v) [all addObject:v];
    }
    return [all copy];
  }
  if (![p isKindOfClass:[NSDictionary class]]) return p;
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (id key in p) all[key] = unpack(((NSDictionary *)p)[key], depth + 1);
  return [all copy];
}

// ---- Properties by name ----
// What key-value coding gives no object for.
static id valueOf(id o, NSString *key) {
  if ([key isEqualToString:@"path"]) return (__bridge id)((CAKeyframeAnimation *)o).path;  // a shape layer's likewise
  if ([key isEqualToString:@"instanceColor"]) return (__bridge id)((CAReplicatorLayer *)o).instanceColor;
  if ([key isEqualToString:@"font"]) {
    id font = (__bridge id)((CATextLayer *)o).font;
    if (!font || [font isKindOfClass:[UIFont class]] || [font isKindOfClass:[NSString class]]) return font;
    if (is(font, CGFontGetTypeID())) return CFBridgingRelease(CGFontCopyPostScriptName((__bridge CGFontRef)font));
    return is(font, CTFontGetTypeID()) ? CFBridgingRelease(CTFontCopyPostScriptName((__bridge CTFontRef)font)) : nil;
  }
  if ([key isEqualToString:@"preferredFrameRateRange"]) {
    CAFrameRateRange r = ((CAAnimation *)o).preferredFrameRateRange;
    return @[ @(r.minimum), @(r.maximum), @(r.preferred) ];
  }
  return [o valueForKey:key];
}
static void setValue(id o, NSString *key, id v) {
  if ([key isEqualToString:@"path"]) ((CAKeyframeAnimation *)o).path = (__bridge CGPathRef)v;
  else if ([key isEqualToString:@"instanceColor"]) ((CAReplicatorLayer *)o).instanceColor = (__bridge CGColorRef)v;
  else if ([key isEqualToString:@"font"]) ((CATextLayer *)o).font = (__bridge CFTypeRef)v;
  else if ([key isEqualToString:@"preferredFrameRateRange"]) {
    if ([v count] == 3) ((CAAnimation *)o).preferredFrameRateRange = CAFrameRateRangeMake([v[0] floatValue], [v[1] floatValue], [v[2] floatValue]);
  } else [o setValue:v forKey:key];
}
static BOOL allAre(NSArray *a, Class cls) {
  if (![a isKindOfClass:[NSArray class]]) return NO;
  for (id o in a) if (![o isKindOfClass:cls]) return NO;
  return YES;
}
// Whether the property can have a value that an archive names.
static BOOL fits(id o, NSString *key, id v) {
  static NSDictionary<NSString *, Class> *elements;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    Class number = [NSNumber class];
    elements = @{@"locations" : number, @"lineDashPattern" : number, @"keyTimes" : number, @"tensionValues" : number, @"continuityValues" : number,
                 @"biasValues" : number, @"preferredFrameRateRange" : number, @"timingFunctions" : [CAMediaTimingFunction class],
                 @"emitterCells" : [CAEmitterCell class], @"animations" : [CAAnimation class]};
  });
  if (elements[key]) return !v || allAre(v, elements[key]);
  if ([key isEqualToString:@"colors"]) {
    if (v && ![v isKindOfClass:[NSArray class]]) return NO;
    for (id c in v) if (!is(c, CGColorGetTypeID())) return NO;
    return YES;
  }
  if ([key isEqualToString:@"font"]) return !v || [v isKindOfClass:[UIFont class]] || [v isKindOfClass:[NSString class]];
  if ([key isEqualToString:@"string"]) return !v || [v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSAttributedString class]];
  if ([key isEqualToString:@"contents"]) return !v || is(v, CGImageGetTypeID());
  objc_property_t p = class_getProperty([o class], key.UTF8String);
  char *type = p ? property_copyAttributeValue(p, "T") : NULL;
  BOOL fine;
  if (!type) fine = [key isEqualToString:@"fillMode"] ? [v isKindOfClass:[NSString class]] : [v isKindOfClass:[NSNumber class]];
  else if (!strncmp(type, "^{CGColor", 9)) fine = !v || is(v, CGColorGetTypeID());
  else if (!strncmp(type, "^{CGPath", 8)) fine = !v || is(v, CGPathGetTypeID());
  else if (*type == '{') fine = [v isKindOfClass:[NSValue class]] && !strncmp([v objCType], type, strcspn(type, "=") + 1);
  else if (*type == '@' && type[1] == '"' && type[2] != '<') {
    char name[64] = "";
    sscanf(type + 2, "%63[^\"<]", name);
    fine = !v || [v isKindOfClass:objc_getClass(name)];
  } else fine = *type == '@' || [v isKindOfClass:[NSNumber class]];
  free(type);
  return fine;
}
static void encode(id o, NSCoder *c, NSArray<NSString *> *keys) {
  BOOL asks = [o respondsToSelector:@selector(shouldArchiveValueForKey:)];
  for (NSString *key in keys) {
    id p = asks && ![o shouldArchiveValueForKey:key] ? nil : pack(valueOf(o, key), 0, c.requiresSecureCoding);
    if (p) [c encodeObject:p forKey:key];
  }
}
static void decode(id o, NSCoder *c, NSArray<NSString *> *keys) {
  for (NSString *key in keys) {
    if (![c containsValueForKey:key]) continue;
    id p = [c decodeObjectOfClasses:allowed() forKey:key], v = p == [NSNull null] ? nil : unpack(p, 0);
    if (p && fits(o, key, v)) setValue(o, key, v);
  }
}
static NSDictionary *extraOf(id o, NSDictionary *extra, BOOL secure) {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *key in extra) if ([o shouldArchiveValueForKey:key]) all[key] = extra[key];
  return all.count ? pack(all, 0, secure) : nil;
}
static NSMutableDictionary *readExtra(id o, NSCoder *c) {
  NSDictionary *p = [c decodeObjectOfClasses:allowed() forKey:@"apx.values"];
  if (![p isKindOfClass:[NSDictionary class]]) return nil;
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *key in p) {
    id v = unpack(p[key], 0);
    BOOL declared = [key isKindOfClass:[NSString class]] && class_getProperty([o class], key.UTF8String);
    if ([key isKindOfClass:[NSString class]] && v && v != [NSNull null] && (!declared || fits(o, key, v))) all[key] = v;
  }
  return all;
}
#define TIMING @"beginTime", @"duration", @"timeOffset", @"repeatDuration", @"speed", @"repeatCount", @"autoreverses", @"fillMode"

// The names of all properties, those of the superclasses first. An app's class has its own coding for what it adds.
static NSArray<NSString *> *keysOf(Class cls) {
  static NSDictionary<NSString *, NSArray *> *table;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    table = @{
      @"CALayer" : @[
        TIMING, @"anchorPoint", @"anchorPointZ", @"bounds", @"position", @"zPosition", @"transform", @"sublayerTransform", @"hidden", @"doubleSided",
        @"geometryFlipped", @"masksToBounds", @"mask", @"contents", @"contentsRect", @"contentsCenter", @"contentsGravity", @"contentsScale",
        @"contentsFormat", @"minificationFilter", @"magnificationFilter", @"minificationFilterBias", @"opaque", @"needsDisplayOnBoundsChange",
        @"drawsAsynchronously", @"edgeAntialiasingMask", @"allowsEdgeAntialiasing", @"allowsGroupOpacity", @"backgroundColor", @"cornerRadius",
        @"maskedCorners", @"cornerCurve", @"borderWidth", @"borderColor", @"opacity", @"shouldRasterize", @"rasterizationScale", @"shadowColor",
        @"shadowOpacity", @"shadowOffset", @"shadowRadius", @"shadowPath", @"actions", @"name", @"style"
      ],
      @"CAShapeLayer" : @[
        @"path", @"fillColor", @"fillRule", @"strokeColor", @"strokeStart", @"strokeEnd", @"lineWidth", @"miterLimit", @"lineCap", @"lineJoin",
        @"lineDashPhase", @"lineDashPattern"
      ],
      @"CAGradientLayer" : @[ @"colors", @"locations", @"startPoint", @"endPoint", @"type" ],
      @"CATextLayer" : @[ @"string", @"font", @"fontSize", @"foregroundColor", @"wrapped", @"truncationMode", @"alignmentMode", @"allowsFontSubpixelQuantization" ],
      @"CAReplicatorLayer" : @[
        @"instanceCount", @"preservesDepth", @"instanceDelay", @"instanceTransform", @"instanceColor", @"instanceRedOffset", @"instanceGreenOffset",
        @"instanceBlueOffset", @"instanceAlphaOffset"
      ],
      @"CAScrollLayer" : @[ @"scrollMode" ],
      @"CATiledLayer" : @[ @"levelsOfDetail", @"levelsOfDetailBias", @"tileSize" ],
      @"CAEmitterLayer" : @[
        @"emitterCells", @"birthRate", @"lifetime", @"emitterPosition", @"emitterZPosition", @"emitterSize", @"emitterDepth", @"emitterShape",
        @"emitterMode", @"renderMode", @"preservesDepth", @"velocity", @"scale", @"spin", @"seed"
      ],
      @"CAAnimation" : @[ TIMING, @"timingFunction", @"removedOnCompletion", @"preferredFrameRateRange" ],
      @"CAPropertyAnimation" : @[ @"keyPath", @"additive", @"cumulative", @"valueFunction" ],
      @"CABasicAnimation" : @[ @"fromValue", @"toValue", @"byValue" ],
      @"CAKeyframeAnimation" : @[
        @"values", @"path", @"keyTimes", @"timingFunctions", @"calculationMode", @"tensionValues", @"continuityValues", @"biasValues", @"rotationMode"
      ],
      @"CASpringAnimation" : @[ @"mass", @"stiffness", @"damping", @"initialVelocity", @"allowsOverdamping" ],
      @"CATransition" : @[ @"type", @"subtype", @"startProgress", @"endProgress" ],
      @"CAAnimationGroup" : @[ @"animations" ],
      @"CAEmitterCell" : @[
        TIMING, @"name", @"enabled", @"birthRate", @"lifetime", @"lifetimeRange", @"emissionLatitude", @"emissionLongitude", @"emissionRange",
        @"velocity", @"velocityRange", @"xAcceleration", @"yAcceleration", @"zAcceleration", @"scale", @"scaleRange", @"scaleSpeed", @"spin",
        @"spinRange", @"color", @"redRange", @"greenRange", @"blueRange", @"alphaRange", @"redSpeed", @"greenSpeed", @"blueSpeed", @"alphaSpeed",
        @"contents", @"contentsRect", @"contentsScale", @"emitterCells"
      ],
    };
  });
  NSArray *all = @[];
  for (; cls; cls = [cls superclass]) {
    NSArray *own = table[NSStringFromClass(cls)];
    if (own) all = [own arrayByAddingObjectsFromArray:all];
  }
  return all;
}

@implementation CALayer (ApxArchiving)
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  decode(self, c, keysOf([self class]));
  NSDictionary *extra = readExtra(self, c);
  if (extra) _extra = [extra mutableCopy];
  NSArray *sublayers = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [CALayer class], nil] forKey:@"sublayers"];
  if ([sublayers isKindOfClass:[NSArray class]])
    for (CALayer *s in sublayers) if ([s isKindOfClass:[CALayer class]] && ApxLayerRoot(self) != s) [self addSublayer:s];
  if ([c decodeBoolForKey:@"apx.draws"]) [self setNeedsDisplay];
  [CATransaction commit];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  encode(self, c, keysOf([self class]));
  [c encodeObject:extraOf(self, _extra, c.requiresSecureCoding) forKey:@"apx.values"];
  if (_sublayers.count && [self shouldArchiveValueForKey:@"sublayers"]) [c encodeObject:[_sublayers copy] forKey:@"sublayers"];
  [c encodeBool:_backing != NULL forKey:@"apx.draws"];
}
@end

@implementation CAAnimation (ApxArchiving)
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  decode(self, c, keysOf([self class]));
  _extra = readExtra(self, c);
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  encode(self, c, keysOf([self class]));
  [c encodeObject:extraOf(self, _extra, c.requiresSecureCoding) forKey:@"apx.values"];
}
@end

@implementation CAEmitterCell (ApxArchiving)
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) decode(self, c, keysOf([self class]));
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { encode(self, c, keysOf([self class])); }
@end
