// ID3 tags in segments, and the dates and date ranges of playlists.
#import "Check.h"

@interface Listener : NSObject <AVPlayerItemMetadataOutputPushDelegate, AVPlayerItemMetadataCollectorPushDelegate>
@property (nonatomic) NSMutableArray<AVTimedMetadataGroup *> *groups;
@property (nonatomic) NSMutableArray<NSNumber *> *places;  // of the item, when each came
@property (nonatomic) NSMutableArray<NSString *> *calls;   // of the collector: "new|modified of names"
@property (nonatomic) NSArray<AVDateRangeMetadataGroup *> *ranges;
@property (nonatomic) int flushes;
@property (nonatomic, weak) AVPlayerItem *item;
@end
@implementation Listener
- (instancetype)init {
  if ((self = [super init])) _groups = [NSMutableArray array], _places = [NSMutableArray array], _calls = [NSMutableArray array];
  return self;
}
- (void)metadataOutput:(AVPlayerItemMetadataOutput *)output didOutputTimedMetadataGroups:(NSArray<AVTimedMetadataGroup *> *)groups fromPlayerItemTrack:(AVPlayerItemTrack *)track {
  [_groups addObjectsFromArray:groups];
  [_places addObject:@(CMTimeGetSeconds(_item.currentTime))];
}
- (void)outputSequenceWasFlushed:(AVPlayerItemOutput *)output { _flushes++; }
- (void)metadataCollector:(AVPlayerItemMetadataCollector *)collector didCollectDateRangeMetadataGroups:(NSArray<AVDateRangeMetadataGroup *> *)groups
       indexesOfNewGroups:(NSIndexSet *)fresh indexesOfModifiedGroups:(NSIndexSet *)changed {
  _ranges = groups;
  NSString *(^names)(NSIndexSet *) = ^(NSIndexSet *set) { return [[[groups objectsAtIndexes:set] valueForKey:@"uniqueID"] componentsJoinedByString:@","]; };
  [_calls addObject:F(@"%@|%@ of %@", names(fresh), names(changed), [[groups valueForKey:@"uniqueID"] componentsJoinedByString:@","])];
}
@end
static NSString *said(AVTimedMetadataGroup *g) {
  NSMutableArray *all = [NSMutableArray array];
  for (AVMetadataItem *i in g.items) [all addObject:F(@"%@ %@ %@", i.identifier, i.extraAttributes[AVMetadataExtraAttributeInfoKey] ?: @"-", i.stringValue ?: [[NSString alloc] initWithData:i.dataValue encoding:NSUTF8StringEncoding])];
  return F(@"%.2f %@", CMTimeGetSeconds(g.timeRange.start), [all componentsJoinedByString:@"; "]);
}
static AVPlayerItemMetadataOutput *output(AVPlayerItem *item, Listener *l, NSArray *names) {
  AVPlayerItemMetadataOutput *o = [[AVPlayerItemMetadataOutput alloc] initWithIdentifiers:names];
  [o setDelegate:l queue:dispatch_get_main_queue()];
  [item addOutput:o];
  l.item = item;
  return o;
}
static NSArray *all(Listener *l) {
  NSMutableArray *a = [NSMutableArray array];
  for (AVTimedMetadataGroup *g in l.groups) [a addObject:said(g)];
  return a;
}

