// The sidebar that the tab bar of an iPad turns into (iOS 18): the tabs at the top level, then the groups as sections with their children and actions, as
// documented. It is a list like an app's own, so that the content that a delegate gives an item is that of a list's cell.
#import "Tabs_Private.h"

@interface UITabSidebarItem () {
 @public
  UITabSidebarItemRequest *_request;
  UICellConfigurationState *_state;
  id<UIContentConfiguration> _content;
  UIBackgroundConfiguration *_background;
  NSArray<UICellAccessory *> *_marks;
}
@end
@implementation UITabSidebarItemRequest
- (instancetype)_apxInitWithTab:(UITab *)tab action:(UIAction *)action {
  if ((self = [super init])) _tab = tab, _action = action;
  return self;
}
@end
@implementation UITabSidebarItem
+ (instancetype)itemFromRequest:(UITabSidebarItemRequest *)request {
  UITabSidebarItem *i = [[self alloc] _apxInitFrom:request];
  return i;
}
- (instancetype)_apxInitFrom:(UITabSidebarItemRequest *)request __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _request = request;
    _state = [[UICellConfigurationState alloc] initWithTraitCollection:UITraitCollection.currentTraitCollection];
  }
  return self;
}
- (UITab *)tab { return _request.tab; }
- (UIAction *)action { return _request.action; }
- (UICellConfigurationState *)configurationState { return [_state copy]; }
- (BOOL)_apxIsHead {
  UITab *t = _request.tab;
  return [t isKindOfClass:[UITabGroup class]] && (!t.parent || ((UITabGroup *)t).sidebarAppearance == UITabGroupSidebarAppearanceRootSection);
}
- (UIListContentConfiguration *)defaultContentConfiguration {
  UITab *t = _request.tab;
  UIAction *a = _request.action;
  UIListContentConfiguration *c = self._apxIsHead ? [UIListContentConfiguration sidebarHeaderConfiguration]
                                  : t.subtitle.length ? [UIListContentConfiguration subtitleCellConfiguration] : [UIListContentConfiguration sidebarCellConfiguration];
  c.text = t ? t.title : a.title;
  c.secondaryText = t ? t.subtitle : nil;
  if (!self._apxIsHead) c.image = t ? t.image : a.image;
  if (a) c.textProperties.color = UIColor.tintColor;
  if (t && !t.enabled) c.textProperties.color = c.imageProperties.tintColor = UIColor.tertiaryLabelColor;
  return c;
}
- (UIBackgroundConfiguration *)defaultBackgroundConfiguration {
  UIBackgroundConfiguration *b = [UIBackgroundConfiguration clearConfiguration];
  b.cornerRadius = 10;
  if (_state.selected || _state.highlighted) b.backgroundColor = UIColor.systemGray4Color;
  return b;
}
- (id<UIContentConfiguration>)contentConfiguration { return _content ?: self.defaultContentConfiguration; }
- (void)setContentConfiguration:(id<UIContentConfiguration>)c { _content = [c copyWithZone:nil]; }
- (UIBackgroundConfiguration *)backgroundConfiguration { return _background ?: self.defaultBackgroundConfiguration; }
- (void)setBackgroundConfiguration:(UIBackgroundConfiguration *)b { _background = [b copy]; }
- (NSArray<UICellAccessory *> *)accessories {
  if (_marks) return _marks;
  NSString *badge = _request.tab.badgeValue;
  return badge.length ? @[ [[UICellAccessoryLabel alloc] initWithText:badge] ] : @[];
}
- (void)setAccessories:(NSArray<UICellAccessory *> *)accessories { _marks = [accessories copy]; }
@end

@implementation UITabSidebarScrollTarget {
 @package
  UITabBarControllerSidebarScrollTarget _kind;
  UITab *_tab;
}
static id target(Class c, UITabBarControllerSidebarScrollTarget kind, UITab *tab) {
  UITabSidebarScrollTarget *t = [(id)[c alloc] init];
  t->_kind = kind, t->_tab = tab;
  return t;
}
+ (instancetype)targetForHeader { return target(self, UITabBarControllerSidebarScrollTargetHeader, nil); }
+ (instancetype)targetForFooter { return target(self, UITabBarControllerSidebarScrollTargetFooter, nil); }
+ (instancetype)targetForTab:(UITab *)tab { return target(self, UITabBarControllerSidebarScrollTargetTab, tab); }
@end

