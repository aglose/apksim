// The requests an app made are kept in its container, so they outlive a relaunch. They fire while the app runs; what
// was due while it did not is in the delivered list afterwards, as on a device.
#import "UN_Private.h"
#import <CoreLocation/CoreLocation.h>
#include "UIKitCore_Private.h"
#import "ApxLoop.h"
#include <os/lock.h>

@interface UNNotificationSettings () {
 @package
  UNAuthorizationStatus _status;
  UNAuthorizationOptions _asked;
}
@end
@implementation UNNotificationSettings
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithApxStatus:(UNAuthorizationStatus)status asked:(UNAuthorizationOptions)asked {
  if ((self = [super init])) {
    _status = status;
    _asked = asked;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithApxStatus:[coder decodeIntegerForKey:@"status"] asked:[coder decodeIntegerForKey:@"asked"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_status forKey:@"status"];
  [coder encodeInteger:_asked forKey:@"asked"];
}
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[UNNotificationSettings class]] && ((UNNotificationSettings *)o)->_status == _status &&
         ((UNNotificationSettings *)o)->_asked == _asked;
}
- (NSUInteger)hash { return _status * 1000 + _asked; }
- (UNNotificationSetting)_apxFor:(UNAuthorizationOptions)option {
  if (_status == UNAuthorizationStatusNotDetermined || !(_asked & option)) return UNNotificationSettingNotSupported;
  return _status == UNAuthorizationStatusDenied ? UNNotificationSettingDisabled : UNNotificationSettingEnabled;
}
- (UNAuthorizationStatus)authorizationStatus { return _status; }
- (UNNotificationSetting)soundSetting { return [self _apxFor:UNAuthorizationOptionSound]; }
- (UNNotificationSetting)badgeSetting { return [self _apxFor:UNAuthorizationOptionBadge]; }
- (UNNotificationSetting)alertSetting { return [self _apxFor:UNAuthorizationOptionAlert]; }
- (UNNotificationSetting)notificationCenterSetting { return [self _apxFor:UNAuthorizationOptionAlert]; }
- (UNNotificationSetting)lockScreenSetting { return [self _apxFor:UNAuthorizationOptionAlert]; }
- (UNNotificationSetting)carPlaySetting { return [self _apxFor:UNAuthorizationOptionCarPlay]; }
- (UNNotificationSetting)criticalAlertSetting { return UNNotificationSettingNotSupported; }  // needs an entitlement
- (UNNotificationSetting)announcementSetting { return UNNotificationSettingNotSupported; }
- (UNNotificationSetting)timeSensitiveSetting { return UNNotificationSettingNotSupported; }
- (UNNotificationSetting)directMessagesSetting { return UNNotificationSettingNotSupported; }
- (UNNotificationSetting)scheduledDeliverySetting {
  return _status == UNAuthorizationStatusAuthorized ? UNNotificationSettingDisabled : UNNotificationSettingNotSupported;
}
- (UNAlertStyle)alertStyle {
  return self.alertSetting == UNNotificationSettingEnabled ? UNAlertStyleBanner : UNAlertStyleNone;
}
- (UNShowPreviewsSetting)showPreviewsSetting { return UNShowPreviewsSettingAlways; }
- (BOOL)providesAppNotificationSettings { return (_asked & UNAuthorizationOptionProvidesAppNotificationSettings) != 0; }
- (NSString *)description {
  return [NSString
      stringWithFormat:@"<%@: %p; authorizationStatus: %ld>", NSStringFromClass([self class]), self, (long)_status];
}
@end

@interface ApxPending : NSObject {
 @package
  UNNotificationRequest *_request;
  NSDate *_added, *_fires;  // _fires nil: at a time that is not known (a region)
  NSNumber *_inside;        // for a region: whether the phone was in it when last seen; nil: not seen yet
}
@end
@implementation ApxPending
@end

