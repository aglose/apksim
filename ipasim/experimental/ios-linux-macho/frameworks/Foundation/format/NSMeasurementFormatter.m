#import "Format_Private.h"
#import "Units.h"

static NSNumberFormatter *decimal_formatter(NSLocale *locale) {
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.locale = locale;
  f.numberStyle = NSNumberFormatterDecimalStyle;
  return f;
}
static char width_of(NSFormattingUnitStyle style) {
  return style == NSFormattingUnitStyleLong ? 'l' : style == NSFormattingUnitStyleShort ? 'n' : 's';
}
static NSString *with_unit(NSNumberFormatter *f, char width, const char *unit, double value) {
  int loc = APXLocaleIndex(f.locale);
  NSString *number = [f stringFromNumber:@(value)];
  return APXUnitString(loc, width, unit, APXPluralOfFormatted(loc, fabs(value), number, f.decimalSeparator), number);
}
static NSString *unit_only(NSNumberFormatter *f, char width, const char *unit, double value) {
  NSString *s = [with_unit(f, width, unit, value) stringByReplacingOccurrencesOfString:[f stringFromNumber:@(value)]
                                                                            withString:@""];
  return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}
typedef enum { METRIC, US, UK } System;
static System system_of(NSLocale *locale) {
  const char *s = APXRootData("ms", APXLocaleRegion(locale));
  return !s || !strcmp(s, "metric") ? METRIC : !strcmp(s, "US") ? US : UK;
}