@implementation UITabBarControllerSidebar
- (instancetype)_apxInitWithOwner:(UITabBarController *)owner {
  if ((self = [super init])) __apxOwner = owner, _hides = -1;
  return self;
}
- (void)_apxChanged { [__apxOwner _apxTabsChanged]; }
- (void)setNavigationOverflowItems:(UIDeferredMenuElement *)items { _navigationOverflowItems = items, [self _apxChanged]; }
- (void)setHeaderContentConfiguration:(id<UIContentConfiguration>)c { _headerContentConfiguration = [c copyWithZone:nil], [self _apxChanged]; }
- (void)setFooterContentConfiguration:(id<UIContentConfiguration>)c { _footerContentConfiguration = [c copyWithZone:nil], [self _apxChanged]; }
- (void)setBottomBarView:(UIView *)view {
  if (view != _bottomBarView) [_bottomBarView removeFromSuperview];
  _bottomBarView = view, [self _apxChanged];
}
- (void)set_apxBarItems:(NSArray<UIBarButtonItem *> *)items { __apxBarItems = [items copy], [self _apxChanged]; }
- (void)setPreferredPlacement:(UITabBarControllerSidebarPlacement)placement { _preferredPlacement = placement, [self _apxChanged]; }
- (void)setPreferredLayout:(UITabBarControllerSidebarLayout)layout { _preferredLayout = layout, [self _apxChanged]; }
- (BOOL)isAvailable { return [__apxOwner _apxCanHaveSide]; }
- (BOOL)isHidden { return ![__apxOwner _apxShowsSide]; }
- (void)setHidden:(BOOL)hidden { [__apxOwner _apxSetSideHidden:hidden animated:YES]; }
- (ApxTabSidebarView *)view {
  for (UIView *v in __apxOwner.viewIfLoaded.subviews) if ([v isKindOfClass:[ApxTabSidebarView class]] && !v.hidden) return (ApxTabSidebarView *)v;
  return nil;
}
- (void)reconfigureItemForTab:(UITab *)tab { [[self view] reconfigure:tab]; }
- (void)scrollToTarget:(UITabSidebarScrollTarget *)t animated:(BOOL)animated { if (t) [self scrollToTarget:t->_kind tab:t->_tab animated:animated]; }
- (void)scrollToTarget:(UITabBarControllerSidebarScrollTarget)target tab:(UITab *)tab animated:(BOOL)animated {
  [__apxOwner.viewIfLoaded layoutIfNeeded];
  [[self view] scrollTo:target tab:tab animated:animated];
}
@end

