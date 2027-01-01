#ifndef APX_FOUNDATION_NSINFLECTIONRULE_H
#define APX_FOUNDATION_NSINFLECTIONRULE_H
#include <Foundation/NSBundle.h>
#include <Foundation/NSMorphology.h>
NS_ASSUME_NONNULL_BEGIN
// How a phrase of a localized string is to agree with its surroundings.
@interface NSInflectionRule : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init NS_UNAVAILABLE;
@property(class, readonly) NSInflectionRule *automaticRule;
+ (BOOL)canInflectLanguage:(NSString *)language;
@property(class, readonly) BOOL canInflectPreferredLocalization;
@end
@interface NSInflectionRuleExplicit : NSInflectionRule
- (instancetype)initWithMorphology:(NSMorphology *)morphology NS_DESIGNATED_INITIALIZER;
@property(readonly, copy) NSMorphology *morphology;
@end
NS_ASSUME_NONNULL_END
#endif
