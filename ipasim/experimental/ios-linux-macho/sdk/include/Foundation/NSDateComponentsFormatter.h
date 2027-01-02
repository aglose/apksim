#ifndef APX_NSDATECOMPONENTSFORMATTER_H
#define APX_NSDATECOMPONENTSFORMATTER_H
#include <Foundation/NSCalendar.h>
#include <Foundation/NSFormatter.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSDateComponentsFormatterUnitsStyle) {
  NSDateComponentsFormatterUnitsStylePositional = 0,
  NSDateComponentsFormatterUnitsStyleAbbreviated,
  NSDateComponentsFormatterUnitsStyleShort,
  NSDateComponentsFormatterUnitsStyleFull,
  NSDateComponentsFormatterUnitsStyleSpellOut,
  NSDateComponentsFormatterUnitsStyleBrief
};
typedef NS_OPTIONS(NSUInteger, NSDateComponentsFormatterZeroFormattingBehavior) {
  NSDateComponentsFormatterZeroFormattingBehaviorNone = (0),
  NSDateComponentsFormatterZeroFormattingBehaviorDefault = (1 << 0),
  NSDateComponentsFormatterZeroFormattingBehaviorDropLeading = (1 << 1),
  NSDateComponentsFormatterZeroFormattingBehaviorDropMiddle = (1 << 2),
  NSDateComponentsFormatterZeroFormattingBehaviorDropTrailing = (1 << 3),
  NSDateComponentsFormatterZeroFormattingBehaviorDropAll =
      (NSDateComponentsFormatterZeroFormattingBehaviorDropLeading |
       NSDateComponentsFormatterZeroFormattingBehaviorDropMiddle |
       NSDateComponentsFormatterZeroFormattingBehaviorDropTrailing),
  NSDateComponentsFormatterZeroFormattingBehaviorPad = (1 << 16),
};
@interface NSDateComponentsFormatter : NSFormatter
- (nullable NSString *)stringFromDateComponents:(NSDateComponents *)components;
- (nullable NSString *)stringFromDate:(NSDate *)startDate toDate:(NSDate *)endDate;
- (nullable NSString *)stringFromTimeInterval:(NSTimeInterval)ti;
+ (nullable NSString *)localizedStringFromDateComponents:(NSDateComponents *)components
                                              unitsStyle:(NSDateComponentsFormatterUnitsStyle)unitsStyle;
@property NSDateComponentsFormatterUnitsStyle unitsStyle;
@property NSCalendarUnit allowedUnits;
@property NSDateComponentsFormatterZeroFormattingBehavior zeroFormattingBehavior;
@property(nullable, copy) NSCalendar *calendar;
@property(nullable, copy) NSDate *referenceDate;
@property BOOL allowsFractionalUnits;
@property NSInteger maximumUnitCount;
@property BOOL collapsesLargestUnit;
@property BOOL includesApproximationPhrase;
@property BOOL includesTimeRemainingPhrase;
@property NSFormattingContext formattingContext;
@end
NS_ASSUME_NONNULL_END
#endif
