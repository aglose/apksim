// Time in one player: the order of what happens, seeks, observers and ends. Never how long something took: only that it did not take less.
#import "Clips.h"

void check_order(void) {
  AVPlayerItem *i = item(@"short.mp4");
  AVPlayer *p = [AVPlayer playerWithPlayerItem:i];
  Diary *d = [Diary new];
  [d watch:i keys:@[ @"status", @"duration", @"presentationSize", @"playbackLikelyToKeepUp" ]];
  [d watch:p keys:@[ @"rate", @"timeControlStatus", @"status" ]];
  [d hear:AVPlayerItemDidPlayToEndTimeNotification of:i as:@"end"];
  [d hear:AVPlayerRateDidChangeNotification of:p as:@"changed"];
  INT(i.status, AVPlayerItemStatusUnknown);
  INT(p.status, AVPlayerStatusUnknown);
  CHECK(CMTIME_IS_INDEFINITE(i.duration) && CMTimeCompare(p.currentTime, kCMTimeZero) == 0);
  [p play];
  INT(p.timeControlStatus, AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate);
  SAME(p.reasonForWaitingToPlay, AVPlayerWaitingWhileEvaluatingBufferingRateReason);
  NSDate *began = [NSDate date];
  WAIT([d count:@"end"]);
  CHECK(-began.timeIntervalSinceNow > 0.9);
  SAME(d.lines, (@[ @"rate 1", @"timeControlStatus 1", @"changed", @"status 1", @"duration 1", @"presentationSize 160x90", @"playbackLikelyToKeepUp 1",
                    @"status 1", @"timeControlStatus 2", @"rate 0", @"timeControlStatus 0", @"changed", @"end" ]));
  CHECK(!p.reasonForWaitingToPlay && p.rate == 0);
  INT(CMTimeCompare(p.currentTime, i.duration), 0);
  CHECK(i.canPlayFastForward && i.playbackLikelyToKeepUp && !i.playbackBufferEmpty);
  INT(i.tracks.count, i.asset.tracks.count);
  NEAR(CMTimeGetSeconds(CMTimeRangeGetEnd([i.loadedTimeRanges.firstObject CMTimeRangeValue])), 1, 0.05);

  [d.lines removeAllObjects];  // at its end it does not start again by itself
  [p play];
  WAIT(p.rate == 0);
  SAME(d.lines, (@[ @"rate 1", @"timeControlStatus 2", @"changed", @"rate 0", @"timeControlStatus 0", @"changed" ]));
  [d stop];
}

void check_loop(void) {  // as many apps do it: from the notification back to the beginning
  AVPlayerItem *i = item(@"short.mp4");
  AVPlayer *p = [AVPlayer playerWithPlayerItem:i];
  p.actionAtItemEnd = AVPlayerActionAtItemEndNone;
  __block int ends = 0;
  __weak AVPlayer *weak = p;
  id token = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:i queue:NSOperationQueue.mainQueue
                                                         usingBlock:^(NSNotification *n) {
                                                           if (++ends < 3) [weak seekToTime:kCMTimeZero];
                                                         }];
  p.rate = 2;
  WAIT(ends == 3);
  CHECK(p.rate == 2 && p.timeControlStatus == AVPlayerTimeControlStatusPlaying);
  INT(CMTimeCompare(p.currentTime, i.duration), 0);
  NSDate *later = [NSDate dateWithTimeIntervalSinceNow:0.3];
  WAIT(later.timeIntervalSinceNow < 0);
  INT(ends, 3);
  [NSNotificationCenter.defaultCenter removeObserver:token];
  SAME(thrown(^{ p.actionAtItemEnd = AVPlayerActionAtItemEndAdvance; }), NSInvalidArgumentException);
}

