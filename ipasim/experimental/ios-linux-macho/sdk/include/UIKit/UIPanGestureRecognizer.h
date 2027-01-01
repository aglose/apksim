#ifndef APX_UIPANGESTURERECOGNIZER_H
#define APX_UIPANGESTURERECOGNIZER_H
#import <UIKit/UIGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSInteger, UIScrollTypeMask) {
  UIScrollTypeMaskDiscrete = 1 << 0, UIScrollTypeMaskContinuous = 1 << 1, UIScrollTypeMaskAll = 3
};
NS_SWIFT_UI_ACTOR
@interface UIPanGestureRecognizer : UIGestureRecognizer
@property(nonatomic) NSUInteger minimumNumberOfTouches;
@property(nonatomic) NSUInteger maximumNumberOfTouches;
- (CGPoint)translationInView:(nullable UIView *)view;
- (void)setTranslation:(CGPoint)translation inView:(nullable UIView *)view;
- (CGPoint)velocityInView:(nullable UIView *)view;
@property(nonatomic) UIScrollTypeMask allowedScrollTypesMask;
@end
NS_ASSUME_NONNULL_END
#endif
