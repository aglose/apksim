#ifndef APX_UIRESPONDER_H
#define APX_UIRESPONDER_H
#import <Foundation/Foundation.h>
#import <UIKit/UIEvent.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIPress, UIPressesEvent, UIInputViewController, UITextInputMode, UITextInputAssistantItem, UIKeyCommand, UIMenu;
@protocol UIMenuBuilder;

NS_SWIFT_UI_ACTOR
@protocol UIResponderStandardEditActions <NSObject>
@optional
- (void)cut:(nullable id)sender;
- (void)copy:(nullable id)sender;
- (void)paste:(nullable id)sender;
- (void)pasteAndMatchStyle:(nullable id)sender;
- (void)pasteAndGo:(nullable id)sender;
- (void)pasteAndSearch:(nullable id)sender;
- (void)select:(nullable id)sender;
- (void)selectAll:(nullable id)sender;
- (void)delete:(nullable id)sender;
- (void)makeTextWritingDirectionLeftToRight:(nullable id)sender;
- (void)makeTextWritingDirectionRightToLeft:(nullable id)sender;
- (void)toggleBoldface:(nullable id)sender;
- (void)toggleItalics:(nullable id)sender;
- (void)toggleUnderline:(nullable id)sender;
- (void)updateTextAttributesWithConversionHandler:
    (NSDictionary<NSString *, id> *(^)(NSDictionary<NSString *, id> *))conversionHandler;
- (void)find:(nullable id)sender;
- (void)findAndReplace:(nullable id)sender;
- (void)useSelectionForFind:(nullable id)sender;
- (void)findNext:(nullable id)sender;
- (void)findPrevious:(nullable id)sender;
- (void)print:(nullable id)sender NS_SWIFT_NAME(printContent(_:));
- (void)rename:(nullable id)sender;
- (void)duplicate:(nullable id)sender;
- (void)move:(nullable id)sender;
- (void)export:(nullable id)sender;
- (void)increaseSize:(nullable id)sender;
- (void)decreaseSize:(nullable id)sender;
@end

NS_SWIFT_UI_ACTOR
@interface UIResponder : NSObject <UIResponderStandardEditActions>
@property(nonatomic, readonly, nullable) UIResponder *nextResponder;
@property(nonatomic, readonly) BOOL canBecomeFirstResponder;
- (BOOL)becomeFirstResponder;
@property(nonatomic, readonly) BOOL canResignFirstResponder;
- (BOOL)resignFirstResponder;
@property(nonatomic, readonly) BOOL isFirstResponder;
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesEstimatedPropertiesUpdated:(NSSet<UITouch *> *)touches;
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(nullable UIPressesEvent *)event;
- (void)pressesChanged:(NSSet<UIPress *> *)presses withEvent:(nullable UIPressesEvent *)event;
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(nullable UIPressesEvent *)event;
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(nullable UIPressesEvent *)event;
- (void)motionBegan:(UIEventSubtype)motion withEvent:(nullable UIEvent *)event;
- (void)motionEnded:(UIEventSubtype)motion withEvent:(nullable UIEvent *)event;
- (void)motionCancelled:(UIEventSubtype)motion withEvent:(nullable UIEvent *)event;
- (void)remoteControlReceivedWithEvent:(nullable UIEvent *)event;
- (BOOL)canPerformAction:(SEL)action withSender:(nullable id)sender;
- (nullable id)targetForAction:(SEL)action withSender:(nullable id)sender;
- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)builder;
- (void)validateCommand:(id)command;
@property(nonatomic, readonly, nullable) NSUndoManager *undoManager;
@end

@interface UIResponder (UIResponderKeyCommands)
@property(nonatomic, readonly, nullable) NSArray<UIKeyCommand *> *keyCommands;
@end

