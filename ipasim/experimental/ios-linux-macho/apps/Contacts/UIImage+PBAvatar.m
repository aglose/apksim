#import "UIImage+PBAvatar.h"

@implementation UIImage (PBAvatar)

+ (UIImage *)pb_avatarWithInitials:(NSString *)initials hue:(CGFloat)hue size:(CGFloat)size {
  static NSCache<NSString *, UIImage *> *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    cache = [[NSCache alloc] init];
    cache.countLimit = 200;
  });
  NSString *key = [NSString stringWithFormat:@"%@/%.2f/%.0f", initials, hue, size];
  UIImage *image = [cache objectForKey:key];
  if (image) return image;

  CGRect bounds = CGRectMake(0, 0, size, size);
  UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:bounds];
  image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
    [[UIColor colorWithHue:hue saturation:0.45 brightness:0.75 alpha:1] setFill];
    CGContextFillEllipseInRect(context.CGContext, bounds);
    NSDictionary *attributes = @{
      NSFontAttributeName : [UIFont systemFontOfSize:round(size * 0.4) weight:UIFontWeightSemibold],
      NSForegroundColorAttributeName : [UIColor whiteColor],
    };
    CGSize textSize = [initials sizeWithAttributes:attributes];
    [initials drawAtPoint:CGPointMake((size - textSize.width) / 2, (size - textSize.height) / 2) withAttributes:attributes];
  }];
  [cache setObject:image forKey:key];
  return image;
}

@end
