// TextKit 2: a content manager with the elements of a text, its layout managers, and the fragments these make of them.
#ifndef APX_NSTEXTLAYOUTMANAGER_H
#define APX_NSTEXTLAYOUTMANAGER_H
#import <UIKit/NSTextStorage.h>
#import <UIKit/NSTextAttachment.h>
#import <UIKit/NSTextList.h>
NS_ASSUME_NONNULL_BEGIN
@class NSTextContentManager, NSTextContentStorage, NSTextElement, NSTextParagraph, NSTextLayoutManager, NSTextLayoutFragment,
    NSTextLineFragment, NSTextSelection, NSTextSelectionNavigation, NSTextViewportLayoutController, UIImage, UIView;

// ---- Places ----
@protocol NSTextLocation <NSObject>
- (NSComparisonResult)compare:(id<NSTextLocation>)location;
@end
@interface NSTextRange : NSObject
- (nullable instancetype)initWithLocation:(id<NSTextLocation>)location endLocation:(nullable id<NSTextLocation>)endLocation
    NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(location:end:));
- (instancetype)initWithLocation:(id<NSTextLocation>)location;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (readonly, getter=isEmpty) BOOL empty;
@property (strong, readonly) id<NSTextLocation> location;
@property (strong, readonly) id<NSTextLocation> endLocation;
- (BOOL)isEqualToTextRange:(NSTextRange *)textRange;
- (BOOL)containsLocation:(id<NSTextLocation>)location NS_SWIFT_NAME(contains(_:));
- (BOOL)containsRange:(NSTextRange *)textRange NS_SWIFT_NAME(contains(_:));
- (BOOL)intersectsWithTextRange:(NSTextRange *)textRange NS_SWIFT_NAME(intersects(_:));
- (nullable instancetype)textRangeByIntersectingWithTextRange:(NSTextRange *)textRange NS_SWIFT_NAME(intersection(_:));
- (instancetype)textRangeByFormingUnionWithTextRange:(NSTextRange *)textRange NS_SWIFT_NAME(union(_:));
@end

// ---- Elements ----
@interface NSTextElement : NSObject
- (instancetype)initWithTextContentManager:(nullable NSTextContentManager *)textContentManager NS_DESIGNATED_INITIALIZER;
@property (nullable, weak) NSTextContentManager *textContentManager;
@property (nullable, strong) NSTextRange *elementRange;
@property (copy, readonly) NSArray<__kindof NSTextElement *> *childElements;
@property (nullable, weak, readonly) NSTextElement *parentElement NS_SWIFT_NAME(parent);
@property (readonly) BOOL isRepresentedElement;
@end
@interface NSTextParagraph : NSTextElement
- (instancetype)initWithAttributedString:(nullable NSAttributedString *)attributedString NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithTextContentManager:(nullable NSTextContentManager *)textContentManager NS_UNAVAILABLE;
@property (strong, readonly) NSAttributedString *attributedString;
@property (nullable, strong, readonly) NSTextRange *paragraphContentRange;
@property (nullable, strong, readonly) NSTextRange *paragraphSeparatorRange;
@end
@interface NSTextListElement : NSTextParagraph
- (instancetype)initWithParentElement:(nullable NSTextListElement *)parent textList:(NSTextList *)textList
                             contents:(nullable NSAttributedString *)contents
                     markerAttributes:(nullable NSDictionary<NSAttributedStringKey, id> *)markerAttributes
                        childElements:(nullable NSArray<NSTextListElement *> *)children NS_DESIGNATED_INITIALIZER
    NS_SWIFT_NAME(init(parent:textList:contents:markerAttributes:children:));
+ (instancetype)textListElementWithContents:(NSAttributedString *)contents
                           markerAttributes:(nullable NSDictionary<NSAttributedStringKey, id> *)markerAttributes
                                   textList:(NSTextList *)textList
                              childElements:(nullable NSArray<NSTextListElement *> *)children
    NS_SWIFT_NAME(init(contents:markerAttributes:textList:children:));
+ (nullable instancetype)textListElementWithChildElements:(NSArray<NSTextListElement *> *)children textList:(NSTextList *)textList
                                             nestingLevel:(NSInteger)nestingLevel
    NS_SWIFT_NAME(init(children:textList:nestingLevel:));
