#ifndef APX_COREMEDIA_H
#define APX_COREMEDIA_H
#include <CoreAudioTypes/CoreAudioTypes.h>
#include <CoreMedia/CMSync.h>
#include <CoreMedia/CMTime.h>
#include <CoreVideo/CoreVideo.h>
#include <dispatch/dispatch.h>
typedef struct CF_BRIDGED_TYPE(id) opaqueCMSampleBuffer *CMSampleBufferRef;
typedef const struct CF_BRIDGED_TYPE(id) opaqueCMFormatDescription *CMFormatDescriptionRef;
typedef CMFormatDescriptionRef CMVideoFormatDescriptionRef, CMAudioFormatDescriptionRef;
typedef struct CF_BRIDGED_TYPE(id) OpaqueCMBlockBuffer *CMBlockBufferRef;
typedef struct { int32_t width, height; } CMVideoDimensions;
typedef CFTypeRef CMAttachmentBearerRef;
typedef CFIndex CMItemCount, CMItemIndex;
typedef int32_t CMPersistentTrackID;
enum { kCMPersistentTrackID_Invalid = 0 };
typedef uint32_t CMAttachmentMode;
enum { kCMAttachmentMode_ShouldNotPropagate = 0, kCMAttachmentMode_ShouldPropagate = 1 };
typedef FourCharCode CMMediaType;
typedef FourCharCode CMVideoCodecType;
enum {
  kCMMediaType_Video = 'vide', kCMMediaType_Audio = 'soun', kCMMediaType_Muxed = 'muxx', kCMMediaType_Text = 'text',
  kCMMediaType_ClosedCaption = 'clcp', kCMMediaType_Subtitle = 'sbtl', kCMMediaType_TimeCode = 'tmcd', kCMMediaType_Metadata = 'meta',
};
enum { kCMVideoCodecType_JPEG = 'jpeg', kCMVideoCodecType_H264 = 'avc1', kCMVideoCodecType_HEVC = 'hvc1', kCMVideoCodecType_MPEG4Video = 'mp4v', kCMVideoCodecType_VP9 = 'vp09', kCMVideoCodecType_AV1 = 'av01' };
#pragma pack(push, 4)
typedef struct { CMTime duration, presentationTimeStamp, decodeTimeStamp; } CMSampleTimingInfo;
typedef struct {
  uint32_t version;
  void *_Nullable (*_Nullable AllocateBlock)(void *_Nullable refCon, size_t sizeInBytes);
  void (*_Nullable FreeBlock)(void *_Nullable refCon, void *_Nonnull doomedMemoryBlock, size_t sizeInBytes);
  void *_Nullable refCon;
} CMBlockBufferCustomBlockSource;
#pragma pack(pop)
typedef uint32_t CMBlockBufferFlags;
enum { kCMBlockBufferAssureMemoryNowFlag = 1, kCMBlockBufferAlwaysCopyDataFlag = 2, kCMBlockBufferDontOptimizeDepthFlag = 4, kCMBlockBufferPermitEmptyReferenceFlag = 8 };
enum {
  kCMBlockBufferNoErr = 0, kCMBlockBufferStructureAllocationFailedErr = -12700, kCMBlockBufferBlockAllocationFailedErr = -12701,
  kCMBlockBufferBadCustomBlockSourceErr = -12702, kCMBlockBufferBadOffsetParameterErr = -12703, kCMBlockBufferBadLengthParameterErr = -12704,
  kCMBlockBufferBadPointerParameterErr = -12705, kCMBlockBufferEmptyBBufErr = -12706, kCMBlockBufferUnallocatedBlockErr = -12707,
  kCMBlockBufferInsufficientSpaceErr = -12708,
};
enum { kCMFormatDescriptionError_InvalidParameter = -12710, kCMFormatDescriptionError_AllocationFailed = -12711, kCMFormatDescriptionError_ValueNotAvailable = -12718 };
enum {
  kCMSampleBufferError_AllocationFailed = -12730, kCMSampleBufferError_RequiredParameterMissing = -12731, kCMSampleBufferError_AlreadyHasDataBuffer = -12732,
  kCMSampleBufferError_BufferNotReady = -12733, kCMSampleBufferError_SampleIndexOutOfRange = -12734, kCMSampleBufferError_BufferHasNoSampleSizes = -12735,
  kCMSampleBufferError_BufferHasNoSampleTimingInfo = -12736, kCMSampleBufferError_ArrayTooSmall = -12737, kCMSampleBufferError_InvalidEntryCount = -12738,
  kCMSampleBufferError_CannotSubdivide = -12739, kCMSampleBufferError_SampleTimingInfoInvalid = -12740, kCMSampleBufferError_InvalidMediaTypeForOperation = -12741,
  kCMSampleBufferError_InvalidSampleData = -12742, kCMSampleBufferError_InvalidMediaFormat = -12743, kCMSampleBufferError_Invalidated = -12744,
};
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
extern const CMSampleTimingInfo kCMTimingInfoInvalid;
extern const CFStringRef kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms, kCMFormatDescriptionExtension_VerbatimSampleDescription,
    kCMFormatDescriptionExtension_FormatName, kCMFormatDescriptionExtension_FullRangeVideo, kCMSampleAttachmentKey_NotSync,
    kCMSampleAttachmentKey_PartialSync, kCMSampleAttachmentKey_DependsOnOthers, kCMSampleAttachmentKey_IsDependedOnByOthers,
    kCMSampleAttachmentKey_DisplayImmediately, kCMSampleAttachmentKey_DoNotDisplay, kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
    kCMSampleBufferAttachmentKey_DroppedFrameReason, kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding,
    kCMSampleBufferAttachmentKey_DrainAfterDecoding, kCMSampleBufferAttachmentKey_EmptyMedia;

