#import "CHComposerView.h"

static const NSUInteger kMaxLines = 5;

@interface CHComposerView () <UITextViewDelegate>
@end

@implementation CHComposerView {
  UITextView *_textView;
  UILabel *_placeholder;
  UIButton *_sendButton;
  NSLayoutConstraint *_textHeight;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.autoresizingMask = UIViewAutoresizingFlexibleHeight;  // lets the constraints give an accessory view its height
  self.preservesSuperviewLayoutMargins = YES;

  UIVisualEffectView *background = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial]];
  background.frame = self.bounds;
  background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self addSubview:background];

  _textView = [UITextView new];
  _textView.delegate = self;
  _textView.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
  _textView.scrollEnabled = NO;
  _textView.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
  _textView.layer.cornerRadius = 18;
  _textView.layer.borderWidth = 0.5;
  _textView.layer.borderColor = UIColor.separatorColor.CGColor;
  _textView.accessibilityIdentifier = @"composer";
  _placeholder = [UILabel new];
  _placeholder.text = CHLocalized(@"Message");
  _placeholder.font = _textView.font;
  _placeholder.textColor = UIColor.placeholderTextColor;

  UIImageSymbolConfiguration *large = [UIImageSymbolConfiguration configurationWithPointSize:26];
  _attachButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [_attachButton setImage:[UIImage systemImageNamed:@"plus.circle" withConfiguration:large] forState:UIControlStateNormal];
  _attachButton.accessibilityLabel = CHLocalized(@"Attach");
  [_attachButton addTarget:self action:@selector(attach) forControlEvents:UIControlEventTouchUpInside];
  _sendButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [_sendButton setImage:[UIImage systemImageNamed:@"arrow.up.circle.fill" withConfiguration:large] forState:UIControlStateNormal];
  _sendButton.accessibilityLabel = CHLocalized(@"Send");
  [_sendButton addTarget:self action:@selector(send) forControlEvents:UIControlEventTouchUpInside];

  for (UIView *view in @[ _attachButton, _textView, _sendButton, _placeholder ]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:view];
  }
  _textHeight = [_textView.heightAnchor constraintEqualToConstant:36];
  UILayoutGuide *safe = self.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_attachButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8],
    [_attachButton.widthAnchor constraintEqualToConstant:36],
    [_attachButton.heightAnchor constraintEqualToConstant:36],
    [_attachButton.bottomAnchor constraintEqualToAnchor:_textView.bottomAnchor],
    [_textView.leadingAnchor constraintEqualToAnchor:_attachButton.trailingAnchor constant:6],
    [_textView.topAnchor constraintEqualToAnchor:self.topAnchor constant:7],
    [_textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-7],
    [_sendButton.leadingAnchor constraintEqualToAnchor:_textView.trailingAnchor constant:6],
    [_sendButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8],
    [_sendButton.widthAnchor constraintEqualToConstant:36],
    [_sendButton.heightAnchor constraintEqualToConstant:36],
    [_sendButton.bottomAnchor constraintEqualToAnchor:_textView.bottomAnchor],
    [_placeholder.leadingAnchor constraintEqualToAnchor:_textView.leadingAnchor constant:13],
    [_placeholder.topAnchor constraintEqualToAnchor:_textView.topAnchor constant:8],
    _textHeight,
  ]];
  [self textDidChange];
  return self;
}

- (CGSize)intrinsicContentSize {
  return CGSizeZero;  // "ask the constraints"
}

- (NSString *)text {
  return _textView.text;
}

- (void)setText:(NSString *)text {
  _textView.text = text;
  [self textDidChange];
}

- (NSString *)trimmedText {
  return [_textView.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  [self updateHeight];  // the width decides where the lines break
}

- (void)textDidChange {
  _placeholder.hidden = _textView.text.length > 0;
  _sendButton.enabled = [self trimmedText].length > 0;
  [self updateHeight];
}

- (void)updateHeight {
  CGFloat width = CGRectGetWidth(_textView.bounds);
  if (width <= 0) return;
  UIEdgeInsets inset = _textView.textContainerInset;
  CGFloat most = ceil(_textView.font.lineHeight * kMaxLines) + inset.top + inset.bottom;
  CGFloat wanted = ceil([_textView sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
  CGFloat height = MAX(36, MIN(wanted, most));
  _textView.scrollEnabled = wanted > most;
  if (_textHeight.constant == height) return;
  _textHeight.constant = height;
  [self invalidateIntrinsicContentSize];
}

- (void)textViewDidChange:(UITextView *)textView {
  [self textDidChange];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  _textView.layer.borderColor = [UIColor.separatorColor resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}

- (void)attach {
  [self.delegate composerDidTapAttach:self];
}

- (void)send {
  NSString *text = [self trimmedText];
  if (text.length == 0) return;
  self.text = @"";
  [self.delegate composer:self didSubmitText:text];
}

@end
