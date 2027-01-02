#import <UIKit/UIKit.h>
#import "ACSession.h"

/// Covers the account until the user is recognized, or logs out to use the password.
@interface ACLockViewController : UIViewController
- (instancetype)initWithSession:(ACSession *)session;
@end
