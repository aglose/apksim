// Zones come from the TZif files of the image's tzdata package; names from the CLDR data.
#import "Format_Private.h"
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>

NSString *const NSSystemTimeZoneDidChangeNotification = @"NSSystemTimeZoneDidChangeNotification";

#define ZONEINFO "/usr/share/zoneinfo/"

typedef struct { int offset, daylight; } ZoneType;
typedef struct { int month, week, day, julian; long time; } ZoneRule;  // julian: 0 = month/week/day, 1 = Jn, 2 = n

@interface NSTimeZone () {
 @package
  NSString *_name;
  NSData *_data;
  BOOL _fixed;  // GMT and GMT+hhmm: _standard is the offset
  long *_at;    // transitions, seconds since 1970
  uint8_t *_index;
  int _count;
  ZoneType *_types;
  int _typeCount;
  int _standard, _summer;  // after the last transition
  BOOL _hasRule;
  ZoneRule _start, _end;
}
@end

static long read_big(const uint8_t *p, int size) {
  long v = (int8_t)p[0];
  for (int i = 1; i < size; i++) v = v << 8 | p[i];
  return v;
}

// ---- The POSIX rule at a file's end ("CET-1CEST,M3.5.0,M10.5.0/3") ----
static const char *skip_name(const char *p) {
  if (*p == '<') {
    while (*p && *p != '>') p++;
    return *p ? p + 1 : p;
  }
  while (isalpha(*p)) p++;
  return p;
}
static const char *read_time(const char *p, long *seconds) {
  int sign = 1;
  if (*p == '-' || *p == '+') sign = *p++ == '-' ? -1 : 1;
  long total = 0;
  for (int unit = 3600; unit; unit /= 60) {
    long v = 0;
    while (isdigit(*p)) v = v * 10 + *p++ - '0';
    total += v * unit;
    if (*p != ':') break;
    p++;
  }
  *seconds = sign * total;
  return p;
}
static const char *read_rule(const char *p, ZoneRule *r) {
  *r = (ZoneRule){0};
  if (*p == ',') p++;
  char *end;
  if (*p == 'M') {
    r->month = (int)strtol(p + 1, &end, 10);
    r->week = (int)strtol(end + 1, &end, 10);
    r->day = (int)strtol(end + 1, &end, 10);
  } else {
    r->julian = *p == 'J' ? 1 : 2;
    r->day = (int)strtol(p + (*p == 'J'), &end, 10);
  }
  p = end;
  r->time = 7200;
  return *p == '/' ? read_time(p + 1, &r->time) : p;
}
static void read_footer(NSTimeZone *z, const char *p) {
  long v;
  p = read_time(skip_name(p), &v);
  z->_standard = z->_summer = (int)-v;
  if (!*p) return;
  p = skip_name(p);
  z->_summer = z->_standard + 3600;
  if (*p && *p != ',') p = read_time(p, &v), z->_summer = (int)-v;
  if (*p != ',') return;
  read_rule(read_rule(p, &z->_start), &z->_end);
  z->_hasRule = YES;
}
// The rule's local time in a year, seconds since 1970.
static long rule_time(const ZoneRule *r, long year) {
  long day;
  if (r->julian == 1) {
    day = APXDaysFromDate(year, 1, r->day) + (r->day >= 60 && APXDaysInMonth(year, 2) == 29);
  } else if (r->julian) {
    day = APXDaysFromDate(year, 1, r->day + 1);
  } else {
    long first = APXDaysFromDate(year, r->month, 1);
    day = first + APXFloorMod(r->day - (APXWeekday(first) - 1), 7) + (r->week - 1) * 7;
    while (day >= first + APXDaysInMonth(year, r->month)) day -= 7;
  }
  return day * 86400 + r->time;
}

