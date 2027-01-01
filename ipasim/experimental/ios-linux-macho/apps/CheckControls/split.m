// Split views: one navigation controller on a phone, columns on an iPad (check.py runs the app as both).
#import "check.h"

static UIViewController *page(NSString *title) {
  UIViewController *vc = [[UIViewController alloc] init];
  vc.title = title;
  vc.view.backgroundColor = UIColor.systemBackgroundColor;
  return vc;
}
static NSString *titles(UINavigationController *n) {
  return [[n.viewControllers valueForKey:@"title"] componentsJoinedByString:@" "];
}

@interface SplitLog : NSObject <UISplitViewControllerDelegate>
@property(nonatomic) NSMutableArray<NSString *> *log;
@property(nonatomic) BOOL drops;
@end
@implementation SplitLog
- (void)splitViewController:(UISplitViewController *)svc
    willChangeToDisplayMode:(UISplitViewControllerDisplayMode)mode {
  [_log addObject:[NSString stringWithFormat:@"mode %ld", (long)mode]];
}
- (BOOL)splitViewController:(UISplitViewController *)s collapseSecondaryViewController:(UIViewController *)secondary
    ontoPrimaryViewController:(UIViewController *)primary {
  return _drops;
}
@end

static void phone(UIWindow *w) {
  UINavigationController *list = [[UINavigationController alloc] initWithRootViewController:page(@"List")],
                         *detail = [[UINavigationController alloc] initWithRootViewController:page(@"Detail")];
  SplitLog *d = [[SplitLog alloc] init];
  UISplitViewController *s = [[UISplitViewController alloc] init];
  s.delegate = d;
  s.viewControllers = @[ list, detail ];
  w.rootViewController = s;
  until(^{ return (BOOL)(list.topViewController.viewIfLoaded.window != nil); });
  CHECK(s.collapsed && s.viewControllers.count == 1 && s.viewControllers[0] == list, "collapsed on a phone", "no");
  SAME(titles(list), @"List Detail", "the second one is pushed onto the first");
  d.drops = YES;
  s = [[UISplitViewController alloc] init];
  s.delegate = d;
  list = [[UINavigationController alloc] initWithRootViewController:page(@"List")];
  s.viewControllers = @[ list, [[UINavigationController alloc] initWithRootViewController:page(@"Detail")] ];
  w.rootViewController = s;
  until(^{ return (BOOL)(list.topViewController.viewIfLoaded.window != nil); });
  SAME(titles(list), @"List", "unless the delegate deals with it");
  [s showDetailViewController:page(@"Other") sender:nil];
  until(^{ return (BOOL)(list.topViewController.viewIfLoaded.window != nil); });
  SAME(titles(list), @"List Other", "details are pushed");
}

// The width class changes while it is on the screen, as when a large phone turns.
static void turning(UIWindow *w) {
  UIViewController *outer = page(@"Outer");
  UISplitViewController *s = [[UISplitViewController alloc] initWithStyle:UISplitViewControllerStyleDoubleColumn];
  UIViewController *list = page(@"List"), *more = page(@"More");
  UINavigationController *detail = [[UINavigationController alloc] initWithRootViewController:page(@"Detail")];
  [s setViewController:list forColumn:UISplitViewControllerColumnPrimary];
  [s setViewController:detail forColumn:UISplitViewControllerColumnSecondary];
  s.preferredDisplayMode = UISplitViewControllerDisplayModeOneBesideSecondary;
  [outer addChildViewController:s];
  s.view.frame = outer.view.bounds;
  [outer.view addSubview:s.view];
  [s didMoveToParentViewController:outer];
  w.rootViewController = outer;
  until(^{ return (BOOL)(s.viewControllers.count == 1); });
  UINavigationController *all = list.navigationController;
  SAME(titles(all), @"List Detail", "in one stack");
  [all pushViewController:more animated:NO];
  [outer setOverrideTraitCollection:[UITraitCollection
                                        traitCollectionWithHorizontalSizeClass:UIUserInterfaceSizeClassRegular]
             forChildViewController:s];
  until(^{ return (BOOL)(!s.collapsed && list.view.window && more.view.window); });
  CHECK(!s.collapsed && list.view.window && more.view.window, "both when it gets wide", "%d %d %d", s.collapsed,
        list.view.window != nil, more.view.window != nil);
  SAME(titles(detail), @"Detail More", "the details go back with what was pushed on them");
  SAME(titles(list.navigationController), @"List", "and leave the list");
  [outer setOverrideTraitCollection:[UITraitCollection
                                        traitCollectionWithHorizontalSizeClass:UIUserInterfaceSizeClassCompact]
             forChildViewController:s];
  until(^{ return (BOOL)(s.collapsed && more.view.window && !list.view.window); });
  SAME(titles(list.navigationController), @"List Detail More", "one stack again");
  CHECK(s.collapsed && more.view.window && !list.view.window, "with the last on top", "%d %d %d", s.collapsed,
        more.view.window != nil, list.view.window != nil);
  FRAME(s.viewControllers[0].view, 0, 0, w.bounds.size.width, w.bounds.size.height, "over the whole width");
}

