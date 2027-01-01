// Metal's protocols: the device and what it makes, from Apple's documentation.
#ifndef MTLOBJECTS_H
#define MTLOBJECTS_H
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/MTLDescriptors.h>
NS_ASSUME_NONNULL_BEGIN
@protocol MTL4CommandQueue, MTL4CommandAllocator, MTL4CommandBuffer, MTL4ArgumentTable, MTL4Compiler, MTL4CounterHeap;
@class MTL4CommandQueueDescriptor, MTL4CommandAllocatorDescriptor, MTL4ArgumentTableDescriptor, MTL4CompilerDescriptor, MTL4CounterHeapDescriptor;
typedef NS_ENUM(NSInteger, MTL4CounterHeapType) { MTL4CounterHeapTypeInvalid = 0, MTL4CounterHeapTypeTimestamp = 1 };
@protocol MTLAllocation <NSObject>
@property(readonly) NSUInteger allocatedSize;
@end
@protocol MTLDevice <NSObject>
- (nullable id<MTLCommandQueue>)newCommandQueueWithDescriptor:(MTLCommandQueueDescriptor *)descriptor NS_SWIFT_NAME(makeCommandQueue(descriptor:));
- (BOOL)supportsFamily:(MTLGPUFamily)gpuFamily NS_SWIFT_NAME(supportsFamily(_:));
- (BOOL)supportsFeatureSet:(MTLFeatureSet)featureSet NS_SWIFT_NAME(supportsFeatureSet(_:));
@property(readonly) NSUInteger maxThreadgroupMemoryLength;
@property(readonly) MTLSize maxThreadsPerThreadgroup;
@property(readonly) BOOL supports32BitMSAA;
@property(readonly) BOOL supportsPullModelInterpolation;
@property(readonly) BOOL supportsShaderBarycentricCoordinates;
@property(readonly, getter=areProgrammableSamplePositionsSupported) BOOL programmableSamplePositionsSupported;
@property(readonly, getter=areRasterOrderGroupsSupported) BOOL rasterOrderGroupsSupported;
@property(readonly, getter=areBarycentricCoordsSupported) BOOL barycentricCoordsSupported;
@property(readonly) BOOL supports32BitFloatFiltering;
@property(readonly) BOOL supportsBCTextureCompression;
@property(readonly) BOOL supportsQueryTextureLOD;
@property(readonly) MTLReadWriteTextureTier readWriteTextureSupport;
@property(readonly) BOOL supportsFunctionPointers;
@property(readonly) BOOL supportsFunctionPointersFromRender;
@property(readonly) NSUInteger currentAllocatedSize;
@property(readonly) uint64_t recommendedMaxWorkingSetSize;
@property(readonly) BOOL hasUnifiedMemory;
@property(readonly, nullable) NSArray<id<MTLCounterSet>> *counterSets;
- (BOOL)supportsCounterSampling:(MTLCounterSamplingPoint)samplingPoint NS_SWIFT_NAME(supportsCounterSampling(_:));
- (nullable id<MTLCounterSampleBuffer>)newCounterSampleBufferWithDescriptor:(MTLCounterSampleBufferDescriptor *)descriptor error:(NSError **)error
    NS_SWIFT_NAME(makeCounterSampleBuffer(descriptor:));
@property(readonly) NSString *name;
@property(readonly) MTLArchitecture *architecture;
@property(readonly) uint64_t registryID;
- (void)sampleTimestamps:(MTLTimestamp *)cpuTimestamp gpuTimestamp:(MTLTimestamp *)gpuTimestamp NS_SWIFT_NAME(sampleTimestamps:gpuTimestamp:);
- (nullable id<MTLCommandQueue>)newCommandQueue;
- (nullable id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount;
- (nullable id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
    completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler;
- (nullable id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
    options:(MTLPipelineOption)options reflection:(MTLAutoreleasedRenderPipelineReflection *_Nullable)reflection error:(NSError **)error;
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor options:(MTLPipelineOption)options
    completionHandler:(MTLNewRenderPipelineStateWithReflectionCompletionHandler)completionHandler;
- (nullable id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
    options:(MTLPipelineOption)options reflection:(MTLAutoreleasedComputePipelineReflection *_Nullable)reflection error:(NSError **)error;
- (void)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor options:(MTLPipelineOption)options
    completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)completionHandler;
- (nullable id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)computeFunction error:(NSError **)error;
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)computeFunction
    completionHandler:(MTLNewComputePipelineStateCompletionHandler)completionHandler;
- (nullable id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)computeFunction options:(MTLPipelineOption)options
    reflection:(MTLAutoreleasedComputePipelineReflection *_Nullable)reflection error:(NSError **)error;
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)computeFunction options:(MTLPipelineOption)options
    completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)completionHandler;
