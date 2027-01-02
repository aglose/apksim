// Data, keys and stores in the app's own container: one line per failure, and "DONE" when all parts have ended.
#import "Check.h"

#define PARTS(X) X(ciphers) X(keys) X(identities) X(streams) X(coredata) X(texts) X(sections) \
  X(contacts) X(calendar) X(photos) X(search) X(background) X(buttons)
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
NSString *hex(const void *bytes, size_t n) {
  NSMutableString *s = [NSMutableString string];
  for (size_t i = 0; i < n; i++) [s appendFormat:@"%02x", ((const uint8_t *)bytes)[i]];
  return s;
}
NSData *unhex(const char *text) {
  NSMutableData *d = [NSMutableData data];
  for (; text[0] && text[1]; text += 2) {
    char pair[3] = {text[0], text[1], 0};
    uint8_t b = strtoul(pair, NULL, 16);
    [d appendBytes:&b length:1];
  }
  return d;
}

void unwritable(NSString *store, void (^block)(void)) {  // a folder with something in it is in the file's place
  NSFileManager *files = NSFileManager.defaultManager;
  NSString *path = [NSHomeDirectory() stringByAppendingFormat:@"/Library/.apksim/%@.plist", store], *aside = [path stringByAppendingString:@".aside"];
  CHECK([files moveItemAtPath:path toPath:aside error:NULL]);
  CHECK([files createDirectoryAtPath:[path stringByAppendingPathComponent:@"full"] withIntermediateDirectories:YES attributes:nil error:NULL]);
  block();
  CHECK([files removeItemAtPath:path error:NULL]);
  CHECK([files moveItemAtPath:aside toPath:path error:NULL]);
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.systemBackgroundColor;
  [self.window makeKeyAndVisible];
  [self performSelector:@selector(run) withObject:nil afterDelay:0];  // the main queue does not run inside its own blocks
  return YES;
}
- (void)run {
  const char *only = getenv("DATA_ONLY");
  if ([NSUserDefaults.standardUserDefaults boolForKey:@"stores"]) only = "contacts calendar photos search background buttons";  // the second launch
  if (![NSBundle.mainBundle.preferredLocalizations.firstObject isEqual:@"en"]) only = "sections";
  if (!getenv("P12_NEW")) only = "ciphers keys texts";  // the rest wants the files, servers and permissions of its test, which tests/monkey.py has not
#define RUN(name) \
  if (!only || strstr(only, #name)) { \
    fprintf(stderr, "part " #name "\n"); \
    @autoreleasepool { check_##name(); } \
  }
  PARTS(RUN)
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
  }
}
