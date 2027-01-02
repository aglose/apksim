#import "../controls/Bars_Private.h"
#import "VC_Private.h"

const CGFloat UINavigationControllerHideShowBarDuration = 0.2;

@interface UINavigationController () {
 @public
  NSMutableArray<UIViewController *> *_stack;
  NSArray<UIViewController *> *_shownStack;  // the stack when _shown was put on screen
  NSArray<UIViewController *> *_comingStack;  // the one that _move brings
  UIViewController *_shown;
  UIView *_content;
  ApxTransition *_move;
  BOOL _pending, _pendingAnimated, _starting, _barHidden, _toolbarHidden, _toldWill, _toldDid;
  UIEdgeInsets _leavingInsets;
  double _collapsed;
  BOOL _scrollIsUnder;  // the bar covers the scroll view that puts the large title away, whose inset is its answer to that
  UIScreenEdgePanGestureRecognizer *_edgePan;
  UIPercentDrivenInteractiveTransition *_edgePop;  // the pop under the finger
  id _gate;
  UIPanGestureRecognizer *_barPan;
  UITapGestureRecognizer *_barTap;
  id _barGate;
  BOOL _tookTools, _wasCompact;
  BOOL _small;  // scrolling has put the bar away
  __weak UINavigationItem *_smallFor;
  __weak UIScrollView *_follows;
  double _at, _turned;  // where its content is, and where it last changed its direction
}
- (BOOL)_apxBackVisible;
- (void)_apxEdgePan:(UIPanGestureRecognizer *)pan;
@end

// The target of the edge swipe and its default delegate: only while there is a back button. Apps give a pan recognizer of
// their own this target and its action, by the names they have on iOS, to go back with a swipe from anywhere.
@interface ApxPopGate : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, weak) UINavigationController *owner;
@end
@implementation ApxPopGate
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer { return [_owner _apxBackVisible]; }
- (void)handleNavigationTransition:(UIPanGestureRecognizer *)pan { [_owner _apxEdgePan:pan]; }
// UNDOCUMENTED: at the edge going back comes before what scrolls only sideways, and before the actions of a row.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)b {
  if ([b.name isEqualToString:ApxRowSwipeName]) return YES;
  UIScrollView *s = [b.view isKindOfClass:[UIScrollView class]] ? (UIScrollView *)b.view : nil;
  return s && s.panGestureRecognizer == b && (s.alwaysBounceHorizontal || s.contentSize.width > s.bounds.size.width) &&
         !s.alwaysBounceVertical && s.contentSize.height <= s.bounds.size.height;
}
@end

// Of the gestures that hide the bars: they work beside those of the content, but not on controls and bars.
@interface ApxBarGate : NSObject <UIGestureRecognizerDelegate>
@end
@implementation ApxBarGate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
  return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
  for (UIView *v = touch.view; v && v != recognizer.view; v = v.superview)
    if ([v isKindOfClass:[UINavigationBar class]] || [v isKindOfClass:[UIToolbar class]] ||
        ([v isKindOfClass:[UIControl class]] && [recognizer isKindOfClass:[UITapGestureRecognizer class]]))
      return NO;
  return YES;
}
@end

static NSString *name_of(id vc) { return [NSString stringWithFormat:@"<%@: %p>", [vc class], vc]; }

// The bar is laid out again only when the effect is another one or says something else than when it was laid out last.
void apx_set_edge(UIView *bar, UIScrollEdgeEffect *edge) {
  static char key;
  NSString *now = edge && (edge.hidden || edge.style != UIScrollEdgeEffectStyle.automaticStyle) ? [NSString stringWithFormat:@"%p %d %p", edge, edge.hidden, edge.style] : @"";
  if ([objc_getAssociatedObject(bar, &key) ?: @"" isEqualToString:now]) return;
  objc_setAssociatedObject(bar, &key, now, OBJC_ASSOCIATION_COPY_NONATOMIC);
  [(UINavigationBar *)bar _apxSetEdge:edge];
}

@implementation UINavigationController {
  UINavigationBar *_navigationBar;
  UIToolbar *_tools;
}

- (void)_apxBuildWithBar:(Class)bar toolbar:(Class)toolbar {
  _stack = [NSMutableArray array];
  _toolbarHidden = YES;
  [self _apxTakeBar:[[bar ?: [UINavigationBar class] alloc]
                        initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, 44)]];
  if (toolbar) _tools = [[toolbar alloc] initWithFrame:CGRectZero];
}
- (void)_apxTakeBar:(UINavigationBar *)bar {
  _navigationBar = bar;
  _navigationBar.delegate = self;
  __weak UINavigationController *weak = self;
  [_navigationBar _apxSetBack:^{
    UINavigationController *nav = weak;
    if (nav && [nav navigationBar:nav->_navigationBar shouldPopItem:nav->_navigationBar.topItem]) [nav popViewControllerAnimated:YES];
  }];
}
- (instancetype)initWithNavigationBarClass:(Class)bar toolbarClass:(Class)toolbar {
  if ((self = [super initWithNibName:nil bundle:nil])) [self _apxBuildWithBar:bar toolbar:toolbar];
  return self;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) [self _apxBuildWithBar:nil toolbar:nil];
  return self;
}
- (instancetype)initWithRootViewController:(UIViewController *)root {
  if ((self = [self initWithNibName:nil bundle:nil])) [self pushViewController:root animated:NO];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxBuildWithBar:nil toolbar:nil];
    UINavigationBar *bar = [c decodeObjectForKey:@"UINavigationBar"];
    if (bar) [self _apxTakeBar:bar];
    UIToolbar *tools = [c decodeObjectForKey:@"UIToolbar"];
    if (tools) _tools = tools;
    _barHidden = [c decodeBoolForKey:@"UINavigationBarHidden"];
    _toolbarHidden = ![c containsValueForKey:@"UIToolbarShown"] || ![c decodeBoolForKey:@"UIToolbarShown"];
    NSArray *children = [c decodeObjectForKey:@"UIViewControllers"] ?: [c decodeObjectForKey:@"UIChildViewControllers"];
    if (children.count) [self setViewControllers:children animated:NO];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeBool:_barHidden forKey:@"UINavigationBarHidden"];
  [c encodeBool:!_toolbarHidden forKey:@"UIToolbarShown"];
}

