// The one screen: its size, orientation and safe area, and the traits everything inherits.
#import "UIKitCore_Private.h"
#import "UITraits_Private.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

NSNotificationName const UIScreenDidConnectNotification = @"UIScreenDidConnectNotification";
NSNotificationName const UIScreenDidDisconnectNotification = @"UIScreenDidDisconnectNotification";
NSNotificationName const UIScreenModeDidChangeNotification = @"UIScreenModeDidChangeNotification";
NSNotificationName const UIScreenBrightnessDidChangeNotification = @"UIScreenBrightnessDidChangeNotification";
NSNotificationName const UIScreenCapturedDidChangeNotification = @"UIScreenCapturedDidChangeNotification";

// Points in portrait. Drawn at 2x whatever the phone has: under emulation 3x costs twice the time.
typedef struct { const char *name; int w, h, top, bottom; BOOL pad; } Model;
static const Model kModels[] = {
    {"iPhone 16", 393, 852, 59, 34, NO},          {"iPhone 16 Pro", 402, 874, 62, 34, NO},
    {"iPhone 16 Pro Max", 440, 956, 62, 34, NO},  {"iPhone 16 Plus", 430, 932, 59, 34, NO},
    {"iPhone 16e", 390, 844, 47, 34, NO},         {"iPhone 17", 402, 874, 62, 34, NO},
    {"iPhone 17 Pro", 402, 874, 62, 34, NO},      {"iPhone 17 Pro Max", 440, 956, 62, 34, NO},
    {"iPhone Air", 420, 912, 68, 34, NO},         {"iPhone 15", 393, 852, 59, 34, NO},
    {"iPhone 15 Pro", 393, 852, 59, 34, NO},      {"iPhone 15 Pro Max", 430, 932, 59, 34, NO},
    {"iPhone 15 Plus", 430, 932, 59, 34, NO},     {"iPhone 14", 390, 844, 47, 34, NO},
    {"iPhone 14 Pro", 393, 852, 59, 34, NO},      {"iPhone 13", 390, 844, 47, 34, NO},
    {"iPhone 13 mini", 375, 812, 50, 34, NO},     {"iPhone 12", 390, 844, 47, 34, NO},
    {"iPhone 11", 414, 896, 48, 34, NO},          {"iPhone X", 375, 812, 44, 34, NO},
    {"iPhone 8", 375, 667, 20, 0, NO},            {"iPhone 8 Plus", 414, 736, 20, 0, NO},
    {"iPhone SE", 375, 667, 20, 0, NO},           {"iPhone SE (3rd generation)", 375, 667, 20, 0, NO},
    {"iPad", 820, 1180, 24, 20, YES},             {"iPad Air", 820, 1180, 24, 20, YES},
    {"iPad mini", 744, 1133, 24, 20, YES},        {"iPad Pro 11-inch", 834, 1210, 24, 20, YES},
    {"iPad Pro 13-inch", 1032, 1376, 32, 20, YES}};

static Model gModel = {"iPhone 16", 393, 852, 59, 34, NO};
static double gScale = 2;
UIInterfaceOrientation ApxOrientation = UIInterfaceOrientationPortrait, ApxDeviceTurned = UIInterfaceOrientationUnknown;
static UITraitCollection *gTraits;
static pthread_mutex_t gTraitsLock = PTHREAD_MUTEX_INITIALIZER;  // threads that draw read them too
static UITraitCollection *swapTraits(UITraitCollection *t) {
  pthread_mutex_lock(&gTraitsLock);
  UITraitCollection *before = gTraits;
  gTraits = t;
  pthread_mutex_unlock(&gTraitsLock);
  return before;
}
static UIUserInterfaceStyle gStyle;
static NSString *gTextSize;
static BOOL gRead;
static NSArray<NSArray<NSString *> *> *textSizes(void);

