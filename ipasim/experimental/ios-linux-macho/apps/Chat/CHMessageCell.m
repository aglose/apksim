#import "CHMessageCell.h"

static const CGFloat kTail = 6, kRadius = 17, kSideMargin = 12;

@implementation UIColor (Chat)

+ (UIColor *)ch_outgoingBubbleColor {
  return UIColor.systemBlueColor;
}

+ (UIColor *)ch_incomingBubbleColor {
  return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    return dark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithRed:0.914 green:0.914 blue:0.922 alpha:1];
  }];
}

@end

@implementation CHBubbleView

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.backgroundColor = UIColor.clearColor;
  self.contentMode = UIViewContentModeRedraw;
  _fillColor = UIColor.systemGrayColor;
  return self;
}

- (void)setPointsRight:(BOOL)pointsRight {
  _pointsRight = pointsRight;
  [self setNeedsDisplay];
}

- (void)setFillColor:(UIColor *)fillColor {
  _fillColor = fillColor;
  [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
  CGFloat w = CGRectGetWidth(self.bounds), h = CGRectGetHeight(self.bounds), r = MIN(kRadius, h / 2), right = w - kTail;
  // The tail points right; a mirrored context makes the other kind.
  UIBezierPath *path = [UIBezierPath bezierPath];
  [path moveToPoint:CGPointMake(r, 0)];
  [path addLineToPoint:CGPointMake(right - r, 0)];
  [path addArcWithCenter:CGPointMake(right - r, r) radius:r startAngle:-M_PI_2 endAngle:0 clockwise:YES];
  [path addLineToPoint:CGPointMake(right, h - r)];
  [path addCurveToPoint:CGPointMake(w, h) controlPoint1:CGPointMake(right, h - 5) controlPoint2:CGPointMake(right + 2, h - 1)];
  [path addQuadCurveToPoint:CGPointMake(right - 7, h - 4) controlPoint:CGPointMake(right - 3, h)];
  [path addCurveToPoint:CGPointMake(right - r, h) controlPoint1:CGPointMake(right - 10, h - 1) controlPoint2:CGPointMake(right - 13, h)];
  [path addLineToPoint:CGPointMake(r, h)];
  [path addArcWithCenter:CGPointMake(r, h - r) radius:r startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
  [path addLineToPoint:CGPointMake(0, r)];
  [path addArcWithCenter:CGPointMake(r, r) radius:r startAngle:M_PI endAngle:3 * M_PI_2 clockwise:YES];
  [path closePath];
  if (!self.pointsRight) {
    CGAffineTransform mirror = CGAffineTransformMakeTranslation(w, 0);
    [path applyTransform:CGAffineTransformScale(mirror, -1, 1)];
  }
  [self.fillColor setFill];
  [path fill];
}

@end

@implementation CHMessageCell {
  CHBubbleView *_bubble;
  UILabel *_senderLabel, *_messageLabel, *_statusLabel;
  UIImageView *_pictureView;
  UIProgressView *_progressView;
  UIStackView *_content;
  NSArray<NSLayoutConstraint *> *_incoming, *_outgoing;
  NSLayoutConstraint *_pictureRatio;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
  if (!(self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) return nil;
  self.selectionStyle = UITableViewCellSelectionStyleNone;
  self.backgroundColor = UIColor.clearColor;

  _senderLabel = [UILabel new];
  _senderLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
  _senderLabel.textColor = UIColor.secondaryLabelColor;
  _messageLabel = [UILabel new];
  _messageLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
  _messageLabel.numberOfLines = 0;
  _statusLabel = [UILabel new];
  _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption2];
  _pictureView = [UIImageView new];
  _pictureView.contentMode = UIViewContentModeScaleAspectFill;
  _pictureView.clipsToBounds = YES;
  _pictureView.layer.cornerRadius = 10;
  _pictureView.backgroundColor = UIColor.systemGray4Color;
  _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
  _progressView.progressTintColor = UIColor.whiteColor;
  _progressView.trackTintColor = [UIColor colorWithWhite:1 alpha:0.35];

  _bubble = [CHBubbleView new];
  _content = [[UIStackView alloc] initWithArrangedSubviews:@[ _pictureView, _progressView, _messageLabel ]];
  _content.axis = UILayoutConstraintAxisVertical;
  _content.spacing = 6;
  [_bubble addSubview:_content];
  for (UIView *view in @[ _senderLabel, _bubble, _statusLabel ]) [self.contentView addSubview:view];
  for (UIView *view in @[ _senderLabel, _bubble, _statusLabel, _content ]) view.translatesAutoresizingMaskIntoConstraints = NO;

  UIView *cell = self.contentView;
  _pictureRatio = [_pictureView.heightAnchor constraintEqualToConstant:150];
  _pictureRatio.priority = UILayoutPriorityRequired - 1;  // the stack view gives a hidden picture no height
  NSLayoutConstraint *pictureWidth = [_pictureView.widthAnchor constraintEqualToConstant:200];
  pictureWidth.priority = UILayoutPriorityRequired - 1;
  _incoming = @[
    [_bubble.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:kSideMargin],
    [_content.leadingAnchor constraintEqualToAnchor:_bubble.leadingAnchor constant:kTail + 12],
    [_content.trailingAnchor constraintEqualToAnchor:_bubble.trailingAnchor constant:-12],
  ];
  _outgoing = @[
    [_bubble.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-kSideMargin],
    [_content.leadingAnchor constraintEqualToAnchor:_bubble.leadingAnchor constant:12],
    [_content.trailingAnchor constraintEqualToAnchor:_bubble.trailingAnchor constant:-kTail - 12],
  ];
  [NSLayoutConstraint activateConstraints:@[
    [_senderLabel.topAnchor constraintEqualToAnchor:cell.topAnchor constant:4],
    [_senderLabel.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:kSideMargin + kTail + 12],
    [_bubble.topAnchor constraintEqualToAnchor:_senderLabel.bottomAnchor constant:2],
    [_bubble.widthAnchor constraintLessThanOrEqualToAnchor:cell.widthAnchor multiplier:0.75],
    [_content.topAnchor constraintEqualToAnchor:_bubble.topAnchor constant:8],
    [_content.bottomAnchor constraintEqualToAnchor:_bubble.bottomAnchor constant:-8],
    [_statusLabel.topAnchor constraintEqualToAnchor:_bubble.bottomAnchor constant:2],
    [_statusLabel.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-kSideMargin - kTail],
    [_statusLabel.bottomAnchor constraintEqualToAnchor:cell.bottomAnchor constant:-2],
    _pictureRatio,
    pictureWidth,
  ]];
  return self;
}

- (NSString *)textForState:(CHMessage *)message {
  switch (message.state) {
    case CHMessageStateReceived: return nil;
    case CHMessageStateUploading: return [NSString stringWithFormat:CHLocalized(@"Uploading %.0f%%"), message.uploadProgress * 100];
    case CHMessageStateSending: return CHLocalized(@"Sending\u2026");
    case CHMessageStateRetrying: return CHLocalized(@"Retrying\u2026");
    case CHMessageStateFailed: return CHLocalized(@"Not Delivered. Tap to try again.");
    case CHMessageStateSent: return CHLocalized(@"Sent");
    case CHMessageStateDelivered: return CHLocalized(@"Delivered");
    case CHMessageStateRead: return CHLocalized(@"Read");
  }
}

- (void)showMessage:(CHMessage *)message image:(UIImage *)image showsStatus:(BOOL)showsStatus showsSender:(BOOL)showsSender {
  BOOL outgoing = message.isOutgoing, hasPicture = message.localImage || message.attachment;
  [NSLayoutConstraint deactivateConstraints:outgoing ? _incoming : _outgoing];
  [NSLayoutConstraint activateConstraints:outgoing ? _outgoing : _incoming];
  _bubble.pointsRight = outgoing;
  _bubble.fillColor = outgoing ? UIColor.ch_outgoingBubbleColor : UIColor.ch_incomingBubbleColor;
  _messageLabel.textColor = outgoing ? UIColor.whiteColor : UIColor.labelColor;
  _messageLabel.text = message.text;
  _messageLabel.hidden = message.text.length == 0;
  _senderLabel.text = showsSender ? message.sender : nil;
  _pictureView.hidden = !hasPicture;
  _pictureView.image = image;
  _pictureRatio.constant = image.size.width > 0 ? round(200 * image.size.height / image.size.width) : 150;
  _progressView.hidden = message.state != CHMessageStateUploading;
  _progressView.progress = message.uploadProgress;
  _statusLabel.text = showsStatus ? [self textForState:message] : nil;
  _statusLabel.textColor = message.state == CHMessageStateFailed ? UIColor.systemRedColor : UIColor.secondaryLabelColor;
}

@end
