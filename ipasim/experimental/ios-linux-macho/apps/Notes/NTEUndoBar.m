#import "NTEUndoBar.h"

static const NSTimeInterval kVisibleSeconds = 6;

@interface NTEUndoBar ()
@property (nonatomic, copy) void (^handler)(void);
@property (nonatomic, weak) NSTimer *timer;
@end

@implementation NTEUndoBar

+ (instancetype)showInView:(UIView *)view message:(NSString *)message actionTitle:(NSString *)actionTitle handler:(void (^)(void))handler {
    for (UIView *old in view.subviews) {
        if ([old isKindOfClass:self]) [old removeFromSuperview];
    }
    NTEUndoBar *bar = [[self alloc] initWithMessage:message actionTitle:actionTitle];
    bar.handler = handler;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:bar];
    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [bar.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [bar.bottomAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.bottomAnchor constant:-12],
        [bar.heightAnchor constraintGreaterThanOrEqualToConstant:48],
    ]];
    [view layoutIfNeeded];
    bar.alpha = 0;
    bar.transform = CGAffineTransformMakeTranslation(0, 60);
    [UIView animateWithDuration:0.25 animations:^{
        bar.alpha = 1;
        bar.transform = CGAffineTransformIdentity;
    }];
    __weak NTEUndoBar *weakBar = bar;
    bar.timer = [NSTimer scheduledTimerWithTimeInterval:kVisibleSeconds repeats:NO block:^(NSTimer *timer) {
        [weakBar dismiss];
    }];
    return bar;
}

- (instancetype)initWithMessage:(NSString *)message actionTitle:(NSString *)actionTitle {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.25 alpha:1]
                                                                         : [UIColor colorWithWhite:0.15 alpha:1];
        }];
        self.layer.cornerRadius = 12;
        self.layer.shadowOpacity = 0.25;
        self.layer.shadowRadius = 8;
        self.layer.shadowOffset = CGSizeMake(0, 2);

        UILabel *label = [[UILabel alloc] init];
        label.text = message;
        label.textColor = [UIColor whiteColor];
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        label.numberOfLines = 0;

        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:actionTitle forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        [button addTarget:self action:@selector(actionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [button setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [button setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ label, button ]];
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 12;
        row.layoutMarginsRelativeArrangement = YES;
        row.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(8, 16, 8, 16);
        row.frame = self.bounds;
        row.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:row];
    }
    return self;
}

- (void)actionTapped:(id)sender {
    void (^handler)(void) = self.handler;
    self.handler = nil;
    [self dismiss];
    if (handler) handler();
}

- (void)dismiss {
    [self.timer invalidate];
    [UIView animateWithDuration:0.2 animations:^{
        self.alpha = 0;
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end
