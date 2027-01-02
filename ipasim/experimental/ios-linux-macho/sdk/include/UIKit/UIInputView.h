#ifndef APX_UIINPUTVIEW_H
#define APX_UIINPUTVIEW_H
#import <UIKit/UIView.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UILexicon;
typedef NS_ENUM(NSInteger, UIInputViewStyle) {
  UIInputViewStyleDefault,
  UIInputViewStyleKeyboard,  // the background of the keyboard
} NS_SWIFT_NAME(UIInputView.Style);
NS_SWIFT_UI_ACTOR
@interface UIInputView : UIView
- (instancetype)initWithFrame:(CGRect)frame inputViewStyle:(UIInputViewStyle)inputViewStyle;
@property (nonatomic, readonly) UIInputViewStyle inputViewStyle;
@property (nonatomic) BOOL allowsSelfSizing;  // as high as its constraints say
@end
NS_SWIFT_UI_ACTOR
@interface UIInputViewController : UIViewController
@property(nonatomic, strong, nullable) UIInputView *inputView;  // the controller's view
@property(nonatomic, copy, nullable) NSString *primaryLanguage;
@property (nonatomic) BOOL hasDictationKey;
@property (nonatomic, readonly) BOOL hasFullAccess;
@property (nonatomic, readonly) BOOL needsInputModeSwitchKey;
- (void)dismissKeyboard;
- (void)requestSupplementaryLexiconWithCompletion:(void (^)(UILexicon *lexicon))completionHandler NS_SWIFT_NAME(requestSupplementaryLexicon(completion:));
@end
NS_ASSUME_NONNULL_END
#endif
