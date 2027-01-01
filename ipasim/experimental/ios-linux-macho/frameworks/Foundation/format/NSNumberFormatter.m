#import "Format_Private.h"

// ---- Decimal digits ----
// 0.d1d2d3... * 10^point; n = 0 is zero.
typedef struct { char d[340]; int n, point; BOOL negative; } Digits;

static void trim(Digits *x) {
  int zeros = 0;
  while (x->n && x->d[x->n - 1] == '0') x->n--;
  while (zeros < x->n && x->d[zeros] == '0') zeros++;
  if (zeros) memmove(x->d, x->d + zeros, x->n - zeros), x->n -= zeros, x->point -= zeros;
  if (!x->n) x->point = 0;
}
static Digits read_digits(const char *s) {
  Digits x = {{0}, 0, 0, NO};
  BOOL fraction = NO;
  if (*s == '-') x.negative = YES, s++;
  for (; *s; s++) {
    if (*s == '.') fraction = YES;
    else if (*s == 'e' || *s == 'E') { x.point += atoi(s + 1); break; }
    else if (isdigit(*s)) {
      if (x.n < (int)sizeof x.d - 1) x.d[x.n++] = *s;
      if (!fraction) x.point++;
    }
  }
  trim(&x);
  return x;
}

// Whether dropping what is after digit `keep` moves the magnitude up.
static BOOL rounds_up(const Digits *x, int keep, NSNumberFormatterRoundingMode mode) {
  if (keep >= x->n) return NO;
  int first = keep < 0 ? 0 : x->d[keep] - '0';
  BOOL more = keep < 0 ? x->n > 0 : keep + 1 < x->n, odd = keep > 0 && (x->d[keep - 1] - '0') & 1;
  switch (mode) {
    case NSNumberFormatterRoundCeiling: return !x->negative;
    case NSNumberFormatterRoundFloor: return x->negative;
    case NSNumberFormatterRoundDown: return NO;
    case NSNumberFormatterRoundUp: return YES;
    case NSNumberFormatterRoundHalfDown: return first > 5 || (first == 5 && more);
    case NSNumberFormatterRoundHalfUp: return first >= 5;
    default: return first > 5 || (first == 5 && (more || odd));
  }
}
static void round_at(Digits *x, int keep, NSNumberFormatterRoundingMode mode) {  // keep digits after the leading "0."
  if (keep >= x->n) return;
  BOOL up = rounds_up(x, keep, mode);
  if (keep < 0) {
    x->n = 0;
    if (up) x->d[0] = '1', x->n = 1, x->point = x->point - keep + 1;
    trim(x);
    return;
  }
  x->n = keep;
  if (up) {
    int i = keep - 1;
    while (i >= 0 && x->d[i] == '9') x->d[i--] = '0';
    if (i >= 0) {
      x->d[i]++;
    } else {
      memmove(x->d + 1, x->d, x->n);
      x->d[0] = '1';
      x->n++, x->point++;
    }
  }
  trim(x);
}

// ---- Patterns ----
typedef struct {
  NSString *prefix, *suffix;  // with ¤ % ‰ - + still in them; quoting removed (quoted specials: U+E000 + character)
  int minInt, minFraction, maxFraction, group, group2, minSignificant, maxSignificant, minExponent, multiplier, padding;
  BOOL scientific, grouping;
  int increment;  // digits in the pattern other than 0: "#,##0.05" rounds to it
  int incrementScale;
} Pattern;

static Pattern read_pattern(NSString *text) {
  Pattern r = {.multiplier = 1};
  NSMutableString *out[2] = {[NSMutableString string], [NSMutableString string]};
  APXStr p = APXStrOpen(text);
  int stage = 0, group = -1, group2 = -1, ints = 0;
  BOOL quoted = NO, point = NO;
  for (NSUInteger i = 0; i < p.n; i++) {
    unichar c = APXAt(&p, i);
    if (c == '\'') {
      if (i + 1 < p.n && APXAt(&p, i + 1) == '\'') [out[stage != 0] appendString:@"'"], i++;
      else quoted = !quoted;
      continue;
    }
    if (!quoted && stage < 2 && (c == '#' || c == ',' || c == '.' || c == '@' || (c >= '0' && c <= '9'))) {
      stage = 1;
      if (c == '.') { point = YES; continue; }
      if (c == ',') { group2 = group, group = 0; continue; }
      if (c == '@') { r.minSignificant++, r.maxSignificant++; }
      if (c == '#' && r.minSignificant) r.maxSignificant++;
      if (point) {
        r.maxFraction++;
        if (c != '#') r.minFraction = r.maxFraction;
      } else {
        ints++;
        if (c >= '0' && c <= '9') r.minInt++;
        if (group >= 0) group++;
      }
      if (c >= '1' && c <= '9') r.increment = r.increment * 10 + c - '0', r.incrementScale = r.maxFraction;
      else if (c == '0' && r.increment) r.increment *= 10, r.incrementScale = r.maxFraction;
      continue;
    }
    if (!quoted && stage == 1 && c == 'E') {
      r.scientific = YES;
      while (i + 1 < p.n && (APXAt(&p, i + 1) == '0' || APXAt(&p, i + 1) == '+'))
        r.minExponent += APXAt(&p, ++i) == '0';
      stage = 2;
      continue;
    }
    if (!quoted && c == '*' && i + 1 < p.n) { i++; continue; }
    if (!quoted && c == ';') break;
    if (stage == 1) stage = 2;
    if (quoted && (c == 0xa4 || c == '%' || c == 0x2030 || c == '-' || c == '+'))
      [out[stage != 0] appendFormat:@"%C", (unichar)0xe000];
    if (!quoted && c == '%') r.multiplier = 100;
    if (!quoted && c == 0x2030) r.multiplier = 1000;
    [out[stage != 0] appendFormat:@"%C", c];
  }
  APXStrClose(&p);
  r.prefix = out[0], r.suffix = out[1];
  r.grouping = group > 0;
  r.group = group > 0 ? group : 0, r.group2 = group2 > 0 ? group2 : 0;
  if (!r.minInt && !r.maxFraction && ints) r.minInt = r.scientific ? 1 : 0;
  return r;
}

