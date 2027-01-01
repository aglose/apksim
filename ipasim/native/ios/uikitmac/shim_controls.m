// Control command implementation for libapksim_ios_shim.dylib.
// Implements the full iOS control surface defined in docs/internals/ios-protocol.md:
// appearance, open URL, clipboard, device/size, rotate, window, logcat, export-data/import-data,
// real Mach task_vm_info phys_footprint stats, CoreAnimation/runloop settle, restart, ping, quit.
#import "shim_controls.h"
#import "shim_capture.h"
#import "shim_input.h"
#import "shim_net.h"
#import "shim_tree.h"

#include "../common/ios_archive.h"
#include "../common/ios_protocol.h"

#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static os_unfair_lock gCtrlLock = OS_UNFAIR_LOCK_INIT;
static NSString *gDataDir = nil;
static NSString *gBundleId = nil;
static NSString *gAppPath = nil;
static NSString *gDeviceName = nil;
static NSString *gInitialAppearance = nil;
static NSString *gWindowMode = nil;
static BOOL gHeadless = NO;
static BOOL gAppliedInitialWindow = NO;
static BOOL gBiometricsEnrolled = YES;
static BOOL gBiometricsAutoMatch = NO;
static int gBiometricsQueuedAction = 0;  // 0=none, 1=match, 2=nomatch, 3=cancel
static NSMutableArray *gBiometricsPendingReplies = nil;
static int gPermPolicy = 0;  // 0=default, 1=grant/allow, -1=deny
static NSMutableDictionary<NSString *, NSNumber *> *gPermByService = nil;  // `permission grant|revoke NAME`, over gPermPolicy
static NSInteger gBleState = 5;  // CBManagerStatePoweredOn (5)
static double gSimLat = 0.0;
static double gSimLng = 0.0;
static BOOL gHasSimLocation = NO;
static NSString *gCameraMode = @"pattern";
static NSString *gCameraImagePath = nil;
static NSString *gPickedImagePath = nil;
static id gPendingPicker = nil;
static BOOL gPendingPickerIsPH = NO;
static double gAccelX = 0.0, gAccelY = -1.0, gAccelZ = 0.0;
static double gGyroX = 0.0, gGyroY = 0.0, gGyroZ = 0.0;
static long long gSimSteps = 1234;
static double gHealthSteps = 8420.0;
static double gHealthHeartRate = 72.0;
static double gHealthActiveEnergy = 450.0;
static double gHealthDistance = 6200.0;
static int gHealthAuth = 1;  // 1=authorized, -1=denied
static char gQuitReason[256] = "quit command";

// Caller holds gCtrlLock.
static int perm_policy_locked(NSString *service) {
  NSNumber *own = gPermByService[service];
  return own ? own.intValue : gPermPolicy;
}

// ---- Runtime Service Hooks (CoreLocation, LocalAuthentication, CoreBluetooth,
//      UserNotifications/Push, Camera/PhotoPicker, CoreMotion, HealthKit) ----
// Pure Objective-C runtime swizzling via NSClassFromString so libapksim_ios_shim.dylib requires
// zero additional framework link dependencies and imposes zero overhead on apps that do not link them.
static os_unfair_lock gSvcLock = OS_UNFAIR_LOCK_INIT;
static BOOL gLocHooksInstalled = NO;
static BOOL gBioHooksInstalled = NO;
static BOOL gBleHooksInstalled = NO;
static BOOL gNotifHooksInstalled = NO;
static BOOL gPushHooksInstalled = NO;
static BOOL gCameraHooksInstalled = NO;
static BOOL gMotionHooksInstalled = NO;
static BOOL gHealthHooksInstalled = NO;
static NSHashTable *gLocManagers = nil;
static NSHashTable *gBleManagers = nil;
static NSHashTable *gMotionManagers = nil;
static NSHashTable *gPedometers = nil;
static const void *kApksimLocStoppedKey = &kApksimLocStoppedKey;
static const void *kApksimBleQueueKey = &kApksimBleQueueKey;
// Handlers and queues below are read on a control connection's thread, so they use the atomic association policies:
// the _NONATOMIC ones return an object that a stop call on another thread may be releasing.
static const void *kApksimAccelQueueKey = &kApksimAccelQueueKey;
static const void *kApksimAccelHandlerKey = &kApksimAccelHandlerKey;
static const void *kApksimGyroQueueKey = &kApksimGyroQueueKey;
static const void *kApksimGyroHandlerKey = &kApksimGyroHandlerKey;
static const void *kApksimPedometerHandlerKey = &kApksimPedometerHandlerKey;
static const void *kApksimAvOutDelegateKey = &kApksimAvOutDelegateKey;
static const void *kApksimAvOutQueueKey = &kApksimAvOutQueueKey;
static const void *kApksimAvSessOutputsKey = &kApksimAvSessOutputsKey;
static const void *kApksimAvSessPreviewsKey = &kApksimAvSessPreviewsKey;
static const void *kApksimAvSessRunningKey = &kApksimAvSessRunningKey;
static const void *kApksimAvSessTimerKey = &kApksimAvSessTimerKey;
static BOOL gAvCaptureHooksInstalled = NO;

@protocol ApksimCLLocationInit <NSObject>
- (instancetype)initWithLatitude:(double)latitude longitude:(double)longitude;
@end

static id svc_make_cl_location(double lat, double lng) {
  Class clLocCls = NSClassFromString(@"CLLocation");
  if (!clLocCls) return nil;
  if (![clLocCls instancesRespondToSelector:@selector(initWithLatitude:longitude:)]) return nil;
  return [(id<ApksimCLLocationInit>)[clLocCls alloc] initWithLatitude:lat longitude:lng];
}

static void svc_track_loc_manager(id mgr) {
  if (!mgr) return;
  os_unfair_lock_lock(&gSvcLock);
  if (!gLocManagers) gLocManagers = [NSHashTable weakObjectsHashTable];
  [gLocManagers addObject:mgr];
  os_unfair_lock_unlock(&gSvcLock);
}

static void svc_notify_loc_auth_async(id mgr, int status) {
  if (!mgr) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    SEL selDelegate = NSSelectorFromString(@"delegate");
    if (![mgr respondsToSelector:selDelegate]) return;
    id del = ((id (*)(id, SEL))objc_msgSend)(mgr, selDelegate);
    if (!del) return;
    SEL selModern = NSSelectorFromString(@"locationManagerDidChangeAuthorization:");
    SEL selLegacy = NSSelectorFromString(@"locationManager:didChangeAuthorizationStatus:");
    if ([del respondsToSelector:selModern]) {
      ((void (*)(id, SEL, id))objc_msgSend)(del, selModern, mgr);
    } else if ([del respondsToSelector:selLegacy]) {
      ((void (*)(id, SEL, id, int))objc_msgSend)(del, selLegacy, mgr, status);
    }
  });
}

static void svc_notify_loc_update_async(id mgr, double lat, double lng) {
  if (!mgr) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    id loc = svc_make_cl_location(lat, lng);
    if (!loc) return;
    SEL selDelegate = NSSelectorFromString(@"delegate");
    if (![mgr respondsToSelector:selDelegate]) return;
    id del = ((id (*)(id, SEL))objc_msgSend)(mgr, selDelegate);
    if (!del) return;
    SEL selUpdate = NSSelectorFromString(@"locationManager:didUpdateLocations:");
    if ([del respondsToSelector:selUpdate]) {
      ((void (*)(id, SEL, id, id))objc_msgSend)(del, selUpdate, mgr, @[loc]);
    }
  });
}

// What a device answers startUpdatingLocation and requestLocation with while location is denied.
static void svc_notify_loc_denied_async(id mgr) {
  if (!mgr) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    SEL selDelegate = NSSelectorFromString(@"delegate");
    if (![mgr respondsToSelector:selDelegate]) return;
    id del = ((id (*)(id, SEL))objc_msgSend)(mgr, selDelegate);
    SEL selFail = NSSelectorFromString(@"locationManager:didFailWithError:");
    if ([del respondsToSelector:selFail]) {
      NSError *err = [NSError errorWithDomain:@"kCLErrorDomain" code:1 userInfo:nil];  // kCLErrorDenied
      ((void (*)(id, SEL, id, id))objc_msgSend)(del, selFail, mgr, err);
    }
  });
}

static NSArray *svc_loc_managers(void) {
  os_unfair_lock_lock(&gSvcLock);
  NSArray *managers = gLocManagers ? [gLocManagers allObjects] : @[];
  os_unfair_lock_unlock(&gSvcLock);
  return managers;
}

static void svc_broadcast_location(double lat, double lng) {
  os_unfair_lock_lock(&gCtrlLock);
  BOOL denied = perm_policy_locked(@"location") < 0;
  os_unfair_lock_unlock(&gCtrlLock);
  if (denied) return;
  for (id mgr in svc_loc_managers()) {
    if (objc_getAssociatedObject(mgr, kApksimLocStoppedKey)) continue;
    svc_notify_loc_update_async(mgr, lat, lng);
  }
}

typedef void (*ApksimVoidIdIMP)(id, SEL, id);
typedef void (*ApksimVoidIMP)(id, SEL);
typedef int (*ApksimIntIMP)(id, SEL);
typedef BOOL (*ApksimBoolIMP)(id, SEL);
typedef id (*ApksimIdIMP)(id, SEL);

static ApksimVoidIdIMP gOrigLocSetDelegate = NULL;
static ApksimIntIMP gOrigLocClassAuthStatus = NULL;
static ApksimIntIMP gOrigLocInstAuthStatus = NULL;
static ApksimBoolIMP gOrigLocServicesEnabled = NULL;
static ApksimIdIMP gOrigLocGetLocation = NULL;
static ApksimVoidIMP gOrigLocStartUpdating = NULL;
static ApksimVoidIMP gOrigLocStopUpdating = NULL;
static ApksimVoidIMP gOrigLocRequestLocation = NULL;
static ApksimVoidIMP gOrigLocReqWhenInUse = NULL;
static ApksimVoidIMP gOrigLocReqAlways = NULL;

static void apksim_cl_setDelegate(id self, SEL _cmd, id delegate) {
  svc_track_loc_manager(self);
  if (gOrigLocSetDelegate) gOrigLocSetDelegate(self, _cmd, delegate);
  os_unfair_lock_lock(&gCtrlLock);
  BOOL sim = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  os_unfair_lock_unlock(&gCtrlLock);
  if ((sim || perm != 0) && delegate) {
    svc_notify_loc_auth_async(self, perm < 0 ? 2 : 4);
  }
}

static int apksim_cl_classAuthStatus(id self, SEL _cmd) {
  os_unfair_lock_lock(&gCtrlLock);
  BOOL sim = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm < 0) return 2;  // kCLAuthorizationStatusDenied
  if (sim || perm > 0) return 4;  // kCLAuthorizationStatusAuthorizedWhenInUse
  return gOrigLocClassAuthStatus ? gOrigLocClassAuthStatus(self, _cmd) : 0;
}

static int apksim_cl_instAuthStatus(id self, SEL _cmd) {
  os_unfair_lock_lock(&gCtrlLock);
  BOOL sim = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm < 0) return 2;
  if (sim || perm > 0) return 4;
  return gOrigLocInstAuthStatus ? gOrigLocInstAuthStatus(self, _cmd) : 0;
}

static BOOL apksim_cl_servicesEnabled(id self, SEL _cmd) {
  os_unfair_lock_lock(&gCtrlLock);
  BOOL active = gHasSimLocation || (perm_policy_locked(@"location") > 0);
  os_unfair_lock_unlock(&gCtrlLock);
  if (active) return YES;
  return gOrigLocServicesEnabled ? gOrigLocServicesEnabled(self, _cmd) : NO;
}

static id apksim_cl_location(id self, SEL _cmd) {
  os_unfair_lock_lock(&gCtrlLock);
  BOOL has = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  double lat = gSimLat, lng = gSimLng;
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm < 0) return nil;
  if (has) {
    return svc_make_cl_location(lat, lng);
  }
  return gOrigLocGetLocation ? gOrigLocGetLocation(self, _cmd) : nil;
}

static void apksim_cl_startUpdating(id self, SEL _cmd) {
  svc_track_loc_manager(self);
  objc_setAssociatedObject(self, kApksimLocStoppedKey, nil, OBJC_ASSOCIATION_ASSIGN);
  os_unfair_lock_lock(&gCtrlLock);
  BOOL has = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  double lat = gSimLat, lng = gSimLng;
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm < 0) {
    svc_notify_loc_denied_async(self);
    return;
  }
  if (has) {
    svc_notify_loc_update_async(self, lat, lng);
    return;
  }
  if (gOrigLocStartUpdating) gOrigLocStartUpdating(self, _cmd);
}

static void apksim_cl_stopUpdating(id self, SEL _cmd) {
  objc_setAssociatedObject(self, kApksimLocStoppedKey, @YES, OBJC_ASSOCIATION_RETAIN);
  if (gOrigLocStopUpdating) gOrigLocStopUpdating(self, _cmd);
}

static void apksim_cl_requestLocation(id self, SEL _cmd) {
  svc_track_loc_manager(self);
  objc_setAssociatedObject(self, kApksimLocStoppedKey, nil, OBJC_ASSOCIATION_ASSIGN);
  os_unfair_lock_lock(&gCtrlLock);
  BOOL has = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  double lat = gSimLat, lng = gSimLng;
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm < 0) {
    svc_notify_loc_denied_async(self);
    return;
  }
  if (has) {
    svc_notify_loc_update_async(self, lat, lng);
    return;
  }
  if (gOrigLocRequestLocation) gOrigLocRequestLocation(self, _cmd);
}

static void apksim_cl_reqWhenInUse(id self, SEL _cmd) {
  svc_track_loc_manager(self);
  os_unfair_lock_lock(&gCtrlLock);
  BOOL has = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  double lat = gSimLat, lng = gSimLng;
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm < 0) {
    svc_notify_loc_auth_async(self, 2);
    return;
  }
  if (has || perm > 0) {
    svc_notify_loc_auth_async(self, 4);
    if (has) svc_notify_loc_update_async(self, lat, lng);
    return;
  }
  if (gOrigLocReqWhenInUse) gOrigLocReqWhenInUse(self, _cmd);
}

static void apksim_cl_reqAlways(id self, SEL _cmd) {
  svc_track_loc_manager(self);
  os_unfair_lock_lock(&gCtrlLock);
  BOOL has = gHasSimLocation;
  int perm = perm_policy_locked(@"location");
  double lat = gSimLat, lng = gSimLng;
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm < 0) {
    svc_notify_loc_auth_async(self, 2);
    return;
  }
  if (has || perm > 0) {
    svc_notify_loc_auth_async(self, 3);  // kCLAuthorizationStatusAuthorizedAlways
    if (has) svc_notify_loc_update_async(self, lat, lng);
    return;
  }
  if (gOrigLocReqAlways) gOrigLocReqAlways(self, _cmd);
}

// LocalAuthentication (LAContext) hooks
typedef void (^ApksimBioReplyBlock)(BOOL success, NSError * _Nullable error);

@interface ApksimBioPending : NSObject
@property (nonatomic, strong, nonnull) id context;  // kept while its prompt waits: apps often drop their own reference
@property (nonatomic, copy, nonnull) ApksimBioReplyBlock reply;
@end
@implementation ApksimBioPending
@end

static ApksimVoidIMP gOrigBioInvalidate = NULL;

static NSError *svc_bio_error(NSInteger code, NSString *desc) {
  return [NSError errorWithDomain:@"com.apple.LocalAuthentication"
                             code:code
                         userInfo:@{NSLocalizedDescriptionKey: desc ?: @"Biometry error"}];
}

static void svc_resolve_bio_reply(ApksimBioReplyBlock reply, int action) {
  if (!reply) return;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    if (action == 1) {
      reply(YES, nil);
    } else if (action == 2) {
      reply(NO, svc_bio_error(-1, @"Authentication failed"));
    } else if (action == 3) {
      reply(NO, svc_bio_error(-2, @"User canceled authentication"));
    } else if (action == 4) {
      reply(NO, svc_bio_error(-9, @"Authentication was canceled by application"));
    } else {
      reply(NO, svc_bio_error(-7, @"Biometry is not enrolled"));
    }
  });
}

static void svc_flush_pending_bio(int action) {
  os_unfair_lock_lock(&gCtrlLock);
  NSArray *pending = gBiometricsPendingReplies.count > 0 ? [gBiometricsPendingReplies copy] : nil;
  [gBiometricsPendingReplies removeAllObjects];
  if (!pending) {
    // In auto mode a queued match has nothing to add, and would answer the first prompt after `biometrics enroll`.
    gBiometricsQueuedAction = (action == 1 && gBiometricsAutoMatch) ? 0 : action;
  }
  os_unfair_lock_unlock(&gCtrlLock);
  for (ApksimBioPending *p in pending) {
    svc_resolve_bio_reply(p.reply, action);
  }
}

// evaluatePolicy never reaches the real context, so -invalidate has to fail the replies it would have failed.
static void apksim_la_invalidate(id self, SEL _cmd) {
  NSMutableArray<ApksimBioPending *> *mine = [NSMutableArray array];
  os_unfair_lock_lock(&gCtrlLock);
  for (ApksimBioPending *p in gBiometricsPendingReplies) {
    if (p.context == self) [mine addObject:p];
  }
  for (ApksimBioPending *p in mine) {
    [gBiometricsPendingReplies removeObject:p];
  }
  os_unfair_lock_unlock(&gCtrlLock);
  for (ApksimBioPending *p in mine) {
    svc_resolve_bio_reply(p.reply, 4);
  }
  if (gOrigBioInvalidate) gOrigBioInvalidate(self, _cmd);
}

static BOOL apksim_la_canEvaluate(id self, SEL _cmd, NSInteger policy, NSError * __autoreleasing *error) {
  (void)self;
  (void)_cmd;
  (void)policy;
  os_unfair_lock_lock(&gCtrlLock);
  BOOL enrolled = gBiometricsEnrolled;
  os_unfair_lock_unlock(&gCtrlLock);
  if (enrolled) {
    if (error) *error = nil;
    return YES;
  }
  if (error) *error = svc_bio_error(-7, @"Biometry is not enrolled");
  return NO;
}

static NSInteger apksim_la_biometryType(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  os_unfair_lock_lock(&gCtrlLock);
  BOOL enrolled = gBiometricsEnrolled;
  os_unfair_lock_unlock(&gCtrlLock);
  return enrolled ? 2 : 0;  // LABiometryTypeFaceID (2) / None (0)
}

static void apksim_la_evaluate(id self, SEL _cmd, NSInteger policy, NSString *reason, ApksimBioReplyBlock reply) {
  (void)_cmd;
  (void)policy;
  (void)reason;
  if (!reply) return;
  ApksimBioReplyBlock copy = [reply copy];
  ApksimBioPending *waiting = [[ApksimBioPending alloc] init];
  waiting.context = self;
  waiting.reply = copy;
  os_unfair_lock_lock(&gCtrlLock);
  BOOL enrolled = gBiometricsEnrolled;
  BOOL autoMatch = gBiometricsAutoMatch;
  int queued = gBiometricsQueuedAction;
  gBiometricsQueuedAction = 0;
  if (enrolled && queued == 0 && !autoMatch) {
    if (!gBiometricsPendingReplies) gBiometricsPendingReplies = [NSMutableArray array];
    [gBiometricsPendingReplies addObject:waiting];
    os_unfair_lock_unlock(&gCtrlLock);
    return;
  }
  os_unfair_lock_unlock(&gCtrlLock);

  if (!enrolled) {
    svc_resolve_bio_reply(copy, 0);
  } else if (queued != 0) {
    svc_resolve_bio_reply(copy, queued);
  } else {
    svc_resolve_bio_reply(copy, 1);
  }
}

// CoreBluetooth (CBCentralManager / CBManager) hooks
typedef void *(*ApksimCBInitIMP)(void *, SEL, id, id, id);
static ApksimCBInitIMP gOrigCBInit = NULL;

static void svc_ble_notify_manager_async(id mgr) {
  if (!mgr) return;
  id qObj = objc_getAssociatedObject(mgr, kApksimBleQueueKey);
  dispatch_queue_t q = qObj ? (dispatch_queue_t)qObj : dispatch_get_main_queue();
  dispatch_async(q, ^{
    SEL selDelegate = NSSelectorFromString(@"delegate");
    if (![mgr respondsToSelector:selDelegate]) return;
    id del = ((id (*)(id, SEL))objc_msgSend)(mgr, selDelegate);
    if (!del) return;
    SEL selUpdate = NSSelectorFromString(@"centralManagerDidUpdateState:");
    if ([del respondsToSelector:selUpdate]) {
      ((void (*)(id, SEL, id))objc_msgSend)(del, selUpdate, mgr);
    }
  });
}

static void svc_ble_broadcast_state(void) {
  os_unfair_lock_lock(&gSvcLock);
  NSArray *managers = gBleManagers ? [gBleManagers allObjects] : @[];
  os_unfair_lock_unlock(&gSvcLock);
  for (id mgr in managers) {
    svc_ble_notify_manager_async(mgr);
  }
}

