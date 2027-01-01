// The samples of a film for the app itself: as they are in the file, or decoded by the plugin "video". Edit lists are applied: what lies before the
// film's beginning, as the first samples of AAC do, is left out.
#import "SoundReader.h"
#import "AudioFile_Private.h"

@interface AVAssetReader ()
- (CMSampleBufferRef)_apxCopyNextOf:(AVAssetReaderOutput *)output;
- (void)_apxReset:(AVAssetReaderOutput *)output to:(NSArray<NSValue *> *)ranges;
- (void)_apxFinal:(AVAssetReaderOutput *)output;
@end

// ---- Outputs ----
@implementation AVAssetReaderOutput {
 @package
  __weak AVAssetReader *_reader;
  NSMutableArray<NSValue *> *_ranges;  // that come after the present one
  BOOL _adapted;                       // groups of metadata are read from it, and no samples
  BOOL _dry, _final;                   // nothing more to read of the ranges so far; there will be no others
}
- (instancetype)init {
  if ((self = [super init])) _alwaysCopiesSampleData = YES;
  return self;
}
- (AVMediaType)mediaType { return AVMediaTypeVideo; }
- (void)setSupportsRandomAccess:(BOOL)supports {
  AVAssetReader *r = _reader;
  if (r && r.status != AVAssetReaderStatusUnknown)
    [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetReaderOutput setSupportsRandomAccess:] cannot be called after reading has started"];
  _supportsRandomAccess = supports;
}
- (void)resetForReadingTimeRanges:(NSArray<NSValue *> *)ranges { [_reader _apxReset:self to:ranges]; }
- (void)markConfigurationAsFinal { [_reader _apxFinal:self]; }
- (void)_apxRewind {}
- (NSError *)_apxStart:(CMTimeRange)range { return nil; }
- (CMSampleBufferRef)_apxCopyNext:(NSError **)error { return NULL; }
- (void)_apxCancel {}
- (CMSampleBufferRef)copyNextSampleBuffer {
  if (_adapted) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetReaderOutput copyNextSampleBuffer] cannot be called when there is an adaptor for this output"];
  return [_reader _apxCopyNextOf:self];
}
@end
@implementation AVAssetReaderTrackOutput (ApxAdaptor)
- (BOOL)_apxAdapt {
  AVAssetReader *r = _reader;
  if (_adapted || (r && r.status != AVAssetReaderStatusUnknown)) return NO;
  return _adapted = YES;
}
- (CMSampleBufferRef)_apxCopyForAdaptor { return [_reader _apxCopyNextOf:self]; }
@end

