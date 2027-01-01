#import "UIFont_Private.h"
#import <UIKit/NSAttributedString.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/UITraitCollection.h>
#include <math.h>

const UIFontWeight UIFontWeightUltraLight = -0.8, UIFontWeightThin = -0.6, UIFontWeightLight = -0.4,
                   UIFontWeightRegular = 0, UIFontWeightMedium = 0.23, UIFontWeightSemibold = 0.3,
                   UIFontWeightBold = 0.4, UIFontWeightHeavy = 0.56, UIFontWeightBlack = 0.62;
const UIFontWidth UIFontWidthCondensed = -0.2, UIFontWidthStandard = 0, UIFontWidthExpanded = 0.2,
                  UIFontWidthCompressed = -0.3;

#define KEY(type, name, value) type const name = @value
KEY(UIFontDescriptorSystemDesign, UIFontDescriptorSystemDesignDefault, "NSCTFontUIFontDesignDefault");
KEY(UIFontDescriptorSystemDesign, UIFontDescriptorSystemDesignRounded, "NSCTFontUIFontDesignRounded");
KEY(UIFontDescriptorSystemDesign, UIFontDescriptorSystemDesignSerif, "NSCTFontUIFontDesignSerif");
KEY(UIFontDescriptorSystemDesign, UIFontDescriptorSystemDesignMonospaced, "NSCTFontUIFontDesignMonospaced");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorFamilyAttribute, "NSFontFamilyAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorNameAttribute, "NSFontNameAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorFaceAttribute, "NSFontFaceAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorSizeAttribute, "NSFontSizeAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorVisibleNameAttribute, "NSFontVisibleNameAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorMatrixAttribute, "NSFontMatrixAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorCharacterSetAttribute, "NSCTFontCharacterSetAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorCascadeListAttribute, "NSCTFontCascadeListAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorTraitsAttribute, "NSCTFontTraitsAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorFixedAdvanceAttribute, "NSCTFontFixedAdvanceAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorFeatureSettingsAttribute, "NSCTFontFeatureSettingsAttribute");
KEY(UIFontDescriptorAttributeName, UIFontDescriptorTextStyleAttribute, "NSCTFontUIUsageAttribute");
KEY(UIFontDescriptorTraitKey, UIFontSymbolicTrait, "NSCTFontSymbolicTrait");
KEY(UIFontDescriptorTraitKey, UIFontWeightTrait, "NSCTFontWeightTrait");
KEY(UIFontDescriptorTraitKey, UIFontWidthTrait, "NSCTFontProportionTrait");
KEY(UIFontDescriptorTraitKey, UIFontSlantTrait, "NSCTFontSlantTrait");
KEY(UIFontDescriptorFeatureKey, UIFontFeatureTypeIdentifierKey, "CTFeatureTypeIdentifier");
KEY(UIFontDescriptorFeatureKey, UIFontFeatureSelectorIdentifierKey, "CTFeatureSelectorIdentifier");
KEY(UIFontTextStyle, UIFontTextStyleExtraLargeTitle, "UICTFontTextStyleExtraLargeTitle");
KEY(UIFontTextStyle, UIFontTextStyleExtraLargeTitle2, "UICTFontTextStyleExtraLargeTitle2");
KEY(UIFontTextStyle, UIFontTextStyleLargeTitle, "UICTFontTextStyleTitle0");
KEY(UIFontTextStyle, UIFontTextStyleTitle1, "UICTFontTextStyleTitle1");
KEY(UIFontTextStyle, UIFontTextStyleTitle2, "UICTFontTextStyleTitle2");
KEY(UIFontTextStyle, UIFontTextStyleTitle3, "UICTFontTextStyleTitle3");
KEY(UIFontTextStyle, UIFontTextStyleHeadline, "UICTFontTextStyleHeadline");
KEY(UIFontTextStyle, UIFontTextStyleSubheadline, "UICTFontTextStyleSubhead");
KEY(UIFontTextStyle, UIFontTextStyleBody, "UICTFontTextStyleBody");
KEY(UIFontTextStyle, UIFontTextStyleCallout, "UICTFontTextStyleCallout");
KEY(UIFontTextStyle, UIFontTextStyleFootnote, "UICTFontTextStyleFootnote");
KEY(UIFontTextStyle, UIFontTextStyleCaption1, "UICTFontTextStyleCaption1");
KEY(UIFontTextStyle, UIFontTextStyleCaption2, "UICTFontTextStyleCaption2");

