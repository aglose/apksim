#import "DateSkeleton.h"

typedef NS_ENUM(int, Names) {
  nEra,
  nLongEra,
  nMonth,
  nShortMonth,
  nTinyMonth,
  nAloneMonth,
  nShortAloneMonth,
  nTinyAloneMonth,
  nDay,
  nShortDay,
  nTinyDay,
  nAloneDay,
  nShortAloneDay,
  nTinyAloneDay,
  nQuarter,
  nShortQuarter,
  nAloneQuarter,
  nShortAloneQuarter,
  nCount
};
static const struct { const char *key; int first, count; } names_info[nCount] = {
    {"E.a", 0, 2}, {"E.w", 0, 2}, {"M.fw", 1, 12}, {"M.fa", 1, 12}, {"M.fn", 1, 12}, {"M.sw", 1, 12}, {"M.sa", 1, 12},
    {"M.sn", 1, 12}, {"D.fw", 0, 7}, {"D.fa", 0, 7}, {"D.fn", 0, 7}, {"D.sw", 0, 7}, {"D.sa", 0, 7}, {"D.sn", 0, 7},
    {"Q.fw", 1, 4}, {"Q.fa", 1, 4}, {"Q.sw", 1, 4}, {"Q.sa", 1, 4}};

@implementation NSDateFormatter {
  NSLocale *_locale;
  NSTimeZone *_zone;
  NSCalendar *_calendar;
  NSDate *_twoDigitStartDate, *_defaultDate;
  NSString *_format;   // set by the app; nil: from the styles
  NSString *_pattern;  // what is in use, worked out on demand
  NSDateFormatterStyle _dateStyle, _timeStyle;
  NSArray<NSString *> *_names[nCount];
  NSString *_am, *_pm;
  BOOL _relative;
}

static NSDateFormatterBehavior default_behavior = NSDateFormatterBehavior10_4;
+ (NSDateFormatterBehavior)defaultFormatterBehavior { return default_behavior; }
+ (void)setDefaultFormatterBehavior:(NSDateFormatterBehavior)b { default_behavior = b; }

- (instancetype)init {
  if (!(self = [super init])) return nil;
  _formatterBehavior = default_behavior;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  _dateStyle = [coder decodeIntegerForKey:@"NS.dateStyle"];
  _timeStyle = [coder decodeIntegerForKey:@"NS.timeStyle"];
  _format = [coder decodeObjectOfClass:[NSString class] forKey:@"NS.format"];
  _locale = [coder decodeObjectOfClass:[NSLocale class] forKey:@"NS.locale"];
  _zone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timeZone"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  HOLD;
  [coder encodeInteger:_dateStyle forKey:@"NS.dateStyle"];
  [coder encodeInteger:_timeStyle forKey:@"NS.timeStyle"];
  if (_format) [coder encodeObject:_format forKey:@"NS.format"];
  if (_locale) [coder encodeObject:_locale forKey:@"NS.locale"];
  if (_zone) [coder encodeObject:_zone forKey:@"NS.timeZone"];
}
- (id)copyWithZone:(NSZone *)zone {
  HOLD;
  NSDateFormatter *f = [[[self class] alloc] init];
  f->_locale = _locale, f->_zone = _zone, f->_calendar = [_calendar copy], f -> _format = _format,
  f->_dateStyle = _dateStyle;
  f->_timeStyle = _timeStyle, f->_am = _am, f->_pm = _pm, f->_relative = _relative;
  for (int i = 0; i < nCount; i++) f->_names[i] = _names[i];
  f->_lenient = _lenient, f->_twoDigitStartDate = _twoDigitStartDate, f->_defaultDate = _defaultDate;
  f->_formattingContext = _formattingContext, f->_generatesCalendarDates = _generatesCalendarDates;
  f->_formatterBehavior = _formatterBehavior;
  return f;
}

// ---- Settings ----
- (NSLocale *)locale { HOLD; return _locale ?: NSLocale.currentLocale; }
- (void)setLocale:(NSLocale *)locale {
  HOLD;
  _locale = [locale copy];
  _pattern = nil;
}
- (NSTimeZone *)timeZone { HOLD; return _zone ?: _calendar.timeZone ?: NSTimeZone.defaultTimeZone; }
- (void)setTimeZone:(NSTimeZone *)zone { HOLD; _zone = [zone copy]; }
- (NSCalendar *)calendar {
  HOLD;
  if (_calendar) return _calendar;
  NSCalendar *c = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  c.locale = self.locale;
  c.timeZone = self.timeZone;
  return c;
}
- (void)setCalendar:(NSCalendar *)calendar { HOLD; _calendar = [calendar copy]; }
- (NSDate *)twoDigitStartDate { HOLD; return _twoDigitStartDate; }
- (void)setTwoDigitStartDate:(NSDate *)date { HOLD; _twoDigitStartDate = [date copy]; }
- (NSDate *)defaultDate { HOLD; return _defaultDate; }
- (void)setDefaultDate:(NSDate *)date { HOLD; _defaultDate = [date copy]; }
- (NSDateFormatterStyle)dateStyle { return _dateStyle; }
- (NSDateFormatterStyle)timeStyle { return _timeStyle; }
- (void)setDateStyle:(NSDateFormatterStyle)style {
  HOLD;
  _dateStyle = style;
  _format = _pattern = nil;
}
- (void)setTimeStyle:(NSDateFormatterStyle)style {
  HOLD;
  _timeStyle = style;
  _format = _pattern = nil;
}
- (BOOL)doesRelativeDateFormatting { return _relative; }
- (void)setDoesRelativeDateFormatting:(BOOL)relative { _relative = relative; }

