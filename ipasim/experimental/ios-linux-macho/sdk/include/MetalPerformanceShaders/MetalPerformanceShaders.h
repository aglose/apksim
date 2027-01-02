// MetalPerformanceShaders from Apple's documentation: the filters for images, their statistics, and the product of matrices. What is for neural
// networks, for rays and MPSImage is not there, and neither is the coding of kernels.
#ifndef METALPERFORMANCESHADERS_H
#define METALPERFORMANCESHADERS_H
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>
typedef __attribute__((__ext_vector_type__(4))) float vector_float4;
typedef struct CGColorConversionInfo *CGColorConversionInfoRef;
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSUInteger, MPSKernelOptions) {
  MPSKernelOptionsNone = 0, MPSKernelOptionsSkipAPIValidation = 1, MPSKernelOptionsAllowReducedPrecision = 2, MPSKernelOptionsDisableInternalTiling = 4,
  MPSKernelOptionsInsertDebugGroups = 8, MPSKernelOptionsVerbose = 16
};
typedef NS_ENUM(NSUInteger, MPSImageEdgeMode) {
  MPSImageEdgeModeZero = 0, MPSImageEdgeModeClamp = 1, MPSImageEdgeModeMirror = 2, MPSImageEdgeModeMirrorWithEdge = 3, MPSImageEdgeModeConstant = 4
};
typedef NS_ENUM(NSUInteger, MPSAlphaType) { MPSAlphaTypeNonPremultiplied = 0, MPSAlphaTypeAlphaIsOne = 1, MPSAlphaTypePremultiplied = 2 };
typedef NS_ENUM(uint32_t, MPSDataType) {
  MPSDataTypeInvalid = 0, MPSDataTypeFloatBit = 0x10000000, MPSDataTypeFloat32 = 0x10000020, MPSDataTypeFloat16 = 0x10000010, MPSDataTypeSignedBit = 0x20000000,
  MPSDataTypeInt8 = 0x20000008, MPSDataTypeInt16 = 0x20000010, MPSDataTypeInt32 = 0x20000020, MPSDataTypeUInt8 = 8, MPSDataTypeUInt16 = 16, MPSDataTypeUInt32 = 32,
  MPSDataTypeNormalizedBit = 0x40000000, MPSDataTypeUnorm1 = 0x40000001, MPSDataTypeUnorm8 = 0x40000008
};
typedef struct { NSInteger x, y, z; } MPSOffset;
typedef struct MPSOrigin { double x, y, z; } MPSOrigin;
typedef struct MPSSize { double width, height, depth; } MPSSize;
typedef struct MPSRegion { MPSOrigin origin; MPSSize size; } MPSRegion;
typedef struct MPSScaleTransform { double scaleX, scaleY, translateX, translateY; } MPSScaleTransform;
typedef struct { NSUInteger numberOfHistogramEntries; BOOL histogramForAlpha; vector_float4 minPixelValue, maxPixelValue; } MPSImageHistogramInfo;
FOUNDATION_EXPORT const MTLRegion MPSRectNoClip;
FOUNDATION_EXPORT BOOL MPSSupportsMTLDevice(id<MTLDevice> _Nullable device);

@interface MPSKernel : NSObject <NSCopying>
- (instancetype)initWithDevice:(id<MTLDevice>)device NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)copyWithZone:(nullable NSZone *)zone device:(nullable id<MTLDevice>)device;
@property(nonatomic) MPSKernelOptions options;
@property(nonatomic, strong, readonly) id<MTLDevice> device;
@property(copy, nullable) NSString *label;
@end
typedef id<MTLTexture> _Nonnull (^MPSCopyAllocator)(MPSKernel *filter, id<MTLCommandBuffer> commandBuffer, id<MTLTexture> sourceTexture);
@interface MPSUnaryImageKernel : MPSKernel
@property(nonatomic) MPSOffset offset;
@property(nonatomic) MTLRegion clipRect;
@property(nonatomic) MPSImageEdgeMode edgeMode;
- (BOOL)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer inPlaceTexture:(id<MTLTexture> _Nonnull __strong *_Nonnull)texture
        fallbackCopyAllocator:(nullable MPSCopyAllocator)copyAllocator NS_SWIFT_NAME(encode(commandBuffer:inPlaceTexture:fallbackCopyAllocator:));
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer sourceTexture:(id<MTLTexture>)sourceTexture destinationTexture:(id<MTLTexture>)destinationTexture
    NS_SWIFT_NAME(encode(commandBuffer:sourceTexture:destinationTexture:));
