// Views that come back after a presentation, flags of what was called off, pages and their dots, windows that hide,
// children beside a container's own, callbacks that change what is shown.
#import "check.h"
#import <objc/runtime.h>

static UIUserInterfaceStyle style_of(UIViewController *vc) { return vc.view.traitCollection.userInterfaceStyle; }

static void present(UIViewController *from, UIViewController *vc, UIModalPresentationStyle style, BOOL animated) {
  __block BOOL done = NO;
  vc.modalPresentationStyle = style;
  [from presentViewController:vc animated:animated completion:^{ done = YES; }];
  CHECK(until(^{ return done; }), "a presentation ends", "%s", vc.title.UTF8String);
}
static void dismiss(UIViewController *presenter, BOOL animated) {
  __block BOOL done = NO;
  [presenter dismissViewControllerAnimated:animated completion:^{ done = YES; }];
  CHECK(until(^{ return done; }), "a dismissal ends", "%s", presenter.title.UTF8String);
}
static Page *root(UIWindow *w, NSString *name) {
  Page *p = [Page named:name];
  w.rootViewController = p;
  NSString *there = [name stringByAppendingString:@".+did"];
  until(^{ return [heard containsObject:there]; });
  take();
  return p;
}
static void turn(UIWindow *w, UIInterfaceOrientationMask to, BOOL wide) {
  [w.windowScene requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc]
                                                          initWithInterfaceOrientations:to]
                                         errorHandler:nil];
  CHECK(until(^{ return (BOOL)((w.bounds.size.width > w.bounds.size.height) == wide); }), "the screen turns", "no");
  spin(0.4);
}

// What covers all of a controller takes its view out of the window, and puts it back where it was.
static void returning(UIWindow *w) {
  Page *r = root(w, @"R"), *s = [Page named:@"S"], *full = [Page named:@"F"];
  NSUInteger before = w.subviews.count;
  present(r, s, UIModalPresentationPageSheet, NO);
  UIView *room = s.view.superview;
  NSUInteger at = [room.subviews indexOfObject:s.view];
  CGRect frame = s.view.frame;
  present(s, full, UIModalPresentationFullScreen, NO);
  CHECK(!s.view.window && r.view.window, "a full screen takes the sheet away", "no");
  dismiss(s, NO);
  CHECK(s.view.superview == room && [room.subviews indexOfObject:s.view] == at, "a sheet is back in its container",
        "it is in %s", s.view.superview.description.UTF8String);
  FRAME(s.view, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, "with its frame");
  CHECK(CGRectGetMinY(frame) > 0, "which leaves room at the top", "%g", CGRectGetMinY(frame));

  // A sheet has all of a screen on its side, and is a sheet again when that turns back.
  present(s, full, UIModalPresentationFullScreen, NO);
  turn(w, UIInterfaceOrientationMaskLandscapeRight, YES);
  dismiss(s, NO);
  FRAME(s.view, 0, 0, room.bounds.size.width, room.bounds.size.height, "back on a screen that has turned");
  turn(w, UIInterfaceOrientationMaskPortrait, NO);
  [w layoutIfNeeded];
  FRAME(s.view, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, "and turned back");

  Page *upper = [Page named:@"U"];
  present(s, upper, UIModalPresentationPageSheet, NO);
  present(upper, full, UIModalPresentationFullScreen, NO);
  dismiss(upper, NO);
  CHECK(upper.view.superview != room && upper.view.superview != w && s.view.superview == room, "a sheet over a sheet",
        "no");
  FRAME(upper.view, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, "has its frame back too");

  // All at once: nothing of them stays.
  take();
  present(upper, full, UIModalPresentationFullScreen, NO);
  dismiss(r, NO);
  CHECK(!s.view.superview && !upper.view.superview && !full.view.superview && w.subviews.count == before,
        "all gone together", "%lu views in the window", (unsigned long)w.subviews.count);
  take();
  present(r, s, UIModalPresentationPageSheet, NO);
  SAME(take(), @"S.+will S.+did", "the sheet once more");
  FRAME(s.view, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, "in its place");
  dismiss(r, NO);

  // In the context of a child that constraints hold in its place, between other views.
  Page *c = [Page named:@"C"], *over = [Page named:@"O"];
  UIView *under = [UIView new], *above = [UIView new];
  UIView *box = [[UIView alloc] initWithFrame:CGRectMake(20, 60, 300, 400)];
  box.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [r.view addSubview:box];
  [r addChildViewController:c];
  for (UIView *v in @[ under, c.view, above ]) [box addSubview:v];
  c.view.translatesAutoresizingMaskIntoConstraints = NO;
  NSLayoutConstraint *height = [c.view.heightAnchor constraintEqualToConstant:200];
  height.priority = UILayoutPriorityDefaultHigh;
  [NSLayoutConstraint activateConstraints:@[
    [c.view.topAnchor constraintEqualToAnchor:box.topAnchor constant:30],
    [c.view.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:10],
    [c.view.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-10],
    height,
  ]];
  [c didMoveToParentViewController:r];
  c.definesPresentationContext = YES;
  spin(0.1);
  FRAME(c.view, 10, 30, 280, 200, "a child in a box");
  take();
  present(c, over, UIModalPresentationCurrentContext, NO);
  CGRect covers = [over.view convertRect:over.view.bounds toView:box];
  CHECK(!c.view.window && CGRectEqualToRect(covers, CGRectMake(10, 30, 280, 200)), "is covered by what it presents",
        "%g %g %g %g", covers.origin.x, covers.origin.y, covers.size.width, covers.size.height);
  dismiss(c, NO);
  SAME(take(), @"O.load C.-will O.+will O.+did C.-did O.-will C.+will C.+did O.-did", "in its context only");
  CHECK(c.view.superview == box && [box.subviews indexOfObject:c.view] == 1, "and is back between its neighbours",
        "%lu", (unsigned long)[box.subviews indexOfObject:c.view]);
  [w layoutIfNeeded];
  FRAME(c.view, 10, 30, 280, 200, "where its constraints put it");
  present(c, over, UIModalPresentationCurrentContext, NO);
  box.frame = CGRectMake(20, 60, 340, 400);
  dismiss(c, NO);
  [w layoutIfNeeded];
  FRAME(c.view, 10, 30, 320, 200, "also when the box has grown");
  // A neighbour that it is as high as goes away meanwhile, and the constraint with it.
  __weak UIView *banner;
  @autoreleasepool {
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0, 350, 340, 50)];
    banner = strip;
    [box addSubview:strip];
    [c.view.heightAnchor constraintEqualToAnchor:strip.heightAnchor].active = YES;
    [w layoutIfNeeded];
    FRAME(c.view, 10, 30, 320, 50, "as high as a banner");
    present(c, over, UIModalPresentationCurrentContext, NO);
    [strip removeFromSuperview];
  }
  CHECK(!banner, "the banner is gone", "it is not");
  dismiss(c, NO);
  [w layoutIfNeeded];
  FRAME(c.view, 10, 30, 320, 200, "without the banner");

  // A controller that has no parent, whose view the app put somewhere.
  Page *loose = [Page named:@"L"];
  loose.view.frame = CGRectMake(5, 240, 100, 50);
  loose.view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [box insertSubview:loose.view atIndex:0];
  spin(0.1);
  present(loose, full, UIModalPresentationFullScreen, NO);
  box.frame = CGRectMake(20, 60, 300, 400);
  dismiss(loose, NO);
  CHECK(loose.view.superview == box && [box.subviews indexOfObject:loose.view] == 0, "a controller without a parent",
        "it is in %s", loose.view.superview.description.UTF8String);
  FRAME(loose.view, 5, 240, 60, 50, "has followed the box");

  // Another root has the window: the old one stays away.
  Page *late = [Page named:@"N"];
  present(r, full, UIModalPresentationFullScreen, NO);
  w.rootViewController = late;
  dismiss(r, NO);
  CHECK(!r.view.window && late.view.window == w, "a root that was replaced does not come back", "it does");
  w.rootViewController = r;
  present(r, full, UIModalPresentationFullScreen, NO);
  w.rootViewController = late;
  w.rootViewController = r;
  dismiss(r, NO);
  CHECK(r.view.superview == w && !late.view.window, "until it is the root again", "no");
  take();
}

// Moves the views itself, as animators do; the interactor calls it off half way when asked to.
@interface Mover : NSObject <UIViewControllerAnimatedTransitioning, UIViewControllerTransitioningDelegate,
                             UINavigationControllerDelegate>
@property(nonatomic) BOOL callsOff;
@property(nonatomic) UINavigationControllerOperation operation;  // what it was last asked for
@property(nonatomic, strong) UIPercentDrivenInteractiveTransition *finger;
@end
@implementation Mover
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)context { return 0.1; }
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
  UIView *room = context.containerView, *from = [context viewForKey:UITransitionContextFromViewKey],
         *to = [context viewForKey:UITransitionContextToViewKey];
  if (from) [room addSubview:from];
  if (to) [room addSubview:to];
  to.alpha = 0;
  [UIView animateWithDuration:0.1 animations:^{ to.alpha = 1; } completion:^(BOOL finished) {
    to.alpha = 1;
    [context completeTransition:!context.transitionWasCancelled];
  }];
}
- (id<UIViewControllerInteractiveTransitioning>)start {
  if (!_callsOff) return nil;
  UIPercentDrivenInteractiveTransition *finger = _finger = [UIPercentDrivenInteractiveTransition new];
  dispatch_async(dispatch_get_main_queue(), ^{
    [finger updateInteractiveTransition:0.4];
    [finger cancelInteractiveTransition];
  });
  return finger;
}
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForPresentedController:(UIViewController *)vc
                                                                  presentingController:(UIViewController *)presenter
                                                                      sourceController:(UIViewController *)source {
  return self;
}
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForDismissedController:(UIViewController *)vc {
  return self;
}
- (id<UIViewControllerInteractiveTransitioning>)interactionControllerForPresentation:(id)animator {
  return [self start];
}
- (id<UIViewControllerInteractiveTransitioning>)interactionControllerForDismissal:(id)animator { return [self start]; }
- (id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)n
                                  animationControllerForOperation:(UINavigationControllerOperation)operation
                                               fromViewController:(UIViewController *)from
                                                 toViewController:(UIViewController *)to {
  _operation = operation;
  return self;
}
- (id<UIViewControllerInteractiveTransitioning>)navigationController:(UINavigationController *)n
                         interactionControllerForAnimationController:(id)animator {
  return [self start];
}
@end

// Writes down with each callback what the controller says about where it comes from or goes to.
@interface Flagged : Page
@end
@implementation Flagged
- (void)say:(NSString *)what {
  NSMutableString *flags = [NSMutableString string];
  if (self.isMovingToParentViewController) [flags appendString:@"to"];
  if (self.isMovingFromParentViewController) [flags appendString:@"from"];
  if (self.isBeingPresented) [flags appendString:@"up"];
  if (self.isBeingDismissed) [flags appendString:@"down"];
  [super say:flags.length ? [NSString stringWithFormat:@"%@(%@)", what, flags] : what];
}
@end

static void calledOff(UIWindow *w) {
  Page *r = [Page named:@"R"];
  Flagged *f = [Flagged named:@"F"];
  (void)f.view;
  Mover *mover = [Mover new];
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:r];
  w.rootViewController = n;
  until(^{ return [heard containsObject:@"R.+did"]; });
  n.delegate = mover;
  take();

  // A push that is called off, then one that is not.
  mover.callsOff = YES;
  [n pushViewController:f animated:YES];
  CHECK(until(^{ return [heard containsObject:@"R.+did"]; }), "a cancelled push ends", "%s", take().UTF8String);
  spin(0.05);
  CHECK(n.topViewController == r && !f.parentViewController, "with the old screen", "no");
  CHECK(!f.isMovingToParentViewController, "a controller that was not pushed comes from nowhere", "it moves");
  take();
  mover.callsOff = NO;
  [n pushViewController:f animated:YES];
  until(^{ return [heard containsObject:@"F.didMove"]; });
  SAME(take(), @"F.willMove R.-will F.+will(to) R.-did F.+did(to) F.didMove", "a push");

  mover.callsOff = YES;
  [n popViewControllerAnimated:YES];
  CHECK(until(^{ return [heard containsObject:@"F.+did"]; }), "a cancelled pop ends", "%s", take().UTF8String);
  spin(0.05);
  SAME(take(), @"F.willLeave F.-will(from) R.+will R.-will F.+will R.-did F.+did", "a cancelled pop");
  CHECK(n.topViewController == f && f.view.window && !f.isMovingFromParentViewController, "leaves the top where it is",
        "it moves");
  mover.callsOff = NO;
  Page *cover = [Page named:@"M"];
  present(n, cover, UIModalPresentationFullScreen, NO);
  dismiss(n, NO);
  SAME(take(), @"M.load F.-will M.+will M.+did F.-did M.-will F.+will F.+did M.-did", "a screen over it says so");
  // On its way out, and put back before it is gone.
  [n popViewControllerAnimated:YES];
  [w layoutIfNeeded];
  n.viewControllers = @[ r, f ];
  until(^{ return [heard containsObject:@"F.didMove"]; });
  spin(0.05);
  CHECK(n.topViewController == f && f.view.window && !f.isMovingFromParentViewController, "a pop that is taken back",
        "it moves");
  take();
  [n popViewControllerAnimated:YES];
  until(^{ return [heard containsObject:@"F.didLeave"]; });
  SAME(take(), @"F.willLeave F.-will(from) R.+will F.-did(from) R.+did F.didLeave", "a pop");
  n.delegate = nil;
  // Nothing is left while one is on its way in, and then there is something again.
  [n pushViewController:f animated:YES];
  [w layoutIfNeeded];
  n.viewControllers = @[];
  [w layoutIfNeeded];
  spin(0.05);
  CHECK(!n.topViewController && !f.view.window && !r.view.window && !f.parentViewController, "a stack without any", "%s",
        n.viewControllers.description.UTF8String);
  n.viewControllers = @[ r ];
  [w layoutIfNeeded];
  spin(0.05);
  CHECK(n.topViewController == r && r.view.window && !f.view.window, "and with one again", "%s",
        n.viewControllers.description.UTF8String);
  take();

  // The lower of two screens goes while the upper one is on its way out.
  r = root(w, @"R");
  Page *lower = [Page named:@"L"], *upper = [Page named:@"U"];
  present(r, lower, UIModalPresentationPageSheet, NO);
  present(lower, upper, UIModalPresentationPageSheet, NO);
  [lower dismissViewControllerAnimated:YES completion:nil];
  dismiss(r, NO);
  CHECK(!r.presentedViewController && !lower.presentedViewController && !lower.view.window && !upper.view.window,
        "both are gone", "%s", r.presentedViewController.description.UTF8String);
  take();

  // Presentations: called off on the way up and on the way down. The presenter's view comes out of the animator's.
  r = root(w, @"R");
  UIView *beside = [UIView new];
  beside.userInteractionEnabled = NO;
  [w addSubview:beside];
  f = [Flagged named:@"F"];
  f.transitioningDelegate = mover;
  f.modalPresentationStyle = UIModalPresentationFullScreen;
  mover.callsOff = YES;
  [r presentViewController:f animated:YES completion:nil];
  UIPresentationController *before = f.presentationController;
  CHECK(until(^{ return [heard containsObject:@"R.+did"]; }), "a cancelled presentation ends", "%s", take().UTF8String);
  SAME(take(), @"F.load(up) R.-will F.+will(up) F.-will F.-did R.+will R.+did", "a cancelled presentation");
  CHECK(!r.presentedViewController && !f.isBeingPresented && !before.containerView, "leaves nothing", "it does");
  CHECK(r.view.superview == w && r.view.window == w && w.subviews.lastObject == beside, "the presenter's view is back",
        "%s", w.subviews.description.UTF8String);
  mover.callsOff = NO;
  present(r, f, UIModalPresentationFullScreen, YES);
  SAME(take(), @"R.-will F.+will(up) F.+did(up) R.-did", "a presentation");
  mover.callsOff = YES;
  [r dismissViewControllerAnimated:YES completion:nil];
  CHECK(until(^{ return [heard containsObject:@"R.-did"]; }), "a cancelled dismissal ends", "%s", take().UTF8String);
  SAME(take(), @"F.-will(down) R.+will F.+will F.+did R.-will R.-did", "a cancelled dismissal");
  CHECK(r.presentedViewController == f && f.view.window && !r.view.window && !f.isBeingDismissed, "leaves it there",
        "no");
  mover.callsOff = NO;
  dismiss(r, YES);
  SAME(take(), @"F.-will(down) R.+will R.+did F.-did(down)", "a dismissal");
  CHECK(r.view.superview == w && CGRectEqualToRect(r.view.frame, w.bounds) && w.subviews.lastObject == beside,
        "the presenter's view is back from the animator's container", "it is in %s",
        r.view.superview.description.UTF8String);
  [beside removeFromSuperview];
  // Of several that go together the top one is what the user sees leave.
  Page *s = [Page named:@"S"];
  f = [Flagged named:@"F"];
  present(r, s, UIModalPresentationPageSheet, NO);
  present(s, f, UIModalPresentationPageSheet, NO);
  take();
  dismiss(r, NO);
  SAME(take(), @"F.-will(down) F.-did(down) S.-will S.-did", "a dismissal of two");
}

