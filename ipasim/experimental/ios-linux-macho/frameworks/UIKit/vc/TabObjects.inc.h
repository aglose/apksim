// The part of UITabBarController that is about tabs as objects, the bar at the top and the sidebar. Included in its implementation.

// ---- The tabs ----

- (instancetype)initWithTabs:(NSArray<UITab *> *)tabs {
  if ((self = [self initWithNibName:nil bundle:nil])) self.tabs = tabs;
  return self;
}
// UNDOCUMENTED: what this is for an app that gave view controllers. Here there are no tabs then.
- (NSArray<UITab *> *)tabs { return _roots ?: @[]; }
- (void)setTabs:(NSArray<UITab *> *)tabs { [self setTabs:tabs animated:NO]; }
- (void)setTabs:(NSArray<UITab *> *)tabs animated:(BOOL)animated {
  if (!_roots && _tabs.count) [self _apxTake:@[]];
  NSMutableSet *names = [NSMutableSet set];
  for (UITab *t in tabs)
    for (UITab *one in t._apxAll) {
      if ([names containsObject:one.identifier])
        [NSException raise:NSInvalidArgumentException format:@"The identifiers of the tabs of a UITabBarController have to be unique: %@", one.identifier];
      [names addObject:one.identifier];
    }
  for (UITab *old in _roots) if (![tabs containsObject:old] && old.tabBarController == self) [old _apxSetOwner:nil group:nil];
  _roots = [tabs copy] ?: @[];
  for (UITab *t in _roots) [t _apxSetOwner:self group:nil];
  _customOf = nil;
  [self _apxTabsChanged];
  [self _apxArrange];
  if (animated && _view.window) [UIView animateWithDuration:.25 animations:^{ [self->_view layoutIfNeeded]; }];
}
- (UITab *)tabForIdentifier:(NSString *)identifier {
  for (UITab *t in _roots)
    for (UITab *one in t._apxAll) if ([one.identifier isEqual:identifier]) return one;
  return nil;
}
- (void)performBatchUpdates:(void (^)(void))updates {
  _batch++;
  updates();
  if (--_batch) return;
  [self _apxArrange];
  if (_view.window) [UIView animateWithDuration:.25 animations:^{ [self->_view layoutIfNeeded]; }];
}
- (void)_apxTabsChanged {
  if (!_roots) return;
  _isStale = YES;
  [_view setNeedsLayout];
}
- (UITab *)_apxTabOf:(UITabBarItem *)item {
  if (item) for (UITab *t in _roots) for (UITab *one in t._apxAll) if (one._apxItem == item) return one;
  return nil;
}
// The tab whose content a controller is. A navigation controller that shows the levels of a group is that of the group.
- (UITab *)_apxTabWith:(UIViewController *)vc {
  UITab *t = vc.tab;
  if (t && t.tabBarController == self) return t;
  for (UITab *r in _roots)
    for (UITab *one in r._apxAll) if ([one isKindOfClass:[UITabGroup class]] && ((UITabGroup *)one).managingNavigationController == vc) return one;
  return nil;
}
- (UITabBarItem *)_apxItemOf:(UIViewController *)vc {
  UITab *t = _roots ? [self _apxTabWith:vc] : nil;
  while (t.parent && !_flat) t = t.parent;
  return t ? t._apxItem : vc.tabBarItem;
}
// The item of a tab, or of the closest group around it that has one there.
- (UITabBarItem *)_apxIn:(NSArray<UITabBarItem *> *)items for:(UITab *)tab {
  for (UITab *t = tab; t; t = t.parent) if ([items containsObject:t._apxItem]) return t._apxItem;
  return nil;
}
static void add_leaves(UITab *t, NSMutableArray *to) {
  if (t.hidden) return;
  if (![t isKindOfClass:[UITabGroup class]]) return [to addObject:t];
  for (UITab *c in t._apxShown) add_leaves(c, to);
}
// Those of a bar at the bottom: the ones at the top level. Search is the last one.
- (NSArray<UITab *> *)_apxBottomTabs {
  NSMutableArray<UITab *> *all = [NSMutableArray array];
  for (UITab *t in _roots) {
    if (_flat) add_leaves(t, all);
    else if (!t.hidden && t.preferredPlacement != UITabPlacementSidebarOnly && (!_compactTabIdentifiers || [_compactTabIdentifiers containsObject:t.identifier])) [all addObject:t];
  }
  for (UITab *t in [all copy])
    if ([t isKindOfClass:[UISearchTab class]]) {
      [all removeObjectIdenticalTo:t];
      [all addObject:t];
    }
  return all;
}