static int css_weight(UIFontWeight w) {
  static const CGFloat steps[] = {-0.8, -0.6, -0.4, 0, 0.23, 0.3, 0.4, 0.56, 0.62};
  int best = 3;
  for (int i = 0; i < 9; i++)
    if (fabs(steps[i] - w) < fabs(steps[best] - w)) best = i;
  return (best + 1) * 100;
}
static UIFontWeight ui_weight(int css) {
  static const CGFloat steps[] = {-0.8, -0.6, -0.4, 0, 0.23, 0.3, 0.4, 0.56, 0.62};
  int i = (css + 50) / 100 - 1;
  return steps[i < 0 ? 0 : i > 8 ? 8 : i];
}

// Point sizes per content size category, from Apple's typography tables: XS S M L XL XXL XXXL, then the accessibility
// ones.
typedef struct { const char *style; uint8_t weightStep; uint8_t size[12]; } Style;
static const Style styles[] = {
    {"UICTFontTextStyleBody", 4, {14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53}},
    {"UICTFontTextStyleHeadline", 6, {14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53}},
    {"UICTFontTextStyleSubhead", 4, {12, 13, 14, 15, 17, 19, 21, 25, 30, 36, 42, 49}},
    {"UICTFontTextStyleCallout", 4, {13, 14, 15, 16, 18, 20, 22, 26, 32, 38, 44, 51}},
    {"UICTFontTextStyleFootnote", 4, {12, 12, 12, 13, 15, 17, 19, 23, 27, 33, 38, 44}},
    {"UICTFontTextStyleCaption1", 4, {11, 11, 11, 12, 14, 16, 18, 22, 26, 32, 37, 43}},
    {"UICTFontTextStyleCaption2", 4, {11, 11, 11, 11, 13, 15, 17, 20, 24, 29, 34, 40}},
    {"UICTFontTextStyleTitle0", 4, {31, 32, 33, 34, 36, 38, 40, 44, 48, 52, 56, 60}},
    {"UICTFontTextStyleTitle1", 4, {25, 26, 27, 28, 30, 32, 34, 38, 43, 48, 53, 58}},
    {"UICTFontTextStyleTitle2", 4, {19, 20, 21, 22, 24, 26, 28, 34, 39, 44, 50, 56}},
    {"UICTFontTextStyleTitle3", 4, {17, 18, 19, 20, 22, 24, 26, 31, 37, 43, 49, 55}},
    {"UICTFontTextStyleExtraLargeTitle", 7, {33, 34, 35, 36, 38, 40, 42, 46, 50, 54, 58, 62}},
    {"UICTFontTextStyleExtraLargeTitle2", 7, {25, 26, 27, 28, 30, 32, 34, 38, 43, 48, 53, 58}},
};
static const Style *style_named(NSString *name) {
  for (size_t i = 0; i < sizeof styles / sizeof *styles; i++)
    if ([name isEqualToString:[NSString stringWithUTF8String:styles[i].style]]) return &styles[i];
  return &styles[0];
}
static int category_index(UITraitCollection *traits) {
  static const char *const names[] = {"XS",
                                      "S",
                                      "M",
                                      "L",
                                      "XL",
                                      "XXL",
                                      "XXXL",
                                      "AccessibilityM",
                                      "AccessibilityL",
                                      "AccessibilityXL",
                                      "AccessibilityXXL",
                                      "AccessibilityXXXL"};
  NSString *c = (traits ?: [UITraitCollection currentTraitCollection]).preferredContentSizeCategory;
  if (![c hasPrefix:@"UICTContentSizeCategory"])
    c = [UITraitCollection currentTraitCollection].preferredContentSizeCategory;
  for (int i = 0; i < 12; i++)
    if ([c isEqualToString:[NSString stringWithFormat:@"UICTContentSizeCategory%s", names[i]]]) return i;
  return 3;
}

@interface UIFontDescriptor ()
@property(nonatomic, readonly) ApxFontFace *_apxFace;
- (instancetype)_initApxWithFace:(ApxFontFace *)face size:(CGFloat)size style:(NSString *)style;
@end

@implementation UIFont {
  ApxFontFace *_face;
  CGFloat _size;
  NSString *_style;
 @public
  UIFontMetrics *_metrics;  // it was scaled by these, from the size _unscaled
  CGFloat _unscaled, _most;
  CGAffineTransform _matrix;
}

+ (UIFont *)_apxFontWithFace:(ApxFontFace *)face size:(CGFloat)size {
  if (!face) return nil;
  UIFont *f = [[self alloc] init];
  f->_face = face;
  f->_size = size > 0 && isfinite(size) ? size : 12;
  f->_matrix = CGAffineTransformIdentity;
  return f;
}
- (CGAffineTransform)_apxMatrix { return _matrix; }
- (UIFont *)_apxWithMatrix:(CGAffineTransform)m {
  if (CGAffineTransformEqualToTransform(m, _matrix)) return self;
  if (!isfinite(m.a) || !isfinite(m.b) || !isfinite(m.c) || !isfinite(m.d) || !isfinite(m.tx) || !isfinite(m.ty)) return self;
  UIFont *f = [UIFont _apxFontWithFace:_face size:_size];
  f->_style = _style;
  f->_matrix = m;
  return f;
}
- (ApxFontFace *)_apxFace { return _face; }
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)[UIFont class]; }  // it is also a CTFont

