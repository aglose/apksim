// A tab bar of the app's own, put in with key-value coding, with a raised button in the middle; and a navigation
// controller that hides the tab bar for what it pushes, draws its own back button and still goes back with a swipe.
#import "Idioms.h"

@class RaisedTabBar;
@protocol RaisedTabBarDelegate <UITabBarDelegate>
- (void)tabBarDidClickPlus:(RaisedTabBar *)tabBar;
@end
@interface RaisedTabBar : UITabBar
@property(nonatomic, weak) id<RaisedTabBarDelegate> raisedDelegate;
@property(nonatomic, strong) UIButton *plus;
@end
@implementation RaisedTabBar
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _plus = [UIButton buttonWithType:UIButtonTypeCustom];
    [_plus setBackgroundImage:disc(kThemeColor, 56) forState:UIControlStateNormal];
    [_plus setTitle:@"+" forState:UIControlStateNormal];
    _plus.titleLabel.font = [UIFont systemFontOfSize:32];
    _plus.accessibilityLabel = @"Plus";
    [_plus addTarget:self action:@selector(plusClick) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_plus];
  }
  return self;
}
- (void)plusClick {
  if ([self.raisedDelegate respondsToSelector:@selector(tabBarDidClickPlus:)])
    [self.raisedDelegate tabBarDidClickPlus:self];
}
// The system's buttons make room for the one in the middle.
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat width = self.bounds.size.width / 5;
  NSInteger index = 0;
  Class button = NSClassFromString(@"UITabBarButton");
  for (UIView *child in self.subviews) {
    if (![child isKindOfClass:button]) continue;
    CGRect frame = child.frame;
    frame.size.width = width;
    frame.origin.x = width * index;
    child.frame = frame;
    if (++index == 2) index++;
  }
  self.plus.bounds = CGRectMake(0, 0, 56, 56);
  self.plus.center = CGPointMake(self.bounds.size.width / 2, 12);
  [self bringSubviewToFront:self.plus];
}
// Its upper half is above the bar.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  if (!self.hidden && self.alpha > 0.01) {
    CGPoint p = [self convertPoint:point toView:self.plus];
    if ([self.plus pointInside:p withEvent:event]) return self.plus;
  }
  return [super hitTest:point withEvent:event];
}
@end

// A navigation bar of the app's own, too.
@interface IdiomNavigationBar : UINavigationBar
@property(nonatomic, strong) UIView *stripe;
@end
@implementation IdiomNavigationBar
- (void)layoutSubviews {
  [super layoutSubviews];
  if (!self.stripe) {
    self.stripe = [UIView new];
    self.stripe.backgroundColor = [UIColor yellowColor];
    [self addSubview:self.stripe];
  }
  self.stripe.frame = CGRectMake(0, self.bounds.size.height - 3, self.bounds.size.width, 3);
}
@end

@interface IdiomNavigationController () <UIGestureRecognizerDelegate, UINavigationControllerDelegate>
@end
@implementation IdiomNavigationController
- (void)viewDidLoad {
  [super viewDidLoad];
  [self setValue:[[IdiomNavigationBar alloc] init] forKeyPath:@"navigationBar"];
  self.interactivePopGestureRecognizer.delegate = self;
}
- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated {
  if (self.childViewControllers.count > 0) {
    viewController.hidesBottomBarWhenPushed = YES;
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    [back setTitle:@"Return" forState:UIControlStateNormal];
    back.titleLabel.font = [UIFont systemFontOfSize:16];
    back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [back sizeToFit];
    [back addTarget:self action:@selector(back) forControlEvents:UIControlEventTouchUpInside];
    viewController.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:back];
  }
  [super pushViewController:viewController animated:animated];
}
- (void)back { [self popViewControllerAnimated:YES]; }
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
  return self.childViewControllers.count > 1;
}
@end

@interface PlusViewController : UIViewController
@end
@implementation PlusViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.6];
  UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
  close.frame = CGRectMake(40, 300, 200, 44);
  [close setTitle:@"Close it" forState:UIControlStateNormal];
  [close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:close];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

@interface IdiomTabBarController () <RaisedTabBarDelegate, UITabBarControllerDelegate>
@end
@implementation IdiomTabBarController
- (void)viewDidLoad {
  [super viewDidLoad];
  RaisedTabBar *tabBar = [[RaisedTabBar alloc] init];
  tabBar.raisedDelegate = self;
  [self setValue:tabBar forKeyPath:@"tabBar"];
  self.delegate = self;
  self.tabBar.translucent = NO;
  [self addChild:[MenuViewController new] title:@"Home" color:RGB(120, 120, 120)];
  [self addChild:[AlertsViewController new] title:@"Alerts" color:RGB(60, 120, 60)];
  [self addChild:[FadeViewController new] title:@"Fade" color:RGB(60, 60, 160)];
  [self addChild:[KeysViewController new] title:@"Keys" color:RGB(160, 60, 160)];
}
- (void)addChild:(UIViewController *)child title:(NSString *)title color:(UIColor *)color {
  child.title = title;
  child.tabBarItem.image = [disc(color, 24) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
  child.tabBarItem.selectedImage = [disc(kThemeColor, 24) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
  [self addChildViewController:[[IdiomNavigationController alloc] initWithRootViewController:child]];
}
- (void)tabBarDidClickPlus:(RaisedTabBar *)tabBar {
  PlusViewController *plus = [PlusViewController new];
  plus.modalPresentationStyle = UIModalPresentationOverCurrentContext;
  [self presentViewController:plus animated:YES completion:nil];
}
// The picture of a tab jumps when it is chosen: the button is found through the item.
- (void)tabBarController:(UITabBarController *)controller didSelectViewController:(UIViewController *)viewController {
  UIView *button = [viewController.tabBarItem valueForKey:@"view"];
  CAKeyframeAnimation *bounce = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
  bounce.values = @[ @1.0, @1.3, @0.9, @1.0 ];
  bounce.duration = 0.3;
  for (UIView *v in button.subviews)
    if ([v isKindOfClass:NSClassFromString(@"UITabBarSwappableImageView")]) {
      [v.layer addAnimation:bounce forKey:nil];
      NSLog(@"bounced %@", viewController.tabBarItem.title);
    }
}
@end

@implementation MenuViewController
static NSArray *entries(void) {
  return @[
    @[ @"Guards", @"GuardsViewController" ], @[ @"Swizzles", @"SwizzlesViewController" ],
    @[ @"Windows", @"WindowsViewController" ], @[ @"Fields", @"FieldsViewController" ],
    @[ @"Pages", @"PagesViewController" ], @[ @"Cells", @"CellsViewController" ],
    @[ @"List", @"OldListViewController" ], @[ @"Banner", @"BannerViewController" ],
    @[ @"Drawer", @"DrawerViewController" ], @[ @"Form", @"FormViewController" ],
    @[ @"Old names", @"OldViewController" ],
            @[ @"More", @"MoreViewController" ]
  ];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.tableFooterView = [UIView new];
  [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"cell"];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return entries().count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];
  cell.textLabel.text = entries()[indexPath.row][0];
  cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  UIViewController *next = [NSClassFromString(entries()[indexPath.row][1]) new];
  next.title = entries()[indexPath.row][0];
  [self.navigationController pushViewController:next animated:YES];
}
@end
