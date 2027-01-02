#import "UIImage_Private.h"
#import <CoreImage/CoreImage.h>
#import <UIKit/UIGraphicsImageRenderer.h>
#import <UIKit/UIScreen.h>
#import <UIKit/UITraitCollection.h>
#import "CoreGraphics/CGPrivate.h"
#import "ImageIO/ImageIO_Private.h"
#import "Resources_Private.h"
#import <UIKit/UIImageAsset.h>
#include "apx.h"
#include <math.h>
#include <objc/message.h>

@interface UIImage () {
  CGImageRef _cg;
  CIImage *_ci;  // then _cg is what it looks like, and not for the app
  NSString *_symbol;  // drawn again when the configuration changes
  double _variable;   // how much of it, below 0 for all
  NSInteger _how;
  UIImageConfiguration *_configuration;
  BOOL _hasRenderingMode, _flips;
  CGFloat _baseline;
  BOOL _hasBaseline;
  UIColor *_tint;      // from -imageWithTintColor:, for a symbol that is drawn again
  BOOL _shared;        // _apxShared
  BOOL _modeIsColors;  // the rendering mode is there for the configuration's colour, not asked for
  id _tinted;  // CGImage in _tintedWith
  UIColor *_tintedWith;
  UIImageAsset *_asset;  // the group it was registered in, or that of the catalog, once somebody asked
  NSArray *_parts, *_partColors;  // CGImages from the front to the back, and their colours: NSNull has the tint's
}
@property(nonatomic) CGFloat scale;
@property(nonatomic) UIImageOrientation imageOrientation;
@property(nonatomic) UIImageRenderingMode renderingMode;
@property(nonatomic) UIEdgeInsets capInsets, alignmentRectInsets;
@property(nonatomic) UIImageResizingMode resizingMode;
@property(nonatomic) NSArray<UIImage *> *images;
@property(nonatomic) NSTimeInterval duration;
@property(nonatomic) NSInteger leftCapWidth, topCapHeight;
@end

@interface UIImageSymbolConfiguration ()
- (CGFloat)_apxSize;
- (CGFloat)_apxPointSize;
- (int)_apxWeight;
- (int)_apxSymbolWeight;
- (int)_apxSymbolScale;
- (NSArray *)_apxColorsOf:(NSString *)name;
@end

@implementation UIImage

- (instancetype)initWithCGImage:(CGImageRef)cg scale:(CGFloat)scale orientation:(UIImageOrientation)orientation {
  if (!cg) return nil;
  if ((self = [super init])) {
    _cg = CGImageRetain(cg);
    _scale = scale > 0 ? scale : 1;
    _imageOrientation = orientation;
    _resizingMode = UIImageResizingModeTile;
  }
  return self;
}
- (instancetype)initWithCGImage:(CGImageRef)cg {
  return [self initWithCGImage:cg scale:1 orientation:UIImageOrientationUp];
}
- (instancetype)initWithCIImage:(CIImage *)ci scale:(CGFloat)scale orientation:(UIImageOrientation)orientation {
  CGImageRef cg = ci ? [[CIContext context] createCGImage:ci fromRect:ci.extent] : NULL;
  if ((self = [self initWithCGImage:cg scale:scale orientation:orientation])) _ci = ci;
  CGImageRelease(cg);
  return self;
}
- (instancetype)initWithCIImage:(CIImage *)ci { return [self initWithCIImage:ci scale:1 orientation:UIImageOrientationUp]; }
+ (UIImage *)imageWithCIImage:(CIImage *)ci { return [[self alloc] initWithCIImage:ci]; }
+ (UIImage *)imageWithCIImage:(CIImage *)ci scale:(CGFloat)scale orientation:(UIImageOrientation)orientation {
  return [[self alloc] initWithCIImage:ci scale:scale orientation:orientation];
}
- (instancetype)initWithData:(NSData *)data scale:(CGFloat)scale {
  static const UIImageOrientation turns[] = {UIImageOrientationUp,
                                             UIImageOrientationUpMirrored,
                                             UIImageOrientationDown,
                                             UIImageOrientationDownMirrored,
                                             UIImageOrientationLeftMirrored,
                                             UIImageOrientationRight,
                                             UIImageOrientationRightMirrored,
                                             UIImageOrientationLeft};
  int turn = 1;
  CGImageRef cg = data.length ? ApxImagePage(data, ApxScreenScale()) : NULL;
  if (cg) scale = ApxScreenScale();  // a page has points of its own and is as sharp as the screen
  else cg = data.length ? ApxImageDecode(data, &turn) : NULL;
  self = [self initWithCGImage:cg scale:scale orientation:turns[turn - 1]];
  CGImageRelease(cg);
  return self;
}
- (instancetype)initWithData:(NSData *)data { return [self initWithData:data scale:1]; }

static CGFloat scale_in_name(NSString *path) {
  NSString *base = path.stringByDeletingPathExtension;
  for (NSString *device in @[ @"~iphone", @"~ipad" ])
    if ([base hasSuffix:device]) base = [base substringToIndex:base.length - device.length];
  return [base hasSuffix:@"@3x"] ? 3 : [base hasSuffix:@"@2x"] ? 2 : 1;
}
// The file itself, or for "a/b.png" and "a/b" the variant for the screen, as -imageNamed: looks for it. nil when there
// is none.
static NSString *variant(NSString *path) {
  NSFileManager *files = [NSFileManager defaultManager];
  NSString *type = path.pathExtension, *base = path;
  static NSSet *known;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    known =
        [NSSet setWithObjects:@"png", @"jpg", @"jpeg", @"gif", @"PNG", @"JPG", @"JPEG", @"GIF", @"heic", @"webp", @"tif", @"tiff", @"bmp", @"pdf", nil];
  });
  if ([known containsObject:type]) base = path.stringByDeletingPathExtension; else type = @"png";
  int own = (int)ApxScreenScale();
  int order[] = {own, own == 3 ? 2 : 3, own == 1 ? 2 : 1};
  if (scale_in_name(base) == 1)
    for (int i = 0; i < 3; i++)
      for (NSString *device in @[ @"~iphone", @"" ]) {
        NSString *at = order[i] == 1 ? @"" : [NSString stringWithFormat:@"@%dx", order[i]];
        NSString *file = [NSString stringWithFormat:@"%@%@%@.%@", base, at, device, type];
        if ([files fileExistsAtPath:file]) return file;
      }
  NSString *file = [base stringByAppendingPathExtension:type];
  return [files fileExistsAtPath:file] ? file : nil;
}
- (instancetype)initWithContentsOfFile:(NSString *)path {
  if (!path.length) return nil;
  NSString *file = variant(path) ?: path;
  NSData *data = [NSData dataWithContentsOfFile:file];
  return data ? [self initWithData:data scale:scale_in_name(file)] : nil;
}
- (instancetype)init {
  if ((self = [super init])) _scale = 1;
  return self;
}
- (void)dealloc { CGImageRelease(_cg); }

