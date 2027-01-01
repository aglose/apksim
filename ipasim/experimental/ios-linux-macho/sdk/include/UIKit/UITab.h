#ifndef APX_UITAB_H
#define APX_UITAB_H
#import <UIKit/UIKitDefines.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIAction, UIImage, UINavigationController, UITab, UITabBarController, UITabGroup;
// UNDOCUMENTED: the numbers.
typedef NS_ENUM(NSInteger, UITabPlacement) {
  UITabPlacementAutomatic, UITabPlacementDefault, UITabPlacementOptional, UITabPlacementMovable, UITabPlacementPinned, UITabPlacementFixed, UITabPlacementSidebarOnly,
} NS_SWIFT_NAME(UITab.Placement);
NS_SWIFT_UI_ACTOR
@interface UITab : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithTitle:(NSString *)title image:(nullable UIImage *)image identifier:(NSString *)identifier
       viewControllerProvider:(UIViewController *(^_Nullable)(__kindof UITab *tab))viewControllerProvider;
@property(nonatomic, strong, readonly) NSString *identifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy, nullable) NSString *subtitle;
@property(nonatomic, strong, nullable) UIImage *image;
@property(nonatomic, strong, nullable) UIImage *selectedImage;
@property(nonatomic, copy, nullable) NSString *badgeValue;
@property(nonatomic, strong, nullable) id userInfo;
@property(nonatomic, assign, getter=isEnabled) BOOL enabled;
@property(nonatomic, assign, getter=isHidden) BOOL hidden;
@property(nonatomic, assign, getter=isHiddenByDefault) BOOL hiddenByDefault;
@property(nonatomic, assign) BOOL allowsHiding;
@property(nonatomic, assign) UITabPlacement preferredPlacement;
@property(nonatomic, assign, readonly) BOOL hasVisiblePlacement;
@property(nonatomic, strong, readonly, nullable) __kindof UIViewController *viewController;
@property(nonatomic, weak, readonly, nullable) UITabBarController *tabBarController;
@property(nonatomic, weak, readonly, nullable) UITabGroup *parent;
@property(nonatomic, strong, readonly, nullable) UITabGroup *managingTabGroup;
@end

typedef NS_ENUM(NSUInteger, UITabGroupSidebarAppearance) {
  UITabGroupSidebarAppearanceAutomatic, UITabGroupSidebarAppearanceInline, UITabGroupSidebarAppearanceRootSection,
} NS_SWIFT_NAME(UITabGroup.SidebarAppearance);
NS_SWIFT_UI_ACTOR
@interface UITabGroup : UITab
- (instancetype)initWithTitle:(NSString *)title image:(nullable UIImage *)image identifier:(NSString *)identifier
       viewControllerProvider:(UIViewController *(^_Nullable)(__kindof UITab *tab))viewControllerProvider NS_UNAVAILABLE;
- (instancetype)initWithTitle:(NSString *)title image:(nullable UIImage *)image identifier:(NSString *)identifier children:(NSArray<UITab *> *)children
       viewControllerProvider:(UIViewController *(^_Nullable)(__kindof UITab *tab))viewControllerProvider;
@property(nonatomic, copy) NSArray<__kindof UITab *> *children;
@property(nonatomic, strong, nullable) __kindof UITab *selectedChild;
@property(nonatomic, copy, nullable) NSString *defaultChildIdentifier;
@property(nonatomic, strong, nullable) UINavigationController *managingNavigationController;
@property(nonatomic, assign) UITabGroupSidebarAppearance sidebarAppearance;
@property(nonatomic, copy) NSArray<UIAction *> *sidebarActions;
@property(nonatomic, assign) BOOL allowsReordering;
@property(nonatomic, copy) NSArray<NSString *> *displayOrderIdentifiers;
@property(nonatomic, strong, readonly) NSArray<__kindof UITab *> *displayOrder;
@property(nonatomic, assign, getter=isCollapsedByDefault) BOOL collapsedByDefault;
@property(nonatomic, assign) BOOL isSidebarDestination;
- (nullable __kindof UITab *)tabForIdentifier:(NSString *)identifier;
@end

NS_SWIFT_UI_ACTOR
@interface UISearchTab : UITab
- (instancetype)initWithTitle:(NSString *)title image:(nullable UIImage *)image identifier:(NSString *)identifier
       viewControllerProvider:(UIViewController *(^_Nullable)(__kindof UITab *tab))viewControllerProvider;
- (instancetype)initWithViewControllerProvider:(UIViewController *(^_Nullable)(__kindof UITab *tab))viewControllerProvider;
@property(class, nonatomic, copy, readonly) NSString *identifier;
@property(nonatomic, assign) BOOL automaticallyActivatesSearch;
@end

@interface UIViewController (UITab)
@property(nonatomic, weak, readonly, nullable) __kindof UITab *tab;
@end
NS_ASSUME_NONNULL_END
#endif
