#import "Format_Private.h"

NSString *const NSCurrentLocaleDidChangeNotification = @"kCFLocaleCurrentLocaleDidChangeNotification";
NSLocaleKey const NSLocaleIdentifier = @"kCFLocaleIdentifierKey", NSLocaleLanguageCode = @"kCFLocaleLanguageCodeKey",
                  NSLocaleCountryCode = @"kCFLocaleCountryCodeKey", NSLocaleScriptCode = @"kCFLocaleScriptCodeKey",
                  NSLocaleVariantCode = @"kCFLocaleVariantCodeKey",
                  NSLocaleExemplarCharacterSet = @"kCFLocaleExemplarCharacterSetKey",
                  NSLocaleCalendar = @"kCFLocaleCalendarKey", NSLocaleCollationIdentifier = @"collation",
                  NSLocaleCollatorIdentifier = @"kCFLocaleCollatorIdentifierKey",
                  NSLocaleUsesMetricSystem = @"kCFLocaleUsesMetricSystemKey",
                  NSLocaleMeasurementSystem = @"kCFLocaleMeasurementSystemKey",
                  NSLocaleDecimalSeparator = @"kCFLocaleDecimalSeparatorKey",
                  NSLocaleGroupingSeparator = @"kCFLocaleGroupingSeparatorKey",
                  NSLocaleCurrencySymbol = @"kCFLocaleCurrencySymbolKey", NSLocaleCurrencyCode = @"currency",
                  NSLocaleQuotationBeginDelimiterKey = @"kCFLocaleQuotationBeginDelimiterKey",
                  NSLocaleQuotationEndDelimiterKey = @"kCFLocaleQuotationEndDelimiterKey",
                  NSLocaleAlternateQuotationBeginDelimiterKey = @"kCFLocaleAlternateQuotationBeginDelimiterKey",
                  NSLocaleAlternateQuotationEndDelimiterKey = @"kCFLocaleAlternateQuotationEndDelimiterKey";

// ---- The data ----
// Above these bits of a locale's index are the digits that its identifier asks for: 1 + an index of digit_systems.
#define DATA(loc) ((loc) & 0xFFFF)
static const struct { const char *name; unichar zero; } digit_systems[] = {  // UTS 35, "Numbering Systems": those with ten digits in the BMP
    {"latn", '0'},      {"arab", 0x660},    {"arabext", 0x6F0}, {"deva", 0x966},  {"beng", 0x9E6},  {"guru", 0xA66},  {"gujr", 0xAE6},
    {"orya", 0xB66},    {"tamldec", 0xBE6}, {"telu", 0xC66},    {"knda", 0xCE6},  {"mlym", 0xD66},  {"thai", 0xE50},  {"laoo", 0xED0},
    {"tibt", 0xF20},    {"mymr", 0x1040},   {"khmr", 0x17E0},   {"mong", 0x1810}, {"limb", 0x1946}, {"fullwide", 0xFF10},
    // Written otherwise: APXLetterNumber.
    {"roman", '0'},     {"romanlow", '0'},  {"armn", '0'},      {"armnlow", '0'}, {"geor", '0'},    {"hebr", '0'},    {"hanidec", '0'}};
