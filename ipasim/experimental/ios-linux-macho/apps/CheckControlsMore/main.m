// Lists, transitions, animations, bars and text of UIKit that the other checks leave out: each page is opened by its name.
#import "more.h"

UIColor *hue(double h) { return [UIColor colorWithHue:h - floor(h) saturation:0.6 brightness:0.9 alpha:1]; }
void after(double seconds, void (^block)(void)) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block); }
CGFloat shownX(UIView *view) { return [view.layer.presentationLayer frame].origin.x; }

@implementation Page
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
}
- (UIButton *)button:(NSString *)title at:(CGRect)frame does:(void (^)(void))action {
  UIButton *b = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *a) { action(); }]];
  b.frame = frame;
  [self.view addSubview:b];
  return b;
}
@end

@interface UIViewController (Root)
+ (UIViewController *)root;  // a page that is shown inside of another controller
@end
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [Page new];
  UILabel *none = [[UILabel alloc] initWithFrame:CGRectMake(40, 100, 200, 30)];
  none.text = @"page none";
  [self.window.rootViewController.view addSubview:none];
  [self.window makeKeyAndVisible];
  return YES;
}
- (BOOL)application:(UIApplication *)a openURL:(NSURL *)url options:(NSDictionary *)options {
  Class c = NSClassFromString([url.host stringByAppendingString:@"Page"]);
  if (!c) return NO;
  [self.window.rootViewController dismissViewControllerAnimated:NO completion:nil];
  UIViewController *page = [c respondsToSelector:@selector(root)] ? [c performSelector:@selector(root)] : [c new];
  self.window.rootViewController = page;
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
