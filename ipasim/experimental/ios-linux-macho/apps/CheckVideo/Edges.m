// Where films begin and end by their edit lists, what they leave out, and what becomes of an app that is early, late or gone.
#import "Check.h"
#import <VideoToolbox/VideoToolbox.h>

static long left(AVAssetReaderTrackOutput *o, double *first, double *last) {  // how many samples are to come, and the times of the earliest and the latest
  long n = 0;
  CMSampleBufferRef b;
  *first = INFINITY, *last = -INFINITY;
  while ((b = [o copyNextSampleBuffer])) {
    double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b));
    *first = MIN(*first, t), *last = MAX(*last, t);
    n++;
    CFRelease(b);
  }
  return n;
}
static AVURLAsset *copied(NSString *name, AVFileType type) {
  AVAssetExportSession *s = [AVAssetExportSession exportSessionWithAsset:film(name) presetName:AVAssetExportPresetPassthrough];
  s.outputURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"copied-" stringByAppendingString:name]]];
  [NSFileManager.defaultManager removeItemAtURL:s.outputURL error:NULL];
  s.outputFileType = type;
  __block BOOL done = NO;
  [s exportAsynchronouslyWithCompletionHandler:^{ done = YES; }];
  WAIT(done);
  if (s.status != AVAssetExportSessionStatusCompleted) check_result(NO, __FILE__, __LINE__, F(@"not exported: %@", s.error));
  return [AVURLAsset URLAssetWithURL:s.outputURL options:nil];
}
// A film out of parts of the samples: nothing for 0.2 s, numbers 30 to 39, 5 to 9, nothing for 0.2 s, and 60 that stands for as long.
static void several(void) {
  double when, last;
  AVAssetImageGenerator *g = exact(@"parts.mp4");
  struct { double at; int number; double when; } want[] = {{0.21, 30, 0.2}, {0.59, 39, 0.56}, {0.61, 5, 0.6}, {0.79, 9, 0.76}, {0.9, 9, 0.76}, {1.01, 60, 1}, {1.19, 60, 1}, {0.45, 36, 0.44}, {0.65, 6, 0.64}};
  for (int i = 0; i < 9; i++) {
    INT(shown(g, want[i].at, &when), want[i].number);
    NEAR(when, want[i].when, 1e-6);
  }
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(@"parts.mp4", AVMediaTypeVideo, @{}, kCMTimeRangeInvalid, &o);
  NSMutableArray *numbers = [NSMutableArray array];
  CMSampleBufferRef b;
  while ((b = [o copyNextSampleBuffer])) {
    [numbers addObject:F(@"%d", number_of_buffer(CMSampleBufferGetImageBuffer(b)))];
    CFRelease(b);
  }
  SAME([numbers componentsJoinedByString:@" "], @"30 31 32 33 34 35 36 37 38 39 5 6 7 8 9 60");
  INT(r.status, AVAssetReaderStatusCompleted);
  NEAR(CMTimeGetSeconds(film(@"parts.mp4").duration), 1.2, 1e-6);
  // As it is in the file: what others need to be decoded comes too, says that it is not shown, and all are decoded one after the other.
  r = reading(@"parts.mp4", AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
  int seen = 0, unseen = 0, wrong = 0;
  last = -INFINITY;
  NSMutableArray *times = [NSMutableArray array];
  while ((b = [o copyNextSampleBuffer])) {
    double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)), d = CMTimeGetSeconds(CMSampleBufferGetDecodeTimeStamp(b));
    wrong += !(d > last) || d > t + 1e-9;
    last = d;
    if ([((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, false)).firstObject[(__bridge id)kCMSampleAttachmentKey_DoNotDisplay] boolValue]) unseen++, wrong += seen && t < 0.2 - 1e-6;
    else seen++, [times addObject:@(t)];
    CFRelease(b);
  }
  INT(wrong, 0);
  INT(seen, 16);
  INT(unseen, 23);
  [times sortUsingSelector:@selector(compare:)];
  NEAR([times.firstObject doubleValue], 0.2, 1e-6);
  NEAR([times.lastObject doubleValue], 1, 1e-6);
  // Sound for 0.3 s, silence for 0.2 s, and sound for 0.25 s.
  r = reading(@"parts.m4a", AVMediaTypeAudio, @{AVFormatIDKey : @(kAudioFormatLinearPCM)}, kCMTimeRangeInvalid, &o);
  double heard = 0, gap = 0;
  last = -1;
  while ((b = [o copyNextSampleBuffer])) {
    double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)), n = CMTimeGetSeconds(CMSampleBufferGetDuration(b));
    if (last >= 0) gap = MAX(gap, t - last);
    last = t + n, heard += n;
    CFRelease(b);
  }
  NEAR(heard, 0.55, 0.03);
  NEAR(gap, 0.2, 0.03);
  NEAR(last, 0.75, 0.03);
  // One that begins within a packet: as it is in the file, that packet comes first, and at a time.
  r = reading(@"within.m4a", AVMediaTypeAudio, nil, kCMTimeRangeInvalid, &o);
  int bad = 0, packets = 0;
  last = -1;
  while ((b = [o copyNextSampleBuffer])) {
    CMTime t = CMSampleBufferGetPresentationTimeStamp(b);
    bad += !CMTIME_IS_NUMERIC(t) || CMTimeGetSeconds(t) <= last || [((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, false)).firstObject[(__bridge id)kCMSampleAttachmentKey_DoNotDisplay] boolValue];
    last = CMTimeGetSeconds(t), packets++;
    CFRelease(b);
  }
  INT(bad, 0);
  CHECK(packets > 20);
  NEAR(CMTimeGetSeconds(copied(@"within.m4a", AVFileTypeAppleM4A).duration), 0.75, 0.05);
  // Copied, a film of such pieces would show what only others need: its pictures are written anew, and are those of the film.
  g = [AVAssetImageGenerator assetImageGeneratorWithAsset:copied(@"parts.mp4", AVFileTypeMPEG4)];
  g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero;
  for (int i = 0; i < 9; i++) INT(shown(g, want[i].at, NULL), want[i].number);
}
void check_edges(void) {
  several();
  // Numbers 15 to 39 are the film. The key picture before the first one is in the file, but not in the film.
  double when, last;
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:film(@"trimmed.mp4")];
  INT(shown(g, 0, &when), 15);
  NEAR(when, 0, 1e-6);
  INT(shown(g, 0.5, &when), 25);  // here one is near enough
  g = exact(@"trimmed.mp4");
  INT(shown(g, 0.01, NULL), 15);
  INT(shown(g, 0.97, NULL), 39);
  INT(shown(g, 9, NULL), 39);
  AVAssetReaderTrackOutput *o, *heard;
  AVAssetReader *r = reading(@"trimmed.mp4", AVMediaTypeVideo, @{}, kCMTimeRangeInvalid, &o);
  INT(left(o, &when, &last), 25);
  NEAR(when, 0, 1e-6);
  NEAR(last, 0.96, 1e-6);
  INT(r.status, AVAssetReaderStatusCompleted);
  r = reading(@"trimmed.mp4", AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
  long n = left(o, &when, &last);  // from the key picture on, and with what the last ones need
  CHECK(n >= 40 && n < 44 && last < 1.2);

  CGImageRef image = [exact(@"crop.mp4") copyCGImageAtTime:at(0.21) actualTime:NULL error:NULL];  // the stream itself cuts something off
  INT(CGImageGetWidth(image), 144);
  INT(CGImageGetHeight(image), 96);
  INT(number_of_image(image, NO), 5);
  CGImageRelease(image);

  r = reading(@"hole.mp4", AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);  // a sample without bytes is no end
  INT(left(o, &when, &last), 10);
  INT(r.status, AVAssetReaderStatusCompleted);

  // A track without samples does not keep the other one from being read.
  AVURLAsset *a = film(@"silent.mp4");
  r = [AVAssetReader assetReaderWithAsset:a error:NULL];
  heard = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[a tracksWithMediaType:AVMediaTypeAudio].firstObject outputSettings:@{AVFormatIDKey : @(kAudioFormatLinearPCM)}];
  o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[a tracksWithMediaType:AVMediaTypeVideo].firstObject outputSettings:nil];
  CHECK(heard.track && o.track);
  [r addOutput:heard];
  [r addOutput:o];
  CHECK([r startReading]);
  CHECK(![heard copyNextSampleBuffer] && r.status == AVAssetReaderStatusReading);
  INT(left(o, &when, &last), 5);
  INT(r.status, AVAssetReaderStatusCompleted);

  // Nothing can be decoded there, whatever was asked for before.
  g = exact(@"damaged.mp4");
  INT(shown(g, 0.21, NULL), 5);
  CHECK(![g copyCGImageAtTime:at(2.5) actualTime:NULL error:NULL]);
}

