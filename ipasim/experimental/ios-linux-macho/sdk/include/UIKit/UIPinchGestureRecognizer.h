#ifndef APX_UIPINCHGESTURERECOGNIZER_H
#define APX_UIPINCHGESTURERECOGNIZER_H
#import <UIKit/UIGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIPinchGestureRecognizer : UIGestureRecognizer
@property(nonatomic) CGFloat scale;
@property(nonatomic, readonly) CGFloat velocity;
@end
NS_ASSUME_NONNULL_END
#endif