// Columns become one stack and columns again: what one of them presents in its own context is there each time.
static void narrowing(UIWindow *w) {
  for (int how = 0; how < 12; how++) {
    BOOL covers = how & 1, presents = !(how & 2);
    int kind = how / 4;  // columns by their names, a list with the detail itself, one with its navigation controller
    if (covers && !presents) continue;
    UIViewController *outer = page(@"Outer"), *list = page(@"List"), *detail = page(@"Detail"), *y = page(@"Presented");
    UINavigationController *all = [[UINavigationController alloc] initWithRootViewController:list];
    UISplitViewController *s = [[UISplitViewController alloc] initWithStyle:UISplitViewControllerStyleDoubleColumn];
    if (kind) {
      s = [[UISplitViewController alloc] init];
      s.viewControllers = @[ all, kind == 1 ? detail : [[UINavigationController alloc] initWithRootViewController:detail] ];
    } else {
      [all setViewControllers:@[] animated:NO];
      [s setViewController:list forColumn:UISplitViewControllerColumnPrimary];
      [s setViewController:detail forColumn:UISplitViewControllerColumnSecondary];
    }
    s.preferredDisplayMode = UISplitViewControllerDisplayModeOneBesideSecondary;
    [outer addChildViewController:s];
    s.view.frame = outer.view.bounds;
    [outer.view addSubview:s.view];
    [s didMoveToParentViewController:outer];
    void (^width)(UIUserInterfaceSizeClass) = ^(UIUserInterfaceSizeClass c) {
      [outer setOverrideTraitCollection:[UITraitCollection traitCollectionWithHorizontalSizeClass:c]
                 forChildViewController:s];
      until(^{ return (BOOL)(s.collapsed == (c == UIUserInterfaceSizeClassCompact)); });
      spin(0.1);
      [w layoutIfNeeded];
    };
    w.rootViewController = outer;
    width(UIUserInterfaceSizeClassRegular);
    until(^{ return (BOOL)(detail.view.window != nil); });
    spin(0.1);
    // It fills the detail column, or the stack.
    BOOL (^there)(UIViewController *) = ^BOOL(UIViewController *vc) {
      CGRect f = [vc.view convertRect:vc.view.bounds toView:w], all = w.bounds;
      double left = s.collapsed ? 0 : s.primaryColumnWidth + 1 / UIScreen.mainScreen.scale;
      UIView *hit = [w hitTest:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) withEvent:nil];
      return vc.view.window && CGRectEqualToRect(f, CGRectMake(left, 0, all.size.width - left, all.size.height)) &&
             [hit isDescendantOfView:vc.view];
    };
    UIViewController *top = presents ? y : detail;
    detail.definesPresentationContext = YES;
    if (presents) {
      y.modalPresentationStyle = covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext;
      [detail presentViewController:y animated:NO completion:nil];
      until(^{ return (BOOL)(y.view.window && !y.isBeingPresented); });
    }
    for (int times = 0; times < 2; times++) {
      width(UIUserInterfaceSizeClassCompact);
      CHECK(there(top) && !list.view.window, "one stack, with the detail and what it presents", "%d %d", how, times);
      width(UIUserInterfaceSizeClassRegular);
      CHECK(there(top) && list.view.window, "columns, with the same", "%d %d: %d %g", how, times,
            top.view.window != nil, top.view.bounds.size.width);
    }
    if (!presents) continue;
    CHECK(detail.presentedViewController == y && (detail.view.window != nil) == !covers, "it was never dismissed", "%d",
          how);
    [detail dismissViewControllerAnimated:NO completion:nil];
    until(^{ return (BOOL)!detail.presentedViewController; });
    spin(0.05);
    CHECK(there(detail) && !y.view.window, "until the app does", "%d", how);
  }
}