void check_seeks(void) {
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  NSMutableArray *done = [NSMutableArray array];
  Diary *d = [Diary new];
  [d hear:AVPlayerItemTimeJumpedNotification of:p.currentItem as:@"jump"];
  [p seekToTime:at(1) completionHandler:^(BOOL f) { [done addObject:F(@"early %d", f)]; }];  // before it is ready
  WAIT(done.count == 1);
  SAME(done, @[ @"early 1" ]);
  INT(p.currentItem.status, AVPlayerItemStatusReadyToPlay);
  INT(CMTimeCompare(p.currentTime, at(1)), 0);
  [done removeAllObjects];
  CMTime odd = CMTimeMake(1001, 600);
  [p seekToTime:at(2) completionHandler:^(BOOL f) { [done addObject:F(@"first %d", f)]; }];
  [p seekToTime:odd toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL f) { [done addObject:F(@"second %d", f)]; }];
  INT(done.count, 0);
  WAIT(done.count == 2);
  SAME(done, (@[ @"first 0", @"second 1" ]));
  CMTime now = p.currentTime;
  CHECK(now.value == odd.value && now.timescale == odd.timescale);
  INT([d count:@"jump"], 3);
  [done removeAllObjects];
  [p seekToTime:at(99) completionHandler:^(BOOL f) { [done addObject:@(f)]; }];
  WAIT(done.count);
  INT(CMTimeCompare(p.currentTime, p.currentItem.duration), 0);
  [p seekToTime:at(1) completionHandler:^(BOOL f) { [done addObject:@(f)]; }];
  [p.currentItem cancelPendingSeeks];
  WAIT(done.count == 2);
  SAME(done, (@[ @YES, @NO ]));
  SAME(thrown(^{ [p seekToTime:kCMTimeInvalid]; }), NSInvalidArgumentException);
  CHECK(![p.currentItem seekToDate:[NSDate date] completionHandler:nil]);
  [d stop];
}

void check_rates(void) {
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  Diary *d = [Diary new];
  [d hear:AVPlayerItemDidPlayToEndTimeNotification of:p.currentItem as:@"end"];
  p.defaultRate = 2;
  [p play];
  CHECK(p.rate == 2);
  WAIT(p.timeControlStatus == AVPlayerTimeControlStatusPlaying);
  double wall = CACurrentMediaTime(), place = CMTimeGetSeconds(p.currentTime);
  WAIT(CMTimeGetSeconds(p.currentTime) > place + 1);
  CHECK(CACurrentMediaTime() - wall > 0.45);
  [p pause];  // it might come to its end before the next line
  [p seekToTime:at(1.5)];
  p.currentItem.forwardPlaybackEndTime = at(2);
  [p play];
  WAIT([d count:@"end"]);
  NEAR(CMTimeGetSeconds(p.currentTime), 2, 1e-6);
  CHECK(p.rate == 0);
  p.rate = -2;  // back to the beginning, which is no end
  WAIT(p.rate == 0);
  NEAR(CMTimeGetSeconds(p.currentTime), 0, 1e-6);
  INT([d count:@"end"], 1);
  [d stop];

  SAME(thrown(^{ [p setRate:1 time:kCMTimeInvalid atHostTime:kCMTimeInvalid]; }), NSInvalidArgumentException);
  p.automaticallyWaitsToMinimizeStalling = NO;
  [p setRate:1 time:at(1) atHostTime:CMTimeMakeWithSeconds((wall = CACurrentMediaTime() + 0.5), 1000000)];
  place = CMTimeGetSeconds(p.currentTime);
  CHECK(fabs(place - 1) < 1e-6 || CACurrentMediaTime() > wall);
  WAIT(CMTimeGetSeconds(p.currentTime) > 1.1);
  [p pause];
  __block int ready = -1;
  [p prerollAtRate:1 completionHandler:^(BOOL f) { ready = f; }];
  WAIT(ready >= 0);
  INT(ready, 1);
}

