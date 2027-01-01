// Compositions, video compositions and audio mixes: edited, read, played. The clips are those of CheckVideo (tests/tools/make_films.py): 25 pictures a
// second with their number on them, and a second of a tone of 440 Hz, twice as loud on the left.
#import "Check.h"

static int gChecks, gFailed;
void check_result(BOOL ok, const char *file, int line, NSString *what) {
  @synchronized([UIApplication class]) {
    gChecks++;
    if (ok) return;
    gFailed++;
    const char *slash = strrchr(file, '/');
    fprintf(stderr, "FAIL %s:%d %s\n", slash ? slash + 1 : file, line, what.UTF8String);
  }
}
AVURLAsset *film(NSString *name) { return [AVURLAsset URLAssetWithURL:[NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:name] options:nil]; }
AVAssetTrack *seen(AVAsset *a) { return [a tracksWithMediaType:AVMediaTypeVideo].firstObject; }
AVAssetTrack *heard(AVAsset *a) { return [a tracksWithMediaType:AVMediaTypeAudio].firstObject; }
CMTime at(double seconds) { return CMTimeMakeWithSeconds(seconds, 600); }
CMTimeRange range(double from, double length) { return CMTimeRangeMake(at(from), at(length)); }
static NSData *pixels(CGImageRef image, size_t *w, size_t *h) {
  *w = CGImageGetWidth(image), *h = CGImageGetHeight(image);
  NSMutableData *d = [NSMutableData dataWithLength:*w * *h * 4];
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(d.mutableBytes, *w, *h, 8, *w * 4, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGContextDrawImage(c, CGRectMake(0, 0, *w, *h), image);
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  return d;
}
void color_at(CGImageRef image, double x, double y, int rgb[3]) {
  rgb[0] = rgb[1] = rgb[2] = -1;
  if (!image) return;
  size_t w, h;
  NSData *d = pixels(image, &w, &h);
  const uint8_t *p = (const uint8_t *)d.bytes + ((size_t)(y * h) * w + (size_t)(x * w)) * 4;
  rgb[0] = p[2], rgb[1] = p[1], rgb[2] = p[0];
}
int number_of(CGImageRef image) {
  if (!image) return -2;
  size_t w, h;
  NSData *d = pixels(image, &w, &h);
  int n = 0;
  for (size_t i = 0; i < 8; i++) {
    const uint8_t *p = (const uint8_t *)d.bytes + (h / 4 * w + w * (2 * i + 1) / 16) * 4;
    if (p[1] > 40 && p[1] < 215) return -1;
    n = n * 2 + (p[1] > 128);
  }
  return n;
}
int shown(AVAsset *a, AVVideoComposition *c, double seconds) {
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:a];
  g.videoComposition = c;
  g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero;
  NSError *e;
  CGImageRef image = [g copyCGImageAtTime:at(seconds) actualTime:NULL error:&e];
  if (!image) fprintf(stderr, "no picture: %s\n", e.description.UTF8String);
  int n = number_of(image);
  CGImageRelease(image);
  return n;
}