static char style_letter(NSDateFormatterStyle s) { return " SMLF"[s > 4 ? 4 : s]; }
- (NSString *)dateFormat {
  HOLD;
  if (_format) return _format;
  if (_pattern) return _pattern;
  int loc = APXLocaleIndex(self.locale);
  char hour = 0;
  if ([self.locale.localeIdentifier rangeOfString:@"hours="].length) hour = APXPreferredHour(self.locale);
  NSString *date = _dateStyle ? [NSString stringWithUTF8String:APXLocF(loc, "d.%c", style_letter(_dateStyle))] : nil;
  NSString *time = _timeStyle ? [NSString stringWithUTF8String:APXLocF(loc, "t.%c", style_letter(_timeStyle))] : nil;
  if (time && hour && [time rangeOfString:hour == 'h' ? @"h" : @"H"].length == 0)
    time = APXPatternForTemplate(_timeStyle == NSDateFormatterShortStyle    ? @"jmm"
                                 : _timeStyle == NSDateFormatterMediumStyle ? @"jmmss"
                                 : _timeStyle == NSDateFormatterLongStyle   ? @"jmmssz"
                                                                            : @"jmmsszzzz",
                                 self.locale);
  if (date && time) _pattern = APXPattern(APXLocF(loc, "g.%c", style_letter(_dateStyle)), time, date);
  else _pattern = date ?: time ?: @"";
  return _pattern;
}
- (void)setDateFormat:(NSString *)format { HOLD; _format = [format copy] ?: @""; }
+ (NSString *)dateFormatFromTemplate:(NSString *)template options:(NSUInteger)options locale:(NSLocale *)locale {
  return template ? APXPatternForTemplate(template, locale) : nil;
}
- (void)setLocalizedDateFormatFromTemplate:(NSString *)template {
  self.dateFormat = APXPatternForTemplate(template, self.locale);
}

- (NSArray<NSString *> *)apx_names:(Names)which {
  HOLD;
  if (_names[which]) return _names[which];
  int loc = APXLocaleIndex(self.locale);
  NSMutableArray *out = [NSMutableArray array];
  for (int i = 0; i < names_info[which].count; i++)
    [out addObject:[NSString
                       stringWithUTF8String:APXLocF(loc, "%s.%d", names_info[which].key, names_info[which].first + i)
                                                ?: ""]];
  return [out copy];
}
#define SYMBOLS(getter, setter, which) \
  -(NSArray<NSString *> *)getter { return [self apx_names:which]; } \
  -(void)setter : (NSArray<NSString *> *)names { HOLD; _names[which] = [names copy]; }
SYMBOLS(eraSymbols, setEraSymbols, nEra)
SYMBOLS(longEraSymbols, setLongEraSymbols, nLongEra)
SYMBOLS(monthSymbols, setMonthSymbols, nMonth)
SYMBOLS(shortMonthSymbols, setShortMonthSymbols, nShortMonth)
SYMBOLS(veryShortMonthSymbols, setVeryShortMonthSymbols, nTinyMonth)
SYMBOLS(standaloneMonthSymbols, setStandaloneMonthSymbols, nAloneMonth)
SYMBOLS(shortStandaloneMonthSymbols, setShortStandaloneMonthSymbols, nShortAloneMonth)
SYMBOLS(veryShortStandaloneMonthSymbols, setVeryShortStandaloneMonthSymbols, nTinyAloneMonth)
SYMBOLS(weekdaySymbols, setWeekdaySymbols, nDay)
SYMBOLS(shortWeekdaySymbols, setShortWeekdaySymbols, nShortDay)
SYMBOLS(veryShortWeekdaySymbols, setVeryShortWeekdaySymbols, nTinyDay)
SYMBOLS(standaloneWeekdaySymbols, setStandaloneWeekdaySymbols, nAloneDay)
SYMBOLS(shortStandaloneWeekdaySymbols, setShortStandaloneWeekdaySymbols, nShortAloneDay)
SYMBOLS(veryShortStandaloneWeekdaySymbols, setVeryShortStandaloneWeekdaySymbols, nTinyAloneDay)
SYMBOLS(quarterSymbols, setQuarterSymbols, nQuarter)
SYMBOLS(shortQuarterSymbols, setShortQuarterSymbols, nShortQuarter)
SYMBOLS(standaloneQuarterSymbols, setStandaloneQuarterSymbols, nAloneQuarter)
SYMBOLS(shortStandaloneQuarterSymbols, setShortStandaloneQuarterSymbols, nShortAloneQuarter)
- (NSString *)AMSymbol { HOLD; return _am ?: APXLocString(APXLocaleIndex(self.locale), "P.fw.am"); }
- (void)setAMSymbol:(NSString *)s { HOLD; _am = [s copy]; }
- (NSString *)PMSymbol { HOLD; return _pm ?: APXLocString(APXLocaleIndex(self.locale), "P.fw.pm"); }
- (void)setPMSymbol:(NSString *)s { HOLD; _pm = [s copy]; }

