// What strings do with their characters: comparing, searching, case, lines, words, splitting, normalizing. APX_NO_ARC
#import "Foundation_Private.h"

extern int APXUpperSpecial(uint32_t cp, uint32_t *out);
extern uint32_t APXCompose(uint32_t a, uint32_t b);

NSStringTransform const NSStringTransformToLatin = @"Any-Latin",
                        NSStringTransformStripCombiningMarks = @"NFD; [:M:] Remove; NFC",
                        NSStringTransformStripDiacritics = @"NFD; [:Mn:] Remove; NFC",
                        NSStringTransformFullwidthToHalfwidth = @"Fullwidth-Halfwidth";

#define CHECK_RANGE(r, n)                                                                                             \
  if ((r).location > (n) || (r).length > (n) - (r).location)                                                          \
  APXRaise(NSRangeException, @"*** %@: Range {%lu, %lu} out of bounds; string length %lu", APXMethodName(self, _cmd), \
           (unsigned long)(r).location, (unsigned long)(r).length, (unsigned long)(n))
#define CHECK_ARG(s) \
  if (!(s)) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd))

static BOOL is_mark(uint32_t c) {
  if (c < 0x300) return NO;
  int cat = APXUnicodeCategory(c);
  return cat == UC_Mn || cat == UC_Me;
}

// ---- Composed character sequences ----
static BOOL extends(uint32_t c) {
  if (c < 0x300) return NO;
  int cat = APXUnicodeCategory(c);
  return cat == UC_Mn || cat == UC_Me || cat == UC_Mc || c == 0x200D || (c >= 0x1F3FB && c <= 0x1F3FF) || c == 0xFF9E ||
         c == 0xFF9F || (c >= 0xE0020 && c <= 0xE007F);
}
static BOOL pictographic(uint32_t c) {
  return c == 0xA9 || c == 0xAE || (c >= 0x203C && c <= 0x3299 && (APXUnicodeCategory(c) == UC_So ||
         APXUnicodeCategory(c) == UC_Sm)) || (c >= 0x1F000 && c <= 0x1FAFF && !(c >= 0x1F1E6 && c <= 0x1F1FF));
}
static BOOL regional(uint32_t c) { return c >= 0x1F1E6 && c <= 0x1F1FF; }
static uint32_t before(const APXStr *s, NSUInteger i, NSUInteger *start) {
  uint32_t c = APXAt(s, i - 1);
  *start = i - 1;
  if (c >= 0xDC00 && c < 0xE000 && i > 1 && APXAt(s, i - 2) >= 0xD800 && APXAt(s, i - 2) < 0xDC00) {
    *start = i - 2;
    return 0x10000 + ((APXAt(s, i - 2) - 0xD800u) << 10) + (c - 0xDC00);
  }
  return c;
}
static BOOL boundary(const APXStr *s, NSUInteger i) {
  if (!i || i >= s->n) return YES;
  uint32_t b = APXAt(s, i), a = APXAt(s, i - 1);
  if (a < 0x300 && b < 0x300) return !(a == '\r' && b == '\n');
  if (b >= 0xDC00 && b < 0xE000 && a >= 0xD800 && a < 0xDC00) return NO;
  NSUInteger k, at;
  b = APXCodePointAt(s, i, &k);
  if (extends(b)) return a == '\r' || a == '\n';
  a = before(s, i, &at);
  if (a == 0x200D && pictographic(b) && at) {
    while (at && extends(a = before(s, at, &at))) {}
    return !pictographic(a);
  }
  if (regional(a) && regional(b)) {
    NSUInteger pairs = 1;
    while (at && regional(before(s, at, &at))) pairs++;
    return pairs % 2 == 0;
  }
  BOOL l = a >= 0x1100 && a < 0x1160, v = a >= 0x1160 && a < 0x11A8, t = a >= 0x11A8 && a < 0x1200;
  BOOL syl = a >= 0xAC00 && a < 0xD7A4, lv = syl && (a - 0xAC00) % 28 == 0;
  if (l && ((b >= 0x1100 && b < 0x11A8) || (b >= 0xAC00 && b < 0xD7A4))) return NO;
  if ((v || lv) && b >= 0x1160 && b < 0x1200) return NO;
  if ((t || syl) && b >= 0x11A8 && b < 0x1200) return NO;
  return YES;
}

// ---- Comparing: both strings read as folded, decomposed code points ----
#define END 0xFFFFFFFFu
typedef struct {
  const APXStr *s;
  NSUInteger i, end;
  uint32_t pend[24];
  int count, next;
  NSUInteger opts;
} Fold;
static uint32_t fold_next(Fold *f) {
  for (;;) {
    if (f->next < f->count) return f->pend[f->next++];
    if (f->i >= f->end) return END;
    uint32_t c = APXAt(f->s, f->i);
    if (c < 128) {
      f->i++;
      return f->opts & NSCaseInsensitiveSearch && c >= 'A' && c <= 'Z' ? c + 32 : c;
    }
    NSUInteger k;
    c = APXCodePointAt(f->s, f->i, &k);
    if (f->i + k > f->end) { k = 1; c = APXAt(f->s, f->i); }
    f->i += k;
    if (f->opts & NSWidthInsensitiveSearch && c >= 0xFF01 && c <= 0xFF5E) c -= 0xFEE0;
    if (f->opts & NSCaseInsensitiveSearch) {
      if (c == 0xDF && !(f->opts & NSLiteralSearch)) {
        f->pend[0] = 's';
        f->pend[1] = 's';
        f->count = 2;
        f->next = 0;
        continue;
      }
      c = APXToLower(c);
    }
    if (f->opts & NSLiteralSearch && !(f->opts & NSDiacriticInsensitiveSearch)) return c;
    f->count = APXDecompose(c, NO, f->pend);
    f->next = 0;
    if (f->opts & NSDiacriticInsensitiveSearch) {
      int n = 0;
      for (int j = 0; j < f->count; j++) if (!is_mark(f->pend[j])) f->pend[n++] = f->pend[j];
      f->count = n;
    }
  }
}
static uint32_t fold_peek(Fold *f) {
  if (f->next < f->count) return f->pend[f->next];
  uint32_t c = fold_next(f);
  if (c == END) return END;
  if (f->next && f->next <= f->count && f->pend[f->next - 1] == c) { f->next--; return c; }
  f->pend[0] = c;
  f->count = 1;
  f->next = 0;
  return c;
}
static BOOL digit(uint32_t c) { return c >= '0' && c <= '9'; }
// Compares two runs of digits by value; both are consumed.
static int compare_numbers(Fold *a, Fold *b) {
  while (fold_peek(a) == '0') fold_next(a);
  while (fold_peek(b) == '0') fold_next(b);
  int first = 0;
  for (;;) {
    uint32_t x = fold_peek(a), y = fold_peek(b);
    if (!digit(x) || !digit(y)) return digit(x) ? 1 : digit(y) ? -1 : first;
    if (!first && x != y) first = x < y ? -1 : 1;
    fold_next(a);
    fold_next(b);
  }
}
static int compare_folded(const APXStr *a, NSRange ra, const APXStr *b, NSUInteger opts) {
  Fold x = {.s = a, .i = ra.location, .end = NSMaxRange(ra), .opts = opts}, y = {.s = b, .end = b->n, .opts = opts};
  for (;;) {
    if (opts & NSNumericSearch && digit(fold_peek(&x)) && digit(fold_peek(&y))) {
      int r = compare_numbers(&x, &y);
      if (r) return r;
      continue;
    }
    uint32_t c = fold_next(&x), d = fold_next(&y);
    if (c == d) { if (c == END) return 0; continue; }
    return c == END ? -1 : d == END ? 1 : c < d ? -1 : 1;
  }
}