// An app that is not for the screen as it is, such as a game that is played sideways, starts the other way round.
static void launchTurned(void) {
  UIInterfaceOrientationMask allowed = ApxInfoOrientations(gModel.pad);
  if (allowed & (1 << ApxOrientation)) return;
  NSString *said = [NSBundle mainBundle].infoDictionary[@"UIInterfaceOrientation"];
  const UIInterfaceOrientation left = UIInterfaceOrientationLandscapeLeft, right = UIInterfaceOrientationLandscapeRight;
  const UIInterfaceOrientation first = [said isEqual:@"UIInterfaceOrientationLandscapeLeft"] ? left : right,
                               order[] = {first, left, right, UIInterfaceOrientationPortrait};
  for (int i = 0; i < 4 && !(allowed & (1 << ApxOrientation)); i++) ApxOrientation = order[i];
}
static void readLaunch(void) {
  if (gRead) return;
  gRead = YES;
  const char *dark = apx_param("appearance"), *device = apx_param("device");
  gStyle = dark && strcasecmp(dark, "dark") == 0 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
  if (device && *device && !ApxScreenSetSize(device)) {
    char line[200];
    snprintf(line, sizeof line, "unknown device %.100s: the screen stays 393x852 points", device);
    apx_log(line);
  }
  const char *held = apx_param("orientation"), *size = apx_param("textSize");  // of before a `restart`
  if (held && *held) ApxOrientation = ApxDeviceTurned = (UIInterfaceOrientation)atoi(held);
  for (NSArray<NSString *> *s in size ? textSizes() : nil)
    if (!strcmp(s[0].UTF8String, size)) gTextSize = s[1];
  launchTurned();
}
const char *ApxScreenDeviceName(void) {
  readLaunch();
  return gModel.name;
}
int ApxScreenSetSize(const char *spec) {
  gRead = YES;
  if (!strcasecmp(spec, "phone")) spec = "iPhone 16";
  if (!strcasecmp(spec, "tablet")) spec = "iPad";
  for (size_t i = 0; i < sizeof kModels / sizeof *kModels; i++) {
    if (strcasecmp(kModels[i].name, spec) != 0) continue;
    gModel = kModels[i];
    gScale = 2;
    swapTraits(nil);
    return 1;
  }
  double w, h, scale = 2;
  char junk;
  int n = sscanf(spec, "%lfx%lf@%lf%c", &w, &h, &scale, &junk);
  if (n != 3) {
    scale = 2;
    n = sscanf(spec, "%lfx%lf%c", &w, &h, &junk) == 2 ? 2 : 0;
  }
  if (!n || !(w >= 100 && h >= 100 && w <= 8192 && h <= 8192 && scale >= 1 && scale <= 4)) return 0;
  double pw = w / scale, ph = h / scale;
  BOOL pad = fmin(pw, ph) >= 700, tall = !pad && fmax(pw, ph) >= 800;
  static char name[40];
  snprintf(name, sizeof name, "%gx%g", w, h);
  // Given wide: the screen of that size held upright, turned.
  gModel =
      (Model){name, (int)fmin(pw, ph), (int)fmax(pw, ph), tall ? 59 : pad ? 24 : 20, tall ? 34 : pad ? 20 : 0, pad};
  ApxOrientation = pw > ph ? UIInterfaceOrientationLandscapeRight : UIInterfaceOrientationPortrait;
  gScale = scale;
  swapTraits(nil);
  return 1;
}
static CGSize points(void) {
  readLaunch();
  BOOL wide = UIInterfaceOrientationIsLandscape(ApxOrientation);
  return wide ? CGSizeMake(gModel.h, gModel.w) : CGSizeMake(gModel.w, gModel.h);
}
void ApxScreenSize(int *w, int *h, double *scale) {
  CGSize s = points();
  *w = (int)round(s.width * gScale);
  *h = (int)round(s.height * gScale);
  *scale = gScale;
}
UIEdgeInsets ApxScreenSafeArea(void) {
  readLaunch();
  if (gModel.pad) return UIEdgeInsetsMake(gModel.top, 0, gModel.bottom, 0);
  if (!UIInterfaceOrientationIsLandscape(ApxOrientation)) return UIEdgeInsetsMake(gModel.top, 0, gModel.bottom, 0);
  if (!gModel.bottom) return UIEdgeInsetsZero;
  return UIEdgeInsetsMake(0, gModel.top, 21, gModel.top);
}

