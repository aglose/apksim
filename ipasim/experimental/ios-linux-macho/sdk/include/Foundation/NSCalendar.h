#ifndef APX_NSCALENDAR_H
#define APX_NSCALENDAR_H
#include <Foundation/NSDate.h>
#include <Foundation/NSNotification.h>
#include <Foundation/NSRange.h>
@class NSDateComponents, NSLocale, NSTimeZone, NSString, NSArray<ObjectType>;
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSCalendarIdentifier NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSCalendar.Identifier);
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierGregorian, NSCalendarIdentifierBuddhist,
    NSCalendarIdentifierChinese, NSCalendarIdentifierHebrew, NSCalendarIdentifierISO8601, NSCalendarIdentifierIslamic,
    NSCalendarIdentifierJapanese, NSCalendarIdentifierPersian, NSCalendarIdentifierCoptic,
    NSCalendarIdentifierEthiopicAmeteMihret, NSCalendarIdentifierEthiopicAmeteAlem, NSCalendarIdentifierIndian,
    NSCalendarIdentifierIslamicCivil, NSCalendarIdentifierRepublicOfChina, NSCalendarIdentifierIslamicTabular,
    NSCalendarIdentifierIslamicUmmAlQura;
#define NSGregorianCalendar NSCalendarIdentifierGregorian
#define APX_OLD_UNIT NS_SWIFT_UNAVAILABLE("use the shorter names")
typedef NS_OPTIONS(NSUInteger, NSCalendarUnit) {
  NSCalendarUnitEra = 1UL << 1,
  NSCalendarUnitYear = 1UL << 2,
  NSCalendarUnitMonth = 1UL << 3,
  NSCalendarUnitDay = 1UL << 4,
  NSCalendarUnitHour = 1UL << 5,
  NSCalendarUnitMinute = 1UL << 6,
  NSCalendarUnitSecond = 1UL << 7,
  NSCalendarUnitWeekday = 1UL << 9,
  NSCalendarUnitWeekdayOrdinal = 1UL << 10,
  NSCalendarUnitQuarter = 1UL << 11,
  NSCalendarUnitWeekOfMonth = 1UL << 12,
  NSCalendarUnitWeekOfYear = 1UL << 13,
  NSCalendarUnitYearForWeekOfYear = 1UL << 14,
  NSCalendarUnitNanosecond = 1UL << 15,
  NSCalendarUnitDayOfYear = 1UL << 16,
  NSCalendarUnitCalendar = 1UL << 20,
  NSCalendarUnitTimeZone = 1UL << 21,
  NSYearCalendarUnit APX_OLD_UNIT = NSCalendarUnitYear,
  NSMonthCalendarUnit APX_OLD_UNIT = NSCalendarUnitMonth,
  NSDayCalendarUnit APX_OLD_UNIT = NSCalendarUnitDay,
  NSHourCalendarUnit APX_OLD_UNIT = NSCalendarUnitHour,
  NSMinuteCalendarUnit APX_OLD_UNIT = NSCalendarUnitMinute,
  NSSecondCalendarUnit APX_OLD_UNIT = NSCalendarUnitSecond,
  NSWeekdayCalendarUnit APX_OLD_UNIT = NSCalendarUnitWeekday,
  NSWeekCalendarUnit APX_OLD_UNIT = 1UL << 8,
  NSWeekdayOrdinalCalendarUnit APX_OLD_UNIT = NSCalendarUnitWeekdayOrdinal,
  NSEraCalendarUnit APX_OLD_UNIT = NSCalendarUnitEra,
  NSCalendarCalendarUnit APX_OLD_UNIT = NSCalendarUnitCalendar,
  NSTimeZoneCalendarUnit APX_OLD_UNIT = NSCalendarUnitTimeZone,
};
typedef NS_OPTIONS(NSUInteger, NSCalendarOptions) {
  NSCalendarWrapComponents = (1UL << 0),
  NSCalendarMatchStrictly = (1ULL << 1),
  NSCalendarSearchBackwards = (1ULL << 2),
  NSCalendarMatchPreviousTimePreservingSmallerUnits = (1ULL << 8),
  NSCalendarMatchNextTimePreservingSmallerUnits = (1ULL << 9),
  NSCalendarMatchNextTime = (1ULL << 10),
  NSCalendarMatchFirst = (1ULL << 12),
  NSCalendarMatchLast = (1ULL << 13)
};
NS_ENUM(NSInteger) { NSDateComponentUndefined = NSIntegerMax, NSUndefinedDateComponent = NSDateComponentUndefined };