enum { AllOptions = UNAuthorizationOptionBadge | UNAuthorizationOptionSound | UNAuthorizationOptionAlert };
enum { MaxPending = 64 };

@interface UNUserNotificationCenter ()
- (void)_apxLoad;
@end
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static UNUserNotificationCenter *gCenter;  // with the lock held
static void load(void) { [gCenter _apxLoad]; }
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, load); }

@implementation UNUserNotificationCenter {
  dispatch_queue_t _callouts;
  NSMutableArray<ApxPending *> *_pending;
  NSMutableArray<UNNotification *> *_delivered;
  UNAuthorizationOptions _asked;
  NSSet<UNNotificationCategory *> *_categories;
  ApxTimer *_timer;                               // main thread
  NSMutableArray<UNNotificationRequest *> *_due;  // main thread: to be delivered, the first one next
  UIUserNotificationSettings *_settings;
}
+ (UNUserNotificationCenter *)currentNotificationCenter {
  static UNUserNotificationCenter *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [[self alloc] initApx]; });
  return shared;
}
- (instancetype)initApx {
  if (!(self = [super init])) return nil;
  _callouts = dispatch_queue_create("com.apple.usernotifications.UNUserNotificationServiceConnection.call-out", NULL);
  _categories = [NSSet set];
  os_unfair_lock_lock(&gLock);
  [self _apxLoad];
  gCenter = self;
  os_unfair_lock_unlock(&gLock);
  [self _apxMissed];
  ApxParameterObserve(@"location", ^{ [self _apxPlaces]; });
  // Allowed only now, by a command or by the user: where the phone is to begin with, so that it can come from there.
  ApxParameterObserve(@"permissions", ^{ [self _apxPlaces]; });
  [[NSNotificationCenter defaultCenter] addObserverForName:@"_ApxLocationChanged" object:nil queue:nil
                                                usingBlock:^(NSNotification *n) { [self _apxPlaces]; }];
  ApxOnMain(^{ [self _apxPlaces]; });
  [[NSNotificationCenter defaultCenter] addObserverForName:APXClockDidChange object:nil queue:nil
                                                usingBlock:^(NSNotification *n) { [self _apxClockSet:[n.userInfo[@"by"] doubleValue]]; }];
  return self;
}
- (void)_apxLoad {  // with the lock held
  _pending = [NSMutableArray array];
  _delivered = [NSMutableArray array];
  _due = [NSMutableArray array];
  NSDictionary *saved = ApxStoreRead(@"notifications");
  _asked = [saved[@"asked"] unsignedIntegerValue];
  for (NSDictionary *d in saved[@"pending"]) {
    ApxPending *p = [ApxPending new];
    p->_request = [[UNNotificationRequest alloc] initWithApxPlist:d[@"request"]];
    p->_added = d[@"added"];
    p->_fires = d[@"fires"];
    [_pending addObject:p];
  }
  for (NSDictionary *d in saved[@"delivered"]) [_delivered addObject:[[UNNotification alloc] initWithApxPlist:d]];
  BOOL imported = gCenter != nil;
  ApxOnMain(^{
    if (imported) {
      ApxBannerWithdraw(nil);
      [self _apxMissed];
    }
    [self _apxArm];
  });
}
// Due while the app did not run.
- (void)_apxMissed {
  NSDate *now = [NSDate date];
  BOOL allowed = [self _apxStatus] >= UNAuthorizationStatusAuthorized, changed = NO;
  os_unfair_lock_lock(&gLock);
  for (ApxPending *p in [_pending copy]) {
    if (!p->_fires || [p->_fires compare:now] == NSOrderedDescending) continue;
    changed = YES;
    if (allowed) [self _apxAddDelivered:[[UNNotification alloc] initWithApxRequest:p->_request date:p->_fires]];
    if (p->_request.trigger.repeats) p->_fires = [p->_request.trigger _apxNextFor:p->_added after:now];
    else p->_fires = nil;
    if (!p->_fires) [_pending removeObjectIdenticalTo:p];
  }
  if (changed) [self _apxSave];
  os_unfair_lock_unlock(&gLock);
}
- (void)_apxSave {  // with the lock held
  NSMutableArray *pending = [NSMutableArray array], *delivered = [NSMutableArray array];
  for (ApxPending *p in _pending) {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObject:p->_added forKey:@"added"];
    d[@"request"] = [p->_request _apxPlist];
    d[@"fires"] = p->_fires;
    [pending addObject:d];
  }
  for (UNNotification *n in _delivered) [delivered addObject:[n _apxPlist]];
  ApxStoreWrite(@"notifications", @{@"asked" : @(_asked), @"pending" : pending, @"delivered" : delivered});
}
- (void)_apxAddDelivered:(UNNotification *)n {
  [self _apxRemoveDelivered:@[ n.request.identifier ]];
  [_delivered addObject:n];
}
- (void)_apxRemoveDelivered:(NSArray<NSString *> *)identifiers {
  for (UNNotification *n in [_delivered copy])
    if ([identifiers containsObject:n.request.identifier]) [_delivered removeObjectIdenticalTo:n];
}
- (void)_apxRemovePending:(NSArray<NSString *> *)identifiers {
  for (ApxPending *p in [_pending copy])
    if ([identifiers containsObject:p->_request.identifier]) [_pending removeObjectIdenticalTo:p];
}

