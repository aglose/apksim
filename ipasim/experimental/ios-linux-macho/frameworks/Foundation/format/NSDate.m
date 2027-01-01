#import "Format_Private.h"

NSString *const NSSystemClockDidChangeNotification = @"NSSystemClockDidChangeNotification";
const CFTimeInterval kCFAbsoluteTimeIntervalSince1970 = 978307200.0, kCFAbsoluteTimeIntervalSince1904 = 3061152000.0;

CFAbsoluteTime CFAbsoluteTimeGetCurrent(void) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  return (double)(t.tv_sec - UNIX_TO_REFERENCE) + t.tv_nsec * 1e-9;
}

// ---- Calendar dates ----
#define FIRST_GREGORIAN_DAY (-141427)  // 1582-10-15
long APXDaysFromDate(long year, int month, long day) {
  long y = month <= 2 ? year - 1 : year, m = (month + 9) % 12, days = y * 365 + (m * 153 + 2) / 5 + day - 1;
  long gregorian = days + APXFloorDiv(y, 4) - APXFloorDiv(y, 100) + APXFloorDiv(y, 400) - 719468;
  return gregorian >= FIRST_GREGORIAN_DAY ? gregorian : days + APXFloorDiv(y, 4) - 719470;
}
void APXDateFromDays(long days, long *year, int *month, int *day) {
  long y, n;  // n: day of a year that starts on 1 March
  if (days >= FIRST_GREGORIAN_DAY) {
    long z = days + 719468, era = APXFloorDiv(z, 146097), doe = z - era * 146097;
    long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    y = yoe + era * 400;
    n = doe - (365 * yoe + yoe / 4 - yoe / 100);
  } else {
    long z = days + 719470, era = APXFloorDiv(z, 1461), doe = z - era * 1461, yoe = (doe - doe / 1460) / 365;
    y = yoe + era * 4;
    n = doe - 365 * yoe;
  }
  int m = (int)((5 * n + 2) / 153);
  *day = (int)(n - (153 * m + 2) / 5 + 1);
  *month = m < 10 ? m + 3 : m - 9;
  *year = y + (*month <= 2);
}
int APXDaysInMonth(long year, int month) {
  if (month == 2) {
    BOOL leap = APXFloorMod(year, 4) == 0 && (year <= 1582 || year % 100 || year % 400 == 0);
    return leap ? 29 : 28;
  }
  return month == 4 || month == 6 || month == 9 || month == 11 ? 30 : 31;
}

APXFields APXFieldsAt(NSTimeInterval reference, NSTimeZone *zone) {
  APXFields f;
  if (reference != reference) reference = 0;
  reference = MAX(MIN(reference, 1e15), -1e15);
  double whole = floor(reference);
  f.nanosecond = (int)((reference - whole) * 1e9);
  f.offset = APXZoneOffset(zone, reference, NULL);
  long t = (long)whole + UNIX_TO_REFERENCE + f.offset;
  f.days = APXFloorDiv(t, 86400);
  int s = (int)(t - f.days * 86400);
  f.hour = s / 3600;
  f.minute = s / 60 % 60;
  f.second = s % 60;
  f.weekday = APXWeekday(f.days);
  APXDateFromDays(f.days, &f.year, &f.month, &f.day);
  return f;
}

NSTimeInterval APXReferenceFromLocal(double local, NSTimeZone *zone, BOOL last) {
  double t = local - UNIX_TO_REFERENCE;
  int before = APXZoneOffset(zone, t - 86400, NULL), after = APXZoneOffset(zone, t + 86400, NULL);
  if (before == after) {  // the usual case; a zone may still have been elsewhere just at t
    int now = APXZoneOffset(zone, t - before, NULL);
    if (now == before) return t - before;
    after = now;
  }
  int first = last ? after : before, second = last ? before : after;
  if (APXZoneOffset(zone, t - first, NULL) == first) return t - first;
  if (APXZoneOffset(zone, t - second, NULL) == second) return t - second;
  return t - before;
}

