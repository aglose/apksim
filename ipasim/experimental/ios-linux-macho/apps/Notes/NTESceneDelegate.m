#import "NTESceneDelegate.h"
#import "NTEListViewController.h"
#import "NTENoteStore.h"

@implementation NTESceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;

    UINavigationController *navigation = [[UINavigationController alloc]
        initWithRootViewController:[[NTEListViewController alloc] initWithStore:[NTENoteStore sharedStore]]];
    navigation.navigationBar.prefersLargeTitles = YES;

    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.tintColor = [UIColor systemOrangeColor];
    self.window.rootViewController = navigation;
    [self.window makeKeyAndVisible];
}

- (void)sceneWillResignActive:(UIScene *)scene {
    // The editor saves its text on this notification; what is left is written when the scene enters the background.
    [[NSNotificationCenter defaultCenter] postNotificationName:NTEFlushEditsNotification object:self];
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    UIApplication *application = [UIApplication sharedApplication];
    __block UIBackgroundTaskIdentifier task = [application beginBackgroundTaskWithName:@"save" expirationHandler:^{
        [application endBackgroundTask:task];
        task = UIBackgroundTaskInvalid;
    }];
    [[NTENoteStore sharedStore] saveWithCompletion:^(BOOL saved) {
        if (task != UIBackgroundTaskInvalid) {
            [application endBackgroundTask:task];
            task = UIBackgroundTaskInvalid;
        }
    }];
}

@end