static BOOL parse_zone(NSTimeZone *z, const uint8_t *p, NSUInteger size) {
  if (size < 44 || memcmp(p, "TZif", 4)) return NO;
#define COUNT(i) read_big(p + 20 + 4 * (i), 4)  // isutc, isstd, leap, time, type, char
  const uint8_t *end = p + size;
  int wide = 4;
  if (p[4] >= '2') {
    long skip = 44 + COUNT(3) * 5 + COUNT(4) * 6 + COUNT(5) + COUNT(2) * 8 + COUNT(1) + COUNT(0);
    if (skip + 44 > (long)size) return NO;
    p += skip;
    wide = 8;
  }
  long times = COUNT(3), types = COUNT(4), chars = COUNT(5), leaps = COUNT(2), rest = COUNT(1) + COUNT(0);
  const uint8_t *at = p + 44, *index = at + times * wide, *type = index + times;
  const uint8_t *footer = type + types * 6 + chars + leaps * (wide + 4) + rest;
  if (footer > end || types < 1) return NO;
  z->_count = (int)times;
  z->_at = malloc((times + 1) * sizeof(long));
  z->_index = malloc(times + 1);
  z->_types = malloc(types * sizeof(ZoneType));
  z->_typeCount = (int)types;
  for (long i = 0; i < times; i++) z->_at[i] = read_big(at + i * wide, wide), z->_index[i] = index[i];
  for (long i = 0; i < types; i++) z->_types[i] = (ZoneType){(int)read_big(type + i * 6, 4), type[i * 6 + 4]};
  z->_standard = z->_summer = z->_types[times ? z->_index[times - 1] : 0].offset;
  if (wide == 8 && footer < end && *footer == '\n') {
    char rule[128] = {0};
    for (int i = 0; footer + 1 + i < end && footer[1 + i] != '\n' && i < 127; i++) rule[i] = footer[1 + i];
    if (*rule) read_footer(z, rule);
  }
  return YES;
}

static int zone_offset(NSTimeZone *z, long t, BOOL *daylight) {
  if (daylight) *daylight = NO;
  if (z->_fixed) return z->_standard;
  if (z->_count && t < z->_at[z->_count - 1]) {
    int lo = 0, hi = z->_count;
    while (lo < hi) {
      int mid = (lo + hi) / 2;
      if (z->_at[mid] <= t) lo = mid + 1;
      else hi = mid;
    }
    int type = 0;
    if (lo) {
      type = z->_index[lo - 1];
    } else {
      while (type < z->_typeCount - 1 && z->_types[type].daylight) type++;
    }
    if (daylight) *daylight = z->_types[type].daylight;
    return z->_types[type].offset;
  }
  if (!z->_hasRule) {
    if (z->_count && daylight) *daylight = z->_types[z->_index[z->_count - 1]].daylight;
    return z->_standard;
  }
  long year;
  int month, day;
  APXDateFromDays(APXFloorDiv(t + z->_standard, 86400), &year, &month, &day);
  long start = rule_time(&z->_start, year) - z->_standard, stop = rule_time(&z->_end, year) - z->_summer;
  BOOL summer = start < stop ? t >= start && t < stop : t >= start || t < stop;
  if (daylight) *daylight = summer;
  return summer ? z->_summer : z->_standard;
}

int APXZoneOffset(NSTimeZone *zone, NSTimeInterval reference, BOOL *daylight) {
  return zone_offset(zone, (long)floor(reference) + UNIX_TO_REFERENCE, daylight);
}

// ---- Names ----
NSString *APXZoneGMT(int loc, int offset, char width) {
  if (!offset) return APXLocString(loc, "z.gmt0");
  int a = abs(offset), h = a / 3600, m = a / 60 % 60, s = a % 60;
  const char *formats = APXLoc(loc, "z.hour"), *sign = offset < 0 ? strchr(formats, ';') + 1 : formats;
  NSMutableString *t = [NSMutableString string];
  // The sign as the locale writes it, then hours and minutes ("GMT-8", "GMT+5:30"; long: always hh:mm).
  size_t n = strcspn(sign, "Hh");
  [t appendString:APXStringUTF8(sign, n)];
  char separator[8] = {0};
  const char *after = sign + n + strspn(sign + n, "H");
  strlcpy(separator, after, MIN(sizeof separator, strcspn(after, "m") + 1));
  if (width == 'l') [t appendFormat:@"%02d%s%02d", h, separator, m];
  else if (m || s) [t appendFormat:@"%d%s%02d", h, separator, m];
  else [t appendFormat:@"%d", h];
  if (s) [t appendFormat:@"%s%02d", separator, s];
  return APXPattern(APXLoc(loc, "z.gmt"), APXLocalDigits(loc, t), nil);
}

static const char *canonical_zone(NSTimeZone *z) {
  const char *name = z->_name.UTF8String;
  return APXRootData("za", name) ?: name;
}

