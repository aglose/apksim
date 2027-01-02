#ifndef APX_UITRAITCOLLECTION_H
#define APX_UITRAITCOLLECTION_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIInterface.h>
#import <UIKit/UIKitDefines.h>
#import <UIKit/UITouch.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *UIContentSizeCategory NS_TYPED_ENUM;
// UNDOCUMENTED: the numbers of these.
typedef NS_ENUM(NSInteger, UIListEnvironment) {
  UIListEnvironmentUnspecified, UIListEnvironmentNone, UIListEnvironmentPlain, UIListEnvironmentGrouped,
  UIListEnvironmentInsetGrouped, UIListEnvironmentSidebar, UIListEnvironmentSidebarPlain
};
typedef NS_ENUM(NSInteger, UIImageDynamicRange) {
  UIImageDynamicRangeUnspecified = -1, UIImageDynamicRangeStandard, UIImageDynamicRangeConstrainedHigh, UIImageDynamicRangeHigh
} NS_SWIFT_NAME(UIImage.DynamicRange);
typedef NS_ENUM(NSInteger, UISceneCaptureState) {
  UISceneCaptureStateUnspecified = -1, UISceneCaptureStateInactive, UISceneCaptureStateActive
};
typedef NS_ENUM(NSInteger, UIHDRHeadroomUsageLimit) {
  UIHDRHeadroomUsageLimitUnspecified = -1, UIHDRHeadroomUsageLimitActive, UIHDRHeadroomUsageLimitInactive
};
typedef NS_ENUM(NSInteger, UINSToolbarItemPresentationSize) {
  UINSToolbarItemPresentationSizeUnspecified = -1, UINSToolbarItemPresentationSizeRegular, UINSToolbarItemPresentationSizeSmall,
  UINSToolbarItemPresentationSizeLarge
};
typedef NS_ENUM(NSInteger, UISplitViewControllerLayoutEnvironment) {
  UISplitViewControllerLayoutEnvironmentNone, UISplitViewControllerLayoutEnvironmentExpanded,
  UISplitViewControllerLayoutEnvironmentCollapsed
} NS_SWIFT_NAME(UISplitViewController.LayoutEnvironment);
typedef NS_ENUM(NSInteger, UITabAccessoryEnvironment) {
  UITabAccessoryEnvironmentUnspecified, UITabAccessoryEnvironmentNone, UITabAccessoryEnvironmentRegular, UITabAccessoryEnvironmentInline
} NS_SWIFT_NAME(UITabAccessory.Environment);
typedef NS_ENUM(NSInteger, UIVerticalBarEdge) {
  UIVerticalBarEdgeUnspecified, UIVerticalBarEdgeLeading, UIVerticalBarEdgeTrailing
};
// Swift has traits of its own for these, in the overlay (overlays/UIKit/Traits.swift).
NS_REFINED_FOR_SWIFT
@protocol UITraitDefinition <NSObject>
@optional
@property(class, nonatomic, readonly) NSString *identifier;
@property(class, nonatomic, readonly) NSString *name;
@property(class, nonatomic, readonly) BOOL affectsColorAppearance;
@end
NS_REFINED_FOR_SWIFT
@protocol UINSIntegerTraitDefinition <UITraitDefinition>
@required
@property(class, nonatomic, readonly) NSInteger defaultValue;
@end
NS_REFINED_FOR_SWIFT
@protocol UICGFloatTraitDefinition <UITraitDefinition>
@required
@property(class, nonatomic, readonly) CGFloat defaultValue;
@end
NS_REFINED_FOR_SWIFT
@protocol UIObjectTraitDefinition <UITraitDefinition>
@required
@property(class, nonatomic, readonly, nullable) id<NSObject> defaultValue;
@end
typedef Class<UITraitDefinition> UITrait NS_REFINED_FOR_SWIFT;
typedef Class<UINSIntegerTraitDefinition> UINSIntegerTrait NS_REFINED_FOR_SWIFT;
typedef Class<UICGFloatTraitDefinition> UICGFloatTrait NS_REFINED_FOR_SWIFT;
typedef Class<UIObjectTraitDefinition> UIObjectTrait NS_REFINED_FOR_SWIFT;
NS_REFINED_FOR_SWIFT
@protocol UIMutableTraits
- (void)setNSIntegerValue:(NSInteger)value forTrait:(UINSIntegerTrait)trait;
- (NSInteger)valueForNSIntegerTrait:(UINSIntegerTrait)trait;
- (void)setCGFloatValue:(CGFloat)value forTrait:(UICGFloatTrait)trait;
- (CGFloat)valueForCGFloatTrait:(UICGFloatTrait)trait;
- (void)setObject:(nullable id<NSObject>)object forTrait:(UIObjectTrait)trait;
- (nullable id<NSObject>)objectForTrait:(UIObjectTrait)trait;
@property(nonatomic) UIUserInterfaceIdiom userInterfaceIdiom;
@property(nonatomic) UIUserInterfaceStyle userInterfaceStyle;
@property(nonatomic) UITraitEnvironmentLayoutDirection layoutDirection;
@property(nonatomic) CGFloat displayScale;
@property(nonatomic) UIUserInterfaceSizeClass horizontalSizeClass;
@property(nonatomic) UIUserInterfaceSizeClass verticalSizeClass;
@property(nonatomic) UIForceTouchCapability forceTouchCapability;
@property(nonatomic, copy) UIContentSizeCategory preferredContentSizeCategory;
@property(nonatomic) UIDisplayGamut displayGamut;
@property(nonatomic) UIAccessibilityContrast accessibilityContrast;
@property(nonatomic) UIUserInterfaceLevel userInterfaceLevel;
@property(nonatomic) UILegibilityWeight legibilityWeight;
@property(nonatomic) UIUserInterfaceActiveAppearance activeAppearance;
@property(nonatomic, copy, nullable) NSString *typesettingLanguage;
@property(nonatomic) UIListEnvironment listEnvironment;
@property(nonatomic) UIImageDynamicRange imageDynamicRange;
@property(nonatomic) UISceneCaptureState sceneCaptureState;
@property(nonatomic) UIHDRHeadroomUsageLimit hdrHeadroomUsageLimit;
@property(nonatomic) UINSToolbarItemPresentationSize toolbarItemPresentationSize;
@property(nonatomic) UISplitViewControllerLayoutEnvironment splitViewControllerLayoutEnvironment;
@property(nonatomic) UITabAccessoryEnvironment tabAccessoryEnvironment;
@property(nonatomic) BOOL resolvesNaturalAlignmentWithBaseWritingDirection;
@property(nonatomic) BOOL systemPrefersReducedResourceUsage;
@end
@interface UITraitCollection : NSObject <NSCopying, NSSecureCoding>
- (BOOL)containsTraitsInCollection:(nullable UITraitCollection *)trait;
+ (UITraitCollection *)traitCollectionWithTraitsFromCollections:(NSArray<UITraitCollection *> *)traitCollections;
+ (UITraitCollection *)traitCollectionWithTraits:(void (^)(id<UIMutableTraits> mutableTraits))mutations NS_REFINED_FOR_SWIFT;
- (UITraitCollection *)traitCollectionByModifyingTraits:(void (^)(id<UIMutableTraits> mutableTraits))mutations
    NS_REFINED_FOR_SWIFT;
