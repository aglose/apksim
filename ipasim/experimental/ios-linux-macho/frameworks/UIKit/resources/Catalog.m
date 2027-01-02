// Images, colours and data from compiled asset catalogs, one catalog per bundle.
#import "Resources_Private.h"
#import "ApxCar.h"
#import "../gfx/UIImage_Private.h"
#import "apx.h"
#import <objc/runtime.h>
#include <stdlib.h>

@interface ApxCatalog : NSObject {
 @package
  NSData *_bytes;
  ApxCar *_car;
  NSMutableDictionary<NSString *, id> *_images;  // by name and what the traits can change; NSNull: no such image
  NSArray<NSString *> *_languages;
  const char **_languageNames;
}
@end
// Where an image came from, kept with it so that it can follow the traits.
@interface ApxCatalogSource : NSObject {
 @package
  ApxCatalog *_catalog;
  NSString *_name;
  uint32_t _rendition;
}
@end
@implementation ApxCatalogSource
@end
static char kSource;

@implementation ApxCatalog
- (void)dealloc {
  if (_car) apx_car_close(_car);
  free(_languageNames);
}
+ (ApxCatalog *)catalogOfBundle:(NSBundle *)bundle {
  static NSMutableDictionary<NSString *, id> *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSMutableDictionary dictionary]; });
  NSString *folder = (bundle ?: [NSBundle mainBundle]).resourcePath;
  if (!folder) return nil;
  @synchronized(all) {
    id known = all[folder];
    if (known) return known == [NSNull null] ? nil : known;
    ApxCatalog *c = nil;
    NSString *path = [folder stringByAppendingPathComponent:@"Assets.car"];
    NSData *bytes = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    if (bytes) {
      apx_count(APX_COUNT_catalogs);
      ApxCar *car = apx_car_open(bytes.bytes, bytes.length);
      if (car) {
        c = [[ApxCatalog alloc] init];
        c->_bytes = bytes;
        c->_car = car;
        c->_images = [NSMutableDictionary dictionary];
        c->_languages = [(bundle ?: [NSBundle mainBundle]).preferredLocalizations copy];
        c->_languageNames = calloc(c->_languages.count + 1, sizeof(char *));
        for (NSUInteger i = 0; i < c->_languages.count; i++) c->_languageNames[i] = c->_languages[i].UTF8String;
        [[NSNotificationCenter defaultCenter] addObserver:c
                                                 selector:@selector(_apxForget)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
      } else {
        apx_gap([NSString stringWithFormat:@"Assets.car: %@ is not a catalog this reader knows", path].UTF8String);
      }
    }
    all[folder] = c ?: [NSNull null];
    return c;
  }
}
// Images in use stay with who uses them.
- (void)_apxForget {
  @synchronized(self) {
    [_images removeAllObjects];
  }
}
- (ApxCarTraits)traits:(UITraitCollection *)t {
  UITraitCollection *screen = [UIScreen mainScreen].traitCollection;
  if (!t) t = [UITraitCollection currentTraitCollection] ?: screen;
  double scale = t.displayScale > 0 ? t.displayScale : [UIScreen mainScreen].scale;
  UIUserInterfaceIdiom idiom = t.userInterfaceIdiom >= 0 ? t.userInterfaceIdiom : screen.userInterfaceIdiom;
  UIUserInterfaceStyle style = t.userInterfaceStyle ?: screen.userInterfaceStyle;
  return (ApxCarTraits){
    .scale = (int)scale,
    .idiom = idiom == UIUserInterfaceIdiomPad ? 2 : 1,
    .dark = style == UIUserInterfaceStyleDark,
    .high_contrast = t.accessibilityContrast == UIAccessibilityContrastHigh,
    .width_class = (int)(t.horizontalSizeClass ?: screen.horizontalSizeClass),
    .height_class = (int)(t.verticalSizeClass ?: screen.verticalSizeClass),
    .right_to_left = t.layoutDirection == UITraitEnvironmentLayoutDirectionRightToLeft,
    .languages = _languageNames,
  };
}
- (BOOL)find:(NSString *)name want:(ApxCarWant)want traits:(const ApxCarTraits *)traits asset:(ApxCarAsset *)asset {
  const char *s = name.UTF8String;
  return s && apx_car_find(_car, s, want, traits, asset);
}

static void free_pixels(void *info, const void *data, size_t size) { free((void *)data); }

