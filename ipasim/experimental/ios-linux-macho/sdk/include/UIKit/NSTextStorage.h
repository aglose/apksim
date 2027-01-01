// TextKit 1: the text storage, its layout managers and their containers. A glyph is a character here: glyph indexes and
// character indexes are the same numbers.
#ifndef APX_NSTEXTSTORAGE_H
#define APX_NSTEXTSTORAGE_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/NSParagraphStyle.h>
NS_ASSUME_NONNULL_BEGIN
@class NSLayoutManager, NSTextStorage, NSTextContainer, NSTextLayoutManager, UIBezierPath, UIFont;

typedef NS_OPTIONS(NSUInteger, NSTextStorageEditActions) {
  NSTextStorageEditedAttributes = 1 << 0, NSTextStorageEditedCharacters = 1 << 1,
} NS_SWIFT_NAME(NSTextStorage.EditActions);

@protocol NSTextLayoutOrientationProvider
@end

@interface NSTextContainer : NSObject <NSSecureCoding>
- (instancetype)initWithSize:(CGSize)size;
@property(nonatomic, assign, nullable) NSLayoutManager *layoutManager;
@property (nonatomic, weak, readonly, nullable) NSTextLayoutManager *textLayoutManager;  // when there is one, layoutManager is nil
- (void)replaceLayoutManager:(NSLayoutManager *)newLayoutManager;
@property (nonatomic) CGSize size;  // 0 or less: no limit
@property (nonatomic, copy) NSArray<UIBezierPath *> *exclusionPaths;
@property (nonatomic) NSLineBreakMode lineBreakMode;
@property (nonatomic) CGFloat lineFragmentPadding;
@property (nonatomic) NSUInteger maximumNumberOfLines;
@property (nonatomic, readonly, getter=isSimpleRectangularTextContainer) BOOL simpleRectangularTextContainer;
@property (nonatomic) BOOL widthTracksTextView;
@property (nonatomic) BOOL heightTracksTextView;
@end

@protocol NSLayoutManagerDelegate <NSObject>
@optional
- (void)layoutManagerDidInvalidateLayout:(NSLayoutManager *)sender;
- (void)layoutManager:(NSLayoutManager *)layoutManager
    didCompleteLayoutForTextContainer:(nullable NSTextContainer *)textContainer
                                atEnd:(BOOL)layoutFinishedFlag;
- (CGFloat)layoutManager:(NSLayoutManager *)layoutManager
    lineSpacingAfterGlyphAtIndex:(NSUInteger)glyphIndex
    withProposedLineFragmentRect:(CGRect)rect;
- (CGFloat)layoutManager:(NSLayoutManager *)layoutManager
    paragraphSpacingBeforeGlyphAtIndex:(NSUInteger)glyphIndex
          withProposedLineFragmentRect:(CGRect)rect;
- (CGFloat)layoutManager:(NSLayoutManager *)layoutManager
    paragraphSpacingAfterGlyphAtIndex:(NSUInteger)glyphIndex
         withProposedLineFragmentRect:(CGRect)rect;
@end

@interface NSLayoutManager : NSObject <NSSecureCoding>
@property(nonatomic, assign, nullable) NSTextStorage *textStorage;
@property (nonatomic, readonly) NSArray<NSTextContainer *> *textContainers;
- (void)addTextContainer:(NSTextContainer *)container;
- (void)insertTextContainer:(NSTextContainer *)container atIndex:(NSUInteger)index;
- (void)removeTextContainerAtIndex:(NSUInteger)index;
- (void)textContainerChangedGeometry:(NSTextContainer *)container;
@property (nonatomic, weak, nullable) id<NSLayoutManagerDelegate> delegate;
@property (nonatomic) BOOL showsInvisibleCharacters;
@property (nonatomic) BOOL showsControlCharacters;
@property (nonatomic) CGFloat hyphenationFactor;
@property (nonatomic) BOOL usesFontLeading;
@property (nonatomic) BOOL usesDefaultHyphenation;
@property (nonatomic) BOOL limitsLayoutForSuspiciousContents;
@property (nonatomic) BOOL allowsNonContiguousLayout;
@property (nonatomic, readonly) BOOL hasNonContiguousLayout;

