#import "PLReminderScheduler.h"
#import "PLEvent.h"

NSNotificationName const PLRemindersDidChangeNotification = @"PLRemindersDidChange";

@implementation PLReminderScheduler

+ (PLReminderScheduler *)sharedScheduler
{
    static PLReminderScheduler *scheduler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ scheduler = [self new]; });
    return scheduler;
}

- (void)postChange
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:PLRemindersDidChangeNotification object:self];
    });
}

/// Which parts of the date the trigger has to match: fewer for an event that repeats.
- (NSDateComponents *)componentsForEvent:(PLEvent *)event calendar:(NSCalendar *)calendar
{
    NSCalendarUnit units = NSCalendarUnitHour | NSCalendarUnitMinute;
    switch (event.repeat) {
        case PLRepeatNever: units |= NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay; break;
        case PLRepeatDaily: break;
        case PLRepeatWeekly: units |= NSCalendarUnitWeekday; break;
        case PLRepeatMonthly: units |= NSCalendarUnitDay; break;
        case PLRepeatYearly: units |= NSCalendarUnitMonth | NSCalendarUnitDay; break;
    }
    NSDate *fire = [calendar dateByAddingUnit:NSCalendarUnitMinute value:-event.reminder toDate:event.start options:0];
    return [calendar components:units fromDate:fire];
}

- (void)addRequestForEvent:(PLEvent *)event calendar:(NSCalendar *)calendar
{
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = event.title;
    content.body = [[PLOccurrence alloc] initWithEvent:event start:event.start].timeText;
    content.sound = UNNotificationSound.defaultSound;
    content.userInfo = @{ @"event" : event.identifier };
    content.categoryIdentifier = @"event";

    UNCalendarNotificationTrigger *trigger =
        [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:[self componentsForEvent:event calendar:calendar]
                                                                 repeats:event.repeat != PLRepeatNever];
    if (trigger.nextTriggerDate == nil) return;  // it is in the past

    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:event.identifier content:content trigger:trigger];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:^(NSError *error) {
        if (error) NSLog(@"Planner: no reminder: %@", error);
        [self postChange];
    }];
}

- (void)scheduleReminderForEvent:(PLEvent *)event calendar:(NSCalendar *)calendar
{
    [self cancelReminderForEvent:event];
    if (event.reminder == PLReminderNone) return;

    PLEvent *copy = [event copy];
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        if (settings.authorizationStatus == UNAuthorizationStatusAuthorized) {
            [self addRequestForEvent:copy calendar:calendar];
        } else if (settings.authorizationStatus == UNAuthorizationStatusNotDetermined) {
            UNAuthorizationOptions options = UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge;
            [center requestAuthorizationWithOptions:options completionHandler:^(BOOL granted, NSError *error) {
                if (granted) [self addRequestForEvent:copy calendar:calendar];
                else [self postChange];
            }];
        }
    }];
}

- (void)cancelReminderForEvent:(PLEvent *)event
{
    [UNUserNotificationCenter.currentNotificationCenter removePendingNotificationRequestsWithIdentifiers:@[ event.identifier ]];
    [self postChange];
}

- (void)fetchPending:(void (^)(NSArray<UNNotificationRequest *> *, BOOL))completion
{
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        BOOL allowed = settings.authorizationStatus != UNAuthorizationStatusDenied;
        [center getPendingNotificationRequestsWithCompletionHandler:^(NSArray<UNNotificationRequest *> *requests) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(requests, allowed); });
        }];
    }];
}

@end
