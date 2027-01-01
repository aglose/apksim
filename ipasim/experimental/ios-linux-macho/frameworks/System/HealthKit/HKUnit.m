// Units, their strings and their conversion, and quantities. Factors from the International System of Units (SI brochure) and
// NIST Special Publication 811, appendix B.
#import "HK_Private.h"

// The dimensions; those after the ampere are HealthKit's own, which nothing converts to.
enum { dLength, dMass, dTime, dTemperature, dCurrent, dIU, dDecibelA, dDecibelHL, dAngle, dDiopter, dPrism, dLux, dEffort, dCount };
typedef struct {
  const char *name;
  double factor;  // to m, kg, s, K, A
  signed char dims[dCount];
  BOOL prefix;  // takes the prefixes of the SI
} Atom;
#define L3 [dLength] = 3
#define ENERGY [dMass] = 1, [dLength] = 2, [dTime] = -2
#define PRESSURE [dMass] = 1, [dLength] = -1, [dTime] = -2
static const Atom kAtoms[] = {
    {"count", 1, {0}}, {"%", 1, {0}},
    {"g", 1e-3, {[dMass] = 1}, YES}, {"oz", 0.028349523125, {[dMass] = 1}}, {"lb", 0.45359237, {[dMass] = 1}},
    {"st", 6.35029318, {[dMass] = 1}},
    {"m", 1, {[dLength] = 1}, YES}, {"in", 0.0254, {[dLength] = 1}}, {"ft", 0.3048, {[dLength] = 1}},
    {"yd", 0.9144, {[dLength] = 1}}, {"mi", 1609.344, {[dLength] = 1}},
    {"L", 1e-3, {L3}, YES}, {"l", 1e-3, {L3}, YES}, {"fl_oz_us", 2.95735295625e-5, {L3}},
    {"fl_oz_imp", 2.84130625e-5, {L3}}, {"cup_us", 2.365882365e-4, {L3}}, {"cup_imp", 2.84130625e-4, {L3}},
    {"pt_us", 4.73176473e-4, {L3}}, {"pt_imp", 5.6826125e-4, {L3}},
    {"Pa", 1, {PRESSURE}, YES}, {"mmHg", 133.322387415, {PRESSURE}}, {"inHg", 3386.38864034, {PRESSURE}},
    {"cmAq", 98.0665, {PRESSURE}}, {"atm", 101325, {PRESSURE}},
    {"s", 1, {[dTime] = 1}, YES}, {"min", 60, {[dTime] = 1}}, {"hr", 3600, {[dTime] = 1}}, {"d", 86400, {[dTime] = 1}},
    {"Hz", 1, {[dTime] = -1}, YES},
    {"J", 1, {ENERGY}, YES}, {"kcal", 4184, {ENERGY}}, {"Cal", 4184, {ENERGY}}, {"cal", 4.184, {ENERGY}},
    {"W", 1, {[dMass] = 1, [dLength] = 2, [dTime] = -3}, YES},
    {"K", 1, {[dTemperature] = 1}}, {"degC", 1, {[dTemperature] = 1}}, {"degF", 5.0 / 9, {[dTemperature] = 1}},
    {"V", 1, {[dMass] = 1, [dLength] = 2, [dTime] = -3, [dCurrent] = -1}, YES},
    {"S", 1, {[dMass] = -1, [dLength] = -2, [dTime] = 3, [dCurrent] = 2}, YES},
    {"IU", 1, {[dIU] = 1}}, {"dBASPL", 1, {[dDecibelA] = 1}}, {"dBHL", 1, {[dDecibelHL] = 1}},
    {"rad", 1, {[dAngle] = 1}, YES}, {"deg", M_PI / 180, {[dAngle] = 1}}, {"D", 1, {[dDiopter] = 1}},
    {"pD", 1, {[dPrism] = 1}}, {"lx", 1, {[dLux] = 1}, YES}, {"appleEffortScore", 1, {[dEffort] = 1}},
};
static const struct { HKMetricPrefix prefix; const char *name; double factor; } kPrefixes[] = {
    {HKMetricPrefixPico, "p", 1e-12}, {HKMetricPrefixNano, "n", 1e-9}, {HKMetricPrefixMicro, "mc", 1e-6},
    {HKMetricPrefixMilli, "m", 1e-3}, {HKMetricPrefixCenti, "c", 1e-2}, {HKMetricPrefixDeci, "d", 0.1},
    {HKMetricPrefixDeca, "da", 10}, {HKMetricPrefixHecto, "h", 100}, {HKMetricPrefixKilo, "k", 1e3},
    {HKMetricPrefixMega, "M", 1e6}, {HKMetricPrefixGiga, "G", 1e9}, {HKMetricPrefixTera, "T", 1e12},
    {HKMetricPrefixFemto, "f", 1e-15},
};
#define COUNT(a) (sizeof(a) / sizeof((a)[0]))

