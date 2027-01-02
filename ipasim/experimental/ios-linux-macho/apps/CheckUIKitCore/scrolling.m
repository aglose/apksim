#import "check.h"

@interface Scrolled : NSObject <UIScrollViewDelegate>
@property(strong, nonatomic) UIView *zoomed;
@property(nonatomic) int scrolls;
@property(copy, nonatomic) void (^adjusted)(void);
@end
@implementation Scrolled
- (void)scrollViewDidChangeAdjustedContentInset:(UIScrollView *)s {
  if (_adjusted) _adjusted();
}
- (void)scrollViewDidScroll:(UIScrollView *)s { _scrolls++; }
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)s { [Calls add:@"ended"]; }
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)s { return _zoomed; }
- (void)scrollViewDidZoom:(UIScrollView *)s { [Calls add:@"zoom"]; }
- (void)scrollViewWillBeginZooming:(UIScrollView *)s withView:(UIView *)v { [Calls add:@"zooms"]; }
- (void)scrollViewDidEndZooming:(UIScrollView *)s withView:(UIView *)v atScale:(CGFloat)scale {
  [Calls add:[NSString stringWithFormat:@"zoomed to %g", scale]];
}
@end

// Which short content keeps clear of the bars, as the simulator of iOS 26.1 has it: that of a page of a navigation controller,
// found through first subviews. A view for gestures over a page is none, and where a point in it is must not move.
static UIView *filling(UIView *up, UIView *v) {
  v.frame = up.bounds;
  [up addSubview:v];
  return v;
}
static UIScrollView *shortOne(UIView *up) {
  UIScrollView *s = (UIScrollView *)filling(up, [UIScrollView new]);
  s.contentSize = CGSizeMake(100, 100);
  return s;
}
static UICollectionView *rows(UIView *up, UICollectionViewScrollDirection direction) {
  UICollectionViewFlowLayout *l = [UICollectionViewFlowLayout new];
  l.scrollDirection = direction;
  return (UICollectionView *)filling(up, [[UICollectionView alloc] initWithFrame:up.bounds collectionViewLayout:l]);
}
@interface OwnLayout : UICollectionViewLayout
@end
@implementation OwnLayout
- (CGSize)collectionViewContentSize { return CGSizeMake(393, 100); }
@end
static UIView *background(UIView *page) {
  filling(page, [UIView new]);
  return page;
}
static void inBars(void) {
  UIScrollView * (^layouts[])(UIView *) = {
      ^(UIView *p) { return shortOne(p); },
      ^(UIView *p) { return shortOne(filling(p, [UIView new])); },
      ^(UIView *p) { return shortOne(background(p)); },
      ^(UIView *p) { return (UIScrollView *)filling(background(p), [UIScrollView new]); },
      ^(UIView *p) { shortOne(p); return (UIScrollView *)filling(p, [UIScrollView new]); },
      ^(UIView *p) { return (UIScrollView *)rows(background(p), UICollectionViewScrollDirectionVertical); },
      ^(UIView *p) { return (UIScrollView *)rows(background(p), UICollectionViewScrollDirectionHorizontal); },
      ^(UIView *p) { return (UIScrollView *)rows(p, UICollectionViewScrollDirectionHorizontal); },
      ^(UIView *p) { UITableView *t = (UITableView *)filling(background(p), [UITableView new]); t.alwaysBounceVertical = NO; return (UIScrollView *)t; },
      ^(UIView *p) { return (UIScrollView *)filling(background(p), [[UICollectionView alloc] initWithFrame:p.bounds collectionViewLayout:[OwnLayout new]]); },
      ^(UIView *p) { UIScrollView *s = shortOne(p); s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentScrollableAxes; return s; }};
  static const struct { const char *name; BOOL navigation, tabs; } want[] = {
      {"a scroll view", YES, NO}, {"one in a container", YES, NO}, {"one after a background", NO, NO}, {"an empty one after a background", NO, NO},
      {"an empty one over a page", NO, NO}, {"rows after a background", YES, YES}, {"columns after a background", NO, NO}, {"columns", YES, NO},
      {"a table after a background", YES, YES}, {"a layout of the app's after a background", NO, NO},
      {"one for its scrollable axes", NO, NO}};
  for (int host = 0; host < 3; host++) for (size_t i = 0; i < sizeof want / sizeof *want; i++) {
    UIViewController *page = [UIViewController new], *root = page;
    if (host == 2) {  // the page of a controller in the page
      root = [UIViewController new];
      [root addChildViewController:page];
      filling(root.view, page.view);
      [page didMoveToParentViewController:root];
    }
    UITabBarController *tabs = [UITabBarController new];
    if (host == 1) tabs.viewControllers = @[ root ];
    UIViewController *all = host == 1 ? tabs : [[UINavigationController alloc] initWithRootViewController:root];
    all.view.frame = stage.bounds;
    page.view.frame = stage.bounds;
    UIScrollView *s = layouts[i](page.view);
    [stage addSubview:all.view];
    [stage layoutIfNeeded];
    BOOL clear = host == 1 ? want[i].tabs : want[i].navigation;
    double top = page.view.safeAreaInsets.top;
    CHECK(top >= 59 && s.adjustedContentInset.top == (clear ? top : 0), want[i].name, "%s: %g of %g",
          host == 1 ? "tabs" : host ? "a child in navigation" : "navigation", s.adjustedContentInset.top, top);
    NEAR([s convertPoint:CGPointMake(0, 100) toView:page.view].y, clear ? 100 + top : 100, 0.01, "where a point in it is");
    s.contentSize = CGSizeMake(100, 3000);
    if (i < 5) NEAR(s.adjustedContentInset.top, top, 0, "content that scrolls");
    [all.view removeFromSuperview];
  }
}

