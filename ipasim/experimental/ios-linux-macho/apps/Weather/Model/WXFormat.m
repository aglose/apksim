#import "WXFormat.h"

NSString * const WXUnitsDidChangeNotification = @"WXUnitsDidChangeNotification";
static NSString * const WXFahrenheitKey = @"UsesFahrenheit";

@implementation WXFormat

+ (BOOL)usesFahrenheit
{
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:WXFahrenheitKey];
    if (value != nil)
        return [value boolValue];
    return ![[[NSLocale currentLocale] objectForKey:NSLocaleUsesMetricSystem] boolValue];
}

+ (void)setUsesFahrenheit:(BOOL)flag
{
    [[NSUserDefaults standardUserDefaults] setBool:flag forKey:WXFahrenheitKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:WXUnitsDidChangeNotification object:nil];
}

+ (NSMeasurementFormatter *)measurementFormatterWithOptions:(NSMeasurementFormatterUnitOptions)options
{
    NSMeasurementFormatter *formatter = [[[NSMeasurementFormatter alloc] init] autorelease];
    [formatter setUnitOptions:options];
    [formatter setUnitStyle:NSFormattingUnitStyleMedium];
    NSNumberFormatter *numbers = [[NSNumberFormatter alloc] init];
    [numbers setNumberStyle:NSNumberFormatterDecimalStyle];
    [numbers setMaximumFractionDigits:0];
    [formatter setNumberFormatter:numbers];
    [numbers release];
    return formatter;
}

+ (NSMeasurement *)measurementOfTemperature:(double)celsius
{
    NSMeasurement *measurement = [[[NSMeasurement alloc] initWithDoubleValue:celsius unit:[NSUnitTemperature celsius]] autorelease];
    if ([self usesFahrenheit])
        measurement = [measurement measurementByConvertingToUnit:[NSUnitTemperature fahrenheit]];
    // Rounded here, plus zero: the formatter would write -0 for -0.4.
    return [[[NSMeasurement alloc] initWithDoubleValue:round([measurement doubleValue]) + 0.0 unit:[measurement unit]] autorelease];
}

+ (NSString *)temperature:(double)celsius
{
    static NSMeasurementFormatter *formatter = nil;
    if (isnan(celsius))
        return @"--";
    if (formatter == nil)
        formatter = [[self measurementFormatterWithOptions:NSMeasurementFormatterUnitOptionsProvidedUnit | NSMeasurementFormatterUnitOptionsTemperatureWithoutUnit] retain];
    return [formatter stringFromMeasurement:[self measurementOfTemperature:celsius]];
}

+ (NSString *)temperatureWithUnit:(double)celsius
{
    static NSMeasurementFormatter *formatter = nil;
    if (isnan(celsius))
        return @"--";
    if (formatter == nil)
        formatter = [[self measurementFormatterWithOptions:NSMeasurementFormatterUnitOptionsProvidedUnit] retain];
    return [formatter stringFromMeasurement:[self measurementOfTemperature:celsius]];
}

+ (NSString *)speed:(double)metersPerSecond
{
    static NSMeasurementFormatter *formatter = nil;
    if (isnan(metersPerSecond))
        return @"--";
    if (formatter == nil)
        formatter = [[self measurementFormatterWithOptions:NSMeasurementFormatterUnitOptionsProvidedUnit] retain];
    NSMeasurement *speed = [[[NSMeasurement alloc] initWithDoubleValue:metersPerSecond unit:[NSUnitSpeed metersPerSecond]] autorelease];
    NSUnitSpeed *unit = [self usesFahrenheit] ? [NSUnitSpeed milesPerHour] : [NSUnitSpeed kilometersPerHour];
    return [formatter stringFromMeasurement:[speed measurementByConvertingToUnit:unit]];
}

+ (NSString *)percent:(double)fraction
{
    if (isnan(fraction))
        return @"--";
    return [NSNumberFormatter localizedStringFromNumber:[NSNumber numberWithDouble:fraction] numberStyle:NSNumberFormatterPercentStyle];
}

+ (NSString *)stringFromDate:(NSDate *)date template:(NSString *)template zone:(NSTimeZone *)zone
{
    static NSMutableDictionary *formatters = nil;
    if (date == nil)
        return @"--";
    if (formatters == nil)
        formatters = [[NSMutableDictionary alloc] init];
    NSDateFormatter *formatter = [formatters objectForKey:template];
    if (formatter == nil) {
        formatter = [[NSDateFormatter alloc] init];
        [formatter setLocale:[NSLocale autoupdatingCurrentLocale]];
        [formatter setLocalizedDateFormatFromTemplate:template];
        [formatters setObject:formatter forKey:template];
        [formatter release];
    }
    [formatter setTimeZone:zone];
    return [formatter stringFromDate:date];
}

+ (NSString *)time:(NSDate *)date inZone:(NSTimeZone *)zone { return [self stringFromDate:date template:@"jmm" zone:zone]; }
+ (NSString *)hour:(NSDate *)date inZone:(NSTimeZone *)zone { return [self stringFromDate:date template:@"j" zone:zone]; }

+ (NSString *)weekday:(NSString *)day
{
    static NSDateFormatter *reader = nil;
    NSTimeZone *utc = [NSTimeZone timeZoneForSecondsFromGMT:0];
    if (reader == nil) {
        reader = [[NSDateFormatter alloc] init];
        [reader setLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
        [reader setTimeZone:utc];
        [reader setDateFormat:@"yyyy-MM-dd"];
    }
    return [self stringFromDate:day ? [reader dateFromString:day] : nil template:@"EEEE" zone:utc];
}

+ (NSString *)nameOfCondition:(NSString *)condition
{
    static NSDictionary *names = nil;
    if (names == nil)
        names = [[NSDictionary alloc] initWithObjectsAndKeys:
            @"Sunny", @"sun", @"Partly Cloudy", @"partly", @"Cloudy", @"cloud", @"Rain", @"rain", @"Snow", @"snow",
            @"Thunderstorms", @"storm", @"Fog", @"fog", nil];
    NSString *name = condition ? [names objectForKey:condition] : nil;
    return name ? NSLocalizedString(name, nil) : @"--";
}

+ (UIImage *)imageOfCondition:(NSString *)condition
{
    static NSDictionary *symbols = nil;
    if (symbols == nil)
        symbols = [[NSDictionary alloc] initWithObjectsAndKeys:
            @"sun.max.fill", @"sun", @"cloud.sun.fill", @"partly", @"cloud.fill", @"cloud", @"cloud.rain.fill", @"rain",
            @"snowflake", @"snow", @"cloud.bolt.fill", @"storm", @"cloud.fog.fill", @"fog", nil];
    NSString *symbol = condition ? [symbols objectForKey:condition] : nil;
    return [UIImage systemImageNamed:symbol ? symbol : @"questionmark.circle"];
}

@end
