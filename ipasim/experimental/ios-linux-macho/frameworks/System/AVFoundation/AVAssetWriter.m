// Films and sounds that an app writes. Pictures become H.264 with the small encoder that is here; sound becomes PCM, for there is no encoder for it: what an
// app asks for as AAC is PCM in the same file. What is compressed already goes into the file as it is.
#import "MovieFile.h"
#import "Captions.h"
#import "AudioFile_Private.h"
#import <AudioToolbox/AudioToolbox.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "../AudioToolbox/Mix.h"
#include "apx.h"

AVFileTypeProfile const AVFileTypeProfileMPEG4AppleHLS = @"MPEG4AppleHLS", AVFileTypeProfileMPEG4CMAFCompliant = @"MPEG4CMAFCompliant";
AVAssetWriterInputMediaDataLocation const AVAssetWriterInputMediaDataLocationInterleavedWithMainMediaData = @"AVAssetWriterInputMediaDataLocationInterleavedWithMainMediaData",
    AVAssetWriterInputMediaDataLocationBeforeMainMediaDataNotInterleaved = @"AVAssetWriterInputMediaDataLocationBeforeMainMediaDataNotInterleaved",
    AVAssetWriterInputMediaDataLocationSparselyInterleavedWithMainMediaData = @"AVAssetWriterInputMediaDataLocationSparselyInterleavedWithMainMediaData";

@interface AVAssetWriter ()
- (BOOL)_apxAppend:(BOOL (^)(NSError **error))work;  // with the lock, while it writes; an error ends the writing
- (BOOL)_apxWrites;
- (BOOL)_apxBegun;  // a session
- (NSError *)_apxPut:(CMSampleBufferRef)sample of:(ApxMovieTrack *)track;
- (NSError *)_apxPutSound:(const void *)bytes frames:(UInt32)frames as:(const AudioStreamBasicDescription *)format at:(CMTime)time;
- (AVFileType)_apxType;
- (BOOL)_apxWantsKey:(CMTime)time;
- (NSError *)_apxLess;  // an input has ended
@end
static BOOL isMovie(AVFileType t) {
  return [@[ AVFileTypeQuickTimeMovie, AVFileTypeMPEG4, AVFileTypeAppleM4V, AVFileTypeAppleM4A, AVFileType3GPP, AVFileType3GPP2 ] containsObject:t ?: @""];
}
static BOOL isText(AVFileType t) { return [t isEqual:AVFileTypeAppleiTT]; }
static AudioFileTypeID soundType(AVFileType t) {
  return [t isEqual:AVFileTypeWAVE] ? kAudioFileWAVEType : [t isEqual:AVFileTypeAIFF] ? kAudioFileAIFFType : [t isEqual:AVFileTypeAIFC] ? kAudioFileAIFCType
       : [t isEqual:AVFileTypeCoreAudioFormat] ? kAudioFileCAFType : 0;
}
static NSError *misfit(void) { return ApxMediaError(AVErrorInvalidSourceMedia, @"Cannot Encode", @"The samples are of a format that cannot be written."); }

// ---- Inputs ----
@interface AVAssetWriterInput ()
- (void)_apxJoin:(AVAssetWriter *)writer;
- (void)_apxStarted;
- (NSError *)_apxDrain;  // what the change of the rate holds back
- (BOOL)_apxAppendPicture:(CVPixelBufferRef)picture at:(CMTime)time length:(CMTime)length;
- (void)_apxGroup:(int)number first:(BOOL)first;
- (ApxMovieTrack *)_apxTrack;
- (AVAssetWriter *)_apxWriter;
@end
@implementation AVAssetWriterInput {
  __weak AVAssetWriter *_writer;
  ApxMovieTrack *_track;
  ApxFilmEncoder *_encoder;
  CMTime _before;  // the last picture's time
  // Of sound that is changed.
  ApxMix _mix;
  AudioStreamBasicDescription _from, _to;
  CMFormatDescriptionRef _format;
  CMTime _begins;
  int64_t _given;
  double _taken;  // seconds that went in since _begins
  dispatch_queue_t _queue;
  void (^_block)(void);
  BOOL _finished;
  unsigned _appended;
  int _group;
  BOOL _notFirst;
  void (^_atEnd)(AVAssetWriterInput *);
  NSMutableArray<AVCaption *> *_texts;
  NSMutableArray<NSArray *> *_beside;  // [another input, the four letters that say what it is for this one] each
}
@synthesize sourceFormatHint = _hint;
+ (instancetype)assetWriterInputWithMediaType:(AVMediaType)type outputSettings:(NSDictionary *)settings { return [[self alloc] initWithMediaType:type outputSettings:settings]; }
+ (instancetype)assetWriterInputWithMediaType:(AVMediaType)type outputSettings:(NSDictionary *)settings sourceFormatHint:(CMFormatDescriptionRef)hint {
  return [[self alloc] initWithMediaType:type outputSettings:settings sourceFormatHint:hint];
}
- (instancetype)initWithMediaType:(AVMediaType)type outputSettings:(NSDictionary *)settings { return [self initWithMediaType:type outputSettings:settings sourceFormatHint:NULL]; }
- (instancetype)initWithMediaType:(AVMediaType)type outputSettings:(NSDictionary *)settings sourceFormatHint:(CMFormatDescriptionRef)hint {
  NSString *missing = nil;
  if (settings && [type isEqual:AVMediaTypeVideo])
    missing = !settings[AVVideoCodecKey] ? @"AVVideoCodecKey" : [settings[AVVideoWidthKey] intValue] <= 0 ? @"AVVideoWidthKey" : [settings[AVVideoHeightKey] intValue] <= 0 ? @"AVVideoHeightKey" : nil;
  if (settings && [type isEqual:AVMediaTypeAudio]) missing = !settings[AVFormatIDKey] ? @"AVFormatIDKey" : nil;
  if (!type || missing)
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInput initWithMediaType:outputSettings:sourceFormatHint:] %@", missing ? [@"the output settings need a value for " stringByAppendingString:missing] : @"invalid parameter not satisfying: mediaType != nil"];
  if ((self = [super init])) {
    _mediaType = [type copy];
    _outputSettings = [settings copy];
    _hint = hint ? (CMFormatDescriptionRef)CFRetain(hint) : NULL;
    _metadata = @[];
    _transform = CGAffineTransformIdentity;
    _preferredVolume = 1;
    _marksOutputTrackAsEnabled = YES;
    _preferredMediaChunkDuration = _before = _begins = kCMTimeInvalid;
    _mediaDataLocation = AVAssetWriterInputMediaDataLocationInterleavedWithMainMediaData;
  }
  return self;
}
- (void)dealloc {
  if (_hint) CFRelease(_hint);
  if (_format) CFRelease(_format);
  ApxMixEnd(&_mix);
}
- (void)_apxJoin:(AVAssetWriter *)writer {
  if (_writer && _writer != writer) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter addInput:] the input is already attached to an asset writer"];
  _writer = writer;
}
- (void)_apxGroup:(int)number first:(BOOL)first { _group = number, _notFirst = !first; }
- (void)_apxLate:(SEL)what {
  AVAssetWriter *w = _writer;
  if (w && w.status != AVAssetWriterStatusUnknown)
    [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriterInput %@] cannot be called after writing has started", NSStringFromSelector(what)];
}
- (void)setTransform:(CGAffineTransform)t { [self _apxLate:_cmd]; _transform = t; }
- (void)setNaturalSize:(CGSize)size { [self _apxLate:_cmd]; _naturalSize = size; }
- (void)setMetadata:(NSArray *)items { [self _apxLate:_cmd]; _metadata = [items copy] ?: @[]; }
- (void)setMediaTimeScale:(CMTimeScale)scale {
  [self _apxLate:_cmd];
  if ([_mediaType isEqual:AVMediaTypeAudio] && scale) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInput setMediaTimeScale:] sound has the timescale of its rate"];
  _mediaTimeScale = scale;
}
- (AVAssetWriter *)_apxWriter { return _writer; }
// The track that it writes is made with the first sample, so that nothing changes behind it.
- (ApxMovieTrack *)_apxTrack {
  if (_track) return _track;
  _track = [ApxMovieTrack new];
  _track->_kind = [_mediaType isEqual:AVMediaTypeVideo] ? 'vide' : [_mediaType isEqual:AVMediaTypeMetadata] ? 'meta' : [_mediaType isEqual:AVMediaTypeSubtitle] ? 'sbtl' : [_mediaType isEqual:AVMediaTypeText] ? 'text' : 'soun';
  _track->_scale = _mediaTimeScale;
  _track->_turn = _transform;
  _track->_size = _naturalSize;
  _track->_volume = _preferredVolume;
  _track->_enabled = _marksOutputTrackAsEnabled && !_notFirst;
  _track->_group = _group;
  _track->_language = _languageCode;
  _track->_tag = _extendedLanguageTag;
  _track->_metadata = _metadata;
  NSMutableArray *beside = [NSMutableArray array];
  for (NSArray *one in _beside) [beside addObject:@[ [one[0] _apxTrack], one[1] ]];  // each input knows only those before it in a circle
  _track->_beside = beside;
  return _track;
}

