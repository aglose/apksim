// Other films in the middle of one: a schedule of an app, or the date ranges of a stream's playlist (RFC 8216bis, appendix D). The player waits, another one
// plays, and the player's layers show that one's pictures. Everything here belongs to the main thread.
#import "AVPlayer_Private.h"
#import "Stream.h"
#include "apx.h"

#define N(name) NSNotificationName const name = @ #name;
#define S(name) NSString *const name = @ #name;
N(AVPlayerInterstitialEventMonitorEventsDidChangeNotification) N(AVPlayerInterstitialEventMonitorCurrentEventDidChangeNotification)
N(AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeNotification) N(AVPlayerInterstitialEventMonitorInterstitialEventDidFinishNotification)
S(AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeEventKey) S(AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeStatusKey)
S(AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeErrorKey) S(AVPlayerInterstitialEventMonitorInterstitialEventDidFinishEventKey)
S(AVPlayerInterstitialEventMonitorInterstitialEventDidFinishPlayoutTimeKey) S(AVPlayerInterstitialEventMonitorInterstitialEventDidFinishDidPlayEntireEventKey)
S(AVPlayerInterstitialEventNoCue) S(AVPlayerInterstitialEventJoinCue) S(AVPlayerInterstitialEventLeaveCue)
static NSString *const HLS_CLASS = @"com.apple.hls.interstitial";
static const double BEFORE = 1e-6;  // seconds: what lies at the place itself is still to come

@interface AVPlayerInterstitialEvent () {
 @package
  BOOL _fixed;     // it is in a schedule
  NSURL *_list;    // of a stream that has its films in a list, which is loaded when its time comes
  ApxStreamDates *_dates;
  NSArray<AVPlayerItem *> *_templateItems;
}
@property (nonatomic, readwrite, nullable) NSDictionary *assetListResponse;
@end
@implementation AVPlayerInterstitialEvent
@synthesize identifier = _identifier, time = _time, date = _date, templateItems = _templateItems, restrictions = _restrictions, resumptionOffset = _resumptionOffset, playoutLimit = _playoutLimit,
            plannedDuration = _plannedDuration, alignsStartWithPrimarySegmentBoundary = _alignsStartWithPrimarySegmentBoundary,
            alignsResumptionWithPrimarySegmentBoundary = _alignsResumptionWithPrimarySegmentBoundary, willPlayOnce = _willPlayOnce, supplementsPrimaryContent = _supplementsPrimaryContent,
            contentMayVary = _contentMayVary, cue = _cue, userDefinedAttributes = _userDefinedAttributes, timelineOccupancy = _timelineOccupancy;
