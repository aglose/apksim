// UNDOCUMENTED: where the file has its identifier and description. So the identifier is the hash of the data, which is the same each time as documented, the
// description is empty, and the picture is whatever ImageIO reads (a HEIC file is not, and leaves its place empty).
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CommonCrypto/CommonDigest.h>
#import "NSAdaptiveImageGlyph_Private.h"

NSAttributedStringKey const NSAdaptiveImageGlyphAttributeName = @"NSAdaptiveImageGlyph";

@implementation NSAdaptiveImageGlyph {
  UIImage *_image;
  NSMutableDictionary<NSNumber *, NSTextAttachment *> *_sizes;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (UTType *)contentType { return UTTypeHEIC; }
- (instancetype)initWithImageContent:(NSData *)content {
  if ((self = [super init])) {
    _imageContent = [content copy] ?: [NSData data];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(_imageContent.bytes, (CC_LONG)_imageContent.length, hash);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < 16; i++) [hex appendFormat:@"%02x", hash[i]];
    _contentIdentifier = hex, _contentDescription = @"";
    _image = [UIImage imageWithData:_imageContent];
    _sizes = [NSMutableDictionary dictionary];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithImageContent:[c decodeObjectOfClass:[NSData class] forKey:@"content"]]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_imageContent forKey:@"content"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return self == o || ([o isKindOfClass:[NSAdaptiveImageGlyph class]] && [((NSAdaptiveImageGlyph *)o).imageContent isEqual:_imageContent]); }
- (NSUInteger)hash { return _contentIdentifier.hash; }
// From the lowest to the highest place of the font's letters, and as wide as the picture then is.
- (NSTextAttachment *)_apxAttachmentFor:(UIFont *)font {
  font = font ?: [UIFont systemFontOfSize:12];
  double high = font.ascender - font.descender;
  NSNumber *key = @(font.ascender * 10000 + high);
  @synchronized (_sizes) {
    NSTextAttachment *a = _sizes[key];
    if (a) return a;
    a = [[NSTextAttachment alloc] init];
    a.image = _image;
    CGSize s = _image.size;
    a.bounds = CGRectMake(0, font.descender, s.height > 0 ? fmin(high * 4, high * s.width / s.height) : high, high);
    if (_sizes.count > 32) [_sizes removeAllObjects];
    return _sizes[key] = a;
  }
}
@end
@implementation NSAttributedString (NSAttributedStringAdaptiveImageGlyphConveniences)
+ (instancetype)attributedStringWithAdaptiveImageGlyph:(NSAdaptiveImageGlyph *)glyph attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes {
  NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:attributes ?: @{}];
  all[NSAdaptiveImageGlyphAttributeName] = glyph;
  return [[self alloc] initWithString:@"\uFFFC" attributes:all];
}
@end
