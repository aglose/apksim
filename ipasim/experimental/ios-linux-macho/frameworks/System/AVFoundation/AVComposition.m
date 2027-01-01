// Compositions: tracks of segments, each a piece of another asset's track at a time and a speed of its own, or nothing. What plays and reads them
// asks for their parts (ApxPart); no sample is looked at here.
#import "AVPlayer_Private.h"

#define K(name) AVTrackAssociationType const name = @ #name;
K(AVTrackAssociationTypeAudioFallback)
K(AVTrackAssociationTypeChapterList)
K(AVTrackAssociationTypeForcedSubtitlesOnly)
K(AVTrackAssociationTypeSelectionFollower)
K(AVTrackAssociationTypeTimecode)
K(AVTrackAssociationTypeMetadataReferent)

@implementation ApxPart
+ (instancetype)partOf:(AVAsset *)asset track:(AVAssetTrack *)track source:(CMTimeRange)source target:(CMTimeRange)target {
  ApxPart *p = [self new];
  p->_asset = asset;
  p->_track = track;
  p->_source = source;
  p->_target = target;
  p->_in = CMTimeGetSeconds(source.start);
  p->_length = CMTimeGetSeconds(source.duration);
  p->_out = CMTimeGetSeconds(target.start);
  p->_shown = CMTimeGetSeconds(target.duration);
  return p;
}
- (double)shows:(double)source { return _out + (source - _in) * (_length > 0 ? _shown / _length : 1); }
- (double)takes:(double)target { return _in + (target - _out) * (_shown > 0 ? _length / _shown : 1); }
@end
@implementation AVAsset (ApxParts)
- (BOOL)_apxComposed { return [self isKindOfClass:AVComposition.class]; }
- (NSArray<ApxPart *> *)_apxPartsOf:(AVAssetTrack *)track {
  if (track._apxComposed) return track._apxComposed._apxParts;
  return @[ [ApxPart partOf:self track:track source:track.timeRange target:track.timeRange] ];
}
@end

// ---- Segments ----
@implementation AVAssetTrackSegment {
 @package
  CMTimeMapping _map;
}
- (instancetype)_initApxWithMapping:(CMTimeMapping)mapping {
  if ((self = [super init])) _map = mapping;
  return self;
}
- (CMTimeMapping)timeMapping { return _map; }
- (BOOL)isEmpty { return !CMTIMERANGE_IS_VALID(_map.source); }
@end
@implementation AVCompositionTrackSegment {
 @package
  AVAsset *_asset;  // looked for at its first use when an app gave only the URL
  AVAssetTrack *_track;
}
+ (instancetype)compositionTrackSegmentWithURL:(NSURL *)url trackID:(CMPersistentTrackID)number sourceTimeRange:(CMTimeRange)source targetTimeRange:(CMTimeRange)target {
  return [[self alloc] initWithURL:url trackID:number sourceTimeRange:source targetTimeRange:target];
}
+ (instancetype)compositionTrackSegmentWithTimeRange:(CMTimeRange)range { return [[self alloc] initWithTimeRange:range]; }
- (instancetype)initWithURL:(NSURL *)url trackID:(CMPersistentTrackID)number sourceTimeRange:(CMTimeRange)source targetTimeRange:(CMTimeRange)target {
  if ((self = [super _initApxWithMapping:CMTimeMappingMake(source, target)])) {
    _sourceURL = [url copy];
    _sourceTrackID = number;
  }
  return self;
}
- (instancetype)initWithTimeRange:(CMTimeRange)range { return [super _initApxWithMapping:CMTimeMappingMakeEmpty(range)]; }
- (AVCompositionTrackSegment *)_apxWith:(CMTimeRange)source target:(CMTimeRange)target {
  if (self.empty) return [[AVCompositionTrackSegment alloc] initWithTimeRange:target];
  AVCompositionTrackSegment *s = [[AVCompositionTrackSegment alloc] initWithURL:_sourceURL trackID:_sourceTrackID sourceTimeRange:source targetTimeRange:target];
  s->_asset = _asset;
  s->_track = _track;
  return s;
}
- (AVAssetTrack *)_apxTrack {
  @synchronized(self) {
    if (!_track && _sourceURL) {
      if (!_asset) _asset = [AVURLAsset URLAssetWithURL:_sourceURL options:nil];
      _track = [_asset trackWithTrackID:_sourceTrackID];
    }
    return _track;
  }
}
- (AVAsset *)_apxAsset { return self._apxTrack ? _asset : nil; }
- (NSString *)description {
  NSString *(^text)(CMTimeRange) = ^(CMTimeRange r) { return [NSString stringWithFormat:@"%g + %g", CMTimeGetSeconds(r.start), CMTimeGetSeconds(r.duration)]; };
  return [NSString stringWithFormat:@"<%@: %p, %@ -> %@>", self.class, self, self.empty ? @"empty" : text(_map.source), text(_map.target)];
}
@end
static CMTime endOf(AVCompositionTrackSegment *s) { return s ? CMTimeRangeGetEnd(s->_map.target) : kCMTimeZero; }