@interface UIResponder (UIResponderInputViewAdditions)
@property(nonatomic, readonly, strong, nullable) __kindof UIView *inputView;
@property(nonatomic, readonly, strong, nullable) __kindof UIView *inputAccessoryView;
@property(nonatomic, readonly, strong) UITextInputAssistantItem *inputAssistantItem;
@property(nonatomic, readonly, strong, nullable) UIInputViewController *inputViewController;
@property(nonatomic, readonly, strong, nullable) UIInputViewController *inputAccessoryViewController;
@property(nonatomic, readonly, strong, nullable) UITextInputMode *textInputMode;
@property(nonatomic, readonly, strong, nullable) NSString *textInputContextIdentifier;
+ (void)clearTextInputContextIdentifier:(NSString *)identifier;
- (void)reloadInputViews;
@end

@interface UIResponder (ActivityContinuation)
@property(nonatomic, strong, nullable) NSUserActivity *userActivity;
- (void)updateUserActivityState:(NSUserActivity *)activity;
- (void)restoreUserActivityState:(NSUserActivity *)activity;
@end

UIKIT_EXTERN NSString *const UIKeyInputUpArrow NS_SWIFT_NAME(UIKeyCommand.inputUpArrow);
UIKIT_EXTERN NSString *const UIKeyInputDownArrow NS_SWIFT_NAME(UIKeyCommand.inputDownArrow);
UIKIT_EXTERN NSString *const UIKeyInputLeftArrow NS_SWIFT_NAME(UIKeyCommand.inputLeftArrow);
UIKIT_EXTERN NSString *const UIKeyInputRightArrow NS_SWIFT_NAME(UIKeyCommand.inputRightArrow);
UIKIT_EXTERN NSString *const UIKeyInputEscape NS_SWIFT_NAME(UIKeyCommand.inputEscape);
UIKIT_EXTERN NSString *const UIKeyInputPageUp NS_SWIFT_NAME(UIKeyCommand.inputPageUp);
UIKIT_EXTERN NSString *const UIKeyInputPageDown NS_SWIFT_NAME(UIKeyCommand.inputPageDown);
UIKIT_EXTERN NSString *const UIKeyInputHome NS_SWIFT_NAME(UIKeyCommand.inputHome);
UIKIT_EXTERN NSString *const UIKeyInputEnd NS_SWIFT_NAME(UIKeyCommand.inputEnd);
UIKIT_EXTERN NSString *const UIKeyInputDelete NS_SWIFT_NAME(UIKeyCommand.inputDelete);
UIKIT_EXTERN NSString *const UIKeyInputF1 NS_SWIFT_NAME(UIKeyCommand.f1);
UIKIT_EXTERN NSString *const UIKeyInputF2 NS_SWIFT_NAME(UIKeyCommand.f2);
UIKIT_EXTERN NSString *const UIKeyInputF3 NS_SWIFT_NAME(UIKeyCommand.f3);
UIKIT_EXTERN NSString *const UIKeyInputF4 NS_SWIFT_NAME(UIKeyCommand.f4);
UIKIT_EXTERN NSString *const UIKeyInputF5 NS_SWIFT_NAME(UIKeyCommand.f5);
UIKIT_EXTERN NSString *const UIKeyInputF6 NS_SWIFT_NAME(UIKeyCommand.f6);
UIKIT_EXTERN NSString *const UIKeyInputF7 NS_SWIFT_NAME(UIKeyCommand.f7);
UIKIT_EXTERN NSString *const UIKeyInputF8 NS_SWIFT_NAME(UIKeyCommand.f8);
UIKIT_EXTERN NSString *const UIKeyInputF9 NS_SWIFT_NAME(UIKeyCommand.f9);
UIKIT_EXTERN NSString *const UIKeyInputF10 NS_SWIFT_NAME(UIKeyCommand.f10);
UIKIT_EXTERN NSString *const UIKeyInputF11 NS_SWIFT_NAME(UIKeyCommand.f11);
UIKIT_EXTERN NSString *const UIKeyInputF12 NS_SWIFT_NAME(UIKeyCommand.f12);
NS_ASSUME_NONNULL_END
#endif
