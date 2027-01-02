// The variants of one picture: those of a catalog's image, and those an app registers. A view that shows an image of a group takes the
// variant for its own traits (apx_image_for_traits). And the reader, which makes images from files.
#import "UIImage_Private.h"
#import "Resources_Private.h"
#import <UIKit/UIKit.h>

@interface ApxImageVariant : NSObject <NSSecureCoding> {
 @public
  UIImage *_image;  // a copy that does not know the group, which would keep it
  UITraitCollection *_traits;
  UIImageConfiguration *_configuration;
}
@end
@implementation ApxImageVariant
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_image forKey:@"image"];
  [c encodeObject:_traits forKey:@"traits"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _image = [c decodeObjectOfClass:UIImage.class forKey:@"image"];
    _traits = [c decodeObjectOfClass:UITraitCollection.class forKey:@"traits"] ?: [UITraitCollection new];
  }
  return _image ? self : nil;
}
@end

@implementation UIImageAsset {
  NSMutableArray<ApxImageVariant *> *_variants;
  UIImage *_listed;  // of the catalog, which knows the others
}
- (instancetype)init {
  if ((self = [super init])) _variants = [NSMutableArray array];
  return self;
}
- (instancetype)_apxInitWithCatalogImage:(UIImage *)image {
  if ((self = [self init])) _listed = apx_catalog_copy(image);
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_variants forKey:@"variants"];
  if (_listed) [c encodeObject:_listed forKey:@"image"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    NSArray *all = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, ApxImageVariant.class, nil] forKey:@"variants"];
    _variants = [NSMutableArray array];
    for (id v in [all isKindOfClass:NSArray.class] ? all : @[]) {
      if ([v isKindOfClass:ApxImageVariant.class]) [_variants addObject:v];
    }
    _listed = [c decodeObjectOfClass:UIImage.class forKey:@"image"];
  }
  return self;
}

// "If you don't define these traits ... the following defaults are assigned: displayScale = 1.0, userInterfaceIdiom = unspecified."
static BOOL same(UITraitCollection *a, UITraitCollection *b) {
  double x = a.displayScale > 0 ? a.displayScale : 1, y = b.displayScale > 0 ? b.displayScale : 1;
  return x == y && a.userInterfaceIdiom == b.userInterfaceIdiom && a.userInterfaceStyle == b.userInterfaceStyle &&
         a.accessibilityContrast == b.accessibilityContrast && a.horizontalSizeClass == b.horizontalSizeClass &&
         a.verticalSizeClass == b.verticalSizeClass && a.layoutDirection == b.layoutDirection && a.displayGamut == b.displayGamut;
}
- (NSInteger)_apxFind:(UITraitCollection *)traits like:(UIImageConfiguration *)configuration {
  for (NSUInteger i = 0; i < _variants.count; i++) {
    ApxImageVariant *v = _variants[i];
    if (same(v->_traits, traits) && (v->_configuration == configuration || [v->_configuration isEqual:configuration])) return i;
  }
  return NSNotFound;
}
- (void)_apxAdd:(UIImage *)image traits:(UITraitCollection *)traits configuration:(UIImageConfiguration *)configuration {
  if (!image) return;
  ApxImageVariant *v = [ApxImageVariant new];
  v->_traits = traits ?: [UITraitCollection new];
  v->_configuration = configuration;
  v->_image = [image _apxTwin];
  [v->_image _apxSetAsset:nil];
  @synchronized(self) {
    NSInteger at = [self _apxFind:v->_traits like:configuration];
    if (at == NSNotFound) [_variants addObject:v];
    else _variants[at] = v;
  }
  // One that others show as well does not become part of the group for them.
  if (!image._apxShared) [image _apxSetAsset:self];
}
- (void)_apxRemove:(UITraitCollection *)traits configuration:(UIImageConfiguration *)configuration {
  @synchronized(self) {
    NSInteger at = [self _apxFind:traits like:configuration];
    if (at != NSNotFound) [_variants removeObjectAtIndex:at];
  }
}
static UIImageConfiguration *symbols(UIImageConfiguration *c) { return [c isKindOfClass:UIImageSymbolConfiguration.class] ? [c configurationWithTraitCollection:nil] : nil; }
- (void)registerImage:(UIImage *)image withTraitCollection:(UITraitCollection *)traits { [self _apxAdd:image traits:traits configuration:nil]; }
- (void)registerImage:(UIImage *)image withConfiguration:(UIImageConfiguration *)configuration {
  [self _apxAdd:image traits:configuration.traitCollection configuration:symbols(configuration)];
}
- (void)unregisterImageWithTraitCollection:(UITraitCollection *)traits { [self _apxRemove:traits configuration:nil]; }
- (void)unregisterImageWithConfiguration:(UIImageConfiguration *)configuration {
  [self _apxRemove:configuration.traitCollection configuration:symbols(configuration)];
}

