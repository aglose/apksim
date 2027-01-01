#import "Tabs_Private.h"

enum { TOP = 44 };  // the row of a bar at the top
enum { MOST = 5 };  // as many tabs as fit; with more, the last one is More

@interface UITabBarController (ApxMore)
- (NSArray<UIViewController *> *)_apxRest;
- (void)_apxOpen:(UIViewController *)vc animated:(BOOL)animated;
- (void)_apxListShown;
- (BOOL)_apxCanChoose;
- (void)_apxChoose;
- (UITabBarItem *)_apxItemOf:(UIViewController *)vc;
@end

// What the More tab shows: the controllers that have no tab.
@interface ApxMoreList : UITableViewController
@property(nonatomic, weak) UITabBarController *owner;
- (void)showEdit;
@end
@implementation ApxMoreList
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [_owner _apxListShown];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self showEdit];
}
- (void)showEdit {
  BOOL can = [_owner _apxCanChoose];
  if (can == (self.navigationItem.rightBarButtonItem != nil)) return;
  self.navigationItem.rightBarButtonItem =
      can ? [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemEdit target:_owner action:@selector(_apxChoose)] : nil;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return [_owner _apxRest].count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"more"]
                           ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                     reuseIdentifier:@"more"];
  UITabBarItem *item = [_owner _apxItemOf:[_owner _apxRest][path.row]];
  c.textLabel.text = item.title;
  c.imageView.image = item.image;
  c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path {
  [_owner _apxOpen:[_owner _apxRest][path.row] animated:YES];
}
@end

// What stands over the tab bar, or in it while it is small (iOS 26).
@implementation UITabAccessory
- (instancetype)initWithContentView:(UIView *)view {
  if ((self = [super init])) _contentView = view;
  return self;
}
@end
// UNDOCUMENTED: that it is a plate with round ends, and its height.
@interface ApxTabAccessoryPlate : UIView
@end
@implementation ApxTabAccessoryPlate
- (instancetype)initWithView:(UIView *)content {
  if ((self = [super initWithFrame:CGRectZero])) {
    UIVisualEffectView *back = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    back.userInteractionEnabled = NO;
    [self addSubview:back];
    content.translatesAutoresizingMaskIntoConstraints = YES;
    content.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    content.frame = self.bounds;
    [self addSubview:content];
    self.clipsToBounds = YES;
  }
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  self.layer.cornerRadius = self.bounds.size.height / 2;
}
@end

// What a sidebar's delegate adds to its coming and going.
@interface ApxTabSideMove : NSObject <UITabBarControllerSidebarAnimating>
- (void)run;
- (void)end;
@end
@implementation ApxTabSideMove {
  NSMutableArray<void (^)(void)> *_with, *_after;
}
- (void)addAnimations:(void (^)(void))animations { [_with = _with ?: [NSMutableArray array] addObject:[animations copy]]; }
- (void)addCompletion:(void (^)(void))completion { [_after = _after ?: [NSMutableArray array] addObject:[completion copy]]; }
- (void)run { for (void (^f)(void) in _with) f(); }
- (void)end { for (void (^f)(void) in _after) f(); }
@end

@implementation UITabBarController {
  UITabBar *_tabBar;
  ApxTabAccessoryPlate *_plate;
  BOOL _small;           // the bar is minimized
  double _at, _turned;   // where the content was last, and where it turned round
  __weak UIScrollView *_follows;
  UIView *_content;
  NSArray<UIViewController *> *_tabs;
  NSUInteger _index;  // NSNotFound without tabs
  UIViewController *_shown;
  ApxTransition *_move;
  BOOL _switching;
  NSMutableArray<UIViewController *> *_leaving;  // off the list, but still in a switch
  UINavigationController *_more;
  ApxMoreList *_moreList;
  UIViewController *_emptiedRoot;
  NSUInteger _lastRest;
  UINavigationController *_emptied;  // its controllers are on the stack of More for now
  // With tabs as objects (iOS 18), `_tabs` are the controllers of those that the user has been to, and of all where More has some.
  NSArray<UITab *> *_roots;
  UITab *_selected;
  NSUInteger _hidingTurn;
  BOOL _overflows, _wasOver, _hadMore, _isHiding, _isStale, _isArranging, _flat, _keepsNothing, _wasAvailable, _isEditing;
  int _batch;
  NSDictionary *_custom;  // what the user changed: "hidden", "order" and "bar"
  NSString *_customOf;
  NSMutableArray<UITab *> *_toggled;  // hidden or shown since the editing began
  ApxTopTabs *_top;
  ApxTabSidebarView *_side;
  UITabBarControllerSidebar *_sidebar;
  UILayoutGuide *_guide;
  NSArray<NSLayoutConstraint *> *_guideSides;
  UISearchController *_searching;
  NSHashTable<UITab *> *_unhid, *_ordered;  // those that have what the user arranged before
  __weak UITab *_cameFrom;  // the tab before the switch that runs
}

- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) {
    _index = NSNotFound;
    _tabBar = [[UITabBar alloc] initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, 49)];
    _tabBar.delegate = self;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _index = NSNotFound;
    _tabBar = [c decodeObjectForKey:@"UITabBar"] ?: [[UITabBar alloc] initWithFrame:CGRectMake(0, 0, 375, 49)];
    _tabBar.delegate = self;
    NSArray *children = [c decodeObjectForKey:@"UIViewControllers"] ?: [c decodeObjectForKey:@"UIChildViewControllers"];
    if (children.count) self.viewControllers = children;
  }
  return self;
}
- (void)loadView {
  ApxContainerView *v = [[ApxContainerView alloc] initWithFrame:UIScreen.mainScreen.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _content = [[UIView alloc] initWithFrame:v.bounds];
  _content.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [v addSubview:_content];
  [v addSubview:_tabBar];
  self.view = v;
}

// ---- Tabs ----

- (UITabBar *)tabBar { return _tabBar; }
// The property is read-only, and yet many apps put in a bar of their own class, with key-value coding.
- (void)_setTabBar:(UITabBar *)bar {
  if (!bar || bar == _tabBar) return;
  UITabBar *old = _tabBar;
  _tabBar = bar;
  if (!_tabBar.delegate) _tabBar.delegate = self;
  old.items = nil;
  if (_view) [_view insertSubview:_tabBar aboveSubview:_content];
  [old removeFromSuperview];
  [self _apxSyncItems];
  [_view setNeedsLayout];
}
- (NSArray<UIViewController *> *)viewControllers {
  if (!_roots) return _tabs;
  // UNDOCUMENTED: of tabs that nobody has been to there are none yet.
  NSMutableArray *all = [NSMutableArray array];
  for (UITab *t in _roots) if (t._apxMade) [all addObject:t._apxMade];
  return all;
}
- (void)setViewControllers:(NSArray<UIViewController *> *)controllers {
  [self setViewControllers:controllers animated:NO];
}
- (void)setViewControllers:(NSArray<UIViewController *> *)controllers animated:(BOOL)animated {
  if (_roots) {
    for (UITab *t in _roots) [t _apxSetOwner:nil group:nil];
    _roots = nil, _selected = nil, _overflows = _wasOver = NO;
  }
  _customizableViewControllers = [controllers copy];
  [self _apxTake:controllers];
}
- (void)_apxTake:(NSArray<UIViewController *> *)controllers {
  if (_tabBar.customizing) [_tabBar endCustomizingAnimated:NO];
  // One that is on its way in or out gets there before it goes.
  if (_move && !([controllers containsObject:_move.from] && [controllers containsObject:_move.to])) [_move finishNow];
  UIViewController *selected = _index < _tabs.count ? _tabs[_index] : nil;
  [self _apxTakeBack];
  for (UIViewController *vc in _tabs)
    if (![controllers containsObject:vc]) {
      [vc willMoveToParentViewController:nil];
      if ([self _apxInSwitch] && (vc == _shown || vc->_managed)) {  // it leaves when that is over
        if (!_leaving) _leaving = [NSMutableArray array];
        [_leaving addObject:vc];
        continue;
      }
      if (vc == _shown) {
        _shown = nil;
        apx_vc_take_out(vc, self, YES, NO);
      }
      if (vc->_parent == self) [vc _apxLeaveParent];
    }
  NSArray *old = _tabs;
  _tabs = [controllers copy];
  for (UIViewController *vc in _tabs) {
    BOOL added = ![old containsObject:vc];
    [self _apxAddChild:vc];
    if (added) [vc didMoveToParentViewController:self];
  }
  [self _apxHaveMore];
  [self _apxSyncItems];
  NSUInteger at = selected ? [_tabs indexOfObjectIdenticalTo:selected] : NSNotFound;
  if (at == NSNotFound) at = _tabs.count ? MIN(_index == NSNotFound ? 0 : _index, _tabs.count - 1) : NSNotFound;
  if (!_roots) [self _apxSelect:at animator:nil];
}
// A child is a tab: many apps make theirs in this way.
- (void)addChildViewController:(UIViewController *)child {
  if (!child || _roots || [_tabs containsObject:child]) [self _apxAddChild:child];
  else self.viewControllers = [_tabs ?: @[] arrayByAddingObject:child];
}
- (BOOL)_apxPlacesChildren { return YES; }
- (BOOL)_apxLetGoOf:(UIViewController *)child {
  if (_roots || ![_tabs containsObject:child]) return NO;
  NSMutableArray *rest = [_tabs mutableCopy];
  [rest removeObjectIdenticalTo:child];
  self.viewControllers = rest;
  return YES;
}
- (void)_apxSyncItems {
  NSMutableArray *items = [NSMutableArray array];
  if (_roots && !_overflows) for (UITab *t in [self _apxBottomTabs]) [items addObject:t._apxItem];
  else for (UIViewController *vc in _tabs) [items addObject:[self _apxItemOf:vc]];
  if ([self _apxOverflows]) {
    [items removeObjectsInRange:NSMakeRange(MOST - 1, items.count - (MOST - 1))];
    [items addObject:_more.tabBarItem];
  }
  // While the user moves them their order is the bar's own.
  if (!_tabBar.customizing && ![_tabBar.items isEqualToArray:items]) _tabBar.items = items;
  _tabBar.selectedItem = _roots && !(_overflows && [self _apxScreen] == _more) ? [self _apxIn:items for:_selected] : [self _apxScreen].tabBarItem;
}

// ---- More ----

- (BOOL)_apxOverflows { return _roots ? _overflows : _tabs.count > MOST && ![self _apxOnTop]; }  // a bar at the top scrolls
- (void)_apxHaveMore {
  _hadMore = [self _apxOverflows];
  if (!_hadMore) return;
  [self moreNavigationController];
  if (_more.parentViewController != self) {
    [self _apxAddChild:_more];
    [_more didMoveToParentViewController:self];
  }
  [_moreList.viewIfLoaded setNeedsLayout];
  if (_moreList.viewLoaded) [_moreList.tableView reloadData], [_moreList showEdit];
}
// The bar has gone to the top or to the bottom, where there is another room for tabs.
- (void)_apxFitMore {
  if (_roots || [self _apxOverflows] == _hadMore) return;
  [self _apxTakeBack];
  [self _apxHaveMore];
  NSUInteger at = _index < _tabs.count ? _index : _tabs.count && !_hadMore ? 0 : _index;
  _index = NSNotFound;
  [self _apxSelect:at animator:nil];
}
- (NSArray<UIViewController *> *)_apxRest {
  return [self _apxOverflows] ? [_tabs subarrayWithRange:NSMakeRange(MOST - 1, _tabs.count - (MOST - 1))] : @[];
}
// The child on the screen: the selected one, or More with it.
- (UIViewController *)_apxScreen {
  if ([self _apxOverflows] && (_index >= MOST - 1 || _index == NSNotFound)) return _more;
  return _index < _tabs.count ? _tabs[_index] : nil;
}
// A controller goes onto the stack of More; of a navigation controller, all that it shows.
- (void)_apxOpen:(UIViewController *)vc animated:(BOOL)animated {
  [self _apxTakeBack];
  _index = [_tabs indexOfObjectIdenticalTo:vc];
  NSMutableArray *stack = [NSMutableArray arrayWithObject:_moreList];
  if ([vc isKindOfClass:[UINavigationController class]]) {
    NSArray *shown = ((UINavigationController *)vc).viewControllers;
    _emptied = (UINavigationController *)vc;
    _emptiedRoot = shown.firstObject;
    [_emptied setViewControllers:@[] animated:NO];
    [stack addObjectsFromArray:shown];
  } else {
    [stack addObject:vc];
  }
  [_more setViewControllers:stack animated:animated];
  [self _apxSyncItems];
}
// What is on the stack of More goes back to where it came from.
- (void)_apxTakeBack {
  if (!_more) return;
  NSArray<UIViewController *> *stack = _more.viewControllers;
  if (stack.count > 1) [_more setViewControllers:@[ _moreList ] animated:NO];
  UINavigationController *nav = _emptied;
  _emptied = nil;
  if (nav && stack.count > 1)
    [nav setViewControllers:[stack subarrayWithRange:NSMakeRange(1, stack.count - 1)] animated:NO];
  else if (nav && _emptiedRoot) [nav setViewControllers:@[ _emptiedRoot ] animated:NO];
  _emptiedRoot = nil;
  for (UIViewController *vc in _tabs)
    if (vc.parentViewController != self) {
      [self _apxAddChild:vc];
      [vc didMoveToParentViewController:self];
    }
}
- (void)_apxListShown {
  if (_more.viewControllers.count > 1) return;
  _index = NSNotFound;
  [self _apxTakeBack];
}
- (NSUInteger)selectedIndex {
  if (!_roots) return _index;
  for (NSUInteger i = 0; i < _roots.count; i++) if (_selected && [_roots[i] _apxLeads:_selected]) return i;
  return NSNotFound;
}
- (void)setSelectedIndex:(NSUInteger)index {
  if (_roots) {
    if (index < _roots.count) self.selectedTab = _roots[index]._apxTarget;
    return;
  }
  if (index != NSNotFound && index >= _tabs.count && _tabs.count) return;
  if (!_tabs.count) {
    _index = index;
    return;
  }
  [self _apxSelect:index animator:nil];
}
- (UIViewController *)selectedViewController { return _index < _tabs.count ? _tabs[_index] : [self _apxScreen]; }
- (void)setSelectedViewController:(UIViewController *)vc {
  if (vc && vc == _more && [self _apxOverflows]) {
    [self _apxTakeBack];
    [self _apxSelect:NSNotFound animator:nil];
    return;
  }
  UITab *own = _roots && vc ? vc.tab : nil;
  if (own && own.tabBarController == self) return (void)(self.selectedTab = own);
  NSUInteger at = vc ? [_tabs indexOfObjectIdenticalTo:vc] : NSNotFound;
  if (vc && at == NSNotFound)
    [NSException
         raise:NSInvalidArgumentException
        format:
            @"-[UITabBarController setSelectedViewController:] only a view controller in the tab bar controller's list "
            @"of view controllers can be selected."];
  [self _apxSelect:at animator:nil];
}
- (void)_apxSelect:(NSUInteger)index animator:(id<UIViewControllerAnimatedTransitioning>)animator {
  BOOL again = index == _index && _more.viewControllers.count > 1;
  if (_tabBar.customizing) {  // the order may change
    UIViewController *vc = index < _tabs.count ? _tabs[index] : nil;
    [_tabBar endCustomizingAnimated:NO];
    if (vc) index = [_tabs indexOfObjectIdenticalTo:vc];
  }
  if (index != _index) [self _apxSetSmall:NO];
  _index = index;
  if (_roots && index < _tabs.count && [self _apxTabWith:_tabs[index]] && ![[self _apxTabWith:_tabs[index]] _apxLeads:_selected]) _selected = [self _apxTabWith:_tabs[index]]._apxTarget;
  if ([self _apxOverflows] && index != NSNotFound && index >= MOST - 1 && !again)
    [self _apxOpen:_tabs[index] animated:NO];
  [self _apxSyncItems];
  if (_view) [self _apxShowSelected:animator];
  apx_vc_status_bar_changed();
}
// While a switch begins or ends the app's code runs, which may select another tab or change the list. The switch goes
// on nevertheless, and the layout that follows it sees to the rest.
- (BOOL)_apxInSwitch { return _switching || _move._apxDone; }
- (void)_apxShowSelected:(id<UIViewControllerAnimatedTransitioning>)animator {
  if ([self _apxInSwitch]) return;
  _switching = YES;
  [self _apxSwitch:animator];
  _switching = NO;
  [self _apxSwitched];
}
- (void)_apxSwitched {
  for (UIViewController *vc in [_leaving copy]) {
    BOOL back = [_tabs containsObject:vc];
    if (vc == _shown && !back) continue;  // until the switch that follows
    [_leaving removeObjectIdenticalTo:vc];
    if (vc->_parent == self && !back) [vc _apxLeaveParent];
  }
  [_view setNeedsLayout];
}
- (void)_apxSwitch:(id<UIViewControllerAnimatedTransitioning>)animator {
  if (_shown != [self _apxScreen]) [_move finishNow];
  UIViewController *to, *from = _shown;
  do {  // a viewDidLoad may select another one, which is not on the screen then
    to = [self _apxScreen];
    if (to == from) return;
    [to loadViewIfNeeded];
  } while (to != [self _apxScreen]);
  _shown = to;
  BOOL seen = _appearance == ApxAppeared && from && !apx_vc_is_given_away(from, self) &&
              apx_vc_seen(from) == ApxAppeared && to;
  if (!seen) {
    apx_vc_take_out(from, self, NO, NO);
    if (to) apx_vc_show(to, self, _content, [self _apxFrameFor:to]);
    return;
  }
  // The new tab's controller hears first, unlike with a navigation controller.
  from->_managed = to->_managed = YES;
  if (!apx_vc_is_covered(to)) apx_vc_begin(to, YES, animator != nil);
  apx_vc_begin(from, NO, animator != nil);
  UIView *view = apx_vc_gather(to);
  apx_vc_place(to, [self _apxFrameFor:to]);
  void (^done)(BOOL) = ^(BOOL completed) {
    if (!completed) {  // a finger took it back
      apx_vc_begin(to, NO, YES);
      if (!apx_vc_is_covered(from)) apx_vc_begin(from, YES, YES);
      apx_vc_take_out(to, self, NO, YES);
      apx_vc_show(from, self, self->_content, view.frame);
      apx_vc_end(to);
      apx_vc_arrive(from);
      apx_vc_release(from), apx_vc_release(to);
      self->_move = nil;
      self->_shown = from;
      if (self->_roots) {
        UITab *was = self->_cameFrom, *with = [self _apxTabWith:from];
        self->_selected = (with && [with _apxLeads:was] ? was : with) ?: self->_selected;
        [self->_side choose:self->_selected];
      }
      self->_index = [self->_tabs indexOfObjectIdenticalTo:from];
      [self _apxSyncItems];
      return [self _apxSwitched];
    }
    apx_vc_show(to, self, self->_content, view.frame);
    apx_vc_take_out(from, self, ![self->_tabs containsObject:from], animator != nil);
    apx_vc_end(from);
    apx_vc_arrive(to);
    apx_vc_release(from), apx_vc_release(to);
    self->_move = nil;
    [self _apxSwitched];
  };
  if (!animator) {
    [_content addSubview:view];
    [_view setNeedsLayout];
    [_view layoutIfNeeded];
    done(YES);
    return;
  }
  ApxTransition *t = _move = [[ApxTransition alloc] init];
  t.from = from, t.to = to, t.fromView = apx_vc_gather(from), t.toView = view;
  t.container = _content;
  t.animates = YES;
  t.fromStart = t.fromEnd = t.toStart = t.toEnd = view.frame;
  t.animator = animator;
  id<UITabBarControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(tabBarController:interactionControllerForAnimationController:)]) t.interactor = [d tabBarController:self interactionControllerForAnimationController:animator];
  t.finished = done;
  [t run];
}
// Tapping the tab that is on goes back to its start.
- (void)_apxToStart:(UIViewController *)vc {
  if (![vc isKindOfClass:[UINavigationController class]]) return;
  UINavigationController *nav = (UINavigationController *)vc;
  if (nav.viewControllers.count > 1) return (void)[nav popToRootViewControllerAnimated:YES];
  [self _apxToTop:nav];
}
- (void)_apxToTop:(UINavigationController *)nav {
  UIScrollView *s = nav.topViewController.viewIfLoaded ? apx_vc_content_scroll(nav.topViewController) : nil;
  if (s.scrollsToTop) [s setContentOffset:CGPointMake(s.contentOffset.x, -s.adjustedContentInset.top) animated:YES];
}
- (void)tabBar:(UITabBar *)bar didSelectItem:(UITabBarItem *)item {
  if (_roots && ![self _apxIsSmall] && [self _apxTabOf:item]) return [self _apxPick:[self _apxTabOf:item]];
  NSUInteger at = [bar.items indexOfObjectIdenticalTo:item];
  if (at >= _tabs.count) return;
  if ([self _apxIsSmall]) return [self _apxSetSmall:NO];  // the one tab that it shows opens it again
  BOOL more = [self _apxOverflows] && at == MOST - 1;
  UIViewController *vc = more ? _more : _tabs[at], *before = [self _apxScreen];
  id<UITabBarControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(tabBarController:shouldSelectViewController:)] &&
      ![d tabBarController:self shouldSelectViewController:vc])
    return;
  if (vc == before) {
    [self _apxToStart:vc];
  } else {
    id<UIViewControllerAnimatedTransitioning> animator = nil;
    if ([d respondsToSelector:@selector(tabBarController:
                                  animationControllerForTransitionFromViewController:toViewController:)])
      animator = [d tabBarController:self
          animationControllerForTransitionFromViewController:before
                                            toViewController:vc];
    if (more) at = _more.viewControllers.count > 1 && _lastRest < _tabs.count ? _lastRest : NSNotFound;
    else if (_index != NSNotFound && _index >= MOST - 1) _lastRest = _index;  // More opens where it was left
    if (!more && (at = [_tabs indexOfObjectIdenticalTo:vc]) == NSNotFound) return;  // the delegate changed the list
    [self _apxSelect:at animator:animator];
  }
  if ([d respondsToSelector:@selector(tabBarController:didSelectViewController:)])
    [d tabBarController:self didSelectViewController:vc];
}
- (UINavigationController *)moreNavigationController {
  if (!_more) {
    _moreList = [[ApxMoreList alloc] initWithStyle:UITableViewStylePlain];
    _moreList.owner = self;
    _more = [[UINavigationController alloc] initWithRootViewController:_moreList];
    _more.tabBarItem = [[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemMore tag:0];
    _moreList.title = _more.tabBarItem.title;
  }
  return _more;
}
- (void)setCustomizableViewControllers:(NSArray<UIViewController *> *)controllers {
  _customizableViewControllers = [controllers copy];
  if (_moreList.viewLoaded) [_moreList showEdit];
}
// Those that the user may move are the tabs' controllers themselves; tabs as objects are arranged in the sidebar.
- (NSArray<UIViewController *> *)_apxChoices {
  NSMutableArray *all = [NSMutableArray array];
  if (!_roots) for (UIViewController *vc in _tabs) if ([_customizableViewControllers containsObject:vc]) [all addObject:vc];
  return all;
}
- (BOOL)_apxCanChoose { return ![self _apxOnTop] && [self _apxChoices].count > 0; }
- (void)_apxChoose {
  if (_tabBar.customizing || _tabBar.superview != _view || _tabBar.hidden || ![self _apxOverflows]) return;
  NSArray<UIViewController *> *choices = [self _apxChoices];
  id<UITabBarControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(tabBarController:willBeginCustomizingViewControllers:)])
    [d tabBarController:self willBeginCustomizingViewControllers:choices];
  NSMutableArray *items = [NSMutableArray array];
  for (UIViewController *vc in choices) [items addObject:[self _apxItemOf:vc]];
  __weak UITabBarController *me = self;
  [_tabBar _apxCustomize:items began:nil ends:^(BOOL changed, BOOL gone) { [me _apxChose:changed gone:gone]; }];
}
- (void)_apxChose:(BOOL)changed gone:(BOOL)gone {
  if (!gone && changed) {
    // A tab that came from the list and the one whose place it has have changed places.
    NSMutableArray<UIViewController *> *order = [_tabs mutableCopy];
    NSArray<UITabBarItem *> *items = _tabBar.items;
    for (NSUInteger to = 0; to < MOST - 1 && to < items.count; to++)
      for (NSUInteger from = to + 1; from < order.count; from++)
        if ([self _apxItemOf:order[from]] == items[to]) [order exchangeObjectAtIndex:to withObjectAtIndex:from];
    UIViewController *selected = _index < _tabs.count ? _tabs[_index] : nil;
    _tabs = [order copy];
    if (selected) _index = [_tabs indexOfObjectIdenticalTo:selected];
    [self _apxSyncItems];
    if (_moreList.viewLoaded) [_moreList.tableView reloadData];
  }
  if (gone) [self _apxSyncItems];  // what the app has changed meanwhile
  id<UITabBarControllerDelegate> d = _delegate;
  if (!gone && [d respondsToSelector:@selector(tabBarController:willEndCustomizingViewControllers:changed:)])
    [d tabBarController:self willEndCustomizingViewControllers:_tabs changed:changed];
  if (gone && [d respondsToSelector:@selector(tabBarController:didEndCustomizingViewControllers:changed:)])
    [d tabBarController:self didEndCustomizingViewControllers:_tabs changed:changed];
}

