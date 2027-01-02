#ifndef APX_UISWIPEGESTURERECOGNIZER_H
#define APX_UISWIPEGESTURERECOGNIZER_H
#import <UIKit/UIGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSUInteger, UISwipeGestureRecognizerDirection) {
  UISwipeGestureRecognizerDirectionRight = 1 << 0, UISwipeGestureRecognizerDirectionLeft = 1 << 1,
  UISwipeGestureRecognizerDirectionUp = 1 << 2, UISwipeGestureRecognizerDirectionDown = 1 << 3
} NS_SWIFT_NAME(UISwipeGestureRecognizer.Direction);
NS_SWIFT_UI_ACTOR
@interface UISwipeGestureRecognizer : UIGestureRecognizer
@property(nonatomic) NSUInteger numberOfTouchesRequired;
@property(nonatomic) UISwipeGestureRecognizerDirection direction;
@end
NS_ASSUME_NONNULL_END
#endif
