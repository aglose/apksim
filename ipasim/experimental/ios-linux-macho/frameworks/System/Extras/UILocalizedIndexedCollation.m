#import <UIKit/UILocalizedIndexedCollation.h>
#include "apx.h"
#include <objc/message.h>

// Letters that a language files after Z instead of with their base letter.
static NSString *ownLetters(NSString *language) {
  NSDictionary *own = @{@"sv" : @"ÅÄÖ", @"fi" : @"ÅÄÖ", @"da" : @"ÆØÅ", @"nb" : @"ÆØÅ", @"no" : @"ÆØÅ", @"nn" : @"ÆØÅ"};
  return own[language] ?: @"";
}
// Letters without a decomposition that a collation still puts next to their base letter.
static unichar baseLetter(unichar c) {
  static const unichar map[][2] = {{0xC6, 'A'},  {0xD8, 'O'},  {0x110, 'D'}, {0xD0, 'D'},   {0x141, 'L'},
                                   {0x152, 'O'}, {0xDE, 'T'},  {0xDF, 'S'},  {0x1E9E, 'S'}, {0x131, 'I'},
                                   {0x126, 'H'}, {0x166, 'T'}, {0x14A, 'N'}};
  for (size_t i = 0; i < sizeof map / sizeof *map; i++) if (map[i][0] == c) return map[i][1];
  return c;
}

// The alphabets of languages in other scripts; A-Z and # follow. UNDOCUMENTED: that they do, and the letters that stand for a
// section where the language has more than one way to file.
static NSString *ownAlphabet(NSString *language) {
  NSDictionary *own = @{
    @"ru" : @"АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ", @"uk" : @"АБВГҐДЕЄЖЗИІЇЙКЛМНОПРСТУФХЦЧШЩЬЮЯ", @"bg" : @"АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЬЮЯ",
    @"el" : @"ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ", @"he" : @"אבגדהוזחטיכלמנסעפצקרשת", @"ar" : @"ابتثجحخدذرزسشصضطظعغفقكلمنهوي",
    @"th" : @"กขฃคฅฆงจฉชซฌญฎฏฐฑฒณดตถทธนบปผฝพฟภมยรลวศษสหฬอฮ", @"hi" : @"अआइईउऊऋएऐओऔकखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसह",
    @"ko" : @"ㄱㄴㄷㄹㅁㅂㅅㅇㅈㅊㅋㅌㅍㅎ", @"ja" : @"あかさたなはまやらわ"
  };
  return own[language] ?: @"";
}
// The letter of such an alphabet that a character is filed under, itself if it is one already.
static unichar filed(unichar c) {
  if (c >= 0xAC00 && c < 0xD7A4) return [@"ㄱㄱㄴㄷㄷㄹㅁㅂㅂㅅㅅㅇㅈㅈㅊㅋㅌㅍㅎ" characterAtIndex:(c - 0xAC00) / 588];  // the first of a syllable's letters
  if (c >= 0x30A1 && c <= 0x30F6) c -= 0x60;  // katakana
  if (c >= 0x3041 && c <= 0x3096) {
    static const unichar rows[] = {0x3041, 0x304B, 0x3055, 0x305F, 0x306A, 0x306F, 0x307E, 0x3083, 0x3089, 0x308E, 0x3094, 0x3095};
    int row = sizeof rows / sizeof *rows - 1;
    while (rows[row] > c) row--;
    return [@"あかさたなはまやらわあか" characterAtIndex:row];
  }
  static const unichar finals[][2] = {{0x5DA, 0x5DB}, {0x5DD, 0x5DE}, {0x5DF, 0x5E0}, {0x5E3, 0x5E4}, {0x5E5, 0x5E6},  // Hebrew
                                      {0x3C2, 0x3A3}, {0x621, 0x627}, {0x671, 0x627}, {0x649, 0x64A}, {0x629, 0x647}};
  for (size_t i = 0; i < sizeof finals / sizeof *finals; i++) if (finals[i][0] == c) return finals[i][1];
  return c;
}

static int chinese(NSString *a, NSString *b) {
  unichar x[256], y[256];
  NSUInteger n = MIN(a.length, 256u), m = MIN(b.length, 256u);
  [a getCharacters:x range:NSMakeRange(0, n)];
  [b getCharacters:y range:NSMakeRange(0, m)];
  return apx_chinese_compare(x, (int)n, y, (int)m);
}

