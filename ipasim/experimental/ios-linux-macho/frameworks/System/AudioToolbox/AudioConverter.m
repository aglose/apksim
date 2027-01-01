// AudioConverter: PCM to PCM through Mix.c, and packets that the plugin "video" decodes to PCM. What the app gives is taken at once, so that
// nothing of it is looked at after its function was called again.
#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#import "AudioConverter_Private.h"
#include "MediaFile.h"
#include "Mix.h"
#include "apx.h"
#include "media_decoder.h"

typedef AudioStreamBasicDescription Format;
@interface ApxConverter : NSObject {
 @package
  Format _from, _to;
  ApxMix _mix;
  double _rate;       // of what the decoder gives; of PCM, _from's
  int _channels;
  const ApxMediaDecoder *_table;  // NULL: nothing is to be decoded
  ApxDecoder *_decoder;
  NSData *_cookie;
  NSArray<NSNumber *> *_map;
  BOOL _mean, _ended;
  UInt32 _prime, _quality, _complexity, _depth;
  NSNumber *_leading, *_trailing;  // what the app set for them, else nil
}
@end
@implementation ApxConverter
- (void)dealloc {
  ApxMixEnd(&_mix);
  if (_decoder) _table->close(_decoder);
}
- (OSStatus)begin {  // the stream, anew
  ApxMixEnd(&_mix);
  _ended = NO;
  int zeros = _complexity == kAudioConverterSampleRateConverterComplexity_Mastering || _quality >= kAudioConverterQuality_Max ? 32 : _quality >= kAudioConverterQuality_Medium ? 16 : 8;
  if (!ApxMixBegin(&_mix, _channels, _rate, (int)_to.mChannelsPerFrame, _to.mSampleRate, zeros, (int)_prime)) return kAudioConverterErr_FormatNotSupported;
  if (_leading && _mix.half) _mix.begins = _leading.doubleValue;
  [self mapTo:&_mix];
  return 0;
}
- (void)mapTo:(ApxMix *)m {
  m->mean = _mean && !_map && m->in != m->out && m->in > 1;
  for (int i = 0; i < (int)_map.count && i < m->out; i++) m->map[i] = _map[(NSUInteger)i].intValue;
}
@end

static ApxConverter *converter(AudioConverterRef c) { return (__bridge ApxConverter *)c; }
static UInt32 framesOf(const Format *a) {  // in a packet
  if (a->mFramesPerPacket) return a->mFramesPerPacket;
  return a->mFormatID == kAudioFormatMPEG4AAC ? 1024 : 1152;
}
void ApxConverterSetMean(AudioConverterRef c, bool mean) {
  converter(c)->_mean = mean;
  [converter(c) mapTo:&converter(c)->_mix];
}

