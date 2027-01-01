// Metal 4 from Apple's documentation: its queue, command buffers, encoders, argument tables, counter heaps and compiler. Not there: tensors and machine
// learning, acceleration structures, pipelines of tiles and meshes, functions that are linked, archives, and buffers and textures that are mapped in parts.
#ifndef MTL4_H
#define MTL4_H
#import <Metal/MTLDescriptors.h>
#import <Metal/MTLObjects.h>
NS_ASSUME_NONNULL_BEGIN
@protocol MTL4CommandBuffer, MTL4CommandAllocator, MTL4RenderCommandEncoder, MTL4ComputeCommandEncoder, MTL4ArgumentTable, MTL4CounterHeap, MTL4Compiler, MTL4CommitFeedback;
typedef NS_OPTIONS(NSUInteger, MTLStages) {
  MTLStageVertex = 1, MTLStageFragment = 2, MTLStageTile = 4, MTLStageObject = 8, MTLStageMesh = 16, MTLStageResourceState = 1ul << 26, MTLStageDispatch = 1ul << 27,
  MTLStageBlit = 1ul << 28, MTLStageAccelerationStructure = 1ul << 29, MTLStageMachineLearning = 1ul << 30, MTLStageAll = NSIntegerMax
};
typedef NS_OPTIONS(NSUInteger, MTL4VisibilityOptions) { MTL4VisibilityOptionNone = 0, MTL4VisibilityOptionDevice = 1, MTL4VisibilityOptionResourceAlias = 2 };
typedef NS_OPTIONS(NSUInteger, MTL4RenderEncoderOptions) { MTL4RenderEncoderOptionNone = 0, MTL4RenderEncoderOptionSuspending = 1, MTL4RenderEncoderOptionResuming = 2 };
typedef NS_OPTIONS(NSUInteger, MTL4ShaderReflection) { MTL4ShaderReflectionNone = 0, MTL4ShaderReflectionBindingInfo = 1, MTL4ShaderReflectionBufferTypeInfo = 2 };
typedef NS_ENUM(NSInteger, MTL4BlendState) { MTL4BlendStateDisabled = 0, MTL4BlendStateEnabled = 1, MTL4BlendStateUnspecialized = 2 };
typedef NS_ENUM(NSInteger, MTL4AlphaToCoverageState) { MTL4AlphaToCoverageStateDisabled = 0, MTL4AlphaToCoverageStateEnabled = 1 };
typedef NS_ENUM(NSInteger, MTL4AlphaToOneState) { MTL4AlphaToOneStateDisabled = 0, MTL4AlphaToOneStateEnabled = 1 };
typedef NS_ENUM(NSInteger, MTL4IndirectCommandBufferSupportState) { MTL4IndirectCommandBufferSupportStateDisabled = 0, MTL4IndirectCommandBufferSupportStateEnabled = 1 };
typedef NS_ENUM(NSInteger, MTL4TimestampGranularity) { MTL4TimestampGranularityRelaxed = 0, MTL4TimestampGranularityPrecise = 1 };
typedef NS_ENUM(NSInteger, MTL4CompilerTaskStatus) {
  MTL4CompilerTaskStatusNone = 0, MTL4CompilerTaskStatusScheduled = 1, MTL4CompilerTaskStatusCompiling = 2, MTL4CompilerTaskStatusFinished = 3
};
FOUNDATION_EXPORT NSErrorDomain const MTL4CommandQueueErrorDomain;
typedef NS_ERROR_ENUM(MTL4CommandQueueErrorDomain, MTL4CommandQueueError) {
  MTL4CommandQueueErrorNone = 0, MTL4CommandQueueErrorTimeout = 1, MTL4CommandQueueErrorNotPermitted = 2, MTL4CommandQueueErrorOutOfMemory = 3,
  MTL4CommandQueueErrorDeviceRemoved = 4, MTL4CommandQueueErrorAccessRevoked = 5, MTL4CommandQueueErrorInternal = 6
};
typedef struct MTL4BufferRange { MTLGPUAddress bufferAddress; uint64_t length; } MTL4BufferRange;
typedef struct { uint64_t timestamp; } MTL4TimestampHeapEntry;
typedef struct { uint32_t threadsPerGrid[3], threadsPerThreadgroup[3]; } MTLDispatchThreadsIndirectArguments;

