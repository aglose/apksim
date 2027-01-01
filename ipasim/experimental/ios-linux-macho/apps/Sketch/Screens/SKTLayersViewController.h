#import <UIKit/UIKit.h>

@class SKTDocument;

NS_ASSUME_NONNULL_BEGIN

@interface SKTLayersViewController : UITableViewController
- (instancetype)initWithDocument:(SKTDocument *)document;
@end

NS_ASSUME_NONNULL_END
