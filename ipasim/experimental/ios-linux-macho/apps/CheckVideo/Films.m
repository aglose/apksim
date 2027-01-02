#import "Check.h"
#import <VideoToolbox/VideoToolbox.h>

AVURLAsset *film(NSString *name) { return [AVURLAsset URLAssetWithURL:clip(name) options:nil]; }
AVAssetImageGenerator *exact(NSString *name) {
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:film(name)];
  g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero;
  return g;
}
int shown(AVAssetImageGenerator *g, double seconds, double *when) {
  CMTime actual;
  NSError *e = nil;
  CGImageRef image = [g copyCGImageAtTime:at(seconds) actualTime:&actual error:&e];
  if (!image) fprintf(stderr, "no picture at %g: %s\n", seconds, e.description.UTF8String);
  int n = number_of_image(image, YES);
  if (when) *when = CMTimeGetSeconds(actual);
  CGImageRelease(image);
  return n;
}

void check_generator(void) {
  AVAssetImageGenerator *g = exact(@"numbers.mp4");
  double when;
  // On and on, back, over key pictures, and to the end: with B-frames each time.
  int asked[] = {0, 1, 2, 3, 10, 24, 25, 26, 74, 49, 50, 23, 5, 60};
  for (int i = 0; i < 14; i++) {
    INT(shown(g, asked[i] / 25.0 + 0.01, &when), asked[i]);
    NEAR(when, asked[i] / 25.0, 1e-6);
  }
  INT(shown(g, 9, NULL), 74);
  g.requestedTimeToleranceBefore = kCMTimePositiveInfinity;  // the key picture will do
  INT(shown(g, 1.9, &when), 25);
  NEAR(when, 1, 1e-6);
  g.requestedTimeToleranceBefore = at(0.5);
  INT(shown(g, 1.9, NULL), 47);

  g.maximumSize = CGSizeMake(80, 80);
  CGImageRef small = [g copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
  INT(CGImageGetWidth(small), 80);
  INT(CGImageGetHeight(small), 48);
  INT(number_of_image(small, YES), 0);
  CGImageRelease(small);

  NSMutableArray *got = [NSMutableArray array];
  g = exact(@"numbers.mp4");
  [g generateCGImagesAsynchronouslyForTimes:@[ [NSValue valueWithCMTime:at(2)], [NSValue valueWithCMTime:kCMTimeInvalid], [NSValue valueWithCMTime:at(1)] ]
                          completionHandler:^(CMTime time, CGImageRef image, CMTime actual, AVAssetImageGeneratorResult result, NSError *e) {
                            NSString *line = F(@"%d %ld %d", image ? number_of_image(image, YES) : -1, (long)result, e != nil);
                            @synchronized(got) {
                              [got addObject:line];
                            }
                          }];
  WAIT(got.count == 3);
  SAME(got, (@[ @"50 0 0", @"-1 1 1", @"25 0 0" ]));
}

// The colours of films that say what they have, and of one that does not; fragments, turned films and clean apertures.
void check_kinds(void) {
  for (NSString *name in @[ @"hd.mp4", @"full.mp4", @"unsaid.mp4", @"live.mp4" ]) {
    int n = shown(exact(name), 0.05, NULL);
    if (n != 1) fprintf(stderr, "%s\n", name.UTF8String);
    INT(n, 1);
  }
  AVAssetImageGenerator *g = exact(@"pieces.mp4");
  double first;
  INT(shown(g, 0, &first), 0);
  INT(shown(g, first + 30.5 / 25, NULL), 30);
  INT(shown(g, first + 3.5 / 25, NULL), 3);

  g = exact(@"turned.mov");
  CGImageRef image = [g copyCGImageAtTime:at(0.2) actualTime:NULL error:NULL];
  INT(CGImageGetWidth(image), 160);
  CGImageRelease(image);
  g.appliesPreferredTrackTransform = YES;
  image = [g copyCGImageAtTime:at(0.2) actualTime:NULL error:NULL];
  INT(CGImageGetWidth(image), 96);
  INT(CGImageGetHeight(image), 160);
  CGImageRelease(image);

  image = [exact(@"cut.mp4") copyCGImageAtTime:at(0.2) actualTime:NULL error:NULL];
  INT(CGImageGetWidth(image), 80);
  INT(CGImageGetHeight(image), 48);
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(80, 48), YES, 1);
  [[UIImage imageWithCGImage:image] drawAtPoint:CGPointZero];
  const uint8_t *p = CGBitmapContextGetData(UIGraphicsGetCurrentContext());
  size_t row = CGBitmapContextGetBytesPerRow(UIGraphicsGetCurrentContext());
  const uint8_t *left = p + 24 * row + 20 * 4, *right = p + 24 * row + 60 * 4;
  CHECK(left[1] < 24 && right[1] > 230);  // red, and green
  UIGraphicsEndImageContext();
  CGImageRelease(image);

  AVAssetTrack *t = [film(@"hevc.mp4") tracksWithMediaType:AVMediaTypeVideo].firstObject;
  CHECK(t.isPlayable && [film(@"live.mp4") tracksWithMediaType:AVMediaTypeVideo].firstObject.isDecodable);
  if (t.isDecodable) INT(shown(exact(@"hevc.mp4"), 0.21, NULL), 5);
}

