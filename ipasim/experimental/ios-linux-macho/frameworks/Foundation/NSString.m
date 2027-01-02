// NSString's storage, creation and encodings. What strings do with their characters is in NSStringText.m. APX_NO_ARC
//
// The compiler's constants and this runtime's own strings have one layout: isa, flags (0x7c8 8-bit, 0x7d0 UTF-16),
// bytes, length. 8-bit storage is ASCII only, so it is UTF-8 as well. An app's own NSString subclass is read through
// its primitives (APXStrOpen copies its characters).
#import "Foundation_Private.h"
#include "UnicodeTables.h"
#include <errno.h>

enum { NARROW = 0x7c8, WIDE = 0x7d0, WIDE_BIT = 0x10, MUTABLE = 1 };
typedef struct { void *isa; uint64_t flags; const void *bytes; NSUInteger length; } Layout;
#define L(s) ((Layout *)(s))

NSExceptionName const NSCharacterConversionException = @"NSCharacterConversionException",
    NSParseErrorException = @"NSParseErrorException";

// iOS keeps short strings that are made at run time in their pointer. Here they are objects like the others, of that class:
// apps look it up by its name to exchange methods.
@interface NSTaggedPointerString : NSString {
  uint64_t _flags;
  const void *_bytes;
  NSUInteger _length, _hash;
}
@end
enum { SHORT = 7 };  // characters of ASCII
@interface NSPlaceholderString : NSString
@end
// Every initializer ends in one of these two, which a storage class implements.
@interface NSString (APXStorage)
- (id)apxInitAscii:(const uint8_t *)s length:(NSUInteger)n;
- (id)apxInitUTF16:(const uint16_t *)s length:(NSUInteger)n;
@end

extern const char const_class[] __asm__("_OBJC_CLASS_$___NSCFConstantString");
extern const char string_class[] __asm__("_OBJC_CLASS_$___NSCFString");
extern const char short_class[] __asm__("_OBJC_CLASS_$_NSTaggedPointerString");
__asm__(".globl ___CFConstantStringClassReference\n"
        ".set ___CFConstantStringClassReference, _OBJC_CLASS_$___NSCFConstantString\n");

static inline BOOL is_layout(id s) {
  const void *isa = *(void **)s;
  return isa == const_class || isa == string_class || isa == short_class;
}
APXStr APXStrOpen(NSString *s) {
  APXStr v = {0};
  if (!s) return v;
  if (is_layout(s)) {
    v.n = L(s)->length;
    if (L(s)->flags & WIDE_BIT) v.w = L(s)->bytes;
    else v.a = L(s)->bytes;
    return v;
  }
  v.n = [s length];
  uint16_t *copy = malloc(v.n * 2 + 2);
  if (v.n) [s getCharacters:copy range:NSMakeRange(0, v.n)];
  v.w = v.own = copy;
  return v;
}
uint32_t APXCodePointAt(const APXStr *s, NSUInteger i, NSUInteger *size) {
  uint32_t c = APXAt(s, i);
  *size = 1;
  if (c >= 0xD800 && c < 0xDC00 && i + 1 < s->n) {
    uint32_t d = APXAt(s, i + 1);
    if (d >= 0xDC00 && d < 0xE000) { *size = 2; return 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00); }
  }
  return c;
}

// ---- Buffers ----
void APXBufReserve(APXBuf *b, NSUInteger more) {
  NSUInteger need = b->len + more + 1;
  if (need <= b->cap) return;
  NSUInteger cap = b->cap * 2 > need ? b->cap * 2 : need < 24 ? 24 : need;
  if (cap > (NSUInteger)1 << 60) APXRaise(NSMallocException, @"*** a string of %lu characters", need);
  b->p = realloc(b->p, b->wide ? cap * 2 : cap);
  if (!b->p) APXRaise(NSMallocException, @"*** out of memory for a string of %lu characters", need);
  b->cap = cap;
}
static void widen(APXBuf *b) {
  if (b->wide) return;
  NSUInteger cap = b->cap ? b->cap : 24;
  uint16_t *w = malloc(cap * 2);
  for (NSUInteger i = 0; i < b->len; i++) w[i] = ((uint8_t *)b->p)[i];
  free(b->p);
  b->p = w;
  b->cap = cap;
  b->wide = 1;
}
static BOOL all_ascii16(const uint16_t *s, NSUInteger n) {
  NSUInteger i = 0;
  for (; i + 4 <= n; i += 4) {
    uint64_t v;
    memcpy(&v, s + i, 8);
    if (v & 0xFF80FF80FF80FF80ull) return NO;
  }
  for (; i < n; i++) if (s[i] >= 128) return NO;
  return YES;
}
static BOOL all_ascii8(const uint8_t *s, NSUInteger n) {
  NSUInteger i = 0;
  for (; i + 8 <= n; i += 8) {
    uint64_t v;
    memcpy(&v, s + i, 8);
    if (v & 0x8080808080808080ull) return NO;
  }
  for (; i < n; i++) if (s[i] >= 128) return NO;
  return YES;
}
void APXBufAscii(APXBuf *b, const char *s, NSUInteger n) {
  APXBufReserve(b, n);
  if (b->wide) {
    uint16_t *w = (uint16_t *)b->p + b->len;
    for (NSUInteger i = 0; i < n; i++) w[i] = (uint8_t)s[i];
  } else {
    memcpy((char *)b->p + b->len, s, n);
    ((char *)b->p)[b->len + n] = 0;
  }
  b->len += n;
}
void APXBufUTF16(APXBuf *b, const uint16_t *s, NSUInteger n) {
  if (!b->wide && all_ascii16(s, n)) {
    APXBufReserve(b, n);
    char *a = (char *)b->p + b->len;
    for (NSUInteger i = 0; i < n; i++) a[i] = (char)s[i];
    a[n] = 0;
  } else {
    widen(b);
    APXBufReserve(b, n);
    memcpy((uint16_t *)b->p + b->len, s, n * 2);
  }
  b->len += n;
}
void APXBufChar(APXBuf *b, uint32_t c) {
  uint16_t w[2] = {(uint16_t)c};
  if (c < 128) { char a = (char)c; APXBufAscii(b, &a, 1); return; }
  if (c < 0x10000) { APXBufUTF16(b, w, 1); return; }
  c -= 0x10000;
  w[0] = (uint16_t)(0xD800 + (c >> 10));
  w[1] = (uint16_t)(0xDC00 + (c & 0x3FF));
  APXBufUTF16(b, w, 2);
}
// One code point of UTF-8 at *p; 0xFFFFFFFF for a malformed one (and *p moves by one byte).
static uint32_t utf8_next(const uint8_t **p, const uint8_t *end) {
  const uint8_t *s = *p;
  uint32_t c = *s;
  int more = c < 0x80 ? 0 : c >= 0xC2 && c < 0xE0 ? 1 : c >= 0xE0 && c < 0xF0 ? 2 : c >= 0xF0 && c < 0xF5 ? 3 : -1;
  if (more <= 0) { *p = s + 1; return more ? 0xFFFFFFFF : c; }
  if (end - s <= more) { *p = s + 1; return 0xFFFFFFFF; }
  c &= 0x3F >> more;
  for (int i = 1; i <= more; i++) {
    if ((s[i] & 0xC0) != 0x80) { *p = s + 1; return 0xFFFFFFFF; }
    c = c << 6 | (s[i] & 0x3F);
  }
  if ((more == 2 && (c < 0x800 || (c >= 0xD800 && c < 0xE000))) || (more == 3 && (c < 0x10000 || c > 0x10FFFF))) {
    *p = s + 1;
    return 0xFFFFFFFF;
  }
  *p = s + more + 1;
  return c;
}
static BOOL buf_utf8(APXBuf *b, const uint8_t *s, NSUInteger n, BOOL strict) {
  const uint8_t *end = s + n;
  while (s < end) {
    const uint8_t *run = s;
    while (s < end && *s < 128) s++;
    if (s > run) APXBufAscii(b, (const char *)run, (NSUInteger)(s - run));
    if (s == end) break;
    uint32_t c = utf8_next(&s, end);
    if (c == 0xFFFFFFFF) { if (strict) return NO; c = 0xFFFD; }
    APXBufChar(b, c);
  }
  return YES;
}
void APXBufUTF8(APXBuf *b, const char *s, NSUInteger n) { buf_utf8(b, (const uint8_t *)s, n, NO); }
static void buf_view(APXBuf *b, const APXStr *v, NSUInteger from, NSUInteger n) {
  if (v->w) APXBufUTF16(b, v->w + from, n);
  else if (n) APXBufAscii(b, (const char *)v->a + from, n);
}
void APXBufStr(APXBuf *b, NSString *s) {
  APXStr v = APXStrOpen(s);
  buf_view(b, &v, 0, v.n);
  APXStrClose(&v);
}
void APXBufRange(APXBuf *b, NSString *s, NSRange r) {
  APXStr v = APXStrOpen(s);
  if (r.location <= v.n && r.length <= v.n - r.location) buf_view(b, &v, r.location, r.length);
  APXStrClose(&v);
}
void APXBufFree(APXBuf *b) {
  free(b->p);
  *b = (APXBuf){0};
}

