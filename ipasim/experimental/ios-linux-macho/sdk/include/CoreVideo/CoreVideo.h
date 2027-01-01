#ifndef APX_COREVIDEO_H
#define APX_COREVIDEO_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <IOSurface/IOSurfaceRef.h>
typedef struct CF_BRIDGED_TYPE(id) __CVBuffer *CVBufferRef;
typedef CVBufferRef CVImageBufferRef;
typedef CVImageBufferRef CVPixelBufferRef;
typedef struct CF_BRIDGED_TYPE(id) __CVPixelBufferPool *CVPixelBufferPoolRef;
typedef int32_t CVReturn;
typedef uint64_t CVOptionFlags;
enum {
  kCVReturnSuccess = 0,
  kCVReturnError = -6660,
  kCVReturnInvalidArgument = -6661,
  kCVReturnAllocationFailed = -6662,
  kCVReturnUnsupported = -6663,
  kCVReturnInvalidPixelFormat = -6680,
  kCVReturnInvalidSize = -6681,
  kCVReturnInvalidPixelBufferAttributes = -6682,
  kCVReturnPixelBufferNotMetalCompatible = -6684,
  kCVReturnInvalidPoolAttributes = -6691,
};
enum {
  kCVPixelFormatType_24RGB = 0x00000018,
  kCVPixelFormatType_32ARGB = 0x00000020,
  kCVPixelFormatType_24BGR = '24BG',
  kCVPixelFormatType_32BGRA = 'BGRA',
  kCVPixelFormatType_32ABGR = 'ABGR',
  kCVPixelFormatType_32RGBA = 'RGBA',
  kCVPixelFormatType_16LE565 = 'L565',
  kCVPixelFormatType_422YpCbCr8 = '2vuy',
  kCVPixelFormatType_422YpCbCr8_yuvs = 'yuvs',
  kCVPixelFormatType_420YpCbCr8Planar = 'y420',
  kCVPixelFormatType_420YpCbCr8PlanarFullRange = 'f420',
  kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange = '420v',
  kCVPixelFormatType_420YpCbCr8BiPlanarFullRange = '420f',
  kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange = 'x420',
  kCVPixelFormatType_420YpCbCr10BiPlanarFullRange = 'xf20',
  kCVPixelFormatType_OneComponent8 = 'L008',
  kCVPixelFormatType_TwoComponent8 = '2C08',
  kCVPixelFormatType_OneComponent16Half = 'L00h',
  kCVPixelFormatType_OneComponent32Float = 'L00f',
  kCVPixelFormatType_64RGBAHalf = 'RGhA',
};
typedef CF_OPTIONS(CVOptionFlags, CVPixelBufferLockFlags) { kCVPixelBufferLock_ReadOnly = 1 };
typedef CF_ENUM(uint32_t, CVAttachmentMode) { kCVAttachmentMode_ShouldNotPropagate = 0, kCVAttachmentMode_ShouldPropagate = 1 };
typedef struct { int32_t offset; uint32_t rowBytes; } CVPlanarComponentInfo;  // both big-endian
typedef struct { CVPlanarComponentInfo componentInfoY, componentInfoCbCr; } CVPlanarPixelBufferInfo_YCbCrBiPlanar;
typedef struct { CVPlanarComponentInfo componentInfoY, componentInfoCb, componentInfoCr; } CVPlanarPixelBufferInfo_YCbCrPlanar;
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
typedef void (*CVPixelBufferReleaseBytesCallback)(void *_Nullable releaseRefCon, const void *_Nullable baseAddress);
typedef void (*CVPixelBufferReleasePlanarBytesCallback)(void *_Nullable releaseRefCon, const void *_Nullable dataPtr, size_t dataSize,
                                                        size_t numberOfPlanes, const void *_Nullable planeAddresses[_Nullable]);

extern const CFStringRef kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferMemoryAllocatorKey,
    kCVPixelBufferExtendedPixelsLeftKey, kCVPixelBufferExtendedPixelsTopKey, kCVPixelBufferExtendedPixelsRightKey, kCVPixelBufferExtendedPixelsBottomKey,
    kCVPixelBufferBytesPerRowAlignmentKey, kCVPixelBufferPlaneAlignmentKey, kCVPixelBufferCGBitmapContextCompatibilityKey, kCVPixelBufferCGImageCompatibilityKey,
    kCVPixelBufferOpenGLCompatibilityKey, kCVPixelBufferOpenGLESCompatibilityKey, kCVPixelBufferMetalCompatibilityKey, kCVPixelBufferIOSurfacePropertiesKey,
    kCVPixelBufferIOSurfaceCoreAnimationCompatibilityKey,
    kCVPixelBufferOpenGLESTextureCacheCompatibilityKey, kCVPixelBufferPoolMinimumBufferCountKey, kCVPixelBufferPoolMaximumBufferAgeKey,
    kCVPixelBufferPoolAllocationThresholdKey;