+ (UIFont *)systemFontOfSize:(CGFloat)size { return [self systemFontOfSize:size weight:UIFontWeightRegular]; }
+ (UIFont *)boldSystemFontOfSize:(CGFloat)size { return [self systemFontOfSize:size weight:UIFontWeightBold]; }
+ (UIFont *)italicSystemFontOfSize:(CGFloat)size {
  return [self _apxFontWithFace:[ApxFontFace systemFaceWithWeight:400 italic:YES design:ApxDesignDefault] size:size];
}
+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
  return [self _apxFontWithFace:[ApxFontFace systemFaceWithWeight:css_weight(weight) italic:NO design:ApxDesignDefault]
                           size:size];
}
+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight width:(UIFontWidth)width {
  ApxFontFace *f = [ApxFontFace systemFaceWithWeight:css_weight(weight) italic:NO design:ApxDesignDefault];
  return [self _apxFontWithFace:[f faceWithWidth:width settings:nil features:nil axes:nil] size:size];
}
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
  return [self _apxFontWithFace:[ApxFontFace systemFaceWithWeight:css_weight(weight)
                                                           italic:NO
                                                           design:ApxDesignMonospacedDigits]
                           size:size];
}
+ (UIFont *)monospacedSystemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
  return [self _apxFontWithFace:[ApxFontFace systemFaceWithWeight:css_weight(weight)
                                                           italic:NO
                                                           design:ApxDesignMonospaced]
                           size:size];
}
+ (UIFont *)fontWithName:(NSString *)name size:(CGFloat)size {
  return [self _apxFontWithFace:[ApxFontFace faceNamed:name] size:size];
}
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style {
  return [self preferredFontForTextStyle:style compatibleWithTraitCollection:nil];
}
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style compatibleWithTraitCollection:(UITraitCollection *)traits {
  if (!style)
    [NSException raise:NSInvalidArgumentException format:@"+[UIFont preferredFontForTextStyle:]: textStyle is nil"];
  const Style *s = style_named(style);
  UIFont *f = [self _apxFontWithFace:[ApxFontFace systemFaceWithWeight:s->weightStep * 100
                                                                italic:NO
                                                                design:ApxDesignDefault]
                                size:s->size[category_index(traits)]];
  f->_style = [style copy];
  return f;
}
+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)size {
  if (!descriptor) return nil;
  CGFloat own = descriptor.pointSize;
  UIFont *f = [self _apxFontWithFace:descriptor._apxFace size:size > 0 ? size : own];
  f->_style = [descriptor objectForKey:UIFontDescriptorTextStyleAttribute];
  return [f _apxWithMatrix:descriptor.matrix];
}
+ (NSArray<NSString *> *)familyNames { return [ApxFontFace familyNames]; }
+ (NSArray<NSString *> *)fontNamesForFamilyName:(NSString *)family { return [ApxFontFace namesInFamily:family]; }
+ (CGFloat)labelFontSize { return 17; }
+ (CGFloat)buttonFontSize { return 18; }
+ (CGFloat)smallSystemFontSize { return 12; }
+ (CGFloat)systemFontSize { return 14; }

- (UIFont *)_apxForTraits:(UITraitCollection *)traits {
  if (_metrics) {
    UIFont *f = [_metrics scaledFontForFont:[self fontWithSize:_unscaled]
                           maximumPointSize:_most
              compatibleWithTraitCollection:traits];
    return f->_size == _size ? self : f;
  }
  if (!_style) return self;
  const Style *s = style_named(_style);
  BOOL own = NO;  // or the app gave it a size of its own
  for (int i = 0; i < 12; i++) own |= s->size[i] == _size;
  CGFloat size = s->size[category_index(traits)];
  if (!own || size == _size) return self;
  UIFont *f = [UIFont _apxFontWithFace:_face size:size];
  f->_style = _style;
  return [f _apxWithMatrix:_matrix];
}
- (UIFont *)fontWithSize:(CGFloat)size {
  return [[UIFont _apxFontWithFace:_face size:size] _apxWithMatrix:_matrix];
}
- (NSString *)familyName { return _face.familyName; }
- (NSString *)fontName { return _face.postScriptName; }
- (CGFloat)pointSize { return _size; }
- (CGFloat)_apxHigh { return _size * hypot(_matrix.c, _matrix.d); }
- (CGFloat)ascender { return _face->ascent * self._apxHigh; }
- (CGFloat)descender { return -_face->descent * self._apxHigh; }
- (CGFloat)leading { return _face->leading * self._apxHigh; }
- (CGFloat)capHeight { return _face->capHeight * self._apxHigh; }
- (CGFloat)xHeight { return _face->xHeight * self._apxHigh; }
- (CGFloat)lineHeight { return (_face->ascent + _face->descent + _face->leading) * self._apxHigh; }
- (UIFontDescriptor *)fontDescriptor {
  UIFontDescriptor *d = [[UIFontDescriptor alloc] _initApxWithFace:_face size:_size style:_style];
  return CGAffineTransformIsIdentity(_matrix) ? d : [d fontDescriptorWithMatrix:_matrix];
}

- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[UIFont class]]) return NO;
  UIFont *o = object;
  return o->_face == _face && o->_size == _size && CGAffineTransformEqualToTransform(o->_matrix, _matrix);
}
- (NSUInteger)hash { return ((NSUInteger)(__bridge void *)_face >> 4) ^ (NSUInteger)(_size * 64); }
- (NSString *)description {
  return [NSString
      stringWithFormat:@"<UICTFont: %p> font-family: \"%@\"; font-weight: %@; font-style: %@; font-size: %.2fpt",
                       (__bridge void *)self, self.fontName,
                       _face->weight == 400   ? @"normal"
                       : _face->weight == 700 ? @"bold"
                                              : [NSString stringWithFormat:@"%d", _face->weight],
                       _face -> italic ? @"italic" : @"normal", _size];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:self.fontName forKey:@"UIFontName"];
  [coder encodeDouble:_size forKey:@"UIFontPointSize"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  UIFont *f = [UIFont fontWithName:[coder decodeObjectOfClass:[NSString class] forKey:@"UIFontName"]
                              size:[coder decodeDoubleForKey:@"UIFontPointSize"]];
  return f ?: [UIFont systemFontOfSize:[coder decodeDoubleForKey:@"UIFontPointSize"]];
}
@end

static NSString *const VARIATION = @"NSCTFontVariationAttribute";

// The OpenType feature that a setting stands for: Core Text's settings name a type and a selector (those of Apple's font feature registry, in
// HarfBuzz's hb-aat-layout.h too), or a tag and a value. nil: there is none.
static NSString *feature_of(NSDictionary *s) {
  if (![s isKindOfClass:[NSDictionary class]]) return nil;
  id tag = s[@"CTFeatureOpenTypeTag"], value = s[@"CTFeatureOpenTypeValue"];
  if ([tag isKindOfClass:[NSString class]]) {
    NSCharacterSet *other = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"].invertedSet;
    if ([tag length] != 4 || [tag rangeOfCharacterFromSet:other].length) return nil;
    return [NSString stringWithFormat:@"%@=%d", tag, value ? MIN(MAX([value intValue], 0), 255) : 1];
  }
  static const struct { int type, selector; const char *feature; } known[] = {
      {1, 2, "liga=1"},  {1, 3, "liga=0"},  {1, 4, "dlig=1"},  {1, 5, "dlig=0"},  {1, 18, "clig=1"}, {1, 19, "clig=0"}, {1, 20, "hlig=1"},
      {1, 21, "hlig=0"}, {3, 3, "smcp=1"},  {6, 0, "tnum=1"},  {6, 1, "pnum=1"},  {10, 1, "sups=1"}, {10, 2, "subs=1"}, {10, 3, "ordn=1"},
      {10, 4, "sinf=1"}, {11, 1, "afrc=1"}, {11, 2, "frac=1"}, {14, 4, "zero=1"}, {14, 5, "zero=0"}, {21, 0, "onum=1"}, {21, 1, "lnum=1"},
      {22, 0, "pwid=1"}, {22, 1, "fwid=1"}, {22, 2, "hwid=1"}, {22, 3, "twid=1"}, {22, 4, "qwid=1"}, {22, 5, "palt=1"}, {22, 6, "halt=1"},
      {33, 0, "case=1"}, {33, 1, "case=0"}, {33, 2, "cpsp=1"}, {33, 3, "cpsp=0"}, {36, 0, "calt=1"}, {36, 1, "calt=0"}, {36, 2, "swsh=1"},
      {36, 3, "swsh=0"}, {36, 4, "cswh=1"}, {36, 5, "cswh=0"}, {37, 1, "smcp=1"}, {37, 2, "pcap=1"}, {38, 1, "c2sc=1"}, {38, 2, "c2pc=1"},
      // The usual look, which nothing has to be done for.
      {10, 0, ""}, {11, 0, ""}, {35, 0, ""}, {37, 0, ""}, {38, 0, ""},
  };
  int type = [s[UIFontFeatureTypeIdentifierKey] intValue], selector = [s[UIFontFeatureSelectorIdentifierKey] intValue];
  if (type == 35 && selector >= 2 && selector <= 41) return [NSString stringWithFormat:@"ss%02d=%d", selector / 2, selector % 2 == 0];
  for (size_t i = 0; i < sizeof known / sizeof *known; i++)
    if (known[i].type == type && known[i].selector == selector) return [NSString stringWithUTF8String:known[i].feature];
  return nil;
}
// The face with what the attributes say of width, features and axes, and what they do not say as `had` has it.
static ApxFontFace *dressed(ApxFontFace *f, NSDictionary *a, ApxFontFace *had) {
  NSArray *settings = a[UIFontDescriptorFeatureSettingsAttribute] ?: (had ? had->settings : nil);
  NSDictionary *axes = a[VARIATION] ?: (had ? had->axes : nil);
  NSNumber *width = a[UIFontDescriptorTraitsAttribute][UIFontWidthTrait];
  if (!width && !settings.count && !axes.count && !(had && had->width)) return f;
  NSMutableArray *features = [NSMutableArray array];
  for (NSDictionary *s in [settings isKindOfClass:[NSArray class]] ? settings : nil) {
    NSString *each = feature_of(s);
    // The digits of the system font have a width of their own, which its own file does not know.
    if ([each isEqualToString:@"tnum=1"] && f->system && f->design == ApxDesignDefault)
      f = [ApxFontFace systemFaceWithWeight:f->weight italic:f->italic design:ApxDesignMonospacedDigits];
    else if (each.length && features.count < 64) [features addObject:each];
    else if (!each) apx_gap("UIFontDescriptorFeatureSettingsAttribute: a setting that stands for no OpenType feature");
  }
  return [f faceWithWidth:width ? width.doubleValue : had ? had->width : 0 settings:settings features:[features componentsJoinedByString:@" "]
                     axes:[axes isKindOfClass:[NSDictionary class]] ? axes : nil];
}

