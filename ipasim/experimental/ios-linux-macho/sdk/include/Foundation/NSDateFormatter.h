#ifndef APX_NSDATEFORMATTER_H
#define APX_NSDATEFORMATTER_H
#include <Foundation/NSCalendar.h>
#include <Foundation/NSFormatter.h>
#include <Foundation/NSLocale.h>
#include <Foundation/NSTimeZone.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, NSDateFormatterStyle) {
  NSDateFormatterNoStyle,
  NSDateFormatterShortStyle,
  NSDateFormatterMediumStyle,
  NSDateFormatterLongStyle,
  NSDateFormatterFullStyle
};
typedef NS_ENUM(NSUInteger, NSDateFormatterBehavior) {
  NSDateFormatterBehaviorDefault = 0,
  NSDateFormatterBehavior10_4 = 1040,
};
@interface NSDateFormatter : NSFormatter
@property NSFormattingContext formattingContext;
- (BOOL)getObjectValue:(out id _Nullable *_Nullable)obj
             forString:(NSString *)string
                 range:(inout nullable NSRange *)rangep
                 error:(out NSError **)error;
- (NSString *)stringFromDate:(NSDate *)date;
- (nullable NSDate *)dateFromString:(NSString *)string;
+ (NSString *)localizedStringFromDate:(NSDate *)date
                            dateStyle:(NSDateFormatterStyle)dstyle
                            timeStyle:(NSDateFormatterStyle)tstyle;
+ (nullable NSString *)dateFormatFromTemplate:(NSString *)tmplate options:(NSUInteger)opts locale:(nullable NSLocale *)locale;
@property(class) NSDateFormatterBehavior defaultFormatterBehavior;
- (void)setLocalizedDateFormatFromTemplate:(NSString *)dateFormatTemplate;
@property(null_resettable, copy) NSString *dateFormat;
@property NSDateFormatterStyle dateStyle;
@property NSDateFormatterStyle timeStyle;
@property(null_resettable, copy) NSLocale *locale;
@property BOOL generatesCalendarDates;
@property NSDateFormatterBehavior formatterBehavior;
@property(null_resettable, copy) NSTimeZone *timeZone;
@property(null_resettable, copy) NSCalendar *calendar;
@property(getter=isLenient) BOOL lenient;
@property(nullable, copy) NSDate *twoDigitStartDate;
@property(nullable, copy) NSDate *defaultDate;
@property(null_resettable, copy) NSArray<NSString *> *eraSymbols;
@property(null_resettable, copy) NSArray<NSString *> *monthSymbols;
@property(null_resettable, copy) NSArray<NSString *> *shortMonthSymbols;
@property(null_resettable, copy) NSArray<NSString *> *weekdaySymbols;
@property(null_resettable, copy) NSArray<NSString *> *shortWeekdaySymbols;
@property(null_resettable, copy) NSArray<NSString *> *veryShortMonthSymbols;
@property(null_resettable, copy) NSArray<NSString *> *veryShortWeekdaySymbols;
@property(null_resettable, copy) NSArray<NSString *> *standaloneMonthSymbols;
@property(null_resettable, copy) NSArray<NSString *> *shortStandaloneMonthSymbols;
@property(null_resettable, copy) NSArray<NSString *> *veryShortStandaloneMonthSymbols;
@property(null_resettable, copy) NSArray<NSString *> *standaloneWeekdaySymbols;
@property(null_resettable, copy) NSArray<NSString *> *shortStandaloneWeekdaySymbols;
@property(null_resettable, copy) NSArray<NSString *> *veryShortStandaloneWeekdaySymbols;
@property(null_resettable, copy) NSArray<NSString *> *longEraSymbols;
@property(null_resettable, copy) NSArray<NSString *> *quarterSymbols;
@property(null_resettable, copy) NSArray<NSString *> *shortQuarterSymbols;
@property(null_resettable, copy) NSArray<NSString *> *standaloneQuarterSymbols;
@property(null_resettable, copy) NSArray<NSString *> *shortStandaloneQuarterSymbols;
@property(null_resettable, copy) NSString *AMSymbol;
@property(null_resettable, copy) NSString *PMSymbol;
@property BOOL doesRelativeDateFormatting;
@end
NS_ASSUME_NONNULL_END
#endif