// ---- When it takes something ----
// Nothing waits here: what is appended is encoded and in the file when the method returns.
- (BOOL)isReadyForMoreMediaData { return !_finished && [_writer _apxWrites]; }
- (void)_apxStarted {
  [self willChangeValueForKey:@"readyForMoreMediaData"];
  [self didChangeValueForKey:@"readyForMoreMediaData"];
  if (_block) [self _apxAsk:0];
}
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block {
  if (!queue || !block) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInput requestMediaDataWhenReadyOnQueue:usingBlock:] needs a queue and a block"];
  @synchronized(self) {
    if (_block) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriterInput requestMediaDataWhenReadyOnQueue:usingBlock:] cannot be called more than once"];
    _queue = queue;
    _block = [block copy];
  }
  if (self.readyForMoreMediaData) [self _apxAsk:0];
}
- (void)_apxAsk:(double)later {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(later * NSEC_PER_SEC)), _queue, ^{
    void (^block)(void);
    @synchronized(self) { block = self->_block; }
    if (!block) return;
    if (!self.readyForMoreMediaData) {
      @synchronized(self) { self->_block = nil; }
      return;
    }
    unsigned before = self->_appended;
    block();
    if (self.readyForMoreMediaData) [self _apxAsk:self->_appended == before ? 0.01 : 0];  // it has nothing yet
  });
}
- (void)markAsFinished {
  AVAssetWriter *w = _writer;
  if (!w || w.status == AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriterInput markAsFinished] Cannot call method when status is 0"];
  if (_finished) return;
  if (_atEnd && w._apxBegun) _atEnd(self);
  [w _apxAppend:^BOOL(NSError **error) {
    *error = [self _apxDrain];
    self._apxTrack->_ended = YES;
    if (!*error) *error = [self->_writer _apxLess];
    return !*error;
  }];
  [self willChangeValueForKey:@"readyForMoreMediaData"];
  _finished = YES;
  [self didChangeValueForKey:@"readyForMoreMediaData"];
  @synchronized(self) { _block = nil; }
}

