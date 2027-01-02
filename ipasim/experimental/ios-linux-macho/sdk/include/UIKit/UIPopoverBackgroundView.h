#ifndef APX_UIPOPOVERBACKGROUNDVIEW_H
#define APX_UIPOPOVERBACKGROUNDVIEW_H
#import <UIKit/UIPresentationController.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@protocol UIPopoverBackgroundViewMethods
+ (CGFloat)arrowBase;
+ (UIEdgeInsets)contentViewInsets;
+ (CGFloat)arrowHeight;
@end
// The border and the arrow of a popover, drawn by the app: only a subclass that overrides all of these can be used.
NS_SWIFT_UI_ACTOR
@interface UIPopoverBackgroundView : UIView <UIPopoverBackgroundViewMethods>
@property (nonatomic, readwrite) CGFloat arrowOffset;
@property (nonatomic, readwrite) UIPopoverArrowDirection arrowDirection;
@property (class, nonatomic, readonly) BOOL wantsDefaultContentAppearance;
@end
NS_ASSUME_NONNULL_END
#endif
