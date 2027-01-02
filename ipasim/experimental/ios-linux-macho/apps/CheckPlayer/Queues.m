// Several items: queues and loops. And layers.
#import "Clips.h"

void check_queue(void) {
  AVPlayerItem *a = item(@"short.mp4"), *b = item(@"sound.flac"), *c = item(@"film.mp4"), *bad = item(@"unknown.mp4");
  AVQueuePlayer *q = [AVQueuePlayer queuePlayerWithItems:@[ a, b ]];
  INT(q.actionAtItemEnd, AVPlayerActionAtItemEndAdvance);
  Diary *d = [Diary new];
  [d watch:q keys:@[ @"rate", @"currentItem" ]];
  [d hear:AVPlayerItemDidPlayToEndTimeNotification of:a as:@"a ends"];
  [d hear:AVPlayerItemDidPlayToEndTimeNotification of:b as:@"b ends"];
  [q play];
  WAIT([d count:@"b ends"]);
  SAME(d.lines, (@[ @"rate 1", @"currentItem sound.flac", @"a ends", @"currentItem -", @"b ends" ]));
  CHECK(!q.currentItem && !q.items.count && q.rate == 1);
  INT(q.timeControlStatus, AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate);
  SAME(q.reasonForWaitingToPlay, AVPlayerWaitingWithNoItemToPlayReason);
  CHECK([q canInsertItem:c afterItem:nil]);
  [q insertItem:c afterItem:nil];
  CHECK(q.currentItem == c && ![q canInsertItem:c afterItem:nil]);
  SAME(thrown(^{ [q insertItem:c afterItem:nil]; }), NSInvalidArgumentException);
  WAIT(q.timeControlStatus == AVPlayerTimeControlStatusPlaying);  // it goes on by itself
  [q insertItem:a afterItem:c];
  [q insertItem:b afterItem:c];
  SAME(q.items, (@[ c, b, a ]));
  [q advanceToNextItem];
  [q removeItem:a];
  SAME(q.items, @[ b ]);
  AVPlayer *other = [AVPlayer new];
  SAME(thrown(^{ [other replaceCurrentItemWithPlayerItem:b]; }), NSInvalidArgumentException);
  [q removeAllItems];
  CHECK(!q.currentItem);
  [other replaceCurrentItemWithPlayerItem:b];  // it is free now
  CHECK(other.currentItem == b);
  [other replaceCurrentItemWithPlayerItem:bad];
  WAIT(bad.status == AVPlayerItemStatusFailed);
  [d stop];
}

void check_looper(void) {
  AVQueuePlayer *q = [AVQueuePlayer new];
  AVPlayerLooper *l = [AVPlayerLooper playerLooperWithPlayer:q templateItem:item(@"film.mp4") timeRange:CMTimeRangeMake(at(0.5), at(0.5))];
  Diary *d = [Diary new];
  [d watch:l keys:@[ @"status", @"loopCount" ]];
  [q play];
  WAIT(l.loopCount >= 4);  // more often than there are copies
  SAME([d.lines subarrayWithRange:NSMakeRange(0, 5)], (@[ @"status 1", @"loopCount 1", @"loopCount 2", @"loopCount 3", @"loopCount 4" ]));
  CHECK([l.loopingPlayerItems containsObject:q.currentItem] && q.items.count == l.loopingPlayerItems.count);
  double t = CMTimeGetSeconds(q.currentTime);
  CHECK(t >= 0.5 && t <= 1);
  [l disableLooping];
  WAIT(!q.currentItem);
  [d stop];
  l = [AVPlayerLooper playerLooperWithPlayer:q templateItem:item(@"unknown.mp4")];
  WAIT(l.status == AVPlayerLooperStatusFailed);
  INT(l.error.code, AVErrorDecoderNotFound);

  l = [AVPlayerLooper playerLooperWithPlayer:q templateItem:item(@"short.mp4") timeRange:CMTimeRangeMake(at(5), at(2))];  // behind the film
  WAIT(l.status != AVPlayerLooperStatusUnknown);
  INT(l.status, AVPlayerLooperStatusFailed);
  CHECK(l.error && !q.currentItem && !l.loopCount);
  l = [AVPlayerLooper playerLooperWithPlayer:(q = [AVQueuePlayer new]) templateItem:item(@"short.mp4") timeRange:CMTimeRangeMake(at(-2), at(2.5))];
  WAIT(l.status != AVPlayerLooperStatusUnknown);
  CHECK(l.loopingPlayerItems.count && CMTimeCompare(l.loopingPlayerItems.firstObject.currentTime, kCMTimeZero) == 0);
}