// ---- Descriptors ----
@interface MTL4CommandQueueDescriptor : NSObject <NSCopying>
@property(nonatomic, copy, nullable) NSString *label;
@property(nonatomic, strong, nullable) dispatch_queue_t feedbackQueue;
@end
@interface MTL4CommandAllocatorDescriptor : NSObject <NSCopying>
@property(nonatomic, copy, nullable) NSString *label;
@end
@interface MTL4CommandBufferOptions : NSObject <NSCopying>
@end
typedef void (^MTL4CommitFeedbackHandler)(id<MTL4CommitFeedback> commitFeedback);
@interface MTL4CommitOptions : NSObject
- (void)addFeedbackHandler:(MTL4CommitFeedbackHandler)block NS_SWIFT_NAME(addFeedbackHandler(_:));
@end
@interface MTL4ArgumentTableDescriptor : NSObject <NSCopying>
@property(nonatomic) NSUInteger maxBufferBindCount, maxTextureBindCount, maxSamplerStateBindCount;
@property(nonatomic) BOOL initializeBindings, supportAttributeStrides;
@property(nonatomic, copy, nullable) NSString *label;
@end
@interface MTL4CounterHeapDescriptor : NSObject <NSCopying>
@property(nonatomic) MTL4CounterHeapType type;
@property(nonatomic) NSUInteger count;
@end
@interface MTL4FunctionDescriptor : NSObject <NSCopying>
@end
@interface MTL4LibraryFunctionDescriptor : MTL4FunctionDescriptor
@property(copy, nullable) NSString *name;
@property(nonatomic, strong, nullable) id<MTLLibrary> library;
@end
@interface MTL4SpecializedFunctionDescriptor : MTL4FunctionDescriptor
@property(nonatomic, copy, nullable) MTL4FunctionDescriptor *functionDescriptor;
@property(copy, nullable) NSString *specializedName;
@property(nonatomic, copy, nullable) MTLFunctionConstantValues *constantValues;
@end
@interface MTL4LibraryDescriptor : NSObject <NSCopying>
@property(copy, nullable) NSString *source;
@property(copy, nullable) MTLCompileOptions *options;
@property(copy, nullable) NSString *name;
@end
@interface MTL4CompilerDescriptor : NSObject <NSCopying>
@property(nonatomic, copy, nullable) NSString *label;
@end
@interface MTL4CompilerTaskOptions : NSObject <NSCopying>
@end
@interface MTL4PipelineOptions : NSObject <NSCopying>
@property(nonatomic) MTL4ShaderReflection shaderReflection;
@end
@interface MTL4PipelineDescriptor : NSObject <NSCopying>
@property(nonatomic, copy, nullable) NSString *label;
@property(nonatomic, strong, nullable) MTL4PipelineOptions *options;
@end
@interface MTL4ComputePipelineDescriptor : MTL4PipelineDescriptor
@property(nonatomic, copy, nullable) MTL4FunctionDescriptor *computeFunctionDescriptor;
@property(nonatomic) BOOL threadGroupSizeIsMultipleOfThreadExecutionWidth;
@property(nonatomic) NSUInteger maxTotalThreadsPerThreadgroup;
@property(nonatomic) MTLSize requiredThreadsPerThreadgroup;
@property(nonatomic) BOOL supportBinaryLinking;
@property(nonatomic) MTL4IndirectCommandBufferSupportState supportIndirectCommandBuffers;
- (void)reset;
@end
@interface MTL4RenderPipelineColorAttachmentDescriptor : NSObject <NSCopying>
@property(nonatomic) MTLPixelFormat pixelFormat;
@property(nonatomic) MTL4BlendState blendingState;
@property(nonatomic) MTLBlendFactor sourceRGBBlendFactor, destinationRGBBlendFactor, sourceAlphaBlendFactor, destinationAlphaBlendFactor;
@property(nonatomic) MTLBlendOperation rgbBlendOperation, alphaBlendOperation;
@property(nonatomic) MTLColorWriteMask writeMask;
- (void)reset;
@end
@interface MTL4RenderPipelineColorAttachmentDescriptorArray : NSObject <NSCopying>
- (MTL4RenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(nullable MTL4RenderPipelineColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)reset;
@end
@interface MTL4RenderPipelineDescriptor : MTL4PipelineDescriptor
@property(nonatomic, copy, nullable) MTL4FunctionDescriptor *vertexFunctionDescriptor, *fragmentFunctionDescriptor;
@property(nonatomic, copy, nullable) MTLVertexDescriptor *vertexDescriptor;
@property(nonatomic) NSUInteger rasterSampleCount, maxVertexAmplificationCount;
@property(nonatomic) MTL4AlphaToCoverageState alphaToCoverageState;
@property(nonatomic) MTL4AlphaToOneState alphaToOneState;
@property(nonatomic, getter=isRasterizationEnabled) BOOL rasterizationEnabled;
@property(nonatomic) MTLPrimitiveTopologyClass inputPrimitiveTopology;
@property(readonly) MTL4RenderPipelineColorAttachmentDescriptorArray *colorAttachments;
@property(nonatomic) BOOL supportVertexBinaryLinking, supportFragmentBinaryLinking;
@property(nonatomic) MTL4IndirectCommandBufferSupportState supportIndirectCommandBuffers;
- (void)reset;
@end
@interface MTL4RenderPassDescriptor : NSObject <NSCopying>
@property(readonly) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@property(nonatomic, copy, null_resettable) MTLRenderPassDepthAttachmentDescriptor *depthAttachment;
@property(nonatomic, copy, null_resettable) MTLRenderPassStencilAttachmentDescriptor *stencilAttachment;
@property(nonatomic, strong, nullable) id<MTLBuffer> visibilityResultBuffer;
@property(nonatomic) NSUInteger renderTargetArrayLength, renderTargetWidth, renderTargetHeight, defaultRasterSampleCount, threadgroupMemoryLength, tileWidth, tileHeight;
- (void)setSamplePositions:(const MTLSamplePosition *)positions count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (NSUInteger)getSamplePositions:(nullable MTLSamplePosition *)positions count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
@end

// ---- Work ----
@protocol MTL4CommitFeedback <NSObject>
@property(nonatomic, readonly, nullable) NSError *error;
@property(nonatomic, readonly) CFTimeInterval GPUStartTime, GPUEndTime;
@end
@protocol MTL4CommandAllocator <NSObject>
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
- (uint64_t)allocatedSize;
- (void)reset;
@end
@protocol MTL4CommandQueue <NSObject>
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
- (void)commit:(const id<MTL4CommandBuffer> _Nonnull[_Nonnull])commandBuffers count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)commit:(const id<MTL4CommandBuffer> _Nonnull[_Nonnull])commandBuffers count:(NSUInteger)count options:(nullable MTL4CommitOptions *)options NS_REFINED_FOR_SWIFT;
- (void)signalEvent:(id<MTLEvent>)event value:(uint64_t)value NS_SWIFT_NAME(signalEvent(_:value:));
- (void)waitForEvent:(id<MTLEvent>)event value:(uint64_t)value NS_SWIFT_NAME(waitForEvent(_:value:));
- (void)signalDrawable:(id<MTLDrawable>)drawable NS_SWIFT_NAME(signalDrawable(_:));
- (void)waitForDrawable:(id<MTLDrawable>)drawable NS_SWIFT_NAME(waitForDrawable(_:));
- (void)addResidencySet:(id<MTLResidencySet>)residencySet NS_SWIFT_NAME(addResidencySet(_:));
- (void)addResidencySets:(const id<MTLResidencySet> _Nonnull[_Nonnull])residencySets count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)removeResidencySet:(id<MTLResidencySet>)residencySet NS_SWIFT_NAME(removeResidencySet(_:));
- (void)removeResidencySets:(const id<MTLResidencySet> _Nonnull[_Nonnull])residencySets count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
@end
@protocol MTL4CommandBuffer <NSObject>
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)allocator NS_SWIFT_NAME(beginCommandBuffer(allocator:));
- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)allocator options:(MTL4CommandBufferOptions *)options NS_SWIFT_NAME(beginCommandBuffer(allocator:options:));
- (void)endCommandBuffer;
- (nullable id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)descriptor NS_REFINED_FOR_SWIFT;
- (nullable id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)descriptor options:(MTL4RenderEncoderOptions)options
    NS_SWIFT_NAME(makeRenderCommandEncoder(descriptor:options:));