- (MPSRegion)sourceRegionForDestinationSize:(MTLSize)destinationSize NS_SWIFT_NAME(sourceRegion(destinationSize:));
@end
@interface MPSBinaryImageKernel : MPSKernel
@property(nonatomic) MPSOffset primaryOffset, secondaryOffset;
@property(nonatomic) MPSImageEdgeMode primaryEdgeMode, secondaryEdgeMode;
@property(nonatomic) MTLRegion clipRect;
- (BOOL)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer primaryTexture:(id<MTLTexture>)primaryTexture
      inPlaceSecondaryTexture:(id<MTLTexture> _Nonnull __strong *_Nonnull)inPlaceSecondaryTexture fallbackCopyAllocator:(nullable MPSCopyAllocator)copyAllocator
    NS_SWIFT_NAME(encode(commandBuffer:primaryTexture:inPlaceSecondaryTexture:fallbackCopyAllocator:));
- (BOOL)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer inPlacePrimaryTexture:(id<MTLTexture> _Nonnull __strong *_Nonnull)inPlacePrimaryTexture
             secondaryTexture:(id<MTLTexture>)secondaryTexture fallbackCopyAllocator:(nullable MPSCopyAllocator)copyAllocator
    NS_SWIFT_NAME(encode(commandBuffer:inPlacePrimaryTexture:secondaryTexture:fallbackCopyAllocator:));
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer primaryTexture:(id<MTLTexture>)primaryTexture secondaryTexture:(id<MTLTexture>)secondaryTexture
           destinationTexture:(id<MTLTexture>)destinationTexture NS_SWIFT_NAME(encode(commandBuffer:primaryTexture:secondaryTexture:destinationTexture:));
- (MPSRegion)primarySourceRegionForDestinationSize:(MTLSize)destinationSize;
- (MPSRegion)secondarySourceRegionForDestinationSize:(MTLSize)destinationSize;
@end

// ---- Sizes ----
@interface MPSImageScale : MPSUnaryImageKernel
@property(nonatomic, nullable) const MPSScaleTransform *scaleTransform;
@end
@interface MPSImageBilinearScale : MPSImageScale
@end
@interface MPSImageLanczosScale : MPSImageScale
@end
@interface MPSImageTranspose : MPSUnaryImageKernel
@end
@interface MPSImagePyramid : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device centerWeight:(float)centerWeight;
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight weights:(const float *)kernelWeights;
@property(nonatomic, readonly) NSUInteger kernelWidth, kernelHeight;
@end
@interface MPSImageGaussianPyramid : MPSImagePyramid
@end

// ---- Neighbours ----
@interface MPSImageConvolution : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight weights:(const float *)kernelWeights;
@property(nonatomic, readonly) NSUInteger kernelWidth, kernelHeight;
@property(nonatomic) float bias;
@end
@interface MPSImageLaplacian : MPSUnaryImageKernel
@property(nonatomic) float bias;
@end
@interface MPSImageBox : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight;
@property(nonatomic, readonly) NSUInteger kernelWidth, kernelHeight;
@end
@interface MPSImageTent : MPSImageBox
@end
@interface MPSImageGaussianBlur : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device sigma:(float)sigma;
@property(nonatomic, readonly) float sigma;
@end
@interface MPSImageSobel : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device linearGrayColorTransform:(const float *)transform;
@property(nonatomic, readonly) const float *colorTransform;
@end
@interface MPSImageMedian : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelDiameter:(NSUInteger)kernelDiameter;
@property(nonatomic, readonly) NSUInteger kernelDiameter;
+ (NSUInteger)maxKernelDiameter;
+ (NSUInteger)minKernelDiameter;
@end
@interface MPSImageAreaMax : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight;
@property(nonatomic, readonly) NSUInteger kernelWidth, kernelHeight;
@end
@interface MPSImageAreaMin : MPSImageAreaMax
@end
@interface MPSImageDilate : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight values:(const float *)values;
@property(nonatomic, readonly) NSUInteger kernelWidth, kernelHeight;
@end
@interface MPSImageErode : MPSImageDilate
@end

