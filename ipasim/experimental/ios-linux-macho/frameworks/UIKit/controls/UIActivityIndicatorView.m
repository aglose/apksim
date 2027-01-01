#import "Controls_Private.h"

@implementation UIActivityIndicatorView {
  CAShapeLayer *_spokes[8];
  UIColor *_color;
}
- (void)_apxSetUp {
  _hidesWhenStopped = YES;
  _activityIndicatorViewStyle = UIActivityIndicatorViewStyleMedium;
  self.hidden = YES;
  self.userInteractionEnabled = NO;
}
- (instancetype)initWithActivityIndicatorStyle:(UIActivityIndicatorViewStyle)style {
  double d = style == UIActivityIndicatorViewStyleLarge || style == UIActivityIndicatorViewStyleWhiteLarge ? 37 : 20;
  if ((self = [super initWithFrame:CGRectMake(0, 0, d, d)])) {
    [self _apxSetUp];
    self.activityIndicatorViewStyle = style;
  }
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    if ([c containsValueForKey:@"UIActivityIndicatorViewStyle"])
      self.activityIndicatorViewStyle = [c decodeIntegerForKey:@"UIActivityIndicatorViewStyle"];
    if ([c containsValueForKey:@"UIActivityIndicatorViewStyle-Modern"])
      self.activityIndicatorViewStyle = [c decodeIntegerForKey:@"UIActivityIndicatorViewStyle-Modern"];
    if ([c containsValueForKey:@"UIHidesWhenStopped"])
      self.hidesWhenStopped = [c decodeBoolForKey:@"UIHidesWhenStopped"];
    UIColor *color = [c decodeObjectForKey:@"UIColor"];
    if (color) self.color = color;
    if ([c decodeBoolForKey:@"UIAnimating"]) [self startAnimating];
  }
  return self;
}
- (double)_apxSide {
  UIActivityIndicatorViewStyle s = _activityIndicatorViewStyle;
  return s == UIActivityIndicatorViewStyleLarge || s == UIActivityIndicatorViewStyleWhiteLarge ? 37 : 20;
}
- (CGSize)intrinsicContentSize { return CGSizeMake([self _apxSide], [self _apxSide]); }
- (UILayoutPriority)_apxDefaultHugging:(UILayoutConstraintAxis)axis { return UILayoutPriorityDefaultHigh; }
- (CGSize)sizeThatFits:(CGSize)size { return self.intrinsicContentSize; }
- (UIColor *)color {
  if (_color) return _color;
  UIActivityIndicatorViewStyle s = _activityIndicatorViewStyle;
  return s == UIActivityIndicatorViewStyleWhite || s == UIActivityIndicatorViewStyleWhiteLarge
             ? UIColor.whiteColor
             : UIColor.secondaryLabelColor;
}
- (void)setColor:(UIColor *)color {
  _color = color;
  [self setNeedsLayout];
}
- (void)setActivityIndicatorViewStyle:(UIActivityIndicatorViewStyle)style {
  _activityIndicatorViewStyle = style;
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (void)setHidesWhenStopped:(BOOL)hides {
  _hidesWhenStopped = hides;
  self.hidden = hides && !_animating;
}
- (void)startAnimating {
  if (_animating) return;
  _animating = YES;
  if (_hidesWhenStopped) self.hidden = NO;
  [self setNeedsLayout];
}
- (void)stopAnimating {
  if (!_animating) return;
  _animating = NO;
  if (_hidesWhenStopped) self.hidden = YES;
  for (int i = 0; i < 8; i++) [_spokes[i] removeAllAnimations];
}
// Eight spokes that fade in turn: the renderer runs the animations, nothing here runs per frame.
- (void)layoutSubviews {
  [super layoutSubviews];
  double d = [self _apxSide], c = d / 2, inner = d * 0.26, outer = d * 0.46, w = d * 0.1;
  CGRect b = self.bounds;
  UIColor *color = [self.color resolvedColorWithTraitCollection:self.traitCollection];
  for (int i = 0; i < 8; i++) {
    CAShapeLayer *s = _spokes[i];
    if (!s) {
      s = _spokes[i] = [CAShapeLayer layer];
      s.lineCap = kCALineCapRound;
      [self.layer addSublayer:s];
    }
    double a = i * M_PI / 4 - M_PI / 2;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(c + cos(a) * inner, c + sin(a) * inner)];
    [p addLineToPoint:CGPointMake(c + cos(a) * outer, c + sin(a) * outer)];
    s.frame = CGRectMake((b.size.width - d) / 2, (b.size.height - d) / 2, d, d);
    s.path = p.CGPath;
    s.lineWidth = w;
    s.strokeColor = color.CGColor;
    s.opacity = 0.25 + 0.75 * i / 7.0;
    if (_animating && ![s animationForKey:@"spin"]) {
      CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
      NSMutableArray *values = [NSMutableArray array];
      for (int j = 0; j < 9; j++) [values addObject:@(0.25 + 0.75 * ((i - j + 16) % 8) / 7.0)];
      k.values = values;
      k.calculationMode = kCAAnimationDiscrete;
      k.duration = 0.8;
      k.repeatCount = INFINITY;
      k.removedOnCompletion = NO;
      [s addAnimation:k forKey:@"spin"];
    }
  }
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel {
  return [super accessibilityLabel] ?: _animating ? @"In progress" : @"Progress halted";
}
@end
