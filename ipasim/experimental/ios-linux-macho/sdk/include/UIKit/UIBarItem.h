#ifndef APX_UIBARITEM_H
#define APX_UIBARITEM_H
#import <UIKit/UIControl.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/UIImage.h>
#import <UIKit/UIAppearance.h>
#import <UIKit/UIBarCommon.h>
#import <UIKit/UIMenu.h>
NS_ASSUME_NONNULL_BEGIN
@class UIBarButtonItemGroup;
@class UITabBarAppearance;
NS_SWIFT_UI_ACTOR
@interface UIBarItem : NSObject <NSCoding>
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic, copy, nullable) NSString *title;
@property(nonatomic, strong, nullable) UIImage *image;
@property(nonatomic, strong, nullable) UIImage *landscapeImagePhone;
@property(nonatomic, strong, nullable) UIImage *largeContentSizeImage;
@property (nonatomic) UIEdgeInsets imageInsets;
@property (nonatomic) UIEdgeInsets landscapeImagePhoneInsets;
@property (nonatomic) NSInteger tag;
@property (nonatomic, copy) NSString *accessibilityIdentifier;
- (void)setTitleTextAttributes:(nullable NSDictionary<NSAttributedStringKey, id> *)attributes forState:(UIControlState)state;
- (nullable NSDictionary<NSAttributedStringKey, id> *)titleTextAttributesForState:(UIControlState)state;
@end
@interface UIBarItem (UIAppearance) <UIAppearance>
@end
typedef NS_ENUM(NSInteger, UIBarButtonItemStyle) {
  UIBarButtonItemStylePlain, UIBarButtonItemStyleBordered, UIBarButtonItemStyleDone, UIBarButtonItemStyleProminent = UIBarButtonItemStyleDone,
} NS_SWIFT_NAME(UIBarButtonItem.Style);
typedef NS_ENUM(NSInteger, UIBarButtonSystemItem) {
  UIBarButtonSystemItemDone, UIBarButtonSystemItemCancel, UIBarButtonSystemItemEdit, UIBarButtonSystemItemSave,
  UIBarButtonSystemItemAdd, UIBarButtonSystemItemFlexibleSpace, UIBarButtonSystemItemFixedSpace, UIBarButtonSystemItemCompose,
  UIBarButtonSystemItemReply, UIBarButtonSystemItemAction, UIBarButtonSystemItemOrganize, UIBarButtonSystemItemBookmarks,
  UIBarButtonSystemItemSearch, UIBarButtonSystemItemRefresh, UIBarButtonSystemItemStop, UIBarButtonSystemItemCamera,
  UIBarButtonSystemItemTrash, UIBarButtonSystemItemPlay, UIBarButtonSystemItemPause, UIBarButtonSystemItemRewind,
  UIBarButtonSystemItemFastForward, UIBarButtonSystemItemUndo, UIBarButtonSystemItemRedo, UIBarButtonSystemItemPageCurl,
  UIBarButtonSystemItemClose,
} NS_SWIFT_NAME(UIBarButtonItem.SystemItem);
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIBarButtonItemBadge : NSObject <NSCopying>
+ (instancetype)badgeWithCount:(NSUInteger)count;
+ (instancetype)badgeWithString:(NSString *)stringValue;
+ (instancetype)indicatorBadge;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly, nullable) NSString *stringValue;
@property (nonatomic, strong, nullable) UIColor *foregroundColor, *backgroundColor;
@property (nonatomic, strong, nullable) UIFont *font;
@end
NS_SWIFT_UI_ACTOR
@interface UIBarButtonItem : UIBarItem
- (instancetype)init;
- (instancetype)initWithImage:(nullable UIImage *)image style:(UIBarButtonItemStyle)style target:(nullable id)target action:(nullable SEL)action;
- (instancetype)initWithImage:(nullable UIImage *)image landscapeImagePhone:(nullable UIImage *)landscapeImagePhone
                        style:(UIBarButtonItemStyle)style target:(nullable id)target action:(nullable SEL)action;