// ---- Immutable strings ----
static id make(const void *bytes, NSUInteger n, BOOL wide) {
  size_t size = wide ? n * 2 : n;
  id s = class_createInstance(!wide && n <= SHORT ? [NSTaggedPointerString class] : [__NSCFString class], size + 2);
  void *p = apx_extra_bytes(s);
  if (bytes) memcpy(p, bytes, size);
  L(s)->flags = wide ? WIDE : NARROW;
  L(s)->bytes = p;
  L(s)->length = n;
  return s;
}
// Swift packs these bytes into a small String, losing the object's address.
// Remember live bridge sources weakly for the trip back. A hash collision
// can evict an entry but must never substitute a different value. The
// runtime serializes both weak operations with final release.
static id short_sources[1024];
static id *short_source(const uint8_t *p, NSUInteger n) {
  uint32_t h = 2166136261u;
  for (NSUInteger i = 0; i < n; i++) h = (h ^ p[i]) * 16777619u;
  return &short_sources[h % 1024];
}
FOUNDATION_EXPORT const uint8_t *ApxShortASCII(const void *object) {
  if (!object || L(object)->isa != short_class) return NULL;
  const uint8_t *bytes = L(object)->bytes;
  objc_storeWeak(short_source(bytes, L(object)->length), (id)object);
  return bytes;
}
// A caller supplying a UTF-16 backing store can need the UTF-16 pointer even for ASCII.
NSString *APXCreateWideString(const uint16_t *s, NSUInteger n) { return make(s, n, YES); }
static NSString *make16(const uint16_t *w, NSUInteger n) {
  if (!all_ascii16(w, n)) return make(w, n, YES);
  id s = make(NULL, n, NO);
  char *p = (char *)L(s)->bytes;
  for (NSUInteger i = 0; i < n; i++) p[i] = (char)w[i];
  return s;
}
NSString *APXStringASCII(const char *s, NSUInteger n) { return n ? [make(s, n, NO) autorelease] : @""; }
NSString *APXStringUTF16(const uint16_t *s, NSUInteger n) { return n ? [make16(s, n) autorelease] : @""; }
NSString *APXStringUTF8(const char *s, NSUInteger n) {
  if (all_ascii8((const uint8_t *)s, n)) return APXStringASCII(s, n);
  APXBuf b = {0};
  if (!buf_utf8(&b, (const uint8_t *)s, n, YES)) { APXBufFree(&b); return nil; }
  return APXBufString(&b);
}
NSString *APXBufString(APXBuf *b) {
  NSString *s = b->wide ? APXStringUTF16(b->p, b->len) : APXStringASCII(b->p, b->len);
  APXBufFree(b);
  return s;
}

#define CHECK_INDEX(i, n) \
  if ((i) >= (n)) APXRaise(NSRangeException, @"*** %@: Index %lu out of bounds; string length %lu", \
                           APXMethodName(self, _cmd), (unsigned long)(i), (unsigned long)(n))
#define CHECK_RANGE(r, n)                                                                                             \
  if ((r).location > (n) || (r).length > (n) - (r).location)                                                          \
  APXRaise(NSRangeException, @"*** %@: Range {%lu, %lu} out of bounds; string length %lu", APXMethodName(self, _cmd), \
           (unsigned long)(r).location, (unsigned long)(r).length, (unsigned long)(n))

static void copy_units(const Layout *s, uint16_t *out, NSRange r) {
  if (s->flags & WIDE_BIT) memcpy(out, (const uint16_t *)s->bytes + r.location, r.length * 2);
  else for (NSUInteger i = 0; i < r.length; i++) out[i] = ((const uint8_t *)s->bytes)[r.location + i];
}
static inline unichar unit_at(const Layout *s, NSUInteger i) {
  return s->flags & WIDE_BIT ? ((const uint16_t *)s->bytes)[i] : ((const uint8_t *)s->bytes)[i];
}
static NSUInteger hash_view(const APXStr *v) {
  NSUInteger h = v->n;
  if (v->w) for (NSUInteger i = 0; i < v->n; i++) h = h * 31 + v->w[i];
  else for (NSUInteger i = 0; i < v->n; i++) h = h * 31 + v->a[i];
  return h ^ h >> 29;
}
static const char *utf8_copy(const APXStr *v) {
  char *out = APXAutoreleasedBytes(v->w ? v->n * 3 + 1 : v->n + 1), *p = out;
  if (!v->w) { if (v->n) memcpy(out, v->a, v->n); return out; }
  for (NSUInteger i = 0, k; i < v->n; i += k) {
    uint32_t c = APXCodePointAt(v, i, &k);
    if (c >= 0xD800 && c < 0xE000) c = 0xFFFD;
    if (c < 0x80) *p++ = (char)c;
    else if (c < 0x800) { *p++ = (char)(0xC0 | c >> 6); *p++ = (char)(0x80 | (c & 63));
    } else if (c < 0x10000) {
      *p++ = (char)(0xE0 | c >> 12);
      *p++ = (char)(0x80 | (c >> 6 & 63));
      *p++ = (char)(0x80 | (c & 63));
    } else {
      *p++ = (char)(0xF0 | c >> 18);
      *p++ = (char)(0x80 | (c >> 12 & 63));
      *p++ = (char)(0x80 | (c >> 6 & 63));
      *p++ = (char)(0x80 | (c & 63));
    }
  }
  *p = 0;
  return out;
}

// What UTF8String gives has to last as long as the autorelease pool: the store of a string that can change does not.
#define STORED \
  - (NSUInteger)length { return L(self)->length; } \
  - (unichar)characterAtIndex:(NSUInteger)i { CHECK_INDEX(i, L(self)->length); return unit_at(L(self), i); } \
  - (void)getCharacters:(unichar *)out range:(NSRange)r { CHECK_RANGE(r, L(self)->length); copy_units(L(self), out, r); } \
  - (const char *)UTF8String { \
    APXStr v = APXStrOpen(self); \
    return v.w || L(self)->flags & MUTABLE ? utf8_copy(&v) : (const char *)v.a; \
  } \
  - (const char *)_fastCStringContents:(BOOL)nul { return L(self)->flags & WIDE_BIT ? NULL : L(self)->bytes ?: ""; } \
  - (const unichar *)_fastCharacterContents { return L(self)->flags & WIDE_BIT ? L(self)->bytes : NULL; }
static NSUInteger hash_of(id s) {
  APXStr v = APXStrOpen(s);
  NSUInteger h = hash_view(&v);
  APXStrClose(&v);
  return h;
}

@implementation __NSCFConstantString
+ (void)load { apx_class_set_immortal(self); }
- (NSUInteger)hash { return hash_of(self); }  // the compiler has left no room for it
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation NSTaggedPointerString
STORED
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSUInteger)hash { return _hash ?: (_hash = hash_of(self)); }
@end

#define MUTATE \
  if (!(_flags & MUTABLE)) \
    APXRaise(NSInvalidArgumentException, @"Attempt to mutate immutable object with %@", NSStringFromSelector(_cmd))