- (void)loadView {
  ApxContainerView *v = [[ApxContainerView alloc] initWithFrame:UIScreen.mainScreen.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  v.clipsToBounds = YES;
  _content = [[UIView alloc] initWithFrame:v.bounds];
  _content.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [v addSubview:_content];
  [v addSubview:_navigationBar];
  if (_tools) [v addSubview:_tools];
  ApxPopGate *gate = [[ApxPopGate alloc] init];
  gate.owner = self;
  _edgePan = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:gate action:@selector(handleNavigationTransition:)];
  _edgePan.edges = apx_right_to_left(v) ? UIRectEdgeRight : UIRectEdgeLeft;
  _gate = gate;
  _edgePan.delegate = gate;
  [v addGestureRecognizer:_edgePan];
  self.view = v;
  [self _apxWatchForBars];
}

// ---- The stack ----

- (NSArray<UIViewController *> *)viewControllers { return [_stack copy]; }
- (NSArray<UIViewController *> *)childViewControllers { return [_stack copy]; }
- (UIViewController *)topViewController { return _stack.lastObject; }
- (UIViewController *)visibleViewController {
  UIViewController *vc = _presented && !_presented->_beingDismissed ? _presented : _stack.lastObject;
  if (vc && vc == _stack.lastObject && vc->_presented) vc = vc->_presented;
  return [vc isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)vc).visibleViewController : vc;
}
- (void)setViewControllers:(NSArray<UIViewController *> *)controllers {
  [self setViewControllers:controllers animated:NO];
}
- (void)setViewControllers:(NSArray<UIViewController *> *)controllers animated:(BOOL)animated {
  NSArray<UIViewController *> *old = [_stack copy];
  for (UIViewController *vc in controllers)
    if ([vc isKindOfClass:[UINavigationController class]])
      [NSException raise:NSInvalidArgumentException format:@"Pushing a navigation controller is not supported"];
  for (UIViewController *vc in old)
    if (![controllers containsObject:vc]) [vc willMoveToParentViewController:nil];
  _stack = [controllers mutableCopy] ?: [NSMutableArray array];
  for (UIViewController *vc in _stack)
    if (![old containsObject:vc]) {
      [self _apxAddChild:vc];
      vc->_movingToParent = YES;
    }
  NSMutableArray *order = [_stack mutableCopy];
  for (UIViewController *vc in _children)
    if (![_stack containsObject:vc]) [order addObject:vc];
  _children = order;
  [self _apxStackChanged:animated];
}
- (void)pushViewController:(UIViewController *)vc animated:(BOOL)animated {
  if (!vc)
    [NSException raise:NSInvalidArgumentException
                format:@"Application tried to push a nil view controller on target %@.", name_of(self)];
  if ([vc isKindOfClass:[UINavigationController class]])
    [NSException raise:NSInvalidArgumentException format:@"Pushing a navigation controller is not supported"];
  if ([_stack containsObject:vc])
    [NSException
         raise:NSInvalidArgumentException
        format:
            @"%@ is pushing the same view controller instance (%@) more than once which is not supported and is most "
            @"likely an error in the application",
            name_of(self), name_of(vc)];
  [self setViewControllers:[_stack arrayByAddingObject:vc] animated:animated];
}
- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
  if (_stack.count < 2) return nil;
  UIViewController *top = _stack.lastObject;
  [self setViewControllers:[_stack subarrayWithRange:NSMakeRange(0, _stack.count - 1)] animated:animated];
  return top;
}
- (NSArray<UIViewController *> *)popToViewController:(UIViewController *)vc animated:(BOOL)animated {
  NSUInteger at = [_stack indexOfObjectIdenticalTo:vc];
  if (at == NSNotFound)
    [NSException raise:NSInternalInconsistencyException
                format:@"Tried to pop to a view controller that doesn't exist."];
  if (at + 1 == _stack.count) return @[];
  NSArray *gone = [_stack subarrayWithRange:NSMakeRange(at + 1, _stack.count - at - 1)];
  [self setViewControllers:[_stack subarrayWithRange:NSMakeRange(0, at + 1)] animated:animated];
  return gone;
}
- (NSArray<UIViewController *> *)popToRootViewControllerAnimated:(BOOL)animated {
  return _stack.count ? [self popToViewController:_stack[0] animated:animated] : nil;
}
- (void)showViewController:(UIViewController *)vc sender:(id)sender { [self pushViewController:vc animated:YES]; }
// A child is on the stack: apps make the first one in this way too.
- (void)addChildViewController:(UIViewController *)child {
  if (!child || [_stack containsObject:child] || [child isKindOfClass:[UINavigationController class]]) [self _apxAddChild:child];
  else [self pushViewController:child animated:NO];
}
- (BOOL)_apxLetGoOf:(UIViewController *)child {
  if (![_stack containsObject:child]) return NO;
  NSMutableArray *rest = [_stack mutableCopy];
  [rest removeObjectIdenticalTo:child];
  self.viewControllers = rest;
  // It has left when this returns, as the caller may give it to somebody else at once. Only one that is just coming or
  // going leaves when that is over.
  if (child != _shown && child != _move.to) [self _apxLeft:child];
  else if (_view && !_move && (child->_appearance == ApxAppeared || child->_appearance == ApxDisappeared)) {
    [self _apxStartPending];
    [_move finishNow];
  }
  return YES;
}
- (BOOL)_apxPlacesChildren { return YES; }
- (void)_apxLeft:(UIViewController *)vc {
  vc->_movingFromParent = vc->_movingToParent = NO;  // it may never have got here: a push that was cancelled
  [vc _apxLeaveParent];
}