enum { FIRST_IN_LETTERS = 20 };
// As CSS Counter Styles describes them, https://www.w3.org/TR/css-counter-styles-3/: letters for 1 to 9, 10 to 90, and so on.
NSString *APXLetterNumber(int loc, long v) {
  int which = (loc >> 16) - 1 - FIRST_IN_LETTERS;
  if (which < 0) return nil;
  const char *name = digit_systems[which + FIRST_IN_LETTERS].name;
  NSMutableString *out = [NSMutableString string];
  if (!strcmp(name, "hanidec")) {
    for (const char *c = [NSString stringWithFormat:@"%ld", v].UTF8String; *c; c++) [out appendFormat:@"%C", *c == '-' ? (unichar)'-' : [@"〇一二三四五六七八九" characterAtIndex:(NSUInteger)(*c - '0')]];
    return out;
  }
  BOOL roman = !strncmp(name, "roman", 5), hebrew = !strcmp(name, "hebr"), georgian = !strcmp(name, "geor");
  if (v < 1 || v > (roman ? 3999 : hebrew ? 10999 : georgian ? 19999 : 9999)) return nil;  // then with digits
  if (roman) {
    static const struct { int v; const char *s; } r[] = {{1000, "M"}, {900, "CM"}, {500, "D"}, {400, "CD"}, {100, "C"}, {90, "XC"}, {50, "L"}, {40, "XL"}, {10, "X"}, {9, "IX"}, {5, "V"}, {4, "IV"}, {1, "I"}};
    for (int i = 0; i < 13; i++) for (; v >= r[i].v; v -= r[i].v) [out appendFormat:@"%s", r[i].s];
    return name[5] ? out.lowercaseString : out;
  }
  NSString *of = hebrew ? @"אבגדהוזחטיכלמנסעפצקרשת" : georgian ? @"აბგდევზჱთიკლმნჲოპჟრსტჳფქღყშჩცძწჭხჴჯჰჵ" : nil;
  if (hebrew) {
    if (v >= 1000) {
      [out appendFormat:@"%C\u05F3", [of characterAtIndex:(NSUInteger)(v / 1000 - 1)]];
      v %= 1000;
    }
    for (; v >= 100; v -= MIN(v / 100, 4) * 100) [out appendFormat:@"%C", [of characterAtIndex:(NSUInteger)(17 + MIN(v / 100, 4))]];
    if (v == 15 || v == 16) return [out stringByAppendingString:v == 15 ? @"טו" : @"טז"];
    if (v >= 10) [out appendFormat:@"%C", [of characterAtIndex:(NSUInteger)(8 + v / 10)]];
    if (v % 10) [out appendFormat:@"%C", [of characterAtIndex:(NSUInteger)(v % 10 - 1)]];
    return out;
  }
  for (int place = 4, unit = 10000; place >= 0; place--, unit /= 10) {
    int n = (int)(v / unit % 10), at = place * 9 + n - 1;
    if (n) [out appendFormat:@"%C", of ? [of characterAtIndex:(NSUInteger)at] : (unichar)((name[4] ? 0x561 : 0x531) + at)];
  }
  return out;
}
static int find_locale(const char *name) {
  for (int i = 1; i < apx_locale_count; i++)
    if (!strcmp(apx_locales[i].name, name)) return i;
  return 0;
}
static const char *own_value(int loc, int key) {
  const ApxLocaleEntry *e = &apx_locales[DATA(loc)];
  uint32_t lo = e->start, hi = e->start + e->count;
  while (lo < hi) {
    uint32_t mid = (lo + hi) / 2;
    if (apx_loc_item_key[mid] < key) lo = mid + 1;
    else hi = mid;
  }
  return lo < e->start + e->count && apx_loc_item_key[lo] == key ? apx_loc_pool + apx_loc_item_value[lo] : NULL;
}
const char *APXLoc(int loc, const char *key) {
  int lo = 0, hi = apx_loc_key_count - 1;
  while (lo <= hi) {
    int mid = (lo + hi) / 2, c = strcmp(apx_loc_pool + apx_loc_keys[mid], key);
    if (!c) {
      for (loc = DATA(loc); loc >= 0; loc = apx_locales[loc].parent) {
        const char *v = own_value(loc, mid);
        if (v) return *v ? v : NULL;  // "": removed from what the parent has
      }
      return NULL;
    }
    if (c < 0) lo = mid + 1;
    else hi = mid - 1;
  }
  return NULL;
}
const char *APXLocF(int loc, const char *format, ...) {
  char key[128];
  va_list args;
  va_start(args, format);
  vsnprintf(key, sizeof key, format, args);
  va_end(args);
  return APXLoc(loc, key);
}
NSString *APXLocString(int loc, const char *key) {
  const char *v = APXLoc(loc, key);
  return v ? [NSString stringWithUTF8String:v] : nil;
}
const char *APXRootData(const char *table, const char *item) { return item ? APXLocF(0, "%s.%s", table, item) : NULL; }

const char *APXLangOfData(int loc) {
  loc = DATA(loc);
  while (apx_locales[loc].parent >= 0) loc = apx_locales[loc].parent;
  return !strncmp(apx_locales[loc].name, "zh", 2) ? "zh"
         : !strcmp(apx_locales[loc].name, "nb")   ? "no"
                                                  : apx_locales[loc].name;
}