int number_of_buffer(CVPixelBufferRef b) {
  CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  int n = -1;
  if (CVPixelBufferGetPixelFormatType(b) == 'BGRA') {
    n = number_in(CVPixelBufferGetBaseAddress(b), CVPixelBufferGetBytesPerRow(b), CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b), YES);
  } else {
    const uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(b, 0);
    size_t row = CVPixelBufferGetBytesPerRowOfPlane(b, 0), w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b);
    n = 0;
    for (size_t i = 0; i < 8; i++) n = n * 2 + (y[h / 4 * row + w * (2 * i + 1) / 16] > 128);
  }
  CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  return n;
}

@interface Puller : NSObject <AVPlayerItemOutputPullDelegate>
@property int called, flushed;
@end
@implementation Puller
- (void)outputMediaDataWillChange:(AVPlayerItemOutput *)o { _called++; }
- (void)outputSequenceWasFlushed:(AVPlayerItemOutput *)o { _flushed++; }
@end
void check_output(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:clip(@"numbers.mp4")];
  AVPlayerItemVideoOutput *o = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}];
  Puller *puller = [Puller new];
  [o setDelegate:puller queue:nil];
  CHECK(!CMTIME_IS_VALID([o itemTimeForHostTime:1]));
  [item addOutput:o];
  SAME(item.outputs, @[ o ]);
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status == AVPlayerItemStatusReadyToPlay);
  [o requestNotificationOfMediaDataChangeWithAdvanceInterval:0.1];
  WAIT(puller.called == 1);
  CHECK([o hasNewPixelBufferForItemTime:kCMTimeZero]);
  CMTime when;
  CVPixelBufferRef b = [o copyPixelBufferForItemTime:kCMTimeZero itemTimeForDisplay:&when];
  INT(number_of_buffer(b), 0);
  CHECK(CMTimeGetSeconds(when) == 0 && CVPixelBufferGetWidth(b) == 160);
  CVPixelBufferRelease(b);
  CHECK(![o hasNewPixelBufferForItemTime:kCMTimeZero] && ![o copyPixelBufferForItemTime:kCMTimeZero itemTimeForDisplay:NULL]);
  __block BOOL there = NO;
  [player seekToTime:at(1.21) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = done; }];
  [o requestNotificationOfMediaDataChangeWithAdvanceInterval:0.1];
  WAIT(there);
  INT(puller.flushed, 1);
  WAIT(puller.called == 2);
  CHECK([o hasNewPixelBufferForItemTime:item.currentTime]);
  b = [o copyPixelBufferForItemTime:item.currentTime itemTimeForDisplay:&when];  // the first one behind a seek is the right one
  INT(number_of_buffer(b), 30);
  CVPixelBufferRelease(b);
  CHECK(![o hasNewPixelBufferForItemTime:item.currentTime]);
  there = NO;  // nobody but the app that asks once the seek is over
  [player seekToTime:at(2.01) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = done; }];
  WAIT(there);
  WAIT([o hasNewPixelBufferForItemTime:item.currentTime]);
  b = [o copyPixelBufferForItemTime:item.currentTime itemTimeForDisplay:&when];
  INT(number_of_buffer(b), 50);
  CVPixelBufferRelease(b);
  there = NO;
  [player seekToTime:at(1.21) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = done; }];
  WAIT(there && [o hasNewPixelBufferForItemTime:item.currentTime]);
  b = [o copyPixelBufferForItemTime:item.currentTime itemTimeForDisplay:&when];
  INT(number_of_buffer(b), 30);
  CVPixelBufferRelease(b);
  there = NO;  // within the same picture: it is given once more
  [player seekToTime:at(1.225) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = done; }];
  WAIT(there && [o hasNewPixelBufferForItemTime:item.currentTime]);
  b = [o copyPixelBufferForItemTime:item.currentTime itemTimeForDisplay:&when];
  INT(number_of_buffer(b), 30);
  CVPixelBufferRelease(b);
  NEAR(CMTimeGetSeconds(when), 1.2, 1e-6);
  NEAR(CMTimeGetSeconds([o itemTimeForHostTime:CACurrentMediaTime() + 5]), 1.225, 1e-2);
  [player play];
  int seen = 0;
  double last = 1.2;
  while (player.rate) {  // in time with the clock, however few there are on a slow machine
    CMTime now = [o itemTimeForHostTime:CACurrentMediaTime()];
    if ((b = [o copyPixelBufferForItemTime:now itemTimeForDisplay:&when])) {
      double its = CMTimeGetSeconds(when);
      CHECK(its >= last && its <= CMTimeGetSeconds(now) + 0.001);
      INT(number_of_buffer(b), llround(its * 25));
      last = its;
      seen++;
      CVPixelBufferRelease(b);
    }
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  CHECK(seen > 0);
  WAIT([o hasNewPixelBufferForItemTime:item.currentTime] || last == 74 / 25.0);
  [item removeOutput:o];
  INT(item.outputs.count, 0);
}

