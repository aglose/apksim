#import "DLKnob.h"

#define KNOB_RANGE (1.5 * M_PI)

@implementation DLKnob {
	CAGradientLayer *_body;
	CAShapeLayer *_pointer;
	double _before; // for a cancelled touch
}

- (instancetype)initWithFrame:(CGRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	_continuous = YES;
	_body = [CAGradientLayer layer];
	_body.colors = @[ (id)[UIColor colorWithWhite:0.45 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.25 alpha:1].CGColor ];
	_body.shadowOpacity = 0.6f;
	_body.shadowRadius = 8;
	_body.shadowOffset = CGSizeMake(0, 6);
	_pointer = [CAShapeLayer layer];
	[self.layer addSublayer:_body];
	[self.layer addSublayer:_pointer];
	[self colorPointer];
	self.isAccessibilityElement = YES;
	self.accessibilityTraits = UIAccessibilityTraitAdjustable;
	self.accessibilityLabel = @"Volume";
	self.value = 0;
	return self;
}

- (CGSize)intrinsicContentSize {
	return CGSizeMake(180, 180);
}

- (void)layoutSubviews {
	[super layoutSubviews];
	[CATransaction begin];
	CATransaction.disableActions = YES;
	CGRect box = self.bounds;
	_body.frame = CGRectInset(box, 12, 12);
	_body.cornerRadius = _body.bounds.size.width / 2;
	_body.shadowPath = [UIBezierPath bezierPathWithOvalInRect:_body.bounds].CGPath;
	_pointer.bounds = CGRectMake(0, 0, box.size.width, box.size.height);
	_pointer.position = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
	CGRect mark = CGRectMake(CGRectGetMidX(box) - 4, 20, 8, 30);
	_pointer.path = [UIBezierPath bezierPathWithRoundedRect:mark cornerRadius:4].CGPath;
	[CATransaction commit];
}

#pragma mark Value

- (double)angle { // of the pointer, clockwise from the top
	return (_value / 100 - 0.5) * KNOB_RANGE;
}

- (void)setValue:(double)value {
	[self setValue:value animated:NO];
}

- (void)setValue:(double)value animated:(BOOL)animated {
	double old = self.angle;
	_value = MIN(MAX(value, 0), 100);
	self.accessibilityValue = [NSString stringWithFormat:@"%.0f", _value];
	[CATransaction begin];
	CATransaction.disableActions = YES;
	_pointer.transform = CATransform3DMakeRotation(self.angle, 0, 0, 1);
	[CATransaction commit];
	if (animated) {
		// Through the values in between: a transform would take the shorter way, through the gap.
		CAKeyframeAnimation *turn = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
		turn.values = @[ @(old), @((old + self.angle) / 2), @(self.angle) ];
		turn.duration = 0.3;
		turn.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
		[_pointer addAnimation:turn forKey:@"turn"];
	}
}

- (double)valueForPoint:(CGPoint)p {
	double angle = atan2(p.x - CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds) - p.y); // clockwise from the top
	return (angle / KNOB_RANGE + 0.5) * 100;
}

- (void)accessibilityIncrement {
	[self setValue:_value + 10 animated:YES];
	[self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)accessibilityDecrement {
	[self setValue:_value - 10 animated:YES];
	[self sendActionsForControlEvents:UIControlEventValueChanged];
}

#pragma mark Tracking

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
	CGPoint p = [touch locationInView:self];
	CGFloat distance = hypot(p.x - CGRectGetMidX(self.bounds), p.y - CGRectGetMidY(self.bounds));
	if (distance < 20 || distance > self.bounds.size.width / 2) return NO; // no direction there, or beside the knob
	_before = _value;
	[self setValue:[self valueForPoint:p] animated:YES];
	if (_continuous) [self sendActionsForControlEvents:UIControlEventValueChanged];
	return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
	double value = [self valueForPoint:[touch locationInView:self]];
	// It stops at the ends: from 100 the finger cannot go on through the gap to 0.
	if (fabs(value - _value) > 50) return YES;
	self.value = value;
	if (_continuous) [self sendActionsForControlEvents:UIControlEventValueChanged];
	return YES;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
	if (!_continuous) [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
	[self setValue:_before animated:YES];
	[self sendActionsForControlEvents:UIControlEventValueChanged];
}

// A CGColor does not follow the light and dark styles, so it is taken for the view's own style, and again when that changes.
- (void)colorPointer {
	UIColor *color = self.highlighted ? UIColor.systemYellowColor : UIColor.systemTealColor;
	_pointer.fillColor = [color resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
	[super traitCollectionDidChange:previous];
	if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) [self colorPointer];
}

- (void)setHighlighted:(BOOL)highlighted {
	[super setHighlighted:highlighted];
	[self colorPointer];
}

- (void)setEnabled:(BOOL)enabled {
	[super setEnabled:enabled];
	self.alpha = enabled ? 1 : 0.4;
}

@end
