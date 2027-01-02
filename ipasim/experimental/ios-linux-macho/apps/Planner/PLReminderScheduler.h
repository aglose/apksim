#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>

@class PLEvent;

FOUNDATION_EXPORT NSNotificationName const PLRemindersDidChangeNotification;

/// Keeps one local notification per event that has a reminder. The event's identifier is the request's.
@interface PLReminderScheduler : NSObject

@property (class, readonly, nonatomic) PLReminderScheduler *sharedScheduler;

- (void)scheduleReminderForEvent:(PLEvent *)event calendar:(NSCalendar *)calendar;
- (void)cancelReminderForEvent:(PLEvent *)event;

/// Calls back on the main queue. `allowed` is NO when the user has refused notifications.
- (void)fetchPending:(void (^)(NSArray<UNNotificationRequest *> *requests, BOOL allowed))completion;

@end
