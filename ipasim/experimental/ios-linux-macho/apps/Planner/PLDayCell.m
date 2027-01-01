#import "PLDayCell.h"

static const CGFloat PLCircle = 32, PLDot = 5;
static const NSInteger PLMaximumDots = 3;

@implementation PLDayCell {
    UILabel *_number;
    CALayer *_circle;
    NSArray<CALayer *> *_dots;
    BOOL _today, _inMonth;
    NSInteger _events;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    if (self = [super initWithFrame:frame]) {
        _circle = [CALayer layer];
        _circle.cornerRadius = PLCircle / 2;
        [self.contentView.layer addSublayer:_circle];

        _number = [[UILabel alloc] initWithFrame:CGRectZero];
        _number.textAlignment = NSTextAlignmentCenter;
        _number.font = [UIFont systemFontOfSize:17];
        [self.contentView addSubview:_number];

        NSMutableArray *dots = [NSMutableArray array];
        for (NSInteger i = 0; i < PLMaximumDots; i++) {
            CALayer *dot = [CALayer layer];
            dot.cornerRadius = PLDot / 2;
            [self.contentView.layer addSublayer:dot];
            [dots addObject:dot];
        }
        _dots = dots;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)showDay:(NSInteger)number today:(BOOL)today inMonth:(BOOL)inMonth events:(NSInteger)events
{
    _number.text = [NSString stringWithFormat:@"%ld", (long)number];
    _today = today;
    _inMonth = inMonth;
    _events = events;
    [self updateColors];
    [self setNeedsLayout];
}

- (void)setSelected:(BOOL)selected
{
    [super setSelected:selected];
    [self updateColors];
}

- (void)tintColorDidChange
{
    [super tintColorDidChange];
    [self updateColors];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous
{
    [super traitCollectionDidChange:previous];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) [self updateColors];
}

- (void)updateColors
{
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    UIColor *fill = self.selected ? (_today ? self.tintColor : UIColor.labelColor) : UIColor.clearColor;
    _circle.backgroundColor = [fill resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    if (self.selected) _number.textColor = _today ? UIColor.whiteColor : UIColor.systemBackgroundColor;
    else if (_today) _number.textColor = self.tintColor;
    else _number.textColor = _inMonth ? UIColor.labelColor : UIColor.tertiaryLabelColor;
    _number.font = _today || self.selected ? [UIFont boldSystemFontOfSize:17] : [UIFont systemFontOfSize:17];
    [_dots enumerateObjectsUsingBlock:^(CALayer *dot, NSUInteger index, BOOL *stop) {
        dot.hidden = (NSInteger)index >= self->_events;
        dot.backgroundColor = [UIColor.secondaryLabelColor resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    }];
    [CATransaction commit];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    CGRect circle = CGRectMake(floor((CGRectGetWidth(bounds) - PLCircle) / 2), 2, PLCircle, PLCircle);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _circle.frame = circle;
    _number.frame = circle;
    NSInteger shown = MIN(_events, PLMaximumDots);
    CGFloat x = CGRectGetMidX(circle) - (shown * PLDot + MAX(0, shown - 1) * 3) / 2;
    for (CALayer *dot in _dots) {
        dot.frame = CGRectMake(x, CGRectGetMaxY(circle) + 2, PLDot, PLDot);
        x += PLDot + 3;
    }
    [CATransaction commit];
}

@end

@implementation PLWeekdaysView {
    NSArray<UILabel *> *_labels;
}

- (void)showCalendar:(NSCalendar *)calendar
{
    if (_labels == nil) {
        NSMutableArray *labels = [NSMutableArray array];
        NSArray<NSString *> *symbols = calendar.veryShortStandaloneWeekdaySymbols;
        NSArray<NSString *> *names = calendar.standaloneWeekdaySymbols;
        for (NSUInteger i = 0; i < symbols.count; i++) {
            NSUInteger weekday = (i + calendar.firstWeekday - 1) % symbols.count;
            UILabel *label = [UILabel new];
            label.text = symbols[weekday];
            label.accessibilityLabel = names[weekday];
            label.textAlignment = NSTextAlignmentCenter;
            label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
            label.textColor = UIColor.secondaryLabelColor;
            [self addSubview:label];
            [labels addObject:label];
        }
        _labels = labels;
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat width = floor(CGRectGetWidth(self.bounds) / MAX(1, _labels.count));
    CGFloat x = floor((CGRectGetWidth(self.bounds) - width * _labels.count) / 2);
    for (UILabel *label in _labels) {
        label.frame = CGRectMake(x, 0, width, CGRectGetHeight(self.bounds));
        x += width;
    }
}

@end