static double heard(NSString *name, CMTimeRange range, double *first, double *end, double *pause) {  // seconds of sound, and where they lie
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(name, AVMediaTypeAudio, @{AVFormatIDKey : @(kAudioFormatLinearPCM)}, range, &o);
  CMSampleBufferRef b;
  double all = 0;
  *first = NAN, *pause = 0, *end = 0;
  while ((b = [o copyNextSampleBuffer])) {
    double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)), n = CMSampleBufferGetNumSamples(b) / 44100.0;
    if (isnan(*first)) *first = t;
    else *pause = MAX(*pause, t - *end);
    *end = t + n;
    all += n;
    CFRelease(b);
  }
  INT(r.status, AVAssetReaderStatusCompleted);
  return all;
}
void check_gaps(void) {
  double first, end, pause;
  NEAR(heard(@"later.m4a", kCMTimeRangeInvalid, &first, &end, &pause), 0.5, 1e-3);
  NEAR(first, 0.5, 1e-3);
  NEAR(end, 1, 1e-3);
  NEAR(heard(@"tone.m4a", kCMTimeRangeInvalid, &first, &end, &pause), 1, 1e-3);
  NEAR(pause, 0, 1e-3);
  double all = heard(@"pause.m4a", CMTimeRangeMake(kCMTimeZero, at(0.9)), &first, &end, &pause);  // it is silent from there on
  NEAR(all, 19 * 1024 / 44100.0, 1e-3);
  heard(@"pause.m4a", CMTimeRangeMake(at(0.1), at(9)), &first, &end, &pause);
  NEAR(first, 0.1, 1e-3);
  NEAR(heard(@"index.m4a", kCMTimeRangeInvalid, &first, &end, &pause), 1, 0.1);
  NEAR(first, 0.5, 0.05);

  // One frame a second: a buffer of it is no larger than others.
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(@"slow.mov", AVMediaTypeAudio, @{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @48000, AVNumberOfChannelsKey : @2}, kCMTimeRangeInvalid, &o);
  double next = 0;
  for (int i = 0; i < 4; i++) {
    CMSampleBufferRef b = [o copyNextSampleBuffer];
    CHECK(b && CMSampleBufferGetNumSamples(b) > 1000 && CMSampleBufferGetNumSamples(b) <= 1 << 16);
    if (!b) break;
    NEAR(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)), next, 1e-6);
    next += CMSampleBufferGetNumSamples(b) / 48000.0;
    CFRelease(b);
  }
  [r cancelReading];
}

