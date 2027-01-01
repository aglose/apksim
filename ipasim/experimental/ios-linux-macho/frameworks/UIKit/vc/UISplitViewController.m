// Split view controllers. In a compact width everything is in one navigation controller; in a regular one the columns
// stand side by side, or the first ones lie over the last.
#import "../controls/Bars_Private.h"
#import "VC_Private.h"
#include <math.h>

const CGFloat UISplitViewControllerAutomaticDimension = -CGFLOAT_MAX;

typedef UISplitViewControllerDisplayMode Mode;
typedef UISplitViewControllerColumn Column;
enum {
  PRIMARY = UISplitViewControllerColumnPrimary,
  MIDDLE = UISplitViewControllerColumnSupplementary,
  SECONDARY = UISplitViewControllerColumnSecondary,
  ONLY = UISplitViewControllerDisplayModeSecondaryOnly,
};

@implementation UISplitViewController {
  NSMutableDictionary<NSNumber *, UIViewController *> *_columns;      // as the app set them
  NSMutableDictionary<NSNumber *, UINavigationController *> *_wraps;  // for those that are no navigation controllers
  NSArray<UIViewController *> *_controllers;                          // of the style without columns
  UIViewController *_main;                                            // collapsed: what fills the view
  NSMutableArray<NSArray *> *_moved;  // collapsed: navigation controllers and what they gave to the one of _main
  UIBarButtonItem *_modeItem;
  __weak UINavigationItem *_modeItemHost;
  BOOL _stale, _expanded, _ever;
  // Expanded.
  Mode _mode, _chosen;  // what is shown; what the user or showColumn: asked for, until the device turns
  BOOL _wide;
  NSMutableArray<UIView *> *_lines;
  UIView *_shade;
  UIScreenEdgePanGestureRecognizer *_edge;
  double _widths[2];
}
- (instancetype)initWithStyle:(UISplitViewControllerStyle)style {
  if ((self = [self initWithNibName:nil bundle:nil])) _style = style;
  return self;
}
- (void)_apxStart {
  _columns = [NSMutableDictionary dictionary];
  _wraps = [NSMutableDictionary dictionary];
  _moved = [NSMutableArray array];
  _lines = [NSMutableArray array];
  _presentsWithGesture = _showsSecondaryOnlyButton = YES;
  _preferredPrimaryColumnWidth = _preferredPrimaryColumnWidthFraction = _minimumPrimaryColumnWidth =
      _maximumPrimaryColumnWidth = UISplitViewControllerAutomaticDimension;
  _preferredSupplementaryColumnWidth = _preferredSupplementaryColumnWidthFraction = _minimumSupplementaryColumnWidth =
      _maximumSupplementaryColumnWidth = UISplitViewControllerAutomaticDimension;
  _stale = YES;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) [self _apxStart];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxStart];
    NSArray *children = [c decodeObjectForKey:@"UIViewControllers"] ?: [c decodeObjectForKey:@"UIChildViewControllers"];
    if (children.count) self.viewControllers = children;
  }
  return self;
}
- (void)loadView {
  ApxContainerView *v = [[ApxContainerView alloc] initWithFrame:UIScreen.mainScreen.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  v.clipsToBounds = YES;
  _edge = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxEdgePan:)];
  [v addGestureRecognizer:_edge];
  self.view = v;
}

// ---- What is in which column ----

