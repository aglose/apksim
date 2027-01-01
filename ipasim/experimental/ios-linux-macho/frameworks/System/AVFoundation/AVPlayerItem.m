// What a player plays. Each item has a clock of its own; the item knows where it is, its player says when it moves.
#import "Film.h"
#import "Stream.h"
#import "SoundReader.h"
#import "Metrics.h"
#import "Subtitles.h"
#import "SoundOutput.h"

#define K(type, name) type const name = @ #name;
K(NSNotificationName, AVPlayerItemTimeJumpedNotification)
K(NSNotificationName, AVPlayerItemDidPlayToEndTimeNotification)
K(NSNotificationName, AVPlayerItemFailedToPlayToEndTimeNotification)
K(NSNotificationName, AVPlayerItemPlaybackStalledNotification)
K(NSNotificationName, AVPlayerItemNewAccessLogEntryNotification)
K(NSNotificationName, AVPlayerItemNewErrorLogEntryNotification)
K(NSString *, AVPlayerItemFailedToPlayToEndTimeErrorKey)

enum { FINE = 1000000000 };              // the timescale of a time between two samples
static const double SEEK_SECONDS = 0.03;  // UNDOCUMENTED: a seek is never over at once; how long it takes depends on the film

// One forward stretch of the item's clock. All I/O and sample conversion is off
// the main thread. A pause or seek cancels the source and retires its output
// before the next stretch on this item's serial queue can open the device.
@interface ApxPlaybackSound : NSObject {
 @package
  ApxTrackSamples *_file;   // of a film in a file, or
  ApxStreamSound *_stream;  // of a stream
  ApxStream *_beside;       // the rendition that has it, if it is not in the variant
  __weak AVPlayer *_player;
  double _from, _until, _when, _rate;
  _Atomic int _stopped;
  NSArray<ApxTrackSamples *> *_files;  // instead of _file: several tracks at once, or one whose volume changes
  NSArray *_volumes;                   // of each of them, AVAudioMixInputParameters or NSNull
}
- (void)play;
- (void)stop;
@end
@implementation ApxPlaybackSound
- (void)stop {
  _stopped = 1;
  [_file cancel];
  [_stream cancel];
  for (ApxTrackSamples *f in _files) [f cancel];
}
- (ApxSoundSource)mixed {
  AudioStreamBasicDescription format = {.mSampleRate = 48000 / _rate, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagIsPacked | kAudioFormatFlagIsFloat,
    .mBytesPerPacket = 8, .mFramesPerPacket = 1, .mBytesPerFrame = 8, .mChannelsPerFrame = 2, .mBitsPerChannel = 32};
  NSMutableArray<ApxSoundLine *> *lines = [NSMutableArray array];
  NSMutableArray *volumes = [NSMutableArray array];
  for (NSUInteger i = 0; i < _files.count; i++) {  // one that cannot be read is left out
    if (_stopped) return nil;
    if (![_files[i] open]) continue;
    ApxSoundLine *line = [[ApxSoundLine alloc] initWithSamples:_files[i] from:_from until:_until format:&format];
    if (!line || line->_error) continue;
    [lines addObject:line];
    [volumes addObject:_volumes[i]];
  }
  if (!lines.count) return nil;
  double from = _from, rate = _rate;
  __block double given = 0;
  NSMutableData *one = [NSMutableData data], *all = [NSMutableData data];
  return ^UInt32(int16_t *samples, UInt32 most, BOOL *failed) {
    one.length = all.length = most * 2 * sizeof(float);
    float *sum = all.mutableBytes, *some = one.mutableBytes;
    memset(sum, 0, all.length);
    UInt32 longest = 0;
    for (NSUInteger i = 0; i < lines.count; i++) {
      AudioBufferList buffers = {.mNumberBuffers = 1, .mBuffers = {{2, most * 8, some}}};
      UInt32 n = [lines[i] give:most to:&buffers at:0];
      longest = MAX(longest, n);
      AVAudioMixInputParameters *volume = volumes[i] == NSNull.null ? nil : volumes[i];
      for (UInt32 f = 0; f < n; f += 48) {  // a millisecond at a time
        float gain = volume ? [volume _apxVolumeAt:from + (given + f) / 48000 * rate] : 1;
        for (UInt32 k = f * 2; k < MIN(n, f + 48) * 2; k++) sum[k] += some[k] * gain;
      }
    }
    given += longest;
    for (UInt32 k = 0; k < longest * 2; k++) samples[k] = (int16_t)lrintf(MAX(-32768, MIN(32767, sum[k] * 32768)));
    return longest;
  };
}
- (ApxSoundSource)source {  // nil: there is nothing to play
  ApxStreamSound *stream = _stream;
  if (stream && _beside && !_beside.ready) return nil;
  if (stream) return ^UInt32(int16_t *samples, UInt32 most, BOOL *failed) { return [stream give:samples most:most failed:failed]; };
  if (_files) return [self mixed];
  if (![_file open] || _stopped) return nil;
  // A changed speed changes pitch too. Resample to the number of output
  // frames per media second, then send them to the fixed 48 kHz device.
  AudioStreamBasicDescription format = {.mSampleRate = 48000 / _rate, .mFormatID = kAudioFormatLinearPCM,
    .mFormatFlags = kAudioFormatFlagIsPacked | kAudioFormatFlagIsSignedInteger, .mBytesPerPacket = 4,
    .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = 2, .mBitsPerChannel = 16};
  ApxSoundLine *line = [[ApxSoundLine alloc] initWithSamples:_file from:_from until:_until format:&format];
  if (!line || line->_error) return nil;
  return ^UInt32(int16_t *samples, UInt32 most, BOOL *failed) {
    AudioBufferList buffers = {.mNumberBuffers = 1, .mBuffers = {{2, most * 4, samples}}};
    UInt32 n = [line give:most to:&buffers at:0];
    if (!n) *failed = line->_error != nil;
    return n;
  };
}
- (void)play {
  @try {
    ApxSoundSource source = _stopped ? nil : [self source];
    if (!source || _stopped) return;
    __weak AVPlayer *player = _player;
    ApxSoundPlay(_when, &_stopped, source, ^float { return player._apxGain; });
  } @catch (NSException *e) {
    apx_gap("AVPlayer: cannot read the sound of a film");
  }
}
@end

