#import <UIKit/UIKit.h>

@class WXPagesViewController;

@interface WXAppDelegate : NSObject <UIApplicationDelegate>
{
    UIWindow *_window;
    WXPagesViewController *_pagesController;
}
@property (nonatomic, retain) UIWindow *window;
@end
