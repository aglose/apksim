// UIKit's core: views, layers, animations, scroll views and the application, checked from inside (checkcore://run);
// then the screens that check.py plays gestures on, whose events are printed. Expected values are what iOS does.
#import "check.h"
#include <stdarg.h>
#include <stdlib.h>

int failures, checks;
UIWindow *window;
UIView *stage;
static NSMutableArray<NSString *> *gLaunch;

void event(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *s = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
  printf("ev: %s\n", s.UTF8String);
  fflush(stdout);
}
void spin(double seconds) {
  __block BOOL turned = NO;
  dispatch_async(dispatch_get_main_queue(), ^{ turned = YES; });
  do {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
    seconds = 0.01;
  } while (!turned);
}
static double gFrozen;
static void clockOf(CALayer *l, float speed, double offset) {
  [CATransaction flush];
  l.speed = speed;
  l.timeOffset = offset;
  [CATransaction flush];
}
void freeze(void) {
  gFrozen = [stage.layer convertTime:CACurrentMediaTime() fromLayer:nil];
  clockOf(stage.layer, 0, gFrozen);
}
void at(double seconds) { clockOf(stage.layer, 0, gFrozen + seconds); }
static BOOL moves(CALayer *l) {
  for (NSString *key in l.animationKeys)
    if ([l animationForKey:key].removedOnCompletion) return YES;
  for (CALayer *s in l.sublayers)
    if (moves(s)) return YES;
  return NO;
}
void thaw(void) {
  static double ahead;  // of the clock: more every time, or only the first thaw would skip anything
  clockOf(stage.layer, 1, ahead += 1000);
  spinUntil(^{ return (BOOL)!moves(stage.layer); });
}
BOOL spinUntil(BOOL (^done)(void)) {
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:20];
  while (!done()) {
    if (end.timeIntervalSinceNow < 0) return NO;
    spin(0.01);
  }
  return YES;
}
Px pixelOf(CALayer *layer, double x, double y) {
  uint8_t p[4] = {0};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  // The layer's coordinates, y down, with the pixel wanted at the origin.
  CGContextTranslateCTM(c, 0, 1);
  CGContextScaleCTM(c, 1, -1);
  CGContextTranslateCTM(c, -floor(x), -floor(y));
  [layer renderInContext:c];
  CGContextRelease(c);
  return (Px){p[0], p[1], p[2], p[3]};
}
BOOL like(Px p, int r, int g, int b, int a) {
  return abs(p.r - r) <= 3 && abs(p.g - g) <= 3 && abs(p.b - b) <= 3 && abs(p.a - a) <= 3;
}

static NSMutableArray<NSString *> *gCalls;
@implementation Calls
+ (void)add:(NSString *)call {
  if (!gCalls) gCalls = [NSMutableArray array];
  [gCalls addObject:call];
}
+ (NSString *)take {
  NSString *s = [gCalls componentsJoinedByString:@" "] ?: @"";
  [gCalls removeAllObjects];
  return s;
}
@end

@interface Delegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation Delegate {
  UIWindow *_second;
}
- (BOOL)application:(UIApplication *)app willFinishLaunchingWithOptions:(NSDictionary *)options {
  gLaunch = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"will:%ld", (long)app.applicationState]];
  NSDictionary *names = @{UIApplicationDidFinishLaunchingNotification : @"nDidFinish",
                          UIApplicationDidBecomeActiveNotification : @"nActive",
                          UIApplicationWillResignActiveNotification : @"nResign",
                          UIApplicationDidEnterBackgroundNotification : @"nBackground",
                          UIApplicationWillEnterForegroundNotification : @"nForeground",
                          UIApplicationWillTerminateNotification : @"nTerminate"};
  for (NSString *n in names) {
    [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *note) {
      [self say:names[note.name]];
    }];
  }
  return YES;
}
- (void)say:(NSString *)s {
  if (gLaunch) [gLaunch addObject:s];
  else event(@"%@:%ld", s, (long)[UIApplication sharedApplication].applicationState);
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  [gLaunch addObject:[NSString stringWithFormat:@"did:%ld", (long)app.applicationState]];
  self.window = window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
  UIViewController *root = [UIViewController new];
  root.view.backgroundColor = [UIColor whiteColor];
  window.rootViewController = root;
  [window makeKeyAndVisible];
  return YES;
}
- (void)applicationDidBecomeActive:(UIApplication *)app { [self say:@"active"]; }
- (void)applicationWillResignActive:(UIApplication *)app { [self say:@"resign"]; }
- (void)applicationDidEnterBackground:(UIApplication *)app { [self say:@"background"]; }
- (void)applicationWillEnterForeground:(UIApplication *)app { [self say:@"foreground"]; }
- (void)applicationWillTerminate:(UIApplication *)app { [self say:@"terminate"]; }
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary *)options {
  if ([url.host isEqualToString:@"sync"]) event(@"sync%@", url.path);
  else if ([url.host isEqualToString:@"run"]) [self performSelector:@selector(run) withObject:nil afterDelay:0];
  else if ([url.host isEqualToString:@"ignore"]) [app beginIgnoringInteractionEvents];
  else if ([url.host isEqualToString:@"heed"]) [app endIgnoringInteractionEvents];
  else if ([url.host isEqualToString:@"screen"]) window.rootViewController = screenNamed(url.lastPathComponent);
  else if ([url.host isEqualToString:@"second"]) [self second];
  else event(@"open %@", url.absoluteString);
  return YES;
}
- (void)second {  // a window like the app's own, for as long as something needs the screen on its side
  if (_second) {
    _second.hidden = YES;
    _second = nil;
    return;
  }
  _second = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _second.rootViewController = screenNamed(@"wide");
  [_second makeKeyAndVisible];
}
- (void)run {
  SAME([gLaunch componentsJoinedByString:@" "], @"will:1 did:1 nDidFinish active nActive", "order of the launch");
  gLaunch = nil;
  struct { const char *name; void (*run)(void); } all[] = {{"application", application}, {"views", views},
      {"layers", layers}, {"animations", animations}, {"scrolling", scrolling}, {"dynamics", dynamics}};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    @autoreleasepool {
      double began = CACurrentMediaTime();
      stage = [[UIView alloc] initWithFrame:window.bounds];
      [window.rootViewController.view addSubview:stage];
      [Calls take];
      int before = failures, count = checks;
      all[i].run();
      printf("%s %s: %d checks, %.1f s\n", failures > before ? "FAIL" : "PASS", all[i].name, checks - count,
             CACurrentMediaTime() - began);
      fflush(stdout);
      [stage removeFromSuperview];
    }
  }
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, 350, 40)];
  l.text = [NSString stringWithFormat:@"%@: %d checks, %d failed", failures ? @"FAILED" : @"PASSED", checks, failures];
  [window.rootViewController.view addSubview:l];
  printf("%s CheckUIKitCore: %d checks, %d failed\n", failures ? "FAIL" : "PASS", checks, failures);
  fflush(stdout);
}
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([Delegate class]));
  }
}