@implementation AVPlayerItemTrack {
  __weak AVPlayerItem *_item;
}
@synthesize enabled = _enabled;
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
  return ![key isEqual:@"enabled"] && [super automaticallyNotifiesObserversForKey:key];
}
- (void)willChangeValueForKey:(NSString *)key {
  [super willChangeValueForKey:key];
  if (key) apx_av_change(self, key.UTF8String, YES);
}
- (void)didChangeValueForKey:(NSString *)key {
  if (key) apx_av_change(self, key.UTF8String, NO);
  [super didChangeValueForKey:key];
}
- (BOOL)isEnabled { apx_av_access(self, "enabled"); return _enabled; }
- (void)setEnabled:(BOOL)enabled { SET_KEY(self, "enabled", _enabled = enabled); }
- (instancetype)_initApxWithTrack:(AVAssetTrack *)track item:(AVPlayerItem *)item {
  if ((self = [super init])) {
    apx_av_note_playback_object();
    _assetTrack = track;
    _item = item;
    _enabled = track.isEnabled;
  }
  return self;
}
// UNDOCUMENTED: how it is measured. Here it is the film's own, while pictures come.
- (float)currentVideoFrameRate {
  apx_av_access(self, "currentVideoFrameRate");
  AVPlayerItem *item = _item;
  if (!item) return 0;
  ApxFilmScreen *screen;
  @synchronized(item) {
    screen = item->_screen;
  }
  return screen && !screen.failed && item._apxRuns ? _assetTrack.nominalFrameRate : 0;
}
@end

@implementation AVPlayerItem {
  AVMutableMediaSelection *_selection;
  double _runs;      // since when it runs, 0 when it stands
  BOOL _firstPlayed, _rateAsked;
  BOOL _unseen;  // there is no decoder for its pictures
  ApxPlaybackSound *_sound;
  dispatch_queue_t _soundQueue, _variantQueue;
  ApxTexts *_texts;
  BOOL _textsLooked;  // whether one was chosen
  ApxComposedFilm *_composed;  // what _screen shows, when it is not simply the film
}
@synthesize status = _status, error = _error, tracks = _tracks, duration = _duration,
            presentationSize = _presentationSize, loadedTimeRanges = _loadedTimeRanges,
            seekableTimeRanges = _seekableTimeRanges, playbackLikelyToKeepUp = _playbackLikelyToKeepUp,
            playbackBufferFull = _playbackBufferFull, playbackBufferEmpty = _playbackBufferEmpty;
- (void)willChangeValueForKey:(NSString *)key {
  [super willChangeValueForKey:key];
  if (key) apx_av_change(self, key.UTF8String, YES);
}
- (void)didChangeValueForKey:(NSString *)key {
  if (key) apx_av_change(self, key.UTF8String, NO);
  [super didChangeValueForKey:key];
}
- (AVPlayerItemStatus)status { apx_av_access(self, "status"); return _status; }
- (NSError *)error { apx_av_access(self, "error"); return _error; }
- (NSArray<AVPlayerItemTrack *> *)tracks { apx_av_access(self, "tracks"); return _tracks; }
- (CMTime)duration { apx_av_access(self, "duration"); return _duration; }
- (CGSize)presentationSize { apx_av_access(self, "presentationSize"); return _presentationSize; }
- (NSArray<NSValue *> *)loadedTimeRanges { apx_av_access(self, "loadedTimeRanges"); return _loadedTimeRanges; }
- (NSArray<NSValue *> *)seekableTimeRanges { apx_av_access(self, "seekableTimeRanges"); return _seekableTimeRanges; }
- (BOOL)isPlaybackLikelyToKeepUp { apx_av_access(self, "playbackLikelyToKeepUp"); return _playbackLikelyToKeepUp; }
- (BOOL)isPlaybackBufferFull { apx_av_access(self, "playbackBufferFull"); return _playbackBufferFull; }
- (BOOL)isPlaybackBufferEmpty { apx_av_access(self, "playbackBufferEmpty"); return _playbackBufferEmpty; }
- (ApxTeller *)_apxTeller {
  @synchronized(self) {
    if (!_log) _log = [[ApxItemLog alloc] initFor:self];
    return _log;
  }
}
- (void)_apxHeard { [_log take]; }
- (double)_apxRanFor {
  @synchronized(self) { return _runs ? MAX(0, apx_now() - _runs) : 0; }
}
- (void)_apxLeft {
  [_log rate:0];
  [_log leaves];
}
// The clock stops and starts again for a seek, for another sound, for a stall: the rate that it has when the main thread comes back is what counts.
- (void)_apxLookRate {
  if (_rateAsked || !_log) return;
  _rateAsked = YES;
  ApxOnMain(^{
    self->_rateAsked = NO;
    if (!self->_seeking && !self->_stalled) [self->_log rate:self->_speed];
  });
}
- (AVPlayerItemAccessLog *)accessLog { return [_log accessLog]; }
- (AVPlayerItemErrorLog *)errorLog { return [_log errorLog]; }
- (void)setExternalMetadata:(NSArray *)metadata {
  _externalMetadata = [metadata copy] ?: @[];
}
- (AVMediaSelection *)currentMediaSelection { return [_selection copy]; }
- (void)_apxSelectIn:(AVMediaSelectionGroup *)group by:(void (^)(AVMutableMediaSelection *))change {
  AVMediaSelectionOption *before = [_selection selectedMediaOptionInMediaSelectionGroup:group];
  change(_selection);
  AVMediaSelectionOption *after = [_selection selectedMediaOptionInMediaSelectionGroup:group];
  if (before == after || [before isEqual:after]) return;
  ApxOnMainNow(^{
    if ([after ?: before hasMediaCharacteristic:AVMediaCharacteristicAudible]) {
      [self _apxSoundAnew];
    } else {
      [self _apxDropTexts];
      [self _apxCame];
    }
  });
  [[NSNotificationCenter defaultCenter] postNotificationName:AVPlayerItemMediaSelectionDidChangeNotification object:self];
}
- (AVMediaSelectionOption *)_apxChosen:(AVMediaCharacteristic)c {  // of a loaded asset; nil: nothing, or there is nothing to choose
  AVMediaSelectionGroup *group = [_asset mediaSelectionGroupForMediaCharacteristic:c];
  AVMediaSelectionOption *one = group ? [_selection selectedMediaOptionInMediaSelectionGroup:group] : nil;
  if (!one || [group.options containsObject:one]) return one;
  // Another variant of a stream has renditions of its own: the one with the same name.
  for (AVMediaSelectionOption *o in group.options) if ([o.displayName isEqual:one.displayName]) return o;
  return group.defaultOption;
}
static AVMediaSelectionOption *preferred(AVMediaSelectionGroup *group, AVPlayerMediaSelectionCriteria *wish) {  // nil: they say nothing
  if (!wish) return nil;
  NSArray<AVMediaSelectionOption *> *left = group.options;
  if (wish.principalMediaCharacteristics.count) left = [AVMediaSelectionGroup mediaSelectionOptionsFromArray:left withMediaCharacteristics:wish.principalMediaCharacteristics];
  if (wish.preferredLanguages.count) {
    left = [AVMediaSelectionGroup mediaSelectionOptionsFromArray:left filteredAndSortedAccordingToPreferredLanguages:wish.preferredLanguages];
    NSString *best = left.firstObject.extendedLanguageTag;  // the characteristics choose only among those of the best language
    left = [left filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AVMediaSelectionOption *o, id more) { return best == o.extendedLanguageTag || [best isEqual:o.extendedLanguageTag]; }]];
  } else if (!wish.preferredMediaCharacteristics.count && !wish.principalMediaCharacteristics.count) {
    return nil;
  }
  AVMediaSelectionOption *first = nil;
  NSUInteger most = 0;
  for (AVMediaSelectionOption *o in left) {
    NSUInteger n = 0;
    for (AVMediaCharacteristic wanted in wish.preferredMediaCharacteristics) n += [o hasMediaCharacteristic:wanted];
    if (!first || n > most) first = o, most = n;
  }
  return first;
}
- (void)_apxCriteria {
  AVPlayer *player = _player;
  if (!player || (!self._apxReady && _asset->_state != AVKeyValueStatusLoaded)) return;
  for (AVMediaCharacteristic c in @[ AVMediaCharacteristicAudible, AVMediaCharacteristicLegible ]) {
    AVMediaSelectionGroup *group = [_asset mediaSelectionGroupForMediaCharacteristic:c];
    if (!group) continue;
    AVMediaSelectionOption *one = player.appliesMediaSelectionCriteriaAutomatically ? preferred(group, [player mediaSelectionCriteriaForMediaCharacteristic:c]) : nil;
    [self _apxSelectIn:group by:^(AVMutableMediaSelection *s) { [s _apxAutomatic:one in:group]; }];
  }
}
- (void)_apxSoundAnew {  // the same place with another sound
  double speed;
  @synchronized(self) { speed = _speed; }
  if (!speed) return;
  double now = apx_now();
  [self _apxRun:0 from:now];
  [self _apxRun:speed from:now];
}

