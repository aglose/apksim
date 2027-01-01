// NSOrthography and NSLinguisticTagger, on the rules of Tagger.m.
#import "Tagger_Private.h"

@implementation NSOrthography
- (instancetype)initWithDominantScript:(NSString *)script languageMap:(NSDictionary *)map {
  if ((self = [super init])) _dominantScript = [script copy], _languageMap = [map copy];
  return self;
}
+ (instancetype)orthographyWithDominantScript:(NSString *)script languageMap:(NSDictionary *)map { return [[self alloc] initWithDominantScript:script languageMap:map]; }
+ (instancetype)defaultOrthographyForLanguage:(NSString *)language {
  NSString *base = [language componentsSeparatedByString:@"-"].firstObject;
  NSDictionary *scripts = @{@"ru" : @"Cyrl", @"uk" : @"Cyrl", @"bg" : @"Cyrl", @"kk" : @"Cyrl", @"sr" : @"Cyrl", @"el" : @"Grek", @"he" : @"Hebr", @"ar" : @"Arab", @"fa" : @"Arab",
                            @"ur" : @"Arab", @"hi" : @"Deva", @"mr" : @"Deva", @"th" : @"Thai", @"ko" : @"Kore", @"ja" : @"Jpan", @"zh" : [language containsString:@"Hant"] ? @"Hant" : @"Hans",
                            @"hy" : @"Armn", @"ka" : @"Geor", @"bn" : @"Beng", @"ta" : @"Taml", @"te" : @"Telu", @"gu" : @"Gujr", @"pa" : @"Guru", @"km" : @"Khmr", @"am" : @"Ethi"};
  NSString *script = scripts[base] ?: @"Latn";
  return [self orthographyWithDominantScript:script languageMap:@{script : @[language]}];
}
- (NSArray *)languagesForScript:(NSString *)script { return _languageMap[script]; }
- (NSString *)dominantLanguageForScript:(NSString *)script { return _languageMap[script].firstObject; }
- (NSString *)dominantLanguage { return [self dominantLanguageForScript:_dominantScript] ?: @"und"; }
- (NSArray *)allScripts {
  NSMutableArray *all = [[_languageMap.allKeys sortedArrayUsingSelector:@selector(compare:)] mutableCopy];
  [all removeObject:_dominantScript];
  [all insertObject:_dominantScript atIndex:0];
  return all;
}
- (NSArray *)allLanguages {
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSet];
  for (NSString *s in self.allScripts) [all addObjectsFromArray:_languageMap[s] ?: @[]];
  return all.array;
}
- (BOOL)isEqual:(NSOrthography *)o { return [o isKindOfClass:[NSOrthography class]] && [_dominantScript isEqual:o->_dominantScript] && [_languageMap isEqual:o->_languageMap]; }
- (NSUInteger)hash { return _dominantScript.hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_dominantScript forKey:@"dominantScript"];
  [c encodeObject:_languageMap forKey:@"languageMap"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSString *script = [c decodeObjectOfClass:[NSString class] forKey:@"dominantScript"];
  NSDictionary *map = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], nil] forKey:@"languageMap"];
  return script && map ? [self initWithDominantScript:script languageMap:map] : nil;
}
@end

// UNDOCUMENTED: the values of the names; they are the names' ends.
#define SCHEME(name) NSLinguisticTagScheme const NSLinguisticTagScheme##name = @#name;
SCHEME(TokenType) SCHEME(LexicalClass) SCHEME(NameType) SCHEME(NameTypeOrLexicalClass) SCHEME(Lemma) SCHEME(Language) SCHEME(Script)
#define TAG(name) NSLinguisticTag const NSLinguisticTag##name = @#name;
TAG(Word) TAG(Punctuation) TAG(Whitespace) TAG(Other) TAG(Noun) TAG(Verb) TAG(Adjective) TAG(Adverb) TAG(Pronoun) TAG(Determiner) TAG(Particle) TAG(Preposition) TAG(Number)
TAG(Conjunction) TAG(Interjection) TAG(Classifier) TAG(Idiom) TAG(OtherWord) TAG(SentenceTerminator) TAG(OpenQuote) TAG(CloseQuote) TAG(OpenParenthesis) TAG(CloseParenthesis)
TAG(WordJoiner) TAG(Dash) TAG(ParagraphBreak) TAG(PersonalName) TAG(PlaceName) TAG(OrganizationName)
NSLinguisticTag const NSLinguisticTagOtherPunctuation = @"Punctuation", NSLinguisticTagOtherWhitespace = @"Whitespace";