@implementation NSMeasurementFormatter {
  NSLocale *_locale;
  NSNumberFormatter *_numbers;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _unitStyle = NSFormattingUnitStyleMedium;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  _unitOptions = [coder decodeIntegerForKey:@"NS.unitOptions"];
  _unitStyle = [coder decodeIntegerForKey:@"NS.unitStyle"];
  _locale = [coder decodeObjectOfClass:[NSLocale class] forKey:@"NS.locale"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  HOLD;
  [coder encodeInteger:_unitOptions forKey:@"NS.unitOptions"];
  [coder encodeInteger:_unitStyle forKey:@"NS.unitStyle"];
  if (_locale) [coder encodeObject:_locale forKey:@"NS.locale"];
}
- (id)copyWithZone:(NSZone *)zone {
  HOLD;
  NSMeasurementFormatter *f = [[[self class] alloc] init];
  f->_locale = _locale, f->_numbers = [_numbers copy], f->_unitOptions = _unitOptions, f->_unitStyle = _unitStyle;
  return f;
}
- (NSLocale *)locale { HOLD; return _locale ?: NSLocale.currentLocale; }
- (void)setLocale:(NSLocale *)locale {
  HOLD;
  _locale = [locale copy];
  _numbers.locale = _locale;
}
- (NSNumberFormatter *)numberFormatter { HOLD; return _numbers ?: (_numbers = decimal_formatter(self.locale)); }
- (void)setNumberFormatter:(NSNumberFormatter *)f { HOLD; _numbers = f; }

// The units of one kind in the locale's system, largest first: natural scale takes the largest that leaves at least 1.
static NSArray<NSDimension *> *scale(NSDimension *unit, System system) {
#define KIND(c) [unit isKindOfClass:[c class]]
  if (KIND(NSUnitLength))
    return system == METRIC
               ? @[NSUnitLength.kilometers, NSUnitLength.meters, NSUnitLength.centimeters, NSUnitLength.millimeters]
               : @[NSUnitLength.miles, NSUnitLength.feet, NSUnitLength.inches];
  if (KIND(NSUnitMass))
    return system == US ? @[NSUnitMass.shortTons, NSUnitMass.poundsMass, NSUnitMass.ounces] : @[
      NSUnitMass.metricTons, NSUnitMass.kilograms, NSUnitMass.grams, NSUnitMass.milligrams, NSUnitMass.micrograms
    ];
  if (KIND(NSUnitArea))
    return system == METRIC ? @[NSUnitArea.squareKilometers, NSUnitArea.hectares, NSUnitArea.squareMeters,
                                NSUnitArea.squareCentimeters]
                            : @[NSUnitArea.squareMiles, NSUnitArea.acres, NSUnitArea.squareFeet, NSUnitArea.squareInches];
  if (KIND(NSUnitVolume))
    return system == US ? @[NSUnitVolume.gallons, NSUnitVolume.quarts, NSUnitVolume.pints, NSUnitVolume.cups,
                            NSUnitVolume.fluidOunces]
                        : @[NSUnitVolume.liters, NSUnitVolume.milliliters];
  if (KIND(NSUnitDuration))
    return @[
      NSUnitDuration.hours, NSUnitDuration.minutes, NSUnitDuration.seconds, NSUnitDuration.milliseconds,
      NSUnitDuration.microseconds
    ];
  if (KIND(NSUnitEnergy)) return @[NSUnitEnergy.kilocalories, NSUnitEnergy.calories];
  if (KIND(NSUnitPower))
    return @[NSUnitPower.gigawatts, NSUnitPower.megawatts, NSUnitPower.kilowatts, NSUnitPower.watts];
  if (KIND(NSUnitFrequency))
    return @[NSUnitFrequency.gigahertz, NSUnitFrequency.megahertz, NSUnitFrequency.kilohertz, NSUnitFrequency.hertz];
  if (KIND(NSUnitInformationStorage))
    return @[NSUnitInformationStorage.petabytes, NSUnitInformationStorage.terabytes, NSUnitInformationStorage.gigabytes,
             NSUnitInformationStorage.megabytes, NSUnitInformationStorage.kilobytes, NSUnitInformationStorage.bytes];
  return nil;
}

static Class dimension_of(NSUnit *unit) {
  Class c = [unit class];
  while ([c superclass] != [NSDimension class] && [c superclass]) c = [c superclass];
  return c;
}
// The unit of the locale's own system that stands for one of the other.
static NSDimension *counterpart(NSDimension *unit, System system) {
  static NSDictionary<NSString *, NSDimension *> *us, *metric;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    us = @{
      @"km": NSUnitLength.miles,
      @"m": NSUnitLength.feet,
      @"cm": NSUnitLength.inches,
      @"mm": NSUnitLength.inches,
      @"kg": NSUnitMass.poundsMass,
      @"g": NSUnitMass.ounces,
      @"t": NSUnitMass.shortTons,
      @"km²": NSUnitArea.squareMiles,
      @"m²": NSUnitArea.squareFeet,
      @"cm²": NSUnitArea.squareInches,
      @"ha": NSUnitArea.acres,
      @"L": NSUnitVolume.gallons,
      @"mL": NSUnitVolume.fluidOunces,
      @"km/h": NSUnitSpeed.milesPerHour,
      @"m/s": NSUnitSpeed.milesPerHour
    };
    metric = @{
      @"mi": NSUnitLength.kilometers,
      @"yd": NSUnitLength.meters,
      @"ft": NSUnitLength.meters,
      @"in": NSUnitLength.centimeters,
      @"lb": NSUnitMass.kilograms,
      @"oz": NSUnitMass.grams,
      @"ton": NSUnitMass.metricTons,
      @"st": NSUnitMass.kilograms,
      @"mi²": NSUnitArea.squareKilometers,
      @"ft²": NSUnitArea.squareMeters,
      @"yd²": NSUnitArea.squareMeters,
      @"in²": NSUnitArea.squareCentimeters,
      @"ac": NSUnitArea.hectares,
      @"gal": NSUnitVolume.liters,
      @"qt": NSUnitVolume.liters,
      @"pt": NSUnitVolume.milliliters,
      @"fl oz": NSUnitVolume.milliliters,
      @"mph": NSUnitSpeed.kilometersPerHour
    };
  });
  // Britain drives by the mile and weighs by the kilogram.
  BOOL imperial =
      system == US ||
      (system == UK && ([unit isKindOfClass:[NSUnitLength class]] || [unit isKindOfClass:[NSUnitSpeed class]]));
  NSDimension *to = (imperial ? us : metric)[unit.symbol];
  return to && dimension_of(to) == dimension_of(unit) ? to : unit;
}

- (NSMeasurement *)apx_measurementToShow:(NSMeasurement *)m {
  if (_unitOptions & NSMeasurementFormatterUnitOptionsProvidedUnit || !APXUnitName(m.unit)) return m;
  NSDimension *unit = (NSDimension *)m.unit;
  if ([unit isKindOfClass:[NSUnitTemperature class]]) {
    const char *region = APXLocaleRegion(self.locale), *t = APXRootData("mt", region) ?: APXRootData("ms", region);
    return [m
        measurementByConvertingToUnit:t && !strcmp(t, "US") ? NSUnitTemperature.fahrenheit : NSUnitTemperature.celsius];
  }
  System system = system_of(self.locale);
  if (_unitOptions & NSMeasurementFormatterUnitOptionsNaturalScale) {
    NSMeasurement *found = nil;
    for (NSDimension *u in scale(unit, system)) {
      found = [m measurementByConvertingToUnit:u];
      if (fabs(found.doubleValue) >= 1) break;
    }
    if (found) return found;
  }
  return [m measurementByConvertingToUnit:counterpart(unit, system)];
}

