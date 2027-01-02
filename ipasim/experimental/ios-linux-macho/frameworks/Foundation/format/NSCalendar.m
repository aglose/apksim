// The Gregorian calendar (with the Julian one before 1582-10-15) and its ISO 8601 variant.
#import "Format_Private.h"

NSNotificationName const NSCalendarDayChangedNotification = @"NSCalendarDayChangedNotification";
NSCalendarIdentifier const NSCalendarIdentifierGregorian = @"gregorian", NSCalendarIdentifierBuddhist = @"buddhist",
                           NSCalendarIdentifierChinese = @"chinese", NSCalendarIdentifierCoptic = @"coptic",
                           NSCalendarIdentifierEthiopicAmeteMihret = @"ethiopic",
                           NSCalendarIdentifierEthiopicAmeteAlem = @"ethiopic-amete-alem",
                           NSCalendarIdentifierHebrew = @"hebrew", NSCalendarIdentifierISO8601 = @"iso8601",
                           NSCalendarIdentifierIndian = @"indian", NSCalendarIdentifierIslamic = @"islamic",
                           NSCalendarIdentifierIslamicCivil = @"islamic-civil",
                           NSCalendarIdentifierJapanese = @"japanese", NSCalendarIdentifierPersian = @"persian",
                           NSCalendarIdentifierRepublicOfChina = @"roc",
                           NSCalendarIdentifierIslamicTabular = @"islamic-tbla",
                           NSCalendarIdentifierIslamicUmmAlQura = @"islamic-umalqura";

#define UNDEFINED NSDateComponentUndefined
#define WEEK_UNITS \
  (NSCalendarUnitWeekOfYear | NSCalendarUnitWeekOfMonth | NSCalendarUnitWeekdayOrdinal | NSCalendarUnit_week)
#define NSCalendarUnit_week (1UL << 8)  // the old NSWeekCalendarUnit

// ---- NSDateComponents ----
enum { iEra, iYear, iMonth, iDay, iHour, iMinute, iSecond, iNanosecond, iWeekday, iWeekdayOrdinal, iQuarter,
       iWeekOfMonth, iWeekOfYear, iYearForWeekOfYear, iDayOfYear, iCount };
static const NSCalendarUnit component_units[iCount] = {NSCalendarUnitEra,        NSCalendarUnitYear,
                                                       NSCalendarUnitMonth,      NSCalendarUnitDay,
                                                       NSCalendarUnitHour,       NSCalendarUnitMinute,
                                                       NSCalendarUnitSecond,     NSCalendarUnitNanosecond,
                                                       NSCalendarUnitWeekday,    NSCalendarUnitWeekdayOrdinal,
                                                       NSCalendarUnitQuarter,    NSCalendarUnitWeekOfMonth,
                                                       NSCalendarUnitWeekOfYear, NSCalendarUnitYearForWeekOfYear,
                                                       NSCalendarUnitDayOfYear};
static NSString *const component_names[iCount] = {@"Era",          @"Calendar Year",
                                                  @"Month",        @"Day",
                                                  @"Hour",         @"Minute",
                                                  @"Second",       @"Nanosecond",
                                                  @"Weekday",      @"Weekday Ordinal",
                                                  @"Quarter",      @"Week of Month",
                                                  @"Week of Year", @"Year for Week of Year",
                                                  @"Day of Year"};

@interface NSDateComponents () {
 @package
  NSInteger _v[iCount];
  BOOL _leap, _leapSet, _repeated;
}
@end

@implementation NSDateComponents
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if (!(self = [super init])) return nil;
  for (int i = 0; i < iCount; i++) _v[i] = UNDEFINED;
  return self;
}
#define COMPONENT(getter, setter, i) \
  -(NSInteger)getter { return _v[i]; } \
  -(void)setter : (NSInteger)v { _v[i] = v; }
COMPONENT(era, setEra, iEra)
COMPONENT(year, setYear, iYear)
COMPONENT(month, setMonth, iMonth)
COMPONENT(day, setDay, iDay)
COMPONENT(hour, setHour, iHour)
COMPONENT(minute, setMinute, iMinute)
COMPONENT(second, setSecond, iSecond)
COMPONENT(nanosecond, setNanosecond, iNanosecond)
COMPONENT(weekday, setWeekday, iWeekday)
COMPONENT(weekdayOrdinal, setWeekdayOrdinal, iWeekdayOrdinal)
COMPONENT(quarter, setQuarter, iQuarter)
COMPONENT(weekOfMonth, setWeekOfMonth, iWeekOfMonth)
COMPONENT(weekOfYear, setWeekOfYear, iWeekOfYear)
COMPONENT(yearForWeekOfYear, setYearForWeekOfYear, iYearForWeekOfYear)
COMPONENT(dayOfYear, setDayOfYear, iDayOfYear)
- (NSInteger)week { return _v[iWeekOfYear]; }
- (void)setWeek:(NSInteger)v { _v[iWeekOfYear] = v; }
- (BOOL)isLeapMonth { return _leap; }
- (void)setLeapMonth:(BOOL)leap { _leap = leap, _leapSet = YES; }
- (BOOL)_apxLeapMonthIsSet { return _leapSet; }
- (BOOL)isRepeatedDay { return _repeated; }
- (void)setRepeatedDay:(BOOL)repeated { _repeated = repeated; }

