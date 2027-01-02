// Core Graphics, Core Animation and UIKit, what CheckGraphics has no room for: text that clips, rare pixel formats, archives of views and layers,
// symbols of several colours, tagged PDF files, replicas in colours, values in nibs. Prints FAIL lines for what is off; check.py reads them.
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
int covered(CGContextRef c, CGRect r) {
  int n = 0;
  for (int y = (int)CGRectGetMinY(r); y < CGRectGetMaxY(r); y++)
    for (int x = (int)CGRectGetMinX(r); x < CGRectGetMaxX(r); x++) n += at(c, x, y).a > 127;
  return n;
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
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 80, 300, 30)];
  [self.window.rootViewController.view addSubview:label];
  clipped_text();
  formats();
  archives();
  symbols();
  tags();
  layers();
  nibs();
  label.text = [NSString stringWithFormat:@"%d checks, %d failed", checks, failures];
  printf("%s\n", label.text.UTF8String);
  fflush(stdout);
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"Result"); }
}