void ApxHKRaise(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
  @throw [NSException exceptionWithName:NSInvalidArgumentException reason:text userInfo:nil];
}

@implementation HKUnit {
  NSArray<NSString *> *_names;  // the simple units of a compound one, in its order
  NSArray<NSNumber *> *_powers;
  double _factor, _offset;
  signed char _dims[dCount];
}
+ (BOOL)supportsSecureCoding { return YES; }
// One simple unit, such as "mg" or "mmol<180.16>".
static BOOL lookUp(NSString *name, double *factor, signed char *dims) {
  const char *s = name.UTF8String;
  const char *mole = strstr(s, "mol<");
  if (mole) {
    char *end;
    double mass = strtod(mole + 4, &end), prefix = mole == s ? 1 : 0;
    for (size_t p = 0; p < COUNT(kPrefixes); p++)
      if (strlen(kPrefixes[p].name) == mole - s && !strncmp(s, kPrefixes[p].name, mole - s)) prefix = kPrefixes[p].factor;
    if (!(mass > 0) || strcmp(end, ">") || !prefix) return NO;
    *factor = prefix * mass * 1e-3;
    dims[dMass] = 1;
    return YES;
  }
  for (int pass = 0; pass < 2; pass++)  // "min" and "cal" are no minutes with a prefix: whole names first
    for (size_t i = 0; i < COUNT(kAtoms); i++) {
      const Atom *a = &kAtoms[i];
      double prefix = 0;
      if (!pass) prefix = !strcmp(a->name, s);
      else if (a->prefix)
        for (size_t p = 0; p < COUNT(kPrefixes) && !prefix; p++) {
          size_t n = strlen(kPrefixes[p].name);
          if (!strncmp(s, kPrefixes[p].name, n) && !strcmp(s + n, a->name)) prefix = kPrefixes[p].factor;
        }
      if (!prefix) continue;
      *factor = prefix * a->factor;
      memcpy(dims, a->dims, dCount);
      return YES;
    }
  return NO;
}
+ (HKUnit *)_apxNames:(NSArray<NSString *> *)names powers:(NSArray<NSNumber *> *)powers {
  // The same unit twice is one with another power, or none.
  NSMutableArray *n = [NSMutableArray array], *p = [NSMutableArray array];
  for (NSUInteger i = 0; i < names.count; i++) {
    NSUInteger at = [n indexOfObject:names[i]];
    if (at == NSNotFound) {
      [n addObject:names[i]];
      [p addObject:powers[i]];
    } else
      p[at] = @([p[at] integerValue] + powers[i].integerValue);
  }
  for (NSUInteger i = n.count; i-- > 0;)
    if (![p[i] integerValue]) {
      [n removeObjectAtIndex:i];
      [p removeObjectAtIndex:i];
    }
  HKUnit *u = [[self alloc] init];
  u->_names = [n copy];
  u->_powers = [p copy];
  u->_factor = 1;
  for (NSUInteger i = 0; i < n.count; i++) {
    double f;
    signed char dims[dCount] = {0};
    if (!lookUp(n[i], &f, dims)) return nil;
    int power = [p[i] intValue];
    u->_factor *= pow(f, power);
    for (int d = 0; d < dCount; d++) u->_dims[d] += dims[d] * power;
  }
  // Only a temperature by itself has another zero; in a compound it is a difference.
  if (n.count == 1 && [p[0] intValue] == 1)
    u->_offset = [n[0] isEqual:@"degC"] ? 273.15 : [n[0] isEqual:@"degF"] ? 459.67 * 5 / 9 : 0;
  return u;
}
// product := factor (("." | "*" | "·") factor)*, factor := unit ["^" power] | "(" product ")"
static BOOL product(NSScanner *in, int sign, NSMutableArray *names, NSMutableArray *powers) {
  static NSCharacterSet *letters;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    letters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_%"];
  });
  do {
    if ([in scanString:@"(" intoString:NULL]) {
      if (!product(in, sign, names, powers) || ![in scanString:@")" intoString:NULL]) return NO;
      continue;
    }
    NSString *name, *mass;
    if (![in scanCharactersFromSet:letters intoString:&name]) return NO;
    if ([in scanString:@"<" intoString:NULL]) {
      if (![in scanUpToString:@">" intoString:&mass] || ![in scanString:@">" intoString:NULL]) return NO;
      name = [NSString stringWithFormat:@"%@<%@>", name, mass];
    }
    int power = 1;
    if ([in scanString:@"^" intoString:NULL] && ![in scanInt:&power]) return NO;
    [names addObject:name];
    [powers addObject:@(sign * power)];
  } while ([in scanString:@"." intoString:NULL] || [in scanString:@"*" intoString:NULL] || [in scanString:@"·" intoString:NULL]);
  return YES;
}
+ (HKUnit *)_apxParse:(NSString *)string {
  if (![string isKindOfClass:[NSString class]]) return nil;
  if (!string.length) return [self _apxNames:@[] powers:@[]];
  NSScanner *in = [NSScanner scannerWithString:string];
  in.caseSensitive = YES;
  NSMutableArray *names = [NSMutableArray array], *powers = [NSMutableArray array];
  if (![in scanString:@"1/" intoString:NULL]) {
    if (!product(in, 1, names, powers)) return nil;
    if (in.atEnd) return [self _apxNames:names powers:powers];
    if (![in scanString:@"/" intoString:NULL]) return nil;
  }
  // The multiplications come before the division, and there is one of those.
  return product(in, -1, names, powers) && in.atEnd ? [self _apxNames:names powers:powers] : nil;
}
+ (instancetype)unitFromString:(NSString *)string {
  HKUnit *u = [self _apxParse:string];
  if (!u) ApxHKRaise(@"Unable to parse factorization string: %@", string);
  return u;
}
- (NSString *)unitString {
  NSMutableArray *above = [NSMutableArray array], *below = [NSMutableArray array];
  [_names enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
    NSInteger p = _powers[i].integerValue;
    [p > 0 ? above : below addObject:labs(p) == 1 ? name : [NSString stringWithFormat:@"%@^%ld", name, labs(p)]];
  }];
  NSString *top = [above componentsJoinedByString:@"·"], *bottom = [below componentsJoinedByString:@"·"];
  return !below.count ? top : [NSString stringWithFormat:@"%@/%@", above.count ? top : @"1", bottom];
}
- (NSString *)description { return self.unitString; }
- (BOOL)isNull {
  for (int d = 0; d < dCount; d++)
    if (_dims[d]) return NO;
  return YES;
}
- (BOOL)isEqual:(HKUnit *)other {
  return self == other || ([other isKindOfClass:[HKUnit class]] && [[NSDictionary dictionaryWithObjects:_powers forKeys:_names]
                                 isEqual:[NSDictionary dictionaryWithObjects:other->_powers forKeys:other->_names]]);
}
- (NSUInteger)hash {
  NSUInteger h = 0;
  for (NSString *n in _names) h ^= n.hash;
  return h;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.unitString forKey:@"unit"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  return (id)[HKUnit _apxParse:[coder decodeObjectOfClass:[NSString class] forKey:@"unit"]];
}
- (BOOL)_apxCompatible:(HKUnit *)unit { return unit && !memcmp(_dims, unit->_dims, sizeof _dims); }
- (double)_apxToBase:(double)value { return value * _factor + _offset; }
- (double)_apxFromBase:(double)value { return (value - _offset) / _factor; }