- (instancetype)initWithTitle:(nullable NSString *)title style:(UIBarButtonItemStyle)style target:(nullable id)target action:(nullable SEL)action;
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)systemItem target:(nullable id)target action:(nullable SEL)action;
- (instancetype)initWithCustomView:(UIView *)customView;
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)systemItem primaryAction:(nullable UIAction *)primaryAction NS_SWIFT_NAME(init(__systemItem:primaryAction:));
- (instancetype)initWithPrimaryAction:(nullable UIAction *)primaryAction NS_SWIFT_NAME(init(__primaryAction:));
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)systemItem menu:(nullable UIMenu *)menu
    NS_SWIFT_NAME(init(__systemItem:menu:));
- (instancetype)initWithTitle:(nullable NSString *)title menu:(nullable UIMenu *)menu NS_SWIFT_NAME(init(__title:menu:));
- (instancetype)initWithImage:(nullable UIImage *)image menu:(nullable UIMenu *)menu NS_SWIFT_NAME(init(__image:menu:));
- (instancetype)initWithPrimaryAction:(nullable UIAction *)primaryAction menu:(nullable UIMenu *)menu
    NS_SWIFT_NAME(init(__primaryAction:menu:));
+ (instancetype)fixedSpaceItemOfWidth:(CGFloat)width NS_SWIFT_NAME(fixedSpace(_:));
+ (instancetype)flexibleSpaceItem NS_SWIFT_NAME(flexibleSpace());
@property (nonatomic) UIBarButtonItemStyle style;
@property (nonatomic) CGFloat width;
@property(nonatomic, copy, nullable) NSSet<NSString *> *possibleTitles;
@property(nonatomic, strong, nullable) UIView *customView;
@property (nonatomic) SEL action;
@property (nonatomic, weak, nullable) id target;
@property(nonatomic, copy, nullable) UIAction *primaryAction;
@property(nonatomic, copy, nullable) UIMenu *menu;
@property (nonatomic, getter=isSelected) BOOL selected;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic, copy, nullable) UIMenuElement *menuRepresentation;
@property (nonatomic, strong, nullable) UIBarButtonItemBadge *badge NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy, nullable) NSString *identifier;
@property (nonatomic) BOOL hidesSharedBackground, sharesBackground;
- (UIBarButtonItemGroup *)creatingFixedGroup;
- (UIBarButtonItemGroup *)creatingMovableGroupWithCustomizationIdentifier:(NSString *)customizationIdentifier
    NS_SWIFT_NAME(creatingMovableGroup(customizationIdentifier:));
- (UIBarButtonItemGroup *)creatingOptionalGroupWithCustomizationIdentifier:(NSString *)customizationIdentifier
                                                    inDefaultCustomization:(BOOL)inDefaultCustomization
    NS_SWIFT_NAME(creatingOptionalGroup(customizationIdentifier:isInDefaultCustomization:));
@property(nonatomic, strong, nullable) UIColor *tintColor;
- (void)setBackgroundImage:(nullable UIImage *)image forState:(UIControlState)state barMetrics:(UIBarMetrics)barMetrics;
- (nullable UIImage *)backgroundImageForState:(UIControlState)state barMetrics:(UIBarMetrics)barMetrics;
- (void)setBackgroundImage:(nullable UIImage *)image forState:(UIControlState)state style:(UIBarButtonItemStyle)style
                barMetrics:(UIBarMetrics)barMetrics;