// ---- Formatting ----
static void put_number(APXBuf *b, int loc, long v, int width) {
  NSString *letters = loc >> 16 ? APXLetterNumber(loc, v) : nil;
  if (letters) { APXBufStr(b, letters); return; }
  char s[32];
  int n = snprintf(s, sizeof s, "%0*ld", width, v);
  unichar zero = APXZeroDigit(loc);
  if (zero == '0') APXBufAscii(b, s, n);
  else
    for (int i = 0; i < n; i++) APXBufChar(b, s[i] == '-' ? '-' : zero + s[i] - '0');
}
static void put_offset(APXBuf *b, int offset, BOOL colon, BOOL minutes, BOOL seconds) {
  int a = abs(offset);
  char s[16];
  int n = snprintf(s, sizeof s, "%c%02d", offset < 0 ? '-' : '+', a / 3600);
  if (minutes || a / 60 % 60) n += snprintf(s + n, sizeof s - n, colon ? ":%02d" : "%02d", a / 60 % 60);
  if (seconds && a % 60) n += snprintf(s + n, sizeof s - n, colon ? ":%02d" : "%02d", a % 60);
  APXBufAscii(b, s, n);
}
- (void)apx_put:(int)loc names:(Names)which index:(int)i into:(APXBuf *)b {
  if (_names[which]) {
    APXBufStr(b, (NSUInteger)i < _names[which].count ? _names[which][i] : @"");
    return;
  }
  const char *s = APXLocF(loc, "%s.%d", names_info[which].key, names_info[which].first + i) ?: "";
  APXBufUTF8(b, s, strlen(s));
}

// "in the afternoon", "noon": b (noon only) and B. Never "midnight", which does not say of which day; ICU leaves it out
// as well.
static const char *day_period(int loc, char field, int width, const APXFields *f, BOOL onTheHour) {
  char w = width == 4 ? 'w' : width == 5 ? 'n' : 'a';
  const char *rules = APXRootData("dp", APXLangOfData(loc)), *name = NULL;
  for (const char *p = rules; p && *p;) {
    char period[16];
    int from, to;
    if (sscanf(p, "%15s %d %d", period, &from, &to) != 3) break;
    BOOL point = from == to;
    BOOL in = point       ? onTheHour && f->hour == from % 24
              : from < to ? f->hour >= from && f->hour < to
                          : f->hour >= from || f->hour < to;
    if (in && (point ? from == 12 : field == 'B') && (name = APXLocF(loc, "P.f%c.%s", w, period))) return name;
    p = strchr(p, ';');
    if (p) p++;
  }
  return APXLocF(loc, "P.f%c.%s", field == 'b' && w == 'a' ? 'w' : w, f->hour < 12 ? "am" : "pm");
}

