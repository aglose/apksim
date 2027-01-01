// Newer parts of UIKit: arrangements round a fold, menus that the responders fill, bars that scrolling puts away, printers of an extension,
// suggestions and dictation.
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
static UIView *find(UIView *in, BOOL (^is)(UIView *)) {
  if (in.hidden) return nil;
  if (is(in)) return in;
  for (UIView *v in in.subviews) {
    UIView *found = find(v, is);
    if (found) return found;
  }
  return nil;
}
BOOL sees(NSString *text) {
  for (UIWindow *w in UIApplication.sharedApplication.windows)
    if (find(w, ^BOOL(UIView *v) { return [v isKindOfClass:UILabel.class] && [((UILabel *)v).text isEqualToString:text]; })) return YES;
  return NO;
}
UIWindow *window(void) { return ((UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject).windows.firstObject; }
UIViewController *show(UIViewController *vc) {
  window().rootViewController = vc;
  [window() layoutIfNeeded];
  waits(^BOOL { return vc.viewIfLoaded.window != nil; });
  return vc;
}
NSURL *opened;
void arrangements(void);
void menus(void);
void bars(void);
void smaller(void);
void texts(void);
void sharing(void);

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [UIWindow new];
  self.window.rootViewController = [UIViewController new];
  [self.window makeKeyAndVisible];
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    arrangements(), menus(), bars(), smaller(), texts(), sharing();
    NSLog(@"CheckKitNew: %d passed, %d failed", passed, failed);
  }];
  return YES;
}
- (BOOL)application:(UIApplication *)a openURL:(NSURL *)url options:(NSDictionary *)options {
  opened = url;
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
