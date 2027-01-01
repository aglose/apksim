// Two dates as one text, the fields they share written once: the locale's interval patterns name, for a skeleton and
// the largest field that differs, a pattern that has the start's fields and then the end's.
#import "DateSkeleton.h"

// The fields of a template, in the order of the interval data's names.
static const char kFields[] = "GyQMEdBhHKkmsv";
typedef struct { uint8_t n[sizeof kFields]; } Fields;
#define F(letter) (strchr(kFields, letter) - kFields)
#define TIME_FROM F('B')

static Fields fields_of(const char *text, char hour) {
  Fields f = {{0}};
  BOOL quoted = NO;
  for (; *text; text++) {
    char c = *text;
    if (c == '\'') quoted = !quoted;
    if (quoted) continue;
    if (c == 'j' || c == 'J' || c == 'C') c = hour;
    if (c == 'L') c = 'M';
    if (c == 'c' || c == 'e') c = 'E';
    if (c == 'z' || c == 'V' || c == 'O' || c == 'Z') c = 'v';
    const char *at = strchr(kFields, c);
    if (at && *at) f.n[at - kFields]++;
  }
  if (f.n[F('E')] <= 3) f.n[F('E')] = MIN(f.n[F('E')], 1);
  if (f.n[F('M')] < 3) f.n[F('M')] = MIN(f.n[F('M')], 1);
  f.n[F('m')] = MIN(f.n[F('m')], 1), f.n[F('d')] = MIN(f.n[F('d')], 1);
  return f;
}
static BOOL has(const Fields *f, int from, int to) {
  for (int i = from; i < to; i++)
    if (f->n[i]) return YES;
  return NO;
}

// The interval pattern for a set of fields when the given one ("y M d a h m") is the largest to differ, its names as
// wide as asked for; nil when the locale has none.
static NSString *interval_pattern(int loc, const Fields *want, char differs) {
  int lo = 0, hi = apx_loc_key_count;
  while (lo < hi) {
    int mid = (lo + hi) / 2;
    if (strcmp(apx_loc_pool + apx_loc_keys[mid], "i.") < 0) lo = mid + 1;
    else hi = mid;
  }
  const char *found = NULL;
  Fields have = {{0}};
  int best = INT_MAX;
  for (; lo < apx_loc_key_count && !strncmp(apx_loc_pool + apx_loc_keys[lo], "i.", 2); lo++) {
    const char *key = apx_loc_pool + apx_loc_keys[lo], *dot = strrchr(key, '.');
    if (dot[1] != differs || dot < key + 2) continue;
    char name[32];
    snprintf(name, sizeof name, "%.*s", (int)(dot - key - 2), key + 2);
    Fields f = fields_of(name, 'h');
    int d = 0;
    for (size_t i = 0; i < sizeof kFields - 1 && d < INT_MAX; i++) {
      if (!f.n[i] != !want->n[i]) d = INT_MAX;
      else d += abs(f.n[i] - want->n[i]) + ((f.n[i] >= 3) != (want->n[i] >= 3) && kFields[i] == 'M' ? 0x100 : 0);
    }
    if (d >= best) continue;
    const char *pattern = APXLoc(loc, key);
    if (pattern) found = pattern, best = d, have = f;
  }
  if (!found) return nil;
  APXBuf b = {0};
  BOOL quoted = NO;
  for (const char *p = found; *p;) {
    if (*p == '\'') quoted = !quoted;
    int n = 1;
    while ((p[n] & 0xc0) == 0x80 || (p[n] == *p && *p != '\'' && *p > 0)) n++;
    const char *at = quoted ? NULL : strchr(kFields, *p == 'L' ? 'M' : *p);
    int width = n;
    if (at && have.n[at - kFields] == n) width = MAX(n, want->n[at - kFields]);
    APXBufUTF8(&b, p, n);
    for (int i = n; i < width; i++) APXBufAscii(&b, p, 1);
    p += n;
  }
  return APXBufString(&b);
}