static void *apksim_cb_init(void *rawSelf, SEL _cmd, id delegate, id queue, id options) {
  void *rawRet = gOrigCBInit ? gOrigCBInit(rawSelf, _cmd, delegate, queue, options) : rawSelf;
  if (rawRet) {
    id mgr = (__bridge id)rawRet;
    if (queue) {
      objc_setAssociatedObject(mgr, kApksimBleQueueKey, queue, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    os_unfair_lock_lock(&gSvcLock);
    if (!gBleManagers) gBleManagers = [NSHashTable weakObjectsHashTable];
    [gBleManagers addObject:mgr];
    os_unfair_lock_unlock(&gSvcLock);
    svc_ble_notify_manager_async(mgr);
  }
  return rawRet;
}

static NSInteger apksim_cb_state(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  os_unfair_lock_lock(&gCtrlLock);
  NSInteger st = gBleState;
  os_unfair_lock_unlock(&gCtrlLock);
  return st;
}

static NSInteger apksim_cb_authorization(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  os_unfair_lock_lock(&gCtrlLock);
  NSInteger st = gBleState;
  os_unfair_lock_unlock(&gCtrlLock);
  if (st == 3) return 2;  // CBManagerAuthorizationDenied
  if (st == 2) return 1;  // CBManagerAuthorizationRestricted
  return 3;               // CBManagerAuthorizationAllowedAlways
}

static void apksim_cb_scan(id self, SEL _cmd, id services, id options) {
  (void)self;
  (void)_cmd;
  (void)services;
  (void)options;
}

static void apksim_cb_stopScan(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
}

// UserNotifications (UNUserNotificationCenter) hooks
typedef void (^ApksimNotifAuthBlock)(BOOL granted, NSError * _Nullable error);
typedef void (*ApksimNotifReqIMP)(id, SEL, NSUInteger, ApksimNotifAuthBlock);
static ApksimNotifReqIMP gOrigNotifReqAuth = NULL;

static void apksim_un_requestAuth(id self, SEL _cmd, NSUInteger options, ApksimNotifAuthBlock completionHandler) {
  os_unfair_lock_lock(&gCtrlLock);
  int perm = perm_policy_locked(@"notifications");
  os_unfair_lock_unlock(&gCtrlLock);
  if (perm != 0) {
    if (completionHandler) {
      ApksimNotifAuthBlock copy = [completionHandler copy];
      BOOL granted = (perm > 0);
      dispatch_async(dispatch_get_main_queue(), ^{
        copy(granted, nil);
      });
    }
    return;
  }
  if (gOrigNotifReqAuth) gOrigNotifReqAuth(self, _cmd, options, completionHandler);
}

// Push Notifications (UIApplication -registerForRemoteNotifications + push delivery)
static void apksim_app_registerForRemoteNotifications(id self, SEL _cmd) {
  (void)_cmd;
  dispatch_async(dispatch_get_main_queue(), ^{
    UIApplication *app = (UIApplication *)self;
    id del = app.delegate;
    SEL selDidReg = NSSelectorFromString(@"application:didRegisterForRemoteNotificationsWithDeviceToken:");
    if (del && [del respondsToSelector:selDidReg]) {
      uint8_t raw[32];
      for (size_t i = 0; i < sizeof(raw); i++) raw[i] = (uint8_t)(0xA0u + i);
      NSData *tok = [NSData dataWithBytes:raw length:sizeof(raw)];
      ((void (*)(id, SEL, id, id))objc_msgSend)(del, selDidReg, app, tok);
    }
  });
}

static NSString *svc_deliver_push(NSString *payload) {
  NSString *trimmed = [payload stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (trimmed.length == 0) {
    return @"error: usage: push JSON | push key=value... | push TITLE [BODY...]";
  }

  NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
  NSString *title = @"";
  NSString *body = @"";

  if ([trimmed hasPrefix:@"{"]) {
    NSData *d = [trimmed dataUsingEncoding:NSUTF8StringEncoding];
    id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if (![obj isKindOfClass:[NSDictionary class]]) {
      return @"error: invalid JSON push payload";
    }
    [userInfo addEntriesFromDictionary:(NSDictionary *)obj];
    id aps = userInfo[@"aps"];
    if ([aps isKindOfClass:[NSDictionary class]]) {
      id alert = ((NSDictionary *)aps)[@"alert"];
      if ([alert isKindOfClass:[NSDictionary class]]) {
        if ([((NSDictionary *)alert)[@"title"] isKindOfClass:[NSString class]]) title = ((NSDictionary *)alert)[@"title"];
        if ([((NSDictionary *)alert)[@"body"] isKindOfClass:[NSString class]]) body = ((NSDictionary *)alert)[@"body"];
      } else if ([alert isKindOfClass:[NSString class]]) {
        body = (NSString *)alert;
      }
    }
  } else {
    NSArray<NSString *> *parts = [trimmed componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *lastKey = nil;
    for (NSString *tok in parts) {
      if (tok.length == 0) continue;
      NSRange eq = [tok rangeOfString:@"="];
      if (eq.location != NSNotFound && eq.location > 0) {
        lastKey = [tok substringToIndex:eq.location];
        userInfo[lastKey] = [tok substringFromIndex:eq.location + 1];
      } else if (lastKey) {
        userInfo[lastKey] = [NSString stringWithFormat:@"%@ %@", userInfo[lastKey], tok];  // title=Hello there
      }
    }
    if (lastKey) {
      title = userInfo[@"title"] ?: @"";
      body = userInfo[@"body"] ?: @"";
      [userInfo removeObjectForKey:@"title"];
      [userInfo removeObjectForKey:@"body"];
    } else {
      NSRange sp = [trimmed rangeOfString:@" "];
      if (sp.location != NSNotFound) {
        title = [trimmed substringToIndex:sp.location];
        body = [[trimmed substringFromIndex:sp.location + 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
      } else {
        title = trimmed;
      }
    }
    if (!userInfo[@"aps"]) {
      NSMutableDictionary *alert = [NSMutableDictionary dictionary];
      if (title.length > 0) alert[@"title"] = title;
      if (body.length > 0) alert[@"body"] = body;
      userInfo[@"aps"] = @{@"alert": alert};
    }
  }

  __block int delivered = 0;
  dispatch_sync(dispatch_get_main_queue(), ^{
    UIApplication *app = [UIApplication sharedApplication];
    id del = app.delegate;
    SEL selFetch = NSSelectorFromString(@"application:didReceiveRemoteNotification:fetchCompletionHandler:");
    SEL selLegacy = NSSelectorFromString(@"application:didReceiveRemoteNotification:");
    if (del && [del respondsToSelector:selFetch]) {
      void (^done)(NSUInteger) = ^(NSUInteger result) { (void)result; };
      ((void (*)(id, SEL, id, id, id))objc_msgSend)(del, selFetch, app, userInfo, done);
      delivered++;
    } else if (del && [del respondsToSelector:selLegacy]) {
      ((void (*)(id, SEL, id, id))objc_msgSend)(del, selLegacy, app, userInfo);
      delivered++;
    }

    Class unCenterCls = NSClassFromString(@"UNUserNotificationCenter");
    Class unContentCls = NSClassFromString(@"UNMutableNotificationContent");
    Class unReqCls = NSClassFromString(@"UNNotificationRequest");
    Class unNotifCls = NSClassFromString(@"UNNotification");
    if (unCenterCls && unContentCls && unReqCls && unNotifCls) {
      SEL selCurrent = NSSelectorFromString(@"currentNotificationCenter");
      SEL selDel = NSSelectorFromString(@"delegate");
      if ([unCenterCls respondsToSelector:selCurrent]) {
        id center = ((id (*)(id, SEL))objc_msgSend)(unCenterCls, selCurrent);
        id unDel = (center && [center respondsToSelector:selDel])
            ? ((id (*)(id, SEL))objc_msgSend)(center, selDel) : nil;
        SEL selWillPresent = NSSelectorFromString(@"userNotificationCenter:willPresentNotification:withCompletionHandler:");
        SEL selMakeReq = NSSelectorFromString(@"requestWithIdentifier:content:trigger:");
        SEL selMakeNotif = NSSelectorFromString(@"notificationWithRequest:date:");
        if (unDel && [unDel respondsToSelector:selWillPresent] &&
            [unReqCls respondsToSelector:selMakeReq] &&
            [unNotifCls respondsToSelector:selMakeNotif]) {
          id content = [[unContentCls alloc] init];
          if (title.length > 0) [content setValue:title forKey:@"title"];
          if (body.length > 0) [content setValue:body forKey:@"body"];
          [content setValue:userInfo forKey:@"userInfo"];
          NSString *reqId = [NSUUID UUID].UUIDString;
          id req = ((id (*)(id, SEL, id, id, id))objc_msgSend)(unReqCls, selMakeReq, reqId, content, nil);
          id notif = req ? ((id (*)(id, SEL, id, id))objc_msgSend)(unNotifCls, selMakeNotif, req, [NSDate date]) : nil;
          if (notif) {
            void (^presentDone)(NSUInteger) = ^(NSUInteger opts) { (void)opts; };
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(unDel, selWillPresent, center, notif, presentDone);
            delivered++;
          }
        }
      }
    }
  });
  return delivered > 0 ? @"ok" : @"ok (no push delegate registered)";
}

// Camera & Photo Picker (UIImagePickerController, PHPickerViewController, AVCaptureSession)
@protocol ApksimItemProviderInit <NSObject>
- (instancetype)initWithObject:(id)object;
@end

@protocol ApksimPHPickerResInit <NSObject>
- (instancetype)_initWithItemProvider:(id)provider itemIdentifier:(nullable NSString *)identifier;
@end

typedef void (*ApksimPresentVCIMP)(id, SEL, id, BOOL, dispatch_block_t);
static ApksimPresentVCIMP gOrigPresentVC = NULL;

static void svc_fill_camera_bgra(uint8_t *buf, size_t bpr, int width, int height, uint64_t frameIdx) {
  static const uint8_t bars[6][3] = {
    {235, 64, 52}, {245, 197, 66}, {76, 187, 23},
    {46, 168, 224}, {140, 82, 255}, {240, 240, 240},
  };
  int bandX = (int)((frameIdx * 8u) % (uint64_t)width);
  for (int y = 0; y < height; y++) {
    uint8_t *row = buf + (size_t)y * bpr;
    for (int x = 0; x < width; x++) {
      int bi = (x * 6) / width;
      if (bi > 5) bi = 5;
      size_t off = (size_t)x * 4u;
      if (x >= bandX && x < bandX + 16 && y >= height / 2 - 12 && y < height / 2 + 12) {
        row[off + 0] = 255; row[off + 1] = 255; row[off + 2] = 255; row[off + 3] = 255;
      } else {
        row[off + 0] = bars[bi][2];  // B
        row[off + 1] = bars[bi][1];  // G
        row[off + 2] = bars[bi][0];  // R
        row[off + 3] = 255;          // A
      }
    }
  }
}

static CGImageRef svc_make_camera_cgimage(int width, int height, uint64_t frameIdx, NSString *mode, NSString *imgPath) {
  if ([mode isEqualToString:@"image"] && imgPath.length > 0) {
    Class uiImgCls = NSClassFromString(@"UIImage");
    SEL selFromFile = NSSelectorFromString(@"imageWithContentsOfFile:");
    SEL selCG = NSSelectorFromString(@"CGImage");
    if (uiImgCls && [uiImgCls respondsToSelector:selFromFile]) {
      id uiImg = ((id (*)(id, SEL, id))objc_msgSend)(uiImgCls, selFromFile, imgPath);
      if (uiImg && [uiImg respondsToSelector:selCG]) {
        CGImageRef cg = ((CGImageRef (*)(id, SEL))objc_msgSend)(uiImg, selCG);
        if (cg) return (CGImageRef)CFRetain(cg);
      }
    }
  }
  size_t bpr = (size_t)width * 4u;
  uint8_t *buf = calloc((size_t)height, bpr);
  if (!buf) return NULL;
  svc_fill_camera_bgra(buf, bpr, width, height, frameIdx);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)width, (size_t)height, 8, bpr, cs,
                                           kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGImageRef cgImg = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
  if (ctx) CGContextRelease(ctx);
  if (cs) CGColorSpaceRelease(cs);
  free(buf);
  return cgImg;
}

static id svc_make_pattern_uiimage(int width, int height) {
  Class uiImgCls = NSClassFromString(@"UIImage");
  SEL selFromCG = NSSelectorFromString(@"imageWithCGImage:");
  if (!uiImgCls || ![uiImgCls respondsToSelector:selFromCG]) return nil;
  CGImageRef cgImg = svc_make_camera_cgimage(width, height, 0, @"pattern", nil);
  id uiImg = cgImg ? ((id (*)(id, SEL, CGImageRef))objc_msgSend)(uiImgCls, selFromCG, cgImg) : nil;
  if (cgImg) CGImageRelease(cgImg);
  return uiImg;
}

static id svc_load_uiimage(NSString *path) {
  if (path.length == 0) return nil;
  Class uiImgCls = NSClassFromString(@"UIImage");
  SEL selFromFile = NSSelectorFromString(@"imageWithContentsOfFile:");
  if (!uiImgCls || ![uiImgCls respondsToSelector:selFromFile]) return nil;
  return ((id (*)(id, SEL, id))objc_msgSend)(uiImgCls, selFromFile, path);
}

static void svc_resolve_picker_async(id picker, id image, BOOL cancelled) {
  if (!picker) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    SEL selDelegate = NSSelectorFromString(@"delegate");
    if (![picker respondsToSelector:selDelegate]) return;
    id del = ((id (*)(id, SEL))objc_msgSend)(picker, selDelegate);
    if (!del) return;
    if (cancelled || !image) {
      SEL selCancel = NSSelectorFromString(@"imagePickerControllerDidCancel:");
      if ([del respondsToSelector:selCancel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(del, selCancel, picker);
      }
      return;
    }
    SEL selFinish = NSSelectorFromString(@"imagePickerController:didFinishPickingMediaWithInfo:");
    if ([del respondsToSelector:selFinish]) {
      NSDictionary *info = @{
        @"UIImagePickerControllerOriginalImage": image,
        @"UIImagePickerControllerMediaType": @"public.image",
      };
      ((void (*)(id, SEL, id, id))objc_msgSend)(del, selFinish, picker, info);
    }
  });
}

static void svc_resolve_ph_picker_async(id picker, id image, BOOL cancelled) {
  if (!picker) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    SEL selDelegate = NSSelectorFromString(@"delegate");
    if (![picker respondsToSelector:selDelegate]) return;
    id del = ((id (*)(id, SEL))objc_msgSend)(picker, selDelegate);
    if (!del) return;
    SEL selFinish = NSSelectorFromString(@"picker:didFinishPicking:");
    if (![del respondsToSelector:selFinish]) return;
    if (cancelled || !image) {
      ((void (*)(id, SEL, id, id))objc_msgSend)(del, selFinish, picker, @[]);
      return;
    }
    Class provCls = NSClassFromString(@"NSItemProvider");
    Class resCls = NSClassFromString(@"PHPickerResult");
    id res = nil;
    if (provCls && resCls &&
        [provCls instancesRespondToSelector:@selector(initWithObject:)] &&
        [resCls instancesRespondToSelector:@selector(_initWithItemProvider:itemIdentifier:)]) {
      id prov = [(id<ApksimItemProviderInit>)[provCls alloc] initWithObject:image];
      if (prov) {
        res = [(id<ApksimPHPickerResInit>)[resCls alloc] _initWithItemProvider:prov itemIdentifier:@"apksim-pick"];
      }
    }
    ((void (*)(id, SEL, id, id))objc_msgSend)(del, selFinish, picker, res ? @[res] : @[]);
  });
}

static BOOL apksim_picker_isSourceAvailable(id self, SEL _cmd, NSInteger sourceType) {
  (void)self;
  (void)_cmd;
  if (sourceType == 1) {  // UIImagePickerControllerSourceTypeCamera
    os_unfair_lock_lock(&gCtrlLock);
    BOOL enabled = ![gCameraMode isEqualToString:@"off"];
    os_unfair_lock_unlock(&gCtrlLock);
    return enabled;
  }
  return YES;
}

static void apksim_vc_presentVC(id self, SEL _cmd, id vcToPresent, BOOL animated, dispatch_block_t completion) {
  Class pickerCls = NSClassFromString(@"UIImagePickerController");
  Class phPickerCls = NSClassFromString(@"PHPickerViewController");
  if (phPickerCls && [vcToPresent isKindOfClass:phPickerCls]) {
    os_unfair_lock_lock(&gCtrlLock);
    NSString *queuedPick = gPickedImagePath;
    gPickedImagePath = nil;
    if (!queuedPick) {
      gPendingPicker = vcToPresent;
      gPendingPickerIsPH = YES;
    }
    os_unfair_lock_unlock(&gCtrlLock);
    if (completion) completion();
    if (queuedPick.length > 0) {
      id img = svc_load_uiimage(queuedPick);
      svc_resolve_ph_picker_async(vcToPresent, img, img == nil);
    }
    return;
  }
  if (pickerCls && [vcToPresent isKindOfClass:pickerCls]) {
    NSInteger srcType = 0;
    SEL selSrc = NSSelectorFromString(@"sourceType");
    if ([vcToPresent respondsToSelector:selSrc]) {
      srcType = ((NSInteger (*)(id, SEL))objc_msgSend)(vcToPresent, selSrc);
    }

    os_unfair_lock_lock(&gCtrlLock);
    NSString *queuedPick = gPickedImagePath;
    gPickedImagePath = nil;
    NSString *camMode = gCameraMode;
    NSString *camPath = gCameraImagePath;
    if (!queuedPick && srcType != 1) {
      gPendingPicker = vcToPresent;
      gPendingPickerIsPH = NO;
    }
    os_unfair_lock_unlock(&gCtrlLock);

    if (completion) completion();

    if (queuedPick.length > 0) {
      id img = svc_load_uiimage(queuedPick);
      svc_resolve_picker_async(vcToPresent, img, img == nil);
    } else if (srcType == 1) {
      if ([camMode isEqualToString:@"off"]) {
        svc_resolve_picker_async(vcToPresent, nil, YES);
      } else {
        id img = ([camMode isEqualToString:@"image"] && camPath.length > 0)
            ? svc_load_uiimage(camPath)
            : svc_make_pattern_uiimage(320, 240);
        svc_resolve_picker_async(vcToPresent, img, img == nil);
      }
    }
    return;
  }
  if (gOrigPresentVC) gOrigPresentVC(self, _cmd, vcToPresent, animated, completion);
}

// Live AVCaptureSession / AVCaptureDevice / AVCaptureVideoDataOutput / AVCaptureVideoPreviewLayer hooks
@interface ApksimWeakBox : NSObject
@property (nonatomic, weak, nullable) id value;
@property (atomic, assign) BOOL busy;  // a frame is queued or being handled; late ones are dropped, as AVFoundation does
@end
@implementation ApksimWeakBox
@end

typedef id (*ApksimAvDefDevIMP)(id, SEL, id);
typedef id (*ApksimAvDefDevTypeIMP)(id, SEL, id, id, NSInteger);
typedef id (*ApksimAvDevInputClsIMP)(id, SEL, id, NSError * __autoreleasing *);
typedef void *(*ApksimAvDevInputInitIMP)(void *, SEL, id, NSError * __autoreleasing *);
typedef void *(*ApksimAvPrevInitIMP)(void *, SEL, id);
typedef void (*ApksimAvSetSessIMP)(id, SEL, id);

static ApksimAvDefDevIMP gOrigAvDefDev = NULL;
static ApksimAvDefDevTypeIMP gOrigAvDefDevType = NULL;
static ApksimAvDevInputClsIMP gOrigAvDevInputCls = NULL;
static ApksimAvDevInputInitIMP gOrigAvDevInputInit = NULL;
static ApksimAvPrevInitIMP gOrigAvPrevInit = NULL;
static ApksimAvSetSessIMP gOrigAvPrevSetSess = NULL;

static id svc_fake_capture_device(void) {
  static id fakeDev = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    Class cls = NSClassFromString(@"AVCaptureDevice");
    if (cls) fakeDev = [[cls alloc] init];
  });
  return fakeDev;
}

static id apksim_av_defaultDev(id self, SEL _cmd, id mediaType) {
  os_unfair_lock_lock(&gCtrlLock);
  BOOL off = [gCameraMode isEqualToString:@"off"];
  os_unfair_lock_unlock(&gCtrlLock);
  if (off && [mediaType isKindOfClass:[NSString class]] && [(NSString *)mediaType isEqualToString:@"vide"]) {
    return nil;
  }
  id dev = gOrigAvDefDev ? gOrigAvDefDev(self, _cmd, mediaType) : nil;
  if (!dev && [mediaType isKindOfClass:[NSString class]] && [(NSString *)mediaType isEqualToString:@"vide"]) {
    dev = svc_fake_capture_device();
  }
  return dev;
}

static id apksim_av_defaultDevType(id self, SEL _cmd, id devType, id mediaType, NSInteger pos) {
  os_unfair_lock_lock(&gCtrlLock);
  BOOL off = [gCameraMode isEqualToString:@"off"];
  os_unfair_lock_unlock(&gCtrlLock);
  if (off && [mediaType isKindOfClass:[NSString class]] && [(NSString *)mediaType isEqualToString:@"vide"]) {
    return nil;
  }
  id dev = gOrigAvDefDevType ? gOrigAvDefDevType(self, _cmd, devType, mediaType, pos) : nil;
  if (!dev && [mediaType isKindOfClass:[NSString class]] && [(NSString *)mediaType isEqualToString:@"vide"]) {
    dev = svc_fake_capture_device();
  }
  return dev;
}

static id apksim_av_devInputCls(id self, SEL _cmd, id device, NSError * __autoreleasing *error) {
  id fake = svc_fake_capture_device();
  if (device && device != fake && gOrigAvDevInputCls) {
    NSError *tmp = nil;
    id inp = gOrigAvDevInputCls(self, _cmd, device, &tmp);
    if (inp) {
      if (error) *error = nil;
      return inp;
    }
  }
  if (error) *error = nil;
  Class cls = NSClassFromString(@"AVCaptureDeviceInput");
  return cls ? [[cls alloc] init] : nil;
}