- (instancetype)initWithAttributedString:(nullable NSAttributedString *)attributedString NS_UNAVAILABLE;
@property (strong, readonly) NSTextList *textList;
@property (nullable, strong, readonly) NSAttributedString *contents;
@property (nullable, strong, readonly) NSDictionary<NSAttributedStringKey, id> *markerAttributes;
@property (strong, readonly) NSAttributedString *attributedString;
@property (copy, readonly) NSArray<NSTextListElement *> *childElements;
@property (nullable, weak, readonly) NSTextListElement *parentElement NS_SWIFT_NAME(parent);
@end

// ---- Content ----
typedef NS_OPTIONS(NSUInteger, NSTextContentManagerEnumerationOptions) {
  NSTextContentManagerEnumerationOptionsNone = 0,
  NSTextContentManagerEnumerationOptionsReverse = 1 << 0,
} NS_SWIFT_NAME(NSTextContentManager.EnumerationOptions);
@protocol NSTextElementProvider <NSObject>
@property (strong, readonly) NSTextRange *documentRange;
- (nullable id<NSTextLocation>)enumerateTextElementsFromLocation:(nullable id<NSTextLocation>)textLocation
                                                         options:(NSTextContentManagerEnumerationOptions)options
                                                      usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextElement *element))block
    NS_SWIFT_NAME(enumerateTextElements(from:options:using:));
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(nullable NSArray<NSTextElement *> *)textElements
    NS_SWIFT_NAME(replaceContents(in:with:));
