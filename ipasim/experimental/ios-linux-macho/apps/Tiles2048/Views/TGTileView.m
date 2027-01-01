#import "TGTileView.h"
#import "TGBoard.h"
#import "TGTheme.h"

@implementation TGTileView {
    UILabel *_label;
}

- (instancetype)initWithTileID:(NSUInteger)tileID value:(NSInteger)value {
    if ((self = [super initWithFrame:CGRectZero])) {
        _tileID = tileID;
        self.layer.cornerRadius = 6.0;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitStaticText;

        _label = [[UILabel alloc] initWithFrame:CGRectZero];
        _label.textAlignment = NSTextAlignmentCenter;
        _label.adjustsFontSizeToFitWidth = YES;
        _label.minimumScaleFactor = 0.3;
        _label.baselineAdjustment = UIBaselineAdjustmentAlignCenters;
        [self addSubview:_label];

        self.value = value;
    }
    return self;
}

- (void)setValue:(NSInteger)value {
    _value = value;
    _label.text = [NSString stringWithFormat:@"%ld", (long)value];
    _label.textColor = [UIColor tg_tileTextColorForValue:value];
    self.backgroundColor = [UIColor tg_tileColorForValue:value];
    self.accessibilityLabel = _label.text;
}

- (void)setIndex:(NSInteger)index {
    _index = index;
    self.accessibilityIdentifier = [NSString stringWithFormat:@"cell-%ld-%ld", (long)(index / TGBoardSide),
                                                              (long)(index % TGBoardSide)];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = CGRectInset(self.bounds, 5.0, 5.0);
    _label.font = [UIFont tg_roundedFontOfSize:CGRectGetHeight(self.bounds) * 0.48 weight:UIFontWeightBold];
}

@end
