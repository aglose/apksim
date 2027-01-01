#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, PLRepeat) {
    PLRepeatNever,
    PLRepeatDaily,
    PLRepeatWeekly,
    PLRepeatMonthly,
    PLRepeatYearly,
};

/// Minutes before the start; PLReminderNone for no reminder.
typedef NS_ENUM(NSInteger, PLReminder) {
    PLReminderNone = -1,
    PLReminderAtStart = 0,
    PLReminderTenMinutes = 10,
    PLReminderHour = 60,
    PLReminderDay = 1440,
};

FOUNDATION_EXPORT NSString *PLRepeatName(PLRepeat repeat);
FOUNDATION_EXPORT NSString *PLReminderName(PLReminder reminder);

@interface PLEvent : NSObject <NSCopying>

@property (copy, nonatomic) NSString *identifier;
@property (copy, nonatomic) NSString *title;
@property (strong, nonatomic) NSDate *start;
@property (assign, nonatomic) NSInteger minutes;
@property (assign, nonatomic, getter=isAllDay) BOOL allDay;
@property (assign, nonatomic) PLRepeat repeat;
@property (assign, nonatomic) PLReminder reminder;

+ (instancetype)eventWithTitle:(NSString *)title start:(NSDate *)start minutes:(NSInteger)minutes;
+ (instancetype)eventFromPropertyList:(NSDictionary<NSString *, id> *)plist;
- (NSDictionary<NSString *, id> *)propertyList;

/// The starts in [from, to), in order.
- (NSArray<NSDate *> *)startsFrom:(NSDate *)from to:(NSDate *)to calendar:(NSCalendar *)calendar;

@end

/// One appearance of an event, which repeats or not.
@interface PLOccurrence : NSObject

@property (readonly, nonatomic) PLEvent *event;
@property (readonly, nonatomic) NSDate *start;
@property (readonly, nonatomic) NSDate *end;
@property (readonly, nonatomic) NSString *timeText;

- (instancetype)initWithEvent:(PLEvent *)event start:(NSDate *)start;

@end
