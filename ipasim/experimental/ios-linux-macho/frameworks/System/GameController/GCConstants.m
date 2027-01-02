// Names of elements, kinds of devices and notifications. UNDOCUMENTED: what most of them are, so an element's name is what a person would
// call it, and others are their own names.
#import <GameController/GameController.h>
#import "GCKeys.h"

NSString *const GCControllerDidConnectNotification = @"GCControllerDidConnectNotification";
NSString *const GCControllerDidDisconnectNotification = @"GCControllerDidDisconnectNotification";
NSString *const GCKeyboardDidConnectNotification = @"GCKeyboardDidConnectNotification";
NSString *const GCKeyboardDidDisconnectNotification = @"GCKeyboardDidDisconnectNotification";
NSString *const GCMouseDidConnectNotification = @"GCMouseDidConnectNotification";
NSString *const GCMouseDidDisconnectNotification = @"GCMouseDidDisconnectNotification";
GCInputButtonName GCInputButtonA = (NSString<GCButtonElementName> *)@"Button A";
GCInputButtonName GCInputButtonB = (NSString<GCButtonElementName> *)@"Button B";
GCInputButtonName GCInputButtonX = (NSString<GCButtonElementName> *)@"Button X";
GCInputButtonName GCInputButtonY = (NSString<GCButtonElementName> *)@"Button Y";
NSString *const GCInputDirectionalDpad = @"Direction Pad";
GCInputDirectionPadName GCInputLeftThumbstick = (NSString<GCDirectionPadElementName> *)@"Left Thumbstick";
GCInputDirectionPadName GCInputRightThumbstick = (NSString<GCDirectionPadElementName> *)@"Right Thumbstick";
GCInputButtonName GCInputLeftShoulder = (NSString<GCButtonElementName> *)@"Left Shoulder";
GCInputButtonName GCInputRightShoulder = (NSString<GCButtonElementName> *)@"Right Shoulder";
GCInputButtonName GCInputLeftTrigger = (NSString<GCButtonElementName> *)@"Left Trigger";
GCInputButtonName GCInputRightTrigger = (NSString<GCButtonElementName> *)@"Right Trigger";
GCInputButtonName GCInputLeftThumbstickButton = (NSString<GCButtonElementName> *)@"Left Thumbstick Button";
GCInputButtonName GCInputRightThumbstickButton = (NSString<GCButtonElementName> *)@"Right Thumbstick Button";
GCInputButtonName GCInputButtonHome = (NSString<GCButtonElementName> *)@"Button Home";
GCInputButtonName GCInputButtonMenu = (NSString<GCButtonElementName> *)@"Button Menu";
GCInputButtonName GCInputButtonOptions = (NSString<GCButtonElementName> *)@"Button Options";
GCInputDirectionPadName GCInputDirectionPad = (NSString<GCDirectionPadElementName> *)@"Direction Pad";
GCInputButtonName GCInputButtonShare = (NSString<GCButtonElementName> *)@"Button Share";
GCInputButtonName GCInputXboxPaddleOne = (NSString<GCButtonElementName> *)@"Paddle 1";
GCInputButtonName GCInputXboxPaddleTwo = (NSString<GCButtonElementName> *)@"Paddle 2";
GCInputButtonName GCInputXboxPaddleThree = (NSString<GCButtonElementName> *)@"Paddle 3";
GCInputButtonName GCInputXboxPaddleFour = (NSString<GCButtonElementName> *)@"Paddle 4";
GCInputDirectionPadName GCInputDualShockTouchpadOne = (NSString<GCDirectionPadElementName> *)@"Touchpad 1";
GCInputDirectionPadName GCInputDualShockTouchpadTwo = (NSString<GCDirectionPadElementName> *)@"Touchpad 2";
GCInputButtonName GCInputDualShockTouchpadButton = (NSString<GCButtonElementName> *)@"Touchpad Button";
NSString *const GCInputMicroGamepadDpad = @"Direction Pad";
NSString *const GCInputMicroGamepadButtonA = @"Button A";
NSString *const GCInputMicroGamepadButtonX = @"Button X";
NSString *const GCInputMicroGamepadButtonMenu = @"Button Menu";
NSString *const GCInputDirectionalCenterButton = @"GCInputDirectionalCenterButton";
NSString *const GCInputDirectionalTouchSurfaceButton = @"GCInputDirectionalTouchSurfaceButton";
NSString *const GCInputDirectionalCardinalDpad = @"GCInputDirectionalCardinalDpad";
GCInputButtonName GCInputLeftBumper = (NSString<GCButtonElementName> *)@"GCInputLeftBumper";
GCInputButtonName GCInputRightBumper = (NSString<GCButtonElementName> *)@"GCInputRightBumper";
GCInputButtonName GCInputLeftPaddle = (NSString<GCButtonElementName> *)@"GCInputLeftPaddle";
GCInputButtonName GCInputRightPaddle = (NSString<GCButtonElementName> *)@"GCInputRightPaddle";
GCInputButtonName GCInputLeftSideButton = (NSString<GCButtonElementName> *)@"GCInputLeftSideButton";
GCInputButtonName GCInputRightSideButton = (NSString<GCButtonElementName> *)@"GCInputRightSideButton";
GCInputButtonName GCInputPedalAccelerator = (NSString<GCButtonElementName> *)@"GCInputPedalAccelerator";
GCInputButtonName GCInputPedalBrake = (NSString<GCButtonElementName> *)@"GCInputPedalBrake";
GCInputButtonName GCInputPedalClutch = (NSString<GCButtonElementName> *)@"GCInputPedalClutch";
GCHapticsLocality const GCHapticsLocalityDefault = @"GCHapticsLocalityDefault";
GCHapticsLocality const GCHapticsLocalityAll = @"GCHapticsLocalityAll";
GCHapticsLocality const GCHapticsLocalityHandles = @"GCHapticsLocalityHandles";
GCHapticsLocality const GCHapticsLocalityLeftHandle = @"GCHapticsLocalityLeftHandle";
GCHapticsLocality const GCHapticsLocalityRightHandle = @"GCHapticsLocalityRightHandle";
GCHapticsLocality const GCHapticsLocalityTriggers = @"GCHapticsLocalityTriggers";
GCHapticsLocality const GCHapticsLocalityLeftTrigger = @"GCHapticsLocalityLeftTrigger";
GCHapticsLocality const GCHapticsLocalityRightTrigger = @"GCHapticsLocalityRightTrigger";
NSString *const GCProductCategoryDualShock4 = @"DualShock 4";
NSString *const GCProductCategoryDualSense = @"DualSense";
NSString *const GCProductCategoryMFi = @"MFi";
NSString *const GCProductCategoryXboxOne = @"Xbox One";
NSString *const GCProductCategoryArcadeStick = @"GCProductCategoryArcadeStick";
NSString *const GCProductCategoryKeyboard = @"Keyboard";
NSString *const GCProductCategoryMouse = @"Mouse";
NSString *const GCProductCategorySiriRemote1stGen = @"GCProductCategorySiriRemote1stGen";
NSString *const GCProductCategorySiriRemote2ndGen = @"GCProductCategorySiriRemote2ndGen";
NSString *const GCProductCategoryControlCenterRemote = @"GCProductCategoryControlCenterRemote";
NSString *const GCProductCategoryUniversalElectronicsRemote = @"GCProductCategoryUniversalElectronicsRemote";
NSString *const GCProductCategoryCoalescedRemote = @"GCProductCategoryCoalescedRemote";
NSString *const GCControllerDidBecomeCurrentNotification = @"GCControllerDidBecomeCurrentNotification";
NSString *const GCControllerDidStopBeingCurrentNotification = @"GCControllerDidStopBeingCurrentNotification";
NSString *const GCControllerUserCustomizationsDidChangeNotification = @"GCControllerUserCustomizationsDidChangeNotification";
NSString *const GCMouseDidBecomeCurrentNotification = @"GCMouseDidBecomeCurrentNotification";
NSString *const GCMouseDidStopBeingCurrentNotification = @"GCMouseDidStopBeingCurrentNotification";
NSString *const GCProductCategoryHID = @"HID";
NSString *const GCProductCategorySpatialController = @"GCProductCategorySpatialController";
GCInputButtonName GCInputGripButton = (NSString<GCButtonElementName> *)@"GCInputGripButton";
GCInputDirectionPadName GCInputThumbstick = (NSString<GCDirectionPadElementName> *)@"GCInputThumbstick";
GCInputButtonName GCInputThumbstickButton = (NSString<GCButtonElementName> *)@"GCInputThumbstickButton";
GCInputButtonName GCInputTrigger = (NSString<GCButtonElementName> *)@"GCInputTrigger";
// Of iOS 18's controllers and of racing wheels, which this header does not declare.
NSString *const GCInputSteeringWheel = @"GCInputSteeringWheel";
NSString *const GCInputShifter = @"GCInputShifter";
NSString *const GCProductCategoryHid = @"HID";
NSString *const GCRacingWheelDidConnectNotification = @"GCRacingWheelDidConnectNotification";
NSString *const GCRacingWheelDidDisconnectNotification = @"GCRacingWheelDidDisconnectNotification";
const float GCHapticDurationInfinite = __FLT_MAX__;
const GCPoint2 GCPoint2Zero = {0, 0};
NSString *NSStringFromGCPoint2(GCPoint2 p) { return [NSString stringWithFormat:@"{%g, %g}", p.x, p.y]; }
GCInputButtonName GCInputArcadeButtonName(NSInteger row, NSInteger column) {
  return (id)[NSString stringWithFormat:@"Arcade Button %ld,%ld", (long)row, (long)column];
}
GCInputButtonName GCInputBackLeftButton(NSInteger position) { return (id)[NSString stringWithFormat:@"Back Left Button %ld", (long)position]; }
GCInputButtonName GCInputBackRightButton(NSInteger position) { return (id)[NSString stringWithFormat:@"Back Right Button %ld", (long)position]; }

#define K(code, name, usage) const GCKeyCode GCKeyCode##code = usage;
APX_GC_KEYS(K)
#undef K
#define K(code, name, usage) NSString *const GCKey##name = @#name;
APX_GC_KEYS(K)