- (void)synchronizeToBackingStore:(nullable void (^)(NSError *_Nullable error))completionHandler;
@optional
- (nullable id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset
    NS_SWIFT_NAME(location(_:offsetBy:));
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to NS_SWIFT_NAME(offset(from:to:));
- (nullable NSTextRange *)adjustedRangeFromRange:(NSTextRange *)textRange forEditingTextSelection:(BOOL)forEditingTextSelection
    NS_SWIFT_NAME(adjustedRange(from:forEditingTextSelection:));
@end
@protocol NSTextContentManagerDelegate <NSObject>
@optional
- (nullable NSTextElement *)textContentManager:(NSTextContentManager *)textContentManager
                         textElementAtLocation:(id<NSTextLocation>)location NS_SWIFT_NAME(textContentManager(_:textElementAt:));
- (BOOL)textContentManager:(NSTextContentManager *)textContentManager shouldEnumerateTextElement:(NSTextElement *)textElement
                   options:(NSTextContentManagerEnumerationOptions)options
    NS_SWIFT_NAME(textContentManager(_:shouldEnumerate:options:));
@end
@interface NSTextContentManager : NSObject <NSTextElementProvider, NSSecureCoding>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property (nullable, weak) id<NSTextContentManagerDelegate> delegate;
@property (readonly, copy) NSArray<NSTextLayoutManager *> *textLayoutManagers;
- (void)addTextLayoutManager:(NSTextLayoutManager *)textLayoutManager;
- (void)removeTextLayoutManager:(NSTextLayoutManager *)textLayoutManager;
@property (nullable, strong) NSTextLayoutManager *primaryTextLayoutManager;
- (void)synchronizeTextLayoutManagers:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (NSArray<NSTextElement *> *)textElementsForRange:(NSTextRange *)range NS_SWIFT_NAME(textElements(for:));
@property (readonly) BOOL hasEditingTransaction;
- (void)performEditingTransactionUsingBlock:(void (NS_NOESCAPE ^)(void))transaction NS_SWIFT_NAME(performEditingTransaction(_:));
- (void)recordEditActionInRange:(NSTextRange *)originalTextRange newTextRange:(NSTextRange *)newTextRange
    NS_SWIFT_NAME(recordEditAction(in:newTextRange:));
@property BOOL automaticallySynchronizesTextLayoutManagers;
@property BOOL automaticallySynchronizesToBackingStore;
@end
@protocol NSTextContentStorageDelegate <NSTextContentManagerDelegate>
@optional
- (nullable NSTextParagraph *)textContentStorage:(NSTextContentStorage *)textContentStorage textParagraphWithRange:(NSRange)range
    NS_SWIFT_NAME(textContentStorage(_:textParagraphWith:));
@end
@interface NSTextContentStorage : NSTextContentManager <NSTextStorageObserving>
@property (nullable, weak) id<NSTextContentStorageDelegate> delegate;
@property (nullable, copy) NSAttributedString *attributedString;
@property BOOL includesTextListMarkers;
- (nullable NSAttributedString *)attributedStringForTextElement:(NSTextElement *)textElement NS_SWIFT_NAME(attributedString(for:));
- (nullable NSTextElement *)textElementForAttributedString:(NSAttributedString *)attributedString NS_SWIFT_NAME(textElement(for:));
- (nullable id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset
    NS_SWIFT_NAME(location(_:offsetBy:));
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to NS_SWIFT_NAME(offset(from:to:));
- (nullable NSTextRange *)adjustedRangeFromRange:(NSTextRange *)textRange forEditingTextSelection:(BOOL)forEditingTextSelection
    NS_SWIFT_NAME(adjustedRange(from:forEditingTextSelection:));
@end
UIKIT_EXTERN NSNotificationName const NSTextContentStorageUnsupportedAttributeAddedNotification
    NS_SWIFT_NAME(NSTextContentStorage.unsupportedAttributeAddedNotification);

// ---- Fragments ----
@interface NSTextLineFragment : NSObject <NSSecureCoding>
- (instancetype)initWithAttributedString:(NSAttributedString *)attributedString range:(NSRange)range NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)aDecoder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithString:(NSString *)string attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes range:(NSRange)range;
- (instancetype)init NS_UNAVAILABLE;
@property (strong, readonly) NSAttributedString *attributedString;
@property (readonly) NSRange characterRange;
@property (readonly) CGRect typographicBounds;
@property (readonly) CGPoint glyphOrigin;
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context NS_SWIFT_NAME(draw(at:in:));
- (CGPoint)locationForCharacterAtIndex:(NSInteger)index;
- (NSInteger)characterIndexForPoint:(CGPoint)point;
- (CGFloat)fractionOfDistanceThroughGlyphForPoint:(CGPoint)point;
@end
typedef NS_OPTIONS(NSUInteger, NSTextLayoutFragmentEnumerationOptions) {
  NSTextLayoutFragmentEnumerationOptionsNone = 0,
  NSTextLayoutFragmentEnumerationOptionsReverse = 1 << 0,
  NSTextLayoutFragmentEnumerationOptionsEstimatesSize = 1 << 1,
  NSTextLayoutFragmentEnumerationOptionsEnsuresLayout = 1 << 2,
  NSTextLayoutFragmentEnumerationOptionsEnsuresExtraLineFragment = 1 << 3,
} NS_SWIFT_NAME(NSTextLayoutFragment.EnumerationOptions);
typedef NS_ENUM(NSUInteger, NSTextLayoutFragmentState) {
  NSTextLayoutFragmentStateNone, NSTextLayoutFragmentStateEstimatedUsageBounds, NSTextLayoutFragmentStateCalculatedUsageBounds,
  NSTextLayoutFragmentStateLayoutAvailable,
} NS_SWIFT_NAME(NSTextLayoutFragment.State);
@class NSTextAttachmentViewProvider;
@interface NSTextLayoutFragment : NSObject <NSSecureCoding>
- (instancetype)initWithTextElement:(NSTextElement *)textElement range:(nullable NSTextRange *)rangeInElement NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nullable, weak, readonly) NSTextLayoutManager *textLayoutManager;
@property (nullable, weak, readonly) NSTextElement *textElement;
@property (strong, readonly) NSTextRange *rangeInElement;
@property (copy, readonly) NSArray<NSTextLineFragment *> *textLineFragments;
- (nullable NSTextLineFragment *)textLineFragmentForVerticalOffset:(CGFloat)verticalOffset requiresExactMatch:(BOOL)requiresExactMatch;
- (nullable NSTextLineFragment *)textLineFragmentForTextLocation:(id<NSTextLocation>)textLocation
                                              isUpstreamAffinity:(BOOL)isUpstreamAffinity
    NS_SWIFT_NAME(textLineFragment(for:isUpstreamAffinity:));
