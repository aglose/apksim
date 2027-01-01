#ifndef APX_FOUNDATION_NSORTHOGRAPHY_H
#define APX_FOUNDATION_NSORTHOGRAPHY_H
#include <Foundation/NSArray.h>
#include <Foundation/NSDictionary.h>
NS_ASSUME_NONNULL_BEGIN
// Which languages a text is in, by script. Scripts and languages are named as in "Latn" and "en".
@interface NSOrthography : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) NSString *dominantScript;
@property(readonly, copy) NSDictionary<NSString *, NSArray<NSString *> *> *languageMap;
- (instancetype)initWithDominantScript:(NSString *)script languageMap:(NSDictionary<NSString *, NSArray<NSString *> *> *)map NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (nullable NSArray<NSString *> *)languagesForScript:(NSString *)script;
- (nullable NSString *)dominantLanguageForScript:(NSString *)script;
@property(readonly, copy) NSString *dominantLanguage;
@property(readonly, copy) NSArray<NSString *> *allScripts;
@property(readonly, copy) NSArray<NSString *> *allLanguages;
+ (instancetype)defaultOrthographyForLanguage:(NSString *)language;
+ (instancetype)orthographyWithDominantScript:(NSString *)script languageMap:(NSDictionary<NSString *, NSArray<NSString *> *> *)map;
@end
NS_ASSUME_NONNULL_END
#endif