+ (UIImage *)imageWithData:(NSData *)data { return [[self alloc] initWithData:data]; }
+ (UIImage *)imageWithData:(NSData *)data scale:(CGFloat)scale { return [[self alloc] initWithData:data scale:scale]; }
+ (UIImage *)imageWithContentsOfFile:(NSString *)path { return [[self alloc] initWithContentsOfFile:path]; }
+ (UIImage *)imageWithCGImage:(CGImageRef)cg { return [[self alloc] initWithCGImage:cg]; }
+ (UIImage *)imageWithCGImage:(CGImageRef)cg scale:(CGFloat)scale orientation:(UIImageOrientation)orientation {
  return [[self alloc] initWithCGImage:cg scale:scale orientation:orientation];
}

// ---- By name ----

// UIKit/resources/Catalog.m: the image of the bundle's Assets.car, nil when it has none of that name.
UIImage *apx_catalog_image(NSString *name, NSBundle *bundle, UITraitCollection *traits);
static UIImage *named(NSString *name, NSBundle *bundle, UITraitCollection *traits);

+ (UIImage *)imageNamed:(NSString *)name { return named(name, nil, nil); }
+ (UIImage *)imageNamed:(NSString *)name
                         inBundle:(NSBundle *)bundle
    compatibleWithTraitCollection:(UITraitCollection *)traits {
  return named(name, bundle, traits);
}
+ (UIImage *)imageNamed:(NSString *)name
               inBundle:(NSBundle *)bundle
      withConfiguration:(UIImageConfiguration *)configuration {
  UIImage *image = named(name, bundle, configuration.traitCollection);
  return configuration ? [image imageWithConfiguration:configuration] : image;
}
static UIImage *named(NSString *name, NSBundle *bundle, UITraitCollection *traits) {
  if (!name.length) return nil;
  UIImage *listed = apx_catalog_image(name, bundle, traits);
  if (listed) return listed;
  NSString *folder = (bundle ?: [NSBundle mainBundle]).resourcePath;
  if (!folder) return nil;
  NSString *path = [folder stringByAppendingPathComponent:name];
  static NSMutableDictionary *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  @synchronized(cache) {
    UIImage *known = cache[path];
    if (known) return known;
  }
  NSString *file = variant(path);
  UIImage *image = nil;
  if (file) image = [[UIImage alloc] initWithData:[NSData dataWithContentsOfFile:file] scale:scale_in_name(file)];
  if (!image) return nil;
  image->_shared = YES;
  @synchronized(cache) { cache[path] = image; }
  return image;
}

// Of a pair of symbols "left" and "right" say where they point, "backward" and "forward" where that is in the text's
// direction. Those that begin with the word are the ones for playing, which stay as they are.
static BOOL pointsAlongTheText(NSString *name) {
  for (NSString *word in @[ @".backward", @".forward" ]) {
    NSRange r = [name rangeOfString:word];
    if (r.length && (NSMaxRange(r) == name.length || [name characterAtIndex:NSMaxRange(r)] == '.')) return YES;
  }
  return NO;
}
+ (UIImage *)systemImageNamed:(NSString *)name { return [self systemImageNamed:name withConfiguration:nil]; }
+ (UIImage *)systemImageNamed:(NSString *)name compatibleWithTraitCollection:(UITraitCollection *)traits {
  return [self systemImageNamed:name withConfiguration:nil];
}
+ (UIImage *)systemImageNamed:(NSString *)name withConfiguration:(UIImageConfiguration *)configuration {
  return [self _apxSystemImageNamed:name variableValue:-1 how:0 withConfiguration:configuration];
}
+ (UIImage *)systemImageNamed:(NSString *)name variableValue:(double)value withConfiguration:(UIImageConfiguration *)configuration {
  return [self _apxSystemImageNamed:name variableValue:fmin(fmax(value, 0), 1) how:0 withConfiguration:configuration];
}
// The parts of a symbol in their colours, one over the other.
static CGImageRef CF_RETURNS_RETAINED joined(NSArray *parts, NSArray *colors, UIColor *tint) {
  size_t w = CGImageGetWidth((__bridge CGImageRef)parts[0]), h = CGImageGetHeight((__bridge CGImageRef)parts[0]);
  CGRect all = CGRectMake(0, 0, w, h);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c[2];
  for (int i = 0; i < 2; i++)
    c[i] = CGBitmapContextCreate(NULL, w, h, 8, 0, space, kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(space);
  for (NSUInteger i = parts.count; c[0] && c[1] && i-- > 0;) {
    UIColor *color = colors[i] == (id)[NSNull null] ? tint ?: UIColor.blackColor : colors[i];
    CGContextSetBlendMode(c[1], kCGBlendModeCopy);
    CGContextDrawImage(c[1], all, (__bridge CGImageRef)parts[i]);
    CGContextSetBlendMode(c[1], kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(c[1], [color resolvedColorWithTraitCollection:UITraitCollection.currentTraitCollection].CGColor);
    CGContextFillRect(c[1], all);
    CGImageRef one = CGBitmapContextCreateImage(c[1]);
    CGContextDrawImage(c[0], all, one);
    CGImageRelease(one);
  }
  CGImageRef made = c[0] && c[1] ? CGBitmapContextCreateImage(c[0]) : NULL;
  CGContextRelease(c[0]);
  CGContextRelease(c[1]);
  return made;
}
+ (UIImage *)_apxSystemImageNamed:(NSString *)name variableValue:(double)value how:(NSInteger)how withConfiguration:(UIImageConfiguration *)configuration {
  if (!name.length) return nil;
  UIImageSymbolConfiguration *symbol = [configuration isKindOfClass:[UIImageSymbolConfiguration class]]
                                           ? (id)configuration
                                           : [UIImageSymbolConfiguration unspecifiedConfiguration];
  CGFloat size = [symbol _apxSize], pointSize = [symbol _apxPointSize], scale = ApxScreenScale(), aspect = ApxSymbolAspect(name);
  int weight = [symbol _apxWeight], symWeight = [symbol _apxSymbolWeight], symScale = [symbol _apxSymbolScale];
  static NSCache *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [[NSCache alloc] init]; });
  NSString *key = [NSString stringWithFormat:@"%@/%g/%d/%d/%g/%g/%d", name, pointSize, symWeight, symScale, scale, value < 0 ? -1 : round(value * 100) / 100, (int)how];
  UIImage *image = [cache objectForKey:key];
  if (!image) {
    apx_count(APX_COUNT_symbols);
    NSString *drawn = name;
    if (aspect == 0) {
      apx_gap([NSString stringWithFormat:@"+[UIImage systemImageNamed:]: no drawing for \"%@\"", name].UTF8String);
      NSRange badge = [name rangeOfString:@".badge"];
      if (badge.length) {  // without its badge it still says what it is about
        drawn =
            [[name substringToIndex:badge.location] stringByAppendingString:[name hasSuffix:@".fill"] ? @".fill" : @""];
        aspect = ApxSymbolAspect(drawn);
      }
      if (aspect == 0) drawn = name, aspect = 1;
    }
    CGSize box;
    CGFloat baseline = 0;
    UIEdgeInsets insets = UIEdgeInsetsZero;
    if (!ApxSymbolMetrics(name, pointSize, symWeight, symScale, scale, &box, &baseline, &insets)) {
      // Fallback for unmeasured symbol names: slightly taller than the font size.
      CGFloat h = ceil(size * 1.18 * scale) / scale;
      box = CGSizeMake(ceil(h * aspect * scale) / scale, h);
      baseline = h / 2 - size * 0.7046 / 2;  // capital letters beside it are centred on it
    }
    CGContextRef c = ApxCreateImageContext(box, NO, scale);
    if (!c) return nil;
    ApxDrawSymbolAt(c, drawn, CGRectMake(0, 0, box.width, box.height), weight, value < 0 ? -1 : round(value * 100) / 100, (int)how);
    CGImageRef cg = CGBitmapContextCreateImage(c);
    image = [[UIImage alloc] initWithCGImage:cg scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    CGContextRelease(c);
    image->_symbol = [name copy];
    image->_variable = value;
    image->_how = how;
    image->_flips = pointsAlongTheText(name);
    image->_hasBaseline = YES;
    image->_baseline = baseline;
    image->_alignmentRectInsets = insets;
    [cache setObject:image forKey:key];
  }
  UIImage *result = [image _apxTwin];
  result->_configuration = symbol;
  NSArray *own = [symbol _apxColorsOf:name];
  if (!own.count) return result;
  if (own.count > 1) {
    NSMutableArray *parts = [NSMutableArray array];
    CGSize box = result.size;
    for (int i = 0; i < (int)own.count; i++) {
      CGContextRef c = ApxCreateImageContext(box, NO, scale);
      if (!c) return result;
      ApxDrawSymbolPart(c, name, CGRectMake(0, 0, box.width, box.height), weight, value < 0 ? -1 : round(value * 100) / 100, (int)how, i);
      [parts addObject:CFBridgingRelease(CGBitmapContextCreateImage(c))];
      CGContextRelease(c);
    }
    result->_parts = parts, result->_partColors = own;
    if ([own containsObject:[NSNull null]]) return result;  // shown in the tint like others
    CGImageRef all = joined(parts, own, nil);
    if (all) CGImageRelease(result->_cg), result->_cg = all;
    result->_parts = nil;
    result->_renderingMode = UIImageRenderingModeAlwaysOriginal;
    result->_modeIsColors = YES;
    return result;
  }
  result = [result imageWithTintColor:own[0] renderingMode:UIImageRenderingModeAlwaysOriginal];
  result->_tint = nil;
  result->_modeIsColors = YES;
  return result;
}

+ (UIImage *)animatedImageWithImages:(NSArray<UIImage *> *)images duration:(NSTimeInterval)duration {
  if (!images.count) return nil;
  UIImage *image = [images[0] _apxTwin];
  image.images = [images copy];
  image.duration = duration;
  return image;
}
+ (UIImage *)animatedImageNamed:(NSString *)name duration:(NSTimeInterval)duration {
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < 1024; i++) {
    UIImage *image = [self imageNamed:[NSString stringWithFormat:@"%@%d", name, i]];
    if (image) [all addObject:image]; else if (i > 0) break;  // the first may be name0 or name1
  }
  return [self animatedImageWithImages:all duration:duration > 0 ? duration : all.count / 30.0];
}
+ (UIImage *)animatedResizableImageNamed:(NSString *)name
                               capInsets:(UIEdgeInsets)insets
                                duration:(NSTimeInterval)duration {
  UIImage *image = [self animatedImageNamed:name duration:duration];
  NSMutableArray *all = [NSMutableArray array];
  for (UIImage *i in image.images) [all addObject:[i resizableImageWithCapInsets:insets]];
  return [self animatedImageWithImages:all duration:image.duration];
}

