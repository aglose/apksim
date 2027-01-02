// What a text says of links, telephone numbers, dates, addresses, flights and parcels. It is conservative, as documented ("discards potential matches in
// case of uncertainty"): a date has a month's name, four digits of a year or a word such as "tomorrow", an address has a street and a town, a flight is
// called one, and a parcel's number has the right check digit. UNDOCUMENTED: which words and forms these are.
// Every pattern has bounds on what it repeats, so that a long text costs no more than its length.
#import "Net_Private.h"
#include <ctype.h>

typedef NSRegularExpression Re;
static Re *re(NSString *pattern, BOOL caseless) {
  static NSCache *made;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ made = [[NSCache alloc] init]; });
  NSString *key = [caseless ? @"i" : @"c" stringByAppendingString:pattern];
  Re *r = [made objectForKey:key];
  if (!r && (r = [NSRegularExpression regularExpressionWithPattern:pattern options:caseless ? NSRegularExpressionCaseInsensitive : 0 error:NULL])) [made setObject:r forKey:key];
  return r;
}
static NSString *part(NSString *s, NSTextCheckingResult *m, NSUInteger group) {
  NSRange r = group < m.numberOfRanges ? [m rangeAtIndex:group] : NSMakeRange(NSNotFound, 0);
  return r.location == NSNotFound || !r.length ? nil : [s substringWithRange:r];
}

// ---- Links and telephone numbers ----
static NSString *const linkPattern =
    @"(?<![\\w@.])(?:"
    @"(?:https?|ftp|file)://[^\\s<>\"“”]+"
    @"|mailto:[^\\s<>\"]+"
    @"|(?:tel|sms):[+\\d().-]+"
    @"|[A-Z0-9._%+-]{1,64}@[A-Z0-9-]+(?:\\.[A-Z0-9-]+)*\\.[A-Z]{2,}"
    @"|(?:[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?\\.)+(?:com|org|net|edu|gov|int|mil|info|biz|io|co|ai|app|dev|me|tv|cc|xyz|eu|uk|us|ca|au|de|at|ch|fr|it|es|"
    @"pt|nl|be|dk|se|no|fi|pl|cz|ru|jp|cn|in|br|mx|kr|nz|ie|il|za)(?![\\w@-])(?::\\d+)?(?:/[^\\s<>\"“”]*)?"
    @")";
static NSString *const phonePattern = @"(?<![\\w.,/-])(?:\\+|\\()?\\d[\\d ().\\x{a0}-]{5,20}\\d(?![\\w/]|[.,-]\\d)";

static NSTextCheckingResult *phone_in(NSRange range, NSString *string) {
  NSString *s = [string substringWithRange:range];
  int digits = 0;
  for (NSUInteger i = 0; i < s.length; i++) digits += isdigit([s characterAtIndex:i] & 0x7f) != 0;
  BOOL date = [s rangeOfString:@"^\\d{4}-\\d{2}-\\d{2}|^\\d{1,2}\\.\\d{1,2}\\.\\d{2,4}$" options:NSRegularExpressionSearch].length > 0;
  if (digits < 7 || digits > 15 || date) return nil;
  return [NSTextCheckingResult phoneNumberCheckingResultWithRange:range phoneNumber:s];
}
static NSTextCheckingResult *link_in(NSRange range, NSString *string) {
  NSString *s = [string substringWithRange:range];
  // What closes the sentence is not the link's, nor a bracket that it does not open.
  while (s.length > 1) {
    unichar last = [s characterAtIndex:s.length - 1];
    BOOL drop = last < 128 ? strchr(".,;:!?'*", last) != NULL : last == 0x2019 || last == 0x2026;
    if (last == ')') drop = [s componentsSeparatedByString:@"("].count < [s componentsSeparatedByString:@")"].count;
    if (last == ']') drop = [s componentsSeparatedByString:@"["].count < [s componentsSeparatedByString:@"]"].count;
    if (!drop) break;
    s = [s substringToIndex:s.length - 1];
  }
  NSString *address = s;
  if ([s rangeOfString:@"^[a-z]+:" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].length &&
      ![s rangeOfString:@"^[a-z.]+:\\d" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].length) {}
  else if ([s hasPrefix:@"tel:"] || [s hasPrefix:@"sms:"]) {}
  else if ([s rangeOfString:@"@"].length && ![s containsString:@"/"]) address = [@"mailto:" stringByAppendingString:s];
  else address = [@"http://" stringByAppendingString:s];
  NSURL *url = [NSURL URLWithString:address];
  return url ? [NSTextCheckingResult linkCheckingResultWithRange:NSMakeRange(range.location, s.length) URL:url] : nil;
}

// ---- Dates ----
// A day or a time of day that the text names; the two are joined when they stand side by side.
typedef struct {
  NSRange range;
  bool isTime;
  int year, month, day;     // year 0: the one in which the day is nearest to today
  int second, until;        // of the day; until: the end of a span, -1: there is none
  bool sure;                // a time that can stand alone
  int zone;                 // seconds from GMT; NO_ZONE
} Moment;
enum { NO_ZONE = 1 << 30 };

