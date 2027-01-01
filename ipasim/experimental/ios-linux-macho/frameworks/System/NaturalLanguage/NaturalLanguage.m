// NaturalLanguage: a tokenizer on the enumerations of NSString, a recognizer of languages that counts scripts and small words, and a tagger
// by the rules that NSLinguisticTagger has (Foundation/format/Tagger.m). There are no models: no stems, no moods, no vectors of the system.
#import "Tagger_Private.h"
#include <NaturalLanguage/NaturalLanguage.h>

// Languages and scripts by their codes in BCP 47 and ISO 15924.
NLLanguage const NLLanguageAmharic = @"am", NLLanguageArabic = @"ar", NLLanguageArmenian = @"hy", NLLanguageBengali = @"bn", NLLanguageBulgarian = @"bg",
    NLLanguageBurmese = @"my", NLLanguageCatalan = @"ca", NLLanguageCherokee = @"chr", NLLanguageCroatian = @"hr", NLLanguageCzech = @"cs", NLLanguageDanish = @"da",
    NLLanguageDutch = @"nl", NLLanguageEnglish = @"en", NLLanguageFinnish = @"fi", NLLanguageFrench = @"fr", NLLanguageGeorgian = @"ka", NLLanguageGerman = @"de",
    NLLanguageGreek = @"el", NLLanguageGujarati = @"gu", NLLanguageHebrew = @"he", NLLanguageHindi = @"hi", NLLanguageHungarian = @"hu", NLLanguageIcelandic = @"is",
    NLLanguageIndonesian = @"id", NLLanguageItalian = @"it", NLLanguageJapanese = @"ja", NLLanguageKannada = @"kn", NLLanguageKazakh = @"kk", NLLanguageKhmer = @"km",
    NLLanguageKorean = @"ko", NLLanguageLao = @"lo", NLLanguageMalay = @"ms", NLLanguageMalayalam = @"ml", NLLanguageMarathi = @"mr", NLLanguageMongolian = @"mn",
    NLLanguageNorwegian = @"nb", NLLanguageOriya = @"or", NLLanguagePersian = @"fa", NLLanguagePolish = @"pl", NLLanguagePortuguese = @"pt", NLLanguagePunjabi = @"pa",
    NLLanguageRomanian = @"ro", NLLanguageRussian = @"ru", NLLanguageSimplifiedChinese = @"zh-Hans", NLLanguageSinhalese = @"si", NLLanguageSlovak = @"sk",
    NLLanguageSpanish = @"es", NLLanguageSwedish = @"sv", NLLanguageTamil = @"ta", NLLanguageTelugu = @"te", NLLanguageThai = @"th", NLLanguageTibetan = @"bo",
    NLLanguageTraditionalChinese = @"zh-Hant", NLLanguageTurkish = @"tr", NLLanguageUkrainian = @"uk", NLLanguageUrdu = @"ur", NLLanguageVietnamese = @"vi",
    NLLanguageUndetermined = @"und";
NLScript const NLScriptArabic = @"Arab", NLScriptArmenian = @"Armn", NLScriptBengali = @"Beng", NLScriptCanadianAboriginalSyllabics = @"Cans",
    NLScriptCherokee = @"Cher", NLScriptCyrillic = @"Cyrl", NLScriptDevanagari = @"Deva", NLScriptEthiopic = @"Ethi", NLScriptGeorgian = @"Geor",
    NLScriptGreek = @"Grek", NLScriptGujarati = @"Gujr", NLScriptGurmukhi = @"Guru", NLScriptHebrew = @"Hebr", NLScriptJapanese = @"Jpan", NLScriptKannada = @"Knda",
    NLScriptKhmer = @"Khmr", NLScriptKorean = @"Kore", NLScriptLao = @"Laoo", NLScriptLatin = @"Latn", NLScriptMalayalam = @"Mlym", NLScriptMongolian = @"Mong",
    NLScriptMyanmar = @"Mymr", NLScriptOriya = @"Orya", NLScriptSimplifiedChinese = @"Hans", NLScriptSinhala = @"Sinh", NLScriptTamil = @"Taml",
    NLScriptTelugu = @"Telu", NLScriptThai = @"Thai", NLScriptTibetan = @"Tibt", NLScriptTraditionalChinese = @"Hant", NLScriptUndetermined = @"Zyyy";
