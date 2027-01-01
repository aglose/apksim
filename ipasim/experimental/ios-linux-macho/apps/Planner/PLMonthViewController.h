#import <UIKit/UIKit.h>

@class PLEventStore;

@interface PLMonthViewController : UIViewController

- (instancetype)initWithStore:(PLEventStore *)store;
- (void)showDay:(NSDate *)day;

@end
