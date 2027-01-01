#ifndef APX_CIRENDERDESTINATION_H
#define APX_CIRENDERDESTINATION_H
#import <CoreImage/CIContext.h>
#import <CoreImage/CIKernel.h>
#import <Metal/MTLTypes.h>
@class IOSurface;
@protocol MTLTexture, MTLCommandBuffer;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, CIRenderDestinationAlphaMode) { CIRenderDestinationAlphaNone, CIRenderDestinationAlphaPremultiplied, CIRenderDestinationAlphaUnpremultiplied };
// Where a context renders to, and how.
@interface CIRenderDestination : NSObject
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)pixelBuffer;
- (instancetype)initWithIOSurface:(IOSurface *)surface;
- (instancetype)initWithMTLTexture:(id<MTLTexture>)texture commandBuffer:(nullable id<MTLCommandBuffer>)commandBuffer;
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height pixelFormat:(MTLPixelFormat)pixelFormat commandBuffer:(nullable id<MTLCommandBuffer>)commandBuffer
           mtlTextureProvider:(nullable id<MTLTexture> (^)(void))block;
- (instancetype)initWithBitmapData:(void *)data width:(NSUInteger)width height:(NSUInteger)height bytesPerRow:(NSUInteger)bytesPerRow format:(CIFormat)format;
@property (readonly) NSUInteger width;
@property (readonly) NSUInteger height;
@property CIRenderDestinationAlphaMode alphaMode;
@property (getter=isFlipped) BOOL flipped;
@property (getter=isDithered) BOOL dithered;
@property (getter=isClamped) BOOL clamped;
@property (nullable, nonatomic) CGColorSpaceRef colorSpace;
@property (nullable, nonatomic, retain) CIBlendKernel *blendKernel;
@property BOOL blendsInDestinationColorSpace;
@end
@interface CIRenderInfo : NSObject
@property (readonly) NSTimeInterval kernelExecutionTime;
@property (readonly) NSTimeInterval kernelCompileTime;
@property (readonly) NSInteger passCount;
@property (readonly) NSInteger pixelsProcessed;
@end
@interface CIRenderTask : NSObject
- (nullable CIRenderInfo *)waitUntilCompletedAndReturnError:(NSError **)error;
@end
@interface CIContext (CIRenderDestination)
- (nullable CIRenderTask *)startTaskToRender:(CIImage *)image fromRect:(CGRect)fromRect toDestination:(CIRenderDestination *)destination atPoint:(CGPoint)atPoint error:(NSError **)error;
- (nullable CIRenderTask *)startTaskToRender:(CIImage *)image toDestination:(CIRenderDestination *)destination error:(NSError **)error;
- (BOOL)prepareRender:(CIImage *)image fromRect:(CGRect)fromRect toDestination:(CIRenderDestination *)destination atPoint:(CGPoint)atPoint error:(NSError **)error;
- (nullable CIRenderTask *)startTaskToClear:(CIRenderDestination *)destination error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
#endif
