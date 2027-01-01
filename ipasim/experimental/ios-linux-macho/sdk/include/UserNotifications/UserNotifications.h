#ifndef APX_USERNOTIFICATIONS_H
#define APX_USERNOTIFICATIONS_H
#import <Foundation/Foundation.h>
@class CLRegion;
@protocol UNUserNotificationCenterDelegate;
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const UNErrorDomain;
typedef NS_ERROR_ENUM(UNErrorDomain, UNErrorCode) {
  UNErrorCodeNotificationsNotAllowed = 1,
  UNErrorCodeAttachmentInvalidURL = 100,
  UNErrorCodeAttachmentUnrecognizedType,
  UNErrorCodeAttachmentInvalidFileSize,
  UNErrorCodeAttachmentNotInDataStore,
  UNErrorCodeAttachmentMoveIntoDataStoreFailed,
  UNErrorCodeAttachmentCorrupt,
  UNErrorCodeNotificationInvalidNoDate = 1400,
  UNErrorCodeNotificationInvalidNoContent,
  UNErrorCodeContentProvidingObjectNotAllowed = 1500,
  UNErrorCodeContentProvidingInvalid,
  UNErrorCodeBadgeInputInvalid = 1600,
};
typedef NS_OPTIONS(NSUInteger, UNAuthorizationOptions) {
  UNAuthorizationOptionNone = 0,
  UNAuthorizationOptionBadge = 1 << 0,
  UNAuthorizationOptionSound = 1 << 1,
  UNAuthorizationOptionAlert = 1 << 2,
  UNAuthorizationOptionCarPlay = 1 << 3,
  UNAuthorizationOptionCriticalAlert = 1 << 4,
  UNAuthorizationOptionProvidesAppNotificationSettings = 1 << 5,
  UNAuthorizationOptionProvisional = 1 << 6,
  UNAuthorizationOptionAnnouncement = 1 << 7,
  UNAuthorizationOptionTimeSensitive = 1 << 8,
};
typedef NS_ENUM(NSInteger, UNAuthorizationStatus) {
  UNAuthorizationStatusNotDetermined,
  UNAuthorizationStatusDenied,
  UNAuthorizationStatusAuthorized,
  UNAuthorizationStatusProvisional,
  UNAuthorizationStatusEphemeral,
};
typedef NS_ENUM(NSInteger, UNNotificationSetting) {
  UNNotificationSettingNotSupported,
  UNNotificationSettingDisabled,
  UNNotificationSettingEnabled,
};
typedef NS_ENUM(NSInteger, UNAlertStyle) { UNAlertStyleNone, UNAlertStyleBanner, UNAlertStyleAlert };
typedef NS_ENUM(NSInteger, UNShowPreviewsSetting) {
  UNShowPreviewsSettingAlways,
  UNShowPreviewsSettingWhenAuthenticated,
  UNShowPreviewsSettingNever,
};
typedef NS_OPTIONS(NSUInteger, UNNotificationPresentationOptions) {
  UNNotificationPresentationOptionNone = 0,
  UNNotificationPresentationOptionBadge = 1 << 0,
  UNNotificationPresentationOptionSound = 1 << 1,
  UNNotificationPresentationOptionAlert = 1 << 2,
  UNNotificationPresentationOptionList = 1 << 3,
  UNNotificationPresentationOptionBanner = 1 << 4,
};
typedef NS_ENUM(NSUInteger, UNNotificationInterruptionLevel) {
  UNNotificationInterruptionLevelPassive,
  UNNotificationInterruptionLevelActive,
  UNNotificationInterruptionLevelTimeSensitive,
  UNNotificationInterruptionLevelCritical,
};
typedef NS_OPTIONS(NSUInteger, UNNotificationActionOptions) {
  UNNotificationActionOptionNone = 0,
  UNNotificationActionOptionAuthenticationRequired = 1 << 0,
  UNNotificationActionOptionDestructive = 1 << 1,
  UNNotificationActionOptionForeground = 1 << 2,
};
typedef NS_OPTIONS(NSUInteger, UNNotificationCategoryOptions) {
  UNNotificationCategoryOptionNone = 0,
  UNNotificationCategoryOptionCustomDismissAction = 1 << 0,
  UNNotificationCategoryOptionAllowInCarPlay = 1 << 1,
  UNNotificationCategoryOptionHiddenPreviewsShowTitle = 1 << 2,
  UNNotificationCategoryOptionHiddenPreviewsShowSubtitle = 1 << 3,
  UNNotificationCategoryOptionAllowAnnouncement = 1 << 4,
};