static void *apksim_av_devInputInit(void *rawSelf, SEL _cmd, id device, NSError * __autoreleasing *error) {
  id fake = svc_fake_capture_device();
  if (device && device != fake && gOrigAvDevInputInit) {
    NSError *tmp = nil;
    void *res = gOrigAvDevInputInit(rawSelf, _cmd, device, &tmp);
    if (res) {
      if (error) *error = nil;
      return res;
    }
    Class cls = NSClassFromString(@"AVCaptureDeviceInput");
    if (error) *error = nil;
    return cls ? (void *)CFBridgingRetain([[cls alloc] init]) : NULL;
  }
  if (error) *error = nil;
  return rawSelf;
}

static void svc_av_register_preview(id session, id previewLayer) {
  if (!session || !previewLayer) return;
  os_unfair_lock_lock(&gSvcLock);
  NSHashTable *tbl = objc_getAssociatedObject(session, kApksimAvSessPreviewsKey);
  if (!tbl) {
    tbl = [NSHashTable weakObjectsHashTable];
    objc_setAssociatedObject(session, kApksimAvSessPreviewsKey, tbl, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  [tbl addObject:previewLayer];
  os_unfair_lock_unlock(&gSvcLock);
}

static void *apksim_av_prevInit(void *rawSelf, SEL _cmd, id session) {
  void *rawRet = gOrigAvPrevInit ? gOrigAvPrevInit(rawSelf, _cmd, session) : rawSelf;
  if (rawRet && session) {
    svc_av_register_preview(session, (__bridge id)rawRet);
  }
  return rawRet;
}

static void apksim_av_prevSetSess(id self, SEL _cmd, id session) {
  if (gOrigAvPrevSetSess) gOrigAvPrevSetSess(self, _cmd, session);
  if (session) svc_av_register_preview(session, self);
}

static void apksim_av_setSampleDelegate(id self, SEL _cmd, id delegate, dispatch_queue_t queue) {
  (void)_cmd;
  ApksimWeakBox *box = [[ApksimWeakBox alloc] init];
  box.value = delegate;
  // Read on the frame timer's thread, so the getter has to retain: the _NONATOMIC policies return an unretained object.
  objc_setAssociatedObject(self, kApksimAvOutDelegateKey, box, OBJC_ASSOCIATION_RETAIN);
  objc_setAssociatedObject(self, kApksimAvOutQueueKey, queue, OBJC_ASSOCIATION_RETAIN);
}

static BOOL apksim_av_canAdd(id self, SEL _cmd, id obj) {
  (void)self;
  (void)_cmd;
  return obj != nil;
}

static void apksim_av_addInput(id self, SEL _cmd, id input) {
  (void)self;
  (void)_cmd;
  (void)input;
}

static void apksim_av_addOutput(id self, SEL _cmd, id output) {
  (void)_cmd;
  if (!output) return;
  os_unfair_lock_lock(&gSvcLock);
  NSMutableArray *outs = objc_getAssociatedObject(self, kApksimAvSessOutputsKey);
  if (!outs) {
    outs = [NSMutableArray array];
    objc_setAssociatedObject(self, kApksimAvSessOutputsKey, outs, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  if (![outs containsObject:output]) [outs addObject:output];
  os_unfair_lock_unlock(&gSvcLock);
}

static BOOL apksim_av_isRunning(id self, SEL _cmd) {
  (void)_cmd;
  NSNumber *num = objc_getAssociatedObject(self, kApksimAvSessRunningKey);
  return num.boolValue;
}

static void svc_av_emit_frame(id session, uint64_t frameIdx) {
  os_unfair_lock_lock(&gCtrlLock);
  NSString *mode = [gCameraMode copy] ?: @"pattern";
  NSString *imgPath = [gCameraImagePath copy];
  os_unfair_lock_unlock(&gCtrlLock);
  if ([mode isEqualToString:@"off"]) return;

  const int w = 320, h = 240;
  CGImageRef cgImg = svc_make_camera_cgimage(w, h, frameIdx, mode, imgPath);
  if (!cgImg) return;

  // 1. Update any attached AVCaptureVideoPreviewLayer.
  os_unfair_lock_lock(&gSvcLock);
  NSHashTable *prevTbl = objc_getAssociatedObject(session, kApksimAvSessPreviewsKey);
  NSArray *previews = prevTbl ? [prevTbl allObjects] : @[];
  NSMutableArray *outsRaw = objc_getAssociatedObject(session, kApksimAvSessOutputsKey);
  NSArray *outs = outsRaw ? [outsRaw copy] : @[];
  os_unfair_lock_unlock(&gSvcLock);

  if (previews.count > 0) {
    CGImageRef retained = (CGImageRef)CFRetain(cgImg);
    dispatch_async(dispatch_get_main_queue(), ^{
      for (CALayer *layer in previews) {
        layer.contentsGravity = @"resizeAspectFill";
        layer.contents = (__bridge id)retained;
      }
      CGImageRelease(retained);
    });
  }

  // 2. Deliver real CVPixelBuffer -> CMSampleBuffer to AVCaptureVideoDataOutput delegates.
  if (outs.count > 0) {
    CVPixelBufferRef pb = NULL;
    CVReturn cr = CVPixelBufferCreate(kCFAllocatorDefault, (size_t)w, (size_t)h,
                                      kCVPixelFormatType_32BGRA, NULL, &pb);
    if (cr == kCVReturnSuccess && pb) {
      if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
        void *base = CVPixelBufferGetBaseAddress(pb);
        size_t bpr = CVPixelBufferGetBytesPerRow(pb);
        if (base && bpr >= (size_t)w * 4u) {
          CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
          CGContextRef ctx = CGBitmapContextCreate(base, (size_t)w, (size_t)h, 8, bpr, cs,
                                                   kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
          if (ctx) {
            CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cgImg);
            CGContextRelease(ctx);
          }
          if (cs) CGColorSpaceRelease(cs);
        }
        CVPixelBufferUnlockBaseAddress(pb, 0);
      }

      CMVideoFormatDescriptionRef fmt = NULL;
      if (CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pb, &fmt) == noErr && fmt) {
        CMSampleTimingInfo timing;
        timing.duration = CMTimeMake(1, 15);
        timing.presentationTimeStamp = CMTimeMake((int64_t)frameIdx, 15);
        timing.decodeTimeStamp = kCMTimeInvalid;
        CMSampleBufferRef sbuf = NULL;
        if (CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, pb, fmt, &timing, &sbuf) == noErr && sbuf) {
          SEL selOut = NSSelectorFromString(@"captureOutput:didOutputSampleBuffer:fromConnection:");
          for (id outObj in outs) {
            ApksimWeakBox *box = objc_getAssociatedObject(outObj, kApksimAvOutDelegateKey);
            id del = box.value;
            dispatch_queue_t q = objc_getAssociatedObject(outObj, kApksimAvOutQueueKey);
            if (del && !box.busy && [del respondsToSelector:selOut]) {
              box.busy = YES;
              CFRetain(sbuf);
              dispatch_queue_t targetQ = q ?: dispatch_get_main_queue();
              dispatch_async(targetQ, ^{
                ((void (*)(id, SEL, id, CMSampleBufferRef, id))objc_msgSend)(del, selOut, outObj, sbuf, nil);
                box.busy = NO;
                CFRelease(sbuf);
              });
            }
          }
          CFRelease(sbuf);
        }
        CFRelease(fmt);
      }
      CVPixelBufferRelease(pb);
    }
  }
  CGImageRelease(cgImg);
}

static void apksim_av_startRunning(id self, SEL _cmd) {
  (void)_cmd;
  // Apps start sessions from global queues: two starts at once would leave a timer that nothing can cancel.
  @synchronized (self) {
    objc_setAssociatedObject(self, kApksimAvSessRunningKey, @YES, OBJC_ASSOCIATION_RETAIN);
    dispatch_source_t old = objc_getAssociatedObject(self, kApksimAvSessTimerKey);
    if (old) return;

    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    if (!timer) return;
    __weak id weakSess = self;
    __block uint64_t frameIdx = 0;
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, (uint64_t)(66 * NSEC_PER_MSEC), (uint64_t)(10 * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(timer, ^{
      id strongSess = weakSess;
      if (!strongSess) {
        dispatch_source_cancel(timer);
        return;
      }
      svc_av_emit_frame(strongSess, frameIdx++);
    });
    objc_setAssociatedObject(self, kApksimAvSessTimerKey, timer, OBJC_ASSOCIATION_RETAIN);
    dispatch_resume(timer);
  }
}

static void apksim_av_stopRunning(id self, SEL _cmd) {
  (void)_cmd;
  @synchronized (self) {
    objc_setAssociatedObject(self, kApksimAvSessRunningKey, @NO, OBJC_ASSOCIATION_RETAIN);
    dispatch_source_t timer = objc_getAssociatedObject(self, kApksimAvSessTimerKey);
    if (timer) {
      dispatch_source_cancel(timer);
      objc_setAssociatedObject(self, kApksimAvSessTimerKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
  }
}

static NSString *svc_av_service(id mediaType) {
  return [mediaType isEqual:@"soun"] ? @"microphone" : @"camera";  // AVMediaTypeAudio
}

static NSInteger apksim_av_authStatus(id self, SEL _cmd, id mediaType) {
  (void)self;
  (void)_cmd;
  os_unfair_lock_lock(&gCtrlLock);
  int perm = perm_policy_locked(svc_av_service(mediaType));
  os_unfair_lock_unlock(&gCtrlLock);
  return perm < 0 ? 2 : 3;  // AVAuthorizationStatusDenied(2) / Authorized(3)
}

typedef void (^ApksimAVAccessBlock)(BOOL granted);
static void apksim_av_requestAccess(id self, SEL _cmd, id mediaType, ApksimAVAccessBlock handler) {
  (void)self;
  (void)_cmd;
  if (!handler) return;
  os_unfair_lock_lock(&gCtrlLock);
  BOOL granted = (perm_policy_locked(svc_av_service(mediaType)) >= 0);
  os_unfair_lock_unlock(&gCtrlLock);
  ApksimAVAccessBlock copy = [handler copy];
  dispatch_async(dispatch_get_main_queue(), ^{
    copy(granted);
  });
}

// CoreMotion (CMMotionManager, CMPedometer) hooks
typedef struct { float x; float y; float z; } ApksimFloat3;

@protocol ApksimCMFloat3Init <NSObject>
- (instancetype)initWithAcceleration:(ApksimFloat3)accel andTimestamp:(double)timestamp;
- (instancetype)initWithRotationRate:(ApksimFloat3)rate andTimestamp:(double)timestamp;
@end

typedef void (^ApksimMotionBlock)(id _Nullable data, NSError * _Nullable error);

static id svc_make_accel_data(double x, double y, double z) {
  Class cls = NSClassFromString(@"CMAccelerometerData");
  if (!cls || ![cls instancesRespondToSelector:@selector(initWithAcceleration:andTimestamp:)]) return nil;
  ApksimFloat3 v = {(float)x, (float)y, (float)z};
  return [(id<ApksimCMFloat3Init>)[cls alloc] initWithAcceleration:v
                                                      andTimestamp:[NSProcessInfo processInfo].systemUptime];
}

static id svc_make_gyro_data(double x, double y, double z) {
  Class cls = NSClassFromString(@"CMGyroData");
  if (!cls || ![cls instancesRespondToSelector:@selector(initWithRotationRate:andTimestamp:)]) return nil;
  // CMGyroData's internal initializer takes degrees/sec and converts to rad/sec in -rotationRate.
  const double radToDeg = 180.0 / M_PI;
  ApksimFloat3 v = {(float)(x * radToDeg), (float)(y * radToDeg), (float)(z * radToDeg)};
  return [(id<ApksimCMFloat3Init>)[cls alloc] initWithRotationRate:v
                                                      andTimestamp:[NSProcessInfo processInfo].systemUptime];
}

static void svc_set_mrc_ivar_if_nil(id obj, Class cls, const char *name, id val) {
  if (!obj || !cls || !name || !val) return;
  Ivar iv = class_getInstanceVariable(cls, name);
  if (!iv) return;
  uintptr_t *slot = (uintptr_t *)((uint8_t *)(__bridge void *)obj + ivar_getOffset(iv));
  if (*slot == 0) {
    *slot = (uintptr_t)CFBridgingRetain(val);
  }
}

static id svc_make_pedometer_data(NSDate *start, NSDate *end, long long steps) {
  Class cls = NSClassFromString(@"CMPedometerData");
  if (!cls) return nil;
  id obj = [[cls alloc] init];
  if (!obj) return nil;
  svc_set_mrc_ivar_if_nil(obj, cls, "fStartDate", start ?: [NSDate dateWithTimeIntervalSinceNow:-3600]);
  svc_set_mrc_ivar_if_nil(obj, cls, "fEndDate", end ?: [NSDate date]);
  svc_set_mrc_ivar_if_nil(obj, cls, "fNumberOfSteps", @(steps));
  svc_set_mrc_ivar_if_nil(obj, cls, "fDistance", @((double)steps * 0.75));
  return obj;
}

static void svc_dispatch_motion(NSOperationQueue *queue, ApksimMotionBlock handler, id data) {
  if (!handler || !data) return;
  if (queue) {
    [queue addOperationWithBlock:^{
      handler(data, nil);
    }];
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{
      handler(data, nil);
    });
  }
}

static void svc_broadcast_accel(double x, double y, double z) {
  os_unfair_lock_lock(&gSvcLock);
  NSArray *mgrs = gMotionManagers ? [gMotionManagers allObjects] : @[];
  os_unfair_lock_unlock(&gSvcLock);
  id data = svc_make_accel_data(x, y, z);
  for (id mgr in mgrs) {
    ApksimMotionBlock h = objc_getAssociatedObject(mgr, kApksimAccelHandlerKey);
    NSOperationQueue *q = objc_getAssociatedObject(mgr, kApksimAccelQueueKey);
    if (h) svc_dispatch_motion(q, h, data);
  }
}

static void svc_broadcast_gyro(double x, double y, double z) {
  os_unfair_lock_lock(&gSvcLock);
  NSArray *mgrs = gMotionManagers ? [gMotionManagers allObjects] : @[];
  os_unfair_lock_unlock(&gSvcLock);
  id data = svc_make_gyro_data(x, y, z);
  for (id mgr in mgrs) {
    ApksimMotionBlock h = objc_getAssociatedObject(mgr, kApksimGyroHandlerKey);
    NSOperationQueue *q = objc_getAssociatedObject(mgr, kApksimGyroQueueKey);
    if (h) svc_dispatch_motion(q, h, data);
  }
}

static void svc_broadcast_steps(long long steps) {
  os_unfair_lock_lock(&gSvcLock);
  NSArray *peds = gPedometers ? [gPedometers allObjects] : @[];
  os_unfair_lock_unlock(&gSvcLock);
  id data = svc_make_pedometer_data(nil, [NSDate date], steps);
  for (id ped in peds) {
    ApksimMotionBlock h = objc_getAssociatedObject(ped, kApksimPedometerHandlerKey);
    if (h && data) {
      dispatch_async(dispatch_get_main_queue(), ^{
        h(data, nil);
      });
    }
  }
}

static BOOL apksim_cm_yes(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return YES;
}

static NSInteger apksim_cm_authAuthorized(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return 3;  // CMAuthorizationStatusAuthorized
}

static id apksim_cm_accelData(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  os_unfair_lock_lock(&gCtrlLock);
  double x = gAccelX, y = gAccelY, z = gAccelZ;
  os_unfair_lock_unlock(&gCtrlLock);
  return svc_make_accel_data(x, y, z);
}

static id apksim_cm_gyroData(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  os_unfair_lock_lock(&gCtrlLock);
  double x = gGyroX, y = gGyroY, z = gGyroZ;
  os_unfair_lock_unlock(&gCtrlLock);
  return svc_make_gyro_data(x, y, z);
}

static void apksim_cm_startAccel(id self, SEL _cmd, NSOperationQueue *queue, ApksimMotionBlock handler) {
  (void)_cmd;
  objc_setAssociatedObject(self, kApksimAccelQueueKey, queue, OBJC_ASSOCIATION_RETAIN);
  objc_setAssociatedObject(self, kApksimAccelHandlerKey, [handler copy], OBJC_ASSOCIATION_COPY);
  os_unfair_lock_lock(&gSvcLock);
  if (!gMotionManagers) gMotionManagers = [NSHashTable weakObjectsHashTable];
  [gMotionManagers addObject:self];
  os_unfair_lock_unlock(&gSvcLock);
  os_unfair_lock_lock(&gCtrlLock);
  double x = gAccelX, y = gAccelY, z = gAccelZ;
  os_unfair_lock_unlock(&gCtrlLock);
  svc_dispatch_motion(queue, handler, svc_make_accel_data(x, y, z));
}

static void apksim_cm_stopAccel(id self, SEL _cmd) {
  (void)_cmd;
  objc_setAssociatedObject(self, kApksimAccelHandlerKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void apksim_cm_startGyro(id self, SEL _cmd, NSOperationQueue *queue, ApksimMotionBlock handler) {
  (void)_cmd;
  objc_setAssociatedObject(self, kApksimGyroQueueKey, queue, OBJC_ASSOCIATION_RETAIN);
  objc_setAssociatedObject(self, kApksimGyroHandlerKey, [handler copy], OBJC_ASSOCIATION_COPY);
  os_unfair_lock_lock(&gSvcLock);
  if (!gMotionManagers) gMotionManagers = [NSHashTable weakObjectsHashTable];
  [gMotionManagers addObject:self];
  os_unfair_lock_unlock(&gSvcLock);
  os_unfair_lock_lock(&gCtrlLock);
  double x = gGyroX, y = gGyroY, z = gGyroZ;
  os_unfair_lock_unlock(&gCtrlLock);
  svc_dispatch_motion(queue, handler, svc_make_gyro_data(x, y, z));
}

static void apksim_cm_stopGyro(id self, SEL _cmd) {
  (void)_cmd;
  objc_setAssociatedObject(self, kApksimGyroHandlerKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void apksim_ped_startUpdates(id self, SEL _cmd, NSDate *start, ApksimMotionBlock handler) {
  (void)_cmd;
  ApksimMotionBlock copy = [handler copy];
  objc_setAssociatedObject(self, kApksimPedometerHandlerKey, copy, OBJC_ASSOCIATION_COPY);
  os_unfair_lock_lock(&gSvcLock);
  if (!gPedometers) gPedometers = [NSHashTable weakObjectsHashTable];
  [gPedometers addObject:self];
  os_unfair_lock_unlock(&gSvcLock);
  os_unfair_lock_lock(&gCtrlLock);
  long long steps = gSimSteps;
  os_unfair_lock_unlock(&gCtrlLock);
  id data = svc_make_pedometer_data(start, [NSDate date], steps);
  if (copy && data) {
    dispatch_async(dispatch_get_main_queue(), ^{
      copy(data, nil);
    });
  }
}

static void apksim_ped_query(id self, SEL _cmd, NSDate *start, NSDate *end, ApksimMotionBlock handler) {
  (void)self;
  (void)_cmd;
  if (!handler) return;
  ApksimMotionBlock copy = [handler copy];
  os_unfair_lock_lock(&gCtrlLock);
  long long steps = gSimSteps;
  os_unfair_lock_unlock(&gCtrlLock);
  id data = svc_make_pedometer_data(start, end, steps);
  dispatch_async(dispatch_get_main_queue(), ^{
    copy(data, nil);
  });
}

static void apksim_ped_stop(id self, SEL _cmd) {
  (void)_cmd;
  objc_setAssociatedObject(self, kApksimPedometerHandlerKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

// HealthKit (HKHealthStore) hooks
@protocol ApksimHKStatsInit <NSObject>
- (instancetype)initWithDataType:(id)dataType startDate:(NSDate *)startDate endDate:(NSDate *)endDate;
@end

typedef void (^ApksimHKAuthBlock)(BOOL success, NSError * _Nullable error);
typedef void (^ApksimHKStatsDoneBlock)(id query, id _Nullable result, NSError * _Nullable error);
typedef void (^ApksimHKSamplesDoneBlock)(id query, NSArray * _Nullable results, NSError * _Nullable error);

static id svc_hk_quantity_for_type(id objType) {
  if (!objType) return nil;
  Class unitCls = NSClassFromString(@"HKUnit");
  Class qtyCls = NSClassFromString(@"HKQuantity");
  if (!unitCls || !qtyCls) return nil;
  SEL selIdent = NSSelectorFromString(@"identifier");
  NSString *ident = [objType respondsToSelector:selIdent]
      ? ((id (*)(id, SEL))objc_msgSend)(objType, selIdent) : nil;
  if (!ident) return nil;

  os_unfair_lock_lock(&gCtrlLock);
  BOOL denied = gHealthAuth < 0;
  double steps = gHealthSteps;
  double hr = gHealthHeartRate;
  double energy = gHealthActiveEnergy;
  double dist = gHealthDistance;
  os_unfair_lock_unlock(&gCtrlLock);
  if (denied) return nil;  // HealthKit shows a type the user denied as one with no data.

  SEL selUnitStr = NSSelectorFromString(@"unitFromString:");
  SEL selQty = NSSelectorFromString(@"quantityWithUnit:doubleValue:");
  if (![unitCls respondsToSelector:selUnitStr] || ![qtyCls respondsToSelector:selQty]) return nil;

  NSString *unitStr = nil;
  double val = 0.0;
  if ([ident isEqualToString:@"HKQuantityTypeIdentifierStepCount"]) {
    unitStr = @"count";
    val = steps;
  } else if ([ident isEqualToString:@"HKQuantityTypeIdentifierHeartRate"]) {
    unitStr = @"count/min";
    val = hr;
  } else if ([ident isEqualToString:@"HKQuantityTypeIdentifierActiveEnergyBurned"]) {
    unitStr = @"kcal";
    val = energy;
  } else if ([ident isEqualToString:@"HKQuantityTypeIdentifierDistanceWalkingRunning"]) {
    unitStr = @"m";
    val = dist;
  } else {
    return nil;
  }

  id unit = ((id (*)(id, SEL, id))objc_msgSend)(unitCls, selUnitStr, unitStr);
  if (!unit) return nil;
  return ((id (*)(id, SEL, id, double))objc_msgSend)(qtyCls, selQty, unit, val);
}

static BOOL apksim_hk_isAvailable(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return YES;
}

static NSInteger apksim_hk_authStatus(id self, SEL _cmd, id objType) {
  (void)self;
  (void)_cmd;
  (void)objType;
  os_unfair_lock_lock(&gCtrlLock);
  int auth = gHealthAuth;
  os_unfair_lock_unlock(&gCtrlLock);
  return auth < 0 ? 1 : 2;  // HKAuthorizationStatusSharingDenied(1) / SharingAuthorized(2)
}

static void apksim_hk_requestAuth(id self, SEL _cmd, id typesToShare, id typesToRead, ApksimHKAuthBlock completion) {
  (void)self;
  (void)_cmd;
  (void)typesToShare;
  (void)typesToRead;
  if (!completion) return;
  os_unfair_lock_lock(&gCtrlLock);
  BOOL ok = (gHealthAuth >= 0);
  os_unfair_lock_unlock(&gCtrlLock);
  ApksimHKAuthBlock copy = [completion copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    copy(ok, nil);
  });
}

static void apksim_hk_executeQuery(id self, SEL _cmd, id query) {
  (void)self;
  (void)_cmd;
  if (!query) return;

  SEL selObjType = NSSelectorFromString(@"objectType");
  SEL selSampleType = NSSelectorFromString(@"sampleType");
  id qType = [query respondsToSelector:selObjType]
      ? ((id (*)(id, SEL))objc_msgSend)(query, selObjType) : nil;
  if (!qType && [query respondsToSelector:selSampleType]) {
    qType = ((id (*)(id, SEL))objc_msgSend)(query, selSampleType);
  }
  NSDate *now = [NSDate date];
  NSDate *start = [NSDate dateWithTimeIntervalSinceNow:-3600];
  id qty = svc_hk_quantity_for_type(qType);

  Class statsQueryCls = NSClassFromString(@"HKStatisticsQuery");
  if (statsQueryCls && [query isKindOfClass:statsQueryCls]) {
    SEL selComp = NSSelectorFromString(@"completionHandler");
    ApksimHKStatsDoneBlock comp = [query respondsToSelector:selComp]
        ? ((ApksimHKStatsDoneBlock (*)(id, SEL))objc_msgSend)(query, selComp) : nil;
    Class statsCls = NSClassFromString(@"HKStatistics");
    id stats = nil;
    if (statsCls && qType && [statsCls instancesRespondToSelector:@selector(initWithDataType:startDate:endDate:)]) {
      stats = [(id<ApksimHKStatsInit>)[statsCls alloc] initWithDataType:qType startDate:start endDate:now];
      if (stats && qty) {
        for (NSString *setter in @[
          @"setSumQuantity:",
          @"setAverageQuantity:",
          @"setMinimumQuantity:",
          @"setMaximumQuantity:",
          @"setMostRecentQuantity:",
        ]) {
          SEL selSet = NSSelectorFromString(setter);
          if ([stats respondsToSelector:selSet]) {
            ((void (*)(id, SEL, id))objc_msgSend)(stats, selSet, qty);
          }
        }
      }
    }
    if (comp) {
      ApksimHKStatsDoneBlock copy = [comp copy];
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        copy(query, stats, nil);
      });
    }
    return;
  }

  Class sampleQueryCls = NSClassFromString(@"HKSampleQuery");
  if (sampleQueryCls && [query isKindOfClass:sampleQueryCls]) {
    SEL selRes = NSSelectorFromString(@"resultHandler");
    ApksimHKSamplesDoneBlock resHandler = [query respondsToSelector:selRes]
        ? ((ApksimHKSamplesDoneBlock (*)(id, SEL))objc_msgSend)(query, selRes) : nil;
    Class qtySampleCls = NSClassFromString(@"HKQuantitySample");
    SEL selMakeSample = NSSelectorFromString(@"quantitySampleWithType:quantity:startDate:endDate:");
    id sample = (qtySampleCls && qType && qty && [qtySampleCls respondsToSelector:selMakeSample])
        ? ((id (*)(id, SEL, id, id, id, id))objc_msgSend)(qtySampleCls, selMakeSample, qType, qty, start, now)
        : nil;
    NSArray *arr = sample ? @[sample] : @[];
    if (resHandler) {
      ApksimHKSamplesDoneBlock copy = [resHandler copy];
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        copy(query, arr, nil);
      });
    }
    return;
  }
}

void apksim_shim_controls_install_service_hooks(void) {
  os_unfair_lock_lock(&gSvcLock);

  if (!gLocHooksInstalled) {
    Class clCls = NSClassFromString(@"CLLocationManager");
    if (clCls) {
      gLocHooksInstalled = YES;
      Method m;
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"setDelegate:")))) {
        gOrigLocSetDelegate = (ApksimVoidIdIMP)method_setImplementation(m, (IMP)apksim_cl_setDelegate);
      }
      if ((m = class_getClassMethod(clCls, NSSelectorFromString(@"authorizationStatus")))) {
        gOrigLocClassAuthStatus = (ApksimIntIMP)method_setImplementation(m, (IMP)apksim_cl_classAuthStatus);
      }
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"authorizationStatus")))) {
        gOrigLocInstAuthStatus = (ApksimIntIMP)method_setImplementation(m, (IMP)apksim_cl_instAuthStatus);
      }
      if ((m = class_getClassMethod(clCls, NSSelectorFromString(@"locationServicesEnabled")))) {
        gOrigLocServicesEnabled = (ApksimBoolIMP)method_setImplementation(m, (IMP)apksim_cl_servicesEnabled);
      }
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"location")))) {
        gOrigLocGetLocation = (ApksimIdIMP)method_setImplementation(m, (IMP)apksim_cl_location);
      }
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"startUpdatingLocation")))) {
        gOrigLocStartUpdating = (ApksimVoidIMP)method_setImplementation(m, (IMP)apksim_cl_startUpdating);
      }
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"stopUpdatingLocation")))) {
        gOrigLocStopUpdating = (ApksimVoidIMP)method_setImplementation(m, (IMP)apksim_cl_stopUpdating);
      }
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"requestLocation")))) {
        gOrigLocRequestLocation = (ApksimVoidIMP)method_setImplementation(m, (IMP)apksim_cl_requestLocation);
      }
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"requestWhenInUseAuthorization")))) {
        gOrigLocReqWhenInUse = (ApksimVoidIMP)method_setImplementation(m, (IMP)apksim_cl_reqWhenInUse);
      }
      if ((m = class_getInstanceMethod(clCls, NSSelectorFromString(@"requestAlwaysAuthorization")))) {
        gOrigLocReqAlways = (ApksimVoidIMP)method_setImplementation(m, (IMP)apksim_cl_reqAlways);
      }
    }
  }

  if (!gBioHooksInstalled) {
    Class laCls = NSClassFromString(@"LAContext");
    if (laCls) {
      gBioHooksInstalled = YES;
      Method m;
      if ((m = class_getInstanceMethod(laCls, NSSelectorFromString(@"canEvaluatePolicy:error:")))) {
        (void)method_setImplementation(m, (IMP)apksim_la_canEvaluate);
      }
      if ((m = class_getInstanceMethod(laCls, NSSelectorFromString(@"biometryType")))) {
        (void)method_setImplementation(m, (IMP)apksim_la_biometryType);
      }
      if ((m = class_getInstanceMethod(laCls, NSSelectorFromString(@"evaluatePolicy:localizedReason:reply:")))) {
        (void)method_setImplementation(m, (IMP)apksim_la_evaluate);
      }
      if ((m = class_getInstanceMethod(laCls, NSSelectorFromString(@"invalidate")))) {
        gOrigBioInvalidate = (ApksimVoidIMP)method_setImplementation(m, (IMP)apksim_la_invalidate);
      }
    }
  }

  if (!gBleHooksInstalled) {
    Class cbCls = NSClassFromString(@"CBCentralManager");
    if (cbCls) {
      gBleHooksInstalled = YES;
      Method m;
      if ((m = class_getInstanceMethod(cbCls, NSSelectorFromString(@"initWithDelegate:queue:options:")))) {
        gOrigCBInit = (ApksimCBInitIMP)method_setImplementation(m, (IMP)apksim_cb_init);
      }
      if ((m = class_getInstanceMethod(cbCls, NSSelectorFromString(@"state")))) {
        (void)method_setImplementation(m, (IMP)apksim_cb_state);
      }
      Class cbBase = NSClassFromString(@"CBManager");
      if (cbBase) {
        if ((m = class_getInstanceMethod(cbBase, NSSelectorFromString(@"state")))) {
          (void)method_setImplementation(m, (IMP)apksim_cb_state);
        }
        if ((m = class_getClassMethod(cbBase, NSSelectorFromString(@"authorization")))) {
          (void)method_setImplementation(m, (IMP)apksim_cb_authorization);
        }
        if ((m = class_getInstanceMethod(cbBase, NSSelectorFromString(@"authorization")))) {
          (void)method_setImplementation(m, (IMP)apksim_cb_authorization);
        }
      }
      if ((m = class_getInstanceMethod(cbCls, NSSelectorFromString(@"scanForPeripheralsWithServices:options:")))) {
        (void)method_setImplementation(m, (IMP)apksim_cb_scan);
      }
      if ((m = class_getInstanceMethod(cbCls, NSSelectorFromString(@"stopScan")))) {
        (void)method_setImplementation(m, (IMP)apksim_cb_stopScan);
      }
    }
  }

  if (!gNotifHooksInstalled) {
    Class unCls = NSClassFromString(@"UNUserNotificationCenter");
    if (unCls) {
      gNotifHooksInstalled = YES;
      Method m = class_getInstanceMethod(unCls, NSSelectorFromString(@"requestAuthorizationWithOptions:completionHandler:"));
      if (m) {
        gOrigNotifReqAuth = (ApksimNotifReqIMP)method_setImplementation(m, (IMP)apksim_un_requestAuth);
      }
    }
  }

  if (!gPushHooksInstalled) {
    Class appCls = NSClassFromString(@"UIApplication");
    if (appCls) {
      gPushHooksInstalled = YES;
      Method m = class_getInstanceMethod(appCls, NSSelectorFromString(@"registerForRemoteNotifications"));
      if (m) {
        (void)method_setImplementation(m, (IMP)apksim_app_registerForRemoteNotifications);
      }
    }
  }

  if (!gCameraHooksInstalled) {
    Class vcCls = NSClassFromString(@"UIViewController");
    if (vcCls) {
      gCameraHooksInstalled = YES;
      Method m = class_getInstanceMethod(vcCls, NSSelectorFromString(@"presentViewController:animated:completion:"));
      if (m) {
        gOrigPresentVC = (ApksimPresentVCIMP)method_setImplementation(m, (IMP)apksim_vc_presentVC);
      }
      Class pickerCls = NSClassFromString(@"UIImagePickerController");
      if (pickerCls) {
        if ((m = class_getClassMethod(pickerCls, NSSelectorFromString(@"isSourceTypeAvailable:")))) {
          (void)method_setImplementation(m, (IMP)apksim_picker_isSourceAvailable);
        }
      }
    }
  }

  if (!gAvCaptureHooksInstalled) {
    Class avDevCls = NSClassFromString(@"AVCaptureDevice");
    Class avSessCls = NSClassFromString(@"AVCaptureSession");
    if (avDevCls || avSessCls) {
      gAvCaptureHooksInstalled = YES;
      Method m;
      if (avDevCls) {
        if ((m = class_getClassMethod(avDevCls, NSSelectorFromString(@"authorizationStatusForMediaType:")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_authStatus);
        }
        if ((m = class_getClassMethod(avDevCls, NSSelectorFromString(@"requestAccessForMediaType:completionHandler:")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_requestAccess);
        }
        if ((m = class_getClassMethod(avDevCls, NSSelectorFromString(@"defaultDeviceWithMediaType:")))) {
          gOrigAvDefDev = (ApksimAvDefDevIMP)method_setImplementation(m, (IMP)apksim_av_defaultDev);
        }
        if ((m = class_getClassMethod(avDevCls, NSSelectorFromString(@"defaultDeviceWithDeviceType:mediaType:position:")))) {
          gOrigAvDefDevType = (ApksimAvDefDevTypeIMP)method_setImplementation(m, (IMP)apksim_av_defaultDevType);
        }
      }
      Class avInCls = NSClassFromString(@"AVCaptureDeviceInput");
      if (avInCls) {
        if ((m = class_getClassMethod(avInCls, NSSelectorFromString(@"deviceInputWithDevice:error:")))) {
          gOrigAvDevInputCls = (ApksimAvDevInputClsIMP)method_setImplementation(m, (IMP)apksim_av_devInputCls);
        }
        if ((m = class_getInstanceMethod(avInCls, NSSelectorFromString(@"initWithDevice:error:")))) {
          gOrigAvDevInputInit = (ApksimAvDevInputInitIMP)method_setImplementation(m, (IMP)apksim_av_devInputInit);
        }
      }
      Class avOutCls = NSClassFromString(@"AVCaptureVideoDataOutput");
      if (avOutCls) {
        if ((m = class_getInstanceMethod(avOutCls, NSSelectorFromString(@"setSampleBufferDelegate:queue:")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_setSampleDelegate);
        }
      }
      Class avPrevCls = NSClassFromString(@"AVCaptureVideoPreviewLayer");
      if (avPrevCls) {
        if ((m = class_getInstanceMethod(avPrevCls, NSSelectorFromString(@"initWithSession:")))) {
          gOrigAvPrevInit = (ApksimAvPrevInitIMP)method_setImplementation(m, (IMP)apksim_av_prevInit);
        }
        if ((m = class_getInstanceMethod(avPrevCls, NSSelectorFromString(@"setSession:")))) {
          gOrigAvPrevSetSess = (ApksimAvSetSessIMP)method_setImplementation(m, (IMP)apksim_av_prevSetSess);
        }
      }
      if (avSessCls) {
        if ((m = class_getInstanceMethod(avSessCls, NSSelectorFromString(@"canAddInput:")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_canAdd);
        }
        if ((m = class_getInstanceMethod(avSessCls, NSSelectorFromString(@"addInput:")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_addInput);
        }
        if ((m = class_getInstanceMethod(avSessCls, NSSelectorFromString(@"canAddOutput:")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_canAdd);
        }
        if ((m = class_getInstanceMethod(avSessCls, NSSelectorFromString(@"addOutput:")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_addOutput);
        }
        if ((m = class_getInstanceMethod(avSessCls, NSSelectorFromString(@"isRunning")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_isRunning);
        }
        if ((m = class_getInstanceMethod(avSessCls, NSSelectorFromString(@"startRunning")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_startRunning);
        }
        if ((m = class_getInstanceMethod(avSessCls, NSSelectorFromString(@"stopRunning")))) {
          (void)method_setImplementation(m, (IMP)apksim_av_stopRunning);
        }
      }
    }
  }

  if (!gMotionHooksInstalled) {
    Class cmCls = NSClassFromString(@"CMMotionManager");
    Class pedCls = NSClassFromString(@"CMPedometer");
    if (cmCls || pedCls) {
      gMotionHooksInstalled = YES;
      Method m;
      if (cmCls) {
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"isAccelerometerAvailable")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_yes);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"isGyroAvailable")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_yes);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"isMagnetometerAvailable")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_yes);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"isDeviceMotionAvailable")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_yes);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"accelerometerData")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_accelData);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"gyroData")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_gyroData);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"startAccelerometerUpdatesToQueue:withHandler:")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_startAccel);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"stopAccelerometerUpdates")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_stopAccel);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"startGyroUpdatesToQueue:withHandler:")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_startGyro);
        }
        if ((m = class_getInstanceMethod(cmCls, NSSelectorFromString(@"stopGyroUpdates")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_stopGyro);
        }
      }
      if (pedCls) {
        if ((m = class_getClassMethod(pedCls, NSSelectorFromString(@"isStepCountingAvailable")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_yes);
        }
        if ((m = class_getClassMethod(pedCls, NSSelectorFromString(@"authorizationStatus")))) {
          (void)method_setImplementation(m, (IMP)apksim_cm_authAuthorized);
        }
        if ((m = class_getInstanceMethod(pedCls, NSSelectorFromString(@"startPedometerUpdatesFromDate:withHandler:")))) {
          (void)method_setImplementation(m, (IMP)apksim_ped_startUpdates);
        }
        if ((m = class_getInstanceMethod(pedCls, NSSelectorFromString(@"queryPedometerDataFromDate:toDate:withHandler:")))) {
          (void)method_setImplementation(m, (IMP)apksim_ped_query);
        }
        if ((m = class_getInstanceMethod(pedCls, NSSelectorFromString(@"stopPedometerUpdates")))) {
          (void)method_setImplementation(m, (IMP)apksim_ped_stop);
        }
      }
    }
  }

  if (!gHealthHooksInstalled) {
    Class hkCls = NSClassFromString(@"HKHealthStore");
    if (hkCls) {
      gHealthHooksInstalled = YES;
      Method m;
      if ((m = class_getClassMethod(hkCls, NSSelectorFromString(@"isHealthDataAvailable")))) {
        (void)method_setImplementation(m, (IMP)apksim_hk_isAvailable);
      }
      if ((m = class_getInstanceMethod(hkCls, NSSelectorFromString(@"authorizationStatusForType:")))) {
        (void)method_setImplementation(m, (IMP)apksim_hk_authStatus);
      }
      if ((m = class_getInstanceMethod(hkCls, NSSelectorFromString(@"requestAuthorizationToShareTypes:readTypes:completion:")))) {
        (void)method_setImplementation(m, (IMP)apksim_hk_requestAuth);
      }
      if ((m = class_getInstanceMethod(hkCls, NSSelectorFromString(@"executeQuery:")))) {
        (void)method_setImplementation(m, (IMP)apksim_hk_executeQuery);
      }
    }
  }

  os_unfair_lock_unlock(&gSvcLock);
}