// A data source that counts how often it is asked.
@interface Album : NSObject <UIPageViewControllerDataSource>
@property(nonatomic, strong) NSArray<UIViewController *> *pages;
@property(nonatomic) NSInteger index, count;
@property(nonatomic) int asked;
@end
@implementation Album
- (UIViewController *)at:(NSInteger)i { return i >= 0 && i < (NSInteger)_pages.count ? _pages[(NSUInteger)i] : nil; }
- (UIViewController *)pageViewController:(UIPageViewController *)p
      viewControllerBeforeViewController:(UIViewController *)vc {
  return [self at:(NSInteger)[_pages indexOfObject:vc] - 1];
}
- (UIViewController *)pageViewController:(UIPageViewController *)p
       viewControllerAfterViewController:(UIViewController *)vc {
  _asked++;
  return [self at:(NSInteger)[_pages indexOfObject:vc] + 1];
}
- (NSInteger)presentationCountForPageViewController:(UIPageViewController *)p { return _count; }
- (NSInteger)presentationIndexForPageViewController:(UIPageViewController *)p { return _index; }
@end
static UIPageControl *dots_of(UIPageViewController *p) {
  for (UIView *v in p.view.subviews)
    if ([v isKindOfClass:[UIPageControl class]]) return (UIPageControl *)v;
  return nil;
}
static void pages(UIWindow *w) {
  Album *album = [Album new];
  album.pages = @[ [UIViewController new], [UIViewController new], [UIViewController new], [UIViewController new] ];
  album.count = 4;
  UIPageViewController *p =
      [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                      navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                    options:nil];
  p.dataSource = album;
  void (^set)(int) = ^(int i) {
    [p setViewControllers:@[ album.pages[i] ] direction:UIPageViewControllerNavigationDirectionForward animated:NO
               completion:nil];
    spin(0.05);
  };
  set(0);
  w.rootViewController = p;
  until(^{ return (BOOL)(dots_of(p) != nil); });
  spin(0.05);
  UIPageControl *dots = dots_of(p);
  CHECK(dots.numberOfPages == 4 && dots.currentPage == 0, "dots", "%ld of %ld", (long)dots.currentPage,
        (long)dots.numberOfPages);
  album.index = 2;
  album.count = 5;
  set(2);
  CHECK(dots.numberOfPages == 5 && dots.currentPage == 2, "the data source says anew when the page is set",
        "%ld of %ld", (long)dots.currentPage, (long)dots.numberOfPages);
  int asked = album.asked;
  set(2);
  CHECK(album.asked > asked, "the same page again: its neighbours are asked for again", "no");

  // An index that never changes says where it starts. A tap moves the control, which then tells the page controller.
  album.index = 0;
  album.count = 4;
  set(0);
  void (^tap)(int) = ^(int step) {
    dots.currentPage += step;
    [dots sendActionsForControlEvents:UIControlEventValueChanged];
    UIViewController *now = p.viewControllers[0];
    until(^{ return (BOOL)(p.childViewControllers.count == 1 && now.view.window); });
    spin(0.05);
  };
  int steps[] = {1, 1, -1, 1, 1, -1, -1, -1}, want[] = {1, 2, 1, 2, 3, 2, 1, 0};
  for (int i = 0; i < 8; i++) {
    tap(steps[i]);
    CHECK(p.viewControllers[0] == album.pages[want[i]] && dots.currentPage == want[i], "a tap beside the dot",
          "step %d: page %lu, dot %ld", i, (unsigned long)[album.pages indexOfObject:p.viewControllers[0]],
          (long)dots.currentPage);
  }
  album.count = 6;
  set(3);
  dots.currentPage = 3;
  tap(1);
  CHECK(p.viewControllers[0] == album.pages[3] && dots.currentPage == 0, "no page there: the dot stays", "%ld",
        (long)dots.currentPage);
  p.dataSource = nil;
  [w layoutIfNeeded];
  CHECK(!dots_of(p), "no data source, no dots", "they stay");
}

static void styles(UIWindow *w) {
  Page *p = [Page named:@"P"];
  p.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  CHECK(!p.viewLoaded && p.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark,
        "a style loads no view", "it does");
  CHECK(style_of(p) == UIUserInterfaceStyleDark, "the view has it from the start", "%ld", (long)style_of(p));
  UIView *other = [UIView new], *inner = [UIView new];
  [other addSubview:inner];
  p.view = other;
  CHECK(inner.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, "and a view that is set", "no");
  w.rootViewController = p;
  until(^{ return [heard containsObject:@"P.+did"]; });
  __block int told = 0;
  [inner registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                     withHandler:^(id<UITraitEnvironment> v, UITraitCollection *before) { told++; }];
  p.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
  CHECK(told == 1 && style_of(p) == UIUserInterfaceStyleLight, "back to the screen's", "%d %ld", told,
        (long)style_of(p));
  // One that is on the screen when a controller takes it.
  UIView *shown = [UIView new];
  [p.view addSubview:shown];
  Page *q = [Page named:@"Q"];
  q.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  told = 0;
  [shown registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                     withHandler:^(id<UITraitEnvironment> v, UITraitCollection *before) { told++; }];
  q.view = shown;
  CHECK(told == 1 && style_of(q) == UIUserInterfaceStyleDark, "a view on the screen that gets a controller", "%d",
        told);
  take();
}

// Registrations are told of the traits that they are for, an app's own among them; overrides go inwards from whoever has set them.
@interface LifeRank : NSObject <UINSIntegerTraitDefinition>
@end
@implementation LifeRank
+ (NSInteger)defaultValue {
  return 7;
}
@end
@interface LifeTint : NSObject <UIObjectTraitDefinition>
@end
@implementation LifeTint
+ (id<NSObject>)defaultValue {
  return @"plain";
}
+ (BOOL)affectsColorAppearance {
  return YES;
}
+ (NSString *)identifier {
  return @"check.tint";
}
@end
static int gNone, gOne, gTwo;
@interface LifeTold : NSObject
@end
@implementation LifeTold
- (void)none {
  gNone++;
}
- (void)one:(id)sender {
  gOne += [sender isKindOfClass:[UIView class]];
}
- (void)two:(id)sender before:(UITraitCollection *)before {
  gTwo += [before valueForNSIntegerTrait:[LifeRank class]];
}
@end
static void traits(UIWindow *w) {
  Page *p = root(w, @"P");
  UIView *inner = [UIView new];
  [p.view addSubview:inner];
  w.windowScene.traitOverrides.userInterfaceLevel = UIUserInterfaceLevelElevated;
  CHECK(inner.traitCollection.userInterfaceLevel == UIUserInterfaceLevelElevated &&
            w.windowScene.traitCollection.userInterfaceLevel == UIUserInterfaceLevelElevated,
        "a scene's go to what is in its windows", "no");
  [w.windowScene.traitOverrides removeTrait:UITraitUserInterfaceLevel.class];
  CHECK(inner.traitCollection.userInterfaceLevel == UIUserInterfaceLevelBase, "until removed", "no");

  __block int style = 0, rank = 0, scene = 0, page = 0;
  [inner registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                     withHandler:^(id<UITraitEnvironment> v, UITraitCollection *before) { style++; }];
  id<UITraitChangeRegistration> r = [inner registerForTraitChanges:@[ LifeRank.class ]
                                                       withHandler:^(UIView *v, UITraitCollection *before) {
                                                         rank += v == inner && [before valueForNSIntegerTrait:LifeRank.class] == 7;
                                                       }];
  [p registerForTraitChanges:@[ LifeRank.class ]
                 withHandler:^(id<UITraitEnvironment> v, UITraitCollection *before) { page += v == p; }];
  [w.windowScene registerForTraitChanges:@[ LifeRank.class ]
                             withHandler:^(id<UITraitEnvironment> v, UITraitCollection *before) { scene++; }];
  LifeTold *told = [LifeTold new];
  [inner registerForTraitChanges:@[ LifeRank.class ] withTarget:told action:@selector(none)];
  [inner registerForTraitChanges:@[ LifeRank.class ] withTarget:told action:@selector(one:)];
  [inner registerForTraitChanges:@[ LifeRank.class ] withTarget:told action:@selector(two:before:)];
  CHECK([inner.traitCollection valueForNSIntegerTrait:LifeRank.class] == 7, "its value by default", "no");
  [p.traitOverrides setNSIntegerValue:3 forTrait:LifeRank.class];
  CHECK([inner.traitCollection valueForNSIntegerTrait:LifeRank.class] == 3, "one of the app's, from a controller", "no");
  CHECK(style == 0 && rank == 1 && page == 1 && scene == 0, "told to those that asked", "%d %d %d %d", style, rank, page, scene);
  CHECK(gNone == 1 && gOne == 1 && gTwo == 7, "actions with none, one and two", "%d %d %d", gNone, gOne, gTwo);
  [p.traitOverrides setNSIntegerValue:3 forTrait:LifeRank.class];
  CHECK(rank == 1 && [p.traitOverrides containsTrait:LifeRank.class], "nothing new, nothing told", "%d", rank);
  [inner.traitOverrides setNSIntegerValue:4 forTrait:LifeRank.class];
  CHECK(page == 1 && gNone == 2 && [p.view.traitCollection valueForNSIntegerTrait:LifeRank.class] == 3, "a view's own goes inwards", "%d %d",
        page, gNone);
  [inner unregisterForTraitChanges:r];
  [inner.traitOverrides removeTrait:LifeRank.class];
  [w.windowScene.traitOverrides setNSIntegerValue:9 forTrait:LifeRank.class];
  CHECK(rank == 1 && scene == 1 && gNone == 3, "no more once it is off; the scene's", "%d %d %d", rank, scene, gNone);
  [w.windowScene.traitOverrides removeTrait:LifeRank.class];
  p.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  CHECK(style == 1 && gNone == 3, "and the system's", "%d %d", style, gNone);

  // Colors that depend on one.
  UITraitCollection *red = [UITraitCollection traitCollectionWithObject:@"red" forTrait:LifeTint.class], *none = [UITraitCollection new];
  CHECK([red hasDifferentColorAppearanceComparedToTraitCollection:none], "a trait that colors depend on", "no");
  CHECK(![[UITraitCollection traitCollectionWithNSIntegerValue:1 forTrait:LifeRank.class]
            hasDifferentColorAppearanceComparedToTraitCollection:none],
        "and one that they do not", "no");
  CHECK([[red objectForTrait:LifeTint.class] isEqual:@"red"] && [[none objectForTrait:LifeTint.class] isEqual:@"plain"], "an object", "no");
  CHECK([[red changedTraitsFromTraitCollection:none] isEqual:[NSSet setWithObject:LifeTint.class]], "what has changed", "%@",
        [red changedTraitsFromTraitCollection:none]);
  CHECK([UITraitCollection.systemTraitsAffectingColorAppearance containsObject:UITraitUserInterfaceStyle.class] &&
            [UITraitCollection.systemTraitsAffectingImageLookup containsObject:UITraitDisplayScale.class],
        "the system's lists", "no");
  UIColor *c = [UIColor colorWithDynamicProvider:^(UITraitCollection *t) {
    return [[t objectForTrait:LifeTint.class] isEqual:@"red"] ? UIColor.redColor : UIColor.blueColor;
  }];
  CHECK([[c resolvedColorWithTraitCollection:red] isEqual:UIColor.redColor], "a color by it", "no");

  // A presentation's go to what is presented.
  Page *sheet = [Page named:@"S"];
  sheet.modalPresentationStyle = UIModalPresentationFullScreen;
  UIPresentationController *shown = sheet.presentationController;
  __block int presented = 0;
  [shown registerForTraitChanges:@[ LifeRank.class ]
                     withHandler:^(id<UITraitEnvironment> v, UITraitCollection *before) { presented += v == shown; }];
  [p presentViewController:sheet animated:NO completion:nil];
  until(^{ return (BOOL)(sheet.viewIfLoaded.window != nil); });
  presented = 0;
  [shown.traitOverrides setNSIntegerValue:5 forTrait:LifeRank.class];
  CHECK([sheet.traitCollection valueForNSIntegerTrait:LifeRank.class] == 5 && presented == 1, "a presentation's", "%d", presented);
  shown.overrideTraitCollection = [UITraitCollection traitCollectionWithUserInterfaceLevel:UIUserInterfaceLevelElevated];
  CHECK(sheet.traitCollection.userInterfaceLevel == UIUserInterfaceLevelElevated, "and the older way", "no");
  [p dismissViewControllerAnimated:NO completion:nil];
  until(^{ return (BOOL)(p.presentedViewController == nil); });
  take();
}

// Who is told, of what, and when: moves, layout, a controller and its view, presentations, and callbacks that change something themselves.
@interface LifeReader : UIView {
 @public
  int _laid;
  BOOL _reads, _sets;
}
@end
@implementation LifeReader
- (void)layoutSubviews {
  [super layoutSubviews];
  _laid++;
  if (_reads) (void)self.traitCollection.horizontalSizeClass;
  if (_sets) self.traitOverrides.horizontalSizeClass = UIUserInterfaceSizeClassRegular;
}
@end
static NSInteger rank(id<UITraitEnvironment> e) { return [e.traitCollection valueForNSIntegerTrait:LifeRank.class]; }
static void setRank(id<UITraitChangeObservable> e, NSInteger n) {
  if (n) [[(id)e traitOverrides] setNSIntegerValue:n forTrait:LifeRank.class];
  else [[(id)e traitOverrides] removeTrait:LifeRank.class];
}
static NSMutableString *hear(id<UITraitChangeObservable> e) {  // "7>5 " for each
  NSMutableString *all = [NSMutableString string];
  [e registerForTraitChanges:@[ LifeRank.class ]
                 withHandler:^(id<UITraitEnvironment> v, UITraitCollection *before) {
                   [all appendFormat:@"%ld>%ld ", (long)[before valueForNSIntegerTrait:LifeRank.class], (long)rank(v)];
                 }];
  return all;
}
static void traitRounds(UIWindow *w) {
  Page *p = root(w, @"P");
  UIView *a = [UIView new], *b = [UIView new], *v = [UIView new], *in = [UIView new];
  [p.view addSubview:a];
  [p.view addSubview:b];
  [v addSubview:in];
  [a addSubview:v];
  NSMutableString *ofView = hear(v), *within = hear(in);
  setRank(a, 5);
  [b addSubview:v];
  [a addSubview:v];
  SAME(ofView, @"7>5 5>7 7>5 ", "a view that moves in its window has what is there");
  SAME(within, @"7>5 5>7 7>5 ", "and what is in it");
  a.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  v.backgroundColor = UIColor.systemBackgroundColor;
  [b addSubview:v];
  CHECK(CGColorEqualToColor(v.layer.backgroundColor, [UIColor.systemBackgroundColor
            resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight]].CGColor),
        "its colors too", "%s", [(__bridge id)v.layer.backgroundColor description].UTF8String);

  LifeReader *reads = [LifeReader new], *other = [LifeReader new];
  reads->_reads = YES;
  [p.view addSubview:reads];
  [p.view addSubview:other];
  [w layoutIfNeeded];
  int was = reads->_laid, had = other->_laid;
  p.traitOverrides.horizontalSizeClass = UIUserInterfaceSizeClassRegular;
  [w layoutIfNeeded];
  CHECK(reads->_laid == was + 1 && other->_laid == had, "layoutSubviews runs again where it looked at the traits", "%d %d", reads->_laid - was,
        other->_laid - had);
  [p.traitOverrides removeTrait:UITraitHorizontalSizeClass.class];

  reads->_sets = YES;
  was = reads->_laid;
  [reads setNeedsLayout];
  [w layoutIfNeeded];
  CHECK(reads->_laid == was + 2, "one that sets what it reads comes to rest", "%d", reads->_laid - was);

  // What the view sets is not its controller's.
  NSMutableString *ofPage = hear(p), *ofRoot = hear(p.view);
  setRank(p.view, 4);
  CHECK(rank(p) == 7 && rank(p.view) == 4 && !ofPage.length, "a root view's own are not its controller's", "%ld %s", (long)rank(p), ofPage.UTF8String);
  setRank(p, 6);
  CHECK(rank(p) == 6 && rank(p.view) == 4, "nor the other way", "%ld", (long)rank(p));
  SAME(ofPage, @"7>6 ", "and is told of its own");
  setRank(p.view, 0);
  SAME(ofRoot, @"7>4 4>6 ", "while the view hears of what it has");
  setRank(p, 0);

  // One that is taken off by another, and one that comes from within.
  __block id<UITraitChangeRegistration> second = nil;
  __block int late = 0, deep = 0;
  UIView *c = [UIView new];
  [p.view addSubview:c];
  id<UITraitChangeRegistration> first = [c registerForTraitChanges:@[ LifeRank.class ]
                                                       withHandler:^(UIView *x, UITraitCollection *before) { [x unregisterForTraitChanges:second]; }];
  second = [c registerForTraitChanges:@[ LifeRank.class ] withHandler:^(UIView *x, UITraitCollection *before) { late++; }];
  setRank(c, 1);
  CHECK(!late, "one that is off is not called any more", "%d", late);
  [c unregisterForTraitChanges:first];
  setRank(c, 0);
  Page *q = root(w, @"Q");
  UIView *leaf = [UIView new];
  [q.view addSubview:leaf];
  id<UITraitChangeRegistration> back = [q registerForTraitChanges:@[ LifeRank.class ]
                                                      withHandler:^(UIViewController *x, UITraitCollection *before) {
                                                        if (rank(x) == 3 && !deep++) setRank(x, 2);
                                                      }];
  NSMutableString *after = hear(q), *root = hear(q.view), *ofLeaf = hear(leaf);
  setRank(w.windowScene, 3);
  SAME(after, @"7>2 ", "a change made by a callback: each hears of what there is in the end");
  SAME(root, @"7>2 ", "the view too");
  SAME(ofLeaf, @"7>2 ", "and what is in it");
  [q unregisterForTraitChanges:back];
  setRank(q, 0);
  setRank(w.windowScene, 0);
  SAME(after, @"7>2 2>3 3>7 ", "and goes on from there");

  // One takes another out.
  UIView *one = [UIView new], *two = [UIView new];
  [q.view addSubview:one];
  [q.view addSubview:two];
  [one registerForTraitChanges:@[ LifeRank.class ] withHandler:^(UIView *x, UITraitCollection *before) { if (rank(x) == 7) [two removeFromSuperview]; }];
  NSMutableString *gone = hear(two);
  setRank(q, 8);
  setRank(q, 0);
  SAME(gone, @"7>8 ", "a view that another's callback has taken out is told nothing");

  // A window that its scene had traits for already.
  setRank(w.windowScene, 9);
  UIWindow *made = [[UIWindow alloc] initWithWindowScene:w.windowScene];
  NSMutableString *ofWindow = hear(made);
  made.hidden = NO;
  setRank(w.windowScene, 0);
  SAME(ofWindow, @"9>7 ", "a window begins with its scene's");
  made.hidden = YES;
  setRank(w.windowScene, 9);
  made.hidden = NO;
  SAME(ofWindow, @"9>7 7>9 ", "and hears of what it has missed");
  made.hidden = YES;
  setRank(w.windowScene, 0);

  // A presentation has its own, not those of what it presents.
  Page *sheet = [Page named:@"S"];
  sheet.modalPresentationStyle = UIModalPresentationFullScreen;
  UIPresentationController *shown = sheet.presentationController;
  [q presentViewController:sheet animated:NO completion:nil];
  until(^{ return (BOOL)(sheet.viewIfLoaded.window != nil); });
  NSMutableString *ofShown = hear(shown);
  setRank(sheet, 5);
  CHECK(rank(shown) == 7 && !ofShown.length, "what is presented sets nothing for its presentation", "%s", ofShown.UTF8String);
  setRank(w.windowScene, 9);
  CHECK(rank(sheet) == 5, "it keeps its own", "%ld", (long)rank(sheet));
  SAME(ofShown, @"7>9 ", "while the presentation hears of the scene's");
  setRank(w.windowScene, 0);
  [q dismissViewControllerAnimated:NO completion:nil];
  until(^{ return (BOOL)(q.presentedViewController == nil); });

  UITraitCollection *none = [[UITraitCollection new] traitCollectionByModifyingTraits:^(id<UIMutableTraits> t) {
    [t setObject:nil forTrait:UITraitTypesettingLanguage.class];
  }];
  CHECK(!none.typesettingLanguage && ![none changedTraitsFromTraitCollection:[UITraitCollection new]].count, "no language is no language", "%s",
        [(id)none.typesettingLanguage description].UTF8String);
  take();
}

