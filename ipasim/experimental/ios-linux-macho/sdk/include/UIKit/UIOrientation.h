#ifndef APX_UIORIENTATION_H
#define APX_UIORIENTATION_H
#import <Foundation/Foundation.h>
typedef NS_ENUM(NSInteger, UIDeviceOrientation) {
  UIDeviceOrientationUnknown, UIDeviceOrientationPortrait, UIDeviceOrientationPortraitUpsideDown,
  UIDeviceOrientationLandscapeLeft, UIDeviceOrientationLandscapeRight, UIDeviceOrientationFaceUp,
  UIDeviceOrientationFaceDown
};
typedef NS_ENUM(NSInteger, UIInterfaceOrientation) {
  UIInterfaceOrientationUnknown = UIDeviceOrientationUnknown,
  UIInterfaceOrientationPortrait = UIDeviceOrientationPortrait,
  UIInterfaceOrientationPortraitUpsideDown = UIDeviceOrientationPortraitUpsideDown,
  UIInterfaceOrientationLandscapeLeft = UIDeviceOrientationLandscapeRight,
  UIInterfaceOrientationLandscapeRight = UIDeviceOrientationLandscapeLeft
};
typedef NS_OPTIONS(NSUInteger, UIInterfaceOrientationMask) {
  UIInterfaceOrientationMaskPortrait = (1 << UIInterfaceOrientationPortrait),
  UIInterfaceOrientationMaskLandscapeLeft = (1 << UIInterfaceOrientationLandscapeLeft),
  UIInterfaceOrientationMaskLandscapeRight = (1 << UIInterfaceOrientationLandscapeRight),
  UIInterfaceOrientationMaskPortraitUpsideDown = (1 << UIInterfaceOrientationPortraitUpsideDown),
  UIInterfaceOrientationMaskLandscape = (UIInterfaceOrientationMaskLandscapeLeft | UIInterfaceOrientationMaskLandscapeRight),
  UIInterfaceOrientationMaskAll = (UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscape |
                                   UIInterfaceOrientationMaskPortraitUpsideDown),
  UIInterfaceOrientationMaskAllButUpsideDown = (UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscape)
};
static inline BOOL UIDeviceOrientationIsPortrait(UIDeviceOrientation o) NS_SWIFT_NAME(getter:UIDeviceOrientation.isPortrait(self:)) {
  return o == UIDeviceOrientationPortrait || o == UIDeviceOrientationPortraitUpsideDown;
}
static inline BOOL UIDeviceOrientationIsLandscape(UIDeviceOrientation o) NS_SWIFT_NAME(getter:UIDeviceOrientation.isLandscape(self:)) {
  return o == UIDeviceOrientationLandscapeLeft || o == UIDeviceOrientationLandscapeRight;
}
static inline BOOL UIDeviceOrientationIsFlat(UIDeviceOrientation o) NS_SWIFT_NAME(getter:UIDeviceOrientation.isFlat(self:)) {
  return o == UIDeviceOrientationFaceUp || o == UIDeviceOrientationFaceDown;
}
static inline BOOL UIDeviceOrientationIsValidInterfaceOrientation(UIDeviceOrientation o)
    NS_SWIFT_NAME(getter:UIDeviceOrientation.isValidInterfaceOrientation(self:)) {
  return UIDeviceOrientationIsPortrait(o) || UIDeviceOrientationIsLandscape(o);
}
static inline BOOL UIInterfaceOrientationIsPortrait(UIInterfaceOrientation o)
    NS_SWIFT_NAME(getter:UIInterfaceOrientation.isPortrait(self:)) {
  return o == UIInterfaceOrientationPortrait || o == UIInterfaceOrientationPortraitUpsideDown;
}
static inline BOOL UIInterfaceOrientationIsLandscape(UIInterfaceOrientation o)
    NS_SWIFT_NAME(getter:UIInterfaceOrientation.isLandscape(self:)) {
  return o == UIInterfaceOrientationLandscapeLeft || o == UIInterfaceOrientationLandscapeRight;
}
#endif
