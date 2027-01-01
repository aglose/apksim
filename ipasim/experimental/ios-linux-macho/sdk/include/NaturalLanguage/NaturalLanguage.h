#ifndef APX_NATURALLANGUAGE_H
#define APX_NATURALLANGUAGE_H
#include <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// The numbers of the enumerations follow the order in which the documentation names them.
typedef NS_OPTIONS(NSUInteger, NLTokenizerAttributes) {
  NLTokenizerAttributeEmoji = 1 << 0,
  NLTokenizerAttributeNumeric = 1 << 1,
  NLTokenizerAttributeSymbolic = 1 << 2
};
typedef NSString *NLLanguage NS_TYPED_ENUM;
FOUNDATION_EXPORT NLLanguage const NLLanguageAmharic;
FOUNDATION_EXPORT NLLanguage const NLLanguageArabic;
FOUNDATION_EXPORT NLLanguage const NLLanguageArmenian;
FOUNDATION_EXPORT NLLanguage const NLLanguageBengali;
FOUNDATION_EXPORT NLLanguage const NLLanguageBulgarian;
FOUNDATION_EXPORT NLLanguage const NLLanguageBurmese;
FOUNDATION_EXPORT NLLanguage const NLLanguageCatalan;
FOUNDATION_EXPORT NLLanguage const NLLanguageCherokee;
FOUNDATION_EXPORT NLLanguage const NLLanguageCroatian;
FOUNDATION_EXPORT NLLanguage const NLLanguageCzech;
FOUNDATION_EXPORT NLLanguage const NLLanguageDanish;
FOUNDATION_EXPORT NLLanguage const NLLanguageDutch;
FOUNDATION_EXPORT NLLanguage const NLLanguageEnglish;
FOUNDATION_EXPORT NLLanguage const NLLanguageFinnish;
FOUNDATION_EXPORT NLLanguage const NLLanguageFrench;
FOUNDATION_EXPORT NLLanguage const NLLanguageGeorgian;
FOUNDATION_EXPORT NLLanguage const NLLanguageGerman;
FOUNDATION_EXPORT NLLanguage const NLLanguageGreek;
FOUNDATION_EXPORT NLLanguage const NLLanguageGujarati;
FOUNDATION_EXPORT NLLanguage const NLLanguageHebrew;
FOUNDATION_EXPORT NLLanguage const NLLanguageHindi;
FOUNDATION_EXPORT NLLanguage const NLLanguageHungarian;
FOUNDATION_EXPORT NLLanguage const NLLanguageIcelandic;
FOUNDATION_EXPORT NLLanguage const NLLanguageIndonesian;
FOUNDATION_EXPORT NLLanguage const NLLanguageItalian;
FOUNDATION_EXPORT NLLanguage const NLLanguageJapanese;
FOUNDATION_EXPORT NLLanguage const NLLanguageKannada;
FOUNDATION_EXPORT NLLanguage const NLLanguageKazakh;
FOUNDATION_EXPORT NLLanguage const NLLanguageKhmer;
FOUNDATION_EXPORT NLLanguage const NLLanguageKorean;
FOUNDATION_EXPORT NLLanguage const NLLanguageLao;
FOUNDATION_EXPORT NLLanguage const NLLanguageMalay;
FOUNDATION_EXPORT NLLanguage const NLLanguageMalayalam;
FOUNDATION_EXPORT NLLanguage const NLLanguageMarathi;
FOUNDATION_EXPORT NLLanguage const NLLanguageMongolian;
FOUNDATION_EXPORT NLLanguage const NLLanguageNorwegian;
FOUNDATION_EXPORT NLLanguage const NLLanguageOriya;
FOUNDATION_EXPORT NLLanguage const NLLanguagePersian;
FOUNDATION_EXPORT NLLanguage const NLLanguagePolish;
FOUNDATION_EXPORT NLLanguage const NLLanguagePortuguese;
FOUNDATION_EXPORT NLLanguage const NLLanguagePunjabi;
FOUNDATION_EXPORT NLLanguage const NLLanguageRomanian;
FOUNDATION_EXPORT NLLanguage const NLLanguageRussian;
FOUNDATION_EXPORT NLLanguage const NLLanguageSimplifiedChinese;
FOUNDATION_EXPORT NLLanguage const NLLanguageSinhalese;
FOUNDATION_EXPORT NLLanguage const NLLanguageSlovak;
FOUNDATION_EXPORT NLLanguage const NLLanguageSpanish;
FOUNDATION_EXPORT NLLanguage const NLLanguageSwedish;
FOUNDATION_EXPORT NLLanguage const NLLanguageTamil;
FOUNDATION_EXPORT NLLanguage const NLLanguageTelugu;
FOUNDATION_EXPORT NLLanguage const NLLanguageThai;
FOUNDATION_EXPORT NLLanguage const NLLanguageTibetan;
FOUNDATION_EXPORT NLLanguage const NLLanguageTraditionalChinese;
FOUNDATION_EXPORT NLLanguage const NLLanguageTurkish;
FOUNDATION_EXPORT NLLanguage const NLLanguageUkrainian;
FOUNDATION_EXPORT NLLanguage const NLLanguageUrdu;
FOUNDATION_EXPORT NLLanguage const NLLanguageVietnamese;
FOUNDATION_EXPORT NLLanguage const NLLanguageUndetermined;
typedef NS_ENUM(NSInteger, NLTaggerAssetsResult) {
  NLTaggerAssetsResultAvailable,
  NLTaggerAssetsResultNotAvailable,
  NLTaggerAssetsResultError
};
typedef NSString *NLTagScheme NS_TYPED_ENUM;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeTokenType;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeLexicalClass;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeNameType;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeNameTypeOrLexicalClass;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeLemma;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeLanguage;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeScript;
FOUNDATION_EXPORT NLTagScheme const NLTagSchemeSentimentScore;
typedef NS_OPTIONS(NSUInteger, NLTaggerOptions) {
  NLTaggerOmitWords = 1 << 0,
  NLTaggerOmitPunctuation = 1 << 1,
  NLTaggerOmitWhitespace = 1 << 2,
  NLTaggerOmitOther = 1 << 3,
  NLTaggerJoinNames = 1 << 4,
  NLTaggerJoinContractions = 1 << 5
};
typedef NSString *NLTag NS_TYPED_ENUM;
FOUNDATION_EXPORT NLTag const NLTagWord;
FOUNDATION_EXPORT NLTag const NLTagPunctuation;
FOUNDATION_EXPORT NLTag const NLTagWhitespace;
FOUNDATION_EXPORT NLTag const NLTagOther;
FOUNDATION_EXPORT NLTag const NLTagNoun;
FOUNDATION_EXPORT NLTag const NLTagVerb;
FOUNDATION_EXPORT NLTag const NLTagAdjective;
FOUNDATION_EXPORT NLTag const NLTagAdverb;
FOUNDATION_EXPORT NLTag const NLTagPronoun;
FOUNDATION_EXPORT NLTag const NLTagDeterminer;
FOUNDATION_EXPORT NLTag const NLTagParticle;
FOUNDATION_EXPORT NLTag const NLTagPreposition;
FOUNDATION_EXPORT NLTag const NLTagNumber;
FOUNDATION_EXPORT NLTag const NLTagConjunction;
FOUNDATION_EXPORT NLTag const NLTagInterjection;
FOUNDATION_EXPORT NLTag const NLTagClassifier;
FOUNDATION_EXPORT NLTag const NLTagIdiom;
FOUNDATION_EXPORT NLTag const NLTagOtherWord;
FOUNDATION_EXPORT NLTag const NLTagSentenceTerminator;
FOUNDATION_EXPORT NLTag const NLTagOpenQuote;
FOUNDATION_EXPORT NLTag const NLTagCloseQuote;
FOUNDATION_EXPORT NLTag const NLTagOpenParenthesis;
FOUNDATION_EXPORT NLTag const NLTagCloseParenthesis;
FOUNDATION_EXPORT NLTag const NLTagWordJoiner;
FOUNDATION_EXPORT NLTag const NLTagDash;
FOUNDATION_EXPORT NLTag const NLTagOtherPunctuation;
FOUNDATION_EXPORT NLTag const NLTagParagraphBreak;
FOUNDATION_EXPORT NLTag const NLTagOtherWhitespace;
FOUNDATION_EXPORT NLTag const NLTagPersonalName;
FOUNDATION_EXPORT NLTag const NLTagOrganizationName;
FOUNDATION_EXPORT NLTag const NLTagPlaceName;
typedef NS_ENUM(NSInteger, NLTokenUnit) {
  NLTokenUnitWord,
  NLTokenUnitSentence,
  NLTokenUnitParagraph,
  NLTokenUnitDocument
};
typedef double NLDistance;
typedef NS_ENUM(NSInteger, NLDistanceType) {
  NLDistanceTypeCosine
};
typedef NS_ENUM(NSInteger, NLContextualEmbeddingAssetsResult) {
  NLContextualEmbeddingAssetsResultAvailable,
  NLContextualEmbeddingAssetsResultNotAvailable,
  NLContextualEmbeddingAssetsResultError
};
typedef NSString *NLContextualEmbeddingKey NS_TYPED_ENUM;
FOUNDATION_EXPORT NLContextualEmbeddingKey const NLContextualEmbeddingKeyLanguages;
FOUNDATION_EXPORT NLContextualEmbeddingKey const NLContextualEmbeddingKeyRevision;
FOUNDATION_EXPORT NLContextualEmbeddingKey const NLContextualEmbeddingKeyScripts;
typedef NSString *NLScript NS_TYPED_ENUM;
FOUNDATION_EXPORT NLScript const NLScriptArabic;
FOUNDATION_EXPORT NLScript const NLScriptArmenian;
FOUNDATION_EXPORT NLScript const NLScriptBengali;
FOUNDATION_EXPORT NLScript const NLScriptCanadianAboriginalSyllabics;
FOUNDATION_EXPORT NLScript const NLScriptCherokee;
FOUNDATION_EXPORT NLScript const NLScriptCyrillic;
FOUNDATION_EXPORT NLScript const NLScriptDevanagari;
FOUNDATION_EXPORT NLScript const NLScriptEthiopic;
FOUNDATION_EXPORT NLScript const NLScriptGeorgian;
FOUNDATION_EXPORT NLScript const NLScriptGreek;
FOUNDATION_EXPORT NLScript const NLScriptGujarati;
FOUNDATION_EXPORT NLScript const NLScriptGurmukhi;
FOUNDATION_EXPORT NLScript const NLScriptHebrew;
FOUNDATION_EXPORT NLScript const NLScriptJapanese;
FOUNDATION_EXPORT NLScript const NLScriptKannada;
FOUNDATION_EXPORT NLScript const NLScriptKhmer;
FOUNDATION_EXPORT NLScript const NLScriptKorean;
FOUNDATION_EXPORT NLScript const NLScriptLao;
FOUNDATION_EXPORT NLScript const NLScriptLatin;
FOUNDATION_EXPORT NLScript const NLScriptMalayalam;
FOUNDATION_EXPORT NLScript const NLScriptMongolian;
FOUNDATION_EXPORT NLScript const NLScriptMyanmar;
FOUNDATION_EXPORT NLScript const NLScriptOriya;
FOUNDATION_EXPORT NLScript const NLScriptSimplifiedChinese;
FOUNDATION_EXPORT NLScript const NLScriptSinhala;
FOUNDATION_EXPORT NLScript const NLScriptTamil;
FOUNDATION_EXPORT NLScript const NLScriptTelugu;
FOUNDATION_EXPORT NLScript const NLScriptThai;
FOUNDATION_EXPORT NLScript const NLScriptTibetan;
FOUNDATION_EXPORT NLScript const NLScriptTraditionalChinese;
FOUNDATION_EXPORT NLScript const NLScriptUndetermined;
typedef NS_ENUM(NSInteger, NLModelType) {
  NLModelTypeClassifier,
  NLModelTypeSequence
};
@class NSOrthography, NSURL, NSData, NSError, NSIndexSet, NSValue, NSNumber;
@class NLTokenizer, NLLanguageRecognizer, NLTagger, NLGazetteer, NLEmbedding, NLContextualEmbedding, NLContextualEmbeddingResult, NLModel, NLModelConfiguration;
// Words, sentences and paragraphs of a text.
@interface NLTokenizer : NSObject
- (instancetype)initWithUnit:(NLTokenUnit)unit;
@property(nonatomic, strong, nullable) NSString *string;
- (void)setLanguage:(NLLanguage)language;
@property(nonatomic, readonly) NLTokenUnit unit;
- (void)enumerateTokensInRange:(NSRange)range usingBlock:(void(NS_NOESCAPE ^)(NSRange tokenRange, NLTokenizerAttributes flags, BOOL *stop))block;
- (NSArray<NSValue *> *)tokensForRange:(NSRange)range;
- (NSRange)tokenRangeAtIndex:(NSUInteger)characterIndex;
- (NSRange)tokenRangeForRange:(NSRange)range;
@end
// Which language a text is in: by its script, and by the small words of each language.
@interface NLLanguageRecognizer : NSObject
- (instancetype)init;
+ (nullable NLLanguage)dominantLanguageForString:(NSString *)string;
- (void)processString:(NSString *)string;
@property(nonatomic, copy, readonly, nullable) NLLanguage dominantLanguage;
- (NSDictionary<NSString *, NSNumber *> *)languageHypothesesWithMaximum:(NSUInteger)maxHypotheses;
- (void)reset;
@property(nonatomic, copy) NSDictionary<NLLanguage, NSNumber *> *languageHints;
@property(nonatomic, copy) NSArray<NSString *> *languageConstraints;
@end
// Classes of words and names, by rules (Foundation's Tagger.m) and from the app's gazetteers.
@interface NLTagger : NSObject
- (instancetype)initWithTagSchemes:(NSArray<NSString *> *)tagSchemes;
@property(nonatomic, strong, nullable) NSString *string;
+ (NSArray<NSString *> *)availableTagSchemesForUnit:(NLTokenUnit)unit language:(NLLanguage)language;
+ (void)requestAssetsForLanguage:(NLLanguage)language tagScheme:(NLTagScheme)tagScheme completionHandler:(void (^)(NLTaggerAssetsResult result, NSError *_Nullable error))completionHandler;
@property(nonatomic, copy, readonly) NSArray<NSString *> *tagSchemes;
@property(nonatomic, copy, readonly, nullable) NLLanguage dominantLanguage;
- (void)setLanguage:(NLLanguage)language range:(NSRange)range;
- (void)setOrthography:(NSOrthography *)orthography range:(NSRange)range;
- (void)enumerateTagsInRange:(NSRange)range unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme options:(NLTaggerOptions)options usingBlock:(void(NS_NOESCAPE ^)(NLTag _Nullable tag, NSRange tokenRange, BOOL *stop))block;
- (NSArray<NSString *> *)tagsInRange:(NSRange)range unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme options:(NLTaggerOptions)options tokenRanges:(NSArray<NSValue *> *_Nullable *_Nullable)tokenRanges;
- (nullable NLTag)tagAtIndex:(NSUInteger)characterIndex unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme tokenRange:(nullable NSRangePointer)tokenRange;
- (NSDictionary<NSString *, NSNumber *> *)tagHypothesesAtIndex:(NSUInteger)characterIndex unit:(NLTokenUnit)unit scheme:(NLTagScheme)scheme maximumCount:(NSUInteger)maximumCount tokenRange:(nullable NSRangePointer)tokenRange;
- (NSRange)tokenRangeAtIndex:(NSUInteger)characterIndex unit:(NLTokenUnit)unit;
- (NSRange)tokenRangeForRange:(NSRange)range unit:(NLTokenUnit)unit;
- (void)setModels:(NSArray<NLModel *> *)models forTagScheme:(NLTagScheme)tagScheme;
- (NSArray<NLModel *> *)modelsForTagScheme:(NLTagScheme)tagScheme;
- (void)setGazetteers:(NSArray<NLGazetteer *> *)gazetteers forTagScheme:(NLTagScheme)tagScheme;
- (NSArray<NLGazetteer *> *)gazetteersForTagScheme:(NLTagScheme)tagScheme;
@end
// Names that the app knows, with a label for each.
@interface NLGazetteer : NSObject
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error;
+ (nullable instancetype)gazetteerWithContentsOfURL:(NSURL *)url error:(NSError **)error;
- (nullable instancetype)initWithData:(NSData *)data error:(NSError **)error;
- (nullable instancetype)initWithDictionary:(NSDictionary<NSString *, NSArray<NSString *> *> *)dictionary language:(nullable NLLanguage)language error:(NSError **)error;
+ (BOOL)writeGazetteerForDictionary:(NSDictionary<NSString *, NSArray<NSString *> *> *)dictionary language:(nullable NLLanguage)language toURL:(NSURL *)url error:(NSError **)error;
- (nullable NSString *)labelForString:(NSString *)string;
@property(copy, readonly) NSData *data;
@property(copy, readonly, nullable) NLLanguage language;
@end
// Words as vectors. Only the app's own files have any here.
@interface NLEmbedding : NSObject
+ (nullable NLEmbedding *)wordEmbeddingForLanguage:(NLLanguage)language;
+ (nullable NLEmbedding *)wordEmbeddingForLanguage:(NLLanguage)language revision:(NSUInteger)revision;
+ (nullable instancetype)embeddingWithContentsOfURL:(NSURL *)url error:(NSError **)error;
+ (nullable NLEmbedding *)sentenceEmbeddingForLanguage:(NLLanguage)language;
+ (nullable NLEmbedding *)sentenceEmbeddingForLanguage:(NLLanguage)language revision:(NSUInteger)revision;
- (NSArray<NSString *> *)neighborsForString:(NSString *)string maximumCount:(NSUInteger)maxCount distanceType:(NLDistanceType)distanceType;
- (NSArray<NSString *> *)neighborsForString:(NSString *)string maximumCount:(NSUInteger)maxCount maximumDistance:(NLDistance)maxDistance distanceType:(NLDistanceType)distanceType;
- (NSArray<NSString *> *)neighborsForVector:(NSArray<NSNumber *> *)vector maximumCount:(NSUInteger)maxCount distanceType:(NLDistanceType)distanceType;
- (NSArray<NSString *> *)neighborsForVector:(NSArray<NSNumber *> *)vector maximumCount:(NSUInteger)maxCount maximumDistance:(NLDistance)maxDistance distanceType:(NLDistanceType)distanceType;
- (void)enumerateNeighborsForString:(NSString *)string maximumCount:(NSUInteger)maxCount distanceType:(NLDistanceType)distanceType usingBlock:(void(NS_NOESCAPE ^)(NSString *neighbor, NLDistance distance, BOOL *stop))block;
- (void)enumerateNeighborsForString:(NSString *)string maximumCount:(NSUInteger)maxCount maximumDistance:(NLDistance)maxDistance distanceType:(NLDistanceType)distanceType usingBlock:(void(NS_NOESCAPE ^)(NSString *neighbor, NLDistance distance, BOOL *stop))block;
- (void)enumerateNeighborsForVector:(NSArray<NSNumber *> *)vector maximumCount:(NSUInteger)maxCount distanceType:(NLDistanceType)distanceType usingBlock:(void(NS_NOESCAPE ^)(NSString *neighbor, NLDistance distance, BOOL *stop))block;
- (void)enumerateNeighborsForVector:(NSArray<NSNumber *> *)vector maximumCount:(NSUInteger)maxCount maximumDistance:(NLDistance)maxDistance distanceType:(NLDistanceType)distanceType usingBlock:(void(NS_NOESCAPE ^)(NSString *neighbor, NLDistance distance, BOOL *stop))block;
- (NLDistance)distanceBetweenString:(NSString *)firstString andString:(NSString *)secondString distanceType:(NLDistanceType)distanceType;
@property(readonly) NSUInteger dimension;
@property(readonly) NSUInteger vocabularySize;
@property(copy, readonly, nullable) NLLanguage language;
- (BOOL)containsString:(NSString *)string;
- (nullable NSArray<NSNumber *> *)vectorForString:(NSString *)string;
- (BOOL)getVector:(float *)vector forString:(NSString *)string;
@property(readonly) NSUInteger revision;
+ (BOOL)writeEmbeddingForDictionary:(NSDictionary<NSString *, NSArray<NSNumber *> *> *)dictionary language:(nullable NLLanguage)language revision:(NSUInteger)revision toURL:(NSURL *)url error:(NSError **)error;
+ (NSUInteger)currentRevisionForLanguage:(NLLanguage)language;
+ (NSIndexSet *)supportedRevisionsForLanguage:(NLLanguage)language;
+ (NSUInteger)currentSentenceEmbeddingRevisionForLanguage:(NLLanguage)language;
+ (NSIndexSet *)supportedSentenceEmbeddingRevisionsForLanguage:(NLLanguage)language;
@end
// Needs a model of the system, which there is none of.
@interface NLContextualEmbedding : NSObject
+ (nullable instancetype)contextualEmbeddingWithModelIdentifier:(NSString *)modelIdentifier;
+ (nullable NLContextualEmbedding *)contextualEmbeddingWithLanguage:(NLLanguage)language;
+ (nullable NLContextualEmbedding *)contextualEmbeddingWithScript:(NLScript)script;
+ (NSArray<NLContextualEmbedding *> *)contextualEmbeddingsForValues:(NSDictionary<NSString *,id> *)valuesDictionary;
@property(readonly) NSUInteger dimension;
@property(readonly) BOOL hasAvailableAssets;
@property(copy, readonly) NSArray<NSString *> *languages;
@property(readonly) NSUInteger maximumSequenceLength;
@property(copy, readonly) NSString *modelIdentifier;
@property(readonly) NSUInteger revision;
@property(copy, readonly) NSArray<NSString *> *scripts;
- (void)requestEmbeddingAssetsWithCompletionHandler:(void (^)(NLContextualEmbeddingAssetsResult result, NSError *_Nullable error))completionHandler;
- (BOOL)loadWithError:(NSError **)error;
- (void)unload;
- (nullable NLContextualEmbeddingResult *)embeddingResultForString:(NSString *)string language:(nullable NLLanguage)language error:(NSError **)error;
@end
@interface NLContextualEmbeddingResult : NSObject
@property(copy, readonly) NLLanguage language;
@property(readonly) NSUInteger sequenceLength;
@property(copy, readonly) NSString *string;
- (void)enumerateTokenVectorsInRange:(NSRange)range usingBlock:(void(NS_NOESCAPE ^)(NSArray<NSNumber *> *tokenVector, NSRange tokenRange, BOOL *stop))block;
- (nullable NSArray<NSNumber *> *)tokenVectorAtIndex:(NSUInteger)characterIndex tokenRange:(nullable NSRangePointer)tokenRange;
@end
// The app's own classifier. Models of CoreML do not run here.
@interface NLModel : NSObject
+ (nullable instancetype)modelWithContentsOfURL:(NSURL *)url error:(NSError **)error;
- (nullable NSString *)predictedLabelForString:(NSString *)string;
- (NSArray<NSString *> *)predictedLabelsForTokens:(NSArray<NSString *> *)tokens;
- (NSDictionary<NSString *, NSNumber *> *)predictedLabelHypothesesForString:(NSString *)string maximumCount:(NSUInteger)maximumCount;
- (NSArray<NSDictionary<NSString *, NSNumber *> *> *)predictedLabelHypothesesForTokens:(NSArray<NSString *> *)tokens maximumCount:(NSUInteger)maximumCount;
@property(copy, readonly) NLModelConfiguration *configuration;
@end
@interface NLModelConfiguration : NSObject
@property(copy, readonly, nullable) NLLanguage language;
@property(readonly) NSUInteger revision;
+ (NSIndexSet *)supportedRevisionsForType:(NLModelType)type;
+ (NSUInteger)currentRevisionForType:(NLModelType)type;
@property(readonly) NLModelType type;
@end
NS_ASSUME_NONNULL_END
#endif
