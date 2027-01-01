#import "SKAppDelegate.h"
#import "SKChangeCounter.h"
#import "SKRouter.h"
#import "SKSettings.h"
#import "SKSettingsViewController.h"
#import "UIColor+SKAccent.h"

static void *SKThemeContext = &SKThemeContext;
static void *SKAccentContext = &SKAccentContext;

@implementation SKAppDelegate

- (BOOL)application:(UIApplication *)application willFinishLaunchingWithOptions:(NSDictionary *)options {
    [SKSettings registerDefaults];
    _settings = [[SKSettings alloc] init];
    [SKChangeCounter startCounting];
    return YES;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    SKSettingsViewController *root = [[SKSettingsViewController alloc] initWithSettings:self.settings];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
    navigation.navigationBar.prefersLargeTitles = YES;
    _router = [[SKRouter alloc] initWithNavigationController:navigation settings:self.settings];

    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = navigation;

    // The window follows the settings; the initial option applies them now.
    NSKeyValueObservingOptions now = NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew;
    [self.settings addObserver:self forKeyPath:NSStringFromSelector(@selector(theme)) options:now context:SKThemeContext];
    [self.settings addObserver:self forKeyPath:NSStringFromSelector(@selector(accent)) options:now context:SKAccentContext];
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)dealloc {
    [_settings removeObserver:self forKeyPath:NSStringFromSelector(@selector(theme)) context:SKThemeContext];
    [_settings removeObserver:self forKeyPath:NSStringFromSelector(@selector(accent)) context:SKAccentContext];
}

- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    return [self.router openURL:url];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context == SKThemeContext) {
        self.window.overrideUserInterfaceStyle = (UIUserInterfaceStyle)[change[NSKeyValueChangeNewKey] integerValue];
    } else if (context == SKAccentContext) {
        self.window.tintColor = [UIColor sk_accentNamed:change[NSKeyValueChangeNewKey]];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

@end
