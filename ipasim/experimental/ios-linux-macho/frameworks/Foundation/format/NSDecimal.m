// NSDecimal: sign * mantissa (128 bits) * 10^exponent (-128...127).
#import "Foundation/Foundation_Private.h"

NSExceptionName const NSDecimalNumberExactnessException = @"NSDecimalNumberExactnessException",
                      NSDecimalNumberOverflowException = @"NSDecimalNumberOverflowException",
                      NSDecimalNumberUnderflowException = @"NSDecimalNumberUnderflowException",
                      NSDecimalNumberDivideByZeroException = @"NSDecimalNumberDivideByZeroException";

// ---- Integers of up to 512 bits ----
#define W 16
typedef struct { uint32_t w[W]; int n; } Big;  // little-endian; n = words in use

static void big_trim(Big *b) {
  while (b->n && !b->w[b->n - 1]) b->n--;
}
static Big big_from(const NSDecimal *d) {
  Big b = {{0}, 0};
  for (unsigned i = 0; i < d->_length; i++) b.w[i / 2] |= (uint32_t)d->_mantissa[i] << (i % 2 * 16);
  b.n = (d->_length + 1) / 2;
  big_trim(&b);
  return b;
}
static void big_mul_small(Big *b, uint32_t m, uint32_t add) {
  uint64_t carry = add;
  for (int i = 0; i < b->n; i++) {
    carry += (uint64_t)b->w[i] * m;
    b->w[i] = (uint32_t)carry;
    carry >>= 32;
  }
  if (carry && b->n < W) b->w[b->n++] = (uint32_t)carry;
}
static uint32_t big_div_small(Big *b, uint32_t m) {
  uint64_t rem = 0;
  for (int i = b->n - 1; i >= 0; i--) {
    rem = rem << 32 | b->w[i];
    b->w[i] = (uint32_t)(rem / m);
    rem %= m;
  }
  big_trim(b);
  return (uint32_t)rem;
}
static int big_compare(const Big *a, const Big *b) {
  if (a->n != b->n) return a->n < b->n ? -1 : 1;
  for (int i = a->n - 1; i >= 0; i--)
    if (a->w[i] != b->w[i]) return a->w[i] < b->w[i] ? -1 : 1;
  return 0;
}
static void big_add(Big *a, const Big *b) {
  uint64_t carry = 0;
  int n = MAX(a->n, b->n);
  for (int i = 0; i < n || carry; i++) {
    if (i >= W) return;
    carry += (uint64_t)(i < a->n ? a->w[i] : 0) + (i < b->n ? b->w[i] : 0);
    a->w[i] = (uint32_t)carry;
    carry >>= 32;
    if (i >= a->n) a->n = i + 1;
  }
}
static void big_subtract(Big *a, const Big *b) {  // a >= b
  int64_t borrow = 0;
  for (int i = 0; i < a->n; i++) {
    borrow += (int64_t)a->w[i] - (i < b->n ? b->w[i] : 0);
    a->w[i] = (uint32_t)borrow;
    borrow >>= 32;
  }
  big_trim(a);
}
static Big big_multiply(const Big *a, const Big *b) {
  Big r = {{0}, 0};
  for (int i = 0; i < a->n; i++) {
    uint64_t carry = 0;
    for (int j = 0; j < b->n || carry; j++) {
      carry += r.w[i + j] + (j < b->n ? (uint64_t)a->w[i] * b->w[j] : 0);
      r.w[i + j] = (uint32_t)carry;
      carry >>= 32;
    }
  }
  r.n = MIN(a->n + b->n, W);
  big_trim(&r);
  return r;
}
// a becomes the remainder; returns the quotient.
static Big big_divide(Big *a, const Big *b) {
  Big q = {{0}, 0}, r = {{0}, 0};
  for (int i = a->n * 32 - 1; i >= 0; i--) {
    big_mul_small(&r, 2, a->w[i / 32] >> (i % 32) & 1);
    if (!r.n && (a->w[i / 32] >> (i % 32) & 1)) r.w[r.n++] = 1;
    if (big_compare(&r, b) >= 0) {
      big_subtract(&r, b);
      q.w[i / 32] |= 1u << (i % 32);
    }
  }
  q.n = a->n;
  big_trim(&q);
  *a = r;
  return q;
}

