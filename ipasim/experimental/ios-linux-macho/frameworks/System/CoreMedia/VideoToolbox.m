#include <VideoToolbox/VideoToolbox.h>
#include "apx.h"

OSStatus VTCompressionSessionCreate(CFAllocatorRef a, int32_t width, int32_t height, CMVideoCodecType codec, CFDictionaryRef encoder, CFDictionaryRef source, CFAllocatorRef data,
                                    VTCompressionOutputCallback callback, void *context, VTCompressionSessionRef *out) {
  apx_gap("VideoToolbox: no video encoder");
  if (out) *out = NULL;
  return kVTCouldNotFindVideoEncoderErr;
}
void VTCompressionSessionInvalidate(VTCompressionSessionRef s) {}
CVPixelBufferPoolRef VTCompressionSessionGetPixelBufferPool(VTCompressionSessionRef s) { return NULL; }
OSStatus VTCompressionSessionPrepareToEncodeFrames(VTCompressionSessionRef s) { return kVTInvalidSessionErr; }
OSStatus VTCompressionSessionEncodeFrame(VTCompressionSessionRef s, CVImageBufferRef b, CMTime at, CMTime duration, CFDictionaryRef properties, void *context, VTEncodeInfoFlags *flags) {
  return kVTInvalidSessionErr;
}
OSStatus VTCompressionSessionCompleteFrames(VTCompressionSessionRef s, CMTime until) { return kVTInvalidSessionErr; }
// A decoder has no property that changes anything here.
OSStatus VTSessionSetProperty(VTSessionRef s, CFStringRef key, CFTypeRef value) { return s ? kVTPropertyNotSupportedErr : kVTInvalidSessionErr; }
OSStatus VTSessionSetProperties(VTSessionRef s, CFDictionaryRef properties) { return s ? kVTPropertyNotSupportedErr : kVTInvalidSessionErr; }
OSStatus VTSessionCopyProperty(VTSessionRef s, CFStringRef key, CFAllocatorRef a, void *out) { return s ? kVTPropertyNotSupportedErr : kVTInvalidSessionErr; }
OSStatus VTCopySupportedPropertyDictionaryForEncoder(int32_t width, int32_t height, CMVideoCodecType codec, CFDictionaryRef encoder, CFStringRef *name, CFDictionaryRef *properties) {
  apx_gap("VideoToolbox: no video encoder");
  if (name) *name = NULL;
  if (properties) *properties = NULL;
  return kVTCouldNotFindVideoEncoderErr;
}

// GUESS: the text of these; no session here reads them.
#define S(name) const CFStringRef name = CFSTR(#name);
S(kVTCompressionPropertyKey_AllowFrameReordering) S(kVTCompressionPropertyKey_AverageBitRate) S(kVTCompressionPropertyKey_ColorPrimaries)
S(kVTCompressionPropertyKey_DataRateLimits) S(kVTCompressionPropertyKey_ExpectedFrameRate) S(kVTCompressionPropertyKey_MaxAllowedFrameQP)
S(kVTCompressionPropertyKey_MaxH264SliceBytes) S(kVTCompressionPropertyKey_MaxKeyFrameInterval) S(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration)
S(kVTCompressionPropertyKey_MoreFramesAfterEnd) S(kVTCompressionPropertyKey_MoreFramesBeforeStart) S(kVTCompressionPropertyKey_PixelAspectRatio)
S(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality) S(kVTCompressionPropertyKey_ProfileLevel) S(kVTCompressionPropertyKey_RealTime)
S(kVTCompressionPropertyKey_TransferFunction) S(kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder) S(kVTCompressionPropertyKey_YCbCrMatrix)
S(kVTDecompressionPropertyKey_DeinterlaceMode) S(kVTDecompressionPropertyKey_FieldMode) S(kVTDecompressionPropertyKey_RealTime)
S(kVTDecompressionProperty_DeinterlaceMode_Temporal) S(kVTDecompressionProperty_FieldMode_DeinterlaceFields) S(kVTEncodeFrameOptionKey_ForceKeyFrame)
S(kVTProfileLevel_H264_Baseline_1_3) S(kVTProfileLevel_H264_Baseline_3_0) S(kVTProfileLevel_H264_Baseline_3_1)
S(kVTProfileLevel_H264_Baseline_3_2) S(kVTProfileLevel_H264_Baseline_4_0) S(kVTProfileLevel_H264_Baseline_4_1)
S(kVTProfileLevel_H264_Baseline_4_2) S(kVTProfileLevel_H264_Baseline_5_0) S(kVTProfileLevel_H264_Baseline_5_1)
S(kVTProfileLevel_H264_Baseline_5_2) S(kVTProfileLevel_H264_Baseline_AutoLevel) S(kVTProfileLevel_H264_High_3_0)
S(kVTProfileLevel_H264_High_3_1) S(kVTProfileLevel_H264_High_3_2) S(kVTProfileLevel_H264_High_4_0)
S(kVTProfileLevel_H264_High_4_1) S(kVTProfileLevel_H264_High_4_2) S(kVTProfileLevel_H264_High_5_0)
S(kVTProfileLevel_H264_High_5_1) S(kVTProfileLevel_H264_High_5_2) S(kVTProfileLevel_H264_High_AutoLevel)
S(kVTProfileLevel_H264_Main_3_0) S(kVTProfileLevel_H264_Main_3_1) S(kVTProfileLevel_H264_Main_3_2)
S(kVTProfileLevel_H264_Main_4_0) S(kVTProfileLevel_H264_Main_4_1) S(kVTProfileLevel_H264_Main_4_2)
S(kVTProfileLevel_H264_Main_5_0) S(kVTProfileLevel_H264_Main_5_1) S(kVTProfileLevel_H264_Main_5_2)
S(kVTProfileLevel_H264_Main_AutoLevel) S(kVTPropertySupportedValueListKey) S(kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder)
S(kVTVideoEncoderSpecification_EnableLowLatencyRateControl) S(kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder)