@implementation __NSCFString
STORED
- (void)dealloc {
  if (_flags & MUTABLE) free(_bytes);
  [super dealloc];
}
- (NSUInteger)hash { return _flags & MUTABLE ? hash_of(self) : _more ?: (_more = hash_of(self)); }
- (Class)classForCoder { return _flags & MUTABLE ? [NSMutableString class] : [NSString class]; }
- (id)init { _flags = NARROW | MUTABLE; return self; }
- (id)initWithCapacity:(NSUInteger)n { return [self init]; }
static APXBuf buf_of(__NSCFString *s) {
  return (APXBuf){.p = s->_bytes, .len = s->_length, .cap = s->_more, .wide = (s->_flags & WIDE_BIT) != 0};
}
static void set_buf(__NSCFString *s, const APXBuf *b) {
  s->_bytes = b->p;
  s->_length = b->len;
  s->_more = b->cap;
  s->_flags = (b->wide ? WIDE : NARROW) | MUTABLE;
}
- (id)apxInitAscii:(const uint8_t *)s length:(NSUInteger)n {
  APXBuf b = {0};
  if (n) APXBufAscii(&b, (const char *)s, n);
  set_buf(self, &b);
  return self;
}
- (id)apxInitUTF16:(const uint16_t *)s length:(NSUInteger)n {
  APXBuf b = {0};
  if (n) APXBufUTF16(&b, s, n);
  set_buf(self, &b);
  return self;
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)str {
  MUTATE;
  CHECK_RANGE(r, _length);
  if (!str) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  APXBuf b = buf_of(self);
  APXStr v = APXStrOpen(str);
  if (str == self) {  // its bytes are about to move
    size_t size = v.w ? v.n * 2 : v.n;
    void *copy = malloc(size + 2);
    if (size) memcpy(copy, v.w ? (void *)v.w : (void *)v.a, size);
    v = (APXStr){.a = v.w ? NULL : copy, .w = v.w ? copy : NULL, .n = v.n, .own = copy};
  }
  if (r.location == b.len) {
    buf_view(&b, &v, 0, v.n);
  } else {
    if (v.w && !b.wide && !all_ascii16(v.w, v.n)) widen(&b);
    if (v.n > r.length) APXBufReserve(&b, v.n - r.length);
    NSUInteger tail = b.len - NSMaxRange(r);
    if (b.wide) {
      uint16_t *p = (uint16_t *)b.p + r.location;
      memmove(p + v.n, p + r.length, tail * 2);
      for (NSUInteger i = 0; i < v.n; i++) p[i] = APXAt(&v, i);
    } else {
      uint8_t *p = (uint8_t *)b.p + r.location;
      memmove(p + v.n, p + r.length, tail);
      for (NSUInteger i = 0; i < v.n; i++) p[i] = (uint8_t)APXAt(&v, i);
    }
    b.len = b.len - r.length + v.n;
    if (!b.wide && b.p) ((char *)b.p)[b.len] = 0;
  }
  APXStrClose(&v);
  set_buf(self, &b);
}
- (void)insertString:(NSString *)str atIndex:(NSUInteger)i { MUTATE; [super insertString:str atIndex:i]; }
- (void)deleteCharactersInRange:(NSRange)r { MUTATE; [super deleteCharactersInRange:r]; }
- (void)setString:(NSString *)str { MUTATE; [super setString:str]; }
- (void)appendString:(NSString *)str {
  MUTATE;
  if (!str) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  if (str == self) { [self replaceCharactersInRange:NSMakeRange(_length, 0) withString:str]; return; }
  APXBuf b = buf_of(self);
  APXBufStr(&b, str);
  set_buf(self, &b);
}
- (void)appendFormat:(NSString *)format, ... {
  MUTATE;
  APXBuf b = {0};
  va_list args;
  va_start(args, format);
  APXBufFormat(&b, format, nil, args);
  va_end(args);
  APXBuf mine = buf_of(self);
  if (b.wide) APXBufUTF16(&mine, b.p, b.len);
  else if (b.len) APXBufAscii(&mine, b.p, b.len);
  set_buf(self, &mine);
  APXBufFree(&b);
}
- (id)copyWithZone:(NSZone *)zone {
  if (!(_flags & MUTABLE)) return [self retain];
  return !_length ? @"" : _flags & WIDE_BIT ? make16(_bytes, _length) : make(_bytes, _length, NO);
}
@end

// ---- What +[NSString alloc] returns: one constant object, whose initializers make the real string ----
extern const char placeholder_class[] __asm__("_OBJC_CLASS_$_NSPlaceholderString");
static struct { const void *isa; } placeholder = {placeholder_class};
@implementation NSPlaceholderString
+ (void)load { apx_class_set_immortal(self); }
- (id)init { return (id)@""; }
- (NSUInteger)length { return 0; }
- (id)apxInitAscii:(const uint8_t *)s length:(NSUInteger)n { return n ? make(s, n, NO) : @""; }
- (id)apxInitUTF16:(const uint16_t *)s length:(NSUInteger)n { return n ? make16(s, n) : @""; }
- (id)initWithString:(NSString *)s {
  if (!s) APXRaise(NSInvalidArgumentException, @"*** -[NSPlaceholderString initWithString:]: nil argument");
  return (id)[s copy];
}
@end