- (NSString *)stringFromMeasurement:(NSMeasurement *)measurement {
  if (!measurement) return nil;
  NSMeasurement *m = [self apx_measurementToShow:measurement];
  NSNumberFormatter *f = self.numberFormatter;
  const char *unit = APXUnitName(m.unit);
  if (_unitOptions & NSMeasurementFormatterUnitOptionsTemperatureWithoutUnit &&
      [m.unit isKindOfClass:[NSUnitTemperature class]])
    unit = "generic";
  return (unit ? with_unit(f, width_of(_unitStyle), unit, m.doubleValue) : nil)
             ?: [NSString stringWithFormat:@"%@ %@", [f stringFromNumber:@(m.doubleValue)], m.unit.symbol];
}
- (NSString *)stringFromUnit:(NSUnit *)unit {
  char name[96];
  const char *cldr = APXUnitName(unit);
  const char *forms = cldr ? APXUnitForms(APXLocaleIndex(self.locale), width_of(_unitStyle), cldr) : NULL;
  return APXPluralForm(forms, 5, 'd', name, sizeof name) ? [NSString stringWithUTF8String:name] : unit.symbol;
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSMeasurement class]] ? [self stringFromMeasurement:object] : nil;
}
@end

// ---- Length, mass and energy ----
#define SIMPLE_FORMATTER(cls, Unit, person, names) \
  @implementation cls { \
    NSNumberFormatter *_numbers; \
  } \
  -(instancetype)init { \
    if ((self = [super init])) _unitStyle = NSFormattingUnitStyleMedium; \
    return self; \
  } \
  -(id)copyWithZone : (NSZone *)zone { \
    HOLD; \
    cls *f = [[[self class] alloc] init]; \
    f->_numbers = [_numbers copy], f->_unitStyle = _unitStyle, f->person = person; \
    return f; \
  } \
  -(NSNumberFormatter *)numberFormatter { \
    HOLD; \
    return _numbers ?: (_numbers = decimal_formatter(NSLocale.currentLocale)); \
  } \
  -(void)setNumberFormatter : (NSNumberFormatter *)f { HOLD; _numbers = [f copy]; } \
  -(NSString *)stringFromValue : (double)value unit : (Unit)unit { \
    return with_unit(self.numberFormatter, width_of(_unitStyle), names(unit, person), value); \
  } \
  -(NSString *)unitStringFromValue : (double)value unit : (Unit)unit { \
    return unit_only(self.numberFormatter, width_of(_unitStyle), names(unit, person), value); \
  }

static const char *length_name(NSLengthFormatterUnit unit, BOOL person) {
  switch (unit) {
    case NSLengthFormatterUnitMillimeter: return "millimeter";
    case NSLengthFormatterUnitCentimeter: return "centimeter";
    case NSLengthFormatterUnitMeter: return "meter";
    case NSLengthFormatterUnitKilometer: return "kilometer";
    case NSLengthFormatterUnitInch: return "inch";
    case NSLengthFormatterUnitFoot: return "foot";
    case NSLengthFormatterUnitYard: return "yard";
    case NSLengthFormatterUnitMile: return "mile";
  }
}
static const char *mass_name(NSMassFormatterUnit unit, BOOL person) {
  switch (unit) {
    case NSMassFormatterUnitGram: return "gram";
    case NSMassFormatterUnitKilogram: return "kilogram";
    case NSMassFormatterUnitOunce: return "ounce";
    case NSMassFormatterUnitPound: return "pound";
    case NSMassFormatterUnitStone: return "stone";
  }
}
static const char *energy_name(NSEnergyFormatterUnit unit, BOOL food) {
  switch (unit) {
    case NSEnergyFormatterUnitJoule: return "joule";
    case NSEnergyFormatterUnitKilojoule: return "kilojoule";
    case NSEnergyFormatterUnitCalorie: return "calorie";
    case NSEnergyFormatterUnitKilocalorie: return food ? "foodcalorie" : "kilocalorie";
  }
}