- (void)setValue:(NSInteger)value forComponent:(NSCalendarUnit)unit {
  for (int i = 0; i < iCount; i++)
    if (component_units[i] == unit) _v[i] = value;
}
- (NSInteger)valueForComponent:(NSCalendarUnit)unit {
  for (int i = 0; i < iCount; i++)
    if (component_units[i] == unit) return _v[i];
  return UNDEFINED;
}
- (NSDate *)date { return [_calendar dateFromComponents:self]; }
- (BOOL)isValidDate { return _calendar && [self isValidDateInCalendar:_calendar]; }
- (BOOL)isValidDateInCalendar:(NSCalendar *)calendar {
  if (_v[iNanosecond] != UNDEFINED && (_v[iNanosecond] < 0 || _v[iNanosecond] >= 1000000000)) return NO;
  NSDate *date = [calendar dateFromComponents:self];
  if (!date) return NO;
  NSCalendar *c = [calendar copy];
  if (_timeZone) c.timeZone = _timeZone;
  NSCalendarUnit set = 0;
  for (int i = 0; i < iCount; i++)
    if (_v[i] != UNDEFINED && i != iNanosecond) set |= component_units[i];
  NSDateComponents *back = [c components:set fromDate:date];
  for (int i = 0; i < iCount; i++)
    if (set & component_units[i] && back->_v[i] != _v[i]) return NO;
  return YES;
}
- (id)copyWithZone:(NSZone *)zone {
  NSDateComponents *c = [[[self class] alloc] init];
  memcpy(c->_v, _v, sizeof _v);
  c->_leap = _leap, c->_leapSet = _leapSet, c->_repeated = _repeated, c->_calendar = _calendar, c->_timeZone = _timeZone;
  return c;
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSDateComponents class]]) return NO;
  NSDateComponents *o = object;
  return !memcmp(o->_v, _v, sizeof _v) && o->_leap == _leap && o->_repeated == _repeated &&
         (o->_calendar == _calendar || [o->_calendar isEqual:_calendar]) &&
         (o->_timeZone == _timeZone || [o->_timeZone isEqual:_timeZone]);
}
- (NSUInteger)hash {
  NSUInteger h = 0;
  for (int i = 0; i < iCount; i++) h = h * 31 + (NSUInteger)_v[i];
  return h;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  for (int i = 0; i < iCount; i++)
    if ([coder containsValueForKey:component_names[i]]) _v[i] = [coder decodeIntegerForKey:component_names[i]];
  _calendar = [coder decodeObjectOfClass:[NSCalendar class] forKey:@"NS.calendar"];
  _timeZone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timezone"];
  _leap = [coder decodeBoolForKey:@"NS.leapmonth"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  for (int i = 0; i < iCount; i++)
    if (_v[i] != UNDEFINED) [coder encodeInteger:_v[i] forKey:component_names[i]];
  if (_calendar) [coder encodeObject:_calendar forKey:@"NS.calendar"];
  if (_timeZone) [coder encodeObject:_timeZone forKey:@"NS.timezone"];
  if (_leap) [coder encodeBool:YES forKey:@"NS.leapmonth"];
}
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@: %p> {", [self class], self];
  if (_calendar) [s appendFormat:@"\n    Calendar: %@", _calendar];
  if (_timeZone) [s appendFormat:@"\n    TimeZone: %@", _timeZone];
  for (int i = 0; i < iCount; i++)
    if (_v[i] != UNDEFINED) [s appendFormat:@"\n    %@: %ld", component_names[i], _v[i]];
  if (_leapSet) [s appendFormat:@"\n    Leap month: %@", _leap ? @"yes" : @"no"];
  return [s stringByAppendingString:@"\n}"];
}
@end

// ---- NSCalendar ----
@interface NSCalendar () {
 @package
  NSCalendarIdentifier _identifier;
  NSLocale *_locale;
  NSTimeZone *_zone;
  int _first, _minimum;  // first weekday, minimum days in the first week
}
@end

// A date's time, within the 4.7 million years around now that the calendar's sums hold for.
static double time_of(NSDate *date) {
  double t = date.timeIntervalSinceReferenceDate;
  return t != t ? 0 : MAX(MIN(t, 1.5e14), -1.5e14);
}

@implementation NSCalendar

// The first day of the week that is "week 1" of a period starting at day start.
static long first_week(NSCalendar *c, long start) {
  long into = APXFloorMod(APXWeekday(start) - c->_first, 7);
  return start - into + (7 - into < c->_minimum ? 7 : 0);
}
static long week_year(NSCalendar *c, long days, long year, long *start) {
  long y = year + 1;
  while ((*start = first_week(c, APXDaysFromDate(y, 1, 1))) > days) y--;
  return y;
}
static long week_start(NSCalendar *c, long days) { return days - APXFloorMod(APXWeekday(days) - c->_first, 7); }
static NSInteger era_year(long year) { return year > 0 ? year : 1 - year; }

static void take_locale(NSCalendar *c) {
  c->_first = c->_minimum = 1;
  if ([c->_identifier isEqualToString:NSCalendarIdentifierISO8601]) {
    c->_first = 2, c->_minimum = 4;
  } else if (c->_locale) {
    const char *week = APXRootData("wk", APXLocaleRegion(c->_locale)) ?: APXRootData("wk", "001");
    c->_first = week[0] - '0', c->_minimum = week[1] - '0';
  }
}

+ (BOOL)supportsSecureCoding { return YES; }
+ (NSCalendar *)currentCalendar {
  NSCalendar *c = [[NSCalendar alloc] initWithCalendarIdentifier:NSLocale.currentLocale.calendarIdentifier];
  c.locale = NSLocale.currentLocale;
  return c;
}
+ (NSCalendar *)autoupdatingCurrentCalendar { return self.currentCalendar; }
+ (NSCalendar *)calendarWithIdentifier:(NSCalendarIdentifier)identifier {
  return [[self alloc] initWithCalendarIdentifier:identifier];
}
- (id)initWithCalendarIdentifier:(NSCalendarIdentifier)identifier {
  if (!(self = [super init])) return nil;
  if ([identifier isEqualToString:NSCalendarIdentifierISO8601]) {
    _identifier = NSCalendarIdentifierISO8601;
  } else if ([identifier isEqualToString:NSCalendarIdentifierGregorian]) {
    _identifier = NSCalendarIdentifierGregorian;
  } else {
    static NSSet *others;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      others =
          [NSSet setWithObjects:NSCalendarIdentifierBuddhist, NSCalendarIdentifierChinese, NSCalendarIdentifierCoptic,
                                NSCalendarIdentifierEthiopicAmeteMihret, NSCalendarIdentifierEthiopicAmeteAlem,
                                NSCalendarIdentifierHebrew, NSCalendarIdentifierIndian, NSCalendarIdentifierIslamic,
                                NSCalendarIdentifierIslamicCivil, NSCalendarIdentifierJapanese,
                                NSCalendarIdentifierPersian, NSCalendarIdentifierRepublicOfChina,
                                NSCalendarIdentifierIslamicTabular, NSCalendarIdentifierIslamicUmmAlQura, nil];
    });
    if (!identifier || ![others containsObject:identifier]) return nil;
    APXGap(self, _cmd, [@"calculates as Gregorian: " stringByAppendingString:identifier].UTF8String);
    _identifier = [identifier copy];
  }
  _zone = NSTimeZone.defaultTimeZone;
  take_locale(self);
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  self = [self initWithCalendarIdentifier:[coder decodeObjectOfClass:[NSString class] forKey:@"NS.identifier"]];
  if (!self) return nil;
  NSTimeZone *zone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timezone"];
  NSString *locale = [coder decodeObjectOfClass:[NSString class] forKey:@"NS.localeID"];
  if (zone) _zone = zone;
  if (locale) _locale = [NSLocale localeWithLocaleIdentifier:locale];
  _first = (int)[coder decodeIntegerForKey:@"NS.firstwkdy"];
  _minimum = (int)[coder decodeIntegerForKey:@"NS.mindays"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  // Through the accessors: Swift's subclass keeps these elsewhere.
  [coder encodeObject:self.calendarIdentifier forKey:@"NS.identifier"];
  [coder encodeObject:self.timeZone forKey:@"NS.timezone"];
  if (self.locale) [coder encodeObject:self.locale.localeIdentifier forKey:@"NS.localeID"];
  [coder encodeInteger:self.firstWeekday forKey:@"NS.firstwkdy"];
  [coder encodeInteger:self.minimumDaysInFirstWeek forKey:@"NS.mindays"];
}
- (id)copyWithZone:(NSZone *)zone {
  NSCalendar *c = [[NSCalendar alloc] initWithCalendarIdentifier:_identifier];
  c->_locale = _locale, c->_zone = _zone, c->_first = _first, c->_minimum = _minimum;
  return c;
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSCalendar class]]) return NO;
  NSCalendar *o = object;
  return [o.calendarIdentifier isEqualToString:self.calendarIdentifier] && [o.timeZone isEqual:self.timeZone] &&
         o.firstWeekday == self.firstWeekday && o.minimumDaysInFirstWeek == self.minimumDaysInFirstWeek &&
         (o.locale == self.locale || [o.locale isEqual:self.locale]);
}
- (NSUInteger)hash { return _identifier.hash ^ _zone.hash; }
- (NSString *)description {
  return [NSString
      stringWithFormat:@"<%@: %p> {identifier = %@, locale = %@, time zone = %@, first weekday = %d, minimum days in "
                       @"first week = %d}",
                       [self class], self, _identifier, _locale.localeIdentifier ?: @"", _zone.name, _first, _minimum];
}

