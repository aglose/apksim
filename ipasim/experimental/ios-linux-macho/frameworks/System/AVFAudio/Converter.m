// AVAudioConverter over AudioToolbox's AudioConverter.
#import <AVFAudio/AVFAudio.h>
#import <AVFoundation/AVConstants.h>
#import <AudioToolbox/AudioToolbox.h>
#import "AudioConverter_Private.h"
#import "AVFAudio_Private.h"

static NSError *failure(OSStatus status) { return [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil]; }

@implementation AVAudioConverter {
  AudioConverterRef _converter;
  NSString *_algorithm;
}
- (instancetype)initFromFormat:(AVAudioFormat *)from toFormat:(AVAudioFormat *)to {
  if (!from || !to || !(self = [super init])) return nil;
  if (AudioConverterNew(from.streamDescription, to.streamDescription, &_converter)) return nil;
  _inputFormat = from;
  _outputFormat = to;
  self.magicCookie = from.magicCookie;
  return self;
}
- (void)dealloc {
  if (_converter) AudioConverterDispose(_converter);
}
- (void)reset { @synchronized (self) { AudioConverterReset(_converter); } }

// ---- Settings ----
- (UInt32)_apxNumber:(AudioConverterPropertyID)p {
  UInt32 v = 0, size = 4;
  @synchronized (self) { AudioConverterGetProperty(_converter, p, &size, &v); }
  return v;
}
- (void)_apxSet:(AudioConverterPropertyID)p number:(NSInteger)v {
  UInt32 n = (UInt32)MAX(0, MIN(v, UINT32_MAX));
  @synchronized (self) { AudioConverterSetProperty(_converter, p, 4, &n); }
}
- (NSArray *)channelMap {
  UInt32 size = _outputFormat.channelCount * 4;
  NSMutableData *d = [NSMutableData dataWithLength:size];
  @synchronized (self) { AudioConverterGetProperty(_converter, kAudioConverterChannelMap, &size, d.mutableBytes); }
  NSMutableArray *map = [NSMutableArray array];
  for (UInt32 i = 0; i < size / 4; i++) [map addObject:@(((const SInt32 *)d.bytes)[i])];
  return map;
}
- (void)setChannelMap:(NSArray *)map {
  NSMutableData *d = [NSMutableData data];
  for (NSNumber *n in map) [d appendBytes:&(SInt32){n.intValue} length:4];
  @synchronized (self) {
    // UNDOCUMENTED: what becomes of one that does not fit.
    if (AudioConverterSetProperty(_converter, kAudioConverterChannelMap, (UInt32)d.length, d.bytes)) [NSException raise:NSInvalidArgumentException format:@"The channel map does not fit the formats."];
  }
}
@synthesize magicCookie = _magicCookie, downmix = _downmix;
- (NSData *)magicCookie { @synchronized (self) { return _magicCookie; } }
- (void)setMagicCookie:(NSData *)cookie {
  @synchronized (self) {
    _magicCookie = [cookie copy];
    if (_inputFormat.streamDescription->mFormatID != kAudioFormatLinearPCM && cookie) AudioConverterSetProperty(_converter, kAudioConverterDecompressionMagicCookie, (UInt32)cookie.length, cookie.bytes);
  }
}
- (BOOL)downmix { @synchronized (self) { return _downmix; } }
- (void)setDownmix:(BOOL)mix {
  @synchronized (self) {
    _downmix = mix;
    ApxConverterSetMean(_converter, mix);
  }
}
- (NSInteger)sampleRateConverterQuality { return [self _apxNumber:kAudioConverterSampleRateConverterQuality]; }
- (void)setSampleRateConverterQuality:(NSInteger)q { [self _apxSet:kAudioConverterSampleRateConverterQuality number:q]; }
- (NSString *)sampleRateConverterAlgorithm { @synchronized (self) { return _algorithm; } }
- (void)setSampleRateConverterAlgorithm:(NSString *)name {
  @synchronized (self) { _algorithm = [name copy]; }
  [self _apxSet:kAudioConverterSampleRateConverterComplexity
         number:[name isEqual:AVSampleRateConverterAlgorithm_Mastering] ? kAudioConverterSampleRateConverterComplexity_Mastering : kAudioConverterSampleRateConverterComplexity_Normal];
}
- (AVAudioConverterPrimeMethod)primeMethod { return [self _apxNumber:kAudioConverterPrimeMethod]; }
- (void)setPrimeMethod:(AVAudioConverterPrimeMethod)method { [self _apxSet:kAudioConverterPrimeMethod number:method]; }
- (AVAudioConverterPrimeInfo)primeInfo {
  AudioConverterPrimeInfo info = {0};
  UInt32 size = sizeof info;
  @synchronized (self) { AudioConverterGetProperty(_converter, kAudioConverterPrimeInfo, &size, &info); }
  return (AVAudioConverterPrimeInfo){info.leadingFrames, info.trailingFrames};
}
- (void)setPrimeInfo:(AVAudioConverterPrimeInfo)info {
  AudioConverterPrimeInfo it = {info.leadingFrames, info.trailingFrames};
  @synchronized (self) { AudioConverterSetProperty(_converter, kAudioConverterPrimeInfo, sizeof it, &it); }
}
- (NSInteger)maximumOutputPacketSize { return [self _apxNumber:kAudioConverterPropertyMaximumOutputPacketSize]; }
// Of encoders.
- (NSArray *)availableEncodeBitRates { return nil; }
- (NSArray *)applicableEncodeBitRates { return nil; }
- (NSArray *)availableEncodeSampleRates { return nil; }
- (NSArray *)applicableEncodeSampleRates { return nil; }
- (NSArray *)availableEncodeChannelLayoutTags { return nil; }

