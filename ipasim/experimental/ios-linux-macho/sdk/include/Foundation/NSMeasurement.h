#ifndef APX_NSMEASUREMENT_H
#define APX_NSMEASUREMENT_H
#include <Foundation/NSUnit.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSMeasurement<UnitType : NSUnit *> : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) UnitType unit;
@property(readonly) double doubleValue;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithDoubleValue:(double)doubleValue unit:(UnitType)unit NS_DESIGNATED_INITIALIZER;
- (BOOL)canBeConvertedToUnit:(NSUnit *)unit;
- (NSMeasurement *)measurementByConvertingToUnit:(NSUnit *)unit;
- (NSMeasurement<UnitType> *)measurementByAddingMeasurement:(NSMeasurement<UnitType> *)measurement;
- (NSMeasurement<UnitType> *)measurementBySubtractingMeasurement:(NSMeasurement<UnitType> *)measurement;
@end
NS_ASSUME_NONNULL_END
#endif
