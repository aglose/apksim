// Sample buffers: media data or a picture, with what says how to read it and when to show it.
#include "Buffer_Private.h"

const CMSampleTimingInfo kCMTimingInfoInvalid = {{0}, {0}, {0}};
// GUESS: the text of these keys.
const CFStringRef kCMSampleAttachmentKey_NotSync = CFSTR("NotSync"), kCMSampleAttachmentKey_PartialSync = CFSTR("PartialSync"),
                  kCMSampleAttachmentKey_DependsOnOthers = CFSTR("DependsOnOthers"), kCMSampleAttachmentKey_IsDependedOnByOthers = CFSTR("IsDependedOnByOthers"),
                  kCMSampleAttachmentKey_DisplayImmediately = CFSTR("DisplayImmediately"), kCMSampleAttachmentKey_DoNotDisplay = CFSTR("DoNotDisplay"),
                  kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix = CFSTR("CameraIntrinsicMatrix"),
                  kCMSampleBufferAttachmentKey_DroppedFrameReason = CFSTR("DroppedFrameReason"),
                  kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding = CFSTR("ResetDecoderBeforeDecoding"),
                  kCMSampleBufferAttachmentKey_DrainAfterDecoding = CFSTR("DrainAfterDecoding"), kCMSampleBufferAttachmentKey_EmptyMedia = CFSTR("EmptyMedia");

@interface ApxSampleBuffer : ApxMediaBuffer {
 @package
  id _data, _image, _format;
  BOOL _ready, _invalid;
  CMSampleBufferMakeDataReadyCallback _make;
  void *_context;
  CMItemCount _count, _timings, _sizes;
  NSData *_timing, *_size;
  NSMutableArray *_samples;  // an attachment dictionary for each
  CMTime _shown;
}
@end
@implementation ApxSampleBuffer
@end
static ApxSampleBuffer *sb(CMSampleBufferRef b) { return (__bridge ApxSampleBuffer *)b; }
CFTypeID CMSampleBufferGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxSampleBuffer.class; }