void check_observers(void) {
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item(@"short.mp4")], *other = [AVPlayer new];
  NSMutableArray<NSNumber *> *times = [NSMutableArray array];
  __block int crossed = 0, removed = 0, elsewhere = 0, wrong = 0;
  id a = [p addPeriodicTimeObserverForInterval:CMTimeMake(1, 4) queue:nil usingBlock:^(CMTime t) {
    if (!NSThread.isMainThread) wrong++;
    [times addObject:@(CMTimeGetSeconds(t))];
  }];
  id b = [p addBoundaryTimeObserverForTimes:@[ [NSValue valueWithCMTime:at(0.3)], [NSValue valueWithCMTime:at(0.7)], [NSValue valueWithCMTime:at(5)] ]
                                      queue:nil usingBlock:^{ crossed++; }];
  id c = [p addPeriodicTimeObserverForInterval:CMTimeMake(1, 10) queue:nil usingBlock:^(CMTime t) { removed++; }];
  dispatch_queue_t queue = dispatch_queue_create("times", NULL);
  id e = [p addPeriodicTimeObserverForInterval:CMTimeMake(1, 10) queue:queue usingBlock:^(CMTime t) {
    if (NSThread.isMainThread) wrong++;
    elsewhere++;
  }];
  [p removeTimeObserver:c];
  Diary *d = [Diary new];
  [d hear:AVPlayerItemDidPlayToEndTimeNotification of:p.currentItem as:@"end"];
  p.rate = 0.25;
  WAIT([d count:@"end"] && times.lastObject.doubleValue > 0.99);
  INT(wrong, 0);
  int both = crossed;
  CHECK(both == 1 || both == 2);  // when nobody was there for long, both come as one
  INT(removed, 0);
  CHECK(elsewhere >= 2);
  NEAR(times.firstObject.doubleValue, 0, 0.05);
  double last = -1;  // a quarter may be late, but none is told twice and none is missing
  int quarters = 0;
  for (NSNumber *t in times) {
    CHECK(t.doubleValue >= last);
    if ((int)(t.doubleValue * 4 + 1e-6) > (int)(last * 4 + 1e-6)) quarters++;
    last = t.doubleValue;
  }
  CHECK(quarters >= 2 && times.count <= 8);
  NSUInteger before = times.count;
  [p seekToTime:at(0.5)];
  WAIT(times.count > before);  // a jump is told while it stands
  NEAR(times.lastObject.doubleValue, 0.5, 1e-6);
  INT(crossed, both);
  SAME(thrown(^{ [other removeTimeObserver:a]; }), NSInvalidArgumentException);
  for (id o in @[ a, b, e ]) [p removeTimeObserver:o];
  before = times.count;
  [p seekToTime:at(0.1)];
  NSDate *later = [NSDate dateWithTimeIntervalSinceNow:0.2];
  WAIT(later.timeIntervalSinceNow < 0);
  INT(times.count, before);
  [d stop];
}

static double now(AVPlayer *p) { return CMTimeGetSeconds(p.currentTime); }
static AVPlayer *ready(NSString *name) {
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item(name)];
  WAIT(p.currentItem.status == AVPlayerItemStatusReadyToPlay && p.status == AVPlayerStatusReadyToPlay);
  return p;
}

// Whoever asks for a seek hears of its end, whatever becomes of the item.
void check_handlers(void) {
  __block int end;
  void (^done)(BOOL) = ^(BOOL f) { end = f; };
#define ENDS(as, ...)            \
  end = -1;                      \
  @autoreleasepool { __VA_ARGS__ } \
  WAIT(end >= 0);                \
  INT(end, as)
  ENDS(0, { AVPlayer *p = ready(@"short.mp4"); [p seekToTime:at(0.5) completionHandler:done]; [p replaceCurrentItemWithPlayerItem:nil]; });
  ENDS(0, { AVPlayer *p = [AVPlayer playerWithPlayerItem:item(@"short.mp4")]; [p seekToTime:at(0.5) completionHandler:done]; [p replaceCurrentItemWithPlayerItem:item(@"film.mp4")]; });
  ENDS(0, { AVPlayer *p = [AVPlayer playerWithPlayerItem:item(@"short.mp4")]; [p seekToTime:at(0.5) completionHandler:done]; p = nil; });
  ENDS(0, { AVPlayerItem *i = item(@"short.mp4"); [i seekToTime:at(0.5) completionHandler:done]; i = nil; });
  AVQueuePlayer *q = [AVQueuePlayer new];
  ENDS(0, { [q insertItem:item(@"short.mp4") afterItem:nil]; [q insertItem:item(@"film.mp4") afterItem:nil];
            WAIT(q.currentItem.status == AVPlayerItemStatusReadyToPlay); [q seekToTime:at(0.5) completionHandler:done]; [q advanceToNextItem]; });
  ENDS(0, { [q seekToTime:at(0.5) completionHandler:done]; [q removeAllItems]; });
  ENDS(0, { AVPlayerItem *i = item(@"short.mp4"); [q insertItem:item(@"film.mp4") afterItem:nil]; [q insertItem:i afterItem:nil];
            [i seekToTime:at(0.5) completionHandler:done]; [q removeItem:i]; i = nil; });
  AVPlayerItem *kept = item(@"short.mp4");
  ENDS(0, { AVPlayer *p = [AVPlayer playerWithPlayerItem:kept]; [p seekToTime:at(0.5) completionHandler:done]; [p replaceCurrentItemWithPlayerItem:nil]; });
  __block int calls = 0;  // an app may go on from there
  AVPlayer *p = ready(@"short.mp4");
  __weak AVPlayer *weak = p;
  [p seekToTime:at(0.5) completionHandler:^(BOOL f) { calls++; [weak replaceCurrentItemWithPlayerItem:nil]; }];
  [p replaceCurrentItemWithPlayerItem:item(@"film.mp4")];
  WAIT(calls == 1 && !p.currentItem);

  // A place to go on from, and play as soon as it is ready.
  p = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  end = -1;
  [p seekToTime:at(2) completionHandler:done];
  p.defaultRate = 0.1;
  __weak AVPlayer *resumed = p;
  Hook *h = [Hook on:p.currentItem key:@"status" do:^{ [resumed play]; }];
  WAIT(end >= 0);
  INT(end, 1);
  CHECK(p.rate > 0 && now(p) >= 2);
  [h stop];
  // Taken back before it is ready: it stays at the beginning.
  p = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  end = -1;
  [p seekToTime:at(2) completionHandler:done];
  NEAR(now(p), 2, 1e-6);
  [p.currentItem cancelPendingSeeks];
  INT(end, 0);
  NEAR(now(p), 0, 0);
  [p seekToTime:kCMTimePositiveInfinity completionHandler:done];
  CHECK(CMTIME_IS_NUMERIC(p.currentTime));
  WAIT(end == 1);
  INT(CMTimeCompare(p.currentTime, p.currentItem.duration), 0);
}

