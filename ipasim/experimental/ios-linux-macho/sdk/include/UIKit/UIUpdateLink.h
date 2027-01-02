// Taking part in the updates of the interface: actions at its phases, from the events to the commit.
#ifndef UIUPDATELINK_H
#define UIUPDATELINK_H
#import <QuartzCore/CADisplayLink.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIWindowScene;

NS_SWIFT_UI_ACTOR
@interface UIUpdateActionPhase : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property(class, nonatomic, readonly) UIUpdateActionPhase *afterUpdateScheduled;
@property(class, nonatomic, readonly) UIUpdateActionPhase *beforeEventDispatch;
@property(class, nonatomic, readonly) UIUpdateActionPhase *afterEventDispatch;
@property(class, nonatomic, readonly) UIUpdateActionPhase *beforeCADisplayLinkDispatch;
@property(class, nonatomic, readonly) UIUpdateActionPhase *afterCADisplayLinkDispatch;
@property(class, nonatomic, readonly) UIUpdateActionPhase *beforeCATransactionCommit;
@property(class, nonatomic, readonly) UIUpdateActionPhase *afterCATransactionCommit;
@property(class, nonatomic, readonly) UIUpdateActionPhase *beforeLowLatencyEventDispatch;
@property(class, nonatomic, readonly) UIUpdateActionPhase *afterLowLatencyEventDispatch;
@property(class, nonatomic, readonly) UIUpdateActionPhase *beforeLowLatencyCATransactionCommit;
@property(class, nonatomic, readonly) UIUpdateActionPhase *afterLowLatencyCATransactionCommit;
@property(class, nonatomic, readonly) UIUpdateActionPhase *afterUpdateComplete;
@end

NS_SWIFT_UI_ACTOR
@interface UIUpdateInfo : NSObject
+ (nullable instancetype)currentUpdateInfoForWindowScene:(UIWindowScene *)windowScene NS_SWIFT_NAME(current(for:));
+ (nullable instancetype)currentUpdateInfoForView:(UIView *)view NS_SWIFT_NAME(current(for:));
@property(nonatomic, readonly) NSTimeInterval modelTime;
@property(nonatomic, readonly) NSTimeInterval completionDeadlineTime;
@property(nonatomic, readonly) NSTimeInterval estimatedPresentationTime;
@property(nonatomic, readonly, getter=isImmediatePresentationExpected) BOOL immediatePresentationExpected;
@property(nonatomic, readonly, getter=isLowLatencyEventDispatchConfirmed) BOOL lowLatencyEventDispatchConfirmed;
@property(nonatomic, readonly, getter=isPerformingLowLatencyPhases) BOOL performingLowLatencyPhases;
@end

NS_SWIFT_UI_ACTOR
@interface UIUpdateLink : NSObject
+ (UIUpdateLink *)updateLinkForWindowScene:(UIWindowScene *)windowScene;
+ (UIUpdateLink *)updateLinkForWindowScene:(UIWindowScene *)windowScene
                             actionHandler:(void (^)(UIUpdateLink *updateLink, UIUpdateInfo *updateInfo))handler;
+ (UIUpdateLink *)updateLinkForWindowScene:(UIWindowScene *)windowScene actionTarget:(id)target selector:(SEL)selector;
+ (UIUpdateLink *)updateLinkForView:(UIView *)view;
+ (UIUpdateLink *)updateLinkForView:(UIView *)view actionHandler:(void (^)(UIUpdateLink *updateLink, UIUpdateInfo *updateInfo))handler;
+ (UIUpdateLink *)updateLinkForView:(UIView *)view actionTarget:(id)target selector:(SEL)selector;
- (instancetype)init NS_UNAVAILABLE;
- (void)addActionToPhase:(UIUpdateActionPhase *)phase
                 handler:(void (^)(UIUpdateLink *updateLink, UIUpdateInfo *updateInfo))handler NS_SWIFT_NAME(addAction(to:handler:));
- (void)addActionToPhase:(UIUpdateActionPhase *)phase target:(id)target selector:(SEL)selector NS_SWIFT_NAME(addAction(to:target:selector:));
// At the phase before the display links.
- (void)addActionWithHandler:(void (^)(UIUpdateLink *updateLink, UIUpdateInfo *updateInfo))handler NS_SWIFT_NAME(addAction(handler:));
- (void)addActionWithTarget:(id)target selector:(SEL)selector NS_SWIFT_NAME(addAction(target:selector:));
- (nullable UIUpdateInfo *)currentUpdateInfo;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic) BOOL requiresContinuousUpdates;
@property(nonatomic) BOOL wantsLowLatencyEventDispatch;
@property(nonatomic) BOOL wantsImmediatePresentation;
@property(nonatomic) CAFrameRateRange preferredFrameRateRange;
@end
NS_ASSUME_NONNULL_END
#endif
