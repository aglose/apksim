// Seven tabs, of which three are under More; one that hides its bars on a swipe.
#import "check.h"

@interface Plain : UIViewController
@end
@implementation Plain
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  UILabel *l = [[UILabel alloc] init];
  l.text = [@"This is " stringByAppendingString:self.title];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:@"Deeper" forState:UIControlStateNormal];
  [b addTarget:self action:@selector(deeper) forControlEvents:UIControlEventTouchUpInside];
  UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[ l, b ]];
  s.axis = UILayoutConstraintAxisVertical;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:s];
  [s.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor].active = YES;
  [s.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor].active = YES;
}
- (void)deeper {
  Plain *next = [[Plain alloc] init];
  next.title = [self.title stringByAppendingString:@"+"];
  [self.navigationController pushViewController:next animated:YES];
}
@end

@interface Long : UITableViewController
@end
@implementation Long
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 60; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = [NSString stringWithFormat:@"Line %ld", (long)p.row];
  return c;
}
@end

UITabBarController *tabs(void) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *name in @[ @"One", @"Two", @"Three", @"Four", @"Five", @"Six", @"Seven" ]) {
    UIViewController *vc = [name isEqual:@"Two"] ? [[Long alloc] init] : [[Plain alloc] init];
    vc.title = name;
    if ([name isEqual:@"Two"] || [name isEqual:@"Six"]) {
      UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:vc];
      n.hidesBarsOnSwipe = [name isEqual:@"Two"];
      vc = n;
    }
    [all addObject:vc];
  }
  UITabBarController *t = [[UITabBarController alloc] init];
  t.viewControllers = all;
  return t;
}