+ (HKUnit *)_apxOne:(const char *)name prefix:(HKMetricPrefix)prefix {
  const char *p = "";
  for (size_t i = 0; i < COUNT(kPrefixes); i++)
    if (kPrefixes[i].prefix == prefix) p = kPrefixes[i].name;
  return [self unitFromString:[NSString stringWithFormat:@"%s%s", p, name]];
}
#define UNIT(method, name) + (instancetype)method { return [self unitFromString:@name]; }
#define PREFIXED(method, name) \
  UNIT(method, name)           \
  +(instancetype)method##WithMetricPrefix:(HKMetricPrefix)prefix { return [self _apxOne:name prefix:prefix]; }
PREFIXED(gramUnit, "g") UNIT(ounceUnit, "oz") UNIT(poundUnit, "lb") UNIT(stoneUnit, "st")
PREFIXED(meterUnit, "m") UNIT(inchUnit, "in") UNIT(footUnit, "ft") UNIT(yardUnit, "yd") UNIT(mileUnit, "mi")
PREFIXED(literUnit, "L") UNIT(fluidOunceUSUnit, "fl_oz_us") UNIT(fluidOunceImperialUnit, "fl_oz_imp")
UNIT(cupUSUnit, "cup_us") UNIT(cupImperialUnit, "cup_imp") UNIT(pintUSUnit, "pt_us") UNIT(pintImperialUnit, "pt_imp")
PREFIXED(pascalUnit, "Pa") UNIT(millimeterOfMercuryUnit, "mmHg") UNIT(inchesOfMercuryUnit, "inHg")
UNIT(centimeterOfWaterUnit, "cmAq") UNIT(atmosphereUnit, "atm") UNIT(decibelAWeightedSoundPressureLevelUnit, "dBASPL")
PREFIXED(secondUnit, "s") UNIT(minuteUnit, "min") UNIT(hourUnit, "hr") UNIT(dayUnit, "d")
PREFIXED(jouleUnit, "J") UNIT(kilocalorieUnit, "kcal") UNIT(largeCalorieUnit, "Cal") UNIT(smallCalorieUnit, "cal")
UNIT(calorieUnit, "cal") PREFIXED(wattUnit, "W") UNIT(degreeCelsiusUnit, "degC") UNIT(degreeFahrenheitUnit, "degF")
UNIT(kelvinUnit, "K") UNIT(decibelHearingLevelUnit, "dBHL") PREFIXED(hertzUnit, "Hz") UNIT(diopterUnit, "D")
UNIT(prismDiopterUnit, "pD") UNIT(degreeAngleUnit, "deg") PREFIXED(radianAngleUnit, "rad") PREFIXED(siemenUnit, "S")
PREFIXED(voltUnit, "V") UNIT(internationalUnit, "IU") UNIT(countUnit, "count") UNIT(percentUnit, "%")
UNIT(appleEffortScoreUnit, "appleEffortScore") PREFIXED(luxUnit, "lx")
+ (instancetype)moleUnitWithMolarMass:(double)gramsPerMole {
  return [self moleUnitWithMetricPrefix:HKMetricPrefixNone molarMass:gramsPerMole];
}
+ (instancetype)moleUnitWithMetricPrefix:(HKMetricPrefix)prefix molarMass:(double)gramsPerMole {
  return [self _apxOne:[NSString stringWithFormat:@"mol<%.15g>", gramsPerMole].UTF8String prefix:prefix];
}