// What an app can set, each remembered as set so that it survives a change of style or locale.
typedef NS_ENUM(int, Setting) {
  sMinInt, sMaxInt, sMinFraction, sMaxFraction, sGroupSize, sGroupSize2, sGrouping, sMinSignificant, sMaxSignificant,
  sSignificant, sAlwaysPoint, sWidth, sPadPosition, sRounding, sSettingCount
};
typedef NS_ENUM(int, Text) {
  tNegativeFormat,
  tPositiveFormat,
  tZero,
  tNil,
  tNaN,
  tPlusInfinity,
  tMinusInfinity,
  tPlusPrefix,
  tPlusSuffix,
  tMinusPrefix,
  tMinusSuffix,
  tCurrencyCode,
  tCurrencySymbol,
  tInternationalSymbol,
  tPercent,
  tPerMill,
  tMinus,
  tPlus,
  tExponent,
  tDecimal,
  tCurrencyDecimal,
  tGroup,
  tCurrencyGroup,
  tPadding,
  tTextCount
};

@implementation NSNumberFormatter {
  NSNumberFormatterStyle _style;
  NSLocale *_locale;
  long _set[sSettingCount];
  uint32_t _isSet;
  NSString *_text[tTextCount];
  NSNumber *_multiplier, *_increment, *_minimum, *_maximum;
  // Worked out from the above.
  BOOL _ready;
  int _loc;
  Pattern _plus, _minus;
  BOOL _hasMinus;  // the pattern has a negative half of its own
}

static NSNumberFormatterBehavior default_behavior = NSNumberFormatterBehavior10_4;
+ (NSNumberFormatterBehavior)defaultFormatterBehavior { return default_behavior; }
+ (void)setDefaultFormatterBehavior:(NSNumberFormatterBehavior)b { default_behavior = b; }

