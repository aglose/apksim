// Metal's structures, names of blocks and constants, from Apple's documentation.
#ifndef MTLTYPES_H
#define MTLTYPES_H
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <Metal/MTLEnumerations.h>
NS_ASSUME_NONNULL_BEGIN
typedef struct { NSUInteger x, y, z; } MTLOrigin;
typedef struct { NSUInteger width, height, depth; } MTLSize;
typedef struct { MTLOrigin origin; MTLSize size; } MTLRegion;
typedef struct { float x, y; } MTLSamplePosition;
typedef struct { double red, green, blue, alpha; } MTLClearColor;
typedef struct { double originX, originY, width, height, znear, zfar; } MTLViewport;
typedef struct { NSUInteger x, y, width, height; } MTLScissorRect;
typedef struct { NSUInteger size, align; } MTLSizeAndAlign;
typedef struct { MTLTextureSwizzle red, green, blue, alpha; } MTLTextureSwizzleChannels;
typedef struct MTLResourceID { uint64_t _impl; } MTLResourceID;
typedef struct { uint32_t vertexCount, instanceCount, vertexStart, baseInstance; } MTLDrawPrimitivesIndirectArguments;
typedef struct { uint32_t indexCount, instanceCount, indexStart; int32_t baseVertex; uint32_t baseInstance; } MTLDrawIndexedPrimitivesIndirectArguments;
typedef struct { uint32_t threadgroupsPerGrid[3]; } MTLDispatchThreadgroupsIndirectArguments;
typedef uint64_t MTLGPUAddress, MTLTimestamp;

NS_INLINE MTLOrigin MTLOriginMake(NSUInteger x, NSUInteger y, NSUInteger z) { return (MTLOrigin){x, y, z}; }
NS_INLINE MTLSize MTLSizeMake(NSUInteger width, NSUInteger height, NSUInteger depth) { return (MTLSize){width, height, depth}; }
NS_INLINE MTLRegion MTLRegionMake1D(NSUInteger x, NSUInteger width) { return (MTLRegion){{x, 0, 0}, {width, 1, 1}}; }
NS_INLINE MTLRegion MTLRegionMake2D(NSUInteger x, NSUInteger y, NSUInteger width, NSUInteger height) {
  return (MTLRegion){{x, y, 0}, {width, height, 1}};
}
NS_INLINE MTLRegion MTLRegionMake3D(NSUInteger x, NSUInteger y, NSUInteger z, NSUInteger width, NSUInteger height, NSUInteger depth) {
  return (MTLRegion){{x, y, z}, {width, height, depth}};
}
NS_INLINE MTLSamplePosition MTLSamplePositionMake(float x, float y) { return (MTLSamplePosition){x, y}; }
NS_INLINE MTLClearColor MTLClearColorMake(double red, double green, double blue, double alpha) { return (MTLClearColor){red, green, blue, alpha}; }
NS_INLINE MTLTextureSwizzleChannels MTLTextureSwizzleChannelsMake(MTLTextureSwizzle r, MTLTextureSwizzle g, MTLTextureSwizzle b, MTLTextureSwizzle a) {
  return (MTLTextureSwizzleChannels){r, g, b, a};
}
#define MTLTextureSwizzleChannelsDefault MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed, MTLTextureSwizzleGreen, MTLTextureSwizzleBlue, MTLTextureSwizzleAlpha)
#define MTLAttributeStrideStatic NSUIntegerMax
#define MTLBufferLayoutStrideDynamic NSUIntegerMax  // for a layout: its stride comes with the buffer
typedef struct { uint32_t location, length; } MTLIndirectCommandBufferExecutionRange;
typedef struct { uint64_t timestamp; } MTLCounterResultTimestamp;
#define MTLCounterErrorValue ((uint64_t)~0ULL)
#define MTLCounterDontSample ((NSUInteger)-1)

@class MTLRenderPipelineReflection, MTLComputePipelineReflection, MTLArgument;
@protocol MTLDevice, MTLCommandBuffer, MTLDrawable, MTLLibrary, MTLRenderPipelineState, MTLComputePipelineState, MTLSharedEvent;
typedef MTLRenderPipelineReflection *_Nullable __autoreleasing MTLAutoreleasedRenderPipelineReflection;
typedef MTLComputePipelineReflection *_Nullable __autoreleasing MTLAutoreleasedComputePipelineReflection;
typedef MTLArgument *_Nullable __autoreleasing MTLAutoreleasedArgument;
typedef void (^MTLCommandBufferHandler)(id<MTLCommandBuffer> commandBuffer);
typedef void (^MTLDrawablePresentedHandler)(id<MTLDrawable> drawable);
typedef void (^MTLSharedEventNotificationBlock)(id<MTLSharedEvent> event, uint64_t value);
typedef void (^MTLNewLibraryCompletionHandler)(id<MTLLibrary> _Nullable library, NSError *_Nullable error);
typedef void (^MTLNewRenderPipelineStateCompletionHandler)(id<MTLRenderPipelineState> _Nullable state, NSError *_Nullable error);
typedef void (^MTLNewRenderPipelineStateWithReflectionCompletionHandler)(id<MTLRenderPipelineState> _Nullable state,
                                                                         MTLRenderPipelineReflection *_Nullable reflection, NSError *_Nullable error);
typedef void (^MTLNewComputePipelineStateCompletionHandler)(id<MTLComputePipelineState> _Nullable state, NSError *_Nullable error);
typedef void (^MTLNewComputePipelineStateWithReflectionCompletionHandler)(id<MTLComputePipelineState> _Nullable state,
                                                                          MTLComputePipelineReflection *_Nullable reflection, NSError *_Nullable error);

FOUNDATION_EXPORT NSErrorUserInfoKey const MTLCommandBufferEncoderInfoErrorKey;
typedef NSString *MTLCommonCounter NS_TYPED_ENUM;
typedef NSString *MTLCommonCounterSet NS_TYPED_ENUM;
FOUNDATION_EXPORT MTLCommonCounter const MTLCommonCounterTimestamp;
FOUNDATION_EXPORT MTLCommonCounterSet const MTLCommonCounterSetTimestamp;
FOUNDATION_EXPORT _Nullable id<MTLDevice> MTLCreateSystemDefaultDevice(void) NS_RETURNS_RETAINED;
NS_ASSUME_NONNULL_END
#endif