// ---- NSDecimal ----
static NSDecimal nan_decimal(void) { return (NSDecimal){._isNegative = 1}; }

// Whether dropping digits rounds the magnitude up: first dropped digit, whether something nonzero follows, last kept
// digit odd.
static BOOL rounds_up(NSRoundingMode mode, BOOL negative, uint32_t digit, BOOL more, BOOL odd) {
  switch (mode) {
    case NSRoundDown: return negative && (digit || more);
    case NSRoundUp: return !negative && (digit || more);
    case NSRoundBankers: return digit > 5 || (digit == 5 && (more || odd));
    default: return digit >= 5;
  }
}

// Stores sign * m * 10^exp (inexact: something nonzero was already cut below it), rounded to what fits.
static NSCalculationError store(NSDecimal *out, Big m, long exp, BOOL negative, BOOL inexact, NSRoundingMode mode) {
  uint32_t digit = 0;
  BOOL more = inexact, lost = inexact;
  while (m.n > 4 || (exp < -128 && m.n)) {
    more |= digit != 0;
    digit = big_div_small(&m, 10);
    lost |= digit != 0;
    exp++;
  }
  if (lost && rounds_up(mode, negative, digit, more, m.n && m.w[0] & 1)) {
    Big one = {{1}, 1};
    big_add(&m, &one);
    if (m.n > 4) big_div_small(&m, 10), exp++;
  }
  // Trailing zeros go into the exponent, and out of it when it is too large.
  while (m.n && exp < 127) {
    Big t = m;
    if (big_div_small(&t, 10)) break;
    m = t;
    exp++;
  }
  while (m.n && exp > 127) {
    big_mul_small(&m, 10, 0);
    exp--;
    if (m.n > 4) {
      *out = nan_decimal();
      return NSCalculationOverflow;
    }
  }
  NSDecimal d = {0};
  for (int i = 0; i < m.n * 2; i++) d._mantissa[i] = (unsigned short)(m.w[i / 2] >> (i % 2 * 16));
  unsigned length = m.n * 2;
  while (length && !d._mantissa[length - 1]) length--;
  d._length = length;
  d._exponent = length ? (int)exp : 0;
  d._isNegative = length && negative;
  d._isCompact = 1;
  *out = d;
  if (!m.n && lost) return NSCalculationUnderflow;
  return lost ? NSCalculationLossOfPrecision : NSCalculationNoError;
}

void NSDecimalCopy(NSDecimal *destination, const NSDecimal *source) { *destination = *source; }
void NSDecimalCompact(NSDecimal *number) {
  if (!NSDecimalIsNotANumber(number))
    store(number, big_from(number), number->_exponent, number->_isNegative, NO, NSRoundPlain);
}

// Brings both to the smaller exponent; what cannot be scaled up to it exactly (more than 512 bits) is cut instead.
static long align(Big *a, long ea, Big *b, long eb, BOOL *inexact) {
  if (!a->n) return eb;
  if (!b->n) return ea;
  Big *high = ea > eb ? a : b, *low = ea > eb ? b : a;
  long eh = MAX(ea, eb), el = MIN(ea, eb);
  while (eh > el && high->n < 8) big_mul_small(high, 10, 0), eh--;
  while (eh > el && low->n) *inexact |= big_div_small(low, 10) != 0, el++;
  return eh;
}

NSComparisonResult NSDecimalCompare(const NSDecimal *l, const NSDecimal *r) {
  BOOL ln = NSDecimalIsNotANumber(l), rn = NSDecimalIsNotANumber(r);
  if (ln || rn) return ln == rn ? NSOrderedSame : ln ? NSOrderedAscending : NSOrderedDescending;
  if (l->_isNegative != r->_isNegative) return l->_isNegative ? NSOrderedAscending : NSOrderedDescending;
  Big a = big_from(l), b = big_from(r);
  if (!a.n || !b.n) {
    int s = a.n ? 1 : b.n ? -1 : 0;
    return s * (l->_isNegative || r->_isNegative ? -1 : 1);
  }
  BOOL cut = NO;
  BOOL lowIsB = l->_exponent > r->_exponent;
  align(&a, l->_exponent, &b, r->_exponent, &cut);
  int c = big_compare(&a, &b);
  if (!c && cut) c = lowIsB ? -1 : 1;
  return l->_isNegative ? -c : c;
}