- (NSCalendarIdentifier)calendarIdentifier { return _identifier; }
- (NSLocale *)locale { return _locale; }
- (void)setLocale:(NSLocale *)locale {
  _locale = [locale copy];
  take_locale(self);
}
- (NSTimeZone *)timeZone { return _zone; }
- (void)setTimeZone:(NSTimeZone *)zone { _zone = [zone copy] ?: NSTimeZone.defaultTimeZone; }
- (NSUInteger)firstWeekday { return _first; }
- (void)setFirstWeekday:(NSUInteger)day {
  if (day >= 1 && day <= 7) _first = (int)day;
}
- (NSUInteger)minimumDaysInFirstWeek { return _minimum; }
- (void)setMinimumDaysInFirstWeek:(NSUInteger)days {
  if (days >= 1 && days <= 7) _minimum = (int)days;
}

// ---- Names ----
- (NSArray<NSString *> *)apx_names:(const char *)prefix from:(int)first count:(int)count {
  int loc = APXLocaleIndex(self.locale ?: NSLocale.systemLocale);
  NSMutableArray *out = [NSMutableArray arrayWithCapacity:count];
  for (int i = first; i < first + count; i++)
    [out addObject:[NSString stringWithUTF8String:APXLocF(loc, "%s.%d", prefix, i) ?: ""]];
  return [out copy];
}
#define NAMES(name, prefix, first, n) \
  -(NSArray<NSString *> *)name { return [self apx_names:prefix from:first count:n]; }
NAMES(eraSymbols, "E.a", 0, 2)
NAMES(longEraSymbols, "E.w", 0, 2)
NAMES(monthSymbols, "M.fw", 1, 12)
NAMES(shortMonthSymbols, "M.fa", 1, 12)
NAMES(veryShortMonthSymbols, "M.fn", 1, 12)
NAMES(standaloneMonthSymbols, "M.sw", 1, 12)
NAMES(shortStandaloneMonthSymbols, "M.sa", 1, 12)
NAMES(veryShortStandaloneMonthSymbols, "M.sn", 1, 12)
NAMES(weekdaySymbols, "D.fw", 0, 7)
NAMES(shortWeekdaySymbols, "D.fa", 0, 7)
NAMES(veryShortWeekdaySymbols, "D.fn", 0, 7)
NAMES(standaloneWeekdaySymbols, "D.sw", 0, 7)
NAMES(shortStandaloneWeekdaySymbols, "D.sa", 0, 7)
NAMES(veryShortStandaloneWeekdaySymbols, "D.sn", 0, 7)
NAMES(quarterSymbols, "Q.fw", 1, 4)
NAMES(shortQuarterSymbols, "Q.fa", 1, 4)
NAMES(standaloneQuarterSymbols, "Q.sw", 1, 4)
NAMES(shortStandaloneQuarterSymbols, "Q.sa", 1, 4)
- (NSString *)AMSymbol { return APXLocString(APXLocaleIndex(self.locale ?: NSLocale.systemLocale), "P.fw.am"); }
- (NSString *)PMSymbol { return APXLocString(APXLocaleIndex(self.locale ?: NSLocale.systemLocale), "P.fw.pm"); }

// ---- Components ----
- (NSDateComponents *)components:(NSCalendarUnit)flags fromDate:(NSDate *)date {
  if (!date) return nil;
  NSDateComponents *c = [[NSDateComponents alloc] init];
  APXFields f = APXFieldsAt(time_of(date), _zone);
  if (flags & NSCalendarUnitEra) c->_v[iEra] = f.year > 0;
  if (flags & NSCalendarUnitYear) c->_v[iYear] = era_year(f.year);
  if (flags & NSCalendarUnitMonth) c->_v[iMonth] = f.month, c->_leapSet = YES;
  if (flags & NSCalendarUnitDay) c->_v[iDay] = f.day;
  if (flags & NSCalendarUnitDayOfYear) c->_v[iDayOfYear] = f.days - APXDaysFromDate(f.year, 1, 1) + 1;
  if (flags & NSCalendarUnitHour) c->_v[iHour] = f.hour;
  if (flags & NSCalendarUnitMinute) c->_v[iMinute] = f.minute;
  if (flags & NSCalendarUnitSecond) c->_v[iSecond] = f.second;
  if (flags & NSCalendarUnitNanosecond) c->_v[iNanosecond] = f.nanosecond;
  if (flags & NSCalendarUnitWeekday) c->_v[iWeekday] = f.weekday;
  if (flags & NSCalendarUnitWeekdayOrdinal) c->_v[iWeekdayOrdinal] = (f.day - 1) / 7 + 1;
  if (flags & NSCalendarUnitQuarter) c->_v[iQuarter] = (f.month - 1) / 3 + 1;
  if (flags & NSCalendarUnitWeekOfMonth)
    c->_v[iWeekOfMonth] = APXFloorDiv(f.days - first_week(self, f.days - f.day + 1), 7) + 1;
  if (flags & (NSCalendarUnitWeekOfYear | NSCalendarUnitYearForWeekOfYear | NSCalendarUnit_week)) {
    long start, y = week_year(self, f.days, f.year, &start);
    if (flags & (NSCalendarUnitWeekOfYear | NSCalendarUnit_week)) c->_v[iWeekOfYear] = (f.days - start) / 7 + 1;
    if (flags & NSCalendarUnitYearForWeekOfYear) c->_v[iYearForWeekOfYear] = y;
  }
  if (flags & NSCalendarUnitCalendar) c.calendar = self;
  if (flags & NSCalendarUnitTimeZone) c.timeZone = _zone;
  return c;
}
- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date {
  return [[self components:unit fromDate:date] valueForComponent:unit];
}
- (NSDateComponents *)componentsInTimeZone:(NSTimeZone *)zone fromDate:(NSDate *)date {
  NSCalendar *c = [self copy];
  c.timeZone = zone;
  NSCalendarUnit all = NSCalendarUnitCalendar | NSCalendarUnitTimeZone;
  for (int i = 0; i < iCount; i++) all |= component_units[i];
  return [c components:all fromDate:date];
}
- (void)getEra:(NSInteger *)era
          year:(NSInteger *)year
         month:(NSInteger *)month
           day:(NSInteger *)day
      fromDate:(NSDate *)date {
  APXFields f = APXFieldsAt(time_of(date), _zone);
  if (era) *era = f.year > 0;
  if (year) *year = era_year(f.year);
  if (month) *month = f.month;
  if (day) *day = f.day;
}
- (void)getEra:(NSInteger *)era
    yearForWeekOfYear:(NSInteger *)year
           weekOfYear:(NSInteger *)week
              weekday:(NSInteger *)weekday
             fromDate:(NSDate *)date {
  NSDateComponents *c = [self
      components:NSCalendarUnitEra | NSCalendarUnitYearForWeekOfYear | NSCalendarUnitWeekOfYear | NSCalendarUnitWeekday
        fromDate:date];
  if (era) *era = c.era;
  if (year) *year = c.yearForWeekOfYear;
  if (week) *week = c.weekOfYear;
  if (weekday) *weekday = c.weekday;
}
- (void)getHour:(NSInteger *)hour
         minute:(NSInteger *)minute
         second:(NSInteger *)second
     nanosecond:(NSInteger *)nanosecond
       fromDate:(NSDate *)date {
  APXFields f = APXFieldsAt(time_of(date), _zone);
  if (hour) *hour = f.hour;
  if (minute) *minute = f.minute;
  if (second) *second = f.second;
  if (nanosecond) *nanosecond = f.nanosecond;
}

