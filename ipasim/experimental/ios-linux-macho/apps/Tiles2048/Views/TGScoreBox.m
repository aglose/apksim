#import "TGScoreBox.h"
#import "TGTheme.h"

static void *TGScoreContext = &TGScoreContext;

@implementation TGScoreBox {
    UILabel *_titleLabel;
    UILabel *_valueLabel;
    id _object;
    NSString *_keyPath;
    NSNumberFormatter *_formatter;
}

- (instancetype)initWithTitle:(NSString *)title identifier:(NSString *)identifier {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = [UIColor tg_board];
        self.layer.cornerRadius = 6.0;

        _formatter = [[NSNumberFormatter alloc] init];
        _formatter.numberStyle = NSNumberFormatterDecimalStyle;

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.text = title;
        _titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        _titleLabel.textColor = [UIColor tg_colorWithHex:0xEEE4DA];
        _titleLabel.textAlignment = NSTextAlignmentCenter;

        _valueLabel = [[UILabel alloc] init];
        _valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:22.0 weight:UIFontWeightBold];
        _valueLabel.textColor = [UIColor whiteColor];
        _valueLabel.textAlignment = NSTextAlignmentCenter;
        _valueLabel.adjustsFontSizeToFitWidth = YES;
        _valueLabel.minimumScaleFactor = 0.5;
        _valueLabel.accessibilityIdentifier = identifier;
        _valueLabel.text = @"0";

        for (UILabel *label in @[ _titleLabel, _valueLabel ]) {
            label.translatesAutoresizingMaskIntoConstraints = NO;
            [self addSubview:label];
            [label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8.0].active = YES;
            [label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8.0].active = YES;
        }
        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:6.0],
            [_valueLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor],
            [_valueLabel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6.0],
            [self.widthAnchor constraintGreaterThanOrEqualToConstant:76.0],
        ]];
    }
    return self;
}

- (void)dealloc {
    [_object removeObserver:self forKeyPath:_keyPath context:TGScoreContext];
}

- (void)bindToObject:(id)object keyPath:(NSString *)keyPath {
    [_object removeObserver:self forKeyPath:_keyPath context:TGScoreContext];
    _object = object;
    _keyPath = [keyPath copy];
    [_object addObserver:self
              forKeyPath:_keyPath
                 options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
                 context:TGScoreContext];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context != TGScoreContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    NSNumber *old = change[NSKeyValueChangeOldKey], *new = change[NSKeyValueChangeNewKey];
    _valueLabel.text = [_formatter stringFromNumber:new];
    if (old && new.integerValue > old.integerValue && self.window) {
        [self floatGain:new.integerValue - old.integerValue];
    }
}

- (void)floatGain:(NSInteger)gain {
    UILabel *label = [[UILabel alloc] init];
    label.text = [NSString stringWithFormat:@"+%ld", (long)gain];
    label.font = _valueLabel.font;
    label.textColor = [UIColor tg_text];
    label.isAccessibilityElement = NO;
    [label sizeToFit];
    label.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    [self addSubview:label];
    [UIView animateWithDuration:0.6 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        label.center = CGPointMake(label.center.x, label.center.y - 50.0);
        label.alpha = 0.0;
    } completion:^(BOOL finished) {
        [label removeFromSuperview];
    }];
}

@end
