#ifndef APX_GAMECONTROLLER_H
#define APX_GAMECONTROLLER_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class CHHapticEngine, UIBezierPath, UIScene, GCEventViewController, GCController, GCControllerLiveInput,
    GCControllerInputState, GCPhysicalInputProfile, GCKeyboardInput, GCMouseInput, GCExtendedGamepad,
    GCDualShockGamepad, GCXboxGamepad, GCDualSenseGamepad, GCMicroGamepad, GCDirectionalGamepad, GCControllerElement,
    GCControllerAxisInput, GCControllerButtonInput, GCControllerTouchpad, GCControllerDirectionPad, GCDeviceCursor,
    GCDualSenseAdaptiveTrigger, GCEventInteraction, GCGameControllerActivationContext, GCKeyboard, GCMouse, GCMotion,
    GCDeviceBattery, GCDeviceHaptics, GCDeviceLight, GCColor, GCVirtualController, GCVirtualControllerConfiguration,
    GCVirtualControllerElementConfiguration, GCGamepad;
@protocol GCDevice, GCGameControllerSceneDelegate, GCDevicePhysicalInput, GCDevicePhysicalInputState,
    GCDevicePhysicalInputStateDiff, GCPhysicalInputElement, GCButtonElement, GCAxisElement, GCSwitchElement,
    GCDirectionPadElement, GCAxis2DInput, GCPhysicalInputSource, GCPhysicalInputElementName, GCButtonElementName,
    GCAxisElementName, GCSwitchElementName, GCDirectionPadElementName, GCTouchedStateInput, GCPressedStateInput,
    GCAxisInput, GCRelativeInput, GCSwitchPositionInput, GCLinearInput, GCPhysicalInputExtents;
typedef CFIndex GCKeyCode NS_TYPED_EXTENSIBLE_ENUM;
typedef void (^GCKeyboardValueChangedHandler)(GCKeyboardInput *keyboard, GCControllerButtonInput *key,
    GCKeyCode keyCode, BOOL pressed);
typedef void (^GCMouseMoved)(GCMouseInput *mouse, float deltaX, float deltaY);
typedef void (^GCExtendedGamepadValueChangedHandler)(GCExtendedGamepad *gamepad, GCControllerElement *element);
typedef void (^GCMicroGamepadValueChangedHandler)(GCMicroGamepad *gamepad, GCControllerElement *element);
typedef void (^GCControllerAxisValueChangedHandler)(GCControllerAxisInput *axis, float value);
typedef void (^GCControllerButtonTouchedChangedHandler)(GCControllerButtonInput *button, float value, BOOL pressed,
    BOOL touched);
typedef void (^GCControllerButtonValueChangedHandler)(GCControllerButtonInput *button, float value, BOOL pressed);
typedef void (^GCControllerTouchpadHandler)(GCControllerTouchpad *touchpad, float xValue, float yValue,
    float buttonValue, BOOL buttonPressed);
