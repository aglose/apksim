#import "VC_Private.h"

UIPageViewControllerOptionsKey const UIPageViewControllerOptionSpineLocationKey =
                                         @"UIPageViewControllerOptionSpineLocationKey",
                                     UIPageViewControllerOptionInterPageSpacingKey =
                                         @"UIPageViewControllerOptionInterPageSpacingKey";

// Three places in a paging scroll view, the current page in the middle; after a move the pages are put back around it.
@interface ApxPageScroller : NSObject <UIScrollViewDelegate>
@property(nonatomic, weak) UIPageViewController *owner;
@end

@interface UIPageViewController ()
- (void)_apxScrolledTo:(double)pages;
- (void)_apxSettled;
- (BOOL)_apxTurned;
@end
@implementation ApxPageScroller
- (void)scrollViewDidScroll:(UIScrollView *)s {
  UIPageViewController *p = _owner;
  double at = p.navigationOrientation == UIPageViewControllerNavigationOrientationVertical
                  ? s.contentOffset.y / MAX(1, s.bounds.size.height)
                  : s.contentOffset.x / MAX(1, s.bounds.size.width);
  if (s.dragging || s.decelerating) [p _apxScrolledTo:[p _apxTurned] ? 1 - at : at - 1];
}
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)more {
  if (!more) [_owner _apxSettled];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s { [_owner _apxSettled]; }
@end

@implementation UIPageViewController {
  ApxPageScroller *_scroller;
  UIScrollView *_scroll;
  UIPageControl *_dots;
  NSInteger _dot;  // the page they showed before a tap, which moves them on by itself
  UIViewController *_now, *_before, *_after, *_coming;
  ApxTransition *_move;
  BOOL _askedAround;
  int _changing;
  UIViewController *_next;  // the page that was set while _changing, and what sets it
  void (^_later)(void);
  double _gap;
  ApxBook *_book;  // with the style of a page curl: the pages are its business
  BOOL _asksSpine;
}
- (instancetype)initWithTransitionStyle:(UIPageViewControllerTransitionStyle)style
                  navigationOrientation:(UIPageViewControllerNavigationOrientation)orientation
                                options:(NSDictionary *)options {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _transitionStyle = style;
    _navigationOrientation = orientation;
    _gap = [options[UIPageViewControllerOptionInterPageSpacingKey] doubleValue];
    [self _apxStart:[options[UIPageViewControllerOptionSpineLocationKey] integerValue]];
  }
  return self;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  return [self initWithTransitionStyle:UIPageViewControllerTransitionStylePageCurl
                 navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal options:nil];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _transitionStyle = [c decodeIntegerForKey:@"UITransitionStyle"];
    _navigationOrientation = [c decodeIntegerForKey:@"UINavigationOrientation"];
    [self _apxStart:0];
  }
  return self;
}
- (void)_apxStart:(NSInteger)spine {
  if (_transitionStyle == UIPageViewControllerTransitionStylePageCurl) {
    if (spine < 0 || spine > UIPageViewControllerSpineLocationMax) spine = 0;
    _book = [[ApxBook alloc] initWithOwner:self spine:spine];
    _doubleSided = spine == UIPageViewControllerSpineLocationMid;
    return;
  }
  _scroller = [[ApxPageScroller alloc] init];
  _scroller.owner = self;
}
- (void)loadView {
  ApxContainerView *v = [[ApxContainerView alloc] initWithFrame:UIScreen.mainScreen.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  if (_book) {
    [v addSubview:_book.room];
    self.view = v;
    return;
  }
  _scroll = [[UIScrollView alloc] initWithFrame:v.bounds];
  _scroll.pagingEnabled = YES;
  _scroll.showsHorizontalScrollIndicator = _scroll.showsVerticalScrollIndicator = NO;
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _scroll.delegate = _scroller;
  _scroll.scrollsToTop = NO;
  _scroll.bounces = YES;
  [v addSubview:_scroll];
  self.view = v;
}
- (NSArray<UIGestureRecognizer *> *)gestureRecognizers {
  [self loadViewIfNeeded];
  return _book ? _book.gestures : @[ _scroll.panGestureRecognizer ];
}
- (UIPageViewControllerSpineLocation)spineLocation { return _book ? _book.spine : UIPageViewControllerSpineLocationNone; }
- (void)setDoubleSided:(BOOL)on {
  if (!on && self.spineLocation == UIPageViewControllerSpineLocationMid && !_asksSpine)
    [NSException raise:NSInvalidArgumentException format:@"doubleSided must be YES when the spine is in the middle"];
  _doubleSided = on;
}
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  [super viewWillTransitionToSize:size withTransitionCoordinator:c];
  id<UIPageViewControllerDelegate> d = _delegate;
  UIInterfaceOrientation to = [(id)c isKindOfClass:[ApxTransition class]] ? ((ApxTransition *)c).turnsTo : UIInterfaceOrientationUnknown;
  if (!_book || !to || ![d respondsToSelector:@selector(pageViewController:spineLocationForInterfaceOrientation:)]) return;
  _asksSpine = YES;  // the app sets the pages for the new spine meanwhile
  UIPageViewControllerSpineLocation spine = [d pageViewController:self spineLocationForInterfaceOrientation:to];
  _asksSpine = NO;
  if (spine == UIPageViewControllerSpineLocationMid) _doubleSided = YES;
  _book.spine = spine;
  _book.given = nil;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  id<UIPageViewControllerDelegate> d = _delegate;
  return [d respondsToSelector:@selector(pageViewControllerSupportedInterfaceOrientations:)]
             ? [d pageViewControllerSupportedInterfaceOrientations:self] : [super supportedInterfaceOrientations];
}
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation {
  id<UIPageViewControllerDelegate> d = _delegate;
  return [d respondsToSelector:@selector(pageViewControllerPreferredInterfaceOrientationForPresentation:)]
             ? [d pageViewControllerPreferredInterfaceOrientationForPresentation:self] : [super preferredInterfaceOrientationForPresentation];
}
- (NSArray<UIViewController *> *)viewControllers {
  if (_book) return _book.pages;
  UIViewController *vc = _next ?: _now;
  return vc ? @[ vc ] : @[];
}
- (void)setDataSource:(id<UIPageViewControllerDataSource>)source {
  _dataSource = source;
  _askedAround = NO;
  _before = _after = nil;
  [_view setNeedsLayout];
  [self _apxAskForDots];
}
- (BOOL)_apxHasDots {
  id<UIPageViewControllerDataSource> d = _dataSource;
  return _transitionStyle == UIPageViewControllerTransitionStyleScroll &&
         _navigationOrientation == UIPageViewControllerNavigationOrientationHorizontal &&
         [d respondsToSelector:@selector(presentationCountForPageViewController:)] &&
         [d respondsToSelector:@selector(presentationIndexForPageViewController:)];
}
// The data source says how many dots there are and which one is on when the app sets the page. What the user does moves
// them on without it.
- (void)_apxAskForDots {
  if (!_dots || ![self _apxHasDots]) return;
  _dots.numberOfPages = [_dataSource presentationCountForPageViewController:self];
  _dots.currentPage = [_dataSource presentationIndexForPageViewController:self];
  _dot = _dots.currentPage;
}