// UNDOCUMENTED: the values of what follows; they are the names' ends.
NLTagScheme const NLTagSchemeTokenType = @"TokenType", NLTagSchemeLexicalClass = @"LexicalClass", NLTagSchemeNameType = @"NameType",
    NLTagSchemeNameTypeOrLexicalClass = @"NameTypeOrLexicalClass", NLTagSchemeLemma = @"Lemma", NLTagSchemeLanguage = @"Language", NLTagSchemeScript = @"Script",
    NLTagSchemeSentimentScore = @"SentimentScore";
NLTag const NLTagWord = @"Word", NLTagPunctuation = @"Punctuation", NLTagWhitespace = @"Whitespace", NLTagOther = @"Other", NLTagNoun = @"Noun", NLTagVerb = @"Verb",
    NLTagAdjective = @"Adjective", NLTagAdverb = @"Adverb", NLTagPronoun = @"Pronoun", NLTagDeterminer = @"Determiner", NLTagParticle = @"Particle",
    NLTagPreposition = @"Preposition", NLTagNumber = @"Number", NLTagConjunction = @"Conjunction", NLTagInterjection = @"Interjection", NLTagClassifier = @"Classifier",
    NLTagIdiom = @"Idiom", NLTagOtherWord = @"OtherWord", NLTagSentenceTerminator = @"SentenceTerminator", NLTagOpenQuote = @"OpenQuote",
    NLTagCloseQuote = @"CloseQuote", NLTagOpenParenthesis = @"OpenParenthesis", NLTagCloseParenthesis = @"CloseParenthesis", NLTagWordJoiner = @"WordJoiner",
    NLTagDash = @"Dash", NLTagOtherPunctuation = @"Punctuation", NLTagParagraphBreak = @"ParagraphBreak", NLTagOtherWhitespace = @"Whitespace",
    NLTagPersonalName = @"PersonalName", NLTagOrganizationName = @"OrganizationName", NLTagPlaceName = @"PlaceName";
NLContextualEmbeddingKey const NLContextualEmbeddingKeyLanguages = @"Languages", NLContextualEmbeddingKeyRevision = @"Revision",
    NLContextualEmbeddingKeyScripts = @"Scripts";

static NSRange clamp(NSRange r, NSUInteger length) { return r.location >= length ? NSMakeRange(length, 0) : NSIntersectionRange(r, NSMakeRange(0, length)); }
// The tokens of a unit in the range, as they are in the whole string.
static void each(NSString *s, NLTokenUnit unit, NSRange range, void (^found)(NSRange r, BOOL *stop)) {
  range = clamp(range, s.length);
  __block BOOL stop = NO;
  if (unit == NLTokenUnitDocument) { if (s.length) found(NSMakeRange(0, s.length), &stop); return; }
  // From the paragraph's start: a word or a sentence that the range cuts is still whole.
  NSRange whole = s.length ? [s paragraphRangeForRange:range] : range;
  NSStringEnumerationOptions by = unit == NLTokenUnitWord ? NSStringEnumerationByWords : unit == NLTokenUnitSentence ? NSStringEnumerationBySentences : NSStringEnumerationByParagraphs;
  [s enumerateSubstringsInRange:whole options:by | NSStringEnumerationSubstringNotRequired usingBlock:^(NSString *_, NSRange r, NSRange enclosing, BOOL *end) {
    if (unit != NLTokenUnitWord) r = enclosing;
    if (r.location >= NSMaxRange(range) && range.length) { *end = YES; return; }
    if (NSMaxRange(r) <= range.location) return;
    found(r, &stop);
    *end = stop;
  }];
}