AVAssetReader *reading(NSString *name, AVMediaType type, NSDictionary *settings, CMTimeRange range, AVAssetReaderTrackOutput **out) {
  AVURLAsset *a = film(name);
  NSError *e = nil;
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:&e];
  *out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[a tracksWithMediaType:type].firstObject outputSettings:settings];
  CHECK(r && !e && [r canAddOutput:*out]);
  [r addOutput:*out];
  CHECK(![r canAddOutput:*out]);
  if (CMTIMERANGE_IS_VALID(range)) r.timeRange = range;
  CHECK([r startReading]);
  INT(r.status, AVAssetReaderStatusReading);
  return r;
}
void check_passthrough(void) {
  for (NSString *name in @[ @"numbers.mp4", @"pieces.mp4" ]) {
    AVAssetReaderTrackOutput *o;
    AVAssetReader *r = reading(name, AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
    CMSampleBufferRef b;
    int count = 0, keys = 0, back = 0;
    double last = -1, first = 1e9;
    while ((b = [o copyNextSampleBuffer])) {
      double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b));
      NSArray *about = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, false);
      keys += ![about.firstObject[(id)kCMSampleAttachmentKey_NotSync] boolValue];
      back += t < last;
      last = t;
      first = MIN(first, t);
      count++;
      CHECK(CMSampleBufferGetTotalSampleSize(b) > 0 && CMBlockBufferGetDataLength(CMSampleBufferGetDataBuffer(b)) == CMSampleBufferGetTotalSampleSize(b));
      INT(CMFormatDescriptionGetMediaSubType(CMSampleBufferGetFormatDescription(b)), 'avc1');
      CFRelease(b);
    }
    INT(count, [name isEqual:@"numbers.mp4"] ? 75 : 50);
    INT(keys, count / 25);
    CHECK(back > 0);  // in the order of decoding
    if (count == 75) NEAR(first, 0, 1e-6);
    INT(r.status, AVAssetReaderStatusCompleted);
  }
}
void check_pictures(void) {
  uint32_t formats[] = {'BGRA', '420v', '420f'};
  for (int i = 0; i < 3; i++) {
    AVAssetReaderTrackOutput *o;
    CMTimeRange some = CMTimeRangeMake(at(0.4), at(1));
    AVAssetReader *r = reading(@"numbers.mp4", AVMediaTypeVideo, @{(id)kCVPixelBufferPixelFormatTypeKey : @(formats[i])}, i ? some : kCMTimeRangeInvalid, &o);
    CMSampleBufferRef b;
    int next = i ? 10 : 0;
    while ((b = [o copyNextSampleBuffer])) {
      CVPixelBufferRef p = CMSampleBufferGetImageBuffer(b);
      INT(CVPixelBufferGetPixelFormatType(p), formats[i]);
      INT(number_of_buffer(p), next);
      if (i) {  // the range too is what was asked for: the first square is always black, and the last one of number 1 white
        CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
        const uint8_t *y = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(p, 0) + 20 * CVPixelBufferGetBytesPerRowOfPlane(p, 0);
        NEAR(y[10], i == 1 ? 16 : 0, 3);
        if (next & 1) NEAR(y[150], i == 1 ? 235 : 255, 3);
        CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
      }
      NEAR(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)), next / 25.0, 1e-6);
      if (i) SAME((__bridge id)CVBufferGetAttachment(p, kCVImageBufferYCbCrMatrixKey, NULL), (__bridge id)kCVImageBufferYCbCrMatrix_ITU_R_601_4);
      next++;
      CFRelease(b);
    }
    INT(next, i ? 35 : 75);
    INT(r.status, AVAssetReaderStatusCompleted);
  }
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(@"numbers.mp4", AVMediaTypeVideo, @{}, kCMTimeRangeInvalid, &o);
  CMSampleBufferRef b = [o copyNextSampleBuffer];
  CHECK(b);
  CFRelease(b);
  [r cancelReading];
  INT(r.status, AVAssetReaderStatusCancelled);
  CHECK(![o copyNextSampleBuffer]);
}

