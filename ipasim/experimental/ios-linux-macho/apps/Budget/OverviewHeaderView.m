#import "OverviewHeaderView.h"
#import "BarChartView.h"

#define SIDE 16.0f

@implementation OverviewHeaderView

@synthesize previousButton, nextButton, monthLabel, totalLabel, chart;

- (UIButton *)arrowWithTitle:(NSString *)title label:(NSString *)label
{
	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	[button setTitle:title forState:UIControlStateNormal];
	[[button titleLabel] setFont:[UIFont systemFontOfSize:28.0f]];
	[button setAccessibilityLabel:label];
	[self addSubview:button];
	return button;
}

- (id)initWithFrame:(CGRect)frame
{
	if ((self = [super initWithFrame:frame])) {
		previousButton = [[self arrowWithTitle:@"‹" label:NSLocalizedString(@"Previous month", nil)] retain];
		nextButton = [[self arrowWithTitle:@"›" label:NSLocalizedString(@"Next month", nil)] retain];

		monthLabel = [[UILabel alloc] initWithFrame:CGRectZero];
		[monthLabel setFont:[UIFont boldSystemFontOfSize:17.0f]];
		[monthLabel setTextAlignment:NSTextAlignmentCenter];
		[self addSubview:monthLabel];

		totalLabel = [[UILabel alloc] initWithFrame:CGRectZero];
		[totalLabel setFont:[UIFont fontWithName:@"HelveticaNeue-Light" size:34.0f]];
		[totalLabel setTextAlignment:NSTextAlignmentCenter];
		[totalLabel setAdjustsFontSizeToFitWidth:YES];
		[totalLabel setMinimumScaleFactor:0.5f];
		[totalLabel setAccessibilityIdentifier:@"total"];
		[self addSubview:totalLabel];

		chart = [[BarChartView alloc] initWithFrame:CGRectZero];
		[self addSubview:chart];
	}
	return self;
}

- (void)dealloc
{
	[previousButton release];
	[nextButton release];
	[monthLabel release];
	[totalLabel release];
	[chart release];
	[super dealloc];
}

- (CGSize)sizeThatFits:(CGSize)size
{
	return CGSizeMake(size.width, 252.0f);
}

- (void)layoutSubviews
{
	[super layoutSubviews];
	UIEdgeInsets safe = [self safeAreaInsets];
	CGRect area = CGRectInset(UIEdgeInsetsInsetRect([self bounds], UIEdgeInsetsMake(0.0f, safe.left, 0.0f, safe.right)), SIDE, 0.0f);
	CGFloat left = CGRectGetMinX(area), width = CGRectGetWidth(area);
	[previousButton setFrame:CGRectMake(left, 4.0f, 44.0f, 44.0f)];
	[nextButton setFrame:CGRectMake(left + width - 44.0f, 4.0f, 44.0f, 44.0f)];
	[monthLabel setFrame:CGRectMake(left + 44.0f, 4.0f, width - 88.0f, 44.0f)];
	[totalLabel setFrame:CGRectMake(left, 48.0f, width, 44.0f)];
	[chart setFrame:CGRectMake(left, 100.0f, width, 140.0f)];
}

@end
