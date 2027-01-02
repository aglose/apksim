// What check.py plays gestures on. Each screen prints what it is told.
#import "check.h"
#import <UIKit/UIGestureRecognizerSubclass.h>

static NSString *stateName(UIGestureRecognizerState s) {
  return @[ @"possible", @"began", @"changed", @"ended", @"cancelled", @"failed" ][s];
}

@interface Touched : UIView
@property(copy, nonatomic) NSString *name;
@end
@implementation Touched
- (void)say:(NSString *)phase touches:(NSSet<UITouch *> *)touches {
  NSArray *all = [touches.allObjects sortedArrayUsingComparator:^NSComparisonResult(UITouch *a, UITouch *b) {
    return [@([a locationInView:nil].x) compare:@([b locationInView:nil].x)];
  }];
  NSMutableString *s = [NSMutableString string];
  for (UITouch *t in all) {
    CGPoint p = [t locationInView:self];
    [s appendFormat:@" %d,%d", (int)round(p.x), (int)round(p.y)];
    if (t.view != self) [s appendString:@" (other view)"];
  }
  event(@"%@ %@%@ taps=%lu", _name, phase, s, (unsigned long)[all.firstObject tapCount]);
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self say:@"began" touches:t]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self say:@"moved" touches:t]; }
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self say:@"ended" touches:t]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self say:@"cancelled" touches:t]; }
@end

// Ends its part in the middle of a touch.
@interface Leaver : Touched
@end
@implementation Leaver
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [super touchesBegan:t withEvent:e];
  if ([self.name isEqualToString:@"off"]) self.userInteractionEnabled = NO;
  else [self removeFromSuperview];
}
@end

// Is busy until the finger is to go, and only then has something to lay out.
@interface Busy : UIView
@end
@implementation Busy {
  BOOL _asked, _laid;
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [NSThread sleepForTimeInterval:0.4];
    self->_asked = YES;
    self->_laid = NO;
    [self setNeedsLayout];
  });
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _laid = YES;
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { event(@"asked %d, laid out %d", _asked, _laid); }
@end

// Recognizers of an app's own kind. This one takes two strokes, however long it is between them.
@interface Strokes : UIGestureRecognizer {
  int _done;
}
@end
@implementation Strokes
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  if (++_done == 2) self.state = UIGestureRecognizerStateRecognized;
}
- (void)reset {
  [super reset];
  _done = 0;
}
@end
// This one gives up some time after the finger is gone.
@interface Late : UIGestureRecognizer
@end
@implementation Late
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [self performSelector:@selector(giveUp) withObject:nil afterDelay:0.2];
}
- (void)giveUp {
  event(@"late gives up");
  self.state = UIGestureRecognizerStateFailed;
}
@end
// This one recognises a tap shortly after the finger is gone.
@interface Delayed : UIGestureRecognizer
@end
@implementation Delayed
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [self performSelector:@selector(recognise) withObject:nil afterDelay:0.05];
}
- (void)recognise { self.state = UIGestureRecognizerStateRecognized; }
@end
// And this one only watches.
@interface Watcher : UIGestureRecognizer
@end
@implementation Watcher
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { event(@"watched"); }
- (void)dealloc { event(@"watcher freed"); }
@end

// Three ways to hear that a scroll view moves: its delegate, an observer of contentOffset, an override of its setter.
@interface Followed : UIScrollView <UIScrollViewDelegate> {
  int _told, _observed, _set;
}
@end
@implementation Followed
- (void)setContentOffset:(CGPoint)p {
  _set++;
  [super setContentOffset:p];
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)o change:(NSDictionary *)change context:(void *)context {
  _observed++;
}
- (void)scrollViewDidScroll:(UIScrollView *)s { _told++; }
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)d { [self say:@"dragged"]; }
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s { [self say:@"flicked"]; }
- (void)say:(NSString *)how {
  event(@"%@: told %@, observed %@, set %@", how, _told > 3 ? @"often" : @"no",
        _observed >= _told ? @"as often" : @"less", _set >= _told ? @"as often" : @"less");
  _told = _observed = _set = 0;
}
@end