- (void)setViewControllers:(NSArray<UIViewController *> *)controllers
                 direction:(UIPageViewControllerNavigationDirection)direction
                  animated:(BOOL)animated
                completion:(void (^)(BOOL))completion {
  BOOL middle = self.spineLocation == UIPageViewControllerSpineLocationMid;
  NSUInteger least = middle && !_asksSpine ? 2 : 1, most = _book && (_doubleSided || _asksSpine) ? 2 : 1;
  if (controllers.count < least || controllers.count > most)
    [NSException
         raise:NSInvalidArgumentException
        format:@"The number of view controllers provided (%lu) doesn't match the number required (%lu) for the requested "
               @"transition",
               (unsigned long)controllers.count, (unsigned long)most];
  if (_asksSpine) _book.given = controllers;
  if (_book)
    return [_book setPages:controllers forward:direction == UIPageViewControllerNavigationDirectionForward animated:animated && !_asksSpine
                completion:completion];
  [self _apxSet:controllers[0] direction:direction animated:animated completion:completion];
}
// Between _changing++ and _apxChanged pages hear that they come and go. If the app sets another one right then, that
// waits until this change is done.
- (void)_apxChanged {
  if (--_changing || !_later) return;
  void (^later)(void) = _later;
  _later = nil, _next = nil;
  later();
}
- (void)_apxSet:(UIViewController *)to direction:(UIPageViewControllerNavigationDirection)direction
       animated:(BOOL)animated completion:(void (^)(BOOL))completion {
  if (_changing) {
    void (^before)(void) = _later, (^later)(void) = ^{
      if (before) before();
      [self _apxSet:to direction:direction animated:animated completion:completion];
    };
    _next = to;
    _later = later;
    return;
  }
  _changing++;
  if (_coming) [self _apxSettled];
  [self _apxGo:to direction:direction animated:animated completion:completion];
  // Under a finger the page is alone until that lets go: the layout, which asks for its neighbours, waits too.
  if (_scroll.dragging) [self _apxCentre];
  [self _apxAskForDots];
  [self _apxChanged];
}
- (void)_apxGo:(UIViewController *)to direction:(UIPageViewControllerNavigationDirection)direction
      animated:(BOOL)animated completion:(void (^)(BOOL))completion {
  UIViewController *from = _now;
  _askedAround = NO;
  _before = _after = nil;
  if (to == from) {
    [_view setNeedsLayout];  // which asks for its neighbours again: how an app says that they have changed
    if (completion) completion(YES);
    return;
  }
  [_move finishNow];
  [self loadViewIfNeeded];
  [self addChildViewController:to];
  _now = to;
  BOOL seen = _appearance == ApxAppeared && from && !apx_vc_is_given_away(from, self) && _view.window;
  if (!seen) {
    apx_vc_show(to, self, _scroll, [self _apxPlace:1]);
    [to didMoveToParentViewController:self];
    [self _apxLeave:from];
    [_view setNeedsLayout];
    if (completion) completion(YES);
    return;
  }
  from->_managed = to->_managed = YES;
  [to loadViewIfNeeded];
  apx_vc_place(to, [self _apxPlace:1]);
  apx_vc_begin(from, NO, animated);
  if (!apx_vc_is_covered(to)) apx_vc_begin(to, YES, animated);
  BOOL forward = direction == UIPageViewControllerNavigationDirectionForward;
  UIView *a = apx_vc_gather(from), *b = apx_vc_gather(to);
  apx_vc_place(to, [self _apxPlace:1]);
  [_scroll addSubview:b];
  ApxTransition *t = _move = [[ApxTransition alloc] init];
  t.from = from, t.to = to, t.fromView = a, t.toView = b;
  t.container = _scroll;
  t.animates = animated;
  t.duration = 0.3;
  t.before = ^{ b.frame = [self _apxPlace:forward ? 2 : 0]; };
  t.animations = ^{
    b.frame = [self _apxPlace:1];
    a.frame = [self _apxPlace:forward ? 0 : 2];
  };
  t.finished = ^(BOOL done) {
    self->_changing++;
    self->_move = nil;
    apx_vc_take_out(from, self, NO, NO);
    apx_vc_end(from);
    apx_vc_arrive(to);
    apx_vc_release(from), apx_vc_release(to);
    [to didMoveToParentViewController:self];
    [self _apxLeave:from];
    [self->_view setNeedsLayout];
    if (completion) completion(YES);
    [self _apxChanged];
  };
  [t run];
}
- (BOOL)_apxPlacesChildren { return YES; }
- (void)_apxLeave:(UIViewController *)vc {
  if (!vc || vc == _now || apx_vc_is_elsewhere(vc, self)) return;
  BOOL child = vc->_parent == self;  // the app may have taken it off, and left its view here
  if (child) [vc willMoveToParentViewController:nil];
  apx_vc_take_out(vc, self, NO, NO);
  if (child) [vc removeFromParentViewController];
}
// UNDOCUMENTED: from right to left the next page is on the left, as the next column of a collection view is.
- (BOOL)_apxTurned {
  return _navigationOrientation == UIPageViewControllerNavigationOrientationHorizontal && apx_right_to_left(_view);
}
- (CGRect)_apxPlace:(int)slot {
  if ([self _apxTurned]) slot = 2 - slot;
  CGSize page = _scroll.bounds.size;
  if (_navigationOrientation == UIPageViewControllerNavigationOrientationVertical)
    return CGRectMake(0, slot * page.height + _gap / 2, page.width, page.height - _gap);
  return CGRectMake(slot * page.width + _gap / 2, 0, page.width - _gap, page.height);
}
- (void)_apxAskAround {
  if (_askedAround || !_now) return;
  _askedAround = YES;
  id<UIPageViewControllerDataSource> d = _dataSource;
  _before = d ? [d pageViewController:self viewControllerBeforeViewController:_now] : nil;
  _after = d ? [d pageViewController:self viewControllerAfterViewController:_now] : nil;
}