// ---- Attachments ----
// Of the attributed strings that subtitles are. GUESS: the text of the names.
typedef FourCharCode CMSubtitleFormatType;
enum { kCMSubtitleFormatType_3GText = 'tx3g', kCMSubtitleFormatType_WebVTT = 'wvtt' };
typedef FourCharCode CMClosedCaptionFormatType;
enum { kCMClosedCaptionFormatType_CEA608 = 'c608', kCMClosedCaptionFormatType_CEA708 = 'c708' };
extern const CFStringRef kCMTextMarkupAttribute_BoldStyle, kCMTextMarkupAttribute_ItalicStyle, kCMTextMarkupAttribute_UnderlineStyle,
    kCMTextMarkupAttribute_ForegroundColorARGB;
void CMSetAttachment(CMAttachmentBearerRef target, CFStringRef key, CFTypeRef _Nullable value, CMAttachmentMode attachmentMode);
CFTypeRef _Nullable CMGetAttachment(CMAttachmentBearerRef target, CFStringRef key, CMAttachmentMode *_Nullable attachmentModeOut);
void CMRemoveAttachment(CMAttachmentBearerRef target, CFStringRef key);
void CMRemoveAllAttachments(CMAttachmentBearerRef target);
CFDictionaryRef _Nullable CMCopyDictionaryOfAttachments(CFAllocatorRef _Nullable allocator, CMAttachmentBearerRef target, CMAttachmentMode attachmentMode) CF_RETURNS_RETAINED;
void CMSetAttachments(CMAttachmentBearerRef target, CFDictionaryRef theAttachments, CMAttachmentMode attachmentMode);
void CMPropagateAttachments(CMAttachmentBearerRef source, CMAttachmentBearerRef destination);

// ---- Block buffers ----
CFTypeID CMBlockBufferGetTypeID(void);
OSStatus CMBlockBufferCreateEmpty(CFAllocatorRef _Nullable structureAllocator, uint32_t subBlockCapacity, CMBlockBufferFlags flags,
                                  CMBlockBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull blockBufferOut);
OSStatus CMBlockBufferCreateWithMemoryBlock(CFAllocatorRef _Nullable structureAllocator, void *_Nullable memoryBlock, size_t blockLength,
                                            CFAllocatorRef _Nullable blockAllocator, const CMBlockBufferCustomBlockSource *_Nullable customBlockSource,
                                            size_t offsetToData, size_t dataLength, CMBlockBufferFlags flags,
                                            CMBlockBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull blockBufferOut);
OSStatus CMBlockBufferCreateWithBufferReference(CFAllocatorRef _Nullable structureAllocator, CMBlockBufferRef bufferReference, size_t offsetToData,
                                                size_t dataLength, CMBlockBufferFlags flags, CMBlockBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull blockBufferOut);
OSStatus CMBlockBufferCreateContiguous(CFAllocatorRef _Nullable structureAllocator, CMBlockBufferRef sourceBuffer, CFAllocatorRef _Nullable blockAllocator,
                                       const CMBlockBufferCustomBlockSource *_Nullable customBlockSource, size_t offsetToData, size_t dataLength,
                                       CMBlockBufferFlags flags, CMBlockBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull blockBufferOut);
