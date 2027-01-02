#import "UIKitCore_Private.h"
#include <string.h>

NSNotificationName const UIDeviceOrientationDidChangeNotification = @"UIDeviceOrientationDidChangeNotification";
NSNotificationName const UIDeviceBatteryStateDidChangeNotification = @"UIDeviceBatteryStateDidChangeNotification";
NSNotificationName const UIDeviceBatteryLevelDidChangeNotification = @"UIDeviceBatteryLevelDidChangeNotification";
NSNotificationName const UIDeviceProximityStateDidChangeNotification = @"UIDeviceProximityStateDidChangeNotification";

@implementation UIDevice {
  int _orientationUsers;
  NSUUID *_vendor;
}
@synthesize batteryMonitoringEnabled = _battery, proximityMonitoringEnabled = _proximity;
+ (UIDevice *)currentDevice {
  static UIDevice *device;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ device = [UIDevice new]; });
  return device;
}
- (NSString *)model {
  return self.userInterfaceIdiom == UIUserInterfaceIdiomPad ? @"iPad" : @"iPhone";
}
- (NSString *)name {
  return self.model;  // what apps without the entitlement get since iOS 16
}
- (NSString *)localizedModel {
  return self.model;
}
- (NSString *)systemName {
  return @"iOS";
}
- (NSString *)systemVersion {
  NSOperatingSystemVersion v = [NSProcessInfo processInfo].operatingSystemVersion;
  if (v.patchVersion) {
    return [NSString stringWithFormat:@"%ld.%ld.%ld", (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion];
  }
  return [NSString stringWithFormat:@"%ld.%ld", (long)v.majorVersion, (long)v.minorVersion];
}
- (UIDeviceOrientation)orientation {
  // Of the interface's orientations the sideways ones have the opposite name.
  switch (ApxDeviceTurned ?: ApxOrientation) {
    case UIInterfaceOrientationLandscapeLeft: return UIDeviceOrientationLandscapeRight;
    case UIInterfaceOrientationLandscapeRight: return UIDeviceOrientationLandscapeLeft;
    case UIInterfaceOrientationPortraitUpsideDown: return UIDeviceOrientationPortraitUpsideDown;
    default: return UIDeviceOrientationPortrait;
  }
}
// The way to turn the screen before iOS 16: a video player's button for the whole screen sets the "orientation" of the device
// with key-value coding. It is called with values of the interface's orientation, which means the same as the device's of
// that value. The controllers have to allow it.
- (void)setOrientation:(UIDeviceOrientation)orientation {
  if (orientation < UIDeviceOrientationPortrait || orientation > UIDeviceOrientationLandscapeRight) return;
  ApxDeviceTurned = (UIInterfaceOrientation)orientation;
  apx_log("an app turns the screen with UIDevice.orientation: devices with iOS 16 and later no longer do that");
  ApxFollowDevice();
}
- (NSUUID *)identifierForVendor {
  @synchronized(self) {  // two threads that ask first would each make one up
    if (_vendor) return _vendor;
    NSString *file = nil;
    const char *dir = apx_param("dataDir");
    if (dir) file = [[NSString stringWithUTF8String:dir] stringByAppendingPathComponent:@"Library/.vendor-id"];
    NSString *saved = file ? [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL] : nil;
    _vendor = saved ? [[NSUUID alloc] initWithUUIDString:saved] : nil;
    if (!_vendor) {
      _vendor = [NSUUID UUID];
      if (file) [_vendor.UUIDString writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    return _vendor;
  }
}
- (BOOL)isGeneratingDeviceOrientationNotifications {
  return _orientationUsers > 0;
}
- (void)beginGeneratingDeviceOrientationNotifications {
  _orientationUsers++;
}
- (void)endGeneratingDeviceOrientationNotifications {
  if (_orientationUsers > 0) _orientationUsers--;
}
- (UIDeviceBatteryState)batteryState {
  return _battery ? UIDeviceBatteryStateUnplugged : UIDeviceBatteryStateUnknown;
}
- (float)batteryLevel {
  return _battery ? 1 : -1;
}
- (BOOL)proximityState {
  return NO;
}
- (BOOL)isMultitaskingSupported {
  return YES;
}
// UNDOCUMENTED: older clients query this key before playing haptic feedback.
// The software device has no haptics, consistent with Core Haptics.
- (NSInteger)_feedbackSupportLevel { return 0; }
- (UIUserInterfaceIdiom)userInterfaceIdiom {
  return ApxMainTraits().userInterfaceIdiom;
}
- (void)playInputClick {
}
@end
