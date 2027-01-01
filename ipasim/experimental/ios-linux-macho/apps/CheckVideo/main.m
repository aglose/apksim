// Films with the plugin "video": what is read, decoded and shown, picture by picture. The clips are tests/tools/make_films.py's.
#import "Check.h"
#import <AVKit/AVKit.h>
#import <VideoToolbox/VideoToolbox.h>

#define PARTS(X) X(generator) X(kinds) X(output) X(passthrough) X(pictures) X(sound) X(session) X(damaged) \
  X(edges) X(gaps) X(sessions) X(open) X(cancel) X(asked) X(queue) X(failures) X(streams) X(hostile) X(growing) X(buffers) X(samples) X(layer)
#define DECLARE(name) void check_##name(void);
PARTS(DECLARE)
void samples_page(CALayer *in);
void ahead_page(CALayer *in);
void still_page(CALayer *in);
void heard_page(void);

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
NSURL *clip(NSString *name) { return [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:name]; }
CMTime at(double seconds) { return CMTimeMakeWithSeconds(seconds, 600); }

static BOOL near(const uint8_t *p, int r, int g, int b) { return abs(p[2] - r) < 24 && abs(p[1] - g) < 24 && abs(p[0] - b) < 24; }
int number_in(const uint8_t *bgra, size_t row, size_t width, size_t height, BOOL colours) {
  int n = 0;
  for (size_t i = 0; i < 8; i++) {
    const uint8_t *p = bgra + height / 4 * row + (width * (2 * i + 1) / 16) * 4;
    if (!near(p, 0, 0, 0) && !near(p, 255, 255, 255)) return -1;
    n = n * 2 + (p[1] > 128);
  }
  static const int lower[4][3] = {{255, 0, 0}, {0, 255, 0}, {0, 0, 255}, {128, 128, 128}};
  for (size_t i = 0; colours && i < 4; i++) {
    const uint8_t *p = bgra + height * 3 / 4 * row + (width * (2 * i + 1) / 8) * 4;
    if (near(p, lower[i][0], lower[i][1], lower[i][2])) continue;
    fprintf(stderr, "colour %zu is %d %d %d\n", i, p[2], p[1], p[0]);
    return -1;
  }
  return n;
}
int number_of_image(CGImageRef image, BOOL colours) {
  if (!image) return -2;
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  NSMutableData *d = [NSMutableData dataWithLength:w * h * 4];
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(d.mutableBytes, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  return number_in(d.bytes, w * 4, w, h, colours);
}

@interface Delegate : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@end
static AVPlayerLayer *gFilm;
static UILabel *gStatus;

void check_layer(void) {
  UIView *v = UIApplication.sharedApplication.delegate.window.rootViewController.view;
  // One film that can be moved, and three that stand: turned, cut to its clean aperture, and one that this plugin may have no decoder for.
  struct { NSString *name; CGRect frame; AVLayerVideoGravity gravity; } all[] = {
      {@"numbers.mp4", {{20, 60}, {320, 192}}, nil},
      {@"turned.mov", {{20, 270}, {96, 160}}, AVLayerVideoGravityResize},
      {@"cut.mp4", {{130, 270}, {160, 96}}, nil},
      {@"hevc.mp4", {{130, 380}, {200, 60}}, AVLayerVideoGravityResizeAspectFill},
  };
  NSMutableArray<AVPlayerLayer *> *layers = [NSMutableArray array];
  for (int i = 0; i < 4; i++) {
    AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:[AVPlayer playerWithURL:clip(all[i].name)]];
    l.frame = all[i].frame;
    if (all[i].gravity) l.videoGravity = all[i].gravity;
    [v.layer addSublayer:l];
    [layers addObject:l];
    CHECK(!l.readyForDisplay);
  }
  gFilm = layers[0];
  for (AVPlayerLayer *l in layers) WAIT(l.readyForDisplay);
  CHECK(CGRectEqualToRect(gFilm.videoRect, gFilm.bounds));
  __weak AVPlayer *weak = gFilm.player;
  [gFilm.player addPeriodicTimeObserverForInterval:at(0.1) queue:nil usingBlock:^(CMTime t) {
    gStatus.text = F(@"%s %.2f", weak.rate ? "plays" : "stands", CMTimeGetSeconds(t));
  }];
}