static ApxSampleBuffer *make(CMFormatDescriptionRef format, CMItemCount count, CMItemCount timings, const CMSampleTimingInfo *timing, CMItemCount sizes, const size_t *size) {
  ApxSampleBuffer *s = [ApxSampleBuffer new];
  s->_format = ns(format);
  s->_count = count;
  s->_timings = timings;
  s->_sizes = sizes;
  if (timings) s->_timing = [NSData dataWithBytes:timing length:(NSUInteger)timings * sizeof *timing];
  if (sizes) s->_size = [NSData dataWithBytes:size length:(NSUInteger)sizes * sizeof *size];
  s->_shown = kCMTimeInvalid;
  return s;
}
OSStatus CMSampleBufferCreate(CFAllocatorRef a, CMBlockBufferRef data, Boolean ready, CMSampleBufferMakeDataReadyCallback callback, void *context, CMFormatDescriptionRef format,
                              CMItemCount count, CMItemCount timings, const CMSampleTimingInfo *timing, CMItemCount sizes, const size_t *size, CMSampleBufferRef *out) {
  if (!out) return kCMSampleBufferError_RequiredParameterMissing;
  *out = NULL;
  if (count < 0 || (timings && timings != 1 && timings != count) || (sizes && sizes != 1 && sizes != count)) return kCMSampleBufferError_InvalidEntryCount;
  if ((timings && !timing) || (sizes && !size)) return kCMSampleBufferError_RequiredParameterMissing;
  ApxSampleBuffer *s = make(format, count, timings, timing, sizes, size);
  s->_data = ns(data);
  s->_ready = ready;
  s->_make = callback;
  s->_context = context;
  *out = (CMSampleBufferRef)CFBridgingRetain(s);
  return 0;
}
OSStatus CMSampleBufferCreateReady(CFAllocatorRef a, CMBlockBufferRef data, CMFormatDescriptionRef format, CMItemCount count, CMItemCount timings, const CMSampleTimingInfo *timing,
                                   CMItemCount sizes, const size_t *size, CMSampleBufferRef *out) {
  return CMSampleBufferCreate(a, data, true, NULL, NULL, format, count, timings, timing, sizes, size, out);
}
OSStatus CMSampleBufferCreateForImageBuffer(CFAllocatorRef a, CVImageBufferRef image, Boolean ready, CMSampleBufferMakeDataReadyCallback callback, void *context,
                                            CMVideoFormatDescriptionRef format, const CMSampleTimingInfo *timing, CMSampleBufferRef *out) {
  if (!out || !image || !format || !timing) return kCMSampleBufferError_RequiredParameterMissing;
  *out = NULL;
  if (!CMVideoFormatDescriptionMatchesImageBuffer(format, image)) return kCMSampleBufferError_InvalidMediaFormat;
  OSStatus e = CMSampleBufferCreate(a, NULL, ready, callback, context, format, 1, 1, timing, 0, NULL, out);
  if (!e) sb(*out)->_image = ns(image);
  return e;
}
OSStatus CMSampleBufferCreateReadyWithImageBuffer(CFAllocatorRef a, CVImageBufferRef image, CMVideoFormatDescriptionRef format, const CMSampleTimingInfo *timing, CMSampleBufferRef *out) {
  return CMSampleBufferCreateForImageBuffer(a, image, true, NULL, NULL, format, timing, out);
}
OSStatus CMSampleBufferCreateCopyWithNewTiming(CFAllocatorRef a, CMSampleBufferRef from, CMItemCount timings, const CMSampleTimingInfo *timing, CMSampleBufferRef *out) {
  if (!out || !from || (timings && !timing)) return kCMSampleBufferError_RequiredParameterMissing;
  *out = NULL;
  ApxSampleBuffer *f = sb(from);
  if (f->_invalid) return kCMSampleBufferError_Invalidated;
  if (timings && timings != 1 && timings != f->_count) return kCMSampleBufferError_InvalidEntryCount;
  ApxSampleBuffer *s = make((__bridge CMFormatDescriptionRef)f->_format, f->_count, timings, timing, f->_sizes, f->_size.bytes);
  s->_data = f->_data;
  s->_image = f->_image;
  s->_ready = f->_ready;
  s->_make = f->_make;
  s->_context = f->_context;
  if (f->_samples) {
    s->_samples = [NSMutableArray array];
    for (NSDictionary *one in f->_samples) [s->_samples addObject:[one mutableCopy]];
  }
  for (int m = 0; m < 2; m++) s->_attached[m] = [f->_attached[m] mutableCopy];
  *out = (CMSampleBufferRef)CFBridgingRetain(s);
  return 0;
}
OSStatus CMSampleBufferCreateCopy(CFAllocatorRef a, CMSampleBufferRef from, CMSampleBufferRef *out) {
  if (!from) return kCMSampleBufferError_RequiredParameterMissing;
  OSStatus e = CMSampleBufferCreateCopyWithNewTiming(a, from, sb(from)->_timings, sb(from)->_timing.bytes, out);
  if (!e) sb(*out)->_shown = sb(from)->_shown;
  return e;
}