- (nullable id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor;
- (nullable id<MTLHeap>)newHeapWithDescriptor:(MTLHeapDescriptor *)descriptor;
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)desc;
@property(readonly) NSUInteger maxBufferLength;
- (nullable id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (nullable id<MTLBuffer>)newBufferWithBytes:(const void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options;
- (nullable id<MTLBuffer>)newBufferWithBytesNoCopy:(void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options
    deallocator:(nullable void (^)(void *pointer, NSUInteger length))deallocator;
- (nullable id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (nullable id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor iosurface:(IOSurfaceRef)iosurface plane:(NSUInteger)plane;
- (nullable id<MTLTexture>)newSharedTextureWithDescriptor:(MTLTextureDescriptor *)descriptor NS_SWIFT_NAME(makeSharedTexture(descriptor:));
- (nullable id<MTLTexture>)newSharedTextureWithHandle:(MTLSharedTextureHandle *)sharedHandle NS_SWIFT_NAME(makeSharedTexture(handle:));
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(MTLPixelFormat)format NS_SWIFT_NAME(minimumLinearTextureAlignment(for:));
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(MTLPixelFormat)format NS_SWIFT_NAME(minimumTextureBufferAlignment(for:));
- (BOOL)supportsTextureSampleCount:(NSUInteger)sampleCount NS_SWIFT_NAME(supportsTextureSampleCount(_:));
- (nullable id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor;
@property(readonly) MTLArgumentBuffersTier argumentBuffersSupport;
@property(readonly) NSUInteger maxArgumentBufferSamplerCount;
- (nullable id<MTLArgumentEncoder>)newArgumentEncoderWithArguments:(NSArray<MTLArgumentDescriptor *> *)arguments NS_SWIFT_NAME(makeArgumentEncoder(arguments:));
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferBinding:(id<MTLBufferBinding>)bufferBinding NS_SWIFT_NAME(makeArgumentEncoder(bufferBinding:));
- (nullable id<MTLFence>)newFence;
- (nullable id<MTLEvent>)newEvent NS_SWIFT_NAME(makeEvent());
- (nullable id<MTLSharedEvent>)newSharedEvent NS_SWIFT_NAME(makeSharedEvent());
- (nullable id<MTLSharedEvent>)newSharedEventWithHandle:(MTLSharedEventHandle *)sharedEventHandle NS_SWIFT_NAME(makeSharedEvent(handle:));
- (void)getDefaultSamplePositions:(MTLSamplePosition *)positions count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (nullable id<MTLResidencySet>)newResidencySetWithDescriptor:(MTLResidencySetDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeResidencySet(descriptor:));
- (nullable id<MTLIndirectCommandBuffer>)newIndirectCommandBufferWithDescriptor:(MTLIndirectCommandBufferDescriptor *)descriptor maxCommandCount:(NSUInteger)maxCount
    options:(MTLResourceOptions)options NS_SWIFT_NAME(makeIndirectCommandBuffer(descriptor:maxCommandCount:options:));
- (nullable id<MTLBinaryArchive>)newBinaryArchiveWithDescriptor:(MTLBinaryArchiveDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeBinaryArchive(descriptor:));
- (nullable id<MTLIOCommandQueue>)newIOCommandQueueWithDescriptor:(MTLIOCommandQueueDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeIOCommandQueue(descriptor:));
- (nullable id<MTLIOFileHandle>)newIOFileHandleWithURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(makeIOFileHandle(url:));
- (nullable id<MTLIOFileHandle>)newIOFileHandleWithURL:(NSURL *)url compressionMethod:(MTLIOCompressionMethod)compressionMethod error:(NSError **)error
    NS_SWIFT_NAME(makeIOFileHandle(url:compressionMethod:));
- (nullable id<MTLIOFileHandle>)newIOHandleWithURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(makeIOHandle(url:));
- (nullable id<MTLIOFileHandle>)newIOHandleWithURL:(NSURL *)url compressionMethod:(MTLIOCompressionMethod)compressionMethod error:(NSError **)error
    NS_SWIFT_NAME(makeIOHandle(url:compressionMethod:));
@property(readonly) BOOL supportsRaytracing;
@property(readonly) BOOL supportsRaytracingFromRender;
@property(readonly) BOOL supportsPrimitiveMotionBlur;
@property(readonly) BOOL supportsDynamicLibraries;
@property(readonly) BOOL supportsRenderDynamicLibraries;
@property(readonly) BOOL supportsPlacementSparse;
- (BOOL)supportsRasterizationRateMapWithLayerCount:(NSUInteger)layerCount NS_SWIFT_NAME(supportsRasterizationRateMap(layerCount:));
- (BOOL)supportsVertexAmplificationCount:(NSUInteger)count NS_SWIFT_NAME(supportsVertexAmplificationCount(_:));
@property(readonly) NSUInteger sparseTileSizeInBytes;
@property(readonly) NSUInteger maximumConcurrentCompilationTaskCount;
@property BOOL shouldMaximizeConcurrentCompilation;
- (uint64_t)queryTimestampFrequency;
- (nullable id<MTL4CommandQueue>)newMTL4CommandQueue NS_SWIFT_NAME(makeMTL4CommandQueue());
- (nullable id<MTL4CommandQueue>)newMTL4CommandQueueWithDescriptor:(MTL4CommandQueueDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeMTL4CommandQueue(descriptor:));
- (nullable id<MTL4CommandAllocator>)newCommandAllocator NS_SWIFT_NAME(makeCommandAllocator());
- (nullable id<MTL4CommandAllocator>)newCommandAllocatorWithDescriptor:(MTL4CommandAllocatorDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeCommandAllocator(descriptor:));
- (nullable id<MTL4CommandBuffer>)newCommandBuffer NS_SWIFT_NAME(makeCommandBuffer());
- (nullable id<MTL4ArgumentTable>)newArgumentTableWithDescriptor:(MTL4ArgumentTableDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeArgumentTable(descriptor:));
- (nullable id<MTL4Compiler>)newCompilerWithDescriptor:(MTL4CompilerDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeCompiler(descriptor:));
- (nullable id<MTL4CounterHeap>)newCounterHeapWithDescriptor:(MTL4CounterHeapDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeCounterHeap(descriptor:));
- (NSUInteger)sizeOfCounterHeapEntry:(MTL4CounterHeapType)type NS_SWIFT_NAME(size(ofCounterHeapEntry:));
- (nullable id<MTLLibrary>)newDefaultLibrary;
- (nullable id<MTLLibrary>)newDefaultLibraryWithBundle:(NSBundle *)bundle error:(NSError **)error;
- (nullable id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(makeLibrary(URL:));
- (nullable id<MTLLibrary>)newLibraryWithSource:(NSString *)source options:(nullable MTLCompileOptions *)options error:(NSError **)error;
- (void)newLibraryWithSource:(NSString *)source options:(nullable MTLCompileOptions *)options
    completionHandler:(MTLNewLibraryCompletionHandler)completionHandler;
- (nullable id<MTLLibrary>)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error;
- (nullable id<MTLLibrary>)newLibraryWithFile:(NSString *)filepath error:(NSError **)error;
@end
@protocol MTLResource <MTLAllocation>
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
@property(readonly) MTLCPUCacheMode cpuCacheMode;
@property(readonly) MTLStorageMode storageMode;
@property(readonly) MTLHazardTrackingMode hazardTrackingMode;
@property(readonly) MTLResourceOptions resourceOptions;
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state NS_SWIFT_NAME(setPurgeableState(_:));
@property(readonly) NSUInteger heapOffset;
@property(readonly, nullable) id<MTLHeap> heap;
- (void)makeAliasable;
- (BOOL)isAliasable;
@property(readonly) NSUInteger allocatedSize;
@end
@protocol MTLHeap <MTLAllocation>
@property(copy, nullable) NSString *label;
- (nullable id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (nullable id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options offset:(NSUInteger)offset
    NS_SWIFT_NAME(makeBuffer(length:options:offset:));
- (nullable id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (nullable id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset NS_SWIFT_NAME(makeTexture(descriptor:offset:));
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state NS_SWIFT_NAME(setPurgeableState(_:));
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment;
@property(readonly) NSUInteger size;
@property(readonly) NSUInteger usedSize;
@property(readonly) NSUInteger currentAllocatedSize;
@property(readonly) id<MTLDevice> device;
@property(readonly) MTLHeapType type;
@property(readonly) MTLStorageMode storageMode;
@property(readonly) MTLCPUCacheMode cpuCacheMode;
@property(readonly) MTLHazardTrackingMode hazardTrackingMode;
@property(readonly) MTLResourceOptions resourceOptions;
@end
@protocol MTLBuffer <MTLResource>
- (nullable id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bytesPerRow;
- (void *)contents;
- (void)removeAllDebugMarkers;
@property(readonly) NSUInteger length;
@property(readonly) MTLGPUAddress gpuAddress;
- (void)addDebugMarker:(NSString *)marker range:(NSRange)range NS_REFINED_FOR_SWIFT;
@end
@protocol MTLTexture <MTLResource>
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice withBytes:(const void *)pixelBytes
    bytesPerRow:(NSUInteger)bytesPerRow bytesPerImage:(NSUInteger)bytesPerImage;
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow;
- (void)getBytes:(void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow bytesPerImage:(NSUInteger)bytesPerImage fromRegion:(MTLRegion)region
    mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice NS_SWIFT_NAME(getBytes(_:bytesPerRow:bytesPerImage:from:mipmapLevel:slice:));
- (void)getBytes:(void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level
    NS_SWIFT_NAME(getBytes(_:bytesPerRow:from:mipmapLevel:));
- (nullable id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat;
@property(readonly) MTLTextureType textureType;
@property(readonly) MTLPixelFormat pixelFormat;
@property(readonly) NSUInteger width;
@property(readonly) NSUInteger height;
@property(readonly) NSUInteger depth;
@property(readonly) NSUInteger mipmapLevelCount;
@property(readonly) NSUInteger arrayLength;
@property(readonly) NSUInteger sampleCount;
@property(readonly, getter=isFramebufferOnly) BOOL framebufferOnly;
@property(readonly) MTLTextureUsage usage;
@property(readonly) BOOL allowGPUOptimizedContents;
@property(readonly, getter=isShareable) BOOL shareable;
@property(readonly) MTLTextureSwizzleChannels swizzle;
@property(readonly, nullable) IOSurfaceRef iosurface;
@property(readonly) NSUInteger iosurfacePlane;
@property(readonly, nullable) id<MTLTexture> parentTexture;
@property(readonly) NSUInteger parentRelativeLevel;
@property(readonly) NSUInteger parentRelativeSlice;
@property(readonly, nullable) id<MTLBuffer> buffer;
@property(readonly) NSUInteger bufferOffset;
@property(readonly) NSUInteger bufferBytesPerRow;
@property(readonly, nullable) id<MTLResource> rootResource;
- (nullable MTLSharedTextureHandle *)newSharedTextureHandle NS_SWIFT_NAME(makeSharedTextureHandle());
@property(readonly) NSUInteger firstMipmapInTail;
@property(readonly) NSUInteger tailSizeInBytes;
@property(readonly) MTLTextureCompressionType compressionType;
@property(readonly) MTLResourceID gpuResourceID;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat textureType:(MTLTextureType)textureType levels:(NSRange)levelRange
    slices:(NSRange)sliceRange NS_REFINED_FOR_SWIFT;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat textureType:(MTLTextureType)textureType levels:(NSRange)levelRange
    slices:(NSRange)sliceRange swizzle:(MTLTextureSwizzleChannels)swizzle NS_REFINED_FOR_SWIFT;
- (nullable id<MTLTexture>)newTextureViewWithDescriptor:(MTLTextureViewDescriptor *)descriptor NS_SWIFT_NAME(makeTextureView(descriptor:));
@end
@protocol MTLSamplerState <NSObject>
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
@property(readonly) MTLResourceID gpuResourceID;
@end
@protocol MTLCommandQueue <NSObject>
- (nullable id<MTLCommandBuffer>)commandBufferWithDescriptor:(MTLCommandBufferDescriptor *)descriptor NS_SWIFT_NAME(makeCommandBuffer(descriptor:));
- (nullable id<MTLCommandBuffer>)commandBuffer;
- (nullable id<MTLCommandBuffer>)commandBufferWithUnretainedReferences;
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
- (void)addResidencySet:(id<MTLResidencySet>)residencySet NS_SWIFT_NAME(addResidencySet(_:));
- (void)addResidencySets:(id<MTLResidencySet> const[_Nonnull])residencySets count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)removeResidencySet:(id<MTLResidencySet>)residencySet NS_SWIFT_NAME(removeResidencySet(_:));
- (void)removeResidencySets:(id<MTLResidencySet> const[_Nonnull])residencySets count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)insertDebugCaptureBoundary;
@end
@protocol MTLCommandEncoder <NSObject>
- (void)endEncoding;
- (void)insertDebugSignpost:(NSString *)string NS_SWIFT_NAME(insertDebugSignpost(_:));
- (void)pushDebugGroup:(NSString *)string NS_SWIFT_NAME(pushDebugGroup(_:));
- (void)popDebugGroup;
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
@end
@protocol MTLRenderCommandEncoder <MTLCommandEncoder>
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount
    instanceCount:(NSUInteger)instanceCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount
    instanceCount:(NSUInteger)instanceCount baseInstance:(NSUInteger)baseInstance;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType indirectBuffer:(id<MTLBuffer>)indirectBuffer
    indirectBufferOffset:(NSUInteger)indirectBufferOffset;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType
    indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType
    indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset instanceCount:(NSUInteger)instanceCount;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType
    indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset instanceCount:(NSUInteger)instanceCount
    baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexType:(MTLIndexType)indexType indexBuffer:(id<MTLBuffer>)indexBuffer
    indexBufferOffset:(NSUInteger)indexBufferOffset indirectBuffer:(id<MTLBuffer>)indirectBuffer
    indirectBufferOffset:(NSUInteger)indirectBufferOffset;
@property(readonly) NSUInteger tileWidth;
@property(readonly) NSUInteger tileHeight;
- (void)waitForFence:(id<MTLFence>)fence beforeStages:(MTLRenderStages)stages;
- (void)updateFence:(id<MTLFence>)fence afterStages:(MTLRenderStages)stages;
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope afterStages:(MTLRenderStages)after beforeStages:(MTLRenderStages)before
    NS_SWIFT_NAME(memoryBarrier(scope:after:before:));
- (void)sampleCountersInBuffer:(id<MTLCounterSampleBuffer>)sampleBuffer atSampleIndex:(NSUInteger)sampleIndex withBarrier:(BOOL)barrier
    NS_SWIFT_NAME(sampleCounters(sampleBuffer:sampleIndex:barrier:));
- (void)memoryBarrierWithResources:(id<MTLResource> const[_Nonnull])resources count:(NSUInteger)count afterStages:(MTLRenderStages)after
    beforeStages:(MTLRenderStages)before NS_SWIFT_NAME(memoryBarrierWithResources:count:afterStages:beforeStages:);
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)pipelineState NS_SWIFT_NAME(setRenderPipelineState(_:));
- (void)setColorStoreAction:(MTLStoreAction)storeAction atIndex:(NSUInteger)colorAttachmentIndex NS_SWIFT_NAME(setColorStoreAction(_:index:));
- (void)setColorStoreActionOptions:(MTLStoreActionOptions)storeActionOptions atIndex:(NSUInteger)colorAttachmentIndex
    NS_SWIFT_NAME(setColorStoreActionOptions(_:index:));
- (void)setDepthStoreAction:(MTLStoreAction)storeAction NS_SWIFT_NAME(setDepthStoreAction(_:));
- (void)setDepthStoreActionOptions:(MTLStoreActionOptions)storeActionOptions NS_SWIFT_NAME(setDepthStoreActionOptions(_:));
- (void)setStencilStoreAction:(MTLStoreAction)storeAction NS_SWIFT_NAME(setStencilStoreAction(_:));
- (void)setStencilStoreActionOptions:(MTLStoreActionOptions)storeActionOptions NS_SWIFT_NAME(setStencilStoreActionOptions(_:));
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha;
- (void)setTriangleFillMode:(MTLTriangleFillMode)fillMode NS_SWIFT_NAME(setTriangleFillMode(_:));
- (void)setFrontFacingWinding:(MTLWinding)frontFacingWinding NS_SWIFT_NAME(setFrontFacing(_:));
- (void)setCullMode:(MTLCullMode)cullMode NS_SWIFT_NAME(setCullMode(_:));
- (void)setDepthStencilState:(nullable id<MTLDepthStencilState>)depthStencilState NS_SWIFT_NAME(setDepthStencilState(_:));
- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp NS_SWIFT_NAME(setDepthBias(_:slopeScale:clamp:));
- (void)setDepthClipMode:(MTLDepthClipMode)depthClipMode NS_SWIFT_NAME(setDepthClipMode(_:));
- (void)setStencilReferenceValue:(uint32_t)referenceValue NS_SWIFT_NAME(setStencilReferenceValue(_:));
- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue backReferenceValue:(uint32_t)backReferenceValue;
- (void)setViewport:(MTLViewport)viewport NS_SWIFT_NAME(setViewport(_:));
- (void)setScissorRect:(MTLScissorRect)rect NS_SWIFT_NAME(setScissorRect(_:));
- (void)setVisibilityResultMode:(MTLVisibilityResultMode)mode offset:(NSUInteger)offset NS_SWIFT_NAME(setVisibilityResultMode(_:offset:));
- (void)setThreadgroupMemoryLength:(NSUInteger)length offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setThreadgroupMemoryLength(_:offset:index:));
- (void)setViewports:(const MTLViewport[_Nonnull])viewports count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)setScissorRects:(const MTLScissorRect[_Nonnull])scissorRects count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)setVertexBuffer:(nullable id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setVertexBuffer(_:offset:index:));
- (void)setVertexBuffer:(nullable id<MTLBuffer>)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setVertexBuffer(_:offset:attributeStride:index:));
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index NS_SWIFT_NAME(setVertexBytes(_:length:index:));
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setVertexBytes(_:length:attributeStride:index:));
- (void)setVertexBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setVertexBufferOffset(_:index:));
- (void)setVertexBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setVertexBufferOffset(offset:attributeStride:index:));
- (void)setVertexTexture:(nullable id<MTLTexture>)texture atIndex:(NSUInteger)index NS_SWIFT_NAME(setVertexTexture(_:index:));
- (void)setVertexSamplerState:(nullable id<MTLSamplerState>)sampler atIndex:(NSUInteger)index NS_SWIFT_NAME(setVertexSamplerState(_:index:));
- (void)setVertexSamplerState:(nullable id<MTLSamplerState>)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp
    atIndex:(NSUInteger)index NS_SWIFT_NAME(setVertexSamplerState(_:lodMinClamp:lodMaxClamp:index:));
- (void)setVertexBuffers:(id<MTLBuffer> _Nullable const[_Nonnull])buffers offsets:(const NSUInteger[_Nonnull])offsets withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setVertexBuffers:(id<MTLBuffer> _Nullable const[_Nonnull])buffers offsets:(const NSUInteger[_Nonnull])offsets attributeStrides:(const NSUInteger[_Nonnull])strides
    withRange:(NSRange)range NS_SWIFT_NAME(setVertexBuffers:offsets:attributeStrides:withRange:);
- (void)setVertexTextures:(id<MTLTexture> _Nullable const[_Nonnull])textures withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setVertexSamplerStates:(id<MTLSamplerState> _Nullable const[_Nonnull])samplers withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setVertexSamplerStates:(id<MTLSamplerState> _Nullable const[_Nonnull])samplers lodMinClamps:(const float[_Nonnull])lodMinClamps
    lodMaxClamps:(const float[_Nonnull])lodMaxClamps withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setFragmentBuffer:(nullable id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setFragmentBuffer(_:offset:index:));
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index NS_SWIFT_NAME(setFragmentBytes(_:length:index:));
- (void)setFragmentBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setFragmentBufferOffset(_:index:));
- (void)setFragmentTexture:(nullable id<MTLTexture>)texture atIndex:(NSUInteger)index NS_SWIFT_NAME(setFragmentTexture(_:index:));
- (void)setFragmentSamplerState:(nullable id<MTLSamplerState>)sampler atIndex:(NSUInteger)index NS_SWIFT_NAME(setFragmentSamplerState(_:index:));
- (void)setFragmentSamplerState:(nullable id<MTLSamplerState>)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp
    atIndex:(NSUInteger)index NS_SWIFT_NAME(setFragmentSamplerState(_:lodMinClamp:lodMaxClamp:index:));
- (void)setFragmentBuffers:(id<MTLBuffer> _Nullable const[_Nonnull])buffers offsets:(const NSUInteger[_Nonnull])offsets withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setFragmentTextures:(id<MTLTexture> _Nullable const[_Nonnull])textures withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setFragmentSamplerStates:(id<MTLSamplerState> _Nullable const[_Nonnull])samplers withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setFragmentSamplerStates:(id<MTLSamplerState> _Nullable const[_Nonnull])samplers lodMinClamps:(const float[_Nonnull])lodMinClamps
    lodMaxClamps:(const float[_Nonnull])lodMaxClamps withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)useResource:(id<MTLResource>)resource usage:(MTLResourceUsage)usage stages:(MTLRenderStages)stages NS_SWIFT_NAME(useResource(_:usage:stages:));
- (void)useHeap:(id<MTLHeap>)heap stages:(MTLRenderStages)stages NS_SWIFT_NAME(useHeap(_:stages:));
- (void)useResources:(id<MTLResource> const[_Nonnull])resources count:(NSUInteger)count usage:(MTLResourceUsage)usage stages:(MTLRenderStages)stages NS_REFINED_FOR_SWIFT;
- (void)useHeaps:(id<MTLHeap> const[_Nonnull])heaps count:(NSUInteger)count stages:(MTLRenderStages)stages NS_REFINED_FOR_SWIFT;
- (void)useResource:(id<MTLResource>)resource usage:(MTLResourceUsage)usage NS_SWIFT_NAME(useResource(_:usage:));
- (void)useHeap:(id<MTLHeap>)heap NS_SWIFT_NAME(useHeap(_:));
- (void)useResources:(id<MTLResource> const[_Nonnull])resources count:(NSUInteger)count usage:(MTLResourceUsage)usage NS_REFINED_FOR_SWIFT;
- (void)useHeaps:(id<MTLHeap> const[_Nonnull])heaps count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer withRange:(NSRange)executionRange NS_REFINED_FOR_SWIFT;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer indirectBuffer:(id<MTLBuffer>)indirectRangeBuffer
    indirectBufferOffset:(NSUInteger)indirectBufferOffset NS_SWIFT_NAME(executeCommandsInBuffer(_:indirectBuffer:offset:));
@end
@protocol MTLParallelRenderCommandEncoder <MTLCommandEncoder>
- (nullable id<MTLRenderCommandEncoder>)renderCommandEncoder;
- (void)setColorStoreAction:(MTLStoreAction)storeAction atIndex:(NSUInteger)colorAttachmentIndex NS_SWIFT_NAME(setColorStoreAction(_:index:));
- (void)setColorStoreActionOptions:(MTLStoreActionOptions)storeActionOptions atIndex:(NSUInteger)colorAttachmentIndex
    NS_SWIFT_NAME(setColorStoreActionOptions(_:index:));
- (void)setDepthStoreAction:(MTLStoreAction)storeAction NS_SWIFT_NAME(setDepthStoreAction(_:));
- (void)setDepthStoreActionOptions:(MTLStoreActionOptions)storeActionOptions NS_SWIFT_NAME(setDepthStoreActionOptions(_:));
- (void)setStencilStoreAction:(MTLStoreAction)storeAction NS_SWIFT_NAME(setStencilStoreAction(_:));
- (void)setStencilStoreActionOptions:(MTLStoreActionOptions)storeActionOptions NS_SWIFT_NAME(setStencilStoreActionOptions(_:));
@end
@protocol MTLBlitCommandEncoder <MTLCommandEncoder>
- (void)generateMipmapsForTexture:(id<MTLTexture>)texture NS_SWIFT_NAME(generateMipmaps(for:));
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset toBuffer:(id<MTLBuffer>)destinationBuffer
    destinationOffset:(NSUInteger)destinationOffset size:(NSUInteger)size NS_SWIFT_NAME(copy(from:sourceOffset:to:destinationOffset:size:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture toTexture:(id<MTLTexture>)destinationTexture NS_SWIFT_NAME(copy(from:to:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    toTexture:(id<MTLTexture>)destinationTexture destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel
    sliceCount:(NSUInteger)sliceCount levelCount:(NSUInteger)levelCount
    NS_SWIFT_NAME(copy(from:sourceSlice:sourceLevel:to:destinationSlice:destinationLevel:sliceCount:levelCount:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture
    destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin
    NS_SWIFT_NAME(copy(from:sourceSlice:sourceLevel:sourceOrigin:sourceSize:to:destinationSlice:destinationLevel:destinationOrigin:));
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
    sourceBytesPerImage:(NSUInteger)sourceBytesPerImage sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture
    destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin
    NS_SWIFT_NAME(copy(from:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:to:destinationSlice:destinationLevel:destinationOrigin:));
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
    sourceBytesPerImage:(NSUInteger)sourceBytesPerImage sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture
    destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin
    options:(MTLBlitOption)options
    NS_SWIFT_NAME(copy(from:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:to:destinationSlice:destinationLevel:destinationOrigin:options:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toBuffer:(id<MTLBuffer>)destinationBuffer
    destinationOffset:(NSUInteger)destinationOffset destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
    destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
    NS_SWIFT_NAME(copy(from:sourceSlice:sourceLevel:sourceOrigin:sourceSize:to:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:));
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toBuffer:(id<MTLBuffer>)destinationBuffer
    destinationOffset:(NSUInteger)destinationOffset destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
    destinationBytesPerImage:(NSUInteger)destinationBytesPerImage options:(MTLBlitOption)options
    NS_SWIFT_NAME(copy(from:sourceSlice:sourceLevel:sourceOrigin:sourceSize:to:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:options:));
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture NS_SWIFT_NAME(optimizeContentsForGPUAccess(texture:));
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level
    NS_SWIFT_NAME(optimizeContentsForGPUAccess(texture:slice:level:));
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture NS_SWIFT_NAME(optimizeContentsForCPUAccess(texture:));
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level
    NS_SWIFT_NAME(optimizeContentsForCPUAccess(texture:slice:level:));
- (void)waitForFence:(id<MTLFence>)fence;
- (void)updateFence:(id<MTLFence>)fence;
- (void)sampleCountersInBuffer:(id<MTLCounterSampleBuffer>)sampleBuffer atSampleIndex:(NSUInteger)sampleIndex withBarrier:(BOOL)barrier
    NS_SWIFT_NAME(sampleCounters(sampleBuffer:sampleIndex:barrier:));
- (void)fillBuffer:(id<MTLBuffer>)buffer range:(NSRange)range value:(uint8_t)value NS_REFINED_FOR_SWIFT;
- (void)resetCommandsInBuffer:(id<MTLIndirectCommandBuffer>)buffer withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)copyIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)source sourceRange:(NSRange)sourceRange destination:(id<MTLIndirectCommandBuffer>)destination
    destinationIndex:(NSUInteger)destinationIndex NS_REFINED_FOR_SWIFT;
- (void)optimizeIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)resolveCounters:(id<MTLCounterSampleBuffer>)sampleBuffer inRange:(NSRange)range destinationBuffer:(id<MTLBuffer>)destinationBuffer
    destinationOffset:(NSUInteger)destinationOffset NS_SWIFT_NAME(resolveCounters:inRange:destinationBuffer:destinationOffset:);
@end
@protocol MTLComputeCommandEncoder <MTLCommandEncoder>
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state NS_SWIFT_NAME(setComputePipelineState(_:));
@property(readonly) MTLDispatchType dispatchType;
- (void)setBuffer:(nullable id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setBuffer(_:offset:index:));
- (void)setBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setBuffer(_:offset:attributeStride:index:));
- (void)setBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setBufferOffset(_:index:));
- (void)setBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index NS_SWIFT_NAME(setBufferOffset(offset:attributeStride:index:));
- (void)setBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index NS_SWIFT_NAME(setBytes(_:length:index:));
- (void)setBytes:(const void *)bytes length:(NSUInteger)length attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setBytes(_:length:attributeStride:index:));
- (void)setTexture:(nullable id<MTLTexture>)texture atIndex:(NSUInteger)index NS_SWIFT_NAME(setTexture(_:index:));
- (void)setSamplerState:(nullable id<MTLSamplerState>)sampler atIndex:(NSUInteger)index NS_SWIFT_NAME(setSamplerState(_:index:));
- (void)setSamplerState:(nullable id<MTLSamplerState>)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setSamplerState(_:lodMinClamp:lodMaxClamp:index:));
- (void)useResource:(id<MTLResource>)resource usage:(MTLResourceUsage)usage NS_SWIFT_NAME(useResource(_:usage:));
- (void)useHeap:(id<MTLHeap>)heap NS_SWIFT_NAME(useHeap(_:));
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index NS_SWIFT_NAME(setThreadgroupMemoryLength(_:index:));
- (void)setStageInRegion:(MTLRegion)region;
- (void)dispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup NS_SWIFT_NAME(dispatchThreads(_:threadsPerThreadgroup:));
- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
    NS_SWIFT_NAME(dispatchThreadgroups(_:threadsPerThreadgroup:));
- (void)dispatchThreadgroupsWithIndirectBuffer:(id<MTLBuffer>)indirectBuffer indirectBufferOffset:(NSUInteger)indirectBufferOffset
    threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)waitForFence:(id<MTLFence>)fence;
- (void)updateFence:(id<MTLFence>)fence;
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope NS_SWIFT_NAME(memoryBarrier(scope:));
- (void)sampleCountersInBuffer:(id<MTLCounterSampleBuffer>)sampleBuffer atSampleIndex:(NSUInteger)sampleIndex withBarrier:(BOOL)barrier
    NS_SWIFT_NAME(sampleCounters(sampleBuffer:sampleIndex:barrier:));
- (void)setBuffers:(id<MTLBuffer> _Nullable const[_Nonnull])buffers offsets:(const NSUInteger[_Nonnull])offsets withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setBuffers:(id<MTLBuffer> _Nullable const[_Nonnull])buffers offsets:(const NSUInteger[_Nonnull])offsets attributeStrides:(const NSUInteger[_Nonnull])strides
    withRange:(NSRange)range NS_SWIFT_NAME(setBuffers:offsets:attributeStrides:withRange:);
- (void)setTextures:(id<MTLTexture> _Nullable const[_Nonnull])textures withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setSamplerStates:(id<MTLSamplerState> _Nullable const[_Nonnull])samplers withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setSamplerStates:(id<MTLSamplerState> _Nullable const[_Nonnull])samplers lodMinClamps:(const float[_Nonnull])lodMinClamps lodMaxClamps:(const float[_Nonnull])lodMaxClamps
    withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)useResources:(id<MTLResource> const[_Nonnull])resources count:(NSUInteger)count usage:(MTLResourceUsage)usage NS_REFINED_FOR_SWIFT;
- (void)useHeaps:(id<MTLHeap> const[_Nonnull])heaps count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)memoryBarrierWithResources:(id<MTLResource> const[_Nonnull])resources count:(NSUInteger)count NS_SWIFT_NAME(__memoryBarrier(resources:count:));
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer withRange:(NSRange)executionRange NS_REFINED_FOR_SWIFT;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)indirectCommandBuffer indirectBuffer:(id<MTLBuffer>)indirectRangeBuffer
    indirectBufferOffset:(NSUInteger)indirectBufferOffset NS_SWIFT_NAME(executeCommandsInBuffer(_:indirectBuffer:offset:));