static const double GAP_SECONDS = 0.02;
enum { MOST_FRAMES = 1 << 16 };  // of one buffer: what a film says of its rate is no reason to take all the memory
@implementation AVAssetReaderTrackOutput {
  CMTimeRange _range;
  double _from, _until;
  NSLock *_lock;  // guards the next three: `cancelReading` may come while `startReading` makes them
  ApxTrackSamples *_file;
  ApxFilm *_film;
  ApxTrackFilm *_parts;  // of a composition's track instead, whose next picture is asked for by its time
  double _place;
  BOOL _cancelled;
  ApxSoundReader *_sound;
  uint32_t _next;
  // Of sound: what comes out, and where the resampling is.
  AudioStreamBasicDescription _wanted;
  CMFormatDescriptionRef _format;
  NSData *_rest;       // a packet of which not all went out
  double _position;    // of the next frame that goes out, in frames of the source from the beginning of the present packet
  float _before[8];    // the source's last frame
  int64_t _given;      // frames
  int64_t _decoded;    // when the last one was, once _decodes
  BOOL _decodes;
  double _begins;
  double _goesOn;      // when the next packet begins, if nothing is missing between them
}
+ (instancetype)assetReaderTrackOutputWithTrack:(AVAssetTrack *)track outputSettings:(NSDictionary *)settings { return [[self alloc] initWithTrack:track outputSettings:settings]; }
- (instancetype)initWithTrack:(AVAssetTrack *)track outputSettings:(NSDictionary *)settings {
  if (settings && [track.mediaType isEqual:AVMediaTypeAudio] && settings[AVFormatIDKey] && [settings[AVFormatIDKey] unsignedIntValue] != kAudioFormatLinearPCM)
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderTrackOutput initWithTrack:outputSettings:] AVAssetReaderTrackOutput can only decompress audio to linear PCM"];
  if ((self = [super init])) {
    _track = track;
    _lock = [NSLock new];
    _outputSettings = [settings copy];
    _audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
  }
  return self;
}
- (void)dealloc {
  if (_format) CFRelease(_format);
}
- (AVMediaType)mediaType { return _track.mediaType; }
- (void)_apxCancel {
  [_lock lock];
  _cancelled = YES;
  [_file cancel];
  [_film cancel];
  [_parts cancel];
  [_lock unlock];
}
static CMSampleBufferRef ApxPictureSample(ApxFilmPicture *p, NSDictionary *settings, NSError **error) {
  CVPixelBufferRef picture = [p copyBuffer:settings];
  CMVideoFormatDescriptionRef format = NULL;
  CMSampleBufferRef out = NULL;
  CMSampleTimingInfo time = {.duration = p->_length, .presentationTimeStamp = p->_time, .decodeTimeStamp = kCMTimeInvalid};
  if (picture && !CMVideoFormatDescriptionCreateForImageBuffer(NULL, picture, &format)) CMSampleBufferCreateReadyWithImageBuffer(NULL, picture, format, &time, &out);
  if (format) CFRelease(format);
  CVPixelBufferRelease(picture);
  if (!out) *error = ApxUndecodable();
  return out;
}
- (void)_apxFilm:(ApxFilm *)film file:(ApxTrackSamples *)file {
  [_lock lock];
  _film = film;
  _file = file;
  if (_cancelled) {
    [file cancel];
    [film cancel];
  }
  [_lock unlock];
}
- (void)_apxRewind {
  _parts = nil;
  if (_format) CFRelease(_format);
  _format = NULL;
  _sound = nil;
  _rest = nil;
  _given = 0;
  _decodes = NO;
}
- (NSError *)_apxStart:(CMTimeRange)range {
  AVAsset *asset = _reader.asset;
  _from = MAX(0, CMTimeGetSeconds(range.start));
  _until = CMTIME_IS_NUMERIC(range.duration) ? CMTimeGetSeconds(CMTimeRangeGetEnd(range)) : INFINITY;
  BOOL seen = [_track.mediaType isEqual:AVMediaTypeVideo], heard = [_track.mediaType isEqual:AVMediaTypeAudio];
  if (_outputSettings && seen && _track._apxComposed) {
    ApxTrackFilm *film = [[ApxTrackFilm alloc] initWithAsset:asset track:_track];
    [_lock lock];
    _parts = film;
    if (_cancelled) [film cancel];
    [_lock unlock];
    _place = _from;
    return nil;
  }
  if (_outputSettings && seen) {
    [self _apxFilm:[[ApxFilm alloc] initWithAsset:asset track:_track] file:nil];
    if (!_film) return ApxNoDecoder();
    ApxTrackSamples *file = _film.samples;
    if (!file) return _film.empty ? nil : _film.error;
    [self _apxFilm:_film file:file];
    _until = MIN(_until, _file->_ends);
    _next = [_file rankAt:_from];
    return nil;
  }
  [self _apxFilm:nil file:[[ApxTrackSamples alloc] initWithAsset:asset track:_track]];
  if (_file && ![_file open] && _file->_empty) return nil;
  if (![_file open]) return _file ? _file->_error : ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"The media has no samples to read.");
  if (_outputSettings && heard) {
    if (_file->_t->channels > 8) return ApxUndecodable();
    _until = MIN(_until, _file->_t->seconds > _file->_t->start ? _file->_t->seconds : INFINITY);  // which counts what is left empty before it
    _from = MAX(_from, _file->_t->start);
    _sound = [[ApxSoundReader alloc] initWithSamples:_file from:_from];
    return _sound->_error;
  }
  _until = MIN(_until, _file->_ends);
  _next = _file->_samples->shown[[_file rankAt:_from]];
  // UNDOCUMENTED: that the samples begin with the one that the first picture needs.
  while (_next && !_file->_samples->sample[_next].key) _next--;
  return nil;
}
- (CMSampleBufferRef)_apxCopyNext:(NSError **)error {
  if (_parts) return [self _apxCopyPart:error];
  if (!_file || !_file->_samples) return NULL;  // a track without samples
  return _sound ? [self _apxCopySound:error] : _film ? [self _apxCopyPicture:error] : [self _apxCopySample:error];
}
// Of several parts of an edit list, a sample may be there only for others to be decoded. Its own time is one before the film, which is for ApxFilm to know it by.
- (BOOL)_apxUnseen:(uint32_t)number { return _file->_samples->edited && ApxSampleShown(_file->_samples->sample + number) < _file->_t->from; }
// When a sample of such a film is decoded, in a timescale FINE times finer: each a little later than the one before. The unseen ones go between two others.
enum { FINE = 1024 };
static int64_t natural(ApxTrackSamples *file, uint32_t number) {
  const int64_t most = (int64_t)1 << 50;
  return MAX(-most, MIN(most, [file timeOf:number].value - file->_samples->sample[number].shift)) * FINE;
}
- (CMTime)_apxDecodedAt:(uint32_t)number {
  const ApxSamples *s = _file->_samples;
  if (!_decodes) {
    uint32_t seen = number;
    while (seen < s->count - 1 && [self _apxUnseen:seen]) seen++;
    _decoded = natural(_file, seen) - (seen - number) - 1;
    _decodes = YES;
  }
  int64_t own = [self _apxUnseen:number] ? INT64_MIN : natural(_file, number);
  _decoded = MAX(_decoded + 1, own);
  int32_t scale = [_file timeOf:number].timescale;
  return scale <= INT32_MAX / FINE ? CMTimeMake(_decoded, scale * FINE) : CMTimeMake(_decoded / FINE, scale);
}
static CMSampleBufferRef sampleOf(const void *bytes, size_t length, CMFormatDescriptionRef format, CMItemCount count, CMSampleTimingInfo time, size_t each) {
  CMBlockBufferRef block = NULL;
  CMSampleBufferRef out = NULL;
  // One without bytes is a sample as well: the picture before it stays.
  if (length ? CMBlockBufferCreateWithMemoryBlock(NULL, NULL, length, NULL, NULL, 0, length, kCMBlockBufferAssureMemoryNowFlag, &block) : CMBlockBufferCreateEmpty(NULL, 0, 0, &block)) return NULL;
  if (!length || !CMBlockBufferReplaceDataBytes(bytes, block, 0, length)) CMSampleBufferCreateReady(NULL, block, format, count, 1, &time, 1, &each, &out);
  CFRelease(block);
  return out;
}
- (CMSampleBufferRef)_apxCopySample:(NSError **)error {  // as it is in the file
  const ApxSamples *s = _file->_samples;
  while (_next < s->count) {
    uint32_t number = _next++;
    const ApxSample *one = s->sample + number;
    CMTime shown = [_file timeOf:number];
    double at = CMTimeGetSeconds(shown);
    if (at >= _until) {  // later ones may be shown earlier, and need it
      BOOL last = YES;
      for (uint32_t i = _next; s->reorder && i < s->count && i <= number + 16; i++) last &= [self _apxUnseen:i] || CMTimeGetSeconds([_file timeOf:i]) >= _until;
      if (last) return NULL;
    }
    NSData *bytes = [_file bytesOf:number];
    if (!bytes) {
      *error = _file->_error;
      return NULL;
    }
    CMSampleTimingInfo time = {.duration = CMTimeMake(one->length / one->count, shown.timescale), .presentationTimeStamp = shown,
                               .decodeTimeStamp = s->reorder ? CMTimeMake(shown.value - one->shift, shown.timescale) : kCMTimeInvalid};
    // The first packet of a sound may begin before its part does, and is heard from there on.
    BOOL film = [_track.mediaType isEqual:AVMediaTypeVideo], unseen = film && [self _apxUnseen:number];
    if (s->edited && film) time.decodeTimeStamp = [self _apxDecodedAt:number];
    if (unseen) time.presentationTimeStamp = time.decodeTimeStamp;
    CMSampleBufferRef b = sampleOf(bytes.bytes, bytes.length, [_file formatOf:number], one->count, time, bytes.length / one->count);
    if (!b) *error = ApxUndecodable();
    if (b && !one->key) {
      NSMutableDictionary *about = ((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, true)).firstObject;
      about[(__bridge id)kCMSampleAttachmentKey_NotSync] = @YES;
      about[(__bridge id)kCMSampleAttachmentKey_DependsOnOthers] = @YES;
    }
    if (b && (unseen || ([_file isKindOfClass:ApxComposedSamples.class] && [(ApxComposedSamples *)_file hides:number])))
      ((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, true)).firstObject[(__bridge id)kCMSampleAttachmentKey_DoNotDisplay] = @YES;
    return b;
  }
  return NULL;
}
- (CMSampleBufferRef)_apxCopyPart:(NSError **)error {  // where nothing is seen, nothing comes
  while (_place < _until) {
    double from, until;
    ApxFilmPicture *p = [_parts pictureAt:_place from:&from until:&until];
    if (_parts->_error) {
      *error = _parts->_error;
      return NULL;
    }
    _place = until + 2e-6;  // which was a little less than when the next one comes
    if (p) return ApxPictureSample(p, _outputSettings, error);
  }
  return NULL;
}
- (CMSampleBufferRef)_apxCopyPicture:(NSError **)error {
  while (_next < _file->_samples->count) {
    uint32_t rank = _next++;
    CMTime shown = [_file timeOf:_file->_samples->shown[rank]];
    if (CMTimeGetSeconds(shown) >= _until) return NULL;
    ApxFilmPicture *p = [_film pictureOfRank:rank early:nil];
    if (!p) {
      *error = _film.error ?: ApxUndecodable();
      return NULL;
    }
    if (p->_rank != rank && _film.unread) {
      *error = _film.error;
      return NULL;
    }
    if (p->_rank != rank) continue;  // this one could not be decoded
    return ApxPictureSample(p, _outputSettings, error);
  }
  return NULL;
}

