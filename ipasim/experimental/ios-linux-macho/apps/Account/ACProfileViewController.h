#import <UIKit/UIKit.h>
#import "ACSession.h"

@interface ACProfileViewController : UITableViewController
- (instancetype)initWithSession:(ACSession *)session;
@end

/// A page of text from the server.
@interface ACPageViewController : UIViewController
- (instancetype)initWithSession:(ACSession *)session title:(NSString *)title path:(NSString *)path;
@end