static NSDictionary<NSString *, NSNumber *> *month_names(void) {
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSArray *lists = @[  // English, German, French, Spanish, Italian, Portuguese, Dutch; then the short forms
      @"january february march april may june july august september october november december", @"januar februar märz april mai juni juli august september oktober november dezember",
      @"janvier février mars avril mai juin juillet août septembre octobre novembre décembre", @"enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre",
      @"gennaio febbraio marzo aprile maggio giugno luglio agosto settembre ottobre novembre dicembre", @"janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro",
      @"januari februari maart april mei juni juli augustus september oktober november december", @"jan feb mar apr may jun jul aug sep oct nov dec", @"jan feb mär apr mai jun jul aug sept okt nov dez",
    ];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *list in lists) {
      NSArray *names = [list componentsSeparatedByString:@" "];
      for (NSUInteger i = 0; i < names.count; i++) d[names[i]] = @(i + 1);
    }
    all = d;
  });
  return all;
}
static NSString *month_pattern(void) {
  static NSString *p;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSArray *longest = [month_names().allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [@(b.length) compare:@(a.length)]; }];
    p = [NSString stringWithFormat:@"(?:%@)", [longest componentsJoinedByString:@"|"]];
  });
  return p;
}
static bool is_leap(int y) { return (y % 4 == 0 && y % 100) || y % 400 == 0; }
static bool is_day(int y, int m, int d) {
  static const int days[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
  return m >= 1 && m <= 12 && d >= 1 && d <= days[m - 1] + (m == 2 && (!y || is_leap(y))) && (!y || (y >= 1000 && y <= 9999));
}
static int full_year(NSString *s) { int y = s.intValue; return s.length == 2 ? y + (y < 70 ? 2000 : 1900) : y; }
static bool is_capital(NSString *s) { return [NSCharacterSet.uppercaseLetterCharacterSet characterIsMember:[s characterAtIndex:0]]; }
static NSCalendar *western(NSTimeZone *zone) {
  NSCalendar *c = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
  if (zone) c.timeZone = zone;
  return c;
}
// Whether 3/4/2025 is the third of April here: where the language of the device writes the day first.
static BOOL day_first(void) {
  NSString *f = [NSDateFormatter dateFormatFromTemplate:@"dMyyyy" options:0 locale:NSLocale.currentLocale];
  return [f rangeOfString:@"d"].location < [f rangeOfString:@"M"].location;
}

static void days_in(NSString *s, NSRange range, NSMutableArray<NSValue *> *all) {
  NSString *weekday = @"(?:(?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:mon|tue|wed|thu|fri|sat|sun)\\.?|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|lundi|mardi|mercredi|jeudi|"
                      @"vendredi|samedi|dimanche|lunes|martes|miércoles|jueves|viernes|sábado|domingo)";
  NSString *before = [NSString stringWithFormat:@"(?<![\\w./:-])(?:%@,? {1,2}(?:(?:den|le|el) )?)?", weekday], *after = @"(?![\\w/:-]|[.,]\\d)";
  void (^add)(NSTextCheckingResult *, int, int, int) = ^(NSTextCheckingResult *m, int y, int mo, int d) {
    if (!is_day(y, mo, d)) return;
    Moment one = {.range = m.range, .year = y, .month = mo, .day = d, .until = -1, .zone = NO_ZONE};
    [all addObject:[NSValue valueWithBytes:&one objCType:@encode(Moment)]];
  };
  void (^each)(NSString *, void (^)(NSTextCheckingResult *)) = ^(NSString *pattern, void (^does)(NSTextCheckingResult *)) {
    [re(pattern, YES) enumerateMatchesInString:s options:NSMatchingWithTransparentBounds range:range usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) { if (m) does(m); }];
  };
  // March 5th, 2025
  each([NSString stringWithFormat:@"%@(%@)\\.? {1,2}(\\d{1,2})(?:st|nd|rd|th)?(?:,? {1,2}(\\d{4}))?(?![\\w/:]|[.,-]\\d)", before, month_pattern()], ^(NSTextCheckingResult *m) {
    NSString *name = part(s, m, 1);
    if (is_capital(name)) add(m, part(s, m, 3).intValue, month_names()[name.lowercaseString].intValue, part(s, m, 2).intValue);
  });
  // 5 March 2025, 5. März 2025, 5 de marzo de 2025. The short names, and May, are words too: only with a capital or a year.
  each([NSString stringWithFormat:@"%@(\\d{1,2})(?:st|nd|rd|th|er|\\.)?(?: {1,2}(?:of|de))? {0,2}(?<![\\d])(%@)\\.?(?:(?:,| de)? {1,2}(\\d{4}))?(?![\\w/:]|[.,-]\\d)", before, month_pattern()], ^(NSTextCheckingResult *m) {
    NSString *name = part(s, m, 2), *year = part(s, m, 3);
    if (!year && !is_capital(name) && (name.length < 4 || [@[ @"march", @"mars" ] containsObject:name])) return;
    add(m, year.intValue, month_names()[name.lowercaseString].intValue, part(s, m, 1).intValue);
  });
  // 2025-03-05, perhaps with a T and a time
  each(@"(?<![\\w./:-])(\\d{4})-(\\d{2})-(\\d{2})(?![\\w/:-]|[.,]\\d)|(?<![\\w./:-])(\\d{4})-(\\d{2})-(\\d{2})(?=T\\d{2}:)", ^(NSTextCheckingResult *m) {
    int g = part(s, m, 1) ? 1 : 4;
    add(m, part(s, m, g).intValue, part(s, m, g + 1).intValue, part(s, m, g + 2).intValue);
  });
  // 5.3.2025; 3/5/2025 and 3/5/25 in the order of the device's region
  each([NSString stringWithFormat:@"%@(\\d{1,2})\\. ?(\\d{1,2})\\. ?(\\d{4})%@", before, after], ^(NSTextCheckingResult *m) { add(m, part(s, m, 3).intValue, part(s, m, 2).intValue, part(s, m, 1).intValue); });
  BOOL first = day_first();
  each([NSString stringWithFormat:@"%@(\\d{1,2})([/-])(\\d{1,2})\\2(\\d{4}|(?<=/)\\d{2})%@", before, after], ^(NSTextCheckingResult *m) {
    int a = part(s, m, 1).intValue, b = part(s, m, 3).intValue, y = full_year(part(s, m, 4));
    BOOL swap = first ? b > 12 : a <= 12;  // what can be only one of the two is that
    add(m, y, swap ? a : b, swap ? b : a);
  });
  // Words that count from today
  NSCalendar *c = western(nil);
  NSDateComponents *(^from_now)(NSInteger) = ^(NSInteger days) {
    return [c components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[c dateByAddingUnit:NSCalendarUnitDay value:days toDate:NSDate.date options:0]];
  };
  each(@"(?<![\\w-])(?:(the day after tomorrow|übermorgen)|(tomorrow|demain|mañana(?! por))|(today|tonight|heute|aujourd['’]hui)|(yesterday|gestern))(?![\\w-])", ^(NSTextCheckingResult *m) {
    NSDateComponents *d = from_now(part(s, m, 1) ? 2 : part(s, m, 2) ? 1 : part(s, m, 3) ? 0 : -1);
    add(m, (int)d.year, (int)d.month, (int)d.day);
  });
  // next Friday; a day of the week alone is one only beside a time (joined).
  each(@"(?<![\\w-])(next |this |on )?(mon|tues|wednes|thurs|fri|satur|sun)day(?![\\w-])", ^(NSTextCheckingResult *m) {
    NSString *names = @"sunmontueswednesthursfrisatur", *how = part(s, m, 1).lowercaseString;
    NSUInteger at[] = {0, 3, 6, 10, 16, 21, 24}, found = [names rangeOfString:part(s, m, 2).lowercaseString].location;
    int wanted = 0, now = (int)[c component:NSCalendarUnitWeekday fromDate:NSDate.date] - 1;
    for (int i = 0; i < 7; i++) if (at[i] == found) wanted = i;
    NSDateComponents *d = from_now((wanted - now + 7) % 7 ?: ([how hasPrefix:@"this"] ? 0 : 7));
    Moment one = {.range = m.range, .year = (int)d.year, .month = (int)d.month, .day = (int)d.day, .until = -1, .zone = NO_ZONE, .sure = [how hasPrefix:@"next"] || [how hasPrefix:@"this"]};
    if (one.sure) [all addObject:[NSValue valueWithBytes:&one objCType:@encode(Moment)]];
    else one.second = -1, [all addObject:[NSValue valueWithBytes:&one objCType:@encode(Moment)]];
  });
}

