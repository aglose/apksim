// What EventKit's store and its rules share.
#import <EventKit/EventKit.h>

@interface EKRecurrenceRule ()
- (NSDictionary *)_apxRecord;  // of a property list
+ (EKRecurrenceRule *)_apxOf:(NSDictionary *)record;  // nil: it is none
- (EKRecurrenceRule *)_apxEndingWith:(EKRecurrenceEnd *)end;  // the same with another end
@end

@interface EKStructuredLocation ()
- (NSDictionary *)_apxRecord;
+ (EKStructuredLocation *)_apxOf:(NSDictionary *)record;
@end

// The dates on which what begins at `first` takes place, in order, `first` as the first of them, as RFC 5545 has it for the rules of iCalendar. Days are
// counted in `zone`, whose clock says the same at each. Begins with the first one that is not before `from` (nil: `first`) and ends at `to`, at the
// rule's end or when the block gives NO; `index` counts from 0 at `first`, also those before `from`.
void ApxOccurrences(EKRecurrenceRule *rule, NSDate *first, NSTimeZone *zone, NSDate *from, NSDate *to, BOOL (^each)(NSDate *date, NSUInteger index));