- (instancetype)_initApxWithItem:(AVPlayerItem *)item time:(CMTime)time date:(NSDate *)date {
  if ((self = [super init])) {
    _primaryItem = item;
    _time = time;
    _date = [date copy];
    _identifier = NSUUID.UUID.UUIDString;
    _templateItems = @[];
    _userDefinedAttributes = @{};
    _resumptionOffset = kCMTimeZero;
    _playoutLimit = _plannedDuration = kCMTimeInvalid;
    _contentMayVary = YES;  // UNDOCUMENTED
    _cue = AVPlayerInterstitialEventNoCue;
  }
  return self;
}
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)item time:(CMTime)time { return [[self alloc] _initApxWithItem:item time:time date:nil]; }
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)item date:(NSDate *)date { return [[self alloc] _initApxWithItem:item time:kCMTimeInvalid date:date]; }
- (instancetype)_apxNamed:(NSString *)identifier items:(NSArray *)items restrictions:(AVPlayerInterstitialEventRestrictions)restrictions offset:(CMTime)offset limit:(CMTime)limit more:(NSDictionary *)more {
  if (identifier) _identifier = [identifier copy];
  _templateItems = [items copy] ?: @[];
  _restrictions = restrictions;
  _resumptionOffset = offset;
  _playoutLimit = limit;
  _userDefinedAttributes = [more copy] ?: @{};
  return self;
}
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)item identifier:(NSString *)identifier time:(CMTime)time templateItems:(NSArray *)items
                                    restrictions:(AVPlayerInterstitialEventRestrictions)restrictions resumptionOffset:(CMTime)offset playoutLimit:(CMTime)limit userDefinedAttributes:(NSDictionary *)more {
  return [[self interstitialEventWithPrimaryItem:item time:time] _apxNamed:identifier items:items restrictions:restrictions offset:offset limit:limit more:more];
}
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)item identifier:(NSString *)identifier date:(NSDate *)date templateItems:(NSArray *)items
                                    restrictions:(AVPlayerInterstitialEventRestrictions)restrictions resumptionOffset:(CMTime)offset playoutLimit:(CMTime)limit userDefinedAttributes:(NSDictionary *)more {
  return [[self interstitialEventWithPrimaryItem:item date:date] _apxNamed:identifier items:items restrictions:restrictions offset:offset limit:limit more:more];
}
- (id)copyWithZone:(NSZone *)zone {
  AVPlayerInterstitialEvent *e = [[AVPlayerInterstitialEvent alloc] _initApxWithItem:_primaryItem time:_time date:_date];
  [e _apxNamed:_identifier items:_templateItems restrictions:_restrictions offset:_resumptionOffset limit:_playoutLimit more:_userDefinedAttributes];
  e->_plannedDuration = _plannedDuration;
  e->_alignsStartWithPrimarySegmentBoundary = _alignsStartWithPrimarySegmentBoundary;
  e->_alignsResumptionWithPrimarySegmentBoundary = _alignsResumptionWithPrimarySegmentBoundary;
  e->_willPlayOnce = _willPlayOnce;
  e->_supplementsPrimaryContent = _supplementsPrimaryContent;
  e->_contentMayVary = _contentMayVary;
  e->_cue = _cue;
  e->_timelineOccupancy = _timelineOccupancy;
  e->_assetListResponse = _assetListResponse;
  e->_list = _list;
  e->_dates = _dates;
  return e;
}
- (void)_apxChange {
  if (_fixed) [NSException raise:NSInternalInconsistencyException format:@"An event of a schedule cannot be changed: change a copy of it, and set the schedule again"];
}
#define SETTER(type, Name, field, value) \
  - (void)set##Name:(type)v {            \
    [self _apxChange];                   \
    field = value;                       \
  }
SETTER(NSString *, Identifier, _identifier, [v copy])
SETTER(CMTime, Time, _time, v)
SETTER(NSDate *, Date, _date, [v copy])
SETTER(NSArray *, TemplateItems, _templateItems, [v copy] ?: @[])
SETTER(AVPlayerInterstitialEventRestrictions, Restrictions, _restrictions, v)
SETTER(CMTime, ResumptionOffset, _resumptionOffset, v)
SETTER(CMTime, PlayoutLimit, _playoutLimit, v)
SETTER(CMTime, PlannedDuration, _plannedDuration, v)
SETTER(BOOL, AlignsStartWithPrimarySegmentBoundary, _alignsStartWithPrimarySegmentBoundary, v)
SETTER(BOOL, AlignsResumptionWithPrimarySegmentBoundary, _alignsResumptionWithPrimarySegmentBoundary, v)
SETTER(BOOL, WillPlayOnce, _willPlayOnce, v)
SETTER(BOOL, SupplementsPrimaryContent, _supplementsPrimaryContent, v)
SETTER(BOOL, ContentMayVary, _contentMayVary, v)
SETTER(AVPlayerInterstitialEventCue, Cue, _cue, [v copy])
SETTER(NSDictionary *, UserDefinedAttributes, _userDefinedAttributes, [v copy] ?: @{})
SETTER(AVPlayerInterstitialEventTimelineOccupancy, TimelineOccupancy, _timelineOccupancy, v)
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, identifier=%@, time=%g, date=%@, items=%lu>", self.class, self, _identifier, CMTimeGetSeconds(_time), _date, (unsigned long)_templateItems.count]; }
@end