- (HKUnit *)_apxTimes:(HKUnit *)unit power:(NSInteger)power {
  if (!unit) ApxHKRaise(@"unit must not be nil");
  NSMutableArray *powers = [_powers mutableCopy];
  for (NSNumber *p in unit->_powers) [powers addObject:@(p.integerValue * power)];
  return [HKUnit _apxNames:[_names arrayByAddingObjectsFromArray:unit->_names] powers:powers];
}
- (HKUnit *)unitMultipliedByUnit:(HKUnit *)unit { return [self _apxTimes:unit power:1]; }
- (HKUnit *)unitDividedByUnit:(HKUnit *)unit { return [self _apxTimes:unit power:-1]; }
- (HKUnit *)unitRaisedToPower:(NSInteger)power {
  return [[HKUnit _apxNames:@[] powers:@[]] _apxTimes:self power:power];
}
- (HKUnit *)reciprocalUnit { return [self unitRaisedToPower:-1]; }

// The units that the formatters of Foundation have.
static const struct { NSInteger foundation; const char *unit; }
    kMass[] = {{NSMassFormatterUnitGram, "g"}, {NSMassFormatterUnitKilogram, "kg"}, {NSMassFormatterUnitOunce, "oz"},
               {NSMassFormatterUnitPound, "lb"}, {NSMassFormatterUnitStone, "st"}, {0}},
    kLength[] = {{NSLengthFormatterUnitMillimeter, "mm"}, {NSLengthFormatterUnitCentimeter, "cm"},
                 {NSLengthFormatterUnitMeter, "m"}, {NSLengthFormatterUnitKilometer, "km"},
                 {NSLengthFormatterUnitInch, "in"}, {NSLengthFormatterUnitFoot, "ft"}, {NSLengthFormatterUnitYard, "yd"},
                 {NSLengthFormatterUnitMile, "mi"}, {0}},
    kEnergy[] = {{NSEnergyFormatterUnitJoule, "J"}, {NSEnergyFormatterUnitKilojoule, "kJ"},
                 {NSEnergyFormatterUnitCalorie, "cal"}, {NSEnergyFormatterUnitKilocalorie, "kcal"}, {0}};
