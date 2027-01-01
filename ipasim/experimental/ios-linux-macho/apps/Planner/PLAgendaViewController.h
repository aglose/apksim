#import <UIKit/UIKit.h>

@class PLEventStore;

/// All events of the last and the next 60 days, by day.
@interface PLAgendaViewController : UITableViewController

- (instancetype)initWithStore:(PLEventStore *)store;

@end
