// Classes of words by rules: the small words of English from lists, the others by their ending and by what stands before them. This finds what
// a sentence is about, and is wrong now and then; the original asks a model that was trained. Other languages have no classes here, only names
// that are known in all of them.
#import "Tagger_Private.h"

@implementation ApxTag
@end

#pragma clang diagnostic ignored "-Wobjc-string-concatenation"
static NSDictionary<NSString *, NSString *> *known(void) {
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    // Where a word may be several things, the first list has it.
    NSArray *lists = @[
      @"Determiner", @"the a an this that these those each every some any no my your his her its our their all both another either neither which whose",
      @"Pronoun", @"i you he she it we they me him us them myself yourself himself herself itself ourselves themselves who whom what mine yours hers ours theirs someone "
                  @"somebody something anyone anybody anything everyone everybody everything nobody nothing one",
      @"Preposition", @"of in on at by for with from into onto over under about after before between among through during without within against toward towards upon across behind "
                      @"beyond near since until above below beside besides despite except inside outside around along past like than as",
      @"Conjunction", @"and or but nor so yet because although though if unless while whereas whether",
      @"Particle", @"to not n't up off",
      @"Verb", @"am is are was were be been being have has had do does did will would shall should can could may might must go goes went gone get gets got make makes made say says said "
               @"take takes took taken see sees saw seen come comes came know knows knew think thinks thought want wants give gives gave given use uses find finds found tell tells told "
               @"ask asks work works seem seems feel feels felt try tries leave leaves left call calls need needs become becomes became keep keeps kept let lets begin begins began run runs "
               @"ran write writes wrote written read reads sit sits sat stand stands stood lose loses lost pay pays paid meet meets met bring brings brought buy buys bought eat eats ate "
               @"love loves hate hates live lives play plays help helps show shows hear hears heard open opens close closes start starts stop stops send sends sent jumps jump jumped",
      @"Adverb", @"very too also just only now then here there never always often again still already soon even ever almost quite rather perhaps maybe well when where why how "
                 @"today tomorrow yesterday away together once twice",
      @"Adjective", @"good bad new old great big small large little long short high low young own other same few many much more most last first next early late important public able "
                    @"free full hot cold warm nice red green blue white black brown yellow quick slow fast lazy happy sad beautiful easy hard strong weak dark bright clean rich poor best "
                    @"better worse worst real true false right wrong sure ready simple such",
      @"Number", @"zero two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty "
                 @"seventy eighty ninety hundred thousand million billion",
      @"Interjection", @"oh hey hello hi wow ouch yes yeah ah hmm thanks please okay ok goodbye bye"];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < lists.count; i += 2)
      for (NSString *w in [lists[i + 1] componentsSeparatedByString:@" "]) if (!d[w]) d[w] = lists[i];
    all = d;
  });
  return all;
}
static NSDictionary<NSString *, NSString *> *names(void) {
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    // Places by the locale's own names of the countries, and large cities; given names that are common in several languages.
    NSLocale *english = [NSLocale localeWithLocaleIdentifier:@"en_US"];
    for (NSString *code in NSLocale.ISOCountryCodes) {
      NSString *name = [english localizedStringForCountryCode:code];
      if (name.length > 2 && ![name isEqualToString:code]) d[name.lowercaseString] = @"PlaceName";
    }
    for (NSString *w in [@"london,paris,berlin,madrid,rome,vienna,amsterdam,brussels,lisbon,dublin,athens,moscow,istanbul,cairo,lagos,nairobi,dubai,mumbai,delhi,tokyo,kyoto,osaka,seoul,"
                          "beijing,shanghai,hong kong,bangkok,singapore,sydney,melbourne,new york,los angeles,san francisco,chicago,boston,seattle,washington,houston,miami,toronto,vancouver,"
                          "montreal,mexico city,buenos aires,rio de janeiro,sao paulo,california,texas,florida,europe,asia,africa,america,australia,munich,hamburg,milan,barcelona,oxford,"
                          "cambridge,stockholm,oslo,copenhagen,helsinki,warsaw,prague,budapest,zurich,geneva,england,scotland,wales" componentsSeparatedByString:@","]) d[w] = @"PlaceName";
    for (NSString *w in [@"james john robert michael william david richard joseph thomas charles daniel matthew anthony mark paul steven andrew george kenneth peter edward brian kevin ryan "
                          "jacob nicholas eric jonathan stephen larry justin scott brandon benjamin samuel gregory frank alexander patrick jack dennis jerry tim tom mary patricia jennifer linda "
                          "elizabeth barbara susan jessica sarah karen lisa nancy betty margaret sandra ashley emily kimberly donna michelle carol amanda melissa deborah stephanie rebecca laura "
                          "helen sharon cynthia kathleen amy angela anna ruth brenda pamela nicole samantha katherine emma christine catherine olivia sophia julia maria alice bob kate jane sophie "
                          "charlotte hannah lucas leo oliver harry henry max felix hans karl marie pierre jean carlos juan jose luis ana ivan olga yuki kenji ali fatima mohammed ahmed" componentsSeparatedByString:@" "])
      if (!d[w]) d[w] = @"PersonalName";
    all = d;
  });
  return all;
}
static BOOL capital(NSString *w) { return w.length && [NSCharacterSet.uppercaseLetterCharacterSet characterIsMember:[w characterAtIndex:0]]; }
static BOOL among(NSString *w, NSString *list) { return [[NSString stringWithFormat:@" %@ ", list] containsString:[NSString stringWithFormat:@" %@ ", w]]; }