- (nullable id<MTL4ComputeCommandEncoder>)computeCommandEncoder NS_SWIFT_NAME(makeComputeCommandEncoder());
- (void)useResidencySet:(id<MTLResidencySet>)residencySet NS_SWIFT_NAME(useResidencySet(_:));
- (void)useResidencySets:(const id<MTLResidencySet> _Nonnull[_Nonnull])residencySets count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)pushDebugGroup:(NSString *)string NS_SWIFT_NAME(pushDebugGroup(_:));
- (void)popDebugGroup;
- (void)writeTimestampIntoHeap:(id<MTL4CounterHeap>)counterHeap atIndex:(NSUInteger)index NS_SWIFT_NAME(writeTimestamp(counterHeap:index:));
- (void)resolveCounterHeap:(id<MTL4CounterHeap>)counterHeap withRange:(NSRange)range intoBuffer:(MTL4BufferRange)bufferRange waitFence:(nullable id<MTLFence>)fenceToWait
               updateFence:(nullable id<MTLFence>)fenceToUpdate NS_REFINED_FOR_SWIFT;
@end
@protocol MTL4CommandEncoder <NSObject>
@property(copy, nullable) NSString *label;
@property(nonatomic, readonly, nullable) id<MTL4CommandBuffer> commandBuffer;
- (void)endEncoding;
- (void)insertDebugSignpost:(NSString *)string NS_SWIFT_NAME(insertDebugSignpost(_:));
- (void)pushDebugGroup:(NSString *)string NS_SWIFT_NAME(pushDebugGroup(_:));
- (void)popDebugGroup;
- (void)updateFence:(id<MTLFence>)fence afterEncoderStages:(MTLStages)afterEncoderStages NS_SWIFT_NAME(updateFence(_:afterEncoderStages:));
- (void)waitForFence:(id<MTLFence>)fence beforeEncoderStages:(MTLStages)beforeEncoderStages NS_SWIFT_NAME(waitForFence(_:beforeEncoderStages:));
- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages beforeStages:(MTLStages)beforeStages visibilityOptions:(MTL4VisibilityOptions)visibilityOptions NS_REFINED_FOR_SWIFT;
- (void)barrierAfterStages:(MTLStages)afterStages beforeQueueStages:(MTLStages)beforeQueueStages visibilityOptions:(MTL4VisibilityOptions)visibilityOptions NS_REFINED_FOR_SWIFT;
- (void)barrierAfterEncoderStages:(MTLStages)afterEncoderStages beforeEncoderStages:(MTLStages)beforeEncoderStages visibilityOptions:(MTL4VisibilityOptions)visibilityOptions
    NS_REFINED_FOR_SWIFT;
