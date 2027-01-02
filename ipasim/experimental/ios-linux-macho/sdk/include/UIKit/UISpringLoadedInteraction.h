// Something that a drag which rests on it opens.
#ifndef APX_UISPRINGLOADEDINTERACTION_H
#define APX_UISPRINGLOADEDINTERACTION_H
#import <UIKit/UIButton.h>
#import <UIKit/UICollectionView.h>
#import <UIKit/UIInteraction.h>
#import <UIKit/UISegmentedControl.h>
#import <UIKit/UITabBar.h>
#import <UIKit/UITableView.h>
NS_ASSUME_NONNULL_BEGIN
@class UISpringLoadedInteraction;
typedef NS_ENUM(NSInteger, UISpringLoadedInteractionEffectState) {
  UISpringLoadedInteractionEffectStateInactive, UISpringLoadedInteractionEffectStatePossible,
  UISpringLoadedInteractionEffectStateActivating, UISpringLoadedInteractionEffectStateActivated
};
NS_SWIFT_UI_ACTOR
@protocol UISpringLoadedInteractionContext <NSObject>
@property (nonatomic, readonly) UISpringLoadedInteractionEffectState state;
@property (nonatomic, strong, nullable) UIView *targetView;
@property (nonatomic, strong, nullable) id targetItem;
- (CGPoint)locationInView:(nullable UIView *)view;
@end
NS_SWIFT_UI_ACTOR
@protocol UISpringLoadedInteractionBehavior <NSObject>
- (BOOL)shouldAllowInteraction:(UISpringLoadedInteraction *)interaction withContext:(id<UISpringLoadedInteractionContext>)context;
@optional
- (void)interactionDidFinish:(UISpringLoadedInteraction *)interaction;
@end
NS_SWIFT_UI_ACTOR
@protocol UISpringLoadedInteractionEffect <NSObject>
- (void)interaction:(UISpringLoadedInteraction *)interaction didChangeWithContext:(id<UISpringLoadedInteractionContext>)context;
@end
NS_SWIFT_UI_ACTOR
@interface UISpringLoadedInteraction : NSObject <UIInteraction>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithInteractionBehavior:(nullable id<UISpringLoadedInteractionBehavior>)interactionBehavior
                          interactionEffect:(nullable id<UISpringLoadedInteractionEffect>)interactionEffect
                          activationHandler:(void (^)(UISpringLoadedInteraction *interaction, id<UISpringLoadedInteractionContext> context))handler
    NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithActivationHandler:(void (^)(UISpringLoadedInteraction *interaction, id<UISpringLoadedInteractionContext> context))handler;
@property (nonatomic, strong, readonly) id<UISpringLoadedInteractionBehavior> interactionBehavior;
@property (nonatomic, strong, readonly) id<UISpringLoadedInteractionEffect> interactionEffect;
@end
NS_SWIFT_UI_ACTOR
@protocol UISpringLoadedInteractionSupporting <NSObject>
@property (nonatomic, assign, getter=isSpringLoaded) BOOL springLoaded;
@end
@interface UIButton (UISpringLoadedInteraction) <UISpringLoadedInteractionSupporting>
@end
@interface UISegmentedControl (UISpringLoadedInteraction) <UISpringLoadedInteractionSupporting>
@end
@interface UITabBar (UISpringLoadedInteraction) <UISpringLoadedInteractionSupporting>
@end
@interface UITableView (UISpringLoadedInteraction) <UISpringLoadedInteractionSupporting>
@end
@interface UICollectionView (UISpringLoadedInteraction) <UISpringLoadedInteractionSupporting>
@end
NS_ASSUME_NONNULL_END
#endif