static NSString *classOf(NSString *word, NSString *before, NSString *beforeWord) {
  NSString *w = word.lowercaseString, *listed = known()[w];
  if ([w rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].length) return @"Number";
  BOOL afterVerbal = [beforeWord isEqualToString:@"to"] || among(beforeWord ?: @"-", @"will would shall should can could may might must do does did n't not let");
  if (listed && !([listed isEqual:@"Verb"] && [before isEqual:@"Determiner"])) {
    if ([w isEqual:@"her"] || [w isEqual:@"that"]) return @"Determiner";
    return listed;
  }
  BOOL named = [before isEqual:@"Determiner"] || [before isEqual:@"Adjective"] || [before isEqual:@"Number"];
  for (NSString *end in @[@"tion", @"sion", @"ness", @"ment", @"ity", @"ship", @"hood", @"ism", @"ist", @"ance", @"ence"]) if (w.length > end.length + 2 && [w hasSuffix:end]) return @"Noun";
  if (w.length > 4 && [w hasSuffix:@"ly"]) return @"Adverb";
  for (NSString *end in @[@"ous", @"ful", @"able", @"ible", @"ive", @"less", @"ish", @"ical", @"ic", @"al"]) if (w.length > end.length + 2 && [w hasSuffix:end]) return @"Adjective";
  if (afterVerbal) return @"Verb";
  if (!named && w.length > 4 && ([w hasSuffix:@"ing"] || [w hasSuffix:@"ed"])) return @"Verb";
  if ([before isEqual:@"Pronoun"] && !capital(word)) return @"Verb";
  return @"Noun";
}

