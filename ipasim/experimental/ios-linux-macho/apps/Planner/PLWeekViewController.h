#import <UIKit/UIKit.h>

@class PLEventStore;

/// The seven days of a week as sections. A swipe to the side changes the week.
@interface PLWeekViewController : UIViewController

- (instancetype)initWithStore:(PLEventStore *)store;

@end