const char *APXPluralLang(int loc) { return !strcmp(apx_locales[DATA(loc)].name, "pt_PT") ? "pt-PT" : APXLangOfData(loc); }

const char *const APXPluralNames[6] = {"zero", "one", "two", "few", "many", "other"};
const char *APXPluralForm(const char *forms, int category, int kind, char *buf, size_t size) {
  if (!forms) return NULL;
  char want = kind == 'p' ? 'p' : "012fmo"[category];
  const char *found = NULL, *p = forms;
  if (kind == 'd') found = p;
  while (!found && (p = strchr(p, '|'))) {
    p++;
    if (*p == want) found = p + 1;
    else if (*p == 'o' && kind != 'p' && !strchr(p, '|')) found = p + 1;  // "other" is last and stands for the rest
  }
  if (!found) return NULL;
  size_t n = strcspn(found, "|");
  if (n >= size) n = size - 1;
  memcpy(buf, found, n);
  buf[n] = 0;
  return buf;
}

const char *APXUnitForms(int loc, char width, const char *unit) {
  const char *forms = NULL;
  for (const char *w = strchr("nsl", width); !forms && w && *w; w++) forms = APXLocF(loc, "u.%c.%s", *w, unit);
  return forms;
}
NSString *APXUnitString(int loc, char width, const char *unit, int category, NSString *number) {
  char buf[96];
  const char *pattern = APXPluralForm(APXUnitForms(loc, width, unit), category, 0, buf, sizeof buf);
  return pattern ? APXPattern(pattern, number, nil) : nil;
}

void APXBufPattern(APXBuf *b, const char *p, NSString *a0, NSString *a1) {
  while (*p) {
    if (p[0] == '{' && p[1] && p[2] == '}') {
      APXBufStr(b, p[1] == '0' ? a0 : a1);
      p += 3;
      continue;
    }
    size_t n = strcspn(p + 1, "{") + 1;
    APXBufUTF8(b, p, n);
    p += n;
  }
}
NSString *APXPattern(const char *pattern, NSString *a0, NSString *a1) {
  APXBuf b = {0};
  APXBufPattern(&b, pattern, a0, a1);
  return APXBufString(&b);
}
// "A y B", but "A e Italia"; in Hebrew the "and" is a letter, with a dash before what is not Hebrew. As ICU does it.
static const char *before_item(const char *pattern, NSString *item) {
  unichar c[3] = {0};
  [item getCharacters:c range:NSMakeRange(0, MIN(item.length, 3))];
  if (!strcmp(pattern, "{0} y {1}")) {
    BOOL i = (c[0] | 32) == 'i', hi = (c[0] | 32) == 'h' && (c[1] | 32) == 'i';
    if (i || (hi && (c[2] | 32) != 'a' && (c[2] | 32) != 'e')) return "{0} e {1}";
  }
  BOOL hebrew = (c[0] >= 0x590 && c[0] < 0x600) || (c[0] >= 0xfb1d && c[0] < 0xfb50);
  if (!hebrew && !strcmp(pattern, "{0} ו{1}")) return "{0} ו-{1}";
  return pattern;
}
NSString *APXJoinList(int loc, const char *kind, NSArray<NSString *> *items) {
  NSUInteger n = items.count;
  if (n < 2) return n ? [items[0] copy] : @"";
  const char *last = before_item(APXLocF(loc, n == 2 ? "l.%s.2" : "l.%s.e", kind) ?: "{0}, {1}", items[n - 1]);
  if (n == 2) return APXPattern(last, items[0], items[1]);
  NSString *text = APXPattern(last, items[n - 2], items[n - 1]);
  for (NSUInteger i = n - 2; i-- > 1;) text = APXPattern(APXLocF(loc, "l.%s.m", kind) ?: "{0}, {1}", items[i], text);
  return APXPattern(APXLocF(loc, "l.%s.s", kind) ?: "{0}, {1}", items[0], text);
}
unichar APXZeroDigit(int loc) {
  if (loc >> 16) return digit_systems[(loc >> 16) - 1].zero;
  static _Atomic unichar known[256];
  unichar zero = known[loc & 255];
  if (!zero) known[loc & 255] = zero = [APXLocString(loc, "n.zero") ?: @"0" characterAtIndex:0];
  return zero;
}
NSString *APXLocalDigits(int loc, NSString *text) {
  unichar zero = APXZeroDigit(loc);
  if (zero == '0') return text;
  APXStr s = APXStrOpen(text);
  APXBuf b = {0};
  for (NSUInteger i = 0; i < s.n; i++) {
    unichar c = APXAt(&s, i);
    APXBufChar(&b, c >= '0' && c <= '9' ? zero + c - '0' : c);
  }
  APXStrClose(&s);
  return APXBufString(&b);
}
NSString *APXCapitalizeFirst(NSString *s) {
  if (!s.length) return s;
  NSRange first = [s rangeOfComposedCharacterSequenceAtIndex:0];
  return [s stringByReplacingCharactersInRange:first withString:[s substringWithRange:first].uppercaseString];
}

