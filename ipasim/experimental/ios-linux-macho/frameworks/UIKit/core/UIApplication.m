// The application's life: UIApplicationMain, activation and background, scenes' share of both, URLs and actions.
#import "UIKitCore_Private.h"
#import <objc/message.h>
#include <float.h>
#include <stdio.h>
#include <string.h>

const UIBackgroundTaskIdentifier UIBackgroundTaskInvalid = 0;
const NSTimeInterval UIMinimumKeepAliveTimeout = 600, UIApplicationBackgroundFetchIntervalMinimum = 0,
                     UIApplicationBackgroundFetchIntervalNever = DBL_MAX;
NSRunLoopMode const UITrackingRunLoopMode = @"UITrackingRunLoopMode";
NSNotificationName const
    UIApplicationDidEnterBackgroundNotification = @"UIApplicationDidEnterBackgroundNotification",
    UIApplicationWillEnterForegroundNotification = @"UIApplicationWillEnterForegroundNotification",
    UIApplicationDidFinishLaunchingNotification = @"UIApplicationDidFinishLaunchingNotification",
    UIApplicationDidBecomeActiveNotification = @"UIApplicationDidBecomeActiveNotification",
    UIApplicationWillResignActiveNotification = @"UIApplicationWillResignActiveNotification",
    UIApplicationDidReceiveMemoryWarningNotification = @"UIApplicationDidReceiveMemoryWarningNotification",
    UIApplicationWillTerminateNotification = @"UIApplicationWillTerminateNotification",
    UIApplicationSignificantTimeChangeNotification = @"UIApplicationSignificantTimeChangeNotification",
    UIApplicationWillChangeStatusBarOrientationNotification =
        @"UIApplicationWillChangeStatusBarOrientationNotification",
    UIApplicationDidChangeStatusBarOrientationNotification = @"UIApplicationDidChangeStatusBarOrientationNotification",
    UIApplicationWillChangeStatusBarFrameNotification = @"UIApplicationWillChangeStatusBarFrameNotification",
    UIApplicationDidChangeStatusBarFrameNotification = @"UIApplicationDidChangeStatusBarFrameNotification",
    UIApplicationBackgroundRefreshStatusDidChangeNotification =
        @"UIApplicationBackgroundRefreshStatusDidChangeNotification",
    UIApplicationProtectedDataWillBecomeUnavailable = @"UIApplicationProtectedDataWillBecomeUnavailable",
    UIApplicationProtectedDataDidBecomeAvailable = @"UIApplicationProtectedDataDidBecomeAvailable",
    UIApplicationUserDidTakeScreenshotNotification = @"UIApplicationUserDidTakeScreenshotNotification";
NSString *const UIApplicationStatusBarOrientationUserInfoKey = @"UIApplicationStatusBarOrientationUserInfoKey",
                *const UIApplicationStatusBarFrameUserInfoKey = @"UIApplicationStatusBarFrameUserInfoKey";
UIApplicationLaunchOptionsKey const
    UIApplicationLaunchOptionsURLKey = @"UIApplicationLaunchOptionsURLKey",
    UIApplicationLaunchOptionsSourceApplicationKey = @"UIApplicationLaunchOptionsSourceApplicationKey",
    UIApplicationLaunchOptionsRemoteNotificationKey = @"UIApplicationLaunchOptionsRemoteNotificationKey",
    UIApplicationLaunchOptionsLocalNotificationKey = @"UIApplicationLaunchOptionsLocalNotificationKey",
    UIApplicationLaunchOptionsAnnotationKey = @"UIApplicationLaunchOptionsAnnotationKey",
    UIApplicationLaunchOptionsLocationKey = @"UIApplicationLaunchOptionsLocationKey",
    UIApplicationLaunchOptionsShortcutItemKey = @"UIApplicationLaunchOptionsShortcutItemKey",
    UIApplicationLaunchOptionsUserActivityDictionaryKey = @"UIApplicationLaunchOptionsUserActivityDictionaryKey",
    UIApplicationLaunchOptionsUserActivityTypeKey = @"UIApplicationLaunchOptionsUserActivityTypeKey";
NSString *const UIApplicationOpenSettingsURLString = @"app-settings:",
                *const UIApplicationOpenNotificationSettingsURLString = @"app-settings:notifications";