extern const CFStringRef kCVBufferPropagatedAttachmentsKey, kCVBufferNonPropagatedAttachmentsKey, kCVImageBufferCGColorSpaceKey, kCVImageBufferCleanApertureKey,
    kCVImageBufferCleanApertureWidthKey, kCVImageBufferCleanApertureHeightKey, kCVImageBufferCleanApertureHorizontalOffsetKey, kCVImageBufferCleanApertureVerticalOffsetKey,
    kCVImageBufferPixelAspectRatioKey, kCVImageBufferPixelAspectRatioHorizontalSpacingKey, kCVImageBufferPixelAspectRatioVerticalSpacingKey,
    kCVImageBufferGammaLevelKey, kCVImageBufferICCProfileKey, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2,
    kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferYCbCrMatrix_SMPTE_240M_1995, kCVImageBufferYCbCrMatrix_ITU_R_2020, kCVImageBufferColorPrimariesKey,
    kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferColorPrimaries_EBU_3213, kCVImageBufferColorPrimaries_SMPTE_C,
    kCVImageBufferColorPrimaries_ITU_R_2020, kCVImageBufferColorPrimaries_P3_D65, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
    kCVImageBufferTransferFunction_SMPTE_240M_1995, kCVImageBufferTransferFunction_UseGamma, kCVImageBufferTransferFunction_ITU_R_2020,
    kCVImageBufferTransferFunction_sRGB, kCVImageBufferTransferFunction_ITU_R_2100_HLG, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,
    kCVImageBufferTransferFunction_SMPTE_ST_428_1, kCVImageBufferTransferFunction_Linear, kCVImageBufferChromaLocationTopFieldKey,
    kCVImageBufferChromaLocationBottomFieldKey, kCVImageBufferChromaLocation_Left, kCVImageBufferChromaLocation_Center, kCVImageBufferChromaLocation_TopLeft,
    kCVImageBufferChromaLocation_Top, kCVImageBufferChromaLocation_BottomLeft, kCVImageBufferChromaLocation_Bottom, kCVImageBufferChromaLocation_DV420;

CFTypeID CVPixelBufferGetTypeID(void);
CFTypeID CVPixelBufferPoolGetTypeID(void);
CVBufferRef _Nullable CVBufferRetain(CVBufferRef _Nullable buffer);
void CVBufferRelease(CVBufferRef CF_CONSUMED _Nullable buffer);
void CVBufferSetAttachment(CVBufferRef buffer, CFStringRef key, CFTypeRef value, CVAttachmentMode attachmentMode);
CFTypeRef _Nullable CVBufferGetAttachment(CVBufferRef buffer, CFStringRef key, CVAttachmentMode *_Nullable attachmentMode);
CFTypeRef _Nullable CVBufferCopyAttachment(CVBufferRef buffer, CFStringRef key, CVAttachmentMode *_Nullable attachmentMode) CF_RETURNS_RETAINED;
Boolean CVBufferHasAttachment(CVBufferRef buffer, CFStringRef key);
void CVBufferRemoveAttachment(CVBufferRef buffer, CFStringRef key);
void CVBufferRemoveAllAttachments(CVBufferRef buffer);
CFDictionaryRef _Nullable CVBufferGetAttachments(CVBufferRef buffer, CVAttachmentMode attachmentMode);
CFDictionaryRef _Nullable CVBufferCopyAttachments(CVBufferRef buffer, CVAttachmentMode attachmentMode) CF_RETURNS_RETAINED;
void CVBufferSetAttachments(CVBufferRef buffer, CFDictionaryRef theAttachments, CVAttachmentMode attachmentMode);
void CVBufferPropagateAttachments(CVBufferRef sourceBuffer, CVBufferRef destinationBuffer);
CGSize CVImageBufferGetEncodedSize(CVImageBufferRef imageBuffer);
CGSize CVImageBufferGetDisplaySize(CVImageBufferRef imageBuffer);
CGRect CVImageBufferGetCleanRect(CVImageBufferRef imageBuffer);
Boolean CVImageBufferIsFlipped(CVImageBufferRef imageBuffer);