void check_notes(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"notes.m3u8")];
  Listener *l = [Listener new], *some = [Listener new];
  output(item, l, nil);
  output(item, some, @[ @"id3/TXXX" ]);
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  __block int told = 0;
  AVPlayerItem *weak = item;
  id boundary = [player addBoundaryTimeObserverForTimes:@[ [NSValue valueWithCMTime:CMTimeMake(27, 10)] ] queue:nil usingBlock:^{ told++; }];
  [player play];
  WAIT(l.groups.count >= 4);
  NSArray *want = @[ @"0.00 id3/TIT2 - First", @"0.50 id3/TXXX which half", @"1.25 id3/PRIV owner@example bytes", @"2.50 id3/TIT2 - Last; id3/WXXX there http://example.com/" ];
  SAME(all(l), want);
  SAME(all(some), @[ want[1] ]);
  for (NSUInteger i = 1; i < MIN(want.count, l.places.count); i++) {
    double at = CMTimeGetSeconds(l.groups[i].timeRange.start), when = l.places[i].doubleValue;
    check_result(when >= at - 0.01 && when < at + 1, __FILE__, __LINE__, F(@"the tag of %g came at %g", at, when));
  }
  CHECK(l.groups.count && CMTIME_IS_INDEFINITE(l.groups[0].timeRange.duration));
  SAME(l.groups.firstObject.items.firstObject.commonKey, AVMetadataCommonKeyTitle);
  WAIT(told);
  // A jump: what is behind it comes again, and only that.
  [l.groups removeAllObjects];
  __block BOOL there = NO;
  [player seekToTime:CMTimeMake(1, 1) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) { there = YES; }];
  WAIT(there && l.groups.count >= 2);
  SAME(all(l), ([want subarrayWithRange:NSMakeRange(2, 2)]));
  INT(l.flushes, 1);
  [player removeTimeObserver:boundary];
  [player pause];
  CHECK(weak.timedMetadata == nil);

  // The other two ways that a stream has for them, and the property of the item.
  for (NSString *name in @[ @"packed.m3u8", @"parts.m3u8" ]) {
    item = [AVPlayerItem playerItemWithURL:remote(name)];
    l = [Listener new];
    output(item, l, nil).advanceIntervalForDelegateInvocation = 0.5;
    [player replaceCurrentItemWithPlayerItem:item];
    CHECK(item.timedMetadata == nil);
    [player play];
    WAIT(l.groups.count >= 2 && item.timedMetadata.count);
    check_result(l.groups.count >= 2, __FILE__, __LINE__, F(@"%@: %@ %@", name, all(l), item.error));
    SAME(all(l).firstObject, @"0.00 id3/TIT2 - One");
    SAME(all(l).lastObject, [name isEqual:@"packed.m3u8"] ? @"1.00 id3/TIT2 - Two" : @"0.75 id3/TIT2 - Two");
    SAME(item.timedMetadata.firstObject.identifier, @"id3/TIT2");
    if (l.places.count > 1) CHECK(l.places[1].doubleValue < CMTimeGetSeconds(l.groups[1].timeRange.start));
    [player pause];
  }
  // One whose second part is missing.
  item = [AVPlayerItem playerItemWithURL:remote(@"hole.m3u8")];
  output(item, l = [Listener new], nil).advanceIntervalForDelegateInvocation = 2;
  [player replaceCurrentItemWithPlayerItem:item];
  [player play];
  WAIT(l.groups.count >= 2);
  rest(0.3);
  SAME(all(l), ([want subarrayWithRange:NSMakeRange(0, 2)]));
  [player replaceCurrentItemWithPlayerItem:nil];
}

