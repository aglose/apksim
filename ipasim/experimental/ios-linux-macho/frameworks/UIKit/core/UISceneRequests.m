// Requests for scenes, and the interactions and menu elements that make them.
#import "UIKitCore_Private.h"
#include "apx.h"

NSErrorDomain const UISceneErrorDomain = @"UISceneErrorDomain";

@implementation UISceneSessionActivationRequest
@synthesize role = _role, session = _session, userActivity = _activity, options = _options;
+ (instancetype)request {
  return [self requestWithRole:UIWindowSceneSessionRoleApplication];
}
+ (instancetype)requestWithRole:(UISceneSessionRole)role {
  UISceneSessionActivationRequest *r = [(id)[super alloc] init];
  r->_role = [role copy];
  return r;
}
+ (instancetype)requestWithSession:(UISceneSession *)session {
  UISceneSessionActivationRequest *r = [self requestWithRole:session.role];
  r->_session = session;
  return r;
}
- (id)copyWithZone:(NSZone *)zone {
  UISceneSessionActivationRequest *r = [[self class] requestWithRole:_role];
  r->_session = _session;
  r->_activity = _activity;
  r->_options = [_options copy];
  return r;
}
@end
@implementation UIApplication (UISceneSessionActivationRequest)
- (void)activateSceneSessionForRequest:(UISceneSessionActivationRequest *)request
                          errorHandler:(void (^)(NSError *error))handler {
  [self requestSceneSessionActivation:request.session userActivity:request.userActivity options:request.options
                         errorHandler:handler];
}
@end
@implementation UISceneDestructionRequestOptions
@end
@implementation UIWindowSceneDestructionRequestOptions
@synthesize windowDismissalAnimation = _animation;
- (instancetype)init {
  if ((self = [super init])) _animation = UIWindowSceneDismissalAnimationStandard;
  return self;
}
@end

@interface UIWindowScenePlacement () {
 @package
  UISceneSession *_session;
}
@end
@implementation UIWindowScenePlacement
@synthesize _apxSession = _session;
- (id)copyWithZone:(NSZone *)zone {
  return self;  // nothing in it changes
}
@end
@implementation UIWindowSceneStandardPlacement
+ (instancetype)standardPlacement { return [(id)[super alloc] init]; }
@end
@implementation UIWindowSceneProminentPlacement
+ (instancetype)prominentPlacement { return [(id)[super alloc] init]; }
@end
@implementation UIWindowScenePushPlacement
+ (instancetype)placementTargetingSceneSession:(UISceneSession *)session {
  UIWindowScenePushPlacement *p = [(id)[super alloc] init];
  p->_session = session;
  return p;
}
@end
@implementation UIWindowSceneReplacePlacement
+ (instancetype)placementToReplaceSceneSession:(UISceneSession *)session {
  UIWindowSceneReplacePlacement *p = [(id)[super alloc] init];
  p->_session = session;
  return p;
}
@end
@implementation UIWindowSceneActivationRequestOptions
@synthesize preferredPresentationStyle = _style, placement = _placement;
- (id)copyWithZone:(NSZone *)zone {
  UIWindowSceneActivationRequestOptions *o = [super copyWithZone:zone];
  o->_style = _style;
  o->_placement = _placement;
  return o;
}
@end
@implementation UIWindowSceneActivationConfiguration
@synthesize userActivity = _activity, options = _options, preview = _preview;
- (instancetype)initWithUserActivity:(NSUserActivity *)activity {
  if ((self = [super init])) _activity = activity;
  return self;
}
@end

static void ask(UIWindowSceneActivationConfiguration *c, void (^failed)(NSError *error)) {
  if (!c) return;
  [[UIApplication sharedApplication] requestSceneSessionActivation:nil userActivity:c.userActivity options:c.options
                                                      errorHandler:failed];
}
@implementation UIWindowSceneActivationAction {
  UIAction *_alternate;
  UIWindowSceneActivationActionConfigurationProvider _provider;
}
@dynamic title;
// UNDOCUMENTED: the words.
static NSString *const kOpen = @"Open in New Window";
+ (instancetype)actionWithIdentifier:(UIActionIdentifier)identifier alternateAction:(UIAction *)alternate
               configurationProvider:(UIWindowSceneActivationActionConfigurationProvider)provider {
  UIWindowSceneActivationAction *a = [self actionWithTitle:kOpen image:nil identifier:identifier handler:^(UIAction *it) {
    UIWindowSceneActivationAction *mine = (id)it;
    if (mine->_provider) ask(mine->_provider(mine), nil);
  }];
  a->_alternate = alternate;
  a->_provider = [provider copy];
  return a;
}
- (void)setTitle:(NSString *)title { [super setTitle:title ?: kOpen]; }
- (id)copyWithZone:(NSZone *)zone {
  UIWindowSceneActivationAction *a = [super copyWithZone:zone];
  a->_alternate = _alternate;
  a->_provider = _provider;
  return a;
}
- (UIAction *)_apxAlternate { return _alternate; }
@end