// ---- Traits ----
UITraitCollection *ApxMainTraits(void) {
  pthread_mutex_lock(&gTraitsLock);
  UITraitCollection *known = gTraits;
  pthread_mutex_unlock(&gTraitsLock);
  if (known) return known;
  readLaunch();
  BOOL wide = UIInterfaceOrientationIsLandscape(ApxOrientation);
  if (!gTextSize) gTextSize = UIContentSizeCategoryLarge;
  const char *locale = apx_param("locale");
  BOOL rtl = locale && [NSLocale characterDirectionForLanguage:@(locale)] == NSLocaleLanguageDirectionRightToLeft;
  UITraitCollection *t = [UITraitCollection traitCollectionWithTraits:^(id<UIMutableTraits> m) {
    m.userInterfaceIdiom = gModel.pad ? UIUserInterfaceIdiomPad : UIUserInterfaceIdiomPhone;
    m.userInterfaceStyle = gStyle;
    m.layoutDirection =
        rtl ? UITraitEnvironmentLayoutDirectionRightToLeft : UITraitEnvironmentLayoutDirectionLeftToRight;
    m.displayScale = gScale;
    // Of the phones only the large ones are regular when held sideways.
    m.horizontalSizeClass = gModel.pad || (wide && gModel.w >= 414) ? UIUserInterfaceSizeClassRegular
                                                                    : UIUserInterfaceSizeClassCompact;
    m.verticalSizeClass = gModel.pad || !wide ? UIUserInterfaceSizeClassRegular : UIUserInterfaceSizeClassCompact;
    m.forceTouchCapability = UIForceTouchCapabilityUnavailable;
    m.preferredContentSizeCategory = gTextSize;
    m.displayGamut = UIDisplayGamutSRGB;
    m.accessibilityContrast = UIAccessibilityContrastNormal;
    m.userInterfaceLevel = UIUserInterfaceLevelBase;
    m.legibilityWeight = UILegibilityWeightRegular;
    m.activeAppearance = UIUserInterfaceActiveAppearanceActive;
  }];
  if (apx_is_main_thread()) swapTraits(t);  // another thread may have begun before a change and be late
  return t;
}
void ApxTraitsUpdate(void (^change)(void)) {
  UITraitCollection *before = ApxMainTraits();
  change();
  const char *dark = apx_param("appearance");
  gStyle = dark && strcasecmp(dark, "dark") == 0 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
  swapTraits(nil);
  if ([ApxMainTraits() isEqual:before]) return;
  ApxCASetDirty();
  if (ApxScene) ApxTellScene(ApxScene, ApxMergedTraits(before, ApxOverridesOf(ApxScene)));
  for (UIWindow *w in [ApxWindows copy]) [w _apxTraitsChanged:before];
}
// The names are those of `simctl ui DEVICE content_size`.
static NSArray<NSArray<NSString *> *> *textSizes(void) {
  return @[
    @[ @"extra-small", UIContentSizeCategoryExtraSmall ], @[ @"small", UIContentSizeCategorySmall ],
    @[ @"medium", UIContentSizeCategoryMedium ], @[ @"large", UIContentSizeCategoryLarge ],
    @[ @"extra-large", UIContentSizeCategoryExtraLarge ],
    @[ @"extra-extra-large", UIContentSizeCategoryExtraExtraLarge ],
    @[ @"extra-extra-extra-large", UIContentSizeCategoryExtraExtraExtraLarge ],
    @[ @"accessibility-medium", UIContentSizeCategoryAccessibilityMedium ],
    @[ @"accessibility-large", UIContentSizeCategoryAccessibilityLarge ],
    @[ @"accessibility-extra-large", UIContentSizeCategoryAccessibilityExtraLarge ],
    @[ @"accessibility-extra-extra-large", UIContentSizeCategoryAccessibilityExtraExtraLarge ],
    @[ @"accessibility-extra-extra-extra-large", UIContentSizeCategoryAccessibilityExtraExtraExtraLarge ]
  ];
}
const char *ApxTextSizeName(void) {
  for (NSArray<NSString *> *s in textSizes())
    if ([s[1] isEqual:ApxMainTraits().preferredContentSizeCategory]) return s[0].UTF8String;
  return "";
}
// The shared snapshot/crawl matrix expresses Dynamic Type as a multiplier of Body at Large.
BOOL ApxSetFontScale(double scale) {
  static const int body[] = {14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53};
  if (!isfinite(scale) || scale <= 0) return NO;
  size_t i = 0;
  while (i + 1 < sizeof body / sizeof *body && scale * 34 >= body[i] + body[i + 1]) i++;
  return ApxSetTextSize(textSizes()[i][0].UTF8String);
}
BOOL ApxSetTextSize(const char *name) {
  for (NSArray<NSString *> *s in textSizes()) {
    if (strcmp(s[0].UTF8String, name)) continue;
    if (!strcmp(name, ApxTextSizeName())) return YES;
    apx_set_param("textSize", name);
    ApxTraitsUpdate(^{ gTextSize = s[1]; });
    [[NSNotificationCenter defaultCenter]
        postNotificationName:UIContentSizeCategoryDidChangeNotification
                      object:[UIApplication sharedApplication]
                    userInfo:@{UIContentSizeCategoryNewValueKey : s[1]}];
    return YES;
  }
  return NO;
}
typedef struct { Model model; double scale; UIInterfaceOrientation orientation; } Screen;
static void setScreen(Screen s) {
  gModel = s.model;
  gScale = s.scale;
  ApxOrientation = s.orientation;
  swapTraits(nil);
}
// The controllers hear of it before it happens. The windows then have their new size at once: only what the app animates
// alongside takes time. NO when `change` did nothing.
static BOOL changeScreen(BOOL (^change)(void)) {
  UITraitCollection *before = ApxMainTraits(), *traits;
  Screen old = {gModel, gScale, ApxOrientation}, new;
  if (!change()) return NO;
  swapTraits(nil);
  traits = ApxMainTraits();
  new = (Screen){gModel, gScale, ApxOrientation};
  CGSize size = points();
  setScreen(old);
  void (^changed)(void) = apx_vc_screen_will_change(size, traits, new.orientation);
  ApxTraitsUpdate(^{ setScreen(new); });
  if (new.orientation != old.orientation)
    [[NSNotificationCenter defaultCenter] postNotificationName:UIDeviceOrientationDidChangeNotification
                                                        object:[UIDevice currentDevice]];
  for (UIWindow *w in [ApxWindows copy]) [w _apxScreenChanged];
  if (new.orientation != old.orientation) ApxSceneChanged(old.orientation, before);
  ApxSceneGeometryChanged();
  ApxCASetDirty();
  changed();
  return YES;
}
static BOOL gForced;  // the interface is not as the device is held, for the sake of a controller that wants it so
static void turn(UIInterfaceOrientation to, BOOL forced) {
  gForced = forced;
  if (to != ApxOrientation) changeScreen(^BOOL { ApxOrientation = to; return YES; });
}
void ApxDeviceHeld(UIInterfaceOrientation how) {
  ApxDeviceTurned = how;
  char number[8];
  snprintf(number, sizeof number, "%d", (int)how);
  apx_set_param("orientation", number);
}
void ApxScreenRotate(UIInterfaceOrientation to) {
  ApxDeviceHeld(to);
  turn(to, NO);
}
// The window whose controller decides. One that lies over the app's own, such as an alert or a floating button, does
// not, although it may be the key window.
static UIWindow *turningWindow(void) {
  UIWindow *key = ApxMainWindow();
  if (key.windowLevel <= UIWindowLevelNormal) return key;
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator)
    if (w.windowLevel == UIWindowLevelNormal && w.rootViewController) return w;
  return key;
}
BOOL ApxOrientationLocked(void) {
  UIViewController *decides = apx_vc_that_turns(turningWindow());
  for (int depth = 0; decides && depth < 100; depth++) {
    UIViewController *child = decides.childViewControllerForInterfaceOrientationLock;
    if (!child || child == decides) break;
    decides = child;
  }
  return decides.prefersInterfaceOrientationLocked;
}
static BOOL gStayed;  // the device was turned while the interface was locked
static BOOL supported(UIInterfaceOrientation to) {
  UIWindow *w = turningWindow();
  UIInterfaceOrientationMask allowed = [[UIApplication sharedApplication] supportedInterfaceOrientationsForWindow:w];
  UIViewController *decides = apx_vc_that_turns(w);
  if (decides) allowed &= decides.supportedInterfaceOrientations;
  return (allowed & (1 << to)) != 0;
}
BOOL ApxOrientationAllowed(UIInterfaceOrientation to) {
  if (!supported(to)) return NO;
  if (to == ApxOrientation || !ApxOrientationLocked() || !supported(ApxOrientation)) return YES;
  gStayed = YES;
  return NO;
}
void ApxFollowDevice(void) {
  if (!ApxDeviceTurned) ApxDeviceTurned = ApxOrientation;
  if (ApxOrientationAllowed(ApxDeviceTurned)) return turn(ApxDeviceTurned, NO);
  if (ApxOrientationAllowed(ApxOrientation)) return;
  const UIInterfaceOrientation all[] = {apx_vc_that_turns(turningWindow()).preferredInterfaceOrientationForPresentation,
                                        UIInterfaceOrientationPortrait, UIInterfaceOrientationLandscapeRight,
                                        UIInterfaceOrientationLandscapeLeft, UIInterfaceOrientationPortraitUpsideDown};
  for (int i = 0; i < 5; i++)
    if (all[i] && ApxOrientationAllowed(all[i])) return turn(all[i], YES);
}
void ApxFollowTop(void) {
  if (gForced || gStayed || !ApxOrientationAllowed(ApxOrientation)) {
    gStayed = NO;
    ApxFollowDevice();
  }
  ApxSceneGeometryChanged();  // it may be locked now, or no longer
}
int ApxScreenResize(const char *spec) {
  UIInterfaceOrientation was = ApxOrientation;
  if (!changeScreen(^BOOL { return ApxScreenSetSize(spec) != 0; })) return 0;
  apx_set_param("device", spec);
  if (ApxOrientation != was) ApxDeviceHeld(ApxOrientation);  // a size that is given wide is a device held sideways
  return 1;
}