+ (UIImage *)actionsImage { return [self systemImageNamed:@"ellipsis.circle"]; }
+ (UIImage *)addImage { return [self systemImageNamed:@"plus.circle"]; }
+ (UIImage *)removeImage { return [self systemImageNamed:@"minus.circle"]; }
+ (UIImage *)checkmarkImage { return [self systemImageNamed:@"checkmark.circle"]; }
+ (UIImage *)strokedCheckmarkImage { return [self systemImageNamed:@"checkmark.circle"]; }

// ---- Properties ----

- (CIImage *)CIImage { return _ci; }
- (CGImageRef)_apxPixels { return _cg; }
- (CGImageRef)CGImage { return _cg && !_ci ? (CGImageRef)CFAutorelease(CGImageRetain(_cg)) : NULL; }
static bool aside(UIImageOrientation o) {
  return o == UIImageOrientationLeft || o == UIImageOrientationRight || o == UIImageOrientationLeftMirrored ||
         o == UIImageOrientationRightMirrored;
}
- (CGSize)size {
  CGFloat w = CGImageGetWidth(_cg) / _scale, h = CGImageGetHeight(_cg) / _scale;
  return aside(_imageOrientation) ? CGSizeMake(h, w) : CGSizeMake(w, h);
}
- (BOOL)isSymbolImage { return _symbol != nil; }
- (UIImageConfiguration *)configuration { return _configuration; }
- (UIImageSymbolConfiguration *)symbolConfiguration {
  return [_configuration isKindOfClass:[UIImageSymbolConfiguration class]] ? (id)_configuration : nil;
}
- (UITraitCollection *)traitCollection { return [UITraitCollection currentTraitCollection]; }
- (UIImageAsset *)imageAsset {
  if (!_asset && !_ci && apx_image_has_variants(self)) _asset = [[UIImageAsset alloc] _apxInitWithCatalogImage:self];
  return _asset;
}
- (UIImageAsset *)_apxAsset { return _asset; }
- (NSString *)_apxSymbolName { return _symbol; }
- (void)_apxSetAsset:(UIImageAsset *)asset { _asset = asset; }
- (BOOL)_apxShared { return _shared; }
- (void)set_apxShared:(BOOL)shared { _shared = shared; }
- (UIGraphicsImageRendererFormat *)imageRendererFormat {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
  CGImageAlphaInfo a = CGImageGetAlphaInfo(_cg);
  f.scale = _scale;
  f.opaque = _cg && (a == kCGImageAlphaNone || a == kCGImageAlphaNoneSkipFirst || a == kCGImageAlphaNoneSkipLast);
  return f;
}
- (BOOL)isHighDynamicRange { return NO; }
- (BOOL)flipsForRightToLeftLayoutDirection { return _flips; }
- (CGFloat)baselineOffsetFromBottom { return _baseline; }
- (BOOL)hasBaseline { return _hasBaseline; }
- (BOOL)_apxIsTemplate {
  return _renderingMode == UIImageRenderingModeAlwaysTemplate ||
         (_renderingMode == UIImageRenderingModeAutomatic && _symbol);
}

// ---- Changed copies ----

