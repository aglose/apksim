#import <LocalAuthentication/LocalAuthentication.h>
#import "ApxSystem_Private.h"
#import "Biometrics_Private.h"
#include "UIKitCore_Private.h"
#include <os/lock.h>

NSErrorDomain const LAErrorDomain = @"com.apple.LocalAuthentication";
const NSTimeInterval LATouchIDAuthenticationMaximumAllowableReuseDuration = 300;

// ---- The face ----
@interface ApxPrompt : NSObject {
 @package
  id _owner;  // kept: apps often drop their context while its prompt waits
  void (^_reply)(ApxBiometricsResult);
  BOOL _passcode;
}
@end
@implementation ApxPrompt
@end
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static BOOL gEnrolled = YES, gAuto;
static ApxBiometricsResult gNext;  // an answer that came before its prompt
static NSMutableArray<ApxPrompt *> *gWaiting;
static void (^gChanged)(BOOL enrolled);

static void answer(NSArray<ApxPrompt *> *prompts, ApxBiometricsResult result) {
  for (ApxPrompt *p in prompts) p->_reply(result);
  if (prompts.count) ApxOnMain(^{ if (ApxAppState() == UIApplicationStateInactive) ApxAppForeground(); });
}
static void applyParameter(void) {
  const char *p = apx_param("biometrics");
  NSString *v = p ? @(p).lowercaseString : @"";
  ApxBiometricsResult result = ApxBiometricsUnenrolled;
  BOOL answers = YES;
  os_unfair_lock_lock(&gLock);
  BOOL was = gEnrolled;
  if ([v hasPrefix:@"unenroll"]) {
    gEnrolled = gAuto = NO;
  } else if ([v hasPrefix:@"enroll"]) {
    gEnrolled = YES;
    gAuto = answers = NO;
  } else if ([v isEqualToString:@"auto"]) {
    gEnrolled = gAuto = YES;
    result = ApxBiometricsMatch;
  } else if ([v isEqualToString:@"match"]) {
    gEnrolled = YES;
    result = ApxBiometricsMatch;
  } else if ([v isEqualToString:@"nomatch"]) {
    result = ApxBiometricsNoMatch;
  } else if ([v isEqualToString:@"cancel"]) {
    result = ApxBiometricsCancel;
  } else {
    answers = NO;
    if (v.length) apx_log("biometrics: enroll|unenroll|auto|match|nomatch|cancel");
  }
  NSArray *prompts = nil;
  if (answers) {
    if (gWaiting.count) {
      prompts = gWaiting;
      gWaiting = nil;
    } else {
      gNext = gAuto ? 0 : result;
    }
  }
  BOOL now = gEnrolled;
  void (^changed)(BOOL) = gChanged;
  os_unfair_lock_unlock(&gLock);
  answer(prompts, result);
  if (now != was && changed) changed(now);
}
static void start(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    ApxParameterObserve(@"biometrics", ^{ applyParameter(); });
    applyParameter();
  });
}
BOOL ApxBiometricsEnrolled(void) {
  start();
  os_unfair_lock_lock(&gLock);
  BOOL e = gEnrolled;
  os_unfair_lock_unlock(&gLock);
  return e;
}
void ApxBiometricsObserve(void (^changed)(BOOL)) {
  start();
  os_unfair_lock_lock(&gLock);
  gChanged = [changed copy];
  os_unfair_lock_unlock(&gLock);
}
void ApxBiometricsPrompt(id owner, BOOL passcode, void (^reply)(ApxBiometricsResult)) {
  start();
  ApxBiometricsResult now = ApxBiometricsUnenrolled;
  BOOL waits = NO;
  os_unfair_lock_lock(&gLock);
  if (gEnrolled || passcode) {
    now = gNext ?: gAuto ? ApxBiometricsMatch : ApxBiometricsUnenrolled;
    gNext = 0;
    waits = !now;
  }
  if (waits) {
    ApxPrompt *p = [ApxPrompt new];
    p->_owner = owner;
    p->_reply = [reply copy];
    if (!gWaiting) gWaiting = [NSMutableArray array];
    [gWaiting addObject:p];
  }
  os_unfair_lock_unlock(&gLock);
  if (!waits) {
    reply(now);
    return;
  }
  apx_log("a Face ID prompt waits for: biometrics match|nomatch|cancel");
  ApxOnMain(^{
    os_unfair_lock_lock(&gLock);
    BOOL still = gWaiting.count > 0;
    os_unfair_lock_unlock(&gLock);
    if (still) ApxAppResignActive();  // as for every prompt of the system
  });
}
void ApxBiometricsWithdraw(id owner) {
  NSMutableArray *mine = [NSMutableArray array];
  os_unfair_lock_lock(&gLock);
  for (ApxPrompt *p in gWaiting) if (p->_owner == owner) [mine addObject:p];
  [gWaiting removeObjectsInArray:mine];
  os_unfair_lock_unlock(&gLock);
  answer(mine, ApxBiometricsAppCancel);
}
ApxBiometricsResult ApxBiometricsWait(void) {
  __block ApxBiometricsResult result = ApxBiometricsUnenrolled;
  if (apx_is_main_thread()) {
    __block BOOL done = NO;
    ApxBiometricsPrompt(nil, YES, ^(ApxBiometricsResult r) {
      result = r;
      done = YES;
    });
    while (!done) apx_run_loop(apx_now() + 1, 1);
  } else {
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    ApxBiometricsPrompt(nil, YES, ^(ApxBiometricsResult r) {
      result = r;
      dispatch_semaphore_signal(s);
    });
    dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
  }
  return result;
}