@implementation NLTokenizer {
  NSString *_language;  // the rules of words are those of Unicode for each
}
- (instancetype)initWithUnit:(NLTokenUnit)unit {
  if ((self = [super init])) _unit = unit;
  return self;
}
- (void)setLanguage:(NLLanguage)language { _language = language; }
- (void)enumerateTokensInRange:(NSRange)range usingBlock:(void(NS_NOESCAPE ^)(NSRange, NLTokenizerAttributes, BOOL *))block {
  NSString *s = _string;
  each(s, _unit, range, ^(NSRange r, BOOL *stop) {
    NLTokenizerAttributes flags = 0;
    if (self->_unit == NLTokenUnitWord) {
      if ([s rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet options:0 range:r].length) flags |= NLTokenizerAttributeNumeric;
      if ([s rangeOfCharacterFromSet:NSCharacterSet.symbolCharacterSet options:0 range:r].length) flags |= NLTokenizerAttributeSymbolic;
      unichar c = [s characterAtIndex:r.location];
      if (c == 0xD83C || c == 0xD83D || c == 0xD83E || (c >= 0x2600 && c < 0x27C0)) flags |= NLTokenizerAttributeEmoji;
    }
    block(r, flags, stop);
  });
}
- (NSArray<NSValue *> *)tokensForRange:(NSRange)range {
  NSMutableArray *all = [NSMutableArray array];
  [self enumerateTokensInRange:range usingBlock:^(NSRange r, NLTokenizerAttributes f, BOOL *stop) { [all addObject:[NSValue valueWithRange:r]]; }];
  return all;
}
// What lies between tokens is one character that belongs to none.
- (NSRange)tokenRangeAtIndex:(NSUInteger)i { return i < _string.length ? [self tokenRangeForRange:NSMakeRange(i, 1)] : NSMakeRange(NSNotFound, 0); }
- (NSRange)tokenRangeForRange:(NSRange)range {
  __block NSRange all = clamp(range, _string.length);
  each(_string, _unit, range, ^(NSRange r, BOOL *stop) { all = NSUnionRange(all, r); });
  return all;
}
@end

@implementation NLLanguageRecognizer {
  NSMutableDictionary<NSString *, NSNumber *> *_votes;
}
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _votes = [NSMutableDictionary dictionary];
  _languageHints = @{};
  _languageConstraints = @[];
  return self;
}
+ (NLLanguage)dominantLanguageForString:(NSString *)string { return APXLanguageOf(string); }
- (void)processString:(NSString *)string {
  NSDictionary<NSString *, NSNumber *> *more = APXLanguageVotes(string);
  for (NSString *l in more) _votes[l] = @(_votes[l].doubleValue + more[l].doubleValue);
}
- (void)reset { [_votes removeAllObjects]; }
- (NLLanguage)dominantLanguage { return [self languageHypothesesWithMaximum:1].allKeys.firstObject; }
// The votes as shares. A hint weighs its language, as the likelihood that the app had expected; those without one are unlikely then.
- (NSDictionary *)languageHypothesesWithMaximum:(NSUInteger)most {
  NSMutableDictionary<NSString *, NSNumber *> *all = [NSMutableDictionary dictionary];
  double sum = 0;
  for (NSString *l in _votes) {
    if (_languageConstraints.count && ![_languageConstraints containsObject:l]) continue;
    double v = _votes[l].doubleValue * (_languageHints.count ? MAX(_languageHints[l].doubleValue, .01) : 1);
    v *= v;  // what is ahead is ahead by more than its share of the small words
    all[l] = @(v);
    sum += v;
  }
  NSArray<NSString *> *order = [all.allKeys sortedArrayUsingComparator:^(NSString *a, NSString *b) {
    NSComparisonResult r = [all[b] compare:all[a]];
    return r ?: [a compare:b];
  }];
  NSMutableDictionary *best = [NSMutableDictionary dictionary];
  for (NSString *l in order) if (best.count < most && sum > 0) best[l] = @(all[l].doubleValue / sum);
  return best;
}
@end

@interface ApxTagRange : NSObject {
 @public
  NSRange _range;
  NSString *_language;
}
@end
@implementation ApxTagRange
@end

