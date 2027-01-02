#ifndef APX_CIIMAGE_H
#define APX_CIIMAGE_H
#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/CGImageProperties.h>
#import <IOSurface/IOSurfaceRef.h>
@class CIColor, CIFilter;
@protocol MTLTexture;
NS_ASSUME_NONNULL_BEGIN
typedef int CIFormat NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT CIFormat kCIFormatARGB8, kCIFormatBGRA8, kCIFormatRGBA8, kCIFormatABGR8, kCIFormatRGBX8, kCIFormatA8, kCIFormatA16, kCIFormatAh,
    kCIFormatAf, kCIFormatR8, kCIFormatR16, kCIFormatRh, kCIFormatRf, kCIFormatRG8, kCIFormatRG16, kCIFormatRGh, kCIFormatRGf, kCIFormatL8, kCIFormatL16,
    kCIFormatLh, kCIFormatLf, kCIFormatLA8, kCIFormatLA16, kCIFormatLAh, kCIFormatLAf, kCIFormatRGBA16, kCIFormatRGBAh, kCIFormatRGBAf, kCIFormatRGBX16,
    kCIFormatRGBXh, kCIFormatRGBXf;
typedef NSString *CIImageOption NS_TYPED_ENUM;
FOUNDATION_EXPORT CIImageOption const kCIImageColorSpace, kCIImageProperties, kCIImageApplyOrientationProperty;

// A recipe: nothing is computed before a CIContext draws it. The y axis goes up.
@interface CIImage : NSObject <NSSecureCoding, NSCopying>
+ (CIImage *)imageWithCGImage:(CGImageRef)image;
+ (CIImage *)imageWithCGImage:(CGImageRef)image options:(nullable NSDictionary<CIImageOption, id> *)options;
+ (nullable CIImage *)imageWithData:(NSData *)data;
+ (nullable CIImage *)imageWithData:(NSData *)data options:(nullable NSDictionary<CIImageOption, id> *)options;
+ (nullable CIImage *)imageWithContentsOfURL:(NSURL *)url;
+ (nullable CIImage *)imageWithContentsOfURL:(NSURL *)url options:(nullable NSDictionary<CIImageOption, id> *)options;
+ (CIImage *)imageWithColor:(CIColor *)color;
+ (CIImage *)emptyImage;
- (instancetype)initWithCGImage:(CGImageRef)image;
- (instancetype)initWithCGImage:(CGImageRef)image options:(nullable NSDictionary<CIImageOption, id> *)options;
- (nullable instancetype)initWithData:(NSData *)data;
- (nullable instancetype)initWithData:(NSData *)data options:(nullable NSDictionary<CIImageOption, id> *)options;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url options:(nullable NSDictionary<CIImageOption, id> *)options;
- (instancetype)initWithColor:(CIColor *)color;
- (CIImage *)imageByApplyingTransform:(CGAffineTransform)matrix NS_SWIFT_NAME(transformed(by:));
- (CIImage *)imageByApplyingOrientation:(int)orientation NS_SWIFT_NAME(oriented(forExifOrientation:));
- (CIImage *)imageByApplyingCGOrientation:(CGImagePropertyOrientation)orientation NS_SWIFT_NAME(oriented(_:));
- (CGAffineTransform)imageTransformForOrientation:(int)orientation NS_SWIFT_NAME(orientationTransform(forExifOrientation:));
- (CIImage *)imageByCompositingOverImage:(CIImage *)destination NS_SWIFT_NAME(composited(over:));
- (CIImage *)imageByCroppingToRect:(CGRect)rect NS_SWIFT_NAME(cropped(to:));
- (CIImage *)imageByClampingToExtent NS_SWIFT_NAME(clampedToExtent());
- (CIImage *)imageByClampingToRect:(CGRect)rect NS_SWIFT_NAME(clamped(to:));
- (CIImage *)imageByApplyingFilter:(NSString *)name withInputParameters:(nullable NSDictionary<NSString *, id> *)parameters
    NS_SWIFT_NAME(applyingFilter(_:parameters:));
- (CIImage *)imageByApplyingFilter:(NSString *)name NS_SWIFT_NAME(applyingFilter(_:));
- (CIImage *)imageByApplyingGaussianBlurWithSigma:(double)sigma NS_SWIFT_NAME(applyingGaussianBlur(sigma:));
- (CIImage *)imageBySettingAlphaOneInExtent:(CGRect)extent NS_SWIFT_NAME(settingAlphaOne(in:));
@property (nonatomic, readonly) CGRect extent;
@property (atomic, readonly) NSDictionary<NSString *, id> *properties;
@property (atomic, readonly, nullable) NSURL *url;
@property (nonatomic, readonly, nullable) CGColorSpaceRef colorSpace;
@property (nonatomic, readonly, nullable) CGImageRef CGImage;
+ (CIImage *)imageWithBitmapData:(NSData *)data bytesPerRow:(size_t)bytesPerRow size:(CGSize)size format:(CIFormat)format colorSpace:(nullable CGColorSpaceRef)colorSpace;
- (instancetype)initWithBitmapData:(NSData *)data bytesPerRow:(size_t)bytesPerRow size:(CGSize)size format:(CIFormat)format colorSpace:(nullable CGColorSpaceRef)colorSpace;
+ (nullable CIImage *)imageWithMTLTexture:(id<MTLTexture>)texture options:(nullable NSDictionary<CIImageOption, id> *)options;
- (nullable instancetype)initWithMTLTexture:(id<MTLTexture>)texture options:(nullable NSDictionary<CIImageOption, id> *)options;
+ (CIImage *)imageWithIOSurface:(IOSurfaceRef)surface;
- (instancetype)initWithIOSurface:(IOSurfaceRef)surface;
@end
@interface CIImage (ApxPixelBuffer)
+ (CIImage *)imageWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer;  // the pixels as they are now
+ (CIImage *)imageWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer options:(nullable NSDictionary<CIImageOption, id> *)options;
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer;
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer options:(nullable NSDictionary<CIImageOption, id> *)options;
@end
NS_ASSUME_NONNULL_END
#endif