static NSInteger value_or(NSInteger v, NSInteger fallback) { return v == UNDEFINED ? fallback : v; }

// The day of a set of components (missing ones: the first of their kind), as ICU resolves them: a day of the month wins
// over weeks and weekdays.
static long resolve_day(NSCalendar *c, const NSInteger *v) {
  NSInteger year = value_or(v[iYear], 1);
  year = MAX(MIN(year, 5000000), -5000000);
  if (v[iEra] == 0) year = 1 - year;
  BOOL weeks = v[iWeekOfYear] != UNDEFINED || v[iYearForWeekOfYear] != UNDEFINED;
  if (v[iDay] == UNDEFINED && v[iWeekdayOrdinal] == UNDEFINED && v[iWeekOfMonth] == UNDEFINED && weeks &&
      (v[iMonth] == UNDEFINED || v[iWeekOfYear] != UNDEFINED)) {
    if (v[iYearForWeekOfYear] != UNDEFINED) year = v[iYearForWeekOfYear];
    long start = first_week(c, APXDaysFromDate(year, 1, 1)) + (value_or(v[iWeekOfYear], 1) - 1) * 7;
    return start + APXFloorMod(value_or(v[iWeekday], c->_first) - c->_first, 7);
  }
  if (v[iDayOfYear] != UNDEFINED && v[iMonth] == UNDEFINED && v[iDay] == UNDEFINED && v[iWeekday] == UNDEFINED)
    return APXDaysFromDate(year, 1, 1) + v[iDayOfYear] - 1;
  NSInteger month = value_or(v[iMonth], 1) - 1;
  year += APXFloorDiv(month, 12);
  long first = APXDaysFromDate(year, (int)APXFloorMod(month, 12) + 1, 1);
  if (v[iDay] == UNDEFINED && v[iWeekday] != UNDEFINED) {
    if (v[iWeekdayOrdinal] != UNDEFINED) {
      if (v[iWeekdayOrdinal] < 0) {  // counted from the end of the month
        long last = first + APXDaysInMonth(year, (int)APXFloorMod(month, 12) + 1) - 1;
        return last - APXFloorMod(APXWeekday(last) - v[iWeekday], 7) + (v[iWeekdayOrdinal] + 1) * 7;
      }
      return first + APXFloorMod(v[iWeekday] - APXWeekday(first), 7) + (v[iWeekdayOrdinal] - 1) * 7;
    }
    return first_week(c, first) + (value_or(v[iWeekOfMonth], 1) - 1) * 7 + APXFloorMod(v[iWeekday] - c->_first, 7);
  }
  if (v[iDay] == UNDEFINED && v[iWeekOfMonth] != UNDEFINED)
    return first_week(c, first) + (v[iWeekOfMonth] - 1) * 7;
  // The calendar date as such, so that the days dropped in October 1582 stay dropped.
  return APXDaysFromDate(year, (int)APXFloorMod(month, 12) + 1, value_or(v[iDay], 1));
}

- (NSDate *)dateFromComponents:(NSDateComponents *)comps {
  if (!comps) return nil;
  const NSInteger *v = comps->_v;
  double local = (double)resolve_day(self, v) * 86400 + (double)value_or(v[iHour], 0) * 3600 +
                 (double)value_or(v[iMinute], 0) * 60 + value_or(v[iSecond], 0);
  double t = APXReferenceFromLocal(local, comps.timeZone ?: _zone, NO);
  if (v[iNanosecond] != UNDEFINED) t += v[iNanosecond] * 1e-9;
  return [NSDate dateWithTimeIntervalSinceReferenceDate:t];
}
- (NSDate *)dateWithEra:(NSInteger)era
                   year:(NSInteger)year
                  month:(NSInteger)month
                    day:(NSInteger)day
                   hour:(NSInteger)hour
                 minute:(NSInteger)minute
                 second:(NSInteger)second
             nanosecond:(NSInteger)nanosecond {
  NSDateComponents *c = [NSDateComponents new];
  c.era = era, c.year = year, c.month = month, c.day = day;
  c.hour = hour, c.minute = minute, c.second = second, c.nanosecond = nanosecond;
  return [self dateFromComponents:c];
}
- (NSDate *)dateWithEra:(NSInteger)era
      yearForWeekOfYear:(NSInteger)year
             weekOfYear:(NSInteger)week
                weekday:(NSInteger)weekday
                   hour:(NSInteger)hour
                 minute:(NSInteger)minute
                 second:(NSInteger)second
             nanosecond:(NSInteger)nanosecond {
  NSDateComponents *c = [NSDateComponents new];
  c.era = era, c.yearForWeekOfYear = year, c.weekOfYear = week, c.weekday = weekday;
  c.hour = hour, c.minute = minute, c.second = second, c.nanosecond = nanosecond;
  return [self dateFromComponents:c];
}

// ---- Adding ----
static double unit_seconds(NSCalendarUnit unit) {
  return unit == NSCalendarUnitHour ? 3600 : unit == NSCalendarUnitMinute ? 60 : unit == NSCalendarUnitSecond ? 1
         : unit == NSCalendarUnitNanosecond ? 1e-9 : 0;
}

static double add_unit(NSCalendar *c, double t, long n, NSCalendarUnit unit, BOOL wrap) {
  if (!n) return t;
  double seconds = unit_seconds(unit);
  if (seconds && !wrap) return t + n * seconds;
  APXFields f = APXFieldsAt(t, c->_zone);
  long days = f.days, clock = f.hour * 3600 + f.minute * 60 + f.second;
  n = MAX(MIN(n, 100000000000L), -100000000000L);
  if (unit == NSCalendarUnitYear || unit == NSCalendarUnitMonth || unit == NSCalendarUnitQuarter) {
    long y = f.year, m = f.month - 1;
    if (unit == NSCalendarUnitYear) {
      y += n;
    } else {
      m += unit == NSCalendarUnitQuarter ? n * 3 : n;
      if (!wrap) y += APXFloorDiv(m, 12);
      m = APXFloorMod(m, 12);
    }
    y = MAX(MIN(y, 5000000), -5000000);
    days = APXDaysFromDate(y, (int)m + 1, MIN(f.day, APXDaysInMonth(y, (int)m + 1)));
  } else if (unit == NSCalendarUnitYearForWeekOfYear) {
    long start, y = week_year(c, days, f.year, &start), week = (days - start) / 7, day = (days - start) % 7;
    long to = first_week(c, APXDaysFromDate(y + n, 1, 1)), next = first_week(c, APXDaysFromDate(y + n + 1, 1, 1));
    days = to + MIN(week, (next - to) / 7 - 1) * 7 + day;
  } else if (unit == NSCalendarUnitDay && wrap) {
    days += APXFloorMod(f.day - 1 + n, APXDaysInMonth(f.year, f.month)) - (f.day - 1);
  } else if (unit == NSCalendarUnitWeekday && wrap) {
    long start = week_start(c, days);
    days = start + APXFloorMod(days - start + n, 7);
  } else if (unit == NSCalendarUnitDay || unit == NSCalendarUnitWeekday) {
    days += n;
  } else if (unit & WEEK_UNITS) {
    if (wrap && unit == NSCalendarUnitWeekOfYear) {
      long start, y = week_year(c, days, f.year, &start),
                  weeks = (first_week(c, APXDaysFromDate(y + 1, 1, 1)) - start) / 7;
      days = start + APXFloorMod((days - start) / 7 + n, weeks) * 7 + (days - start) % 7;
    } else {
      days += n * 7;
    }
  } else if (unit == NSCalendarUnitHour) {
    clock = APXFloorMod(f.hour + n, 24) * 3600 + clock % 3600;
  } else if (unit == NSCalendarUnitMinute) {
    clock = clock - f.minute * 60 + APXFloorMod(f.minute + n, 60) * 60;
  } else if (unit == NSCalendarUnitSecond) {
    clock = clock - f.second + APXFloorMod(f.second + n, 60);
  } else {
    return t;
  }
  return APXReferenceFromLocal((double)days * 86400 + clock, c->_zone, NO) + (t - floor(t));
}
- (NSDate *)apx_adding:(long)n unit:(NSCalendarUnit)unit to:(NSDate *)date {
  return [NSDate dateWithTimeIntervalSinceReferenceDate:add_unit(self, time_of(date), n, unit, NO)];
}
- (NSDate *)dateByAddingUnit:(NSCalendarUnit)unit
                       value:(NSInteger)value
                      toDate:(NSDate *)date
                     options:(NSCalendarOptions)options {
  if (!date) return nil;
  return [NSDate dateWithTimeIntervalSinceReferenceDate:add_unit(self, time_of(date), value, unit,
                                                                 (options & NSCalendarWrapComponents) != 0)];
}

