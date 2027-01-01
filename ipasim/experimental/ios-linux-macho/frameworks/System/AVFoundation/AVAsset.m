// Assets and their tracks: what the headers of a file say. Nothing here decodes a sample.
#import "AVPlayer_Private.h"
#import "AudioFile_Private.h"
#import "Film.h"
#import "MediaSource.h"
#import "ResourceLoader_Private.h"
#import "Stream.h"

NSString *const AVURLAssetPreferPreciseDurationAndTimingKey = @"AVURLAssetPreferPreciseDurationAndTimingKey";
AVMediaType const AVMediaTypeVideo = @"vide", AVMediaTypeAudio = @"soun", AVMediaTypeText = @"text", AVMediaTypeMetadata = @"meta", AVMediaTypeMuxed = @"muxx";
AVFileType const AVFileTypeQuickTimeMovie = @"com.apple.quicktime-movie", AVFileTypeMPEG4 = @"public.mpeg-4",
                 AVFileTypeAppleM4A = @"com.apple.m4a-audio", AVFileTypeAppleM4V = @"com.apple.m4v-video",
                 AVFileTypeWAVE = @"com.microsoft.waveform-audio", AVFileTypeCoreAudioFormat = @"com.apple.coreaudio-format",
                 AVFileTypeAIFF = @"public.aiff-audio", AVFileTypeMPEGLayer3 = @"public.mp3";

NSError *ApxMediaError(NSInteger code, NSString *what, NSString *why) {
  return [NSError errorWithDomain:AVFoundationErrorDomain code:code
                         userInfo:@{NSLocalizedDescriptionKey : what, NSLocalizedFailureReasonErrorKey : why}];
}
NSError *ApxMediaRaised(NSException *e) {
  apx_log([NSString stringWithFormat:@"a film could not be read: %@: %@", e.name, e.reason].UTF8String);
  return ApxMediaError(AVErrorFileFailedToParse, @"Cannot Open", @"This media may be damaged.");
}
NSString *ApxMediaCode(uint32_t code) {
  char s[5] = {0};
  for (int i = 0; i < 4; i++) {
    char c = (char)(code >> (24 - i * 8));
    s[i] = c >= ' ' && c < 127 ? c : '?';
  }
  return @(s);
}
void ApxOnMainNow(void (^block)(void)) {
  if (apx_is_main_thread()) block();
  else ApxOnMain(block);
}

// ---- Codecs: what a phone plays, whether or not something here could ----
static NSString *pictureCodec(uint32_t code) {
  switch (code) {
    case 'avc1': case 'avc3': return @"H.264";
    case 'hvc1': case 'hev1': case 'dvh1': case 'dvhe': return @"HEVC";
    case 'mp4v': return @"MPEG-4 Visual";
    case 'jpeg': return @"Motion JPEG";
    default: return nil;
  }
}
static BOOL knowsSound(UInt32 format) {
  switch (format) {
    case kAudioFormatMPEG4AAC: case kAudioFormatMPEGLayer3: case kAudioFormatAppleLossless: case kAudioFormatFLAC: case kAudioFormatLinearPCM:
    case kAudioFormatULaw: case kAudioFormatALaw: case kAudioFormatAppleIMA4: case kAudioFormatAC3: case kAudioFormatEnhancedAC3: return YES;
    default: return NO;
  }
}

