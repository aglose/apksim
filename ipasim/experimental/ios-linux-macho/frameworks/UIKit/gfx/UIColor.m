#import <UIKit/UIColor.h>
#import <UIKit/UIGraphics.h>
#import <UIKit/UIImage.h>
#import <UIKit/UITraitCollection.h>
#import "CoreGraphics/CGPrivate.h"
#import "Resources_Private.h"
#include "apx.h"
#include <math.h>

typedef UIColor * (^Provider)(UITraitCollection *);

// UIKit/resources/Catalog.m: the colour of the bundle's Assets.car, nil when it has none of that name.
UIColor *apx_catalog_color(NSString *name, NSBundle *bundle, UITraitCollection *traits);

@implementation UIColor {
  CGColorRef _cg;       // nil for a dynamic colour
  Provider _provider;
  NSString *_name;      // of a system colour
  UIColor *_resolved[4];  // by style and level, so that -CGColor's result lives as long as the colour
  UIImage *_pattern;
  CIColor *_ci;
}

- (instancetype)_initApxWithSpace:(CFStringRef)name components:(const CGFloat *)c {
  if ((self = [super init])) {
    CGColorSpaceRef s = CGColorSpaceCreateWithName(name);
    _cg = CGColorCreate(s, c);
    CGColorSpaceRelease(s);
  }
  return self;
}
- (UIColor *)initWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
  return [self _initApxWithSpace:kCGColorSpaceExtendedGray components:(CGFloat[]){white, alpha}];
}
- (UIColor *)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
  return [self _initApxWithSpace:kCGColorSpaceExtendedSRGB components:(CGFloat[]){red, green, blue, alpha}];
}
- (UIColor *)initWithDisplayP3Red:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
  return [self _initApxWithSpace:kCGColorSpaceDisplayP3 components:(CGFloat[]){red, green, blue, alpha}];
}
- (UIColor *)initWithHue:(CGFloat)h saturation:(CGFloat)s brightness:(CGFloat)v alpha:(CGFloat)a {
  h = h - floor(h);
  s = fmin(fmax(s, 0), 1);
  v = fmin(fmax(v, 0), 1);
  CGFloat f = h * 6, i = floor(f), p, q, t;
  f -= i;
  p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
  switch ((int)i % 6) {
    case 0: return [self initWithRed:v green:t blue:p alpha:a];
    case 1: return [self initWithRed:q green:v blue:p alpha:a];
    case 2: return [self initWithRed:p green:v blue:t alpha:a];
    case 3: return [self initWithRed:p green:q blue:v alpha:a];
    case 4: return [self initWithRed:t green:p blue:v alpha:a];
    default: return [self initWithRed:v green:p blue:q alpha:a];
  }
}
- (UIColor *)initWithCGColor:(CGColorRef)cgColor {
  if (!cgColor) return nil;
  if ((self = [super init])) _cg = CGColorRetain(cgColor);
  return self;
}
- (UIColor *)initWithPatternImage:(UIImage *)image {
  if (!image) [NSException raise:NSInvalidArgumentException format:@"-[UIColor initWithPatternImage:]: image is nil"];
  if ((self = [super init])) {
    _pattern = image;
    _cg = ApxCGColorCreateWithPatternImage(image.CGImage, image.scale);
  }
  return self;
}
- (UIColor *)initWithDynamicProvider:(Provider)provider {
  if ((self = [super init])) _provider = [provider copy];
  return self;
}
- (void)dealloc { CGColorRelease(_cg); }