@property (nullable, strong) NSOperationQueue *layoutQueue;
@property (readonly) NSTextLayoutFragmentState state;
- (void)invalidateLayout;
@property (readonly) CGRect layoutFragmentFrame;
@property (readonly) CGRect renderingSurfaceBounds;
@property (readonly) CGFloat leadingPadding, trailingPadding, topMargin, bottomMargin;
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context NS_SWIFT_NAME(draw(at:in:));
@property (copy, readonly) NSArray<NSTextAttachmentViewProvider *> *textAttachmentViewProviders;
- (CGRect)frameForTextAttachmentAtLocation:(id<NSTextLocation>)location NS_SWIFT_NAME(frameForTextAttachment(at:));
@end

// ---- Selections ----
typedef NS_ENUM(NSInteger, NSTextSelectionGranularity) {
  NSTextSelectionGranularityCharacter, NSTextSelectionGranularityWord, NSTextSelectionGranularityParagraph,
  NSTextSelectionGranularityLine, NSTextSelectionGranularitySentence,
} NS_SWIFT_NAME(NSTextSelection.Granularity);
typedef NS_ENUM(NSInteger, NSTextSelectionAffinity) {
  NSTextSelectionAffinityUpstream, NSTextSelectionAffinityDownstream,
} NS_SWIFT_NAME(NSTextSelection.Affinity);
@interface NSTextSelection : NSObject <NSSecureCoding>
- (instancetype)initWithRanges:(NSArray<NSTextRange *> *)textRanges affinity:(NSTextSelectionAffinity)affinity
                   granularity:(NSTextSelectionGranularity)granularity NS_DESIGNATED_INITIALIZER
    NS_SWIFT_NAME(init(_:affinity:granularity:));
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithRange:(NSTextRange *)range affinity:(NSTextSelectionAffinity)affinity
                  granularity:(NSTextSelectionGranularity)granularity;
- (instancetype)initWithLocation:(id<NSTextLocation>)location affinity:(NSTextSelectionAffinity)affinity
    NS_SWIFT_NAME(init(_:affinity:));
- (instancetype)init NS_UNAVAILABLE;
@property (copy, readonly) NSArray<NSTextRange *> *textRanges;
@property (readonly) NSTextSelectionGranularity granularity;
@property (readonly) NSTextSelectionAffinity affinity;
@property (readonly, getter=isTransient) BOOL transient;
@property CGFloat anchorPositionOffset;
@property (getter=isLogical) BOOL logical;
@property (nullable, strong) id<NSTextLocation> secondarySelectionLocation;
@property (copy) NSDictionary<NSAttributedStringKey, id> *typingAttributes;
- (NSTextSelection *)textSelectionWithTextRanges:(NSArray<NSTextRange *> *)textRanges NS_SWIFT_NAME(textSelection(_:));
@end
typedef NS_ENUM(NSInteger, NSTextSelectionNavigationDirection) {
  NSTextSelectionNavigationDirectionForward, NSTextSelectionNavigationDirectionBackward, NSTextSelectionNavigationDirectionRight,
  NSTextSelectionNavigationDirectionLeft, NSTextSelectionNavigationDirectionUp, NSTextSelectionNavigationDirectionDown,
} NS_SWIFT_NAME(NSTextSelectionNavigation.Direction);
typedef NS_ENUM(NSInteger, NSTextSelectionNavigationDestination) {
  NSTextSelectionNavigationDestinationCharacter, NSTextSelectionNavigationDestinationWord, NSTextSelectionNavigationDestinationLine,
  NSTextSelectionNavigationDestinationSentence, NSTextSelectionNavigationDestinationParagraph,
  NSTextSelectionNavigationDestinationContainer, NSTextSelectionNavigationDestinationDocument,
} NS_SWIFT_NAME(NSTextSelectionNavigation.Destination);
typedef NS_OPTIONS(NSUInteger, NSTextSelectionNavigationModifier) {
  NSTextSelectionNavigationModifierExtend = 1 << 0, NSTextSelectionNavigationModifierVisual = 1 << 1,
  NSTextSelectionNavigationModifierMultiple = 1 << 2,
} NS_SWIFT_NAME(NSTextSelectionNavigation.Modifier);
typedef NS_ENUM(NSInteger, NSTextSelectionNavigationWritingDirection) {
  NSTextSelectionNavigationWritingDirectionLeftToRight, NSTextSelectionNavigationWritingDirectionRightToLeft,
} NS_SWIFT_NAME(NSTextSelectionNavigation.WritingDirection);
typedef NS_ENUM(NSInteger, NSTextSelectionNavigationLayoutOrientation) {
  NSTextSelectionNavigationLayoutOrientationHorizontal, NSTextSelectionNavigationLayoutOrientationVertical,
} NS_SWIFT_NAME(NSTextSelectionNavigation.LayoutOrientation);
@protocol NSTextSelectionDataSource <NSObject>
@property (strong, readonly) NSTextRange *documentRange;
- (void)enumerateSubstringsFromLocation:(id<NSTextLocation>)location options:(NSStringEnumerationOptions)options
                             usingBlock:(void (NS_NOESCAPE ^)(NSString *_Nullable substring, NSTextRange *substringRange,
                                                              NSTextRange *_Nullable enclosingRange, BOOL *stop))block
    NS_SWIFT_NAME(enumerateSubstrings(from:options:using:));
