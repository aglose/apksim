#ifndef APX_NSMASSFORMATTER_H
#define APX_NSMASSFORMATTER_H
#include <Foundation/NSFormatter.h>
@class NSNumberFormatter;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSMassFormatterUnit) {
  NSMassFormatterUnitGram = 11,
  NSMassFormatterUnitKilogram = 14,
  NSMassFormatterUnitOunce = (6 << 8) + 1,
  NSMassFormatterUnitPound = (6 << 8) + 2,
  NSMassFormatterUnitStone = (6 << 8) + 3,
};
@interface NSMassFormatter : NSFormatter
@property(null_resettable, copy) NSNumberFormatter *numberFormatter;
@property NSFormattingUnitStyle unitStyle;
@property(getter=isForPersonMassUse) BOOL forPersonMassUse;
- (NSString *)stringFromValue:(double)value unit:(NSMassFormatterUnit)unit;
- (NSString *)unitStringFromValue:(double)value unit:(NSMassFormatterUnit)unit;
- (NSString *)stringFromKilograms:(double)numberInKilograms;
- (NSString *)unitStringFromKilograms:(double)numberInKilograms usedUnit:(nullable NSMassFormatterUnit *)unitp;
@end
NS_ASSUME_NONNULL_END
#endif