OSStatus CMBlockBufferAppendMemoryBlock(CMBlockBufferRef theBuffer, void *_Nullable memoryBlock, size_t blockLength, CFAllocatorRef _Nullable blockAllocator,
                                        const CMBlockBufferCustomBlockSource *_Nullable customBlockSource, size_t offsetToData, size_t dataLength, CMBlockBufferFlags flags);
OSStatus CMBlockBufferAppendBufferReference(CMBlockBufferRef theBuffer, CMBlockBufferRef targetBBuf, size_t offsetToData, size_t dataLength, CMBlockBufferFlags flags);
OSStatus CMBlockBufferAssureBlockMemory(CMBlockBufferRef theBuffer);
OSStatus CMBlockBufferCopyDataBytes(CMBlockBufferRef theSourceBuffer, size_t offsetToData, size_t dataLength, void *destination);
OSStatus CMBlockBufferReplaceDataBytes(const void *sourceBytes, CMBlockBufferRef destinationBuffer, size_t offsetIntoDestination, size_t dataLength);
OSStatus CMBlockBufferFillDataBytes(char fillByte, CMBlockBufferRef destinationBuffer, size_t offsetIntoDestination, size_t dataLength);
OSStatus CMBlockBufferGetDataPointer(CMBlockBufferRef theBuffer, size_t offset, size_t *_Nullable lengthAtOffsetOut, size_t *_Nullable totalLengthOut,
                                     char *_Nullable *_Nullable dataPointerOut);
size_t CMBlockBufferGetDataLength(CMBlockBufferRef theBuffer);
Boolean CMBlockBufferIsRangeContiguous(CMBlockBufferRef theBuffer, size_t offset, size_t length);
Boolean CMBlockBufferIsEmpty(CMBlockBufferRef theBuffer);

// ---- Formats ----
CFTypeID CMFormatDescriptionGetTypeID(void);
OSStatus CMFormatDescriptionCreate(CFAllocatorRef _Nullable allocator, CMMediaType mediaType, FourCharCode mediaSubType, CFDictionaryRef _Nullable extensions,
                                   CMFormatDescriptionRef CF_RETURNS_RETAINED _Nullable *_Nonnull formatDescriptionOut);
CMMediaType CMFormatDescriptionGetMediaType(CMFormatDescriptionRef desc);
FourCharCode CMFormatDescriptionGetMediaSubType(CMFormatDescriptionRef desc);
CFDictionaryRef _Nullable CMFormatDescriptionGetExtensions(CMFormatDescriptionRef desc);
CFPropertyListRef _Nullable CMFormatDescriptionGetExtension(CMFormatDescriptionRef desc, CFStringRef extensionKey);
Boolean CMFormatDescriptionEqual(CMFormatDescriptionRef _Nullable formatDescription, CMFormatDescriptionRef _Nullable otherFormatDescription);
OSStatus CMVideoFormatDescriptionCreate(CFAllocatorRef _Nullable allocator, CMVideoCodecType codecType, int32_t width, int32_t height,
                                        CFDictionaryRef _Nullable extensions, CMVideoFormatDescriptionRef CF_RETURNS_RETAINED _Nullable *_Nonnull formatDescriptionOut);
OSStatus CMVideoFormatDescriptionCreateForImageBuffer(CFAllocatorRef _Nullable allocator, CVImageBufferRef imageBuffer,
                                                      CMVideoFormatDescriptionRef CF_RETURNS_RETAINED _Nullable *_Nonnull formatDescriptionOut);
Boolean CMVideoFormatDescriptionMatchesImageBuffer(CMVideoFormatDescriptionRef videoDesc, CVImageBufferRef imageBuffer);
CMVideoDimensions CMVideoFormatDescriptionGetDimensions(CMVideoFormatDescriptionRef videoDesc);
CGRect CMVideoFormatDescriptionGetCleanAperture(CMVideoFormatDescriptionRef videoDesc, Boolean originIsAtTopLeft)
    CF_SWIFT_NAME(CMVideoFormatDescriptionGetCleanAperture(_:originIsAtTopLeft:));
CGSize CMVideoFormatDescriptionGetPresentationDimensions(CMVideoFormatDescriptionRef videoDesc, Boolean usePixelAspectRatio, Boolean useCleanAperture)
    CF_SWIFT_NAME(CMVideoFormatDescriptionGetPresentationDimensions(_:usePixelAspectRatio:useCleanAperture:));