// The rows by name: a list's snapshots copy what they are given.
@interface ApxTabSidebarView () <UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate>
@end
@implementation ApxTabSidebarView {
  UINavigationBar *_bar;
  UINavigationItem *_barItem;
  UICollectionView *_list;
  UICollectionViewDiffableDataSource<NSString *, NSString *> *_source;
  NSMutableDictionary<NSString *, UITabSidebarItemRequest *> *_rows;
  NSMutableDictionary<NSString *, UITabSidebarItem *> *_made;
  NSMutableDictionary<NSString *, UITabGroup *> *_groups;  // of the actions
  UIView *_line;
  UITab *_chosen;
  NSString *_looks;  // what the list shows now
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _rows = [NSMutableDictionary dictionary], _made = [NSMutableDictionary dictionary], _groups = [NSMutableDictionary dictionary];
    _barItem = [[UINavigationItem alloc] initWithTitle:@""];
    _bar = [[UINavigationBar alloc] initWithFrame:CGRectZero];
    _bar.items = @[ _barItem ];
    [_bar.standardAppearance configureWithTransparentBackground];
    _line = [[UIView alloc] initWithFrame:CGRectZero];
    _line.backgroundColor = UIColor.separatorColor;
    [self setUpList];
    for (UIView *v in @[ _list, _bar, _line ]) [self addSubview:v];
  }
  return self;
}
- (void)setUpList {
  __weak ApxTabSidebarView *me = self;
  UICollectionViewCompositionalLayoutSectionProvider sections = ^(NSInteger index, id<NSCollectionLayoutEnvironment> environment) {
    UICollectionLayoutListConfiguration *c = [[UICollectionLayoutListConfiguration alloc] initWithAppearance:UICollectionLayoutListAppearanceSidebar];
    c.backgroundColor = UIColor.clearColor;
    if ([[me sectionAt:index] hasPrefix:@"group "]) c.headerMode = UICollectionLayoutListHeaderModeFirstItemInSection;
    c.leadingSwipeActionsConfigurationProvider = ^(NSIndexPath *path) { return [me swipe:path leading:YES]; };
    c.trailingSwipeActionsConfigurationProvider = ^(NSIndexPath *path) { return [me swipe:path leading:NO]; };
    return [NSCollectionLayoutSection sectionWithListConfiguration:c layoutEnvironment:environment];
  };
  _list = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:[[UICollectionViewCompositionalLayout alloc] initWithSectionProvider:sections]];
  _list.backgroundColor = UIColor.clearColor;
  _list.delegate = self;
  _list.allowsSelectionDuringEditing = YES;
  _list.dragDelegate = self;
  _list.dropDelegate = self;
  [_list registerClass:[UICollectionViewListCell class] forCellWithReuseIdentifier:@"tab"];
  _source = [[UICollectionViewDiffableDataSource alloc] initWithCollectionView:_list cellProvider:^(UICollectionView *list, NSIndexPath *path, NSString *name) {
    UICollectionViewListCell *cell = [list dequeueReusableCellWithReuseIdentifier:@"tab" forIndexPath:path];
    [me dress:cell as:name];
    return cell;
  }];
  UICollectionViewDiffableDataSourceSectionSnapshotHandlers *open = [[UICollectionViewDiffableDataSourceSectionSnapshotHandlers alloc] init];
  open.willExpandItemHandler = ^(NSString *name) { [me open:name as:1]; };
  open.willCollapseItemHandler = ^(NSString *name) { [me open:name as:0]; };
  _source.sectionSnapshotHandlers = open;
  UICollectionViewDiffableDataSourceReorderingHandlers *order = [[UICollectionViewDiffableDataSourceReorderingHandlers alloc] init];
  order.canReorderItemHandler = ^BOOL(NSString *name) { return [me tabNamed:name].parent.allowsReordering && me.isEditing; };
  order.didReorderHandler = ^(NSDiffableDataSourceTransaction *t) { [me reordered:t.finalSnapshot.itemIdentifiers]; };
  _source.reorderingHandlers = order;
}
- (id<UITabBarControllerSidebarDelegate>)heard { return _owner.sidebar.delegate; }
- (NSString *)sectionAt:(NSInteger)index { return index < _source.snapshot.numberOfSections ? [_source sectionIdentifierForIndex:index] : nil; }
- (UITab *)tabNamed:(NSString *)name { return name ? _rows[name].tab : nil; }
- (UITab *)tabAt:(NSIndexPath *)path { return [self tabNamed:[_source itemIdentifierForIndexPath:path]]; }
static NSString *name_of(UITab *tab) { return [@"tab " stringByAppendingString:tab.identifier]; }

// ---- What is in it ----