#define FORMATTER(name, Name, table)                                                                      \
  +(instancetype)unitFrom##Name##FormatterUnit:(NS##Name##FormatterUnit)unit {                            \
    for (int i = 0; table[i].unit; i++)                                                                   \
      if (table[i].foundation == unit) return [self unitFromString:@(table[i].unit)];                     \
    ApxHKRaise(@"%ld is no unit of " #name, (long)unit);                                                  \
  }                                                                                                       \
  +(NS##Name##FormatterUnit)name##FormatterUnitFromUnit:(HKUnit *)unit {                                  \
    for (int i = 0; table[i].unit; i++)                                                                   \
      if ([unit.unitString isEqual:@(table[i].unit)]) return (NS##Name##FormatterUnit)table[i].foundation; \
    ApxHKRaise(@"%@ is no unit of a " #name " formatter", unit);                                          \
  }
FORMATTER(mass, Mass, kMass)
FORMATTER(length, Length, kLength)
FORMATTER(energy, Energy, kEnergy)
@end

@implementation HKQuantity {
  HKUnit *_unit;
  double _value;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)quantityWithUnit:(HKUnit *)unit doubleValue:(double)value {
  if (!unit) ApxHKRaise(@"%s: unit is nil", __func__);
  HKQuantity *q = [[self alloc] init];
  q->_unit = unit;
  q->_value = value;
  return q;
}
- (HKUnit *)_apxUnit { return _unit; }
- (double)_apxValue { return _value; }
- (double)_apxBase { return [_unit _apxToBase:_value]; }
- (BOOL)isCompatibleWithUnit:(HKUnit *)unit { return [_unit _apxCompatible:unit]; }
- (double)doubleValueForUnit:(HKUnit *)unit {
  if (![_unit _apxCompatible:unit]) ApxHKRaise(@"Attempt to convert incompatible units: %@, %@", _unit, unit);
  return [_unit isEqual:unit] ? _value : [unit _apxFromBase:self._apxBase];
}
- (NSComparisonResult)compare:(HKQuantity *)quantity {
  double a = _value, b = [quantity doubleValueForUnit:_unit];
  return a < b ? NSOrderedAscending : a > b ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isEqual:(HKQuantity *)other {
  return self == other || ([other isKindOfClass:[HKQuantity class]] && [other isCompatibleWithUnit:_unit] &&
                           [self compare:other] == NSOrderedSame);
}
- (NSUInteger)hash { return @((float)self._apxBase).hash; }
- (NSString *)description { return [NSString stringWithFormat:@"%.15g %@", _value, _unit]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_unit.unitString forKey:@"unit"];
  [coder encodeDouble:_value forKey:@"value"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  HKUnit *unit = [HKUnit _apxParse:[coder decodeObjectOfClass:[NSString class] forKey:@"unit"]];
  if (!unit || !(self = [super init])) return nil;
  _unit = unit;
  _value = [coder decodeDoubleForKey:@"value"];
  return self;
}
@end
