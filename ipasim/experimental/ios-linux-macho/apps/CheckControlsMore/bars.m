// The user changes what is in a bar.
#import "more.h"

@interface TabsPage : UITabBarController <UITabBarControllerDelegate>
@end
@implementation TabsPage
static UIImage *dot(NSString *name) { return [UIImage systemImageNamed:name]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.delegate = self;
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < 7; i++) {
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.whiteColor;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(40, 200, 200, 40)];
    l.text = [NSString stringWithFormat:@"content %d", i];
    [vc.view addSubview:l];
    vc.tabBarItem = [[UITabBarItem alloc] initWithTitle:[NSString stringWithFormat:@"Tab %d", i] image:dot(@"star") tag:i];
    [all addObject:vc];
  }
  self.viewControllers = all;
  CHECK([self.customizableViewControllers isEqualToArray:all], "all may be moved at first");
  [all removeObjectAtIndex:3];
  self.customizableViewControllers = all;
}
static NSString *tags(NSArray<UIViewController *> *a) { return [[a valueForKeyPath:@"tabBarItem.tag"] componentsJoinedByString:@" "]; }
- (void)tabBarController:(UITabBarController *)t willBeginCustomizingViewControllers:(NSArray *)all { say(@"will begin %@", tags(all)); }
- (void)tabBarController:(UITabBarController *)t willEndCustomizingViewControllers:(NSArray *)all changed:(BOOL)changed {
  say(@"will end %@ changed %d", tags(self.viewControllers), changed);
}
- (void)tabBarController:(UITabBarController *)t didEndCustomizingViewControllers:(NSArray *)all changed:(BOOL)changed {
  say(@"did end %@ changed %d", tags(all), changed);
}
@end

@interface OwnBarPage : Page <UITabBarDelegate>
@end
@implementation OwnBarPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UITabBar *bar = [[UITabBar alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - 83, self.view.bounds.size.width, 83)];
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < 4; i++) [all addObject:[[UITabBarItem alloc] initWithTitle:[NSString stringWithFormat:@"Item %d", i] image:dot(@"heart") tag:i]];
  bar.items = [all subarrayWithRange:NSMakeRange(0, 3)];
  bar.selectedItem = all[0];
  bar.delegate = self;
  [self.view addSubview:bar];
  [self button:@"Choose" at:CGRectMake(40, 200, 100, 40) does:^{ [bar beginCustomizingItems:all]; }];
}
- (void)tabBar:(UITabBar *)bar willBeginCustomizingItems:(NSArray *)items { say(@"bar will begin %d", (int)items.count); }
- (void)tabBar:(UITabBar *)bar didBeginCustomizingItems:(NSArray *)items { say(@"bar did begin %d %d", (int)items.count, bar.customizing); }
- (void)tabBar:(UITabBar *)bar willEndCustomizingItems:(NSArray *)items changed:(BOOL)changed {
  say(@"bar will end %@ changed %d selected %@", [[items valueForKey:@"title"] componentsJoinedByString:@","], changed, bar.selectedItem.title);
}
- (void)tabBar:(UITabBar *)bar didEndCustomizingItems:(NSArray *)items changed:(BOOL)changed { say(@"bar did end %d", bar.customizing); }
@end

@interface GroupsPage : Page
@end
@implementation GroupsPage
+ (UIViewController *)root { return [[UINavigationController alloc] initWithRootViewController:[self new]]; }
static UIBarButtonItem *item(NSString *title) {
  return [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *a) { say(@"did %@", title); }]];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UINavigationItem *n = self.navigationItem;
  n.title = @"Groups";
  n.style = UINavigationItemStyleEditor;
  n.customizationIdentifier = @"groups";
  n.centerItemGroups = @[
    [item(@"Move") creatingMovableGroupWithCustomizationIdentifier:@"move"], [item(@"Fix") creatingFixedGroup],
    [item(@"Opt") creatingOptionalGroupWithCustomizationIdentifier:@"opt" inDefaultCustomization:YES],
    [item(@"Extra") creatingOptionalGroupWithCustomizationIdentifier:@"extra" inDefaultCustomization:NO],
  ];
  n.rightBarButtonItem = item(@"Own");
}
@end

