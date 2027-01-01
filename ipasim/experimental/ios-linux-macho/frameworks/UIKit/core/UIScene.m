#import "UIKitCore_Private.h"
#import "UITraits_Private.h"
#include <dlfcn.h>

NSNotificationName const UISceneWillConnectNotification = @"UISceneWillConnectNotification",
                         UISceneDidDisconnectNotification = @"UISceneDidDisconnectNotification",
                         UISceneDidActivateNotification = @"UISceneDidActivateNotification",
                         UISceneWillDeactivateNotification = @"UISceneWillDeactivateNotification",
                         UISceneWillEnterForegroundNotification = @"UISceneWillEnterForegroundNotification",
                         UISceneDidEnterBackgroundNotification = @"UISceneDidEnterBackgroundNotification",
                         UISceneSystemProtectionDidChangeNotification = @"UISceneSystemProtectionDidChangeNotification";
UISceneSessionRole const UIWindowSceneSessionRoleApplication = @"UIWindowSceneSessionRoleApplication",
                         UIWindowSceneSessionRoleExternalDisplay = @"UIWindowSceneSessionRoleExternalDisplay";

UIWindowScene *ApxScene;
void ApxKeep(id object) {
  static NSMutableArray *kept;
  if (!kept) kept = [NSMutableArray array];
  if (object) [kept addObject:object];
}

@implementation UISceneOpenExternalURLOptions
@synthesize universalLinksOnly = _only;
@end
@interface UISceneOpenURLOptions () {
 @package
  NSString *_source;
}
@end
@implementation UISceneOpenURLOptions
- (NSString *)sourceApplication {
  return _source;
}
- (id)annotation {
  return nil;
}
- (BOOL)openInPlace {
  return NO;
}
@end
@interface UIOpenURLContext () {
 @package
  NSURL *_url;
  UISceneOpenURLOptions *_options;
}
@end
@implementation UIOpenURLContext
- (NSURL *)URL {
  return _url;
}
- (UISceneOpenURLOptions *)options {
  return _options;
}
@end
@interface UISceneConnectionOptions () {
 @package
  NSSet *_urls, *_activities;
}
@end
@implementation UISceneConnectionOptions
- (NSSet<UIOpenURLContext *> *)URLContexts {
  return _urls ?: [NSSet set];
}
- (NSSet<NSUserActivity *> *)userActivities {
  return _activities ?: [NSSet set];
}
- (NSString *)sourceApplication {
  return nil;
}
- (NSString *)handoffUserActivityType {
  return nil;
}
- (id)notificationResponse {
  return nil;
}
- (UIApplicationShortcutItem *)shortcutItem {
  return nil;
}
@end
@implementation UISceneActivationConditions
@synthesize canActivateForTargetContentIdentifierPredicate = _can,
            prefersToActivateForTargetContentIdentifierPredicate = _prefers;
@end
@implementation UISceneActivationRequestOptions
@synthesize requestingScene = _scene;
- (id)copyWithZone:(NSZone *)zone {
  UISceneActivationRequestOptions *o = [[self class] new];
  o->_scene = _scene;
  return o;
}
@end
@implementation UISceneDestructionCondition
+ (instancetype)systemDisconnection {
  static UISceneDestructionCondition *one;
  return one ?: (one = [[super alloc] init]);
}
+ (instancetype)userInitiatedDismissal {
  static UISceneDestructionCondition *one;
  return one ?: (one = [[super alloc] init]);
}
@end
@implementation UISceneSystemProtectionManager
- (BOOL)isUserAuthenticationEnabled { return NO; }
@end

@implementation UISceneConfiguration
@synthesize name = _name, role = _role, sceneClass = _sceneClass, delegateClass = _delegateClass,
            storyboard = _storyboard;