- (void)_apxDescribe:(int)channels rate:(double)rate {
  NSDictionary *s = _outputSettings;
  double wantedRate = [s[AVSampleRateKey] doubleValue];
  int wantedChannels = [s[AVNumberOfChannelsKey] intValue], bits = [s[AVLinearPCMBitDepthKey] intValue];
  BOOL real = [s[AVLinearPCMIsFloatKey] boolValue], big = [s[AVLinearPCMIsBigEndianKey] boolValue], apart = [s[AVLinearPCMIsNonInterleaved] boolValue];
  // UNDOCUMENTED: what comes when the settings leave it open. Here the sound's own rate and channels, and 16 bits.
  if (!(bits == 32 || (real ? bits == 64 : bits == 8 || bits == 16 || bits == 24))) bits = real ? 32 : 16;
  AudioStreamBasicDescription a = {.mSampleRate = wantedRate >= 1000 && wantedRate <= 768000 ? wantedRate : rate, .mFormatID = kAudioFormatLinearPCM,
                                   .mChannelsPerFrame = (UInt32)(wantedChannels > 0 && wantedChannels <= 8 ? wantedChannels : channels), .mBitsPerChannel = (UInt32)bits, .mFramesPerPacket = 1};
  a.mFormatFlags = kAudioFormatFlagIsPacked | (real ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) | (big ? kAudioFormatFlagIsBigEndian : 0) |
                   (apart ? kAudioFormatFlagIsNonInterleaved : 0);
  a.mBytesPerFrame = a.mBytesPerPacket = (UInt32)bits / 8 * (apart ? 1 : a.mChannelsPerFrame);
  _wanted = a;
  CMAudioFormatDescriptionCreate(NULL, &a, 0, NULL, 0, NULL, NULL, &_format);
}
// UNDOCUMENTED: how channels are mixed. Here one is the mean of all, and others that the sound has not are its first ones again.
static float channelOf(const float *frame, int channels, int wanted, int c) {
  if (wanted != 1) return frame[c % channels];
  float sum = 0;
  for (int i = 0; i < channels; i++) sum += frame[i];
  return sum / (float)channels;
}
- (CMSampleBufferRef)_apxCopySound:(NSError **)error {
  for (;;) @autoreleasepool {
    NSData *some = _rest ?: [_sound next];
    _rest = nil;
    if (!some) {
      *error = _sound->_error;
      return NULL;
    }
    int channels = _sound->_channels;
    int64_t frames = (int64_t)(some.length / sizeof(float)) / channels;
    if (channels > 8 || channels < 1 || !(_sound->_rate > 0) || !frames) continue;
    const float *in = some.bytes;
    double start = _sound->_time * _sound->_rate;  // in frames of the source, as all that follows
    if (!_format) {
      [self _apxDescribe:channels rate:_sound->_rate];
      _position = MAX(0, rint(_from * _sound->_rate - start));
      _begins = MAX(_from, _sound->_time);
      memcpy(_before, in, (size_t)channels * sizeof(float));
      if (_position >= frames) {  // it is only there for the ones behind it
        CFRelease(_format);
        _format = NULL;
        continue;
      }
    }
    // A pause in the track, or packets that could not be decoded: what follows has its own time. Times that are only rounded are no pause.
    double lasts = (double)frames / _sound->_rate, next = _begins + (double)_given / _wanted.mSampleRate;
    if (_given && _sound->_time - _goesOn > MAX(0.002, MIN(GAP_SECONDS, lasts / 2)) && _sound->_time > next) {
      _begins = _sound->_time;
      _given = 0;
      _position = 0;
      memcpy(_before, in, (size_t)channels * sizeof(float));
    }
    _goesOn = _sound->_time + lasts;
    int wanted = (int)_wanted.mChannelsPerFrame;
    double step = _sound->_rate / _wanted.mSampleRate;
    int64_t most = isfinite(_until) ? llround((_until - _begins) * _wanted.mSampleRate) - _given : INT64_MAX, count = 0;
    if (most <= 0) return NULL;
    // Between two frames a straight line; the last one of a packet waits for the first one of the next.
    BOOL same = fabs(step - 1) < 1e-9;
    double end = same ? (double)frames : (double)frames - 1;
    if (_position < end) count = MIN(most, (int64_t)ceil((end - _position) / step - 1e-9));
    BOOL more = count > MOST_FRAMES;
    count = MIN(count, MOST_FRAMES);
    size_t bytes = ApxPCMBytes(&_wanted);
    BOOL apart = (_wanted.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    NSMutableData *out = [NSMutableData dataWithLength:(NSUInteger)MAX(0, count) * (NSUInteger)wanted * bytes];
    uint8_t *to = out.mutableBytes;
    for (int64_t i = 0; i < count; i++) {
      double p = _position + (double)i * step;
      int64_t whole = (int64_t)floor(p);
      const float *a = whole < 0 ? _before : in + MIN(whole, frames - 1) * channels, *b = in + MIN(MAX(whole + 1, 0), frames - 1) * channels;
      float part = (float)(p - (double)whole);
      for (int c = 0; c < wanted; c++) {
        float x = channelOf(a, channels, wanted, c), y = same ? x : channelOf(b, channels, wanted, c);
        ApxPCMStore(to + (size_t)(apart ? c * count + i : i * wanted + c) * bytes, &_wanted, x + (y - x) * part);
      }
    }
    _position += (double)MAX(0, count) * step;
    if (more) {
      _rest = some;
    } else {
      _position -= (double)frames;
      memcpy(_before, in + (frames - 1) * channels, (size_t)channels * sizeof(float));
    }
    if (count <= 0) continue;
    int32_t scale = (int32_t)_wanted.mSampleRate;
    CMSampleTimingInfo time = {.duration = CMTimeMake(1, scale), .presentationTimeStamp = CMTimeMake(llround(_begins * scale) + _given, scale), .decodeTimeStamp = kCMTimeInvalid};
    _given += count;
    CMSampleBufferRef b = sampleOf(out.bytes, out.length, _format, count, time, (size_t)wanted * bytes);
    if (!b) *error = ApxUndecodable();
    return b;
  }
}
@end

// ---- Audio mix and mixed audio reader output ----
@interface ApxMixRamp : NSObject { @package float start, end; CMTimeRange range; }
@end
@implementation ApxMixRamp
@end

@implementation AVAudioMixInputParameters {
 @package
  CMPersistentTrackID _trackID;
  NSString *_audioTimePitchAlgorithm;
  NSMutableArray<ApxMixRamp *> *_ramps;
}
- (instancetype)init {
  if ((self = [super init])) _ramps = [NSMutableArray array];
  return self;
}
- (CMPersistentTrackID)trackID { return _trackID; }
- (NSString *)audioTimePitchAlgorithm { return _audioTimePitchAlgorithm; }
- (id)copyWithZone:(NSZone *)zone {
  AVAudioMixInputParameters *c = [AVAudioMixInputParameters new];
  c->_trackID = _trackID;
  c->_audioTimePitchAlgorithm = [_audioTimePitchAlgorithm copy];
  c->_ramps = [_ramps mutableCopy];
  return c;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
  AVMutableAudioMixInputParameters *c = [AVMutableAudioMixInputParameters new];
  c->_trackID = _trackID;
  c->_audioTimePitchAlgorithm = [_audioTimePitchAlgorithm copy];
  c->_ramps = [_ramps mutableCopy];
  return c;
}
- (BOOL)getVolumeRampForTime:(CMTime)time startVolume:(float *)startVolume endVolume:(float *)endVolume timeRange:(CMTimeRange *)timeRange {
  ApxMixRamp *hit = nil;
  for (ApxMixRamp *r in _ramps) {
    if (CMTimeCompare(time, r->range.start) < 0) break;
    hit = r;
  }
  if (!hit) return NO;
  if (startVolume) *startVolume = hit->start;
  if (endVolume) *endVolume = hit->end;
  if (timeRange) *timeRange = hit->range;
  return YES;
}
- (float)_apxVolumeAt:(double)seconds {
  ApxMixRamp *hit = nil;
  for (ApxMixRamp *r in _ramps) {
    if (seconds < CMTimeGetSeconds(r->range.start)) break;
    hit = r;
  }
  if (!hit) return 1.0f;
  double dur = CMTimeGetSeconds(hit->range.duration);
  if (!(dur > 0) || !isfinite(dur)) return hit->start;
  double t = (seconds - CMTimeGetSeconds(hit->range.start)) / dur;
  if (t <= 0) return hit->start;
  if (t >= 1) return hit->end;
  return hit->start + (hit->end - hit->start) * (float)t;
}
@end

@implementation AVMutableAudioMixInputParameters
+ (instancetype)audioMixInputParameters { return [self new]; }
+ (instancetype)audioMixInputParametersWithTrack:(AVAssetTrack *)track {
  AVMutableAudioMixInputParameters *p = [self new];
  p.trackID = track.trackID;
  return p;
}
- (void)setTrackID:(CMPersistentTrackID)trackID { _trackID = trackID; }
- (void)setAudioTimePitchAlgorithm:(NSString *)algorithm { _audioTimePitchAlgorithm = [algorithm copy]; }
- (void)_apxAddRamp:(ApxMixRamp *)ramp {
  // Of two that begin at the same time the later one counts. UNDOCUMENTED
  [_ramps filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(ApxMixRamp *r, NSDictionary *bindings) { return CMTimeCompare(r->range.start, ramp->range.start) != 0; }]];
  [_ramps addObject:ramp];
  [_ramps sortUsingComparator:^NSComparisonResult(ApxMixRamp *a, ApxMixRamp *b) {
    int32_t c = CMTimeCompare(a->range.start, b->range.start);
    return c < 0 ? NSOrderedAscending : c > 0 ? NSOrderedDescending : NSOrderedSame;
  }];
}
- (void)setVolumeRampFromStartVolume:(float)startVolume toEndVolume:(float)endVolume timeRange:(CMTimeRange)timeRange {
  ApxMixRamp *r = [ApxMixRamp new];
  r->start = startVolume; r->end = endVolume; r->range = timeRange;
  [self _apxAddRamp:r];
}
- (void)setVolume:(float)volume atTime:(CMTime)time {
  ApxMixRamp *r = [ApxMixRamp new];
  r->start = volume; r->end = volume; r->range = CMTimeRangeMake(time, kCMTimePositiveInfinity);
  [self _apxAddRamp:r];
}
@end

