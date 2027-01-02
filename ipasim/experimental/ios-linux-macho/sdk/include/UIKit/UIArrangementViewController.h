#ifndef APX_UIARRANGEMENTVIEWCONTROLLER_H
#define APX_UIARRANGEMENTVIEWCONTROLLER_H
#import <UIKit/UIGeometry.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
// What of a view something else takes. Here it is the fold of a device with a hinge, which the control server's command "hinge" gives it: nothing covers
// a part of the screen.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIView.ReservedRegion.Identifier)
@interface UIViewReservedRegionIdentifier : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIView.ReservedRegion.Kind)
@interface UIViewReservedRegionKind : NSObject <NSCopying>
+ (instancetype)divisionRegionKind;
+ (instancetype)occlusionRegionKind;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
typedef NS_OPTIONS(NSUInteger, UIViewReservedRegionQueryOptions) {  // UNDOCUMENTED: the bit
  UIViewReservedRegionQueryOptionsNone = 0, UIViewReservedRegionQueryOptionsIncludeInactive = 1 << 0,
} NS_SWIFT_NAME(UIView.ReservedRegion.QueryOptions);
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIView.ReservedRegion)
@interface UIViewReservedRegion : NSObject <NSCopying>
@property(nonatomic, readonly) UIViewReservedRegionIdentifier *identifier;
@property(nonatomic, readonly) UIViewReservedRegionKind *kind;
@property(nonatomic, readonly) CGRect frame;  // with the margins
@property(nonatomic, readonly) UIEdgeInsets margins;
@property(nonatomic, readonly, getter=isActive) BOOL active;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
@interface UIView (UIViewReservedRegion)
// UNDOCUMENTED: the selector. The documentation has only the name in Swift.
- (NSArray<UIViewReservedRegion *> *)reservedRegionsOfKind:(UIViewReservedRegionKind *)kind options:(UIViewReservedRegionQueryOptions)options
    NS_SWIFT_NAME(reservedRegions(kind:options:));
@end

typedef NS_ENUM(NSInteger, UIArrangementViewControllerViewPlacement) {  // UNDOCUMENTED: the numbers
  UIArrangementViewControllerViewPlacementNone, UIArrangementViewControllerViewPlacementPrimary, UIArrangementViewControllerViewPlacementSecondary,
} NS_REFINED_FOR_SWIFT;
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIArrangement : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIOverlayArrangementViewProperties : NSObject <NSCopying>
- (instancetype)init;
@property(nonatomic) NSDirectionalRectEdge edge;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIOverlayArrangement : UIArrangement
+ (instancetype)overlayArrangement;
@property(nonatomic) UIAxis axes;
@property(nonatomic, copy, readonly) UIOverlayArrangementViewProperties *defaultViewProperties;
- (void)setViewProperties:(UIOverlayArrangementViewProperties *)viewProperties forPlacement:(UIArrangementViewControllerViewPlacement)placement;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UISplitArrangementDimension : NSObject <NSCopying>
+ (instancetype)automaticDimension;
+ (instancetype)intrinsicDimension;
+ (instancetype)absoluteDimension:(CGFloat)absoluteValue;
+ (instancetype)fractionalDimension:(CGFloat)fraction;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UISplitArrangementDimensionRange : NSObject <NSCopying>
- (instancetype)init;
@property(nonatomic, copy) UISplitArrangementDimension *minimum;
@property(nonatomic, copy) UISplitArrangementDimension *preferred;
@property(nonatomic, copy) UISplitArrangementDimension *maximum;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UISplitArrangementViewProperties : NSObject <NSCopying>
- (instancetype)init;
@property(nonatomic, copy) UISplitArrangementDimensionRange *width;
@property(nonatomic, copy) UISplitArrangementDimensionRange *height;
@property(nonatomic) CGFloat layoutPriority;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UISplitArrangement : UIArrangement
+ (instancetype)splitArrangement;
@property(nonatomic) UIAxis axes;
@property(nonatomic, copy, readonly) UISplitArrangementViewProperties *defaultViewProperties;
- (void)setViewProperties:(UISplitArrangementViewProperties *)viewProperties forPlacement:(UIArrangementViewControllerViewPlacement)placement;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIArrangementViewState : NSObject <NSCopying>
@property(nonatomic, readonly, getter=isHidden) BOOL hidden;
@property(nonatomic, readonly) UIAxis splitAxis;
@property(nonatomic, readonly) NSInteger zIndex;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIArrangementViewController : UIViewController
- (instancetype)init;
- (void)updateArrangement:(UIArrangement *)arrangement NS_REFINED_FOR_SWIFT;
- (void)updateArrangement:(UIArrangement *)arrangement animated:(BOOL)animated NS_REFINED_FOR_SWIFT;
- (void)setViewController:(nullable UIViewController *)viewController forPlacement:(UIArrangementViewControllerViewPlacement)placement NS_REFINED_FOR_SWIFT;
- (void)setViewController:(nullable UIViewController *)viewController forPlacement:(UIArrangementViewControllerViewPlacement)placement animated:(BOOL)animated NS_REFINED_FOR_SWIFT;
- (nullable UIViewController *)viewControllerForPlacement:(UIArrangementViewControllerViewPlacement)placement NS_REFINED_FOR_SWIFT;
- (UIArrangementViewControllerViewPlacement)placementForViewController:(UIViewController *)viewController NS_REFINED_FOR_SWIFT;
- (nullable UIArrangementViewState *)stateForPlacement:(UIArrangementViewControllerViewPlacement)placement NS_REFINED_FOR_SWIFT;
@end
@interface UIViewController (UIArrangementViewController)
@property(nonatomic, readonly, nullable) UIArrangementViewController *arrangementViewController;
@end
NS_ASSUME_NONNULL_END
#endif