static UIImage *plate(UIColor *color, double w, double h) {
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [color setFill];
    [c fillRect:CGRectMake(0, 0, w, h)];
  }];
}
// Pictures of a search bar and of an alert.
@interface IconsPage : Page
@end
@implementation IconsPage
- (void)viewDidLoad {
  [super viewDidLoad];
  double w = self.view.bounds.size.width;
  for (int i = 0; i < 3; i++) {
    UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 100 + 60 * i, w, 56)];
    [bar setImage:plate(UIColor.greenColor, 16, 16) forSearchBarIcon:UISearchBarIconClear state:UIControlStateNormal];
    [bar setImage:plate(UIColor.redColor, 16, 16) forSearchBarIcon:UISearchBarIconBookmark state:UIControlStateNormal];
    if (i) {
      [bar setPositionAdjustment:UIOffsetMake(-50, 0) forSearchBarIcon:UISearchBarIconClear];
      [bar setPositionAdjustment:UIOffsetMake(-50, 0) forSearchBarIcon:UISearchBarIconBookmark];
    }
    if (i == 2) bar.showsBookmarkButton = YES;
    else bar.text = @"text", bar.searchTextField.clearButtonMode = UITextFieldViewModeAlways;
    CHECK([bar imageForSearchBarIcon:UISearchBarIconClear state:UIControlStateNormal] && ![bar imageForSearchBarIcon:UISearchBarIconSearch state:UIControlStateNormal],
          "the pictures of the app");
    [self.view addSubview:bar];
  }
  [self button:@"Alert" at:CGRectMake(40, 400, 100, 40) does:^{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Pictured" message:@"below it" preferredStyle:UIAlertControllerStyleAlert];
    [a setValue:plate(UIColor.blueColor, 600, 200) forKey:@"image"];
    [a addAction:[UIAlertAction actionWithTitle:@"Fine" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
  }];
}
@end

#pragma clang diagnostic ignored "-Wdeprecated-declarations"
@interface PopoverPage : Page <UIPopoverControllerDelegate>
@end
@implementation PopoverPage {
  UIPopoverController *_popover;
  BOOL _stays;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIViewController *in = [UIViewController new];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 40, 200, 40)];
  l.text = @"in the bubble";
  [in.view addSubview:l];
  _popover = [[UIPopoverController alloc] initWithContentViewController:in];
  _popover.delegate = self;
  _popover.popoverContentSize = CGSizeMake(320, 200);
  UIButton *beside = [self button:@"Beside" at:CGRectMake(40, 700, 100, 40) does:^{ say(@"beside"); }];
  _popover.passthroughViews = @[ beside ];
  [self button:@"Open" at:CGRectMake(300, 200, 100, 40) does:^{
    [self->_popover presentPopoverFromRect:CGRectMake(300, 200, 100, 40) inView:self.view permittedArrowDirections:UIPopoverArrowDirectionUp animated:YES];
    say(@"visible %d", self->_popover.popoverVisible);
  }];
  UIButton *close = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Close it" image:nil identifier:nil handler:^(UIAction *a) {
    [self->_popover dismissPopoverAnimated:YES];
    say(@"visible %d", self->_popover.popoverVisible);
  }]];
  close.frame = CGRectMake(20, 100, 100, 40);
  UIButton *again = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Again" image:nil identifier:nil handler:^(UIAction *a) {
    [self->_popover presentPopoverFromRect:CGRectMake(300, 500, 100, 40) inView:self.view permittedArrowDirections:UIPopoverArrowDirectionUp animated:NO];
    after(0.3, ^{ say(@"again %d there %d", self->_popover.popoverVisible, in.view.window != nil); });
  }]];
  again.frame = CGRectMake(120, 100, 80, 40);
  [in.view addSubview:again];
  __weak UIViewController *weakly = in;
  UIButton *leave = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Leave" image:nil identifier:nil handler:^(UIAction *a) {
    [weakly dismissViewControllerAnimated:YES completion:^{ after(0.1, ^{ say(@"left %d", self->_popover.popoverVisible); }); }];
  }]];
  leave.frame = CGRectMake(200, 100, 80, 40);
  [in.view addSubview:leave];
  [in.view addSubview:close];
  _stays = YES;
}
- (BOOL)popoverControllerShouldDismissPopover:(UIPopoverController *)p {
  say(@"should close, direction %d", (int)p.popoverArrowDirection);
  if (!_stays) return YES;
  return _stays = NO;
}
- (void)popoverControllerDidDismissPopover:(UIPopoverController *)p { say(@"did close %d", p.popoverVisible); }
@end