// Logcat stderr tee state.
static _Atomic int gLogcatEnabled = 1;
static _Atomic int gLogcatInstalled = 0;
static int gOrigStderrFd = -1;
static int gLogPipeReadFd = -1;
static pthread_t gLogThread;
static _Atomic int gLogDrained = 0;  // the tee thread has written all there was

// ---- Per-slot Keychain Interposition (avoids -34018 and macOS Keychain prompts) ----
// Ad-hoc signed UIKitForMac bundles lack Apple Team ID / keychain-access-groups
// entitlements (causing errSecMissingEntitlement / -34018 on the data-protection
// keychain) and legacy macOS Keychain calls would either prompt interactively or
// pollute the host login keychain. Route app password/key items into a per-data-slot
// 0600 plist so --fresh, export-data, and import-data isolate and persist them cleanly,
// while leaving system certificate/trust queries untouched on Security.framework.
#if defined(__APPLE__)
#define APKSIM_ERR_SEC_MISSING_ENTITLEMENT ((OSStatus)-34018)

static os_unfair_lock gKcLock = OS_UNFAIR_LOCK_INIT;

static BOOL kc_is_app_item_class(NSDictionary *dict) {
  id cls = dict[(__bridge NSString *)kSecClass];
  if (!cls) return NO;
  return [cls isEqual:(__bridge id)kSecClassGenericPassword] ||
         [cls isEqual:(__bridge id)kSecClassInternetPassword] ||
         [cls isEqual:(__bridge id)kSecClassKey];
}

static NSString *kc_store_path_locked(void) {
  os_unfair_lock_lock(&gCtrlLock);
  NSString *dataDir = gDataDir;
  os_unfair_lock_unlock(&gCtrlLock);
  if (dataDir.length == 0) {
    const char *envDir = getenv("APKSIM_IOS_DATA_DIR");
    if (envDir && *envDir) dataDir = [NSString stringWithUTF8String:envDir];
  }
  if (dataDir.length == 0) dataDir = NSHomeDirectory();
  NSString *libDir = [dataDir stringByAppendingPathComponent:@"Library"];
  [[NSFileManager defaultManager] createDirectoryAtPath:libDir
                            withIntermediateDirectories:YES
                                             attributes:@{NSFilePosixPermissions: @(0700)}
                                                  error:nil];
  return [libDir stringByAppendingPathComponent:@"apksim-keychain.plist"];
}

static NSMutableArray<NSMutableDictionary<NSString *, id> *> *kc_load_locked(NSString *path) {
  NSData *data = [NSData dataWithContentsOfFile:path];
  if (!data) return [NSMutableArray array];
  id obj = [NSPropertyListSerialization propertyListWithData:data
                                                     options:NSPropertyListMutableContainersAndLeaves
                                                      format:NULL
                                                       error:nil];
  if (![obj isKindOfClass:[NSMutableArray class]]) return [NSMutableArray array];
  return (NSMutableArray *)obj;
}

