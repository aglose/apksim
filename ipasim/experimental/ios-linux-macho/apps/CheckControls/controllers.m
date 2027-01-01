// View controllers: when views load, who hears of appearing and disappearing, and in which order.
#import "check.h"

NSMutableArray<NSString *> *heard;
NSString *take(void) {
  NSString *all = [heard componentsJoinedByString:@" "];
  [heard removeAllObjects];
  return all;
}
void spin(double seconds) {
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
BOOL until(BOOL (^done)(void)) {
  for (int i = 0; i < 400 && !done(); i++) spin(0.025);
  return done();
}

@implementation Page
+ (instancetype)named:(NSString *)name {
  Page *p = [[self alloc] init];
  p.name = p.title = name;
  return p;
}
- (void)say:(NSString *)what { [heard addObject:[NSString stringWithFormat:@"%@.%@", _name, what]]; }
- (void)viewDidLoad { [super viewDidLoad]; [self say:@"load"]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self say:@"+will"]; }
- (void)viewDidAppear:(BOOL)a {
  [super viewDidAppear:a];
  _seen = self.view.frame;
  [self say:@"+did"];
  if (_appeared) _appeared(self);
}
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [self say:@"-will"]; }
- (void)viewDidDisappear:(BOOL)a { [super viewDidDisappear:a]; [self say:@"-did"]; }
- (void)willMoveToParentViewController:(UIViewController *)p {
  [super willMoveToParentViewController:p];
  [self say:p ? @"willMove" : @"willLeave"];
}
- (void)didMoveToParentViewController:(UIViewController *)p {
  [super didMoveToParentViewController:p];
  [self say:p ? @"didMove" : @"didLeave"];
}
@end

static void loading(UIWindow *w) {
  Page *a = [Page named:@"A"];
  CHECK(!a.viewLoaded && a.viewIfLoaded == nil, "no view until it is asked for", "loaded");
  UIView *v = a.view;
  CHECK(v == a.view && a.viewLoaded, "one view", "no");
  SAME(take(), @"A.load", "viewDidLoad once");
  CHECK(v.nextResponder == a, "the view's next responder is its controller", "no");
  w.rootViewController = a;
  until(^{ return (BOOL)(heard.count >= 2); });
  SAME(take(), @"A.+will A.+did", "a new root appears");
  CHECK(a.view.window == w && CGRectEqualToRect(a.view.frame, w.bounds), "and fills the window", "no");
  Page *b = [Page named:@"B"];
  w.rootViewController = b;
  until(^{ return (BOOL)(heard.count >= 5); });
  NSString *all = take();
  CHECK([all containsString:@"A.-will"] && [all containsString:@"A.-did"] && [all containsString:@"B.+did"],
        "another root", "%s", all.UTF8String);
}

static void containers(UIWindow *w) {
  Page *a = [Page named:@"A"], *b = [Page named:@"B"];
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
  CHECK([heard.firstObject isEqual:@"A.willMove"] && a.parentViewController == n && !a.viewLoaded,
        "the root of a navigation controller has a parent at once, and no view yet", "no");
  w.rootViewController = n;
  until(^{ return (BOOL)[heard containsObject:@"A.+did"]; });
  spin(0.05);
  NSString *all = take();
  CHECK([all containsString:@"A.load A."] && [all hasSuffix:@"A.+will A.+did"], "it appears with the controller", "%s",
        all.UTF8String);
  [n pushViewController:b animated:NO];
  CHECK(n.topViewController == b && n.viewControllers.count == 2 && b.navigationController == n, "pushed", "no");
  until(^{ return (BOOL)[heard containsObject:@"B.didMove"]; });
  SAME(take(), @"B.willMove B.load A.-will B.+will A.-did B.+did B.didMove", "a push");
  CHECK([n popViewControllerAnimated:NO] == b, "popping returns the controller", "no");
  until(^{ return (BOOL)[heard containsObject:@"B.didLeave"]; });
  SAME(take(), @"B.willLeave B.-will A.+will B.-did A.+did B.didLeave", "a pop");
  CHECK([n popViewControllerAnimated:NO] == nil, "the root stays", "popped");
  [n pushViewController:b animated:YES];
  CHECK(until(^{ return (BOOL)[heard containsObject:@"B.didMove"]; }), "an animated push ends", "it does not");
  SAME(take(), @"B.willMove A.-will B.+will A.-did B.+did B.didMove", "an animated push");
  CHECK([n popToRootViewControllerAnimated:NO].count == 1 && n.viewControllers.count == 1, "to the root", "no");
  spin(0.05);
  take();

  Page *c = [Page named:@"C"], *d = [Page named:@"D"];
  UITabBarController *t = [[UITabBarController alloc] init];
  t.viewControllers = @[ c, d ];
  CHECK(t.selectedIndex == 0 && !d.viewLoaded, "the first tab, and only that", "%lu", (unsigned long)t.selectedIndex);
  w.rootViewController = t;
  until(^{ return (BOOL)[heard containsObject:@"C.+did"]; });
  take();
  t.selectedIndex = 1;
  until(^{ return (BOOL)[heard containsObject:@"D.+did"]; });
  SAME(take(), @"D.load D.+will C.-will C.-did D.+did", "another tab");
  CHECK(t.selectedViewController == d && d.tabBarController == t, "selected", "no");

  Page *child = [Page named:@"K"], *parent = [Page named:@"P"];
  w.rootViewController = parent;
  until(^{ return (BOOL)[heard containsObject:@"P.+did"]; });
  take();
  [parent addChildViewController:child];
  [parent.view addSubview:child.view];
  [child didMoveToParentViewController:parent];
  until(^{ return (BOOL)[heard containsObject:@"K.+did"]; });
  all = take();
  CHECK([all hasPrefix:@"K.willMove K.load"] && [all containsString:@"K.+will"] && [all containsString:@"K.didMove"],
        "a child of one's own", "%s", all.UTF8String);
  CHECK(parent.childViewControllers.count == 1 && child.parentViewController == parent, "has a parent", "no");
  [child willMoveToParentViewController:nil];
  [child.view removeFromSuperview];
  [child removeFromParentViewController];
  spin(0.05);
  SAME(take(), @"K.willLeave K.-will K.-did K.didLeave", "and leaves it");
}