@implementation NLTagger {
  NSString *_string, *_seen;
  NSArray<ApxTag *> *_tags[2];
  NSMutableArray<ApxTagRange *> *_languages;
  NSMutableDictionary<NSString *, NSArray *> *_models, *_gazetteers;
}
- (instancetype)initWithTagSchemes:(NSArray<NLTagScheme> *)schemes {
  if (!(self = [super init])) return nil;
  _tagSchemes = [schemes copy];
  _languages = [NSMutableArray array];
  _models = [NSMutableDictionary dictionary];
  _gazetteers = [NSMutableDictionary dictionary];
  return self;
}
- (NSString *)string { return _string; }
- (void)setString:(NSString *)s {
  _string = s;
  _seen = nil;
  [_languages removeAllObjects];
}
- (void)setLanguage:(NLLanguage)language range:(NSRange)range {
  ApxTagRange *r = [ApxTagRange new];
  r->_range = clamp(range, _string.length), r->_language = [language copy];
  [_languages addObject:r];
  _seen = nil;
}
- (void)setOrthography:(NSOrthography *)o range:(NSRange)range { [self setLanguage:o.dominantLanguage range:range]; }
- (NSString *)_apxLanguage:(NSRange)at {
  for (ApxTagRange *r in _languages.reverseObjectEnumerator) if (NSLocationInRange(at.location, r->_range)) return r->_language;
  return nil;
}
- (NLLanguage)dominantLanguage { return !_string ? nil : [self _apxLanguage:NSMakeRange(0, 0)] ?: APXLanguageOf(_string) ?: NLLanguageUndetermined; }
+ (NSArray<NLTagScheme> *)availableTagSchemesForUnit:(NLTokenUnit)unit language:(NLLanguage)language {
  if (unit != NLTokenUnitWord) return @[NLTagSchemeLanguage, NLTagSchemeScript];
  NSArray *all = @[NLTagSchemeTokenType, NLTagSchemeLanguage, NLTagSchemeScript];
  return [language isEqual:NLLanguageEnglish] ? [all arrayByAddingObjectsFromArray:@[NLTagSchemeLexicalClass, NLTagSchemeNameType, NLTagSchemeNameTypeOrLexicalClass]] : all;
}
+ (void)requestAssetsForLanguage:(NLLanguage)language tagScheme:(NLTagScheme)scheme completionHandler:(void (^)(NLTaggerAssetsResult, NSError *_Nullable))handler {
  BOOL there = [[self availableTagSchemesForUnit:NLTokenUnitWord language:language] containsObject:scheme];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(there ? NLTaggerAssetsResultAvailable : NLTaggerAssetsResultNotAvailable, nil); });
}
- (void)setModels:(NSArray<NLModel *> *)models forTagScheme:(NLTagScheme)scheme { _models[scheme] = [models copy]; }
- (NSArray<NLModel *> *)modelsForTagScheme:(NLTagScheme)scheme { return _models[scheme] ?: @[]; }
- (void)setGazetteers:(NSArray<NLGazetteer *> *)all forTagScheme:(NLTagScheme)scheme { _gazetteers[scheme] = [all copy]; }
- (NSArray<NLGazetteer *> *)gazetteersForTagScheme:(NLTagScheme)scheme { return _gazetteers[scheme] ?: @[]; }

