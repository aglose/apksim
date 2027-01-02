// Rules for events that repeat, and the days that they give.
//
// The days are counted by the Gregorian calendar, as numbers from 1 January 1970, one period of the rule (day, week, month or year) after the other: all
// that a rule says of a period gives a set of its days, and the positions choose among them.
//
// UNDOCUMENTED, so as RFC 5545 has it: a month or year without the day is left out; an event's own date counts as the first even if the rule does not
// give it; a week begins on Monday; the first week of a year has at least four days in it; days of the week with a number count within the months, if a
// yearly rule names months. The last date is one of the dates, if the rule gives it.
#import "EventKit_Private.h"
#include <stdlib.h>

@implementation EKRecurrenceEnd
+ (instancetype)recurrenceEndWithEndDate:(NSDate *)date {
  EKRecurrenceEnd *e = [self new];
  e->_endDate = [date copy];
  return e;
}
+ (instancetype)recurrenceEndWithOccurrenceCount:(NSUInteger)count {
  if (!count) [NSException raise:NSInvalidArgumentException format:@"A recurrence cannot end after 0 occurrences"];  // UNDOCUMENTED: that it raises
  EKRecurrenceEnd *e = [self new];
  e->_occurrenceCount = count;
  return e;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:EKRecurrenceEnd.class]) return NO;
  EKRecurrenceEnd *e = o;
  return e.occurrenceCount == _occurrenceCount && (e.endDate == _endDate || [e.endDate isEqual:_endDate]);
}
- (NSUInteger)hash { return _occurrenceCount ^ _endDate.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_endDate forKey:@"date"];
  [c encodeInteger:(NSInteger)_occurrenceCount forKey:@"count"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _endDate = [c decodeObjectOfClass:NSDate.class forKey:@"date"], _occurrenceCount = (NSUInteger)[c decodeIntegerForKey:@"count"];
  return self;
}
@end

@implementation EKRecurrenceDayOfWeek
+ (instancetype)dayOfWeek:(EKWeekday)day { return [self dayOfWeek:day weekNumber:0]; }
+ (instancetype)dayOfWeek:(EKWeekday)day weekNumber:(NSInteger)number { return [[self alloc] initWithDayOfTheWeek:day weekNumber:number]; }
- (instancetype)initWithDayOfTheWeek:(EKWeekday)day weekNumber:(NSInteger)number {
  if ((self = [super init])) _dayOfTheWeek = day, _weekNumber = number;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:EKRecurrenceDayOfWeek.class] && ((EKRecurrenceDayOfWeek *)o).dayOfTheWeek == _dayOfTheWeek && ((EKRecurrenceDayOfWeek *)o).weekNumber == _weekNumber;
}
- (NSUInteger)hash { return (NSUInteger)(_dayOfTheWeek + 8 * _weekNumber); }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_dayOfTheWeek forKey:@"day"];
  [c encodeInteger:_weekNumber forKey:@"week"];
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithDayOfTheWeek:[c decodeIntegerForKey:@"day"] weekNumber:[c decodeIntegerForKey:@"week"]]; }
@end

