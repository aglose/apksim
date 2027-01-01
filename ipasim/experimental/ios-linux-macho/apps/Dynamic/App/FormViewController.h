#import <UIKit/UIKit.h>
@class DYModel;

// A form made from a model's declared properties: a text field for strings and numbers, a switch for BOOLs.
@interface FormViewController : UITableViewController
- (instancetype)initWithModel:(DYModel *)model;
@end
