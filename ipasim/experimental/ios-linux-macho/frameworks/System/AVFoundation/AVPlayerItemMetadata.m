// What a film says beside its pictures: tracks of metadata of a file and ID3 tags in the segments of a stream, told when their time comes, and the date
// ranges of a playlist, told at once.
#import "AVPlayer_Private.h"
#import "Stream.h"
#import "Film.h"
#import <objc/runtime.h>
#include "apx.h"

// ---- Timed metadata ----
static const double LOOKS = 0.03;  // seconds between two looks for the next tag
enum { KEPT = 8 };                 // segments whose tags are kept
// A track of a file, whose samples say how long they are in force.
@interface ApxNoteTrack : NSObject {
 @package
  AVAssetTrack *_track;
  ApxTrackSamples *_samples;
  BOOL _open;       // once it could be read
  int64_t _toldRank;  // -1: none since the last jump
}
@end
@implementation ApxNoteTrack
@end
@implementation AVPlayerItemMetadataOutput {
  NSSet<NSString *> *_identifiers;  // nil: all
  dispatch_source_t _timer;         // what follows is the main thread's
  ApxStreamLoader *_loader;         // of its own: the pictures may be off, or loaded by a decoder that is not here
  ApxStream *_stream;
  dispatch_queue_t _work;
  NSMutableDictionary<NSNumber *, NSArray<ApxStreamNote *> *> *_notes;  // by the segment's number
  NSMutableArray<NSNumber *> *_order;
  BOOL _loading;
  __weak AVAsset *_asset;           // of which _tracks are
  NSArray<ApxNoteTrack *> *_tracks;
  double _told;                     // up to where everything was told; NAN: from the present place on
}
- (instancetype)init { return [self initWithIdentifiers:nil]; }
- (instancetype)initWithIdentifiers:(NSArray *)identifiers {
  if ((self = [super init])) {
    _identifiers = identifiers ? [NSSet setWithArray:identifiers] : nil;
    _told = NAN;
  }
  return self;
}
- (void)dealloc {
  if (_timer) dispatch_source_cancel(_timer);
  [_loader cancel];
  for (ApxNoteTrack *t in _tracks) [t->_samples cancel];
}
- (void)setDelegate:(id<AVPlayerItemMetadataOutputPushDelegate>)delegate queue:(dispatch_queue_t)queue {
  @synchronized(self) {
    _delegate = delegate;
    _delegateQueue = delegate ? queue ?: dispatch_get_main_queue() : nil;
  }
  ApxOnMainNow(^{ [self _apxWatch]; });
}
- (id<AVPlayerItemMetadataOutputPushDelegate>)_apxDelegate:(dispatch_queue_t *)queue {
  @synchronized(self) {
    *queue = _delegateQueue;
    return _delegate;
  }
}
- (void)_apxGoesTo:(AVPlayerItem *)item {
  [super _apxGoesTo:item];
  ApxOnMainNow(^{ [self _apxWatch]; });
}
- (void)_apxWatch {
  if (_timer) dispatch_source_cancel(_timer);
  _timer = nil;
  dispatch_queue_t queue = nil;
  if (!self._apxItem || ![self _apxDelegate:&queue]) return;
  _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  __weak AVPlayerItemMetadataOutput *weak = self;
  dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, (uint64_t)(LOOKS * NSEC_PER_SEC), NSEC_PER_MSEC);
  dispatch_source_set_event_handler(_timer, ^{ [weak _apxLook]; });
  dispatch_resume(_timer);
}
- (void)_apxFlushed {
  _told = NAN;
  dispatch_queue_t queue = nil;
  id<AVPlayerItemMetadataOutputPushDelegate> d = [self _apxDelegate:&queue];
  if (queue && [d respondsToSelector:@selector(outputSequenceWasFlushed:)]) dispatch_async(queue, ^{ [d outputSequenceWasFlushed:self]; });
}
- (void)_apxLoad:(ApxStreamSegment *)segment {
  if (_loading) return;
  _loading = YES;
  if (!_work) _work = dispatch_queue_create("apksim.stream.notes", NULL);
  ApxStreamLoader *loader = _loader;
  __weak AVPlayerItemMetadataOutput *weak = self;
  dispatch_async(_work, ^{
    NSError *error = nil;
    ApxStreamPart *part = [loader part:segment error:&error];
    NSArray *found = part ? part->_notes : nil;  // a segment that cannot be read has none
    NSArray *notes = [found ?: @[] sortedArrayUsingComparator:^(ApxStreamNote *a, ApxStreamNote *b) { return a->_place < b->_place ? NSOrderedAscending : a->_place > b->_place ? NSOrderedDescending : NSOrderedSame; }];
    dispatch_async(dispatch_get_main_queue(), ^{ [weak _apxCame:notes of:segment by:loader]; });
  });
}
- (void)_apxCame:(NSArray *)notes of:(ApxStreamSegment *)segment by:(ApxStreamLoader *)loader {
  _loading = NO;
  if (loader != _loader) return;
  NSNumber *n = @(segment->_number);
  if (_order.count >= KEPT) {
    [_notes removeObjectForKey:_order[0]];
    [_order removeObjectAtIndex:0];
  }
  _notes[n] = notes;
  [_order addObject:n];
}
- (BOOL)_apxNew:(AVAsset *)asset {
  if (asset == _asset) return NO;
  for (ApxNoteTrack *t in _tracks) [t->_samples cancel];
  _asset = asset;
  NSMutableArray *all = [NSMutableArray array];
  for (AVAssetTrack *one in asset._apxStream ? @[] : [asset tracksWithMediaType:AVMediaTypeMetadata]) {
    ApxNoteTrack *t = [ApxNoteTrack new];
    t->_track = one;
    t->_samples = [[ApxTrackSamples alloc] initWithAsset:asset track:one];
    t->_toldRank = -1;
    if (t->_samples) [all addObject:t];
  }
  _tracks = all;
  if (!all.count) return YES;
  if (!_work) _work = dispatch_queue_create("apksim.stream.notes", NULL);
  dispatch_async(_work, ^{
    for (ApxNoteTrack *t in all) {
      if (![t->_samples open]) continue;
      dispatch_async(dispatch_get_main_queue(), ^{ t->_open = YES; });
    }
  });
  return YES;
}
// UNDOCUMENTED: a jump tells the group that is in force there, as the app has to know what to show.
- (void)_apxLook:(ApxNoteTrack *)t of:(AVPlayerItem *)item until:(double)until to:(dispatch_queue_t)queue {
  enum { MOST = 64 };  // of one look; the others come with the next
  const ApxSamples *s = t->_samples->_samples;
  if (!s->count || until < CMTimeGetSeconds([t->_samples timeOf:s->shown[0]])) return;
  int64_t last = [t->_samples rankAt:until], from = t->_toldRank < 0 ? last : t->_toldRank + 1;
  last = MIN(last, from + MOST - 1);
  if (from > last) return;
  t->_toldRank = last;
  AVPlayerItemTrack *track = nil;
  for (AVPlayerItemTrack *one in item.tracks) if (one.assetTrack.trackID == t->_track.trackID) track = one;
  if (track && !track.enabled) return;
  __weak AVPlayerItemMetadataOutput *weak = self;
  NSSet *identifiers = _identifiers;
  dispatch_async(_work, ^{
    NSMutableArray *groups = [NSMutableArray array];
    for (int64_t i = from; i <= last; i++) {
      uint32_t number = s->shown[i];
      NSData *d = [t->_samples bytesOf:number];
      if (!d) continue;
      CMTime at = [t->_samples timeOf:number];
      CMTimeRange range = CMTimeRangeMake(at, CMTimeMake(s->sample[number].length, at.timescale));
      NSArray *all = ApxMetadataOfSample(d, [t->_samples formatOf:number], range);
      NSMutableArray *items = [NSMutableArray array];
      for (AVMetadataItem *one in all) if (!identifiers || [identifiers containsObject:one.identifier]) [items addObject:one];
      if (items.count || !all.count) [groups addObject:[[AVTimedMetadataGroup alloc] initWithItems:items timeRange:range]];  // one without items ends the one before
    }
    AVPlayerItemMetadataOutput *me = weak;
    dispatch_queue_t now;
    id<AVPlayerItemMetadataOutputPushDelegate> d = [me _apxDelegate:&now];
    if (groups.count && [d respondsToSelector:@selector(metadataOutput:didOutputTimedMetadataGroups:fromPlayerItemTrack:)])
      dispatch_async(queue, ^{ [d metadataOutput:me didOutputTimedMetadataGroups:groups fromPlayerItemTrack:track]; });
  });
}
- (void)_apxLook {
  AVPlayerItem *item = self._apxItem;
  dispatch_queue_t queue = nil;
  id<AVPlayerItemMetadataOutputPushDelegate> d = [self _apxDelegate:&queue];
  if (item._apxReady && d && queue && !item.asset._apxStream) {
    [self _apxNew:item.asset];
    double place, speed;
    [item _apxClock:&place speed:&speed];
    if (isnan(_told) || speed < 0) for (ApxNoteTrack *t in _tracks) t->_toldRank = -1;
    if (speed < 0) return;
    for (ApxNoteTrack *t in _tracks)
      if (t->_open) [self _apxLook:t of:item until:place + (speed > 0 ? MAX(0, MIN(60, _advanceIntervalForDelegateInvocation)) : 0) to:queue];
    _told = place;
    return;
  }
  ApxStream *stream = item._apxReady ? item.asset._apxStream : nil;
  if (!stream || !d || !queue) return;
  if (stream != _stream) {
    [_loader cancel];
    _stream = stream;
    _loader = [[ApxStreamLoader alloc] initWithStream:stream asset:item.asset];
    _notes = [NSMutableDictionary dictionary];
    _order = [NSMutableArray array];
    _told = NAN;
  }
  double place, speed;
  [item _apxClock:&place speed:&speed];
  double until = place + (speed > 0 ? MAX(0, MIN(60, _advanceIntervalForDelegateInvocation)) : 0);
  // UNDOCUMENTED: a jump tells nothing of what was in force there, and backwards nothing comes. It may have run on since it began.
  if (speed < 0) _told = place;
  else if (isnan(_told)) @synchronized(item) { _told = item->_place - 1e-3; }
  ApxStreamSegment *s = [stream segmentAt:MAX(0, _told)];
  if (s && s->_missing) s = [stream behind:s->_number];
  for (int i = 0; s && i < KEPT && s->_start <= until; i++) {
    NSArray<ApxStreamNote *> *notes = _notes[@(s->_number)];
    if (!notes) {
      [self _apxLoad:s];
      return;
    }
    double end = s->_start + s->_seconds;
    ApxStreamSegment *next = [stream behind:s->_number];
    // One that lies a little outside of its segment is told with it.
    for (ApxStreamNote *n in notes) {
      double at = MAX(s->_start, MIN(n->_place, end - 1e-3));
      if (at <= _told || at > until) continue;
      CMTime time = CMTimeMakeWithSeconds(MAX(0, n->_place), 90000);
      NSMutableArray *items = [NSMutableArray array];
      for (AVMetadataItem *one in ApxMetadataOfTags(n->_tag, time)) if (!_identifiers || [_identifiers containsObject:one.identifier]) [items addObject:one];
      if (!items.count) continue;
      AVTimedMetadataGroup *group = [[AVTimedMetadataGroup alloc] initWithItems:items timeRange:CMTimeRangeMake(time, isnan(n->_length) ? kCMTimeIndefinite : CMTimeMakeWithSeconds(n->_length, 90000))];
      if ([d respondsToSelector:@selector(metadataOutput:didOutputTimedMetadataGroups:fromPlayerItemTrack:)])
        dispatch_async(queue, ^{ [d metadataOutput:self didOutputTimedMetadataGroups:@[ group ] fromPlayerItemTrack:nil]; });
    }
    if (until < end || !next) {
      if (speed > 0 && next && !_notes[@(next->_number)] && end - until < 3) [self _apxLoad:next];
      break;
    }
    _told = MAX(_told, end - 5e-4);
    s = next;
  }
  _told = MAX(_told, until);
}
@end