// ---- NSLocale ----
@implementation NSLocale {
 @package
  NSString *_identifier;
  char _language[9], _script[5], _region[4], _variant[16];
  NSDictionary<NSString *, NSString *> *_keywords;
  int _data;
}

static BOOL has_region(const char *region, const char *list) {
  const char *p = *region ? strstr(list, region) : NULL;
  return p != NULL;
}
static int data_for(const char *lang, const char *script, const char *region) {
  char name[32];
  if (!*lang || !strcmp(lang, "root") || !strcmp(lang, "und")) return find_locale("en");
  if (!strcmp(lang, "no") || !strcmp(lang, "nn")) lang = "nb";
  if (!strcmp(lang, "iw")) lang = "he";
  if (!strcmp(lang, "zh")) {
    BOOL hant = *script ? !strcmp(script, "Hant") : has_region(region, "TW HK MO");
    if (hant) return find_locale(has_region(region, "HK MO") ? "zh_Hant_HK" : "zh_Hant");
    return find_locale("zh");
  }
  snprintf(name, sizeof name, "%s_%s", lang, region);
  int i = *region ? find_locale(name) : 0;
  if (i) return i;
  if (*region) {
    if (!strcmp(lang, "en") && !has_region(region, "US PR GU VI AS MP UM PH MH BI")) return find_locale("en_001");
    if (!strcmp(lang, "es") && !has_region(region, "ES EA IC GQ PH")) return find_locale("es_419");
    if (!strcmp(lang, "pt") && strcmp(region, "BR")) return find_locale("pt_PT");
  }
  i = find_locale(lang);
  if (i) return i;
  char gap[96];
  snprintf(gap, sizeof gap, "NSLocale: no data for language %s, using English", lang);
  apx_gap(gap);
  return find_locale("en");
}

static NSString *no_nil(const char *s) { return *s ? [NSString stringWithUTF8String:s] : nil; }

// Splits "zh-Hant_TW_VARIANT@key=value;key=value".
static void parse_identifier(NSString *identifier, char language[9], char script[5], char region[4], char variant[16],
                             NSMutableDictionary *keywords) {
  *language = *script = *region = *variant = 0;
  NSRange at = [identifier rangeOfString:@"@"];
  if (at.length) {
    for (NSString *pair in [[identifier substringFromIndex:NSMaxRange(at)] componentsSeparatedByString:@";"]) {
      NSRange eq = [pair rangeOfString:@"="];
      if (eq.length)
        keywords[[pair substringToIndex:eq.location].lowercaseString] = [pair substringFromIndex:NSMaxRange(eq)];
    }
    identifier = [identifier substringToIndex:at.location];
  }
  const char *p = identifier.UTF8String ?: "";
  for (int i = 0; *p; i++) {
    size_t n = strcspn(p, "-_");
    char part[32] = {0};
    memcpy(part, p, MIN(n, sizeof part - 1));
    BOOL digits = n == 3 && part[0] >= '0' && part[0] <= '9';
    if (i == 0) {
      for (char *c = part; *c; c++) *c = tolower(*c);
      strlcpy(language, part, 9);
    } else if (n == 4 && !*script && !*region) {
      for (char *c = part; *c; c++) *c = c == part ? toupper(*c) : tolower(*c);
      strlcpy(script, part, 5);
    } else if ((n == 2 || digits) && !*region) {
      for (char *c = part; *c; c++) *c = toupper(*c);
      strlcpy(region, part, 4);
    } else if (n && !*variant) {
      strlcpy(variant, part, 16);
    }
    p += n + (p[n] != 0);
  }
}

