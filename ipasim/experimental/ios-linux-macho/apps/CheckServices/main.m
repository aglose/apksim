// Health samples of more than one value, voice shortcuts, preview extensions, file provider domains, and the rest of home, wallet and sign-in.
#import "Check.h"

static int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}
BOOL waits(BOOL (^until)(void)) {
  double slow = atof(getenv("APKSIM_TEST_SLOW") ?: "1") ?: 1;  // as tests/apptest.py has it: emulation, or a busy machine
  for (NSDate *end = [NSDate dateWithTimeIntervalSinceNow:(getenv("CHECKSERVICES_DRIVER") ? 15 : .5) * slow]; !until() && end.timeIntervalSinceNow > 0;)
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  return until();
}
void checkHealth(void);
void checkShortcuts(void);
void checkPreviews(void);
void checkFiles(void);
void checkDomains(void);
void checkKeep(void);
BOOL checkAgain(void);
void checkAudio(void);
void checkPeople(void);
void checkHome(void);
void checkWallet(void);
void checkSignIn(void);

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [UIWindow new];
  self.window.rootViewController = [UIViewController new];
  [self.window makeKeyAndVisible];
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    if (checkAgain()) return NSLog(@"CheckServices: %d passed after a launch, %d failed", passed, failed);
    checkHealth();
    checkShortcuts();
    checkPreviews();
    checkDomains();
    checkFiles();
    checkAudio();
    checkPeople();
    checkHome();
    checkWallet();
    checkSignIn();
    checkKeep();
    NSLog(@"CheckServices: %d passed, %d failed", passed, failed);
  }];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
