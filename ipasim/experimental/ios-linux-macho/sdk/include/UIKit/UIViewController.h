#ifndef APX_UIVIEWCONTROLLER_H
#define APX_UIVIEWCONTROLLER_H
#import <UIKit/UIResponder.h>
#import <UIKit/UIApplication.h>
#import <UIKit/UITraitCollection.h>
#import <UIKit/UIView.h>
#import <UIKit/UILayoutGuide.h>
#import <UIKit/UIAppearance.h>
NS_ASSUME_NONNULL_BEGIN
@class UINavigationItem, UIBarButtonItem, UITabBarItem, UISearchController, UISearchDisplayController, UIStoryboard, UIStoryboardSegue, UINavigationController,
    UITabBarController, UISplitViewController, UIPresentationController, UIPopoverPresentationController,
    UISheetPresentationController, UIScrollView, NSExtensionContext;
@protocol UIViewControllerTransitionCoordinator, UIViewControllerTransitioningDelegate;
typedef NS_ENUM(NSInteger, UIModalTransitionStyle) {
  UIModalTransitionStyleCoverVertical = 0, UIModalTransitionStyleFlipHorizontal, UIModalTransitionStyleCrossDissolve,
  UIModalTransitionStylePartialCurl,
};
typedef NS_ENUM(NSInteger, UIModalPresentationStyle) {
  UIModalPresentationFullScreen = 0, UIModalPresentationPageSheet, UIModalPresentationFormSheet,
  UIModalPresentationCurrentContext, UIModalPresentationCustom, UIModalPresentationOverFullScreen,
  UIModalPresentationOverCurrentContext, UIModalPresentationPopover, UIModalPresentationNone = -1,
  UIModalPresentationAutomatic = -2,
};
typedef NS_ENUM(NSInteger, UINavigationItemBackButtonBehavior) { UINavigationItemBackButtonBehaviorNone };
NS_SWIFT_UI_ACTOR
@protocol UIContentContainer <NSObject>
@property (nonatomic, readonly) CGSize preferredContentSize;
- (void)preferredContentSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container;
- (CGSize)sizeForChildContentContainer:(id<UIContentContainer>)container withParentContainerSize:(CGSize)parentSize;
- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
- (void)willTransitionToTraitCollection:(UITraitCollection *)newCollection
              withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
@end
UIKIT_EXTERN NSNotificationName const UIViewControllerShowDetailTargetDidChangeNotification
    NS_SWIFT_NAME(UIViewController.showDetailTargetDidChangeNotification);
NS_SWIFT_UI_ACTOR
@interface UIViewController : UIResponder <NSCoding, UIAppearanceContainer, UITraitEnvironment, UIContentContainer>
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property(nonatomic, strong, null_resettable) UIView *view;
- (void)loadView;
- (void)loadViewIfNeeded;
@property(nonatomic, readonly, strong, nullable) UIView *viewIfLoaded;
- (void)viewDidLoad;
@property (nonatomic, readonly, getter=isViewLoaded) BOOL viewLoaded;
@property(nonatomic, readonly, copy, nullable) NSString *nibName;
@property(nonatomic, readonly, strong, nullable) NSBundle *nibBundle;
@property(nonatomic, readonly, strong, nullable) UIStoryboard *storyboard;
- (void)performSegueWithIdentifier:(NSString *)identifier sender:(nullable id)sender;
- (BOOL)shouldPerformSegueWithIdentifier:(NSString *)identifier sender:(nullable id)sender;
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(nullable id)sender;
- (void)viewWillAppear:(BOOL)animated;
- (void)viewIsAppearing:(BOOL)animated;
- (void)viewDidAppear:(BOOL)animated;
- (void)viewWillDisappear:(BOOL)animated;
- (void)viewDidDisappear:(BOOL)animated;
- (void)viewWillLayoutSubviews;
- (void)viewDidLayoutSubviews;
- (void)updateViewConstraints;
@property(nonatomic, copy, nullable) NSString *title;
- (void)didReceiveMemoryWarning;
// iOS 6 and later never call these two.
- (void)viewWillUnload;
- (void)viewDidUnload;
@property (nonatomic) CGSize contentSizeForViewInPopover;
@property (nonatomic) BOOL wantsFullScreenLayout;
@property(nonatomic, weak, readonly, nullable) UIViewController *parentViewController NS_SWIFT_NAME(parent);
@property(nonatomic, readonly, nullable) UIViewController *presentedViewController;
@property(nonatomic, readonly, nullable) UIViewController *presentingViewController;
@property (nonatomic) BOOL definesPresentationContext;
@property (nonatomic) BOOL providesPresentationContextTransitionStyle;
@property (nonatomic) BOOL restoresFocusAfterTransition;
@property (nonatomic, readonly, getter=isBeingPresented) BOOL beingPresented;
@property (nonatomic, readonly, getter=isBeingDismissed) BOOL beingDismissed;
@property (nonatomic, readonly, getter=isMovingToParentViewController) BOOL movingToParentViewController;
@property (nonatomic, readonly, getter=isMovingFromParentViewController) BOOL movingFromParentViewController;
- (void)presentViewController:(UIViewController *)viewControllerToPresent animated:(BOOL)flag completion:(void (^_Nullable)(void))completion
    NS_SWIFT_DISABLE_ASYNC;
