#import "TGAppDelegate.h"
#import "TGGame.h"
#import "TGGameStore.h"
#import "TGGameViewController.h"

@interface TGAppDelegate ()
@property (nonatomic, strong) TGGameStore *store;
@property (nonatomic, strong) TGGame *game;
@end

@implementation TGAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.store = [[TGGameStore alloc] initWithUserDefaults:[NSUserDefaults standardUserDefaults]];
    self.game = [self.store loadGame];
    if (!self.game) {
        // The very first game is the same for everybody, so that the hint on the first screen fits it.
        self.game = [[TGGame alloc] initWithSeed:1 best:0];
    }

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.rootViewController = [[TGGameViewController alloc] initWithGame:self.game store:self.store];
    self.window.tintColor = [UIColor colorWithRed:0.56 green:0.48 blue:0.40 alpha:1.0];
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    [self.store saveGame:self.game];
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [self.store saveGame:self.game];
}

@end
