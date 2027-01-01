#import <UIKit/UIKit.h>
#import "ACSession.h"

NS_ASSUME_NONNULL_BEGIN

/// A text field with its title above and its problem below.
@interface ACFormField : UIView
@property (nonatomic, readonly) UITextField *textField;
@property (nonatomic, copy, nullable) NSString *problem;
@property (nonatomic, copy, nullable) NSString * _Nullable (^validator)(NSString *text);
@property (nonatomic) NSUInteger maximumLength; // 0: any
@property (nonatomic, readonly) NSString *text;

+ (instancetype)fieldWithTitle:(NSString *)title identifier:(NSString *)identifier validator:(nullable NSString * _Nullable (^)(NSString *text))validator;
/// A password, with a button to see it.
- (void)makeSecure;
@end

/// Fields one below the other in a scroll view that makes room for the keyboard. The return key goes to the next field, and
/// from the last one submits.
@interface ACFormViewController : UIViewController <UITextFieldDelegate>
@property (nonatomic, strong, readonly) ACSession *session;
@property (nonatomic, readonly) UIStackView *stack;
@property (nonatomic, copy) NSArray<ACFormField *> *fields;
@property (nonatomic, readonly) UIButton *submitButton;
@property (nonatomic, copy, nullable) NSString *message; // above the button, for what concerns no single field
@property (nonatomic, getter=isBusy) BOOL busy;

- (instancetype)initWithSession:(ACSession *)session;
/// YES when every field is. Override to add conditions, and call super.
- (BOOL)isValid;
- (void)formDidChange;
- (void)submit; // to override
- (void)showError:(NSError *)error;
@end

NS_ASSUME_NONNULL_END
