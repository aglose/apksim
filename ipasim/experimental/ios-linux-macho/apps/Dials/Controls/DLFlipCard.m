#import "DLFlipCard.h"

const CGFloat DLCardDistance = 500; // of the eye, in points

@implementation DLFlipCard {
	UIView *_front, *_back;
}

- (instancetype)initWithFront:(UIView *)front back:(UIView *)back {
	if (!(self = [super initWithFrame:CGRectZero])) return nil;
	_front = front;
	_back = back;
	for (UIView *side in @[ _back, _front ]) {
		side.layer.cornerRadius = 16;
		side.layer.doubleSided = NO; // seen from behind, there is nothing
		[self addSubview:side];
	}
	CATransform3D perspective = CATransform3DIdentity;
	perspective.m34 = -1 / DLCardDistance;
	self.layer.sublayerTransform = perspective;
	[self turnSides];
	return self;
}

- (void)layoutSubviews {
	[super layoutSubviews];
	for (UIView *side in @[ _front, _back ]) {
		side.bounds = self.bounds; // not frame: the sides are turned
		side.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	}
}

- (void)turnSides {
	CGFloat angle = _tilt + (_flipped ? M_PI : 0);
	_front.layer.transform = CATransform3DMakeRotation(angle, 0, 1, 0);
	_back.layer.transform = CATransform3DMakeRotation(angle + M_PI, 0, 1, 0);
	_front.accessibilityElementsHidden = _flipped;
	_back.accessibilityElementsHidden = !_flipped;
	_front.userInteractionEnabled = !_flipped;
	_back.userInteractionEnabled = _flipped;
}

- (void)setTilt:(CGFloat)tilt {
	_tilt = tilt;
	[self turnSides];
}

- (void)flipWithCompletion:(void (^)(void))completion {
	CGFloat from = _tilt + (_flipped ? M_PI : 0);
	_flipped = !_flipped;
	[self turnSides];
	[CATransaction begin];
	CATransaction.completionBlock = completion;
	[@[ _front, _back ] enumerateObjectsUsingBlock:^(UIView *side, NSUInteger i, BOOL *stop) {
		CGFloat start = from + i * M_PI;
		CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.y"];
		turn.fromValue = @(start);
		turn.toValue = @(start + M_PI);
		turn.duration = 0.6;
		turn.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
		[side.layer addAnimation:turn forKey:@"flip"];
	}];
	[CATransaction commit];
}

@end