static const int largest_first[] = {
    iYear, iYearForWeekOfYear, iQuarter, iMonth,  iWeekOfYear, iWeekOfMonth, iWeekdayOrdinal,
    iDay,  iWeekday,           iHour,    iMinute, iSecond,     iNanosecond};
#define EACH_UNIT(k) for (size_t k = 0; k < sizeof largest_first / sizeof *largest_first; k++)

- (NSDate *)dateByAddingComponents:(NSDateComponents *)comps toDate:(NSDate *)date options:(NSCalendarOptions)options {
  if (!date || !comps) return nil;
  double t = time_of(date);
  EACH_UNIT(k) {
    int i = largest_first[k];
    if (comps->_v[i] != UNDEFINED)
      t = add_unit(self, t, comps->_v[i], component_units[i], (options & NSCalendarWrapComponents) != 0);
  }
  return [NSDate dateWithTimeIntervalSinceReferenceDate:t];
}

- (NSDateComponents *)components:(NSCalendarUnit)flags
                        fromDate:(NSDate *)start
                          toDate:(NSDate *)end
                         options:(NSCalendarOptions)options {
  if (!start || !end) return nil;
  NSDateComponents *out = [NSDateComponents new];
  double t = time_of(start), to = time_of(end);
  int sign = to >= t ? 1 : -1;
  if (flags & NSCalendarUnitEra) out.era = 0;
  if (flags & NSCalendarUnit_week) flags |= NSCalendarUnitWeekOfYear;
  EACH_UNIT(k) {
    int i = largest_first[k];
    NSCalendarUnit unit = component_units[i];
    if (!(flags & unit)) continue;
    double seconds = unit_seconds(unit);
    long n;
    if (seconds) {
      n = unit == NSCalendarUnitNanosecond ? lround((to - t) * 1e9) : (long)trunc((to - t) / seconds);
    } else {
      APXFields a = APXFieldsAt(t, _zone), b = APXFieldsAt(to, _zone);
      n = unit == NSCalendarUnitYear || unit == NSCalendarUnitYearForWeekOfYear ? b.year - a.year
          : unit == NSCalendarUnitMonth ? (b.year - a.year) * 12 + b.month - a.month
          : unit == NSCalendarUnitQuarter ? ((b.year - a.year) * 12 + b.month - a.month) / 3
          : unit & WEEK_UNITS ? (b.days - a.days) / 7 : b.days - a.days;
      while (n * sign > 0 && (add_unit(self, t, n, unit, NO) - to) * sign > 0) n -= sign;
      while ((add_unit(self, t, n + sign, unit, NO) - to) * sign <= 0) n += sign;
    }
    out->_v[i] = n;
    t = add_unit(self, t, n, unit, NO);
  }
  return out;
}
- (NSDateComponents *)components:(NSCalendarUnit)flags
              fromDateComponents:(NSDateComponents *)start
                toDateComponents:(NSDateComponents *)end
                         options:(NSCalendarOptions)options {
  return [self components:flags fromDate:[self dateFromComponents:start] toDate:[self dateFromComponents:end]
                  options:options];
}

// ---- Ranges ----
// Start (and length) of the unit around t.
static BOOL unit_around(NSCalendar *c, NSCalendarUnit unit, double t, double *start, double *length) {
  APXFields f = APXFieldsAt(t, c->_zone);
  double whole = floor(t), clock = f.minute * 60 + f.second;
  long a, b;
  if (unit == NSCalendarUnitHour) return *start = whole - clock, *length = 3600, YES;
  if (unit == NSCalendarUnitMinute) return *start = whole - f.second, *length = 60, YES;
  if (unit == NSCalendarUnitSecond) return *start = whole, *length = 1, YES;
  if (unit == NSCalendarUnitNanosecond) return *start = floor(t * 1e9) * 1e-9, *length = 1e-9, YES;
  if (unit == NSCalendarUnitDay || unit == NSCalendarUnitWeekday) {
    a = f.days, b = a + 1;
  } else if (unit & (NSCalendarUnitWeekOfYear | NSCalendarUnitWeekOfMonth | NSCalendarUnit_week)) {
    a = week_start(c, f.days), b = a + 7;
  } else if (unit == NSCalendarUnitWeekdayOrdinal) {
    a = f.days - (f.day - 1) % 7, b = a + 7;
  } else if (unit == NSCalendarUnitMonth || unit == NSCalendarUnitQuarter) {
    int m = unit == NSCalendarUnitMonth ? f.month : (f.month - 1) / 3 * 3 + 1,
        n = m + (unit == NSCalendarUnitMonth ? 1 : 3);
    a = APXDaysFromDate(f.year, m, 1), b = APXDaysFromDate(f.year + (n > 12), n > 12 ? n - 12 : n, 1);
  } else if (unit == NSCalendarUnitYear) {
    a = APXDaysFromDate(f.year, 1, 1), b = APXDaysFromDate(f.year + 1, 1, 1);
  } else if (unit == NSCalendarUnitYearForWeekOfYear) {
    long y = week_year(c, f.days, f.year, &a);
    b = first_week(c, APXDaysFromDate(y + 1, 1, 1));
  } else if (unit == NSCalendarUnitEra) {
    a = APXDaysFromDate(1, 1, 1);
    if (f.year <= 0) a = APXDaysFromDate(-4712, 1, 1);
    b = f.year <= 0 ? APXDaysFromDate(1, 1, 1) : APXDaysFromDate(144684, 1, 1);
  } else {
    return NO;
  }
  *start = APXReferenceFromLocal(a * 86400.0, c->_zone, NO);
  *length = APXReferenceFromLocal(b * 86400.0, c->_zone, NO) - *start;
  return YES;
}
- (BOOL)rangeOfUnit:(NSCalendarUnit)unit
          startDate:(NSDate **)datep
           interval:(NSTimeInterval *)tip
            forDate:(NSDate *)date {
  double start, length;
  if (!date || !unit_around(self, unit, time_of(date), &start, &length)) return NO;
  if (datep) *datep = [NSDate dateWithTimeIntervalSinceReferenceDate:start];
  if (tip) *tip = length;
  return YES;
}
- (NSDate *)startOfDayForDate:(NSDate *)date {
  double start, length;
  unit_around(self, NSCalendarUnitDay, time_of(date), &start, &length);
  return [NSDate dateWithTimeIntervalSinceReferenceDate:start];
}