// A collation in the root locale's order, which en_US uses: punctuation, symbols, digits, letters; then accents; then
// lower case before upper. Letters outside Latin follow by code point.
static uint32_t primary(uint32_t c) {
  static const char order[] = "_-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$";
  if (digit(c)) return 0x200 + (c - '0');
  if (c >= 'a' && c <= 'z') return 0x300 + (c - 'a') * 4;
  if (APXIsWhitespace(c, YES)) return c == ' ' ? 0x20 : c < 0x20 ? 0x10 + c - 9 : 0x21;
  if (c < 128) { const char *p = c ? strchr(order, (int)c) : NULL; return p ? 0x40 + (uint32_t)(p - order) : 1; }
  if (c == 0x2019) return primary('\'') + 1;
  int cat = APXUnicodeCategory(c);
  if (cat == UC_Lu || cat == UC_Ll || cat == UC_Lt || cat == UC_Lm || cat == UC_Lo) {
    static const struct {
      uint32_t c;
      char after;
    } latin[] = {{0xF8, 'o'}, {0x111, 'd'}, {0x142, 'l'}, {0x131, 'i'}, {0xFE, 'z'}};
    for (int i = 0; i < 5; i++) if (latin[i].c == c) return primary((uint32_t)latin[i].after) + 1;
    return 0x1000 + c;
  }
  if (cat == UC_Nd) return 0x200 + 10;
  return cat >= UC_Pc && cat <= UC_Po ? 0x100 : 0x180;
}
// Marks in the order of the Unicode collation: acute, grave, breve, circumflex, caron, ring, diaeresis, double acute, tilde, dot above.
static uint32_t mark_order(uint32_t c) {
  static const uint8_t order[] = {2, 1, 4, 9, 14, 13, 3, 10, 7, 14, 6, 8, 5};  // from U+0300
  return c < 0x300 ? c : c < 0x300 + sizeof order ? order[c - 0x300] : c - 0x300 + 16;
}
typedef struct { const APXStr *s; NSUInteger i, end; uint32_t pend[24]; int count, next; } Letters;
static uint32_t letter_next(Letters *l, BOOL take) {
  if (l->next >= l->count) {
    if (l->i >= l->end) return END;
    NSUInteger k;
    uint32_t c = APXCodePointAt(l->s, l->i, &k);
    l->i += k;
    l->next = 0;
    if (c == 0xDF) { l->pend[0] = l->pend[1] = 's'; l->count = 2;
    } else if (c == 0xE6 || c == 0xC6) {
      l->pend[0] = c == 0xE6 ? 'a' : 'A';
      l->pend[1] = c == 0xE6 ? 'e' : 'E';
      l->count = 2;
    } else l->count = APXDecompose(c, NO, l->pend);
  }
  return l->pend[take ? l->next++ : l->next];
}
static int collate(const APXStr *a, NSRange ra, const APXStr *b, NSUInteger opts) {
  Letters x = {.s = a, .i = ra.location, .end = NSMaxRange(ra)}, y = {.s = b, .end = b->n};
  int accent = 0, upper = 0;
  for (;;) {
    uint32_t c = letter_next(&x, YES), d = letter_next(&y, YES);
    if (opts & NSNumericSearch && digit(c) && digit(d)) {
      while (c == '0' && digit(letter_next(&x, NO))) c = letter_next(&x, YES);
      while (d == '0' && digit(letter_next(&y, NO))) d = letter_next(&y, YES);
      int first = 0;
      for (;;) {
        if (!first && c != d) first = c < d ? -1 : 1;
        BOOL more = digit(letter_next(&x, NO)), less = digit(letter_next(&y, NO));
        if (more != less) return more ? 1 : -1;
        if (!more) break;
        c = letter_next(&x, YES);
        d = letter_next(&y, YES);
      }
      if (first) return first;
      continue;
    }
    if (c == END || d == END) { if (c != d) return c == END ? -1 : 1; break; }
    uint32_t lc = APXToLower(c), ld = APXToLower(d), pc = primary(lc), pd = primary(ld);
    if (pc != pd) return pc < pd ? -1 : 1;
    if (!upper && (lc != c) != (ld != d)) upper = lc != c ? 1 : -1;
    uint32_t m = 0, n = 0;
    while (is_mark(letter_next(&x, NO)) && x.next < 20) m = m * 0x400 + mark_order(letter_next(&x, YES));
    while (is_mark(letter_next(&y, NO)) && y.next < 20) n = n * 0x400 + mark_order(letter_next(&y, YES));
    if (!accent && m != n) accent = m < n ? -1 : 1;
  }
  if (accent && !(opts & NSDiacriticInsensitiveSearch)) return accent;
  return opts & NSCaseInsensitiveSearch && !(opts & NSForcedOrderingSearch) ? 0 : upper;
}