// Moves run with the next layout pass, so what the caller sets on the controller after pushing it still counts.
- (void)_apxStackChanged:(BOOL)animated {
  [super _apxItemChanged];
  _pendingAnimated = _pending ? _pendingAnimated || animated : animated;
  _pending = YES;
  if (!_view) {
    [self _apxSettleParents];
    return;
  }
  [_view setNeedsLayout];
}
- (void)_apxSettleParents {
  for (UIViewController *vc in [_children copy])
    if (![_stack containsObject:vc] && vc != _shown && vc != _move.to) [self _apxLeft:vc];
}

- (void)_apxSyncItems {
  NSMutableArray *items = [NSMutableArray arrayWithCapacity:_stack.count];
  for (UIViewController *vc in _stack) [items addObject:vc.navigationItem];
  if (![_navigationBar.items isEqualToArray:items]) [_navigationBar setItems:items animated:NO];
}

// Both ends of a move run the app's code, which may change the stack again and ask for that move at once, as
// -transitionCoordinator does. It has to wait until this one is on its way, or is over: the layout starts it then.
- (void)_apxStartPending {
  if (!_pending || !_view || _starting || _move._apxDone) return;
  _starting = YES;
  [self _apxStart];
  _starting = NO;
  if (_pending) [_view setNeedsLayout];
}
- (void)_apxStart {
  if (_move.to != _stack.lastObject) [_move finishNow];
  if (_move) {  // others were changed below the one that is on its way; its end takes care of them
    _pending = NO;
    _comingStack = [_stack copy];
    [self _apxSyncItems];
    return;
  }
  UIViewController *to, *from = _shown;
  NSArray<UIViewController *> *stack;
  BOOL animated = NO;
  do {  // one that takes itself off the stack in its viewDidLoad is not shown
    _pending = NO;
    animated = animated || _pendingAnimated;
    stack = [_stack copy];
    to = stack.lastObject;
    [to loadViewIfNeeded];
  } while (to && ![_stack containsObject:to]);
  [self _apxSyncItems];
  if (to == from) {
    // Its view is elsewhere if another container had it since: columns that were one stack for a while.
    if (to && !to->_transition) apx_vc_show(to, self, _content, [self _apxFrameFor:to]);
    _shownStack = stack;
    [self _apxStackShown];
    [self.tabBarController _apxItemChanged];
    return;
  }
  id<UINavigationControllerDelegate> d = _delegate;
  ApxAppearance seen = from ? apx_vc_seen(from) : ApxDisappeared;
  BOOL lost = apx_vc_is_given_away(from, self);
  if (!to || lost || seen == ApxDisappeared || seen == ApxDisappearing) {
    // Out of sight, or the first one, or in the place of one that was given away already: it appears with this
    // container, or through the window hooks.
    BOOL tells = to && lost && _appearance == ApxAppeared;
    if (tells && [d respondsToSelector:@selector(navigationController:willShowViewController:animated:)])
      [d navigationController:self willShowViewController:to animated:NO];
    apx_vc_take_out(from, self, ![_stack containsObject:from], NO);
    _shown = to;
    if (to) apx_vc_show(to, self, _content, [self _apxFrameFor:to]);
    _shownStack = stack;
    [self _apxStackShown];
    [self.tabBarController _apxItemChanged];
    if (tells && [d respondsToSelector:@selector(navigationController:didShowViewController:animated:)])
      dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_shown == to) [d navigationController:self didShowViewController:to animated:NO];
      });
    return;
  }

  animated = animated && _appearance == ApxAppeared && _view.window != nil;
  UINavigationControllerOperation op =
      [_shownStack containsObject:to] ? UINavigationControllerOperationPop : UINavigationControllerOperationPush;
  _leavingInsets = from->_view.safeAreaInsets;
  ApxTransition *t = [[ApxTransition alloc] init];
  _move = t;
  _comingStack = stack;
  t.from = from, t.to = to;
  t.fromView = apx_vc_gather(from), t.toView = apx_vc_gather(to);
  t.container = _content;
  t.animates = animated;
  t.fromStart = t.fromView.frame;
  if (animated && [d respondsToSelector:@selector(navigationController:
                                            animationControllerForOperation:fromViewController:toViewController:)])
    t.animator = [d navigationController:self
         animationControllerForOperation:op
                      fromViewController:from
                        toViewController:to];
  if (t.animator && [d respondsToSelector:@selector(navigationController:interactionControllerForAnimationController:)])
    t.interactor = [d navigationController:self interactionControllerForAnimationController:t.animator];
  if (!t.animator && animated) {
    BOOL pushes = op == UINavigationControllerOperationPush;
    UIViewController *zoomed = pushes ? to : from;
    if (zoomed.preferredTransition && !pushes) apx_vc_place(to, [self _apxFrameFor:to]);
    t.animator = apx_vc_preferred_animator(zoomed, pushes ? from : to, pushes);
    t.interactor = apx_vc_preferred_hand(zoomed) ?: _edgePop;
  }

  from->_managed = to->_managed = YES;
  from->_movingFromParent = ![_stack containsObject:from];
  apx_vc_begin(from, NO, animated);
  if (!apx_vc_is_covered(to)) apx_vc_begin(to, YES, animated);
  if ([d respondsToSelector:@selector(navigationController:willShowViewController:animated:)])
    [d navigationController:self willShowViewController:to animated:animated];
  [self.tabBarController _apxItemChanged];

  UIView *a = t.fromView, *b = t.toView;
  CGRect end = [self _apxFrameFor:to], start = end, away = a.frame;
  double w = _content.bounds.size.width, side = apx_right_to_left(_view) ? -1 : 1;
  start.origin.x += side * (op == UINavigationControllerOperationPush ? w : -0.3 * w);
  away.origin.x += side * (op == UINavigationControllerOperationPush ? -0.3 * w : w);
  t.toStart = start, t.toEnd = end, t.fromEnd = away;
  UIView *tabs = self.tabBarController.viewIfLoaded;
  if (!t.animator) {
    apx_vc_place(to, end);
    if (op == UINavigationControllerOperationPush) [_content addSubview:b];
    else [_content insertSubview:b belowSubview:a];
    t.before = ^{
      [b layoutIfNeeded];
      b.frame = start;
    };
    t.animations = ^{
      a.frame = away;
      b.frame = end;
      [self _apxLayoutBars];
      [tabs layoutIfNeeded];
    };
  }
  BOOL animator = t.animator != nil;
  t.finished = ^(BOOL completed) {
    UIViewController *goes = completed ? from : to, *stays = completed ? to : from;
    NSArray<UIViewController *> *came = self->_comingStack;
    self->_comingStack = nil;  // or it would keep them when they leave without another move
    if (completed) {
      self->_shown = to;
      self->_shownStack = came;
      b.transform = CGAffineTransformIdentity;
      apx_vc_show(to, self, self->_content, [self _apxFrameFor:to]);
      a.transform = CGAffineTransformIdentity;
      apx_vc_take_out(from, self, ![self->_stack containsObject:from], animator);
      if (!apx_vc_is_given_away(from, self)) apx_vc_place(from, [self _apxFrameFor:to]);
    } else {
      // A cancelled pop puts the stack back.
      self->_stack = [self->_shownStack mutableCopy];
      for (UIViewController *vc in self->_shownStack)
        if (vc->_parent != self) [self _apxAddChild:vc];
      [self _apxSyncItems];
      from->_movingFromParent = NO;
      apx_vc_begin(to, NO, animated);
      if (!apx_vc_is_covered(from)) apx_vc_begin(from, YES, animated);
      apx_vc_take_out(to, self, NO, animator);
      apx_vc_show(from, self, self->_content, end);
    }
    apx_vc_end(goes);
    // From here on another move can start: the viewDidAppear: of the one that stays is a usual place to go on from.
    apx_vc_release(from), apx_vc_release(to);
    from->_movingFromParent = NO;  // also when it was put on the stack again while it left
    self->_move = nil;
    // It was given away, and shown there before it was gone here.
    if (apx_vc_is_given_away(goes, self) && !goes->_managed && goes->_view.window)
      apx_vc_begin(goes, YES, NO), apx_vc_end(goes);
    apx_vc_arrive(stays);
    [self _apxStackShown];
    [self->_view setNeedsLayout];
    if (completed && [d respondsToSelector:@selector(navigationController:didShowViewController:animated:)])
      [d navigationController:self didShowViewController:to animated:animated];
  };
  [t run];
}
// Those that came with what is shown have arrived, and those that are off the stack leave. What has been pushed since is
// still to come.
- (void)_apxStackShown {
  for (UIViewController *vc in _shownStack)
    if (vc->_movingToParent && [_stack containsObject:vc]) {
      vc->_movingToParent = NO;
      [vc didMoveToParentViewController:self];
    }
  [self _apxSettleParents];
  UIScrollView *scroll = _shown ? apx_vc_content_scroll(_shown) : nil;
  apx_vc_watch_scroll(scroll, self);
  apx_vc_status_bar_changed();
}