// Goes back by 1000 points whenever it comes near its end, which looks the same: scrolling without an end.
@interface Endless : NSObject <UIScrollViewDelegate>
@property(nonatomic) BOOL early;  // the other way as soon as the finger is gone, and no further
@end
@implementation Endless {
  int _jumps;
}
- (void)scrollViewDidScroll:(UIScrollView *)s {
  if (s.contentOffset.y < 2000 || _early) return;
  _jumps++;
  s.contentOffset = CGPointMake(0, s.contentOffset.y - 1000);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)d {
  if (_early) _jumps--, s.contentOffset = CGPointMake(0, s.contentOffset.y + 1000);
  event(@"let go %d", (int)s.contentOffset.y + 1000 * _jumps - 1800);
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s {
  event(@"rests %d", (int)s.contentOffset.y + 1000 * _jumps - 1800);
}
@end

// Pull to refresh as apps wrote it before there was UIRefreshControl: room at the top while it loads.
@interface Room : NSObject <UIScrollViewDelegate>
@end
@implementation Room
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)d {
  if (s.contentOffset.y < -60) s.contentInset = UIEdgeInsetsMake(60, 0, 0, 0);
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s {
  event(@"loads at %g", s.contentOffset.y);
  [UIView animateWithDuration:0.1 animations:^{ s.contentInset = UIEdgeInsetsZero; }
                   completion:^(BOOL finished) { event(@"loaded at %g", s.contentOffset.y); }];
}
@end

@interface Screen : UIViewController <UIGestureRecognizerDelegate, UIScrollViewDelegate>
@property(copy, nonatomic) NSString *name;
@property(nonatomic) BOOL together;
@end
@implementation Screen {
  id _helper;
}
- (Touched *)pad:(NSString *)name at:(CGRect)frame color:(UIColor *)color {
  Touched *v = [[Touched alloc] initWithFrame:frame];
  v.name = name;
  v.backgroundColor = color;
  [self.view addSubview:v];
  return v;
}
- (UIButton *)button:(NSString *)title at:(CGRect)frame in:(UIView *)parent {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = frame;
  [b setTitle:title forState:UIControlStateNormal];
  [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
  [parent addSubview:b];
  return b;
}
- (void)tapped:(UIButton *)b { event(@"button %@", b.currentTitle); }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  SEL build = NSSelectorFromString([_name stringByAppendingString:@"Screen"]);
  ((void (*)(id, SEL))[self methodForSelector:build])(self, build);
}

// ---- Controls ----
- (void)controlsScreen {
  UIControl *c = [[UIControl alloc] initWithFrame:CGRectMake(100, 200, 100, 50)];
  c.backgroundColor = [UIColor grayColor];
  c.accessibilityIdentifier = @"control";
  [self.view addSubview:c];
  struct { UIControlEvents e; SEL s; } all[] = {
      {UIControlEventTouchDown, @selector(down:)}, {UIControlEventTouchDragInside, @selector(dragIn:)},
      {UIControlEventTouchDragOutside, @selector(dragOut:)}, {UIControlEventTouchDragExit, @selector(exit:)},
      {UIControlEventTouchDragEnter, @selector(enter:)}, {UIControlEventTouchUpInside, @selector(upIn:)},
      {UIControlEventTouchUpOutside, @selector(upOut:)}, {UIControlEventTouchCancel, @selector(cancel:)},
      {UIControlEventTouchDownRepeat, @selector(repeat:)}};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) [c addTarget:self action:all[i].s forControlEvents:all[i].e];
}
- (void)down:(UIControl *)c { event(@"down highlighted=%d", c.highlighted); }
- (void)dragIn:(UIControl *)c { event(@"dragInside"); }
- (void)dragOut:(UIControl *)c { event(@"dragOutside"); }
- (void)exit:(UIControl *)c { event(@"dragExit"); }
- (void)enter:(UIControl *)c { event(@"dragEnter"); }
- (void)upIn:(UIControl *)c { event(@"upInside"); }
- (void)upOut:(UIControl *)c { event(@"upOutside"); }
- (void)cancel:(UIControl *)c { event(@"cancel"); }
- (void)repeat:(UIControl *)c { event(@"downRepeat"); }