OSStatus CMVideoFormatDescriptionCreateFromH264ParameterSets(CFAllocatorRef _Nullable allocator, size_t parameterSetCount,
                                                             const uint8_t *_Nonnull const *_Nonnull parameterSetPointers, const size_t *parameterSetSizes,
                                                             int NALUnitHeaderLength, CMFormatDescriptionRef CF_RETURNS_RETAINED _Nullable *_Nonnull formatDescriptionOut);
OSStatus CMVideoFormatDescriptionGetH264ParameterSetAtIndex(CMFormatDescriptionRef videoDesc, size_t parameterSetIndex,
                                                            const uint8_t *_Nullable *_Nullable parameterSetPointerOut, size_t *_Nullable parameterSetSizeOut,
                                                            size_t *_Nullable parameterSetCountOut, int *_Nullable NALUnitHeaderLengthOut);
OSStatus CMAudioFormatDescriptionCreate(CFAllocatorRef _Nullable allocator, const AudioStreamBasicDescription *asbd, size_t layoutSize,
                                        const AudioChannelLayout *_Nullable layout, size_t magicCookieSize, const void *_Nullable magicCookie,
                                        CFDictionaryRef _Nullable extensions, CMAudioFormatDescriptionRef CF_RETURNS_RETAINED _Nullable *_Nonnull formatDescriptionOut);
const AudioStreamBasicDescription *_Nullable CMAudioFormatDescriptionGetStreamBasicDescription(CMAudioFormatDescriptionRef desc);
const AudioChannelLayout *_Nullable CMAudioFormatDescriptionGetChannelLayout(CMAudioFormatDescriptionRef desc, size_t *_Nullable sizeOut);
const void *_Nullable CMAudioFormatDescriptionGetMagicCookie(CMAudioFormatDescriptionRef desc, size_t *_Nullable sizeOut);

// ---- Sample buffers ----
typedef OSStatus (*CMSampleBufferMakeDataReadyCallback)(CMSampleBufferRef sbuf, void *_Nullable makeDataReadyRefcon);
CFTypeID CMSampleBufferGetTypeID(void);
OSStatus CMSampleBufferCreate(CFAllocatorRef _Nullable allocator, CMBlockBufferRef _Nullable dataBuffer, Boolean dataReady,
                              CMSampleBufferMakeDataReadyCallback _Nullable makeDataReadyCallback, void *_Nullable makeDataReadyRefcon,
                              CMFormatDescriptionRef _Nullable formatDescription, CMItemCount numSamples, CMItemCount numSampleTimingEntries,
                              const CMSampleTimingInfo *_Nullable sampleTimingArray, CMItemCount numSampleSizeEntries, const size_t *_Nullable sampleSizeArray,
                              CMSampleBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull sampleBufferOut);
OSStatus CMSampleBufferCreateReady(CFAllocatorRef _Nullable allocator, CMBlockBufferRef _Nullable dataBuffer, CMFormatDescriptionRef _Nullable formatDescription,
                                   CMItemCount numSamples, CMItemCount numSampleTimingEntries, const CMSampleTimingInfo *_Nullable sampleTimingArray,
                                   CMItemCount numSampleSizeEntries, const size_t *_Nullable sampleSizeArray,
                                   CMSampleBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull sampleBufferOut);
OSStatus CMSampleBufferCreateForImageBuffer(CFAllocatorRef _Nullable allocator, CVImageBufferRef imageBuffer, Boolean dataReady,
                                            CMSampleBufferMakeDataReadyCallback _Nullable makeDataReadyCallback, void *_Nullable makeDataReadyRefcon,
                                            CMVideoFormatDescriptionRef formatDescription, const CMSampleTimingInfo *sampleTiming,
                                            CMSampleBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull sampleBufferOut);
OSStatus CMSampleBufferCreateReadyWithImageBuffer(CFAllocatorRef _Nullable allocator, CVImageBufferRef imageBuffer, CMVideoFormatDescriptionRef formatDescription,
                                                  const CMSampleTimingInfo *sampleTiming, CMSampleBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull sampleBufferOut);
