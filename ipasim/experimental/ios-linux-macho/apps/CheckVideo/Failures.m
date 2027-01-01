// Films whose bytes cannot be had for a while: what was there before must not stand in for what is asked for next, and nobody has to ask twice.
#import "Check.h"

static uint32_t get(const uint8_t *p, NSUInteger at) { return (uint32_t)p[at] << 24 | (uint32_t)p[at + 1] << 16 | (uint32_t)p[at + 2] << 8 | p[at + 3]; }
static void put(uint8_t *p, NSUInteger at, uint32_t v) {
  for (int i = 0; i < 4; i++) p[at + (NSUInteger)i] = (uint8_t)(v >> (24 - 8 * i));
}
// pieces.mp4 with its second fragment three megabytes further on: only its samples, or its headers too.
static NSData *spread(BOOL headers) {
  NSData *all = [NSData dataWithContentsOfURL:clip(@"pieces.mp4")];
  const uint8_t *p = all.bytes;
  NSMutableData *out = [NSMutableData data];
  const uint32_t far = 3 << 20;
  int fragment = 0;
  for (NSUInteger at = 0, n; at + 8 <= all.length; at += n) {
    n = get(p, at);
    NSMutableData *box = [[all subdataWithRange:NSMakeRange(at, n)] mutableCopy];
    uint8_t *b = box.mutableBytes;
    BOOL moof = !memcmp(b + 4, "moof", 4), second = (fragment += moof) == 2;
    if (!memcmp(b + 4, "mfra", 4)) break;  // an index of the places as they were
    if (moof && second && headers) {
      uint8_t space[8] = {far >> 24, far >> 16 & 255, far >> 8 & 255, far & 255, 'f', 'r', 'e', 'e'};
      [out appendBytes:space length:8];
      [out increaseLengthBy:far - 8];
    } else if (moof && second) {
      NSUInteger run = [box rangeOfData:[NSData dataWithBytes:"trun" length:4] options:0 range:NSMakeRange(0, n)].location + 12;  // where its samples lie
      put(b, run, get(b, run) + far);
    } else if (second && !headers) {
      put(b, 0, (uint32_t)n + far);
      [box replaceBytesInRange:NSMakeRange(8, 0) withBytes:[NSMutableData dataWithLength:far].bytes length:far];
    }
    [out appendData:box];
  }
  return out;
}

@interface Flaky : NSObject <AVAssetResourceLoaderDelegate>
@property NSData *film;
@property int fails;     // so many requests for what is behind `from`
@property long long from;
@property int failed;
@end
@implementation Flaky
- (BOOL)resourceLoader:(AVAssetResourceLoader *)l shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)r {
  r.contentInformationRequest.contentType = AVFileTypeMPEG4;
  r.contentInformationRequest.contentLength = (long long)_film.length;
  r.contentInformationRequest.byteRangeAccessSupported = YES;
  AVAssetResourceLoadingDataRequest *d = r.dataRequest;
  @synchronized(self) {
    if (_fails > 0 && d.requestedOffset + d.requestedLength > _from) {
      _fails--;
      _failed++;
      [r finishLoadingWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNetworkConnectionLost userInfo:nil]];
      return YES;
    }
  }
  NSUInteger from = (NSUInteger)d.requestedOffset;
  [d respondWithData:[_film subdataWithRange:NSMakeRange(from, MIN((NSUInteger)d.requestedLength, _film.length - from))]];
  [r finishLoading];
  return YES;
}
@end
static AVURLAsset *flaky(NSData *film, Flaky **out) {
  Flaky *loader = *out = [Flaky new];
  loader.film = film;
  loader.from = 1 << 20;
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL URLWithString:@"own://film/pieces.mp4"] options:nil];
  static NSMutableArray *kept;  // nobody else holds a delegate
  if (!kept) kept = [NSMutableArray array];
  [kept addObject:loader];
  [a.resourceLoader setDelegate:loader queue:dispatch_queue_create("flaky", NULL)];
  CHECK([a tracksWithMediaType:AVMediaTypeVideo].count == 1);
  return a;
}
static AVAssetImageGenerator *generator(AVAsset *a) {
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:a];
  g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero;
  return g;
}

@interface Heard : NSObject <AVPlayerItemOutputPullDelegate>
@property int changes;
@end
@implementation Heard
- (void)outputMediaDataWillChange:(AVPlayerItemOutput *)sender { _changes++; }
@end

