#import "Format_Private.h"

#define HAS(o) (_formatOptions & NSISO8601DateFormatWith##o)

@implementation NSISO8601DateFormatter {
  NSTimeZone *_zone;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _zone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  _formatOptions = NSISO8601DateFormatWithInternetDateTime;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  _formatOptions = [coder decodeIntegerForKey:@"NS.formatOptions"];
  self.timeZone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timeZone"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_formatOptions forKey:@"NS.formatOptions"];
  [coder encodeObject:_zone forKey:@"NS.timeZone"];
}
- (id)copyWithZone:(NSZone *)zone {
  NSISO8601DateFormatter *f = [[[self class] alloc] init];
  f->_zone = _zone, f->_formatOptions = _formatOptions;
  return f;
}
- (NSTimeZone *)timeZone { return _zone; }
- (void)setTimeZone:(NSTimeZone *)zone { _zone = [zone copy] ?: [NSTimeZone timeZoneForSecondsFromGMT:0]; }

- (NSString *)stringFromDate:(NSDate *)date {
  if (!date) return nil;
  double t = date.timeIntervalSinceReferenceDate;
  APXFields f = APXFieldsAt(t, _zone);
  char s[96];
  int n = 0;
  BOOL dash = HAS(DashSeparatorInDate) != 0, week = HAS(WeekOfYear) != 0;
#define PUT(...) n += snprintf(s + n, sizeof s - n, __VA_ARGS__)
#define SEPARATE() if (n && dash) PUT("-")
  // The week that holds the year's fourth of January is the first.
  long monday = f.days - APXFloorMod(f.weekday - 2, 7), year = f.year;
  if (week) {
    int m, d;
    APXDateFromDays(monday + 3, &year, &m, &d);
  }
  if (HAS(Year)) PUT("%04ld", year);
  if (HAS(Month)) {
    SEPARATE();
    PUT("%02d", f.month);
  }
  if (week) {
    SEPARATE();
    PUT("W%02ld", (monday + 3 - APXDaysFromDate(year, 1, 1)) / 7 + 1);
  }
  if (HAS(Day)) {
    SEPARATE();
    if (week) PUT("%02ld", f.days - monday + 1);
    else if (HAS(Month)) PUT("%02d", f.day);
    else PUT("%03ld", f.days - APXDaysFromDate(f.year, 1, 1) + 1);
  }
  if (HAS(Time)) {
    if (n) PUT("%s", HAS(SpaceBetweenDateAndTime) ? " " : "T");
    PUT(HAS(ColonSeparatorInTime) ? "%02d:%02d:%02d" : "%02d%02d%02d", f.hour, f.minute, f.second);
    if (HAS(FractionalSeconds)) PUT(".%03d", (int)MIN(floor((t - floor(t)) * 1000 + 1e-4), 999));
  }
  if (HAS(TimeZone)) {
    int a = abs(f.offset);
    if (!a) PUT("Z");
    else
      PUT(HAS(ColonSeparatorInTimeZone) ? "%c%02d:%02d" : "%c%02d%02d", f.offset < 0 ? '-' : '+', a / 3600,
          a / 60 % 60);
  }
  return APXStringASCII(s, n);
}
+ (NSString *)stringFromDate:(NSDate *)date
                    timeZone:(NSTimeZone *)zone
               formatOptions:(NSISO8601DateFormatOptions)options {
  NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
  f.timeZone = zone;
  f.formatOptions = options;
  return [f stringFromDate:date];
}

// A number of exactly `width` digits, or of any count when a separator follows it.
static BOOL number(const char **p, int width, BOOL separated, long *value) {
  const char *s = *p;
  long v = 0;
  int n = 0;
  while (isdigit(*s) && n < (separated ? 9 : width)) v = v * 10 + *s++ - '0', n++;
  if (!n) return NO;
  *p = s, *value = v;
  return YES;
}

