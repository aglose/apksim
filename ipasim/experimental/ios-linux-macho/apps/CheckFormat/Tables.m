// Every formatter against the texts in Expected.h, which expect.js writes.
#import "Check.h"

typedef struct { const char *kind, *locale, *arg, *text; } Row;
static const Row rows[] = {
#include "Expected.h"
};
static BOOL is(const Row *r, const char *kind) { return !strcmp(r->kind, kind); }
static const char *after(const Row *r, const char *kind) {
  size_t n = strlen(kind);
  return strncmp(r->kind, kind, n) ? NULL : r->kind + n;
}
static int style_named(const char *s) { return *s == 's' ? 1 : *s == 'm' ? 2 : *s == 'l' ? 3 : 4; }

// Runs one kind of rows; text gives nil for a row that is not its own.
static void table(NSString *(^text)(const Row *r, NSLocale *locale)) {
  NSLocale *locale = nil;
  const char *name = "";
  for (size_t i = 0; i < sizeof rows / sizeof *rows; i++) {
    const Row *r = &rows[i];
    if (strcmp(name, r->locale)) name = r->locale, locale = Locale(@(name));
    @autoreleasepool {
      NSString *got = text(r, locale);
      if (got)
        Same("Expected.h", (int)i + 1, [NSString stringWithFormat:@"%s %s %s", r->kind, r->locale, r->arg], got,
             @(r->text));
    }
  }
}

void CheckNumberTable(void) {
  table(^NSString *(const Row *r, NSLocale *locale) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.locale = locale;
    const char *code;
    if (is(r, "decimal")) f.numberStyle = NSNumberFormatterDecimalStyle;
    else if (is(r, "percent")) f.numberStyle = NSNumberFormatterPercentStyle;
    else if ((code = after(r, "currency:"))) f.numberStyle = NSNumberFormatterCurrencyStyle, f.currencyCode = @(code);
    else if ((code = after(r, "accounting:")))
      f.numberStyle = NSNumberFormatterCurrencyAccountingStyle, f.currencyCode = @(code);
    else if ((code = after(r, "code:")))
      f.numberStyle = NSNumberFormatterCurrencyISOCodeStyle, f.currencyCode = @(code);
    else if ((code = after(r, "plural:")))
      f.numberStyle = NSNumberFormatterCurrencyPluralStyle, f.currencyCode = @(code);
    else return nil;
    NSString *text = [f stringFromNumber:@(atof(r->arg))];
    if (is(r, "decimal") || after(r, "currency:JPY"))
      NEAR([f numberFromString:text].doubleValue, after(r, "currency:") ? rint(atof(r->arg)) : atof(r->arg));
    return text;
  });
}

void CheckDateTable(void) {
  NSTimeZone *zone = Zone(@"America/Los_Angeles");
  NSDate *summer = At(@"2023-07-04 22:08:09", @"GMT"), *winter = At(@"2023-01-01 08:00:00", @"GMT");
  table(^NSString *(const Row *r, NSLocale *locale) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = locale;
    f.timeZone = zone;
    if (is(r, "date") || is(r, "both")) f.dateStyle = style_named(r->arg);
    if (is(r, "time")) f.timeStyle = style_named(r->arg);
    else if (is(r, "both")) f.timeStyle = NSDateFormatterShortStyle;
    else if (is(r, "template")) [f setLocalizedDateFormatFromTemplate:@(r->arg)];
    else if (!is(r, "date")) return nil;
    NSDate *date = is(r, "both") ? winter : summer;
    NSString *text = [f stringFromDate:date];
    if (is(r, "both") && !strcmp(r->text, text.UTF8String)) {  // and back
      NSDate *back = [f dateFromString:text];
      if (![back isEqual:date]) Same("Expected.h", 0, [NSString stringWithFormat:@"parsing %s", r->text], back, date);
    }
    return text;
  });
}

