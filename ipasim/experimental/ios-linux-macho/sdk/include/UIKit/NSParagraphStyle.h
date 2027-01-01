#ifndef NSPARAGRAPHSTYLE_H
#define NSPARAGRAPHSTYLE_H
#import <UIKit/NSText.h>
#import <UIKit/NSTextList.h>
#import <UIKit/NSTextTable.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSLineBreakMode) {
  NSLineBreakByWordWrapping = 0,
  NSLineBreakByCharWrapping,
  NSLineBreakByClipping,
  NSLineBreakByTruncatingHead,
  NSLineBreakByTruncatingTail,
  NSLineBreakByTruncatingMiddle,
};
typedef NS_OPTIONS(NSUInteger, NSLineBreakStrategy) {
  NSLineBreakStrategyNone = 0,
  NSLineBreakStrategyPushOut = 1 << 0,
  NSLineBreakStrategyHangulWordPriority = 1 << 1,
  NSLineBreakStrategyStandard = 0xFFFF,
} NS_SWIFT_NAME(NSParagraphStyle.LineBreakStrategy);
typedef NSString *NSTextTabOptionKey NS_TYPED_ENUM NS_SWIFT_NAME(NSTextTab.OptionKey);
UIKIT_EXTERN NSTextTabOptionKey const NSTabColumnTerminatorsAttributeName NS_SWIFT_NAME(columnTerminators);

@interface NSTextTab : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithTextAlignment:(NSTextAlignment)alignment
                             location:(CGFloat)loc
                              options:(NSDictionary<NSTextTabOptionKey, id> *)options;
+ (NSCharacterSet *)columnTerminatorsForLocale:(nullable NSLocale *)aLocale;
@property(readonly, nonatomic) NSTextAlignment alignment;
@property(readonly, nonatomic) CGFloat location;
@property(readonly, nonatomic) NSDictionary<NSTextTabOptionKey, id> *options;
@end

@interface NSParagraphStyle : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property(class, readonly, copy, nonatomic) NSParagraphStyle *defaultParagraphStyle;
+ (NSWritingDirection)defaultWritingDirectionForLanguage:(nullable NSString *)languageName;
@property(readonly, nonatomic) CGFloat lineSpacing;
@property(readonly, nonatomic) CGFloat paragraphSpacing;
@property(readonly, nonatomic) NSTextAlignment alignment;
@property(readonly, nonatomic) CGFloat headIndent;
@property(readonly, nonatomic) CGFloat tailIndent;
@property(readonly, nonatomic) CGFloat firstLineHeadIndent;
@property(readonly, nonatomic) CGFloat minimumLineHeight;
@property(readonly, nonatomic) CGFloat maximumLineHeight;
@property(readonly, nonatomic) NSLineBreakMode lineBreakMode;
@property(readonly, nonatomic) NSWritingDirection baseWritingDirection;
@property(readonly, nonatomic) CGFloat lineHeightMultiple;
@property(readonly, nonatomic) CGFloat paragraphSpacingBefore;
@property(readonly, nonatomic) float hyphenationFactor;
@property(readonly, nonatomic) BOOL usesDefaultHyphenation;
@property(readonly, copy, nonatomic) NSArray<NSTextTab *> *tabStops;
@property(readonly, nonatomic) CGFloat defaultTabInterval;
@property(readonly, nonatomic) BOOL allowsDefaultTighteningForTruncation;
@property(readonly, nonatomic) NSLineBreakStrategy lineBreakStrategy;
@property(readonly, copy, nonatomic) NSArray<NSTextBlock *> *textBlocks;
@property(readonly, copy, nonatomic) NSArray<NSTextList *> *textLists;  // both from the outermost to the innermost
@end

@interface NSMutableParagraphStyle : NSParagraphStyle
@property(nonatomic) CGFloat lineSpacing;
@property(nonatomic) CGFloat paragraphSpacing;
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic) CGFloat firstLineHeadIndent;
@property(nonatomic) CGFloat headIndent;
@property(nonatomic) CGFloat tailIndent;
@property(nonatomic) NSLineBreakMode lineBreakMode;
@property(nonatomic) CGFloat minimumLineHeight;
@property(nonatomic) CGFloat maximumLineHeight;
@property(nonatomic) NSWritingDirection baseWritingDirection;
@property(nonatomic) CGFloat lineHeightMultiple;
@property(nonatomic) CGFloat paragraphSpacingBefore;
@property(nonatomic) float hyphenationFactor;
@property(nonatomic) BOOL usesDefaultHyphenation;
@property(copy, nonatomic) NSArray<NSTextTab *> *tabStops;
@property(nonatomic) CGFloat defaultTabInterval;
@property(nonatomic) BOOL allowsDefaultTighteningForTruncation;
@property(nonatomic) NSLineBreakStrategy lineBreakStrategy;
@property(copy, nonatomic) NSArray<NSTextBlock *> *textBlocks;
@property(copy, nonatomic) NSArray<NSTextList *> *textLists;
- (void)addTabStop:(NSTextTab *)anObject;
- (void)removeTabStop:(NSTextTab *)anObject;
- (void)setParagraphStyle:(NSParagraphStyle *)obj;
@end
NS_ASSUME_NONNULL_END
#endif