static BOOL is_utf16(NSStringEncoding e) {
  return e == NSUnicodeStringEncoding || e == NSUTF16BigEndianStringEncoding || e == NSUTF16LittleEndianStringEncoding;
}
static BOOL is_utf32(NSStringEncoding e) {
  return e == NSUTF32StringEncoding || e == NSUTF32BigEndianStringEncoding || e == NSUTF32LittleEndianStringEncoding;
}
// Upper half of the NeXTSTEP character set, Unicode mapping 0.1. Zero means undefined.
// https://www.unicode.org/Public/MAPPINGS/VENDORS/NEXT/NEXTSTEP.TXT
// SHA-256 5a9d7a625b87aa96e20fd92acc5d1c49076c64db2926e66807aa9bbe73f6f127
static const uint16_t nextstep[] = {
  0x00a0, 0x00c0, 0x00c1, 0x00c2, 0x00c3, 0x00c4, 0x00c5, 0x00c7, 0x00c8, 0x00c9, 0x00ca, 0x00cb,
  0x00cc, 0x00cd, 0x00ce, 0x00cf, 0x00d0, 0x00d1, 0x00d2, 0x00d3, 0x00d4, 0x00d5, 0x00d6, 0x00d9,
  0x00da, 0x00db, 0x00dc, 0x00dd, 0x00de, 0x00b5, 0x00d7, 0x00f7, 0x00a9, 0x00a1, 0x00a2, 0x00a3,
  0x2044, 0x00a5, 0x0192, 0x00a7, 0x00a4, 0x2019, 0x201c, 0x00ab, 0x2039, 0x203a, 0xfb01, 0xfb02,
  0x00ae, 0x2013, 0x2020, 0x2021, 0x00b7, 0x00a6, 0x00b6, 0x2022, 0x201a, 0x201e, 0x201d, 0x00bb,
  0x2026, 0x2030, 0x00ac, 0x00bf, 0x00b9, 0x02cb, 0x00b4, 0x02c6, 0x02dc, 0x00af, 0x02d8, 0x02d9,
  0x00a8, 0x00b2, 0x02da, 0x00b8, 0x00b3, 0x02dd, 0x02db, 0x02c7, 0x2014, 0x00b1, 0x00bc, 0x00bd,
  0x00be, 0x00e0, 0x00e1, 0x00e2, 0x00e3, 0x00e4, 0x00e5, 0x00e7, 0x00e8, 0x00e9, 0x00ea, 0x00eb,
  0x00ec, 0x00c6, 0x00ed, 0x00aa, 0x00ee, 0x00ef, 0x00f0, 0x00f1, 0x0141, 0x00d8, 0x0152, 0x00ba,
  0x00f2, 0x00f3, 0x00f4, 0x00f5, 0x00f6, 0x00e6, 0x00f9, 0x00fa, 0x00fb, 0x0131, 0x00fc, 0x00fd,
  0x0142, 0x00f8, 0x0153, 0x00df, 0x00fe, 0x00ff, 0, 0,
};
static const uint16_t *byte_table(NSStringEncoding e) {
  switch (e) {
    case NSNEXTSTEPStringEncoding: return nextstep;
    case NSMacOSRomanStringEncoding: return uc_macroman;
    case NSWindowsCP1252StringEncoding: return uc_cp1252;
    case NSWindowsCP1250StringEncoding: return uc_cp1250;
    case NSWindowsCP1251StringEncoding: return uc_cp1251;
    case NSWindowsCP1253StringEncoding: return uc_cp1253;
    case NSWindowsCP1254StringEncoding: return uc_cp1254;
    case NSISOLatin2StringEncoding: return uc_latin2;
    default: return NULL;
  }
}
static BOOL is_japanese(NSStringEncoding e) { return e == NSShiftJISStringEncoding || e == NSJapaneseEUCStringEncoding; }
static BOOL decode_japanese(APXBuf *b, const uint8_t *s, NSUInteger n, BOOL euc) {
  for (NSUInteger i = 0; i < n; i++) {
    uint8_t c = s[i];
    if (c < 128) { APXBufAscii(b, (const char *)s + i, 1); continue; }
    if (euc ? c == 0x8E : c >= 0xA1 && c <= 0xDF) {  // half-width katakana
      if (euc && ++i == n) return NO;
      if (s[i] < 0xA1 || s[i] > 0xDF) return NO;
      APXBufChar(b, 0xFF61u + s[i] - 0xA1);
      continue;
    }
    if (++i == n) return NO;
    uint32_t row, cell, t = s[i];
    if (euc) {
      if (c < 0xA1 || t < 0xA1 || t > 0xFE) return NO;
      row = c - 0xA1u;
      cell = t - 0xA1;
    } else {
      if (c == 0x80 || c == 0xA0 || c > 0xFC || t < 0x40 || t == 0x7F || t > 0xFC) return NO;
      row = (c - (c < 0xA0 ? 0x81u : 0xC1u)) * 2 + (t >= 0x9F);
      cell = t >= 0x9F ? t - 0x9F : t - 0x40 - (t > 0x7F);
    }
    uint32_t u = row < 120 ? uc_jis[row * 94 + cell] : 0;
    if (!u) return NO;
    APXBufChar(b, u);
  }
  return YES;
}
// The bytes of a character that is not ASCII, 0 when there are none.
static NSUInteger encode_japanese(uint32_t c, BOOL euc, uint8_t t[2]) {
  if (c >= 0xFF61 && c <= 0xFF9F) {
    t[0] = 0x8E;
    t[euc] = (uint8_t)(c - 0xFF61 + 0xA1);
    return euc ? 2 : 1;
  }
  for (uint32_t j = 0; j < (euc ? 94u : 120u) * 94; j++) {
    if (uc_jis[j] != c) continue;
    uint32_t row = j / 94, cell = j % 94;
    t[0] = (uint8_t)(euc ? row + 0xA1 : row / 2 + (row < 62 ? 0x81 : 0xC1));
    t[1] = (uint8_t)(euc ? cell + 0xA1 : row % 2 ? cell + 0x9F : cell + 0x40 + (cell >= 63));
    return 2;
  }
  return 0;
}
// RFC 1468 uses JIS X 0208. CP932 has extra rows and maps six punctuation
// characters differently. Only the two standard blocks belong on this wire.
static uint16_t jis0208(unsigned index) {
  static const uint16_t first[] = {0x301c, 0x2016};
  if (index == 32 || index == 33) return first[index - 32];
  if (index == 60) return 0x2212;
  if (index == 80) return 0xa2;
  if (index == 81) return 0xa3;
  if (index == 137) return 0xac;
  unsigned row = index / 94 + 1;
  return row <= 8 || (row >= 16 && row <= 84) ? uc_jis[index] : 0;
}
enum { JP_ASCII, JP_ROMAN, JP_DOUBLE };
static BOOL decode_iso2022(APXBuf *b, const uint8_t *s, NSUInteger n) {
  int mode = JP_ASCII;
  for (NSUInteger i = 0; i < n; i++) {
    uint8_t c = s[i];
    if (c == 0x1b) {
      if (n - i < 3) return NO;
      uint8_t a = s[i+1], z = s[i+2];
      if (a == '(' && (z == 'B' || z == 'J')) mode = z == 'B' ? JP_ASCII : JP_ROMAN;
      else if (a == '$' && (z == '@' || z == 'B')) mode = JP_DOUBLE;
      else return NO;
      i += 2;
    } else if (mode == JP_DOUBLE) {
      if (c < 0x21 || c > 0x7e || ++i == n || s[i] < 0x21 || s[i] > 0x7e) return NO;
      uint16_t u = jis0208((c - 0x21) * 94 + s[i] - 0x21);
      if (!u) return NO;
      APXBufChar(b, u);
    } else {
      if (c >= 128 || c == 14 || c == 15) return NO;
      APXBufChar(b, mode == JP_ROMAN && c == '\\' ? 0xa5 : mode == JP_ROMAN && c == '~' ? 0x203e : c);
    }
  }
  return YES;
}
// Leave each chunk independently decodable, including when getBytes: runs out of space.
static NSUInteger encode_iso2022(const APXStr *v, NSUInteger *i, NSUInteger end, BOOL lossy,
                                 uint8_t *out, NSUInteger max, BOOL *bad) {
  static const char shifts[][4] = {"\033(B", "\033(J", "\033$B"};
  int mode = JP_ASCII;
  NSUInteger used = 0;
  while (*i < end) {
    uint16_t c = APXAt(v, *i);
    uint8_t bytes[2] = {'?', 0};
    int next = JP_ASCII;
    if (c < 128 && c != 0x1b && c != 14 && c != 15) bytes[0] = (uint8_t)c;
    else if (c == 0xa5 || c == 0x203e) {
      next = JP_ROMAN;
      bytes[0] = c == 0xa5 ? '\\' : '~';
    } else {
      unsigned j = 0;
      while (j < 84 * 94 && jis0208(j) != c) j++;
      if (j < 84 * 94) {
        next = JP_DOUBLE;
        bytes[0] = 0x21 + j / 94;
        bytes[1] = 0x21 + j % 94;
      } else if (!lossy) { *bad = YES; break; }
    }
    NSUInteger size = next == JP_DOUBLE ? 2 : 1;
    if (out && size + (mode != next ? 3 : 0) + (next != JP_ASCII ? 3 : 0) > max - used) break;
    if (mode != next) {
      if (out) memcpy(out + used, shifts[next], 3);
      used += 3;
      mode = next;
    }
    if (out) memcpy(out + used, bytes, size);
    used += size;
    (*i)++;
  }
  if (mode != JP_ASCII) {
    if (out) memcpy(out + used, shifts[JP_ASCII], 3);
    used += 3;
  }
  return used;
}
static BOOL known_encoding(NSStringEncoding e) {
  if (e == NSASCIIStringEncoding || e == NSNonLossyASCIIStringEncoding || e == NSUTF8StringEncoding ||
      e == NSISOLatin1StringEncoding || is_utf16(e) || is_utf32(e) || byte_table(e) || is_japanese(e) || e == NSISO2022JPStringEncoding)
    return YES;
  char line[80];
  snprintf(line, sizeof line, "NSString: encoding %#lx", (unsigned long)e);
  apx_gap(line);
  return NO;
}
// Decodes into b; NO when the bytes are not valid in the encoding.
static BOOL decode(APXBuf *b, const uint8_t *s, NSUInteger n, NSStringEncoding e) {
  if (!known_encoding(e)) return NO;
  if (e == NSUTF8StringEncoding) {
    return buf_utf8(b, s, n, YES);
  } else if (is_utf16(e)) {
    BOOL big = e != NSUTF16LittleEndianStringEncoding;  // also without a byte order mark
    if (e == NSUnicodeStringEncoding && n >= 2 && (s[0] ^ s[1]) == 1 && (s[0] | s[1]) == 0xFF) {
      big = s[0] == 0xFE;
      s += 2;
      n -= 2;
    }
    for (NSUInteger i = 0; i + 1 < n; i += 2) {
      uint16_t c = big ? (uint16_t)(s[i] << 8 | s[i + 1]) : (uint16_t)(s[i + 1] << 8 | s[i]);
      if (c < 128) APXBufAscii(b, (char[]){(char)c}, 1);
      else APXBufUTF16(b, &c, 1);
    }
    return n % 2 == 0;
  } else if (is_utf32(e)) {
    BOOL big = e != NSUTF32LittleEndianStringEncoding;
    if (e == NSUTF32StringEncoding && n >= 4) {
      static const uint8_t le[4] = {0xFF, 0xFE, 0, 0}, be[4] = {0, 0, 0xFE, 0xFF};
      big = memcmp(s, le, 4) != 0;
      if (!big || !memcmp(s, be, 4)) { s += 4; n -= 4; }
    }
    for (NSUInteger i = 0; i + 3 < n; i += 4) {
      uint32_t c = big ? (uint32_t)s[i] << 24 | (uint32_t)s[i + 1] << 16 | (uint32_t)s[i + 2] << 8 | s[i + 3]
                       : (uint32_t)s[i + 3] << 24 | (uint32_t)s[i + 2] << 16 | (uint32_t)s[i + 1] << 8 | s[i];
      if (c > 0x10FFFF || (c >= 0xD800 && c < 0xE000)) return NO;
      APXBufChar(b, c);
    }
    return n % 4 == 0;
  }
  if (e == NSISO2022JPStringEncoding) return decode_iso2022(b, s, n);
  if (is_japanese(e)) return decode_japanese(b, s, n, e == NSJapaneseEUCStringEncoding);
  const uint16_t *table = byte_table(e);
  for (NSUInteger i = 0; i < n; i++) {
    if (s[i] < 128) { APXBufAscii(b, (const char *)s + i, 1); continue; }
    if (e == NSASCIIStringEncoding || e == NSNonLossyASCIIStringEncoding) return NO;
    uint32_t c = table ? table[s[i] - 128] : s[i];
    if (!c) return NO;
    APXBufChar(b, c);
  }
  return YES;
}
// Encodes from *i as much as fits in max bytes. Returns the bytes used; *i is left at the first unit not encoded, and
// *bad set when that one has no form in the encoding. out NULL: count only.
static NSUInteger encode(const APXStr *v, NSUInteger *i, NSUInteger end, NSStringEncoding e, BOOL lossy, uint8_t *out,
                         NSUInteger max, BOOL *bad) {
  NSUInteger used = 0;
  const uint16_t *table = byte_table(e);
  *bad = NO;
  if (e == NSISO2022JPStringEncoding) return encode_iso2022(v, i, end, lossy, out, max, bad);
  while (*i < end) {
    NSUInteger k = 1, n = 1;
    uint8_t t[8];
    if (is_utf16(e)) {
      uint16_t c = APXAt(v, *i);
      BOOL big = e == NSUTF16BigEndianStringEncoding;
      t[big] = (uint8_t)c;
      t[!big] = (uint8_t)(c >> 8);
      n = 2;
    } else {
      uint32_t c = APXCodePointAt(v, *i, &k);
      if (*i + k > end) { k = 1; c = APXAt(v, *i); }
      BOOL lone = c >= 0xD800 && c < 0xE000;
      if (is_utf32(e)) {
        if (lone) { if (!lossy) { *bad = YES; break; } c = 0xFFFD; }
        BOOL big = e == NSUTF32BigEndianStringEncoding;
        for (int j = 0; j < 4; j++) t[big ? 3 - j : j] = (uint8_t)(c >> 8 * j);
        n = 4;
      } else if (c < 128) {
        t[0] = (uint8_t)c;
      } else if (e == NSUTF8StringEncoding) {
        if (lone) { if (!lossy) { *bad = YES; break; } c = 0xFFFD; }
        if (c < 0x800) { t[0] = (uint8_t)(0xC0 | c >> 6); t[1] = 0x80 | (c & 63); n = 2;
        } else if (c < 0x10000) {
          t[0] = (uint8_t)(0xE0 | c >> 12);
          t[1] = 0x80 | (c >> 6 & 63);
          t[2] = 0x80 | (c & 63);
          n = 3;
        } else {
          t[0] = (uint8_t)(0xF0 | c >> 18);
          t[1] = 0x80 | (c >> 12 & 63);
          t[2] = 0x80 | (c >> 6 & 63);
          t[3] = 0x80 | (c & 63);
          n = 4;
        }
      } else if (is_japanese(e) && (n = encode_japanese(c, e == NSJapaneseEUCStringEncoding, t))) {
      } else {
        n = 1;
        int found = -1;
        if (e == NSISOLatin1StringEncoding && c < 256) found = (int)c;
        for (int j = 0; table && j < 128 && found < 0; j++) if (table[j] == c) found = j + 128;
        if (found < 0) {
          if (!lossy) { *bad = YES; break; }
          // The base letter when there is one ("é" to "e" in ASCII), otherwise "?"; marks alone vanish.
          uint32_t d[18];
          int dn = APXDecompose(c, YES, d);
          int cat = APXUnicodeCategory(d[0]);
          if (cat == UC_Mn || cat == UC_Me) { *i += k; continue; }
          static const struct {
            uint16_t c;
            char a;
          } near[] = {{0x2018, '\''}, {0x2019, '\''}, {0x201C, '"'}, {0x201D, '"'},
                      {0x2013, '-'},  {0x2014, '-'},  {0xA0, ' '}};
          found = d[0] < 128 ? (int)d[0] : '?';
          for (size_t j = 0; j < sizeof near / sizeof *near && dn == 1; j++) if (near[j].c == c) found = near[j].a;
        }
        t[0] = t[1] = (uint8_t)found;
        if (k == 2 && found == '?') n = 2;  // one for each half
      }
    }
    if (out && used + n > max) break;
    if (out) memcpy(out + used, t, n);
    used += n;
    *i += k;
  }
  return used;
}

