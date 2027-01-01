// Sample buffers that the app itself has: clocks, AVSampleBufferDisplayLayer and its renderer, the renderer of sounds, and the synchronizer.
#import "Check.h"
#import <AVFoundation/AVFoundation.h>

static UIViewController *top(void) { return UIApplication.sharedApplication.delegate.window.rootViewController; }
static double secs(CMTime t) { return CMTimeGetSeconds(t); }
static CMTimebaseRef base(double rate) {
  CMTimebaseRef t = NULL;
  INT(CMTimebaseCreateWithSourceClock(NULL, CMClockGetHostTimeClock(), &t), 0);
  if (rate) INT(CMTimebaseSetRate(t, rate), 0);
  return t;
}
static void clocks(void) {
  CMClockRef host = CMClockGetHostTimeClock();
  NEAR(secs(CMClockGetTime(host)), CACurrentMediaTime(), 0.05);
  INT(CFGetTypeID(host), CMClockGetTypeID());
  INT(CMClockConvertHostTimeToSystemUnits(CMClockMakeHostTimeFromSystemUnits(123456789)), 123456789);
  CMTimebaseRef t = base(0);
  INT(CFGetTypeID(t), CMTimebaseGetTypeID());
  CHECK(!secs(CMTimebaseGetTime(t)) && !CMTimebaseGetRate(t));
  CMTime third = CMTimeMake(1, 3);
  INT(CMTimebaseSetTime(t, third), 0);
  INT(CMTimeCompare(CMTimebaseGetTime(t), third), 0);  // it stands exactly there
  INT(CMTimebaseSetTime(t, kCMTimeInvalid), kCMTimebaseError_InvalidParameter);
  CHECK(CMTimebaseGetMasterClock(t) == host && !CMTimebaseGetMasterTimebase(t) && CMTimebaseGetUltimateMasterClock(t) == host);

  __block int jumps = 0, rates = 0;
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  id a = [center addObserverForName:(__bridge id)kCMTimebaseNotification_TimeJumped object:(__bridge id)t queue:nil usingBlock:^(NSNotification *n) {
    jumps++;
    CMTime at = CMTimeMakeFromDictionary((__bridge CFDictionaryRef)n.userInfo[(__bridge id)kCMTimebaseNotificationKey_EventTime]);
    CHECK(CMTIME_IS_NUMERIC(at));
  }];
  id b = [center addObserverForName:(__bridge id)kCMTimebaseNotification_EffectiveRateChanged object:(__bridge id)t queue:nil usingBlock:^(NSNotification *n) { rates++; }];
  // "Interpolates from the anchor time as though the timebase has been running at the requested rate since that time."
  CMTime now = CMClockGetTime(host);
  INT(CMTimebaseSetRateAndAnchorTime(t, 2, CMTimeMake(10, 1), CMTimeSubtract(now, CMTimeMake(5, 1))), 0);
  NEAR(secs(CMTimebaseGetTime(t)), 20, 0.2);
  INT(jumps, 1);
  INT(rates, 1);
  CMTimebaseSetRate(t, 1);  // "doesn't generate a TimeJumped notification"
  INT(jumps, 1);
  INT(rates, 2);

  CMTimebaseRef child = NULL;
  INT(CMTimebaseCreateWithSourceTimebase(NULL, t, &child), 0);
  CMTimebaseSetRate(child, 3);
  CMTimebaseSetRate(t, 0.5);
  NEAR(CMTimebaseGetEffectiveRate(child), 1.5, 1e-9);
  NEAR(CMSyncGetRelativeRate(child, t), 3, 1e-9);
  CHECK(CMTimebaseGetMasterTimebase(child) == t && CMTimebaseGetUltimateMasterClock(child) == host);
  NEAR(secs(CMSyncConvertTime(CMTimeAdd(CMTimebaseGetTime(t), CMTimeMake(1, 1)), t, child)) - secs(CMTimebaseGetTime(child)), 3, 0.2);

  // An alarm that stands with its timebase, and comes early when time jumps over it.
  __block int fired = 0;
  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_event_handler(timer, ^{ fired++; });
  dispatch_resume(timer);
  CMTimebaseSetRateAndAnchorTime(t, 0, kCMTimeZero, CMClockGetTime(host));
  INT(CMTimebaseSetTimerDispatchSourceNextFireTime(t, timer, CMTimeMake(100, 1), 0), kCMTimebaseError_InvalidParameter);
  INT(CMTimebaseAddTimerDispatchSource(t, timer), 0);
  INT(CMTimebaseSetTimerDispatchSourceNextFireTime(t, timer, CMTimeMake(100, 1), 0), 0);
  CMTimebaseSetTime(t, CMTimeMakeWithSeconds(99.9, 1000));
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
  INT(fired, 0);
  CMTimebaseSetRate(t, 1);
  WAIT(fired == 1);
  INT(CMTimebaseSetTimerDispatchSourceToFireImmediately(t, timer), 0);
  WAIT(fired == 2);
  INT(CMTimebaseRemoveTimerDispatchSource(t, timer), 0);
  dispatch_source_cancel(timer);
  __block int loops = 0;
  CFRunLoopTimerRef old = CFRunLoopTimerCreateWithHandler(NULL, kCMTimebaseFarFutureCFAbsoluteTime, kCMTimebaseVeryLongCFTimeInterval, 0, 0, ^(CFRunLoopTimerRef x) { loops++; });
  CFRunLoopAddTimer(CFRunLoopGetMain(), old, kCFRunLoopCommonModes);
  INT(CMTimebaseAddTimer(t, old, CFRunLoopGetMain()), 0);
  INT(CMTimebaseSetTimerNextFireTime(t, old, CMTimeAdd(CMTimebaseGetTime(t), CMTimeMake(1, 10)), 0), 0);
  WAIT(loops == 1);
  CMTimebaseRemoveTimer(t, old);
  CFRunLoopTimerInvalidate(old);
  CFRelease(old);
  [center removeObserver:a];
  [center removeObserver:b];
  CFRelease(child);
  CFRelease(t);
}

