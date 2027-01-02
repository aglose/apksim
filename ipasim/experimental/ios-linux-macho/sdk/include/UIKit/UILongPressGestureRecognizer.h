#ifndef APX_UILONGPRESSGESTURERECOGNIZER_H
#define APX_UILONGPRESSGESTURERECOGNIZER_H
#import <UIKit/UIGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UILongPressGestureRecognizer : UIGestureRecognizer
@property(nonatomic) NSUInteger numberOfTapsRequired;
@property(nonatomic) NSUInteger numberOfTouchesRequired;
@property(nonatomic) NSTimeInterval minimumPressDuration;
@property(nonatomic) CGFloat allowableMovement;
@end
NS_ASSUME_NONNULL_END
#endif
