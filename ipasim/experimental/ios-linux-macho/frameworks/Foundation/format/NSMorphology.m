// What a grammar is described with. Only English is inflected, by the Swift part of Foundation; here the rules are carried about.
#import "../Foundation_Private.h"

@implementation NSMorphology
#define EACH(X) X(grammaticalGender) X(partOfSpeech) X(number) X(grammaticalCase) X(determination) X(grammaticalPerson) X(pronounType) X(definiteness)
+ (NSMorphology *)userMorphology { return [NSMorphology new]; }  // the settings of this device have none
- (BOOL)isUnspecified {
#define X(name) if (_##name) return NO;
  EACH(X)
#undef X
  return YES;
}
- (id)copyWithZone:(NSZone *)zone {
  NSMorphology *m = [NSMorphology new];
#define X(name) m->_##name = _##name;
  EACH(X)
#undef X
  return m;
}
- (BOOL)isEqual:(NSMorphology *)o {
  if (![o isKindOfClass:[NSMorphology class]]) return NO;
#define X(name) if (_##name != o->_##name) return NO;
  EACH(X)
#undef X
  return YES;
}
- (NSUInteger)hash {
  NSUInteger h = 0;
#define X(name) h = h * 17 + (NSUInteger)_##name;
  EACH(X)
#undef X
  return h;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
#define X(name) if (_##name) [c encodeInteger:_##name forKey:@#name];
  EACH(X)
#undef X
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
#define X(name) _##name = [c decodeIntegerForKey:@#name];
  EACH(X)
#undef X
  return self;
}
@end

@implementation NSMorphologyPronoun
- (instancetype)initWithPronoun:(NSString *)pronoun morphology:(NSMorphology *)m dependentMorphology:(NSMorphology *)d {
  if ((self = [super init])) _pronoun = [pronoun copy], _morphology = [m copy], _dependentMorphology = [d copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(NSMorphologyPronoun *)o {
  return [o isKindOfClass:[NSMorphologyPronoun class]] && [_pronoun isEqual:o->_pronoun] && [_morphology isEqual:o->_morphology] &&
         (_dependentMorphology == o->_dependentMorphology || [_dependentMorphology isEqual:o->_dependentMorphology]);
}
- (NSUInteger)hash { return _pronoun.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_pronoun forKey:@"pronoun"];
  [c encodeObject:_morphology forKey:@"morphology"];
  [c encodeObject:_dependentMorphology forKey:@"dependentMorphology"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSString *pronoun = [c decodeObjectOfClass:[NSString class] forKey:@"pronoun"];
  NSMorphology *m = [c decodeObjectOfClass:[NSMorphology class] forKey:@"morphology"];
  return pronoun && m ? [self initWithPronoun:pronoun morphology:m dependentMorphology:[c decodeObjectOfClass:[NSMorphology class] forKey:@"dependentMorphology"]] : nil;
}
@end

@implementation NSInflectionRule
+ (NSInflectionRule *)automaticRule {
  static NSInflectionRule *rule;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ rule = [[NSInflectionRule alloc] _apxInitRule]; });
  return rule;
}
- (instancetype)_apxInitRule __attribute__((objc_method_family(init))) { return [super init]; }
+ (BOOL)canInflectLanguage:(NSString *)language { return [language isEqualToString:@"en"] || [language hasPrefix:@"en-"]; }
+ (BOOL)canInflectPreferredLocalization { return [self canInflectLanguage:NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return [o class] == [self class]; }
- (NSUInteger)hash { return 1; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (instancetype)initWithCoder:(NSCoder *)c { return [self _apxInitRule]; }
@end
@implementation NSInflectionRuleExplicit
- (instancetype)initWithMorphology:(NSMorphology *)m {
  if ((self = [super _apxInitRule])) _morphology = [m copy];
  return self;
}
- (BOOL)isEqual:(NSInflectionRuleExplicit *)o { return [o isKindOfClass:[NSInflectionRuleExplicit class]] && [_morphology isEqual:o->_morphology]; }
- (NSUInteger)hash { return _morphology.hash; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_morphology forKey:@"morphology"]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithMorphology:[c decodeObjectOfClass:[NSMorphology class] forKey:@"morphology"] ?: [NSMorphology new]]; }
@end

@implementation NSTermOfAddress {
  NSString *_kind;
}
static NSTermOfAddress *term(NSString *kind, NSString *language, NSArray *pronouns) {
  NSTermOfAddress *t = [NSTermOfAddress alloc];
  t->_kind = kind;
  t->_languageIdentifier = [language copy];
  t->_pronouns = [pronouns copy];
  return t;
}
+ (instancetype)neutral { return term(@"neutral", nil, nil); }
+ (instancetype)feminine { return term(@"feminine", nil, nil); }
+ (instancetype)masculine { return term(@"masculine", nil, nil); }
+ (instancetype)currentUser { return term(@"currentUser", nil, nil); }
+ (instancetype)localizedForLanguageIdentifier:(NSString *)language withPronouns:(NSArray *)pronouns { return term(@"localized", language, pronouns); }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(NSTermOfAddress *)o {
  return [o isKindOfClass:[NSTermOfAddress class]] && [_kind isEqual:o->_kind] && (_languageIdentifier == o->_languageIdentifier || [_languageIdentifier isEqual:o->_languageIdentifier]) &&
         (_pronouns == o->_pronouns || [_pronouns isEqual:o->_pronouns]);
}
- (NSUInteger)hash { return _kind.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_kind forKey:@"kind"];
  [c encodeObject:_languageIdentifier forKey:@"language"];
  [c encodeObject:_pronouns forKey:@"pronouns"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return term([c decodeObjectOfClass:[NSString class] forKey:@"kind"] ?: @"neutral", [c decodeObjectOfClass:[NSString class] forKey:@"language"],
              [c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSMorphologyPronoun class], nil] forKey:@"pronouns"]);
}
@end

@implementation NSLocalizedNumberFormatRule
@end