- (NSArray<ApxTag *> *)_apxTags:(BOOL)joined {
  if (![_seen isEqual:_string]) _seen = [_string copy], _tags[0] = _tags[1] = nil;
  if (!_tags[joined]) _tags[joined] = APXTagsOf(_seen ?: @"", [self _apxLanguage:NSMakeRange(0, 0)], joined);
  return _tags[joined];
}
- (NSString *)_apxTag:(NSString *)scheme of:(ApxTag *)t range:(NSRange)r {
  NSString *text = [_string substringWithRange:r];
  for (NLGazetteer *g in _gazetteers[scheme]) {
    NSString *label = [g labelForString:text];
    if (label) return label;
  }
  if ([scheme isEqual:NLTagSchemeLanguage]) return [self _apxLanguage:r] ?: t ? self.dominantLanguage : APXLanguageOf(text) ?: NLLanguageUndetermined;
  if ([scheme isEqual:NLTagSchemeScript]) return APXScriptOf(text);
  if ([scheme isEqual:NLTagSchemeSentimentScore]) { apx_gap("NLTagger: the mood of a text"); return nil; }
  if (!t) return [scheme isEqual:NLTagSchemeTokenType] ? NLTagOther : nil;
  static NSString *const kinds[] = {@"Word", @"Punctuation", @"Whitespace", @"Other"};
  if ([scheme isEqual:NLTagSchemeTokenType]) return kinds[t->_kind];
  if ([scheme isEqual:NLTagSchemeLexicalClass]) return t->_lexical;
  if ([scheme isEqual:NLTagSchemeNameTypeOrLexicalClass]) return t->_name ?: t->_lexical;
  if ([scheme isEqual:NLTagSchemeNameType]) return t->_name ?: t->_kind == ApxTagWord ? NLTagOtherWord : t->_lexical;
  if ([scheme isEqual:NLTagSchemeLemma] && t->_kind == ApxTagWord) apx_gap("NLTagger: the stems of words");
  return nil;
}
- (void)enumerateTagsInRange:(NSRange)range unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme options:(NLTaggerOptions)options
                  usingBlock:(void(NS_NOESCAPE ^)(NLTag _Nullable, NSRange, BOOL *))block {
  if (![_tagSchemes containsObject:scheme]) return;
  range = clamp(range, _string.length);
  if (unit != NLTokenUnitWord) {
    each(_string, unit, range, ^(NSRange r, BOOL *stop) { block([self _apxTag:scheme of:nil range:r], r, stop); });
    return;
  }
  BOOL stop = NO;
  NSArray<ApxTag *> *all = [self _apxTags:(options & NLTaggerJoinNames) != 0];
  for (NSUInteger i = 0; i < all.count && !stop; i++) {
    ApxTag *t = all[i];
    NSRange r = t->_range;
    // "n't" and "'s" stand next to their word without anything between.
    if (options & NLTaggerJoinContractions)
      while (t->_kind == ApxTagWord && i + 1 < all.count && all[i + 1]->_kind == ApxTagWord) r = NSUnionRange(r, all[++i]->_range);
    if (NSMaxRange(r) <= range.location || options & (1u << t->_kind)) continue;
    if (r.location >= NSMaxRange(range)) break;
    block([self _apxTag:scheme of:t range:r], r, &stop);
  }
}
- (NLTag)tagAtIndex:(NSUInteger)i unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme tokenRange:(NSRangePointer)at {
  __block NSString *found = nil;
  __block NSRange r = NSMakeRange(NSNotFound, 0);
  if (i < _string.length) [self enumerateTagsInRange:NSMakeRange(i, 1) unit:unit scheme:scheme options:0 usingBlock:^(NSString *tag, NSRange token, BOOL *stop) { found = tag, r = token, *stop = YES; }];
  if (at) *at = r;
  return found;
}
- (NSArray<NLTag> *)tagsInRange:(NSRange)range unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme options:(NLTaggerOptions)options tokenRanges:(NSArray<NSValue *> **)ranges {
  NSMutableArray *tags = [NSMutableArray array], *at = [NSMutableArray array];
  [self enumerateTagsInRange:range unit:unit scheme:scheme options:options usingBlock:^(NSString *tag, NSRange r, BOOL *stop) {
    [tags addObject:tag ?: @""];
    [at addObject:[NSValue valueWithRange:r]];
  }];
  if (ranges) *ranges = at;
  return tags;
}
// The rules know one tag, and languages by their votes.
- (NSDictionary *)tagHypothesesAtIndex:(NSUInteger)i unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme maximumCount:(NSUInteger)most tokenRange:(NSRangePointer)at {
  NSRange r;
  NSString *tag = [self tagAtIndex:i unit:unit scheme:scheme tokenRange:&r];
  if (at) *at = r;
  if (!tag || !most) return @{};
  if (![scheme isEqual:NLTagSchemeLanguage]) return @{tag : @1.0};
  NLLanguageRecognizer *votes = [NLLanguageRecognizer new];
  [votes processString:unit == NLTokenUnitWord ? _string : [_string substringWithRange:r]];
  return [votes languageHypothesesWithMaximum:most];
}
- (NSRange)tokenRangeAtIndex:(NSUInteger)i unit:(NLTokenUnit)unit {
  if (unit != NLTokenUnitWord) {
    NLTokenizer *t = [[NLTokenizer alloc] initWithUnit:unit];
    t.string = _string;
    return [t tokenRangeAtIndex:i];
  }
  for (ApxTag *t in [self _apxTags:NO]) if (NSLocationInRange(i, t->_range)) return t->_range;
  return NSMakeRange(NSNotFound, 0);
}
- (NSRange)tokenRangeForRange:(NSRange)range unit:(NLTokenUnit)unit {
  range = clamp(range, _string.length);
  if (!range.length) return range;
  return NSUnionRange([self tokenRangeAtIndex:range.location unit:unit], [self tokenRangeAtIndex:NSMaxRange(range) - 1 unit:unit]);
}
@end

