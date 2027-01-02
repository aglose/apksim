#ifndef APX_FOUNDATION_NSMORPHOLOGY_H
#define APX_FOUNDATION_NSMORPHOLOGY_H
#include <Foundation/NSArray.h>
#include <Foundation/NSString.h>
@class NSError;
NS_ASSUME_NONNULL_BEGIN
// The numbers follow the order in which the documentation names the values, with NotSet as 0.
typedef NS_ENUM(NSInteger, NSGrammaticalGender) {
  NSGrammaticalGenderNotSet = 0,
  NSGrammaticalGenderFeminine,
  NSGrammaticalGenderMasculine,
  NSGrammaticalGenderNeuter
};
typedef NS_ENUM(NSInteger, NSGrammaticalPartOfSpeech) {
  NSGrammaticalPartOfSpeechNotSet = 0,
  NSGrammaticalPartOfSpeechDeterminer,
  NSGrammaticalPartOfSpeechPronoun,
  NSGrammaticalPartOfSpeechLetter,
  NSGrammaticalPartOfSpeechAdverb,
  NSGrammaticalPartOfSpeechParticle,
  NSGrammaticalPartOfSpeechAdjective,
  NSGrammaticalPartOfSpeechAdposition,
  NSGrammaticalPartOfSpeechVerb,
  NSGrammaticalPartOfSpeechNoun,
  NSGrammaticalPartOfSpeechConjunction,
  NSGrammaticalPartOfSpeechNumeral,
  NSGrammaticalPartOfSpeechInterjection,
  NSGrammaticalPartOfSpeechPreposition,
  NSGrammaticalPartOfSpeechAbbreviation
};
typedef NS_ENUM(NSInteger, NSGrammaticalNumber) {
  NSGrammaticalNumberNotSet = 0,
  NSGrammaticalNumberSingular,
  NSGrammaticalNumberZero,
  NSGrammaticalNumberPlural,
  NSGrammaticalNumberPluralTwo,
  NSGrammaticalNumberPluralFew,
  NSGrammaticalNumberPluralMany
};
typedef NS_ENUM(NSInteger, NSGrammaticalCase) {
  NSGrammaticalCaseNotSet = 0,
  NSGrammaticalCaseNominative,
  NSGrammaticalCaseAccusative,
  NSGrammaticalCaseDative,
  NSGrammaticalCaseGenitive,
  NSGrammaticalCasePrepositional,
  NSGrammaticalCaseAblative,
  NSGrammaticalCaseAdessive,
  NSGrammaticalCaseAllative,
  NSGrammaticalCaseElative,
  NSGrammaticalCaseIllative,
  NSGrammaticalCaseEssive,
  NSGrammaticalCaseInessive,
  NSGrammaticalCaseLocative,
  NSGrammaticalCaseTranslative,
  NSGrammaticalCaseInstrumental
};
typedef NS_ENUM(NSInteger, NSGrammaticalPronounType) {
  NSGrammaticalPronounTypeNotSet = 0,
  NSGrammaticalPronounTypePersonal,
  NSGrammaticalPronounTypeReflexive,
  NSGrammaticalPronounTypePossessive
};
typedef NS_ENUM(NSInteger, NSGrammaticalPerson) {
  NSGrammaticalPersonNotSet = 0,
  NSGrammaticalPersonFirst,
  NSGrammaticalPersonSecond,
  NSGrammaticalPersonThird
};
typedef NS_ENUM(NSInteger, NSGrammaticalDetermination) {
  NSGrammaticalDeterminationNotSet = 0,
  NSGrammaticalDeterminationIndependent,
  NSGrammaticalDeterminationDependent
};
typedef NS_ENUM(NSInteger, NSGrammaticalDefiniteness) {
  NSGrammaticalDefinitenessNotSet = 0,
  NSGrammaticalDefinitenessIndefinite,
  NSGrammaticalDefinitenessDefinite
};
// What is known of a word's grammar.
@interface NSMorphology : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic) NSGrammaticalGender grammaticalGender;
@property(nonatomic) NSGrammaticalPartOfSpeech partOfSpeech;
@property(nonatomic) NSGrammaticalNumber number;
@property(nonatomic) NSGrammaticalCase grammaticalCase;
@property(nonatomic) NSGrammaticalDetermination determination;
@property(nonatomic) NSGrammaticalPerson grammaticalPerson;
@property(nonatomic) NSGrammaticalPronounType pronounType;
@property(nonatomic) NSGrammaticalDefiniteness definiteness;
@property(readonly, getter=isUnspecified) BOOL unspecified;
@property(class, readonly) NSMorphology *userMorphology;
@end
@interface NSMorphologyPronoun : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithPronoun:(NSString *)pronoun
                     morphology:(NSMorphology *)morphology
            dependentMorphology:(nullable NSMorphology *)dependentMorphology;
@property(readonly, copy) NSString *pronoun;
@property(readonly, copy) NSMorphology *morphology;
@property(readonly, copy, nullable) NSMorphology *dependentMorphology;
@end
NS_ASSUME_NONNULL_END
#endif
