#import <UIKit/UIKit.h>
#import "BarChartView.h"

@class ExpenseStore, OverviewHeaderView;

@interface OverviewViewController : UITableViewController <BarChartViewDelegate>
{
	ExpenseStore *store;
	NSDate *month;
	NSArray *expenses;
	NSArray *categoryTotals;
	NSDecimalNumber *total;
	OverviewHeaderView *header;
	NSNumberFormatter *currencyFormatter;
	NSNumberFormatter *percentFormatter;
	NSDateFormatter *monthFormatter;
	NSDateFormatter *dayFormatter;
}

- (id)initWithStore:(ExpenseStore *)aStore;

@end
