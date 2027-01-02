// UITextView, the pickers and the old alerts: what can be checked in the process (the Unit page), and pages that
// check.py drives through the control channel. The label at the top shows the callbacks in their order.
#import "Check.h"
#import "Pages.h"

int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) {
    passed++;
    return;
  }
  failed++;
  const char *name = strrchr(file, '/');
  NSLog(@"FAIL %s:%d: %@", name ? name + 1 : file, line, what);
}

@interface CTAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation CTAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[CTPagesController alloc] init];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([CTAppDelegate class]));
  }
}
