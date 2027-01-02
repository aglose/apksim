// Handwriting, text interactions, placeholders and the spelling checker: there for apps that name them. What each does here: UITextAids.m.
#import <Foundation/Foundation.h>
#import <UIKit/UITextInput.h>
#import <UIKit/UIView.h>
@class UIGestureRecognizer, UIScribbleInteraction, UIIndirectScribbleInteraction, UITextInteraction;
NS_ASSUME_NONNULL_BEGIN
@protocol UIScribbleInteractionDelegate <NSObject>
@optional
- (BOOL)scribbleInteraction:(UIScribbleInteraction *)interaction shouldBeginAtLocation:(CGPoint)location;
- (BOOL)scribbleInteractionShouldDelayFocus:(UIScribbleInteraction *)interaction;
- (void)scribbleInteractionWillBeginWriting:(UIScribbleInteraction *)interaction;
- (void)scribbleInteractionDidFinishWriting:(UIScribbleInteraction *)interaction;
@end
@interface UIScribbleInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(id<UIScribbleInteractionDelegate>)delegate NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, weak, readonly, nullable) id<UIScribbleInteractionDelegate> delegate;
@property(nonatomic, readonly, getter=isHandlingWriting) BOOL handlingWriting;
@property(class, nonatomic, readonly, getter=isPencilInputExpected) BOOL pencilInputExpected;
@end

typedef id<NSCopying, NSObject> UIScribbleElementIdentifier;
@protocol UIIndirectScribbleInteractionDelegate <NSObject>
- (void)indirectScribbleInteraction:(UIIndirectScribbleInteraction *)interaction requestElementsInRect:(CGRect)rect completion:(void (^)(NSArray<UIScribbleElementIdentifier> *elements))completion;
- (BOOL)indirectScribbleInteraction:(UIIndirectScribbleInteraction *)interaction isElementFocused:(UIScribbleElementIdentifier)element;
- (CGRect)indirectScribbleInteraction:(UIIndirectScribbleInteraction *)interaction frameForElement:(UIScribbleElementIdentifier)element;
- (void)indirectScribbleInteraction:(UIIndirectScribbleInteraction *)interaction focusElementIfNeeded:(UIScribbleElementIdentifier)element referencePoint:(CGPoint)point
                         completion:(void (^)(UIResponder<UITextInput> *_Nullable focusedInput))completion;
@optional
- (BOOL)indirectScribbleInteraction:(UIIndirectScribbleInteraction *)interaction shouldDelayFocusForElement:(UIScribbleElementIdentifier)element;
- (void)indirectScribbleInteraction:(UIIndirectScribbleInteraction *)interaction willBeginWritingInElement:(UIScribbleElementIdentifier)element;
- (void)indirectScribbleInteraction:(UIIndirectScribbleInteraction *)interaction didFinishWritingInElement:(UIScribbleElementIdentifier)element;
@end
@interface UIIndirectScribbleInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(id<UIIndirectScribbleInteractionDelegate>)delegate NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, weak, readonly, nullable) id<UIIndirectScribbleInteractionDelegate> delegate;
@property(nonatomic, readonly, getter=isHandlingWriting) BOOL handlingWriting;
@end

typedef NS_ENUM(NSInteger, UITextInteractionMode) { UITextInteractionModeEditable, UITextInteractionModeNonEditable };
@protocol UITextInteractionDelegate <NSObject>
@optional
- (BOOL)interactionShouldBegin:(UITextInteraction *)interaction atPoint:(CGPoint)point;
- (void)interactionWillBegin:(UITextInteraction *)interaction;
- (void)interactionDidEnd:(UITextInteraction *)interaction;
@end
@interface UITextInteraction : NSObject <UIInteraction>
+ (instancetype)textInteractionForMode:(UITextInteractionMode)mode;
@property(nonatomic, weak, nullable) id<UITextInteractionDelegate> delegate;
@property(nonatomic, weak, nullable) UIResponder<UITextInput> *textInput;
@property(nonatomic, readonly) UITextInteractionMode textInteractionMode;
@property(nonatomic, readonly) NSArray<UIGestureRecognizer *> *gesturesForFailureRequirements;
@end

@interface UITextPlaceholder : NSObject
@property(nonatomic, readonly) NSArray<UITextSelectionRect *> *rects;
@end

@interface UITextChecker : NSObject
- (NSRange)rangeOfMisspelledWordInString:(NSString *)stringToCheck range:(NSRange)range startingAt:(NSInteger)startingOffset wrap:(BOOL)wrapFlag language:(NSString *)language;
- (nullable NSArray<NSString *> *)guessesForWordRange:(NSRange)range inString:(NSString *)string language:(NSString *)language;
- (nullable NSArray<NSString *> *)completionsForPartialWordRange:(NSRange)range inString:(NSString *)string language:(NSString *)language;
- (void)ignoreWord:(NSString *)wordToIgnore;
@property(nonatomic, strong, nullable) NSArray<NSString *> *ignoredWords;
+ (void)learnWord:(NSString *)word;
+ (BOOL)hasLearnedWord:(NSString *)word;
+ (void)unlearnWord:(NSString *)word;
@property(class, nonatomic, readonly) NSArray<NSString *> *availableLanguages;
@end
NS_ASSUME_NONNULL_END