typedef void (^GCControllerDirectionPadValueChangedHandler)(GCControllerDirectionPad *dpad, float xValue, float yValue);
typedef NSString<GCPhysicalInputElementName> * const GCInputElementName;
typedef void (^GCMotionValueChangedHandler)(GCMotion *motion);
typedef NSString * GCHapticsLocality NS_TYPED_EXTENSIBLE_ENUM;
typedef NSString<GCAxisElementName> * const GCInputAxisName;
typedef NSString<GCSwitchElementName> * const GCInputSwitchName;
typedef NSString<GCDirectionPadElementName> * const GCInputDirectionPadName;
typedef void (^GCGamepadValueChangedHandler)(GCGamepad *gamepad, GCControllerElement *element);
typedef NSString<GCButtonElementName> * const GCInputButtonName;
typedef struct GCQuaternion {
  double x, y, z, w;
} GCQuaternion;
typedef struct GCRotationRate {
  double x, y, z;
} GCRotationRate;
typedef struct GCEulerAngles {
  double pitch, yaw, roll;
} GCEulerAngles;
typedef struct GCAcceleration {
  double x, y, z;
} GCAcceleration;
typedef struct GCPoint2 {
  float x, y;
} GCPoint2;
typedef struct {
  float values[10];
} GCDualSenseAdaptiveTriggerPositionalResistiveStrengths;
typedef struct {
  float values[10];
} GCDualSenseAdaptiveTriggerPositionalAmplitudes;
static inline GCPoint2 GCPoint2Make(float x, float y) { return (GCPoint2){x, y}; }
static inline bool GCPoint2Equal(GCPoint2 point1, GCPoint2 point2) {
  return point1.x == point2.x && point1.y == point2.y;
}
typedef NS_ENUM(NSInteger, GCSystemGestureState) {
  GCSystemGestureStateEnabled,
  GCSystemGestureStateAlwaysReceive,
  GCSystemGestureStateDisabled,
} NS_SWIFT_NAME(GCControllerElement.SystemGestureState);
typedef NS_ENUM(NSInteger, GCTouchState) {
  GCTouchStateUp,
  GCTouchStateDown,
  GCTouchStateMoving,
} NS_SWIFT_NAME(GCControllerTouchpad.TouchState);
typedef NS_ENUM(NSInteger, GCDualSenseAdaptiveTriggerMode) {
  GCDualSenseAdaptiveTriggerModeOff,
  GCDualSenseAdaptiveTriggerModeFeedback,
  GCDualSenseAdaptiveTriggerModeWeapon,
  GCDualSenseAdaptiveTriggerModeVibration,
  GCDualSenseAdaptiveTriggerModeSlopeFeedback,
} NS_SWIFT_NAME(GCDualSenseAdaptiveTrigger.Mode);
typedef NS_ENUM(NSInteger, GCDualSenseAdaptiveTriggerStatus) {
  GCDualSenseAdaptiveTriggerStatusUnknown,
  GCDualSenseAdaptiveTriggerStatusFeedbackNoLoad,
  GCDualSenseAdaptiveTriggerStatusFeedbackLoadApplied,
  GCDualSenseAdaptiveTriggerStatusWeaponReady,
  GCDualSenseAdaptiveTriggerStatusWeaponFiring,
  GCDualSenseAdaptiveTriggerStatusWeaponFired,
  GCDualSenseAdaptiveTriggerStatusVibrationNotVibrating,
  GCDualSenseAdaptiveTriggerStatusVibrationIsVibrating,
  GCDualSenseAdaptiveTriggerStatusSlopeFeedbackReady,
  GCDualSenseAdaptiveTriggerStatusSlopeFeedbackApplyingLoad,
  GCDualSenseAdaptiveTriggerStatusSlopeFeedbackFinished,
} NS_SWIFT_NAME(GCDualSenseAdaptiveTrigger.Status);
typedef NS_ENUM(NSInteger, GCControllerPlayerIndex) {
  GCControllerPlayerIndexUnset NS_SWIFT_NAME(indexUnset),
  GCControllerPlayerIndex1 NS_SWIFT_NAME(index1),
  GCControllerPlayerIndex2 NS_SWIFT_NAME(index2),
  GCControllerPlayerIndex3 NS_SWIFT_NAME(index3),
  GCControllerPlayerIndex4 NS_SWIFT_NAME(index4),
};
typedef NS_OPTIONS(NSUInteger, GCUIEventTypes) {
  GCUIEventTypeNone NS_SWIFT_NAME(GCUIEventTypeNone) = 0,
  GCUIEventTypeGamepad = 1 << 0,
};
typedef NS_ENUM(NSInteger, GCDevicePhysicalInputElementChange) {
  GCDevicePhysicalInputElementUnknownChange,
  GCDevicePhysicalInputElementNoChange,
  GCDevicePhysicalInputElementChanged NS_SWIFT_NAME(changed),
};
typedef NS_OPTIONS(NSUInteger, GCPhysicalInputSourceDirection) {
  GCPhysicalInputSourceDirectionNotApplicable NS_SWIFT_NAME(GCPhysicalInputSourceDirectionNotApplicable) = 0,
  GCPhysicalInputSourceDirectionUp = 1 << 0,
  GCPhysicalInputSourceDirectionRight = 1 << 1,
  GCPhysicalInputSourceDirectionDown = 1 << 2,
  GCPhysicalInputSourceDirectionLeft = 1 << 3,
};
typedef NS_ENUM(NSInteger, GCDeviceBatteryState) {
  GCDeviceBatteryStateUnknown,
  GCDeviceBatteryStateDischarging,
  GCDeviceBatteryStateCharging,
  GCDeviceBatteryStateFull,
} NS_SWIFT_NAME(GCDeviceBattery.State);
FOUNDATION_EXPORT NSString *const GCProductCategoryDualSense;
FOUNDATION_EXPORT NSString *const GCProductCategoryDualShock4;
FOUNDATION_EXPORT NSString *const GCProductCategoryMFi;
FOUNDATION_EXPORT NSString *const GCProductCategoryXboxOne;
FOUNDATION_EXPORT NSString *const GCProductCategoryArcadeStick;
FOUNDATION_EXPORT NSString *const GCProductCategoryHID;
FOUNDATION_EXPORT NSString *const GCProductCategorySiriRemote1stGen;
FOUNDATION_EXPORT NSString *const GCProductCategorySiriRemote2ndGen;
FOUNDATION_EXPORT NSString *const GCProductCategoryControlCenterRemote;
FOUNDATION_EXPORT NSString *const GCProductCategoryUniversalElectronicsRemote;
FOUNDATION_EXPORT NSString *const GCProductCategoryCoalescedRemote;
FOUNDATION_EXPORT NSString *const GCProductCategoryMouse;
FOUNDATION_EXPORT NSString *const GCProductCategoryKeyboard;
FOUNDATION_EXPORT NSString *const GCProductCategorySpatialController;
FOUNDATION_EXPORT NSString *const GCControllerUserCustomizationsDidChangeNotification;
// A key's code is its usage in the USB HID table's page 7 (Keyboard/Keypad).
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyA;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyB;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyC;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyD;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyE;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyF;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyG;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyH;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyI;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyJ;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyK;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyL;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyM;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyN;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyO;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyP;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyQ;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyR;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyS;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyT;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyU;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyV;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyW;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyX;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyY;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeyZ;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeOne;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeTwo;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeThree;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeFour;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeFive;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeSix;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeSeven;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeEight;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeNine;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeZero;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeTab;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeSpacebar;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeHyphen;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeEqualSign;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeOpenBracket;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeCloseBracket;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeBackslash;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeNonUSPound;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeSemicolon;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeQuote;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeGraveAccentAndTilde;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeComma;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodePeriod;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeSlash;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeCapsLock;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeDeleteOrBackspace;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeEscape;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeReturnOrEnter;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeNonUSBackslash;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeApplication;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodePower;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF1;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF2;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF3;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF4;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF5;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF6;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF7;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF8;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF9;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF10;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF11;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF12;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF13;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF14;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF15;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF16;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF17;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF18;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF19;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeF20;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodePrintScreen;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeScrollLock;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodePause;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInsert;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeHome;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodePageUp;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeDeleteForward;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeEnd;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodePageDown;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeRightArrow;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLeftArrow;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeDownArrow;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeUpArrow;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadNumLock;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadSlash;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadAsterisk;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadHyphen;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadPlus;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadEnter;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad1;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad2;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad3;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad4;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad5;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad6;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad7;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad8;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad9;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypad0;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadPeriod;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeKeypadEqualSign;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational1;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational2;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational3;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational4;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational5;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational6;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational7;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational8;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeInternational9;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG1;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG2;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG3;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG4;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG5;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG6;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG7;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG8;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLANG9;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLeftControl;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLeftShift;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLeftAlt;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeLeftGUI;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeRightControl;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeRightShift;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeRightAlt;
FOUNDATION_EXPORT const GCKeyCode GCKeyCodeRightGUI;
FOUNDATION_EXPORT NSString *const GCKeyA, *const GCKeyB, *const GCKeyC, *const GCKeyD, *const GCKeyE, *const GCKeyF,
    *const GCKeyG, *const GCKeyH, *const GCKeyI, *const GCKeyJ, *const GCKeyK, *const GCKeyL, *const GCKeyM,
    *const GCKeyN, *const GCKeyO, *const GCKeyP, *const GCKeyQ, *const GCKeyR, *const GCKeyS, *const GCKeyT,
    *const GCKeyU, *const GCKeyV, *const GCKeyW, *const GCKeyX, *const GCKeyY, *const GCKeyZ, *const GCKeyOne,
    *const GCKeyTwo, *const GCKeyThree, *const GCKeyFour, *const GCKeyFive, *const GCKeySix, *const GCKeySeven,
    *const GCKeyEight, *const GCKeyNine, *const GCKeyZero, *const GCKeyTab, *const GCKeySpacebar, *const GCKeyHyphen,
    *const GCKeyEqualSign, *const GCKeyOpenBracket, *const GCKeyCloseBracket, *const GCKeyBackslash,
    *const GCKeyNonUSPound, *const GCKeySemicolon, *const GCKeyQuote, *const GCKeyGraveAccentAndTilde,
    *const GCKeyComma, *const GCKeyPeriod, *const GCKeySlash, *const GCKeyCapsLock, *const GCKeyDeleteOrBackspace,
    *const GCKeyEscape, *const GCKeyReturnOrEnter, *const GCKeyNonUSBackslash, *const GCKeyApplication,
    *const GCKeyPower, *const GCKeyF1, *const GCKeyF2, *const GCKeyF3, *const GCKeyF4, *const GCKeyF5, *const GCKeyF6,
    *const GCKeyF7, *const GCKeyF8, *const GCKeyF9, *const GCKeyF10, *const GCKeyF11, *const GCKeyF12,
    *const GCKeyF13, *const GCKeyF14, *const GCKeyF15, *const GCKeyF16, *const GCKeyF17, *const GCKeyF18,
    *const GCKeyF19, *const GCKeyF20, *const GCKeyPrintScreen, *const GCKeyScrollLock, *const GCKeyPause,
    *const GCKeyInsert, *const GCKeyHome, *const GCKeyPageUp, *const GCKeyDeleteForward, *const GCKeyEnd,
    *const GCKeyPageDown, *const GCKeyRightArrow, *const GCKeyLeftArrow, *const GCKeyDownArrow, *const GCKeyUpArrow,
    *const GCKeyKeypadNumLock, *const GCKeyKeypadSlash, *const GCKeyKeypadAsterisk, *const GCKeyKeypadHyphen,
    *const GCKeyKeypadPlus, *const GCKeyKeypadEnter, *const GCKeyKeypad1, *const GCKeyKeypad2, *const GCKeyKeypad3,
    *const GCKeyKeypad4, *const GCKeyKeypad5, *const GCKeyKeypad6, *const GCKeyKeypad7, *const GCKeyKeypad8,
    *const GCKeyKeypad9, *const GCKeyKeypad0, *const GCKeyKeypadPeriod, *const GCKeyKeypadEqualSign,
    *const GCKeyInternational1, *const GCKeyInternational2, *const GCKeyInternational3, *const GCKeyInternational4,
    *const GCKeyInternational5, *const GCKeyInternational6, *const GCKeyInternational7, *const GCKeyInternational8,
    *const GCKeyInternational9, *const GCKeyLANG1, *const GCKeyLANG2, *const GCKeyLANG3, *const GCKeyLANG4,
    *const GCKeyLANG5, *const GCKeyLANG6, *const GCKeyLANG7, *const GCKeyLANG8, *const GCKeyLANG9,
    *const GCKeyLeftControl, *const GCKeyLeftShift, *const GCKeyLeftAlt, *const GCKeyLeftGUI,
    *const GCKeyRightControl, *const GCKeyRightShift, *const GCKeyRightAlt, *const GCKeyRightGUI;