@implementation NSLinguisticTagger {
  NSString *_string;
  NSArray<ApxTag *> *_tags[2];  // without and with joined names; made when asked for
  NSOrthography *_orthography;
  NSString *_seen;              // what they were made of, as a mutable string may change
}
- (instancetype)initWithTagSchemes:(NSArray *)schemes options:(NSUInteger)options {
  if ((self = [super init])) _tagSchemes = [schemes copy];
  return self;
}
- (NSString *)string { return _string; }
- (void)setString:(NSString *)s { _string = s, _seen = nil; }
- (void)stringEditedInRange:(NSRange)r changeInLength:(NSInteger)d { _seen = nil; }
- (void)setOrthography:(NSOrthography *)o range:(NSRange)r { _orthography = o, _seen = nil; }  // of the whole string, whatever the range
- (NSString *)dominantLanguage { return _orthography.dominantLanguage ?: _string ? APXLanguageOf(_string) ?: @"und" : nil; }
- (NSOrthography *)orthographyAtIndex:(NSUInteger)i effectiveRange:(NSRangePointer)r {
  if (r) *r = NSMakeRange(0, _string.length);
  return _orthography ?: [NSOrthography orthographyWithDominantScript:APXScriptOf(_string ?: @"") languageMap:@{APXScriptOf(_string ?: @"") : @[self.dominantLanguage ?: @"und"]}];
}
- (NSArray<ApxTag *> *)_apxTags:(BOOL)joined {
  if (![_seen isEqual:_string]) _seen = [_string copy], _tags[0] = _tags[1] = nil;
  if (!_tags[joined]) _tags[joined] = APXTagsOf(_seen ?: @"", _orthography.dominantLanguage, joined);
  return _tags[joined];
}
- (NSRange)tokenRangeAtIndex:(NSUInteger)i unit:(NSLinguisticTaggerUnit)unit {
  NSUInteger length = _string.length;
  if (i >= length) return NSMakeRange(NSNotFound, 0);
  if (unit == NSLinguisticTaggerUnitDocument) return NSMakeRange(0, length);
  if (unit == NSLinguisticTaggerUnitParagraph) return [_string paragraphRangeForRange:NSMakeRange(i, 0)];
  if (unit == NSLinguisticTaggerUnitWord) {
    for (ApxTag *t in [self _apxTags:NO]) if (NSLocationInRange(i, t->_range)) return t->_range;
    return NSMakeRange(i, 1);
  }
  __block NSRange found = NSMakeRange(NSNotFound, 0);
  [_string enumerateSubstringsInRange:NSMakeRange(0, length) options:NSStringEnumerationBySentences | NSStringEnumerationSubstringNotRequired
                           usingBlock:^(NSString *s, NSRange r, NSRange whole, BOOL *stop) { if (NSLocationInRange(i, whole)) found = whole, *stop = YES; }];
  return found.length ? found : NSMakeRange(i, 1);
}
- (NSRange)sentenceRangeForRange:(NSRange)r {
  NSRange a = [self tokenRangeAtIndex:r.location unit:NSLinguisticTaggerUnitSentence];
  return r.length ? NSUnionRange(a, [self tokenRangeAtIndex:NSMaxRange(r) - 1 unit:NSLinguisticTaggerUnitSentence]) : a;
}
static NSString *const kinds[] = {@"Word", @"Punctuation", @"Whitespace", @"Other"};
- (NSString *)_apxTag:(NSString *)scheme of:(ApxTag *)t range:(NSRange)r {
  if ([scheme isEqual:NSLinguisticTagSchemeLanguage]) return self.dominantLanguage;
  if ([scheme isEqual:NSLinguisticTagSchemeScript]) return APXScriptOf([_string substringWithRange:r]);
  if (!t) return [scheme isEqual:NSLinguisticTagSchemeTokenType] ? NSLinguisticTagOther : nil;
  if ([scheme isEqual:NSLinguisticTagSchemeTokenType]) return kinds[t->_kind];
  if ([scheme isEqual:NSLinguisticTagSchemeLexicalClass]) return t->_lexical;
  if ([scheme isEqual:NSLinguisticTagSchemeNameTypeOrLexicalClass]) return t->_name ?: t->_lexical;
  if ([scheme isEqual:NSLinguisticTagSchemeNameType]) return t->_name ?: t->_kind == ApxTagWord ? NSLinguisticTagOtherWord : t->_lexical;
  if ([scheme isEqual:NSLinguisticTagSchemeLemma] && t->_kind == ApxTagWord) apx_gap("NSLinguisticTagger: the stems of words");
  return nil;
}
- (void)enumerateTagsInRange:(NSRange)range unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
                  usingBlock:(void(NS_NOESCAPE ^)(NSLinguisticTag, NSRange, BOOL *))block {
  if (![_tagSchemes containsObject:scheme]) return;
  range = NSIntersectionRange(range, NSMakeRange(0, _string.length));
  BOOL stop = NO;
  if (unit != NSLinguisticTaggerUnitWord) {
    for (NSUInteger at = range.location; at < NSMaxRange(range) && !stop;) {
      NSRange r = [self tokenRangeAtIndex:at unit:unit];
      block([self _apxTag:scheme of:nil range:r], r, &stop);
      at = MAX(at + 1, NSMaxRange(r));
    }
    return;
  }
  for (ApxTag *t in [self _apxTags:(options & NSLinguisticTaggerJoinNames) != 0]) {
    if (NSMaxRange(t->_range) <= range.location || options & (1u << t->_kind)) continue;
    if (t->_range.location >= NSMaxRange(range)) break;
    block([self _apxTag:scheme of:t range:t->_range], t->_range, &stop);
    if (stop) break;
  }
}
- (NSLinguisticTag)tagAtIndex:(NSUInteger)i unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme tokenRange:(NSRangePointer)r {
  __block NSString *found = nil;
  __block NSRange at = NSMakeRange(NSNotFound, 0);
  if (i < _string.length) [self enumerateTagsInRange:NSMakeRange(i, 1) unit:unit scheme:scheme options:0 usingBlock:^(NSString *tag, NSRange token, BOOL *stop) { found = tag, at = token, *stop = YES; }];
  if (r) *r = at;
  return found;
}
- (NSArray *)tagsInRange:(NSRange)range unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
             tokenRanges:(NSArray<NSValue *> **)ranges {
  NSMutableArray *tags = [NSMutableArray array], *at = [NSMutableArray array];
  [self enumerateTagsInRange:range unit:unit scheme:scheme options:options usingBlock:^(NSString *tag, NSRange r, BOOL *stop) {
    [tags addObject:tag ?: @""];  // as documented: an empty string where there is none
    [at addObject:[NSValue valueWithRange:r]];
  }];
  if (ranges) *ranges = at;
  return tags;
}
- (void)enumerateTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
                  usingBlock:(void(NS_NOESCAPE ^)(NSLinguisticTag, NSRange, NSRange, BOOL *))block {
  [self enumerateTagsInRange:range unit:NSLinguisticTaggerUnitWord scheme:scheme options:options usingBlock:^(NSString *tag, NSRange r, BOOL *stop) {
    block(tag, r, [self sentenceRangeForRange:r], stop);
  }];
}
- (NSLinguisticTag)tagAtIndex:(NSUInteger)i scheme:(NSLinguisticTagScheme)scheme tokenRange:(NSRangePointer)r sentenceRange:(NSRangePointer)sentence {
  if (sentence) *sentence = [self tokenRangeAtIndex:i unit:NSLinguisticTaggerUnitSentence];
  return [self tagAtIndex:i unit:NSLinguisticTaggerUnitWord scheme:scheme tokenRange:r];
}
- (NSArray *)tagsInRange:(NSRange)range scheme:(NSString *)scheme options:(NSLinguisticTaggerOptions)options tokenRanges:(NSArray<NSValue *> **)ranges {
  return [self tagsInRange:range unit:NSLinguisticTaggerUnitWord scheme:scheme options:options tokenRanges:ranges];
}
- (NSArray *)possibleTagsAtIndex:(NSUInteger)i scheme:(NSString *)scheme tokenRange:(NSRangePointer)r sentenceRange:(NSRangePointer)sentence scores:(NSArray<NSValue *> **)scores {
  NSString *tag = [self tagAtIndex:i scheme:scheme tokenRange:r sentenceRange:sentence];  // the rules know one
  if (scores) *scores = tag ? @[ @1.0 ] : nil;
  return tag ? @[tag] : nil;
}
+ (NSArray *)availableTagSchemesForUnit:(NSLinguisticTaggerUnit)unit language:(NSString *)language {
  if (unit != NSLinguisticTaggerUnitWord) return @[NSLinguisticTagSchemeLanguage, NSLinguisticTagSchemeScript];
  NSArray *all = @[NSLinguisticTagSchemeTokenType, NSLinguisticTagSchemeLanguage, NSLinguisticTagSchemeScript];
  return [language hasPrefix:@"en"] ? [all arrayByAddingObjectsFromArray:@[NSLinguisticTagSchemeNameType, NSLinguisticTagSchemeLexicalClass, NSLinguisticTagSchemeNameTypeOrLexicalClass]] : all;
}
+ (NSArray *)availableTagSchemesForLanguage:(NSString *)language { return [self availableTagSchemesForUnit:NSLinguisticTaggerUnitWord language:language]; }
+ (NSString *)dominantLanguageForString:(NSString *)s { return APXLanguageOf(s); }
+ (instancetype)_apxFor:(NSString *)s scheme:(NSString *)scheme orthography:(NSOrthography *)o {
  NSLinguisticTagger *t = [[self alloc] initWithTagSchemes:@[scheme] options:0];
  t.string = s;
  [t setOrthography:o range:NSMakeRange(0, s.length)];
  return t;
}
+ (NSLinguisticTag)tagForString:(NSString *)s atIndex:(NSUInteger)i unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme orthography:(NSOrthography *)o
                     tokenRange:(NSRangePointer)r {
  return [[self _apxFor:s scheme:scheme orthography:o] tagAtIndex:i unit:unit scheme:scheme tokenRange:r];
}
+ (NSArray *)tagsForString:(NSString *)s range:(NSRange)range unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
               orthography:(NSOrthography *)o tokenRanges:(NSArray<NSValue *> **)ranges {
  return [[self _apxFor:s scheme:scheme orthography:o] tagsInRange:range unit:unit scheme:scheme options:options tokenRanges:ranges];
}
+ (void)enumerateTagsForString:(NSString *)s range:(NSRange)range unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
                   orthography:(NSOrthography *)o usingBlock:(void(NS_NOESCAPE ^)(NSLinguisticTag, NSRange, BOOL *))block {
  [[self _apxFor:s scheme:scheme orthography:o] enumerateTagsInRange:range unit:unit scheme:scheme options:options usingBlock:block];
}
@end
@implementation NSString (NSLinguisticAnalysis)
- (NSArray *)linguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options orthography:(NSOrthography *)o
                       tokenRanges:(NSArray<NSValue *> **)ranges {
  return [NSLinguisticTagger tagsForString:self range:range unit:NSLinguisticTaggerUnitWord scheme:scheme options:options orthography:o tokenRanges:ranges];
}
- (void)enumerateLinguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options orthography:(NSOrthography *)o
                            usingBlock:(void(NS_NOESCAPE ^)(NSLinguisticTag, NSRange, NSRange, BOOL *))block {
  [[NSLinguisticTagger _apxFor:self scheme:scheme orthography:o] enumerateTagsInRange:range scheme:scheme options:options usingBlock:block];
}
@end