- (void)add:(UITab *)tab to:(NSDiffableDataSourceSectionSnapshot *)section below:(NSString *)parent sections:(NSMutableArray<UITabGroup *> *)sections {
  if (tab.hidden && !_isEditing) return;
  BOOL group = [tab isKindOfClass:[UITabGroup class]];
  UITabGroup *g = group ? (UITabGroup *)tab : nil;
  if (group && (g.sidebarAppearance == UITabGroupSidebarAppearanceRootSection || (!parent && g.sidebarAppearance == UITabGroupSidebarAppearanceAutomatic && !g.parent)) && ![sections containsObject:g]) {
    [sections addObject:g];
    return;
  }
  NSString *name = name_of(tab), *into = parent;
  if (!group || g.sidebarAppearance != UITabGroupSidebarAppearanceInline) {
    if ([section containsItem:name]) return;
    _rows[name] = [[UITabSidebarItemRequest alloc] _apxInitWithTab:tab action:nil];
    [section appendItems:@[ name ] intoParentItem:parent];
    into = name;
  }
  if (!group) return;
  for (UITab *t in g.displayOrder) [self add:t to:section below:into sections:sections];
  [g.sidebarActions enumerateObjectsUsingBlock:^(UIAction *a, NSUInteger i, BOOL *stop) {
    if (a.attributes & UIMenuElementAttributesHidden) return;
    NSString *row = [NSString stringWithFormat:@"action %lu %@", (unsigned long)i, g.identifier];
    self->_rows[row] = [[UITabSidebarItemRequest alloc] _apxInitWithTab:nil action:a];
    self->_groups[row] = g;
    [section appendItems:@[ row ] intoParentItem:into];
  }];
  BOOL open = g->_open < 0 ? !g.collapsedByDefault : g->_open;
  if (into != parent && (open || _isEditing)) [section expandItems:@[ into ]];
}
- (void)refresh {
  UITabBarController *owner = _owner;
  UITabBarControllerSidebar *sidebar = owner.sidebar;
  [self dressBar];
  [_rows removeAllObjects], [_groups removeAllObjects];
  NSMutableArray<UITabGroup *> *sections = [NSMutableArray array];
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  NSMutableDictionary<NSString *, NSDiffableDataSourceSectionSnapshot *> *all = [NSMutableDictionary dictionary];
  NSDiffableDataSourceSectionSnapshot *top = [[NSDiffableDataSourceSectionSnapshot alloc] init];
  if (sidebar.headerContentConfiguration) {
    NSDiffableDataSourceSectionSnapshot *s = [[NSDiffableDataSourceSectionSnapshot alloc] init];
    [s appendItems:@[ @"header" ]];
    all[@"header"] = s, [names addObject:@"header"];
  }
  for (UITab *t in owner.tabs) [self add:t to:top below:nil sections:sections];
  if (top.items.count) all[@"top"] = top, [names addObject:@"top"];
  for (NSUInteger i = 0; i < sections.count; i++) {  // more may come up on the way
    NSDiffableDataSourceSectionSnapshot *s = [[NSDiffableDataSourceSectionSnapshot alloc] init];
    [self add:sections[i] to:s below:nil sections:sections];
    NSString *name = [@"group " stringByAppendingString:sections[i].identifier];
    all[name] = s, [names addObject:name];
  }
  if (sidebar.footerContentConfiguration) {
    NSDiffableDataSourceSectionSnapshot *s = [[NSDiffableDataSourceSectionSnapshot alloc] init];
    [s appendItems:@[ @"footer" ]];
    all[@"footer"] = s, [names addObject:@"footer"];
  }
  // The items are asked for anew where something about a tab changed; a delegate that gave one its look gives it again.
  [_made removeAllObjects];
  NSMutableString *looks = [NSMutableString string];
  for (NSString *n in names) {  // with what is in a group that is closed
    [looks appendFormat:@"%@ ", n];
    for (NSString *i in all[n].items) [looks appendFormat:@"%@ %d %d|", i, (int)[all[n] levelOfItem:i], [all[n] isExpanded:i]];
    [looks appendString:@"\n"];
  }
  if (![looks isEqual:_looks]) {
    BOOL first = _looks == nil;
    _looks = looks;
    NSDiffableDataSourceSnapshot *s = [[NSDiffableDataSourceSnapshot alloc] init];
    [s appendSectionsWithIdentifiers:names];
    BOOL same = !first && [_source.snapshot.sectionIdentifiers isEqualToArray:names];
    if (!same) [_source applySnapshotUsingReloadData:s];
    for (NSString *n in names) [_source applySnapshot:all[n] toSection:n animatingDifferences:same && self.window != nil];
  }
  for (NSIndexPath *p in _list.indexPathsForVisibleItems) {
    NSString *name = [_source itemIdentifierForIndexPath:p];
    if (name) [self dress:(UICollectionViewListCell *)[_list cellForItemAtIndexPath:p] as:name];
  }
  [self choose:_chosen];
  UIView *bottom = sidebar.bottomBarView;
  if (bottom && bottom.superview != self) [self addSubview:bottom];
  [self setNeedsLayout];
}
- (void)open:(NSString *)name as:(int)open {
  UITab *t = [self tabNamed:name];
  if ([t isKindOfClass:[UITabGroup class]]) ((UITabGroup *)t)->_open = open;
}
- (void)choose:(UITab *)tab {
  _chosen = tab;
  NSIndexPath *to = nil;
  // Of one that is not to be seen the group that it is in is on, if that can be picked.
  for (UITab *t = tab; t && !to; t = t.parent) {
    if (t != tab && !((UITabGroup *)t).isSidebarDestination) continue;
    to = [_source indexPathForItemIdentifier:name_of(t)];
  }
  if (_isEditing) to = nil;
  for (NSIndexPath *p in _list.indexPathsForSelectedItems) if (![p isEqual:to]) [_list deselectItemAtIndexPath:p animated:NO];
  if (to && ![_list.indexPathsForSelectedItems containsObject:to]) [_list selectItemAtIndexPath:to animated:NO scrollPosition:UICollectionViewScrollPositionNone];
}
- (void)reconfigure:(UITab *)tab {
  NSIndexPath *p = tab ? [_source indexPathForItemIdentifier:name_of(tab)] : nil;
  [[_list cellForItemAtIndexPath:p ?: [NSIndexPath indexPathForItem:NSNotFound inSection:0]] setNeedsUpdateConfiguration];
}
- (UIView *)viewOf:(UITab *)tab {
  NSIndexPath *p = tab ? [_source indexPathForItemIdentifier:name_of(tab)] : nil;
  return p ? [_list cellForItemAtIndexPath:p] : nil;
}
- (void)scrollTo:(UITabBarControllerSidebarScrollTarget)target tab:(UITab *)tab animated:(BOOL)animated {
  [self layoutIfNeeded];
  NSString *name = target == UITabBarControllerSidebarScrollTargetHeader ? @"header" : target == UITabBarControllerSidebarScrollTargetFooter ? @"footer" : tab ? name_of(tab) : nil;
  NSIndexPath *p = name ? [_source indexPathForItemIdentifier:name] : nil;
  if (p) [_list scrollToItemAtIndexPath:p atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:animated];
}