FOUNDATION_EXPORT GCInputButtonName GCInputLeftShoulder;
FOUNDATION_EXPORT GCInputButtonName GCInputRightShoulder;
FOUNDATION_EXPORT GCInputButtonName GCInputLeftBumper;
FOUNDATION_EXPORT GCInputButtonName GCInputRightBumper;
FOUNDATION_EXPORT GCInputButtonName GCInputLeftTrigger;
FOUNDATION_EXPORT GCInputButtonName GCInputRightTrigger;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonMenu;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonHome;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonOptions;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonA;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonB;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonX;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonY;
FOUNDATION_EXPORT GCInputDirectionPadName GCInputDirectionPad;
FOUNDATION_EXPORT GCInputDirectionPadName GCInputLeftThumbstick;
FOUNDATION_EXPORT GCInputDirectionPadName GCInputRightThumbstick;
FOUNDATION_EXPORT GCInputButtonName GCInputLeftThumbstickButton;
FOUNDATION_EXPORT GCInputButtonName GCInputRightThumbstickButton;
FOUNDATION_EXPORT GCInputButtonName GCInputDualShockTouchpadButton;
FOUNDATION_EXPORT GCInputDirectionPadName GCInputDualShockTouchpadOne;
FOUNDATION_EXPORT GCInputDirectionPadName GCInputDualShockTouchpadTwo;
FOUNDATION_EXPORT GCInputButtonName GCInputButtonShare;
FOUNDATION_EXPORT GCInputButtonName GCInputXboxPaddleOne;
FOUNDATION_EXPORT GCInputButtonName GCInputXboxPaddleTwo;
FOUNDATION_EXPORT GCInputButtonName GCInputXboxPaddleThree;
FOUNDATION_EXPORT GCInputButtonName GCInputXboxPaddleFour;
FOUNDATION_EXPORT NSString *const GCInputMicroGamepadDpad;
FOUNDATION_EXPORT NSString *const GCInputMicroGamepadButtonA;
FOUNDATION_EXPORT NSString *const GCInputMicroGamepadButtonX;
FOUNDATION_EXPORT NSString *const GCInputMicroGamepadButtonMenu;
FOUNDATION_EXPORT NSString *const GCInputDirectionalDpad;
FOUNDATION_EXPORT NSString *const GCInputDirectionalCardinalDpad;
FOUNDATION_EXPORT NSString *const GCInputDirectionalTouchSurfaceButton;
FOUNDATION_EXPORT NSString *const GCInputDirectionalCenterButton;
FOUNDATION_EXPORT NSString *const GCControllerDidConnectNotification;
FOUNDATION_EXPORT NSString *const GCControllerDidDisconnectNotification;
FOUNDATION_EXPORT NSString *const GCControllerDidBecomeCurrentNotification;
FOUNDATION_EXPORT NSString *const GCControllerDidStopBeingCurrentNotification;
FOUNDATION_EXPORT NSString *const GCKeyboardDidConnectNotification;
FOUNDATION_EXPORT NSString *const GCKeyboardDidDisconnectNotification;
FOUNDATION_EXPORT NSString *const GCMouseDidConnectNotification;
FOUNDATION_EXPORT NSString *const GCMouseDidDisconnectNotification;
FOUNDATION_EXPORT NSString *const GCMouseDidBecomeCurrentNotification;
FOUNDATION_EXPORT NSString *const GCMouseDidStopBeingCurrentNotification;
FOUNDATION_EXPORT GCInputButtonName GCInputLeftPaddle, GCInputRightPaddle, GCInputPedalAccelerator, GCInputPedalBrake,
    GCInputPedalClutch;