- (void)invalidateLayoutForCharacterRange:(NSRange)charRange actualCharacterRange:(NSRangePointer)actualCharRange;
- (void)invalidateGlyphsForCharacterRange:(NSRange)charRange
                           changeInLength:(NSInteger)delta
                     actualCharacterRange:(NSRangePointer)actualCharRange;
- (void)invalidateDisplayForCharacterRange:(NSRange)charRange;
- (void)invalidateDisplayForGlyphRange:(NSRange)glyphRange;
- (void)processEditingForTextStorage:(NSTextStorage *)textStorage
                              edited:(NSTextStorageEditActions)editMask
                               range:(NSRange)newCharRange
                      changeInLength:(NSInteger)delta
                    invalidatedRange:(NSRange)invalidatedCharRange;
- (void)ensureGlyphsForCharacterRange:(NSRange)charRange;
- (void)ensureGlyphsForGlyphRange:(NSRange)glyphRange;
- (void)ensureLayoutForCharacterRange:(NSRange)charRange;
- (void)ensureLayoutForGlyphRange:(NSRange)glyphRange;
- (void)ensureLayoutForTextContainer:(NSTextContainer *)container;
- (void)ensureLayoutForBoundingRect:(CGRect)bounds inTextContainer:(NSTextContainer *)container;

@property (nonatomic, readonly) NSUInteger numberOfGlyphs;
- (BOOL)isValidGlyphIndex:(NSUInteger)glyphIndex;
- (NSUInteger)characterIndexForGlyphAtIndex:(NSUInteger)glyphIndex;
- (NSUInteger)glyphIndexForCharacterAtIndex:(NSUInteger)charIndex;
- (NSRange)glyphRangeForCharacterRange:(NSRange)charRange actualCharacterRange:(NSRangePointer)actualCharRange;
- (NSRange)characterRangeForGlyphRange:(NSRange)glyphRange actualGlyphRange:(NSRangePointer)actualGlyphRange;
- (NSUInteger)firstUnlaidCharacterIndex;
- (NSUInteger)firstUnlaidGlyphIndex;

- (nullable NSTextContainer *)textContainerForGlyphAtIndex:(NSUInteger)glyphIndex effectiveRange:(NSRangePointer)effectiveRange;
- (nullable NSTextContainer *)textContainerForGlyphAtIndex:(NSUInteger)glyphIndex
                                   effectiveRange:(NSRangePointer)effectiveRange
                          withoutAdditionalLayout:(BOOL)flag;
- (CGRect)usedRectForTextContainer:(NSTextContainer *)container;
- (CGRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)glyphIndex effectiveRange:(NSRangePointer)effectiveRange;
- (CGRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)glyphIndex
                           effectiveRange:(NSRangePointer)effectiveRange
                  withoutAdditionalLayout:(BOOL)flag;
- (CGRect)lineFragmentUsedRectForGlyphAtIndex:(NSUInteger)glyphIndex effectiveRange:(NSRangePointer)effectiveRange;
- (CGRect)lineFragmentUsedRectForGlyphAtIndex:(NSUInteger)glyphIndex
                               effectiveRange:(NSRangePointer)effectiveRange
                      withoutAdditionalLayout:(BOOL)flag;
@property (nonatomic, readonly) CGRect extraLineFragmentRect;
@property (nonatomic, readonly) CGRect extraLineFragmentUsedRect;
@property(nonatomic, readonly, nullable) NSTextContainer *extraLineFragmentTextContainer;
- (CGPoint)locationForGlyphAtIndex:(NSUInteger)glyphIndex;
- (NSRange)truncatedGlyphRangeInLineFragmentForGlyphAtIndex:(NSUInteger)glyphIndex;

- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)container;
- (CGRect)boundingRectForGlyphRange:(NSRange)glyphRange inTextContainer:(NSTextContainer *)container;
- (NSRange)glyphRangeForBoundingRect:(CGRect)bounds inTextContainer:(NSTextContainer *)container;
- (NSRange)glyphRangeForBoundingRectWithoutAdditionalLayout:(CGRect)bounds inTextContainer:(NSTextContainer *)container;
- (NSUInteger)glyphIndexForPoint:(CGPoint)point
                  inTextContainer:(NSTextContainer *)container
    fractionOfDistanceThroughGlyph:(nullable CGFloat *)partialFraction;
