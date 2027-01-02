#import <UIKit/UIKit.h>
#import "FTDownload.h"

/// Follows its download by key-value observing for as long as it shows it.
@interface FTDownloadCell : UITableViewCell
@property (strong, nonatomic) FTDownload *download;
@property (copy, nonatomic) void (^buttonHandler)(FTDownload *download);
@end