// ---- Permission ----
- (UNAuthorizationStatus)_apxStatus {
  static const UNAuthorizationStatus of[] = {UNAuthorizationStatusDenied, UNAuthorizationStatusNotDetermined,
                                             UNAuthorizationStatusAuthorized, UNAuthorizationStatusProvisional};
  return of[ApxPermission(@"notifications") + 1];
}
- (UNAuthorizationOptions)_apxAllowed {
  return [self _apxStatus] >= UNAuthorizationStatusAuthorized ? _asked ?: AllOptions : 0;
}
- (UIUserNotificationSettings *)_apxSettings { return _settings; }
- (void)_apxSetSettings:(UIUserNotificationSettings *)settings { _settings = settings; }
- (void)requestAuthorizationWithOptions:(UNAuthorizationOptions)options
                      completionHandler:(void (^)(BOOL, NSError *))done {
  os_unfair_lock_lock(&gLock);
  _asked |= options & ~(NSUInteger)UNAuthorizationOptionProvisional;
  [self _apxSave];
  os_unfair_lock_unlock(&gLock);
  void (^answer)(NSInteger) = ^(NSInteger a) {
    NSError *error =
        a > 0
            ? nil
            : [NSError
                  errorWithDomain:UNErrorDomain
                             code:UNErrorCodeNotificationsNotAllowed
                         userInfo:@{NSLocalizedDescriptionKey : @"Notifications are not allowed for this application"}];
    // A refusal in the alert is an answer, not an error; later requests get the error.
    if (done) dispatch_async(self->_callouts, ^{ done(a > 0, a == -2 ? nil : error); });
  };
  NSInteger known = ApxPermission(@"notifications");
  if (known == 1 || known == -1) {
    answer(known);
    return;
  }
  if (options & UNAuthorizationOptionProvisional) {
    ApxPermissionSet(@"notifications", 2);
    answer(2);
    return;
  }
  if (known == 2) ApxPermissionSet(@"notifications", 0);  // a full request after a provisional one asks
  ApxPermissionAsk(@"notifications", nil,
                   [NSString stringWithFormat:@"“%@” Would Like to Send You Notifications", ApxAppName()],
                   @"Notifications may include alerts, sounds, and icon badges. These can be configured in Settings.",
                   @[ @"Don’t Allow", @"Allow" ], @[ @-1, @1 ], ^(NSInteger a) { answer(a < 0 ? -2 : a); });
}
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings *))done {
  dispatch_async(_callouts, ^{
    os_unfair_lock_lock(&gLock);
    UNAuthorizationOptions asked = self->_asked;
    os_unfair_lock_unlock(&gLock);
    // Granted from outside (--permissions grant) before the app asked: everything is on.
    done([[UNNotificationSettings alloc] initWithApxStatus:[self _apxStatus] asked:asked ?: AllOptions]);
  });
}
- (void)setNotificationCategories:(NSSet<UNNotificationCategory *> *)categories {
  os_unfair_lock_lock(&gLock);
  _categories = [categories copy] ?: [NSSet set];
  os_unfair_lock_unlock(&gLock);
}
- (void)getNotificationCategoriesWithCompletionHandler:(void (^)(NSSet<UNNotificationCategory *> *))done {
  dispatch_async(_callouts, ^{
    os_unfair_lock_lock(&gLock);
    NSSet *categories = self->_categories;
    os_unfair_lock_unlock(&gLock);
    done(categories);
  });
}
- (BOOL)supportsContentExtensions { return YES; }