@implementation AVCompositionTrackFormatDescriptionReplacement
- (instancetype)_initApxWith:(CMFormatDescriptionRef)one for:(CMFormatDescriptionRef)other __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _originalFormatDescription = (CMFormatDescriptionRef)CFRetain(other);
    _replacementFormatDescription = (CMFormatDescriptionRef)CFRetain(one);
  }
  return self;
}
- (void)dealloc {
  CFRelease(_originalFormatDescription);
  CFRelease(_replacementFormatDescription);
}
@end

// ---- Tracks ----
@interface AVCompositionTrack () {
 @package
  NSMutableArray<AVCompositionTrackSegment *> *_all;
  NSMutableArray<AVCompositionTrackFormatDescriptionReplacement *> *_replaced;
  NSMutableDictionary<AVTrackAssociationType, NSMutableArray<NSNumber *> *> *_beside;
  CMTimeScale _scale;  // that an app has set, or 0
}
- (instancetype)_initApxIn:(AVAsset *)asset kind:(uint32_t)kind number:(CMPersistentTrackID)number __attribute__((objc_method_family(init)));
- (void)_apxSettle;
@end
@implementation AVCompositionTrack
- (instancetype)_initApxIn:(AVAsset *)asset kind:(uint32_t)kind number:(CMPersistentTrackID)number {
  ApxMediaTrack t = {.id = (uint32_t)number, .kind = kind, .enabled = 1, .volume = 1, .matrix = {1, 0, 0, 1}, .timescale = 600};
  if ((self = [super _initApxWithAsset:asset track:&t scale:600])) {
    _all = [NSMutableArray array];
    _replaced = [NSMutableArray array];
    _beside = [NSMutableDictionary dictionary];
  }
  return self;
}
- (AVCompositionTrack *)_apxCopyAs:(Class)kind in:(AVAsset *)asset {
  @synchronized(self) {
    AVCompositionTrack *t = [[kind alloc] _initApxIn:asset kind:_t.kind number:self.trackID];
    t->_t = _t;
    t->_tag = _tag;
    t->_length = _length;
    t->_scale = _scale;
    [t->_all addObjectsFromArray:_all];
    [t->_replaced addObjectsFromArray:_replaced];
    [_beside enumerateKeysAndObjectsUsingBlock:^(id key, NSMutableArray *all, BOOL *stop) { t->_beside[key] = [all mutableCopy]; }];
    return t;
  }
}
- (NSArray *)segments {
  @synchronized(self) {
    return [_all copy];
  }
}
- (NSArray<ApxPart *> *)_apxParts {
  NSMutableArray *parts = [NSMutableArray array];
  for (AVCompositionTrackSegment *s in self.segments)
    [parts addObject:[ApxPart partOf:s._apxAsset track:s._apxTrack source:s->_map.source target:s->_map.target]];
  return parts;
}
// What an asset's track says about itself, taken from the first piece that is there. Lengths and sizes are those of the pieces.
- (void)_apxSettle {
  @synchronized(self) {
    ApxMediaTrack t = {.kind = _t.kind, .timescale = 600};
    double samples = 0, bytes = 0, seconds = 0, shortest = INFINITY;
    BOOL first = YES;
    for (AVCompositionTrackSegment *s in _all) {
      AVAssetTrack *from = s.empty ? nil : s._apxTrack;
      if (!from) continue;
      const ApxMediaTrack *its = from._apxMedia;
      if (first) t = *its;
      first = NO;
      double own = its->timescale && its->ticks > 0 ? (double)its->ticks / its->timescale : 0, length = CMTimeGetSeconds(s->_map.source.duration);
      double shown = CMTimeGetSeconds(s->_map.target.duration);
      if (own > 0) samples += (double)its->samples * length / own, bytes += (double)its->bytes * length / own;
      if (its->shortest && its->timescale && length > 0) shortest = MIN(shortest, (double)its->shortest / its->timescale * shown / length);
      seconds += shown;
      if (its->encrypted) t.encrypted = 1;
      if (its->reorders) t.reorders = 1;
    }
    _length = endOf(_all.lastObject);
    if (_scale) t.timescale = (uint32_t)_scale;
    t.id = _t.id, t.enabled = _t.enabled, t.volume = _t.volume, t.group = 0;
    memcpy(t.matrix, _t.matrix, sizeof t.matrix);
    memcpy(t.language, _t.language, sizeof t.language);
    t.start = 0, t.from = 0, t.ends = 0, t.parts = 0;
    t.seconds = CMTimeGetSeconds(_length);
    t.ticks = llround(MIN(seconds * t.timescale, 1e18));
    t.samples = (uint64_t)llround(samples);
    t.bytes = (uint64_t)llround(bytes);
    t.shortest = isfinite(shortest) ? (uint32_t)MIN(MAX(1, round(shortest * t.timescale)), UINT32_MAX) : 0;
    t.tag = NULL, t.config = NULL, t.table = NULL, t.refers = 0, t.configSize = t.tableSize = 0;
    _t = t;
    _formats = nil;
  }
}
- (NSArray *)formatDescriptions {
  @synchronized(self) {
    if (_formats) return _formats;
    NSMutableArray *all = [NSMutableArray array];
    for (AVCompositionTrackSegment *s in _all) {
      for (id one in s._apxTrack.formatDescriptions) {
        id d = one;
        for (AVCompositionTrackFormatDescriptionReplacement *r in _replaced)
          if (CMFormatDescriptionEqual(r.originalFormatDescription, (__bridge CMFormatDescriptionRef)one)) d = (__bridge id)r.replacementFormatDescription;
        BOOL known = NO;
        for (id other in all) known |= CMFormatDescriptionEqual((__bridge CMFormatDescriptionRef)other, (__bridge CMFormatDescriptionRef)d);
        if (!known) [all addObject:d];
      }
    }
    return _formats = all;
  }
}
- (NSArray *)formatDescriptionReplacements {
  @synchronized(self) {
    return [_replaced copy];
  }
}
- (BOOL)_apxTakes:(AVAssetTrack *)track {
  const ApxMediaTrack *a = &_t, *b = track._apxMedia;
  if (!b || a->kind != b->kind) return NO;
  if (!a->samples) return YES;
  return a->codec == b->codec && (a->kind == 'vide' ? CGSizeEqualToSize(self.naturalSize, track.naturalSize) : a->rate == b->rate && a->channels == b->channels);
}
- (BOOL)isPlayable {
  for (AVCompositionTrackSegment *s in self.segments) if (!s.empty && !s._apxTrack.isPlayable) return NO;
  return YES;
}
- (BOOL)isDecodable {
  for (AVCompositionTrackSegment *s in self.segments) if (!s.empty && !s._apxTrack.isDecodable) return NO;
  return YES;
}
- (BOOL)isSelfContained { return NO; }
- (AVCompositionTrack *)_apxComposed { return self; }
- (AVCompositionTrackSegment *)segmentForTrackTime:(CMTime)time { return (id)[super segmentForTrackTime:time]; }
- (NSArray *)availableTrackAssociationTypes {
  @synchronized(self) {
    return _beside.allKeys;
  }
}
- (NSArray *)associatedTracksOfType:(AVTrackAssociationType)type {
  NSMutableArray *all = [NSMutableArray array];
  @synchronized(self) {
    for (NSNumber *n in _beside[type]) {
      AVAssetTrack *t = [self.asset trackWithTrackID:n.intValue];
      if (t) [all addObject:t];
    }
  }
  return all;
}
@end

