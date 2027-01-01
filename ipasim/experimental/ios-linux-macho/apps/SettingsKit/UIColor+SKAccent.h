#import <UIKit/UIKit.h>

@interface UIColor (SKAccent)
@property (class, nonatomic, readonly) NSArray<NSString *> *sk_accentNames;
+ (UIColor *)sk_accentNamed:(NSString *)name;
@end