// The page looks for its content when its safe area changes, and what it found stays its content.
@interface Page : UIViewController
@property(copy, nonatomic) void (^appears)(UIView *);
@end
@implementation Page
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (_appears) _appears(self.view);
  _appears = nil;
}
@end
static Page *shown(void (^fill)(UIView *), void (^appears)(UIView *)) {
  Page *page = [Page new];
  page.appears = appears;
  page.view.frame = stage.bounds;
  if (fill) fill(page.view);
  UIViewController *all = [[UINavigationController alloc] initWithRootViewController:page];
  [stage.window.rootViewController addChildViewController:all];
  filling(stage, all.view);
  [stage layoutIfNeeded];
  return page;
}
static void gone(UIViewController *page) {
  UIViewController *all = page.navigationController;
  [all.view removeFromSuperview];
  [all removeFromParentViewController];
}
static void pageContent(void) {
  __block UIScrollView *s;
  __block UIView *back;
  void (^alone)(UIView *) = ^(UIView *p) { s = shortOne(p); };
  void (^after)(UIView *) = ^(UIView *p) { back = filling(p, [UIView new]); s = shortOne(p); };
  void (^steps[])(Page *) = {^(Page *p) { s.contentSize = CGSizeMake(100, 150); }, ^(Page *p) { s.frame = CGRectMake(0, 0, 393, 500); },
      ^(Page *p) { s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever; s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAutomatic; },
      ^(Page *p) { NSInteger i = [p.view.subviews indexOfObject:s]; [s removeFromSuperview]; [stage layoutIfNeeded]; [p.view insertSubview:s atIndex:i]; }};
  static const char *names[] = {"contentSize", "bounds", "adjustment", "out and in"};
  for (int i = 0; i < 4; i++) {
    Page *page = shown(alone, nil);
    double top = page.view.safeAreaInsets.top;
    back = [UIView new];
    back.frame = page.view.bounds;
    [page.view insertSubview:back atIndex:0];
    steps[i](page);
    [stage layoutIfNeeded];
    CHECK(s.adjustedContentInset.top == top && s.contentOffset.y == -top, "content with a background added later", "%s: %g of %g, at %g",
          names[i], s.adjustedContentInset.top, top, s.contentOffset.y);
    gone(page);
    page = shown(after, nil);
    [back removeFromSuperview];
    steps[i](page);
    [stage layoutIfNeeded];
    CHECK(s.adjustedContentInset.top == 0 && s.contentOffset.y == 0, "no content though the background is gone", "%s: %g at %g", names[i],
          s.adjustedContentInset.top, s.contentOffset.y);
    page.additionalSafeAreaInsets = UIEdgeInsetsMake(10, 0, 0, 0);
    [stage layoutIfNeeded];
    if (i != 1) NEAR(s.adjustedContentInset.top, top + 10, 0, "it is once the safe area changes");
    gone(page);
  }
  Page *page = shown(nil, alone);
  NEAR(s.adjustedContentInset.top, page.view.safeAreaInsets.top, 0, "content added in viewWillAppear:");
  UIScrollView *moved = s;
  gone(page);
  page = shown(^(UIView *p) { [background(p) addSubview:moved]; }, nil);
  NEAR(moved.adjustedContentInset.top, page.view.safeAreaInsets.top, 0, "content of one page stays that on another");
  gone(page);
  page = shown(nil, nil);
  alone(page.view);
  [stage layoutIfNeeded];
  NEAR(s.adjustedContentInset.top, 0, 0, "a scroll view added when the page is there");
  gone(page);
}

