#import "Check.h"

#define PARTS(X) X(first) X(names) X(collation) X(notifications) X(crypto) X(keychain) X(certificates) X(face) \
  X(location) X(finder) X(reachability) X(audio) X(media) \
  X(types) X(threads) X(constants) X(absent) X(libraries) X(accelerate) X(web) X(map)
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
NSString *hex(const void *bytes, size_t n) {
  NSMutableString *s = [NSMutableString string];
  for (size_t i = 0; i < n; i++) [s appendFormat:@"%02x", ((const uint8_t *)bytes)[i]];
  return s;
}
NSData *unhex(const char *text) {
  NSMutableData *d = [NSMutableData data];
  for (; text[0] && text[1]; text += 2) {
    char pair[3] = {text[0], text[1], 0};
    uint8_t b = strtoul(pair, NULL, 16);
    [d appendBytes:&b length:1];
  }
  return d;
}

@interface Screen : UIViewController
@end
static Screen *gScreen;
@implementation Screen {
 @public
  UILabel *_status;
  NSMutableArray *_actions;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _actions = [NSMutableArray array];
  _status = [[UILabel alloc] initWithFrame:CGRectMake(16, 200, self.view.bounds.size.width - 32, 60)];
  _status.numberOfLines = 3;
  _status.accessibilityIdentifier = @"status";
  _status.text = @"Ready";
  [self.view addSubview:_status];
}
- (void)press:(UIButton *)b { ((void (^)(void))_actions[b.tag])(); }
@end
UIViewController *root(void) { return gScreen; }
void status(NSString *text) {
  dispatch_async(dispatch_get_main_queue(), ^{ gScreen->_status.text = text; });
}
void button(NSString *title, void (^action)(void)) {
  [gScreen view];
  NSUInteger i = gScreen->_actions.count;
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:title forState:UIControlStateNormal];
  b.tag = i;
  double w = gScreen.view.bounds.size.width / 3;
  b.frame = CGRectMake(w * (i % 3), 270 + 40 * (i / 3), w, 38);
  [b addTarget:gScreen action:@selector(press:) forControlEvents:UIControlEventTouchUpInside];
  [gScreen->_actions addObject:[action copy]];
  [gScreen.view addSubview:b];
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  gScreen = [Screen new];
  self.window.rootViewController = gScreen;
  [self.window makeKeyAndVisible];
  [self performSelector:@selector(run) withObject:nil
             afterDelay:0];  // the main queue does not run inside its own blocks
  return YES;
}
- (void)run {
#define RUN(name) \
  fprintf(stderr, "part " #name "\n"); \
  check_##name();
  PARTS(RUN)
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
}
- (void)applicationWillResignActive:(UIApplication *)app { fprintf(stderr, "app resigns\n"); }
- (void)applicationDidBecomeActive:(UIApplication *)app { fprintf(stderr, "app active\n"); }
- (void)applicationWillEnterForeground:(UIApplication *)app { fprintf(stderr, "app enters\n"); }
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
  }
}
