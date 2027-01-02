#import "DLClockView.h"

@implementation DLClockView {
	CAGradientLayer *_face;
	CAReplicatorLayer *_minuteMarks, *_hourMarks;
	CALayer *_minuteMark, *_hourMark;
	CALayer *_hour, *_minute, *_second;
	CAShapeLayer *_cap;
	NSTimer *_timer;
	NSCalendar *_calendar;
}

static CALayer *Hand(UIColor *color, CGFloat width) {
	CALayer *hand = [CALayer layer];
	hand.backgroundColor = color.CGColor;
	hand.cornerRadius = width / 2;
	hand.anchorPoint = CGPointMake(0.5, 0.85); // turns around a point near its lower end
	hand.shadowOpacity = 0.4f;
	hand.shadowOffset = CGSizeMake(0, 1);
	hand.shadowRadius = 2;
	return hand;
}

- (instancetype)initWithFrame:(CGRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	_timeZone = NSTimeZone.localTimeZone;
	_calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
	_calendar.timeZone = _timeZone;

	_face = [CAGradientLayer layer];
	_face.colors = @[ (id)[UIColor colorWithWhite:0.26 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.12 alpha:1].CGColor ];
	_face.startPoint = CGPointMake(0.5, 0);
	_face.endPoint = CGPointMake(0.5, 1);
	_face.borderColor = [UIColor colorWithWhite:0.45 alpha:1].CGColor;
	_face.borderWidth = 2;
	[self.layer addSublayer:_face];

	// One mark each, and the replicator turns the copies.
	_minuteMark = [CALayer layer];
	_minuteMark.backgroundColor = [UIColor colorWithWhite:0.6 alpha:1].CGColor;
	_minuteMarks = [CAReplicatorLayer layer];
	_minuteMarks.instanceCount = 60;
	_minuteMarks.instanceTransform = CATransform3DMakeRotation(2 * M_PI / 60, 0, 0, 1);
	[_minuteMarks addSublayer:_minuteMark];
	_hourMark = [CALayer layer];
	_hourMark.backgroundColor = UIColor.whiteColor.CGColor;
	_hourMarks = [CAReplicatorLayer layer];
	_hourMarks.instanceCount = 12;
	_hourMarks.instanceTransform = CATransform3DMakeRotation(2 * M_PI / 12, 0, 0, 1);
	[_hourMarks addSublayer:_hourMark];
	[self.layer addSublayer:_minuteMarks];
	[self.layer addSublayer:_hourMarks];

	[self.layer addSublayer:_hour = Hand(UIColor.whiteColor, 7)];
	[self.layer addSublayer:_minute = Hand(UIColor.whiteColor, 5)];
	[self.layer addSublayer:_second = Hand(UIColor.systemOrangeColor, 2)];
	_cap = [CAShapeLayer layer];
	_cap.fillColor = UIColor.systemOrangeColor.CGColor;
	[self.layer addSublayer:_cap];

	self.isAccessibilityElement = YES;
	self.accessibilityIdentifier = @"clock";
	self.accessibilityTraits = UIAccessibilityTraitButton;
	[self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
	return self;
}

- (void)dealloc {
	[_timer invalidate];
}

- (void)layoutSubviews {
	[super layoutSubviews];
	[CATransaction begin];
	CATransaction.disableActions = YES;
	CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height), r = side / 2;
	CGPoint middle = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	for (CALayer *layer in @[ _face, _minuteMarks, _hourMarks ]) {
		layer.bounds = CGRectMake(0, 0, side, side);
		layer.position = middle;
	}
	_face.cornerRadius = r;
	_minuteMark.frame = CGRectMake(r - 0.5, 8, 1, 6);
	_hourMark.frame = CGRectMake(r - 1.5, 8, 3, 12);
	_hour.bounds = CGRectMake(0, 0, 7, r * 0.6);
	_minute.bounds = CGRectMake(0, 0, 5, r * 0.88);
	_second.bounds = CGRectMake(0, 0, 2, r * 0.98);
	for (CALayer *hand in @[ _hour, _minute, _second ]) hand.position = middle;
	_cap.path = [UIBezierPath bezierPathWithArcCenter:middle radius:5 startAngle:0 endAngle:2 * M_PI clockwise:YES].CGPath;
	[CATransaction commit];
	[self showTimeAnimated:NO];
}

- (void)didMoveToWindow {
	[super didMoveToWindow];
	[_timer invalidate];
	_timer = nil;
	if (!self.window) return;
	__weak DLClockView *weakSelf = self;
	_timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { [weakSelf showTimeAnimated:YES]; }];
	_timer.tolerance = 0.1;
	[NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes]; // ticks while the page scrolls, too
}

- (void)setTimeZone:(NSTimeZone *)timeZone {
	_timeZone = timeZone;
	_calendar.timeZone = timeZone;
	[self showTimeAnimated:NO];
}

- (void)setStopped:(BOOL)stopped {
	_stopped = stopped;
	[self showTimeAnimated:YES];
}

- (void)tapped {
	self.stopped = !self.stopped;
}

- (void)showTimeAnimated:(BOOL)animated {
	NSInteger h = 10, m = 9, s = 30;
	if (!_stopped) [_calendar getHour:&h minute:&m second:&s nanosecond:NULL fromDate:[NSDate date]];
	NSString *label = [NSString stringWithFormat:@"%02ld:%02ld:%02ld", (long)h, (long)m, (long)s];
	if ([label isEqualToString:self.accessibilityLabel] && animated) return;
	self.accessibilityLabel = label;

	[CATransaction begin];
	CATransaction.disableActions = !animated;
	CATransaction.animationDuration = 0.15;
	CATransaction.animationTimingFunction = [CAMediaTimingFunction functionWithControlPoints:0.4 :2.1 :0.7 :0.6]; // ticks a bit too far
	_second.affineTransform = CGAffineTransformMakeRotation(s * 2 * M_PI / 60);
	_minute.affineTransform = CGAffineTransformMakeRotation((m + s / 60.0) * 2 * M_PI / 60);
	_hour.affineTransform = CGAffineTransformMakeRotation((h % 12 + m / 60.0) * 2 * M_PI / 12);
	[CATransaction commit];
}

@end