OSStatus AudioConverterNew(const Format *from, const Format *to, AudioConverterRef *out) {
  if (!from || !to || !out) return kAudio_ParamError;
  *out = NULL;
  if (to->mFormatID != kAudioFormatLinearPCM) {
    apx_gap("AudioToolbox: encoding sound (AudioConverter, AVAudioConverter and AVAudioFile make only PCM)");
    return kAudioConverterErr_FormatNotSupported;
  }
  if (!ApxPCMKnown(to) || (from->mFormatID == kAudioFormatLinearPCM && !ApxPCMKnown(from))) {
    apx_gap("AudioToolbox: PCM of more than 64 channels, of integers above 32 bits or with fractions, or whose bytes do not fit its bits");
    return kAudioConverterErr_FormatNotSupported;
  }
  ApxConverter *c = [ApxConverter new];
  c->_from = *from;
  c->_to = *to;
  c->_rate = from->mSampleRate;
  c->_channels = (int)MIN(from->mChannelsPerFrame, INT32_MAX);
  c->_prime = kConverterPrimeMethod_Normal;
  c->_quality = kAudioConverterQuality_Medium;  // UNDOCUMENTED
  c->_complexity = kAudioConverterSampleRateConverterComplexity_Normal;
  if (from->mFormatID != kAudioFormatLinearPCM) {
    uint32_t codec = from->mFormatID == kAudioFormatMPEG4AAC ? 'mp4a' : from->mFormatID;
    c->_table = apx_media_decoder();
    if (!c->_table) return kAudioConverterErr_FormatNotSupported;  // which left its gap
    if (!c->_table->can(codec)) {
      apx_gap([NSString stringWithFormat:@"AudioToolbox: decoding '%c%c%c%c' (the plugin \"video\" has no such decoder)", codec >> 24 & 127, codec >> 16 & 127, codec >> 8 & 127, codec & 127].UTF8String);
      return kAudioConverterErr_FormatNotSupported;
    }
  }
  OSStatus status = [c begin];
  if (status) return status;
  *out = (AudioConverterRef)CFBridgingRetain(c);
  return 0;
}
OSStatus AudioConverterDispose(AudioConverterRef c) {
  if (!c) return kAudio_ParamError;
  CFRelease(c);
  return 0;
}
OSStatus AudioConverterReset(AudioConverterRef ref) {
  if (!ref) return kAudio_ParamError;
  ApxConverter *c = converter(ref);
  if (c->_decoder) c->_table->reset(c->_decoder);
  return [c begin];
}

