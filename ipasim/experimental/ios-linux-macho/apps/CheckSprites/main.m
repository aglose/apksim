// Scenes, nodes, actions and bodies of SpriteKit. All is checked in the process, but the fingers come from outside.
#import "Check.h"

static int passed, failed;
SKView *stage;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}
BOOL waits(BOOL (^until)(void)) {
  static BOOL vain;
  double slow = MAX(1, NSProcessInfo.processInfo.environment[@"APKSIM_TEST_SLOW"].doubleValue);  // as in tests/apptest.py
  for (NSDate *end = [NSDate dateWithTimeIntervalSinceNow:(vain ? .5 : 10) * slow]; !until() && end.timeIntervalSinceNow > 0;)
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  BOOL done = until();
  if (!done) vain = YES;
  return done;
}
UIColor *dot(UIImage *image, CGFloat x, CGFloat y) {
  uint8_t p[4] = {0};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  CGContextDrawImage(c, CGRectMake(-x, y - image.size.height + 1, image.size.width, image.size.height), image.CGImage);
  CGContextRelease(c);
  return p[3] ? [UIColor colorWithRed:p[0] / (CGFloat)p[3] green:p[1] / (CGFloat)p[3] blue:p[2] / (CGFloat)p[3] alpha:p[3] / 255.] : UIColor.clearColor;
}
BOOL alike(UIColor *a, UIColor *b) {
  CGFloat p[4] = {0}, q[4] = {0};
  [a getRed:p green:p + 1 blue:p + 2 alpha:p + 3];
  [b getRed:q green:q + 1 blue:q + 2 alpha:q + 3];
  BOOL ok = fabs(p[3] - q[3]) < .03;
  for (int i = 0; i < 3 && q[3] > 0; i++) ok &= fabs(p[i] - q[i]) < .03;
  if (!ok) NSLog(@"%@ is not %@", a, b);
  return ok;
}
UIImage *seen(SKView *view) {
  return [[[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size] imageWithActions:^(UIGraphicsImageRendererContext *c) { [view.layer renderInContext:c.CGContext]; }];
}
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [UIWindow new];
  UIViewController *top = [UIViewController new];
  self.window.rootViewController = top;
  [self.window makeKeyAndVisible];
  stage = [[SKView alloc] initWithFrame:CGRectMake(20, 100, 200, 200)];
  [top.view addSubview:stage];
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    tree();
    actions();
    looks();
    shading();
    numbers();
    bodies();
    scenes();
    more();
    NSLog(@"CheckSprites: %d passed, %d failed", passed, failed);
  }];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