- (instancetype)init {
  if (!(self = [super init])) return nil;
  _allowsFloats = YES;
  _formatterBehavior = default_behavior;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  HOLD;
  NSNumberFormatter *f = [[[self class] alloc] init];
  f->_style = _style, f->_locale = _locale, f->_isSet = _isSet, f->_multiplier = _multiplier,
  f->_increment = _increment;
  memcpy(f->_set, _set, sizeof _set);
  for (int i = 0; i < tTextCount; i++) f->_text[i] = _text[i];
  f->_generatesDecimalNumbers = _generatesDecimalNumbers, f->_lenient = _lenient, f->_allowsFloats = _allowsFloats;
  f->_minimum = _minimum, f->_maximum = _maximum, f->_formattingContext = _formattingContext;
  f->_partialStringValidationEnabled = _partialStringValidationEnabled, f->_formatterBehavior = _formatterBehavior;
  return f;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  _style = [coder decodeIntegerForKey:@"NS.numberstyle"];
  _locale = [coder decodeObjectOfClass:[NSLocale class] forKey:@"NS.locale"];
  _isSet = [coder decodeInt32ForKey:@"APXSet"];
  for (int i = 0; i < sSettingCount; i++)
    if (_isSet >> i & 1) _set[i] = [coder decodeIntegerForKey:[NSString stringWithFormat:@"APXSetting%d", i]];
  for (int i = 0; i < tTextCount; i++)
    _text[i] = [coder decodeObjectOfClass:[NSString class] forKey:[NSString stringWithFormat:@"APXText%d", i]];
  _multiplier = [coder decodeObjectOfClass:[NSNumber class] forKey:@"NS.multiplier"];
  _generatesDecimalNumbers = [coder decodeBoolForKey:@"NS.generatesdecimalnumbers"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  HOLD;
  [coder encodeInteger:_style forKey:@"NS.numberstyle"];
  if (_locale) [coder encodeObject:_locale forKey:@"NS.locale"];
  [coder encodeInt32:_isSet forKey:@"APXSet"];
  for (int i = 0; i < sSettingCount; i++)
    if (_isSet >> i & 1) [coder encodeInteger:_set[i] forKey:[NSString stringWithFormat:@"APXSetting%d", i]];
  for (int i = 0; i < tTextCount; i++)
    if (_text[i]) [coder encodeObject:_text[i] forKey:[NSString stringWithFormat:@"APXText%d", i]];
  if (_multiplier) [coder encodeObject:_multiplier forKey:@"NS.multiplier"];
  [coder encodeBool:_generatesDecimalNumbers forKey:@"NS.generatesdecimalnumbers"];
}

// ---- What the style, the locale and the app's settings come to ----
#define CURRENCY_STYLE(s)                                                                   \
  ((s) == NSNumberFormatterCurrencyStyle || (s) == NSNumberFormatterCurrencyISOCodeStyle || \
   (s) == NSNumberFormatterCurrencyPluralStyle || (s) == NSNumberFormatterCurrencyAccountingStyle)
- (void)apx_prepare {
  HOLD;
  if (_ready) return;
  _loc = APXLocaleIndex(self.locale);
  BOOL posix = [self.locale.localeIdentifier isEqualToString:@"en_US_POSIX"];
  const char *key = "n.fdec";
  switch (_style) {
    case NSNumberFormatterPercentStyle: key = "n.fpct"; break;
    case NSNumberFormatterScientificStyle: key = "n.fsci"; break;
    case NSNumberFormatterCurrencyStyle: case NSNumberFormatterCurrencyISOCodeStyle: key = "n.fcur"; break;
    case NSNumberFormatterCurrencyAccountingStyle: key = "n.facc"; break;
    default: break;
  }
  NSString *pattern = [NSString stringWithUTF8String:APXLoc(_loc, key)];
  if (_style == NSNumberFormatterNoStyle) pattern = @"#";
  else if (posix && !strcmp(key, "n.fdec")) pattern = @"0.######";
  if (_style == NSNumberFormatterCurrencyISOCodeStyle)
    pattern = [pattern stringByReplacingOccurrencesOfString:@"¤" withString:@"¤¤"];
  NSString *own = _text[tPositiveFormat], *negative = _text[tNegativeFormat];
  if (own.length) pattern = own;
  NSRange semicolon = [pattern rangeOfString:@";"];
  _plus = read_pattern(pattern);
  if (_style == NSNumberFormatterScientificStyle && !own.length) _plus.maxFraction = 0x7fffffff;
  if (!negative.length && semicolon.length) negative = [pattern substringFromIndex:NSMaxRange(semicolon)];
  _hasMinus = negative.length > 0;
  if (_hasMinus) _minus = read_pattern(negative);
  if (CURRENCY_STYLE(_style) && !own.length) {
    const char *digits = APXRootData("cf", self.currencyCode.UTF8String) ?: "2";
    _plus.minFraction = _plus.maxFraction = atoi(digits);
  }
  _ready = YES;
}

- (NSNumberFormatterStyle)numberStyle { return _style; }
- (void)setNumberStyle:(NSNumberFormatterStyle)style {
  HOLD;
  _style = style;
  _text[tPositiveFormat] = _text[tNegativeFormat] = nil;
  _ready = NO;
}
- (NSLocale *)locale { HOLD; return _locale ?: NSLocale.currentLocale; }
- (void)setLocale:(NSLocale *)locale {
  HOLD;
  _locale = [locale copy];
  _ready = NO;
}

- (long)apx_setting:(Setting)s {
  HOLD;
  if (_isSet >> s & 1) return _set[s];
  [self apx_prepare];
  switch (s) {
    case sMinInt: return _plus.minInt;
    case sMaxInt: return _style == NSNumberFormatterNoStyle ? 42 : _plus.scientific ? 1 : 2000000000;
    case sMinFraction: return _plus.minFraction;
    case sMaxFraction: return _plus.maxFraction;
    case sGroupSize: return _plus.group;
    case sGroupSize2: return _plus.group2;
    case sGrouping: return _plus.grouping;
    case sMinSignificant: return _plus.minSignificant ?: 1;
    case sMaxSignificant: return _plus.maxSignificant ?: 6;
    case sSignificant: return _plus.minSignificant > 0;
    case sRounding: return NSNumberFormatterRoundHalfEven;
    default: return 0;
  }
}
- (void)apx_set:(Setting)s to:(long)value {
  HOLD;
  _set[s] = value;
  _isSet |= 1u << s;
}
#define NUMBER(type, getter, setter, s) \
  -(type)getter { return (type)[self apx_setting:s]; } \
  -(void)setter : (type)v { [self apx_set:s to:(long)v]; }
NUMBER(BOOL, usesGroupingSeparator, setUsesGroupingSeparator, sGrouping)
NUMBER(BOOL, alwaysShowsDecimalSeparator, setAlwaysShowsDecimalSeparator, sAlwaysPoint)
NUMBER(NSUInteger, groupingSize, setGroupingSize, sGroupSize)
NUMBER(NSUInteger, secondaryGroupingSize, setSecondaryGroupingSize, sGroupSize2)
NUMBER(NSUInteger, formatWidth, setFormatWidth, sWidth)
NUMBER(NSNumberFormatterPadPosition, paddingPosition, setPaddingPosition, sPadPosition)
NUMBER(NSNumberFormatterRoundingMode, roundingMode, setRoundingMode, sRounding)
NUMBER(BOOL, usesSignificantDigits, setUsesSignificantDigits, sSignificant)
- (NSUInteger)minimumIntegerDigits { return [self apx_setting:sMinInt]; }
- (void)setMinimumIntegerDigits:(NSUInteger)v {
  HOLD;
  [self apx_set:sMinInt to:v];
  if (self.maximumIntegerDigits < v) [self apx_set:sMaxInt to:v];
}
- (NSUInteger)maximumIntegerDigits { return [self apx_setting:sMaxInt]; }
- (void)setMaximumIntegerDigits:(NSUInteger)v {
  HOLD;
  [self apx_set:sMaxInt to:v];
  if (self.minimumIntegerDigits > v) [self apx_set:sMinInt to:v];
}
- (NSUInteger)minimumFractionDigits { return [self apx_setting:sMinFraction]; }
- (void)setMinimumFractionDigits:(NSUInteger)v {
  HOLD;
  [self apx_set:sMinFraction to:v];
  if (self.maximumFractionDigits < v) [self apx_set:sMaxFraction to:v];
}
- (NSUInteger)maximumFractionDigits { return [self apx_setting:sMaxFraction]; }
- (void)setMaximumFractionDigits:(NSUInteger)v {
  HOLD;
  [self apx_set:sMaxFraction to:v];
  if (self.minimumFractionDigits > v) [self apx_set:sMinFraction to:v];
}
- (NSUInteger)minimumSignificantDigits { return [self apx_setting:sMinSignificant]; }
- (void)setMinimumSignificantDigits:(NSUInteger)v {
  HOLD;
  [self apx_set:sMinSignificant to:v];
  [self apx_set:sSignificant to:YES];
  if (self.maximumSignificantDigits < v) [self apx_set:sMaxSignificant to:v];
}
- (NSUInteger)maximumSignificantDigits { return [self apx_setting:sMaxSignificant]; }
- (void)setMaximumSignificantDigits:(NSUInteger)v {
  HOLD;
  [self apx_set:sMaxSignificant to:v];
  [self apx_set:sSignificant to:YES];
  if (self.minimumSignificantDigits > v) [self apx_set:sMinSignificant to:v];
}
- (NSNumber *)multiplier {
  HOLD;
  if (_multiplier) return _multiplier;
  [self apx_prepare];
  return _plus.multiplier == 1 ? nil : @(_plus.multiplier);
}
- (void)setMultiplier:(NSNumber *)m { HOLD; _multiplier = [m copy]; }
- (NSNumber *)roundingIncrement { HOLD; return _increment ?: @0; }
- (void)setRoundingIncrement:(NSNumber *)n { HOLD; _increment = [n copy]; }
- (NSNumber *)minimum { HOLD; return _minimum; }
- (void)setMinimum:(NSNumber *)n { HOLD; _minimum = [n copy]; }
- (NSNumber *)maximum { HOLD; return _maximum; }
- (void)setMaximum:(NSNumber *)n { HOLD; _maximum = [n copy]; }

- (NSString *)apx_symbol:(const char *)key { return APXLocString(APXLocaleIndex(self.locale), key); }
// ¤ and the signs of an affix filled in; before: it stands before the number.
- (NSString *)apx_affix:(NSString *)affix before:(BOOL)before {
  if (!affix.length) return @"";
  APXStr s = APXStrOpen(affix);
  APXBuf b = {0};
  for (NSUInteger i = 0; i < s.n; i++) {
    unichar c = APXAt(&s, i);
    if (c == 0xe000 && i + 1 < s.n) {
      c = APXAt(&s, ++i);
      APXBufUTF16(&b, &c, 1);
    } else if (c == 0xa4) {
      BOOL iso = i + 1 < s.n && APXAt(&s, i + 1) == 0xa4;
      if (iso) i++;
      NSString *symbol = iso ? self.internationalCurrencySymbol : self.currencySymbol;
      // A symbol that is a word does not touch the number ("CHF 5").
      BOOL first = !before && b.len == 0, last = before && i + 1 == s.n;
      unichar edge = symbol.length ? [symbol characterAtIndex:first ? 0 : symbol.length - 1] : 0;
      int cat = edge ? APXUnicodeCategory(edge) : UC_Zs;
      BOOL word = (cat < UC_Sm || cat > UC_So) && (cat < UC_Zs || cat > UC_Zp);
      if (first && word) APXBufChar(&b, 0xa0);
      APXBufStr(&b, symbol);
      if (last && word) APXBufChar(&b, 0xa0);
    } else if (c == '%') APXBufStr(&b, self.percentSymbol);
    else if (c == 0x2030) APXBufStr(&b, self.perMillSymbol);
    else if (c == '-') APXBufStr(&b, self.minusSign);
    else if (c == '+') APXBufStr(&b, self.plusSign);
    else APXBufUTF16(&b, &c, 1);
  }
  APXStrClose(&s);
  return APXBufString(&b);
}

- (NSString *)apx_text:(Text)t {
  HOLD;
  if (_text[t]) return _text[t];
  switch (t) {
    case tPositiveFormat: case tNegativeFormat: {
      if (_style == NSNumberFormatterNoStyle) return t == tPositiveFormat ? @"#" : @"-#";
      [self apx_prepare];
      const char *key = _style == NSNumberFormatterPercentStyle              ? "n.fpct"
                        : _style == NSNumberFormatterScientificStyle         ? "n.fsci"
                        : _style == NSNumberFormatterCurrencyAccountingStyle ? "n.facc"
                        : CURRENCY_STYLE(_style)                             ? "n.fcur"
                                                                             : "n.fdec";
      NSArray *halves = [APXLocString(_loc, key) componentsSeparatedByString:@";"];
      if (t == tPositiveFormat) return halves[0];
      return halves.count > 1 ? halves[1] : [@"-" stringByAppendingString:halves[0]];
    }
    case tNaN: return [self apx_symbol:"n.nan"];
    case tPlusInfinity: return [@"+" stringByAppendingString:[self apx_symbol:"n.inf"]];
    case tMinusInfinity: return [self.minusSign stringByAppendingString:[self apx_symbol:"n.inf"]];
    case tPlusPrefix: [self apx_prepare]; return [self apx_affix:_plus.prefix before:YES];
    case tPlusSuffix: [self apx_prepare]; return [self apx_affix:_plus.suffix before:NO];
    case tMinusPrefix:
      [self apx_prepare];
      return _hasMinus ? [self apx_affix:_minus.prefix before:YES]
                       : [self.minusSign stringByAppendingString:[self apx_affix:_plus.prefix before:YES]];
    case tMinusSuffix: [self apx_prepare]; return [self apx_affix:_hasMinus ? _minus.suffix : _plus.suffix before:NO];
    case tCurrencyCode: return self.locale.currencyCode ?: @"XXX";
    case tCurrencySymbol: {
      NSString *code = self.currencyCode;
      const char *s = APXLocF(APXLocaleIndex(self.locale), "c.s.%s", code.UTF8String);
      return s ? [NSString stringWithUTF8String:s] : [code isEqualToString:@"XXX"] ? @"¤" : code;
    }
    case tInternationalSymbol: return self.currencyCode;
    case tPercent: return [self apx_symbol:"n.pct"];
    case tPerMill: return [self apx_symbol:"n.pml"];
    case tMinus: return [self apx_symbol:"n.min"];
    case tPlus: return [self apx_symbol:"n.pls"];
    case tExponent: return [self apx_symbol:"n.exp"];
    case tDecimal: return [self apx_symbol:"n.dec"];
    case tCurrencyDecimal: return [self apx_symbol:"n.cdec"];
    case tGroup: return [self apx_symbol:"n.grp"];
    case tCurrencyGroup: return [self apx_symbol:"n.cgrp"];
    case tPadding: return @" ";
    default: return nil;
  }
}
#define TEXT(getter, setter, t) \
  -(NSString *)getter { return [self apx_text:t]; } \
  -(void)setter : (NSString *)s { HOLD; _text[t] = [s copy], _ready = NO; }
TEXT(negativeFormat, setNegativeFormat, tNegativeFormat)
TEXT(positiveFormat, setPositiveFormat, tPositiveFormat)
TEXT(zeroSymbol, setZeroSymbol, tZero)
TEXT(nilSymbol, setNilSymbol, tNil)
TEXT(notANumberSymbol, setNotANumberSymbol, tNaN)
TEXT(positiveInfinitySymbol, setPositiveInfinitySymbol, tPlusInfinity)
TEXT(negativeInfinitySymbol, setNegativeInfinitySymbol, tMinusInfinity)
TEXT(positivePrefix, setPositivePrefix, tPlusPrefix)
TEXT(positiveSuffix, setPositiveSuffix, tPlusSuffix)
TEXT(negativePrefix, setNegativePrefix, tMinusPrefix)
TEXT(negativeSuffix, setNegativeSuffix, tMinusSuffix)
TEXT(currencyCode, setCurrencyCode, tCurrencyCode)
TEXT(currencySymbol, setCurrencySymbol, tCurrencySymbol)
TEXT(internationalCurrencySymbol, setInternationalCurrencySymbol, tInternationalSymbol)
TEXT(percentSymbol, setPercentSymbol, tPercent)
TEXT(perMillSymbol, setPerMillSymbol, tPerMill)
TEXT(minusSign, setMinusSign, tMinus)
TEXT(plusSign, setPlusSign, tPlus)
TEXT(exponentSymbol, setExponentSymbol, tExponent)
TEXT(decimalSeparator, setDecimalSeparator, tDecimal)
TEXT(currencyDecimalSeparator, setCurrencyDecimalSeparator, tCurrencyDecimal)
TEXT(groupingSeparator, setGroupingSeparator, tGroup)
TEXT(currencyGroupingSeparator, setCurrencyGroupingSeparator, tCurrencyGroup)
TEXT(paddingCharacter, setPaddingCharacter, tPadding)

// ---- Formatting ----
static Digits digits_of(NSNumber *n) {
  if ([n isKindOfClass:[NSDecimalNumber class]]) return read_digits(n.stringValue.UTF8String);
  long long i;
  unsigned long long u;
  double d;
  char s[32];
  switch (APXNumberValue(n, &i, &u, &d)) {
    case 'q': snprintf(s, sizeof s, "%lld", i); return read_digits(s);
    case 'Q': snprintf(s, sizeof s, "%llu", u); return read_digits(s);
    default: return read_digits(APXDoubleString(d).UTF8String);
  }
}

// The digits after rounding by the formatter's settings.
- (void)apx_round:(Digits *)x {
  NSNumberFormatterRoundingMode mode = self.roundingMode;
  double increment = _increment.doubleValue;
  if (!increment && _plus.increment) increment = _plus.increment / pow(10, _plus.incrementScale);
  if (increment > 0) {
    x->d[x->n] = 0;
    char s[400];
    snprintf(s, sizeof s, "0.%se%d", x->n ? x->d : "0", x->point);
    Digits q = read_digits(APXDoubleString(strtod(s, NULL) / increment).UTF8String);
    q.negative = x->negative;
    round_at(&q, q.point, mode);
    q.d[q.n] = 0;
    snprintf(s, sizeof s, "0.%se%d", q.n ? q.d : "0", q.point);
    snprintf(s, sizeof s, "%.12g", strtod(s, NULL) * increment);
    q = read_digits(s);
    q.negative = x->negative;
    *x = q;
  }
  if (self.usesSignificantDigits) round_at(x, (int)MIN(self.maximumSignificantDigits, 300ul), mode);
  else round_at(x, (int)MIN((long)x->point + (long)MIN(self.maximumFractionDigits, 1000ul), 2000L), mode);
}

- (NSString *)apx_plain:(Digits *)x point:(NSString *)point group:(NSString *)group {
  APXBuf b = {0};
  int whole = MAX(x->point, 0), minInt = (int)MIN(self.minimumIntegerDigits, 300ul);
  long maxInt = self.maximumIntegerDigits;
  int least, most = MAX(x->n - x->point, 0);  // fraction digits
  if (self.usesSignificantDigits) {
    least = (int)MAX(0, (long)MIN(self.minimumSignificantDigits, 300ul) - (x->n ? x->point : 1));
    minInt = MAX(minInt, 1);
  } else {
    least = (int)MIN(self.minimumFractionDigits, 300ul);
  }
  int fraction = MAX(most, least);
  if (_loc >> 16 && !fraction && whole < 18) {
    long v = 0;
    for (int i = 0; i < whole; i++) v = v * 10 + (i < x->n ? x->d[i] - '0' : 0);
    NSString *letters = APXLetterNumber(_loc, v);
    if (letters) return letters;
  }
  int shown = MAX(whole, minInt);
  if (!shown && !fraction) shown = 1;
  if (whole > maxInt) shown = (int)maxInt;
  int size = self.usesGroupingSeparator ? (int)self.groupingSize : 0, size2 = (int)self.secondaryGroupingSize ?: size;
  unichar zero = APXZeroDigit(_loc);
  const char *least_grouped = APXLoc(_loc, "n.mgd");
  if (size && shown < size + (least_grouped ? atoi(least_grouped) : 1)) size = 0;
  for (int i = shown; i > 0; i--) {  // the digit with weight 10^(i-1)
    int k = x->point - i;
    APXBufChar(&b, k < 0 || k >= x->n ? zero : zero + x->d[k] - '0');
    if (size && i > size && (i - 1 - size) % size2 == 0 && i - 1 >= size) APXBufStr(&b, group);
  }
  if (fraction || self.alwaysShowsDecimalSeparator) APXBufStr(&b, point);
  for (int i = 0; i < fraction; i++) {
    int k = x->point + i;
    APXBufChar(&b, k < 0 || k >= x->n ? zero : zero + x->d[k] - '0');
  }
  return APXBufString(&b);
}

- (NSString *)apx_scientific:(Digits *)x point:(NSString *)point {
  Digits m = *x;
  int exponent = x->n ? x->point - 1 : 0;
  m.point = x->n ? 1 : 0;
  int whole = MAX((int)self.minimumIntegerDigits, 1);
  if (whole > 1 && x->n) m.point = whole, exponent -= whole - 1;
  NSNumberFormatterRoundingMode mode = self.roundingMode;
  int before = m.point;
  round_at(&m,
           self.usesSignificantDigits ? (int)self.maximumSignificantDigits
                                      : (int)MIN((long)m.point + (long)MIN(self.maximumFractionDigits, 1000ul), 2000L),
           mode);
  if (m.n && m.point > before) m.point--, exponent++;
  NSString *mantissa = [self apx_plain:&m point:point group:@""];
  NSString *power = [NSString stringWithFormat:@"%0*d", MAX(_plus.minExponent, 1), abs(exponent)];
  return [NSString stringWithFormat:@"%@%@%@%@", mantissa, self.exponentSymbol, exponent < 0 ? self.minusSign : @"",
                                    APXLocalDigits(_loc, power)];
}

- (NSString *)stringFromNumber:(NSNumber *)number {
  HOLD;
  if (!number) return _text[tNil] ?: @"";
  [self apx_prepare];
  double value = number.doubleValue;
  if (value != value) return self.notANumberSymbol;
  if (isinf(value)) return value > 0 ? self.positiveInfinitySymbol : self.negativeInfinitySymbol;
  if (value == 0 && _text[tZero]) return _text[tZero];
  if (_style == NSNumberFormatterSpellOutStyle || _style == NSNumberFormatterOrdinalStyle) {
    NSString *s = APXSpell(_loc, _style == NSNumberFormatterSpellOutStyle ? "R.s" : "R.o", number);
    if (s) return _formattingContext == NSFormattingContextBeginningOfSentence ? APXCapitalizeFirst(s) : s;
    APXGap(self, _cmd, "number spelling for this language");
  }
  Digits x = digits_of(number);
  if (value == 0) x.negative = signbit(value) != 0;
  NSNumber *multiplier = _multiplier;
  int factor = _plus.multiplier;
  if (multiplier) {
    double m = multiplier.doubleValue;
    factor = m == 100 ? 100 : m == 1000 ? 1000 : 1;
    if (factor == 1 && m != 1)
      x = [number isKindOfClass:[NSDecimalNumber class]]
              ? read_digits(
                    [(NSDecimalNumber *)number
                        decimalNumberByMultiplyingBy:[NSDecimalNumber decimalNumberWithDecimal:multiplier.decimalValue]]
                        .stringValue.UTF8String)
              : digits_of(@(value * m));
  }
  if (x.n) x.point += factor == 100 ? 2 : factor == 1000 ? 3 : 0;
  BOOL currency = CURRENCY_STYLE(_style) || [_text[tPositiveFormat] rangeOfString:@"¤"].length;
  NSString *point = currency ? self.currencyDecimalSeparator : self.decimalSeparator;
  NSString *body;
  if (_plus.scientific) {
    body = [self apx_scientific:&x point:point];
  } else {
    [self apx_round:&x];
    body = [self apx_plain:&x point:point group:currency ? self.currencyGroupingSeparator : self.groupingSeparator];
  }
  NSString *prefix = x.negative ? self.negativePrefix : self.positivePrefix;
  NSString *suffix = x.negative ? self.negativeSuffix : self.positiveSuffix;
  if (_style == NSNumberFormatterCurrencyPluralStyle && !_text[tPositiveFormat]) {
    char name[128], category[16];
    int c = APXPluralOfFormatted(_loc, fabs(value), body, point);
    const char *forms = APXLocF(_loc, "c.n.%s", self.currencyCode.UTF8String),
               *unit = APXPluralForm(forms, c, 0, name, sizeof name);
    snprintf(category, sizeof category, "n.ucp.%s", APXPluralNames[c]);
    const char *pattern = APXLoc(_loc, category) ?: APXLoc(_loc, "n.ucp.other");
    body = APXPattern(pattern, body, unit ? [NSString stringWithUTF8String:unit] : self.currencyCode);
    prefix = x.negative ? self.minusSign : @"", suffix = @"";
  }
  NSUInteger width = self.formatWidth, length = prefix.length + body.length + suffix.length;
  if (width > length) {
    NSString *pad = [@"" stringByPaddingToLength:width - length
                                      withString:self.paddingCharacter.length ? self.paddingCharacter : @" "
                                 startingAtIndex:0];
    switch (self.paddingPosition) {
      case NSNumberFormatterPadBeforePrefix: prefix = [pad stringByAppendingString:prefix]; break;
      case NSNumberFormatterPadAfterPrefix: prefix = [prefix stringByAppendingString:pad]; break;
      case NSNumberFormatterPadBeforeSuffix: suffix = [pad stringByAppendingString:suffix]; break;
      case NSNumberFormatterPadAfterSuffix: suffix = [suffix stringByAppendingString:pad]; break;
    }
  }
  return prefix.length || suffix.length ? [NSString stringWithFormat:@"%@%@%@", prefix, body, suffix] : body;
}
+ (NSString *)localizedStringFromNumber:(NSNumber *)number numberStyle:(NSNumberFormatterStyle)style {
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = style;
  return [f stringFromNumber:number];
}
- (NSString *)stringForObjectValue:(id)object {
  HOLD;
  if (!object) return _text[tNil] ?: @"";
  return [object isKindOfClass:[NSNumber class]] ? [self stringFromNumber:object] : nil;
}
- (NSString *)editingStringForObjectValue:(id)object { return [self stringForObjectValue:object]; }

// ---- Parsing ----
static BOOL is_space(unichar c) { return APXIsWhitespace(c, NO); }
static BOOL is_mark(unichar c) { return c == 0x200e || c == 0x200f || c == 0x61c; }  // of direction: nobody types them
static BOOL digit_at(const APXStr *s, NSUInteger i) { return i < s->n && APXDigitValue(APXAt(s, i)) >= 0; }
// Length of text at i, spaces of any kind being alike and marks of direction left out; -1 when it is not there.
static long match(const APXStr *s, NSUInteger i, NSString *text) {
  if (!text.length) return 0;
  APXStr t = APXStrOpen(text);
  NSUInteger k = 0, j = i;
  for (;; k++, j++) {
    while (k < t.n && is_mark(APXAt(&t, k))) k++;
    while (j < s->n && is_mark(APXAt(s, j))) j++;
    if (k >= t.n || j >= s->n) break;
    unichar a = APXAt(&t, k), b = APXAt(s, j);
    BOOL dashes = (a == '-' || a == 0x2212) && (b == '-' || b == 0x2212);
    if (a != b && !dashes && !(is_space(a) && is_space(b))) break;
  }
  long r = k >= t.n ? (long)(j - i) : -1;
  APXStrClose(&t);
  return r;
}

- (NSNumber *)apx_numberFrom:(const APXStr *)s range:(NSRange *)used {
  HOLD;
  [self apx_prepare];
  NSUInteger i = used->location;
  while (i < s->n && is_space(APXAt(s, i))) i++;
  BOOL negative = NO, currency = CURRENCY_STYLE(_style);
  NSString *plus = self.positivePrefix, *minus = self.negativePrefix, *suffix = self.positiveSuffix;
  if (match(s, i, self.notANumberSymbol) > 0) {
    used->length = i + self.notANumberSymbol.length - used->location;
    return @(NAN);
  }
  long a = match(s, i, minus), b = match(s, i, plus);
  if (a > 0 && a >= b) {
    negative = YES, suffix = self.negativeSuffix, i += a;
  } else if (b >= 0) {
    i += b;
  } else if (_lenient) {
    a = match(s, i, self.minusSign);
    if (a > 0) negative = YES, i += a;
    b = match(s, i, self.currencySymbol);
    if (b > 0) i += b;
    while (i < s->n && is_space(APXAt(s, i))) i++;
  } else {
    return nil;
  }
  long inf = match(s, i, [self apx_symbol:"n.inf"]);
  if (inf > 0) {
    used->length = i + inf - used->location;
    return @(negative ? -INFINITY : INFINITY);
  }
  NSString *point = currency ? self.currencyDecimalSeparator : self.decimalSeparator;
  NSString *group = currency ? self.currencyGroupingSeparator : self.groupingSeparator;
  BOOL grouping = self.usesGroupingSeparator || _lenient, fraction = NO, any = NO;
  char text[400];
  int n = 0;
  if (negative) text[n++] = '-';
  for (; i < s->n && n < 380;) {
    uint32_t c = APXAt(s, i);
    int digit = APXDigitValue(c);
    if (digit >= 0) {
      text[n++] = (char)('0' + digit), any = YES, i++;
      continue;
    }
    long k;
    if (!fraction && (k = match(s, i, point)) > 0) {
      text[n++] = '.', fraction = YES, i += k;
      continue;
    }
    // A separator counts only between digits.
    if (grouping && !fraction && any && (k = match(s, i, group)) > 0 && digit_at(s, i + k)) {
      i += k;
      continue;
    }
    if (any && (c == 'E' || c == 'e') && i + 1 < s->n) {
      NSUInteger j = i + 1;
      int sign = 0;
      if (APXAt(s, j) == '-' || APXAt(s, j) == 0x2212) sign = -1, j++;
      else if (APXAt(s, j) == '+') sign = 1, j++;
      if (j < s->n && isdigit(MIN(APXAt(s, j), 127))) {
        text[n++] = 'e';
        if (sign < 0) text[n++] = '-';
        while (j < s->n && n < 390 && isdigit(MIN(APXAt(s, j), 127))) text[n++] = (char)APXAt(s, j++);
        i = j;
      }
    }
    break;
  }
  if (!any) return nil;
  text[n] = 0;
  long k = match(s, i, suffix);
  if (k >= 0) i += k;
  else if (!_lenient) return nil;
  used->length = i - used->location;
  if (_generatesDecimalNumbers) {
    NSDecimalNumber *d = [NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:text]];
    double m = self.multiplier ? self.multiplier.doubleValue : 1;
    if (m == 100) return [d decimalNumberByMultiplyingByPowerOf10:-2];
    return m == 1 || m == 0
               ? d
               : [d decimalNumberByDividingBy:[NSDecimalNumber decimalNumberWithDecimal:self.multiplier.decimalValue]];
  }
  double m = self.multiplier ? self.multiplier.doubleValue : 1;
  if (m == 1 && !strpbrk(text, ".e") && strlen(text) < 19) return @(atoll(text));
  double v = strtod(text, NULL);
  if (m != 1 && m != 0) v /= m;
  if (v == trunc(v) && fabs(v) < 9e15) return @((long long)v);
  return @(v);
}