void NSDecimalRound(NSDecimal *result, const NSDecimal *number, NSInteger scale, NSRoundingMode mode) {
  if (scale == NSDecimalNoScale || NSDecimalIsNotANumber(number) || number->_exponent >= -scale) {
    *result = *number;
    return;
  }
  Big m = big_from(number);
  long exp = number->_exponent;
  uint32_t digit = 0;
  BOOL more = NO;
  for (; exp < -scale; exp++) {
    more |= digit != 0;
    digit = big_div_small(&m, 10);
    if (!m.n && !digit && exp < -scale - 1) {
      exp = -scale;
      break;
    }
  }
  if (rounds_up(mode, number->_isNegative, digit, more, m.n && m.w[0] & 1)) {
    Big one = {{1}, 1};
    big_add(&m, &one);
  }
  store(result, m, exp, number->_isNegative, NO, mode);
}

NSCalculationError NSDecimalNormalize(NSDecimal *a, NSDecimal *b, NSRoundingMode mode) {
  if (a->_exponent == b->_exponent) return NSCalculationNoError;
  NSDecimal *high = a->_exponent > b->_exponent ? a : b, *low = high == a ? b : a;
  Big m = big_from(high);
  long exp = high->_exponent;
  while (exp > low->_exponent && m.n) {
    Big t = m;
    big_mul_small(&t, 10, 0);
    if (t.n > 4) break;
    m = t;
    exp--;
  }
  NSCalculationError error = NSCalculationNoError;
  if (exp > low->_exponent) {
    NSDecimalRound(low, low, -exp, mode);
    error = NSCalculationLossOfPrecision;
  }
  for (int i = 0; i < 8; i++) high->_mantissa[i] = (unsigned short)(m.w[i / 2] >> (i % 2 * 16));
  high->_length = m.n * 2;
  while (high->_length && !high->_mantissa[high->_length - 1]) high->_length--;
  high->_exponent = (int)exp;
  high->_isCompact = 0;
  return error;
}

NSCalculationError NSDecimalAdd(NSDecimal *result, const NSDecimal *l, const NSDecimal *r, NSRoundingMode mode) {
  if (NSDecimalIsNotANumber(l) || NSDecimalIsNotANumber(r)) {
    *result = nan_decimal();
    return NSCalculationNoError;
  }
  Big a = big_from(l), b = big_from(r);
  BOOL na = l->_isNegative, nb = r->_isNegative, cut = NO;
  long exp = align(&a, l->_exponent, &b, r->_exponent, &cut);
  if (na == nb) {
    big_add(&a, &b);
  } else if (big_compare(&a, &b) >= 0) {
    big_subtract(&a, &b);
  } else {
    big_subtract(&b, &a);
    a = b;
    na = nb;
  }
  return store(result, a, exp, na, cut, mode);
}
NSCalculationError NSDecimalSubtract(NSDecimal *result, const NSDecimal *l, const NSDecimal *r, NSRoundingMode mode) {
  NSDecimal n = *r;
  if (n._length) n._isNegative = !n._isNegative;
  return NSDecimalAdd(result, l, &n, mode);
}
NSCalculationError NSDecimalMultiply(NSDecimal *result, const NSDecimal *l, const NSDecimal *r, NSRoundingMode mode) {
  if (NSDecimalIsNotANumber(l) || NSDecimalIsNotANumber(r)) {
    *result = nan_decimal();
    return NSCalculationNoError;
  }
  Big a = big_from(l), b = big_from(r);
  return store(result, big_multiply(&a, &b), (long)l->_exponent + r->_exponent, l->_isNegative != r->_isNegative, NO,
               mode);
}
NSCalculationError NSDecimalDivide(NSDecimal *result, const NSDecimal *l, const NSDecimal *r, NSRoundingMode mode) {
  if (NSDecimalIsNotANumber(l) || NSDecimalIsNotANumber(r)) {
    *result = nan_decimal();
    return NSCalculationNoError;
  }
  Big b = big_from(r), rest = big_from(l);
  if (!b.n) {
    *result = nan_decimal();
    return NSCalculationDivideByZero;
  }
  BOOL negative = l->_isNegative != r->_isNegative;
  long exp = (long)l->_exponent - r->_exponent;
  // 38 more digits than the integers have, the rest cut off: 2 / 3 ends in a 6 on iOS as well.
  for (int i = 0; i < 38; i++) big_mul_small(&rest, 10, 0);
  Big q = big_divide(&rest, &b);
  NSCalculationError e = store(result, q, exp - 38, negative, NO, mode);
  return e == NSCalculationNoError && rest.n ? NSCalculationLossOfPrecision : e;
}
NSCalculationError NSDecimalPower(NSDecimal *result, const NSDecimal *number, NSUInteger power, NSRoundingMode mode) {
  NSDecimal base = *number, r = {._length = 1, ._isCompact = 1, ._mantissa = {1}};
  NSCalculationError worst = NSCalculationNoError;
  if (NSDecimalIsNotANumber(number)) {
    *result = base;
    return worst;
  }
  for (;; ) {
    if (power & 1) worst = MAX(worst, NSDecimalMultiply(&r, &r, &base, mode));
    if (!(power >>= 1)) break;
    worst = MAX(worst, NSDecimalMultiply(&base, &base, &base, mode));
  }
  *result = r;
  return worst;
}
NSCalculationError NSDecimalMultiplyByPowerOf10(NSDecimal *result, const NSDecimal *number, short power,
                                                NSRoundingMode mode) {
  if (NSDecimalIsNotANumber(number)) {
    *result = *number;
    return NSCalculationNoError;
  }
  return store(result, big_from(number), (long)number->_exponent + power, number->_isNegative, NO, mode);
}