// ---- Content ----
typedef NSString *UNNotificationSoundName NS_TYPED_EXTENSIBLE_ENUM;
@interface UNNotificationSound : NSObject <NSCopying, NSSecureCoding>
@property (class, nonatomic, copy, readonly) UNNotificationSound *defaultSound;
@property (class, nonatomic, copy, readonly) UNNotificationSound *defaultRingtoneSound;
@property (class, nonatomic, copy, readonly) UNNotificationSound *defaultCriticalSound;
+ (instancetype)defaultCriticalSoundWithAudioVolume:(float)volume;
+ (instancetype)soundNamed:(UNNotificationSoundName)name;
+ (instancetype)ringtoneSoundNamed:(UNNotificationSoundName)name;
+ (instancetype)criticalSoundNamed:(UNNotificationSoundName)name;
+ (instancetype)criticalSoundNamed:(UNNotificationSoundName)name withAudioVolume:(float)volume;
- (instancetype)init NS_UNAVAILABLE;
@end
FOUNDATION_EXPORT NSString *const UNNotificationAttachmentOptionsTypeHintKey,
    *const UNNotificationAttachmentOptionsThumbnailHiddenKey,
    *const UNNotificationAttachmentOptionsThumbnailClippingRectKey,
    *const UNNotificationAttachmentOptionsThumbnailTimeKey;
@interface UNNotificationAttachment : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly, copy) NSString *type;
+ (nullable instancetype)attachmentWithIdentifier:(NSString *)identifier
                                              URL:(NSURL *)URL
                                          options:(nullable NSDictionary *)options
                                            error:(NSError *_Nullable __autoreleasing *_Nullable)error;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UNNotificationContent : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSArray<UNNotificationAttachment *> *attachments;
@property (nonatomic, readonly, copy, nullable) NSNumber *badge;
@property (nonatomic, readonly, copy) NSString *body;
@property (nonatomic, readonly, copy) NSString *categoryIdentifier;
@property (nonatomic, readonly, copy) NSString *launchImageName;
@property (nonatomic, readonly, copy, nullable) UNNotificationSound *sound;
@property (nonatomic, readonly, copy) NSString *subtitle;
@property (nonatomic, readonly, copy) NSString *threadIdentifier;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly, copy) NSDictionary *userInfo;
@property (nonatomic, readonly, copy) NSString *summaryArgument;
@property (nonatomic, readonly) NSUInteger summaryArgumentCount;
@property (nonatomic, readonly, copy, nullable) NSString *targetContentIdentifier;
@property (nonatomic, readonly) UNNotificationInterruptionLevel interruptionLevel;
@property (nonatomic, readonly) double relevanceScore;
@property (nonatomic, readonly, copy, nullable) NSString *filterCriteria;
@end
@interface UNMutableNotificationContent : UNNotificationContent
@property (nonatomic, copy) NSArray<UNNotificationAttachment *> *attachments;
@property (nonatomic, copy, nullable) NSNumber *badge;
@property (nonatomic, copy) NSString *body;
@property (nonatomic, copy) NSString *categoryIdentifier;
@property (nonatomic, copy) NSString *launchImageName;
@property (nonatomic, copy, nullable) UNNotificationSound *sound;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *threadIdentifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSDictionary *userInfo;
@property (nonatomic, copy) NSString *summaryArgument;
@property (nonatomic, readwrite) NSUInteger summaryArgumentCount;
@property (nonatomic, copy, nullable) NSString *targetContentIdentifier;
@property (nonatomic, readwrite) UNNotificationInterruptionLevel interruptionLevel;
@property (nonatomic, readwrite) double relevanceScore;
@property (nonatomic, copy, nullable) NSString *filterCriteria;
@end
@interface NSString (UNUserNotificationCenterSupport)
+ (NSString *)localizedUserNotificationStringForKey:(NSString *)key arguments:(nullable NSArray *)arguments;
@end