// ---- The other player ----
@interface ApxInterstitials ()
- (void)itemsEnd:(BOOL)played;  // there is nothing more to play
- (void)itemOver:(AVPlayerItem *)item;
- (AVPlayer *)primary;
@end
@interface ApxInterstitialPlayer : AVQueuePlayer {
 @package
  __weak ApxInterstitials *_home;
}
@end
@implementation ApxInterstitialPlayer
- (float)_apxGain { return MIN(super._apxGain, _home.primary._apxGain); }
- (NSArray *)_apxShownBy {
  NSArray *own = super._apxShownBy, *theirs = [_home holds:_home.primary.currentItem] ? _home.primary._apxShownBy : nil;
  return theirs ? [own arrayByAddingObjectsFromArray:theirs] : own;
}
- (void)_apxNext {
  AVPlayerItem *item = self.currentItem;
  [super _apxNext];
  [_home itemOver:item];
  if (!self.items.count) [_home itemsEnd:YES];
}
- (void)_apxItemChanged:(AVPlayerItem *)item {
  [super _apxItemChanged:item];
  [self _apxLeaveOut:item];
}
- (void)_apxShow:(AVPlayerItem *)item {
  [super _apxShow:item];
  if (item) [self _apxLeaveOut:item];  // one that was loaded before its turn may have failed then
}
- (void)_apxLeaveOut:(AVPlayerItem *)item {
  if (item.status != AVPlayerItemStatusFailed || item != self.currentItem) return;
  __weak ApxInterstitialPlayer *weak = self;
  ApxOnMain(^{  // UNDOCUMENTED: one that cannot be played is left out
    ApxInterstitialPlayer *me = weak;
    if (!me || me.currentItem != item) return;
    [me removeItem:item];
    if (!me.items.count) [me->_home itemsEnd:NO];
  });
}
@end

