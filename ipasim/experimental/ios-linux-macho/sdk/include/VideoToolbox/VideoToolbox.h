#ifndef APX_VIDEOTOOLBOX_H
#define APX_VIDEOTOOLBOX_H
// The runner has no encoders, and decoders with the plugin "video" (PLUGINS.md). Without them a session is not made, with the error of a device that
// lacks the codec.
#include <CoreMedia/CoreMedia.h>
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
typedef CFTypeRef VTSessionRef;
typedef struct CF_BRIDGED_TYPE(id) OpaqueVTCompressionSession *VTCompressionSessionRef;
typedef struct CF_BRIDGED_TYPE(id) OpaqueVTDecompressionSession *VTDecompressionSessionRef;
typedef uint32_t VTEncodeInfoFlags, VTDecodeInfoFlags, VTDecodeFrameFlags;
enum {
  kVTPropertyNotSupportedErr = -12900, kVTPropertyReadOnlyErr = -12901, kVTParameterErr = -12902, kVTInvalidSessionErr = -12903, kVTAllocationFailedErr = -12904,
  kVTCouldNotFindVideoDecoderErr = -12906, kVTCouldNotCreateInstanceErr = -12907, kVTCouldNotFindVideoEncoderErr = -12908,
  kVTVideoDecoderBadDataErr = -12909, kVTVideoDecoderUnsupportedDataFormatErr = -12910, kVTVideoDecoderMalfunctionErr = -12911, kVTPixelTransferNotSupportedErr = -12905,
};
enum {  // GUESS: the values, which the documentation does not give
  kVTDecodeFrame_EnableAsynchronousDecompression = 1u << 0, kVTDecodeFrame_DoNotOutputFrame = 1u << 1, kVTDecodeFrame_1xRealTimePlayback = 1u << 2,
  kVTDecodeFrame_EnableTemporalProcessing = 1u << 3,
  kVTDecodeInfo_Asynchronous = 1u << 0, kVTDecodeInfo_FrameDropped = 1u << 1, kVTDecodeInfo_ImageBufferModifiable = 1u << 2,
};
typedef void (*VTCompressionOutputCallback)(void *_Nullable outputCallbackRefCon, void *_Nullable sourceFrameRefCon, OSStatus status, VTEncodeInfoFlags infoFlags,
                                            CMSampleBufferRef _Nullable sampleBuffer);
typedef void (*VTDecompressionOutputCallback)(void *_Nullable decompressionOutputRefCon, void *_Nullable sourceFrameRefCon, OSStatus status, VTDecodeInfoFlags infoFlags,
                                              CVImageBufferRef _Nullable imageBuffer, CMTime presentationTimeStamp, CMTime presentationDuration);
typedef struct { VTDecompressionOutputCallback _Nullable decompressionOutputCallback; void *_Nullable decompressionOutputRefCon; } VTDecompressionOutputCallbackRecord;
OSStatus VTCompressionSessionCreate(CFAllocatorRef _Nullable allocator, int32_t width, int32_t height, CMVideoCodecType codecType, CFDictionaryRef _Nullable encoderSpecification,
                                    CFDictionaryRef _Nullable sourceImageBufferAttributes, CFAllocatorRef _Nullable compressedDataAllocator,
                                    VTCompressionOutputCallback _Nullable outputCallback, void *_Nullable outputCallbackRefCon,
                                    VTCompressionSessionRef CF_RETURNS_RETAINED _Nullable *_Nonnull compressionSessionOut);
void VTCompressionSessionInvalidate(VTCompressionSessionRef session);
CVPixelBufferPoolRef _Nullable VTCompressionSessionGetPixelBufferPool(VTCompressionSessionRef session);
OSStatus VTCompressionSessionPrepareToEncodeFrames(VTCompressionSessionRef session);
OSStatus VTCompressionSessionEncodeFrame(VTCompressionSessionRef session, CVImageBufferRef imageBuffer, CMTime presentationTimeStamp, CMTime duration,
                                         CFDictionaryRef _Nullable frameProperties, void *_Nullable sourceFrameRefcon, VTEncodeInfoFlags *_Nullable infoFlagsOut);
OSStatus VTCompressionSessionCompleteFrames(VTCompressionSessionRef session, CMTime completeUntilPresentationTimeStamp);
OSStatus VTDecompressionSessionCreate(CFAllocatorRef _Nullable allocator, CMVideoFormatDescriptionRef videoFormatDescription, CFDictionaryRef _Nullable videoDecoderSpecification,
                                      CFDictionaryRef _Nullable destinationImageBufferAttributes, const VTDecompressionOutputCallbackRecord *_Nullable outputCallback,
                                      VTDecompressionSessionRef CF_RETURNS_RETAINED _Nullable *_Nonnull decompressionSessionOut);
