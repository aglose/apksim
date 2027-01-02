#ifndef APX_MKDISTANCEFORMATTER_H
#define APX_MKDISTANCEFORMATTER_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
@class MKDistanceFormatter;
typedef NS_ENUM(NSUInteger, MKDistanceFormatterUnits) {
  MKDistanceFormatterUnitsDefault,
  MKDistanceFormatterUnitsMetric,
  MKDistanceFormatterUnitsImperial,
  MKDistanceFormatterUnitsImperialWithYards,
} NS_SWIFT_NAME(MKDistanceFormatter.Units);
typedef NS_ENUM(NSUInteger, MKDistanceFormatterUnitStyle) {
  MKDistanceFormatterUnitStyleDefault,
  MKDistanceFormatterUnitStyleAbbreviated,
  MKDistanceFormatterUnitStyleFull,
} NS_SWIFT_NAME(MKDistanceFormatter.DistanceUnitStyle);
@interface MKDistanceFormatter : NSFormatter
- (NSString *)stringFromDistance:(CLLocationDistance)distance;
- (CLLocationDistance)distanceFromString:(NSString *)distance;
@property (nonatomic, copy, null_resettable) NSLocale *locale;
@property (nonatomic) MKDistanceFormatterUnits units;
@property (nonatomic) MKDistanceFormatterUnitStyle unitStyle;
@end
NS_ASSUME_NONNULL_END
#endif
