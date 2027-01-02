#import "AddressForm.h"
#import "ShopStore.h"

@interface AddressForm () <UITextFieldDelegate>
@end

@implementation AddressForm {
  UIScrollView *_scroll;
  NSArray<UITextField *> *_fields;
  UILabel *_error;
}

+ (NSArray<NSString *> *)keys { return @[ @"name", @"street", @"city", @"postcode" ]; }

- (void)viewDidLoad {
  [super viewDidLoad];
  _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
  _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
  _scroll.alwaysBounceVertical = YES;
  [self.view addSubview:_scroll];
  UIStackView *stack = [UIStackView new];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 6;
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  NSMutableArray *fields = [NSMutableArray array];
  NSDictionary *types = @{@"name" : UITextContentTypeName, @"street" : UITextContentTypeStreetAddressLine1, @"city" : UITextContentTypeAddressCity,
                          @"postcode" : UITextContentTypePostalCode};
  for (NSString *key in self.class.keys) {
    UILabel *caption = [UILabel new];
    caption.text = key.capitalizedString;
    caption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    caption.textColor = UIColor.secondaryLabelColor;
    UITextField *field = [UITextField new];
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.text = ShopStore.shared.state.address[key];
    field.textContentType = types[key];
    field.accessibilityIdentifier = key;
    field.delegate = self;
    field.returnKeyType = key == self.class.keys.lastObject ? UIReturnKeyDone : UIReturnKeyNext;
    [field addTarget:self action:@selector(edited) forControlEvents:UIControlEventEditingChanged];
    [stack addArrangedSubview:caption];
    [stack addArrangedSubview:field];
    [stack setCustomSpacing:14 afterView:field];
    [fields addObject:field];
  }
  _fields = fields;
  _error = [UILabel new];
  _error.textColor = UIColor.systemRedColor;
  _error.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
  _error.numberOfLines = 0;
  _error.hidden = YES;
  [stack addArrangedSubview:_error];
  [_scroll addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:20],
    [stack.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-20],
    [stack.leadingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.leadingAnchor constant:20],
    [stack.trailingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.trailingAnchor constant:-20],
    [stack.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor constant:-40],
  ]];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardMoved:) name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (self.onChange) self.onChange(self.valid);
}

- (void)keyboardMoved:(NSNotification *)note {
  CGRect keyboard = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
  CGRect overlap = CGRectIntersection([self.view convertRect:keyboard fromView:nil], _scroll.frame);
  CGFloat bottom = MAX(0, (CGRectIsNull(overlap) ? 0 : overlap.size.height) - self.view.safeAreaInsets.bottom);
  [UIView animateWithDuration:[note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue]
                   animations:^{
                     self->_scroll.contentInset = self->_scroll.scrollIndicatorInsets = UIEdgeInsetsMake(0, 0, bottom, 0);
                   }];
}

- (NSDictionary<NSString *, NSString *> *)values {
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  [self.class.keys enumerateObjectsUsingBlock:^(NSString *key, NSUInteger index, BOOL *stop) {
    values[key] = [self->_fields[index].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  }];
  return values;
}

- (BOOL)valid {
  for (NSString *value in self.values.allValues) {
    if (!value.length) return NO;
  }
  return [self postcodeError] == nil;
}

- (BOOL)changed {
  NSDictionary *old = ShopStore.shared.state.address;
  for (NSString *key in self.class.keys) {
    if (![self.values[key] isEqualToString:old[key] ?: @""]) return YES;
  }
  return NO;
}

- (NSString *)postcodeError {
  NSString *postcode = self.values[@"postcode"];
  if (!postcode.length) return nil;
  NSRange match = [postcode rangeOfString:@"^[0-9]{5}(-[0-9]{4})?$" options:NSRegularExpressionSearch];
  return match.location == NSNotFound ? @"A postcode has five digits." : nil;
}

- (void)edited {
  _error.text = [self postcodeError];
  _error.hidden = _error.text == nil;
  if (self.onChange) self.onChange(self.valid);
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
  NSUInteger index = [_fields indexOfObject:field];
  if (index + 1 < _fields.count) [_fields[index + 1] becomeFirstResponder];
  else [field resignFirstResponder];
  return YES;
}

@end