static BOOL refuse(NSError **error, NSInteger code, NSString *why) {
  if (error) *error = ApxMediaError(code, @"The operation could not be completed", why);
  return NO;
}
static BOOL counts(CMTime t) { return CMTIME_IS_NUMERIC(t) && t.value >= 0; }
@implementation AVMutableCompositionTrack
@dynamic segments;
- (void)setEnabled:(BOOL)enabled { _t.enabled = enabled; }
- (BOOL)isEnabled { return _t.enabled; }
- (CMTimeScale)naturalTimeScale { return super.naturalTimeScale; }
- (void)setNaturalTimeScale:(CMTimeScale)scale {
  _scale = MAX(0, scale);
  [self _apxSettle];
}
- (NSString *)languageCode { return super.languageCode; }
- (void)setLanguageCode:(NSString *)code {
  memset(_t.language, 0, sizeof _t.language);
  if (code.length == 3) strlcpy(_t.language, code.UTF8String ?: "", sizeof _t.language);
}
- (NSString *)extendedLanguageTag { return _tag; }
- (void)setExtendedLanguageTag:(NSString *)tag { _tag = [tag copy]; }
- (CGAffineTransform)preferredTransform { return super.preferredTransform; }
- (void)setPreferredTransform:(CGAffineTransform)m {
  double to[6] = {m.a, m.b, m.c, m.d, m.tx, m.ty};
  memcpy(_t.matrix, to, sizeof to);
}
- (float)preferredVolume { return super.preferredVolume; }
- (void)setPreferredVolume:(float)volume { _t.volume = volume; }