@interface NSCalendar : NSObject <NSCopying, NSSecureCoding>
@property(class, readonly, copy) NSCalendar *currentCalendar;
@property(class, readonly, strong) NSCalendar *autoupdatingCurrentCalendar;
+ (nullable NSCalendar *)calendarWithIdentifier:(NSCalendarIdentifier)calendarIdentifierConstant;
- (instancetype)init NS_UNAVAILABLE;
- (nullable id)initWithCalendarIdentifier:(NSCalendarIdentifier)ident NS_DESIGNATED_INITIALIZER;
@property(readonly, copy) NSCalendarIdentifier calendarIdentifier;
@property(nullable, copy) NSLocale *locale;
@property(copy) NSTimeZone *timeZone;
@property NSUInteger firstWeekday;
@property NSUInteger minimumDaysInFirstWeek;
@property(readonly, copy) NSArray<NSString *> *eraSymbols;
@property(readonly, copy) NSArray<NSString *> *longEraSymbols;
@property(readonly, copy) NSArray<NSString *> *monthSymbols;
@property(readonly, copy) NSArray<NSString *> *shortMonthSymbols;
@property(readonly, copy) NSArray<NSString *> *veryShortMonthSymbols;
@property(readonly, copy) NSArray<NSString *> *standaloneMonthSymbols;
@property(readonly, copy) NSArray<NSString *> *shortStandaloneMonthSymbols;
@property(readonly, copy) NSArray<NSString *> *veryShortStandaloneMonthSymbols;
@property(readonly, copy) NSArray<NSString *> *weekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *shortWeekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *veryShortWeekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *standaloneWeekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *shortStandaloneWeekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *veryShortStandaloneWeekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *quarterSymbols;
@property(readonly, copy) NSArray<NSString *> *shortQuarterSymbols;
@property(readonly, copy) NSArray<NSString *> *standaloneQuarterSymbols;
@property(readonly, copy) NSArray<NSString *> *shortStandaloneQuarterSymbols;
@property(readonly, copy) NSString *AMSymbol;
@property(readonly, copy) NSString *PMSymbol;
- (NSRange)minimumRangeOfUnit:(NSCalendarUnit)unit;
- (NSRange)maximumRangeOfUnit:(NSCalendarUnit)unit;
- (NSRange)rangeOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date;
- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date;
- (BOOL)rangeOfUnit:(NSCalendarUnit)unit
          startDate:(NSDate *_Nullable *_Nullable)datep
           interval:(nullable NSTimeInterval *)tip
            forDate:(NSDate *)date;
- (nullable NSDate *)dateFromComponents:(NSDateComponents *)comps;
- (NSDateComponents *)components:(NSCalendarUnit)unitFlags fromDate:(NSDate *)date;
- (nullable NSDate *)dateByAddingComponents:(NSDateComponents *)comps
                                     toDate:(NSDate *)date
                                    options:(NSCalendarOptions)opts;
- (NSDateComponents *)components:(NSCalendarUnit)unitFlags
                        fromDate:(NSDate *)startingDate
                          toDate:(NSDate *)resultDate
                         options:(NSCalendarOptions)opts;
- (void)getEra:(nullable NSInteger *)eraValuePointer
          year:(nullable NSInteger *)yearValuePointer
         month:(nullable NSInteger *)monthValuePointer
           day:(nullable NSInteger *)dayValuePointer
      fromDate:(NSDate *)date;
- (void)getEra:(nullable NSInteger *)eraValuePointer
    yearForWeekOfYear:(nullable NSInteger *)yearValuePointer
           weekOfYear:(nullable NSInteger *)weekValuePointer
              weekday:(nullable NSInteger *)weekdayValuePointer
             fromDate:(NSDate *)date;
- (void)getHour:(nullable NSInteger *)hourValuePointer
         minute:(nullable NSInteger *)minuteValuePointer
         second:(nullable NSInteger *)secondValuePointer
     nanosecond:(nullable NSInteger *)nanosecondValuePointer
       fromDate:(NSDate *)date;
- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date;
- (nullable NSDate *)dateWithEra:(NSInteger)eraValue
                            year:(NSInteger)yearValue
                           month:(NSInteger)monthValue
                             day:(NSInteger)dayValue
                            hour:(NSInteger)hourValue
                          minute:(NSInteger)minuteValue
                          second:(NSInteger)secondValue
                      nanosecond:(NSInteger)nanosecondValue;
- (nullable NSDate *)dateWithEra:(NSInteger)eraValue
               yearForWeekOfYear:(NSInteger)yearValue
                      weekOfYear:(NSInteger)weekValue
                         weekday:(NSInteger)weekdayValue
                            hour:(NSInteger)hourValue
                          minute:(NSInteger)minuteValue
                          second:(NSInteger)secondValue
                      nanosecond:(NSInteger)nanosecondValue;