UIApplicationOpenURLOptionsKey const
    UIApplicationOpenURLOptionsSourceApplicationKey = @"UIApplicationOpenURLOptionsSourceApplicationKey",
    UIApplicationOpenURLOptionsAnnotationKey = @"UIApplicationOpenURLOptionsAnnotationKey",
    UIApplicationOpenURLOptionsOpenInPlaceKey = @"UIApplicationOpenURLOptionsOpenInPlaceKey";
UIApplicationOpenExternalURLOptionsKey const UIApplicationOpenURLOptionUniversalLinksOnly =
    @"UIApplicationOpenURLOptionUniversalLinksOnly";
UIApplicationExtensionPointIdentifier const UIApplicationKeyboardExtensionPointIdentifier =
    @"com.apple.keyboard-service";

@implementation UIApplicationShortcutIcon
+ (instancetype)iconWithType:(UIApplicationShortcutIconType)type {
  return [self new];
}
+ (instancetype)iconWithTemplateImageName:(NSString *)name {
  return [self new];
}
+ (instancetype)iconWithSystemImageName:(NSString *)name {
  return [self new];
}
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
@end
@interface UIApplicationShortcutItem () {
 @package
  NSString *_type, *_title, *_subtitle;
  UIApplicationShortcutIcon *_icon;
  NSDictionary *_info;
  id _target;
}
@end
@implementation UIApplicationShortcutItem
@synthesize type = _type, localizedTitle = _title, localizedSubtitle = _subtitle, icon = _icon, userInfo = _info,
            targetContentIdentifier = _target;
- (instancetype)initWithType:(NSString *)type
              localizedTitle:(NSString *)title
           localizedSubtitle:(NSString *)subtitle
                        icon:(UIApplicationShortcutIcon *)icon
                    userInfo:(NSDictionary<NSString *, id<NSSecureCoding>> *)info {
  if ((self = [super init])) {
    _type = [type copy];
    _title = [title copy];
    _subtitle = [subtitle copy];
    _icon = icon;
    _info = [info copy];
  }
  return self;
}
- (instancetype)initWithType:(NSString *)type localizedTitle:(NSString *)title {
  return [self initWithType:type localizedTitle:title localizedSubtitle:nil icon:nil userInfo:nil];
}
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
@end
@implementation UIMutableApplicationShortcutItem
@dynamic type, localizedTitle, localizedSubtitle, icon, userInfo, targetContentIdentifier;
- (void)setType:(NSString *)type { _type = [type copy]; }
- (void)setLocalizedTitle:(NSString *)title { _title = [title copy]; }
- (void)setLocalizedSubtitle:(NSString *)subtitle { _subtitle = [subtitle copy]; }
- (void)setIcon:(UIApplicationShortcutIcon *)icon { _icon = icon; }
- (void)setUserInfo:(NSDictionary<NSString *, id<NSSecureCoding>> *)info { _info = [info copy]; }
- (void)setTargetContentIdentifier:(id)target { _target = [target copy]; }
// The copy does not change: what is given to the application is as it was then.
- (id)copyWithZone:(NSZone *)zone {
  UIApplicationShortcutItem *i = [[UIApplicationShortcutItem alloc] initWithType:_type localizedTitle:_title localizedSubtitle:_subtitle
                                                                            icon:_icon userInfo:_info];
  i->_target = _target;
  return i;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
  UIMutableApplicationShortcutItem *i = [[[self class] alloc] initWithType:_type localizedTitle:_title localizedSubtitle:_subtitle
                                                                      icon:_icon userInfo:_info];
  i->_target = _target;
  return i;
}
@end

static UIApplication *gApp;
static UIApplicationState gState = UIApplicationStateInactive;
static BOOL gLaunched, gTerminated;

static void post(NSString *name) {
  [[NSNotificationCenter defaultCenter] postNotificationName:name object:gApp];
}