// Boundaries count while time passes them and somebody listens, however late the main thread looks.
void check_crossings(void) {
  NSArray *half = @[ [NSValue valueWithCMTime:at(0.5)] ];
  __block int crossed = 0;
  void (^cross)(void) = ^{ crossed++; };
  AVPlayer *p = ready(@"film.mp4");
  [p play];
  busy(^{ return (BOOL)(now(p) > 0.6); });
  [p addBoundaryTimeObserverForTimes:half queue:nil usingBlock:cross];
  PASS(0.2);
  INT(crossed, 0);  // it was passed before
  for (int how = 0; how < 4; how++) {
    p = ready(@"film.mp4");
    crossed = 0;
    [p addBoundaryTimeObserverForTimes:half queue:nil usingBlock:cross];
    [p play];
    busy(^{ return (BOOL)(now(p) > 0.6); });
    if (how == 0) p.rate = 2;
    if (how == 1) [p pause];
    if (how == 2) [p seekToTime:at(2.5)];
    if (how == 3) [p replaceCurrentItemWithPlayerItem:nil];
    WAIT(crossed);
    PASS(0.1);
    INT(crossed, 1);
  }
  p = ready(@"film.mp4");  // over it, not through it
  crossed = 0;
  [p addBoundaryTimeObserverForTimes:half queue:nil usingBlock:cross];
  p.rate = 0.1;
  [p seekToTime:at(2)];
  PASS(0.2);
  INT(crossed, 0);
}