+ (UIColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
  return [[self alloc] initWithWhite:white alpha:alpha];
}
+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
  return [[self alloc] initWithRed:red green:green blue:blue alpha:alpha];
}
+ (UIColor *)colorWithHue:(CGFloat)h saturation:(CGFloat)s brightness:(CGFloat)b alpha:(CGFloat)alpha {
  return [[self alloc] initWithHue:h saturation:s brightness:b alpha:alpha];
}
+ (UIColor *)colorWithDisplayP3Red:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
  return [[self alloc] initWithDisplayP3Red:red green:green blue:blue alpha:alpha];
}
- (UIColor *)initWithCIColor:(CIColor *)c {
  self = [self initWithRed:c.red green:c.green blue:c.blue alpha:c.alpha];
  _ci = c;
  return self;
}
+ (UIColor *)colorWithCIColor:(CIColor *)c { return [[self alloc] initWithCIColor:c]; }
- (CIColor *)CIColor {
  if (!_ci) [NSException raise:NSInvalidArgumentException format:@"*** -CIColor not defined for the UIColor %@; need to first convert colorspace.", self];
  return _ci;
}
+ (UIColor *)colorWithCGColor:(CGColorRef)cgColor { return [[self alloc] initWithCGColor:cgColor]; }
+ (UIColor *)colorWithPatternImage:(UIImage *)image { return [[self alloc] initWithPatternImage:image]; }
+ (UIColor *)colorWithDynamicProvider:(Provider)provider { return [[self alloc] initWithDynamicProvider:provider]; }
+ (UIColor *)colorNamed:(NSString *)name {
  return [self colorNamed:name inBundle:nil compatibleWithTraitCollection:nil];
}
+ (UIColor *)colorNamed:(NSString *)name
                         inBundle:(NSBundle *)bundle
    compatibleWithTraitCollection:(UITraitCollection *)traits {
  return name ? apx_catalog_color(name, bundle, traits) : nil;
}

// ---- Dynamic colours ----

- (UIColor *)resolvedColorWithTraitCollection:(UITraitCollection *)traits {
  if (!_provider) return self;
  UIUserInterfaceStyle style = traits.userInterfaceStyle;
  UIUserInterfaceLevel level = traits.userInterfaceLevel;
  int slot = (style == UIUserInterfaceStyleDark ? 1 : 0) + (level == UIUserInterfaceLevelElevated ? 2 : 0);
  @synchronized(self) {
    // An app's provider may look at any trait, so only system colours are remembered as answers.
    if (_name && _resolved[slot]) return _resolved[slot];
  }
  UIColor *c = _provider(traits ?: [UITraitCollection currentTraitCollection]);
  c = [c resolvedColorWithTraitCollection:traits];
  if (!c) c = [UIColor clearColor];
  @synchronized(self) {
    if (!_name && [_resolved[slot] isEqual:c]) return _resolved[slot];
    _resolved[slot] = c;
  }
  return c;
}
- (UIColor *)_apxNow {
  return _provider ? [self resolvedColorWithTraitCollection:[UITraitCollection currentTraitCollection]] : self;
}
- (CGColorRef)CGColor { return _provider ? [self _apxNow]->_cg : _cg; }

- (UIColor *)colorWithAlphaComponent:(CGFloat)alpha {
  if (_provider) {
    UIColor *whole = self;
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
      return [[whole resolvedColorWithTraitCollection:traits] colorWithAlphaComponent:alpha];
    }];
  }
  CGColorRef c = CGColorCreateCopyWithAlpha(_cg, alpha);
  UIColor *color = [[UIColor alloc] initWithCGColor:c];
  color->_pattern = _pattern;
  CGColorRelease(c);
  return color;
}

// ---- Drawing and components ----

- (void)setFill { CGContextSetFillColorWithColor(UIGraphicsGetCurrentContext(), self.CGColor); }
- (void)setStroke { CGContextSetStrokeColorWithColor(UIGraphicsGetCurrentContext(), self.CGColor); }
- (void)set {
  [self setFill];
  [self setStroke];
}