// Brings everything in line with the tabs after a change of them.
- (void)_apxArrange {
  if (!_roots || _batch || _isArranging) return;
  BOOL top = [self _apxOnTop];
  NSArray<UITab *> *low = top ? nil : [self _apxBottomTabs];
  BOOL over = low.count > MOST;
  if (!_isStale && over == _wasOver) return;
  _wasOver = over;
  _isStale = NO, _isArranging = YES;
  [self _apxReadCustom];
  UITab *now = _selected;
  // UNDOCUMENTED: what becomes of a selected tab that is hidden. Its page stays until another one is picked, as nobody has picked one. With
  // More every page has a row or a button, which a hidden tab must not have, so there the first tab takes its place.
  if (now && now.tabBarController != self) now = nil;
  if (over)
    for (UITab *t = now; t; t = t.parent)
      if (t.hidden) {
        now = nil;
        break;
      }
  if (!now)
    for (UITab *t in top ? _roots : low) {
      if (t.hidden || !t.enabled) continue;
      now = t._apxTarget;
      break;
    }
  _selected = now;
  // Those that are gone leave; with More all have to be there.
  NSMutableArray<UIViewController *> *keep = [NSMutableArray array];
  if (over) {
    for (UITab *t in low) {
      UIViewController *vc = [self _apxContentOf:[t _apxLeads:now] ? now : t._apxTarget];
      if (vc && ![keep containsObject:vc]) [keep addObject:vc];
    }
  } else {
    for (UIViewController *vc in _tabs) if ([self _apxTabWith:vc]) [keep addObject:vc];
  }
  UIViewController *own = now ? [self _apxContentOf:now] : nil;
  if (own && ![keep containsObject:own]) [keep addObject:own];
  BOOL more = over && keep.count > MOST;
  if (_overflows && !more) [self _apxTakeBack];
  _overflows = more;
  if (![keep isEqualToArray:_tabs ?: @[]]) [self _apxTake:keep];
  UIViewController *vc = now ? [self _apxContentOf:now] : nil;
  [self _apxSelect:vc ? [_tabs indexOfObjectIdenticalTo:vc] : NSNotFound animator:nil];
  [_side refresh];
  [_side choose:_selected];
  _isArranging = NO;
  [_view setNeedsLayout];
}
// What the screen shows for a tab. The levels of a group with a navigation controller are its stack.
- (UIViewController *)_apxContentOf:(UITab *)tab {
  UITabGroup *g = tab.managingTabGroup;
  if (!g) return tab.viewController;
  UINavigationController *nav = g.managingNavigationController;
  NSArray *now = nav.viewControllers;
  UITab *was = g->_builtFor;
  if (was) {  // what the app has pushed since belongs to the tab that was on
    NSMutableArray *pushed = [now mutableCopy];
    [pushed removeObjectsInArray:g->_built];
    was->_pushed = pushed.count ? pushed : nil;
  }
  NSArray *stack = [tab _apxStack:g];
  if (stack.count && ![stack isEqualToArray:now]) [nav setViewControllers:stack animated:nav == _shown && _view.window != nil];
  NSMutableArray *built = [stack mutableCopy];
  if (tab->_pushed) [built removeObjectsInArray:tab->_pushed];
  g->_built = built, g->_builtFor = tab;
  return nav;
}
static BOOL shows(UITab *t, NSArray *stack) {
  for (UIViewController *vc in t->_own) if ([stack containsObject:vc]) return YES;
  return NO;
}
// The user went back in there: the tab is the last one with something on the stack.
- (void)_apxFollowStack {
  UITabGroup *g = _selected.managingTabGroup;
  if (_isArranging || !g || g.managingNavigationController != _shown) return;
  NSArray *stack = g.managingNavigationController.viewControllers;
  UITab *was = _selected, *t = was;
  while (t != g && !shows(t, stack)) t = t.parent;
  if (t == was || !stack.count) return;
  if (!was->_own.count || (t == g && !shows(g, stack))) return;  // it shows nothing of its own there
  was->_pushed = nil;
  // What is there now is what the group has built, for the tab that is on now: a page pushed from here on belongs to that one.
  NSMutableArray *built = [stack mutableCopy];
  if (t->_pushed) [built removeObjectsInArray:t->_pushed];
  g->_built = built, g->_builtFor = t;
  _selected = t;
  for (UITab *up = t; up; up = up.parent) if ([up isKindOfClass:[UITabGroup class]] && up == t) ((UITabGroup *)up)->_picked = nil;
  [_side choose:t];
  [_view setNeedsLayout];
  id<UITabBarControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(tabBarController:didSelectTab:previousTab:)]) [d tabBarController:self didSelectTab:t previousTab:was];
}
- (UITab *)selectedTab {
  [self _apxArrange];
  return _selected;
}
- (void)setSelectedTab:(UITab *)tab {
  if (tab && tab.tabBarController != self) [NSException raise:NSInvalidArgumentException format:@"%@ is not a tab of %@", tab, self];
  [self _apxArrange];
  [self _apxGo:tab animator:nil];
}
- (void)_apxGo:(UITab *)tab animator:(id<UIViewControllerAnimatedTransitioning>)animator {
  if (_searching && tab != _selected) _searching._apxLeft = nil, _searching = nil;
  UIViewController *vc = tab ? [self _apxContentOf:tab] : nil;
  _cameFrom = _selected;
  _selected = tab;
  for (UITab *t = tab; t.parent; t = t.parent) t.parent->_picked = t;
  if (_overflows) {
    _isStale = YES;
    [self _apxArrange];
  }
  if (vc && ![_tabs containsObject:vc]) {
    _tabs = [_tabs ?: @[] arrayByAddingObject:vc];
    [self _apxAddChild:vc];
    [vc didMoveToParentViewController:self];
  }
  _isArranging = YES;
  [self _apxSelect:vc ? [_tabs indexOfObjectIdenticalTo:vc] : NSNotFound animator:animator];
  _isArranging = NO;
  [_side choose:tab];
  [_view setNeedsLayout];
}
- (void)_apxPickItem:(UITabBarItem *)item {
  UITab *t = [self _apxTabOf:item];
  if (t) return [self _apxPick:t];
  [self tabBar:_tabBar didSelectItem:item];  // the app has view controllers
}
- (void)_apxPick:(UITab *)picked {
  UITab *before = _selected, *tab = picked._apxTarget;
  if (!picked.enabled || !tab.enabled) return;
  // UNDOCUMENTED: a group that is on already goes back to what it shows itself.
  if (tab == before && picked != tab && picked._apxHasController) tab = picked;
  id<UITabBarControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(tabBarController:shouldSelectTab:)]) {
    if (![d tabBarController:self shouldSelectTab:tab]) return;
  } else if ([d respondsToSelector:@selector(tabBarController:shouldSelectViewController:)]) {
    UIViewController *vc = tab.viewController;
    if (vc && ![d tabBarController:self shouldSelectViewController:vc]) return;
  }
  UIViewController *from = [self _apxScreen];
  if (tab == before) {
    UINavigationController *nav = tab.managingTabGroup.managingNavigationController;
    UIViewController *start = tab->_own.lastObject;
    // The levels below are those of other tabs.
    if (nav && start && nav.topViewController != start && [nav.viewControllers containsObject:start]) [nav popToViewController:start animated:YES];
    else if (nav && nav.viewControllers.count > 1) [self _apxToTop:nav];
    else [self _apxToStart:from];
  } else {
    UIViewController *to = tab.managingTabGroup ? tab.managingTabGroup.managingNavigationController : tab.viewController;
    id<UIViewControllerAnimatedTransitioning> animator = nil;
    if (from && to && from != to && [d respondsToSelector:@selector(tabBarController:animationControllerForTransitionFromViewController:toViewController:)])
      animator = [d tabBarController:self animationControllerForTransitionFromViewController:from toViewController:to];
    if (picked == tab && [tab isKindOfClass:[UITabGroup class]]) ((UITabGroup *)tab)->_picked = nil;
    [self _apxGo:tab animator:animator];
  }
  if ([d respondsToSelector:@selector(tabBarController:didSelectTab:previousTab:)]) [d tabBarController:self didSelectTab:tab previousTab:before];
  if ([d respondsToSelector:@selector(tabBarController:didSelectViewController:)] && [self _apxScreen]) [d tabBarController:self didSelectViewController:[self _apxScreen]];
  if (tab != before && [tab isKindOfClass:[UISearchTab class]] && ((UISearchTab *)tab).automaticallyActivatesSearch) [self _apxSearchFrom:before];
}
// Documented: the field opens with the tab, and the tab before comes back when the search is over.
- (void)_apxSearchFrom:(UITab *)before {
  dispatch_async(dispatch_get_main_queue(), ^{
    UIViewController *vc = [self _apxScreen];
    [self->_view layoutIfNeeded];
    if ([vc isKindOfClass:[UINavigationController class]]) vc = ((UINavigationController *)vc).topViewController;
    UISearchController *s = vc.navigationItem.searchController;
    if (!s) return;
    __weak UITab *mine = self->_selected, *back = before;
    __weak UITabBarController *me = self;
    self->_searching = s;
    s._apxLeft = ^{
      UITabBarController *self = me;
      UITab *before = back, *searched = mine;
      if (!self) return;
      self->_searching = nil;
      if (self->_selected != searched || !before || before.tabBarController != self) return;
      [self _apxGo:before animator:nil];
      id<UITabBarControllerDelegate> d = self.delegate;
      if ([d respondsToSelector:@selector(tabBarController:didSelectTab:previousTab:)]) [d tabBarController:self didSelectTab:before previousTab:searched];
    };
    s.active = YES;
    [s.searchBar becomeFirstResponder];
  });
}
- (void)setCompactTabIdentifiers:(NSArray<NSString *> *)identifiers {
  _compactTabIdentifiers = [identifiers copy];
  [self _apxTabsChanged];
}
- (BOOL)_apxFlat { return _flat; }
- (void)set_apxFlat:(BOOL)flat {
  _flat = flat;
  [self _apxTabsChanged];
}
- (BOOL)_apxKeepsNothing { return _keepsNothing; }
- (void)set_apxKeepsNothing:(BOOL)none { _keepsNothing = none; }
- (NSArray<NSString *> *)_apxBarSeen { return _custom[@"seen"]; }
- (void)set_apxBarSeen:(NSArray<NSString *> *)names {
  if (names == _custom[@"seen"] || [names isEqual:_custom[@"seen"]]) return;
  NSMutableDictionary *all = [_custom mutableCopy] ?: [NSMutableDictionary dictionary];
  all[@"seen"] = [names copy];
  _custom = all;
  [self _apxTabsChanged];
}
- (NSArray<NSString *> *)_apxBarNames { return _custom[@"bar"]; }
- (void)set_apxBarNames:(NSArray<NSString *> *)names {
  NSMutableDictionary *all = [_custom mutableCopy] ?: [NSMutableDictionary dictionary];
  all[@"bar"] = [names copy];
  _custom = all;
  [self _apxTabsChanged];
}
- (UIView *)_apxViewOfTab:(UITab *)tab {
  if (self._apxShowsSide) return [_side viewOf:tab];
  return [self _apxOnTop] ? [_top viewOf:tab._apxItem] : [_tabBar _apxViewOf:tab._apxItem];
}