- (NSUInteger)glyphIndexForPoint:(CGPoint)point inTextContainer:(NSTextContainer *)container;
- (CGFloat)fractionOfDistanceThroughGlyphForPoint:(CGPoint)point inTextContainer:(NSTextContainer *)container;
- (NSUInteger)characterIndexForPoint:(CGPoint)point
                             inTextContainer:(NSTextContainer *)container
    fractionOfDistanceBetweenInsertionPoints:(nullable CGFloat *)partialFraction;
- (void)enumerateLineFragmentsForGlyphRange:(NSRange)glyphRange
                                 usingBlock:(void (^)(CGRect rect, CGRect usedRect, NSTextContainer *textContainer,
                                                      NSRange glyphRange, BOOL *stop))block;
- (void)enumerateEnclosingRectsForGlyphRange:(NSRange)glyphRange
                    withinSelectedGlyphRange:(NSRange)selectedRange
                             inTextContainer:(NSTextContainer *)textContainer
                                  usingBlock:(void (^)(CGRect rect, BOOL *stop))block;

- (void)drawBackgroundForGlyphRange:(NSRange)glyphsToShow atPoint:(CGPoint)origin;
- (void)drawGlyphsForGlyphRange:(NSRange)glyphsToShow atPoint:(CGPoint)origin;
@end

@protocol NSTextStorageDelegate <NSObject>
@optional
- (void)textStorage:(NSTextStorage *)textStorage
    willProcessEditing:(NSTextStorageEditActions)editedMask
                 range:(NSRange)editedRange
        changeInLength:(NSInteger)delta;
- (void)textStorage:(NSTextStorage *)textStorage
    didProcessEditing:(NSTextStorageEditActions)editedMask
                range:(NSRange)editedRange
       changeInLength:(NSInteger)delta;
@end

// What hears of every edit of a text storage: the content storage of TextKit 2.
@protocol NSTextStorageObserving <NSObject>
@property (nonatomic, strong, nullable) NSTextStorage *textStorage;
- (void)processEditingForTextStorage:(NSTextStorage *)textStorage edited:(NSTextStorageEditActions)editMask range:(NSRange)newCharRange
                      changeInLength:(NSInteger)delta invalidatedRange:(NSRange)invalidatedCharRange
    NS_SWIFT_NAME(processEditing(for:edited:range:changeInLength:invalidatedRange:));
- (void)performEditingTransactionForTextStorage:(NSTextStorage *)textStorage usingBlock:(void (NS_NOESCAPE ^)(void))transaction
    NS_SWIFT_NAME(performEditingTransaction(for:using:));
@end
@interface NSTextStorage : NSMutableAttributedString <NSSecureCoding>
@property (nonatomic, readonly, copy) NSArray<NSLayoutManager *> *layoutManagers;
- (void)addLayoutManager:(NSLayoutManager *)aLayoutManager;
- (void)removeLayoutManager:(NSLayoutManager *)aLayoutManager;
@property (nonatomic, readonly) NSTextStorageEditActions editedMask;
@property (nonatomic, readonly) NSRange editedRange;
@property (nonatomic, readonly) NSInteger changeInLength;
@property (nonatomic, weak, nullable) id<NSTextStorageDelegate> delegate;
- (void)edited:(NSTextStorageEditActions)editedMask range:(NSRange)editedRange changeInLength:(NSInteger)delta;
- (void)processEditing;
@property (nonatomic, readonly) BOOL fixesAttributesLazily;
- (void)invalidateAttributesInRange:(NSRange)range;
- (void)ensureAttributesAreFixedInRange:(NSRange)range;
@property (nonatomic, weak, nullable) id<NSTextStorageObserving> textStorageObserver;
@end
@interface NSMutableAttributedString (NSMutableAttributedStringKitAdditions)
- (void)fixAttributesInRange:(NSRange)range;
@end
UIKIT_EXTERN NSNotificationName const NSTextStorageWillProcessEditingNotification
    NS_SWIFT_NAME(NSTextStorage.willProcessEditingNotification);
UIKIT_EXTERN NSNotificationName const NSTextStorageDidProcessEditingNotification NS_SWIFT_NAME(NSTextStorage.didProcessEditingNotification);
NS_ASSUME_NONNULL_END
#endif
