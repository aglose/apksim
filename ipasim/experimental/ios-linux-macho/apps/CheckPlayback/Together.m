// Other films in the middle of one, players that keep together, and what a player chooses by itself.
#import "Check.h"

static NSMutableArray<NSString *> *listen(AVPlayerInterstitialEventMonitor *m, NSMutableArray *tokens) {
  NSMutableArray *lines = [NSMutableArray array];
  __weak AVPlayerInterstitialEventMonitor *weak = m;
  void (^hear)(NSNotificationName, NSString *(^)(NSNotification *)) = ^(NSNotificationName name, NSString *(^text)(NSNotification *)) {
    [tokens addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:m queue:nil usingBlock:^(NSNotification *n) { [lines addObject:text(n)]; }]];
  };
  hear(AVPlayerInterstitialEventMonitorCurrentEventDidChangeNotification, ^(NSNotification *n) { return F(@"now %@", weak.currentEvent.identifier ?: @"none"); });
  hear(AVPlayerInterstitialEventMonitorInterstitialEventDidFinishNotification, ^(NSNotification *n) {
    AVPlayerInterstitialEvent *e = n.userInfo[AVPlayerInterstitialEventMonitorInterstitialEventDidFinishEventKey];
    CMTime played = [n.userInfo[AVPlayerInterstitialEventMonitorInterstitialEventDidFinishPlayoutTimeKey] CMTimeValue];
    return F(@"%@ %@ %.0f", e.identifier, [n.userInfo[AVPlayerInterstitialEventMonitorInterstitialEventDidFinishDidPlayEntireEventKey] boolValue] ? @"whole" : @"cut", floor(CMTimeGetSeconds(played) + 0.2));  // one that is stopped at a half may be a little over it
  });
  hear(AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeNotification, ^(NSNotification *n) {
    return F(@"list %@", n.userInfo[AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeStatusKey]);
  });
  return lines;
}
static AVPlayerInterstitialEvent *event(AVPlayerItem *item, NSString *name, double at, NSArray *files, CMTime offset, CMTime limit) {
  NSMutableArray *items = [NSMutableArray array];
  for (NSString *f in files) [items addObject:[AVPlayerItem playerItemWithURL:remote(f)]];
  return [AVPlayerInterstitialEvent interstitialEventWithPrimaryItem:item identifier:name time:CMTimeMakeWithSeconds(at, 600) templateItems:items restrictions:0 resumptionOffset:offset
                                                        playoutLimit:limit userDefinedAttributes:@{@"a" : @1}];
}

