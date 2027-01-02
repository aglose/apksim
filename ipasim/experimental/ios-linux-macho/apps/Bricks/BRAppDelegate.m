#import "BRAppDelegate.h"
#import "BRMenuController.h"
#import "BRSound.h"

@implementation BRAppDelegate

@synthesize window, menuController;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
  NSDictionary *defaults = [NSDictionary dictionaryWithObjectsAndKeys:
                            [NSNumber numberWithBool:YES], BRSoundEnabledKey,
                            [NSArray array], BRScoresKey,
                            nil];
  [[NSUserDefaults standardUserDefaults] registerDefaults:defaults];

  self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
  self.menuController = [[[BRMenuController alloc] initWithNibName:nil bundle:nil] autorelease];
  [self.window setRootViewController:self.menuController];
  [self.window makeKeyAndVisible];
  return YES;
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application
{
  [[BRSound sharedSound] unload];
}

- (void)dealloc
{
  [menuController release];
  [window release];
  [super dealloc];
}

@end
