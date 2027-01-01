#import "Idioms.h"

UIImage *imageOfColor(UIColor *color, CGSize size) {
  UIGraphicsBeginImageContextWithOptions(size, NO, 0);
  CGContextRef context = UIGraphicsGetCurrentContext();
  CGContextSetFillColorWithColor(context, color.CGColor);
  CGContextFillRect(context, CGRectMake(0, 0, size.width, size.height));
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}
UIImage *disc(UIColor *color, CGFloat size) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
  [color setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)] fill];
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  [self setUpAppearance];
  self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
  self.window.backgroundColor = [UIColor whiteColor];
  self.window.rootViewController = [[IdiomTabBarController alloc] init];
  [self.window makeKeyAndVisible];

  // The launch image stays above for a moment, and fades.
  UIImageView *launch = [[UIImageView alloc] initWithFrame:self.window.bounds];
  launch.image = imageOfColor(kThemeColor, CGSizeMake(1, 1));
  launch.accessibilityLabel = @"Launch image";
  launch.isAccessibilityElement = YES;
  [self.window addSubview:launch];
  [self.window bringSubviewToFront:launch];
  [UIView animateWithDuration:0.4 delay:0.6 options:UIViewAnimationOptionCurveEaseOut animations:^{
    launch.alpha = 0;
    launch.layer.transform = CATransform3DScale(CATransform3DIdentity, 1.2, 1.2, 1);
  } completion:^(BOOL finished) { [launch removeFromSuperview]; }];
  return YES;
}
- (void)setUpAppearance {
  UINavigationBar *bar = [UINavigationBar appearance];
  [bar setBarTintColor:kThemeColor];
  [bar setTintColor:[UIColor whiteColor]];
  [bar setTranslucent:NO];
  [bar setTitleTextAttributes:@{
    NSForegroundColorAttributeName : [UIColor whiteColor],
    NSFontAttributeName : [UIFont boldSystemFontOfSize:18]
  }];
  if (@available(iOS 15.0, *)) {
    // Without these the bar of iOS 15 is clear while the list below it is at its top.
    UINavigationBarAppearance *look = [UINavigationBarAppearance new];
    [look configureWithOpaqueBackground];
    look.backgroundColor = kThemeColor;
    look.titleTextAttributes = bar.titleTextAttributes;
    bar.standardAppearance = look;
    bar.scrollEdgeAppearance = look;
  }
  UIBarButtonItem *item = [UIBarButtonItem appearance];
  [item setTitleTextAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:15]} forState:UIControlStateNormal];
  UITabBarItem *tab = [UITabBarItem appearance];
  [tab setTitleTextAttributes:@{
    NSForegroundColorAttributeName : [UIColor grayColor],
    NSFontAttributeName : [UIFont systemFontOfSize:11]
  }
                     forState:UIControlStateNormal];
  [tab setTitleTextAttributes:@{NSForegroundColorAttributeName : kThemeColor} forState:UIControlStateSelected];
  [[UITextField appearance] setTintColor:kThemeColor];
}
- (UIInterfaceOrientationMask)application:(UIApplication *)application
    supportedInterfaceOrientationsForWindow:(UIWindow *)window {
  return UIInterfaceOrientationMaskAllButUpsideDown;
}
- (void)application:(UIApplication *)application
    didRegisterUserNotificationSettings:(UIUserNotificationSettings *)settings {
  NSLog(@"registered for %d with %d categories", (int)settings.types, (int)settings.categories.count);
}
- (void)application:(UIApplication *)application didReceiveLocalNotification:(UILocalNotification *)notification {
  NSLog(@"local notification while %@: %@",
        application.applicationState == UIApplicationStateActive ? @"active" : @"inactive",
        notification.userInfo[@"key"]);
  [[NSNotificationCenter defaultCenter] postNotificationName:@"local" object:notification.alertBody];
}
- (void)application:(UIApplication *)application handleActionWithIdentifier:(NSString *)identifier
    forLocalNotification:(UILocalNotification *)notification completionHandler:(void (^)(void))completionHandler {
  NSLog(@"action %@ of %@", identifier, notification.alertBody);
  completionHandler();
}
@end