NSString *NSDecimalString(const NSDecimal *d, id locale) {
  if (NSDecimalIsNotANumber(d)) return @"NaN";
  char digits[48], out[200];
  int n = 0, m = 0;
  Big b = big_from(d);
  while (b.n) digits[n++] = '0' + big_div_small(&b, 10);
  if (!n) return @"0";
  NSString *point = @".";
  if ([locale isKindOfClass:[NSLocale class]]) point = [(NSLocale *)locale decimalSeparator];
  else if ([locale isKindOfClass:[NSDictionary class]]) point = locale[@"NSDecimalSeparator"] ?: @".";
  if (d->_isNegative) out[m++] = '-';
  int exp = d->_exponent, whole = n + exp;
  for (int i = 0; i < MAX(whole, 1); i++) out[m++] = whole <= 0 || i >= n ? '0' : digits[n - 1 - i];
  NSString *text = APXStringASCII(out, m);
  if (exp >= 0) return text;
  m = 0;
  for (int i = whole; i < n; i++) out[m++] = i < 0 ? '0' : digits[n - 1 - i];
  return [NSString stringWithFormat:@"%@%@%@", text, point, APXStringASCII(out, m)];
}

static NSDecimal decimal_with(unsigned long long mantissa, long exponent, BOOL negative) {
  Big b = {{(uint32_t)mantissa, (uint32_t)(mantissa >> 32)}, 2};
  big_trim(&b);
  NSDecimal d;
  store(&d, b, exponent, negative, NO, NSRoundPlain);
  return d;
}

// Scales the double into 64 bits by powers of ten, as Foundation does, so that 3.133 gives 3.132999999999999488 there
// too.
static NSDecimal decimal_from_double(double v) {
  if (v != v || isinf(v)) return nan_decimal();
  if (v == 0) return (NSDecimal){0};
  BOOL negative = v < 0;
  int exponent = 0;
  if (negative) v = -v;
  while (v < 18446744073709551615.0) v *= 10, exponent--;
  while (v > 18446744073709551614.0) v /= 10, exponent++;
  return decimal_with((unsigned long long)v, exponent, negative);
}

