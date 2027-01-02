#import "PLEventStore.h"
#import "PLReminderScheduler.h"

NSNotificationName const PLEventStoreDidChangeNotification = @"PLEventStoreDidChange";

@implementation PLEventStore {
    NSURL *_url;
    NSMutableDictionary<NSString *, PLEvent *> *_eventsByIdentifier;
}

+ (PLEventStore *)defaultStore
{
    static PLEventStore *store;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
        NSURL *folder = [library URLByAppendingPathComponent:@"Planner" isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
        store = [[self alloc] initWithURL:[folder URLByAppendingPathComponent:@"events.plist"]];
    });
    return store;
}

- (instancetype)initWithURL:(NSURL *)url
{
    if (self = [super init]) {
        _url = url;
        _calendar = NSCalendar.currentCalendar;
        _eventsByIdentifier = [NSMutableDictionary dictionary];
        [self load];
    }
    return self;
}

- (NSArray<PLEvent *> *)events
{
    return _eventsByIdentifier.allValues;
}

- (void)load
{
    NSData *data = [NSData dataWithContentsOfURL:_url];
    if (data == nil) return;
    NSError *error;
    NSPropertyListFormat format;
    NSArray *list = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:&format error:&error];
    if (![list isKindOfClass:NSArray.class]) {
        NSLog(@"Planner: events are not readable: %@", error);
        return;
    }
    for (NSDictionary *item in list) {
        PLEvent *event = [PLEvent eventFromPropertyList:item];
        if (event) _eventsByIdentifier[event.identifier] = event;
    }
}

- (void)save
{
    NSArray *sorted = [self.events sortedArrayUsingDescriptors:@[
        [NSSortDescriptor sortDescriptorWithKey:@"start" ascending:YES],
        [NSSortDescriptor sortDescriptorWithKey:@"identifier" ascending:YES],
    ]];
    NSError *error;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:[sorted valueForKey:@"propertyList"]
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:&error];
    if (![data writeToURL:_url options:NSDataWritingAtomic error:&error]) NSLog(@"Planner: cannot save: %@", error);
    [NSNotificationCenter.defaultCenter postNotificationName:PLEventStoreDidChangeNotification object:self];
}

- (void)putEvent:(PLEvent *)event
{
    _eventsByIdentifier[event.identifier] = [event copy];
    [PLReminderScheduler.sharedScheduler scheduleReminderForEvent:event calendar:self.calendar];
    [self save];
}

- (void)removeEvent:(PLEvent *)event
{
    [_eventsByIdentifier removeObjectForKey:event.identifier];
    [PLReminderScheduler.sharedScheduler cancelReminderForEvent:event];
    [self save];
}

- (NSArray<PLOccurrence *> *)occurrencesFrom:(NSDate *)from to:(NSDate *)to
{
    NSMutableArray<PLOccurrence *> *occurrences = [NSMutableArray array];
    [_eventsByIdentifier enumerateKeysAndObjectsUsingBlock:^(NSString *identifier, PLEvent *event, BOOL *stop) {
        for (NSDate *start in [event startsFrom:from to:to calendar:self->_calendar]) {
            [occurrences addObject:[[PLOccurrence alloc] initWithEvent:event start:start]];
        }
    }];
    [occurrences sortUsingComparator:^NSComparisonResult(PLOccurrence *a, PLOccurrence *b) {
        NSComparisonResult order = [a.start compare:b.start];
        return order != NSOrderedSame ? order : [a.event.title localizedCaseInsensitiveCompare:b.event.title];
    }];
    return occurrences;
}

- (NSArray<PLOccurrence *> *)occurrencesOnDay:(NSDate *)day
{
    NSDate *start = [_calendar startOfDayForDate:day];
    return [self occurrencesFrom:start to:[_calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:start options:0]];
}

@end
