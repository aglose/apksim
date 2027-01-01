// Pages that turn about a spine: UIPageViewController with the style of a page curl, and the modal transition of a partial curl.
// The page is a picture that folds over (drawCurl in QuartzCore/CARenderer.m), above the views that are there afterwards.
// UNDOCUMENTED: how long a page takes, how far a finger has to draw it, and where a tap turns it.
#import "VC_Private.h"
#import "UIKitCore_Private.h"

static const double kSeconds = 0.6;

@interface ApxPageTurn : NSObject <UIViewControllerAnimatedTransitioning> {
 @public
  ApxCurl curl;
  UIView *(^back)(void);  // of the page that turns
  void (^change)(void);
}
@end
@implementation ApxPageTurn
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)c { return kSeconds; }
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)c {
  UIView *room = c.containerView;
  id was = (__bridge_transfer id)ApxViewPicture(room), behind = nil;
  UIView *b = back ? back() : nil;
  if (b) {
    UIView *place = b.superview;
    [UIView performWithoutAnimation:^{
      [room insertSubview:b atIndex:0];
      b.frame = room.bounds;
      [b layoutIfNeeded];
    }];
    behind = (__bridge_transfer id)ApxViewPicture(b);
    if (place) [place addSubview:b];
    else [b removeFromSuperview];
  }
  [UIView performWithoutAnimation:change];
  ApxViewCurl(room, was, curl, behind, 0, 1, kSeconds,
              [CAMediaTimingFunction functionWithName:c.interactive ? kCAMediaTimingFunctionLinear : kCAMediaTimingFunctionEaseInEaseOut],
              ^(BOOL finished) { [c completeTransition:!c.transitionWasCancelled]; });
}
@end

@implementation ApxBook {
  __weak UIPageViewController *_owner;
  UIView *_room;
  NSArray<UIViewController *> *_shown;  // one, or two about a spine in the middle
  ApxTransition *_move;
  UIPercentDrivenInteractiveTransition *_hand;
  NSArray<UIViewController *> *_coming;  // what the gesture that begins turns to
  UIViewController *_behind;
  BOOL _forward, _fetched;
  int _changing;
  NSArray<UIViewController *> *_next;  // set while pages hear that they come and go: it waits for the end of that
  void (^_later)(void);
  UIPanGestureRecognizer *_pan;
  UITapGestureRecognizer *_tap;
}
- (instancetype)initWithOwner:(UIPageViewController *)owner spine:(UIPageViewControllerSpineLocation)spine {
  if ((self = [super init])) {
    _owner = owner;
    _spine = spine ?: UIPageViewControllerSpineLocationMin;
    _shown = @[];
    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPanned)];
    _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTapped)];
    _pan.maximumNumberOfTouches = 1;
    _pan.delegate = _tap.delegate = self;
  }
  return self;
}
- (NSArray<UIGestureRecognizer *> *)gestures { return @[ _pan, _tap ]; }
- (NSArray<UIViewController *> *)pages { return _next ?: _shown; }
- (UIView *)room {
  if (!_room) {
    _room = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    _room.clipsToBounds = YES;
    [_room addGestureRecognizer:_pan];
    [_room addGestureRecognizer:_tap];
  }
  return _room;
}
- (BOOL)_apxDown { return _owner.navigationOrientation == UIPageViewControllerNavigationOrientationVertical; }
- (BOOL)_apxMiddle { return _spine == UIPageViewControllerSpineLocationMid; }
- (CGRect)_apxPlace:(NSUInteger)i {
  CGRect b = _room.bounds, a = b;
  if (!self._apxMiddle) return b;
  CGRectDivide(b, &a, &b, (self._apxDown ? b.size.height : b.size.width) / 2, self._apxDown ? CGRectMinYEdge : CGRectMinXEdge);
  return i ? b : a;
}
- (void)layout {
  if (_move) return;
  [_shown enumerateObjectsUsingBlock:^(UIViewController *vc, NSUInteger i, BOOL *stop) {
    apx_vc_show(vc, self->_owner, self.room, [self _apxPlace:i]);
  }];
}

