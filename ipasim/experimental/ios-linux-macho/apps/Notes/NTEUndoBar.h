#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// A bar that slides up from the bottom of a view for a few seconds, with one action.
@interface NTEUndoBar : UIView
+ (instancetype)showInView:(UIView *)view message:(NSString *)message actionTitle:(NSString *)actionTitle handler:(void (^)(void))handler;
- (void)dismiss;
@end

NS_ASSUME_NONNULL_END
