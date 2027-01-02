#import <UIKit/UIKit.h>

#import "GAGridViewController.h"
#import "GAPhotoLibrary.h"
#import "GAZoomTransition.h"

@interface GAAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) GANavigationDelegate *navigationDelegate;
@end

@implementation GAAppDelegate

- (BOOL)application:(UIApplication *)application willFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
  [appearance configureWithDefaultBackground];
  UINavigationBar.appearance.standardAppearance = appearance;
  UINavigationBar.appearance.scrollEdgeAppearance = appearance;
  return YES;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  GAGridViewController *grid = [[GAGridViewController alloc] initWithLibrary:GAPhotoLibrary.sharedLibrary];
  UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:grid];
  self.navigationDelegate = [[GANavigationDelegate alloc] init];
  navigation.delegate = self.navigationDelegate;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = navigation;
  [self.window makeKeyAndVisible];
  return YES;
}

@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(GAAppDelegate.class));
  }
}
