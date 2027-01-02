#import <UIKit/UIKit.h>

@interface TripCell : UITableViewCell
@property (nonatomic, weak) IBOutlet UILabel *nameLabel, *daysLabel;
@property (nonatomic, readonly) BOOL awoke;
@end

@interface TripsViewController : UITableViewController
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *trips;
- (IBAction)saveTrip:(UIStoryboardSegue *)segue;
- (IBAction)cancelTrip:(UIStoryboardSegue *)segue;
@end

@interface TripViewController : UIViewController
@property (nonatomic, copy) NSDictionary *trip;
@property (nonatomic, weak) IBOutlet UILabel *titleLabel;
@property (nonatomic, weak) IBOutlet UIView *box;
@end

@interface MapViewController : UIViewController
@property (nonatomic, copy) NSString *place;
@property (nonatomic, weak) IBOutlet UILabel *label;
@end

@interface AddViewController : UIViewController
@property (nonatomic, weak) IBOutlet UITextField *field;
@end

@interface CardViewController : UIViewController {
  __weak IBOutlet UILabel *line;  // as before properties
}
@property (nonatomic, copy) NSString *message;
@end

@interface HelpViewController : UIViewController
@property (nonatomic, weak) IBOutlet UILabel *text;
@end