@end
@protocol MTLDepthStencilState <NSObject>
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
@end
@protocol MTLRenderPipelineState <MTLAllocation, NSObject>
@property(readonly) BOOL supportIndirectCommandBuffers;
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
@property(readonly) MTLResourceID gpuResourceID;
@property(readonly) NSUInteger maxTotalThreadsPerThreadgroup;
@end
@protocol MTLComputePipelineState <MTLAllocation, NSObject>
@property(readonly) BOOL supportIndirectCommandBuffers;
@property(readonly) id<MTLDevice> device;
@property(readonly) MTLResourceID gpuResourceID;
@property(readonly, nullable) NSString *label;
@property(readonly) NSUInteger maxTotalThreadsPerThreadgroup;
@property(readonly) NSUInteger threadExecutionWidth;
@property(readonly) NSUInteger staticThreadgroupMemoryLength;
@end
@protocol MTLLibrary <NSObject>
@property(readonly) MTLLibraryType type;
@property(readonly) NSArray<NSString *> *functionNames;
- (nullable id<MTLFunction>)newFunctionWithName:(NSString *)functionName;
- (void)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)constantValues
    completionHandler:(void (^)(id<MTLFunction> _Nullable function, NSError *_Nullable error))completionHandler;
- (nullable id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)constantValues error:(NSError **)error;
- (void)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor
    completionHandler:(void (^)(id<MTLFunction> _Nullable function, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(makeFunction(descriptor:completionHandler:));
- (nullable id<MTLFunction>)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(makeFunction(descriptor:));
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
@end
@protocol MTLFunction <NSObject>
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
@property(readonly) MTLFunctionType functionType;
@property(readonly) NSString *name;
@property(readonly) MTLFunctionOptions options;
@property(readonly) MTLPatchType patchType;
@property(readonly) NSInteger patchControlPointCount;
@property(readonly, nullable) NSArray<MTLVertexAttribute *> *vertexAttributes;
@property(readonly, nullable) NSArray<MTLAttribute *> *stageInputAttributes;
@property(readonly) NSDictionary<NSString *,MTLFunctionConstant *> *functionConstantsDictionary;
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)bufferIndex NS_SWIFT_NAME(makeArgumentEncoder(bufferIndex:));
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)bufferIndex reflection:(MTLAutoreleasedArgument *_Nullable)reflection
    NS_SWIFT_NAME(makeArgumentEncoder(bufferIndex:reflection:));