// ---- Touches ----
- (void)touchesScreen {
  [self pad:@"one" at:CGRectMake(50, 100, 200, 200) color:[UIColor yellowColor]];
  [self pad:@"many" at:CGRectMake(50, 400, 200, 200) color:[UIColor orangeColor]].multipleTouchEnabled = YES;
}

// Two views that end their part when they are touched, each in front of another.
- (void)leavingScreen {
  int y = 100;
  for (NSString *name in @[ @"off", @"gone" ]) {
    [self pad:[@"under " stringByAppendingString:name] at:CGRectMake(50, y, 200, 200) color:[UIColor yellowColor]];
    Leaver *v = [[Leaver alloc] initWithFrame:CGRectMake(50, y, 200, 200)];
    v.name = name;
    [self.view addSubview:v];
    y += 250;
  }
  [self.view addSubview:[[Busy alloc] initWithFrame:CGRectMake(50, 600, 200, 100)]];
}

// ---- Gestures ----
- (UIGestureRecognizer *)add:(Class)kind to:(UIView *)v name:(NSString *)name {
  UIGestureRecognizer *g = [[kind alloc] initWithTarget:self action:@selector(gesture:)];
  g.name = name;
  g.delegate = self;
  [v addGestureRecognizer:g];
  return g;
}
- (void)gesture:(UIGestureRecognizer *)g {
  NSMutableString *more = [NSMutableString string];
  if ([g isKindOfClass:[UIPanGestureRecognizer class]]) {
    CGPoint t = [(UIPanGestureRecognizer *)g translationInView:g.view];
    if (g.state != UIGestureRecognizerStateChanged) [more appendFormat:@" %d,%d", (int)round(t.x), (int)round(t.y)];
  }
  if (g.state == UIGestureRecognizerStateEnded && [g isKindOfClass:[UIPinchGestureRecognizer class]])
    [more appendFormat:@" %.2f", ((UIPinchGestureRecognizer *)g).scale];
  if (g.state == UIGestureRecognizerStateEnded && [g isKindOfClass:[UIRotationGestureRecognizer class]])
    [more appendFormat:@" %.2f", ((UIRotationGestureRecognizer *)g).rotation];
  event(@"%@ %@%@", g.name, stateName(g.state), more);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
  return _together;
}
- (void)gesturesScreen {
  Touched *taps = [self pad:@"taps" at:CGRectMake(0, 60, 190, 190) color:[UIColor yellowColor]];
  UITapGestureRecognizer *one = (id)[self add:[UITapGestureRecognizer class] to:taps name:@"single"];
  UITapGestureRecognizer *two = (id)[self add:[UITapGestureRecognizer class] to:taps name:@"double"];
  two.numberOfTapsRequired = 2;
  [one requireGestureRecognizerToFail:two];
  Touched *hold = [self pad:@"hold" at:CGRectMake(200, 60, 190, 190) color:[UIColor orangeColor]];
  [self add:[UILongPressGestureRecognizer class] to:hold name:@"long"];
  [self add:[UITapGestureRecognizer class] to:hold name:@"tap"];
  Touched *pan = [self pad:@"pan" at:CGRectMake(0, 260, 190, 190) color:[UIColor greenColor]];
  [self add:[UIPanGestureRecognizer class] to:pan name:@"pan"];
  Touched *swipe = [self pad:@"swipe" at:CGRectMake(200, 260, 190, 190) color:[UIColor cyanColor]];
  UISwipeGestureRecognizer *left = (id)[self add:[UISwipeGestureRecognizer class] to:swipe name:@"left"];
  left.direction = UISwipeGestureRecognizerDirectionLeft;
  [self add:[UISwipeGestureRecognizer class] to:swipe name:@"right"];
  Touched *pinch = [self pad:@"pinch" at:CGRectMake(0, 460, 390, 190) color:[UIColor magentaColor]];
  pinch.multipleTouchEnabled = YES;
  [self add:[UIPinchGestureRecognizer class] to:pinch name:@"pinch"];
  Touched *turn = [self pad:@"turn" at:CGRectMake(0, 660, 390, 190) color:[UIColor lightGrayColor]];
  turn.multipleTouchEnabled = YES;
  [self add:[UIRotationGestureRecognizer class] to:turn name:@"turn"];
}
- (void)nestedScreen {
  // A tap on the button inside a view that has a tap recognizer is the button's; next to it, the view's.
  UIView *card = [[UIView alloc] initWithFrame:CGRectMake(50, 100, 300, 300)];
  card.backgroundColor = [UIColor yellowColor];
  [self.view addSubview:card];
  [self add:[UITapGestureRecognizer class] to:card name:@"card"];
  [self button:@"Inside" at:CGRectMake(50, 50, 100, 50) in:card];
  UIControl *plain = [[UIControl alloc] initWithFrame:CGRectMake(200, 50, 80, 50)];
  plain.backgroundColor = [UIColor grayColor];
  [plain addTarget:self action:@selector(down:) forControlEvents:UIControlEventTouchDown];
  [plain addTarget:self action:@selector(upIn:) forControlEvents:UIControlEventTouchUpInside];
  [plain addTarget:self action:@selector(cancel:) forControlEvents:UIControlEventTouchCancel];
  [card addSubview:plain];
  UIView *both = [[UIView alloc] initWithFrame:CGRectMake(50, 450, 300, 300)];
  both.backgroundColor = [UIColor greenColor];
  [self.view addSubview:both];
  _together = YES;
  [self add:[UIPanGestureRecognizer class] to:both name:@"outer"];
  UIView *inner = [[UIView alloc] initWithFrame:CGRectMake(50, 50, 200, 200)];
  inner.backgroundColor = [UIColor redColor];
  [both addSubview:inner];
  [self add:[UIPanGestureRecognizer class] to:inner name:@"inner"];
}