- (BOOL)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha {
  CGColorRef cg = self.CGColor;
  if (CGColorGetPattern(cg)) return NO;
  CGFloat c[4];
  const CGFloat *own = CGColorGetComponents(cg);
  CGColorSpaceRef space = CGColorGetColorSpace(cg);
  if (CGColorSpaceGetModel(space) == kCGColorSpaceModelRGB && !CGColorSpaceIsWideGamutRGB(space)) {
    for (int i = 0; i < 4; i++) c[i] = own[i];  // as given, also outside 0...1
  } else {
    ApxCGColorGetRGBA(cg, c);
  }
  if (red) *red = c[0];
  if (green) *green = c[1];
  if (blue) *blue = c[2];
  if (alpha) *alpha = c[3];
  return YES;
}
- (BOOL)getWhite:(CGFloat *)white alpha:(CGFloat *)alpha {
  CGFloat r, g, b, a;
  CGColorRef cg = self.CGColor;
  if (CGColorSpaceGetModel(CGColorGetColorSpace(cg)) == kCGColorSpaceModelMonochrome) {
    if (white) *white = CGColorGetComponents(cg)[0];
    if (alpha) *alpha = CGColorGetComponents(cg)[1];
    return YES;
  }
  if (![self getRed:&r green:&g blue:&b alpha:&a] || r != g || g != b) return NO;
  if (white) *white = r;
  if (alpha) *alpha = a;
  return YES;
}
- (BOOL)getHue:(CGFloat *)hue saturation:(CGFloat *)saturation brightness:(CGFloat *)brightness alpha:(CGFloat *)alpha {
  CGFloat r, g, b, a;
  if (![self getRed:&r green:&g blue:&b alpha:&a]) return NO;
  CGFloat max = fmax(r, fmax(g, b)), min = fmin(r, fmin(g, b)), d = max - min, h = 0;
  if (d > 0) {
    if (max == r) h = (g - b) / d + (g < b ? 6 : 0);
    else if (max == g) h = (b - r) / d + 2;
    else h = (r - g) / d + 4;
  }
  if (hue) *hue = h / 6;
  if (saturation) *saturation = max > 0 ? d / max : 0;
  if (brightness) *brightness = max;
  if (alpha) *alpha = a;
  return YES;
}

// ---- NSObject ----

- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[UIColor class]]) return NO;
  UIColor *o = object;
  if (_provider || o->_provider) return _name && [_name isEqualToString:o->_name];
  return CGColorEqualToColor(_cg, o->_cg) || (_pattern && _pattern == o->_pattern);
}
- (NSUInteger)hash {
  return _provider ? (_name ? _name.hash : (NSUInteger)(__bridge void *)self >> 4) : [(__bridge id)_cg hash];
}
- (NSString *)description {
  if (_name) return [NSString stringWithFormat:@"<UIDynamicSystemColor: %p; name = %@>", (__bridge void *)self, _name];
  if (_provider) return [NSString stringWithFormat:@"<UIDynamicProviderColor: %p>", (__bridge void *)self];
  if (_pattern) return [NSString stringWithFormat:@"UICGPatternColorSpace %@", _pattern];
  const CGFloat *c = CGColorGetComponents(_cg);
  if (CGColorGetNumberOfComponents(_cg) == 2)
    return [NSString stringWithFormat:@"UIExtendedGrayColorSpace %g %g", c[0], c[1]];
  if (CGColorSpaceIsWideGamutRGB(CGColorGetColorSpace(_cg)))
    return [NSString stringWithFormat:@"UIDisplayP3ColorSpace %g %g %g %g", c[0], c[1], c[2], c[3]];
  return [NSString stringWithFormat:@"UIExtendedSRGBColorSpace %g %g %g %g", c[0], c[1], c[2], c[3]];
}

+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  if (_name) [coder encodeObject:_name forKey:@"UISystemColorName"];
  CGFloat r = 0, g = 0, b = 0, a = 1, w;
  if ([self getWhite:&w alpha:&a] && CGColorGetNumberOfComponents(self.CGColor) == 2) {
    [coder encodeInteger:2 forKey:@"UIColorComponentCount"];
    [coder encodeDouble:w forKey:@"UIWhite"];
  } else {
    [self getRed:&r green:&g blue:&b alpha:&a];
    [coder encodeInteger:4 forKey:@"UIColorComponentCount"];
    [coder encodeDouble:r forKey:@"UIRed"];
    [coder encodeDouble:g forKey:@"UIGreen"];
    [coder encodeDouble:b forKey:@"UIBlue"];
  }
  [coder encodeDouble:a forKey:@"UIAlpha"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSString *name = [coder decodeObjectOfClass:[NSString class] forKey:@"UISystemColorName"];
  if (name) {
    SEL getter = NSSelectorFromString(name);
    if ([name hasSuffix:@"Color"] && [UIColor respondsToSelector:getter]) return [UIColor performSelector:getter];
  }
  CGFloat a = [coder decodeDoubleForKey:@"UIAlpha"];
  if ([coder containsValueForKey:@"UIWhite"]) return [self initWithWhite:[coder decodeDoubleForKey:@"UIWhite"] alpha:a];
  return [self initWithRed:[coder decodeDoubleForKey:@"UIRed"]
                     green:[coder decodeDoubleForKey:@"UIGreen"]
                      blue:[coder decodeDoubleForKey:@"UIBlue"]
                     alpha:a];
}

