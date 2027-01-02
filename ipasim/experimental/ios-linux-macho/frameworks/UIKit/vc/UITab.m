// Tabs as objects: what UITabBarController.tabs has. The controller hears of every change and brings its bars up to date with the next layout.
#import "Tabs_Private.h"
#import <objc/runtime.h>

static char kTabOf;
@implementation UIViewController (UITab)
- (UITab *)tab {
  UITab *(^get)(void) = objc_getAssociatedObject(self, &kTabOf);
  return get ? get() : nil;
}
@end

@implementation UITab {
  UITabBarItem *_item;
  UIViewController *(^_provider)(UITab *);
  UIViewController *_made;
}
- (instancetype)initWithTitle:(NSString *)title image:(UIImage *)image identifier:(NSString *)identifier viewControllerProvider:(UIViewController *(^)(UITab *))provider {
  if ((self = [super init])) {
    _title = [title copy] ?: @"", _image = image, _identifier = [identifier copy] ?: @"", _provider = [provider copy];
    _enabled = YES, _hides = -1;
    _item = [[UITabBarItem alloc] initWithTitle:_title image:image tag:0];
  }
  return self;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; identifier = %@; title = %@>", self.class, self, _identifier, _title]; }

- (UITabBarItem *)_apxItem { return _item; }
- (UITabBarController *)tabBarController { return _owner; }
- (UITabGroup *)parent { return _group; }
- (void)_apxSetOwner:(UITabBarController *)owner group:(UITabGroup *)group { _owner = owner, _group = group; }
- (void)_apxChanged { [_owner _apxTabsChanged]; }
- (NSArray<UITab *> *)_apxAll { return @[ self ]; }
- (NSArray<UITab *> *)_apxShown { return @[]; }
- (BOOL)_apxIsOut { return self.hidden || _group._apxIsOut; }
- (BOOL)_apxHasController { return _provider != nil || _made != nil; }
- (UIViewController *)_apxMade { return _made; }
- (BOOL)_apxLeads:(UITab *)other {
  for (; other; other = other->_group) if (other == self) return YES;
  return NO;
}
- (UITab *)_apxTarget { return self; }

// UNDOCUMENTED: that asking for it makes it. Apps set up what is in a tab that nobody has been to yet, for a link to open.
- (UIViewController *)viewController {
  if (_made || !_provider) return _made;
  UIViewController *(^make)(UITab *) = _provider;
  UIViewController *vc = make(self);
  if (_made || !vc) return _made;  // it was asked for in there
  __weak UITab *me = self;
  objc_setAssociatedObject(vc, &kTabOf, ^{ return me; }, OBJC_ASSOCIATION_COPY_NONATOMIC);
  return _made = vc;
}

- (void)setTitle:(NSString *)title {
  _title = [title copy] ?: @"";
  _item.title = _title;
  [self _apxChanged];
}
- (void)setSubtitle:(NSString *)subtitle {
  _subtitle = [subtitle copy];
  [self _apxChanged];
}
- (void)setImage:(UIImage *)image {
  _image = image;
  _item.image = image;
  [self _apxChanged];
}
- (void)setSelectedImage:(UIImage *)image {
  _selectedImage = image;
  _item.selectedImage = image;
  [self _apxChanged];
}
- (void)setBadgeValue:(NSString *)value {
  _badgeValue = [value copy];
  _item.badgeValue = _badgeValue;
  [self _apxChanged];
}
- (void)setEnabled:(BOOL)enabled {
  _enabled = enabled;
  _item.enabled = enabled;
  [self _apxChanged];
}
- (BOOL)isHidden { return _hides < 0 ? _hiddenByDefault : _hides; }
- (void)setHidden:(BOOL)hidden {
  _hides = hidden;
  [self _apxChanged];
}
- (void)setHiddenByDefault:(BOOL)hidden {
  _hiddenByDefault = hidden;
  [self _apxChanged];
}
- (void)setAllowsHiding:(BOOL)allows {
  _allowsHiding = allows;
  [self _apxChanged];
}
- (void)setPreferredPlacement:(UITabPlacement)placement {
  _preferredPlacement = placement;
  [self _apxChanged];
}
- (BOOL)hasVisiblePlacement { return [_owner _apxInBar:self]; }
- (UITabGroup *)managingTabGroup {
  UITabGroup *found = nil;
  for (UITab *t = self; t; t = t->_group)
    if ([t isKindOfClass:[UITabGroup class]] && ((UITabGroup *)t).managingNavigationController) found = (UITabGroup *)t;
  return found;
}
- (NSArray<UIViewController *> *)_apxStack:(UITabGroup *)from {
  NSMutableArray<UITab *> *path = [NSMutableArray array];
  for (UITab *t = self; t; t = t->_group) {
    [path insertObject:t atIndex:0];
    if (t == from) break;
  }
  NSMutableArray *all = [NSMutableArray array];
  UITabBarController *owner = _owner;
  id<UITabBarControllerDelegate> d = owner.delegate;
  for (UITab *t in path) {
    UIViewController *vc = t.viewController;
    NSArray *own = vc && vc != from.managingNavigationController ? @[ vc ] : @[];
    // Documented: what is pushed on top is a part of what is proposed for the last tab, so that it stays.
    if (t == self && _pushed.count) own = [own arrayByAddingObjectsFromArray:_pushed];
    if ([d respondsToSelector:@selector(tabBarController:displayedViewControllersForTab:proposedViewControllers:)])
      own = [d tabBarController:owner displayedViewControllersForTab:t proposedViewControllers:own] ?: @[];
    for (UIViewController *one in own) if (![all containsObject:one]) [all addObject:one];
    NSMutableArray *base = [own mutableCopy];
    if (t->_pushed) [base removeObjectsInArray:t->_pushed];
    t->_own = base;
  }
  return all;
}
@end

@implementation UITabGroup {
  NSArray<NSString *> *_order;
}
- (instancetype)initWithTitle:(NSString *)title image:(UIImage *)image identifier:(NSString *)identifier children:(NSArray<UITab *> *)children
       viewControllerProvider:(UIViewController *(^)(UITab *))provider {
  if ((self = [super initWithTitle:title image:image identifier:identifier viewControllerProvider:provider])) {
    _open = -1, _order = @[], _sidebarActions = @[];
    self.children = children;
  }
  return self;
}
- (void)_apxSetOwner:(UITabBarController *)owner group:(UITabGroup *)group {
  [super _apxSetOwner:owner group:group];
  for (UITab *t in _children) [t _apxSetOwner:owner group:self];
}
- (void)setChildren:(NSArray<UITab *> *)children {
  for (UITab *old in _children) if (![children containsObject:old] && old->_group == self) [old _apxSetOwner:nil group:nil];
  _children = [children copy] ?: @[];
  for (UITab *t in _children) [t _apxSetOwner:_owner group:self];
  [_owner _apxTabsChanged];
}
- (NSArray<UITab *> *)_apxAll {
  NSMutableArray *all = [NSMutableArray arrayWithObject:self];
  for (UITab *t in _children) [all addObjectsFromArray:t._apxAll];
  return all;
}
- (NSArray<UITab *> *)_apxShown {
  NSMutableArray *shown = [NSMutableArray array];
  for (UITab *t in self.displayOrder) if (!t.hidden) [shown addObject:t];
  return shown;
}
- (UITab *)tabForIdentifier:(NSString *)identifier {
  for (UITab *t in self._apxAll) if (t != self && [t.identifier isEqual:identifier]) return t;
  return nil;
}
- (UITab *)selectedChild {
  UITab *t = _picked;
  return [_children containsObject:t] ? t : nil;
}
- (void)setSelectedChild:(UITab *)child {
  if (child && ![_children containsObject:child])
    [NSException raise:NSInvalidArgumentException format:@"%@ is not a child of %@", child, self];
  _picked = child;
  UITab *now = _owner.selectedTab;
  if (now && [self _apxLeads:now]) _owner.selectedTab = child ? child._apxTarget : self;
}
// UNDOCUMENTED: the order of these. A group that shows something itself does so until one of its children is picked, unless it names one;
// one that shows nothing opens its first.
- (UITab *)_apxTarget {
  UITab *t = self.selectedChild;
  if (t && !t.hidden && t.enabled) return t._apxTarget;
  if (_isSidebarDestination) return self;
  t = _defaultChildIdentifier ? [self tabForIdentifier:_defaultChildIdentifier] : nil;
  if (t && !t._apxIsOut) return t._apxTarget;
  if (self._apxHasController) return self;
  for (UITab *c in self._apxShown) if (c.enabled) return c._apxTarget;
  return self;
}
- (NSArray<NSString *> *)displayOrderIdentifiers {
  NSMutableArray *all = [NSMutableArray array];
  for (UITab *t in self.displayOrder) [all addObject:t.identifier];
  return all;
}
- (void)setDisplayOrderIdentifiers:(NSArray<NSString *> *)identifiers {
  _order = [identifiers copy] ?: @[];
  [_owner _apxTabsChanged];
}
// Those that the order does not name come after the others.
- (NSArray<UITab *> *)displayOrder {
  if (!_order.count) return _children;
  NSMutableArray *rest = [_children mutableCopy], *all = [NSMutableArray array];
  for (NSString *name in _order)
    for (UITab *t in rest)
      if ([t.identifier isEqual:name]) {
        [all addObject:t];
        [rest removeObjectIdenticalTo:t];
        break;
      }
  return [all arrayByAddingObjectsFromArray:rest];
}
- (void)setSidebarActions:(NSArray<UIAction *> *)actions {
  _sidebarActions = [actions copy] ?: @[];
  [_owner _apxTabsChanged];
}
- (void)setSidebarAppearance:(UITabGroupSidebarAppearance)appearance {
  _sidebarAppearance = appearance;
  [_owner _apxTabsChanged];
}
- (void)setCollapsedByDefault:(BOOL)collapsed {
  _collapsedByDefault = collapsed;
  [_owner _apxTabsChanged];
}
- (void)setIsSidebarDestination:(BOOL)is {
  _isSidebarDestination = is;
  [_owner _apxTabsChanged];
}
- (void)setAllowsReordering:(BOOL)allows {
  _allowsReordering = allows;
  [_owner _apxTabsChanged];
}
- (void)setManagingNavigationController:(UINavigationController *)nav {
  if (nav != _managingNavigationController) _built = nil, _builtFor = nil;
  _managingNavigationController = nav;
  [_owner _apxTabsChanged];
}
@end

@implementation UISearchTab
// UNDOCUMENTED: the identifier's text.
+ (NSString *)identifier { return @"com.apple.UIKit.search"; }
- (instancetype)initWithTitle:(NSString *)title image:(UIImage *)image identifier:(NSString *)identifier viewControllerProvider:(UIViewController *(^)(UITab *))provider {
  // Documented for SwiftUI's search role: it is pinned unless told otherwise.
  if ((self = [super initWithTitle:title image:image identifier:identifier viewControllerProvider:provider])) self.preferredPlacement = UITabPlacementPinned;
  return self;
}
- (instancetype)initWithViewControllerProvider:(UIViewController *(^)(UITab *))provider {
  return [self initWithTitle:apx_kit_string(@"Search") image:[UIImage systemImageNamed:@"magnifyingglass"] identifier:UISearchTab.identifier viewControllerProvider:provider];
}
@end