static BOOL kc_save_locked(NSString *path, NSArray *items) {
  NSData *data = [NSPropertyListSerialization dataWithPropertyList:items
                                                            format:NSPropertyListBinaryFormat_v1_0
                                                           options:0
                                                             error:nil];
  if (!data) return NO;
  // Created 0600 before the rename: -writeToFile:atomically: leaves the file at the umask's mode until a later chmod.
  NSString *tmp = [path stringByAppendingString:@".tmp"];
  int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (fd < 0) return NO;
  const uint8_t *bytes = (const uint8_t *)data.bytes;
  size_t off = 0, len = (size_t)data.length;
  while (off < len) {
    ssize_t n = write(fd, bytes + off, len - off);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) break;
    off += (size_t)n;
  }
  BOOL ok = (off == len);
  if (close(fd) != 0) ok = NO;
  if (ok && rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation) != 0) ok = NO;
  if (!ok) (void)unlink(tmp.fileSystemRepresentation);
  return ok;
}

static NSArray<NSString *> *kc_match_keys(void) {
  static NSArray<NSString *> *keys = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    keys = @[
      (__bridge NSString *)kSecClass,
      (__bridge NSString *)kSecAttrService,
      (__bridge NSString *)kSecAttrAccount,
      (__bridge NSString *)kSecAttrServer,
      (__bridge NSString *)kSecAttrProtocol,
      (__bridge NSString *)kSecAttrPort,
      (__bridge NSString *)kSecAttrPath,
      (__bridge NSString *)kSecAttrSecurityDomain,
      (__bridge NSString *)kSecAttrAuthenticationType,
      (__bridge NSString *)kSecAttrLabel,
      (__bridge NSString *)kSecAttrApplicationTag,
      (__bridge NSString *)kSecAttrApplicationLabel,
      (__bridge NSString *)kSecAttrGeneric,
      (__bridge NSString *)kSecAttrAccessGroup,
      (__bridge NSString *)kSecValuePersistentRef,
    ];
  });
  return keys;
}

// An absent attribute and an empty one ("" or 0) are the same value in the real keychain's tables.
static BOOL kc_is_blank(id v) {
  if (!v) return YES;
  if ([v isKindOfClass:[NSString class]]) return [(NSString *)v length] == 0;
  if ([v isKindOfClass:[NSData class]]) return [(NSData *)v length] == 0;
  if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v doubleValue] == 0.0;
  return NO;
}

static BOOL kc_value_equal(id a, id b) {
  if (a && b) {
    if ([a isEqual:b]) return YES;
    // SecKeyCopyAttributes may give as a number what the kSecAttrKeyType and kSecAttrKeyClass constants are as a string.
    if ([a isKindOfClass:[NSNumber class]] != [b isKindOfClass:[NSNumber class]] &&
        [[a description] isEqualToString:[b description]]) {
      return YES;
    }
  }
  return kc_is_blank(a) && kc_is_blank(b);
}

static BOOL kc_same_sync(id itemSync, id otherSync) {
  return (!kc_is_blank(itemSync)) == (!kc_is_blank(otherSync));
}

static BOOL kc_item_matches(NSDictionary *item, NSDictionary *query) {
  for (NSString *k in kc_match_keys()) {
    id qv = query[k];
    if (!qv) continue;
    if (!kc_value_equal(item[k], qv)) return NO;
  }
  // Key type and class only rule an item out when the stored item has them: raw kSecValueData adds may not.
  for (NSString *k in @[(__bridge NSString *)kSecAttrKeyType, (__bridge NSString *)kSecAttrKeyClass]) {
    id qv = query[k], iv = item[k];
    if (qv && iv && !kc_value_equal(iv, qv)) return NO;
  }
  // A query without kSecAttrSynchronizable means the items that are not synchronizable.
  id qSync = query[(__bridge NSString *)kSecAttrSynchronizable];
  if (query[(__bridge NSString *)kSecValuePersistentRef] ||
      [qSync isEqual:(__bridge id)kSecAttrSynchronizableAny]) {
    return YES;
  }
  return kc_same_sync(item[(__bridge NSString *)kSecAttrSynchronizable], qSync);
}

// Whether two records have the same primary key, the condition for errSecDuplicateItem.
static BOOL kc_same_identity(NSDictionary *existing, NSDictionary *rec) {
  NSArray<NSString *> *keys = nil;
  if ([rec[(__bridge NSString *)kSecClass] isEqual:(__bridge id)kSecClassKey]) {
    keys = @[
      (__bridge NSString *)kSecClass,
      (__bridge NSString *)kSecAttrApplicationTag,
      (__bridge NSString *)kSecAttrApplicationLabel,
      (__bridge NSString *)kSecAttrKeyClass,
      (__bridge NSString *)kSecAttrKeyType,
    ];
  } else {
    keys = @[
      (__bridge NSString *)kSecClass,
      (__bridge NSString *)kSecAttrService,
      (__bridge NSString *)kSecAttrAccount,
      (__bridge NSString *)kSecAttrServer,
      (__bridge NSString *)kSecAttrProtocol,
      (__bridge NSString *)kSecAttrPort,
      (__bridge NSString *)kSecAttrPath,
      (__bridge NSString *)kSecAttrSecurityDomain,
      (__bridge NSString *)kSecAttrAuthenticationType,
    ];
  }
  for (NSString *k in keys) {
    if (!kc_value_equal(existing[k], rec[k])) return NO;
  }
  id group = rec[(__bridge NSString *)kSecAttrAccessGroup];
  if (group && !kc_value_equal(existing[(__bridge NSString *)kSecAttrAccessGroup], group)) return NO;
  return kc_same_sync(existing[(__bridge NSString *)kSecAttrSynchronizable],
                      rec[(__bridge NSString *)kSecAttrSynchronizable]);
}

static NSMutableDictionary<NSString *, id> *kc_sanitize_record(NSDictionary *src) {
  NSMutableDictionary<NSString *, id> *rec = [NSMutableDictionary dictionary];
  for (id k in src) {
    if (![k isKindOfClass:[NSString class]]) continue;
    id v = src[k];
    if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSData class]] ||
        [v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSDate class]]) {
      rec[(NSString *)k] = v;
    }
  }
  return rec;
}

// Stores a SecKeyRef as its external representation. NO for a ref a plist cannot hold: a certificate,
// an identity, or a key whose bytes cannot be read.
static BOOL kc_store_value_ref(NSMutableDictionary<NSString *, id> *rec, id ref) {
  if (CFGetTypeID((__bridge CFTypeRef)ref) != SecKeyGetTypeID()) return NO;
  NSData *bytes = CFBridgingRelease(SecKeyCopyExternalRepresentation((__bridge SecKeyRef)ref, NULL));
  if (!bytes) return NO;
  rec[(__bridge NSString *)kSecClass] = (__bridge NSString *)kSecClassKey;
  rec[(__bridge NSString *)kSecValueData] = bytes;
  NSDictionary *keyAttrs = CFBridgingRelease(SecKeyCopyAttributes((__bridge SecKeyRef)ref));
  NSDictionary *plain = kc_sanitize_record(keyAttrs ?: @{});
  for (NSString *k in @[
    (__bridge NSString *)kSecAttrKeyType,
    (__bridge NSString *)kSecAttrKeyClass,
    (__bridge NSString *)kSecAttrKeySizeInBits,
    (__bridge NSString *)kSecAttrApplicationLabel,
  ]) {
    if (!rec[k] && plain[k]) rec[k] = plain[k];
  }
  return YES;
}

static id kc_key_ref(NSDictionary *item) {
  NSData *bytes = item[(__bridge NSString *)kSecValueData];
  if (!bytes || ![item[(__bridge NSString *)kSecClass] isEqual:(__bridge id)kSecClassKey]) return nil;
  NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
  for (NSString *k in @[
    (__bridge NSString *)kSecAttrKeyType,
    (__bridge NSString *)kSecAttrKeyClass,
    (__bridge NSString *)kSecAttrKeySizeInBits,
  ]) {
    if (item[k]) attrs[k] = item[k];
  }
  return CFBridgingRelease(SecKeyCreateWithData((__bridge CFDataRef)bytes, (__bridge CFDictionaryRef)attrs, NULL));
}

// nil when the query asks for nothing the item has, as the real calls leave *result alone without a kSecReturn* key.
static id kc_format_match(NSDictionary *item, NSDictionary *query) {
  NSString *kData = (__bridge NSString *)kSecValueData;
  NSString *kPref = (__bridge NSString *)kSecValuePersistentRef;
  BOOL retData = [query[(__bridge NSString *)kSecReturnData] boolValue];
  BOOL retAttrs = [query[(__bridge NSString *)kSecReturnAttributes] boolValue];
  BOOL retPref = [query[(__bridge NSString *)kSecReturnPersistentRef] boolValue];
  id ref = [query[(__bridge NSString *)kSecReturnRef] boolValue] ? kc_key_ref(item) : nil;
  if (!retAttrs) {
    int kinds = (retData ? 1 : 0) + (retPref ? 1 : 0) + (ref ? 1 : 0);
    if (kinds == 0) return nil;
    if (kinds == 1) return ref ?: (retPref ? item[kPref] : (item[kData] ?: [NSData data]));
  }
  NSMutableDictionary *d = retAttrs ? [item mutableCopy] : [NSMutableDictionary dictionary];
  [d removeObjectForKey:kData];
  [d removeObjectForKey:kPref];
  if (retData && item[kData]) d[kData] = item[kData];
  if (retPref && item[kPref]) d[kPref] = item[kPref];
  if (ref) d[(__bridge NSString *)kSecValueRef] = ref;
  return d;
}

static NSData *kc_new_persistent_ref(void) {
  return [[NSUUID UUID].UUIDString dataUsingEncoding:NSUTF8StringEncoding];
}

static OSStatus kc_local_add(NSDictionary *attrs, CFTypeRef *result) {
  NSMutableDictionary<NSString *, id> *rec = kc_sanitize_record(attrs);
  id ref = attrs[(__bridge NSString *)kSecValueRef];
  if (ref && !kc_store_value_ref(rec, ref)) return APKSIM_ERR_SEC_MISSING_ENTITLEMENT;
  rec[(__bridge NSString *)kSecValuePersistentRef] = kc_new_persistent_ref();

  os_unfair_lock_lock(&gKcLock);
  NSString *path = kc_store_path_locked();
  NSMutableArray<NSMutableDictionary<NSString *, id> *> *items = kc_load_locked(path);
  for (NSDictionary *existing in items) {
    if (kc_same_identity(existing, rec)) {
      os_unfair_lock_unlock(&gKcLock);
      return errSecDuplicateItem;
    }
  }
  [items addObject:rec];
  BOOL saved = kc_save_locked(path, items);
  os_unfair_lock_unlock(&gKcLock);
  if (!saved) return errSecIO;
  if (result) {
    id out = kc_format_match(rec, attrs);
    *result = out ? CFBridgingRetain(out) : NULL;
  }
  return errSecSuccess;
}

static OSStatus kc_local_copy_matching(NSDictionary *q, CFTypeRef *result) {
  id limit = q[(__bridge NSString *)kSecMatchLimit];
  NSUInteger max = 1;
  if ([limit isEqual:(__bridge id)kSecMatchLimitAll]) {
    max = NSUIntegerMax;
  } else if ([limit isKindOfClass:[NSNumber class]] && [limit integerValue] > 1) {
    max = [limit unsignedIntegerValue];
  }
  BOOL wantPref = [q[(__bridge NSString *)kSecReturnPersistentRef] boolValue];

  os_unfair_lock_lock(&gKcLock);
  NSString *path = kc_store_path_locked();
  NSMutableArray<NSMutableDictionary<NSString *, id> *> *items = kc_load_locked(path);
  NSMutableArray<NSDictionary *> *matches = [NSMutableArray array];
  BOOL addedPref = NO;
  for (NSMutableDictionary<NSString *, id> *item in items) {
    if (!kc_item_matches(item, q)) continue;
    if (wantPref && !item[(__bridge NSString *)kSecValuePersistentRef]) {
      item[(__bridge NSString *)kSecValuePersistentRef] = kc_new_persistent_ref();
      addedPref = YES;
    }
    [matches addObject:item];
    if (matches.count >= max) break;
  }
  if (addedPref) (void)kc_save_locked(path, items);
  os_unfair_lock_unlock(&gKcLock);

  if (matches.count == 0) return errSecItemNotFound;
  if (result) {
    NSMutableArray *found = [NSMutableArray array];
    for (NSDictionary *item in matches) {
      id one = kc_format_match(item, q);
      if (one) [found addObject:one];
    }
    id out = (max > 1 && found.count > 0) ? found : found.firstObject;
    *result = out ? CFBridgingRetain(out) : NULL;
  }
  return errSecSuccess;
}

static OSStatus kc_local_update(NSDictionary *q, NSDictionary *updRaw) {
  NSMutableDictionary<NSString *, id> *upd = kc_sanitize_record(updRaw);
  [upd removeObjectForKey:(__bridge NSString *)kSecValuePersistentRef];
  os_unfair_lock_lock(&gKcLock);
  NSString *path = kc_store_path_locked();
  NSMutableArray<NSMutableDictionary<NSString *, id> *> *items = kc_load_locked(path);
  BOOL matched = NO;
  for (NSMutableDictionary *item in items) {
    if (kc_item_matches(item, q)) {
      [item addEntriesFromDictionary:upd];
      matched = YES;
    }
  }
  BOOL saved = !matched || kc_save_locked(path, items);
  os_unfair_lock_unlock(&gKcLock);
  if (!matched) return errSecItemNotFound;
  return saved ? errSecSuccess : errSecIO;
}

static OSStatus kc_local_delete(NSDictionary *q) {
  os_unfair_lock_lock(&gKcLock);
  NSString *path = kc_store_path_locked();
  NSMutableArray<NSMutableDictionary<NSString *, id> *> *items = kc_load_locked(path);
  NSUInteger before = items.count;
  NSMutableArray<NSMutableDictionary<NSString *, id> *> *kept = [NSMutableArray arrayWithCapacity:items.count];
  for (NSMutableDictionary<NSString *, id> *item in items) {
    if (!kc_item_matches(item, q)) {
      [kept addObject:item];
    }
  }
  BOOL matched = kept.count < before;
  BOOL saved = !matched || kc_save_locked(path, kept);
  os_unfair_lock_unlock(&gKcLock);
  if (!matched) return errSecItemNotFound;
  return saved ? errSecSuccess : errSecIO;
}

// The query to run against the local records, or nil when it cannot be about one of them. A query with neither a class
// nor a ref would match every record, so it is left to Security.framework, which refuses it.
static NSDictionary *kc_local_query(NSDictionary *q) {
  id ref = q[(__bridge NSString *)kSecValueRef];
  if (!ref) {
    return (q[(__bridge NSString *)kSecClass] || q[(__bridge NSString *)kSecValuePersistentRef]) ? q : nil;
  }
  NSMutableDictionary<NSString *, id> *byKey = [q mutableCopy];
  if (!kc_store_value_ref(byKey, ref) || !byKey[(__bridge NSString *)kSecAttrApplicationLabel]) return nil;
  return byKey;
}

__attribute__((used))
static OSStatus apksim_SecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
  if (!attributes) return errSecParam;
  @autoreleasepool {
    NSDictionary *attrs = (__bridge NSDictionary *)attributes;
    if (kc_is_app_item_class(attrs)) {
      return kc_local_add(attrs, result);
    }
    OSStatus st = SecItemAdd(attributes, result);
    if (st == APKSIM_ERR_SEC_MISSING_ENTITLEMENT &&
        (attrs[(__bridge NSString *)kSecClass] || attrs[(__bridge NSString *)kSecValueRef])) {
      return kc_local_add(attrs, result);
    }
    return st;
  }
}

__attribute__((used))
static OSStatus apksim_SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result) {
  if (!query) return errSecParam;
  @autoreleasepool {
    NSDictionary *q = (__bridge NSDictionary *)query;
    NSDictionary *local = kc_local_query(q);
    OSStatus localSt = local ? kc_local_copy_matching(local, result) : errSecItemNotFound;
    if (kc_is_app_item_class(q)) return localSt;
    if (localSt == errSecSuccess) return errSecSuccess;
    OSStatus st = SecItemCopyMatching(query, result);
    if (st == APKSIM_ERR_SEC_MISSING_ENTITLEMENT) return errSecItemNotFound;
    return st;
  }
}

__attribute__((used))
static OSStatus apksim_SecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) {
  if (!query || !attributesToUpdate) return errSecParam;
  @autoreleasepool {
    NSDictionary *q = (__bridge NSDictionary *)query;
    NSDictionary *upd = (__bridge NSDictionary *)attributesToUpdate;
    NSDictionary *local = kc_local_query(q);
    OSStatus localSt = local ? kc_local_update(local, upd) : errSecItemNotFound;
    if (kc_is_app_item_class(q)) return localSt;
    if (localSt == errSecSuccess) return errSecSuccess;
    OSStatus st = SecItemUpdate(query, attributesToUpdate);
    if (st == APKSIM_ERR_SEC_MISSING_ENTITLEMENT) return errSecItemNotFound;
    return st;
  }
}

__attribute__((used))
static OSStatus apksim_SecItemDelete(CFDictionaryRef query) {
  if (!query) return errSecParam;
  @autoreleasepool {
    NSDictionary *q = (__bridge NSDictionary *)query;
    NSDictionary *local = kc_local_query(q);
    OSStatus localSt = local ? kc_local_delete(local) : errSecItemNotFound;
    if (kc_is_app_item_class(q)) return localSt;
    if (localSt == errSecSuccess) return errSecSuccess;
    OSStatus st = SecItemDelete(query);
    if (st == APKSIM_ERR_SEC_MISSING_ENTITLEMENT) return errSecItemNotFound;
    return st;
  }
}

#if defined(__MACH__)
#define APKSIM_DYLD_INTERPOSE(_replacement, _replacee) \
  __attribute__((used)) static struct { const void *replacement; const void *replacee; } \
  _apksim_interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = { \
    (const void *)(unsigned long)&_replacement, (const void *)(unsigned long)&_replacee \
  };

APKSIM_DYLD_INTERPOSE(apksim_SecItemAdd, SecItemAdd)
APKSIM_DYLD_INTERPOSE(apksim_SecItemCopyMatching, SecItemCopyMatching)
APKSIM_DYLD_INTERPOSE(apksim_SecItemUpdate, SecItemUpdate)
APKSIM_DYLD_INTERPOSE(apksim_SecItemDelete, SecItemDelete)
#endif
#endif

static void run_ctrl_main_sync(dispatch_block_t block) {
  if ([NSThread isMainThread]) {
    block();
  } else {
    dispatch_sync(dispatch_get_main_queue(), block);
  }
}

static void write_all_fd(int fd, const char *buf, size_t len) {
  size_t off = 0;
  while (off < len) {
    ssize_t n = write(fd, buf + off, len - off);
    if (n > 0) {
      off += (size_t)n;
    } else if (n < 0 && errno == EINTR) {
      continue;
    } else {
      break;
    }
  }
}

static void *logcat_tee_thread(void *arg) {
  (void)arg;
  char readBuf[4096];
  char lineBuf[8192];
  size_t lineLen = 0;

  for (;;) {
    ssize_t n = read(gLogPipeReadFd, readBuf, sizeof(readBuf));
    if (n < 0) {
      if (errno == EINTR) continue;
      break;
    }
    if (n == 0) break;

    for (ssize_t i = 0; i < n; i++) {
      char c = readBuf[i];
      if (lineLen + 1 < sizeof(lineBuf)) {
        lineBuf[lineLen++] = c;
      }
      if (c == '\n' || lineLen + 1 >= sizeof(lineBuf)) {
        BOOL isLifecycle = (lineLen >= 8 && memcmp(lineBuf, "[apksim]", 8) == 0);
        if (isLifecycle || atomic_load(&gLogcatEnabled)) {
          write_all_fd(gOrigStderrFd, lineBuf, lineLen);
        }
        lineLen = 0;
      }
    }
  }
  if (lineLen > 0) {
    BOOL isLifecycle = (lineLen >= 8 && memcmp(lineBuf, "[apksim]", 8) == 0);
    if (isLifecycle || atomic_load(&gLogcatEnabled)) {
      write_all_fd(gOrigStderrFd, lineBuf, lineLen);
    }
  }
  atomic_store(&gLogDrained, 1);
  return NULL;
}

// Gives stderr back, which closes the pipe, and waits a little for the tee thread to write what is still in it. A
// signal handler calls it: only async-signal-safe functions.
static void drain_logcat(void) {
  if (gOrigStderrFd < 0) return;
  (void)dup2(gOrigStderrFd, STDERR_FILENO);
  for (int i = 0; i < 100 && !atomic_load(&gLogDrained); i++) (void)poll(NULL, 0, 2);
}

// An uncaught exception and a Swift fatalError print why and then abort or trap: the reason is in the pipe when the
// process dies, and so is the thread that would write it.
static void on_abort_signal(int sig) {
  drain_logcat();
  (void)signal(sig, SIG_DFL);
  (void)raise(sig);
}

// Not for SIGSEGV and SIGBUS, which print nothing first: a stack overflow leaves a handler no stack to run on.
static void install_abort_handlers(void) {
  const int signals[] = {SIGABRT, SIGTRAP, SIGILL};
  for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++) {
    struct sigaction act;
    if (sigaction(signals[i], NULL, &act) == 0 && act.sa_handler == SIG_DFL) (void)signal(signals[i], on_abort_signal);
  }
}