// The number at the start of s, or NaN.
static NSDecimal decimal_from_string(NSString *string, NSString *point) {
  APXStr s = APXStrOpen(string);
  NSUInteger i = 0, digits = 0;
  while (i < s.n && APXIsWhitespace(APXAt(&s, i), YES)) i++;
  BOOL negative = NO, fraction = NO, cut = NO;
  if (i < s.n && (APXAt(&s, i) == '-' || APXAt(&s, i) == '+')) negative = APXAt(&s, i++) == '-';
  unichar dot = point.length ? [point characterAtIndex:0] : '.';
  Big m = {{0}, 0};
  long exp = 0;
  for (; i < s.n; i++) {
    unichar c = APXAt(&s, i);
    if (c == dot && !fraction) {
      fraction = YES;
    } else if (c >= '0' && c <= '9') {
      digits++;
      if (m.n < 8) {
        if (m.n) big_mul_small(&m, 10, c - '0');
        else if (c != '0') m.w[0] = c - '0', m.n = 1;
        exp -= fraction;
      } else {
        cut |= c != '0';
        exp += !fraction;
      }
    } else {
      break;
    }
  }
  if (digits && i + 1 < s.n && (APXAt(&s, i) | 32) == 'e') {
    NSUInteger j = i + 1;
    BOOL minus = NO;
    if (APXAt(&s, j) == '-' || APXAt(&s, j) == '+') minus = APXAt(&s, j++) == '-';
    long e = 0;
    for (; j < s.n && APXAt(&s, j) >= '0' && APXAt(&s, j) <= '9'; j++) e = MIN(e * 10 + APXAt(&s, j) - '0', 100000);
    exp += minus ? -e : e;
  }
  APXStrClose(&s);
  if (!digits) return nan_decimal();
  NSDecimal d;
  store(&d, m, exp, negative, cut, NSRoundPlain);
  return d;
}

@implementation NSDecimalNumberHandler {
  NSRoundingMode _mode;
  short _scale;
  BOOL _exact, _overflow, _underflow, _zero;
}
+ (NSDecimalNumberHandler *)defaultDecimalNumberHandler {
  static NSDecimalNumberHandler *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [[NSDecimalNumberHandler alloc] initWithRoundingMode:NSRoundPlain
                                                            scale:NSDecimalNoScale
                                                 raiseOnExactness:NO
                                                  raiseOnOverflow:YES
                                                 raiseOnUnderflow:YES
                                              raiseOnDivideByZero:YES];
  });
  return shared;
}
- (instancetype)initWithRoundingMode:(NSRoundingMode)mode
                               scale:(short)scale
                    raiseOnExactness:(BOOL)exact
                     raiseOnOverflow:(BOOL)overflow
                    raiseOnUnderflow:(BOOL)underflow
                 raiseOnDivideByZero:(BOOL)divideByZero {
  if (!(self = [super init])) return nil;
  _mode = mode, _scale = scale, _exact = exact, _overflow = overflow, _underflow = underflow, _zero = divideByZero;
  return self;
}
+ (instancetype)decimalNumberHandlerWithRoundingMode:(NSRoundingMode)mode
                                               scale:(short)scale
                                    raiseOnExactness:(BOOL)exact
                                     raiseOnOverflow:(BOOL)overflow
                                    raiseOnUnderflow:(BOOL)underflow
                                 raiseOnDivideByZero:(BOOL)divideByZero {
  return [[self alloc] initWithRoundingMode:mode
                                      scale:scale
                           raiseOnExactness:exact
                            raiseOnOverflow:overflow
                           raiseOnUnderflow:underflow
                        raiseOnDivideByZero:divideByZero];
}
- (NSRoundingMode)roundingMode { return _mode; }
- (short)scale { return _scale; }
- (id)exceptionDuringOperation:(SEL)operation
                         error:(NSCalculationError)error
                   leftOperand:(id)left
                  rightOperand:(id)right {
  NSString *op = NSStringFromSelector(operation);
  switch (error) {
    case NSCalculationLossOfPrecision:
      if (_exact) APXRaise(NSDecimalNumberExactnessException, @"NSDecimalNumber exactness exception in %@", op);
      return nil;
    case NSCalculationUnderflow:
      if (_underflow) APXRaise(NSDecimalNumberUnderflowException, @"NSDecimalNumber underflow exception in %@", op);
      return NSDecimalNumber.zero;
    case NSCalculationOverflow:
      if (_overflow) APXRaise(NSDecimalNumberOverflowException, @"NSDecimalNumber overflow exception");
      return NSDecimalNumber.notANumber;
    case NSCalculationDivideByZero:
      if (_zero) APXRaise(NSDecimalNumberDivideByZeroException, @"NSDecimalNumber divide by zero exception");
      return NSDecimalNumber.notANumber;
    default: return nil;
  }
}
@end

static id<NSDecimalNumberBehaviors> default_behavior;