- (BOOL)apx_put:(APXBuf *)b
          field:(char)c
          width:(int)n
         fields:(const APXFields *)f
           time:(double)t
        pattern:(const APXStr *)pattern
         locale:(int)loc
           zone:(NSTimeZone *)zone
       calendar:(NSCalendar *)calendar {
  switch (c) {
    case 'G':
      if (n == 5) {
        const char *s = APXLocF(loc, "E.n.%d", f->year > 0);
        APXBufUTF8(b, s, strlen(s));
      } else {
        [self apx_put:loc names:n == 4 ? nLongEra : nEra index:f->year > 0 into:b];
      }
      return YES;
    case 'y': case 'U': case 'r': {
      long y = f->year > 0 ? f->year : 1 - f->year;
      put_number(b, loc, n == 2 ? y % 100 : y, n);
      return YES;
    }
    case 'u': put_number(b, loc, f->year, n); return YES;
    case 'Y': case 'w': case 'W': {
      NSCalendar *cal = [calendar copy];
      cal.timeZone = zone;
      NSDateComponents *w =
          [cal components:NSCalendarUnitWeekOfYear | NSCalendarUnitWeekOfMonth | NSCalendarUnitYearForWeekOfYear
                 fromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:t]];
      put_number(b, loc,
                 c == 'w'   ? w.weekOfYear
                 : c == 'W' ? w.weekOfMonth
                 : n == 2   ? w.yearForWeekOfYear % 100
                            : w.yearForWeekOfYear,
                 n);
      return YES;
    }
    case 'Q': case 'q': {
      int q = (f->month - 1) / 3;
      if (n <= 2) put_number(b, loc, q + 1, n);
      else if (n == 5) put_number(b, loc, q + 1, 1);
      else
        [self apx_put:loc names:c == 'Q' ? (n == 4 ? nQuarter : nShortQuarter)
                                : n == 4 ? nAloneQuarter
                                         : nShortAloneQuarter
                index:q
                 into:b];
      return YES;
    }
    case 'M': case 'L':
      if (n <= 2) put_number(b, loc, f->month, n);
      else
        [self apx_put:loc names:(c == 'M' ? nMonth : nAloneMonth) + (n == 4   ? 0
                                                                     : n == 3 ? 1
                                                                              : 2)
                index:f->month - 1
                 into:b];
      return YES;
    case 'd': put_number(b, loc, f->day, n); return YES;
    case 'D': put_number(b, loc, f->days - APXDaysFromDate(f->year, 1, 1) + 1, n); return YES;
    case 'F': put_number(b, loc, (f->day - 1) / 7 + 1, n); return YES;
    case 'g': put_number(b, loc, f->days + 40587, n); return YES;
    case 'e': case 'c':
      if (n <= 2) {
        put_number(b, loc, APXFloorMod(f->weekday - (long)calendar.firstWeekday, 7) + 1, c == 'c' ? 1 : n);
        return YES;
      }  // fall through
    case 'E':
      if (n == 6) {
        const char *s = APXLocF(loc, "D.%cs.%d", c == 'c' ? 's' : 'f', f->weekday - 1);
        APXBufUTF8(b, s, strlen(s));
      } else {
        [self apx_put:loc names:(c == 'c' ? nAloneDay : nDay) + (n == 4   ? 0
                                                                 : n == 5 ? 2
                                                                          : 1)
                index:f->weekday - 1
                 into:b];
      }
      return YES;
    case 'a': case 'b': case 'B': {
      BOOL minutes = NO, seconds = NO, quoted = NO;
      for (NSUInteger i = 0; i < pattern->n; i++) {
        unichar p = APXAt(pattern, i);
        if (p == '\'') quoted = !quoted;
        if (!quoted) minutes |= p == 'm', seconds |= p == 's';
      }
      BOOL sharp = (!minutes || !f->minute) && (!seconds || !f->second);
      NSString *own = f->hour < 12 ? _am : _pm;
      if (c != 'a' && (c == 'B' || (sharp && f->hour == 12))) own = nil;
      const char *s = c == 'a' ? APXLocF(loc, "P.f%c.%s", n == 5 ? 'n' : 'w', f->hour < 12 ? "am" : "pm")
                               : day_period(loc, c, n, f, sharp);
      if (own) APXBufStr(b, own);
      else APXBufUTF8(b, s, strlen(s));
      return YES;
    }
    case 'h': put_number(b, loc, f->hour % 12 ?: 12, n); return YES;
    case 'H': put_number(b, loc, f->hour, n); return YES;
    case 'k': put_number(b, loc, f->hour ?: 24, n); return YES;
    case 'K': put_number(b, loc, f->hour % 12, n); return YES;
    case 'm': put_number(b, loc, f->minute, n); return YES;
    case 's': put_number(b, loc, f->second, n); return YES;
    case 'S': {
      // Milliseconds are all there is: further digits are zero. A date a hair below its millisecond counts as it.
      int ms = (int)MIN(floor((t - floor(t)) * 1000 + 1e-4), 999);
      if (n < 3) ms /= n == 1 ? 100 : 10;
      put_number(b, loc, ms, MIN(n, 3));
      for (int i = 3; i < n; i++) put_number(b, loc, 0, 1);
      return YES;
    }
    case 'A':
      put_number(b, loc, (f->hour * 3600L + f->minute * 60 + f->second) * 1000 + f->nanosecond / 1000000, n);
      return YES;
    case 'Z':
      if (n == 4) APXBufStr(b, APXZoneGMT(loc, f->offset, 'l'));
      else if (n == 5 && !f->offset) APXBufAscii(b, "Z", 1);
      else put_offset(b, f->offset, n == 5, YES, YES);
      return YES;
    case 'X': case 'x':
      if (n > 5) return NO;
      if (c == 'X' && !f->offset) APXBufAscii(b, "Z", 1);
      else put_offset(b, f->offset, n == 3 || n == 5, n > 1, n > 3);
      return YES;
    case 'O': APXBufStr(b, APXZoneGMT(loc, f->offset, n == 4 ? 'l' : 's')); return YES;
    case 'z': case 'v': case 'V': {
      if (c == 'V' && n == 2) return APXBufStr(b, zone.name), YES;
      if (c == 'V' && n >= 3) {
        NSString *city = nil;
        const char *exemplar = APXLocF(loc, "z.C.%s", zone.name.UTF8String);
        city = exemplar ? [NSString stringWithUTF8String:exemplar]
                        : [zone.name.lastPathComponent stringByReplacingOccurrencesOfString:@"_" withString:@" "];
        if (n == 3) APXBufStr(b, city);
        else if ([zone.name rangeOfString:@"/"].length) APXBufPattern(b, APXLoc(loc, "z.region"), city, nil);
        else APXBufStr(b, APXZoneGMT(loc, f->offset, 'l'));
        return YES;
      }
      BOOL daylight;
      APXZoneOffset(zone, t, &daylight);
      char width = n == 4 ? 'l' : 's', kind = c == 'v' ? 'g' : daylight ? 'd' : 's';
      NSString *name = APXZoneName(zone, loc, "", t, width, kind);
      if (!name && c == 'v' && [zone.name rangeOfString:@"/"].length)
        name = [zone localizedName:NSTimeZoneNameStyleGeneric locale:self.locale];
      APXBufStr(b, name ?: APXZoneGMT(loc, f->offset, width));
      return YES;
    }
    default: return NO;
  }
}

- (NSString *)apx_string:(NSTimeInterval)t pattern:(NSString *)text {
  int loc = APXLocaleIndex(self.locale);
  NSTimeZone *zone = self.timeZone;
  NSCalendar *calendar = self.calendar;
  APXFields f = APXFieldsAt(t, zone);
  APXStr p = APXStrOpen(text);
  APXBuf b = {0};
  BOOL ok = YES;
  for (NSUInteger i = 0; i < p.n && ok;) {
    unichar c = APXAt(&p, i);
    if (c == '\'') {
      if (i + 1 < p.n && APXAt(&p, i + 1) == '\'') {
        APXBufAscii(&b, "'", 1);
        i += 2;
        continue;
      }
      for (i++; i < p.n; i++) {
        unichar q = APXAt(&p, i);
        if (q == '\'' && !(i + 1 < p.n && APXAt(&p, i + 1) == '\'')) break;
        if (q == '\'') i++;
        APXBufUTF16(&b, &q, 1);
      }
      i++;
    } else if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) {
      NSUInteger n = 1;
      while (i + n < p.n && APXAt(&p, i + n) == c) n++;
      ok = [self apx_put:&b field:(char)c width:(int)MIN(n, 60ul) fields:&f time:t pattern:&p locale:loc zone:zone
                calendar:calendar];
      i += n;
    } else {
      NSUInteger n = 1;
      while (i + n < p.n) {
        unichar q = APXAt(&p, i + n);
        if (q == '\'' || (q >= 'a' && q <= 'z') || (q >= 'A' && q <= 'Z')) break;
        n++;
      }
      if (p.w) APXBufUTF16(&b, p.w + i, n);
      else APXBufAscii(&b, (const char *)p.a + i, n);
      i += n;
    }
  }
  APXStrClose(&p);
  if (!ok) {
    APXBufFree(&b);
    return nil;  // ICU refuses letters that mean nothing, such as an unquoted T
  }
  return APXBufString(&b);
}