// ---- NSDate ----
@implementation NSDate {
  NSTimeInterval _time;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (NSTimeInterval)timeIntervalSinceReferenceDate { return CFAbsoluteTimeGetCurrent(); }
+ (instancetype)date { return [[self alloc] init]; }
+ (instancetype)now { return [[self alloc] init]; }
+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)t { return [[self alloc] initWithTimeIntervalSinceNow:t]; }
+ (instancetype)dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)t {
  return [[self alloc] initWithTimeIntervalSinceReferenceDate:t];
}
+ (instancetype)dateWithTimeIntervalSince1970:(NSTimeInterval)t {
  return [[self alloc] initWithTimeIntervalSince1970:t];
}
+ (instancetype)dateWithTimeInterval:(NSTimeInterval)t sinceDate:(NSDate *)date {
  return [[self alloc] initWithTimeInterval:t sinceDate:date];
}
+ (NSDate *)distantFuture { return [NSDate dateWithTimeIntervalSinceReferenceDate:63113904000.0]; }
+ (NSDate *)distantPast { return [NSDate dateWithTimeIntervalSinceReferenceDate:-63114076800.0]; }

- (instancetype)init { return [self initWithTimeIntervalSinceReferenceDate:CFAbsoluteTimeGetCurrent()]; }
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)t {
  if ((self = [super init])) _time = t;
  return self;
}
- (instancetype)initWithTimeIntervalSinceNow:(NSTimeInterval)t {
  return [self initWithTimeIntervalSinceReferenceDate:CFAbsoluteTimeGetCurrent() + t];
}
- (instancetype)initWithTimeIntervalSince1970:(NSTimeInterval)t {
  return [self initWithTimeIntervalSinceReferenceDate:t - NSTimeIntervalSince1970];
}
- (instancetype)initWithTimeInterval:(NSTimeInterval)t sinceDate:(NSDate *)date {
  return [self initWithTimeIntervalSinceReferenceDate:date.timeIntervalSinceReferenceDate + t];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithTimeIntervalSinceReferenceDate:[coder decodeDoubleForKey:@"NS.time"]];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeDouble:_time forKey:@"NS.time"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }

- (NSTimeInterval)timeIntervalSinceReferenceDate { return _time; }
- (NSTimeInterval)timeIntervalSinceDate:(NSDate *)other {
  return self.timeIntervalSinceReferenceDate - other.timeIntervalSinceReferenceDate;
}
- (NSTimeInterval)timeIntervalSinceNow { return self.timeIntervalSinceReferenceDate - CFAbsoluteTimeGetCurrent(); }
- (NSTimeInterval)timeIntervalSince1970 { return self.timeIntervalSinceReferenceDate + NSTimeIntervalSince1970; }
- (id)addTimeInterval:(NSTimeInterval)seconds { return [self dateByAddingTimeInterval:seconds]; }
- (instancetype)dateByAddingTimeInterval:(NSTimeInterval)t {
  return [[[self class] alloc] initWithTimeIntervalSinceReferenceDate:self.timeIntervalSinceReferenceDate + t];
}
- (NSDate *)earlierDate:(NSDate *)other { return other && [self compare:other] == NSOrderedDescending ? other : self; }
- (NSDate *)laterDate:(NSDate *)other { return other && [self compare:other] == NSOrderedAscending ? other : self; }
- (NSComparisonResult)compare:(NSDate *)other {
  if (!other) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  double a = self.timeIntervalSinceReferenceDate, b = other.timeIntervalSinceReferenceDate;
  return a < b ? NSOrderedAscending : a > b ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isEqualToDate:(NSDate *)other {
  return other && self.timeIntervalSinceReferenceDate == other.timeIntervalSinceReferenceDate;
}
- (BOOL)isEqual:(id)object {
  return object == self || ([object isKindOfClass:[NSDate class]] && [self isEqualToDate:object]);
}
- (NSUInteger)hash {
  double t = self.timeIntervalSinceReferenceDate + 0.0;
  NSUInteger h;
  memcpy(&h, &t, sizeof h);
  return h ^ h >> 32;
}
- (NSString *)description {
  APXFields f = APXFieldsAt(self.timeIntervalSinceReferenceDate, [NSTimeZone timeZoneForSecondsFromGMT:0]);
  char s[64];
  int n =
      snprintf(s, sizeof s, "%04ld-%02d-%02d %02d:%02d:%02d +0000", f.year, f.month, f.day, f.hour, f.minute, f.second);
  return APXStringASCII(s, n);
}
- (NSString *)descriptionWithLocale:(id)locale {
  if (![locale isKindOfClass:[NSLocale class]]) return self.description;
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = locale;
  f.dateStyle = f.timeStyle = NSDateFormatterFullStyle;
  return [f stringFromDate:self];
}
@end

@implementation NSDateInterval
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { return [self initWithStartDate:[NSDate date] duration:0]; }
- (instancetype)initWithStartDate:(NSDate *)start duration:(NSTimeInterval)duration {
  if (duration < 0)
    APXRaise(NSInvalidArgumentException, @"*** %@: Duration cannot be negative!", APXMethodName(self, _cmd));
  if (!(self = [super init])) return nil;
  _startDate = [start copy];
  _duration = duration;
  return self;
}
- (instancetype)initWithStartDate:(NSDate *)start endDate:(NSDate *)end {
  if ([start compare:end] == NSOrderedDescending)
    APXRaise(NSInvalidArgumentException, @"*** %@: Start date cannot be later in time than end date!",
             APXMethodName(self, _cmd));
  return [self initWithStartDate:start duration:[end timeIntervalSinceDate:start]];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSDate *start = [coder decodeObjectOfClass:[NSDate class] forKey:@"NS.startDate"];
  return start ? [self initWithStartDate:start duration:[coder decodeDoubleForKey:@"NS.duration"]] : nil;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_startDate forKey:@"NS.startDate"];
  [coder encodeDouble:_duration forKey:@"NS.duration"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSDate *)endDate { return [_startDate dateByAddingTimeInterval:_duration]; }
- (NSComparisonResult)compare:(NSDateInterval *)other {
  NSComparisonResult r = [_startDate compare:other.startDate];
  if (r != NSOrderedSame) return r;
  return _duration < other.duration   ? NSOrderedAscending
         : _duration > other.duration ? NSOrderedDescending
                                      : NSOrderedSame;
}
- (BOOL)isEqualToDateInterval:(NSDateInterval *)other {
  return other && _duration == other.duration && [_startDate isEqualToDate:other.startDate];
}
- (BOOL)isEqual:(id)object {
  return object == self || ([object isKindOfClass:[NSDateInterval class]] && [self isEqualToDateInterval:object]);
}
- (NSUInteger)hash { return _startDate.hash ^ (NSUInteger)_duration; }
- (BOOL)intersectsDateInterval:(NSDateInterval *)other {
  return [self containsDate:other.startDate] || [self containsDate:other.endDate] || [other containsDate:_startDate];
}
- (NSDateInterval *)intersectionWithDateInterval:(NSDateInterval *)other {
  if (![self intersectsDateInterval:other]) return nil;
  return [[NSDateInterval alloc] initWithStartDate:[_startDate laterDate:other.startDate]
                                           endDate:[self.endDate earlierDate:other.endDate]];
}
- (BOOL)containsDate:(NSDate *)date {
  NSTimeInterval t = [date timeIntervalSinceDate:_startDate];
  return t >= 0 && t <= _duration;
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p> (Start Date) %@ + (Duration) %f seconds = (End Date) %@", [self class],
                                    self, _startDate, _duration, self.endDate];
}
@end

// ---- CFDate ----
CFDateRef CFDateCreate(CFAllocatorRef allocator, CFAbsoluteTime at) {
  return CFBridgingRetain([NSDate dateWithTimeIntervalSinceReferenceDate:at]);
}
CFAbsoluteTime CFDateGetAbsoluteTime(CFDateRef d) { return [(__bridge NSDate *)d timeIntervalSinceReferenceDate]; }
CFTimeInterval CFDateGetTimeIntervalSinceDate(CFDateRef d, CFDateRef other) {
  return [(__bridge NSDate *)d timeIntervalSinceDate:(__bridge NSDate *)other];
}
CFComparisonResult CFDateCompare(CFDateRef d, CFDateRef other, void *context) {
  return (CFComparisonResult)[(__bridge NSDate *)d compare:(__bridge NSDate *)other];
}