void CheckRelativeTable(void) {
  table(^NSString *(const Row *r, NSLocale *locale) {
    if (is(r, "list")) {
      NSListFormatter *l = [NSListFormatter new];
      l.locale = locale;
      return [l stringFromItems:[@[@"A", @"B", @"C", @"D"] subarrayWithRange:NSMakeRange(0, atoi(r->arg))]];
    }
    NSRelativeDateTimeFormatter *f = [NSRelativeDateTimeFormatter new];
    f.locale = locale;
    if (is(r, "named")) f.dateTimeStyle = NSRelativeDateTimeFormatterStyleNamed;
    else if (is(r, "short")) f.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleShort;
    else if (is(r, "narrow")) f.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleAbbreviated;
    else if (!is(r, "numeric")) return nil;
    NSDateComponents *c = [NSDateComponents new];
    int n = atoi(r->arg);
    const char *unit = strchr(r->arg, ' ') + 1;
    if (!strcmp(unit, "second")) c.second = n;
    if (!strcmp(unit, "minute")) c.minute = n;
    if (!strcmp(unit, "hour")) c.hour = n;
    if (!strcmp(unit, "day")) c.day = n;
    if (!strcmp(unit, "week")) c.weekOfMonth = n;
    if (!strcmp(unit, "month")) c.month = n;
    if (!strcmp(unit, "year")) c.year = n;
    return [f localizedStringFromDateComponents:c];
  });
}

void CheckUnitTable(void) {
  NSDictionary *units = @{
    @"kilometer": NSUnitLength.kilometers,
    @"liter": NSUnitVolume.liters,
    @"hour": NSUnitDuration.hours,
    @"mile-per-hour": NSUnitSpeed.milesPerHour,
    @"kilogram": NSUnitMass.kilograms,
    @"celsius": NSUnitTemperature.celsius
  };
  table(^NSString *(const Row *r, NSLocale *locale) {
    const char *width = after(r, "unit-");
    if (!width) return nil;
    NSMeasurementFormatter *f = [NSMeasurementFormatter new];
    f.locale = locale;
    f.unitOptions = NSMeasurementFormatterUnitOptionsProvidedUnit;
    f.unitStyle = *width == 'l'   ? NSFormattingUnitStyleLong
                  : *width == 's' ? NSFormattingUnitStyleMedium
                                  : NSFormattingUnitStyleShort;
    return [f stringFromMeasurement:[[NSMeasurement alloc] initWithDoubleValue:atof(r->arg)
                                                                          unit:units[@(strchr(r->arg, ' ') + 1)]]];
  });
}

static NSString *Fields(NSString *pattern) {
  NSMutableString *s = [NSMutableString string];
  NSArray *parts = [pattern componentsSeparatedByString:@"'"];
  for (NSUInteger i = 0; i < parts.count; i += 2)
    [s appendString:[[parts[i]
                        componentsSeparatedByCharactersInSet:[NSCharacterSet
                                                                 characterSetWithCharactersInString:@"yMLdEchHms"]
                                                                 .invertedSet] componentsJoinedByString:@""]];
  return s;
}
void CheckIntervals(void) {
  NSTimeZone *zone = Zone(@"America/Los_Angeles");
  NSArray *ends = @[
    @"2023-07-04 18:30:00", @"2023-07-04 22:30:00", @"2023-07-06 17:00:00", @"2023-09-06 17:00:00",
    @"2024-01-06 18:00:00"
  ];
  NSDate *start = At(@"2023-07-04 17:00:00", @"GMT");
  NSDateIntervalFormatter *f = [NSDateIntervalFormatter new];
  f.timeZone = zone;
  table(^NSString *(const Row *r, NSLocale *locale) {
    const char *template = after(r, "interval:");
    if (!template) return nil;
    f.locale = locale;
    f.dateTemplate = @(template);
    NSDate *end = At(ends[atoi(r->arg)], @"GMT");
    NSString *text = [f stringFromDate:start toDate:end];
    if (!strcmp(text.UTF8String, r->text)) return text;
    // V8 asks for the fields of the pattern that the template gives, so that a month's name becomes a number in
    // Japanese.
    f.dateTemplate = Fields([NSDateFormatter dateFormatFromTemplate:@(template) options:0 locale:locale]);
    return [f stringFromDate:start toDate:end];
  });
  f.locale = Locale(@"en_US");
  f.dateTemplate = nil;
  f.dateStyle = NSDateIntervalFormatterShortStyle;
  f.timeStyle = NSDateIntervalFormatterNoStyle;
  EQ([f stringFromDate:start toDate:At(@"2023-07-06 17:00:00", @"GMT")], @"7/4/23\u2009–\u20097/6/23");
  f.dateStyle = NSDateIntervalFormatterMediumStyle;
  f.timeStyle = NSDateIntervalFormatterShortStyle;
  EQ([f stringFromDate:start toDate:At(@"2023-07-04 18:30:00", @"GMT")],
     @"Jul 4, 2023, 10:00\u2009–\u200911:30" NNB @"AM");
  f.dateStyle = NSDateIntervalFormatterNoStyle;
  EQ([f stringFromDate:start toDate:start], @"10:00" NNB @"AM");
}