void apksim_shim_controls_install_logcat(void) {
  int expected = 0;
  if (!atomic_compare_exchange_strong(&gLogcatInstalled, &expected, 1)) {
    return;
  }
  int origFd = dup(STDERR_FILENO);
  if (origFd < 0) {
    atomic_store(&gLogcatInstalled, 0);
    return;
  }
  (void)fcntl(origFd, F_SETFD, FD_CLOEXEC);

  int pfd[2] = {-1, -1};
  if (pipe(pfd) != 0) {
    close(origFd);
    atomic_store(&gLogcatInstalled, 0);
    return;
  }
  (void)fcntl(pfd[0], F_SETFD, FD_CLOEXEC);
  (void)fcntl(pfd[1], F_SETFD, FD_CLOEXEC);

  gOrigStderrFd = origFd;
  gLogPipeReadFd = pfd[0];
  if (dup2(pfd[1], STDERR_FILENO) < 0) {
    close(pfd[0]);
    close(pfd[1]);
    close(origFd);
    gOrigStderrFd = -1;
    gLogPipeReadFd = -1;
    atomic_store(&gLogcatInstalled, 0);
    return;
  }
  close(pfd[1]);
  setvbuf(stderr, NULL, _IOLBF, 0);

  if (pthread_create(&gLogThread, NULL, logcat_tee_thread, NULL) == 0) {
    pthread_detach(gLogThread);
    install_abort_handlers();
  }
}

@implementation ApksimShimConfig
@end

@protocol ApksimMacSceneGeometryPrefs <NSObject>
- (instancetype)initWithSystemFrame:(CGRect)systemFrame;
@end

@protocol ApksimWindowSceneGeomUpdate <NSObject>
- (void)requestGeometryUpdateWithPreferences:(id)geometryPreferences
                                errorHandler:(void (^)(NSError *error))errorHandler;
@end

// In the app's own defaults, so in its data slot: marks a locale that came from --locale.
static NSString *const kLaunchLocaleKey = @"apksim.launchLocale";

// AppleLanguages chooses the translations, AppleLocale the region: how dates and numbers are written.
static void write_locale(NSString *tag) {
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  [defaults setObject:@[tag] forKey:@"AppleLanguages"];
  [defaults setObject:[tag stringByReplacingOccurrencesOfString:@"-" withString:@"_"] forKey:@"AppleLocale"];
}

void apksim_shim_controls_apply_launch_locale(NSString *tag) {
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  if (tag.length > 0) {
    write_locale(tag);
    [defaults setBool:YES forKey:kLaunchLocaleKey];
  } else if ([defaults boolForKey:kLaunchLocaleKey]) {
    for (NSString *key in @[@"AppleLanguages", @"AppleLocale", kLaunchLocaleKey]) [defaults removeObjectForKey:key];
  }
  [defaults synchronize];
}

void apksim_shim_controls_shutdown(void) {
  fflush(stderr);
  drain_logcat();
}

void apksim_shim_controls_copy_quit_reason(char *buf, size_t cap) {
  if (!buf || cap == 0) return;
  os_unfair_lock_lock(&gCtrlLock);
  snprintf(buf, cap, "%s", gQuitReason[0] ? gQuitReason : "quit command");
  os_unfair_lock_unlock(&gCtrlLock);
}

static void (*gOrigCALayerSetPosition)(id, SEL, CGPoint) = NULL;
static void (*gOrigCALayerSetBounds)(id, SEL, CGRect) = NULL;

static void apksim_calayer_setPosition(id selfObj, SEL _cmd, CGPoint pos) {
  if (!isfinite(pos.x)) pos.x = 0.0;
  if (!isfinite(pos.y)) pos.y = 0.0;
  if (gOrigCALayerSetPosition) gOrigCALayerSetPosition(selfObj, _cmd, pos);
}

static void apksim_calayer_setBounds(id selfObj, SEL _cmd, CGRect b) {
  if (!isfinite(b.origin.x)) b.origin.x = 0.0;
  if (!isfinite(b.origin.y)) b.origin.y = 0.0;
  if (!isfinite(b.size.width)) b.size.width = 0.0;
  if (!isfinite(b.size.height)) b.size.height = 0.0;
  if (gOrigCALayerSetBounds) gOrigCALayerSetBounds(selfObj, _cmd, b);
}

static void install_calayer_nan_guard(void) {
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    Class layerCls = NSClassFromString(@"CALayer");
    if (!layerCls) return;
    Method mPos = class_getInstanceMethod(layerCls, NSSelectorFromString(@"setPosition:"));
    if (mPos) {
      gOrigCALayerSetPosition = (void (*)(id, SEL, CGPoint))method_getImplementation(mPos);
      method_setImplementation(mPos, (IMP)apksim_calayer_setPosition);
    }
    Method mBnd = class_getInstanceMethod(layerCls, NSSelectorFromString(@"setBounds:"));
    if (mBnd) {
      gOrigCALayerSetBounds = (void (*)(id, SEL, CGRect))method_getImplementation(mBnd);
      method_setImplementation(mBnd, (IMP)apksim_calayer_setBounds);
    }
  });
}

void apksim_shim_controls_init(ApksimShimConfig *cfg) {
  install_calayer_nan_guard();
  if (!cfg) return;
  os_unfair_lock_lock(&gCtrlLock);
  gDataDir = [cfg.dataDir copy];
  gBundleId = [cfg.bundleId copy];
  gAppPath = [cfg.appPath copy];
  gDeviceName = [cfg.deviceName copy];
  gInitialAppearance = [cfg.appearance copy];
  gWindowMode = [cfg.windowMode copy];
  gHeadless = cfg.headless;

  if (cfg.location.length > 0) {
    NSArray<NSString *> *parts = [cfg.location componentsSeparatedByString:@","];
    if (parts.count < 2) {
      parts = [cfg.location componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }
    if (parts.count >= 2) {
      gSimLat = [parts[0] doubleValue];
      gSimLng = [parts[1] doubleValue];
      gHasSimLocation = YES;
    }
  }

  if (cfg.permissions.length > 0) {
    NSString *p = cfg.permissions.lowercaseString;
    if ([p isEqualToString:@"grant"] || [p isEqualToString:@"allow"] || [p isEqualToString:@"all"]) {
      gPermPolicy = 1;
    } else if ([p isEqualToString:@"deny"] || [p isEqualToString:@"revoke"]) {
      gPermPolicy = -1;
    } else {
      gPermPolicy = 0;
    }
  }

  if (cfg.biometrics.length > 0) {
    NSString *b = cfg.biometrics.lowercaseString;
    if ([b isEqualToString:@"unenrolled"] || [b isEqualToString:@"unenroll"] || [b isEqualToString:@"none"]) {
      gBiometricsEnrolled = NO;
      gBiometricsAutoMatch = NO;
    } else if ([b isEqualToString:@"auto"] || [b isEqualToString:@"match"]) {
      gBiometricsEnrolled = YES;
      gBiometricsAutoMatch = YES;
    } else if ([b isEqualToString:@"enrolled"] || [b isEqualToString:@"enroll"]) {
      gBiometricsEnrolled = YES;
      gBiometricsAutoMatch = NO;
    }
  }
  os_unfair_lock_unlock(&gCtrlLock);
}

// Runtime AppKit bridge (no AppKit headers needed under Mac Catalyst) to control
// headless/background/front window behavior cleanly without popping over the user's screen.
static void apply_mac_window_policy_on_main(NSString *mode) {
  Class nsAppCls = NSClassFromString(@"NSApplication");
  if (!nsAppCls) return;
  SEL selShared = NSSelectorFromString(@"sharedApplication");
  if (![nsAppCls respondsToSelector:selShared]) return;
  id nsApp = ((id (*)(id, SEL))objc_msgSend)(nsAppCls, selShared);
  if (!nsApp) return;

  SEL selSetPolicy = NSSelectorFromString(@"setActivationPolicy:");
  SEL selWindows = NSSelectorFromString(@"windows");
  SEL selOrderOut = NSSelectorFromString(@"orderOut:");
  SEL selOrderBack = NSSelectorFromString(@"orderBack:");
  SEL selMakeKeyFront = NSSelectorFromString(@"makeKeyAndOrderFront:");
  SEL selMiniaturize = NSSelectorFromString(@"miniaturize:");
  SEL selActivate = NSSelectorFromString(@"activateIgnoringOtherApps:");
  SEL selSetAlpha = NSSelectorFromString(@"setAlphaValue:");
  SEL selSetIgnoresMouse = NSSelectorFromString(@"setIgnoresMouseEvents:");
  SEL selSetBehavior = NSSelectorFromString(@"setCollectionBehavior:");

  NSArray *nsWindows = [nsApp respondsToSelector:selWindows]
      ? ((id (*)(id, SEL))objc_msgSend)(nsApp, selWindows)
      : nil;

  if ([mode isEqualToString:@"headless"] || [mode isEqualToString:@"hidden"]) {
    // NSApplicationActivationPolicyAccessory (1) keeps UIKit scenes running without a Dock icon or focus steal.
    // Keep the NSWindow ordered-in at alpha=0 + ignoresMouseEvents=YES behind all windows rather than
    // calling orderOut:, because orderOut: pauses CoreAnimation CADisplayLink (freezing Compose/Metal redraws).
    if ([nsApp respondsToSelector:selSetPolicy]) {
      ((BOOL (*)(id, SEL, NSInteger))objc_msgSend)(nsApp, selSetPolicy, 1);
    }
    for (id w in nsWindows) {
      if ([w respondsToSelector:selSetAlpha]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(w, selSetAlpha, 0.0);
      }
      if ([w respondsToSelector:selSetIgnoresMouse]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(w, selSetIgnoresMouse, YES);
      }
      if ([w respondsToSelector:selSetBehavior]) {
        // NSWindowCollectionBehaviorTransient (1<<3) | NSWindowCollectionBehaviorIgnoresCycle (1<<6)
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(w, selSetBehavior, (1u << 3) | (1u << 6));
      }
      if ([w respondsToSelector:selOrderBack]) {
        ((void (*)(id, SEL, id))objc_msgSend)(w, selOrderBack, nil);
      }
    }
  } else if ([mode isEqualToString:@"hide"]) {
    if ([nsApp respondsToSelector:selSetPolicy]) {
      ((BOOL (*)(id, SEL, NSInteger))objc_msgSend)(nsApp, selSetPolicy, 1);
    }
    for (id w in nsWindows) {
      if ([w respondsToSelector:selOrderOut]) {
        ((void (*)(id, SEL, id))objc_msgSend)(w, selOrderOut, nil);
      }
    }
  } else if ([mode isEqualToString:@"background"]) {
    if ([nsApp respondsToSelector:selSetPolicy]) {
      ((BOOL (*)(id, SEL, NSInteger))objc_msgSend)(nsApp, selSetPolicy, 1);
    }
    for (id w in nsWindows) {
      if ([w respondsToSelector:selSetAlpha]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(w, selSetAlpha, 1.0);
      }
      if ([w respondsToSelector:selSetIgnoresMouse]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(w, selSetIgnoresMouse, NO);
      }
      if ([w respondsToSelector:selOrderBack]) {
        ((void (*)(id, SEL, id))objc_msgSend)(w, selOrderBack, nil);
      }
    }
  } else if ([mode isEqualToString:@"minimize"]) {
    for (id w in nsWindows) {
      if ([w respondsToSelector:selMiniaturize]) {
        ((void (*)(id, SEL, id))objc_msgSend)(w, selMiniaturize, nil);
      }
    }
  } else if ([mode isEqualToString:@"front"] || [mode isEqualToString:@"show"]) {
    // NSApplicationActivationPolicyRegular (0)
    if ([nsApp respondsToSelector:selSetPolicy]) {
      ((BOOL (*)(id, SEL, NSInteger))objc_msgSend)(nsApp, selSetPolicy, 0);
    }
    for (id w in nsWindows) {
      if ([w respondsToSelector:selSetAlpha]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(w, selSetAlpha, 1.0);
      }
      if ([w respondsToSelector:selSetIgnoresMouse]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(w, selSetIgnoresMouse, NO);
      }
      if ([w respondsToSelector:selMakeKeyFront]) {
        ((void (*)(id, SEL, id))objc_msgSend)(w, selMakeKeyFront, nil);
      }
    }
    if ([mode isEqualToString:@"front"] && [nsApp respondsToSelector:selActivate]) {
      ((void (*)(id, SEL, BOOL))objc_msgSend)(nsApp, selActivate, YES);
    }
  }
}

// Parses a device preset name or "WxH" / "WxH@scale" into UIKit points (width, height).
static BOOL parse_device_size_pts(NSString *spec, CGSize *sizeOut) {
  if (spec.length == 0) return NO;
  NSString *s = [[spec stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];

  // Check "WxH" or "WxH@density"
  NSRange xRange = [s rangeOfString:@"x"];
  if (xRange.location != NSNotFound) {
    NSString *wPart = [s substringToIndex:xRange.location];
    NSString *rest = [s substringFromIndex:xRange.location + 1];
    double scale = 1.0;
    NSRange atRange = [rest rangeOfString:@"@"];
    if (atRange.location != NSNotFound) {
      scale = [[rest substringFromIndex:atRange.location + 1] doubleValue];
      if (scale <= 0.0) scale = 1.0;
      rest = [rest substringToIndex:atRange.location];
    }
    double w = [wPart doubleValue];
    double h = [rest doubleValue];
    if (w >= 160 && h >= 160 && w <= 4096 && h <= 4096) {
      // If caller passed pixel size with @scale (e.g. 1179x2556@3), convert to points.
      if (atRange.location != NSNotFound && scale > 1.0) {
        w /= scale;
        h /= scale;
      }
      if (sizeOut) *sizeOut = CGSizeMake((CGFloat)w, (CGFloat)h);
      return YES;
    }
  }

  if ([s containsString:@"ipad pro 13"] || [s containsString:@"ipad-pro-13"]) {
    *sizeOut = CGSizeMake(1032, 1376);
    return YES;
  }
  if ([s containsString:@"ipad pro"] || [s containsString:@"ipad-pro"]) {
    *sizeOut = CGSizeMake(834, 1194);
    return YES;
  }
  if ([s containsString:@"ipad mini"] || [s containsString:@"ipad-mini"]) {
    *sizeOut = CGSizeMake(744, 1133);
    return YES;
  }
  if ([s containsString:@"ipad"] || [s isEqualToString:@"tablet"]) {
    *sizeOut = CGSizeMake(820, 1180);
    return YES;
  }
  if ([s containsString:@"se"]) {
    *sizeOut = CGSizeMake(375, 667);
    return YES;
  }
  if ([s containsString:@"max"] || [s containsString:@"plus"]) {
    *sizeOut = CGSizeMake(430, 932);
    return YES;
  }
  if ([s containsString:@"iphone"] || [s isEqualToString:@"phone"]) {
    *sizeOut = CGSizeMake(393, 852);
    return YES;
  }
  if ([s isEqualToString:@"desktop"]) {
    *sizeOut = CGSizeMake(1280, 800);
    return YES;
  }
  return NO;
}

static void resize_windows_on_main(CGSize sizePts) {
  UIApplication *app = [UIApplication sharedApplication];
  if (!app) return;

  // Request scene geometry update via runtime UIWindowSceneGeometryPreferencesMac when available (macOS 13+/Catalyst 16+).
  // Using informal protocol message syntax preserves ARC +1 ownership semantics for initWithSystemFrame:.
  Class macPrefsCls = NSClassFromString(@"UIWindowSceneGeometryPreferencesMac");

  for (UIScene *scene in app.connectedScenes) {
    if (![scene isKindOfClass:[UIWindowScene class]]) continue;
    UIWindowScene *ws = (UIWindowScene *)scene;
    if (macPrefsCls &&
        [macPrefsCls instancesRespondToSelector:@selector(initWithSystemFrame:)] &&
        [ws respondsToSelector:@selector(requestGeometryUpdateWithPreferences:errorHandler:)]) {
      CGRect targetFrame = CGRectMake(0, 0, sizePts.width, sizePts.height);
      id prefs = [(id<ApksimMacSceneGeometryPrefs>)[macPrefsCls alloc] initWithSystemFrame:targetFrame];
      if (prefs) {
        [(id<ApksimWindowSceneGeomUpdate>)ws requestGeometryUpdateWithPreferences:prefs errorHandler:nil];
      }
    }
    for (UIWindow *w in ws.windows) {
      CGRect f = w.frame;
      f.size = sizePts;
      w.frame = f;
      [w setNeedsLayout];
      [w layoutIfNeeded];
      [w setNeedsDisplay];
    }
  }
}

static NSString *apply_appearance_on_main(NSString *modeArg) {
  NSArray<UIWindow *> *wins = apksim_shim_all_windows(NO);
  UIWindow *primary = apksim_shim_key_window() ?: wins.firstObject;
  BOOL currentlyDark = primary && (primary.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);

  NSString *mode = modeArg.length > 0 ? modeArg.lowercaseString : @"toggle";
  if ([mode isEqualToString:@"toggle"]) {
    mode = currentlyDark ? @"light" : @"dark";
  }
  UIUserInterfaceStyle style = UIUserInterfaceStyleUnspecified;
  if ([mode isEqualToString:@"dark"]) {
    style = UIUserInterfaceStyleDark;
  } else if ([mode isEqualToString:@"light"]) {
    style = UIUserInterfaceStyleLight;
  } else {
    return @"error: appearance expects dark|light|toggle";
  }

  for (UIWindow *w in wins) {
    w.overrideUserInterfaceStyle = style;
    [w setNeedsLayout];
    [w setNeedsDisplay];
  }
  apksim_shim_capture_request_redraw();
  return mode;
}

void apksim_shim_controls_apply_initial_window_state(void) {
  run_ctrl_main_sync(^{
    os_unfair_lock_lock(&gCtrlLock);
    BOOL already = gAppliedInitialWindow;
    NSString *appearance = gInitialAppearance;
    NSString *device = gDeviceName;
    NSString *winMode = gWindowMode;
    BOOL headless = gHeadless;
    os_unfair_lock_unlock(&gCtrlLock);

    if (apksim_shim_all_windows(NO).count == 0) return;

    if (!already) {
      os_unfair_lock_lock(&gCtrlLock);
      gAppliedInitialWindow = YES;
      os_unfair_lock_unlock(&gCtrlLock);

      if (appearance.length > 0) {
        (void)apply_appearance_on_main(appearance);
      }
      CGSize targetSize = CGSizeZero;
      if (device.length > 0 && parse_device_size_pts(device, &targetSize)) {
        resize_windows_on_main(targetSize);
      }
    }

    if (headless) {
      apply_mac_window_policy_on_main(@"headless");
    } else if (winMode.length > 0) {
      apply_mac_window_policy_on_main(winMode);
    }
  });
}

// Reads real Mach phys_footprint bytes via task_vm_info (matching Activity Monitor / `footprint`).
static int64_t read_phys_footprint_bytes(void) {
  task_vm_info_data_t vmInfo;
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vmInfo, &count);
  if (kr == KERN_SUCCESS) {
    return (int64_t)vmInfo.phys_footprint;
  }
  return -1;
}

// Reads total process CPU time (user + system across terminated and live threads) in milliseconds.
static int64_t read_cpu_ms(void) {
  int64_t totalUs = 0;
  struct task_basic_info_64 basicInfo;
  mach_msg_type_number_t basicCount = TASK_BASIC_INFO_64_COUNT;
  if (task_info(mach_task_self(), TASK_BASIC_INFO_64, (task_info_t)&basicInfo, &basicCount) == KERN_SUCCESS) {
    totalUs += (int64_t)basicInfo.user_time.seconds * 1000000LL + basicInfo.user_time.microseconds;
    totalUs += (int64_t)basicInfo.system_time.seconds * 1000000LL + basicInfo.system_time.microseconds;
  }
  struct task_thread_times_info threadInfo;
  mach_msg_type_number_t threadCount = TASK_THREAD_TIMES_INFO_COUNT;
  if (task_info(mach_task_self(), TASK_THREAD_TIMES_INFO, (task_info_t)&threadInfo, &threadCount) == KERN_SUCCESS) {
    totalUs += (int64_t)threadInfo.user_time.seconds * 1000000LL + threadInfo.user_time.microseconds;
    totalUs += (int64_t)threadInfo.system_time.seconds * 1000000LL + threadInfo.system_time.microseconds;
  }
  return totalUs / 1000LL;
}

// Recursively checks whether any layer in a CALayer tree has active CoreAnimation animations.
static NSString *find_active_animation_in_layer(CALayer *layer) {
  if (!layer || layer.hidden || layer.opacity <= 0.001f) return nil;
  NSArray<NSString *> *keys = [layer animationKeys];
  for (NSString *k in keys) {
    // Ignore cursor/caret blink animations so focused text fields can settle cleanly.
    if ([k.lowercaseString containsString:@"blink"] || [k.lowercaseString containsString:@"caret"]) {
      continue;
    }
    return [NSString stringWithFormat:@"%@(%@)", NSStringFromClass([layer class]) ?: @"CALayer", k];
  }
  for (CALayer *sub in layer.sublayers) {
    NSString *found = find_active_animation_in_layer(sub);
    if (found) return found;
  }
  return nil;
}

static NSString *handle_settle(int maxMs, int quietMs) {
  if (maxMs < 50) maxMs = 5000;
  if (maxMs > 60000) maxMs = 60000;
  if (quietMs < 20) quietMs = 200;
  if (quietMs > maxMs) quietMs = maxMs;

  int64_t startNs = apksim_mono_nanos();
  int64_t deadlineNs = startNs + (int64_t)maxMs * 1000000LL;
  int64_t quietNs = (int64_t)quietMs * 1000000LL;
  int64_t quietSinceNs = startNs;
  NSString *lastReason = @"animations running";

  // Take an initial baseline sample before measuring quiet window.
  (void)apksim_shim_capture_sample_changed();
  quietSinceNs = apksim_mono_nanos();

  while (apksim_mono_nanos() < deadlineNs) {
    __block NSString *activeAnim = nil;
    run_ctrl_main_sync(^{
      NSArray<UIWindow *> *wins = apksim_shim_all_windows(YES);
      for (UIWindow *w in wins) {
        activeAnim = find_active_animation_in_layer(w.layer);
        if (activeAnim) break;
      }
    });

    BOOL pixelsChanged = apksim_shim_capture_sample_changed();
    int64_t now = apksim_mono_nanos();

    if (activeAnim != nil) {
      lastReason = [NSString stringWithFormat:@"animators running: %@", activeAnim];
      quietSinceNs = now;
    } else if (pixelsChanged) {
      lastReason = @"screen still updating";
      quietSinceNs = now;
    } else if ((now - quietSinceNs) >= quietNs) {
      return @"settled";
    }
    usleep(40000);  // 40ms poll interval
  }

  return [NSString stringWithFormat:@"error: not settled after %dms: %@", maxMs, lastReason];
}

// What UIKit hands a scene's delegate with a URL. It has no public initializer, so this answers its two properties.
@interface ApksimOpenURLContext : UIOpenURLContext
@property (nonatomic, copy) NSURL *apksimURL;
@end

@implementation ApksimOpenURLContext
- (NSURL *)URL {
  return self.apksimURL;
}
- (UISceneOpenURLOptions *)options {
  return [UISceneOpenURLOptions alloc];
}
@end

// Routes a deep link or universal link to the running app's UISceneDelegate / UIApplicationDelegate.
static NSString *handle_open_url(NSString *urlString) {
  NSURL *url = [NSURL URLWithString:urlString];
  if (!url || url.scheme.length == 0) {
    return [NSString stringWithFormat:@"error: invalid URL: %@", urlString ?: @""];
  }

  __block BOOL handled = NO;
  run_ctrl_main_sync(^{
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return;

    // 1. Universal Link (http/https): try continueUserActivity on scene delegate or app delegate.
    NSString *scheme = url.scheme.lowercaseString;
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
      NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
      activity.webpageURL = url;
      for (UIScene *scene in app.connectedScenes) {
        id<UISceneDelegate> sceneDelegate = scene.delegate;
        if ([sceneDelegate respondsToSelector:@selector(scene:continueUserActivity:)]) {
          [sceneDelegate scene:scene continueUserActivity:activity];
          handled = YES;
          break;
        }
      }
      id<UIApplicationDelegate> appDelegate = app.delegate;
      if (!handled && [appDelegate respondsToSelector:@selector(application:continueUserActivity:restorationHandler:)]) {
        handled = [appDelegate application:app
                      continueUserActivity:activity
                        restorationHandler:^(NSArray<id<UIUserActivityRestoring>> * _Nullable restorableObjects) {
                          (void)restorableObjects;
                        }];
      }
    }

    // 2. The scene's delegate, as UIKit does for an app with scenes. Not UIApplication's openURL:, which gives the URL
    // to macOS: that opens it in a browser, or in another app.
    if (!handled) {
      ApksimOpenURLContext *context = [ApksimOpenURLContext alloc];
      context.apksimURL = url;
      for (UIScene *scene in app.connectedScenes) {
        id<UISceneDelegate> sceneDelegate = scene.delegate;
        if ([sceneDelegate respondsToSelector:@selector(scene:openURLContexts:)]) {
          [sceneDelegate scene:scene openURLContexts:[NSSet setWithObject:context]];
          handled = YES;
          break;
        }
      }
    }

    // 3. The application's delegate, for an app without scenes.
    id<UIApplicationDelegate> urlDelegate = app.delegate;
    if (!handled && [urlDelegate respondsToSelector:@selector(application:openURL:options:)]) {
      handled = [urlDelegate application:app openURL:url options:@{}];
    }
  });
  apksim_shim_capture_request_redraw();
  return handled ? @"ok" : [NSString stringWithFormat:@"error: app did not handle URL %@", urlString];
}