@end
@protocol MTL4RenderCommandEncoder <MTL4CommandEncoder>
@property(readonly) NSUInteger tileWidth, tileHeight;
- (void)setArgumentTable:(nullable id<MTL4ArgumentTable>)argumentTable atStages:(MTLRenderStages)stages NS_SWIFT_NAME(setArgumentTable(_:stages:));
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)pipelineState NS_SWIFT_NAME(setRenderPipelineState(_:));
- (void)setColorStoreAction:(MTLStoreAction)storeAction atIndex:(NSUInteger)colorAttachmentIndex NS_SWIFT_NAME(setColorStoreAction(_:index:));
- (void)setDepthStoreAction:(MTLStoreAction)storeAction NS_SWIFT_NAME(setDepthStoreAction(_:));
- (void)setStencilStoreAction:(MTLStoreAction)storeAction NS_SWIFT_NAME(setStencilStoreAction(_:));
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha NS_SWIFT_NAME(setBlendColor(red:green:blue:alpha:));
- (void)setTriangleFillMode:(MTLTriangleFillMode)fillMode NS_SWIFT_NAME(setTriangleFillMode(_:));
- (void)setFrontFacingWinding:(MTLWinding)frontFacingWinding NS_SWIFT_NAME(setFrontFacing(_:));
- (void)setCullMode:(MTLCullMode)cullMode NS_SWIFT_NAME(setCullMode(_:));
- (void)setDepthStencilState:(nullable id<MTLDepthStencilState>)depthStencilState NS_SWIFT_NAME(setDepthStencilState(_:));
- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp NS_SWIFT_NAME(setDepthBias(_:slopeScale:clamp:));
- (void)setDepthClipMode:(MTLDepthClipMode)depthClipMode NS_SWIFT_NAME(setDepthClipMode(_:));
- (void)setStencilReferenceValue:(uint32_t)referenceValue NS_SWIFT_NAME(setStencilReferenceValue(_:));
- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue backReferenceValue:(uint32_t)backReferenceValue NS_SWIFT_NAME(setStencilReferenceValue(front:back:));
- (void)setViewport:(MTLViewport)viewport NS_SWIFT_NAME(setViewport(_:));
- (void)setViewports:(const MTLViewport[_Nonnull])viewports count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)setScissorRect:(MTLScissorRect)rect NS_SWIFT_NAME(setScissorRect(_:));
- (void)setScissorRects:(const MTLScissorRect[_Nonnull])scissorRects count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)setVisibilityResultMode:(MTLVisibilityResultMode)mode offset:(NSUInteger)offset NS_SWIFT_NAME(setVisibilityResultMode(_:offset:));
- (void)setThreadgroupMemoryLength:(NSUInteger)length offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setThreadgroupMemoryLength(_:offset:index:));
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount NS_SWIFT_NAME(drawPrimitives(primitiveType:vertexStart:vertexCount:));
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount
    NS_SWIFT_NAME(drawPrimitives(primitiveType:vertexStart:vertexCount:instanceCount:));
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount
          baseInstance:(NSUInteger)baseInstance NS_SWIFT_NAME(drawPrimitives(primitiveType:vertexStart:vertexCount:instanceCount:baseInstance:));
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType indirectBuffer:(MTLGPUAddress)indirectBuffer NS_SWIFT_NAME(drawPrimitives(primitiveType:indirectBuffer:));
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer
            indexBufferLength:(NSUInteger)indexBufferLength NS_SWIFT_NAME(drawIndexedPrimitives(primitiveType:indexCount:indexType:indexBuffer:indexBufferLength:));
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer
            indexBufferLength:(NSUInteger)indexBufferLength instanceCount:(NSUInteger)instanceCount
    NS_SWIFT_NAME(drawIndexedPrimitives(primitiveType:indexCount:indexType:indexBuffer:indexBufferLength:instanceCount:));
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer
            indexBufferLength:(NSUInteger)indexBufferLength instanceCount:(NSUInteger)instanceCount baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance
    NS_SWIFT_NAME(drawIndexedPrimitives(primitiveType:indexCount:indexType:indexBuffer:indexBufferLength:instanceCount:baseVertex:baseInstance:));
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer indexBufferLength:(NSUInteger)indexBufferLength
               indirectBuffer:(MTLGPUAddress)indirectBuffer NS_SWIFT_NAME(drawIndexedPrimitives(primitiveType:indexType:indexBuffer:indexBufferLength:indirectBuffer:));
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer withRange:(NSRange)executionRange NS_REFINED_FOR_SWIFT;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer indirectBuffer:(MTLGPUAddress)indirectRangeBuffer
    NS_SWIFT_NAME(executeCommands(buffer:indirectBuffer:));
