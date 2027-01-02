#import <UserNotifications/UserNotifications.h>
#import <UserNotificationsUI/UserNotificationsUI.h>
#import <UIKit/UIUserNotificationSettings.h>
#import "ApxSystem_Private.h"

// Every value of this framework to and from a property list: what it is copied, compared, archived and saved by.
@protocol ApxPlistValue
- (NSDictionary *)_apxPlist;
- (instancetype)initWithApxPlist:(NSDictionary *)d;
@end
#define APX_PLIST_VALUE \
  + (BOOL)supportsSecureCoding { return YES; } \
  - (id)copyWithZone:(NSZone *)zone { return self; } \
  APX_PLIST_VALUE_BUT_COPY
#define APX_PLIST_VALUE_BUT_COPY \
  -(instancetype)initWithCoder : (NSCoder *)coder { \
    NSSet *kinds = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class], \
                                         [NSDate class], [NSData class], nil]; \
    NSDictionary *d = [coder decodeObjectOfClasses:kinds forKey:@"value"]; \
    return d ? [self initWithApxPlist:d] : nil; \
  } \
  -(void)encodeWithCoder : (NSCoder *)coder { \
    [coder encodeObject:[self _apxPlist] forKey:@"value"]; \
  } \
  -(BOOL)isEqual : (id)other { \
    return other == self || \
           ([other respondsToSelector:@selector(_apxPlist)] && [[self _apxPlist] isEqual:[other _apxPlist]]); \
  } \
  -(NSUInteger)hash { \
    return [self _apxPlist].hash; \
  } \
  -(NSString *)description { \
    return [NSString stringWithFormat:@"<%@: %p; %@>", NSStringFromClass([self class]), self, [self _apxPlist]]; \
  }

@interface UNNotificationSound () <ApxPlistValue>
@end
@interface UNNotificationAttachment () <ApxPlistValue>
@end
@interface UNNotificationContent () <ApxPlistValue> {
 @protected
  NSArray<UNNotificationAttachment *> *_attachments;
  NSNumber *_badge;
  NSString *_body, *_categoryIdentifier, *_launchImageName, *_subtitle, *_threadIdentifier, *_title, *_summaryArgument,
      *_targetContentIdentifier, *_filterCriteria;
  UNNotificationSound *_sound;
  NSDictionary *_userInfo;
  NSUInteger _summaryArgumentCount;
  UNNotificationInterruptionLevel _interruptionLevel;
  double _relevanceScore;
}
@end
@interface UNNotificationTrigger () <ApxPlistValue> {
 @package
  BOOL _repeats;
}
+ (UNNotificationTrigger *)_apxTriggerWithPlist:(NSDictionary *)d;
- (NSDate *)_apxNextAfter:(NSDate *)date;
- (NSDate *)_apxNextFor:(NSDate *)added after:(NSDate *)date;  // of a request added then; nil: never again
@end
@interface UNNotificationRequest () <ApxPlistValue>
@end
@interface UNNotification () <ApxPlistValue>
- (instancetype)initWithApxRequest:(UNNotificationRequest *)request date:(NSDate *)date;
@end
@interface UNNotificationResponse () <ApxPlistValue>
+ (instancetype)_apxResponseTo:(UNNotification *)notification action:(NSString *)action text:(NSString *)text;
@end

// The banner at the top of the screen. `chosen` gets the action's identifier, reply text, and action options.
void ApxBannerShow(UNNotification *notification, UNNotificationCategory *category,
                   void (^chosen)(NSString *action, NSString *text, UNNotificationActionOptions options));
void ApxBannerWithdraw(NSArray<NSString *> *identifiers);  // nil: any

// ---- Notification content extensions (UNContentExtension.m) ----
// Who shows an extension's controller: what the extension asks of its context comes here, on the main thread.
@protocol ApxExtensionHost <NSObject>
- (void)_apxActionsChanged;
- (void)_apxPerformDefault;
- (void)_apxDismiss;
- (void)_apxPlaying:(BOOL)playing;
@end
@interface NSExtensionContext ()  // Extras/NSExtension.m
@property (atomic, weak, setter=_apxSetHost:) id<ApxExtensionHost> _apxHost;  // nil when the banner has gone
@property (atomic, copy, setter=_apxSetActions:) NSArray<UNNotificationAction *> *_apxActions;  // nil: it never had a host
- (void)_apxSetInputItems:(NSArray *)items;
@end
// One of PlugIns/*.appex, loaded, with a new controller of it.
@interface ApxContentExtension : NSObject
@property (nonatomic, readonly) UIViewController<UNNotificationContentExtension> *controller;
@property (nonatomic, readonly) NSExtensionContext *context;
@property (nonatomic, readonly) double ratio;  // of the view's height to its width, until the controller says a size
@property (nonatomic, readonly) BOOL hidesDefaultContent, takesTouches, overridesTitle;
+ (ApxContentExtension *)extensionForCategory:(NSString *)category;  // nil: none has it. May raise what its code raises
- (void)show:(UNNotification *)notification actions:(NSArray<UNNotificationAction *> *)actions;  // tells the context
@end

// ---- UILocalNotification and UIUserNotificationSettings ----
@interface ApxLocalTrigger : UNNotificationTrigger {
 @package
  NSDictionary *_notification;
}
@end
// To the app's delegate, when the request is of a UILocalNotification. No action: it came while the app is active.
BOOL ApxTellLocalNotification(UNNotificationRequest *request, NSString *action, NSString *text);
@interface UNUserNotificationCenter (ApxLocal)
- (NSArray<UNNotificationRequest *> *)_apxPendingRequests;
- (UNAuthorizationOptions)_apxAllowed;
@property (nonatomic, strong, setter=_apxSetSettings:) UIUserNotificationSettings *_apxSettings;
@end
