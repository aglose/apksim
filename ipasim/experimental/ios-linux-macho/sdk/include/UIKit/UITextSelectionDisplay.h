// Carets, highlights and handles for text that an app lays out itself, the magnifier, and the caret of a drop.
#ifndef APX_UITEXTSELECTIONDISPLAY_H
#define APX_UITEXTSELECTIONDISPLAY_H
#import <UIKit/NSText.h>
#import <UIKit/UIInteraction.h>
#import <UIKit/UITextInput.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIBezierPath, UITextSelectionDisplayInteraction;
NS_SWIFT_UI_ACTOR
@protocol UITextCursorView <UICoordinateSpace>
@property (nonatomic, getter=isBlinking) BOOL blinking;
- (void)resetBlinkAnimation;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextSelectionHighlightView <UICoordinateSpace>
@property (nonatomic, strong) NSArray<UITextSelectionRect *> *selectionRects;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextSelectionHandleView <UICoordinateSpace>
@property (nonatomic, assign) NSDirectionalRectEdge direction;
@property (nonatomic, readonly, getter=isVertical) BOOL vertical;
@property (nonatomic, strong, nullable) UIBezierPath *customShape;
- (CGRect)preferredFrameForRect:(CGRect)rect;
@end
NS_SWIFT_UI_ACTOR
@interface UIStandardTextCursorView : UIView <UITextCursorView>
@end
NS_SWIFT_UI_ACTOR
@protocol UITextSelectionDisplayInteractionDelegate <NSObject>
@optional
- (nullable UIView *)selectionContainerViewBelowTextForSelectionDisplayInteraction:(UITextSelectionDisplayInteraction *)interaction;
@end
NS_SWIFT_UI_ACTOR
@interface UITextSelectionDisplayInteraction : NSObject <UIInteraction>
- (instancetype)initWithTextInput:(id<UITextInput>)textInput
                         delegate:(id<UITextSelectionDisplayInteractionDelegate>)delegate NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, getter=isActivated) BOOL activated;
@property (nonatomic, weak, readonly, nullable) id<UITextInput> textInput;
@property (nonatomic, weak, readonly, nullable) id<UITextSelectionDisplayInteractionDelegate> delegate;
@property (nonatomic, strong) UIView<UITextCursorView> *cursorView;
@property (nonatomic, strong) UIView<UITextSelectionHighlightView> *highlightView;
@property (nonatomic, strong) NSArray<UIView<UITextSelectionHandleView> *> *handleViews;
- (void)layoutManagedSubviews;
- (void)setNeedsSelectionUpdate;
@end
NS_SWIFT_UI_ACTOR
@interface UITextLoupeSession : NSObject
+ (nullable instancetype)beginLoupeSessionAtPoint:(CGPoint)point
                          fromSelectionWidgetView:(nullable UIView *)selectionWidget
                                           inView:(UIView *)interactionView NS_SWIFT_NAME(begin(at:fromSelectionWidgetView:in:));
- (void)moveToPoint:(CGPoint)point withCaretRect:(CGRect)caretRect trackingCaret:(BOOL)tracksCaret;
- (void)invalidate;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UITextCursorDropPositionAnimator : NSObject
- (instancetype)initWithTextCursorView:(UIView<UITextCursorView> *)cursorView
                             textInput:(UIView<UITextInput> *)textInput NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) UIView<UITextCursorView> *cursorView;
@property (nonatomic, readonly) UIView<UITextInput> *textInput;
- (void)setCursorVisible:(BOOL)visible animated:(BOOL)animated;
- (void)placeCursorAtPosition:(UITextPosition *)position animated:(BOOL)animated NS_SWIFT_NAME(placeCursor(at:animated:));
- (void)animateAlongsideChanges:(void (^_Nullable)(void))animation
                     completion:(void (^_Nullable)(void))completion NS_SWIFT_NAME(animate(alongsideChanges:completion:));
@end
NS_ASSUME_NONNULL_END
#endif
