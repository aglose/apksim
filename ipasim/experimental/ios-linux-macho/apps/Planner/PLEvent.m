#import "PLEvent.h"

NSString *PLRepeatName(PLRepeat repeat)
{
    switch (repeat) {
        case PLRepeatNever: return @"Never";
        case PLRepeatDaily: return @"Every Day";
        case PLRepeatWeekly: return @"Every Week";
        case PLRepeatMonthly: return @"Every Month";
        case PLRepeatYearly: return @"Every Year";
    }
    return nil;
}

NSString *PLReminderName(PLReminder reminder)
{
    switch (reminder) {
        case PLReminderNone: return @"None";
        case PLReminderAtStart: return @"At time of event";
        case PLReminderTenMinutes: return @"10 minutes before";
        case PLReminderHour: return @"1 hour before";
        case PLReminderDay: return @"1 day before";
    }
    return nil;
}

static NSCalendarUnit PLUnitForRepeat(PLRepeat repeat)
{
    switch (repeat) {
        case PLRepeatDaily: return NSCalendarUnitDay;
        case PLRepeatWeekly: return NSCalendarUnitWeekOfYear;
        case PLRepeatMonthly: return NSCalendarUnitMonth;
        case PLRepeatYearly: return NSCalendarUnitYear;
        case PLRepeatNever: break;
    }
    return 0;
}

@implementation PLEvent

+ (instancetype)eventWithTitle:(NSString *)title start:(NSDate *)start minutes:(NSInteger)minutes
{
    PLEvent *event = [self new];
    event.title = title;
    event.start = start;
    event.minutes = minutes;
    return event;
}

- (instancetype)init
{
    if (self = [super init]) {
        _identifier = NSUUID.UUID.UUIDString;
        _title = @"";
        _start = NSDate.date;
        _minutes = 60;
        _reminder = PLReminderNone;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    PLEvent *copy = [[self.class allocWithZone:zone] init];
    for (NSString *key in @[ @"identifier", @"title", @"start", @"minutes", @"allDay", @"repeat", @"reminder" ]) {
        [copy setValue:[self valueForKey:key] forKey:key];
    }
    return copy;
}

#pragma mark - Property list

- (NSDictionary<NSString *, id> *)propertyList
{
    return [self dictionaryWithValuesForKeys:@[ @"identifier", @"title", @"start", @"minutes", @"allDay", @"repeat", @"reminder" ]];
}

+ (instancetype)eventFromPropertyList:(NSDictionary<NSString *, id> *)plist
{
    if (![plist[@"start"] isKindOfClass:NSDate.class] || ![plist[@"title"] isKindOfClass:NSString.class]) return nil;
    PLEvent *event = [self new];
    [event setValuesForKeysWithDictionary:plist];
    return event;
}

/// A newer version may have written more than this one knows.
- (void)setValue:(id)value forUndefinedKey:(NSString *)key
{
    NSLog(@"Planner: ignored %@", key);
}

#pragma mark - Repeating

- (NSArray<NSDate *> *)startsFrom:(NSDate *)from to:(NSDate *)to calendar:(NSCalendar *)calendar
{
    if (self.repeat == PLRepeatNever) {
        BOOL inside = [self.start compare:from] != NSOrderedAscending && [self.start compare:to] == NSOrderedAscending;
        return inside ? @[ self.start ] : @[];
    }

    NSCalendarUnit unit = PLUnitForRepeat(self.repeat);
    NSInteger index = 0;
    if ([self.start compare:from] == NSOrderedAscending) {
        // One step early: the difference rounds down, and a month may be cut short.
        index = MAX(0, [[calendar components:unit fromDate:self.start toDate:from options:0] valueForComponent:unit] - 1);
    }
    NSMutableArray<NSDate *> *starts = [NSMutableArray array];
    for (;; index++) {
        // Always counted from the first start: the 31st stays the 31st after a shorter month.
        NSDate *date = [calendar dateByAddingUnit:unit value:index toDate:self.start options:0];
        if (date == nil || [date compare:to] != NSOrderedAscending) break;
        if ([date compare:from] != NSOrderedAscending) [starts addObject:date];
    }
    return starts;
}

@end

@implementation PLOccurrence

- (instancetype)initWithEvent:(PLEvent *)event start:(NSDate *)start
{
    if (self = [super init]) {
        _event = event;
        _start = start;
        _end = [start dateByAddingTimeInterval:event.minutes * 60.0];
    }
    return self;
}

- (NSString *)timeText
{
    if (self.event.allDay) return @"All day";
    static NSDateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSDateFormatter new];
        formatter.dateStyle = NSDateFormatterNoStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
    });
    return [NSString stringWithFormat:@"%@ – %@", [formatter stringFromDate:self.start], [formatter stringFromDate:self.end]];
}

- (BOOL)isEqual:(id)object
{
    if (![object isKindOfClass:PLOccurrence.class]) return NO;
    PLOccurrence *other = object;
    return [self.event.identifier isEqualToString:other.event.identifier] && [self.start isEqualToDate:other.start];
}

- (NSUInteger)hash
{
    return self.event.identifier.hash ^ self.start.hash;
}

@end