- (NSRange)minimumRangeOfUnit:(NSCalendarUnit)unit {
  switch (unit) {
    case NSCalendarUnitEra: return NSMakeRange(0, 2);
    case NSCalendarUnitYear: case NSCalendarUnitYearForWeekOfYear: return NSMakeRange(1, 140742);
    case NSCalendarUnitDay: return NSMakeRange(1, 28);
    case NSCalendarUnitWeekOfYear: return NSMakeRange(1, 52);
    case NSCalendarUnitWeekOfMonth: return NSMakeRange(1, 4);
    case NSCalendarUnitWeekdayOrdinal: return NSMakeRange(1, 4);
    default: return [self maximumRangeOfUnit:unit];
  }
}
- (NSRange)maximumRangeOfUnit:(NSCalendarUnit)unit {
  switch (unit) {
    case NSCalendarUnitEra: return NSMakeRange(0, 2);
    case NSCalendarUnitYear: case NSCalendarUnitYearForWeekOfYear: return NSMakeRange(1, 144683);
    case NSCalendarUnitMonth: return NSMakeRange(1, 12);
    case NSCalendarUnitDay: return NSMakeRange(1, 31);
    case NSCalendarUnitHour: return NSMakeRange(0, 24);
    case NSCalendarUnitMinute: case NSCalendarUnitSecond: return NSMakeRange(0, 60);
    case NSCalendarUnitNanosecond: return NSMakeRange(0, 1000000000);
    case NSCalendarUnitWeekday: return NSMakeRange(1, 7);
    case NSCalendarUnitWeekdayOrdinal: return NSMakeRange(1, 5);
    case NSCalendarUnitQuarter: return NSMakeRange(1, 4);
    case NSCalendarUnitWeekOfMonth: return NSMakeRange(1, 6);
    case NSCalendarUnitWeekOfYear: return NSMakeRange(1, 53);
    default: return NSMakeRange(NSNotFound, 0);
  }
}

#define LARGER_THAN_DAY                                                                               \
  (NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitYearForWeekOfYear | NSCalendarUnitQuarter | \
   NSCalendarUnitMonth | WEEK_UNITS)
- (NSRange)rangeOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date {
  NSRange none = NSMakeRange(NSNotFound, 0);
  if (!date) return none;
  APXFields f = APXFieldsAt(time_of(date), _zone);
  double start, length;
  if (!unit_around(self, larger, time_of(date), &start, &length)) return none;
  long a = APXFieldsAt(start, _zone).days, days = lround(length / 86400);
  switch (smaller) {
    case NSCalendarUnitSecond:
    case NSCalendarUnitMinute: return [self maximumRangeOfUnit:smaller];
    case NSCalendarUnitHour: return larger & (LARGER_THAN_DAY | NSCalendarUnitDay) ? NSMakeRange(0, 24) : none;
    case NSCalendarUnitWeekday: return larger & LARGER_THAN_DAY ? NSMakeRange(1, 7) : none;
    case NSCalendarUnitDay:
      if (larger & (NSCalendarUnitWeekOfYear | NSCalendarUnitWeekOfMonth)) {  // the days of this month in the week
        long first = f.days - f.day + 1, last = first + APXDaysInMonth(f.year, f.month), from = MAX(a, first);
        return NSMakeRange(from - first + 1, MIN(a + 7, last) - from);
      }
      return larger & LARGER_THAN_DAY ? NSMakeRange(1, days) : none;
    case NSCalendarUnitMonth:
      if (larger == NSCalendarUnitQuarter) return NSMakeRange((f.month - 1) / 3 * 3 + 1, 3);
      return larger & (NSCalendarUnitYear | NSCalendarUnitEra) ? NSMakeRange(1, 12) : none;
    case NSCalendarUnitQuarter: return larger & (NSCalendarUnitYear | NSCalendarUnitEra) ? NSMakeRange(1, 4) : none;
    case NSCalendarUnitWeekdayOrdinal:
      return larger & LARGER_THAN_DAY ? NSMakeRange(1, larger == NSCalendarUnitMonth ? (days + 6) / 7 : 5) : none;
    case NSCalendarUnitWeekOfMonth:
      if (larger != NSCalendarUnitMonth) return larger & LARGER_THAN_DAY ? NSMakeRange(1, 5) : none;
      return NSMakeRange(1, (week_start(self, a + days - 1) - week_start(self, a)) / 7 + 1);
    case NSCalendarUnitWeekOfYear: {
      if (larger == NSCalendarUnitYear || larger == NSCalendarUnitYearForWeekOfYear) {
        long from, y = larger == NSCalendarUnitYear ? f.year : week_year(self, f.days, f.year, &from);
        from = first_week(self, APXDaysFromDate(y, 1, 1));
        return NSMakeRange(1, (first_week(self, APXDaysFromDate(y + 1, 1, 1)) - from) / 7);
      }
      if (larger != NSCalendarUnitMonth && larger != NSCalendarUnitQuarter) return none;
      long from;
      week_year(self, a, f.year, &from);
      return NSMakeRange((a - from) / 7 + 1, (week_start(self, a + days - 1) - week_start(self, a)) / 7 + 1);
    }
    case NSCalendarUnitYear: return larger == NSCalendarUnitEra ? NSMakeRange(1, 144683) : none;
    default: return none;
  }
}

- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date {
  double t = time_of(date), start, length, seconds = unit_seconds(smaller);
  if (!date || smaller == larger || !unit_around(self, larger, t, &start, &length)) return NSNotFound;
  if (seconds) return length < seconds ? NSNotFound : (NSUInteger)floor((t - start) / seconds) + 1;
  if (!(larger & LARGER_THAN_DAY)) return NSNotFound;
  APXFields f = APXFieldsAt(t, _zone), a = APXFieldsAt(start, _zone);
  switch (smaller) {
    case NSCalendarUnitDay:
    case NSCalendarUnitWeekday:
      if (smaller == NSCalendarUnitWeekday && !(larger & WEEK_UNITS)) return (f.days - a.days) / 7 + 1;
      return f.days - a.days + 1;
    case NSCalendarUnitWeekOfYear:
    case NSCalendarUnitWeekOfMonth: return APXFloorDiv(f.days - first_week(self, a.days), 7) + 1;
    case NSCalendarUnitWeekdayOrdinal: return (f.days - a.days) / 7 + 1;
    case NSCalendarUnitMonth: return larger & WEEK_UNITS ? NSNotFound : (f.year - a.year) * 12 + f.month - a.month + 1;
    case NSCalendarUnitQuarter:
      return larger & (WEEK_UNITS | NSCalendarUnitMonth) ? NSNotFound
                                                         : (f.year - a.year) * 4 + (f.month - a.month) / 3 + 1;
    case NSCalendarUnitYear:
    case NSCalendarUnitYearForWeekOfYear: return larger == NSCalendarUnitEra ? era_year(f.year) : NSNotFound;
    default: return NSNotFound;
  }
}

