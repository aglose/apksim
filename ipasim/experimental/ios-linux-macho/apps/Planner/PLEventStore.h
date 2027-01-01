#import <Foundation/Foundation.h>
#import "PLEvent.h"

FOUNDATION_EXPORT NSNotificationName const PLEventStoreDidChangeNotification;

@interface PLEventStore : NSObject

@property (class, readonly, nonatomic) PLEventStore *defaultStore;
@property (readonly, nonatomic) NSCalendar *calendar;
@property (readonly, nonatomic) NSArray<PLEvent *> *events;

- (instancetype)initWithURL:(NSURL *)url;

/// Adds the event, or replaces the one with its identifier.
- (void)putEvent:(PLEvent *)event;
- (void)removeEvent:(PLEvent *)event;

- (NSArray<PLOccurrence *> *)occurrencesFrom:(NSDate *)from to:(NSDate *)to;
- (NSArray<PLOccurrence *> *)occurrencesOnDay:(NSDate *)day;

@end
