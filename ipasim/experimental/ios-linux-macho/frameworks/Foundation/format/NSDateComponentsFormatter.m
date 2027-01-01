#import "Format_Private.h"

enum { YEAR, MONTH, WEEK, DAY, HOUR, MINUTE, SECOND, COUNT };
static const struct { NSCalendarUnit unit; const char *name; double seconds;
} units[COUNT] = {{NSCalendarUnitYear, "year", 31556952},      {NSCalendarUnitMonth, "month", 2629746},
                  {NSCalendarUnitWeekOfMonth, "week", 604800}, {NSCalendarUnitDay, "day", 86400},
                  {NSCalendarUnitHour, "hour", 3600},          {NSCalendarUnitMinute, "minute", 60},
                  {NSCalendarUnitSecond, "second", 1}};

@implementation NSDateComponentsFormatter
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _zeroFormattingBehavior = NSDateComponentsFormatterZeroFormattingBehaviorDefault;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSDateComponentsFormatter *f = [[[self class] alloc] init];
  f->_unitsStyle = _unitsStyle, f->_allowedUnits = _allowedUnits, f->_zeroFormattingBehavior = _zeroFormattingBehavior;
  f->_calendar = [_calendar copy], f -> _referenceDate = _referenceDate,
  f->_allowsFractionalUnits = _allowsFractionalUnits;
  f->_maximumUnitCount = _maximumUnitCount, f->_collapsesLargestUnit = _collapsesLargestUnit;
  f->_includesApproximationPhrase = _includesApproximationPhrase,
  f->_includesTimeRemainingPhrase = _includesTimeRemainingPhrase;
  f->_formattingContext = _formattingContext;
  return f;
}

- (NSString *)apx_unit:(int)u
                 value:(long)v
                 style:(NSDateComponentsFormatterUnitsStyle)style
                   loc:(int)loc
               numbers:(NSNumberFormatter *)numbers {
  int category = apx_plural_cardinal(APXLangOfData(loc), labs(v), labs(v), 0, 0, 0, 0);
  char width =
      style == NSDateComponentsFormatterUnitsStyleFull || style == NSDateComponentsFormatterUnitsStyleSpellOut ? 'l'
      : style == NSDateComponentsFormatterUnitsStyleShort || style == NSDateComponentsFormatterUnitsStyleBrief ? 's'
                                                                                                               : 'n';
  NSString *number = [numbers stringFromNumber:@(v)];
  // Minutes and months are told apart in English.
  if (width == 'n' && u == MONTH && !strcmp(APXLangOfData(loc), "en")) return [number stringByAppendingString:@"mo"];
  NSString *s = APXUnitString(loc, width, units[u].name, category, number);
  if (style != NSDateComponentsFormatterUnitsStyleBrief) return s;
  return [[s stringByReplacingOccurrencesOfString:@" " withString:@""] stringByReplacingOccurrencesOfString:@"\u00a0"
                                                                                                 withString:@""];
}

