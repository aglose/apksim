// The rules behind NSLinguisticTagger and NaturalLanguage's NLTagger.
#ifndef APX_TAGGER_PRIVATE_H
#define APX_TAGGER_PRIVATE_H
#import "../Foundation_Private.h"
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(int, ApxTagKind) { ApxTagWord, ApxTagPunctuation, ApxTagWhitespace, ApxTagOther };
@interface ApxTag : NSObject {
 @public
  NSRange _range;
  ApxTagKind _kind;
  NSString *_lexical;           // the class of the word, or what sort of mark or space it is
  NSString *_Nullable _name;    // of a person, a place or an organization
}
@end
// What a text is made of, in order and without gaps. `language` nil: guessed. Classes of words are known for English alone.
FOUNDATION_EXPORT NSArray<ApxTag *> *APXTagsOf(NSString *text, NSString *_Nullable language, BOOL joinNames);
FOUNDATION_EXPORT NSDictionary<NSString *, NSNumber *> *APXLanguageVotes(NSString *text);
FOUNDATION_EXPORT NSString *_Nullable APXLanguageOf(NSString *text);
FOUNDATION_EXPORT NSString *APXScriptOf(NSString *text);  // "Latn", "Zyyy" when nothing tells
NS_ASSUME_NONNULL_END
#endif
