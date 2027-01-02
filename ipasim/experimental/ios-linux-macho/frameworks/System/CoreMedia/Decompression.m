// VideoToolbox's decoding session, over the decoders of the plugin "video" (runtime/media_decoder.h).
//
// They give pictures in the order in which they are shown. A stream without B-frames, which is what apps send here live, has each picture ready
// when its data was decoded, as on a phone; one with B-frames has them later, with the right time and the right context.
#include <VideoToolbox/VideoToolbox.h>
#include "Buffer_Private.h"
#import "../AVFoundation/Film.h"

@interface ApxDecodingFrame : NSObject {
 @package
  void *_context;
  CMTime _shown, _length;
  VTDecodeInfoFlags _flags;
  BOOL _hidden;  // the app wants to hear of it, but no picture
}
@end
@implementation ApxDecodingFrame
@end

@interface ApxSentFrame : NSObject {
 @package
  NSData *_bytes;
  int64_t _tag;
}
@end
@implementation ApxSentFrame
@end

enum { MOST_SENT = 32 << 20 };  // bytes
// Whether a decoder can begin with it: an IDR picture or a recovery point that is one at once (H.264), an IRAP picture (HEVC), a key frame (VP9).
// OPEN: pictures may come behind it that are shown before it, and need the ones from before.
enum { NOWHERE, OPEN, CLOSED };
static int begins(FourCharCode codec, const uint8_t *p, size_t n, int lengthSize) {
  if (codec == 'vp09') {  // "2.2.1 uncompressed header": marker 2, profile bits 2 (and one more for 3), show_existing_frame, frame_type
    if (n < 1 || p[0] >> 6 != 2) return NOWHERE;
    int at = (p[0] & 0x30) == 0x30 ? 5 : 4;
    return !(p[0] >> (7 - at) & 1) && !(p[0] >> (6 - at) & 1) ? CLOSED : NOWHERE;
  }
  for (size_t at = 0; n - at > (size_t)lengthSize;) {
    size_t length = 0;
    for (int i = 0; i < lengthSize; i++) length = length << 8 | p[at++];
    if (!length || length > n - at) return NOWHERE;
    const uint8_t *unit = p + at;
    at += length;
    if (codec != 'avc1' && codec != 'avc3') {
      int type = unit[0] >> 1 & 63;
      if (type >= 16 && type <= 23) return type <= 20 ? CLOSED : OPEN;  // BLA: what it leaves behind is not shown; IDR; CRA
      continue;
    }
    int type = unit[0] & 31;
    if (type == 5) return CLOSED;
    for (size_t i = 1; type == 6 && i + 2 < length;) {  // SEI: messages of a kind and a length, each of them in bytes of 255 and the rest
      size_t kind = 0, size = 0;
      while (i < length && unit[i] == 255) kind += 255, i++;
      if (i < length) kind += unit[i++];
      while (i < length && unit[i] == 255) size += 255, i++;
      if (i < length) size += unit[i++];
      if (kind == 6 && i < length && unit[i] & 0x80) return OPEN;  // recovery_frame_cnt 0
      if (size > length - i) break;
      i += size;
    }
  }
  return NOWHERE;
}

