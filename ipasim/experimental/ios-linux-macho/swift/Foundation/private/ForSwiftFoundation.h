// What swift-foundation asks of Apple's Foundation beyond its public headers, as far as this one has it: declared after
// the use its sources make of it, and implemented over the public classes in ../Support.m.
#pragma once
#import <Foundation/Foundation.h>
#include <os/log.h>
#include "CoreFoundation_Private.h"
NS_ASSUME_NONNULL_BEGIN
const uint8_t *_Nullable ApxShortASCII(const void *object);

// ---- The classes that swift-foundation's own subclass, to hand its values to Objective-C code ----
@interface _NSURLBridge : NSURL
- (instancetype)initWithApxString:(NSString *)string base:(nullable NSURL *)base NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (nullable NSURL *)_URLByAppendingPathComponent:(NSString *)component isDirectory:(BOOL)isDirectory encodingSlashes:(BOOL)encodingSlashes NS_SWIFT_NAME(_URL(byAppendingPathComponent:isDirectory:encodingSlashes:));
- (nullable NSURL *)_URLByAppendingPathExtension:(NSString *)extension NS_SWIFT_NAME(_URL(byAppendingPathExtension:));
@end
@interface NSURL (ApxForSwift)
- (NSURL *)_trueSelf;
@property(nullable, readonly, copy) NSString *_lastPathComponent;
- (CFURLRef)_cfurl;
@property(nullable, readonly, copy) NSString *_parameterString;
@end

@interface _NSURLComponentsBridge : NSURLComponents
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithString:(NSString *)string NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve NS_DESIGNATED_INITIALIZER;
@property(nullable, readonly, copy) NSString *_scheme, *_percentEncodedUser, *_percentEncodedPassword, *_percentEncodedHost, *_encodedHost,
    *_percentEncodedQuery, *_percentEncodedFragment;
@property(readonly, copy) NSString *_percentEncodedPath;
@property(nullable, readonly, copy) NSNumber *_port;
@property(nullable, readonly, copy) NSArray<NSURLQueryItem *> *_percentEncodedQueryItems;
// NO: not a value it can have.
- (BOOL)_setScheme:(nullable NSString *)scheme;
- (BOOL)_setPort:(nullable NSNumber *)port;
- (BOOL)_setPercentEncodedUser:(nullable NSString *)s;
- (BOOL)_setPercentEncodedPassword:(nullable NSString *)s;
- (BOOL)_setPercentEncodedHost:(nullable NSString *)s;
- (BOOL)_setEncodedHost:(nullable NSString *)s;
- (BOOL)_setPercentEncodedPath:(nullable NSString *)s;
- (BOOL)_setPercentEncodedQuery:(nullable NSString *)s;
- (BOOL)_setPercentEncodedFragment:(nullable NSString *)s;
- (BOOL)_setPercentEncodedQueryItems:(nullable NSArray<NSURLQueryItem *> *)items;
@end
@interface _NSURLQueryItemBridge : NSURLQueryItem
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@end

@interface _NSLocaleBridge : NSLocale
@property(readonly, copy) NSString *languageIdentifier;
@property(readonly, copy) NSString *collatorIdentifier;
@property(readonly, copy) NSCharacterSet *exemplarCharacterSet;
- (nullable NSString *)localizedStringForVariantCode:(NSString *)code;
- (nullable NSString *)localizedStringForCollationIdentifier:(NSString *)identifier;
- (nullable NSString *)localizedStringForCollatorIdentifier:(NSString *)identifier;
- (nullable NSString *)localizedStringForCurrencySymbol:(NSString *)symbol;
- (nullable id)_prefForKey:(NSString *)key;
- (null_unspecified NSString *)_numberingSystem;
- (NSString *)_identifierCapturingPreferences;
@end
@interface NSAutoLocale : NSLocale
@end
@interface NSLocale (ApxForSwift)
+ (NSArray<NSString *> *)systemLanguages;
@end
FOUNDATION_EXPORT NSLocaleKey const NSLocaleCalendarIdentifier, NSLocaleTemperatureUnit;
FOUNDATION_EXPORT NSString *const NSLocaleMeasurementSystemMetric, *const NSLocaleMeasurementSystemUS, *const NSLocaleMeasurementSystemUK,
    *const NSLocaleTemperatureUnitCelsius, *const NSLocaleTemperatureUnitFahrenheit;
FOUNDATION_EXPORT BOOL _generouslyInterpretedInfoDictionaryBoolean(id _Nullable value);
@interface NSBundle (ApxForSwift)
- (nullable id)_objectForUnlocalizedInfoDictionaryKey:(NSString *)key NS_SWIFT_NAME(_object(forUnlocalizedInfoDictionaryKey:));
@end

@interface _NSTimeZoneBridge : NSTimeZone
- (instancetype)initWithApxName:(NSString *)name NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@end
FOUNDATION_EXPORT NSTimeZone *__NSLocalTimeZone(void);

FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierBangla, NSCalendarIdentifierGujarati, NSCalendarIdentifierKannada,
    NSCalendarIdentifierMalayalam, NSCalendarIdentifierMarathi, NSCalendarIdentifierOdia, NSCalendarIdentifierTamil, NSCalendarIdentifierTelugu,
    NSCalendarIdentifierVikram, NSCalendarIdentifierDangi, NSCalendarIdentifierVietnamese;
