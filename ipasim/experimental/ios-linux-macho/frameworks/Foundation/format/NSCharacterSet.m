// A set is a sorted list of boundaries: a character is a member when an odd number of them are at or below it.
#import "Foundation/Foundation_Private.h"
#include "CharacterSetTables.h"

#define UC_END 0x110000u

@interface NSCharacterSet () {
 @package
  uint32_t *_edges;
  NSUInteger _count, _capacity;  // capacity 0: _edges is constant data
  uint64_t _ascii[2];
}
@end

static BOOL in_edges(const uint32_t *e, NSUInteger n, uint32_t c) {
  NSUInteger lo = 0, hi = n;
  while (lo < hi) {
    NSUInteger mid = (lo + hi) / 2;
    if (e[mid] <= c) lo = mid + 1;
    else hi = mid;
  }
  return lo & 1;
}

@implementation NSCharacterSet

static void remember_ascii(NSCharacterSet *s) {
  s->_ascii[0] = s->_ascii[1] = 0;
  for (NSUInteger i = 0; i < s->_count && s->_edges[i] < 128; i += 2) {
    uint32_t end = i + 1 < s->_count ? MIN(s->_edges[i + 1], 128u) : 128;
    for (uint32_t c = s->_edges[i]; c < end; c++) s->_ascii[c >> 6] |= 1ull << (c & 63);
  }
}

static void set_edges(NSCharacterSet *s, const uint32_t *edges, NSUInteger n) {
  if (s->_capacity < n || !s->_capacity) {
    if (s->_capacity) free(s->_edges);
    s->_capacity = n ? n : 1;
    s->_edges = malloc(s->_capacity * sizeof(uint32_t));
  }
  if (n) memcpy(s->_edges, edges, n * sizeof(uint32_t));
  s->_count = n;
  remember_ascii(s);
}

// kind '|' union, '&' intersection, '-' difference. The result replaces s.
static void combine(NSCharacterSet *s, const uint32_t *b, NSUInteger nb, char kind) {
  const uint32_t *a = s->_edges;
  NSUInteger na = s->_count, i = 0, j = 0, n = 0;
  uint32_t *out = malloc((na + nb + 1) * sizeof(uint32_t));
  BOOL ina = NO, inb = NO, now = NO;
  while (i < na || j < nb) {
    uint32_t next = MIN(i < na ? a[i] : UC_END, j < nb ? b[j] : UC_END);
    if (next >= UC_END) break;
    if (i < na && a[i] == next) ina = !ina, i++;
    if (j < nb && b[j] == next) inb = !inb, j++;
    BOOL want = kind == '|' ? ina || inb : kind == '&' ? ina && inb : ina && !inb;
    if (want != now) out[n++] = next, now = want;
  }
  set_edges(s, out, n);
  free(out);
}

static int compare_u32(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return x < y ? -1 : x > y;
}

// The edges of a string's characters, malloc'd.
static uint32_t *edges_of_string(NSString *string, NSUInteger *count) {
  APXStr s = APXStrOpen(string);
  uint32_t *chars = malloc((s.n + 1) * sizeof(uint32_t)), *out = malloc((s.n + 1) * 2 * sizeof(uint32_t));
  NSUInteger n = 0, m = 0;
  for (NSUInteger i = 0, size; i < s.n; i += size) chars[n++] = APXCodePointAt(&s, i, &size);
  APXStrClose(&s);
  qsort(chars, n, sizeof(uint32_t), compare_u32);
  for (NSUInteger i = 0; i < n; i++) {
    if (m && out[m - 1] > chars[i]) continue;
    if (m && out[m - 1] == chars[i]) out[m - 1] = chars[i] + 1;
    else out[m++] = chars[i], out[m++] = chars[i] + 1;
  }
  free(chars);
  *count = m;
  return out;
}

static NSUInteger edges_of_range(NSRange r, uint32_t out[2]) {
  if (!r.length) return 0;
  if (r.location >= UC_END || r.length > UC_END - r.location)
    APXRaise(NSInvalidArgumentException, @"Range %@ is not a range of Unicode characters", NSStringFromRange(r));
  out[0] = (uint32_t)r.location;
  out[1] = (uint32_t)NSMaxRange(r);
  return 2;
}

+ (BOOL)supportsSecureCoding { return YES; }
- (void)dealloc {
  if (_capacity) free(_edges);
}