// "3", "3:30", "3:30:10"; half: "a" or "p", or nil. -1: there is no such time.
static int seconds_of(NSString *text, NSString *half) {
  NSArray<NSString *> *n = [text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@":.hH"]];
  int h = n[0].intValue, m = n.count > 1 ? n[1].intValue : 0, s = n.count > 2 ? n[2].intValue : 0;
  if (h > (half ? 12 : 23) || (half && !h) || m > 59 || s > 59) return -1;
  if (half) h = h % 12 + ([half.lowercaseString hasPrefix:@"p"] ? 12 : 0);
  return h * 3600 + m * 60 + s;
}
static int zone_of(NSString *z) {
  if (!z) return NO_ZONE;
  static NSDictionary *known;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    known = @{@"UTC" : @0, @"GMT" : @0, @"Z" : @0, @"EST" : @-5, @"EDT" : @-4, @"CST" : @-6, @"CDT" : @-5, @"MST" : @-7, @"MDT" : @-6, @"PST" : @-8, @"PDT" : @-7,
              @"CET" : @1, @"CEST" : @2, @"BST" : @1};
  });
  NSNumber *n = known[z];
  if (n) return n.intValue * 3600;
  int sign = [z hasPrefix:@"-"] ? -1 : 1, v = [[z substringFromIndex:1] stringByReplacingOccurrencesOfString:@":" withString:@""].intValue;
  return v / 100 > 14 || v % 100 > 59 ? NO_ZONE : sign * (v / 100 * 3600 + v % 100 * 60);
}
static void times_in(NSString *s, NSRange range, NSMutableArray<NSValue *> *all) {
  NSString *zone = @"(?: ?(?-i:(UTC|GMT|EST|EDT|CST|CDT|MST|MDT|PST|PDT|CET|CEST|BST|Z)\\b|([+-]\\d{2}:?\\d{2})(?!\\d)))?", *clock = @"\\d{1,2}(?:[:.h]\\d{2}(?::\\d{2})?)?", *half = @"([ap])(?:m|\\.m\\.)";
  NSString *pattern = [NSString stringWithFormat:@"(?:(?<![\\w.,:/$€£-])|(?<=\\dT))((?:at|from|um|von|ab|à|alle|a las) )?(?:(noon|midnight)|(%@)(?: ?%@)?(?: ?(?:-|–|to|until|till|bis|à) ?(%@)(?: ?%@)?)?( Uhr)?)%@(?![\\w/%%°]|[:.,]\\d)",
                                                 clock, half, clock, half, zone];
  [re(pattern, YES) enumerateMatchesInString:s options:NSMatchingWithTransparentBounds range:range usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
    if (!m) return;
    Moment one = {.range = m.range, .isTime = true, .until = -1, .zone = zone_of(part(s, m, 8) ?: part(s, m, 9))};
    NSString *word = part(s, m, 2), *begin = part(s, m, 3), *a = part(s, m, 4), *end = part(s, m, 5), *b = part(s, m, 6);
    BOOL oclock = part(s, m, 7) != nil, named = part(s, m, 1) != nil;
    if (word) one.second = [word.lowercaseString isEqual:@"noon"] ? 43200 : 0, one.sure = true;
    else {
      BOOL minutes = [begin rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@":hH"]].length > 0;
      if ([begin containsString:@"."] && !a && !oclock) return;
      if (!a && !b && !minutes && !oclock) return;  // a number
      if (end && !a && !b && ![end containsString:@":"] && !oclock) return;
      one.second = seconds_of(begin, a ?: b);
      if (end) one.until = seconds_of(end, b ?: a);
      if (end && !a && b && one.second > one.until) one.second = seconds_of(begin, [b.lowercaseString hasPrefix:@"p"] ? @"a" : @"p");  // 11-1pm begins in the morning
      if (one.second < 0 || (end && one.until < 0)) return;
      one.sure = a || b || oclock || (named && minutes);
    }
    [all addObject:[NSValue valueWithBytes:&one objCType:@encode(Moment)]];
  }];
}