@implementation EKRecurrenceRule
- (instancetype)initRecurrenceWithFrequency:(EKRecurrenceFrequency)type interval:(NSInteger)interval end:(EKRecurrenceEnd *)end {
  return [self initRecurrenceWithFrequency:type interval:interval daysOfTheWeek:nil daysOfTheMonth:nil monthsOfTheYear:nil weeksOfTheYear:nil daysOfTheYear:nil setPositions:nil end:end];
}
static BOOL numbers(NSArray *all, NSInteger most, BOOL backwards) {
  if (all.count > 800) return NO;
  for (NSNumber *n in all) {
    if (![n isKindOfClass:NSNumber.class]) return NO;
    NSInteger v = n.integerValue;
    if (!v || v > most || v < (backwards ? -most : 1)) return NO;
  }
  return YES;
}
- (instancetype)initRecurrenceWithFrequency:(EKRecurrenceFrequency)type interval:(NSInteger)interval daysOfTheWeek:(NSArray<EKRecurrenceDayOfWeek *> *)days
                              daysOfTheMonth:(NSArray<NSNumber *> *)monthDays monthsOfTheYear:(NSArray<NSNumber *> *)months weeksOfTheYear:(NSArray<NSNumber *> *)weeks
                               daysOfTheYear:(NSArray<NSNumber *> *)yearDays setPositions:(NSArray<NSNumber *> *)positions end:(EKRecurrenceEnd *)end {
  BOOL fine = type >= EKRecurrenceFrequencyDaily && type <= EKRecurrenceFrequencyYearly && interval > 0 && interval <= 100000 && numbers(monthDays, 31, YES) && numbers(months, 12, NO) &&
              numbers(weeks, 53, YES) && numbers(yearDays, 366, YES) && numbers(positions, 366, YES) && days.count <= 800;
  for (EKRecurrenceDayOfWeek *d in days) fine &= [d isKindOfClass:EKRecurrenceDayOfWeek.class] && d.dayOfTheWeek >= 1 && d.dayOfTheWeek <= 7 && labs(d.weekNumber) <= 53;
  if (!fine || !(self = [super init])) return nil;
  _frequency = type, _interval = interval;
  // What the kind of rule has no use for is left out, as documented for each. UNDOCUMENTED: a yearly rule takes days of the months that it names.
  BOOL yearly = type == EKRecurrenceFrequencyYearly;
#define HAS(list) (list).count ? [(list) copy] : nil
  if (type != EKRecurrenceFrequencyDaily) _daysOfTheWeek = HAS(days);
  if (type == EKRecurrenceFrequencyMonthly || (yearly && months.count)) _daysOfTheMonth = HAS(monthDays);
  if (yearly) _monthsOfTheYear = HAS(months), _weeksOfTheYear = HAS(weeks), _daysOfTheYear = HAS(yearDays);
  _setPositions = HAS(positions);
#undef HAS
  _recurrenceEnd = end;
  return self;
}
- (NSString *)calendarIdentifier { return NSCalendarIdentifierGregorian; }
- (NSInteger)firstDayOfTheWeek { return 0; }
- (EKRecurrenceRule *)_apxEndingWith:(EKRecurrenceEnd *)end {
  return [[EKRecurrenceRule alloc] initRecurrenceWithFrequency:_frequency interval:_interval daysOfTheWeek:_daysOfTheWeek daysOfTheMonth:_daysOfTheMonth monthsOfTheYear:_monthsOfTheYear
                                                weeksOfTheYear:_weeksOfTheYear daysOfTheYear:_daysOfTheYear setPositions:_setPositions end:end];
}
- (NSDictionary *)_apxRecord {
  NSMutableDictionary *r = [@{@"frequency" : @(_frequency), @"interval" : @(_interval)} mutableCopy];
  NSMutableArray *days = [NSMutableArray array];
  for (EKRecurrenceDayOfWeek *d in _daysOfTheWeek) [days addObject:@[ @(d.dayOfTheWeek), @(d.weekNumber) ]];
  if (days.count) r[@"weekdays"] = days;
  r[@"monthDays"] = _daysOfTheMonth, r[@"months"] = _monthsOfTheYear, r[@"weeks"] = _weeksOfTheYear, r[@"yearDays"] = _daysOfTheYear, r[@"positions"] = _setPositions;
  r[@"until"] = _recurrenceEnd.endDate;
  if (_recurrenceEnd.occurrenceCount) r[@"count"] = @(_recurrenceEnd.occurrenceCount);
  return r;
}
+ (EKRecurrenceRule *)_apxOf:(NSDictionary *)r {
  if (![r isKindOfClass:NSDictionary.class]) return nil;
  NSArray * (^list)(NSString *) = ^NSArray *(NSString *key) { return [r[key] isKindOfClass:NSArray.class] ? r[key] : nil; };
  NSInteger (^number)(NSString *) = ^NSInteger(NSString *key) { return [r[key] isKindOfClass:NSNumber.class] ? [r[key] integerValue] : 0; };
  NSMutableArray *days = [NSMutableArray array];
  for (NSArray *d in list(@"weekdays"))
    if ([d isKindOfClass:NSArray.class] && d.count == 2 && [d[0] isKindOfClass:NSNumber.class] && [d[1] isKindOfClass:NSNumber.class])
      [days addObject:[EKRecurrenceDayOfWeek dayOfWeek:[d[0] integerValue] weekNumber:[d[1] integerValue]]];
  EKRecurrenceEnd *end = [r[@"until"] isKindOfClass:NSDate.class] ? [EKRecurrenceEnd recurrenceEndWithEndDate:r[@"until"]] : nil;
  if (number(@"count") > 0) end = [EKRecurrenceEnd recurrenceEndWithOccurrenceCount:(NSUInteger)number(@"count")];
  return [[self alloc] initRecurrenceWithFrequency:number(@"frequency") interval:number(@"interval") daysOfTheWeek:days daysOfTheMonth:list(@"monthDays") monthsOfTheYear:list(@"months")
                                    weeksOfTheYear:list(@"weeks") daysOfTheYear:list(@"yearDays") setPositions:list(@"positions") end:end];
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:EKRecurrenceRule.class] && [[o _apxRecord] isEqual:self._apxRecord]; }
- (NSUInteger)hash { return (NSUInteger)(_frequency * 1000 + _interval); }
- (BOOL)hasChanges { return NO; }
- (NSString *)description { return [NSString stringWithFormat:@"<EKRecurrenceRule: %p %@>", self, self._apxRecord]; }
@end

