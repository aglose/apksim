#ifndef APX_NSPERSONNAMECOMPONENTSFORMATTER_H
#define APX_NSPERSONNAMECOMPONENTSFORMATTER_H
#include <Foundation/NSFormatter.h>
#include <Foundation/NSPersonNameComponents.h>
@class NSLocale;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSPersonNameComponentsFormatterStyle) {
  NSPersonNameComponentsFormatterStyleDefault = 0,
  NSPersonNameComponentsFormatterStyleShort,
  NSPersonNameComponentsFormatterStyleMedium,
  NSPersonNameComponentsFormatterStyleLong,
  NSPersonNameComponentsFormatterStyleAbbreviated,
};
typedef NS_OPTIONS(NSUInteger, NSPersonNameComponentsFormatterOptions) {
  NSPersonNameComponentsFormatterPhonetic = 1UL << 1,
};
@interface NSPersonNameComponentsFormatter : NSFormatter
@property NSPersonNameComponentsFormatterStyle style;
@property (getter=isPhonetic) BOOL phonetic;
@property (null_resettable, copy) NSLocale *locale;
+ (NSString *)localizedStringFromPersonNameComponents:(NSPersonNameComponents *)components
                                                style:(NSPersonNameComponentsFormatterStyle)nameFormatStyle
                                              options:(NSPersonNameComponentsFormatterOptions)nameOptions;
- (NSString *)stringFromPersonNameComponents:(NSPersonNameComponents *)components;
- (NSAttributedString *)annotatedStringFromPersonNameComponents:(NSPersonNameComponents *)components;
- (nullable NSPersonNameComponents *)personNameComponentsFromString:(NSString *)string;
@end
FOUNDATION_EXPORT NSString *const NSPersonNameComponentKey, *const NSPersonNameComponentGivenName,
    *const NSPersonNameComponentFamilyName, *const NSPersonNameComponentMiddleName, *const NSPersonNameComponentPrefix,
    *const NSPersonNameComponentSuffix, *const NSPersonNameComponentNickname, *const NSPersonNameComponentDelimiter;
NS_ASSUME_NONNULL_END
#endif