@implementation UIApplication {
  __unsafe_unretained id<UIApplicationDelegate> _delegate;
  id _keptDelegate;  // the one UIApplicationMain made
  int _ignoring;
  NSMutableDictionary<NSNumber *, id> *_tasks;
  NSUInteger _lastTask;
  NSInteger _badge;
  UIStatusBarStyle _barStyle;
  BOOL _barHidden, _registered;
  NSArray *_shortcuts;
  NSString *_icon;
}
@synthesize idleTimerDisabled = _idleOff, networkActivityIndicatorVisible = _networkShown,
            applicationSupportsShakeToEdit = _shakes, shortcutItems = _shortcuts, alternateIconName = _icon;
+ (UIApplication *)sharedApplication {
  return gApp;
}
- (instancetype)init {
  if (gApp)
    [NSException raise:NSInternalInconsistencyException format:@"There can only be one UIApplication instance."];
  if ((self = [super init])) {
    gApp = self;
    _shakes = YES;
  }
  return self;
}
- (UIResponder *)nextResponder {
  id d = _delegate;
  return [d isKindOfClass:[UIResponder class]] && d != self ? d : nil;
}
- (id<UIApplicationDelegate>)delegate {
  return _delegate;
}
- (void)setDelegate:(id<UIApplicationDelegate>)delegate {
  _delegate = delegate;
}
- (void)_apxKeepDelegate:(id)delegate {
  _keptDelegate = delegate;
  self.delegate = delegate;
}

// ---- Events and actions ----
- (void)beginIgnoringInteractionEvents {
  _ignoring++;
}
- (void)endIgnoringInteractionEvents {
  if (_ignoring) _ignoring--;
}
- (BOOL)isIgnoringInteractionEvents {
  return _ignoring > 0;
}
- (void)sendEvent:(UIEvent *)event {
  if (event.type != UIEventTypeTouches) return;
  NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
  for (UITouch *t in event->_touches) {
    if (t->_window && [windows indexOfObjectIdenticalTo:t->_window] == NSNotFound) [windows addObject:t->_window];
  }
  for (UIWindow *w in windows) [w sendEvent:event];
}
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender forEvent:(UIEvent *)event {
  if (!action) return NO;
  if (!target) {
    target = [ApxFirstResponder() targetForAction:action withSender:sender];
    if (!target && [sender isKindOfClass:[UIResponder class]])
      target = [sender targetForAction:action withSender:sender];
    if (!target) target = [self targetForAction:action withSender:sender];
    if (!target && [_delegate respondsToSelector:action]) target = _delegate;
  }
  if (!target) return NO;
  ((void (*)(id, SEL, id, id))objc_msgSend)(target, action, sender, event);
  return YES;
}