// ---- Appending ----
- (void)set_apxAtEnd:(void (^)(AVAssetWriterInput *))block { _atEnd = [block copy]; }
- (void (^)(AVAssetWriterInput *))_apxAtEnd { return _atEnd; }
- (BOOL)_apxText { return isText(_writer._apxType); }
- (NSArray *)_apxTexts { return _texts ?: @[]; }
- (BOOL)_apxCaption:(AVCaption *)caption {
  CMTimeRange r = caption.timeRange;
  if (!CMTIME_IS_NUMERIC(r.start) || !CMTIME_IS_NUMERIC(r.duration) || r.duration.value <= 0) return NO;
  return [_writer _apxAppend:^BOOL(NSError **error) {
    if (!self->_texts) self->_texts = [NSMutableArray array];
    self->_appended++;
    if (self->_texts.count >= 100000) {
      *error = ApxMediaError(AVErrorOperationNotAllowed, @"Cannot Save", @"These are too many captions for a file.");
      return NO;
    }
    [self->_texts addObject:[caption copy]];
    return YES;
  }];
}
- (BOOL)_apxMay:(SEL)what {  // raises for a mistake of the app's
  AVAssetWriter *w = _writer;
  AVAssetWriterStatus status = w ? w.status : AVAssetWriterStatusUnknown;
  if (status == AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriterInput %@] Cannot append before writing has started", NSStringFromSelector(what)];
  if (status == AVAssetWriterStatusWriting && !w._apxBegun) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriterInput %@] Cannot append before a session has started", NSStringFromSelector(what)];
  if (status == AVAssetWriterStatusWriting && _finished) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriterInput %@] Cannot append after the input was marked as finished", NSStringFromSelector(what)];
  return status == AVAssetWriterStatusWriting;
}
- (BOOL)appendSampleBuffer:(CMSampleBufferRef)sample {
  if (!sample) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInput appendSampleBuffer:] invalid parameter not satisfying: sampleBuffer != NULL"];
  if (![self _apxMay:_cmd]) return NO;
  BOOL text = [@[ AVMediaTypeText, AVMediaTypeSubtitle ] containsObject:_mediaType];  // its settings are for an adaptor
  if ((!_outputSettings || text) && CMSampleBufferGetImageBuffer(sample) == NULL) {
    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
    const AudioStreamBasicDescription *a = format && [_mediaType isEqual:AVMediaTypeAudio] ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
    if (!a || a->mFormatID != kAudioFormatLinearPCM)
      return [_writer _apxAppend:^BOOL(NSError **error) {
        *error = [self->_writer _apxPut:sample of:self._apxTrack];
        self->_appended++;
        return !*error;
      }];
  }
  if ([_mediaType isEqual:AVMediaTypeVideo])
    return [self _apxAppendPicture:CMSampleBufferGetImageBuffer(sample) at:CMSampleBufferGetPresentationTimeStamp(sample) length:CMSampleBufferGetDuration(sample)];
  return [_writer _apxAppend:^BOOL(NSError **error) {
    *error = [self _apxSound:sample];
    self->_appended++;
    return !*error;
  }];
}
- (BOOL)_apxAppendPicture:(CVPixelBufferRef)picture at:(CMTime)time length:(CMTime)length {
  if (![self _apxMay:@selector(appendSampleBuffer:)]) return NO;
  return [_writer _apxAppend:^BOOL(NSError **error) {
    self->_appended++;
    NSDictionary *s = self->_outputSettings, *how = s[AVVideoCompressionPropertiesKey];
    if (!picture || !s) {
      *error = misfit();
      return NO;
    }
    if (!CMTIME_IS_NUMERIC(time) || (CMTIME_IS_VALID(self->_before) && CMTimeCompare(time, self->_before) <= 0)) {
      *error = ApxMediaError(AVErrorInvalidSourceMedia, @"Cannot Save", @"The time of a picture is not behind the time of the one before it.");
      return NO;
    }
    if (!self->_encoder) {
      if (![s[AVVideoCodecKey] isEqual:AVVideoCodecTypeH264]) apx_gap("AVFoundation: encoding HEVC (the film is written as H.264)");
      double rate = [how[AVVideoExpectedSourceFrameRateKey] doubleValue], seconds = [how[AVVideoMaxKeyFrameIntervalDurationKey] doubleValue];
      int keys = [how[AVVideoMaxKeyFrameIntervalKey] intValue];
      if (seconds > 0) keys = MAX(1, MIN(keys > 0 ? keys : INT_MAX, (int)MIN(1e6, seconds * (rate > 0 ? rate : 30))));
      self->_encoder = [[ApxFilmEncoder alloc] initWithWidth:[s[AVVideoWidthKey] intValue] height:[s[AVVideoHeightKey] intValue] rate:rate bits:[how[AVVideoAverageBitRateKey] doubleValue] keys:keys];
      if (!self->_encoder) {
        *error = ApxMediaError(AVErrorEncoderNotFound, @"Cannot Encode", @"There is no encoder for pictures of this size.");
        return NO;
      }
    }
    BOOL key = NO;
    NSData *bytes = [self->_encoder encode:picture mode:s[AVVideoScalingModeKey] key:[self->_writer _apxWantsKey:time] isKey:&key];
    CMSampleTimingInfo when = {.duration = length, .presentationTimeStamp = time, .decodeTimeStamp = kCMTimeInvalid};
    CMSampleBufferRef b = bytes ? ApxSampleOf(bytes.bytes, bytes.length, self->_encoder.format, 1, when, bytes.length) : NULL;
    if (!b) {
      *error = ApxMediaError(AVErrorEncodeFailed, @"Cannot Encode", @"The picture could not be encoded.");
      return NO;
    }
    if (!key) ((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, true)).firstObject[(__bridge id)kCMSampleAttachmentKey_NotSync] = @YES;
    *error = [self->_writer _apxPut:b of:self._apxTrack];
    CFRelease(b);
    self->_before = time;
    return !*error;
  }];
}