- (NSInteger)valueForNSIntegerTrait:(UINSIntegerTrait)trait NS_REFINED_FOR_SWIFT;
- (CGFloat)valueForCGFloatTrait:(UICGFloatTrait)trait NS_REFINED_FOR_SWIFT;
- (nullable id<NSObject>)objectForTrait:(UIObjectTrait)trait NS_REFINED_FOR_SWIFT;
+ (UITraitCollection *)traitCollectionWithNSIntegerValue:(NSInteger)value forTrait:(UINSIntegerTrait)trait NS_REFINED_FOR_SWIFT;
+ (UITraitCollection *)traitCollectionWithCGFloatValue:(CGFloat)value forTrait:(UICGFloatTrait)trait NS_REFINED_FOR_SWIFT;
+ (UITraitCollection *)traitCollectionWithObject:(nullable id<NSObject>)object forTrait:(UIObjectTrait)trait NS_REFINED_FOR_SWIFT;
- (UITraitCollection *)traitCollectionByReplacingNSIntegerValue:(NSInteger)value forTrait:(UINSIntegerTrait)trait NS_REFINED_FOR_SWIFT;
- (UITraitCollection *)traitCollectionByReplacingCGFloatValue:(CGFloat)value forTrait:(UICGFloatTrait)trait NS_REFINED_FOR_SWIFT;
- (UITraitCollection *)traitCollectionByReplacingObject:(nullable id<NSObject>)object
                                                forTrait:(UIObjectTrait)trait NS_REFINED_FOR_SWIFT;