int APXLocaleIndex(NSLocale *locale) { return (locale ?: NSLocale.currentLocale)->_data; }
const char *APXLocaleLanguage(NSLocale *locale) { return (locale ?: NSLocale.currentLocale)->_language; }
const char *APXLocaleRegion(NSLocale *locale) {
  if (!locale) locale = NSLocale.currentLocale;
  if (*locale->_region) return locale->_region;
  char key[16];
  snprintf(key, sizeof key, *locale->_script ? "%s_%s" : "%s", locale->_language, locale->_script);
  const char *likely = APXRootData("ls", key) ?: APXRootData("ls", locale->_language);
  return likely ? strrchr(likely, '_') + 1 : "";
}

+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)localeWithLocaleIdentifier:(NSString *)identifier {
  return [[self alloc] initWithLocaleIdentifier:identifier];
}
- (instancetype)initWithLocaleIdentifier:(NSString *)identifier {
  if (!(self = [super init])) return nil;
  if (!identifier) return nil;
  _identifier = [identifier copy];
  NSMutableDictionary *keywords = [NSMutableDictionary dictionary];
  parse_identifier(identifier, _language, _script, _region, _variant, keywords);
  _keywords = [keywords copy];
  _data = data_for(_language, _script, _region);
  NSString *digits = _keywords[@"numbers"];  // the Emirates write Arabic with 0...9
  if ([digits isEqualToString:@"latn"] && APXZeroDigit(_data) == 0x660) _data = find_locale("ar_AE");
  else if (digits.length) {
    int found = 0, count = sizeof digit_systems / sizeof *digit_systems;
    while (found < count && strcmp(digit_systems[found].name, digits.UTF8String)) found++;
    if (found == count) apx_gap("NSLocale: a numbering system without data (@numbers=)");
    else if (found >= FIRST_IN_LETTERS || digit_systems[found].zero != APXZeroDigit(_data)) _data |= (found + 1) << 16;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithLocaleIdentifier:[coder decodeObjectOfClass:[NSString class] forKey:@"NS.identifier"]];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_identifier forKey:@"NS.identifier"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }

+ (NSLocale *)currentLocale {
  static NSLocale *current;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *p = apx_param("locale");
    NSString *identifier = [NSString stringWithUTF8String:p && *p ? p : "en_US"];
    current = [[NSLocale alloc] initWithLocaleIdentifier:[self canonicalLocaleIdentifierFromString:identifier]];
  });
  return current;
}
+ (NSLocale *)autoupdatingCurrentLocale { return self.currentLocale; }
+ (NSLocale *)systemLocale {
  static NSLocale *system;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ system = [[NSLocale alloc] initWithLocaleIdentifier:@""]; });
  return system;
}