// ---- Sound ----
- (AudioStreamBasicDescription)_apxWanted {
  NSDictionary *s = _outputSettings;
  AVFileType type = _writer._apxType;
  BOOL pcm = !s || [s[AVFormatIDKey] unsignedIntValue] == kAudioFormatLinearPCM;
  double rate = [s[AVSampleRateKey] doubleValue];
  UInt32 channels = [s[AVNumberOfChannelsKey] unsignedIntValue], bits = pcm ? [s[AVLinearPCMBitDepthKey] unsignedIntValue] : 16;
  BOOL real = pcm && [s[AVLinearPCMIsFloatKey] boolValue], big = pcm ? [s[AVLinearPCMIsBigEndianKey] boolValue] : isMovie(type);
  if (!s) bits = _from.mBitsPerChannel, real = (_from.mFormatFlags & kAudioFormatFlagIsFloat) != 0, big = (_from.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0;
  if (!(bits == 32 || (real ? bits == 64 : bits == 8 || bits == 16 || bits == 24))) bits = real ? 32 : 16;
  if ([type isEqual:AVFileTypeWAVE]) big = NO;
  if ([type isEqual:AVFileTypeAIFF]) real = NO, big = YES, bits = MIN(bits, 32);
  if ([type isEqual:AVFileTypeAIFC]) big = YES;
  if (!(rate >= 1000 && rate <= 768000)) rate = _from.mSampleRate;
  if (!channels || channels > 8) channels = _from.mChannelsPerFrame;
  UInt32 each = bits / 8 * channels;
  BOOL sign = !real && !(bits == 8 && [type isEqual:AVFileTypeWAVE]);
  return (AudioStreamBasicDescription){.mSampleRate = rate, .mFormatID = kAudioFormatLinearPCM, .mChannelsPerFrame = channels, .mBitsPerChannel = bits, .mFramesPerPacket = 1, .mBytesPerFrame = each,
    .mBytesPerPacket = each, .mFormatFlags = kAudioFormatFlagIsPacked | (real ? kAudioFormatFlagIsFloat : sign ? kAudioFormatFlagIsSignedInteger : 0) | (big && bits > 8 ? kAudioFormatFlagIsBigEndian : 0)};
}
- (NSError *)_apxGive {  // what the mix has ready goes to the file
  enum { ROOM = 1 << 15 };
  NSMutableData *room = [NSMutableData dataWithLength:ROOM];
  UInt32 most = ROOM / _to.mBytesPerFrame;
  for (;;) {
    AudioBufferList list = {1, {{_to.mChannelsPerFrame, most * _to.mBytesPerFrame, room.mutableBytes}}};
    UInt32 n = ApxMixGive(&_mix, &_to, &list, 0, most);
    if (!n) return nil;
    NSError *e;
    if (isMovie(_writer._apxType)) {
      CMSampleTimingInfo when = {.duration = CMTimeMake(1, (int32_t)_to.mSampleRate), .decodeTimeStamp = kCMTimeInvalid,
                                 .presentationTimeStamp = CMTimeAdd(_begins, CMTimeMake(_given, (int32_t)_to.mSampleRate))};
      CMSampleBufferRef b = ApxSampleOf(room.bytes, (size_t)n * _to.mBytesPerFrame, _format, n, when, _to.mBytesPerFrame);
      if (!b) return misfit();
      e = [_writer _apxPut:b of:self._apxTrack];
      CFRelease(b);
    } else {
      e = [_writer _apxPutSound:room.bytes frames:n as:&_to at:CMTimeAdd(_begins, CMTimeMake(_given, (int32_t)_to.mSampleRate))];
    }
    _given += n;
    if (e) return e;
  }
}
- (NSError *)_apxDrain {
  if (!_mix.in) return nil;
  _mix.ended = true;
  NSError *e = [self _apxGive];
  ApxMixEnd(&_mix);
  _mix = (ApxMix){0};
  return e;
}
- (NSError *)_apxSound:(CMSampleBufferRef)sample {
  CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
  const AudioStreamBasicDescription *a = format && CMFormatDescriptionGetMediaType(format) == kCMMediaType_Audio ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
  CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
  int64_t frames = CMSampleBufferGetNumSamples(sample);
  CMTime at = CMSampleBufferGetPresentationTimeStamp(sample);
  if (!frames) return nil;
  if (!a || !block || a->mFormatID != kAudioFormatLinearPCM || !ApxPCMKnown(a) || a->mChannelsPerFrame > 8 || !CMTIME_IS_NUMERIC(at)) return misfit();
  UInt32 channels = a->mChannelsPerFrame, bytes = ApxPCMBytes(a);
  BOOL apart = (a->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
  size_t size = CMBlockBufferGetDataLength(block), each = apart ? bytes : a->mBytesPerFrame;
  if (!each || frames > INT32_MAX || size / each / (apart ? channels : 1) < (size_t)frames) return misfit();
  // Another format, or a pause: what comes begins anew at its own time.
  double off = _mix.in ? CMTimeGetSeconds(CMTimeSubtract(at, _begins)) - _taken : 0;
  if (_mix.in && (memcmp(a, &_from, sizeof *a) || off > 0.02)) {
    NSError *e = [self _apxDrain];
    if (e) return e;
  }
  if (!_mix.in) {
    _from = *a;
    AudioStreamBasicDescription to = _format ? _to : self._apxWanted;  // the file keeps its first one
    if (!_format) {
      _to = to;
      if (CMAudioFormatDescriptionCreate(NULL, &to, 0, NULL, 0, NULL, NULL, &_format)) return misfit();
      uint32_t id = [_outputSettings[AVFormatIDKey] unsignedIntValue];
      if (_outputSettings && id != kAudioFormatLinearPCM)
        apx_gap([NSString stringWithFormat:@"AVFoundation: encoding sound as '%@' (it is written as PCM)", ApxMediaCode(id)].UTF8String);
    }
    if (!ApxMixBegin(&_mix, (int)channels, a->mSampleRate, (int)to.mChannelsPerFrame, to.mSampleRate, 16, APX_MIX_NORMAL)) return misfit();
    _begins = at;
    _given = 0;
    _taken = 0;
  }
  NSMutableData *own = [NSMutableData dataWithLength:size];
  if (CMBlockBufferCopyDataBytes(block, 0, size, own.mutableBytes)) return misfit();
  for (int64_t done = 0; done < frames;) {
    int64_t n = MIN(frames - done, 8192);
    double *to = ApxMixRoom(&_mix, n);
    if (!to) return misfit();
    for (UInt32 c = 0; c < channels; c++) {
      const uint8_t *p = (const uint8_t *)own.bytes + (apart ? (size_t)c * (size_t)frames : c) * bytes;
      for (int64_t i = 0; i < n; i++) to[i * channels + c] = ApxPCMLoad(p + (size_t)(done + i) * each, a);
    }
    ApxMixAdd(&_mix, n);
    done += n;
    NSError *e = [self _apxGive];
    if (e) return e;
  }
  _taken += (double)frames / a->mSampleRate;
  return nil;
}

// ---- What changes nothing ----
- (BOOL)canAddTrackAssociationWithTrackOfInput:(AVAssetWriterInput *)input type:(NSString *)type {
  NSNumber *code = type ? ApxTrackReferences()[type] : nil;
  if (!input || input == self || !code || (_writer && !isMovie(_writer._apxType))) return NO;
  switch (code.unsignedIntValue) {
    case 'cdsc': return [_mediaType isEqual:AVMediaTypeMetadata];
    case 'fall': return [_mediaType isEqual:AVMediaTypeAudio] && [input.mediaType isEqual:AVMediaTypeAudio];
    case 'folw': return [_mediaType isEqual:AVMediaTypeAudio] && [input.mediaType isEqual:AVMediaTypeSubtitle];
    case 'forc': return [_mediaType isEqual:AVMediaTypeSubtitle] && [input.mediaType isEqual:AVMediaTypeSubtitle];
    case 'tmcd': return [input.mediaType isEqual:AVMediaTypeTimecode];
    default: return [input.mediaType isEqual:AVMediaTypeText];  // the list of chapters
  }
}
- (void)addTrackAssociationWithTrackOfInput:(AVAssetWriterInput *)input type:(NSString *)type {
  [self _apxLate:_cmd];
  if (![self canAddTrackAssociationWithTrackOfInput:input type:type])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInput addTrackAssociationWithTrackOfInput:type:] the tracks cannot be associated"];
  if (!_beside) _beside = [NSMutableArray array];
  NSArray *one = @[ input, ApxTrackReferences()[type] ];
  if (![_beside containsObject:one]) [_beside addObject:one];
}
- (BOOL)canPerformMultiplePasses { return NO; }
- (AVAssetWriterInputPassDescription *)currentPassDescription { return nil; }
- (void)respondToEachPassDescriptionOnQueue:(dispatch_queue_t)queue usingBlock:(dispatch_block_t)block { dispatch_async(queue, block); }  // there is one, whose description is nil at its end
- (void)markCurrentPassAsFinished { [self markAsFinished]; }
@end
@implementation AVAssetWriterInputPassDescription
- (NSArray *)sourceTimeRanges { return @[ [NSValue valueWithCMTimeRange:CMTimeRangeMake(kCMTimeZero, kCMTimePositiveInfinity)] ]; }
@end
@implementation AVAssetWriterInputGroup
+ (instancetype)assetWriterInputGroupWithInputs:(NSArray *)inputs defaultInput:(AVAssetWriterInput *)first { return [[self alloc] initWithInputs:inputs defaultInput:first]; }
- (instancetype)initWithInputs:(NSArray *)inputs defaultInput:(AVAssetWriterInput *)first {
  if ((self = [super init])) _inputs = [inputs copy], _defaultInput = first;
  return self;
}
@end

// ---- Pixel buffers without samples around them ----
@implementation AVAssetWriterInputPixelBufferAdaptor {
  CVPixelBufferPoolRef _pool;
}
+ (instancetype)assetWriterInputPixelBufferAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(NSDictionary *)attributes {
  return [[self alloc] initWithAssetWriterInput:input sourcePixelBufferAttributes:attributes];
}
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(NSDictionary *)attributes {
  if (![input.mediaType isEqual:AVMediaTypeVideo])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInputPixelBufferAdaptor initWithAssetWriterInput:sourcePixelBufferAttributes:] the input is not one for video"];
  if ((self = [super init])) _assetWriterInput = input, _sourcePixelBufferAttributes = [attributes copy];
  return self;
}
- (void)dealloc { CVPixelBufferPoolRelease(_pool); }
- (CVPixelBufferPoolRef)pixelBufferPool {
  AVAssetWriterInput *input = _assetWriterInput;
  AVAssetWriter *w = input._apxWriter;
  if (!w._apxWrites || !w._apxBegun) return NULL;
  @synchronized(self) {
    if (_pool) return _pool;
    NSMutableDictionary *a = [_sourcePixelBufferAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *width = (__bridge id)kCVPixelBufferWidthKey, *height = (__bridge id)kCVPixelBufferHeightKey, *format = (__bridge id)kCVPixelBufferPixelFormatTypeKey;
    if (!a[width]) a[width] = input.outputSettings[AVVideoWidthKey];
    if (!a[height]) a[height] = input.outputSettings[AVVideoHeightKey];
    if ([a[format] isKindOfClass:NSArray.class]) a[format] = [a[format] firstObject];
    if (!a[format]) a[format] = @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);  // UNDOCUMENTED
    if (a[width] && a[height]) CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)a, &_pool);
    return _pool;
  }
}
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)picture withPresentationTime:(CMTime)time {
  if (!picture) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInputPixelBufferAdaptor appendPixelBuffer:withPresentationTime:] invalid parameter not satisfying: pixelBuffer != NULL"];
  return [_assetWriterInput _apxAppendPicture:picture at:time length:kCMTimeInvalid];
}
@end
// ---- What is told of a segment ----
@implementation AVAssetSegmentReportSampleInformation
- (instancetype)_initApxAt:(CMTime)time offset:(NSInteger)offset length:(NSInteger)length key:(BOOL)key {
  if ((self = [super init])) _presentationTimeStamp = time, _offset = offset, _length = length, _isSyncSample = key;
  return self;
}
@end
@implementation AVAssetSegmentTrackReport
- (instancetype)_initApx:(CMPersistentTrackID)number type:(AVMediaType)type from:(CMTime)from lasts:(CMTime)lasts first:(AVAssetSegmentReportSampleInformation *)first {
  if ((self = [super init])) _trackID = number, _mediaType = type, _earliestPresentationTimeStamp = from, _duration = lasts, _firstVideoSampleInformation = first;
  return self;
}
@end
@interface AVAssetSegmentReport ()
- (instancetype)_initApx:(AVAssetSegmentType)type tracks:(NSArray *)tracks __attribute__((objc_method_family(init)));
@end
@implementation AVAssetSegmentReport
- (instancetype)_initApx:(AVAssetSegmentType)type tracks:(NSArray *)tracks {
  if ((self = [super init])) _segmentType = type, _trackReports = [tracks copy];
  return self;
}
@end

