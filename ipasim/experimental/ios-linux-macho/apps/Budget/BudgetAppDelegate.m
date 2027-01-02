#import "BudgetAppDelegate.h"
#import "ExpenseStore.h"
#import "OverviewViewController.h"

@implementation BudgetAppDelegate

@synthesize window;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
	NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
	store = [[ExpenseStore alloc] initWithPath:[documents stringByAppendingPathComponent:@"expenses.json"]];

	OverviewViewController *overview = [[OverviewViewController alloc] initWithStore:store];
	navigationController = [[UINavigationController alloc] initWithRootViewController:overview];
	[overview release];

	UIWindow *mainWindow = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
	[self setWindow:mainWindow];
	[mainWindow release];
	[window setTintColor:[UIColor colorWithRed:0.0f green:0.48f blue:0.35f alpha:1.0f]];
	[window setRootViewController:navigationController];
	[window makeKeyAndVisible];
	return YES;
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application
{
	NSLog(@"Budget: memory warning");
}

- (void)dealloc
{
	[store release];
	[navigationController release];
	[window release];
	[super dealloc];
}

@end
