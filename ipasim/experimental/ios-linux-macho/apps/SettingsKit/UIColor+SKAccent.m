#import "UIColor+SKAccent.h"

@implementation UIColor (SKAccent)

+ (NSArray<NSString *> *)sk_accentNames {
    return @[ @"blue", @"green", @"orange", @"purple" ];
}

+ (UIColor *)sk_accentNamed:(NSString *)name {
    // -systemGreenColor and so on, by name.
    SEL selector = NSSelectorFromString([NSString stringWithFormat:@"system%@Color", name.capitalizedString]);
    if (![name isKindOfClass:[NSString class]] || ![UIColor respondsToSelector:selector]) return UIColor.systemBlueColor;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    return [UIColor performSelector:selector];
#pragma clang diagnostic pop
}

@end