OSStatus CMSampleBufferCopySampleBufferForRange(CFAllocatorRef a, CMSampleBufferRef from, CFRange range, CMSampleBufferRef *out) {
  if (!out || !from) return kCMSampleBufferError_RequiredParameterMissing;
  *out = NULL;
  ApxSampleBuffer *f = sb(from);
  if (f->_invalid) return kCMSampleBufferError_Invalidated;
  CFIndex first = range.location, n = range.length;
  if (first < 0 || n < 1 || first > f->_count || n > f->_count - first) return kCMSampleBufferError_SampleIndexOutOfRange;
  if (n == f->_count) return CMSampleBufferCreateCopy(a, from, out);
  if (f->_image || !f->_sizes) return kCMSampleBufferError_CannotSubdivide;
  if (CMFormatDescriptionGetMediaType((__bridge CMFormatDescriptionRef)f->_format) == kCMMediaType_Audio) {
    const AudioStreamBasicDescription *s = CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMFormatDescriptionRef)f->_format);
    if (s && s->mFormatID == kAudioFormatLinearPCM && s->mFormatFlags & kAudioFormatFlagIsNonInterleaved) return kCMSampleBufferError_CannotSubdivide;
  }
  if (!f->_ready) return kCMSampleBufferError_BufferNotReady;
  size_t start = 0, length = 0;
  const size_t *sizes = f->_size.bytes;
  if (f->_sizes == 1) {
    if (sizes[0] && (size_t)f->_count > SIZE_MAX / sizes[0]) return kCMSampleBufferError_CannotSubdivide;
    start = (size_t)first * sizes[0], length = (size_t)n * sizes[0];
  } else {
    for (CFIndex i = 0; i < first + n; i++) if (__builtin_add_overflow(i < first ? start : length, sizes[i], i < first ? &start : &length)) return kCMSampleBufferError_CannotSubdivide;
  }
  CMBlockBufferRef part = NULL, all = (__bridge CMBlockBufferRef)f->_data;
  size_t there = all ? CMBlockBufferGetDataLength(all) : 0;
  if (start > there || length > there - start) return kCMSampleBufferError_CannotSubdivide;
  if (length) {
    OSStatus e = CMBlockBufferCreateWithBufferReference(a, all, start, length, 0, &part);
    if (e) return e;
  }
  CMSampleTimingInfo time;
  const CMSampleTimingInfo *times = f->_timings > 1 ? (const CMSampleTimingInfo *)f->_timing.bytes + first : &time;
  CMItemCount timings = f->_timings > 1 ? n : f->_timings;
  if (f->_timings == 1) CMSampleBufferGetSampleTimingInfo(from, first, &time);
  ApxSampleBuffer *s = make((__bridge CMFormatDescriptionRef)f->_format, n, timings, times, f->_sizes == 1 ? 1 : n, f->_sizes == 1 ? sizes : sizes + first);
  s->_data = CFBridgingRelease(part);
  s->_ready = YES;
  if (f->_samples) {
    s->_samples = [NSMutableArray array];
    for (CFIndex i = first; i < first + n; i++) [s->_samples addObject:[f->_samples[(NSUInteger)i] mutableCopy]];
  }
  *out = (CMSampleBufferRef)CFBridgingRetain(s);
  if (CMTIME_IS_VALID(f->_shown)) s->_shown = CMTimeAdd(f->_shown, CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(*out), CMSampleBufferGetPresentationTimeStamp(from)));
  return 0;
}
OSStatus CMSampleBufferCallBlockForEachSample(CMSampleBufferRef b, OSStatus (^handler)(CMSampleBufferRef, CMItemCount)) {
  if (!b || !handler) return kCMSampleBufferError_RequiredParameterMissing;
  for (CMItemIndex i = 0; i < sb(b)->_count; i++) {
    CMSampleBufferRef one = NULL;
    OSStatus e = CMSampleBufferCopySampleBufferForRange(NULL, b, CFRangeMake(i, 1), &one) ?: handler(one, i);
    if (one) CFRelease(one);
    if (e) return e;
  }
  return 0;
}
OSStatus CMSampleBufferCallForEachSample(CMSampleBufferRef b, OSStatus (*callback)(CMSampleBufferRef, CMItemCount, void *), void *context) {
  return callback ? CMSampleBufferCallBlockForEachSample(b, ^OSStatus(CMSampleBufferRef one, CMItemCount i) { return callback(one, i, context); }) : kCMSampleBufferError_RequiredParameterMissing;
}

OSStatus CMSampleBufferSetDataBuffer(CMSampleBufferRef b, CMBlockBufferRef data) {
  if (!b || !data) return kCMSampleBufferError_RequiredParameterMissing;
  if (sb(b)->_data) return kCMSampleBufferError_AlreadyHasDataBuffer;
  sb(b)->_data = ns(data);
  return 0;
}
CMBlockBufferRef CMSampleBufferGetDataBuffer(CMSampleBufferRef b) { return b ? (__bridge CMBlockBufferRef)sb(b)->_data : NULL; }
CVImageBufferRef CMSampleBufferGetImageBuffer(CMSampleBufferRef b) { return b ? (__bridge CVImageBufferRef)sb(b)->_image : NULL; }
OSStatus CMSampleBufferSetDataReady(CMSampleBufferRef b) {
  if (!b) return kCMSampleBufferError_RequiredParameterMissing;
  sb(b)->_ready = YES;
  return 0;
}
Boolean CMSampleBufferDataIsReady(CMSampleBufferRef b) { return b && sb(b)->_ready && !sb(b)->_invalid; }
OSStatus CMSampleBufferMakeDataReady(CMSampleBufferRef b) {
  if (!b) return kCMSampleBufferError_RequiredParameterMissing;
  ApxSampleBuffer *s = sb(b);
  if (s->_invalid) return kCMSampleBufferError_Invalidated;
  if (s->_ready) return 0;
  if (!s->_make) return kCMSampleBufferError_BufferNotReady;
  OSStatus e = s->_make(b, s->_context);
  if (!e) s->_ready = YES;
  return e;
}
OSStatus CMSampleBufferInvalidate(CMSampleBufferRef b) {
  if (!b) return kCMSampleBufferError_RequiredParameterMissing;
  sb(b)->_invalid = YES;
  sb(b)->_data = sb(b)->_image = nil;
  return 0;
}
Boolean CMSampleBufferIsValid(CMSampleBufferRef b) { return b && !sb(b)->_invalid; }
CMItemCount CMSampleBufferGetNumSamples(CMSampleBufferRef b) { return b ? sb(b)->_count : 0; }
CMFormatDescriptionRef CMSampleBufferGetFormatDescription(CMSampleBufferRef b) { return b ? (__bridge CMFormatDescriptionRef)sb(b)->_format : NULL; }