- (nullable UIImage *)backgroundImageForState:(UIControlState)state style:(UIBarButtonItemStyle)style barMetrics:(UIBarMetrics)barMetrics;
- (void)setBackgroundVerticalPositionAdjustment:(CGFloat)adjustment forBarMetrics:(UIBarMetrics)barMetrics;
- (CGFloat)backgroundVerticalPositionAdjustmentForBarMetrics:(UIBarMetrics)barMetrics;
- (void)setTitlePositionAdjustment:(UIOffset)adjustment forBarMetrics:(UIBarMetrics)barMetrics;
- (UIOffset)titlePositionAdjustmentForBarMetrics:(UIBarMetrics)barMetrics;
- (void)setBackButtonBackgroundVerticalPositionAdjustment:(CGFloat)adjustment forBarMetrics:(UIBarMetrics)barMetrics;
- (CGFloat)backButtonBackgroundVerticalPositionAdjustmentForBarMetrics:(UIBarMetrics)barMetrics;
- (UIOffset)backButtonTitlePositionAdjustmentForBarMetrics:(UIBarMetrics)barMetrics;
- (nullable UIImage *)backButtonBackgroundImageForState:(UIControlState)state barMetrics:(UIBarMetrics)barMetrics;
- (void)setBackButtonTitlePositionAdjustment:(UIOffset)adjustment forBarMetrics:(UIBarMetrics)barMetrics;
- (void)setBackButtonBackgroundImage:(nullable UIImage *)image forState:(UIControlState)state barMetrics:(UIBarMetrics)barMetrics;
@end
NS_SWIFT_UI_ACTOR
@interface UIBarButtonItemGroup : NSObject
@property (nonatomic, readwrite, copy) NSArray<UIBarButtonItem *> *barButtonItems;
@property(nonatomic, readwrite, strong, nullable) UIBarButtonItem *representativeItem;
@property (nonatomic, readonly, getter=isDisplayingRepresentativeItem) BOOL displayingRepresentativeItem;
@property (nonatomic) BOOL alwaysAvailable;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic, copy, nullable) UIMenuElement *menuRepresentation;
+ (UIBarButtonItemGroup *)fixedGroupWithRepresentativeItem:(nullable UIBarButtonItem *)representativeItem
                                                     items:(NSArray<UIBarButtonItem *> *)items NS_REFINED_FOR_SWIFT;
+ (UIBarButtonItemGroup *)movableGroupWithCustomizationIdentifier:(NSString *)customizationIdentifier
                                               representativeItem:(nullable UIBarButtonItem *)representativeItem
                                                            items:(NSArray<UIBarButtonItem *> *)items NS_REFINED_FOR_SWIFT;
+ (UIBarButtonItemGroup *)optionalGroupWithCustomizationIdentifier:(NSString *)customizationIdentifier
                                            inDefaultCustomization:(BOOL)inDefaultCustomization
                                                representativeItem:(nullable UIBarButtonItem *)representativeItem
                                                             items:(NSArray<UIBarButtonItem *> *)items NS_REFINED_FOR_SWIFT;
- (instancetype)initWithBarButtonItems:(NSArray<UIBarButtonItem *> *)barButtonItems
                    representativeItem:(nullable UIBarButtonItem *)representativeItem;
@end
typedef NS_ENUM(NSInteger, UITabBarSystemItem) {
  UITabBarSystemItemMore, UITabBarSystemItemFavorites, UITabBarSystemItemFeatured, UITabBarSystemItemTopRated,
  UITabBarSystemItemRecents, UITabBarSystemItemContacts, UITabBarSystemItemHistory, UITabBarSystemItemBookmarks,
  UITabBarSystemItemSearch, UITabBarSystemItemDownloads, UITabBarSystemItemMostRecent, UITabBarSystemItemMostViewed,
} NS_SWIFT_NAME(UITabBarItem.SystemItem);
NS_SWIFT_UI_ACTOR
@interface UITabBarItem : UIBarItem
- (instancetype)initWithTitle:(nullable NSString *)title image:(nullable UIImage *)image tag:(NSInteger)tag;
- (instancetype)initWithTitle:(nullable NSString *)title image:(nullable UIImage *)image selectedImage:(nullable UIImage *)selectedImage;
- (instancetype)initWithTabBarSystemItem:(UITabBarSystemItem)systemItem tag:(NSInteger)tag;
@property(nonatomic, strong, nullable) UIImage *selectedImage;
@property(nonatomic, copy, nullable) NSString *badgeValue;
@property(nonatomic, copy, nullable) UIColor *badgeColor;
@property (nonatomic) UIOffset titlePositionAdjustment;
- (void)setFinishedSelectedImage:(nullable UIImage *)selectedImage withFinishedUnselectedImage:(nullable UIImage *)unselectedImage;
- (nullable UIImage *)finishedSelectedImage;
- (nullable UIImage *)finishedUnselectedImage;
@property(nonatomic, copy, nullable) UITabBarAppearance *standardAppearance;
@property(nonatomic, copy, nullable) UITabBarAppearance *scrollEdgeAppearance;
@end
NS_ASSUME_NONNULL_END
#endif
