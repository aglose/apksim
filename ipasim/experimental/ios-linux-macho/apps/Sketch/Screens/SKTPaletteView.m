#import "SKTPaletteView.h"

typedef struct {
    __unsafe_unretained NSString *name;
    CGFloat red, green, blue;
} SKTPen;

static const SKTPen SKTPens[] = {
    {@"Ink", 0.11, 0.11, 0.12},    {@"Red", 0.90, 0.22, 0.20},  {@"Orange", 0.95, 0.55, 0.10},
    {@"Green", 0.16, 0.62, 0.31},  {@"Blue", 0.10, 0.30, 0.85}, {@"Eraser", 1, 1, 1},
};

@interface SKTPaletteView ()
@property (nonatomic) NSArray<UIButton *> *swatches;
@property (nonatomic) NSUInteger selectedPen;
@property (nonatomic) UISlider *slider;
@property (nonatomic) UILabel *widthLabel;
@end

@implementation SKTPaletteView

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = UIColor.secondarySystemBackgroundColor;

        NSMutableArray<UIButton *> *swatches = [NSMutableArray new];
        for (NSUInteger i = 0; i < sizeof SKTPens / sizeof *SKTPens; i++) {
            __weak typeof(self) weakSelf = self;
            UIAction *choose = [UIAction actionWithTitle:@"" image:nil identifier:nil handler:^(UIAction *action) {
                weakSelf.selectedPen = i;
                [weakSelf sendActionsForControlEvents:UIControlEventValueChanged];
            }];
            UIButton *swatch = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:choose];
            swatch.backgroundColor = [self colorOfPen:i];
            swatch.accessibilityLabel = SKTPens[i].name;
            swatch.layer.cornerRadius = 18;
            swatch.layer.borderColor = UIColor.separatorColor.CGColor;
            [swatch.widthAnchor constraintEqualToConstant:36].active = YES;
            [swatch.heightAnchor constraintEqualToConstant:36].active = YES;
            [swatches addObject:swatch];
        }
        _swatches = swatches;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:swatches];
        row.distribution = UIStackViewDistributionEqualSpacing;

        _slider = [UISlider new];
        _slider.minimumValue = 2;
        _slider.maximumValue = 40;
        _slider.accessibilityLabel = @"Width";
        [_slider addTarget:self action:@selector(sliderMoved:) forControlEvents:UIControlEventValueChanged];
        _widthLabel = [UILabel new];
        _widthLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
        _widthLabel.textAlignment = NSTextAlignmentRight;
        [_widthLabel.widthAnchor constraintEqualToConstant:48].active = YES;
        UIStackView *widths = [[UIStackView alloc] initWithArrangedSubviews:@[ _slider, _widthLabel ]];
        widths.spacing = 12;

        UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ row, widths ]];
        all.axis = UILayoutConstraintAxisVertical;
        all.spacing = 12;
        all.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:all];
        UILayoutGuide *margins = self.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [all.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [all.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [all.topAnchor constraintEqualToAnchor:margins.topAnchor],
            [all.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
        ]];
        self.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(12, 20, 12, 20);

        self.selectedPen = 0;
        self.width = 8;
    }
    return self;
}

- (UIColor *)colorOfPen:(NSUInteger)i {
    return [UIColor colorWithRed:SKTPens[i].red green:SKTPens[i].green blue:SKTPens[i].blue alpha:1];
}

- (UIColor *)color { return [self colorOfPen:self.selectedPen]; }

- (void)setSelectedPen:(NSUInteger)selectedPen {
    _selectedPen = selectedPen;
    [self.swatches enumerateObjectsUsingBlock:^(UIButton *swatch, NSUInteger i, BOOL *stop) {
        swatch.selected = i == selectedPen;
        swatch.layer.borderWidth = i == selectedPen ? 4 : 1;
        swatch.transform = i == selectedPen ? CGAffineTransformMakeScale(1.15, 1.15) : CGAffineTransformIdentity;
    }];
}

- (void)setWidth:(CGFloat)width {
    _width = width;
    self.slider.value = width;
    self.widthLabel.text = [NSString stringWithFormat:@"%.0f pt", width];
}

- (void)sliderMoved:(UISlider *)slider {
    self.width = round(slider.value);
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

@end