- (void)_apxPrepareToAppear {
  [self _apxFollowCompact];
  [self _apxStartPending];
}
- (void)_apxDidAppear {
  if (_toldDid || !_shown) return;
  _toldDid = YES;
  id<UINavigationControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(navigationController:didShowViewController:animated:)])
    [d navigationController:self didShowViewController:_shown animated:NO];
}
- (UIViewController *)_apxTopChild { return _stack.lastObject; }
- (id<UIViewControllerTransitionCoordinator>)transitionCoordinator {
  if (_pending && _appearance == ApxAppeared) [self _apxStartPending];
  // While a move ends it takes nothing any more, and those who find no coordinator go on at once.
  return _move && !_move._apxDone ? _move : [super transitionCoordinator];
}

// ---- Layout ----

- (double)_apxStatusHeight { return apx_vc_in_sheet(self) ? 0 : _view.safeAreaInsets.top; }
- (double)_apxCollapsed { return _scrollIsUnder ? _collapsed : 0; }
- (UISearchBar *)_apxSearchBar { return _stack.lastObject.navigationItem.searchController.searchBar; }
- (double)_apxPaletteHeight {
  UISearchBar *search = [self _apxSearchBar];
  return search ? [search sizeThatFits:_view.bounds.size].height - 4 : 0;
}
// A search takes the place of the bar's row and large title.
- (BOOL)_apxSearching {
  UISearchController *search = _stack.lastObject.navigationItem.searchController;
  return search.active && search.hidesNavigationBarDuringPresentation && search.searchBar != _navigationBar.topItem.titleView;
}
// How much of the top the bar covers when its large title is all there.
- (double)_apxBarBottom {
  if (_barHidden) return 0;
  _navigationBar._apxInSheet = apx_vc_in_sheet(self);
  _navigationBar._apxSearching = [self _apxSearching];
  return [self _apxStatusHeight] + [_navigationBar _apxRowHeight] + [_navigationBar _apxLargeTitleHeight] + [self _apxPaletteHeight];
}
static BOOL goes(UINavigationItem *item) {
  UIBarMinimizationBehavior b = item.navigationBarMinimization.minimizationBehavior;
  return b == UIBarMinimizationBehaviorOnScrollDown || b == UIBarMinimizationBehaviorOnScrollUp;
}
// The bar is away, and what is under it has its room.
- (BOOL)_apxIsSmall { return _small && goes(_smallFor) && !_barHidden && !_move && _smallFor == _stack.lastObject.navigationItem; }
- (BOOL)_apxGivesRoom { return [self _apxIsSmall] && _smallFor.navigationBarMinimization.safeAreaAdjustment != UIBarMinimizationSafeAreaAdjustmentDisabled; }
// What of the top a controller has to keep free: less when its large title is away, except of a scroll view under the bar, whose inset
// stays as it is while it scrolls.
- (double)_apxCoveredFor:(UIViewController *)vc {
  if (vc == _shown && [self _apxGivesRoom]) return [self _apxStatusHeight];
  return [self _apxBarBottom] - (vc == _shown && !_move && !_scrollIsUnder ? _collapsed : 0);
}
- (double)_apxToolsHeight { return _toolbarHidden ? 0 : 44; }
- (CGRect)_apxFrameFor:(UIViewController *)vc {
  CGRect b = _content.bounds;
  UIRectEdge edges = vc.edgesForExtendedLayout;
  BOOL opaque = !vc.extendedLayoutIncludesOpaqueBars;
  double top = !_barHidden && (!(edges & UIRectEdgeTop) || (!_navigationBar.translucent && opaque)) ? [self _apxCoveredFor:vc] : 0;
  double bottom = !_toolbarHidden && (!(edges & UIRectEdgeBottom) || (!self.toolbar.translucent && opaque))
                      ? _view.safeAreaInsets.bottom + 44 : 0;
  return CGRectMake(0, top, b.size.width, MAX(0, b.size.height - top - bottom));
}
- (UIEdgeInsets)_apxInsetsForChild:(UIViewController *)child inherited:(UIEdgeInsets)i {
  if (_move && child == _move.from) return _leavingInsets;
  CGRect f = [self _apxFrameFor:child];
  i.left = _content.safeAreaInsets.left, i.right = _content.safeAreaInsets.right;  // also while it slides in
  if (!_barHidden) i.top = MAX(0, [self _apxCoveredFor:child] - f.origin.y);
  if (!_toolbarHidden)
    i.bottom = MAX(0, _view.safeAreaInsets.bottom + 44 - (_view.bounds.size.height - CGRectGetMaxY(f)));
  return i;
}
- (void)_apxLayoutBars {
  CGRect b = _view.bounds;
  _navigationBar._apxInSheet = apx_vc_in_sheet(self);
  _navigationBar._apxSearching = [self _apxSearching];
  double status = [self _apxStatusHeight], palette = [self _apxPaletteHeight], full = [_navigationBar _apxLargeTitleHeight];
  UIScrollView *scroll = _shown ? apx_vc_content_scroll(_stack.lastObject) : nil;
  double moved = scroll && !_move ? scroll.contentOffset.y + scroll.adjustedContentInset.top : 0;
  double collapsed = _collapsed;
  _collapsed = MAX(0, MIN(full, moved));
  if (collapsed != _collapsed) [scroll setNeedsLayout];  // its pinned headers stand under the bar
  _scrollIsUnder = scroll.adjustedContentInset.top > scroll.contentInset.top;
  double large = full > 0 ? MAX(0, full - moved) : 0;
  [_navigationBar _apxSetScrolled:moved > full + 0.5 large:large];
  apx_set_edge(_navigationBar, scroll.topEdgeEffect);
  double height = [_navigationBar _apxRowHeight] + large + palette;
  BOOL away = _barHidden || [self _apxIsSmall];
  CGRect f = CGRectMake(0, away ? -height : status, b.size.width, height);
  if (!CGRectEqualToRect(_navigationBar.frame, f)) _navigationBar.frame = f;
  _navigationBar.userInteractionEnabled = !away;
  _navigationBar.accessibilityElementsHidden = away;
  UISearchBar *search = [self _apxSearchBar];
  for (UIView *old in _navigationBar.subviews)
    if ([old isKindOfClass:[UISearchBar class]] && old != search && old != _navigationBar.topItem.titleView)
      [old removeFromSuperview];
  if (search && search != _navigationBar.topItem.titleView) {
    if (search.superview != _navigationBar) [_navigationBar addSubview:search];
    search.frame = CGRectMake(0, height - palette, b.size.width, palette);
  }
  if (!_toolbarHidden || _tools.superview) {
    if (!_tools) _tools = [[UIToolbar alloc] initWithFrame:CGRectZero];
    if (!_tools.superview) [_view addSubview:_tools];
    NSArray *items = _stack.lastObject.toolbarItems;
    if (_tools.items != items && ![_tools.items isEqualToArray:items ?: @[]]) _tools.items = items;
    double y = _toolbarHidden ? b.size.height : b.size.height - _view.safeAreaInsets.bottom - 44;
    _tools.frame = CGRectMake(0, y, b.size.width, 44);
    apx_set_edge(_tools, scroll.bottomEdgeEffect);
    _tools.hidden = _toolbarHidden && !UIView.inheritedAnimationDuration;
  }
}
- (void)_apxLayoutContainer {
  if (_small && !goes(_smallFor)) _small = NO;  // the app wants it to stay from now on
  [self _apxStartPending];
  _content.frame = _view.bounds;
  _edgePan.edges = apx_right_to_left(_view) ? UIRectEdgeRight : UIRectEdgeLeft;
  UIViewController *vc = _shown;
  if (!_move && vc && !apx_vc_is_elsewhere(vc, self)) {
    apx_vc_watch_scroll(apx_vc_content_scroll(vc), self);
    apx_vc_place(vc, [self _apxFrameFor:vc]);
    [vc->_view _apxInvalidateSafeArea];
    if (!_toldWill && _appearance == ApxAppearing) {
      _toldWill = YES;
      id<UINavigationControllerDelegate> d = _delegate;
      if ([d respondsToSelector:@selector(navigationController:willShowViewController:animated:)])
        [d navigationController:self willShowViewController:vc animated:NO];
    }
  } else if (_move.to) {
    [_move.to->_view _apxInvalidateSafeArea];
  }
  [self _apxLayoutBars];
}
// UNDOCUMENTED: what a small bar looks like (here it goes, all of it), how far a finger has to go, and that the system never makes it small by itself.
- (void)_apxFollow:(UIScrollView *)s {
  UINavigationItem *item = _stack.lastObject.navigationItem;
  UIBarMinimization *m = item.navigationBarMinimization;
  double y = s.contentOffset.y, top = -s.adjustedContentInset.top, end = MAX(top, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.size.height);
  BOOL small = [self _apxIsSmall], down = m.minimizationBehavior == UIBarMinimizationBehaviorOnScrollDown;
  if (!down && m.minimizationBehavior != UIBarMinimizationBehaviorOnScrollUp) {
    if (small) [self _apxSetSmall:NO];
    return;
  }
  if (s != _follows) _follows = s, _at = _turned = y;
  if (!s.tracking && !s.decelerating) return (void)(_at = _turned = y);
  y = MAX(top, MIN(end, y));
  if ((y - _at) * (_at - _turned) < 0) _turned = _at;
  _at = y;
  BOOL atEdge = down ? y <= top + 1 : y >= end - 1;
  if (atEdge) small = NO;
  else if (fabs(y - _turned) < 12) return;
  else if ((y > _turned) == down) small = YES;
  else if (m.restorationBehavior != UIBarMinimizationRestorationBehaviorAtScrollEdge) small = NO;
  if (small != [self _apxIsSmall]) [self _apxSetSmall:small];
}
- (void)_apxSetSmall:(BOOL)small {
  _small = small, _smallFor = _stack.lastObject.navigationItem;
  [self _apxRelayout:YES];
  if (_follows) _at = _turned = _follows.contentOffset.y;  // the insets have changed with it
}
- (void)_apxScrolled:(UIScrollView *)scroll {
  if (!_move && !_pending && _view.window) [self _apxFollow:scroll];
  if (scroll.tracking || scroll.decelerating) [self.tabBarController _apxTabScrolled:scroll];
  if (_move || _pending || !_view.window) return;
  double covered = [self _apxCoveredFor:_shown];
  [self _apxLayoutBars];
  if (!_shown || _barHidden || covered == [self _apxCoveredFor:_shown]) return;
  apx_vc_place(_shown, [self _apxFrameFor:_shown]);
  [_shown->_view _apxInvalidateSafeArea];
}
- (void)_apxItemChanged { [_view setNeedsLayout]; }

