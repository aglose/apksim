#import "Format_Private.h"

static const char *const names[] = {"byte", "kilobyte", "megabyte", "gigabyte", "terabyte", "petabyte", NULL};
static const char letters[] = " KMGTPEZY";

@implementation NSByteCountFormatter
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _allowsNonnumericFormatting = _includesUnit = _includesCount = _adaptive = YES;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSByteCountFormatter *f = [[[self class] alloc] init];
  f->_allowedUnits = _allowedUnits, f->_countStyle = _countStyle,
  f->_allowsNonnumericFormatting = _allowsNonnumericFormatting;
  f->_includesUnit = _includesUnit, f->_includesCount = _includesCount,
  f->_includesActualByteCount = _includesActualByteCount;
  f->_adaptive = _adaptive, f->_zeroPadsFractionDigits = _zeroPadsFractionDigits,
  f->_formattingContext = _formattingContext;
  return f;
}
+ (NSString *)stringFromByteCount:(long long)count countStyle:(NSByteCountFormatterCountStyle)style {
  NSByteCountFormatter *f = [NSByteCountFormatter new];
  f.countStyle = style;
  return [f stringFromByteCount:count];
}

// "{0} KB": iOS has a capital K, where CLDR has the SI prefix.
static NSString *with_unit(int loc, int unit, int category, NSString *number) {
  if (!unit) return APXUnitString(loc, 'l', "byte", category, number);
  if (unit > 5) {  // CLDR stops at the petabyte: its pattern with another letter
    NSString *s = APXUnitString(loc, 's', "terabyte", category, number);
    unichar letter = letters[unit];
    NSString *to = [NSString stringWithCharacters:&letter length:1];
    if (!strcmp(APXLangOfData(loc), "ru") || !strcmp(APXLangOfData(loc), "uk"))
      return [s stringByReplacingOccurrencesOfString:@"Т" withString:unit == 6 ? @"Э" : unit == 7 ? @"З" : @"Й"];
    return [s stringByReplacingOccurrencesOfString:@"T" withString:to];
  }
  NSString *s = APXUnitString(loc, 's', names[unit], category, number);
  if (unit != 1) return s;
  s = [s stringByReplacingOccurrencesOfString:@"kB" withString:@"KB"];
  s = [s stringByReplacingOccurrencesOfString:@"ko" withString:@"Ko"];
  return [s stringByReplacingOccurrencesOfString:@"кБ" withString:@"КБ"];
}

- (NSString *)stringFromByteCount:(long long)count {
  NSLocale *locale = NSLocale.currentLocale;
  int loc = APXLocaleIndex(locale);
  double base =
      _countStyle == NSByteCountFormatterCountStyleMemory || _countStyle == NSByteCountFormatterCountStyleBinary ? 1024
                                                                                                                 : 1000;
  NSByteCountFormatterUnits allowed = _allowedUnits ?: NSByteCountFormatterUseAll;
  double size = fabs((double)count), value = size;
  int unit = -1, fraction = 0;
  for (int u = 0; u < 9; u++, value /= base) {
    if (!(allowed >> u & 1)) continue;
    // Bytes and KB whole, MB with one digit, GB and up with two; else three significant digits.
    int digits = _adaptive ? (u < 2 ? 0 : u == 2 ? 1 : 2) : !u ? 0 : value >= 100 ? 0 : value >= 10 ? 1 : 2;
    double shown = rint(value * pow(10, digits)) / pow(10, digits);
    unit = u, fraction = digits;
    if (shown < base || !(allowed >> (u + 1))) break;
  }
  if (unit < 0) unit = 0, value = size;
  // "Zero KB", whatever the options; only a formatter for bytes says "Zero bytes".
  if (!size && _allowsNonnumericFormatting) {
    NSString *zero = APXSpell(loc, "R.s", @0);
    if (zero.length > 1)
      return with_unit(loc, _allowedUnits != NSByteCountFormatterUseBytes,
                       apx_plural_cardinal(APXPluralLang(loc), 0, 0, 0, 0, 0, 0), APXCapitalizeFirst(zero));
  }
  if (!size && !_allowedUnits) unit = 1;
  double shown = size;
  for (int u = 0; u < unit; u++) shown /= base;

  NSNumberFormatter *f = [NSNumberFormatter new];
  f.locale = locale;
  f.numberStyle = NSNumberFormatterDecimalStyle;
  f.maximumFractionDigits = fraction;
  if (_zeroPadsFractionDigits) f.minimumFractionDigits = fraction;
  NSString *number = [f stringFromNumber:@(count < 0 ? -shown : shown)];
  int category = APXPluralOfFormatted(loc, shown, number, f.decimalSeparator);
  if (!_includesCount)
    return [with_unit(loc, unit, category, @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!_includesUnit) return number;
  NSString *text = with_unit(loc, unit, category, number);
  if (_includesActualByteCount && unit) {
    f.maximumFractionDigits = 0;
    int c = apx_plural_cardinal(APXPluralLang(loc), size, (long)size, 0, 0, 0, 0);
    text = [NSString stringWithFormat:@"%@ (%@)", text, with_unit(loc, 0, c, [f stringFromNumber:@(count)])];
  }
  return text;
}
- (NSString *)stringFromMeasurement:(NSMeasurement *)measurement {
  return [self
      stringFromByteCount:llround(
                              [measurement measurementByConvertingToUnit:NSUnitInformationStorage.bytes].doubleValue)];
}
+ (NSString *)stringFromMeasurement:(NSMeasurement *)measurement countStyle:(NSByteCountFormatterCountStyle)style {
  NSByteCountFormatter *f = [NSByteCountFormatter new];
  f.countStyle = style;
  return [f stringFromMeasurement:measurement];
}
- (NSString *)stringForObjectValue:(id)object {
  if ([object isKindOfClass:[NSMeasurement class]]) return [self stringFromMeasurement:object];
  return [object isKindOfClass:[NSNumber class]] ? [self stringFromByteCount:[object longLongValue]] : nil;
}
@end