#define NAMED(method, table) \
  +(NSCharacterSet *)method { \
    static NSCharacterSet *shared; \
    static dispatch_once_t once; \
    dispatch_once(&once, ^{ \
      shared = [[NSCharacterSet alloc] init]; \
      shared->_edges = (uint32_t *)cs_##table; \
      shared->_count = sizeof cs_##table / sizeof(uint32_t); \
      remember_ascii(shared); \
    }); \
    return self == [NSMutableCharacterSet class] ? [shared mutableCopy] : shared; \
  }
NAMED(controlCharacterSet, control)
NAMED(whitespaceCharacterSet, whitespace)
NAMED(whitespaceAndNewlineCharacterSet, whitespaceAndNewline)
NAMED(decimalDigitCharacterSet, decimalDigit)
NAMED(letterCharacterSet, letter)
NAMED(lowercaseLetterCharacterSet, lowercase)
NAMED(uppercaseLetterCharacterSet, uppercase)
NAMED(nonBaseCharacterSet, nonBase)
NAMED(alphanumericCharacterSet, alphanumeric)
NAMED(decomposableCharacterSet, decomposable)
NAMED(illegalCharacterSet, illegal)
NAMED(punctuationCharacterSet, punctuation)
NAMED(capitalizedLetterCharacterSet, capitalized)
NAMED(symbolCharacterSet, symbol)
NAMED(newlineCharacterSet, newline)

+ (NSCharacterSet *)characterSetWithRange:(NSRange)range {
  uint32_t e[2];
  NSCharacterSet *s = [[self alloc] init];
  set_edges(s, e, edges_of_range(range, e));
  return s;
}
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)string {
  NSUInteger n;
  uint32_t *e = edges_of_string(string, &n);
  NSCharacterSet *s = [[self alloc] init];
  set_edges(s, e, n);
  free(e);
  return s;
}
+ (NSCharacterSet *)characterSetWithBitmapRepresentation:(NSData *)data {
  const uint8_t *p = data.bytes;
  NSUInteger len = data.length, n = 0, cap = 64;
  uint32_t *e = malloc(cap * sizeof(uint32_t));
  BOOL inside = NO;
  // The basic plane's 8192 bytes, then (plane number, 8192 bytes) for each other plane.
  for (NSUInteger at = 0; at < len;) {
    uint32_t plane = at ? p[at++] : 0;
    NSUInteger size = MIN((NSUInteger)8192, len - at);
    for (uint32_t c = 0; c <= 0x10000; c++) {
      BOOL now = c < size * 8 && (p[at + (c >> 3)] >> (c & 7) & 1);
      if (now == inside) continue;
      inside = now;
      uint32_t edge = (plane << 16) + c;
      if (edge >= UC_END) continue;
      if (n && e[n - 1] == edge) { n--; continue; }  // the plane before went on up to its end
      if (n == cap) e = realloc(e, (cap *= 2) * sizeof(uint32_t));
      e[n++] = edge;
    }
    at += size;
  }
  NSCharacterSet *s = [[self alloc] init];
  set_edges(s, e, n);
  free(e);
  return s;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super init])) return nil;
  NSData *d = [coder decodeObjectOfClass:[NSData class] forKey:@"APXEdges"];
  set_edges(self, d.bytes, d.length / sizeof(uint32_t));
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:[NSData dataWithBytes:_edges length:_count * sizeof(uint32_t)] forKey:@"APXEdges"];
}
- (id)copyWithZone:(NSZone *)zone {
  if (![self isKindOfClass:[NSMutableCharacterSet class]]) return self;
  NSCharacterSet *s = [[NSCharacterSet alloc] init];
  set_edges(s, _edges, _count);
  return s;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
  NSMutableCharacterSet *s = [[NSMutableCharacterSet alloc] init];
  set_edges(s, _edges, _count);
  return s;
}

