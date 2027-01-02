#ifndef APX_NSDATEINTERVALFORMATTER_H
#define APX_NSDATEINTERVALFORMATTER_H
#include <Foundation/NSCalendar.h>
#include <Foundation/NSDate.h>
#include <Foundation/NSFormatter.h>
@class NSLocale, NSTimeZone;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, NSDateIntervalFormatterStyle) {
  NSDateIntervalFormatterNoStyle = 0,
  NSDateIntervalFormatterShortStyle = 1,
  NSDateIntervalFormatterMediumStyle = 2,
  NSDateIntervalFormatterLongStyle = 3,
  NSDateIntervalFormatterFullStyle = 4
};
@interface NSDateIntervalFormatter : NSFormatter
@property(null_resettable, copy) NSLocale *locale;
@property(null_resettable, copy) NSCalendar *calendar;
@property(null_resettable, copy) NSTimeZone *timeZone;
@property(null_resettable, copy) NSString *dateTemplate;
@property NSDateIntervalFormatterStyle dateStyle;
@property NSDateIntervalFormatterStyle timeStyle;
- (NSString *)stringFromDate:(NSDate *)fromDate toDate:(NSDate *)toDate;
- (nullable NSString *)stringFromDateInterval:(NSDateInterval *)dateInterval;
@end
NS_ASSUME_NONNULL_END
#endif