// A control that refreshes holds the content down; however it goes away, the content comes up again.
static void refreshing(void) {
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 100, 300, 400)];
  s.contentSize = CGSizeMake(300, 2000);
  s.contentInset = UIEdgeInsetsMake(10, 0, 0, 0);
  [stage addSubview:s];
  void (^ways[])(UIRefreshControl *) = {
      ^(UIRefreshControl *r) { [r endRefreshing]; }, ^(UIRefreshControl *r) { s.refreshControl = nil; },
      ^(UIRefreshControl *r) { s.refreshControl = [UIRefreshControl new]; },
      ^(UIRefreshControl *r) { [r removeFromSuperview]; }};
  const char *names[] = {"ended", "set to nil", "replaced", "removed"};
  for (int i = 0; i < 4; i++) {
    UIRefreshControl *r = [UIRefreshControl new];
    s.refreshControl = r;
    [r beginRefreshing];
    double held = s.contentInset.top - 10;
    CHECK(held > 40, "a refresh makes room", "%g", held);
    s.contentOffset = CGPointMake(0, -10 - held);
    ways[i](r);
    NEAR(s.contentInset.top, 10, 0, names[i]);
    CHECK(spinUntil(^{ return (BOOL)(s.contentOffset.y == -10); }), names[i], "the content stays at %g",
          s.contentOffset.y);
    [r endRefreshing];
    NEAR(s.contentInset.top, 10, 0, "endRefreshing afterwards");
    s.refreshControl = nil;
  }
  [s removeFromSuperview];

  // One that ends while it refreshes does so quietly.
  Scrolled *d = [Scrolled new];
  @autoreleasepool {
    UIScrollView *ends = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 100, 300, 400)];
    ends.contentSize = CGSizeMake(300, 2000);
    ends.refreshControl = [UIRefreshControl new];
    [ends.refreshControl beginRefreshing];
    ends.contentOffset = CGPointMake(0, -100);
    ends.delegate = d;
  }
  CHECK(d.scrolls == 0, "the end of a scroll view that refreshes", "told %d times", d.scrolls);
}

