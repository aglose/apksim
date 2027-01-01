#import <UIKit/UIKit.h>

// Grey bars with a light running over them, in the places of what is being loaded.
@interface WXSkeletonView : UIView
{
    CAGradientLayer *_shine;
    CAShapeLayer *_bars;
}
- (void)startAnimating;
- (void)stopAnimating;
@end