- (BOOL)_apxOld { return _style == UISplitViewControllerStyleUnspecified; }
- (UIViewController *)_apxAt:(Column)column {  // as the app gave it
  if (![self _apxOld]) return _columns[@(column)];
  if (column == PRIMARY) return _controllers.firstObject;
  return column == SECONDARY && _controllers.count > 1 ? _controllers[1] : nil;
}
// As it is on the screen: columns always have a navigation controller.
- (UIViewController *)_apxShownAt:(Column)column {
  UIViewController *vc = [self _apxAt:column];
  if (!vc || [self _apxOld] || [vc isKindOfClass:[UINavigationController class]]) return vc;
  UINavigationController *nav = _wraps[@(column)];
  if (!nav || (!nav.viewControllers.count && !vc.navigationController))
    _wraps[@(column)] = nav = [[UINavigationController alloc] initWithRootViewController:vc];
  return nav;
}
- (void)_apxChanged {
  _stale = YES;
  if (_view) [_view setNeedsLayout];
  if (_ever && _view.window) [self _apxArrange];
}
- (void)setViewController:(UIViewController *)vc forColumn:(Column)column {
  if ([self _apxOld])
    [NSException
         raise:NSInternalInconsistencyException
        format:@"-[UISplitViewController setViewController:forColumn:] is not supported for a split view controller "
               @"with an unspecified style."];
  if (_columns[@(column)] == vc) return;
  [self _apxGiveBack];
  if (_expanded) [self _apxLeave:[self _apxShownAt:column]];
  [_wraps removeObjectForKey:@(column)];
  _columns[@(column)] = vc;
  [self _apxChanged];
}
- (UIViewController *)viewControllerForColumn:(Column)column { return [self _apxAt:column]; }
- (NSArray<UIViewController *> *)viewControllers {
  if (_ever && !_expanded) return _main ? @[ _main ] : @[];
  if ([self _apxOld]) return _controllers ?: @[];
  NSMutableArray *all = [NSMutableArray array];
  for (int c = PRIMARY; c <= SECONDARY; c++)
    if (_columns[@(c)]) [all addObject:[self _apxShownAt:c]];
  return all;
}
- (void)setViewControllers:(NSArray<UIViewController *> *)controllers {
  [self _apxGiveBack];
  if (_expanded)
    for (UIViewController *old in _controllers)
      if (![controllers containsObject:old]) [self _apxLeave:old];
  _controllers = [controllers copy];
  [self _apxChanged];
}
- (BOOL)_apxPlacesChildren { return YES; }
- (void)_apxLeave:(UIViewController *)child {
  if (child.parentViewController != self) return;
  [child willMoveToParentViewController:nil];
  apx_vc_take_out(child, self, NO, NO);
  [child removeFromParentViewController];
}

- (BOOL)isCollapsed { return !_expanded; }
- (BOOL)_apxRegular { return self.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular; }
- (void)_apxArrange {
  if ([self _apxRegular]) {
    if (!_expanded || _stale) [self _apxExpand];
  } else if (_expanded || _stale) {
    [self _apxCollapse];
  }
}
- (void)_apxPrepareToAppear { [self _apxArrange]; }
- (void)_apxLayoutContainer {
  [self _apxArrange];
  if (_expanded) [self _apxLayoutColumns];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  if (_ever && [self _apxRegular] != _expanded) [_view setNeedsLayout];
}
- (UIViewController *)_apxTopChild { return _expanded ? [self _apxShownAt:SECONDARY] : _main; }

// ---- Collapsed ----