// ---- The writer ----
@implementation AVAssetWriter {
  NSRecursiveLock *_lock;
  ApxMovieFile *_file;
  ExtAudioFileRef _sound;
  int64_t _heard;  // frames in it
  UInt32 _frame;   // bytes of one
  double _rate;
  NSMutableArray<AVAssetWriterInput *> *_inputs;
  NSMutableArray<AVAssetWriterInputGroup *> *_groups;
  CMTime _from, _until;
  BOOL _segments;
}
@synthesize status = _status, error = _error;
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key { return ![key isEqual:@"status"] && [super automaticallyNotifiesObserversForKey:key]; }
+ (instancetype)assetWriterWithURL:(NSURL *)url fileType:(AVFileType)type error:(NSError **)error { return [[self alloc] initWithURL:url fileType:type error:error]; }
- (void)_apxBase {
  _lock = [NSRecursiveLock new];
  _inputs = [NSMutableArray array];
  _groups = [NSMutableArray array];
  _metadata = @[];
  _initialMovieFragmentSequenceNumber = 1;
  _from = _until = _movieFragmentInterval = _initialMovieFragmentInterval = _overallDurationHint = _initialSegmentStartTime = _preferredOutputSegmentInterval = kCMTimeInvalid;
}
- (instancetype)initWithURL:(NSURL *)url fileType:(AVFileType)type error:(NSError **)error {
  if (!url.isFileURL) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter initWithURL:fileType:error:] invalid parameter not satisfying: [outputURL isFileURL]"];
  if (!isMovie(type) && !soundType(type) && !isText(type)) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter initWithURL:fileType:error:] Invalid file type UTI"];
  if ((self = [super init])) {
    [self _apxBase];
    _outputURL = [url copy];
    _outputFileType = [type copy];
  }
  if (error) *error = nil;
  return self;
}
- (instancetype)initWithContentType:(UTType *)type {
  if ((self = [super init])) {
    [self _apxBase];
    _outputFileType = [type.identifier copy];
    _segments = YES;
  }
  return self;
}
- (void)dealloc {
  if (_sound) ExtAudioFileDispose(_sound);
}
- (AVAssetWriterStatus)status { return __atomic_load_n(&_status, __ATOMIC_ACQUIRE); }
- (void)_apxTurn:(AVAssetWriterStatus)status error:(NSError *)error {
  [self willChangeValueForKey:@"status"];
  if (error) _error = error;
  __atomic_store_n(&_status, status, __ATOMIC_RELEASE);
  [self didChangeValueForKey:@"status"];
}
- (NSError *)error {
  [_lock lock];
  NSError *e = _error;
  [_lock unlock];
  return e;
}
- (AVFileType)_apxType { return _outputFileType; }
- (BOOL)_apxWrites { return self.status == AVAssetWriterStatusWriting; }
- (BOOL)_apxBegun { return CMTIME_IS_VALID(_from); }
- (NSArray *)inputs { return [_inputs copy]; }
- (NSArray *)inputGroups { return [_groups copy]; }
- (NSArray *)availableMediaTypes {
  if (isText(_outputFileType)) return @[ AVMediaTypeText ];
  return !isMovie(_outputFileType) || [_outputFileType isEqual:AVFileTypeAppleM4A] ? @[ AVMediaTypeAudio ] : @[ AVMediaTypeVideo, AVMediaTypeAudio, AVMediaTypeMetadata, AVMediaTypeSubtitle, AVMediaTypeText ];
}
- (BOOL)canApplyOutputSettings:(NSDictionary *)s forMediaType:(AVMediaType)type {
  if (![self.availableMediaTypes containsObject:type ?: @""]) return NO;
  if (isText(_outputFileType)) return YES;
  if (!s) return isMovie(_outputFileType);
  if ([@[ AVMediaTypeText, AVMediaTypeSubtitle ] containsObject:type]) {
    uint32_t format = ApxCaptionFormat(s);
    if (!format || ApxTextEntry(format)) return YES;
    apx_gap([NSString stringWithFormat:@"AVFoundation: writing captions of the kind '%@'", ApxMediaCode(format)].UTF8String);
    return NO;
  }
  if ([type isEqual:AVMediaTypeMetadata]) return NO;  // it is written as it comes
  if ([type isEqual:AVMediaTypeVideo]) {
    id codec = s[AVVideoCodecKey];
    if (!codec || [codec isEqual:AVVideoCodecTypeH264] || [codec isEqual:AVVideoCodecTypeHEVC]) return YES;
    apx_gap([NSString stringWithFormat:@"AVFoundation: encoding pictures as '%@'", codec].UTF8String);
    return NO;
  }
  // PCM is for QuickTime and for files that hold nothing else.
  BOOL pcm = [s[AVFormatIDKey] unsignedIntValue] == kAudioFormatLinearPCM;
  if ([s[AVLinearPCMIsNonInterleaved] boolValue]) return NO;
  if (!isMovie(_outputFileType)) return pcm || soundType(_outputFileType) == kAudioFileCAFType;
  return !pcm || [_outputFileType isEqual:AVFileTypeQuickTimeMovie];
}
- (BOOL)canAddInput:(AVAssetWriterInput *)input {
  if (!input || [_inputs containsObject:input]) return NO;
  if (![self.availableMediaTypes containsObject:input.mediaType]) {
    if (isMovie(_outputFileType) && ![input.mediaType isEqual:AVMediaTypeVideo])
      apx_gap([NSString stringWithFormat:@"AVFoundation: writing tracks of the kind '%@'", input.mediaType].UTF8String);
    return NO;
  }
  if (!isMovie(_outputFileType) && _inputs.count) return NO;
  if ([input.mediaType isEqual:AVMediaTypeMetadata] && input.sourceFormatHint && CMFormatDescriptionGetMediaSubType(input.sourceFormatHint) != kCMMetadataFormatType_Boxed) return NO;
  return [self canApplyOutputSettings:input.outputSettings forMediaType:input.mediaType];
}
- (void)addInput:(AVAssetWriterInput *)input {
  if (self.status != AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter addInput:] Cannot call method when status is %ld", (long)self.status];
  if (![self canAddInput:input]) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter addInput:] the input cannot be added to this writer"];
  [input _apxJoin:self];
  [_inputs addObject:input];
}
- (BOOL)canAddInputGroup:(AVAssetWriterInputGroup *)group {
  for (AVAssetWriterInput *i in group.inputs)
    if (![_inputs containsObject:i] || ![i.mediaType isEqual:group.inputs.firstObject.mediaType]) return NO;
  return group && ![_groups containsObject:group] && isMovie(_outputFileType);
}
- (void)addInputGroup:(AVAssetWriterInputGroup *)group {
  if (self.status != AVAssetWriterStatusUnknown || ![self canAddInputGroup:group]) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter addInputGroup:] the group cannot be added to this writer"];
  [_groups addObject:group];
  for (AVAssetWriterInput *i in group.inputs) [i _apxGroup:(int)_groups.count first:i == (group.defaultInput ?: group.inputs.firstObject)];
}

