#ifndef UIIMAGE_H
#define UIIMAGE_H
#import <CoreGraphics/CoreGraphics.h>
#import <CoreImage/CoreImage.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIFont.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/UIImageConfiguration.h>
NS_ASSUME_NONNULL_BEGIN
@class UIGraphicsImageRendererFormat, UIImageAsset, UITraitCollection;

typedef NS_ENUM(NSInteger, UIImageOrientation) {
  UIImageOrientationUp,
  UIImageOrientationDown,
  UIImageOrientationLeft,
  UIImageOrientationRight,
  UIImageOrientationUpMirrored,
  UIImageOrientationDownMirrored,
  UIImageOrientationLeftMirrored,
  UIImageOrientationRightMirrored,
} NS_SWIFT_NAME(UIImage.Orientation);
typedef NS_ENUM(NSInteger, UIImageResizingMode) { UIImageResizingModeTile = 0, UIImageResizingModeStretch = 1 }
    NS_SWIFT_NAME(UIImage.ResizingMode);
typedef NS_ENUM(NSInteger, UIImageRenderingMode) {
  UIImageRenderingModeAutomatic,
  UIImageRenderingModeAlwaysOriginal,
  UIImageRenderingModeAlwaysTemplate,
} NS_SWIFT_NAME(UIImage.RenderingMode);

@interface UIImage : NSObject <NSSecureCoding>
+ (nullable UIImage *)systemImageNamed:(NSString *)name NS_SWIFT_NAME(init(systemName:));
+ (nullable UIImage *)systemImageNamed:(NSString *)name withConfiguration:(nullable UIImageConfiguration *)configuration
    NS_SWIFT_NAME(init(systemName:withConfiguration:));
+ (nullable UIImage *)systemImageNamed:(NSString *)name variableValue:(double)value withConfiguration:(nullable UIImageConfiguration *)configuration NS_REFINED_FOR_SWIFT;
// `value` below 0: all of it. `how`: see ApxLitHides in UIImage_Private.h.
+ (nullable UIImage *)_apxSystemImageNamed:(NSString *)name variableValue:(double)value how:(NSInteger)how withConfiguration:(nullable UIImageConfiguration *)configuration
    NS_SWIFT_NAME(init(_apxSystemName:variableValue:how:configuration:));
- (nullable NSArray<UIImage *> *)_apxFramesOfLayers:(NSInteger)how;
+ (nullable UIImage *)systemImageNamed:(NSString *)name compatibleWithTraitCollection:(nullable UITraitCollection *)traitCollection NS_SWIFT_NAME(init(systemName:compatibleWith:));
+ (nullable UIImage *)imageNamed:(NSString *)name;
+ (nullable UIImage *)imageNamed:(NSString *)name
                 inBundle:(nullable NSBundle *)bundle
        withConfiguration:(nullable UIImageConfiguration *)configuration;
+ (nullable UIImage *)imageNamed:(NSString *)name
                         inBundle:(nullable NSBundle *)bundle
    compatibleWithTraitCollection:(nullable UITraitCollection *)traitCollection;
+ (nullable UIImage *)imageWithContentsOfFile:(NSString *)path;
+ (nullable UIImage *)imageWithData:(NSData *)data;
+ (nullable UIImage *)imageWithData:(NSData *)data scale:(CGFloat)scale;
+ (UIImage *)imageWithCGImage:(CGImageRef)cgImage;
+ (UIImage *)imageWithCGImage:(CGImageRef)cgImage scale:(CGFloat)scale orientation:(UIImageOrientation)orientation;
+ (UIImage *)imageWithCIImage:(CIImage *)ciImage;
+ (UIImage *)imageWithCIImage:(CIImage *)ciImage scale:(CGFloat)scale orientation:(UIImageOrientation)orientation;
+ (nullable UIImage *)animatedImageNamed:(NSString *)name duration:(NSTimeInterval)duration;
+ (nullable UIImage *)animatedResizableImageNamed:(NSString *)name
                               capInsets:(UIEdgeInsets)capInsets
                                duration:(NSTimeInterval)duration;