// ---- Subtitles ----
- (ApxTexts *)_apxTextsNow {
  if (!self._apxReady) return nil;
  @synchronized(self) {
    if (_textsLooked) return _texts;
    _textsLooked = YES;
    AVMediaSelectionOption *one = [self _apxChosen:AVMediaCharacteristicLegible];
    if (!one) return nil;
    __weak AVPlayerItem *weak = self;
    dispatch_block_t changed = ^{ ApxOnMain(^{ [weak _apxCame]; }); };
    ApxRendition *r = one._apxRendition;
    _texts = r ? [[ApxTexts alloc] initWithRendition:r->_stream of:_asset._apxStream asset:_asset changed:changed] : [[ApxTexts alloc] initWithAsset:_asset track:one._apxTrack changed:changed];
    return _texts;
  }
}
- (NSArray<ApxCue *> *)_apxTexts {
  for (AVPlayerItemOutput *o in self.outputs) if (o.suppressesPlayerRendering && [o isKindOfClass:AVPlayerItemLegibleOutput.class]) return nil;
  return [self._apxTextsNow cuesAt:self._apxPlace];
}
- (NSArray<ApxCue *> *)_apxTextsAt:(double)seconds { return [self._apxTextsNow cuesAt:seconds]; }
- (void)_apxClock:(double *)place speed:(double *)speed {
  @synchronized(self) { *place = self._apxPlace, *speed = _speed; }
}
- (BOOL)_apxTextsWork {
  @synchronized(self) {
    return _texts.works;
  }
}
- (void)_apxDropTexts {
  @synchronized(self) {
    [_texts stop];
    _texts = nil;
    _textsLooked = NO;
  }
}