static NSArray<NSTextCheckingResult *> *dates_in(NSString *s, NSRange range) {
  NSMutableArray<NSValue *> *values = [NSMutableArray array];
  days_in(s, range, values);
  times_in(s, range, values);
  Moment *all = calloc(values.count + 1, sizeof *all);
  if (!all) return @[];
  [values sortUsingComparator:^NSComparisonResult(NSValue *x, NSValue *y) {
    Moment a, b;
    [x getValue:&a], [y getValue:&b];
    if (a.range.location != b.range.location) return a.range.location < b.range.location ? NSOrderedAscending : NSOrderedDescending;
    return a.range.length > b.range.length ? NSOrderedAscending : a.range.length < b.range.length ? NSOrderedDescending : NSOrderedSame;
  }];
  size_t n = 0;
  for (NSValue *v in values) {
    Moment m;
    [v getValue:&m];
    if (n && m.range.location < NSMaxRange(all[n - 1].range)) {  // of two that share characters the longer one, a day before a time
      if (all[n - 1].isTime == m.isTime ? m.range.length > all[n - 1].range.length : all[n - 1].isTime) all[n - 1] = m;
      continue;
    }
    all[n++] = m;
  }
  NSMutableArray *out = [NSMutableArray array];
  Re *to_time = re(@"\\A(?:T|,? {0,2}(?:at |um |à |a las |alle |om |from |von |@ ?|[-–] ?)?)\\z", YES), *to_day = re(@"\\A(?:,? {1,2}(?:on |am |le |el )?)\\z", YES);
  for (size_t i = 0; i < n; i++) {
    Moment m = all[i];
    bool joined = false;
    if (i + 1 < n && all[i + 1].isTime != m.isTime) {
      NSRange gap = NSMakeRange(NSMaxRange(m.range), all[i + 1].range.location - NSMaxRange(m.range));
      if (gap.length < 12 && [(m.isTime ? to_day : to_time) firstMatchInString:[s substringWithRange:gap] options:0 range:NSMakeRange(0, gap.length)]) {
        Moment day = m.isTime ? all[i + 1] : m, time = m.isTime ? m : all[i + 1];
        NSUInteger end = NSMaxRange(all[i + 1].range);
        time.year = day.year, time.month = day.month, time.day = day.day, time.sure = true;
        time.range = NSMakeRange(m.range.location, end - m.range.location);
        m = time, joined = true, i++;
      }
    }
    if (!joined && !m.isTime && m.second < 0) continue;  // a day of the week alone
    if (!joined && m.isTime && !m.sure) continue;
    NSTimeZone *zone = m.zone == NO_ZONE ? nil : [NSTimeZone timeZoneForSecondsFromGMT:m.zone];
    NSCalendar *c = western(zone);
    NSDateComponents *d = [[NSDateComponents alloc] init];
    if (m.month) d.year = m.year, d.month = m.month, d.day = m.day;
    else d = [c components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:NSDate.date];  // a time alone is today's
    // UNDOCUMENTED: a day without a time is its noon, which is the same day in most of the world's time zones.
    int second = m.isTime ? m.second : 43200;
    d.hour = second / 3600, d.minute = second / 60 % 60, d.second = second % 60;
    if (m.month && !m.year) {
      NSInteger now = [c component:NSCalendarUnitYear fromDate:NSDate.date];
      NSDate *nearest = nil;
      for (NSInteger y = now - 1; y <= now + 1; y++) {
        if (!is_day((int)y, m.month, m.day)) continue;
        d.year = y;
        NSDate *one = [c dateFromComponents:d];
        if (!nearest || fabs(one.timeIntervalSinceNow) < fabs(nearest.timeIntervalSinceNow)) nearest = one;
      }
      if (!nearest) continue;
      d.year = [c component:NSCalendarUnitYear fromDate:nearest];
    }
    NSDate *date = [c dateFromComponents:d];
    if (!date) continue;
    int lasts = m.until < 0 ? 0 : m.until - m.second;
    if (lasts < 0) lasts += 86400;  // past midnight
    [out addObject:[NSTextCheckingResult dateCheckingResultWithRange:m.range date:date timeZone:zone duration:lasts]];
  }
  free(all);
  return out;
}

