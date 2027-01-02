// An app with a scene manifest: the scene's delegate is told what an application's delegate is told without one.
#import <UIKit/UIKit.h>
#include <stdarg.h>
#include <stdio.h>

static void event(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void event(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *s = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
  printf("ev: %s\n", s.UTF8String);
  fflush(stdout);
}

@interface Delegate : UIResponder <UIApplicationDelegate>
@end
@implementation Delegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  event(@"app.didFinish url=%d", options[UIApplicationLaunchOptionsURLKey] != nil);
  for (NSNotificationName n in @[ UIApplicationDidBecomeActiveNotification, UIApplicationDidEnterBackgroundNotification,
                                  UISceneDidActivateNotification, UISceneDidEnterBackgroundNotification ]) {
    [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *note) {
      event(@"note %@", note.name);
    }];
  }
  return YES;
}
- (UISceneConfiguration *)application:(UIApplication *)app
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
  event(@"app.configuration %@ %@", session.role, session.configuration.name);
  return session.configuration;
}
// Never called in an app whose scenes have a delegate.
- (void)applicationDidBecomeActive:(UIApplication *)app { event(@"app.active"); }
- (void)applicationWillResignActive:(UIApplication *)app { event(@"app.resign"); }
- (void)applicationDidEnterBackground:(UIApplication *)app { event(@"app.background"); }
- (void)applicationWillEnterForeground:(UIApplication *)app { event(@"app.foreground"); }
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary *)options {
  event(@"app.open");
  return YES;
}
@end

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation SceneDelegate
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
  UIWindowScene *ws = (UIWindowScene *)scene;
  CGSize s = ws.screen.bounds.size;
  event(@"scene.connect size=%dx%d urls=%lu", (int)s.width, (int)s.height, (unsigned long)options.URLContexts.count);
  UIWindow *lost = [[UIWindow alloc] initWithFrame:ws.screen.bounds];
  lost.rootViewController = [UIViewController new];
  self.window = [[UIWindow alloc] initWithWindowScene:ws];
  UIViewController *root = [UIViewController new];
  root.view.backgroundColor = [UIColor whiteColor];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, 300, 40)];
  l.text = @"A scene";
  [root.view addSubview:l];
  self.window.rootViewController = root;
  [self.window makeKeyAndVisible];
  UIApplication *app = [UIApplication sharedApplication];
  NSString *alert = @"shown";  // the classes from before UIAlertController are not for apps with scenes
  @try {
    [[[UIAlertView alloc] initWithTitle:@"Old" message:nil delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
  } @catch (NSException *e) { alert = e.name; }
  event(@"windows=%lu scenes=%lu mine=%d delegate=%d alert=%@", (unsigned long)ws.windows.count,
        (unsigned long)app.connectedScenes.count, self.window.windowScene == ws, scene.delegate == (id)self, alert);
}
- (void)sceneWillEnterForeground:(UIScene *)s { event(@"scene.foreground"); }
- (void)sceneDidBecomeActive:(UIScene *)s { event(@"scene.active state=%ld", (long)s.activationState); }
- (void)sceneWillResignActive:(UIScene *)s { event(@"scene.resign"); }
- (void)sceneDidEnterBackground:(UIScene *)s { event(@"scene.background state=%ld", (long)s.activationState); }
- (void)scene:(UIScene *)s openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
  event(@"scene.open %@", contexts.anyObject.URL.absoluteString);
}
- (void)windowScene:(UIWindowScene *)s didUpdateCoordinateSpace:(id<UICoordinateSpace>)before
    interfaceOrientation:(UIInterfaceOrientation)o traitCollection:(UITraitCollection *)traits {
  event(@"scene.turned %ld to %ld, %dx%d", (long)o, (long)s.interfaceOrientation, (int)self.window.bounds.size.width,
        (int)self.window.bounds.size.height);
}
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([Delegate class]));
  }
}