- (void)_apxPush:(UIViewController *)vc animated:(BOOL)animated {
  UINavigationController *nav =
      [_main isKindOfClass:[UINavigationController class]] ? (UINavigationController *)_main : nil;
  if (!vc || !nav) return;
  NSArray<UIViewController *> *more = @[ vc ];
  if ([vc isKindOfClass:[UINavigationController class]]) {
    UINavigationController *from = (UINavigationController *)vc;
    more = from.viewControllers;
    if (more.count) {
      for (NSArray *old in [_moved copy]) if (old[0] == from) [_moved removeObject:old];
      [_moved addObject:@[ from, more ]];
      [from setViewControllers:@[] animated:NO];
    } else {
      for (NSArray *old in _moved) if (old[0] == from) more = old[1];
    }
  }
  NSMutableArray *stack = [nav.viewControllers mutableCopy];
  // Controllers of the column that are there already are what the user goes back to.
  for (UIViewController *v in more)
    if ([stack containsObject:v])
      [stack removeObjectsInRange:NSMakeRange([stack indexOfObject:v], stack.count - [stack indexOfObject:v])];
  [stack addObjectsFromArray:more];
  [nav setViewControllers:stack animated:animated];
}
// The controllers that came from other navigation controllers go back there, with what was pushed on top of them.
- (void)_apxGiveBack {
  UINavigationController *nav =
      [_main isKindOfClass:[UINavigationController class]] ? (UINavigationController *)_main : nil;
  for (NSArray *m in _moved.reverseObjectEnumerator) {
    UINavigationController *from = m[0];
    NSArray<UIViewController *> *gave = m[1], *stack = nav.viewControllers;
    NSUInteger at = [stack indexOfObjectIdenticalTo:gave[0]];
    if (at != NSNotFound && at > 0) {
      gave = [stack subarrayWithRange:NSMakeRange(at, stack.count - at)];
      [nav setViewControllers:[stack subarrayWithRange:NSMakeRange(0, at)] animated:NO];
    }
    if (!from.viewControllers.count) [from setViewControllers:gave animated:NO];
  }
  [_moved removeAllObjects];
}
static UITraitCollection *environment(UISplitViewControllerLayoutEnvironment e) {
  return [UITraitCollection traitCollectionWithTraits:^(id<UIMutableTraits> t) { t.splitViewControllerLayoutEnvironment = e; }];
}
- (void)_apxCollapse {
  BOOL was = _expanded;
  _stale = _expanded = NO;
  _ever = YES;
  [self _apxGiveBack];
  _modeItem.hidden = YES;
  _edge.enabled = NO;
  [_shade removeFromSuperview];
  for (UIView *line in _lines) [line removeFromSuperview];
  if (was)
    for (int c = PRIMARY; c <= SECONDARY; c++) {
      UIViewController *vc = [self _apxShownAt:c];
      [self _apxSetOwnTraits:nil forChild:vc];
      vc.viewIfLoaded.layer.shadowOpacity = 0;
      [self _apxLeave:vc];
    }
  id<UISplitViewControllerDelegate> d = _delegate;
  UIViewController *primary = [self _apxAt:PRIMARY], *middle = [self _apxAt:MIDDLE],
                   *secondary = [self _apxAt:SECONDARY], *compact = _columns[@(UISplitViewControllerColumnCompact)];
  UIViewController *main = compact;
  if (!main && [(NSObject *)d respondsToSelector:@selector(primaryViewControllerForCollapsingSplitViewController:)])
    main = [d primaryViewControllerForCollapsingSplitViewController:self];
  if (!main)
    main = [self _apxOld] ? primary : [self _apxShownAt:primary ? PRIMARY : middle ? MIDDLE : SECONDARY];
  if (main != _main || main.parentViewController != self) {
    [self _apxLeave:_main];
    _main = main;
    if (main) {
      [self addChildViewController:main];
      [self _apxSetOwnTraits:environment(UISplitViewControllerLayoutEnvironmentCollapsed) forChild:main];
      apx_vc_show(main, self, _view, _view.bounds);
      main.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
      [main didMoveToParentViewController:self];
    }
  }
  if (!compact && secondary && (primary || middle) && primary != secondary) {
    if ([self _apxOld]) {
      if (![(NSObject *)d respondsToSelector:@selector(splitViewController:
                                                 collapseSecondaryViewController:ontoPrimaryViewController:)] ||
          ![d splitViewController:self collapseSecondaryViewController:secondary ontoPrimaryViewController:primary])
        [self _apxPush:secondary animated:NO];
    } else {
      Column top = SECONDARY;
      if ([(NSObject *)d respondsToSelector:@selector(splitViewController:topColumnForCollapsingToProposedTopColumn:)])
        top = [d splitViewController:self topColumnForCollapsingToProposedTopColumn:top];
      if (primary && middle && top != PRIMARY) [self _apxPush:[self _apxShownAt:MIDDLE] animated:NO];
      if (top == SECONDARY) [self _apxPush:[self _apxShownAt:SECONDARY] animated:NO];
    }
  }
  if (was && [(NSObject *)d respondsToSelector:@selector(splitViewControllerDidCollapse:)])
    [d splitViewControllerDidCollapse:self];
}

// ---- Expanded ----

