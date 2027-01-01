#import <UIKit/UIKit.h>

@class PBAddressBook;

@interface PBListViewController : UITableViewController
- (instancetype)initWithAddressBook:(PBAddressBook *)book;
@end