// Every control in views that recognise taps, swipes and pans themselves.
- (void)defaultsScreen {
  UIView *card = [[UIView alloc] initWithFrame:CGRectMake(20, 80, 350, 400)];
  card.backgroundColor = [UIColor yellowColor];
  [self.view addSubview:card];
  [self add:[UITapGestureRecognizer class] to:card name:@"card"];
  [self add:[UISwipeGestureRecognizer class] to:card name:@"swipe"];
  UISegmentedControl *parts = [[UISegmentedControl alloc] initWithItems:@[ @"A", @"B" ]];
  UIPageControl *pages = [UIPageControl new];
  pages.numberOfPages = 3;
  UITextField *field = [UITextField new];
  [field addTarget:self action:@selector(editing:) forControlEvents:UIControlEventEditingDidBegin];
  UIView *all[] = {[UISwitch new], [UIStepper new], parts, pages, field, [UISlider new]};
  for (int i = 0; i < 6; i++) {
    all[i].frame = CGRectMake(20, 20 + i * 60, i == 1 ? 94 : 200, 40);
    if (all[i] != field)
      [(UIControl *)all[i] addTarget:self action:@selector(turned:) forControlEvents:UIControlEventValueChanged];
    [card addSubview:all[i]];
  }
  UIView *pan = [[UIView alloc] initWithFrame:CGRectMake(20, 500, 350, 200)];
  pan.backgroundColor = [UIColor greenColor];
  [self.view addSubview:pan];
  [self add:[UIPanGestureRecognizer class] to:pan name:@"pan"];
  UISwitch *other = [[UISwitch alloc] initWithFrame:CGRectMake(20, 20, 0, 0)];
  [other addTarget:self action:@selector(turned:) forControlEvents:UIControlEventValueChanged];
  [pan addSubview:other];
}
- (void)turned:(UIControl *)c { event(@"%@", [c class]); }
- (void)ownScreen {
  [self add:[Strokes class] to:[self pad:@"strokes" at:CGRectMake(0, 60, 190, 190) color:[UIColor yellowColor]]
         name:@"two strokes"];
  Touched *wait = [self pad:@"wait" at:CGRectMake(200, 60, 190, 190) color:[UIColor orangeColor]];
  [[self add:[UITapGestureRecognizer class] to:wait name:@"tap"]
      requireGestureRecognizerToFail:[self add:[Late class] to:wait name:@"late"]];
  Touched *watched = [self pad:@"watched" at:CGRectMake(0, 260, 190, 190) color:[UIColor greenColor]];
  UIGestureRecognizer *watcher = [self add:[Watcher class] to:watched name:@"watcher"];
  [self button:@"Under" at:CGRectMake(20, 20, 100, 50) in:watched];
  Touched *beside = [self pad:@"beside" at:CGRectMake(200, 260, 190, 190) color:[UIColor cyanColor]];
  [[self add:[UITapGestureRecognizer class] to:beside name:@"tap beside"] requireGestureRecognizerToFail:watcher];
  Touched *around = [self pad:@"around" at:CGRectMake(0, 460, 390, 190) color:[UIColor magentaColor]];
  [self add:[Strokes class] to:around name:@"two strokes around"];
  Touched *inner = [self pad:@"inner" at:CGRectMake(200, 0, 190, 190) color:[UIColor lightGrayColor]];
  [around addSubview:inner];
  [self add:[UITapGestureRecognizer class] to:inner name:@"tap inside"];
  Touched *both = [self pad:@"both" at:CGRectMake(0, 660, 390, 190) color:[UIColor yellowColor]];
  [[self add:[Delayed class] to:both name:@"delayed"]
      requireGestureRecognizerToFail:[self add:[Late class] to:both name:@"late"]];
}