// ---- Rows ----

- (UITabSidebarItem *)itemNamed:(NSString *)name {
  UITabSidebarItem *item = _made[name];
  UITabSidebarItemRequest *r = _rows[name];
  if (item || !r) return item;
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  if ([d respondsToSelector:@selector(tabBarController:sidebar:itemForRequest:)]) item = [d tabBarController:_owner sidebar:_owner.sidebar itemForRequest:r];
  return _made[name] = item ?: [UITabSidebarItem itemFromRequest:r];
}
- (void)dress:(UICollectionViewListCell *)cell as:(NSString *)name {
  if (!cell) return;
  if ([name isEqual:@"header"] || [name isEqual:@"footer"]) {
    UITabBarControllerSidebar *s = _owner.sidebar;
    cell.configurationUpdateHandler = nil;
    cell.accessories = @[];
    cell.backgroundConfiguration = nil;
    cell.contentConfiguration = [name isEqual:@"header"] ? s.headerContentConfiguration : s.footerContentConfiguration;
    cell.accessibilityIdentifier = nil;
    return;
  }
  __weak ApxTabSidebarView *me = self;
  cell.configurationUpdateHandler = ^(UICollectionViewCell *c, UICellConfigurationState *state) { [me update:(UICollectionViewListCell *)c as:name to:state]; };
  UITab *tab = [self tabNamed:name];
  cell.accessibilityIdentifier = tab._apxItem.accessibilityIdentifier;
  [cell setNeedsUpdateConfiguration];
}
- (void)update:(UICollectionViewListCell *)cell as:(NSString *)name to:(UICellConfigurationState *)state {
  UITabSidebarItem *item = [self itemNamed:name];
  if (!item) return;
  item->_state = [state copy];
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  if ([d respondsToSelector:@selector(tabBarController:sidebar:updateItem:)]) [d tabBarController:_owner sidebar:_owner.sidebar updateItem:item];
  cell.contentConfiguration = [item.contentConfiguration updatedConfigurationForState:state];
  cell.backgroundConfiguration = item->_background ? [item->_background updatedConfigurationForState:state] : nil;
  NSMutableArray *marks = [item.accessories mutableCopy];
  UITab *tab = item.tab;
  if ([tab isKindOfClass:[UITabGroup class]] && [[_source snapshotForSection:[_source.snapshot sectionIdentifierForSectionContainingItemIdentifier:name] ?: @""] containsItem:name] &&
      (((UITabGroup *)tab).children.count || ((UITabGroup *)tab).sidebarActions.count)) {
    UICellAccessoryOutlineDisclosure *a = [[UICellAccessoryOutlineDisclosure alloc] init];
    a.style = ((UITabGroup *)tab).isSidebarDestination ? UICellAccessoryOutlineDisclosureStyleCell : UICellAccessoryOutlineDisclosureStyleHeader;
    [marks addObject:a];
  }
  if (_isEditing && tab) {
    if (tab.allowsHiding) {
      UIImageView *v = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:tab.hidden ? @"circle" : @"checkmark.circle.fill"]];
      v.tintColor = tab.hidden ? UIColor.tertiaryLabelColor : self.tintColor;
      UICellAccessoryCustomView *box = [[UICellAccessoryCustomView alloc] initWithCustomView:v placement:UICellAccessoryPlacementLeading];
      [marks insertObject:box atIndex:0];
    }
    if (tab.parent.allowsReordering) [marks addObject:[[UICellAccessoryReorder alloc] init]];
  }
  cell.accessories = marks;
  cell.accessibilityValue = _isEditing && tab.allowsHiding ? (tab.hidden ? @"hidden" : @"shown") : tab.badgeValue;
}
- (UISwipeActionsConfiguration *)swipe:(NSIndexPath *)path leading:(BOOL)leading {
  UITab *t = [self tabAt:path];
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  if (!t || _isEditing) return nil;
  if (leading)
    return [d respondsToSelector:@selector(tabBarController:sidebar:leadingSwipeActionsConfigurationForTab:)]
               ? [d tabBarController:_owner sidebar:_owner.sidebar leadingSwipeActionsConfigurationForTab:t] : nil;
  return [d respondsToSelector:@selector(tabBarController:sidebar:trailingSwipeActionsConfigurationForTab:)]
             ? [d tabBarController:_owner sidebar:_owner.sidebar trailingSwipeActionsConfigurationForTab:t] : nil;
}
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)list contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
  UITab *t = [self tabAt:path];
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  return t && !_isEditing && [d respondsToSelector:@selector(tabBarController:sidebar:contextMenuConfigurationForTab:)]
             ? [d tabBarController:_owner sidebar:_owner.sidebar contextMenuConfigurationForTab:t] : nil;
}
- (void)collectionView:(UICollectionView *)list willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
  UITab *t = [self tabAt:path];
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  if (t && [d respondsToSelector:@selector(tabBarController:sidebar:willBeginDisplayingTab:)]) [d tabBarController:_owner sidebar:_owner.sidebar willBeginDisplayingTab:t];
  if (_owner._apxFlat) [_owner.view setNeedsLayout];  // SwiftUI may have something to put over the row
}
- (void)collectionView:(UICollectionView *)list didEndDisplayingCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
  UITab *t = [self tabAt:path];
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  if (t && [d respondsToSelector:@selector(tabBarController:sidebar:didEndDisplayingTab:)]) [d tabBarController:_owner sidebar:_owner.sidebar didEndDisplayingTab:t];
}
- (BOOL)collectionView:(UICollectionView *)list shouldHighlightItemAtIndexPath:(NSIndexPath *)path {
  NSString *name = [_source itemIdentifierForIndexPath:path];
  UITabSidebarItemRequest *r = name ? _rows[name] : nil;
  return r && (r.tab ? r.tab.enabled : !(r.action.attributes & UIMenuElementAttributesDisabled));
}
- (BOOL)collectionView:(UICollectionView *)list shouldSelectItemAtIndexPath:(NSIndexPath *)path {
  NSString *name = [_source itemIdentifierForIndexPath:path];
  UITabSidebarItemRequest *r = name ? _rows[name] : nil;
  if (_isEditing) {
    if (r.tab.allowsHiding) [_owner _apxHide:r.tab hidden:!r.tab.hidden];
    return NO;
  }
  if (r.action) {
    if (!(r.action.attributes & UIMenuElementAttributesDisabled)) [r.action _apxPerformWithSender:nil];
  } else if (r.tab && r.tab.enabled) {
    if (![r.tab isKindOfClass:[UITabGroup class]] || ((UITabGroup *)r.tab).isSidebarDestination) [_owner _apxPick:r.tab];
  }
  return NO;  // the tab that is on says which row is
}
- (void)reordered:(NSArray<NSString *> *)names {
  NSMutableSet<UITabGroup *> *groups = [NSMutableSet set];
  for (NSString *n in names) {
    UITabGroup *g = [self tabNamed:n].parent;
    if (g.allowsReordering) [groups addObject:g];
  }
  _looks = nil;  // one that was put into another group goes back
  for (UITabGroup *g in groups) {
    NSMutableArray<NSString *> *rows = [NSMutableArray array], *order = [NSMutableArray array];
    for (NSString *n in names) if ([self tabNamed:n].parent == g) [rows addObject:[self tabNamed:n].identifier];
    // Those without a row, such as a group whose children stand by themselves, stay where they are.
    NSUInteger next = 0;
    for (NSString *n in g.displayOrderIdentifiers) [order addObject:[rows containsObject:n] ? rows[next++] : n];
    if (![order isEqualToArray:g.displayOrderIdentifiers]) [_owner _apxOrder:g as:order];
  }
  [_owner _apxTabsChanged];
}