// ---- Bars ----

- (UINavigationBar *)navigationBar { return _navigationBar; }
// The property is read-only, and yet many apps put in a bar of their own class, with key-value coding.
- (void)_setNavigationBar:(UINavigationBar *)bar {
  if (!bar || bar == _navigationBar) return;
  UINavigationBar *old = _navigationBar;
  old.delegate = nil;
  [old setItems:@[] animated:NO];
  [self _apxTakeBar:bar];
  if (_view) [_view insertSubview:_navigationBar aboveSubview:_content];
  [old removeFromSuperview];
  [self _apxSyncItems];
  [_view setNeedsLayout];
}
- (BOOL)isNavigationBarHidden { return _barHidden; }
- (void)setNavigationBarHidden:(BOOL)hidden { [self setNavigationBarHidden:hidden animated:NO]; }
- (void)_apxRelayout:(BOOL)animated {
  if (!_view) return;
  [_view setNeedsLayout];
  if (!animated || _move || _pending || _appearance != ApxAppeared) return;
  [UIView animateWithDuration:UINavigationControllerHideShowBarDuration animations:^{ [self->_view layoutIfNeeded]; }
                   completion:^(BOOL finished) { [self _apxLayoutBars]; }];
}
- (void)setNavigationBarHidden:(BOOL)hidden animated:(BOOL)animated {
  if (hidden == _barHidden) return;
  _barHidden = hidden;
  if (!hidden) _navigationBar.hidden = NO;  // else what the app does to the bar's hidden and alpha stays
  [self _apxRelayout:animated];
  apx_vc_status_bar_changed();
}
- (UIToolbar *)toolbar {
  if (!_tools) _tools = [[UIToolbar alloc] initWithFrame:CGRectZero];
  return _tools;
}
- (BOOL)isToolbarHidden { return _toolbarHidden; }
- (void)setToolbarHidden:(BOOL)hidden { [self setToolbarHidden:hidden animated:NO]; }
- (void)setToolbarHidden:(BOOL)hidden animated:(BOOL)animated {
  if (hidden == _toolbarHidden) return;
  _toolbarHidden = hidden;
  [self _apxRelayout:animated];
}