- (NSString *)localeIdentifier { return _identifier; }
- (NSString *)languageCode { return [NSString stringWithUTF8String:_language]; }
- (NSString *)countryCode { return no_nil(_region); }
- (NSString *)regionCode { return no_nil(_region); }
- (NSString *)scriptCode { return no_nil(_script); }
- (NSString *)variantCode { return no_nil(_variant); }
- (NSString *)collationIdentifier { return _keywords[@"collation"]; }
- (NSString *)calendarIdentifier { return _keywords[@"calendar"] ?: @"gregorian"; }
- (BOOL)isEqual:(id)object {
  return object == self ||
         ([object isKindOfClass:[NSLocale class]] && [_identifier isEqualToString:((NSLocale *)object)->_identifier]);
}
- (NSUInteger)hash { return _identifier.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> %@", [self class], self, _identifier]; }

- (NSString *)_apxMeasurementSystem {
  const char *s = APXRootData("ms", APXLocaleRegion(self)) ?: "metric";
  return !strcmp(s, "US") ? @"U.S." : !strcmp(s, "UK") ? @"U.K." : @"Metric";
}
- (BOOL)usesMetricSystem { return ![self._apxMeasurementSystem isEqualToString:@"U.S."]; }
- (NSString *)decimalSeparator { return APXLocString(_data, "n.dec"); }
- (NSString *)groupingSeparator { return APXLocString(_data, "n.grp"); }
- (NSString *)currencyCode {
  if (_keywords[@"currency"]) return _keywords[@"currency"].uppercaseString;
  const char *c = APXRootData("cur", APXLocaleRegion(self));
  return c && *_region ? [NSString stringWithUTF8String:c] : nil;
}
- (NSString *)currencySymbol {
  NSString *code = self.currencyCode;
  if (!code) return @"\u00a4";
  const char *s = APXLocF(_data, "c.s.%s", code.UTF8String);
  return s ? [NSString stringWithUTF8String:s] : code;
}
- (NSString *)quotationBeginDelimiter { return APXLocString(_data, "q.b"); }
- (NSString *)quotationEndDelimiter { return APXLocString(_data, "q.e"); }
- (NSString *)alternateQuotationBeginDelimiter { return APXLocString(_data, "q.ab"); }
- (NSString *)alternateQuotationEndDelimiter { return APXLocString(_data, "q.ae"); }

- (id)objectForKey:(NSLocaleKey)key {
  if ([key isEqual:NSLocaleIdentifier]) return _identifier;
  if ([key isEqual:NSLocaleLanguageCode]) return self.languageCode;
  if ([key isEqual:NSLocaleCountryCode]) return self.countryCode;
  if ([key isEqual:NSLocaleScriptCode]) return self.scriptCode;
  if ([key isEqual:NSLocaleVariantCode]) return self.variantCode;
  if ([key isEqual:NSLocaleCollationIdentifier]) return self.collationIdentifier;
  if ([key isEqual:NSLocaleUsesMetricSystem]) return @(self.usesMetricSystem);
  if ([key isEqual:NSLocaleMeasurementSystem]) return self._apxMeasurementSystem;
  if ([key isEqual:NSLocaleDecimalSeparator]) return self.decimalSeparator;
  if ([key isEqual:NSLocaleGroupingSeparator]) return self.groupingSeparator;
  if ([key isEqual:NSLocaleCurrencySymbol]) return self.currencySymbol;
  if ([key isEqual:NSLocaleCurrencyCode]) return self.currencyCode;
  if ([key isEqual:NSLocaleQuotationBeginDelimiterKey]) return self.quotationBeginDelimiter;
  if ([key isEqual:NSLocaleQuotationEndDelimiterKey]) return self.quotationEndDelimiter;
  if ([key isEqual:NSLocaleAlternateQuotationBeginDelimiterKey]) return self.alternateQuotationBeginDelimiter;
  if ([key isEqual:NSLocaleAlternateQuotationEndDelimiterKey]) return self.alternateQuotationEndDelimiter;
  if ([key isEqual:NSLocaleCalendar]) {
    NSCalendar *c = [NSCalendar calendarWithIdentifier:self.calendarIdentifier];
    c.locale = self;
    return c;
  }
  APXGap(self, _cmd, key.UTF8String ?: "nil key");
  return nil;
}

- (NSString *)localizedStringForLanguageCode:(NSString *)code {
  NSString *key = [[@"L." stringByAppendingString:code] stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
  return APXLocString(_data, key.UTF8String);
}
- (NSString *)localizedStringForCountryCode:(NSString *)code {
  return APXLocString(_data, [@"T." stringByAppendingString:code.uppercaseString].UTF8String);
}
- (NSString *)localizedStringForRegionCode:(NSString *)code { return [self localizedStringForCountryCode:code]; }
- (NSString *)localizedStringForScriptCode:(NSString *)code {
  return APXLocString(_data, [@"S." stringByAppendingString:code].UTF8String);
}
- (NSString *)localizedStringForCurrencyCode:(NSString *)code {
  char name[128];
  const char *forms = APXLocF(_data, "c.n.%s", code.uppercaseString.UTF8String);
  return APXPluralForm(forms, 5, 'd', name, sizeof name) ? [NSString stringWithUTF8String:name] : nil;
}
- (NSString *)localizedStringForCalendarIdentifier:(NSString *)identifier {
  return [identifier isEqual:NSCalendarIdentifierGregorian] && DATA(_data) == find_locale("en") ? @"Gregorian Calendar"
                                                                                          : identifier;
}
- (NSString *)localizedStringForLocaleIdentifier:(NSString *)identifier {
  char language[9], script[5], region[4], variant[16];
  parse_identifier(identifier, language, script, region, variant, nil);
  const char *name = APXLocF(_data, "L.%s", language);
  if (!name) return nil;
  NSMutableArray *inside = [NSMutableArray array];
  if (*script)
    [inside addObject:APXLocString(_data, [@"S." stringByAppendingString:no_nil(script)].UTF8String) ?: no_nil(script)];
  if (*region)
    [inside addObject:APXLocString(_data, [@"T." stringByAppendingString:no_nil(region)].UTF8String) ?: no_nil(region)];
  NSString *first = [NSString stringWithUTF8String:name];
  if (!inside.count) return first;
  NSString *both = inside[0];
  if (inside.count > 1) both = APXPattern(APXLoc(_data, "L.sep") ?: "{0}, {1}", inside[0], inside[1]);
  return APXPattern(APXLoc(_data, "L") ?: "{0} ({1})", first, both);
}
- (NSString *)displayNameForKey:(NSLocaleKey)key value:(id)value {
  if ([key isEqual:NSLocaleIdentifier]) return [self localizedStringForLocaleIdentifier:value];
  if ([key isEqual:NSLocaleLanguageCode]) return [self localizedStringForLanguageCode:value];
  if ([key isEqual:NSLocaleCountryCode]) return [self localizedStringForCountryCode:value];
  if ([key isEqual:NSLocaleScriptCode]) return [self localizedStringForScriptCode:value];
  if ([key isEqual:NSLocaleCurrencyCode]) return [self localizedStringForCurrencyCode:value];
  if ([key isEqual:NSLocaleCurrencySymbol]) {
    const char *s = APXLocF(_data, "c.s.%s", [value UTF8String]);
    return s ? [NSString stringWithUTF8String:s] : value;
  }
  APXGap(self, _cmd, key.UTF8String ?: "nil key");
  return nil;
}

// ---- Lists and conversions ----
static NSArray<NSString *> *names_with_prefix(const char *prefix, size_t length) {
  NSMutableArray *out = [NSMutableArray array];
  size_t n = strlen(prefix);
  for (int i = 0; i < apx_loc_key_count; i++) {
    const char *key = apx_loc_pool + apx_loc_keys[i];
    if (!strncmp(key, prefix, n) && (!length || strlen(key + n) == length))
      [out addObject:[NSString stringWithUTF8String:key + n]];
  }
  return out;
}
+ (NSArray<NSString *> *)availableLocaleIdentifiers {
  NSMutableArray *out = [NSMutableArray array];
  for (int i = 1; i < apx_locale_count; i++) [out addObject:[NSString stringWithUTF8String:apx_locales[i].name]];
  [out addObjectsFromArray:@[
    @"en_US", @"de_DE",      @"fr_FR",      @"es_ES", @"it_IT", @"nl_NL", @"pt_BR",
    @"ja_JP", @"zh_Hans_CN", @"zh_Hant_TW", @"ko_KR", @"ru_RU", @"sv_SE", @"da_DK",
    @"nb_NO", @"fi_FI",      @"pl_PL",      @"tr_TR", @"uk_UA", @"cs_CZ", @"en_US_POSIX"
  ]];
  return out;
}
+ (NSArray<NSString *> *)ISOLanguageCodes {
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *code in names_with_prefix("L.", 0))
    if (code.length <= 3 && ![code isEqualToString:@"sep"]) [out addObject:code];
  return out;
}
+ (NSArray<NSString *> *)ISOCountryCodes {
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *code in names_with_prefix("T.", 2))
    if (![@[@"EU", @"EZ", @"UN", @"QO", @"ZZ", @"XA", @"XB"] containsObject:code]) [out addObject:code];
  return out;
}
+ (NSArray<NSString *> *)ISOCurrencyCodes { return names_with_prefix("c.n.", 3); }
+ (NSArray<NSString *> *)commonISOCurrencyCodes {
  NSMutableSet *used = [NSMutableSet set];
  for (NSString *region in names_with_prefix("cur.", 2)) [used addObject:@(APXRootData("cur", region.UTF8String))];
  return [used.allObjects sortedArrayUsingSelector:@selector(compare:)];
}
+ (NSArray<NSString *> *)preferredLanguages {
  NSLocale *l = self.currentLocale;
  NSMutableString *s = [l.languageCode mutableCopy];
  if (l.scriptCode) [s appendFormat:@"-%@", l.scriptCode];
  if (l.countryCode) [s appendFormat:@"-%@", l.countryCode];
  return @[[s copy]];
}
+ (NSDictionary<NSString *, NSString *> *)componentsFromLocaleIdentifier:(NSString *)identifier {
  char language[9], script[5], region[4], variant[16];
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  parse_identifier(identifier, language, script, region, variant, d);
  if (*language) d[NSLocaleLanguageCode] = no_nil(language);
  if (*script) d[NSLocaleScriptCode] = no_nil(script);
  if (*region) d[NSLocaleCountryCode] = no_nil(region);
  if (*variant) d[NSLocaleVariantCode] = no_nil(variant);
  return d;
}
+ (NSString *)localeIdentifierFromComponents:(NSDictionary<NSString *, NSString *> *)d {
  NSMutableString *s = [d[NSLocaleLanguageCode] ?: @"" mutableCopy];
  for (NSString *key in @[NSLocaleScriptCode, NSLocaleCountryCode, NSLocaleVariantCode])
    if (d[key]) [s appendFormat:@"_%@", d[key]];
  NSArray *fixed = @[NSLocaleLanguageCode, NSLocaleScriptCode, NSLocaleCountryCode, NSLocaleVariantCode];
  NSString *separator = @"@";
  for (NSString *key in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    if ([fixed containsObject:key] || ![d[key] isKindOfClass:[NSString class]]) continue;
    [s appendFormat:@"%@%@=%@", separator, key, d[key]];
    separator = @";";
  }
  return s;
}
+ (NSString *)canonicalLocaleIdentifierFromString:(NSString *)string {
  return string ? [self localeIdentifierFromComponents:[self componentsFromLocaleIdentifier:string]] : nil;
}
+ (NSString *)canonicalLanguageIdentifierFromString:(NSString *)string {
  return [[self canonicalLocaleIdentifierFromString:string] stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
}
+ (NSLocaleLanguageDirection)characterDirectionForLanguage:(NSString *)code {
  char language[9], script[5], region[4], variant[16];
  parse_identifier(code ?: @"", language, script, region, variant, nil);
  if (!*language) return NSLocaleLanguageDirectionUnknown;
  if (*script)
    return !strcmp(script, "Arab") || !strcmp(script, "Hebr") ? NSLocaleLanguageDirectionRightToLeft
                                                              : NSLocaleLanguageDirectionLeftToRight;
  static const char *const rtl[] = {"ar", "he", "fa",  "ur", "yi", "ps",  "ckb", "dv",
                                    "sd", "ug", "arz", "iw", "ks", "lrc", "mzn"};
  for (size_t i = 0; i < sizeof rtl / sizeof *rtl; i++)
    if (!strcmp(language, rtl[i])) return NSLocaleLanguageDirectionRightToLeft;
  return NSLocaleLanguageDirectionLeftToRight;
}
+ (NSLocaleLanguageDirection)lineDirectionForLanguage:(NSString *)code { return NSLocaleLanguageDirectionTopToBottom; }
@end

// ---- CFLocale ----
CFLocaleRef CFLocaleCopyCurrent(void) { return CFBridgingRetain(NSLocale.currentLocale); }
CFLocaleRef CFLocaleGetSystem(void) { return (__bridge CFLocaleRef)NSLocale.systemLocale; }
CFLocaleRef CFLocaleCreate(CFAllocatorRef allocator, CFStringRef identifier) {
  return CFBridgingRetain([NSLocale localeWithLocaleIdentifier:(__bridge NSString *)identifier]);
}
CFStringRef CFLocaleGetIdentifier(CFLocaleRef locale) {
  return (__bridge CFStringRef)[(__bridge NSLocale *)locale localeIdentifier];
}
CFArrayRef CFLocaleCopyPreferredLanguages(void) { return CFBridgingRetain(NSLocale.preferredLanguages); }
CFTypeRef CFLocaleGetValue(CFLocaleRef locale, CFStringRef key) {
  id value = [(__bridge NSLocale *)locale objectForKey:(__bridge NSString *)key];
  return value ? CFAutorelease(CFBridgingRetain(value)) : NULL;
}
