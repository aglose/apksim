#import "FTAppDelegate.h"
#import "FTDownloadManager.h"
#import "FTDownloadsViewController.h"
#import "FTFilesViewController.h"

@implementation FTAppDelegate {
	UITabBarController *_tabs;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
	UIViewController *downloads = [[FTDownloadsViewController alloc] initWithManager:FTDownloadManager.defaultManager];
	UIViewController *files = [[FTFilesViewController alloc] initWithFolder:FTDownloadManager.defaultManager.folder];
	UINavigationController *first = [[UINavigationController alloc] initWithRootViewController:downloads];
	first.tabBarItem = [[UITabBarItem alloc] initWithTitle:NSLocalizedString(@"Downloads", nil) image:[UIImage systemImageNamed:@"arrow.down.circle"] tag:0];
	UINavigationController *second = [[UINavigationController alloc] initWithRootViewController:files];
	second.tabBarItem = [[UITabBarItem alloc] initWithTitle:NSLocalizedString(@"Files", nil) image:[UIImage systemImageNamed:@"folder"] tag:1];

	_tabs = [[UITabBarController alloc] init];
	_tabs.viewControllers = @[first, second];
	[NSNotificationCenter.defaultCenter addObserverForName:FTDownloadsDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		NSUInteger active = [note.object activeCount];
		first.tabBarItem.badgeValue = active ? [NSString stringWithFormat:@"%tu", active] : nil;
	}];

	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	self.window.rootViewController = _tabs;
	[self.window makeKeyAndVisible];
	return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
	// Pausing takes a moment, because the resume data comes later.
	__block UIBackgroundTaskIdentifier task = [application beginBackgroundTaskWithExpirationHandler:^{
		[application endBackgroundTask:task];
		task = UIBackgroundTaskInvalid;
	}];
	[FTDownloadManager.defaultManager suspendWithCompletion:^{
		[application endBackgroundTask:task];
		task = UIBackgroundTaskInvalid;
	}];
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
	[FTDownloadManager.defaultManager wake];
}

@end