// A picture as make_films.py draws them, so that its number can be read.
static CVPixelBufferRef drawn(int number, OSType format) {
  CVPixelBufferRef b = NULL;
  CVPixelBufferCreate(NULL, 160, 96, format, NULL, &b);
  CVPixelBufferLockBaseAddress(b, 0);
  BOOL planes = format != kCVPixelFormatType_32BGRA;
  uint8_t *p = planes ? CVPixelBufferGetBaseAddressOfPlane(b, 0) : CVPixelBufferGetBaseAddress(b);
  size_t row = planes ? CVPixelBufferGetBytesPerRowOfPlane(b, 0) : CVPixelBufferGetBytesPerRow(b);
  static const uint8_t lower[4][4] = {{0, 0, 255, 255}, {0, 255, 0, 255}, {255, 0, 0, 255}, {128, 128, 128, 255}};
  static const uint8_t yuv[4][3] = {{82, 90, 240}, {145, 54, 34}, {41, 240, 110}, {126, 128, 128}};  // BT.601, 16 to 235
  for (size_t y = 0; y < 96; y++)
    for (size_t x = 0; x < 160; x++) {
      BOOL white = number >> (7 - x / 20) & 1;
      if (planes) p[y * row + x] = y < 48 ? (white ? 235 : 16) : yuv[x / 40][0];
      else if (y < 48) memset(p + y * row + x * 4, white ? 255 : 0, 3), p[y * row + x * 4 + 3] = 255;
      else memcpy(p + y * row + x * 4, lower[x / 40], 4);
    }
  if (planes) {
    uint8_t *c = CVPixelBufferGetBaseAddressOfPlane(b, 1);
    size_t step = CVPixelBufferGetBytesPerRowOfPlane(b, 1);
    for (size_t y = 0; y < 48; y++)
      for (size_t x = 0; x < 80; x++) c[y * step + x * 2] = y < 24 ? 128 : yuv[x / 20][1], c[y * step + x * 2 + 1] = y < 24 ? 128 : yuv[x / 20][2];
  }
  CVPixelBufferUnlockBaseAddress(b, 0);
  return b;
}
static CMSampleBufferRef CF_RETURNS_RETAINED picture(int number, double when, OSType format) {
  CVPixelBufferRef b = drawn(number, format);
  CMVideoFormatDescriptionRef f = NULL;
  CMVideoFormatDescriptionCreateForImageBuffer(NULL, b, &f);
  CMSampleTimingInfo t = {CMTimeMake(1, 25), at(when), kCMTimeInvalid};
  CMSampleBufferRef s = NULL;
  INT(CMSampleBufferCreateReadyWithImageBuffer(NULL, b, f, &t, &s), 0);
  CVPixelBufferRelease(b);
  CFRelease(f);
  return s;
}
static void give(id<AVQueuedSampleBufferRendering> to, CMSampleBufferRef CF_CONSUMED s) {
  [to enqueueSampleBuffer:s];
  CFRelease(s);
}
static void sampleKey(CMSampleBufferRef s, CFStringRef key) {
  CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(CMSampleBufferGetSampleAttachmentsArray(s, true), 0), key, kCFBooleanTrue);
}
static int showing(AVSampleBufferDisplayLayer *l) {  // by what is drawn; -2: nothing
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(160, 96) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { [l renderInContext:c.CGContext]; }];
  CVPixelBufferRef b = [l.sampleBufferRenderer copyDisplayedPixelBuffer];
  if (!b) return -2;
  CVPixelBufferRelease(b);
  return number_of_image(image.CGImage, YES);
}
@interface Seen : NSObject
@property NSMutableArray *all;
@end
@implementation Seen
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
  @synchronized(self) {
    [self.all addObject:[o valueForKeyPath:path] ?: NSNull.null];
  }
}
@end

