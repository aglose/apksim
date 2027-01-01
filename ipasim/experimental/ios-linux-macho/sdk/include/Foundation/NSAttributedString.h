#ifndef APX_FOUNDATION_NSATTRIBUTEDSTRING_H
#define APX_FOUNDATION_NSATTRIBUTEDSTRING_H
#include <Foundation/NSDictionary.h>
#include <Foundation/NSString.h>
@class NSURL, NSError, NSNumber;
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSAttributedStringKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSAttributedString.Key);
typedef NS_OPTIONS(NSUInteger, NSAttributedStringEnumerationOptions) {
  NSAttributedStringEnumerationReverse = (1UL << 1),
  NSAttributedStringEnumerationLongestEffectiveRangeNotRequired = (1UL << 20)
};
// What Markdown's text formatting means.
typedef NS_OPTIONS(NSUInteger, NSInlinePresentationIntent) {
  NSInlinePresentationIntentEmphasized = 1 << 0,
  NSInlinePresentationIntentStronglyEmphasized = 1 << 1,
  NSInlinePresentationIntentCode = 1 << 2,
  NSInlinePresentationIntentStrikethrough = 1 << 5,
  NSInlinePresentationIntentSoftBreak = 1 << 6,
  NSInlinePresentationIntentLineBreak = 1 << 7,
  NSInlinePresentationIntentInlineHTML = 1 << 8,
  NSInlinePresentationIntentBlockHTML = 1 << 9
} NS_SWIFT_NAME(InlinePresentationIntent);
FOUNDATION_EXPORT NSAttributedStringKey const NSInlinePresentationIntentAttributeName NS_SWIFT_NAME(inlinePresentationIntent);
FOUNDATION_EXPORT NSAttributedStringKey const NSAlternateDescriptionAttributeName NS_SWIFT_NAME(alternateDescription);
FOUNDATION_EXPORT NSAttributedStringKey const NSImageURLAttributeName NS_SWIFT_NAME(imageURL);
FOUNDATION_EXPORT NSAttributedStringKey const NSLanguageIdentifierAttributeName NS_SWIFT_NAME(languageIdentifier);
FOUNDATION_EXPORT NSAttributedStringKey const NSReplacementIndexAttributeName NS_SWIFT_NAME(replacementIndex);
FOUNDATION_EXPORT NSAttributedStringKey const NSMorphologyAttributeName NS_SWIFT_NAME(morphology);
FOUNDATION_EXPORT NSAttributedStringKey const NSInflectionRuleAttributeName NS_SWIFT_NAME(inflectionRule);
FOUNDATION_EXPORT NSAttributedStringKey const NSInflectionAlternativeAttributeName NS_SWIFT_NAME(inflectionAlternative);
FOUNDATION_EXPORT NSAttributedStringKey const NSPresentationIntentAttributeName;
FOUNDATION_EXPORT NSAttributedStringKey const NSMarkdownSourcePositionAttributeName NS_SWIFT_NAME(markdownSourcePosition);
@interface NSAttributedString : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property(readonly, copy) NSString *string;
- (NSDictionary<NSAttributedStringKey, id> *)attributesAtIndex:(NSUInteger)location
                                                effectiveRange:(nullable NSRangePointer)range;
@end
@interface NSAttributedString (NSExtendedAttributedString)
@property(readonly) NSUInteger length;
- (nullable id)attribute:(NSAttributedStringKey)attrName
                 atIndex:(NSUInteger)location
          effectiveRange:(nullable NSRangePointer)range;
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range;
- (NSDictionary<NSAttributedStringKey, id> *)attributesAtIndex:(NSUInteger)location
                                         longestEffectiveRange:(nullable NSRangePointer)range
                                                       inRange:(NSRange)rangeLimit;
- (nullable id)attribute:(NSAttributedStringKey)attrName
                  atIndex:(NSUInteger)location
    longestEffectiveRange:(nullable NSRangePointer)range
                  inRange:(NSRange)rangeLimit;
