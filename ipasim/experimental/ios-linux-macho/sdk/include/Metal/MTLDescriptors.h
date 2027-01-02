// Metal's classes: what an app fills in or is told, from Apple's documentation.
#ifndef MTLDESCRIPTORS_H
#define MTLDESCRIPTORS_H
#import <Metal/MTLTypes.h>
NS_ASSUME_NONNULL_BEGIN
@class MTLArchitecture, MTLTextureDescriptor, MTLSamplerDescriptor, MTLHeapDescriptor, MTLRenderPassAttachmentDescriptor, MTLRenderPassColorAttachmentDescriptor, MTLRenderPassDepthAttachmentDescriptor, MTLRenderPassStencilAttachmentDescriptor, MTLRenderPassColorAttachmentDescriptorArray, MTLRenderPassSampleBufferAttachmentDescriptor, MTLRenderPassSampleBufferAttachmentDescriptorArray, MTLRenderPassDescriptor, MTLPipelineBufferDescriptor, MTLPipelineBufferDescriptorArray, MTLVertexBufferLayoutDescriptor, MTLVertexBufferLayoutDescriptorArray, MTLVertexAttributeDescriptor, MTLVertexAttributeDescriptorArray, MTLVertexDescriptor, MTLRenderPipelineColorAttachmentDescriptor, MTLRenderPipelineColorAttachmentDescriptorArray, MTLRenderPipelineDescriptor, MTLBufferLayoutDescriptor, MTLBufferLayoutDescriptorArray, MTLAttributeDescriptor, MTLAttributeDescriptorArray, MTLStageInputOutputDescriptor, MTLComputePipelineDescriptor, MTLStencilDescriptor, MTLDepthStencilDescriptor, MTLFunctionConstantValues, MTLFunctionConstant, MTLFunctionDescriptor, MTLCompileOptions, MTLVertexAttribute, MTLAttribute, MTLType, MTLStructMember, MTLStructType, MTLArrayType, MTLPointerType, MTLTextureReferenceType, MTLArgument, MTLArgumentDescriptor, MTLRenderPipelineReflection, MTLComputePipelineReflection, MTLCaptureDescriptor, MTLCaptureManager, MTLCommandBufferDescriptor, MTLCommandQueueDescriptor, MTLSharedEventHandle, MTLSharedEventListener, MTLSharedTextureHandle, MTLCounterSampleBufferDescriptor, MTLBlitPassSampleBufferAttachmentDescriptor, MTLBlitPassSampleBufferAttachmentDescriptorArray, MTLBlitPassDescriptor, MTLComputePassSampleBufferAttachmentDescriptor, MTLComputePassSampleBufferAttachmentDescriptorArray, MTLComputePassDescriptor, MTLResidencySetDescriptor, MTLIndirectCommandBufferDescriptor, MTLBinaryArchiveDescriptor, MTLIOCommandQueueDescriptor, MTLTextureViewDescriptor;
@protocol MTLAllocation, MTLDevice, MTLResource, MTLHeap, MTLBuffer, MTLTexture, MTLSamplerState, MTLCommandQueue, MTLCommandEncoder, MTLRenderCommandEncoder, MTLParallelRenderCommandEncoder, MTLBlitCommandEncoder, MTLComputeCommandEncoder, MTLDepthStencilState, MTLRenderPipelineState, MTLComputePipelineState, MTLLibrary, MTLFunction, MTLArgumentEncoder, MTLDrawable, MTLCommandBuffer, MTLFence, MTLEvent, MTLSharedEvent, MTLCaptureScope, MTLBinding, MTLBufferBinding, MTLTextureBinding, MTLThreadgroupBinding, MTLCommandBufferEncoderInfo, MTLFunctionLogDebugLocation, MTLFunctionLog, MTLCounter, MTLCounterSet, MTLCounterSampleBuffer, MTLResidencySet, MTLIndirectCommandBuffer, MTLIndirectRenderCommand, MTLIndirectComputeCommand, MTLBinaryArchive, MTLIOCommandQueue, MTLIOCommandBuffer, MTLIOFileHandle, MTLIOScratchBuffer, MTLIOScratchBufferAllocator;
@interface MTLArchitecture : NSObject <NSCopying>
@property(readonly) NSString *name;
@end
@interface MTLTextureDescriptor : NSObject <NSCopying>
+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat width:(NSUInteger)width height:(NSUInteger)height
    mipmapped:(BOOL)mipmapped;
