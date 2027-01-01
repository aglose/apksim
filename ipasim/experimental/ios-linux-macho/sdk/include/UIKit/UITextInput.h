#ifndef APX_UITEXTINPUT_H
#define APX_UITEXTINPUT_H
#import <UIKit/UITextInputTraits.h>
#import <UIKit/UIResponder.h>
#import <UIKit/UIView.h>
#import <UIKit/NSText.h>
NS_ASSUME_NONNULL_BEGIN
@class NSAdaptiveImageGlyph;
@class UIMenu, UIMenuElement;
NS_SWIFT_UI_ACTOR
@protocol UIKeyInput <UITextInputTraits>
@property (nonatomic, readonly) BOOL hasText;
- (void)insertText:(NSString *)text;
- (void)deleteBackward;
@end
typedef NS_ENUM(NSInteger, UITextStorageDirection) { UITextStorageDirectionForward = 0, UITextStorageDirectionBackward };
typedef NS_ENUM(NSInteger, UITextLayoutDirection) {
  UITextLayoutDirectionRight = 2, UITextLayoutDirectionLeft, UITextLayoutDirectionUp, UITextLayoutDirectionDown,
};
typedef NSInteger UITextDirection NS_TYPED_EXTENSIBLE_ENUM;
typedef NSWritingDirection UITextWritingDirection;  // the names before iOS 9
#define UITextWritingDirectionNatural NSWritingDirectionNatural
#define UITextWritingDirectionLeftToRight NSWritingDirectionLeftToRight
#define UITextWritingDirectionRightToLeft NSWritingDirectionRightToLeft
typedef NS_ENUM(NSInteger, UITextGranularity) {
  UITextGranularityCharacter, UITextGranularityWord, UITextGranularitySentence, UITextGranularityParagraph,
  UITextGranularityLine, UITextGranularityDocument,
};
NS_SWIFT_UI_ACTOR
@interface UITextPosition : NSObject
@end
NS_SWIFT_UI_ACTOR
@interface UITextRange : NSObject
@property (nonatomic, readonly, getter=isEmpty) BOOL empty;
@property (nonatomic, readonly) UITextPosition *start;
@property (nonatomic, readonly) UITextPosition *end;
@end
NS_SWIFT_UI_ACTOR
@interface UITextSelectionRect : NSObject
@property (nonatomic, readonly) CGRect rect;
@property (nonatomic, readonly) NSWritingDirection writingDirection;
@property (nonatomic, readonly) BOOL containsStart;
@property (nonatomic, readonly) BOOL containsEnd;
@property (nonatomic, readonly) BOOL isVertical;
@end
@class UITextInputStringTokenizer;
@protocol UITextInput, UITextInputTokenizer;
NS_SWIFT_UI_ACTOR
@protocol UITextInputDelegate <NSObject>
- (void)selectionWillChange:(nullable id<UITextInput>)textInput;
- (void)selectionDidChange:(nullable id<UITextInput>)textInput;
- (void)textWillChange:(nullable id<UITextInput>)textInput;
- (void)textDidChange:(nullable id<UITextInput>)textInput;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextInputTokenizer <NSObject>
- (nullable UITextRange *)rangeEnclosingPosition:(UITextPosition *)position withGranularity:(UITextGranularity)granularity
                            inDirection:(UITextDirection)direction;
- (BOOL)isPosition:(UITextPosition *)position atBoundary:(UITextGranularity)granularity
       inDirection:(UITextDirection)direction;
- (nullable UITextPosition *)positionFromPosition:(UITextPosition *)position toBoundary:(UITextGranularity)granularity
                             inDirection:(UITextDirection)direction;
- (BOOL)isPosition:(UITextPosition *)position withinTextUnit:(UITextGranularity)granularity
       inDirection:(UITextDirection)direction;
@end
NS_SWIFT_UI_ACTOR
@interface UITextInputStringTokenizer : NSObject <UITextInputTokenizer>
- (instancetype)initWithTextInput:(UIResponder<UITextInput> *)textInput;
@end
// What somebody said; the control server's command "dictate" says something.
NS_SWIFT_UI_ACTOR
@interface UIDictationPhrase : NSObject
@property(nonatomic, readonly) NSString *text;
@property(nonatomic, readonly, nullable) NSArray<NSString *> *alternativeInterpretations;
@end
@class UIInputSuggestion;
NS_SWIFT_UI_ACTOR
@protocol UITextInput <UIKeyInput>
- (nullable NSString *)textInRange:(UITextRange *)range;
- (void)replaceRange:(UITextRange *)range withText:(NSString *)text;
@property(readwrite, copy, nullable) UITextRange *selectedTextRange;
@property(nonatomic, readonly, nullable) UITextRange *markedTextRange;
@property(nonatomic, copy, nullable) NSDictionary<NSAttributedStringKey, id> *markedTextStyle;
- (void)setMarkedText:(nullable NSString *)markedText selectedRange:(NSRange)selectedRange;
- (void)unmarkText;
@property (nonatomic, readonly) UITextPosition *beginningOfDocument;
@property (nonatomic, readonly) UITextPosition *endOfDocument;
- (nullable UITextRange *)textRangeFromPosition:(UITextPosition *)fromPosition toPosition:(UITextPosition *)toPosition;
- (nullable UITextPosition *)positionFromPosition:(UITextPosition *)position offset:(NSInteger)offset;
- (nullable UITextPosition *)positionFromPosition:(UITextPosition *)position inDirection:(UITextLayoutDirection)direction
                                  offset:(NSInteger)offset;