void check_layer(void) {
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p];
  Diary *d = [Diary new];
  [d watch:l keys:@[ @"readyForDisplay" ]];
  l.frame = CGRectMake(0, 0, 320, 320);
  CHECK(!l.readyForDisplay && CGRectIsEmpty(l.videoRect));
  WAIT(l.readyForDisplay);
  CHECK(CGRectEqualToRect(l.videoRect, CGRectMake(0, 70, 320, 180)));
  l.videoGravity = AVLayerVideoGravityResize;
  CHECK(CGRectEqualToRect(l.videoRect, CGRectMake(0, 0, 320, 320)));
  l.videoGravity = AVLayerVideoGravityResizeAspectFill;
  NEAR(l.videoRect.size.width, 320 * 16 / 9.0, 1e-6);
  [p replaceCurrentItemWithPlayerItem:nil];
  CHECK(!l.readyForDisplay);
  SAME(d.lines, (@[ @"readyForDisplay 1", @"readyForDisplay 0" ]));
  [d stop];

  AVPlayerItem *flat = item(@"short.mp4"), *turned = item(@"turned.mov");  // the same but for how they are turned
  AVQueuePlayer *q = [AVQueuePlayer queuePlayerWithItems:@[ flat, turned ]];
  l.videoGravity = AVLayerVideoGravityResizeAspect;
  l.player = q;
  WAIT(flat.status == AVPlayerItemStatusReadyToPlay && turned.status == AVPlayerItemStatusReadyToPlay);
  CHECK(CGRectEqualToRect(l.videoRect, CGRectMake(0, 70, 320, 180)));
  [q advanceToNextItem];
  CHECK(CGRectEqualToRect(l.videoRect, CGRectMake(70, 0, 180, 320)));
}