// ---- Which pages ----

- (void)setSpine:(UIPageViewControllerSpineLocation)spine {
  if (!spine || spine == _spine) return;
  _spine = spine;
  [_move finishNow];
  NSArray *pages = self._apxMiddle && self.given.count == 2 && [_shown isEqual:@[ self.given[0] ]] ? self.given : _shown;
  if (self._apxMiddle && pages.count == 1) {  // the app has not set the second one
    UIViewController *second = [_owner.dataSource pageViewController:_owner viewControllerAfterViewController:pages[0]];
    if (second) pages = @[ pages[0], second ];
  } else if (!self._apxMiddle && pages.count > 1) {
    pages = @[ pages[0] ];
  }
  [self _apxGo:pages behind:nil forward:YES hand:nil animated:NO completion:nil];
  [_owner.viewIfLoaded setNeedsLayout];
}
- (void)setPages:(NSArray<UIViewController *> *)given forward:(BOOL)forward animated:(BOOL)animated completion:(void (^)(BOOL))completion {
  if (_changing) {
    void (^before)(void) = _later;
    _next = given;
    _later = ^{
      if (before) before();
      [self setPages:given forward:forward animated:animated completion:completion];
    };
    return;
  }
  UIViewController *behind = !self._apxMiddle && _owner.doubleSided && given.count > 1 ? given[1] : nil;
  [self _apxGo:self._apxMiddle ? given : @[ given[0] ] behind:behind forward:forward hand:nil animated:animated completion:completion];
}
- (void)_apxChanged {
  if (--_changing || !_later) return;
  void (^later)(void) = _later;
  _later = nil, _next = nil;
  later();
}
// The pages that follow or go before those that are there, or nil when there are not enough.
- (NSArray<UIViewController *> *)_apxFetch:(BOOL)forward behind:(UIViewController **)behind {
  UIPageViewController *p = _owner;
  id<UIPageViewControllerDataSource> d = p.dataSource;
  UIViewController *(^next)(UIViewController *) = ^UIViewController *(UIViewController *vc) {
    if (!vc) return nil;
    return forward ? [d pageViewController:p viewControllerAfterViewController:vc] : [d pageViewController:p viewControllerBeforeViewController:vc];
  };
  UIViewController *one = next(forward ? _shown.lastObject : _shown.firstObject);
  if (!self._apxMiddle && !p.doubleSided) return one ? @[ one ] : nil;
  UIViewController *two = next(one);
  if (!two) return nil;
  if (self._apxMiddle) return forward ? @[ one, two ] : @[ two, one ];
  *behind = one;
  return @[ two ];
}

// ---- Turning ----