void check_events(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"notes.m3u8")];
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  AVPlayerInterstitialEventController *c = [AVPlayerInterstitialEventController interstitialEventControllerWithPrimaryPlayer:player];
  AVPlayerInterstitialEventMonitor *m = [AVPlayerInterstitialEventMonitor interstitialEventMonitorWithPrimaryPlayer:player];
  CHECK(m.interstitialPlayer == c.interstitialPlayer && m.primaryPlayer == player);
  INT(m.events.count, 0);
  AVPlayerInterstitialEvent *first = event(item, @"first", 0.5, @[ @"short.m3u8" ], kCMTimeZero, kCMTimeInvalid);
  AVPlayerInterstitialEvent *same = event(item, @"same", 0.5, @[ @"nowhere.m3u8" ], kCMTimeZero, kCMTimeInvalid);
  AVPlayerInterstitialEvent *cut = event(item, @"cut", 1.0, @[ @"short.m3u8", @"notes.m3u8" ], CMTimeMake(1, 1), CMTimeMakeWithSeconds(1.4, 600));
  AVPlayerInterstitialEvent *skipped = event(item, @"within", 1.5, @[ @"short.m3u8" ], kCMTimeZero, CMTimeMakeWithSeconds(0.3, 600));
  AVPlayerInterstitialEvent *copy = [first copy];
  SAME(copy.userDefinedAttributes, @{@"a" : @1});
  copy.willPlayOnce = YES;
  SAME(thrown(^{ c.events = @[ [AVPlayerInterstitialEvent interstitialEventWithPrimaryItem:item time:kCMTimeInvalid] ]; }), NSInvalidArgumentException);
  c.events = @[ copy, same, cut, skipped ];
  INT(m.events.count, 4);
  CHECK(thrown(^{ c.events[0].time = kCMTimeZero; }) != nil);
  NSMutableArray *tokens = [NSMutableArray array];
  NSMutableArray *lines = listen(m, tokens);
  __block int ends = 0;
  [tokens addObject:[NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:nil usingBlock:^(NSNotification *n) { ends++; }]];
  [player play];
  WAIT(m.currentEvent && m.interstitialPlayer.rate > 0);
  SAME(m.currentEvent.identifier, @"first");
  INT(player.timeControlStatus, AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate);
  SAME(player.reasonForWaitingToPlay, AVPlayerWaitingDuringInterstitialEventReason);
  NEAR(CMTimeGetSeconds(player.currentTime), 0.5, 0.06 * slowness());
  CHECK(m.interstitialPlayer.currentItem.templatePlayerItem == c.events[0].templateItems.firstObject);
  [player pause];
  NEAR(m.interstitialPlayer.rate, 0, 0);
  [player play];
  NEAR(m.interstitialPlayer.rate, 1, 0);
  WAIT([lines containsObject:@"now cut"]);
  CHECK(CMTimeGetSeconds(player.currentTime) < 1 + 0.1 * slowness());
  WAIT(ends);
  SAME(lines, (@[ @"now first", @"first whole 1", @"now same", @"same cut 0", @"now none", @"now cut", @"cut whole 1", @"now within", @"within whole 0", @"now none" ]));

  // Back to the beginning: what plays once does not come again, and a jump away from another film ends it.
  [lines removeAllObjects];
  c.events = @[ copy, cut ];
  __block BOOL there = NO;
  [player seekToTime:CMTimeMakeWithSeconds(0.4, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) { there = YES; }];
  WAIT(there);
  [player play];
  WAIT(m.currentEvent);
  SAME(m.currentEvent.identifier, @"cut");
  [c cancelCurrentEventWithResumptionOffset:CMTimeMakeWithSeconds(0.5, 600)];
  CHECK(!m.currentEvent);
  NEAR(CMTimeGetSeconds(player.currentTime), 1.5, 0.05 * slowness());
  SAME(lines, (@[ @"now cut", @"cut cut 0", @"now none" ]));
  [player pause];
  for (id t in tokens) [NSNotificationCenter.defaultCenter removeObserver:t];
}

// The same from the playlist: one before the film, one at a date with a list, one behind it.
void check_asked(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"ads.m3u8")];
  CHECK(item.automaticallyHandlesInterstitialEvents);
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  AVPlayerInterstitialEventMonitor *m = [[AVPlayerInterstitialEventMonitor alloc] initWithPrimaryPlayer:player];
  NSMutableArray *tokens = [NSMutableArray array];
  NSMutableArray *lines = listen(m, tokens);
  WAIT(item.status == AVPlayerItemStatusReadyToPlay && m.events.count);
  SAME([m.events valueForKey:@"identifier"], (@[ @"pre", @"mid", @"post" ]));
  AVPlayerInterstitialEvent *mid = m.events.count > 1 ? m.events[1] : nil;
  SAME(m.events.firstObject.cue, AVPlayerInterstitialEventJoinCue);
  CHECK(m.events.firstObject.willPlayOnce && !mid.willPlayOnce);
  INT(mid.restrictions, AVPlayerInterstitialEventRestrictionConstrainsSeekingForwardInPrimaryContent | AVPlayerInterstitialEventRestrictionRequiresPlaybackAtPreferredRateForAdvancement);
  CHECK(mid.alignsStartWithPrimarySegmentBoundary && !mid.alignsResumptionWithPrimarySegmentBoundary);
  NEAR(CMTimeGetSeconds(mid.playoutLimit), 0.5, 1e-3);
  SAME(mid.userDefinedAttributes, @{@"X-OURS" : @"yes"});
  CHECK(!mid.assetListResponse);
  __block int ends = 0;
  [tokens addObject:[NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:nil usingBlock:^(NSNotification *n) { ends++; }]];
  [player play];
  WAIT(ends);
  SAME(lines, (@[ @"now pre", @"pre whole 1", @"now none", @"now mid", @"list 0", @"mid whole 0", @"now none", @"now post", @"post whole 1", @"now none" ]));
  INT([mid.assetListResponse[@"ASSETS"] count], 2);  // as it came: one of them is no asset
  for (id t in tokens) [NSNotificationCenter.defaultCenter removeObserver:t];

  item = [AVPlayerItem playerItemWithURL:remote(@"ads.m3u8")];
  item.automaticallyHandlesInterstitialEvents = NO;
  [player replaceCurrentItemWithPlayerItem:item];
  WAIT(item.status == AVPlayerItemStatusReadyToPlay);
  INT(m.events.count, 0);
  [player replaceCurrentItemWithPlayerItem:nil];
}

