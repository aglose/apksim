// CFString: the functions, on Foundation's strings. APX_NO_ARC
#import "Foundation_Private.h"

const CFStringRef kCFStringTransformToLatin = (CFStringRef) @"Any-Latin",
                  kCFStringTransformStripCombiningMarks = (CFStringRef) @"NFD; [:M:] Remove; NFC",
                  kCFStringTransformStripDiacritics = (CFStringRef) @"NFD; [:Diacritic:] Remove; NFC",
                  kCFStringTransformFullwidthHalfwidth = (CFStringRef) @"Fullwidth-Halfwidth",
                  kCFStringTransformToXMLHex = (CFStringRef) @"Any-Hex/XML",
                  kCFStringTransformToUnicodeName = (CFStringRef) @"Any-Name";
#define S(s) ((NSString *)(s))
#define M(s) ((NSMutableString *)(s))
static NSRange ns(CFRange r) { return NSMakeRange((NSUInteger)r.location, (NSUInteger)r.length); }
static CFRange cf(NSRange r) {
  return r.location == NSNotFound ? CFRangeMake(kCFNotFound, 0) : CFRangeMake((CFIndex)r.location, (CFIndex)r.length);
}

// ---- Encodings ----
static const struct { CFStringEncoding cf; NSStringEncoding ns; const char *iana;
} encodings[] = {{kCFStringEncodingUTF8, NSUTF8StringEncoding, "utf-8"},
                 {kCFStringEncodingASCII, NSASCIIStringEncoding, "us-ascii"},
                 {kCFStringEncodingISOLatin1, NSISOLatin1StringEncoding, "iso-8859-1"},
                 {kCFStringEncodingUnicode, NSUnicodeStringEncoding, "utf-16"},
                 {kCFStringEncodingWindowsLatin1, NSWindowsCP1252StringEncoding, "windows-1252"},
                 {kCFStringEncodingMacRoman, NSMacOSRomanStringEncoding, "macintosh"},
                 {0x0202, NSISOLatin2StringEncoding, "iso-8859-2"},
                 {0x0501, NSWindowsCP1250StringEncoding, "windows-1250"},
                 {0x0502, NSWindowsCP1251StringEncoding, "windows-1251"},
                 {0x0503, NSWindowsCP1253StringEncoding, "windows-1253"},
                 {0x0504, NSWindowsCP1254StringEncoding, "windows-1254"},
                 {0x0420, NSShiftJISStringEncoding, "cp932"},
                 {0x0A01, NSShiftJISStringEncoding, "shift_jis"},
                 {0x0920, NSJapaneseEUCStringEncoding, "euc-jp"},
                 {0x0820, NSISO2022JPStringEncoding, "iso-2022-jp"},
                 {0x0B01, NSNEXTSTEPStringEncoding, "x-nextstep"},
                 {0x0BFF, NSNonLossyASCIIStringEncoding, NULL},
                 {33, NSSymbolStringEncoding, NULL},
                 {kCFStringEncodingUTF16BE, NSUTF16BigEndianStringEncoding, "utf-16be"},
                 {kCFStringEncodingUTF16LE, NSUTF16LittleEndianStringEncoding, "utf-16le"},
                 {kCFStringEncodingUTF32, NSUTF32StringEncoding, "utf-32"},
                 {kCFStringEncodingUTF32BE, NSUTF32BigEndianStringEncoding, "utf-32be"},
                 {kCFStringEncodingUTF32LE, NSUTF32LittleEndianStringEncoding, "utf-32le"}};