static void modals(UIWindow *w) {
  Page *a = [Page named:@"A"], *b = [Page named:@"B"];
  w.rootViewController = a;
  until(^{ return (BOOL)[heard containsObject:@"A.+did"]; });
  take();
  b.modalPresentationStyle = UIModalPresentationFullScreen;
  __block int done = 0;
  [a presentViewController:b animated:NO completion:^{ done++; }];
  CHECK(a.presentedViewController == b && b.presentingViewController == a, "presented at once", "no");
  CHECK(until(^{ return (BOOL)(done == 1); }), "its completion", "never runs");
  SAME(take(), @"B.load A.-will B.+will B.+did A.-did", "a full screen modal");
  [a dismissViewControllerAnimated:NO completion:^{ done++; }];
  CHECK(until(^{ return (BOOL)(done == 2); }) && a.presentedViewController == nil, "dismissed", "no");
  SAME(take(), @"B.-will A.+will A.+did B.-did", "a dismissal");

  Page *s = [Page named:@"S"];
  [a presentViewController:s animated:YES completion:^{ done++; }];
  CHECK(until(^{ return (BOOL)(done == 3); }), "a sheet comes up", "not");
  SAME(take(), @"S.load S.+will S.+did", "the one below a sheet hears nothing");
  [s dismissViewControllerAnimated:YES completion:^{ done++; }];
  CHECK(until(^{ return (BOOL)(done == 4); }), "a sheet goes down", "not");
  SAME(take(), @"S.-will S.-did", "and nothing when it goes");

  __block NSString *chosen = nil;
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Title" message:@"Text"
                                                          preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault
                                          handler:^(UIAlertAction *x) { chosen = x.title; }]];
  [alert addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Name"; }];
  CHECK(alert.actions.count == 2 && alert.textFields.count == 1, "an alert's parts", "differ");
  SAME(raised(^{
         [alert addAction:[UIAlertAction actionWithTitle:@"No" style:UIAlertActionStyleCancel handler:nil]];
       }), NSInternalInconsistencyException, "a second cancel action");
  [a presentViewController:alert animated:NO completion:^{ done++; }];
  CHECK(until(^{ return (BOOL)(done == 5); }) && a.presentedViewController == alert, "an alert", "not shown");
  [a dismissViewControllerAnimated:NO completion:^{ done++; }];
  CHECK(until(^{ return (BOOL)(done == 6); }) && !chosen, "closed without a choice", "%s", chosen.UTF8String);
  take();
}