- (NSSet<UITrait> *)changedTraitsFromTraitCollection:(nullable UITraitCollection *)traitCollection NS_REFINED_FOR_SWIFT;
@property(class, nonatomic, readonly) NSArray<UITrait> *systemTraitsAffectingColorAppearance NS_REFINED_FOR_SWIFT;
@property(class, nonatomic, readonly) NSArray<UITrait> *systemTraitsAffectingImageLookup NS_REFINED_FOR_SWIFT;
+ (UITraitCollection *)traitCollectionWithTypesettingLanguage:(nullable NSString *)language NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, readonly, nullable) NSString *typesettingLanguage NS_REFINED_FOR_SWIFT;
+ (UITraitCollection *)traitCollectionWithUserInterfaceIdiom:(UIUserInterfaceIdiom)idiom;
@property(nonatomic, readonly) UIUserInterfaceIdiom userInterfaceIdiom;
+ (UITraitCollection *)traitCollectionWithUserInterfaceStyle:(UIUserInterfaceStyle)userInterfaceStyle;
@property(nonatomic, readonly) UIUserInterfaceStyle userInterfaceStyle;
+ (UITraitCollection *)traitCollectionWithLayoutDirection:(UITraitEnvironmentLayoutDirection)layoutDirection;
@property(nonatomic, readonly) UITraitEnvironmentLayoutDirection layoutDirection;
+ (UITraitCollection *)traitCollectionWithDisplayScale:(CGFloat)scale;
@property(nonatomic, readonly) CGFloat displayScale;
+ (UITraitCollection *)traitCollectionWithHorizontalSizeClass:(UIUserInterfaceSizeClass)horizontalSizeClass;
@property(nonatomic, readonly) UIUserInterfaceSizeClass horizontalSizeClass;
+ (UITraitCollection *)traitCollectionWithVerticalSizeClass:(UIUserInterfaceSizeClass)verticalSizeClass;
@property(nonatomic, readonly) UIUserInterfaceSizeClass verticalSizeClass;
+ (UITraitCollection *)traitCollectionWithForceTouchCapability:(UIForceTouchCapability)capability;
@property(nonatomic, readonly) UIForceTouchCapability forceTouchCapability;
+ (UITraitCollection *)traitCollectionWithPreferredContentSizeCategory:(UIContentSizeCategory)category;
@property(nonatomic, copy, readonly) UIContentSizeCategory preferredContentSizeCategory;
+ (UITraitCollection *)traitCollectionWithDisplayGamut:(UIDisplayGamut)displayGamut;
@property(nonatomic, readonly) UIDisplayGamut displayGamut;
+ (UITraitCollection *)traitCollectionWithAccessibilityContrast:(UIAccessibilityContrast)accessibilityContrast;
@property(nonatomic, readonly) UIAccessibilityContrast accessibilityContrast;
+ (UITraitCollection *)traitCollectionWithUserInterfaceLevel:(UIUserInterfaceLevel)userInterfaceLevel;
@property(nonatomic, readonly) UIUserInterfaceLevel userInterfaceLevel;
+ (UITraitCollection *)traitCollectionWithLegibilityWeight:(UILegibilityWeight)legibilityWeight;
@property(nonatomic, readonly) UILegibilityWeight legibilityWeight;
+ (UITraitCollection *)traitCollectionWithActiveAppearance:(UIUserInterfaceActiveAppearance)appearance;
@property(nonatomic, readonly) UIUserInterfaceActiveAppearance activeAppearance;
+ (UITraitCollection *)traitCollectionWithListEnvironment:(UIListEnvironment)value;
@property(nonatomic, readonly) UIListEnvironment listEnvironment;
+ (UITraitCollection *)traitCollectionWithImageDynamicRange:(UIImageDynamicRange)value;
@property(nonatomic, readonly) UIImageDynamicRange imageDynamicRange;
+ (UITraitCollection *)traitCollectionWithSceneCaptureState:(UISceneCaptureState)value;
@property(nonatomic, readonly) UISceneCaptureState sceneCaptureState;
+ (UITraitCollection *)traitCollectionWithHDRHeadroomUsageLimit:(UIHDRHeadroomUsageLimit)value;
@property(nonatomic, readonly) UIHDRHeadroomUsageLimit hdrHeadroomUsageLimit;
+ (UITraitCollection *)traitCollectionWithToolbarItemPresentationSize:(UINSToolbarItemPresentationSize)value;
@property(nonatomic, readonly) UINSToolbarItemPresentationSize toolbarItemPresentationSize;
@property(nonatomic, readonly) UISplitViewControllerLayoutEnvironment splitViewControllerLayoutEnvironment;
+ (UITraitCollection *)traitCollectionWithTabAccessoryEnvironment:(UITabAccessoryEnvironment)value;
@property(nonatomic, readonly) UITabAccessoryEnvironment tabAccessoryEnvironment;
+ (UITraitCollection *)traitCollectionWithResolvesNaturalAlignmentWithBaseWritingDirection:(BOOL)value NS_REFINED_FOR_SWIFT;
@property(nonatomic, readonly) BOOL resolvesNaturalAlignmentWithBaseWritingDirection NS_REFINED_FOR_SWIFT;
+ (UITraitCollection *)traitCollectionWithSystemPrefersReducedResourceUsage:(BOOL)value NS_REFINED_FOR_SWIFT;
@property(nonatomic, readonly) BOOL systemPrefersReducedResourceUsage NS_REFINED_FOR_SWIFT;
@property(nonatomic, readonly) UIVerticalBarEdge verticalBarEdge;  // there is no such bar here
@property(class, nonatomic, readonly) NSArray<UITrait> *systemTraitsAffectingVerticalBarEdge NS_REFINED_FOR_SWIFT;
@property(class, nonatomic, strong) UITraitCollection *currentTraitCollection;
- (void)performAsCurrentTraitCollection:(NS_NOESCAPE void (^)(void))actions NS_SWIFT_NAME(performAsCurrent(_:));
- (BOOL)hasDifferentColorAppearanceComparedToTraitCollection:(nullable UITraitCollection *)traitCollection
    NS_SWIFT_NAME(hasDifferentColorAppearance(comparedTo:));