// ---- What compositions say of themselves ----
static NSString *segments(AVCompositionTrack *t) {
  NSMutableArray *all = [NSMutableArray array];
  for (AVCompositionTrackSegment *s in t.segments) {
    CMTimeMapping m = s.timeMapping;
    [all addObject:s.empty ? F(@"- %g+%g", CMTimeGetSeconds(m.target.start), CMTimeGetSeconds(m.target.duration))
                           : F(@"%g+%g>%g+%g", CMTimeGetSeconds(m.source.start), CMTimeGetSeconds(m.source.duration), CMTimeGetSeconds(m.target.start), CMTimeGetSeconds(m.target.duration))];
  }
  return [all componentsJoinedByString:@" "];
}
#define SEGMENTS(t, text) check_result([segments(t) isEqual:text], __FILE__, __LINE__, F(@"%@, not %@", segments(t), text))
static void check_edits(void) {
  AVMutableComposition *c = [AVMutableComposition composition];
  INT(c.tracks.count, 0);
  CHECK(!CMTimeCompare(c.duration, kCMTimeZero) && !c.isPlayable);
  AVMutableCompositionTrack *t = [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
  INT(t.trackID, 1);
  CHECK(t.asset == c && t.segments.count == 0 && [t.mediaType isEqual:AVMediaTypeVideo]);
  AVMutableCompositionTrack *second = [c addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:7];
  INT(second.trackID, 7);
  INT(c.unusedTrackID, 8);
  CHECK([c trackWithTrackID:7] == second && [c tracksWithMediaType:AVMediaTypeAudio].count == 1);

  AVAssetTrack *numbers = seen(film(@"numbers.mp4"));  // whose asset nobody keeps
  NSError *e;
  CHECK([t insertTimeRange:range(1, 1) ofTrack:numbers atTime:kCMTimeZero error:&e] && !e);
  CHECK([t insertTimeRange:range(0, 0.4) ofTrack:numbers atTime:at(0.5) error:&e]);
  SEGMENTS(t, @"1+0.5>0+0.5 0+0.4>0.5+0.4 1.5+0.5>0.9+0.5");
  NEAR(CMTimeGetSeconds(c.duration), 1.4, 1e-9);
  CHECK(CGSizeEqualToSize(t.naturalSize, CGSizeMake(160, 96)) && CGSizeEqualToSize(c.naturalSize, CGSizeMake(160, 96)));
  NEAR(t.nominalFrameRate, 25, 0.5);
  INT(t.formatDescriptions.count, 1);
  [t insertEmptyTimeRange:range(0.9, 0.1)];
  SEGMENTS(t, @"1+0.5>0+0.5 0+0.4>0.5+0.4 - 0.9+0.1 1.5+0.5>1+0.5");
  AVCompositionTrackSegment *hole = [t segmentForTrackTime:at(0.95)];
  CHECK(hole.empty && !hole.sourceURL);
  CHECK([[t segmentForTrackTime:at(0.6)].sourceURL.lastPathComponent isEqual:@"numbers.mp4"] && [t segmentForTrackTime:at(0.6)].sourceTrackID == numbers.trackID);
  NEAR(CMTimeGetSeconds([t samplePresentationTimeForTrackTime:at(0.75)]), 0.25, 1e-6);
  CHECK(CMTIME_IS_INVALID([t samplePresentationTimeForTrackTime:at(0.95)]));
  [t removeTimeRange:range(0.4, 0.2)];
  SEGMENTS(t, @"1+0.4>0+0.4 0.1+0.3>0.4+0.3 - 0.7+0.1 1.5+0.5>0.8+0.5");
  [t scaleTimeRange:range(0, 0.4) toDuration:at(0.8)];
  SEGMENTS(t, @"1+0.4>0+0.8 0.1+0.3>0.8+0.3 - 1.1+0.1 1.5+0.5>1.2+0.5");
  // A piece of a composition's track is made of that track's own pieces.
  AVMutableCompositionTrack *other = [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:1];
  CHECK(other.trackID != 1);
  CHECK([other insertTimeRange:range(0.4, 0.75) ofTrack:t atTime:at(1) error:&e]);
  SEGMENTS(other, @"- 0+1 1.2+0.2>1+0.4 0.1+0.3>1.4+0.3 - 1.7+0.05");

  CHECK(![t insertTimeRange:range(0, 1) ofTrack:heard(film(@"tone.m4a")) atTime:kCMTimeZero error:&e] && e.code == AVErrorInvalidSourceMedia);
  CHECK(![t insertTimeRange:range(7, 1) ofTrack:numbers atTime:kCMTimeZero error:&e] && [e.domain isEqual:AVFoundationErrorDomain]);
  AVCompositionTrackSegment *late = [[AVCompositionTrackSegment alloc] initWithTimeRange:range(1, 1)];
  CHECK(![t validateTrackSegments:@[ late ] error:&e] && e.code == AVErrorCompositionTrackSegmentsNotContiguous);
  NSURL *url = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"numbers.mp4"];
  t.segments = @[ [[AVCompositionTrackSegment alloc] initWithTimeRange:range(0, 1)], [[AVCompositionTrackSegment alloc] initWithURL:url trackID:numbers.trackID sourceTimeRange:range(2, 1) targetTimeRange:range(1, 1)] ];
  INT(shown(c, nil, 1.5), 62);

  AVComposition *copy = [c copy];
  INT(copy.tracks.count, 3);
  CHECK([copy.tracks[0] isMemberOfClass:AVCompositionTrack.class] && copy.tracks[0].asset == copy && copy.tracks[0].segments.count == 2);
  [c removeTrack:other];
  [t removeTimeRange:range(0, 2)];
  INT(c.tracks.count, 2);
  INT(copy.tracks.count, 3);
  NEAR(CMTimeGetSeconds(copy.duration), 2, 1e-9);
  CHECK([[copy mutableCopy] isKindOfClass:AVMutableComposition.class]);

  // Whole assets. The film is longer than the tone, and what comes next begins behind the longer one.
  c = [AVMutableComposition composition];
  AVAsset *turned = film(@"turned.mov"), *tone = film(@"tone.m4a");
  CHECK([c insertTimeRange:CMTimeRangeMake(kCMTimeZero, turned.duration) ofAsset:turned atTime:kCMTimeZero error:&e]);
  INT(c.tracks.count, 1);
  CHECK(CGAffineTransformEqualToTransform(c.tracks[0].preferredTransform, seen(turned).preferredTransform));
  CHECK([c insertTimeRange:range(0, 0.5) ofAsset:tone atTime:c.duration error:&e]);
  INT(c.tracks.count, 2);
  CHECK([c insertTimeRange:range(0, 0.2) ofAsset:tone atTime:kCMTimeZero error:&e]);
  SEGMENTS(c.tracks[0], F(@"- 0+0.2 0+%g>0.2+%g", CMTimeGetSeconds(turned.duration), CMTimeGetSeconds(turned.duration)));
  CHECK([c mutableTrackCompatibleWithTrack:heard(tone)] == c.tracks[1]);
}

