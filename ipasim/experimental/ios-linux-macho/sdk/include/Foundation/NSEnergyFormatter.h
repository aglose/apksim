#ifndef APX_NSENERGYFORMATTER_H
#define APX_NSENERGYFORMATTER_H
#include <Foundation/NSFormatter.h>
@class NSNumberFormatter;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSEnergyFormatterUnit) {
  NSEnergyFormatterUnitJoule = 11,
  NSEnergyFormatterUnitKilojoule = 14,
  NSEnergyFormatterUnitCalorie = (7 << 8) + 1,
  NSEnergyFormatterUnitKilocalorie = (7 << 8) + 2,
};
@interface NSEnergyFormatter : NSFormatter
@property(null_resettable, copy) NSNumberFormatter *numberFormatter;
@property NSFormattingUnitStyle unitStyle;
@property(getter=isForFoodEnergyUse) BOOL forFoodEnergyUse;
- (NSString *)stringFromValue:(double)value unit:(NSEnergyFormatterUnit)unit;
- (NSString *)unitStringFromValue:(double)value unit:(NSEnergyFormatterUnit)unit;
- (NSString *)stringFromJoules:(double)numberInJoules;
- (NSString *)unitStringFromJoules:(double)numberInJoules usedUnit:(nullable NSEnergyFormatterUnit *)unitp;
@end
NS_ASSUME_NONNULL_END
#endif