// ---- Triggers ----
@interface UNNotificationTrigger : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) BOOL repeats;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UNPushNotificationTrigger : UNNotificationTrigger
@end
@interface UNTimeIntervalNotificationTrigger : UNNotificationTrigger
@property (nonatomic, readonly) NSTimeInterval timeInterval;
+ (instancetype)triggerWithTimeInterval:(NSTimeInterval)timeInterval repeats:(BOOL)repeats;
- (nullable NSDate *)nextTriggerDate;
@end
@interface UNCalendarNotificationTrigger : UNNotificationTrigger
@property (nonatomic, readonly, copy) NSDateComponents *dateComponents;
+ (instancetype)triggerWithDateMatchingComponents:(NSDateComponents *)dateComponents repeats:(BOOL)repeats;
- (nullable NSDate *)nextTriggerDate;
@end
@interface UNLocationNotificationTrigger : UNNotificationTrigger
@property (nonatomic, readonly, copy) CLRegion *region;
+ (instancetype)triggerWithRegion:(CLRegion *)region repeats:(BOOL)repeats;
@end

// ---- Requests, notifications, responses ----
@interface UNNotificationRequest : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly, copy) UNNotificationContent *content;
@property (nonatomic, readonly, copy, nullable) UNNotificationTrigger *trigger;
+ (instancetype)requestWithIdentifier:(NSString *)identifier
                              content:(UNNotificationContent *)content
                              trigger:(nullable UNNotificationTrigger *)trigger;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UNNotification : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSDate *date;
@property (nonatomic, readonly, copy) UNNotificationRequest *request;
- (instancetype)init NS_UNAVAILABLE;
@end
FOUNDATION_EXPORT NSString *const UNNotificationDefaultActionIdentifier, *const UNNotificationDismissActionIdentifier;
@class UIScene;
@interface UNNotificationResponse : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) UNNotification *notification;
@property (nonatomic, readonly, copy) NSString *actionIdentifier;
@property (nonatomic, readonly, nullable) UIScene *targetScene;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UNTextInputNotificationResponse : UNNotificationResponse
@property (nonatomic, readonly, copy) NSString *userText;
@end

// ---- Actions and categories ----
@interface UNNotificationActionIcon : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)iconWithTemplateImageName:(NSString *)templateImageName;
+ (instancetype)iconWithSystemImageName:(NSString *)systemImageName;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UNNotificationAction : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly) UNNotificationActionOptions options;
@property (nonatomic, readonly, copy, nullable) UNNotificationActionIcon *icon;
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                             options:(UNNotificationActionOptions)options;
+ (instancetype)actionWithIdentifier:(NSString *)identifier
                               title:(NSString *)title
                             options:(UNNotificationActionOptions)options
                                icon:(nullable UNNotificationActionIcon *)icon;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UNTextInputNotificationAction : UNNotificationAction
@property (nonatomic, readonly, copy) NSString *textInputButtonTitle;
@property (nonatomic, readonly, copy) NSString *textInputPlaceholder;
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                             options:(UNNotificationActionOptions)options
                textInputButtonTitle:(NSString *)textInputButtonTitle
                textInputPlaceholder:(NSString *)textInputPlaceholder;
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                             options:(UNNotificationActionOptions)options icon:(nullable UNNotificationActionIcon *)icon
                textInputButtonTitle:(NSString *)textInputButtonTitle
                textInputPlaceholder:(NSString *)textInputPlaceholder;