// ---- Dragging ----

- (NSArray<UIDragItem *> *)collectionView:(UICollectionView *)list itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)path {
  UITab *t = [self tabAt:path];
  if (!t) return @[];
  if (_isEditing) {  // to the tab bar
    UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:t.title]];
    item.localObject = t;
    return @[ item ];
  }
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  return [d respondsToSelector:@selector(tabBarController:sidebar:itemsForBeginningDragSession:tab:)]
             ? [d tabBarController:_owner sidebar:_owner.sidebar itemsForBeginningDragSession:session tab:t] : @[];
}
- (UIDropOperation)take:(id<UIDropSession>)session at:(NSIndexPath *)path ask:(BOOL)ask {
  NSString *name = path ? [_source itemIdentifierForIndexPath:path] : nil;
  UITabSidebarItemRequest *r = name ? _rows[name] : nil;
  if (_isEditing || !r) return UIDropOperationCancel;
  if (r.tab) return [_owner _apxDrop:session on:r.tab ask:ask];
  id<UITabBarControllerSidebarDelegate> d = self.heard;
  UIDropOperation op = [d respondsToSelector:@selector(tabBarController:sidebar:sidebarAction:group:operationForAcceptingItemsFromDropSession:)]
                           ? [d tabBarController:_owner sidebar:_owner.sidebar sidebarAction:r.action group:_groups[name] operationForAcceptingItemsFromDropSession:session]
                           : UIDropOperationCancel;
  if (!ask && op >= UIDropOperationCopy && [d respondsToSelector:@selector(tabBarController:sidebar:sidebarAction:group:acceptItemsFromDropSession:)])
    [d tabBarController:_owner sidebar:_owner.sidebar sidebarAction:r.action group:_groups[name] acceptItemsFromDropSession:session];
  return op;
}
- (UICollectionViewDropProposal *)collectionView:(UICollectionView *)list dropSessionDidUpdate:(id<UIDropSession>)session withDestinationIndexPath:(NSIndexPath *)path {
  return [[UICollectionViewDropProposal alloc] initWithDropOperation:[self take:session at:path ask:YES] intent:UICollectionViewDropIntentInsertIntoDestinationIndexPath];
}
- (void)collectionView:(UICollectionView *)list performDropWithCoordinator:(id<UICollectionViewDropCoordinator>)drop { [self take:drop.session at:drop.destinationIndexPath ask:NO]; }

