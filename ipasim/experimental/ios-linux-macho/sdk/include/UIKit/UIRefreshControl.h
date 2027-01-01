#ifndef APX_UIREFRESHCONTROL_H
#define APX_UIREFRESHCONTROL_H
#import <UIKit/UIControl.h>
#import <UIKit/UIScrollView.h>
#import <UIKit/UIColor.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIRefreshControl : UIControl
- (instancetype)init;
- (instancetype)initWithFrame:(CGRect)frame primaryAction:(nullable UIAction *)primaryAction;
@property (nonatomic, readonly, getter=isRefreshing) BOOL refreshing;
@property(nonatomic, strong, null_resettable) UIColor *tintColor;
@property(nonatomic, strong, nullable) NSAttributedString *attributedTitle;
- (void)beginRefreshing;
- (void)endRefreshing;
@end
NS_ASSUME_NONNULL_END
#endif
