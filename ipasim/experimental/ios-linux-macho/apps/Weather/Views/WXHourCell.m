#import "WXHourCell.h"

@implementation WXHourCell

@synthesize hourLabel = _hourLabel, iconView = _iconView, temperatureLabel = _temperatureLabel;

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self != nil) {
        _hourLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        [_hourLabel setFont:[UIFont systemFontOfSize:14.0]];
        _temperatureLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        [_temperatureLabel setFont:[UIFont systemFontOfSize:18.0 weight:UIFontWeightMedium]];
        for (UILabel *label in [NSArray arrayWithObjects:_hourLabel, _temperatureLabel, nil]) {
            [label setTextColor:[UIColor whiteColor]];
            [label setTextAlignment:NSTextAlignmentCenter];
            [[self contentView] addSubview:label];
        }
        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        [_iconView setContentMode:UIViewContentModeScaleAspectFit];
        [_iconView setTintColor:[UIColor whiteColor]];
        [[self contentView] addSubview:_iconView];
    }
    return self;
}

- (void)dealloc
{
    [_hourLabel release];
    [_iconView release];
    [_temperatureLabel release];
    [super dealloc];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect bounds = [[self contentView] bounds], top, middle, bottom;
    CGRectDivide(bounds, &top, &middle, 30.0, CGRectMinYEdge);
    CGRectDivide(middle, &bottom, &middle, 34.0, CGRectMaxYEdge);
    [_hourLabel setFrame:top];
    [_iconView setFrame:CGRectInset(middle, 12.0, 6.0)];
    [_temperatureLabel setFrame:bottom];
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    [_iconView setImage:nil];
}

@end