// ---- Edits: a cut first, wherever one begins or ends inside a segment ----
- (NSUInteger)_apxCut:(CMTime)at {  // the number of the segment that begins there
  for (NSUInteger i = 0; i < _all.count; i++) {
    AVCompositionTrackSegment *s = _all[i];
    CMTimeRange whole = s->_map.target, from = s->_map.source;
    if (CMTimeCompare(at, whole.start) <= 0) return i;
    if (CMTimeCompare(at, CMTimeRangeGetEnd(whole)) >= 0) continue;
    CMTimeRange before = CMTimeRangeFromTimeToTime(whole.start, at), after = CMTimeRangeFromTimeToTime(at, CMTimeRangeGetEnd(whole));
    CMTimeRange fromBefore = from, fromAfter = from;
    if (!s.empty) {
      CMTime there = CMTimeMapTimeFromRangeToRange(at, whole, from);
      fromBefore = CMTimeRangeFromTimeToTime(from.start, there);
      fromAfter = CMTimeRangeFromTimeToTime(there, CMTimeRangeGetEnd(from));
    }
    [_all replaceObjectsInRange:NSMakeRange(i, 1) withObjectsFromArray:@[ [s _apxWith:fromBefore target:before], [s _apxWith:fromAfter target:after] ]];
    return i + 1;
  }
  return _all.count;
}
- (void)_apxMove:(NSUInteger)from by:(CMTime)time {
  for (NSUInteger i = from; i < _all.count; i++) {
    AVCompositionTrackSegment *s = _all[i];
    _all[i] = [s _apxWith:s->_map.source target:CMTimeRangeMake(CMTimeAdd(s->_map.target.start, time), s->_map.target.duration)];
  }
}
- (void)_apxFill:(CMTime)until {  // nothing up to there
  CMTime end = endOf(_all.lastObject);
  if (CMTimeCompare(until, end) > 0) [_all addObject:[[AVCompositionTrackSegment alloc] initWithTimeRange:CMTimeRangeFromTimeToTime(end, until)]];
}
- (void)_apxInsert:(NSArray<AVCompositionTrackSegment *> *)pieces at:(CMTime)start {  // which lie one behind the other from 0 on
  @synchronized(self) {
    [self _apxFill:start];
    NSUInteger i = [self _apxCut:start];
    [self _apxMove:i by:endOf(pieces.lastObject)];
    for (AVCompositionTrackSegment *s in pieces)
      [_all insertObject:[s _apxWith:s->_map.source target:CMTimeRangeMake(CMTimeAdd(start, s->_map.target.start), s->_map.target.duration)] atIndex:i++];
    [self _apxSettle];
  }
}
// UNDOCUMENTED: that a range is cut to what the track has, and that a time that is not valid means the track's end.
- (NSArray *)_apxPieces:(CMTimeRange)range of:(AVAssetTrack *)track after:(CMTime)before error:(NSError **)error {
  if (!track) return refuse(error, AVErrorNoSourceTrack, @"There is no track to take the media from."), nil;
  if (track._apxMedia->kind != _t.kind) return refuse(error, AVErrorInvalidSourceMedia, @"The track has media of another type."), nil;
  if (track._apxMedia->encrypted) return refuse(error, AVErrorContentIsProtected, @"This content is protected."), nil;
  if (!counts(range.start) || !(counts(range.duration) || CMTIME_IS_POSITIVE_INFINITY(range.duration)))
    return refuse(error, AVErrorInvalidCompositionTrackSegmentSourceStartTime, @"The time range is not valid."), nil;
  AVAsset *home = track._apxHome;
  if (!home || home._apxStream) return refuse(error, AVErrorOperationNotSupportedForAsset, @"The media of this track cannot be used."), nil;
  CMTimeRange part = CMTimeRangeGetIntersection(range, track.timeRange);
  if (!CMTIMERANGE_IS_VALID(part) || CMTIMERANGE_IS_EMPTY(part)) return refuse(error, AVErrorInvalidCompositionTrackSegmentSourceDuration, @"The track has nothing in this time range."), nil;
  NSMutableArray *all = [NSMutableArray array];
  if (!track._apxComposed) {
    AVCompositionTrackSegment *s = [[AVCompositionTrackSegment alloc] initWithURL:track->_url trackID:track.trackID sourceTimeRange:part targetTimeRange:CMTimeRangeMake(before, part.duration)];
    s->_asset = home;
    s->_track = track;
    return @[ s ];
  }
  for (AVCompositionTrackSegment *s in track._apxComposed.segments) {
    CMTimeRange target = CMTimeRangeGetIntersection(s->_map.target, part);
    if (CMTIMERANGE_IS_EMPTY(target)) continue;
    CMTimeRange source = s->_map.source;
    if (!s.empty) source = CMTimeRangeFromTimeToTime(CMTimeMapTimeFromRangeToRange(target.start, s->_map.target, source), CMTimeMapTimeFromRangeToRange(CMTimeRangeGetEnd(target), s->_map.target, source));
    [all addObject:[s _apxWith:source target:CMTimeRangeMake(CMTimeAdd(before, CMTimeSubtract(target.start, part.start)), target.duration)]];
  }
  return all;
}
- (BOOL)insertTimeRange:(CMTimeRange)range ofTrack:(AVAssetTrack *)track atTime:(CMTime)start error:(NSError **)error {
  return [self insertTimeRanges:@[ [NSValue valueWithCMTimeRange:range] ] ofTracks:track ? @[ track ] : @[] atTime:start error:error];
}
- (BOOL)insertTimeRanges:(NSArray<NSValue *> *)ranges ofTracks:(NSArray<AVAssetTrack *> *)tracks atTime:(CMTime)start error:(NSError **)error {
  if (error) *error = nil;
  if (CMTIME_IS_INVALID(start)) start = _length;
  if (!counts(start)) return refuse(error, AVErrorInvalidCompositionTrackSegmentDuration, @"The time is not valid.");
  if (!tracks.count || tracks.count != ranges.count) return refuse(error, AVErrorNoSourceTrack, @"There is no track to take the media from.");
  NSMutableArray *pieces = [NSMutableArray array];
  for (NSUInteger i = 0; i < tracks.count; i++) {
    NSArray *some = [self _apxPieces:ranges[i].CMTimeRangeValue of:tracks[i] after:endOf(pieces.lastObject) error:error];
    if (!some) return NO;
    [pieces addObjectsFromArray:some];
  }
  [self _apxInsert:pieces at:start];
  return YES;
}
- (void)insertEmptyTimeRange:(CMTimeRange)range {
  if (!counts(range.start) || !counts(range.duration) || !range.duration.value) return;
  [self _apxInsert:@[ [[AVCompositionTrackSegment alloc] initWithTimeRange:CMTimeRangeMake(kCMTimeZero, range.duration)] ] at:range.start];
}
- (void)removeTimeRange:(CMTimeRange)range {
  @synchronized(self) {
    range = CMTimeRangeGetIntersection(range, CMTimeRangeMake(kCMTimeZero, _length));
    if (!CMTIMERANGE_IS_VALID(range) || CMTIMERANGE_IS_EMPTY(range)) return;
    NSUInteger from = [self _apxCut:range.start], to = [self _apxCut:CMTimeRangeGetEnd(range)];
    [_all removeObjectsInRange:NSMakeRange(from, to - from)];
    [self _apxMove:from by:CMTimeSubtract(kCMTimeZero, range.duration)];
    [self _apxSettle];
  }
}
- (void)scaleTimeRange:(CMTimeRange)range toDuration:(CMTime)duration {
  if (!counts(duration)) return;
  if (!duration.value) return [self removeTimeRange:range];
  @synchronized(self) {
    CMTimeRange inside = CMTimeRangeGetIntersection(range, CMTimeRangeMake(kCMTimeZero, _length));
    if (!CMTIMERANGE_IS_VALID(inside) || CMTIMERANGE_IS_EMPTY(inside)) return;
    if (CMTimeCompare(inside.duration, range.duration)) duration = CMTimeMapDurationFromRangeToRange(inside.duration, range, CMTimeRangeMake(range.start, duration));
    CMTimeRange now = CMTimeRangeMake(inside.start, duration);
    NSUInteger from = [self _apxCut:inside.start], to = [self _apxCut:CMTimeRangeGetEnd(inside)];
    CMTime at = inside.start;
    for (NSUInteger i = from; i < to; i++) {
      AVCompositionTrackSegment *s = _all[i];
      // The end of the last one exactly where it is to be, whatever was rounded on the way.
      CMTime end = i + 1 == to ? CMTimeRangeGetEnd(now) : CMTimeMapTimeFromRangeToRange(CMTimeRangeGetEnd(s->_map.target), inside, now);
      _all[i] = [s _apxWith:s->_map.source target:CMTimeRangeFromTimeToTime(at, end)];
      at = end;
    }
    [self _apxMove:to by:CMTimeSubtract(duration, inside.duration)];
    [self _apxSettle];
  }
}
- (BOOL)validateTrackSegments:(NSArray<AVCompositionTrackSegment *> *)segments error:(NSError **)error {
  if (error) *error = nil;
  CMTime at = kCMTimeZero;
  for (AVCompositionTrackSegment *s in segments) {
    CMTimeRange from = s->_map.source, to = s->_map.target;
    if (!counts(to.duration) || !to.duration.value) return refuse(error, AVErrorInvalidCompositionTrackSegmentDuration, @"The duration of a segment is not valid.");
    if (CMTimeCompare(to.start, at)) return refuse(error, AVErrorCompositionTrackSegmentsNotContiguous, @"The segments do not follow each other.");
    if (!s.empty && !counts(from.start)) return refuse(error, AVErrorInvalidCompositionTrackSegmentSourceStartTime, @"The start of a segment's source is not valid.");
    if (!s.empty && (!counts(from.duration) || !from.duration.value)) return refuse(error, AVErrorInvalidCompositionTrackSegmentSourceDuration, @"The duration of a segment's source is not valid.");
    at = CMTimeRangeGetEnd(to);
  }
  return YES;
}
- (void)setSegments:(NSArray<AVCompositionTrackSegment *> *)segments {
  NSError *wrong;
  if (![self validateTrackSegments:segments error:&wrong]) [NSException raise:NSInvalidArgumentException format:@"*** -[AVMutableCompositionTrack setSegments:] %@", wrong.localizedFailureReason];
  @synchronized(self) {
    [_all setArray:segments ?: @[]];
    [self _apxSettle];
  }
}
- (void)addTrackAssociationToTrack:(AVCompositionTrack *)track type:(AVTrackAssociationType)type {
  @synchronized(self) {
    if (!_beside[type]) _beside[type] = [NSMutableArray array];
    if (![_beside[type] containsObject:@(track.trackID)]) [_beside[type] addObject:@(track.trackID)];
  }
}
- (void)removeTrackAssociationToTrack:(AVCompositionTrack *)track type:(AVTrackAssociationType)type {
  @synchronized(self) {
    [_beside[type] removeObject:@(track.trackID)];
    if (!_beside[type].count) [_beside removeObjectForKey:type];
  }
}
- (void)replaceFormatDescription:(CMFormatDescriptionRef)original withFormatDescription:(CMFormatDescriptionRef)other {
  @synchronized(self) {
    for (AVCompositionTrackFormatDescriptionReplacement *r in [_replaced copy])
      if (CMFormatDescriptionEqual(r.originalFormatDescription, original)) [_replaced removeObject:r];
    if (other) [_replaced addObject:[[AVCompositionTrackFormatDescriptionReplacement alloc] _initApxWith:other for:original]];
    _formats = nil;
  }
}
@end