CVPixelBufferRef _Nullable CVPixelBufferRetain(CVPixelBufferRef _Nullable texture);
void CVPixelBufferRelease(CVPixelBufferRef CF_CONSUMED _Nullable texture);
CVReturn CVPixelBufferCreate(CFAllocatorRef _Nullable allocator, size_t width, size_t height, OSType pixelFormatType,
                             CFDictionaryRef _Nullable pixelBufferAttributes, CVPixelBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull pixelBufferOut);
CVReturn CVPixelBufferCreateWithBytes(CFAllocatorRef _Nullable allocator, size_t width, size_t height, OSType pixelFormatType, void *baseAddress,
                                      size_t bytesPerRow, CVPixelBufferReleaseBytesCallback _Nullable releaseCallback, void *_Nullable releaseRefCon,
                                      CFDictionaryRef _Nullable pixelBufferAttributes, CVPixelBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull pixelBufferOut);
CVReturn CVPixelBufferCreateWithPlanarBytes(CFAllocatorRef _Nullable allocator, size_t width, size_t height, OSType pixelFormatType, void *_Nullable dataPtr,
                                            size_t dataSize, size_t numberOfPlanes, void *_Nullable planeBaseAddress[_Nonnull], size_t planeWidth[_Nonnull],
                                            size_t planeHeight[_Nonnull], size_t planeBytesPerRow[_Nonnull],
                                            CVPixelBufferReleasePlanarBytesCallback _Nullable releaseCallback, void *_Nullable releaseRefCon,
                                            CFDictionaryRef _Nullable pixelBufferAttributes,
                                            CVPixelBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull pixelBufferOut);
CVReturn CVPixelBufferCreateWithIOSurface(CFAllocatorRef _Nullable allocator, IOSurfaceRef surface, CFDictionaryRef _Nullable pixelBufferAttributes,
                                          CVPixelBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull pixelBufferOut);
IOSurfaceRef _Nullable CVPixelBufferGetIOSurface(CVPixelBufferRef _Nullable pixelBuffer);
CVReturn CVPixelBufferLockBaseAddress(CVPixelBufferRef pixelBuffer, CVPixelBufferLockFlags lockFlags);
CVReturn CVPixelBufferUnlockBaseAddress(CVPixelBufferRef pixelBuffer, CVPixelBufferLockFlags unlockFlags);
size_t CVPixelBufferGetWidth(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetHeight(CVPixelBufferRef pixelBuffer);
OSType CVPixelBufferGetPixelFormatType(CVPixelBufferRef pixelBuffer);
void *_Nullable CVPixelBufferGetBaseAddress(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetBytesPerRow(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetDataSize(CVPixelBufferRef pixelBuffer);
Boolean CVPixelBufferIsPlanar(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetPlaneCount(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetWidthOfPlane(CVPixelBufferRef pixelBuffer, size_t planeIndex);
size_t CVPixelBufferGetHeightOfPlane(CVPixelBufferRef pixelBuffer, size_t planeIndex);
void *_Nullable CVPixelBufferGetBaseAddressOfPlane(CVPixelBufferRef pixelBuffer, size_t planeIndex);
size_t CVPixelBufferGetBytesPerRowOfPlane(CVPixelBufferRef pixelBuffer, size_t planeIndex);
void CVPixelBufferGetExtendedPixels(CVPixelBufferRef pixelBuffer, size_t *_Nullable extraColumnsOnLeft, size_t *_Nullable extraColumnsOnRight,
                                    size_t *_Nullable extraRowsOnTop, size_t *_Nullable extraRowsOnBottom);
CVReturn CVPixelBufferFillExtendedPixels(CVPixelBufferRef pixelBuffer);

CVPixelBufferPoolRef _Nullable CVPixelBufferPoolRetain(CVPixelBufferPoolRef _Nullable pixelBufferPool);
void CVPixelBufferPoolRelease(CVPixelBufferPoolRef CF_CONSUMED _Nullable pixelBufferPool);
CVReturn CVPixelBufferPoolCreate(CFAllocatorRef _Nullable allocator, CFDictionaryRef _Nullable poolAttributes, CFDictionaryRef _Nullable pixelBufferAttributes,
                                 CVPixelBufferPoolRef CF_RETURNS_RETAINED _Nullable *_Nonnull poolOut);
CFDictionaryRef _Nullable CVPixelBufferPoolGetAttributes(CVPixelBufferPoolRef pool);
CFDictionaryRef _Nullable CVPixelBufferPoolGetPixelBufferAttributes(CVPixelBufferPoolRef pool);
CVReturn CVPixelBufferPoolCreatePixelBuffer(CFAllocatorRef _Nullable allocator, CVPixelBufferPoolRef pixelBufferPool,
                                            CVPixelBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull pixelBufferOut);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#include <CoreVideo/CVMetalTexture.h>
#endif