static void layers(void) {
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer layer];
  l.frame = CGRectMake(0, 0, 160, 96);
  [top().view.layer addSublayer:l];
  SAME(l.videoGravity, AVLayerVideoGravityResizeAspect);
  CHECK(!l.controlTimebase && l.timebase && l.preventsDisplaySleepDuringVideoPlayback && l.readyForMoreMediaData && !l.readyForDisplay);
  INT(l.status, AVQueuedSampleBufferRenderingStatusUnknown);
  Seen *seen = [Seen new];
  seen.all = [NSMutableArray array];
  [l addObserver:seen forKeyPath:@"status" options:0 context:NULL];
  [l addObserver:seen forKeyPath:@"readyForDisplay" options:0 context:NULL];

  // Time stands: what is due is seen, and what is not waits.
  CMTimebaseRef t = base(0);
  l.controlTimebase = t;
  CHECK(l.controlTimebase == t && l.timebase == t);
  give(l, picture(5, 1, kCVPixelFormatType_32BGRA));
  INT(l.status, AVQueuedSampleBufferRenderingStatusRendering);
  give(l, picture(9, 2, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange));
  give(l, picture(7, 1.5, kCVPixelFormatType_32BGRA));
  WAIT(l.hasSufficientMediaDataForReliablePlaybackStart);
  INT(showing(l), -2);
  CMTimebaseSetTime(t, at(1.2));
  WAIT(l.readyForDisplay);
  INT(showing(l), 5);
  CMTimebaseSetTime(t, at(1.6));
  WAIT(showing(l) == 7);
  CMTimebaseSetTime(t, at(2));
  WAIT(showing(l) == 9);

  // Two at once: the first of them was never seen.
  give(l, picture(20, 3, kCVPixelFormatType_32BGRA));
  give(l, picture(21, 3.1, kCVPixelFormatType_32BGRA));
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  CMTimebaseSetTime(t, at(4));
  WAIT(showing(l) == 21);
  __block AVVideoPerformanceMetrics *m = nil;
  [l.sampleBufferRenderer loadVideoPerformanceMetricsWithCompletionHandler:^(AVVideoPerformanceMetrics *got) { m = got; }];
  WAIT(m);
  INT(m.totalNumberOfFrames, 5);
  INT(m.numberOfDroppedFrames, 1);

  // At once, whatever its time; not at all; and nothing from a time on.
  CMSampleBufferRef now = picture(33, 100, kCVPixelFormatType_32BGRA);
  sampleKey(now, kCMSampleAttachmentKey_DisplayImmediately);
  give(l, now);
  WAIT(showing(l) == 33);
  CMSampleBufferRef hidden = picture(34, 4, kCVPixelFormatType_32BGRA);
  sampleKey(hidden, kCMSampleAttachmentKey_DoNotDisplay);
  give(l, hidden);
  CMSampleBufferRef empty = NULL;
  CMSampleTimingInfo when = {kCMTimeInvalid, at(5), kCMTimeInvalid};
  INT(CMSampleBufferCreateReady(NULL, NULL, NULL, 0, 1, &when, 0, NULL, &empty), 0);
  CMSetAttachment(empty, kCMSampleBufferAttachmentKey_EmptyMedia, kCFBooleanTrue, kCMAttachmentMode_ShouldNotPropagate);
  give(l, empty);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
  INT(showing(l), 33);
  CMTimebaseSetTime(t, at(5));
  WAIT(showing(l) == -2);
  WAIT(!l.readyForDisplay);

  // A flush drops what waits and keeps what is seen; the other one drops both.
  give(l, picture(40, 5, kCVPixelFormatType_32BGRA));
  give(l, picture(41, 6, kCVPixelFormatType_32BGRA));
  WAIT(showing(l) == 40 && l.readyForDisplay);
  [l flush];
  INT(l.status, AVQueuedSampleBufferRenderingStatusUnknown);
  CMTimebaseSetTime(t, at(7));
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
  INT(showing(l), 40);
  __block BOOL flushed = NO;
  [l.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:^{ flushed = YES; }];
  WAIT(flushed);
  INT(showing(l), -2);
  WAIT(!l.readyForDisplay);
  SAME(seen.all, (@[ @1, @YES, @NO, @YES, @0, @NO ]));
  [l removeObserver:seen forKeyPath:@"status"];
  [l removeObserver:seen forKeyPath:@"readyForDisplay"];

  // The app is asked for more while there is room, and no longer.
  __block int asked = 0, sent = 0;
  __weak AVSampleBufferDisplayLayer *weak = l;
  CMTimebaseSetRateAndAnchorTime(t, 1, kCMTimeZero, CMClockGetTime(CMClockGetHostTimeClock()));
  dispatch_queue_t queue = dispatch_queue_create("samples", NULL);
  [l requestMediaDataWhenReadyOnQueue:queue usingBlock:^{
    asked++;
    while (weak.readyForMoreMediaData && sent < 60) {
      give(weak, picture(sent, sent / 50.0, kCVPixelFormatType_32BGRA));
      sent++;
    }
    if (sent == 60) [weak stopRequestingMediaData];
  }];
  WAIT(sent > 10);
  CHECK(sent < 60);
  WAIT(showing(l) == 59);
  CHECK(asked > 1);
  int before = asked;
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  INT(asked, before);
  l.controlTimebase = NULL;
  NEAR(secs(CMTimebaseGetTime(l.timebase)), CACurrentMediaTime(), 0.1);
  [l removeFromSuperlayer];
  CFRelease(t);
}

