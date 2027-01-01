// NSValue and NSNumber. APX_NO_ARC
#import "Foundation_Private.h"

// ---- NSValue ----
@interface NSConcreteValue : NSValue {
  char *_type;
  NSUInteger _size;
}
@end
@interface NSPlaceholderValue : NSValue
@end
extern const char placeholder_value_class[] __asm__("_OBJC_CLASS_$_NSPlaceholderValue");
static struct { const void *isa; } value_placeholder = {placeholder_value_class};
@implementation NSPlaceholderValue
+ (void)load { apx_class_set_immortal(self); }
- (id)initWithBytes:(const void *)bytes objCType:(const char *)type {
  return (id)[[NSValue valueWithBytes:bytes objCType:type] retain];
}
- (id)initWithCoder:(NSCoder *)c {
  APXGap(self, _cmd, "decoding an NSValue");
  return nil;
}
@end

@implementation NSConcreteValue
static NSConcreteValue *make_value(const void *bytes, const char *type) {
  NSUInteger size = APXTypeSize(type, NULL, NULL);
  NSConcreteValue *v = class_createInstance([NSConcreteValue class], size + strlen(type) + 1);
  v->_size = size;
  if (size) memcpy(apx_extra_bytes(v), bytes, size);
  v->_type = strcpy((char *)apx_extra_bytes(v) + size, type);
  return v;
}
- (const char *)objCType { return _type; }
- (void)getValue:(void *)out { memcpy(out, apx_extra_bytes(self), _size); }
- (void)getValue:(void *)out size:(NSUInteger)size {
  if (size != _size)
    APXRaise(NSInvalidArgumentException,
             @"Cannot get value with size %lu. The type encoded as %s is expected to be %lu bytes", (unsigned long)size,
             _type, (unsigned long)_size);
  memcpy(out, apx_extra_bytes(self), _size);
}
- (NSUInteger)hash {
  const uint8_t *p = apx_extra_bytes(self);
  NSUInteger h = _size;
  for (NSUInteger i = 0; i < _size; i++) h = h * 31 + p[i];
  return h;
}
- (NSString *)description {
  const uint8_t *p = apx_extra_bytes(self);
  const double *d = (const double *)p;
  if (!strncmp(_type, "{_NSRange=", 10))
    return [NSString stringWithFormat:@"NSRange: %@", NSStringFromRange([self rangeValue])];
  if (!strncmp(_type, "{CGPoint=", 9)) return [NSString stringWithFormat:@"NSPoint: {%.17g, %.17g}", d[0], d[1]];
  if (!strncmp(_type, "{CGSize=", 8)) return [NSString stringWithFormat:@"NSSize: {%.17g, %.17g}", d[0], d[1]];
  if (!strncmp(_type, "{CGRect=", 8))
    return [NSString stringWithFormat:@"NSRect: {{%.17g, %.17g}, {%.17g, %.17g}}", d[0], d[1], d[2], d[3]];
  NSMutableString *s = [NSMutableString stringWithFormat:@"{length = %lu, bytes = 0x", (unsigned long)_size];
  for (NSUInteger i = 0; i < _size; i++) [s appendFormat:@"%02x", p[i]];
  [s appendString:@"}"];
  return s;
}
@end