// ---- Windows ----
- (UIWindow *)keyWindow {
  return ApxKeyWindow;
}
- (NSArray<UIWindow *> *)windows {
  return apx_app_windows();
}
- (UIStatusBarStyle)statusBarStyle {
  UIViewController *top = apx_vc_top(ApxMainWindow());
  return top ? top.preferredStatusBarStyle : _barStyle;
}
- (void)setStatusBarStyle:(UIStatusBarStyle)style {
  _barStyle = style;  // no status bar is drawn
}
- (void)setStatusBarStyle:(UIStatusBarStyle)style animated:(BOOL)animated {
  self.statusBarStyle = style;
}
- (BOOL)isStatusBarHidden {
  return _barHidden || UIInterfaceOrientationIsLandscape(ApxOrientation);
}
- (void)setStatusBarHidden:(BOOL)hidden {
  _barHidden = hidden;
}
- (void)setStatusBarHidden:(BOOL)hidden withAnimation:(UIStatusBarAnimation)animation {
  _barHidden = hidden;
}
// Apps that ask for the bar with key-value coding, to colour it, have ended with this since iOS 13.
static id no_status_bar(void) {
  [NSException raise:NSInternalInconsistencyException
              format:@"App called -statusBar or -statusBarWindow on UIApplication: this code must be changed as there's no "
                     @"longer a status bar or status bar window. Use the statusBarManager object on the window scene instead."];
  return nil;
}
- (UIView *)statusBar { return no_status_bar(); }
- (UIView *)statusBarWindow { return no_status_bar(); }
- (UIInterfaceOrientation)statusBarOrientation {
  return ApxOrientation;
}
- (void)setStatusBarOrientation:(UIInterfaceOrientation)orientation {
}
- (void)setStatusBarOrientation:(UIInterfaceOrientation)orientation animated:(BOOL)animated {
}
- (NSTimeInterval)statusBarOrientationAnimationDuration {
  return 0.3;
}
- (CGRect)statusBarFrame {
  double top = ApxScreenSafeArea().top;
  return self.statusBarHidden ? CGRectZero : CGRectMake(0, 0, [UIScreen mainScreen].bounds.size.width, top);
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientationsForWindow:(UIWindow *)window {
  if ([_delegate respondsToSelector:@selector(application:supportedInterfaceOrientationsForWindow:)]) {
    return [_delegate application:self supportedInterfaceOrientationsForWindow:window];
  }
  return ApxInfoOrientations([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad);
}
UIInterfaceOrientationMask ApxInfoOrientations(BOOL pad) {
  NSDictionary *info = [NSBundle mainBundle].infoDictionary;
  NSArray *names = pad ? info[@"UISupportedInterfaceOrientations~ipad"] : nil;
  if (!names) names = info[@"UISupportedInterfaceOrientations"];
  if (!names.count) return pad ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskAllButUpsideDown;
  UIInterfaceOrientationMask mask = 0;
  if ([names containsObject:@"UIInterfaceOrientationPortrait"]) mask |= UIInterfaceOrientationMaskPortrait;
  if ([names containsObject:@"UIInterfaceOrientationPortraitUpsideDown"]) {
    mask |= UIInterfaceOrientationMaskPortraitUpsideDown;
  }
  if ([names containsObject:@"UIInterfaceOrientationLandscapeLeft"]) mask |= UIInterfaceOrientationMaskLandscapeLeft;
  if ([names containsObject:@"UIInterfaceOrientationLandscapeRight"]) mask |= UIInterfaceOrientationMaskLandscapeRight;
  return mask;
}
- (UIUserInterfaceLayoutDirection)userInterfaceLayoutDirection {
  return ApxMainTraits().layoutDirection == UITraitEnvironmentLayoutDirectionRightToLeft
             ? UIUserInterfaceLayoutDirectionRightToLeft
             : UIUserInterfaceLayoutDirectionLeftToRight;
}
- (NSString *)preferredContentSizeCategory {
  return ApxMainTraits().preferredContentSizeCategory;
}

// ---- URLs ----
static BOOL ownScheme(NSString *scheme) {
  for (NSDictionary *type in [NSBundle mainBundle].infoDictionary[@"CFBundleURLTypes"]) {
    for (NSString *s in type[@"CFBundleURLSchemes"]) {
      if (scheme && [s caseInsensitiveCompare:scheme] == NSOrderedSame) return YES;
    }
  }
  return NO;
}
// Schemes some app of the system answers.
static BOOL systemScheme(NSString *scheme) {
  return scheme &&
         [@[ @"http", @"https", @"mailto", @"tel", @"sms", @"facetime", @"app-settings", @"itms-apps", @"maps" ]
             containsObject:scheme.lowercaseString];
}
- (BOOL)canOpenURL:(NSURL *)url {
  return ownScheme(url.scheme) || systemScheme(url.scheme);
}
- (BOOL)openURL:(NSURL *)url {
  BOOL can = [self canOpenURL:url];
  [self openURL:url options:@{} completionHandler:nil];
  return can;
}
- (void)openURL:(NSURL *)url
              options:(NSDictionary<UIApplicationOpenExternalURLOptionsKey, id> *)options
    completionHandler:(void (^)(BOOL success))completion {
  BOOL own = ownScheme(url.scheme), only = [options[UIApplicationOpenURLOptionUniversalLinksOnly] boolValue];
  BOOL can = !only && (own || systemScheme(url.scheme));
  if (can && !own) {
    NSString *line = [NSString stringWithFormat:@"openURL: %@ would leave the app; there is no other app here", url];
    apx_log(line.UTF8String);
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    if (own && can) ApxAppOpenURL(url, YES);
    if (completion) completion(can);
  });
}

// ---- State ----
- (UIApplicationState)applicationState {
  return gState;
}
- (NSTimeInterval)backgroundTimeRemaining {
  return gState == UIApplicationStateBackground ? 30 : DBL_MAX;
}
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithExpirationHandler:(void (^)(void))handler {
  return [self beginBackgroundTaskWithName:nil expirationHandler:handler];
}
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(NSString *)name expirationHandler:(void (^)(void))handler {
  @synchronized(self) {  // allowed on any thread
    if (!_tasks) _tasks = [NSMutableDictionary dictionary];
    _tasks[@(++_lastTask)] = handler ? [handler copy] : [NSNull null];
    return _lastTask;
  }
}
- (void)endBackgroundTask:(UIBackgroundTaskIdentifier)identifier {
  @synchronized(self) {
    [_tasks removeObjectForKey:@(identifier)];
  }
}
- (void)setMinimumBackgroundFetchInterval:(NSTimeInterval)interval {
}
- (UIBackgroundRefreshStatus)backgroundRefreshStatus {
  return UIBackgroundRefreshStatusAvailable;
}
- (BOOL)isProtectedDataAvailable {
  return YES;
}
- (NSInteger)applicationIconBadgeNumber {
  return _badge;
}
- (void)setApplicationIconBadgeNumber:(NSInteger)n {
  _badge = n;
}
- (void)registerForRemoteNotifications {
  // As on a device without a network: the answer is an error.
  dispatch_async(dispatch_get_main_queue(), ^{
    id<UIApplicationDelegate> d = self->_delegate;
    if (![d respondsToSelector:@selector(application:didFailToRegisterForRemoteNotificationsWithError:)]) return;
    NSString *why = @"remote notifications are not supported in the simulator";
    NSError *e = [NSError errorWithDomain:NSCocoaErrorDomain code:3010 userInfo:@{NSLocalizedDescriptionKey : why}];
    [d application:self didFailToRegisterForRemoteNotificationsWithError:e];
  });
}
- (void)unregisterForRemoteNotifications {
}
- (BOOL)isRegisteredForRemoteNotifications {
  return NO;
}
- (void)beginReceivingRemoteControlEvents {
}
- (void)endReceivingRemoteControlEvents {
}
- (BOOL)supportsAlternateIcons {
  return [NSBundle mainBundle].infoDictionary[@"CFBundleIcons"][@"CFBundleAlternateIcons"] != nil;
}
- (void)setAlternateIconName:(NSString *)name completionHandler:(void (^)(NSError *error))completion {
  NSDictionary *icons = [NSBundle mainBundle].infoDictionary[@"CFBundleIcons"][@"CFBundleAlternateIcons"];
  BOOL ok = !name || icons[name];
  if (ok) _icon = [name copy];
  NSError *e = ok ? nil : [NSError errorWithDomain:NSCocoaErrorDomain code:4 userInfo:nil];
  if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(e); });
}