enum { ENCODINGS = sizeof encodings / sizeof *encodings };
unsigned long CFStringConvertEncodingToNSStringEncoding(CFStringEncoding e) {
  for (int i = 0; i < ENCODINGS; i++) if (encodings[i].cf == e) return encodings[i].ns;
  return 0x80000000u | e;
}
CFStringEncoding CFStringConvertNSStringEncodingToEncoding(unsigned long e) {
  for (int i = 0; i < ENCODINGS; i++) if (encodings[i].ns == e) return encodings[i].cf;
  return e & 0x80000000u ? (CFStringEncoding)(e & ~0x80000000ul) : kCFStringEncodingInvalidId;
}
CFStringEncoding CFStringConvertIANACharSetNameToEncoding(CFStringRef name) {
  const char *n = name ? [S(name) UTF8String] : "";
  static const struct { const char *name; CFStringEncoding e;
  } also[] = {{"utf8", kCFStringEncodingUTF8},
              {"ascii", kCFStringEncodingASCII},
              {"latin1", kCFStringEncodingISOLatin1},
              {"iso_8859-1", kCFStringEncodingISOLatin1},
              {"iso8859-1", kCFStringEncodingISOLatin1},
              {"cp1252", kCFStringEncodingWindowsLatin1},
              {"utf16", kCFStringEncodingUnicode},
              {"x-mac-roman", kCFStringEncodingMacRoman},
              {"sjis", 0x0A01},
              {"x-sjis", 0x0A01}};
  for (int i = 0; i < ENCODINGS; i++)
    if (encodings[i].iana && !strcasecmp(encodings[i].iana, n)) return encodings[i].cf;
  for (unsigned i = 0; i < sizeof also / sizeof *also; i++) if (!strcasecmp(also[i].name, n)) return also[i].e;
  return kCFStringEncodingInvalidId;
}
CFStringRef CFStringConvertEncodingToIANACharSetName(CFStringEncoding e) {
  static CFStringRef names[ENCODINGS];
  for (int i = 0; i < ENCODINGS; i++) {
    if (encodings[i].cf != e || !encodings[i].iana) continue;
    if (!names[i]) names[i] = (CFStringRef)[[NSString alloc] initWithUTF8String:encodings[i].iana];
    return names[i];
  }
  return NULL;
}
#define NSENC(e) CFStringConvertEncodingToNSStringEncoding(e)
Boolean CFStringIsEncodingAvailable(CFStringEncoding e) { return [@"a" canBeConvertedToEncoding:NSENC(e)]; }
CFStringEncoding CFStringGetSystemEncoding(void) { return kCFStringEncodingUTF8; }
CFStringEncoding CFStringGetFastestEncoding(CFStringRef s) {
  return CFStringConvertNSStringEncodingToEncoding([S(s) fastestEncoding]);
}

