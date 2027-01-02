#ifndef APX_NSTEXTLIST_H
#define APX_NSTEXTLIST_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSTextListMarkerFormat NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSTextList.MarkerFormat);
UIKIT_EXTERN NSTextListMarkerFormat const NSTextListMarkerBox, NSTextListMarkerCheck, NSTextListMarkerCircle, NSTextListMarkerDiamond,
    NSTextListMarkerDisc, NSTextListMarkerHyphen, NSTextListMarkerSquare, NSTextListMarkerLowercaseHexadecimal,
    NSTextListMarkerUppercaseHexadecimal, NSTextListMarkerOctal, NSTextListMarkerLowercaseAlpha, NSTextListMarkerUppercaseAlpha,
    NSTextListMarkerLowercaseLatin, NSTextListMarkerUppercaseLatin, NSTextListMarkerLowercaseRoman, NSTextListMarkerUppercaseRoman,
    NSTextListMarkerDecimal;
typedef NS_OPTIONS(NSUInteger, NSTextListOptions) {
  NSTextListPrependEnclosingMarker = 1 << 0,
} NS_SWIFT_NAME(NSTextList.Options);
// One list. The paragraphs of its items have it in their style's textLists.
@interface NSTextList : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithMarkerFormat:(NSTextListMarkerFormat)markerFormat options:(NSTextListOptions)options
                  startingItemNumber:(NSInteger)startingItemNumber NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithMarkerFormat:(NSTextListMarkerFormat)markerFormat options:(NSUInteger)options;
@property (class, readonly) BOOL includesTextListMarkers;
@property (readonly, copy) NSTextListMarkerFormat markerFormat;
@property (readonly) NSTextListOptions listOptions;
@property NSInteger startingItemNumber;
@property (readonly, getter=isOrdered) BOOL ordered;
- (NSString *)markerForItemNumber:(NSInteger)itemNumber;
@end
@interface NSAttributedString (NSTextListAdditions)
- (NSRange)rangeOfTextList:(NSTextList *)list atIndex:(NSUInteger)location NS_SWIFT_NAME(range(of:at:));
- (NSInteger)itemNumberInTextList:(NSTextList *)list atIndex:(NSUInteger)location;
@end
NS_ASSUME_NONNULL_END
#endif