// ---- Scenes ----
- (NSSet<UIScene *> *)connectedScenes {
  UIScene *s = ApxScene;
  return s ? [NSSet setWithObject:s] : [NSSet set];
}
- (NSSet<UISceneSession *> *)openSessions {
  UISceneSession *s = ApxScene.session;
  return s ? [NSSet setWithObject:s] : [NSSet set];
}
- (BOOL)supportsMultipleScenes {
  return NO;
}
- (void)requestSceneSessionActivation:(UISceneSession *)session
                         userActivity:(NSUserActivity *)activity
                              options:(UISceneActivationRequestOptions *)options
                         errorHandler:(void (^)(NSError *error))handler {
  if (session && session == ApxScene.session) {
    if (activity) dispatch_async(dispatch_get_main_queue(), ^{ ApxSceneOpen(nil, activity, nil); });
    return;
  }
  if (handler) handler([NSError errorWithDomain:UISceneErrorDomain code:UISceneErrorCodeMultipleScenesNotSupported userInfo:nil]);  // one scene on a phone
}
- (void)requestSceneSessionDestruction:(UISceneSession *)session
                               options:(UISceneDestructionRequestOptions *)options
                          errorHandler:(void (^)(NSError *error))handler {
  if (handler) handler([NSError errorWithDomain:UISceneErrorDomain code:UISceneErrorCodeRequestDenied userInfo:nil]);
}
- (void)requestSceneSessionRefresh:(UISceneSession *)session {
}
@end