// ---- Which variant of a stream ----
// UNDOCUMENTED: how soon another one comes, and that the limits for expensive networks never count: there is no such network here.
- (void)setPreferredPeakBitRate:(double)rate {
  _preferredPeakBitRate = rate;
  [self _apxLimit];
}
- (void)setPreferredMaximumResolution:(CGSize)size {
  _preferredMaximumResolution = size;
  [self _apxLimit];
}
- (void)_apxLimit {
  double peak = _preferredPeakBitRate;
  CGSize size = _preferredMaximumResolution;
  [_asset _apxWithin:peak size:size];
  if (!self._apxReady) return;
  ApxStream *s = _asset._apxStream;
  if (!s) return;
  __weak AVPlayerItem *weak = self;
  if (!_variantQueue) _variantQueue = dispatch_queue_create("apksim.stream.variant", NULL);
  dispatch_async(_variantQueue, ^{
    AVAssetVariant *before = s.present;
    NSDate *date = [NSDate date];
    if ([s within:peak size:size]) ApxOnMain(^{
      AVPlayerItem *item = weak;
      if (item) [item->_log variant:before since:date];
      [item _apxOtherVariant];
    });
  });
}
- (void)_apxOtherVariant {
  ApxStream *s = _asset._apxStream;
  [self _apxDropScreen];
  [self _apxSoundAnew];
  if (s->_size.width > 0 && !CGSizeEqualToSize(s->_size, _presentationSize)) SET_KEY(self, "presentationSize", _presentationSize = s->_size);
  [_player _apxItemChanged:self];
  [self _apxCame];
  if (s->_peak >= 0) [[NSNotificationCenter defaultCenter] postNotificationName:AVPlayerItemNewAccessLogEntryNotification object:self];
}
- (void)selectMediaOption:(AVMediaSelectionOption *)option inMediaSelectionGroup:(AVMediaSelectionGroup *)group {
  [self _apxSelectIn:group by:^(AVMutableMediaSelection *s) { [s selectMediaOption:option inMediaSelectionGroup:group]; }];
}
// Takes back what an app has chosen, when its player chooses by itself. What the player's criteria say, else the default of the film.
- (void)selectMediaOptionAutomaticallyInMediaSelectionGroup:(AVMediaSelectionGroup *)group {
  if (!_player.appliesMediaSelectionCriteriaAutomatically) return;
  [self _apxSelectIn:group by:^(AVMutableMediaSelection *s) { [s _apxForgetGroup:group]; }];
}
+ (instancetype)playerItemWithURL:(NSURL *)url { return [[self alloc] initWithURL:url]; }
+ (instancetype)playerItemWithAsset:(AVAsset *)asset { return [[self alloc] initWithAsset:asset]; }
+ (instancetype)playerItemWithAsset:(AVAsset *)asset automaticallyLoadedAssetKeys:(NSArray *)keys {
  return [[self alloc] initWithAsset:asset automaticallyLoadedAssetKeys:keys];
}
- (instancetype)initWithURL:(NSURL *)url { return [self initWithAsset:[AVAsset assetWithURL:url]]; }
- (instancetype)initWithAsset:(AVAsset *)asset {
  return [self initWithAsset:asset automaticallyLoadedAssetKeys:@[ @"duration" ]];
}
- (instancetype)initWithAsset:(AVAsset *)asset automaticallyLoadedAssetKeys:(NSArray *)keys {
  if (!asset)
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVPlayerItem initWithAsset:automaticallyLoadedAssetKeys:]: invalid parameter not satisfying: asset"];
  if ((self = [super init])) {
    apx_av_note_playback_object();
    _asset = asset;
    _selection = [[AVMutableMediaSelection alloc] _initApxWithAsset:asset];
    _externalMetadata = @[];
    _automaticallyLoadedAssetKeys = [keys copy] ?: @[];
    _tracks = @[];
    _duration = kCMTimeIndefinite;
    _loadedTimeRanges = _seekableTimeRanges = @[];
    _playbackBufferEmpty = YES;
    _exact = kCMTimeZero;
    _forwardPlaybackEndTime = _reversePlaybackEndTime = kCMTimeInvalid;
    _audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmTimeDomain;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {  // what an app has set, not how far it got
  AVPlayerItem *i = [[[self class] alloc] initWithAsset:_asset automaticallyLoadedAssetKeys:_automaticallyLoadedAssetKeys];
  i->_forwardPlaybackEndTime = _forwardPlaybackEndTime;
  i->_reversePlaybackEndTime = _reversePlaybackEndTime;
  i->_preferredForwardBufferDuration = _preferredForwardBufferDuration;
  i->_canUseNetworkResourcesForLiveStreamingWhilePaused = _canUseNetworkResourcesForLiveStreamingWhilePaused;
  i->_preferredPeakBitRate = _preferredPeakBitRate;
  i->_preferredPeakBitRateForExpensiveNetworks = _preferredPeakBitRateForExpensiveNetworks;
  i->_preferredMaximumResolution = _preferredMaximumResolution;
  i->_preferredMaximumResolutionForExpensiveNetworks = _preferredMaximumResolutionForExpensiveNetworks;
  i->_externalMetadata = _externalMetadata;
  i->_audioTimePitchAlgorithm = _audioTimePitchAlgorithm;
  i->_audioMix = _audioMix;
  i->_videoComposition = _videoComposition;
  i->_seekingWaitsForVideoCompositionRendering = _seekingWaitsForVideoCompositionRendering;
  return i;
}

- (void)dealloc {
  [_screen stop];
  [_sound stop];
  [_texts stop];
  [self _apxDropSeek];
}

// ---- Pictures ----
- (void)setAudioMix:(AVAudioMix *)mix {
  _audioMix = [mix copy];
  ApxOnMainNow(^{ [self _apxSoundAnew]; });
}
// The pictures are made anew, also when only a part of the composition is another one: an app sets it again to say so.
- (void)setVideoComposition:(AVVideoComposition *)composition {
  @synchronized(self) {
    _videoComposition = [composition copy];
    _unseen = NO;
  }
  ApxOnMainNow(^{
    if (!self._apxReady) return;
    [self _apxDropScreen];
    CGSize size = self._apxShownSize;
    if (!CGSizeEqualToSize(size, self->_presentationSize)) SET_KEY(self, "presentationSize", self->_presentationSize = size);
    [self->_player _apxItemChanged:self];
    [self->_player _apxCoverChanged:self];
    [self _apxCame];
  });
}
- (id<AVVideoCompositing>)customVideoCompositor {
  @synchronized(self) {
    return _composed.compositor;
  }
}
- (CGSize)_apxShownSize { return _videoComposition ? _videoComposition.renderSize.width > 0 ? _videoComposition.renderSize : ApxRenderedSize(_videoComposition, _asset) : _asset._apxPictureSize; }
- (CGSize)_apxOwnSize { return _videoComposition ? self._apxShownSize : _asset._apxPicture.naturalSize; }
- (CGAffineTransform)_apxTurn { return _videoComposition ? CGAffineTransformIdentity : _asset._apxPicture.preferredTransform; }
- (ApxFilmScreen *)_apxScreen {
  @synchronized(self) {
    AVAssetTrack *track = self._apxReady ? _asset._apxPicture : nil;
    if (_screen || !track || _unseen) return _screen;
    ApxStream *stream = _asset._apxStream;
    _composed = nil;
    if (!stream && (_videoComposition || _asset._apxComposed)) {
      NSArray *tracks = _videoComposition ? [_asset tracksWithMediaType:AVMediaTypeVideo] : @[ track ];
      _composed = [[ApxComposedFilm alloc] initWithAsset:_asset tracks:tracks composition:_videoComposition];
    }
    id<ApxPictures> film = _composed ? _composed : stream ? (id)[[ApxStreamFilm alloc] initWithStream:stream asset:_asset track:track] : (id)[[ApxFilm alloc] initWithAsset:_asset track:track];
    _unseen = !film;
    __weak AVPlayerItem *weak = self;
    if (film) _screen = [[ApxFilmScreen alloc] initWithFilm:film changed:^{ ApxOnMain(^{ [weak _apxCame]; }); }];
    return _screen;
  }
}
- (void)_apxCame {
  [_player _apxSees:self];
  for (AVPlayerItemOutput *o in self.outputs) if ([o isKindOfClass:AVPlayerItemVideoOutput.class]) [(AVPlayerItemVideoOutput *)o _apxCame];
}
- (void)_apxDropScreen {
  @synchronized(self) {
    [_screen stop];
    _screen = nil;
    _composed = nil;
  }
}
- (NSArray *)outputs {
  @synchronized(self) {
    return [_outputs copy] ?: @[];
  }
}
- (void)addOutput:(AVPlayerItemOutput *)output {
  @synchronized(self) {
    if (!_outputs) _outputs = [NSMutableArray array];
    if (!output || [_outputs containsObject:output]) return;
    [_outputs addObject:output];
  }
  [output _apxGoesTo:self];
  if (output.suppressesPlayerRendering) [self _apxCoverChanged];
}
- (void)removeOutput:(AVPlayerItemOutput *)output {
  @synchronized(self) {
    if (![_outputs containsObject:output]) return;
    [_outputs removeObject:output];
  }
  [output _apxGoesTo:nil];
  if (output.suppressesPlayerRendering) [self _apxCoverChanged];
}
- (void)_apxCoverChanged {  // the layers are drawn anew, with the film or without
  ApxOnMain(^{ [self->_player _apxCoverChanged:self]; });
}
- (BOOL)_apxCovered {
  for (AVPlayerItemOutput *o in self.outputs) if (o.suppressesPlayerRendering && [o isKindOfClass:AVPlayerItemVideoOutput.class]) return YES;
  return NO;
}

// ---- Getting ready ----
- (void)_apxPrepare {
  BOOL before;
  @synchronized(self) {
    before = _loading;
    _loading = YES;
  }
  if (before) {  // by another player: this one has not heard of it
    if (_status != AVPlayerItemStatusUnknown) ApxOnMain(^{ [self->_player _apxGotReady]; });
    return;
  }
  AVAsset *asset = _asset;
  [(ApxItemLog *)self._apxTeller begins];
  [asset _apxTells:self];
  if (_preferredPeakBitRate > 0 || _preferredMaximumResolution.width > 0) [asset _apxWithin:_preferredPeakBitRate size:_preferredMaximumResolution];
  __weak AVPlayerItem *weak = self;
  [asset _apxLoad:^{ ApxOnMain(^{ [weak _apxLoaded]; }); }];
}
// UNDOCUMENTED: the order of these. An app that hears of the status finds everything else in place.
#define SET(key, field, value) SET_KEY(self, key, field = value)
- (void)_apxLoaded {
  AVPlayer *player = _player;
  NSError *wrong = _asset->_state == AVKeyValueStatusLoaded ? _asset->_problem : _asset->_error;
  [player _apxGotReady];
  if (wrong) {
    [_log failed:wrong];
    SET("error", _error, wrong);
    SET("status", _status, AVPlayerItemStatusFailed);
    void (^sought)(BOOL) = _sought;
    _sought = nil;
    if (sought) sought(NO);
    [player _apxItemChanged:self];
    return;
  }
  NSMutableArray *tracks = [NSMutableArray array];
  for (AVAssetTrack *t in _asset->_tracks) [tracks addObject:[[AVPlayerItemTrack alloc] _initApxWithTrack:t item:self]];
  ApxStream *stream = _asset._apxStream;
  CMTime length = stream.ended ? CMTimeMakeWithSeconds(stream.until, 90000) : _asset.duration;  // it may have ended since the asset was read
  BOOL known = CMTIME_IS_NUMERIC(length);  // what has no length is over at once, only what is endless goes on
  NSArray *ranges = known && !stream ? @[ [NSValue valueWithCMTimeRange:CMTimeRangeMake(kCMTimeZero, length)] ] : self._apxWindow;
  SET("tracks", _tracks, tracks);
  SET("duration", _duration, known ? length : kCMTimeIndefinite);
  SET("presentationSize", _presentationSize, self._apxShownSize);
  SET("seekableTimeRanges", _seekableTimeRanges, ranges);
  SET("loadedTimeRanges", _loadedTimeRanges, ranges);
  SET("playbackBufferEmpty", _playbackBufferEmpty, NO);
  SET("playbackBufferFull", _playbackBufferFull, YES);
  SET("playbackLikelyToKeepUp", _playbackLikelyToKeepUp, YES);
  [_log ready];
  if (_place > self._apxEnd) [self _apxPut:_place exactly:_duration];
  _stalled = NO;
  double begin = stream ? stream.begin : 0;
  if (begin > 0 && !_sought && !_place) [self _apxPut:begin exactly:CMTimeMakeWithSeconds(begin, FINE)];
  [self _apxCriteria];
  SET("status", _status, AVPlayerItemStatusReadyToPlay);
  if (stream) [self _apxLimit];  // what was set after the stream had begun to load
  if (_sought && !_seeking) {  // a seek that was asked for before
    void (^sought)(BOOL) = _sought;
    _sought = nil;
    [self _apxSeek:_exact done:sought];
  }
  [player _apxItemChanged:self];
  [self _apxFollow];
  [self _apxCollect];
  for (AVPlayerItemOutput *o in self.outputs) if ([o isKindOfClass:AVPlayerItemVideoOutput.class]) [(AVPlayerItemVideoOutput *)o _apxLook];
}
// ---- Streams that still grow ----
- (NSArray *)_apxWindow {  // UNDOCUMENTED: from which time on a stream counts that still grows. Here from the beginning of the first playlist
  ApxStream *s = _asset._apxStream;
  if (!s) return @[];
  double from = s.from;
  return @[ [NSValue valueWithCMTimeRange:CMTimeRangeMake(CMTimeMakeWithSeconds(from, 90000), CMTimeMakeWithSeconds(s.until - from, 90000))] ];
}
- (void)_apxFollow {  // RFC 8216, 6.3.4: the playlist is read again after the length of a segment
  ApxStream *s = _asset._apxStream;
  if (!s || s.ended) return;
  __weak AVPlayerItem *weak = self;
  ApxAfter(MAX(0.5, s->_target), ^{
    if (!weak) return;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      if (![s refresh]) apx_log("a stream's playlist could not be read again");
      ApxOnMain(^{ [weak _apxGrown]; });
    });
  });
}
- (void)_apxCollect {
  for (AVPlayerItemMetadataCollector *c in self.mediaDataCollectors) if ([c isKindOfClass:AVPlayerItemMetadataCollector.class]) [c _apxLook:self];
  [ApxInterstitials dates:self];
}
- (void)_apxGrown {
  ApxStream *s = _asset._apxStream;
  [self _apxCollect];
  NSArray *ranges = self._apxWindow;
  if (![ranges isEqual:_seekableTimeRanges]) {
    SET("seekableTimeRanges", _seekableTimeRanges, ranges);
    SET("loadedTimeRanges", _loadedTimeRanges, ranges);
  }
  if (_stalled && (s.ended || s.until >= _place + MIN(1, s->_target / 2))) {  // UNDOCUMENTED: how much is enough to go on
    _stalled = NO;
    SET("playbackBufferEmpty", _playbackBufferEmpty, NO);
    SET("playbackLikelyToKeepUp", _playbackLikelyToKeepUp, YES);
    [_log goesOn];
    [_player _apxItemChanged:self];
  }
  if (self._apxRuns) {
    [_player _apxItemLeaves:self];
    if ([self _apxCatchUp]) [_player _apxItem:self jumped:NO];
  }
  if (!s.ended) {
    [self _apxFollow];
    return;
  }
  @synchronized(self) {
    if (_speed) {  // its end is known from now on
      _place = self._apxPlace;
      _started = MAX(_started, apx_now());
    }
  }
  SET("duration", _duration, CMTimeMakeWithSeconds(s.until, 90000));
  [_player _apxItemChanged:self];
}
// The place of an item that stood for long may be gone from its stream: it goes on where the stream is now. UNDOCUMENTED: from which place on.
- (BOOL)_apxCatchUp {
  ApxStream *s = _asset._apxStream;
  if (!s || _sought || self._apxPlace >= s.from - 1e-3) return NO;
  double to = s.ended ? s.from : s.live;
  [self _apxRun:0 from:0];
  [self _apxPut:to exactly:CMTimeMakeWithSeconds(to, FINE)];
  [self._apxScreen jumped];
  [self _apxTellJump];
  return YES;
}
- (double)_apxShore {
  ApxStream *s = _asset._apxStream;
  return s && !s.ended ? s.until : INFINITY;
}
- (void)_apxStall {
  double shore = self._apxShore;
  [self _apxRun:0 from:0];
  if (_place > shore) [self _apxPut:shore exactly:CMTimeMakeWithSeconds(shore, FINE)];
  _stalled = YES;
  SET("playbackLikelyToKeepUp", _playbackLikelyToKeepUp, NO);
  [_log stalled:0];
  SET("playbackBufferEmpty", _playbackBufferEmpty, YES);
  [_player _apxItemChanged:self];
  [[NSNotificationCenter defaultCenter] postNotificationName:AVPlayerItemPlaybackStalledNotification object:self];
}
- (void)_apxTellJump {
  for (AVPlayerItemOutput *o in self.outputs) if ([o isKindOfClass:AVPlayerItemVideoOutput.class]) [(AVPlayerItemVideoOutput *)o _apxFlushed];
    else if ([o isKindOfClass:AVPlayerItemLegibleOutput.class]) [(AVPlayerItemLegibleOutput *)o _apxFlushed];
    else if ([o isKindOfClass:AVPlayerItemMetadataOutput.class]) [(AVPlayerItemMetadataOutput *)o _apxFlushed];
  ApxLayersFollow(self);
  [[NSNotificationCenter defaultCenter] postNotificationName:AVPlayerItemTimeJumpedNotification object:self];
}
- (BOOL)_apxReady { return _status == AVPlayerItemStatusReadyToPlay; }
// UNDOCUMENTED: which files play backwards. Here all of them do.
- (BOOL)canPlayFastForward { return self._apxReady; }
- (BOOL)canPlaySlowForward { return self._apxReady; }
- (BOOL)canPlayReverse { return self._apxReady && CMTIME_IS_NUMERIC(_duration); }
- (BOOL)canPlaySlowReverse { return self.canPlayReverse; }
- (BOOL)canPlayFastReverse { return self.canPlayReverse; }
- (BOOL)canStepForward { return self.canPlayReverse && _presentationSize.width > 0; }
- (BOOL)canStepBackward { return self.canStepForward; }