- (void)dismissViewControllerAnimated:(BOOL)flag completion:(void (^_Nullable)(void))completion NS_SWIFT_DISABLE_ASYNC;
@property (nonatomic) UIModalTransitionStyle modalTransitionStyle;
@property (nonatomic) UIModalPresentationStyle modalPresentationStyle;
@property (nonatomic) BOOL modalPresentationCapturesStatusBarAppearance;
@property (nonatomic) BOOL disablesAutomaticKeyboardDismissal;
@property (nonatomic, getter=isModalInPresentation) BOOL modalInPresentation;
@property (nonatomic) UIRectEdge edgesForExtendedLayout;
@property (nonatomic) BOOL extendedLayoutIncludesOpaqueBars;
@property (nonatomic) BOOL automaticallyAdjustsScrollViewInsets;
- (void)setContentScrollView:(nullable UIScrollView *)scrollView forEdge:(NSDirectionalRectEdge)edge;
- (nullable UIScrollView *)contentScrollViewForEdge:(NSDirectionalRectEdge)edge;
@property (nonatomic) CGSize preferredContentSize;
@property (nonatomic, readonly) UIStatusBarStyle preferredStatusBarStyle;
@property (nonatomic, readonly) BOOL prefersStatusBarHidden;
@property (nonatomic, readonly) UIStatusBarAnimation preferredStatusBarUpdateAnimation;
- (void)setNeedsStatusBarAppearanceUpdate;
- (nullable UIViewController *)targetViewControllerForAction:(SEL)action sender:(nullable id)sender;
- (void)showViewController:(UIViewController *)vc sender:(nullable id)sender;
- (void)showDetailViewController:(UIViewController *)vc sender:(nullable id)sender;
@property (nonatomic) UIUserInterfaceStyle overrideUserInterfaceStyle;
@property (nonatomic, readonly) UIUserInterfaceStyle preferredUserInterfaceStyle;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
@property (nullable, nonatomic, readonly, strong) NSExtensionContext *extensionContext;  // its own, or a parent's
@end
@interface UIViewController (UITraitChangeObservable) <UITraitChangeObservable>
@property(nonatomic, readonly) id<UITraitOverrides> traitOverrides NS_REFINED_FOR_SWIFT;
- (void)updateTraitsIfNeeded;
@end
@interface UIViewController (UIViewControllerRotation)
+ (void)attemptRotationToDeviceOrientation;
- (void)setNeedsUpdateOfSupportedInterfaceOrientations;
// While the controller that decides about the orientation wants it, the interface stays as it is when the device turns.
@property (nonatomic, readonly) BOOL prefersInterfaceOrientationLocked;
@property (nullable, nonatomic, readonly) UIViewController *childViewControllerForInterfaceOrientationLock NS_SWIFT_NAME(childForInterfaceOrientationLock);
- (void)setNeedsUpdateOfPrefersInterfaceOrientationLocked;
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation;
@property (nonatomic, readonly) BOOL shouldAutorotate;
@property (nonatomic, readonly) UIInterfaceOrientationMask supportedInterfaceOrientations;
@property (nonatomic, readonly) UIInterfaceOrientation preferredInterfaceOrientationForPresentation;
@property (nonatomic, readonly) UIInterfaceOrientation interfaceOrientation;
// Deprecated, and called by viewWillTransitionToSize:withTransitionCoordinator: when the device turns.
- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)to duration:(NSTimeInterval)duration;
- (void)willAnimateRotationToInterfaceOrientation:(UIInterfaceOrientation)to duration:(NSTimeInterval)duration;
- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)from;
- (nullable UIView *)rotatingHeaderView;
- (nullable UIView *)rotatingFooterView;
@end
@interface UIViewController (UIViewControllerEditing)
@property (nonatomic, getter=isEditing) BOOL editing;
- (void)setEditing:(BOOL)editing animated:(BOOL)animated;
@property (nonatomic, readonly) UIBarButtonItem *editButtonItem;
@end
UIKIT_EXTERN NSExceptionName const UIViewControllerHierarchyInconsistencyException;
@interface UIViewController (UIContainerViewControllerProtectedMethods)
@property (nonatomic, readonly) NSArray<__kindof UIViewController *> *childViewControllers NS_SWIFT_NAME(children);
- (void)addChildViewController:(UIViewController *)childController NS_SWIFT_NAME(addChild(_:));
- (void)removeFromParentViewController NS_SWIFT_NAME(removeFromParent());
- (void)transitionFromViewController:(UIViewController *)fromViewController toViewController:(UIViewController *)toViewController
                            duration:(NSTimeInterval)duration options:(UIViewAnimationOptions)options
                          animations:(void (^_Nullable)(void))animations completion:(void (^_Nullable)(BOOL finished))completion
    NS_SWIFT_DISABLE_ASYNC;