NSDictionary<AVTrackAssociationType, NSNumber *> *ApxTrackReferences(void) {
  return @{AVTrackAssociationTypeAudioFallback : @((uint32_t)'fall'), AVTrackAssociationTypeChapterList : @((uint32_t)'chap'), AVTrackAssociationTypeForcedSubtitlesOnly : @((uint32_t)'forc'),
           AVTrackAssociationTypeSelectionFollower : @((uint32_t)'folw'), AVTrackAssociationTypeTimecode : @((uint32_t)'tmcd'), AVTrackAssociationTypeMetadataReferent : @((uint32_t)'cdsc')};
}
@implementation AVAssetTrack
- (instancetype)_initApxWithAsset:(AVAsset *)asset track:(const ApxMediaTrack *)t scale:(int32_t)scale {
  if ((self = [super init])) {
    _asset = asset;
    _t = *t;
    _tag = t->tag ? [NSString stringWithUTF8String:t->tag] : nil;
    _config = t->config ? [NSData dataWithBytes:t->config length:t->configSize] : nil;
    _t.tag = NULL;
    _t.config = NULL;
    _t.table = NULL;
    _t.entry = NULL;
    _elsewhere = t->elsewhere ? [NSString stringWithUTF8String:t->elsewhere] : nil;
    _t.elsewhere = NULL;
    _length = CMTimeMakeWithSeconds(t->seconds, scale);
  }
  return self;
}
- (NSArray *)metadata { return @[]; }  // of single tracks nothing is read
- (NSArray *)commonMetadata { return @[]; }
- (AVAsset *)_apxHome { return self.asset ?: _url ? [AVURLAsset URLAssetWithURL:_url options:nil] : nil; }
- (int)_apxGroup { return (int)_t.group; }
- (const ApxMediaTrack *)_apxMedia { return &_t; }
- (NSData *)_apxConfig { return _config; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)error {  // who has the track has all of it
  if (error) *error = nil;
  return AVKeyValueStatusLoaded;
}
- (void)loadValuesAsynchronouslyForKeys:(NSArray *)keys completionHandler:(void (^)(void))handler {
  if (handler) dispatch_async(dispatch_get_global_queue(0, 0), handler);
}
- (CMPersistentTrackID)trackID { return (CMPersistentTrackID)_t.id; }
- (AVMediaType)mediaType { return ApxMediaCode(_t.kind); }
- (NSString *)_apxCodec { return pictureCodec(_t.codec) ?: ApxMediaCode(_t.codec); }
- (BOOL)_apxEncrypted { return _t.encrypted; }
- (BOOL)isPlayable {
  if (_t.encrypted) return NO;
  return _t.kind == 'vide' ? pictureCodec(_t.codec) != nil : _t.kind == 'soun' ? knowsSound(ApxAudioFormatOf(&_t)) : YES;
}
- (BOOL)isDecodable {
  const ApxMediaDecoder *d = self.isPlayable ? apx_media_decoder() : NULL;
  return d && d->can(ApxDecoderCodec(&_t));
}
- (BOOL)isEnabled { return _t.enabled; }
- (AVCompositionTrack *)_apxComposed { return nil; }
- (instancetype)_initApxLike:(AVAssetTrack *)other in:(AVAsset *)asset {
  if ((self = [super init])) {
    _asset = asset;
    _t = other->_t;
    _tag = other->_tag;
    _config = other->_config;
    _length = other->_length;
    _url = other->_url;
    _elsewhere = other->_elsewhere;
  }
  return self;
}
- (BOOL)isSelfContained { return !_elsewhere; }
- (long long)totalSampleDataLength { return (long long)_t.bytes; }
- (BOOL)hasMediaCharacteristic:(AVMediaCharacteristic)c {
  if ([c isEqual:AVMediaCharacteristicVisual]) return _t.kind == 'vide' || _t.kind == 'sbtl' || _t.kind == 'clcp' || _t.kind == 'text';
  if ([c isEqual:AVMediaCharacteristicAudible]) return _t.kind == 'soun';
  if ([c isEqual:AVMediaCharacteristicLegible]) return _t.kind == 'sbtl' || _t.kind == 'clcp' || _t.kind == 'text';
  return [c isEqual:AVMediaCharacteristicFrameBased] && _t.kind == 'vide';
}
- (CMTimeRange)timeRange { return CMTimeRangeMake(kCMTimeZero, _length); }
- (CMTimeScale)naturalTimeScale { return (CMTimeScale)MIN(_t.timescale, INT32_MAX); }
- (double)_apxOwnSeconds { return _t.timescale && _t.ticks > 0 ? _t.ticks / (double)_t.timescale : 0; }
- (float)estimatedDataRate { return self._apxOwnSeconds > 0 ? _t.bytes * 8 / self._apxOwnSeconds : 0; }
- (NSString *)languageCode { return _t.language[0] ? @(_t.language) : nil; }
- (NSString *)extendedLanguageTag { return _tag; }
- (CGSize)naturalSize {
  if (_t.kind != 'vide') return CGSizeMake(_t.width, _t.height);
  return _t.width > 0 && _t.height > 0 ? CGSizeMake(_t.width, _t.height) : CGSizeMake(_t.codedWidth, _t.codedHeight);
}
- (CGAffineTransform)preferredTransform {
  const double *m = _t.matrix;
  return CGAffineTransformMake(m[0], m[1], m[2], m[3], m[4], m[5]);
}
- (float)preferredVolume { return _t.volume; }
- (float)nominalFrameRate { return _t.kind == 'vide' && self._apxOwnSeconds > 0 ? _t.samples / self._apxOwnSeconds : 0; }
- (CMTime)minFrameDuration {
  return _t.kind == 'vide' && _t.shortest && self.naturalTimeScale ? CMTimeMake(_t.shortest, self.naturalTimeScale) : kCMTimeInvalid;
}
- (BOOL)requiresFrameReordering { return _t.reorders; }
- (NSArray *)formatDescriptions {
  @synchronized(self) {
    if (_formats) return _formats;
    CMFormatDescriptionRef d = NULL;
    if (_t.kind == 'vide') {
      NSDictionary *more = _config ? @{(__bridge id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms : @{ApxMediaCode(_t.configKind) : _config}} : nil;
      CMVideoFormatDescriptionCreate(NULL, _t.codec, _t.codedWidth, _t.codedHeight, (__bridge CFDictionaryRef)more, &d);
    } else if (_t.kind == 'soun') {
      AudioStreamBasicDescription a = {.mSampleRate = _t.rate, .mFormatID = ApxAudioFormatOf(&_t), .mChannelsPerFrame = _t.channels};
      if (a.mFormatID == kAudioFormatLinearPCM) {
        a.mBitsPerChannel = _t.bits;
        a.mFramesPerPacket = 1;
        a.mBytesPerFrame = a.mBytesPerPacket = (_t.bits + 7) / 8 * _t.channels;
        a.mFormatFlags = kAudioFormatFlagIsPacked | (_t.isFloat ? kAudioFormatFlagIsFloat : _t.codec == 'raw ' && _t.bits <= 8 ? 0 : kAudioFormatFlagIsSignedInteger) |
                         (_t.bigEndian ? kAudioFormatFlagIsBigEndian : 0);
      } else {
        a.mFramesPerPacket = a.mFormatID == kAudioFormatMPEG4AAC ? 1024 : a.mFormatID == kAudioFormatMPEGLayer3 ? 1152 : 0;
      }
      CMAudioFormatDescriptionCreate(NULL, &a, 0, NULL, _config.length, _config.bytes, NULL, &d);
    } else if (!_config || _t.configKind != 'mebx' || CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(NULL, _config.bytes, _config.length, NULL, &d)) {
      CMFormatDescriptionCreate(NULL, _t.kind, _t.codec, NULL, &d);
    }
    _formats = d ? @[ CFBridgingRelease(d) ] : @[];
    return _formats;
  }
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p, trackID = %d, mediaType = %@>", self.class, self, self.trackID, self.mediaType];
}
@end
@implementation AVAssetTrack (AVAssetTrackSegments)
- (NSArray<AVAssetTrackSegment *> *)segments {  // UNDOCUMENTED: that an edit list of several parts is told as one, as it is played
  CMTime from = _t.timescale ? CMTimeMake(_t.from, self.naturalTimeScale) : kCMTimeZero, first = CMTimeMakeWithSeconds(_t.start, _length.timescale ?: 600);
  NSMutableArray *all = [NSMutableArray array];
  if (_t.start > 0) [all addObject:[[AVAssetTrackSegment alloc] _initApxWithMapping:CMTimeMappingMakeEmpty(CMTimeRangeMake(kCMTimeZero, first))]];
  CMTime rest = CMTimeSubtract(_length, first);
  [all addObject:[[AVAssetTrackSegment alloc] _initApxWithMapping:CMTimeMappingMake(CMTimeRangeMake(from, rest), CMTimeRangeMake(first, rest))]];
  return all;
}
- (AVAssetTrackSegment *)segmentForTrackTime:(CMTime)time {
  AVAssetTrackSegment *last = nil;
  for (AVAssetTrackSegment *s in self.segments) {
    if (last && CMTimeCompare(time, s.timeMapping.target.start) < 0) break;
    last = s;
  }
  return last;
}
- (CMTime)samplePresentationTimeForTrackTime:(CMTime)time {
  AVAssetTrackSegment *s = CMTIME_IS_NUMERIC(time) ? [self segmentForTrackTime:time] : nil;
  if (!s || s.empty || !CMTimeRangeContainsTime(s.timeMapping.target, time)) return kCMTimeInvalid;
  return CMTimeMapTimeFromRangeToRange(time, s.timeMapping.target, s.timeMapping.source);
}
- (void)loadSegmentForTrackTime:(CMTime)time completionHandler:(void (^)(AVAssetTrackSegment *, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler([self segmentForTrackTime:time], nil); });
}
- (void)loadSamplePresentationTimeForTrackTime:(CMTime)time completionHandler:(void (^)(CMTime, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler([self samplePresentationTimeForTrackTime:time], nil); });
}
- (NSArray *)availableMetadataFormats { return @[]; }
- (NSArray *)metadataForFormat:(AVMetadataFormat)format { return @[]; }
- (NSArray *)availableTrackAssociationTypes {
  NSMutableArray *all = [NSMutableArray array];
  NSDictionary *names = ApxTrackReferences();
  for (NSString *name in [names.allKeys sortedArrayUsingSelector:@selector(compare:)])
    for (int i = 0; i < _t.refers; i++)
      if (_t.to[i].type == [names[name] unsignedIntValue] && ![all containsObject:name]) [all addObject:name];
  return all;
}
- (NSArray *)associatedTracksOfType:(AVTrackAssociationType)type {
  NSMutableArray *all = [NSMutableArray array];
  uint32_t code = type ? [ApxTrackReferences()[type] unsignedIntValue] : 0;
  for (int i = 0; code && i < _t.refers; i++) {
    AVAssetTrack *t = _t.to[i].type == code ? [self._apxHome trackWithTrackID:(CMPersistentTrackID)_t.to[i].id] : nil;
    if (t && ![all containsObject:t]) [all addObject:t];
  }
  return all;
}
@end