// ---- Reading ----
static AVAssetReader *reading(AVAsset *a, AVAssetReaderOutput *o) {
  NSError *e;
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:&e];
  [r addOutput:o];
  if (![r startReading]) fprintf(stderr, "not read: %s\n", r.error.description.UTF8String);
  return r;
}
static NSDictionary *bgra(void) { return @{(__bridge id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)}; }
static int number_of_sample(CMSampleBufferRef b) {
  CIImage *i = [CIImage imageWithCVPixelBuffer:CMSampleBufferGetImageBuffer(b)];
  CGImageRef image = [[CIContext context] createCGImage:i fromRect:i.extent];
  int n = number_of(image);
  CGImageRelease(image);
  return n;
}
static AVMutableComposition *two(void) {  // pictures 25 to 34, 0 to 9 at half the speed, a hole of 0.2 s, 50 to 54
  AVMutableComposition *c = [AVMutableComposition composition];
  AVMutableCompositionTrack *t = [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:1];
  AVURLAsset *a = film(@"numbers.mp4");
  [t insertTimeRange:range(1, 0.4) ofTrack:seen(a) atTime:kCMTimeInvalid error:NULL];
  [t insertTimeRange:range(0, 0.4) ofTrack:seen(a) atTime:kCMTimeInvalid error:NULL];
  [t scaleTimeRange:range(0.4, 0.4) toDuration:at(0.8)];
  [t insertTimeRange:range(2, 0.2) ofTrack:seen(a) atTime:at(1.4) error:NULL];
  return c;
}
static void check_pictures(void) {
  AVMutableComposition *c = two();
  double when[] = {0, 0.2, 0.39, 0.41, 0.5, 1.19, 1.41, 1.59, 0.1, 1.45};
  int want[] = {25, 30, 34, 0, 1, 9, 50, 54, 27, 51};
  for (int i = 0; i < 10; i++) INT(shown(c, nil, when[i]), want[i]);
  INT(shown(c, nil, 1.3), 0);  // black is no 1 anywhere

  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:c.tracks[0] outputSettings:bgra()];
  AVAssetReader *r = reading(c, o);
  NSMutableArray *got = [NSMutableArray array];
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b))
    [got addObject:F(@"%d@%.2f", number_of_sample(b), CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)))];
  INT(r.status, AVAssetReaderStatusCompleted);
  INT(got.count, 25);
  if (got.count == 25) CHECK([[got subarrayWithRange:NSMakeRange(8, 5)] isEqual:(@[ @"33@0.32", @"34@0.36", @"0@0.40", @"1@0.48", @"2@0.56" ])] && [got[20] isEqual:@"50@1.40"]);

  // As they are in the file: a piece begins with the key picture that it needs, which is not to be shown.
  o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:c.tracks[0] outputSettings:nil];
  r = reading(c, o);
  int count = 0, hidden = 0;
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    NSDictionary *about = ((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, false)).firstObject;
    count++;
    hidden += [about[(__bridge id)kCMSampleAttachmentKey_DoNotDisplay] boolValue];
  }
  INT(r.status, AVAssetReaderStatusCompleted);
  CHECK(count - hidden == 25);
}
static NSData *sound(AVAsset *a, AVAudioMix *mix, double *begins) {  // 16 bits, two channels
  AVAssetReaderAudioMixOutput *o = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:[a tracksWithMediaType:AVMediaTypeAudio]
      audioSettings:@{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @44100, AVNumberOfChannelsKey : @2, AVLinearPCMBitDepthKey : @16}];
  o.audioMix = mix;
  AVAssetReader *r = reading(a, o);
  NSMutableData *all = [NSMutableData data];
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    CMBlockBufferRef d = CMSampleBufferGetDataBuffer(b);
    NSUInteger n = CMBlockBufferGetDataLength(d), at = all.length;
    all.length += n;
    CMBlockBufferCopyDataBytes(d, 0, n, (uint8_t *)all.mutableBytes + at);
  }
  INT(r.status, AVAssetReaderStatusCompleted);
  return all;
}
static double loud(NSData *d, double from, double length) {  // the highest on the left
  const int16_t *s = d.bytes;
  int most = 0;
  for (NSUInteger i = (NSUInteger)(from * 44100); i < (NSUInteger)((from + length) * 44100) && i * 4 < d.length; i++) most = MAX(most, abs(s[i * 2]));
  return most / 32768.0;
}
static double hertz(NSData *d, double from, double length) {
  const int16_t *s = d.bytes;
  int turns = 0;
  for (NSUInteger i = (NSUInteger)(from * 44100); i < (NSUInteger)((from + length) * 44100) && i * 4 + 4 < d.length; i++) turns += s[i * 2] < 0 && s[i * 2 + 2] >= 0;
  return turns / length;
}
static void check_sound(void) {
  AVMutableComposition *c = [AVMutableComposition composition];
  AVMutableCompositionTrack *one = [c addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:0], *two = [c addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:0];
  AVAsset *tone = film(@"tone.m4a"), *wave = film(@"tone.wav");
  [one insertTimeRange:range(0.2, 0.5) ofTrack:heard(tone) atTime:kCMTimeZero error:NULL];
  [one insertTimeRange:range(0.2, 0.5) ofTrack:heard(tone) atTime:at(1) error:NULL];
  [one scaleTimeRange:range(1, 0.5) toDuration:at(1)];  // an octave lower
  [two insertTimeRange:range(0, 0.5) ofTrack:heard(wave) atTime:at(2) error:NULL];
  NEAR(CMTimeGetSeconds(c.duration), 2.5, 1e-6);
  NSData *d = sound(c, nil, NULL);
  NEAR(d.length / 4 / 44100.0, 2.5, 0.01);
  NEAR(loud(d, 0.05, 0.4), 0.5, 0.05);
  NEAR(hertz(d, 0.05, 0.4), 440, 8);
  NEAR(loud(d, 0.55, 0.4), 0, 0.01);
  NEAR(hertz(d, 1.1, 0.8), 220, 8);
  NEAR(hertz(d, 2.05, 0.4), 440, 8);

  AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
  AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:one];
  [p setVolumeRampFromStartVolume:0 toEndVolume:1 timeRange:range(0, 0.5)];
  [p setVolume:0.25 atTime:at(1)];
  mix.inputParameters = @[ p ];
  d = sound(c, mix, NULL);
  NEAR(loud(d, 0.24, 0.02), 0.25, 0.04);
  NEAR(loud(d, 1.1, 0.5), 0.125, 0.02);
  CHECK(loud(d, 2.1, 0.3) > 0.2);

  // Of two settings for the same time the later one counts.
  float from, to;
  CMTimeRange when;
  [p setVolume:1 atTime:kCMTimeZero];
  CHECK([p getVolumeRampForTime:at(0.1) startVolume:&from endVolume:&to timeRange:&when] && from == 1 && to == 1);
  for (int i = 0; i < 20; i++) [p setVolumeRampFromStartVolume:1 toEndVolume:(float)i / 40 timeRange:range(0, 0.5)];
  CHECK([p getVolumeRampForTime:at(0.1) startVolume:&from endVolume:&to timeRange:&when] && from == 1 && to == 19.0f / 40);
  CHECK([p getVolumeRampForTime:at(1.5) startVolume:&from endVolume:&to timeRange:&when] && from == 0.25f);

  // Two pieces that belong together make no noise where they meet.
  c = [AVMutableComposition composition];
  one = [c addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:0];
  [one insertTimeRange:range(0.1, 0.2) ofTrack:heard(tone) atTime:kCMTimeZero error:NULL];
  [one insertTimeRange:range(0.3, 0.2) ofTrack:heard(tone) atTime:at(0.2) error:NULL];
  d = sound(c, nil, NULL);
  const int16_t *s = d.bytes;
  int step = 0;
  for (NSUInteger i = 100; i * 4 + 8 < d.length - 400; i++) step = MAX(step, abs(s[i * 2 + 2] - s[i * 2]));
  CHECK(step < 1500);

  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:one outputSettings:@{AVFormatIDKey : @(kAudioFormatLinearPCM)}];
  AVAssetReader *r = reading(c, o);
  CMItemCount frames = 0;
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) frames += CMSampleBufferGetNumSamples(b);
  INT(r.status, AVAssetReaderStatusCompleted);
  NEAR(frames / 44100.0, 0.4, 0.01);
}

