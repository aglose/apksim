#import "Check.h"

void CheckBytes(void) {
  NSString * (^file)(long long) = ^(long long n) {
    return [NSByteCountFormatter stringFromByteCount:n countStyle:NSByteCountFormatterCountStyleFile];
  };
  EQ(file(0), @"Zero KB");
  EQ(file(1), @"1 byte");
  EQ(file(512), @"512 bytes");
  EQ(file(1000), @"1 KB");
  EQ(file(1500), @"2 KB");
  EQ(file(123456), @"123 KB");
  EQ(file(999999), @"1 MB");
  EQ(file(1234567), @"1.2 MB");
  EQ(file(1234567890), @"1.23 GB");
  EQ(file(5000000000000), @"5 TB");
  EQ(file(-1500), @"-2 KB");
  EQ([NSByteCountFormatter stringFromByteCount:1536 countStyle:NSByteCountFormatterCountStyleMemory], @"2 KB");
  EQ([NSByteCountFormatter stringFromByteCount:3 << 20 countStyle:NSByteCountFormatterCountStyleBinary], @"3 MB");
  NSByteCountFormatter *f = [NSByteCountFormatter new];
  f.includesActualByteCount = YES;
  EQ([f stringFromByteCount:1234567], @"1.2 MB (1,234,567 bytes)");
  f.includesActualByteCount = NO;
  f.includesUnit = NO;
  EQ([f stringFromByteCount:1234567], @"1.2");
  f.includesUnit = YES;
  f.includesCount = NO;
  EQ([f stringFromByteCount:1234567], @"MB");
  f.includesCount = YES;
  f.adaptive = NO;
  EQ([f stringFromByteCount:1234567], @"1.23 MB");
  f.adaptive = YES;
  f.allowedUnits = NSByteCountFormatterUseKB;
  EQ([f stringFromByteCount:1234567], @"1,235 KB");
  f.allowedUnits = NSByteCountFormatterUseBytes;
  EQ([f stringFromByteCount:1234567], @"1,234,567 bytes");
  EQ([f stringFromByteCount:0], @"Zero bytes");
  f.allowedUnits = NSByteCountFormatterUseMB | NSByteCountFormatterUseGB;
  EQ([f stringFromByteCount:250000], @"0.2 MB");
  f.zeroPadsFractionDigits = YES;
  EQ([f stringFromByteCount:2000000], @"2.0 MB");
}

