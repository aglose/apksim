// What is written, exported and new in AVFoundation, Speech and SoundAnalysis. The clips are those of CheckCompose.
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

void sound_of(AVAsset *a, double from, double length, double *most, double *hertz) {
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:NULL];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:heard(a)
      outputSettings:@{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @44100, AVNumberOfChannelsKey : @1, AVLinearPCMBitDepthKey : @16}];
  r.timeRange = range(from, length);
  [r addOutput:o];
  [r startReading];
  int16_t before = 0;
  int loud = 0, turns = 0;
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    CMBlockBufferRef d = CMSampleBufferGetDataBuffer(b);
    NSMutableData *some = [NSMutableData dataWithLength:CMBlockBufferGetDataLength(d)];
    CMBlockBufferCopyDataBytes(d, 0, some.length, some.mutableBytes);
    const int16_t *s = some.bytes;
    for (NSUInteger i = 0; i < some.length / 2; i++) {
      loud = MAX(loud, abs(s[i]));
      turns += before < 0 && s[i] >= 0;
      before = s[i];
    }
  }
  if (r.status != AVAssetReaderStatusCompleted) check_result(NO, __FILE__, __LINE__, F(@"not read: %@", r.error));
  *most = loud / 32768.0;
  *hertz = turns / length;
}

void check_writer(void);
void check_export(void);
void check_item(void);
void check_space(void);
void check_absent(void);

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
    RUN(writer)
    RUN(export)
    RUN(item)
  }
  RUN(space)
  RUN(absent)
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
  exit(0);
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(Delegate.class));
  }
}