// ---- Times ----
// One entry stands for all samples, which then follow each other.
OSStatus CMSampleBufferGetSampleTimingInfo(CMSampleBufferRef b, CMItemIndex i, CMSampleTimingInfo *out) {
  if (!b || !out) return kCMSampleBufferError_RequiredParameterMissing;
  ApxSampleBuffer *s = sb(b);
  if (!s->_timings) return kCMSampleBufferError_BufferHasNoSampleTimingInfo;
  if (i < 0 || i >= s->_count) return kCMSampleBufferError_SampleIndexOutOfRange;
  const CMSampleTimingInfo *all = s->_timing.bytes;
  if (s->_timings > 1 || !i) { *out = all[i]; return 0; }
  *out = all[0];
  CMTime step = CMTimeMultiply(all[0].duration, (int32_t)i);
  out->presentationTimeStamp = CMTimeAdd(out->presentationTimeStamp, step);
  if (CMTIME_IS_VALID(out->decodeTimeStamp)) out->decodeTimeStamp = CMTimeAdd(out->decodeTimeStamp, step);
  return 0;
}
CMTime CMSampleBufferGetPresentationTimeStamp(CMSampleBufferRef b) {  // the earliest
  CMTime best = kCMTimeInvalid;
  CMSampleTimingInfo t;
  if (b && !sb(b)->_count && sb(b)->_timings) return ((const CMSampleTimingInfo *)sb(b)->_timing.bytes)->presentationTimeStamp;  // a marker without samples
  for (CMItemIndex i = 0; b && i < (sb(b)->_timings > 1 ? sb(b)->_count : 1); i++)
    if (!CMSampleBufferGetSampleTimingInfo(b, i, &t) && CMTIME_IS_VALID(t.presentationTimeStamp) &&
        (!CMTIME_IS_VALID(best) || CMTimeCompare(t.presentationTimeStamp, best) < 0)) best = t.presentationTimeStamp;
  return best;
}
CMTime CMSampleBufferGetDecodeTimeStamp(CMSampleBufferRef b) {
  CMSampleTimingInfo t;
  return CMSampleBufferGetSampleTimingInfo(b, 0, &t) ? kCMTimeInvalid : t.decodeTimeStamp;
}
CMTime CMSampleBufferGetDuration(CMSampleBufferRef b) {
  if (!b || !sb(b)->_timings) return kCMTimeInvalid;
  const CMSampleTimingInfo *all = sb(b)->_timing.bytes;
  if (sb(b)->_timings == 1) return CMTimeMultiply(all[0].duration, (int32_t)sb(b)->_count);
  CMTime sum = all[0].duration;
  for (CMItemIndex i = 1; i < sb(b)->_timings; i++) sum = CMTimeAdd(sum, all[i].duration);
  return sum;
}
CMTime CMSampleBufferGetOutputDuration(CMSampleBufferRef b) { return CMSampleBufferGetDuration(b); }
CMTime CMSampleBufferGetOutputPresentationTimeStamp(CMSampleBufferRef b) {
  return b && CMTIME_IS_VALID(sb(b)->_shown) ? sb(b)->_shown : CMSampleBufferGetPresentationTimeStamp(b);
}
OSStatus CMSampleBufferSetOutputPresentationTimeStamp(CMSampleBufferRef b, CMTime time) {
  if (!b) return kCMSampleBufferError_RequiredParameterMissing;
  sb(b)->_shown = time;
  return 0;
}
OSStatus CMSampleBufferGetSampleTimingInfoArray(CMSampleBufferRef b, CMItemCount room, CMSampleTimingInfo *out, CMItemCount *needed) {
  if (!b) return kCMSampleBufferError_RequiredParameterMissing;
  if (needed) *needed = sb(b)->_timings;
  if (!sb(b)->_timings) return kCMSampleBufferError_BufferHasNoSampleTimingInfo;
  if (!out) return 0;
  if (room < sb(b)->_timings) return kCMSampleBufferError_ArrayTooSmall;
  memcpy(out, sb(b)->_timing.bytes, sb(b)->_timing.length);
  return 0;
}
OSStatus CMSampleBufferGetOutputSampleTimingInfoArray(CMSampleBufferRef b, CMItemCount room, CMSampleTimingInfo *out, CMItemCount *needed) {
  OSStatus e = CMSampleBufferGetSampleTimingInfoArray(b, room, out, needed);
  if (e || !out || !CMTIME_IS_VALID(sb(b)->_shown)) return e;
  CMTime shift = CMTimeSubtract(sb(b)->_shown, CMSampleBufferGetPresentationTimeStamp(b));
  for (CMItemIndex i = 0; i < sb(b)->_timings; i++) out[i].presentationTimeStamp = CMTimeAdd(out[i].presentationTimeStamp, shift);
  return 0;
}