- (nullable NSTextRange *)textRangeForSelectionGranularity:(NSTextSelectionGranularity)selectionGranularity
                                         enclosingLocation:(id<NSTextLocation>)location NS_SWIFT_NAME(textRange(for:enclosing:));
- (nullable id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset
    NS_SWIFT_NAME(location(_:offsetBy:));
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to NS_SWIFT_NAME(offset(from:to:));
- (NSTextSelectionNavigationWritingDirection)baseWritingDirectionAtLocation:(id<NSTextLocation>)location
    NS_SWIFT_NAME(baseWritingDirection(at:));
- (void)enumerateCaretOffsetsInLineFragmentAtLocation:(id<NSTextLocation>)location
                                           usingBlock:(void (NS_NOESCAPE ^)(CGFloat caretOffset, id<NSTextLocation> location,
                                                                            BOOL leadingEdge, BOOL *stop))block
    NS_SWIFT_NAME(enumerateCaretOffsetsInLineFragment(at:using:));
- (nullable NSTextRange *)lineFragmentRangeForPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location
    NS_SWIFT_NAME(lineFragmentRange(for:inContainerAt:));
@optional
- (void)enumerateContainerBoundariesFromLocation:(id<NSTextLocation>)location reverse:(BOOL)reverse
                                      usingBlock:(void (NS_NOESCAPE ^)(id<NSTextLocation> location, BOOL *stop))block
    NS_SWIFT_NAME(enumerateContainerBoundaries(from:reverse:using:));
- (NSTextSelectionNavigationLayoutOrientation)textLayoutOrientationAtLocation:(id<NSTextLocation>)location
    NS_SWIFT_NAME(textLayoutOrientation(at:));
- (CGPoint)convertInteractionPoint:(CGPoint)point toContainerAtLocation:(id<NSTextLocation>)containerLocation
    NS_SWIFT_NAME(convertInteractionPoint(_:toContainerAt:));
@end
@interface NSTextSelectionNavigation : NSObject
- (instancetype)initWithDataSource:(id<NSTextSelectionDataSource>)dataSource NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nullable, weak, readonly) id<NSTextSelectionDataSource> textSelectionDataSource;
@property BOOL allowsNonContiguousRanges;
@property BOOL rotatesCoordinateSystemForLayoutOrientation;
- (void)flushLayoutCache;
- (nullable NSTextSelection *)destinationSelectionForTextSelection:(NSTextSelection *)textSelection
                                                         direction:(NSTextSelectionNavigationDirection)direction
                                                       destination:(NSTextSelectionNavigationDestination)destination
                                                         extending:(BOOL)extending confined:(BOOL)confined
    NS_SWIFT_NAME(destinationSelection(for:direction:destination:extending:confined:));
