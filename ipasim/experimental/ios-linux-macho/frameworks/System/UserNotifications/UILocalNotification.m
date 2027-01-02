// Local notifications as they were before iOS 10, which hands them to the UserNotifications framework: a request for
// each, with a trigger that keeps the whole notification. The app's delegate hears of them when the centre has no
// delegate of its own.
#import <UIKit/UIKit.h>
#import "UN_Private.h"

NSString *const UILocalNotificationDefaultSoundName = @"UILocalNotificationDefaultSoundName";
NSString *const UIUserNotificationTextInputActionButtonTitleKey = @"UIUserNotificationTextInputActionButtonTitleKey";
NSString *const UIUserNotificationActionResponseTypedTextKey = @"UIUserNotificationActionResponseTypedTextKey";

// ---- Actions, categories and settings ----
static NSArray *action_keys(void) {
  return @[
    @"identifier", @"title", @"behavior", @"parameters", @"activationMode", @"authenticationRequired", @"destructive"
  ];
}
@implementation UIUserNotificationAction
+ (BOOL)supportsSecureCoding { return YES; }
- (id)_apxAs:(Class)kind {
  UIUserNotificationAction *copy = [kind new];
  for (NSString *key in action_keys()) [copy setValue:[self valueForKey:key] forKey:key];
  return copy;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxAs:[UIUserNotificationAction class]]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:[UIMutableUserNotificationAction class]]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init]))
    for (NSString *key in action_keys()) [self setValue:[coder decodeObjectForKey:key] forKey:key];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  for (NSString *key in action_keys()) [coder encodeObject:[self valueForKey:key] forKey:key];
}
@end
@implementation UIMutableUserNotificationAction
@synthesize identifier, title, behavior, parameters, activationMode, authenticationRequired, destructive;
@end

@implementation UIUserNotificationCategory {
 @package
  NSMutableDictionary<NSNumber *, NSArray *> *_actions;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _actions = [NSMutableDictionary dictionary];
  return self;
}
- (NSArray<UIUserNotificationAction *> *)actionsForContext:(UIUserNotificationActionContext)context {
  return _actions[@(context)];
}
- (id)_apxAs:(Class)kind {
  UIUserNotificationCategory *copy = [kind new];
  [copy setValue:self.identifier forKey:@"identifier"];
  [copy->_actions setDictionary:_actions];
  return copy;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxAs:[UIUserNotificationCategory class]]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:[UIMutableUserNotificationCategory class]]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    [self setValue:[coder decodeObjectForKey:@"identifier"] forKey:@"identifier"];
    [_actions setDictionary:[coder decodeObjectForKey:@"actions"] ?: @{}];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:self.identifier forKey:@"identifier"];
  [coder encodeObject:_actions forKey:@"actions"];
}
- (UNNotificationCategory *)_apxCategory {
  NSMutableArray *actions = [NSMutableArray array];
  for (UIUserNotificationAction *a in _actions[@(UIUserNotificationActionContextDefault)]) {
    UNNotificationActionOptions o =
        (a.activationMode == UIUserNotificationActivationModeForeground ? UNNotificationActionOptionForeground : 0) |
        (a.isDestructive ? UNNotificationActionOptionDestructive : 0) |
        (a.isAuthenticationRequired ? UNNotificationActionOptionAuthenticationRequired : 0);
    NSString *send = a.parameters[UIUserNotificationTextInputActionButtonTitleKey] ?: @"Send";
    [actions addObject:a.behavior == UIUserNotificationActionBehaviorTextInput
                           ? [UNTextInputNotificationAction actionWithIdentifier:a.identifier title:a.title options:o
                                                            textInputButtonTitle:send textInputPlaceholder:@""]
                           : [UNNotificationAction actionWithIdentifier:a.identifier title:a.title options:o]];
  }
  return [UNNotificationCategory categoryWithIdentifier:self.identifier ?: @""
                                                actions:actions
                                      intentIdentifiers:@[]
                                                options:0];
}
@end
@implementation UIMutableUserNotificationCategory
@synthesize identifier;
- (void)setActions:(NSArray<UIUserNotificationAction *> *)actions forContext:(UIUserNotificationActionContext)context {
  _actions[@(context)] = [[NSArray alloc] initWithArray:actions ?: @[] copyItems:YES];
}
@end

@implementation UIUserNotificationSettings
+ (instancetype)settingsForTypes:(UIUserNotificationType)types
                      categories:(NSSet<UIUserNotificationCategory *> *)categories {
  UIUserNotificationSettings *s = [self new];
  s->_types = types;
  s->_categories = [categories copy];
  return s;
}
- (BOOL)isEqual:(UIUserNotificationSettings *)o {
  return o == self || ([o isKindOfClass:[UIUserNotificationSettings class]] && o.types == _types &&
                       [o.categories ?: [NSSet set] isEqual:_categories ?: [NSSet set]]);
}
- (NSUInteger)hash { return _types; }
@end