// ---- VideoToolbox's sessions ----
typedef struct { long context; OSStatus status; int number; double when; } Told;
static Told gTold[200];
static int gCount;
static void told(void *a, void *context, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime shown, CMTime length) {
  int n = image ? number_of_buffer(image) : -1;
  @synchronized(NSObject.class) {
    if (gCount < 200) gTold[gCount++] = (Told){(long)context, status, n, CMTimeGetSeconds(shown)};
  }
}
// Decodes a film from its sample `from` on; each: after every frame the app waits for all.
static long decode(NSString *name, long from, VTDecodeFrameFlags flags, BOOL each, BOOL later) {
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(name, AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
  VTDecompressionSessionRef s = NULL;
  VTDecompressionOutputCallbackRecord to = {told, NULL};
  CMSampleBufferRef b;
  long n = 0, given = 0;
  gCount = 0;
  while ((b = [o copyNextSampleBuffer])) {
    if (!s) INT(VTDecompressionSessionCreate(NULL, CMSampleBufferGetFormatDescription(b), NULL, (__bridge CFDictionaryRef) @{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}, &to, &s), 0);
    if (later) CMSampleBufferSetOutputPresentationTimeStamp(b, CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(b), at(100)));
    if (n >= from) {
      INT(VTDecompressionSessionDecodeFrame(s, b, flags, (void *)n, NULL), 0);
      given++;
      if (each) {
        INT(VTDecompressionSessionWaitForAsynchronousFrames(s), 0);
        INT(gCount, given);
      }
    }
    n++;
    CFRelease(b);
  }
  INT(r.status, AVAssetReaderStatusCompleted);
  VTDecompressionSessionWaitForAsynchronousFrames(s);
  INT(gCount, given);
  VTDecompressionSessionInvalidate(s);
  CFRelease(s);
  return given;
}
void check_sessions(void) {
  long n = decode(@"numbers.mp4", 0, kVTDecodeFrame_EnableAsynchronousDecompression, YES, NO);  // the session goes on behind each wait
  INT(n, 75);
  for (long i = 0; i < n; i++) INT(gTold[i].number, llround(gTold[i].when * 25));
  n = decode(@"live.mp4", 1, 0, NO, NO);  // it needs a picture that was never there: each frame is told at once, as one that cannot be decoded
  for (long i = 0; i < n; i++) CHECK(gTold[i].context == i + 1 && gTold[i].status && gTold[i].number == -1);
  n = decode(@"live.mp4", 0, kVTDecodeFrame_DoNotOutputFrame, NO, NO);  // told, but without a picture
  for (long i = 0; i < n; i++) CHECK(gTold[i].context == i && !gTold[i].status && gTold[i].number == -1);
  n = decode(@"live.mp4", 0, 0, NO, YES);
  for (long i = 0; i < n; i++) NEAR(gTold[i].when, 100 + i / 25.0, 1e-3);
}

