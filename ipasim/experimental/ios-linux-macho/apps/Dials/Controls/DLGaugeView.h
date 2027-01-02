#import <UIKit/UIKit.h>

/// Three quarters of a circle that fill up to a value from 0 to 1.
@interface DLGaugeView : UIView

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSArray<UIColor *> *colors; // from the start of the scale to its end; one is enough
@property (nonatomic, readonly) double value;

/// From wherever the gauge is drawn now, also in the middle of another animation, whose completion then gets NO.
- (void)setValue:(double)value animated:(BOOL)animated completion:(void (^)(BOOL finished))completion;

@end
