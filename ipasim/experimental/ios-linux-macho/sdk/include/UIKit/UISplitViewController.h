#ifndef APX_UISPLITVIEWCONTROLLER_H
#define APX_UISPLITVIEWCONTROLLER_H
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UISplitViewController;
typedef NS_ENUM(NSInteger, UISplitViewControllerDisplayMode) {
  UISplitViewControllerDisplayModeAutomatic, UISplitViewControllerDisplayModeSecondaryOnly,
  UISplitViewControllerDisplayModeOneBesideSecondary, UISplitViewControllerDisplayModeOneOverSecondary,
  UISplitViewControllerDisplayModeTwoBesideSecondary, UISplitViewControllerDisplayModeTwoOverSecondary,
  UISplitViewControllerDisplayModeTwoDisplaceSecondary,
  UISplitViewControllerDisplayModePrimaryHidden = UISplitViewControllerDisplayModeSecondaryOnly,
  UISplitViewControllerDisplayModeAllVisible = UISplitViewControllerDisplayModeOneBesideSecondary,
  UISplitViewControllerDisplayModePrimaryOverlay = UISplitViewControllerDisplayModeOneOverSecondary,
} NS_SWIFT_NAME(UISplitViewController.DisplayMode);
typedef NS_ENUM(NSInteger, UISplitViewControllerStyle) {
  UISplitViewControllerStyleUnspecified, UISplitViewControllerStyleDoubleColumn, UISplitViewControllerStyleTripleColumn,
} NS_SWIFT_NAME(UISplitViewController.Style);
typedef NS_ENUM(NSInteger, UISplitViewControllerColumn) {
  UISplitViewControllerColumnPrimary, UISplitViewControllerColumnSupplementary, UISplitViewControllerColumnSecondary,
  UISplitViewControllerColumnCompact,
} NS_SWIFT_NAME(UISplitViewController.Column);
typedef NS_ENUM(NSInteger, UISplitViewControllerSplitBehavior) {
  UISplitViewControllerSplitBehaviorAutomatic, UISplitViewControllerSplitBehaviorTile,
  UISplitViewControllerSplitBehaviorOverlay, UISplitViewControllerSplitBehaviorDisplace,
} NS_SWIFT_NAME(UISplitViewController.SplitBehavior);
typedef NS_ENUM(NSInteger, UISplitViewControllerPrimaryEdge) {
  UISplitViewControllerPrimaryEdgeLeading, UISplitViewControllerPrimaryEdgeTrailing,
} NS_SWIFT_NAME(UISplitViewController.PrimaryEdge);
typedef NS_ENUM(NSInteger, UISplitViewControllerBackgroundStyle) {
  UISplitViewControllerBackgroundStyleNone, UISplitViewControllerBackgroundStyleSidebar,
} NS_SWIFT_NAME(UISplitViewController.BackgroundStyle);
typedef NS_ENUM(NSInteger, UISplitViewControllerDisplayModeButtonVisibility) {
  UISplitViewControllerDisplayModeButtonVisibilityAutomatic, UISplitViewControllerDisplayModeButtonVisibilityNever,
  UISplitViewControllerDisplayModeButtonVisibilityAlways,
};
UIKIT_EXTERN const CGFloat UISplitViewControllerAutomaticDimension NS_SWIFT_NAME(UISplitViewController.automaticDimension);
NS_SWIFT_UI_ACTOR
@protocol UISplitViewControllerDelegate
@optional
- (void)splitViewController:(UISplitViewController *)svc
    willChangeToDisplayMode:(UISplitViewControllerDisplayMode)displayMode;
- (nullable UIViewController *)primaryViewControllerForExpandingSplitViewController:(UISplitViewController *)splitViewController;
- (nullable UIViewController *)splitViewController:(UISplitViewController *)splitViewController
    separateSecondaryViewControllerFromPrimaryViewController:(UIViewController *)primaryViewController;