// ---- Requests ----
- (void)addNotificationRequest:(UNNotificationRequest *)request withCompletionHandler:(void (^)(NSError *))done {
  if (!request)
    [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: request != nil"];
  NSInteger code = 0;
  NSString *why = nil;
  UNNotificationContent *c = request.content;
  if (![NSPropertyListSerialization propertyList:c.userInfo isValidForFormat:NSPropertyListBinaryFormat_v1_0]) {
    [NSException raise:NSInvalidArgumentException
                format:@"userInfo of a notification request must be a property list: %@", c.userInfo];
  }
  ApxPending *p = [ApxPending new];
  p->_request = [request copy];
  p->_added = [NSDate date];
  UNNotificationTrigger *trigger = request.trigger;
  p->_fires = trigger ? [trigger _apxNextFor:p->_added after:p->_added] : p->_added;
  if ([self _apxStatus] < UNAuthorizationStatusAuthorized) {
    code = UNErrorCodeNotificationsNotAllowed;
    why = @"Notifications are not allowed for this application";
  } else if (!c.title.length && !c.subtitle.length && !c.body.length && !c.sound && !c.badge) {
    code = UNErrorCodeNotificationInvalidNoContent;
    why = @"Notification has no user-facing content";
  } else if (!p->_fires && ![trigger isKindOfClass:[UNLocationNotificationTrigger class]]) {
    code = UNErrorCodeNotificationInvalidNoDate;
    why = @"Notification request has a trigger that has no next date";
  }
  NSError *error =
      code ? [NSError errorWithDomain:UNErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : why}] : nil;
  if (!error) {
    os_unfair_lock_lock(&gLock);
    [self _apxRemovePending:@[ request.identifier ]];
    if (trigger) {
      [_pending addObject:p];
      while (_pending.count > MaxPending) [self _apxForgetLatest];
    }
    [self _apxSave];
    os_unfair_lock_unlock(&gLock);
    ApxOnMain(^{
      if ([trigger isKindOfClass:[UNLocationNotificationTrigger class]]) [self _apxPlaces];
      else if (trigger) [self _apxArm];
      else [self _apxDeliver:p->_request];
    });
  }
  if (done) dispatch_async(_callouts, ^{ done(error); });
}
// iOS keeps the 64 that fire soonest.
- (void)_apxForgetLatest {
  ApxPending *latest = nil;
  for (ApxPending *p in _pending)
    if (!latest || !p->_fires || (latest->_fires && [p->_fires compare:latest->_fires] == NSOrderedDescending))
      latest = p;
  [_pending removeObjectIdenticalTo:latest];
}
- (NSArray<UNNotificationRequest *> *)_apxPendingRequests {
  NSMutableArray *all = [NSMutableArray array];
  os_unfair_lock_lock(&gLock);
  for (ApxPending *p in _pending) [all addObject:p->_request];
  os_unfair_lock_unlock(&gLock);
  return all;
}
- (void)getPendingNotificationRequestsWithCompletionHandler:(void (^)(NSArray<UNNotificationRequest *> *))done {
  dispatch_async(_callouts, ^{
    NSMutableArray *all = [NSMutableArray array];
    os_unfair_lock_lock(&gLock);
    for (ApxPending *p in self->_pending) [all addObject:p->_request];
    os_unfair_lock_unlock(&gLock);
    done(all);
  });
}
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString *> *)identifiers {
  os_unfair_lock_lock(&gLock);
  [self _apxRemovePending:[identifiers copy]];
  [self _apxSave];
  os_unfair_lock_unlock(&gLock);
}
- (void)removeAllPendingNotificationRequests {
  os_unfair_lock_lock(&gLock);
  [_pending removeAllObjects];
  [self _apxSave];
  os_unfair_lock_unlock(&gLock);
}
- (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray<UNNotification *> *))done {
  dispatch_async(_callouts, ^{
    os_unfair_lock_lock(&gLock);
    NSArray *all = [self->_delivered copy];
    os_unfair_lock_unlock(&gLock);
    done(all);
  });
}
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray<NSString *> *)identifiers {
  identifiers = [identifiers copy];
  os_unfair_lock_lock(&gLock);
  [self _apxRemoveDelivered:identifiers];
  [self _apxSave];
  os_unfair_lock_unlock(&gLock);
  ApxOnMain(^{ ApxBannerWithdraw(identifiers); });
}
- (void)removeAllDeliveredNotifications {
  os_unfair_lock_lock(&gLock);
  [_delivered removeAllObjects];
  [self _apxSave];
  os_unfair_lock_unlock(&gLock);
  ApxOnMain(^{ ApxBannerWithdraw(nil); });
}
- (void)setBadgeCount:(NSInteger)count withCompletionHandler:(void (^)(NSError *))done {
  NSError *error = nil;
  if (count < 0) error = [NSError errorWithDomain:UNErrorDomain code:UNErrorCodeBadgeInputInvalid userInfo:nil];
  else if ([self _apxStatus] < UNAuthorizationStatusAuthorized)
    error = [NSError errorWithDomain:UNErrorDomain code:UNErrorCodeNotificationsNotAllowed userInfo:nil];
  ApxOnMain(^{
    if (!error) [UIApplication sharedApplication].applicationIconBadgeNumber = count;
    if (done) dispatch_async(self->_callouts, ^{ done(error); });
  });
}

