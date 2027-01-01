#import "DLClockView.h"
#import "DLGaugeView.h"
#import "DLRingLayer.h"
#import "DLScreens.h"

/// What the "sensors" say, one row for each refresh. Real ones would come from a service.
static const double Readings[][3] = {{0.25, 0.50, 0.75}, {0.80, 0.30, 0.76}, {0.10, 0.95, 0.77}, {0.55, 0.60, 0.78}};
enum { ReadingCount = sizeof Readings / sizeof *Readings };

@implementation DLDashboardViewController {
	DLClockView *_clock;
	NSArray<DLGaugeView *> *_gauges;
	DLRingView *_ring;
	UILabel *_status;
	UIView *_banner;
	CAGradientLayer *_bannerGradient;
	NSUInteger _round;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.systemBackgroundColor;

	_clock = [DLClockView new];
	_clock.stopped = NSProcessInfo.processInfo.environment[@"DIALS_CLOCK"] != nil; // set for tests: a still screen
	_gauges = @[ [DLGaugeView new], [DLGaugeView new], [DLGaugeView new] ];
	NSArray<NSString *> *titles = @[ @"Processor", @"Memory", @"Disk" ];
	[_gauges enumerateObjectsUsingBlock:^(DLGaugeView *gauge, NSUInteger i, BOOL *stop) {
		gauge.title = titles[i];
		[gauge setValue:Readings[0][i] animated:NO completion:nil];
	}];
	_gauges[0].colors = @[ [UIColor colorWithRed:0 green:0.8 blue:0.4 alpha:1] ];
	_gauges[1].colors = @[ [UIColor colorWithRed:0.1 green:0.5 blue:1 alpha:1] ];
	_gauges[2].colors = @[ UIColor.yellowColor, UIColor.redColor ];

	UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:_gauges];
	row.distribution = UIStackViewDistributionFillEqually;
	row.spacing = 12;

	// A banner with a gradient, a shadow outside and round corners inside: two layers, as clipping would cut the shadow.
	_banner = [UIView new];
	_banner.layer.shadowColor = [UIColor colorWithRed:0.25 green:0.78 blue:0.88 alpha:1].CGColor;
	_banner.layer.shadowOpacity = 0.8f;
	_banner.layer.shadowRadius = 10;
	_banner.layer.shadowOffset = CGSizeZero;
	_bannerGradient = [CAGradientLayer layer];
	_bannerGradient.colors = @[ (id)[UIColor colorWithRed:0 green:0 blue:1 alpha:1].CGColor,
	                            (id)[UIColor colorWithRed:0 green:1 blue:0 alpha:1].CGColor ];
	_bannerGradient.startPoint = CGPointMake(0, 0.5);
	_bannerGradient.endPoint = CGPointMake(1, 0.5);
	_bannerGradient.locations = @[ @0.25, @0.75 ];
	_bannerGradient.cornerRadius = 14;
	[_banner.layer addSublayer:_bannerGradient];
	_ring = [DLRingView new];
	_status = [UILabel new];
	_status.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
	_status.textColor = UIColor.whiteColor;
	_status.text = @"Not refreshed yet";
	for (UIView *view in @[ _ring, _status ]) {
		view.translatesAutoresizingMaskIntoConstraints = NO;
		[_banner addSubview:view];
		[view.centerYAnchor constraintEqualToAnchor:_banner.centerYAnchor].active = YES;
	}

	UIButtonConfiguration *look = UIButtonConfiguration.filledButtonConfiguration;
	look.title = @"Refresh";
	look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
	look.contentInsets = NSDirectionalEdgeInsetsMake(12, 32, 12, 32);
	__weak DLDashboardViewController *weakSelf = self;
	UIButton *refresh = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *action) {
		[weakSelf refresh];
	}]];

	UIStackView *page = [[UIStackView alloc] initWithArrangedSubviews:@[ _clock, row, _banner, refresh ]];
	page.axis = UILayoutConstraintAxisVertical;
	page.alignment = UIStackViewAlignmentCenter;
	page.spacing = 28;
	page.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:page];
	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[page.topAnchor constraintEqualToAnchor:safe.topAnchor constant:20],
		[page.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
		[page.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
		[_clock.widthAnchor constraintEqualToConstant:200],
		[_clock.heightAnchor constraintEqualToAnchor:_clock.widthAnchor],
		[row.widthAnchor constraintEqualToAnchor:page.widthAnchor],
		[_gauges[0].heightAnchor constraintEqualToAnchor:_gauges[0].widthAnchor],
		[_banner.widthAnchor constraintEqualToAnchor:page.widthAnchor],
		[_banner.heightAnchor constraintEqualToConstant:84],
		[_ring.widthAnchor constraintEqualToConstant:60],
		[_ring.heightAnchor constraintEqualToConstant:60],
		[_ring.trailingAnchor constraintEqualToAnchor:_banner.trailingAnchor constant:-16],
		[_status.leadingAnchor constraintEqualToAnchor:_banner.leadingAnchor constant:20],
		[_status.trailingAnchor constraintLessThanOrEqualToAnchor:_ring.leadingAnchor constant:-8],
	]];
	[self showRing];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	[_banner layoutIfNeeded];
	_bannerGradient.frame = _banner.bounds;
	_banner.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_banner.bounds cornerRadius:14].CGPath;
}

- (void)showRing {
	double sum = 0;
	for (DLGaugeView *gauge in _gauges) sum += gauge.value;
	_ring.progress = sum / _gauges.count;
}

- (void)refresh {
	NSUInteger round = ++_round;
	_status.text = @"Reading…";
	dispatch_group_t all = dispatch_group_create();
	[_gauges enumerateObjectsUsingBlock:^(DLGaugeView *gauge, NSUInteger i, BOOL *stop) {
		dispatch_group_enter(all);
		[gauge setValue:Readings[round % ReadingCount][i] animated:YES completion:^(BOOL finished) { dispatch_group_leave(all); }];
	}];
	[self showRing];
	__weak DLDashboardViewController *weakSelf = self;
	dispatch_group_notify(all, dispatch_get_main_queue(), ^{ [weakSelf refreshed:round]; });
}

- (void)refreshed:(NSUInteger)round {
	if (round != _round) return; // Refresh was tapped again meanwhile
	_status.text = [NSString stringWithFormat:@"Refreshed %lu×", (unsigned long)round];
}

@end