+ (nullable UIImage *)animatedImageWithImages:(NSArray<UIImage *> *)images duration:(NSTimeInterval)duration;
- (nullable instancetype)initWithContentsOfFile:(NSString *)path;
- (nullable instancetype)initWithData:(NSData *)data;
- (nullable instancetype)initWithData:(NSData *)data scale:(CGFloat)scale;
- (instancetype)initWithCGImage:(CGImageRef)cgImage;
- (instancetype)initWithCGImage:(CGImageRef)cgImage scale:(CGFloat)scale orientation:(UIImageOrientation)orientation;
- (instancetype)initWithCIImage:(CIImage *)ciImage;
- (instancetype)initWithCIImage:(CIImage *)ciImage scale:(CGFloat)scale orientation:(UIImageOrientation)orientation;
@property(nonatomic, readonly) CGSize size;
@property(nonatomic, readonly, nullable) CIImage *CIImage;  // nil when it was made from anything else
@property(nullable, nonatomic, readonly) CGImageRef CGImage;
- (nullable CGImageRef)CGImage NS_RETURNS_INNER_POINTER CF_RETURNS_NOT_RETAINED;  // ARC keeps the owner alive while it is used
@property(nonatomic, readonly) UIImageOrientation imageOrientation;
@property(nonatomic, readonly) CGFloat scale;
@property(nonatomic, readonly) BOOL isHighDynamicRange;
@property(nonatomic, readonly, getter=isSymbolImage) BOOL symbolImage;
@property(nonatomic, readonly, nullable) NSArray<UIImage *> *images;
@property(nonatomic, readonly) NSTimeInterval duration;
- (void)drawAtPoint:(CGPoint)point;
- (void)drawAtPoint:(CGPoint)point blendMode:(CGBlendMode)blendMode alpha:(CGFloat)alpha;
- (void)drawInRect:(CGRect)rect;
- (void)drawInRect:(CGRect)rect blendMode:(CGBlendMode)blendMode alpha:(CGFloat)alpha;
- (void)drawAsPatternInRect:(CGRect)rect;
- (UIImage *)resizableImageWithCapInsets:(UIEdgeInsets)capInsets;
- (UIImage *)resizableImageWithCapInsets:(UIEdgeInsets)capInsets resizingMode:(UIImageResizingMode)resizingMode;
@property(nonatomic, readonly) UIEdgeInsets capInsets;
@property(nonatomic, readonly) UIImageResizingMode resizingMode;
- (UIImage *)stretchableImageWithLeftCapWidth:(NSInteger)leftCapWidth topCapHeight:(NSInteger)topCapHeight;
@property(nonatomic, readonly) NSInteger leftCapWidth;
@property(nonatomic, readonly) NSInteger topCapHeight;
- (UIImage *)imageWithAlignmentRectInsets:(UIEdgeInsets)alignmentInsets;
@property(nonatomic, readonly) UIEdgeInsets alignmentRectInsets;
- (UIImage *)imageWithRenderingMode:(UIImageRenderingMode)renderingMode;
@property(nonatomic, readonly) UIImageRenderingMode renderingMode;
@property(nonatomic, readonly) UIGraphicsImageRendererFormat *imageRendererFormat;
@property(nonatomic, readonly, copy) UITraitCollection *traitCollection;
@property(nonatomic, readonly, nullable) UIImageAsset *imageAsset;
- (UIImage *)imageFlippedForRightToLeftLayoutDirection;
@property(nonatomic, readonly) BOOL flipsForRightToLeftLayoutDirection;
- (UIImage *)imageWithHorizontallyFlippedOrientation;
@property(nonatomic, readonly) CGFloat baselineOffsetFromBottom;
@property(nonatomic, readonly) BOOL hasBaseline;
- (UIImage *)imageWithBaselineOffsetFromBottom:(CGFloat)baselineOffset;
- (UIImage *)imageWithoutBaseline;
@property(nonatomic, copy, readonly, nullable) UIImageConfiguration *configuration;
@property(nonatomic, copy, readonly, nullable) UIImageSymbolConfiguration *symbolConfiguration;
- (UIImage *)imageWithConfiguration:(UIImageConfiguration *)configuration;
- (nullable UIImage *)imageByApplyingSymbolConfiguration:(UIImageSymbolConfiguration *)configuration;
- (UIImage *)imageWithTintColor:(UIColor *)color;
- (UIImage *)imageWithTintColor:(UIColor *)color renderingMode:(UIImageRenderingMode)renderingMode;
- (nullable UIImage *)imageByPreparingForDisplay;
- (void)prepareForDisplayWithCompletionHandler:(void (^)(UIImage *_Nullable image))completionHandler;
- (nullable UIImage *)imageByPreparingThumbnailOfSize:(CGSize)size;
- (void)prepareThumbnailOfSize:(CGSize)size completionHandler:(void (^)(UIImage *_Nullable image))completionHandler;
@property(class, readonly, strong) UIImage *actionsImage;
@property(class, readonly, strong) UIImage *addImage;
@property(class, readonly, strong) UIImage *removeImage;
@property(class, readonly, strong) UIImage *checkmarkImage;
@property(class, readonly, strong) UIImage *strokedCheckmarkImage;
@end

UIKIT_EXTERN NSData *_Nullable UIImagePNGRepresentation(UIImage *image) NS_SWIFT_NAME(UIImage.pngData(self:));
UIKIT_EXTERN NSData *_Nullable UIImageJPEGRepresentation(UIImage *image, CGFloat compressionQuality)
    NS_SWIFT_NAME(UIImage.jpegData(self:compressionQuality:));
UIKIT_EXTERN void UIImageWriteToSavedPhotosAlbum(UIImage *image, id _Nullable completionTarget, SEL _Nullable completionSelector,
                                                 void *_Nullable contextInfo);
#if __has_include(<CoreImage/CIImage.h>)
NS_ASSUME_NONNULL_END
#import <CoreImage/CIImage.h>
#import <CoreImage/CIColor.h>
NS_ASSUME_NONNULL_BEGIN
@interface CIImage (UIKitAdditions)
- (nullable instancetype)initWithImage:(UIImage *)image;
- (nullable instancetype)initWithImage:(UIImage *)image options:(nullable NSDictionary<CIImageOption, id> *)options;
@end
#endif
@interface UIImage (NSItemProvider) <NSItemProviderReading, NSItemProviderWriting>
@end
NS_ASSUME_NONNULL_END
#endif
