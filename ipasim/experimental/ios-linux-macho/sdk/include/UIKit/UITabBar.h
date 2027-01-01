#ifndef APX_UITABBAR_H
#define APX_UITABBAR_H
#import <UIKit/UIBarAppearance.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UITabBar;
typedef NS_ENUM(NSInteger, UITabBarItemPositioning) {
  UITabBarItemPositioningAutomatic, UITabBarItemPositioningFill, UITabBarItemPositioningCentered,
} NS_SWIFT_NAME(UITabBar.ItemPositioning);
NS_SWIFT_UI_ACTOR
@protocol UITabBarDelegate <NSObject>
@optional
- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item;
- (void)tabBar:(UITabBar *)tabBar willBeginCustomizingItems:(NSArray<UITabBarItem *> *)items NS_SWIFT_NAME(tabBar(_:willBeginCustomizing:));
- (void)tabBar:(UITabBar *)tabBar didBeginCustomizingItems:(NSArray<UITabBarItem *> *)items NS_SWIFT_NAME(tabBar(_:didBeginCustomizing:));
- (void)tabBar:(UITabBar *)tabBar willEndCustomizingItems:(NSArray<UITabBarItem *> *)items changed:(BOOL)changed
    NS_SWIFT_NAME(tabBar(_:willEndCustomizing:changed:));
- (void)tabBar:(UITabBar *)tabBar didEndCustomizingItems:(NSArray<UITabBarItem *> *)items changed:(BOOL)changed
    NS_SWIFT_NAME(tabBar(_:didEndCustomizing:changed:));
@end
NS_SWIFT_UI_ACTOR
@interface UITabBar : UIView
@property (nonatomic, weak, nullable) id<UITabBarDelegate> delegate;
@property(nonatomic, copy, nullable) NSArray<UITabBarItem *> *items;
@property (nonatomic, weak, nullable) UITabBarItem *selectedItem;
- (void)setItems:(NSArray<UITabBarItem *> *_Nullable)items animated:(BOOL)animated;
- (void)beginCustomizingItems:(NSArray<UITabBarItem *> *)items;
- (BOOL)endCustomizingAnimated:(BOOL)animated;
@property(nonatomic, readonly, getter=isCustomizing) BOOL customizing;
@property(nonatomic, strong, null_resettable) UIColor *tintColor;
@property(nonatomic, strong, nullable) UIColor *barTintColor;
@property(nonatomic, strong, nullable) UIColor *unselectedItemTintColor;
@property(nonatomic, strong, nullable) UIColor *selectedImageTintColor;
@property(nonatomic, strong, nullable) UIImage *backgroundImage;
@property(nonatomic, strong, nullable) UIImage *selectionIndicatorImage;
@property(nonatomic, strong, nullable) UIImage *shadowImage;
@property (nonatomic) UITabBarItemPositioning itemPositioning;
@property (nonatomic) CGFloat itemWidth;
@property (nonatomic) CGFloat itemSpacing;
@property (nonatomic) UIBarStyle barStyle;
@property (nonatomic, getter=isTranslucent) BOOL translucent;
@property (nonatomic, copy) UITabBarAppearance *standardAppearance;
@property(nonatomic, copy, nullable) UITabBarAppearance *scrollEdgeAppearance;
@end
NS_ASSUME_NONNULL_END
#endif