// Length of the match of all of `what` at i, or NSNotFound.
static NSUInteger match_at(const APXStr *s, NSUInteger i, NSUInteger end, const APXStr *what, NSUInteger opts) {
  Fold x = {.s = s, .i = i, .end = end, .opts = opts}, y = {.s = what, .end = what->n, .opts = opts};
  for (;;) {
    uint32_t d = fold_next(&y);
    if (d == END) break;
    if (fold_next(&x) != d) return NSNotFound;
  }
  if (x.next < x.count) return NSNotFound;  // half of a decomposed character
  if (opts & NSDiacriticInsensitiveSearch) while (x.i < end && is_mark(APXAt(s, x.i))) x.i++;
  else if (!(opts & NSLiteralSearch) && x.i < end && is_mark(APXAt(s, x.i))) return NSNotFound;
  return x.i - i;
}
static BOOL can_start(const APXStr *s, NSUInteger i, NSUInteger opts) {
  uint32_t c = APXAt(s, i);
  if (c < 0x300) return YES;
  if (c >= 0xDC00 && c < 0xE000 && i && APXAt(s, i - 1) >= 0xD800 && APXAt(s, i - 1) < 0xDC00) return NO;
  return opts & NSLiteralSearch || !i || !is_mark(c);
}
static NSRange find(const APXStr *s, NSRange r, const APXStr *what, NSUInteger opts) {
  NSRange none = {NSNotFound, 0};
  if (!what->n || !r.length) return none;
  NSUInteger end = NSMaxRange(r);
  BOOL simple = !s->w && !what->w;
  if (simple && what->n > r.length) return none;
  if (opts & NSAnchoredSearch) {
    if (!(opts & NSBackwardsSearch)) {
      NSUInteger n = match_at(s, r.location, end, what, opts);
      return n == NSNotFound ? none : NSMakeRange(r.location, n);
    }
    for (NSUInteger i = simple ? end - what->n + 1 : end; i-- > r.location;) {
      if (can_start(s, i, opts) && match_at(s, i, end, what, opts) == end - i) return NSMakeRange(i, end - i);
      if (simple || (end - i > what->n * 4 + 16)) break;
    }
    return none;
  }
  if (simple && !(opts & (NSCaseInsensitiveSearch | NSBackwardsSearch))) {
    const uint8_t *p = memmem(s->a + r.location, r.length, what->a, what->n);
    return p ? NSMakeRange((NSUInteger)(p - s->a), what->n) : none;
  }
  uint32_t first = APXAt(what, 0), other = first;  // an ASCII character that is neither cannot start a match
  if (first < 128 && opts & NSCaseInsensitiveSearch) { first = APXToLower(first); other = APXToUpper(first); }
  BOOL skip = first < 128;
  NSUInteger count = simple ? r.length - what->n + 1 : r.length;
  for (NSUInteger k = 0; k < count; k++) {
    NSUInteger i = opts & NSBackwardsSearch ? r.location + count - 1 - k : r.location + k;
    uint32_t c = APXAt(s, i);
    if (skip && c < 128 && c != first && c != other) continue;
    if (!can_start(s, i, opts)) continue;
    NSUInteger n = match_at(s, i, end, what, opts);
    if (n != NSNotFound) return NSMakeRange(i, n);
  }
  return none;
}

// ---- Case ----
static void append_upper(APXBuf *b, uint32_t c) {
  uint32_t many[3];
  int n = APXUpperSpecial(c, many);
  if (!n) APXBufChar(b, APXToUpper(c));
  for (int i = 0; i < n; i++) APXBufChar(b, many[i]);
}
static BOOL is_letter(uint32_t c) {
  if (c < 128) return (c | 32) >= 'a' && (c | 32) <= 'z';
  int cat = APXUnicodeCategory(c);
  return cat >= UC_Lu && cat <= UC_Me;
}

