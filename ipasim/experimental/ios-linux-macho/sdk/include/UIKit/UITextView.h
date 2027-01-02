#ifndef APX_UITEXTVIEW_H
#define APX_UITEXTVIEW_H
#import <UIKit/UIScrollView.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIFont.h>
#import <UIKit/UITextInput.h>
#import <UIKit/UIFindInteraction.h>
#import <UIKit/NSTextStorage.h>
#import <UIKit/NSTextLayoutManager.h>
#import <UIKit/UITextItem.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSUInteger, UIDataDetectorTypes) {
  UIDataDetectorTypePhoneNumber = 1 << 0, UIDataDetectorTypeLink = 1 << 1, UIDataDetectorTypeAddress = 1 << 2,
  UIDataDetectorTypeCalendarEvent = 1 << 3, UIDataDetectorTypeShipmentTrackingNumber = 1 << 4,
  UIDataDetectorTypeFlightNumber = 1 << 5, UIDataDetectorTypeLookupSuggestion = 1 << 6, UIDataDetectorTypeNone = 0,
  UIDataDetectorTypeMoney = 1 << 7, UIDataDetectorTypePhysicalValue = 1 << 8,  // UNDOCUMENTED: these two numbers
  UIDataDetectorTypeAll = NSUIntegerMax,
};
@class UITextView, NSTextAttachment, UIMenu, UIMenuElement;
@class UIInputSuggestion;
NS_SWIFT_UI_ACTOR
@protocol UITextViewDelegate <NSObject, UIScrollViewDelegate>
@optional
- (void)textView:(UITextView *)textView insertInputSuggestion:(UIInputSuggestion *)inputSuggestion;
- (BOOL)textViewShouldBeginEditing:(UITextView *)textView;
- (BOOL)textViewShouldEndEditing:(UITextView *)textView;
- (void)textViewDidBeginEditing:(UITextView *)textView;
- (void)textViewDidEndEditing:(UITextView *)textView;
- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text;
- (void)textViewDidChange:(UITextView *)textView;
- (void)textViewDidChangeSelection:(UITextView *)textView;
- (nullable UIAction *)textView:(UITextView *)textView primaryActionForTextItem:(UITextItem *)textItem defaultAction:(UIAction *)defaultAction;
- (nullable UITextItemMenuConfiguration *)textView:(UITextView *)textView menuConfigurationForTextItem:(UITextItem *)textItem
                                       defaultMenu:(UIMenu *)defaultMenu;
- (void)textView:(UITextView *)textView textItemMenuWillDisplayForTextItem:(UITextItem *)textItem animator:(id<UIContextMenuInteractionAnimating>)animator;
- (void)textView:(UITextView *)textView textItemMenuWillEndForTextItem:(UITextItem *)textItem animator:(id<UIContextMenuInteractionAnimating>)animator;
- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)URL inRange:(NSRange)characterRange
     interaction:(UITextItemInteraction)interaction;
- (BOOL)textView:(UITextView *)textView shouldInteractWithTextAttachment:(NSTextAttachment *)textAttachment
         inRange:(NSRange)characterRange interaction:(UITextItemInteraction)interaction;
- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)URL inRange:(NSRange)characterRange;
- (BOOL)textView:(UITextView *)textView shouldInteractWithTextAttachment:(NSTextAttachment *)textAttachment
         inRange:(NSRange)characterRange;
- (nullable UIMenu *)textView:(UITextView *)textView editMenuForTextInRange:(NSRange)range
    suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions;
- (void)textView:(UITextView *)textView willPresentEditMenuWithAnimator:(id<UIEditMenuInteractionAnimating>)animator;
- (void)textView:(UITextView *)textView willDismissEditMenuWithAnimator:(id<UIEditMenuInteractionAnimating>)animator;
@end
NS_SWIFT_UI_ACTOR
@interface UITextView : UIScrollView <UITextInput, NSCoding, NSTextViewportLayoutControllerDelegate>
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(CGRect)frame textContainer:(nullable NSTextContainer *)textContainer NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(CGRect)frame;
+ (instancetype)textViewUsingTextLayoutManager:(BOOL)usingTextLayoutManager NS_SWIFT_NAME(init(usingTextLayoutManager:));
@property (nonatomic, weak, nullable) id<UITextViewDelegate> delegate;
@property(nonatomic, copy, null_resettable) NSString *text;
@property(nonatomic, strong, nullable) UIFont *font;
@property(nonatomic, strong, nullable) UIColor *textColor;
@property (nonatomic) NSTextAlignment textAlignment;
@property (nonatomic) NSRange selectedRange;
@property (nonatomic, getter=isEditable) BOOL editable;
@property (nonatomic, getter=isSelectable) BOOL selectable;
@property (nonatomic) UIDataDetectorTypes dataDetectorTypes;
@property (nonatomic) BOOL allowsEditingTextAttributes;
@property(nonatomic, copy, null_resettable) NSAttributedString *attributedText;
@property (nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *typingAttributes;
- (void)scrollRangeToVisible:(NSRange)range;
@property(readwrite, strong, nullable) UIView *inputView;
@property(readwrite, strong, nullable) UIView *inputAccessoryView;
@property (nonatomic) BOOL clearsOnInsertion;
@property (nonatomic, readonly) NSTextContainer *textContainer;
@property (nonatomic) UIEdgeInsets textContainerInset;
@property (nonatomic, readonly) NSLayoutManager *layoutManager;  // once it is asked for, there is no textLayoutManager
@property (nonatomic, readonly, nullable) NSTextLayoutManager *textLayoutManager;
@property (nonatomic, readonly, strong) NSTextStorage *textStorage;
@property(nonatomic, copy, null_resettable) NSDictionary<NSAttributedStringKey, id> *linkTextAttributes;
@property (nonatomic) BOOL usesStandardTextScaling;
@property (nonatomic, getter=isFindInteractionEnabled) BOOL findInteractionEnabled;
@property (nonatomic, readonly, nullable) UIFindInteraction *findInteraction;
@property (nonatomic) BOOL adjustsFontForContentSizeCategory;
@property (nonatomic) UITextAutocapitalizationType autocapitalizationType;
@property (nonatomic) UITextAutocorrectionType autocorrectionType;
@property (nonatomic) UITextSpellCheckingType spellCheckingType;
@property (nonatomic) UITextSmartQuotesType smartQuotesType;
@property (nonatomic) UITextSmartDashesType smartDashesType;
@property (nonatomic) UITextSmartInsertDeleteType smartInsertDeleteType;
@property (nonatomic) UITextInlinePredictionType inlinePredictionType;
@property (nonatomic) UIKeyboardType keyboardType;
@property (nonatomic) UIKeyboardAppearance keyboardAppearance;
@property (nonatomic) UIReturnKeyType returnKeyType;
@property (nonatomic) BOOL enablesReturnKeyAutomatically;
@property (nonatomic, getter=isSecureTextEntry) BOOL secureTextEntry;
@property (nonatomic, copy) UITextContentType textContentType;
@property(nonatomic, copy, nullable) UITextInputPasswordRules *passwordRules;
@end
UIKIT_EXTERN NSNotificationName const UITextViewTextDidBeginEditingNotification NS_SWIFT_NAME(UITextView.textDidBeginEditingNotification);
UIKIT_EXTERN NSNotificationName const UITextViewTextDidChangeNotification NS_SWIFT_NAME(UITextView.textDidChangeNotification);
UIKIT_EXTERN NSNotificationName const UITextViewTextDidEndEditingNotification NS_SWIFT_NAME(UITextView.textDidEndEditingNotification);
NS_ASSUME_NONNULL_END
#endif