// ---- Video compositions ----
@interface Invert : NSObject <AVVideoCompositing>
@end
static int gAsked, gContexts;
@implementation Invert
- (NSDictionary *)sourcePixelBufferAttributes { return bgra(); }
- (NSDictionary *)requiredPixelBufferAttributesForRenderContext { return bgra(); }
- (void)renderContextChanged:(AVVideoCompositionRenderContext *)c {
  gContexts++;
  CHECK(CGSizeEqualToSize(c.size, CGSizeMake(160, 96)) && c.renderScale == 1);
}
- (void)startVideoCompositionRequest:(AVAsynchronousVideoCompositionRequest *)r {
  gAsked++;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    CVPixelBufferRef from = [r sourceFrameByTrackID:r.sourceTrackIDs.firstObject.intValue], to = [r.renderContext newPixelBuffer];
    if (!from) {
      CVPixelBufferRelease(to);
      return [r finishWithError:[NSError errorWithDomain:@"Invert" code:5 userInfo:nil]];
    }
    CVPixelBufferLockBaseAddress(from, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferLockBaseAddress(to, 0);
    for (size_t y = 0; y < CVPixelBufferGetHeight(to); y++) {
      const uint8_t *a = (const uint8_t *)CVPixelBufferGetBaseAddress(from) + y * CVPixelBufferGetBytesPerRow(from);
      uint8_t *b = (uint8_t *)CVPixelBufferGetBaseAddress(to) + y * CVPixelBufferGetBytesPerRow(to);
      for (size_t x = 0; x < CVPixelBufferGetWidth(to) * 4; x++) b[x] = x % 4 == 3 ? 255 : 255 - a[x];
    }
    CVPixelBufferUnlockBaseAddress(to, 0);
    CVPixelBufferUnlockBaseAddress(from, kCVPixelBufferLock_ReadOnly);
    [r finishWithComposedVideoFrame:to];
    CVPixelBufferRelease(to);
  });
}
@end
static CGImageRef picture(AVAsset *a, AVVideoComposition *c, double seconds) CF_RETURNS_RETAINED {
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:a];
  g.videoComposition = c;
  NSError *e;
  CGImageRef image = [g copyCGImageAtTime:at(seconds) actualTime:NULL error:&e];
  if (!image) fprintf(stderr, "no picture: %s\n", e.description.UTF8String);
  return image;
}
#define COLOR(image, x, y, r, g, b)                                                                                                         \
  do {                                                                                                                                      \
    int c_[3];                                                                                                                              \
    color_at(image, x, y, c_);                                                                                                              \
    check_result(abs(c_[0] - (r)) < 28 && abs(c_[1] - (g)) < 28 && abs(c_[2] - (b)) < 28, __FILE__, __LINE__, F(@"%d %d %d, not " #r " " #g " " #b, c_[0], c_[1], c_[2])); \
  } while (0)
static void check_layers(void) {
  // Below, from 0 on, picture 255 would be white: 74 is the last. Above it another film, half as large on the right, that fades away.
  AVMutableComposition *c = [AVMutableComposition composition];
  AVMutableCompositionTrack *below = [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:0], *above = [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:0];
  AVAsset *a = film(@"numbers.mp4");
  [below insertTimeRange:range(0, 2) ofTrack:seen(a) atTime:kCMTimeZero error:NULL];
  [above insertTimeRange:range(1, 1) ofTrack:seen(a) atTime:kCMTimeZero error:NULL];
  AVMutableVideoCompositionLayerInstruction *top = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:above];
  AVMutableVideoCompositionLayerInstruction *under = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:below];
  [top setTransform:CGAffineTransformMake(0.5, 0, 0, 0.5, 160, 0) atTime:kCMTimeZero];
  [top setOpacityRampFromStartOpacity:1 toEndOpacity:0 timeRange:range(0.4, 0.4)];
  [under setCropRectangle:CGRectMake(0, 0, 80, 96) atTime:at(1)];
  AVMutableVideoCompositionInstruction *how = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
  how.timeRange = range(0, 2);
  how.layerInstructions = @[ top, under ];
  UIColor *back = [UIColor colorWithRed:0.5 green:0 blue:1 alpha:1];
  how.backgroundColor = back.CGColor;
  AVMutableVideoComposition *v = [AVMutableVideoComposition videoComposition];
  v.frameDuration = CMTimeMake(1, 10);
  v.renderSize = CGSizeMake(240, 96);
  v.instructions = @[ how ];
  CHECK([v isValidForAsset:c timeRange:range(0, 2) validationDelegate:nil]);
  CHECK(![v isValidForAsset:c timeRange:range(0, 3) validationDelegate:nil] == NO);  // the asset is no longer than that
  CHECK(how.containsTweening && [how.requiredSourceTrackIDs isEqual:(@[ @(above.trackID), @(below.trackID) ])]);
  float from, to;
  CMTimeRange when;
  CHECK([top getOpacityRampForTime:at(0.5) startOpacity:&from endOpacity:&to timeRange:&when] && from == 1 && to == 0 && !CMTimeCompare(when.start, at(0.4)));
  CHECK(![top getOpacityRampForTime:at(0.1) startOpacity:&from endOpacity:&to timeRange:&when]);

  CGImageRef i = picture(c, v, 0.05);
  INT(CGImageGetWidth(i), 240);
  INT(CGImageGetHeight(i), 96);
  COLOR(i, 20 / 240.0, 0.75, 255, 0, 0);        // the lower one's red
  COLOR(i, 170 / 240.0, 36 / 96.0, 255, 0, 0);  // the upper one's, at half the size
  COLOR(i, 230 / 240.0, 36 / 96.0, 128, 128, 128);
  COLOR(i, 200 / 240.0, 0.75, 128, 0, 255);     // nothing but the background
  CGImageRelease(i);
  i = picture(c, v, 0.6);
  COLOR(i, 170 / 240.0, 36 / 96.0, 191, 0, 128);  // half of it is gone
  CGImageRelease(i);
  i = picture(c, v, 1.5);
  COLOR(i, 170 / 240.0, 36 / 96.0, 128, 0, 255);
  COLOR(i, 20 / 240.0, 0.75, 255, 0, 0);
  COLOR(i, 100 / 240.0, 0.75, 128, 0, 255);  // cut off
  CGImageRelease(i);

  AVAssetReaderVideoCompositionOutput *o = [AVAssetReaderVideoCompositionOutput assetReaderVideoCompositionOutputWithVideoTracks:c.tracks videoSettings:bgra()];
  o.videoComposition = v;
  AVAssetReader *r = reading(c, o);
  int count = 0;
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    NEAR(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)), count++ / 10.0, 1e-9);
    INT(CVPixelBufferGetWidth(CMSampleBufferGetImageBuffer(b)), 240);
  }
  INT(r.status, AVAssetReaderStatusCompleted);
  INT(count, 20);
}
static void check_own(void) {
  AVAsset *a = film(@"numbers.mp4");
  AVMutableVideoComposition *v = [AVMutableVideoComposition videoCompositionWithPropertiesOfAsset:a];
  CHECK(CGSizeEqualToSize(v.renderSize, CGSizeMake(160, 96)) && !CMTimeCompare(v.frameDuration, CMTimeMake(1, 25)));
  INT(v.instructions.count, 1);
  INT(shown(a, v, 0.5), 12);
  v.customVideoCompositorClass = Invert.class;
  INT(shown(a, v, 0.5), 255 - 12);
  CHECK(gAsked == 1 && gContexts == 1);

  AVVideoComposition *turned = [AVVideoComposition videoCompositionWithPropertiesOfAsset:film(@"turned.mov")];
  CHECK(CGSizeEqualToSize(turned.renderSize, CGSizeMake(96, 160)));
  CGImageRef i = picture(film(@"turned.mov"), turned, 0);
  COLOR(i, 0.25, 0.125, 255, 0, 0);
  COLOR(i, 0.25, 0.375, 0, 255, 0);
  CGImageRelease(i);

  __block AVVideoComposition *filtered;
  __block int filters = 0;
  [AVVideoComposition videoCompositionWithAsset:a
                   applyingCIFiltersWithHandler:^(AVAsynchronousCIImageFilteringRequest *r) {
                     filters++;
                     CIFilter *f = [CIFilter filterWithName:@"CIColorInvert"];
                     [f setValue:r.sourceImage forKey:kCIInputImageKey];
                     [r finishWithImage:f.outputImage context:nil];
                   }
                              completionHandler:^(AVVideoComposition *c, NSError *e) { filtered = c; }];
  WAIT(filtered);
  INT(shown(a, filtered, 0.2), 255 - 5);
  INT(filters, 1);

  // Core Animation around it: the film in the lower half of a layer, and beside it something that moves with the film's time.
  CALayer *whole = [CALayer layer], *inner = [CALayer layer], *box = [CALayer layer];
  whole.frame = CGRectMake(0, 0, 160, 192);
  whole.backgroundColor = UIColor.yellowColor.CGColor;
  inner.frame = CGRectMake(0, 96, 160, 96);
  box.frame = CGRectMake(0, 0, 40, 40);
  box.backgroundColor = UIColor.blueColor.CGColor;
  [whole addSublayer:inner];
  [whole addSublayer:box];
  CABasicAnimation *moves = [CABasicAnimation animationWithKeyPath:@"position.x"];
  moves.fromValue = @20;
  moves.toValue = @140;
  moves.beginTime = AVCoreAnimationBeginTimeAtZero;
  moves.duration = 2;
  moves.removedOnCompletion = NO;
  moves.fillMode = kCAFillModeBoth;
  [box addAnimation:moves forKey:nil];
  v.customVideoCompositorClass = nil;
  v.renderSize = CGSizeMake(160, 192);
  v.animationTool = [AVVideoCompositionCoreAnimationTool videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayer:inner inLayer:whole];
  i = picture(a, v, 1);
  COLOR(i, 0.5, 0.05, 0, 0, 255);
  COLOR(i, 0.1, 0.05, 255, 255, 0);
  CGImageRelease(i);
  i = picture(a, v, 0);
  COLOR(i, 0.1, 0.05, 0, 0, 255);
  CGImageRelease(i);
}

