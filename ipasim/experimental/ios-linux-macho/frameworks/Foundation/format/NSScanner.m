#import "Format_Private.h"

@implementation NSScanner {
  NSString *_string;
  APXStr _s;  // open as long as the scanner lives
  NSUInteger _at;
  NSCharacterSet *_skip;
  BOOL _caseSensitive, _ownSkip;
  id _locale;
}
+ (instancetype)scannerWithString:(NSString *)string { return [[self alloc] initWithString:string]; }
+ (id)localizedScannerWithString:(NSString *)string {
  NSScanner *s = [self scannerWithString:string];
  s.locale = NSLocale.currentLocale;
  return s;
}
- (instancetype)initWithString:(NSString *)string {
  if (!string) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  if (!(self = [super init])) return nil;
  _string = [string copy];
  _s = APXStrOpen(_string);
  return self;
}
- (instancetype)init { return [self initWithString:@""]; }
- (void)dealloc { APXStrClose(&_s); }
- (id)copyWithZone:(NSZone *)zone {
  NSScanner *s = [[[self class] alloc] initWithString:_string];
  s->_at = _at, s->_skip = _skip, s->_ownSkip = _ownSkip, s->_caseSensitive = _caseSensitive, s->_locale = _locale;
  return s;
}
- (NSString *)string { return _string; }
- (NSUInteger)scanLocation { return _at; }
- (void)setScanLocation:(NSUInteger)at {
  if (at > _s.n) APXRaise(NSRangeException, @"*** %@: Range or index out of bounds", APXMethodName(self, _cmd));
  _at = at;
}
- (NSCharacterSet *)charactersToBeSkipped { return _ownSkip ? _skip : NSCharacterSet.whitespaceAndNewlineCharacterSet; }
- (void)setCharactersToBeSkipped:(NSCharacterSet *)set { _skip = [set copy], _ownSkip = YES; }
- (BOOL)caseSensitive { return _caseSensitive; }
- (void)setCaseSensitive:(BOOL)c { _caseSensitive = c; }
- (id)locale { return _locale; }
- (void)setLocale:(id)locale { _locale = locale; }

static BOOL member(NSCharacterSet *set, const APXStr *s, NSUInteger i, NSUInteger *units) {
  return [set longCharacterIsMember:APXCodePointAt(s, i, units)];
}
// Where scanning starts: past the characters to skip.
static NSUInteger skipped(NSScanner *self) {
  NSUInteger i = self->_at;
  if (!self->_ownSkip) {
    while (i < self->_s.n && APXIsWhitespace(APXAt(&self->_s, i), YES)) i++;
    return i;
  }
  NSUInteger units;
  while (self->_skip && i < self->_s.n && member(self->_skip, &self->_s, i, &units)) i += units;
  return i;
}
- (BOOL)isAtEnd { return skipped(self) >= _s.n; }

// ---- Numbers ----
static int digit(unichar c, int base) {
  int d = c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' && c < 128 ? (c | 32) - 'a' + 10 : 99;
  return d < base ? d : -1;
}
// The digits at i; NO when there are none. Too large a number stops at the largest.
static BOOL digits(const APXStr *s, NSUInteger *at, int base, unsigned long long *value) {
  NSUInteger i = *at;
  unsigned long long v = 0;
  for (int d; i < s->n && (d = digit(APXAt(s, i), base)) >= 0; i++)
    if (__builtin_mul_overflow(v, base, &v) || __builtin_add_overflow(v, d, &v)) v = ULLONG_MAX;
  if (i == *at) return NO;
  *at = i, *value = v;
  return YES;
}
static BOOL sign(const APXStr *s, NSUInteger *at) {
  unichar c = *at < s->n ? APXAt(s, *at) : 0;
  if (c == '-' || c == '+') ++*at;
  return c == '-';
}
- (BOOL)scanLongLong:(long long *)result {
  NSUInteger i = skipped(self);
  BOOL negative = sign(&_s, &i);
  unsigned long long v;
  if (!digits(&_s, &i, 10, &v)) return NO;
  _at = i;
  if (result)
    *result = negative ? (v > LLONG_MAX ? LLONG_MIN : -(long long)v) : (long long)MIN(v, (unsigned long long)LLONG_MAX);
  return YES;
}
- (BOOL)scanInteger:(NSInteger *)result {
  long long v;
  if (![self scanLongLong:&v]) return NO;
  if (result) *result = v;
  return YES;
}
- (BOOL)scanInt:(int *)result {
  long long v;
  if (![self scanLongLong:&v]) return NO;
  if (result) *result = (int)MAX(MIN(v, INT_MAX), INT_MIN);
  return YES;
}
- (BOOL)scanUnsignedLongLong:(unsigned long long *)result {
  NSUInteger i = skipped(self);
  BOOL negative = sign(&_s, &i);
  unsigned long long v;
  if (!digits(&_s, &i, 10, &v)) return NO;
  _at = i;
  if (result) *result = negative ? -v : v;
  return YES;
}
- (BOOL)scanHexLongLong:(unsigned long long *)result {
  NSUInteger i = skipped(self);
  if (i + 2 < _s.n && APXAt(&_s, i) == '0' && (APXAt(&_s, i + 1) | 32) == 'x' && digit(APXAt(&_s, i + 2), 16) >= 0)
    i += 2;
  unsigned long long v;
  if (!digits(&_s, &i, 16, &v)) return NO;
  _at = i;
  if (result) *result = v;
  return YES;
}
- (BOOL)scanHexInt:(unsigned *)result {
  unsigned long long v;
  if (![self scanHexLongLong:&v]) return NO;
  if (result) *result = (unsigned)MIN(v, UINT_MAX);
  return YES;
}

