#import <UIKit/UIKit.h>

@class PLReminderScheduler;

/// The notifications that iOS holds for this app.
@interface PLRemindersViewController : UITableViewController

- (instancetype)initWithScheduler:(PLReminderScheduler *)scheduler;

@end