- (UIImage *)decode:(const ApxCarAsset *)a name:(NSString *)name {
  UIImage *image = nil;
  const char *why = NULL;
  double scale = a->scale > 0 ? a->scale : 1;
  if (a->kind == APX_CAR_BITMAP) {
    apx_count(APX_COUNT_pictures);
    uint8_t *pixels = apx_car_pixels(_car, a, &why);
    if (pixels) {
      size_t row = (size_t)a->width * 4;
      CGDataProviderRef p = CGDataProviderCreateWithData(NULL, pixels, row * a->height, free_pixels);
      CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
      CGImageRef cg = CGImageCreate(a->width, a->height, 8, 32, row, space,
                                    kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little, p, NULL,
                                    true, kCGRenderingIntentDefault);
      CGColorSpaceRelease(space);
      CGDataProviderRelease(p);
      if (cg) image = [UIImage imageWithCGImage:cg scale:scale orientation:UIImageOrientationUp];
      CGImageRelease(cg);
    }
  } else if (a->kind == APX_CAR_ENCODED) {
    size_t size;
    void *owned;
    const uint8_t *bytes = apx_car_data(_car, a, &size, &owned);
    if (bytes) image = [UIImage imageWithData:[NSData dataWithBytes:bytes length:size] scale:scale];
    free(owned);
    why = "a picture file that cannot be decoded";
  } else {
    why = "vector data without bitmaps";
  }
  if (!image) {
    apx_gap([NSString stringWithFormat:@"Assets.car: image \"%@\" (%.4s, file %s): %s", name, a->format, a->file,
                                       why ?: "cannot be decoded"].UTF8String);
    return nil;
  }
  if (a->resizable) {
    UIEdgeInsets caps =
        UIEdgeInsetsMake(a->cap_top / scale, a->cap_left / scale, a->cap_bottom / scale, a->cap_right / scale);
    image = [image resizableImageWithCapInsets:caps
                                  resizingMode:a->tile ? UIImageResizingModeTile : UIImageResizingModeStretch];
  }
  if (a->align_top || a->align_left || a->align_bottom || a->align_right) {
    image = [image imageWithAlignmentRectInsets:UIEdgeInsetsMake(a->align_top / scale, a->align_left / scale,
                                                                 a->align_bottom / scale, a->align_right / scale)];
  }
  if (a->rendering_mode < 2) {
    image = [image imageWithRenderingMode:a->rendering_mode ? UIImageRenderingModeAlwaysTemplate
                                                            : UIImageRenderingModeAlwaysOriginal];
  }
  return image;
}
- (UIImage *)image:(NSString *)name traits:(UITraitCollection *)t {
  ApxCarTraits traits = [self traits:t];
  NSString *key =
      [NSString stringWithFormat:@"%@/%d%d%d%d%d%d%d", name, traits.scale, traits.idiom, traits.dark,
                                 traits.high_contrast, traits.width_class, traits.height_class, traits.right_to_left];
  @synchronized(self) {
    id known = _images[key];
    if (known) return known == [NSNull null] ? nil : known;
    ApxCarAsset asset;
    UIImage *image = nil;
    if ([self find:name want:APX_CAR_WANT_IMAGE traits:&traits asset:&asset]) {
      // Traits that lead to the same rendition give the same object.
      NSString *same = [NSString stringWithFormat:@"%@#%u", name, asset.rendition];
      image = _images[same];
      if (!image && (image = [self decode:&asset name:name])) {
        ApxCatalogSource *source = [[ApxCatalogSource alloc] init];
        source->_catalog = self;
        source->_name = [name copy];
        source->_rendition = asset.rendition;
        objc_setAssociatedObject(image, &kSource, source, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        image._apxShared = YES;
        _images[same] = image;
      }
    }
    _images[key] = image ?: [NSNull null];
    return image;
  }
}
- (UIColor *)color:(NSString *)name traits:(const ApxCarTraits *)traits rendition:(uint32_t *)rendition {
  ApxCarAsset asset;
  ApxCarColor c;
  if (![self find:name want:APX_CAR_WANT_COLOR traits:traits asset:&asset] || !apx_car_color(_car, &asset, &c))
    return nil;
  *rendition = asset.rendition;
  if (c.system_name[0]) {
    SEL getter = NSSelectorFromString([NSString stringWithUTF8String:c.system_name]);
    if ([UIColor respondsToSelector:getter])
      return ((UIColor * (*)(id, SEL))[UIColor methodForSelector:getter])([UIColor class], getter);
    apx_gap(
        [NSString stringWithFormat:@"Assets.car: colour \"%@\" is the system's %s", name, c.system_name].UTF8String);
  }
  const double *v = c.components;
  if (c.count == 2) return [UIColor colorWithWhite:v[0] alpha:v[1]];
  if (c.count != 4) return nil;
  if (c.space == 3) return [UIColor colorWithDisplayP3Red:v[0] green:v[1] blue:v[2] alpha:v[3]];
  if (c.space == 5) {
    double s[3];
    for (int i = 0; i < 3; i++) s[i] = v[i] <= 0.0031308 ? 12.92 * v[i] : 1.055 * pow(v[i], 1 / 2.4) - 0.055;
    return [UIColor colorWithRed:s[0] green:s[1] blue:s[2] alpha:v[3]];
  }
  return [UIColor colorWithRed:v[0] green:v[1] blue:v[2] alpha:v[3]];
}
@end

// "a.png" also finds the asset "a".
static NSString *without_extension(NSString *name) {
  NSString *type = name.pathExtension.lowercaseString;
  return [type isEqualToString:@"png"] || [type isEqualToString:@"jpg"] || [type isEqualToString:@"jpeg"]
             ? name.stringByDeletingPathExtension : nil;
}
UIImage *apx_catalog_image(NSString *name, NSBundle *bundle, UITraitCollection *traits) {
  ApxCatalog *c = [ApxCatalog catalogOfBundle:bundle];
  if (!c || !name.length) return nil;
  UIImage *image = [c image:name traits:traits];
  NSString *shorter = image ? nil : without_extension(name);
  return shorter ? [c image:shorter traits:traits] : image;
}
BOOL apx_image_has_variants(UIImage *image) { return objc_getAssociatedObject(image, &kSource) != nil; }
UIImage *apx_catalog_copy(UIImage *image) {
  UIImage *copy = [image _apxTwin];
  objc_setAssociatedObject(copy, &kSource, objc_getAssociatedObject(image, &kSource), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return copy;
}
UIImage *apx_image_for_traits(UIImage *image, UITraitCollection *traits) {
  UIImage *other = [image._apxAsset _apxImageFor:traits];  // what the app registered counts before the catalog
  ApxCatalogSource *source = image && !other ? objc_getAssociatedObject(image, &kSource) : nil;
  if (source) other = [source->_catalog image:source->_name traits:traits];
  if (!other || other == image) return image;
  ApxCatalogSource *now = objc_getAssociatedObject(other, &kSource);
  if (now && source && now->_rendition == source->_rendition) return image;
  // What the app changed on the image stays changed.
  UIImage *plain = other;
  if (image.renderingMode != plain.renderingMode) other = [other imageWithRenderingMode:image.renderingMode];
  if (!UIEdgeInsetsEqualToEdgeInsets(image.capInsets, plain.capInsets) || image.resizingMode != plain.resizingMode)
    other = [other resizableImageWithCapInsets:image.capInsets resizingMode:image.resizingMode];
  if (other != plain && now) objc_setAssociatedObject(other, &kSource, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return other;
}

UIColor *apx_catalog_color(NSString *name, NSBundle *bundle, UITraitCollection *t) {
  ApxCatalog *c = [ApxCatalog catalogOfBundle:bundle];
  if (!c || !name.length) return nil;
  ApxCarTraits traits = [c traits:t];
  uint32_t found[4];
  UIColor *colors[4];
  @synchronized(c) {
    // One colour for each look: light, dark, and both with more contrast.
    for (int i = 0; i < 4; i++) {
      traits.dark = i & 1;
      traits.high_contrast = i >> 1;
      colors[i] = [c color:name traits:&traits rendition:&found[i]];
      if (!colors[i]) return nil;
    }
  }
  if (found[1] == found[0] && found[2] == found[0] && found[3] == found[0]) return colors[0];
  NSArray<UIColor *> *all = [NSArray arrayWithObjects:colors count:4];
  return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *now) {
    return all[(now.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0) +
               (now.accessibilityContrast == UIAccessibilityContrastHigh ? 2 : 0)];
  }];
}

@implementation NSDataAsset
- (instancetype)init { return [self initWithName:nil bundle:nil]; }
- (instancetype)initWithName:(NSDataAssetName)name { return [self initWithName:name bundle:[NSBundle mainBundle]]; }
- (instancetype)initWithName:(NSDataAssetName)name bundle:(NSBundle *)bundle {
  if (!(self = [super init])) return nil;
  ApxCatalog *c = [ApxCatalog catalogOfBundle:bundle];
  ApxCarAsset asset;
  if (!c || !name.length) return nil;
  ApxCarTraits traits = [c traits:nil];
  if (![c find:name want:APX_CAR_WANT_DATA traits:&traits asset:&asset]) return nil;
  size_t size;
  void *owned;
  const uint8_t *bytes = apx_car_data(c->_car, &asset, &size, &owned);
  if (!bytes) {
    apx_gap([NSString stringWithFormat:@"-[NSDataAsset initWithName:]: \"%@\" cannot be decoded", name].UTF8String);
    return nil;
  }
  _name = [name copy];
  _data = owned ? [NSData dataWithBytesNoCopy:owned length:size freeWhenDone:YES]
                : [NSData dataWithBytes:bytes length:size];
  _typeIdentifier = asset.uti[0] ? [NSString stringWithUTF8String:asset.uti] : @"public.data";
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