FOUNDATION_EXPORT GCInputButtonName GCInputArcadeButtonName(NSInteger row, NSInteger column);
FOUNDATION_EXPORT GCInputButtonName GCInputBackLeftButton(NSInteger position);
FOUNDATION_EXPORT GCInputButtonName GCInputBackRightButton(NSInteger position);
FOUNDATION_EXPORT const GCPoint2 GCPoint2Zero;
FOUNDATION_EXPORT NSString *NSStringFromGCPoint2(GCPoint2 point);
FOUNDATION_EXPORT const float GCHapticDurationInfinite;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityDefault;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityAll;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityHandles;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityLeftHandle;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityRightHandle;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityTriggers;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityLeftTrigger;
FOUNDATION_EXPORT GCHapticsLocality const GCHapticsLocalityRightTrigger;
FOUNDATION_EXPORT GCInputButtonName GCInputGripButton;
FOUNDATION_EXPORT GCInputButtonName GCInputLeftSideButton;
FOUNDATION_EXPORT GCInputButtonName GCInputRightSideButton;
FOUNDATION_EXPORT GCInputDirectionPadName GCInputThumbstick;
FOUNDATION_EXPORT GCInputButtonName GCInputThumbstickButton;
FOUNDATION_EXPORT GCInputButtonName GCInputTrigger;
@protocol GCDevice <NSObject>
@property (nonatomic, copy, readonly, nullable) NSString *vendorName;
@property (nonatomic, readonly) NSString *productCategory;
@property (nonatomic) dispatch_queue_t handlerQueue;
@property (nonatomic, readonly) GCPhysicalInputProfile *physicalInputProfile;
@end
@protocol GCGameControllerSceneDelegate <NSObject>
- (void)scene:(UIScene *)scene didActivateGameControllerWithContext:(GCGameControllerActivationContext *)context
    NS_SWIFT_NAME(scene(_:didActivateGameControllerWith:));
@end
@interface GCPhysicalInputElementCollection <__covariant Key : NSString *,
    __covariant Element> : NSObject <NSFastEnumeration>
- (NSEnumerator<Element> *)elementEnumerator;
@property (readonly) NSUInteger count;
- (nullable Element)objectForKeyedSubscript:(Key)key;
- (nullable Element)elementForAlias:(Key)alias;
@end
@protocol GCDevicePhysicalInputState <NSObject>
@property (weak, readonly, nullable) id<GCDevice> device;
@property (readonly) NSTimeInterval lastEventTimestamp;
@property (readonly) NSTimeInterval lastEventLatency;
- (nullable id<GCPhysicalInputElement>)objectForKeyedSubscript:(NSString *)key NS_SWIFT_NAME(subscript(_:));
@property (readonly) GCPhysicalInputElementCollection<NSString<GCPhysicalInputElementName> *, id<GCPhysicalInputElement>>
    *elements;
@property (readonly) GCPhysicalInputElementCollection<NSString<GCAxisElementName> *, id<GCAxisElement>> *axes;
@property (readonly) GCPhysicalInputElementCollection<NSString<GCButtonElementName> *, id<GCButtonElement>> *buttons;
@property (readonly) GCPhysicalInputElementCollection<NSString<GCDirectionPadElementName> *, id<GCDirectionPadElement>>
    *dpads;
@property (readonly) GCPhysicalInputElementCollection<NSString<GCSwitchElementName> *, id<GCSwitchElement>> *switches;
@end
@protocol GCDevicePhysicalInput <GCDevicePhysicalInputState>
@property (weak, readonly, nullable) id<GCDevice> device;
- (nullable id<GCDevicePhysicalInputState, GCDevicePhysicalInputStateDiff>)nextInputState;
@property (copy, nullable) void (^inputStateAvailableHandler)(id<GCDevicePhysicalInput> physicalInput);
@property NSInteger inputStateQueueDepth;
- (id<GCDevicePhysicalInputState>)capture;
@property (copy, nullable) void (^elementValueDidChangeHandler)(id<GCDevicePhysicalInput> physicalInput, id<GCPhysicalInputElement> element);
@property (nullable) dispatch_queue_t queue;
@end
@protocol GCDevicePhysicalInputStateDiff <NSObject>
- (GCDevicePhysicalInputElementChange)changeForElement:(id<GCPhysicalInputElement>)element NS_SWIFT_NAME(change(for:));
- (NSEnumerator<id<GCPhysicalInputElement>> *)changedElements;
@end
@protocol GCPhysicalInputElement <NSObject>
@property (copy, readonly, nullable) NSString *localizedName;
@property (copy, readonly, nullable) NSString *sfSymbolsName;
@property (copy, readonly) NSSet<NSString *> *aliases;
@end
@protocol GCButtonElement <GCPhysicalInputElement>
@property (readonly, nullable) id<GCTouchedStateInput> touchedInput;
@property (readonly) id<GCLinearInput, GCPressedStateInput> pressedInput;
@property (readonly, nullable) id<GCLinearInput> forceInput;
@end
@protocol GCAxisElement <GCPhysicalInputElement>
@property (readonly, nullable) id<GCAxisInput> absoluteInput;
@property (readonly) id<GCRelativeInput> relativeInput;
@end
@protocol GCSwitchElement <GCPhysicalInputElement>
@property (readonly) id<GCSwitchPositionInput> positionInput;
@end
@protocol GCDirectionPadElement <GCPhysicalInputElement>
@property (readonly) id<GCLinearInput, GCPressedStateInput> left;
@property (readonly) id<GCLinearInput, GCPressedStateInput> right;
@property (readonly) id<GCLinearInput, GCPressedStateInput> up;
@property (readonly) id<GCLinearInput, GCPressedStateInput> down;
@property (readonly) id<GCAxisInput> xAxis;
@property (readonly) id<GCAxisInput> yAxis;
@property (readonly) id<GCAxis2DInput> xyAxes;
@end
@protocol GCAxis2DInput <NSObject>
@property (readonly) BOOL canWrap;
@property (readonly, getter=isAnalog) BOOL analog;
@property (readonly) GCPoint2 value;
@property (copy, nullable) void (^valueDidChangeHandler)(id<GCPhysicalInputElement> element, id<GCAxis2DInput> input,
    GCPoint2 value);