// A child under a parent that is there already: it has appeared once the turn's layout is done.
static void children(UIWindow *w) {
  Page *r = root(w, @"R"), *k = [Page named:@"K"];
  (void)k.view;
  take();
  void (^add)(void) = ^{
    [r addChildViewController:k];
    [r.view addSubview:k.view];
    [k say:@"added"];
    k.view.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
      [k.view.topAnchor constraintEqualToAnchor:r.view.topAnchor constant:100],
      [k.view.leadingAnchor constraintEqualToAnchor:r.view.leadingAnchor constant:40],
      [k.view.widthAnchor constraintEqualToConstant:200],
      [k.view.heightAnchor constraintEqualToConstant:80],
    ]];
    [k didMoveToParentViewController:r];
  };
  void (^take_out)(void) = ^{
    [k willMoveToParentViewController:nil];
    [k.view removeFromSuperview];
    [k removeFromParentViewController];
  };
  add();
  until(^{ return [heard containsObject:@"K.+did"]; });
  SAME(take(), @"K.willMove K.+will K.added K.didMove K.+did", "a child has appeared after the turn it is added in");
  CHECK(CGRectEqualToRect(k.seen, CGRectMake(40, 100, 200, 80)), "in the place its constraints give it", "%g %g %g %g",
        k.seen.origin.x, k.seen.origin.y, k.seen.size.width, k.seen.size.height);
  take_out();
  SAME(take(), @"K.willLeave K.-will K.-did K.didLeave", "it leaves at once");
  add();
  take_out();
  spin(0.1);
  SAME(take(), @"K.willMove K.+will K.added K.didMove K.willLeave K.-will K.-did K.didLeave",
       "one that leaves in the same turn has not appeared");
  add();
  take_out();
  add();
  spin(0.1);
  CHECK([take() hasSuffix:@"K.didLeave K.willMove K.+will K.added K.didMove K.+did"], "and is back in that turn", "no");

  // Taken out of a parent that is itself on its way out.
  Page *full = [Page named:@"F"];
  full.modalPresentationStyle = UIModalPresentationFullScreen;
  [r presentViewController:full animated:YES completion:nil];
  [heard removeAllObjects];
  take_out();
  SAME(take(), @"K.willLeave K.-did K.didLeave", "a child leaves a parent that disappears");
  until(^{ return [heard containsObject:@"R.-did"]; });
  dismiss(r, NO);
  take();
}

// Hiding a window is leaving the screen for all that it shows.
static void hidden(UIWindow *w) {
  UIWindow *second = [[UIWindow alloc] initWithFrame:w.bounds];
  second.windowLevel = 10;
  Page *r = [Page named:@"R"], *k = [Page named:@"K"];
  [r addChildViewController:k];
  [r.view addSubview:k.view];
  [k didMoveToParentViewController:r];
  take();
  second.rootViewController = r;
  void (^show)(BOOL) = ^(BOOL shown) {
    second.hidden = !shown;
    spin(0.1);
  };
  show(YES);
  SAME(take(), @"R.+will K.+will K.+did R.+did", "a window that is shown");
  second.hidden = NO;
  second.hidden = YES;
  SAME(take(), @"R.-will K.-will K.-did R.-did", "a window that is hidden");
  spin(0.1);
  second.hidden = YES;
  SAME(take(), @"", "hidden again: nothing");
  // What is done to it meanwhile is heard when it is shown.
  Page *more = [Page named:@"M"];
  [r addChildViewController:more];
  [r.view addSubview:more.view];
  [more didMoveToParentViewController:r];
  spin(0.1);
  SAME(take(), @"M.willMove M.load M.didMove", "a child in a hidden window waits");
  second.hidden = NO;
  SAME(take(), @"R.+will K.+will M.+will", "shown again");
  until(^{ return [heard containsObject:@"R.+did"]; });
  SAME(take(), @"K.+did M.+did R.+did", "and there");
  second.hidden = YES;
  second.hidden = NO;
  second.hidden = YES;
  spin(0.1);
  SAME(take(), @"R.-will K.-will M.-will K.-did M.-did R.-did R.+will K.+will M.+will R.-will K.-will M.-will "
               @"K.-did M.-did R.-did", "on and off in one turn");
  show(YES);
  take();

  // A sheet is seen together with what is below it; a full screen alone.
  Page *s = [Page named:@"S"], *full = [Page named:@"F"];
  present(r, s, UIModalPresentationPageSheet, NO);
  take();
  show(NO);
  SAME(take(), @"R.-will K.-will M.-will S.-will K.-did M.-did R.-did S.-did", "with a sheet");
  show(YES);
  SAME(take(), @"R.+will K.+will M.+will S.+will K.+did M.+did R.+did S.+did", "and back with it");
  dismiss(r, NO);
  present(r, full, UIModalPresentationFullScreen, NO);
  take();
  show(NO);
  SAME(take(), @"F.-will F.-did", "with a full screen");
  show(YES);
  SAME(take(), @"F.+will F.+did", "and back with it");
  CHECK(!r.view.window, "what it covers stays away", "it is back");
  dismiss(r, NO);
  SAME(take(), @"F.-will R.+will K.+will M.+will K.+did M.+did R.+did F.-did", "until the dismissal");
  // In the context of a child.
  k.definesPresentationContext = YES;
  present(k, full, UIModalPresentationCurrentContext, NO);
  take();
  show(NO);
  SAME(take(), @"R.-will M.-will F.-will M.-did R.-did F.-did", "with one in a child's place");
  show(YES);
  SAME(take(), @"R.+will M.+will F.+will M.+did R.+did F.+did", "and back with it");
  dismiss(k, NO);
  show(NO);
  second.rootViewController = nil;
  [w makeKeyAndVisible];
  take();
}

// A child of the app's own in one of UIKit's containers, a player above the pages, is seen when the container is. The
// container has a page A in it.
static void beside(UIWindow *w, UIViewController *container, NSString *kind) {
  UIWindow *second = [[UIWindow alloc] initWithFrame:w.bounds];
  second.windowLevel = 10;
  void (^show)(BOOL) = ^(BOOL shown) {
    second.hidden = !shown;
    spin(0.1);
  };
  void (^hear)(NSString *, NSString *) = ^(NSString *want, NSString *what) {
    NSString *got = take();
    CHECK([got isEqual:want], "a child beside a container's own", "%s, %s: got %s, expected %s", kind.UTF8String,
          what.UTF8String, got.UTF8String, want.UTF8String);
  };
  Page *x = [Page named:@"X"], *full = [Page named:@"F"];
  x.view.frame = CGRectMake(0, 400, 320, 60);
  (void)full.view;
  second.rootViewController = container;
  show(YES);
  show(NO);
  take();
  [container addChildViewController:x];
  [container.view addSubview:x.view];
  [x didMoveToParentViewController:container];
  spin(0.1);
  hear(@"X.willMove X.didMove", @"added while the window is hidden");
  show(YES);
  hear(@"A.+will X.+will A.+did X.+did", @"the window is shown");
  show(NO);
  hear(@"A.-will X.-will A.-did X.-did", @"and hidden");
  show(YES);
  take();
  present(container, full, UIModalPresentationFullScreen, NO);
  hear(@"A.-will X.-will F.+will F.+did A.-did X.-did", @"a full screen covers it");
  dismiss(container, NO);
  hear(@"F.-will A.+will X.+will A.+did X.+did F.-did", @"and goes");
  [x willMoveToParentViewController:nil];
  [x.view removeFromSuperview];
  [x removeFromParentViewController];
  hear(@"X.willLeave X.-will X.-did X.didLeave", @"it is taken out");
  show(NO);
  second.rootViewController = nil;
  [w makeKeyAndVisible];
  take();
}
static void besides(UIWindow *w) {
  UIPageViewController *p =
      [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                      navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                    options:nil];
  [p setViewControllers:@[ [Page named:@"A"] ] direction:UIPageViewControllerNavigationDirectionForward animated:NO
             completion:nil];
  beside(w, p, @"pages");
}

// Many apps make their tabs, or the first controller of a stack, with addChildViewController:.
@interface Tabs : UITabBarController
@end
@implementation Tabs
- (void)viewDidLoad {
  [super viewDidLoad];
  for (NSString *name in @[ @"A", @"B", @"C" ]) {
    UINavigationController *nav = [[UINavigationController alloc] init];
    [nav addChildViewController:[Page named:name]];
    nav.tabBarItem.title = name;
    [self addChildViewController:nav];
  }
}
@end
static void byChildren(UIWindow *w) {
  Tabs *tabs = [Tabs new];
  w.rootViewController = nil;
  take();
  w.rootViewController = tabs;
  spin(0.2);
  CHECK([[tabs.tabBar.items valueForKey:@"title"] isEqual:(@[ @"A", @"B", @"C" ])], "children are tabs", "%s",
        [[tabs.tabBar.items valueForKey:@"title"] description].UTF8String);
  CHECK([tabs.childViewControllers isEqual:tabs.viewControllers] && tabs.selectedIndex == 0, "and the first is selected",
        "%lu", (unsigned long)tabs.selectedIndex);
  SAME(take(), @"A.willMove B.willMove C.willMove A.load A.didMove A.+will A.+did", "of three stacks one is shown");
  UINavigationController *nav = tabs.viewControllers[0], *second = tabs.viewControllers[1];
  Page *a = (Page *)nav.topViewController, *d = [Page named:@"D"], *e = [Page named:@"E"];
  CHECK(nav.viewControllers.count == 1 && a.view.window == w, "its view is on the screen", "it is not");
  [nav pushViewController:d animated:NO];
  spin(0.1);
  [nav addChildViewController:e];
  spin(0.1);
  CHECK(nav.topViewController == e && e.view.window == w && !a.view.window, "another child is pushed", "it is not");
  take();
  // One that leaves its parent is off the stack, wherever it was; the usual way to skip a step on the way back.
  [d removeFromParentViewController];
  CHECK([nav.viewControllers isEqual:(@[ a, e ])] && !d.parentViewController, "a child is off the stack at once", "%s",
        nav.viewControllers.description.UTF8String);
  spin(0.1);
  SAME(take(), @"D.willLeave D.didLeave", "and what is shown stays");
  [e removeFromParentViewController];
  CHECK(nav.topViewController == a && a.view.window == w && !e.parentViewController, "nor is the top one", "%s",
        nav.viewControllers.description.UTF8String);
  SAME(take(), @"E.willLeave E.-will A.+will E.-did A.+did E.didLeave", "which disappears");
  [nav presentViewController:e animated:NO completion:nil];  // raises for one that has a parent
  spin(0.1);
  CHECK(nav.presentedViewController == e, "it can be presented then", "it is not");
  [e dismissViewControllerAnimated:NO completion:nil];
  spin(0.1);
  // The others go while one is on its way, which it stays.
  [nav pushViewController:d animated:NO];
  [nav pushViewController:e animated:NO];
  spin(0.1);
  Page *f = [Page named:@"F"];
  [nav pushViewController:f animated:YES];
  spin(0.05);
  [d removeFromParentViewController];
  [e removeFromParentViewController];
  [nav.view layoutIfNeeded];
  CHECK(!d.parentViewController && nav.transitionCoordinator.animated && e.view.window, "the push goes on", "it does not");
  spin(0.6);
  CHECK([nav.viewControllers isEqual:(@[ a, f ])] && !e.parentViewController && !e.view.window && f.view.window == w,
        "and arrives", "%s", nav.viewControllers.description.UTF8String);
  [f removeFromParentViewController];
  take();
  tabs.selectedIndex = 1;
  spin(0.1);
  [nav removeFromParentViewController];
  spin(0.1);
  CHECK(tabs.viewControllers.count == 2 && tabs.tabBar.items.count == 2 && !nav.parentViewController, "a tab goes",
        "%s", tabs.viewControllers.description.UTF8String);
  CHECK(tabs.selectedViewController == second && tabs.selectedIndex == 0, "the selected one stays", "%lu",
        (unsigned long)tabs.selectedIndex);
  root(w, @"R");
  take();
}

// A page that does something, once, when it hears what `at` names.
@interface Eager : Page
@property(nonatomic, strong) NSMutableDictionary<NSString *, void (^)(void)> *at;
@end
@implementation Eager
- (void)say:(NSString *)what {
  [super say:what];
  void (^block)(void) = _at[what];
  _at[what] = nil;
  if (block) block();
}
@end
static Eager *eager(NSString *name) {
  Eager *p = [Eager named:name];
  p.at = [NSMutableDictionary dictionary];
  return p;
}
// Whether each page has heard of coming and going in turn, and the last of it is right for where its view is.
static NSString *wrong(NSArray<Page *> *pages, Page *shown) {
  for (Page *p in pages) {
    NSString *last = @"-did", *head = [p.name stringByAppendingString:@"."];
    for (NSString *entry in heard) {
      NSString *what = [entry substringFromIndex:head.length];
      if (![entry hasPrefix:head] || !([what hasPrefix:@"+"] || [what hasPrefix:@"-"])) continue;
      BOOL ok = [what isEqual:@"+will"]   ? [last hasPrefix:@"-"]
                : [what isEqual:@"-will"] ? [last hasPrefix:@"+"]
                                          : [last isEqual:[[what substringToIndex:1] stringByAppendingString:@"will"]];
      if (!ok) return [NSString stringWithFormat:@"%@ after %@%@", entry, head, last];
      last = what;
    }
    UIView *v = p.viewIfLoaded;
    BOOL there = v.window != nil;
    if (there != (p == shown)) return [NSString stringWithFormat:@"%@ in the window: %d", p.name, there];
    if (![last isEqual:there ? @"+did" : @"-did"]) return [NSString stringWithFormat:@"%@%@ was the last", head, last];
    if (there && fabs([v convertPoint:v.bounds.origin toView:nil].x) > 1)
      return [NSString stringWithFormat:@"%@ is beside the screen", p.name];
  }
  return nil;
}
#define SHOWS(vc, pages, name, ...) \
  do { \
    NSString *bad = wrong(pages, vc); \
    CHECK(!bad, name, "%s: %s", [NSString stringWithFormat:__VA_ARGS__].UTF8String, \
          [NSString stringWithFormat:@"%@ (%@)", bad, [heard componentsJoinedByString:@" "]].UTF8String); \
  } while (0)

// What many apps have to go on after a move: with its coordinator, or at once when there is none.
static void afterMove(UIViewController *container, void (^then)(void)) {
  id<UIViewControllerTransitionCoordinator> c = container.transitionCoordinator;
  if (c) [c animateAlongsideTransition:nil completion:^(id context) { then(); }];
  else then();
}

