#ifndef APX_CIKERNEL_H
#define APX_CIKERNEL_H
#import <CoreImage/CIImage.h>
NS_ASSUME_NONNULL_BEGIN
@class CIFilterShape;
typedef CGRect (^CIKernelROICallback)(int index, CGRect destRect);
// A program of the Core Image Kernel Language. Those of a Metal library do not run here.
@interface CIKernel : NSObject
+ (nullable NSArray<CIKernel *> *)kernelsWithString:(NSString *)string;
+ (nullable instancetype)kernelWithString:(NSString *)string;
+ (nullable instancetype)kernelWithFunctionName:(NSString *)name fromMetalLibraryData:(NSData *)data error:(NSError **)error;
+ (nullable instancetype)kernelWithFunctionName:(NSString *)name fromMetalLibraryData:(NSData *)data outputPixelFormat:(CIFormat)format error:(NSError **)error;
+ (NSArray<NSString *> *)kernelNamesFromMetalLibraryData:(NSData *)data;
+ (nullable NSArray<CIKernel *> *)kernelsWithMetalString:(NSString *)source error:(NSError **)error;
@property (atomic, readonly) NSString *name;
- (void)setROISelector:(SEL)method;
- (nullable CIImage *)applyWithExtent:(CGRect)extent roiCallback:(CIKernelROICallback)callback arguments:(nullable NSArray<id> *)args;
@end
@interface CIColorKernel : CIKernel
+ (nullable instancetype)kernelWithString:(NSString *)string;
- (nullable CIImage *)applyWithExtent:(CGRect)extent arguments:(nullable NSArray<id> *)args;
@end
@interface CIWarpKernel : CIKernel
+ (nullable instancetype)kernelWithString:(NSString *)string;
- (nullable CIImage *)applyWithExtent:(CGRect)extent roiCallback:(CIKernelROICallback)callback inputImage:(CIImage *)image arguments:(nullable NSArray<id> *)args;
@end
@interface CIBlendKernel : CIColorKernel
+ (nullable instancetype)kernelWithString:(NSString *)string;
- (nullable CIImage *)applyWithForeground:(CIImage *)foreground background:(CIImage *)background;
- (nullable CIImage *)applyWithForeground:(CIImage *)foreground background:(CIImage *)background colorSpace:(CGColorSpaceRef)colorSpace;
@end
@interface CIBlendKernel (BuiltIn)
@property (class, strong, readonly) CIBlendKernel *componentAdd;
@property (class, strong, readonly) CIBlendKernel *componentMultiply;
@property (class, strong, readonly) CIBlendKernel *componentMin;
@property (class, strong, readonly) CIBlendKernel *componentMax;
@property (class, strong, readonly) CIBlendKernel *clear;
@property (class, strong, readonly) CIBlendKernel *source;
@property (class, strong, readonly) CIBlendKernel *destination;
@property (class, strong, readonly) CIBlendKernel *sourceOver;
@property (class, strong, readonly) CIBlendKernel *destinationOver;
@property (class, strong, readonly) CIBlendKernel *sourceIn;
@property (class, strong, readonly) CIBlendKernel *destinationIn;
@property (class, strong, readonly) CIBlendKernel *sourceOut;
@property (class, strong, readonly) CIBlendKernel *destinationOut;
@property (class, strong, readonly) CIBlendKernel *sourceAtop;
@property (class, strong, readonly) CIBlendKernel *destinationAtop;
@property (class, strong, readonly) CIBlendKernel *exclusiveOr;
@property (class, strong, readonly) CIBlendKernel *multiply;
@property (class, strong, readonly) CIBlendKernel *screen;
@property (class, strong, readonly) CIBlendKernel *overlay;
@property (class, strong, readonly) CIBlendKernel *darken;
@property (class, strong, readonly) CIBlendKernel *lighten;
@property (class, strong, readonly) CIBlendKernel *colorDodge;
@property (class, strong, readonly) CIBlendKernel *colorBurn;
@property (class, strong, readonly) CIBlendKernel *hardLight;
@property (class, strong, readonly) CIBlendKernel *softLight;
@property (class, strong, readonly) CIBlendKernel *difference;
@property (class, strong, readonly) CIBlendKernel *exclusion;
@property (class, strong, readonly) CIBlendKernel *hue;
@property (class, strong, readonly) CIBlendKernel *saturation;
@property (class, strong, readonly) CIBlendKernel *color;
@property (class, strong, readonly) CIBlendKernel *luminosity;
@property (class, strong, readonly) CIBlendKernel *subtract;
@property (class, strong, readonly) CIBlendKernel *divide;
@property (class, strong, readonly) CIBlendKernel *linearBurn;
@property (class, strong, readonly) CIBlendKernel *linearDodge;
@property (class, strong, readonly) CIBlendKernel *vividLight;
@property (class, strong, readonly) CIBlendKernel *linearLight;
@property (class, strong, readonly) CIBlendKernel *pinLight;
@property (class, strong, readonly) CIBlendKernel *hardMix;
@property (class, strong, readonly) CIBlendKernel *darkerColor;
@property (class, strong, readonly) CIBlendKernel *lighterColor;
@end
typedef NSString *CISamplerOption NS_TYPED_ENUM;
FOUNDATION_EXPORT CISamplerOption const kCISamplerAffineMatrix, kCISamplerWrapMode, kCISamplerFilterMode, kCISamplerColorSpace;
FOUNDATION_EXPORT NSString *const kCISamplerWrapBlack, *const kCISamplerWrapClamp, *const kCISamplerFilterNearest, *const kCISamplerFilterLinear;
// How a kernel reads an image between its pixels and beyond its edges.
@interface CISampler : NSObject <NSCopying>
+ (instancetype)samplerWithImage:(CIImage *)im;
+ (instancetype)samplerWithImage:(CIImage *)im keysAndValues:(nullable id)key0, ... NS_REQUIRES_NIL_TERMINATION;
+ (instancetype)samplerWithImage:(CIImage *)im options:(nullable NSDictionary *)dict;
- (instancetype)initWithImage:(CIImage *)im;
- (instancetype)initWithImage:(CIImage *)im keysAndValues:(nullable id)key0, ...;
- (instancetype)initWithImage:(CIImage *)im options:(nullable NSDictionary *)dict;
@property (readonly) CIFilterShape *definition;
@property (readonly) CGRect extent;
@end
// A rectangle, which is all that a shape can be here: a union has the one around both.
@interface CIFilterShape : NSObject <NSCopying>
+ (instancetype)shapeWithRect:(CGRect)r;
- (instancetype)initWithRect:(CGRect)r;
- (CIFilterShape *)transformBy:(CGAffineTransform)m interior:(BOOL)flag;
- (CIFilterShape *)insetByX:(int)dx Y:(int)dy;
- (CIFilterShape *)unionWith:(CIFilterShape *)s2;
- (CIFilterShape *)unionWithRect:(CGRect)r;
- (CIFilterShape *)intersectWith:(CIFilterShape *)s2;
- (CIFilterShape *)intersectWithRect:(CGRect)r;
@property (readonly) CGRect extent;
@end
NS_ASSUME_NONNULL_END
#endif