// ---- The app's own files ----
static NSError *refused(NSString *why) { return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{NSDebugDescriptionErrorKey : why}]; }
// A property list with "kind", "language" and "entries". Files that Apple's tools have written are of a format that is not public.
static NSDictionary *listIn(NSData *data, NSString *kind, NSError **error) {
  NSDictionary *d = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  if ([d isKindOfClass:NSDictionary.class] && [d[@"kind"] isEqual:kind] && [d[@"entries"] isKindOfClass:NSDictionary.class] &&
      (!d[@"language"] || [d[@"language"] isKindOfClass:NSString.class])) return d;
  if (error) *error = refused([NSString stringWithFormat:@"not a file of this simulator's %@", kind]);
  return nil;
}
static NSData *listOf(NSDictionary *entries, NSString *kind, NSString *language, NSError **error) {
  return [NSPropertyListSerialization dataWithPropertyList:@{@"kind" : kind, @"language" : language ?: @"", @"entries" : entries} format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
}
@implementation NLGazetteer {
  NSDictionary<NSString *, NSString *> *_labels;
}
+ (instancetype)gazetteerWithContentsOfURL:(NSURL *)url error:(NSError **)error { return [[self alloc] initWithContentsOfURL:url error:error]; }
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
  NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
  return data ? [self initWithData:data error:error] : nil;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
  NSDictionary *d = listIn(data, @"gazetteer", error);
  return d ? [self initWithDictionary:d[@"entries"] language:[d[@"language"] length] ? d[@"language"] : nil error:error] : nil;
}
- (instancetype)initWithDictionary:(NSDictionary<NSString *, NSArray<NSString *> *> *)dictionary language:(NLLanguage)language error:(NSError **)error {
  NSMutableDictionary *labels = [NSMutableDictionary dictionary];
  for (NSString *label in dictionary) {
    if (![dictionary[label] isKindOfClass:NSArray.class]) { if (error) *error = refused(@"a label needs an array"); return nil; }
    for (NSString *name in dictionary[label]) if ([name isKindOfClass:NSString.class]) labels[name.lowercaseString] = label;  // UNDOCUMENTED: that capitals do not matter
  }
  if (!(self = [super init])) return nil;
  _labels = labels;
  _language = [language copy];
  _data = listOf(dictionary, @"gazetteer", language, error);
  return _data ? self : nil;
}
+ (BOOL)writeGazetteerForDictionary:(NSDictionary *)dictionary language:(NLLanguage)language toURL:(NSURL *)url error:(NSError **)error {
  NLGazetteer *g = [[self alloc] initWithDictionary:dictionary language:language error:error];
  return g && [g.data writeToURL:url options:NSDataWritingAtomic error:error];
}
- (NSString *)labelForString:(NSString *)s { return _labels[s.lowercaseString]; }
@end

