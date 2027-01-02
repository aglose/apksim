#ifndef APX_DATE_SKELETON_H
#define APX_DATE_SKELETON_H
#import "Format_Private.h"
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *APXPatternForTemplate(NSString *template_, NSLocale *_Nullable locale);
FOUNDATION_EXPORT char APXPreferredHour(NSLocale *locale);  // h H K k
// Formats a reference time by a pattern, with a formatter's locale, zone, calendar and symbols; nil for an invalid
// pattern.
@interface NSDateFormatter (APXPattern)
- (nullable NSString *)apx_string:(NSTimeInterval)reference pattern:(NSString *)pattern;
@end
NS_ASSUME_NONNULL_END
#endif