- (NSArray<NSTextSelection *> *)textSelectionsInteractingAtPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)containerLocation
                                                         anchors:(NSArray<NSTextSelection *> *)anchors
                                                       modifiers:(NSTextSelectionNavigationModifier)modifiers selecting:(BOOL)selecting
                                                          bounds:(CGRect)bounds
    NS_SWIFT_NAME(textSelections(interactingAt:inContainerAt:anchors:modifiers:selecting:bounds:));
- (NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)selectionGranularity
                                   enclosingTextSelection:(NSTextSelection *)textSelection NS_SWIFT_NAME(textSelection(for:enclosing:));
- (nullable NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)selectionGranularity
                                                    enclosingPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location
    NS_SWIFT_NAME(textSelection(for:enclosing:inContainerAt:));
- (nullable id<NSTextLocation>)resolvedInsertionLocationForTextSelection:(NSTextSelection *)textSelection
                                                        writingDirection:(NSTextSelectionNavigationWritingDirection)writingDirection
    NS_SWIFT_NAME(resolvedInsertionLocation(for:writingDirection:));
- (NSArray<NSTextRange *> *)deletionRangesForTextSelection:(NSTextSelection *)textSelection
                                                 direction:(NSTextSelectionNavigationDirection)direction
                                               destination:(NSTextSelectionNavigationDestination)destination
                                       allowsDecomposition:(BOOL)allowsDecomposition
    NS_SWIFT_NAME(deletionRanges(for:direction:destination:allowsDecomposition:));
@end

// ---- The viewport ----
@protocol NSTextViewportLayoutControllerDelegate <NSObject>
- (CGRect)viewportBoundsForTextViewportLayoutController:(NSTextViewportLayoutController *)textViewportLayoutController
    NS_SWIFT_NAME(viewportBounds(for:));
- (void)textViewportLayoutController:(NSTextViewportLayoutController *)textViewportLayoutController
    configureRenderingSurfaceForTextLayoutFragment:(NSTextLayoutFragment *)textLayoutFragment
    NS_SWIFT_NAME(textViewportLayoutController(_:configureRenderingSurfaceFor:));
@optional
- (void)textViewportLayoutControllerWillLayout:(NSTextViewportLayoutController *)textViewportLayoutController;
- (void)textViewportLayoutControllerDidLayout:(NSTextViewportLayoutController *)textViewportLayoutController;
- (void)textViewportLayoutControllerReceivedSetNeedsLayout:(NSTextViewportLayoutController *)textViewportLayoutController;
@end
@interface NSTextViewportLayoutController : NSObject
- (instancetype)initWithTextLayoutManager:(NSTextLayoutManager *)textLayoutManager NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nullable, weak) id<NSTextViewportLayoutControllerDelegate> delegate;
@property (nullable, weak, readonly) NSTextLayoutManager *textLayoutManager;
@property (readonly) CGRect viewportBounds;
@property (nullable, readonly) NSTextRange *viewportRange;
- (void)layoutViewport;
- (CGFloat)relocateViewportToTextLocation:(id<NSTextLocation>)textLocation NS_SWIFT_NAME(relocateViewport(to:));
- (void)adjustViewportByVerticalOffset:(CGFloat)verticalOffset;
@end

// ---- The layout manager ----
typedef NS_ENUM(NSInteger, NSTextLayoutManagerSegmentType) {
  NSTextLayoutManagerSegmentTypeStandard, NSTextLayoutManagerSegmentTypeSelection, NSTextLayoutManagerSegmentTypeHighlight,
} NS_SWIFT_NAME(NSTextLayoutManager.SegmentType);
typedef NS_OPTIONS(NSUInteger, NSTextLayoutManagerSegmentOptions) {
  NSTextLayoutManagerSegmentOptionsNone = 0,
  NSTextLayoutManagerSegmentOptionsRangeNotRequired = 1 << 0,
  NSTextLayoutManagerSegmentOptionsMiddleFragmentsExcluded = 1 << 1,
  NSTextLayoutManagerSegmentOptionsHeadSegmentExtended = 1 << 2,
  NSTextLayoutManagerSegmentOptionsTailSegmentExtended = 1 << 3,
  NSTextLayoutManagerSegmentOptionsUpstreamAffinity = 1 << 4,
} NS_SWIFT_NAME(NSTextLayoutManager.SegmentOptions);
@protocol NSTextLayoutManagerDelegate <NSObject>
@optional
- (NSTextLayoutFragment *)textLayoutManager:(NSTextLayoutManager *)textLayoutManager
              textLayoutFragmentForLocation:(id<NSTextLocation>)location inTextElement:(NSTextElement *)textElement
    NS_SWIFT_NAME(textLayoutManager(_:textLayoutFragmentFor:in:));
