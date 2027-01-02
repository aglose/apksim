#import "ACAppDelegate.h"
#import "ACLockViewController.h"
#import "ACLoginViewController.h"
#import "ACProfileViewController.h"
#import "ACSession.h"

@interface ACAppDelegate () <ACSessionObserver>
@property (nonatomic, strong) ACSession *session;
@end

@implementation ACAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.session = [[ACSession alloc] init];
    [self.session addObserver:self];
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.tintColor = [UIColor systemIndigoColor];
    self.window.rootViewController = [self rootForState:self.session.state];
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application
{
    [self.session lock]; // before the system takes its picture for the app switcher
}

- (UIViewController *)rootForState:(ACSessionState)state
{
    switch (state) {
        case ACSessionStateLocked:
            return [[ACLockViewController alloc] initWithSession:self.session];
        case ACSessionStateLoggedIn:
            return [[UINavigationController alloc] initWithRootViewController:[[ACProfileViewController alloc] initWithSession:self.session]];
        case ACSessionStateLoggedOut:
            break;
    }
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:[[ACLoginViewController alloc] initWithSession:self.session]];
    if ([ACRegistrationDraft savedDraft]) { // was in the middle of it
        [navigation pushViewController:[[ACRegisterViewController alloc] initWithSession:self.session] animated:NO];
    }
    return navigation;
}

#pragma mark - ACSessionObserver

- (void)session:(ACSession *)session didChangeState:(ACSessionState)state
{
    UIViewController *root = [self rootForState:state];
    if ([UIApplication sharedApplication].applicationState == UIApplicationStateBackground) {
        self.window.rootViewController = root;
        return;
    }
    [UIView transitionWithView:self.window duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        BOOL enabled = [UIView areAnimationsEnabled];
        [UIView setAnimationsEnabled:NO];
        self.window.rootViewController = root;
        [UIView setAnimationsEnabled:enabled];
    } completion:nil];
}

- (void)sessionDidExpire:(ACSession *)session
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Session Expired", nil)
                                                                   message:NSLocalizedString(@"For your security, please log in again.", nil)
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Log In Again", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [session finishExpiry];
    }]];
    UIViewController *root = self.window.rootViewController;
    void (^present)(void) = ^{
        [root presentViewController:alert animated:YES completion:nil];
    };
    root.presentedViewController ? [root dismissViewControllerAnimated:NO completion:present] : present();
}

@end
