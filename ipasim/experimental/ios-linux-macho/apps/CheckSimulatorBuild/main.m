// SIMULATOR (build.py) has this built for the simulator, whose number `@available` then asks for too.
#import <UIKit/UIKit.h>
#import "Part.h"
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
static int failed;
#define CHECK(...) do { if (!(__VA_ARGS__)) { failed++; NSLog(@"FAIL line %d: %s", __LINE__, #__VA_ARGS__); } } while (0)

static uint32_t platform_of(const struct mach_header_64 *h) {  // as the file says
  const struct load_command *c = (const void *)(h + 1);
  for (uint32_t k = 0; k < h->ncmds; k++, c = (const void *)((const char *)c + c->cmdsize))
    if (c->cmd == 0x32) return ((const uint32_t *)c)[2];  // LC_BUILD_VERSION
  return 0;
}
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  CHECK(platform_of((const void *)_dyld_get_image_header(0)) == 7);
  BOOL old = NO, future = NO;
  if (@available(iOS 16, *)) old = YES;
  if (@available(iOS 99, *)) future = YES;
  CHECK(old && !future);
  CHECK([Part new].isNewEnough);
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, 300, 40)];
  label.text = [NSString stringWithFormat:@"%d failed", failed];
  [self.window.rootViewController.view addSubview:label];
  [self.window makeKeyAndVisible];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