- (void)beginAppearanceTransition:(BOOL)isAppearing animated:(BOOL)animated;
- (void)endAppearanceTransition;
@property(nonatomic, readonly, strong, nullable) UIViewController *childViewControllerForStatusBarStyle
    NS_SWIFT_NAME(childForStatusBarStyle);
@property(nonatomic, readonly, strong, nullable) UIViewController *childViewControllerForStatusBarHidden
    NS_SWIFT_NAME(childForStatusBarHidden);
@property(nonatomic, readonly, strong, nullable) UIViewController *childViewControllerForHomeIndicatorAutoHidden
    NS_SWIFT_NAME(childForHomeIndicatorAutoHidden);
- (void)setOverrideTraitCollection:(nullable UITraitCollection *)collection forChildViewController:(UIViewController *)childViewController NS_SWIFT_NAME(setOverrideTraitCollection(_:forChild:));
- (nullable UITraitCollection *)overrideTraitCollectionForChildViewController:(UIViewController *)childViewController
    NS_SWIFT_NAME(overrideTraitCollection(forChild:));
@property (nonatomic, readonly) BOOL prefersHomeIndicatorAutoHidden;
- (void)setNeedsUpdateOfHomeIndicatorAutoHidden;
@property (nonatomic, readonly) UIRectEdge preferredScreenEdgesDeferringSystemGestures;
- (void)setNeedsUpdateOfScreenEdgesDeferringSystemGestures;
@property (nonatomic, readonly) BOOL prefersPointerLocked;
@property (nonatomic, readonly, nullable) UIViewController *childViewControllerForPointerLock;
- (void)setNeedsUpdateOfPrefersPointerLocked;
@end
@interface UIViewController (UIContainerViewControllerCallbacks)
@property (nonatomic, readonly) BOOL shouldAutomaticallyForwardAppearanceMethods;
- (void)willMoveToParentViewController:(nullable UIViewController *)parent NS_SWIFT_NAME(willMove(toParent:));
- (void)didMoveToParentViewController:(nullable UIViewController *)parent NS_SWIFT_NAME(didMove(toParent:));
@end
@interface UIViewController (UILayoutSupport)
@property (nonatomic, readonly, strong) id<UILayoutSupport> topLayoutGuide;
@property (nonatomic, readonly, strong) id<UILayoutSupport> bottomLayoutGuide;
@property (nonatomic) UIEdgeInsets additionalSafeAreaInsets;
@property (nonatomic, readonly) NSDirectionalEdgeInsets systemMinimumLayoutMargins;
@property (nonatomic) BOOL viewRespectsSystemMinimumLayoutMargins;
- (void)viewLayoutMarginsDidChange;
- (void)viewSafeAreaInsetsDidChange;
@end
@interface UIViewController (UIViewControllerTransitioning)
@property(nonatomic, weak, nullable) id<UIViewControllerTransitioningDelegate> transitioningDelegate;
@property(nonatomic, readonly, nullable) id<UIViewControllerTransitionCoordinator> transitionCoordinator;
@property(nonatomic, readonly, nullable) UIPresentationController *presentationController;
@property(nonatomic, readonly, nullable) UIPresentationController *activePresentationController;
@property(nonatomic, readonly, nullable) UIPopoverPresentationController *popoverPresentationController;
@property(nonatomic, readonly, nullable) UISheetPresentationController *sheetPresentationController;
@end
@interface UIViewController (UINavigationControllerItem)
@property (nonatomic, readonly, strong) UINavigationItem *navigationItem;
@property (nonatomic) BOOL hidesBottomBarWhenPushed;
@property(nonatomic, readonly, strong, nullable) UINavigationController *navigationController;
@property(nonatomic, strong, nullable) NSArray<__kindof UIBarButtonItem *> *toolbarItems;
- (void)setToolbarItems:(NSArray<UIBarButtonItem *> *_Nullable)toolbarItems animated:(BOOL)animated;
@end
@interface UIViewController (UITabBarControllerItem)
@property(nonatomic, strong, null_resettable) UITabBarItem *tabBarItem;
@property(nonatomic, readonly, strong, nullable) UITabBarController *tabBarController;
@end
@interface UIViewController (UISplitViewController)
@property(nonatomic, readonly, strong, nullable) UISplitViewController *splitViewController;
@end
@interface UIViewController (UISearchDisplayControllerSupport)
@property(nonatomic, readonly, strong, nullable) UISearchDisplayController *searchDisplayController;
@end
// From before iOS 5; only apps with an old deployment target still use them.
@interface UIViewController (UIModalViewControllers)
@property(nonatomic, readonly, nullable) UIViewController *modalViewController;
- (void)presentModalViewController:(UIViewController *)modalViewController animated:(BOOL)animated;
- (void)dismissModalViewControllerAnimated:(BOOL)animated;
@end
NS_ASSUME_NONNULL_END
#endif
