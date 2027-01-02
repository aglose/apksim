// GameplayKit: all of it is arithmetic, so all is checked in the process.
#import "Check.h"

static int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [UIWindow new];
  self.window.rootViewController = [UIViewController new];
  [self.window makeKeyAndVisible];
  dispatch_async(dispatch_get_main_queue(), ^{
    chances(), entities(), rules(), graphs(), trees(), noises(), players(), agents(), flyers(), meshes();
    NSLog(@"CheckGameplay: %d passed, %d failed", passed, failed);
  });
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