@implementation AVAudioMix {
 @package
  NSArray<AVAudioMixInputParameters *> *_inputParameters;
}
- (instancetype)init {
  if ((self = [super init])) _inputParameters = @[];
  return self;
}
- (NSArray<AVAudioMixInputParameters *> *)inputParameters { return _inputParameters; }
- (id)copyWithZone:(NSZone *)zone {
  AVAudioMix *c = [AVAudioMix new];
  c->_inputParameters = [[NSArray alloc] initWithArray:_inputParameters copyItems:YES];
  return c;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
  AVMutableAudioMix *c = [AVMutableAudioMix new];
  c->_inputParameters = [[NSArray alloc] initWithArray:_inputParameters copyItems:YES];
  return c;
}
@end

@implementation AVMutableAudioMix
+ (instancetype)audioMix { return [self new]; }
- (void)setInputParameters:(NSArray<AVAudioMixInputParameters *> *)inputParameters {
  _inputParameters = inputParameters ? [[NSArray alloc] initWithArray:inputParameters copyItems:YES] : @[];
}
@end

static AudioStreamBasicDescription pcmSettingsFor(NSDictionary *s, int channels, double rate) {
  double wantedRate = [s[AVSampleRateKey] doubleValue];
  int wantedChannels = [s[AVNumberOfChannelsKey] intValue], bits = [s[AVLinearPCMBitDepthKey] intValue];
  BOOL real = [s[AVLinearPCMIsFloatKey] boolValue], big = [s[AVLinearPCMIsBigEndianKey] boolValue], apart = [s[AVLinearPCMIsNonInterleaved] boolValue];
  if (!(bits == 32 || (real ? bits == 64 : bits == 8 || bits == 16 || bits == 24))) bits = real ? 32 : 16;
  AudioStreamBasicDescription a = {.mSampleRate = wantedRate >= 1000 && wantedRate <= 768000 ? wantedRate : rate, .mFormatID = kAudioFormatLinearPCM,
                                   .mChannelsPerFrame = (UInt32)(wantedChannels > 0 && wantedChannels <= 8 ? wantedChannels : channels), .mBitsPerChannel = (UInt32)bits, .mFramesPerPacket = 1};
  a.mFormatFlags = kAudioFormatFlagIsPacked | (real ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) | (big ? kAudioFormatFlagIsBigEndian : 0) |
                   (apart ? kAudioFormatFlagIsNonInterleaved : 0);
  a.mBytesPerFrame = a.mBytesPerPacket = (UInt32)bits / 8 * (apart ? 1 : a.mChannelsPerFrame);
  return a;
}