@property (readonly) NSTimeInterval lastValueTimestamp;
@property (readonly) NSTimeInterval lastValueLatency;
@property (copy, readonly) NSSet<id<GCPhysicalInputSource>> *sources;
@end
@protocol GCPhysicalInputSource <NSObject>
@property (copy, readonly, nullable) NSString *elementLocalizedName;
@property (copy, readonly, nullable) NSString *sfSymbolsName;
@property (copy, readonly) NSSet<NSString<GCPhysicalInputElementName> *> *elementAliases;
@property (readonly) GCPhysicalInputSourceDirection direction;
@end
@protocol GCPhysicalInputElementName <NSObject>
@end
@protocol GCButtonElementName <GCPhysicalInputElementName>
@end
@protocol GCAxisElementName <GCPhysicalInputElementName>
@end
@protocol GCSwitchElementName <GCPhysicalInputElementName>
@end
@protocol GCDirectionPadElementName <GCPhysicalInputElementName>
@end
@protocol GCTouchedStateInput <NSObject>
@property (readonly, getter=isTouched) BOOL touched;
@property (readonly) NSTimeInterval lastTouchedStateTimestamp;
@property (readonly) NSTimeInterval lastTouchedStateLatency;
@property (copy, nullable) void (^touchedDidChangeHandler)(id<GCPhysicalInputElement> element, id<GCTouchedStateInput> input,
    BOOL touched);
@property (copy, readonly) NSSet<id<GCPhysicalInputSource>> *sources;
@end
@protocol GCPressedStateInput <NSObject>
@property (readonly, getter=isPressed) BOOL pressed;
@property (readonly) NSTimeInterval lastPressedStateTimestamp;
@property (readonly) NSTimeInterval lastPressedStateLatency;
@property (copy, nullable) void (^pressedDidChangeHandler)(id<GCPhysicalInputElement> element, id<GCPressedStateInput> input,
    BOOL pressed);
@property (copy, readonly) NSSet<id<GCPhysicalInputSource>> *sources;
@end
@protocol GCAxisInput <NSObject>
@property (readonly) BOOL canWrap;
@property (readonly, getter=isAnalog) BOOL analog;
@property (readonly) float value;
@property (copy, nullable) void (^valueDidChangeHandler)(id<GCPhysicalInputElement> element, id<GCAxisInput> input,
    float value);
@property (readonly) NSTimeInterval lastValueTimestamp;
@property (readonly) NSTimeInterval lastValueLatency;
@property (copy, readonly) NSSet<id<GCPhysicalInputSource>> *sources;
@end
@protocol GCRelativeInput <NSObject>
@property (readonly, getter=isAnalog) BOOL analog;
@property (readonly) float delta;
@property (copy, nullable) void (^deltaDidChangeHandler)(id<GCPhysicalInputElement> element, id<GCRelativeInput> input,
    float delta);
@property (readonly) NSTimeInterval lastDeltaTimestamp;
@property (readonly) NSTimeInterval lastDeltaLatency;
@property (copy, readonly) NSSet<id<GCPhysicalInputSource>> *sources;
@end
@protocol GCSwitchPositionInput <NSObject>
@property (readonly) NSRange positionRange;
@property (readonly, getter=isSequential) BOOL sequential;
@property (readonly) BOOL canWrap;
@property (readonly) NSInteger position;
@property (copy, nullable) void (^positionDidChangeHandler)(id<GCPhysicalInputElement> element, id<GCSwitchPositionInput> input,
    NSInteger position);
@property (readonly) NSTimeInterval lastPositionTimestamp;
@property (readonly) NSTimeInterval lastPositionLatency;
@property (copy, readonly) NSSet<id<GCPhysicalInputSource>> *sources;
@end
@protocol GCLinearInput <NSObject>
@property (readonly) BOOL canWrap;
@property (readonly, getter=isAnalog) BOOL analog;
@property (readonly) float value;
@property (copy, nullable) void (^valueDidChangeHandler)(id<GCPhysicalInputElement> element, id<GCLinearInput> input,
    float value);
@property (readonly) NSTimeInterval lastValueTimestamp;
@property (readonly) NSTimeInterval lastValueLatency;
@property (copy, readonly) NSSet<id<GCPhysicalInputSource>> *sources;
@property (readonly, nullable) id<GCPhysicalInputExtents> physicalExtents;
@end
@protocol GCPhysicalInputExtents <NSObject>
@property (readonly) double maximumValue;
@property (readonly) double minimumValue;
@property (readonly) double scaledValue;
@end
@interface GCEventViewController : UIViewController <NSCoding>
@property (nonatomic) BOOL controllerUserInteractionEnabled;
@end
@interface GCController : NSObject <GCDevice>
+ (NSArray<GCController *> *)controllers;
+ (void)startWirelessControllerDiscoveryWithCompletionHandler:(void (^_Nullable)(void))completionHandler
    NS_SWIFT_NAME(startWirelessControllerDiscovery(completionHandler:));
