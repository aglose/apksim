#ifndef APX_UIFOCUS_H
#define APX_UIFOCUS_H
#import <UIKit/UIView.h>
#import <UIKit/UIViewController.h>
#import <UIKit/UIPresentationController.h>
#import <UIKit/UILayoutGuide.h>
#import <UIKit/UIBezierPath.h>
NS_ASSUME_NONNULL_BEGIN
// Focus follows the Tab and arrow keys of an iPad's keyboard. An iPhone has no focus system.
@class UIFocusSystem, UIFocusUpdateContext, UIFocusAnimationCoordinator, UIFocusEffect, UIFocusMovementHint;
@protocol UIFocusItem, UIFocusItemContainer;
typedef NSString *UIFocusSoundIdentifier NS_TYPED_EXTENSIBLE_ENUM;
UIKIT_EXTERN UIFocusSoundIdentifier const UIFocusSoundIdentifierNone, UIFocusSoundIdentifierDefault;
typedef NS_OPTIONS(NSUInteger, UIFocusHeading) {
  UIFocusHeadingNone = 0, UIFocusHeadingUp = 1 << 0, UIFocusHeadingDown = 1 << 1, UIFocusHeadingLeft = 1 << 2, UIFocusHeadingRight = 1 << 3,
  UIFocusHeadingNext = 1 << 4, UIFocusHeadingPrevious = 1 << 5, UIFocusHeadingFirst = 1 << 8, UIFocusHeadingLast = 1 << 9,
};
typedef NSInteger UIFocusGroupPriority NS_TYPED_EXTENSIBLE_ENUM;
static const UIFocusGroupPriority UIFocusGroupPriorityIgnored = 0, UIFocusGroupPriorityPreviouslyFocused = 1000,
                                  UIFocusGroupPriorityPrioritized = 2000, UIFocusGroupPriorityCurrentlyFocused = NSIntegerMax;
typedef NS_ENUM(NSInteger, UIFocusItemDeferralMode) {
  UIFocusItemDeferralModeAutomatic, UIFocusItemDeferralModeAlways, UIFocusItemDeferralModeNever,
};
NS_SWIFT_UI_ACTOR
@protocol UIFocusEnvironment <NSObject>
@property (nonatomic, copy, readonly) NSArray<id<UIFocusEnvironment>> *preferredFocusEnvironments;
@property (nonatomic, weak, readonly, nullable) id<UIFocusEnvironment> parentFocusEnvironment NS_SWIFT_NAME(parentFocusEnvironment);  // Swift would shorten it to `parent`
@property (nonatomic, strong, readonly, nullable) id<UIFocusItemContainer> focusItemContainer;
- (void)setNeedsFocusUpdate;
- (void)updateFocusIfNeeded;
- (BOOL)shouldUpdateFocusInContext:(UIFocusUpdateContext *)context;
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator;
@optional
@property (nonatomic, copy, readonly, nullable) NSString *focusGroupIdentifier;
@property (nonatomic, weak, readonly, nullable) UIView *preferredFocusedView;
- (nullable UIFocusSoundIdentifier)soundIdentifierForFocusUpdateInContext:(UIFocusUpdateContext *)context;
@end
NS_SWIFT_UI_ACTOR
@protocol UIFocusItem <UIFocusEnvironment>
@property (nonatomic, readonly) BOOL canBecomeFocused;
@property (nonatomic, readonly) CGRect frame;
@optional
@property (nonatomic, copy, readonly, nullable) UIFocusEffect *focusEffect;
@property (nonatomic, readonly) UIFocusGroupPriority focusGroupPriority;
@property (nonatomic, readonly) BOOL isTransparentFocusItem;
@property (nonatomic, readonly) UIFocusItemDeferralMode focusItemDeferralMode;
- (void)didHintFocusMovement:(UIFocusMovementHint *)hint;
@end
NS_SWIFT_UI_ACTOR
@protocol UIFocusItemContainer <NSObject>
@property (nonatomic, strong, readonly) id<UICoordinateSpace> coordinateSpace;
- (NSArray<id<UIFocusItem>> *)focusItemsInRect:(CGRect)rect;
@end
NS_SWIFT_UI_ACTOR
@protocol UIFocusItemScrollableContainer <UIFocusItemContainer>
@property (nonatomic, readwrite) CGPoint contentOffset;
@property (nonatomic, readonly) CGSize contentSize, visibleSize;
@end
NS_SWIFT_UI_ACTOR
@protocol UIFocusAnimationContext <NSObject>
@property (nonatomic, readonly) NSTimeInterval duration;
@end