// Selects another tab, or changes the list, while a switch is on.
@interface TabMover : Mover <UITabBarControllerDelegate>
@property(nonatomic, copy) void (^asked)(void);
@end
@implementation TabMover
- (BOOL)tabBarController:(UITabBarController *)t shouldSelectViewController:(UIViewController *)vc {
  if (_asked) _asked();
  return YES;
}
- (id<UIViewControllerAnimatedTransitioning>)tabBarController:(UITabBarController *)t
           animationControllerForTransitionFromViewController:(UIViewController *)from
                                             toViewController:(UIViewController *)to {
  return self;
}
@end
// A page in a stack or behind a tab animates along with the move of its container, whose coordinator is its own.
static void along(UIWindow *w) {
  Eager *a = eager(@"A"), *b = eager(@"B");
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
  UITabBarController *t = [UITabBarController new];
  t.viewControllers = @[ n ];
  w.rootViewController = t;
  until(^{ return [heard containsObject:@"A.+did"]; });
  spin(0.05);
  CHECK(!a.transitionCoordinator, "no coordinator while nothing moves", "there is one");
  __block int with = 0, after = 0;
  __weak Eager *coming = b, *going = a;
  void (^join)(UIViewController *) = ^(UIViewController *page) {
    [page.transitionCoordinator animateAlongsideTransition:^(id c) { with++; } completion:^(id c) { after++; }];
  };
  b.at[@"+will"] = ^{ join(coming); };
  a.at[@"-will"] = ^{ join(going); };
  [n pushViewController:b animated:YES];
  until(^{ return [heard containsObject:@"B.+did"]; });
  spin(0.05);
  CHECK(with == 2 && after == 2, "pages go along with a push", "%d %d", with, after);
  a.at[@"+will"] = ^{ join(going); };
  [n popViewControllerAnimated:YES];
  until(^{ return [heard containsObject:@"B.-did"]; });
  spin(0.05);
  CHECK(with == 3 && after == 3, "and with a pop", "%d %d", with, after);
  take();
  // Asking for it while the view is loaded does not begin a push that waits.
  Eager *c = eager(@"C");
  __weak Eager *loading = c;
  c.at[@"load"] = ^{
    (void)loading.transitionCoordinator;
    [loading say:@"loaded"];
  };
  [n pushViewController:c animated:YES];
  [c loadViewIfNeeded];
  until(^{ return [heard containsObject:@"C.+did"]; });
  SAME([take() substringToIndex:27], @"C.willMove C.load C.loaded ", "a view is loaded before it appears");
}
static void tabsMeanwhile(UIWindow *w) {
  // The page that comes, and the one that goes, at each of their callbacks; with an animator, too.
  for (NSString *when in @[ @"C.load", @"C.+will", @"A.-will", @"A.-did", @"C.+did" ])
    for (int how = 0; how < 4; how++) {
      BOOL animated = how & 1, leaves = how & 2;
      Eager *a = eager(@"A"), *b = eager(@"B"), *c = eager(@"C");
      NSArray *all = @[ a, b, c ];
      UITabBarController *t = [UITabBarController new];
      TabMover *mover = [TabMover new];
      t.delegate = mover;
      t.viewControllers = all;
      w.rootViewController = t;
      until(^{ return [heard containsObject:@"A.+did"]; });
      take();
      [heard addObjectsFromArray:@[ @"A.+will", @"A.+did" ]];
      ([when hasPrefix:@"A"] ? a : c).at[[when substringFromIndex:2]] = ^{
        if (leaves) t.viewControllers = @[ b, a ];
        t.selectedIndex = 0;
      };
      if (animated) [t tabBar:t.tabBar didSelectItem:c.tabBarItem];
      else t.selectedIndex = 2;
      Page *want = leaves ? b : a;
      until(^{ return (BOOL)(want.viewIfLoaded.window && !c.viewIfLoaded.window && !t.transitionCoordinator); });
      spin(0.05);
      SHOWS(want, all, "another tab is selected in a callback", @"at %@, %d %d", when, animated, leaves);
      CHECK(t.selectedIndex == 0 && t.tabBar.selectedItem == want.tabBarItem, "which the bar marks", "%lu %s",
            (unsigned long)t.selectedIndex, t.tabBar.selectedItem.title.UTF8String);
      CHECK((c.parentViewController == nil) == leaves && a.parentViewController == t, "and the list has its children",
            "at %s, %d %d", when.UTF8String, animated, leaves);
      take();
    }
  // The list has another order, or is shorter, when the delegate has answered.
  Page *a = [Page named:@"A"], *b = [Page named:@"B"], *c = [Page named:@"C"];
  UITabBarController *t = [UITabBarController new];
  TabMover *mover = [TabMover new];
  t.viewControllers = @[ a, b, c ];
  t.delegate = mover;
  w.rootViewController = t;
  until(^{ return [heard containsObject:@"A.+did"]; });
  mover.asked = ^{ t.viewControllers = @[ a, c ]; };
  [t tabBar:t.tabBar didSelectItem:c.tabBarItem];
  spin(0.3);
  CHECK(t.selectedViewController == c && t.selectedIndex == 1, "the tab that was tapped", "%lu",
        (unsigned long)t.selectedIndex);
  SHOWS(c, (@[ a, c ]), "is shown", @"");
  take();

  // One that is taken off the list and put back in the same callback stays.
  mover.asked = nil;
  Eager *d = eager(@"D");
  NSArray *three = @[ a, c, d ];
  t.viewControllers = three;
  __block int went = 0;
  d.at[@"+will"] = ^{
    t.viewControllers = @[ a, c ];
    t.viewControllers = three;
    t.selectedIndex = 2;
  };
  // Its coordinator is of no use to those who ask when the switch is over.
  d.at[@"+did"] = ^{ afterMove(t, ^{ went++; }); };
  [t tabBar:t.tabBar didSelectItem:d.tabBarItem];
  spin(0.4);
  CHECK(d.parentViewController == t && d.view.window && t.selectedIndex == 2, "a tab that is put back", "%lu",
        (unsigned long)t.selectedIndex);
  CHECK(went == 1, "what waits for a switch that is over", "ran %d times", went);

  // The results of a search are a child of the controller they cover, and no tab.
  Page *results = [Page named:@"S"];
  UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:results];
  t.delegate = nil;
  t.navigationItem.searchController = search;
  w.rootViewController = [[UINavigationController alloc] initWithRootViewController:t];
  spin(0.1);
  search.active = YES;
  search.showsSearchResultsController = YES;
  spin(0.1);
  CHECK(results.parentViewController == t && results.view.window, "a search over tabs has its results there", "no");
  t.selectedIndex = 0;
  t.viewControllers = @[ a, c ];
  spin(0.1);
  CHECK(results.parentViewController == t && !d.parentViewController, "which stay when the tabs change", "%s",
        t.childViewControllers.description.UTF8String);
  search.active = NO;
  spin(0.1);
  CHECK(!results.parentViewController && !results.view.window, "and go with the search", "they do not");
  take();
}

// The stack changes at a callback, and the move is asked for at once: helpers with a completion read the coordinator.
static void stackMeanwhile(UIWindow *w) {
  for (NSString *when in @[ @"B.load", @"A.-will", @"B.+will", @"A.-did", @"B.+did" ])
    for (int how = 0; how < 4; how++) {
      BOOL animated = how & 1, replaces = how & 2;
      Eager *a = eager(@"A"), *b = eager(@"B");
      Page *x = [Page named:@"X"];
      UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
      w.rootViewController = n;
      until(^{ return [heard containsObject:@"A.+did"]; });
      take();
      [heard addObjectsFromArray:@[ @"A.+will", @"A.+did" ]];
      ([when hasPrefix:@"A"] ? a : b).at[[when substringFromIndex:2]] = ^{
        if (replaces) [n setViewControllers:@[ a, x ] animated:animated];
        else [n popViewControllerAnimated:animated];
        (void)n.transitionCoordinator;
        [n.view layoutIfNeeded];
      };
      [n pushViewController:b animated:animated];
      Page *want = replaces ? x : a;
      until(^{ return (BOOL)(want.viewIfLoaded.window && !b.parentViewController && !n.transitionCoordinator); });
      spin(0.05);
      SHOWS(want, (@[ a, b, x ]), "the stack changes in a callback", @"at %@, %d %d", when, animated, replaces);
      CHECK(n.topViewController == want && !b.parentViewController && !n.transitionCoordinator, "and nothing is left",
            "at %s, %d %d: %s", when.UTF8String, animated, replaces, n.viewControllers.description.UTF8String);
      CHECK(![when isEqual:@"B.load"] || ![heard containsObject:@"B.+will"],
            "one that takes itself off the stack in its viewDidLoad does not appear", "it does");
      take();
    }

  // One that has been pushed while another was on its way leaves the stack before its turn comes.
  Mover *mover = [Mover new];
  Eager *a = eager(@"A"), *b = eager(@"B");
  Page *c = [Page named:@"C"];
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
  void (^start)(NSArray *) = ^(NSArray *stack) {
    n.viewControllers = stack;
    spin(0.15);
    take();
    for (Page *p in stack) [heard addObjectsFromArray:@[ [p.name stringByAppendingString:@".+will"],
                                                         [p.name stringByAppendingString:@".+did"] ]];
  };
  w.rootViewController = n;
  start(@[ a ]);
  __weak Eager *weak = b;
  b.at[@"+did"] = ^{ n.viewControllers = @[ a, weak ]; };
  [n pushViewController:b animated:YES];
  [w layoutIfNeeded];
  [n pushViewController:c animated:YES];
  spin(0.6);
  CHECK(!c.viewLoaded && !c.parentViewController, "one that is off the stack again is not shown", "%s",
        [heard componentsJoinedByString:@" "].UTF8String);
  SHOWS(b, (@[ a, b, c ]), "the one below it is", @"");

  // What is pushed from a viewDidAppear: is still to come: it is pushed, not popped to, and arrives when it is there.
  n.delegate = mover;
  start(@[ a ]);
  __block BOOL coming = NO;
  Eager *d = eager(@"D");
  d.at[@"+will"] = ^{ coming = d.isMovingToParentViewController; };
  b.at[@"+did"] = ^{ [n pushViewController:d animated:YES]; };
  [n pushViewController:b animated:YES];
  until(^{ return [heard containsObject:@"D.didMove"]; });
  CHECK(mover.operation == UINavigationControllerOperationPush && coming, "a push from viewDidAppear:", "%ld %d",
        (long)mover.operation, coming);
  SAME([[heard subarrayWithRange:NSMakeRange(heard.count - 2, 2)] componentsJoinedByString:@" "], @"D.+did D.didMove",
       "which arrives when it is there");

  // A pop that is called off has put the stack back when its controllers hear of it.
  start(@[ a, b ]);
  mover.callsOff = YES;
  b.at[@"+did"] = ^{
    mover.callsOff = NO;
    [n pushViewController:c animated:NO];
  };
  [n popViewControllerAnimated:YES];
  until(^{ return [heard containsObject:@"C.+did"]; });
  CHECK([n.viewControllers isEqual:(@[ a, b, c ])] && c.view.window, "a push after a pop that was called off", "%s",
        n.viewControllers.description.UTF8String);

  // Those who ask for the coordinator when a move is over do not get that of this move, which takes nothing any more.
  start(@[ a, b ]);
  __block int went = 0;
  mover.callsOff = YES;
  b.at[@"+will"] = ^{ afterMove(n, ^{ went++; }); };
  [n popViewControllerAnimated:YES];
  until(^{ return [heard containsObject:@"A.-did"]; });
  spin(0.05);
  CHECK(went == 1, "what goes with a page that comes back", "ran %d times", went);
  mover.callsOff = NO;
  n.delegate = nil;
  start(@[ a, b ]);
  went = 0;
  b.at[@"-did"] = ^{
    [n pushViewController:c animated:YES];
    afterMove(n, ^{ went++; });
  };
  [n popViewControllerAnimated:YES];
  until(^{ return [heard containsObject:@"C.+did"]; });
  spin(0.05);
  CHECK(went == 1 && n.topViewController == c && c.view.window, "a push from viewDidDisappear: with a completion",
        "ran %d times", went);

  // One that is popped while the stack is covered is let go of, though no move takes it away.
  __weak Page *gone;
  start(@[ a ]);
  @autoreleasepool {
    Page *e = gone = [Page named:@"E"];
    [n pushViewController:e animated:YES];
    until(^{ return [heard containsObject:@"E.didMove"]; });
    spin(0.05);
  }
  @autoreleasepool {
    present(n, [Page named:@"M"], UIModalPresentationFullScreen, NO);
    [n popViewControllerAnimated:NO];
    dismiss(n, NO);
    spin(0.1);
  }
  CHECK(!gone && a.view.window, "a page that is popped out of sight is freed", "it is not");
  take();
}

// Pages, with a finger on them: the scroll view says so, and is moved by hand.
@interface Held : UIScrollView
@end
static BOOL holding;
@implementation Held
- (BOOL)isDragging { return holding; }
@end
@interface Book : Album <UIPageViewControllerDelegate>
@property(nonatomic, copy) void (^will)(void);
@property(nonatomic) int turns, done, undone;
@end
@implementation Book
- (NSInteger)presentationCountForPageViewController:(UIPageViewController *)p { return 0; }
- (void)pageViewController:(UIPageViewController *)p willTransitionToViewControllers:(NSArray *)to {
  _turns++;
  if (_will) _will();
}
- (void)pageViewController:(UIPageViewController *)p didFinishAnimating:(BOOL)finished
    previousViewControllers:(NSArray *)before transitionCompleted:(BOOL)completed {
  if (completed) _done++;
  else _undone++;
}
@end
static void pagesMeanwhile(UIWindow *w) {
  for (NSString *when in @[ @"will", @"A.-will", @"B.load", @"B.+will", @"A.-did", @"B.+did" ])
    for (int how = 0; how < 4; how++) {
      BOOL animated = how & 1, finger = how & 2;
      if (!finger && [when isEqual:@"will"]) continue;  // the delegate hears only of what the user does
      Eager *a = eager(@"A"), *b = eager(@"B"), *c = eager(@"C");
      Book *book = [Book new];
      book.pages = @[ a, b, c ];
      UIPageViewController *p =
          [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                          navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                        options:nil];
      p.dataSource = book;
      p.delegate = book;
      void (^set)(Page *, BOOL) = ^(Page *page, BOOL moves) {
        [p setViewControllers:@[ page ] direction:UIPageViewControllerNavigationDirectionForward animated:moves
                   completion:nil];
      };
      set(a, NO);
      w.rootViewController = p;
      until(^{ return [heard containsObject:@"A.+did"]; });
      spin(0.05);
      take();
      [heard addObjectsFromArray:@[ @"A.+will", @"A.+did" ]];
      __block BOOL says = NO;
      void (^back)(void) = ^{
        set(a, animated);
        says = p.viewControllers[0] == a;
      };
      if (![when isEqual:@"will"]) ([when hasPrefix:@"A"] ? a : b).at[[when substringFromIndex:2]] = back;
      else book.will = back;
      if (finger) {
        UIScrollView *s = (UIScrollView *)a.view.superview;
        object_setClass(s, [Held class]);
        double wide = s.bounds.size.width;
        holding = YES;
        for (int i = 1; i <= 8; i++) [s setContentOffset:CGPointMake(s.contentOffset.x + wide / 10, 0)];
        holding = NO;
        [s.delegate scrollViewDidEndDragging:s willDecelerate:NO];
      } else {
        set(b, YES);
      }
      until(^{ return (BOOL)(a.view.window && !b.parentViewController); });
      spin(0.05);
      SHOWS(a, (@[ a, b, c ]), "another page is set in a callback", @"at %@, %d %d", when, animated, finger);
      CHECK(says && p.viewControllers[0] == a && p.childViewControllers.count == 1 && !b.parentViewController,
            "and is the one there", "at %s, %d %d: %s", when.UTF8String, animated, finger,
            p.childViewControllers.description.UTF8String);
      if ([when isEqual:@"will"])
        CHECK(book.turns == 1 && book.done == 0 && book.undone == 1 && !b.viewLoaded,
              "a move that is forbidden does not begin", "%d %d %d", book.turns, book.done, book.undone);
      take();
    }

  // Another one is set before a page has arrived.
  Page *a = [Page named:@"A"], *b = [Page named:@"B"];
  UIPageViewController *p =
      [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                      navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                    options:nil];
  void (^set)(Page *) = ^(Page *page) {
    [p setViewControllers:@[ page ] direction:UIPageViewControllerNavigationDirectionForward animated:YES
               completion:^(BOOL finished) { [page say:@"set"]; }];
  };
  set(a);
  w.rootViewController = p;
  until(^{ return [heard containsObject:@"A.+did"]; });
  take();
  set(b);
  spin(0.1);
  set(a);
  CHECK(a.view.window && a.parentViewController == p, "the way back begins at once", "no");
  until(^{ return [heard containsObject:@"A.set"]; });
  SAME(take(), @"B.willMove B.load A.-will B.+will A.-did B.+did B.didMove A.willLeave A.didLeave B.set "
               @"A.willMove B.-will A.+will B.-did A.+did A.didMove B.willLeave B.didLeave A.set",
       "a page that is on its way gets there first");
}