@implementation NSDecimalNumber {
  NSDecimal _d;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (id<NSDecimalNumberBehaviors>)defaultBehavior {
  return default_behavior ?: NSDecimalNumberHandler.defaultDecimalNumberHandler;
}
+ (void)setDefaultBehavior:(id<NSDecimalNumberBehaviors>)behavior { default_behavior = behavior; }

- (instancetype)init { return [self initWithDecimal:nan_decimal()]; }
- (instancetype)initWithDecimal:(NSDecimal)d {
  static NSDecimalNumber *none;
  static dispatch_once_t once;
  if ((self = [super init])) _d = d;
  if (!NSDecimalIsNotANumber(&d) || self.class != NSDecimalNumber.class) return self;
  dispatch_once(&once, ^{ none = self; });
  self = none;  // there is one, and apps compare with ==
  return self;
}
- (instancetype)initWithMantissa:(unsigned long long)mantissa exponent:(short)exponent isNegative:(BOOL)negative {
  return [self initWithDecimal:decimal_with(mantissa, exponent, negative)];
}
- (instancetype)initWithString:(NSString *)string { return [self initWithDecimal:decimal_from_string(string, @".")]; }
- (instancetype)initWithString:(NSString *)string locale:(id)locale {
  NSString *point = [locale isKindOfClass:[NSLocale class]] ? [(NSLocale *)locale decimalSeparator]
                    : [locale isKindOfClass:[NSDictionary class]] ? locale[@"NSDecimalSeparator"] : nil;
  return [self initWithDecimal:decimal_from_string(string, point ?: @".")];
}
// Archives of iOS have the fields that Swift's open-source Foundation writes too.
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ([coder containsValueForKey:@"NS.mantissa"]) {
    NSDecimal d = {0};
    NSData *mantissa = [coder decodeObjectOfClass:[NSData class] forKey:@"NS.mantissa"];
    d._exponent = [coder decodeIntForKey:@"NS.exponent"];
    d._length = MIN(MAX([coder decodeIntForKey:@"NS.length"], 0), 8);
    d._isNegative = [coder decodeBoolForKey:@"NS.negative"];
    for (NSUInteger i = 0; i < 8 && 2 * i + 1 < mantissa.length; i++) {
      const uint8_t *b = (const uint8_t *)mantissa.bytes + 2 * i;
      BOOL big = [coder decodeIntForKey:@"NS.mantissa.bo"] == NS_BigEndian;
      d._mantissa[i] = big ? b[0] << 8 | b[1] : b[1] << 8 | b[0];
    }
    NSDecimalCompact(&d);
    return [self initWithDecimal:d];
  }
  return [self initWithString:[coder decodeObjectOfClass:[NSString class] forKey:@"APXDecimal"]];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:NSDecimalString(&_d, nil) forKey:@"APXDecimal"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }

#define FROM_SIGNED(name, factory, type) \
  -(id)name : (type)v { \
    return [self initWithDecimal:decimal_with(v < 0 ? -(unsigned long long)v : (unsigned long long)v, 0, v < 0)]; \
  } \
  +(id)factory : (type)v { return [[self alloc] name:v]; }
#define FROM_UNSIGNED(name, factory, type) \
  -(id)name : (type)v { return [self initWithDecimal:decimal_with(v, 0, NO)]; } \
  +(id)factory : (type)v { return [[self alloc] name:v]; }
FROM_SIGNED(initWithChar, numberWithChar, char)
FROM_SIGNED(initWithShort, numberWithShort, short)
FROM_SIGNED(initWithInt, numberWithInt, int)
FROM_SIGNED(initWithLong, numberWithLong, long)
FROM_SIGNED(initWithLongLong, numberWithLongLong, long long)
FROM_SIGNED(initWithInteger, numberWithInteger, NSInteger)
FROM_UNSIGNED(initWithUnsignedChar, numberWithUnsignedChar, unsigned char)
FROM_UNSIGNED(initWithUnsignedShort, numberWithUnsignedShort, unsigned short)
FROM_UNSIGNED(initWithUnsignedInt, numberWithUnsignedInt, unsigned)
FROM_UNSIGNED(initWithUnsignedLong, numberWithUnsignedLong, unsigned long)
FROM_UNSIGNED(initWithUnsignedLongLong, numberWithUnsignedLongLong, unsigned long long)
FROM_UNSIGNED(initWithUnsignedInteger, numberWithUnsignedInteger, NSUInteger)
FROM_UNSIGNED(initWithBool, numberWithBool, BOOL)
- (id)initWithDouble:(double)v { return [self initWithDecimal:decimal_from_double(v)]; }
- (id)initWithFloat:(float)v { return [self initWithDecimal:decimal_from_double(v)]; }
+ (id)numberWithDouble:(double)v { return [[self alloc] initWithDouble:v]; }
+ (id)numberWithFloat:(float)v { return [[self alloc] initWithFloat:v]; }