- (ApxCurl)_apxCurl:(BOOL)forward {
  BOOL down = self._apxDown, middle = self._apxMiddle, far = _spine == UIPageViewControllerSpineLocationMax;
  if (middle) far = !forward;  // the page on the left goes back over the one on the right
  return (ApxCurl){.on = YES, .comes = !middle && !forward, .middle = middle,
                   .spine = down ? (far ? CGRectMaxYEdge : CGRectMinYEdge) : (far ? CGRectMaxXEdge : CGRectMinXEdge)};
}
- (void)_apxLeave:(UIViewController *)vc {
  UIPageViewController *p = _owner;
  if ([_shown containsObject:vc] || apx_vc_is_elsewhere(vc, p)) return;
  BOOL child = vc->_parent == p;
  if (child) [vc willMoveToParentViewController:nil];
  apx_vc_take_out(vc, p, NO, NO);
  if (child) [vc removeFromParentViewController];
}
static NSArray<UIViewController *> *without(NSArray *a, NSArray *b) {
  return [a filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id vc, NSDictionary *x) { return ![b containsObject:vc]; }]];
}
- (void)_apxGo:(NSArray<UIViewController *> *)to behind:(UIViewController *)behind forward:(BOOL)forward
          hand:(UIPercentDrivenInteractiveTransition *)hand animated:(BOOL)animated completion:(void (^)(BOOL))completion {
  UIPageViewController *p = _owner;
  if (_move) [_move finishNow];
  if ([to isEqual:_shown]) {
    if (completion) completion(YES);
    return;
  }
  _changing++;
  NSArray<UIViewController *> *from = _shown, *leave = without(from, to), *come = without(to, from);
  [p loadViewIfNeeded];
  for (UIViewController *vc in come) [p addChildViewController:vc];
  _shown = [to copy];
  if (p->_appearance != ApxAppeared || !leave.count || !come.count || !_room.window) {
    [self layout];
    for (UIViewController *vc in come) [vc didMoveToParentViewController:p];
    for (UIViewController *vc in leave) [self _apxLeave:vc];
    if (completion) completion(YES);
    return [self _apxChanged];
  }
  NSMutableArray<UIView *> *old = [NSMutableArray array], *new = [NSMutableArray array];
  for (UIViewController *vc in leave) {
    vc->_managed = YES;
    apx_vc_begin(vc, NO, animated);
  }
  for (UIViewController *vc in come) {
    vc->_managed = YES;
    [vc loadViewIfNeeded];
    if (!apx_vc_is_covered(vc)) apx_vc_begin(vc, YES, animated);
  }
  for (UIViewController *vc in leave) [old addObject:apx_vc_gather(vc)];
  for (UIViewController *vc in come) {
    [new addObject:apx_vc_gather(vc)];
    apx_vc_place(vc, [self _apxPlace:[to indexOfObject:vc]]);
  }
  ApxPageTurn *turn = [ApxPageTurn new];
  turn->curl = [self _apxCurl:forward];
  if (behind) turn->back = ^UIView *{ return behind.view; };
  UIView *room = _room;
  turn->change = ^{
    for (UIView *v in old) v.hidden = YES;
    for (UIView *v in new) if (v.superview != room) [room addSubview:v];
    [room layoutIfNeeded];
  };
  ApxTransition *t = _move = [[ApxTransition alloc] init];
  t.from = leave[0], t.to = come[0], t.fromView = old[0], t.toView = new[0];
  t.container = room;
  t.animates = animated;
  t.animator = turn;
  t.interactor = hand;
  t.animations = turn->change;
  t.finished = ^(BOOL done) {
    self->_changing++;
    self->_move = nil;
    [room.layer removeAnimationForKey:kCATransition];
    for (UIView *v in old) v.hidden = NO;
    NSArray<UIViewController *> *gone = done ? leave : come, *stay = done ? come : leave;
    if (!done) {
      self->_shown = from;
      for (UIViewController *vc in gone) apx_vc_begin(vc, NO, YES);
      for (UIViewController *vc in stay) if (!apx_vc_is_covered(vc)) apx_vc_begin(vc, YES, YES);
    }
    for (UIViewController *vc in gone) apx_vc_take_out(vc, p, NO, NO), apx_vc_end(vc);
    for (UIViewController *vc in stay) apx_vc_arrive(vc);
    for (UIViewController *vc in gone) apx_vc_release(vc);
    for (UIViewController *vc in stay) apx_vc_release(vc);
    if (done) for (UIViewController *vc in stay) [vc didMoveToParentViewController:p];
    for (UIViewController *vc in gone) [self _apxLeave:vc];
    [p.view setNeedsLayout];
    if (completion) completion(done);
    [self _apxChanged];
  };
  [t run];
  [self _apxChanged];
}

// ---- Under a finger ----

