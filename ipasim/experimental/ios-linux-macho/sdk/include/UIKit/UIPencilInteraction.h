// Taps on a pencil and squeezes of it.
#ifndef APX_UIPENCILINTERACTION_H
#define APX_UIPENCILINTERACTION_H
#import <UIKit/UIInteraction.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIPencilInteraction;
typedef NS_ENUM(NSInteger, UIPencilPreferredAction) {
  UIPencilPreferredActionIgnore, UIPencilPreferredActionSwitchEraser, UIPencilPreferredActionSwitchPrevious,
  UIPencilPreferredActionShowColorPalette, UIPencilPreferredActionShowInkAttributes,
  UIPencilPreferredActionShowContextualPalette, UIPencilPreferredActionRunSystemShortcut
};
typedef NS_ENUM(NSInteger, UIPencilInteractionPhase) {
  UIPencilInteractionPhaseBegan, UIPencilInteractionPhaseChanged, UIPencilInteractionPhaseEnded, UIPencilInteractionPhaseCancelled
} NS_SWIFT_NAME(UIPencilInteraction.Phase);
NS_SWIFT_UI_ACTOR
@interface UIPencilHoverPose : NSObject
@property (nonatomic, readonly) CGPoint location;
@property (nonatomic, readonly) CGFloat zOffset;
@property (nonatomic, readonly) CGFloat azimuthAngle;
@property (nonatomic, readonly) CGVector azimuthUnitVector;
@property (nonatomic, readonly) CGFloat altitudeAngle;
@property (nonatomic, readonly) CGFloat rollAngle;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIPencilInteraction.Tap)
@interface UIPencilInteractionTap : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly, strong, nullable) UIPencilHoverPose *hoverPose;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIPencilInteraction.Squeeze)
@interface UIPencilInteractionSqueeze : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) UIPencilInteractionPhase phase;
@property (nonatomic, readonly, strong, nullable) UIPencilHoverPose *hoverPose;
@end
NS_SWIFT_UI_ACTOR
@protocol UIPencilInteractionDelegate <NSObject>
@optional
- (void)pencilInteractionDidTap:(UIPencilInteraction *)interaction;  // where there is no pencilInteraction:didReceiveTap:
- (void)pencilInteraction:(UIPencilInteraction *)interaction didReceiveTap:(UIPencilInteractionTap *)tap;
- (void)pencilInteraction:(UIPencilInteraction *)interaction didReceiveSqueeze:(UIPencilInteractionSqueeze *)squeeze;
@end
NS_SWIFT_UI_ACTOR
@interface UIPencilInteraction : NSObject <UIInteraction>
- (instancetype)init;
- (instancetype)initWithDelegate:(id<UIPencilInteractionDelegate>)delegate;
@property (class, nonatomic, readonly) UIPencilPreferredAction preferredTapAction;
@property (class, nonatomic, readonly) UIPencilPreferredAction preferredSqueezeAction;
@property (class, nonatomic, readonly) BOOL prefersPencilOnlyDrawing;
@property (class, nonatomic, readonly) BOOL prefersHoverToolPreview;
@property (nonatomic, weak, nullable) id<UIPencilInteractionDelegate> delegate;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@end
NS_ASSUME_NONNULL_END
#endif