// Code of the app runs all through a transition, and may ask for the next one there: in a callback, in a completion, as
// the delegate of a field that loses the keyboard. A block of a Busy page runs once, when the page hears that callback.
@interface Busy : Page <UITextFieldDelegate>
@end
@implementation Busy {
  NSMutableDictionary<NSString *, void (^)(void)> *_on;
}
- (void)when:(NSString *)what do:(void (^)(void))block {
  if (!_on) _on = [NSMutableDictionary dictionary];
  _on[what] = block;
}
- (void)say:(NSString *)what {
  [super say:what];
  void (^block)(void) = _on[what];
  [_on removeObjectForKey:what];
  if (block) block();
}
- (void)edit {
  UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(20, 100, 200, 40)];
  field.delegate = self;
  [self.view addSubview:field];
  [field becomeFirstResponder];
}
- (void)textFieldDidEndEditing:(UITextField *)field { [self say:@"ended"]; }
- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
  [self say:@"size"];
}
- (void)willTransitionToTraitCollection:(UITraitCollection *)traits
              withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  [super willTransitionToTraitCollection:traits withTransitionCoordinator:coordinator];
  [self say:@"traits"];
}
@end

static int up, down;  // completions of presentations and dismissals
static void show(UIViewController *from, UIViewController *vc, UIModalPresentationStyle style, BOOL animated) {
  vc.modalPresentationStyle = style;
  [from presentViewController:vc animated:animated completion:^{ up++; }];
}
static void go(UIViewController *presenter, BOOL animated) {
  [presenter dismissViewControllerAnimated:animated completion:^{ down++; }];
}
// A root R, and on it one sheet above the other.
static NSArray<Busy *> *stack(UIWindow *w, NSArray<NSString *> *names) {
  Busy *top = [Busy named:@"R"];
  NSMutableArray<Busy *> *all = [NSMutableArray arrayWithObject:top];
  take();
  w.rootViewController = top;
  until(^{ return [heard containsObject:@"R.+did"]; });
  for (NSString *name in names) {
    Busy *p = [Busy named:name];
    present(top, p, UIModalPresentationPageSheet, NO);
    [all addObject:top = p];
  }
  take();
  up = down = 0;
  return all;
}
// In the end the first is there alone, as if there had never been another, and `times` dismissals have said so.
static void alone(UIWindow *w, NSArray<Page *> *all, int times, const char *what) {
  CHECK(until(^{ return (BOOL)(down >= times); }), "a dismissal ends", "%s", what);
  spin(0.5);
  NSMutableString *off = [NSMutableString string];
  for (Page *p in all)
    if ((p.viewIfLoaded.window != nil) != (p == all[0]) || p.presentedViewController || p.presentingViewController ||
        p.isBeingPresented || p.isBeingDismissed)
      [off appendFormat:@" %@", p.name];
  CHECK(!off.length && w.subviews.count == 1, "the root is there alone", "%s: not so%s, %lu views in the window", what,
        off.UTF8String, (unsigned long)w.subviews.count);
  CHECK(down == times, "a dismissal ends once", "%s: %d", what, down);
}

// A dismissal ends what runs, and the editing: that may dismiss the same screen.
static void inTurn(UIWindow *w) {
  NSArray<Busy *> *all = stack(w, @[ @"A", @"B" ]);
  Busy *r = all[0], *a = all[1];
  [a dismissViewControllerAnimated:YES completion:^{ go(a, YES); }];
  [r dismissViewControllerAnimated:YES completion:nil];
  alone(w, all, 1, "two in turn, and both at once");
  SAME(take(), @"B.-will B.-did A.-will A.-did", "one after the other");
}
static void briefly(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObject:[Busy named:@"A"]];
  Busy *r = all[0], *a = all[1];
  [r presentViewController:a animated:YES completion:^{ go(r, YES); }];
  [r dismissViewControllerAnimated:YES completion:nil];
  alone(w, all, 1, "one that goes when it is there, and at once");
  SAME(take(), @"A.load A.+will A.+did A.-will A.-did", "it has come and gone");
}
// It is asked for again while it goes, and so does what waits for its end. It comes once.
static void twice(UIWindow *w) {
  NSArray<Busy *> *all = stack(w, @[ @"A" ]);
  Busy *r = all[0], *a = all[1];
  [r dismissViewControllerAnimated:YES completion:^{ down++, show(r, a, UIModalPresentationPageSheet, YES); }];
  NSString *name = raised(^{ show(r, a, UIModalPresentationPageSheet, YES); });
  CHECK(!name, "the second one is refused", "it raises %s", name.UTF8String);
  until(^{ return (BOOL)(up == 1); });
  spin(0.1);
  CHECK(up == 1 && r.presentedViewController == a, "it is there", "%d", up);
  SAME(take(), @"A.-will A.-did A.+will A.+did", "it goes and comes, once");
  CHECK(raised(^{ show(r, a, UIModalPresentationPageSheet, YES); }), "one that is there raises", "it does not");
  go(r, NO);
  alone(w, all, 2, "one that is wanted twice");
}
static void edited(UIWindow *w) {
  NSArray<Busy *> *all = stack(w, @[ @"A" ]);
  Busy *a = all[1], *x = [Busy named:@"X"];
  [a edit];
  [a when:@"ended" do:^{ go(a, YES); }];
  [a dismissViewControllerAnimated:YES completion:nil];
  alone(w, all, 1, "one that goes when its field is left");
  SAME(take(), @"A.ended A.-will A.-did", "it goes once");
  // Or it says that something is missing: that goes too.
  all = [stack(w, @[ @"A" ]) arrayByAddingObject:x];
  a = all[1];
  [a edit];
  [a when:@"ended" do:^{ show(a, x, UIModalPresentationPageSheet, YES); }];
  go(a, YES);
  alone(w, all, 1, "one that presents when its field is left");
  CHECK(up == 1, "the presentation ends", "%d", up);
  SAME(take(), @"A.ended X.load X.+will X.+did X.-will X.-did A.-will A.-did", "both go");
}

// All that goes together is on its way, also what is in the middle.
static void middle(UIWindow *w) {
  NSArray<Busy *> *all = stack(w, @[ @"A", @"B", @"C" ]);
  Busy *r = all[0], *a = all[1], *b = all[2], *c = all[3];
  [c when:@"-will" do:^{
    CHECK(a.isBeingDismissed && b.isBeingDismissed && c.isBeingDismissed, "all three are on their way", "%d %d %d",
          a.isBeingDismissed, b.isBeingDismissed, c.isBeingDismissed);
    [a dismissViewControllerAnimated:YES completion:nil];
  }];
  go(r, YES);
  alone(w, all, 1, "the middle one closes itself");
  // Something comes and goes on the top one meanwhile; what ends the dismissal early is that the root presents again.
  void (^early)(int, void (^)(Busy *, Busy *, Busy *)) = ^(int times, void (^with)(Busy *a, Busy *x, Busy *y)) {
    NSArray<Busy *> *two = stack(w, @[ @"A" ]);
    Busy *x = [Busy named:@"X"], *y = [Busy named:@"Y"], *last = [Busy named:@"L"];
    go(two[0], YES);
    with(two[1], x, y);
    present(two[0], last, UIModalPresentationPageSheet, YES);
    go(two[0], NO);
    alone(w, [two arrayByAddingObjectsFromArray:@[ x, y, last ]], times, "one presents while it goes");
  };
  early(3, ^(Busy *a, Busy *x, Busy *y) {
    show(a, x, UIModalPresentationPageSheet, YES);
    go(a, YES);
  });
  CHECK(up == 1, "the presentation ends", "%d", up);
  early(3, ^(Busy *a, Busy *x, Busy *y) {
    [a presentViewController:x animated:YES completion:^{ go(a, YES); }];
  });
  __block Busy *late;
  early(2, ^(Busy *a, Busy *x, Busy *y) {
    late = y;
    [a presentViewController:x animated:YES completion:nil];
    [a dismissViewControllerAnimated:YES completion:^{ show(a, y, UIModalPresentationFullScreen, YES); }];
  });
  CHECK(!up && !late.viewLoaded, "one that came too late", "%d", up);
  take();
  present(w.rootViewController, late, UIModalPresentationPageSheet, NO);
  SAME(take(), @"Y.load Y.+will Y.+did", "it comes another time");
  dismiss(w.rootViewController, NO);
}
// On its way out from one place, and wanted in another.
static void elsewhere(UIWindow *w) {
  NSArray<Busy *> *all = stack(w, @[ @"A", @"B" ]);
  Busy *r = all[0], *b = all[2], *k = [Busy named:@"K"];
  [r addChildViewController:k];
  k.view.frame = CGRectMake(0, 100, 200, 200);
  [r.view addSubview:k.view];
  [k didMoveToParentViewController:r];
  k.definesPresentationContext = YES;
  spin(0.1);
  go(r, YES);
  show(k, b, UIModalPresentationCurrentContext, NO);
  CHECK(down == 1, "it has gone from the first when it comes", "%d", down);
  until(^{ return (BOOL)(up == 1); });
  spin(0.5);
  CHECK(k.presentedViewController == b && b.view.window && b.presentingViewController == k && !all[1].view.window,
        "and is in the second", "%s", b.presentingViewController.title.UTF8String);
  go(k, NO);
  alone(w, all, 2, "and goes from there");
  // Asked for when it has only begun to go, and twice.
  Busy *c = [Busy named:@"C"];
  present(r, c, UIModalPresentationPageSheet, NO);
  up = down = 0;
  [c when:@"-will" do:^{
    show(k, c, UIModalPresentationCurrentContext, NO);
    show(k, c, UIModalPresentationCurrentContext, NO);
  }];
  go(r, YES);
  until(^{ return (BOOL)(up == 1); });
  spin(0.1);
  CHECK(down == 1 && up == 1 && k.presentedViewController == c && c.presentingViewController == k && c.view.window,
        "it is there once", "%d, %d", down, up);
  go(k, NO);
  alone(w, [all arrayByAddingObject:c], 2, "and goes once more");
}

// While a transition is being set up nothing else takes its place.
static void refused(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObjectsFromArray:@[ [Busy named:@"A"], [Busy named:@"X"] ]];
  Busy *r = all[0], *a = all[1], *x = all[2];
  present(r, a, UIModalPresentationFullScreen, NO);
  [r when:@"+will" do:^{ show(r, x, UIModalPresentationPageSheet, YES); }];
  go(r, YES);
  alone(w, all, 1, "the presenter presents when it comes back");
  present(r, a, UIModalPresentationPageSheet, NO);
  down = 0;
  [a when:@"-will" do:^{ show(r, x, UIModalPresentationPageSheet, YES); }];
  go(r, YES);
  alone(w, all, 1, "a sheet presents from below when it goes");
  CHECK(!up && !x.viewLoaded, "the other does not come", "%d", up);
  // Nor does it end what is below the one that is being set up.
  Busy *y = [Busy named:@"Y"];
  present(r, a, UIModalPresentationPageSheet, NO);
  down = 0;
  [x when:@"load" do:^{ show(r, y, UIModalPresentationPageSheet, YES); }];
  go(r, YES);
  show(a, x, UIModalPresentationPageSheet, YES);
  alone(w, [all arrayByAddingObject:y], 1, "one below presents while one comes above");
  CHECK(up == 1 && !y.viewLoaded, "only that one", "%d", up);
}
static void closesItself(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObject:[Busy named:@"A"]];
  Busy *r = all[0], *a = all[1];
  [a when:@"+will" do:^{ go(a, YES); }];
  show(r, a, UIModalPresentationPageSheet, YES);
  alone(w, all, 1, "one that goes when it comes");
  CHECK(up == 1, "and has come", "%d", up);
  SAME(take(), @"A.load A.+will A.+did A.-will A.-did", "one after the other");
}
static void nothingToShow(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObject:[Busy named:@"A"]];
  Busy *r = all[0], *a = all[1];
  [a when:@"load" do:^{ go(a, NO); }];
  show(r, a, UIModalPresentationFullScreen, NO);
  alone(w, all, 1, "one that has nothing to show");
  CHECK(up == 1, "and has come", "%d", up);
  SAME(take(), @"A.load R.-will A.+will A.+did R.-did A.-will R.+will R.+did A.-did", "one after the other");
}
static void inUse(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObjectsFromArray:@[ [Busy named:@"A"], [Busy named:@"X"] ]];
  Busy *r = all[0], *a = all[1], *x = all[2];
  [r edit];
  [r when:@"ended" do:^{ show(r, x, UIModalPresentationOverFullScreen, YES); }];
  show(r, a, UIModalPresentationPageSheet, YES);
  CHECK(r.presentedViewController == a && !x.presentingViewController, "the first has the place", "%s",
        r.presentedViewController.title.UTF8String);
  until(^{ return (BOOL)(up == 1); });
  go(r, NO);
  alone(w, all, 1, "two presented for one field");
  CHECK(up == 1 && !x.viewLoaded, "one has come", "%d", up);
}

// At the end of a transition the place is free before the app hears of it.
static void next(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObjectsFromArray:@[ [Busy named:@"A"], [Busy named:@"X"] ]];
  Busy *r = all[0], *a = all[1], *x = all[2];
  present(r, a, UIModalPresentationFullScreen, NO);
  take();
  [r when:@"+did" do:^{ show(r, x, UIModalPresentationFullScreen, NO); }];
  go(r, NO);
  CHECK(until(^{ return (BOOL)(up == 1); }) && r.presentedViewController == x && x.view.window && !r.view.window,
        "the presenter presents when it is back", "%s", r.presentedViewController.title.UTF8String);
  SAME(take(), @"A.-will R.+will R.+did X.load R.-will X.+will A.-did X.+did R.-did", "the next one");
  go(r, NO);
  alone(w, all, 2, "the next one goes");

  present(r, a, UIModalPresentationPageSheet, NO);
  [a when:@"-did" do:^{ show(r, x, UIModalPresentationPageSheet, NO); }];
  up = down = 0;
  go(r, NO);
  CHECK(until(^{ return (BOOL)(up == 1); }) && r.presentedViewController == x, "a sheet presents when it is gone", "%s",
        r.presentedViewController.title.UTF8String);
  go(r, NO);
  alone(w, all, 2, "that goes too");

  // Not from the one that has gone, though its view is still there.
  present(r, a, UIModalPresentationFullScreen, NO);
  [r when:@"+did" do:^{ show(a, x, UIModalPresentationPageSheet, NO); }];
  up = down = 0;
  go(r, NO);
  alone(w, all, 1, "the last one presents nothing more");
  CHECK(!up, "it is refused", "%d", up);
}
static void again(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObject:[Busy named:@"A"]];
  Busy *r = all[0], *a = all[1];
  present(r, a, UIModalPresentationFullScreen, NO);
  take();
  [r when:@"+did" do:^{ show(r, a, UIModalPresentationPageSheet, NO); }];
  go(r, NO);
  until(^{ return (BOOL)(up == 1); });
  CHECK(r.presentedViewController == a && a.sheetPresentationController.containerView, "the same one again", "%s",
        r.presentedViewController.title.UTF8String);
  SAME(take(), @"A.-will R.+will R.+did A.-did A.+will A.+did", "after it has gone");
  go(r, NO);
  alone(w, all, 2, "the same one goes again");

  // The presenter shows it whenever nothing is there: when it is back, and once more when the dismissal has ended.
  __block BOOL there = NO;
  void (^need)(void) = ^{
    if (!r.presentedViewController) show(r, a, UIModalPresentationFullScreen, NO);
  };
  up = down = 0;
  show(r, a, UIModalPresentationFullScreen, NO);
  until(^{ return (BOOL)(up == 1); });
  take();
  [r when:@"+did" do:^{
    need();
    there = r.presentedViewController == a;
  }];
  [r dismissViewControllerAnimated:NO completion:^{ down++, need(); }];
  until(^{ return (BOOL)(up == 2); });
  spin(0.1);
  CHECK(there && up == 2 && r.presentedViewController == a && a.view.window && !r.view.window,
        "one that is always there takes the place at once, and once", "%d, %d", there, up);
  SAME(take(), @"A.-will R.+will R.+did A.-did R.-will A.+will A.+did R.-did", "it goes and comes");
  go(r, NO);
  alone(w, all, 2, "one that was always there");

  // From its own callbacks: as the top one, and from the middle, where it hears of its end only when that has come.
  present(r, a, UIModalPresentationPageSheet, NO);
  take();
  up = down = 0;
  [a when:@"-did" do:need];
  go(r, NO);
  until(^{ return (BOOL)(up == 1); });
  spin(0.1);
  SAME(take(), @"A.-will A.-did R.-will A.+will A.+did R.-did", "it comes back when it has gone");
  go(r, NO);
  alone(w, all, 2, "one that came back");
  Busy *b = [Busy named:@"B"], *k = [Busy named:@"K"];
  [a addChildViewController:k];
  [a.view addSubview:k.view];
  [k didMoveToParentViewController:a];
  present(r, a, UIModalPresentationPageSheet, NO);
  present(a, b, UIModalPresentationPageSheet, NO);
  take();
  up = down = 0;
  [a when:@"-will" do:need];
  go(r, NO);
  until(^{ return (BOOL)(up == 1); });
  spin(0.1);
  CHECK(r.presentedViewController == a && a.view.window && !b.view.window && !a.presentedViewController,
        "one from the middle comes back alone", "%s", r.presentedViewController.title.UTF8String);
  SAME(take(), @"B.-will B.-did A.-will K.-will K.-did A.-did R.-will A.+will K.+will K.+did A.+did R.-did",
       "with its child");
  go(r, NO);
  alone(w, [all arrayByAddingObject:b], 2, "one from the middle");
}
static void calledOffThere(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObjectsFromArray:@[ [Busy named:@"A"], [Busy named:@"X"] ]];
  Busy *r = all[0], *a = all[1], *x = all[2];
  Mover *mover = [Mover new];
  mover.callsOff = YES;
  a.transitioningDelegate = mover;
  [r when:@"+did" do:^{ show(r, x, UIModalPresentationFullScreen, NO); }];
  show(r, a, UIModalPresentationFullScreen, YES);
  CHECK(until(^{ return (BOOL)(up == 1); }) && r.presentedViewController == x && !r.view.window,
        "another one when a presentation is called off", "%s", r.presentedViewController.title.UTF8String);
  go(r, NO);
  alone(w, all, 1, "it goes");
  // Or the same one again, which does not call it off then.
  up = down = 0;
  take();
  [a when:@"-did" do:^{
    a.transitioningDelegate = nil;
    show(r, a, UIModalPresentationFullScreen, NO);
  }];
  show(r, a, UIModalPresentationFullScreen, YES);
  CHECK(until(^{ return (BOOL)(up == 1); }) && r.presentedViewController == a && a.view.window && !r.view.window,
        "the same one when it is called off", "%s", r.presentedViewController.title.UTF8String);
  SAME(take(), @"R.-will A.+will A.-will A.-did A.+will A.+did R.-did", "the presenter does not come back between");
  go(r, NO);
  alone(w, all, 1, "the same one goes");
}
static void whenThere(UIWindow *w) {
  NSArray<Busy *> *all = [stack(w, @[]) arrayByAddingObject:[Busy named:@"A"]];
  Busy *r = all[0], *a = all[1];
  __block id coordinator = r;
  [a when:@"+did" do:^{
    coordinator = a.transitionCoordinator;
    go(a, YES);
  }];
  show(r, a, UIModalPresentationFullScreen, NO);
  alone(w, all, 1, "one that goes when it is there");
  CHECK(!coordinator, "no transition is running when it has appeared", "there is one");
  SAME(take(), @"A.load R.-will A.+will A.+did R.-did A.-will R.+will R.+did A.-did", "one after the other");
}

