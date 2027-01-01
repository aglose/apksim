#import "Controls_Private.h"

@interface ApxStepperHalf : UIView
@property(nonatomic, strong) UIImageView *mark;
@property(nonatomic) BOOL up, off;
@end
@implementation ApxStepperHalf
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return _up ? @"Increment" : @"Decrement"; }
- (UIAccessibilityTraits)accessibilityTraits {
  return UIAccessibilityTraitButton | (_off ? UIAccessibilityTraitNotEnabled : 0);
}
@end

@implementation UIStepper {
  ApxStepperHalf *_halves[2];
  UIView *_line;
  NSMutableDictionary<NSNumber *, UIImage *> *_images[3];
  int _pressed;  // -1, 0, 1
  NSTimer *_repeat;
  int _repeats;
}
- (BOOL)_apxActsOnTap { return YES; }
- (void)_apxSetUp {
  _continuous = _autorepeat = YES;
  _maximumValue = 100;
  _stepValue = 1;
  self.backgroundColor = UIColor.tertiarySystemFillColor;
  self.layer.cornerRadius = 8;
  for (int i = 0; i < 3; i++) _images[i] = [NSMutableDictionary dictionary];
  for (int i = 0; i < 2; i++) {
    ApxStepperHalf *h = _halves[i] = [[ApxStepperHalf alloc] initWithFrame:CGRectZero];
    h.up = i;
    h.userInteractionEnabled = NO;
    h.mark = [[UIImageView alloc] initWithImage:apx_glyph(i ? ApxGlyphPlus : ApxGlyphMinus, 17)];
    h.mark.contentMode = UIViewContentModeCenter;
    [h addSubview:h.mark];
    [self addSubview:h];
  }
  _line = [[UIView alloc] initWithFrame:CGRectZero];
  _line.backgroundColor = UIColor.separatorColor;
  _line.userInteractionEnabled = NO;
  [self addSubview:_line];
}
- (instancetype)initWithFrame:(CGRect)frame {
  frame.size = CGSizeMake(94, 32);
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    if ([c containsValueForKey:@"UIStepperMaximumValue"])
      _maximumValue = [c decodeDoubleForKey:@"UIStepperMaximumValue"];
    if ([c containsValueForKey:@"UIStepperStepValue"]) _stepValue = [c decodeDoubleForKey:@"UIStepperStepValue"];
    _minimumValue = [c decodeDoubleForKey:@"UIStepperMinimumValue"];
    self.value = [c decodeDoubleForKey:@"UIStepperValue"];
  }
  return self;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(94, 32); }
- (UILayoutPriority)_apxDefaultHugging:(UILayoutConstraintAxis)axis { return UILayoutPriorityDefaultHigh; }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(94, 32); }
- (void)setValue:(double)value {
  _value = MIN(_maximumValue, MAX(_minimumValue, value));
  [self setNeedsLayout];
}
- (void)setMinimumValue:(double)value {
  _minimumValue = value;
  if (_maximumValue < value) _maximumValue = value;
  self.value = _value;
}
- (void)setMaximumValue:(double)value {
  _maximumValue = value;
  if (_minimumValue > value) _minimumValue = value;
  self.value = _value;
}
- (void)setStepValue:(double)value {
  if (value <= 0) [NSException raise:NSInvalidArgumentException format:@"UIStepper stepValue must be greater than 0"];
  _stepValue = value;
}
- (void)_apxSet:(UIImage *)image state:(UIControlState)state kind:(int)kind {
  if (image) _images[kind][@(state)] = image;
  else [_images[kind] removeObjectForKey:@(state)];
  [self setNeedsLayout];
}
- (void)setDecrementImage:(UIImage *)image forState:(UIControlState)state { [self _apxSet:image state:state kind:0]; }
- (void)setIncrementImage:(UIImage *)image forState:(UIControlState)state { [self _apxSet:image state:state kind:1]; }
- (void)setBackgroundImage:(UIImage *)image forState:(UIControlState)state { [self _apxSet:image state:state kind:2]; }
- (UIImage *)decrementImageForState:(UIControlState)state { return _images[0][@(state)]; }
- (UIImage *)incrementImageForState:(UIControlState)state { return _images[1][@(state)]; }
- (UIImage *)backgroundImageForState:(UIControlState)state { return _images[2][@(state)]; }
- (BOOL)_apxCan:(int)half {
  return self.enabled && (_wraps || (half ? _value < _maximumValue : _value > _minimumValue));
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  BOOL rtl = apx_right_to_left(self);
  for (int i = 0; i < 2; i++) {
    ApxStepperHalf *h = _halves[i];
    h.frame = CGRectMake((i != rtl) * b.size.width / 2, 0, b.size.width / 2, b.size.height);
    h.mark.frame = h.bounds;
    UIImage *own = _images[i][@(UIControlStateNormal)];
    if (own) h.mark.image = own;
    h.off = ![self _apxCan:i];
    h.mark.tintColor = h.off ? UIColor.tertiaryLabelColor : UIColor.labelColor;
    h.backgroundColor = _pressed == (i ? 1 : -1) ? UIColor.systemFillColor : nil;
    h.layer.cornerRadius = 8;
  }
  _line.frame = CGRectMake(b.size.width / 2 - 0.5, 7, 1, b.size.height - 14);
}
- (BOOL)_apxChange:(int)direction {
  double v = _value + direction * _stepValue;
  if (_wraps) {
    if (v > _maximumValue) v = _minimumValue;
    if (v < _minimumValue) v = _maximumValue;
  }
  v = MIN(_maximumValue, MAX(_minimumValue, v));
  if (v == _value) return NO;
  self.value = v;
  return YES;
}
- (void)accessibilityIncrement {
  if (self.enabled && [self _apxChange:1]) apx_send_value_changed(self);
}
- (void)accessibilityDecrement {
  if (self.enabled && [self _apxChange:-1]) apx_send_value_changed(self);
}
- (int)_apxHalfAt:(CGPoint)p {
  if (!CGRectContainsPoint(CGRectInset(self.bounds, -20, -20), p)) return 0;
  return (p.x >= self.bounds.size.width / 2) != apx_right_to_left(self) ? 1 : -1;
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  _pressed = [self _apxHalfAt:[touch locationInView:self]];
  _repeats = 0;
  [self setNeedsLayout];
  if (_autorepeat) {
    __weak UIStepper *weak = self;
    _repeat = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) { [weak _apxHeld:t]; }];
  }
  return YES;
}
- (void)_apxHeld:(NSTimer *)timer {
  if (!_pressed) return;
  _repeats++;
  if ([self _apxChange:_pressed] && _continuous) apx_send_value_changed(self);
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  int now = [self _apxHalfAt:[touch locationInView:self]];
  if (now != _pressed) {
    _pressed = now;
    [self setNeedsLayout];
  }
  return YES;
}
- (void)_apxStop {
  [_repeat invalidate];
  _repeat = nil;
  _pressed = 0;
  [self setNeedsLayout];
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  int now = [self _apxHalfAt:[touch locationInView:self]];
  BOOL changed = !_repeats && now && now == _pressed && [self _apxChange:now];
  if (changed || (_repeats && !_continuous)) apx_send_value_changed(self);
  [self _apxStop];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event { [self _apxStop]; }
- (void)dealloc { [_repeat invalidate]; }
@end