// Every kind of file begins where the tone does, and is as long: the difference from the tone says so.
void check_sound(void) {
  for (NSString *name in @[ @"tone.m4a", @"tone.mp3", @"tone.wav", @"tone.aiff", @"tone.aac" ]) {
    AVAssetReaderTrackOutput *o;
    double rate = [name isEqual:@"tone.wav"] ? 8000 : 44100, seconds = [name isEqual:@"tone.aiff"] ? 0.1 : 1, loud = [name isEqual:@"tone.wav"] ? 0.375 : 0.5;
    AVAssetReader *r = reading(name, AVMediaTypeAudio, @{AVFormatIDKey : @(kAudioFormatLinearPCM), AVLinearPCMIsFloatKey : @YES, AVLinearPCMBitDepthKey : @32}, kCMTimeRangeInvalid, &o);
    NSMutableData *all = [NSMutableData data];
    CMSampleBufferRef b;
    int channels = 0;
    while ((b = [o copyNextSampleBuffer])) {
      const AudioStreamBasicDescription *d = CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(b));
      channels = (int)d->mChannelsPerFrame;
      INT(d->mSampleRate, rate);
      NEAR(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)), all.length / 4.0 / channels / rate, 1e-3);
      size_t n = CMBlockBufferGetDataLength(CMSampleBufferGetDataBuffer(b)), before = all.length;
      INT(n, CMSampleBufferGetNumSamples(b) * d->mBytesPerFrame);
      all.length += n;
      CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(b), 0, n, (char *)all.mutableBytes + before);
      CFRelease(b);
    }
    INT(r.status, AVAssetReaderStatusCompleted);
    INT(channels, rate == 8000 ? 1 : 2);
    long frames = (long)(all.length / 4 / (channels ?: 1));
    // MP3 and ADTS do not say how much their encoder has put before and behind the sound.
    BOOL says = ![name isEqual:@"tone.mp3"] && ![name isEqual:@"tone.aac"];
    if (says) NEAR(frames / rate, seconds, 1e-3);
    else CHECK(frames >= 44100 && frames < 44100 + 5000);
    const float *f = all.bytes;
    double best = 1e9;
    long where = 0;
    for (long shift = 0; shift <= (says ? 0 : 2500); shift++) {
      double sum = 0;
      for (long i = 1000; i < 3000; i += 7) sum += fabs(f[(i + shift) * channels] - loud * sin(2 * M_PI * 440 * i / rate));
      if (sum / 286 < best) best = sum / 286, where = shift;
    }
    if (best >= 0.04) fprintf(stderr, "%s: %g away at %ld\n", name.UTF8String, best, where);
    CHECK(best < 0.04);  // one frame off would be 0.02, and the encoder is not exact either
  }
  // Another rate, one channel, whole numbers, and a part of it.
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(@"tone.m4a", AVMediaTypeAudio, @{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @16000, AVNumberOfChannelsKey : @1}, CMTimeRangeMake(at(0.25), at(0.5)), &o);
  CMSampleBufferRef b;
  long frames = 0, wrong = 0;
  while ((b = [o copyNextSampleBuffer])) {
    size_t n = CMBlockBufferGetDataLength(CMSampleBufferGetDataBuffer(b)) / 2;
    int16_t *s = malloc(n * 2 + 1);
    CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(b), 0, n * 2, s);
    for (size_t i = 0; i < n; i++) wrong += fabs(s[i] / 32768.0 - 0.375 * sin(2 * M_PI * 440 * (0.25 + (frames + (long)i) / 16000.0))) > 0.05;
    frames += (long)n;
    free(s);
    CFRelease(b);
  }
  NEAR(frames, 8000, 2);
  INT(r.status, AVAssetReaderStatusCompleted);
  INT(wrong, 0);
}

