#import <UIKit/UIKit.h>

@class SKRouter, SKSettings;

@interface SKAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@property (nonatomic, readonly) SKSettings *settings;
@property (nonatomic, readonly) SKRouter *router;
@end