@end
@protocol MTLArgumentEncoder <NSObject>
- (void)setArgumentBuffer:(nullable id<MTLBuffer>)argumentBuffer offset:(NSUInteger)offset NS_SWIFT_NAME(setArgumentBuffer(_:offset:));
- (void)setArgumentBuffer:(nullable id<MTLBuffer>)argumentBuffer startOffset:(NSUInteger)startOffset arrayElement:(NSUInteger)arrayElement
    NS_SWIFT_NAME(setArgumentBuffer(_:startOffset:arrayElement:));
@property(readonly) NSUInteger encodedLength;
- (void)setBuffer:(nullable id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setBuffer(_:offset:index:));
- (void)setTexture:(nullable id<MTLTexture>)texture atIndex:(NSUInteger)index NS_SWIFT_NAME(setTexture(_:index:));
- (void)setSamplerState:(nullable id<MTLSamplerState>)sampler atIndex:(NSUInteger)index NS_SWIFT_NAME(setSamplerState(_:index:));
- (void)setRenderPipelineState:(nullable id<MTLRenderPipelineState>)pipeline atIndex:(NSUInteger)index NS_SWIFT_NAME(setRenderPipelineState(_:index:));
- (void)setComputePipelineState:(nullable id<MTLComputePipelineState>)pipeline atIndex:(NSUInteger)index NS_SWIFT_NAME(setComputePipelineState(_:index:));
- (void)setIndirectCommandBuffer:(nullable id<MTLIndirectCommandBuffer>)indirectCommandBuffer atIndex:(NSUInteger)index NS_SWIFT_NAME(setIndirectCommandBuffer(_:index:));
- (void)setIndirectCommandBuffers:(id<MTLIndirectCommandBuffer> _Nullable const[_Nonnull])buffers withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void *)constantDataAtIndex:(NSUInteger)index NS_SWIFT_NAME(constantData(at:));
- (nullable id<MTLArgumentEncoder>)newArgumentEncoderForBufferAtIndex:(NSUInteger)index NS_SWIFT_NAME(makeArgumentEncoderForBuffer(atIndex:));
@property(readonly) NSUInteger alignment;
@property(copy, nullable) NSString *label;
@property(readonly) id<MTLDevice> device;
- (void)setBuffers:(id<MTLBuffer> _Nullable const[_Nonnull])buffers offsets:(const NSUInteger[_Nonnull])offsets withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setTextures:(id<MTLTexture> _Nullable const[_Nonnull])textures withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setSamplerStates:(id<MTLSamplerState> _Nullable const[_Nonnull])samplers withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setRenderPipelineStates:(id<MTLRenderPipelineState> _Nullable const[_Nonnull])pipelines withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setComputePipelineStates:(id<MTLComputePipelineState> _Nullable const[_Nonnull])pipelines withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
@end
@protocol MTLDrawable <NSObject>
@property(readonly) NSUInteger drawableID;
- (void)present;
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration NS_SWIFT_NAME(present(afterMinimumDuration:));
- (void)presentAtTime:(CFTimeInterval)presentationTime;
- (void)addPresentedHandler:(MTLDrawablePresentedHandler)block NS_SWIFT_NAME(addPresentedHandler(_:));
@property(readonly) CFTimeInterval presentedTime;
@end
@protocol MTLCommandBuffer <NSObject>
- (void)useResidencySet:(id<MTLResidencySet>)residencySet NS_SWIFT_NAME(useResidencySet(_:));
- (void)useResidencySets:(id<MTLResidencySet> const[_Nonnull])residencySets count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)encodeWaitForEvent:(id<MTLEvent>)event value:(uint64_t)value NS_SWIFT_NAME(encodeWaitForEvent(_:value:));
- (void)encodeSignalEvent:(id<MTLEvent>)event value:(uint64_t)value NS_SWIFT_NAME(encodeSignalEvent(_:value:));
- (void)presentDrawable:(id<MTLDrawable>)drawable NS_SWIFT_NAME(present(_:));
- (void)presentDrawable:(id<MTLDrawable>)drawable atTime:(CFTimeInterval)presentationTime NS_SWIFT_NAME(present(_:atTime:));
- (void)presentDrawable:(id<MTLDrawable>)drawable afterMinimumDuration:(CFTimeInterval)duration NS_SWIFT_NAME(present(_:afterMinimumDuration:));
- (void)addScheduledHandler:(MTLCommandBufferHandler)block NS_SWIFT_NAME(addScheduledHandler(_:));
- (void)addCompletedHandler:(MTLCommandBufferHandler)block NS_SWIFT_NAME(addCompletedHandler(_:));
- (void)enqueue;
- (void)commit;
- (void)waitUntilScheduled;
- (void)waitUntilCompleted;
@property(readonly) MTLCommandBufferStatus status;
- (nullable id<MTLRenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor;
- (nullable id<MTLParallelRenderCommandEncoder>)parallelRenderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor;
- (nullable id<MTLComputeCommandEncoder>)computeCommandEncoderWithDescriptor:(MTLComputePassDescriptor *)computePassDescriptor
    NS_SWIFT_NAME(makeComputeCommandEncoder(descriptor:));
- (nullable id<MTLComputeCommandEncoder>)computeCommandEncoder;
- (nullable id<MTLComputeCommandEncoder>)computeCommandEncoderWithDispatchType:(MTLDispatchType)dispatchType NS_SWIFT_NAME(makeComputeCommandEncoder(dispatchType:));
- (nullable id<MTLBlitCommandEncoder>)blitCommandEncoder;
- (nullable id<MTLBlitCommandEncoder>)blitCommandEncoderWithDescriptor:(MTLBlitPassDescriptor *)blitPassDescriptor NS_SWIFT_NAME(makeBlitCommandEncoder(descriptor:));
@property(copy, nullable) NSString *label;
@property(readonly) id<MTLCommandQueue> commandQueue;
@property(readonly) id<MTLDevice> device;
- (void)pushDebugGroup:(NSString *)string NS_SWIFT_NAME(pushDebugGroup(_:));
- (void)popDebugGroup;
@property(readonly, nullable) NSError *error;
@property(readonly) MTLCommandBufferErrorOption errorOptions;
@property(readonly) CFTimeInterval kernelStartTime;
@property(readonly) CFTimeInterval kernelEndTime;
@property(readonly) CFTimeInterval GPUStartTime;
@property(readonly) CFTimeInterval GPUEndTime;
@property(readonly) BOOL retainedReferences;
@end
@protocol MTLFence <NSObject>
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
@end
@protocol MTLEvent <NSObject>
@property(readonly, nullable) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
@end
@protocol MTLSharedEvent <MTLEvent>
@property uint64_t signaledValue;
- (void)notifyListener:(MTLSharedEventListener *)listener atValue:(uint64_t)value block:(MTLSharedEventNotificationBlock)block
    NS_SWIFT_NAME(notify(_:atValue:block:));
- (MTLSharedEventHandle *)newSharedEventHandle NS_SWIFT_NAME(makeSharedEventHandle());
- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)milliseconds NS_SWIFT_NAME(wait(untilSignaledValue:timeoutMS:));
@end
@protocol MTLCaptureScope <NSObject>
- (void)beginScope NS_SWIFT_NAME(begin());
- (void)endScope NS_SWIFT_NAME(end());
@property(copy, nullable) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) id<MTLCommandQueue> commandQueue;
@end
@protocol MTLBinding <NSObject>
@property(readonly) NSString *name;
@property(readonly) MTLBindingType type;
@property(readonly) NSUInteger index;
@property(readonly) MTLBindingAccess access;
@property(readonly, getter=isUsed) BOOL used;
@property(readonly, getter=isArgument) BOOL argument;
@end
@protocol MTLBufferBinding <MTLBinding>
@property(readonly) NSUInteger bufferAlignment;
@property(readonly) NSUInteger bufferDataSize;
@property(readonly) MTLDataType bufferDataType;
@property(readonly, nullable) MTLStructType *bufferStructType;
@property(readonly, nullable) MTLPointerType *bufferPointerType;
@end
@protocol MTLTextureBinding <MTLBinding>
@property(readonly) MTLTextureType textureType;
@property(readonly) MTLDataType textureDataType;
@property(readonly, getter=isDepthTexture) BOOL depthTexture;
@property(readonly) NSUInteger arrayLength;
@end
@protocol MTLThreadgroupBinding <MTLBinding>
@property(readonly) NSUInteger threadgroupMemoryAlignment;
@property(readonly) NSUInteger threadgroupMemoryDataSize;
@end
@protocol MTLCommandBufferEncoderInfo <NSObject>
@property(readonly) NSString *label;
@property(readonly) NSArray<NSString *> *debugSignposts;
@property(readonly) MTLCommandEncoderErrorState errorState;
@end
@protocol MTLFunctionLogDebugLocation <NSObject>
@property(readonly, nullable) NSString *functionName;
@property(readonly, nullable) NSURL *URL;
@property(readonly) NSUInteger line;
@property(readonly) NSUInteger column;
@end
@protocol MTLFunctionLog <NSObject>
@property(readonly) MTLFunctionLogType type;
@property(readonly, nullable) id<MTLFunctionLogDebugLocation> debugLocation;
@property(readonly, nullable) NSString *encoderLabel;
@property(readonly, nullable) id<MTLFunction> function;
@end
@protocol MTLCounter <NSObject>
@property(copy, readonly) NSString *name;
@end
@protocol MTLCounterSet <NSObject>
@property(copy, readonly) NSString *name;
@property(copy, readonly) NSArray<id<MTLCounter>> *counters;
@end
@protocol MTLCounterSampleBuffer <NSObject>
@property(readonly) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly) NSUInteger sampleCount;
- (NSData *)resolveCounterRange:(NSRange)range NS_SWIFT_NAME(resolveCounterRange:);
@end
@protocol MTLResidencySet <NSObject>
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
@property(readonly) uint64_t allocatedSize;
- (void)requestResidency;
- (void)endResidency;
- (void)addAllocation:(id<MTLAllocation>)allocation NS_SWIFT_NAME(addAllocation(_:));
- (void)addAllocations:(id<MTLAllocation> const[_Nonnull])allocations count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)removeAllocation:(id<MTLAllocation>)allocation NS_SWIFT_NAME(removeAllocation(_:));
- (void)removeAllocations:(id<MTLAllocation> const[_Nonnull])allocations count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (void)removeAllAllocations;
- (BOOL)containsAllocation:(id<MTLAllocation>)anAllocation NS_SWIFT_NAME(containsAllocation(_:));
@property(copy, readonly) NSArray<id<MTLAllocation>> *allAllocations;
@property(readonly) NSUInteger allocationCount;
- (void)commit;
@end
@protocol MTLIndirectCommandBuffer <MTLResource>
@property(readonly) NSUInteger size;
@property(readonly) MTLResourceID gpuResourceID;
- (void)resetWithRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (id<MTLIndirectRenderCommand>)indirectRenderCommandAtIndex:(NSUInteger)commandIndex NS_SWIFT_NAME(indirectRenderCommandAt(_:));
- (id<MTLIndirectComputeCommand>)indirectComputeCommandAtIndex:(NSUInteger)commandIndex NS_SWIFT_NAME(indirectComputeCommandAt(_:));
@end
@protocol MTLIndirectRenderCommand <NSObject>
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)pipelineState NS_SWIFT_NAME(setRenderPipelineState(_:));
- (void)setVertexBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setVertexBuffer(_:offset:at:));
- (void)setVertexBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setVertexBuffer(_:offset:attributeStride:at:));
- (void)setFragmentBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setFragmentBuffer(_:offset:at:));
- (void)setDepthStencilState:(nullable id<MTLDepthStencilState>)depthStencilState NS_SWIFT_NAME(setDepthStencilState(_:));
- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp NS_SWIFT_NAME(setDepthBias(_:slopeScale:clamp:));
- (void)setDepthClipMode:(MTLDepthClipMode)depthClipMode NS_SWIFT_NAME(setDepthClipMode(_:));
- (void)setCullMode:(MTLCullMode)cullMode NS_SWIFT_NAME(setCullMode(_:));
- (void)setFrontFacingWinding:(MTLWinding)frontFacingWinding NS_SWIFT_NAME(setFrontFacing(_:));
- (void)setTriangleFillMode:(MTLTriangleFillMode)fillMode NS_SWIFT_NAME(setTriangleFillMode(_:));
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount
    instanceCount:(NSUInteger)instanceCount baseInstance:(NSUInteger)baseInstance;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType
    indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset instanceCount:(NSUInteger)instanceCount
    baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance;