- (NSString *)stringFromDate:(NSDate *)date {
  HOLD;
  if (!date) return nil;
  double t = date.timeIntervalSinceReferenceDate;
  NSString *s = nil;
  if (_relative && !_format && _dateStyle) {
    int loc = APXLocaleIndex(self.locale);
    NSTimeZone *zone = self.timeZone;
    long days = APXFieldsAt(t, zone).days - APXFieldsAt(CFAbsoluteTimeGetCurrent(), zone).days;
    const char *name = labs(days) <= 2 ? APXLocF(loc, "r.day.l.%ld", days) : NULL;
    if (name) {
      s = APXCapitalizeFirst([NSString stringWithUTF8String:name]);
      if (_timeStyle) {
        NSString *time =
            [self apx_string:t pattern:[NSString stringWithUTF8String:APXLocF(loc, "t.%c", style_letter(_timeStyle))]];
        NSString *glue = [NSString stringWithUTF8String:APXLocF(loc, "g.%c", style_letter(_dateStyle))];
        s = APXPattern([glue stringByReplacingOccurrencesOfString:@"'" withString:@""].UTF8String, time, s);
      }
      return s;
    }
  }
  s = [self apx_string:t pattern:self.dateFormat];
  if (_formattingContext == NSFormattingContextBeginningOfSentence ||
      _formattingContext == NSFormattingContextStandalone)
    s = APXCapitalizeFirst(s);
  return s;
}
+ (NSString *)localizedStringFromDate:(NSDate *)date
                            dateStyle:(NSDateFormatterStyle)dstyle
                            timeStyle:(NSDateFormatterStyle)tstyle {
  NSDateFormatter *f = [[NSDateFormatter alloc] init];
  f.dateStyle = dstyle;
  f.timeStyle = tstyle;
  return [f stringFromDate:date];
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSDate class]] ? [self stringFromDate:object] : nil;
}

// ---- Parsing ----
typedef struct {
  long era, year, month, day, hour, half, minute, second, weekday, dayOfYear, week, weekYear;  // LONG_MIN: not given
  double fraction;
  uint32_t periods;  // bit h: the day period read is the hour's
  BOOL hasOffset, twelve, shortYear;
  int offset;
} Parsed;

static NSUInteger skip_space(const APXStr *s, NSUInteger i) {
  while (i < s->n && APXIsWhitespace(APXAt(s, i), YES)) i++;
  return i;
}
static BOOL read_digits(const APXStr *s, NSUInteger *at, NSUInteger most, long *value, NSUInteger *count) {
  NSUInteger i = *at, n = 0;
  long v = 0;
  for (; i < s->n && n < most; i++, n++) {
    int digit = APXDigitValue(APXAt(s, i));
    if (digit < 0) break;
    v = MIN(v * 10 + digit, 100000000000000000L);
  }
  if (count) *count = n;
  if (!n) return NO;
  *at = i;
  *value = v;
  return YES;
}
// Length of name when s has it at i, ignoring case; spaces of any kind are alike.
static NSUInteger match_name(const APXStr *s, NSUInteger i, NSString *name) {
  APXStr n = APXStrOpen(name);
  NSUInteger k = 0;
  while (k < n.n && i + k < s->n) {
    uint32_t a = APXAt(&n, k), b = APXAt(s, i + k);
    if (a != b && APXToLower(a) != APXToLower(b) && !(APXIsWhitespace(a, NO) && APXIsWhitespace(b, NO)) &&
        !((a == '\'' || a == 0x2019) && (b == '\'' || b == 0x2019)))
      break;
    k++;
  }
  NSUInteger r = n.n && k == n.n ? k : 0;
  APXStrClose(&n);
  return r;
}
static long match_list(const APXStr *s, NSUInteger *i, NSArray<NSArray<NSString *> *> *lists) {
  NSUInteger best = 0;
  long found = -1;
  for (NSArray<NSString *> *names in lists) {
    long k = 0;
    for (NSString *name in names) {
      NSUInteger n = match_name(s, *i, name);
      // "Mar." is also read for "Mar" and the reverse.
      if (!n && [name hasSuffix:@"."]) n = match_name(s, *i, [name substringToIndex:name.length - 1]);
      if (n > best) best = n, found = k;
      k++;
    }
  }
  if (found >= 0) *i += best;
  return found;
}

static BOOL read_offset(const APXStr *s, NSUInteger *at, int *offset) {
  NSUInteger i = *at, count;
  if (i >= s->n) return NO;
  unichar c = APXAt(s, i);
  if (c != '+' && c != '-' && c != 0x2212) return NO;
  long h, m = 0, sec = 0;
  i++;
  if (!read_digits(s, &i, 4, &h, &count)) return NO;
  if (count > 2) {
    m = h % 100, h /= 100;
  } else if (i + 1 < s->n && APXAt(s, i) == ':') {
    NSUInteger j = i + 1;
    if (read_digits(s, &j, 2, &m, &count)) i = j;
    if (i < s->n && APXAt(s, i) == ':') {
      j = i + 1;
      if (read_digits(s, &j, 2, &sec, &count)) i = j;
    }
  }
  if (h > 23 || m > 59) return NO;
  *offset = (int)((h * 3600 + m * 60 + sec) * (c == '+' ? 1 : -1));
  *at = i;
  return YES;
}