// UNDOCUMENTED what the best match is: a variant for something else than what is wanted is the last choice, then the device, the appearance,
// the contrast and the sizes count in this order, and the scale decides between those that are alike.
static double fit(UITraitCollection *has, UITraitCollection *wanted) {
  UITraitCollection *now = UITraitCollection.currentTraitCollection;
  double score = 0;
#define PART(name, none, weight)                                           \
  {                                                                        \
    NSInteger h = has.name, w = wanted.name;                               \
    if (w == none) w = now.name;                                           \
    if (h != none) score += h == w ? weight : -1000.0 * weight;            \
  }
  PART(userInterfaceIdiom, UIUserInterfaceIdiomUnspecified, 256)
  PART(userInterfaceStyle, UIUserInterfaceStyleUnspecified, 128)
  PART(accessibilityContrast, UIAccessibilityContrastUnspecified, 64)
  PART(horizontalSizeClass, UIUserInterfaceSizeClassUnspecified, 32)
  PART(verticalSizeClass, UIUserInterfaceSizeClassUnspecified, 32)
  PART(layoutDirection, UITraitEnvironmentLayoutDirectionUnspecified, 16)
  PART(displayGamut, UIDisplayGamutUnspecified, 8)
#undef PART
  double h = has.displayScale > 0 ? has.displayScale : 1, w = wanted.displayScale > 0 ? wanted.displayScale : now.displayScale;
  return score - fabs(h - w) + (h > w ? 0.5 : 0);
}
- (UIImage *)_apxImageFor:(UITraitCollection *)traits {
  if (!traits) traits = UITraitCollection.currentTraitCollection;
  ApxImageVariant *best;
  double most = 0;
  @synchronized(self) {
    for (ApxImageVariant *v in _variants) {
      double f = fit(v->_traits, traits);
      if (!best || f > most) best = v, most = f;
    }
  }
  if (!best || (_listed && most < -500)) return nil;  // the catalog has something nearer
  UIImage *image = [best->_image _apxTwin];
  [image _apxSetAsset:self];
  return image;
}
- (UIImage *)imageWithTraitCollection:(UITraitCollection *)traits {
  UIImage *image = [self _apxImageFor:traits] ?: apx_image_for_traits(_listed, traits);
  return image ?: [UIImage new];
}
- (UIImage *)imageWithConfiguration:(UIImageConfiguration *)configuration {
  UIImageConfiguration *symbol = symbols(configuration);
  if (symbol) {
    @synchronized(self) {
      NSInteger at = [self _apxFind:configuration.traitCollection like:symbol];
      if (at != NSNotFound) return _variants[at]->_image;
    }
  }
  UIImage *image = [self imageWithTraitCollection:configuration.traitCollection];
  return symbol && image.isSymbolImage ? [image imageWithConfiguration:symbol] : image;
}
@end

// ---- Reading ----
@implementation UIImageReaderConfiguration
- (id)copyWithZone:(NSZone *)zone {
  UIImageReaderConfiguration *c = [UIImageReaderConfiguration new];
  c->_prefersHighDynamicRange = _prefersHighDynamicRange;
  c->_preferredThumbnailSize = _preferredThumbnailSize;
  c->_preparesImagesForDisplay = _preparesImagesForDisplay;
  c->_pixelsPerInch = _pixelsPerInch;
  return c;
}
@end
@implementation UIImageReader
+ (UIImageReader *)defaultReader {
  static UIImageReader *reader;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ reader = [UIImageReader readerWithConfiguration:[UIImageReaderConfiguration new]]; });
  return reader;
}
+ (instancetype)readerWithConfiguration:(UIImageReaderConfiguration *)configuration {
  UIImageReader *r = [[self alloc] init];
  r->_configuration = [configuration copy];
  return r;
}
- (UIImage *)imageWithContentsOfFileURL:(NSURL *)url {
  return url.isFileURL ? [self imageWithData:[NSData dataWithContentsOfURL:url]] : nil;
}
// Images are decoded when they are made and have eight bits for a colour: there is nothing to prepare, and no wider range.
- (UIImage *)imageWithData:(NSData *)data {
  // 72 pixels of an inch are a scale of 1 (UNDOCUMENTED), and the scale is a whole number.
  double scale = _configuration.pixelsPerInch > 0 ? MAX(1, round(_configuration.pixelsPerInch / 72)) : 1;
  UIImage *image = [UIImage imageWithData:data ?: NSData.data scale:1];
  CGSize small = _configuration.preferredThumbnailSize;
  if (small.width > 0 && small.height > 0 && (image.size.width > small.width || image.size.height > small.height)) image = [image imageByPreparingThumbnailOfSize:small];
  if (!image.CGImage || scale == image.scale) return image;
  return [UIImage imageWithCGImage:image.CGImage scale:scale orientation:image.imageOrientation];
}
- (void)imageWithData:(NSData *)data completion:(void (^)(UIImage *))completion {
  data = [data copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ completion([self imageWithData:data]); });
}
- (void)imageWithContentsOfFileURL:(NSURL *)url completion:(void (^)(UIImage *))completion {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ completion([self imageWithContentsOfFileURL:url]); });
}
@end
