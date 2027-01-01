// CFStringTokenizer, on enumerateSubstringsInRange: and on the places where a line may break.
#import "Foundation_Private.h"

@interface ApxStringTokenizer : NSObject {
 @public
  NSString *_string;
  NSRange _range, _token;
  NSUInteger _next;  // where AdvanceToNextToken looks on
  CFOptionFlags _options;
}
@end
@implementation ApxStringTokenizer
@end
#define T ((__bridge ApxStringTokenizer *)tokenizer)

// ---- Where lines break ----
static bool is_space(uint32_t c) {
  return c == ' ' || c == '\t' || (c >= 0x2000 && c <= 0x200B && c != 0x2007) || c == 0x3000 || c == 0x1680;
}
static bool is_newline(uint32_t c) { return (c >= '\n' && c <= '\r') || c == 0x2028 || c == 0x2029 || c == 0x85; }
static bool is_glue(uint16_t c) {
  return c == 0xA0 || c == 0x202F || c == 0x2007 || c == 0x2060 || c == 0xFEFF || c == 0x200D;
}
static bool is_letter(uint32_t c) {
  return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= 0xC0 && c < 0x2000 && c != 0xD7 && c != 0xF7);
}
// Scripts written without spaces, and emoji: lines break between any two of them.
static bool is_ideographic(uint32_t c) {
  return (c >= 0x2E80 && c <= 0x303F) || (c >= 0x3040 && c <= 0x4DBF) || (c >= 0x4E00 && c <= 0x9FFF) ||
         (c >= 0xA000 && c <= 0xA4CF) || (c >= 0xAC00 && c <= 0xD7A3) || (c >= 0xF900 && c <= 0xFAFF) ||
         (c >= 0xFE30 && c <= 0xFE4F) || (c >= 0xFF00 && c <= 0xFFEF) || (c >= 0x1F000 && c <= 0x1FAFF) ||
         (c >= 0x20000 && c <= 0x3FFFD) || c == 0xFFFC;
}
static bool in(uint32_t c, const uint16_t *set) {
  for (; *set; set++)
    if (*set == c) return true;
  return false;
}
static bool closes(uint32_t c) {  // never first on a line
  static const uint16_t set[] = {'!',    ',',    '.',    ':',    ';',    '?',    ')',    ']',    '}',    '%',    0x2019,
                                 0x201D, 0x2026, 0x3001, 0x3002, 0x3005, 0x3009, 0x300B, 0x300D, 0x300F, 0x3011, 0x3015,
                                 0x301C, 0x3041, 0x3043, 0x3045, 0x3047, 0x3049, 0x3063, 0x3083, 0x3085, 0x3087, 0x308E,
                                 0x30A1, 0x30A3, 0x30A5, 0x30A7, 0x30A9, 0x30C3, 0x30E3, 0x30E5, 0x30E7, 0x30EE, 0x30FB,
                                 0x30FC, 0x060C, 0x061B, 0x061F, 0x06D4, 0xFF01, 0xFF09, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1B,
                                 0xFF1F, 0xFF3D, 0xFF5D, 0};
  return in(c, set);
}
static bool opens(uint32_t c) {  // never last
  static const uint16_t set[] = {'(',    '[',    '{',    0x2018, 0x201C, 0x3008, 0x300A, 0x300C,
                                 0x300E, 0x3010, 0x3014, 0xFF08, 0xFF3B, 0xFF5B, 0};
  return in(c, set);
}
// May a line end between two characters? `earlier` is what stands before the first of them, or 0. The text of a view breaks here too.
BOOL APXBreaksBetween(uint32_t earlier, uint32_t p, uint32_t c) {
  if (is_space(c)) return false;  // spaces hang at the end of the line
  if (is_space(p)) return true;
  if (is_glue(p) || is_glue(c)) return false;
  if (p == '-' || p == 0x2010 || p == 0x2013 || p == 0x2014) return is_letter(c) && earlier && !is_space(earlier);
  if (p == '/') return is_letter(c);
  if (p == 0xAD) return true;
  if (closes(c) || opens(p)) return false;
  return is_ideographic(p) || is_ideographic(c);
}
static NSUInteger line_break(NSString *s, NSUInteger from, NSUInteger end) {
  uint32_t earlier = 0, before = 0;
  for (NSUInteger i = from; i < end;) {
    NSRange whole = [s rangeOfComposedCharacterSequenceAtIndex:i];
    unichar u[2] = {0};
    [s getCharacters:u range:NSMakeRange(i, MIN(2u, end - i))];
    uint32_t c = u[0];
    if ((u[0] & 0xFC00) == 0xD800 && (u[1] & 0xFC00) == 0xDC00) c = 0x10000 + ((u[0] & 0x3FFu) << 10) + (u[1] & 0x3FFu);
    if (i > from && (is_newline(before) ? !(before == '\r' && c == '\n') : !is_newline(c) && APXBreaksBetween(earlier, before, c))) return i;
    earlier = before;
    before = c;
    i = MAX(i + 1, NSMaxRange(whole));
  }
  return end;
}