// ---- Scrolling ----
- (UIScrollView *)scroller:(CGRect)frame content:(CGSize)size {
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:frame];
  s.contentSize = size;
  s.delegate = self;
  s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  s.backgroundColor = [UIColor lightGrayColor];
  [self.view addSubview:s];
  return s;
}
- (void)scrollScreen {
  UIScrollView *s = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393, 3000)];
  for (int i = 0; i < 30; i++)
    [self button:[NSString stringWithFormat:@"Row %d", i] at:CGRectMake(20, i * 100 + 20, 350, 60) in:s];
}
// Two timers that count only while a finger or its flick scrolls: one of the default mode, one of the common ones.
- (void)timersScreen {
  UIScrollView *s = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393, 3000)];
  __weak UIScrollView *scroll = s;
  static int counts[2];
  counts[0] = counts[1] = 0;
  for (int i = 0; i < 2; i++) {
    NSTimer *t = [NSTimer timerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *timer) {
      if (!scroll) [timer invalidate];
      else if (scroll.dragging || scroll.decelerating) counts[i]++;
      else if (!i && counts[1]) {
        event(@"while scrolling: default %d, common %@", counts[0], counts[1] > 5 ? @"yes" : @"no");
        counts[0] = counts[1] = 0;
      }
    }];
    [[NSRunLoop mainRunLoop] addTimer:t forMode:i ? NSRunLoopCommonModes : NSDefaultRunLoopMode];
  }
}
- (void)followedScreen {
  Followed *s = [[Followed alloc] initWithFrame:CGRectMake(0, 100, 393, 600)];
  s.contentSize = CGSizeMake(393, 3000);
  s.delegate = s;
  s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  [s addObserver:s forKeyPath:@"contentOffset" options:0 context:nil];
  [self.view addSubview:s];
}
- (void)endlessScreen {
  UIScrollView *s = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393, 4000)];
  s.contentOffset = CGPointMake(0, 1800);
  s.delegate = _helper = [Endless new];
}
- (void)endlessEarlyScreen {
  [self endlessScreen];
  ((Endless *)_helper).early = YES;
}
- (void)roomScreen {
  UIScrollView *s = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393, 3000)];
  s.delegate = _helper = [Room new];
}
// A refresh control that is only a subview, in a screen that has no table view controller: before iOS 10 there was no
// other way.
- (void)pulledScreen {
  UIScrollView *s = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393, 3000)];
  s.delegate = nil;
  UIRefreshControl *r = [UIRefreshControl new];
  [r addTarget:self action:@selector(refresh:) forControlEvents:UIControlEventValueChanged];
  [s addSubview:r];
}
- (void)refresh:(UIRefreshControl *)r {
  event(@"refreshes %d", r.refreshing);
  [r performSelector:@selector(endRefreshing) withObject:nil afterDelay:0.1];
}
- (void)pagesScreen {
  UIScrollView *s = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393 * 4, 600)];
  s.pagingEnabled = YES;
}
- (void)insideScreen {  // a wide one in the first of three pages
  UIScrollView *pages = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393 * 3, 600)],
               *s = [self scroller:CGRectMake(0, 100, 393, 400) content:CGSizeMake(600, 400)];
  pages.pagingEnabled = YES;
  s.backgroundColor = [UIColor cyanColor];
  [pages addSubview:s];
  _helper = s;
}
- (void)insideKeepsScreen {
  [self insideScreen];
  ((UIScrollView *)_helper).transfersHorizontalScrollingToParent = NO;
}
- (void)insideAloneScreen {
  [self insideScreen];
  ((UIScrollView *)((UIView *)_helper).superview).panGestureRecognizer.enabled = NO;
}
- (void)zoomScreen {
  UIScrollView *s = [self scroller:CGRectMake(0, 100, 393, 600) content:CGSizeMake(393, 600)];
  UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 393, 600)];
  page.backgroundColor = [UIColor cyanColor];
  page.tag = 1;
  [s addSubview:page];
  s.maximumZoomScale = 5;
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)s { return [s viewWithTag:1]; }
- (void)scrollViewWillBeginZooming:(UIScrollView *)s withView:(UIView *)v { event(@"willBeginZooming"); }
- (void)scrollViewDidEndZooming:(UIScrollView *)s withView:(UIView *)v atScale:(CGFloat)scale {
  event(@"didEndZooming %.2f", scale);
}
- (void)scrollViewDidScroll:(UIScrollView *)s {
  if (s.maximumZoomScale > 1) return;
  if (!s.dragging && !s.decelerating) event(@"scroll %d", (int)round(s.contentOffset.y));
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)s { event(@"willBeginDragging"); }
- (void)scrollViewWillEndDragging:(UIScrollView *)s withVelocity:(CGPoint)v targetContentOffset:(inout CGPoint *)to {
  event(@"willEndDragging moving=%d", v.x != 0 || v.y != 0);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)d { event(@"didEndDragging %d", d); }