@implementation NSDateIntervalFormatter {
  NSDateFormatter *_dates;  // locale, zone and calendar
  NSString *_template;
  NSDateIntervalFormatterStyle _dateStyle, _timeStyle;
}
- (instancetype)init {
  if ((self = [super init])) _dates = [NSDateFormatter new];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  _dateStyle = [coder decodeIntegerForKey:@"NS.dateStyle"];
  _timeStyle = [coder decodeIntegerForKey:@"NS.timeStyle"];
  _template = [coder decodeObjectOfClass:[NSString class] forKey:@"NS.dateTemplate"];
  self.locale = [coder decodeObjectOfClass:[NSLocale class] forKey:@"NS.locale"];
  self.timeZone = [coder decodeObjectOfClass:[NSTimeZone class] forKey:@"NS.timeZone"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_dateStyle forKey:@"NS.dateStyle"];
  [coder encodeInteger:_timeStyle forKey:@"NS.timeStyle"];
  if (_template) [coder encodeObject:_template forKey:@"NS.dateTemplate"];
  [coder encodeObject:self.locale forKey:@"NS.locale"];
  [coder encodeObject:self.timeZone forKey:@"NS.timeZone"];
}
- (id)copyWithZone:(NSZone *)zone {
  NSDateIntervalFormatter *f = [[[self class] alloc] init];
  f->_dates = [_dates copy], f->_template = _template, f->_dateStyle = _dateStyle, f->_timeStyle = _timeStyle;
  return f;
}
- (NSLocale *)locale { return _dates.locale; }
- (void)setLocale:(NSLocale *)locale { _dates.locale = locale; }
- (NSCalendar *)calendar { return _dates.calendar; }
- (void)setCalendar:(NSCalendar *)calendar { _dates.calendar = calendar; }
- (NSTimeZone *)timeZone { return _dates.timeZone; }
- (void)setTimeZone:(NSTimeZone *)zone { _dates.timeZone = zone; }
- (NSDateIntervalFormatterStyle)dateStyle { return _dateStyle; }
- (void)setDateStyle:(NSDateIntervalFormatterStyle)style { _dateStyle = style, _template = nil; }
- (NSDateIntervalFormatterStyle)timeStyle { return _timeStyle; }
- (void)setTimeStyle:(NSDateIntervalFormatterStyle)style { _timeStyle = style, _template = nil; }
- (NSString *)dateTemplate {
  if (_template) return _template;
  int loc = APXLocaleIndex(self.locale);
  const char *letters = " SMLF";
  NSMutableString *s = [NSMutableString string];
  if (_dateStyle) [s appendString:[NSString stringWithUTF8String:APXLocF(loc, "d.%c", letters[_dateStyle])]];
  if (_timeStyle) [s appendString:[NSString stringWithUTF8String:APXLocF(loc, "t.%c", letters[_timeStyle])]];
  NSMutableString *skeleton = [NSMutableString string];
  BOOL quoted = NO;
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '\'') quoted = !quoted;
    if (!quoted && ((c | 32) >= 'a' && (c | 32) <= 'z') && c != 'a') [skeleton appendFormat:@"%C", c];
  }
  return skeleton;
}
- (void)setDateTemplate:(NSString *)t { _template = [t copy]; }