// ---- What the user has arranged ----

- (NSString *)_apxCustomKey { return [@"UITabBarController.customization." stringByAppendingString:_customizationIdentifier ?: @""]; }
- (void)setCustomizationIdentifier:(NSString *)identifier {
  _customizationIdentifier = [identifier copy];
  _customOf = nil;
  [self _apxTabsChanged];
}
- (void)_apxReadCustom {
  NSString *key = [self _apxCustomKey];
  if (_keepsNothing) return;
  if (![_customOf isEqual:key]) {
    _customOf = key;
    _custom = [NSUserDefaults.standardUserDefaults dictionaryForKey:key] ?: @{};
    _unhid = [NSHashTable weakObjectsHashTable], _ordered = [NSHashTable weakObjectsHashTable];
  }
  // Once for each tab, when it is there and the user may do so: what the app says after that counts.
  NSDictionary *hidden = _custom[@"hidden"], *order = _custom[@"order"];
  if (![hidden isKindOfClass:[NSDictionary class]]) hidden = nil;
  if (![order isKindOfClass:[NSDictionary class]]) order = nil;
  for (UITab *r in _roots)
    for (UITab *t in r._apxAll) {
      NSNumber *hides = hidden[t.identifier];
      if (t.allowsHiding && [hides isKindOfClass:[NSNumber class]] && ![_unhid containsObject:t]) t->_hides = hides.boolValue, [_unhid addObject:t];
      NSArray *names = order[t.identifier];
      if ([t isKindOfClass:[UITabGroup class]] && ((UITabGroup *)t).allowsReordering && [names isKindOfClass:[NSArray class]] && ![_ordered containsObject:t])
        ((UITabGroup *)t).displayOrderIdentifiers = names, [_ordered addObject:t];
    }
  _isStale = NO;
}
- (void)_apxKeep:(NSString *)part name:(NSString *)name value:(id)value {
  NSMutableDictionary *all = [_custom mutableCopy] ?: [NSMutableDictionary dictionary];
  if (name) {
    NSMutableDictionary *d = [all[part] mutableCopy] ?: [NSMutableDictionary dictionary];
    d[name] = value;
    all[part] = d;
  } else all[part] = value;
  _custom = all;
  if (!_keepsNothing) [NSUserDefaults.standardUserDefaults setObject:all forKey:[self _apxCustomKey]];
}
- (void)_apxHide:(UITab *)tab hidden:(BOOL)hidden {
  tab.hidden = hidden;
  [_unhid addObject:tab];
  [self _apxKeep:@"hidden" name:tab.identifier value:@(hidden)];
  if (![_toggled containsObject:tab]) [_toggled addObject:tab];
}
- (void)_apxOrder:(UITabGroup *)group as:(NSArray<NSString *> *)identifiers {
  group.displayOrderIdentifiers = identifiers;
  [_ordered addObject:group];
  [self _apxKeep:@"order" name:group.identifier value:identifiers];
  id<UITabBarControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(tabBarController:displayOrderDidChangeForGroup:)]) [d tabBarController:self displayOrderDidChangeForGroup:group];
}
- (void)_apxBarHas:(NSArray<NSString *> *)identifiers {
  NSMutableOrderedSet *seen = [NSMutableOrderedSet orderedSetWithArray:[_custom[@"seen"] isKindOfClass:[NSArray class]] ? _custom[@"seen"] : @[]];
  for (UITab *r in _roots) [seen addObjectsFromArray:[r._apxAll valueForKey:@"identifier"]];
  [self _apxKeep:@"seen" name:nil value:seen.array];
  [self _apxKeep:@"bar" name:nil value:identifiers];
  [self _apxTabsChanged];
}
- (void)_apxSetEditing:(BOOL)editing {
  if (editing == _isEditing) return;
  id<UITabBarControllerDelegate> d = _delegate;
  if (editing && [d respondsToSelector:@selector(tabBarControllerWillBeginEditing:)]) [d tabBarControllerWillBeginEditing:self];
  _isEditing = editing;
  if (editing) _toggled = [NSMutableArray array];
  _side.isEditing = editing;
  [_view setNeedsLayout];
  if (editing) return;
  if (_toggled.count && [d respondsToSelector:@selector(tabBarController:visibilityDidChangeForTabs:)]) [d tabBarController:self visibilityDidChangeForTabs:_toggled];
  _toggled = nil;
  if ([d respondsToSelector:@selector(tabBarControllerDidEndEditing:)]) [d tabBarControllerDidEndEditing:self];
}