- (void)scrollViewWillBeginDecelerating:(UIScrollView *)s { event(@"willBeginDecelerating"); }
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s {
  event(@"didEndDecelerating");
  event(@"at %d,%d", (int)round(s.contentOffset.x), (int)round(s.contentOffset.y));
}

- (void)spinnerScreen {
  UIActivityIndicatorView *v =
      [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
  v.center = CGPointMake(110, 110);
  [self.view addSubview:v];
  [v startAnimating];
  UIButton *b = [self button:@"Move" at:CGRectMake(50, 300, 100, 50) in:self.view];
  [b addTarget:self action:@selector(move:) forControlEvents:UIControlEventTouchUpInside];
  [b removeTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
}
- (void)move:(UIButton *)b {
  event(@"animating");
  NSDate *began = [NSDate date];
  [UIView animateWithDuration:1 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
    b.superview.subviews.firstObject.alpha = 1.5 - b.superview.subviews.firstObject.alpha;
  } completion:^(BOOL f) { event(@"moved %.2f", -began.timeIntervalSinceNow); }];
}

// ---- Keys ----
- (void)keysScreen {
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(20, 100, 350, 40)];
  f.placeholder = @"Name";
  f.borderStyle = UITextBorderStyleRoundedRect;
  [f addTarget:self action:@selector(edited:) forControlEvents:UIControlEventEditingChanged];
  [f addTarget:self action:@selector(editing:) forControlEvents:UIControlEventEditingDidBegin];
  [f addTarget:self action:@selector(done:) forControlEvents:UIControlEventEditingDidEnd];
  [self.view addSubview:f];

  // A shared input view and separate accessible editors. Reproduce the observed trait combinations
  // without relying on the widget names, labels or implementation classes of any particular app.
  UIView *group = [[UIView alloc] initWithFrame:CGRectMake(10, 250, 320, 120)];
  NSMutableArray *fields = [NSMutableArray array];
  for (NSNumber *traits in @[ @0x800000240000ULL, @0x800000040000ULL, @0x240000, @0x800000200000ULL ]) {
    UIAccessibilityElement *e = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:group];
    e.isAccessibilityElement = YES;
    e.accessibilityIdentifier = [NSString stringWithFormat:@"virtual-%lu", (unsigned long)fields.count];
    e.accessibilityFrame = CGRectMake(10, 250 + fields.count * 30, 320, 30);
    e.accessibilityTraits = traits.unsignedLongLongValue;
    [fields addObject:e];
  }
  group.accessibilityElements = fields;
  [self.view addSubview:group];
}
- (void)edited:(UITextField *)f { event(@"field %@", f.text); }
- (void)editing:(UITextField *)f { event(@"field editing"); }
- (void)done:(UITextField *)f { event(@"field done"); }
- (NSArray<UIKeyCommand *> *)keyCommands {
  if (![_name isEqualToString:@"keys"]) return nil;
  UIKeyCommand *down = [UIKeyCommand keyCommandWithInput:UIKeyInputDownArrow modifierFlags:0
                                                  action:@selector(command:)];
  down.wantsPriorityOverSystemBehavior = YES;
  return @[ [UIKeyCommand keyCommandWithInput:UIKeyInputUpArrow modifierFlags:0 action:@selector(command:)], down,
            [UIKeyCommand keyCommandWithInput:@"n" modifierFlags:UIKeyModifierCommand action:@selector(command:)] ];
}
- (void)command:(UIKeyCommand *)c {
  event(@"command %@", [c.input isEqualToString:UIKeyInputUpArrow]     ? @"up"
                       : [c.input isEqualToString:UIKeyInputDownArrow] ? @"down"
                                                                       : @"new");
}
- (void)press:(NSSet<UIPress *> *)presses phase:(NSString *)phase {
  UIKey *k = presses.anyObject.key;
  NSString *name = [k.characters isEqualToString:@" "] ? @"space" : k.characters;
  event(@"press %@ %ld %@", name, (long)k.keyCode, phase);
}
- (void)pressesBegan:(NSSet<UIPress *> *)p withEvent:(UIPressesEvent *)e {
  if (![self typing]) [self press:p phase:@"began"];
}
- (void)pressesEnded:(NSSet<UIPress *> *)p withEvent:(UIPressesEvent *)e {
  if (![self typing]) [self press:p phase:@"ended"];
}
- (BOOL)typing {
  for (UIView *v in self.view.subviews)
    if (v.isFirstResponder) return YES;
  return NO;
}