// ---- UIScreen ----
@implementation UIScreenMode {
  CGSize _size;
}
@synthesize size = _size;
- (instancetype)init {
  if ((self = [super init])) {
    int w, h;
    double scale;
    ApxScreenSize(&w, &h, &scale);
    _size = CGSizeMake(w, h);
  }
  return self;
}
- (CGFloat)pixelAspectRatio {
  return 1;
}
@end

@interface ApxScreenSpace : NSObject <UICoordinateSpace>
@end
@implementation ApxScreenSpace
- (CGRect)bounds {
  return [UIScreen mainScreen].bounds;
}
// Every other space is a view (or this one): a window at the screen's origin has its coordinates.
- (CGPoint)convertPoint:(CGPoint)p toCoordinateSpace:(id<UICoordinateSpace>)space {
  return [(id)space isKindOfClass:[UIView class]] ? [(UIView *)space convertPoint:p fromCoordinateSpace:self] : p;
}
- (CGPoint)convertPoint:(CGPoint)p fromCoordinateSpace:(id<UICoordinateSpace>)space {
  return [(id)space isKindOfClass:[UIView class]] ? [(UIView *)space convertPoint:p toCoordinateSpace:self] : p;
}
- (CGRect)convertRect:(CGRect)r toCoordinateSpace:(id<UICoordinateSpace>)space {
  return [(id)space isKindOfClass:[UIView class]] ? [(UIView *)space convertRect:r fromCoordinateSpace:self] : r;
}
- (CGRect)convertRect:(CGRect)r fromCoordinateSpace:(id<UICoordinateSpace>)space {
  return [(id)space isKindOfClass:[UIView class]] ? [(UIView *)space convertRect:r toCoordinateSpace:self] : r;
}
@end

