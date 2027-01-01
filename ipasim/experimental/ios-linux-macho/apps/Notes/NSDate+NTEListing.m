#import "NSDate+NTEListing.h"

@implementation NSDate (NTEListing)

- (NSString *)nte_listDescription {
    static NSDateFormatter *timeFormatter, *dayFormatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        timeFormatter = [[NSDateFormatter alloc] init];
        timeFormatter.dateStyle = NSDateFormatterNoStyle;
        timeFormatter.timeStyle = NSDateFormatterShortStyle;
        dayFormatter = [[NSDateFormatter alloc] init];
        dayFormatter.dateStyle = NSDateFormatterShortStyle;
        dayFormatter.timeStyle = NSDateFormatterNoStyle;
        dayFormatter.doesRelativeDateFormatting = YES;
    });
    BOOL today = [[NSCalendar currentCalendar] isDateInToday:self];
    return [today ? timeFormatter : dayFormatter stringFromDate:self];
}

- (NSString *)nte_fullDescription {
    return [NSDateFormatter localizedStringFromDate:self dateStyle:NSDateFormatterLongStyle timeStyle:NSDateFormatterShortStyle];
}

@end
