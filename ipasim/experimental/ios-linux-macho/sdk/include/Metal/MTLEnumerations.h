// The enumerations of Metal. Names: Apple's documentation. Numbers, which it does not give: the reference of .NET for iOS
// (learn.microsoft.com/dotnet/api/metal), which prints them.
#ifndef MTLENUMERATIONS_H
#define MTLENUMERATIONS_H
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, MTLPixelFormat) {
  MTLPixelFormatInvalid = 0, MTLPixelFormatA8Unorm = 1, MTLPixelFormatR8Unorm = 10, MTLPixelFormatR8Unorm_sRGB = 11,
  MTLPixelFormatR8Snorm = 12, MTLPixelFormatR8Uint = 13, MTLPixelFormatR8Sint = 14, MTLPixelFormatR16Unorm = 20,
  MTLPixelFormatR16Snorm = 22, MTLPixelFormatR16Uint = 23, MTLPixelFormatR16Sint = 24, MTLPixelFormatR16Float = 25,
  MTLPixelFormatRG8Unorm = 30, MTLPixelFormatRG8Unorm_sRGB = 31, MTLPixelFormatRG8Snorm = 32, MTLPixelFormatRG8Uint = 33,
  MTLPixelFormatRG8Sint = 34, MTLPixelFormatB5G6R5Unorm = 40, MTLPixelFormatA1BGR5Unorm = 41, MTLPixelFormatABGR4Unorm = 42,
  MTLPixelFormatBGR5A1Unorm = 43, MTLPixelFormatRGB8Unorm = 45, MTLPixelFormatRGB8Snorm = 46, MTLPixelFormatRGB8Uint = 47,
  MTLPixelFormatRGB8Sint = 48, MTLPixelFormatR32Uint = 53, MTLPixelFormatR32Sint = 54, MTLPixelFormatR32Float = 55,
  MTLPixelFormatRG16Unorm = 60, MTLPixelFormatRG16Snorm = 62, MTLPixelFormatRG16Uint = 63, MTLPixelFormatRG16Sint = 64,
  MTLPixelFormatRG16Float = 65, MTLPixelFormatRGBA8Unorm = 70, MTLPixelFormatRGBA8Unorm_sRGB = 71, MTLPixelFormatRGBA8Snorm = 72,
  MTLPixelFormatRGBA8Uint = 73, MTLPixelFormatRGBA8Sint = 74, MTLPixelFormatBGRA8Unorm = 80, MTLPixelFormatBGRA8Unorm_sRGB = 81,
  MTLPixelFormatRGB10A2Unorm = 90, MTLPixelFormatRGB10A2Uint = 91, MTLPixelFormatRG11B10Float = 92,
  MTLPixelFormatRGB9E5Float = 93, MTLPixelFormatBGR10A2Unorm NS_SWIFT_NAME(bgr10a2Unorm) = 94, MTLPixelFormatRGB16Unorm = 95,
  MTLPixelFormatRGB16Snorm = 96,
  MTLPixelFormatRGB16Uint = 97, MTLPixelFormatRGB16Sint = 98, MTLPixelFormatRGB16Float = 99, MTLPixelFormatRG32Uint = 103,
  MTLPixelFormatRG32Sint = 104, MTLPixelFormatRG32Float = 105, MTLPixelFormatRGBA16Unorm = 110, MTLPixelFormatRGBA16Snorm = 112,
  MTLPixelFormatRGBA16Uint = 113, MTLPixelFormatRGBA16Sint = 114, MTLPixelFormatRGBA16Float = 115, MTLPixelFormatRGB32Uint = 120,
  MTLPixelFormatRGB32Sint = 121, MTLPixelFormatRGB32Float = 122, MTLPixelFormatRGBA32Uint = 123, MTLPixelFormatRGBA32Sint = 124,
  MTLPixelFormatRGBA32Float = 125, MTLPixelFormatBC1_RGBA = 130, MTLPixelFormatBC1_RGBA_sRGB = 131, MTLPixelFormatBC2_RGBA = 132,
  MTLPixelFormatBC2_RGBA_sRGB = 133, MTLPixelFormatBC3_RGBA = 134, MTLPixelFormatBC3_RGBA_sRGB = 135,
  MTLPixelFormatBC4_RUnorm = 140, MTLPixelFormatBC4_RSnorm = 141, MTLPixelFormatBC5_RGUnorm = 142,
  MTLPixelFormatBC5_RGSnorm = 143, MTLPixelFormatBC6H_RGBFloat = 150, MTLPixelFormatBC6H_RGBUfloat = 151,
  MTLPixelFormatBC7_RGBAUnorm = 152, MTLPixelFormatBC7_RGBAUnorm_sRGB = 153, MTLPixelFormatPVRTC_RGB_2BPP = 160,
  MTLPixelFormatPVRTC_RGB_2BPP_sRGB = 161, MTLPixelFormatPVRTC_RGB_4BPP = 162, MTLPixelFormatPVRTC_RGB_4BPP_sRGB = 163,
  MTLPixelFormatPVRTC_RGBA_2BPP = 164, MTLPixelFormatPVRTC_RGBA_2BPP_sRGB = 165, MTLPixelFormatPVRTC_RGBA_4BPP = 166,
  MTLPixelFormatPVRTC_RGBA_4BPP_sRGB = 167, MTLPixelFormatEAC_R11Unorm = 170, MTLPixelFormatEAC_R11Snorm = 172,
  MTLPixelFormatEAC_RG11Unorm = 174, MTLPixelFormatEAC_RG11Snorm = 176, MTLPixelFormatEAC_RGBA8 = 178,
  MTLPixelFormatEAC_RGBA8_sRGB = 179, MTLPixelFormatETC2_RGB8 = 180, MTLPixelFormatETC2_RGB8_sRGB = 181,
  MTLPixelFormatETC2_RGB8A1 = 182, MTLPixelFormatETC2_RGB8A1_sRGB = 183, MTLPixelFormatASTC_4x4_sRGB = 186,
  MTLPixelFormatASTC_5x4_sRGB = 187, MTLPixelFormatASTC_5x5_sRGB = 188, MTLPixelFormatASTC_6x5_sRGB = 189,
  MTLPixelFormatASTC_6x6_sRGB = 190, MTLPixelFormatASTC_8x5_sRGB = 192, MTLPixelFormatASTC_8x6_sRGB = 193,
  MTLPixelFormatASTC_8x8_sRGB = 194, MTLPixelFormatASTC_10x5_sRGB = 195, MTLPixelFormatASTC_10x6_sRGB = 196,
  MTLPixelFormatASTC_10x8_sRGB = 197, MTLPixelFormatASTC_10x10_sRGB = 198, MTLPixelFormatASTC_12x10_sRGB = 199,
  MTLPixelFormatASTC_12x12_sRGB = 200, MTLPixelFormatASTC_4x4_LDR = 204, MTLPixelFormatASTC_5x4_LDR = 205,
  MTLPixelFormatASTC_5x5_LDR = 206, MTLPixelFormatASTC_6x5_LDR = 207, MTLPixelFormatASTC_6x6_LDR = 208,
  MTLPixelFormatASTC_8x5_LDR = 210, MTLPixelFormatASTC_8x6_LDR = 211, MTLPixelFormatASTC_8x8_LDR = 212,
  MTLPixelFormatASTC_10x5_LDR = 213, MTLPixelFormatASTC_10x6_LDR = 214, MTLPixelFormatASTC_10x8_LDR = 215,
  MTLPixelFormatASTC_10x10_LDR = 216, MTLPixelFormatASTC_12x10_LDR = 217, MTLPixelFormatASTC_12x12_LDR = 218,
  MTLPixelFormatASTC_4x4_HDR NS_SWIFT_NAME(astc_4x4_hdr) = 222, MTLPixelFormatASTC_5x4_HDR NS_SWIFT_NAME(astc_5x4_hdr) = 223,
  MTLPixelFormatASTC_5x5_HDR NS_SWIFT_NAME(astc_5x5_hdr) = 224,
  MTLPixelFormatASTC_6x5_HDR NS_SWIFT_NAME(astc_6x5_hdr) = 225, MTLPixelFormatASTC_6x6_HDR NS_SWIFT_NAME(astc_6x6_hdr) = 226,
  MTLPixelFormatASTC_8x5_HDR NS_SWIFT_NAME(astc_8x5_hdr) = 228,
  MTLPixelFormatASTC_8x6_HDR NS_SWIFT_NAME(astc_8x6_hdr) = 229, MTLPixelFormatASTC_8x8_HDR NS_SWIFT_NAME(astc_8x8_hdr) = 230,
  MTLPixelFormatASTC_10x5_HDR NS_SWIFT_NAME(astc_10x5_hdr) = 231,
  MTLPixelFormatASTC_10x6_HDR NS_SWIFT_NAME(astc_10x6_hdr) = 232, MTLPixelFormatASTC_10x8_HDR NS_SWIFT_NAME(astc_10x8_hdr) = 233,
  MTLPixelFormatASTC_10x10_HDR NS_SWIFT_NAME(astc_10x10_hdr) = 234,
  MTLPixelFormatASTC_12x10_HDR NS_SWIFT_NAME(astc_12x10_hdr) = 235, MTLPixelFormatASTC_12x12_HDR NS_SWIFT_NAME(astc_12x12_hdr) = 236,
  MTLPixelFormatGBGR422 = 240,
  MTLPixelFormatBGRG422 = 241, MTLPixelFormatDepth16Unorm = 250, MTLPixelFormatDepth32Float = 252, MTLPixelFormatStencil8 = 253,
  MTLPixelFormatDepth24Unorm_Stencil8 = 255, MTLPixelFormatDepth32Float_Stencil8 = 260, MTLPixelFormatX32_Stencil8 = 261,
  MTLPixelFormatX24_Stencil8 = 262, MTLPixelFormatUnspecialized = 263, MTLPixelFormatBGRA10_XR NS_SWIFT_NAME(bgra10_xr) = 552,
  MTLPixelFormatBGRA10_XR_sRGB NS_SWIFT_NAME(bgra10_xr_srgb) = 553, MTLPixelFormatBGR10_XR = 554, MTLPixelFormatBGR10_XR_sRGB = 555
};
typedef NS_OPTIONS(NSUInteger, MTLResourceOptions) {
  MTLResourceCPUCacheModeWriteCombined = 1, MTLResourceStorageModeShared = 0, MTLResourceStorageModeManaged = 16,
  MTLResourceStorageModePrivate = 32, MTLResourceStorageModeMemoryless = 48, MTLResourceHazardTrackingModeTracked = 512,
  MTLResourceHazardTrackingModeUntracked = 256, MTLResourceOptionCPUCacheModeWriteCombined = 1,
  MTLResourceCPUCacheModeDefaultCache = 0, MTLResourceHazardTrackingModeDefault = 0, MTLResourceOptionCPUCacheModeDefault = 0
};
typedef NS_ENUM(NSUInteger, MTLStorageMode) {
  MTLStorageModeShared = 0, MTLStorageModeManaged = 1, MTLStorageModePrivate = 2, MTLStorageModeMemoryless = 3
};
typedef NS_ENUM(NSUInteger, MTLCPUCacheMode) {
  MTLCPUCacheModeDefaultCache = 0, MTLCPUCacheModeWriteCombined = 1
};
typedef NS_ENUM(NSUInteger, MTLHazardTrackingMode) {
  MTLHazardTrackingModeDefault = 0, MTLHazardTrackingModeUntracked = 1, MTLHazardTrackingModeTracked = 2
};
typedef NS_ENUM(NSUInteger, MTLPurgeableState) {
  MTLPurgeableStateKeepCurrent = 1, MTLPurgeableStateNonVolatile = 2, MTLPurgeableStateVolatile = 3, MTLPurgeableStateEmpty = 4
};
typedef NS_ENUM(NSUInteger, MTLTextureType) {
  MTLTextureType1D = 0, MTLTextureType1DArray = 1, MTLTextureType2D = 2, MTLTextureType2DArray = 3,
  MTLTextureType2DMultisample = 4, MTLTextureTypeCube = 5, MTLTextureTypeCubeArray = 6, MTLTextureType3D = 7,
  MTLTextureType2DMultisampleArray = 8, MTLTextureTypeTextureBuffer = 9
};
typedef NS_OPTIONS(NSUInteger, MTLTextureUsage) {
  MTLTextureUsageUnknown = 0, MTLTextureUsageShaderRead = 1, MTLTextureUsageShaderWrite = 2, MTLTextureUsageRenderTarget = 4,
  MTLTextureUsagePixelFormatView = 16, MTLTextureUsageShaderAtomic = 32
};
typedef NS_ENUM(uint8_t, MTLTextureSwizzle) {
  MTLTextureSwizzleZero = 0, MTLTextureSwizzleOne = 1, MTLTextureSwizzleRed = 2, MTLTextureSwizzleGreen = 3,
  MTLTextureSwizzleBlue = 4, MTLTextureSwizzleAlpha = 5
};
typedef NS_ENUM(NSInteger, MTLTextureCompressionType) {
  MTLTextureCompressionTypeLossless = 0, MTLTextureCompressionTypeLossy = 1
};
typedef NS_ENUM(NSUInteger, MTLLoadAction) {
  MTLLoadActionDontCare = 0, MTLLoadActionLoad = 1, MTLLoadActionClear = 2
};
typedef NS_ENUM(NSUInteger, MTLStoreAction) {
  MTLStoreActionDontCare = 0, MTLStoreActionStore = 1, MTLStoreActionMultisampleResolve = 2,
  MTLStoreActionStoreAndMultisampleResolve = 3, MTLStoreActionUnknown = 4, MTLStoreActionCustomSampleDepthStore = 5
};
typedef NS_OPTIONS(NSUInteger, MTLStoreActionOptions) {
  MTLStoreActionOptionNone = 0, MTLStoreActionOptionCustomSamplePositions = 1
};
typedef NS_ENUM(NSUInteger, MTLMultisampleDepthResolveFilter) {
  MTLMultisampleDepthResolveFilterSample0 = 0, MTLMultisampleDepthResolveFilterMin = 1, MTLMultisampleDepthResolveFilterMax = 2
};
typedef NS_ENUM(NSUInteger, MTLMultisampleStencilResolveFilter) {
  MTLMultisampleStencilResolveFilterSample0 = 0, MTLMultisampleStencilResolveFilterDepthResolvedSample = 1
};
typedef NS_ENUM(NSUInteger, MTLPrimitiveType) {
  MTLPrimitiveTypePoint = 0, MTLPrimitiveTypeLine = 1, MTLPrimitiveTypeLineStrip = 2, MTLPrimitiveTypeTriangle = 3,
  MTLPrimitiveTypeTriangleStrip = 4
};
typedef NS_ENUM(NSUInteger, MTLIndexType) {
  MTLIndexTypeUInt16 = 0, MTLIndexTypeUInt32 = 1
};
typedef NS_ENUM(NSUInteger, MTLVisibilityResultMode) {
  MTLVisibilityResultModeDisabled = 0, MTLVisibilityResultModeBoolean = 1, MTLVisibilityResultModeCounting = 2
};
typedef NS_ENUM(NSUInteger, MTLCullMode) {
  MTLCullModeNone = 0, MTLCullModeFront = 1, MTLCullModeBack = 2
};
typedef NS_ENUM(NSUInteger, MTLWinding) {
  MTLWindingClockwise = 0, MTLWindingCounterClockwise = 1
};
typedef NS_ENUM(NSUInteger, MTLDepthClipMode) {
  MTLDepthClipModeClip = 0, MTLDepthClipModeClamp = 1
};
typedef NS_ENUM(NSUInteger, MTLTriangleFillMode) {
  MTLTriangleFillModeFill = 0, MTLTriangleFillModeLines = 1
};
typedef NS_OPTIONS(NSUInteger, MTLRenderStages) {
  MTLRenderStageVertex = 1, MTLRenderStageFragment = 2, MTLRenderStageTile = 4, MTLRenderStageObject = 8,
  MTLRenderStageMesh = 16
};
typedef NS_ENUM(NSUInteger, MTLCommandBufferStatus) {
  MTLCommandBufferStatusNotEnqueued = 0, MTLCommandBufferStatusEnqueued = 1, MTLCommandBufferStatusCommitted = 2,
  MTLCommandBufferStatusScheduled = 3, MTLCommandBufferStatusCompleted = 4, MTLCommandBufferStatusError = 5
};
FOUNDATION_EXPORT NSErrorDomain const MTLCommandBufferErrorDomain;
typedef NS_ERROR_ENUM(MTLCommandBufferErrorDomain, MTLCommandBufferError) {
  MTLCommandBufferErrorNone = 0, MTLCommandBufferErrorInternal = 1, MTLCommandBufferErrorTimeout = 2,
  MTLCommandBufferErrorPageFault = 3, MTLCommandBufferErrorAccessRevoked = 4, MTLCommandBufferErrorNotPermitted = 7,
  MTLCommandBufferErrorOutOfMemory = 8, MTLCommandBufferErrorInvalidResource = 9, MTLCommandBufferErrorMemoryless = 10,
  MTLCommandBufferErrorDeviceRemoved = 11, MTLCommandBufferErrorStackOverflow = 12
};
typedef NS_OPTIONS(NSUInteger, MTLCommandBufferErrorOption) {
  MTLCommandBufferErrorOptionNone = 0, MTLCommandBufferErrorOptionEncoderExecutionStatus = 1
};
typedef NS_ENUM(NSInteger, MTLCommandEncoderErrorState) {
  MTLCommandEncoderErrorStateUnknown = 0, MTLCommandEncoderErrorStateCompleted = 1, MTLCommandEncoderErrorStateAffected = 2,
  MTLCommandEncoderErrorStatePending = 3, MTLCommandEncoderErrorStateFaulted = 4
};
typedef NS_ENUM(NSUInteger, MTLDispatchType) {
  MTLDispatchTypeSerial = 0, MTLDispatchTypeConcurrent = 1
};
typedef NS_ENUM(NSUInteger, MTLCompareFunction) {
  MTLCompareFunctionNever = 0, MTLCompareFunctionLess = 1, MTLCompareFunctionEqual = 2, MTLCompareFunctionLessEqual = 3,
  MTLCompareFunctionGreater = 4, MTLCompareFunctionNotEqual = 5, MTLCompareFunctionGreaterEqual = 6,
  MTLCompareFunctionAlways = 7
};
typedef NS_ENUM(NSUInteger, MTLStencilOperation) {
  MTLStencilOperationKeep = 0, MTLStencilOperationZero = 1, MTLStencilOperationReplace = 2,
  MTLStencilOperationIncrementClamp = 3, MTLStencilOperationDecrementClamp = 4, MTLStencilOperationInvert = 5,
  MTLStencilOperationIncrementWrap = 6, MTLStencilOperationDecrementWrap = 7
};
typedef NS_ENUM(NSUInteger, MTLSamplerMinMagFilter) {
  MTLSamplerMinMagFilterNearest = 0, MTLSamplerMinMagFilterLinear = 1
};
typedef NS_ENUM(NSUInteger, MTLSamplerMipFilter) {
  MTLSamplerMipFilterNotMipmapped = 0, MTLSamplerMipFilterNearest = 1, MTLSamplerMipFilterLinear = 2
};
typedef NS_ENUM(NSUInteger, MTLSamplerAddressMode) {
  MTLSamplerAddressModeClampToEdge = 0, MTLSamplerAddressModeMirrorClampToEdge = 1, MTLSamplerAddressModeRepeat = 2,
  MTLSamplerAddressModeMirrorRepeat = 3, MTLSamplerAddressModeClampToZero = 4, MTLSamplerAddressModeClampToBorderColor = 5
};
typedef NS_ENUM(NSUInteger, MTLSamplerBorderColor) {
  MTLSamplerBorderColorTransparentBlack = 0, MTLSamplerBorderColorOpaqueBlack = 1, MTLSamplerBorderColorOpaqueWhite = 2
};
typedef NS_ENUM(NSUInteger, MTLBlendFactor) {
  MTLBlendFactorZero = 0, MTLBlendFactorOne = 1, MTLBlendFactorSourceColor = 2, MTLBlendFactorOneMinusSourceColor = 3,
  MTLBlendFactorSourceAlpha = 4, MTLBlendFactorOneMinusSourceAlpha = 5, MTLBlendFactorDestinationColor = 6,
  MTLBlendFactorOneMinusDestinationColor = 7, MTLBlendFactorDestinationAlpha = 8, MTLBlendFactorOneMinusDestinationAlpha = 9,
  MTLBlendFactorSourceAlphaSaturated = 10, MTLBlendFactorBlendColor = 11, MTLBlendFactorOneMinusBlendColor = 12,
  MTLBlendFactorBlendAlpha = 13, MTLBlendFactorOneMinusBlendAlpha = 14, MTLBlendFactorSource1Color = 15,
  MTLBlendFactorOneMinusSource1Color = 16, MTLBlendFactorSource1Alpha = 17, MTLBlendFactorOneMinusSource1Alpha = 18,
  MTLBlendFactorUnspecialized = 19
};
typedef NS_ENUM(NSUInteger, MTLBlendOperation) {
  MTLBlendOperationAdd = 0, MTLBlendOperationSubtract = 1, MTLBlendOperationReverseSubtract = 2, MTLBlendOperationMin = 3,
  MTLBlendOperationMax = 4, MTLBlendOperationUnspecialized = 5
};
typedef NS_OPTIONS(NSUInteger, MTLColorWriteMask) {
  MTLColorWriteMaskNone = 0, MTLColorWriteMaskAlpha = 1, MTLColorWriteMaskBlue = 2, MTLColorWriteMaskGreen = 4,
  MTLColorWriteMaskRed = 8, MTLColorWriteMaskAll = 15, MTLColorWriteMaskUnspecialized = 16
};
typedef NS_ENUM(NSUInteger, MTLPrimitiveTopologyClass) {
  MTLPrimitiveTopologyClassUnspecified = 0, MTLPrimitiveTopologyClassPoint = 1, MTLPrimitiveTopologyClassLine = 2,
  MTLPrimitiveTopologyClassTriangle = 3
};
typedef NS_ENUM(NSUInteger, MTLVertexFormat) {
  MTLVertexFormatInvalid = 0, MTLVertexFormatUChar2 = 1, MTLVertexFormatUChar3 = 2, MTLVertexFormatUChar4 = 3,
  MTLVertexFormatChar2 = 4, MTLVertexFormatChar3 = 5, MTLVertexFormatChar4 = 6, MTLVertexFormatUChar2Normalized = 7,
  MTLVertexFormatUChar3Normalized = 8, MTLVertexFormatUChar4Normalized = 9, MTLVertexFormatChar2Normalized = 10,
  MTLVertexFormatChar3Normalized = 11, MTLVertexFormatChar4Normalized = 12, MTLVertexFormatUShort2 = 13,
  MTLVertexFormatUShort3 = 14, MTLVertexFormatUShort4 = 15, MTLVertexFormatShort2 = 16, MTLVertexFormatShort3 = 17,
  MTLVertexFormatShort4 = 18, MTLVertexFormatUShort2Normalized = 19, MTLVertexFormatUShort3Normalized = 20,
  MTLVertexFormatUShort4Normalized = 21, MTLVertexFormatShort2Normalized = 22, MTLVertexFormatShort3Normalized = 23,
  MTLVertexFormatShort4Normalized = 24, MTLVertexFormatHalf2 = 25, MTLVertexFormatHalf3 = 26, MTLVertexFormatHalf4 = 27,
  MTLVertexFormatFloat = 28, MTLVertexFormatFloat2 = 29, MTLVertexFormatFloat3 = 30, MTLVertexFormatFloat4 = 31,
  MTLVertexFormatInt = 32, MTLVertexFormatInt2 = 33, MTLVertexFormatInt3 = 34, MTLVertexFormatInt4 = 35,
  MTLVertexFormatUInt = 36, MTLVertexFormatUInt2 = 37, MTLVertexFormatUInt3 = 38, MTLVertexFormatUInt4 = 39,
  MTLVertexFormatInt1010102Normalized = 40, MTLVertexFormatUInt1010102Normalized = 41,
  MTLVertexFormatUChar4Normalized_BGRA NS_SWIFT_NAME(uchar4Normalized_bgra) = 42,
  MTLVertexFormatUChar NS_SWIFT_NAME(uchar) = 45, MTLVertexFormatChar = 46, MTLVertexFormatUCharNormalized NS_SWIFT_NAME(ucharNormalized) = 47,
  MTLVertexFormatCharNormalized = 48,
  MTLVertexFormatUShort NS_SWIFT_NAME(ushort) = 49, MTLVertexFormatShort = 50, MTLVertexFormatUShortNormalized NS_SWIFT_NAME(ushortNormalized) = 51,
  MTLVertexFormatShortNormalized = 52, MTLVertexFormatHalf = 53, MTLVertexFormatFloatRG11B10 = 54,
  MTLVertexFormatFloatRGB9E5 = 55
};
typedef NS_ENUM(NSUInteger, MTLVertexStepFunction) {
  MTLVertexStepFunctionConstant = 0, MTLVertexStepFunctionPerVertex = 1, MTLVertexStepFunctionPerInstance = 2,
  MTLVertexStepFunctionPerPatch = 3, MTLVertexStepFunctionPerPatchControlPoint = 4
};
typedef NS_ENUM(NSUInteger, MTLStepFunction) {
  MTLStepFunctionConstant = 0, MTLStepFunctionPerVertex = 1, MTLStepFunctionPerInstance = 2, MTLStepFunctionPerPatch = 3,
  MTLStepFunctionPerPatchControlPoint = 4, MTLStepFunctionThreadPositionInGridX = 5, MTLStepFunctionThreadPositionInGridY = 6,
  MTLStepFunctionThreadPositionInGridXIndexed = 7, MTLStepFunctionThreadPositionInGridYIndexed = 8
};
typedef NS_ENUM(NSUInteger, MTLAttributeFormat) {
  MTLAttributeFormatInvalid = 0, MTLAttributeFormatUChar2 = 1, MTLAttributeFormatUChar3 = 2, MTLAttributeFormatUChar4 = 3,
  MTLAttributeFormatChar2 = 4, MTLAttributeFormatChar3 = 5, MTLAttributeFormatChar4 = 6, MTLAttributeFormatUChar2Normalized = 7,
  MTLAttributeFormatUChar3Normalized = 8, MTLAttributeFormatUChar4Normalized = 9, MTLAttributeFormatChar2Normalized = 10,
  MTLAttributeFormatChar3Normalized = 11, MTLAttributeFormatChar4Normalized = 12, MTLAttributeFormatUShort2 = 13,
  MTLAttributeFormatUShort3 = 14, MTLAttributeFormatUShort4 = 15, MTLAttributeFormatShort2 = 16, MTLAttributeFormatShort3 = 17,
  MTLAttributeFormatShort4 = 18, MTLAttributeFormatUShort2Normalized = 19, MTLAttributeFormatUShort3Normalized = 20,
  MTLAttributeFormatUShort4Normalized = 21, MTLAttributeFormatShort2Normalized = 22, MTLAttributeFormatShort3Normalized = 23,
  MTLAttributeFormatShort4Normalized = 24, MTLAttributeFormatHalf2 = 25, MTLAttributeFormatHalf3 = 26,
  MTLAttributeFormatHalf4 = 27, MTLAttributeFormatFloat = 28, MTLAttributeFormatFloat2 = 29, MTLAttributeFormatFloat3 = 30,
  MTLAttributeFormatFloat4 = 31, MTLAttributeFormatInt = 32, MTLAttributeFormatInt2 = 33, MTLAttributeFormatInt3 = 34,
  MTLAttributeFormatInt4 = 35, MTLAttributeFormatUInt = 36, MTLAttributeFormatUInt2 = 37, MTLAttributeFormatUInt3 = 38,
  MTLAttributeFormatUInt4 = 39, MTLAttributeFormatInt1010102Normalized = 40,
  MTLAttributeFormatUInt1010102Normalized NS_SWIFT_NAME(uint1010102Normalized) = 41,
  MTLAttributeFormatUChar4Normalized_BGRA NS_SWIFT_NAME(uchar4Normalized_bgra) = 42, MTLAttributeFormatUChar NS_SWIFT_NAME(uchar) = 45,
  MTLAttributeFormatChar = 46,
  MTLAttributeFormatUCharNormalized NS_SWIFT_NAME(ucharNormalized) = 47, MTLAttributeFormatCharNormalized = 48,
  MTLAttributeFormatUShort NS_SWIFT_NAME(ushort) = 49,
  MTLAttributeFormatShort = 50, MTLAttributeFormatUShortNormalized NS_SWIFT_NAME(ushortNormalized) = 51, MTLAttributeFormatShortNormalized = 52,
  MTLAttributeFormatHalf = 53, MTLAttributeFormatFloatRG11B10 = 54, MTLAttributeFormatFloatRGB9E5 = 55
};
typedef NS_ENUM(NSUInteger, MTLDataType) {
  MTLDataTypeNone = 0, MTLDataTypeStruct = 1, MTLDataTypeArray = 2, MTLDataTypeFloat = 3, MTLDataTypeFloat2 = 4,
  MTLDataTypeFloat3 = 5, MTLDataTypeFloat4 = 6, MTLDataTypeFloat2x2 = 7, MTLDataTypeFloat2x3 = 8, MTLDataTypeFloat2x4 = 9,
  MTLDataTypeFloat3x2 = 10, MTLDataTypeFloat3x3 = 11, MTLDataTypeFloat3x4 = 12, MTLDataTypeFloat4x2 = 13,
  MTLDataTypeFloat4x3 = 14, MTLDataTypeFloat4x4 = 15, MTLDataTypeHalf = 16, MTLDataTypeHalf2 = 17, MTLDataTypeHalf3 = 18,
  MTLDataTypeHalf4 = 19, MTLDataTypeHalf2x2 = 20, MTLDataTypeHalf2x3 = 21, MTLDataTypeHalf2x4 = 22, MTLDataTypeHalf3x2 = 23,
  MTLDataTypeHalf3x3 = 24, MTLDataTypeHalf3x4 = 25, MTLDataTypeHalf4x2 = 26, MTLDataTypeHalf4x3 = 27, MTLDataTypeHalf4x4 = 28,
  MTLDataTypeInt = 29, MTLDataTypeInt2 = 30, MTLDataTypeInt3 = 31, MTLDataTypeInt4 = 32, MTLDataTypeUInt = 33,
  MTLDataTypeUInt2 = 34, MTLDataTypeUInt3 = 35, MTLDataTypeUInt4 = 36, MTLDataTypeShort = 37, MTLDataTypeShort2 = 38,
  MTLDataTypeShort3 = 39, MTLDataTypeShort4 = 40, MTLDataTypeUShort = 41, MTLDataTypeUShort2 = 42, MTLDataTypeUShort3 = 43,
  MTLDataTypeUShort4 = 44, MTLDataTypeChar = 45, MTLDataTypeChar2 = 46, MTLDataTypeChar3 = 47, MTLDataTypeChar4 = 48,
  MTLDataTypeUChar = 49, MTLDataTypeUChar2 = 50, MTLDataTypeUChar3 = 51, MTLDataTypeUChar4 = 52, MTLDataTypeBool = 53,
  MTLDataTypeBool2 = 54, MTLDataTypeBool3 = 55, MTLDataTypeBool4 = 56, MTLDataTypeTexture = 58, MTLDataTypeSampler = 59,
  MTLDataTypePointer = 60, MTLDataTypeR8Unorm = 62, MTLDataTypeR8Snorm = 63, MTLDataTypeR16Unorm = 64, MTLDataTypeR16Snorm = 65,
  MTLDataTypeRG8Unorm = 66, MTLDataTypeRG8Snorm = 67, MTLDataTypeRG16Unorm = 68, MTLDataTypeRG16Snorm = 69,
  MTLDataTypeRGBA8Unorm = 70, MTLDataTypeRGBA8Unorm_sRGB NS_SWIFT_NAME(rgba8Unorm_srgb) = 71, MTLDataTypeRGBA8Snorm = 72, MTLDataTypeRGBA16Unorm = 73,
  MTLDataTypeRGBA16Snorm = 74, MTLDataTypeRGB10A2Unorm NS_SWIFT_NAME(rgb10a2Unorm) = 75, MTLDataTypeRG11B10Float NS_SWIFT_NAME(rg11b10Float) = 76,
  MTLDataTypeRGB9E5Float NS_SWIFT_NAME(rgb9e5Float) = 77,
  MTLDataTypeRenderPipeline = 78, MTLDataTypeComputePipeline = 79, MTLDataTypeIndirectCommandBuffer = 80, MTLDataTypeLong = 81,
  MTLDataTypeLong2 = 82, MTLDataTypeLong3 = 83, MTLDataTypeLong4 = 84, MTLDataTypeULong NS_SWIFT_NAME(ulong) = 85,
  MTLDataTypeULong2 NS_SWIFT_NAME(ulong2) = 86,
  MTLDataTypeULong3 NS_SWIFT_NAME(ulong3) = 87, MTLDataTypeULong4 NS_SWIFT_NAME(ulong4) = 88, MTLDataTypeVisibleFunctionTable = 115,
  MTLDataTypeIntersectionFunctionTable = 116, MTLDataTypePrimitiveAccelerationStructure = 117,
  MTLDataTypeInstanceAccelerationStructure = 118, MTLDataTypeBFloat NS_SWIFT_NAME(bfloat) = 121, MTLDataTypeBFloat2 NS_SWIFT_NAME(bfloat2) = 122,
  MTLDataTypeBFloat3 NS_SWIFT_NAME(bfloat3) = 123,
  MTLDataTypeBFloat4 NS_SWIFT_NAME(bfloat4) = 124, MTLDataTypeDepthStencilState = 139, MTLDataTypeTensor = 140
};
typedef NS_ENUM(NSUInteger, MTLFunctionType) {
  MTLFunctionTypeVertex = 1, MTLFunctionTypeFragment = 2, MTLFunctionTypeKernel = 3, MTLFunctionTypeVisible = 5,
  MTLFunctionTypeIntersection = 6, MTLFunctionTypeMesh = 7, MTLFunctionTypeObject = 8
};
FOUNDATION_EXPORT NSErrorDomain const MTLLibraryErrorDomain;
typedef NS_ERROR_ENUM(MTLLibraryErrorDomain, MTLLibraryError) {
  MTLLibraryErrorUnsupported = 1, MTLLibraryErrorInternal = 2, MTLLibraryErrorCompileFailure = 3,
  MTLLibraryErrorCompileWarning = 4, MTLLibraryErrorFunctionNotFound = 5, MTLLibraryErrorFileNotFound = 6
};
typedef NS_ENUM(NSUInteger, MTLLanguageVersion) {
  MTLLanguageVersion1_0 = 65536, MTLLanguageVersion1_1 = 65537, MTLLanguageVersion1_2 = 65538, MTLLanguageVersion2_0 = 131072,
  MTLLanguageVersion2_1 = 131073, MTLLanguageVersion2_2 = 131074, MTLLanguageVersion2_3 = 131075, MTLLanguageVersion2_4 = 131076,
  MTLLanguageVersion3_0 = 196608, MTLLanguageVersion3_1 = 196609, MTLLanguageVersion3_2 = 196610, MTLLanguageVersion4_0 = 262144,
  MTLLanguageVersion4_1 = 262145
};
typedef NS_ENUM(NSInteger, MTLLibraryType) {
  MTLLibraryTypeExecutable = 0, MTLLibraryTypeDynamic = 1
};
typedef NS_ENUM(NSInteger, MTLLibraryOptimizationLevel) {
  MTLLibraryOptimizationLevelDefault = 0, MTLLibraryOptimizationLevelSize = 1
};
typedef NS_ENUM(NSInteger, MTLCompileSymbolVisibility) {
  MTLCompileSymbolVisibilityDefault = 0, MTLCompileSymbolVisibilityHidden = 1
};
typedef NS_OPTIONS(NSUInteger, MTLPipelineOption) {
  MTLPipelineOptionNone = 0, MTLPipelineOptionArgumentInfo = 1, MTLPipelineOptionBindingInfo = 1,
  MTLPipelineOptionBufferTypeInfo = 2, MTLPipelineOptionFailOnBinaryArchiveMiss = 4
};
typedef NS_ENUM(NSUInteger, MTLMutability) {
  MTLMutabilityDefault = 0, MTLMutabilityMutable = 1, MTLMutabilityImmutable = 2
};
typedef NS_OPTIONS(NSUInteger, MTLBlitOption) {
  MTLBlitOptionNone = 0, MTLBlitOptionDepthFromDepthStencil = 1, MTLBlitOptionStencilFromDepthStencil = 2,
  MTLBlitOptionRowLinearPVRTC = 4
};
typedef NS_ENUM(NSUInteger, MTLFeatureSet) {
  MTLFeatureSet_iOS_GPUFamily1_v1 = 0, MTLFeatureSet_iOS_GPUFamily2_v1 = 1, MTLFeatureSet_iOS_GPUFamily1_v2 = 2,
  MTLFeatureSet_iOS_GPUFamily2_v2 = 3, MTLFeatureSet_iOS_GPUFamily3_v1 = 4, MTLFeatureSet_iOS_GPUFamily1_v3 = 5,
  MTLFeatureSet_iOS_GPUFamily2_v3 = 6, MTLFeatureSet_iOS_GPUFamily3_v2 = 7, MTLFeatureSet_iOS_GPUFamily1_v4 = 8,
  MTLFeatureSet_iOS_GPUFamily2_v4 = 9, MTLFeatureSet_iOS_GPUFamily3_v3 = 10, MTLFeatureSet_iOS_GPUFamily4_v1 = 11,
  MTLFeatureSet_iOS_GPUFamily1_v5 = 12, MTLFeatureSet_iOS_GPUFamily2_v5 = 13, MTLFeatureSet_iOS_GPUFamily3_v4 = 14,
  MTLFeatureSet_iOS_GPUFamily4_v2 = 15, MTLFeatureSet_iOS_GPUFamily5_v1 = 16, MTLFeatureSet_tvOS_GPUFamily1_v1 = 30000,
  MTLFeatureSet_TVOS_GPUFamily1_v1 = 30000, MTLFeatureSet_tvOS_GPUFamily1_v2 = 30001, MTLFeatureSet_tvOS_GPUFamily1_v3 = 30002,
  MTLFeatureSet_tvOS_GPUFamily2_v1 = 30003, MTLFeatureSet_tvOS_GPUFamily1_v4 = 30004, MTLFeatureSet_tvOS_GPUFamily2_v2 = 30005
};
typedef NS_ENUM(NSInteger, MTLGPUFamily) {
  MTLGPUFamilyApple1 = 1001, MTLGPUFamilyApple2 = 1002, MTLGPUFamilyApple3 = 1003, MTLGPUFamilyApple4 = 1004,
  MTLGPUFamilyApple5 = 1005, MTLGPUFamilyApple6 = 1006, MTLGPUFamilyApple7 = 1007, MTLGPUFamilyApple8 = 1008,
  MTLGPUFamilyApple9 = 1009, MTLGPUFamilyApple10 = 1010, MTLGPUFamilyApple11 = 1011, MTLGPUFamilyMac1 = 2001,
  MTLGPUFamilyMac2 = 2002, MTLGPUFamilyCommon1 = 3001, MTLGPUFamilyCommon2 = 3002, MTLGPUFamilyCommon3 = 3003,
  MTLGPUFamilyMacCatalyst1 = 4001, MTLGPUFamilyMacCatalyst2 = 4002, MTLGPUFamilyMetal3 = 5001, MTLGPUFamilyMetal4 = 5002
};
typedef NS_ENUM(NSUInteger, MTLArgumentBuffersTier) {
  MTLArgumentBuffersTier1 = 0, MTLArgumentBuffersTier2 = 1
};
typedef NS_ENUM(NSUInteger, MTLReadWriteTextureTier) {
  MTLReadWriteTextureTierNone = 0, MTLReadWriteTextureTier1 = 1, MTLReadWriteTextureTier2 = 2
};
typedef NS_ENUM(NSInteger, MTLHeapType) {
  MTLHeapTypeAutomatic = 0, MTLHeapTypePlacement = 1, MTLHeapTypeSparse = 2
};
typedef NS_ENUM(NSInteger, MTLSparsePageSize) {
  MTLSparsePageSize16 = 101, MTLSparsePageSize64 = 102, MTLSparsePageSize256 = 103
};
typedef NS_ENUM(NSInteger, MTLCaptureError) {
  MTLCaptureErrorNotSupported = 1, MTLCaptureErrorAlreadyCapturing = 2, MTLCaptureErrorInvalidDescriptor = 3
};
typedef NS_ENUM(NSInteger, MTLCaptureDestination) {
  MTLCaptureDestinationDeveloperTools = 1, MTLCaptureDestinationGPUTraceDocument = 2
};
typedef NS_OPTIONS(NSUInteger, MTLBarrierScope) {
  MTLBarrierScopeBuffers = 1, MTLBarrierScopeTextures = 2, MTLBarrierScopeRenderTargets = 4
};
typedef NS_OPTIONS(NSUInteger, MTLResourceUsage) {
  MTLResourceUsageRead = 1, MTLResourceUsageWrite = 2, MTLResourceUsageSample = 4
};
typedef NS_ENUM(NSInteger, MTLBindingType) {
  MTLBindingTypeBuffer = 0, MTLBindingTypeThreadgroupMemory = 1, MTLBindingTypeTexture = 2, MTLBindingTypeSampler = 3,
  MTLBindingTypeImageblockData = 16, MTLBindingTypeImageblock = 17, MTLBindingTypeVisibleFunctionTable = 24,
  MTLBindingTypePrimitiveAccelerationStructure = 25, MTLBindingTypeInstanceAccelerationStructure = 26,
  MTLBindingTypeIntersectionFunctionTable = 27, MTLBindingTypeObjectPayload = 34, MTLBindingTypeTensor = 37
};
typedef NS_ENUM(NSUInteger, MTLBindingAccess) {
  MTLBindingAccessReadOnly = 0, MTLBindingAccessReadWrite = 1, MTLBindingAccessWriteOnly = 2
};
typedef NS_ENUM(NSUInteger, MTLArgumentType) {
  MTLArgumentTypeBuffer = 0, MTLArgumentTypeThreadgroupMemory = 1, MTLArgumentTypeTexture = 2, MTLArgumentTypeSampler = 3,
  MTLArgumentTypeImageblockData = 16, MTLArgumentTypeImageblock = 17, MTLArgumentTypeVisibleFunctionTable = 24,
  MTLArgumentTypePrimitiveAccelerationStructure = 25, MTLArgumentTypeInstanceAccelerationStructure = 26,
  MTLArgumentTypeIntersectionFunctionTable = 27
};
typedef MTLBindingAccess MTLArgumentAccess;
typedef NS_ENUM(NSUInteger, MTLCounterSamplingPoint) {
  MTLCounterSamplingPointAtStageBoundary = 0, MTLCounterSamplingPointAtDrawBoundary = 1,
  MTLCounterSamplingPointAtDispatchBoundary = 2, MTLCounterSamplingPointAtTileDispatchBoundary = 3,
  MTLCounterSamplingPointAtBlitBoundary = 4
};
typedef NS_OPTIONS(NSUInteger, MTLFunctionOptions) {
  MTLFunctionOptionNone = 0, MTLFunctionOptionCompileToBinary = 1, MTLFunctionOptionStoreFunctionInMetalPipelinesScript = 2,
  MTLFunctionOptionStoreFunctionInMetalScript = 2, MTLFunctionOptionFailOnBinaryArchiveMiss = 4,
  MTLFunctionOptionPipelineIndependent = 8
};
typedef NS_ENUM(NSUInteger, MTLPatchType) {
  MTLPatchTypeNone = 0, MTLPatchTypeTriangle = 1, MTLPatchTypeQuad = 2
};
typedef NS_ENUM(NSUInteger, MTLTessellationPartitionMode) {
  MTLTessellationPartitionModePow2 = 0, MTLTessellationPartitionModeInteger = 1, MTLTessellationPartitionModeFractionalOdd = 2,
  MTLTessellationPartitionModeFractionalEven = 3
};
typedef NS_ENUM(NSUInteger, MTLTessellationFactorStepFunction) {
  MTLTessellationFactorStepFunctionConstant = 0, MTLTessellationFactorStepFunctionPerPatch = 1,
  MTLTessellationFactorStepFunctionPerInstance = 2, MTLTessellationFactorStepFunctionPerPatchAndPerInstance = 3
};
typedef NS_ENUM(NSUInteger, MTLTessellationFactorFormat) {
  MTLTessellationFactorFormatHalf = 0
};
typedef NS_ENUM(NSUInteger, MTLTessellationControlPointIndexType) {
  MTLTessellationControlPointIndexTypeNone = 0, MTLTessellationControlPointIndexTypeUInt16 = 1,
  MTLTessellationControlPointIndexTypeUInt32 = 2
};
typedef NS_ENUM(NSInteger, MTLDeviceError) {
  MTLDeviceErrorNone = 0, MTLDeviceErrorNotSupported = 1
};
FOUNDATION_EXPORT NSErrorDomain const MTLCounterErrorDomain;
typedef NS_ERROR_ENUM(MTLCounterErrorDomain, MTLCounterSampleBufferError) {
  MTLCounterSampleBufferErrorOutOfMemory = 0, MTLCounterSampleBufferErrorInvalid = 1, MTLCounterSampleBufferErrorInternal = 2
};
typedef NS_ENUM(NSUInteger, MTLFunctionLogType) {
  MTLFunctionLogTypeValidation = 0
};
typedef NS_ENUM(NSInteger, MTLMathMode) {
  MTLMathModeSafe = 0, MTLMathModeRelaxed = 1, MTLMathModeFast = 2
};
typedef NS_ENUM(NSInteger, MTLMathFloatingPointFunctions) {
  MTLMathFloatingPointFunctionsFast = 0, MTLMathFloatingPointFunctionsPrecise = 1
};
typedef NS_OPTIONS(NSUInteger, MTLIndirectCommandType) {
  MTLIndirectCommandTypeDraw = 1, MTLIndirectCommandTypeDrawIndexed = 2, MTLIndirectCommandTypeDrawPatches = 4,
  MTLIndirectCommandTypeDrawIndexedPatches = 8, MTLIndirectCommandTypeConcurrentDispatch = 32,
  MTLIndirectCommandTypeConcurrentDispatchThreads = 64, MTLIndirectCommandTypeDrawMeshThreadgroups = 128,
  MTLIndirectCommandTypeDrawMeshThreads = 256
};
typedef NS_ENUM(NSInteger, MTLShaderValidation) {
  MTLShaderValidationDefault = 0, MTLShaderValidationEnabled = 1, MTLShaderValidationDisabled = 2
};
FOUNDATION_EXPORT NSErrorDomain const MTLBinaryArchiveDomain;
typedef NS_ERROR_ENUM(MTLBinaryArchiveDomain, MTLBinaryArchiveError) {
  MTLBinaryArchiveErrorNone = 0, MTLBinaryArchiveErrorInvalidFile = 1, MTLBinaryArchiveErrorUnexpectedElement = 2,
  MTLBinaryArchiveErrorCompilationFailure = 3, MTLBinaryArchiveErrorInternalError = 4
};
typedef NS_ENUM(NSInteger, MTLIOPriority) { MTLIOPriorityHigh = 0, MTLIOPriorityNormal = 1, MTLIOPriorityLow = 2 };
typedef NS_ENUM(NSInteger, MTLIOCommandQueueType) { MTLIOCommandQueueTypeConcurrent = 0, MTLIOCommandQueueTypeSerial = 1 };
typedef NS_ENUM(NSInteger, MTLIOStatus) { MTLIOStatusPending = 0, MTLIOStatusCancelled = 1, MTLIOStatusError = 2, MTLIOStatusComplete = 3 };
typedef NS_ENUM(NSInteger, MTLIOCompressionMethod) {
  MTLIOCompressionMethodZlib = 0, MTLIOCompressionMethodLZFSE = 1, MTLIOCompressionMethodLZ4 = 2, MTLIOCompressionMethodLZMA = 3,
  MTLIOCompressionMethodLZBitmap = 4
};
FOUNDATION_EXPORT NSErrorDomain const MTLIOErrorDomain;
typedef NS_ERROR_ENUM(MTLIOErrorDomain, MTLIOError) { MTLIOErrorURLInvalid = 1, MTLIOErrorInternal = 2 };
#endif