// ---- Turning ----
- (void)turnScreen {
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(60, 80, 300, 40)];
  l.text = @"Turn me";
  [self.view addSubview:l];
}
- (void)traitCollectionDidChange:(UITraitCollection *)old {
  [super traitCollectionDidChange:old];
  if (old && old.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
    event(@"style %ld", (long)self.traitCollection.userInterfaceStyle);
    dispatch_async(dispatch_get_main_queue(), ^{  // when no view is asked for anything
      event(@"style %ld later", (long)[UITraitCollection currentTraitCollection].userInterfaceStyle);
    });
  }
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  if (![_name isEqualToString:@"turn"]) return;
  CGSize s = self.view.bounds.size;
  UIEdgeInsets i = self.view.safeAreaInsets;
  event(@"size %dx%d safe %d,%d,%d,%d", (int)s.width, (int)s.height, (int)i.top, (int)i.left, (int)i.bottom,
        (int)i.right);
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  if ([_name isEqualToString:@"turn"]) {
    event(@"will %dx%d from %d", (int)size.width, (int)size.height, (int)self.view.bounds.size.width);
    [c animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
      event(@"alongside %d", (int)self.view.bounds.size.width);
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) { event(@"done %d", context.isCancelled); }];
  }
  [super viewWillTransitionToSize:size withTransitionCoordinator:c];
}
- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)to duration:(NSTimeInterval)duration {
  if ([_name isEqualToString:@"turn"]) event(@"willRotate %ld", (long)to);
  [super willRotateToInterfaceOrientation:to duration:duration];
}
- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)from {
  if ([_name isEqualToString:@"turn"]) event(@"didRotate %ld", (long)from);
}
@end

