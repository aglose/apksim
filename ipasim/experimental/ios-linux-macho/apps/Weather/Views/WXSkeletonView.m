#import "WXSkeletonView.h"

@implementation WXSkeletonView

- (id)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        [self setUserInteractionEnabled:NO];
        [self setIsAccessibilityElement:YES];
        [self setAccessibilityLabel:NSLocalizedString(@"Loading forecast", nil)];
        _shine = [[CAGradientLayer alloc] init];
        id dim = (id)[[UIColor colorWithWhite:1.0 alpha:0.18] CGColor], bright = (id)[[UIColor colorWithWhite:1.0 alpha:0.45] CGColor];
        [_shine setColors:[NSArray arrayWithObjects:dim, bright, dim, nil]];
        [_shine setStartPoint:CGPointMake(0.0, 0.5)];
        [_shine setEndPoint:CGPointMake(1.0, 0.5)];
        [_shine setLocations:[NSArray arrayWithObjects:[NSNumber numberWithFloat:0.0], [NSNumber numberWithFloat:0.5], [NSNumber numberWithFloat:1.0], nil]];
        _bars = [[CAShapeLayer alloc] init];
        [_shine setMask:_bars];
        [[self layer] addSublayer:_shine];
    }
    return self;
}

- (void)dealloc
{
    [_shine release];
    [_bars release];
    [super dealloc];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect bounds = [self bounds];
    UIBezierPath *path = [UIBezierPath bezierPath];
    CGFloat middle = CGRectGetMidX(bounds);
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(middle - 80, 24, 160, 30) cornerRadius:8]];
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(middle - 60, 84, 120, 84) cornerRadius:16]];
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(20, 230, bounds.size.width - 40, 100) cornerRadius:14]];
    int row;
    for (row = 0; row < 5; row++)
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(20, 354 + row * 44, bounds.size.width - 40, 24) cornerRadius:8]];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_shine setFrame:bounds];
    [_bars setFrame:bounds];
    [_bars setPath:[path CGPath]];
    [CATransaction commit];
}

- (void)startAnimating
{
    [self setHidden:NO];
    if (UIAccessibilityIsReduceMotionEnabled())
        return;
    CABasicAnimation *run = [CABasicAnimation animationWithKeyPath:@"locations"];
    [run setFromValue:[NSArray arrayWithObjects:[NSNumber numberWithFloat:-1.0], [NSNumber numberWithFloat:-0.5], [NSNumber numberWithFloat:0.0], nil]];
    [run setToValue:[NSArray arrayWithObjects:[NSNumber numberWithFloat:1.0], [NSNumber numberWithFloat:1.5], [NSNumber numberWithFloat:2.0], nil]];
    [run setDuration:1.2];
    [run setRepeatCount:HUGE_VALF];
    [_shine addAnimation:run forKey:@"shine"];
}

- (void)stopAnimating
{
    [_shine removeAnimationForKey:@"shine"];
    [self setHidden:YES];
}

@end
