// HTTP Live Streaming: the same numbers in segments of a second. Files are enough for most of it; check.py has a server for what grows.
#import "Check.h"

static AVPlayerItemVideoOutput *gOut;
static AVPlayerItem *stream(NSString *name, AVPlayer **player) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:clip([@"hls/" stringByAppendingString:name])];
  gOut = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}];
  [item addOutput:gOut];
  *player = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status != AVPlayerItemStatusUnknown);
  return item;
}
// The number that is there after a seek, once nothing better comes any more.
static int seen(AVPlayer *p, double seconds, int wanted) {
  __block BOOL there = NO;
  [p seekToTime:at(seconds) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = done; }];
  WAIT(there);
  int n = -1;
  for (NSDate *until = [NSDate dateWithTimeIntervalSinceNow:20]; n != wanted && until.timeIntervalSinceNow > 0;) {
    CVPixelBufferRef b = [gOut copyPixelBufferForItemTime:p.currentTime itemTimeForDisplay:NULL];
    if (b) n = number_of_buffer(b);
    CVPixelBufferRelease(b);
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  return n;
}
void check_streams(void) {
  AVPlayer *p;
  AVPlayerItem *item;
  for (NSString *name in @[ @"ts.m3u8", @"locked.m3u8", @"parts.m3u8", @"main.m3u8" ]) {
    item = stream(name, &p);
    INT(item.status, AVPlayerItemStatusReadyToPlay);
    NEAR(CMTimeGetSeconds(item.duration), 3, 1e-3);
    CHECK(CGSizeEqualToSize(item.presentationSize, CGSizeMake(160, 96)));
    INT(item.tracks.count, 2);
    INT(item.asset.tracks.count, 0);
    // From one segment to another and back, at both ends of each, and over a whole one.
    int places[] = {0, 24, 25, 26, 49, 50, 74, 30, 3, 60, 59};
    for (int i = 0; i < 11; i++) INT(seen(p, places[i] / 25.0 + 0.01, places[i]), places[i]);
  }
  NSArray<AVAssetVariant *> *all = ((AVURLAsset *)item.asset).variants;
  INT(all.count, 2);
  NEAR(all[0].peakBitRate, 90000, 0);
  NEAR(all[0].averageBitRate, 80000, 0);
  CHECK(all[1].averageBitRate < 0);
  NEAR(all[0].videoAttributes.nominalFrameRate, 25, 0);
  CHECK(CGSizeEqualToSize(all[0].videoAttributes.presentationSize, CGSizeMake(160, 96)));
  SAME(all[0].videoAttributes.codecTypes, @[ @((uint32_t)'avc1') ]);

  item = stream(@"mixed.m3u8", &p);  // behind the discontinuity is another film, whose clock begins anew
  NEAR(CMTimeGetSeconds(item.duration), 2.4, 1e-3);
  int places[] = {0, 49, 50, 54, 59, 40, 52};
  for (int i = 0; i < 7; i++) INT(seen(p, places[i] / 25.0 + 0.01, places[i] < 50 ? places[i] : places[i] - 50), places[i] < 50 ? places[i] : places[i] - 50);

  item = stream(@"whole.m3u8", &p);  // one file, and it says where to begin
  NEAR(CMTimeGetSeconds(item.currentTime), 1.5, 1e-3);
  INT(seen(p, 1.77, 44), 44);
  INT(seen(p, 2.97, 74), 74);

  // Playing goes over the ends of segments without a hole.
  INT(seen(p, 0, 0), 0);
  [p play];
  int count = 0, last = 0;
  while (p.rate) {
    CMTime when;
    CVPixelBufferRef b = [gOut copyPixelBufferForItemTime:[gOut itemTimeForHostTime:CACurrentMediaTime()] itemTimeForDisplay:&when];
    if (b) {
      int n = number_of_buffer(b);
      CHECK(n >= last);
      INT(n, llround(CMTimeGetSeconds(when) * 25));
      last = n;
      count++;
    }
    CVPixelBufferRelease(b);
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  CHECK(count > 2 && last > 25);

  // What nobody can read: an empty playlist, and one whose segments are not there.
  NSURL *place = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"none.m3u8"]];
  for (NSString *text in @[ @"#EXTM3U\n", @"#EXTM3U\n#EXTINF:1,\nnowhere.ts\n#EXT-X-ENDLIST\n" ]) {
    [text writeToURL:place atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    item = [AVPlayerItem playerItemWithURL:place];
    p = [AVPlayer playerWithPlayerItem:item];
    WAIT(item.status == AVPlayerItemStatusFailed && item.error);
  }
  [@"#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://key\",KEYFORMAT=\"com.apple.streamingkeydelivery\"\n#EXTINF:1,\nnowhere.ts\n#EXT-X-ENDLIST\n"
      writeToURL:place atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  item = [AVPlayerItem playerItemWithURL:place];
  p = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status == AVPlayerItemStatusFailed);
  INT(item.error.code, AVErrorContentIsProtected);
}
