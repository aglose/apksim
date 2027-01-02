#ifndef APX_UITABBARCONTROLLER_H
#define APX_UITABBARCONTROLLER_H
#import <UIKit/UIViewController.h>
#import <UIKit/UIViewControllerTransitioning.h>
#import <UIKit/UITabBar.h>
#import <UIKit/UIContextMenuConfiguration.h>
#import <UIKit/UIDeferredMenuElement.h>
#import <UIKit/UIDragAndDrop.h>
#import <UIKit/UISwipeActionsConfiguration.h>
#import <UIKit/UITab.h>
#import <UIKit/UITabSidebarItem.h>
NS_ASSUME_NONNULL_BEGIN
@class UITabBarController, UITabBarControllerSidebar;
@protocol UIContentConfiguration;
typedef NS_ENUM(NSInteger, UITabBarControllerMode) {
  UITabBarControllerModeAutomatic, UITabBarControllerModeTabBar, UITabBarControllerModeTabSidebar,
} NS_SWIFT_NAME(UITabBarController.Mode);
// UNDOCUMENTED: the numbers of these.
typedef NS_ENUM(NSInteger, UITabBarMinimizeBehavior) {
  UITabBarMinimizeBehaviorAutomatic, UITabBarMinimizeBehaviorNever, UITabBarMinimizeBehaviorOnScrollDown, UITabBarMinimizeBehaviorOnScrollUp,
} NS_SWIFT_NAME(UITabBarController.MinimizeBehavior);
NS_SWIFT_UI_ACTOR
@interface UITabAccessory : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithContentView:(UIView *)contentView NS_DESIGNATED_INITIALIZER;
@property(nonatomic, strong, readonly) UIView *contentView;
@end
// ---- The sidebar that the tab bar of an iPad turns into (iOS 18) ----
typedef NS_ENUM(NSInteger, UITabBarControllerSidebarLayout) {
  UITabBarControllerSidebarLayoutAutomatic, UITabBarControllerSidebarLayoutOverlap, UITabBarControllerSidebarLayoutTile,
} NS_SWIFT_NAME(UITabBarControllerSidebar.Layout);
typedef NS_ENUM(NSInteger, UITabBarControllerSidebarPlacement) {
  UITabBarControllerSidebarPlacementAutomatic, UITabBarControllerSidebarPlacementTabBar, UITabBarControllerSidebarPlacementSidebar,
} NS_SWIFT_NAME(UITabBarControllerSidebar.Placement);
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UITabSidebarScrollTarget : NSObject
+ (instancetype)targetForHeader;
+ (instancetype)targetForFooter;
+ (instancetype)targetForTab:(UITab *)tab;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
typedef NS_ENUM(NSInteger, UITabBarControllerSidebarScrollTarget) {
  UITabBarControllerSidebarScrollTargetHeader, UITabBarControllerSidebarScrollTargetTab, UITabBarControllerSidebarScrollTargetFooter,
} NS_REFINED_FOR_SWIFT;
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UITabBarControllerSidebar.Animating)
@protocol UITabBarControllerSidebarAnimating <NSObject>
- (void)addAnimations:(void (^)(void))animations;
- (void)addCompletion:(void (^)(void))completion NS_SWIFT_DISABLE_ASYNC;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UITabBarControllerSidebar.Delegate)
@protocol UITabBarControllerSidebarDelegate <NSObject>
@optional
- (void)tabBarController:(UITabBarController *)tabBarController sidebarVisibilityWillChange:(UITabBarControllerSidebar *)sidebar
                animator:(id<UITabBarControllerSidebarAnimating>)animator;
- (void)tabBarController:(UITabBarController *)tabBarController sidebarAvailabilityDidChange:(UITabBarControllerSidebar *)sidebar;
- (UITabSidebarItem *)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
                        itemForRequest:(UITabSidebarItemRequest *)request;
- (void)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar updateItem:(UITabSidebarItem *)item;
- (void)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
   willBeginDisplayingTab:(UITab *)tab NS_SWIFT_NAME(tabBarController(_:sidebar:willBeginDisplaying:));
- (void)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
     didEndDisplayingTab:(UITab *)tab NS_SWIFT_NAME(tabBarController(_:sidebar:didEndDisplaying:));
- (nullable UISwipeActionsConfiguration *)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
                   leadingSwipeActionsConfigurationForTab:(UITab *)tab
    NS_SWIFT_NAME(tabBarController(_:sidebar:leadingSwipeActionsConfigurationFor:));