- (BOOL)apx_readZone:(const APXStr *)s at:(NSUInteger *)at into:(Parsed *)r zone:(NSTimeZone **)zone {
  NSUInteger i = *at;
  if (i < s->n && (APXAt(s, i) | 32) == 'z' && (i + 1 == s->n || !isalpha(MIN(APXAt(s, i + 1), 127)))) {
    r->hasOffset = YES, r->offset = 0;
    *at = i + 1;
    return YES;
  }
  if (read_offset(s, at, &r->offset)) return r->hasOffset = YES;
  int loc = APXLocaleIndex(self.locale);
  NSUInteger n = match_name(s, i, @"GMT") ?: match_name(s, i, @"UTC") ?: match_name(s, i, APXLocString(loc, "z.gmt0"));
  if (n) {
    i += n;
    r->hasOffset = YES;
    if (!read_offset(s, &i, &r->offset)) r->offset = 0;
    *at = i;
    return YES;
  }
  // The formatter's own zone by name, then an identifier or an abbreviation.
  static const char kinds[] = "sdg";
  NSTimeZone *own = self.timeZone;
  for (int k = 0; k < 6; k++) {
    NSString *name = APXZoneName(own, loc, "", 0, k < 3 ? 'l' : 's', kinds[k % 3]);
    if (!name || !(n = match_name(s, i, name))) continue;
    *zone = own;
    if (k % 3 != 2) {
      // "PDT" on a winter date still means the summer offset.
      double t = CFAbsoluteTimeGetCurrent();
      BOOL daylight = NO;
      for (int m = 0; m < 12; m++) {
        int offset = APXZoneOffset(own, t + m * 2629746.0, &daylight);
        if (daylight == (k % 3 == 1)) {
          r->hasOffset = YES, r->offset = offset;
          break;
        }
      }
    }
    *at = i + n;
    return YES;
  }
  APXBuf word = {0};
  NSUInteger j = i;
  for (; j < s->n; j++) {
    unichar c = APXAt(s, j);
    if (!(c < 128 && (isalnum(c) || c == '/' || c == '_' || c == '-' || c == '+'))) break;
    APXBufUTF16(&word, &c, 1);
  }
  NSString *name = APXBufString(&word);
  if (!name.length) return NO;
  NSString *listed = NSTimeZone.abbreviationDictionary[name.uppercaseString];
  NSTimeZone *z = listed ? [NSTimeZone timeZoneWithName:listed] : [NSTimeZone timeZoneWithName:name];
  if (!z) return NO;
  *zone = z;
  if (listed && [name.uppercaseString hasSuffix:@"DT"] && z.secondsFromGMT != 0) {
    BOOL daylight = NO;
    for (int m = 0; m < 12 && !daylight; m++) {
      int offset = APXZoneOffset(z, m * 2629746.0, &daylight);
      if (daylight) r->hasOffset = YES, r->offset = offset;
    }
  }
  *at = j;
  return YES;
}