@implementation AVAssetReaderAudioMixOutput {
  NSLock *_lock;
  NSMutableArray<ApxTrackSamples *> *_files;
  NSMutableArray<ApxSoundLine *> *_lines;
  NSMutableArray *_params;  // AVAudioMixInputParameters or NSNull per line
  BOOL _cancelled;
  AudioStreamBasicDescription _wanted, _mixFormat;
  CMFormatDescriptionRef _format;
  double _from, _until;
  int64_t _given;
}
+ (instancetype)assetReaderAudioMixOutputWithAudioTracks:(NSArray<AVAssetTrack *> *)tracks audioSettings:(NSDictionary *)settings {
  return [[self alloc] initWithAudioTracks:tracks audioSettings:settings];
}
- (instancetype)initWithAudioTracks:(NSArray<AVAssetTrack *> *)tracks audioSettings:(NSDictionary *)settings {
  if (!tracks.count) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderAudioMixOutput initWithAudioTracks:audioSettings:] audioTracks cannot be empty"];
  for (AVAssetTrack *t in tracks) {
    if (![t.mediaType isEqual:AVMediaTypeAudio])
      [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderAudioMixOutput initWithAudioTracks:audioSettings:] all tracks must have media type AVMediaTypeAudio"];
  }
  if (settings && settings[AVFormatIDKey] && [settings[AVFormatIDKey] unsignedIntValue] != kAudioFormatLinearPCM)
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderAudioMixOutput initWithAudioTracks:audioSettings:] AVAssetReaderAudioMixOutput can only decompress audio to linear PCM"];
  if ((self = [super init])) {
    _audioTracks = [tracks copy];
    _audioSettings = [settings copy];
    _audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
    _lock = [NSLock new];
  }
  return self;
}
- (void)dealloc {
  if (_format) CFRelease(_format);
}
- (AVMediaType)mediaType { return AVMediaTypeAudio; }
- (void)_apxCancel {
  [_lock lock];
  _cancelled = YES;
  for (ApxTrackSamples *f in _files) [f cancel];
  [_lock unlock];
}
- (void)_apxRewind {
  if (_format) CFRelease(_format);
  _format = NULL;
  _lines = nil;
  _params = nil;
  _given = 0;
  [_lock lock];
  _files = nil;
  [_lock unlock];
}
- (NSError *)_apxStart:(CMTimeRange)range {
  AVAsset *asset = _reader.asset;
  _from = MAX(0, CMTimeGetSeconds(range.start));
  _until = CMTIME_IS_NUMERIC(range.duration) ? CMTimeGetSeconds(CMTimeRangeGetEnd(range)) : INFINITY;
  NSMutableArray<ApxTrackSamples *> *opened = [NSMutableArray array];
  NSMutableArray<AVAssetTrack *> *activeTracks = [NSMutableArray array];
  int baseChannels = 0;
  double baseRate = 0;
  for (AVAssetTrack *track in _audioTracks) {
    ApxTrackSamples *file = [[ApxTrackSamples alloc] initWithAsset:asset track:track];
    [_lock lock];
    if (!_files) _files = [NSMutableArray array];
    [_files addObject:file];
    BOOL cancelled = _cancelled;
    [_lock unlock];
    if (cancelled) { [file cancel]; return nil; }
    if (![file open]) {
      if (file->_empty) continue;
      return file->_error ?: ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"The media has no samples to read.");
    }
    if (file->_t->channels > 8 || file->_t->channels < 1 || !(file->_t->rate > 0)) return ApxUndecodable();
    if (!baseRate) { baseRate = file->_t->rate; baseChannels = file->_t->channels; }
    [opened addObject:file];
    [activeTracks addObject:track];
  }
  if (!opened.count) return nil;
  _wanted = pcmSettingsFor(_audioSettings, baseChannels, baseRate);
  if (CMAudioFormatDescriptionCreate(NULL, &_wanted, 0, NULL, 0, NULL, NULL, &_format)) return ApxUndecodable();
  UInt32 ch = _wanted.mChannelsPerFrame;
  _mixFormat = (AudioStreamBasicDescription){.mSampleRate = _wanted.mSampleRate, .mFormatID = kAudioFormatLinearPCM,
                                             .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                             .mBytesPerPacket = ch * sizeof(float), .mFramesPerPacket = 1,
                                             .mBytesPerFrame = ch * sizeof(float), .mChannelsPerFrame = ch, .mBitsPerChannel = 32};
  _lines = [NSMutableArray arrayWithCapacity:opened.count];
  _params = [NSMutableArray arrayWithCapacity:opened.count];
  for (NSUInteger i = 0; i < opened.count; i++) {
    ApxTrackSamples *file = opened[i];
    double end = MIN(_until, file->_t->seconds > file->_t->start ? file->_t->seconds : INFINITY);
    ApxSoundLine *line = [[ApxSoundLine alloc] initWithSamples:file from:_from until:end format:&_mixFormat];
    if (line->_error) return line->_error;
    line->_mean = YES;
    [_lines addObject:line];
    AVAssetTrack *t = activeTracks[i];
    id found = NSNull.null;
    for (AVAudioMixInputParameters *p in _audioMix.inputParameters) if (p.trackID == t.trackID) { found = p; break; }
    [_params addObject:found];
  }
  return nil;
}
- (CMSampleBufferRef)_apxCopyNext:(NSError **)error {
  if (!_lines.count || !_format) return NULL;
  const UInt32 chunk = 4096;
  UInt32 ch = _wanted.mChannelsPerFrame;
  NSMutableData *sumData = [NSMutableData dataWithLength:(NSUInteger)chunk * ch * sizeof(float)];
  NSMutableData *scratchData = [NSMutableData dataWithLength:(NSUInteger)chunk * ch * sizeof(float)];
  float *sum = sumData.mutableBytes, *scratch = scratchData.mutableBytes;
  UInt32 got = 0;
  for (NSUInteger i = 0; i < _lines.count; i++) {
    ApxSoundLine *line = _lines[i];
    AudioBufferList list = {.mNumberBuffers = 1, .mBuffers = {{ch, chunk * ch * (UInt32)sizeof(float), scratch}}};
    UInt32 n = [line give:chunk to:&list at:0];
    if (line->_error) { *error = line->_error; return NULL; }
    if (!n) continue;
    if (n > got) got = n;
    AVAudioMixInputParameters *p = _params[i] == NSNull.null ? nil : _params[i];
    for (UInt32 f = 0; f < n; f++) {
      float gain = p ? [p _apxVolumeAt:_from + (double)(_given + f) / _wanted.mSampleRate] : 1.0f;
      for (UInt32 c = 0; c < ch; c++) sum[f * ch + c] += scratch[f * ch + c] * gain;
    }
  }
  if (!got) return NULL;
  size_t bytes = ApxPCMBytes(&_wanted);
  BOOL apart = (_wanted.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
  NSMutableData *out = [NSMutableData dataWithLength:(NSUInteger)got * ch * bytes];
  uint8_t *to = out.mutableBytes;
  for (UInt32 f = 0; f < got; f++) {
    for (UInt32 c = 0; c < ch; c++) {
      float v = sum[f * ch + c];
      ApxPCMStore(to + (size_t)(apart ? c * got + f : f * ch + c) * bytes, &_wanted, v);
    }
  }
  int32_t scale = (int32_t)_wanted.mSampleRate;
  CMSampleTimingInfo time = {.duration = CMTimeMake(1, scale), .presentationTimeStamp = CMTimeMake(llround(_from * scale) + _given, scale), .decodeTimeStamp = kCMTimeInvalid};
  _given += got;
  CMSampleBufferRef b = sampleOf(out.bytes, out.length, _format, got, time, (size_t)ch * bytes);
  if (!b) *error = ApxUndecodable();
  return b;
}
@end

// ---- The pictures of several tracks as one ----
@implementation AVAssetReaderVideoCompositionOutput {
  NSLock *_lock;  // guards the next two
  ApxComposedFilm *_film;
  BOOL _cancelled;
  double _place, _until;
}
+ (instancetype)assetReaderVideoCompositionOutputWithVideoTracks:(NSArray<AVAssetTrack *> *)tracks videoSettings:(NSDictionary *)settings {
  return [[self alloc] initWithVideoTracks:tracks videoSettings:settings];
}
- (instancetype)initWithVideoTracks:(NSArray<AVAssetTrack *> *)tracks videoSettings:(NSDictionary *)settings {
  BOOL fine = tracks.count > 0;
  for (AVAssetTrack *t in tracks) fine &= [t.mediaType isEqual:AVMediaTypeVideo];
  if (!fine) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderVideoCompositionOutput initWithVideoTracks:videoSettings:] all tracks must have media type AVMediaTypeVideo, and there must be one"];
  if ((self = [super init])) {
    _videoTracks = [tracks copy];
    _videoSettings = [settings copy];
    _lock = [NSLock new];
  }
  return self;
}
- (id<AVVideoCompositing>)customVideoCompositor { return _film.compositor; }
- (void)_apxCancel {
  [_lock lock];
  _cancelled = YES;
  [_film cancel];
  [_lock unlock];
}
- (NSError *)_apxStart:(CMTimeRange)range {
  AVAsset *asset = _reader.asset;
  // UNDOCUMENTED: what happens without one, or without instructions. Here that is an error, as there is nothing to do with the tracks.
  if (!_videoComposition || !_videoComposition.instructions.count) return ApxMediaError(AVErrorInvalidVideoComposition, @"The operation could not be completed", @"The video composition is not valid.");
  _place = MAX(0, CMTimeGetSeconds(range.start));
  _until = CMTIME_IS_NUMERIC(range.duration) ? CMTimeGetSeconds(CMTimeRangeGetEnd(range)) : INFINITY;
  _until = MIN(_until, CMTimeGetSeconds(asset.duration)) - 1e-6;
  ApxComposedFilm *film = [[ApxComposedFilm alloc] initWithAsset:asset tracks:_videoTracks composition:_videoComposition];
  [_lock lock];
  _film = film;
  if (_cancelled) [film cancel];
  [_lock unlock];
  return nil;
}
- (CMSampleBufferRef)_apxCopyNext:(NSError **)error {
  if (!_film || _place >= _until) return NULL;
  ApxFilmPicture *p = [_film pictureAt:_place early:nil];
  if (!p) {
    *error = _film.error ?: ApxUndecodable();
    return NULL;
  }
  double from, until;
  [_film from:&from until:&until of:_place];
  _place = until + 2e-6;
  return ApxPictureSample(p, _videoSettings, error);
}
@end