- (void)setBarrier;
- (void)clearBarrier;
- (void)reset;
@end
@protocol MTLIndirectComputeCommand <NSObject>
- (void)setComputePipelineState:(id<MTLComputePipelineState>)pipelineState NS_SWIFT_NAME(setComputePipelineState(_:));
- (void)setKernelBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index NS_SWIFT_NAME(setKernelBuffer(_:offset:at:));
- (void)setKernelBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
    NS_SWIFT_NAME(setKernelBuffer(_:offset:attributeStride:at:));
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index NS_SWIFT_NAME(setThreadgroupMemoryLength(_:index:));
- (void)setStageInRegion:(MTLRegion)region;
- (void)concurrentDispatchThreadgroups:(MTLSize)threadgroupsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
    NS_SWIFT_NAME(concurrentDispatchThreadgroups(_:threadsPerThreadgroup:));
- (void)concurrentDispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
    NS_SWIFT_NAME(concurrentDispatchThreads(_:threadsPerThreadgroup:));
- (void)setBarrier;
- (void)clearBarrier;
- (void)reset;
@end
@protocol MTLBinaryArchive <NSObject>
@property(readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
- (BOOL)addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(addComputePipelineFunctions(descriptor:));
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(addRenderPipelineFunctions(descriptor:));
- (BOOL)addFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor library:(id<MTLLibrary>)library error:(NSError **)error NS_SWIFT_NAME(addFunction(descriptor:library:));
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(serialize(to:));
@end
@protocol MTLIOScratchBuffer <NSObject>
@property(readonly) id<MTLBuffer> buffer;
@end
@protocol MTLIOScratchBufferAllocator <NSObject>
- (nullable id<MTLIOScratchBuffer>)newScratchBufferWithMinimumSize:(NSUInteger)minimumSize NS_SWIFT_NAME(makeScratchBuffer(minimumSize:));
@end
@protocol MTLIOFileHandle <NSObject>
@property(copy, nullable) NSString *label;
@end
@protocol MTLIOCommandQueue <NSObject>
- (void)enqueueBarrier;
- (id<MTLIOCommandBuffer>)commandBuffer NS_SWIFT_NAME(makeCommandBuffer());
- (id<MTLIOCommandBuffer>)commandBufferWithUnretainedReferences NS_SWIFT_NAME(makeCommandBufferWithUnretainedReferences());
@property(copy, nullable) NSString *label;
@end
typedef void (^MTLIOCommandBufferHandler)(id<MTLIOCommandBuffer> commandBuffer);
@protocol MTLIOCommandBuffer <NSObject>
- (void)addCompletedHandler:(MTLIOCommandBufferHandler)block NS_SWIFT_NAME(addCompletedHandler(_:));
- (void)loadBytes:(void *)pointer size:(NSUInteger)size sourceHandle:(id<MTLIOFileHandle>)sourceHandle sourceHandleOffset:(NSUInteger)sourceHandleOffset
    NS_SWIFT_NAME(loadBytes(_:size:sourceHandle:sourceHandleOffset:));
- (void)loadBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset size:(NSUInteger)size sourceHandle:(id<MTLIOFileHandle>)sourceHandle
    sourceHandleOffset:(NSUInteger)sourceHandleOffset NS_SWIFT_NAME(load(_:offset:size:sourceHandle:sourceHandleOffset:));
- (void)loadTexture:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level size:(MTLSize)size sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
    sourceBytesPerImage:(NSUInteger)sourceBytesPerImage destinationOrigin:(MTLOrigin)destinationOrigin sourceHandle:(id<MTLIOFileHandle>)sourceHandle
    sourceHandleOffset:(NSUInteger)sourceHandleOffset
    NS_SWIFT_NAME(load(_:slice:level:size:sourceBytesPerRow:sourceBytesPerImage:destinationOrigin:sourceHandle:sourceHandleOffset:));
- (void)copyStatusToBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset NS_SWIFT_NAME(copyStatus(buffer:offset:));
- (void)commit;
- (void)waitUntilCompleted;
- (void)tryCancel;
- (void)addBarrier;
- (void)pushDebugGroup:(NSString *)string NS_SWIFT_NAME(pushDebugGroup(_:));
- (void)popDebugGroup;
- (void)enqueue;
- (void)waitForEvent:(id<MTLSharedEvent>)event value:(uint64_t)value NS_SWIFT_NAME(waitForEvent(_:value:));
- (void)signalEvent:(id<MTLSharedEvent>)event value:(uint64_t)value NS_SWIFT_NAME(signalEvent(_:value:));
@property(copy, nullable) NSString *label;
@property(readonly) MTLIOStatus status;
@property(readonly, nullable) NSError *error;
@end
NS_ASSUME_NONNULL_END
#endif