// ---- Single pixels ----
@interface MPSImageThresholdBinary : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device thresholdValue:(float)thresholdValue maximumValue:(float)maximumValue linearGrayColorTransform:(const float *_Nullable)transform;
@property(nonatomic, readonly) float thresholdValue, maximumValue;
@property(nonatomic, readonly) const float *transform;
@end
@interface MPSImageThresholdBinaryInverse : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device thresholdValue:(float)thresholdValue maximumValue:(float)maximumValue linearGrayColorTransform:(const float *_Nullable)transform;
@property(nonatomic, readonly) float thresholdValue, maximumValue;
@property(nonatomic, readonly) const float *transform;
@end
@interface MPSImageThresholdTruncate : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device thresholdValue:(float)thresholdValue linearGrayColorTransform:(const float *_Nullable)transform;
@property(nonatomic, readonly) float thresholdValue;
@property(nonatomic, readonly) const float *transform;
@end
@interface MPSImageThresholdToZero : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device thresholdValue:(float)thresholdValue linearGrayColorTransform:(const float *_Nullable)transform;
@property(nonatomic, readonly) float thresholdValue;
@property(nonatomic, readonly) const float *transform;
@end
@interface MPSImageThresholdToZeroInverse : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device thresholdValue:(float)thresholdValue linearGrayColorTransform:(const float *_Nullable)transform;
@property(nonatomic, readonly) float thresholdValue;
@property(nonatomic, readonly) const float *transform;
@end
@interface MPSImageConversion : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device srcAlpha:(MPSAlphaType)srcAlpha destAlpha:(MPSAlphaType)destAlpha backgroundColor:(nullable CGFloat *)backgroundColor
                conversionInfo:(nullable CGColorConversionInfoRef)conversionInfo;
@property(nonatomic, readonly) MPSAlphaType sourceAlpha, destinationAlpha;
@end
@interface MPSImageArithmetic : MPSBinaryImageKernel
@property(nonatomic) float primaryScale, secondaryScale, bias, minimumValue, maximumValue;
@property(nonatomic) MTLSize primaryStrideInPixels, secondaryStrideInPixels;
@end
@interface MPSImageAdd : MPSImageArithmetic
@end
@interface MPSImageSubtract : MPSImageArithmetic
@end
@interface MPSImageMultiply : MPSImageArithmetic
@end
@interface MPSImageDivide : MPSImageArithmetic
@end

// ---- Sums and statistics ----
@interface MPSImageIntegral : MPSUnaryImageKernel
@end
@interface MPSImageIntegralOfSquares : MPSUnaryImageKernel
@end
@interface MPSImageHistogram : MPSKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device histogramInfo:(const MPSImageHistogramInfo *)histogramInfo;
@property(nonatomic) MTLRegion clipRectSource;
@property(nonatomic) BOOL zeroHistogram;
@property(nonatomic) vector_float4 minPixelThresholdValue;
@property(nonatomic, readonly) MPSImageHistogramInfo histogramInfo;
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer sourceTexture:(id<MTLTexture>)source histogram:(id<MTLBuffer>)histogram
              histogramOffset:(NSUInteger)histogramOffset NS_SWIFT_NAME(encode(to:sourceTexture:histogram:histogramOffset:));
- (size_t)histogramSizeForSourceFormat:(MTLPixelFormat)sourceFormat NS_SWIFT_NAME(histogramSize(forSourceFormat:));
@end
@interface MPSImageHistogramEqualization : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device histogramInfo:(const MPSImageHistogramInfo *)histogramInfo;
@property(nonatomic, readonly) MPSImageHistogramInfo histogramInfo;
- (void)encodeTransformToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer sourceTexture:(id<MTLTexture>)source histogram:(id<MTLBuffer>)histogram
                       histogramOffset:(NSUInteger)histogramOffset NS_SWIFT_NAME(encodeTransform(to:sourceTexture:histogram:histogramOffset:));
@end
@interface MPSImageHistogramSpecification : MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device histogramInfo:(const MPSImageHistogramInfo *)histogramInfo;
@property(nonatomic, readonly) MPSImageHistogramInfo histogramInfo;
- (void)encodeTransformToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer sourceTexture:(id<MTLTexture>)source sourceHistogram:(id<MTLBuffer>)sourceHistogram
                 sourceHistogramOffset:(NSUInteger)sourceHistogramOffset desiredHistogram:(id<MTLBuffer>)desiredHistogram
                desiredHistogramOffset:(NSUInteger)desiredHistogramOffset
    NS_SWIFT_NAME(encodeTransform(to:sourceTexture:sourceHistogram:sourceHistogramOffset:desiredHistogram:desiredHistogramOffset:));