// ---- What comes in ----
static OSStatus takePCM(ApxConverter *c, UInt32 frames, const AudioBufferList *list) {
  const Format *a = &c->_from;
  UInt32 there = ApxPCMFrames(a, list), bytes = ApxPCMBytes(a);
  frames = MIN(frames, there);
  if (!frames) return kAudioConverterErr_InvalidInputSize;
  double *to = ApxMixRoom(&c->_mix, frames);
  if (!to) return kAudio_MemFullError;
  BOOL apart = (a->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
  for (UInt32 k = 0; k < a->mChannelsPerFrame; k++) {
    const uint8_t *p = (const uint8_t *)list->mBuffers[apart ? k : 0].mData + (apart ? 0 : k * bytes);
    for (UInt32 i = 0; i < frames; i++) to[(size_t)i * a->mChannelsPerFrame + k] = ApxPCMLoad(p + (size_t)i * a->mBytesPerFrame, a);
  }
  ApxMixAdd(&c->_mix, frames);
  return 0;
}
static OSStatus pull(ApxConverter *c) {  // what is decoded
  ApxSound s;
  while (c->_table->sound(c->_decoder, &s)) {
    if (s.frames <= 0 || s.channels < 1 || s.rate < 1) continue;
    if (s.rate != c->_rate || s.channels != c->_channels) {  // AAC may say so only in its packets
      c->_rate = s.rate;
      c->_channels = s.channels;
      OSStatus status = [c begin];
      if (status) return status;
    }
    double *to = ApxMixRoom(&c->_mix, s.frames);
    if (!to) return kAudio_MemFullError;
    for (size_t i = 0; i < (size_t)s.frames * (size_t)s.channels; i++) to[i] = s.samples[i];
    ApxMixAdd(&c->_mix, s.frames);
  }
  return 0;
}
static OSStatus openDecoder(ApxConverter *c) {
  if (c->_decoder) return 0;
  ApxDecoderSetup s = {.codec = c->_from.mFormatID == kAudioFormatMPEG4AAC ? 'mp4a' : c->_from.mFormatID, .rate = (int)MIN(c->_from.mSampleRate, 1e6), .channels = c->_channels};
  if (c->_cookie.length && s.codec == 'mp4a') {
    // UNDOCUMENTED: what the cookie of AAC is. Here the descriptors of an MPEG-4 file, as CMAudioFormatDescription has them, or the AudioSpecificConfig alone.
    s.config = ApxMediaDecoderConfig(c->_cookie.bytes, c->_cookie.length, &s.configSize);
    if (!s.config) {
      s.config = c->_cookie.bytes;
      s.configSize = c->_cookie.length;
    }
  }
  c->_decoder = c->_table->open(&s);
  return c->_decoder ? 0 : kAudioConverterErr_FormatNotSupported;
}
static OSStatus takePackets(ApxConverter *c, UInt32 packets, const AudioBufferList *list, const AudioStreamPacketDescription *d) {
  const uint8_t *data = list->mNumberBuffers ? list->mBuffers[0].mData : NULL;
  UInt32 size = data ? list->mBuffers[0].mDataByteSize : 0, each = c->_from.mBytesPerPacket;
  if (!d && !each) return kAudioConverterErr_RequiresPacketDescriptionsError;
  OSStatus status = openDecoder(c);
  BOOL bad = NO;
  for (UInt32 i = 0; i < packets && !status; i++) {
    int64_t at = d ? d[i].mStartOffset : (int64_t)i * each, n = d ? d[i].mDataByteSize : each;
    if (at < 0 || at > size || n > size - at) return kAudioConverterErr_InvalidInputSize;
    if (n && c->_table->send(c->_decoder, data + at, (size_t)n, i, 0) < 0) bad = YES;
    status = pull(c);
  }
  return status ?: bad ? kAudioConverterErr_UnspecifiedError : 0;  // UNDOCUMENTED: which error. The packets behind a damaged one are decoded
}

OSStatus AudioConverterFillComplexBuffer(AudioConverterRef ref, AudioConverterComplexInputDataProc input, void *context, UInt32 *packets, AudioBufferList *out,
                                         AudioStreamPacketDescription *descriptions) {
  if (!ref || !input || !packets || !out) return kAudio_ParamError;
  ApxConverter *c = converter(ref);
  UInt32 room = ApxPCMFrames(&c->_to, out), want = MIN(*packets, room), done = 0;
  if (*packets && !room) {
    *packets = 0;
    return kAudioConverterErr_InvalidOutputSize;
  }
  OSStatus status = 0;
  BOOL apart = !c->_table && (c->_from.mFormatFlags & kAudioFormatFlagIsNonInterleaved);
  UInt32 planes = apart ? c->_from.mChannelsPerFrame : 1;
  NSMutableData *memory = [NSMutableData dataWithLength:sizeof(AudioBufferList) + planes * sizeof(AudioBuffer)];
  AudioBufferList *list = memory.mutableBytes;
  while (done < want && !status) {
    done += ApxMixGive(&c->_mix, &c->_to, out, done, want - done);
    if (done == want || c->_ended) break;
    int64_t frames = ApxMixNeeds(&c->_mix, want - done);
    UInt32 n = (UInt32)(c->_table ? (frames + framesOf(&c->_from) - 1) / framesOf(&c->_from) : frames);
    list->mNumberBuffers = planes;
    for (UInt32 i = 0; i < planes; i++) list->mBuffers[i] = (AudioBuffer){apart ? 1 : c->_from.mChannelsPerFrame, 0, NULL};
    AudioStreamPacketDescription *d = NULL;
    status = input(ref, &n, list, c->_table ? &d : NULL, context);
    if (status) break;
    if (n) {
      status = c->_table ? takePackets(c, n, list, d) : takePCM(c, n, list);
      continue;
    }
    if (c->_decoder) {
      c->_table->send(c->_decoder, NULL, 0, 0, 0);
      status = pull(c);
    }
    c->_mix.ended = c->_ended = YES;
  }
  if (done < want) done += ApxMixGive(&c->_mix, &c->_to, out, done, want - done);
  for (UInt32 i = 0; i < out->mNumberBuffers; i++) out->mBuffers[i].mDataByteSize = done * c->_to.mBytesPerFrame;
  *packets = done;
  return status;
}
OSStatus AudioConverterConvertComplexBuffer(AudioConverterRef ref, UInt32 frames, const AudioBufferList *in, AudioBufferList *out) {
  if (!ref || !in || !out) return kAudio_ParamError;
  ApxConverter *c = converter(ref);
  if (c->_table || c->_from.mSampleRate != c->_to.mSampleRate) return kAudioConverterErr_OperationNotSupported;
  if (frames > ApxPCMFrames(&c->_from, in)) return kAudioConverterErr_InvalidInputSize;
  if (frames > ApxPCMFrames(&c->_to, out)) return kAudioConverterErr_InvalidOutputSize;
  // By itself: it neither needs what other calls left nor changes it.
  ApxMix kept = c->_mix;
  OSStatus status = ApxMixBegin(&c->_mix, c->_channels, c->_rate, kept.out, c->_to.mSampleRate, 4, APX_MIX_NORMAL) ? 0 : kAudio_MemFullError;
  [c mapTo:&c->_mix];
  for (UInt32 at = 0; at < frames && !status;) {  // in pieces, for the memory
    UInt32 n = MIN(frames - at, 4096), planes = c->_from.mFormatFlags & kAudioFormatFlagIsNonInterleaved ? c->_from.mChannelsPerFrame : 1;
    struct { UInt32 count; AudioBuffer all[APX_MOST_CHANNELS]; } part = {planes, {{0}}};
    for (UInt32 i = 0; i < planes; i++) part.all[i] = (AudioBuffer){in->mBuffers[i].mNumberChannels, n * c->_from.mBytesPerFrame, (uint8_t *)in->mBuffers[i].mData + (size_t)at * c->_from.mBytesPerFrame};
    status = takePCM(c, n, (const AudioBufferList *)&part);
    if (!status) at += ApxMixGive(&c->_mix, &c->_to, out, at, n);
  }
  ApxMixEnd(&c->_mix);
  c->_mix = kept;
  if (!status) for (UInt32 i = 0; i < out->mNumberBuffers; i++) out->mBuffers[i].mDataByteSize = frames * c->_to.mBytesPerFrame;
  return status;
}
OSStatus AudioConverterConvertBuffer(AudioConverterRef ref, UInt32 size, const void *data, UInt32 *outSize, void *out) {
  if (!ref || !data || !outSize || !out) return kAudio_ParamError;
  ApxConverter *c = converter(ref);
  // One buffer is all that this call has.
  BOOL apart = (c->_from.mFormatFlags & kAudioFormatFlagIsNonInterleaved && c->_from.mChannelsPerFrame > 1) || (c->_to.mFormatFlags & kAudioFormatFlagIsNonInterleaved && c->_to.mChannelsPerFrame > 1);
  if (c->_table || apart) return kAudioConverterErr_OperationNotSupported;
  if (size % c->_from.mBytesPerFrame) return kAudioConverterErr_InvalidInputSize;
  AudioBufferList in = {1, {{c->_from.mChannelsPerFrame, size, (void *)data}}}, to = {1, {{c->_to.mChannelsPerFrame, *outSize, out}}};
  OSStatus status = AudioConverterConvertComplexBuffer(ref, size / c->_from.mBytesPerFrame, &in, &to);
  if (!status) *outSize = to.mBuffers[0].mDataByteSize;
  return status;
}

// ---- Properties ----
static UInt32 sizeOf(ApxConverter *c, AudioConverterPropertyID id, BOOL *writable) {  // 0: there is none
  *writable = NO;
  switch (id) {
    case kAudioConverterPropertyMinimumInputBufferSize: case kAudioConverterPropertyMinimumOutputBufferSize: case kAudioConverterPropertyMaximumInputPacketSize:
    case kAudioConverterPropertyMaximumOutputPacketSize: case kAudioConverterPropertyCalculateInputBufferSize: case kAudioConverterPropertyCalculateOutputBufferSize:
    case kAudioConverterPropertyCanResumeFromInterruption: return 4;
    case kAudioConverterSampleRateConverterComplexity: case kAudioConverterSampleRateConverterQuality: case kAudioConverterPrimeMethod: case kAudioConverterPropertyBitDepthHint:
      *writable = YES;
      return 4;
    case kAudioConverterPrimeInfo:
      *writable = YES;
      return sizeof(AudioConverterPrimeInfo);
    case kAudioConverterChannelMap:
      *writable = YES;
      return c->_to.mChannelsPerFrame * 4;
    case kAudioConverterDecompressionMagicCookie:
      *writable = c->_table != NULL;
      return (UInt32)c->_cookie.length;
    case kAudioConverterCurrentInputStreamDescription: case kAudioConverterCurrentOutputStreamDescription: return sizeof(Format);
    default: return 0;
  }
}
static OSStatus unknown(AudioConverterPropertyID id) {
  switch (id) {  // of encoders: that there are none was said
    case kAudioConverterCodecQuality: case kAudioConverterCompressionMagicCookie: case kAudioConverterEncodeBitRate: case kAudioConverterEncodeAdjustableSampleRate:
    case kAudioConverterApplicableEncodeBitRates: case kAudioConverterAvailableEncodeBitRates: case kAudioConverterApplicableEncodeSampleRates:
    case kAudioConverterAvailableEncodeSampleRates: case kAudioConverterAvailableEncodeChannelLayoutTags: case kAudioConverterPropertyFormatList: break;
    default:
      apx_gap([NSString stringWithFormat:@"AudioToolbox: AudioConverter's property '%c%c%c%c'", id >> 24 & 127, id >> 16 & 127, id >> 8 & 127, id & 127].UTF8String);
  }
  return kAudioConverterErr_PropertyNotSupported;
}
OSStatus AudioConverterGetPropertyInfo(AudioConverterRef ref, AudioConverterPropertyID id, UInt32 *size, Boolean *writable) {
  if (!ref) return kAudio_ParamError;
  BOOL w;
  UInt32 n = sizeOf(converter(ref), id, &w);
  if (!n && !w) return unknown(id);
  if (size) *size = n;
  if (writable) *writable = w;
  return 0;
}
OSStatus AudioConverterGetProperty(AudioConverterRef ref, AudioConverterPropertyID id, UInt32 *size, void *out) {
  if (!ref || !size || !out) return kAudio_ParamError;
  ApxConverter *c = converter(ref);
  BOOL w;
  UInt32 n = sizeOf(c, id, &w), one = 0;
  if (!n) return unknown(id);
  if (*size < n) return kAudioConverterErr_BadPropertySizeError;
  AudioConverterPrimeInfo prime = {0};
  double step = c->_to.mSampleRate / c->_rate;
  const void *from = &one;
  UInt32 inFrame = c->_from.mBytesPerFrame, outFrame = c->_to.mBytesPerFrame, asked = 0, most = 0x2000;  // no packet of AAC or MP3 is larger
  if (id == kAudioConverterPropertyCalculateInputBufferSize || id == kAudioConverterPropertyCalculateOutputBufferSize) memcpy(&asked, out, 4);
  switch (id) {
    case kAudioConverterPropertyMinimumInputBufferSize: case kAudioConverterPropertyMaximumInputPacketSize: one = c->_table ? c->_from.mBytesPerPacket ?: most : inFrame; break;
    case kAudioConverterPropertyMinimumOutputBufferSize: case kAudioConverterPropertyMaximumOutputPacketSize: one = outFrame; break;
    case kAudioConverterPropertyCalculateInputBufferSize:
    case kAudioConverterPropertyCalculateOutputBufferSize: {
      if (c->_table) return kAudioConverterErr_OperationNotSupported;  // it depends on the packets
      BOOL back = id == kAudioConverterPropertyCalculateInputBufferSize;
      double bytes = ceil(back ? floor((double)asked / outFrame) / step : floor((double)asked / inFrame) * step) * (back ? inFrame : outFrame);
      one = (UInt32)MIN(bytes, UINT32_MAX);
      break;
    }
    case kAudioConverterPropertyCanResumeFromInterruption: one = 1; break;
    case kAudioConverterSampleRateConverterComplexity: one = c->_complexity; break;
    case kAudioConverterSampleRateConverterQuality: one = c->_quality; break;
    case kAudioConverterPrimeMethod: one = c->_prime; break;
    case kAudioConverterPropertyBitDepthHint: one = c->_depth; break;
    case kAudioConverterPrimeInfo:
      if (c->_prime == kConverterPrimeMethod_Pre) prime.leadingFrames = (UInt32)c->_mix.half;
      if (c->_prime != kConverterPrimeMethod_None) prime.trailingFrames = (UInt32)c->_mix.half;
      if (c->_leading) prime = (AudioConverterPrimeInfo){c->_leading.unsignedIntValue, c->_trailing.unsignedIntValue};
      from = &prime;
      break;
    case kAudioConverterChannelMap: from = c->_mix.map; break;
    case kAudioConverterDecompressionMagicCookie: from = c->_cookie.bytes; break;
    case kAudioConverterCurrentInputStreamDescription: from = &c->_from; break;
    case kAudioConverterCurrentOutputStreamDescription: from = &c->_to; break;
  }
  memcpy(out, from, n);
  *size = n;
  return 0;
}
OSStatus AudioConverterSetProperty(AudioConverterRef ref, AudioConverterPropertyID id, UInt32 size, const void *data) {
  if (!ref || (!data && size)) return kAudio_ParamError;
  ApxConverter *c = converter(ref);
  BOOL w;
  UInt32 n = sizeOf(c, id, &w), one = 0;
  if (!n && !w) return unknown(id);
  if (!w) return kAudioConverterErr_OperationNotSupported;
  if (id == kAudioConverterDecompressionMagicCookie) {
    c->_cookie = [NSData dataWithBytes:data length:size];
    if (c->_decoder) c->_table->close(c->_decoder);
    c->_decoder = NULL;
    return 0;
  }
  if (size != n) return kAudioConverterErr_BadPropertySizeError;
  if (id == kAudioConverterChannelMap) {
    NSMutableArray *map = [NSMutableArray array];
    for (UInt32 i = 0; i < c->_to.mChannelsPerFrame; i++) {
      SInt32 from;
      memcpy(&from, (const uint8_t *)data + i * 4, 4);
      if (from >= c->_channels) return kAudio_ParamError;  // UNDOCUMENTED: which error
      [map addObject:@(from)];
    }
    c->_map = map;
    [c mapTo:&c->_mix];
    return 0;
  }
  memcpy(&one, data, 4);
  if (id == kAudioConverterPropertyBitDepthHint) {
    c->_depth = one;
    return 0;
  }
  if (id == kAudioConverterPrimeInfo) {
    // So many of the first frames go before the first one that comes out. The frames behind the end are silence, however many are named.
    AudioConverterPrimeInfo info;
    memcpy(&info, data, sizeof info);
    if (info.leadingFrames > 1 << 24) return kAudio_ParamError;
    c->_leading = @(info.leadingFrames);
    c->_trailing = @(info.trailingFrames);
  } else if (id == kAudioConverterPrimeMethod) {
    if (one > kConverterPrimeMethod_None) return kAudio_ParamError;
    c->_prime = one;
    c->_leading = c->_trailing = nil;
  } else if (id == kAudioConverterSampleRateConverterComplexity) {
    c->_complexity = one;
  } else {
    c->_quality = one;
  }
  // These are of the stream's beginning. UNDOCUMENTED: what they do to one that runs; here they wait for its reset.
  return c->_mix.frames || c->_mix.given ? 0 : [c begin];
}