- (void)writeTimestampWithGranularity:(MTL4TimestampGranularity)granularity afterStage:(MTLRenderStages)stage intoHeap:(id<MTL4CounterHeap>)counterHeap atIndex:(NSUInteger)index
    NS_SWIFT_NAME(writeTimestamp(granularity:after:counterHeap:index:));
@end
@protocol MTL4ComputeCommandEncoder <MTL4CommandEncoder>
- (MTLStages)stages;
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state NS_SWIFT_NAME(setComputePipelineState(_:));
- (void)setArgumentTable:(nullable id<MTL4ArgumentTable>)argumentTable NS_SWIFT_NAME(setArgumentTable(_:));
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index NS_SWIFT_NAME(setThreadgroupMemoryLength(_:index:));
- (void)dispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup NS_SWIFT_NAME(dispatchThreads(threadsPerGrid:threadsPerThreadgroup:));
- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
    NS_SWIFT_NAME(dispatchThreadgroups(threadgroupsPerGrid:threadsPerThreadgroup:));
- (void)dispatchThreadgroupsWithIndirectBuffer:(MTLGPUAddress)indirectBuffer threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
    NS_SWIFT_NAME(dispatchThreadgroups(indirectBuffer:threadsPerThreadgroup:));
- (void)dispatchThreadsWithIndirectBuffer:(MTLGPUAddress)indirectBuffer NS_SWIFT_NAME(dispatchThreads(indirectBuffer:));
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer withRange:(NSRange)executionRange NS_REFINED_FOR_SWIFT;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandbuffer indirectBuffer:(MTLGPUAddress)indirectRangeBuffer
    NS_SWIFT_NAME(executeCommands(buffer:indirectBuffer:));