// The text of a decimal number with a point for the locale's separator; its end in *at. Empty when there is none.
- (int)apx_number:(char *)text size:(int)size at:(NSUInteger *)at {
  NSString *point = !_locale ? @"." : [_locale isKindOfClass:[NSLocale class]] ? [_locale decimalSeparator]
                    : [_locale isKindOfClass:[NSDictionary class]] ? _locale[@"NSDecimalSeparator"] ?: @"." : @".";
  unichar separator = point.length ? [point characterAtIndex:0] : '.';
  NSUInteger i = skipped(self);
  int n = 0, count = 0;
#define TAKE() ({ if (n < size - 1) text[n++] = (char)APXAt(&_s, i); i++; count++; })
  if (sign(&_s, &i)) text[n++] = '-';
  while (i < _s.n && digit(APXAt(&_s, i), 10) >= 0) TAKE();
  if (i < _s.n && APXAt(&_s, i) == separator && (count || (i + 1 < _s.n && digit(APXAt(&_s, i + 1), 10) >= 0))) {
    if (n < size - 1) text[n++] = '.';
    i++;
    while (i < _s.n && digit(APXAt(&_s, i), 10) >= 0) TAKE();
  }
  if (!count) return 0;
  if (i < _s.n && (APXAt(&_s, i) | 32) == 'e') {
    NSUInteger j = i + 1;
    BOOL negative = sign(&_s, &j);
    unsigned long long e;
    if (digits(&_s, &j, 10, &e)) {
      n += snprintf(text + n, size - n, "e%s%d", negative ? "-" : "", (int)MIN(e, 99999ull));
      i = j;
    }
  }
  text[MIN(n, size - 1)] = 0;
  *at = i;
  return n;
}
- (BOOL)scanDouble:(double *)result {
  char text[512];
  NSUInteger at;
  if (![self apx_number:text size:sizeof text at:&at]) return NO;
  _at = at;
  if (result) *result = strtod(text, NULL);
  return YES;
}
- (BOOL)scanFloat:(float *)result {
  double v;
  if (![self scanDouble:&v]) return NO;
  if (result) *result = v > FLT_MAX ? FLT_MAX : v < -FLT_MAX ? -FLT_MAX : (float)v;
  return YES;
}
- (BOOL)scanDecimal:(NSDecimal *)result {
  char text[512];
  NSUInteger at;
  if (![self apx_number:text size:sizeof text at:&at]) return NO;
  _at = at;
  if (result) *result = [NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:text]].decimalValue;
  return YES;
}
- (BOOL)scanHexDouble:(double *)result {
  NSUInteger i = skipped(self);
  char text[64];
  int n = 0;
  for (NSUInteger j = i; j < _s.n && n < 63 && APXAt(&_s, j) < 128; j++) text[n++] = (char)APXAt(&_s, j);
  text[n] = 0;
  char *digits = text + (*text == '-' || *text == '+'), *end;
  if (digits[0] != '0' || (digits[1] | 32) != 'x') return NO;
  double v = strtod(text, &end);
  if (end <= digits + 2) return NO;
  _at = i + (end - text);
  if (result) *result = v;
  return YES;
}
- (BOOL)scanHexFloat:(float *)result {
  double v;
  if (![self scanHexDouble:&v]) return NO;
  if (result) *result = (float)v;
  return YES;
}

// ---- Text ----
- (BOOL)apx_take:(NSUInteger)from to:(NSUInteger)to into:(NSString **)result {
  if (to <= from) return NO;
  _at = to;
  if (result) *result = [_string substringWithRange:NSMakeRange(from, to - from)];
  return YES;
}
- (BOOL)scanString:(NSString *)string intoString:(NSString **)result {
  NSUInteger i = skipped(self), n = string.length;
  if (!n || n > _s.n - i) return NO;
  NSRange found = [_string rangeOfString:string
                                 options:NSAnchoredSearch | (_caseSensitive ? 0 : NSCaseInsensitiveSearch)
                                   range:NSMakeRange(i, _s.n - i)];
  return found.length && [self apx_take:i to:NSMaxRange(found) into:result];
}
- (BOOL)scanUpToString:(NSString *)string intoString:(NSString **)result {
  NSUInteger i = skipped(self);
  if (i >= _s.n) return NO;
  NSRange found = [_string rangeOfString:string ?: @"" options:_caseSensitive ? 0 : NSCaseInsensitiveSearch
                                   range:NSMakeRange(i, _s.n - i)];
  return [self apx_take:i to:found.length ? found.location : _s.n into:result];
}
- (BOOL)scanCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result {
  NSUInteger from = skipped(self), i = from;
  NSUInteger units;
  while (i < _s.n && member(set, &_s, i, &units)) i += units;
  return [self apx_take:from to:i into:result];
}
- (BOOL)scanUpToCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result {
  NSUInteger from = skipped(self), i = from;
  NSUInteger units;
  while (i < _s.n && !member(set, &_s, i, &units)) i += units;
  return [self apx_take:from to:i into:result];
}
@end
