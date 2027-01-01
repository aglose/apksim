#import "Controls_Private.h"

static const CGFloat kWidth = 51, kHeight = 31, kKnob = 27;

@implementation UISwitch {
  UIView *_track, *_thumb;
}
- (void)_apxSetUp {
  _track = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kWidth, kHeight)];
  _track.layer.cornerRadius = kHeight / 2;
  _thumb = [[UIView alloc] initWithFrame:CGRectMake(2, 2, kKnob, kKnob)];
  _thumb.layer.cornerRadius = kKnob / 2;
  _thumb.layer.shadowOpacity = 0.15;
  _thumb.layer.shadowRadius = 4;
  _thumb.layer.shadowOffset = CGSizeMake(0, 3);
  _track.userInteractionEnabled = _thumb.userInteractionEnabled = NO;
  [self addSubview:_track];
  [self addSubview:_thumb];
  [self _apxUpdate];
}
- (instancetype)initWithFrame:(CGRect)frame {
  frame.size = CGSizeMake(kWidth, kHeight);
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _on = [c decodeBoolForKey:@"UISwitchOn"];
    _onTintColor = [c decodeObjectForKey:@"UISwitchOnTintColor"];
    _thumbTintColor = [c decodeObjectForKey:@"UISwitchThumbTintColor"];
    [self _apxSetUp];
  }
  return self;
}
- (void)setFrame:(CGRect)frame {
  frame.size = CGSizeMake(kWidth, kHeight);
  [super setFrame:frame];
}
- (void)setBounds:(CGRect)bounds {
  bounds.size = CGSizeMake(kWidth, kHeight);
  [super setBounds:bounds];
}
- (CGSize)intrinsicContentSize { return CGSizeMake(kWidth - 2, kHeight); }
- (UILayoutPriority)_apxDefaultHugging:(UILayoutConstraintAxis)axis { return UILayoutPriorityDefaultHigh; }
- (UIEdgeInsets)alignmentRectInsets { return UIEdgeInsetsMake(0, 0, 0, 2); }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(kWidth, kHeight); }

- (void)_apxUpdate {
  _track.backgroundColor = _on ? (_onTintColor ?: UIColor.systemGreenColor) : UIColor.secondarySystemFillColor;
  _thumb.backgroundColor = _thumbTintColor ?: UIColor.whiteColor;
  BOOL right = _on != apx_right_to_left(self);
  _thumb.frame = CGRectMake(right ? kWidth - 2 - kKnob : 2, 2, kKnob, kKnob);
  self.alpha = self.enabled ? 1 : 0.5;
}
- (void)setOn:(BOOL)on { [self setOn:on animated:NO]; }
- (void)setOn:(BOOL)on animated:(BOOL)animated {
  if (on == _on) return;
  _on = on;
  if (animated && self.window) [UIView animateWithDuration:0.2 animations:^{ [self _apxUpdate]; }];
  else [self _apxUpdate];
}
- (void)setOnTintColor:(UIColor *)color {
  _onTintColor = color;
  [self _apxUpdate];
}
- (void)setThumbTintColor:(UIColor *)color {
  _thumbTintColor = color;
  [self _apxUpdate];
}
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [self _apxUpdate];
}
- (UISwitchStyle)style { return UISwitchStyleSliding; }
- (void)setPreferredStyle:(UISwitchStyle)style {
  _preferredStyle = style;
  if (style == UISwitchStyleCheckbox) apx_gap("-[UISwitch setPreferredStyle:]: checkbox style is for the Mac");
}

- (BOOL)_apxActsOnTap { return YES; }
// Moving the thumb is the switch's too, when a view around it recognises pans.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g.view != self && self.tracking && g.numberOfTouches == 1 && [g isKindOfClass:[UIPanGestureRecognizer class]]) {
    CGPoint moved = [(UIPanGestureRecognizer *)g translationInView:self];
    if (fabs(moved.x) > fabs(moved.y)) return NO;
  }
  return [super gestureRecognizerShouldBegin:g];
}
// A tap flips it; a drag across flips it when it ends on the other side.
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  [super endTrackingWithTouch:touch withEvent:event];
  CGRect near = CGRectInset(self.bounds, -30, -30);
  if (!touch || !CGRectContainsPoint(near, [touch locationInView:self])) return;
  [self setOn:!_on animated:YES];
  apx_send_value_changed(self);
}
- (BOOL)accessibilityActivate {
  [self setOn:!_on animated:YES];
  apx_send_value_changed(self);
  return YES;
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityValue { return [super accessibilityValue] ?: (_on ? @"1" : @"0"); }
- (UIAccessibilityTraits)accessibilityTraits { return [super accessibilityTraits] | UIAccessibilityTraitButton; }
@end
