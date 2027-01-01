// Controls and tables. The checks that need no finger run at launch, in a window; check.py taps the rest.
#import "check.h"
#include <stdlib.h>
int failures, checks;
UIViewController *demo(void);

NSString *raised(void (^block)(void)) {
  @try {
    block();
  } @catch (NSException *e) {
    return e.name;
  }
  return nil;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UIViewController alloc] init];
  [self.window makeKeyAndVisible];
  tables(self.window);
  controls(self.window);
  direction(self.window);
  // The rest waits for turns of the run loop, which need the app to have started: check.py says when.
  if (!getenv("CHECK_CONTROLLERS")) {  // tests/monkey.py plays on what they leave
    self.window.rootViewController = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? splitDemo() : demo();
    return YES;
  }
  UIButton *start = [UIButton buttonWithType:UIButtonTypeSystem];
  [start setTitle:@"Check controllers" forState:UIControlStateNormal];
  start.frame = CGRectMake(20, 300, 300, 50);
  [start addTarget:self action:@selector(start) forControlEvents:UIControlEventTouchUpInside];
  [self.window.rootViewController.view addSubview:start];
  return YES;
}
// Not in the tap itself: its command has to have an answer within a minute, and the checks take longer on a slow machine.
- (void)start { [self performSelector:@selector(rest) withObject:nil afterDelay:0.1]; }
- (void)rest {
  BOOL pad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
  if (!pad) controllers(self.window);
  private_names(self.window);
  split(self.window);
  self.window.rootViewController = pad ? splitDemo() : demo();
  printf("%s CheckControls: %d checks, %d failed\n", failures ? "FAIL" : "PASS", checks, failures);
  fflush(stdout);
}
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
  }
}
