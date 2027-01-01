#import "DLKnob.h"
#import "DLScreens.h"

@implementation DLControlsViewController {
	DLKnob *_knob;
	UILabel *_volume, *_position;
	UIView *_track, *_ball;
	UISlider *_scrubber;
	UIButton *_play, *_reverse;
	UIViewPropertyAnimator *_animator;
	NSUInteger _changes;
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	[button setTitle:title forState:UIControlStateNormal];
	button.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
	[button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
	return button;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.systemBackgroundColor;

	_knob = [DLKnob new];
	_knob.value = 50;
	[_knob addTarget:self action:@selector(knobTurned:forEvent:) forControlEvents:UIControlEventValueChanged];
	_volume = [UILabel new];
	_volume.font = [UIFont monospacedDigitSystemFontOfSize:28 weight:UIFontWeightLight];
	_volume.accessibilityIdentifier = @"volume";
	_volume.text = @"50";

	UISwitch *mute = [UISwitch new];
	mute.accessibilityLabel = @"Mute";
	[mute addAction:[UIAction actionWithHandler:^(UIAction *action) {
		self->_knob.enabled = !((UISwitch *)action.sender).on;
	}] forControlEvents:UIControlEventValueChanged];
	UILabel *muteLabel = [UILabel new];
	muteLabel.text = @"Muted";
	UIStackView *muteRow = [[UIStackView alloc] initWithArrangedSubviews:@[ muteLabel, mute ]];
	muteRow.spacing = 12;

	_track = [UIView new];
	_track.backgroundColor = UIColor.secondarySystemBackgroundColor;
	_track.layer.cornerRadius = 30;
	_ball = [[UIView alloc] initWithFrame:CGRectMake(6, 6, 48, 48)];
	_ball.layer.cornerRadius = 24;
	[_track addSubview:_ball];
	_scrubber = [UISlider new];
	_scrubber.accessibilityLabel = @"Position";
	[_scrubber addTarget:self action:@selector(scrubbed:) forControlEvents:UIControlEventValueChanged];
	_position = [UILabel new];
	_position.textAlignment = NSTextAlignmentCenter;
	_position.accessibilityIdentifier = @"position";
	_play = [self button:@"Play" action:@selector(play)];
	_reverse = [self button:@"Reverse" action:@selector(playBack)];
	UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[ _play, _reverse ]];
	buttons.distribution = UIStackViewDistributionFillEqually;

	UIStackView *page = [[UIStackView alloc] initWithArrangedSubviews:@[ _knob, _volume, muteRow, _track, _scrubber, _position, buttons ]];
	page.axis = UILayoutConstraintAxisVertical;
	page.alignment = UIStackViewAlignmentCenter;
	page.spacing = 16;
	[page setCustomSpacing:40 afterView:muteRow];
	page.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:page];
	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[page.topAnchor constraintEqualToAnchor:safe.topAnchor constant:20],
		[page.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
		[page.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],
		[_track.heightAnchor constraintEqualToConstant:60],
	]];
	for (UIView *wide in @[ _track, _scrubber, _position, buttons ]) {
		[wide.widthAnchor constraintEqualToAnchor:page.widthAnchor].active = YES;
	}
	[self reset];
}

#pragma mark Knob

- (void)knobTurned:(DLKnob *)knob forEvent:(UIEvent *)event {
	_changes++;
	_volume.text = [NSString stringWithFormat:@"%.0f", knob.value];
}

#pragma mark Animation under control

- (void)reset {
	_animator = nil;
	_ball.transform = CGAffineTransformIdentity;
	_ball.backgroundColor = [UIColor colorWithRed:0 green:0 blue:1 alpha:1];
	_scrubber.value = 0;
	_position.text = @"At the start";
}

/// Paused at its beginning, waiting for the slider or a button.
- (UIViewPropertyAnimator *)animator {
	if (_animator) return _animator;
	[self.view layoutIfNeeded];
	CGFloat way = _track.bounds.size.width - 60;
	UIView *ball = _ball;
	_animator = [[UIViewPropertyAnimator alloc] initWithDuration:1 curve:UIViewAnimationCurveLinear animations:^{
		ball.transform = CGAffineTransformMakeTranslation(way, 0);
		ball.backgroundColor = [UIColor colorWithRed:1 green:0 blue:0 alpha:1];
	}];
	__weak DLControlsViewController *weakSelf = self;
	[_animator addCompletion:^(UIViewAnimatingPosition finalPosition) { [weakSelf stoppedAt:finalPosition]; }];
	[_animator pauseAnimation];
	return _animator;
}

- (void)scrubbed:(UISlider *)slider {
	if (!_animator) _ball.transform = CGAffineTransformIdentity; // from the end, where Play left it
	self.animator.fractionComplete = slider.value;
	_position.text = [NSString stringWithFormat:@"At %.0f %%", slider.value * 100];
}

- (void)play {
	if (!_animator) [self reset];
	self.animator.reversed = NO;
	[self run];
}

- (void)playBack {
	if (!_animator) return;
	_animator.reversed = YES;
	[self run];
}

- (void)run {
	_position.text = @"Running";
	_scrubber.enabled = NO;
	[_animator continueAnimationWithTimingParameters:nil durationFactor:0];
}

- (void)stoppedAt:(UIViewAnimatingPosition)where {
	_animator = nil;
	_scrubber.enabled = YES;
	BOOL end = where == UIViewAnimatingPositionEnd;
	[_scrubber setValue:end ? 1 : 0 animated:YES];
	_position.text = end ? @"At the end" : where == UIViewAnimatingPositionStart ? @"Back at the start" : @"Stopped";
}

@end
