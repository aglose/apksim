#import "ACFormViewController.h"

@implementation ACFormField {
    UILabel *_titleLabel;
    UILabel *_problemLabel;
    UIStackView *_rows;
}

+ (instancetype)fieldWithTitle:(NSString *)title identifier:(NSString *)identifier validator:(NSString *(^)(NSString *))validator
{
    ACFormField *field = [[self alloc] initWithFrame:CGRectZero];
    field->_titleLabel.text = title;
    field.textField.accessibilityLabel = title;
    field.textField.accessibilityIdentifier = identifier;
    field.validator = validator;
    return field;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        _titleLabel.textColor = [UIColor secondaryLabelColor];
        _titleLabel.isAccessibilityElement = NO; // the field says it

        _textField = [[UITextField alloc] init];
        _textField.borderStyle = UITextBorderStyleNone;
        _textField.backgroundColor = [UIColor secondarySystemBackgroundColor];
        _textField.layer.cornerRadius = 10;
        _textField.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _textField.autocorrectionType = UITextAutocorrectionTypeNo;
        _textField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
        _textField.leftViewMode = UITextFieldViewModeAlways;
        [_textField.heightAnchor constraintEqualToConstant:46].active = YES;

        _problemLabel = [[UILabel alloc] init];
        _problemLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _problemLabel.textColor = [UIColor systemRedColor];
        _problemLabel.numberOfLines = 0;
        _problemLabel.hidden = YES;

        _rows = [[UIStackView alloc] initWithArrangedSubviews:@[ _titleLabel, _textField, _problemLabel ]];
        _rows.axis = UILayoutConstraintAxisVertical;
        _rows.spacing = 6;
        _rows.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_rows];
        NSDictionary *views = NSDictionaryOfVariableBindings(_rows);
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[_rows]|" options:0 metrics:nil views:views]];
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[_rows]|" options:0 metrics:nil views:views]];
    }
    return self;
}

- (void)makeSecure
{
    self.textField.secureTextEntry = YES;
    self.textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    UIButton *eye = [UIButton buttonWithType:UIButtonTypeSystem];
    eye.frame = CGRectMake(0, 0, 48, 46);
    [eye addTarget:self action:@selector(toggleSecure:) forControlEvents:UIControlEventTouchUpInside];
    self.textField.rightView = eye;
    self.textField.rightViewMode = UITextFieldViewModeAlways;
    [self updateEye:eye];
}

- (void)toggleSecure:(UIButton *)eye
{
    self.textField.secureTextEntry = !self.textField.secureTextEntry;
    [self updateEye:eye];
}

- (void)updateEye:(UIButton *)eye
{
    BOOL secure = self.textField.secureTextEntry;
    [eye setImage:[UIImage systemImageNamed:secure ? @"eye" : @"eye.slash"] forState:UIControlStateNormal];
    eye.accessibilityLabel = secure ? NSLocalizedString(@"Show password", nil) : NSLocalizedString(@"Hide password", nil);
}

- (NSString *)text
{
    return self.textField.text ?: @"";
}

- (void)setProblem:(NSString *)problem
{
    _problem = [problem copy];
    _problemLabel.text = problem;
    _problemLabel.hidden = problem == nil;
    self.textField.layer.borderColor = [UIColor systemRedColor].CGColor;
    self.textField.layer.borderWidth = problem ? 1 : 0;
}

@end

@interface ACFormViewController ()
@property (nonatomic, strong, readwrite) ACSession *session;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@end

@implementation ACFormViewController

- (instancetype)initWithSession:(ACSession *)session
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _session = session;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.scrollView = [[UIScrollView alloc] init];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];

    self.messageLabel = [[UILabel alloc] init];
    self.messageLabel.numberOfLines = 0;
    self.messageLabel.textColor = [UIColor systemRedColor];
    self.messageLabel.hidden = YES;

    _submitButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _submitButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _submitButton.layer.cornerRadius = 12;
    [_submitButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_submitButton setTitleColor:[UIColor colorWithWhite:1 alpha:0.6] forState:UIControlStateDisabled];
    [_submitButton.heightAnchor constraintEqualToConstant:50].active = YES;
    [_submitButton addTarget:self action:@selector(submitTapped) forControlEvents:UIControlEventTouchUpInside];
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.color = [UIColor whiteColor];
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [_submitButton addSubview:self.spinner];

    _stack = [[UIStackView alloc] initWithArrangedSubviews:@[ self.messageLabel, _submitButton ]];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 16;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scrollView addSubview:_stack];

    UILayoutGuide *content = self.scrollView.contentLayoutGuide, *frame = self.scrollView.frameLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [_stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
        [_stack.leadingAnchor constraintEqualToAnchor:frame.leadingAnchor constant:20],
        [_stack.trailingAnchor constraintEqualToAnchor:frame.trailingAnchor constant:-20],
        [self.spinner.centerYAnchor constraintEqualToAnchor:_submitButton.centerYAnchor],
        [self.spinner.trailingAnchor constraintEqualToAnchor:_submitButton.trailingAnchor constant:-16],
    ]];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
    [center addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
}