- (BOOL)apx_read:(const APXStr *)s
              at:(NSUInteger *)at
           field:(char)c
           width:(NSUInteger)n
        abutting:(BOOL)abutting
            into:(Parsed *)r
            zone:(NSTimeZone **)zone {
  NSUInteger i = skip_space(s, *at), count = 0;
  long v = 0;
  BOOL names = NO;
  long *slot = NULL;
  switch (c) {
    case 'G':
      r->era = match_list(s, &i, @[[self apx_names:nLongEra], [self apx_names:nEra]]);
      names = YES;
      slot = &r->era;
      break;
    case 'M': case 'L':
      if (n < 3) break;
      names = YES, slot = &r->month;
      v = match_list(s, &i, @[
        [self apx_names:nMonth], [self apx_names:nAloneMonth], [self apx_names:nShortMonth],
        [self apx_names:nShortAloneMonth]
      ]);
      r->month = v < 0 ? -1 : v + 1;
      break;
    case 'E': case 'e': case 'c':
      if (c != 'E' && n < 3) break;
      names = YES, slot = &r->weekday;
      v = match_list(s, &i, @[
        [self apx_names:nDay], [self apx_names:nAloneDay], [self apx_names:nShortDay], [self apx_names:nShortAloneDay]
      ]);
      r->weekday = v < 0 ? -1 : v + 1;
      break;
    case 'Q': case 'q':
      if (n < 3) break;
      v = match_list(s, &i,
                     @[[self apx_names:nQuarter], [self apx_names:nShortQuarter], [self apx_names:nAloneQuarter]]);
      if (v < 0) return NO;
      if (r->month == LONG_MIN) r->month = v * 3 + 1;
      *at = i;
      return YES;
    case 'a': case 'b': case 'B': {
      int loc = APXLocaleIndex(self.locale);
      names = YES, slot = &r->half;
      NSArray *tiny = n == 5 ? @[APXLocString(loc, "P.fn.am"), APXLocString(loc, "P.fn.pm")] : @[];
      NSUInteger longest = 0;
      r->periods = 0;
      if (c != 'a')
        for (int h = 0; h < 48; h++) {  // each hour's name, and its name on the hour
          const APXFields f = {.hour = h % 24};
          NSUInteger k = match_name(s, i, [NSString stringWithUTF8String:day_period(loc, c, (int)n, &f, h >= 24)]);
          if (!k || k < longest) continue;
          if (k > longest) r->periods = 0;
          longest = k, r->periods |= 1u << h % 24;
        }
      if (longest) i += longest, r->half = 0;
      else
        r->half = match_list(
            s, &i,
            @[@[self.AMSymbol, self.PMSymbol], @[APXLocString(loc, "P.fa.am"), APXLocString(loc, "P.fa.pm")], tiny]);
      break;
    }
    case 'z': case 'Z': case 'O': case 'v': case 'V': case 'X': case 'x': {
      if (![self apx_readZone:s at:&i into:r zone:zone]) return NO;
      *at = i;
      return YES;
    }
  }
  if (names) {
    if (*slot < 0) return NO;
    *at = i;
    return YES;
  }
  BOOL negative = c == 'u' && i < s->n && APXAt(s, i) == '-';
  if (negative) i++;
  if (!read_digits(s, &i, abutting ? n : 18, &v, &count)) return NO;
  switch (c) {
    case 'y': case 'U': case 'r':
      r->year = v, r->shortYear = n == 2 && count == 2;
      break;
    case 'u': r->year = negative ? 1 + v : v; if (negative) r->era = 0; break;
    case 'Y': r->weekYear = v; break;
    case 'w': r->week = v; break;
    case 'M': case 'L': r->month = v; break;
    case 'Q': case 'q': if (r->month == LONG_MIN) r->month = (v - 1) * 3 + 1; break;
    case 'd': r->day = v; break;
    case 'D': r->dayOfYear = v; break;
    case 'e': case 'c': r->weekday = APXFloorMod(v - 1 + (long)self.calendar.firstWeekday - 1, 7) + 1; break;
    case 'h':
    case 'K':
      r->hour = c == 'h' && v == 12 ? 0 : v, r->twelve = YES;
      if (v > 12 && !_lenient) return NO;
      break;
    case 'H': case 'k': r->hour = c == 'k' && v == 24 ? 0 : v; break;
    case 'm': r->minute = v; break;
    case 's': r->second = v; break;
    case 'S': {
      for (; count > 3; count--) v /= 10;  // milliseconds are kept, as ICU does
      r->fraction = v / pow(10, count);
      break;
    }
    case 'A':
      r->hour = v / 3600000, r->minute = v / 60000 % 60, r->second = v / 1000 % 60, r->fraction = v % 1000 / 1000.0;
      break;
    case 'F': case 'W': case 'g': break;
    default: return NO;
  }
  *at = i;
  return YES;
}

static BOOL is_numeric(char c, NSUInteger n) {
  return strchr("yuUrYwWdDFgkKhHmsSA", c) || (strchr("MLQqec", c) && n <= 2);
}

- (NSDate *)apx_dateFrom:(const APXStr *)s range:(NSRange *)used {
  HOLD;
  Parsed r;
  for (size_t i = 0; i < offsetof(Parsed, fraction) / sizeof(long); i++) ((long *)&r)[i] = LONG_MIN;
  r.fraction = 0, r.periods = 0, r.hasOffset = r.twelve = r.shortYear = NO, r.offset = 0;
  NSTimeZone *zone = nil;
  NSString *format = self.dateFormat;
  APXStr p = APXStrOpen(format);
  NSUInteger at = used->location, start = at;
  BOOL ok = p.n > 0, quoted = NO;
  for (NSUInteger i = 0; i < p.n && ok;) {
    unichar c = APXAt(&p, i);
    if (c == '\'') {
      BOOL doubled = i + 1 < p.n && APXAt(&p, i + 1) == '\'';
      if (!doubled) {
        quoted = !quoted;
        i++;
        continue;
      }
      i++;  // '' is one quote
    } else if (!quoted && ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) {
      NSUInteger n = 1;
      while (i + n < p.n && APXAt(&p, i + n) == c) n++;
      unichar next = i + n < p.n ? APXAt(&p, i + n) : 0;
      NSUInteger nextWidth = 0;
      while (next && i + n + nextWidth < p.n && APXAt(&p, i + n + nextWidth) == next) nextWidth++;
      BOOL abutting =
          next < 128 && next && isalpha(next) && is_numeric((char)c, n) && is_numeric((char)next, nextWidth);
      // The last of a run of adjacent numbers has its own width too ("yyyyMMdd").
      if (!abutting && i && is_numeric((char)c, n)) {
        unichar before = APXAt(&p, i - 1);
        abutting = before < 128 && isalpha(before) && n > 1 && is_numeric((char)before, 2) && c != 'S';
      }
      ok = [self apx_read:s at:&at field:(char)c width:n abutting:abutting into:&r zone:&zone];
      i += n;
      continue;
    }
    if (APXIsWhitespace(c, YES)) {
      NSUInteger next = skip_space(s, at);
      ok = next > at || _lenient || at >= s->n;
      at = next;
      while (i < p.n && APXIsWhitespace(APXAt(&p, i), YES)) i++;
      continue;
    }
    if (at < s->n && APXAt(s, at) != c && APXIsWhitespace(APXAt(s, at), YES)) at = skip_space(s, at);
    ok = at < s->n &&
         (APXAt(s, at) == c || ((c == '-' || c == 0x2013) && (APXAt(s, at) == '-' || APXAt(s, at) == 0x2013)));
    if (ok) at++;
    i++;
  }
  APXStrClose(&p);
  if (!ok || at == start) return nil;
  *used = NSMakeRange(start, at - start);
  return [self apx_dateWith:&r zone:zone ?: self.timeZone];
}