+ (NSDecimalNumber *)decimalNumberWithMantissa:(unsigned long long)mantissa
                                      exponent:(short)exponent
                                    isNegative:(BOOL)negative {
  return [[self alloc] initWithMantissa:mantissa exponent:exponent isNegative:negative];
}
+ (NSDecimalNumber *)decimalNumberWithDecimal:(NSDecimal)d { return [[self alloc] initWithDecimal:d]; }
+ (NSDecimalNumber *)decimalNumberWithString:(NSString *)string { return [[self alloc] initWithString:string]; }
+ (NSDecimalNumber *)decimalNumberWithString:(NSString *)string locale:(id)locale {
  return [[self alloc] initWithString:string locale:locale];
}
+ (NSDecimalNumber *)zero { return [self decimalNumberWithDecimal:(NSDecimal){0}]; }
+ (NSDecimalNumber *)one { return [self decimalNumberWithMantissa:1 exponent:0 isNegative:NO]; }
+ (NSDecimalNumber *)notANumber { return [self decimalNumberWithDecimal:nan_decimal()]; }
static NSDecimal largest(BOOL negative) {
  NSDecimal d = {._exponent = 127, ._length = 8, ._isNegative = negative, ._isCompact = 1};
  memset(d._mantissa, 0xff, sizeof d._mantissa);
  return d;
}
+ (NSDecimalNumber *)maximumDecimalNumber { return [self decimalNumberWithDecimal:largest(NO)]; }
+ (NSDecimalNumber *)minimumDecimalNumber { return [self decimalNumberWithDecimal:largest(YES)]; }

- (NSDecimal)decimalValue { return _d; }
- (const char *)objCType { return "d"; }
- (void)getValue:(void *)value { *(double *)value = self.doubleValue; }
- (void)getValue:(void *)value size:(NSUInteger)size {
  double d = self.doubleValue;
  memcpy(value, &d, MIN(size, sizeof d));
}
- (double)doubleValue {
  if (NSDecimalIsNotANumber(&_d)) return NAN;
  return strtod(NSDecimalString(&_d, nil).UTF8String, NULL);
}
// The integer part, modulo 2^64.
- (unsigned long long)apx_integer {
  if (NSDecimalIsNotANumber(&_d)) return 0;
  NSDecimal whole = _d;
  whole._isNegative = 0;
  NSDecimalRound(&whole, &whole, 0, NSRoundDown);
  Big b = big_from(&whole);
  for (int e = whole._exponent; e > 0 && b.n < W - 1; e--) big_mul_small(&b, 10, 0);
  unsigned long long v = b.w[0] | (unsigned long long)b.w[1] << 32;
  return _d._isNegative ? -v : v;
}
- (float)floatValue { return (float)self.doubleValue; }
- (BOOL)boolValue { return _d._length != 0; }
#define INTEGER(name, type) -(type)name { return (type)self.apx_integer; }
INTEGER(charValue, char)
    INTEGER(unsignedCharValue, unsigned char) INTEGER(shortValue, short) INTEGER(unsignedShortValue, unsigned short)
        INTEGER(intValue, int) INTEGER(unsignedIntValue, unsigned) INTEGER(longValue, long)
            INTEGER(unsignedLongValue, unsigned long) INTEGER(longLongValue, long long)
                INTEGER(unsignedLongLongValue, unsigned long long) INTEGER(integerValue, NSInteger)
                    INTEGER(unsignedIntegerValue, NSUInteger)

    - (NSString *)stringValue {
  return NSDecimalString(&_d, nil);
}
- (NSString *)description { return NSDecimalString(&_d, nil); }
- (NSString *)descriptionWithLocale:(id)locale { return NSDecimalString(&_d, locale); }
- (NSComparisonResult)compare:(NSNumber *)other {
  if (!other) APXRaise(NSInvalidArgumentException, @"-[NSDecimalNumber compare:]: nil argument");
  NSDecimal o = other.decimalValue;
  return NSDecimalCompare(&_d, &o);
}
- (BOOL)isEqualToNumber:(NSNumber *)other { return other && [self compare:other] == NSOrderedSame; }
- (BOOL)isEqual:(id)object {
  return object == self || ([object isKindOfClass:[NSNumber class]] && [self compare:object] == NSOrderedSame);
}
- (NSUInteger)hash {
  double v = self.doubleValue;
  if (_d._exponent >= 0 && fabs(v) < 9e18) return @(self.longLongValue).hash;
  return @(v).hash;
}