- (void)_apxExpand {
  BOOL was = _expanded, before = _ever;
  UIViewController *main = _main;
  id<UISplitViewControllerDelegate> d = _delegate;
  if (before && !was && [self _apxOld] && main) {
    UIViewController *own = nil;
    if ([(NSObject *)d respondsToSelector:@selector(splitViewController:
                                              separateSecondaryViewControllerFromPrimaryViewController:)])
      own = [d splitViewController:self separateSecondaryViewControllerFromPrimaryViewController:main];
    if (own && _controllers.count) {
      [_moved removeAllObjects];
      _controllers = @[ _controllers[0], own ];
    }
  }
  [self _apxGiveBack];
  _stale = NO;
  _expanded = _ever = YES;
  _main = nil;
  if (main && main != [self _apxShownAt:PRIMARY] && main != [self _apxShownAt:MIDDLE] &&
      main != [self _apxShownAt:SECONDARY])
    [self _apxLeave:main];
  UITraitCollection *wide = environment(UISplitViewControllerLayoutEnvironmentExpanded), *narrow =
      [wide traitCollectionByModifyingTraits:^(id<UIMutableTraits> t) { t.horizontalSizeClass = UIUserInterfaceSizeClassCompact; }];
  for (int c = PRIMARY; c <= SECONDARY; c++) {
    UIViewController *vc = [self _apxShownAt:c];
    if (!vc) continue;
    if (vc.parentViewController != self) {
      // One without a navigation controller of its own was pushed as it is.
      UINavigationController *nav = vc.navigationController;
      NSMutableArray *rest = [nav.viewControllers mutableCopy];
      [rest removeObjectIdenticalTo:vc];
      if (rest.count && rest.count < nav.viewControllers.count) [nav setViewControllers:rest animated:NO];
      [self addChildViewController:vc];
      [vc didMoveToParentViewController:self];
    }
    [self _apxSetOwnTraits:c == SECONDARY ? wide : narrow forChild:vc];
    vc.view.autoresizingMask = UIViewAutoresizingNone;
  }
  _modeItem.hidden = NO;
  _wide = _view.bounds.size.width > _view.bounds.size.height;
  _mode = [self _apxResolve];
  if (before && !was &&
      [(NSObject *)d respondsToSelector:@selector(splitViewController:displayModeForExpandingToProposedDisplayMode:)])
    _mode = _chosen = [d splitViewController:self displayModeForExpandingToProposedDisplayMode:_mode];
  [_view setNeedsLayout];
  if (before && !was && [(NSObject *)d respondsToSelector:@selector(splitViewControllerDidExpand:)])
    [d splitViewControllerDidExpand:self];
}
- (BOOL)_apxThree { return [self _apxAt:MIDDLE] != nil; }
static BOOL over(Mode m) {
  return m == UISplitViewControllerDisplayModeOneOverSecondary || m == UISplitViewControllerDisplayModeTwoOverSecondary;
}
static BOOL two(Mode m) {
  return m == UISplitViewControllerDisplayModeTwoOverSecondary ||
         m == UISplitViewControllerDisplayModeTwoBesideSecondary ||
         m == UISplitViewControllerDisplayModeTwoDisplaceSecondary;
}
- (BOOL)_apxShows:(Column)c in:(Mode)m {
  if (c == SECONDARY) return YES;
  if (m == ONLY || ![self _apxAt:c]) return NO;
  return ![self _apxThree] || c == MIDDLE || two(m);
}
// The mode for this size: what was asked for, else side by side where there is room.
- (Mode)_apxResolve {
  if (![self _apxAt:PRIMARY] && ![self _apxAt:MIDDLE]) return ONLY;
  Mode m = _chosen ?: _preferredDisplayMode;
  BOOL lies = _preferredSplitBehavior == UISplitViewControllerSplitBehaviorOverlay;
  if (m == UISplitViewControllerDisplayModeAutomatic)
    m = _wide && !lies ? UISplitViewControllerDisplayModeOneBesideSecondary : ONLY;
  if (![self _apxThree] && two(m))
    m = over(m) ? UISplitViewControllerDisplayModeOneOverSecondary : UISplitViewControllerDisplayModeOneBesideSecondary;
  return m;
}
- (Mode)displayMode { return _expanded ? _mode : ONLY; }
- (UISplitViewControllerSplitBehavior)splitBehavior {
  if (_preferredSplitBehavior) return _preferredSplitBehavior;
  return _wide ? UISplitViewControllerSplitBehaviorTile : UISplitViewControllerSplitBehaviorOverlay;
}
static double column_width(double all, double preferred, double fraction, double least, double most, double usual) {
  double none = UISplitViewControllerAutomaticDimension;
  double w = preferred != none ? preferred : fraction != none && fraction > 0 ? all * fraction : MIN(usual, all * 0.4);
  if (preferred == none) w = MIN(w, most != none ? most : MAX(usual, 0));
  else if (most != none) w = MIN(w, most);
  if (least != none) w = MAX(w, least);
  return round(MIN(w, all));
}
- (CGFloat)primaryColumnWidth {
  if (!_expanded) return UISplitViewControllerAutomaticDimension;
  return column_width(_view.bounds.size.width, _preferredPrimaryColumnWidth, _preferredPrimaryColumnWidthFraction,
                      _minimumPrimaryColumnWidth, _maximumPrimaryColumnWidth, 320);
}
- (CGFloat)supplementaryColumnWidth {
  if (!_expanded || ![self _apxThree]) return UISplitViewControllerAutomaticDimension;
  return column_width(_view.bounds.size.width, _preferredSupplementaryColumnWidth,
                      _preferredSupplementaryColumnWidthFraction, _minimumSupplementaryColumnWidth,
                      _maximumSupplementaryColumnWidth, 320);
}
// Where a column is in a mode; those that are not shown wait outside the edge they come from.
- (CGRect)_apxFrameOf:(Column)c in:(Mode)m {
  CGRect b = _view.bounds;
  double first = [self _apxShows:PRIMARY in:m] ? self.primaryColumnWidth : 0,
         next = [self _apxShows:MIDDLE in:m] ? self.supplementaryColumnWidth : 0, hair = 1 / UIScreen.mainScreen.scale;
  double x, w;
  if (c == SECONDARY) {
    x = over(m) || m == ONLY ? 0 : first + next + (first > 0 ? hair : 0) + (next > 0 ? hair : 0);
    w = b.size.width - x;
  } else if (c == MIDDLE) {
    w = self.supplementaryColumnWidth;
    x = next > 0 ? first + (first > 0 ? hair : 0) : -w - 20;
  } else {
    w = self.primaryColumnWidth;
    x = first > 0 ? 0 : -w - 20;
  }
  BOOL right = apx_right_to_left(_view) != (_primaryEdge == UISplitViewControllerPrimaryEdgeTrailing);
  return CGRectMake(right ? b.size.width - x - w : x, 0, w, b.size.height);
}
- (void)_apxLayoutColumns {
  BOOL wide = _view.bounds.size.width > _view.bounds.size.height;
  if (wide != _wide) {
    _wide = wide;
    _chosen = UISplitViewControllerDisplayModeAutomatic;
    Mode m = [self _apxResolve];
    if (m != _mode) [self _apxTell:m];
    _mode = m;
  }
  BOOL right = apx_right_to_left(_view) != (_primaryEdge == UISplitViewControllerPrimaryEdgeTrailing);
  _edge.edges = right ? UIRectEdgeRight : UIRectEdgeLeft;
  _edge.enabled = _presentsWithGesture && _mode == ONLY && ([self _apxAt:PRIMARY] || [self _apxAt:MIDDLE]);
  [self _apxPlace:_mode];
  for (int c = PRIMARY; c < SECONDARY; c++)  // after an animation, or without one
    if (![self _apxShows:c in:_mode] && !UIView.inheritedAnimationDuration)
      [apx_vc_gather([self _apxShownAt:c]) removeFromSuperview];
  [self _apxPlaceItem];
}
- (void)_apxPlace:(Mode)m {
  if (!_shade) {
    _shade = [[UIView alloc] initWithFrame:CGRectZero];
    _shade.backgroundColor = UIColor.blackColor;
    _shade.alpha = 0;
    [_shade addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxAway)]];
  }
  UIViewController *last = [self _apxShownAt:SECONDARY];
  [last loadViewIfNeeded];
  UIView *all = apx_vc_gather(last);
  if (all && all.superview != _view) [_view insertSubview:all atIndex:0];
  if (last) apx_vc_place(last, [self _apxFrameOf:SECONDARY in:m]);
  if (_shade.superview != _view) [_view addSubview:_shade];
  _shade.frame = _view.bounds;
  _shade.alpha = over(m) ? 0.1 : 0;
  _shade.userInteractionEnabled = over(m);
  double hair = 1 / UIScreen.mainScreen.scale;
  while (_lines.count < 2) {
    UIView *line = [[UIView alloc] initWithFrame:CGRectZero];
    line.backgroundColor = UIColor.separatorColor;
    [_lines addObject:line];
  }
  for (int c = MIDDLE; c >= PRIMARY; c--) {
    UIViewController *vc = [self _apxShownAt:c];
    BOOL on = [self _apxShows:c in:m];
    UIView *line = _lines[c];
    if (on) [vc loadViewIfNeeded];
    all = apx_vc_gather(vc);
    if (!all || (!on && !all.superview)) {
      [line removeFromSuperview];
      continue;
    }
    if (all.superview != _view) [_view addSubview:all];
    [_view bringSubviewToFront:all];
    CGRect f = [self _apxFrameOf:c in:m];
    apx_vc_place(vc, f);
    BOOL left = f.origin.x < [self _apxFrameOf:SECONDARY in:ONLY].size.width / 2 && _primaryEdge == 0;
    line.frame = CGRectMake(left ? CGRectGetMaxX(f) : f.origin.x - hair, 0, hair, f.size.height);
    if (line.superview != _view) [_view addSubview:line];
    [_view bringSubviewToFront:line];
  }
}