OSStatus CMSampleBufferCreateCopy(CFAllocatorRef _Nullable allocator, CMSampleBufferRef sbuf, CMSampleBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull sampleBufferOut);
OSStatus CMSampleBufferCopySampleBufferForRange(CFAllocatorRef _Nullable allocator, CMSampleBufferRef sbuf, CFRange sampleRange,
                                                CMSampleBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull sampleBufferOut);
OSStatus CMSampleBufferCallForEachSample(CMSampleBufferRef sbuf, OSStatus (*callback)(CMSampleBufferRef sampleBuffer, CMItemCount index, void *_Nullable refcon), void *_Nullable refcon);
OSStatus CMSampleBufferCallBlockForEachSample(CMSampleBufferRef sbuf, OSStatus (^handler)(CMSampleBufferRef sampleBuffer, CMItemCount index));
OSStatus CMSampleBufferCreateCopyWithNewTiming(CFAllocatorRef _Nullable allocator, CMSampleBufferRef originalSBuf, CMItemCount numSampleTimingEntries,
                                               const CMSampleTimingInfo *_Nullable sampleTimingArray,
                                               CMSampleBufferRef CF_RETURNS_RETAINED _Nullable *_Nonnull sampleBufferOut);
OSStatus CMSampleBufferSetDataBuffer(CMSampleBufferRef sbuf, CMBlockBufferRef dataBuffer);
CMBlockBufferRef _Nullable CMSampleBufferGetDataBuffer(CMSampleBufferRef sbuf);
CVImageBufferRef _Nullable CMSampleBufferGetImageBuffer(CMSampleBufferRef sbuf);
OSStatus CMSampleBufferSetDataReady(CMSampleBufferRef sbuf);
Boolean CMSampleBufferDataIsReady(CMSampleBufferRef sbuf);
OSStatus CMSampleBufferMakeDataReady(CMSampleBufferRef sbuf);
OSStatus CMSampleBufferInvalidate(CMSampleBufferRef sbuf);
Boolean CMSampleBufferIsValid(CMSampleBufferRef sbuf);
CMItemCount CMSampleBufferGetNumSamples(CMSampleBufferRef sbuf);
CMTime CMSampleBufferGetDuration(CMSampleBufferRef sbuf);
CMTime CMSampleBufferGetPresentationTimeStamp(CMSampleBufferRef sbuf);
CMTime CMSampleBufferGetDecodeTimeStamp(CMSampleBufferRef sbuf);
CMTime CMSampleBufferGetOutputDuration(CMSampleBufferRef sbuf);
CMTime CMSampleBufferGetOutputPresentationTimeStamp(CMSampleBufferRef sbuf);
OSStatus CMSampleBufferSetOutputPresentationTimeStamp(CMSampleBufferRef sbuf, CMTime outputPresentationTimeStamp);
OSStatus CMSampleBufferGetSampleTimingInfo(CMSampleBufferRef sbuf, CMItemIndex sampleIndex, CMSampleTimingInfo *timingInfoOut);
OSStatus CMSampleBufferGetSampleTimingInfoArray(CMSampleBufferRef sbuf, CMItemCount numSampleTimingEntries, CMSampleTimingInfo *_Nullable timingArrayOut,
                                                CMItemCount *_Nullable timingArrayEntriesNeededOut);
OSStatus CMSampleBufferGetOutputSampleTimingInfoArray(CMSampleBufferRef sbuf, CMItemCount timingArrayEntries, CMSampleTimingInfo *_Nullable timingArrayOut,
                                                      CMItemCount *_Nullable timingArrayEntriesNeededOut);
OSStatus CMSampleBufferGetSampleSizeArray(CMSampleBufferRef sbuf, CMItemCount sizeArrayEntries, size_t *_Nullable sizeArrayOut,
                                          CMItemCount *_Nullable sizeArrayEntriesNeededOut);
size_t CMSampleBufferGetSampleSize(CMSampleBufferRef sbuf, CMItemIndex sampleIndex);
size_t CMSampleBufferGetTotalSampleSize(CMSampleBufferRef sbuf);
CMFormatDescriptionRef _Nullable CMSampleBufferGetFormatDescription(CMSampleBufferRef sbuf);
CFArrayRef _Nullable CMSampleBufferGetSampleAttachmentsArray(CMSampleBufferRef sbuf, Boolean createIfNecessary);
OSStatus CMSampleBufferCopyPCMDataIntoAudioBufferList(CMSampleBufferRef sbuf, int32_t frameOffset, int32_t numFrames, AudioBufferList *bufferList);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#include <CoreMedia/CMMetadata.h>
#endif
