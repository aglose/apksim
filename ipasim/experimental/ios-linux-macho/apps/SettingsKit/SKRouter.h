#import <UIKit/UIKit.h>

@class SKSettings;

/// Opens settingskit://display, settingskit://about and settingskit://account?name=NAME.
@interface SKRouter : NSObject
- (instancetype)initWithNavigationController:(UINavigationController *)navigation settings:(SKSettings *)settings;
- (BOOL)openURL:(NSURL *)url;
@end