// What a column presents in its own context lies in its place, also after a layout, and goes and comes with it.
static void presenting(UIWindow *w, UISplitViewController *s, UIViewController *column, BOOL hides) {
  column.definesPresentationContext = YES;
  for (int covers = 0; covers < 2; covers++) {
    UIViewController *y = page(@"Presented");
    y.modalPresentationStyle = covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext;
    [column presentViewController:y animated:NO completion:nil];
    until(^{ return (BOOL)(y.view.window && !y.isBeingPresented); });
    CGRect place = [y.view convertRect:y.view.bounds toView:w];
    BOOL (^there)(void) = ^BOOL {
      UIView *hit = [w hitTest:CGPointMake(CGRectGetMidX(place), CGRectGetMidY(place)) withEvent:nil];
      return [hit isDescendantOfView:y.view] && (column.view.window != nil) == !covers &&
             CGRectEqualToRect(place, [y.view convertRect:y.view.bounds toView:w]);
    };
    [s.view setNeedsLayout];
    [w layoutIfNeeded];
    CHECK(there() && place.size.width < w.bounds.size.width, "a column presents", "%d, %g wide", covers,
          place.size.width);
    if (hides) {
      s.preferredDisplayMode = UISplitViewControllerDisplayModeSecondaryOnly;
      CHECK(until(^{ return (BOOL)(!y.view.window && !column.view.window); }), "it goes with its column", "%d", covers);
      s.preferredDisplayMode = UISplitViewControllerDisplayModeOneBesideSecondary;
      spin(0.4);
      CHECK(there(), "and comes with it", "%d", covers);
    }
    [column dismissViewControllerAnimated:NO completion:nil];
    until(^{ return (BOOL)(!column.presentedViewController); });
    [w layoutIfNeeded];
    CHECK(column.view.window && !y.view.window &&
              CGRectEqualToRect(place, [column.view convertRect:column.view.bounds toView:w]),
          "and leaves it there", "%d", covers);
  }
}