- (NSDate *)startOfDayForDate:(NSDate *)date;
- (NSDateComponents *)componentsInTimeZone:(NSTimeZone *)timezone fromDate:(NSDate *)date;
- (NSComparisonResult)compareDate:(NSDate *)date1 toDate:(NSDate *)date2 toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date1 equalToDate:(NSDate *)date2 toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date1 inSameDayAsDate:(NSDate *)date2;
- (BOOL)isDateInToday:(NSDate *)date;
- (BOOL)isDateInYesterday:(NSDate *)date;
- (BOOL)isDateInTomorrow:(NSDate *)date;
- (BOOL)isDateInWeekend:(NSDate *)date;
- (BOOL)rangeOfWeekendStartDate:(NSDate *_Nullable *_Nullable)datep
                       interval:(nullable NSTimeInterval *)tip
                 containingDate:(NSDate *)date;
- (BOOL)nextWeekendStartDate:(NSDate *_Nullable *_Nullable)datep
                    interval:(nullable NSTimeInterval *)tip
                     options:(NSCalendarOptions)options
                   afterDate:(NSDate *)date;
- (NSDateComponents *)components:(NSCalendarUnit)unitFlags
              fromDateComponents:(NSDateComponents *)startingDateComp
                toDateComponents:(NSDateComponents *)resultDateComp
                         options:(NSCalendarOptions)options;
- (nullable NSDate *)dateByAddingUnit:(NSCalendarUnit)unit
                                value:(NSInteger)value
                               toDate:(NSDate *)date
                              options:(NSCalendarOptions)options;
- (void)enumerateDatesStartingAfterDate:(NSDate *)start
                     matchingComponents:(NSDateComponents *)comps
                                options:(NSCalendarOptions)opts
                             usingBlock:(void(NS_NOESCAPE ^)(NSDate *_Nullable date, BOOL exactMatch, BOOL *stop))block;
- (nullable NSDate *)nextDateAfterDate:(NSDate *)date
                    matchingComponents:(NSDateComponents *)comps
                               options:(NSCalendarOptions)options;
- (nullable NSDate *)nextDateAfterDate:(NSDate *)date
                          matchingUnit:(NSCalendarUnit)unit
                                 value:(NSInteger)value
                               options:(NSCalendarOptions)options;
- (nullable NSDate *)nextDateAfterDate:(NSDate *)date
                          matchingHour:(NSInteger)hourValue
                                minute:(NSInteger)minuteValue
                                second:(NSInteger)secondValue
                               options:(NSCalendarOptions)options;
- (nullable NSDate *)dateBySettingUnit:(NSCalendarUnit)unit
                                 value:(NSInteger)v
                                ofDate:(NSDate *)date
                               options:(NSCalendarOptions)opts;
- (nullable NSDate *)dateBySettingHour:(NSInteger)h
                                minute:(NSInteger)m
                                second:(NSInteger)s
                                ofDate:(NSDate *)date
                               options:(NSCalendarOptions)opts;
- (BOOL)date:(NSDate *)date matchesComponents:(NSDateComponents *)components;
@end
FOUNDATION_EXPORT NSNotificationName const NSCalendarDayChangedNotification;

@interface NSDateComponents : NSObject <NSCopying, NSSecureCoding>
@property(nullable, copy) NSCalendar *calendar;
@property(nullable, copy) NSTimeZone *timeZone;
@property NSInteger era;
@property NSInteger year;
@property NSInteger month;
@property NSInteger day;
@property NSInteger hour;
@property NSInteger minute;
@property NSInteger second;
@property NSInteger nanosecond;
@property NSInteger weekday;
@property NSInteger weekdayOrdinal;
@property NSInteger quarter;
@property NSInteger weekOfMonth;
@property NSInteger weekOfYear;
@property NSInteger dayOfYear;
@property NSInteger yearForWeekOfYear;
@property(getter=isLeapMonth) BOOL leapMonth;
@property(getter=isRepeatedDay) BOOL repeatedDay;
@property(nullable, readonly, copy) NSDate *date;
- (NSInteger)week;
- (void)setWeek:(NSInteger)v;
- (void)setValue:(NSInteger)value forComponent:(NSCalendarUnit)unit;
- (NSInteger)valueForComponent:(NSCalendarUnit)unit;
@property(getter=isValidDate, readonly) BOOL validDate;
- (BOOL)isValidDateInCalendar:(NSCalendar *)calendar;
@end
NS_ASSUME_NONNULL_END
#endif
