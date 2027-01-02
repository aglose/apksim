// What the parts of Foundation share: string access and building, number types, hash tables, errors.
#ifndef APX_FOUNDATION_PRIVATE_H
#define APX_FOUNDATION_PRIVATE_H
#import <Foundation/Foundation.h>
#include <objc/objc-internal.h>
#include "apx.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
NS_ASSUME_NONNULL_BEGIN

// ---- Raising, gaps ----
FOUNDATION_EXPORT void APXRaise(NSExceptionName name, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3)
    __attribute__((noreturn, cold));
// apx_gap with "-[Class selector]: what"; use APXGap(self, _cmd, "what").
FOUNDATION_EXPORT void APXGap(id _Nullable self, SEL cmd, const char *what);
FOUNDATION_EXPORT NSString *APXMethodName(id self, SEL cmd);  // "-[NSFoo bar:]", for exception texts

// ---- Reading a string quickly ----
// A view of a string's characters: 8-bit (ASCII only) or UTF-16. Valid until the string changes or is released.
typedef struct { const uint8_t *_Nullable a; const uint16_t *_Nullable w; NSUInteger n; void *_Nullable own; } APXStr;
FOUNDATION_EXPORT APXStr APXStrOpen(NSString *_Nullable s);  // nil gives an empty view
NS_INLINE void APXStrClose(APXStr *s) { if (s->own) free(s->own); }
NS_INLINE unichar APXAt(const APXStr *s, NSUInteger i) { return s->w ? s->w[i] : s->a[i]; }
FOUNDATION_EXPORT uint32_t APXCodePointAt(const APXStr *s, NSUInteger i, NSUInteger *size);  // size: 1 or 2 units

// ---- Building a string ----
// Zero-initialize, append, then APXBufString (which empties it) or APXBufFree. NUL-terminated while 8-bit.
typedef struct { void *_Nullable p; NSUInteger len, cap; int wide; } APXBuf;
FOUNDATION_EXPORT void APXBufReserve(APXBuf *b, NSUInteger more);
FOUNDATION_EXPORT void APXBufAscii(APXBuf *b, const char *s, NSUInteger n);  // ASCII bytes only
FOUNDATION_EXPORT void APXBufUTF16(APXBuf *b, const uint16_t *s, NSUInteger n);
FOUNDATION_EXPORT void APXBufUTF8(APXBuf *b, const char *s, NSUInteger n);  // invalid bytes become U+FFFD
FOUNDATION_EXPORT void APXBufChar(APXBuf *b, uint32_t codePoint);
FOUNDATION_EXPORT void APXBufStr(APXBuf *b, NSString *_Nullable s);
FOUNDATION_EXPORT void APXBufRange(APXBuf *b, NSString *s, NSRange r);
FOUNDATION_EXPORT NSString *APXBufString(APXBuf *b);  // autoreleased, immutable
FOUNDATION_EXPORT void APXBufFree(APXBuf *b);
FOUNDATION_EXPORT NSString *APXStringASCII(const char *s, NSUInteger n);  // autoreleased; ASCII bytes only
FOUNDATION_EXPORT NSString *APXCreateWideString(const uint16_t *s, NSUInteger n) NS_RETURNS_RETAINED;
FOUNDATION_EXPORT NSString *APXStringUTF16(const uint16_t *s, NSUInteger n);
FOUNDATION_EXPORT NSString *_Nullable APXStringUTF8(const char *s, NSUInteger n);  // nil when the bytes are not UTF-8
// printf with %@ into b. locale nil: no grouping, "." as the decimal separator.
FOUNDATION_EXPORT void APXBufFormat(APXBuf *b, NSString *format, id _Nullable locale, va_list args);

