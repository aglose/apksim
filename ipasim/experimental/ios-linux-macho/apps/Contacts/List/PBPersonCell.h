#import <UIKit/UIKit.h>

@class PBPerson;

/// As high as its texts: a long company name takes several lines.
@interface PBPersonCell : UITableViewCell
- (void)showPerson:(PBPerson *)person company:(BOOL)company favourite:(BOOL)favourite;
@end
