#ifndef APX_UINAVIGATIONCONTROLLER_H
#define APX_UINAVIGATIONCONTROLLER_H
#import <UIKit/UIViewController.h>
#import <UIKit/UIViewControllerTransitioning.h>
#import <UIKit/UINavigationBar.h>
#import <UIKit/UIToolbar.h>
#import <UIKit/UIGestureRecognizer.h>
#import <UIKit/UIPanGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
@class UINavigationController, UITapGestureRecognizer;
typedef NS_ENUM(NSInteger, UINavigationControllerOperation) {
  UINavigationControllerOperationNone, UINavigationControllerOperationPush, UINavigationControllerOperationPop,
} NS_SWIFT_NAME(UINavigationController.Operation);
UIKIT_EXTERN const CGFloat UINavigationControllerHideShowBarDuration NS_SWIFT_NAME(UINavigationController.hideShowBarDuration);
NS_SWIFT_UI_ACTOR
@protocol UINavigationControllerDelegate <NSObject>
@optional
- (void)navigationController:(UINavigationController *)navigationController
      willShowViewController:(UIViewController *)viewController animated:(BOOL)animated;
- (void)navigationController:(UINavigationController *)navigationController
       didShowViewController:(UIViewController *)viewController animated:(BOOL)animated;
- (UIInterfaceOrientationMask)navigationControllerSupportedInterfaceOrientations:(UINavigationController *)navigationController;
- (nullable id<UIViewControllerInteractiveTransitioning>)navigationController:(UINavigationController *)navigationController
    interactionControllerForAnimationController:(id<UIViewControllerAnimatedTransitioning>)animationController;
- (nullable id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)navigationController
    animationControllerForOperation:(UINavigationControllerOperation)operation
                 fromViewController:(UIViewController *)fromVC toViewController:(UIViewController *)toVC;
@end
NS_SWIFT_UI_ACTOR
@interface UINavigationController : UIViewController <UINavigationBarDelegate>
- (instancetype)initWithNavigationBarClass:(nullable Class)navigationBarClass toolbarClass:(nullable Class)toolbarClass
    NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithRootViewController:(UIViewController *)rootViewController NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)aDecoder NS_DESIGNATED_INITIALIZER;
- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated;
- (nullable UIViewController *)popViewControllerAnimated:(BOOL)animated;
- (NSArray<__kindof UIViewController *> *_Nullable)popToViewController:(UIViewController *)viewController animated:(BOOL)animated;
- (NSArray<__kindof UIViewController *> *_Nullable)popToRootViewControllerAnimated:(BOOL)animated;
@property(nonatomic, readonly, strong, nullable) UIViewController *topViewController;
@property(nonatomic, readonly, strong, nullable) UIViewController *visibleViewController;
@property (nonatomic, copy) NSArray<__kindof UIViewController *> *viewControllers;
- (void)setViewControllers:(NSArray<UIViewController *> *)viewControllers animated:(BOOL)animated;
@property (nonatomic, getter=isNavigationBarHidden) BOOL navigationBarHidden;
- (void)setNavigationBarHidden:(BOOL)hidden animated:(BOOL)animated;
@property (nonatomic, readonly) UINavigationBar *navigationBar;
@property (nonatomic, getter=isToolbarHidden) BOOL toolbarHidden;
- (void)setToolbarHidden:(BOOL)hidden animated:(BOOL)animated;
@property(nonatomic, readonly, null_resettable) UIToolbar *toolbar;
@property (nonatomic, weak, nullable) id<UINavigationControllerDelegate> delegate;
@property(nonatomic, readonly, nullable) UIGestureRecognizer *interactivePopGestureRecognizer;
@property (nonatomic, readwrite) BOOL hidesBarsWhenKeyboardAppears;
@property (nonatomic, readwrite) BOOL hidesBarsOnSwipe;
@property (nonatomic, readwrite) BOOL hidesBarsWhenVerticallyCompact;
@property (nonatomic, readwrite) BOOL hidesBarsOnTap;
@property (nonatomic, readonly, strong) UIPanGestureRecognizer *barHideOnSwipeGestureRecognizer;
@property (nonatomic, readonly) UITapGestureRecognizer *barHideOnTapGestureRecognizer;
@end
NS_ASSUME_NONNULL_END
#endif