@end
@interface UNNotificationCategory : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly, copy) NSArray<UNNotificationAction *> *actions;
@property (nonatomic, readonly, copy) NSArray<NSString *> *intentIdentifiers;
@property (nonatomic, readonly) UNNotificationCategoryOptions options;
@property (nonatomic, readonly, copy) NSString *hiddenPreviewsBodyPlaceholder;
@property (nonatomic, readonly, copy) NSString *categorySummaryFormat;
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intentIdentifiers
                               options:(UNNotificationCategoryOptions)options;
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intentIdentifiers
         hiddenPreviewsBodyPlaceholder:(NSString *)hiddenPreviewsBodyPlaceholder
                               options:(UNNotificationCategoryOptions)options;
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intentIdentifiers
         hiddenPreviewsBodyPlaceholder:(nullable NSString *)hiddenPreviewsBodyPlaceholder
                 categorySummaryFormat:(nullable NSString *)categorySummaryFormat
                               options:(UNNotificationCategoryOptions)options;
- (instancetype)init NS_UNAVAILABLE;
@end

// ---- The centre ----
@interface UNNotificationSettings : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) UNAuthorizationStatus authorizationStatus;
@property (nonatomic, readonly) UNNotificationSetting soundSetting, badgeSetting, alertSetting,
    notificationCenterSetting, lockScreenSetting, carPlaySetting, criticalAlertSetting, announcementSetting,
    timeSensitiveSetting, scheduledDeliverySetting, directMessagesSetting;
@property (nonatomic, readonly) UNAlertStyle alertStyle;
@property (nonatomic, readonly) UNShowPreviewsSetting showPreviewsSetting;
@property (nonatomic, readonly) BOOL providesAppNotificationSettings;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UNUserNotificationCenter : NSObject
@property (nonatomic, weak, nullable) id<UNUserNotificationCenterDelegate> delegate;
@property (nonatomic, readonly) BOOL supportsContentExtensions;
+ (UNUserNotificationCenter *)currentNotificationCenter;
- (instancetype)init NS_UNAVAILABLE;
- (void)requestAuthorizationWithOptions:(UNAuthorizationOptions)options
                      completionHandler:(void (^)(BOOL granted, NSError *_Nullable error))completionHandler;
- (void)setNotificationCategories:(NSSet<UNNotificationCategory *> *)categories;
- (void)getNotificationCategoriesWithCompletionHandler:
    (void (^)(NSSet<UNNotificationCategory *> *categories))completionHandler;
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings *settings))completionHandler;
- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (void)getPendingNotificationRequestsWithCompletionHandler:
    (void (^)(NSArray<UNNotificationRequest *> *requests))completionHandler;
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString *> *)identifiers;
- (void)removeAllPendingNotificationRequests;
- (void)getDeliveredNotificationsWithCompletionHandler:
    (void (^)(NSArray<UNNotification *> *notifications))completionHandler;
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray<NSString *> *)identifiers;
- (void)removeAllDeliveredNotifications;
- (void)setBadgeCount:(NSInteger)newBadgeCount
    withCompletionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
@end
@protocol UNUserNotificationCenterDelegate <NSObject>
@optional
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions options))completionHandler;
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
    didReceiveNotificationResponse:(UNNotificationResponse *)response
             withCompletionHandler:(void (^)(void))completionHandler;
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
    openSettingsForNotification:(nullable UNNotification *)notification;
@end
@interface UNNotificationServiceExtension : NSObject
- (void)didReceiveNotificationRequest:(UNNotificationRequest *)request
                   withContentHandler:(void (^)(UNNotificationContent *contentToDeliver))contentHandler;
- (void)serviceExtensionTimeWillExpire;
@end
NS_ASSUME_NONNULL_END
#endif