// ---- Making them ----
CFStringRef CFStringCreateWithBytes(CFAllocatorRef a, const UInt8 *bytes, CFIndex n, CFStringEncoding e,
                                    Boolean external) {
  if (!bytes && n) return NULL;
  if (external && e == kCFStringEncodingUTF8 && n >= 3 && !memcmp(bytes, "\xEF\xBB\xBF", 3)) { bytes += 3; n -= 3; }
  if (!external && e == kCFStringEncodingUnicode) e = kCFStringEncodingUTF16LE;  // no byte order mark to look for
  if (!external && e == kCFStringEncodingUTF32) e = kCFStringEncodingUTF32LE;
  return (CFStringRef)[[NSString alloc] initWithBytes:bytes length:(NSUInteger)n encoding:NSENC(e)];
}
CFStringRef CFStringCreateWithCString(CFAllocatorRef a, const char *s, CFStringEncoding e) {
  return s ? CFStringCreateWithBytes(a, (const UInt8 *)s, (CFIndex)strlen(s), e, false) : NULL;
}
CFStringRef CFStringCreateWithCharacters(CFAllocatorRef a, const UniChar *c, CFIndex n) {
  return (CFStringRef)[[NSString alloc] initWithCharacters:c length:(NSUInteger)n];
}
// "No copy" is a permission. The bytes are copied, and freed at once when the string was to own them.
CFStringRef CFStringCreateWithBytesNoCopy(CFAllocatorRef a, const UInt8 *bytes, CFIndex n, CFStringEncoding e,
                                          Boolean external, CFAllocatorRef deallocator) {
  CFStringRef s = CFStringCreateWithBytes(a, bytes, n, e, external);
  if (s) CFAllocatorDeallocate(deallocator, (void *)bytes);
  return s;
}
CFStringRef CFStringCreateWithCStringNoCopy(CFAllocatorRef a, const char *c, CFStringEncoding e,
                                            CFAllocatorRef deallocator) {
  return CFStringCreateWithBytesNoCopy(a, (const UInt8 *)c, (CFIndex)strlen(c), e, false, deallocator);
}
CFStringRef CFStringCreateWithCharactersNoCopy(CFAllocatorRef a, const UniChar *c, CFIndex n,
                                               CFAllocatorRef deallocator) {
  if (n < 0 || (!c && n) || (NSUInteger)n > (NSUIntegerMax - 2) / 2) return NULL;
  CFStringRef s = (CFStringRef)APXCreateWideString(c, (NSUInteger)n);
  CFAllocatorDeallocate(deallocator, (void *)c);
  return s;
}
CFStringRef CFStringCreateWithSubstring(CFAllocatorRef a, CFStringRef s, CFRange r) {
  return (CFStringRef)[[S(s) substringWithRange:ns(r)] copy];
}
CFStringRef CFStringCreateCopy(CFAllocatorRef a, CFStringRef s) { return (CFStringRef)[S(s) copy]; }
CFStringRef CFStringCreateWithFormatAndArguments(CFAllocatorRef a, CFDictionaryRef options, CFStringRef format,
                                                 va_list args) {
  return (CFStringRef)[[NSString alloc] initWithFormat:S(format) arguments:args];
}
CFStringRef CFStringCreateWithFormat(CFAllocatorRef a, CFDictionaryRef options, CFStringRef format, ...) {
  va_list args;
  va_start(args, format);
  CFStringRef s = CFStringCreateWithFormatAndArguments(a, options, format, args);
  va_end(args);
  return s;
}
CFMutableStringRef CFStringCreateMutable(CFAllocatorRef a, CFIndex max) {
  return (CFMutableStringRef)[[NSMutableString alloc] init];
}
CFMutableStringRef CFStringCreateMutableCopy(CFAllocatorRef a, CFIndex max, CFStringRef s) {
  return (CFMutableStringRef)[S(s) mutableCopy];
}
CFStringRef CFStringCreateFromExternalRepresentation(CFAllocatorRef a, CFDataRef d, CFStringEncoding e) {
  return CFStringCreateWithBytes(a, CFDataGetBytePtr(d), CFDataGetLength(d), e, true);
}
CFStringRef CFStringCreateByCombiningStrings(CFAllocatorRef a, CFArrayRef parts, CFStringRef separator) {
  return (CFStringRef)[[(NSArray *)parts componentsJoinedByString:S(separator)] copy];
}
CFArrayRef CFStringCreateArrayBySeparatingStrings(CFAllocatorRef a, CFStringRef s, CFStringRef separator) {
  return (CFArrayRef)[[S(s) componentsSeparatedByString:S(separator)] retain];
}