static void tablet(UIWindow *w) {
  UINavigationController *list = [[UINavigationController alloc] initWithRootViewController:page(@"List")],
                         *detail = [[UINavigationController alloc] initWithRootViewController:page(@"Detail")];
  SplitLog *d = [[SplitLog alloc] init];
  d.log = [NSMutableArray array];
  UISplitViewController *s = [[UISplitViewController alloc] init];
  s.delegate = d;
  s.viewControllers = @[ list, detail ];
  s.preferredDisplayMode = UISplitViewControllerDisplayModeAllVisible;
  w.rootViewController = s;
  until(^{ return (BOOL)(list.viewIfLoaded.window && detail.viewIfLoaded.window); });
  [w layoutIfNeeded];
  CGSize all = w.bounds.size;
  CHECK(!s.collapsed && s.displayMode == UISplitViewControllerDisplayModeAllVisible, "side by side", "%ld",
        (long)s.displayMode);
  FRAME(list.view, 0, 0, 320, all.height, "the first column");
  FRAME(detail.view, 320.5, 0, all.width - 320.5, all.height, "the second has the rest");
  CHECK(list.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassCompact &&
            detail.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular,
        "the narrow one is compact", "%ld and %ld", (long)list.traitCollection.horizontalSizeClass,
        (long)detail.traitCollection.horizontalSizeClass);
  s.preferredPrimaryColumnWidth = 250;
  [w setNeedsLayout];
  [s.view setNeedsLayout];
  [w layoutIfNeeded];
  NEAR(list.view.bounds.size.width, 250, 0, "a width of the app's own");
  UIViewController *other = page(@"Other");
  [s showDetailViewController:other sender:nil];
  until(^{ return (BOOL)(other.viewIfLoaded.window != nil); });
  CHECK(!detail.view.window && s.viewControllers.count == 2 && s.viewControllers[1] == other, "other details", "no");
  s.preferredDisplayMode = UISplitViewControllerDisplayModeSecondaryOnly;
  until(^{ return (BOOL)(list.view.window == nil); });
  CHECK(!list.view.window && other.view.frame.size.width == all.width, "without the list", "%g",
        other.view.frame.size.width);
  SAME(d.log, @[ @"mode 1" ], "the delegate hears of it");
  s.preferredDisplayMode = UISplitViewControllerDisplayModeOneOverSecondary;
  until(^{ return (BOOL)(list.view.window != nil); });
  CHECK(list.view.window && other.view.frame.size.width == all.width, "the list over the details", "%g",
        other.view.frame.size.width);

  s.preferredDisplayMode = UISplitViewControllerDisplayModeOneBesideSecondary;
  spin(0.4);
  presenting(w, s, list, YES);
  presenting(w, s, other, NO);

  UISplitViewController *c = [[UISplitViewController alloc] initWithStyle:UISplitViewControllerStyleTripleColumn];
  UIViewController *one = page(@"One"), *two = page(@"Two"), *three = page(@"Three");
  [c setViewController:one forColumn:UISplitViewControllerColumnPrimary];
  [c setViewController:two forColumn:UISplitViewControllerColumnSupplementary];
  [c setViewController:three forColumn:UISplitViewControllerColumnSecondary];
  c.preferredDisplayMode = UISplitViewControllerDisplayModeTwoBesideSecondary;
  w.rootViewController = c;
  until(^{ return (BOOL)(one.view.window && two.view.window && three.view.window); });
  CHECK(one.view.window && two.view.window && three.view.window, "three columns", "no");
  CHECK(one.navigationController && two.navigationController && one.navigationController != two.navigationController &&
            [c viewControllerForColumn:UISplitViewControllerColumnPrimary] == one,
        "each has a navigation controller", "no");
  [c hideColumn:UISplitViewControllerColumnPrimary];
  until(^{ return (BOOL)(one.view.window == nil); });
  CHECK(!one.view.window && two.view.window && c.displayMode == UISplitViewControllerDisplayModeOneBesideSecondary,
        "one less", "%ld", (long)c.displayMode);
}

void split(UIWindow *w) {
  if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) tablet(w);
  else phone(w), turning(w);
  narrowing(w);
}

UIViewController *splitDemo(void) {
  UISplitViewController *s = [[UISplitViewController alloc] initWithStyle:UISplitViewControllerStyleDoubleColumn];
  UITableViewController *list = [[UITableViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
  static List *rows;
  rows = [List list:@[ @[ @"Alpha", @"Beta", @"Gamma" ] ]];
  list.tableView.dataSource = rows;
  list.title = @"Letters";
  UIViewController *detail = page(@"Letter");
  UILabel *l = [[UILabel alloc] init];
  l.text = @"Nothing chosen";
  l.translatesAutoresizingMaskIntoConstraints = NO;
  [detail.view addSubview:l];
  [l.centerXAnchor constraintEqualToAnchor:detail.view.centerXAnchor].active = YES;
  [l.centerYAnchor constraintEqualToAnchor:detail.view.centerYAnchor].active = YES;
  [s setViewController:list forColumn:UISplitViewControllerColumnPrimary];
  [s setViewController:detail forColumn:UISplitViewControllerColumnSecondary];
  return s;
}
