#ifndef APX_UINAVIGATIONBAR_H
#define APX_UINAVIGATIONBAR_H
#import <UIKit/UIBarAppearance.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UINavigationItem, UINavigationBar, UISearchController, UIDocumentProperties, UIDeferredMenuElement, UIMenu, UIMenuElement;
@protocol UIPopoverPresentationControllerSourceItem;
NS_SWIFT_UI_ACTOR
@protocol UINavigationBarDelegate <UIBarPositioningDelegate>
@optional
- (BOOL)navigationBar:(UINavigationBar *)navigationBar shouldPushItem:(UINavigationItem *)item;
- (void)navigationBar:(UINavigationBar *)navigationBar didPushItem:(UINavigationItem *)item;
- (BOOL)navigationBar:(UINavigationBar *)navigationBar shouldPopItem:(UINavigationItem *)item;
- (void)navigationBar:(UINavigationBar *)navigationBar didPopItem:(UINavigationItem *)item;
@end
NS_SWIFT_UI_ACTOR
@interface UINavigationBar : UIView <NSCoding, UIBarPositioning>
@property (nonatomic) UIBarStyle barStyle;
@property (nonatomic, weak, nullable) id<UINavigationBarDelegate> delegate;
@property (nonatomic, getter=isTranslucent) BOOL translucent;
- (void)pushNavigationItem:(UINavigationItem *)item animated:(BOOL)animated;
- (nullable UINavigationItem *)popNavigationItemAnimated:(BOOL)animated;
@property(nonatomic, readonly, strong, nullable) UINavigationItem *topItem;
@property(nonatomic, readonly, strong, nullable) UINavigationItem *backItem;
@property(nonatomic, copy, nullable) NSArray<UINavigationItem *> *items;
- (void)setItems:(NSArray<UINavigationItem *> *_Nullable)items animated:(BOOL)animated;
@property (nonatomic) BOOL prefersLargeTitles;
@property(nonatomic, strong, null_resettable) UIColor *tintColor;
@property(nonatomic, strong, nullable) UIColor *barTintColor;
- (void)setBackgroundImage:(nullable UIImage *)image forBarPosition:(UIBarPosition)position barMetrics:(UIBarMetrics)barMetrics;
- (nullable UIImage *)backgroundImageForBarPosition:(UIBarPosition)position barMetrics:(UIBarMetrics)barMetrics;
- (void)setBackgroundImage:(nullable UIImage *)image forBarMetrics:(UIBarMetrics)barMetrics;
- (nullable UIImage *)backgroundImageForBarMetrics:(UIBarMetrics)barMetrics;
@property(nonatomic, strong, nullable) UIImage *shadowImage;
@property(nonatomic, copy, nullable) NSDictionary<NSAttributedStringKey, id> *titleTextAttributes;
@property(nonatomic, copy, nullable) NSDictionary<NSAttributedStringKey, id> *largeTitleTextAttributes;
- (CGFloat)titleVerticalPositionAdjustmentForBarMetrics:(UIBarMetrics)barMetrics;
- (void)setTitleVerticalPositionAdjustment:(CGFloat)adjustment forBarMetrics:(UIBarMetrics)barMetrics;
@property(nonatomic, strong, nullable) UIImage *backIndicatorImage;
@property(nonatomic, strong, nullable) UIImage *backIndicatorTransitionMaskImage;
@property (nonatomic, copy) UINavigationBarAppearance *standardAppearance;
@property(nonatomic, copy, nullable) UINavigationBarAppearance *compactAppearance;
@property(nonatomic, copy, nullable) UINavigationBarAppearance *scrollEdgeAppearance;
@property(nonatomic, copy, nullable) UINavigationBarAppearance *compactScrollEdgeAppearance;
@end
typedef NS_ENUM(NSInteger, UINavigationItemLargeTitleDisplayMode) {
  UINavigationItemLargeTitleDisplayModeAutomatic, UINavigationItemLargeTitleDisplayModeAlways,
  UINavigationItemLargeTitleDisplayModeNever,
} NS_SWIFT_NAME(UINavigationItem.LargeTitleDisplayMode);
typedef NS_ENUM(NSInteger, UINavigationItemBackButtonDisplayMode) {
  UINavigationItemBackButtonDisplayModeDefault, UINavigationItemBackButtonDisplayModeGeneric,
  UINavigationItemBackButtonDisplayModeMinimal,
} NS_SWIFT_NAME(UINavigationItem.BackButtonDisplayMode);
typedef NS_ENUM(NSInteger, UINavigationItemStyle) {
  UINavigationItemStyleNavigator, UINavigationItemStyleBrowser, UINavigationItemStyleEditor,
} NS_SWIFT_NAME(UINavigationItem.ItemStyle);
typedef NS_ENUM(NSInteger, UINavigationItemTitleAlignment) {
  UINavigationItemTitleAlignmentAutomatic, UINavigationItemTitleAlignmentCenter, UINavigationItemTitleAlignmentLeading,
} NS_SWIFT_NAME(UINavigationItem.TitleAlignment);
@interface UITraitCollection (UINavigationTitleAlignment)
@property (nonatomic, readonly) UINavigationItemTitleAlignment navigationTitleAlignment;
@end
// Swift has a protocol of its own for it, with ranges of strings, in the overlay.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(__UINavigationItemRenameDelegate)
@protocol UINavigationItemRenameDelegate <NSObject>
- (void)navigationItem:(UINavigationItem *)navigationItem didEndRenamingWithTitle:(NSString *)title;
@optional
- (BOOL)navigationItemShouldBeginRenaming:(UINavigationItem *)navigationItem;
- (NSString *)navigationItem:(UINavigationItem *)navigationItem willBeginRenamingWithSuggestedTitle:(NSString *)title
               selectedRange:(inout NSRange *)selectedRange;