@implementation Delegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _window.rootViewController = [UIViewController new];
  _window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  gStatus = [[UILabel alloc] initWithFrame:CGRectMake(20, 500, 300, 30)];
  gStatus.text = @"checks";
  [_window.rootViewController.view addSubview:gStatus];
  [_window makeKeyAndVisible];
  [self performSelector:@selector(run) withObject:nil afterDelay:0];
  return YES;
}
- (void)run {
  if (!VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)) {  // without the plugin: that everything says so, and ends
    AVAssetTrack *t = [[AVURLAsset URLAssetWithURL:clip(@"live.mp4") options:nil] tracksWithMediaType:AVMediaTypeVideo].firstObject;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:[AVURLAsset URLAssetWithURL:clip(@"live.mp4") options:nil] error:NULL];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[r.asset tracksWithMediaType:AVMediaTypeVideo].firstObject outputSettings:@{}];
    [r addOutput:o];
    CHECK(t.isPlayable && !t.isDecodable && ![r startReading] && r.status == AVAssetReaderStatusFailed && r.error.code == AVErrorDecoderNotFound);
    check_passthrough();
    AVPlayer *p = [AVPlayer playerWithURL:clip(@"hls/main.m3u8")];  // it plays, though nothing is seen of it
    WAIT(p.currentItem.status == AVPlayerItemStatusReadyToPlay && CMTimeGetSeconds(p.currentItem.duration) == 3);
    check_buffers();  // needs none
    fprintf(stderr, "NO DECODER %d checks, %d failed\n", gChecks, gFailed);
    return;
  }
  const char *only = getenv("CHECKVIDEO_ONLY"), *page = getenv("CHECKVIDEO_PAGE");
  if (page) {  // one film and nothing else, for check.py
    [gStatus removeFromSuperview];
    NSString *name = @(page);
    BOOL far = getenv("CHECKVIDEO_FAR") != NULL;  // where nobody sees it, though it is not hidden
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(20, 60, 320, 192)];
    v.clipsToBounds = YES;
    [_window.rootViewController.view addSubview:v];
    if ([@[ @"samples", @"ahead", @"still", @"heard" ] containsObject:name]) {
      if ([name isEqual:@"samples"]) samples_page(v.layer);
      else if ([name isEqual:@"heard"]) heard_page();
      else if ([name isEqual:@"ahead"]) ahead_page(v.layer);
      else still_page(v.layer);
      fprintf(stderr, "PAGE\n");
      return;
    }
    gFilm = [AVPlayerLayer playerLayerWithPlayer:[AVPlayer playerWithURL:[name containsString:@"://"] ? [NSURL URLWithString:name] : clip(name)]];
    gFilm.frame = CGRectMake(0, far ? 500 : 0, 320, 192);
    [v.layer addSublayer:gFilm];
    if ([name containsString:@"/bad/"]) {
      WAIT(gFilm.player.currentItem.status == AVPlayerItemStatusFailed);
      fprintf(stderr, "REFUSED\n");
    } else {
      WAIT(gFilm.readyForDisplay);
    }
    fprintf(stderr, "PAGE\n");
    return;
  }
#define RUN(name) \
  if (!only || strstr(only, #name)) { \
    @autoreleasepool { \
      NSDate *begin = [NSDate date]; \
      check_##name(); \
      fprintf(stderr, "part %s: %.1f s\n", #name, -begin.timeIntervalSinceNow); \
    } \
  }
  PARTS(RUN)
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(Delegate.class));
  }
}