// ---- Unicode ----
enum {
  UC_Cn, UC_Lu, UC_Ll, UC_Lt, UC_Lm, UC_Lo, UC_Mn, UC_Mc, UC_Me, UC_Nd, UC_Nl, UC_No, UC_Pc, UC_Pd, UC_Ps, UC_Pe, UC_Pi,
  UC_Pf, UC_Po, UC_Sm, UC_Sc, UC_Sk, UC_So, UC_Zs, UC_Zl, UC_Zp, UC_Cc, UC_Cf, UC_Cs, UC_Co
};
FOUNDATION_EXPORT int APXUnicodeCategory(uint32_t cp);  // UC_*
FOUNDATION_EXPORT uint32_t APXToLower(uint32_t cp);     // simple mappings
FOUNDATION_EXPORT uint32_t APXToUpper(uint32_t cp);
FOUNDATION_EXPORT int APXCombiningClass(uint32_t cp);
// Full decomposition of one code point into out (room for 18); returns the count. compat: NFKD instead of NFD.
FOUNDATION_EXPORT int APXDecompose(uint32_t cp, BOOL compat, uint32_t *out);
FOUNDATION_EXPORT BOOL APXIsWhitespace(uint32_t cp, BOOL newlines);
// strtod on the longest numeric prefix, "." only, no hex, no inf/nan; *used = characters read (0: no number).
FOUNDATION_EXPORT double APXParseDouble(const APXStr *s, NSUInteger from, NSUInteger *used);

// ---- Numbers ----
FOUNDATION_EXPORT BOOL APXIsBool(id _Nullable n);  // one of the two boolean singletons
// 'q' (signed, in *i), 'Q' (above INT64_MAX, in *u) or 'd' (in *d); the pointers may be NULL. Any NSNumber.
FOUNDATION_EXPORT int APXNumberValue(NSNumber *n, long long *_Nullable i, unsigned long long *_Nullable u,
                                     double *_Nullable d);
FOUNDATION_EXPORT NSString *APXDoubleString(double d);  // shortest text that reads back
// Size of a type encoding; *align as well. 0 for void or something unknown.
FOUNDATION_EXPORT NSUInteger APXTypeSize(const char *type, NSUInteger *_Nullable align,
                                         const char *_Nonnull *_Nullable end);
// How many float registers a value of the type travels in: 1 for a number, 1...4 for a structure or an array of nothing
// but floats or nothing but doubles (*size: 4 or 8), 0 for anything else.
FOUNDATION_EXPORT int APXFloatRegisters(const char *type, int *size);

// ---- Other ----
// Memory that lives as long as the current autorelease pool.
FOUNDATION_EXPORT void *APXAutoreleasedBytes(NSUInteger size) __attribute__((returns_nonnull));
FOUNDATION_EXPORT NSError *APXPosixError(int err, NSString *_Nullable path, BOOL writing);  // NSCocoaErrorDomain
FOUNDATION_EXPORT NSError *APXCocoaError(NSInteger code, NSString *_Nullable debugDescription);
FOUNDATION_EXPORT const char *_Nullable APXImageOf(const void *address);  // the path of the loaded image it lies in
FOUNDATION_EXPORT NSString *APXDataDir(void);  // the app container, as NSHomeDirectory
// The text of an object inside a container's or a property list's -description: quoted when it is a string that needs
// it.
FOUNDATION_EXPORT NSString *APXNestedDescription(id object, id _Nullable locale, NSUInteger indent);

// CFDictionarySetValue: a key that is not a string is kept, not copied.
FOUNDATION_EXPORT void APXDictionarySet(NSMutableDictionary *d, id key, id value);
// A deep copy of a property list, +1. mutable: the containers; leaves: strings and data as well. nil: not one.
FOUNDATION_EXPORT id _Nullable APXPlistCopy(id plist, BOOL mutable, BOOL leaves) NS_RETURNS_RETAINED;

FOUNDATION_EXPORT NSArray<NSString *> *APXCallSymbols(NSArray<NSNumber *> *_Nullable addresses);

// What each public class with constant data is matched by.
@interface __NSCFString : NSMutableString {  // the immutable ones too, as on iOS: they raise when they are to change
  @package
  uint64_t _flags;
  void *_bytes;
  NSUInteger _length;
  NSUInteger _more;  // the hash of an immutable one; of a mutable one the units allocated, one more than can be used
}
@end
@interface __NSCFConstantString : __NSCFString
@end
@interface __NSCFBoolean : NSNumber
@end

NS_ASSUME_NONNULL_END
#endif