// ---- The notification ----
static NSArray *plain_keys(void) {  // those that a property list can hold
  return @[
    @"fireDate", @"repeatInterval", @"regionTriggersOnce", @"alertBody", @"alertAction", @"alertLaunchImage",
    @"alertTitle", @"soundName", @"category", @"hasAction", @"applicationIconBadgeNumber", @"userInfo"
  ];
}
@interface UILocalNotification ()
- (NSDictionary *)_apxPlist;
- (instancetype)initWithApxPlist:(NSDictionary *)d;
@end
@implementation UILocalNotification {
 @package
  NSString *_request;  // of the scheduled one that this was or came from
}
- (instancetype)init {
  if ((self = [super init])) _hasAction = _regionTriggersOnce = YES;
  return self;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *key in plain_keys()) d[key] = [self valueForKey:key];
  d[@"timeZone"] = _timeZone.name;
  d[@"repeatCalendar"] = _repeatCalendar.calendarIdentifier;
  return d;
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if (!(self = [self init])) return nil;
  for (NSString *key in plain_keys()) if (d[key]) [self setValue:d[key] forKey:key];
  if (d[@"timeZone"]) _timeZone = [NSTimeZone timeZoneWithName:d[@"timeZone"]];
  if (d[@"repeatCalendar"]) _repeatCalendar = [NSCalendar calendarWithIdentifier:d[@"repeatCalendar"]];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UILocalNotification *copy = [[[self class] alloc] initWithApxPlist:[self _apxPlist]];
  copy->_region = _region;
  copy->_request = _request;
  return copy;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [self initWithApxPlist:[coder decodeObjectForKey:@"value"]]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:[self _apxPlist] forKey:@"value"]; }
- (BOOL)isEqual:(UILocalNotification *)o {
  return o == self || ([o isKindOfClass:[UILocalNotification class]] && [[self _apxPlist] isEqual:[o _apxPlist]]);
}
- (NSUInteger)hash { return _alertBody.hash ^ _fireDate.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p>%@", [self class], self, [self _apxPlist]]; }
@end

// Fires at the date, at once when that has passed, and then once in each repeatInterval.
@implementation ApxLocalTrigger
- (NSDictionary *)_apxPlist { return @{@"class" : @"ApxLocalTrigger", @"notification" : _notification}; }
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super initWithApxPlist:d])) {
    _notification = [d[@"notification"] copy];
    _repeats = [_notification[@"repeatInterval"] unsignedIntegerValue] != 0;
  }
  return self;
}
- (NSDate *)_apxNextFor:(NSDate *)added after:(NSDate *)date {
  NSDate *first = _notification[@"fireDate"];
  if ([first compare:date] == NSOrderedDescending) return first;
  if ([date isEqual:added]) return added;
  if (!_repeats) return nil;
  UILocalNotification *n = [[UILocalNotification alloc] initWithApxPlist:_notification];
  NSCalendar *calendar = [n.repeatCalendar ?: [NSCalendar currentCalendar] copy];
  if (n.timeZone) calendar.timeZone = n.timeZone;
  // Counted and not gone through one by one: a date of only an hour and a minute, as apps make it, is in the year 1.
  NSCalendarUnit unit = n.repeatInterval;
  NSDate *from = first ?: added, *next = from;
  NSInteger i = [[calendar components:unit fromDate:from toDate:date options:0] valueForComponent:unit];
  for (i = i == NSDateComponentUndefined ? 1 : MAX(i, 1); [next compare:date] != NSOrderedDescending; i++) {
    next = [calendar dateByAddingUnit:unit value:i toDate:from options:0];
    if (!next) return nil;
  }
  return next;
}
@end

static UILocalNotification *notification_of(UNNotificationRequest *request) {
  if (![request.trigger isKindOfClass:[ApxLocalTrigger class]]) return nil;
  UILocalNotification *n =
      [[UILocalNotification alloc] initWithApxPlist:((ApxLocalTrigger *)request.trigger)->_notification];
  n->_request = request.identifier;
  return n;
}
BOOL ApxTellLocalNotification(UNNotificationRequest *request, NSString *action, NSString *text) {
  UILocalNotification *n = notification_of(request);
  if (!n) return NO;
  UIApplication *app = [UIApplication sharedApplication];
  id<UIApplicationDelegate> d = app.delegate;
  if (!action || [action isEqualToString:UNNotificationDefaultActionIdentifier]) {
    if ([d respondsToSelector:@selector(application:didReceiveLocalNotification:)])
      [d application:app didReceiveLocalNotification:n];
  } else if ([d respondsToSelector:@selector
                 (application:handleActionWithIdentifier:forLocalNotification:withResponseInfo:completionHandler:)]) {
    NSDictionary *info = text ? @{UIUserNotificationActionResponseTypedTextKey : text} : @{};
    [d application:app
        handleActionWithIdentifier:action
              forLocalNotification:n
                  withResponseInfo:info
                 completionHandler:^{}];
  } else if ([d respondsToSelector:@selector(application:
                                       handleActionWithIdentifier:forLocalNotification:completionHandler:)]) {
    [d application:app handleActionWithIdentifier:action forLocalNotification:n completionHandler:^{}];
  }
  return YES;
}