- (void)_apxLayoutContainer {
  CGRect b = _view.bounds;
  if (_book) {
    _book.room.frame = b;
    return [_book layout];
  }
  BOOL vertical = _navigationOrientation == UIPageViewControllerNavigationOrientationVertical;
  double below = 0;
  if ([self _apxHasDots]) {
    if (!_dots) {
      _dots = [[UIPageControl alloc] initWithFrame:CGRectZero];
      [_dots addTarget:self action:@selector(_apxDotsChanged) forControlEvents:UIControlEventValueChanged];
      [self _apxAskForDots];
      [_view addSubview:_dots];
    }
    below = 37 + _view.safeAreaInsets.bottom;
    _dots.frame = CGRectMake(0, b.size.height - below, b.size.width, 37);
  } else {
    [_dots removeFromSuperview];
    _dots = nil;
  }
  if (_coming || _scroll.dragging) return;
  CGRect f = CGRectMake(-(vertical ? 0 : _gap / 2), -(vertical ? _gap / 2 : 0), b.size.width + (vertical ? 0 : _gap),
                        b.size.height - below + (vertical ? _gap : 0));
  if (!CGRectEqualToRect(_scroll.frame, f)) _scroll.frame = f;
  [self _apxAskAround];
  [self _apxCentre];
}
- (void)_apxCentre {
  CGSize page = _scroll.bounds.size;
  BOOL vertical = _navigationOrientation == UIPageViewControllerNavigationOrientationVertical;
  double one = vertical ? page.height : page.width;
  // Without a page on a side the scroll view ends there, and bounces.
  _scroll.contentSize = vertical ? CGSizeMake(page.width, one * 3) : CGSizeMake(one * 3, page.height);
  BOOL turned = [self _apxTurned];
  double start = (turned ? _after : _before) ? 0 : -one, end = (turned ? _before : _after) ? 0 : -one;
  _scroll.contentInset = vertical ? UIEdgeInsetsMake(start, 0, end, 0) : UIEdgeInsetsMake(0, start, 0, end);
  [_scroll setContentOffset:vertical ? CGPointMake(0, one) : CGPointMake(one, 0) animated:NO];  // which also stops it
  _scroll.scrollEnabled = _dataSource != nil;
  if (_now && !_move) apx_vc_show(_now, self, _scroll, [self _apxPlace:1]);
}

