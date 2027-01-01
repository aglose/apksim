#ifndef APX_CICONTEXT_H
#define APX_CICONTEXT_H
#import <CoreImage/CIImage.h>
@protocol MTLDevice, MTLCommandQueue, MTLCommandBuffer, MTLTexture;
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CIContextOption NS_TYPED_ENUM;
typedef NSString *CIImageRepresentationOption NS_TYPED_ENUM;
FOUNDATION_EXPORT CIContextOption const kCIContextOutputColorSpace, kCIContextWorkingColorSpace, kCIContextWorkingFormat,
    kCIContextHighQualityDownsample, kCIContextCacheIntermediates, kCIContextUseSoftwareRenderer, kCIContextPriorityRequestLow, kCIContextName;
@interface CIContext : NSObject
+ (CIContext *)context;
+ (CIContext *)contextWithOptions:(nullable NSDictionary<CIContextOption, id> *)options;
+ (CIContext *)contextWithCGContext:(CGContextRef)context options:(nullable NSDictionary<CIContextOption, id> *)options;
+ (CIContext *)contextWithMTLDevice:(id<MTLDevice>)device;
+ (CIContext *)contextWithMTLDevice:(id<MTLDevice>)device options:(nullable NSDictionary<CIContextOption, id> *)options;
+ (CIContext *)contextWithMTLCommandQueue:(id<MTLCommandQueue>)commandQueue;
+ (CIContext *)contextWithMTLCommandQueue:(id<MTLCommandQueue>)commandQueue options:(nullable NSDictionary<CIContextOption, id> *)options;
- (void)render:(CIImage *)image toMTLTexture:(id<MTLTexture>)texture commandBuffer:(nullable id<MTLCommandBuffer>)commandBuffer bounds:(CGRect)bounds
    colorSpace:(CGColorSpaceRef)colorSpace;
- (void)render:(CIImage *)image toIOSurface:(IOSurfaceRef)surface bounds:(CGRect)bounds colorSpace:(nullable CGColorSpaceRef)colorSpace;
- (instancetype)init;
- (instancetype)initWithOptions:(nullable NSDictionary<CIContextOption, id> *)options;
@property (nullable, nonatomic, readonly) CGColorSpaceRef workingColorSpace;
@property (nonatomic, readonly) CIFormat workingFormat;
- (void)drawImage:(CIImage *)image inRect:(CGRect)inRect fromRect:(CGRect)fromRect;
- (void)render:(CIImage *)image toBitmap:(void *)data rowBytes:(ptrdiff_t)rowBytes bounds:(CGRect)bounds format:(CIFormat)format
    colorSpace:(nullable CGColorSpaceRef)colorSpace;
- (void)drawImage:(CIImage *)image atPoint:(CGPoint)atPoint fromRect:(CGRect)fromRect;
- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer;
- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer bounds:(CGRect)bounds colorSpace:(nullable CGColorSpaceRef)colorSpace;
- (nullable CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)fromRect CF_RETURNS_RETAINED;
- (nullable CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)fromRect format:(CIFormat)format
                          colorSpace:(nullable CGColorSpaceRef)colorSpace CF_RETURNS_RETAINED;
- (nullable CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)fromRect format:(CIFormat)format
                          colorSpace:(nullable CGColorSpaceRef)colorSpace deferred:(BOOL)deferred CF_RETURNS_RETAINED;
- (nullable NSData *)TIFFRepresentationOfImage:(CIImage *)image format:(CIFormat)format colorSpace:(CGColorSpaceRef)colorSpace
                                       options:(NSDictionary<CIImageRepresentationOption, id> *)options;
- (nullable NSData *)PNGRepresentationOfImage:(CIImage *)image format:(CIFormat)format colorSpace:(CGColorSpaceRef)colorSpace
                                      options:(NSDictionary<CIImageRepresentationOption, id> *)options;
- (nullable NSData *)JPEGRepresentationOfImage:(CIImage *)image colorSpace:(CGColorSpaceRef)colorSpace
                                       options:(NSDictionary<CIImageRepresentationOption, id> *)options;
- (BOOL)writeTIFFRepresentationOfImage:(CIImage *)image toURL:(NSURL *)url format:(CIFormat)format colorSpace:(CGColorSpaceRef)colorSpace
                               options:(NSDictionary<CIImageRepresentationOption, id> *)options error:(NSError **)errorPtr;
- (BOOL)writePNGRepresentationOfImage:(CIImage *)image toURL:(NSURL *)url format:(CIFormat)format colorSpace:(CGColorSpaceRef)colorSpace
                              options:(NSDictionary<CIImageRepresentationOption, id> *)options error:(NSError **)errorPtr;
- (BOOL)writeJPEGRepresentationOfImage:(CIImage *)image toURL:(NSURL *)url colorSpace:(CGColorSpaceRef)colorSpace
                               options:(NSDictionary<CIImageRepresentationOption, id> *)options error:(NSError **)errorPtr;
- (CGSize)inputImageMaximumSize;
- (CGSize)outputImageMaximumSize;
- (void)clearCaches;
- (void)reclaimResources;
@end
NS_ASSUME_NONNULL_END
#endif
