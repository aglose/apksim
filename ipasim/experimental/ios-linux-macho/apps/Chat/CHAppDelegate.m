#import "CHAppDelegate.h"

#import "CHChatService.h"
#import "CHJoinViewController.h"
#import "CHRoomsViewController.h"

@implementation CHAppDelegate

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
  return [UISceneConfiguration configurationWithName:@"Default Configuration" sessionRole:session.role];
}

@end

@implementation CHSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
  if (![scene isKindOfClass:UIWindowScene.class]) return;
  self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  self.window.tintColor = UIColor.systemTealColor;
  [self showRootAnimated:NO];
  [self.window makeKeyAndVisible];
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(accountDidChange:)
                                             name:CHAccountDidChangeNotification
                                           object:nil];
}

- (void)accountDidChange:(NSNotification *)note {
  [self showRootAnimated:YES];
}

- (void)showRootAnimated:(BOOL)animated {
  UIViewController *root = CHChatService.sharedService.isJoined ? [CHRoomsViewController new] : [CHJoinViewController new];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:root];
  if (!animated) return;
  [UIView transitionWithView:self.window
                    duration:0.3
                     options:UIViewAnimationOptionTransitionCrossDissolve
                  animations:^{}
                  completion:nil];
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
  [CHChatService.sharedService enterForeground];
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
  [CHChatService.sharedService enterBackground];
}

@end
