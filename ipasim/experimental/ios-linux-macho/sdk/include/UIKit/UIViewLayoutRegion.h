#ifndef APX_UIVIEWLAYOUTREGION_H
#define APX_UIVIEWLAYOUTREGION_H
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, UIViewLayoutRegionAdaptivityAxis) {
  UIViewLayoutRegionAdaptivityAxisNone, UIViewLayoutRegionAdaptivityAxisHorizontal, UIViewLayoutRegionAdaptivityAxisVertical,
} NS_SWIFT_NAME(__UIViewLayoutRegionAdaptivityAxis);
// A part of a view to lay things out in. The corners of a window have no controls of the system here, so there is nothing to make room for in them.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(__UIViewLayoutRegion)
@interface UIViewLayoutRegion : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
+ (UIViewLayoutRegion *)layoutRegionForBarOnEdge:(UIRectEdge)edge;
+ (UIViewLayoutRegion *)layoutRegionForBarOnEdge:(UIRectEdge)edge extent:(CGFloat)extent;
+ (UIViewLayoutRegion *)layoutRegionForBarOnDirectionalEdge:(NSDirectionalRectEdge)edge;
+ (UIViewLayoutRegion *)layoutRegionForBarOnDirectionalEdge:(NSDirectionalRectEdge)edge extent:(CGFloat)extent;
+ (UIViewLayoutRegion *)marginsLayoutRegionWithCornerAdaptation:(UIViewLayoutRegionAdaptivityAxis)adaptivityAxis;
+ (UIViewLayoutRegion *)readableContentLayoutRegionWithCornerAdaptation:(UIViewLayoutRegionAdaptivityAxis)adaptivityAxis;
+ (UIViewLayoutRegion *)safeAreaLayoutRegionWithCornerAdaptation:(UIViewLayoutRegionAdaptivityAxis)adaptivityAxis;
@end
@interface UIView (UIViewLayoutRegion)
- (UILayoutGuide *)layoutGuideForLayoutRegion:(UIViewLayoutRegion *)layoutRegion NS_REFINED_FOR_SWIFT;
- (UIEdgeInsets)edgeInsetsForLayoutRegion:(UIViewLayoutRegion *)layoutRegion NS_REFINED_FOR_SWIFT;
- (NSDirectionalEdgeInsets)directionalEdgeInsetsForLayoutRegion:(UIViewLayoutRegion *)layoutRegion NS_REFINED_FOR_SWIFT;
@end
NS_ASSUME_NONNULL_END
#endif
