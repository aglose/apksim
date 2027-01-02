#import <UIKit/UIKit.h>

@class PBAddressBook, PBPerson;

/// Shows a person, and turns into a form while editing. Without a person it is the empty half of the split view.
@interface PBDetailViewController : UITableViewController
@property(nonatomic, readonly) PBPerson *person;
- (instancetype)initWithPerson:(PBPerson *)person addressBook:(PBAddressBook *)book;
@end