// ---- From the beginning to the end ----
- (BOOL)startWriting {
  if (_segments && self.status == AVAssetWriterStatusUnknown) [self _apxCheckSegments];  // it raises, and may not keep the lock then
  [_lock lock];
  if (self.status == AVAssetWriterStatusUnknown) {
    NSError *e = nil;
    if (!_inputs.count) {
      e = ApxMediaError(AVErrorUnknown, @"Cannot Save", @"The writer has no input.");
    } else if (_segments) {
      __weak AVAssetWriter *me = self;
      _file = [[ApxMovieFile alloc] initWithProfile:_outputFileTypeProfile give:^(NSData *piece, NSArray *reports) { [me _apxGive:piece reports:reports]; }];
      _file->_every = _preferredOutputSegmentInterval;
      _file->_next = CMTIME_IS_NUMERIC(_file->_every) ? CMTimeAdd(_initialSegmentStartTime, _file->_every) : kCMTimeInvalid;
    } else if (isMovie(_outputFileType)) {
      _file = [[ApxMovieFile alloc] initWithURL:_outputURL type:_outputFileType error:&e];
      // Only a QuickTime film is written so.
      if (_file && [_outputFileType isEqual:AVFileTypeQuickTimeMovie] && CMTIME_IS_NUMERIC(_movieFragmentInterval) && CMTimeGetSeconds(_movieFragmentInterval) > 0) _file->_pieced = YES, _file->_every = _movieFragmentInterval;
    } else if ([NSFileManager.defaultManager fileExistsAtPath:_outputURL.path]) {
      e = ApxMediaError(AVErrorFileAlreadyExists, @"Cannot Save", @"A file with that name already exists.");
    }
    if (_file && _file->_pieced) {
      NSMutableArray *all = [NSMutableArray array];
      for (AVAssetWriterInput *i in _inputs) [all addObject:i._apxTrack];
      _file->_expected = all;
      _file->_metadata = _metadata;
      _file->_scale = _movieTimeScale;
      _file->_number = (uint32_t)_initialMovieFragmentSequenceNumber;
    }
    [self _apxTurn:e ? AVAssetWriterStatusFailed : AVAssetWriterStatusWriting error:e];
  }
  BOOL writes = self._apxWrites;
  [_lock unlock];
  if (writes)
    for (AVAssetWriterInput *i in _inputs) [i _apxStarted];
  return writes;
}
- (void)startSessionAtSourceTime:(CMTime)time {
  if (self.status == AVAssetWriterStatusFailed || self.status == AVAssetWriterStatusCancelled) return;
  if (!self._apxWrites || self._apxBegun) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter startSessionAtSourceTime:] %@", self._apxBegun ? @"there is only one session" : @"Cannot call method when status is 0"];
  if (!CMTIME_IS_NUMERIC(time)) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter startSessionAtSourceTime:] invalid parameter not satisfying: CMTIME_IS_NUMERIC(startTime)"];
  [_lock lock];
  _from = time;
  if (_file && _file->_pieced) {
    _file->_start = time;
    CMTime first = CMTIME_IS_NUMERIC(_initialMovieFragmentInterval) && CMTimeGetSeconds(_initialMovieFragmentInterval) > 0 ? _initialMovieFragmentInterval : _movieFragmentInterval;
    if (!_segments) _file->_next = CMTimeAdd(time, first);
  }
  [_lock unlock];
}
- (void)endSessionAtSourceTime:(CMTime)time {
  if (self.status == AVAssetWriterStatusFailed || self.status == AVAssetWriterStatusCancelled) return;
  if (!self._apxBegun || CMTimeCompare(time, _from) < 0) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter endSessionAtSourceTime:] there is no session that ends then"];
  _until = time;
}
- (BOOL)_apxAppend:(BOOL (^)(NSError **))work {
  [_lock lock];
  BOOL fine = NO;
  NSError *e = nil;
  if (self._apxWrites) {
    @autoreleasepool {
      fine = work(&e);
    }
    if (!fine) [self _apxFail:e];
  }
  [_lock unlock];
  return fine;
}
- (void)_apxFail:(NSError *)e {
  [self _apxDrop];
  [self _apxTurn:AVAssetWriterStatusFailed error:e ?: ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"An unknown error occurred.")];
}
- (void)_apxDrop {
  [_file drop];
  _file = nil;
  if (_sound) {
    ExtAudioFileDispose(_sound);
    _sound = NULL;
    [NSFileManager.defaultManager removeItemAtURL:_outputURL error:NULL];
  }
}
- (NSError *)_apxPut:(CMSampleBufferRef)sample of:(ApxMovieTrack *)track {
  return _file ? [_file add:track sample:sample] : misfit();
}
// Such a file has no times of its own: it begins with the session, and what comes before that is left out.
- (NSError *)_apxPutSound:(const void *)bytes frames:(UInt32)frames as:(const AudioStreamBasicDescription *)a at:(CMTime)time {
  double off = round(CMTimeGetSeconds(CMTimeSubtract(time, _from)) * a->mSampleRate);
  if (!(fabs(off) < 1e15)) return misfit();
  int64_t place = (int64_t)off, early = MAX(0, -place);
  if (early >= frames) return nil;
  if (!_sound && ExtAudioFileCreateWithURL((__bridge CFURLRef)_outputURL, soundType(_outputFileType), a, NULL, 0, &_sound)) {
    _sound = NULL;
    return misfit();
  }
  _frame = a->mBytesPerFrame, _rate = a->mSampleRate;
  if (place > _heard + 2) {  // a pause; what is only rounded is none
    int64_t left = place - _heard;
    if (left > UINT32_MAX / _frame) return ApxMediaError(AVErrorMaximumDurationReached, @"Cannot Save", @"The pause between two samples is too long.");
    NSMutableData *none = [NSMutableData dataWithLength:(NSUInteger)MIN(left, 4096) * _frame];
    if (!(a->mFormatFlags & (kAudioFormatFlagIsFloat | kAudioFormatFlagIsSignedInteger))) memset(none.mutableBytes, 0x80, none.length);  // WAVE's 8 bits
    for (NSError *e; left > 0;) {
      UInt32 n = (UInt32)MIN(left, 4096);
      if ((e = [self _apxWrite:none.bytes frames:n as:a])) return e;
      left -= n;
    }
  }
  return [self _apxWrite:(const uint8_t *)bytes + (size_t)early * _frame frames:frames - (UInt32)early as:a];
}
- (NSError *)_apxWrite:(const void *)bytes frames:(UInt32)frames as:(const AudioStreamBasicDescription *)a {
  AudioBufferList list = {1, {{a->mChannelsPerFrame, frames * a->mBytesPerFrame, (void *)bytes}}};
  if (ExtAudioFileWrite(_sound, frames, &list)) return ApxMediaError(AVErrorUnknown, @"Cannot Save", @"The file could not be written.");
  _heard += frames;
  return nil;
}
- (int64_t)_apxLength { return _file ? _file.length : _heard * _frame; }
- (int64_t)_apxTables { return [_file tables:_metadata]; }
// Its times begin with the session.
- (NSError *)_apxWriteTexts {
  AVAssetWriterInput *input = _inputs.firstObject;
  NSMutableArray *all = [NSMutableArray array];
  CMTimeRange session = CMTimeRangeFromTimeToTime(_from, CMTIME_IS_NUMERIC(_until) ? _until : kCMTimePositiveInfinity);
  for (AVCaption *c in input._apxTexts) {
    CMTimeRange r = CMTimeRangeGetIntersection(session, c.timeRange);
    if (CMTIMERANGE_IS_EMPTY(r) || !CMTIMERANGE_IS_VALID(r)) continue;
    AVMutableCaption *own = [c mutableCopy];
    own.timeRange = CMTimeRangeMake(CMTimeSubtract(r.start, _from), r.duration);
    [all addObject:own];
  }
  [all sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(AVCaption *a, AVCaption *b) { return (NSComparisonResult)CMTimeCompare(a.timeRange.start, b.timeRange.start); }];
  NSData *d = [ApxTTML(all, input.outputSettings, input.extendedLanguageTag ?: input.languageCode) dataUsingEncoding:NSUTF8StringEncoding];
  return [d writeToURL:_outputURL options:NSDataWritingAtomic error:NULL] ? nil : ApxMediaError(AVErrorUnknown, @"Cannot Save", @"The file could not be written.");
}
- (BOOL)finishWriting {
  if (self.status == AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter finishWriting] Cannot call method when status is 0"];
  for (AVAssetWriterInput *i in _inputs)
    if (self._apxWrites) [i markAsFinished];
  [_lock lock];
  if (self._apxWrites) {
    NSError *e = nil;
    if (!self._apxBegun) {
      e = ApxMediaError(AVErrorUnknown, @"Cannot Save", @"There was no session.");
    } else if (isText(_outputFileType)) {
      e = [self _apxWriteTexts];
    } else if (_file) {
      e = [_file closeFrom:_from to:_until scale:_movieTimeScale metadata:_metadata first:_shouldOptimizeForNetworkUse];
    } else if (_sound) {
      OSStatus wrong = CMTIME_IS_VALID(_until) ? ApxExtAudioFileCut(_sound, llround(MAX(0, CMTimeGetSeconds(CMTimeSubtract(_until, _from))) * _rate)) : 0;
      wrong = ExtAudioFileDispose(_sound) ?: wrong;
      if (wrong) [NSFileManager.defaultManager removeItemAtURL:_outputURL error:NULL];
      if (wrong) e = ApxMediaError(AVErrorUnknown, @"Cannot Save", @"The file could not be written.");
      _sound = NULL;
    } else {
      e = ApxMediaError(AVErrorUnknown, @"Cannot Save", @"There was no sound to write.");
    }
    if (e) [self _apxFail:e];
    else [self _apxTurn:AVAssetWriterStatusCompleted error:nil];
  }
  BOOL done = self.status == AVAssetWriterStatusCompleted;
  [_lock unlock];
  return done;
}
- (void)finishWritingWithCompletionHandler:(void (^)(void))handler {
  if (self.status == AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter finishWritingWithCompletionHandler:] Cannot call method when status is 0"];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    [self finishWriting];
    if (handler) handler();
  });
}
- (void)cancelWriting {
  if (self.status == AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter cancelWriting] Cannot call method when status is 0"];
  [_lock lock];
  if (self._apxWrites) {
    [self _apxDrop];
    [self _apxTurn:AVAssetWriterStatusCancelled error:nil];
  }
  [_lock unlock];
}

