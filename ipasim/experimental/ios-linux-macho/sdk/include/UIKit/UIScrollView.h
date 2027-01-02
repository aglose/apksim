#ifndef APX_UISCROLLVIEW_H
#define APX_UISCROLLVIEW_H
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIPanGestureRecognizer, UIPinchGestureRecognizer, UIRefreshControl;
@protocol UIScrollViewDelegate;
typedef CGFloat UIScrollViewDecelerationRate NS_TYPED_ENUM NS_SWIFT_NAME(UIScrollView.DecelerationRate);
typedef NS_ENUM(NSInteger, UIScrollViewIndicatorStyle) {
  UIScrollViewIndicatorStyleDefault, UIScrollViewIndicatorStyleBlack, UIScrollViewIndicatorStyleWhite
} NS_SWIFT_NAME(UIScrollView.IndicatorStyle);
typedef NS_ENUM(NSInteger, UIScrollViewKeyboardDismissMode) {
  UIScrollViewKeyboardDismissModeNone,
  UIScrollViewKeyboardDismissModeOnDrag,
  UIScrollViewKeyboardDismissModeInteractive,
  UIScrollViewKeyboardDismissModeOnDragWithAccessory,
  UIScrollViewKeyboardDismissModeInteractiveWithAccessory
} NS_SWIFT_NAME(UIScrollView.KeyboardDismissMode);
typedef NS_ENUM(NSInteger, UIScrollViewIndexDisplayMode) {
  UIScrollViewIndexDisplayModeAutomatic, UIScrollViewIndexDisplayModeAlwaysHidden
} NS_SWIFT_NAME(UIScrollView.IndexDisplayMode);
typedef NS_ENUM(NSInteger, UIScrollViewContentInsetAdjustmentBehavior) {
  UIScrollViewContentInsetAdjustmentAutomatic, UIScrollViewContentInsetAdjustmentScrollableAxes,
  UIScrollViewContentInsetAdjustmentNever, UIScrollViewContentInsetAdjustmentAlways
} NS_SWIFT_NAME(UIScrollView.ContentInsetAdjustmentBehavior);
UIKIT_EXTERN const UIScrollViewDecelerationRate UIScrollViewDecelerationRateNormal, UIScrollViewDecelerationRateFast;
// iOS 26: what the content looks like where it goes under a bar.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIScrollEdgeEffect.Style)
@interface UIScrollEdgeEffectStyle : NSObject
@property (class, nonatomic, readonly) UIScrollEdgeEffectStyle *automaticStyle NS_SWIFT_NAME(automatic);
@property (class, nonatomic, readonly) UIScrollEdgeEffectStyle *softStyle NS_SWIFT_NAME(soft);
@property (class, nonatomic, readonly) UIScrollEdgeEffectStyle *hardStyle NS_SWIFT_NAME(hard);
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIScrollEdgeEffect : NSObject
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic, strong) UIScrollEdgeEffectStyle *style;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIScrollView : UIView <NSCoding>
@property(nonatomic) CGPoint contentOffset;
@property(nonatomic) CGSize contentSize;
@property(nonatomic) UIEdgeInsets contentInset;
@property(nonatomic, readonly) UIEdgeInsets adjustedContentInset;
- (void)adjustedContentInsetDidChange;
@property(nonatomic) UIScrollViewContentInsetAdjustmentBehavior contentInsetAdjustmentBehavior;
@property(nonatomic) BOOL automaticallyAdjustsScrollIndicatorInsets;
@property(nonatomic, readonly, strong) UIScrollEdgeEffect *topEdgeEffect;
@property(nonatomic, readonly, strong) UIScrollEdgeEffect *leftEdgeEffect;
@property(nonatomic, readonly, strong) UIScrollEdgeEffect *bottomEdgeEffect;
@property(nonatomic, readonly, strong) UIScrollEdgeEffect *rightEdgeEffect;
@property(nonatomic, weak, nullable) id<UIScrollViewDelegate> delegate;
@property(nonatomic, getter=isDirectionalLockEnabled) BOOL directionalLockEnabled;
@property(nonatomic) BOOL bounces;
@property(nonatomic) BOOL alwaysBounceVertical;
@property(nonatomic) BOOL alwaysBounceHorizontal;
@property(nonatomic, getter=isPagingEnabled) BOOL pagingEnabled;
@property(nonatomic, getter=isScrollEnabled) BOOL scrollEnabled;
@property(nonatomic) BOOL showsVerticalScrollIndicator;
@property(nonatomic) BOOL showsHorizontalScrollIndicator;
@property(nonatomic) UIScrollViewIndicatorStyle indicatorStyle;
@property(nonatomic) UIEdgeInsets verticalScrollIndicatorInsets;
@property(nonatomic) UIEdgeInsets horizontalScrollIndicatorInsets;
@property(nonatomic) UIEdgeInsets scrollIndicatorInsets;
@property(nonatomic) UIScrollViewDecelerationRate decelerationRate;
@property(nonatomic) UIScrollViewIndexDisplayMode indexDisplayMode;
- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated;
- (void)scrollRectToVisible:(CGRect)rect animated:(BOOL)animated;
- (void)flashScrollIndicators;
@property(nonatomic, readonly, getter=isTracking) BOOL tracking;
@property(nonatomic, readonly, getter=isDragging) BOOL dragging;
@property(nonatomic, readonly, getter=isDecelerating) BOOL decelerating;
@property(nonatomic) BOOL delaysContentTouches;
@property(nonatomic) BOOL canCancelContentTouches;
- (BOOL)touchesShouldBegin:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event inContentView:(UIView *)view;
- (BOOL)touchesShouldCancelInContentView:(UIView *)view;
@property(nonatomic) CGFloat minimumZoomScale;
@property(nonatomic) CGFloat maximumZoomScale;
@property(nonatomic) CGFloat zoomScale;
- (void)setZoomScale:(CGFloat)scale animated:(BOOL)animated;
- (void)zoomToRect:(CGRect)rect animated:(BOOL)animated;
@property(nonatomic) BOOL bouncesZoom;
@property(nonatomic, readonly, getter=isZooming) BOOL zooming;
@property(nonatomic, readonly, getter=isZoomBouncing) BOOL zoomBouncing;
@property(nonatomic) BOOL scrollsToTop;
@property(nonatomic) BOOL transfersHorizontalScrollingToParent;
@property(nonatomic) BOOL transfersVerticalScrollingToParent;
@property(nonatomic, readonly) UIPanGestureRecognizer *panGestureRecognizer;
@property(nonatomic, readonly, nullable) UIPinchGestureRecognizer *pinchGestureRecognizer;
@property(nonatomic, readonly) UIGestureRecognizer *directionalPressGestureRecognizer;
@property(nonatomic) UIScrollViewKeyboardDismissMode keyboardDismissMode;
@property(nonatomic, strong, nullable) UIRefreshControl *refreshControl;
@end
@interface UIScrollView (UIConstraintBasedLayout)
@property(nonatomic, readonly, strong) UILayoutGuide *contentLayoutGuide;
@property(nonatomic, readonly, strong) UILayoutGuide *frameLayoutGuide;
@end
NS_SWIFT_UI_ACTOR
@protocol UIScrollViewDelegate <NSObject>
@optional
- (void)scrollViewDidScroll:(UIScrollView *)scrollView;
- (void)scrollViewDidZoom:(UIScrollView *)scrollView;
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView;
- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset;
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate;
- (void)scrollViewWillBeginDecelerating:(UIScrollView *)scrollView;
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView;
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView;
- (nullable UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView;
- (void)scrollViewWillBeginZooming:(UIScrollView *)scrollView withView:(nullable UIView *)view;
- (void)scrollViewDidEndZooming:(UIScrollView *)scrollView withView:(nullable UIView *)view atScale:(CGFloat)scale;
- (BOOL)scrollViewShouldScrollToTop:(UIScrollView *)scrollView;
- (void)scrollViewDidScrollToTop:(UIScrollView *)scrollView;
- (void)scrollViewDidChangeAdjustedContentInset:(UIScrollView *)scrollView;
@end
NS_ASSUME_NONNULL_END
#endif