// ---- AVAsset ----
@implementation AVAsset
+ (instancetype)assetWithURL:(NSURL *)url { return (id)[[AVURLAsset alloc] initWithURL:url options:nil]; }
- (instancetype)init {
  if ((self = [super init])) {
    _change = [NSCondition new];
    _duration = kCMTimeZero;
    _tracks = @[];
    _waiting = [NSMutableArray array];
    _rate = _volume = 1;
    _turn = CGAffineTransformIdentity;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSURL *)_apxFile { return nil; }
- (CGSize)_apxNatural { return self._apxPictureSize; }
- (void)dealloc {  // who still waits is told, though nothing came
  for (dispatch_block_t block in _waiting) block();
}
- (void)_apxBegin { [self _apxEnd:AVKeyValueStatusLoaded error:nil]; }
- (void)_apxWithin:(double)peak size:(CGSize)size {}
- (void)_apxLoad:(dispatch_block_t)done {
  [_change lock];
  BOOL over = _state > AVKeyValueStatusLoading, begin = _state == AVKeyValueStatusUnknown;
  if (!over && done) [_waiting addObject:done];
  if (begin) _state = AVKeyValueStatusLoading;
  [_change unlock];
  if (over && done) done();
  if (begin) [self _apxBegin];
}
- (void)_apxEnd:(AVKeyValueStatus)state error:(NSError *)error {
  [_change lock];
  NSArray *told = _waiting;
  if (_state <= AVKeyValueStatusLoading) {
    _error = error;
    _state = state;
    _waiting = nil;
  } else {
    told = nil;
  }
  [_change broadcast];
  [_change unlock];
  for (dispatch_block_t block in told) block();
}
- (BOOL)_apxServes { return NO; }
- (NSArray *)_apxRequestsFrom:(uint64_t *)number { return @[]; }
- (void)_apxTells:(AVPlayerItem *)item {}
- (BOOL)_apxNeedsMain { return NO; }
- (BOOL)_apxWait {
  [self _apxLoad:nil];
  BOOL onMain = apx_is_main_thread(), stuck = NO;
  [_change lock];
  while (_state <= AVKeyValueStatusLoading && !(stuck = onMain && self._apxNeedsMain)) [_change wait];
  BOOL fine = _state == AVKeyValueStatusLoaded;
  [_change unlock];
  if (stuck) apx_gap("AVFoundation: a value of an asset that is asked for on the main thread, while its resource loader needs that thread to load it");  // on a phone the app would hang here
  return fine;
}
- (CMTime)duration { return [self _apxWait] ? _duration : kCMTimeZero; }
- (NSArray *)metadata { return [self _apxWait] && _metadata ? _metadata : @[]; }
- (NSArray *)commonMetadata {
  NSMutableArray *all = [NSMutableArray array];
  for (AVMetadataItem *i in self.metadata) if (i.commonKey) [all addObject:i];
  return all;
}
static AVMetadataFormat formatOf(AVMetadataItem *i) {
  NSString *s = i.keySpace;
  return [s isEqual:AVMetadataKeySpaceiTunes] ? AVMetadataFormatiTunesMetadata : [s isEqual:AVMetadataKeySpaceID3] ? AVMetadataFormatID3Metadata
         : [s isEqual:AVMetadataKeySpaceQuickTimeMetadata] ? AVMetadataFormatQuickTimeMetadata : AVMetadataFormatUnknown;
}
- (NSArray *)availableMetadataFormats {
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSet];
  for (AVMetadataItem *i in self.metadata) [all addObject:formatOf(i)];
  return all.array;
}
- (NSArray *)metadataForFormat:(AVMetadataFormat)format {
  NSMutableArray *all = [NSMutableArray array];
  for (AVMetadataItem *i in self.metadata) if ([formatOf(i) isEqual:format]) [all addObject:i];
  return all;
}
- (AVMetadataItem *)creationDate {
  return [AVMetadataItem metadataItemsFromArray:self.metadata withKey:AVMetadataCommonKeyCreationDate keySpace:AVMetadataKeySpaceCommon].firstObject;
}
- (NSString *)lyrics {
  for (AVMetadataItem *i in self.metadata) if ([@[ @"©lyr", @"USLT", @"LYRICS" ] containsObject:i.key]) return i.stringValue;
  return nil;
}
- (float)preferredRate { return [self _apxWait] ? _rate : 1; }
- (float)preferredVolume { return [self _apxWait] ? _volume : 1; }
- (CGAffineTransform)preferredTransform { return [self _apxWait] ? _turn : CGAffineTransformIdentity; }
- (BOOL)providesPreciseDurationAndTiming { return YES; }
- (NSArray *)tracks { return [self _apxWait] ? _tracks : @[]; }
- (NSArray *)_apxTracks:(BOOL (^)(AVAssetTrack *))fits {
  NSArray *all = self.tracks;
  return [all objectsAtIndexes:[all indexesOfObjectsPassingTest:^BOOL(id t, NSUInteger i, BOOL *stop) { return fits(t); }]];
}
- (AVAssetTrack *)trackWithTrackID:(CMPersistentTrackID)number {
  return [self _apxTracks:^(AVAssetTrack *t) { return (BOOL)(t.trackID == number); }].firstObject;
}
- (NSArray *)tracksWithMediaType:(AVMediaType)type {
  return [self _apxTracks:^(AVAssetTrack *t) { return [t.mediaType isEqual:type]; }];
}
- (NSArray *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)c {
  return [self _apxTracks:^(AVAssetTrack *t) { return [t hasMediaCharacteristic:c]; }];
}
- (void)_apxGive:(void (^)(id, NSError *))handler value:(id (^)(void))value {  // UNDOCUMENTED: on which queue
  [self _apxLoad:^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      if (self->_state == AVKeyValueStatusLoaded) handler(value(), nil);
      else handler(nil, self->_error);
    });
  }];
}
- (void)loadTrackWithTrackID:(CMPersistentTrackID)number completionHandler:(void (^)(AVAssetTrack *, NSError *))handler {
  [self _apxGive:handler value:^{ return [self trackWithTrackID:number]; }];
}
- (void)loadTracksWithMediaType:(AVMediaType)type completionHandler:(void (^)(NSArray<AVAssetTrack *> *, NSError *))handler {
  [self _apxGive:handler value:^{ return [self tracksWithMediaType:type]; }];
}
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)c completionHandler:(void (^)(NSArray<AVAssetTrack *> *, NSError *))handler {
  [self _apxGive:handler value:^{ return [self tracksWithMediaCharacteristic:c]; }];
}
- (void)loadMetadataForFormat:(AVMetadataFormat)format completionHandler:(void (^)(NSArray<AVMetadataItem *> *, NSError *))handler {
  [self _apxGive:handler value:^{ return [self metadataForFormat:format]; }];
}
- (BOOL)isPlayable { return [self _apxWait] && !_problem && _tracks.count; }
- (BOOL)isReadable { return self.isPlayable && self._apxSource; }
- (BOOL)isExportable { return self.isReadable; }  // UNDOCUMENTED: what cannot be. Here what is protected or a stream
- (BOOL)isComposable { return self.isReadable; }
- (BOOL)hasProtectedContent {
  for (AVAssetTrack *t in self.tracks) if (t._apxEncrypted) return YES;
  ApxStream *s = self._apxStream;  // which is only known once the asset is loaded
  return s && s->_locked;
}
- (BOOL)canContainFragments { return [self _apxWait] && _extends; }
- (BOOL)containsFragments { return [self _apxWait] && _pieces; }
- (CMTime)overallDurationHint { return self.duration; }  // UNDOCUMENTED: what it is without a hint in the file
// UNDOCUMENTED: that the tracks stay the same objects, and which of the notifications come first.
- (void)_apxRenew:(AVAsset *)fresh {
  if (![self _apxWait] || ![fresh _apxWait]) return;
  BOOL longer = CMTimeCompare(_duration, fresh->_duration) != 0, more = _pieces != fresh->_pieces, whole = _extends && !fresh->_extends;
  @synchronized(self) {
    NSMutableArray *all = [_tracks mutableCopy];
    for (AVAssetTrack *t in fresh->_tracks) {
      AVAssetTrack *old = nil;
      for (AVAssetTrack *o in _tracks) if (o.trackID == t.trackID) old = o;
      if (old) {
        @synchronized(old) {
          old->_t = t->_t;
          old->_length = t->_length;
          old->_elsewhere = t->_elsewhere;
        }
      } else {
        AVAssetTrack *new = [[(_tracks.firstObject ?: t).class alloc] _initApxLike:t in:self];
        [all addObject:new];
      }
    }
    _tracks = all;
    _duration = fresh->_duration;
    _extends = fresh->_extends;
    _pieces = fresh->_pieces;
  }
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  if (whole) [center postNotificationName:AVAssetWasDefragmentedNotification object:self];
  if (more) [center postNotificationName:AVAssetContainsFragmentsDidChangeNotification object:self];
  if (longer) [center postNotificationName:AVAssetDurationDidChangeNotification object:self];
}
- (void)cancelLoading {}
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)error {
  [_change lock];
  AVKeyValueStatus state = _state;
  if (error) *error = _error;
  [_change unlock];
  return state;
}
- (void)loadValuesAsynchronouslyForKeys:(NSArray *)keys completionHandler:(void (^)(void))handler {
  handler = [handler copy];
  [self _apxLoad:^{
    if (handler) dispatch_async(dispatch_get_global_queue(0, 0), handler);
  }];
}
- (CMPersistentTrackID)unusedTrackID {
  CMPersistentTrackID most = 0;
  for (AVAssetTrack *t in self.tracks) most = MAX(most, t.trackID);
  if (most < INT32_MAX) return most + 1;
  for (most = 1; [self trackWithTrackID:most];) most++;
  return most;
}
- (AVAssetTrack *)compatibleTrackForCompositionTrack:(AVCompositionTrack *)track {
  AVAssetTrack *same = nil;
  for (AVAssetTrack *t in [self tracksWithMediaType:track.mediaType]) {
    if ([track _apxTakes:t]) return t;
    if (!same) same = t;
  }
  return track.segments.count ? nil : same;
}
- (ApxMediaSource *)_apxSource { return nil; }
- (ApxStream *)_apxStream { return nil; }
- (AVAssetTrack *)_apxPicture {
  for (AVAssetTrack *t in _tracks) if (t.isEnabled && [t.mediaType isEqual:AVMediaTypeVideo]) return t;
  return nil;
}
- (NSString *)_apxPictureName {
  AVAssetTrack *t = self._apxPicture;
  return t ? [NSString stringWithFormat:@"%@ %gx%g", t._apxCodec, t.naturalSize.width, t.naturalSize.height] : nil;
}
- (CGSize)_apxPictureSize {
  AVAssetTrack *t = self._apxPicture;
  if (!t) return CGSizeZero;
  CGRect r = CGRectApplyAffineTransform((CGRect){CGPointZero, t.naturalSize}, t.preferredTransform);
  return r.size;
}
@end