// ---- Addresses ----
static NSString *trimmed(NSString *s) { return [s stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ,\n\r\t"]]; }
static NSArray<NSTextCheckingResult *> *addresses_in(NSString *s, NSRange range) {
  // Each pattern has the groups street, city, state, ZIP and country, in the order that it says.
  typedef struct { NSString *pattern; int street, city, state, zip, country; } Form;
  static Form forms[6];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSString *word = @"[\\p{Lu}][\\p{L}'’.-]{0,30}", *gap = @"(?:, ?|,? ?\\n| )", *town = [NSString stringWithFormat:@"((?:%@)(?: (?:%@|[a-z]{1,4})){0,3})", word, word];
    NSString *way = @"(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Drive|Dr|Lane|Ln|Court|Ct|Place|Pl|Square|Sq|Terrace|Ter|Highway|Hwy|Parkway|Pkwy|Way|Circle|Cir|Loop|Trail|Close|Crescent|Gardens|Row|"
                    @"Mews|Alley|Plaza|Broadway)\\b\\.?";
    NSString *english = [NSString stringWithFormat:@"(\\d{1,6}[A-Za-z]?(?: (?:%@|\\d{1,3}(?:st|nd|rd|th))){0,4} %@(?: (?:N|S|E|W|NE|NW|SE|SW)\\b\\.?)?(?:,? (?:Apt|Apartment|Suite|Ste|Unit|Floor|Fl|#)\\.? ?[\\w-]{1,6})?|P\\.? ?O\\.? Box \\d{1,6})", word, way];
    NSString *states = @"(A[KLRZ]|C[AOT]|D[CE]|FL|GA|HI|I[ADLN]|K[SY]|LA|M[ADEINOST]|N[CDEHJMVY]|O[HKR]|P[AR]|RI|S[CD]|T[NX]|UT|V[AT]|W[AIVY]|Alabama|Alaska|Arizona|Arkansas|California|Colorado|Connecticut|"
                       @"Delaware|Florida|Georgia|Hawaii|Idaho|Illinois|Indiana|Iowa|Kansas|Kentucky|Louisiana|Maine|Maryland|Massachusetts|Michigan|Minnesota|Mississippi|Missouri|Montana|Nebraska|Nevada|"
                       @"New Hampshire|New Jersey|New Mexico|New York|North Carolina|North Dakota|Ohio|Oklahoma|Oregon|Pennsylvania|Rhode Island|South Carolina|South Dakota|Tennessee|Texas|Utah|Vermont|"
                       @"Virginia|Washington|West Virginia|Wisconsin|Wyoming)";
    NSString *(^land)(NSString *) = ^(NSString *names) { return [NSString stringWithFormat:@"(?:%@(%@)\\b\\.?)?", gap, names]; };
    NSString *begin = @"(?<![\\w-])", *(^f)(NSString *, ...) = ^(NSString *format, ...) {
      va_list list;
      va_start(list, format);
      NSString *one = [[NSString alloc] initWithFormat:format arguments:list];
      va_end(list);
      return one;
    };
    // 1 Main St, Springfield, IL 62701
    forms[0] = (Form){f(@"%@%@%@%@,? %@(?:,? (\\d{5}(?:-\\d{4})?))?(?![\\w-])%@", begin, english, gap, town, states, land(@"United States of America|United States|U\\.S\\.A|USA")), 1, 2, 3, 4, 5};
    // 10 Downing Street, London SW1A 2AA; 100 Queen St, Toronto, ON M5H 2N2
    forms[1] = (Form){f(@"%@%@%@%@,?(?: ?\\n| )([A-Z]{1,2}\\d[A-Z\\d]? ?\\d[A-Z]{2})(?!\\w)%@", begin, english, gap, town, land(@"United Kingdom|England|Scotland|Wales|UK")), 1, 2, 0, 3, 4};
    forms[2] = (Form){f(@"%@%@%@%@,? (AB|BC|MB|NB|NL|NS|NT|NU|ON|PE|QC|SK|YT),? ([A-Z]\\d[A-Z] ?\\d[A-Z]\\d)(?!\\w)%@", begin, english, gap, town, land(@"Canada")), 1, 2, 3, 4, 5};
    // Hauptstraße 5, 10115 Berlin; Damrak 1, 1012 LG Amsterdam
    forms[3] = (Form){f(@"(?<![\\p{L}\\d-])((?:%@[ -]){0,3}[\\p{Lu}][\\p{L}-]{0,40}(?:straße|strasse|str\\.|weg|platz|allee|gasse|ring|damm|ufer|straat|laan|plein|gracht|kade|markt)(?: [IVX]{1,4})? \\d{1,4} ?[a-zA-Z]?\\b|"
                        @"(?:%@ ){0,2}(?:Straße|Strasse|Str\\.|Weg|Platz|Allee|Damm) \\d{1,4}[a-zA-Z]?\\b)%@(?:(?:D|A|CH|NL|B)-)?(\\d{5}|\\d{4}(?: ?[A-Z]{2}\\b)?) %@%@",
                        word, word, gap, town, land(@"Deutschland|Germany|Österreich|Austria|Schweiz|Switzerland|Nederland|Netherlands|Belgi(?:ë|um)")), 1, 3, 0, 2, 4};
    // 10 rue de Rivoli, 75001 Paris
    forms[4] = (Form){f(@"%@(\\d{1,4}(?: ?(?:bis|ter))?,? (?i:rue|avenue|av\\.|boulevard|bd\\.?|place|quai|chemin|impasse|allée|cours|route) (?:[\\p{L}'’.-]{1,30} ){0,5}[\\p{L}'’.-]{1,30})%@(?:F-)?(\\d{5}|\\d{4}) %@%@",
                        begin, gap, town, land(@"France|Belgique|Suisse")), 1, 3, 0, 2, 4};
    // Calle Mayor 5, 28013 Madrid; Via Roma, 12, 00184 Roma RM
    forms[5] = (Form){f(@"%@((?:Calle|C/|Avenida|Avda\\.|Plaza|Paseo|Via|Viale|Piazza|Corso|Largo|Rua|Praça) ?(?:[\\p{L}'’.-]{1,30} ){0,5}[\\p{L}'’.-]{1,30},? \\d{1,4}[a-zA-Z]?\\b)%@(\\d{5}|\\d{4}-\\d{3}) %@(?: \\(?([A-Z]{2})\\)?)?(?!\\w)%@",
                        begin, gap, town, land(@"España|Spain|Italia|Italy|Portugal")), 1, 3, 4, 2, 5};
  });
  NSMutableArray *out = [NSMutableArray array];
  for (int i = 0; i < 6; i++) {
    Form form = forms[i];
    [re(form.pattern, NO) enumerateMatchesInString:s options:NSMatchingWithTransparentBounds range:range usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
      if (!m) return;
      NSMutableDictionary *d = [NSMutableDictionary dictionary];
      void (^put)(NSString *, int) = ^(NSString *key, int group) {
        NSString *v = group ? trimmed(part(s, m, (NSUInteger)group)) : nil;
        if (v.length) d[key] = v;
      };
      put(NSTextCheckingStreetKey, form.street), put(NSTextCheckingCityKey, form.city), put(NSTextCheckingStateKey, form.state), put(NSTextCheckingZIPKey, form.zip), put(NSTextCheckingCountryKey, form.country);
      [out addObject:[NSTextCheckingResult addressCheckingResultWithRange:m.range components:d]];
    }];
  }
  return out;
}

