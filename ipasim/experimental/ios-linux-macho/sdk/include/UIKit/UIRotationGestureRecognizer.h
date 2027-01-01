#ifndef APX_UIROTATIONGESTURERECOGNIZER_H
#define APX_UIROTATIONGESTURERECOGNIZER_H
#import <UIKit/UIGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIRotationGestureRecognizer : UIGestureRecognizer
@property(nonatomic) CGFloat rotation;
@property(nonatomic, readonly) CGFloat velocity;
@end
NS_ASSUME_NONNULL_END
#endif