static void more(UIWindow *w) {
  UITabBarController *t = tabs();
  NSArray<UIViewController *> *all = t.viewControllers;
  CHECK(t.tabBar.items.count == 5 && all.count == 7, "four tabs and More", "%lu", (unsigned long)t.tabBar.items.count);
  w.rootViewController = t;
  until(^{ return (BOOL)(all[0].viewIfLoaded.window != nil); });
  t.selectedIndex = 4;
  until(^{ return (BOOL)(all[4].viewIfLoaded.window != nil); });
  CHECK(all[4].view.window && t.selectedViewController == all[4] && t.selectedIndex == 4, "one that has no tab", "%lu",
        (unsigned long)t.selectedIndex);
  CHECK(all[4].navigationController == t.moreNavigationController && all[4].tabBarController == t, "is under More",
        "no");
  CHECK(t.tabBar.selectedItem == t.tabBar.items[4], "whose tab is on", "no");
  t.selectedIndex = 5;
  UINavigationController *six = (UINavigationController *)all[5];
  until(^{ return (BOOL)(t.moreNavigationController.topViewController.title.length == 3); });
  SAME(t.moreNavigationController.topViewController.title, @"Six", "a navigation controller shows what it has there");
  t.selectedIndex = 0;
  until(^{ return (BOOL)(all[0].view.window != nil); });
  CHECK(all[0].view.window && !all[4].view.window, "back to a tab", "no");
  [w layoutIfNeeded];
  double home = w.safeAreaInsets.bottom;
  NEAR(all[0].view.safeAreaInsets.bottom, home + 49, 0.01, "the bar's room");
  t.tabBar.hidden = YES;
  [w layoutIfNeeded];
  NEAR(all[0].view.safeAreaInsets.bottom, home, 0.01, "is the content's while the app hides the bar");
  t.tabBar.hidden = NO;
  t.selectedViewController = t.moreNavigationController;
  until(^{ return (BOOL)(t.moreNavigationController.viewControllers.count == 1); });
  CHECK(t.selectedIndex == NSNotFound && t.selectedViewController == t.moreNavigationController, "More itself", "%lu",
        (unsigned long)t.selectedIndex);
  CHECK(six.viewControllers.count == 1 && six.parentViewController == t && all[4].parentViewController == t,
        "all are back where they came from", "%lu", (unsigned long)six.viewControllers.count);
  t.viewControllers = [all subarrayWithRange:NSMakeRange(0, 3)];
  CHECK(t.tabBar.items.count == 3 && t.selectedIndex < 3, "three tabs without More", "%lu",
        (unsigned long)t.selectedIndex);
}

// A popover that stays one on the phone: a bubble that points at its source.
@interface Keeper : NSObject <UIPopoverPresentationControllerDelegate>
@end
@implementation Keeper
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)c
                                                               traitCollection:(UITraitCollection *)traits {
  return UIModalPresentationNone;
}
@end
static void popovers(UIWindow *w) {
  Page *a = [Page named:@"A"];
  w.rootViewController = a;
  until(^{ return (BOOL)[heard containsObject:@"A.+did"]; });
  Keeper *keeper = [Keeper new];
  UIView *source = [[UIView alloc] initWithFrame:CGRectMake(150, 200, 60, 30)];
  [a.view addSubview:source];
  // Above and below there is room; the source near the lower edge is pointed at from above.
  for (int low = 0; low < 2; low++) {
    source.frame = CGRectMake(150, low ? 740 : 200, 60, 30);
    Page *p = [Page named:@"P"];
    p.preferredContentSize = CGSizeMake(260, 80);
    p.modalPresentationStyle = UIModalPresentationPopover;
    p.popoverPresentationController.sourceView = source;
    p.popoverPresentationController.sourceRect = source.bounds;
    p.popoverPresentationController.delegate = keeper;
    __block BOOL done = NO;
    [a presentViewController:p animated:NO completion:^{ done = YES; }];
    until(^{ return done; });
    UIPopoverPresentationController *c = p.popoverPresentationController;
    CHECK(c.arrowDirection == (low ? UIPopoverArrowDirectionDown : UIPopoverArrowDirectionUp), "the arrow", "%lu",
          (unsigned long)c.arrowDirection);
    CHECK(c.presentedView != p.view && [p.view isDescendantOfView:c.presentedView], "a bubble around the view", "no");
    [c.presentedView layoutIfNeeded];
    UIEdgeInsets i = p.view.safeAreaInsets;
    double arrow = low ? i.bottom : i.top;
    CHECK(arrow > 5 && (low ? i.top : i.bottom) == 0, "the arrow is outside the safe area", "%g %g", i.top, i.bottom);
    CGRect inner = [p.view convertRect:UIEdgeInsetsInsetRect(p.view.bounds, i) toView:a.view];
    CHECK(inner.size.width == 260 && inner.size.height == 80, "the preferred size without the arrow", "%g %g",
          inner.size.width, inner.size.height);
    NEAR(CGRectGetMidX(inner), 180, 0.01, "centred on its source");
    done = NO;
    [a dismissViewControllerAnimated:NO completion:^{ done = YES; }];
    until(^{ return done; });
  }
  // From a bar's button.
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
  w.rootViewController = n;
  a.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"More" style:UIBarButtonItemStylePlain
                                                                        target:nil
                                                                        action:nil];
  [w layoutIfNeeded];
  Page *p = [Page named:@"P"];
  p.preferredContentSize = CGSizeMake(200, 80);
  p.modalPresentationStyle = UIModalPresentationPopover;
  p.popoverPresentationController.barButtonItem = a.navigationItem.rightBarButtonItem;
  p.popoverPresentationController.delegate = keeper;
  __block BOOL done = NO;
  [a presentViewController:p animated:NO completion:^{ done = YES; }];
  until(^{ return done; });
  CGRect f = [p.view convertRect:p.view.bounds toView:w];
  CHECK(f.origin.y > 80 && f.origin.y < 110 && CGRectGetMaxX(f) == 393 - 10, "below a bar's button", "%g %g",
        f.origin.y, CGRectGetMaxX(f));
  done = NO;
  [a dismissViewControllerAnimated:NO completion:^{ done = YES; }];
  until(^{ return done; });
  take();
}