// ---- AVURLAsset ----
static NSError *cannotOpen(BOOL damaged) {
  return damaged ? ApxMediaError(AVErrorFileFailedToParse, @"Cannot Open", @"This media may be damaged.")
                 : ApxMediaError(AVErrorFileFormatNotRecognized, @"Cannot Open", @"This media format is not supported.");
}
static int64_t readSource(void *source, int64_t at, void *to, size_t n) { return [(__bridge ApxMediaSource *)source readAt:at into:to length:n]; }

// One reading of a file, on a thread of its own. It knows the asset only weakly: an asset that nobody wants any more stops it.
@class ApxReading;
@interface AVURLAsset ()
- (ApxStream *)_apxStreamAt:(NSURL *)url;  // nil when it was cancelled
@end
@interface ApxReading : NSObject {
 @package
  __weak AVURLAsset *_asset;
  ApxMediaSource *_source;
  ApxMedia *_media;     // of a film; or
  ApxMediaTrack _only;  // the one track of a sound; or
  ApxStream *_stream;   // a playlist, and the tracks of its first segment
  NSArray<AVAssetTrack *> *_tracks;
  CMTime _length;
  NSArray<AVMetadataItem *> *_metadata;
}
@end
@implementation ApxReading {
  ApxStreamLoader *_loader;
  BOOL _cancelled;
}
- (void)dealloc {
  if (_media) ApxMediaClose(_media);
}
static BOOL isPlaylist(ApxMediaSource *s) {
  char start[7] = {0};
  return [s readAt:0 into:start length:7] == 7 && !memcmp(start, "#EXTM3U", 7);
}
- (NSError *)read {
  if (_source->_live) {
    apx_gap("AVFoundation: a sound without an end (a radio station: its time passes, nothing is loaded)");
    _only = (ApxMediaTrack){.id = 1, .kind = 'soun', .codec = [_source->_type hasPrefix:@"audio/aac"] ? 'mp4a' : '.mp3', .enabled = 1, .volume = 1,
                            .matrix = {1, 0, 0, 1}, .timescale = 44100, .rate = 44100, .channels = 2};
    _length = kCMTimeIndefinite;
    return nil;
  }
  int wrong = ApxMediaOpen(readSource, (__bridge void *)_source, _source->_length, &_media);
  if (!wrong) {
    _length = CMTimeMake(_media->ticks, (int32_t)_media->timescale);
    _metadata = ApxMetadataOf(_media, nil);
    return nil;
  }
  _media = NULL;
  if (wrong == ApxMediaUnread) return _source->_error ?: cannotOpen(YES);
  if (wrong != ApxMediaUnknown) return cannotOpen(YES);
  if (isPlaylist(_source)) {
    return [self readStream];
  }
  ApxAudioInfo info;
  NSData *all = [_source whole];
  if (!all) return _source->_error ?: cannotOpen(YES);
  if (ApxAudioRead(all, &info)) return cannotOpen(NO);
  uint32_t scale = (uint32_t)lround(info.rate);
  _only = (ApxMediaTrack){.id = 1, .kind = 'soun', .codec = info.format, .enabled = 1, .volume = 1, .matrix = {1, 0, 0, 1}, .timescale = scale,
                          .ticks = llround(info.seconds * scale), .seconds = info.seconds, .bytes = (uint64_t)info.bytes, .rate = info.rate,
                          .channels = info.channels, .bits = info.bits, .isFloat = info.isFloat, .bigEndian = info.bigEndian};
  if (info.format == kAudioFormatMPEG4AAC) _only.codec = 'mp4a';
  if (info.format == kAudioFormatMPEGLayer3) _only.codec = '.mp3';
  if (info.format == kAudioFormatLinearPCM && info.bits == 8 && !memcmp(all.bytes, "RIFF", 4)) _only.codec = 'raw ';  // without a sign
  _length = CMTimeMake(_only.ticks, (int32_t)scale);
  ApxMedia *texts;
  if (!ApxMediaTags(all.bytes, all.length, &texts)) {
    _metadata = ApxMetadataOf(texts, info.format == kAudioFormatFLAC ? AVMetadataKeySpaceAudioFile : AVMetadataKeySpaceID3);
    ApxMediaClose(texts);
  }
  return nil;
}
- (NSError *)readStream {
  AVURLAsset *asset = _asset;
  if (_source->_length > ApxStreamMostText) return cannotOpen(YES);
  NSData *text = [_source whole];
  if (!asset || !text) return _source->_error ?: cannotOpen(YES);
  _stream = [asset _apxStreamAt:_source->_final ?: _source->_url];
  asset = nil;
  if (!_stream) return ApxMediaError(AVErrorOperationCancelled, @"Operation Cancelled", @"The loading was cancelled.");
  NSError *wrong = [_stream open:text];
  if (wrong) return wrong;
  _length = _stream.ended ? CMTimeMakeWithSeconds(_stream.until - _stream.from, 90000) : kCMTimeIndefinite;
  if (_stream->_locked) {
    ApxMediaTrack one = {.id = 1, .kind = 'vide', .codec = 'avc1', .enabled = 1, .encrypted = 1, .matrix = {1, 0, 0, 1}, .timescale = 90000};
    _tracks = @[ [[AVAssetTrack alloc] _initApxWithAsset:_asset track:&one scale:90000] ];
    return nil;
  }
  // What is in it is known only from a segment.
  ApxStreamLoader *loader = [[ApxStreamLoader alloc] initWithStream:_stream asset:_asset];
  ApxStreamSegment *first = [_stream segmentAt:_stream.begin];
  if (first && first->_missing) first = [_stream behind:first->_number] ?: [_stream before:first->_number];
  @synchronized(self) {
    _loader = loader;
    if (_cancelled) [loader cancel];
  }
  ApxStreamPart *part = first ? [loader part:first error:&wrong] : nil;
  [loader cancel];
  if (!part) return wrong ?: cannotOpen(YES);
  _tracks = part->_tracks;
  if (part->_count || !isnan(part->_soundFirst)) _stream->_zero = (part->_count ? part->_first : part->_soundFirst) - first->_start;
  [self readSounds];
  return nil;
}
// The sound of a stream may lie beside its pictures: then the variant's own segments have none, and the track is that of the rendition which is played
// when nobody chooses. One that cannot be read is left out, and the film plays without it.
- (void)readSounds {
  for (AVAssetTrack *t in _tracks) if ([t.mediaType isEqual:AVMediaTypeAudio]) return;
  NSArray<ApxRendition *> *all = [_stream renditionsOf:'soun'];
  ApxRendition *one = all.firstObject;
  for (ApxRendition *r in all) if (r->_preferred) { one = r; break; }
  if (!one || !one->_stream.ready || one->_stream->_locked) return;
  ApxStreamLoader *loader = [[ApxStreamLoader alloc] initWithStream:one->_stream asset:_asset];
  @synchronized(self) {
    _loader = loader;
    if (_cancelled) [loader cancel];
  }
  NSError *wrong;
  ApxStreamSegment *first = [one->_stream segmentAt:_stream.begin];
  if (first && first->_missing) first = [one->_stream behind:first->_number];
  ApxStreamPart *part = first ? [loader part:first error:&wrong] : nil;
  [loader cancel];
  if (!part) return;
  NSMutableArray *tracks = [_tracks mutableCopy];
  for (AVAssetTrack *t in part->_tracks) if ([t.mediaType isEqual:AVMediaTypeAudio]) [tracks addObject:t];
  _tracks = tracks;
}
- (void)cancel {
  ApxStreamLoader *loader;
  @synchronized(self) {
    _cancelled = YES;
    loader = _loader;
  }
  [_source cancel];
  [_stream cancel];
  [loader cancel];
}
@end
@interface AVURLAsset ()
- (NSError *)_apxForbids:(const ApxMedia *)m;
- (void)_apxTake:(ApxReading *)r;
@end