@implementation ApxInterstitials {
  __weak AVPlayer *_player;
  ApxInterstitialPlayer *_other;
  NSHashTable<AVPlayerInterstitialEventMonitor *> *_monitors;
  __weak AVPlayerItem *_item;           // whose events were looked at
  double _last;                         // up to where in it all events were played or left behind
  NSMutableArray<NSString *> *_there;  // the names of those that began at `_thereAt`: several can lie at one place
  double _thereAt;
  BOOL _joined, _left;                  // those of its beginning, and its end, were
 @package
  NSArray<AVPlayerInterstitialEvent *> *_own, *_theirs;  // of the app (nil: it has none), and of the playlist
  AVPlayerInterstitialEvent *_current;
  __weak AVPlayerItem *_holds;
  NSMutableSet<NSString *> *_once;
  double _began, _played, _resume;      // on the clock; seconds of what is over; where to go on
  BOOL _seeks;                          // the jump is our own
  NSURLSessionDataTask *_loads;
  id _limit;
}
+ (ApxInterstitials *)of:(AVPlayer *)player {
  if (!player->_interstitials) {
    ApxInterstitials *i = player->_interstitials = [self new];
    i->_player = player;
    i->_last = -1;
    i->_monitors = [NSHashTable weakObjectsHashTable];
    i->_once = [NSMutableSet set];
    i->_theirs = @[];
    i->_other = [[ApxInterstitialPlayer alloc] initWithItems:@[]];
    i->_other->_home = i;
  }
  return player->_interstitials;
}
- (void)dealloc {
  [_loads cancel];
  ApxCancel(_limit);
}
- (AVPlayer *)primary { return _player; }
- (AVPlayer *)player { return _other; }
- (void)join:(AVPlayerInterstitialEventMonitor *)one { [_monitors addObject:one]; }
- (NSArray<AVPlayerInterstitialEvent *> *)events { return _own ?: _theirs; }
- (void)tell:(NSNotificationName)name with:(NSDictionary *)info {
  for (id one in _monitors.allObjects) [[NSNotificationCenter defaultCenter] postNotificationName:name object:one userInfo:info];
}
- (void)change:(NSString *)key by:(dispatch_block_t)change {
  NSArray *all = _monitors.allObjects;
  for (id one in all) [one willChangeValueForKey:key];
  change();
  for (id one in all) [one didChangeValueForKey:key];
}
- (void)schedule:(NSArray *)events own:(BOOL)own {
  for (AVPlayerInterstitialEvent *e in events) e->_fixed = YES;
  [self change:@"events" by:^{
    if (own) self->_own = events;
    else self->_theirs = events;
  }];
  [self tell:AVPlayerInterstitialEventMonitorEventsDidChangeNotification with:nil];
  AVPlayer *player = _player;
  if (own && _item && _item == player.currentItem) _last = MAX(_last, _item._apxPlace - BEFORE);  // what an app sets behind the present place is over
  if (player.currentItem) [player _apxItemChanged:player.currentItem];  // the next one may be another
}
- (void)current:(AVPlayerInterstitialEvent *)event {
  if (event == _current) return;
  [self change:@"currentEvent" by:^{ self->_current = event; }];
  [self tell:AVPlayerInterstitialEventMonitorCurrentEventDidChangeNotification with:nil];
}
- (BOOL)holds:(AVPlayerItem *)item { return _holds && _holds == item; }
- (void)follow:(float)rate {
  float wanted = _current && [self holds:_player.currentItem] && _other.items.count ? rate : 0;
  if (_other.rate != wanted) _other.rate = wanted;
}
// Where in the film an event lies; NAN: nowhere (so far).
- (double)placeOf:(AVPlayerInterstitialEvent *)e of:(AVPlayerItem *)item {
  if (e.primaryItem != item || [e.cue isEqual:AVPlayerInterstitialEventJoinCue] || [e.cue isEqual:AVPlayerInterstitialEventLeaveCue]) return NAN;
  ApxStream *s = item.asset._apxStream;
  double at = e.date ? s ? [s placeOf:e.date.timeIntervalSince1970] : NAN : CMTimeGetSeconds(e.time);
  if (e.alignsStartWithPrimarySegmentBoundary && s && !isnan(at)) at = [self edge:at of:s];
  return at;
}
- (double)edge:(double)at of:(ApxStream *)s {  // the nearest boundary of two segments
  ApxStreamSegment *one = [s segmentAt:at];
  return !one ? at : at - one->_start < one->_seconds / 2 ? one->_start : one->_start + one->_seconds;
}
// A playlist that is read again, or an app that sets its events again, makes other objects of the same events.
static NSString *nameOf(AVPlayerInterstitialEvent *e) { return e.identifier ?: [NSString stringWithFormat:@"%p", e]; }
- (AVPlayerInterstitialEvent *)nextIn:(AVPlayerItem *)item until:(double)until {
  AVPlayerInterstitialEvent *best = nil;
  double first = INFINITY;
  NSString *now = _current ? nameOf(_current) : nil;
  for (AVPlayerInterstitialEvent *e in self.events) {
    if ((e.willPlayOnce && [_once containsObject:e.identifier]) || e == _current || (now && [nameOf(e) isEqual:now])) continue;
    double at = [self placeOf:e of:item];
    if ((at > _last || (at == _last && at == _thereAt && ![_there containsObject:nameOf(e)])) && at <= until && at < first) best = e, first = at;
  }
  return best;
}
- (double)nextAfter:(double)place of:(AVPlayerItem *)item {
  AVPlayerInterstitialEvent *e = item == _item ? [self nextIn:item until:INFINITY] : nil;
  return e ? MAX(place, [self placeOf:e of:item]) : INFINITY;
}
- (AVPlayerInterstitialEvent *)cued:(AVPlayerInterstitialEventCue)cue of:(AVPlayerItem *)item {
  for (AVPlayerInterstitialEvent *e in self.events) if (e.primaryItem == item && [e.cue isEqual:cue] && !(e.willPlayOnce && [_once containsObject:e.identifier])) return e;
  return nil;
}
- (BOOL)look:(AVPlayerItem *)item {
  if ([self holds:item]) return NO;
  if (item != _item) {
    _item = item;
    _last = item._apxPlace - BEFORE;
    _there = nil, _thereAt = NAN;
    _joined = _left = NO;
  }
  double place = item._apxPlace;
  AVPlayerInterstitialEvent *e = nil;
  if (!_joined) {
    _joined = YES;
    e = [self cued:AVPlayerInterstitialEventJoinCue of:item];
  }
  if (!e) e = [self nextIn:item until:place + 1e-3];
  if (!e && !_left && place >= item._apxStop - 1e-3) {
    _left = YES;
    e = [self cued:AVPlayerInterstitialEventLeaveCue of:item];
  }
  if (!e) return NO;
  double at = [self placeOf:e of:item];
  _resume = isnan(at) ? place : at;
  [self begin:e in:item];
  return YES;
}
- (void)begin:(AVPlayerInterstitialEvent *)e in:(AVPlayerItem *)item {
  double at = [self placeOf:e of:item];
  if (!isnan(at)) {
    _last = MAX(_last, at);
    if (_thereAt != at || !_there) _there = [NSMutableArray array];
    _thereAt = at;
    [_there addObject:nameOf(e)];
  }
  if (e.willPlayOnce) [_once addObject:e.identifier];
  _holds = item;
  _began = apx_now();
  _played = 0;
  [self current:e];
  if (_current != e) return;  // an app has gone on from there
  if (e->_list && !e.assetListResponse) [self load:e];
  else [self play:e];
}
- (void)play:(AVPlayerInterstitialEvent *)e {
  [_other removeAllItems];
  for (AVPlayerItem *t in e.templateItems) {
    AVPlayerItem *one = [t copy];
    one.automaticallyHandlesInterstitialEvents = NO;
    [one _apxSetTemplate:t];
    [_other insertItem:one afterItem:nil];
  }
  if (!_other.items.count) {
    ApxOnMain(^{ if (self->_current == e) [self itemsEnd:YES]; });
    return;
  }
  if (CMTIME_IS_NUMERIC(e.playoutLimit)) [self watch:e];
  [self follow:_player.rate];
}
- (double)playout { return _played + (_other.currentItem ? _other.currentItem._apxPlace : 0); }
- (void)watch:(AVPlayerInterstitialEvent *)e {
  double left = CMTimeGetSeconds(e.playoutLimit) - self.playout, rate = _other.rate;
  if (left <= 1e-3) {
    [self finish:YES offset:e.resumptionOffset];
    return;
  }
  __weak ApxInterstitials *weak = self;
  ApxCancel(_limit);
  _limit = ApxAfter(rate > 0 ? MIN(0.25, MAX(0.005, left / rate)) : 0.25, ^{
    ApxInterstitials *me = weak;
    if (me && me->_current == e) [me watch:e];
  });
}
// X-ASSET-LIST: {"ASSETS": [{"URI": ..., "DURATION": ...}]}
- (void)load:(AVPlayerInterstitialEvent *)e {
  __weak ApxInterstitials *weak = self;
  [_loads cancel];
  _loads = [NSURLSession.sharedSession dataTaskWithURL:e->_list completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    id all = data && (![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse *)response).statusCode < 400) ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
    ApxOnMain(^{ [weak loaded:[all isKindOfClass:NSDictionary.class] ? all : nil error:error of:e]; });
  }];
  [_loads resume];
}
- (void)loaded:(NSDictionary *)all error:(NSError *)error of:(AVPlayerInterstitialEvent *)e {
  if (e != _current) return;
  NSMutableArray *items = [NSMutableArray array];
  NSArray *assets = [all[@"ASSETS"] isKindOfClass:NSArray.class] ? all[@"ASSETS"] : nil;
  for (NSDictionary *a in assets) {
    NSString *uri = [a isKindOfClass:NSDictionary.class] ? a[@"URI"] : nil;
    NSURL *url = [uri isKindOfClass:NSString.class] && items.count < 100 ? [NSURL URLWithString:uri relativeToURL:e->_list].absoluteURL : nil;
    if (url && (!url.isFileURL || e->_list.isFileURL)) [items addObject:[AVPlayerItem playerItemWithURL:url]];
  }
  e.assetListResponse = all;
  e->_templateItems = items;
  NSMutableDictionary *info = [@{AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeEventKey : e,
                                 AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeStatusKey : @(all ? AVPlayerInterstitialEventAssetListResponseStatusAvailable : AVPlayerInterstitialEventAssetListResponseStatusUnavailable)} mutableCopy];
  info[AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeErrorKey] = error;
  [self tell:AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeNotification with:info];
  if (e == _current) [self play:e];
}
- (void)itemOver:(AVPlayerItem *)item { _played += item && CMTIME_IS_NUMERIC(item.duration) ? MIN(CMTimeGetSeconds(item.duration), item->_place) : 0; }
- (void)itemsEnd:(BOOL)played {
  if (_current) [self finish:played offset:_current.resumptionOffset];
}
- (void)stop:(BOOL)played {  // the film that is on
  AVPlayerInterstitialEvent *e = _current;
  double playout = self.playout;
  ApxCancel(_limit);
  _limit = nil;
  [_loads cancel];
  _loads = nil;
  [_other removeAllItems];
  [self tell:AVPlayerInterstitialEventMonitorInterstitialEventDidFinishNotification
        with:@{AVPlayerInterstitialEventMonitorInterstitialEventDidFinishEventKey : e, AVPlayerInterstitialEventMonitorInterstitialEventDidFinishPlayoutTimeKey : [NSValue valueWithCMTime:CMTimeMakeWithSeconds(playout, 1000)],
               AVPlayerInterstitialEventMonitorInterstitialEventDidFinishDidPlayEntireEventKey : @(played)}];
}
// An event is over: what begins at the same time, or in what is left out, comes next, and then the player goes on.
- (void)finish:(BOOL)played offset:(CMTime)offset {
  AVPlayerInterstitialEvent *e = _current;
  AVPlayerItem *item = _holds;
  if (!e) return;
  [self stop:played];
  if (_current != e) return;
  if (CMTIME_IS_INDEFINITE(offset)) _resume += apx_now() - _began;
  else if (CMTIME_IS_NUMERIC(offset)) _resume += MAX(0, CMTimeGetSeconds(offset));
  AVPlayerInterstitialEvent *next = item ? [self nextIn:item until:_resume] : nil;
  if (next) {
    [self begin:next in:item];
    return;
  }
  [self leave:item align:e.alignsResumptionWithPrimarySegmentBoundary];
}
- (void)leave:(AVPlayerItem *)item align:(BOOL)align {
  _last = MAX(_last, _resume);
  _holds = nil;
  [self current:nil];
  AVPlayer *player = _player;
  if (_holds || !item || player.currentItem != item) return;
  if (align && item.asset._apxStream) _resume = [self edge:_resume of:item.asset._apxStream];
  if (fabs(_resume - item._apxPlace) > 0.01) {
    _seeks = YES;
    [item _apxSeek:CMTimeMakeWithSeconds(_resume, 1000000000) done:^(BOOL finished) {}];
    _seeks = NO;
  }
  [player _apxItemChanged:item];
}
- (void)cancel:(CMTime)offset all:(BOOL)all {
  if (!_current) return;
  if (!all) {
    [self finish:NO offset:offset];
    return;
  }
  AVPlayerItem *item = _holds;
  [self stop:NO];
  if (CMTIME_IS_INDEFINITE(offset)) _resume += apx_now() - _began;
  else if (CMTIME_IS_NUMERIC(offset)) _resume += MAX(0, CMTimeGetSeconds(offset));
  [self leave:item align:NO];
}
- (void)jumped:(AVPlayerItem *)item {
  if (_seeks) return;
  if ([self holds:item]) {  // UNDOCUMENTED: who jumps away does not want the other film any more
    [self stop:NO];
    _holds = nil;
    [self current:nil];
  }
  if (item != _item) return;
  _last = item->_place - BEFORE;
  _there = nil, _thereAt = NAN;
  _left = NO;
}