+ (void)stopWirelessControllerDiscovery;
@property (class, readonly, nullable) GCController *current;
@property (nonatomic, readonly, getter=isAttachedToDevice) BOOL attachedToDevice;
@property (class, nonatomic) BOOL shouldMonitorBackgroundEvents;
@property (nonatomic, readonly) GCControllerLiveInput *input;
@property (nonatomic, readonly, nullable) GCExtendedGamepad *extendedGamepad;
@property (nonatomic, readonly, nullable) GCMicroGamepad *microGamepad;
@property (nonatomic, readonly, nullable) GCMotion *motion;
@property (nonatomic, readonly) GCPhysicalInputProfile *physicalInputProfile;
@property (nonatomic, readonly, nullable) GCGamepad *gamepad;
@property (nonatomic) GCControllerPlayerIndex playerIndex;
@property (nonatomic, copy, readonly, nullable) GCDeviceBattery *battery;
@property (nonatomic, readonly, nullable) GCDeviceHaptics *haptics;
@property (nonatomic, readonly, nullable) GCDeviceLight *light;
+ (GCController *)controllerWithExtendedGamepad NS_SWIFT_NAME(withExtendedGamepad());
+ (GCController *)controllerWithMicroGamepad NS_SWIFT_NAME(withMicroGamepad());
- (GCController *)capture;
@property (readonly, getter=isSnapshot) BOOL snapshot;
@property (nonatomic, copy, nullable) void (^controllerPausedHandler)(GCController *controller);
@end
@interface GCControllerInputState : NSObject <GCDevicePhysicalInputState>
@end
@interface GCControllerLiveInput : GCControllerInputState <GCDevicePhysicalInput, GCDevicePhysicalInputState>
- (nullable GCControllerInputState<GCDevicePhysicalInputStateDiff> *)nextInputState;
- (GCControllerInputState *)capture;
@property (readonly, nullable) GCControllerLiveInput *unmappedInput NS_SWIFT_NAME(unmapped);
@end
@interface GCPhysicalInputProfile : NSObject
@property (nonatomic, weak, readonly, nullable) id<GCDevice> device;
@property (readonly) NSTimeInterval lastEventTimestamp;
@property (nonatomic, copy, nullable) void (^valueDidChangeHandler)(GCPhysicalInputProfile *profile,
    GCControllerElement *element);
@property (nonatomic, readonly) NSDictionary<NSString *, GCControllerElement *> *elements;
@property (nonatomic, readonly) NSDictionary<NSString *, GCControllerButtonInput *> *buttons;
@property (nonatomic, readonly) NSDictionary<NSString *, GCControllerAxisInput *> *axes;
@property (nonatomic, readonly) NSDictionary<NSString *, GCControllerDirectionPad *> *dpads;
@property (nonatomic, readonly) NSDictionary<NSString *, GCControllerTouchpad *> *touchpads;
- (nullable GCControllerElement *)objectForKeyedSubscript:(NSString *)key NS_SWIFT_NAME(subscript(_:));
@property (nonatomic, readonly) NSSet<GCControllerElement *> *allElements;
@property (nonatomic, readonly) NSSet<GCControllerButtonInput *> *allButtons;
@property (nonatomic, readonly) NSSet<GCControllerAxisInput *> *allAxes;
@property (nonatomic, readonly) NSSet<GCControllerDirectionPad *> *allDpads;
@property (nonatomic, readonly) NSSet<GCControllerTouchpad *> *allTouchpads;
- (instancetype)capture;
- (void)setStateFromPhysicalInput:(GCPhysicalInputProfile *)physicalInput;
@property (nonatomic, readonly) BOOL hasRemappedElements;
- (NSString *)mappedElementAliasForPhysicalInputName:(NSString *)inputName
    NS_SWIFT_NAME(mappedElementAlias(forPhysicalInputName:));
- (NSSet<NSString *> *)mappedPhysicalInputNamesForElementAlias:(NSString *)elementAlias
    NS_SWIFT_NAME(mappedPhysicalInputNames(forElementAlias:));
