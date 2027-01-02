// Classes of Foundation, CoreData, Contacts and their neighbours that few apps use. All is checked in the process.
#import "Check.h"

static int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}
BOOL waits(BOOL (^until)(void)) {
  static BOOL vain;
  for (NSDate *end = [NSDate dateWithTimeIntervalSinceNow:vain ? .5 : 10]; !until() && end.timeIntervalSinceNow > 0;)
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  BOOL done = until();
  if (!done) vain = YES;
  return done;
}
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [UIWindow new];
  self.window.rootViewController = [UIViewController new];
  [self.window makeKeyAndVisible];
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    streams();
    markdown();
    values();
    words();
    language();
    events();
    people();
    stores();
    NSLog(@"CheckFoundationRest: %d passed, %d failed", passed, failed);
  }];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
