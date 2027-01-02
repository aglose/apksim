#ifndef APX_NSMEASUREMENTFORMATTER_H
#define APX_NSMEASUREMENTFORMATTER_H
#include <Foundation/NSFormatter.h>
#include <Foundation/NSLocale.h>
#include <Foundation/NSMeasurement.h>
#include <Foundation/NSNumberFormatter.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSUInteger, NSMeasurementFormatterUnitOptions) {
  NSMeasurementFormatterUnitOptionsProvidedUnit = (1UL << 0),
  NSMeasurementFormatterUnitOptionsNaturalScale = (1UL << 1),
  NSMeasurementFormatterUnitOptionsTemperatureWithoutUnit = (1UL << 2),
};
@interface NSMeasurementFormatter : NSFormatter <NSSecureCoding>
@property NSMeasurementFormatterUnitOptions unitOptions;
@property NSFormattingUnitStyle unitStyle;
@property(null_resettable, copy) NSLocale *locale;
@property(null_resettable, copy) NSNumberFormatter *numberFormatter;
- (NSString *)stringFromMeasurement:(NSMeasurement *)measurement;
- (NSString *)stringFromUnit:(NSUnit *)unit;
@end
NS_ASSUME_NONNULL_END
#endif