- (void)_apxPrepareToAppear {
  [self _apxArrange];
  if (_shown != [self _apxScreen] || !_shown) [self _apxShowSelected:nil];
}
- (UIViewController *)_apxTopChild { return [self _apxScreen]; }
- (id<UIViewControllerTransitionCoordinator>)transitionCoordinator {
  return _move && !_move._apxDone ? _move : [super transitionCoordinator];
}

// ---- The accessory, and a bar that gets out of the way (iOS 26) ----

- (void)setBottomAccessory:(UITabAccessory *)accessory { [self setBottomAccessory:accessory animated:NO]; }
- (void)setBottomAccessory:(UITabAccessory *)accessory animated:(BOOL)animated {
  if (accessory == _bottomAccessory) return;
  _bottomAccessory = accessory;
  UIView *old = _plate, *content = accessory.contentView;
  _plate = content ? [[ApxTabAccessoryPlate alloc] initWithView:content] : nil;
  if (!_view) return;
  [self _apxPlaceAccessory];
  [_view setNeedsLayout];
  if (!animated || !_view.window) return [old removeFromSuperview];
  _plate.alpha = 0;
  [UIView animateWithDuration:.25 animations:^{
    old.alpha = 0;
    self->_plate.alpha = 1;
    [self->_view layoutIfNeeded];
  } completion:^(BOOL finished) { [old removeFromSuperview]; }];
}
- (BOOL)_apxIsSmall { return _small && ![self _apxBarGone] && _view.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPhone; }
- (void)_apxPlaceAccessory {
  if (!_plate) return;
  if (_plate.superview != _view) [_view insertSubview:_plate aboveSubview:_tabBar];
  BOOL small = [self _apxIsSmall];
  UITabAccessoryEnvironment now = small ? UITabAccessoryEnvironmentInline : UITabAccessoryEnvironmentRegular;
  if (_plate.traitCollection.tabAccessoryEnvironment != now) [(id<UIMutableTraits>)_plate.traitOverrides setNSIntegerValue:now forTrait:UITraitTabAccessoryEnvironment.class];
  CGRect bar = _tabBar.frame;
  if ([self _apxOnTop]) {  // UNDOCUMENTED: its place under a bar at the top
    CGRect r = [self _apxRoom];
    double w = MIN(420, r.size.width - 32);
    _plate.frame = CGRectMake(CGRectGetMidX(r) - w / 2, CGRectGetMaxY(r) - _view.safeAreaInsets.bottom - 56, w, 48);
    return;
  }
  double from = bar.origin.x + (small ? 80 : 16);
  if (apx_right_to_left(_view)) from = bar.origin.x + 16;
  _plate.frame = CGRectMake(from, small ? bar.origin.y + 2 : bar.origin.y - 56, bar.size.width - (small ? 96 : 32), small ? 40 : 48);
}
- (void)setTabBarMinimizeBehavior:(UITabBarMinimizeBehavior)behavior {
  _tabBarMinimizeBehavior = behavior;
  if (behavior == UITabBarMinimizeBehaviorAutomatic || behavior == UITabBarMinimizeBehaviorNever) [self _apxSetSmall:NO];
}
- (void)_apxSetSmall:(BOOL)small {
  if (small == _small) return;
  _small = small;
  if (!_view.window) return [_view setNeedsLayout];
  [UIView animateWithDuration:.25 animations:^{
    self->_tabBar._apxIsSmall = [self _apxIsSmall];
    [self->_tabBar layoutIfNeeded];
    [self _apxLayoutContainer];
    [self->_plate layoutIfNeeded];
  }];
}
// UNDOCUMENTED: how far a finger has to go; here a few points, and at its end the content brings the bar back.
- (void)_apxTabScrolled:(UIScrollView *)s {
  if (_tabBarMinimizeBehavior != UITabBarMinimizeBehaviorOnScrollDown && _tabBarMinimizeBehavior != UITabBarMinimizeBehaviorOnScrollUp) return;
  // Up to where the content ends below the small bar: it moves back by the rest when the bar becomes small, which is no scrolling.
  double under = s.adjustedContentInset.bottom - ([self _apxIsSmall] ? 0 : 5 + (_plate ? 56 : 0));
  double y = s.contentOffset.y, top = -s.adjustedContentInset.top, end = MAX(top, s.contentSize.height + under - s.bounds.size.height);
  if (s != _follows) _follows = s, _at = _turned = y;
  if (!s.tracking && !s.decelerating) return (void)(_at = _turned = y);
  y = MAX(top, MIN(end, y));
  if ((y - _at) * (_at - _turned) < 0) _turned = _at;
  _at = y;
  if (fabs(y - _turned) < 12) return;
  BOOL down = y > _turned, small = down == (_tabBarMinimizeBehavior == UITabBarMinimizeBehaviorOnScrollDown);
  if (_tabBarMinimizeBehavior == UITabBarMinimizeBehaviorOnScrollDown ? y <= top + 1 : y >= end - 1) small = NO;
  [self _apxSetSmall:small];
}
- (void)_apxScrolled:(UIScrollView *)scroll { [self _apxTabScrolled:scroll]; }