@implementation NSString
+ (id)allocWithZone:(NSZone *)zone {
  return self == [NSString class] ? (id)&placeholder : class_createInstance(self, 0);
}
- (id)init { return [super init]; }
- (NSUInteger)length {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (unichar)characterAtIndex:(NSUInteger)i {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
// A subclass with storage of its own overrides the initializers it uses.
- (id)apxInitAscii:(const uint8_t *)s length:(NSUInteger)n {
  if (n) APXGap(self, _cmd, "an NSString subclass that does not store its characters");
  return [self init];
}
- (id)apxInitUTF16:(const uint16_t *)s length:(NSUInteger)n { return [self apxInitAscii:NULL length:n]; }
- (id)copyWithZone:(NSZone *)zone {
  APXStr v = APXStrOpen(self);
  NSString *s = !v.n ? @"" : v.w ? make16(v.w, v.n) : make(v.a, v.n, NO);
  APXStrClose(&v);
  return s;
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableString alloc] initWithString:self]; }
// What the Swift library asks of any string: its bytes when they lie in memory as they are, and a string in a pointer.
- (const char *)_fastCStringContents:(BOOL)nul { return NULL; }
- (const unichar *)_fastCharacterContents { return NULL; }
+ (id)newTaggedNSStringWithASCIIBytes_:(const char *)s length_:(NSInteger)n {
  const uint8_t *p = (const uint8_t *)s;
  if (!p || n < 0 || n > SHORT || !all_ascii8(p, n)) return nil;
  id old = objc_loadWeakRetained(short_source(p, n));
  if (old && L(old)->length == (NSUInteger)n && !memcmp(L(old)->bytes, p, n)) return old;
  [old release];
  return make(p, n, NO);
}
+ (BOOL)supportsSecureCoding { return YES; }
- (Class)classForCoder {
  return [self isKindOfClass:[NSMutableString class]] ? [NSMutableString class] : [NSString class];
}
- (id)initWithCoder:(NSCoder *)c { return [self initWithString:[c decodeObjectForKey:@"NS.string"] ?: @""]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:[[self copy] autorelease] forKey:@"NS.string"]; }
@end