static NSDecimalNumber *finish(NSDecimalNumber *self, SEL cmd, NSDecimal d, NSCalculationError error, id right,
                               id<NSDecimalNumberBehaviors> behavior) {
  short scale = [behavior scale];
  if (error != NSCalculationOverflow && error != NSCalculationDivideByZero && scale != NSDecimalNoScale) {
    NSDecimal before = d;
    NSDecimalRound(&d, &before, scale, [behavior roundingMode]);
    if (error == NSCalculationNoError && NSDecimalCompare(&d, &before) != NSOrderedSame)
      error = NSCalculationLossOfPrecision;
  }
  if (error != NSCalculationNoError) {
    id other = [behavior exceptionDuringOperation:cmd error:error leftOperand:self rightOperand:right];
    if (other) return other;
  }
  return [NSDecimalNumber decimalNumberWithDecimal:d];
}
#define BINARY(name, function) \
  -(NSDecimalNumber *)name : (NSDecimalNumber *)o { return [self name:o withBehavior:nil]; } \
  -(NSDecimalNumber *)name : (NSDecimalNumber *)o withBehavior : (id<NSDecimalNumberBehaviors>)behavior { \
    if (!behavior) behavior = NSDecimalNumber.defaultBehavior; \
    if (!o) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd)); \
    NSDecimal r, right = o.decimalValue; \
    NSCalculationError e = function(&r, &_d, &right, [behavior roundingMode]); \
    return finish(self, _cmd, r, e, o, behavior); \
  }
BINARY(decimalNumberByAdding, NSDecimalAdd)
BINARY(decimalNumberBySubtracting, NSDecimalSubtract)
BINARY(decimalNumberByMultiplyingBy, NSDecimalMultiply)
BINARY(decimalNumberByDividingBy, NSDecimalDivide)
- (NSDecimalNumber *)decimalNumberByRaisingToPower:(NSUInteger)power {
  return [self decimalNumberByRaisingToPower:power withBehavior:nil];
}
- (NSDecimalNumber *)decimalNumberByRaisingToPower:(NSUInteger)power
                                      withBehavior:(id<NSDecimalNumberBehaviors>)behavior {
  if (!behavior) behavior = NSDecimalNumber.defaultBehavior;
  NSDecimal r;
  NSCalculationError e = NSDecimalPower(&r, &_d, power, [behavior roundingMode]);
  return finish(self, _cmd, r, e, @(power), behavior);
}
- (NSDecimalNumber *)decimalNumberByMultiplyingByPowerOf10:(short)power {
  return [self decimalNumberByMultiplyingByPowerOf10:power withBehavior:nil];
}
- (NSDecimalNumber *)decimalNumberByMultiplyingByPowerOf10:(short)power
                                              withBehavior:(id<NSDecimalNumberBehaviors>)behavior {
  if (!behavior) behavior = NSDecimalNumber.defaultBehavior;
  NSDecimal r;
  NSCalculationError e = NSDecimalMultiplyByPowerOf10(&r, &_d, power, [behavior roundingMode]);
  return finish(self, _cmd, r, e, @(power), behavior);
}
- (NSDecimalNumber *)decimalNumberByRoundingAccordingToBehavior:(id<NSDecimalNumberBehaviors>)behavior {
  return finish(self, _cmd, _d, NSCalculationNoError, nil, behavior ?: NSDecimalNumber.defaultBehavior);
}
@end

@implementation NSNumber (NSDecimalNumberExtensions)
- (NSDecimal)decimalValue {
  long long i;
  unsigned long long u;
  double d;
  switch (APXNumberValue(self, &i, &u, &d)) {
    case 'q': return decimal_with(i < 0 ? -(unsigned long long)i : (unsigned long long)i, 0, i < 0);
    case 'Q': return decimal_with(u, 0, NO);
    default: return isinf(d) || d != d ? nan_decimal() : decimal_from_string(APXDoubleString(d), @".");
  }
}
@end