// ---- The reader ----
@implementation AVAssetReader {
  NSMutableArray<AVAssetReaderOutput *> *_all;
  NSMutableSet<AVAssetReaderOutput *> *_open;  // those with more to come
}
+ (instancetype)assetReaderWithAsset:(AVAsset *)asset error:(NSError **)error { return [[self alloc] initWithAsset:asset error:error]; }
- (instancetype)initWithAsset:(AVAsset *)asset error:(NSError **)error {
  if (!asset) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReader initWithAsset:error:] invalid parameter not satisfying: asset != nil"];
  if ((self = [super init])) {
    _asset = asset;
    _all = [NSMutableArray array];
    _timeRange = CMTimeRangeMake(kCMTimeZero, kCMTimePositiveInfinity);
    NSError *wrong = [asset _apxWait] ? asset->_problem : asset->_error;
    if (error) *error = wrong;
    if (wrong) return nil;
  }
  return self;
}
- (NSArray *)outputs {
  @synchronized(self) {
    return [_all copy];
  }
}
- (BOOL)canAddOutput:(AVAssetReaderOutput *)output {
  if (!output || output->_reader || self.status != AVAssetReaderStatusUnknown) return NO;
  if ([output isKindOfClass:AVAssetReaderTrackOutput.class])
    return [_asset.tracks containsObject:((AVAssetReaderTrackOutput *)output).track];
  BOOL seen = [output isKindOfClass:AVAssetReaderVideoCompositionOutput.class];
  if (seen || [output isKindOfClass:AVAssetReaderAudioMixOutput.class]) {
    NSArray<AVAssetTrack *> *tracks = seen ? ((AVAssetReaderVideoCompositionOutput *)output).videoTracks : ((AVAssetReaderAudioMixOutput *)output).audioTracks;
    if (!tracks.count) return NO;
    for (AVAssetTrack *t in tracks) if (![_asset.tracks containsObject:t]) return NO;
    return YES;
  }
  return NO;
}
- (void)addOutput:(AVAssetReaderOutput *)output {
  if (![self canAddOutput:output]) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReader addOutput:] The output cannot be added to this reader"];
  output->_reader = self;
  @synchronized(self) {
    [_all addObject:output];
  }
}
- (void)_apxFail:(NSError *)error {
  @synchronized(self) {
    if (_status > AVAssetReaderStatusReading) return;
    _error = error;
    _status = AVAssetReaderStatusFailed;
  }
}
- (BOOL)startReading {
  AVAssetReaderStatus now = self.status;  // once: another thread may cancel it
  if (now == AVAssetReaderStatusCancelled) return NO;  // before it began
  if (now != AVAssetReaderStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetReader startReading] cannot be called again after reading has already started"];
  NSError *wrong = nil;
  if (apx_is_main_thread() && _asset._apxNeedsMain) {
    apx_gap("AVAssetReader: reading on the main thread, while the film's resource loader needs that thread to load it");
    wrong = ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"The media cannot be read on this thread.");
  }
  if (!wrong && !_all.count) wrong = ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"There is nothing to read.");  // UNDOCUMENTED: which error
  for (AVAssetReaderOutput *o in _all) if (!wrong && self.status == AVAssetReaderStatusUnknown) wrong = [o _apxStart:_timeRange];
  if (wrong) {
    [self _apxFail:wrong];
    return NO;
  }
  @synchronized(self) {
    if (_status != AVAssetReaderStatusUnknown) return NO;  // cancelled meanwhile
    _open = [NSMutableSet setWithArray:_all];
    _status = AVAssetReaderStatusReading;
  }
  return YES;
}
- (CMSampleBufferRef)_apxCopyNextOf:(AVAssetReaderOutput *)output {
  @synchronized(self) {
    if (_status == AVAssetReaderStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetReaderOutput copyNextSampleBuffer] cannot copy next sample buffer before the reader is started"];
    if (_status != AVAssetReaderStatusReading || output->_dry || ![_open containsObject:output]) return NULL;
  }
  NSError *wrong = nil;
  CMSampleBufferRef b = NULL;
  @synchronized(output) {
    while (!(b = [output _apxCopyNext:&wrong]) && !wrong && output->_ranges.count) {
      CMTimeRange next = output->_ranges[0].CMTimeRangeValue;
      [output->_ranges removeObjectAtIndex:0];
      [output _apxRewind];
      if ((wrong = [output _apxStart:next])) break;
    }
    if (!b) output->_dry = YES;
  }
  if (b) return b;
  if (wrong) [self _apxFail:wrong];
  if (!output.supportsRandomAccess || output->_final) [self _apxDone:output];
  return NULL;
}
- (void)_apxDone:(AVAssetReaderOutput *)output {
  @synchronized(self) {
    [_open removeObject:output];
    if (!_open.count && _status == AVAssetReaderStatusReading) _status = AVAssetReaderStatusCompleted;
  }
}
- (void)_apxReset:(AVAssetReaderOutput *)output to:(NSArray<NSValue *> *)ranges {
  NSString *wrong = nil;
  AVAssetReaderStatus status = self.status;
  @synchronized(output) {
    if (!output.supportsRandomAccess) wrong = @"supportsRandomAccess is NO";
    else if (output->_final) wrong = @"the configuration was marked as final";
    else if (status == AVAssetReaderStatusUnknown) wrong = @"reading has not started";
    else if (status == AVAssetReaderStatusReading && !output->_dry) wrong = @"there is still media data to read";
    CMTime end = kCMTimeNegativeInfinity;
    for (NSValue *v in wrong ? @[] : ranges) {
      CMTimeRange r = v.CMTimeRangeValue;
      if (!CMTIME_IS_NUMERIC(r.start) || !(CMTIME_IS_NUMERIC(r.duration) || CMTIME_IS_POSITIVE_INFINITY(r.duration))) wrong = @"a time range is not numeric";
      else if (CMTimeCompare(r.start, end) < 0) wrong = @"the time ranges overlap or are not in order";
      end = CMTIME_IS_NUMERIC(r.duration) ? CMTimeRangeGetEnd(r) : kCMTimePositiveInfinity;
    }
    if (!wrong && status == AVAssetReaderStatusReading) {
      output->_ranges = [ranges mutableCopy];
      [output _apxRewind];
      output->_dry = NO;
      CMTimeRange none = {kCMTimeZero, kCMTimeZero};
      NSError *error = [output _apxStart:none];  // the first of them begins with the next sample that is asked for
      if (error) [self _apxFail:error];
    }
  }
  if (wrong) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderOutput resetForReadingTimeRanges:] %@", wrong];
}
- (void)_apxFinal:(AVAssetReaderOutput *)output {
  BOOL dry;
  @synchronized(output) {
    output->_final = YES;
    dry = output->_dry;
  }
  if (dry) [self _apxDone:output];
}
- (void)cancelReading {
  @synchronized(self) {
    if (_status <= AVAssetReaderStatusReading) _status = AVAssetReaderStatusCancelled;
  }
  for (AVAssetReaderOutput *o in _all) [o _apxCancel];
}
@end