NSString *APXZoneName(NSTimeZone *z, int loc, const char *region, NSTimeInterval reference, char width, char kind) {
  if (z->_fixed)
    return z->_standard                         ? nil
           : APXLocF(loc, "z.M.GMT.%cs", width) ? APXLocString(loc, width == 'l' ? "z.M.GMT.ls" : "z.M.GMT.ss")
                                                : nil;
  const char *name = canonical_zone(z), *v = APXLocF(loc, "z.Z.%s.%c%c", name, width, kind);
  if (v) return [NSString stringWithUTF8String:v];
  const char *meta = APXRootData("mz", name);
  if (!meta) return nil;
  // A zone without summer time is called by its standard name, not "Pacific Time".
  if (kind == 'g') {
    BOOL summer = z->_hasRule;
    v = summer ? APXLocF(loc, "z.M.%s.%cg", meta, width) : NULL;
    if (!v && !summer) v = APXLocF(loc, "z.M.%s.%cs", meta, width);
    if (!v) v = APXLocF(loc, "z.M.%s.%cg", meta, width);
  } else {
    v = APXLocF(loc, "z.M.%s.%c%c", meta, width, kind);
  }
  return v ? [NSString stringWithUTF8String:v] : nil;
}

static NSDictionary<NSString *, NSString *> *abbreviations(void) {
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    all = @{
      @"ADT": @"America/Halifax",
      @"AKDT": @"America/Juneau",
      @"AKST": @"America/Juneau",
      @"ART": @"America/Argentina/Buenos_Aires",
      @"AST": @"America/Halifax",
      @"BDT": @"Asia/Dhaka",
      @"BRST": @"America/Sao_Paulo",
      @"BRT": @"America/Sao_Paulo",
      @"BST": @"Europe/London",
      @"CAT": @"Africa/Harare",
      @"CDT": @"America/Chicago",
      @"CEST": @"Europe/Paris",
      @"CET": @"Europe/Paris",
      @"CLST": @"America/Santiago",
      @"CLT": @"America/Santiago",
      @"COT": @"America/Bogota",
      @"CST": @"America/Chicago",
      @"EAT": @"Africa/Addis_Ababa",
      @"EDT": @"America/New_York",
      @"EEST": @"Europe/Athens",
      @"EET": @"Europe/Athens",
      @"EST": @"America/New_York",
      @"GMT": @"GMT",
      @"GST": @"Asia/Dubai",
      @"HKT": @"Asia/Hong_Kong",
      @"HST": @"Pacific/Honolulu",
      @"ICT": @"Asia/Bangkok",
      @"IRST": @"Asia/Tehran",
      @"IST": @"Asia/Kolkata",
      @"JST": @"Asia/Tokyo",
      @"KST": @"Asia/Seoul",
      @"MDT": @"America/Denver",
      @"MSD": @"Europe/Moscow",
      @"MSK": @"Europe/Moscow",
      @"MST": @"America/Phoenix",
      @"NDT": @"America/St_Johns",
      @"NST": @"America/St_Johns",
      @"NZDT": @"Pacific/Auckland",
      @"NZST": @"Pacific/Auckland",
      @"PDT": @"America/Los_Angeles",
      @"PET": @"America/Lima",
      @"PHT": @"Asia/Manila",
      @"PKT": @"Asia/Karachi",
      @"PST": @"America/Los_Angeles",
      @"SGT": @"Asia/Singapore",
      @"TRT": @"Europe/Istanbul",
      @"UTC": @"UTC",
      @"WAT": @"Africa/Lagos",
      @"WEST": @"Europe/Lisbon",
      @"WET": @"Europe/Lisbon",
      @"WIT": @"Asia/Jakarta",
    };
  });
  return all;
}

@implementation NSTimeZone
+ (BOOL)supportsSecureCoding { return YES; }