void check_dates(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"notes.m3u8")];
  Listener *l = [Listener new], *ads = [Listener new], *none = [Listener new];
  AVPlayerItemMetadataCollector *c = [AVPlayerItemMetadataCollector new];
  AVPlayerItemMetadataCollector *of = [[AVPlayerItemMetadataCollector alloc] initWithIdentifiers:@[ @"lsdr/X-AD-ID" ] classifyingLabels:@[ @"ad" ]];
  AVPlayerItemMetadataCollector *other = [[AVPlayerItemMetadataCollector alloc] initWithIdentifiers:nil classifyingLabels:@[ @"nobody" ]];
  [c setDelegate:l queue:dispatch_get_main_queue()];
  [of setDelegate:ads queue:dispatch_get_main_queue()];
  [other setDelegate:none queue:dispatch_get_main_queue()];
  for (AVPlayerItemMediaDataCollector *one in @[ c, of, other ]) [item addMediaDataCollector:one];
  INT(item.mediaDataCollectors.count, 3);
  CHECK(item.currentDate == nil);
  CHECK(![item seekToDate:[NSDate date] completionHandler:nil]);
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status != AVPlayerItemStatusUnknown && l.calls.count && ads.calls.count);
  SAME(l.calls, @[ @"one,two,three| of one,two,three" ]);
  SAME(ads.calls, @[ @"one| of one" ]);
  INT(none.calls.count, 0);
  AVDateRangeMetadataGroup *one = l.ranges.firstObject, *two = l.ranges.count > 1 ? l.ranges[1] : nil;
  NEAR(one.startDate.timeIntervalSince1970, 1709247600, 1e-3);
  NEAR(one.endDate.timeIntervalSince1970, 1709247600.5, 1e-3);
  SAME(one.classifyingLabel, @"ad");
  SAME([one.items valueForKey:@"identifier"], (@[ @"lsdr/DURATION", @"lsdr/X-AD-ID", @"lsdr/X-BYTES", @"lsdr/X-COUNT" ]));
  if (one.items.count == 4) {
    SAME(one.items[1].stringValue, @"a name, or two");
    SAME(one.items[2].dataValue, [NSData dataWithBytes:"\x01\xff" length:2]);
    SAME(one.items[3].numberValue, @2.5);
    SAME(one.items[3].keySpace, AVMetadataKeySpaceHLSDateRange);
  }
  NEAR(two.endDate.timeIntervalSince1970, 1709247602, 1e-3);  // where the next one of its class begins
  SAME([[one mutableCopy] class], AVMutableDateRangeMetadataGroup.class);
  SAME(((AVDateRangeMetadataGroup *)[one mutableCopy]).uniqueID, @"one");
  NEAR(item.currentDate.timeIntervalSince1970, 1709247599.5, 1e-2);
  __block int done = 0;
  CHECK([item seekToDate:[NSDate dateWithTimeIntervalSince1970:1709247601] completionHandler:^(BOOL finished) { done += finished; }]);
  WAIT(done);
  NEAR(CMTimeGetSeconds(item.currentTime), 1.5, 1e-3);
  NEAR(item.currentDate.timeIntervalSince1970, 1709247601, 1e-2);
  __block NSNumber *way = nil;
  [player seekToDate:[NSDate dateWithTimeIntervalSince1970:1709247700] completionHandler:^(BOOL finished) { way = @(finished); }];
  WAIT(way);
  SAME(way, @NO);
}

// A playlist that grows: a range that comes, one that gets its end, and one that leaves.
void check_live(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"live.m3u8")];
  Listener *l = [Listener new];
  AVPlayerItemMetadataCollector *c = [AVPlayerItemMetadataCollector new];
  [c setDelegate:l queue:dispatch_get_main_queue()];
  [item addMediaDataCollector:c];
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  WAIT(l.calls.count >= 3);
  SAME([l.calls subarrayWithRange:NSMakeRange(0, MIN(3, l.calls.count))], (@[ @"early,open| of early,open", @"late| of early,open,late", @"|open of open,late" ]));
  // Its dates go on although the tag has left the playlist.
  CHECK(item.currentDate.timeIntervalSince1970 >= 1000000 && item.currentDate.timeIntervalSince1970 < 1000100);
  [player replaceCurrentItemWithPlayerItem:nil];
}

// A great many ranges that end with the next one.
void check_many(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"many.m3u8")];
  Listener *l = [Listener new];
  AVPlayerItemMetadataCollector *c = [AVPlayerItemMetadataCollector new];
  [c setDelegate:l queue:dispatch_get_main_queue()];
  [item addMediaDataCollector:c];
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  NSDate *began = [NSDate date];
  WAIT(l.ranges.count);
  CHECK(-began.timeIntervalSinceNow < 4 * slowness());
  INT(l.ranges.count, 9000);
  if (l.ranges.count > 4) NEAR([l.ranges[3].endDate timeIntervalSinceDate:l.ranges[4].startDate], 0, 1e-3);
  SAME(l.ranges.lastObject.endDate, nil);
  [player replaceCurrentItemWithPlayerItem:nil];
}