// ---- Compositions ----
@interface AVComposition () {
 @package
  NSDictionary *_options;
  CGSize _natural;  // that an app has set, or zero
}
@end
#pragma clang diagnostic ignored "-Wincomplete-implementation"  // what only has narrower types here is AVAsset's
@implementation AVComposition
@dynamic tracks;
- (instancetype)init {
  if ((self = [super init])) {
    _options = @{};
    _state = AVKeyValueStatusLoaded;  // there is nothing to wait for: what it is made of was loaded before
    _waiting = nil;
  }
  return self;
}
- (AVComposition *)_apxCopyAs:(Class)kind {
  AVComposition *c = [kind new];
  c->_options = _options;
  c->_natural = _natural;
  NSMutableArray *tracks = [NSMutableArray array];
  for (AVCompositionTrack *t in self.tracks) [tracks addObject:[t _apxCopyAs:kind == AVComposition.class ? AVCompositionTrack.class : AVMutableCompositionTrack.class in:c]];
  c->_tracks = tracks;
  return c;
}
- (id)copyWithZone:(NSZone *)zone { return self.class == AVComposition.class ? self : [self _apxCopyAs:AVComposition.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVMutableComposition.class]; }
- (NSDictionary *)URLAssetInitializationOptions { return _options; }
- (NSArray *)tracks {
  @synchronized(self) {
    return _tracks;
  }
}
- (CMTime)duration {
  CMTime most = kCMTimeZero;
  for (AVAssetTrack *t in self.tracks) most = CMTimeMaximum(most, t->_length);
  return most;
}
- (CGSize)_apxNatural { return self.naturalSize; }
- (CGSize)naturalSize {
  if (_natural.width > 0) return _natural;
  CGSize all = CGSizeZero;
  for (AVAssetTrack *t in [self tracksWithMediaType:AVMediaTypeVideo]) {
    CGSize one = t.naturalSize;
    all = CGSizeMake(MAX(all.width, one.width), MAX(all.height, one.height));
  }
  return all;
}
- (BOOL)isPlayable {
  for (AVAssetTrack *t in self.tracks) if (!t.isPlayable) return NO;
  return CMTimeCompare(self.duration, kCMTimeZero) > 0;
}
- (BOOL)isReadable { return self.isPlayable; }
- (BOOL)_apxNeedsMain {
  for (AVCompositionTrack *t in self.tracks) for (AVCompositionTrackSegment *s in t.segments) if (s->_asset._apxNeedsMain) return YES;
  return NO;
}
- (NSArray *)metadata { return @[]; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, tracks = %@>", self.class, self, self.tracks]; }
@end

@implementation AVMutableComposition
@dynamic tracks;
+ (instancetype)composition { return [self new]; }
+ (instancetype)compositionWithURLAssetInitializationOptions:(NSDictionary *)options {
  AVMutableComposition *c = [self new];
  c->_options = [options copy] ?: @{};
  return c;
}
- (CGSize)naturalSize { return super.naturalSize; }
- (void)setNaturalSize:(CGSize)size { _natural = size; }
- (AVMutableCompositionTrack *)addMutableTrackWithMediaType:(AVMediaType)type preferredTrackID:(CMPersistentTrackID)number {
  const char *code = type.UTF8String;
  if (!code || strlen(code) != 4) return nil;
  uint32_t kind = (uint32_t)(uint8_t)code[0] << 24 | (uint32_t)(uint8_t)code[1] << 16 | (uint32_t)(uint8_t)code[2] << 8 | (uint8_t)code[3];
  @synchronized(self) {
    if (number == kCMPersistentTrackID_Invalid || [self trackWithTrackID:number]) number = self.unusedTrackID;
    AVMutableCompositionTrack *t = [[AVMutableCompositionTrack alloc] _initApxIn:self kind:kind number:number];
    [t _apxSettle];
    _tracks = [_tracks arrayByAddingObject:t];
    return t;
  }
}
- (void)removeTrack:(AVCompositionTrack *)track {
  @synchronized(self) {
    NSMutableArray *rest = [_tracks mutableCopy];
    [rest removeObjectIdenticalTo:track];
    _tracks = rest;
  }
}
- (AVMutableCompositionTrack *)mutableTrackCompatibleWithTrack:(AVAssetTrack *)track {
  for (AVMutableCompositionTrack *t in self.tracks) if ([t _apxTakes:track]) return t;
  return nil;
}
// All tracks of the asset at once. UNDOCUMENTED: a new track is turned as the one that it was made for.
- (BOOL)insertTimeRange:(CMTimeRange)range ofAsset:(AVAsset *)asset atTime:(CMTime)start error:(NSError **)error {
  if (error) *error = nil;
  if (!asset) return refuse(error, AVErrorNoSourceTrack, @"There is no asset.");
  if (![asset _apxWait]) {
    if (error) *error = asset->_error;
    return NO;
  }
  if (CMTIME_IS_INVALID(start)) start = self.duration;
  range = CMTimeRangeGetIntersection(range, CMTimeRangeMake(kCMTimeZero, asset.duration));
  if (!counts(start) || !CMTIMERANGE_IS_VALID(range) || CMTIMERANGE_IS_EMPTY(range)) return refuse(error, AVErrorInvalidSourceMedia, @"The asset has nothing in this time range.");
  NSMutableArray<AVMutableCompositionTrack *> *rest = [self.tracks mutableCopy];
  BOOL any = NO;
  for (AVAssetTrack *from in asset.tracks) {
    if (![@[ AVMediaTypeVideo, AVMediaTypeAudio, AVMediaTypeMetadata ] containsObject:from.mediaType]) continue;
    AVMutableCompositionTrack *to = nil;
    for (AVMutableCompositionTrack *t in rest) if (!to && [t _apxTakes:from]) to = t;
    BOOL made = !to;
    if (made) {
      to = [self addMutableTrackWithMediaType:from.mediaType preferredTrackID:kCMPersistentTrackID_Invalid];
      to.preferredTransform = from.preferredTransform;
    }
    NSError *wrong;
    CMTime before = to->_length;
    if (![to insertTimeRange:range ofTrack:from atTime:start error:&wrong]) {
      if (made) [self removeTrack:to];
      if (wrong.code == AVErrorInvalidCompositionTrackSegmentSourceDuration) continue;  // that track is shorter than the asset
      if (error) *error = wrong;
      return NO;
    }
    any = YES;
    [rest removeObjectIdenticalTo:to];
    CMTime missing = CMTimeSubtract(range.duration, CMTimeRangeGetIntersection(range, from.timeRange).duration);
    if (missing.value > 0 && CMTimeCompare(before, start) > 0) [to insertEmptyTimeRange:CMTimeRangeMake(CMTimeSubtract(CMTimeAdd(start, range.duration), missing), missing)];
  }
  if (!any) return refuse(error, AVErrorInvalidSourceMedia, @"The asset has no tracks that can be used.");
  for (AVMutableCompositionTrack *t in rest) if (CMTimeCompare(t->_length, start) > 0) [t insertEmptyTimeRange:CMTimeRangeMake(start, range.duration)];
  return YES;
}
- (void)insertTimeRange:(CMTimeRange)range ofAsset:(AVAsset *)asset atTime:(CMTime)start completionHandler:(void (^)(NSError *))handler {
  [asset _apxLoad:^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      NSError *wrong;
      [self insertTimeRange:range ofAsset:asset atTime:start error:&wrong];
      handler(wrong);
    });
  }];
}
- (void)insertEmptyTimeRange:(CMTimeRange)range { for (AVMutableCompositionTrack *t in self.tracks) [t insertEmptyTimeRange:range]; }
- (void)removeTimeRange:(CMTimeRange)range { for (AVMutableCompositionTrack *t in self.tracks) [t removeTimeRange:range]; }
- (void)scaleTimeRange:(CMTimeRange)range toDuration:(CMTime)duration { for (AVMutableCompositionTrack *t in self.tracks) [t scaleTimeRange:range toDuration:duration]; }
@end
