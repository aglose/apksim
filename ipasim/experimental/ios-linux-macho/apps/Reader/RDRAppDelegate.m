#import "RDRAppDelegate.h"
#import "RDRArticleStore.h"
#import "RDRFeedViewController.h"

@interface RDRAppDelegate ()
@property (nonatomic, strong) RDRArticleStore *store;
@property (nonatomic, strong) UINavigationController *navigationController;
@end

@implementation RDRAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    // The disk part keeps feeds and thumbnails for reading without a connection.
    NSURLCache *cache = [[NSURLCache alloc] initWithMemoryCapacity:4 * 1024 * 1024
                                                      diskCapacity:50 * 1024 * 1024
                                                          diskPath:@"ReaderURLCache"];
    [NSURLCache setSharedURLCache:cache];
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{ @"TextScale" : @1.0 }];

    self.store = [[RDRArticleStore alloc] init];
    RDRFeedViewController *feed = [[RDRFeedViewController alloc] initWithStore:self.store];
    self.navigationController = [[UINavigationController alloc] initWithRootViewController:feed];
    self.navigationController.navigationBar.prefersLargeTitles = YES;

    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.tintColor = [UIColor systemIndigoColor];
    self.window.rootViewController = self.navigationController;
    [self.window makeKeyAndVisible];
    return YES;
}

/// reader://subscribe?url=http://example.com/feed
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    if (![url.host isEqualToString:@"subscribe"]) {
        return NO;
    }
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"url"] && item.value.length > 0) {
            [self.navigationController popToRootViewControllerAnimated:NO];
            [self.store subscribeToFeedAtURL:[NSURL URLWithString:item.value]];
            return YES;
        }
    }
    return NO;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    [self.store save];
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [self.store save];
}

@end