// ---- Comparing ----
- (NSComparisonResult)compareDate:(NSDate *)a toDate:(NSDate *)b toUnitGranularity:(NSCalendarUnit)unit {
  double x = time_of(a), y = time_of(b), length;
  if (!unit_around(self, unit, x, &x, &length) || !unit_around(self, unit, y, &y, &length)) return [a compare:b];
  return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isDate:(NSDate *)a equalToDate:(NSDate *)b toUnitGranularity:(NSCalendarUnit)unit {
  return [self compareDate:a toDate:b toUnitGranularity:unit] == NSOrderedSame;
}
- (BOOL)isDate:(NSDate *)a inSameDayAsDate:(NSDate *)b {
  return [self isDate:a equalToDate:b toUnitGranularity:NSCalendarUnitDay];
}
- (long)apx_daysFromToday:(NSDate *)date {
  return APXFieldsAt(time_of(date), _zone).days - APXFieldsAt(CFAbsoluteTimeGetCurrent(), _zone).days;
}
- (BOOL)isDateInToday:(NSDate *)date { return [self apx_daysFromToday:date] == 0; }
- (BOOL)isDateInYesterday:(NSDate *)date { return [self apx_daysFromToday:date] == -1; }
- (BOOL)isDateInTomorrow:(NSDate *)date { return [self apx_daysFromToday:date] == 1; }

static BOOL is_weekend(NSCalendar *c, int weekday) {
  const char *week = APXRootData("wk", APXLocaleRegion(c->_locale)) ?: APXRootData("wk", "001");
  int from = week[2] - '0', to = week[3] - '0';
  return from <= to ? weekday >= from && weekday <= to : weekday >= from || weekday <= to;
}
- (BOOL)isDateInWeekend:(NSDate *)date {
  return is_weekend(self, APXFieldsAt(time_of(date), _zone).weekday);
}
- (BOOL)rangeOfWeekendStartDate:(NSDate **)datep interval:(NSTimeInterval *)tip containingDate:(NSDate *)date {
  long days = APXFieldsAt(time_of(date), _zone).days, end = days + 1;
  if (!is_weekend(self, APXWeekday(days))) return NO;
  while (is_weekend(self, APXWeekday(days - 1))) days--;
  while (is_weekend(self, APXWeekday(end))) end++;
  double start = APXReferenceFromLocal(days * 86400.0, _zone, NO);
  if (datep) *datep = [NSDate dateWithTimeIntervalSinceReferenceDate:start];
  if (tip) *tip = APXReferenceFromLocal(end * 86400.0, _zone, NO) - start;
  return YES;
}
- (BOOL)nextWeekendStartDate:(NSDate **)datep
                    interval:(NSTimeInterval *)tip
                     options:(NSCalendarOptions)options
                   afterDate:(NSDate *)date {
  long days = APXFieldsAt(time_of(date), _zone).days;
  int step = options & NSCalendarSearchBackwards ? -1 : 1;
  while (is_weekend(self, APXWeekday(days))) days += step;
  while (!is_weekend(self, APXWeekday(days))) days += step;
  return [self
      rangeOfWeekendStartDate:datep
                     interval:tip
               containingDate:[NSDate dateWithTimeIntervalSinceReferenceDate:APXReferenceFromLocal(
                                                                                 days * 86400.0 + 43200, _zone, NO)]];
}

// ---- Searching ----
static BOOL day_matches(NSCalendar *c, long days, const NSInteger *v) {
  if (v[iWeekday] != UNDEFINED && APXWeekday(days) != v[iWeekday]) return NO;
  if (v[iEra] == UNDEFINED && v[iYear] == UNDEFINED && v[iMonth] == UNDEFINED && v[iDay] == UNDEFINED &&
      v[iQuarter] == UNDEFINED && v[iWeekdayOrdinal] == UNDEFINED && v[iWeekOfMonth] == UNDEFINED &&
      v[iWeekOfYear] == UNDEFINED && v[iYearForWeekOfYear] == UNDEFINED)
    return YES;
  long year, start;
  int month, day;
  APXDateFromDays(days, &year, &month, &day);
  if (v[iMonth] != UNDEFINED && month != v[iMonth]) return NO;
  if (v[iDay] != UNDEFINED && day != v[iDay]) return NO;
  if (v[iYear] != UNDEFINED && era_year(year) != v[iYear]) return NO;
  if (v[iEra] != UNDEFINED && (year > 0) != v[iEra]) return NO;
  if (v[iQuarter] != UNDEFINED && (month - 1) / 3 + 1 != v[iQuarter]) return NO;
  if (v[iWeekdayOrdinal] != UNDEFINED && (day - 1) / 7 + 1 != v[iWeekdayOrdinal]) return NO;
  if (v[iWeekOfMonth] != UNDEFINED && APXFloorDiv(days - first_week(c, days - day + 1), 7) + 1 != v[iWeekOfMonth])
    return NO;
  if (v[iWeekOfYear] != UNDEFINED || v[iYearForWeekOfYear] != UNDEFINED) {
    long y = week_year(c, days, year, &start);
    if (v[iWeekOfYear] != UNDEFINED && (days - start) / 7 + 1 != v[iWeekOfYear]) return NO;
    if (v[iYearForWeekOfYear] != UNDEFINED && y != v[iYearForWeekOfYear]) return NO;
  }
  return YES;
}
- (BOOL)date:(NSDate *)date matchesComponents:(NSDateComponents *)comps {
  APXFields f = APXFieldsAt(time_of(date), comps.timeZone ?: _zone);
  const NSInteger *v = comps->_v;
  return day_matches(self, f.days, v) && (v[iHour] == UNDEFINED || v[iHour] == f.hour) &&
         (v[iMinute] == UNDEFINED || v[iMinute] == f.minute) && (v[iSecond] == UNDEFINED || v[iSecond] == f.second) &&
         (v[iNanosecond] == UNDEFINED || labs(v[iNanosecond] - f.nanosecond) <= 1000);
}

// The local clock time on that day under the options: NAN when it is skipped there and only exact matches count.
static double resolve_clock(NSCalendar *c, NSTimeZone *zone, long days, long clock, NSCalendarOptions o, BOOL *exact) {
  double local = days * 86400.0 + clock, t = APXReferenceFromLocal(local, zone, (o & NSCalendarMatchLast) != 0);
  int offset = APXZoneOffset(zone, t, NULL);
  *exact = t + UNIX_TO_REFERENCE + offset == local;
  if (*exact) return t;
  if (o & NSCalendarMatchStrictly) return NAN;
  double gap = t + UNIX_TO_REFERENCE + offset - local;  // t is already moved forward by it
  if (o & NSCalendarMatchPreviousTimePreservingSmallerUnits) return t - gap;
  if (o & NSCalendarMatchNextTimePreservingSmallerUnits) return t;
  // The first moment after the gap.
  double low = t - 7200, high = t;
  int before = APXZoneOffset(zone, low, NULL);
  while (high - low > 1) {
    double mid = floor((low + high) / 2);
    if (APXZoneOffset(zone, mid, NULL) == before) low = mid;
    else high = mid;
  }
  return high;
}

- (void)enumerateDatesStartingAfterDate:(NSDate *)start
                     matchingComponents:(NSDateComponents *)comps
                                options:(NSCalendarOptions)opts
                             usingBlock:(void(NS_NOESCAPE ^)(NSDate *date, BOOL exactMatch, BOOL *stop))block {
  if (!start || !comps) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  int policies = !!(opts & NSCalendarMatchStrictly) + !!(opts & NSCalendarMatchNextTime) +
                 !!(opts & NSCalendarMatchNextTimePreservingSmallerUnits) +
                 !!(opts & NSCalendarMatchPreviousTimePreservingSmallerUnits);
  if (!policies)
    APXRaise(NSInvalidArgumentException,
             @"*** %@: Exactly one option from the set {NSCalendarMatchPreviousTimePreservingSmallerUnits, "
             @"NSCalendarMatchNextTimePreservingSmallerUnits, NSCalendarMatchNextTime, NSCalendarMatchStrictly} must "
             @"be specified.",
             APXMethodName(self, _cmd));
  NSTimeZone *zone = comps.timeZone ?: _zone;
  const NSInteger *v = comps->_v;
  BOOL back = (opts & NSCalendarSearchBackwards) != 0, strict = (opts & NSCalendarMatchStrictly) != 0;
  BOOL wantsDay = NO, anything = NO;
  for (int i = 0; i < iCount; i++) {
    if (v[i] == UNDEFINED) continue;
    anything = YES;
    if (i < iHour || i > iNanosecond) wantsDay = YES;
  }
  if (!anything) return;
  double from = time_of(start), last = from;
  long day = APXFieldsAt(from, zone).days;
  // Which clock times of a day match: units above the largest given one take every value, those below it are zero.
  BOOL clockGiven =
      v[iHour] != UNDEFINED || v[iMinute] != UNDEFINED || v[iSecond] != UNDEFINED || v[iNanosecond] != UNDEFINED;
  int h0 = 0, h1 = 0, m0 = 0, m1 = 0, s0 = 0, s1 = 0;
  if (v[iHour] != UNDEFINED) h0 = h1 = (int)v[iHour];
  else if (clockGiven && !wantsDay) h1 = 23;
  if (v[iMinute] != UNDEFINED) m0 = m1 = (int)v[iMinute];
  else if (v[iHour] == UNDEFINED && clockGiven && !wantsDay) m1 = 59;
  if (v[iSecond] != UNDEFINED) s0 = s1 = (int)v[iSecond];
  else if (v[iNanosecond] != UNDEFINED && v[iHour] == UNDEFINED && v[iMinute] == UNDEFINED) s1 = 59;
  if (h0 < 0 || h1 > 23 || m0 < 0 || m1 > 59 || s0 < 0 || s1 > 59) return;
  double fraction = v[iNanosecond] == UNDEFINED ? 0 : v[iNanosecond] * 1e-9;
  BOOL yearGiven = v[iYear] != UNDEFINED || v[iYearForWeekOfYear] != UNDEFINED;
  if (yearGiven) {  // no need to walk there day by day
    long target = v[iYear] != UNDEFINED ? (v[iEra] == 0 ? 1 - v[iYear] : v[iYear]) : v[iYearForWeekOfYear];
    long first = APXDaysFromDate(target, 1, 1) - 10, end = APXDaysFromDate(target + 1, 1, 1) + 10;
    if (back ? day < first : day > end) return;
    day = back ? MIN(day, end) : MAX(day, first);
  }
  BOOL stop = NO;
  // February 29 comes back within 8 years; a combination that has not come up in 100 never will.
  for (long left = yearGiven ? 400 : 36600; left > 0 && !stop; left--, day += back ? -1 : 1) {
    long at = day;
    BOOL exactDay = !wantsDay || day_matches(self, day, v);
    if (!exactDay) {
      // A day this month does not have (June 31, February 29): the next day, or the last one with the "previous"
      // option.
      if (strict || v[iDay] == UNDEFINED || v[iDay] < 29 || v[iDay] > 31 || v[iWeekday] != UNDEFINED) continue;
      long year;
      int month, d;
      APXDateFromDays(day, &year, &month, &d);
      int size = APXDaysInMonth(year, month);
      if (d != size || v[iDay] <= size) continue;
      if ((v[iMonth] != UNDEFINED && v[iMonth] != month) || (v[iYear] != UNDEFINED && v[iYear] != era_year(year)))
        continue;
      if (!(opts & NSCalendarMatchPreviousTimePreservingSmallerUnits)) at = day + 1;
    }
    for (int hi = 0; hi <= h1 - h0 && !stop; hi++) {
      int h = back ? h1 - hi : h0 + hi;
      for (int mi = 0; mi <= m1 - m0 && !stop; mi++) {
        int m = back ? m1 - mi : m0 + mi;
        for (int si = 0; si <= s1 - s0 && !stop; si++) {
          int s = back ? s1 - si : s0 + si;
          BOOL exact;
          long clock = !exactDay && opts & NSCalendarMatchNextTime ? 0 : h * 3600 + m * 60 + s;
          double t = resolve_clock(self, zone, at, clock, opts, &exact) + fraction;
          if (t != t || (back ? t >= last : t <= last)) continue;
          last = t;
          block([NSDate dateWithTimeIntervalSinceReferenceDate:t], exact && exactDay, &stop);
        }
      }
    }
    if (left < 36600 - 3000 && last == from && !yearGiven) break;  // nothing in 8 years
  }
}
- (NSDate *)nextDateAfterDate:(NSDate *)date
           matchingComponents:(NSDateComponents *)comps
                      options:(NSCalendarOptions)options {
  __block NSDate *found = nil;
  [self enumerateDatesStartingAfterDate:date matchingComponents:comps options:options
                             usingBlock:^(NSDate *d, BOOL exact, BOOL *stop) {
                               found = d;
                               *stop = YES;
                             }];
  return found;
}
- (NSDate *)nextDateAfterDate:(NSDate *)date
                 matchingUnit:(NSCalendarUnit)unit
                        value:(NSInteger)value
                      options:(NSCalendarOptions)options {
  NSDateComponents *c = [NSDateComponents new];
  [c setValue:value forComponent:unit];
  return [self nextDateAfterDate:date matchingComponents:c options:options];
}
- (NSDate *)nextDateAfterDate:(NSDate *)date
                 matchingHour:(NSInteger)hour
                       minute:(NSInteger)minute
                       second:(NSInteger)second
                      options:(NSCalendarOptions)options {
  NSDateComponents *c = [NSDateComponents new];
  c.hour = hour, c.minute = minute, c.second = second;
  return [self nextDateAfterDate:date matchingComponents:c options:options];
}
#define POLICIES (NSCalendarMatchStrictly | NSCalendarMatchNextTime | NSCalendarMatchNextTimePreservingSmallerUnits | \
                  NSCalendarMatchPreviousTimePreservingSmallerUnits)
- (NSDate *)dateBySettingUnit:(NSCalendarUnit)unit
                        value:(NSInteger)value
                       ofDate:(NSDate *)date
                      options:(NSCalendarOptions)options {
  if ([self component:unit fromDate:date] == value) return date;
  if (!(options & POLICIES)) options |= NSCalendarMatchNextTime;
  return [self nextDateAfterDate:date matchingUnit:unit value:value options:options];
}
- (NSDate *)dateBySettingHour:(NSInteger)hour
                       minute:(NSInteger)minute
                       second:(NSInteger)second
                       ofDate:(NSDate *)date
                      options:(NSCalendarOptions)options {
  if (!(options & POLICIES)) options |= NSCalendarMatchNextTime;
  NSDate *before = [[self startOfDayForDate:date] dateByAddingTimeInterval:-0.5];
  return [self nextDateAfterDate:before matchingHour:hour minute:minute second:second
                         options:options & ~NSCalendarSearchBackwards];
}
@end