// Along the way of the pages, from the edge that a page leaves when it is turned forward.
- (double)_apxAlong:(CGPoint)p {
  double at = self._apxDown ? p.y : p.x;
  return _spine == UIPageViewControllerSpineLocationMax ? at : -at;
}
- (double)_apxLength { return MAX(1, self._apxDown ? _room.bounds.size.height : _room.bounds.size.width); }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch { return g != _tap || ![touch.view isKindOfClass:[UIControl class]]; }
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (_move || _changing || !_shown.count || !_owner.dataSource) return NO;
  if (g == _tap) {
    double at = [self _apxAlong:[_tap locationInView:_room]] + (_spine == UIPageViewControllerSpineLocationMax ? 0 : self._apxLength);
    double part = at / self._apxLength;  // 0 where a page that is turned forward lies
    if (part > 0.15 && part < 0.85) return NO;
    _forward = part <= 0.15;
  } else {
    CGPoint d = [_pan translationInView:_room];
    if (self._apxDown ? fabs(d.y) <= fabs(d.x) : fabs(d.x) <= fabs(d.y)) return NO;
    _forward = [self _apxAlong:d] > 0;
  }
  UIViewController *behind = nil;
  _coming = [self _apxFetch:_forward behind:&behind];
  _behind = behind;
  return _coming != nil;
}
- (void)_apxTurn:(UIPercentDrivenInteractiveTransition *)hand {
  UIPageViewController *p = _owner;
  NSArray *to = _coming, *from = _shown;
  UIViewController *behind = _behind;
  _coming = nil, _behind = nil;
  id<UIPageViewControllerDelegate> d = p.delegate;
  if ([d respondsToSelector:@selector(pageViewController:willTransitionToViewControllers:)])
    [d pageViewController:p willTransitionToViewControllers:to];
  if (!to || _move || ![_shown isEqual:from]) return;  // the app has set other pages
  _hand = hand;
  [self _apxGo:to behind:behind forward:_forward hand:hand animated:YES completion:^(BOOL done) {
    if ([d respondsToSelector:@selector(pageViewController:didFinishAnimating:previousViewControllers:transitionCompleted:)])
      [d pageViewController:p didFinishAnimating:YES previousViewControllers:from transitionCompleted:done];
  }];
}
- (void)_apxTapped { [self _apxTurn:nil]; }
- (void)_apxPanned {
  UIPercentDrivenInteractiveTransition *hand = _hand;
  double part = [self _apxAlong:[_pan translationInView:_room]] / self._apxLength * (_forward ? 1 : -1);
  switch (_pan.state) {
    case UIGestureRecognizerStateBegan: return [self _apxTurn:[UIPercentDrivenInteractiveTransition new]];
    case UIGestureRecognizerStateChanged: return [hand updateInteractiveTransition:part];
    case UIGestureRecognizerStateEnded:
    case UIGestureRecognizerStateCancelled: {
      _hand = nil;
      double speed = [self _apxAlong:[_pan velocityInView:_room]] / self._apxLength * (_forward ? 1 : -1);
      if (_pan.state == UIGestureRecognizerStateEnded && part + speed * 0.2 > 0.35) [hand finishInteractiveTransition];
      else [hand cancelInteractiveTransition];
      return;
    }
    default: return;
  }
}
@end

// ---- A partial curl ----

// The presenter's picture above what is presented, with its lower part rolled up. UNDOCUMENTED: a tap on it dismisses.
@implementation ApxCurledPage {
  __weak UIViewController *_presenter;
  id _picture;
}
static const double kCurled = 0.6;
- (instancetype)initOf:(UIViewController *)presenter frame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _presenter = presenter;
    _picture = (__bridge_transfer id)ApxViewPicture(presenter.view);
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.isAccessibilityElement = NO;
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTapped)]];
  }
  return self;
}
- (void)_apxTapped { [_presenter dismissViewControllerAnimated:YES completion:nil]; }
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event { return [super pointInside:p withEvent:event] && p.y < self.bounds.size.height * (1 - kCurled); }
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)c { return 0.5; }
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)c { [self curl:0.5 then:^{ [c completeTransition:!c.transitionWasCancelled]; }]; }
- (void)curl:(double)seconds then:(void (^)(void))done {
  ApxCurl c = {.on = YES, .spine = CGRectMinYEdge, .roll = self.bounds.size.height * 0.1};
  void (^over)(BOOL) = done ? ^(BOOL finished) { done(); } : nil;
  ApxViewCurl(self, _picture, c, nil, _up ? 0 : kCurled, _up ? kCurled : 0, seconds,
              [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut], over);
}
@end
