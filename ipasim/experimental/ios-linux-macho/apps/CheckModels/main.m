// Core ML and ARKit, checked by the app itself.
#import "Check.h"

static int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}
BOOL waits(BOOL (^until)(void)) {
  static BOOL vain;
  double slow = atof(getenv("APKSIM_TEST_SLOW") ?: "1") ?: 1;  // as tests/apptest.py has it: emulation, or a busy machine
  for (NSDate *end = [NSDate dateWithTimeIntervalSinceNow:(vain ? .5 : 15) * slow]; !until() && end.timeIntervalSinceNow > 0;)
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  BOOL done = until();
  if (!done) vain = YES;
  return done;
}
void checkValues(void);
void checkModels(void);
void checkNetworks(void);
void checkPrograms(void);
void checkLayers(void);
void checkAR(void);
void checkARViews(UIView *in);

// Runs a part and says how long it took: under emulation the parts that count take long.
#define PART(run) ({ NSDate *from = [NSDate date]; run; NSLog(@"%s: %.1f s", #run, -from.timeIntervalSinceNow); })

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [UIWindow new];
  self.window.rootViewController = [UIViewController new];
  [self.window makeKeyAndVisible];
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    PART(checkValues()), PART(checkModels()), PART(checkNetworks()), PART(checkPrograms()), PART(checkLayers()), PART(checkAR());
    PART(checkARViews(self.window.rootViewController.view));
    NSLog(@"CheckModels: %d passed, %d failed", passed, failed);
  }];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
