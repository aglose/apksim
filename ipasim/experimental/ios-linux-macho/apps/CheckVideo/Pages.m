// Streams that a server makes up as it likes: here the app itself is that server, through the delegate of a resource loader. What it says may be wrong,
// or be meant to do harm; and it can change what it says while somebody plays it.
#import "Check.h"
#import <CommonCrypto/CommonCrypto.h>
#include <sys/stat.h>
extern int mkfifo(const char *path, mode_t mode);

@interface Pages : NSObject <AVAssetResourceLoaderDelegate>
@property NSMutableDictionary<NSString *, NSData *> *all;       // by the last part of the path; what is not here is a clip of hls/
@property NSMutableDictionary<NSString *, NSNumber *> *claimed;  // lengths that are not true
@property NSMutableArray<NSString *> *asked;                    // whose length was wanted, that is what was opened
@end
@implementation Pages
- (NSData *)dataOf:(NSString *)name {
  @synchronized(self) {
    return _all[name] ?: [NSData dataWithContentsOfURL:clip([@"hls/" stringByAppendingString:name])];
  }
}
- (void)say:(NSString *)text at:(NSString *)name {
  @synchronized(self) {
    _all[name] = [text dataUsingEncoding:NSUTF8StringEncoding];
  }
}
- (NSUInteger)opened:(NSString *)name {
  @synchronized(self) {
    return [_asked indexesOfObjectsPassingTest:^BOOL(NSString *s, NSUInteger i, BOOL *stop) { return [s isEqual:name]; }].count;
  }
}
- (BOOL)resourceLoader:(AVAssetResourceLoader *)l shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)r {
  NSString *name = r.request.URL.lastPathComponent;
  NSData *data = [self dataOf:name];
  if (!data) {
    [r finishLoadingWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:nil]];
    return YES;
  }
  if (r.contentInformationRequest) {
    @synchronized(self) {
      [_asked addObject:name];
      r.contentInformationRequest.contentLength = _claimed[name] ? _claimed[name].longLongValue : (long long)data.length;
    }
    r.contentInformationRequest.byteRangeAccessSupported = YES;
  }
  NSUInteger from = MIN((NSUInteger)r.dataRequest.requestedOffset, data.length), n = (NSUInteger)r.dataRequest.requestedLength;
  NSMutableData *part = [[data subdataWithRange:NSMakeRange(from, MIN(n, data.length - from))] mutableCopy];
  if (_claimed[name] && n <= 1 << 20) part.length = n;
  [r.dataRequest respondWithData:part];
  [r finishLoading];
  return YES;
}
@end
static AVPlayerItemVideoOutput *gOut;
static AVPlayer *gPlayer;
static Pages *gPages;
static AVPlayerItem *open_item(AVURLAsset *a) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:a];
  gOut = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}];
  [item addOutput:gOut];
  gPlayer = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status != AVPlayerItemStatusUnknown);
  return item;
}
static AVPlayerItem *open_text(NSString *text) {  // text: of the first playlist
  static NSMutableArray *kept;  // nobody else holds a delegate
  if (!kept) kept = [NSMutableArray array];
  if (!gPages) {
    gPages = [Pages new];
    gPages.all = [NSMutableDictionary dictionary];
    gPages.claimed = [NSMutableDictionary dictionary];
    gPages.asked = [NSMutableArray array];
    [kept addObject:gPages];
  }
  [gPages say:text at:@"first.m3u8"];
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL URLWithString:@"own://pages/first.m3u8"] options:nil];
  [a.resourceLoader setDelegate:gPages queue:dispatch_queue_create("pages", NULL)];
  return open_item(a);
}
static void rest(double seconds) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static void go(double seconds) {
  __block BOOL there = NO;
  [gPlayer seekToTime:at(seconds) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = YES; }];
  WAIT(there);
}
static int look(double seconds, int wanted) {  // the number that is there for that time, once nothing better comes any more; -1: none
  int n = -1;
  for (NSDate *until = [NSDate dateWithTimeIntervalSinceNow:10]; n != wanted && until.timeIntervalSinceNow > 0; rest(0.01)) {
    CVPixelBufferRef b = [gOut copyPixelBufferForItemTime:at(seconds) itemTimeForDisplay:NULL];
    if (b) n = number_of_buffer(b);
    CVPixelBufferRelease(b);
  }
  return n;
}
// Segment i of a film that goes on for as long as one likes: number n % 75 at n / 25.
static NSData *segment(int i) {
  NSMutableData *d = [[NSData dataWithContentsOfURL:clip(F(@"hls/part%d.m4s", i % 3))] mutableCopy];
  uint8_t *p = d.mutableBytes;
  uint64_t scales[] = {12800, 44100}, later = (uint64_t)(i / 3 * 3);
  int track = 0;
  for (NSUInteger at = 4; at + 16 < d.length && track < 2; at++) {
    if (memcmp(p + at, "tfdt", 4)) continue;
    uint64_t v = 0;
    for (int b = 0; b < 8; b++) v = v << 8 | p[at + 8 + (NSUInteger)b];
    v += later * scales[track++];
    for (int b = 0; b < 8; b++) p[at + 8 + (NSUInteger)b] = (uint8_t)(v >> (56 - 8 * b));
  }
  return d;
}
static NSString *playlist(int first, int count, NSString *length, NSString *before, NSString *behind) {
  NSMutableString *s = [NSMutableString stringWithFormat:@"#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:%d\n%@#EXT-X-MAP:URI=\"init.mp4\"\n", first, before];
  for (int i = first; i < first + count; i++) {
    [s appendFormat:@"#EXTINF:%@,\nlong%d.m4s\n", length, i];
    @synchronized(gPages) {
      if (!gPages.all[F(@"long%d.m4s", i)]) gPages.all[F(@"long%d.m4s", i)] = segment(i);
    }
  }
  return [s stringByAppendingString:behind];
}
static NSData *locked(NSData *data, const char *key, uint8_t iv) {
  uint8_t start[16] = {[15] = iv};
  NSMutableData *out = [NSMutableData dataWithLength:data.length + 16];
  size_t n = 0;
  INT(CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, 16, start, data.bytes, data.length, out.mutableBytes, out.length, &n), 0);
  out.length = n;
  return out;
}
#define END @"#EXT-X-ENDLIST\n"
#define FAILS(item) INT((item).status, AVPlayerItemStatusFailed)

