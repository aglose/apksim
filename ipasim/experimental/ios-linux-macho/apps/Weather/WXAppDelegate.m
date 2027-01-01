#import "WXAppDelegate.h"
#import "WXFeedLoader.h"
#import "WXPagesViewController.h"

@implementation WXAppDelegate

@synthesize window = _window;

- (void)dealloc
{
    [_pagesController release];
    [_window release];
    [super dealloc];
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    _pagesController = [[WXPagesViewController alloc] init];
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    [self.window setTintColor:[UIColor whiteColor]];
    [self.window setRootViewController:_pagesController];
    [self.window makeKeyAndVisible];
    return YES;
}

// weather://settings?feed=http://host:port points the app at another forecast service.
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary *)options
{
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSUInteger i = [[components queryItems] indexOfObjectPassingTest:^BOOL(NSURLQueryItem *item, NSUInteger index, BOOL *stop) {
        return [[item name] isEqualToString:@"feed"];
    }];
    if (![[url host] isEqualToString:@"settings"] || [components queryItems] == nil || i == NSNotFound)
        return NO;
    [WXFeedLoader setBaseURL:[NSURL URLWithString:[[[components queryItems] objectAtIndex:i] value]]];
    [_pagesController reloadAllPages];
    return YES;
}

@end
