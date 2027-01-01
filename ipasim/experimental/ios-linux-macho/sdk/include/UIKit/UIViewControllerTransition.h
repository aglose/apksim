#ifndef APX_UIVIEWCONTROLLERTRANSITION_H
#define APX_UIVIEWCONTROLLERTRANSITION_H
#import <UIKit/UIViewController.h>
// iOS 18: how a controller comes when it is pushed or presented, from Apple's public documentation.
NS_ASSUME_NONNULL_BEGIN
@class UIBarButtonItem, UIBlurEffect, UIColor, UIZoomTransitionOptions, UIViewControllerTransition;
NS_SWIFT_NAME(UIZoomTransitionOptions.AlignmentRectContext) NS_SWIFT_UI_ACTOR
@interface UIZoomTransitionAlignmentRectContext : NSObject
@property(nonatomic, readonly) UIView *sourceView;
@property(nonatomic, readonly) UIViewController *zoomedViewController;
@end
NS_SWIFT_NAME(UIZoomTransitionOptions.InteractionContext) NS_SWIFT_UI_ACTOR
@interface UIZoomTransitionInteractionContext : NSObject
@property(nonatomic, readonly) CGPoint location;
@property(nonatomic, readonly) CGVector velocity;
@property(nonatomic, readonly) BOOL willBegin;
@end
NS_SWIFT_NAME(UIViewControllerTransition.ZoomSourceViewProviderContext) NS_SWIFT_UI_ACTOR
@interface UIZoomTransitionSourceViewProviderContext : NSObject
@property(nonatomic, readonly) UIViewController *sourceViewController;
@property(nonatomic, readonly) UIViewController *zoomedViewController;
@end
NS_SWIFT_NAME(UIViewControllerTransition.ZoomOptions) NS_SWIFT_UI_ACTOR
@interface UIZoomTransitionOptions : NSObject <NSCopying>
@property(nonatomic, copy, nullable) BOOL (^interactiveDismissShouldBegin)(UIZoomTransitionInteractionContext *context);
// CGRectNull: the whole view. Swift says it with nil (overlays/UIKit/Controllers.swift).
@property(nonatomic, copy, nullable) CGRect (^alignmentRectProvider)(UIZoomTransitionAlignmentRectContext *context) NS_REFINED_FOR_SWIFT;
@property(nonatomic, strong, nullable) UIColor *dimmingColor;
@property(nonatomic, copy, nullable) UIBlurEffect *dimmingVisualEffect;
@end
NS_SWIFT_NAME(UIViewController.Transition) NS_SWIFT_UI_ACTOR
@interface UIViewControllerTransition : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
+ (instancetype)zoomWithOptions:(nullable UIZoomTransitionOptions *)options
             sourceViewProvider:(UIView *_Nullable (^)(UIZoomTransitionSourceViewProviderContext *context))sourceViewProvider NS_SWIFT_NAME(zoom(options:sourceViewProvider:));
+ (instancetype)zoomWithOptions:(nullable UIZoomTransitionOptions *)options
    sourceBarButtonItemProvider:(UIBarButtonItem *_Nullable (^)(UIZoomTransitionSourceViewProviderContext *context))sourceBarButtonItemProvider NS_SWIFT_NAME(zoom(options:sourceBarButtonItemProvider:));
+ (instancetype)coverVerticalTransition NS_REFINED_FOR_SWIFT;
+ (instancetype)flipHorizontalTransition NS_REFINED_FOR_SWIFT;
+ (instancetype)crossDissolveTransition NS_REFINED_FOR_SWIFT;
+ (instancetype)partialCurlTransition NS_REFINED_FOR_SWIFT;
@end
@interface UIViewController (UIViewControllerTransition)
@property(nonatomic, strong, nullable) UIViewControllerTransition *preferredTransition;
@end
NS_ASSUME_NONNULL_END
#endif