void VTDecompressionSessionInvalidate(VTDecompressionSessionRef session);
OSStatus VTDecompressionSessionDecodeFrame(VTDecompressionSessionRef session, CMSampleBufferRef sampleBuffer, VTDecodeFrameFlags decodeFlags, void *_Nullable sourceFrameRefCon,
                                           VTDecodeInfoFlags *_Nullable infoFlagsOut);
OSStatus VTDecompressionSessionFinishDelayedFrames(VTDecompressionSessionRef session);
OSStatus VTDecompressionSessionWaitForAsynchronousFrames(VTDecompressionSessionRef session);
Boolean VTDecompressionSessionCanAcceptFormatDescription(VTDecompressionSessionRef session, CMFormatDescriptionRef newFormatDesc);
Boolean VTIsHardwareDecodeSupported(CMVideoCodecType codecType);
OSStatus VTSessionSetProperty(VTSessionRef session, CFStringRef propertyKey, CFTypeRef _Nullable propertyValue);
OSStatus VTSessionSetProperties(VTSessionRef session, CFDictionaryRef propertyDictionary);
OSStatus VTSessionCopyProperty(VTSessionRef session, CFStringRef propertyKey, CFAllocatorRef _Nullable allocator, void *_Nullable propertyValueOut);
OSStatus VTCopySupportedPropertyDictionaryForEncoder(int32_t width, int32_t height, CMVideoCodecType codecType, CFDictionaryRef _Nullable encoderSpecification,
                                                     CFStringRef CF_RETURNS_RETAINED _Nullable *_Nullable encoderIDOut,
                                                     CFDictionaryRef CF_RETURNS_RETAINED _Nullable *_Nullable supportedPropertiesOut);
extern const CFStringRef kVTCompressionPropertyKey_AllowFrameReordering, kVTCompressionPropertyKey_AverageBitRate, kVTCompressionPropertyKey_ColorPrimaries,
    kVTCompressionPropertyKey_DataRateLimits, kVTCompressionPropertyKey_ExpectedFrameRate, kVTCompressionPropertyKey_MaxAllowedFrameQP,
    kVTCompressionPropertyKey_MaxH264SliceBytes, kVTCompressionPropertyKey_MaxKeyFrameInterval, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
    kVTCompressionPropertyKey_MoreFramesAfterEnd, kVTCompressionPropertyKey_MoreFramesBeforeStart, kVTCompressionPropertyKey_PixelAspectRatio,
    kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kVTCompressionPropertyKey_ProfileLevel, kVTCompressionPropertyKey_RealTime,
    kVTCompressionPropertyKey_TransferFunction, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, kVTCompressionPropertyKey_YCbCrMatrix,
    kVTDecompressionPropertyKey_DeinterlaceMode, kVTDecompressionPropertyKey_FieldMode, kVTDecompressionPropertyKey_RealTime,
    kVTDecompressionProperty_DeinterlaceMode_Temporal, kVTDecompressionProperty_FieldMode_DeinterlaceFields, kVTEncodeFrameOptionKey_ForceKeyFrame,
    kVTProfileLevel_H264_Baseline_1_3, kVTProfileLevel_H264_Baseline_3_0, kVTProfileLevel_H264_Baseline_3_1,
    kVTProfileLevel_H264_Baseline_3_2, kVTProfileLevel_H264_Baseline_4_0, kVTProfileLevel_H264_Baseline_4_1,
    kVTProfileLevel_H264_Baseline_4_2, kVTProfileLevel_H264_Baseline_5_0, kVTProfileLevel_H264_Baseline_5_1,
    kVTProfileLevel_H264_Baseline_5_2, kVTProfileLevel_H264_Baseline_AutoLevel, kVTProfileLevel_H264_High_3_0,
    kVTProfileLevel_H264_High_3_1, kVTProfileLevel_H264_High_3_2, kVTProfileLevel_H264_High_4_0,
    kVTProfileLevel_H264_High_4_1, kVTProfileLevel_H264_High_4_2, kVTProfileLevel_H264_High_5_0,
    kVTProfileLevel_H264_High_5_1, kVTProfileLevel_H264_High_5_2, kVTProfileLevel_H264_High_AutoLevel,
    kVTProfileLevel_H264_Main_3_0, kVTProfileLevel_H264_Main_3_1, kVTProfileLevel_H264_Main_3_2,
    kVTProfileLevel_H264_Main_4_0, kVTProfileLevel_H264_Main_4_1, kVTProfileLevel_H264_Main_4_2,
    kVTProfileLevel_H264_Main_5_0, kVTProfileLevel_H264_Main_5_1, kVTProfileLevel_H264_Main_5_2,
    kVTProfileLevel_H264_Main_AutoLevel, kVTPropertySupportedValueListKey, kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder,
    kVTVideoEncoderSpecification_EnableLowLatencyRateControl, kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder;
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
