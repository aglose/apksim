// A large title that scrolling puts away, above a table that the bar does not cover: one below an opaque bar, or one that is held by
// the safe area. $PIN is "opaque" or "safe".
#import <UIKit/UIKit.h>

@interface Rows : NSObject <UITableViewDataSource>
@end
@implementation Rows
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 60; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
  c.textLabel.text = [NSString stringWithFormat:@"Row %d", (int)p.row];
  return c;
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@property (strong, nonatomic) Rows *rows;
@property (strong, nonatomic) UITableView *table;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  BOOL opaque = [NSProcessInfo.processInfo.environment[@"PIN"] isEqual:@"opaque"];
  UIViewController *page = [UIViewController new];
  page.title = @"Settings";
  page.view.backgroundColor = UIColor.whiteColor;
  UITableView *t = self.table = [UITableView new];
  self.rows = [Rows new];
  t.accessibilityIdentifier = @"table";
  t.dataSource = self.rows;
  t.translatesAutoresizingMaskIntoConstraints = NO;
  [page.view addSubview:t];
  [NSLayoutConstraint activateConstraints:@[
    [t.topAnchor constraintEqualToAnchor:opaque ? page.view.topAnchor : page.view.safeAreaLayoutGuide.topAnchor],
    [t.bottomAnchor constraintEqualToAnchor:page.view.bottomAnchor],
    [t.leadingAnchor constraintEqualToAnchor:page.view.leadingAnchor], [t.trailingAnchor constraintEqualToAnchor:page.view.trailingAnchor]]];
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:page];
  n.navigationBar.prefersLargeTitles = YES;
  if (opaque) n.navigationBar.translucent = NO;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = n;
  [self.window makeKeyAndVisible];
  [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
    CGRect bar = [n.navigationBar convertRect:n.navigationBar.bounds toView:nil], table = [t convertRect:t.bounds toView:nil];
    NSLog(@"bar to %d, table from %d", (int)CGRectGetMaxY(bar), (int)table.origin.y);
  }];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
