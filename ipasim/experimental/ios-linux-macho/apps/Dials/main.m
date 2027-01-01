#import <UIKit/UIKit.h>

#import "DLScreens.h"

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation AppDelegate

static UINavigationController *Tab(UIViewController *screen, NSString *title, NSString *symbol, NSInteger tag) {
	screen.title = title;
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:screen];
	navigation.navigationBar.prefersLargeTitles = NO;
	navigation.tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:[UIImage systemImageNamed:symbol] tag:tag];
	return navigation;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
	UITabBarController *tabs = [UITabBarController new];
	tabs.viewControllers = @[
		Tab([DLDashboardViewController new], @"Dashboard", @"gauge", 0),
		Tab([DLControlsViewController new], @"Controls", @"dial.min", 1),
		Tab([DLEffectsViewController new], @"Effects", @"sparkles", 2),
	];
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; // instruments are dark, whatever the phone is set to
	self.window.tintColor = UIColor.systemTealColor;
	self.window.rootViewController = tabs;
	[self.window makeKeyAndVisible];
	return YES;
}

@end

int main(int argc, char **argv) {
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, @"AppDelegate");
	}
}
