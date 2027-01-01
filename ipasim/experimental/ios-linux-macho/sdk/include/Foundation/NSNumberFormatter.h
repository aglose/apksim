#ifndef APX_NSNUMBERFORMATTER_H
#define APX_NSNUMBERFORMATTER_H
#include <Foundation/NSDecimalNumber.h>
#include <Foundation/NSFormatter.h>
#include <Foundation/NSLocale.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, NSNumberFormatterStyle) {
  NSNumberFormatterNoStyle = 0,
  NSNumberFormatterDecimalStyle = 1,
  NSNumberFormatterCurrencyStyle = 2,
  NSNumberFormatterPercentStyle = 3,
  NSNumberFormatterScientificStyle = 4,
  NSNumberFormatterSpellOutStyle = 5,
  NSNumberFormatterOrdinalStyle = 6,
  NSNumberFormatterCurrencyISOCodeStyle = 8,
  NSNumberFormatterCurrencyPluralStyle = 9,
  NSNumberFormatterCurrencyAccountingStyle = 10,
};
typedef NS_ENUM(NSUInteger, NSNumberFormatterPadPosition) {
  NSNumberFormatterPadBeforePrefix,
  NSNumberFormatterPadAfterPrefix,
  NSNumberFormatterPadBeforeSuffix,
  NSNumberFormatterPadAfterSuffix
};
typedef NS_ENUM(NSUInteger, NSNumberFormatterRoundingMode) {
  NSNumberFormatterRoundCeiling,
  NSNumberFormatterRoundFloor,
  NSNumberFormatterRoundDown,
  NSNumberFormatterRoundUp,
  NSNumberFormatterRoundHalfEven,
  NSNumberFormatterRoundHalfDown,
  NSNumberFormatterRoundHalfUp
};
typedef NS_ENUM(NSUInteger, NSNumberFormatterBehavior) {
  NSNumberFormatterBehaviorDefault = 0,
  NSNumberFormatterBehavior10_4 = 1040,
};
@interface NSNumberFormatter : NSFormatter
@property NSFormattingContext formattingContext;
- (BOOL)getObjectValue:(out id _Nullable *_Nullable)obj
             forString:(NSString *)string
                 range:(inout nullable NSRange *)rangep
                 error:(out NSError **)error;
- (nullable NSString *)stringFromNumber:(NSNumber *)number;
- (nullable NSNumber *)numberFromString:(NSString *)string;
+ (NSString *)localizedStringFromNumber:(NSNumber *)num numberStyle:(NSNumberFormatterStyle)nstyle;
@property NSNumberFormatterStyle numberStyle;
@property(null_resettable, copy) NSLocale *locale;
@property BOOL generatesDecimalNumbers;
@property NSNumberFormatterBehavior formatterBehavior;
@property(null_resettable, copy) NSString *negativeFormat;
@property(null_resettable, copy) NSString *positiveFormat;
@property(nullable, copy) NSString *zeroSymbol;
@property(nullable, copy) NSString *nilSymbol;
@property(null_resettable, copy) NSString *notANumberSymbol;
@property(copy) NSString *positiveInfinitySymbol;
@property(copy) NSString *negativeInfinitySymbol;
@property(null_resettable, copy) NSString *positivePrefix;
@property(null_resettable, copy) NSString *positiveSuffix;
@property(null_resettable, copy) NSString *negativePrefix;
@property(null_resettable, copy) NSString *negativeSuffix;
@property(null_resettable, copy) NSString *currencyCode;
@property(null_resettable, copy) NSString *currencySymbol;
@property(null_resettable, copy) NSString *internationalCurrencySymbol;
@property(null_resettable, copy) NSString *percentSymbol;
@property(null_resettable, copy) NSString *perMillSymbol;
@property(null_resettable, copy) NSString *minusSign;
@property(null_resettable, copy) NSString *plusSign;
@property(null_resettable, copy) NSString *exponentSymbol;
@property(null_resettable, copy) NSString *decimalSeparator;
@property(null_resettable, copy) NSString *currencyDecimalSeparator;
@property(null_resettable, copy) NSString *groupingSeparator;
@property(null_resettable, copy) NSString *currencyGroupingSeparator;
@property(null_resettable, copy) NSString *paddingCharacter;
@property BOOL usesGroupingSeparator;
@property BOOL alwaysShowsDecimalSeparator;
@property NSUInteger groupingSize;
@property NSUInteger secondaryGroupingSize;
@property(nullable, copy) NSNumber *multiplier;
@property NSUInteger formatWidth;
@property NSNumberFormatterPadPosition paddingPosition;
@property NSNumberFormatterRoundingMode roundingMode;
@property(null_resettable, copy) NSNumber *roundingIncrement;
@property NSUInteger minimumIntegerDigits;
@property NSUInteger maximumIntegerDigits;
@property NSUInteger minimumFractionDigits;
@property NSUInteger maximumFractionDigits;
@property(nullable, copy) NSNumber *minimum;
@property(nullable, copy) NSNumber *maximum;
@property(getter=isLenient) BOOL lenient;
@property BOOL usesSignificantDigits;
@property NSUInteger minimumSignificantDigits;
@property NSUInteger maximumSignificantDigits;
@property(getter=isPartialStringValidationEnabled) BOOL partialStringValidationEnabled;
@property BOOL allowsFloats;
@end
NS_ASSUME_NONNULL_END
#endif