// ---- Languages ----
// By the script, and among those with the same script by their commonest little words. A guess, like the original's: a word or two
// say little. The number of votes for each; empty when nothing speaks for a language.
NSDictionary<NSString *, NSNumber *> *APXLanguageVotes(NSString *s) {
  enum { Latin, Cyrillic, Greek, Hebrew, Arabic, Devanagari, Thai, Hangul, Kana, Han, Scripts };
  NSUInteger n[Scripts] = {0}, length = MIN(s.length, 4000u);  // enough of any text
  BOOL ukrainian = NO, persian = NO;
  for (NSUInteger i = 0; i < length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c < 0x250 ? is_letter(c) : c >= 0x1E00 && c < 0x1F00) n[Latin]++;
    else if (c >= 0x400 && c < 0x530) n[Cyrillic]++, ukrainian = ukrainian || c == 0x454 || c == 0x456 || c == 0x457 || c == 0x491;
    else if (c >= 0x370 && c < 0x400) n[Greek]++;
    else if (c >= 0x590 && c < 0x600) n[Hebrew]++;
    else if (c >= 0x600 && c < 0x700) n[Arabic]++, persian = persian || c == 0x67E || c == 0x686 || c == 0x6AF;
    else if (c >= 0x900 && c < 0x980) n[Devanagari]++;
    else if (c >= 0xE00 && c < 0xE80) n[Thai]++;
    else if (c >= 0xAC00 && c < 0xD7A4) n[Hangul]++;
    else if (c >= 0x3040 && c < 0x3100) n[Kana]++;
    else if (c >= 0x4E00 && c < 0xA000) n[Han]++;
  }
  int most = 0;
  for (int i = 1; i < Scripts; i++) if (n[i] > n[most]) most = i;
  if (!n[most]) return @{};
  if (most == Han && n[Kana]) return @{@"ja" : @(n[Han] + n[Kana])};
  if (most != Latin) {
    static NSString *const names[Scripts] = {nil, @"ru", @"el", @"he", @"ar", @"hi", @"th", @"ko", @"ja", @"zh-Hans"};
    return @{most == Cyrillic && ukrainian ? @"uk" : most == Arabic && persian ? @"fa" : names[most] : @(n[most])};
  }
  static NSDictionary<NSString *, NSSet *> *small;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSDictionary *words = @{
      @"en" : @"the and of to in is that it was for with you this are not have", @"de" : @"der die das und ist nicht ein eine zu den von mit sich auf ich es",
      @"fr" : @"le la les et est une des que dans il pour pas vous sur je ce", @"es" : @"el la los y es una que en de por con para no se las lo",
      @"it" : @"il la di che è un una per non sono con del della gli si ma", @"pt" : @"o a os e é um uma que não de do da para com em se",
      @"nl" : @"de het een en van is niet dat in op te ik met voor zijn er", @"sv" : @"och att det är en ett som på inte jag av för med den till har",
      @"da" : @"og at det er en et som på ikke jeg af for med den til har", @"nb" : @"og å det er en et som på ikke jeg av for med den til har",
      @"fi" : @"ja on ei se että hän oli mutta ovat niin kun mitä tämä minä olen joka", @"pl" : @"i w nie na się z jest to że do jak ale tak co o ma",
      @"tr" : @"bir ve bu da de için ne çok ben o ile gibi daha var ama değil", @"cs" : @"a je se v na to že s z do jsem ale jak by si tak"};
    NSMutableDictionary *sets = [NSMutableDictionary dictionary];
    for (NSString *l in words) sets[l] = [NSSet setWithArray:[words[l] componentsSeparatedByString:@" "]];
    small = sets;
  });
  NSCountedSet<NSString *> *votes = [NSCountedSet set];
  [s enumerateSubstringsInRange:NSMakeRange(0, length) options:NSStringEnumerationByWords usingBlock:^(NSString *word, NSRange at, NSRange whole, BOOL *stop) {
    word = word.lowercaseString;
    for (NSString *l in small) if ([small[l] containsObject:word]) [votes addObject:l];
  }];
  NSMutableDictionary *counts = [NSMutableDictionary dictionary];
  for (NSString *l in votes) counts[l] = @([votes countForObject:l]);
  return counts;
}
static NSString *language(NSString *s) {
  NSDictionary<NSString *, NSNumber *> *votes = APXLanguageVotes(s);
  NSString *best = nil;
  for (NSString *l in [votes.allKeys sortedArrayUsingSelector:@selector(compare:)])
    if (votes[l].integerValue > (best ? votes[best].integerValue : 0)) best = l;
  return best;
}