- (NSString *)apx_from:(NSDate *)start to:(NSDate *)end {
  if (!start || !end) return nil;
  NSCalendar *calendar = _calendar ?: NSCalendar.currentCalendar;
  NSLocale *locale = calendar.locale ?: NSLocale.currentLocale;
  int loc = APXLocaleIndex(locale);
  NSDateComponentsFormatterUnitsStyle style = _unitsStyle;
  NSDateComponentsFormatterZeroFormattingBehavior zero = _zeroFormattingBehavior;
  BOOL positional = style == NSDateComponentsFormatterUnitsStylePositional;
  NSCalendarUnit asked = _allowedUnits;
  if (asked & NSCalendarUnitWeekOfYear) asked |= NSCalendarUnitWeekOfMonth;
  if (!asked) for (int u = 0; u < COUNT; u++) asked |= units[u].unit;

  long v[COUNT] = {0};
  int use[COUNT], n = 0;
  for (int u = 0; u < COUNT; u++)
    if (asked & units[u].unit) use[n++] = u;
  if (!n) return nil;
  BOOL negative = [end compare:start] == NSOrderedAscending;
  if (negative) {
    NSDate *t = start;
    start = end, end = t;
  }
  // Rounded to the last unit shown, which depends on what the first is.
  int first = 0, last = n - 1;
  for (int pass = 0; pass < 2; pass++) {
    NSCalendarUnit flags = 0;
    for (int i = 0; i <= last; i++) flags |= units[use[i]].unit;
    int smallest = use[last];
    NSDateComponents *c = [calendar components:flags fromDate:start toDate:end options:0];
    NSDate *floor = [calendar dateByAddingComponents:c toDate:start options:0];
    NSDate *next = [calendar dateByAddingUnit:units[smallest].unit value:1 toDate:floor options:0];
    if ([end timeIntervalSinceDate:floor] * 2 >= [next timeIntervalSinceDate:floor])
      c = [calendar components:flags fromDate:start toDate:next options:0];
    for (int i = 0; i < n; i++) v[use[i]] = i <= last ? [c valueForComponent:units[use[i]].unit] : 0;
    for (first = 0; first < last && !v[use[first]]; first++) {}
    if (_maximumUnitCount <= 0) break;
    // Units of zero are not counted when they are left out.
    int shown = 0, i = first;
    BOOL drops = zero & (NSDateComponentsFormatterZeroFormattingBehaviorDropMiddle) ||
                 (!positional && zero & NSDateComponentsFormatterZeroFormattingBehaviorDefault);
    for (; i <= last; i++)
      if ((v[use[i]] || !drops) && ++shown == _maximumUnitCount) break;
    if (i >= last) break;
    last = i;
  }
  if (_collapsesLargestUnit && first < last && v[use[first]] == 1 && v[use[first + 1]] && use[first] >= WEEK) {
    v[use[first + 1]] += lround(units[use[first]].seconds / units[use[first + 1]].seconds);
    v[use[first++]] = 0;
  }

  BOOL pad = zero & NSDateComponentsFormatterZeroFormattingBehaviorPad,
       standard = zero & NSDateComponentsFormatterZeroFormattingBehaviorDefault;
  BOOL dropFirst = !pad && (standard || zero & NSDateComponentsFormatterZeroFormattingBehaviorDropLeading);
  BOOL dropMiddle =
      !pad && ((standard && !positional) || zero & NSDateComponentsFormatterZeroFormattingBehaviorDropMiddle);
  BOOL dropLast =
      !pad && ((standard && !positional) || zero & NSDateComponentsFormatterZeroFormattingBehaviorDropTrailing);
  int final = last;
  while (final > first && !v[use[final]]) final--;
  int count = 0, show[COUNT];
  for (int i = 0; i <= last; i++) {
    BOOL drop = !v[use[i]] && (i < first ? dropFirst : i > final ? dropLast : i > first && dropMiddle);
    if (!drop && !(i == first && !v[use[i]] && dropLast && i != last)) show[count++] = use[i];
  }
  if (!count) show[count++] = use[last];

  NSNumberFormatter *numbers = [NSNumberFormatter new];
  numbers.locale = locale;
  numbers.numberStyle = style == NSDateComponentsFormatterUnitsStyleSpellOut ? NSNumberFormatterSpellOutStyle
                                                                             : NSNumberFormatterDecimalStyle;
  NSMutableArray *parts = [NSMutableArray array];
  NSMutableString *clock = nil;
  for (int k = 0; k < count; k++) {
    int u = show[k];
    long value = negative && !k ? -v[u] : v[u];
    if (!positional || u < HOUR) {
      [parts addObject:[self apx_unit:u value:value
                                style:positional ? NSDateComponentsFormatterUnitsStyleAbbreviated : style
                                  loc:loc
                              numbers:numbers]];
      continue;
    }
    if (!clock) [parts addObject:clock = [NSMutableString string]];
    BOOL two = clock.length || (pad && u != HOUR && count > 1);
    if (clock.length) [clock appendString:@":"];
    if (negative && !k) [clock appendString:numbers.minusSign];
    if (two) [clock appendString:APXLocalDigits(loc, [NSString stringWithFormat:@"%02ld", v[u]])];
    else [clock appendString:[numbers stringFromNumber:@(v[u])]];
  }
  const char *list = positional || style == NSDateComponentsFormatterUnitsStyleAbbreviated ||
                             style == NSDateComponentsFormatterUnitsStyleBrief
                         ? "un"
                     : style == NSDateComponentsFormatterUnitsStyleShort ? "us"
                                                                         : "ul";
  NSString *text = APXJoinList(loc, list, parts);
  if (_includesApproximationPhrase || _includesTimeRemainingPhrase) {
    if (strcmp(APXLangOfData(loc), "en")) {
      APXGap(self, _cmd, "the approximation and time remaining phrases in this language");
    } else {
      if (_includesApproximationPhrase) text = [@"About " stringByAppendingString:text];
      if (_includesTimeRemainingPhrase) text = [text stringByAppendingString:@" remaining"];
      if (_formattingContext == NSFormattingContextMiddleOfSentence && _includesApproximationPhrase)
        text = [@"about" stringByAppendingString:[text substringFromIndex:5]];
    }
  }
  return _formattingContext == NSFormattingContextBeginningOfSentence ? APXCapitalizeFirst(text) : text;
}

- (NSDate *)apx_reference { return _referenceDate ?: [NSDate dateWithTimeIntervalSinceReferenceDate:0]; }
- (NSString *)stringFromDate:(NSDate *)start toDate:(NSDate *)end { return [self apx_from:start to:end]; }
- (NSString *)stringFromTimeInterval:(NSTimeInterval)interval {
  if (!isfinite(interval)) return nil;
  NSDate *start = [self apx_reference];
  return [self apx_from:start to:[start dateByAddingTimeInterval:interval]];
}
- (NSString *)stringFromDateComponents:(NSDateComponents *)components {
  if (!components) return nil;
  NSDate *start = [self apx_reference];
  return [self apx_from:start to:[_calendar ?: NSCalendar.currentCalendar dateByAddingComponents:components toDate:start
                                                                                         options:0]];
}
+ (NSString *)localizedStringFromDateComponents:(NSDateComponents *)components
                                     unitsStyle:(NSDateComponentsFormatterUnitsStyle)style {
  NSDateComponentsFormatter *f = [NSDateComponentsFormatter new];
  f.unitsStyle = style;
  return [f stringFromDateComponents:components];
}
- (NSString *)stringForObjectValue:(id)object {
  if ([object isKindOfClass:[NSDateComponents class]]) return [self stringFromDateComponents:object];
  return [object isKindOfClass:[NSNumber class]] ? [self stringFromTimeInterval:[object doubleValue]] : nil;
}
@end