// The player has gone on to another item.
- (void)shows:(AVPlayerItem *)item {
  if (!_current || [self holds:item]) return;
  [self stop:NO];
  _holds = nil;
  [self current:nil];
}

// ---- What a playlist asks for ----
static NSNumber *numberIn(NSDictionary *says, NSString *key) { return [says[key] isKindOfClass:NSNumber.class] ? says[key] : nil; }
static NSString *textIn(NSDictionary *says, NSString *key) { return [says[key] isKindOfClass:NSString.class] ? says[key] : nil; }
static AVPlayerInterstitialEvent *eventOf(ApxStreamDates *d, AVPlayerItem *item) {
  NSURL *base = item.asset._apxStream->_url;
  NSDictionary *says = d->_says;
  NSURL *(^place)(NSString *) = ^NSURL *(NSString *text) {
    NSURL *url = text ? [NSURL URLWithString:text relativeToURL:base].absoluteURL : nil;
    return url.isFileURL && !base.isFileURL ? nil : url;
  };
  NSURL *one = place(textIn(says, @"X-ASSET-URI")), *list = one ? nil : place(textIn(says, @"X-ASSET-LIST"));
  if (!one && !list) return nil;
  AVPlayerInterstitialEvent *e = [AVPlayerInterstitialEvent interstitialEventWithPrimaryItem:item date:[NSDate dateWithTimeIntervalSince1970:d->_from]];
  e.identifier = d->_id;
  if (one) e.templateItems = @[ [AVPlayerItem playerItemWithURL:one] ];
  e->_list = list;
  e->_dates = d;
  NSNumber *offset = numberIn(says, @"X-RESUME-OFFSET"), *limit = numberIn(says, @"X-PLAYOUT-LIMIT");
  e.resumptionOffset = offset ? CMTimeMakeWithSeconds(offset.doubleValue, 1000) : kCMTimeIndefinite;
  if (limit.doubleValue > 0) e.playoutLimit = CMTimeMakeWithSeconds(limit.doubleValue, 1000);
  double lasts = isnan(d->_until) ? d->_planned : d->_until - d->_from;
  if (!isnan(lasts)) e.plannedDuration = CMTimeMakeWithSeconds(lasts, 1000);
  NSArray *(^words)(NSString *) = ^(NSString *key) { return [textIn(says, key) componentsSeparatedByString:@","] ?: @[]; };
  NSArray *snap = words(@"X-SNAP"), *restrict_ = words(@"X-RESTRICT"), *cue = words(@"CUE");
  e.alignsStartWithPrimarySegmentBoundary = [snap containsObject:@"OUT"];
  e.alignsResumptionWithPrimarySegmentBoundary = [snap containsObject:@"IN"];
  if ([restrict_ containsObject:@"JUMP"]) e.restrictions |= AVPlayerInterstitialEventRestrictionConstrainsSeekingForwardInPrimaryContent;
  if ([restrict_ containsObject:@"SKIP"]) e.restrictions |= AVPlayerInterstitialEventRestrictionRequiresPlaybackAtPreferredRateForAdvancement;
  if ([cue containsObject:@"PRE"]) e.cue = AVPlayerInterstitialEventJoinCue;
  if ([cue containsObject:@"POST"]) e.cue = AVPlayerInterstitialEventLeaveCue;
  e.willPlayOnce = [cue containsObject:@"ONCE"];
  if ([textIn(says, @"X-CONTENT-MAY-VARY") isEqual:@"NO"]) e.contentMayVary = NO;
  if ([textIn(says, @"X-TIMELINE-OCCUPIES") isEqual:@"RANGE"]) e.timelineOccupancy = AVPlayerInterstitialEventTimelineOccupancyFill;
  if ([textIn(says, @"X-TIMELINE-STYLE") isEqual:@"PRIMARY"]) e.supplementsPrimaryContent = YES;
  static NSSet *known;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    known = [NSSet setWithObjects:@"X-ASSET-URI", @"X-ASSET-LIST", @"X-RESUME-OFFSET", @"X-PLAYOUT-LIMIT", @"X-SNAP", @"X-RESTRICT", @"X-CONTENT-MAY-VARY", @"X-TIMELINE-OCCUPIES", @"X-TIMELINE-STYLE", nil];
  });
  NSMutableDictionary *more = [NSMutableDictionary dictionary];
  for (NSString *key in says) if ([key hasPrefix:@"X-"] && ![known containsObject:key]) more[key] = says[key];
  e.userDefinedAttributes = more;
  return e;
}
+ (BOOL)any:(AVPlayer *)player { return player && player->_interstitials.events.count; }
+ (NSArray<NSValue *> *)ranges:(AVPlayerItem *)item {
  AVPlayer *player = item->_player;
  ApxInterstitials *i = player.currentItem == item ? player->_interstitials : nil;
  NSMutableArray *all = [NSMutableArray array];
  for (AVPlayerInterstitialEvent *e in i.events) {
    double at = [i placeOf:e of:item];
    if (isnan(at)) continue;
    // UNDOCUMENTED: how long it is. What of the item is left out for it; one that is only put in has no length.
    [all addObject:[NSValue valueWithCMTimeRange:CMTimeRangeMake(CMTimeMakeWithSeconds(at, 90000), CMTIME_IS_NUMERIC(e.resumptionOffset) ? CMTimeMaximum(kCMTimeZero, e.resumptionOffset) : kCMTimeZero)]];
  }
  return [all sortedArrayUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) { return (NSComparisonResult)CMTimeCompare(a.CMTimeRangeValue.start, b.CMTimeRangeValue.start); }];
}
+ (void)dates:(AVPlayerItem *)item {
  AVPlayer *player = item->_player;
  if (!player || player.currentItem != item) return;
  ApxInterstitials *i = player->_interstitials;
  NSArray *before = i ? i->_theirs : @[];  // most players have none
  NSMutableArray *all = [NSMutableArray array];
  BOOL other = NO;
  for (ApxStreamDates *d in item.automaticallyHandlesInterstitialEvents ? item.asset._apxStream.dates : @[]) {
    if (![d->_label isEqual:HLS_CLASS]) continue;
    AVPlayerInterstitialEvent *e = nil;
    for (AVPlayerInterstitialEvent *old in before) if (old.primaryItem == item && [old->_dates isEqual:d]) e = old;
    other |= !e;
    if (!e) e = eventOf(d, item);
    if (e) [all addObject:e];
  }
  if (!all.count && !before.count) return;
  if (other || all.count != before.count) [[self of:player] schedule:all own:NO];
}
@end