- (NSString *)apx_from:(NSTimeInterval)from to:(NSTimeInterval)to template:(NSString *)template {
  NSLocale *locale = self.locale;
  int loc = APXLocaleIndex(locale);
  Fields want = fields_of(template.UTF8String, APXPreferredHour(locale));
  BOOL date = has(&want, 0, TIME_FROM), time = has(&want, TIME_FROM, sizeof kFields - 1);
  BOOL clock12 = want.n[F('h')] || want.n[F('K')];
  APXFields a = APXFieldsAt(from, self.timeZone), b = APXFieldsAt(to, self.timeZone);
  char differs = a.year != b.year                   ? 'y'
                 : a.month != b.month               ? 'M'
                 : a.day != b.day                   ? 'd'
                 : (a.hour < 12) != (b.hour < 12) ? 'a'
                 : a.hour != b.hour                 ? 'h'
                 : a.minute != b.minute             ? 'm'
                 : a.second != b.second             ? 's'
                                                    : 0;
  BOOL sameDay = !differs || strchr("ahms", differs);
  if (!sameDay) {
    // The field that differs is shown, asked for or not, when anything smaller is.
    NSString *more = !date                                                                  ? @"yMd"
                     : differs == 'y' && !want.n[F('y')]                                    ? @"y"
                     : differs != 'd' && !want.n[F('M')] && (time || want.n[F('d')])        ? @"M"
                     : time && !want.n[F('d')]                                              ? @"d"
                                                                                            : nil;
    if (more) return [self apx_from:from to:to template:[more stringByAppendingString:template]];
  }
  char smallest = want.n[F('s')] ? 's' : want.n[F('m')] ? 'm' : time ? 'h' : want.n[F('d')] || want.n[F('E')] ? 'd'
                  : want.n[F('M')] || want.n[F('Q')] ? 'M' : 'y';
  static const char order[] = "yMdahms";
  if (!differs || strchr(order, differs) > strchr(order, smallest))
    return [_dates apx_string:from pattern:APXPatternForTemplate(template, locale)];

  Fields part = want;
  if (date && time && sameDay) memset(part.n, 0, TIME_FROM);
  char key = differs == 'h' && !clock12 ? 'H' : differs == 'a' && !clock12 ? 'H' : differs;
  NSString *pattern = date && time && !sameDay ? nil : interval_pattern(loc, &part, key), *text;
  NSMutableString *dates = [NSMutableString string], *times = [NSMutableString string];
  for (NSUInteger i = 0; i < template.length; i++) {
    unichar c = [template characterAtIndex:i];
    [c < 128 && strchr("GyYuUrQqMLwWEcedgDF", c) ? dates : times appendFormat:@"%C", c];
  }
  if (pattern) {
    // The end begins where a field comes for the second time.
    uint64_t seen = 0;
    NSUInteger n = pattern.length, split = n;
    BOOL quoted = NO;
    for (NSUInteger i = 0; i < n && split == n; i++) {
      unichar c = [pattern characterAtIndex:i];
      if (c == '\'') quoted = !quoted;
      if (quoted || !((c | 32) >= 'a' && (c | 32) <= 'z')) continue;
      if (i && [pattern characterAtIndex:i - 1] == c) continue;
      if (seen >> (c - 'A') & 1) split = i;
      seen |= 1ull << (c - 'A');
    }
    text = [[_dates apx_string:from pattern:[pattern substringToIndex:split]]
        stringByAppendingString:[_dates apx_string:to pattern:[pattern substringFromIndex:split]]];
  } else {
    NSString *full = APXPatternForTemplate(date && time && sameDay ? times : template, locale);
    text = APXPattern(APXLoc(loc, "i.fb"), [_dates apx_string:from pattern:full], [_dates apx_string:to pattern:full]);
  }
  if (!(date && time && sameDay)) return text;
  NSString *glue = [[NSString stringWithUTF8String:APXLoc(loc, "h.M")] stringByReplacingOccurrencesOfString:@"'"
                                                                                                 withString:@""];
  return APXPattern(glue.UTF8String, text, [_dates apx_string:from pattern:APXPatternForTemplate(dates, locale)]);
}
- (NSString *)stringFromDate:(NSDate *)from toDate:(NSDate *)to {
  if (!from || !to) return nil;
  NSString *template = self.dateTemplate;
  if (!template.length) return @"";
  return [self apx_from:from.timeIntervalSinceReferenceDate to:to.timeIntervalSinceReferenceDate template:template];
}
- (NSString *)stringFromDateInterval:(NSDateInterval *)interval {
  return [self stringFromDate:interval.startDate toDate:interval.endDate];
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSDateInterval class]] ? [self stringFromDateInterval:object] : nil;
}
@end
