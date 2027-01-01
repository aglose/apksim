#ifndef APX_UIPRESENTATIONCONTROLLER_H
#define APX_UIPRESENTATIONCONTROLLER_H
#import <UIKit/UIViewController.h>
#import <UIKit/UIViewControllerTransitioning.h>
#import <UIKit/UIBarItem.h>
NS_ASSUME_NONNULL_BEGIN
@class UIPresentationController, UISheetPresentationController;
NS_SWIFT_UI_ACTOR
@protocol UIAdaptivePresentationControllerDelegate <NSObject>
@optional
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller;
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller
                                                               traitCollection:(UITraitCollection *)traitCollection;
- (nullable UIViewController *)presentationController:(UIPresentationController *)controller
    viewControllerForAdaptivePresentationStyle:(UIModalPresentationStyle)style;
- (BOOL)presentationControllerShouldDismiss:(UIPresentationController *)presentationController;
- (void)presentationControllerWillDismiss:(UIPresentationController *)presentationController;
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController;
- (void)presentationControllerDidAttemptToDismiss:(UIPresentationController *)presentationController NS_SWIFT_NAME(presentationControllerDidAttemptToDismiss(_:));
@end
NS_SWIFT_UI_ACTOR
@interface UIPresentationController : NSObject <UIContentContainer, UITraitEnvironment, UITraitChangeObservable>
@property(nonatomic, readonly) id<UITraitOverrides> traitOverrides NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) UITraitCollection *overrideTraitCollection;
@property (nonatomic, strong, readonly) UIViewController *presentingViewController;
@property (nonatomic, strong, readonly) UIViewController *presentedViewController;
@property (nonatomic, readonly) UIModalPresentationStyle presentationStyle;
@property (nonatomic, readonly) UIModalPresentationStyle adaptivePresentationStyle;
@property(nonatomic, readonly, strong, nullable) UIView *containerView;
@property (nonatomic, weak, nullable) id<UIAdaptivePresentationControllerDelegate> delegate;
- (instancetype)initWithPresentedViewController:(UIViewController *)presentedViewController
                       presentingViewController:(nullable UIViewController *)presentingViewController NS_DESIGNATED_INITIALIZER;
- (void)containerViewWillLayoutSubviews;
- (void)containerViewDidLayoutSubviews;
@property(nonatomic, readonly, nullable) UIView *presentedView;
@property (nonatomic, readonly) CGRect frameOfPresentedViewInContainerView;
@property (nonatomic, readonly) BOOL shouldPresentInFullscreen;
@property (nonatomic, readonly) BOOL shouldRemovePresentersView;
- (void)presentationTransitionWillBegin;
- (void)presentationTransitionDidEnd:(BOOL)completed;
- (void)dismissalTransitionWillBegin;
- (void)dismissalTransitionDidEnd:(BOOL)completed;
@end
typedef NS_OPTIONS(NSUInteger, UIPopoverArrowDirection) {
  UIPopoverArrowDirectionUp = 1 << 0, UIPopoverArrowDirectionDown = 1 << 1, UIPopoverArrowDirectionLeft = 1 << 2,
  UIPopoverArrowDirectionRight = 1 << 3, UIPopoverArrowDirectionAny = 15, UIPopoverArrowDirectionUnknown = NSUIntegerMax,
};
NS_SWIFT_UI_ACTOR
@protocol UIPopoverPresentationControllerDelegate <UIAdaptivePresentationControllerDelegate>
@optional
- (void)prepareForPopoverPresentation:(UIPopoverPresentationController *)popoverPresentationController;
- (void)popoverPresentationController:(UIPopoverPresentationController *)popoverPresentationController
          willRepositionPopoverToRect:(inout CGRect *)rect inView:(inout UIView *_Nonnull *_Nonnull)view;