NSArray<ApxTag *> *APXTagsOf(NSString *text, NSString *language, BOOL join) {
  NSMutableArray<ApxTag *> *all = [NSMutableArray array];
  BOOL english = [language ?: APXLanguageOf(text) ?: @"en" hasPrefix:@"en"];
  NSUInteger length = text.length;
  ApxTag *(^add)(NSRange, ApxTagKind, NSString *) = ^(NSRange r, ApxTagKind kind, NSString *lexical) {
    ApxTag *t = [ApxTag new];
    t->_range = r, t->_kind = kind, t->_lexical = lexical;
    [all addObject:t];
    return t;
  };
  __block BOOL quoted = NO;
  void (^between)(NSUInteger, NSUInteger) = ^(NSUInteger at, NSUInteger end) {
    while (at < end) {
      unichar c = [text characterAtIndex:at];
      if (APXIsWhitespace(c, YES)) {
        NSUInteger from = at;
        BOOL paragraph = NO;
        for (; at < end && APXIsWhitespace([text characterAtIndex:at], YES); at++) {
          c = [text characterAtIndex:at];
          paragraph |= c == '\n' || c == '\r' || c == 0x2029 || c == 0x85;
        }
        add(NSMakeRange(from, at - from), ApxTagWhitespace, paragraph ? @"ParagraphBreak" : @"Whitespace");
        continue;
      }
      NSRange one = NSIntersectionRange([text rangeOfComposedCharacterSequenceAtIndex:at], NSMakeRange(at, end - at));
      BOOL mark = [NSCharacterSet.punctuationCharacterSet characterIsMember:c];
      NSString *sort = @"Punctuation";
      if (c == '"') sort = (quoted = !quoted) ? @"OpenQuote" : @"CloseQuote";
      else if (c == 0x201C || c == 0x2018 || c == 0xAB) sort = @"OpenQuote";
      else if (c == 0x201D || c == 0x2019 || c == 0xBB || c == '\'') sort = @"CloseQuote";
      else if (c == '(' || c == '[' || c == '{') sort = @"OpenParenthesis";
      else if (c == ')' || c == ']' || c == '}') sort = @"CloseParenthesis";
      else if (c == '.' || c == '!' || c == '?' || c == 0x2026 || c == 0x3002 || c == 0xFF01 || c == 0xFF1F) sort = @"SentenceTerminator";
      else if (c == '-' || c == 0x2013 || c == 0x2014) sort = @"Dash";
      add(one, mark ? ApxTagPunctuation : ApxTagOther, mark ? sort : @"Other");
      at = MAX(at + 1, NSMaxRange(one));
    }
  };
  __block NSUInteger last = 0;
  [text enumerateSubstringsInRange:NSMakeRange(0, length) options:NSStringEnumerationByWords usingBlock:^(NSString *word, NSRange r, NSRange whole, BOOL *stop) {
    if (r.location > last) between(last, r.location);
    last = NSMaxRange(r);
    // "don't" is two words: "do" and "n't"; and "it's" are "it" and "'s".
    NSString *plain = [word stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"].lowercaseString;
    NSUInteger tail = !english ? 0 : [plain hasSuffix:@"n't"] && plain.length > 3 ? 3 : 0;
    NSRange quote = [plain rangeOfString:@"'" options:NSBackwardsSearch];
    if (english && !tail && quote.length && quote.location && plain.length - quote.location <= 3) tail = plain.length - quote.location;
    add(NSMakeRange(r.location, r.length - tail), ApxTagWord, @"OtherWord");
    if (tail) add(NSMakeRange(NSMaxRange(r) - tail, tail), ApxTagWord, tail == 3 && [plain hasSuffix:@"n't"] ? @"Adverb" : [plain hasSuffix:@"'s"] ? @"Particle" : @"Verb");
  }];
  if (last < length) between(last, length);

  NSString *before = nil, *beforeWord = nil;
  BOOL first = YES;  // of a sentence
  NSMutableArray<ApxTag *> *words = [NSMutableArray array];
  for (ApxTag *t in all) {
    if (t->_kind != ApxTagWord) {
      if ([t->_lexical isEqual:@"SentenceTerminator"] || [t->_lexical isEqual:@"ParagraphBreak"]) first = YES, before = beforeWord = nil;
      continue;
    }
    NSString *w = [text substringWithRange:t->_range], *low = w.lowercaseString;
    [words addObject:t];
    if (english && [t->_lexical isEqual:@"OtherWord"]) t->_lexical = classOf(w, before, beforeWord);
    NSString *name = capital(w) ? names()[low] : nil;
    ApxTag *previous = words.count > 1 ? words[words.count - 2] : nil;
    // The words of one name stand next to each other, with a space or a hyphen between them.
    BOOL adjacent = previous && t->_range.location - NSMaxRange(previous->_range) == 1 && !first;
    if (capital(w) && adjacent) {
      NSString *two = [text substringWithRange:NSUnionRange(previous->_range, t->_range)].lowercaseString, *place = names()[two];
      if (place) {
        previous->_name = name = place;
        if (english) previous->_lexical = @"Noun";
      }
      else if (english && among(low, @"inc corp corporation company ltd llc university institute association bank foundation group") && capital([text substringWithRange:previous->_range])) {
        name = @"OrganizationName";
        for (NSUInteger k = words.count - 1; k-- > 0 && capital([text substringWithRange:words[k]->_range]) && NSMaxRange(words[k]->_range) + 1 == words[k + 1]->_range.location;)
          words[k]->_name = name, words[k]->_lexical = @"Noun";
      } else if (!name && [previous->_name isEqual:@"PersonalName"] && ![known()[low] isEqual:@"Pronoun"]) name = @"PersonalName";
      else if (!name && previous && among([text substringWithRange:previous->_range].lowercaseString, @"mr mrs ms dr prof sir president") && capital(w)) name = @"PersonalName";
    }
    // "May" and "Will" begin a sentence more often than they are somebody.
    if (name && known()[low] && !adjacent) name = nil;
    t->_name = name;
    if (name && english) t->_lexical = @"Noun";
    before = t->_lexical, beforeWord = low, first = NO;
  }
  if (!join) return all;
  NSMutableArray<ApxTag *> *joined = [NSMutableArray array];
  for (NSUInteger i = 0; i < all.count; i++) {
    ApxTag *t = all[i];
    while (t->_name && i + 2 < all.count && all[i + 1]->_range.length == 1 && all[i + 1]->_kind != ApxTagWord && ![all[i + 1]->_lexical isEqual:@"SentenceTerminator"] &&
           (all[i + 1]->_kind == ApxTagWhitespace || [all[i + 1]->_lexical isEqual:@"Dash"]) && [all[i + 2]->_name isEqual:t->_name]) {
      t->_range = NSUnionRange(t->_range, all[i + 2]->_range);
      i += 2;
    }
    [joined addObject:t];
  }
  return joined;
}

NSString *APXLanguageOf(NSString *text) {
  NSDictionary<NSString *, NSNumber *> *votes = APXLanguageVotes(text);
  NSString *best = nil;
  for (NSString *l in [votes.allKeys sortedArrayUsingSelector:@selector(compare:)]) if (votes[l].integerValue > votes[best ?: @""].integerValue) best = l;
  return best;
}
NSString *APXScriptOf(NSString *text) {
  static const struct { unichar from, to; const char *name; } scripts[] = {
    {0x41, 0x24F, "Latn"}, {0x370, 0x3FF, "Grek"}, {0x400, 0x52F, "Cyrl"}, {0x531, 0x58F, "Armn"}, {0x591, 0x5FF, "Hebr"}, {0x600, 0x6FF, "Arab"}, {0x900, 0x97F, "Deva"},
    {0x980, 0x9FF, "Beng"}, {0xA00, 0xA7F, "Guru"}, {0xA80, 0xAFF, "Gujr"}, {0xB00, 0xB7F, "Orya"}, {0xB80, 0xBFF, "Taml"}, {0xC00, 0xC7F, "Telu"}, {0xC80, 0xCFF, "Knda"},
    {0xD00, 0xD7F, "Mlym"}, {0xD80, 0xDFF, "Sinh"}, {0xE00, 0xE7F, "Thai"}, {0xE80, 0xEFF, "Laoo"}, {0xF00, 0xFFF, "Tibt"}, {0x1000, 0x109F, "Mymr"}, {0x10A0, 0x10FF, "Geor"},
    {0x1100, 0x11FF, "Kore"}, {0x1200, 0x139F, "Ethi"}, {0x13A0, 0x13FF, "Cher"}, {0x1400, 0x167F, "Cans"}, {0x1780, 0x17FF, "Khmr"}, {0x1800, 0x18AF, "Mong"},
    {0x1E00, 0x1EFF, "Latn"}, {0x3040, 0x30FF, "Jpan"}, {0x4E00, 0x9FFF, "Hans"}, {0xAC00, 0xD7A3, "Kore"}};
  enum { Count = sizeof scripts / sizeof *scripts };
  NSUInteger votes[Count] = {0}, most = 0, length = MIN(text.length, 4000u);
  BOOL any = NO, kana = NO;
  for (NSUInteger i = 0; i < length; i++) {
    unichar c = [text characterAtIndex:i];
    if (![NSCharacterSet.letterCharacterSet characterIsMember:c]) continue;
    for (NSUInteger k = 0; k < Count; k++) if (c >= scripts[k].from && c <= scripts[k].to) { votes[k]++; any = YES; kana |= c >= 0x3040 && c <= 0x30FF; break; }
  }
  if (!any) return @"Zyyy";
  for (NSUInteger k = 1; k < Count; k++) if (votes[k] > votes[most]) most = k;
  return kana && !strcmp(scripts[most].name, "Hans") ? @"Jpan" : @(scripts[most].name);
}