// One step of a scene's or the app's way to the background or back: the delegates of the scenes, or the application's
// when the app has no scenes, then the notifications of both. UIKit calls a delegate itself, not by the notification.
static void lifecycle_step_on_main(SEL sceneSel, NSNotificationName sceneNote, SEL appSel, NSNotificationName appNote) {
  UIApplication *app = [UIApplication sharedApplication];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  BOOL hasScenes = NO;
  for (UIScene *scene in app.connectedScenes) {
    id sceneDelegate = scene.delegate;
    if (!sceneDelegate) continue;
    hasScenes = YES;
    if ([sceneDelegate respondsToSelector:sceneSel]) {
      ((void (*)(id, SEL, id))objc_msgSend)(sceneDelegate, sceneSel, scene);
    }
    [center postNotificationName:sceneNote object:scene];
  }
  id appDelegate = app.delegate;
  if (!hasScenes && [appDelegate respondsToSelector:appSel]) {
    ((void (*)(id, SEL, id))objc_msgSend)(appDelegate, appSel, app);
  }
  [center postNotificationName:appNote object:app];
}

// Tells the app that it went to the background, or came back. Its window stays as it is, and so does applicationState.
static void set_background_on_main(BOOL background) {
  static BOOL inBackground = NO;
  if (inBackground == background) return;
  inBackground = background;
  if (background) {
    lifecycle_step_on_main(@selector(sceneWillResignActive:), UISceneWillDeactivateNotification,
                           @selector(applicationWillResignActive:), UIApplicationWillResignActiveNotification);
    lifecycle_step_on_main(@selector(sceneDidEnterBackground:), UISceneDidEnterBackgroundNotification,
                           @selector(applicationDidEnterBackground:), UIApplicationDidEnterBackgroundNotification);
  } else {
    lifecycle_step_on_main(@selector(sceneWillEnterForeground:), UISceneWillEnterForegroundNotification,
                           @selector(applicationWillEnterForeground:), UIApplicationWillEnterForegroundNotification);
    lifecycle_step_on_main(@selector(sceneDidBecomeActive:), UISceneDidActivateNotification,
                           @selector(applicationDidBecomeActive:), UIApplicationDidBecomeActiveNotification);
  }
}

// Tells the app that the device was locked, or unlocked. There are no scene methods for it.
static void set_protected_data_on_main(BOOL available) {
  static BOOL isAvailable = YES;
  if (isAvailable == available) return;
  isAvailable = available;
  UIApplication *app = [UIApplication sharedApplication];
  id<UIApplicationDelegate> appDelegate = app.delegate;
  if (available) {
    if ([appDelegate respondsToSelector:@selector(applicationProtectedDataDidBecomeAvailable:)]) {
      [appDelegate applicationProtectedDataDidBecomeAvailable:app];
    }
  } else if ([appDelegate respondsToSelector:@selector(applicationProtectedDataWillBecomeUnavailable:)]) {
    [appDelegate applicationProtectedDataWillBecomeUnavailable:app];
  }
  [[NSNotificationCenter defaultCenter] postNotificationName:available ? UIApplicationProtectedDataDidBecomeAvailable
                                                                       : UIApplicationProtectedDataWillBecomeUnavailable
                                                      object:app];
}

// Extracts the substring of raw_line immediately following `prefixToken` (plus single space).
static NSString *payload_after_verb(const char *raw_line, const char *verb) {
  if (!raw_line || !verb) return @"";
  const char *p = raw_line;
  while (*p == ' ' || *p == '\t') p++;
  size_t vlen = strlen(verb);
  if (strncmp(p, verb, vlen) != 0) return @"";
  p += vlen;
  if (*p == ' ' || *p == '\t') p++;
  return [NSString stringWithUTF8String:p] ?: @"";
}

// The path a command names: the rest of its line, as the state folder of an installed release has a space in it
// (~/Library/Application Support/apksim). `shot` can have an option before it.
static NSString *path_arg(const char *raw_line) {
  const char *p = raw_line + strcspn(raw_line, " \t");
  p += strspn(p, " \t");
  size_t word = strcspn(p, " \t");
  if ((word == 9 && strncmp(p, "--display", 9) == 0) || (word == 6 && strncmp(p, "--skin", 6) == 0)) {
    p += word;
    p += strspn(p, " \t");
  }
  return [NSString stringWithUTF8String:p] ?: @"";
}

// One coordinate, which may be followed by the comma of a "LAT,LNG" pair.
static BOOL parse_coordinate(const char *text, double limit, double *out) {
  char *end = NULL;
  double v = strtod(text, &end);
  if (end == text || (*end != '\0' && *end != ',') || !isfinite(v) || fabs(v) > limit) return NO;
  *out = v;
  return YES;
}

// UTF8String is NULL for a string with half a surrogate pair in it (a label cut inside an emoji).
static NSString *replace_lone_surrogates(NSString *s) {
  NSUInteger n = s.length;
  unichar *u = malloc(n * sizeof(unichar));
  if (!u) return @"";
  [s getCharacters:u range:NSMakeRange(0, n)];
  for (NSUInteger i = 0; i < n; i++) {
    if ((u[i] & 0xFC00) == 0xD800 && i + 1 < n && (u[i + 1] & 0xFC00) == 0xDC00) {
      i++;
    } else if ((u[i] & 0xF800) == 0xD800) {
      u[i] = 0xFFFD;
    }
  }
  NSString *out = [NSString stringWithCharacters:u length:n];
  free(u);
  return out;
}

static void write_reply(NSString *reply, char *reply_buf, size_t reply_cap, char **heap_reply) {
  const char *utf8 = [reply UTF8String];
  if (!utf8 && reply) {
    reply = replace_lone_surrogates(reply);
    utf8 = [reply UTF8String];
  }
  if (!utf8) utf8 = "";
  size_t len = strlen(utf8);
  if (len + 1 <= reply_cap) {
    memcpy(reply_buf, utf8, len + 1);
  } else {
    char *copy = malloc(len + 1);
    if (copy) {
      memcpy(copy, utf8, len + 1);
      *heap_reply = copy;
    } else if (reply_cap > 0) {
      memcpy(reply_buf, utf8, reply_cap - 1);
      reply_buf[reply_cap - 1] = '\0';
    }
  }
}

// The reply to an input command that shim_input did or did not carry out; [why] is the reason when there is a window.
static NSString *input_reply(BOOL ok, const char *verb, NSString *why) {
  if (ok) return @"ok";
  __block BOOL hasWindow = NO;
  run_ctrl_main_sync(^{
    hasWindow = apksim_shim_key_window() != nil;
  });
  return [NSString stringWithFormat:@"error: %s failed (%@)", verb, hasWindow ? why : @"no window"];
}

// `activity`: the class of the view controller on top. crawl.py makes its screen ids from it.
static NSString *handle_activity(void) {
  __block NSString *name = @"none";
  run_ctrl_main_sync(^{
    UIWindow *win = apksim_shim_key_window();
    if (!win) return;
    UIViewController *vc = win.rootViewController;
    for (UIViewController *next = vc; next != nil;) {
      vc = next;
      next = vc.presentedViewController;
      if (!next && [vc isKindOfClass:[UINavigationController class]]) {
        next = ((UINavigationController *)vc).topViewController;
      } else if (!next && [vc isKindOfClass:[UITabBarController class]]) {
        next = ((UITabBarController *)vc).selectedViewController;
      }
    }
    name = NSStringFromClass([(vc ?: (id)win) class]);
  });
  return name;
}

