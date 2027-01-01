#import "FuelLogAppDelegate.h"
#import "FuelStore.h"
#import "RootViewController.h"

@implementation FuelLogAppDelegate

@synthesize window, navigationController;

#pragma mark -
#pragma mark Application lifecycle

+ (void)initialize {
  if (self == [FuelLogAppDelegate class]) {
    NSDictionary *defaults = [NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithInteger:0], @"SortOrder",
                                                                        [NSNumber numberWithInteger:0], @"LaunchCount", nil];
    [[NSUserDefaults standardUserDefaults] registerDefaults:defaults];
  }
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  [defaults setInteger:[defaults integerForKey:@"LaunchCount"] + 1 forKey:@"LaunchCount"];

  window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
  window.backgroundColor = [UIColor whiteColor];
  RootViewController *root = [[RootViewController alloc] initWithStyle:UITableViewStylePlain];
  navigationController = [[UINavigationController alloc] initWithRootViewController:root];
  [root release];
  navigationController.toolbarHidden = NO;
  window.rootViewController = navigationController;
  [window makeKeyAndVisible];
  return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application { [[FuelStore sharedStore] save]; }

- (void)applicationWillTerminate:(UIApplication *)application { [[FuelStore sharedStore] save]; }

- (void)dealloc {
  [navigationController release];
  [window release];
  [super dealloc];
}

@end