+ (instancetype)configurationWithName:(NSString *)name sessionRole:(UISceneSessionRole)role {
  return [[self alloc] initWithName:name sessionRole:role];
}
// What Info.plist says about the configuration of that name, or about the first when there is no name.
- (instancetype)initWithName:(NSString *)name sessionRole:(UISceneSessionRole)role {
  if (!(self = [super init])) return nil;
  _name = [name copy];
  _role = [role copy];
  NSDictionary *manifest = [NSBundle mainBundle].infoDictionary[@"UIApplicationSceneManifest"];
  for (NSDictionary *c in manifest[@"UISceneConfigurations"][role]) {
    NSString *called = c[@"UISceneConfigurationName"];
    if (name && ![called isEqualToString:name]) continue;
    if (!_name) _name = called;
    NSString *scene = c[@"UISceneClassName"], *delegate = c[@"UISceneDelegateClassName"],
             *board = c[@"UISceneStoryboardFile"];
    if (scene) _sceneClass = NSClassFromString(scene);
    if (delegate) {
      _delegateClass = NSClassFromString(delegate);
      if (!_delegateClass) {
        apx_log([NSString stringWithFormat:@"Info.plist names the scene delegate %@, which is no class", delegate]
                    .UTF8String);
      }
    }
    if (board) _storyboard = [UIStoryboard storyboardWithName:board bundle:nil];
    break;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UISceneConfiguration *c = [[[self class] alloc] initWithName:_name sessionRole:_role];
  c.sceneClass = _sceneClass;
  c.delegateClass = _delegateClass;
  c.storyboard = _storyboard;
  return c;
}
@end

@interface UISceneSession () {
 @package
  __weak UIScene *_scene;
  UISceneConfiguration *_configuration;
  NSString *_identifier;
}
@end
@implementation UISceneSession
@synthesize stateRestorationActivity = _activity, userInfo = _info, persistentIdentifier = _identifier,
            configuration = _configuration;
- (UIScene *)scene {
  return _scene;
}
- (UISceneSessionRole)role {
  return UIWindowSceneSessionRoleApplication;
}
@end

@interface UIScene () {
 @package
  UISceneSession *_session;
  id<UISceneDelegate> _delegate;
  UISceneActivationState _state;
}
@end
@implementation UIScene {
  UISceneSystemProtectionManager *_protection;
}
@synthesize title = _title, subtitle = _subtitle, activationConditions = _conditions,
            destructionConditions = _destroyed;
- (UISceneSystemProtectionManager *)systemProtectionManager {
  if (!_protection) _protection = [(id)[UISceneSystemProtectionManager alloc] init];
  return _protection;
}
- (void)setTitle:(NSString *)title { _title = [title copy] ?: @""; }
- (instancetype)initWithSession:(UISceneSession *)session connectionOptions:(UISceneConnectionOptions *)options {
  if ((self = [super init])) {
    _session = session;
    session->_scene = self;
    _state = UISceneActivationStateUnattached;
    _title = @"";
    _conditions = [UISceneActivationConditions new];
    _destroyed = [NSSet setWithObject:[UISceneDestructionCondition systemDisconnection]];  // UNDOCUMENTED
  }
  return self;
}
- (UIResponder *)nextResponder {
  return [UIApplication sharedApplication];
}
- (UISceneSession *)session {
  return _session;
}
- (id<UISceneDelegate>)delegate {
  return _delegate;
}
- (void)setDelegate:(id<UISceneDelegate>)delegate {
  _delegate = delegate;
}
- (UISceneActivationState)activationState {
  return _state;
}
- (void)openURL:(NSURL *)url
              options:(UISceneOpenExternalURLOptions *)options
    completionHandler:(void (^)(BOOL success))completion {
  NSDictionary *o = options.universalLinksOnly ? @{UIApplicationOpenURLOptionUniversalLinksOnly : @YES} : @{};
  [[UIApplication sharedApplication] openURL:url options:o completionHandler:completion];
}
@end

@implementation UIStatusBarManager
- (UIStatusBarStyle)statusBarStyle {
  return [UIApplication sharedApplication].statusBarStyle;
}
- (BOOL)isStatusBarHidden {
  return [UIApplication sharedApplication].statusBarHidden;
}
- (CGRect)statusBarFrame {
  return [UIApplication sharedApplication].statusBarFrame;
}
@end
@implementation UISceneSizeRestrictions
@synthesize minimumSize = _least, maximumSize = _most;
@end
@implementation UIWindowSceneGeometryPreferences
@end
@implementation UIWindowSceneGeometryPreferencesIOS
@synthesize interfaceOrientations = _mask;
- (instancetype)initWithInterfaceOrientations:(UIInterfaceOrientationMask)mask {
  if ((self = [super init])) _mask = mask;
  return self;
}
@end

@implementation UIWindowSceneGeometryPreferencesMac
@synthesize systemFrame = _frame;
- (instancetype)init {
  return [self initWithSystemFrame:CGRectNull];
}
- (instancetype)initWithSystemFrame:(CGRect)frame {
  if ((self = [super init])) _frame = frame;
  return self;
}
@end
@implementation UIWindowSceneGeometryPreferencesVision
@synthesize size = _size, minimumSize = _least, maximumSize = _most, resizingRestrictions = _restrictions;
- (instancetype)init {
  return [self initWithSize:CGSizeZero];
}
- (instancetype)initWithSize:(CGSize)size {
  if ((self = [super init])) _size = size;
  return self;
}
@end
@implementation UIWindowSceneGeometry {
  UIInterfaceOrientation _orientation;
  BOOL _locked;
}
@synthesize systemFrame = _frame, interfaceOrientation = _orientation, interfaceOrientationLocked = _locked;
- (id)copyWithZone:(NSZone *)zone {
  return self;  // it does not change
}
- (id<UICoordinateSpace>)coordinateSpace { return [UIScreen mainScreen].coordinateSpace; }
- (BOOL)isInteractivelyResizing { return NO; }
- (CGSize)minimumSize { return CGSizeZero; }
- (CGSize)maximumSize { return CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX); }
- (UIWindowSceneResizingRestrictions)resizingRestrictions { return UIWindowSceneResizingRestrictionsUnspecified; }
- (BOOL)isEqual:(id)other {
  UIWindowSceneGeometry *o = other;
  return [o isKindOfClass:[UIWindowSceneGeometry class]] && CGRectEqualToRect(o->_frame, _frame) &&
         o->_orientation == _orientation && o->_locked == _locked;
}
- (NSUInteger)hash { return (NSUInteger)_orientation; }
static UIWindowSceneGeometry *geometry(void) {
  UIWindowSceneGeometry *g = [UIWindowSceneGeometry new];
  g->_frame = [UIScreen mainScreen].bounds;
  g->_orientation = ApxOrientation;
  g->_locked = ApxOrientationLocked();
  return g;
}
@end
@implementation UISceneWindowingBehaviors
@synthesize closable = _closable, miniaturizable = _miniaturizable;
- (instancetype)init {
  if ((self = [super init])) _closable = _miniaturizable = YES;
  return self;
}
@end
@implementation UISceneWindowingControlStyle
+ (UISceneWindowingControlStyle *)automaticStyle {
  static UISceneWindowingControlStyle *one;
  return one ?: (one = [[super alloc] init]);
}
+ (UISceneWindowingControlStyle *)minimalStyle {
  static UISceneWindowingControlStyle *one;
  return one ?: (one = [[super alloc] init]);
}
+ (UISceneWindowingControlStyle *)unifiedStyle {
  static UISceneWindowingControlStyle *one;
  return one ?: (one = [[super alloc] init]);
}
@end
@implementation UISceneClosureConfirmation {
  NSString *_title, *_message;
  NSArray<UIAlertAction *> *_actions;
}
+ (instancetype)confirmationWithTitle:(NSString *)title message:(NSString *)message
                              actions:(NSArray<UIAlertAction *> *)actions {
  UISceneClosureConfirmation *c = [[super alloc] init];
  c->_title = [title copy];
  c->_message = [message copy];
  c->_actions = [actions copy];
  return c;
}
- (id)copyWithZone:(NSZone *)zone {
  return self;  // it does not change
}
@end

