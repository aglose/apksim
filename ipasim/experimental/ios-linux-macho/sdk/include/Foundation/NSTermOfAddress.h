#ifndef APX_FOUNDATION_NSTERMOFADDRESS_H
#define APX_FOUNDATION_NSTERMOFADDRESS_H
#include <Foundation/NSMorphology.h>
NS_ASSUME_NONNULL_BEGIN
// How somebody is spoken of.
@interface NSTermOfAddress : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)neutral;
+ (instancetype)feminine;
+ (instancetype)masculine;
+ (instancetype)currentUser;
+ (instancetype)localizedForLanguageIdentifier:(NSString *)language withPronouns:(NSArray<NSMorphologyPronoun *> *)pronouns;
@property(copy, readonly, nullable) NSString *languageIdentifier;
@property(copy, readonly, nullable) NSArray<NSMorphologyPronoun *> *pronouns;
@end
NS_ASSUME_NONNULL_END
#endif