// ---- Flights ----
static NSArray<NSTextCheckingResult *> *flights_in(NSString *s, NSRange range) {
  static NSDictionary<NSString *, NSString *> *lines;  // by the two characters of IATA
  static NSString *pattern;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    lines = @{@"AA" : @"American Airlines", @"UA" : @"United Airlines", @"DL" : @"Delta Air Lines", @"WN" : @"Southwest Airlines", @"B6" : @"JetBlue", @"AS" : @"Alaska Airlines", @"NK" : @"Spirit Airlines",
              @"F9" : @"Frontier Airlines", @"AC" : @"Air Canada", @"WS" : @"WestJet", @"AM" : @"Aeroméxico", @"LA" : @"LATAM", @"AV" : @"Avianca", @"LH" : @"Lufthansa", @"BA" : @"British Airways", @"AF" : @"Air France",
              @"KL" : @"KLM", @"LX" : @"Swiss", @"OS" : @"Austrian Airlines", @"SN" : @"Brussels Airlines", @"IB" : @"Iberia", @"VY" : @"Vueling", @"TP" : @"TAP Air Portugal", @"AZ" : @"ITA Airways", @"SK" : @"SAS",
              @"AY" : @"Finnair", @"DY" : @"Norwegian", @"EW" : @"Eurowings", @"FR" : @"Ryanair", @"U2" : @"easyJet", @"W6" : @"Wizz Air", @"LO" : @"LOT", @"TK" : @"Turkish Airlines", @"EK" : @"Emirates",
              @"QR" : @"Qatar Airways", @"EY" : @"Etihad Airways", @"SQ" : @"Singapore Airlines", @"CX" : @"Cathay Pacific", @"NH" : @"All Nippon Airways", @"JL" : @"Japan Airlines", @"KE" : @"Korean Air",
              @"QF" : @"Qantas", @"NZ" : @"Air New Zealand", @"AI" : @"Air India", @"EI" : @"Aer Lingus", @"FI" : @"Icelandair", @"VS" : @"Virgin Atlantic"};
    NSString *codes = [lines.allKeys componentsJoinedByString:@"|"], *names = [[lines.allValues sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [@(b.length) compare:@(a.length)]; }] componentsJoinedByString:@"|"];
    NSString *flight = @"[Ff]light|FLIGHT|[Ff]lug|[Vv]ol|[Vv]uelo|[Vv]olo|[Vv]lucht", *number = @"(\\d{1,4})(?![\\w-]|[.,:/]\\d)";
    pattern = [NSString stringWithFormat:@"(?<![\\w-])(?:(?:(?:%@)(?: [Nn]umber| [Nn]o\\.?)?:? #?)(%@) ?%@|(%@) (?:(?:%@) )?(?:(%@) ?)?%@)", flight, codes, number, names, flight, codes, number];
  });
  NSMutableArray *out = [NSMutableArray array];
  [re(pattern, NO) enumerateMatchesInString:s options:NSMatchingWithTransparentBounds range:range usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
    if (!m) return;
    NSString *code = part(s, m, 1), *name = part(s, m, 3);
    NSRange at = m.range;
    if (code) at = NSUnionRange([m rangeAtIndex:1], [m rangeAtIndex:2]);  // without the word
    [out addObject:[NSTextCheckingResult transitInformationCheckingResultWithRange:at components:@{NSTextCheckingAirlineKey : name ?: lines[code], NSTextCheckingFlightKey : part(s, m, code ? 2 : 5)}]];
  }];
  return out;
}