@end
@interface GCKeyboardInput : GCPhysicalInputProfile
@property (nonatomic, copy, nullable) GCKeyboardValueChangedHandler keyChangedHandler;
@property (nonatomic, readonly, getter=isAnyKeyPressed) BOOL anyKeyPressed;
- (nullable GCControllerButtonInput *)buttonForKeyCode:(GCKeyCode)code NS_SWIFT_NAME(button(forKeyCode:));
@end
@interface GCMouseInput : GCPhysicalInputProfile
@property (nonatomic, copy, nullable) GCMouseMoved mouseMovedHandler;
@property (nonatomic, readonly) GCControllerButtonInput *leftButton;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *rightButton;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *middleButton;
@property (nonatomic, readonly, nullable) NSArray<GCControllerButtonInput *> *auxiliaryButtons;
@property (nonatomic, readonly) GCDeviceCursor *scroll;
@end
@interface GCExtendedGamepad : GCPhysicalInputProfile
@property (nonatomic, weak, readonly, nullable) GCController *controller;
@property (nonatomic, copy, nullable) GCExtendedGamepadValueChangedHandler valueChangedHandler;
@property (nonatomic, readonly) GCControllerButtonInput *leftShoulder;
@property (nonatomic, readonly) GCControllerButtonInput *rightShoulder;
@property (nonatomic, readonly) GCControllerButtonInput *leftTrigger;
@property (nonatomic, readonly) GCControllerButtonInput *rightTrigger;
@property (nonatomic, readonly) GCControllerButtonInput *buttonMenu;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *buttonOptions;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *buttonHome;
@property (nonatomic, readonly) GCControllerButtonInput *buttonA;
@property (nonatomic, readonly) GCControllerButtonInput *buttonB;
@property (nonatomic, readonly) GCControllerButtonInput *buttonX;
@property (nonatomic, readonly) GCControllerButtonInput *buttonY;
@property (nonatomic, readonly) GCControllerDirectionPad *dpad;
@property (nonatomic, readonly) GCControllerDirectionPad *leftThumbstick;
@property (nonatomic, readonly) GCControllerDirectionPad *rightThumbstick;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *leftThumbstickButton;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *rightThumbstickButton;
- (void)setStateFromExtendedGamepad:(GCExtendedGamepad *)extendedGamepad NS_SWIFT_NAME(setStateFrom(_:));
@end
@interface GCDualShockGamepad : GCExtendedGamepad
@property (nonatomic, readonly, null_unspecified) GCControllerButtonInput *touchpadButton;
@property (nonatomic, readonly, null_unspecified) GCControllerDirectionPad *touchpadPrimary;
@property (nonatomic, readonly, null_unspecified) GCControllerDirectionPad *touchpadSecondary;
@end
@interface GCXboxGamepad : GCExtendedGamepad
@property (nonatomic, readonly, nullable) GCControllerButtonInput *paddleButton1;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *paddleButton2;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *paddleButton3;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *paddleButton4;
@property (nonatomic, readonly, nullable) GCControllerButtonInput *buttonShare;
@end
@interface GCDualSenseGamepad : GCExtendedGamepad
@property (nonatomic, readonly) GCControllerButtonInput *touchpadButton;
@property (nonatomic, readonly) GCControllerDirectionPad *touchpadPrimary;
@property (nonatomic, readonly) GCControllerDirectionPad *touchpadSecondary;
@property (nonatomic, readonly) GCDualSenseAdaptiveTrigger *leftTrigger;
@property (nonatomic, readonly) GCDualSenseAdaptiveTrigger *rightTrigger;
@end
@interface GCMicroGamepad : GCPhysicalInputProfile
@property (nonatomic, weak, readonly, nullable) GCController *controller;
@property (nonatomic, copy, nullable) GCMicroGamepadValueChangedHandler valueChangedHandler;
@property (nonatomic, readonly) GCControllerButtonInput *buttonMenu;
@property (nonatomic, readonly) GCControllerButtonInput *buttonA;
@property (nonatomic, readonly) GCControllerButtonInput *buttonX;
@property (nonatomic, readonly) GCControllerDirectionPad *dpad;
@property (nonatomic) BOOL reportsAbsoluteDpadValues;
@property (nonatomic) BOOL allowsRotation;
- (void)setStateFromMicroGamepad:(GCMicroGamepad *)microGamepad NS_SWIFT_NAME(setStateFrom(_:));
@end
@interface GCDirectionalGamepad : GCMicroGamepad
@end
@interface GCControllerElement : NSObject
@property (nonatomic, readonly, getter=isAnalog) BOOL analog;
@property (nonatomic, nullable) NSString *localizedName;
@property (nonatomic, nullable) NSString *unmappedLocalizedName;
@property (nonatomic, nullable) NSString *sfSymbolsName;
@property (nonatomic, nullable) NSString *unmappedSfSymbolsName;
@property (nonatomic, copy, readonly) NSSet<NSString *> *aliases;
@property (nonatomic, weak, readonly, nullable) GCControllerElement *collection;
@property (nonatomic, readonly, getter=isBoundToSystemGesture) BOOL boundToSystemGesture;
@property (nonatomic) GCSystemGestureState preferredSystemGestureState;
@end
@interface GCControllerAxisInput : GCControllerElement
@property (nonatomic, readonly) float value;
- (void)setValue:(float)value;
@property (nonatomic, copy, nullable) GCControllerAxisValueChangedHandler valueChangedHandler;
@end
@interface GCControllerButtonInput : GCControllerElement
@property (nonatomic, readonly, getter=isTouched) BOOL touched;
@property (nonatomic, readonly, getter=isPressed) BOOL pressed;
@property (nonatomic, readonly) float value;
@property (nonatomic, copy, nullable) GCControllerButtonTouchedChangedHandler touchedChangedHandler;
@property (nonatomic, copy, nullable) GCControllerButtonValueChangedHandler pressedChangedHandler;
@property (nonatomic, copy, nullable) GCControllerButtonValueChangedHandler valueChangedHandler;
- (void)setValue:(float)value;
@end
@interface GCControllerTouchpad : GCControllerElement
@property (nonatomic, readonly) GCControllerDirectionPad *touchSurface;
@property (nonatomic, readonly) GCControllerButtonInput *button;
@property (nonatomic, readonly) GCTouchState touchState;
@property (nonatomic) BOOL reportsAbsoluteTouchSurfaceValues;
@property (nonatomic, copy, nullable) GCControllerTouchpadHandler touchDown;
@property (nonatomic, copy, nullable) GCControllerTouchpadHandler touchMoved;
@property (nonatomic, copy, nullable) GCControllerTouchpadHandler touchUp;
- (void)setValueForXAxis:(float)xAxis yAxis:(float)yAxis touchDown:(BOOL)touchDown buttonValue:(float)buttonValue;
@end
@interface GCControllerDirectionPad : GCControllerElement
@property (nonatomic, readonly) GCControllerAxisInput *xAxis;
@property (nonatomic, readonly) GCControllerAxisInput *yAxis;
@property (nonatomic, readonly) GCControllerButtonInput *right;
@property (nonatomic, readonly) GCControllerButtonInput *left;
@property (nonatomic, readonly) GCControllerButtonInput *up;
@property (nonatomic, readonly) GCControllerButtonInput *down;
@property (nonatomic, copy, nullable) GCControllerDirectionPadValueChangedHandler valueChangedHandler;
- (void)setValueForXAxis:(float)xAxis yAxis:(float)yAxis;
@end
@interface GCDeviceCursor : GCControllerDirectionPad
@end
@interface GCDualSenseAdaptiveTrigger : GCControllerButtonInput
@property (nonatomic, readonly) GCDualSenseAdaptiveTriggerMode mode;
- (void)setModeOff;
- (void)setModeFeedbackWithStartPosition:(float)startPosition resistiveStrength:(float)resistiveStrength;
- (void)setModeFeedbackWithResistiveStrengths:(GCDualSenseAdaptiveTriggerPositionalResistiveStrengths)positionalResistiveStrengths
    NS_SWIFT_NAME(setModeFeedback(resistiveStrengths:));