// ---- Under the finger ----

- (void)_apxScrolledTo:(double)pages {
  if (_move || fabs(pages) < 0.001) return;
  UIViewController *to = pages > 0 ? _after : _before;
  if (!to || to == _coming) return;
  if (_coming) {
    [self _apxCancelComing];
    if (to != (pages > 0 ? _after : _before)) return;  // a page was set
  }
  _coming = to;
  id<UIPageViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(pageViewController:willTransitionToViewControllers:)])
    [d pageViewController:self willTransitionToViewControllers:@[ to ]];
  if (_coming != to) return;  // the app has set a page, perhaps the same one again to forbid the move
  _changing++;
  [self addChildViewController:to];
  _now->_managed = to->_managed = YES;
  apx_vc_begin(_now, NO, YES);
  if (!apx_vc_is_covered(to)) apx_vc_begin(to, YES, YES);
  [to loadViewIfNeeded];
  UIView *all = apx_vc_gather(to);
  apx_vc_place(to, [self _apxPlace:pages > 0 ? 2 : 0]);
  [_scroll addSubview:all];
  [self _apxChanged];
}
- (void)_apxCancelComing {
  UIViewController *to = _coming;
  _coming = nil;
  if (to->_parent != self) return;  // only the delegate has heard of it, and does not want it
  _changing++;
  apx_vc_begin(to, NO, YES);
  if (!apx_vc_is_covered(_now)) apx_vc_begin(_now, YES, YES);
  apx_vc_take_out(to, self, NO, NO);
  apx_vc_end(to);
  apx_vc_arrive(_now);
  apx_vc_release(_now), apx_vc_release(to);
  [to willMoveToParentViewController:nil];
  [to removeFromParentViewController];
  [self _apxChanged];
}
- (void)_apxSettled {
  UIViewController *to = _coming, *from = _now;
  if (!to) {  // the finger went on after a page was set
    [self _apxAskAround];
    [self _apxCentre];
    return;
  }
  _changing++;
  BOOL vertical = _navigationOrientation == UIPageViewControllerNavigationOrientationVertical;
  double at = vertical ? _scroll.contentOffset.y / MAX(1, _scroll.bounds.size.height)
                       : _scroll.contentOffset.x / MAX(1, _scroll.bounds.size.width);
  BOOL moved = to->_parent == self && fabs(at - 1) > 0.5;
  if (moved) {
    _coming = nil;
    _now = to;
    BOOL forward = (at > 1) != [self _apxTurned];
    apx_vc_take_out(from, self, NO, NO);
    apx_vc_end(from);
    apx_vc_arrive(to);
    apx_vc_release(from), apx_vc_release(to);
    [to didMoveToParentViewController:self];
    [self _apxLeave:from];
    _askedAround = NO;
    _dot = _dots.currentPage += forward ? 1 : -1;
  } else {
    [self _apxCancelComing];
  }
  [self _apxAskAround];
  [self _apxCentre];
  id<UIPageViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(pageViewController:
                                      didFinishAnimating:previousViewControllers:transitionCompleted:)])
    [d pageViewController:self didFinishAnimating:YES previousViewControllers:@[ from ] transitionCompleted:moved];
  [self _apxChanged];
}
- (void)_apxDotsChanged {
  NSInteger step = _dots.currentPage - _dot;
  _dots.currentPage = _dot;
  _changing++;
  if (_coming) [self _apxSettled];
  [self _apxAskAround];
  UIViewController *to = step > 0 ? _after : step < 0 ? _before : nil;
  if (to) {
    _dot = _dots.currentPage += step > 0 ? 1 : -1;
    [self _apxGo:to direction:step < 0 animated:YES completion:nil];
  }
  [self _apxChanged];
}
- (UIViewController *)_apxTopChild { return _book ? _book.pages.firstObject : _now; }
- (void)_apxPrepareToAppear {
  if (_book) [_book layout];
  if (_now) apx_vc_show(_now, self, _scroll, [self _apxPlace:1]);
}
@end
