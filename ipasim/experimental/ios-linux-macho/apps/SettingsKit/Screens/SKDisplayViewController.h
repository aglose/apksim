#import <UIKit/UIKit.h>

@class SKSettings;

/// The text size, with a preview that is shown in that size.
@interface SKDisplayViewController : UIViewController
- (instancetype)initWithSettings:(SKSettings *)settings;
@end
