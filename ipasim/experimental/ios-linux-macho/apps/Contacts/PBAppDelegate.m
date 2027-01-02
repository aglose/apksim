#import "PBAppDelegate.h"

#import "PBAddressBook.h"
#import "PBDetailViewController.h"
#import "PBListViewController.h"

@implementation PBAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  [PBAddressBook registerDefaults];
  PBAddressBook *book = [[PBAddressBook alloc] initWithDefaults:[NSUserDefaults standardUserDefaults]];

  PBListViewController *list = [[PBListViewController alloc] initWithAddressBook:book];
  UINavigationController *master = [[UINavigationController alloc] initWithRootViewController:list];
  UINavigationController *detail =
      [[UINavigationController alloc] initWithRootViewController:[[PBDetailViewController alloc] initWithPerson:nil addressBook:book]];

  UISplitViewController *split = [[UISplitViewController alloc] init];
  split.delegate = self;
  split.viewControllers = @[ master, detail ];
  split.preferredDisplayMode = UISplitViewControllerDisplayModeOneBesideSecondary;

  self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
  self.window.rootViewController = split;
  [self.window makeKeyAndVisible];
  return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
  [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - UISplitViewControllerDelegate

- (BOOL)splitViewController:(UISplitViewController *)splitViewController
    collapseSecondaryViewController:(UIViewController *)secondaryViewController
          ontoPrimaryViewController:(UIViewController *)primaryViewController {
  // A phone starts with the list, not with the empty detail screen.
  UINavigationController *navigation = (UINavigationController *)secondaryViewController;
  if (![navigation isKindOfClass:[UINavigationController class]]) return NO;
  PBDetailViewController *detail = (PBDetailViewController *)navigation.topViewController;
  return [detail isKindOfClass:[PBDetailViewController class]] && detail.person == nil;
}

@end
