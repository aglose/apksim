#import <UIKit/UIKit.h>

@interface PBFieldCell : UITableViewCell
@property(nonatomic, readonly) UITextField *textField;
- (instancetype)initWithCaption:(NSString *)caption;
@end
