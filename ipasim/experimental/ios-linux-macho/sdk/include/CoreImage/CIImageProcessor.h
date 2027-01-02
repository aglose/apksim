#ifndef APX_CIIMAGEPROCESSOR_H
#define APX_CIIMAGEPROCESSOR_H
#import <CoreImage/CIImage.h>
#import <CoreImage/CIVector.h>
#import <IOSurface/IOSurfaceRef.h>
#include <stdbool.h>
@protocol MTLTexture, MTLCommandBuffer;
NS_ASSUME_NONNULL_BEGIN
@protocol CIImageProcessorInput
@property (nonatomic, readonly) CGRect region;
@property (nonatomic, readonly) size_t bytesPerRow;
@property (nonatomic, readonly) CIFormat format;
@property (nonatomic, readonly) const void *baseAddress NS_RETURNS_INNER_POINTER;
@property (nonatomic, readonly) IOSurfaceRef surface;
@property (nonatomic, readonly, nullable) CVPixelBufferRef pixelBuffer;
@property (nonatomic, readonly, nullable) id<MTLTexture> metalTexture;
@property (nonatomic, readonly) uint64_t digest;
@property (nonatomic, readonly) NSUInteger roiTileIndex;
@property (nonatomic, readonly) NSUInteger roiTileCount;
@end
@protocol CIImageProcessorOutput
@property (nonatomic, readonly) CGRect region;
@property (nonatomic, readonly) size_t bytesPerRow;
@property (nonatomic, readonly) CIFormat format;
@property (nonatomic, readonly) void *baseAddress NS_RETURNS_INNER_POINTER;
@property (nonatomic, readonly) IOSurfaceRef surface;
@property (nonatomic, readonly, nullable) CVPixelBufferRef pixelBuffer;
@property (nonatomic, readonly, nullable) id<MTLTexture> metalTexture;
@property (nonatomic, readonly, nullable) id<MTLCommandBuffer> metalCommandBuffer;
@property (nonatomic, readonly) uint64_t digest;
@end
// Code of the app between filters: a subclass gets the pixels of its inputs and writes those of the output.
@interface CIImageProcessorKernel : NSObject
+ (BOOL)processWithInputs:(nullable NSArray<id<CIImageProcessorInput>> *)inputs arguments:(nullable NSDictionary<NSString *, id> *)arguments output:(id<CIImageProcessorOutput>)output error:(NSError **)error;
+ (CGRect)roiForInput:(int)input arguments:(nullable NSDictionary<NSString *, id> *)arguments outputRect:(CGRect)outputRect;
+ (NSArray<CIVector *> *)roiTileArrayForInput:(int)input arguments:(nullable NSDictionary<NSString *, id> *)arguments outputRect:(CGRect)outputRect;
+ (CIFormat)formatForInputAtIndex:(int)input;
@property (class, readonly) CIFormat outputFormat;
@property (class, readonly) bool outputIsOpaque;
@property (class, readonly) bool synchronizeInputs;
+ (nullable CIImage *)applyWithExtent:(CGRect)extent inputs:(nullable NSArray<CIImage *> *)inputs arguments:(nullable NSDictionary<NSString *, id> *)arguments error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
#endif