void check_ends(void) {
  for (int how = 0; how < 2; how++) {  // its end came while nobody looked, and then something else is asked for
    AVPlayer *p = ready(@"short.mp4");
    Diary *d = [Diary new];
    [d hear:AVPlayerItemDidPlayToEndTimeNotification of:p.currentItem as:@"end"];
    [p play];
    busy(^{ return (BOOL)(now(p) >= CMTimeGetSeconds(p.currentItem.duration)); });
    if (how) [p pause];
    p.rate = how ? 1 : 2;
    WAIT([d count:@"end"]);
    WAIT(p.rate == 0);
    [p play];  // started at its end: that is no news
    WAIT(p.rate == 0);
    INT([d count:@"end"], 1);
    [d stop];
  }
  // An end that an app moves changes where it stops, not where it is.
  AVPlayer *p = ready(@"film.mp4");
  p.rate = 0.5;
  busy(^{ return (BOOL)(now(p) > 0.6); });
  p.currentItem.forwardPlaybackEndTime = at(0.3);
  CHECK(now(p) > 0.6);
  [p seekToTime:at(2)];
  p.rate = -0.5;
  WAIT(now(p) < 1.9);
  p.currentItem.reversePlaybackEndTime = at(2.5);
  CHECK(now(p) < 1.9);
  p = ready(@"film.mp4");
  p.actionAtItemEnd = AVPlayerActionAtItemEndNone;
  p.currentItem.forwardPlaybackEndTime = at(0.2);
  Diary *d = [Diary new];
  [d hear:AVPlayerItemDidPlayToEndTimeNotification of:p.currentItem as:@"end"];
  [p play];
  WAIT([d count:@"end"] == 1);
  PASS(0.5);
  double wall = CACurrentMediaTime();
  p.currentItem.forwardPlaybackEndTime = kCMTimeInvalid;
  double place = now(p);
  CHECK(place - 0.2 <= CACurrentMediaTime() - wall + 1e-6);  // the time that it stood there was not played
  WAIT([d count:@"end"] == 2);
  NEAR(now(p), CMTimeGetSeconds(p.currentItem.duration), 1e-6);
  [d stop];
}

void check_starts(void) {
  AVPlayerItem *i = item(@"short.mp4");  // ready in one player, then in another
  AVPlayer *p = [AVPlayer playerWithPlayerItem:i], *other;
  WAIT(i.status == AVPlayerItemStatusReadyToPlay);
  [p replaceCurrentItemWithPlayerItem:nil];
  other = [AVPlayer playerWithPlayerItem:i];
  WAIT(other.status == AVPlayerStatusReadyToPlay);

  for (int before = 0; before < 2; before++) {  // an observer of the reason that pauses, when it comes and when it goes
    p = [AVPlayer playerWithPlayerItem:item(@"short.mp4")];
    __weak AVPlayer *weak = p;
    Hook *h = [Hook on:p key:@"reasonForWaitingToPlay" do:^{ if ((weak.reasonForWaitingToPlay == nil) == before) [weak pause]; }];
    [p play];
    WAIT(p.currentItem.status == AVPlayerItemStatusReadyToPlay);
    WAIT(p.rate == 0);
    INT(p.timeControlStatus, AVPlayerTimeControlStatusPaused);
    [h stop];
  }

  p = ready(@"film.mp4");
  p.automaticallyWaitsToMinimizeStalling = NO;
  CMTime never = kCMTimeInvalid;
  [p setRate:0 time:at(99) atHostTime:never];
  INT(CMTimeCompare(p.currentTime, p.currentItem.duration), 0);
  [p setRate:0 time:at(-5) atHostTime:never];
  NEAR(now(p), 0, 0);
  for (int seeks = 0; seeks < 2; seeks++) {  // a time to start at counts, also when it is not ready or a seek is under way
    p = seeks ? ready(@"film.mp4") : [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
    p.automaticallyWaitsToMinimizeStalling = NO;
    if (seeks) [p seekToTime:at(1)];
    double start = CACurrentMediaTime() + 1.5;
    [p setRate:1 time:at(2) atHostTime:CMTimeMakeWithSeconds(start, 1000000)];
    WAIT(p.currentItem.status == AVPlayerItemStatusReadyToPlay);
    PASS(0.2);
    double place = now(p), wall = CACurrentMediaTime();
    check_result(place - 2 <= MAX(0, wall - start) + 1e-6 && place >= 2, __FILE__, __LINE__, F(@"%g s before its time it is at %g", start - wall, place));
    WAIT(now(p) > 2.1);
  }
}

void check_sources(void) {  // sounds, and films from a server
  for (NSURL *url in @[ clip(@"sound.m4a"), clip(@"sound.mp3"), clip(@"sound.flac"), remote(@"film.mp4") ]) {
    AVPlayer *p = [AVPlayer playerWithURL:url];
    AVPlayerItem *i = p.currentItem;
    [p play];
    WAIT(CMTimeGetSeconds(p.currentTime) > 0.1);
    check_result(i.status == AVPlayerItemStatusReadyToPlay && CMTimeGetSeconds(i.duration) > 0.9, __FILE__, __LINE__, F(@"%@ plays: %@", url, i.error));
    CHECK((i.presentationSize.width > 0) == [url.lastPathComponent hasPrefix:@"film"]);
  }
}
