#import <UIKit/UIKit.h>

/// A card with two sides that turns around its upright axis, seen in perspective.
@interface DLFlipCard : UIView

@property (nonatomic, readonly, getter=isFlipped) BOOL flipped;
/// Radians; held, not animated by itself.
@property (nonatomic) CGFloat tilt;

- (instancetype)initWithFront:(UIView *)front back:(UIView *)back;
- (void)flipWithCompletion:(void (^)(void))completion;

@end