// ---- Bars that hide by themselves ----

- (void)_apxSetBarsGone:(BOOL)gone animated:(BOOL)animated {
  if (gone == _barHidden) return;
  if (gone) _tookTools = !_toolbarHidden;
  [self setNavigationBarHidden:gone animated:animated];
  if (_tookTools) [self setToolbarHidden:gone animated:animated];
}
- (void)_apxBarSwiped:(UIPanGestureRecognizer *)pan {
  if (!_hidesBarsOnSwipe ||
      (pan.state != UIGestureRecognizerStateChanged && pan.state != UIGestureRecognizerStateEnded))
    return;
  CGPoint t = [pan translationInView:_view];
  if (fabs(t.y) < 24 || fabs(t.y) < fabs(t.x)) return;
  [pan setTranslation:CGPointZero inView:_view];  // a finger that turns round counts from there
  [self _apxSetBarsGone:t.y < 0 animated:YES];
}
- (BOOL)_apxCompact { return _view.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact; }
- (void)_apxBarTapped:(UITapGestureRecognizer *)tap {
  if (_hidesBarsOnTap || (_hidesBarsWhenVerticallyCompact && [self _apxCompact]))
    [self _apxSetBarsGone:!_barHidden animated:YES];
}
- (void)_apxKeyboardComes:(NSNotification *)note {
  if (_hidesBarsWhenKeyboardAppears && _view.window) [self _apxSetBarsGone:YES animated:YES];
}
- (void)_apxFollowCompact {
  if (!_hidesBarsWhenVerticallyCompact || !_view || [self _apxCompact] == _wasCompact) return;
  _wasCompact = [self _apxCompact];
  [self _apxSetBarsGone:_wasCompact animated:NO];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  [self _apxFollowCompact];
}
- (void)_apxWatchForBars {
  if (!_view) return;
  if (_hidesBarsOnSwipe) [_view addGestureRecognizer:self.barHideOnSwipeGestureRecognizer];
  if (_hidesBarsOnTap || _hidesBarsWhenVerticallyCompact)
    [_view addGestureRecognizer:self.barHideOnTapGestureRecognizer];
  [self _apxFollowCompact];
}
- (void)setHidesBarsOnSwipe:(BOOL)hides {
  _hidesBarsOnSwipe = hides;
  [self _apxWatchForBars];
}
- (void)setHidesBarsOnTap:(BOOL)hides {
  _hidesBarsOnTap = hides;
  [self _apxWatchForBars];
}
- (void)setHidesBarsWhenVerticallyCompact:(BOOL)hides {
  _hidesBarsWhenVerticallyCompact = hides;
  [self _apxWatchForBars];
}
- (void)setHidesBarsWhenKeyboardAppears:(BOOL)hides {
  if (hides == _hidesBarsWhenKeyboardAppears) return;
  _hidesBarsWhenKeyboardAppears = hides;
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  if (hides)
    [center addObserver:self selector:@selector(_apxKeyboardComes:) name:UIKeyboardWillShowNotification object:nil];
  else [center removeObserver:self name:UIKeyboardWillShowNotification object:nil];
}
- (UIPanGestureRecognizer *)barHideOnSwipeGestureRecognizer {
  if (!_barPan) {
    _barPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxBarSwiped:)];
    _barPan.delegate = [self _apxBarGate];
    _barPan.cancelsTouchesInView = NO;
  }
  return _barPan;
}
- (UITapGestureRecognizer *)barHideOnTapGestureRecognizer {
  if (!_barTap) {
    _barTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxBarTapped:)];
    _barTap.delegate = [self _apxBarGate];
    _barTap.cancelsTouchesInView = NO;
  }
  return _barTap;
}
- (ApxBarGate *)_apxBarGate {
  if (!_barGate) _barGate = [[ApxBarGate alloc] init];
  return _barGate;
}
- (BOOL)navigationBar:(UINavigationBar *)bar shouldPushItem:(UINavigationItem *)item { return YES; }
- (BOOL)navigationBar:(UINavigationBar *)bar shouldPopItem:(UINavigationItem *)item { return YES; }
- (void)navigationBar:(UINavigationBar *)bar didPushItem:(UINavigationItem *)item {}
- (void)navigationBar:(UINavigationBar *)bar didPopItem:(UINavigationItem *)item {}
- (UIBarPosition)positionForBar:(id<UIBarPositioning>)bar { return UIBarPositionTopAttached; }

