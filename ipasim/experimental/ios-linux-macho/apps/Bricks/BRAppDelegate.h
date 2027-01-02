#import <UIKit/UIKit.h>

@class BRMenuController;

@interface BRAppDelegate : NSObject <UIApplicationDelegate>
{
  UIWindow *window;
  BRMenuController *menuController;
}

@property (nonatomic, retain) UIWindow *window;
@property (nonatomic, retain) BRMenuController *menuController;

@end