@implementation NSString (APXText)
- (NSComparisonResult)compare:(NSString *)s {
  return [self compare:s options:0 range:NSMakeRange(0, [self length]) locale:nil];
}
- (NSComparisonResult)compare:(NSString *)s options:(NSStringCompareOptions)o {
  return [self compare:s options:o range:NSMakeRange(0, [self length]) locale:nil];
}
- (NSComparisonResult)compare:(NSString *)s options:(NSStringCompareOptions)o range:(NSRange)r {
  return [self compare:s options:o range:r locale:nil];
}
- (NSComparisonResult)compare:(NSString *)s options:(NSStringCompareOptions)o range:(NSRange)r locale:(id)locale {
  if (!s) return NSOrderedDescending;
  APXStr a = APXStrOpen(self), b = APXStrOpen(s);
  CHECK_RANGE(r, a.n);
  int c = locale ? collate(&a, r, &b, o) : compare_folded(&a, r, &b, o);
  if (!c && !locale && o & NSForcedOrderingSearch) c = compare_folded(&a, r, &b, NSLiteralSearch);
  APXStrClose(&a);
  APXStrClose(&b);
  return (NSComparisonResult)c;
}
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)s { return [self compare:s options:NSCaseInsensitiveSearch]; }
static NSComparisonResult localized(NSString *a, NSString *b, NSUInteger opts) {
  if (!b) return NSOrderedDescending;
  APXStr x = APXStrOpen(a), y = APXStrOpen(b);
  int c = collate(&x, NSMakeRange(0, x.n), &y, opts);
  APXStrClose(&x);
  APXStrClose(&y);
  return (NSComparisonResult)c;
}
- (NSComparisonResult)localizedCompare:(NSString *)s { return localized(self, s, 0); }
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)s {
  return localized(self, s, NSCaseInsensitiveSearch);
}
- (NSComparisonResult)localizedStandardCompare:(NSString *)s {
  return localized(self, s,
                   NSCaseInsensitiveSearch | NSNumericSearch | NSWidthInsensitiveSearch | NSForcedOrderingSearch);
}
- (BOOL)hasPrefix:(NSString *)s {
  CHECK_ARG(s);
  return [self rangeOfString:s options:NSAnchoredSearch].length > 0;
}
- (BOOL)hasSuffix:(NSString *)s {
  CHECK_ARG(s);
  return [self rangeOfString:s options:NSAnchoredSearch | NSBackwardsSearch].length > 0;
}
- (NSString *)commonPrefixWithString:(NSString *)s options:(NSStringCompareOptions)o {
  APXStr a = APXStrOpen(self), b = APXStrOpen(s);
  Fold x = {.s = &a, .end = a.n, .opts = o}, y = {.s = &b, .end = b.n, .opts = o};
  NSUInteger same = 0;
  for (;;) {
    if (x.next >= x.count && boundary(&a, x.i)) same = x.i;
    uint32_t c = fold_next(&x);
    if (c == END || c != fold_next(&y)) break;
  }
  APXStrClose(&a);
  APXStrClose(&b);
  return [self substringToIndex:same];
}
- (BOOL)containsString:(NSString *)s { return [self rangeOfString:s].location != NSNotFound; }
- (BOOL)localizedCaseInsensitiveContainsString:(NSString *)s {
  return [self rangeOfString:s options:NSCaseInsensitiveSearch].location != NSNotFound;
}
- (BOOL)localizedStandardContainsString:(NSString *)s {
  return [self localizedStandardRangeOfString:s].location != NSNotFound;
}
- (NSRange)localizedStandardRangeOfString:(NSString *)s {
  return [self rangeOfString:s options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
}
- (NSRange)rangeOfString:(NSString *)s { return [self rangeOfString:s options:0 range:NSMakeRange(0, [self length])]; }
- (NSRange)rangeOfString:(NSString *)s options:(NSStringCompareOptions)o {
  return [self rangeOfString:s options:o range:NSMakeRange(0, [self length])];
}
- (NSRange)rangeOfString:(NSString *)s options:(NSStringCompareOptions)o range:(NSRange)r {
  CHECK_ARG(s);
  if (o & NSRegularExpressionSearch) {
    CHECK_RANGE(r, [self length]);
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:s
                             options:o & NSCaseInsensitiveSearch ? NSRegularExpressionCaseInsensitive : 0
                               error:NULL];
    if (!re) return NSMakeRange(NSNotFound, 0);
    return [re rangeOfFirstMatchInString:self options:o & NSAnchoredSearch ? NSMatchingAnchored : 0 range:r];
  }
  APXStr a = APXStrOpen(self), b = APXStrOpen(s);
  CHECK_RANGE(r, a.n);
  NSRange f = find(&a, r, &b, o);
  APXStrClose(&a);
  APXStrClose(&b);
  return f;
}
- (NSRange)rangeOfString:(NSString *)s options:(NSStringCompareOptions)o range:(NSRange)r locale:(NSLocale *)locale {
  return [self rangeOfString:s options:o range:r];
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set {
  return [self rangeOfCharacterFromSet:set options:0 range:NSMakeRange(0, [self length])];
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)o {
  return [self rangeOfCharacterFromSet:set options:o range:NSMakeRange(0, [self length])];
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)o range:(NSRange)r {
  CHECK_ARG(set);
  APXStr s = APXStrOpen(self);
  CHECK_RANGE(r, s.n);
  NSRange found = {NSNotFound, 0};
  NSUInteger i = r.location, end = NSMaxRange(r);
  while (i < end && !(o & NSBackwardsSearch)) {
    NSUInteger k;
    uint32_t c = APXCodePointAt(&s, i, &k);
    if ([set longCharacterIsMember:c]) { found = NSMakeRange(i, k); break; }
    if (o & NSAnchoredSearch) break;
    i += k;
  }
  while (o & NSBackwardsSearch && end > r.location) {
    NSUInteger at;
    uint32_t c = before(&s, end, &at);
    if ([set longCharacterIsMember:c]) { found = NSMakeRange(at, end - at); break; }
    if (o & NSAnchoredSearch) break;
    end = at;
  }
  APXStrClose(&s);
  return found;
}
- (NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)i {
  APXStr s = APXStrOpen(self);
  if (i >= s.n)
    APXRaise(NSRangeException, @"*** %@: Index %lu out of bounds; string length %lu", APXMethodName(self, _cmd),
             (unsigned long)i, (unsigned long)s.n);
  NSUInteger a = i, b = i + 1;
  while (!boundary(&s, a)) a--;
  while (!boundary(&s, b)) b++;
  APXStrClose(&s);
  return NSMakeRange(a, b - a);
}
- (NSRange)rangeOfComposedCharacterSequencesForRange:(NSRange)r {
  APXStr s = APXStrOpen(self);
  CHECK_RANGE(r, s.n);
  NSUInteger a = r.location, b = NSMaxRange(r);
  while (!boundary(&s, a)) a--;
  if (r.length) while (!boundary(&s, b)) b++;
  else if (a < b) while (!boundary(&s, ++b)) {}
  APXStrClose(&s);
  return NSMakeRange(a, b - a);
}

// ---- Numbers ----
static long long parse_integer(NSString *string, long long min, long long max) {
  APXStr s = APXStrOpen(string);
  NSUInteger i = 0;
  while (i < s.n && APXIsWhitespace(APXAt(&s, i), YES)) i++;
  BOOL negative = i < s.n && APXAt(&s, i) == '-';
  if (i < s.n && (negative || APXAt(&s, i) == '+')) i++;
  unsigned long long v = 0, limit = negative ? (unsigned long long)max + 1 : (unsigned long long)max;
  BOOL over = NO;
  for (; i < s.n && digit(APXAt(&s, i)); i++) {
    unsigned d = APXAt(&s, i) - '0';
    if (over || v > (limit - d) / 10) { over = YES; continue; }
    v = v * 10 + d;
  }
  APXStrClose(&s);
  if (over) return negative ? min : max;
  return negative ? (long long)-v : (long long)v;
}
- (int)intValue { return (int)parse_integer(self, INT_MIN, INT_MAX); }
- (NSInteger)integerValue { return parse_integer(self, LONG_MIN, LONG_MAX); }
- (long long)longLongValue { return parse_integer(self, LLONG_MIN, LLONG_MAX); }
- (unsigned long long)unsignedLongLongValue { return strtoull([self UTF8String], NULL, 10); }
double APXParseDouble(const APXStr *s, NSUInteger from, NSUInteger *used) {
  char small[128], *t = small;
  NSUInteger i = from, k = 0, digits = 0;
  while (i < s->n && (APXAt(s, i) == '-' || APXAt(s, i) == '+') && i == from) i++;
  while (i < s->n && digit(APXAt(s, i))) { i++; digits++; }
  if (i < s->n && APXAt(s, i) == '.') {
    NSUInteger dot = i++;
    while (i < s->n && digit(APXAt(s, i))) { i++; digits++; }
    if (!digits) i = dot;
  }
  if (!digits) { if (used) *used = 0; return 0; }
  if (i < s->n && (APXAt(s, i) | 32) == 'e') {
    NSUInteger e = i + 1;
    if (e < s->n && (APXAt(s, e) == '-' || APXAt(s, e) == '+')) e++;
    if (e < s->n && digit(APXAt(s, e))) { while (e < s->n && digit(APXAt(s, e))) e++; i = e; }
  }
  if (i - from >= sizeof small) t = malloc(i - from + 1);
  for (NSUInteger j = from; j < i; j++) t[k++] = (char)APXAt(s, j);
  t[k] = 0;
  double d = strtod(t, NULL);
  if (t != small) free(t);
  if (used) *used = i - from;
  return d;
}
- (double)doubleValue {
  APXStr s = APXStrOpen(self);
  NSUInteger i = 0;
  while (i < s.n && APXIsWhitespace(APXAt(&s, i), YES)) i++;
  NSUInteger used;
  double d = APXParseDouble(&s, i, &used);
  APXStrClose(&s);
  return d;
}
- (float)floatValue {
  double d = [self doubleValue];
  return d > FLT_MAX ? INFINITY : d < -FLT_MAX ? -INFINITY : (float)d;
}
- (BOOL)boolValue {
  APXStr s = APXStrOpen(self);
  NSUInteger i = 0;
  while (i < s.n && APXIsWhitespace(APXAt(&s, i), YES)) i++;
  if (i < s.n && (APXAt(&s, i) == '-' || APXAt(&s, i) == '+')) i++;
  while (i < s.n && APXAt(&s, i) == '0') i++;
  uint32_t c = i < s.n ? APXAt(&s, i) : 0;
  APXStrClose(&s);
  return (c | 32) == 'y' || (c | 32) == 't' || (c >= '1' && c <= '9');
}

// ---- Case ----
// The languages with rules of their own: Turkish and Azeri have an i with a dot and one without, in Dutch ij is one
// letter.
typedef enum { PLAIN, DOTTED, DUTCH } CaseRules;
static CaseRules rules_of(NSLocale *l) {
  NSString *id = [l localeIdentifier];
  NSString *language = [id length] >= 2 && ([id length] == 2 || !is_letter([id characterAtIndex:2]))
                           ? [[id substringToIndex:2] lowercaseString]
                           : nil;
  if ([language isEqualToString:@"tr"] || [language isEqualToString:@"az"]) return DOTTED;
  return [language isEqualToString:@"nl"] ? DUTCH : PLAIN;
}
// The lower case of the code point at i; *k is its length, more when what follows it is part of it.
static void append_lower(APXBuf *b, const APXStr *s, NSUInteger i, NSUInteger *k, CaseRules rules) {
  uint32_t c = APXCodePointAt(s, i, k);
  if (rules == DOTTED && c == 'I') {
    BOOL dot = i + 1 < s->n && APXAt(s, i + 1) == 0x307;
    APXBufChar(b, dot ? 'i' : 0x131);
    *k += dot;
  } else if (c == 0x130) {
    APXBufChar(b, 'i');
    if (rules != DOTTED) APXBufChar(b, 0x307);
  } else if (c == 0x3A3) {  // a sigma that ends a word has a form of its own
    NSUInteger at;
    BOOL last = i && is_letter(before(s, i, &at)) && !(i + 1 < s->n && is_letter(APXAt(s, i + 1)));
    APXBufChar(b, last ? 0x3C2 : 0x3C3);
  } else {
    APXBufChar(b, APXToLower(c));
  }
}
static NSString *upper(NSString *self, CaseRules rules) {
  APXStr s = APXStrOpen(self);
  APXBuf b = {0};
  APXBufReserve(&b, s.n);
  for (NSUInteger i = 0, k; i < s.n; i += k) {
    uint32_t c = APXCodePointAt(&s, i, &k);
    if (c == 'i' && rules == DOTTED) APXBufChar(&b, 0x130);
    else append_upper(&b, c);
  }
  APXStrClose(&s);
  return APXBufString(&b);
}
static NSString *lower(NSString *self, CaseRules rules) {
  APXStr s = APXStrOpen(self);
  APXBuf b = {0};
  APXBufReserve(&b, s.n);
  for (NSUInteger i = 0, k; i < s.n; i += k) append_lower(&b, &s, i, &k, rules);
  APXStrClose(&s);
  return APXBufString(&b);
}
static NSString *capitalized(NSString *self, CaseRules rules) {
  APXStr s = APXStrOpen(self);
  APXBuf b = {0};
  BOOL inside = NO;
  for (NSUInteger i = 0, k; i < s.n; i += k) {
    uint32_t c = APXCodePointAt(&s, i, &k);
    if (is_letter(c)) {
      if (inside) append_lower(&b, &s, i, &k, rules);
      else if (c == 'i' && rules == DOTTED) APXBufChar(&b, 0x130);
      else if ((c | 32) == 'i' && rules == DUTCH && i + 1 < s.n && (APXAt(&s, i + 1) | 32) == 'j') {
        APXBufChar(&b, 'I');
        APXBufChar(&b, 'J');
        k++;
      } else if (c == 0xDF) {
        APXBufChar(&b, 'S');
        APXBufChar(&b, 's');
      } else APXBufChar(&b, APXToUpper(c));
      inside = YES;
    } else {
      if (c != '\'' && c != 0x2019) inside = NO;
      APXBufChar(&b, c);
    }
  }
  APXStrClose(&s);
  return APXBufString(&b);
}
- (NSString *)uppercaseString { return upper(self, PLAIN); }
- (NSString *)lowercaseString { return lower(self, PLAIN); }
- (NSString *)capitalizedString { return capitalized(self, PLAIN); }
- (NSString *)uppercaseStringWithLocale:(NSLocale *)l { return upper(self, rules_of(l)); }
- (NSString *)lowercaseStringWithLocale:(NSLocale *)l { return lower(self, rules_of(l)); }
- (NSString *)capitalizedStringWithLocale:(NSLocale *)l { return capitalized(self, rules_of(l)); }
- (NSString *)localizedUppercaseString { return upper(self, rules_of([NSLocale currentLocale])); }
- (NSString *)localizedLowercaseString { return lower(self, rules_of([NSLocale currentLocale])); }
- (NSString *)localizedCapitalizedString { return capitalized(self, rules_of([NSLocale currentLocale])); }

// ---- Lines, paragraphs, words ----
static NSUInteger newline_at(const APXStr *s, NSUInteger i, BOOL lines) {  // its length at i, or 0
  uint32_t c = APXAt(s, i);
  if (c == '\r') return i + 1 < s->n && APXAt(s, i + 1) == '\n' ? 2 : 1;
  return c == '\n' || c == 0x2029 || (lines && (c == 0x85 || c == 0x2028 || c == 0xB || c == 0xC)) ? 1 : 0;
}
static void line_bounds(const APXStr *s, NSRange r, BOOL lines, NSUInteger *start, NSUInteger *end,
                        NSUInteger *contents) {
  NSUInteger a = r.location;
  if (a && a < s->n && APXAt(s, a - 1) == '\r' && APXAt(s, a) == '\n') a--;
  while (a && !newline_at(s, a - 1, lines)) a--;
  NSUInteger e = r.length ? NSMaxRange(r) - 1 : r.location, k = 0;
  if (e && e < s->n && APXAt(s, e - 1) == '\r' && APXAt(s, e) == '\n') e--;
  while (e < s->n && !(k = newline_at(s, e, lines))) e++;
  if (start) *start = a;
  if (contents) *contents = e;
  if (end) *end = e + k;
}
- (void)getLineStart:(NSUInteger *)a end:(NSUInteger *)b contentsEnd:(NSUInteger *)c forRange:(NSRange)r {
  APXStr s = APXStrOpen(self);
  CHECK_RANGE(r, s.n);
  line_bounds(&s, r, YES, a, b, c);
  APXStrClose(&s);
}
- (void)getParagraphStart:(NSUInteger *)a end:(NSUInteger *)b contentsEnd:(NSUInteger *)c forRange:(NSRange)r {
  APXStr s = APXStrOpen(self);
  CHECK_RANGE(r, s.n);
  line_bounds(&s, r, NO, a, b, c);
  APXStrClose(&s);
}
- (NSRange)lineRangeForRange:(NSRange)r {
  NSUInteger a, b;
  [self getLineStart:&a end:&b contentsEnd:NULL forRange:r];
  return NSMakeRange(a, b - a);
}
- (NSRange)paragraphRangeForRange:(NSRange)r {
  NSUInteger a, b;
  [self getParagraphStart:&a end:&b contentsEnd:NULL forRange:r];
  return NSMakeRange(a, b - a);
}
static BOOL ideograph(uint32_t c) {
  return (c >= 0x3040 && c < 0x3100) || (c >= 0x3400 && c < 0xA000) || (c >= 0xF900 && c < 0xFB00) ||
         (c >= 0x20000 && c < 0x32000);
}
static BOOL word_char(uint32_t c) {
  int cat = APXUnicodeCategory(c);
  return is_letter(c) || cat == UC_Nd || cat == UC_Nl || cat == UC_Pc;
}
// The next word at or after *i, as the Unicode rules cut them: "can't" and "3.14" are one, "a-b" two.
static BOOL next_word(const APXStr *s, NSUInteger *i, NSUInteger end, NSRange *word) {
  NSUInteger k = 1;
  uint32_t c = 0;
  for (; *i < end; *i += k) if (word_char(c = APXCodePointAt(s, *i, &k))) break;
  if (*i >= end) return NO;
  NSUInteger a = *i, b = a + k;
  if (!ideograph(c)) {
    while (b < end) {
      uint32_t d = APXCodePointAt(s, b, &k);
      if (word_char(d) && !ideograph(d)) { b += k; c = d; continue; }
      if (extends(d)) { b += k; continue; }
      BOOL letters = is_letter(c) && (d == '\'' || d == 0x2019 || d == '.' || d == ':' || d == 0xB7);
      BOOL numbers = APXUnicodeCategory(c) == UC_Nd && (d == '.' || d == ',' || d == '\'' || d == ';');
      NSUInteger m;
      uint32_t e = b + 1 < end ? APXCodePointAt(s, b + 1, &m) : 0;
      if ((letters && is_letter(e) && !ideograph(e)) || (numbers && APXUnicodeCategory(e) == UC_Nd)) {
        b += 1 + m;
        c = e;
        continue;
      }
      break;
    }
  }
  *word = NSMakeRange(a, b - a);
  *i = b;
  return YES;
}
static NSUInteger sentence_end(const APXStr *s, NSUInteger i, NSUInteger end) {
  while (i < end) {
    uint32_t c = APXAt(s, i);
    NSUInteger k = newline_at(s, i, NO);
    if (k) return i + k;
    i++;
    if (c == 0x3002 || c == 0xFF01 || c == 0xFF1F) return i;
    if (c != '.' && c != '!' && c != '?' && c != 0x2026) continue;
    while (i < end &&
           (strchr(".!?\"')]", APXAt(s, i) < 128 ? APXAt(s, i) : 1) || APXAt(s, i) == 0x201D || APXAt(s, i) == 0x2019))
      i++;
    NSUInteger space = i;
    while (space < end && APXIsWhitespace(APXAt(s, space), NO)) space++;
    if (space == end || newline_at(s, space, NO)) { i = space; continue; }
    if (space == i) continue;
    if (c == '.' && APXUnicodeCategory(APXAt(s, space)) == UC_Ll) continue;
    return space;
  }
  return end;
}
// The parts of a range, one after another: only as much is read as the next part takes.
typedef struct {
  const APXStr *s;
  NSUInteger kind, i, end;
  NSUInteger from;  // for words: where what encloses the next one begins
  NSRange word;     // and the next one, when there is one more
  BOOL more;
} Parts;
static Parts parts_of(const APXStr *s, NSUInteger kind, NSRange r) {
  Parts p = {.s = s, .kind = kind, .i = r.location, .end = NSMaxRange(r), .from = r.location};
  if (kind == NSStringEnumerationByWords) p.more = next_word(s, &p.i, p.end, &p.word);
  return p;
}
static BOOL next_part(Parts *p, NSRange *sub, NSRange *whole) {
  const APXStr *s = p->s;
  NSUInteger a = p->i, b, c, end = p->end;
  if (p->kind == NSStringEnumerationByWords) {  // what encloses a word goes on to the next one
    if (!p->more) return NO;
    *sub = p->word;
    p->more = next_word(s, &p->i, end, &p->word);
    b = p->more ? p->word.location : end;
    *whole = NSMakeRange(p->from, b - p->from);
    p->from = b;
    return YES;
  }
  if (a >= end) return NO;
  if (p->kind == NSStringEnumerationByComposedCharacterSequences) {
    b = a + 1;
    while (b < end && !boundary(s, b)) b++;
    c = b;
  } else if (p->kind == NSStringEnumerationBySentences) {
    c = b = MIN(sentence_end(s, a, end), end);  // the range may end inside a "\r\n"
  } else {
    line_bounds(s, NSMakeRange(a, 0), p->kind == NSStringEnumerationByLines, NULL, &b, &c);
    b = MIN(b, end);
    c = MAX(MIN(c, end), a);  // before a, when the range begins inside a "\r\n"
  }
  *sub = NSMakeRange(a, c - a);
  *whole = NSMakeRange(a, b - a);
  p->i = b;
  return YES;
}
// Calls the block with one part, at its place after what earlier calls changed; YES when it wants no more.
static BOOL tell_part(NSString *text, NSStringEnumerationOptions opts, NSRange sub, NSRange whole, NSInteger moved,
                      void (^block)(NSString *, NSRange, NSRange, BOOL *)) {
  BOOL stop = NO;
  void *pool = objc_autoreleasePoolPush();
  NSString *part = opts & NSStringEnumerationSubstringNotRequired ? nil : [text substringWithRange:sub];
  sub.location += (NSUInteger)moved;
  whole.location += (NSUInteger)moved;
  block(part, sub, whole, &stop);
  objc_autoreleasePoolPop(pool);
  return stop;
}
- (void)enumerateSubstringsInRange:(NSRange)r options:(NSStringEnumerationOptions)opts
                        usingBlock:(void(NS_NOESCAPE ^)(NSString *, NSRange, NSRange, BOOL *))block {
  NSString *text = [[self copy] autorelease];  // the block may change a mutable receiver
  APXStr s = APXStrOpen(text);
  CHECK_RANGE(r, s.n);
  Parts parts = parts_of(&s, opts & 0xFF, r);
  NSRange sub, whole, *found = NULL;
  BOOL stop = NO;
  @try {
    if (opts & NSStringEnumerationReverse) {  // where words and sentences begin is known only from the front
      NSUInteger count = 0, cap = 0;
      while (next_part(&parts, &sub, &whole)) {
        if (count + 2 > cap) found = realloc(found, sizeof *found * (cap = cap * 2 + 32));
        found[count++] = sub;
        found[count++] = whole;
      }
      for (; count && !stop; count -= 2) stop = tell_part(text, opts, found[count - 2], found[count - 1], 0, block);
      return;
    }
    // The block may change what the enclosing range holds: the parts after it move by the change in length.
    NSInteger moved = 0;
    while (!stop && next_part(&parts, &sub, &whole)) {
      stop = tell_part(text, opts, sub, whole, moved, block);
      if (text != self) moved = (NSInteger)[self length] - (NSInteger)s.n;
    }
  } @finally {
    APXStrClose(&s);
    free(found);
  }
}
- (void)enumerateLinesUsingBlock:(void(NS_NOESCAPE ^)(NSString *, BOOL *))block {
  [self enumerateSubstringsInRange:NSMakeRange(0, [self length]) options:NSStringEnumerationByLines
                        usingBlock:^(NSString *line, NSRange a, NSRange b, BOOL *stop) { block(line, stop); }];
}

// ---- Splitting, replacing ----
- (NSArray *)componentsSeparatedByString:(NSString *)sep {
  CHECK_ARG(sep);
  NSMutableArray *parts = [NSMutableArray array];
  NSUInteger n = [self length], at = 0;
  APXStr s = APXStrOpen(self), what = APXStrOpen(sep);
  while (at <= n) {
    NSRange f = find(&s, NSMakeRange(at, n - at), &what, 0);
    if (!f.length) break;
    [parts addObject:[self substringWithRange:NSMakeRange(at, f.location - at)]];
    at = NSMaxRange(f);
  }
  APXStrClose(&s);
  APXStrClose(&what);
  [parts addObject:at ? [self substringFromIndex:at] : [[self copy] autorelease]];
  return [[parts copy] autorelease];
}
- (NSArray *)componentsSeparatedByCharactersInSet:(NSCharacterSet *)set {
  CHECK_ARG(set);
  NSMutableArray *parts = [NSMutableArray array];
  NSUInteger n = [self length], at = 0;
  for (;;) {
    NSRange f = [self rangeOfCharacterFromSet:set options:0 range:NSMakeRange(at, n - at)];
    if (!f.length) break;
    [parts addObject:[self substringWithRange:NSMakeRange(at, f.location - at)]];
    at = NSMaxRange(f);
  }
  [parts addObject:at ? [self substringFromIndex:at] : [[self copy] autorelease]];
  return [[parts copy] autorelease];
}
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set {
  CHECK_ARG(set);
  APXStr s = APXStrOpen(self);
  NSUInteger a = 0, b = s.n, k;
  while (a < b && [set longCharacterIsMember:APXCodePointAt(&s, a, &k)]) a += k;
  for (NSUInteger at; b > a && [set longCharacterIsMember:before(&s, b, &at)];) b = at;
  APXStrClose(&s);
  return [self substringWithRange:NSMakeRange(a, b - a)];
}
- (NSString *)stringByPaddingToLength:(NSUInteger)n withString:(NSString *)pad startingAtIndex:(NSUInteger)from {
  NSUInteger have = [self length];
  if (n <= have) return [self substringToIndex:n];
  if (![pad length] || from >= [pad length])
    APXRaise(NSInvalidArgumentException, @"*** %@: empty pad string or index out of range", APXMethodName(self, _cmd));
  APXBuf b = {0};
  APXBufStr(&b, self);
  APXStr p = APXStrOpen(pad);
  for (NSUInteger i = from; have < n; have++, i = (i + 1) % p.n) { uint16_t c = APXAt(&p, i); APXBufUTF16(&b, &c, 1); }
  APXStrClose(&p);
  return APXBufString(&b);
}
- (NSString *)stringByFoldingWithOptions:(NSStringCompareOptions)opts locale:(NSLocale *)locale {
  APXStr s = APXStrOpen(self);
  APXBuf b = {0};
  Fold f = {.s = &s, .end = s.n, .opts = opts & NSDiacriticInsensitiveSearch ? opts : opts | NSLiteralSearch};
  if (opts & NSCaseInsensitiveSearch && (opts & NSDiacriticInsensitiveSearch) == 0 && s.w) {
    // What lower case makes of I with a dot and of I without one is the locale's.
    NSString *lower = locale ? [self lowercaseStringWithLocale:locale] : self.lowercaseString;
    APXStrClose(&s);
    return opts & ~(NSUInteger)NSCaseInsensitiveSearch ? [lower stringByFoldingWithOptions:opts & ~(NSUInteger)NSCaseInsensitiveSearch locale:locale] : lower;
  }
  for (uint32_t c; (c = fold_next(&f)) != END;) APXBufChar(&b, c);
  APXStrClose(&s);
  return APXBufString(&b);
}
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)t withString:(NSString *)w {
  return [self stringByReplacingOccurrencesOfString:t withString:w options:0 range:NSMakeRange(0, [self length])];
}
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)t
                                        withString:(NSString *)w
                                           options:(NSStringCompareOptions)o
                                             range:(NSRange)r {
  NSMutableString *m = [[self mutableCopy] autorelease];
  return [m replaceOccurrencesOfString:t withString:w options:o range:r] ? [[m copy] autorelease]
                                                                         : [[self copy] autorelease];
}
- (NSString *)stringByReplacingCharactersInRange:(NSRange)r withString:(NSString *)w {
  CHECK_ARG(w);
  NSUInteger n = [self length];
  CHECK_RANGE(r, n);
  APXBuf b = {0};
  APXBufRange(&b, self, NSMakeRange(0, r.location));
  APXBufStr(&b, w);
  APXBufRange(&b, self, NSMakeRange(NSMaxRange(r), n - NSMaxRange(r)));
  return APXBufString(&b);
}