// Views that follow a scroll view observe its contentOffset, so every change has to go through the setter.
@interface Observed : UIScrollView
@property(nonatomic) int set;
@end
@implementation Observed
- (void)setContentOffset:(CGPoint)p {
  _set++;
  [super setContentOffset:p];
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)o change:(NSDictionary *)change context:(void *)context {
  [Calls add:[NSString stringWithFormat:@"%g", [change[NSKeyValueChangeNewKey] CGPointValue].y]];
}
@end
static void observing(void) {
  UIView *holder = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 393, 300)];
  [stage addSubview:holder];
  Observed *s = [[Observed alloc] initWithFrame:CGRectMake(0, 100, 393, 200)];
  s.contentSize = CGSizeMake(393, 2000);
  [holder addSubview:s];
  [s addObserver:s forKeyPath:@"contentOffset" options:NSKeyValueObservingOptionNew context:nil];
  [Calls take];
  [s setContentOffset:CGPointMake(0, 40) animated:NO];
  SAME([Calls take], @"40", "setContentOffset:animated:NO is observed");
  [s setContentOffset:CGPointMake(0, 90) animated:YES];
  CHECK(spinUntil(^{ return (BOOL)(s.contentOffset.y == 90); }), "an animated scroll", "at %g", s.contentOffset.y);
  NSString *all = [Calls take];
  CHECK([all hasSuffix:@" 90"], "an animated scroll is observed", "%s", all.UTF8String);
  s.contentInset = UIEdgeInsetsMake(50, 0, 0, 0);
  s.contentOffset = CGPointMake(0, -50);
  s.set = 0;
  [Calls take];
  s.contentInset = UIEdgeInsetsMake(20, 0, 0, 0);  // room that is taken away does not stay in sight
  SAME([Calls take], @"-20", "less room at the top");
  s.contentInset = UIEdgeInsetsZero;
  CHECK(s.set == 2 && s.contentOffset.y == 0, "it goes through the setter", "%d, at %g", s.set, s.contentOffset.y);
  [Calls take];
  s.contentInset = UIEdgeInsetsMake(20, 0, 0, 0);  // new room is not shown by itself
  SAME([Calls take], @"", "more room at the top");
  [s removeObserver:s forKeyPath:@"contentOffset"];
  [holder removeFromSuperview];
}

// A row of pages without an end: the last looks like the first, and it jumps there as soon as it is in sight.
@interface Carousel : NSObject <UIScrollViewDelegate>
@end
@implementation Carousel
- (void)scrollViewDidScroll:(UIScrollView *)s {
  if (s.contentOffset.x >= 600) s.contentOffset = CGPointZero;
}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)s {
  [Calls add:[NSString stringWithFormat:@"ended at %g", s.contentOffset.x]];
  if (s.contentOffset.x == 0) [s setContentOffset:CGPointMake(300, 0) animated:YES];
}
@end
static void turning(void) {
  Carousel *d = [Carousel new];
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 100, 300, 200)];
  s.contentSize = CGSizeMake(900, 200);
  s.contentOffset = CGPointMake(300, 0);
  s.delegate = d;
  [stage addSubview:s];
  [Calls take];
  [s setContentOffset:CGPointMake(600, 0) animated:YES];
  __block NSString *all = @"";
  spinUntil(^{
    all = [all stringByAppendingString:[Calls take]];
    return [all containsString:@"300"];
  });
  CHECK([all containsString:@"ended at 0"] && s.contentOffset.x == 300,
        "an animated scroll ends, also when the app moves on from its end", "%s", all.UTF8String);
  [s removeFromSuperview];
}