+ (MTLTextureDescriptor *)textureCubeDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat size:(NSUInteger)size mipmapped:(BOOL)mipmapped;
+ (MTLTextureDescriptor *)textureBufferDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat width:(NSUInteger)width
    resourceOptions:(MTLResourceOptions)resourceOptions usage:(MTLTextureUsage)usage NS_SWIFT_NAME(textureBufferDescriptor(with:width:resourceOptions:usage:));
@property MTLTextureType textureType;
@property MTLPixelFormat pixelFormat;
@property NSUInteger width;
@property NSUInteger height;
@property NSUInteger depth;
@property NSUInteger mipmapLevelCount;
@property NSUInteger sampleCount;
@property NSUInteger arrayLength;
@property MTLResourceOptions resourceOptions;
@property MTLCPUCacheMode cpuCacheMode;
@property MTLStorageMode storageMode;
@property MTLHazardTrackingMode hazardTrackingMode;
@property BOOL allowGPUOptimizedContents;
@property MTLTextureUsage usage;
@property MTLTextureSwizzleChannels swizzle;
@property MTLTextureCompressionType compressionType;
@end
@interface MTLSamplerDescriptor : NSObject <NSCopying>
@property BOOL normalizedCoordinates;
@property MTLSamplerAddressMode rAddressMode;
@property MTLSamplerAddressMode sAddressMode;
@property MTLSamplerAddressMode tAddressMode;
@property MTLSamplerBorderColor borderColor;
@property MTLSamplerMinMagFilter minFilter;
@property MTLSamplerMinMagFilter magFilter;
@property MTLSamplerMipFilter mipFilter;
@property float lodMinClamp;
@property float lodMaxClamp;
@property float lodBias;
@property BOOL lodAverage;
@property NSUInteger maxAnisotropy;
@property MTLCompareFunction compareFunction;
@property BOOL supportArgumentBuffers;
@property(copy, nullable) NSString *label;
@end
@interface MTLHeapDescriptor : NSObject <NSCopying>
@property MTLHeapType type;
@property MTLStorageMode storageMode;
@property MTLCPUCacheMode cpuCacheMode;
@property MTLHazardTrackingMode hazardTrackingMode;
@property MTLResourceOptions resourceOptions;
@property NSUInteger size;
@end
@interface MTLRenderPassAttachmentDescriptor : NSObject <NSCopying>
@property(strong, nullable) id<MTLTexture> texture;
@property NSUInteger level;
@property NSUInteger slice;
@property NSUInteger depthPlane;
@property MTLLoadAction loadAction;
@property MTLStoreAction storeAction;
@property MTLStoreActionOptions storeActionOptions;
@property(strong, nullable) id<MTLTexture> resolveTexture;
@property NSUInteger resolveLevel;
@property NSUInteger resolveSlice;
@property NSUInteger resolveDepthPlane;
@end
@interface MTLRenderPassColorAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property MTLClearColor clearColor;
@end
@interface MTLRenderPassDepthAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property double clearDepth;
@property MTLMultisampleDepthResolveFilter depthResolveFilter;
@end
@interface MTLRenderPassStencilAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property MTLMultisampleStencilResolveFilter stencilResolveFilter;
@property uint32_t clearStencil;
@end
@interface MTLRenderPassColorAttachmentDescriptorArray : NSObject
- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLRenderPassColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
@end
@interface MTLRenderPassSampleBufferAttachmentDescriptor : NSObject <NSCopying>
@property(strong, nullable) id<MTLCounterSampleBuffer> sampleBuffer;
@property NSUInteger startOfVertexSampleIndex;
@property NSUInteger endOfVertexSampleIndex;
@property NSUInteger startOfFragmentSampleIndex;
@property NSUInteger endOfFragmentSampleIndex;
@end
@interface MTLRenderPassSampleBufferAttachmentDescriptorArray : NSObject
- (MTLRenderPassSampleBufferAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLRenderPassSampleBufferAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
@end
@interface MTLRenderPassDescriptor : NSObject <NSCopying>
@property(readonly) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@property(copy, null_resettable) MTLRenderPassDepthAttachmentDescriptor *depthAttachment;
@property(copy, null_resettable) MTLRenderPassStencilAttachmentDescriptor *stencilAttachment;
@property(strong, nullable) id<MTLBuffer> visibilityResultBuffer;
@property NSUInteger renderTargetArrayLength;
@property NSUInteger renderTargetWidth;
@property NSUInteger renderTargetHeight;
@property NSUInteger threadgroupMemoryLength;
@property NSUInteger tileWidth;
@property NSUInteger tileHeight;
@property NSUInteger defaultRasterSampleCount;
@property(readonly) MTLRenderPassSampleBufferAttachmentDescriptorArray *sampleBufferAttachments;
+ (MTLRenderPassDescriptor *)renderPassDescriptor;
- (void)setSamplePositions:(const MTLSamplePosition *)positions count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
- (NSUInteger)getSamplePositions:(nullable MTLSamplePosition *)positions count:(NSUInteger)count NS_REFINED_FOR_SWIFT;
@end
@interface MTLPipelineBufferDescriptor : NSObject <NSCopying>
@property MTLMutability mutability;
@end
@interface MTLPipelineBufferDescriptorArray : NSObject
- (MTLPipelineBufferDescriptor *)objectAtIndexedSubscript:(NSUInteger)bufferIndex;
- (void)setObject:(MTLPipelineBufferDescriptor *)buffer atIndexedSubscript:(NSUInteger)bufferIndex;
@end
@interface MTLVertexBufferLayoutDescriptor : NSObject <NSCopying>
@property MTLVertexStepFunction stepFunction;
@property NSUInteger stepRate;
@property NSUInteger stride;
@end
@interface MTLVertexBufferLayoutDescriptorArray : NSObject
- (MTLVertexBufferLayoutDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLVertexBufferLayoutDescriptor *)bufferDesc atIndexedSubscript:(NSUInteger)index;
@end
@interface MTLVertexAttributeDescriptor : NSObject <NSCopying>
@property MTLVertexFormat format;
@property NSUInteger offset;
@property NSUInteger bufferIndex;
@end
@interface MTLVertexAttributeDescriptorArray : NSObject
- (MTLVertexAttributeDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLVertexAttributeDescriptor *)attributeDesc atIndexedSubscript:(NSUInteger)index;
@end
@interface MTLVertexDescriptor : NSObject <NSCopying>
- (void)reset;
@property(readonly) MTLVertexAttributeDescriptorArray *attributes;
@property(readonly) MTLVertexBufferLayoutDescriptorArray *layouts;
+ (MTLVertexDescriptor *)vertexDescriptor;
@end
@interface MTLRenderPipelineColorAttachmentDescriptor : NSObject <NSCopying>
@property MTLPixelFormat pixelFormat;
@property MTLColorWriteMask writeMask;
@property(getter=isBlendingEnabled) BOOL blendingEnabled;
@property MTLBlendOperation alphaBlendOperation;
@property MTLBlendOperation rgbBlendOperation;
@property MTLBlendFactor destinationAlphaBlendFactor;
@property MTLBlendFactor destinationRGBBlendFactor;
@property MTLBlendFactor sourceAlphaBlendFactor;
@property MTLBlendFactor sourceRGBBlendFactor;
@end
@interface MTLRenderPipelineColorAttachmentDescriptorArray : NSObject
- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLRenderPipelineColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
@end
@interface MTLRenderPipelineDescriptor : NSObject <NSCopying>
@property(copy, nullable) NSString *label;
@property(strong, nullable) id<MTLFunction> vertexFunction;
@property(strong, nullable) id<MTLFunction> fragmentFunction;
@property(copy, nullable) MTLVertexDescriptor *vertexDescriptor;
@property(readonly) MTLPipelineBufferDescriptorArray *vertexBuffers;
@property(readonly) MTLPipelineBufferDescriptorArray *fragmentBuffers;
- (void)reset;
@property(readonly) MTLRenderPipelineColorAttachmentDescriptorArray *colorAttachments;
@property MTLPixelFormat depthAttachmentPixelFormat;
@property MTLPixelFormat stencilAttachmentPixelFormat;
@property(getter=isAlphaToCoverageEnabled) BOOL alphaToCoverageEnabled;
@property(getter=isAlphaToOneEnabled) BOOL alphaToOneEnabled;
@property(getter=isRasterizationEnabled) BOOL rasterizationEnabled;
@property MTLPrimitiveTopologyClass inputPrimitiveTopology;
@property NSUInteger rasterSampleCount;
@property NSUInteger sampleCount;
@property BOOL supportIndirectCommandBuffers;
@property(copy, nullable) NSArray<id<MTLBinaryArchive>> *binaryArchives;
@end
@interface MTLBufferLayoutDescriptor : NSObject <NSCopying>
@property NSUInteger stride;
@property MTLStepFunction stepFunction;
@property NSUInteger stepRate;
@end
@interface MTLBufferLayoutDescriptorArray : NSObject
- (MTLBufferLayoutDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLBufferLayoutDescriptor *)bufferDesc atIndexedSubscript:(NSUInteger)index;
@end
@interface MTLAttributeDescriptor : NSObject <NSCopying>
@property NSUInteger bufferIndex;
@property NSUInteger offset;
@property MTLAttributeFormat format;
@end
@interface MTLAttributeDescriptorArray : NSObject
- (MTLAttributeDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLAttributeDescriptor *)attributeDesc atIndexedSubscript:(NSUInteger)index;
@end
@interface MTLStageInputOutputDescriptor : NSObject <NSCopying>
@property(readonly) MTLAttributeDescriptorArray *attributes;
@property(readonly) MTLBufferLayoutDescriptorArray *layouts;
@property NSUInteger indexBufferIndex;
@property MTLIndexType indexType;
- (void)reset;
+ (MTLStageInputOutputDescriptor *)stageInputOutputDescriptor;
@end
@interface MTLComputePipelineDescriptor : NSObject <NSCopying>
@property(strong, nullable) id<MTLFunction> computeFunction;
@property BOOL threadGroupSizeIsMultipleOfThreadExecutionWidth;
@property NSUInteger maxTotalThreadsPerThreadgroup;
@property(copy, nullable) MTLStageInputOutputDescriptor *stageInputDescriptor;
@property(readonly) MTLPipelineBufferDescriptorArray *buffers;
@property(copy, nullable) NSString *label;
@property BOOL supportIndirectCommandBuffers;
@property(copy, nullable) NSArray<id<MTLBinaryArchive>> *binaryArchives;
- (void)reset;
@end
@interface MTLStencilDescriptor : NSObject <NSCopying>
@property MTLStencilOperation stencilFailureOperation;
@property MTLStencilOperation depthFailureOperation;
@property MTLStencilOperation depthStencilPassOperation;
@property MTLCompareFunction stencilCompareFunction;
@property uint32_t readMask;
@property uint32_t writeMask;
@end
@interface MTLDepthStencilDescriptor : NSObject <NSCopying>
@property MTLCompareFunction depthCompareFunction;
@property(getter=isDepthWriteEnabled) BOOL depthWriteEnabled;
@property(copy, null_resettable) MTLStencilDescriptor *backFaceStencil;
@property(copy, null_resettable) MTLStencilDescriptor *frontFaceStencil;
@property(copy, nullable) NSString *label;
@end
@interface MTLFunctionConstantValues : NSObject <NSCopying>
- (void)setConstantValue:(const void *)value type:(MTLDataType)type atIndex:(NSUInteger)index NS_SWIFT_NAME(setConstantValue(_:type:index:));
- (void)setConstantValue:(const void *)value type:(MTLDataType)type withName:(NSString *)name NS_SWIFT_NAME(setConstantValue(_:type:withName:));
- (void)reset;
- (void)setConstantValues:(const void *)values type:(MTLDataType)type withRange:(NSRange)range NS_REFINED_FOR_SWIFT;
@end
@interface MTLFunctionConstant : NSObject
@property(readonly) NSString *name;
@property(readonly) MTLDataType type;
@property(readonly) NSUInteger index;
@property(readonly) BOOL required;
@end
@interface MTLFunctionDescriptor : NSObject <NSCopying>
@property(copy, nullable) NSString *name;
@property(copy, nullable) NSString *specializedName;
@property(copy, nullable) MTLFunctionConstantValues *constantValues;
@property MTLFunctionOptions options;
+ (MTLFunctionDescriptor *)functionDescriptor;
@end
@interface MTLCompileOptions : NSObject <NSCopying>
@property MTLMathMode mathMode;
@property MTLMathFloatingPointFunctions mathFloatingPointFunctions;
@property BOOL preserveInvariance;
@property MTLLanguageVersion languageVersion;
@property(copy, nullable) NSDictionary<NSString *,NSObject *> *preprocessorMacros;
@property MTLLibraryOptimizationLevel optimizationLevel;
@property BOOL fastMathEnabled;
@property MTLLibraryType libraryType;
@property BOOL allowReferencingUndefinedSymbols;
@property MTLCompileSymbolVisibility compileSymbolVisibility;
@property NSUInteger maxTotalThreadsPerThreadgroup;
@end
@interface MTLVertexAttribute : NSObject
@property(readonly) NSString *name;
@property(readonly) NSUInteger attributeIndex;
@property(readonly) MTLDataType attributeType;
@property(readonly, getter=isActive) BOOL active;
@property(readonly, getter=isPatchData) BOOL patchData;
@end
@interface MTLAttribute : NSObject
@property(readonly) NSString *name;
@property(readonly) NSUInteger attributeIndex;
@property(readonly) MTLDataType attributeType;
@property(readonly, getter=isActive) BOOL active;
@property(readonly, getter=isPatchData) BOOL patchData;
@end
@interface MTLType : NSObject
@property(readonly) MTLDataType dataType;
@end
@interface MTLStructMember : NSObject
@property(readonly) NSString *name;
@property(readonly) MTLDataType dataType;
@property(readonly) NSUInteger offset;
@property(readonly) NSUInteger argumentIndex;
- (nullable MTLArrayType *)arrayType;
- (nullable MTLStructType *)structType;
- (nullable MTLPointerType *)pointerType;
- (nullable MTLTextureReferenceType *)textureReferenceType;
@end
@interface MTLStructType : MTLType
@property(readonly) NSArray<MTLStructMember *> *members;
- (nullable MTLStructMember *)memberByName:(NSString *)name;
@end
@interface MTLArrayType : MTLType
@property(readonly) NSUInteger arrayLength;
@property(readonly) MTLDataType elementType;
@property(readonly) NSUInteger stride;
@property(readonly) NSUInteger argumentIndexStride;
- (nullable MTLArrayType *)elementArrayType NS_SWIFT_NAME(element());
- (nullable MTLStructType *)elementStructType;
- (nullable MTLPointerType *)elementPointerType;
- (nullable MTLTextureReferenceType *)elementTextureReferenceType;
@end
@interface MTLPointerType : MTLType
@property(readonly) NSUInteger alignment;
@property(readonly) NSUInteger dataSize;
@property(readonly) MTLDataType elementType;
@property(readonly) MTLBindingAccess access;
@property(readonly) BOOL elementIsArgumentBuffer;
- (nullable MTLArrayType *)elementArrayType;
- (nullable MTLStructType *)elementStructType;
@end
@interface MTLTextureReferenceType : MTLType
@property(readonly) MTLTextureType textureType;
@property(readonly) MTLDataType textureDataType;
@property(readonly) MTLBindingAccess access;
@property(readonly) BOOL isDepthTexture;
@end
@interface MTLArgument : NSObject
@property(readonly) NSString *name;
@property(readonly, getter=isActive) BOOL active;
@property(readonly) NSUInteger index;
@property(readonly) MTLArgumentType type;
@property(readonly) MTLBindingAccess access;
@property(readonly) NSUInteger bufferAlignment;
@property(readonly) NSUInteger bufferDataSize;
@property(readonly) MTLDataType bufferDataType;
@property(readonly, nullable) MTLStructType *bufferStructType;
@property(readonly, nullable) MTLPointerType *bufferPointerType;
@property(readonly) MTLDataType textureDataType;
@property(readonly) MTLTextureType textureType;
@property(readonly) BOOL isDepthTexture;
@property(readonly) NSUInteger arrayLength;
@property(readonly) NSUInteger threadgroupMemoryAlignment;
@property(readonly) NSUInteger threadgroupMemoryDataSize;
@end
@interface MTLArgumentDescriptor : NSObject <NSCopying>
@property MTLDataType dataType;
@property NSUInteger index;
@property MTLBindingAccess access;
@property NSUInteger arrayLength;
@property NSUInteger constantBlockAlignment;
@property MTLTextureType textureType;
+ (MTLArgumentDescriptor *)argumentDescriptor;
@end
@interface MTLRenderPipelineReflection : NSObject
@property(readonly) NSArray<id<MTLBinding>> *fragmentBindings;
@property(readonly) NSArray<id<MTLBinding>> *meshBindings;
@property(readonly) NSArray<id<MTLBinding>> *objectBindings;
@property(readonly) NSArray<id<MTLBinding>> *tileBindings;
@property(readonly) NSArray<id<MTLBinding>> *vertexBindings;
@property(readonly, nullable) NSArray<MTLArgument *> *vertexArguments;
@property(readonly, nullable) NSArray<MTLArgument *> *fragmentArguments;
@property(readonly, nullable) NSArray<MTLArgument *> *tileArguments;
@end
@interface MTLComputePipelineReflection : NSObject
@property(readonly) NSArray<MTLArgument *> *arguments;
@property(readonly) NSArray<id<MTLBinding>> *bindings;
@end
@interface MTLCaptureDescriptor : NSObject <NSCopying>
@property(strong, nullable) id captureObject;
@property MTLCaptureDestination destination;
@property(copy, nullable) NSURL *outputURL;
@end
@interface MTLCaptureManager : NSObject
+ (MTLCaptureManager *)sharedCaptureManager NS_SWIFT_NAME(shared());
- (BOOL)supportsDestination:(MTLCaptureDestination)destination NS_SWIFT_NAME(supportsDestination(_:));
- (id<MTLCaptureScope>)newCaptureScopeWithDevice:(id<MTLDevice>)device NS_SWIFT_NAME(makeCaptureScope(device:));
- (id<MTLCaptureScope>)newCaptureScopeWithCommandQueue:(id<MTLCommandQueue>)commandQueue NS_SWIFT_NAME(makeCaptureScope(commandQueue:));
@property(strong, nullable) id<MTLCaptureScope> defaultCaptureScope;
- (BOOL)startCaptureWithDescriptor:(MTLCaptureDescriptor *)descriptor error:(NSError **)error NS_SWIFT_NAME(startCapture(with:));
- (void)startCaptureWithDevice:(id<MTLDevice>)device NS_SWIFT_NAME(startCapture(device:));
- (void)startCaptureWithCommandQueue:(id<MTLCommandQueue>)commandQueue NS_SWIFT_NAME(startCapture(commandQueue:));
- (void)startCaptureWithScope:(id<MTLCaptureScope>)captureScope NS_SWIFT_NAME(startCapture(scope:));
- (void)stopCapture;
@property(readonly) BOOL isCapturing;
- (instancetype)init;
@end
@interface MTLCommandBufferDescriptor : NSObject <NSCopying>
@property BOOL retainedReferences;
@property MTLCommandBufferErrorOption errorOptions;
@end
@interface MTLCommandQueueDescriptor : NSObject <NSCopying>
@property NSUInteger maxCommandBufferCount;
@end
@interface MTLSharedEventHandle : NSObject
@property(readonly, nullable) NSString *label;
@end
@interface MTLSharedEventListener : NSObject
- (instancetype)init;
- (instancetype)initWithDispatchQueue:(dispatch_queue_t)dispatchQueue NS_SWIFT_NAME(init(dispatchQueue:));
@property(readonly) dispatch_queue_t dispatchQueue;
@end
@interface MTLSharedTextureHandle : NSObject
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
@end
@interface MTLCounterSampleBufferDescriptor : NSObject <NSCopying>
@property(strong, nullable) id<MTLCounterSet> counterSet;
@property(copy) NSString *label;
@property NSUInteger sampleCount;
@property MTLStorageMode storageMode;
@end
@interface MTLBlitPassSampleBufferAttachmentDescriptor : NSObject <NSCopying>
@property(strong, nullable) id<MTLCounterSampleBuffer> sampleBuffer;
@property NSUInteger startOfEncoderSampleIndex;
@property NSUInteger endOfEncoderSampleIndex;
@end
@interface MTLBlitPassSampleBufferAttachmentDescriptorArray : NSObject
- (MTLBlitPassSampleBufferAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLBlitPassSampleBufferAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
@end
@interface MTLBlitPassDescriptor : NSObject <NSCopying>
@property(readonly) MTLBlitPassSampleBufferAttachmentDescriptorArray *sampleBufferAttachments;
+ (MTLBlitPassDescriptor *)blitPassDescriptor;
@end
@interface MTLComputePassSampleBufferAttachmentDescriptor : NSObject <NSCopying>
@property(strong, nullable) id<MTLCounterSampleBuffer> sampleBuffer;
@property NSUInteger startOfEncoderSampleIndex;
@property NSUInteger endOfEncoderSampleIndex;
@end
@interface MTLComputePassSampleBufferAttachmentDescriptorArray : NSObject
- (MTLComputePassSampleBufferAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLComputePassSampleBufferAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
@end
@interface MTLComputePassDescriptor : NSObject <NSCopying>
@property MTLDispatchType dispatchType;
@property(readonly) MTLComputePassSampleBufferAttachmentDescriptorArray *sampleBufferAttachments;
+ (MTLComputePassDescriptor *)computePassDescriptor;
@end
@interface MTLResidencySetDescriptor : NSObject <NSCopying>
@property(copy, nullable) NSString *label;
@property NSUInteger initialCapacity;
@end
@interface MTLIndirectCommandBufferDescriptor : NSObject <NSCopying>
@property MTLIndirectCommandType commandTypes;
@property BOOL inheritPipelineState;
@property BOOL inheritBuffers;
@property BOOL inheritDepthStencilState;
@property BOOL inheritDepthBias;
@property BOOL inheritDepthClipMode;
@property BOOL inheritCullMode;
@property BOOL inheritFrontFacingWinding;
@property BOOL inheritTriangleFillMode;
@property NSUInteger maxVertexBufferBindCount;
@property NSUInteger maxFragmentBufferBindCount;
@property NSUInteger maxKernelBufferBindCount;
@property NSUInteger maxKernelThreadgroupMemoryBindCount;
@property NSUInteger maxObjectBufferBindCount;
@property NSUInteger maxMeshBufferBindCount;
@property NSUInteger maxObjectThreadgroupMemoryBindCount;
@property BOOL supportRayTracing;
@property BOOL supportDynamicAttributeStride;
@property BOOL supportColorAttachmentMapping;
@end
@interface MTLBinaryArchiveDescriptor : NSObject <NSCopying>
@property(copy, nullable) NSURL *url;
@end
@interface MTLIOCommandQueueDescriptor : NSObject <NSCopying>
@property NSUInteger maxCommandBufferCount;
@property MTLIOPriority priority;
@property MTLIOCommandQueueType type;
@property NSUInteger maxCommandsInFlight;
@property(strong, nullable) id<MTLIOScratchBufferAllocator> scratchBufferAllocator;
@end
@interface MTLTextureViewDescriptor : NSObject <NSCopying>
@property MTLPixelFormat pixelFormat;
@property MTLTextureType textureType;
@property NSRange levelRange;
@property NSRange sliceRange;
@property MTLTextureSwizzleChannels swizzle;
@property float minLOD;
@end
NS_ASSUME_NONNULL_END
#endif
