#import <UIKit/UIKit.h>

@interface UIImage (PBAvatar)
/// A coloured disc with up to two letters. Drawn once for each combination.
+ (UIImage *)pb_avatarWithInitials:(NSString *)initials hue:(CGFloat)hue size:(CGFloat)size;
@end