// ---- Reading them ----
CFIndex CFStringGetLength(CFStringRef s) { return (CFIndex)[S(s) length]; }
UniChar CFStringGetCharacterAtIndex(CFStringRef s, CFIndex i) { return [S(s) characterAtIndex:(NSUInteger)i]; }
void CFStringGetCharacters(CFStringRef s, CFRange r, UniChar *out) { [S(s) getCharacters:out range:ns(r)]; }
Boolean CFStringGetCString(CFStringRef s, char *out, CFIndex size, CFStringEncoding e) {
  return size > 0 && [S(s) getCString:out maxLength:(NSUInteger)size encoding:NSENC(e)];
}
const char *CFStringGetCStringPtr(CFStringRef s, CFStringEncoding e) {  // NULL when it is not stored that way
  // Simulated tagged strings have private storage, but the real class cannot
  // vend a stable C pointer. Keep callers on the same conversion path.
  extern const char short_class[] __asm__("_OBJC_CLASS_$_NSTaggedPointerString");
  if (s && (const void *)object_getClass(S(s)) == short_class) return NULL;
  if (e == kCFStringEncodingUnicode || (e & 0xfff) == 0x100) if (e != kCFStringEncodingUTF8) return NULL;
  APXStr v = APXStrOpen(S(s));
  const char *p = v.own || v.w || !v.a || v.a[v.n] || memchr(v.a, 0, v.n) ? NULL : (const char *)v.a;
  APXStrClose(&v);
  return p;
}
const UniChar *CFStringGetCharactersPtr(CFStringRef s) {
  APXStr v = APXStrOpen(S(s));
  const UniChar *p = v.own ? NULL : v.w;
  APXStrClose(&v);
  return p;
}
CFIndex CFStringGetBytes(CFStringRef s, CFRange r, CFStringEncoding e, UInt8 loss, Boolean external, UInt8 *out,
                         CFIndex max, CFIndex *used) {
  NSUInteger done = 0, bytes = 0, n = 0;
  NSStringEncoding to = NSENC(e);
  NSRange left = ns(r);
  NSStringEncodingConversionOptions opts = external ? NSStringEncodingConversionExternalRepresentation : 0;
  while (left.length) {
    NSUInteger before = left.length;
    [S(s) getBytes:out ? out + bytes : NULL maxLength:out ? (NSUInteger)max - bytes : 0 usedLength:&n encoding:to
               options:opts
                 range:left
        remainingRange:&left];
    bytes += n;
    done += before - left.length;
    opts = 0;
    if (!left.length || !loss || (out && bytes >= (NSUInteger)max)) break;
    // Out of room, or a character this encoding lacks? One that fits nowhere is replaced.
    NSRange c = [S(s) rangeOfComposedCharacterSequenceAtIndex:left.location];
    c.length = MIN(NSMaxRange(c), NSMaxRange(left)) - left.location;
    c.location = left.location;
    uint8_t room[64];
    [S(s) getBytes:room maxLength:sizeof room usedLength:&n encoding:to options:0 range:c remainingRange:NULL];
    if (n) break;
    if (out) out[bytes] = loss;
    bytes++;
    done += c.length;
    left = NSMakeRange(NSMaxRange(c), NSMaxRange(left) - NSMaxRange(c));
  }
  if (used) *used = (CFIndex)bytes;
  return (CFIndex)done;
}
CFDataRef CFStringCreateExternalRepresentation(CFAllocatorRef a, CFStringRef s, CFStringEncoding e, UInt8 loss) {
  return (CFDataRef)[[S(s) dataUsingEncoding:NSENC(e) allowLossyConversion:loss != 0] retain];
}
CFIndex CFStringGetMaximumSizeForEncoding(CFIndex n, CFStringEncoding e) {
  return e == kCFStringEncodingUTF8                                                                        ? n * 3
         : (e & 0xfff) != 0x100                                                                            ? n
         : e == kCFStringEncodingUnicode || e == kCFStringEncodingUTF16BE || e == kCFStringEncodingUTF16LE ? n * 2
                                                                                                           : n * 4;
}
SInt32 CFStringGetIntValue(CFStringRef s) { return [S(s) intValue]; }
double CFStringGetDoubleValue(CFStringRef s) { return [S(s) doubleValue]; }

// The bits are NSString's, except that literal comparison is the default and not an option.
static NSStringCompareOptions options(CFStringCompareFlags f) {
  return (NSStringCompareOptions)(f & ~(CFStringCompareFlags)(kCFCompareNonliteral | kCFCompareLocalized)) |
         (f & kCFCompareNonliteral ? 0 : NSLiteralSearch);
}
CFComparisonResult CFStringCompareWithOptions(CFStringRef s, CFStringRef t, CFRange r, CFStringCompareFlags f) {
  return (CFComparisonResult)[S(s) compare:S(t) options:options(f) range:ns(r)
                                    locale:f & kCFCompareLocalized ? [NSLocale currentLocale] : nil];
}
CFComparisonResult CFStringCompare(CFStringRef s, CFStringRef t, CFStringCompareFlags f) {
  return CFStringCompareWithOptions(s, t, CFRangeMake(0, CFStringGetLength(s)), f);
}
Boolean CFStringFindWithOptions(CFStringRef s, CFStringRef what, CFRange in, CFStringCompareFlags f, CFRange *out) {
  NSRange r = [S(s) rangeOfString:S(what) options:options(f) range:ns(in)];
  if (r.location == NSNotFound) return false;
  if (out) *out = cf(r);
  return true;
}
CFRange CFStringFind(CFStringRef s, CFStringRef what, CFStringCompareFlags f) {
  return cf([S(s) rangeOfString:S(what) options:options(f)]);
}
Boolean CFStringHasPrefix(CFStringRef s, CFStringRef p) { return [S(s) hasPrefix:S(p)]; }
Boolean CFStringHasSuffix(CFStringRef s, CFStringRef p) { return [S(s) hasSuffix:S(p)]; }
CFRange CFStringGetRangeOfComposedCharactersAtIndex(CFStringRef s, CFIndex i) {
  return cf([S(s) rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)i]);
}