// A bar that reads from right to left.
static void mirrored(UIWindow *w) {
  UINavigationBar *bar = [[UINavigationBar alloc] initWithFrame:CGRectMake(0, 200, 393, 44)];
  UINavigationItem *first = [[UINavigationItem alloc] initWithTitle:@"First"],
                   *second = [[UINavigationItem alloc] initWithTitle:@"Second"];
  UIView *left = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 40, 20)],
         *right = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 70, 20)];
  first.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:left];
  first.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:right];
  bar.items = @[ first ];
  [w.rootViewController.view addSubview:bar];
  [bar layoutIfNeeded];
  NEAR(left.frame.origin.x, 16, 0, "a bar's left item");
  NEAR(CGRectGetMaxX(right.frame), 393 - 16, 0, "and its right item");
  bar.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  [bar setNeedsLayout];
  [bar layoutIfNeeded];
  NEAR(CGRectGetMaxX(left.frame), 393 - 16, 0, "the left item leads, on the right");
  NEAR(right.frame.origin.x, 16, 0, "the right item trails, on the left");
  bar.items = @[ first, second ];
  [bar layoutIfNeeded];
  UIView *back = nil;
  for (UIView *part in bar.subviews)
    for (UIView *v in part.subviews)
      if ([v isKindOfClass:[UIButton class]]) back = v;
  CHECK(CGRectGetMaxX(back.frame) == 393 - 8, "the back button is on the right", "%g", CGRectGetMaxX(back.frame));
  [bar removeFromSuperview];
}

// How far the text of a label lies from its left and right edges.
static void ink(UILabel *l, double *left, double *right) {
  int w = l.bounds.size.width, h = l.bounds.size.height;
  uint8_t *p = calloc(w * h, 4);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, w, h, 8, w * 4, rgb, kCGImageAlphaPremultipliedLast);
  UIGraphicsPushContext(c);
  [l drawTextInRect:l.bounds];
  UIGraphicsPopContext();
  *left = w, *right = w;
  for (int i = 0; i < w * h; i++)
    if (p[i * 4 + 3] > 60) *left = MIN(*left, i % w), *right = MIN(*right, w - 1 - i % w);
  CGContextRelease(c);
  CGColorSpaceRelease(rgb);
  free(p);
}
static void alignment(void) {
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 200, 40)];
  double left, right;
  l.text = @"Vase";
  ink(l, &left, &right);
  CHECK(left < 5 && right > 100, "natural alignment", "%g %g", left, right);
  l.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  ink(l, &left, &right);
  CHECK(right < 5 && left > 100, "natural alignment right to left", "%g %g", left, right);
  l.attributedText = [[NSAttributedString alloc]
      initWithString:@"Vase"
          attributes:@{NSParagraphStyleAttributeName : [[NSMutableParagraphStyle alloc] init]}];
  ink(l, &left, &right);
  CHECK(right < 5 && left > 100, "of a text with its own paragraph style too", "%g %g", left, right);
  l.textAlignment = NSTextAlignmentLeft;
  ink(l, &left, &right);
  CHECK(left < 5 && right > 100, "left is left", "%g %g", left, right);
}

// Which of two views in a row gives way when nothing is said about it.
static void hugging(UIWindow *w) {
  for (UIControl *c in @[ [UIStepper new], [UISwitch new] ]) {
    UILabel *label = [UILabel new];
    label.text = @"1";
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ label, c ]];
    row.frame = CGRectMake(0, 0, 300, 40);
    [w.rootViewController.view addSubview:row];
    [row layoutIfNeeded];
    NEAR(label.frame.size.width, 300 - c.intrinsicContentSize.width, 0.01, "the label gives way, not the control");
    [row removeFromSuperview];
  }
  UIProgressView *p = [UIProgressView new];
  CHECK([p contentHuggingPriorityForAxis:UILayoutConstraintAxisVertical] == 750 &&
            [p contentHuggingPriorityForAxis:UILayoutConstraintAxisHorizontal] == 250,
        "a progress view keeps its height", "no");
}

void controllers(UIWindow *w) {
  heard = [NSMutableArray array];
  loading(w);
  containers(w);
  modals(w);
  more(w);
  popovers(w);
  mirrored(w);
  alignment();
  hugging(w);
  lifecycle(w);
}