// ---- Fixed colours: the same object every time, as on iOS ----

#define FIXED(name, make) \
  +(UIColor *)name { \
    static UIColor *c; \
    static dispatch_once_t once; \
    dispatch_once(&once, ^{ c = make; }); \
    return c; \
  }
#define WHITE(name, w, a) FIXED(name, [[UIColor alloc] initWithWhite:w alpha:a])
#define RGB(name, r, g, b) FIXED(name, ([[UIColor alloc] initWithRed:r green:g blue:b alpha:1]))
WHITE(blackColor, 0, 1)
WHITE(darkGrayColor, 1.0 / 3, 1)
WHITE(lightGrayColor, 2.0 / 3, 1)
WHITE(whiteColor, 1, 1)
WHITE(grayColor, 0.5, 1)
WHITE(clearColor, 0, 0)
RGB(redColor, 1, 0, 0)
RGB(greenColor, 0, 1, 0)
RGB(blueColor, 0, 0, 1)
RGB(cyanColor, 0, 1, 1)
RGB(yellowColor, 1, 1, 0)
RGB(magentaColor, 1, 0, 1)
RGB(orangeColor, 1, 0.5, 0)
RGB(purpleColor, 0.5, 0, 0.5)
RGB(brownColor, 0.6, 0.4, 0.2)
WHITE(lightTextColor, 1, 0.6)
WHITE(darkTextColor, 0, 1)

typedef struct { uint8_t r, g, b; float a; } Shade;
static UIColor *shade(Shade s) {
  return [[UIColor alloc] initWithRed:s.r / 255.0 green:s.g / 255.0 blue:s.b / 255.0 alpha:s.a];
}

