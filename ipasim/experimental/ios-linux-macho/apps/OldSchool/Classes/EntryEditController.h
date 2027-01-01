@class FuelEntry;
@protocol EntryEditControllerDelegate;

@interface EntryEditController : UITableViewController <UITextFieldDelegate, UIAlertViewDelegate> {
  id<EntryEditControllerDelegate> delegate;
  FuelEntry *entry_;
  NSArray *fields_;
  UISwitch *fullSwitch_;
  UITextField *invalidField_;
}

@property (nonatomic, assign) id<EntryEditControllerDelegate> delegate;

- (id)initWithVehicle:(NSString *)vehicleOrNil;

@end

@protocol EntryEditControllerDelegate <NSObject>
// entry is nil when the user cancelled. The delegate dismisses the controller.
- (void)entryEditController:(EntryEditController *)controller didFinishWithEntry:(FuelEntry *)entry;
@end
