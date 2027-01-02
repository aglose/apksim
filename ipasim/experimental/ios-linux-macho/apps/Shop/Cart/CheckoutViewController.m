#import "CheckoutViewController.h"
#import "AddressForm.h"
#import "ShopStore.h"

@interface ReviewStep : UIViewController
@property (nonatomic, readonly) BOOL giftWrap;
@end

@implementation ReviewStep {
  UISwitch *_gift;
}
- (BOOL)giftWrap { return _gift.on; }
- (void)viewDidLoad {
  [super viewDidLoad];
  ShopState *state = ShopStore.shared.state;
  UILabel *summary = [UILabel new];
  summary.numberOfLines = 0;
  NSMutableAttributedString *text = [NSMutableAttributedString new];
  UIFont *body = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
  UIFont *bold = [UIFont fontWithDescriptor:[body.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold] size:0];
  for (NSString *line in state.cartOrder) {
    NSString *entry = [NSString stringWithFormat:@"%@ × %@\n", state.quantities[line], LineProduct(line).name];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:entry attributes:@{NSFontAttributeName : body}]];
  }
  NSString *total = [NSString stringWithFormat:@"%@ %@", L(@"cart.total"), [Catalog.shared priceText:state.total]];
  [text appendAttributedString:[[NSAttributedString alloc] initWithString:total attributes:@{NSFontAttributeName : bold}]];
  summary.attributedText = text;
  UILabel *address = [UILabel new];
  address.numberOfLines = 0;
  address.textColor = UIColor.secondaryLabelColor;
  address.text = [NSString stringWithFormat:@"%@, %@, %@ %@", state.address[@"name"], state.address[@"street"], state.address[@"postcode"], state.address[@"city"]];
  UILabel *caption = [UILabel new];
  caption.text = @"Gift wrap";
  _gift = [UISwitch new];
  UIStackView *gift = [[UIStackView alloc] initWithArrangedSubviews:@[ caption, _gift ]];
  UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ summary, address, gift ]];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 20;
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:20],
    [stack.leadingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.leadingAnchor],
    [stack.trailingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.trailingAnchor],
  ]];
}
@end

@implementation CheckoutViewController {
  NSArray<UIViewController *> *_steps;
  NSUInteger _index;
  UIView *_content;
  UIProgressView *_progress;
  UILabel *_title;
  UIButton *_next, *_close;
  UIStackView *_header;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _title = [UILabel new];
  _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle3];
  _close = [UIButton buttonWithType:UIButtonTypeClose];
  [_close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
  _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
  UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[ _title, _close ]];
  bar.alignment = UIStackViewAlignmentCenter;
  _header = [[UIStackView alloc] initWithArrangedSubviews:@[ bar, _progress ]];
  _header.axis = UILayoutConstraintAxisVertical;
  _header.spacing = 10;
  _content = [UIView new];
  _content.clipsToBounds = YES;
  UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
  configuration.buttonSize = UIButtonConfigurationSizeLarge;
  _next = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
  [_next addTarget:self action:@selector(advance) forControlEvents:UIControlEventTouchUpInside];
  for (UIView *view in @[ _header, _content, _next ]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:view];
  }
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide, *margins = self.view.layoutMarginsGuide;
  NSLayoutConstraint *bottom = [_next.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12];
  bottom.priority = UILayoutPriorityDefaultHigh;
  [NSLayoutConstraint activateConstraints:@[
    [_header.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8], [_header.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
    [_header.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
    [_content.topAnchor constraintEqualToAnchor:_header.bottomAnchor], [_content.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
    [_content.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    [_content.bottomAnchor constraintEqualToAnchor:_next.topAnchor constant:-12],
    [_next.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor], [_next.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
    bottom,
  ]];

  AddressForm *address = [AddressForm new];
  address.title = @"Address";
  __weak UIButton *next = _next;
  address.onChange = ^(BOOL valid) { next.enabled = valid; };
  ReviewStep *review = [ReviewStep new];
  review.title = @"Review";
  _steps = @[ address, review ];
  [self addChildViewController:address];
  address.view.frame = _content.bounds;
  address.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_content addSubview:address.view];
  [address didMoveToParentViewController:self];
  [self update];
}

- (void)update {
  _title.text = [NSString stringWithFormat:@"%lu of %lu: %@", (unsigned long)_index + 1, (unsigned long)_steps.count, _steps[_index].title];
  [_progress setProgress:(_index + 1) / (float)_steps.count animated:self.view.window != nil];
  UIButtonConfiguration *configuration = _next.configuration;
  configuration.title = _index + 1 < _steps.count ? @"Continue" : @"Place order";
  _next.configuration = configuration;
}

- (void)advance {
  [self.view endEditing:YES];
  if (_index == 0) [ShopStore.shared dispatch:[ShopAction setAddress:[(AddressForm *)_steps[0] values]]];
  if (_index + 1 < _steps.count) return [self showStep:_index + 1];
  BOOL gift = [(ReviewStep *)_steps.lastObject giftWrap];
  NSString *thanks = gift ? @"We wrap it and send it tomorrow." : @"We send it tomorrow.";
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Thank you!" message:thanks preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
    [ShopStore.shared dispatch:[ShopAction orderPlaced]];
    [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
  }]];
  [self presentViewController:alert animated:YES completion:nil];
}

- (void)showStep:(NSUInteger)index {
  UIViewController *from = _steps[_index], *to = _steps[index];
  _index = index;
  _next.userInteractionEnabled = NO;
  [from willMoveToParentViewController:nil];
  [self addChildViewController:to];
  CGRect frame = _content.bounds;
  to.view.frame = CGRectOffset(frame, frame.size.width, 0);
  to.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self transitionFromViewController:from
      toViewController:to
      duration:0.3
      options:UIViewAnimationOptionCurveEaseInOut
      animations:^{
        to.view.frame = frame;
        from.view.frame = CGRectOffset(frame, -frame.size.width, 0);
      }
      completion:^(BOOL finished) {
        [from removeFromParentViewController];
        [to didMoveToParentViewController:self];
        self->_next.userInteractionEnabled = YES;
      }];
  [self update];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

// Little height, little header.
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  _progress.hidden = self.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact;
}

@end