// ---- Its bar, and the place of everything ----

- (void)toggle { [_owner _apxToggleSidebar]; }
- (void)edit { [_owner _apxSetEditing:!_isEditing]; }
- (void)setIsEditing:(BOOL)editing {
  if (editing == _isEditing) return;
  _isEditing = editing;
  _list.editing = editing;
  [self refresh];
}
- (BOOL)canBeArranged {
  for (UITab *t in _owner.tabs)
    for (UITab *one in t._apxAll) {
      if (one.allowsHiding || ([one isKindOfClass:[UITabGroup class]] && ((UITabGroup *)one).allowsReordering)) return YES;
      UITabPlacement p = one.preferredPlacement;
      if (p == UITabPlacementDefault || p == UITabPlacementOptional || p == UITabPlacementMovable) return YES;
    }
  return NO;
}
// UNDOCUMENTED: that there is no button when the app lets the user change nothing.
- (void)dressBar {
  UITabBarControllerSidebar *sidebar = _owner.sidebar;
  if (!_barItem.leftBarButtonItem) {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"sidebar.left"] style:UIBarButtonItemStylePlain target:self action:@selector(toggle)];
    b.accessibilityLabel = @"Hide Sidebar";
    _barItem.leftBarButtonItem = b;
  }
  BOOL can = [self canBeArranged];
  UIBarButtonItem *right = nil;
  __weak ApxTabSidebarView *me = self;
  if (_isEditing) {
    right = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(edit)];
  } else if (sidebar.navigationOverflowItems) {
    NSMutableArray *all = [NSMutableArray arrayWithObject:sidebar.navigationOverflowItems];
    if (can) [all addObject:[UIAction actionWithTitle:@"Edit Sidebar" image:nil identifier:nil handler:^(UIAction *a) { [me edit]; }]];
    right = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:[UIMenu menuWithTitle:@"" children:all]];
    right.accessibilityLabel = apx_kit_string(@"More");
  } else if (can) {
    right = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemEdit target:self action:@selector(edit)];
  }
  _barItem.rightBarButtonItems = [right ? @[ right ] : @[] arrayByAddingObjectsFromArray:sidebar._apxBarItems ?: @[]];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  UIEdgeInsets safe = self.safeAreaInsets;
  UIView *bottom = _owner.sidebar.bottomBarView;
  double low = 0;
  if (bottom.superview == self) {
    low = ceil([bottom systemLayoutSizeFittingSize:CGSizeMake(b.size.width, 0) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height);
    if (low <= 0) low = bottom.intrinsicContentSize.height > 0 ? bottom.intrinsicContentSize.height : bottom.bounds.size.height;
    bottom.frame = CGRectMake(0, b.size.height - safe.bottom - low, b.size.width, low);
  }
  _bar.frame = CGRectMake(0, safe.top, b.size.width, 44);
  _list.frame = CGRectMake(0, safe.top + 44, b.size.width, MAX(0, b.size.height - safe.top - 44 - low - (low ? safe.bottom : 0)));
  double thin = 1 / UIScreen.mainScreen.scale;
  _line.frame = CGRectMake(apx_right_to_left(self) ? 0 : b.size.width - thin, 0, thin, b.size.height);
}
@end
