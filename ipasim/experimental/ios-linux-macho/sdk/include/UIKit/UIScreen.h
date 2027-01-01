#ifndef APX_UISCREEN_H
#define APX_UISCREEN_H
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIScreenOverscanCompensation) {
  UIScreenOverscanCompensationScale, UIScreenOverscanCompensationInsetBounds, UIScreenOverscanCompensationNone
} NS_SWIFT_NAME(UIScreen.OverscanCompensation);
NS_SWIFT_UI_ACTOR
@interface UIScreenMode : NSObject
@property(readonly, nonatomic) CGSize size;
@property(readonly, nonatomic) CGFloat pixelAspectRatio;
@end
NS_SWIFT_UI_ACTOR
@interface UIScreen : NSObject <UITraitEnvironment>
@property(class, nonatomic, readonly) NSArray<UIScreen *> *screens;
@property(class, nonatomic, readonly) UIScreen *mainScreen;
@property(nonatomic, readonly) CGRect bounds;
@property(nonatomic, readonly) CGFloat scale;
@property(nonatomic, readonly) CGRect applicationFrame;
@property(nonatomic, readonly) CGRect nativeBounds;
@property(nonatomic, readonly) CGFloat nativeScale;
@property(nonatomic, readonly, copy) NSArray<UIScreenMode *> *availableModes;
@property(nonatomic, readonly, strong, nullable) UIScreenMode *preferredMode;
@property(nonatomic, strong, nullable) UIScreenMode *currentMode;
@property(nonatomic, readonly, strong, nullable) UIScreen *mirroredScreen;
@property(nonatomic, readonly, getter=isCaptured) BOOL captured;
@property(nonatomic) CGFloat brightness;
@property(nonatomic) BOOL wantsSoftwareDimming;
@property(readonly, nonatomic) id<UICoordinateSpace> coordinateSpace;
@property(readonly, nonatomic) id<UICoordinateSpace> fixedCoordinateSpace;
@property(nonatomic, readonly) NSInteger maximumFramesPerSecond;
@property(nonatomic, readonly) CGFloat potentialEDRHeadroom;
@property(nonatomic, readonly) CGFloat currentEDRHeadroom;  // 1: no extended range
- (nullable CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel;
- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates;
@end
UIKIT_EXTERN NSNotificationName const UIScreenDidConnectNotification NS_SWIFT_NAME(UIScreen.didConnectNotification);
UIKIT_EXTERN NSNotificationName const UIScreenDidDisconnectNotification NS_SWIFT_NAME(UIScreen.didDisconnectNotification);
UIKIT_EXTERN NSNotificationName const UIScreenModeDidChangeNotification NS_SWIFT_NAME(UIScreen.modeDidChangeNotification);
UIKIT_EXTERN NSNotificationName const UIScreenBrightnessDidChangeNotification NS_SWIFT_NAME(UIScreen.brightnessDidChangeNotification);
UIKIT_EXTERN NSNotificationName const UIScreenCapturedDidChangeNotification NS_SWIFT_NAME(UIScreen.capturedDidChangeNotification);
NS_ASSUME_NONNULL_END
#endif