@implementation AVURLAsset {
  NSMutableArray<ApxRequest *> *_asked;  // under @synchronized(self), as the next two
  uint64_t _askedCount;                  // of all, with those that are forgotten
  NSHashTable<AVPlayerItem *> *_listeners;
  NSDictionary *_options;
  ApxMediaSource *_source;
  ApxStream *_stream;
  __weak ApxReading *_reading;
  double _wishPeak;
  CGSize _wishSize;
  AVAssetResourceLoader *_loader;
}
- (AVAssetResourceLoader *)resourceLoader {
  @synchronized(self) {
    if (!_loader) {
      _loader = [[AVAssetResourceLoader alloc] _initApx];
      NSCondition *change = _change;
      _loader->_apxAsksMain = ^{  // who waits on that thread looks again
        [change lock];
        [change broadcast];
        [change unlock];
      };
    }
    return _loader;
  }
}
- (NSArray *)variants { return [self _apxWait] && _stream ? _stream->_variants : @[]; }
- (ApxStream *)_apxStream {
  @synchronized(self) {
    return _stream;
  }
}
- (void)_apxWithin:(double)peak size:(CGSize)size {
  @synchronized(self) {
    _wishPeak = peak;
    _wishSize = size;
  }
}
// The same playlists once more, for who goes through them alone.
- (ApxStream *)_apxStreamForDownload {
  NSDictionary *options = _options;
  AVAssetResourceLoader *loader = self.resourceLoader;
  return [[ApxStream alloc] initWithURL:_URL source:^(NSURL *place) { return ApxMediaSourceOf(place, options, loader); }];
}
- (ApxStream *)_apxStreamAt:(NSURL *)url {
  NSDictionary *options = _options;
  AVAssetResourceLoader *loader = self.resourceLoader;
  ApxStream *s = [[ApxStream alloc] initWithURL:url source:^(NSURL *place) { return ApxMediaSourceOf(place, options, loader); }];
  __weak AVURLAsset *weak = self;
  if (self._apxServes) s->_hears = ^(ApxRequest *one) { [weak _apxNote:one]; };
  @synchronized(self) {
    [s within:_wishPeak size:_wishSize];  // which only keeps them, as nothing was read so far
    _stream = s;
  }
  [_change lock];
  BOOL loading = _state == AVKeyValueStatusLoading;
  [_change unlock];
  return loading ? s : nil;
}
// UNDOCUMENTED: that a stream's tracks are found only in the item that plays it. So many apps report it, and look there.
- (NSArray *)tracks { return self._apxStream ? @[] : super.tracks; }
- (BOOL)_apxServes { return !_URL.isFileURL; }
- (BOOL)_apxNeedsMain {
  @synchronized(self) {
    id<AVAssetResourceLoaderDelegate> d = _loader.delegate;
    if (!d || _URL.isFileURL || _loader.delegateQueue != dispatch_get_main_queue()) return NO;
    return ApxMediaAsksLoader(_URL, _loader) || _loader._apxAskedMain;  // the second: a server's challenge, which most servers never send
  }
}
enum { MOST_REQUESTS = 1024 };  // that are kept for who asks later
- (void)_apxNote:(ApxRequest *)r {
  NSArray *all;
  @synchronized(self) {
    if (!_asked) _asked = [NSMutableArray array];
    if (_asked.count >= MOST_REQUESTS) [_asked removeObjectAtIndex:0];
    [_asked addObject:r];
    _askedCount++;
    all = _listeners.allObjects;
  }
  if (all.count) ApxOnMain(^{ for (AVPlayerItem *i in all) [i _apxHeard]; });
}
- (void)_apxTells:(AVPlayerItem *)item {
  @synchronized(self) {
    if (!_listeners) _listeners = [NSHashTable weakObjectsHashTable];
    [_listeners addObject:item];
  }
}
- (NSArray *)_apxRequestsFrom:(uint64_t *)number {
  [_change lock];
  BOOL read = _state > AVKeyValueStatusLoading;
  [_change unlock];
  if (!read) return @[];  // it is not known so far what the first one was for
  ApxStream *s = self._apxStream;
  @synchronized(self) {
    NSUInteger n = (NSUInteger)MIN(_askedCount - MIN(_askedCount, *number), _asked.count);
    NSArray<ApxRequest *> *new = [_asked subarrayWithRange:NSMakeRange(_asked.count - n, n)];
    *number = _askedCount;
    if (s) for (ApxRequest *r in new) if (!r->_kind) r->_kind = s.master ? 'mast' : 'list';
    return new;
  }
}
+ (NSArray *)audiovisualTypes {
  return @[ AVFileTypeMPEG4, AVFileTypeAppleM4V, AVFileTypeAppleM4A, AVFileTypeQuickTimeMovie, AVFileTypeMPEGLayer3, AVFileTypeWAVE,
            AVFileTypeAIFF, AVFileTypeAIFC, AVFileTypeCoreAudioFormat, @"public.aac-audio", @"org.xiph.flac" ];
}
+ (NSArray *)audiovisualMIMETypes {
  return @[ @"video/mp4", @"video/x-m4v", @"video/quicktime", @"audio/mp4", @"audio/x-m4a", @"audio/mpeg", @"audio/mp3", @"audio/aac", @"audio/aacp",
            @"audio/wav", @"audio/x-wav", @"audio/aiff", @"audio/x-aiff", @"audio/x-caf", @"audio/flac" ];
}
+ (BOOL)isPlayableExtendedMIMEType:(NSString *)type {  // `video/mp4; codecs="avc1.42E01E, mp4a.40.2"`
  NSArray *parts = [type componentsSeparatedByString:@";"];
  NSCharacterSet *around = [NSCharacterSet characterSetWithCharactersInString:@" \"'"];
  if (![self.audiovisualMIMETypes containsObject:[[parts.firstObject stringByTrimmingCharactersInSet:around] lowercaseString]]) return NO;
  for (NSUInteger i = 1; i < parts.count; i++) {
    NSString *part = [parts[i] stringByTrimmingCharactersInSet:around];
    if (![part.lowercaseString hasPrefix:@"codecs="]) continue;
    for (NSString *one in [[part substringFromIndex:7] componentsSeparatedByString:@","]) {
      NSString *codec = [[one stringByTrimmingCharactersInSet:around] componentsSeparatedByString:@"."].firstObject;
      const char *c = codec.UTF8String;
      if (codec.length != 4) return NO;
      ApxMediaTrack t = {.codec = (uint32_t)c[0] << 24 | c[1] << 16 | c[2] << 8 | c[3]};
      if (!pictureCodec(t.codec) && !knowsSound(ApxAudioFormatOf(&t))) return NO;
    }
  }
  return YES;
}
+ (instancetype)URLAssetWithURL:(NSURL *)url options:(NSDictionary *)options { return [[self alloc] initWithURL:url options:options]; }
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
  if (!url)
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVURLAsset initWithURL:options:]: invalid parameter not satisfying: URL"];
  if ((self = [super init])) {
    _URL = [url copy];
    _options = [options copy];
  }
  return self;
}
- (ApxMediaSource *)_apxSource {
  if ((_source && _source->_live) || self._apxStream) return nil;
  return self._apxOpen;
}
- (ApxMediaSource *)_apxOpen { return ApxMediaSourceOf(ApxIndexOfDownload(_URL) ?: _URL, _options, self.resourceLoader); }
- (Class)_apxKind { return AVAssetTrack.class; }
- (NSDictionary *)_apxOptions { return _options; }
- (NSURL *)_apxFile { return _URL.isFileURL ? _URL : nil; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, URL = %@>", self.class, self, _URL]; }
- (void)dealloc {
  [_source cancel];
  [_reading cancel];
}
- (void)cancelLoading {  // first the state, then the source: _apxBegin does it the other way round, so that one of the two sees the other
  [_change lock];
  BOOL loading = _state == AVKeyValueStatusLoading;
  [_change unlock];
  if (!loading) return;
  [self _apxEnd:AVKeyValueStatusCancelled error:ApxMediaError(AVErrorOperationCancelled, @"Operation Cancelled", @"The loading was cancelled.")];
  ApxMediaSource *source;
  ApxReading *reading;
  @synchronized(self) {
    source = _source;
    reading = _reading;
  }
  [source cancel];
  [reading cancel];
}
- (void)_apxBegin {
  ApxReading *r = [ApxReading new];
  r->_asset = self;
  r->_source = self._apxOpen;
  __weak AVURLAsset *weak = self;
  if (self._apxServes) r->_source->_hears = ^(ApxRequest *one) { [weak _apxNote:one]; };
  @synchronized(self) {
    _source = r->_source;
    _reading = r;
  }
  [_change lock];
  BOOL loading = _state == AVKeyValueStatusLoading;
  [_change unlock];
  if (loading) apx_worker(readAsset, (void *)CFBridgingRetain(r));
}
static void readAsset(void *context) {
  ApxReading *r = CFBridgingRelease(context);
  @autoreleasepool {
    NSError *error;
    @try {
      error = [r->_source open] ? [r read] : r->_source->_error ?: cannotOpen(NO);
    } @catch (NSException *e) {
      error = ApxMediaRaised(e);
    }
    [r->_source close];
    AVURLAsset *asset = r->_asset;
    if (!error && r->_media) error = [asset _apxForbids:r->_media];
    if (!error) [asset _apxTake:r];
    [asset _apxEnd:error ? AVKeyValueStatusFailed : AVKeyValueStatusLoaded error:error];
  }
}
// What the app wants of films whose samples are in other files. Those on servers are never followed, nor any from there.
- (NSError *)_apxForbids:(const ApxMedia *)m {
  id value = _options[AVURLAssetReferenceRestrictionsKey] ?: _options[AVMovieReferenceRestrictionsKey];
  NSUInteger not = [value isKindOfClass:NSNumber.class] ? [value unsignedIntegerValue] : 0;
  for (int i = 0; i < m->count && not; i++) {
    if (!m->tracks[i].elsewhere) continue;
    NSURL *other = [NSURL URLWithString:@(m->tracks[i].elsewhere) ?: @"" relativeToURL:_URL].absoluteURL;
    BOOL here = _URL.isFileURL, there = other.isFileURL;
    if ((here && there && not & AVAssetReferenceRestrictionForbidLocalReferenceToLocal) || (here && !there && not & AVAssetReferenceRestrictionForbidLocalReferenceToRemote) ||
        (!here && there && not & AVAssetReferenceRestrictionForbidRemoteReferenceToLocal) ||
        (!here && !there && not & AVAssetReferenceRestrictionForbidCrossSiteReference && ![other.host isEqual:_URL.host]))
      return ApxMediaError(AVErrorOperationNotAllowed, @"Cannot Open", @"The file refers to media that it may not refer to.");
  }
  return nil;
}
- (void)_apxTake:(ApxReading *)r {
  [_change lock];
  BOOL loading = _state == AVKeyValueStatusLoading;
  [_change unlock];
  if (!loading) return;
  const ApxMedia *m = r->_media;
  NSMutableArray *tracks = [NSMutableArray array];
  for (int i = 0; m && i < m->count; i++) [tracks addObject:[[self._apxKind alloc] _initApxWithAsset:self track:m->tracks + i scale:r->_length.timescale]];
  if (r->_stream) [tracks addObjectsFromArray:r->_tracks];
  else if (!m) [tracks addObject:[[AVAssetTrack alloc] _initApxWithAsset:self track:&r->_only scale:(int32_t)r->_only.timescale]];
  _duration = r->_length;
  _metadata = r->_metadata;
  if (m) {
    _extends = m->fragmented != 0, _pieces = m->pieces != 0, _rate = (float)m->rate, _volume = (float)m->volume;
    _turn = CGAffineTransformMake(m->matrix[0], m->matrix[1], m->matrix[2], m->matrix[3], m->matrix[4], m->matrix[5]);
  }
  for (AVAssetTrack *t in tracks) t->_url = _URL;
  _tracks = tracks;
  if (!r->_source->_live) [self _apxJudge];
}
// Whether it plays. UNDOCUMENTED: that a film with a sound of an unknown kind does, without that sound, and which errors the others have.
- (void)_apxJudge {
  int fine = 0;
  for (AVAssetTrack *t in _tracks) {
    BOOL seen = [t.mediaType isEqual:AVMediaTypeVideo], heard = [t.mediaType isEqual:AVMediaTypeAudio];
    if (!seen && !heard) continue;
    if (t._apxEncrypted) {
      apx_gap("AVFoundation: protected media (no FairPlay and no other keys)");
      _problem = ApxMediaError(AVErrorContentIsProtected, @"Cannot Open", @"This content is protected.");
      return;
    }
    if (t.isPlayable) {
      fine++;
      continue;
    }
    apx_gap([NSString stringWithFormat:@"AVFoundation: %s of the kind '%@'", seen ? "video" : "sound", t._apxCodec].UTF8String);
    if (seen) _problem = ApxMediaError(AVErrorDecoderNotFound, @"Cannot Decode", @"The decoder required for this media cannot be found.");
  }
  if (!fine && !_problem) _problem = ApxMediaError(AVErrorDecoderNotFound, @"Cannot Decode", @"The decoder required for this media cannot be found.");
}
@end