int apksim_shim_controls_handle(void *ctx,
                                const char *raw_line,
                                int argc,
                                char **argv,
                                char *reply_buf,
                                size_t reply_cap,
                                char **heap_reply) {
  (void)ctx;
  if (argc <= 0 || !argv || !argv[0]) {
    write_reply(@"error: empty command", reply_buf, reply_cap, heap_reply);
    return 0;
  }

  @autoreleasepool {
    const char *verb = argv[0];

    if (strcmp(verb, "ping") == 0) {
      write_reply(@"pong", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "quit") == 0) {
      NSString *why = payload_after_verb(raw_line, "quit");
      NSString *trimmed = [why stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      os_unfair_lock_lock(&gCtrlLock);
      if (trimmed.length > 0 && ![trimmed isEqualToString:@"fast"]) {
        snprintf(gQuitReason, sizeof(gQuitReason), "%s", trimmed.UTF8String);
      } else {
        snprintf(gQuitReason, sizeof(gQuitReason), "quit command");
      }
      os_unfair_lock_unlock(&gCtrlLock);
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 1;
    }

    if (strcmp(verb, "stats") == 0) {
      int64_t fpBytes = read_phys_footprint_bytes();
      int64_t fpMb = fpBytes >= 0 ? (fpBytes >> 20) : -1;
      int64_t heapMb = fpMb >= 0 ? fpMb : 0;
      int64_t cpuMs = read_cpu_ms();
      uint64_t frames = apksim_shim_capture_frame_count();
      int w = 0, h = 0;
      apksim_shim_capture_dimensions(&w, &h, NULL);

      os_unfair_lock_lock(&gCtrlLock);
      NSString *data = gDataDir ?: @"-";
      NSString *bid = gBundleId ?: @"unknown";
      os_unfair_lock_unlock(&gCtrlLock);

      NSString *reply = [NSString stringWithFormat:
          @"frames=%llu heapUsedMb=%lld footprintMb=%lld cpuMs=%lld pid=%d data=%@ width=%d height=%d platform=ios backend=uikitmac bundleId=%@ lastDown=%@",
          (unsigned long long)frames,
          (long long)heapMb,
          (long long)fpMb,
          (long long)cpuMs,
          (int)getpid(),
          data,
          w,
          h,
          bid,
          apksim_shim_input_last_down()];
      write_reply(reply, reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "display") == 0) {
      int w = 0, h = 0;
      double scale = 2.0;
      apksim_shim_capture_dimensions(&w, &h, &scale);
      NSString *reply = (fabs(scale - round(scale)) < 0.01)
          ? [NSString stringWithFormat:@"%dx%d @%dx", w, h, (int)llround(scale)]
          : [NSString stringWithFormat:@"%dx%d @%.1fx", w, h, scale];
      write_reply(reply, reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "redraw") == 0) {
      apksim_shim_capture_request_redraw();
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "maxfps") == 0) {
      if (argc >= 2) {
        apksim_shim_capture_set_max_fps(atoi(argv[1]));
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      } else {
        write_reply([NSString stringWithFormat:@"%d", apksim_shim_capture_get_max_fps()],
                    reply_buf, reply_cap, heap_reply);
      }
      return 0;
    }

    if (strcmp(verb, "vsync") == 0) {
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "animscale") == 0) {
      double scale = (argc >= 2) ? atof(argv[1]) : 1.0;
      float speed = (scale <= 0.0) ? 1000.0f : (float)(1.0 / scale);
      run_ctrl_main_sync(^{
        for (UIWindow *w in apksim_shim_all_windows(NO)) {
          w.layer.speed = speed;
        }
      });
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "shot") == 0) {
      NSString *path = path_arg(raw_line);
      if (path.length == 0) {
        write_reply(@"error: shot FILE.png", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSError *err = nil;
      if (apksim_shim_capture_shot(path, &err)) {
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      } else {
        write_reply([NSString stringWithFormat:@"error: %@", err.localizedDescription ?: @"shot failed"],
                    reply_buf, reply_cap, heap_reply);
      }
      return 0;
    }

    if (strcmp(verb, "activity") == 0) {
      write_reply(handle_activity(), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "viewtree") == 0) {
      NSString *file = (argc >= 2) ? path_arg(raw_line) : nil;
      write_reply(apksim_shim_tree_viewtree(file), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "nodes") == 0) {
      BOOL treeMode = NO, includeAll = NO, includeIds = NO;
      for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "tree") == 0) treeMode = YES;
        else if (strcmp(argv[i], "all") == 0) includeAll = YES;
        else if (strcmp(argv[i], "ids") == 0) includeIds = YES;
      }
      write_reply(apksim_shim_tree_nodes(treeMode, includeAll, includeIds),
                  reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "tap-text") == 0) {
      NSString *query = payload_after_verb(raw_line, "tap-text");
      write_reply(apksim_shim_tree_tap_text(query), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "tap-id") == 0) {
      NSString *resId = payload_after_verb(raw_line, "tap-id");
      write_reply(apksim_shim_tree_tap_id(resId), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "tap") == 0) {
      if (argc < 3) {
        write_reply(@"error: tap X Y", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      BOOL ok = apksim_shim_input_tap(atof(argv[1]), atof(argv[2]));
      write_reply(ok ? @"ok" : @"error: tap failed (no window)", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "touch") == 0) {
      NSString *act = (argc >= 4) ? ([NSString stringWithUTF8String:argv[1]] ?: @"") : @"";
      if (![@[@"down", @"move", @"up", @"cancel"] containsObject:act]) {
        write_reply(@"error: touch down|move|up|cancel X Y", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      BOOL ok = apksim_shim_input_touch(act, atof(argv[2]), atof(argv[3]));
      write_reply(input_reply(ok, verb, @"no finger is down, or nothing there took it"),
                  reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "swipe") == 0) {
      if (argc < 5) {
        write_reply(@"error: swipe X1 Y1 X2 Y2 [MS]", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      int ms = (argc >= 6) ? atoi(argv[5]) : 300;
      BOOL ok = apksim_shim_input_swipe(atof(argv[1]), atof(argv[2]), atof(argv[3]), atof(argv[4]), ms);
      write_reply(input_reply(ok, verb, @"nothing there took it"), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "drag") == 0) {
      if (argc < 5) {
        write_reply(@"error: drag X1 Y1 X2 Y2 [MS]", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      int ms = (argc >= 6) ? atoi(argv[5]) : 300;
      BOOL ok = apksim_shim_input_drag(atof(argv[1]), atof(argv[2]), atof(argv[3]), atof(argv[4]), ms);
      write_reply(input_reply(ok, verb, @"nothing there took it"), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "pinch") == 0) {
      if (argc < 5) {
        write_reply(@"error: pinch CX CY FROM TO [MS]", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      int ms = (argc >= 6) ? atoi(argv[5]) : 300;
      BOOL ok = apksim_shim_input_pinch(atof(argv[1]), atof(argv[2]), atof(argv[3]), atof(argv[4]), ms);
      write_reply(input_reply(ok, verb, @"the touches could not be made"), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "wheel") == 0) {
      if (argc < 4) {
        write_reply(@"error: wheel X Y AMOUNT", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      BOOL ok = apksim_shim_input_wheel(atof(argv[1]), atof(argv[2]), atof(argv[3]));
      write_reply(input_reply(ok, verb, @"nothing scrolls there"), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "type") == 0) {
      NSString *text = payload_after_verb(raw_line, "type");
      BOOL ok = apksim_shim_input_type(text);
      write_reply(ok ? @"ok" : @"error: no focused text input", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "key") == 0) {
      if (argc < 2) {
        write_reply(@"error: key NAME [COUNT] [MODS]", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *keyName = [NSString stringWithUTF8String:argv[1]] ?: @"";
      if ([keyName.uppercaseString isEqualToString:@"HOME"]) {
        run_ctrl_main_sync(^{
          set_background_on_main(YES);
        });
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      int count = 1;
      NSMutableArray<NSString *> *mods = [NSMutableArray array];
      for (int i = 2; i < argc; i++) {
        char *endp = NULL;
        long v = strtol(argv[i], &endp, 10);
        if (i == 2 && endp && *endp == '\0' && v > 0) {
          count = (int)v;
        } else {
          NSString *m = [NSString stringWithUTF8String:argv[i]];
          if (m) [mods addObject:m];
        }
      }
      BOOL ok = apksim_shim_input_key(keyName, count, mods);
      write_reply(input_reply(ok, verb, @"no focused field, or not a key it takes"), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "paste") == 0) {
      BOOL ok = apksim_shim_input_paste();
      write_reply(ok ? @"ok" : @"error: paste failed", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "back") == 0) {
      __block BOOL popped = NO;
      run_ctrl_main_sync(^{
        UIWindow *win = apksim_shim_key_window();
        UIViewController *vc = win.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        if ([vc isKindOfClass:[UITabBarController class]]) {
          vc = ((UITabBarController *)vc).selectedViewController;
        }
        if ([vc isKindOfClass:[UINavigationController class]]) {
          UINavigationController *nav = (UINavigationController *)vc;
          if (nav.viewControllers.count > 1) {
            [nav popViewControllerAnimated:YES];
            popped = YES;
          }
        } else if (vc && vc != win.rootViewController) {
          [vc dismissViewControllerAnimated:YES completion:nil];
          popped = YES;
        }
      });
      if (!popped) {
        int w = 0, h = 0;
        apksim_shim_capture_dimensions(&w, &h, NULL);
        if (w > 20 && h > 20) {
          (void)apksim_shim_input_swipe(4.0, h * 0.5, w * 0.65, h * 0.5, 220);
        }
      }
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "home") == 0) {
      run_ctrl_main_sync(^{
        set_background_on_main(YES);
      });
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "lock") == 0) {
      run_ctrl_main_sync(^{
        set_background_on_main(YES);
        set_protected_data_on_main(NO);
      });
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "unlock") == 0 || strcmp(verb, "resume") == 0) {
      run_ctrl_main_sync(^{
        set_protected_data_on_main(YES);
        set_background_on_main(NO);
      });
      apksim_shim_capture_request_redraw();
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "appearance") == 0) {
      if (argc < 2) {
        __block NSString *cur = @"light";
        run_ctrl_main_sync(^{
          UIWindow *primary = apksim_shim_key_window() ?: apksim_shim_all_windows(NO).firstObject;
          if (primary && primary.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) {
            cur = @"dark";
          }
        });
        write_reply(cur, reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *arg = [NSString stringWithUTF8String:argv[1]] ?: @"toggle";
      __block NSString *res = nil;
      run_ctrl_main_sync(^{
        res = apply_appearance_on_main(arg);
      });
      write_reply(res ?: @"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "open") == 0) {
      if (argc < 2) {
        write_reply(@"error: open URL", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *urlStr = payload_after_verb(raw_line, "open");
      write_reply(handle_open_url(urlStr), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "clipboard") == 0) {
      if (argc >= 2 && strcmp(argv[1], "set") == 0) {
        NSString *afterClip = payload_after_verb(raw_line, "clipboard");
        NSString *text = @"";
        if ([afterClip hasPrefix:@"set "]) {
          text = [afterClip substringFromIndex:4];
        } else if ([afterClip isEqualToString:@"set"]) {
          text = @"";
        }
        run_ctrl_main_sync(^{
          UIPasteboard.generalPasteboard.string = text;
        });
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      } else {
        __block NSString *val = @"";
        run_ctrl_main_sync(^{
          val = UIPasteboard.generalPasteboard.string ?: @"";
        });
        write_reply(val, reply_buf, reply_cap, heap_reply);
      }
      return 0;
    }

    if (strcmp(verb, "device") == 0 || strcmp(verb, "size") == 0) {
      if (argc < 2) {
        os_unfair_lock_lock(&gCtrlLock);
        NSString *d = gDeviceName ?: @"iPhone";
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(d, reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *spec = payload_after_verb(raw_line, verb);
      CGSize sz = CGSizeZero;
      if (!parse_device_size_pts(spec, &sz)) {
        write_reply([NSString stringWithFormat:@"error: unrecognized %s: %@", verb, spec],
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(verb, "device") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gDeviceName = [spec copy];
        os_unfair_lock_unlock(&gCtrlLock);
      }
      run_ctrl_main_sync(^{
        resize_windows_on_main(sz);
      });
      apksim_shim_capture_request_redraw();
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "rotate") == 0) {
      NSString *dir = (argc >= 2) ? [[NSString stringWithUTF8String:argv[1]] lowercaseString] : @"right";
      if (![@[@"left", @"right", @"portrait", @"landscape"] containsObject:dir ?: @""]) {
        write_reply(@"error: rotate left|right|portrait|landscape", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      __block BOOL rotated = NO;
      run_ctrl_main_sync(^{
        UIWindow *win = apksim_shim_key_window();
        if (!win) return;
        rotated = YES;
        CGSize cur = win.bounds.size;
        CGSize next = cur;
        if ([dir isEqualToString:@"portrait"]) {
          next = CGSizeMake(fmin(cur.width, cur.height), fmax(cur.width, cur.height));
        } else if ([dir isEqualToString:@"landscape"]) {
          next = CGSizeMake(fmax(cur.width, cur.height), fmin(cur.width, cur.height));
        } else {
          next = CGSizeMake(cur.height, cur.width);
        }
        resize_windows_on_main(next);
      });
      apksim_shim_capture_request_redraw();
      write_reply(rotated ? @"ok" : @"error: rotate failed (no window)", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "window") == 0) {
      if (argc < 2) {
        int w = 0, h = 0;
        double scale = 2.0;
        apksim_shim_capture_dimensions(&w, &h, &scale);
        os_unfair_lock_lock(&gCtrlLock);
        BOOL headless = gHeadless;
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply([NSString stringWithFormat:@"%@ %dx%d @%.1fx",
                     headless ? @"hidden" : @"visible",
                     (int)llround(w / scale), (int)llround(h / scale), scale],
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *mode = [[NSString stringWithUTF8String:argv[1]] lowercaseString] ?: @"";
      if (![@[@"front", @"show", @"hide", @"hidden", @"headless", @"background", @"minimize"] containsObject:mode]) {
        write_reply(@"error: window front|hide|show|background|minimize", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      // `background` clears gHeadless too: the next scene activation applies the mode again, and would hide the window.
      if ([mode isEqualToString:@"front"] || [mode isEqualToString:@"show"] || [mode isEqualToString:@"background"]) {
        os_unfair_lock_lock(&gCtrlLock);
        gHeadless = NO;
        gWindowMode = mode;
        os_unfair_lock_unlock(&gCtrlLock);
      } else if ([mode isEqualToString:@"hide"]) {
        os_unfair_lock_lock(&gCtrlLock);
        gHeadless = YES;
        gWindowMode = mode;
        os_unfair_lock_unlock(&gCtrlLock);
      }
      run_ctrl_main_sync(^{
        apply_mac_window_policy_on_main(mode);
      });
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "locale") == 0) {
      if (argc < 2) {
        NSArray<NSString *> *langs = [[NSUserDefaults standardUserDefaults] stringArrayForKey:@"AppleLanguages"];
        NSString *cur = langs.firstObject ?: [NSLocale currentLocale].localeIdentifier ?: @"en-US";
        write_reply(cur, reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *tag = [NSString stringWithUTF8String:argv[1]] ?: @"en-US";
      write_locale(tag);
      [[NSUserDefaults standardUserDefaults] removeObjectForKey:kLaunchLocaleKey];
      [[NSUserDefaults standardUserDefaults] synchronize];
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "timezone") == 0) {
      if (argc < 2) {
        write_reply([NSTimeZone defaultTimeZone].name ?: @"UTC", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *zoneName = [NSString stringWithUTF8String:argv[1]] ?: @"";
      NSTimeZone *tz = [NSTimeZone timeZoneWithName:zoneName];
      if (!tz) {
        write_reply([NSString stringWithFormat:@"error: unknown timezone: %@", zoneName],
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      [NSTimeZone setDefaultTimeZone:tz];
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "location") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc >= 2 && strcmp(argv[1], "none") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gHasSimLocation = NO;
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (argc >= 2) {
        const char *comma = strchr(argv[1], ',');
        const char *lngArg = (argc >= 3) ? argv[2] : (comma ? comma + 1 : "");
        double lat = 0.0, lng = 0.0;
        if (!parse_coordinate(argv[1], 90.0, &lat) || !parse_coordinate(lngArg, 180.0, &lng)) {
          write_reply(@"error: usage: location LAT LNG | none", reply_buf, reply_cap, heap_reply);
          return 0;
        }
        os_unfair_lock_lock(&gCtrlLock);
        gSimLat = lat;
        gSimLng = lng;
        gHasSimLocation = YES;
        os_unfair_lock_unlock(&gCtrlLock);
        svc_broadcast_location(lat, lng);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      os_unfair_lock_lock(&gCtrlLock);
      BOOL has = gHasSimLocation;
      double lat = gSimLat, lng = gSimLng;
      os_unfair_lock_unlock(&gCtrlLock);
      write_reply(has ? [NSString stringWithFormat:@"%.6f %.6f", lat, lng] : @"none",
                  reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "permission") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc < 2) {
        write_reply(@"none", reply_buf, reply_cap, heap_reply);  // no prompt is waiting: this backend never shows one
        return 0;
      }
      const char *op = argv[1];
      int policy = 0;
      if (strcmp(op, "grant") == 0 || strcmp(op, "allow") == 0) {
        policy = 1;
      } else if (strcmp(op, "deny") == 0 || strcmp(op, "revoke") == 0) {
        policy = -1;
      } else if (strcmp(op, "reset") != 0) {
        write_reply(@"error: usage: permission allow|deny|grant NAME|revoke NAME|reset [NAME]",
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *name = (argc >= 3) ? ([[NSString stringWithUTF8String:argv[2]] lowercaseString] ?: @"") : @"all";
      if ([name isEqualToString:@"location-always"]) name = @"location";
      if ([name isEqualToString:@"audio"]) name = @"microphone";
      BOOL all = [name isEqualToString:@"all"];
      if (!all && ![@[@"location", @"camera", @"microphone", @"notifications"] containsObject:name]) {
        write_reply([NSString stringWithFormat:
                        @"error: uikitmac does not simulate the %@ permission (location|camera|microphone|notifications|all)",
                        name],
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      os_unfair_lock_lock(&gCtrlLock);
      if (all) {
        gPermPolicy = policy;
        [gPermByService removeAllObjects];
      } else if (policy == 0) {
        [gPermByService removeObjectForKey:name];
      } else {
        if (!gPermByService) gPermByService = [NSMutableDictionary dictionary];
        gPermByService[name] = @(policy);
      }
      int locPolicy = perm_policy_locked(@"location");
      os_unfair_lock_unlock(&gCtrlLock);
      if (locPolicy != 0 && (all || [name isEqualToString:@"location"])) {
        for (id mgr in svc_loc_managers()) {
          svc_notify_loc_auth_async(mgr, locPolicy < 0 ? 2 : 4);
        }
      }
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "biometrics") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc < 2) {
        os_unfair_lock_lock(&gCtrlLock);
        BOOL enrolled = gBiometricsEnrolled;
        BOOL autoMatch = gBiometricsAutoMatch;
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(!enrolled ? @"unenrolled" : (autoMatch ? @"auto" : @"enrolled"),
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "enroll") == 0 || strcmp(argv[1], "enrolled") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gBiometricsEnrolled = YES;
        gBiometricsAutoMatch = NO;
        os_unfair_lock_unlock(&gCtrlLock);
      } else if (strcmp(argv[1], "auto") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gBiometricsEnrolled = YES;
        gBiometricsAutoMatch = YES;
        os_unfair_lock_unlock(&gCtrlLock);
        svc_flush_pending_bio(1);
      } else if (strcmp(argv[1], "unenroll") == 0 || strcmp(argv[1], "unenrolled") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gBiometricsEnrolled = NO;
        gBiometricsAutoMatch = NO;
        os_unfair_lock_unlock(&gCtrlLock);
        svc_flush_pending_bio(0);
      } else if (strcmp(argv[1], "match") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gBiometricsEnrolled = YES;
        os_unfair_lock_unlock(&gCtrlLock);
        svc_flush_pending_bio(1);
      } else if (strcmp(argv[1], "nomatch") == 0) {
        svc_flush_pending_bio(2);
      } else if (strcmp(argv[1], "cancel") == 0) {
        svc_flush_pending_bio(3);
      } else {
        write_reply(@"error: biometrics enroll|unenroll|auto|match|nomatch|cancel",
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "bluetooth") == 0 || strcmp(verb, "ble") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc < 2 || strcmp(argv[1], "status") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        NSInteger st = gBleState;
        os_unfair_lock_unlock(&gCtrlLock);
        NSString *name = @"unknown";
        if (st == 5) name = @"on";
        else if (st == 4) name = @"off";
        else if (st == 3) name = @"unauthorized";
        else if (st == 2) name = @"unsupported";
        else if (st == 1) name = @"resetting";
        write_reply(name, reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSInteger next = -1;
      if (strcmp(argv[1], "on") == 0 || strcmp(argv[1], "poweredOn") == 0) next = 5;
      else if (strcmp(argv[1], "off") == 0 || strcmp(argv[1], "poweredOff") == 0) next = 4;
      else if (strcmp(argv[1], "unauthorized") == 0) next = 3;
      else if (strcmp(argv[1], "unsupported") == 0) next = 2;
      else if (strcmp(argv[1], "resetting") == 0) next = 1;
      else if (strcmp(argv[1], "unknown") == 0) next = 0;
      if (next < 0) {
        write_reply(@"error: bluetooth on|off|unauthorized|unsupported|resetting|unknown|status",
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      os_unfair_lock_lock(&gCtrlLock);
      gBleState = next;
      os_unfair_lock_unlock(&gCtrlLock);
      svc_ble_broadcast_state();
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "push") == 0) {
      apksim_shim_controls_install_service_hooks();
      NSString *payload = payload_after_verb(raw_line, "push");
      write_reply(svc_deliver_push(payload), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "pick") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc < 2) {
        write_reply(@"error: usage: pick FILE | pick cancel", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "cancel") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gPickedImagePath = nil;
        id pending = gPendingPicker;
        BOOL isPH = gPendingPickerIsPH;
        gPendingPicker = nil;
        gPendingPickerIsPH = NO;
        os_unfair_lock_unlock(&gCtrlLock);
        if (pending) {
          if (isPH) svc_resolve_ph_picker_async(pending, nil, YES);
          else svc_resolve_picker_async(pending, nil, YES);
        }
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      NSString *path = payload_after_verb(raw_line, "pick");
      if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        write_reply([NSString stringWithFormat:@"error: file not found: %@", path],
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      id img = svc_load_uiimage(path);
      if (!img) {
        write_reply([NSString stringWithFormat:@"error: not a readable image: %@", path],
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      os_unfair_lock_lock(&gCtrlLock);
      id pending = gPendingPicker;
      BOOL isPH = gPendingPickerIsPH;
      gPendingPicker = nil;
      gPendingPickerIsPH = NO;
      if (!pending) gPickedImagePath = [path copy];
      os_unfair_lock_unlock(&gCtrlLock);
      if (pending) {
        if (isPH) svc_resolve_ph_picker_async(pending, img, NO);
        else svc_resolve_picker_async(pending, img, NO);
      }
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "camera") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc < 2 || strcmp(argv[1], "status") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        NSString *mode = gCameraMode ?: @"pattern";
        NSString *imgPath = gCameraImagePath;
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(imgPath.length > 0 ? [NSString stringWithFormat:@"%@ %@", mode, imgPath] : mode,
                    reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "pattern") == 0 || strcmp(argv[1], "off") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gCameraMode = [NSString stringWithUTF8String:argv[1]];
        gCameraImagePath = nil;
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "image") == 0 && argc >= 3) {
        NSString *afterCam = payload_after_verb(raw_line, "camera");
        NSString *imgPath = [afterCam hasPrefix:@"image "] ? [afterCam substringFromIndex:6] : @"";
        if (![[NSFileManager defaultManager] fileExistsAtPath:imgPath]) {
          write_reply([NSString stringWithFormat:@"error: file not found: %@", imgPath],
                      reply_buf, reply_cap, heap_reply);
          return 0;
        }
        if (!svc_load_uiimage(imgPath)) {
          write_reply([NSString stringWithFormat:@"error: not a readable image: %@", imgPath],
                      reply_buf, reply_cap, heap_reply);
          return 0;
        }
        os_unfair_lock_lock(&gCtrlLock);
        gCameraMode = @"image";
        gCameraImagePath = [imgPath copy];
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      write_reply(@"error: usage: camera pattern|image PATH|off|status", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "sensor") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc < 2 || strcmp(argv[1], "status") == 0 || strcmp(argv[1], "list") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        NSString *s = [NSString stringWithFormat:@"accel=%.3f,%.3f,%.3f gyro=%.3f,%.3f,%.3f steps=%lld",
                       gAccelX, gAccelY, gAccelZ, gGyroX, gGyroY, gGyroZ, gSimSteps];
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(s, reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "accel") == 0 && argc >= 5) {
        double x = atof(argv[2]), y = atof(argv[3]), z = atof(argv[4]);
        os_unfair_lock_lock(&gCtrlLock);
        gAccelX = x; gAccelY = y; gAccelZ = z;
        os_unfair_lock_unlock(&gCtrlLock);
        svc_broadcast_accel(x, y, z);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "gyro") == 0 && argc >= 5) {
        double x = atof(argv[2]), y = atof(argv[3]), z = atof(argv[4]);
        os_unfair_lock_lock(&gCtrlLock);
        gGyroX = x; gGyroY = y; gGyroZ = z;
        os_unfair_lock_unlock(&gCtrlLock);
        svc_broadcast_gyro(x, y, z);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "mag") == 0 && argc >= 5) {
        write_reply(@"error: uikitmac does not deliver magnetometer samples", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "steps") == 0 && argc >= 3) {
        long long steps = atoll(argv[2]);
        os_unfair_lock_lock(&gCtrlLock);
        gSimSteps = steps;
        os_unfair_lock_unlock(&gCtrlLock);
        svc_broadcast_steps(steps);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "shake") == 0) {
        svc_broadcast_accel(2.5, -2.5, 1.5);
        run_ctrl_main_sync(^{
          UIWindow *win = apksim_shim_key_window();
          id target = win.rootViewController ?: (id)win;
          SEL selMotion = NSSelectorFromString(@"motionEnded:withEvent:");
          if (target && [target respondsToSelector:selMotion]) {
            ((void (*)(id, SEL, NSInteger, id))objc_msgSend)(target, selMotion, 1, nil);  // UIEventSubtypeMotionShake
          }
        });
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      write_reply(@"error: usage: sensor status|accel X Y Z|gyro X Y Z|steps N|shake",
                  reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "health") == 0) {
      apksim_shim_controls_install_service_hooks();
      if (argc < 2 || strcmp(argv[1], "status") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        NSString *s = [NSString stringWithFormat:@"auth=%s steps=%.0f heartRate=%.0f energy=%.0f distance=%.0f",
                       gHealthAuth < 0 ? "denied" : "granted",
                       gHealthSteps, gHealthHeartRate, gHealthActiveEnergy, gHealthDistance];
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(s, reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "steps") == 0 && argc >= 3) {
        os_unfair_lock_lock(&gCtrlLock);
        gHealthSteps = atof(argv[2]);
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if ((strcmp(argv[1], "heart-rate") == 0 || strcmp(argv[1], "heartrate") == 0) && argc >= 3) {
        os_unfair_lock_lock(&gCtrlLock);
        gHealthHeartRate = atof(argv[2]);
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "energy") == 0 && argc >= 3) {
        os_unfair_lock_lock(&gCtrlLock);
        gHealthActiveEnergy = atof(argv[2]);
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "distance") == 0 && argc >= 3) {
        os_unfair_lock_lock(&gCtrlLock);
        gHealthDistance = atof(argv[2]);
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "grant") == 0 || strcmp(argv[1], "allow") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gHealthAuth = 1;
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      if (strcmp(argv[1], "deny") == 0) {
        os_unfair_lock_lock(&gCtrlLock);
        gHealthAuth = -1;
        os_unfair_lock_unlock(&gCtrlLock);
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      write_reply(@"error: usage: health status|steps N|heart-rate BPM|energy KCAL|distance M|grant|deny",
                  reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "logcat") == 0) {
      if (argc >= 2 && strcmp(argv[1], "off") == 0) {
        atomic_store(&gLogcatEnabled, 0);
      } else {
        atomic_store(&gLogcatEnabled, 1);
      }
      write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "network") == 0) {
      NSMutableArray<NSString *> *args = [NSMutableArray arrayWithCapacity:(NSUInteger)argc];
      for (int i = 0; i < argc; i++) {
        [args addObject:[NSString stringWithUTF8String:argv[i]] ?: @""];
      }
      write_reply(apksim_shim_net_command(args), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "export-data") == 0) {
      if (argc < 2) {
        write_reply(@"error: export-data PATH", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      os_unfair_lock_lock(&gCtrlLock);
      NSString *dataDir = gDataDir;
      os_unfair_lock_unlock(&gCtrlLock);
      if (dataDir.length == 0) {
        write_reply(@"error: data directory not configured", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      uint64_t bytes = 0;
      char errBuf[256] = {0};
      NSString *path = path_arg(raw_line);
      if (apksim_pack_container(dataDir.fileSystemRepresentation, path.UTF8String, &bytes, errBuf, sizeof(errBuf))) {
        write_reply([NSString stringWithFormat:@"ok %llu", (unsigned long long)bytes],
                    reply_buf, reply_cap, heap_reply);
      } else {
        write_reply([NSString stringWithFormat:@"error: %s", errBuf[0] ? errBuf : "export-data failed"],
                    reply_buf, reply_cap, heap_reply);
      }
      return 0;
    }

    if (strcmp(verb, "import-data") == 0) {
      if (argc < 2) {
        write_reply(@"error: import-data PATH", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      os_unfair_lock_lock(&gCtrlLock);
      NSString *dataDir = gDataDir;
      os_unfair_lock_unlock(&gCtrlLock);
      if (dataDir.length == 0) {
        write_reply(@"error: data directory not configured", reply_buf, reply_cap, heap_reply);
        return 0;
      }
      char errBuf[256] = {0};
      NSString *path = path_arg(raw_line);
      // A SecItem write that read the plist before the import and saves after it would put the old records back.
      os_unfair_lock_lock(&gKcLock);
      BOOL unpacked = apksim_unpack_container(path.UTF8String, dataDir.fileSystemRepresentation, errBuf, sizeof(errBuf));
      os_unfair_lock_unlock(&gKcLock);
      if (unpacked) {
        write_reply(@"ok", reply_buf, reply_cap, heap_reply);
      } else {
        write_reply([NSString stringWithFormat:@"error: %s", errBuf[0] ? errBuf : "import-data failed"],
                    reply_buf, reply_cap, heap_reply);
      }
      return 0;
    }

    if (strcmp(verb, "settle") == 0) {
      int maxMs = (argc >= 2) ? atoi(argv[1]) : 5000;
      int quietMs = (argc >= 3) ? atoi(argv[2]) : 200;
      write_reply(handle_settle(maxMs, quietMs), reply_buf, reply_cap, heap_reply);
      return 0;
    }

    if (strcmp(verb, "restart") == 0) {
      // The app shares this process, so starting it again would end the connections, and macOS closes the sockets a
      // process has when RunningBoard registers it (shim_init.m), so they cannot be handed to the next one.
      write_reply(@"error: uikitmac cannot relaunch the app and keep its connections: quit, then launch it again on "
                   "the same data slot",
                  reply_buf, reply_cap, heap_reply);
      return 0;
    }

    write_reply([NSString stringWithFormat:@"unknown command: %s", verb],
                reply_buf, reply_cap, heap_reply);
    return 0;
  }
}