// "GMT+0530", "GMT-8", "UTC+05:30": seconds, or NO.
static BOOL parse_gmt_name(NSString *name, int *seconds) {
  const char *p = name.UTF8String;
  if (strncmp(p, "GMT", 3) && strncmp(p, "UTC", 3)) return NO;
  p += 3;
  if (*p != '+' && *p != '-') return NO;
  int sign = *p++ == '-' ? -1 : 1, h = 0, m = 0, digits = 0;
  char d[7] = {0};
  for (; *p; p++) {
    if (*p == ':' && digits) continue;
    if (!isdigit(*p) || digits == 6) return NO;
    d[digits++] = *p;
  }
  if (digits <= 2) h = atoi(d);
  else if (digits == 3) h = d[0] - '0', m = atoi(d + 1);
  else h = (d[0] - '0') * 10 + d[1] - '0', m = (d[2] - '0') * 10 + d[3] - '0';
  if (!digits || h > 18 || m > 59) return NO;
  *seconds = sign * (h * 3600 + m * 60);
  return YES;
}

// US/Pacific, Asia/Calcutta and other old names are not in every tzdata package: the same zone under another name.
static int open_other_name(const char *name) {
  const char *canonical = APXRootData("za", name) ?: name;
  char path[256];
  snprintf(path, sizeof path, ZONEINFO "%s", canonical);
  int fd = open(path, O_RDONLY);
  for (int i = 0; fd < 0 && i < apx_loc_key_count; i++) {
    const char *key = apx_loc_pool + apx_loc_keys[i];
    if (strncmp(key, "za.", 3) || strcmp(APXLoc(0, key), canonical)) continue;
    snprintf(path, sizeof path, ZONEINFO "%s", key + 3);
    fd = open(path, O_RDONLY);
  }
  return fd;
}

static NSTimeZone *zone_named(NSString *name) {
  static NSMutableDictionary *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  NSTimeZone *z;
  @synchronized(cache) {
    z = cache[name];
    if (z) return z;
  }
  int seconds;
  if ([name isEqualToString:@"GMT"]) {
    z = [NSTimeZone timeZoneForSecondsFromGMT:0];
  } else if (parse_gmt_name(name, &seconds)) {
    z = [NSTimeZone timeZoneForSecondsFromGMT:seconds];
  } else {
    const char *n = name.UTF8String;
    char path[256];
    if (!*n || *n == '/' || *n == '.' || strstr(n, "..")) return nil;
    snprintf(path, sizeof path, ZONEINFO "%s", n);
    int fd = open(path, O_RDONLY);
    if (fd < 0) fd = open_other_name(n);
    if (fd < 0) return [name isEqualToString:@"UTC"] ? zone_named(@"GMT") : nil;
    uint8_t *bytes = malloc(65536);
    ssize_t size = read(fd, bytes, 65536);
    close(fd);
    z = [[NSTimeZone alloc] init];
    z->_name = [name copy];
    BOOL ok = size > 0 && parse_zone(z, bytes, size);
    if (ok) z->_data = [NSData dataWithBytes:bytes length:size];
    free(bytes);
    if (!ok) return nil;
  }
  @synchronized(cache) {
    cache[name] = z;
  }
  return z;
}

- (void)dealloc {
  free(_at);
  free(_index);
  free(_types);
}
- (instancetype)initWithName:(NSString *)name {
  if (!name) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  NSTimeZone *z = zone_named(name);
  NSString *full = z ? nil : abbreviations()[name];
  if (!full || !(z = zone_named(full))) return (id)z;
  NSTimeZone *named = [[NSTimeZone alloc] init];  // the abbreviation stays its name
  if (!parse_zone(named, z.data.bytes, (ssize_t)z.data.length)) return nil;
  named->_name = [name copy];
  named->_data = z.data;
  return named;
}
- (instancetype)initWithName:(NSString *)name data:(NSData *)data {
  if (data) APXGap(self, _cmd, "zone data of the caller's own");
  return [self initWithName:name];
}
+ (instancetype)timeZoneWithName:(NSString *)name { return [[self alloc] initWithName:name]; }
+ (instancetype)timeZoneWithName:(NSString *)name data:(NSData *)data {
  return [[self alloc] initWithName:name data:data];
}
+ (instancetype)timeZoneForSecondsFromGMT:(NSInteger)seconds {
  if (labs(seconds) > 18 * 3600) return nil;
  NSTimeZone *z = [[NSTimeZone alloc] init];
  z->_fixed = YES;
  z->_standard = (int)seconds;
  int a = abs((int)seconds) + 30;
  z->_name =
      seconds ? [NSString stringWithFormat:@"GMT%c%02d%02d", seconds < 0 ? '-' : '+', a / 3600, a / 60 % 60] : @"GMT";
  return z;
}
+ (instancetype)timeZoneWithAbbreviation:(NSString *)abbreviation {
  if (!abbreviation) APXRaise(NSInvalidArgumentException, @"*** +[NSTimeZone timeZoneWithAbbreviation:]: nil argument");
  NSString *name = self.abbreviationDictionary[abbreviation];
  if (name) return zone_named(name);
  int seconds;
  return parse_gmt_name(abbreviation, &seconds) ? [self timeZoneForSecondsFromGMT:seconds] : nil;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithName:[coder decodeObjectOfClass:[NSString class] forKey:@"NS.name"] ?: @"GMT"];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_name forKey:@"NS.name"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }

static NSTimeZone *default_zone;
+ (NSTimeZone *)systemTimeZone {
  static NSTimeZone *system;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *p = apx_param("timezone");
    NSString *name = p && *p ? [NSString stringWithUTF8String:p] : @"GMT";
    system = zone_named(name) ?: [self timeZoneWithAbbreviation:name] ?: zone_named(@"GMT");
  });
  return system;
}
+ (void)resetSystemTimeZone {}
+ (NSTimeZone *)defaultTimeZone {
  @synchronized(self) {
    return default_zone ?: self.systemTimeZone;
  }
}
+ (void)setDefaultTimeZone:(NSTimeZone *)zone {
  @synchronized(self) {
    default_zone = zone;
  }
}
+ (NSTimeZone *)localTimeZone { return self.defaultTimeZone; }

+ (NSArray<NSString *> *)knownTimeZoneNames {
  static NSArray *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray *found = [NSMutableArray array];
    FILE *f = fopen(ZONEINFO "tzdata.zi", "r");
    char line[512], name[128];
    while (f && fgets(line, sizeof line, f)) {
      // "Z Area/City ..." is a zone, "L target Area/City" a link.
      if (line[0] == 'Z' && line[1] == ' ') sscanf(line + 2, "%127s", name);
      else if (line[0] == 'L' && line[1] == ' ') sscanf(line + 2, "%*s %127s", name);
      else continue;
      static const char *const areas[] = {"Africa/",   "America/",   "Antarctica/", "Arctic/", "Asia/",
                                          "Atlantic/", "Australia/", "Europe/",     "Indian/", "Pacific/"};
      for (size_t i = 0; i < sizeof areas / sizeof *areas; i++)
        if (!strncmp(name, areas[i], strlen(areas[i]))) [found addObject:[NSString stringWithUTF8String:name]];
    }
    if (f) fclose(f);
    [found addObject:@"GMT"];
    all = [found sortedArrayUsingSelector:@selector(compare:)];
  });
  return all;
}
static NSDictionary<NSString *, NSString *> *changed_abbreviations;
+ (NSDictionary<NSString *, NSString *> *)abbreviationDictionary {
  @synchronized(self) {
    return changed_abbreviations ?: abbreviations();
  }
}
+ (void)setAbbreviationDictionary:(NSDictionary<NSString *, NSString *> *)all {
  @synchronized(self) {
    changed_abbreviations = [all copy];
  }
}
+ (NSString *)timeZoneDataVersion {
  FILE *f = fopen(ZONEINFO "tzdata.zi", "r");
  char line[64] = "", version[32] = "";
  if (f) {
    if (fgets(line, sizeof line, f)) sscanf(line, "# version %31s", version);
    fclose(f);
  }
  return [NSString stringWithUTF8String:version];
}