// What follows the parts asked for is ignored: a formatter for full dates reads the date of a longer string.
- (NSDate *)dateFromString:(NSString *)string {
  const char *p = string.UTF8String;
  if (!p) return nil;
  while (isspace(*p)) p++;
  BOOL dash = HAS(DashSeparatorInDate) != 0, first = YES, weeks = HAS(WeekOfYear) != 0;
  long year = 2000, month = 1, week = 1, day = 1, hour = 0, minute = 0, second = 0;
#define NEXT() if (!first && dash && *p++ != '-') return nil; first = NO
  if (HAS(Year)) {
    NEXT();
    if (!number(&p, 4, dash, &year)) return nil;
  }
  if (HAS(Month)) {
    NEXT();
    if (!number(&p, 2, dash, &month)) return nil;
  }
  if (weeks) {
    NEXT();
    if (*p++ != 'W' || !number(&p, 2, dash, &week)) return nil;
  }
  if (HAS(Day)) {
    NEXT();
    if (!number(&p, weeks || HAS(Month) ? 2 : 3, dash, &day)) return nil;
  }
  double fraction = 0;
  if (HAS(Time)) {
    if (!first) {
      if (HAS(SpaceBetweenDateAndTime) ? !isspace(*p) : *p != 'T') return nil;
      p++;
    }
    BOOL colon = HAS(ColonSeparatorInTime) != 0;
    if (!number(&p, 2, colon, &hour) || (colon && *p++ != ':') || !number(&p, 2, colon, &minute) ||
        (colon && *p++ != ':') || !number(&p, 2, colon, &second))
      return nil;
    if (HAS(FractionalSeconds)) {
      if (*p++ != '.' || !isdigit(*p)) return nil;
      int digits = 0, ms = 0;
      for (; isdigit(*p); p++)
        if (digits++ < 3) ms = ms * 10 + *p - '0';
      for (; digits < 3; digits++) ms *= 10;
      fraction = ms / 1000.0;
    }
  }
  int offset = 0;
  BOOL zoned = NO;
  if (HAS(TimeZone)) {
    if (*p == 'Z' || *p == 'z') {
      p++;
    } else {
      int sign = *p == '+' ? 1 : *p == '-' ? -1 : 0;
      long h, m = 0;
      p++;
      if (!sign || !number(&p, 2, NO, &h)) return nil;
      if (*p == ':') p++;
      if (isdigit(*p) && !number(&p, 2, NO, &m)) return nil;
      if (h > 23 || m > 59) return nil;
      offset = sign * (int)(h * 3600 + m * 60);
    }
    zoned = YES;
  }
  if (hour > 23 || minute > 59 || second > 59 || month < 1 || month > 12 || day < 1) return nil;
  long days;
  if (weeks) {
    if (week < 1 || week > 53 || day > 7) return nil;
    long fourth = APXDaysFromDate(year, 1, 4);
    days = fourth - APXFloorMod(APXWeekday(fourth) - 2, 7) + (week - 1) * 7 + day - 1;
  } else {
    if (HAS(Month) ? day > APXDaysInMonth(year, (int)month) : day > 366) return nil;
    days = APXDaysFromDate(year, (int)month, day);
  }
  double local = days * 86400.0 + hour * 3600 + minute * 60 + second;
  double t = zoned ? local - UNIX_TO_REFERENCE - offset : APXReferenceFromLocal(local, _zone, NO);
  return [NSDate dateWithTimeIntervalSinceReferenceDate:t + fraction];
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSDate class]] ? [self stringFromDate:object] : nil;
}
- (BOOL)getObjectValue:(id *)object forString:(NSString *)string errorDescription:(NSString **)error {
  NSDate *date = [self dateFromString:string];
  if (date && object) *object = date;
  if (!date && error) *error = [NSString stringWithFormat:@"The value “%@” is invalid.", string];
  return date != nil;
}
@end