@implementation UIFontDescriptor {
  NSDictionary *_attributes;
}

- (instancetype)initWithFontAttributes:(NSDictionary *)attributes {
  if ((self = [super init])) _attributes = attributes ? [attributes copy] : @{};
  return self;
}
- (instancetype)_initApxWithFace:(ApxFontFace *)face size:(CGFloat)size style:(NSString *)style {
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[UIFontDescriptorSizeAttribute] = @(size);
  if (style) a[UIFontDescriptorTextStyleAttribute] = style; else a[UIFontDescriptorNameAttribute] = face.postScriptName;
  if (face->settings.count) a[UIFontDescriptorFeatureSettingsAttribute] = face->settings;
  if (face->axes.count) a[VARIATION] = face->axes;
  if (face->width) a[UIFontDescriptorTraitsAttribute] = @{UIFontWidthTrait : @(face->width)};
  if ((self = [self initWithFontAttributes:a])) _face = face;
  return self;
}
@synthesize _apxFace = _face;

+ (UIFontDescriptor *)fontDescriptorWithFontAttributes:(NSDictionary *)attributes {
  return [[self alloc] initWithFontAttributes:attributes];
}
+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)name size:(CGFloat)size {
  return [[self alloc]
      initWithFontAttributes:@{UIFontDescriptorNameAttribute : name, UIFontDescriptorSizeAttribute : @(size)}];
}
+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)name matrix:(CGAffineTransform)matrix {
  return [[self alloc] initWithFontAttributes:@{
    UIFontDescriptorNameAttribute : name,
    UIFontDescriptorMatrixAttribute : [NSValue valueWithCGAffineTransform:matrix]
  }];
}
+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)style {
  return [self preferredFontDescriptorWithTextStyle:style compatibleWithTraitCollection:nil];
}
+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)style
                             compatibleWithTraitCollection:(UITraitCollection *)traits {
  return [UIFont preferredFontForTextStyle:style compatibleWithTraitCollection:traits].fontDescriptor;
}