- (void)generateMipmapsForTexture:(id<MTLTexture>)texture NS_SWIFT_NAME(generateMipmaps(texture:));
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset toBuffer:(id<MTLBuffer>)destinationBuffer
    destinationOffset:(NSUInteger)destinationOffset size:(NSUInteger)size NS_SWIFT_NAME(copy(sourceBuffer:sourceOffset:destinationBuffer:destinationOffset:size:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture toTexture:(id<MTLTexture>)destinationTexture NS_SWIFT_NAME(copy(sourceTexture:destinationTexture:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    toTexture:(id<MTLTexture>)destinationTexture destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel
    sliceCount:(NSUInteger)sliceCount levelCount:(NSUInteger)levelCount
    NS_SWIFT_NAME(copy(sourceTexture:sourceSlice:sourceLevel:destinationTexture:destinationSlice:destinationLevel:sliceCount:levelCount:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture
    destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin
    NS_SWIFT_NAME(copy(sourceTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:destinationTexture:destinationSlice:destinationLevel:destinationOrigin:));
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
    sourceBytesPerImage:(NSUInteger)sourceBytesPerImage sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture
    destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin
    NS_SWIFT_NAME(copy(sourceBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:destinationTexture:destinationSlice:destinationLevel:destinationOrigin:));
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
    sourceBytesPerImage:(NSUInteger)sourceBytesPerImage sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture
    destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin
    options:(MTLBlitOption)options
    NS_SWIFT_NAME(copy(sourceBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:destinationTexture:destinationSlice:destinationLevel:destinationOrigin:options:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toBuffer:(id<MTLBuffer>)destinationBuffer
    destinationOffset:(NSUInteger)destinationOffset destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
    destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
    NS_SWIFT_NAME(copy(sourceTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:destinationBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toBuffer:(id<MTLBuffer>)destinationBuffer
    destinationOffset:(NSUInteger)destinationOffset destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
    destinationBytesPerImage:(NSUInteger)destinationBytesPerImage options:(MTLBlitOption)options
    NS_SWIFT_NAME(copy(sourceTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:destinationBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:options:));
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture NS_SWIFT_NAME(optimizeContents(forGPUAccess:));
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level
    NS_SWIFT_NAME(optimizeContents(forGPUAccess:slice:level:));
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture NS_SWIFT_NAME(optimizeContents(forCPUAccess:));
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level
    NS_SWIFT_NAME(optimizeContents(forCPUAccess:slice:level:));
- (void)fillBuffer:(id<MTLBuffer>)buffer range:(NSRange)range value:(uint8_t)value NS_REFINED_FOR_SWIFT;
- (void)resetCommandsInBuffer:(id<MTLIndirectCommandBuffer>)buffer withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)copyIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)source sourceRange:(NSRange)sourceRange destination:(id<MTLIndirectCommandBuffer>)destination
    destinationIndex:(NSUInteger)destinationIndex NS_REFINED_FOR_SWIFT;
- (void)optimizeIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)writeTimestampWithGranularity:(MTL4TimestampGranularity)granularity intoHeap:(id<MTL4CounterHeap>)counterHeap atIndex:(NSUInteger)index
    NS_SWIFT_NAME(writeTimestamp(granularity:counterHeap:index:));
@end
@protocol MTL4ArgumentTable <NSObject>
@property(readonly) id<MTLDevice> device;
@property(nonatomic, readonly, nullable) NSString *label;
- (void)setAddress:(MTLGPUAddress)gpuAddress atIndex:(NSUInteger)bindingIndex NS_SWIFT_NAME(setAddress(_:index:));
- (void)setAddress:(MTLGPUAddress)gpuAddress attributeStride:(NSUInteger)stride atIndex:(NSUInteger)bindingIndex NS_SWIFT_NAME(setAddress(_:attributeStride:index:));
- (void)setResource:(MTLResourceID)resourceID atBufferIndex:(NSUInteger)bindingIndex NS_SWIFT_NAME(setResource(_:bufferIndex:));
- (void)setTexture:(MTLResourceID)resourceID atIndex:(NSUInteger)bindingIndex NS_SWIFT_NAME(setTexture(_:index:));
- (void)setSamplerState:(MTLResourceID)resourceID atIndex:(NSUInteger)bindingIndex NS_SWIFT_NAME(setSamplerState(_:index:));
@end
@protocol MTL4CounterHeap <NSObject>
@property(copy, nullable) NSString *label;
@property(readonly) NSUInteger count;
@property(readonly) MTL4CounterHeapType type;
- (nullable NSData *)resolveCounterRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)invalidateCounterRange:(NSRange)range NS_REFINED_FOR_SWIFT;
@end
@protocol MTL4CompilerTask <NSObject>
@property(readonly) id<MTL4Compiler> compiler;
@property(readonly) MTL4CompilerTaskStatus status;
- (void)waitUntilCompleted;
@end
// The descriptors of functions that are linked are not there, so that nobody can give more than nil for them.
@protocol MTL4Compiler <NSObject>
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
- (nullable id<MTLLibrary>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeLibrary(descriptor:));
- (id<MTL4CompilerTask>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)descriptor completionHandler:(MTLNewLibraryCompletionHandler)completionHandler NS_SWIFT_NAME(makeLibrary(descriptor:completionHandler:));
- (nullable id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor compilerTaskOptions:(nullable MTL4CompilerTaskOptions *)compilerTaskOptions
                                                                        error:(NSError **)error NS_REFINED_FOR_SWIFT;
- (id<MTL4CompilerTask>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor compilerTaskOptions:(nullable MTL4CompilerTaskOptions *)compilerTaskOptions
                                            completionHandler:(MTLNewComputePipelineStateCompletionHandler)completionHandler NS_REFINED_FOR_SWIFT;
- (nullable id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor compilerTaskOptions:(nullable MTL4CompilerTaskOptions *)compilerTaskOptions
                                                                      error:(NSError **)error NS_REFINED_FOR_SWIFT;
- (id<MTL4CompilerTask>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor compilerTaskOptions:(nullable MTL4CompilerTaskOptions *)compilerTaskOptions
                                           completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler NS_REFINED_FOR_SWIFT;
- (nullable id<MTLRenderPipelineState>)newRenderPipelineStateBySpecializationWithDescriptor:(MTL4PipelineDescriptor *)descriptor pipeline:(id<MTLRenderPipelineState>)pipeline
                                                                                     error:(NSError **)error NS_REFINED_FOR_SWIFT;
@end
NS_ASSUME_NONNULL_END
#endif