// ---- An item's own ----
@interface ApxItemNotes : NSObject <AVPlayerItemMetadataOutputPushDelegate>
@end
@implementation ApxItemNotes {
 @package
  __weak AVPlayerItem *_item;
  AVPlayerItemMetadataOutput *_output;
  NSArray *_last;
}
- (void)metadataOutput:(AVPlayerItemMetadataOutput *)output didOutputTimedMetadataGroups:(NSArray<AVTimedMetadataGroup *> *)groups fromPlayerItemTrack:(AVPlayerItemTrack *)track {
  AVPlayerItem *item = _item;
  SET_KEY(item, "timedMetadata", _last = groups.lastObject.items);
}
@end
@implementation AVPlayerItem (ApxNotes)
// It costs a second look at every segment, so it begins with the first one who asks or observes.
- (ApxItemNotes *)_apxNotes {
  ApxItemNotes *n = objc_getAssociatedObject(self, @selector(timedMetadata));
  if (n) return n;
  n = [ApxItemNotes new];
  n->_item = self;
  n->_output = [[AVPlayerItemMetadataOutput alloc] initWithIdentifiers:nil];
  objc_setAssociatedObject(self, @selector(timedMetadata), n, OBJC_ASSOCIATION_RETAIN);
  [n->_output setDelegate:n queue:nil];
  [n->_output _apxGoesTo:self];  // not among `outputs`, which are the app's
  return n;
}
- (NSArray<AVMetadataItem *> *)timedMetadata { return self._apxNotes->_last; }