@implementation NSValue
+ (id)allocWithZone:(NSZone *)zone {
  return self == [NSValue class] ? (id)&value_placeholder : class_createInstance(self, 0);
}
- (id)initWithBytes:(const void *)bytes objCType:(const char *)type { return [super init]; }
- (const char *)objCType {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (void)getValue:(void *)out size:(NSUInteger)size { [self getValue:out]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (Class)classForCoder { return [NSValue class]; }
- (void)encodeWithCoder:(NSCoder *)c { APXGap(self, _cmd, "encoding an NSValue"); }
- (id)initWithCoder:(NSCoder *)c { return [super init]; }
- (BOOL)isEqual:(id)other {
  return self == other || ([other isKindOfClass:[NSValue class]] && [self isEqualToValue:other]);
}
@end
@implementation NSValue (NSValueCreation)
+ (NSValue *)valueWithBytes:(const void *)bytes objCType:(const char *)type {
  return [make_value(bytes, type) autorelease];
}
+ (NSValue *)value:(const void *)bytes withObjCType:(const char *)type { return [make_value(bytes, type) autorelease]; }
@end
@implementation NSValue (NSValueExtensionMethods)
- (void)getValue:(void *)out {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
+ (NSValue *)valueWithNonretainedObject:(id)o { return [self valueWithBytes:&o objCType:"^v"]; }
- (id)nonretainedObjectValue { return [self pointerValue]; }
+ (NSValue *)valueWithPointer:(const void *)p { return [self valueWithBytes:&p objCType:"^v"]; }
- (void *)pointerValue {
  void *p = NULL;
  if (APXTypeSize([self objCType], NULL, NULL) == sizeof p) [self getValue:&p];
  return p;
}
+ (NSValue *)valueWithRange:(NSRange)r { return [self valueWithBytes:&r objCType:@encode(NSRange)]; }
- (NSRange)rangeValue {
  NSRange r = {0, 0};
  if (APXTypeSize([self objCType], NULL, NULL) == sizeof r) [self getValue:&r];
  return r;
}
- (BOOL)isEqualToValue:(NSValue *)v {
  const char *a = [self objCType], *b = [v objCType];
  if (!v || strcmp(a, b)) return NO;
  NSUInteger size = APXTypeSize(a, NULL, NULL);
  uint8_t *x = calloc(2, size + 1);
  [self getValue:x];
  [v getValue:x + size];
  BOOL same = !memcmp(x, x + size, size);
  free(x);
  return same;
}
@end

// ---- Ranges ----
NSString *NSStringFromRange(NSRange r) {
  return [NSString stringWithFormat:@"{%lu, %lu}", (unsigned long)r.location, (unsigned long)r.length];
}
NSRange NSRangeFromString(NSString *s) {
  const char *p = [s UTF8String];
  NSUInteger v[2] = {0, 0};
  for (int i = 0; i < 2 && p; i++) {
    while (*p && !(*p >= '0' && *p <= '9')) p++;
    v[i] = strtoul(p, (char **)&p, 10);
  }
  return NSMakeRange(v[0], v[1]);
}
NSRange NSUnionRange(NSRange a, NSRange b) {
  NSUInteger lo = MIN(a.location, b.location);
  return NSMakeRange(lo, MAX(NSMaxRange(a), NSMaxRange(b)) - lo);
}
NSRange NSIntersectionRange(NSRange a, NSRange b) {
  NSUInteger lo = MAX(a.location, b.location), hi = MIN(NSMaxRange(a), NSMaxRange(b));
  return lo < hi ? NSMakeRange(lo, hi - lo) : NSMakeRange(0, 0);
}

// ---- NSNumber ----
// One layout for what this runtime makes: a type character and the value. The compiler's constants have their own.
@interface __NSCFNumber : NSNumber {
  @package
  char _type[8];
  union { long long i; unsigned long long u; double d; } _v;
}
@end
@interface __NSCFSmallNumber : __NSCFNumber  // the cached ones
@end
@interface NSPlaceholderNumber : NSNumber
@end
@interface NSConstantIntegerNumber : NSNumber {
  @package
  const char *_encoding;
  int64_t _value;
}
@end
@interface NSConstantFloatNumber : NSNumber {
  @package
  float _value;
}
@end
@interface NSConstantDoubleNumber : NSNumber {
  @package
  double _value;
}
@end
extern const char placeholder_number_class[] __asm__("_OBJC_CLASS_$_NSPlaceholderNumber");
extern const char number_class[] __asm__("_OBJC_CLASS_$___NSCFNumber");
extern const char small_class[] __asm__("_OBJC_CLASS_$___NSCFSmallNumber");
extern const char boolean_class[] __asm__("_OBJC_CLASS_$___NSCFBoolean");
extern const char const_integer_class[] __asm__("_OBJC_CLASS_$_NSConstantIntegerNumber");
extern const char const_float_class[] __asm__("_OBJC_CLASS_$_NSConstantFloatNumber");
extern const char const_double_class[] __asm__("_OBJC_CLASS_$_NSConstantDoubleNumber");
static struct { const void *isa; } number_placeholder = {placeholder_number_class};
struct bool_object { const void *isa; };
// clang refers to these by name for @YES and @NO.
struct bool_object __kCFBooleanTrue = {boolean_class}, __kCFBooleanFalse = {boolean_class};
const CFBooleanRef kCFBooleanTrue = (CFBooleanRef)&__kCFBooleanTrue, kCFBooleanFalse = (CFBooleanRef)&__kCFBooleanFalse;

BOOL APXIsBool(id n) { return n == (id)&__kCFBooleanTrue || n == (id)&__kCFBooleanFalse; }
typedef struct { long long i; unsigned long long u; double d; int kind; } Num;
// NSDecimalNumber, an app's subclass. Apple's "Subclassing Notes" of NSNumber: it has objCType, getValue: and the one accessor of
// that type, which all others are derived from (Kotlin's boxed numbers have no more than these). UNDOCUMENTED: one that leaves the
// accessor out is read with getValue:, and one that has neither raises, as NSValue's own getValue: does.
static BOOL has_own(NSNumber *n, SEL method) {
  return [n methodForSelector:method] != [NSNumber instanceMethodForSelector:method];
}
static Num read_subclass(NSNumber *n) {
  Num r = {.kind = 'q'};
  const char *type = [n objCType];
#define READ(field, ctype, accessor)                                                                            \
  {                                                                                                             \
    ctype v = 0;                                                                                                \
    if (has_own(n, @selector(accessor))) v = (ctype)[n accessor];                                               \
    else if (has_own(n, @selector(getValue:))) [n getValue:&v];                                                 \
    else APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(n, @selector(accessor))); \
    r.field = v;                                                                                                \
    break;                                                                                                      \
  }
  switch (type ? *type : 0) {
    case 'c': READ(i, char, charValue)
    case 'C': READ(i, unsigned char, unsignedCharValue)
    case 'B': READ(i, bool, boolValue)
    case 's': READ(i, short, shortValue)
    case 'S': READ(i, unsigned short, unsignedShortValue)
    case 'i': READ(i, int, intValue)
    case 'I': READ(i, unsigned, unsignedIntValue)
    case 'l': READ(i, int, longValue)  // 32 bits in an encoding, whatever `long` has
    case 'L': READ(i, unsigned, unsignedLongValue)
    case 'q': READ(i, long long, longLongValue)
    case 'Q': READ(u, unsigned long long, unsignedLongLongValue)
    case 'f': READ(d, float, floatValue)
    case 'd': READ(d, double, doubleValue)
    default: APXRaise(NSInvalidArgumentException, @"*** %@: %s is not the type of a number", APXMethodName(n, @selector(objCType)), type ?: "NULL");
  }
#undef READ
  if (*type == 'd' || *type == 'f') r.kind = 'd';
  else if (*type == 'Q' && r.u > LLONG_MAX) r.kind = 'Q';
  if (*type == 'Q') r.i = (long long)r.u;
  return r;
}
static Num read_number(NSNumber *n) {
  const void *isa = *(void **)n;
  Num r = {0};
  if (isa == number_class || isa == small_class) {
    __NSCFNumber *c = (__NSCFNumber *)n;
    char t = c->_type[0];
    r.kind = t == 'd' || t == 'f' ? 'd' : t == 'Q' ? 'Q' : 'q';
    if (r.kind == 'd') r.d = c->_v.d;
    else if (r.kind == 'Q') r.u = c->_v.u;
    else r.i = c->_v.i;
  } else if (isa == const_integer_class) {
    NSConstantIntegerNumber *c = (NSConstantIntegerNumber *)n;
    r.kind = *c->_encoding == 'Q' && c->_value < 0 ? 'Q' : 'q';
    r.i = c->_value;
    r.u = (unsigned long long)c->_value;
  } else if (isa == boolean_class) {
    r.kind = 'q';
    r.i = n == (id)&__kCFBooleanTrue;
  } else if (isa == const_double_class) {
    r.kind = 'd';
    r.d = ((NSConstantDoubleNumber *)n)->_value;
  } else if (isa == const_float_class) {
    r.kind = 'd';
    r.d = (double)((NSConstantFloatNumber *)n)->_value;
  } else {
    r = read_subclass(n);
  }
  if (r.kind == 'q') r.u = (unsigned long long)r.i;
  return r;
}
int APXNumberValue(NSNumber *n, long long *i, unsigned long long *u, double *d) {
  Num r = read_number(n);
  if (i) *i = r.i;
  if (u) *u = r.u;
  if (d) *d = r.kind == 'd' ? r.d : r.kind == 'Q' ? (double)r.u : (double)r.i;
  return r.kind;
}
static int compare_numbers(Num a, Num b) {
  if (a.kind == 'd' && b.kind == 'd') {
    if (isnan(a.d) || isnan(b.d))
      return isnan(a.d) == isnan(b.d) ? 0 : isnan(a.d) ? (b.d < 0 ? 1 : -1) : (a.d < 0 ? -1 : 1);
    return a.d < b.d ? -1 : a.d > b.d;
  }
  if (a.kind == 'd') return -compare_numbers(b, a);
  if (b.kind == 'd') {
    if (isnan(b.d)) return a.i < 0 && a.kind == 'q' ? -1 : 1;
    double x = a.kind == 'Q' ? (double)a.u : (double)a.i;
    if (x != b.d) return x < b.d ? -1 : 1;
    if (a.kind == 'Q' || fabs(b.d) >= 9.2e18) return 0;
    long long y = (long long)b.d;  // equal as doubles: the integers decide
    return a.i < y ? -1 : a.i > y;
  }
  if (a.kind != b.kind) return a.kind == 'Q' ? 1 : -1;
  if (a.kind == 'Q') return a.u < b.u ? -1 : a.u > b.u;
  return a.i < b.i ? -1 : a.i > b.i;
}
static NSString *real_string(double d, int digits) {
  if (isnan(d)) return @"nan";
  if (isinf(d)) return d < 0 ? @"-inf" : @"inf";
  char s[40];
  return APXStringASCII(s, (NSUInteger)snprintf(s, sizeof s, "%.*g", digits, d));
}
NSString *APXDoubleString(double d) {
  char s[40];
  for (int digits = 15; digits < 17; digits++) {
    snprintf(s, sizeof s, "%.*g", digits, d);
    if (strtod(s, NULL) == d) return real_string(d, digits);
  }
  return real_string(d, 17);
}

static __NSCFNumber *make_number(char type, long long i, double d) {
  static __NSCFSmallNumber *small[2][272];
  if ((type == 'i' || type == 'q') && i >= -16 && i < 256) {
    void **slot = (void **)&small[type == 'q'][i + 16];
    if (!*slot) {
      __NSCFSmallNumber *n = class_createInstance([__NSCFSmallNumber class], 0);
      n->_type[0] = type;
      n->_v.i = i;
      __atomic_store_n(slot, n, __ATOMIC_RELEASE);  // two threads may both make one: the loser's is never freed
    }
    return (__NSCFNumber *)*slot;
  }
  __NSCFNumber *n = class_createInstance([__NSCFNumber class], 0);
  n->_type[0] = type;
  if (type == 'd' || type == 'f') n->_v.d = d;
  else n->_v.i = i;
  return n;
}
// The types iOS keeps: an unsigned one becomes the next larger signed one.
#define MAKE(name, ctype, type) \
  + (NSNumber *)numberWith##name:(ctype)v { return [make_number(type, (long long)v, 0) autorelease]; }
#define MAKE_REAL(name, ctype, type) \
  + (NSNumber *)numberWith##name:(ctype)v { return [make_number(type, 0, (double)v) autorelease]; }
#define INIT(name, ctype) \
  - (id)initWith##name:(ctype)v { return (id)[[NSNumber numberWith##name:v] retain]; }
#define BIG(v) ((v) > LLONG_MAX ? 'Q' : 'q')
@implementation NSNumber (NSNumberCreation)
MAKE(Char, char, 'c')
    MAKE(UnsignedChar, unsigned char, 's') MAKE(Short, short, 's') MAKE(UnsignedShort, unsigned short, 'i')
        MAKE(Int, int, 'i') MAKE(UnsignedInt, unsigned, 'q') MAKE(Long, long, 'q')
            MAKE(UnsignedLong, unsigned long, BIG(v)) MAKE(LongLong, long long, 'q')
                MAKE(UnsignedLongLong, unsigned long long, BIG(v)) MAKE(Integer, NSInteger, 'q')
                    MAKE(UnsignedInteger, NSUInteger, BIG(v)) MAKE_REAL(Float, float, 'f')
                        MAKE_REAL(Double, double, 'd') +
    (NSNumber *)numberWithBool : (BOOL)v {
  return (NSNumber *)(v ? &__kCFBooleanTrue : &__kCFBooleanFalse);
}
@end
@implementation NSPlaceholderNumber
+ (void)load { apx_class_set_immortal(self); }
INIT(Char, char) INIT(UnsignedChar, unsigned char) INIT(Short, short) INIT(UnsignedShort, unsigned short) INIT(Int, int)
INIT(UnsignedInt, unsigned) INIT(Long, long) INIT(UnsignedLong, unsigned long) INIT(LongLong, long long)
INIT(UnsignedLongLong, unsigned long long) INIT(Integer, NSInteger) INIT(UnsignedInteger, NSUInteger) INIT(Float, float)
INIT(Double, double) INIT(Bool, BOOL)
- (id)initWithBytes:(const void *)p objCType:(const char *)t {
  union { char c; short s; int i; long long q; float f; double d; bool b; } v = {.q = 0};
  memcpy(&v, p, MIN(APXTypeSize(t, NULL, NULL), sizeof v));
  switch (*t) {
    case 'c': return [self initWithChar:v.c];
    case 'C': return [self initWithUnsignedChar:(unsigned char)v.c];
    case 's': return [self initWithShort:v.s];
    case 'S': return [self initWithUnsignedShort:(unsigned short)v.s];
    case 'i': case 'l': return [self initWithInt:v.i];
    case 'I': case 'L': return [self initWithUnsignedInt:(unsigned)v.i];
    case 'Q': return [self initWithUnsignedLongLong:(unsigned long long)v.q];
    case 'f': return [self initWithFloat:v.f];
    case 'd': return [self initWithDouble:v.d];
    case 'B': return [self initWithBool:v.b];
    default: return [self initWithLongLong:v.q];
  }
}
- (id)initWithCoder:(NSCoder *)c {
  APXGap(self, _cmd, "decoding an NSNumber that the archive does not hold as a number");
  return nil;
}
@end
@implementation __NSCFNumber
- (const char *)objCType { return _type; }
@end
@implementation __NSCFSmallNumber
+ (void)load { apx_class_set_immortal(self); }
@end
@implementation NSConstantIntegerNumber
+ (void)load { apx_class_set_immortal(self); }
- (const char *)objCType { return _encoding; }
@end
@implementation NSConstantFloatNumber
+ (void)load { apx_class_set_immortal(self); }
- (const char *)objCType { return "f"; }
@end
@implementation NSConstantDoubleNumber
+ (void)load { apx_class_set_immortal(self); }
- (const char *)objCType { return "d"; }
@end
@implementation __NSCFBoolean
+ (void)load { apx_class_set_immortal(self); }
- (const char *)objCType { return "c"; }
@end

#define AS(ctype, r) ((r).kind == 'd' ? (ctype)(long long)(r).d : (ctype)(r).u)
@implementation NSNumber
+ (id)allocWithZone:(NSZone *)zone {
  return self == [NSNumber class] ? (id)&number_placeholder : class_createInstance(self, 0);
}
#define SUBCLASS(name, ctype) \
  - (id)initWith##name:(ctype)v { return [super initWithBytes:&v objCType:@encode(ctype)]; }
SUBCLASS(Char, char)
    SUBCLASS(UnsignedChar, unsigned char) SUBCLASS(Short, short) SUBCLASS(UnsignedShort, unsigned short)
        SUBCLASS(Int, int) SUBCLASS(UnsignedInt, unsigned) SUBCLASS(Long, long) SUBCLASS(UnsignedLong, unsigned long)
            SUBCLASS(LongLong, long long) SUBCLASS(UnsignedLongLong, unsigned long long) SUBCLASS(Integer, NSInteger)
                SUBCLASS(UnsignedInteger, NSUInteger) SUBCLASS(Float, float) SUBCLASS(Double, double)
                    SUBCLASS(Bool, BOOL) -
    (id)initWithCoder : (NSCoder *)c {
  return [super initWithCoder:c];
}
- (Class)classForCoder { return [NSNumber class]; }
- (char)charValue { Num r = read_number(self); return AS(char, r); }
- (unsigned char)unsignedCharValue { Num r = read_number(self); return AS(unsigned char, r); }
- (short)shortValue { Num r = read_number(self); return AS(short, r); }
- (unsigned short)unsignedShortValue { Num r = read_number(self); return AS(unsigned short, r); }
- (int)intValue { Num r = read_number(self); return AS(int, r); }
- (unsigned)unsignedIntValue { Num r = read_number(self); return AS(unsigned, r); }
- (long)longValue { return [self longLongValue]; }
- (unsigned long)unsignedLongValue { return [self unsignedLongLongValue]; }
- (long long)longLongValue { Num r = read_number(self); return AS(long long, r); }
- (unsigned long long)unsignedLongLongValue {
  Num r = read_number(self);
  return r.kind == 'd' && r.d > 0 ? (unsigned long long)r.d : AS(unsigned long long, r);
}
- (NSInteger)integerValue { return [self longLongValue]; }
- (NSUInteger)unsignedIntegerValue { return [self unsignedLongLongValue]; }
- (double)doubleValue { double d; APXNumberValue(self, NULL, NULL, &d); return d; }
- (float)floatValue { return (float)[self doubleValue]; }
- (BOOL)boolValue { Num r = read_number(self); return r.kind == 'd' ? r.d != 0 : r.u != 0; }
- (void)getValue:(void *)out {
  Num r = read_number(self);
  switch (*[self objCType]) {
    case 'c': case 'C': case 'B': *(char *)out = AS(char, r); break;
    case 's': case 'S': *(short *)out = AS(short, r); break;
    case 'i': case 'I': *(int *)out = AS(int, r); break;
    case 'f': *(float *)out = (float)r.d; break;
    case 'd': *(double *)out = r.d; break;
    default: *(unsigned long long *)out = AS(unsigned long long, r);
  }
}
- (NSComparisonResult)compare:(NSNumber *)other {
  if (!other) APXRaise(NSInvalidArgumentException, @"%@: nil argument", APXMethodName(self, _cmd));
  return (NSComparisonResult)compare_numbers(read_number(self), read_number(other));
}
- (BOOL)isEqualToNumber:(NSNumber *)n {
  return n && (n == self || !compare_numbers(read_number(self), read_number(n)));
}
- (BOOL)isEqualToValue:(NSValue *)v {
  return [v isKindOfClass:[NSNumber class]] ? [self isEqualToNumber:(NSNumber *)v] : [super isEqualToValue:v];
}
- (BOOL)isEqual:(id)other {
  return self == other || ([other isKindOfClass:[NSNumber class]] && [self isEqualToNumber:other]);
}
- (NSUInteger)hash {
  Num r = read_number(self);
  if (r.kind == 'd') {  // a whole number hashes as the integer it equals
    if (r.d == floor(r.d) && fabs(r.d) < 1.8e19)
      r.u = r.d < 0 ? (unsigned long long)(long long)r.d : (unsigned long long)r.d;
    else memcpy(&r.u, &r.d, 8);
  }
  return (NSUInteger)(r.u * 2654435761u);
}
- (NSString *)stringValue { return [self descriptionWithLocale:nil]; }
- (NSString *)description { return [self descriptionWithLocale:nil]; }
- (NSString *)descriptionWithLocale:(id)locale {
  Num r = read_number(self);
  char s[32];
  if (r.kind == 'd') return real_string(r.d, *[self objCType] == 'f' ? 7 : 16);
  int n = r.kind == 'Q' ? snprintf(s, sizeof s, "%llu", r.u) : snprintf(s, sizeof s, "%lld", r.i);
  return APXStringASCII(s, (NSUInteger)n);
}
@end