// ---- Activation ----
// Every step tells the scene's delegate or the application's, and posts both notifications.
static void activate(void) {
  if (gState == UIApplicationStateActive) return;
  gState = UIApplicationStateActive;
  id<UIApplicationDelegate> d = gApp.delegate;
  if (!ApxSceneStep(UISceneDidActivateNotification) && [d respondsToSelector:@selector(applicationDidBecomeActive:)]) {
    [d applicationDidBecomeActive:gApp];
  }
  post(UIApplicationDidBecomeActiveNotification);
}
void ApxAppResignActive(void) {
  if (gState != UIApplicationStateActive) return;
  id<UIApplicationDelegate> d = gApp.delegate;
  if (!ApxSceneStep(UISceneWillDeactivateNotification) &&
      [d respondsToSelector:@selector(applicationWillResignActive:)]) {
    [d applicationWillResignActive:gApp];
  }
  post(UIApplicationWillResignActiveNotification);
  gState = UIApplicationStateInactive;
}
void ApxAppBackground(void) {
  if (gState == UIApplicationStateBackground || !gLaunched) return;
  ApxTouchesReset();
  ApxAppResignActive();
  gState = UIApplicationStateBackground;
  id<UIApplicationDelegate> d = gApp.delegate;
  if (!ApxSceneStep(UISceneDidEnterBackgroundNotification) &&
      [d respondsToSelector:@selector(applicationDidEnterBackground:)]) {
    [d applicationDidEnterBackground:gApp];
  }
  post(UIApplicationDidEnterBackgroundNotification);
}
// Documented: the notification comes before the delegate, and an app that is not in the foreground hears of the last change when it is again.
static BOOL gTimeChanged;
void ApxSignificantTimeChange(void) {
  gTimeChanged = gLaunched && gState == UIApplicationStateBackground;
  if (!gLaunched || gTimeChanged) return;
  post(UIApplicationSignificantTimeChangeNotification);
  id<UIApplicationDelegate> d = gApp.delegate;
  if ([d respondsToSelector:@selector(applicationSignificantTimeChange:)]) [d applicationSignificantTimeChange:gApp];
}
static void foreground(void) {
  if (gState != UIApplicationStateBackground) return;
  id<UIApplicationDelegate> d = gApp.delegate;
  if (!ApxSceneStep(UISceneWillEnterForegroundNotification) &&
      [d respondsToSelector:@selector(applicationWillEnterForeground:)]) {
    [d applicationWillEnterForeground:gApp];
  }
  post(UIApplicationWillEnterForegroundNotification);
  gState = UIApplicationStateInactive;
  if (gTimeChanged) ApxSignificantTimeChange();
}
void ApxAppForeground(void) {
  if (!gLaunched) return;
  foreground();
  activate();
}
void ApxAppWillTerminate(void) {
  if (!gLaunched || gTerminated) return;
  gTerminated = YES;
  ApxAppBackground();
  id<UIApplicationDelegate> d = gApp.delegate;
  ApxSceneDisconnect();
  if ([d respondsToSelector:@selector(applicationWillTerminate:)]) [d applicationWillTerminate:gApp];
  post(UIApplicationWillTerminateNotification);
}
UIApplicationState ApxAppState(void) { return gState; }