@end
NS_SWIFT_UI_ACTOR
@protocol UITraitEnvironment <NSObject>
@property(nonatomic, readonly) UITraitCollection *traitCollection;
- (void)traitCollectionDidChange:(nullable UITraitCollection *)previousTraitCollection;
@end
NS_SWIFT_UI_ACTOR
@protocol UITraitChangeRegistration <NSObject, NSCopying>
@end
typedef void (^UITraitChangeHandler)(__kindof id<UITraitEnvironment> traitEnvironment,
                                     UITraitCollection *previousCollection);
NS_SWIFT_UI_ACTOR
NS_REFINED_FOR_SWIFT
@protocol UITraitChangeObservable
- (id<UITraitChangeRegistration>)registerForTraitChanges:(NSArray<UITrait> *)traits
                                             withHandler:(UITraitChangeHandler)handler NS_REFINED_FOR_SWIFT;
- (id<UITraitChangeRegistration>)registerForTraitChanges:(NSArray<UITrait> *)traits
                                              withTarget:(id)target
                                                  action:(SEL)action NS_REFINED_FOR_SWIFT;
- (id<UITraitChangeRegistration>)registerForTraitChanges:(NSArray<UITrait> *)traits
                                              withAction:(SEL)action NS_REFINED_FOR_SWIFT;