@implementation UIScreen {
  CGFloat _brightness;
  ApxScreenSpace *_space;
}
@synthesize wantsSoftwareDimming = _dimming;
+ (UIScreen *)mainScreen {
  static UIScreen *screen;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    screen = [[UIScreen alloc] init];
    screen->_brightness = 0.5;
    screen->_space = [ApxScreenSpace new];
  });
  return screen;
}
+ (NSArray<UIScreen *> *)screens {
  return @[ [self mainScreen] ];
}
- (CGRect)bounds {
  CGSize s = points();
  return CGRectMake(0, 0, s.width, s.height);
}
- (CGFloat)scale {
  readLaunch();
  return gScale;
}
- (CGFloat)nativeScale {
  return self.scale;
}
- (CGRect)nativeBounds {
  readLaunch();
  return CGRectMake(0, 0, gModel.w * gScale, gModel.h * gScale);
}
- (CGRect)applicationFrame {
  CGRect b = self.bounds;
  double top = UIInterfaceOrientationIsLandscape(ApxOrientation) ? 0 : ApxScreenSafeArea().top;
  return CGRectMake(0, top, b.size.width, b.size.height - top);
}
- (UIScreenMode *)currentMode {
  return [UIScreenMode new];
}
- (void)setCurrentMode:(UIScreenMode *)mode {
}
- (UIScreenMode *)preferredMode {
  return [UIScreenMode new];
}
- (NSArray<UIScreenMode *> *)availableModes {
  return @[ [UIScreenMode new] ];
}
- (UIScreen *)mirroredScreen {
  return nil;
}
- (BOOL)isCaptured {
  return NO;
}
- (CGFloat)brightness {
  return _brightness;
}
- (void)setBrightness:(CGFloat)b {
  _brightness = fmin(1, fmax(0, b));
  [[NSNotificationCenter defaultCenter] postNotificationName:UIScreenBrightnessDidChangeNotification object:self];
}
- (id<UICoordinateSpace>)coordinateSpace {
  return _space;
}
- (id<UICoordinateSpace>)fixedCoordinateSpace {
  return _space;
}
- (CGFloat)potentialEDRHeadroom { return 1; }
- (CGFloat)currentEDRHeadroom { return 1; }
- (NSInteger)maximumFramesPerSecond {
  return 60;
}
- (UITraitCollection *)traitCollection {
  return ApxMainTraits();
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
}
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel {
  return [CADisplayLink displayLinkWithTarget:target selector:sel];
}
- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates {
  UIWindow *w = ApxMainWindow();
  return w ? [w snapshotViewAfterScreenUpdates:afterUpdates] : [[UIView alloc] initWithFrame:self.bounds];
}
@end