@implementation UIWindowSceneActivationInteraction {
  UIWindowSceneActivationInteractionConfigurationProvider _provider;
  void (^_failed)(NSError *);
  UIPinchGestureRecognizer *_pinch;
  __weak UIView *_view;
  BOOL _asked;
}
- (instancetype)initWithConfigurationProvider:(UIWindowSceneActivationInteractionConfigurationProvider)provider
                                 errorHandler:(void (^)(NSError *))failed {
  if ((self = [super init])) {
    _provider = [provider copy];
    _failed = [failed copy];
    _pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPinched:)];
  }
  return self;
}
- (UIView *)view { return _view; }
- (void)willMoveToView:(UIView *)view { [_view removeGestureRecognizer:_pinch]; }
- (void)didMoveToView:(UIView *)view {
  _view = view;
  [view addGestureRecognizer:_pinch];
}
// UNDOCUMENTED: how far apart the fingers must have come. Asked once for a pinch.
- (void)_apxPinched:(UIPinchGestureRecognizer *)pinch {
  if (pinch.state == UIGestureRecognizerStateBegan) _asked = NO;
  if (_asked || pinch.scale < 1.3) return;
  _asked = YES;
  ask(_provider(self, [pinch locationInView:_view]), _failed);
}
@end
@implementation UIWindowSceneDragInteraction {
  UIPanGestureRecognizer *_pan;
  __weak UIView *_view;
}
- (instancetype)init {
  // Disabled, so that a gesture which waits for it to fail does not wait.
  if ((self = [super init])) _pan = [UIPanGestureRecognizer new], _pan.enabled = NO;
  return self;
}
- (UIGestureRecognizer *)gestureForFailureRelationships { return _pan; }
- (UIView *)view { return _view; }
- (void)willMoveToView:(UIView *)view { [_view removeGestureRecognizer:_pan]; }
- (void)didMoveToView:(UIView *)view {
  _view = view;
  [view addGestureRecognizer:_pan];
}
@end

// ---- Accessories ----
@implementation UISceneAccessory {
  UISceneConfiguration *_configuration;
  id _info;
}
static UISceneAccessory *accessory(Class k, UISceneConfiguration *c, id info) {
  UISceneAccessory *a = [[k alloc] init];
  a->_configuration = [c copy];
  a->_info = info;
  return a;
}
+ (instancetype)cameraCaptureSceneAccessoryWithConfiguration:(UISceneConfiguration *)c {
  return accessory(self, c, nil);
}
+ (instancetype)cameraCaptureSceneAccessoryWithConfiguration:(UISceneConfiguration *)c userInfo:(id)info {
  return accessory(self, c, info);
}
+ (instancetype)externalNonInteractiveSceneAccessoryWithConfiguration:(UISceneConfiguration *)c {
  return accessory(self, c, nil);
}
+ (instancetype)externalNonInteractiveSceneAccessoryWithConfiguration:(UISceneConfiguration *)c userInfo:(id)info {
  return accessory(self, c, info);
}
@end
@implementation UISceneAccessoryRegistration
@synthesize enabled = _enabled;
- (BOOL)isAvailable { return NO; }
@end
@implementation UIViewController (UISceneAccessory)
- (UISceneAccessoryRegistration *)registerSceneAccessory:(UISceneAccessory *)accessory {
  UISceneAccessoryRegistration *r = [(id)[UISceneAccessoryRegistration alloc] init];
  r.enabled = YES;
  return r;
}
- (void)unregisterSceneAccessory:(UISceneAccessoryRegistration *)registration {}
@end