void check_together(void) {
  AVPlayer *one = [AVPlayer playerWithURL:remote(@"notes.m3u8")], *two = [AVPlayer playerWithURL:remote(@"notes.m3u8")], *other = [AVPlayer playerWithURL:remote(@"short.m3u8")];
  WAIT(one.currentItem.status && two.currentItem.status && other.currentItem.status);
  AVPlayerPlaybackCoordinator *c = one.playbackCoordinator;
  CHECK(c && c == one.playbackCoordinator && c.player == one);
  INT(c.otherParticipants.count, 0);
  [one play];
  rest(0.1);
  NEAR(two.rate, 0, 0);  // nothing joins them so far
  AVPlaybackCoordinationMedium *medium = [AVPlaybackCoordinationMedium new];
  for (AVPlayer *p in @[ one, two, other ]) CHECK([p.playbackCoordinator coordinateUsingCoordinationMedium:medium error:NULL]);
  INT(medium.connectedPlaybackCoordinators.count, 3);
  NEAR(two.rate, 1, 0);
  NEAR(other.rate, 0, 0);  // another film
  NEAR(CMTimeGetSeconds(two.currentTime), CMTimeGetSeconds(one.currentTime), 0.1 * slowness());
  [two pause];
  NEAR(one.rate, 0, 0);
  __block BOOL there = NO;
  [one seekToTime:CMTimeMake(2, 1) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) { there = YES; }];
  WAIT(there);
  NEAR(CMTimeGetSeconds(two.currentTime), 2, 1e-3);
  // Suspended it goes its own way, until it proposes another time to all.
  __block int told = 0;
  id token = [NSNotificationCenter.defaultCenter addObserverForName:AVPlaybackCoordinatorSuspensionReasonsDidChangeNotification object:c queue:nil usingBlock:^(NSNotification *n) { told++; }];
  AVCoordinatedPlaybackSuspension *s = [c beginSuspensionForReason:@"looking around"];
  SAME(c.suspensionReasons, @[ @"looking around" ]);
  CHECK(fabs(s.beginDate.timeIntervalSinceNow) < 5);
  [one seekToTime:CMTimeMake(1, 1) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
  NEAR(CMTimeGetSeconds(two.currentTime), 2, 1e-3);
  [s endProposingNewTime:CMTimeMakeWithSeconds(0.5, 600)];
  INT(c.suspensionReasons.count, 0);
  INT(told, 2);
  NEAR(CMTimeGetSeconds(two.currentTime), 0.5, 1e-3);
  CHECK([c coordinateUsingCoordinationMedium:nil error:NULL] && !c.playbackCoordinationMedium);
  INT(medium.connectedPlaybackCoordinators.count, 2);
  INT([c participantLimitForWaitingOutSuspensionsWithReason:AVCoordinatedPlaybackSuspensionReasonStallRecovery], NSIntegerMax);
  [c setParticipantLimit:3 forWaitingOutSuspensionsWithReason:AVCoordinatedPlaybackSuspensionReasonStallRecovery];
  INT([c participantLimitForWaitingOutSuspensionsWithReason:AVCoordinatedPlaybackSuspensionReasonStallRecovery], 3);
  [NSNotificationCenter.defaultCenter removeObserver:token];
}