@end
NS_SWIFT_UI_ACTOR
@protocol UIPopoverPresentationControllerSourceItem <NSObject>
@end
@interface UIView (UIPopoverPresentationControllerSourceItem) <UIPopoverPresentationControllerSourceItem>
@end
@interface UIBarButtonItem (UIPopoverPresentationControllerSourceItem) <UIPopoverPresentationControllerSourceItem>
@end
@protocol UIPopoverBackgroundViewMethods;
NS_SWIFT_UI_ACTOR
@interface UIPopoverPresentationController : UIPresentationController
@property (nonatomic, weak, nullable) id<UIPopoverPresentationControllerDelegate> delegate;
@property (nonatomic) UIPopoverArrowDirection permittedArrowDirections;
@property(nonatomic, strong, nullable) UIView *sourceView;
@property (nonatomic, strong, nullable) id<UIPopoverPresentationControllerSourceItem> sourceItem;
@property (nonatomic) CGRect sourceRect;
@property (nonatomic) BOOL canOverlapSourceViewRect;
@property(nonatomic, strong, nullable) UIBarButtonItem *barButtonItem NS_SWIFT_NAME(barButtonItem);
@property (nonatomic, readonly) UIPopoverArrowDirection arrowDirection;
@property(nonatomic, copy, nullable) NSArray<UIView *> *passthroughViews;
@property(nonatomic, copy, nullable) UIColor *backgroundColor;
@property (nonatomic) UIEdgeInsets popoverLayoutMargins;
@property (nonatomic, strong, nullable) Class<UIPopoverBackgroundViewMethods> popoverBackgroundViewClass;
@end
typedef NSString *UISheetPresentationControllerDetentIdentifier NS_TYPED_EXTENSIBLE_ENUM
    NS_SWIFT_NAME(UISheetPresentationControllerDetent.Identifier);
UIKIT_EXTERN UISheetPresentationControllerDetentIdentifier const UISheetPresentationControllerDetentIdentifierMedium,
    UISheetPresentationControllerDetentIdentifierLarge;
// What a custom detent answers to be left out.
UIKIT_EXTERN const CGFloat UISheetPresentationControllerDetentInactive NS_REFINED_FOR_SWIFT;
UIKIT_EXTERN const CGFloat UISheetPresentationControllerAutomaticDimension NS_SWIFT_NAME(UISheetPresentationController.automaticDimension);
NS_SWIFT_UI_ACTOR
@protocol UISheetPresentationControllerDetentResolutionContext <NSObject>
@property (nonatomic, readonly) UITraitCollection *containerTraitCollection;
@property (nonatomic, readonly) CGFloat maximumDetentValue;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UISheetPresentationController.Detent)
@interface UISheetPresentationControllerDetent : NSObject
+ (instancetype)mediumDetent NS_SWIFT_NAME(medium());
+ (instancetype)largeDetent NS_SWIFT_NAME(large());
+ (instancetype)customDetentWithIdentifier:(nullable UISheetPresentationControllerDetentIdentifier)identifier
    resolver:(CGFloat (^)(id<UISheetPresentationControllerDetentResolutionContext> context))resolver NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) UISheetPresentationControllerDetentIdentifier identifier;
@end
NS_SWIFT_UI_ACTOR
@protocol UISheetPresentationControllerDelegate <UIAdaptivePresentationControllerDelegate>
@optional
- (void)sheetPresentationControllerDidChangeSelectedDetentIdentifier:(UISheetPresentationController *)sheet;
@end
NS_SWIFT_UI_ACTOR
@interface UISheetPresentationController : UIPresentationController
@property (nonatomic, weak, nullable) id<UISheetPresentationControllerDelegate> delegate;
@property(nonatomic, strong, nullable) UIView *sourceView;
@property (nonatomic) BOOL prefersEdgeAttachedInCompactHeight;
@property (nonatomic) BOOL widthFollowsPreferredContentSizeWhenEdgeAttached;
@property (nonatomic) BOOL prefersGrabberVisible;
@property (nonatomic) BOOL prefersScrollingExpandsWhenScrolledToEdge;
@property (nonatomic) BOOL prefersPageSizing;
@property (nonatomic) CGFloat preferredCornerRadius NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy) NSArray<UISheetPresentationControllerDetent *> *detents;
@property (nonatomic, copy, nullable) UISheetPresentationControllerDetentIdentifier selectedDetentIdentifier;
@property (nonatomic, copy, nullable) UISheetPresentationControllerDetentIdentifier largestUndimmedDetentIdentifier;
- (void)animateChanges:(void(NS_NOESCAPE ^)(void))changes;
- (void)invalidateDetents;
@end
NS_ASSUME_NONNULL_END
#endif