- (BOOL)isEqualToAttributedString:(NSAttributedString *)other;
- (instancetype)initWithString:(NSString *)str;
- (instancetype)initWithString:(NSString *)str attributes:(nullable NSDictionary<NSAttributedStringKey, id> *)attrs;
- (instancetype)initWithAttributedString:(NSAttributedString *)attrStr;
- (void)enumerateAttributesInRange:(NSRange)enumerationRange
                           options:(NSAttributedStringEnumerationOptions)opts
                        usingBlock:(void(NS_NOESCAPE ^)(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range,
                                                        BOOL *stop))block;
- (void)enumerateAttribute:(NSAttributedStringKey)attrName
                   inRange:(NSRange)enumerationRange
                   options:(NSAttributedStringEnumerationOptions)opts
                usingBlock:(void(NS_NOESCAPE ^)(id _Nullable value, NSRange range, BOOL *stop))block;
+ (instancetype)localizedAttributedStringWithFormat:(NSAttributedString *)format, ...;
@end
@interface NSMutableAttributedString : NSAttributedString
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)str;
- (void)setAttributes:(nullable NSDictionary<NSAttributedStringKey, id> *)attrs range:(NSRange)range;
@end
@interface NSMutableAttributedString (NSExtendedMutableAttributedString)
@property(readonly, retain) NSMutableString *mutableString;
- (void)addAttribute:(NSAttributedStringKey)name value:(id)value range:(NSRange)range;
- (void)addAttributes:(NSDictionary<NSAttributedStringKey, id> *)attrs range:(NSRange)range;
- (void)removeAttribute:(NSAttributedStringKey)name range:(NSRange)range;
- (void)replaceCharactersInRange:(NSRange)range withAttributedString:(NSAttributedString *)attrString;
- (void)insertAttributedString:(NSAttributedString *)attrString atIndex:(NSUInteger)loc;
- (void)appendAttributedString:(NSAttributedString *)attrString;
- (void)deleteCharactersInRange:(NSRange)range;
- (void)setAttributedString:(NSAttributedString *)attrString;
- (void)beginEditing;
- (void)endEditing;
@end
// What one block of a Markdown text is, and which block it stands in.
typedef NS_ENUM(NSInteger, NSPresentationIntentKind) {
  NSPresentationIntentKindParagraph,
  NSPresentationIntentKindHeader,
  NSPresentationIntentKindOrderedList,
  NSPresentationIntentKindUnorderedList,
  NSPresentationIntentKindListItem,
  NSPresentationIntentKindCodeBlock,
  NSPresentationIntentKindBlockQuote,
  NSPresentationIntentKindThematicBreak,
  NSPresentationIntentKindTable,
  NSPresentationIntentKindTableHeaderRow,
  NSPresentationIntentKindTableRow,
  NSPresentationIntentKindTableCell
} NS_SWIFT_NAME(NSPresentationIntent.Kind);
typedef NS_ENUM(NSInteger, NSPresentationIntentTableColumnAlignment) {
  NSPresentationIntentTableColumnAlignmentLeft,
  NSPresentationIntentTableColumnAlignmentCenter,
  NSPresentationIntentTableColumnAlignmentRight
} NS_SWIFT_NAME(NSPresentationIntent.TableColumnAlignment);
@interface NSPresentationIntent : NSObject <NSCopying, NSSecureCoding>
@property(readonly) NSPresentationIntentKind intentKind;
- (instancetype)init NS_UNAVAILABLE;
@property(readonly, nullable, strong) NSPresentationIntent *parentIntent;
@property(readonly) NSInteger identity;
@property(readonly) NSInteger ordinal;
@property(nullable, readonly) NSArray<NSNumber *> *columnAlignments;
@property(readonly) NSInteger columnCount;
@property(readonly) NSInteger headerLevel;
@property(readonly, nullable, copy) NSString *languageHint;
@property(readonly) NSInteger column;
@property(readonly) NSInteger row;
@property(readonly) NSInteger indentationLevel;
+ (NSPresentationIntent *)paragraphIntentWithIdentity:(NSInteger)identity nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)headerIntentWithIdentity:(NSInteger)identity level:(NSInteger)level nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)codeBlockIntentWithIdentity:(NSInteger)identity languageHint:(nullable NSString *)languageHint nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)thematicBreakIntentWithIdentity:(NSInteger)identity nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)orderedListIntentWithIdentity:(NSInteger)identity nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)unorderedListIntentWithIdentity:(NSInteger)identity nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)listItemIntentWithIdentity:(NSInteger)identity ordinal:(NSInteger)ordinal nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)blockQuoteIntentWithIdentity:(NSInteger)identity nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)tableIntentWithIdentity:(NSInteger)identity columnCount:(NSInteger)columnCount alignments:(NSArray<NSNumber *> *)alignments nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)tableHeaderRowIntentWithIdentity:(NSInteger)identity nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)tableRowIntentWithIdentity:(NSInteger)identity row:(NSInteger)row nestedInsideIntent:(nullable NSPresentationIntent *)parent;
+ (NSPresentationIntent *)tableCellIntentWithIdentity:(NSInteger)identity column:(NSInteger)column nestedInsideIntent:(nullable NSPresentationIntent *)parent;
- (BOOL)isEquivalentToPresentationIntent:(NSPresentationIntent *)other;
@end
typedef NS_ENUM(NSInteger, NSAttributedStringMarkdownParsingFailurePolicy) {
  NSAttributedStringMarkdownParsingFailureReturnError = 0,
  NSAttributedStringMarkdownParsingFailureReturnPartiallyParsedIfPossible = 1
} NS_SWIFT_NAME(NSAttributedString.MarkdownParsingOptions.FailurePolicy);
typedef NS_ENUM(NSInteger, NSAttributedStringMarkdownInterpretedSyntax) {
  NSAttributedStringMarkdownInterpretedSyntaxFull = 0,
  NSAttributedStringMarkdownInterpretedSyntaxInlineOnly = 1,
  NSAttributedStringMarkdownInterpretedSyntaxInlineOnlyPreservingWhitespace = 2
} NS_SWIFT_NAME(NSAttributedString.MarkdownParsingOptions.InterpretedSyntax);
// Where in the Markdown source a piece of text stood. Lines and columns begin at 1; the end is the last character's.
NS_SWIFT_NAME(NSAttributedString.MarkdownSourcePosition)
@interface NSAttributedStringMarkdownSourcePosition : NSObject <NSCopying, NSSecureCoding>
@property(readonly) NSInteger startLine;
@property(readonly) NSInteger startColumn;
@property(readonly) NSInteger endLine;
@property(readonly) NSInteger endColumn;
- (instancetype)initWithStartLine:(NSInteger)startLine startColumn:(NSInteger)startColumn endLine:(NSInteger)endLine endColumn:(NSInteger)endColumn;
- (NSRange)rangeInString:(NSString *)string;
@end
NS_SWIFT_NAME(NSAttributedString.MarkdownParsingOptions)
@interface NSAttributedStringMarkdownParsingOptions : NSObject <NSCopying>
- (instancetype)init;
@property BOOL allowsExtendedAttributes;
@property NSAttributedStringMarkdownInterpretedSyntax interpretedSyntax;
@property NSAttributedStringMarkdownParsingFailurePolicy failurePolicy;
@property(nullable, copy) NSString *languageCode;
@property BOOL appliesSourcePositionAttributes;
@end
@interface NSAttributedString (NSAttributedStringCreateFromMarkdown)
- (nullable instancetype)initWithContentsOfMarkdownFileAtURL:(NSURL *)markdownFile
                                                     options:(nullable NSAttributedStringMarkdownParsingOptions *)options
                                                     baseURL:(nullable NSURL *)baseURL
                                                       error:(NSError **)error;
- (nullable instancetype)initWithMarkdown:(NSData *)markdown
                                  options:(nullable NSAttributedStringMarkdownParsingOptions *)options
                                  baseURL:(nullable NSURL *)baseURL
                                    error:(NSError **)error;
- (nullable instancetype)initWithMarkdownString:(NSString *)markdownString
                                        options:(nullable NSAttributedStringMarkdownParsingOptions *)options
                                        baseURL:(nullable NSURL *)baseURL
                                          error:(NSError **)error;
@end
// The value of the attribute that asks for a number in the manner of the locale, as Objective-C code sees it: in Swift, LocalizedNumberFormatAttribute.
@interface __NSLocalizedNumberFormatRule : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)automatic;
@end
@interface NSLocalizedNumberFormatRule : __NSLocalizedNumberFormatRule
@end
NS_ASSUME_NONNULL_END
#endif