- (BOOL)apx_accepts:(NSNumber *)n error:(NSString **)error {
  if (!_allowsFloats && n.doubleValue != trunc(n.doubleValue))
    return *error = @"Floating point values are not allowed.", NO;
  if (_minimum && [n compare:_minimum] == NSOrderedAscending) return *error = @"The value is too small.", NO;
  if (_maximum && [n compare:_maximum] == NSOrderedDescending) return *error = @"The value is too large.", NO;
  return YES;
}
- (NSNumber *)numberFromString:(NSString *)string {
  id n = nil;
  return [self getObjectValue:&n forString:string errorDescription:NULL] ? n : nil;
}
- (BOOL)getObjectValue:(id *)object forString:(NSString *)string errorDescription:(NSString **)error {
  HOLD;
  NSNumber *n = nil;
  NSString *why = [NSString stringWithFormat:@"The value “%@” is invalid.", string];
  if (string.length) {
    if (_style == NSNumberFormatterSpellOutStyle || _style == NSNumberFormatterOrdinalStyle) {
      APXGap(self, _cmd, "reading spelled-out numbers");
    } else if (_text[tNil] && [string isEqualToString:_text[tNil]]) {
      if (object) *object = nil;
      return YES;
    } else if (_text[tZero] && [string isEqualToString:_text[tZero]]) {
      n = @0;
    } else {
      APXStr s = APXStrOpen(string);
      NSRange used = NSMakeRange(0, s.n);
      n = [self apx_numberFrom:&s range:&used];
      NSUInteger end = NSMaxRange(used);
      while (_lenient && end < s.n && is_space(APXAt(&s, end))) end++;
      if (end < s.n) n = nil;
      APXStrClose(&s);
    }
  }
  if (n && ![self apx_accepts:n error:&why]) n = nil;
  if (n && object) *object = n;
  if (!n && error) *error = why;
  return n != nil;
}
- (BOOL)getObjectValue:(id *)object forString:(NSString *)string range:(NSRange *)range error:(NSError **)error {
  HOLD;
  APXStr s = APXStrOpen(string);
  NSRange used = range ? *range : NSMakeRange(0, s.n);
  NSUInteger whole = s.n;
  s.n = MIN(s.n, NSMaxRange(used));
  NSNumber *n = [self apx_numberFrom:&s range:&used];
  s.n = whole;
  APXStrClose(&s);
  NSString *why = [NSString stringWithFormat:@"The value “%@” is invalid.", string];
  if (!n || ![self apx_accepts:n error:&why]) {
    if (error) *error = APXCocoaError(NSFormattingError, why);
    return NO;
  }
  if (range) *range = used;
  if (object) *object = n;
  return YES;
}
@end

int APXPluralOfFormatted(int loc, double v, NSString *text, NSString *point) {
  // The operands come from the digits shown: "1.0" is not "1".
  NSRange at = point.length ? [text rangeOfString:point] : NSMakeRange(NSNotFound, 0);
  long f = 0, t = 0, whole = 0;
  int visible = 0, trimmed = 0;
  for (NSUInteger i = 0; i < (at.length ? at.location : text.length); i++) {
    int digit = APXDigitValue([text characterAtIndex:i]);
    if (digit >= 0) whole = (whole * 10 + digit) % 1000000000000000L;
  }
  double scale = 1, shown = whole;
  for (NSUInteger i = NSMaxRange(at); at.length && i < text.length && visible < 15; i++) {
    int digit = APXDigitValue([text characterAtIndex:i]);
    if (digit < 0) break;
    f = f * 10 + digit, visible++, scale /= 10;
    if (digit) t = f, trimmed = visible;
  }
  shown += f * scale;
  return apx_plural_cardinal(APXPluralLang(loc), shown, whole, visible, trimmed, f, t);
}