- (void)setFields:(NSArray<ACFormField *> *)fields
{
    _fields = [fields copy];
    [fields enumerateObjectsUsingBlock:^(ACFormField *field, NSUInteger i, BOOL *stop) {
        [self.stack insertArrangedSubview:field atIndex:i];
        field.textField.delegate = self;
        field.textField.returnKeyType = i + 1 < fields.count ? UIReturnKeyNext : UIReturnKeyGo;
        [field.textField addTarget:self action:@selector(textDidChange:) forControlEvents:UIControlEventEditingChanged];
    }];
    [self formDidChange];
}

- (ACFormField *)fieldOfTextField:(UITextField *)textField
{
    for (ACFormField *field in self.fields) {
        if (field.textField == textField) {
            return field;
        }
    }
    return nil;
}

- (NSString *)problemOfField:(ACFormField *)field
{
    return field.validator ? field.validator(field.text) : nil;
}

- (BOOL)isValid
{
    for (ACFormField *field in self.fields) {
        if ([self problemOfField:field]) {
            return NO;
        }
    }
    return YES;
}

- (void)formDidChange
{
    self.submitButton.enabled = !self.busy && [self isValid];
    self.submitButton.backgroundColor = self.submitButton.enabled ? self.view.tintColor : [UIColor systemGray3Color];
}

- (void)textDidChange:(UITextField *)textField
{
    ACFormField *field = [self fieldOfTextField:textField];
    // Complaints come when the user leaves a field, and go as soon as it is right.
    if (field.problem && ![self problemOfField:field]) {
        field.problem = nil;
    }
    self.message = nil;
    [self formDidChange];
}

- (void)setMessage:(NSString *)message
{
    _message = [message copy];
    self.messageLabel.text = message;
    self.messageLabel.hidden = message == nil;
}

- (void)setBusy:(BOOL)busy
{
    _busy = busy;
    busy ? [self.spinner startAnimating] : [self.spinner stopAnimating];
    for (ACFormField *field in self.fields) {
        field.textField.enabled = !busy;
    }
    [self formDidChange];
}

- (void)submitTapped
{
    [self.view endEditing:YES];
    self.message = nil;
    [self submit];
}

- (void)submit
{
    [self doesNotRecognizeSelector:_cmd];
}

- (void)showError:(NSError *)error
{
    NSString *name = error.userInfo[ACErrorFieldKey];
    for (ACFormField *field in self.fields) {
        if ([field.textField.accessibilityIdentifier isEqual:name]) {
            field.problem = error.localizedDescription;
            [field.textField becomeFirstResponder];
            return;
        }
    }
    self.message = error.localizedDescription;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self.message);
}

#pragma mark - UITextFieldDelegate

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string
{
    NSUInteger maximum = [self fieldOfTextField:textField].maximumLength;
    return maximum == 0 || string.length == 0 || textField.text.length - range.length + string.length <= maximum;
}

- (void)textFieldDidEndEditing:(UITextField *)textField
{
    ACFormField *field = [self fieldOfTextField:textField];
    if (field.text.length > 0) {
        field.problem = [self problemOfField:field];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
    NSUInteger i = [self.fields indexOfObject:[self fieldOfTextField:textField]];
    if (i + 1 < self.fields.count) {
        [self.fields[i + 1].textField becomeFirstResponder];
    } else if (self.submitButton.enabled) {
        [self submitTapped];
    } else {
        [textField resignFirstResponder];
    }
    return NO;
}

#pragma mark - Keyboard

- (void)keyboardWillShow:(NSNotification *)notification
{
    CGRect frame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect covered = CGRectIntersection([self.view convertRect:frame fromView:nil], self.view.bounds);
    CGFloat height = CGRectIsNull(covered) ? 0 : covered.size.height - self.view.safeAreaInsets.bottom;
    [self setBottomInset:MAX(height, 0)];
    for (ACFormField *field in self.fields) {
        if (field.textField.isFirstResponder) {
            [self.scrollView scrollRectToVisible:[self.scrollView convertRect:CGRectInset(field.bounds, 0, -12) fromView:field] animated:YES];
        }
    }
}

- (void)keyboardWillHide:(NSNotification *)notification
{
    [self setBottomInset:0];
}

- (void)setBottomInset:(CGFloat)bottom
{
    UIEdgeInsets insets = UIEdgeInsetsMake(0, 0, bottom, 0);
    self.scrollView.contentInset = insets;
    self.scrollView.scrollIndicatorInsets = insets;
}

@end
