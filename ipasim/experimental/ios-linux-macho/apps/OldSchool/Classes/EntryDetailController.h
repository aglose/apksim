@class FuelEntry;

@interface EntryDetailController : UITableViewController <UIAlertViewDelegate> {
  FuelEntry *entry_;
  NSArray *rows_;  // of arrays: label, value
}
- (id)initWithEntry:(FuelEntry *)entry;
@end