@implementation NSString (NSStringStorageMethods)
- (id)apxTake:(APXBuf *)b {
  id s = b->wide ? [self apxInitUTF16:b->p length:b->len] : [self apxInitAscii:b->p length:b->len];
  APXBufFree(b);
  return s;
}
- (id)initWithCharacters:(const unichar *)s length:(NSUInteger)n { return [self apxInitUTF16:s length:n]; }
- (id)initWithCharactersNoCopy:(unichar *)s length:(NSUInteger)n freeWhenDone:(BOOL)release {
  self = [self apxInitUTF16:s length:n];
  if (release) free(s);
  return self;
}
- (id)initWithUTF8String:(const char *)s {
  if (!s) APXRaise(NSInvalidArgumentException, @"*** %@: NULL cString", APXMethodName(self, _cmd));
  return [self initWithBytes:s length:strlen(s) encoding:NSUTF8StringEncoding];
}
- (id)initWithCString:(const char *)s encoding:(NSStringEncoding)e {
  if (!s) APXRaise(NSInvalidArgumentException, @"*** %@: NULL cString", APXMethodName(self, _cmd));
  return [self initWithBytes:s length:strlen(s) encoding:e];
}
- (id)initWithBytes:(const void *)s length:(NSUInteger)n encoding:(NSStringEncoding)e {
  if (e != NSISO2022JPStringEncoding && !is_utf16(e) && !is_utf32(e) && known_encoding(e) && all_ascii8(s, n)) return [self apxInitAscii:s length:n];
  APXBuf b = {0};
  if (!decode(&b, s, n, e)) {
    APXBufFree(&b);
    [self release];
    return nil;
  }
  return [self apxTake:&b];
}
- (id)initWithBytesNoCopy:(void *)s length:(NSUInteger)n encoding:(NSStringEncoding)e freeWhenDone:(BOOL)release {
  self = [self initWithBytes:s length:n encoding:e];
  if (release && self) free(s);
  return self;
}
- (id)initWithData:(NSData *)data encoding:(NSStringEncoding)e {
  return [self initWithBytes:[data bytes] length:[data length] encoding:e];
}
- (id)initWithString:(NSString *)s {
  if (!s) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  APXStr v = APXStrOpen(s);
  self = v.w ? [self apxInitUTF16:v.w length:v.n] : [self apxInitAscii:v.a length:v.n];
  APXStrClose(&v);
  return self;
}
- (id)initWithFormat:(NSString *)format locale:(id)locale arguments:(va_list)args {
  if (!format) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  APXBuf b = {0};
  APXBufFormat(&b, format, locale, args);
  return [self apxTake:&b];
}
- (id)initWithFormat:(NSString *)format arguments:(va_list)args {
  return [self initWithFormat:format locale:nil arguments:args];
}
- (id)initWithFormat:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  self = [self initWithFormat:format locale:nil arguments:args];
  va_end(args);
  return self;
}
- (id)initWithFormat:(NSString *)format locale:(id)locale, ... {
  va_list args;
  va_start(args, locale);
  self = [self initWithFormat:format locale:locale arguments:args];
  va_end(args);
  return self;
}
// [bundle pathForResource:ofType:] answers nil for no file, and apps look at the result here.
static BOOL named(id file, NSError **error) {
  if (!file && error) *error = APXCocoaError(NSFileReadInvalidFileNameError, nil);
  return file != nil;
}
- (id)initWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)e error:(NSError **)error {
  if (!named(path, error)) { [self release]; return nil; }
  NSData *data = [NSData dataWithContentsOfFile:path options:0 error:error];
  if (!data) { [self release]; return nil; }
  const uint8_t *s = [data bytes];
  NSUInteger n = [data length];
  if (e == NSUTF8StringEncoding && n >= 3 && !memcmp(s, "\xEF\xBB\xBF", 3)) { s += 3; n -= 3; }
  id r = [self initWithBytes:s length:n encoding:e];
  if (!r && error) {
    *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadInapplicableStringEncodingError
                             userInfo:[NSDictionary dictionaryWithObjectsAndKeys:path, NSFilePathErrorKey,
                                           [NSNumber numberWithUnsignedInteger:e], NSStringEncodingErrorKey, nil]];
  }
  return r;
}
- (id)initWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)e error:(NSError **)error {
  if (!named(url, error)) { [self release]; return nil; }
  if ([url isFileURL]) return [self initWithContentsOfFile:[url path] encoding:e error:error];
  NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
  if (!data) { [self release]; return nil; }
  return [self initWithData:data encoding:e];
}
+ (id)string { return [[[self alloc] init] autorelease]; }
+ (id)stringWithString:(NSString *)s { return [[[self alloc] initWithString:s] autorelease]; }
+ (id)stringWithCharacters:(const unichar *)s length:(NSUInteger)n {
  return [[[self alloc] initWithCharacters:s length:n] autorelease];
}
+ (id)stringWithUTF8String:(const char *)s { return [[[self alloc] initWithUTF8String:s] autorelease]; }
+ (id)stringWithCString:(const char *)s encoding:(NSStringEncoding)e {
  return [[[self alloc] initWithCString:s encoding:e] autorelease];
}
+ (id)stringWithFormat:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  id s = [[[self alloc] initWithFormat:format locale:nil arguments:args] autorelease];
  va_end(args);
  return s;
}
+ (id)localizedStringWithFormat:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  id s = [[[self alloc] initWithFormat:format locale:[NSLocale currentLocale] arguments:args] autorelease];
  va_end(args);
  return s;
}
+ (id)stringWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)e error:(NSError **)error {
  return [[[self alloc] initWithContentsOfFile:path encoding:e error:error] autorelease];
}
+ (id)stringWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)e error:(NSError **)error {
  return [[[self alloc] initWithContentsOfURL:url encoding:e error:error] autorelease];
}
static NSStringEncoding guess_encoding(NSData *d) {
  const uint8_t *s = [d bytes];
  NSUInteger n = [d length];
  if (n >= 4 && (!memcmp(s, "\xFF\xFE\0\0", 4) || !memcmp(s, "\0\0\xFE\xFF", 4))) return NSUTF32StringEncoding;
  if (n >= 2 && (!memcmp(s, "\xFF\xFE", 2) || !memcmp(s, "\xFE\xFF", 2))) return NSUnicodeStringEncoding;
  APXBuf b = {0};
  BOOL utf8 = buf_utf8(&b, s, n, YES);
  APXBufFree(&b);
  return utf8 ? NSUTF8StringEncoding : NSWindowsCP1252StringEncoding;
}
+ (id)stringWithContentsOfFile:(NSString *)path usedEncoding:(NSStringEncoding *)used error:(NSError **)error {
  if (!named(path, error)) return nil;
  NSData *d = [NSData dataWithContentsOfFile:path options:0 error:error];
  if (!d) return nil;
  NSStringEncoding e = guess_encoding(d);
  if (used) *used = e;
  return [self stringWithContentsOfFile:path encoding:e error:error];
}
+ (id)stringWithContentsOfURL:(NSURL *)url usedEncoding:(NSStringEncoding *)used error:(NSError **)error {
  if (!named(url, error)) return nil;
  NSData *d = [NSData dataWithContentsOfURL:url options:0 error:error];
  if (!d) return nil;
  NSStringEncoding e = guess_encoding(d);
  if (used) *used = e;
  return [[[self alloc] initWithData:d encoding:e] autorelease];
}
+ (NSStringEncoding)stringEncodingForData:(NSData *)data encodingOptions:(NSDictionary *)opts
                          convertedString:(NSString **)string usedLossyConversion:(BOOL *)lossy {
  NSStringEncoding e = guess_encoding(data);
  if (lossy) *lossy = NO;
  NSString *s = [[[NSString alloc] initWithData:data encoding:e] autorelease];
  if (string) *string = s;
  return s ? e : 0;
}