- (UIImage *)_apxTwin {
  UIImage *i = [[UIImage alloc] init];
  i->_cg = CGImageRetain(_cg);
  i->_ci = _ci;
  i->_asset = _asset;
  i->_symbol = _symbol;
  i->_variable = _variable;
  i->_how = _how;
  i->_configuration = _configuration;
  i->_scale = _scale;
  i->_imageOrientation = _imageOrientation;
  i->_renderingMode = _renderingMode;
  i->_capInsets = _capInsets;
  i->_alignmentRectInsets = _alignmentRectInsets;
  i->_resizingMode = _resizingMode;
  i->_images = _images;
  i->_duration = _duration;
  i->_leftCapWidth = _leftCapWidth;
  i->_topCapHeight = _topCapHeight;
  i->_flips = _flips;
  i->_baseline = _baseline;
  i->_hasBaseline = _hasBaseline;
  i->_tint = _tint;
  i->_modeIsColors = _modeIsColors;
  i->_parts = _parts;
  i->_partColors = _partColors;
  return i;
}
- (UIImage *)resizableImageWithCapInsets:(UIEdgeInsets)insets resizingMode:(UIImageResizingMode)mode {
  UIImage *i = [self _apxTwin];
  i->_capInsets = insets;
  i->_resizingMode = mode;
  return i;
}
- (UIImage *)resizableImageWithCapInsets:(UIEdgeInsets)insets {
  return [self resizableImageWithCapInsets:insets resizingMode:UIImageResizingModeTile];
}
- (UIImage *)stretchableImageWithLeftCapWidth:(NSInteger)left topCapHeight:(NSInteger)top {
  CGSize s = self.size;  // the one point after the caps is what stretches; 0 means that direction stretches whole
  UIEdgeInsets e = UIEdgeInsetsMake(top, left, top > 0 ? fmax(0, s.height - top - 1) : 0,
                                    left > 0 ? fmax(0, s.width - left - 1) : 0);
  UIImage *i = [self resizableImageWithCapInsets:e resizingMode:UIImageResizingModeStretch];
  i->_leftCapWidth = left;
  i->_topCapHeight = top;
  return i;
}
- (UIImage *)imageWithAlignmentRectInsets:(UIEdgeInsets)insets {
  UIImage *i = [self _apxTwin];
  i->_alignmentRectInsets = insets;
  return i;
}
- (UIImage *)imageWithRenderingMode:(UIImageRenderingMode)mode {
  if (mode == _renderingMode) return self;
  UIImage *i = [self _apxTwin];
  i->_renderingMode = mode;
  i->_modeIsColors = NO;
  if (mode == UIImageRenderingModeAlwaysOriginal && _parts) {  // no tint any more: what would have it is black
    CGImageRef all = joined(_parts, _partColors, UIColor.blackColor);
    if (all) CGImageRelease(i->_cg), i->_cg = all;
  }
  if (mode != UIImageRenderingModeAutomatic) i->_parts = nil;
  return i;
}
- (UIImage *)imageFlippedForRightToLeftLayoutDirection {
  UIImage *i = [self _apxTwin];
  i->_flips = YES;
  return i;
}
- (UIImage *)imageWithHorizontallyFlippedOrientation {
  static const UIImageOrientation other[] = {
      UIImageOrientationUpMirrored,   UIImageOrientationDownMirrored, UIImageOrientationRightMirrored,
      UIImageOrientationLeftMirrored, UIImageOrientationUp,           UIImageOrientationDown,
      UIImageOrientationRight,        UIImageOrientationLeft};
  UIImage *i = [self _apxTwin];
  i->_imageOrientation = other[_imageOrientation];
  return i;
}
- (UIImage *)imageWithBaselineOffsetFromBottom:(CGFloat)offset {
  UIImage *i = [self _apxTwin];
  i->_baseline = offset;
  i->_hasBaseline = YES;
  return i;
}
- (UIImage *)imageWithoutBaseline {
  UIImage *i = [self _apxTwin];
  i->_baseline = 0;
  i->_hasBaseline = NO;
  return i;
}
static BOOL colored(UIImageConfiguration *c, NSString *symbol) {
  return [c isKindOfClass:[UIImageSymbolConfiguration class]] && [(UIImageSymbolConfiguration *)c _apxColorsOf:symbol].count;
}
// The symbol drawn with another configuration. What this image was made with besides stays: its tint, unless a colour
// comes with `change`, its rendering mode, how it is turned, its caps and insets.
- (UIImage *)_apxSymbolWith:(UIImageConfiguration *)configuration for:(UIImageConfiguration *)change {
  UIImage *i = [UIImage _apxSystemImageNamed:_symbol variableValue:_variable how:_how withConfiguration:configuration];
  if (!i) return nil;
  if (_tint && !colored(change, _symbol)) {
    i = [i imageWithTintColor:_tint renderingMode:_renderingMode];
    i->_renderingMode = _renderingMode;
  } else if (_renderingMode != UIImageRenderingModeAutomatic && !_modeIsColors) {
    i = [i imageWithRenderingMode:_renderingMode];
  }
  i->_imageOrientation = _imageOrientation;
  i->_flips = _flips;
  i->_capInsets = _capInsets;
  i->_resizingMode = _resizingMode;
  i->_leftCapWidth = _leftCapWidth;
  i->_topCapHeight = _topCapHeight;
  i->_alignmentRectInsets = _alignmentRectInsets;
  if (!_hasBaseline) i->_hasBaseline = NO, i->_baseline = 0;
  return i;
}
// What an effect shows one after the other, in the order in which the layers light; nil when the symbol has none.
- (NSArray<UIImage *> *)_apxFramesOfLayers:(NSInteger)how {
  int n = _symbol ? ApxSymbolLayers(_symbol) : 0;
  if (!n) return nil;
  double value = _variable;
  NSInteger was = _how;
  NSMutableArray *all = [NSMutableArray array];
  _how = how;
  for (int i = 0; i <= n; i++) {
    _variable = (double)i / n;
    [all addObject:[self _apxSymbolWith:_configuration for:nil]];
  }
  _variable = value, _how = was;
  return all;
}
- (UIImage *)imageWithConfiguration:(UIImageConfiguration *)configuration {
  if (_symbol) return [self _apxSymbolWith:configuration for:configuration];
  UIImage *i = [self _apxTwin];
  i->_configuration = configuration;
  return i;
}
- (UIImage *)imageByApplyingSymbolConfiguration:(UIImageSymbolConfiguration *)configuration {
  if (!_symbol) return nil;
  UIImageConfiguration *all =
      _configuration ? [_configuration configurationByApplyingConfiguration:configuration] : configuration;
  return [self _apxSymbolWith:all for:configuration];
}

