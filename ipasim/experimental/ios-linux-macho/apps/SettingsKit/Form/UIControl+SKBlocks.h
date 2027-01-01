#import <UIKit/UIKit.h>

@interface UIControl (SKBlocks)
/// Calls the block with the control; it lives as long as the control does.
- (void)sk_on:(UIControlEvents)events do:(void (^)(__kindof UIControl *control))handler;
@end