@interface ApxDecodingSession : NSObject {
 @package
  const ApxMediaDecoder *_table;
  ApxDecoder *_decoder;  // the queue's, as all that follows
  VTDecompressionOutputCallbackRecord _to;
  NSDictionary *_attributes;
  id _format;
  NSMutableDictionary<NSNumber *, ApxDecodingFrame *> *_waiting;
  int64_t _tag;
  BOOL _ended, _begun;
  FourCharCode _codec;
  int _lengthSize;  // of the parts of a sample, by the parameter sets
  // What was sent since a picture that needs no other one, for a decoder that was emptied in the middle of it; nil: there was none so far.
  NSMutableArray<ApxSentFrame *> *_sent;
  size_t _sentBytes;
  // Where in it the last OPEN picture lies, for as long as what is before that may be needed. 0: it is not.
  NSUInteger _open;
  CMTime _openShown;
  dispatch_queue_t _queue;
  int _invalid;
}
@end
static void queueKey(void) {}
@implementation ApxDecodingSession
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
- (void)dealloc {
  if (_decoder) _table->close(_decoder);
}
- (void)now:(dispatch_block_t)block {  // a callback may call back
  if (dispatch_get_specific((void *)queueKey) == (__bridge void *)self) block();
  else dispatch_sync(_queue, block);
}
- (void)tell:(ApxDecodingFrame *)f status:(OSStatus)status picture:(CVPixelBufferRef)picture {
  if (_to.decompressionOutputCallback && !__atomic_load_n(&_invalid, __ATOMIC_SEQ_CST))
    _to.decompressionOutputCallback(_to.decompressionOutputRefCon, f->_context, status, f->_flags | (picture || (f->_hidden && !status) ? 0 : kVTDecodeInfo_FrameDropped), picture, f->_shown, f->_length);
}
- (void)take {
  ApxPictureInfo info;
  ApxPicture *p;
  while ((p = _table->picture(_decoder, &info))) @autoreleasepool {
    ApxDecodingFrame *f = _waiting[@(info.tag)];
    [_waiting removeObjectForKey:@(info.tag)];
    // UNDOCUMENTED: that the callback has no picture for a frame that is not to be output. That it is called for each one is documented.
    if (f && f->_hidden) {
      [self tell:f status:0 picture:NULL];
    } else if (f) {
      CVPixelBufferRef b = ApxPictureCopyBuffer(_table, p, &info, (int[]){0, 0, info.width, info.height}, info.height >= 720 ? 1 : 6, 0, _attributes);
      [self tell:f status:b ? 0 : kVTPixelTransferNotSupportedErr picture:b];
      CVPixelBufferRelease(b);
    }
    _table->drop(p);
  }
}
- (void)forget:(NSUInteger)n {  // the first ones that were sent
  for (NSUInteger i = 0; i < n; i++) _sentBytes -= _sent[i]->_bytes.length;
  [_sent removeObjectsInRange:NSMakeRange(0, n)];
  _open = 0;
}
- (void)decode:(CMSampleBufferRef)sample context:(void *)context show:(BOOL)show later:(BOOL)later ordered:(BOOL)ordered {
  size_t size = CMSampleBufferGetTotalSampleSize(sample);
  CMBlockBufferRef data = CMSampleBufferGetDataBuffer(sample);
  size_t length = data ? CMBlockBufferGetDataLength(data) : 0;
  if (size && size < length) length = size;
  ApxDecodingFrame *f = [ApxDecodingFrame new];
  f->_context = context;
  f->_shown = CMSampleBufferGetOutputPresentationTimeStamp(sample);
  f->_length = CMSampleBufferGetOutputDuration(sample);
  f->_hidden = !show;
  f->_flags = (later ? kVTDecodeInfo_Asynchronous : 0);
  NSMutableData *bytes = length && length <= 64 << 20 ? [NSMutableData dataWithLength:length] : nil;
  if (!bytes || CMBlockBufferCopyDataBytes(data, 0, length, bytes.mutableBytes)) {
    [self tell:f status:kVTVideoDecoderBadDataErr picture:NULL];
    return;
  }
  int start = begins(_codec, bytes.bytes, bytes.length, _lengthSize);
  CMTime shown = CMSampleBufferGetPresentationTimeStamp(sample);
  if (start == CLOSED || (start && !_sent)) {
    _sent = [NSMutableArray array];
    _sentBytes = 0;
    _open = 0;
  } else if (start) {
    [self forget:_open];
    _open = _sent.count;
    _openShown = shown;
  } else if (_open && CMTIME_IS_NUMERIC(shown) && CMTIME_IS_NUMERIC(_openShown) && CMTimeCompare(shown, _openShown) > 0) {
    [self forget:_open];  // from here on all are shown behind it
  }
  if (start) _begun = YES;
  if (_ended) {  // it was emptied, and with that it has forgotten the pictures that this one may need: they are made again
    _table->reset(_decoder);
    _ended = NO;
    for (ApxSentFrame *s in _sent) {
      _table->send(_decoder, s->_bytes.bytes, s->_bytes.length, s->_tag, 0);
      [self take];  // nobody waits for them any more
    }
  }
  int64_t tag = _tag++;
  _waiting[@(tag)] = f;
  if (_table->send(_decoder, bytes.bytes, bytes.length, tag, 0)) {
    [_waiting removeObjectForKey:@(tag)];
    [self tell:f status:kVTVideoDecoderBadDataErr picture:NULL];
  } else if (_sent) {
    ApxSentFrame *s = [ApxSentFrame new];
    s->_bytes = bytes;
    s->_tag = tag;
    [_sent addObject:s];
    if ((_sentBytes += bytes.length) > MOST_SENT) [self forget:_open];
    if (_sentBytes > MOST_SENT) _sent = nil;  // then nothing comes before the next picture to begin with
  }
  [self take];
  if (_waiting[@(tag)] && !_begun) {  // in the middle of a film: what it needs was never there
    [_waiting removeObjectForKey:@(tag)];
    [self tell:f status:kVTVideoDecoderBadDataErr picture:NULL];
  }
  // The decoder gives pictures in the order in which they are shown. An app that has not allowed that expects each one at once.
  if (_waiting[@(tag)] && !ordered) apx_gap("VideoToolbox: B-frames without kVTDecodeFrame_EnableTemporalProcessing (their pictures come later than their data, as with it)");
  // What never came: a decoder keeps no more than 16 pictures back.
  for (NSNumber *n in _waiting.allKeys) {
    if (n.longLongValue > tag - 32) continue;
    ApxDecodingFrame *lost = _waiting[n];
    [_waiting removeObjectForKey:n];
    [self tell:lost status:kVTVideoDecoderBadDataErr picture:NULL];
  }
}
- (void)finish {
  while (!_ended && _waiting.count) {
    _ended = YES;
    _table->send(_decoder, NULL, 0, 0, 0);
    [self take];
    if (!_ended) continue;  // a callback has sent another one, and with that the decoder has all of them anew
    for (NSNumber *n in [_waiting.allKeys sortedArrayUsingSelector:@selector(compare:)]) {  // of these nothing will come
      ApxDecodingFrame *lost = _waiting[n];
      if (!lost) continue;  // the app was told of one, and has called back
      [_waiting removeObjectForKey:n];
      [self tell:lost status:kVTVideoDecoderBadDataErr picture:NULL];
    }
  }
}
@end
static ApxDecodingSession *of(VTDecompressionSessionRef s) {
  id o = (__bridge id)s;
  return [o isKindOfClass:ApxDecodingSession.class] && !__atomic_load_n(&((ApxDecodingSession *)o)->_invalid, __ATOMIC_SEQ_CST) ? o : nil;
}