// Moves a view as many apps do: the translation starts again at 0 after each step, and the velocity decides at the end.
@interface Thrown : UIViewController
@end
@implementation Thrown {
  UIPanGestureRecognizer *_pan;
  NSMutableArray *_states;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  UIView *card = [[UIView alloc] initWithFrame:CGRectMake(50, 300, 100, 100)];
  card.backgroundColor = UIColor.redColor;
  [self.view addSubview:card];
  _states = [NSMutableArray array];
  _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moved:)];
  [card addGestureRecognizer:_pan];
  [_pan addObserver:self forKeyPath:@"state" options:NSKeyValueObservingOptionNew context:NULL];
}
- (void)dealloc { [_pan removeObserver:self forKeyPath:@"state"]; }
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  NSNumber *state = change[NSKeyValueChangeNewKey];
  if (![_states.lastObject isEqual:state] && _pan.state == state.integerValue) [_states addObject:state];
}
- (void)moved:(UIPanGestureRecognizer *)pan {
  CGPoint by = [pan translationInView:self.view];
  pan.view.center = CGPointMake(pan.view.center.x + by.x, pan.view.center.y + by.y);
  [pan setTranslation:CGPointZero inView:self.view];
  if (pan.state == UIGestureRecognizerStateChanged && pan.view.center.x > 350) pan.enabled = NO, pan.enabled = YES;
  if (pan.state == UIGestureRecognizerStateCancelled) event(@"cancelled, observed %@", _states.lastObject);
  if (pan.state != UIGestureRecognizerStateEnded) return;
  CGPoint v = [pan velocityInView:self.view];
  event(@"at %d, %s, observed %@", (int)pan.view.center.x, v.x > 100 && fabs(v.y) < 20 ? "fast" : "still",
        [_states componentsJoinedByString:@" "]);
  [_states removeAllObjects];
}
@end

// Which way the screen may be held is the word of the window's controller or of one that covers it all, not of their children.
@interface Wide : UIViewController
@end
@implementation Wide
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  [self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(away)]];
}
- (void)away { [self dismissViewControllerAnimated:YES completion:^{ event(@"wide is gone"); }]; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationLandscapeRight; }
@end
@interface Upright : UIViewController
@end
@implementation Upright {
  BOOL _free;
  UIWindow *_above;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  Wide *child = [Wide new];
  [self addChildViewController:child];
  child.view.frame = CGRectMake(0, 600, 100, 100);
  [self.view addSubview:child.view];
  [child didMoveToParentViewController:self];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(held) name:UIDeviceOrientationDidChangeNotification
                                           object:nil];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  event(@"upright %dx%d", (int)self.view.bounds.size.width, (int)self.view.bounds.size.height);
}
- (void)held { event(@"held %ld", (long)UIDevice.currentDevice.orientation); }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
  double y = [touches.anyObject locationInView:nil].y;
  if (y < 200) {
    Wide *wide = [Wide new];
    wide.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:wide animated:YES completion:nil];
  } else if (y < 300) {  // a player's button for the whole screen, before iOS 16
    _free = YES;
    [UIDevice.currentDevice setValue:@(UIInterfaceOrientationLandscapeRight) forKey:@"orientation"];
    [UIViewController attemptRotationToDeviceOrientation];
  } else if (y < 600) {
    _free = NO;
    [self setNeedsUpdateOfSupportedInterfaceOrientations];
  } else {  // a window over the app's own, whose controller would allow all
    _above = [[UIWindow alloc] initWithFrame:CGRectMake(200, 400, 100, 100)];
    _above.windowLevel = UIWindowLevelAlert;
    _above.rootViewController = [UIViewController new];
    [_above makeKeyAndVisible];
  }
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return _free ? UIInterfaceOrientationMaskAllButUpsideDown : UIInterfaceOrientationMaskPortrait;
}
@end

UIViewController *screenNamed(NSString *name) {
  if ([name isEqualToString:@"upright"]) return [Upright new];
  if ([name isEqualToString:@"wide"]) return [Wide new];
  if ([name isEqualToString:@"thrown"]) return [Thrown new];
  Screen *s = [Screen new];
  s.name = name;
  return s;
}
