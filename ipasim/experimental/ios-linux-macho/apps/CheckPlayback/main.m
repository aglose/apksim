// What a player hears from its stream beside pictures and sound, and what goes beside it: check.py serves the streams that it makes itself.
#import "Check.h"

#define PARTS(X) X(notes) X(dates) X(live) X(many) X(events) X(asked) X(turns) X(together) X(criteria) X(saved) X(variants) X(modulation) X(metrics) X(loader) X(early) X(nobody) X(stops) X(keys) X(instruments) X(sequences) X(midi) X(edges) X(pieces) X(ends) X(screen) X(depth)
#define DECLARE(name) void check_##name(void);
PARTS(DECLARE)

static int gChecks, gFailed;
void check_result(BOOL ok, const char *file, int line, NSString *what) {
  @synchronized([UIApplication class]) {
    gChecks++;
    if (ok) return;
    gFailed++;
    const char *slash = strrchr(file, '/');
    fprintf(stderr, "FAIL %s:%d %s\n", slash ? slash + 1 : file, line, what.UTF8String);
  }
}
NSString *thrown(void (^block)(void)) {
  @try {
    block();
  } @catch (NSException *e) {
    return e.name;
  }
  return nil;
}
NSURL *remote(NSString *path) { return [NSURL URLWithString:F(@"%s/%@", getenv("CHECKPLAYBACK_HTTP") ?: "http://127.0.0.1:1", path)]; }
BOOL served(void) { return getenv("CHECKPLAYBACK_HTTP") != NULL; }
double slowness(void) {
  const char *s = getenv("CHECKPLAYBACK_SLOW");
  return s ? MAX(1, atof(s)) : 1;
}
void rest(double seconds) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (until.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@end
@implementation AppDelegate {
  UILabel *_label;
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  [self.window makeKeyAndVisible];
  _label = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, 340, 60)];
  _label.numberOfLines = 0;
  _label.text = served() ? @"checking" : @"check.py serves the streams for this app";
  [self.window.rootViewController.view addSubview:_label];
  if (served()) [self performSelector:@selector(checks) withObject:nil afterDelay:0];  // the main queue does not run inside its own blocks
  return YES;
}
- (void)checks {
  const char *only = getenv("CHECKPLAYBACK_ONLY");
#define RUN(name)                                                     \
  if (!only || strstr(only, #name)) {                                 \
    NSDate *began = [NSDate date];                                    \
    NSString *raised = thrown(^{ check_##name(); });                  \
    check_result(!raised, __FILE__, __LINE__, F(@"%s raised %@", #name, raised)); \
    fprintf(stderr, "PART %s %.1f s\n", #name, -began.timeIntervalSinceNow);      \
  }
  PARTS(RUN)
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
  _label.text = @"done";
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
  }
}