- (NSString *)name { return _name; }
- (NSData *)data { return _data ?: [NSData data]; }
- (NSInteger)secondsFromGMTForDate:(NSDate *)date {
  return APXZoneOffset(self, (date ?: [NSDate date]).timeIntervalSinceReferenceDate, NULL);
}
- (NSInteger)secondsFromGMT { return APXZoneOffset(self, CFAbsoluteTimeGetCurrent(), NULL); }
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)date {
  BOOL daylight;
  APXZoneOffset(self, (date ?: [NSDate date]).timeIntervalSinceReferenceDate, &daylight);
  return daylight;
}
- (BOOL)isDaylightSavingTime { return [self isDaylightSavingTimeForDate:[NSDate date]]; }
- (NSTimeInterval)daylightSavingTimeOffsetForDate:(NSDate *)date {
  if (![self isDaylightSavingTimeForDate:date]) return 0;
  // Against the standard time around it.
  double t = date.timeIntervalSinceReferenceDate;
  int now = APXZoneOffset(self, t, NULL);
  for (int days = 30; days <= 360; days += 30) {
    BOOL daylight;
    int then = APXZoneOffset(self, t - days * 86400.0, &daylight);
    if (!daylight) return now - then;
  }
  return 3600;
}
- (NSTimeInterval)daylightSavingTimeOffset { return [self daylightSavingTimeOffsetForDate:[NSDate date]]; }
- (NSDate *)nextDaylightSavingTimeTransitionAfterDate:(NSDate *)date {
  if (_fixed) return nil;
  long t = (long)floor(date.timeIntervalSinceReferenceDate) + UNIX_TO_REFERENCE;
  for (int i = 0; i < _count; i++)
    if (_at[i] > t) return [NSDate dateWithTimeIntervalSince1970:_at[i]];
  if (!_hasRule) return nil;
  long year, best = LONG_MAX;
  int month, day;
  APXDateFromDays(APXFloorDiv(t + _standard, 86400), &year, &month, &day);
  for (long y = year; y <= year + 1; y++) {
    long a = rule_time(&_start, y) - _standard, b = rule_time(&_end, y) - _summer;
    if (a > t) best = MIN(best, a);
    if (b > t) best = MIN(best, b);
  }
  return best == LONG_MAX ? nil : [NSDate dateWithTimeIntervalSince1970:best];
}
- (NSDate *)nextDaylightSavingTimeTransition { return [self nextDaylightSavingTimeTransitionAfterDate:[NSDate date]]; }

- (NSString *)abbreviationForDate:(NSDate *)date {
  double t = (date ?: [NSDate date]).timeIntervalSinceReferenceDate;
  BOOL daylight;
  int offset = APXZoneOffset(self, t, &daylight), loc = APXLocaleIndex(nil);
  return APXZoneName(self, loc, APXLocaleRegion(nil), t, 's', daylight ? 'd' : 's') ?: APXZoneGMT(loc, offset, 's');
}
- (NSString *)abbreviation { return [self abbreviationForDate:[NSDate date]]; }
- (NSString *)localizedName:(NSTimeZoneNameStyle)style locale:(NSLocale *)locale {
  static const char widths[] = "lslsls", kinds[] = "ssddgg";
  if ((NSUInteger)style > 5) return nil;
  int loc = APXLocaleIndex(locale);
  double now = CFAbsoluteTimeGetCurrent();
  NSString *name = APXZoneName(self, loc, APXLocaleRegion(locale), now, widths[style], kinds[style]);
  if (name) return name;
  int offset = _fixed ? _standard : _standard + (kinds[style] == 'd' && _hasRule ? _summer - _standard : 0);
  if (kinds[style] == 'g' && !_fixed) {
    const char *city = APXLocF(loc, "z.C.%s", canonical_zone(self));
    NSString *text = city ? [NSString stringWithUTF8String:city]
                          : [_name.lastPathComponent stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    return APXPattern(APXLoc(loc, "z.region"), text, nil);
  }
  return APXZoneGMT(loc, offset, widths[style]);
}

- (BOOL)isEqualToTimeZone:(NSTimeZone *)other {
  return other && [_name isEqualToString:other->_name] && _fixed == other->_fixed && _standard == other->_standard;
}
- (BOOL)isEqual:(id)object {
  return object == self || ([object isKindOfClass:[NSTimeZone class]] && [self isEqualToTimeZone:object]);
}
- (NSUInteger)hash { return _name.hash; }
- (NSString *)description {
  return [NSString stringWithFormat:@"%@ (%@) offset %ld%@", _name, self.abbreviation, self.secondsFromGMT,
                                    self.isDaylightSavingTime ? @" (Daylight)" : @""];
}
@end

// ---- CFTimeZone ----
CFTimeZoneRef CFTimeZoneCopySystem(void) { return CFBridgingRetain(NSTimeZone.systemTimeZone); }
CFTimeZoneRef CFTimeZoneCopyDefault(void) { return CFBridgingRetain(NSTimeZone.defaultTimeZone); }
CFStringRef CFTimeZoneGetName(CFTimeZoneRef tz) { return (__bridge CFStringRef)[(__bridge NSTimeZone *)tz name]; }
