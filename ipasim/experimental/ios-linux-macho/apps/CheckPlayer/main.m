// AVFoundation's player without a decoder: assertions at launch, then a film on the screen for check.py.
#import "Clips.h"

#define PARTS(X) X(tracks) X(failures) X(pictures) X(order) X(loop) X(seeks) X(rates) X(observers) X(handlers) X(crossings) X(ends) X(starts) X(sources) X(ranges) X(answers) X(leaving) X(memory) X(loader) X(redirects) X(radio) X(headers) X(metadata) X(selection) X(queue) X(looper) X(layer) X(controls) X(small)
#define DECLARE(name) void check_##name(void);
PARTS(DECLARE)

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
NSString *thrown(void (^block)(void)) {
  @try {
    block();
  } @catch (NSException *e) {
    return e.name;
  }
  return nil;
}
NSURL *clip(NSString *name) { return [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:name]; }
NSURL *remote(NSString *path) { return [NSURL URLWithString:F(@"%s/%@", getenv("CHECKPLAYER_HTTP") ?: "http://127.0.0.1:1", path)]; }
AVPlayerItem *item(NSString *name) { return [AVPlayerItem playerItemWithURL:clip(name)]; }
CMTime at(double seconds) { return CMTimeMakeWithSeconds(seconds, 600); }

@implementation Diary {
  NSMutableArray *_watched, *_heard;
}
- (instancetype)init {
  if ((self = [super init])) {
    _lines = [NSMutableArray array];
    _watched = [NSMutableArray array];
    _heard = [NSMutableArray array];
  }
  return self;
}
- (void)watch:(id)object keys:(NSArray *)keys {
  for (NSString *key in keys) {
    [object addObserver:self forKeyPath:key options:NSKeyValueObservingOptionNew context:NULL];
    [_watched addObject:@[ object, key ]];
  }
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  id v = [object valueForKey:key];
  NSString *text = [v isKindOfClass:AVPlayerItem.class] ? ((AVURLAsset *)((AVPlayerItem *)v).asset).URL.lastPathComponent : v ? [v description] : @"-";
  if ([key isEqual:@"duration"]) text = F(@"%.0f", CMTimeGetSeconds([v CMTimeValue]));
  if ([key isEqual:@"presentationSize"]) text = F(@"%gx%g", [v CGSizeValue].width, [v CGSizeValue].height);
  [_lines addObject:F(@"%@ %@", key, text)];
}
- (void)hear:(NSNotificationName)name of:(id)object as:(NSString *)line {
  NSMutableArray *lines = _lines;
  [_heard addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:object queue:nil usingBlock:^(NSNotification *n) { [lines addObject:line]; }]];
}
- (void)stop {
  for (NSArray *w in _watched) [w[0] removeObserver:self forKeyPath:w[1]];
  for (id h in _heard) [NSNotificationCenter.defaultCenter removeObserver:h];
  [_watched removeAllObjects];
  [_heard removeAllObjects];
}
- (NSUInteger)count:(NSString *)line {
  NSUInteger n = 0;
  for (NSString *l in _lines) n += [l isEqual:line];
  return n;
}
@end

@implementation Hook {
  id _object;
  NSString *_key;
  void (^_block)(void);
}
+ (instancetype)on:(id)object key:(NSString *)key do:(void (^)(void))block {
  Hook *h = [Hook new];
  h->_object = object;
  h->_key = key;
  h->_block = [block copy];
  [object addObserver:h forKeyPath:key options:0 context:NULL];
  return h;
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context { _block(); }
- (void)stop {
  [_object removeObserver:self forKeyPath:_key];
  _object = nil;
}
@end
void busy(BOOL (^until)(void)) {
  while (!until()) usleep(2000);
}

@interface FilmView : UIView
@end
@implementation FilmView
+ (Class)layerClass { return AVPlayerLayer.class; }
@end

@interface Screen : UIViewController
@end
@implementation Screen {
  AVPlayer *_player;
  UILabel *_time, *_state;
}
- (UILabel *)label:(double)y {
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, y, self.view.bounds.size.width - 32, 30)];
  [self.view addSubview:l];
  return l;
}
- (UIButton *)button:(NSString *)title x:(double)x action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:title forState:UIControlStateNormal];
  b.frame = CGRectMake(x, 400, 120, 40);
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:b];
  return b;
}
- (void)viewDidLoad {
  CHECK(!AVPlayer.isObservationEnabled);
  AVPlayer.observationEnabled = NO;  // idempotent
  AVPlayer *probe = [AVPlayer new];
  CHECK(probe != nil);
  CHECK([thrown(^{ AVPlayer.observationEnabled = YES; }) isEqual:NSInvalidArgumentException]);
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  _time = [self label:320];
  _state = [self label:355];
  _state.text = @"testing";
  [self button:@"Start" x:16 action:@selector(start)];
  [self button:@"Full screen" x:140 action:@selector(full)];
}
- (void)ready { _state.text = @"ready"; }
- (void)start {
  FilmView *v = [[FilmView alloc] initWithFrame:CGRectMake(0, 100, self.view.bounds.size.width, 200)];
  v.backgroundColor = UIColor.redColor;
  [self.view addSubview:v];
  _player = [AVPlayer playerWithPlayerItem:item(@"film.mp4")];
  _player.actionAtItemEnd = AVPlayerActionAtItemEndNone;
  ((AVPlayerLayer *)v.layer).player = _player;
  __weak Screen *weak = self;
  [_player addPeriodicTimeObserverForInterval:CMTimeMake(1, 1) queue:nil usingBlock:^(CMTime t) { [weak show:t]; }];
  [_player addObserver:self forKeyPath:@"timeControlStatus" options:NSKeyValueObservingOptionInitial context:NULL];
  [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:_player.currentItem queue:nil
                                              usingBlock:^(NSNotification *n) { [weak again]; }];
  [_player play];
}
- (void)again { [_player seekToTime:kCMTimeZero]; }
- (void)show:(CMTime)t { _time.text = F(@"time %.1f", CMTimeGetSeconds(t)); }
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  _state.text = @[ @"paused", @"waiting", @"playing" ][_player.timeControlStatus];
}
- (void)full {
  AVPlayerViewController *vc = [AVPlayerViewController new];
  vc.player = [AVPlayer playerWithURL:clip(@"film.mp4")];
  vc.canStartPictureInPictureAutomaticallyFromInline = vc.entersFullScreenWhenPlaybackBegins = YES;
  vc.delegate = (id)self;
  vc.pixelBufferAttributes = @{@"PixelFormatType" : @0};
  vc.player.defaultRate = 0.3;  // ten seconds, for check.py to look around in
  [self presentViewController:vc animated:YES completion:^{ [vc.player play]; }];
}
@end

UIViewController *root(void) { return UIApplication.sharedApplication.windows.firstObject.rootViewController; }

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [Screen new];
  [self.window makeKeyAndVisible];
  [self performSelector:@selector(run) withObject:nil afterDelay:0];  // the main queue does not run inside its own blocks
  return YES;
}
- (void)run {
  const char *only = getenv("CHECKPLAYER_ONLY");
#define RUN(name)                                  \
  if (!only || !strcmp(only, #name)) {             \
    fprintf(stderr, "part " #name "\n");           \
    @autoreleasepool {                             \
      check_##name();                              \
    }                                              \
  }
  PARTS(RUN)
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
  [(Screen *)self.window.rootViewController ready];
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
  }
}