- (void)unregisterForTraitChanges:(id<UITraitChangeRegistration>)registration NS_REFINED_FOR_SWIFT;
@end
NS_REFINED_FOR_SWIFT
@protocol UITraitOverrides <UIMutableTraits>
- (BOOL)containsTrait:(UITrait)trait;
- (void)removeTrait:(UITrait)trait;
@end
NS_REFINED_FOR_SWIFT
@interface UITraitUserInterfaceIdiom : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitUserInterfaceStyle : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitLayoutDirection : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitHorizontalSizeClass : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitVerticalSizeClass : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitForceTouchCapability : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitDisplayGamut : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitAccessibilityContrast : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitUserInterfaceLevel : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitLegibilityWeight : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitActiveAppearance : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitListEnvironment : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitImageDynamicRange : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitSceneCaptureState : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitHDRHeadroomUsageLimit : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitToolbarItemPresentationSize : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitSplitViewControllerLayoutEnvironment : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitTabAccessoryEnvironment : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitNavigationTitleAlignment : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitResolvesNaturalAlignmentWithBaseWritingDirection : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitSystemPrefersReducedResourceUsage : NSObject <UINSIntegerTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitDisplayScale : NSObject <UICGFloatTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitPreferredContentSizeCategory : NSObject <UIObjectTraitDefinition>
@end
NS_REFINED_FOR_SWIFT
@interface UITraitTypesettingLanguage : NSObject <UIObjectTraitDefinition>
@end
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryUnspecified, UIContentSizeCategoryExtraSmall,
    UIContentSizeCategorySmall, UIContentSizeCategoryMedium, UIContentSizeCategoryLarge,
    UIContentSizeCategoryExtraLarge, UIContentSizeCategoryExtraExtraLarge, UIContentSizeCategoryExtraExtraExtraLarge,
    UIContentSizeCategoryAccessibilityMedium, UIContentSizeCategoryAccessibilityLarge,
    UIContentSizeCategoryAccessibilityExtraLarge, UIContentSizeCategoryAccessibilityExtraExtraLarge,
    UIContentSizeCategoryAccessibilityExtraExtraExtraLarge;
UIKIT_EXTERN NSNotificationName const UIContentSizeCategoryDidChangeNotification NS_SWIFT_NAME(UIContentSizeCategory.didChangeNotification);
UIKIT_EXTERN NSString *const UIContentSizeCategoryNewValueKey NS_SWIFT_NAME(UIContentSizeCategory.newValueUserInfoKey);
UIKIT_EXTERN BOOL UIContentSizeCategoryIsAccessibilityCategory(UIContentSizeCategory category) NS_REFINED_FOR_SWIFT;
UIKIT_EXTERN NSComparisonResult UIContentSizeCategoryCompareToCategory(UIContentSizeCategory lhs,
                                                                       UIContentSizeCategory rhs) NS_REFINED_FOR_SWIFT;
NS_ASSUME_NONNULL_END
#endif
