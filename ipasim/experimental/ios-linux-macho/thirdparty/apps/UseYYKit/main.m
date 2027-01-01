#import <UIKit/UIKit.h>

@interface Root : UITableViewController
@end
@implementation Root {
  NSArray<NSArray<NSString *> *> *_rows;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"YYKit";
  _rows = @[
    @[ @"Values", @"ValuesController" ],
    @[ @"Labels", @"LabelController" ],
    @[ @"Text", @"YYTextExample" ],
    @[ @"Feeds", @"YYFeedListExample" ],
    @[ @"Animated images", @"YYImageDisplayExample" ],
    @[ @"Progressive image", @"YYImageProgressiveExample" ],
    @[ @"Web images", @"YYWebImageExample" ],
  ];
  [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"row"];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)_rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"row" forIndexPath:path];
  c.textLabel.text = _rows[(NSUInteger)path.row][0];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path {
  NSArray<NSString *> *row = _rows[(NSUInteger)path.row];
  UIViewController *c = [[NSClassFromString(row[1]) alloc] init];
  c.title = row[0];
  [self.navigationController pushViewController:c animated:YES];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.backgroundColor = UIColor.whiteColor;
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[Root alloc] init]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end
int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