// A push from the callback of another one, which is asked for at once: the last one is on top.
static void pushed(UIWindow *w) {
  Busy *a = [Busy named:@"A"], *b = [Busy named:@"B"], *c = [Busy named:@"C"];
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
  take();
  w.rootViewController = n;
  until(^{ return [heard containsObject:@"A.+did"]; });
  [b when:@"+will" do:^{
    [n pushViewController:c animated:YES];
    [n.view layoutIfNeeded];
  }];
  [n pushViewController:b animated:YES];
  spin(1);
  UIView *hit = [w hitTest:CGPointMake(CGRectGetMidX(w.bounds), CGRectGetMidY(w.bounds)) withEvent:nil];
  CHECK(n.topViewController == c && [hit isDescendantOfView:c.view], "the last one pushed is seen", "%s",
        hit.description.UTF8String);
  take();
}

// Children that leave when they hear that the screen turns.
static void leaves(UIWindow *w) {
  Busy *r = stack(w, @[])[0], *k = [Busy named:@"K"], *l = [Busy named:@"L"], *m = [Busy named:@"M"];
  for (Busy *p in @[ k, l, m ]) {
    [r addChildViewController:p];
    p.view.frame = CGRectMake(0, 0, 100, 100);
    [r.view addSubview:p.view];
    [p didMoveToParentViewController:r];
  }
  void (^leave)(Busy *) = ^(Busy *p) {
    [p willMoveToParentViewController:nil];
    [p.view removeFromSuperview];
    [p removeFromParentViewController];
  };
  [k when:@"traits" do:^{ leave(k); }];
  [l when:@"size" do:^{ leave(l); }];
  spin(0.1);
  take();
  turn(w, UIInterfaceOrientationMaskLandscapeRight, YES);
  SAME(take(), @"K.traits K.willLeave K.-will K.-did K.didLeave L.traits M.traits R.traits "
               @"L.size L.willLeave L.-will L.-did L.didLeave M.size R.size", "their neighbours hear of it too");
  CHECK([r.childViewControllers isEqual:@[ m ]], "one is left", "%s", r.childViewControllers.description.UTF8String);
  turn(w, UIInterfaceOrientationMaskPortrait, NO);
  take();
}
static void meanwhile(UIWindow *w) {
  inTurn(w);
  briefly(w);
  twice(w);
  edited(w);
  middle(w);
  elsewhere(w);
  refused(w);
  closesItself(w);
  nothingToShow(w);
  inUse(w);
  next(w);
  again(w);
  calledOffThere(w);
  whenThere(w);
  pushed(w);
  leaves(w);
  root(w, @"R");
}

// ---- Moves of containers, and what is presented meanwhile or in the context of a child ----

static BOOL seen(UIViewController *vc) {
  UIWindow *w = UIApplication.sharedApplication.windows.firstObject;
  UIView *hit = [w hitTest:CGPointMake(CGRectGetMidX(w.bounds), CGRectGetMidY(w.bounds)) withEvent:nil];
  return vc.viewIfLoaded && [hit isDescendantOfView:vc.view];
}
// The log goes on from these being on the screen.
static void startWith(NSArray<Page *> *shown) {
  take();
  for (Page *p in shown)
    [heard addObjectsFromArray:@[ [p.name stringByAppendingString:@".+will"], [p.name stringByAppendingString:@".+did"] ]];
}
// These of them are there in the end, and have heard of it.
#define THERE(pages, here, name, ...) \
  do { \
    NSArray<Page *> *all_ = (pages), *here_ = (here); \
    NSString *(^bad_)(void) = ^NSString *{ \
      for (Page *p in all_) { \
        NSString *bad = wrong(@[ p ], [here_ containsObject:p] ? p : nil); \
        if (bad) return bad; \
      } \
      return nil; \
    }; \
    until(^{ return (BOOL)!bad_(); }); \
    CHECK(!bad_(), name, "%s: %s", [NSString stringWithFormat:__VA_ARGS__].UTF8String, \
          [NSString stringWithFormat:@"%@ (%@)", bad_(), [heard componentsJoinedByString:@" "]].UTF8String); \
  } while (0)
// A container of the app's own, which keeps its pages and lets UIKit move them.
@interface Own : UIViewController
@property(nonatomic, strong) UIViewController *shown;
@end
@implementation Own
- (void)show:(UIViewController *)vc animated:(BOOL)animated {
  UIViewController *old = _shown;
  _shown = vc;
  if (vc.parentViewController != self) {
    [self addChildViewController:vc];
    [vc didMoveToParentViewController:self];
  }
  vc.view.frame = self.view.bounds;
  if (!old) [self.view addSubview:vc.view];
  else [self transitionFromViewController:old toViewController:vc duration:animated ? 0.1 : 0 options:0
                               animations:nil completion:nil];
}
@end

// A pages, on it, and what puts B in its place and A back: a stack, tabs, pages set or under a finger, an app's own.
typedef struct { UIViewController *container; void (^there)(BOOL animated), (^back)(BOOL animated); } Moves;
static UIPageViewController *book(Album *album, UIViewController *first) {
  UIPageViewController *p =
      [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                      navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                    options:nil];
  p.dataSource = album;
  [p setViewControllers:@[ first ] direction:UIPageViewControllerNavigationDirectionForward animated:NO completion:nil];
  return p;
}
static void drag(UIScrollView *s, double pages) {
  object_setClass(s, [Held class]);
  double wide = s.bounds.size.width;
  holding = YES;
  for (int i = 1; i <= 8; i++) [s setContentOffset:CGPointMake(s.contentOffset.x + pages * wide / 8, 0)];
}
static void letGo(UIScrollView *s) {
  holding = NO;
  [s.delegate scrollViewDidEndDragging:s willDecelerate:NO];
}
static Moves moves(NSString *kind, UIViewController *a, UIViewController *b, TabMover *mover) {
  if ([kind isEqual:@"stack"]) {
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
    n.delegate = mover;
    return (Moves){n, ^(BOOL animated) { [n pushViewController:b animated:animated]; },
                   ^(BOOL animated) { [n popViewControllerAnimated:animated]; }};
  }
  if ([kind isEqual:@"tabs"]) {
    UITabBarController *t = [UITabBarController new];
    t.viewControllers = @[ a, b ];
    t.delegate = mover;
    void (^to)(UIViewController *, BOOL) = ^(UIViewController *vc, BOOL animated) {
      if (animated && mover) [t tabBar:t.tabBar didSelectItem:vc.tabBarItem];
      else t.selectedViewController = vc;
    };
    return (Moves){t, ^(BOOL animated) { to(b, animated); }, ^(BOOL animated) { to(a, animated); }};
  }
  if ([kind isEqual:@"own"]) {
    Own *o = [Own new];
    [o show:a animated:NO];
    return (Moves){o, ^(BOOL animated) { [o show:b animated:animated]; },
                   ^(BOOL animated) { [o show:a animated:animated]; }};
  }
  Album *album = [Album new];
  album.pages = @[ a, b ];
  UIPageViewController *p = book(album, a);
  objc_setAssociatedObject(p, "album", album, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  void (^to)(UIViewController *, BOOL) = ^(UIViewController *vc, BOOL animated) {
    [p setViewControllers:@[ vc ] direction:vc == a animated:animated completion:nil];
  };
  return (Moves){p, ^(BOOL animated) { to(b, animated); }, ^(BOOL animated) { to(a, animated); }};
}

// A screen that covers the container, or takes it away, comes while a page is on its way: the page has gone with it when
// the move ends, and comes back with it.
static void covered(UIWindow *w) {
  for (NSString *kind in @[ @"stack", @"tabs", @"pages", @"own" ])
    for (int how = 0; how < 8; how++) {
      BOOL back = how & 1, animated = how & 2, halfway = how & 4;
      if (halfway && !animated) continue;
      Eager *a = eager(@"A"), *b = eager(@"B"), *m = eager(@"M");
      Moves go = moves(kind, a, b, [kind isEqual:@"tabs"] ? [TabMover new] : nil);
      UIViewController *c = go.container;
      w.rootViewController = c;
      until(^{ return [heard containsObject:@"A.+did"]; });
      if (back) {
        go.there(NO);
        until(^{ return [heard containsObject:@"B.+did"]; });
      }
      spin(0.05);
      Eager *comes = back ? a : b, *goes = back ? b : a;
      startWith(@[ goes ]);
      m.modalPresentationStyle = UIModalPresentationFullScreen;
      void (^cover)(void) = ^{ [c presentViewController:m animated:NO completion:nil]; };
      if (!halfway) comes.at[@"+will"] = cover;
      (back ? go.back : go.there)(animated);
      if (halfway) {
        spin(0.05);
        cover();
      }
      THERE((@[ a, b, m ]), @[ m ], "a page arrives when its container is covered", @"%@ %d", kind, how);
      dismiss(c, NO);
      THERE((@[ a, b, m ]), @[ comes ], "and is there when that goes", @"%@ %d", kind, how);
      take();
    }

  // The stack is presented itself, and one of its pages dismisses it.
  for (int how = 0; how < 4; how++) {
    BOOL pops = how & 1, sheet = how & 2;
    Page *r = root(w, @"R");
    Eager *a = eager(@"A"), *b = eager(@"B");
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
    if (pops) [n pushViewController:b animated:NO];
    present(r, n, sheet ? UIModalPresentationPageSheet : UIModalPresentationFullScreen, NO);
    spin(0.05);
    startWith(@[ pops ? b : a ]);
    (pops ? a : b).at[@"+will"] = ^{ [r dismissViewControllerAnimated:NO completion:nil]; };
    if (pops) [n popViewControllerAnimated:YES];
    else [n pushViewController:b animated:YES];
    until(^{ return (BOOL)!r.presentedViewController; });
    THERE((@[ a, b ]), @[], "a page dismisses the stack it comes to", @"%d", how);
    take();
  }

  // The window hides, and takes nothing out of itself.
  Page *a = [Page named:@"A"], *b = [Page named:@"B"];
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
  w.rootViewController = n;
  until(^{ return [heard containsObject:@"A.+did"]; });
  take();
  [n pushViewController:b animated:YES];
  spin(0.05);
  w.hidden = YES;
  until(^{ return (BOOL)!n.transitionCoordinator; });
  SAME(take(), @"B.willMove B.load A.-will B.+will A.-did B.-will B.-did B.didMove", "a page arrives in a hidden window");
  w.hidden = NO;
  until(^{ return [heard containsObject:@"B.+did"]; });
  SAME(take(), @"B.+will B.+did", "and is there when that is shown");

  // Under a finger: it lets go on the other page, or on the same one.
  for (int stays = 0; stays < 2; stays++) {
    Page *a = [Page named:@"A"], *b = [Page named:@"B"], *m = [Page named:@"M"];
    Moves go = moves(@"pages", a, b, nil);
    w.rootViewController = go.container;
    until(^{ return [heard containsObject:@"A.+did"]; });
    spin(0.05);
    startWith(@[ a ]);
    UIScrollView *s = (UIScrollView *)a.view.superview;
    drag(s, stays ? 0.3 : 0.8);
    m.modalPresentationStyle = UIModalPresentationFullScreen;
    [go.container presentViewController:m animated:NO completion:nil];
    until(^{ return [heard containsObject:@"M.+did"]; });
    letGo(s);
    SHOWS(m, (@[ a, b, m ]), "a page is let go of when all is covered", @"%d", stays);
    dismiss(go.container, NO);
    THERE((@[ a, b, m ]), @[ stays ? a : b ], "and the one that was reached is there", @"%d", stays);
    take();
  }
}

// A presented screen goes into a container while it is dismissed: that has it then.
static void taken(UIWindow *w) {
  for (NSString *kind in @[ @"stack", @"tabs", @"own" ])
    for (int how = 0; how < 4; how++) {
      BOOL animated = how & 1, atOnce = how & 2;  // before the dismissal is on its way
      Page *a = [Page named:@"A"];
      Eager *m = eager(@"M");
      Moves go = moves(kind, a, m, nil);
      if ([kind isEqual:@"tabs"]) ((UITabBarController *)go.container).viewControllers = @[ a ];
      w.rootViewController = go.container;
      until(^{ return [heard containsObject:@"A.+did"]; });
      present(go.container, m, UIModalPresentationPageSheet, NO);
      startWith(@[ a, m ]);
      void (^take_it)(void) = ^{
        if ([kind isEqual:@"tabs"]) ((UITabBarController *)go.container).viewControllers = @[ a, m ];
        go.there(NO);
      };
      if (atOnce) m.at[@"-will"] = take_it;
      __block int ended = 0;
      [go.container dismissViewControllerAnimated:animated completion:^{ ended++; }];
      if (!atOnce) take_it();
      until(^{ return (BOOL)(ended && !a.view.window); });
      spin(0.4);
      SHOWS(m, (@[ a, m ]), "a container takes what is dismissed", @"%@ %d", kind, how);
      CHECK(seen(m) && ended == 1 && m.parentViewController == go.container && !m.presentingViewController &&
                !m.isBeingDismissed && !go.container.presentedViewController && w.subviews.count == 1,
            "and shows it", "%s %d: %d %d, %lu views in the window", kind.UTF8String, how, seen(m), ended,
            (unsigned long)w.subviews.count);
      FRAME(m.view, 0, 0, w.bounds.size.width, w.bounds.size.height, "in its place");
      take();
    }
}

// Moves the views of the two controllers, as animators from before iOS 8 do.
@interface OldMover : TabMover
@end
@implementation OldMover
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
  UIViewController *to = [context viewControllerForKey:UITransitionContextToViewControllerKey];
  [context.containerView addSubview:to.view];
  to.view.alpha = 0;
  [UIView animateWithDuration:0.1 animations:^{ to.view.alpha = 1; } completion:^(BOOL finished) {
    [context completeTransition:!context.transitionWasCancelled];
  }];
}
@end