// ---- The bar at the top ----

- (NSArray<UITab *> *)_apxAllOf:(BOOL (^)(UITab *))wanted {
  NSMutableArray *all = [NSMutableArray array];
  for (UITab *r in _roots) for (UITab *t in r._apxAll) if (!t._apxIsOut && wanted(t)) [all addObject:t];
  return all;
}
- (NSArray<UITab *> *)_apxBarTabs {
  NSArray *names = _custom[@"bar"];
  BOOL (^stands)(UITab *) = ^BOOL(UITab *t) {
    UITabPlacement p = t.preferredPlacement;
    return p == UITabPlacementDefault || p == UITabPlacementMovable || (p == UITabPlacementAutomatic && !t.parent);
  };
  if (![names isKindOfClass:[NSArray class]]) return [self _apxAllOf:stands];
  NSMutableArray<UITab *> *all = [NSMutableArray array];
  for (NSString *n in names) {
    UITab *t = [self tabForIdentifier:n];
    UITabPlacement p = t.preferredPlacement;
    if (t && !t._apxIsOut && p != UITabPlacementFixed && p != UITabPlacementPinned && p != UITabPlacementSidebarOnly && ![all containsObject:t]) [all addObject:t];
  }
  // Those that the user cannot take out, and those that the app has added since.
  NSArray *seen = [_custom[@"seen"] isKindOfClass:[NSArray class]] ? _custom[@"seen"] : nil;
  for (UITab *t in [self _apxAllOf:stands]) if (![all containsObject:t] && (t.preferredPlacement == UITabPlacementMovable || (seen && ![seen containsObject:t.identifier]))) [all addObject:t];
  return all;
}
- (NSArray<UITab *> *)_apxFixed { return [self _apxAllOf:^BOOL(UITab *t) { return t.preferredPlacement == UITabPlacementFixed; }]; }
- (NSArray<UITab *> *)_apxPinned { return [self _apxAllOf:^BOOL(UITab *t) { return t.preferredPlacement == UITabPlacementPinned; }]; }
- (BOOL)_apxInBar:(UITab *)tab {
  [self _apxArrange];
  if (!_roots) return NO;
  if (![self _apxOnTop]) return [[self _apxBottomTabs] containsObject:tab];
  return [[self _apxFixed] containsObject:tab] || [[self _apxBarTabs] containsObject:tab] || [[self _apxPinned] containsObject:tab];
}
- (CGRect)_apxRoom {
  CGRect b = _view.bounds;
  if (![self _apxOnTop] || !self._apxShowsSide || ![self _apxTiles]) return b;
  double w = [self _apxSideWidth];
  return CGRectMake(apx_right_to_left(_view) ? 0 : w, 0, b.size.width - w, b.size.height);
}
- (void)_apxMakeSide {
  if (_side) return;
  CGRect b = _view.bounds;
  double w = [self _apxSideWidth];
  _side = [[ApxTabSidebarView alloc] initWithFrame:CGRectMake(apx_right_to_left(_view) ? b.size.width : -w, 0, w, b.size.height)];
  _side.owner = self;
  [_side refresh];
  [_side choose:_selected];
}
- (void)_apxPlaceTop:(BOOL)top {
  BOOL can = [self _apxCanHaveSide], side = top && self._apxShowsSide;
  if (_isEditing && !side) [self _apxSetEditing:NO];  // it is done in the sidebar, which has no place any more
  if (can != _wasAvailable) {
    _wasAvailable = can;
    id<UITabBarControllerSidebarDelegate> d = _sidebar.delegate;
    if ([d respondsToSelector:@selector(tabBarController:sidebarAvailabilityDidChange:)]) [d tabBarController:self sidebarAvailabilityDidChange:_sidebar];
  }
  BOOL bar = top && ![self _apxBarGone] && (!side || _isEditing) && _tabs.count;
  CGRect room = [self _apxRoom], b = _view.bounds;
  double w = [self _apxSideWidth];
  BOOL rtl = apx_right_to_left(_view);
  if (bar) {
    if (!_top) {
      _top = [[ApxTopTabs alloc] initWithFrame:CGRectZero];
      _top.owner = self;
    }
    if (_top.superview != _view) [_view insertSubview:_top aboveSubview:_content];
    double from = side && ![self _apxTiles] ? w : 0;
    CGRect f = CGRectMake(room.origin.x + (rtl ? 0 : from), _view.safeAreaInsets.top, room.size.width - from, TOP);
    if (!CGRectEqualToRect(_top.frame, f)) _top.frame = f;
    _top.hasButton = can && !side;
    _top.isEditing = _isEditing;
    // UNDOCUMENTED: how much of a row with a navigation bar's buttons it takes.
    _top.most = has_bar(_shown) ? floor(f.size.width * .6) : f.size.width - 32;
    UITabBar *look = _tabBar;
    if (_top.tintColor != look.tintColor) _top.tintColor = look.tintColor;
    _top.overrideUserInterfaceStyle = look.overrideUserInterfaceStyle;
    if (_roots) {
      NSArray *middle = [[[self _apxFixed] arrayByAddingObjectsFromArray:[self _apxBarTabs]] valueForKey:@"_apxItem"], *pinned = [[self _apxPinned] valueForKey:@"_apxItem"];
      UITab *loud = _prominentTabIdentifier ? [self tabForIdentifier:_prominentTabIdentifier] : nil;
      if (!_prominentTabIdentifier) for (UITab *t in [self _apxPinned]) if ([t isKindOfClass:[UISearchTab class]] && ((UISearchTab *)t).automaticallyActivatesSearch) loud = t;
      [_top showItems:middle pinned:pinned chosen:[self _apxIn:[middle arrayByAddingObjectsFromArray:pinned] for:_selected] prominent:loud._apxItem];
    } else {
      NSMutableArray *items = [NSMutableArray array];
      for (UIViewController *vc in _tabs) [items addObject:vc.tabBarItem];
      [_top showItems:items pinned:@[] chosen:self.selectedViewController.tabBarItem prominent:nil];
    }
  }
  if (_top.hidden != !bar) _top.hidden = !bar;
  if (side) [self _apxMakeSide];
  if (side && _side.superview != _view) [_view insertSubview:_side aboveSubview:_content];
  if (_side) {
    CGRect f = CGRectMake(side ? (rtl ? b.size.width - w : 0) : (rtl ? b.size.width : -w), 0, w, b.size.height);
    if (!CGRectEqualToRect(_side.frame, f)) _side.frame = f;
    if (side || !UIView.inheritedAnimationDuration) _side.hidden = !side;
  }
  // The navigation bar makes room for the tabs in its row.
  for (UIViewController *vc = _shown; vc; vc = vc.childViewControllers.firstObject)
    if ([vc isKindOfClass:[UINavigationController class]]) {
      [((UINavigationController *)vc).navigationBar setNeedsLayout];
      break;
    }
  if (_guide) {
    UIEdgeInsets i = [self _apxInsetsForChild:_shown inherited:_view.safeAreaInsets];
    double left = room.origin.x + i.left, right = b.size.width - CGRectGetMaxX(room) + i.right;
    double values[4] = {left, i.top, -right, -i.bottom};
    for (int n = 0; n < 4; n++) if (_guideSides[n].constant != values[n]) _guideSides[n].constant = values[n];
  }
}
- (UILayoutGuide *)contentLayoutGuide {
  if (!_guide) {
    _guide = [[UILayoutGuide alloc] init];
    UIView *v = self.view;
    [v addLayoutGuide:_guide];
    _guideSides = @[ [_guide.leftAnchor constraintEqualToAnchor:v.leftAnchor], [_guide.topAnchor constraintEqualToAnchor:v.topAnchor],
                     [_guide.rightAnchor constraintEqualToAnchor:v.rightAnchor], [_guide.bottomAnchor constraintEqualToAnchor:v.bottomAnchor] ];
    [NSLayoutConstraint activateConstraints:_guideSides];
    [v setNeedsLayout];
  }
  return _guide;
}
- (BOOL)isTabBarHidden { return _isHiding || _tabBar.hidden; }
- (void)setTabBarHidden:(BOOL)hidden { [self setTabBarHidden:hidden animated:NO]; }
- (void)setTabBarHidden:(BOOL)hidden animated:(BOOL)animated {
  if (hidden == self.isTabBarHidden) return;
  BOOL was = _tabBar.hidden;
  NSUInteger turn = ++_hidingTurn;
  _isHiding = hidden && animated && _view.window;
  if (!animated || !_view.window) {
    _tabBar.hidden = hidden;
    for (UIView *bar in @[ _tabBar, _top ?: _tabBar ]) {  // one may be fading still
      [bar.layer removeAnimationForKey:@"opacity"];
      bar.alpha = 1;
    }
    return [_view setNeedsLayout];
  }
  UIView *bar = [self _apxOnTop] ? (UIView *)_top : _tabBar;
  if (!hidden && was) _tabBar.hidden = NO, bar.alpha = 0;
  [UIView animateWithDuration:.25 animations:^{
    bar.alpha = hidden ? 0 : 1;
  } completion:^(BOOL finished) {
    if (turn != self->_hidingTurn) return;  // it was set again meanwhile
    self->_isHiding = NO;
    self->_tabBar.hidden = hidden;
    bar.alpha = 1;
    [self->_view setNeedsLayout];
  }];
}
- (void)setProminentTabIdentifier:(NSString *)identifier { [self setProminentTabIdentifier:identifier animated:NO]; }
- (void)setProminentTabIdentifier:(NSString *)identifier animated:(BOOL)animated {
  _prominentTabIdentifier = [identifier copy];
  [_view setNeedsLayout];
  if (animated && _view.window) [UIView animateWithDuration:.25 animations:^{ [self->_view layoutIfNeeded]; }];
}
- (UIDropOperation)_apxDrop:(id<UIDropSession>)session on:(UITab *)tab ask:(BOOL)ask {
  id<UITabBarControllerDelegate> d = _delegate;
  if (!tab || ![d respondsToSelector:@selector(tabBarController:tab:operationForAcceptingItemsFromDropSession:)]) return UIDropOperationCancel;
  UIDropOperation op = [d tabBarController:self tab:tab operationForAcceptingItemsFromDropSession:session];
  if (!ask && op >= UIDropOperationCopy && [d respondsToSelector:@selector(tabBarController:tab:acceptItemsFromDropSession:)]) [d tabBarController:self tab:tab acceptItemsFromDropSession:session];
  return op;
}