// ---- Sizes ----
OSStatus CMSampleBufferGetSampleSizeArray(CMSampleBufferRef b, CMItemCount room, size_t *out, CMItemCount *needed) {
  if (!b) return kCMSampleBufferError_RequiredParameterMissing;
  if (needed) *needed = sb(b)->_sizes;
  if (!sb(b)->_sizes) return kCMSampleBufferError_BufferHasNoSampleSizes;
  if (!out) return 0;
  if (room < sb(b)->_sizes) return kCMSampleBufferError_ArrayTooSmall;
  memcpy(out, sb(b)->_size.bytes, sb(b)->_size.length);
  return 0;
}
size_t CMSampleBufferGetSampleSize(CMSampleBufferRef b, CMItemIndex i) {
  if (!b || i < 0 || i >= sb(b)->_count || !sb(b)->_sizes) return 0;
  return ((const size_t *)sb(b)->_size.bytes)[sb(b)->_sizes == 1 ? 0 : i];
}
size_t CMSampleBufferGetTotalSampleSize(CMSampleBufferRef b) {
  size_t all = 0;
  for (CMItemIndex i = 0; b && i < sb(b)->_count; i++) all += CMSampleBufferGetSampleSize(b, i);
  return all;
}
CFArrayRef CMSampleBufferGetSampleAttachmentsArray(CMSampleBufferRef b, Boolean create) {
  if (!b) return NULL;
  ApxSampleBuffer *s = sb(b);
  @synchronized (s) {
    if (!s->_samples && create && s->_count) {
      s->_samples = [NSMutableArray array];
      for (CMItemIndex i = 0; i < s->_count; i++) [s->_samples addObject:[NSMutableDictionary dictionary]];
    }
    return (__bridge CFArrayRef)s->_samples;
  }
}
OSStatus CMSampleBufferCopyPCMDataIntoAudioBufferList(CMSampleBufferRef b, int32_t from, int32_t frames, AudioBufferList *list) {
  if (!b || !list) return kCMSampleBufferError_RequiredParameterMissing;
  CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(b);
  const AudioStreamBasicDescription *d = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
  if (!d || d->mFormatID != kAudioFormatLinearPCM) return kCMSampleBufferError_InvalidMediaTypeForOperation;
  if (from < 0 || frames < 0 || from + frames > CMSampleBufferGetNumSamples(b)) return kCMSampleBufferError_SampleIndexOutOfRange;
  if (!sb(b)->_data) return kCMSampleBufferError_BufferNotReady;
  BOOL apart = (d->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
  if (list->mNumberBuffers != (apart ? d->mChannelsPerFrame : 1)) return kCMSampleBufferError_InvalidEntryCount;
  size_t size = (size_t)frames * d->mBytesPerFrame, channel = (size_t)CMSampleBufferGetNumSamples(b) * d->mBytesPerFrame;
  for (UInt32 i = 0; i < list->mNumberBuffers; i++) {
    if (list->mBuffers[i].mDataByteSize < size) return kCMSampleBufferError_ArrayTooSmall;
    OSStatus e = size ? CMBlockBufferCopyDataBytes((__bridge CMBlockBufferRef)sb(b)->_data, i * channel + (size_t)from * d->mBytesPerFrame, size, list->mBuffers[i].mData) : 0;
    if (e) return e;
    list->mBuffers[i].mDataByteSize = (UInt32)size;
  }
  return 0;
}

const CFStringRef kCMTextMarkupAttribute_BoldStyle = CFSTR("kCMTextMarkupAttribute_BoldStyle"), kCMTextMarkupAttribute_ItalicStyle = CFSTR("kCMTextMarkupAttribute_ItalicStyle"),
                  kCMTextMarkupAttribute_UnderlineStyle = CFSTR("kCMTextMarkupAttribute_UnderlineStyle"),
                  kCMTextMarkupAttribute_ForegroundColorARGB = CFSTR("kCMTextMarkupAttribute_ForegroundColorARGB");