// ---- Date ranges ----
- (NSArray *)mediaDataCollectors { return objc_getAssociatedObject(self, @selector(mediaDataCollectors)) ?: @[]; }
- (void)_apxCollectors:(NSArray *)all { objc_setAssociatedObject(self, @selector(mediaDataCollectors), all, OBJC_ASSOCIATION_COPY); }
- (void)addMediaDataCollector:(AVPlayerItemMediaDataCollector *)one {
  if (!one || [self.mediaDataCollectors containsObject:one]) return;
  [self _apxCollectors:[self.mediaDataCollectors arrayByAddingObject:one]];
  if ([one isKindOfClass:AVPlayerItemMetadataCollector.class]) ApxOnMain(^{ [(AVPlayerItemMetadataCollector *)one _apxLook:self]; });
}
- (void)removeMediaDataCollector:(AVPlayerItemMediaDataCollector *)one {
  NSMutableArray *all = [self.mediaDataCollectors mutableCopy];
  [all removeObject:one];
  [self _apxCollectors:all];
}
@end
@implementation AVPlayerItemMediaDataCollector
@end
@implementation AVPlayerItemMetadataCollector {
  NSSet<NSString *> *_identifiers, *_labels;  // nil: all
  NSArray<ApxStreamDates *> *_given;          // the main thread's
}
- (instancetype)init { return [self initWithIdentifiers:nil classifyingLabels:nil]; }
- (instancetype)initWithIdentifiers:(NSArray *)identifiers classifyingLabels:(NSArray *)labels {
  if ((self = [super init])) {
    _identifiers = identifiers ? [NSSet setWithArray:identifiers] : nil;
    _labels = labels ? [NSSet setWithArray:labels] : nil;
  }
  return self;
}
- (void)setDelegate:(id<AVPlayerItemMetadataCollectorPushDelegate>)delegate queue:(dispatch_queue_t)queue {
  @synchronized(self) {
    _delegate = delegate;
    _delegateQueue = delegate ? queue ?: dispatch_get_main_queue() : nil;
  }
}
// UNDOCUMENTED: which attributes become items: all but those that the group itself has.
- (AVDateRangeMetadataGroup *)_apxGroup:(ApxStreamDates *)d {
  NSMutableArray *items = [NSMutableArray array];
  NSDate *from = [NSDate dateWithTimeIntervalSince1970:d->_from];
  for (NSString *key in [d->_says.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    if ([@[ @"ID", @"CLASS", @"START-DATE", @"END-DATE" ] containsObject:key]) continue;
    id value = d->_says[key];
    NSString *type = [value isKindOfClass:NSString.class] ? @"com.apple.metadata.datatype.UTF-8" : [value isKindOfClass:NSNumber.class] ? @"com.apple.metadata.datatype.float64" : @"com.apple.metadata.datatype.raw-data";
    AVMutableMetadataItem *one = [ApxMetadataItem(AVMetadataKeySpaceHLSDateRange, key, value, type) mutableCopy];
    one.startDate = from;
    if (!isnan(d->_until)) one.duration = CMTimeMakeWithSeconds(MAX(0, d->_until - d->_from), 1000);
    if (!_identifiers || [_identifiers containsObject:one.identifier]) [items addObject:[one copy]];
  }
  if (_identifiers && !items.count) return nil;
  AVDateRangeMetadataGroup *g = [[AVDateRangeMetadataGroup alloc] initWithItems:items startDate:from endDate:isnan(d->_until) ? nil : [NSDate dateWithTimeIntervalSince1970:d->_until]];
  g.uniqueID = d->_id;
  g.classifyingLabel = d->_label;
  return g;
}
- (void)_apxLook:(AVPlayerItem *)item {
  dispatch_queue_t queue;
  id<AVPlayerItemMetadataCollectorPushDelegate> d;
  @synchronized(self) {
    queue = _delegateQueue;
    d = _delegate;
  }
  NSArray<ApxStreamDates *> *dates = item._apxReady ? item.asset._apxStream.dates : nil;
  if (!d || !queue || !dates || [dates isEqual:_given]) return;
  NSMutableDictionary *before = [NSMutableDictionary dictionary];
  for (ApxStreamDates *one in _given) before[one->_id] = one;
  NSMutableArray *groups = [NSMutableArray array];
  NSMutableIndexSet *fresh = [NSMutableIndexSet indexSet], *changed = [NSMutableIndexSet indexSet];
  for (ApxStreamDates *one in dates) {
    if (_labels && !(one->_label && [_labels containsObject:one->_label])) continue;
    AVDateRangeMetadataGroup *g = [self _apxGroup:one];
    if (!g) continue;
    ApxStreamDates *old = before[one->_id];
    if (!old) [fresh addIndex:groups.count];
    else if (![old isEqual:one]) [changed addIndex:groups.count];
    [groups addObject:g];
  }
  _given = dates;
  if (fresh.count || changed.count) dispatch_async(queue, ^{ [d metadataCollector:self didCollectDateRangeMetadataGroups:groups indexesOfNewGroups:fresh indexesOfModifiedGroups:changed]; });
}
@end