static CMSampleBufferRef CF_RETURNS_RETAINED sound(double from, int frames) {
  AudioStreamBasicDescription d = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 2, 1, 2, 1, 16, 0};
  CMAudioFormatDescriptionRef f = NULL;
  CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &f);
  CMBlockBufferRef data = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, (size_t)frames * 2, NULL, NULL, 0, (size_t)frames * 2, kCMBlockBufferAssureMemoryNowFlag, &data);
  CMSampleTimingInfo t = {CMTimeMake(1, 8000), at(from), kCMTimeInvalid};
  CMSampleBufferRef s = NULL;
  INT(CMSampleBufferCreateReady(NULL, data, f, frames, 1, &t, 1, (size_t[]){2}, &s), 0);
  CFRelease(data);
  CFRelease(f);
  return s;
}
static void together(void) {
  AVSampleBufferRenderSynchronizer *s = [AVSampleBufferRenderSynchronizer new];
  AVSampleBufferAudioRenderer *a = [AVSampleBufferAudioRenderer new];
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer layer];
  l.frame = CGRectMake(0, 0, 160, 96);
  [top().view.layer addSublayer:l];
  CHECK(!s.rate && !secs(s.currentTime) && a.volume == 1 && !a.muted);
  SAME(a.audioTimePitchAlgorithm, AVAudioTimePitchAlgorithmLowQualityZeroLatency);
  [s addRenderer:a];
  [s addRenderer:l];
  SAME(s.renderers, (@[ a, l ]));
  CHECK(a.timebase == s.timebase && l.timebase == s.timebase);
  BOOL raised = NO;
  @try {
    [[AVSampleBufferRenderSynchronizer new] addRenderer:a];
  } @catch (NSException *e) {
    raised = YES;
  }
  CHECK(raised);

  // Sounds: there is room for a while, and it comes back as time goes by.
  __block int sent = 0;
  __weak AVSampleBufferAudioRenderer *weak = a;
  [a requestMediaDataWhenReadyOnQueue:dispatch_get_main_queue() usingBlock:^{
    while (weak.readyForMoreMediaData && sent < 40) {
      give(weak, sound(sent / 10.0, 800));
      sent++;
    }
  }];
  WAIT(sent > 0);
  CHECK(sent < 40 && a.hasSufficientMediaDataForReliablePlaybackStart);
  INT(a.status, AVQueuedSampleBufferRenderingStatusRendering);
  int first = sent;
  for (int i = 0; i < 20; i++) give(l, picture(i, i / 10.0, kCVPixelFormatType_32BGRA));
  WAIT(showing(l) == 0);

  __block int rates = 0, edges = 0;
  NSMutableArray<NSNumber *> *ticks = [NSMutableArray array];
  id told = [NSNotificationCenter.defaultCenter addObserverForName:AVSampleBufferRenderSynchronizerRateDidChangeNotification object:s queue:nil usingBlock:^(NSNotification *n) { rates++; }];
  id periodic = [s addPeriodicTimeObserverForInterval:CMTimeMake(1, 4) queue:NULL usingBlock:^(CMTime t) { [ticks addObject:@(secs(t))]; }];
  id edge = [s addBoundaryTimeObserverForTimes:@[ [NSValue valueWithCMTime:at(0.3)], [NSValue valueWithCMTime:at(0.9)] ] queue:NULL usingBlock:^{ edges++; }];
  [s setRate:1 time:kCMTimeZero];
  CHECK(s.rate == 1);
  INT(rates, 1);
  WAIT(edges == 2);
  CHECK(ticks.count >= 4);
  WAIT(sent > first);
  WAIT(showing(l) == 19);
  // One that comes later hears of what is crossed from then on, however long nobody has looked.
  __block int late = 0;
  id far = [s addBoundaryTimeObserverForTimes:@[ [NSValue valueWithCMTime:at(1000)], [NSValue valueWithCMTime:at(secs(s.currentTime) + 0.3)] ] queue:NULL usingBlock:^{}];
  [s removeTimeObserver:periodic];
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
  double added = secs(s.currentTime);
  id later = [s addBoundaryTimeObserverForTimes:@[ [NSValue valueWithCMTime:at(added - 0.05)], [NSValue valueWithCMTime:at(added + 0.5)] ] queue:NULL usingBlock:^{
    CHECK(secs(s.currentTime) >= added + 0.45);
    late++;
  }];
  WAIT(late);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  INT(late, 1);
  [s removeTimeObserver:far];
  [s removeTimeObserver:later];
  s.rate = 0;
  INT(rates, 2);
  double stands = secs(s.currentTime);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  CHECK(secs(s.currentTime) == stands);
  [s removeTimeObserver:edge];
  [NSNotificationCenter.defaultCenter removeObserver:told];
  [a stopRequestingMediaData];

  // What lies ahead can be taken back, and what is heard already cannot.
  __block int answer = -1;
  [a flushFromSourceTime:at(stands + 1) completionHandler:^(BOOL done) { answer = done; }];
  WAIT(answer == 1);
  answer = -1;
  [a flushFromSourceTime:at(stands - 1) completionHandler:^(BOOL done) { answer = done; }];
  WAIT(answer == 0);
  [a flush];
  INT(a.status, AVQueuedSampleBufferRenderingStatusUnknown);

  // One leaves at a time. Asked again it leaves at another, and the first one hears NO.
  __block int one = -1, two = -1, none = -1;
  [s removeRenderer:a atTime:at(stands + 100) completionHandler:^(BOOL done) { one = done; }];
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  INT(one, -1);
  INT(s.renderers.count, 2);
  [s removeRenderer:a atTime:at(stands + 0.2) completionHandler:^(BOOL done) { two = done; }];
  WAIT(one == 0);
  INT(two, -1);
  s.rate = 1;
  WAIT(two == 1);
  SAME(s.renderers, (@[ l ]));
  CHECK(a.timebase != s.timebase);
  [s removeRenderer:a atTime:kCMTimeZero completionHandler:^(BOOL done) { none = done; }];
  WAIT(none == 0);

  // It begins when there is something to begin with, if the app wants that; or at a time of the host's.
  s.rate = 0;
  [l flushAndRemoveImage];
  s.delaysRateChangeUntilHasSufficientMediaData = YES;
  [s setRate:1 time:at(50)];
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  CHECK(s.rate == 1 && secs(s.currentTime) == 50);
  give(l, picture(77, 50, kCVPixelFormatType_32BGRA));
  WAIT(secs(s.currentTime) > 50);
  // A picture from before a flush is still seen, but is nothing to begin with; and nobody waits for one who has left.
  s.rate = 0;
  WAIT(showing(l) == 77);
  [l flush];
  INT(showing(l), 77);
  CHECK(!l.hasSufficientMediaDataForReliablePlaybackStart);
  [s addRenderer:a];
  [s setRate:1 time:at(60)];
  give(l, picture(78, 60, kCVPixelFormatType_32BGRA));
  WAIT(l.hasSufficientMediaDataForReliablePlaybackStart);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  CHECK(secs(s.currentTime) == 60);
  [s removeRenderer:a atTime:kCMTimeZero completionHandler:nil];
  WAIT(secs(s.currentTime) > 60);
  // Another block on another queue, while the first queue is busy: it runs there, and at once.
  dispatch_queue_t busy = dispatch_queue_create("busy", NULL), other = dispatch_queue_create("other", NULL);
  static char mark;
  dispatch_queue_set_specific(other, &mark, &mark, NULL);
  dispatch_suspend(busy);
  __block int wrong = 0, right = 0;
  [a requestMediaDataWhenReadyOnQueue:busy usingBlock:^{ wrong++; }];
  [a stopRequestingMediaData];
  [a requestMediaDataWhenReadyOnQueue:other usingBlock:^{
    if (dispatch_get_specific(&mark)) right++;
    else wrong++;
  }];
  WAIT(right);
  dispatch_resume(busy);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  INT(wrong, 0);
  [a stopRequestingMediaData];
  CMTime host = CMClockGetTime(CMClockGetHostTimeClock());
  [s setRate:1 time:at(10) atHostTime:CMTimeAdd(host, at(5))];
  NEAR(secs(s.currentTime), 5, 0.2);
  s.rate = 0;
  raised = NO;
  @try {
    s.rate = -1;
  } @catch (NSException *e) {
    raised = YES;
  }
  CHECK(raised);
  [l removeFromSuperlayer];
}
void check_buffers(void) {
  clocks();
  layers();
  together();
}