// What a child presents in its own context goes and comes with it.
static void inContext(UIWindow *w) {
  for (NSString *kind in @[ @"stack", @"tabs", @"own" ])
    for (int how = 0; how < 16; how++) {
      BOOL covers = how & 1, animated = how & 2;
      TabMover *mover = how & 4 ? [TabMover new] : how & 8 ? [OldMover new] : nil;
      if ((how & 12) == 12 || (mover && (!animated || [kind isEqual:@"own"]))) continue;
      NSString *which = [NSString stringWithFormat:@"%@ %d", kind, how];
      Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
      a.definesPresentationContext = YES;
      Moves go = moves(kind, a, b, mover);
      w.rootViewController = go.container;
      until(^{ return [heard containsObject:@"A.+did"]; });
      CGRect frame = a.view.frame;
      present(a, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
      NSArray *all = @[ a, b, y ], *here = covers ? @[ y ] : @[ a, y ];
      startWith(here);
      for (int times = 0; times < (animated ? 1 : 2); times++) {
        go.there(animated);
        if (animated && !mover && [kind isEqual:@"stack"]) {
          spin(0.05);
          double x = [y.view convertPoint:CGPointZero toView:nil].x;
          CHECK(x < 0 && (covers || x == [a.view convertPoint:CGPointZero toView:nil].x), "it is moved with the child",
                "%s: %g", which.UTF8String, x);
        }
        THERE(all, @[ b ], "a child goes with what it presents", @"%@", which);
        CHECK(seen(b) && a.presentedViewController == y, "but does not end it", "%s", which.UTF8String);
        go.back(animated);
        THERE(all, here, "and comes with it", @"%@", which);
        CHECK(seen(y), "which lies on it", "%s", which.UTF8String);
        FRAME(y.view, 0, 0, frame.size.width, frame.size.height, "in its place");
      }
      startWith(here);
      dismiss(a, animated);
      SHOWS(a, all, "and then goes alone", @"%@", which);
      [heard removeObjectsInRange:NSMakeRange(0, here.count * 2)];
      SAME(take(), covers ? @"Y.-will A.+will A.+did Y.-did" : @"Y.-will Y.-did", "one after the other");
      CHECK(seen(a) && a.view.superview.subviews.count == 1, "nothing is left of it", "%s", which.UTF8String);
      FRAME(a.view, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, "the child is in its place");
      // Presented and dismissed while the child is away.
      present(a, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
      startWith(here);
      go.there(NO);
      THERE(all, @[ b ], "it goes once more", @"%@", which);
      dismiss(a, animated);
      SHOWS(b, all, "it ends out of sight", @"%@", which);
      go.back(NO);
      THERE(all, @[ a ], "the child comes back without it", @"%@", which);
      CHECK(seen(a), "and is seen", "%s", which.UTF8String);
      take();
    }
}

static void put(UIViewController *into, UIViewController *vc) {
  [into addChildViewController:vc];
  [into.view addSubview:vc.view];
  vc.view.frame = into.view.bounds;
  [vc didMoveToParentViewController:into];
}

static void poppedOff(UIWindow *w) {
  // A pop that is called off: of the child that presents, and to it.
  for (int how = 0; how < 8; how++) {
    BOOL covers = how & 1, below = how & 2, old = how & 4;
    Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
    Page *p = below ? a : b;
    p.definesPresentationContext = YES;
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
    if (!below) [n pushViewController:b animated:NO];
    w.rootViewController = n;
    until(^{ return [heard containsObject:below ? @"A.+did" : @"B.+did"]; });
    present(p, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    if (below) {
      [n pushViewController:b animated:NO];
      until(^{ return [heard containsObject:@"B.+did"]; });
    }
    spin(0.05);
    NSArray *here = below ? @[ b ] : covers ? @[ y ] : @[ b, y ], *all = @[ a, b, y ];
    startWith(here);
    Mover *mover = old ? [OldMover new] : [Mover new];
    mover.callsOff = YES;
    n.delegate = mover;
    [n popViewControllerAnimated:YES];
    until(^{ return (BOOL)!n.transitionCoordinator; });
    THERE(all, here, "a pop is called off", @"%d", how);
    CHECK(seen(below ? b : y) && n.topViewController == b, "and all is as it was", "%d", how);
    n.delegate = nil;
    [n popViewControllerAnimated:YES];
    THERE(all, (!below ? @[ a ] : covers ? @[ y ] : @[ a, y ]), "the next one is not", @"%d", how);
    CHECK(seen(below ? y : a), "and is seen", "%d", how);
    take();
  }

  // Popped for good: what it presents, and what that presents, go too, and nothing holds them.
  for (int how = 0; how < 12; how++) {
    BOOL covers = how & 1, animated = how & 2;
    int more = how / 4;  // 1: a sheet lies above, 2: a child of the popped one presents
    __weak Page *gone;
    __weak Page *went;
    __weak Page *above;
    __block int told = 0;
    Page *a = [Page named:@"A"];
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
    w.rootViewController = n;
    until(^{ return [heard containsObject:@"A.+did"]; });
    @autoreleasepool {
      Eager *e = eager(@"Y");
      __weak Eager *weak = e;
      e.at[@"-will"] = e.at[@"-did"] = ^{ told += weak.beingDismissed; };
      Page *b = gone = [Page named:@"B"], *y = went = e, *z = above = [Page named:@"Z"], *p = b;
      [n pushViewController:b animated:NO];
      until(^{ return [heard containsObject:@"B.+did"]; });
      if (more == 2) {
        p = [Page named:@"K"];
        [b addChildViewController:p];
        p.view.frame = b.view.bounds;
        [b.view addSubview:p.view];
        [p didMoveToParentViewController:b];
        spin(0.05);
      }
      p.definesPresentationContext = YES;
      present(p, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
      if (more == 1) present(y, z, UIModalPresentationPageSheet, NO);
      startWith(covers && more != 2 ? @[ y ] : @[ b, y ]);
      if (more == 1) [heard addObjectsFromArray:@[ @"Z.+will", @"Z.+did" ]];
      [n popViewControllerAnimated:animated];
      THERE((@[ a, b, y, z ]), @[ a ], "one is popped with what it presents", @"%d", how);
      CHECK(seen(a) && w.subviews.count == 1, "and does not leave it behind", "%d", how);
      CHECK(more == 2 || !b.presentedViewController, "it no longer presents", "%d", how);
      p = b = y = z = e = nil;
    }
    CHECK(more || told == 2, "which hears that it is dismissed", "%d: %d", how, told);
    until(^{ return (BOOL)(!gone && !went && !above); });
    CHECK(!gone && !went && !above, "and all are freed", "%d: %d %d %d", how, gone != nil, went != nil, above != nil);
    take();
  }

  // A child of the app's own that leaves its parent; and a tab that leaves the list.
  for (int covers = 0; covers < 2; covers++) {
    Page *r = root(w, @"R"), *c = [Page named:@"C"], *y = [Page named:@"Y"];
    [r addChildViewController:c];
    c.view.frame = r.view.bounds;
    [r.view addSubview:c.view];
    [c didMoveToParentViewController:r];
    c.definesPresentationContext = YES;
    spin(0.05);
    present(c, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    startWith(covers ? @[ r, y ] : @[ r, c, y ]);
    [c willMoveToParentViewController:nil];
    [c.view removeFromSuperview];
    [c removeFromParentViewController];
    spin(0.1);
    SHOWS(r, (@[ r, c, y ]), "a child leaves with what it presents", @"%d", covers);
    CHECK(seen(r) && !r.view.subviews.count && c.presentedViewController == y, "which may be for another place", "%d",
          covers);
    Page *a = [Page named:@"A"];
    UITabBarController *t = [UITabBarController new];
    t.viewControllers = @[ c, a ];
    take();
    w.rootViewController = t;
    until(^{ return [heard containsObject:@"Y.+did"]; });
    CHECK(seen(y), "as a tab it still presents it", "%d", covers);
    startWith(covers ? @[ y ] : @[ c, y ]);
    t.viewControllers = @[ a ];
    until(^{ return [heard containsObject:@"A.+did"]; });
    spin(0.1);
    SHOWS(a, (@[ a, c, y ]), "and so does a tab", @"%d", covers);
    CHECK(seen(a) && !c.presentedViewController, "and ends it", "%d", covers);
    take();
  }

  // Pages, set or under a finger, that is let go of there or back.
  for (int how = 0; how < 8; how++) {
    BOOL covers = how & 1;
    int way = how / 2;  // set, set with animation, turned, not turned
    Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
    a.definesPresentationContext = YES;
    Moves go = moves(@"pages", a, b, nil);
    w.rootViewController = go.container;
    until(^{ return [heard containsObject:@"A.+did"]; });
    spin(0.05);
    UIScrollView *s = (UIScrollView *)a.view.superview;
    present(a, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    [go.container.view setNeedsLayout];
    [w layoutIfNeeded];
    CHECK(seen(y) && (covers ? !a.view.window : a.view.window != nil), "a page presents, and is laid out", "%d", how);
    NSArray *here = covers ? @[ y ] : @[ a, y ];
    startWith(here);
    if (way < 2) go.there(way);
    else drag(s, way == 2 ? 0.8 : 0.3), letGo(s);
    until(^{ return (BOOL)(go.container.childViewControllers.count == 1); });
    if (way == 3) {
      THERE((@[ a, b, y ]), here, "a page is not turned", @"%d", how);
      CHECK(seen(y), "and shows what it presents", "%d", how);
    } else {
      THERE((@[ a, b, y ]), @[ b ], "a page is turned with what it presents", @"%d", how);
      CHECK(seen(b), "and the next is seen", "%d", how);
    }
    take();
  }
}

// The app takes a child out of one container and gives it to another, or back: what it presents comes with it.
static void given(UIWindow *w) {
  for (NSString *kind in @[ @"none", @"stack", @"tabs", @"pages", @"own" ])
    for (int how = 0; how < 16; how++) {
      BOOL covers = how & 1, back = how & 2;
      int way = how / 4;  // leaves and is given away at once, or later; its view goes last; it does not leave first
      BOOL own = [kind isEqual:@"none"];
      if ((!own && way > 1) || (back && (!own || way == 3))) continue;
      NSString *which = [NSString stringWithFormat:@"%@ %d", kind, how];
      Page *r = root(w, @"R"), *c = [Page named:@"C"], *y = [Page named:@"Y"], *b = [Page named:@"B"],
           *p = [Page named:@"P"], *q = back ? p : [Page named:@"Q"];
      put(r, p);
      p.view.frame = CGRectMake(0, 0, w.bounds.size.width, 300);
      put(p, c);
      if (!back) put(r, q);
      if (!back) q.view.frame = CGRectMake(0, 300, w.bounds.size.width, 400);
      c.definesPresentationContext = YES;
      spin(0.05);
      present(c, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
      NSArray *here = covers ? @[ y ] : @[ c, y ], *all = @[ c, y ];
      startWith(here);
      if (way != 3) {
        [c willMoveToParentViewController:nil];
        if (way != 2) [c.view removeFromSuperview];
        [c removeFromParentViewController];
        if (way == 2) [c.view removeFromSuperview];
        if (way == 1) {
          THERE(all, @[], "a child is taken with what it presents", @"%@", which);
          CHECK(!p.view.subviews.count && c.presentedViewController == y && !y.beingDismissed, "and keeps it", "%s",
                which.UTF8String);
        }
      }
      UIView *room = q.view;
      if (own) {
        put(q, c);
      } else {
        Moves go = moves(kind, c, b, nil);
        put(q, go.container);
        room = go.container.view;
      }
      spin(0.05);
      THERE(all, here, "a child is given to another container", @"%@", which);
      CHECK(c.presentedViewController == y && [y.view isDescendantOfView:room] && (back || !p.view.subviews.count),
            "with what it presents", "%s", which.UTF8String);
      if (own) {
        CHECK(room.subviews.count == here.count && [y.view isDescendantOfView:room.subviews.lastObject],
              "which lies on it", "%s: %lu", which.UTF8String, (unsigned long)room.subviews.count);
        FRAME(y.view.superview, 0, 0, room.bounds.size.width, room.bounds.size.height, "in its new place");
      }
      startWith(here);
      dismiss(c, NO);
      THERE(all, @[ c ], "and then without it", @"%@", which);
      if (own) FRAME(c.view, 0, 0, room.bounds.size.width, room.bounds.size.height, "it stays there");
      take();
    }

  // Pages come and go: one that is turned back to presents what it did.
  for (int how = 0; how < 6; how++) {
    BOOL covers = how & 1;
    int way = how / 2;  // set, set with animation, turned
    Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
    a.definesPresentationContext = YES;
    Moves go = moves(@"pages", a, b, nil);
    w.rootViewController = go.container;
    until(^{ return [heard containsObject:@"A.+did"]; });
    spin(0.05);
    present(a, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    UIScrollView *s = (UIScrollView *)y.view.superview.superview;
    NSArray *here = covers ? @[ y ] : @[ a, y ], *all = @[ a, b, y ];
    startWith(here);
    for (int back = 0; back < 2; back++) {
      if (way < 2) (back ? go.back : go.there)(way);
      else drag(s, back ? -0.8 : 0.8), letGo(s);
      until(^{ return (BOOL)(go.container.childViewControllers.count == 1); });
      THERE(all, (back ? here : @[ b ]), "a page is turned, and back", @"%d %d", how, back);
    }
    CHECK(seen(y) && a.presentedViewController == y, "and presents what it did", "%d", how);
    dismiss(a, NO);
    THERE(all, @[ a ], "until that is dismissed", @"%d", how);
    take();
  }

  // One stack gives a page to another while it is popped, and is late to notice.
  for (int how = 0; how < 12; how++) {
    BOOL covers = how & 1, presents = !(how & 2);
    int way = how / 4;  // before the pop begins, while it runs, in the same turn with the other one laid out first
    if (!presents && covers) continue;
    Page *r = root(w, @"R"), *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
    UINavigationController *one = [[UINavigationController alloc] initWithRootViewController:a],
                           *two = [[UINavigationController alloc] init];
    double half = w.bounds.size.height / 2;
    for (UINavigationController *n in @[ one, two ]) {
      [r addChildViewController:n];
      n.view.frame = CGRectMake(0, n == one ? 0 : half, w.bounds.size.width, half);
      [r.view addSubview:n.view];
      [n didMoveToParentViewController:r];
    }
    [one pushViewController:b animated:NO];
    until(^{ return [heard containsObject:@"B.+did"]; });
    b.definesPresentationContext = YES;
    if (presents) present(b, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    NSArray *here = !presents ? @[ b ] : covers ? @[ y ] : @[ b, y ];
    startWith(here);
    [one popViewControllerAnimated:way == 1];
    if (way == 1) spin(0.05);
    [two setViewControllers:@[ b ] animated:NO];
    if (way == 2) [two.view layoutIfNeeded];
    until(^{ return (BOOL)!one.transitionCoordinator; });
    THERE((@[ a, b, y ]), [here arrayByAddingObject:a], "one stack gives a page to another", @"%d", how);
    UIViewController *top = here.lastObject;
    CHECK([top.view isDescendantOfView:two.view] && b.presentedViewController == (presents ? y : nil),
          "and it is there", "%d", how);
    take();
  }
}

// A view belongs to the container that its controller is a child of now, wherever an animator or the app has put it.
@interface Outside : TabMover
@end
@implementation Outside
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
  UIView *from = [context viewForKey:UITransitionContextFromViewKey];
  [context.containerView addSubview:[context viewForKey:UITransitionContextToViewKey]];
  [context.containerView.window addSubview:from];
  [UIView animateWithDuration:0.1 animations:^{ from.alpha = 0.5; } completion:^(BOOL finished) {
    [context completeTransition:YES];
  }];
}
@end
@interface Counted : UIView
@property(nonatomic) int moves;
@end
@implementation Counted
- (void)didMoveToWindow {
  [super didMoveToWindow];
  _moves++;
}
@end
static void whose(UIWindow *w) {
  // An animator takes the view that leaves out of the container, alone or with what is presented there.
  for (NSString *kind in @[ @"stack", @"tabs" ])
    for (int how = 0; how < 6; how++) {
      BOOL back = how & 1;
      int more = how / 2;  // 1: over its context something is presented, 2: in place of it
      Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
      TabMover *mover = [Outside new];
      Moves go = moves(kind, a, b, mover);
      w.rootViewController = go.container;
      if (back) go.there(NO);
      Page *from = back ? b : a, *to = back ? a : b;
      until(^{ return (BOOL)(from.viewIfLoaded.window != nil); });
      spin(0.05);
      from.definesPresentationContext = YES;
      if (more) present(from, y, more == 2 ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
      startWith(!more ? @[ from ] : more == 2 ? @[ y ] : @[ from, y ]);
      (back ? go.back : go.there)(YES);
      THERE((@[ a, b, y ]), @[ to ], "a view leaves from where its animator put it", @"%@ %d", kind, how);
      CHECK(seen(to) && w.subviews.count == 1, "and is not left there", "%s %d: %lu views in the window", kind.UTF8String,
            how, (unsigned long)w.subviews.count);
      mover = nil;  // a delegate is not held by its container
      take();
    }

  // The app gives a child away, and its old container is told, laid out, or goes on with something else.
  for (NSString *kind in @[ @"stack", @"tabs", @"pages" ])
    for (int how = 0; how < 3; how++) {
      Page *r = root(w, @"R"), *a = [Page named:@"A"], *b = [Page named:@"B"], *q = [Page named:@"Q"];
      Moves go = moves(kind, a, b, nil);
      put(r, go.container);
      put(r, q);
      go.container.view.frame = CGRectMake(0, 0, w.bounds.size.width, 300);
      q.view.frame = CGRectMake(0, 300, w.bounds.size.width, 200);
      go.there(NO);
      until(^{ return (BOOL)(b.viewIfLoaded.window != nil && !a.view.window); });
      spin(0.05);
      startWith(@[ b ]);
      put(q, b);
      if (how == 1) go.container.view.frame = CGRectMake(0, 0, w.bounds.size.width, 280);
      if (how == 2) go.back(NO);
      if (how == 0 && [kind isEqual:@"stack"]) ((UINavigationController *)go.container).viewControllers = @[ b ];
      if (how == 0 && [kind isEqual:@"tabs"]) ((UITabBarController *)go.container).viewControllers = @[ a ];
      [w layoutIfNeeded];
      spin(0.1);
      SHOWS(b, @[ b ], "a child that was given away stays there", @"%@ %d", kind, how);
      CHECK(b.view.superview == q.view && b.parentViewController == q, "with its view", "%s %d: %s", kind.UTF8String, how,
            b.view.superview.description.UTF8String);
      FRAME(b.view, 0, 0, w.bounds.size.width, 200, "in the frame it has there");
      take();
    }
  // One that is being popped becomes the root.
  {
    Page *a = [Page named:@"A"], *b = [Page named:@"B"];
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
    [n pushViewController:b animated:NO];
    w.rootViewController = n;
    until(^{ return [heard containsObject:@"B.+did"]; });
    startWith(@[ b ]);
    [n popViewControllerAnimated:YES];
    spin(0.03);
    w.rootViewController = b;
    until(^{ return (BOOL)!n.transitionCoordinator; });
    spin(0.05);
    CHECK(b.view.superview == w && seen(b), "a popped page is the root", "%s", b.view.superview.description.UTF8String);
    take();
  }

  // What a child presents leaves the window once.
  for (int how = 0; how < 8; how++) {
    BOOL covers = how & 1, animated = how & 2, tab = how & 4;
    Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
    if (tab && animated) continue;
    Moves go = moves(tab ? @"tabs" : @"stack", a, b, nil);
    w.rootViewController = go.container;
    go.there(NO);
    until(^{ return (BOOL)(b.viewIfLoaded.window != nil); });
    spin(0.05);
    b.definesPresentationContext = YES;
    Counted *view = [[Counted alloc] initWithFrame:w.bounds];
    y.view = view;
    present(b, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    view.moves = 0;
    if (tab) ((UITabBarController *)go.container).viewControllers = @[ a ];
    else go.back(animated);
    until(^{ return (BOOL)(!view.window && !b.presentedViewController); });
    spin(0.05);
    CHECK(view.moves == 1 && !view.window && !b.view.superview, "it leaves the window once", "%d: %d times", how, view.moves);
    take();
  }

  // A child goes to another container of the app's own, and its view later, without leaving the window.
  for (int how = 0; how < 4; how++) {
    BOOL covers = how & 1, first = how & 2;  // the view goes first
    Page *r = root(w, @"R"), *p = [Page named:@"P"], *q = [Page named:@"Q"], *c = [Page named:@"C"], *y = [Page named:@"Y"];
    put(r, p), put(r, q), put(p, c);
    p.view.frame = CGRectMake(0, 0, w.bounds.size.width, 300);
    q.view.frame = CGRectMake(0, 300, w.bounds.size.width, 200);
    c.definesPresentationContext = YES;
    spin(0.05);
    present(c, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    startWith(covers ? @[ y ] : @[ c, y ]);
    void (^move)(void) = ^{
      [q.view addSubview:c.view];
      c.view.frame = q.view.bounds;
    };
    if (first) move();
    [c removeFromParentViewController];
    [q addChildViewController:c];
    spin(0.2);
    if (!first) move();
    spin(0.05);
    THERE((@[ c, y ]), (covers ? @[ y ] : @[ c, y ]), "a view goes after its controller", @"%d", how);
    CHECK([y.view isDescendantOfView:q.view] && !p.view.subviews.count, "with what lies on it", "%d", how);
    FRAME(y.view.superview, 0, 0, w.bounds.size.width, 200, "in its frame");
    take();
  }

  // One that had no parent yet when it presented is its parent's after that, and goes with it.
  for (int covers = 0; covers < 2; covers++) {
    __weak Page *gone;
    __weak Page *went;
    Page *r = root(w, @"R");
    @autoreleasepool {
      Page *c = gone = [Page named:@"C"], *y = went = [Page named:@"Y"];
      [r.view addSubview:c.view];
      spin(0.05);
      c.definesPresentationContext = YES;
      present(c, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
      [r addChildViewController:c];
      [c didMoveToParentViewController:r];
      CHECK(y.presentationController.presentingViewController == c, "it presents", "%d", covers);
      spin(0.05);
      [c willMoveToParentViewController:nil];
      [c.view removeFromSuperview];
      [c removeFromParentViewController];
      spin(0.05);
      c = y = nil;
    }
    until(^{ return (BOOL)(!gone && !went); });
    CHECK(!gone && !went && !r.view.subviews.count, "an adopted child is freed with what it presents", "%d: %d %d", covers,
          gone != nil, went != nil);
    take();
  }

  // The top of a stack is taken off by the app: its view is nowhere, as without a presentation.
  for (int covers = 0; covers < 2; covers++) {
    Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
    [n pushViewController:b animated:NO];
    w.rootViewController = n;
    until(^{ return [heard containsObject:@"B.+did"]; });
    b.definesPresentationContext = YES;
    present(b, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    [b removeFromParentViewController];
    until(^{ return (BOOL)(a.view.window != nil); });
    spin(0.05);
    CHECK(!b.view.superview && b.presentedViewController == y, "a child is taken off a stack", "%d: %s", covers,
          b.view.superview.description.UTF8String);
    take();
  }

  // A dismissal has just begun when the child goes: it ends all the same.
  for (int how = 0; how < 48; how++) {
    BOOL covers = how & 1, late = how & 2;
    int way = how / 4 % 6;  // its view first, its view last, without it; popped, taken off the stack, no tab any more
    if (how >= 24 && covers && way == 2) continue;  // the animator has its view, which goes with what it moves
    Page *a = [Page named:@"A"], *c = [Page named:@"C"], *y = [Page named:@"Y"];
    UINavigationController *n = [UINavigationController new];
    UITabBarController *t = [UITabBarController new];
    if (way < 3) put(a, c);
    else if (way < 5) n.viewControllers = @[ a, c ];
    else t.viewControllers = @[ c, a ];
    w.rootViewController = way < 3 ? a : way < 5 ? n : t;
    until(^{ return (BOOL)(c.viewIfLoaded.window != nil); });
    spin(0.05);
    c.definesPresentationContext = YES;
    present(c, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    startWith(covers ? @[ y ] : @[ c, y ]);
    __block int ended = 0;
    Mover *mover = how < 24 ? nil : [Mover new];  // an animation of the app's own
    y.transitioningDelegate = mover;
    [c dismissViewControllerAnimated:YES completion:^{ ended++; }];
    if (late) spin(0.05);
    if (way == 0) [c.view removeFromSuperview];
    if (way == 3) [n popViewControllerAnimated:NO];
    else if (way == 5) t.viewControllers = @[ a ];
    else [c removeFromParentViewController];
    if (way == 1) [c.view removeFromSuperview];
    until(^{ return (BOOL)(ended != 0); });
    spin(0.05);
    CHECK(ended == 1 && !c.presentedViewController && !y.presentingViewController, "a dismissal ends without its child",
          "%d: %d", how, ended);
    THERE((@[ c, y ]), (way == 2 ? @[ c ] : @[]), "and all are gone", @"%d", how);
    CHECK(way == 2 || seen(a), "and the rest is seen", "%d", how);
    take();
  }
}

// The app puts the view of a child into a place of its own before it says that the child has left, or without saying so.
static void ownPlace(UIWindow *w) {
  for (NSString *kind in @[ @"stack", @"tabs", @"pages" ])
    for (int how = 0; how < 12; how++) {
      int more = how % 3;  // 1: over its context something is presented, 2: in place of it
      int way = how / 3;  // it leaves; and goes to the owner of the place; that later, without leaving; the container goes on
      BOOL pages = [kind isEqual:@"pages"], tabs = [kind isEqual:@"tabs"], covers = more == 2;
      if (pages && way == 0) continue;  // it is the page still
      NSString *which = [NSString stringWithFormat:@"%@ %d", kind, how];
      Page *r = root(w, @"R"), *a = [Page named:@"A"], *b = [Page named:@"B"], *q = [Page named:@"Q"], *y = [Page named:@"Y"];
      Moves go = moves(kind, a, b, nil);
      put(r, go.container);
      put(r, q);
      go.container.view.frame = CGRectMake(0, 0, w.bounds.size.width, 300);
      q.view.frame = CGRectMake(0, 300, w.bounds.size.width, 200);
      go.there(NO);
      until(^{ return (BOOL)(b.viewIfLoaded.window != nil && !a.view.window); });
      spin(0.05);
      b.definesPresentationContext = YES;
      if (more) present(b, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
      startWith(!more ? @[ b ] : covers ? @[ y ] : @[ b, y ]);
      [q.view addSubview:b.view];
      b.view.frame = q.view.bounds;
      if (way == 2) spin(0.05);
      if (way < 2) [b removeFromParentViewController];
      if (way == 1 || way == 2) [q addChildViewController:b];
      if (way == 3 && tabs) ((UITabBarController *)go.container).viewControllers = @[ a ];
      else if (way == 3) go.back(NO);
      [w layoutIfNeeded];
      spin(0.1);
      BOOL ends = way == 3 && !pages;  // popped, or no tab any more: what it presents ends
      NSArray *there = !more || ends ? @[ b ] : covers ? @[ y ] : @[ b, y ];
      THERE((@[ b, y ]), there, "a view that the app has put elsewhere stays there", @"%@", which);
      CHECK([((Page *)there.lastObject).view isDescendantOfView:q.view] && b.view.superview == (covers && !ends ? nil : q.view),
            "in its place", "%s: %s", which.UTF8String, b.view.superview.description.UTF8String);
      CHECK(b.presentedViewController == (more && !ends ? y : nil) && !(ends && y.view.superview.window),
            "with what it presents, unless it was popped", "%s", which.UTF8String);
      FRAME(((Page *)there.lastObject).view.superview == q.view ? b.view : y.view.superview, 0, 0, w.bounds.size.width, 200,
            "in the frame it has there");
      if (way == 3 || (way != 2 && !pages)) CHECK([a.view isDescendantOfView:go.container.view], "and the next is seen", "%s", which.UTF8String);
      if (more) CHECK(![y.view isDescendantOfView:go.container.view], "nothing stays behind", "%s", which.UTF8String);
      take();
    }

  // The same while it is being popped.
  {
    Page *r = root(w, @"R"), *a = [Page named:@"A"], *b = [Page named:@"B"], *q = [Page named:@"Q"];
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:a];
    put(r, n), put(r, q);
    n.view.frame = CGRectMake(0, 0, w.bounds.size.width, 300);
    q.view.frame = CGRectMake(0, 300, w.bounds.size.width, 200);
    [n pushViewController:b animated:NO];
    until(^{ return [heard containsObject:@"B.+did"]; });
    startWith(@[ b ]);
    [n popViewControllerAnimated:YES];
    spin(0.03);
    [q.view addSubview:b.view];
    b.view.frame = q.view.bounds;
    until(^{ return (BOOL)!n.transitionCoordinator; });
    THERE((@[ a, b ]), (@[ a, b ]), "a view is put elsewhere during a pop", @"%s", "stack");
    CHECK(b.view.superview == q.view && !b.parentViewController, "and stays there", "%s",
          b.view.superview.description.UTF8String);
    FRAME(b.view, 0, 0, w.bounds.size.width, 200, "in the frame it has there");
    take();
  }

  // A page that the app took off is the page until another is set, which leaves nothing of it.
  for (int shown = 0; shown < 2; shown++) {
    Page *a = [Page named:@"A"], *b = [Page named:@"B"];
    UIPageViewController *p = book(nil, a);
    [p loadViewIfNeeded];
    if (shown) {
      w.rootViewController = p;
      until(^{ return [heard containsObject:@"A.+did"]; });
    }
    [a removeFromParentViewController];
    [p setViewControllers:@[ b ] direction:UIPageViewControllerNavigationDirectionForward animated:NO completion:nil];
    w.rootViewController = p;
    until(^{ return [heard containsObject:@"B.+did"]; });
    spin(0.05);
    CHECK(!a.view.superview && !a.view.window && seen(b), "a page that was taken off is gone", "%d: %s", shown,
          a.view.superview.description.UTF8String);
    take();
  }

  // A container of the app's own lends a view to a stage and takes it back as the stage goes, all in the window.
  for (int covers = 0; covers < 2; covers++) {
    Page *r = root(w, @"R"), *p = [Page named:@"P"], *c = [Page named:@"C"], *y = [Page named:@"Y"];
    put(r, p), put(p, c);
    c.definesPresentationContext = YES;
    Counted *view = [[Counted alloc] initWithFrame:w.bounds];
    y.view = view;
    spin(0.05);
    present(c, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    spin(0.05);
    view.moves = 0;
    take();
    UIView *stage = [[UIView alloc] initWithFrame:CGRectMake(0, 100, w.bounds.size.width, 200)];
    [r.view addSubview:stage];
    [stage addSubview:c.view];
    c.view.frame = stage.bounds;
    spin(0.05);
    CHECK([view isDescendantOfView:stage] && (covers ? !c.view.superview : c.view.superview == stage),
          "it follows to a stage", "%d", covers);
    FRAME(view.superview, 0, 0, w.bounds.size.width, 200, "in the frame there");
    [p.view addSubview:c.view];
    c.view.frame = p.view.bounds;
    [stage removeFromSuperview];
    spin(0.05);
    CHECK([view isDescendantOfView:p.view] && seen(y) && (covers ? !c.view.superview : c.view.superview == p.view),
          "and back", "%d", covers);
    FRAME(view.superview, 0, 0, p.view.bounds.size.width, p.view.bounds.size.height, "in the frame it had");
    CHECK(!view.moves, "without leaving the window", "%d: %d times", covers, view.moves);
    SAME(take(), @"", "and hears nothing");
  }
}

// What the container does to the place of a child counts for what the child presents, there or away.
static void placed(UIWindow *w) {
  for (int how = 0; how < 8; how++) {
    BOOL covers = how & 1, away = how & 2, stack = how & 4;
    Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Busy named:@"Y"];
    a.definesPresentationContext = YES;
    a.edgesForExtendedLayout = UIRectEdgeNone;
    Moves go = moves(stack ? @"stack" : @"tabs", a, b, nil);
    w.rootViewController = go.container;
    until(^{ return [heard containsObject:@"A.+did"]; });
    CGRect tall = a.view.frame;
    present(a, y, covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext, NO);
    void (^there)(void) = ^{
      if (!away) return;
      go.there(NO);
      until(^{ return (BOOL)(b.viewIfLoaded.window != nil); });
    };
    void (^back)(void) = ^{
      if (away) go.back(NO);
      until(^{ return (BOOL)(y.view.window != nil); });
      spin(0.05);
    };
    there();
    turn(w, UIInterfaceOrientationMaskLandscapeRight, YES);
    CHECK([heard containsObject:@"Y.size"] && [heard containsObject:@"Y.traits"], "it hears that the screen turns", "%d",
          how);
    back();
    [w layoutIfNeeded];
    CGRect f = [y.view convertRect:y.view.bounds toView:go.container.view], b2 = go.container.view.bounds;
    CHECK(f.size.width == b2.size.width && CGRectGetMaxY(f) == CGRectGetMaxY(b2) && (!stack || f.origin.y > 0),
          "a screen in a context has turned", "%d: %g %g %g %g", how, f.origin.x, f.origin.y, f.size.width, f.size.height);
    there();
    turn(w, UIInterfaceOrientationMaskPortrait, NO);
    if (stack) ((UINavigationController *)go.container).navigationBarHidden = YES;
    back();
    [w layoutIfNeeded];
    f = [y.view convertRect:y.view.bounds toView:go.container.view];
    b2 = go.container.view.bounds;
    CHECK(CGRectEqualToRect(f, stack ? b2 : tall), "and has what the bar gave free", "%d: %g %g %g %g", how, f.origin.x,
          f.origin.y, f.size.width, f.size.height);
    dismiss(a, NO);
    [w layoutIfNeeded];
    CHECK(seen(a) && CGRectEqualToRect(a.view.frame, f), "and so has the one below", "%d: %g %g %g %g", how,
          a.view.frame.origin.x, a.view.frame.origin.y, a.view.frame.size.width, a.view.frame.size.height);
    take();
  }
}

// The two meet: a child presents in its context, or ends that, while its container moves it.
static void both(UIWindow *w) {
  for (NSString *kind in @[ @"stack", @"tabs" ])
    for (int how = 0; how < 16; how++) {
      BOOL covers = how & 1, dismisses = how & 2, animated = how & 4, comes = how & 8;
      NSString *which = [NSString stringWithFormat:@"%@ %d", kind, how];
      Page *a = [Page named:@"A"], *b = [Page named:@"B"], *y = [Page named:@"Y"];
      a.definesPresentationContext = YES;
      UIModalPresentationStyle style =
          covers ? UIModalPresentationCurrentContext : UIModalPresentationOverCurrentContext;
      Moves go = moves(kind, a, b, [kind isEqual:@"tabs"] ? [TabMover new] : nil);
      w.rootViewController = go.container;
      until(^{ return [heard containsObject:@"A.+did"]; });
      if (dismisses) present(a, y, style, NO);
      if (comes) {
        go.there(NO);
        until(^{ return [heard containsObject:@"B.+did"]; });
        spin(0.05);
      }
      startWith(comes ? @[ b ] : !dismisses ? @[ a ] : covers ? @[ y ] : @[ a, y ]);
      (comes ? go.back : go.there)(YES);
      spin(0.03);
      __block BOOL ended = NO;
      y.modalPresentationStyle = style;
      if (dismisses) [a dismissViewControllerAnimated:animated completion:^{ ended = YES; }];
      else [a presentViewController:y animated:animated completion:^{ ended = YES; }];
      until(^{ return (BOOL)(ended && !go.container.transitionCoordinator); });
      if (!comes) {
        THERE((@[ a, b, y ]), @[ b ], "a child does something in its context as it goes", @"%@", which);
        CHECK(seen(b), "and the other is seen", "%s", which.UTF8String);
        go.back(NO);
      }
      NSArray *here = dismisses ? @[ a ] : covers ? @[ y ] : @[ a, y ];
      THERE((@[ a, b, y ]), here, "it is so when the child is there", @"%@", which);
      CHECK(seen(here.lastObject), "and seen", "%s", which.UTF8String);
      if (!dismisses) dismiss(a, NO);
      THERE((@[ a, b, y ]), @[ a ], "and alone in the end", @"%@", which);
      take();
    }
}
static void together(UIWindow *w) {
  covered(w);
  taken(w);
  inContext(w);
  poppedOff(w);
  given(w);
  whose(w);
  ownPlace(w);
  placed(w);
  both(w);
  root(w, @"R");
}

void lifecycle(UIWindow *w) {
  byChildren(w);
  returning(w);
  calledOff(w);
  pages(w);
  styles(w);
  traits(w);
  traitRounds(w);
  children(w);
  hidden(w);
  besides(w);
  along(w);
  tabsMeanwhile(w);
  stackMeanwhile(w);
  pagesMeanwhile(w);
  meanwhile(w);
  together(w);
}
