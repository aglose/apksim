#import <UIKit/UIKit.h>

// Shows a product as a card that grows out of its swatch and is pulled down to close it.
@interface ProductPresentation : NSObject <UIViewControllerTransitioningDelegate>
- (instancetype)initWithSource:(UIView *)source;
- (void)attachTo:(UIViewController *)controller;
@end