- (BOOL)textLayoutManager:(NSTextLayoutManager *)textLayoutManager
    shouldBreakLineBeforeLocation:(id<NSTextLocation>)location hyphenating:(BOOL)hyphenating
    NS_SWIFT_NAME(textLayoutManager(_:shouldBreakLineBefore:hyphenating:));
- (nullable NSDictionary<NSAttributedStringKey, id> *)textLayoutManager:(NSTextLayoutManager *)textLayoutManager
                                             renderingAttributesForLink:(id)link atLocation:(id<NSTextLocation>)location
                                                      defaultAttributes:(NSDictionary<NSAttributedStringKey, id> *)renderingAttributes
    NS_SWIFT_NAME(textLayoutManager(_:renderingAttributesForLink:at:defaultAttributes:));
@end
@interface NSTextLayoutManager : NSObject <NSSecureCoding, NSTextSelectionDataSource>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property (nullable, weak) id<NSTextLayoutManagerDelegate> delegate;
@property BOOL usesFontLeading;
@property BOOL limitsLayoutForSuspiciousContents;
@property BOOL usesHyphenation;
@property BOOL resolvesNaturalAlignmentWithBaseWritingDirection;
@property (nullable, weak, readonly) NSTextContentManager *textContentManager;
- (void)replaceTextContentManager:(NSTextContentManager *)textContentManager NS_SWIFT_NAME(replace(_:));
@property (nullable, strong) NSTextContainer *textContainer;
@property (readonly) CGRect usageBoundsForTextContainer;
@property (strong, readonly) NSTextViewportLayoutController *textViewportLayoutController;
@property (nullable, strong) NSOperationQueue *layoutQueue;
- (void)ensureLayoutForRange:(NSTextRange *)range NS_SWIFT_NAME(ensureLayout(for:));
- (void)ensureLayoutForBounds:(CGRect)bounds NS_SWIFT_NAME(ensureLayout(for:));
- (void)invalidateLayoutForRange:(NSTextRange *)range NS_SWIFT_NAME(invalidateLayout(for:));
- (nullable NSTextLayoutFragment *)textLayoutFragmentForPosition:(CGPoint)position NS_SWIFT_NAME(textLayoutFragment(for:));
- (nullable NSTextLayoutFragment *)textLayoutFragmentForLocation:(id<NSTextLocation>)location NS_SWIFT_NAME(textLayoutFragment(for:));
- (nullable id<NSTextLocation>)enumerateTextLayoutFragmentsFromLocation:(nullable id<NSTextLocation>)location
                                                                options:(NSTextLayoutFragmentEnumerationOptions)options
                                                             usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextLayoutFragment *layoutFragment))block
    NS_SWIFT_NAME(enumerateTextLayoutFragments(from:options:using:));
@property (strong) NSArray<NSTextSelection *> *textSelections;
@property (strong) NSTextSelectionNavigation *textSelectionNavigation;
- (void)enumerateRenderingAttributesFromLocation:(id<NSTextLocation>)location reverse:(BOOL)reverse
                                      usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextLayoutManager *textLayoutManager,
                                                                       NSDictionary<NSAttributedStringKey, id> *attributes,
                                                                       NSTextRange *textRange))block
    NS_SWIFT_NAME(enumerateRenderingAttributes(from:reverse:using:));
- (void)setRenderingAttributes:(NSDictionary<NSAttributedStringKey, id> *)renderingAttributes forTextRange:(NSTextRange *)textRange
    NS_SWIFT_NAME(setRenderingAttributes(_:for:));
- (void)addRenderingAttribute:(NSAttributedStringKey)renderingAttribute value:(nullable id)value forTextRange:(NSTextRange *)textRange
    NS_SWIFT_NAME(addRenderingAttribute(_:value:for:));
