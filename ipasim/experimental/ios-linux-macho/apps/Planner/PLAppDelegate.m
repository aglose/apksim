#import "PLAppDelegate.h"
#import <UserNotifications/UserNotifications.h>
#import "PLAgendaViewController.h"
#import "PLEventStore.h"
#import "PLMonthViewController.h"
#import "PLReminderScheduler.h"
#import "PLRemindersViewController.h"
#import "PLWeekViewController.h"

@interface PLAppDelegate () <UNUserNotificationCenterDelegate>
@property (strong, nonatomic) UITabBarController *tabs;
@property (strong, nonatomic) PLMonthViewController *month;
@end

@implementation PLAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    PLEventStore *store = PLEventStore.defaultStore;
    UNUserNotificationCenter.currentNotificationCenter.delegate = self;

    self.month = [[PLMonthViewController alloc] initWithStore:store];
    NSArray<UIViewController *> *screens = @[
        self.month,
        [[PLWeekViewController alloc] initWithStore:store],
        [[PLAgendaViewController alloc] initWithStore:store],
        [[PLRemindersViewController alloc] initWithScheduler:PLReminderScheduler.sharedScheduler],
    ];
    NSMutableArray *controllers = [NSMutableArray arrayWithCapacity:screens.count];
    for (UIViewController *screen in screens) {
        [controllers addObject:[[UINavigationController alloc] initWithRootViewController:screen]];
    }

    self.tabs = [UITabBarController new];
    self.tabs.viewControllers = controllers;

    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.tintColor = UIColor.systemRedColor;
    self.window.rootViewController = self.tabs;
    [self.window makeKeyAndVisible];
    return YES;
}

/// planner://day/2026-03-08 shows that day.
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options
{
    if (![url.scheme isEqualToString:@"planner"] || ![url.host isEqualToString:@"day"]) return NO;

    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd";
    NSDate *day = [formatter dateFromString:url.lastPathComponent];
    if (day == nil) return NO;

    [self.tabs dismissViewControllerAnimated:NO completion:nil];
    self.tabs.selectedIndex = 0;
    [self.month.navigationController popToRootViewControllerAnimated:NO];
    [self.month showDay:day];
    return YES;
}

#pragma mark - UNUserNotificationCenterDelegate

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler
{
    completionHandler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))completionHandler
{
    NSDate *day = response.notification.date;
    self.tabs.selectedIndex = 0;
    [self.month showDay:day];
    completionHandler();
}

@end