- (UISplitViewControllerDisplayMode)splitViewController:(UISplitViewController *)svc
           displayModeForExpandingToProposedDisplayMode:(UISplitViewControllerDisplayMode)proposedDisplayMode;
- (void)splitViewControllerDidCollapse:(UISplitViewController *)svc;
- (void)splitViewControllerDidExpand:(UISplitViewController *)svc;
- (void)splitViewController:(UISplitViewController *)svc willShowColumn:(UISplitViewControllerColumn)column;
- (void)splitViewController:(UISplitViewController *)svc willHideColumn:(UISplitViewControllerColumn)column;
- (BOOL)splitViewController:(UISplitViewController *)splitViewController showViewController:(UIViewController *)vc
                     sender:(nullable id)sender;
- (BOOL)splitViewController:(UISplitViewController *)splitViewController showDetailViewController:(UIViewController *)vc
                     sender:(nullable id)sender;
- (nullable UIViewController *)primaryViewControllerForCollapsingSplitViewController:(UISplitViewController *)splitViewController;
- (BOOL)splitViewController:(UISplitViewController *)splitViewController
    collapseSecondaryViewController:(UIViewController *)secondaryViewController
          ontoPrimaryViewController:(UIViewController *)primaryViewController;
- (UISplitViewControllerColumn)splitViewController:(UISplitViewController *)svc
    topColumnForCollapsingToProposedTopColumn:(UISplitViewControllerColumn)proposedTopColumn;
@end
NS_SWIFT_UI_ACTOR
@interface UISplitViewController : UIViewController
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithStyle:(UISplitViewControllerStyle)style NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) UISplitViewControllerStyle style;
@property (nonatomic, weak, nullable) id<UISplitViewControllerDelegate> delegate;
@property (nonatomic, copy) NSArray<__kindof UIViewController *> *viewControllers;
@property (nonatomic) BOOL showsSecondaryOnlyButton;
@property (nonatomic) BOOL presentsWithGesture;
@property (nonatomic, readonly, getter=isCollapsed) BOOL collapsed;
@property (nonatomic) UISplitViewControllerDisplayMode preferredDisplayMode;
@property (nonatomic, readonly) UISplitViewControllerDisplayMode displayMode;
@property (nonatomic) UISplitViewControllerSplitBehavior preferredSplitBehavior;
@property (nonatomic, readonly) UISplitViewControllerSplitBehavior splitBehavior;
@property (nonatomic) UISplitViewControllerPrimaryEdge primaryEdge;
@property (nonatomic) UISplitViewControllerBackgroundStyle primaryBackgroundStyle;
@property (nonatomic) UISplitViewControllerDisplayModeButtonVisibility displayModeButtonVisibility;
@property (nonatomic, readonly) CGFloat primaryColumnWidth;
@property (nonatomic, readonly) CGFloat supplementaryColumnWidth;
@property (nonatomic) CGFloat preferredSupplementaryColumnWidth;
@property (nonatomic) CGFloat preferredSupplementaryColumnWidthFraction;
@property (nonatomic) CGFloat minimumSupplementaryColumnWidth;
@property (nonatomic) CGFloat maximumSupplementaryColumnWidth;
@property (nonatomic, readonly) UIBarButtonItem *displayModeButtonItem;
@property (nonatomic) CGFloat preferredPrimaryColumnWidthFraction;
@property (nonatomic) CGFloat minimumPrimaryColumnWidth;
@property (nonatomic) CGFloat maximumPrimaryColumnWidth;
@property (nonatomic) CGFloat preferredPrimaryColumnWidth;
- (void)setViewController:(nullable UIViewController *)vc forColumn:(UISplitViewControllerColumn)column;
- (nullable __kindof UIViewController *)viewControllerForColumn:(UISplitViewControllerColumn)column;
- (void)showColumn:(UISplitViewControllerColumn)column;
- (void)hideColumn:(UISplitViewControllerColumn)column;
@end
NS_ASSUME_NONNULL_END
#endif