@implementation UIApplication (UILocalNotifications)
- (void)_apxSchedule:(UILocalNotification *)notification now:(BOOL)now {
  if (!notification) return;
  UILocalNotification *n = [notification copy];
  if (now) n.fireDate = nil, n.repeatInterval = 0;
  if (n.region) apx_gap("-[UILocalNotification region]: a notification at a place");
  UNMutableNotificationContent *c = [UNMutableNotificationContent new];
  c.title = n.alertTitle ?: @"";
  c.body = n.alertBody ?: @"";
  c.userInfo = n.userInfo ?: @{};
  c.categoryIdentifier = n.category ?: @"";
  c.launchImageName = n.alertLaunchImage ?: @"";
  if (n.applicationIconBadgeNumber > 0) c.badge = @(n.applicationIconBadgeNumber);
  if (n.soundName)
    c.sound = [n.soundName isEqualToString:UILocalNotificationDefaultSoundName]
                  ? [UNNotificationSound defaultSound]
                  : [UNNotificationSound soundNamed:n.soundName];
  UNNotificationTrigger *trigger = [[ApxLocalTrigger alloc] initWithApxPlist:@{@"notification" : [n _apxPlist]}];
  notification->_request = [NSUUID UUID].UUIDString;
  [[UNUserNotificationCenter currentNotificationCenter]
      addNotificationRequest:[UNNotificationRequest requestWithIdentifier:notification->_request
                                                                  content:c
                                                                  trigger:trigger]
       withCompletionHandler:nil];
}
- (void)presentLocalNotificationNow:(UILocalNotification *)notification { [self _apxSchedule:notification now:YES]; }
- (void)scheduleLocalNotification:(UILocalNotification *)notification { [self _apxSchedule:notification now:NO]; }
- (NSArray<UILocalNotification *> *)scheduledLocalNotifications {
  NSMutableArray *all = [NSMutableArray array];
  for (UNNotificationRequest *r in [[UNUserNotificationCenter currentNotificationCenter] _apxPendingRequests]) {
    UILocalNotification *n = notification_of(r);
    if (n) [all addObject:n];
  }
  return all;
}
- (void)setScheduledLocalNotifications:(NSArray<UILocalNotification *> *)notifications {
  [self cancelAllLocalNotifications];
  for (UILocalNotification *n in notifications) [self scheduleLocalNotification:n];
}
- (void)_apxCancel:(NSArray<UILocalNotification *> *)notifications {
  NSArray *ids = [notifications valueForKey:@"_request"];
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  [center removePendingNotificationRequestsWithIdentifiers:ids];
  [center removeDeliveredNotificationsWithIdentifiers:ids];
}
- (void)cancelLocalNotification:(UILocalNotification *)notification {
  if (!notification) return;
  // An app may have made an equal one again only to cancel it.
  NSPredicate *same = [NSPredicate predicateWithBlock:^BOOL(UILocalNotification *n, NSDictionary *bindings) {
    return [n->_request isEqual:notification->_request] || [n isEqual:notification];
  }];
  [self _apxCancel:[self.scheduledLocalNotifications filteredArrayUsingPredicate:same]];
}
- (void)cancelAllLocalNotifications { [self _apxCancel:self.scheduledLocalNotifications]; }
@end

// ---- Asking for permission ----
@implementation UIApplication (UIUserNotificationSettings)
- (void)registerUserNotificationSettings:(UIUserNotificationSettings *)settings {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  NSMutableSet *categories = [NSMutableSet set];
  for (UIUserNotificationCategory *c in settings.categories) [categories addObject:[c _apxCategory]];
  [center setNotificationCategories:categories];
  [center _apxSetSettings:settings];
  // The bits of the types are those of UNAuthorizationOptions.
  [center requestAuthorizationWithOptions:settings.types & 7
                        completionHandler:^(BOOL granted, NSError *error) {
                          dispatch_async(dispatch_get_main_queue(), ^{
                            id<UIApplicationDelegate> d = self.delegate;
                            if ([d respondsToSelector:@selector(application:didRegisterUserNotificationSettings:)])
                              [d application:self
                                  didRegisterUserNotificationSettings:self.currentUserNotificationSettings];
                          });
                        }];
}
- (UIUserNotificationSettings *)currentUserNotificationSettings {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  UIUserNotificationSettings *asked = [center _apxSettings];
  return [UIUserNotificationSettings settingsForTypes:[center _apxAllowed] & 7 categories:asked.categories];
}
- (void)registerForRemoteNotificationTypes:(UIRemoteNotificationType)types {
  NSLog(@"registerForRemoteNotificationTypes: is not supported in iOS 8.0 and later.");
}
- (UIRemoteNotificationType)enabledRemoteNotificationTypes {
  NSLog(@"enabledRemoteNotificationTypes is not supported in iOS 8.0 and later.");
  return UIRemoteNotificationTypeNone;
}
@end