- (nullable UISwipeActionsConfiguration *)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
                  trailingSwipeActionsConfigurationForTab:(UITab *)tab
    NS_SWIFT_NAME(tabBarController(_:sidebar:trailingSwipeActionsConfigurationFor:));
- (nullable UIContextMenuConfiguration *)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
                          contextMenuConfigurationForTab:(UITab *)tab NS_SWIFT_NAME(tabBarController(_:sidebar:contextMenuConfigurationFor:));
- (NSArray<UIDragItem *> *)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
               itemsForBeginningDragSession:(id<UIDragSession>)dragSession tab:(UITab *)tab
    NS_SWIFT_NAME(tabBarController(_:sidebar:itemsForBeginning:tab:));
- (NSArray<UIDragItem *> *)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
                itemsForAddingToDragSession:(id<UIDragSession>)dragSession tab:(UITab *)tab
    NS_SWIFT_NAME(tabBarController(_:sidebar:itemsForAddingTo:tab:));
- (UIDropOperation)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar
                      sidebarAction:(UIAction *)sidebarAction group:(UITabGroup *)group
    operationForAcceptingItemsFromDropSession:(id<UIDropSession>)session
    NS_SWIFT_NAME(tabBarController(_:sidebar:sidebarAction:group:operationForAcceptingItemsFrom:));
- (void)tabBarController:(UITabBarController *)tabBarController sidebar:(UITabBarControllerSidebar *)sidebar sidebarAction:(UIAction *)sidebarAction
                   group:(UITabGroup *)group acceptItemsFromDropSession:(id<UIDropSession>)session
    NS_SWIFT_NAME(tabBarController(_:sidebar:sidebarAction:group:acceptItemsFrom:));
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UITabBarController.Sidebar)
@interface UITabBarControllerSidebar : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, weak, nullable) id<UITabBarControllerSidebarDelegate> delegate;
@property(nonatomic, assign, readonly) BOOL isAvailable;
@property(nonatomic, assign, getter=isHidden) BOOL hidden;
@property(nonatomic, assign) UITabBarControllerSidebarLayout preferredLayout;
@property(nonatomic, assign) UITabBarControllerSidebarPlacement preferredPlacement;
@property(nonatomic, strong, nullable) UIDeferredMenuElement *navigationOverflowItems;
@property(nonatomic, copy, nullable) id<UIContentConfiguration> headerContentConfiguration NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) id<UIContentConfiguration> footerContentConfiguration NS_REFINED_FOR_SWIFT;
@property(nonatomic, strong, nullable) UIView *bottomBarView;
- (void)reconfigureItemForTab:(UITab *)tab;
- (void)scrollToTarget:(UITabSidebarScrollTarget *)target animated:(BOOL)animated NS_REFINED_FOR_SWIFT;
- (void)scrollToTarget:(UITabBarControllerSidebarScrollTarget)target tab:(nullable UITab *)tab animated:(BOOL)animated NS_REFINED_FOR_SWIFT;
@end
NS_SWIFT_UI_ACTOR
@protocol UITabBarControllerDelegate <NSObject>
@optional
- (BOOL)tabBarController:(UITabBarController *)tabBarController shouldSelectTab:(__kindof UITab *)tab NS_SWIFT_NAME(tabBarController(_:shouldSelectTab:));
- (void)tabBarController:(UITabBarController *)tabBarController didSelectTab:(__kindof UITab *)selectedTab previousTab:(nullable __kindof UITab *)previousTab
    NS_SWIFT_NAME(tabBarController(_:didSelectTab:previousTab:));
- (NSArray<UIViewController *> *)tabBarController:(UITabBarController *)tabBarController displayedViewControllersForTab:(__kindof UITab *)tab
                          proposedViewControllers:(NSArray<UIViewController *> *)proposedViewControllers
    NS_SWIFT_NAME(tabBarController(_:displayedViewControllersFor:proposedViewControllers:));
- (void)tabBarControllerWillBeginEditing:(UITabBarController *)tabBarController;
- (void)tabBarControllerDidEndEditing:(UITabBarController *)tabBarController;
- (void)tabBarController:(UITabBarController *)tabBarController visibilityDidChangeForTabs:(NSArray<__kindof UITab *> *)tabs
    NS_SWIFT_NAME(tabBarController(_:visibilityDidChangeFor:));
- (void)tabBarController:(UITabBarController *)tabBarController displayOrderDidChangeForGroup:(UITabGroup *)group
    NS_SWIFT_NAME(tabBarController(_:displayOrderDidChangeFor:));