// ---- Changing what is shown ----

- (void)_apxTell:(Mode)m {
  id<UISplitViewControllerDelegate> d = _delegate;
  if ([(NSObject *)d respondsToSelector:@selector(splitViewController:willChangeToDisplayMode:)])
    [d splitViewController:self willChangeToDisplayMode:m];
  for (int c = PRIMARY; c < SECONDARY && ![self _apxOld]; c++) {
    BOOL now = [self _apxShows:c in:_mode], then = [self _apxShows:c in:m];
    if (then && !now && [(NSObject *)d respondsToSelector:@selector(splitViewController:willShowColumn:)])
      [d splitViewController:self willShowColumn:c];
    if (!then && now && [(NSObject *)d respondsToSelector:@selector(splitViewController:willHideColumn:)])
      [d splitViewController:self willHideColumn:c];
  }
}
- (void)_apxGo:(Mode)m {
  if (!_expanded || m == _mode) return;
  Mode before = _mode;
  [self _apxTell:m];
  _mode = m;
  if (!_view.window || !UIView.areAnimationsEnabled) {
    [_view setNeedsLayout];
    return;
  }
  // The columns that come start outside.
  [UIView performWithoutAnimation:^{
    for (int c = PRIMARY; c < SECONDARY; c++)
      if ([self _apxShows:c in:m] && ![self _apxShows:c in:before]) {
        UIViewController *vc = [self _apxShownAt:c];
        [vc loadViewIfNeeded];
        [self->_view addSubview:apx_vc_gather(vc)];
        apx_vc_place(vc, [self _apxFrameOf:c in:before]);
        [vc.view layoutIfNeeded];
      }
  }];
  [UIView animateWithDuration:0.3 animations:^{ [self _apxPlace:m]; }
                   completion:^(BOOL finished) { [self->_view setNeedsLayout]; }];
}
- (void)setPreferredDisplayMode:(Mode)mode {
  _preferredDisplayMode = mode;
  _chosen = UISplitViewControllerDisplayModeAutomatic;
  if (_expanded) [self _apxGo:[self _apxResolve]];
}
- (void)_apxAway {
  _chosen = ONLY;
  [self _apxGo:ONLY];
}
- (void)_apxEdgePan:(UIScreenEdgePanGestureRecognizer *)pan {
  if (pan.state != UIGestureRecognizerStateBegan || _mode != ONLY) return;
  [self _apxGo:_chosen = [self _apxOne]];
}
// One more column or one less: beside the last or over it, as the others are now.
- (BOOL)_apxLies {
  if (_mode != ONLY) return over(_mode);
  return self.splitBehavior == UISplitViewControllerSplitBehaviorOverlay;
}
- (Mode)_apxOne {
  return [self _apxLies] ? UISplitViewControllerDisplayModeOneOverSecondary
                         : UISplitViewControllerDisplayModeOneBesideSecondary;
}
- (Mode)_apxTwo {
  if ([self _apxLies]) return UISplitViewControllerDisplayModeTwoOverSecondary;
  return self.splitBehavior == UISplitViewControllerSplitBehaviorDisplace
             ? UISplitViewControllerDisplayModeTwoDisplaceSecondary
             : UISplitViewControllerDisplayModeTwoBesideSecondary;
}
- (void)_apxToggle {
  if (_mode == ONLY) _chosen = [self _apxOne];
  else if ([self _apxThree] && !two(_mode)) _chosen = [self _apxTwo];
  else _chosen = ONLY;
  [self _apxGo:_chosen];
}
- (UIBarButtonItem *)displayModeButtonItem {
  if (!_modeItem) {
    _modeItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"sidebar.left"]
                                                 style:UIBarButtonItemStylePlain target:self
                                                action:@selector(_apxToggle)];
    _modeItem.accessibilityLabel = @"Show Sidebar";
    _modeItem.hidden = !_expanded;
  }
  return _modeItem;
}
// With columns the button is in the bar of the first one that shows, where the app has no item of its own.
- (void)_apxPlaceItem {
  if ([self _apxOld]) return;
  BOOL wanted = _presentsWithGesture &&
                _displayModeButtonVisibility != UISplitViewControllerDisplayModeButtonVisibilityNever &&
                ([self _apxAt:PRIMARY] || [self _apxAt:MIDDLE]);
  UINavigationItem *host = nil;
  for (int c = PRIMARY; c <= SECONDARY && wanted && !host; c++)
    if ([self _apxShows:c in:_mode])
      host = ((UINavigationController *)[self _apxShownAt:c]).viewControllers.firstObject.navigationItem;
  UINavigationItem *old = _modeItemHost;
  if (host == old && (!host || [host.leftBarButtonItems containsObject:_modeItem])) return;
  if (old != host && _modeItem && [old.leftBarButtonItems containsObject:_modeItem]) old.leftBarButtonItems = nil;
  _modeItemHost = host;
  if (host && !host.leftBarButtonItems.count) host.leftBarButtonItem = self.displayModeButtonItem;
}