- (CGImageRef)_apxCGImageWithTint:(UIColor *)tint {
  if (!_cg || !self._apxIsTemplate) return _cg;
  UIColor *color =
      [(tint ?: [UIColor blackColor]) resolvedColorWithTraitCollection:[UITraitCollection currentTraitCollection]];
  @synchronized(self) {
    // Another thread may ask for another colour at once, so the caller gets a reference of its own.
    if (_tinted && [_tintedWith isEqual:color]) return (CGImageRef)CFAutorelease(CFBridgingRetain(_tinted));
    if (_parts) {
      _tinted = CFBridgingRelease(joined(_parts, _partColors, color));
      _tintedWith = color;
      return _tinted ? (CGImageRef)CFAutorelease(CFBridgingRetain(_tinted)) : _cg;
    }
    size_t w = CGImageGetWidth(_cg), h = CGImageGetHeight(_cg);
    CGRect all = CGRectMake(0, 0, w, h);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, space,
                                           kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!c) return _cg;
    CGContextDrawImage(c, all, _cg);
    CGContextSetBlendMode(c, kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(c, color.CGColor);
    CGContextFillRect(c, all);
    id made = (__bridge_transfer id)CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    _tinted = made;
    _tintedWith = color;
    return (CGImageRef)CFAutorelease(CFBridgingRetain(made));
  }
}
- (UIImage *)imageWithTintColor:(UIColor *)color {
  return [self imageWithTintColor:color renderingMode:_renderingMode];
}
- (UIImage *)imageWithTintColor:(UIColor *)color renderingMode:(UIImageRenderingMode)mode { return [self _apxTinted:color parts:NO mode:mode]; }
- (UIImage *)_apxTinted:(UIColor *)color { return [self _apxTinted:color parts:YES mode:UIImageRenderingModeAlwaysOriginal]; }
- (UIImage *)_apxTinted:(UIColor *)color parts:(BOOL)keep mode:(UIImageRenderingMode)mode {
  UIImage *source = [self _apxTwin], *i = [self _apxTwin];
  source->_renderingMode = UIImageRenderingModeAlwaysTemplate;
  if (!keep) source->_parts = nil;
  i->_parts = nil;
  CGImageRef tinted = CGImageRetain([source _apxCGImageWithTint:color]);
  CGImageRelease(i->_cg);
  i->_cg = tinted;
  // Automatic no longer means "template" for a symbol that has got its colour.
  i->_renderingMode = mode == UIImageRenderingModeAutomatic && _symbol ? UIImageRenderingModeAlwaysOriginal : mode;
  i->_modeIsColors = NO;
  i->_tint = color;
  return i;
}

- (UIImage *)imageByPreparingForDisplay { return self; }
- (void)prepareForDisplayWithCompletionHandler:(void (^)(UIImage *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(self); });
}
- (UIImage *)imageByPreparingThumbnailOfSize:(CGSize)size {
  CGSize own = self.size;
  if (!(size.width > 0) || !(size.height > 0) || own.width <= 0 || own.height <= 0) return nil;
  CGFloat k = fmin(size.width / own.width, size.height / own.height);  // keeps the shape
  UIGraphicsImageRendererFormat *f = self.imageRendererFormat;
  CGSize to = CGSizeMake(fmax(1, round(own.width * k)), fmax(1, round(own.height * k)));
  return [[[UIGraphicsImageRenderer alloc] initWithSize:to
                                                 format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [self drawInRect:CGRectMake(0, 0, to.width, to.height)];
  }];
}
- (void)prepareThumbnailOfSize:(CGSize)size completionHandler:(void (^)(UIImage *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    handler([self imageByPreparingThumbnailOfSize:size]);
  });
}

// ---- Drawing ----

// Draws cg turned by orientation to fill rect, y down.
static void put(CGContextRef c, CGImageRef cg, CGRect r, UIImageOrientation orientation) {
  // Where the unit square of the picture (y up, as CGContextDrawImage has it) goes in the unit square (y down).
  static const CGAffineTransform turns[] = {{1, 0, 0, -1, 0, 1}, {-1, 0, 0, 1, 1, 0},  {0, -1, -1, 0, 1, 1},
                                            {0, 1, 1, 0, 0, 0},  {-1, 0, 0, -1, 1, 1}, {1, 0, 0, 1, 0, 0},
                                            {0, 1, -1, 0, 1, 0}, {0, -1, 1, 0, 0, 1}};
  CGContextSaveGState(c);
  CGContextConcatCTM(
      c, CGAffineTransformConcat(turns[orientation],
                                 CGAffineTransformMake(r.size.width, 0, 0, r.size.height, r.origin.x, r.origin.y)));
  CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), cg);
  CGContextRestoreGState(c);
}

// Nine parts: the corners keep their size, edges and centre are repeated or stretched.
static void put_parts(CGContextRef c, CGImageRef cg, CGRect r, CGSize own, CGFloat scale, UIEdgeInsets e, bool tile) {
  CGFloat fx =
      e.left + e.right > r.size.width ? r.size.width / (e.left + e.right) : 1;  // no room for the corners: smaller ones
  CGFloat fy = e.top + e.bottom > r.size.height ? r.size.height / (e.top + e.bottom) : 1;
  CGFloat sx[4] = {0, e.left, own.width - e.right, own.width}, sy[4] = {0, e.top, own.height - e.bottom, own.height};
  CGFloat dx[4] = {r.origin.x, r.origin.x + e.left * fx, CGRectGetMaxX(r) - e.right * fx, CGRectGetMaxX(r)};
  CGFloat dy[4] = {r.origin.y, r.origin.y + e.top * fy, CGRectGetMaxY(r) - e.bottom * fy, CGRectGetMaxY(r)};
  CGContextSaveGState(c);
  CGContextSetShouldAntialias(c, false);  // no seams between the parts
  for (int j = 0; j < 3; j++)
    for (int i = 0; i < 3; i++) {
      CGRect from = CGRectMake(sx[i], sy[j], sx[i + 1] - sx[i], sy[j + 1] - sy[j]),
             to = CGRectMake(dx[i], dy[j], dx[i + 1] - dx[i], dy[j + 1] - dy[j]);
      if (from.size.width <= 0 || from.size.height <= 0 || to.size.width <= 0 || to.size.height <= 0) continue;
      CGRect pixels = CGRectMake(round(from.origin.x * scale), round(from.origin.y * scale), 0, 0);
      pixels.size.width = fmax(1, round(CGRectGetMaxX(from) * scale) - pixels.origin.x);
      pixels.size.height = fmax(1, round(CGRectGetMaxY(from) * scale) - pixels.origin.y);
      CGImageRef part = CGImageCreateWithImageInRect(cg, pixels);
      if (!part) continue;
      bool across = tile && i == 1 && from.size.width > 1 / scale + 1e-6 && to.size.width != from.size.width,
           down = tile && j == 1 && from.size.height > 1 / scale + 1e-6 && to.size.height != from.size.height;
      if (across || down) {
        // The way that does not repeat fills the part whole.
        CGSize step = CGSizeMake(across ? from.size.width : to.size.width, down ? from.size.height : to.size.height);
        CGContextSaveGState(c);
        CGContextClipToRect(c, to);
        for (CGFloat y = to.origin.y; y < CGRectGetMaxY(to) - 1e-6; y += step.height)
          for (CGFloat x = to.origin.x; x < CGRectGetMaxX(to) - 1e-6; x += step.width)
            put(c, part, CGRectMake(x, y, step.width, step.height), UIImageOrientationUp);
        CGContextRestoreGState(c);
      } else {
        put(c, part, to, UIImageOrientationUp);
      }
      CGImageRelease(part);
    }
  CGContextRestoreGState(c);
}