// ---- The clock ----
- (double)_apxFirst {
  return CMTIME_IS_NUMERIC(_reversePlaybackEndTime) ? MAX(0, CMTimeGetSeconds(_reversePlaybackEndTime)) : 0;
}
- (double)_apxEnd { return CMTIME_IS_NUMERIC(_duration) ? CMTimeGetSeconds(_duration) : INFINITY; }
- (double)_apxLast {
  double end = self._apxEnd;
  return CMTIME_IS_NUMERIC(_forwardPlaybackEndTime) ? MAX(0, MIN(end, CMTimeGetSeconds(_forwardPlaybackEndTime))) : end;
}
- (double)_apxPlace { return [self _apxPlaceAt:apx_now()]; }
- (BOOL)_apxRuns {
  @synchronized(self) {
    return _speed != 0;
  }
}
- (CMTime)_apxTimeAt:(double)when {
  @synchronized(self) {
    if (CMTIME_IS_NUMERIC(_exact)) return _exact;
    return CMTimeMakeWithSeconds([self _apxPlaceAt:when], FINE);
  }
}
- (double)_apxPlaceAt:(double)when {
  @synchronized(self) {
    if (!_speed) return _place;
    double place = _place + MAX(0, when - _started) * _speed;
    // Who starts behind the end that an app has set plays on to the real one.
    return _speed > 0 ? MIN(place, _place > self._apxLast ? self._apxEnd : self._apxLast) : MAX(place, _place < self._apxFirst ? 0 : self._apxFirst);
  }
}
- (double)_apxStop {  // where it will stop in the direction that it goes in
  @synchronized(self) {
    if (_speed < 0) return _place < self._apxFirst ? 0 : self._apxFirst;
    return _place > self._apxLast ? self._apxEnd : self._apxLast;
  }
}
- (BOOL)_apxAtEnd {  // of what is played forward from _place
  return _place >= (_place > self._apxLast ? self._apxEnd : self._apxLast);
}
- (void)_apxPut:(double)place exactly:(CMTime)time {
  @synchronized(self) {
    // UNDOCUMENTED: what becomes of a time outside the film. Here it is the nearest one in it.
    if (!(place >= 0)) place = 0, time = kCMTimeZero;
    if (place > self._apxEnd) place = self._apxEnd, time = _duration;
    _place = place;
    _started = apx_now();
    _exact = time;
    _ended = NO;
    _told = self._apxAtEnd;
  }
}
// All tracks of a composition sound at once; of any other film the one that is chosen, as without a mix.
- (void)_apxMix:(double)speed from:(double)place at:(double)when chosen:(AVMediaSelectionOption *)chosen {
  NSMutableArray *files = [NSMutableArray array], *volumes = [NSMutableArray array];
  for (AVPlayerItemTrack *t in _tracks) {
    if (![t.assetTrack.mediaType isEqual:AVMediaTypeAudio] || (chosen._apxTrack ? chosen._apxTrack != t.assetTrack : !t.enabled)) continue;
    ApxTrackSamples *file = [[ApxTrackSamples alloc] initWithAsset:_asset track:t.assetTrack];
    if (!file) continue;
    id volume = NSNull.null;
    for (AVAudioMixInputParameters *p in _audioMix.inputParameters) if (p.trackID == t.assetTrack.trackID) volume = p;
    [files addObject:file];
    [volumes addObject:volume];
    if (!_asset._apxComposed) break;
  }
  if (!files.count) return;
  if (speed < 0.125 || speed > 8) {
    apx_gap("AVPlayer: audio rate outside 1/8 to 8");
    return;
  }
  ApxPlaybackSound *sound = [ApxPlaybackSound new];
  sound->_files = files;
  sound->_volumes = volumes;
  sound->_player = _player;
  sound->_from = place;
  sound->_until = self._apxStop;
  sound->_when = when;
  sound->_rate = speed;
  _sound = sound;
  if (!_soundQueue) _soundQueue = dispatch_queue_create("apksim.film.audio", NULL);
  dispatch_async(_soundQueue, ^{ [sound play]; });
}
- (void)_apxRun:(double)speed from:(double)when {
  double ran = 0;
  BOOL first = NO;
  @synchronized(self) {
    if (speed == _speed) return;
    double place = self._apxPlace;
    if (speed) _exact = kCMTimeInvalid;
    else if (isfinite(self._apxEnd) && place == self._apxEnd) _exact = _duration;
    _place = place;
    _started = when;
    _speed = speed;
    [_sound stop];
    _sound = nil;
    if (speed > 0 && ApxSoundWanted() && isfinite(place)) {
      ApxStream *stream = _asset._apxStream;
      AVMediaSelectionOption *chosen = [self _apxChosen:AVMediaCharacteristicAudible];
      if (chosen._apxRendition) stream = chosen._apxRendition->_stream ?: stream;
      if (!stream && (_audioMix || _asset._apxComposed)) {
        [self _apxMix:speed from:place at:when chosen:chosen];
      } else {
      BOOL off = NO;  // an app has turned the sound off
      for (AVPlayerItemTrack *t in _tracks) off |= !t.enabled && [t.assetTrack.mediaType isEqual:AVMediaTypeAudio] && t.assetTrack.isEnabled;
      for (AVPlayerItemTrack *t in off ? @[] : _tracks) {
        if (![t.assetTrack.mediaType isEqual:AVMediaTypeAudio]) continue;
        if (chosen._apxTrack ? chosen._apxTrack != t.assetTrack : !t.enabled) continue;
        if (speed < 0.125 || speed > 8) { apx_gap("AVPlayer: audio rate outside 1/8 to 8"); break; }
        ApxPlaybackSound *sound = [ApxPlaybackSound new];
        if (stream) sound->_stream = [[ApxStreamSound alloc] initWithStream:stream asset:_asset from:place until:self._apxStop speed:speed];
        else sound->_file = [[ApxTrackSamples alloc] initWithAsset:_asset track:t.assetTrack];
        if (!sound->_file && !sound->_stream) break;
        sound->_player = _player;
        sound->_beside = stream != _asset._apxStream ? stream : nil;
        sound->_from = place;
        sound->_until = self._apxStop;
        sound->_when = when;
        sound->_rate = speed;
        _sound = sound;
        if (!_soundQueue) _soundQueue = dispatch_queue_create("apksim.film.audio", NULL);
        dispatch_async(_soundQueue, ^{ [sound play]; });
        break;
      }
      }
    }
    ApxLayersFollow(self);
    if (!self._apxAtEnd) _told = NO;
    ran = _runs ? MAX(0, apx_now() - _runs) : 0;
    _runs = speed ? when : 0;
    first = !_firstPlayed && speed;
    if (first) _firstPlayed = YES;
  }
  [_log stops:ran];
  if (speed) [_log plays];
  [self _apxLookRate];
  if (first && _asset._apxServes) ApxOnMain(^{ [[NSNotificationCenter defaultCenter] postNotificationName:AVPlayerItemNewAccessLogEntryNotification object:self]; });
}
- (CMTime)currentTime { return [self _apxTimeAt:apx_now()]; }
- (NSDate *)currentDate {
  ApxStream *s = self._apxReady ? _asset._apxStream : nil;
  double date = s ? [s dateAt:self._apxPlace] : NAN;
  return isnan(date) ? nil : [NSDate dateWithTimeIntervalSince1970:date];
}
// Where it is does not change with where it will stop: what has been played so far is settled before that, by the old times.
- (void)_apxStopAt:(CMTime)time forward:(BOOL)forward {
  @synchronized(self) {
    if (_speed) {
      _place = self._apxPlace;
      _started = MAX(_started, apx_now());  // it may still wait for its time to start
    }
    if (forward) _forwardPlaybackEndTime = time;
    else _reversePlaybackEndTime = time;
    if (!self._apxAtEnd) _told = NO;
    if (_speed < 0 ? _place > self._apxStop : !self._apxAtEnd) _ended = NO;
  }
  ApxOnMainNow(^{ [self->_player _apxItemChanged:self]; });
}
- (void)setForwardPlaybackEndTime:(CMTime)time { [self _apxStopAt:time forward:YES]; }
- (void)setReversePlaybackEndTime:(CMTime)time { [self _apxStopAt:time forward:NO]; }