- (const char *)UTF8String {
  APXStr v = APXStrOpen(self);
  const char *s = utf8_copy(&v);
  APXStrClose(&v);
  return s;
}
- (const char *)cString { return [self cStringUsingEncoding:NSASCIIStringEncoding]; }
- (const char *)cStringUsingEncoding:(NSStringEncoding)e {
  if (e == NSUTF8StringEncoding) return [self UTF8String];
  NSData *d = [self dataUsingEncoding:e];
  if (!d) return NULL;
  char *out = APXAutoreleasedBytes([d length] + 4);
  [d getBytes:out length:[d length]];
  return out;
}
- (NSData *)dataUsingEncoding:(NSStringEncoding)e { return [self dataUsingEncoding:e allowLossyConversion:NO]; }
- (NSData *)dataUsingEncoding:(NSStringEncoding)e allowLossyConversion:(BOOL)lossy {
  if (!known_encoding(e)) return nil;
  APXStr v = APXStrOpen(self);
  NSData *d = nil;
  if (!v.w && !is_utf16(e) && !is_utf32(e) && e != NSISO2022JPStringEncoding) {
    d = [NSData dataWithBytes:v.a length:v.n];
  } else {
    NSUInteger i = 0, bom = e == NSUnicodeStringEncoding ? 2 : e == NSUTF32StringEncoding ? 4 : 0;
    BOOL bad;
    NSUInteger n = encode(&v, &i, v.n, e, lossy, NULL, 0, &bad);
    if (!bad) {
      uint8_t *p = calloc(1, bom + n + 1);
      if (bom) { p[0] = 0xFF; p[1] = 0xFE; }
      i = 0;
      encode(&v, &i, v.n, e, lossy, p + bom, n, &bad);
      d = [NSData dataWithBytesNoCopy:p length:bom + n freeWhenDone:YES];
    }
  }
  APXStrClose(&v);
  return d;
}
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)e {
  APXStr v = APXStrOpen(self);
  NSUInteger i = 0;
  BOOL bad = !known_encoding(e);
  if (!bad && (v.w || e == NSISO2022JPStringEncoding)) encode(&v, &i, v.n, e, NO, NULL, 0, &bad);
  APXStrClose(&v);
  return !bad;
}
- (BOOL)getCString:(char *)out maxLength:(NSUInteger)max encoding:(NSStringEncoding)e {
  if (!max || !known_encoding(e)) return NO;
  APXStr v = APXStrOpen(self);
  NSUInteger i = 0;
  BOOL bad;
  NSUInteger n = encode(&v, &i, v.n, e, NO, (uint8_t *)out, max - 1, &bad);
  out[n] = 0;
  BOOL ok = !bad && i == v.n;
  APXStrClose(&v);
  return ok;
}
- (BOOL)getBytes:(void *)out maxLength:(NSUInteger)max usedLength:(NSUInteger *)used encoding:(NSStringEncoding)e
         options:(NSStringEncodingConversionOptions)opts range:(NSRange)r remainingRange:(NSRangePointer)left {
  APXStr v = APXStrOpen(self);
  CHECK_RANGE(r, v.n);
  NSUInteger i = r.location;
  BOOL bad = !known_encoding(e);
  // Without a buffer the bytes are only counted.
  NSUInteger n = bad ? 0 : encode(&v, &i, NSMaxRange(r), e, opts & NSStringEncodingConversionAllowLossy, out,
                                  out ? max : NSUIntegerMax, &bad);
  if (used) *used = n;
  if (left) *left = NSMakeRange(i, NSMaxRange(r) - i);
  APXStrClose(&v);
  return n > 0 || (!bad && !r.length);
}
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)e {
  if (!known_encoding(e)) return 0;
  APXStr v = APXStrOpen(self);
  NSUInteger i = 0, n;
  BOOL bad = NO;
  if (!v.w && !is_utf16(e) && !is_utf32(e) && e != NSISO2022JPStringEncoding) n = v.n;
  else n = encode(&v, &i, v.n, e, NO, NULL, 0, &bad);
  APXStrClose(&v);
  return bad ? 0 : n;
}
- (NSUInteger)maximumLengthOfBytesUsingEncoding:(NSStringEncoding)e {
  return [self length] * (e == NSISO2022JPStringEncoding ? 8 : is_japanese(e) ? 2 : e == NSUTF8StringEncoding ? 3 : is_utf16(e) ? 2 : is_utf32(e) ? 4 : 1);
}
- (NSStringEncoding)fastestEncoding {
  APXStr v = APXStrOpen(self);
  BOOL wide = v.w != NULL;
  APXStrClose(&v);
  return wide ? NSUnicodeStringEncoding : NSASCIIStringEncoding;
}
- (NSStringEncoding)smallestEncoding {
  return [self canBeConvertedToEncoding:NSASCIIStringEncoding]       ? NSASCIIStringEncoding
         : [self canBeConvertedToEncoding:NSISOLatin1StringEncoding] ? NSISOLatin1StringEncoding
                                                                     : NSUnicodeStringEncoding;
}
+ (const NSStringEncoding *)availableStringEncodings {
  static const NSStringEncoding all[] = {NSUTF8StringEncoding,
                                         NSASCIIStringEncoding,
                                         NSNEXTSTEPStringEncoding,
                                         NSISO2022JPStringEncoding,
                                         NSJapaneseEUCStringEncoding,
                                         NSShiftJISStringEncoding,
                                         NSISOLatin1StringEncoding,
                                         NSISOLatin2StringEncoding,
                                         NSMacOSRomanStringEncoding,
                                         NSWindowsCP1250StringEncoding,
                                         NSWindowsCP1251StringEncoding,
                                         NSWindowsCP1252StringEncoding,
                                         NSWindowsCP1253StringEncoding,
                                         NSWindowsCP1254StringEncoding,
                                         NSUnicodeStringEncoding,
                                         NSUTF16BigEndianStringEncoding,
                                         NSUTF16LittleEndianStringEncoding,
                                         NSUTF32StringEncoding,
                                         NSUTF32BigEndianStringEncoding,
                                         NSUTF32LittleEndianStringEncoding,
                                         0};
  return all;
}
+ (NSStringEncoding)defaultCStringEncoding { return NSMacOSRomanStringEncoding; }
+ (NSString *)localizedNameOfStringEncoding:(NSStringEncoding)e {
  switch (e) {
    case NSUTF8StringEncoding: return @"Unicode (UTF-8)";
    case NSASCIIStringEncoding: return @"Western (ASCII)";
    case NSISOLatin1StringEncoding: return @"Western (ISO Latin 1)";
    case NSWindowsCP1252StringEncoding: return @"Western (Windows Latin 1)";
    case NSMacOSRomanStringEncoding: return @"Western (Mac OS Roman)";
    case NSUnicodeStringEncoding: return @"Unicode (UTF-16)";
    default: return [NSString stringWithFormat:@"Encoding %#lx", (unsigned long)e];
  }
}
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically encoding:(NSStringEncoding)e error:(NSError **)error {
  NSData *d = [self dataUsingEncoding:e];
  if (!d) {
    if (error) {
      *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInapplicableStringEncodingError
                               userInfo:[NSDictionary dictionaryWithObject:path forKey:NSFilePathErrorKey]];
    }
    return NO;
  }
  return [d writeToFile:path options:atomically ? NSDataWritingAtomic : 0 error:error];
}
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically encoding:(NSStringEncoding)e error:(NSError **)error {
  return [self writeToFile:[url path] atomically:atomically encoding:e error:error];
}

- (void)getCharacters:(unichar *)out { [self getCharacters:out range:NSMakeRange(0, [self length])]; }
- (void)getCharacters:(unichar *)out range:(NSRange)r {
  NSUInteger n = [self length];
  CHECK_RANGE(r, n);
  for (NSUInteger i = 0; i < r.length; i++) out[i] = [self characterAtIndex:r.location + i];
}
- (NSUInteger)hash {
  APXStr v = APXStrOpen(self);
  NSUInteger h = hash_view(&v);
  APXStrClose(&v);
  return h;
}
- (BOOL)isEqual:(id)other {
  return self == other || (other && [other isKindOfClass:[NSString class]] && [self isEqualToString:other]);
}
- (BOOL)isEqualToString:(NSString *)other {
  if (self == other) return YES;
  if (!other) return NO;
  APXStr a = APXStrOpen(self), b = APXStrOpen(other);
  BOOL same = a.n == b.n;
  if (same && a.n) {
    if (a.w && b.w) same = !memcmp(a.w, b.w, a.n * 2);
    else if (!a.w && !b.w) same = !memcmp(a.a, b.a, a.n);
    else for (NSUInteger i = 0; i < a.n && same; i++) same = APXAt(&a, i) == APXAt(&b, i);
  }
  APXStrClose(&a);
  APXStrClose(&b);
  return same;
}
- (NSString *)description { return self; }
- (NSString *)debugDescription { return self; }
- (NSString *)substringWithRange:(NSRange)r {
  NSUInteger n = [self length];
  CHECK_RANGE(r, n);
  if (!r.length) return @"";
  if (r.length == n && is_layout(self) && !(L(self)->flags & MUTABLE)) return [[self retain] autorelease];
  APXStr v = APXStrOpen(self);
  NSString *s =
      v.w ? APXStringUTF16(v.w + r.location, r.length) : APXStringASCII((const char *)v.a + r.location, r.length);
  APXStrClose(&v);
  return s;
}
- (NSString *)substringFromIndex:(NSUInteger)i {
  NSUInteger n = [self length];
  if (i > n)
    APXRaise(NSRangeException, @"*** %@: Index %lu out of bounds; string length %lu", APXMethodName(self, _cmd),
             (unsigned long)i, (unsigned long)n);
  return [self substringWithRange:NSMakeRange(i, n - i)];
}
- (NSString *)substringToIndex:(NSUInteger)i {
  NSUInteger n = [self length];
  if (i > n)
    APXRaise(NSRangeException, @"*** %@: Index %lu out of bounds; string length %lu", APXMethodName(self, _cmd),
             (unsigned long)i, (unsigned long)n);
  return [self substringWithRange:NSMakeRange(0, i)];
}
- (NSString *)stringByAppendingString:(NSString *)s {
  if (!s) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  APXBuf b = {0};
  APXBufStr(&b, self);
  APXBufStr(&b, s);
  return APXBufString(&b);
}
- (NSString *)stringByAppendingFormat:(NSString *)format, ... {
  APXBuf b = {0};
  APXBufStr(&b, self);
  va_list args;
  va_start(args, format);
  APXBufFormat(&b, format, nil, args);
  va_end(args);
  return APXBufString(&b);
}
@end

@implementation NSSimpleCString
@end
@implementation NSConstantString
@end