// ---- Days ----
static long floored(long a, long b) { return a / b - (a % b != 0 && (a < 0) != (b < 0)); }
static long day_of(long y, int m, int d) {  // of the proleptic Gregorian calendar, from 1 January 1970
  y -= m <= 2;
  long era = floored(y, 400), in = y - era * 400, year = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  return era * 146097 + in * 365 + in / 4 - in / 100 + year - 719468;
}
static void date_of(long day, long *y, int *m, int *d) {
  day += 719468;
  long era = floored(day, 146097), in = day - era * 146097, year = (in - in / 1460 + in / 36524 - in / 146096) / 365, rest = in - (365 * year + year / 4 - year / 100), k = (5 * rest + 2) / 153;
  *d = (int)(rest - (153 * k + 2) / 5 + 1), *m = (int)(k < 10 ? k + 3 : k - 9), *y = year + era * 400 + (*m <= 2);
}
static int month_length(long y, int m) { return (int)(day_of(m == 12 ? y + 1 : y, m == 12 ? 1 : m + 1, 1) - day_of(y, m, 1)); }
static int weekday_of(long day) { return (int)(((day + 4) % 7 + 7) % 7) + 1; }  // 1: Sunday
static long week_begin(long day) { return day - (weekday_of(day) + 5) % 7; }    // the Monday

typedef struct { BOOL is[372]; long first; int count; } Period;  // days of it, from `first`
static void put(Period *p, long day) { if (day >= p->first && day < p->first + p->count) p->is[day - p->first] = YES; }
// The days of the week in [from, from + n); one with a number is the so-manyth of them.
static void put_weekdays(Period *p, NSArray<EKRecurrenceDayOfWeek *> *days, long from, int n) {
  for (EKRecurrenceDayOfWeek *d in days) {
    int first = (int)((d.dayOfTheWeek - weekday_of(from) + 7) % 7), all = first < n ? (n - 1 - first) / 7 + 1 : 0;
    NSInteger k = d.weekNumber > 0 ? d.weekNumber - 1 : d.weekNumber < 0 ? all + d.weekNumber : 0;
    if (d.weekNumber) { if (k >= 0 && k < all) put(p, from + first + 7 * k); }
    else for (int i = 0; i < all; i++) put(p, from + first + 7 * i);
  }
}
static BOOL weekday_in(NSArray<EKRecurrenceDayOfWeek *> *days, long day) {
  for (EKRecurrenceDayOfWeek *d in days) if (d.dayOfTheWeek == weekday_of(day)) return YES;
  return !days.count;
}
static void put_month(Period *p, EKRecurrenceRule *r, long y, int m, int own) {
  long from = day_of(y, m, 1);
  int n = month_length(y, m);
  if (!r.daysOfTheMonth && r.daysOfTheWeek) return put_weekdays(p, r.daysOfTheWeek, from, n);
  if (!r.daysOfTheMonth && own <= n) put(p, from + own - 1);
  for (NSNumber *v in r.daysOfTheMonth) {
    long k = v.integerValue > 0 ? v.integerValue - 1 : n + v.integerValue;
    if (k >= 0 && k < n && weekday_in(r.daysOfTheWeek, from + k)) put(p, from + k);
  }
}
static void put_year(Period *p, EKRecurrenceRule *r, long y, int month, int own, long first) {
  if (r.daysOfTheYear || r.weeksOfTheYear) {
    for (NSNumber *v in r.daysOfTheYear) {
      long day = v.integerValue > 0 ? p->first + v.integerValue - 1 : p->first + p->count + v.integerValue;
      if (weekday_in(r.daysOfTheWeek, day)) put(p, day);
    }
    long one = week_begin(day_of(y, 1, 4)), next = week_begin(day_of(y + 1, 1, 4));
    for (NSNumber *v in r.weeksOfTheYear) {
      long week = v.integerValue > 0 ? one + 7 * (v.integerValue - 1) : next + 7 * v.integerValue;
      if (week < one || week >= next) continue;
      for (int i = 0; i < 7; i++) if (r.daysOfTheWeek ? weekday_in(r.daysOfTheWeek, week + i) : weekday_of(week + i) == weekday_of(first)) put(p, week + i);
    }
  } else if (!r.monthsOfTheYear && r.daysOfTheWeek) return put_weekdays(p, r.daysOfTheWeek, p->first, p->count);
  else if (!r.monthsOfTheYear) return put_month(p, r, y, month, own);
  else {
    for (NSNumber *m in r.monthsOfTheYear) put_month(p, r, y, m.intValue, own);
    return;
  }
  for (int i = 0; r.monthsOfTheYear && i < p->count; i++) {
    long year;
    int m, d;
    if (p->is[i]) date_of(p->first + i, &year, &m, &d), p->is[i] = [r.monthsOfTheYear containsObject:@(m)];
  }
}