@implementation NLEmbedding {
  NSDictionary<NSString *, NSArray<NSNumber *> *> *_vectors;
}
+ (NLEmbedding *)_apxNone {
  apx_gap("NLEmbedding: the vectors of the system");
  return nil;
}
+ (NLEmbedding *)wordEmbeddingForLanguage:(NLLanguage)l { return [self _apxNone]; }
+ (NLEmbedding *)wordEmbeddingForLanguage:(NLLanguage)l revision:(NSUInteger)r { return [self _apxNone]; }
+ (NLEmbedding *)sentenceEmbeddingForLanguage:(NLLanguage)l { return [self _apxNone]; }
+ (NLEmbedding *)sentenceEmbeddingForLanguage:(NLLanguage)l revision:(NSUInteger)r { return [self _apxNone]; }
+ (NSUInteger)currentRevisionForLanguage:(NLLanguage)l { return 1; }
+ (NSIndexSet *)supportedRevisionsForLanguage:(NLLanguage)l { return [NSIndexSet indexSet]; }
+ (NSUInteger)currentSentenceEmbeddingRevisionForLanguage:(NLLanguage)l { return 1; }
+ (NSIndexSet *)supportedSentenceEmbeddingRevisionsForLanguage:(NLLanguage)l { return [NSIndexSet indexSet]; }
static NSUInteger widthOf(NSDictionary *entries) {  // 0: they do not fit each other
  NSUInteger n = 0;
  for (NSString *word in entries) {
    NSArray *v = entries[word];
    if (![v isKindOfClass:NSArray.class] || !v.count || (n && v.count != n)) return 0;
    for (id x in v) if (![x isKindOfClass:NSNumber.class]) return 0;
    n = v.count;
  }
  return n;
}
+ (instancetype)embeddingWithContentsOfURL:(NSURL *)url error:(NSError **)error {
  NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
  NSDictionary *d = data ? listIn(data, @"embedding", error) : nil;
  if (!d) return nil;
  NLEmbedding *e = [self new];
  if (!(e->_dimension = widthOf(d[@"entries"]))) { if (error) *error = refused(@"vectors of different lengths"); return nil; }
  e->_vectors = d[@"entries"];
  e->_language = [d[@"language"] length] ? d[@"language"] : nil;
  e->_revision = 1;
  return e;
}
+ (BOOL)writeEmbeddingForDictionary:(NSDictionary *)dictionary language:(NLLanguage)language revision:(NSUInteger)revision toURL:(NSURL *)url error:(NSError **)error {
  if (!widthOf(dictionary)) { if (error) *error = refused(@"vectors of different lengths"); return NO; }
  NSMutableDictionary *low = [NSMutableDictionary dictionary];
  for (NSString *w in dictionary) low[w.lowercaseString] = dictionary[w];
  NSData *data = listOf(low, @"embedding", language, error);
  return data && [data writeToURL:url options:NSDataWritingAtomic error:error];
}
- (NSUInteger)vocabularySize { return _vectors.count; }
- (BOOL)containsString:(NSString *)s { return _vectors[s.lowercaseString] != nil; }
- (NSArray<NSNumber *> *)vectorForString:(NSString *)s { return _vectors[s.lowercaseString]; }
- (BOOL)getVector:(float *)to forString:(NSString *)s {
  NSArray<NSNumber *> *v = [self vectorForString:s];
  for (NSUInteger i = 0; i < v.count; i++) to[i] = v[i].floatValue;
  return v != nil;
}
static double distance(NSArray<NSNumber *> *a, NSArray<NSNumber *> *b) {  // of the cosine: 0 for the same direction, 2 for the opposite one
  double ab = 0, aa = 0, bb = 0;
  for (NSUInteger i = 0; i < MIN(a.count, b.count); i++) {
    double x = a[i].doubleValue, y = b[i].doubleValue;
    ab += x * y, aa += x * x, bb += y * y;
  }
  return aa > 0 && bb > 0 ? 1 - ab / sqrt(aa * bb) : 2;
}
- (NLDistance)distanceBetweenString:(NSString *)a andString:(NSString *)b distanceType:(NLDistanceType)type {
  NSArray *x = [self vectorForString:a], *y = [self vectorForString:b];
  return x && y ? distance(x, y) : 2;  // as documented: the largest where one is not known
}
- (void)_apxNear:(NSArray<NSNumber *> *)v but:(NSString *)own most:(NSUInteger)most within:(double)within block:(void(NS_NOESCAPE ^)(NSString *, NLDistance, BOOL *))block {
  if (!v) return;
  NSMutableDictionary<NSString *, NSNumber *> *far = [NSMutableDictionary dictionary];
  for (NSString *w in _vectors) if (![w isEqual:own]) far[w] = @(distance(v, _vectors[w]));
  BOOL stop = NO;
  for (NSString *w in [far keysSortedByValueUsingSelector:@selector(compare:)]) {
    if (!most-- || far[w].doubleValue > within || stop) return;
    block(w, far[w].doubleValue, &stop);
  }
}
- (void)enumerateNeighborsForString:(NSString *)s maximumCount:(NSUInteger)n distanceType:(NLDistanceType)t usingBlock:(void(NS_NOESCAPE ^)(NSString *, NLDistance, BOOL *))b { [self _apxNear:[self vectorForString:s] but:s.lowercaseString most:n within:2 block:b]; }
- (void)enumerateNeighborsForString:(NSString *)s maximumCount:(NSUInteger)n maximumDistance:(NLDistance)d distanceType:(NLDistanceType)t usingBlock:(void(NS_NOESCAPE ^)(NSString *, NLDistance, BOOL *))b { [self _apxNear:[self vectorForString:s] but:s.lowercaseString most:n within:d block:b]; }
- (void)enumerateNeighborsForVector:(NSArray<NSNumber *> *)v maximumCount:(NSUInteger)n distanceType:(NLDistanceType)t usingBlock:(void(NS_NOESCAPE ^)(NSString *, NLDistance, BOOL *))b { [self _apxNear:v but:nil most:n within:2 block:b]; }
- (void)enumerateNeighborsForVector:(NSArray<NSNumber *> *)v maximumCount:(NSUInteger)n maximumDistance:(NLDistance)d distanceType:(NLDistanceType)t usingBlock:(void(NS_NOESCAPE ^)(NSString *, NLDistance, BOOL *))b { [self _apxNear:v but:nil most:n within:d block:b]; }
- (NSArray<NSString *> *)_apxNear:(NSArray<NSNumber *> *)v but:(NSString *)own most:(NSUInteger)n within:(double)d {
  NSMutableArray *all = [NSMutableArray array];
  [self _apxNear:v but:own most:n within:d block:^(NSString *w, NLDistance far, BOOL *stop) { [all addObject:w]; }];
  return all;
}
- (NSArray<NSString *> *)neighborsForString:(NSString *)s maximumCount:(NSUInteger)n distanceType:(NLDistanceType)t { return [self _apxNear:[self vectorForString:s] but:s.lowercaseString most:n within:2]; }
- (NSArray<NSString *> *)neighborsForString:(NSString *)s maximumCount:(NSUInteger)n maximumDistance:(NLDistance)d distanceType:(NLDistanceType)t { return [self _apxNear:[self vectorForString:s] but:s.lowercaseString most:n within:d]; }
- (NSArray<NSString *> *)neighborsForVector:(NSArray<NSNumber *> *)v maximumCount:(NSUInteger)n distanceType:(NLDistanceType)t { return [self _apxNear:v but:nil most:n within:2]; }
- (NSArray<NSString *> *)neighborsForVector:(NSArray<NSNumber *> *)v maximumCount:(NSUInteger)n maximumDistance:(NLDistance)d distanceType:(NLDistanceType)t { return [self _apxNear:v but:nil most:n within:d]; }
@end