// An app that sends the next frame from the callback, also while the session is emptied.
static NSMutableArray *gNext;
static VTDecompressionSessionRef gSession;
static void feeds(void *a, void *context, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime shown, CMTime length) {
  told(a, context, status, flags, image, shown, length);
  if (!gNext.count) return;
  id b = gNext.firstObject;
  [gNext removeObjectAtIndex:0];
  VTDecompressionSessionDecodeFrame(gSession, (__bridge CMSampleBufferRef)b, 0, (void *)(long)(75 - gNext.count - 1), NULL);
}
void check_open(void) {
  for (NSString *name in @[ @"open.mp4", @"openhevc.mp4" ]) {
    if ([name isEqual:@"openhevc.mp4"] && !VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) continue;
    for (int each = 0; each < 2; each++) {
      long n = decode(name, 0, kVTDecodeFrame_EnableAsynchronousDecompression, each, NO);
      INT(n, [name isEqual:@"open.mp4"] ? 75 : 40);
      for (long i = 0; i < n; i++) INT(gTold[i].number, llround(gTold[i].when * 25));
    }
  }

  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(@"numbers.mp4", AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
  gNext = [NSMutableArray array];
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]);) [gNext addObject:CFBridgingRelease(b)];
  INT(r.status, AVAssetReaderStatusCompleted);
  INT(gNext.count, 75);
  gCount = 0;
  VTDecompressionOutputCallbackRecord to = {feeds, NULL};
  id first = gNext.firstObject;
  [gNext removeObjectAtIndex:0];
  INT(VTDecompressionSessionCreate(NULL, CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)first), NULL, (__bridge CFDictionaryRef) @{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}, &to, &gSession), 0);
  VTDecompressionSessionDecodeFrame(gSession, (__bridge CMSampleBufferRef)first, 0, NULL, NULL);
  for (int i = 0; i < 75 && gCount < 75; i++) VTDecompressionSessionWaitForAsynchronousFrames(gSession);
  INT(gCount, 75);
  for (int i = 0; i < gCount; i++) INT(gTold[i].number, llround(gTold[i].when * 25));
  VTDecompressionSessionInvalidate(gSession);
  CFRelease(gSession);
}

