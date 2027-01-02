#import <UIKit/UIKit.h>

@class BarChartView;

@protocol BarChartViewDelegate <NSObject>
- (void)barChartView:(BarChartView *)chart didSelectBarAtIndex:(NSUInteger)index;
@end

@interface BarChartView : UIView
{
	NSArray *_values;
	NSArray *_labels;
	NSUInteger _selectedIndex;
	id<BarChartViewDelegate> _delegate;
}

/* NSNumbers, from left to right */
@property (nonatomic, copy) NSArray *values;
@property (nonatomic, copy) NSArray *labels;
@property (nonatomic, assign) NSUInteger selectedIndex;
@property (nonatomic, assign) id<BarChartViewDelegate> delegate;

@end