// ---- The sidebar ----

- (void)setMode:(UITabBarControllerMode)mode {
  _mode = mode;
  [_view setNeedsLayout];
}
- (UITabBarControllerSidebar *)sidebar { return _sidebar ?: (_sidebar = [[UITabBarControllerSidebar alloc] _apxInitWithOwner:self]); }
- (BOOL)_apxCanHaveSide {
  if (!_roots || ![self _apxOnTop] || _mode == UITabBarControllerModeTabBar) return NO;
  if (_mode == UITabBarControllerModeTabSidebar) return YES;
  for (UITab *t in _roots) if ([t isKindOfClass:[UITabGroup class]]) return YES;
  return NO;
}
// Documented: in landscape it is there until the user puts it away, in portrait not.
- (BOOL)_apxShowsSide {
  if (![self _apxCanHaveSide]) return NO;
  UITabBarControllerSidebarPlacement p = _sidebar.preferredPlacement;
  if (p != UITabBarControllerSidebarPlacementAutomatic && !(_sidebar->_hides >= 0)) return p == UITabBarControllerSidebarPlacementSidebar;
  CGSize s = _view ? _view.bounds.size : UIScreen.mainScreen.bounds.size;
  return _sidebar && _sidebar->_hides >= 0 ? !_sidebar->_hides : s.width > s.height;
}
- (void)_apxToggleSidebar { [self _apxSetSideHidden:self._apxShowsSide animated:YES]; }
- (void)_apxSetSideHidden:(BOOL)hidden animated:(BOOL)animated {
  UITabBarControllerSidebar *s = self.sidebar;
  if (hidden != self._apxShowsSide || ![self _apxCanHaveSide]) return (void)(s->_hides = hidden);
  if (hidden) [self _apxSetEditing:NO];
  ApxTabSideMove *move = [[ApxTabSideMove alloc] init];
  id<UITabBarControllerSidebarDelegate> d = s.delegate;
  if ([d respondsToSelector:@selector(tabBarController:sidebarVisibilityWillChange:animator:)]) [d tabBarController:self sidebarVisibilityWillChange:s animator:move];
  if (!hidden && _view.window) {  // it has its contents before it moves
    [self _apxMakeSide];
    if (_side.superview != _view) [_view insertSubview:_side aboveSubview:_content];
    [_side layoutIfNeeded];
  }
  s->_hides = hidden;
  if (!_view.window) animated = NO;
  if (!animated) {
    [_view setNeedsLayout];
    return [move run], [move end];
  }
  [_view layoutIfNeeded];
  [_view setNeedsLayout];
  if (!hidden) _side.hidden = NO;
  [UIView animateWithDuration:.35 animations:^{
    [self _apxLayoutContainer];
    [self->_view layoutIfNeeded];
    [move run];
  } completion:^(BOOL finished) {
    [self->_view setNeedsLayout];
    [move end];
  }];
}