void CheckMeasurements(void) {
  NSMeasurement * (^m)(double, NSUnit *) =
      ^(double v, NSUnit *u) { return [[NSMeasurement alloc] initWithDoubleValue:v unit:u]; };
  NEAR([m(5, NSUnitLength.kilometers) measurementByConvertingToUnit:NSUnitLength.miles].doubleValue, 5000 / 1609.34);
  NEAR([m(100, NSUnitTemperature.celsius) measurementByConvertingToUnit:NSUnitTemperature.fahrenheit].doubleValue,
       212.0000000000003);
  NEAR([m(50, NSUnitFuelEfficiency.milesPerGallon)
           measurementByConvertingToUnit:NSUnitFuelEfficiency.litersPer100Kilometers]
           .doubleValue,
       4.7043);
  NEAR([m(2, NSUnitInformationStorage.mebibytes) measurementByConvertingToUnit:NSUnitInformationStorage.bytes]
           .doubleValue,
       2097152);
  OK([m(1, NSUnitLength.kilometers) isEqual:m(1000, NSUnitLength.meters)]);
  NSMeasurement *sum = [m(1, NSUnitLength.kilometers) measurementByAddingMeasurement:m(500, NSUnitLength.meters)];
  NEAR(sum.doubleValue, 1500);
  EQ(sum.unit.symbol, @"m");
  EQ(Raises(^{ [m(1, NSUnitLength.meters) measurementByConvertingToUnit:NSUnitMass.grams]; }),
     NSInvalidArgumentException);
  EQ(NSUnitSpeed.baseUnit.symbol, @"m/s");

  NSMeasurementFormatter *f = [NSMeasurementFormatter new];
  f.locale = Locale(@"en_US");
  EQ([f stringFromMeasurement:m(5, NSUnitLength.kilometers)], @"3.107 mi");
  EQ([f stringFromMeasurement:m(20, NSUnitTemperature.celsius)], @"68°F");
  f.unitOptions = NSMeasurementFormatterUnitOptionsProvidedUnit;
  EQ([f stringFromMeasurement:m(5, NSUnitLength.kilometers)], @"5 km");
  f.unitStyle = NSFormattingUnitStyleLong;
  EQ([f stringFromMeasurement:m(1, NSUnitLength.kilometers)], @"1 kilometer");
  EQ([f stringFromMeasurement:m(2.5, NSUnitLength.kilometers)], @"2.5 kilometers");
  EQ([f stringFromUnit:NSUnitLength.miles], @"miles");
  f.unitStyle = NSFormattingUnitStyleShort;
  EQ([f stringFromMeasurement:m(5, NSUnitLength.kilometers)], @"5km");
  f.unitStyle = NSFormattingUnitStyleMedium;
  f.unitOptions = NSMeasurementFormatterUnitOptionsNaturalScale;
  f.locale = Locale(@"de_DE");
  f.numberFormatter = nil;
  EQ([f stringFromMeasurement:m(1500, NSUnitLength.meters)], @"1,5 km");
  EQ([f stringFromMeasurement:m(68, NSUnitTemperature.fahrenheit)], @"20 °C");
  f.unitOptions = NSMeasurementFormatterUnitOptionsTemperatureWithoutUnit;
  EQ([f stringFromMeasurement:m(20, NSUnitTemperature.celsius)], @"20°");
  NSUnit *own = [[NSUnit alloc] initWithSymbol:@"wugs"];
  EQ([f stringFromMeasurement:m(3, own)], @"3 wugs");

  // Out of an archive a unit is as good as it was; one that only has the symbol of another does not become it.
  NSDimension *longer = [[NSUnitLength alloc]
      initWithSymbol:@"km"
           converter:[[NSUnitConverterLinear alloc] initWithCoefficient:1852]];
  NSArray<NSUnit *> *units = @[
    NSUnitLength.kilometers, NSUnitTemperature.fahrenheit, NSUnitFuelEfficiency.milesPerGallon,
    NSUnitFuelEfficiency.milesPerImperialGallon, NSUnitFuelEfficiency.litersPer100Kilometers, NSUnitVolume.gallons,
    NSUnitVolume.imperialGallons, NSUnitVolume.imperialPints, NSUnitAngle.gradians,
    [NSUnitConcentrationMass millimolesPerLiterWithGramsPerMole:2], longer, own
  ];
  f.unitStyle = NSFormattingUnitStyleLong;
  for (NSUnit *unit in units) {
    NSMeasurement *before = m(5, unit);
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:before requiringSecureCoding:YES error:NULL];
    NSMeasurement *after = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSMeasurement class] fromData:data error:NULL];
    EQ(after, before);
    for (NSString *place in @[ @"en_US", @"de_DE", @"ja_JP" ]) {
      f.locale = Locale(place);
      f.numberFormatter = nil;
      f.unitOptions = NSMeasurementFormatterUnitOptionsProvidedUnit;
      EQ([f stringFromMeasurement:after], [f stringFromMeasurement:before]);
      EQ([f stringFromUnit:after.unit], [f stringFromUnit:unit]);
      f.unitOptions = 0;
      EQ([f stringFromMeasurement:after], [f stringFromMeasurement:before]);
    }
  }
  EQ([f stringFromUnit:longer], @"km");

  NSLengthFormatter *l = [NSLengthFormatter new];
  EQ([l stringFromValue:5 unit:NSLengthFormatterUnitKilometer], @"5 km");
  EQ([l stringFromMeters:1609.34], @"1 mi");
  EQ([l unitStringFromValue:2 unit:NSLengthFormatterUnitFoot], @"ft");
  l.forPersonHeightUse = YES;
  EQ([l stringFromMeters:1.8034], @"5 ft, 11 in");
  l.unitStyle = NSFormattingUnitStyleLong;
  l.numberFormatter.locale = Locale(@"fr_FR");
  EQ([l stringFromValue:2 unit:NSLengthFormatterUnitMeter], @"2" NB @"mètres");
  NSMassFormatter *g = [NSMassFormatter new];
  EQ([g stringFromKilograms:1], @"2.205 lb");
  EQ([g stringFromValue:3 unit:NSMassFormatterUnitKilogram], @"3 kg");
  NSEnergyFormatter *e = [NSEnergyFormatter new];
  EQ([e stringFromJoules:4184000], @"1,000 kcal");
  EQ([e stringFromValue:2 unit:NSEnergyFormatterUnitJoule], @"2 J");
}
