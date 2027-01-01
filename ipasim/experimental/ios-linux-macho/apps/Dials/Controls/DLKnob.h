#import <UIKit/UIKit.h>

/// A turning knob: 0 to 100 over three quarters of a circle, the gap at the bottom.
/// Sends UIControlEventValueChanged while it turns (only at the end when not continuous).
@interface DLKnob : UIControl

@property (nonatomic) double value;
@property (nonatomic, getter=isContinuous) BOOL continuous;

- (void)setValue:(double)value animated:(BOOL)animated;

@end
