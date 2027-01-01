#ifndef APX_UITOUCH_H
#define APX_UITOUCH_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIWindow, UIView, UIGestureRecognizer;
typedef NS_ENUM(NSInteger, UITouchPhase) {
  UITouchPhaseBegan, UITouchPhaseMoved, UITouchPhaseStationary, UITouchPhaseEnded, UITouchPhaseCancelled,
  UITouchPhaseRegionEntered, UITouchPhaseRegionMoved, UITouchPhaseRegionExited
} NS_SWIFT_NAME(UITouch.Phase);
typedef NS_ENUM(NSInteger, UIForceTouchCapability) {
  UIForceTouchCapabilityUnknown = 0, UIForceTouchCapabilityUnavailable = 1, UIForceTouchCapabilityAvailable = 2
};
typedef NS_ENUM(NSInteger, UITouchType) {
  UITouchTypeDirect, UITouchTypeIndirect, UITouchTypePencil, UITouchTypeStylus = UITouchTypePencil,
  UITouchTypeIndirectPointer
} NS_SWIFT_NAME(UITouch.TouchType);
typedef NS_OPTIONS(NSInteger, UITouchProperties) {
  UITouchPropertyForce = 1 << 0, UITouchPropertyAzimuth = 1 << 1, UITouchPropertyAltitude = 1 << 2,
  UITouchPropertyLocation = 1 << 3
} NS_SWIFT_NAME(UITouch.Properties);
NS_SWIFT_UI_ACTOR
@interface UITouch : NSObject
@property(nonatomic, readonly) NSTimeInterval timestamp;
@property(nonatomic, readonly) UITouchPhase phase;
@property(nonatomic, readonly) NSUInteger tapCount;
@property(nonatomic, readonly) UITouchType type;
@property(nonatomic, readonly) CGFloat majorRadius;
@property(nonatomic, readonly) CGFloat majorRadiusTolerance;
@property(nonatomic, readonly, strong, nullable) UIWindow *window;
@property(nonatomic, readonly, strong, nullable) UIView *view;
@property(nonatomic, readonly, copy, nullable) NSArray<UIGestureRecognizer *> *gestureRecognizers;
- (CGPoint)locationInView:(nullable UIView *)view;
- (CGPoint)previousLocationInView:(nullable UIView *)view;
- (CGPoint)preciseLocationInView:(nullable UIView *)view;
- (CGPoint)precisePreviousLocationInView:(nullable UIView *)view;
@property(nonatomic, readonly) CGFloat force;
@property(nonatomic, readonly) CGFloat maximumPossibleForce;
- (CGFloat)azimuthAngleInView:(nullable UIView *)view;
- (CGVector)azimuthUnitVectorInView:(nullable UIView *)view;
@property(nonatomic, readonly) CGFloat altitudeAngle;
@property(nonatomic, readonly, nullable) NSNumber *estimationUpdateIndex;
@property(nonatomic, readonly) UITouchProperties estimatedProperties;
@property(nonatomic, readonly) UITouchProperties estimatedPropertiesExpectingUpdates;
@end
NS_ASSUME_NONNULL_END
#endif
