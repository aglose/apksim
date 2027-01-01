#ifndef APX_UIPOINTERINTERACTION_H
#define APX_UIPOINTERINTERACTION_H
#import <UIKit/UICommand.h>
#import <UIKit/UIButton.h>
#import <UIKit/UIHoverStyle.h>
#import <UIKit/UIInteraction.h>
#import <UIKit/UIScene.h>
#import <UIKit/UITargetedPreview.h>
NS_ASSUME_NONNULL_BEGIN
@class UIPointerInteraction;
typedef NS_ENUM(NSInteger, UIPointerEffectTintMode) {
  UIPointerEffectTintModeNone, UIPointerEffectTintModeOverlay, UIPointerEffectTintModeUnderlay
} NS_REFINED_FOR_SWIFT;
typedef struct {
  CGFloat offset, angle;
} UIPointerAccessoryPosition NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionTop NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionTopRight NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionRight NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionBottomRight NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionBottom NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionBottomLeft NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionLeft NS_REFINED_FOR_SWIFT;
FOUNDATION_EXPORT const UIPointerAccessoryPosition UIPointerAccessoryPositionTopLeft NS_REFINED_FOR_SWIFT;

NS_REFINED_FOR_SWIFT
@interface UIPointerEffect : NSObject <UIHoverEffect>
+ (instancetype)effectWithPreview:(UITargetedPreview *)preview;
@property (nonatomic, copy, readonly) UITargetedPreview *preview;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_REFINED_FOR_SWIFT
@interface UIPointerHighlightEffect : UIPointerEffect
@end
NS_REFINED_FOR_SWIFT
@interface UIPointerLiftEffect : UIPointerEffect
@end
NS_REFINED_FOR_SWIFT
@interface UIPointerHoverEffect : UIPointerEffect
@property (nonatomic) UIPointerEffectTintMode preferredTintMode;
@property (nonatomic) BOOL prefersShadow, prefersScaledContent;
@end

NS_REFINED_FOR_SWIFT
@interface UIPointerShape : NSObject <NSCopying>
+ (instancetype)shapeWithPath:(UIBezierPath *)path;
+ (instancetype)shapeWithRoundedRect:(CGRect)rect;
+ (instancetype)shapeWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius;
+ (instancetype)beamWithPreferredLength:(CGFloat)length axis:(UIAxis)axis;
// not public: what overlays/UIKit/Pointers.swift makes the enumeration from
@property (nonatomic, readonly, nullable) UIBezierPath *_apxPath;
@property (nonatomic, readonly) CGRect _apxRect;
@property (nonatomic, readonly) CGFloat _apxRadius, _apxLength;
@property (nonatomic, readonly) UIAxis _apxAxis;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_SWIFT_UI_ACTOR
@interface UIPointerAccessory : NSObject <NSCopying>
+ (instancetype)accessoryWithShape:(UIPointerShape *)shape position:(UIPointerAccessoryPosition)position NS_REFINED_FOR_SWIFT;
+ (instancetype)arrowAccessoryWithPosition:(UIPointerAccessoryPosition)position NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy, readonly) UIPointerShape *shape NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) UIPointerAccessoryPosition position;
@property (nonatomic) BOOL orientationMatchesAngle;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_SWIFT_UI_ACTOR
@interface UIPointerStyle : UIHoverStyle
+ (instancetype)styleWithEffect:(UIPointerEffect *)effect shape:(nullable UIPointerShape *)shape NS_REFINED_FOR_SWIFT;
+ (instancetype)styleWithShape:(UIPointerShape *)shape constrainedAxes:(UIAxis)axes NS_REFINED_FOR_SWIFT;
+ (instancetype)hiddenPointerStyle NS_SWIFT_NAME(hidden());
+ (instancetype)systemPointerStyle NS_SWIFT_NAME(system());
@property (nonatomic, copy) NSArray<UIPointerAccessory *> *accessories;
@end

NS_SWIFT_UI_ACTOR
@interface UIPointerRegion : NSObject <NSCopying>
+ (instancetype)regionWithRect:(CGRect)rect identifier:(nullable id<NSObject>)identifier NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) CGRect rect;
@property (nonatomic, readonly, nullable) id<NSObject> identifier NS_REFINED_FOR_SWIFT;
@property (nonatomic) UIAxis latchingAxes;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIPointerRegionRequest : NSObject
@property (nonatomic, readonly) CGPoint location;
@property (nonatomic, readonly) UIKeyModifierFlags modifiers;
@end

NS_SWIFT_UI_ACTOR
@protocol UIPointerInteractionAnimating <NSObject>
- (void)addAnimations:(void (^)(void))animations;
- (void)addCompletion:(void (^)(BOOL finished))completion;
@end
NS_SWIFT_UI_ACTOR
@protocol UIPointerInteractionDelegate <NSObject>
@optional
- (nullable UIPointerRegion *)pointerInteraction:(UIPointerInteraction *)interaction regionForRequest:(UIPointerRegionRequest *)request
                                   defaultRegion:(UIPointerRegion *)defaultRegion;
- (nullable UIPointerStyle *)pointerInteraction:(UIPointerInteraction *)interaction styleForRegion:(UIPointerRegion *)region;
- (void)pointerInteraction:(UIPointerInteraction *)interaction willEnterRegion:(UIPointerRegion *)region animator:(id<UIPointerInteractionAnimating>)animator
    NS_SWIFT_NAME(pointerInteraction(_:willEnter:animator:));
- (void)pointerInteraction:(UIPointerInteraction *)interaction willExitRegion:(UIPointerRegion *)region animator:(id<UIPointerInteractionAnimating>)animator
    NS_SWIFT_NAME(pointerInteraction(_:willExit:animator:));
@end
NS_SWIFT_UI_ACTOR
@interface UIPointerInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(nullable id<UIPointerInteractionDelegate>)delegate NS_DESIGNATED_INITIALIZER;
@property (nonatomic, weak, readonly, nullable) id<UIPointerInteractionDelegate> delegate;
@property (nonatomic, getter=isEnabled) BOOL enabled;
- (void)invalidate;
@end

typedef UIPointerStyle *_Nullable (^UIButtonPointerStyleProvider)(UIButton *button, UIPointerEffect *proposedEffect, UIPointerShape *proposedShape);
@interface UIButton (UIPointerInteraction)
@property (nonatomic, copy, nullable) UIButtonPointerStyleProvider pointerStyleProvider NS_REFINED_FOR_SWIFT;
@end

NS_SWIFT_UI_ACTOR
@interface UIPointerLockState : NSObject
@property (nonatomic, readonly, getter=isLocked) BOOL locked;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
FOUNDATION_EXPORT NSNotificationName const UIPointerLockStateDidChangeNotification NS_SWIFT_NAME(UIPointerLockState.didChangeNotification);
FOUNDATION_EXPORT NSString *const UIPointerLockStateSceneUserInfoKey NS_SWIFT_NAME(UIPointerLockState.sceneUserInfoKey);
@interface UIScene (UIPointerLockState)
@property (nonatomic, readonly, nullable) UIPointerLockState *pointerLockState;
@end
NS_ASSUME_NONNULL_END
#endif