- (void)removeRenderingAttribute:(NSAttributedStringKey)renderingAttribute forTextRange:(NSTextRange *)textRange
    NS_SWIFT_NAME(removeRenderingAttribute(_:for:));
- (void)invalidateRenderingAttributesForTextRange:(NSTextRange *)textRange NS_SWIFT_NAME(invalidateRenderingAttributes(for:));
@property (nullable, copy) void (^renderingAttributesValidator)(NSTextLayoutManager *textLayoutManager,
                                                                NSTextLayoutFragment *textLayoutFragment);
@property (class, readonly) NSDictionary<NSAttributedStringKey, id> *linkRenderingAttributes;
- (NSDictionary<NSAttributedStringKey, id> *)renderingAttributesForLink:(id)link atLocation:(id<NSTextLocation>)location
    NS_SWIFT_NAME(renderingAttributes(forLink:at:));
- (void)enumerateTextSegmentsInRange:(NSTextRange *)textRange type:(NSTextLayoutManagerSegmentType)type
                             options:(NSTextLayoutManagerSegmentOptions)options
                          usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextRange *_Nullable textSegmentRange, CGRect textSegmentFrame,
                                                           CGFloat baselinePosition, NSTextContainer *textContainer))block
    NS_SWIFT_NAME(enumerateTextSegments(in:type:options:using:));
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)textElements
    NS_SWIFT_NAME(replaceContents(in:with:));
- (void)replaceContentsInRange:(NSTextRange *)range withAttributedString:(NSAttributedString *)attributedString
    NS_SWIFT_NAME(replaceContents(in:with:));
@end

// ---- Attachments ----
@protocol NSTextAttachmentLayout <NSObject>
- (nullable UIImage *)imageForBounds:(CGRect)bounds attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes
                            location:(id<NSTextLocation>)location textContainer:(nullable NSTextContainer *)textContainer
    NS_SWIFT_NAME(image(for:attributes:location:textContainer:));
- (CGRect)attachmentBoundsForAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes location:(id<NSTextLocation>)location
                          textContainer:(nullable NSTextContainer *)textContainer proposedLineFragment:(CGRect)proposedLineFragment
                               position:(CGPoint)position
    NS_SWIFT_NAME(attachmentBounds(for:location:textContainer:proposedLineFragment:position:));
- (nullable NSTextAttachmentViewProvider *)viewProviderForParentView:(nullable UIView *)parentView location:(id<NSTextLocation>)location
                                                       textContainer:(nullable NSTextContainer *)textContainer
    NS_SWIFT_NAME(viewProvider(for:location:textContainer:));
@end
@interface NSTextAttachment (NSTextAttachmentViews) <NSTextAttachmentLayout>
@property BOOL allowsTextAttachmentView;
@property (readonly) BOOL usesTextAttachmentView;
+ (nullable Class)textAttachmentViewProviderClassForFileType:(NSString *)fileType;
+ (void)registerTextAttachmentViewProviderClass:(Class)textAttachmentViewProviderClass forFileType:(NSString *)fileType
    NS_SWIFT_NAME(registerViewProviderClass(_:forFileType:));
@end
@interface NSTextAttachmentViewProvider : NSObject
- (instancetype)initWithTextAttachment:(NSTextAttachment *)textAttachment parentView:(nullable UIView *)parentView
                     textLayoutManager:(nullable NSTextLayoutManager *)textLayoutManager location:(id<NSTextLocation>)location
    NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nullable, weak, readonly) NSTextAttachment *textAttachment;
@property (nullable, weak, readonly) NSTextLayoutManager *textLayoutManager;
@property (strong, readonly) id<NSTextLocation> location;
@property (nullable, strong) UIView *view;
- (void)loadView;
@property BOOL tracksTextAttachmentViewBounds;
- (CGRect)attachmentBoundsForAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes location:(id<NSTextLocation>)location
                          textContainer:(nullable NSTextContainer *)textContainer proposedLineFragment:(CGRect)proposedLineFragment
                               position:(CGPoint)position
    NS_SWIFT_NAME(attachmentBounds(for:location:textContainer:proposedLineFragment:position:));
@end
NS_ASSUME_NONNULL_END
#endif