static NSMutableArray *gDecoded;
static void decoded(void *a, void *context, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime shown, CMTime length) {
  NSString *line = F(@"%ld %d %d", (long)context, (int)status, image ? number_of_buffer(image) : -1);
  @synchronized(gDecoded) {
    [gDecoded addObject:line];
  }
}
void check_session(void) {
  gDecoded = [NSMutableArray array];
  AVAssetReaderTrackOutput *o;
  AVAssetReader *r = reading(@"live.mp4", AVMediaTypeVideo, nil, kCMTimeRangeInvalid, &o);
  VTDecompressionSessionRef s = NULL;
  VTDecompressionOutputCallbackRecord to = {decoded, NULL};
  CMSampleBufferRef b;
  long n = 0;
  while ((b = [o copyNextSampleBuffer])) {
    if (!s) {
      CMFormatDescriptionRef f = CMSampleBufferGetFormatDescription(b);
      INT(VTDecompressionSessionCreate(NULL, f, NULL, (__bridge CFDictionaryRef) @{(id)kCVPixelBufferPixelFormatTypeKey : @((uint32_t)'BGRA')}, &to, &s), 0);
      CHECK(VTDecompressionSessionCanAcceptFormatDescription(s, f) && VTIsHardwareDecodeSupported(kCMVideoCodecType_H264));
    }
    INT(VTDecompressionSessionDecodeFrame(s, b, n % 2 ? kVTDecodeFrame_EnableAsynchronousDecompression : 0, (void *)n, NULL), 0);
    if (n % 2 == 0) INT(gDecoded.count, n + 1);  // it was there at once
    n++;
    CFRelease(b);
  }
  INT(r.status, AVAssetReaderStatusCompleted);
  INT(VTDecompressionSessionWaitForAsynchronousFrames(s), 0);
  NSMutableArray *want = [NSMutableArray array];
  for (long i = 0; i < 10; i++) [want addObject:F(@"%ld 0 %ld", i, i)];
  SAME(gDecoded, want);
  VTDecompressionSessionInvalidate(s);
  INT(VTDecompressionSessionWaitForAsynchronousFrames(s), kVTInvalidSessionErr);
  CFRelease(s);
}

void check_damaged(void) {
  AVAssetImageGenerator *g = exact(@"damaged.mp4");
  INT(shown(g, 0.21, NULL), 5);
  CGImageRef image = [g copyCGImageAtTime:at(2.5) actualTime:NULL error:NULL];  // the nearest one, or none
  CGImageRelease(image);
  AVPlayer *p = [AVPlayer playerWithURL:clip(@"damaged.mp4")];
  AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p];
  [p seekToTime:at(2.5)];
  WAIT(l.readyForDisplay);  // whether there is a picture or not
  AVPlayerItemVideoOutput *o = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:nil];
  [p.currentItem addOutput:o];
  [p seekToTime:at(0.41)];  // and it can go back to where there is one
  WAIT([o hasNewPixelBufferForItemTime:p.currentTime]);
}