@end
@interface MPSImageStatisticsMinAndMax : MPSUnaryImageKernel
@property(nonatomic) MTLRegion clipRectSource;
@end
@interface MPSImageStatisticsMeanAndVariance : MPSUnaryImageKernel
@property(nonatomic) MTLRegion clipRectSource;
@end
@interface MPSImageStatisticsMean : MPSUnaryImageKernel
@property(nonatomic) MTLRegion clipRectSource;
@end
@interface MPSImageReduceUnary : MPSUnaryImageKernel
@property(nonatomic) MTLRegion clipRectSource;
@end
@interface MPSImageReduceRowMin : MPSImageReduceUnary
@end
@interface MPSImageReduceRowMax : MPSImageReduceUnary
@end
@interface MPSImageReduceRowSum : MPSImageReduceUnary
@end
@interface MPSImageReduceRowMean : MPSImageReduceUnary
@end
@interface MPSImageReduceColumnMin : MPSImageReduceUnary
@end
@interface MPSImageReduceColumnMax : MPSImageReduceUnary
@end
@interface MPSImageReduceColumnSum : MPSImageReduceUnary
@end
@interface MPSImageReduceColumnMean : MPSImageReduceUnary
@end

// ---- Matrices ----
@interface MPSMatrixDescriptor : NSObject
+ (instancetype)matrixDescriptorWithDimensions:(NSUInteger)rows columns:(NSUInteger)columns rowBytes:(NSUInteger)rowBytes dataType:(MPSDataType)dataType;
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns rowBytes:(NSUInteger)rowBytes dataType:(MPSDataType)dataType;
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns matrices:(NSUInteger)matrices rowBytes:(NSUInteger)rowBytes
                             matrixBytes:(NSUInteger)matrixBytes dataType:(MPSDataType)dataType;
+ (size_t)rowBytesFromColumns:(NSUInteger)columns dataType:(MPSDataType)dataType;
+ (size_t)rowBytesForColumns:(NSUInteger)columns dataType:(MPSDataType)dataType;
@property(nonatomic) NSUInteger rows, columns, rowBytes;
@property(nonatomic) MPSDataType dataType;
@property(nonatomic, readonly) NSUInteger matrices, matrixBytes;
@end
@interface MPSMatrix : NSObject
- (instancetype)initWithBuffer:(id<MTLBuffer>)buffer descriptor:(MPSMatrixDescriptor *)descriptor;
- (instancetype)initWithBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset descriptor:(MPSMatrixDescriptor *)descriptor NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MPSMatrixDescriptor *)descriptor;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, strong, readonly) id<MTLDevice> device;
@property(nonatomic, readonly) NSUInteger rows, columns, matrices, rowBytes, matrixBytes, offset;
@property(nonatomic, readonly) MPSDataType dataType;
@property(nonatomic, readonly) id<MTLBuffer> data;
- (void)synchronizeOnCommandBuffer:(id<MTLCommandBuffer>)commandBuffer NS_SWIFT_NAME(synchronize(on:));
- (NSUInteger)resourceSize;
@end
@interface MPSMatrixMultiplication : MPSKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device transposeLeft:(BOOL)transposeLeft transposeRight:(BOOL)transposeRight resultRows:(NSUInteger)resultRows
                 resultColumns:(NSUInteger)resultColumns interiorColumns:(NSUInteger)interiorColumns alpha:(double)alpha beta:(double)beta;
- (instancetype)initWithDevice:(id<MTLDevice>)device resultRows:(NSUInteger)resultRows resultColumns:(NSUInteger)resultColumns interiorColumns:(NSUInteger)interiorColumns;
@property(nonatomic) MTLOrigin resultMatrixOrigin, leftMatrixOrigin, rightMatrixOrigin;
@property(nonatomic) NSUInteger batchStart, batchSize;
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer leftMatrix:(MPSMatrix *)leftMatrix rightMatrix:(MPSMatrix *)rightMatrix resultMatrix:(MPSMatrix *)resultMatrix
    NS_SWIFT_NAME(encode(commandBuffer:leftMatrix:rightMatrix:resultMatrix:));
@end
NS_ASSUME_NONNULL_END
#endif