@interface UIScrollView (ApxScrollTest)
- (void)_apxLetGo:(CGPoint)v range:(CGRect)r;
@end
@interface DecelTarget : NSObject <UIScrollViewDelegate>
@property(nonatomic) CGPoint target;
@property(nonatomic) BOOL gotTarget, ended;
@end
@implementation DecelTarget
- (void)scrollViewWillEndDragging:(UIScrollView *)s withVelocity:(CGPoint)v targetContentOffset:(inout CGPoint *)to {
  _target = *to;
  _gotTarget = YES;
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s { _ended = YES; }
@end
static void decelerationTargets(void) {
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 393, 852)];
  s.contentSize = CGSizeMake(393, 10000);
  s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  DecelTarget *d = [DecelTarget new];
  s.delegate = d;
  [stage addSubview:s];
  double scale = s.layer.contentsScale ?: 2.0;
  // Normal deceleration (0.998) and fast deceleration (0.99): targetContentOffset accounts for 10 pt/s stop speed and pixel rounding.
  const struct { const char *name; double rate, from, vel; } cases[] = {
      {"normal", UIScrollViewDecelerationRateNormal, 350.0, 310.0},
      {"fast", UIScrollViewDecelerationRateFast, 300.0, 741.67},
      {"bottom-edge", UIScrollViewDecelerationRateNormal, 8900.0, 734.1},
  };
  double hi = s.contentSize.height - s.bounds.size.height;
  for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
    s.decelerationRate = cases[i].rate;
    s.contentOffset = CGPointMake(0, cases[i].from);
    d.gotTarget = d.ended = NO;
    [s _apxLetGo:CGPointMake(0, cases[i].vel) range:CGRectMake(0, 0, 0, hi)];
    double k = -1000.0 * log(cases[i].rate);
    double stop = cases[i].from + (cases[i].vel - 10.0) / k;
    double want = stop > hi ? hi : round(stop * scale) / scale;
    CHECK(d.gotTarget, cases[i].name, "willEndDragging not called");
    NEAR(d.target.y, want, 1e-6, cases[i].name);
    CHECK(spinUntil(^{ return d.ended; }), cases[i].name, "did not finish decelerating");
    NEAR(s.contentOffset.y, want, 1e-6, cases[i].name);
  }
  [s removeFromSuperview];
}

