#import "DLFlipCard.h"
#import "DLScreens.h"

@interface DLEffectsViewController () <CAAnimationDelegate>
@end

@implementation DLEffectsViewController {
	UIView *_box;
	DLFlipCard *_card;
	UIView *_loader;
	CAReplicatorLayer *_dots;
	CALayer *_dot;
	CAEmitterLayer *_confetti;
	UILabel *_status;
	NSArray<UIButton *> *_buttons;
	NSUInteger _shakes, _pulses;
	BOOL _loading;
}

static UIView *Side(NSString *text, UIColor *color) {
	UILabel *side = [UILabel new];
	side.text = text;
	side.font = [UIFont boldSystemFontOfSize:24];
	side.textAlignment = NSTextAlignmentCenter;
	side.textColor = UIColor.whiteColor;
	side.backgroundColor = color;
	side.layer.masksToBounds = YES;
	return side;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.blackColor;

	_box = [UIView new];
	_box.backgroundColor = [UIColor colorWithRed:0.6 green:0.2 blue:1 alpha:1];
	_box.layer.cornerRadius = 12;
	_box.isAccessibilityElement = YES;
	_box.accessibilityLabel = @"Box";

	_card = [[DLFlipCard alloc] initWithFront:Side(@"Front", [UIColor colorWithRed:0 green:0.5 blue:0 alpha:1])
	                                     back:Side(@"Back", [UIColor colorWithRed:0.8 green:0.3 blue:0 alpha:1])];

	// Eight copies of one dot, each fainter than the one before.
	_loader = [UIView new];
	_loader.isAccessibilityElement = YES;
	_loader.accessibilityLabel = @"Loader";
	_dots = [CAReplicatorLayer layer];
	_dots.instanceCount = 8;
	_dots.instanceDelay = 0.1;
	_dots.instanceAlphaOffset = -0.1f;
	_dots.instanceTransform = CATransform3DMakeRotation(M_PI_4, 0, 0, 1);
	_dot = [CALayer layer];
	_dot.backgroundColor = UIColor.whiteColor.CGColor;
	[_dots addSublayer:_dot];
	[_loader.layer addSublayer:_dots];

	_status = [UILabel new];
	_status.text = @"Ready";
	_status.textAlignment = NSTextAlignmentCenter;

	for (UIView *view in @[ _box, _card, _loader, _status ]) [self.view addSubview:view];

	NSMutableArray *buttons = [NSMutableArray new];
	NSDictionary<NSString *, NSString *> *actions = @{
		@"Shake" : @"shake", @"Pulse" : @"pulse", @"Flip" : @"flip", @"Tilt" : @"tilt", @"Load" : @"load:", @"Party" : @"party",
	};
	for (NSString *title in @[ @"Shake", @"Pulse", @"Flip", @"Tilt", @"Load", @"Party" ]) {
		UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
		[button setTitle:title forState:UIControlStateNormal];
		[button addTarget:self action:NSSelectorFromString(actions[title]) forControlEvents:UIControlEventTouchUpInside];
		button.titleLabel.font = [UIFont systemFontOfSize:18];
		button.backgroundColor = UIColor.secondarySystemBackgroundColor;
		button.layer.cornerRadius = 10;
		[self.view addSubview:button];
		[buttons addObject:button];
	}
	_buttons = buttons;
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGRect room = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
	CGFloat x = CGRectGetMidX(room), y = room.origin.y;
	_box.bounds = CGRectMake(0, 0, 80, 80);
	_box.center = CGPointMake(room.size.width / 4, y + 70);
	_loader.bounds = CGRectMake(0, 0, 100, 100);
	_loader.center = CGPointMake(room.size.width * 3 / 4, y + 70);
	[CATransaction begin];
	CATransaction.disableActions = YES;
	_dots.frame = _loader.bounds;
	_dot.frame = CGRectMake(42, 2, 16, 16);
	_dot.cornerRadius = 8;
	[CATransaction commit];
	_card.frame = CGRectMake(x - 120, y + 150, 240, 160);
	_status.frame = CGRectMake(20, y + 330, room.size.width - 40, 30);
	CGFloat width = (room.size.width - 40 - 24) / 3;
	[_buttons enumerateObjectsUsingBlock:^(UIButton *button, NSUInteger i, BOOL *stop) {
		button.frame = CGRectMake(20 + (i % 3) * (width + 12), y + 380 + (i / 3) * 56, width, 44);
	}];
}

- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	if (_loading) [self load:_buttons[4]];
}

#pragma mark Effects

- (void)shake {
	[CATransaction begin];
	CATransaction.completionBlock = ^{ self->_status.text = [NSString stringWithFormat:@"Shaken %lu×", (unsigned long)++self->_shakes]; };
	CAKeyframeAnimation *shake = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
	shake.values = @[ @0, @-14, @14, @-8, @8, @0 ];
	shake.keyTimes = @[ @0, @0.2, @0.45, @0.65, @0.85, @1 ];
	shake.additive = YES; // offsets from wherever the box is
	shake.duration = 0.5;
	[_box.layer addAnimation:shake forKey:@"shake"];
	[CATransaction commit];
}

- (void)pulse {
	CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
	grow.toValue = @1.4;
	CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
	fade.toValue = @0.3;
	CAAnimationGroup *pulse = [CAAnimationGroup animation];
	pulse.animations = @[ grow, fade ];
	pulse.duration = 0.25;
	pulse.autoreverses = YES;
	pulse.repeatCount = 2;
	pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
	pulse.delegate = self;
	[pulse setValue:@"pulse" forKey:@"name"]; // animations take any key
	[_box.layer addAnimation:pulse forKey:@"pulse"];
}

- (void)animationDidStart:(CAAnimation *)animation {
	_status.text = @"Pulsing";
}

- (void)animationDidStop:(CAAnimation *)animation finished:(BOOL)finished {
	if ([[animation valueForKey:@"name"] isEqual:@"pulse"] && finished) {
		_status.text = [NSString stringWithFormat:@"Pulsed %lu×", (unsigned long)++_pulses];
	}
}

- (void)flip {
	__weak DLFlipCard *card = _card;
	UILabel *status = _status;
	[_card flipWithCompletion:^{ status.text = card.isFlipped ? @"Showing the back" : @"Showing the front"; }];
}

- (void)tilt {
	_card.tilt = _card.tilt == 0 ? M_PI_4 : 0;
}

- (void)load:(UIButton *)button {
	_loading = !_loading;
	[button setTitle:_loading ? @"Stop" : @"Load" forState:UIControlStateNormal];
	if (!_loading) {
		[_dot removeAnimationForKey:@"load"];
		return;
	}
	CABasicAnimation *blink = [CABasicAnimation animationWithKeyPath:@"opacity"];
	blink.fromValue = @1;
	blink.toValue = @0.1;
	blink.duration = 0.8;
	blink.repeatCount = HUGE_VALF;
	[_dot addAnimation:blink forKey:@"load"];
}

- (void)party {
	[_confetti removeFromSuperlayer];
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 12)];
	UIImage *paper = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
		[UIColor.whiteColor setFill];
		[context fillRect:CGRectMake(0, 0, 8, 12)];
	}];
	NSMutableArray<CAEmitterCell *> *cells = [NSMutableArray new];
	for (UIColor *color in @[ UIColor.systemRedColor, UIColor.systemYellowColor, UIColor.systemGreenColor, UIColor.systemBlueColor ]) {
		CAEmitterCell *cell = [CAEmitterCell emitterCell];
		cell.contents = (id)paper.CGImage;
		cell.color = color.CGColor;
		cell.birthRate = 20;
		cell.lifetime = 3;
		cell.velocity = 160;
		cell.velocityRange = 60;
		cell.yAcceleration = 120;
		cell.emissionLongitude = M_PI;
		cell.emissionRange = M_PI_4;
		cell.spin = 4;
		cell.spinRange = 6;
		[cells addObject:cell];
	}
	_confetti = [CAEmitterLayer layer];
	_confetti.emitterPosition = CGPointMake(CGRectGetMidX(self.view.bounds), -10);
	_confetti.emitterSize = CGSizeMake(self.view.bounds.size.width, 1);
	_confetti.emitterShape = kCAEmitterLayerLine;
	_confetti.emitterCells = cells;
	_confetti.beginTime = CACurrentMediaTime();
	[self.view.layer addSublayer:_confetti];
	CAEmitterLayer *confetti = _confetti;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		confetti.birthRate = 0;
	});
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		[confetti removeFromSuperlayer];
	});
}

@end