// light, dark, and dark at the elevated level (sheets and popovers), where backgrounds are one step brighter.
static UIColor *system_color(const char *name, Shade light, Shade dark, Shade elevated) {
  UIColor *c = [[UIColor alloc] initWithDynamicProvider:^UIColor *(UITraitCollection *t) {
    if (t.userInterfaceStyle != UIUserInterfaceStyleDark) return shade(light);
    return shade(t.userInterfaceLevel == UIUserInterfaceLevelElevated ? elevated : dark);
  }];
  c->_name = [NSString stringWithUTF8String:name];
  return c;
}
#define S(...) ((Shade){__VA_ARGS__})
#define SYSTEM(name, light, dark) FIXED(name, system_color(#name, light, dark, dark))
#define LEVELS(name, light, dark, elevated) FIXED(name, system_color(#name, light, dark, elevated))
@end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-protocol-property-synthesis"
@implementation UIColor (UIColorSystemColors)
SYSTEM(systemRedColor, S(255, 59, 48, 1), S(255, 69, 58, 1))
SYSTEM(systemGreenColor, S(52, 199, 89, 1), S(48, 209, 88, 1))
SYSTEM(systemBlueColor, S(0, 122, 255, 1), S(10, 132, 255, 1))
SYSTEM(systemOrangeColor, S(255, 149, 0, 1), S(255, 159, 10, 1))
SYSTEM(systemYellowColor, S(255, 204, 0, 1), S(255, 214, 10, 1))
SYSTEM(systemPinkColor, S(255, 45, 85, 1), S(255, 55, 95, 1))
SYSTEM(systemPurpleColor, S(175, 82, 222, 1), S(191, 90, 242, 1))
SYSTEM(systemTealColor, S(48, 176, 199, 1), S(64, 200, 224, 1))
SYSTEM(systemIndigoColor, S(88, 86, 214, 1), S(94, 92, 230, 1))
SYSTEM(systemBrownColor, S(162, 132, 94, 1), S(172, 142, 104, 1))
SYSTEM(systemMintColor, S(0, 199, 190, 1), S(99, 230, 226, 1))
SYSTEM(systemCyanColor, S(50, 173, 230, 1), S(100, 210, 255, 1))
SYSTEM(systemGrayColor, S(142, 142, 147, 1), S(142, 142, 147, 1))
LEVELS(systemGray2Color, S(174, 174, 178, 1), S(99, 99, 102, 1), S(99, 99, 102, 1))
LEVELS(systemGray3Color, S(199, 199, 204, 1), S(72, 72, 74, 1), S(72, 72, 74, 1))
LEVELS(systemGray4Color, S(209, 209, 214, 1), S(58, 58, 60, 1), S(58, 58, 60, 1))
LEVELS(systemGray5Color, S(229, 229, 234, 1), S(44, 44, 46, 1), S(44, 44, 46, 1))
LEVELS(systemGray6Color, S(242, 242, 247, 1), S(28, 28, 30, 1), S(36, 36, 38, 1))
SYSTEM(tintColor, S(0, 122, 255, 1), S(10, 132, 255, 1))
SYSTEM(labelColor, S(0, 0, 0, 1), S(255, 255, 255, 1))
SYSTEM(secondaryLabelColor, S(60, 60, 67, 0.6f), S(235, 235, 245, 0.6f))
SYSTEM(tertiaryLabelColor, S(60, 60, 67, 0.3f), S(235, 235, 245, 0.3f))
SYSTEM(quaternaryLabelColor, S(60, 60, 67, 0.18f), S(235, 235, 245, 0.16f))
SYSTEM(linkColor, S(0, 122, 255, 1), S(9, 132, 255, 1))
SYSTEM(placeholderTextColor, S(60, 60, 67, 0.3f), S(235, 235, 245, 0.3f))
SYSTEM(separatorColor, S(60, 60, 67, 0.29f), S(84, 84, 88, 0.6f))
SYSTEM(opaqueSeparatorColor, S(198, 198, 200, 1), S(56, 56, 58, 1))
LEVELS(systemBackgroundColor, S(255, 255, 255, 1), S(0, 0, 0, 1), S(28, 28, 30, 1))
LEVELS(secondarySystemBackgroundColor, S(242, 242, 247, 1), S(28, 28, 30, 1), S(44, 44, 46, 1))
LEVELS(tertiarySystemBackgroundColor, S(255, 255, 255, 1), S(44, 44, 46, 1), S(58, 58, 60, 1))
LEVELS(systemGroupedBackgroundColor, S(242, 242, 247, 1), S(0, 0, 0, 1), S(28, 28, 30, 1))
LEVELS(secondarySystemGroupedBackgroundColor, S(255, 255, 255, 1), S(28, 28, 30, 1), S(44, 44, 46, 1))
LEVELS(tertiarySystemGroupedBackgroundColor, S(242, 242, 247, 1), S(44, 44, 46, 1), S(58, 58, 60, 1))
LEVELS(groupTableViewBackgroundColor, S(242, 242, 247, 1), S(0, 0, 0, 1), S(28, 28, 30, 1))
SYSTEM(systemFillColor, S(120, 120, 128, 0.2f), S(120, 120, 128, 0.36f))
SYSTEM(secondarySystemFillColor, S(120, 120, 128, 0.16f), S(120, 120, 128, 0.32f))
SYSTEM(tertiarySystemFillColor, S(118, 118, 128, 0.12f), S(118, 118, 128, 0.24f))
SYSTEM(quaternarySystemFillColor, S(116, 116, 128, 0.08f), S(118, 118, 128, 0.18f))
SYSTEM(viewFlipsideBackgroundColor, S(31, 33, 36, 1), S(31, 33, 36, 1))
SYSTEM(scrollViewTexturedBackgroundColor, S(110, 113, 120, 1), S(110, 113, 120, 1))
SYSTEM(underPageBackgroundColor, S(110, 113, 120, 1), S(45, 45, 45, 1))
@end
#pragma clang diagnostic pop

@implementation CIColor (UIKitAdditions)
- (instancetype)initWithColor:(UIColor *)color { return [self initWithCGColor:color.CGColor]; }
@end