- (void)_apxDraw:(CGRect)rect tint:(UIColor *)tint {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGImageRef cg = [self _apxCGImageWithTint:tint];
  rect = CGRectStandardize(rect);
  if (!c || !cg || CGRectIsEmpty(rect)) return;
  CGSize own = self.size;
  UIEdgeInsets e = _capInsets;
  bool whole = fabs(rect.size.width - own.width) < 1e-6 && fabs(rect.size.height - own.height) < 1e-6;
  bool plain = UIEdgeInsetsEqualToEdgeInsets(e, UIEdgeInsetsZero);
  if (whole || plain) {
    put(c, cg, rect, _imageOrientation);
    return;
  }
  if (_imageOrientation != UIImageOrientationUp) {  // its insets are those of the turned picture
    CGContextRef flat = ApxCreateImageContext(own, NO, _scale);
    if (!flat) return;
    put(flat, cg, CGRectMake(0, 0, own.width, own.height), _imageOrientation);
    CGImageRef turned = CGBitmapContextCreateImage(flat);
    put_parts(c, turned, rect, own, _scale, e, _resizingMode == UIImageResizingModeTile);
    CGImageRelease(turned);
    CGContextRelease(flat);
  } else {
    put_parts(c, cg, rect, own, _scale, e, _resizingMode == UIImageResizingModeTile);
  }
}
void ApxDrawImage(UIImage *image, CGRect rect, UIColor *tint) { [image _apxDraw:rect tint:tint]; }

- (void)drawInRect:(CGRect)rect {
  // On iOS a template drawn by hand is black, but takes the fill colour's place only through a tint: images know none
  // here.
  [self _apxDraw:rect tint:nil];
}
- (void)drawInRect:(CGRect)rect blendMode:(CGBlendMode)mode alpha:(CGFloat)alpha {
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (!c) return;
  CGContextSaveGState(c);
  CGContextSetBlendMode(c, mode);
  CGContextSetAlpha(c, alpha);
  [self drawInRect:rect];
  CGContextRestoreGState(c);
}
- (void)drawAtPoint:(CGPoint)p {
  CGSize s = self.size;
  [self drawInRect:CGRectMake(p.x, p.y, s.width, s.height)];
}
- (void)drawAtPoint:(CGPoint)p blendMode:(CGBlendMode)mode alpha:(CGFloat)alpha {
  CGSize s = self.size;
  [self drawInRect:CGRectMake(p.x, p.y, s.width, s.height) blendMode:mode alpha:alpha];
}
- (void)drawAsPatternInRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (!c || !_cg) return;
  CGContextSaveGState(c);
  [[UIColor colorWithPatternImage:self] setFill];
  CGContextFillRect(c, rect);
  CGContextRestoreGState(c);
}

// ---- NSObject ----

- (NSString *)description {
  CGSize s = self.size;
  if (_symbol)
    return [NSString stringWithFormat:@"<UIImage:%p symbol(system: %@) {%g, %g} baseline=%g>", (__bridge void *)self,
                                      _symbol, s.width, s.height, _baseline];
  return [NSString stringWithFormat:@"<UIImage:%p anonymous {%g, %g} renderingMode=%d>", (__bridge void *)self, s.width,
                                    s.height, (int)_renderingMode];
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[UIImage class]]) return NO;
  UIImage *o = object;
  return _cg && o->_cg == _cg && o->_scale == _scale && o->_imageOrientation == _imageOrientation &&
         o->_renderingMode == _renderingMode && UIEdgeInsetsEqualToEdgeInsets(o->_capInsets, _capInsets);
}
- (NSUInteger)hash { return (NSUInteger)_cg >> 4; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  if (_symbol) {
    [coder encodeObject:_symbol forKey:@"UISystemSymbolName"];
    if (self.symbolConfiguration) [coder encodeObject:self.symbolConfiguration forKey:@"UIImageSymbolConfiguration"];
    if (_tint) [coder encodeObject:_tint forKey:@"apx.tint"];
    [coder encodeDouble:_variable forKey:@"apx.value"];
    if (_modeIsColors) return;  // the configuration says it
  }
  else [coder encodeObject:UIImagePNGRepresentation([UIImage imageWithCGImage:_cg]) forKey:@"UIImageData"];
  [coder encodeDouble:_scale forKey:@"UIScale"];
  [coder encodeInteger:_imageOrientation forKey:@"UIImageOrientation"];
  [coder encodeInteger:_renderingMode forKey:@"UIRenderingMode"];
  if (!UIEdgeInsetsEqualToEdgeInsets(_capInsets, UIEdgeInsetsZero)) {
    [coder encodeUIEdgeInsets:_capInsets forKey:@"apx.capInsets"];
    [coder encodeInteger:_resizingMode forKey:@"apx.resizingMode"];
  }
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSString *symbol = [coder decodeObjectOfClass:[NSString class] forKey:@"UISystemSymbolName"];
  if (symbol) {
    double value = [coder containsValueForKey:@"apx.value"] ? [coder decodeDoubleForKey:@"apx.value"] : -1;
    UIImage *i = [UIImage _apxSystemImageNamed:symbol variableValue:value >= 0 ? fmin(value, 1) : -1 how:0
                             withConfiguration:[coder decodeObjectOfClass:[UIImageSymbolConfiguration class] forKey:@"UIImageSymbolConfiguration"]];
    NSInteger mode = [coder decodeIntegerForKey:@"UIRenderingMode"];
    UIColor *tint = [coder decodeObjectOfClass:[UIColor class] forKey:@"apx.tint"];
    if (tint) return [i imageWithTintColor:tint renderingMode:mode];
    return mode ? [i imageWithRenderingMode:mode] : i;
  }
  CGImageRef cg = ApxImageDecode([coder decodeObjectOfClass:[NSData class] forKey:@"UIImageData"], NULL);
  NSInteger turn = [coder decodeIntegerForKey:@"UIImageOrientation"];
  self = [self initWithCGImage:cg
                         scale:[coder decodeDoubleForKey:@"UIScale"]
                   orientation:turn >= 0 && turn < 8 ? turn : 0];
  CGImageRelease(cg);
  if (!self) return nil;
  _renderingMode = [coder decodeIntegerForKey:@"UIRenderingMode"];
  if ([coder containsValueForKey:@"apx.capInsets"]) {
    _capInsets = [coder decodeUIEdgeInsetsForKey:@"apx.capInsets"];
    _resizingMode = [coder decodeIntegerForKey:@"apx.resizingMode"] == UIImageResizingModeStretch ? UIImageResizingModeStretch : UIImageResizingModeTile;
  }
  return self;
}
@end

// ---- Files ----

NSData *UIImagePNGRepresentation(UIImage *image) {
  if (!image.CGImage) return nil;
  if (image.imageOrientation == UIImageOrientationUp) return ApxImageEncode(image.CGImage, NO, 1, 1);
  CGSize s = image.size;  // PNG has nowhere to say how it is turned
  CGContextRef c = ApxCreateImageContext(s, NO, image.scale);
  if (!c) return nil;
  put(c, image.CGImage, CGRectMake(0, 0, s.width, s.height), image.imageOrientation);
  CGImageRef flat = CGBitmapContextCreateImage(c);
  NSData *data = ApxImageEncode(flat, NO, 1, 1);
  CGImageRelease(flat);
  CGContextRelease(c);
  return data;
}
NSData *UIImageJPEGRepresentation(UIImage *image, CGFloat quality) {
  static const int exif[] = {1, 3, 8, 6, 2, 4, 5, 7};  // by UIImageOrientation
  return image.CGImage ? ApxImageEncode(image.CGImage, YES, fmin(fmax(quality, 0), 1), exif[image.imageOrientation])
                       : nil;
}