// ---- Firing (main thread) ----
static void due(void *unused) {
  UNUserNotificationCenter *c = gCenter;
  c->_timer = NULL;
  APXRunLoopPerform(NSRunLoop.mainRunLoop, @[ NSRunLoopCommonModes ], NO, ^{ [c _apxDue]; });
}
- (void)_apxArm { [self _apxArm:0]; }
// One whose date is over already comes no sooner than in so many seconds.
- (void)_apxArm:(double)rest {
  if (_timer) apx_timer_stop(_timer);
  _timer = NULL;
  NSDate *next = nil;
  os_unfair_lock_lock(&gLock);
  for (ApxPending *p in _pending)
    if (p->_fires && (!next || [p->_fires compare:next] == NSOrderedAscending)) next = p->_fires;
  os_unfair_lock_unlock(&gLock);
  if (!next) return;
  // A date and no length of time: it does not come while the clock stands, and at once when that is set past it. And a timer of the loop, as a block of
  // the main queue would wait for one that runs the loop until the notification has come.
  if (rest && next.timeIntervalSinceNow <= 0) _timer = apx_timer_start(apx_now() + rest, 0, due, NULL);
  else _timer = apx_timer_start_at_date((int64_t)(MIN(MAX(next.timeIntervalSince1970, 1), 9e9) * 1e9), due, NULL);
}
// UNDOCUMENTED: a trigger with an interval keeps its length when the clock is set back, and one with a calendar looks for its next date anew.
- (void)_apxClockSet:(double)by {
  if (by >= 0) return;
  NSDate *now = [NSDate date];
  os_unfair_lock_lock(&gLock);
  for (ApxPending *p in _pending) {
    if (!p->_fires) continue;
    p->_added = [p->_added dateByAddingTimeInterval:by];
    if ([p->_request.trigger isKindOfClass:[UNCalendarNotificationTrigger class]]) p->_fires = [p->_request.trigger _apxNextFor:p->_added after:now] ?: p->_fires;
    else p->_fires = [p->_fires dateByAddingTimeInterval:by];
  }
  [self _apxSave];
  os_unfair_lock_unlock(&gLock);
  [self _apxArm];
}
- (void)_apxDue {
  NSDate *now = [NSDate dateWithTimeIntervalSinceNow:1e-5];  // a double is rounded, and the timer came for one of these
  NSMutableArray<UNNotificationRequest *> *due = [NSMutableArray array];
  os_unfair_lock_lock(&gLock);
  for (ApxPending *p in [_pending copy]) {
    if (!p->_fires || [p->_fires compare:now] == NSOrderedDescending) continue;
    [due addObject:p->_request];
    p->_fires = p->_request.trigger.repeats ? [p->_request.trigger _apxNextFor:p->_added after:now] : nil;
    if (!p->_fires) [_pending removeObjectIdenticalTo:p];
  }
  if (due.count) [self _apxSave];
  os_unfair_lock_unlock(&gLock);
  [self _apxArm:due.count ? 0 : 0.1];  // nothing was due: whatever the reason, it does not ask again and again
  [self _apxDeliverAll:due];
}
// The delegate may run the loop until the next one comes. So that is under way before this one is delivered, and each is taken off the list first.
- (void)_apxDeliverAll:(NSArray<UNNotificationRequest *> *)due {
  [_due addObjectsFromArray:due];
  while (_due.count) {
    UNNotificationRequest *r = _due[0];
    [_due removeObjectAtIndex:0];
    if (_due.count) APXRunLoopPerform(NSRunLoop.mainRunLoop, @[ NSRunLoopCommonModes ], NO, ^{ [self _apxDeliverAll:@[]]; });
    [self _apxDeliver:r];
  }
}
// The phone moved, or a request for a place came: what waits for the way in or out there is due. Documented: the app needs to be allowed to use
// the place, and a phone that is there already has not come in.
- (void)_apxPlaces {
  NSMutableArray<ApxPending *> *waiting = [NSMutableArray array];
  os_unfair_lock_lock(&gLock);
  for (ApxPending *p in _pending) {
    UNNotificationTrigger *t = p->_request.trigger;
    if ([t isKindOfClass:[UNLocationNotificationTrigger class]] &&
        [((UNLocationNotificationTrigger *)t).region isKindOfClass:[CLCircularRegion class]])
      [waiting addObject:p];
  }
  os_unfair_lock_unlock(&gLock);
  if (!waiting.count) return;
  CLLocation *here = [CLLocationManager new].location;
  if (!here) return;
  NSMutableArray<UNNotificationRequest *> *due = [NSMutableArray array];
  os_unfair_lock_lock(&gLock);
  for (ApxPending *p in waiting) {
    if ([_pending indexOfObjectIdenticalTo:p] == NSNotFound) continue;
    CLCircularRegion *r = (CLCircularRegion *)((UNLocationNotificationTrigger *)p->_request.trigger).region;
    BOOL in = [r containsCoordinate:here.coordinate], crossed = p->_inside && p->_inside.boolValue != in;
    p->_inside = @(in);
    if (!crossed || !(in ? r.notifyOnEntry : r.notifyOnExit)) continue;
    [due addObject:p->_request];
    if (!p->_request.trigger.repeats) [_pending removeObjectIdenticalTo:p];
  }
  if (due.count) [self _apxSave];
  os_unfair_lock_unlock(&gLock);
  [self _apxDeliverAll:due];
}
- (void)_apxDeliver:(UNNotificationRequest *)request {
  if ([self _apxStatus] < UNAuthorizationStatusAuthorized) return;
  UNNotification *n = [[UNNotification alloc] initWithApxRequest:request date:[NSDate date]];
  if (ApxAppState() == UIApplicationStateBackground) {
    [self _apxPresent:n options:UNNotificationPresentationOptionBadge | UNNotificationPresentationOptionList |
                                UNNotificationPresentationOptionBanner];
    return;
  }
  // In the foreground nothing shows unless the delegate says so.
  id<UNUserNotificationCenterDelegate> d = self.delegate;
  if (!d && ApxTellLocalNotification(request, nil, nil)) return;
  if (![d respondsToSelector:@selector(userNotificationCenter:willPresentNotification:withCompletionHandler:)]) return;
  __block BOOL answered = NO;
  [d userNotificationCenter:self willPresentNotification:n
        withCompletionHandler:^(UNNotificationPresentationOptions options) {
          ApxOnMain(^{
            if (!answered) [self _apxPresent:n options:options];
            answered = YES;
          });
        }];
}
- (void)_apxPresent:(UNNotification *)n options:(UNNotificationPresentationOptions)options {
  UNNotificationContent *c = n.request.content;
  os_unfair_lock_lock(&gLock);
  UNAuthorizationOptions asked = _asked ?: AllOptions;
  UNNotificationCategory *category = nil;
  for (UNNotificationCategory *one in _categories)
    if ([one.identifier isEqualToString:c.categoryIdentifier]) category = one;
  BOOL text = (asked & UNAuthorizationOptionAlert) && (c.title.length || c.subtitle.length || c.body.length);
  if (text && (options & (UNNotificationPresentationOptionList | UNNotificationPresentationOptionAlert))) {
    [self _apxAddDelivered:n];
    [self _apxSave];
  }
  os_unfair_lock_unlock(&gLock);
  if (c.badge && (options & UNNotificationPresentationOptionBadge) && (asked & UNAuthorizationOptionBadge))
    [UIApplication sharedApplication].applicationIconBadgeNumber = c.badge.integerValue;
  if (!text || !(options & (UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionAlert))) return;
  if ([self _apxStatus] == UNAuthorizationStatusProvisional) return;  // those go to the list only
  ApxBannerShow(n, category,
                ^(NSString *action, NSString *reply, UNNotificationActionOptions actionOptions) {
                  [self _apxChose:action of:n category:category text:reply options:actionOptions];
                });
}
- (void)_apxChose:(NSString *)action
               of:(UNNotification *)n
         category:(UNNotificationCategory *)category
             text:(NSString *)text
          options:(UNNotificationActionOptions)options {
  os_unfair_lock_lock(&gLock);
  [self _apxRemoveDelivered:@[ n.request.identifier ]];
  [self _apxSave];
  os_unfair_lock_unlock(&gLock);
  BOOL opens = [action isEqualToString:UNNotificationDefaultActionIdentifier] ||
               (options & UNNotificationActionOptionForeground) != 0;
  void (^tell)(void) = ^{
    id<UNUserNotificationCenterDelegate> d = self.delegate;
    if (!d && ApxTellLocalNotification(n.request, action, text)) return;
    if (![d respondsToSelector:@selector(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:)])
      return;
    [d userNotificationCenter:self
        didReceiveNotificationResponse:[UNNotificationResponse _apxResponseTo:n action:action text:text]
                 withCompletionHandler:^{}];
  };
  if (!opens || ApxAppState() != UIApplicationStateBackground) {
    tell();
    return;
  }
  // iOS tells the delegate between "will enter the foreground" and "did become active".
  __block id token =
      [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillEnterForegroundNotification object:nil
                                                         queue:nil usingBlock:^(NSNotification *note) {
                                                           [[NSNotificationCenter defaultCenter] removeObserver:token];
                                                           token = nil;
                                                           tell();
                                                         }];
  ApxAppForeground();
}
@end