static const NSCalendarUnit NSCalendarUnitDeprecatedWeekUnit NS_SWIFT_NAME(NSCalendarUnit.deprecatedWeekUnit) = 1UL << 8;
@interface _NSCalendarBridge : NSCalendar
@property(null_resettable, copy) NSTimeZone *timeZone;
- (nullable instancetype)initWithCheckedCalendarIdentifier:(NSCalendarIdentifier)identifier NS_DESIGNATED_INITIALIZER;
- (nullable id)initWithCalendarIdentifier:(NSCalendarIdentifier)identifier NS_UNAVAILABLE;
- (nullable NSDate *)_dateFromComponents:(NSDateComponents *)components NS_SWIFT_NAME(_date(from:));
- (NSDateComponents *)_components:(NSCalendarUnit)units fromDate:(NSDate *)date NS_SWIFT_NAME(_components(_:from:));
- (NSDateComponents *)_componentsInTimeZone:(NSTimeZone *)zone fromDate:(NSDate *)date NS_SWIFT_NAME(_components(in:from:));
- (void)_enumerateDatesStartingAfterDate:(NSDate *)start
                      matchingComponents:(NSDateComponents *)components
                                 options:(NSCalendarOptions)options
                              usingBlock:(void(NS_NOESCAPE ^)(NSDate *_Nullable date, BOOL exactMatch, BOOL *stop))block NS_SWIFT_NAME(_enumerateDatesStarting(after:matching:options:using:));
@end
@interface _NSAutoCalendar : NSCalendar
@end
FOUNDATION_EXPORT void __NSDateComponentsSetWeek(NSObject *c, NSInteger week);
FOUNDATION_EXPORT NSInteger __NSDateComponentsWeek(NSObject *c);
FOUNDATION_EXPORT BOOL __NSDateComponentsIsLeapMonthSet(NSObject *c);
FOUNDATION_EXPORT BOOL __NSDateComponentsIsRepeatedDaySet(NSObject *c);

// ---- Attributes ----
#define KEY(name) FOUNDATION_EXPORT NSAttributedStringKey const name
KEY(_apxReferentConcept) NS_SWIFT_NAME(referentConcept);
KEY(_apxAgreeWithConcept) NS_SWIFT_NAME(agreeWithConcept);
KEY(_apxAgreeWithArgument) NS_SWIFT_NAME(agreeWithArgument);
KEY(_apxAssumedFallbackInflection) NS_SWIFT_NAME(_assumedFallbackInflection);
KEY(_apxLocalizedNumberFormat) NS_SWIFT_NAME(localizedNumberFormat);
KEY(_apxListItemDelimiter) NS_SWIFT_NAME(listItemDelimiter);
#undef KEY

// ---- Functions ----
FOUNDATION_EXPORT os_log_t _NSOSLog(void);
FOUNDATION_EXPORT id _NSIndexPathCreateFromIndexes(NSUInteger first, NSUInteger second) NS_RETURNS_RETAINED;  // as IndexPath it would be made with itself
FOUNDATION_EXPORT BOOL __NSURLSupportDeprecatedParameterComponent(void);
static inline BOOL _foundation_swift_url_feature_enabled(void) { return YES; }
static inline BOOL _foundation_swift_nsurl_feature_enabled(void) { return YES; }
@interface NSError (ApxForSwift)
+ (NSError *)_cocoaErrorWithCode:(NSInteger)code
                            path:(nullable NSString *)path
                             URL:(nullable NSURL *)url
                      underlying:(nullable NSError *)underlying
                         variant:(nullable NSString *)variant
                          source:(nullable NSString *)source
                     destination:(nullable NSString *)destination NS_SWIFT_NAME(_cocoaError(withCode:path:url:underlying:variant:source:destination:));
@end
@interface NSString (ApxForSwift)
- (nullable const unichar *)_fastCharacterContents NS_RETURNS_INNER_POINTER;
- (nullable const char *)_fastCStringContents:(BOOL)nullTerminated NS_RETURNS_INNER_POINTER;
@end
// A translation as the object it is, which has its plural forms: a Swift string made of it would not.
@interface NSBundle (ApxForSwiftStrings)
- (id)_apxLocalizedStringForKey:(NSString *)key value:(nullable NSString *)value table:(nullable NSString *)table NS_SWIFT_NAME(_apxLocalizedString(forKey:value:table:));
@end
@interface NSString (ApxForSwiftFormats)
+ (NSString *)_apxStringWithFormat:(id)format locale:(NSLocale *)locale arguments:(va_list)arguments NS_SWIFT_NAME(_apxString(withFormat:locale:arguments:));
+ (BOOL)_apxIsPlural:(id)format;
@end
@interface NSExpression (ApxForSwift)
+ (nullable NSExpression *)expressionForSymbolicString:(NSString *)string;
+ (NSExpression *)_apxKeyPath:(NSString *)path of:(NSExpression *)operand;
@end
enum { NSLocaleSensitivePredicateOption = 8 };

// ---- Files ----
FOUNDATION_EXPORT NSString *const NSFileAttributeStringEncoding, *const NSUserStringVariantErrorKey;
NS_ASSUME_NONNULL_END