void check_failures(void) {  // number n is at 0.08 + n / 25
  Flaky *loader;
  // The samples behind a key picture cannot be had once: what lies before that place is still found.
  AVAssetImageGenerator *g = generator(flaky(spread(NO), &loader));
  INT(shown(g, 0.09, NULL), 0);
  loader.fails = 1;
  INT(shown(g, 0.09 + 40 / 25.0, NULL), -2);
  INT(loader.failed, 1);
  INT(shown(g, 0.09 + 10 / 25.0, NULL), 10);
  INT(shown(g, 0.09 + 40 / 25.0, NULL), 40);

  // The headers of the fragments break off, when the film is opened and when they are listed: that is not the end of the film.
  AVURLAsset *a = flaky(spread(YES), &loader);
  loader.fails = 2;
  g = generator(a);
  shown(g, 0.09, NULL);
  if (loader.failed < 2) shown(g, 0.09, NULL);
  INT(loader.failed, 2);
  INT(shown(g, 0.09 + 40 / 25.0, NULL), 40);
  a = flaky(spread(YES), &loader);
  loader.fails = 2;
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:NULL];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:a.tracks.firstObject outputSettings:nil];
  [r addOutput:o];
  long n = 0;
  if ([r startReading])
    for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); n++) CFRelease(b);
  CHECK(loader.failed > 0);
  CHECK(r.status == AVAssetReaderStatusFailed || n == 50);  // but never fewer, and no word of it

  // Nor does an asset believe that it is shorter.
  loader = [Flaky new];
  loader.film = spread(YES);
  loader.from = 1 << 20;
  loader.fails = 1;
  a = [AVURLAsset URLAssetWithURL:[NSURL URLWithString:@"own://film/pieces.mp4"] options:nil];
  [a.resourceLoader setDelegate:loader queue:dispatch_queue_create("flaky", NULL)];
  double seconds = CMTimeGetSeconds(a.duration);
  CHECK([a statusOfValueForKey:@"duration" error:NULL] == AVKeyValueStatusFailed || seconds > 1.9);

  // The headers cannot be had when the pictures are to come: the layer is not ready until they do, though nobody looks at it.
  a = flaky(spread(NO), &loader);
  loader.from = 0;
  CHECK(CMTimeGetSeconds(a.duration) > 1.9);
  loader.fails = 1;
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]];
  AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p];
  WAIT(loader.failed == 1);
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
  CHECK(!l.readyForDisplay);
  WAIT(l.readyForDisplay);
  AVPlayerItemVideoOutput *v = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}];
  [p.currentItem addOutput:v];
  CVPixelBufferRef b = [v copyPixelBufferForItemTime:kCMTimeZero itemTimeForDisplay:NULL];
  INT(b ? number_of_buffer(b) : -2, 0);
  CVPixelBufferRelease(b);

  // Only an output looks at it, and its delegate is to say when there is something: a seek whose read fails is tried again without anybody asking.
  a = flaky(spread(NO), &loader);
  p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]];
  WAIT(p.currentItem.status == AVPlayerItemStatusReadyToPlay);
  v = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}];
  [p.currentItem addOutput:v];
  b = NULL;
  WAIT([v hasNewPixelBufferForItemTime:at(0.1)]);
  b = [v copyPixelBufferForItemTime:at(0.1) itemTimeForDisplay:NULL];
  CVPixelBufferRelease(b);
  Heard *heard = [Heard new];
  [v setDelegate:heard queue:dispatch_get_main_queue()];
  loader.fails = 1;
  int failed = loader.failed;
  [p seekToTime:at(1.69) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
  WAIT(loader.failed == failed + 1);
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  [v requestNotificationOfMediaDataChangeWithAdvanceInterval:0];
  WAIT(heard.changes);
  b = [v copyPixelBufferForItemTime:at(1.69) itemTimeForDisplay:NULL];
  INT(b ? number_of_buffer(b) : -2, 40);
  CVPixelBufferRelease(b);

  // What cannot be decoded up to the end of the film: the picture from before the seek is not the one of the new place.
  NSMutableData *half = [[NSData dataWithContentsOfURL:clip(@"pieces.mp4")] mutableCopy];
  uint8_t *bytes = half.mutableBytes;
  int fragment = 0;
  for (NSUInteger at = 0, n; at + 8 <= half.length; at += n) {
    n = get(bytes, at);
    if (!memcmp(bytes + at + 4, "mdat", 4) && ++fragment == 2) memset(bytes + at + 8, 0xff, n - 8);
  }
  a = flaky(half, &loader);
  p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]];
  WAIT(p.currentItem.status == AVPlayerItemStatusReadyToPlay);
  v = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}];
  [p.currentItem addOutput:v];
  WAIT([v hasNewPixelBufferForItemTime:at(0.1)]);
  b = [v copyPixelBufferForItemTime:at(0.1) itemTimeForDisplay:NULL];
  CVPixelBufferRelease(b);
  [p seekToTime:at(1.69) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
  for (int i = 0; i < 50; i++) {
    b = [v copyPixelBufferForItemTime:at(1.69) itemTimeForDisplay:NULL];
    INT(b ? number_of_buffer(b) : -2, -2);
    if (b) break;
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  }
  CVPixelBufferRelease(b);
}