@implementation UIWindowScene {
  UIStatusBarManager *_bar;
  UIWindowSceneGeometry *_told;
  UIScreenshotService *_shots;
}
@synthesize closureConfirmation = _closure;
- (UIScreenshotService *)screenshotService {
  if (!_shots) _shots = [[UIScreenshotService alloc] _apxInitWithScene:self];
  return _shots;
}
- (UIWindowSceneGeometry *)effectiveGeometry {
  return geometry();
}
- (UISceneWindowingBehaviors *)windowingBehaviors {
  return nil;
}
- (void)_apxGeometryMayHaveChanged {
  UIWindowSceneGeometry *now = geometry(), *was = _told;
  if ([now isEqual:was]) return;
  _told = now;
  id<UIWindowSceneDelegate> d = (id)self.delegate;
  if (was && [d respondsToSelector:@selector(windowScene:didUpdateEffectiveGeometry:)])
    [d windowScene:self didUpdateEffectiveGeometry:was];
}
- (UIScreen *)screen {
  return [UIScreen mainScreen];
}
- (UIInterfaceOrientation)interfaceOrientation {
  return ApxOrientation;
}
- (id<UICoordinateSpace>)coordinateSpace {
  return [UIScreen mainScreen].coordinateSpace;
}
- (UITraitCollection *)traitCollection {
  return ApxMergedTraits(ApxMainTraits(), ApxOverridesOf(self));
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
}
- (UIStatusBarManager *)statusBarManager {
  if (!_bar) _bar = [UIStatusBarManager new];
  return _bar;
}
- (NSArray<UIWindow *> *)windows {
  NSMutableArray *mine = [NSMutableArray array];
  for (UIWindow *w in ApxWindows) {
    if (w->_scene == self && ![w _apxIsSystem]) [mine addObject:w];
  }
  return mine;
}
- (UIWindow *)keyWindow {
  UIWindow *w = ApxKeyWindow;
  return w && w->_scene == self ? w : nil;
}
- (UISceneSizeRestrictions *)sizeRestrictions {
  return nil;  // as on every iPhone
}
- (void)requestGeometryUpdateWithPreferences:(UIWindowSceneGeometryPreferences *)preferences
                                errorHandler:(void (^)(NSError *error))handler {
  if (![preferences isKindOfClass:[UIWindowSceneGeometryPreferencesIOS class]]) {
    if (handler) handler([NSError errorWithDomain:UISceneErrorDomain code:UISceneErrorCodeGeometryRequestUnsupported userInfo:nil]);
    return;
  }
  UIInterfaceOrientationMask mask = ((UIWindowSceneGeometryPreferencesIOS *)preferences).interfaceOrientations;
  if (mask & (1 << ApxOrientation)) return;
  mask &= [[UIApplication sharedApplication] supportedInterfaceOrientationsForWindow:self.keyWindow];
  const UIInterfaceOrientation all[] = {UIInterfaceOrientationPortrait, UIInterfaceOrientationLandscapeRight,
                                        UIInterfaceOrientationLandscapeLeft, UIInterfaceOrientationPortraitUpsideDown};
  for (int i = 0; i < 4; i++) {
    if (!(mask & (1 << all[i]))) continue;
    UIInterfaceOrientation to = all[i];
    dispatch_async(dispatch_get_main_queue(), ^{ ApxScreenRotate(to); });
    return;
  }
  if (handler) handler([NSError errorWithDomain:UISceneErrorDomain code:UISceneErrorCodeGeometryRequestDenied userInfo:nil]);
}
@end