void scrolling(void) {
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 100, 300, 400)];
  CHECK(s.clipsToBounds && s.scrollEnabled && s.bounces && !s.pagingEnabled && !s.alwaysBounceVertical &&
            s.delaysContentTouches,
        "defaults", "wrong");
  CHECK(s.minimumZoomScale == 1 && s.maximumZoomScale == 1 && s.zoomScale == 1 && s.showsVerticalScrollIndicator,
        "zoom defaults", "wrong");
  NEAR(s.decelerationRate, 0.998, 1e-9, "decelerationRate");
  Scrolled *d = [Scrolled new];
  s.delegate = d;
  [stage addSubview:s];
  s.contentSize = CGSizeMake(300, 2000);
  s.contentOffset = CGPointMake(0, 50);
  CHECK(d.scrolls == 1 && s.bounds.origin.y == 50, "the offset is the origin of the bounds", "%d %g", d.scrolls,
        s.bounds.origin.y);
  s.contentOffset = CGPointMake(0, 5000);
  CHECK(s.contentOffset.y == 5000, "setContentOffset: is not limited", "%g", s.contentOffset.y);
  s.contentOffset = CGPointZero;
  d.scrolls = 0;
  [s setContentOffset:CGPointMake(0, 600) animated:YES];
  CHECK(s.contentOffset.y < 600, "animated scrolling takes time", "%g", s.contentOffset.y);
  CHECK(spinUntil(^{ return (BOOL)(s.contentOffset.y == 600); }) && d.scrolls >= 1, "it gets there", "%g %d",
        s.contentOffset.y, d.scrolls);
  spin(0.02);
  SAME([Calls take], @"ended", "scrollViewDidEndScrollingAnimation:");
  [s scrollRectToVisible:CGRectMake(0, 100, 10, 50) animated:NO];
  NEAR(s.contentOffset.y, 100, 0, "scrollRectToVisible: upwards");
  [s scrollRectToVisible:CGRectMake(0, 700, 10, 50) animated:NO];
  NEAR(s.contentOffset.y, 350, 0, "scrollRectToVisible: downwards");
  [s scrollRectToVisible:CGRectMake(0, 400, 10, 50) animated:NO];
  NEAR(s.contentOffset.y, 350, 0, "scrollRectToVisible: of what is visible");
  s.contentInset = UIEdgeInsetsMake(10, 0, 20, 0);
  UIEdgeInsets a = s.adjustedContentInset;
  CHECK(a.top == 10 && a.bottom == 20, "adjustedContentInset away from the edges", "%g %g", a.top, a.bottom);

  UIScrollView *full = [[UIScrollView alloc] initWithFrame:stage.bounds];
  full.contentSize = CGSizeMake(393, 3000);
  [stage addSubview:full];
  [stage layoutIfNeeded];
  a = full.adjustedContentInset;
  CHECK(a.top == 59 && a.bottom == 34 && full.contentInset.top == 0, "the safe area is added", "%g %g", a.top,
        a.bottom);
  NEAR(full.contentOffset.y, -59, 0, "content starts below the status bar");
  full.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  CHECK(full.adjustedContentInset.top == 0, "UIScrollViewContentInsetAdjustmentNever", "%g",
        full.adjustedContentInset.top);
  [full removeFromSuperview];

  // The insets change while the delegate is told of a change: the content still begins at the edge.
  full = [[UIScrollView alloc] initWithFrame:stage.bounds];
  full.contentSize = CGSizeMake(393, 3000);
  UIView *holder = [[UIView alloc] initWithFrame:stage.bounds];
  [holder addSubview:full];
  [stage addSubview:holder];
  NEAR(full.contentOffset.y, -59, 0, "content starts below the status bar, in a view");
  Scrolled *turned = [Scrolled new];
  __block int changes = 0;
  turned.adjusted = ^{
    if (!changes++) holder.frame = CGRectMake(0, 10, 393, 852);
  };
  full.delegate = turned;
  holder.frame = CGRectMake(0, 59, 393, 852);
  NEAR(full.adjustedContentInset.top, 49, 0, "the last inset");
  NEAR(full.contentOffset.y, -49, 0, "content at the edge after two changes at once");
  // A new frame is one change: no inset for the new position with the old size.
  holder.frame = CGRectMake(0, 0, 393, 300);
  full.frame = CGRectMake(0, 0, 393, 300);
  NSMutableString *tops = [NSMutableString string];
  turned.adjusted = ^{ [tops appendFormat:@"%g ", full.adjustedContentInset.top]; };
  full.frame = CGRectMake(0, 20, 393, 200);
  SAME(tops, @"39 ", "one change of the insets for one frame");
  [holder removeFromSuperview];

  inBars();
  pageContent();
  refreshing();
  observing();
  turning();
  decelerationTargets();

  UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 300, 400)];
  s.contentInset = UIEdgeInsetsZero;
  s.contentOffset = CGPointZero;
  s.contentSize = page.bounds.size;
  [s addSubview:page];
  d.zoomed = page;
  s.maximumZoomScale = 3;
  s.minimumZoomScale = 0.5;
  [Calls take];
  s.zoomScale = 2;
  CHECK(s.zoomScale == 2 && page.transform.a == 2 && s.contentSize.width == 600 && s.contentSize.height == 800,
        "zoomScale", "%g %g", page.transform.a, s.contentSize.width);
  CHECK([[Calls take] hasPrefix:@"zoom"], "scrollViewDidZoom:", "not called");
  RECT(page.frame, 0, 0, 600, 800, "the zoomed view stays in the corner");
  s.zoomScale = 9;
  NEAR(s.zoomScale, 3, 0, "maximumZoomScale");
  [s zoomToRect:CGRectMake(100, 100, 150, 200) animated:NO];
  NEAR(s.zoomScale, 2, 1e-6, "zoomToRect:");
  POINT(s.contentOffset, 200, 200, "offset of zoomToRect:");
  [Calls take];
  [s zoomToRect:CGRectMake(0, 0, 300, 400) animated:YES];
  NSMutableArray<NSString *> *told = [NSMutableArray array];
  spinUntil(^{
    NSString *some = [Calls take];
    if (some.length) [told addObject:some];
    return [told.lastObject containsString:@"zoomed"];
  });
  NSString *all = [told componentsJoinedByString:@" "];
  CHECK([all hasPrefix:@"zooms "] && [all hasSuffix:@" zoomed to 1"], "zoomToRect:animated:", "%s", all.UTF8String);
}
