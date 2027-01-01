#ifndef APX_NSLENGTHFORMATTER_H
#define APX_NSLENGTHFORMATTER_H
#include <Foundation/NSFormatter.h>
@class NSNumberFormatter;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSLengthFormatterUnit) {
  NSLengthFormatterUnitMillimeter = 8,
  NSLengthFormatterUnitCentimeter = 9,
  NSLengthFormatterUnitMeter = 11,
  NSLengthFormatterUnitKilometer = 14,
  NSLengthFormatterUnitInch = (5 << 8) + 1,
  NSLengthFormatterUnitFoot = (5 << 8) + 2,
  NSLengthFormatterUnitYard = (5 << 8) + 3,
  NSLengthFormatterUnitMile = (5 << 8) + 4,
};
@interface NSLengthFormatter : NSFormatter
@property(null_resettable, copy) NSNumberFormatter *numberFormatter;
@property NSFormattingUnitStyle unitStyle;
@property(getter=isForPersonHeightUse) BOOL forPersonHeightUse;
- (NSString *)stringFromValue:(double)value unit:(NSLengthFormatterUnit)unit;
- (NSString *)unitStringFromValue:(double)value unit:(NSLengthFormatterUnit)unit;
- (NSString *)stringFromMeters:(double)numberInMeters;
- (NSString *)unitStringFromMeters:(double)numberInMeters usedUnit:(nullable NSLengthFormatterUnit *)unitp;
@end
NS_ASSUME_NONNULL_END
#endif
