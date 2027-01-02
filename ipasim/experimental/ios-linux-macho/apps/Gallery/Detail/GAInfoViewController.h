#import <UIKit/UIKit.h>

#import "GAPixelFilter.h"

@class GAPhoto;

NS_ASSUME_NONNULL_BEGIN

/// What there is to know about a photo, and what PNG and JPEG make of it: both are written to Documents/Exports and read back.
@interface GAInfoViewController : UITableViewController
- (instancetype)initWithPhoto:(GAPhoto *)photo image:(UIImage *)image filter:(GAFilter)filter;
@end

NS_ASSUME_NONNULL_END
