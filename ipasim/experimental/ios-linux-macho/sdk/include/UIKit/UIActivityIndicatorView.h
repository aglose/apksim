#ifndef APX_UIACTIVITYINDICATORVIEW_H
#define APX_UIACTIVITYINDICATORVIEW_H
#import <UIKit/UIView.h>
#import <UIKit/UIColor.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIActivityIndicatorViewStyle) {
  UIActivityIndicatorViewStyleMedium = 100, UIActivityIndicatorViewStyleLarge = 101,
  UIActivityIndicatorViewStyleWhiteLarge = 0, UIActivityIndicatorViewStyleWhite = 1, UIActivityIndicatorViewStyleGray = 2,
} NS_SWIFT_NAME(UIActivityIndicatorView.Style);
NS_SWIFT_UI_ACTOR
@interface UIActivityIndicatorView : UIView <NSCoding>
- (instancetype)initWithActivityIndicatorStyle:(UIActivityIndicatorViewStyle)style NS_SWIFT_NAME(init(style:));
@property (nonatomic) UIActivityIndicatorViewStyle activityIndicatorViewStyle NS_SWIFT_NAME(style);
@property (nonatomic) BOOL hidesWhenStopped;
@property(nonatomic, strong, null_resettable) UIColor *color;
- (void)startAnimating;
- (void)stopAnimating;
@property (nonatomic, readonly, getter=isAnimating) BOOL animating;
@end
NS_ASSUME_NONNULL_END
#endif