// ---- Converting ----
- (BOOL)convertToBuffer:(AVAudioPCMBuffer *)output fromBuffer:(const AVAudioPCMBuffer *)input error:(NSError **)error {
  OSStatus status = kAudio_ParamError;
  if ([input.format isEqual:_inputFormat] && [output.format isEqual:_outputFormat] && output.frameCapacity >= input.frameLength) {
    @synchronized (self) { status = AudioConverterConvertComplexBuffer(_converter, input.frameLength, input.audioBufferList, output.mutableAudioBufferList); }
    [output _apxFull];
  }
  if (!status) output.frameLength = input.frameLength;
  else if (error) *error = failure(status);
  return !status;
}
typedef struct {
  __unsafe_unretained AVAudioConverter *converter;
  __unsafe_unretained AVAudioConverterInputBlock block;
  BOOL dry, over;
} Asked;
enum { DRY = 'dry ' };  // our own error, to stop without an end
static OSStatus ask(AudioConverterRef c, UInt32 *packets, AudioBufferList *list, AudioStreamPacketDescription **descriptions, void *context) {
  Asked *a = context;
  AVAudioConverterInputStatus status = AVAudioConverterInputStatus_HaveData;
  AVAudioBuffer *b = a->block(*packets, &status);
  *packets = 0;
  if (status == AVAudioConverterInputStatus_EndOfStream) {
    a->over = YES;
    return 0;
  }
  BOOL raw = [b isKindOfClass:AVAudioPCMBuffer.class];
  UInt32 n = raw ? ((AVAudioPCMBuffer *)b).frameLength : ((AVAudioCompressedBuffer *)b).packetCount;
  if (status == AVAudioConverterInputStatus_NoDataNow || !b || !n) {  // UNDOCUMENTED: that an empty buffer is no end
    a->dry = YES;
    return DRY;
  }
  if (![b.format isEqual:a->converter->_inputFormat]) return kAudio_ParamError;
  const AudioBufferList *from = b.audioBufferList;
  if (from->mNumberBuffers > list->mNumberBuffers) return kAudio_ParamError;
  for (UInt32 i = 0; i < from->mNumberBuffers; i++) list->mBuffers[i] = from->mBuffers[i];
  if (descriptions && !raw) *descriptions = ((AVAudioCompressedBuffer *)b).packetDescriptions;
  CFAutorelease(CFBridgingRetain(b));  // until it is read, which is before this pool ends
  *packets = n;
  return 0;
}
- (AVAudioConverterOutputStatus)convertToBuffer:(AVAudioBuffer *)buffer error:(NSError **)error withInputFromBlock:(AVAudioConverterInputBlock)block {
  AVAudioPCMBuffer *output = (AVAudioPCMBuffer *)buffer;
  if (![buffer isKindOfClass:AVAudioPCMBuffer.class] || ![output.format isEqual:_outputFormat] || !block) {
    if (error) *error = failure(kAudio_ParamError);
    return AVAudioConverterOutputStatus_Error;
  }
  Asked a = {self, block, NO, NO};
  UInt32 n = output.frameCapacity;
  OSStatus status;
  @synchronized (self) {
    @autoreleasepool { status = AudioConverterFillComplexBuffer(_converter, ask, &a, &n, output.mutableAudioBufferList, NULL); }
  }
  [output _apxFull];
  output.frameLength = n;
  if (status && !(status == DRY && a.dry)) {
    if (error) *error = failure(status);
    return AVAudioConverterOutputStatus_Error;
  }
  if (n == output.frameCapacity) return AVAudioConverterOutputStatus_HaveData;
  if (a.dry) return AVAudioConverterOutputStatus_InputRanDry;
  return n ? AVAudioConverterOutputStatus_HaveData : AVAudioConverterOutputStatus_EndOfStream;  // UNDOCUMENTED: that the last part still counts as data
}
@end