void ApxOccurrences(EKRecurrenceRule *r, NSDate *first, NSTimeZone *zone, NSDate *from, NSDate *to, BOOL (^each)(NSDate *, NSUInteger)) {
  enum { MOST_DAYS = 400000 };  // a thousand years: a rule may never give a day
  NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  cal.timeZone = zone ?: NSTimeZone.defaultTimeZone;
  NSDateComponents *c = [cal components:NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond fromDate:first];
  double rest = first.timeIntervalSinceReferenceDate - floor(first.timeIntervalSinceReferenceDate);
  NSUInteger index = 0, most = r.recurrenceEnd.occurrenceCount ?: NSUIntegerMax;
  if (r.recurrenceEnd.endDate && [r.recurrenceEnd.endDate compare:to] == NSOrderedAscending) to = [r.recurrenceEnd.endDate dateByAddingTimeInterval:1e-3];  // the last is one of them
  if ([first compare:to] != NSOrderedAscending) return;
  if ((!from || [first compare:from] != NSOrderedAscending) && !each(first, 0)) return;
  if (c.era != 1 || c.year > 100000) return;
  const long year = c.year, start = day_of(year, (int)c.month, (int)c.day);
  const int month = (int)c.month, own = (int)c.day;
  // Days before this one are only counted; a day more on both sides, for the zones.
  double (^days)(NSDate *) = ^(NSDate *d) { return floor(d.timeIntervalSince1970 / 86400); };
  long seen = from ? (long)fmax(days(from), -1e8) - 2 : LONG_MIN, last = (long)fmin(days(to), 1e8) + 2;
  for (long k = 0;; k++) {
    Period p = {0};
    long step = k * r.interval;
    switch (r.frequency) {
      case EKRecurrenceFrequencyDaily: p.first = start + step, p.count = 1, p.is[0] = YES; break;
      case EKRecurrenceFrequencyWeekly:
        p.first = week_begin(start) + 7 * step, p.count = 7;
        for (int i = 0; i < 7; i++) p.is[i] = r.daysOfTheWeek ? weekday_in(r.daysOfTheWeek, p.first + i) : weekday_of(p.first + i) == weekday_of(start);
        break;
      case EKRecurrenceFrequencyMonthly: {
        long m = month - 1 + step, y = year + m / 12;
        p.first = day_of(y, (int)(m % 12) + 1, 1), p.count = month_length(y, (int)(m % 12) + 1);
        put_month(&p, r, y, (int)(m % 12) + 1, own);
        break;
      }
      case EKRecurrenceFrequencyYearly:
        p.first = day_of(year + step, 1, 1), p.count = (int)(day_of(year + step + 1, 1, 1) - p.first);
        put_year(&p, r, year + step, month, own, start);
        break;
    }
    if (p.first > last || p.first > start + MOST_DAYS) return;
    if (r.setPositions) {
      int all = 0, at = 0;
      for (int i = 0; i < p.count; i++) all += p.is[i];
      for (int i = 0; i < p.count; i++) if (p.is[i]) at++, p.is[i] = [r.setPositions containsObject:@(at)] || [r.setPositions containsObject:@(at - 1 - all)];
    }
    for (int i = 0; i < p.count; i++) {
      long day = p.first + i, y;
      if (!p.is[i] || day <= start) continue;
      if (++index >= most) return;
      if (day < seen) continue;
      int m, d;
      date_of(day, &y, &m, &d);
      c.year = y, c.month = m, c.day = d;
      NSDate *date = [[cal dateFromComponents:c] dateByAddingTimeInterval:rest];
      if (!date || [date compare:to] != NSOrderedAscending) return;
      if ((!from || [date compare:from] != NSOrderedAscending) && !each(date, index)) return;
    }
  }
}