void check_criteria(void) {
  AVPlayer *player = [AVPlayer playerWithURL:remote(@"tongues.m3u8")];
  AVPlayerMediaSelectionCriteria *german = [[AVPlayerMediaSelectionCriteria alloc] initWithPreferredLanguages:@[ @"it", @"de" ] preferredMediaCharacteristics:nil];
  [player setMediaSelectionCriteria:german forMediaCharacteristic:AVMediaCharacteristicAudible];
  CHECK([player mediaSelectionCriteriaForMediaCharacteristic:AVMediaCharacteristicAudible] == german);
  AVPlayerItem *item = player.currentItem;
  WAIT(item.status);
  AVMediaSelectionGroup *sounds = [item.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
  NSString *(^now)(void) = ^{ return [item.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:sounds].displayName; };
  INT(sounds.options.count, 3);
  SAME(now(), @"Deutsch");
  [player setMediaSelectionCriteria:[[AVPlayerMediaSelectionCriteria alloc] initWithPreferredLanguages:@[ @"de" ] preferredMediaCharacteristics:@[ AVMediaCharacteristicDescribesVideoForAccessibility ]]
             forMediaCharacteristic:AVMediaCharacteristicAudible];
  SAME(now(), @"Beschreibung");
  [item selectMediaOption:sounds.options[0] inMediaSelectionGroup:sounds];  // what somebody chooses stays
  SAME(now(), @"English");
  [player setMediaSelectionCriteria:german forMediaCharacteristic:AVMediaCharacteristicAudible];
  SAME(now(), @"English");
  [item selectMediaOptionAutomaticallyInMediaSelectionGroup:sounds];
  SAME(now(), @"Deutsch");
  [player setMediaSelectionCriteria:nil forMediaCharacteristic:AVMediaCharacteristicAudible];
  SAME(now(), @"English");
  AVRouteDetector *d = [AVRouteDetector new];
  d.routeDetectionEnabled = YES;
  CHECK(!d.multipleRoutesDetected);
}

// Events that change while they are on, and items that come and go.
void check_turns(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"notes.m3u8")];
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  AVPlayerInterstitialEventController *c = [AVPlayerInterstitialEventController interstitialEventControllerWithPrimaryPlayer:player];
  NSMutableArray *tokens = [NSMutableArray array], *lines = listen(c, tokens);
  // Its second film cannot be had, and the player knows that before its turn. The same events once more, as other objects, do not begin again.
  c.events = @[ event(item, @"half", 0.2, @[ @"short.m3u8", @"nowhere.m3u8" ], kCMTimeZero, kCMTimeInvalid) ];
  [player play];
  WAIT(c.interstitialPlayer.rate > 0);
  c.events = @[ event(item, @"half", 0.2, @[ @"short.m3u8", @"nowhere.m3u8" ], kCMTimeZero, kCMTimeInvalid) ];
  SAME(c.currentEvent.identifier, @"half");
  WAIT([lines containsObject:@"now none"]);
  WAIT(CMTimeGetSeconds(player.currentTime) > 0.7);
  INT(lines.count, 3);
  // One that is set behind the present place is over.
  c.events = @[ event(item, @"behind", 0.4, @[ @"short.m3u8" ], kCMTimeZero, kCMTimeInvalid) ];
  rest(0.3);
  SAME(c.currentEvent, nil);
  // Another item ends what is on.
  double at = CMTimeGetSeconds(player.currentTime) + 0.2;
  c.events = @[ event(item, @"left", at, @[ @"short.m3u8" ], kCMTimeZero, kCMTimeInvalid) ];
  WAIT(c.interstitialPlayer.rate > 0);
  AVPlayerItem *next = [AVPlayerItem playerItemWithURL:remote(@"short.m3u8")];
  [player replaceCurrentItemWithPlayerItem:next];
  WAIT(!c.currentEvent);
  NEAR(c.interstitialPlayer.rate, 0, 0);
  WAIT(CMTimeGetSeconds(next.currentTime) > 0.2);
  [player pause];

  // An item that was loaded in the queue brings its playlist's events along.
  AVPlayerItem *first = [AVPlayerItem playerItemWithURL:remote(@"short.m3u8")], *second = [AVPlayerItem playerItemWithURL:remote(@"ads.m3u8")];
  AVQueuePlayer *queue = [AVQueuePlayer queuePlayerWithItems:@[ first, second ]];
  AVPlayerInterstitialEventMonitor *m = [AVPlayerInterstitialEventMonitor interstitialEventMonitorWithPrimaryPlayer:queue];
  WAIT(first.status == AVPlayerItemStatusReadyToPlay);
  rest(0.5 * slowness());
  [queue advanceToNextItem];
  WAIT(m.events.count == 3);
  [queue removeAllItems];
  for (id t in tokens) [NSNotificationCenter.defaultCenter removeObserver:t];
}