// What the attributes ask for. Unknown names give Helvetica, as on iOS.
- (ApxFontFace *)_apxFace {
  if (_face) return _face;
  NSString *name = _attributes[UIFontDescriptorNameAttribute], *family = _attributes[UIFontDescriptorFamilyAttribute],
           *style = _attributes[UIFontDescriptorTextStyleAttribute],
           *faceName = _attributes[UIFontDescriptorFaceAttribute];
  NSDictionary *traits = _attributes[UIFontDescriptorTraitsAttribute];
  ApxFontFace *f = nil;
  if (style)
    f = [ApxFontFace systemFaceWithWeight:style_named(style)->weightStep * 100 italic:NO design:ApxDesignDefault];
  if (!f && name) f = [ApxFontFace faceNamed:name];
  if (!f && family) f = [ApxFontFace faceInFamily:family weight:400 italic:NO];
  if (faceName && f)
    for (NSString *n in [ApxFontFace namesInFamily:f.familyName]) {
      ApxFontFace *c = [ApxFontFace faceNamed:n];
      if ([c.styleName caseInsensitiveCompare:faceName] == NSOrderedSame) f = c;
    }
  if (!f) f = [ApxFontFace faceNamed:@"Helvetica"];
  NSNumber *weight = traits[UIFontWeightTrait], *symbolic = traits[UIFontSymbolicTrait];
  int w = weight ? css_weight(weight.doubleValue) : f->weight;
  UIFontDescriptorSymbolicTraits s = symbolic.unsignedIntValue;
  if (!weight && (s & UIFontDescriptorTraitBold) && w < 700) w = 700;
  BOOL italic = f->italic || (s & UIFontDescriptorTraitItalic);
  if (w != f->weight || italic != f->italic) f = [f faceWithWeight:w italic:italic];
  return _face = dressed(f, _attributes, nil);
}

- (NSString *)postscriptName { return self._apxFace.postScriptName; }
- (CGFloat)pointSize {
  NSNumber *n = _attributes[UIFontDescriptorSizeAttribute];
  if (n) return n.doubleValue;
  NSString *style = _attributes[UIFontDescriptorTextStyleAttribute];
  return style ? style_named(style)->size[category_index(nil)] : 0;
}
- (CGAffineTransform)matrix {
  id value = _attributes[UIFontDescriptorMatrixAttribute];  // Core Text's descriptors have a CFData there
  CGAffineTransform m = CGAffineTransformIdentity;
  if ([value isKindOfClass:[NSData class]] && [value length] == sizeof m) memcpy(&m, [value bytes], sizeof m);
  return [value isKindOfClass:[NSValue class]] ? [value CGAffineTransformValue] : m;
}
- (UIFontDescriptorSymbolicTraits)symbolicTraits {
  ApxFontFace *f = self._apxFace;
  UIFontDescriptorSymbolicTraits t = 0;
  if (f->italic) t |= UIFontDescriptorTraitItalic;
  if (f->weight >= 600) t |= UIFontDescriptorTraitBold;
  if (f->design == ApxDesignMonospaced || [f.familyName hasPrefix:@"Courier"] ||
      [f.familyName isEqualToString:@"Menlo"])
    t |= UIFontDescriptorTraitMonoSpace;
  if (f->width) t |= f->width < 0 ? UIFontDescriptorTraitCondensed : UIFontDescriptorTraitExpanded;
  return t;
}
- (NSDictionary *)fontAttributes { return _attributes; }
- (id)objectForKey:(UIFontDescriptorAttributeName)key {
  id v = _attributes[key];
  if (v) return v;
  ApxFontFace *f = self._apxFace;
  if ([key isEqualToString:UIFontDescriptorNameAttribute]) return f.postScriptName;
  if ([key isEqualToString:UIFontDescriptorFamilyAttribute]) return f.familyName;
  if ([key isEqualToString:UIFontDescriptorFaceAttribute]) return f.styleName;
  if ([key isEqualToString:UIFontDescriptorVisibleNameAttribute])
    return [NSString stringWithFormat:@"%@ %@", f.familyName, f.styleName];
  if ([key isEqualToString:UIFontDescriptorSizeAttribute]) return @(self.pointSize);
  if ([key isEqualToString:UIFontDescriptorTraitsAttribute])
    return @{
      UIFontWeightTrait : @(ui_weight(f->weight)),
      UIFontSlantTrait : @(f->italic ? 0.07 : 0),
      UIFontWidthTrait : @(f->width),
      UIFontSymbolicTrait : @(self.symbolicTraits)
    };
  return nil;
}
- (NSArray<UIFontDescriptor *> *)matchingFontDescriptorsWithMandatoryKeys:(NSSet *)keys { return @[ self ]; }

