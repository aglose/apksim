// Core Graphics, Core Text, colours, fonts, text and images, checked by the pixels and numbers they give. Prints FAIL
// lines for what is off; check.py reads them.
#import "check.h"
#import <UIKit/UIKit.h>
#include <stdlib.h>
int failures, checks;

CGContextRef bitmap(size_t w, size_t h) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  return c;
}
static Px straight(const uint8_t *p) {
  int a = p[3];
  return a ? (Px){(p[0] * 255 + a / 2) / a, (p[1] * 255 + a / 2) / a, (p[2] * 255 + a / 2) / a, a} : (Px){0, 0, 0, 0};
}
Px at(CGContextRef c, int x, int y) {
  return straight((const uint8_t *)CGBitmapContextGetData(c) + y * CGBitmapContextGetBytesPerRow(c) + x * 4);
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

// The driver wants a window: the result is in it, over a picture that check.py compares with the screen.
@interface Result : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@interface Picture : UIView
@end
@implementation Picture
- (void)drawRect:(CGRect)rect {  // 100 x 100: red above, blue below, a green disc in the middle
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 100, 50));
  [[UIColor blueColor] setFill];
  UIRectFill(CGRectMake(0, 50, 100, 50));
  [[UIColor greenColor] setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(30, 30, 40, 40)] fill];
}
@end
@implementation Result
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  UIView *all = self.window.rootViewController.view;
  all.backgroundColor = [UIColor whiteColor];
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 80, 300, 30)];
  label.text = [NSString stringWithFormat:@"%d checks, %d failed", checks, failures];
  [all addSubview:label];
  Picture *drawn = [[Picture alloc] initWithFrame:CGRectMake(20, 120, 100, 100)];
  drawn.isAccessibilityElement = YES;
  drawn.accessibilityLabel = @"Drawn";
  [all addSubview:drawn];
  UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(100, 100)];
  UIImageView *image = [[UIImageView alloc] initWithFrame:CGRectMake(140, 120, 100, 100)];
  image.image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *c) { [drawn drawRect:drawn.bounds]; }];
  image.isAccessibilityElement = YES;
  image.accessibilityLabel = @"Image";
  [all addSubview:image];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    core_graphics();
    colors_and_fonts();
    text();
    core_text();
    shapes();
    pages();
    right_to_left();
    images();
    filters();
  }
  printf("%d checks, %d failed\n", checks, failures);
  fflush(stdout);
  return UIApplicationMain(argc, argv, nil, @"Result");
}