UIKIT_EXTERN NSNotificationName const UIFocusDidUpdateNotification, UIFocusMovementDidFailNotification;
UIKIT_EXTERN NSString *const UIFocusUpdateContextKey, *const UIFocusUpdateAnimationCoordinatorKey;
NS_SWIFT_UI_ACTOR
@interface UIFocusSystem : NSObject
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, weak, readonly, nullable) id<UIFocusItem> focusedItem;
+ (nullable UIFocusSystem *)focusSystemForEnvironment:(id<UIFocusEnvironment>)environment;
- (void)requestFocusUpdateToEnvironment:(id<UIFocusEnvironment>)environment;
- (void)updateFocusIfNeeded;
+ (void)registerURL:(NSURL *)soundFileURL forSoundIdentifier:(UIFocusSoundIdentifier)identifier;
@end
NS_SWIFT_UI_ACTOR
@interface UIFocusUpdateContext : NSObject
@property (nonatomic, weak, readonly, nullable) id<UIFocusItem> previouslyFocusedItem, nextFocusedItem;
@property (nonatomic, weak, readonly, nullable) UIView *previouslyFocusedView, *nextFocusedView;
@property (nonatomic, assign, readonly) UIFocusHeading focusHeading;
@end
NS_SWIFT_UI_ACTOR
@interface UITableViewFocusUpdateContext : UIFocusUpdateContext
@property (nonatomic, strong, readonly, nullable) NSIndexPath *previouslyFocusedIndexPath, *nextFocusedIndexPath;
@end
NS_SWIFT_UI_ACTOR
@interface UICollectionViewFocusUpdateContext : UIFocusUpdateContext
@property (nonatomic, strong, readonly, nullable) NSIndexPath *previouslyFocusedIndexPath, *nextFocusedIndexPath;
@end
NS_SWIFT_UI_ACTOR
@interface UIFocusAnimationCoordinator : NSObject
- (void)addCoordinatedAnimations:(nullable void (^)(void))animations completion:(nullable void (^)(void))completion;
- (void)addCoordinatedFocusingAnimations:(nullable void (^)(id<UIFocusAnimationContext> animationContext))animations
                              completion:(nullable void (^)(void))completion;
- (void)addCoordinatedUnfocusingAnimations:(nullable void (^)(id<UIFocusAnimationContext> animationContext))animations
                                completion:(nullable void (^)(void))completion;
@end
NS_SWIFT_UI_ACTOR
@interface UIFocusGuide : UILayoutGuide
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, copy, null_resettable) NSArray<id<UIFocusEnvironment>> *preferredFocusEnvironments;
@property (nonatomic, weak, nullable) UIView *preferredFocusedView;
@end

NS_SWIFT_UI_ACTOR
@interface UIFocusEffect : NSObject <NSCopying>
+ (instancetype)effect;
@end
typedef NS_ENUM(NSInteger, UIFocusHaloEffectPosition) {
  UIFocusHaloEffectPositionAutomatic, UIFocusHaloEffectPositionOutside, UIFocusHaloEffectPositionInside,
} NS_SWIFT_NAME(UIFocusHaloEffect.Position);
NS_SWIFT_UI_ACTOR
@interface UIFocusHaloEffect : UIFocusEffect
+ (instancetype)effectWithRect:(CGRect)rect;
+ (instancetype)effectWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius curve:(CALayerCornerCurve)curve;
+ (instancetype)effectWithPath:(UIBezierPath *)bezierPath;
@property (nonatomic, weak, nullable) UIView *containerView, *referenceView;
@property (nonatomic) UIFocusHaloEffectPosition position;
@end
// Of a remote control's touch surface, which no keyboard has: nothing makes one here.
NS_SWIFT_UI_ACTOR
@interface UIFocusMovementHint : NSObject <NSCopying>
@property (nonatomic, readonly) CGVector movementDirection, rotation, translation;
@property (nonatomic, readonly) CATransform3D perspectiveTransform, interactionTransform;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@protocol UIFocusDebuggerOutput <NSObject>
@end
NS_SWIFT_UI_ACTOR
@interface UIFocusDebugger : NSObject
+ (id<UIFocusDebuggerOutput>)help;
+ (id<UIFocusDebuggerOutput>)status;
+ (id<UIFocusDebuggerOutput>)checkFocusabilityForItem:(id<UIFocusItem>)item;
+ (id<UIFocusDebuggerOutput>)focusGroupsForEnvironment:(id<UIFocusEnvironment>)environment;
+ (id<UIFocusDebuggerOutput>)preferredFocusEnvironmentsForEnvironment:(id<UIFocusEnvironment>)environment;
+ (id<UIFocusDebuggerOutput>)simulateFocusUpdateRequestFromEnvironment:(id<UIFocusEnvironment>)environment;
@end

@interface UIView (UIFocus) <UIFocusItem, UIFocusItemContainer>
@property (nonatomic, readonly) BOOL canBecomeFocused;
@property (readonly, nonatomic, getter=isFocused) BOOL focused;
@property (nonatomic, readwrite, copy, nullable) NSString *focusGroupIdentifier;
@property (nonatomic, readwrite) UIFocusGroupPriority focusGroupPriority;
@property (nonatomic, readwrite, copy, nullable) UIFocusEffect *focusEffect;
@end
@interface UIViewController (UIFocus) <UIFocusEnvironment>
@property (nonatomic, copy, nullable) NSString *focusGroupIdentifier;
@property (nonatomic) BOOL restoresFocusAfterTransition;
@end
@interface UIPresentationController (UIFocus) <UIFocusEnvironment>
@end
NS_ASSUME_NONNULL_END
#endif
