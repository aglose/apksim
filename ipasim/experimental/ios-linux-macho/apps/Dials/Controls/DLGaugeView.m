#import "DLGaugeView.h"

#define GAUGE_WIDTH 14.0
#define GAUGE_START (0.75 * M_PI)
#define GAUGE_SWEEP (1.5 * M_PI)

static NSString *const FillKey = @"dl.fill";

@interface DLGaugeView () <CAAnimationDelegate>
@end

@implementation DLGaugeView {
	CAShapeLayer *_track, *_arc;
	CAGradientLayer *_fill; // coloured everywhere, shown where its mask, the arc, is
	CATextLayer *_number, *_caption;
}

- (instancetype)initWithFrame:(CGRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	_track = [CAShapeLayer layer];
	_arc = [CAShapeLayer layer];
	for (CAShapeLayer *layer in @[ _track, _arc ]) {
		layer.fillColor = nil;
		layer.lineWidth = GAUGE_WIDTH;
		layer.lineCap = kCALineCapRound;
	}
	_track.strokeColor = [UIColor colorWithWhite:0.22 alpha:1].CGColor;
	_arc.strokeColor = UIColor.blackColor.CGColor;
	_arc.strokeEnd = 0;
	_fill = [CAGradientLayer layer];
	_fill.startPoint = CGPointMake(0, 0.5);
	_fill.endPoint = CGPointMake(1, 0.5);
	_fill.mask = _arc;

	_number = [CATextLayer layer];
	_number.font = (__bridge CFTypeRef)[UIFont boldSystemFontOfSize:26];
	_number.fontSize = 26;
	_number.foregroundColor = UIColor.whiteColor.CGColor;
	_caption = [CATextLayer layer];
	_caption.font = (__bridge CFTypeRef)@"HelveticaNeue";
	_caption.fontSize = 13;
	_caption.foregroundColor = [UIColor colorWithWhite:0.7 alpha:1].CGColor;
	for (CATextLayer *text in @[ _number, _caption ]) {
		text.alignmentMode = kCAAlignmentCenter;
		text.truncationMode = kCATruncationEnd;
		text.contentsScale = UIScreen.mainScreen.scale;
	}
	for (CALayer *layer in @[ _track, _fill, _number, _caption ]) [self.layer addSublayer:layer];
	self.colors = @[ UIColor.systemGreenColor ];
	self.isAccessibilityElement = YES;
	[self showNumber];
	return self;
}

- (CGSize)intrinsicContentSize {
	return CGSizeMake(110, 110);
}

- (void)layoutSubviews {
	[super layoutSubviews];
	[CATransaction begin];
	CATransaction.disableActions = YES;
	CGRect box = self.bounds;
	CGPoint middle = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
	CGFloat radius = MIN(box.size.width, box.size.height) / 2 - GAUGE_WIDTH / 2;
	CGPathRef path = [UIBezierPath bezierPathWithArcCenter:middle radius:radius startAngle:GAUGE_START endAngle:GAUGE_START + GAUGE_SWEEP
	                                             clockwise:YES].CGPath;
	_track.path = _arc.path = path;
	_track.frame = _fill.frame = box;
	_arc.frame = _fill.bounds;
	_number.frame = CGRectMake(0, middle.y - 18, box.size.width, 32);
	_caption.frame = CGRectMake(0, middle.y + 16, box.size.width, 18);
	[CATransaction commit];
}

- (void)setTitle:(NSString *)title {
	_title = [title copy];
	_caption.string = _title;
	self.accessibilityIdentifier = title.lowercaseString;
	[self showNumber];
}

- (void)setColors:(NSArray<UIColor *> *)colors {
	_colors = [colors copy];
	NSMutableArray *refs = [NSMutableArray new];
	for (UIColor *color in colors) [refs addObject:(id)color.CGColor];
	if (refs.count == 1) [refs addObject:refs.firstObject]; // a gradient of one colour draws nothing
	_fill.colors = refs;
}

- (void)showNumber {
	NSString *text = [NSString stringWithFormat:@"%.0f %%", _value * 100];
	[CATransaction begin];
	CATransaction.disableActions = YES; // the layer would fade from text to text
	_number.string = text;
	[CATransaction commit];
	self.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", _title ?: @"Gauge", text];
}

- (void)setValue:(double)value animated:(BOOL)animated completion:(void (^)(BOOL finished))completion {
	_value = MIN(MAX(value, 0), 1);
	[self showNumber];
	// Where the arc is drawn at this moment, not where the last animation was going.
	CGFloat from = [_arc animationForKey:FillKey] ? ((CAShapeLayer *)_arc.presentationLayer).strokeEnd : _arc.strokeEnd;
	[_arc removeAnimationForKey:FillKey];
	[CATransaction begin];
	CATransaction.disableActions = YES;
	_arc.strokeEnd = _value;
	[CATransaction commit];
	if (!animated || !self.window) {
		if (completion) completion(YES);
		return;
	}
	CABasicAnimation *fill = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
	fill.fromValue = @(from);
	fill.toValue = @(_value);
	fill.duration = 0.8;
	fill.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
	fill.delegate = self;
	[fill setValue:completion forKey:@"dl.completion"]; // each animation has its own: this one may replace another
	[_arc addAnimation:fill forKey:FillKey];
}

- (void)animationDidStop:(CAAnimation *)animation finished:(BOOL)finished {
	void (^completion)(BOOL) = [animation valueForKey:@"dl.completion"];
	if (completion) completion(finished);
}

@end
