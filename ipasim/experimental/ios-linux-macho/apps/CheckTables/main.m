// Tables and lists in text, menus and what is shared: each page is opened by its name.
#import "more.h"
BOOL gBusy;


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
  UIViewController *page = [c new];
  self.window.rootViewController = page;
  return YES;
}
- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)builder {
  [super buildMenuWithBuilder:builder];
  if (builder.system != UIMenuSystem.mainSystem) return;
  UIKeyCommand *k = [UIKeyCommand commandWithTitle:@"Refresh" image:nil action:@selector(refresh:) input:@"r" modifierFlags:UIKeyModifierCommand propertyList:nil];
  [builder insertSiblingMenu:[UIMenu menuWithTitle:@"Things" image:nil identifier:@"things" options:0 children:@[ k ]] afterMenuForIdentifier:UIMenuFile];
  [builder removeMenuForIdentifier:UIMenuFormat];
  [builder replaceChildrenOfMenuForIdentifier:UIMenuHelp fromChildrenBlock:^NSArray *(NSArray *was) { return @[ k ]; }];
  NSArray *names = [[builder menuForIdentifier:UIMenuRoot].children valueForKey:@"title"];
  NSLog(@"menus %@, %d %d", [names componentsJoinedByString:@" "], [builder menuForIdentifier:UIMenuFormat] == nil, [builder commandForAction:@selector(refresh:) propertyList:nil] == k);
}
- (void)validateCommand:(UICommand *)command {  // only ever says no, as many apps do
  [super validateCommand:command];
  if (gBusy) command.attributes = UIMenuElementAttributesDisabled;
}
- (void)refresh:(id)sender { NSLog(@"refreshed"); }
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