// ---- Seeks ----
- (void)seekToTime:(CMTime)time completionHandler:(void (^)(BOOL))done {
  [self seekToTime:time toleranceBefore:kCMTimePositiveInfinity toleranceAfter:kCMTimePositiveInfinity completionHandler:done];
}
// UNDOCUMENTED: where a seek with tolerances ends. Here always at the time that was asked for.
- (void)seekToTime:(CMTime)time toleranceBefore:(CMTime)before toleranceAfter:(CMTime)after completionHandler:(void (^)(BOOL))done {
  if (CMTIME_IS_INVALID(time) || CMTIME_IS_INDEFINITE(time))
    [NSException raise:NSInvalidArgumentException format:@"Seeking is not possible to time {INVALID}"];
  done = [done copy];
  ApxOnMainNow(^{ [self _apxSeek:time done:done ?: ^(BOOL finished) {}]; });
}
// NO, and nobody is told, when nothing that is there now is of that time; a film in a file never is.
- (BOOL)seekToDate:(NSDate *)date completionHandler:(void (^)(BOOL))done {
  ApxStream *s = self._apxReady && date ? _asset._apxStream : nil;
  double place = s ? [s placeOf:date.timeIntervalSince1970] : NAN;
  if (isnan(place)) return NO;
  [self seekToTime:CMTimeMakeWithSeconds(place, FINE) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:done];
  return YES;
}
- (void)cancelPendingSeeks {
  ApxOnMainNow(^{ [self _apxSeekOver:NO]; });
}
- (void)stepByCount:(NSInteger)count {
  double rate = 0;
  for (AVPlayerItemTrack *t in _tracks) rate = MAX(rate, t.assetTrack.nominalFrameRate);
  if (rate > 0 && self._apxReady) [self seekToTime:CMTimeMakeWithSeconds(MAX(0, self._apxPlace + count / rate), FINE) completionHandler:nil];
}
- (void)_apxSeekOver:(BOOL)finished {
  void (^sought)(BOOL) = _sought;
  BOOL moving = _seeking != nil;
  ApxCancel(_seeking);
  _seeking = nil;
  _sought = nil;
  if (sought && !moving && !finished) _exact = CMTimeMakeWithSeconds(_place, FINE);  // it was not ready, and has not moved
  if (moving) [_player _apxItem:self jumped:YES];
  if (moving && finished) {
    double place = _place, rate = _speed;
    BOOL inside = NO;
    for (NSValue *v in _loadedTimeRanges) {
      CMTimeRange r = v.CMTimeRangeValue;
      inside |= place >= CMTimeGetSeconds(r.start) - 1e-3 && place <= CMTimeGetSeconds(CMTimeRangeGetEnd(r)) + 1e-3;
    }
    [_log sought:rate inside:inside];
  }
  if (sought) sought(finished);
}
- (void)_apxDropSeek {
  void (^sought)(BOOL) = _sought;
  if (!sought) return;
  if (!_seeking) _exact = CMTimeMakeWithSeconds(_place, FINE);
  ApxCancel(_seeking);
  _seeking = nil;
  _sought = nil;
  ApxOnMain(^{ sought(NO); });  // not from here, as it may ask for the next one, and this may be a dealloc
}
- (void)_apxSeek:(CMTime)time done:(void (^)(BOOL))done {
  [self _apxDropSeek];
  if (_status == AVPlayerItemStatusFailed) {
    ApxOnMain(^{ done(NO); });
    return;
  }
  _sought = done;
  if (CMTimeCompare(time, kCMTimeZero) < 0) time = kCMTimeZero;
  if (!self._apxReady) {  // UNDOCUMENTED: it is done when the item is ready
    _exact = time;
    return;
  }
  double end = self._apxEnd, place = CMTIME_IS_POSITIVE_INFINITY(time) ? end : CMTimeGetSeconds(time);
  // What still grows can be played up to some way before its end: from there on it has something to go on with.
  ApxStream *stream = _asset._apxStream;
  double nearest = stream ? MAX(stream.from, isfinite(end) ? place : MIN(place, stream.ended ? stream.until : stream.live)) : place;
  if (nearest != place) {
    place = nearest;
    time = CMTimeMakeWithSeconds(place, FINE);
  }
  if (place >= end) {
    place = end;
    time = _duration;
  }
  if (!isfinite(place)) {  // the end of what has none
    _sought = nil;
    ApxOnMain(^{ done(NO); });
    return;
  }
  [_player _apxItemLeaves:self];
  [_log seeks:_speed];
  [self _apxRun:0 from:0];
  [self _apxPut:place exactly:time];
  if (_stalled && place < self._apxShore - 0.1) {
    _stalled = NO;
    SET("playbackBufferEmpty", _playbackBufferEmpty, NO);
    SET("playbackLikelyToKeepUp", _playbackLikelyToKeepUp, YES);
    [_log goesOn];
  }
  [self._apxScreen jumped];
  __weak AVPlayerItem *weak = self;
  _seeking = ApxAfter(SEEK_SECONDS, ^{ [weak _apxSeekOver:YES]; });
  [_player _apxItem:self jumped:NO];
  [self _apxTellJump];
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, asset = %@>", self.class, self, _asset]; }
@end