// ---- Going back ----

- (BOOL)_apxBackVisible {
  UINavigationItem *item = _stack.lastObject.navigationItem;
  return _stack.count > 1 && !_barHidden && !item.hidesBackButton &&
         (!item.leftBarButtonItems.count || item.leftItemsSupplementBackButton);
}
- (UIGestureRecognizer *)interactivePopGestureRecognizer {
  [self loadViewIfNeeded];
  return _edgePan;
}
- (BOOL)_isTransitioning { return _move != nil; }  // what apps ask for before they let such a swipe begin
- (void)_apxEdgePan:(UIPanGestureRecognizer *)pan {
  double w = MAX(_view.bounds.size.width, 1), side = apx_right_to_left(_view) ? -1 : 1,
         x = side * [pan translationInView:_view].x, v = side * [pan velocityInView:_view].x;
  UIPercentDrivenInteractiveTransition *pop = _edgePop;
  switch (pan.state) {
    case UIGestureRecognizerStateBegan:
      if (_stack.count < 2 || _move) return;
      _edgePop = [[UIPercentDrivenInteractiveTransition alloc] init];
      [self popViewControllerAnimated:YES];
      [_view layoutIfNeeded];  // which starts it
      break;
    case UIGestureRecognizerStateChanged: [pop updateInteractiveTransition:x / w]; break;
    case UIGestureRecognizerStateEnded:
    case UIGestureRecognizerStateCancelled:
      _edgePop = nil;
      if (pan.state == UIGestureRecognizerStateEnded && x + v * 0.2 > w / 2) [pop finishInteractiveTransition];
      else [pop cancelInteractiveTransition];
      break;
    default: break;
  }
}
// Documented: Rename in the title menu asks for it, and an app may too.
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
  return action == @selector(rename:) ? [_navigationBar canPerformAction:action withSender:sender] : [super canPerformAction:action withSender:sender];
}
- (void)rename:(id)sender { [_navigationBar rename:sender]; }
- (BOOL)_apxBack {
  if (_stack.count < 2) return [super _apxBack];
  UIViewController *top = _stack.lastObject;
  UINavigationItem *item = top.navigationItem;
  BOOL gesture = _edgePan.enabled && _edgePan.delegate != _gate;
  if ([self _apxBackVisible]) {
    if (![self navigationBar:_navigationBar shouldPopItem:item]) return YES;
    [self popViewControllerAnimated:YES];
    return YES;
  }
  UIBarButtonItem *own = item.leftBarButtonItems.firstObject;
  if (own.enabled && (own.action || own.primaryAction)) {
    // The app's own back button.
    if (own.primaryAction) [own.primaryAction _apxPerformWithSender:own];
    else [UIApplication.sharedApplication sendAction:own.action to:own.target from:own forEvent:nil];
    return YES;
  }
  if (!gesture && !_barHidden) return NO;
  [self popViewControllerAnimated:YES];
  return YES;
}
- (BOOL)_apxHidesBottomBar {
  for (UIViewController *vc in _stack)
    if (vc.hidesBottomBarWhenPushed) return YES;
  return NO;
}

// ---- Status bar and orientation ----

- (UIViewController *)childViewControllerForStatusBarStyle { return _barHidden ? _stack.lastObject : nil; }
- (UIViewController *)childViewControllerForStatusBarHidden { return _stack.lastObject; }
- (UIStatusBarStyle)preferredStatusBarStyle {
  return _navigationBar.barStyle == UIBarStyleDefault ? UIStatusBarStyleDefault : UIStatusBarStyleLightContent;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  id<UINavigationControllerDelegate> d = _delegate;
  return [d respondsToSelector:@selector(navigationControllerSupportedInterfaceOrientations:)]
             ? [d navigationControllerSupportedInterfaceOrientations:self] : [super supportedInterfaceOrientations];
}
@end