static NSUserActivity *browsing(NSURL *url) {
  if (![url.scheme.lowercaseString hasPrefix:@"http"]) return nil;
  NSUserActivity *a = [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
  a.webpageURL = url;
  return a;
}
int ApxAppOpenURL(NSURL *url, BOOL inApp) {
  if (!gLaunched || !url) return 0;
  BOOL away = gState == UIApplicationStateBackground;
  if (away) foreground();
  id<UIApplicationDelegate> d = gApp.delegate;
  NSUserActivity *activity = browsing(url);
  NSString *source = inApp ? [NSBundle mainBundle].bundleIdentifier : nil;
  int taken = 1;
  if (ApxSceneHasDelegate()) {
    taken = ApxSceneOpen(url, activity, source);
  } else if (activity) {
    SEL s = @selector(application:continueUserActivity:restorationHandler:);
    taken = [d respondsToSelector:s] && [d application:gApp
                                                  continueUserActivity:activity
                                                    restorationHandler:^(NSArray<id<UIUserActivityRestoring>> *all) {
                                                      for (id<UIUserActivityRestoring> r in all) {
                                                        [r restoreUserActivityState:activity];
                                                      }
                                                    }];
  } else if ([d respondsToSelector:@selector(application:openURL:options:)]) {
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    options[UIApplicationOpenURLOptionsOpenInPlaceKey] = @NO;
    if (source) options[UIApplicationOpenURLOptionsSourceApplicationKey] = source;
    [d application:gApp openURL:url options:options];
  } else if ([d respondsToSelector:@selector(application:openURL:sourceApplication:annotation:)]) {
    [d application:gApp openURL:url sourceApplication:source annotation:nil];
  } else if ([d respondsToSelector:@selector(application:handleOpenURL:)]) {
    [d application:gApp handleOpenURL:url];
  } else {
    taken = 0;
  }
  if (away) activate();
  return taken;
}

// ---- Launch ----
static void loadStoryboard(NSString *name) {
  if (!name.length) return;
  UIViewController *root = [[UIStoryboard storyboardWithName:name bundle:nil] instantiateInitialViewController];
  if (!root) return;
  UIWindow *w = ApxDelegateWindow(gApp.delegate, nil);
  w.rootViewController = root;
  [w makeKeyAndVisible];
}
static void launch(void *unused) {
  @autoreleasepool {
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    id<UIApplicationDelegate> d = gApp.delegate;
    const char *link = apx_param("url");
    NSURL *url = link && *link ? [NSURL URLWithString:[NSString stringWithUTF8String:link]] : nil;
    BOOL scenes = info[@"UIApplicationSceneManifest"] != nil;
    NSMutableDictionary *options = url && !scenes && !browsing(url) ? [NSMutableDictionary dictionary] : nil;
    options[UIApplicationLaunchOptionsURLKey] = url;
    if (!scenes) {
      ApxSceneImplicit();
      NSString *board = info[@"UIMainStoryboardFile"];
      if (ApxMainTraits().userInterfaceIdiom == UIUserInterfaceIdiomPad && info[@"UIMainStoryboardFile~ipad"]) {
        board = info[@"UIMainStoryboardFile~ipad"];
      }
      loadStoryboard(board);
    }
    if ([d respondsToSelector:@selector(application:willFinishLaunchingWithOptions:)]) {
      [d application:gApp willFinishLaunchingWithOptions:options];
    }
    BOOL opens = YES;
    if ([d respondsToSelector:@selector(application:didFinishLaunchingWithOptions:)]) {
      opens = [d application:gApp didFinishLaunchingWithOptions:options];
    } else if ([d respondsToSelector:@selector(applicationDidFinishLaunching:)]) {
      [d applicationDidFinishLaunching:gApp];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidFinishLaunchingNotification
                                                        object:gApp
                                                      userInfo:options];
    gLaunched = YES;
    [UIMenuSystem.mainSystem setNeedsRebuild];
    if (scenes) {
      ApxSceneConnect(info[@"UIApplicationSceneManifest"], url, url ? browsing(url) : nil);
      ApxSceneStep(UISceneWillEnterForegroundNotification);
      post(UIApplicationWillEnterForegroundNotification);
    } else if (url && opens) {
      ApxAppOpenURL(url, NO);
    }
    activate();
    if (!ApxWindows.count) apx_log("the app has shown no window at launch");
  }
}

int UIApplicationMain(int argc, char *argv[], NSString *principal, NSString *delegateName) {
  @autoreleasepool {
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    if (!principal) principal = info[@"NSPrincipalClass"];
    Class c = principal ? NSClassFromString(principal) : [UIApplication class];
    if (!c) c = [UIApplication class];
    UIApplication *app = [[c alloc] init];
    if (delegateName) {
      Class d = NSClassFromString(delegateName);
      if (!d) {
        [NSException raise:NSInternalInconsistencyException format:@"Unable to instantiate the UIApplication delegate "
                                                                    "instance. No class named %@ is loaded.",
                                                                   delegateName];
      }
      if (d == c) app.delegate = (id<UIApplicationDelegate>)app;
      else [app _apxKeepDelegate:[[d alloc] init]];
    } else if ([app conformsToProtocol:@protocol(UIApplicationDelegate)]) {
      app.delegate = (id<UIApplicationDelegate>)app;
    }
    [UIWindow class];
    ApxUIRegister();
    apx_main_async(launch, NULL);
  }
  apx_run_loop_forever();
  return 0;
}