- (void)showColumn:(Column)column {
  if (_expanded) {
    if (column == SECONDARY) {
      if (over(_mode)) [self _apxAway];
      return;
    }
    if ([self _apxShows:column in:_mode] || ![self _apxAt:column]) return;
    [self _apxGo:_chosen = [self _apxThree] && column == PRIMARY ? [self _apxTwo] : [self _apxOne]];
    return;
  }
  UIViewController *vc = [self _apxAt:column];
  if (!_main || !vc) return;
  if (column == PRIMARY) {
    if (![_main isKindOfClass:[UINavigationController class]]) return;
    UINavigationController *nav = (UINavigationController *)_main;
    UIViewController *root = vc == nav || nav == _wraps[@(PRIMARY)] ? nav.viewControllers.firstObject : vc;
    if ([nav.viewControllers containsObject:root]) [nav popToViewController:root animated:YES];
    return;
  }
  [self _apxPush:[self _apxShownAt:column] animated:YES];
}
- (void)hideColumn:(Column)column {
  if (_expanded) {
    if (column == SECONDARY || ![self _apxShows:column in:_mode]) return;
    [self _apxGo:_chosen = [self _apxThree] && column == PRIMARY ? [self _apxOne] : ONLY];
    return;
  }
  UINavigationController *nav =
      [_main isKindOfClass:[UINavigationController class]] ? (UINavigationController *)_main : nil;
  UIViewController *shown = [self _apxShownAt:column], *root = shown;
  for (NSArray *m in _moved) if (m[0] == shown) root = [m[1] firstObject];
  NSUInteger at = root ? [nav.viewControllers indexOfObjectIdenticalTo:root] : NSNotFound;
  if (at != NSNotFound && at > 0) [nav popToViewController:nav.viewControllers[at - 1] animated:YES];
}
- (void)showViewController:(UIViewController *)vc sender:(id)sender {
  id<UISplitViewControllerDelegate> d = _delegate;
  if ([(NSObject *)d respondsToSelector:@selector(splitViewController:showViewController:sender:)] &&
      [d splitViewController:self showViewController:vc sender:sender])
    return;
  if (!_expanded) {
    [self _apxPush:vc animated:YES];
    return;
  }
  UIViewController *first = [self _apxShownAt:PRIMARY];
  if ([first isKindOfClass:[UINavigationController class]] && ![vc isKindOfClass:[UINavigationController class]])
    [(UINavigationController *)first pushViewController:vc animated:YES];
  else if ([self _apxOld]) self.viewControllers = _controllers.count > 1 ? @[ vc, _controllers[1] ] : @[ vc ];
  else [self setViewController:vc forColumn:PRIMARY];
}
- (void)showDetailViewController:(UIViewController *)vc sender:(id)sender {
  id<UISplitViewControllerDelegate> d = _delegate;
  if ([(NSObject *)d respondsToSelector:@selector(splitViewController:showDetailViewController:sender:)] &&
      [d splitViewController:self showDetailViewController:vc sender:sender])
    return;
  if (_expanded) {
    if ([self _apxOld]) self.viewControllers = _controllers.count ? @[ _controllers[0], vc ] : @[ vc ];
    else [self setViewController:vc forColumn:SECONDARY];
    return;
  }
  if (![_main isKindOfClass:[UINavigationController class]]) {
    [self presentViewController:vc animated:YES completion:nil];
    return;
  }
  if ([self _apxOld] && _controllers.count) _controllers = @[ _controllers[0], vc ];
  [self _apxPush:vc animated:YES];
}
@end
