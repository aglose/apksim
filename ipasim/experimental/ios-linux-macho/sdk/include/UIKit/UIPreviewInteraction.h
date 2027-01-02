// What a firm press on a screen that measures force did. No device here has such a screen, and forceTouchCapability says so.
#ifndef APX_UIPREVIEWINTERACTION_H
#define APX_UIPREVIEWINTERACTION_H
#import <UIKit/UIGestureRecognizer.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIPreviewInteraction, UIPreviewAction;
NS_SWIFT_UI_ACTOR
@protocol UIPreviewInteractionDelegate <NSObject>
- (void)previewInteraction:(UIPreviewInteraction *)previewInteraction didUpdatePreviewTransition:(CGFloat)transitionProgress ended:(BOOL)ended;
- (void)previewInteractionDidCancel:(UIPreviewInteraction *)previewInteraction;
@optional
- (BOOL)previewInteractionShouldBegin:(UIPreviewInteraction *)previewInteraction;
- (void)previewInteraction:(UIPreviewInteraction *)previewInteraction didUpdateCommitTransition:(CGFloat)transitionProgress ended:(BOOL)ended;
@end
NS_SWIFT_UI_ACTOR
@interface UIPreviewInteraction : NSObject
- (instancetype)initWithView:(UIView *)view NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, weak) UIView *view;
@property (nonatomic, nullable, weak) id<UIPreviewInteractionDelegate> delegate;
- (CGPoint)locationInCoordinateSpace:(nullable id<UICoordinateSpace>)coordinateSpace;
- (void)cancelInteraction;
@end

typedef NS_ENUM(NSInteger, UIPreviewActionStyle) {
  UIPreviewActionStyleDefault, UIPreviewActionStyleSelected, UIPreviewActionStyleDestructive
} NS_SWIFT_NAME(UIPreviewAction.Style);
NS_SWIFT_UI_ACTOR
@protocol UIPreviewActionItem <NSObject>
@property (nonatomic, copy, readonly) NSString *title;
@end
NS_SWIFT_UI_ACTOR
@interface UIPreviewAction : NSObject <NSCopying, UIPreviewActionItem>
@property (nonatomic, copy, readonly) void (^handler)(id<UIPreviewActionItem> action, UIViewController *previewViewController);
+ (instancetype)actionWithTitle:(NSString *)title
                          style:(UIPreviewActionStyle)style
                        handler:(void (^)(UIPreviewAction *action, UIViewController *previewViewController))handler;
@end
NS_SWIFT_UI_ACTOR
@interface UIPreviewActionGroup : NSObject <NSCopying, UIPreviewActionItem>
+ (instancetype)actionGroupWithTitle:(NSString *)title style:(UIPreviewActionStyle)style actions:(NSArray<UIPreviewAction *> *)actions;
@end

@protocol UIViewControllerPreviewingDelegate;
NS_SWIFT_UI_ACTOR
@protocol UIViewControllerPreviewing <NSObject>
@property (nonatomic, readonly) UIGestureRecognizer *previewingGestureRecognizerForFailureRelationship;
@property (nonatomic, readonly) id<UIViewControllerPreviewingDelegate> delegate;
@property (nonatomic, readonly) UIView *sourceView;
@property (nonatomic) CGRect sourceRect;
@end
NS_SWIFT_UI_ACTOR
@protocol UIViewControllerPreviewingDelegate <NSObject>
- (nullable UIViewController *)previewingContext:(id<UIViewControllerPreviewing>)previewingContext viewControllerForLocation:(CGPoint)location;
- (void)previewingContext:(id<UIViewControllerPreviewing>)previewingContext commitViewController:(UIViewController *)viewControllerToCommit;
@end
@interface UIViewController (UIViewControllerPreviewing)
@property (nonatomic, readonly) NSArray<id<UIPreviewActionItem>> *previewActionItems;
- (id<UIViewControllerPreviewing>)registerForPreviewingWithDelegate:(id<UIViewControllerPreviewingDelegate>)delegate
                                                         sourceView:(UIView *)sourceView NS_SWIFT_NAME(registerForPreviewing(with:sourceView:));
- (void)unregisterForPreviewingWithContext:(id<UIViewControllerPreviewing>)previewing
    NS_SWIFT_NAME(unregisterForPreviewing(withContext:));
@end
NS_ASSUME_NONNULL_END
#endif