SIMPLE_FORMATTER(NSLengthFormatter, NSLengthFormatterUnit, _forPersonHeightUse, length_name)
- (double)apx_scale:(double)meters unit:(NSLengthFormatterUnit *)unit {
  double a = fabs(meters);
  if (system_of(self.numberFormatter.locale) != METRIC) {
    if (_forPersonHeightUse) return *unit = NSLengthFormatterUnitFoot, meters / 0.3048;
    if (a >= 1609.34) return *unit = NSLengthFormatterUnitMile, meters / 1609.34;
    if (a >= 0.9144) return *unit = NSLengthFormatterUnitYard, meters / 0.9144;
    if (a >= 0.3048) return *unit = NSLengthFormatterUnitFoot, meters / 0.3048;
    return *unit = NSLengthFormatterUnitInch, meters / 0.0254;
  }
  if (_forPersonHeightUse) return *unit = NSLengthFormatterUnitCentimeter, meters * 100;
  if (a >= 1000) return *unit = NSLengthFormatterUnitKilometer, meters / 1000;
  if (a >= 1) return *unit = NSLengthFormatterUnitMeter, meters;
  if (a >= 0.01) return *unit = NSLengthFormatterUnitCentimeter, meters * 100;
  return *unit = NSLengthFormatterUnitMillimeter, meters * 1000;
}
- (NSString *)stringFromMeters:(double)meters {
  NSLengthFormatterUnit unit;
  double value = [self apx_scale:meters unit:&unit];
  if (!_forPersonHeightUse || unit != NSLengthFormatterUnitFoot) return [self stringFromValue:value unit:unit];
  double inches = rint(fabs(meters) / 0.0254), feet = floor(inches / 12);
  NSString *a = [self stringFromValue:meters < 0 ? -feet : feet unit:NSLengthFormatterUnitFoot];
  NSString *b = [self stringFromValue:inches - feet * 12 unit:NSLengthFormatterUnitInch];
  return APXJoinList(APXLocaleIndex(self.numberFormatter.locale),
                     _unitStyle == NSFormattingUnitStyleShort ? "un" : "us", @[a, b]);
}
- (NSString *)unitStringFromMeters:(double)meters usedUnit:(NSLengthFormatterUnit *)used {
  NSLengthFormatterUnit unit;
  double value = [self apx_scale:meters unit:&unit];
  if (used) *used = unit;
  return [self unitStringFromValue:value unit:unit];
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSNumber class]] ? [self stringFromMeters:[object doubleValue]] : nil;
}
@end

SIMPLE_FORMATTER(NSMassFormatter, NSMassFormatterUnit, _forPersonMassUse, mass_name)
- (double)apx_scale:(double)kg unit:(NSMassFormatterUnit *)unit {
  System system = system_of(self.numberFormatter.locale);
  if (system == UK && _forPersonMassUse) return *unit = NSMassFormatterUnitStone, kg / 6.35029;
  if (system == US) {
    if (fabs(kg) >= 0.453592 || _forPersonMassUse) return *unit = NSMassFormatterUnitPound, kg / 0.453592;
    return *unit = NSMassFormatterUnitOunce, kg / 0.0283495;
  }
  if (fabs(kg) >= 1 || _forPersonMassUse) return *unit = NSMassFormatterUnitKilogram, kg;
  return *unit = NSMassFormatterUnitGram, kg * 1000;
}
- (NSString *)stringFromKilograms:(double)kg {
  NSMassFormatterUnit unit;
  double value = [self apx_scale:kg unit:&unit];
  return [self stringFromValue:value unit:unit];
}
- (NSString *)unitStringFromKilograms:(double)kg usedUnit:(NSMassFormatterUnit *)used {
  NSMassFormatterUnit unit;
  double value = [self apx_scale:kg unit:&unit];
  if (used) *used = unit;
  return [self unitStringFromValue:value unit:unit];
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSNumber class]] ? [self stringFromKilograms:[object doubleValue]] : nil;
}
@end

SIMPLE_FORMATTER(NSEnergyFormatter, NSEnergyFormatterUnit, _forFoodEnergyUse, energy_name)
- (double)apx_scale:(double)joules unit:(NSEnergyFormatterUnit *)unit {
  double calories = joules / 4.184;
  if (fabs(calories) >= 1000 || _forFoodEnergyUse) return *unit = NSEnergyFormatterUnitKilocalorie, calories / 1000;
  return *unit = NSEnergyFormatterUnitCalorie, calories;
}
- (NSString *)stringFromJoules:(double)joules {
  NSEnergyFormatterUnit unit;
  double value = [self apx_scale:joules unit:&unit];
  return [self stringFromValue:value unit:unit];
}
- (NSString *)unitStringFromJoules:(double)joules usedUnit:(NSEnergyFormatterUnit *)used {
  NSEnergyFormatterUnit unit;
  double value = [self apx_scale:joules unit:&unit];
  if (used) *used = unit;
  return [self unitStringFromValue:value unit:unit];
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSNumber class]] ? [self stringFromJoules:[object doubleValue]] : nil;
}
@end