- (BOOL)navigationItem:(UINavigationItem *)navigationItem shouldEndRenamingWithTitle:(NSString *)title;
@end
// UNDOCUMENTED: the numbers of these.
typedef NS_ENUM(NSInteger, UIBarMinimizationBehavior) {
  UIBarMinimizationBehaviorAutomatic, UIBarMinimizationBehaviorNever, UIBarMinimizationBehaviorOnScrollDown, UIBarMinimizationBehaviorOnScrollUp,
};
typedef NS_ENUM(NSInteger, UIBarMinimizationRestorationBehavior) { UIBarMinimizationRestorationBehaviorAutomatic, UIBarMinimizationRestorationBehaviorAtScrollEdge };
typedef NS_ENUM(NSInteger, UIBarMinimizationSafeAreaAdjustment) {
  UIBarMinimizationSafeAreaAdjustmentAutomatic, UIBarMinimizationSafeAreaAdjustmentEnabled, UIBarMinimizationSafeAreaAdjustmentDisabled,
};
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIBarMinimization : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic, assign) UIBarMinimizationBehavior minimizationBehavior;
@property(nonatomic, assign) UIBarMinimizationRestorationBehavior restorationBehavior;
@property(nonatomic, assign) UIBarMinimizationSafeAreaAdjustment safeAreaAdjustment;
@end
NS_SWIFT_UI_ACTOR
@interface UINavigationItem : NSObject <NSCoding>
@property(nonatomic, copy, readwrite) UIBarMinimization *navigationBarMinimization NS_REFINED_FOR_SWIFT;
- (instancetype)initWithTitle:(NSString *)title;
@property(nonatomic, copy, nullable) NSString *title;
@property(nonatomic, strong, nullable) UIView *titleView;
// iOS 26. Swift has AttributedString for the attributed ones, in the overlay.
@property(nonatomic, copy, nullable) NSString *subtitle;
@property(nonatomic, copy, nullable) NSString *largeTitle;
@property(nonatomic, copy, nullable) NSString *largeSubtitle;
@property(nonatomic, copy, nullable) NSAttributedString *attributedTitle NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) NSAttributedString *attributedSubtitle NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) NSAttributedString *largeAttributedSubtitle NS_REFINED_FOR_SWIFT;
@property(nonatomic, strong, nullable) UIView *subtitleView;
@property(nonatomic, strong, nullable) UIView *largeSubtitleView;
@property(nonatomic, copy, nullable) NSString *prompt;
@property(nonatomic, strong, nullable) UIBarButtonItem *backBarButtonItem;
@property(nonatomic, copy, nullable) NSString *backButtonTitle;
@property(nonatomic, copy, nullable) UIAction *backAction;
@property (nonatomic) BOOL hidesBackButton;
- (void)setHidesBackButton:(BOOL)hidesBackButton animated:(BOOL)animated;
@property (nonatomic) UINavigationItemBackButtonDisplayMode backButtonDisplayMode;
@property(nonatomic, copy, nullable) NSArray<UIBarButtonItem *> *leftBarButtonItems;
@property(nonatomic, copy, nullable) NSArray<UIBarButtonItem *> *rightBarButtonItems;
- (void)setLeftBarButtonItems:(NSArray<UIBarButtonItem *> *_Nullable)items animated:(BOOL)animated;
- (void)setRightBarButtonItems:(NSArray<UIBarButtonItem *> *_Nullable)items animated:(BOOL)animated;
@property (nonatomic) BOOL leftItemsSupplementBackButton;
@property(nonatomic, strong, nullable) UIBarButtonItem *leftBarButtonItem;
@property(nonatomic, strong, nullable) UIBarButtonItem *rightBarButtonItem;
- (void)setLeftBarButtonItem:(nullable UIBarButtonItem *)item animated:(BOOL)animated;
- (void)setRightBarButtonItem:(nullable UIBarButtonItem *)item animated:(BOOL)animated;
@property (nonatomic) UINavigationItemStyle style;
@property (nonatomic) UINavigationItemTitleAlignment titleAlignment;
@property (nonatomic, copy, nullable) UIMenu *_Nullable (^titleMenuProvider)(NSArray<UIMenuElement *> *suggestedActions);
@property (nonatomic, strong, nullable) UIDocumentProperties *documentProperties;
@property (nonatomic, weak, nullable) id<UINavigationItemRenameDelegate> renameDelegate NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy) NSArray<UIBarButtonItemGroup *> *leadingItemGroups;
@property (nonatomic, copy) NSArray<UIBarButtonItemGroup *> *centerItemGroups;
@property (nonatomic, copy) NSArray<UIBarButtonItemGroup *> *trailingItemGroups;
@property (nonatomic, strong, nullable) UIBarButtonItemGroup *pinnedTrailingGroup;
@property (nonatomic, copy, nullable) NSString *customizationIdentifier;
@property (nonatomic, strong, nullable) UIDeferredMenuElement *additionalOverflowItems;
@property (nonatomic, strong, readonly, nullable) id<UIPopoverPresentationControllerSourceItem> overflowPresentationSource;
@property (nonatomic) UINavigationItemLargeTitleDisplayMode largeTitleDisplayMode;
@property(nonatomic, strong, nullable) UISearchController *searchController;
@property (nonatomic) BOOL hidesSearchBarWhenScrolling;
@property(nonatomic, copy, nullable) UINavigationBarAppearance *standardAppearance;
@property(nonatomic, copy, nullable) UINavigationBarAppearance *compactAppearance;
@property(nonatomic, copy, nullable) UINavigationBarAppearance *scrollEdgeAppearance;
@property(nonatomic, copy, nullable) UINavigationBarAppearance *compactScrollEdgeAppearance;
@end
NS_ASSUME_NONNULL_END
#endif
