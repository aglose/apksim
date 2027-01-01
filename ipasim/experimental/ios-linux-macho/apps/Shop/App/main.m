#import <UIKit/UIKit.h>
#import "AccountViewController.h"
#import "BrowseViewController.h"
#import "CartViewController.h"
#import "ShopStore.h"

@interface FCAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation FCAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
  [appearance configureWithDefaultBackground];
  appearance.titleTextAttributes = @{NSForegroundColorAttributeName : [UIColor colorWithRed:0.24 green:0.49 blue:0.35 alpha:1]};
  UINavigationBar.appearance.standardAppearance = appearance;
  UINavigationBar.appearance.scrollEdgeAppearance = appearance;
  return YES;
}
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
  return [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:session.role];
}
@end

@interface FCSceneDelegate : UIResponder <UIWindowSceneDelegate, UITabBarControllerDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation FCSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
  if (![scene isKindOfClass:UIWindowScene.class]) return;
  self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  self.window.tintColor = [UIColor colorWithRed:0.24 green:0.49 blue:0.35 alpha:1];
  UITabBarController *tabs = [UITabBarController new];
  UINavigationController *cart = [self tab:[CartViewController new] title:L(@"tab.cart") image:@"cart" tag:1];
  tabs.viewControllers = @[
    [self tab:[BrowseViewController new] title:L(@"tab.shop") image:@"leaf" tag:0], cart,
    [self tab:[AccountViewController new] title:L(@"tab.account") image:@"person" tag:2]
  ];
  tabs.delegate = self;
  self.window.rootViewController = tabs;
  [self.window makeKeyAndVisible];
  __weak UITabBarItem *item = cart.tabBarItem;
  [ShopStore.shared subscribe:self
                        block:^(ShopState *state, ShopState *previous) {
                          item.badgeValue = state.itemCount ? @(state.itemCount).stringValue : nil;
                        }];
}

- (UINavigationController *)tab:(UIViewController *)root title:(NSString *)title image:(NSString *)image tag:(NSInteger)tag {
  root.title = title;
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
  nav.tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:[UIImage systemImageNamed:image] tag:tag];
  return nav;
}

// A second tap on the shop's tab scrolls it to the top.
- (BOOL)tabBarController:(UITabBarController *)tabs shouldSelectViewController:(UIViewController *)controller {
  if (controller == tabs.selectedViewController && controller.tabBarItem.tag == 0) {
    UINavigationController *nav = (UINavigationController *)controller;
    [(BrowseViewController *)nav.viewControllers.firstObject scrollToTop];
  }
  return YES;
}

@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(FCAppDelegate.class));
  }
}