// What must not harm the app: it hears that the film cannot be read, and goes on.
void check_hostile(void) {
  open_text(@"#EXTM3U\n#EXTINF:1,\nts0.ts\n" END);
  NSURL *here = clip(@"hls/ts0.ts");
  INT(gPlayer.currentItem.status, AVPlayerItemStatusReadyToPlay);

  // Files of the device are no business of a server's.
  FAILS(open_text(F(@"#EXTM3U\n#EXTINF:1,\n%@\n" END, here.absoluteString)));
  FAILS(open_text(F(@"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\n%@\n", clip(@"hls/ts.m3u8").absoluteString)));
  FAILS(open_text(F(@"#EXTM3U\n#EXT-X-MAP:URI=\"%@\"\n#EXTINF:1,\npart0.m4s\n" END, clip(@"hls/init.mp4").absoluteString)));
  FAILS(open_text(F(@"#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"%@\",IV=0x0\n#EXTINF:1,\nlocked0.ts\n" END, clip(@"hls/key.bin").absoluteString)));
  // And what is no file has no end, or never begins.
  NSURL *pipe = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"pipe.ts"]], *list = [pipe.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"pipe.m3u8"];
  INT(mkfifo(pipe.fileSystemRepresentation, 0600), 0);
  [@"#EXTM3U\n#EXTINF:1,\npipe.ts\n" END writeToURL:list atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  FAILS(open_item([AVURLAsset URLAssetWithURL:list options:nil]));

  // Lengths that somebody claims are no reason to make room for them.
  for (NSString *name in @[ @"ts0.ts", @"huge.mp4", @"huge.bin", @"huge.m3u8" ]) {
    gPages.claimed[name] = @2000000000000;
    if (![name isEqual:@"ts0.ts"]) gPages.all[name] = [@"#EXTM3U\n" dataUsingEncoding:NSUTF8StringEncoding];
  }
  FAILS(open_text(@"#EXTM3U\n#EXTINF:1,\n#EXT-X-BYTERANGE:1000000000000@0\nts0.ts\n" END));
  FAILS(open_text(@"#EXTM3U\n#EXTINF:1,\n#EXT-X-BYTERANGE:0@5\nts0.ts\n" END));
  FAILS(open_text(@"#EXTM3U\n#EXTINF:1,\nts0.ts\n" END));
  FAILS(open_text(@"#EXTM3U\n#EXT-X-MAP:URI=\"huge.mp4\",BYTERANGE=\"1000000000000@0\"\n#EXTINF:1,\npart0.m4s\n" END));
  FAILS(open_text(@"#EXTM3U\n#EXT-X-MAP:URI=\"huge.mp4\"\n#EXTINF:1,\npart0.m4s\n" END));
  FAILS(open_text(@"#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"huge.bin\"\n#EXTINF:1,\nlocked0.ts\n" END));
  FAILS(open_text(@"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhuge.m3u8\n"));
  gPages.claimed[@"first.m3u8"] = @2000000000;
  FAILS(open_text(@"#EXTM3U\n#EXTINF:1,\nts1.ts\n" END));
  [gPages.claimed removeAllObjects];

  // One long name that all segments share is there once.
  NSMutableString *many = [NSMutableString stringWithFormat:@"#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"%@\"\n", [@"" stringByPaddingToLength:1 << 20 withString:@"a" startingAtIndex:0]];
  for (int i = 0; i < 3000; i++) [many appendString:@"#EXTINF:1,\na\n"];
  NSDate *begin = [NSDate date];
  FAILS(open_text([many stringByAppendingString:END]));
  CHECK(-begin.timeIntervalSinceNow < 30);

  // Headers are kept for a while, but not all of them.
  NSMutableString *each = [NSMutableString stringWithString:@"#EXTM3U\n#EXT-X-TARGETDURATION:1\n"];
  for (int i = 0; i < 8; i++) {
    gPages.all[F(@"init%d.mp4", i)] = [NSData dataWithContentsOfURL:clip(@"hls/init.mp4")];
    gPages.all[F(@"long%d.m4s", i)] = segment(i);
    [each appendFormat:@"#EXT-X-MAP:URI=\"init%d.mp4\"\n#EXTINF:1,\nlong%d.m4s\n", i, i];
  }
  open_text([each stringByAppendingString:END]);
  for (int i = 0; i < 8; i++) {
    go(i + 0.5);
    INT(look(i + 0.5, (i * 25 + 12) % 75), (i * 25 + 12) % 75);
  }
  NSUInteger before = [gPages opened:@"init0.mp4"];
  go(0.5);
  INT(look(0.5, 12), 12);
  INT([gPages opened:@"init0.mp4"], before + 1);
}

