#ifndef APX_UILOCALNOTIFICATION_H
#define APX_UILOCALNOTIFICATION_H
#import <Foundation/Foundation.h>
#import <UIKit/UIUserNotificationSettings.h>
NS_ASSUME_NONNULL_BEGIN
@class CLRegion;
UIKIT_EXTERN NSString *const UILocalNotificationDefaultSoundName;
@interface UILocalNotification : NSObject <NSCopying, NSCoding>
@property(nonatomic, copy, nullable) NSDate *fireDate;
@property(nonatomic, copy, nullable) NSTimeZone *timeZone;
@property (nonatomic) NSCalendarUnit repeatInterval;
@property(nonatomic, copy, nullable) NSCalendar *repeatCalendar;
@property(nonatomic, copy, nullable) CLRegion *region;
@property (nonatomic) BOOL regionTriggersOnce;
@property(nonatomic, copy, nullable) NSString *alertBody;
@property(nonatomic, copy, nullable) NSString *alertAction;
@property(nonatomic, copy, nullable) NSString *alertLaunchImage;
@property(nonatomic, copy, nullable) NSString *alertTitle;
@property(nonatomic, copy, nullable) NSString *soundName;
@property(nonatomic, copy, nullable) NSString *category;
@property (nonatomic) BOOL hasAction;
@property (nonatomic) NSInteger applicationIconBadgeNumber;
@property(nonatomic, copy, nullable) NSDictionary *userInfo;
@end
@interface UIApplication (UILocalNotifications)
- (void)presentLocalNotificationNow:(UILocalNotification *)notification;
- (void)scheduleLocalNotification:(UILocalNotification *)notification;
- (void)cancelLocalNotification:(UILocalNotification *)notification;
- (void)cancelAllLocalNotifications;
@property(nonatomic, copy, nullable) NSArray<UILocalNotification *> *scheduledLocalNotifications;
@end
NS_ASSUME_NONNULL_END
#endif