- (NSDate *)apx_dateWith:(Parsed *)r zone:(NSTimeZone *)zone {
#define GIVEN(x) (r->x != LONG_MIN)
  APXFields base = {.year = 2000, .month = 1, .day = 1};
  if (_defaultDate) base = APXFieldsAt(_defaultDate.timeIntervalSinceReferenceDate, zone);
  if (r->shortYear) {
    // The century that puts it within 100 years of the start date: 1950 unless set.
    APXFields from = {.year = 1950, .month = 1, .day = 1};
    if (_twoDigitStartDate) from = APXFieldsAt(_twoDigitStartDate.timeIntervalSinceReferenceDate, zone);
    r->year += APXFloorDiv(from.year, 100) * 100;
    long month = GIVEN(month) ? r->month : 1, day = GIVEN(day) ? r->day : 1;
    if (r->year < from.year ||
        (r->year == from.year && (month < from.month || (month == from.month && day < from.day))))
      r->year += 100;
  }
  long year = GIVEN(year) ? r->year : base.year;
  if (r->era == 0 && GIVEN(year)) year = 1 - year;
  long month = GIVEN(month) ? r->month : GIVEN(year) ? 1 : base.month;
  long day = GIVEN(day) ? r->day : GIVEN(year) || GIVEN(month) ? 1 : base.day;
  long hour = GIVEN(hour) ? r->hour : 0, minute = GIVEN(minute) ? r->minute : 0, second = GIVEN(second) ? r->second : 0;
  if (_defaultDate && !GIVEN(hour) && !GIVEN(minute)) hour = base.hour, minute = base.minute, second = base.second;
  if (r->twelve && (r->periods ? !(r->periods >> hour & 1) && r->periods >> (hour + 12) & 1 : r->half == 1)) hour += 12;
  if (!_lenient && (month < 1 || month > 12 || day < 1 || hour > 23 || minute > 59 || second > 59)) return nil;
  if (!_lenient && day > APXDaysInMonth(year, (int)month)) return nil;
  year += APXFloorDiv(month - 1, 12);
  long days = APXDaysFromDate(year, (int)APXFloorMod(month - 1, 12) + 1, day);
  if (GIVEN(dayOfYear)) {
    days = APXDaysFromDate(year, 1, 1) + r->dayOfYear - 1;
  } else if (GIVEN(week) || GIVEN(weekYear)) {
    if (!GIVEN(day) && !GIVEN(month)) {
      NSDateComponents *c = [NSDateComponents new];
      c.yearForWeekOfYear = GIVEN(weekYear) ? r->weekYear : year;
      c.weekOfYear = GIVEN(week) ? r->week : 1;
      if (GIVEN(weekday)) c.weekday = r->weekday;
      NSCalendar *cal = [self.calendar copy];
      cal.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
      days = (long)floor([cal dateFromComponents:c].timeIntervalSince1970 / 86400);
    } else if (GIVEN(weekYear) && !GIVEN(year)) {  // "YYYY-MM-dd", a common slip for yyyy
      days = APXDaysFromDate(r->weekYear, (int)month, day);
    }
  } else if (GIVEN(weekday) && !GIVEN(day)) {
    days += APXFloorMod(r->weekday - APXWeekday(days), 7);
  }
  if (!_lenient && GIVEN(weekday) && APXWeekday(days) != r->weekday) return nil;
  double local = (double)days * 86400 + hour * 3600 + minute * 60 + second, t;
  if (r->hasOffset) {
    t = local - UNIX_TO_REFERENCE - r->offset;
  } else {
    t = APXReferenceFromLocal(local, zone, NO);
    // A time skipped by the change to summer time does not exist.
    if (!_lenient && t + UNIX_TO_REFERENCE + APXZoneOffset(zone, t, NULL) != local) return nil;
  }
  return [NSDate dateWithTimeIntervalSinceReferenceDate:t + r->fraction];
}

- (NSDate *)dateFromString:(NSString *)string {
  if (!string) return nil;
  APXStr s = APXStrOpen(string);
  NSRange used = NSMakeRange(0, s.n);
  NSDate *date = [self apx_dateFrom:&s range:&used];
  if (date && skip_space(&s, NSMaxRange(used)) < s.n) date = nil;
  APXStrClose(&s);
  return date;
}
- (BOOL)getObjectValue:(id *)object forString:(NSString *)string range:(NSRange *)range error:(NSError **)error {
  APXStr s = APXStrOpen(string);
  NSRange used = range ? *range : NSMakeRange(0, s.n);
  NSUInteger whole = s.n;
  s.n = MIN(s.n, NSMaxRange(used));
  NSDate *date = [self apx_dateFrom:&s range:&used];
  s.n = whole;
  APXStrClose(&s);
  if (!date) {
    if (error)
      *error = APXCocoaError(NSFormattingError, [NSString stringWithFormat:@"The value “%@” is invalid.", string]);
    return NO;
  }
  if (range) *range = used;
  if (object) *object = date;
  return YES;
}
- (BOOL)getObjectValue:(id *)object forString:(NSString *)string errorDescription:(NSString **)error {
  NSDate *date = [self dateFromString:string];
  if (date && object) *object = date;
  if (!date && error) *error = [NSString stringWithFormat:@"The value “%@” is invalid.", string];
  return date != nil;
}
@end