- (UIFontDescriptor *)_apxWith:(NSDictionary *)changes face:(ApxFontFace *)face {
  NSMutableDictionary *a = [_attributes mutableCopy];
  [a addEntriesFromDictionary:changes];
  UIFontDescriptor *d = [[UIFontDescriptor alloc] initWithFontAttributes:a];
  d->_face = face;
  return d;
}
- (UIFontDescriptor *)fontDescriptorByAddingAttributes:(NSDictionary *)attributes {
  ApxFontFace *f = self._apxFace;
  BOOL same = !attributes[UIFontDescriptorNameAttribute] && !attributes[UIFontDescriptorFamilyAttribute] &&
              !attributes[UIFontDescriptorFaceAttribute] && !attributes[UIFontDescriptorTraitsAttribute] &&
              !attributes[UIFontDescriptorTextStyleAttribute];
  if (same) return [self _apxWith:attributes face:dressed(f, attributes, f)];
  UIFontDescriptor *d = [self _apxWith:attributes face:nil];
  if (attributes[UIFontDescriptorTraitsAttribute] && !attributes[UIFontDescriptorNameAttribute] &&
      !attributes[UIFontDescriptorFamilyAttribute]) {
    // Traits change the face this descriptor stands for, whatever attributes it was described by.
    NSNumber *w = attributes[UIFontDescriptorTraitsAttribute][UIFontWeightTrait],
             *s = attributes[UIFontDescriptorTraitsAttribute][UIFontSymbolicTrait];
    d->_face = [f faceWithWeight:w                                                ? css_weight(w.doubleValue)
                                  : s.unsignedIntValue & UIFontDescriptorTraitBold ? 700
                                                                                   : f->weight
                           italic:s ? (s.unsignedIntValue & UIFontDescriptorTraitItalic) != 0 : f->italic];
    d->_face = dressed(d->_face, attributes, f);
  }
  return d;
}
- (UIFontDescriptor *)fontDescriptorWithSymbolicTraits:(UIFontDescriptorSymbolicTraits)traits {
  ApxFontFace *f = self._apxFace;
  BOOL bold = (traits & UIFontDescriptorTraitBold) != 0, italic = (traits & UIFontDescriptorTraitItalic) != 0;
  // What is bold already keeps its weight: a semibold font that becomes italic is not a bold one. New York and SF Mono have no
  // medium italic, and the Rounded design has neither italics nor a way back from bold.
  BOOL rounded = f->system && f->design == ApxDesignRounded, cut = f->system && (f->design == ApxDesignSerif || f->design == ApxDesignMonospaced);
  int w = f->weight >= 600 ? (bold || rounded ? f->weight : 400) : bold ? 700 : cut && italic && f->weight == 500 ? 400 : f->weight;
  if (rounded) italic = NO;
  if ((traits & UIFontDescriptorTraitMonoSpace) && f->system)
    return [self _apxWith:@{} face:[ApxFontFace systemFaceWithWeight:w italic:italic design:ApxDesignMonospaced]];
  ApxFontFace *to = [f faceWithWeight:w italic:italic];
  if (to->italic != italic || (bold && to->weight < 600)) return nil;  // the family has no such face
  bool narrow = traits & UIFontDescriptorTraitCondensed, wide = traits & UIFontDescriptorTraitExpanded;
  double width = narrow ? fmin(f->width, 0) ?: UIFontWidthCondensed : wide ? fmax(f->width, 0) ?: UIFontWidthExpanded : 0;
  if (f->system && width != f->width) {
    NSMutableDictionary *t = [_attributes[UIFontDescriptorTraitsAttribute] mutableCopy] ?: [NSMutableDictionary dictionary];
    t[UIFontWidthTrait] = @(width);
    return [self _apxWith:@{UIFontDescriptorTraitsAttribute : t} face:dressed(to, @{UIFontDescriptorTraitsAttribute : t}, to)];
  }
  return [self _apxWith:f->system ? @{} : @{UIFontDescriptorNameAttribute : to.postScriptName} face:to];
}
- (UIFontDescriptor *)fontDescriptorWithSize:(CGFloat)size {
  return [self _apxWith:@{UIFontDescriptorSizeAttribute : @(size)} face:self._apxFace];
}
- (UIFontDescriptor *)fontDescriptorWithMatrix:(CGAffineTransform)matrix {
  return [self _apxWith:@{UIFontDescriptorMatrixAttribute : [NSValue valueWithCGAffineTransform:matrix]}
                   face:self._apxFace];
}
- (UIFontDescriptor *)fontDescriptorWithFace:(NSString *)face {
  UIFontDescriptor *d = [self _apxWith:@{UIFontDescriptorFaceAttribute : face} face:nil];
  return d;
}
- (UIFontDescriptor *)fontDescriptorWithFamily:(NSString *)family {
  ApxFontFace *f = self._apxFace;
  return [self _apxWith:@{UIFontDescriptorFamilyAttribute : family}
                face:[ApxFontFace faceInFamily:family weight:f->weight italic:f->italic]];
}
- (UIFontDescriptor *)fontDescriptorWithDesign:(UIFontDescriptorSystemDesign)design {
  ApxFontFace *f = self._apxFace;
  if (!f->system) return nil;
  ApxFontDesign d = [design isEqualToString:UIFontDescriptorSystemDesignMonospaced] ? ApxDesignMonospaced
                    : [design isEqualToString:UIFontDescriptorSystemDesignSerif]    ? ApxDesignSerif
                    : [design isEqualToString:UIFontDescriptorSystemDesignRounded]  ? ApxDesignRounded
                                                                                    : ApxDesignDefault;
  return [self _apxWith:@{} face:dressed([ApxFontFace systemFaceWithWeight:f->weight italic:f->italic design:d], @{}, f)];
}

- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return o == self || ([o isKindOfClass:[UIFontDescriptor class]] && self._apxFace == ((UIFontDescriptor *)o)._apxFace &&
                       self.pointSize == ((UIFontDescriptor *)o).pointSize &&
                       CGAffineTransformEqualToTransform(self.matrix, ((UIFontDescriptor *)o).matrix));
}
- (NSUInteger)hash { return (NSUInteger)(__bridge void *)self._apxFace >> 4; }
- (NSString *)description {
  return [NSString stringWithFormat:@"UICTFontDescriptor <%p> = %@", (__bridge void *)self, _attributes];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:self.postscriptName forKey:@"UIFontDescriptorName"];
  [coder encodeDouble:self.pointSize forKey:@"UIFontDescriptorSize"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSString *name = [coder decodeObjectOfClass:[NSString class] forKey:@"UIFontDescriptorName"] ?: @"Helvetica";
  return [self initWithFontAttributes:@{
    UIFontDescriptorNameAttribute : name,
    UIFontDescriptorSizeAttribute : @([coder decodeDoubleForKey:@"UIFontDescriptorSize"])
  }];
}
@end

@implementation UIFontMetrics {
  const Style *_metrics;
}
+ (UIFontMetrics *)defaultMetrics { return [self metricsForTextStyle:UIFontTextStyleBody]; }
+ (instancetype)metricsForTextStyle:(UIFontTextStyle)style { return [[self alloc] initForTextStyle:style]; }
- (instancetype)initForTextStyle:(UIFontTextStyle)style {
  if ((self = [super init])) _metrics = style_named(style);
  return self;
}
- (CGFloat)scaledValueForValue:(CGFloat)value compatibleWithTraitCollection:(UITraitCollection *)traits {
  int i = category_index(traits);
  if (i == 3) return value;
  CGFloat scale = [UITraitCollection currentTraitCollection].displayScale;
  if (scale <= 0) scale = 1;
  return round(value * _metrics->size[i] / _metrics->size[3] * scale) / scale;
}
- (CGFloat)scaledValueForValue:(CGFloat)value {
  return [self scaledValueForValue:value compatibleWithTraitCollection:nil];
}
- (UIFont *)scaledFontForFont:(UIFont *)font
                 maximumPointSize:(CGFloat)max
    compatibleWithTraitCollection:(UITraitCollection *)traits {
  CGFloat size = [self scaledValueForValue:font.pointSize compatibleWithTraitCollection:traits];
  UIFont *f = [font fontWithSize:max > 0 ? fmin(size, max) : size];
  if (!f) return nil;
  f->_metrics = self;
  f->_unscaled = font.pointSize;
  f->_most = max;
  return f;
}
- (UIFont *)scaledFontForFont:(UIFont *)font {
  return [self scaledFontForFont:font maximumPointSize:0 compatibleWithTraitCollection:nil];
}
- (UIFont *)scaledFontForFont:(UIFont *)font maximumPointSize:(CGFloat)max {
  return [self scaledFontForFont:font maximumPointSize:max compatibleWithTraitCollection:nil];
}
- (UIFont *)scaledFontForFont:(UIFont *)font compatibleWithTraitCollection:(UITraitCollection *)traits {
  return [self scaledFontForFont:font maximumPointSize:0 compatibleWithTraitCollection:traits];
}
@end

BOOL apx_text_size_differs(UITraitCollection *a, UITraitCollection *b) {
  return a && b && ![a.preferredContentSizeCategory isEqualToString:b.preferredContentSizeCategory];
}
UIFont *apx_font_for_traits(UIFont *font, UITraitCollection *traits) { return [font _apxForTraits:traits]; }
NSAttributedString *apx_text_for_traits(NSAttributedString *text, UITraitCollection *traits) {
  __block NSMutableAttributedString *out = nil;
  [text enumerateAttribute:NSFontAttributeName
                   inRange:NSMakeRange(0, text.length)
                   options:0
                usingBlock:^(UIFont *font, NSRange range, BOOL *stop) {
                  UIFont *now = [font _apxForTraits:traits];
                  if (now == font) return;
                  if (!out) out = [text mutableCopy];
                  [out addAttribute:NSFontAttributeName value:now range:range];
                }];
  return out ?: text;
}
