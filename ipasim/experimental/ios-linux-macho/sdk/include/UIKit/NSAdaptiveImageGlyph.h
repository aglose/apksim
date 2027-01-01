#ifndef APX_NSADAPTIVEIMAGEGLYPH_H
#define APX_NSADAPTIVEIMAGEGLYPH_H
#import <UIKit/NSAttributedString.h>
NS_ASSUME_NONNULL_BEGIN
@class UTType;
// An image that stands in text like an emoji and is as large as the letters. There is no keyboard here that makes one: they come from data that an app has.
@interface NSAdaptiveImageGlyph : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithImageContent:(NSData *)imageContent NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (readonly) NSData *imageContent;
@property (readonly) NSString *contentIdentifier;
@property (copy, readonly) NSString *contentDescription;
@property (class, readonly) UTType *contentType;
@end
UIKIT_EXTERN NSAttributedStringKey const NSAdaptiveImageGlyphAttributeName NS_SWIFT_NAME(adaptiveImageGlyph);
@interface NSAttributedString (NSAttributedStringAdaptiveImageGlyphConveniences)
+ (instancetype)attributedStringWithAdaptiveImageGlyph:(NSAdaptiveImageGlyph *)adaptiveImageGlyph attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes;
@end
NS_ASSUME_NONNULL_END
#endif
