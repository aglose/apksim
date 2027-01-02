// What is not in the other check apps: WebP pictures, compressed textures, large web pages, tables of rich text, groups of contacts, events that repeat,
// edits of photos, films with several edits, digits of other scripts, files that must not change. Prints FAIL lines for what is off; check.py reads them.
#import "check.h"
int failures, checks;

CGContextRef bitmap(size_t w, size_t h) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  return c;
}
Px at(CGContextRef c, int x, int y) {
  const uint8_t *p = (const uint8_t *)CGBitmapContextGetData(c) + (size_t)y * CGBitmapContextGetBytesPerRow(c) + (size_t)x * 4;
  int a = p[3];
  return a ? (Px){(p[0] * 255 + a / 2) / a, (p[1] * 255 + a / 2) / a, (p[2] * 255 + a / 2) / a, a} : (Px){0, 0, 0, 0};
}
Px pixel(CGImageRef image, int x, int y) {
  if (!image) return (Px){-1, -1, -1, -1};
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  CGContextRef c = bitmap(w, h);
  CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
  Px p = at(c, x, y);
  CGContextRelease(c);
  return p;
}
BOOL waited(double seconds, BOOL (^done)(void)) {
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (!done() && end.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  return done();
}
UIImage *shown(CGSize size, void (^draw)(CGContextRef c)) {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat];
  f.scale = 1;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { draw(c.CGContext); }];
}

@interface Result : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation Result
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  [self.window makeKeyAndVisible];
  [self performSelector:@selector(begin) withObject:nil afterDelay:0];
  return YES;
}
- (void)begin {
  webp();
  textures();
  tables();
  people();
  repeats();
  photos();
  files();
  printf("%d checks, %d failed\n", checks, failures);
  fflush(stdout);
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"Result"); }
}