- (BOOL)characterIsMember:(unichar)c {
  return c < 128 ? _ascii[c >> 6] >> (c & 63) & 1 : in_edges(_edges, _count, c);
}
- (BOOL)longCharacterIsMember:(uint32_t)c {
  return c < 128 ? _ascii[c >> 6] >> (c & 63) & 1 : c < UC_END && in_edges(_edges, _count, c);
}
- (NSCharacterSet *)invertedSet {
  NSMutableCharacterSet *s = [self mutableCopy];
  [s invert];
  return [s copy];
}
- (BOOL)hasMemberInPlane:(uint8_t)plane {
  uint32_t start = (uint32_t)plane << 16;
  if (start >= UC_END) return NO;
  if (in_edges(_edges, _count, start)) return YES;
  for (NSUInteger i = 0; i < _count; i++)
    if (_edges[i] >= start) return _edges[i] < start + 0x10000;
  return NO;
}
- (BOOL)isSupersetOfSet:(NSCharacterSet *)other {
  NSMutableCharacterSet *rest = [other mutableCopy];
  combine(rest, _edges, _count, '-');
  return rest->_count == 0;
}
- (NSData *)bitmapRepresentation {
  NSMutableData *d = [NSMutableData dataWithLength:8192];
  for (uint32_t plane = 0; plane < 17; plane++) {
    NSUInteger at = 0;
    if (plane) {
      if (![self hasMemberInPlane:plane]) continue;
      uint8_t number = plane;
      [d appendBytes:&number length:1];
      at = d.length;
      [d increaseLengthBy:8192];
    }
    uint8_t *bits = (uint8_t *)d.mutableBytes + at;
    uint32_t start = plane << 16;
    for (NSUInteger i = 0; i < _count; i += 2) {
      uint32_t a = MAX(_edges[i], start), b = MIN(i + 1 < _count ? _edges[i + 1] : UC_END, start + 0x10000);
      for (uint32_t c = a; c < b; c++) bits[(c - start) >> 3] |= 1 << (c & 7);
    }
  }
  return d;
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSCharacterSet class]]) return NO;
  NSCharacterSet *o = object;
  return o->_count == _count && !memcmp(o->_edges, _edges, _count * sizeof(uint32_t));
}
- (NSUInteger)hash {
  NSUInteger h = _count;
  for (NSUInteger i = 0; i < _count && i < 16; i++) h = h * 31 + _edges[i];
  return h;
}

+ (NSCharacterSet *)apx_ascii:(const char *)punctuation {
  char all[128];
  int n = 0;
  for (int c = 0; c < 128; c++)
    if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c && strchr(punctuation, c)))
      all[n++] = c;
  return [self characterSetWithCharactersInString:APXStringASCII(all, n)];
}
@end

@implementation NSCharacterSet (NSURLUtilities)
#define URL_SET(method, punctuation) \
  +(NSCharacterSet *)method { \
    static NSCharacterSet *shared; \
    static dispatch_once_t once; \
    dispatch_once(&once, ^{ shared = [NSCharacterSet apx_ascii:punctuation]; }); \
    return shared; \
  }
URL_SET(URLUserAllowedCharacterSet, "-._~!$&'()*+,;=")
URL_SET(URLPasswordAllowedCharacterSet, "-._~!$&'()*+,;=")
URL_SET(URLHostAllowedCharacterSet, "-._~!$&'()*+,;=:[]")
URL_SET(URLPathAllowedCharacterSet, "-._~!$&'()*+,=:@/")
URL_SET(URLQueryAllowedCharacterSet, "-._~!$&'()*+,;=:@/?")
URL_SET(URLFragmentAllowedCharacterSet, "-._~!$&'()*+,;=:@/?")
@end

#pragma clang diagnostic ignored "-Wincomplete-implementation"  // the named sets are inherited
@implementation NSMutableCharacterSet
- (void)addCharactersInRange:(NSRange)range {
  uint32_t e[2];
  NSUInteger n = edges_of_range(range, e);
  combine(self, e, n, '|');
}
- (void)removeCharactersInRange:(NSRange)range {
  uint32_t e[2];
  NSUInteger n = edges_of_range(range, e);
  combine(self, e, n, '-');
}
- (void)addCharactersInString:(NSString *)string {
  NSUInteger n;
  uint32_t *e = edges_of_string(string, &n);
  combine(self, e, n, '|');
  free(e);
}
- (void)removeCharactersInString:(NSString *)string {
  NSUInteger n;
  uint32_t *e = edges_of_string(string, &n);
  combine(self, e, n, '-');
  free(e);
}
- (void)formUnionWithCharacterSet:(NSCharacterSet *)other {
  if (other) combine(self, other->_edges, other->_count, '|');
}
- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)other {
  combine(self, other ? other->_edges : NULL, other ? other->_count : 0, '&');
}
- (void)invert {
  uint32_t *e = malloc((_count + 1) * sizeof(uint32_t));
  if (_count && _edges[0] == 0) {
    memcpy(e, _edges + 1, (_count - 1) * sizeof(uint32_t));
    set_edges(self, e, _count - 1);
  } else {
    e[0] = 0;
    if (_count) memcpy(e + 1, _edges, _count * sizeof(uint32_t));
    set_edges(self, e, _count + 1);
  }
  free(e);
}
@end