CFTypeID CFStringTokenizerGetTypeID(void) { return 0x5447; }
void CFStringTokenizerSetString(CFStringTokenizerRef tokenizer, CFStringRef string, CFRange range) {
  T->_string = [(__bridge NSString *)string copy];
  T->_range = NSMakeRange((NSUInteger)range.location, (NSUInteger)range.length);
  T->_token = NSMakeRange(NSNotFound, 0);
  T->_next = T->_range.location;
}
CFStringTokenizerRef CFStringTokenizerCreate(CFAllocatorRef alloc, CFStringRef string, CFRange range, CFOptionFlags options, CFLocaleRef locale) {
  CFStringTokenizerRef tokenizer = (__bridge_retained CFStringTokenizerRef)[ApxStringTokenizer new];
  T->_options = options;
  CFStringTokenizerSetString(tokenizer, string, range);
  return tokenizer;
}
static CFStringTokenizerTokenType found(ApxStringTokenizer *t, NSRange token) {
  t->_token = token;
  if (token.location == NSNotFound) return kCFStringTokenizerTokenNone;
  t->_next = NSMaxRange(token);
  CFStringTokenizerTokenType type = kCFStringTokenizerTokenNormal;
  if ([t->_string rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet] options:0 range:token].location != NSNotFound)
    type |= kCFStringTokenizerTokenHasHasNumbersMask;
  if ([t->_string rangeOfCharacterFromSet:[[NSCharacterSet letterCharacterSet] invertedSet] options:0 range:token].location != NSNotFound)
    type |= kCFStringTokenizerTokenHasNonLettersMask;
  return type;
}
// The first token that ends after `at`, or with `holding` the one that has it.
static CFStringTokenizerTokenType look(ApxStringTokenizer *t, NSUInteger at, BOOL holding) {
  NSUInteger end = NSMaxRange(t->_range), unit = t->_options & 0xFFFF;
  if (at < t->_range.location || at >= end) return found(t, NSMakeRange(NSNotFound, 0));
  if (unit == kCFStringTokenizerUnitLineBreak) {  // up to the next break, with the spaces before it
    NSUInteger start = holding ? t->_range.location : at, stop = line_break(t->_string, start, end);
    while (holding && stop <= at) stop = line_break(t->_string, start = stop, end);
    return found(t, NSMakeRange(start, stop - start));
  }
  NSStringEnumerationOptions by = unit == kCFStringTokenizerUnitSentence ? NSStringEnumerationBySentences
                                  : unit == kCFStringTokenizerUnitParagraph ? NSStringEnumerationByParagraphs : NSStringEnumerationByWords;
  BOOL gaps = unit == kCFStringTokenizerUnitWordBoundary;  // what lies between words is a token too
  NSUInteger from = holding ? t->_range.location : at;
  __block NSRange token = NSMakeRange(NSNotFound, 0);
  __block NSUInteger last = from;
  [t->_string enumerateSubstringsInRange:NSMakeRange(from, end - from) options:by | NSStringEnumerationSubstringNotRequired
                              usingBlock:^(NSString *s, NSRange word, NSRange whole, BOOL *stop) {
    if (by == NSStringEnumerationByParagraphs) word = whole;
    if (NSMaxRange(word) <= at) { last = NSMaxRange(word); return; }
    if (gaps && word.location > last && word.location > at) token = NSMakeRange(last, word.location - last);
    else if (!holding || NSLocationInRange(at, word)) token = word;
    *stop = YES;
  }];
  if (token.location == NSNotFound && gaps && last < end) token = NSMakeRange(last, end - last);
  return found(t, token);
}
CFStringTokenizerTokenType CFStringTokenizerAdvanceToNextToken(CFStringTokenizerRef tokenizer) { return look(T, T->_next, NO); }
CFStringTokenizerTokenType CFStringTokenizerGoToTokenAtIndex(CFStringTokenizerRef tokenizer, CFIndex index) {
  return look(T, (NSUInteger)index, YES);
}
CFRange CFStringTokenizerGetCurrentTokenRange(CFStringTokenizerRef tokenizer) {
  NSRange r = T->_token;
  return r.location == NSNotFound ? CFRangeMake(kCFNotFound, 0) : CFRangeMake((CFIndex)r.location, (CFIndex)r.length);
}
CFTypeRef CFStringTokenizerCopyCurrentTokenAttribute(CFStringTokenizerRef tokenizer, CFOptionFlags attribute) {
  if (T->_token.location == NSNotFound) return NULL;
  if (attribute == kCFStringTokenizerAttributeLanguage) return CFBridgingRetain(language([T->_string substringWithRange:T->_token]));
  if (attribute != kCFStringTokenizerAttributeLatinTranscription) return NULL;
  return CFBridgingRetain([[T->_string substringWithRange:T->_token] stringByApplyingTransform:NSStringTransformToLatin reverse:NO]);
}
CFStringRef CFStringTokenizerCopyBestStringLanguage(CFStringRef string, CFRange range) {
  return CFBridgingRetain(language([(__bridge NSString *)string substringWithRange:NSMakeRange((NSUInteger)range.location, (NSUInteger)range.length)]));
}
