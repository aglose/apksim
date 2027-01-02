#ifndef APX_UIBARAPPEARANCE_H
#define APX_UIBARAPPEARANCE_H
#import <UIKit/UIBarItem.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIDevice.h>
NS_ASSUME_NONNULL_BEGIN
@class UIBlurEffect;
NS_SWIFT_UI_ACTOR
@interface UIBarButtonItemStateAppearance : NSObject
@property (nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *titleTextAttributes;
@property (nonatomic) UIOffset titlePositionAdjustment;
@property(nonatomic, strong, nullable) UIImage *backgroundImage;
@end
NS_SWIFT_UI_ACTOR
@interface UIBarButtonItemAppearance : NSObject <NSCopying>
- (instancetype)initWithStyle:(UIBarButtonItemStyle)style;
- (void)configureWithDefaultForStyle:(UIBarButtonItemStyle)style;
@property (nonatomic, readonly, strong) UIBarButtonItemStateAppearance *normal;
@property (nonatomic, readonly, strong) UIBarButtonItemStateAppearance *highlighted;
@property (nonatomic, readonly, strong) UIBarButtonItemStateAppearance *disabled;
@property (nonatomic, readonly, strong) UIBarButtonItemStateAppearance *focused;
@end
NS_SWIFT_UI_ACTOR
@interface UIBarAppearance : NSObject <NSCopying>
- (instancetype)initWithIdiom:(UIUserInterfaceIdiom)idiom;
- (instancetype)initWithBarAppearance:(UIBarAppearance *)barAppearance;
- (void)configureWithDefaultBackground;
- (void)configureWithOpaqueBackground;
- (void)configureWithTransparentBackground;
@property(nonatomic, copy, nullable) UIBlurEffect *backgroundEffect;
@property(nonatomic, copy, nullable) UIColor *backgroundColor;
@property(nonatomic, strong, nullable) UIImage *backgroundImage;
@property (nonatomic) UIViewContentMode backgroundImageContentMode;
@property(nonatomic, copy, nullable) UIColor *shadowColor;
@property(nonatomic, strong, nullable) UIImage *shadowImage;
@end
NS_SWIFT_UI_ACTOR
@interface UINavigationBarAppearance : UIBarAppearance
@property (nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *titleTextAttributes;
@property (nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *largeTitleTextAttributes;
@property (nonatomic) UIOffset titlePositionAdjustment;
@property (nonatomic, copy) UIBarButtonItemAppearance *buttonAppearance;
@property (nonatomic, copy) UIBarButtonItemAppearance *doneButtonAppearance;
@property (nonatomic, copy) UIBarButtonItemAppearance *backButtonAppearance;
@property (nonatomic, readonly, strong) UIImage *backIndicatorImage;
@property (nonatomic, readonly, strong) UIImage *backIndicatorTransitionMaskImage;
- (void)setBackIndicatorImage:(nullable UIImage *)image transitionMaskImage:(nullable UIImage *)mask;
@end
NS_SWIFT_UI_ACTOR
@interface UIToolbarAppearance : UIBarAppearance
@property (nonatomic, copy) UIBarButtonItemAppearance *buttonAppearance;
@property (nonatomic, copy) UIBarButtonItemAppearance *doneButtonAppearance;
@end
NS_SWIFT_UI_ACTOR
@interface UITabBarItemStateAppearance : NSObject
@property (nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *titleTextAttributes;
@property (nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *badgeTextAttributes;
@property(nonatomic, copy, nullable) UIColor *iconColor;
@property(nonatomic, copy, nullable) UIColor *badgeBackgroundColor;
@property (nonatomic) UIOffset titlePositionAdjustment;
@property (nonatomic) UIOffset badgePositionAdjustment;
@property (nonatomic) UIOffset badgeTitlePositionAdjustment;
@end
NS_SWIFT_UI_ACTOR
@interface UITabBarItemAppearance : NSObject <NSCopying>
- (instancetype)initWithStyle:(UIBarButtonItemStyle)style;
@property (nonatomic, readonly, strong) UITabBarItemStateAppearance *normal;
@property (nonatomic, readonly, strong) UITabBarItemStateAppearance *selected;
@property (nonatomic, readonly, strong) UITabBarItemStateAppearance *disabled;
@property (nonatomic, readonly, strong) UITabBarItemStateAppearance *focused;
@end
NS_SWIFT_UI_ACTOR
@interface UITabBarAppearance : UIBarAppearance
@property (nonatomic, copy) UITabBarItemAppearance *stackedLayoutAppearance;
@property (nonatomic, copy) UITabBarItemAppearance *inlineLayoutAppearance;
@property (nonatomic, copy) UITabBarItemAppearance *compactInlineLayoutAppearance;
@property(nonatomic, copy, nullable) UIColor *selectionIndicatorTintColor;
@property(nonatomic, strong, nullable) UIImage *selectionIndicatorImage;
@end
NS_ASSUME_NONNULL_END
#endif