// ---- Normal forms ----
static NSString *normalize(NSString *string, BOOL compat, BOOL compose, BOOL strip) {
  APXStr s = APXStrOpen(string);
  if (!s.w) { APXStrClose(&s); return [[string copy] autorelease]; }
  uint32_t *c = malloc((s.n * 18 + 1) * sizeof *c);
  NSUInteger n = 0;
  for (NSUInteger i = 0, k; i < s.n; i += k) n += (NSUInteger)APXDecompose(APXCodePointAt(&s, i, &k), compat, c + n);
  APXStrClose(&s);
  for (NSUInteger i = 1; i < n; i++) {  // canonical order: marks by class, stable
    int cls = APXCombiningClass(c[i]);
    for (NSUInteger j = i; cls && j && APXCombiningClass(c[j - 1]) > cls; j--) {
      uint32_t t = c[j];
      c[j] = c[j - 1];
      c[j - 1] = t;
    }
  }
  if (strip) {
    NSUInteger m = 0;
    for (NSUInteger i = 0; i < n; i++) if (!is_mark(c[i])) c[m++] = c[i];
    n = m;
  }
  if (compose && n) {
    NSUInteger m = 1, starter = 0;
    int last = APXCombiningClass(c[0]) ? 256 : 0;
    for (NSUInteger i = 1; i < n; i++) {
      int cls = APXCombiningClass(c[i]);
      uint32_t one = (last < cls || !last) && last != 256 ? APXCompose(c[starter], c[i]) : 0;
      if (one) { c[starter] = one; continue; }
      if (!cls) starter = m;
      last = cls;
      c[m++] = c[i];
    }
    n = m;
  }
  APXBuf b = {0};
  for (NSUInteger i = 0; i < n; i++) APXBufChar(&b, c[i]);
  free(c);
  return APXBufString(&b);
}
- (NSString *)decomposedStringWithCanonicalMapping { return normalize(self, NO, NO, NO); }
- (NSString *)precomposedStringWithCanonicalMapping { return normalize(self, NO, YES, NO); }
- (NSString *)decomposedStringWithCompatibilityMapping { return normalize(self, YES, NO, NO); }
- (NSString *)precomposedStringWithCompatibilityMapping { return normalize(self, YES, YES, NO); }
- (NSString *)stringByApplyingTransform:(NSStringTransform)t reverse:(BOOL)reverse {
  if (!reverse && ([t isEqualToString:NSStringTransformStripDiacritics] ||
                   [t isEqualToString:NSStringTransformStripCombiningMarks]))
    return normalize(self, NO, YES, YES);
  if ([t isEqualToString:NSStringTransformFullwidthToHalfwidth]) {
    APXStr s = APXStrOpen(self);
    APXBuf b = {0};
    for (NSUInteger i = 0; i < s.n; i++) {
      uint16_t c = APXAt(&s, i);
      if (!reverse) c = c >= 0xFF01 && c <= 0xFF5E ? c - 0xFEE0 : c == 0x3000 ? ' ' : c;
      else c = c > ' ' && c < 0x7F ? c + 0xFEE0 : c == ' ' ? 0x3000 : c;
      APXBufUTF16(&b, &c, 1);
    }
    APXStrClose(&s);
    return APXBufString(&b);
  }
  if (!reverse && [t isEqualToString:NSStringTransformToLatin]) {
    APXStr s = APXStrOpen(self);
    BOOL latin = YES;
    for (NSUInteger i = 0; i < s.n; i++)
      if (APXAt(&s, i) >= 0x370 && is_letter(APXAt(&s, i)) && !is_mark(APXAt(&s, i))) latin = NO;
    APXStrClose(&s);
    if (latin) return [[self copy] autorelease];
  }
  APXGap(self, _cmd, [t UTF8String]);
  return nil;
}
- (NSString *)variantFittingPresentationWidth:(NSInteger)width { return self; }
@end
