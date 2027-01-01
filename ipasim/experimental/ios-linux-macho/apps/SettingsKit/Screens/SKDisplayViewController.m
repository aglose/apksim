#import "SKDisplayViewController.h"
#import "SKSettings.h"
#import "UIControl+SKBlocks.h"

static NSArray<UIContentSizeCategory> *SKSizes(void) {
    return @[
        UIContentSizeCategoryExtraSmall, UIContentSizeCategorySmall, UIContentSizeCategoryMedium, UIContentSizeCategoryLarge,
        UIContentSizeCategoryExtraLarge, UIContentSizeCategoryExtraExtraLarge, UIContentSizeCategoryExtraExtraExtraLarge,
    ];
}

/// Its texts follow the size category of its traits, which the parent overrides.
@interface SKPreviewViewController : UIViewController
@end

@implementation SKPreviewViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    UILabel *title = [[UILabel alloc] init];
    title.text = NSLocalizedString(@"display.preview.title", nil);
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
    UILabel *body = [[UILabel alloc] init];
    body.text = NSLocalizedString(@"display.preview.body", nil);
    body.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UILabel *caption = [[UILabel alloc] init];
    caption.text = @"Aa";
    caption.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[UIFont fontWithName:@"Georgia-Italic" size:20]];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ title, body, caption ]];
    for (UILabel *label in stack.arrangedSubviews) {
        label.numberOfLines = 0;
        label.adjustsFontForContentSizeCategory = YES;
    }
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = UIStackViewSpacingUseSystem;
    stack.layoutMargins = UIEdgeInsetsMake(16, 16, 16, 16);
    stack.layoutMarginsRelativeArrangement = YES;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    self.view.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    self.view.layer.cornerRadius = 10;
    self.view.layer.masksToBounds = YES;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
}

@end

@implementation SKDisplayViewController {
    SKSettings *_settings;
    SKPreviewViewController *_preview;
}

- (instancetype)initWithSettings:(SKSettings *)settings {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _settings = settings;
        self.title = NSLocalizedString(@"display.title", nil);
        self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    _preview = [[SKPreviewViewController alloc] init];
    [self addChildViewController:_preview];
    [self applySize];
    _preview.view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_preview.view];
    [_preview didMoveToParentViewController:self];

    UISlider *slider = [[UISlider alloc] init];
    slider.accessibilityLabel = NSLocalizedString(@"display.size", nil);
    slider.maximumValue = SKSizes().count - 1;
    slider.value = _settings.textSize;
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    __weak typeof(self) weakSelf = self;
    [slider sk_on:UIControlEventValueChanged do:^(UISlider *control) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        NSInteger step = lround(control.value);
        if (!strongSelf || step == strongSelf->_settings.textSize) return;
        strongSelf->_settings.textSize = step;
        [strongSelf applySize];
    }];
    [slider sk_on:UIControlEventTouchUpInside | UIControlEventTouchUpOutside do:^(UISlider *control) {
        [control setValue:roundf(control.value) animated:YES];
    }];
    [self.view addSubview:slider];

    UILayoutGuide *margins = self.view.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_preview.view.topAnchor constraintEqualToSystemSpacingBelowAnchor:margins.topAnchor multiplier:2],
        [_preview.view.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [_preview.view.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [slider.topAnchor constraintEqualToAnchor:_preview.view.bottomAnchor constant:32],
        [slider.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor constant:8],
        [slider.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor constant:-8],
    ]];
}

- (void)applySize {
    NSInteger index = MAX(0, MIN((NSInteger)SKSizes().count - 1, _settings.textSize));
    UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:SKSizes()[index]];
    [self setOverrideTraitCollection:traits forChildViewController:_preview];
}

@end