// ---- Segments, for a delegate ----
// Its methods are called while the writer has its lock, on the thread that appended what completed the segment.
- (void)_apxCheckSegments {
  NSString *wrong = nil;
  BOOL often = CMTIME_IS_NUMERIC(_preferredOutputSegmentInterval) && CMTimeGetSeconds(_preferredOutputSegmentInterval) > 0;
  if (!_delegate) wrong = @"a writer without a file needs a delegate";
  else if (!_outputFileTypeProfile && ![_outputFileType isEqual:AVFileTypeQuickTimeMovie]) wrong = @"outputFileTypeProfile is not set";
  else if (often && !CMTIME_IS_NUMERIC(_initialSegmentStartTime)) wrong = @"initialSegmentStartTime is not numeric";
  if (wrong) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriter startWriting] %@", wrong];
  if (often || CMTIME_IS_INDEFINITE(_preferredOutputSegmentInterval)) return;
  _preferredOutputSegmentInterval = CMTimeMake(6, 1);  // UNDOCUMENTED: what it chooses. Six seconds are what is advised for streams
  if (!CMTIME_IS_NUMERIC(_initialSegmentStartTime)) _initialSegmentStartTime = kCMTimeZero;
}
- (void)_apxGive:(NSData *)piece reports:(NSArray *)tracks {
  id<AVAssetWriterDelegate> d = _delegate;
  AVAssetSegmentType type = tracks ? AVAssetSegmentTypeSeparable : AVAssetSegmentTypeInitialization;
  if ([d respondsToSelector:@selector(assetWriter:didOutputSegmentData:segmentType:segmentReport:)])
    [d assetWriter:self didOutputSegmentData:piece segmentType:type segmentReport:tracks ? [[AVAssetSegmentReport alloc] _initApx:type tracks:tracks] : nil];
  else if ([d respondsToSelector:@selector(assetWriter:didOutputSegmentData:segmentType:)]) [d assetWriter:self didOutputSegmentData:piece segmentType:type];
}
- (BOOL)_apxWantsKey:(CMTime)time { return [_file wantsKeyAt:time]; }
- (NSError *)_apxLess { return _file && _file->_pieced ? [_file cutIfDue] : nil; }
- (void)flushSegment {
  if (!CMTIME_IS_INDEFINITE(_preferredOutputSegmentInterval)) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter flushSegment] is only for a writer whose preferredOutputSegmentInterval is indefinite"];
  if (self.status == AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter flushSegment] Cannot call method when status is 0"];
  [self _apxAppend:^BOOL(NSError **error) {
    *error = [self->_file cut];
    return !*error;
  }];
}
- (void)_apxLate:(SEL)what {
  if (self.status != AVAssetWriterStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetWriter %@] cannot be called after writing has started", NSStringFromSelector(what)];
}
#define EARLY(type, name, ivar) - (void)set##name:(type)v { [self _apxLate:_cmd]; ivar = v; }
EARLY(CMTime, MovieFragmentInterval, _movieFragmentInterval)
EARLY(CMTime, InitialMovieFragmentInterval, _initialMovieFragmentInterval)
EARLY(NSInteger, InitialMovieFragmentSequenceNumber, _initialMovieFragmentSequenceNumber)
EARLY(BOOL, ProducesCombinableFragments, _producesCombinableFragments)
EARLY(CMTime, PreferredOutputSegmentInterval, _preferredOutputSegmentInterval)
EARLY(CMTime, InitialSegmentStartTime, _initialSegmentStartTime)
@end