- (NSComparisonResult)comparePosition:(UITextPosition *)position toPosition:(UITextPosition *)other;
- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)toPosition;
@property (nonatomic, weak, nullable) id<UITextInputDelegate> inputDelegate;
@property (nonatomic, readonly) id<UITextInputTokenizer> tokenizer;
- (CGRect)firstRectForRange:(UITextRange *)range;
- (CGRect)caretRectForPosition:(UITextPosition *)position;
- (NSArray<UITextSelectionRect *> *)selectionRectsForRange:(UITextRange *)range;
- (nullable UITextPosition *)closestPositionToPoint:(CGPoint)point;
- (nullable UITextPosition *)closestPositionToPoint:(CGPoint)point withinRange:(UITextRange *)range;
- (nullable UITextRange *)characterRangeAtPoint:(CGPoint)point;
- (nullable UITextPosition *)positionWithinRange:(UITextRange *)range farthestInDirection:(UITextLayoutDirection)direction;
- (nullable UITextRange *)characterRangeByExtendingPosition:(UITextPosition *)position
                                       inDirection:(UITextLayoutDirection)direction;
- (NSWritingDirection)baseWritingDirectionForPosition:(UITextPosition *)position
                                          inDirection:(UITextStorageDirection)direction;
- (void)setBaseWritingDirection:(NSWritingDirection)writingDirection forRange:(UITextRange *)range;
@optional
- (nullable UIMenu *)editMenuForTextRange:(UITextRange *)textRange suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions
    NS_SWIFT_NAME(editMenu(for:suggestedActions:));
- (BOOL)shouldChangeTextInRange:(UITextRange *)range replacementText:(NSString *)text;
- (nullable NSDictionary<NSAttributedStringKey, id> *)textStylingAtPosition:(UITextPosition *)position
                                                       inDirection:(UITextStorageDirection)direction;
- (nullable UITextPosition *)positionWithinRange:(UITextRange *)range atCharacterOffset:(NSInteger)offset;
- (NSInteger)characterOffsetOfPosition:(UITextPosition *)position withinRange:(UITextRange *)range;
@property (nonatomic, readonly) __kindof UIView *textInputView;
@property (nonatomic) UITextStorageDirection selectionAffinity;
- (void)beginFloatingCursorAtPoint:(CGPoint)point;
- (void)updateFloatingCursorAtPoint:(CGPoint)point;
- (void)endFloatingCursor;
- (void)insertInputSuggestion:(UIInputSuggestion *)inputSuggestion NS_SWIFT_NAME(insert(_:));
- (void)insertDictationResult:(NSArray<UIDictationPhrase *> *)dictationResult;
- (void)dictationRecordingDidEnd;
- (void)dictationRecognitionFailed;
@property (nonatomic, readonly) id insertDictationResultPlaceholder;
- (CGRect)frameForDictationResultPlaceholder:(id)placeholder;
- (void)removeDictationResultPlaceholder:(id)placeholder willInsertResult:(BOOL)willInsertResult;
@property (nonatomic) BOOL supportsAdaptiveImageGlyph;
- (void)insertAdaptiveImageGlyph:(NSAdaptiveImageGlyph *)adaptiveImageGlyph replacementRange:(UITextRange *)replacementRange NS_SWIFT_NAME(insert(_:replacementRange:));
@end
NS_SWIFT_UI_ACTOR
@interface UITextInputAssistantItem : NSObject
@property (nonatomic) BOOL allowsHidingShortcuts;
@property (nonatomic, copy) NSArray *leadingBarButtonGroups;
@property (nonatomic, copy) NSArray *trailingBarButtonGroups;
@end
typedef NS_ENUM(NSInteger, UITextItemInteraction) {
  UITextItemInteractionInvokeDefaultAction, UITextItemInteractionPresentActions, UITextItemInteractionPreview,
};
@protocol UITextDraggable, UITextDroppable, UIEditMenuInteractionAnimating;
NS_ASSUME_NONNULL_END
#endif