@implementation UILocalizedIndexedCollation {
  NSString *_letters;
  NSUInteger _latin;  // where A is
  BOOL _chinese;
  NSArray<NSString *> *_titles;
}
+ (instancetype)currentCollation {
  static UILocalizedIndexedCollation *shared;
  static NSString *language;
  NSString *now = [NSBundle mainBundle].preferredLocalizations.firstObject ?: @"en";
  now = [now componentsSeparatedByString:@"-"].firstObject;
  @synchronized(self) {
    if (!shared || ![now isEqualToString:language]) {
      language = now;
      shared = [[self alloc] init];
      NSString *alphabet = ownAlphabet(now);
      shared->_letters = [NSString stringWithFormat:@"%@ABCDEFGHIJKLMNOPQRSTUVWXYZ%@", alphabet, ownLetters(now)];
      shared->_latin = alphabet.length;
      shared->_chinese = [now isEqualToString:@"zh"] && chinese(@"", @"") != 2;
      NSMutableArray *all = [NSMutableArray array];
      for (NSUInteger i = 0; i < shared->_letters.length; i++)
        [all addObject:[shared->_letters substringWithRange:NSMakeRange(i, 1)]];
      [all addObject:@"#"];
      shared->_titles = [all copy];
    }
    return shared;
  }
}
- (NSArray<NSString *> *)sectionTitles { return _titles; }
- (NSArray<NSString *> *)sectionIndexTitles { return _titles; }
- (NSInteger)sectionForSectionIndexTitleAtIndex:(NSInteger)index {
  return MAX(0, MIN(index, (NSInteger)_titles.count - 1));
}
static NSString *stringOf(id object, SEL selector) {
  id s = ((id(*)(id, SEL))objc_msgSend)(object, selector);
  return [s isKindOfClass:[NSString class]] ? s : @"";
}
- (NSInteger)sectionForObject:(id)object collationStringSelector:(SEL)selector {
  NSString *s = stringOf(object, selector);
  NSUInteger i = 0, n = s.length;
  while (i < n && [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:[s characterAtIndex:i]]) i++;
  if (i == n) return _titles.count - 1;
  NSString *first =
      [s substringWithRange:[s rangeOfComposedCharacterSequenceAtIndex:i]].precomposedStringWithCanonicalMapping;
  NSRange own = [_letters rangeOfString:first.uppercaseString];
  if (own.location != NSNotFound) return own.location;
  if (_latin) {
    // A Thai vowel can stand before the consonant that the word begins with.
    unichar f = [first characterAtIndex:0];
    if (f >= 0xE40 && f <= 0xE44 && i + 1 < n) f = [s characterAtIndex:i + 1];
    f = filed(f);
    own = [_letters rangeOfString:[NSString stringWithCharacters:&f length:1]];
    if (own.location != NSNotFound) return own.location;
    f = filed([first.decomposedStringWithCanonicalMapping.uppercaseString characterAtIndex:0]);
    own = [_letters rangeOfString:[NSString stringWithCharacters:&f length:1]];
    if (own.location != NSNotFound) return own.location;
  }
  if (_chinese && [first characterAtIndex:0] >= 0x2E80) {  // UTS 35: U+FDD0 and a letter stand before all that begins with that letter's sound
    NSInteger section = -1;
    for (NSInteger i = 0; i < 26; i++)  // no sound begins with I, U or V: those stand behind everything
      if (chinese([NSString stringWithFormat:@"%C%C", (unichar)0xFDD0, (unichar)('A' + i)], first) <= 0) section = i;
    return section < 0 ? (NSInteger)_titles.count - 1 : section;
  }
  unichar c = baseLetter([first.decomposedStringWithCanonicalMapping characterAtIndex:0]);  // before ß becomes SS
  if (c < 128) c = toupper(c);
  else c = baseLetter([[NSString stringWithCharacters:&c length:1].uppercaseString characterAtIndex:0]);
  return c >= 'A' && c <= 'Z' ? (NSInteger)_latin + c - 'A' : (NSInteger)_titles.count - 1;
}
- (NSArray *)sortedArrayFromArray:(NSArray *)array collationStringSelector:(SEL)selector {
  return [array sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(id a, id b) {
    int order = self->_chinese ? chinese(stringOf(a, selector), stringOf(b, selector)) : 2;
    return order == 2 ? [stringOf(a, selector) localizedCompare:stringOf(b, selector)] : order;
  }];
}
@end