// ---- Whoever cancels while the reader still begins ----
@interface Loader : NSObject <AVAssetResourceLoaderDelegate>
@property AVAssetReader *reader;  // it is cancelled as soon as it wants something
@end
@implementation Loader
- (BOOL)resourceLoader:(AVAssetResourceLoader *)l shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)r {
  [_reader cancelReading];
  NSData *all = [NSData dataWithContentsOfURL:clip(@"numbers.mp4")];
  r.contentInformationRequest.contentType = AVFileTypeMPEG4;
  r.contentInformationRequest.contentLength = (long long)all.length;
  r.contentInformationRequest.byteRangeAccessSupported = YES;
  AVAssetResourceLoadingDataRequest *d = r.dataRequest;
  NSUInteger from = (NSUInteger)d.requestedOffset;
  [d respondWithData:[all subdataWithRange:NSMakeRange(from, MIN((NSUInteger)d.requestedLength, all.length - from))]];
  [r finishLoading];
  return YES;
}
@end
void check_cancel(void) {
  Loader *loader = [Loader new];
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL URLWithString:@"own://film/numbers.mp4"] options:nil];
  [a.resourceLoader setDelegate:loader queue:dispatch_queue_create("loader", NULL)];
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:NULL];
  AVAssetTrack *t = [a tracksWithMediaType:AVMediaTypeVideo].firstObject;
  AVAssetReaderTrackOutput *one = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil], *two = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:@{}];
  [r addOutput:one];
  [r addOutput:two];
  loader.reader = r;
  CHECK(![r startReading]);
  INT(r.status, AVAssetReaderStatusCancelled);
  CHECK(![one copyNextSampleBuffer] && ![two copyNextSampleBuffer]);
  loader.reader = nil;
  // At any other time, from another thread: a reader that was cancelled never reads.
  dispatch_queue_t q = dispatch_queue_create("canceller", NULL);
  int alive = 0;
  for (int i = 0; i < 400; i++) {
    AVAssetReaderTrackOutput *o, *next;
    AVAssetReader *own = [AVAssetReader assetReaderWithAsset:film(@"numbers.mp4") error:NULL];
    AVAssetTrack *track = [own.asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    [own addOutput:o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil]];
    [own addOutput:next = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil]];
    dispatch_semaphore_t begin = dispatch_semaphore_create(0);
    dispatch_async(q, ^{
      dispatch_semaphore_wait(begin, DISPATCH_TIME_FOREVER);
      usleep((useconds_t)i);
      [own cancelReading];
    });
    dispatch_semaphore_signal(begin);
    [own startReading];
    dispatch_sync(q, ^{});
    alive += own.status != AVAssetReaderStatusCancelled;
  }
  INT(alive, 0);
}

// ---- Players without a layer, without an item, and with one film after the other ----
@interface Asker : NSObject <AVPlayerItemOutputPullDelegate>
@property int called;
@end
@implementation Asker
- (void)outputMediaDataWillChange:(AVPlayerItemOutput *)o { _called++; }
@end
void check_asked(void) {
  Asker *asker = [Asker new];
  AVPlayer *p = [AVPlayer new];
  for (int added = 0; added < 2; added++) {  // before there is an item to ask for, and when it is there already
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:clip(@"live.mp4")];
    AVPlayerItemVideoOutput *o = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:nil];
    [o setDelegate:asker queue:dispatch_get_main_queue()];
    if (!added) [item addOutput:o];
    [p replaceCurrentItemWithPlayerItem:item];
    if (added) WAIT(item.status == AVPlayerItemStatusReadyToPlay);
    [o requestNotificationOfMediaDataChangeWithAdvanceInterval:0.03];
    if (added) [item addOutput:o];
    WAIT(asker.called == added + 1);
    CHECK([o hasNewPixelBufferForItemTime:kCMTimeZero]);
  }
  AVPlayerItemTrack *t;
  @autoreleasepool {
    t = p.currentItem.tracks.firstObject;
    CHECK(t && t.currentVideoFrameRate == 0);
    [p replaceCurrentItemWithPlayerItem:nil];
  }
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  CHECK(t.currentVideoFrameRate == 0);  // its item is gone
}
@interface Watcher : NSObject
@property int gone;
@end
@implementation Watcher
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)o change:(NSDictionary *)change context:(void *)context { _gone += ![change[NSKeyValueChangeNewKey] boolValue]; }
@end
void check_queue(void) {
  AVQueuePlayer *p = [AVQueuePlayer queuePlayerWithItems:@[ [AVPlayerItem playerItemWithURL:clip(@"numbers.mp4")], [AVPlayerItem playerItemWithURL:clip(@"live.mp4")] ]];
  AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p];
  WAIT(l.readyForDisplay);
  Watcher *w = [Watcher new];
  [l addObserver:w forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionNew context:NULL];
  AVPlayerItem *next = p.items[1];
  WAIT(next.status == AVPlayerItemStatusReadyToPlay);
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];  // its first picture has no other sign
  [p advanceToNextItem];
  CHECK(p.currentItem == next && l.readyForDisplay);
  INT(w.gone, 0);
  [l removeObserver:w forKeyPath:@"readyForDisplay"];
}
