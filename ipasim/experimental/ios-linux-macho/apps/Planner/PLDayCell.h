#import <UIKit/UIKit.h>

@interface PLDayCell : UICollectionViewCell

- (void)showDay:(NSInteger)number today:(BOOL)today inMonth:(BOOL)inMonth events:(NSInteger)events;

@end

/// The weekday names above the grid.
@interface PLWeekdaysView : UICollectionReusableView

- (void)showCalendar:(NSCalendar *)calendar;

@end