// ---- The life of the one scene ----
static BOOL gManifest;
static UISceneSession *newSession(UISceneConfiguration *c) {
  UISceneSession *s = [UISceneSession new];
  s->_identifier = [NSUUID UUID].UUIDString;
  s->_configuration = c;
  return s;
}
void ApxSceneImplicit(void) {
  UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:nil
                                                           sessionRole:UIWindowSceneSessionRoleApplication];
  ApxScene = [[UIWindowScene alloc] initWithSession:newSession(c) connectionOptions:nil];
  ApxScene->_state = UISceneActivationStateForegroundInactive;
}
UIWindow *ApxDelegateWindow(id delegate, UIWindowScene *scene) {
  UIWindow *w = [delegate respondsToSelector:@selector(window)] ? [delegate window] : nil;
  if (w) {
    if (scene) w.windowScene = scene;
    return w;
  }
  w = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
  if ([delegate respondsToSelector:@selector(setWindow:)]) [delegate setWindow:w];
  else ApxKeep(w);
  return w;
}
void ApxSceneConnect(NSDictionary *manifest, NSURL *url, NSUserActivity *activity) {
  gManifest = YES;
  UIApplication *app = [UIApplication sharedApplication];
  UISceneConnectionOptions *options = [UISceneConnectionOptions new];
  if (activity) {
    options->_activities = [NSSet setWithObject:activity];
  } else if (url) {
    UIOpenURLContext *x = [UIOpenURLContext new];
    x->_url = url;
    x->_options = [UISceneOpenURLOptions new];
    options->_urls = [NSSet setWithObject:x];
  }
  UISceneSessionRole role = UIWindowSceneSessionRoleApplication;
  UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:nil sessionRole:role];
  UISceneSession *session = newSession(c);
  id<UIApplicationDelegate> d = app.delegate;
  if ([d respondsToSelector:@selector(application:configurationForConnectingSceneSession:options:)]) {
    UISceneConfiguration *mine = [d application:app configurationForConnectingSceneSession:session options:options];
    if (mine) session->_configuration = c = [mine copy];
  }
  Class k = c.sceneClass ?: [UIWindowScene class];
  UIWindowScene *scene = [[k alloc] initWithSession:session connectionOptions:options];
  ApxScene = scene;
  Class made = c.delegateClass;
  Class (*hosting)(Class) = (Class (*)(Class))dlsym(RTLD_DEFAULT, "apx_hosting_scene_delegate");
  if (made && hosting) made = hosting(made);
  id<UIWindowSceneDelegate> delegate = made ? [[made alloc] init] : nil;
  scene.delegate = delegate;
  if (c.storyboard) {
    ApxDelegateWindow(delegate, scene).rootViewController = [c.storyboard instantiateInitialViewController];
  }
  scene->_state = UISceneActivationStateForegroundInactive;
  if ([delegate respondsToSelector:@selector(scene:willConnectToSession:options:)]) {
    [delegate scene:scene willConnectToSession:session options:options];
  }
  [[NSNotificationCenter defaultCenter] postNotificationName:UISceneWillConnectNotification object:scene];
  if (c.storyboard && [delegate respondsToSelector:@selector(window)]) [delegate.window makeKeyAndVisible];
}
BOOL ApxSceneHasDelegate(void) { return gManifest; }
BOOL ApxSceneShows(UIWindow *w) {
  if (w->_scene) return YES;
  if (!gManifest) {
    w->_scene = ApxScene;
    return YES;
  }
  apx_log("a window without a windowScene is made visible: like a device, it is not shown");
  return NO;
}
BOOL ApxSceneStep(NSNotificationName step) {
  UIWindowScene *s = ApxScene;
  id<UISceneDelegate> d = s ? s->_delegate : nil;
  if (!s) return NO;
  if (step == UISceneDidActivateNotification) {
    s->_state = UISceneActivationStateForegroundActive;
    if ([d respondsToSelector:@selector(sceneDidBecomeActive:)]) [d sceneDidBecomeActive:s];
  } else if (step == UISceneWillDeactivateNotification) {
    if ([d respondsToSelector:@selector(sceneWillResignActive:)]) [d sceneWillResignActive:s];
  } else if (step == UISceneWillEnterForegroundNotification) {
    s->_state = UISceneActivationStateForegroundInactive;
    if ([d respondsToSelector:@selector(sceneWillEnterForeground:)]) [d sceneWillEnterForeground:s];
  } else if (step == UISceneDidEnterBackgroundNotification) {
    s->_state = UISceneActivationStateBackground;
    if ([d respondsToSelector:@selector(sceneDidEnterBackground:)]) [d sceneDidEnterBackground:s];
  }
  [[NSNotificationCenter defaultCenter] postNotificationName:step object:s];
  if (step == UISceneWillDeactivateNotification) s->_state = UISceneActivationStateForegroundInactive;
  return gManifest;
}
int ApxSceneOpen(NSURL *url, NSUserActivity *activity, NSString *source) {
  UIWindowScene *s = ApxScene;
  id<UISceneDelegate> d = s->_delegate;
  if (activity) {
    if (![d respondsToSelector:@selector(scene:continueUserActivity:)]) return 0;
    if ([d respondsToSelector:@selector(scene:willContinueUserActivityWithType:)]) {
      [d scene:s willContinueUserActivityWithType:activity.activityType];
    }
    [d scene:s continueUserActivity:activity];
    return 1;
  }
  if (![d respondsToSelector:@selector(scene:openURLContexts:)]) return 0;
  UIOpenURLContext *x = [UIOpenURLContext new];
  x->_url = url;
  x->_options = [UISceneOpenURLOptions new];
  x->_options->_source = source;
  [d scene:s openURLContexts:[NSSet setWithObject:x]];
  return 1;
}
void ApxSceneDisconnect(void) {
  UIWindowScene *s = ApxScene;
  if (!s || !gManifest) return;
  if ([s->_delegate respondsToSelector:@selector(sceneDidDisconnect:)]) [s->_delegate sceneDidDisconnect:s];
  [[NSNotificationCenter defaultCenter] postNotificationName:UISceneDidDisconnectNotification object:s];
}
void ApxSceneGeometryChanged(void) { [ApxScene _apxGeometryMayHaveChanged]; }
void ApxSceneChanged(UIInterfaceOrientation orientation, UITraitCollection *traits) {
  UIWindowScene *s = ApxScene;
  id<UIWindowSceneDelegate> d = (id)(s ? s->_delegate : nil);
  if ([d respondsToSelector:@selector(windowScene:didUpdateCoordinateSpace:interfaceOrientation:traitCollection:)]) {
    [d windowScene:s didUpdateCoordinateSpace:s.coordinateSpace interfaceOrientation:orientation
                 traitCollection:traits];
  }
}