OSStatus VTDecompressionSessionCreate(CFAllocatorRef a, CMVideoFormatDescriptionRef format, CFDictionaryRef decoder, CFDictionaryRef image,
                                      const VTDecompressionOutputCallbackRecord *callback, VTDecompressionSessionRef *out) {
  if (!out) return kVTParameterErr;
  *out = NULL;
  if (!format || CMFormatDescriptionGetMediaType(format) != kCMMediaType_Video) return kVTParameterErr;
  const ApxMediaDecoder *table = apx_media_decoder();
  if (!table) return kVTCouldNotFindVideoDecoderErr;
  FourCharCode codec = CMFormatDescriptionGetMediaSubType(format);
  if (!table->can(codec)) {
    apx_gap([NSString stringWithFormat:@"VideoToolbox: no decoder for '%@' (the plugin \"video\" has it if VIDEO_DECODERS says so)", ApxMediaCode(codec)].UTF8String);
    return kVTCouldNotFindVideoDecoderErr;
  }
  NSDictionary *atoms = (__bridge NSDictionary *)CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
  id config = [atoms isKindOfClass:NSDictionary.class] ? atoms[@"avcC"] ?: atoms[@"hvcC"] : nil;
  if ([config isKindOfClass:NSArray.class]) config = [config firstObject];
  if (![config isKindOfClass:NSData.class]) config = nil;
  if (!config && codec != 'vp09') return kVTVideoDecoderBadDataErr;  // without its parameter sets nothing says how long the parts of a sample are
  ApxDecodingSession *s = [ApxDecodingSession new];
  s->_table = table;
  s->_codec = codec;
  size_t where = codec == 'avc1' || codec == 'avc3' ? 4 : 21;
  s->_lengthSize = [config length] > where ? (((const uint8_t *)[config bytes])[where] & 3) + 1 : 4;
  s->_decoder = table->open(&(ApxDecoderSetup){.codec = codec, .config = [config bytes], .configSize = [config length]});
  if (!s->_decoder) return kVTVideoDecoderBadDataErr;
  if (callback) s->_to = *callback;
  s->_attributes = [(__bridge NSDictionary *)image copy];
  s->_format = ns(format);
  s->_waiting = [NSMutableDictionary dictionary];
  s->_queue = dispatch_queue_create("apksim.decoding", NULL);
  dispatch_queue_set_specific(s->_queue, (void *)queueKey, (__bridge void *)s, NULL);
  *out = (VTDecompressionSessionRef)CFBridgingRetain(s);
  return 0;
}
void VTDecompressionSessionInvalidate(VTDecompressionSessionRef session) {
  ApxDecodingSession *s = of(session);
  if (!s) return;
  [s now:^{ __atomic_store_n(&s->_invalid, 1, __ATOMIC_SEQ_CST); }];
}
OSStatus VTDecompressionSessionDecodeFrame(VTDecompressionSessionRef session, CMSampleBufferRef b, VTDecodeFrameFlags flags, void *context, VTDecodeInfoFlags *out) {
  ApxDecodingSession *s = of(session);
  if (!s) return kVTInvalidSessionErr;
  if (!b) return kVTParameterErr;
  BOOL later = (flags & kVTDecodeFrame_EnableAsynchronousDecompression) != 0, show = !(flags & kVTDecodeFrame_DoNotOutputFrame);
  if (out) *out = later ? kVTDecodeInfo_Asynchronous : 0;
  BOOL ordered = (flags & kVTDecodeFrame_EnableTemporalProcessing) != 0;
  id keep = ns(b);
  dispatch_block_t work = ^{
    CMSampleBufferRef all = (__bridge CMSampleBufferRef)keep;
    OSStatus wrong = CMSampleBufferGetNumSamples(all) < 2 ? kCMSampleBufferError_CannotSubdivide : CMSampleBufferCallBlockForEachSample(all, ^OSStatus(CMSampleBufferRef one, CMItemCount i) {
      [s decode:one context:context show:show later:later ordered:ordered];
      return 0;
    });
    if (wrong) [s decode:all context:context show:show later:later ordered:ordered];  // one picture, or nothing says where each one begins
  };
  if (later) dispatch_async(s->_queue, work);
  else [s now:work];
  return 0;
}
OSStatus VTDecompressionSessionFinishDelayedFrames(VTDecompressionSessionRef session) {
  ApxDecodingSession *s = of(session);
  if (!s) return kVTInvalidSessionErr;
  [s now:^{ [s finish]; }];
  return 0;
}
OSStatus VTDecompressionSessionWaitForAsynchronousFrames(VTDecompressionSessionRef session) { return VTDecompressionSessionFinishDelayedFrames(session); }
Boolean VTDecompressionSessionCanAcceptFormatDescription(VTDecompressionSessionRef session, CMFormatDescriptionRef format) {
  ApxDecodingSession *s = of(session);
  return s && format && CMFormatDescriptionEqual((__bridge CMFormatDescriptionRef)s->_format, format);
}
// Nothing here is hardware. An app that asks wants to know whether films of that kind play.
Boolean VTIsHardwareDecodeSupported(CMVideoCodecType codec) {
  const ApxMediaDecoder *table = apx_media_decoder();
  return table && table->can(codec);
}
