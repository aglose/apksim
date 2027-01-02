#import "CHJoinViewController.h"

#import "CHChatService.h"

@interface CHJoinViewController () <UITextFieldDelegate>
@end

@implementation CHJoinViewController {
  UITextField *_serverField, *_nameField;
  UIButton *_joinButton;
  UILabel *_errorLabel;
}

- (UITextField *)fieldWithPlaceholder:(NSString *)placeholder identifier:(NSString *)identifier returnKey:(UIReturnKeyType)returnKey {
  UITextField *field = [UITextField new];
  field.placeholder = placeholder;
  field.accessibilityIdentifier = identifier;
  field.borderStyle = UITextBorderStyleRoundedRect;
  field.autocorrectionType = UITextAutocorrectionTypeNo;
  field.returnKeyType = returnKey;
  field.enablesReturnKeyAutomatically = YES;
  field.delegate = self;
  [field addTarget:self action:@selector(fieldDidChange) forControlEvents:UIControlEventEditingChanged];
  [field.heightAnchor constraintEqualToConstant:44].active = YES;
  return field;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = CHLocalized(@"Join a Chat");
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  self.navigationController.navigationBar.prefersLargeTitles = YES;

  _serverField = [self fieldWithPlaceholder:CHLocalized(@"Server address") identifier:@"server" returnKey:UIReturnKeyNext];
  _serverField.keyboardType = UIKeyboardTypeURL;
  _serverField.autocapitalizationType = UITextAutocapitalizationTypeNone;
  _nameField = [self fieldWithPlaceholder:CHLocalized(@"Your name") identifier:@"name" returnKey:UIReturnKeyJoin];
  _nameField.autocapitalizationType = UITextAutocapitalizationTypeWords;

  UIButtonConfiguration *configuration = UIButtonConfiguration.filledButtonConfiguration;
  configuration.title = CHLocalized(@"Join");
  configuration.imagePadding = 8;
  _joinButton = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
  [_joinButton addTarget:self action:@selector(join) forControlEvents:UIControlEventTouchUpInside];
  [_joinButton.heightAnchor constraintEqualToConstant:50].active = YES;

  _errorLabel = [UILabel new];
  _errorLabel.numberOfLines = 0;
  _errorLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
  _errorLabel.textColor = UIColor.systemRedColor;

  UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ _serverField, _nameField, _errorLabel, _joinButton ]];
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 12;
  [self.view addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:20],
    [stack.leadingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.leadingAnchor],
    [stack.trailingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.trailingAnchor],
  ]];
  [self fieldDidChange];
}

- (NSURL *)serverURL {
  NSString *text = [_serverField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (text.length > 0 && ![text containsString:@"://"]) text = [@"https://" stringByAppendingString:text];
  NSURL *url = [NSURL URLWithString:text];
  return url.host.length > 0 ? url : nil;
}

- (void)fieldDidChange {
  _errorLabel.text = nil;
  _joinButton.enabled = [self serverURL] != nil && _nameField.hasText;
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
  if (field == _serverField) {
    [_nameField becomeFirstResponder];
  } else if (_joinButton.enabled) {
    [self join];
  }
  return NO;
}

- (void)join {
  [self.view endEditing:YES];
  _joinButton.enabled = NO;
  UIButtonConfiguration *configuration = _joinButton.configuration;
  configuration.showsActivityIndicator = YES;
  _joinButton.configuration = configuration;
  [CHChatService.sharedService joinServer:[self serverURL] name:_nameField.text completion:^(NSError *error) {
    UIButtonConfiguration *idle = self->_joinButton.configuration;
    idle.showsActivityIndicator = NO;
    self->_joinButton.configuration = idle;
    [self fieldDidChange];
    self->_errorLabel.text = error.localizedDescription;
  }];
}

@end
