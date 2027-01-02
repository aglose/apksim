// Classes that few apps use and the other checks leave out: each page is opened by its name.
#import "more.h"

void after(double seconds, void (^block)(void)) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block); }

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
- (UILabel *)label:(NSString *)text at:(CGRect)frame {
  UILabel *l = [[UILabel alloc] initWithFrame:frame];
  l.text = text;
  [self.view addSubview:l];
  return l;
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
static NSArray<NSString *> *names(void) { return @[ @"Stores", @"Pictures", @"People", @"Regions", @"Search", @"Glyph", @"Film", @"Paper", @"Motion", @"Sight" ]; }
- (void)show:(NSString *)name {
  [self.window.rootViewController dismissViewControllerAnimated:NO completion:nil];
  self.window.rootViewController = [NSClassFromString([name stringByAppendingString:@"Page"]) new];
}
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  Page *first = [Page new];
  self.window.rootViewController = first;
  [first label:@"page none" at:CGRectMake(40, 60, 200, 30)];
  CGFloat y = 100;
  for (NSString *name in names()) {
    [first button:name at:CGRectMake(40, y, 200, 40) does:^{ [self show:name]; }];
    y += 44;
  }
  [self.window makeKeyAndVisible];
  return YES;
}
- (BOOL)application:(UIApplication *)a openURL:(NSURL *)url options:(NSDictionary *)options {
  if (![names() containsObject:url.host]) return NO;
  [self show:url.host];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
