#import "SKTAppDelegate.h"

#import "SKTDocument.h"
#import "SKTSketchViewController.h"

@implementation SKTAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    return YES;
}

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(UISceneConnectionOptions *)options {
    return [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
}

@end

@interface SKTSceneDelegate ()
@property (strong, nonatomic) SKTDocument *document;
@end

@implementation SKTSceneDelegate

- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;

    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                            inDomains:NSUserDomainMask].firstObject;
    self.document = [[SKTDocument alloc] initWithFileURL:[documents URLByAppendingPathComponent:@"Current.sketch"]];

    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    SKTSketchViewController *sketch = [[SKTSketchViewController alloc] initWithDocument:self.document];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:sketch];
    navigation.toolbarHidden = NO;
    self.window.rootViewController = navigation;
    [self.window makeKeyAndVisible];
}

- (void)sceneWillResignActive:(UIScene *)scene {
    [self.document saveIfNeeded];
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    [self.document saveIfNeeded];
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    [self.document saveIfNeeded];
}

@end
