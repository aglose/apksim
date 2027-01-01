#ifndef APX_UITAPGESTURERECOGNIZER_H
#define APX_UITAPGESTURERECOGNIZER_H
#import <UIKit/UIGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UITapGestureRecognizer : UIGestureRecognizer
@property(nonatomic) NSUInteger numberOfTapsRequired;
@property(nonatomic) NSUInteger numberOfTouchesRequired;
@property(nonatomic) UIEventButtonMask buttonMaskRequired;
@end
NS_ASSUME_NONNULL_END
#endif