// ---- Layout ----

- (BOOL)_apxBarGone { return _tabBar.hidden || [[self _apxScreen] _apxHidesBottomBar]; }
// Documented: since iOS 18 an iPad has it at the top, in a row with the navigation bar.
- (BOOL)_apxOnTop {
  UITraitCollection *t = (_view ?: UIScreen.mainScreen).traitCollection;
  if (t.userInterfaceIdiom != UIUserInterfaceIdiomPad || t.horizontalSizeClass != UIUserInterfaceSizeClassRegular) return NO;
  return _roots || UIDevice.currentDevice.systemVersion.integerValue >= 18;
}
- (double)_apxSideWidth { return MIN(320, _view.bounds.size.width / 2); }  // UNDOCUMENTED
- (BOOL)_apxTiles {
  UITabBarControllerSidebarLayout l = _sidebar.preferredLayout;
  return l == UITabBarControllerSidebarLayoutTile || (l == UITabBarControllerSidebarLayoutAutomatic && _view.bounds.size.width > _view.bounds.size.height);
}
// A navigation bar at the top of what is shown has the tabs in its row.
static BOOL has_bar(UIViewController *vc) {
  if (!vc.viewIfLoaded) return NO;
  if ([vc isKindOfClass:[UINavigationController class]] && !((UINavigationController *)vc).navigationBarHidden) return YES;
  if ([vc isKindOfClass:[UINavigationController class]]) return has_bar(((UINavigationController *)vc).topViewController);
  for (UIViewController *c in vc.childViewControllers) {
    UIView *v = c.viewIfLoaded;
    if (!v.superview || ![v isDescendantOfView:vc.view]) continue;
    CGRect f = [vc.view convertRect:v.bounds fromView:v];
    if (f.origin.y <= 0.5 && f.size.width >= vc.view.bounds.size.width / 2 && has_bar(c)) return YES;
  }
  return NO;
}
- (double)_apxBarHeight { return ([self _apxIsSmall] ? 44 : 49) + _view.safeAreaInsets.bottom; }
- (CGRect)_apxFrameFor:(UIViewController *)vc {
  CGRect b = _content.bounds;
  if (![self _apxOnTop] && ![self _apxBarGone] && !_tabBar.translucent && !vc.extendedLayoutIncludesOpaqueBars)
    b.size.height -= [self _apxBarHeight];
  return b;
}
- (UIEdgeInsets)_apxInsetsForChild:(UIViewController *)child inherited:(UIEdgeInsets)i {
  if ([self _apxOnTop]) {
    BOOL side = self._apxShowsSide;
    if (side && ![self _apxTiles]) {
      double w = [self _apxSideWidth];
      if (apx_right_to_left(_view)) i.right = MAX(i.right, w);
      else i.left = MAX(i.left, w);
    }
    if ((!side || _isEditing) && ![self _apxBarGone] && !has_bar(child)) i.top += TOP;
    if (_plate && !_plate.hidden) i.bottom += 56;
    return i;
  }
  if ([self _apxBarGone]) return i;
  CGRect f = [self _apxFrameFor:child];
  i.bottom = MAX(0, [self _apxBarHeight] + (_plate && ![self _apxIsSmall] ? 56 : 0) - (_view.bounds.size.height - CGRectGetMaxY(f)));
  return i;
}
- (void)_apxLayoutContainer {
  [self _apxArrange];
  [self _apxFitMore];
  if (_shown != [self _apxScreen]) [self _apxShowSelected:nil];
  BOOL top = [self _apxOnTop];
  _content.frame = [self _apxRoom];
  if (_shown && !_move && !apx_vc_is_elsewhere(_shown, self)) apx_vc_place(_shown, [self _apxFrameFor:_shown]);
  [_shown.viewIfLoaded _apxInvalidateSafeArea];
  CGRect b = _view.bounds;
  double h = [self _apxBarHeight];
  // A pushed controller that hides the bar takes it along to the left.
  BOOL gone = [[self _apxScreen] _apxHidesBottomBar];
  CGRect f = CGRectMake(gone ? (apx_right_to_left(_view) ? b.size.width : -b.size.width) : 0, b.size.height - h,
                        b.size.width, h);
  if (top) f = CGRectMake(0, b.size.height, b.size.width, h);  // the bar at the bottom is there for apps that ask it for something
  if (_tabBar.accessibilityElementsHidden != top) _tabBar.accessibilityElementsHidden = top;
  [self _apxPlaceTop:top];
  if (!CGRectEqualToRect(_tabBar.frame, f)) _tabBar.frame = f;
  _tabBar._apxIsSmall = [self _apxIsSmall];
  UIViewController *seen = [_shown isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)_shown).topViewController : _shown;
  apx_set_edge(_tabBar, seen.viewIfLoaded ? apx_vc_content_scroll(seen).bottomEdgeEffect : nil);
  _plate.hidden = _tabBar.hidden;
  [self _apxPlaceAccessory];
  if (_tabBarMinimizeBehavior == UITabBarMinimizeBehaviorOnScrollDown || _tabBarMinimizeBehavior == UITabBarMinimizeBehaviorOnScrollUp)
    if (_shown && ![_shown isKindOfClass:[UINavigationController class]]) apx_vc_watch_scroll(apx_vc_content_scroll(_shown), self);
}
- (void)_apxItemChanged {
  [self _apxFollowStack];
  if (_tabs) [self _apxSyncItems];
  [_view setNeedsLayout];
}

// ---- Status bar and orientation ----

- (UIViewController *)childViewControllerForStatusBarStyle { return [self _apxScreen]; }
- (UIViewController *)childViewControllerForStatusBarHidden { return [self _apxScreen]; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  id<UITabBarControllerDelegate> d = _delegate;
  return [d respondsToSelector:@selector(tabBarControllerSupportedInterfaceOrientations:)]
             ? [d tabBarControllerSupportedInterfaceOrientations:self] : [super supportedInterfaceOrientations];
}
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation {
  id<UITabBarControllerDelegate> d = _delegate;
  return [d respondsToSelector:@selector(tabBarControllerPreferredInterfaceOrientationForPresentation:)]
             ? [d tabBarControllerPreferredInterfaceOrientationForPresentation:self] : [super preferredInterfaceOrientationForPresentation];
}

#include "TabObjects.inc.h"
@end
