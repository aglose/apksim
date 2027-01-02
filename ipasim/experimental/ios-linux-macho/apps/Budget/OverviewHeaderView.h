#import <UIKit/UIKit.h>

@class BarChartView;

/* The month with its arrows, the total and the chart, laid out by hand. */
@interface OverviewHeaderView : UIView
{
	UIButton *previousButton;
	UIButton *nextButton;
	UILabel *monthLabel;
	UILabel *totalLabel;
	BarChartView *chart;
}

@property (nonatomic, readonly) UIButton *previousButton;
@property (nonatomic, readonly) UIButton *nextButton;
@property (nonatomic, readonly) UILabel *monthLabel;
@property (nonatomic, readonly) UILabel *totalLabel;
@property (nonatomic, readonly) BarChartView *chart;

@end