- (void)setModeWeaponWithStartPosition:(float)startPosition endPosition:(float)endPosition
    resistiveStrength:(float)resistiveStrength;
- (void)setModeVibrationWithStartPosition:(float)startPosition amplitude:(float)amplitude frequency:(float)frequency;
- (void)setModeVibrationWithAmplitudes:(GCDualSenseAdaptiveTriggerPositionalAmplitudes)positionalAmplitudes
    frequency:(float)frequency NS_SWIFT_NAME(setModeVibration(amplitudes:frequency:));
- (void)setModeSlopeFeedbackWithStartPosition:(float)startPosition endPosition:(float)endPosition
    startStrength:(float)startStrength endStrength:(float)endStrength
    NS_SWIFT_NAME(setModeSlopeFeedback(startPosition:endPosition:startStrength:endStrength:));
@property (nonatomic, readonly) float armPosition;
@property (nonatomic, readonly) GCDualSenseAdaptiveTriggerStatus status;
@end
@interface GCEventInteraction : NSObject
- (instancetype)init;
@property (nonatomic) BOOL receivesEventsInView;
@property (nonatomic) GCUIEventTypes handledEventTypes;
@end
@interface GCGameControllerActivationContext : NSObject
@property (nonatomic, readonly, nullable) NSString *previousApplicationBundleID;
@end
@interface GCKeyboard : NSObject <GCDevice>
@property (class, readonly, nullable) GCKeyboard *coalescedKeyboard NS_SWIFT_NAME(coalesced);
@property (nonatomic, readonly, nullable) GCKeyboardInput *keyboardInput;
@end
@interface GCMouse : NSObject <GCDevice>
+ (NSArray<GCMouse *> *)mice;
@property (class, readonly, nullable) GCMouse *current;
@property (nonatomic, readonly, nullable) GCMouseInput *mouseInput;
@end
@interface GCMotion : NSObject
@property (nonatomic, weak, readonly, nullable) GCController *controller;
@property (nonatomic, copy, nullable) GCMotionValueChangedHandler valueChangedHandler;
@property (nonatomic, readonly) BOOL hasAttitude;
@property (nonatomic, readonly) BOOL hasRotationRate;
@property (nonatomic, readonly) BOOL hasGravityAndUserAcceleration;
@property (nonatomic, readonly) BOOL hasAttitudeAndRotationRate;
@property (nonatomic, readonly) GCQuaternion attitude;
@property (nonatomic, readonly) GCRotationRate rotationRate;
@property (nonatomic, readonly) GCAcceleration acceleration;
@property (nonatomic, readonly) GCAcceleration gravity;
@property (nonatomic, readonly) GCAcceleration userAcceleration;
@property (nonatomic, readonly) BOOL sensorsRequireManualActivation;
@property (nonatomic) BOOL sensorsActive;
- (void)setStateFromMotion:(GCMotion *)motion NS_SWIFT_NAME(setStateFrom(_:));
- (void)setAttitude:(GCQuaternion)attitude;
- (void)setRotationRate:(GCRotationRate)rotationRate;
- (void)setAcceleration:(GCAcceleration)acceleration;
- (void)setGravity:(GCAcceleration)gravity;
- (void)setUserAcceleration:(GCAcceleration)userAcceleration;
@end
@interface GCDeviceBattery : NSObject
@property (nonatomic, readonly) float batteryLevel;
@property (nonatomic, readonly) GCDeviceBatteryState batteryState;
@end
@interface GCDeviceHaptics : NSObject
- (nullable CHHapticEngine *)createEngineWithLocality:(GCHapticsLocality)locality
    NS_SWIFT_NAME(createEngine(withLocality:));
@property (copy, readonly) NSSet<NSString *> *supportedLocalities;
@end
@interface GCDeviceLight : NSObject
@property (nonatomic, copy) GCColor *color;
@end
@interface GCColor : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithRed:(float)red green:(float)green blue:(float)blue;
@property (readonly) float red;
@property (readonly) float green;
@property (readonly) float blue;
@end
@interface GCVirtualController : NSObject
- (instancetype)initWithConfiguration:(GCVirtualControllerConfiguration *)configuration;
- (void)updateConfigurationForElement:(NSString *)element
    configuration:(GCVirtualControllerElementConfiguration * (^)(GCVirtualControllerElementConfiguration *oldConfiguration))config
    NS_SWIFT_NAME(updateConfiguration(forElement:configuration:));
@property (nonatomic, readonly, nullable) GCController *controller;
- (void)connectWithReplyHandler:(void (^_Nullable)(NSError *_Nullable error))reply
    NS_SWIFT_NAME(connect(replyHandler:));
- (void)disconnect;
- (void)setPosition:(CGPoint)position forDirectionPadElement:(NSString *)element;
- (void)setValue:(CGFloat)value forButtonElement:(NSString *)element;
+ (GCVirtualController *)virtualControllerWithConfiguration:(GCVirtualControllerConfiguration *)configuration;
@end
@interface GCVirtualControllerConfiguration : NSObject
@property (nonatomic) NSSet<NSString *> *elements;
@property (nonatomic, getter=isHidden) BOOL hidden;
@end
@interface GCVirtualControllerElementConfiguration : NSObject
@property (nonatomic, nullable) UIBezierPath *path;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) BOOL actsAsTouchpad;
@end
@interface GCGamepad : GCPhysicalInputProfile
@property (nonatomic, weak, readonly, nullable) GCController *controller;
@property (nonatomic, copy, nullable) GCGamepadValueChangedHandler valueChangedHandler;
@property (nonatomic, readonly) GCControllerButtonInput *leftShoulder;
@property (nonatomic, readonly) GCControllerButtonInput *rightShoulder;
@property (nonatomic, readonly) GCControllerDirectionPad *dpad;
@property (nonatomic, readonly) GCControllerButtonInput *buttonA;
@property (nonatomic, readonly) GCControllerButtonInput *buttonB;
@property (nonatomic, readonly) GCControllerButtonInput *buttonX;
@property (nonatomic, readonly) GCControllerButtonInput *buttonY;
@end
NS_ASSUME_NONNULL_END
#endif
