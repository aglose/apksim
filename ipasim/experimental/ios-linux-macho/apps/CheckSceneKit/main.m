// Scenes in 3D: what SceneKit draws, moves, lets fall and reads. All is checked in the process.
#import "Check.h"

static int passed, failed;
SCNView *stage;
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
double light(UIImage *image, CGFloat x, CGFloat y) {
  CGFloat r = 0, g = 0, b = 0, a = 0;
  [dot(image, x, y) getRed:&r green:&g blue:&b alpha:&a];
  return (r + g + b) / 3 * a;
}
BOOL alike(UIColor *a, UIColor *b) {
  CGFloat p[4] = {0}, q[4] = {0};
  [a getRed:p green:p + 1 blue:p + 2 alpha:p + 3];
  [b getRed:q green:q + 1 blue:q + 2 alpha:q + 3];
  BOOL ok = fabs(p[3] - q[3]) < .03;
  for (int i = 0; i < 3 && q[3] > 0; i++) ok &= fabs(p[i] - q[i]) < .03;
  return ok;
}
SCNNode *plain(SCNGeometry *g, UIColor *color) {
  SCNNode *n = lit(g, color);
  for (SCNMaterial *m in g.materials) m.lightingModelName = SCNLightingModelConstant;
  return n;
}
SCNNode *lit(SCNGeometry *g, UIColor *color) {
  SCNMaterial *m = [SCNMaterial material];
  m.diffuse.contents = color, m.lightingModelName = SCNLightingModelLambert, g.materials = @[m];
  return [SCNNode nodeWithGeometry:g];
}
SCNScene *flat(SCNNode **eye) {
  SCNScene *s = [SCNScene scene];
  SCNNode *n = [SCNNode node];
  n.camera = [SCNCamera camera], n.camera.usesOrthographicProjection = YES, n.camera.orthographicScale = 5, n.position = SCNVector3Make(0, 0, 20);
  [s.rootNode addChildNode:n];
  if (eye) *eye = n;
  return s;
}
UIImage *taken(SCNScene *scene, double time) {
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = scene;
  return [r snapshotAtTime:time withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone];
}
void saved(UIImage *image, NSString *name) {
  const char *folder = getenv("CHECK_PICTURES");
  if (folder && image) [UIImagePNGRepresentation(image) writeToFile:[NSString stringWithFormat:@"%s/%@.png", folder, name] atomically:YES];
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
  stage = [[SCNView alloc] initWithFrame:CGRectMake(20, 100, 200, 200)];
  [top.view addSubview:stage];
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    void (*all[])(void) = {shapes, looks, moves, bodies, files, views, odd, maths, shaders, cameras, layers, screen};
    const char *only = getenv("CHECK_PART");  // one of them, while working on it
    for (int i = 0; i < (int)(sizeof all / sizeof *all); i++) {
      if (only && atoi(only) != i) continue;
      NSDate *from = NSDate.date;
      @autoreleasepool { all[i](); }
      NSLog(@"part %d took %.1f s", i, -from.timeIntervalSinceNow);
    }
    NSLog(@"CheckSceneKit: %d passed, %d failed", passed, failed);
  }];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