// ---- Playing ----
static void check_player(void) {
  AVMutableComposition *c = two();
  AVMutableCompositionTrack *t = [c addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:0];
  [t insertTimeRange:range(0, 1) ofTrack:heard(film(@"tone.m4a")) atTime:kCMTimeZero error:NULL];
  AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:[c copy]];
  AVPlayerItemVideoOutput *o = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:bgra()];
  [item addOutput:o];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status == AVPlayerItemStatusReadyToPlay);
  NEAR(CMTimeGetSeconds(item.duration), 1.6, 1e-6);
  CHECK(CGSizeEqualToSize(item.presentationSize, CGSizeMake(160, 96)));
  INT(item.tracks.count, 2);
  __block BOOL done = NO;
  [item seekToTime:at(0.5) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) { done = finished; }];
  WAIT(done);
  WAIT([o hasNewPixelBufferForItemTime:at(0.5)]);
  CVPixelBufferRef b = [o copyPixelBufferForItemTime:at(0.5) itemTimeForDisplay:NULL];
  CIImage *i = [CIImage imageWithCVPixelBuffer:b];
  CGImageRef image = [[CIContext context] createCGImage:i fromRect:i.extent];
  INT(number_of(image), 1);
  CGImageRelease(image);
  CVPixelBufferRelease(b);
  AVMutableVideoComposition *v = [AVMutableVideoComposition videoCompositionWithPropertiesOfAsset:item.asset];
  v.renderSize = CGSizeMake(320, 200);
  item.videoComposition = v;
  CHECK(CGSizeEqualToSize(item.presentationSize, CGSizeMake(320, 200)));
  AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
  item.audioMix = mix;
  __block BOOL ended = NO;
  id token = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:nil usingBlock:^(NSNotification *n) { ended = YES; }];
  [p play];
  WAIT(ended);
  [NSNotificationCenter.defaultCenter removeObserver:token];
}

@interface Delegate : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@end
@implementation Delegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _window.rootViewController = [UIViewController new];
  [_window makeKeyAndVisible];
  [self performSelector:@selector(run) withObject:nil afterDelay:0];
  return YES;
}
#define RUN(name)                                                                         \
  @autoreleasepool {                                                                      \
    NSDate *begin = [NSDate date];                                                        \
    check_##name();                                                                       \
    fprintf(stderr, "part %s: %.1f s\n", #name, -begin.timeIntervalSinceNow);             \
  }
- (void)run {
  if (!getenv("NO_VIDEO")) {
    RUN(edits)
    RUN(pictures)
    RUN(sound)
    RUN(layers)
    RUN(own)
    RUN(player)
  }
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
  exit(0);
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(Delegate.class));
  }
}