static void feed(NSString *name, id<AVQueuedSampleBufferRendering> to, int most) {  // a file's samples, as they are
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(name, AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
  CMSampleBufferRef b;
  for (int i = 0; i < most && (b = [o copyNextSampleBuffer]); i++) give(to, b);
  [r cancelReading];
}
// Compressed ones: with the plugin only.
void check_samples(void) {
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer layer];
  l.frame = CGRectMake(0, 0, 160, 96);
  [top().view.layer addSublayer:l];
  CMTimebaseRef t = base(0);
  l.controlTimebase = t;
  // With B-frames, in the order in which they are decoded; the last ones come although nothing follows them.
  feed(@"numbers.mp4", l, 1000);
  WAIT(showing(l) == 0);
  for (NSNumber *n in @[ @1, @7, @26, @50, @73, @74 ]) {
    CMTimebaseSetTime(t, at(n.intValue / 25.0 + 0.02));
    WAIT(showing(l) == n.intValue);
  }
  INT(l.status, AVQueuedSampleBufferRenderingStatusRendering);
  // Another stream in the same layer, in real time.
  [l flush];
  CMTimebaseSetTime(t, kCMTimeZero);
  feed(@"live.mp4", l, 1000);
  CMTimebaseSetRate(t, 1);
  WAIT(showing(l) == 9);

  // One that is damaged fails, tells so, and goes on after a flush.
  __block NSError *error = nil;
  id told = [NSNotificationCenter.defaultCenter addObserverForName:AVSampleBufferDisplayLayerFailedToDecodeNotification object:l queue:nil usingBlock:^(NSNotification *n) {
    error = n.userInfo[AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey];
  }];
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(@"live.mp4", AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
  CMSampleBufferRef whole = [o copyNextSampleBuffer], broken = NULL;
  [r cancelReading];
  CMBlockBufferRef junk = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, 64, NULL, NULL, 0, 64, kCMBlockBufferAssureMemoryNowFlag, &junk);
  CMBlockBufferFillDataBytes((char)0xff, junk, 0, 64);
  CMSampleTimingInfo when = {CMTimeMake(1, 25), kCMTimeZero, kCMTimeInvalid};
  CMSampleBufferCreateReady(NULL, junk, CMSampleBufferGetFormatDescription(whole), 1, 1, &when, 1, (size_t[]){64}, &broken);
  give(l, broken);
  CFRelease(junk);
  WAIT(error);
  INT(l.status, AVQueuedSampleBufferRenderingStatusFailed);
  INT(l.error.code, AVErrorDecodeFailed);
  CHECK(!l.readyForMoreMediaData);
  [l flushAndRemoveImage];
  CHECK(l.status == AVQueuedSampleBufferRenderingStatusUnknown && !l.error);
  give(l, whole);
  WAIT(showing(l) == 0);

  // In the background there is no decoder: a flush is needed.
  CHECK(!l.requiresFlushToResumeDecoding);
  [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidEnterBackgroundNotification object:UIApplication.sharedApplication];
  CHECK(l.requiresFlushToResumeDecoding && l.status == AVQueuedSampleBufferRenderingStatusFailed);
  [l flush];
  CHECK(!l.requiresFlushToResumeDecoding);
  [NSNotificationCenter.defaultCenter removeObserver:told];
  [l removeFromSuperlayer];
  CFRelease(t);
}
// For check.py: pictures at 0, 1 and 2.5 seconds, given at once, and nothing after them; after 8 seconds all is taken away.
void ahead_page(CALayer *in) {
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer layer];
  l.frame = CGRectMake(0, 0, 320, 192);
  [in addSublayer:l];
  CMTimebaseRef t = base(1);
  l.controlTimebase = t;
  give(l, picture(1, 0, kCVPixelFormatType_32BGRA));
  give(l, picture(2, 1, kCVPixelFormatType_32BGRA));
  give(l, picture(3, 2.5, kCVPixelFormatType_32BGRA));
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [l flushAndRemoveImage]; });
}
// A film whose time stands.
void still_page(CALayer *in) {
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer layer];
  l.frame = CGRectMake(0, 0, 320, 192);
  [in addSublayer:l];
  l.controlTimebase = base(0);
  feed(@"numbers.mp4", l, 40);
  WAIT(l.readyForDisplay);
}
// For check.py: a stream without an end, as a call has it, at (20, 60), 320 x 192.
void samples_page(CALayer *in) {
  static dispatch_source_t timer;
  static int n;
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer layer];
  l.frame = CGRectMake(0, 0, 320, 192);
  [in addSublayer:l];
  timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(0, 0));
  dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 10, 0);
  dispatch_source_set_event_handler(timer, ^{
    CMSampleBufferRef s = picture(n++ % 256, 0, kCVPixelFormatType_32BGRA);
    sampleKey(s, kCMSampleAttachmentKey_DisplayImmediately);
    give(l, s);
  });
  dispatch_resume(timer);
  WAIT(l.readyForDisplay);
}
// For check.py, under --audio on: what a renderer of sounds is heard to say, by what CHECKVIDEO_HEARD names. Nothing else plays.
static CMSampleBufferRef CF_RETURNS_RETAINED tone(double from, int frames, double hertz) {  // mono, 16 bits, 8000 Hz
  AudioStreamBasicDescription d = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 2, 1, 2, 1, 16, 0};
  CMAudioFormatDescriptionRef f = NULL;
  CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &f);
  NSMutableData *bytes = [NSMutableData dataWithLength:(size_t)frames * 2];
  int16_t *p = bytes.mutableBytes;
  for (int i = 0; i < frames; i++) p[i] = (int16_t)lround(16000 * sin(2 * M_PI * hertz * (from + i / 8000.0)));
  CMBlockBufferRef data = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, bytes.length, NULL, NULL, 0, bytes.length, kCMBlockBufferAssureMemoryNowFlag, &data);
  INT(CMBlockBufferReplaceDataBytes(bytes.bytes, data, 0, bytes.length), 0);
  CMSampleTimingInfo t = {CMTimeMake(1, 8000), at(from), kCMTimeInvalid};
  CMSampleBufferRef s = NULL;
  INT(CMSampleBufferCreateReady(NULL, data, f, frames, 1, &t, 1, (size_t[]){2}, &s), 0);
  CFRelease(data);
  CFRelease(f);
  return s;
}
void heard_page(void) {
  static AVSampleBufferRenderSynchronizer *s;
  static AVSampleBufferAudioRenderer *a;
  const char *what = getenv("CHECKVIDEO_HEARD") ?: "pcm";
  s = [AVSampleBufferRenderSynchronizer new];
  a = [AVSampleBufferAudioRenderer new];
  [s addRenderer:a];
  double end = 1;
  if (!strcmp(what, "packets")) {  // a file's AAC, as it is
    AVAssetReaderTrackOutput *o;
    AVAssetReader *r = reading(@"tone.m4a", AVMediaTypeAudio, nil, kCMTimeRangeInvalid, &o);
    for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]);) give(a, b);
    [r cancelReading];
  } else {
    for (int i = 0; i < 10; i++) give(a, tone(i / 10.0, 800, 440));
  }
  if (!strcmp(what, "flushed")) {  // what was taken back is not heard
    [a flush];
    give(a, tone(0, 4000, 880));
    end = 0.5;
  }
  a.volume = 0.25;
  a.muted = !strcmp(what, "muted");
  if (!strcmp(what, "stands")) {  // nor what waits while its time stands
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    return;
  }
  [s setRate:1 time:kCMTimeZero];
  WAIT(secs(s.currentTime) > end + 0.4);
}
