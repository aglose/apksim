#ifndef APX_NSFORMATTER_H
#define APX_NSFORMATTER_H
#include <Foundation/NSAttributedString.h>
#include <Foundation/NSString.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSFormattingContext) {
  NSFormattingContextUnknown = 0,
  NSFormattingContextDynamic = 1,
  NSFormattingContextStandalone = 2,
  NSFormattingContextListItem = 3,
  NSFormattingContextBeginningOfSentence = 4,
  NSFormattingContextMiddleOfSentence = 5,
};
typedef NS_ENUM(NSInteger, NSFormattingUnitStyle) {
  NSFormattingUnitStyleShort = 1,
  NSFormattingUnitStyleMedium,
  NSFormattingUnitStyleLong
};
@interface NSFormatter : NSObject <NSCopying, NSCoding>
- (nullable NSString *)stringForObjectValue:(nullable id)obj;
- (nullable NSAttributedString *)attributedStringForObjectValue:(id)obj
                                          withDefaultAttributes:(nullable NSDictionary<NSAttributedStringKey, id> *)attrs;
- (nullable NSString *)editingStringForObjectValue:(id)obj;
- (BOOL)getObjectValue:(out id _Nullable *_Nullable)obj
             forString:(NSString *)string
      errorDescription:(out NSString *_Nullable *_Nullable)error;
- (BOOL)isPartialStringValid:(NSString *)partialString
            newEditingString:(NSString *_Nullable *_Nullable)newString
            errorDescription:(NSString *_Nullable *_Nullable)error;
- (BOOL)isPartialStringValid:(NSString *_Nonnull *_Nonnull)partialStringPtr
       proposedSelectedRange:(nullable NSRangePointer)proposedSelRangePtr
              originalString:(NSString *)origString
       originalSelectedRange:(NSRange)origSelRange
            errorDescription:(NSString *_Nullable *_Nullable)error;
@end
NS_ASSUME_NONNULL_END
#endif