// ---- AVPlayerViewController ----
static UIView *named(UIView *v, NSString *label) {  // what can be seen of the controls
  if (v.hidden) return nil;
  if ([v.accessibilityLabel isEqual:label] || ([v isKindOfClass:UILabel.class] && [((UILabel *)v).text isEqual:label])) return v;
  for (UIView *one in v.subviews) {
    UIView *found = named(one, label);
    if (found) return found;
  }
  return nil;
}
static void press(AVPlayerViewController *vc, NSString *label) {
  UIButton *b = (UIButton *)named(vc.view, label);
  check_result(b != nil, __FILE__, __LINE__, F(@"there is a button %@", label));
  [b sendActionsForControlEvents:UIControlEventTouchUpInside];
}
void check_controls(void) {
  // From a storyboard: like one from code, but for what is written there.
  for (int says = 0; says < 2; says++) {
    NSKeyedArchiver *to = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
    if (says) [to encodeInteger:UIModalPresentationPageSheet forKey:@"UIModalPresentationStyle"];
    [to finishEncoding];
    NSKeyedUnarchiver *from = [[NSKeyedUnarchiver alloc] initForReadingFromData:to.encodedData error:NULL];
    AVPlayerViewController *vc = [[AVPlayerViewController alloc] initWithCoder:from], *plain = [AVPlayerViewController new];
    for (NSString *key in @[ @"showsPlaybackControls", @"allowsPictureInPicturePlayback", @"updatesNowPlayingInfoCenter", @"videoGravity" ]) SAME([vc valueForKey:key], [plain valueForKey:key]);
    CHECK(vc.showsPlaybackControls);
    INT(vc.modalPresentationStyle, says ? UIModalPresentationPageSheet : UIModalPresentationFullScreen);
  }

  AVPlayerViewController *vc = [AVPlayerViewController new];
  __block int told = 0;
  __weak AVPlayerViewController *weak = vc;
  Hook *h = [Hook on:vc key:@"readyForDisplay" do:^{ told += weak.readyForDisplay; }];  // since before there is a view
  vc.player = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  [root() addChildViewController:vc];
  vc.view.frame = CGRectMake(0, 450, 390, 300);
  [root().view addSubview:vc.view];
  WAIT(vc.readyForDisplay);
  INT(told, 1);
  [h stop];
  [vc.view layoutIfNeeded];
  WAIT(named(vc.view, @"Play") && named(vc.view, @"-0:03"));
  AVPlayer *p = vc.player;  // at an end that the app has set it begins again, as at the real one
  p.currentItem.forwardPlaybackEndTime = at(0.2);
  press(vc, @"Play");
  WAIT(p.rate == 0);
  NEAR(CMTimeGetSeconds(p.currentTime), 0.2, 1e-6);
  p.currentItem.forwardPlaybackEndTime = at(1);
  p.defaultRate = 0.1;
  [p seekToTime:at(1)];
  PASS(0.1);
  press(vc, @"Play");
  WAIT(p.rate > 0);
  [p pause];
  CHECK(CMTimeGetSeconds(p.currentTime) < 1);
  WAIT(named(vc.view, @"Play"));
  vc.player = nil;  // and nothing of the old film stays
  for (NSString *label in @[ @"Play", @"Mute", @"Skip Backward 10 Seconds", @"Skip Forward 10 Seconds", @"Current position" ])
    check_result(!named(vc.view, label), __FILE__, __LINE__, F(@"%@ is still there", label));
  [vc.view removeFromSuperview];
  [vc removeFromParentViewController];
}
void check_small(void) {  // whatever the size: no control lies on another one or outside
  AVPlayerViewController *vc = [AVPlayerViewController new];
  vc.player = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  [root() addChildViewController:vc];
  [root().view addSubview:vc.view];
  WAIT(vc.player.currentItem.status == AVPlayerItemStatusReadyToPlay);
  NSArray *all = @[ @"Play", @"Mute", @"Skip Backward 10 Seconds", @"Skip Forward 10 Seconds", @"Current position", @"0:00", @"-0:03" ];
  int most = 0;
  for (NSNumber *w in @[ @100, @150, @160, @170, @207, @208, @220, @300, @311, @312, @390 ])
    for (NSNumber *h in @[ @70, @90, @119, @120, @130, @145, @146, @200, @300 ]) {
      vc.view.frame = CGRectMake(0, 300, w.doubleValue, h.doubleValue);
      [vc.view layoutIfNeeded];
      PASS(0.001);
      NSMutableArray *seen = [NSMutableArray array];
      for (NSString *label in all) {
        UIView *v = named(vc.view, label);
        if (v) [seen addObject:v];
      }
      most = MAX(most, (int)seen.count);
      CHECK([seen containsObject:named(vc.view, @"Play")]);
      for (UIView *v in seen) {
        CGRect r = [v convertRect:v.bounds toView:vc.view];
        if ([v isKindOfClass:UISlider.class]) CHECK(r.size.width >= 40);
        check_result(CGRectContainsRect(vc.view.bounds, r), __FILE__, __LINE__, F(@"%@x%@: %@ is outside", w, h, v.accessibilityLabel));
        for (UIView *o in seen)
          if (o != v && CGRectIntersectsRect(r, [o convertRect:o.bounds toView:vc.view]))
            check_result(NO, __FILE__, __LINE__, F(@"%@x%@: %@ lies on %@", w, h, v.accessibilityLabel, o.accessibilityLabel));
      }
    }
  INT(most, all.count);
  [vc.view removeFromSuperview];
  [vc removeFromParentViewController];
}