// ---- Parcels ----
static int value_of(unichar c) { return c <= '9' ? c - '0' : (c - 'A' + 2) % 10; }  // of UPS: A is 2, B is 3 ...
static bool is_parcel(NSString *s, bool named) {
  unichar c[32];
  int n = (int)s.length;
  if (n > 31) return false;
  [s getCharacters:c range:NSMakeRange(0, s.length)];
  int sum = 0;
  if (n == 18 && c[0] == '1' && c[1] == 'Z') {  // UPS: digits by turns once and twice, up to the next ten
    for (int i = 2; i < 17; i++) sum += value_of(c[i]) * (i % 2 ? 2 : 1);
    return (10 - sum % 10) % 10 == c[17] - '0';
  }
  if (n == 13 && c[0] >= 'A' && c[12] >= 'A') {  // the Universal Postal Union's S10
    static const int weight[] = {8, 6, 4, 2, 3, 5, 9, 7};
    for (int i = 0; i < 8; i++) sum += (c[i + 2] - '0') * weight[i];
    int check = 11 - sum % 11;
    return (check == 10 ? 0 : check == 11 ? 5 : check) == c[10] - '0';
  }
  if ((n == 20 || n == 22) && c[0] == '9') {  // USPS: thrice and once by turns from the right
    for (int i = n - 2, k = 3; i >= 0; i--, k = 4 - k) sum += (c[i] - '0') * k;
    return (10 - sum % 10) % 10 == c[n - 1] - '0';
  }
  if (!named) return false;
  if (n == 12) {  // FedEx: 1, 3, 7 from the right, modulo 11, modulo 10
    static const int weight[] = {1, 3, 7};
    for (int i = 10, k = 0; i >= 0; i--, k++) sum += (c[i] - '0') * weight[k % 3];
    return sum % 11 % 10 == c[11] - '0';
  }
  if (n == 10) {  // DHL Express: what is left of a division by seven
    long v = 0;
    for (int i = 0; i < 9; i++) v = v * 10 + (c[i] - '0');
    return v % 7 == c[9] - '0';
  }
  return false;
}