// ---- What needs a model ----
@implementation NLContextualEmbedding
+ (instancetype)contextualEmbeddingWithModelIdentifier:(NSString *)i { return [self _apxNone]; }
+ (NLContextualEmbedding *)contextualEmbeddingWithLanguage:(NLLanguage)l { return [self _apxNone]; }
+ (NLContextualEmbedding *)contextualEmbeddingWithScript:(NLScript)s { return [self _apxNone]; }
+ (NSArray<NLContextualEmbedding *> *)contextualEmbeddingsForValues:(NSDictionary *)v { return @[]; }
+ (instancetype)_apxNone {
  apx_gap("NLContextualEmbedding: a model of the system");
  return nil;
}
- (NSUInteger)dimension { return 0; }
- (NSUInteger)maximumSequenceLength { return 0; }
- (NSUInteger)revision { return 0; }
- (BOOL)hasAvailableAssets { return NO; }
- (NSArray<NLLanguage> *)languages { return @[]; }
- (NSArray<NLScript> *)scripts { return @[]; }
- (NSString *)modelIdentifier { return @""; }
- (void)requestEmbeddingAssetsWithCompletionHandler:(void (^)(NLContextualEmbeddingAssetsResult, NSError *_Nullable))handler {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(NLContextualEmbeddingAssetsResultNotAvailable, nil); });
}
- (BOOL)loadWithError:(NSError **)error { if (error) *error = refused(@"no model"); return NO; }
- (void)unload {}
- (NLContextualEmbeddingResult *)embeddingResultForString:(NSString *)s language:(NLLanguage)l error:(NSError **)error { if (error) *error = refused(@"no model"); return nil; }
@end
@implementation NLContextualEmbeddingResult
- (NSArray<NSNumber *> *)tokenVectorAtIndex:(NSUInteger)i tokenRange:(NSRangePointer)r { return nil; }
- (void)enumerateTokenVectorsInRange:(NSRange)range usingBlock:(void(NS_NOESCAPE ^)(NSArray<NSNumber *> *, NSRange, BOOL *))block {}
@end
@implementation NLModel
+ (instancetype)modelWithContentsOfURL:(NSURL *)url error:(NSError **)error {
  apx_gap("NLModel: models of CoreML");
  if (error) *error = refused(@"models of CoreML do not run here");
  return nil;
}
- (NSString *)predictedLabelForString:(NSString *)s { return nil; }
- (NSArray<NSString *> *)predictedLabelsForTokens:(NSArray<NSString *> *)t { return @[]; }
- (NSDictionary *)predictedLabelHypothesesForString:(NSString *)s maximumCount:(NSUInteger)n { return @{}; }
- (NSArray *)predictedLabelHypothesesForTokens:(NSArray<NSString *> *)t maximumCount:(NSUInteger)n { return @[]; }
@end
@implementation NLModelConfiguration
+ (NSIndexSet *)supportedRevisionsForType:(NLModelType)type { return [NSIndexSet indexSetWithIndex:1]; }
+ (NSUInteger)currentRevisionForType:(NLModelType)type { return 1; }
@end