- (UIDropOperation)tabBarController:(UITabBarController *)tabBarController tab:(__kindof UITab *)tab
    operationForAcceptingItemsFromDropSession:(id<UIDropSession>)session
    NS_SWIFT_NAME(tabBarController(_:tab:operationForAcceptingItemsFrom:));
- (void)tabBarController:(UITabBarController *)tabBarController tab:(__kindof UITab *)tab acceptItemsFromDropSession:(id<UIDropSession>)session
    NS_SWIFT_NAME(tabBarController(_:tab:acceptItemsFrom:));
- (void)tabBarController:(UITabBarController *)tabBarController willBeginCustomizingViewControllers:(NSArray<__kindof UIViewController *> *)viewControllers;
- (void)tabBarController:(UITabBarController *)tabBarController willEndCustomizingViewControllers:(NSArray<__kindof UIViewController *> *)viewControllers changed:(BOOL)changed;
- (void)tabBarController:(UITabBarController *)tabBarController didEndCustomizingViewControllers:(NSArray<__kindof UIViewController *> *)viewControllers changed:(BOOL)changed;
- (UIInterfaceOrientation)tabBarControllerPreferredInterfaceOrientationForPresentation:(UITabBarController *)tabBarController;
- (nullable id<UIViewControllerInteractiveTransitioning>)tabBarController:(UITabBarController *)tabBarController
    interactionControllerForAnimationController:(id<UIViewControllerAnimatedTransitioning>)animationController;
- (BOOL)tabBarController:(UITabBarController *)tabBarController shouldSelectViewController:(UIViewController *)viewController;
- (void)tabBarController:(UITabBarController *)tabBarController didSelectViewController:(UIViewController *)viewController;
- (UIInterfaceOrientationMask)tabBarControllerSupportedInterfaceOrientations:(UITabBarController *)tabBarController;
- (nullable id<UIViewControllerAnimatedTransitioning>)tabBarController:(UITabBarController *)tabBarController
    animationControllerForTransitionFromViewController:(UIViewController *)fromVC
                                      toViewController:(UIViewController *)toVC;
@end
NS_SWIFT_UI_ACTOR
@interface UITabBarController : UIViewController <UITabBarDelegate, NSCoding>
@property(nonatomic, copy, nullable) NSArray<__kindof UIViewController *> *viewControllers;
- (void)setViewControllers:(NSArray<__kindof UIViewController *> *_Nullable)viewControllers animated:(BOOL)animated;
@property(nonatomic, assign, nullable) __kindof UIViewController *selectedViewController;
@property (nonatomic) NSUInteger selectedIndex;
@property (nonatomic, readonly) UINavigationController *moreNavigationController;
@property(nonatomic, copy, nullable) NSArray<__kindof UIViewController *> *customizableViewControllers;
@property (nonatomic, readonly) UITabBar *tabBar;
@property (nonatomic, weak, nullable) id<UITabBarControllerDelegate> delegate;
@property(nonatomic, strong, nullable) UITabAccessory *bottomAccessory;
- (void)setBottomAccessory:(nullable UITabAccessory *)bottomAccessory animated:(BOOL)animated;
@property(nonatomic, assign) UITabBarMinimizeBehavior tabBarMinimizeBehavior;
// ---- Tabs as objects (iOS 18) ----
- (instancetype)initWithTabs:(NSArray<UITab *> *)tabs;
@property(nonatomic, copy) NSArray<__kindof UITab *> *tabs;
- (void)setTabs:(NSArray<UITab *> *)tabs animated:(BOOL)animated;
- (void)performBatchUpdates:(void(NS_NOESCAPE ^)(void))updates;
@property(nonatomic, strong, nullable) __kindof UITab *selectedTab;
- (nullable __kindof UITab *)tabForIdentifier:(NSString *)identifier;
@property(nonatomic, assign) UITabBarControllerMode mode;
@property(nonatomic, strong, readonly) UITabBarControllerSidebar *sidebar;
@property(nonatomic, strong, readonly) UILayoutGuide *contentLayoutGuide;
@property(nonatomic, assign, getter=isTabBarHidden) BOOL tabBarHidden;
- (void)setTabBarHidden:(BOOL)hidden animated:(BOOL)animated;
@property(nonatomic, copy, nullable) NSArray<NSString *> *compactTabIdentifiers;
@property(nonatomic, copy, nullable) NSString *customizationIdentifier;
@property(nonatomic, copy, nullable) NSString *prominentTabIdentifier;
- (void)setProminentTabIdentifier:(nullable NSString *)identifier animated:(BOOL)animated;
@end
NS_ASSUME_NONNULL_END
#endif