// What a playlist says, and what must come of it.
void check_growing(void) {
  open_text(@"#EXTM3U\n#EXTINF:1,\nts0.ts\n" END);
  // Headers are locked by the key that stands before them, and by no other (RFC 8216, 4.3.2.4).
  const char *one = "0123456789abcdef", *two = "fedcba9876543210";
  gPages.all[@"one.bin"] = [NSData dataWithBytes:one length:16];
  gPages.all[@"two.bin"] = [NSData dataWithBytes:two length:16];
  NSData *init = [gPages dataOf:@"init.mp4"];
  gPages.all[@"init-one.mp4"] = locked(init, one, 1);
  for (int i = 0; i < 2; i++) gPages.all[F(@"seg%d-one.m4s", i)] = locked(segment(i), one, 1), gPages.all[F(@"seg%d-two.m4s", i)] = locked(segment(i), two, 2);
  NSString *first = @"#EXT-X-KEY:METHOD=AES-128,URI=\"one.bin\",IV=0x1\n", *second = @"#EXT-X-KEY:METHOD=AES-128,URI=\"two.bin\",IV=0x2\n";
  NSString *head = @"#EXTM3U\n#EXT-X-TARGETDURATION:1\n", *some = @"#EXTINF:1,\nseg0-%@.m4s\n#EXTINF:1,\nseg1-%@.m4s\n" END;
  for (NSString *text in @[
         [head stringByAppendingFormat:[@"%@#EXT-X-MAP:URI=\"init-one.mp4\"\n" stringByAppendingString:some], first, @"one", @"one"],
         [head stringByAppendingFormat:[@"#EXT-X-MAP:URI=\"init.mp4\"\n%@" stringByAppendingString:some], first, @"one", @"one"],
         [head stringByAppendingFormat:[@"%@#EXT-X-MAP:URI=\"init-one.mp4\"\n%@" stringByAppendingString:some], first, second, @"two", @"two"],
         [head stringByAppendingFormat:[@"%@#EXT-X-KEY:METHOD=NONE\n#EXT-X-MAP:URI=\"init.mp4\"\n%@" stringByAppendingString:some], first, second, @"two", @"two"],
       ]) {
    INT(open_text(text).status, AVPlayerItemStatusReadyToPlay);
    go(1.5);
    INT(look(1.5, 37), 37);
  }

  // The first variant that can be decoded, by what the playlist says itself.
  gPages.all[@"new.m3u8"] = [gPages dataOf:@"ts.m3u8"];
  AVPlayerItem *item = open_text(@"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=3,CODECS=\"av01.0.05M.08,mp4a.40.2\"\nnew.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2,CODECS=\"avc1.64000a\"\nts.m3u8\n");
  INT(item.status, AVPlayerItemStatusReadyToPlay);
  INT([gPages opened:@"new.m3u8"], 0);
  INT(((AVURLAsset *)item.asset).variants.count, 2);
  // If there is no better one, that one is tried.
  INT(open_text(@"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=3,CODECS=\"av01.0.05M.08\"\nnew.m3u8\n").status, AVPlayerItemStatusReadyToPlay);

  // Lengths that are rounded, always the same way: the pictures go on without a hole and without a jump, by their own clock.
  for (NSString *length in @[ @"1.5", @"0.6" ]) {
    open_text(playlist(0, 30, length, @"", END));
    NSDate *begin = [NSDate date];
    for (double t = 0.02; t < 17.9; t += 0.52) {
      int n = (int)(t * 25) % 75, got = look(t, n);
      INT(got, n);
      if (got != n) break;
    }
    fprintf(stderr, "lengths of %s: %.1f s\n", length.UTF8String, -begin.timeIntervalSinceNow);
  }

  // ---- What still grows ----
  double (^from)(void) = ^{ return CMTimeGetSeconds(gPlayer.currentItem.seekableTimeRanges[0].CMTimeRangeValue.start); };
  double (^until)(void) = ^{ return CMTimeGetSeconds(CMTimeRangeGetEnd(gPlayer.currentItem.seekableTimeRanges[0].CMTimeRangeValue)); };
  // One playlist that is older than the last one changes nothing.
  item = open_text(playlist(4, 6, @"1", @"", @""));
  NEAR(CMTimeGetSeconds(item.currentTime), 3, 1e-3);
  NEAR(until(), 6, 1e-3);
  NSUInteger times = [gPages opened:@"first.m3u8"];
  [gPages say:playlist(3, 6, @"1", @"", @"") at:@"first.m3u8"];
  WAIT([gPages opened:@"first.m3u8"] >= times + 2);
  NEAR(from(), 0, 1e-3);
  NEAR(until(), 6, 1e-3);
  [gPages say:playlist(5, 6, @"1", @"", @"") at:@"first.m3u8"];
  WAIT(until() > 6.5);
  NEAR(from(), 1, 1e-3);
  NEAR(until(), 7, 1e-3);

  // To its end is to where it is live: there it goes on, with something before it.
  for (NSNumber *where in @[ @7, @100000, @(INFINITY) ]) {
    __block int there = -1;
    [item seekToTime:isinf(where.doubleValue) ? kCMTimePositiveInfinity : at(where.doubleValue) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = done; }];
    WAIT(there >= 0);
    INT(there, 1);
    NEAR(CMTimeGetSeconds(item.currentTime), 4, 1e-3);
  }
  go(0);
  NEAR(CMTimeGetSeconds(item.currentTime), 1, 1e-3);
  go(2);
  NEAR(CMTimeGetSeconds(item.currentTime), 2, 1e-3);

  // It stood for so long that its place is gone: it goes on where the stream is.
  __block int jumps = 0;
  id told = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemTimeJumpedNotification object:item queue:nil usingBlock:^(NSNotification *n) { jumps++; }];
  [gPages say:playlist(30, 6, @"1", @"", @"") at:@"first.m3u8"];
  WAIT(from() > 7);
  NEAR(from(), 26, 1e-3);
  NEAR(CMTimeGetSeconds(item.currentTime), 2, 1e-3);
  [gPlayer play];
  WAIT(CMTimeGetSeconds(item.currentTime) >= 29);
  CHECK(gPlayer.rate == 1 && CMTimeGetSeconds(item.currentTime) < 40);
  INT(jumps, 1);
  [gPlayer pause];
  // The same while it plays.
  [gPages say:playlist(80, 6, @"1", @"", @"") at:@"first.m3u8"];
  [gPlayer play];
  WAIT(CMTimeGetSeconds(item.currentTime) >= 79);
  CHECK(gPlayer.rate == 1);
  [gPlayer pause];
  go(77.5);  // number 81.5 of the film
  INT(look(77.5, (int)(81.5 * 25) % 75), (int)(81.5 * 25) % 75);
  [NSNotificationCenter.defaultCenter removeObserver:told];

  // It has ended: a new item of the same asset knows its length, and begins at the beginning of what is there.
  [gPages say:playlist(80, 7, @"1", @"", END) at:@"first.m3u8"];
  WAIT(CMTIME_IS_NUMERIC(item.duration));
  NEAR(CMTimeGetSeconds(item.duration), 83, 1e-3);
  item = open_item((AVURLAsset *)item.asset);
  NEAR(CMTimeGetSeconds(item.duration), 83, 1e-3);
  NEAR(CMTimeGetSeconds(item.currentTime), 76, 1e-3);
  gPlayer = nil;
}