@interface NSDataDetector ()
- (NSArray<NSTextCheckingResult *> *)_apxAllIn:(NSString *)s range:(NSRange)range;
@end
@implementation NSDataDetector {
  NSTextCheckingTypes _types;
}
// The numbers of parcels in a text, for UIKit: Foundation has no type for them. With 12 or 10 digits only beside the name of who carries it.
+ (NSArray<NSValue *> *)_apxParcelsIn:(NSString *)s {
  NSMutableArray *out = [NSMutableArray array];
  Re *form = re(@"(?<![\\w-])(?:1Z(?: ?[0-9A-Z]){16}|[A-Z]{2} ?(?:\\d ?){9}[A-Z]{2}|9\\d(?: ?\\d){18}(?:(?: ?\\d){2})?|\\d{4} ?\\d{4} ?\\d{4}|\\d{2} ?\\d{4} ?\\d{4})(?![\\w-])", NO);
  Re *who = re(@"\\b(?:fedex|dhl|tracking|sendungsnummer)\\b", YES);
  [form enumerateMatchesInString:s options:0 range:NSMakeRange(0, s.length) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
    if (!m) return;
    NSUInteger from = m.range.location > 40 ? m.range.location - 40 : 0;
    NSString *ahead = [s substringWithRange:NSMakeRange(from, m.range.location - from)];  // by itself, as each search copies its string
    BOOL named = [who firstMatchInString:ahead options:0 range:NSMakeRange(0, ahead.length)] != nil;
    if (is_parcel([[s substringWithRange:m.range] stringByReplacingOccurrencesOfString:@" " withString:@""], named)) [out addObject:[NSValue valueWithRange:m.range]];
  }];
  return out;
}

- (instancetype)initWithTypes:(NSTextCheckingTypes)types error:(NSError **)error {
  NSMutableArray *parts = [NSMutableArray array];
  if (types & NSTextCheckingTypeLink) [parts addObject:linkPattern];
  if (types & NSTextCheckingTypePhoneNumber) [parts addObject:phonePattern];
  if (!parts.count) [parts addObject:@"(?!)"];  // the others are not one pattern
  if ((self = [super initWithPattern:[parts componentsJoinedByString:@"|"] options:NSRegularExpressionCaseInsensitive error:error])) _types = types;
  return self;
}
- (instancetype)initWithPattern:(NSString *)p options:(NSRegularExpressionOptions)o error:(NSError **)e { return [self initWithTypes:NSTextCheckingTypeLink error:e]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithTypes:(NSTextCheckingTypes)[c decodeInt64ForKey:@"NSTypes"] error:NULL]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInt64:(int64_t)_types forKey:@"NSTypes"]; }
+ (NSDataDetector *)dataDetectorWithTypes:(NSTextCheckingTypes)types error:(NSError **)error { return [[self alloc] initWithTypes:types error:error]; }
- (NSTextCheckingTypes)checkingTypes { return _types; }

- (NSArray<NSTextCheckingResult *> *)_apxAllIn:(NSString *)s range:(NSRange)range {
  NSMutableArray<NSTextCheckingResult *> *all = [NSMutableArray array];
  // In the order in which they win where two share characters.
  void (^add)(NSArray *) = ^(NSArray<NSTextCheckingResult *> *more) {
    NSMutableIndexSet *taken = [NSMutableIndexSet indexSet];
    for (NSTextCheckingResult *r in all) [taken addIndexesInRange:r.range];
    for (NSTextCheckingResult *r in more)
      if (r.range.length && ![taken intersectsIndexesInRange:r.range]) [all addObject:r], [taken addIndexesInRange:r.range];
  };
  NSArray *(^plain)(NSString *, NSTextCheckingResult *(*)(NSRange, NSString *)) = ^(NSString *pattern, NSTextCheckingResult *(*make)(NSRange, NSString *)) {
    NSMutableArray *some = [NSMutableArray array];
    [re(pattern, YES) enumerateMatchesInString:s options:NSMatchingWithTransparentBounds range:range usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
      NSTextCheckingResult *found = m ? make(m.range, s) : nil;
      if (found) [some addObject:found];
    }];
    return (NSArray *)some;
  };
  if (_types & NSTextCheckingTypeLink) add(plain(linkPattern, link_in));
  if (_types & NSTextCheckingTypeAddress) add(addresses_in(s, range));
  if (_types & NSTextCheckingTypeTransitInformation) add(flights_in(s, range));
  if (_types & NSTextCheckingTypeDate) add(dates_in(s, range));
  if (_types & NSTextCheckingTypePhoneNumber) add(plain(phonePattern, phone_in));
  [all sortUsingComparator:^NSComparisonResult(NSTextCheckingResult *a, NSTextCheckingResult *b) { return [@(a.range.location) compare:@(b.range.location)]; }];
  return all;
}
- (void)enumerateMatchesInString:(NSString *)string options:(NSMatchingOptions)options range:(NSRange)range
                      usingBlock:(void(NS_NOESCAPE ^)(NSTextCheckingResult *, NSMatchingFlags, BOOL *))block {
  if (range.location > string.length || range.length > string.length - range.location)
    APXRaise(NSRangeException, @"*** %@: range {%lu, %lu} beyond the string's %lu characters", APXMethodName(self, _cmd), (unsigned long)range.location, (unsigned long)range.length, (unsigned long)string.length);
  BOOL stop = NO;
  for (NSTextCheckingResult *r in [self _apxAllIn:[string copy] range:range]) {
    if (options & NSMatchingAnchored && r.range.location != range.location) break;
    block(r, 0, &stop);
    if (stop) return;
  }
  if (options & NSMatchingReportCompletion) block(nil, NSMatchingCompleted, &stop);
}
@end