// ---- For apps ----
@implementation AVPlayerInterstitialEventMonitor {
 @package
  ApxInterstitials *_all;
}
+ (instancetype)interstitialEventMonitorWithPrimaryPlayer:(AVPlayer *)player { return [[self alloc] initWithPrimaryPlayer:player]; }
- (instancetype)initWithPrimaryPlayer:(AVPlayer *)player {
  if (!player) [NSException raise:NSInvalidArgumentException format:@"*** -[%@ initWithPrimaryPlayer:]: invalid parameter not satisfying: primaryPlayer", self.class];
  if ((self = [super init])) {
    _primaryPlayer = player;
    ApxOnMainNow(^{ self->_all = [ApxInterstitials of:player]; });
    while (!_all) usleep(1000);  // the main thread makes it
    [_all join:self];
  }
  return self;
}
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key { return NO; }
- (AVQueuePlayer *)interstitialPlayer { return (AVQueuePlayer *)_all.player; }
- (NSArray *)events { return [_all.events copy]; }
- (AVPlayerInterstitialEvent *)currentEvent { return _all->_current; }
@end
@implementation AVPlayerInterstitialEventController
@dynamic events;
+ (instancetype)interstitialEventControllerWithPrimaryPlayer:(AVPlayer *)player { return [[self alloc] initWithPrimaryPlayer:player]; }
- (void)setEvents:(NSArray<AVPlayerInterstitialEvent *> *)events {
  NSMutableArray *all = [NSMutableArray array];
  for (AVPlayerInterstitialEvent *e in events) {
    BOOL cued = [e.cue isEqual:AVPlayerInterstitialEventJoinCue] || [e.cue isEqual:AVPlayerInterstitialEventLeaveCue];
    if (!e.primaryItem || (!e.date && !CMTIME_IS_NUMERIC(e.time) && !cued))
      [NSException raise:NSInvalidArgumentException format:@"*** -[AVPlayerInterstitialEventController setEvents:]: an event needs a primary item, and a time or a date"];
    [all addObject:[e copy]];
  }
  ApxInterstitials *home = _all;
  ApxOnMainNow(^{ [home schedule:all.count ? all : nil own:YES]; });
}
- (void)cancelCurrentEventWithResumptionOffset:(CMTime)offset {
  ApxInterstitials *home = _all;
  ApxOnMainNow(^{ [home cancel:offset all:YES]; });
}
- (void)skipCurrentEvent {
  ApxInterstitials *home = _all;
  ApxOnMainNow(^{ if (home->_current) [home cancel:home->_current.resumptionOffset all:NO]; });
}
@end