// ---- Settings to begin with ----
#define P(name) AVOutputSettingsPreset const name = @ #name;
P(AVOutputSettingsPreset640x480) P(AVOutputSettingsPreset960x540) P(AVOutputSettingsPreset1280x720) P(AVOutputSettingsPreset1920x1080) P(AVOutputSettingsPreset3840x2160)
P(AVOutputSettingsPresetHEVC1920x1080) P(AVOutputSettingsPresetHEVC3840x2160)
@implementation AVOutputSettingsAssistant {
  CGSize _size;
  BOOL _hevc;
}
+ (NSArray *)availableOutputSettingsPresets {
  return @[ AVOutputSettingsPreset640x480, AVOutputSettingsPreset960x540, AVOutputSettingsPreset1280x720, AVOutputSettingsPreset1920x1080, AVOutputSettingsPreset3840x2160,
            AVOutputSettingsPresetHEVC1920x1080, AVOutputSettingsPresetHEVC3840x2160 ];
}
+ (instancetype)outputSettingsAssistantWithPreset:(AVOutputSettingsPreset)preset {
  if (![self.availableOutputSettingsPresets containsObject:preset ?: @""]) return nil;
  AVOutputSettingsAssistant *a = [[self alloc] _initApx];
  int w = 0, h = 0;
  NSString *size = [preset substringFromIndex:[preset rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location];
  sscanf(size.UTF8String, "%dx%d", &w, &h);
  a->_size = CGSizeMake(w, h);
  a->_hevc = [preset containsString:@"HEVC"];
  return a;
}
- (instancetype)_initApx __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _sourceVideoAverageFrameDuration = _sourceVideoMinFrameDuration = CMTimeMake(1, 30);
  return self;
}
- (AVFileType)outputFileType { return AVFileTypeQuickTimeMovie; }
- (NSDictionary *)audioSettings {
  const AudioStreamBasicDescription *a = _sourceAudioFormat ? CMAudioFormatDescriptionGetStreamBasicDescription(_sourceAudioFormat) : NULL;
  return @{AVFormatIDKey : @(kAudioFormatMPEG4AAC), AVSampleRateKey : @(a && a->mSampleRate <= 48000 && a->mSampleRate >= 8000 ? a->mSampleRate : 44100),
           AVNumberOfChannelsKey : @(a ? MAX(1, MIN(2, a->mChannelsPerFrame)) : 2), AVEncoderBitRateKey : @128000};
}
- (NSDictionary *)videoSettings {  // no larger than the source, and in its shape
  CGSize size = _size;
  if (_sourceVideoFormat) {
    CMVideoDimensions own = CMVideoFormatDescriptionGetDimensions(_sourceVideoFormat);
    BOOL tall = own.height > own.width;
    CGSize box = tall ? CGSizeMake(size.height, size.width) : size;
    double k = own.width > 0 && own.height > 0 ? MIN(1, MIN(box.width / own.width, box.height / own.height)) : 1;
    if (own.width > 0 && own.height > 0) size = CGSizeMake(MAX(2, 2 * round(own.width * k / 2)), MAX(2, 2 * round(own.height * k / 2)));
  }
  double rate = CMTimeGetSeconds(_sourceVideoAverageFrameDuration);
  rate = rate > 0 && isfinite(rate) ? 1 / rate : 30;
  return @{AVVideoCodecKey : _hevc ? AVVideoCodecTypeHEVC : AVVideoCodecTypeH264, AVVideoWidthKey : @(size.width), AVVideoHeightKey : @(size.height),
           AVVideoCompressionPropertiesKey : @{AVVideoAverageBitRateKey : @(round(size.width * size.height * rate * 0.2)), AVVideoExpectedSourceFrameRateKey : @(round(rate))}};
}
@end