// ---- Configurations ----

static const UIFontWeight weights[] = {0, -0.8, -0.6, -0.4, 0, 0.23, 0.3, 0.4, 0.56, 0.62};
UIFontWeight UIFontWeightForImageSymbolWeight(UIImageSymbolWeight w) {
  return w > 0 && w < 10 ? weights[w] : UIFontWeightRegular;
}
UIImageSymbolWeight UIImageSymbolWeightForFontWeight(UIFontWeight weight) {
  int best = UIImageSymbolWeightRegular;
  for (int i = 1; i < 10; i++)
    if (fabs(weights[i] - weight) < fabs(weights[best] - weight)) best = i;
  return best;
}

@implementation UIImageConfiguration {
 @protected
  UITraitCollection *_traits;
  NSLocale *_locale;
}
@synthesize locale = _locale;
+ (instancetype)configurationWithTraitCollection:(UITraitCollection *)traits { return [[[self alloc] init] configurationWithTraitCollection:traits]; }
+ (instancetype)configurationWithLocale:(NSLocale *)locale { return [[[self alloc] init] configurationWithLocale:locale]; }
- (instancetype)configurationWithLocale:(NSLocale *)locale {
  UIImageConfiguration *c = [self _apxMutate];
  c->_locale = locale;
  return (id)c;
}
- (UITraitCollection *)traitCollection { return _traits; }
- (instancetype)configurationWithTraitCollection:(UITraitCollection *)traits {
  UIImageConfiguration *c = [self _apxMutate];
  c->_traits = traits;
  return (id)c;
}
- (instancetype)configurationByApplyingConfiguration:(UIImageConfiguration *)other { return other ? (id)other : self; }
- (UIImageConfiguration *)_apxMutate {
  UIImageConfiguration *c = [[[self class] alloc] init];
  c->_traits = _traits;
  c->_locale = _locale;
  return c;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
@end

@implementation UIImageSymbolConfiguration {
  CGFloat _pointSize;  // 0 = not said
  UIImageSymbolWeight _weight;
  UIImageSymbolScale _scale;
  UIFontTextStyle _style;
  NSArray<UIColor *> *_colors;  // of a palette, or the one of a hierarchy
  BOOL _hierarchical, _multicolor;
  BOOL _monochrome;  // takes the colours from what it is applied to
}
- (UIImageConfiguration *)_apxMutate {
  UIImageSymbolConfiguration *c = (id)[super _apxMutate];
  c->_pointSize = _pointSize;
  c->_weight = _weight;
  c->_scale = _scale;
  c->_style = _style;
  c->_colors = _colors;
  c->_hierarchical = _hierarchical;
  c->_multicolor = _multicolor;
  c->_monochrome = _monochrome;
  return c;
}
static UIImageSymbolConfiguration *make(CGFloat size, UIImageSymbolWeight weight, UIImageSymbolScale scale,
                                        UIFontTextStyle style) {
  UIImageSymbolConfiguration *c = [[UIImageSymbolConfiguration alloc] init];
  c->_pointSize = size;
  c->_weight = weight;
  c->_scale = scale;
  c->_style = [style copy];
  return c;
}
+ (UIImageSymbolConfiguration *)unspecifiedConfiguration { return make(0, 0, 0, nil); }
+ (instancetype)configurationWithScale:(UIImageSymbolScale)scale { return (id)make(0, 0, scale, nil); }
+ (instancetype)configurationWithPointSize:(CGFloat)size { return (id)make(size, 0, 0, nil); }
+ (instancetype)configurationWithWeight:(UIImageSymbolWeight)weight { return (id)make(0, weight, 0, nil); }
+ (instancetype)configurationWithPointSize:(CGFloat)size weight:(UIImageSymbolWeight)weight {
  return (id)make(size, weight, 0, nil);
}
+ (instancetype)configurationWithPointSize:(CGFloat)size
                                    weight:(UIImageSymbolWeight)weight
                                     scale:(UIImageSymbolScale)scale {
  return (id)make(size, weight, scale, nil);
}
+ (instancetype)configurationWithTextStyle:(UIFontTextStyle)style { return (id)make(0, 0, 0, style); }
+ (instancetype)configurationWithTextStyle:(UIFontTextStyle)style scale:(UIImageSymbolScale)scale {
  return (id)make(0, 0, scale, style);
}
+ (instancetype)configurationWithFont:(UIFont *)font {
  return [self configurationWithFont:font scale:UIImageSymbolScaleUnspecified];
}
+ (instancetype)configurationWithFont:(UIFont *)font scale:(UIImageSymbolScale)scale {
  NSDictionary *traits = [font.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute];
  return (id)make(font.pointSize, UIImageSymbolWeightForFontWeight([traits[UIFontWeightTrait] doubleValue]), scale,
                  nil);
}
+ (instancetype)configurationWithHierarchicalColor:(UIColor *)color {
  UIImageSymbolConfiguration *c = make(0, 0, 0, nil);
  if (color) c->_colors = @[ color ];
  c->_hierarchical = YES;
  return (id)c;
}
+ (instancetype)configurationWithPaletteColors:(NSArray<UIColor *> *)colors {
  UIImageSymbolConfiguration *c = make(0, 0, 0, nil);
  if (colors.count) c->_colors = [colors copy];
  return (id)c;
}
+ (instancetype)configurationPreferringMulticolor {
  UIImageSymbolConfiguration *c = make(0, 0, 0, nil);
  c->_multicolor = YES;
  return (id)c;
}
+ (instancetype)configurationPreferringMonochrome {
  UIImageSymbolConfiguration *c = make(0, 0, 0, nil);
  c->_monochrome = YES;
  return (id)c;
}
- (instancetype)configurationByApplyingConfiguration:(UIImageConfiguration *)other {
  if (![other isKindOfClass:[UIImageSymbolConfiguration class]]) return self;
  UIImageSymbolConfiguration *o = (id)other, *c = (id)[self _apxMutate];
  if (o->_pointSize > 0) c->_pointSize = o->_pointSize, c->_style = nil;
  if (o->_style) c->_style = o->_style, c->_pointSize = 0;
  if (o->_weight) c->_weight = o->_weight;
  if (o->_scale) c->_scale = o->_scale;
  if (o->_colors) c->_colors = o->_colors, c->_hierarchical = o->_hierarchical;
  if (o->_multicolor) c->_multicolor = YES;  // UNDOCUMENTED: a symbol that has no colours of its own then takes the others
  if (o->_colors || o->_multicolor) c->_monochrome = NO;
  if (o->_monochrome) c->_monochrome = YES, c->_colors = nil, c->_multicolor = NO;
  return (id)c;
}
#define WITHOUT(name, change) \
  -(instancetype)name { \
    UIImageSymbolConfiguration *c = (id)[self _apxMutate]; \
    change; \
    return (id)c; \
  }
WITHOUT(configurationWithoutTextStyle, c->_style = nil)
WITHOUT(configurationWithoutScale, c->_scale = 0)
WITHOUT(configurationWithoutWeight, c->_weight = 0)
WITHOUT(configurationWithoutPointSizeAndWeight, (c->_pointSize = 0, c->_weight = 0))

- (CGFloat)_apxPointSize {
  return _pointSize > 0 ? _pointSize : _style ? [UIFont preferredFontForTextStyle:_style].pointSize : 17;
}
- (CGFloat)_apxSize {
  CGFloat size = [self _apxPointSize];
  return size * (_scale == UIImageSymbolScaleSmall ? 0.8 : _scale == UIImageSymbolScaleLarge ? 1.28 : 1);
}
- (int)_apxSymbolWeight {
  return _weight > 0 ? (int)_weight : [_style isEqualToString:UIFontTextStyleHeadline] ? UIImageSymbolWeightSemibold : UIImageSymbolWeightRegular;
}
- (int)_apxSymbolScale {
  return _scale >= UIImageSymbolScaleSmall && _scale <= UIImageSymbolScaleLarge ? (int)_scale : UIImageSymbolScaleMedium;
}
- (int)_apxWeight {
  return [self _apxSymbolWeight] * 100;
}
// The colours that everybody expects, where the drawing has parts for them. UNDOCUMENTED: which symbols of Apple's have which.
static NSArray *natural(NSString *name, int parts) {
  static NSDictionary<NSString *, NSArray *> *whole;
  static NSDictionary<NSString *, UIColor *> *signs;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    UIColor *red = UIColor.systemRedColor, *green = UIColor.systemGreenColor, *yellow = UIColor.systemYellowColor;
    whole = @{
      @"plus.circle.fill" : @[ UIColor.whiteColor, green ], @"minus.circle.fill" : @[ UIColor.whiteColor, red ],
      @"exclamationmark.triangle.fill" : @[ yellow ], @"exclamationmark.octagon.fill" : @[ red ], @"heart.fill" : @[ red ],
      @"sun.max.fill" : @[ yellow ], @"star.fill" : @[ yellow ], @"leaf.fill" : @[ green ], @"flame.fill" : @[ UIColor.systemOrangeColor ],
      @"drop.fill" : @[ UIColor.systemBlueColor ]
    };
    signs = @{@"" : red, @".minus" : red, @".xmark" : red, @".plus" : green, @".checkmark" : green, @".exclamationmark" : yellow};
  });
  if (whole[name].count == (NSUInteger)parts) return whole[name];
  NSRange badge = [name rangeOfString:@".badge" options:NSBackwardsSearch];
  if (!badge.length || parts < 2) return nil;
  NSString *sign = [name substringFromIndex:NSMaxRange(badge)];
  if ([sign hasSuffix:@".fill"]) sign = [sign substringToIndex:sign.length - 5];
  if (!signs[sign]) return nil;
  NSMutableArray *all = [NSMutableArray arrayWithObject:signs[sign]];
  while (all.count < (NSUInteger)parts) [all addObject:[NSNull null]];
  return all;
}
// A colour for each part of the symbol from the front to the back, one for all of it, or nil.
- (NSArray *)_apxColorsOf:(NSString *)name {
  int parts = ApxSymbolParts(name);
  NSArray *own = _multicolor && parts ? natural(name, parts) : nil;
  if (own || !_colors) return own;
  if (parts < 2 || (_colors.count < 2 && !_hierarchical)) return @[ _colors[0] ];
  // UNDOCUMENTED: how faint the lower levels are, and that parts without a colour have the palette's last.
  static const double faint[ApxMostParts] = {1, 0.5, 0.25};
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < parts; i++) {
    UIColor *c = _colors[MIN((NSUInteger)i, _colors.count - 1)];
    [all addObject:_hierarchical && i ? [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
      UIColor *now = [c resolvedColorWithTraitCollection:t];
      return [now colorWithAlphaComponent:CGColorGetAlpha(now.CGColor) * faint[i]];
    }] : c];
  }
  return all;
}
- (void)encodeWithCoder:(NSCoder *)coder {  // the keys are those of nibs, those of the colours our own
  [super encodeWithCoder:coder];
  [coder encodeDouble:_pointSize forKey:@"UIPointSize"];
  [coder encodeInteger:_weight forKey:@"UISymbolWeight"];
  [coder encodeInteger:_scale forKey:@"UISymbolScale"];
  if (_style) [coder encodeObject:_style forKey:@"UITextStyle"];
  if (_colors) [coder encodeObject:_colors forKey:@"apx.colors"];
  [coder encodeInteger:_hierarchical | _multicolor << 1 | _monochrome << 2 forKey:@"apx.colorMode"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super initWithCoder:coder])) return nil;
  double size = [coder decodeDoubleForKey:@"UIPointSize"];
  _pointSize = size > 0 && size < 1e4 ? size : 0;
  _weight = MIN(MAX([coder decodeIntegerForKey:@"UISymbolWeight"], 0), UIImageSymbolWeightBlack);
  _scale = MIN(MAX([coder decodeIntegerForKey:@"UISymbolScale"], -1), UIImageSymbolScaleLarge);
  _style = [[coder decodeObjectOfClass:[NSString class] forKey:@"UITextStyle"] copy];
  NSArray *colors = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [UIColor class], nil] forKey:@"apx.colors"];
  if ([colors isKindOfClass:[NSArray class]] && colors.count) {
    _colors = colors;
    for (id c in colors) if (![c isKindOfClass:[UIColor class]]) _colors = nil;
  }
  NSInteger mode = [coder decodeIntegerForKey:@"apx.colorMode"];
  _hierarchical = mode & 1, _multicolor = mode >> 1 & 1, _monochrome = mode >> 2 & 1;
  return self;
}
- (BOOL)isEqualToConfiguration:(UIImageSymbolConfiguration *)o {
  return [o isKindOfClass:[UIImageSymbolConfiguration class]] && o->_pointSize == _pointSize && o->_weight == _weight &&
         o->_scale == _scale && (o->_style == _style || [o->_style isEqualToString:_style]) &&
         (o->_colors == _colors || [o->_colors isEqual:_colors]) && o->_hierarchical == _hierarchical && o->_multicolor == _multicolor;
}
- (BOOL)isEqual:(id)o { return o == self || [self isEqualToConfiguration:o]; }
- (NSUInteger)hash { return (NSUInteger)(_pointSize * 16) ^ (NSUInteger)_weight << 8 ^ (NSUInteger)_scale << 16; }
@end

@implementation CIImage (UIKitAdditions)
- (instancetype)initWithImage:(UIImage *)image { return [self initWithImage:image options:nil]; }
- (instancetype)initWithImage:(UIImage *)image options:(NSDictionary *)options {
  return image.CIImage ? (id)image.CIImage : [self initWithCGImage:image.CGImage options:options];
}
@end
