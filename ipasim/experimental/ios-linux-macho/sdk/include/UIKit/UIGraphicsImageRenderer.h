#ifndef UIGRAPHICSIMAGERENDERER_H
#define UIGRAPHICSIMAGERENDERER_H
#import <UIKit/UIGraphicsRenderer.h>
NS_ASSUME_NONNULL_BEGIN
@class UIGraphicsImageRendererContext, UIImage;
typedef void (^UIGraphicsImageDrawingActions)(UIGraphicsImageRendererContext *rendererContext);
typedef NS_ENUM(NSInteger, UIGraphicsImageRendererFormatRange) {
  UIGraphicsImageRendererFormatRangeUnspecified = -1,
  UIGraphicsImageRendererFormatRangeAutomatic = 0,
  UIGraphicsImageRendererFormatRangeExtended,
  UIGraphicsImageRendererFormatRangeStandard,
} NS_SWIFT_NAME(UIGraphicsImageRendererFormat.Range);

@interface UIGraphicsImageRendererFormat : UIGraphicsRendererFormat
@property(nonatomic) CGFloat scale;
@property(nonatomic) BOOL opaque;
@property(nonatomic) BOOL prefersExtendedRange;
@property(nonatomic) UIGraphicsImageRendererFormatRange preferredRange;
+ (instancetype)formatForTraitCollection:(UITraitCollection *)traitCollection;
@end

@interface UIGraphicsImageRendererContext : UIGraphicsRendererContext
@property(nonatomic, readonly) UIImage *currentImage;
@end

@interface UIGraphicsImageRenderer : UIGraphicsRenderer
- (instancetype)initWithSize:(CGSize)size;
- (instancetype)initWithSize:(CGSize)size format:(UIGraphicsImageRendererFormat *)format;
- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsImageRendererFormat *)format;
- (UIImage *)imageWithActions:(NS_NOESCAPE UIGraphicsImageDrawingActions)actions;
- (NSData *)PNGDataWithActions:(NS_NOESCAPE UIGraphicsImageDrawingActions)actions;
- (NSData *)JPEGDataWithCompressionQuality:(CGFloat)compressionQuality actions:(NS_NOESCAPE UIGraphicsImageDrawingActions)actions;
@end
NS_ASSUME_NONNULL_END
#endif
