#ifndef APX_NSLOCALE_H
#define APX_NSLOCALE_H
#include <Foundation/NSString.h>
@class NSCalendar;
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSLocaleKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSLocale.Key);
typedef NS_ENUM(NSUInteger, NSLocaleLanguageDirection) {
  NSLocaleLanguageDirectionUnknown = 0,
  NSLocaleLanguageDirectionLeftToRight,
  NSLocaleLanguageDirectionRightToLeft,
  NSLocaleLanguageDirectionTopToBottom,
  NSLocaleLanguageDirectionBottomToTop
};
@interface NSLocale : NSObject <NSCopying, NSSecureCoding>
- (nullable id)objectForKey:(NSLocaleKey)key;
- (nullable NSString *)displayNameForKey:(NSLocaleKey)key value:(id)value;
- (instancetype)initWithLocaleIdentifier:(NSString *)string NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(readonly, copy) NSString *localeIdentifier;
- (NSString *)localizedStringForLocaleIdentifier:(NSString *)localeIdentifier;
@property(readonly, copy) NSString *languageCode;
- (nullable NSString *)localizedStringForLanguageCode:(NSString *)languageCode;
@property(nullable, readonly, copy) NSString *countryCode;
@property(nullable, readonly, copy) NSString *regionCode;
- (nullable NSString *)localizedStringForCountryCode:(NSString *)countryCode;
- (nullable NSString *)localizedStringForRegionCode:(NSString *)regionCode;
@property(nullable, readonly, copy) NSString *scriptCode;
- (nullable NSString *)localizedStringForScriptCode:(NSString *)scriptCode;
@property(nullable, readonly, copy) NSString *variantCode;
@property(nullable, readonly, copy) NSString *collationIdentifier;
@property(readonly, copy) NSString *calendarIdentifier;
- (nullable NSString *)localizedStringForCalendarIdentifier:(NSString *)calendarIdentifier;
@property(readonly) BOOL usesMetricSystem;
@property(readonly, copy) NSString *decimalSeparator;
@property(readonly, copy) NSString *groupingSeparator;
@property(readonly, copy) NSString *currencySymbol;
@property(nullable, readonly, copy) NSString *currencyCode;
- (nullable NSString *)localizedStringForCurrencyCode:(NSString *)currencyCode;
@property(readonly, copy) NSString *quotationBeginDelimiter;
@property(readonly, copy) NSString *quotationEndDelimiter;
@property(readonly, copy) NSString *alternateQuotationBeginDelimiter;
@property(readonly, copy) NSString *alternateQuotationEndDelimiter;
@property(class, readonly, strong) NSLocale *autoupdatingCurrentLocale;
@property(class, readonly, copy) NSLocale *currentLocale;
@property(class, readonly, copy) NSLocale *systemLocale;
+ (instancetype)localeWithLocaleIdentifier:(NSString *)ident;
@property(class, readonly, copy) NSArray<NSString *> *availableLocaleIdentifiers;
@property(class, readonly, copy) NSArray<NSString *> *ISOLanguageCodes;
@property(class, readonly, copy) NSArray<NSString *> *ISOCountryCodes;
@property(class, readonly, copy) NSArray<NSString *> *ISOCurrencyCodes;
@property(class, readonly, copy) NSArray<NSString *> *commonISOCurrencyCodes;
@property(class, readonly, copy) NSArray<NSString *> *preferredLanguages;
+ (NSDictionary<NSString *, NSString *> *)componentsFromLocaleIdentifier:(NSString *)string;
+ (NSString *)localeIdentifierFromComponents:(NSDictionary<NSString *, NSString *> *)dict;
+ (NSString *)canonicalLocaleIdentifierFromString:(NSString *)string;
+ (NSString *)canonicalLanguageIdentifierFromString:(NSString *)string;
+ (NSLocaleLanguageDirection)characterDirectionForLanguage:(NSString *)isoLangCode;
+ (NSLocaleLanguageDirection)lineDirectionForLanguage:(NSString *)isoLangCode;
@end
FOUNDATION_EXPORT NSString *const NSCurrentLocaleDidChangeNotification;
FOUNDATION_EXPORT NSLocaleKey const NSLocaleIdentifier, NSLocaleLanguageCode, NSLocaleCountryCode, NSLocaleScriptCode,
    NSLocaleVariantCode, NSLocaleExemplarCharacterSet, NSLocaleCalendar, NSLocaleCollationIdentifier,
    NSLocaleUsesMetricSystem, NSLocaleMeasurementSystem, NSLocaleDecimalSeparator, NSLocaleGroupingSeparator,
    NSLocaleCurrencySymbol, NSLocaleCurrencyCode, NSLocaleQuotationBeginDelimiterKey, NSLocaleQuotationEndDelimiterKey,
    NSLocaleAlternateQuotationBeginDelimiterKey, NSLocaleAlternateQuotationEndDelimiterKey, NSLocaleCollatorIdentifier;
NS_ASSUME_NONNULL_END
#endif