@implementation NSMutableString
+ (id)allocWithZone:(NSZone *)zone {
  return class_createInstance(self == [NSMutableString class] ? [__NSCFString class] : self, 0);
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (id)apxInitUTF16:(const uint16_t *)s length:(NSUInteger)n {
  if ((self = [self init]) && n) [self replaceCharactersInRange:NSMakeRange(0, 0) withString:APXStringUTF16(s, n)];
  return self;
}
- (id)apxInitAscii:(const uint8_t *)s length:(NSUInteger)n {
  if ((self = [self init]) && n)
    [self replaceCharactersInRange:NSMakeRange(0, 0) withString:APXStringASCII((const char *)s, n)];
  return self;
}
@end
@implementation NSMutableString (NSMutableStringExtensionMethods)
- (id)initWithCapacity:(NSUInteger)n { return [self init]; }
+ (id)stringWithCapacity:(NSUInteger)n { return [[[self alloc] initWithCapacity:n] autorelease]; }
- (void)insertString:(NSString *)s atIndex:(NSUInteger)i {
  if (i > [self length])
    APXRaise(NSRangeException, @"*** %@: Range or index out of bounds", APXMethodName(self, _cmd));
  [self replaceCharactersInRange:NSMakeRange(i, 0) withString:s];
}
- (void)deleteCharactersInRange:(NSRange)r { [self replaceCharactersInRange:r withString:@""]; }
- (void)appendString:(NSString *)s { [self replaceCharactersInRange:NSMakeRange([self length], 0) withString:s]; }
- (void)appendFormat:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  APXBuf b = {0};
  APXBufFormat(&b, format, nil, args);
  va_end(args);
  [self appendString:APXBufString(&b)];
}
- (void)setString:(NSString *)s {
  if (!s) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  [self replaceCharactersInRange:NSMakeRange(0, [self length]) withString:s];
}
- (NSUInteger)replaceOccurrencesOfString:(NSString *)target withString:(NSString *)with
                                 options:(NSStringCompareOptions)opts range:(NSRange)r {
  if (!target || !with) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  CHECK_RANGE(r, [self length]);
  if (opts & NSRegularExpressionSearch) {
    NSRegularExpressionOptions o = opts & NSCaseInsensitiveSearch ? NSRegularExpressionCaseInsensitive : 0;
    return [[NSRegularExpression regularExpressionWithPattern:target options:o error:NULL]
        replaceMatchesInString:self options:opts & NSAnchoredSearch ? NSMatchingAnchored : 0 range:r withTemplate:with];
  }
  NSString *old = [[self copy] autorelease];
  APXBuf b = {0};
  NSUInteger count = 0, at = r.location, end = NSMaxRange(r);
  APXBufRange(&b, old, NSMakeRange(0, at));
  if (opts & NSBackwardsSearch && opts & NSAnchoredSearch) {
    NSRange f = [old rangeOfString:target options:opts range:r];
    if (f.length) { [self replaceCharactersInRange:f withString:with]; count = 1; }
    APXBufFree(&b);
    return count;
  }
  while (at < end) {
    NSRange f = [old rangeOfString:target options:opts & ~(NSUInteger)NSBackwardsSearch
                             range:NSMakeRange(at, end - at)];
    if (!f.length) break;
    APXBufRange(&b, old, NSMakeRange(at, f.location - at));
    APXBufStr(&b, with);
    at = NSMaxRange(f);
    count++;
  }
  if (count) {
    APXBufRange(&b, old, NSMakeRange(at, [old length] - at));
    [self setString:APXBufString(&b)];
  } else {
    APXBufFree(&b);
  }
  return count;
}
- (BOOL)applyTransform:(NSStringTransform)t reverse:(BOOL)reverse range:(NSRange)r updatedRange:(NSRangePointer)out {
  CHECK_RANGE(r, [self length]);
  NSString *s = [[self substringWithRange:r] stringByApplyingTransform:t reverse:reverse];
  if (!s) return NO;
  [self replaceCharactersInRange:r withString:s];
  if (out) *out = NSMakeRange(r.location, [s length]);
  return YES;
}
@end

// ---- Unicode properties ----
static int run_value(const uint32_t *table, size_t n, uint32_t cp) {  // entries: (first code point << 8) | value
  size_t lo = 0, hi = n;
  while (hi - lo > 1) {
    size_t mid = (lo + hi) / 2;
    if (table[mid] >> 8 <= cp) lo = mid;
    else hi = mid;
  }
  return table[lo] >> 8 <= cp ? (int)(table[lo] & 0xFF) : 0;
}
#define COUNT(t) (sizeof(t) / sizeof *(t))
int APXUnicodeCategory(uint32_t cp) {
  static uint8_t low[0x250];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (uint32_t i = 0; i < sizeof low; i++) low[i] = (uint8_t)run_value(uc_cats, COUNT(uc_cats), i);
  });
  return cp < sizeof low ? low[cp] : cp > 0x10FFFF ? UC_Cn : run_value(uc_cats, COUNT(uc_cats), cp);
}
int APXCombiningClass(uint32_t cp) { return cp < 0x300 ? 0 : run_value(uc_ccc, COUNT(uc_ccc), cp); }
static uint32_t map_case(const UcCase *t, size_t n, uint32_t cp) {
  size_t lo = 0, hi = n;
  while (lo < hi) {
    size_t mid = (lo + hi) / 2;
    if (cp < t[mid].first) hi = mid;
    else if (cp > t[mid].last) lo = mid + 1;
    else return (cp - t[mid].first) % t[mid].step ? cp : (uint32_t)((int32_t)cp + t[mid].delta);
  }
  return cp;
}
uint32_t APXToLower(uint32_t cp) {
  return cp < 128 ? cp >= 'A' && cp <= 'Z' ? cp + 32 : cp : map_case(uc_lower, COUNT(uc_lower), cp);
}
uint32_t APXToUpper(uint32_t cp) {
  return cp < 128 ? cp >= 'a' && cp <= 'z' ? cp - 32 : cp : map_case(uc_upper, COUNT(uc_upper), cp);
}
int APXUpperSpecial(uint32_t cp, uint32_t *out) {
  if (cp < 0xDF || cp > 0xFFFF) return 0;
  for (size_t i = 0; i < COUNT(uc_upper_special); i += 4) {
    if (uc_upper_special[i] != cp) continue;
    int n = 0;
    for (int j = 1; j < 4 && uc_upper_special[i + j]; j++) out[n++] = uc_upper_special[i + j];
    return n;
  }
  return 0;
}
static const uint32_t *canon_entry(uint32_t cp) {
  size_t lo = 0, hi = COUNT(uc_canon) / 3;
  while (lo < hi) {
    size_t mid = (lo + hi) / 2;
    uint32_t c = uc_canon[mid * 3] & 0x7FFFFFFF;
    if (c == cp) return uc_canon + mid * 3;
    if (c < cp) lo = mid + 1;
    else hi = mid;
  }
  return NULL;
}
int APXDecompose(uint32_t cp, BOOL compat, uint32_t *out) {
  if (cp < 0xA0) { out[0] = cp; return 1; }
  if (cp >= 0xAC00 && cp < 0xD7A4) {
    uint32_t s = cp - 0xAC00;
    out[0] = 0x1100 + s / 588;
    out[1] = 0x1161 + s % 588 / 28;
    if (s % 28) out[2] = 0x11A7 + s % 28;
    return s % 28 ? 3 : 2;
  }
  if (compat) {
    for (size_t i = 0; i < COUNT(uc_compat); i += 2u + uc_compat[i + 1]) {
      if (uc_compat[i] > cp) break;
      if (uc_compat[i] != cp) continue;
      for (int j = 0; j < uc_compat[i + 1]; j++) out[j] = uc_compat[i + 2 + (size_t)j];
      return uc_compat[i + 1];
    }
  }
  const uint32_t *e = canon_entry(cp);
  if (!e) { out[0] = cp; return 1; }
  int n = APXDecompose(e[1], compat, out);
  if (e[2]) n += APXDecompose(e[2], compat, out + n);
  return n;
}
uint32_t APXCompose(uint32_t a, uint32_t b) {
  if (a >= 0x1100 && a < 0x1113 && b >= 0x1161 && b < 0x1176) return 0xAC00 + ((a - 0x1100) * 21 + b - 0x1161) * 28;
  if (a >= 0xAC00 && a < 0xD7A4 && (a - 0xAC00) % 28 == 0 && b > 0x11A7 && b < 0x11C3) return a + b - 0x11A7;
  static uint32_t *sorted;  // the composing entries by (first, second)
  static size_t n;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    sorted = malloc(sizeof uc_canon);
    for (size_t i = 0; i < COUNT(uc_canon); i += 3)
      if (uc_canon[i] >> 31) { memcpy(sorted + n * 3, uc_canon + i, 12); n++; }
    qsort_b(sorted, n, 12, ^int(const void *x, const void *y) {
      const uint32_t *p = x, *q = y;
      return p[1] != q[1] ? (p[1] < q[1] ? -1 : 1) : p[2] != q[2] ? (p[2] < q[2] ? -1 : 1) : 0;
    });
  });
  size_t lo = 0, hi = n;
  while (lo < hi) {
    size_t mid = (lo + hi) / 2;
    const uint32_t *e = sorted + mid * 3;
    if (e[1] == a && e[2] == b) return e[0] & 0x7FFFFFFF;
    if (e[1] < a || (e[1] == a && e[2] < b)) lo = mid + 1;
    else hi = mid;
  }
  return 0;
}
BOOL APXIsWhitespace(uint32_t c, BOOL newlines) {
  if (c == ' ' || c == '\t') return YES;
  if (newlines && ((c >= 0xA && c <= 0xD) || c == 0x85 || c == 0x2028 || c == 0x2029)) return YES;
  return c >= 0xA0 && APXUnicodeCategory(c) == UC_Zs;
}

// Swift's strings answer -hash with these: the first for any string's characters, the second for bytes of ASCII.
CFHashCode CFStringHashNSString(CFStringRef s) { return hash_of((id)s); }
CFHashCode CFStringHashCString(const uint8_t *bytes, CFIndex n) {
  APXStr v = {.a = bytes, .n = (NSUInteger)n};
  return hash_view(&v);
}