// ---- LAContext ----
static NSError *failure(NSInteger code) {
  static NSDictionary *texts;
  if (!texts)
    texts = @{
      @-1 : @"Application retry limit exceeded.",
      @-2 : @"Canceled by user.",
      @-7 : @"No identities are enrolled.",
      @-9 : @"Canceled by another authentication.",
      @-10 : @"Invalid context.",
      @-1004 : @"User interaction is required."
    };
  return [NSError errorWithDomain:LAErrorDomain code:code userInfo:@{
    NSLocalizedDescriptionKey : code == -7 ? @"Biometry is not enrolled." : @"Authentication failure.",
    NSDebugDescriptionErrorKey : texts[@(code)] ?: @""
  }];
}
@implementation LAContext {
  BOOL _invalid, _checked;
  NSData *_password;
}
- (LABiometryType)biometryType { return _checked ? LABiometryTypeFaceID : LABiometryTypeNone; }
- (BOOL)canEvaluatePolicy:(LAPolicy)policy error:(NSError **)error {
  if (policy == LAPolicyDeviceOwnerAuthenticationWithBiometricsOrCompanion) policy = LAPolicyDeviceOwnerAuthenticationWithBiometrics;
  if (error) *error = nil;
  _checked = YES;
  NSInteger code = _invalid ? LAErrorInvalidContext
                   : policy == LAPolicyDeviceOwnerAuthenticationWithBiometrics && !ApxBiometricsEnrolled()
                       ? LAErrorBiometryNotEnrolled
                   : policy == LAPolicyDeviceOwnerAuthenticationWithCompanion ? LAErrorCompanionNotAvailable
                       : 0;
  if (code && error) *error = failure(code);
  return code == 0;
}
- (NSData *)evaluatedPolicyDomainState {
  static const uint8_t face[32] = "the face of this simulated phone";
  return _checked && ApxBiometricsEnrolled() ? [NSData dataWithBytes:face length:sizeof face] : nil;
}
- (void)evaluatePolicy:(LAPolicy)policy localizedReason:(NSString *)reason reply:(void (^)(BOOL, NSError *))reply {
  if (!reason.length)
    [NSException raise:NSInvalidArgumentException format:@"Non-empty localizedReason must be provided."];
  _checked = YES;
  void (^send)(NSInteger) = ^(NSInteger code) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0),
                   ^{ reply(!code, code ? failure(code) : nil); });
  };
  BOOL companion = policy == LAPolicyDeviceOwnerAuthenticationWithCompanion;
  if (_invalid || _interactionNotAllowed || companion) {
    send(_invalid ? LAErrorInvalidContext : companion ? LAErrorCompanionNotAvailable : LAErrorNotInteractive);
    return;
  }
  if (policy != LAPolicyDeviceOwnerAuthentication && !ApxUsage(@"NSFaceIDUsageDescription"))
    apx_log("Info.plist has no NSFaceIDUsageDescription: a device with Face ID ends the app here");
  ApxBiometricsPrompt(self, policy == LAPolicyDeviceOwnerAuthentication, ^(ApxBiometricsResult r) {
    static const NSInteger codes[] = {LAErrorBiometryNotEnrolled, 0, LAErrorAuthenticationFailed, LAErrorUserCancel,
                                      LAErrorAppCancel};
    send(codes[r]);
  });
}
- (void)evaluateAccessControl:(SecAccessControlRef)control
                    operation:(LAAccessControlOperation)operation
              localizedReason:(NSString *)reason
                        reply:(void (^)(BOOL, NSError *))reply {
  [self evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:reason reply:reply];
}
- (void)invalidate {
  _invalid = YES;
  ApxBiometricsWithdraw(self);
}
- (BOOL)setCredential:(NSData *)credential type:(LACredentialType)type {
  _password = [credential copy];
  return YES;
}
- (BOOL)isCredentialSet:(LACredentialType)type { return _password != nil; }
@end