// ---- Changing them ----
void CFStringAppend(CFMutableStringRef s, CFStringRef t) { [M(s) appendString:S(t)]; }
void CFStringAppendCharacters(CFMutableStringRef s, const UniChar *c, CFIndex n) {
  [M(s) appendString:APXStringUTF16(c, (NSUInteger)n)];
}
void CFStringAppendCString(CFMutableStringRef s, const char *c, CFStringEncoding e) {
  NSString *t = [NSString stringWithCString:c encoding:NSENC(e)];
  if (t) [M(s) appendString:t];
}
void CFStringAppendFormat(CFMutableStringRef s, CFDictionaryRef formatOptions, CFStringRef format, ...) {
  va_list args;
  va_start(args, format);
  NSString *t = [[NSString alloc] initWithFormat:S(format) arguments:args];
  va_end(args);
  [M(s) appendString:t];
  [t release];
}
void CFStringInsert(CFMutableStringRef s, CFIndex i, CFStringRef t) { [M(s) insertString:S(t) atIndex:(NSUInteger)i]; }
void CFStringDelete(CFMutableStringRef s, CFRange r) { [M(s) deleteCharactersInRange:ns(r)]; }
void CFStringReplace(CFMutableStringRef s, CFRange r, CFStringRef t) {
  [M(s) replaceCharactersInRange:ns(r) withString:S(t)];
}
void CFStringReplaceAll(CFMutableStringRef s, CFStringRef t) { [M(s) setString:S(t)]; }
CFIndex CFStringFindAndReplace(CFMutableStringRef s, CFStringRef what, CFStringRef with, CFRange in,
                               CFStringCompareFlags f) {
  return (CFIndex)[M(s) replaceOccurrencesOfString:S(what) withString:S(with) options:options(f) range:ns(in)];
}
void CFStringTrimWhitespace(CFMutableStringRef s) {
  [M(s) setString:[M(s) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
}
void CFStringTrim(CFMutableStringRef s, CFStringRef t) {
  NSUInteger n = [S(t) length];
  if (!n) return;
  while ([M(s) hasPrefix:S(t)]) [M(s) deleteCharactersInRange:NSMakeRange(0, n)];
  while ([M(s) hasSuffix:S(t)]) [M(s) deleteCharactersInRange:NSMakeRange([M(s) length] - n, n)];
}
void CFStringLowercase(CFMutableStringRef s, const void *locale) {
  [M(s) setString:[M(s) lowercaseStringWithLocale:(NSLocale *)locale]];
}
void CFStringUppercase(CFMutableStringRef s, const void *locale) {
  [M(s) setString:[M(s) uppercaseStringWithLocale:(NSLocale *)locale]];
}
void CFStringCapitalize(CFMutableStringRef s, const void *locale) {
  [M(s) setString:[M(s) capitalizedStringWithLocale:(NSLocale *)locale]];
}
void CFStringNormalize(CFMutableStringRef s, CFStringNormalizationForm form) {
  NSString *t = M(s);
  switch (form) {
    case kCFStringNormalizationFormD: t = [t decomposedStringWithCanonicalMapping]; break;
    case kCFStringNormalizationFormKD: t = [t decomposedStringWithCompatibilityMapping]; break;
    case kCFStringNormalizationFormC: t = [t precomposedStringWithCanonicalMapping]; break;
    case kCFStringNormalizationFormKC: t = [t precomposedStringWithCompatibilityMapping]; break;
  }
  [M(s) setString:t];
}
Boolean CFStringTransform(CFMutableStringRef s, CFRange *range, CFStringRef transform, Boolean reverse) {
  NSRange r = range ? ns(*range) : NSMakeRange(0, [M(s) length]), after;
  if (![M(s) applyTransform:S(transform) reverse:reverse range:r updatedRange:&after]) return false;
  if (range) *range = cf(after);
  return true;
}
