#import <AVFAudio/AVFAudio.h>
#import <AudioToolbox/AudioToolbox.h>
#import "AVFAudio_Private.h"
#include "Layout.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static AVAudioCommonFormat pcm(BOOL floating, UInt32 bits) {
  if (floating) return bits == 32 ? AVAudioPCMFormatFloat32 : bits == 64 ? AVAudioPCMFormatFloat64 : AVAudioOtherFormat;
  return bits == 16 ? AVAudioPCMFormatInt16 : bits == 32 ? AVAudioPCMFormatInt32 : AVAudioOtherFormat;
}
@implementation AVAudioChannelLayout { NSData *_bytes; }
- (instancetype)initWithLayoutTag:(AudioChannelLayoutTag)tag {
  UInt32 channels = AudioChannelLayoutTag_GetNumberOfChannels(tag);
  if (!channels || channels > 1024 || !(self = [super init])) return nil;  // the two that name no channels among them
  AudioChannelLayout l = {.mChannelLayoutTag = tag};
  _bytes = [NSData dataWithBytes:&l length:sizeof l];
  return self;
}
- (instancetype)initWithLayout:(const AudioChannelLayout *)layout {
  if (!layout) return nil;
  AudioChannelLayoutTag tag = layout->mChannelLayoutTag;
  UInt32 size = sizeof tag;
  if (tag == kAudioChannelLayoutTag_UseChannelDescriptions && !AudioFormatGetProperty(kAudioFormatProperty_TagForChannelLayout, (UInt32)ApxLayoutSize(layout), layout, &size, &tag)) return [self initWithLayoutTag:tag];
  if ((self = [super init])) _bytes = [NSData dataWithBytes:layout length:ApxLayoutSize(layout)];
  return self;
}
- (const AudioChannelLayout *)layout { return _bytes.bytes; }
- (AudioChannelLayoutTag)layoutTag { return self.layout->mChannelLayoutTag; }
- (AVAudioChannelCount)channelCount { return ApxLayoutChannels(self.layout); }
- (BOOL)isEqual:(AVAudioChannelLayout *)other { return [other isKindOfClass:AVAudioChannelLayout.class] && [_bytes isEqual:other->_bytes]; }
- (NSUInteger)hash { return _bytes.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_bytes forKey:@"layout"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSData *d = [coder decodeObjectOfClass:NSData.class forKey:@"layout"];
  return d.length >= APX_LAYOUT_HEAD && ApxLayoutSize(d.bytes) <= d.length ? [self initWithLayout:d.bytes] : nil;
}
@end
@implementation AVAudioFormat {
  AudioStreamBasicDescription _asbd;
  AVAudioChannelLayout *_layout;
  CMAudioFormatDescriptionRef _description;
  NSData *_magicCookie;
}
- (void)dealloc {
  if (_description) CFRelease(_description);
}
- (instancetype)initStandardFormatWithSampleRate:(double)rate channels:(AVAudioChannelCount)channels {
  return [self initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:rate channels:channels interleaved:NO];
}
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)format sampleRate:(double)rate
                            channels:(AVAudioChannelCount)channels interleaved:(BOOL)interleaved {
  if (format < AVAudioPCMFormatFloat32 || format > AVAudioPCMFormatInt32 || !channels || channels > 1024 ||
      !isfinite(rate) || rate <= 0 || !(self = [super init])) return nil;
  _commonFormat = format;
  _sampleRate = rate;
  _channelCount = channels;
  _interleaved = interleaved;
  _standard = !interleaved && format == AVAudioPCMFormatFloat32;
  BOOL floating = format == AVAudioPCMFormatFloat32 || format == AVAudioPCMFormatFloat64;
  UInt32 bytes = format == AVAudioPCMFormatFloat64 ? 8 : format == AVAudioPCMFormatInt16 ? 2 : 4;
  UInt32 frame = bytes * (interleaved ? channels : 1);
  UInt32 flags = kAudioFormatFlagIsPacked | (floating ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) |
                 (interleaved ? 0 : kAudioFormatFlagIsNonInterleaved);
  _asbd = (AudioStreamBasicDescription){rate, kAudioFormatLinearPCM, flags, frame, 1, frame, channels, bytes * 8, 0};
  return self;
}
- (instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)desc {
  if (!desc || !desc->mFormatID || !desc->mChannelsPerFrame || desc->mChannelsPerFrame > 1024 || !isfinite(desc->mSampleRate) || desc->mSampleRate <= 0) return nil;
  BOOL raw = desc->mFormatID == kAudioFormatLinearPCM, floating = (desc->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
  BOOL interleaved = !(desc->mFormatFlags & kAudioFormatFlagIsNonInterleaved);
  UInt32 bytes = (desc->mBitsPerChannel + 7) / 8 * (interleaved ? desc->mChannelsPerFrame : 1);
  if (raw && (!bytes || desc->mBytesPerFrame < bytes || desc->mFramesPerPacket != 1 || desc->mBytesPerPacket != desc->mBytesPerFrame)) return nil;
  AVAudioCommonFormat common = AVAudioOtherFormat;
  if (raw && !(desc->mFormatFlags & kAudioFormatFlagIsBigEndian) && (floating || desc->mFormatFlags & kAudioFormatFlagIsSignedInteger) && desc->mBytesPerFrame == bytes)
    common = pcm(floating, desc->mBitsPerChannel);
  if (common) return [self initWithCommonFormat:common sampleRate:desc->mSampleRate channels:desc->mChannelsPerFrame interleaved:interleaved];
  if (!(self = [super init])) return nil;
  _sampleRate = desc->mSampleRate;
  _channelCount = desc->mChannelsPerFrame;
  _interleaved = raw && interleaved;
  _asbd = *desc;
  _asbd.mReserved = 0;
  return self;
}
// UNDOCUMENTED: that a layout of another number of channels than the format's gives nothing.
- (instancetype)_apxInitWithDescription:(const AudioStreamBasicDescription *)d layout:(AVAudioChannelLayout *)layout __attribute__((objc_method_family(init))) {
  if (!d || (layout ? layout.channelCount != d->mChannelsPerFrame : d->mChannelsPerFrame > 2)) return nil;
  if ((self = [self initWithStreamDescription:d])) _layout = layout;
  return self;
}
- (instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)d channelLayout:(AVAudioChannelLayout *)layout { return [self _apxInitWithDescription:d layout:layout]; }
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)format sampleRate:(double)rate interleaved:(BOOL)interleaved channelLayout:(AVAudioChannelLayout *)layout {
  if (!layout || !(self = [self initWithCommonFormat:format sampleRate:rate channels:layout.channelCount interleaved:interleaved])) return nil;
  _layout = layout;
  return self;
}
- (instancetype)initStandardFormatWithSampleRate:(double)rate channelLayout:(AVAudioChannelLayout *)layout {
  return [self initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:rate interleaved:NO channelLayout:layout];
}
- (AVAudioChannelLayout *)channelLayout { return _layout; }
- (instancetype)initWithCMAudioFormatDescription:(CMAudioFormatDescriptionRef)d {
  size_t size = 0;
  const void *cookie = d ? CMAudioFormatDescriptionGetMagicCookie(d, &size) : NULL;
  if ((self = [self initWithStreamDescription:d ? CMAudioFormatDescriptionGetStreamBasicDescription(d) : NULL]) && cookie && size) _magicCookie = [NSData dataWithBytes:cookie length:size];
  const AudioChannelLayout *layout = self ? CMAudioFormatDescriptionGetChannelLayout(d, NULL) : NULL;
  if (layout) _layout = [[AVAudioChannelLayout alloc] initWithLayout:layout];
  return self;
}
- (CMAudioFormatDescriptionRef)formatDescription {
  @synchronized (self) {
    if (!_description) CMAudioFormatDescriptionCreate(NULL, &_asbd, ApxLayoutSize(_layout.layout), _layout.layout, _magicCookie.length, _magicCookie.bytes, NULL, &_description);
    return _description;
  }
}
- (NSData *)magicCookie { @synchronized (self) { return _magicCookie; } }
- (void)setMagicCookie:(NSData *)cookie {
  @synchronized (self) {
    _magicCookie = [cookie copy];
    if (_description) CFAutorelease(_description);
    _description = NULL;
  }
}
- (instancetype)initWithSettings:(NSDictionary *)s {
  AudioStreamBasicDescription d = {.mSampleRate = [s[AVSampleRateKey] doubleValue], .mFormatID = [s[AVFormatIDKey] unsignedIntValue],
                                   .mChannelsPerFrame = [s[AVNumberOfChannelsKey] unsignedIntValue]};
  if (d.mFormatID == kAudioFormatLinearPCM) {
    BOOL apart = [s[AVLinearPCMIsNonInterleaved] boolValue];
    d.mBitsPerChannel = [s[AVLinearPCMBitDepthKey] unsignedIntValue];
    d.mFramesPerPacket = 1;
    if (d.mBitsPerChannel > 64 || d.mChannelsPerFrame > 1024) return nil;
    d.mBytesPerFrame = d.mBytesPerPacket = d.mBitsPerChannel / 8 * (apart ? 1 : d.mChannelsPerFrame);
    d.mFormatFlags = kAudioFormatFlagIsPacked | ([s[AVLinearPCMIsFloatKey] boolValue] ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) |
                     ([s[AVLinearPCMIsBigEndianKey] boolValue] ? kAudioFormatFlagIsBigEndian : 0) | (apart ? kAudioFormatFlagIsNonInterleaved : 0);
  }
  return [self initWithStreamDescription:&d];
}
- (NSDictionary *)settings {
  if (_asbd.mFormatID != kAudioFormatLinearPCM) return @{AVFormatIDKey:@(_asbd.mFormatID), AVSampleRateKey:@(_sampleRate), AVNumberOfChannelsKey:@(_channelCount)};
  return @{AVFormatIDKey:@(kAudioFormatLinearPCM), AVSampleRateKey:@(_sampleRate), AVNumberOfChannelsKey:@(_channelCount),
           AVLinearPCMBitDepthKey:@(_asbd.mBitsPerChannel), AVLinearPCMIsBigEndianKey:@((_asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0),
           AVLinearPCMIsFloatKey:@((_asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0),
           AVLinearPCMIsNonInterleaved:@(!_interleaved)};
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.settings forKey:@"settings"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *kinds = [NSSet setWithObjects:NSDictionary.class, NSString.class, NSNumber.class, nil];
  return [self initWithSettings:[coder decodeObjectOfClasses:kinds forKey:@"settings"]];
}
- (const AudioStreamBasicDescription *)streamDescription { return &_asbd; }
- (NSUInteger)hash { return _commonFormat ^ (_channelCount << 8); }
- (BOOL)isEqual:(AVAudioFormat *)other {
  if (![other isKindOfClass:AVAudioFormat.class]) return NO;
  NSData *mine = self.magicCookie, *its = other.magicCookie;
  return !memcmp(&_asbd, other.streamDescription, sizeof _asbd) && (_layout.layoutTag == other->_layout.layoutTag || !_layout || !other->_layout || [_layout isEqual:other->_layout]) && (mine == its || [mine isEqual:its]);
}
@end

@interface AVAudioCompressedBuffer ()
- (AVAudioCompressedBuffer *)_apxCopy;
@end

// Two views of one allocation: valid bytes for readers and total capacity for
// writers. The per-channel pointers address the first sample in either layout.
@implementation AVAudioBuffer {
 @package
  AVAudioFormat *_format;
  const AudioBufferList *_audioBufferList;
  AudioBufferList *_mutableAudioBufferList;
  void *_data;
  void **_channels;
}
- (instancetype)_initApxFormat:(AVAudioFormat *)format capacity:(AVAudioFrameCount)capacity {
  UInt32 channels = format.channelCount, planes = format.interleaved ? 1 : channels;
  if (!channels || !capacity || format.streamDescription->mFormatID != kAudioFormatLinearPCM || !(self = [super init])) return nil;
  uint64_t bytes = (uint64_t)format.streamDescription->mBytesPerFrame * capacity;
  if (bytes > UINT32_MAX || bytes * planes > SIZE_MAX) return nil;
  _format = format;
  size_t size = sizeof(AudioBufferList) + (planes - 1) * sizeof(AudioBuffer);
  AudioBufferList *read = calloc(1, size);
  _audioBufferList = read;
  _mutableAudioBufferList = calloc(1, size);
  _channels = calloc(channels, sizeof(void *));
  _data = calloc(planes, bytes);
  if (!read || !_mutableAudioBufferList || !_channels || !_data) return nil;
  read->mNumberBuffers = _mutableAudioBufferList->mNumberBuffers = planes;
  for (UInt32 i = 0; i < planes; ++i) {
    read->mBuffers[i] = (AudioBuffer){format.interleaved ? channels : 1, 0, (char *)_data + bytes*i};
    _mutableAudioBufferList->mBuffers[i] = read->mBuffers[i];
    _mutableAudioBufferList->mBuffers[i].mDataByteSize = (UInt32)bytes;
  }
  for (UInt32 c = 0; c < channels; ++c)
    _channels[c] = (char *)_data + c * (format.interleaved ? format.streamDescription->mBytesPerFrame / channels : bytes);
  return self;
}
- (void)dealloc {
  free(_data);
  free(_channels);
  free((void *)_audioBufferList);
  free(_mutableAudioBufferList);
}
- (id)copyWithZone:(NSZone *)zone { return [self mutableCopyWithZone:zone]; }
- (id)mutableCopyWithZone:(NSZone *)zone {
  if ([self isKindOfClass:AVAudioCompressedBuffer.class]) return [(AVAudioCompressedBuffer *)self _apxCopy];
  if (![self isKindOfClass:AVAudioPCMBuffer.class]) return nil;
  AVAudioPCMBuffer *source = (AVAudioPCMBuffer *)self;
  AVAudioPCMBuffer *result = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_format frameCapacity:source.frameCapacity];
  if (!result) return nil;
  result.frameLength = source.frameLength;
  for (UInt32 i = 0; i < _audioBufferList->mNumberBuffers; ++i)
    memcpy(result.audioBufferList->mBuffers[i].mData, _audioBufferList->mBuffers[i].mData, _audioBufferList->mBuffers[i].mDataByteSize);
  return result;
}
@end
@implementation AVAudioPCMBuffer
- (instancetype)initWithPCMFormat:(AVAudioFormat *)format frameCapacity:(AVAudioFrameCount)capacity {
  if ((self = [super _initApxFormat:format capacity:capacity])) {
    _frameCapacity = capacity;
    _stride = format.interleaved ? format.channelCount : 1;
  }
  return self;
}
- (void)_apxFull {
  for (UInt32 i = 0; i < self.mutableAudioBufferList->mNumberBuffers; ++i) self.mutableAudioBufferList->mBuffers[i].mDataByteSize = _frameCapacity * self.format.streamDescription->mBytesPerFrame;
}
@synthesize frameLength = _frameLength;
- (AVAudioFrameCount)frameLength { return _frameLength; }
- (void)setFrameLength:(AVAudioFrameCount)frames {
  if (frames > _frameCapacity) [NSException raise:NSInvalidArgumentException format:@"Audio buffer capacity exceeded."];
  _frameLength = frames;
  AudioBufferList *list = (AudioBufferList *)self.audioBufferList;
  for (UInt32 i = 0; i < list->mNumberBuffers; ++i) list->mBuffers[i].mDataByteSize = frames * self.format.streamDescription->mBytesPerFrame;
}
- (float *const *)floatChannelData { return self.format.commonFormat == AVAudioPCMFormatFloat32 ? (float *const *)_channels : NULL; }
- (int16_t *const *)int16ChannelData { return self.format.commonFormat == AVAudioPCMFormatInt16 ? (int16_t *const *)_channels : NULL; }
- (int32_t *const *)int32ChannelData { return self.format.commonFormat == AVAudioPCMFormatInt32 ? (int32_t *const *)_channels : NULL; }
@end

@implementation AVAudioCompressedBuffer {
  AudioStreamPacketDescription *_descriptions;
}
- (instancetype)initWithFormat:(AVAudioFormat *)format packetCapacity:(AVAudioPacketCount)packets {
  UInt32 each = format.streamDescription ? format.streamDescription->mBytesPerPacket : 0;
  if (!each) [NSException raise:NSInvalidArgumentException format:@"The format has packets of different sizes: give the largest one."];
  return [self initWithFormat:format packetCapacity:packets maximumPacketSize:each];
}
- (instancetype)initWithFormat:(AVAudioFormat *)format packetCapacity:(AVAudioPacketCount)packets maximumPacketSize:(NSInteger)most {
  if (!format || format.streamDescription->mFormatID == kAudioFormatLinearPCM) [NSException raise:NSInvalidArgumentException format:@"PCM is not compressed."];
  if (most <= 0 || most > UINT32_MAX || (uint64_t)most * packets > UINT32_MAX || !packets || !(self = [super init])) return nil;
  _format = format;
  _packetCapacity = packets;
  _maximumPacketSize = most;
  _byteCapacity = (uint32_t)most * packets;
  _data = calloc(1, _byteCapacity);
  AudioBufferList *list = calloc(1, sizeof(AudioBufferList));
  _audioBufferList = list;
  _mutableAudioBufferList = calloc(1, sizeof(AudioBufferList));
  if (!format.streamDescription->mBytesPerPacket) _descriptions = calloc(packets, sizeof *_descriptions);
  if (!_data || !list || !_mutableAudioBufferList || (!format.streamDescription->mBytesPerPacket && !_descriptions)) return nil;
  list->mNumberBuffers = _mutableAudioBufferList->mNumberBuffers = 1;
  list->mBuffers[0] = (AudioBuffer){format.channelCount, 0, _data};
  _mutableAudioBufferList->mBuffers[0] = (AudioBuffer){format.channelCount, _byteCapacity, _data};
  return self;
}
- (void)dealloc { free(_descriptions); }
- (AVAudioCompressedBuffer *)_apxCopy {
  AVAudioCompressedBuffer *b = [[AVAudioCompressedBuffer alloc] initWithFormat:self.format packetCapacity:_packetCapacity maximumPacketSize:_maximumPacketSize];
  if (!b) return nil;
  b.packetCount = _packetCount;
  b.byteLength = self.byteLength;
  memcpy(b.data, _data, _byteCapacity);
  if (_descriptions) memcpy(b->_descriptions, _descriptions, _packetCapacity * sizeof *_descriptions);
  return b;
}
@synthesize packetCount = _packetCount;
- (AVAudioPacketCount)packetCount { return _packetCount; }
- (void)setPacketCount:(AVAudioPacketCount)count {
  if (count > _packetCapacity) [NSException raise:NSInvalidArgumentException format:@"Audio buffer capacity exceeded."];
  _packetCount = count;
  UInt32 each = self.format.streamDescription->mBytesPerPacket;
  if (each) self.byteLength = MIN(_byteCapacity, count * each);
}
- (uint32_t)byteLength { return self.audioBufferList->mBuffers[0].mDataByteSize; }
- (void)setByteLength:(uint32_t)bytes {
  if (bytes > _byteCapacity) [NSException raise:NSInvalidArgumentException format:@"Audio buffer capacity exceeded."];
  ((AudioBufferList *)self.audioBufferList)->mBuffers[0].mDataByteSize = bytes;
}
- (void *)data { return _data; }
- (AudioStreamPacketDescription *)packetDescriptions { return _descriptions; }
@end
