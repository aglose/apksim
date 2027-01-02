#import "Bars_Private.h"
#import "TitleMenu_Private.h"

@implementation UIBarMinimization
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone {
  UIBarMinimization *m = [[self.class allocWithZone:zone] init];
  m->_minimizationBehavior = _minimizationBehavior, m->_restorationBehavior = _restorationBehavior, m->_safeAreaAdjustment = _safeAreaAdjustment;
  return m;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_minimizationBehavior forKey:@"minimization"], [c encodeInteger:_restorationBehavior forKey:@"restoration"], [c encodeInteger:_safeAreaAdjustment forKey:@"safeArea"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _minimizationBehavior = [c decodeIntegerForKey:@"minimization"], _restorationBehavior = [c decodeIntegerForKey:@"restoration"], _safeAreaAdjustment = [c decodeIntegerForKey:@"safeArea"];
  return self;
}
@end

@implementation UINavigationItem {
  NSArray<UIBarButtonItem *> *_left, *_right;
  NSString *_subtitle;
  UIBarButtonItem *_overflow;
  NSArray<UIBarButtonItemGroup *> *_leadingItemGroups, *_centerItemGroups, *_trailingItemGroups;
}
- (instancetype)init { return [self initWithTitle:nil]; }
- (instancetype)initWithTitle:(NSString *)title {
  if ((self = [super init])) {
    _title = [title copy];
    _hidesSearchBarWhenScrolling = YES;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self initWithTitle:[c decodeObjectForKey:@"UITitle"]])) {
    _prompt = [[c decodeObjectForKey:@"UIPrompt"] copy];
    _titleView = [c decodeObjectForKey:@"UITitleView"];
    _backBarButtonItem = [c decodeObjectForKey:@"UIBackBarButtonItem"];
    _hidesBackButton = [c decodeBoolForKey:@"UIHidesBackButton"];
    _largeTitleDisplayMode = [c decodeIntegerForKey:@"UILargeTitleDisplayMode"];
    id left = [c decodeObjectForKey:@"UILeftBarButtonItems"] ?: [c decodeObjectForKey:@"UILeftBarButtonItem"];
    id right = [c decodeObjectForKey:@"UIRightBarButtonItems"] ?: [c decodeObjectForKey:@"UIRightBarButtonItem"];
    if (left) _left = [left isKindOfClass:[NSArray class]] ? left : @[ left ];
    if (right) _right = [right isKindOfClass:[NSArray class]] ? right : @[ right ];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  if (_title) [c encodeObject:_title forKey:@"UITitle"];
  if (_prompt) [c encodeObject:_prompt forKey:@"UIPrompt"];
  if (_titleView) [c encodeObject:_titleView forKey:@"UITitleView"];
  if (_backBarButtonItem) [c encodeObject:_backBarButtonItem forKey:@"UIBackBarButtonItem"];
  [c encodeBool:_hidesBackButton forKey:@"UIHidesBackButton"];
  [c encodeInteger:_largeTitleDisplayMode forKey:@"UILargeTitleDisplayMode"];
  if (_left.count) [c encodeObject:_left forKey:@"UILeftBarButtonItems"];
  if (_right.count) [c encodeObject:_right forKey:@"UIRightBarButtonItems"];
}
- (void)_apxChanged { [(id<ApxBar>)_bar _apxItemsChanged]; }
#define CHANGE(type, setter, ivar) \
  -(void)setter : (type)value {    \
    ivar = value;                  \
    [self _apxChanged];            \
  }
- (void)setTitle:(NSString *)title {
  if (title == _title || [title isEqualToString:_title]) return;
  _title = [title copy];
  [self _apxChanged];
}
- (void)setTitleView:(UIView *)view {
  if (view == _titleView) return;
  [_titleView removeFromSuperview];
  _titleView = view;
  [self _apxChanged];
}
- (void)setSubtitle:(NSString *)subtitle {
  if (subtitle == _subtitle || [subtitle isEqualToString:_subtitle]) return;
  _subtitle = [subtitle copy];
  [self _apxChanged];
}
- (NSString *)subtitle { return _attributedSubtitle ? _attributedSubtitle.string : _subtitle; }
- (void)setSubtitleView:(UIView *)view {
  if (view == _subtitleView) return;
  [_subtitleView removeFromSuperview];
  _subtitleView = view;
  [self _apxChanged];
}
- (void)setLargeSubtitleView:(UIView *)view {
  if (view == _largeSubtitleView) return;
  [_largeSubtitleView removeFromSuperview];
  _largeSubtitleView = view;
  [self _apxChanged];
}
CHANGE(NSAttributedString *, setAttributedTitle, _attributedTitle)
CHANGE(NSAttributedString *, setAttributedSubtitle, _attributedSubtitle)
CHANGE(NSAttributedString *, setLargeAttributedSubtitle, _largeAttributedSubtitle)
CHANGE(NSString *, setLargeTitle, _largeTitle)
CHANGE(NSString *, setLargeSubtitle, _largeSubtitle)
// Under the large title: what is said for there, or else the subtitle.
- (UIView *)_apxLargeSubtitle { return _largeSubtitleView ?: _largeAttributedSubtitle || _largeSubtitle ? nil : _subtitleView; }
- (id)_apxLargeSubtitleText { return _largeAttributedSubtitle ?: _largeSubtitle ?: _attributedSubtitle ?: _subtitle; }
- (BOOL)_apxHasLargeSubtitle { return [self _apxLargeSubtitle] || [[self _apxLargeSubtitleText] length]; }
@synthesize navigationBarMinimization = _navigationBarMinimization;
- (UIBarMinimization *)navigationBarMinimization { return _navigationBarMinimization ?: (_navigationBarMinimization = [UIBarMinimization new]); }
- (void)setNavigationBarMinimization:(UIBarMinimization *)m {
  _navigationBarMinimization = [m copy];
  [self _apxChanged];
}
CHANGE(NSString *, setPrompt, _prompt)
CHANGE(UIBarButtonItem *, setBackBarButtonItem, _backBarButtonItem)
CHANGE(NSString *, setBackButtonTitle, _backButtonTitle)
CHANGE(UIAction *, setBackAction, _backAction)
CHANGE(UINavigationItemBackButtonDisplayMode, setBackButtonDisplayMode, _backButtonDisplayMode)
CHANGE(BOOL, setLeftItemsSupplementBackButton, _leftItemsSupplementBackButton)
CHANGE(UINavigationItemLargeTitleDisplayMode, setLargeTitleDisplayMode, _largeTitleDisplayMode)
CHANGE(UINavigationItemStyle, setStyle, _style)
CHANGE(UINavigationItemTitleAlignment, setTitleAlignment, _titleAlignment)
CHANGE(UIDocumentProperties *, setDocumentProperties, _documentProperties)
CHANGE(UIDeferredMenuElement *, setAdditionalOverflowItems, _additionalOverflowItems)
- (void)setTitleMenuProvider:(UIMenu * (^)(NSArray<UIMenuElement *> *))provider {
  _titleMenuProvider = [provider copy];
  [self _apxChanged];
}
- (void)setRenameDelegate:(id<UINavigationItemRenameDelegate>)delegate {
  _renameDelegate = delegate;
  if (!delegate) [_bar _apxCancelRenamingOf:self];
  [self _apxChanged];
}
- (BOOL)_apxHasTitleMenu { return _titleMenuProvider || _documentProperties || _renameDelegate; }
// Documented: asked before the user is offered it.
- (BOOL)_apxCanRename {
  id<UINavigationItemRenameDelegate> d = _renameDelegate;
  return d && (![d respondsToSelector:@selector(navigationItemShouldBeginRenaming:)] || [d navigationItemShouldBeginRenaming:self]);
}
#define GROUPS(setter, getter, ivar)                                                   \
  -(void)setter : (NSArray<UIBarButtonItemGroup *> *)groups {                          \
    for (UIBarButtonItemGroup *g in ivar)                                              \
      if (![groups containsObject:g]) g->_bar = nil;                                   \
    ivar = [groups copy];                                                              \
    for (UIBarButtonItemGroup *g in ivar) g->_bar = self;                              \
    [self _apxChanged];                                                                \
  }                                                                                    \
  -(NSArray<UIBarButtonItemGroup *> *)getter { return ivar ?: @[]; }
GROUPS(setLeadingItemGroups, leadingItemGroups, _leadingItemGroups)
GROUPS(setCenterItemGroups, centerItemGroups, _centerItemGroups)
GROUPS(setTrailingItemGroups, trailingItemGroups, _trailingItemGroups)
- (void)setPinnedTrailingGroup:(UIBarButtonItemGroup *)group {
  if (group == _pinnedTrailingGroup) return;
  if (_pinnedTrailingGroup) _pinnedTrailingGroup->_bar = nil;
  _pinnedTrailingGroup = group;
  if (group) group->_bar = self;
  [self _apxChanged];
}
- (void)setCustomizationIdentifier:(NSString *)identifier {
  _customizationIdentifier = [identifier copy];
  [self _apxChanged];
}
- (NSString *)_apxCustomKey { return [@"UINavigationItem.customization." stringByAppendingString:_customizationIdentifier]; }
static NSArray<NSString *> *names_of(NSDictionary *kept, NSString *part) {
  NSArray *names = kept[part];
  if (![names isKindOfClass:[NSArray class]]) return @[];
  for (id n in names) if (![n isKindOfClass:[NSString class]]) return @[];
  return names;
}
// A fixed group keeps its place among the others. One that the app has added since is there as the app says, after the rest.
- (NSArray<UIBarButtonItemGroup *> *)_apxArranged {
  NSDictionary *kept = _customizationIdentifier ? [NSUserDefaults.standardUserDefaults dictionaryForKey:[self _apxCustomKey]] : nil;
  NSArray<NSString *> *in = names_of(kept, @"in"), *out = names_of(kept, @"out");
  NSMutableDictionary<NSString *, UIBarButtonItemGroup *> *known = [NSMutableDictionary dictionary];
  NSMutableArray<UIBarButtonItemGroup *> *movable = [NSMutableArray array], *order = [NSMutableArray array], *all = [NSMutableArray array];
  for (UIBarButtonItemGroup *g in _centerItemGroups)
    if (g->_identifier && !known[g->_identifier]) known[g->_identifier] = g, [movable addObject:g];
  for (NSString *name in in) {
    UIBarButtonItemGroup *g = known[name];
    if (g && ![order containsObject:g]) g->_isLeftOut = NO, [order addObject:g];
  }
  for (UIBarButtonItemGroup *g in movable) {
    if ([order containsObject:g]) continue;
    g->_isLeftOut = g->_isOptional && ([out containsObject:g->_identifier] || g->_isExtra);
    [order addObject:g];
  }
  NSUInteger next = 0;
  for (UIBarButtonItemGroup *g in _centerItemGroups) [all addObject:[movable containsObject:g] ? order[next++] : g];
  return all;
}
- (void)_apxKeep:(NSArray<NSString *> *)in out:(NSArray<NSString *> *)out {
  if (!_customizationIdentifier) return;
  if (in) [NSUserDefaults.standardUserDefaults setObject:@{ @"in" : in, @"out" : out ?: @[] } forKey:[self _apxCustomKey]];
  else [NSUserDefaults.standardUserDefaults removeObjectForKey:[self _apxCustomKey]];
  [self _apxChanged];
}
- (BOOL)_apxMayBeArranged {
  if (!_customizationIdentifier || _bar.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPad) return NO;
  for (UIBarButtonItemGroup *g in _centerItemGroups) if (g->_identifier && !g.hidden) return YES;
  return NO;
}
static void add_groups(NSArray<UIBarButtonItemGroup *> *groups, NSMutableArray<UIBarButtonItem *> *to) {
  for (UIBarButtonItemGroup *g in groups)
    if (!g.hidden && !g->_isLeftOut) [to addObjectsFromArray:g.barButtonItems];
}
- (NSArray<UIBarButtonItem *> *)_apxLeading {
  if (!_leadingItemGroups.count) return _left;
  NSMutableArray *all = [NSMutableArray arrayWithArray:_left ?: @[]];
  add_groups(_leadingItemGroups, all);
  return all;
}
- (NSArray<UIBarButtonItem *> *)_apxCenter {
  NSMutableArray *all = [NSMutableArray array];
  add_groups([self _apxArranged], all);
  return all;
}
// What has no place in the bar, or is to be found there however the bar looks.
- (NSArray<UIMenuElement *> *)_apxOverflow:(BOOL)center {
  NSMutableArray *all = [NSMutableArray array];
  for (UIBarButtonItemGroup *g in [self _apxArranged])
    if (!g.hidden && (!center || g->_isLeftOut) && (!g->_isLeftOut || g.alwaysAvailable)) [all addObject:[g _apxElement]];
  for (UIBarButtonItemGroup *g in [(_leadingItemGroups ?: @[]) arrayByAddingObjectsFromArray:_trailingItemGroups ?: @[]])
    if (!g.hidden && g->_isLeftOut && g.alwaysAvailable) [all addObject:[g _apxElement]];
  if (_additionalOverflowItems) [all addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ _additionalOverflowItems ]]];
  if (center && [self _apxMayBeArranged]) {
    __weak UINavigationItem *me = self;
    [all addObject:[UIAction actionWithTitle:apx_kit_string(@"Customize Toolbar") image:[UIImage systemImageNamed:@"slider.horizontal.3"] identifier:nil
                                     handler:^(UIAction *a) {
                                       UINavigationItem *item = me;
                                       if (item) apx_choose_bar_groups(item, item->_bar);
                                     }]];
  }
  return all;
}
// From the edge inwards: the pinned group, the button of the overflow menu, the groups and the app's items.
- (NSArray<UIBarButtonItem *> *)_apxTrailing:(BOOL)center {
  NSArray *over = [self _apxOverflow:center];
  if (!_trailingItemGroups.count && !_pinnedTrailingGroup && !over.count) return _overflow = nil, _right;
  NSMutableArray *all = [NSMutableArray array], *some = [NSMutableArray array];
  if (_pinnedTrailingGroup) add_groups(@[ _pinnedTrailingGroup ], all);
  all = [all.reverseObjectEnumerator.allObjects mutableCopy];
  if (over.count) {
    if (!_overflow) {
      _overflow = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:nil];
      _overflow.accessibilityLabel = @"More";
    }
    [_overflow _apxSetMenuQuietly:[UIMenu menuWithChildren:over]];  // the bar is being laid out, and would be again
    [all addObject:_overflow];
  } else _overflow = nil;
  add_groups(_trailingItemGroups, some);
  [all addObjectsFromArray:some.reverseObjectEnumerator.allObjects];
  [all addObjectsFromArray:_right ?: @[]];
  return all;
}
- (id<UIPopoverPresentationControllerSourceItem>)overflowPresentationSource { return (id)_overflow; }
CHANGE(UISearchController *, setSearchController, _searchController)
CHANGE(UINavigationBarAppearance *, setStandardAppearance, _standardAppearance)
CHANGE(UINavigationBarAppearance *, setScrollEdgeAppearance, _scrollEdgeAppearance)
CHANGE(UINavigationBarAppearance *, setCompactAppearance, _compactAppearance)
CHANGE(UINavigationBarAppearance *, setCompactScrollEdgeAppearance, _compactScrollEdgeAppearance)
- (void)setHidesBackButton:(BOOL)hides { [self setHidesBackButton:hides animated:NO]; }
- (void)setHidesBackButton:(BOOL)hides animated:(BOOL)animated {
  _hidesBackButton = hides;
  [self _apxChanged];
}
- (void)_apxSet:(NSArray<UIBarButtonItem *> *__strong *)slot to:(NSArray<UIBarButtonItem *> *)items {
  for (UIBarButtonItem *old in *slot)
    if (![items containsObject:old]) [old.view removeFromSuperview], old->_owner = nil;
  *slot = [items copy];
  [self _apxChanged];
}
- (NSArray<UIBarButtonItem *> *)leftBarButtonItems { return _left; }
- (NSArray<UIBarButtonItem *> *)rightBarButtonItems { return _right; }
- (void)setLeftBarButtonItems:(NSArray<UIBarButtonItem *> *)items { [self _apxSet:&_left to:items]; }
- (void)setRightBarButtonItems:(NSArray<UIBarButtonItem *> *)items { [self _apxSet:&_right to:items]; }
- (void)setLeftBarButtonItems:(NSArray<UIBarButtonItem *> *)items animated:(BOOL)animated {
  [self _apxSet:&_left to:items];
}
- (void)setRightBarButtonItems:(NSArray<UIBarButtonItem *> *)items animated:(BOOL)animated {
  [self _apxSet:&_right to:items];
}
- (UIBarButtonItem *)leftBarButtonItem { return _left.firstObject; }
- (UIBarButtonItem *)rightBarButtonItem { return _right.firstObject; }
- (void)setLeftBarButtonItem:(UIBarButtonItem *)item { [self setLeftBarButtonItem:item animated:NO]; }
- (void)setRightBarButtonItem:(UIBarButtonItem *)item { [self setRightBarButtonItem:item animated:NO]; }
- (void)setLeftBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
  [self _apxSet:&_left to:item ? @[ item ] : nil];
}
- (void)setRightBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
  [self _apxSet:&_right to:item ? @[ item ] : nil];
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p; title = '%@'>", [self class], self, _title ?: @""];
}
@end

@interface NSObject (ApxRenaming)
- (void)_apxNavigationItem:(UINavigationItem *)item isRenamedTo:(NSString *)title;
@end
@interface UINavigationBar () <ApxBar>
@end

@implementation _UINavigationBarContentView
- (void)layoutMarginsDidChange {
  [super layoutMarginsDidChange];
  [self.superview setNeedsLayout];
}
@end
@interface _UINavigationBarLargeTitleView : UIView
@end
@implementation _UINavigationBarLargeTitleView
@end

@implementation UINavigationBar {
  NSMutableArray<UINavigationItem *> *_items;
  _UIBarBackground *_backdrop;
  UILabel *_titleLabel, *_largeLabel, *_promptLabel, *_subtitleLabel, *_largeSubtitleLabel;
  _UINavigationBarContentView *_content;
  double _side;  // the margin that the bar gave it
  UIView *_largeClip;
  UIButton *_back;
  UIBarButtonItem *_noBackItem;  // stands for the item that the app has not given, to take the appearance of items
  CGFloat _titleShift;
  void (^_backAction)(void);
  BOOL _scrolled, _inSheet, _searching;
  double _large;
  NSMutableDictionary *_images;
  NSMutableSet<UIView *> *_placed;
  UIButton *_titleButton;     // instead of the title when it opens a menu
  UITextField *_renameField;  // instead of either while the user writes another one
  UINavigationItem *_renamed;
  __weak UIScrollEdgeEffect *_edge;
}
@dynamic tintColor;

- (void)_apxSetUp {
  _items = [NSMutableArray array];
  _translucent = YES;
  _standardAppearance = [[UINavigationBarAppearance alloc] init];
  _backdrop = [[_UIBarBackground alloc] initWithFrame:CGRectZero];
  [self addSubview:_backdrop];
  _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
  _titleLabel.textAlignment = NSTextAlignmentCenter;
  _titleLabel.accessibilityTraits = UIAccessibilityTraitHeader;
  _content = [[_UINavigationBarContentView alloc] initWithFrame:CGRectZero];
  _content.insetsLayoutMarginsFromSafeArea = NO;
  [_content addSubview:_titleLabel];
  [self addSubview:_content];
  _large = -1;
  _placed = [NSMutableSet set];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    _barStyle = [c decodeIntegerForKey:@"UIBarStyle"];
    if ([c containsValueForKey:@"UIPrefersLargeTitles"])
      _prefersLargeTitles = [c decodeBoolForKey:@"UIPrefersLargeTitles"];
    self.items = [c decodeObjectForKey:@"UIItems"];
  }
  return self;
}
- (UIBarPosition)barPosition {
  id<UINavigationBarDelegate> d = _delegate;
  return [d respondsToSelector:@selector(positionForBar:)] ? [d positionForBar:self] : UIBarPositionTop;
}

// ---- Items ----

- (void)_apxItemsChanged {
  [self setNeedsLayout];
  UIView *up = self.superview;
  if ([up._apxViewController isKindOfClass:[UINavigationController class]]) [up setNeedsLayout];
}
- (NSArray<UINavigationItem *> *)items { return [_items copy]; }
- (void)setItems:(NSArray<UINavigationItem *> *)items { [self setItems:items animated:NO]; }
- (void)setItems:(NSArray<UINavigationItem *> *)items animated:(BOOL)animated {
  for (UINavigationItem *old in _items)
    if (![items containsObject:old]) old->_bar = nil;
  _items = [items mutableCopy] ?: [NSMutableArray array];
  for (UINavigationItem *i in _items) i->_bar = self;
  _large = -1;
  [self _apxItemsChanged];
}
// Private on iOS too: [bar setValue:@YES forKey:@"hidesShadow"] is the line below the bar gone.
- (void)_setHidesShadow:(BOOL)hides {
  _backdrop.hidesShadow = hides;
  [self setNeedsLayout];
}
- (BOOL)_hidesShadow { return _backdrop.hidesShadow; }
- (UIView *)_backgroundView { return _backdrop; }  // apps ask for it by this name, to fade it or to give it a height
- (UINavigationItem *)topItem { return _items.lastObject; }
- (UINavigationItem *)backItem { return _items.count > 1 ? _items[_items.count - 2] : nil; }
- (void)pushNavigationItem:(UINavigationItem *)item animated:(BOOL)animated {
  id<UINavigationBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(navigationBar:shouldPushItem:)] && ![d navigationBar:self shouldPushItem:item])
    return;
  [self setItems:[_items arrayByAddingObject:item] animated:animated];
  if ([d respondsToSelector:@selector(navigationBar:didPushItem:)]) [d navigationBar:self didPushItem:item];
}
- (UINavigationItem *)popNavigationItemAnimated:(BOOL)animated {
  UINavigationItem *item = _items.lastObject;
  if (!item) return nil;
  id<UINavigationBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(navigationBar:shouldPopItem:)] && ![d navigationBar:self shouldPopItem:item])
    return nil;
  [self setItems:[_items subarrayWithRange:NSMakeRange(0, _items.count - 1)] animated:animated];
  if ([d respondsToSelector:@selector(navigationBar:didPopItem:)]) [d navigationBar:self didPopItem:item];
  return item;
}
- (void)_apxSetBack:(void (^)(void))action { _backAction = [action copy]; }
- (void)_apxBackTapped {
  UIAction *own = self.topItem.backAction;
  if (own) return [own _apxPerformWithSender:_back];
  UIBarButtonItem *item = self.backItem.backBarButtonItem;
  if (item.action && item.target)
    return (void)[UIApplication.sharedApplication sendAction:item.action to:item.target from:item forEvent:nil];
  if (_backAction) _backAction();
  else [self popNavigationItemAnimated:YES];
}

// ---- The menu under the title, and another title ----

- (UIResponder *)_apxFirstForCommands {
  UIViewController *vc = self.superview._apxViewController;
  return [vc isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)vc).topViewController ?: vc : self;
}
- (void)_apxTitleTapped {
  UINavigationItem *item = self.topItem;
  UIResponder *first = [self _apxFirstForCommands];
  // UNDOCUMENTED: which commands are suggested besides Rename: here those that the page or what is around it can carry out.
  NSArray *all = @[ @[ @"Duplicate", @"plus.square.on.square", @"duplicate:" ], @[ @"Move", @"folder", @"move:" ], @[ @"Rename", @"pencil", @"rename:" ],
                    @[ @"Export", @"square.and.arrow.up", @"export:" ], @[ @"Print", @"printer", @"print:" ] ];
  NSMutableArray<UIMenuElement *> *suggested = [NSMutableArray array];
  for (NSArray<NSString *> *one in all) {
    UICommand *c = [UICommand commandWithTitle:apx_kit_string(one[0]) image:[UIImage systemImageNamed:one[1]] action:NSSelectorFromString(one[2]) propertyList:nil];
    if ([first targetForAction:c.action withSender:c]) [suggested addObject:c];
  }
  if (!item.titleMenuProvider) [suggested filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UICommand *c, NSDictionary *b) { return c.action == @selector(rename:); }]];
  UIMenu *menu = item.titleMenuProvider ? item.titleMenuProvider(suggested) : [UIMenu menuWithChildren:suggested];
  if (menu.children.count || item.documentProperties) apx_show_title_menu(menu, _titleButton, first, item.documentProperties);
}
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
  return action == @selector(rename:) ? [self.topItem _apxCanRename] : [super canPerformAction:action withSender:sender];
}
- (void)rename:(id)sender {
  UINavigationItem *item = self.topItem;
  if (_renamed || ![item _apxCanRename]) return;
  id<UINavigationItemRenameDelegate> d = item.renameDelegate;
  NSString *title = item.title ?: @"";
  NSRange chosen = NSMakeRange(0, title.length);
  if ([d respondsToSelector:@selector(navigationItem:willBeginRenamingWithSuggestedTitle:selectedRange:)])
    title = [d navigationItem:item willBeginRenamingWithSuggestedTitle:title selectedRange:&chosen] ?: @"";
  if (chosen.location > title.length) chosen = NSMakeRange(title.length, 0);
  chosen.length = MIN(chosen.length, title.length - chosen.location);
  _renamed = item;
  UITextField *f = _renameField = [[UITextField alloc] initWithFrame:CGRectZero];
  f.borderStyle = UITextBorderStyleRoundedRect;
  f.font = apx_title_font();
  f.textAlignment = NSTextAlignmentCenter;
  f.clearButtonMode = UITextFieldViewModeWhileEditing;
  f.returnKeyType = UIReturnKeyDone;
  f.accessibilityLabel = apx_kit_string(@"Rename");
  f.text = title;
  f.delegate = (id)self;
  [f addTarget:self action:@selector(_apxRenaming:) forControlEvents:UIControlEventEditingChanged];
  [self setNeedsLayout];
  [self layoutIfNeeded];
  [f becomeFirstResponder];
  UITextPosition *from = [f positionFromPosition:f.beginningOfDocument offset:chosen.location];
  f.selectedTextRange = [f textRangeFromPosition:from toPosition:[f positionFromPosition:from offset:chosen.length]];
}
- (void)_apxCancelRenamingOf:(UINavigationItem *)item {
  if (!_renamed || _renamed != item) return;
  UITextField *f = _renameField;
  _renamed = nil, _renameField = nil;
  [f resignFirstResponder];
  [self setNeedsLayout];
}
// SwiftUI has the title follow what the user writes.
- (void)_apxRenaming:(UITextField *)f {
  id d = _renamed.renameDelegate;
  if ([d respondsToSelector:@selector(_apxNavigationItem:isRenamedTo:)]) [d _apxNavigationItem:_renamed isRenamedTo:f.text ?: @""];
}
- (BOOL)textFieldShouldReturn:(UITextField *)f {
  [f resignFirstResponder];
  return NO;
}
- (BOOL)textFieldShouldEndEditing:(UITextField *)f {
  id<UINavigationItemRenameDelegate> d = _renamed.renameDelegate;
  return ![d respondsToSelector:@selector(navigationItem:shouldEndRenamingWithTitle:)] || [d navigationItem:_renamed shouldEndRenamingWithTitle:f.text ?: @""];
}
- (void)textFieldDidEndEditing:(UITextField *)f {
  UINavigationItem *item = _renamed;
  if (!item || f != _renameField) return;
  [self _apxCancelRenamingOf:item];
  // UNDOCUMENTED: the bar has the new title at once; a delegate that does not want it writes another one.
  item.title = f.text ?: @"";
  [item.renameDelegate navigationItem:item didEndRenamingWithTitle:f.text ?: @""];
}

// ---- Looks ----

- (void)_apxChanged { [self _apxItemsChanged]; }

CHANGE(UIBarStyle, setBarStyle, _barStyle)
CHANGE(BOOL, setTranslucent, _translucent)
CHANGE(UIColor *, setBarTintColor, _barTintColor)
CHANGE(UIImage *, setShadowImage, _shadowImage)
CHANGE(NSDictionary *, setTitleTextAttributes, _titleTextAttributes)
CHANGE(NSDictionary *, setLargeTitleTextAttributes, _largeTitleTextAttributes)
CHANGE(UIImage *, setBackIndicatorImage, _backIndicatorImage)
CHANGE(UINavigationBarAppearance *, setCompactAppearance, _compactAppearance)
CHANGE(UINavigationBarAppearance *, setScrollEdgeAppearance, _scrollEdgeAppearance)
CHANGE(UINavigationBarAppearance *, setCompactScrollEdgeAppearance, _compactScrollEdgeAppearance)
- (void)setStandardAppearance:(UINavigationBarAppearance *)appearance {
  _standardAppearance = appearance ?: [[UINavigationBarAppearance alloc] init];
  [self _apxItemsChanged];
}
- (void)setPrefersLargeTitles:(BOOL)prefers {
  _prefersLargeTitles = prefers;
  _large = -1;
  [self _apxItemsChanged];
}
- (void)setBackgroundImage:(UIImage *)image forBarPosition:(UIBarPosition)position barMetrics:(UIBarMetrics)metrics {
  if (!_images) _images = [NSMutableDictionary dictionary];
  if (image) _images[@(metrics)] = image;
  else [_images removeObjectForKey:@(metrics)];
  [self _apxItemsChanged];
}
- (UIImage *)backgroundImageForBarPosition:(UIBarPosition)position barMetrics:(UIBarMetrics)metrics {
  return _images[@(metrics)];
}
- (void)setBackgroundImage:(UIImage *)image forBarMetrics:(UIBarMetrics)metrics {
  [self setBackgroundImage:image forBarPosition:UIBarPositionAny barMetrics:metrics];
}
- (UIImage *)backgroundImageForBarMetrics:(UIBarMetrics)metrics { return _images[@(metrics)]; }
- (void)setTitleVerticalPositionAdjustment:(CGFloat)adjustment forBarMetrics:(UIBarMetrics)metrics {
  if (metrics != UIBarMetricsDefault || adjustment == _titleShift) return;
  _titleShift = adjustment;
  [self setNeedsLayout];
}
- (CGFloat)titleVerticalPositionAdjustmentForBarMetrics:(UIBarMetrics)metrics {
  return metrics == UIBarMetricsDefault ? _titleShift : 0;
}
// At the scroll edge the bar has no background unless the app gave it an appearance for there.
- (UINavigationBarAppearance *)_apxAppearance {
  UINavigationItem *item = self.topItem;
  UINavigationBarAppearance *standard = item.standardAppearance ?: _standardAppearance, *a = standard;
  if (_scrolled && !_barTintColor && !_images[@(UIBarMetricsDefault)]) standard = a = apx_edge_look(standard, _edge);
  if (!_scrolled) {
    a = item.scrollEdgeAppearance ?: _scrollEdgeAppearance;
    if (a) return a;
    a = [standard copy];
    [a configureWithTransparentBackground];
  }
  UIImage *image = _images[@(UIBarMetricsDefault)];
  if (!_barTintColor && !image && !_shadowImage && _barStyle == UIBarStyleDefault) return a;
  if (a == standard) a = [standard copy];
  if (_scrolled && _barTintColor) a.backgroundEffect = nil, a.backgroundColor = _barTintColor;
  if (_scrolled && !_barTintColor && _barStyle != UIBarStyleDefault)
    a.backgroundEffect = nil, a.backgroundColor = UIColor.blackColor;
  if (image) a.backgroundEffect = nil, a.backgroundImage = image;
  if (_shadowImage) a.shadowColor = nil, a.shadowImage = _shadowImage.size.width > 0 ? _shadowImage : nil;
  return a;
}

// ---- Large titles ----

- (double)_apxLargeTitleHeight {
  if (_searching || !_prefersLargeTitles || !_items.count ||
      self.window.bounds.size.width > self.window.bounds.size.height)
    return 0;
  NSInteger mode = UINavigationItemLargeTitleDisplayModeAlways;  // the first item's automatic mode shows it
  for (UINavigationItem *i in _items)
    if (i.largeTitleDisplayMode != UINavigationItemLargeTitleDisplayModeAutomatic) mode = i.largeTitleDisplayMode;
  return mode == UINavigationItemLargeTitleDisplayModeNever ? 0 : [self.topItem _apxHasLargeSubtitle] ? 74 : 52;
}
- (void)_apxSetEdge:(UIScrollEdgeEffect *)edge {
  _edge = edge;
  [self setNeedsLayout];
}
- (void)_apxSetScrolled:(BOOL)scrolled large:(double)height {
  if (scrolled == _scrolled && height == _large) return;
  _scrolled = scrolled;
  _large = height;
  [self setNeedsLayout];
}
- (BOOL)_apxInSheet { return _inSheet; }
- (void)set_apxInSheet:(BOOL)sheet { _inSheet = sheet; }
- (BOOL)_apxSearching { return _searching; }
- (void)set_apxSearching:(BOOL)searching {
  if (searching == _searching) return;
  _searching = searching;
  _large = -1;
  [self setNeedsLayout];
}
- (double)_apxRowHeight { return _searching ? 0 : (_inSheet ? 56 : 44) + (self.topItem.prompt.length ? 30 : 0); }
- (CGSize)sizeThatFits:(CGSize)size {
  double w = size.width > 0 && size.width < 1e6 ? size.width : self.superview.bounds.size.width;
  return CGSizeMake(w, [self _apxRowHeight] + (_large >= 0 ? _large : [self _apxLargeTitleHeight]));
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, [self sizeThatFits:CGSizeZero].height); }

// ---- Layout ----

- (NSString *)_apxBackTitle {
  UINavigationItem *back = self.backItem;
  UINavigationItemBackButtonDisplayMode mode = back.backButtonDisplayMode;
  if (mode == UINavigationItemBackButtonDisplayModeMinimal) return @"";
  if (mode == UINavigationItemBackButtonDisplayModeGeneric) return apx_kit_string(@"Back");
  NSString *own = back.backButtonTitle ?: back.backBarButtonItem.title;
  return own ?: back.title.length ? back.title : apx_kit_string(@"Back");
}
- (UIButton *)_apxBackButton:(UINavigationBarAppearance *)look room:(double)room {
  if (!_back) {
    _back = [UIButton buttonWithType:UIButtonTypeSystem];
    [_back addTarget:self action:@selector(_apxBackTapped) forControlEvents:UIControlEventTouchUpInside];
  }
  UIBarButtonItem *item = self.backItem.backBarButtonItem;
  if (!item) item = _noBackItem ?: (_noBackItem = [[UIBarButtonItem alloc] init]);
  apx_apply_item_appearance(item, self);
  item->_owner = self;  // hears of its changes
  UIImage *mark = look.backIndicatorImage ?: _backIndicatorImage ?: self.backItem.backBarButtonItem.image;
  if (!mark) mark = apx_glyph(ApxGlyphChevronBack, 19);
  [_back setImage:mark forState:UIControlStateNormal];
  NSString *full = [self _apxBackTitle];
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSFontAttributeName] = [UIFont systemFontOfSize:17];
  a[NSForegroundColorAttributeName] = item.tintColor ?: self.tintColor;
  [a addEntriesFromDictionary:look.backButtonAppearance.normal.titleTextAttributes ?: @{}];
  [a addEntriesFromDictionary:[item titleTextAttributesForState:UIControlStateNormal] ?: @{}];
  for (NSNumber *state in item->_backFills)
    [_back setBackgroundImage:item->_backFills[state] forState:state.unsignedIntegerValue];
  // The title can be moved; the usual reason to is to get it out of sight.
  UIOffset shift = item->_backShift;
  BOOL away = shift.horizontal <= -60 || fabs(shift.vertical) >= 44 || shift.horizontal >= 400;
  _back.titleEdgeInsets = away ? UIEdgeInsetsZero
                               : UIEdgeInsetsMake(shift.vertical, shift.horizontal, -shift.vertical, -shift.horizontal);
  for (NSString *title in @[ full, apx_kit_string(@"Back"), @"" ]) {
    if ((away || title.length > full.length) && title.length) continue;
    [_back setAttributedTitle:title.length ? [[NSAttributedString alloc] initWithString:title attributes:a] : nil
                     forState:UIControlStateNormal];
    if (_back.intrinsicContentSize.width <= room) break;
  }
  _back.accessibilityLabel = full.length ? full : apx_kit_string(@"Back");
  _back.accessibilityIdentifier = item.accessibilityIdentifier ?: @"BackButton";  // observed in UI tests
  return _back;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  UINavigationItem *item = self.topItem;
  UINavigationBarAppearance *look = [self _apxAppearance];
  UIEdgeInsets safe = self.safeAreaInsets;
  // Right to left, everything is placed as from left to right in a bar seen in a mirror, and turned over at the end.
  BOOL rtl = apx_right_to_left(self);
  if (rtl) safe = UIEdgeInsetsMake(safe.top, safe.right, safe.bottom, safe.left);
  // The background reaches up under the status bar.
  CGPoint origin = [self convertPoint:CGPointZero toView:nil];
  double up = _inSheet                                                                                ? 0
              : self.window && self.barPosition != UIBarPositionAny && origin.y > 0 && origin.y <= 70 ? origin.y
                                                                                                      : 0;
  if (self.superview && ![self.superview._apxViewController isKindOfClass:[UINavigationController class]] &&
      self.barPosition != UIBarPositionTopAttached)
    up = 0;
  _backdrop.frame = CGRectMake(0, -up, b.size.width, b.size.height + up);
  [_backdrop showAppearance:look hairlineAtBottom:YES];
  [self sendSubviewToBack:_backdrop];

  double large = _large >= 0 ? _large : [self _apxLargeTitleHeight], full = [self _apxLargeTitleHeight];
  double prompt = item.prompt.length && !_searching ? 30 : 0, row = [self _apxRowHeight] - prompt;
  if (b.size.height < row) row = b.size.height;
  CGRect area = CGRectMake(safe.left, prompt, b.size.width - safe.left - safe.right, row);
  if (prompt && !_promptLabel) {
    _promptLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _promptLabel.font = [UIFont systemFontOfSize:12];
    _promptLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_promptLabel];
  }
  _promptLabel.text = item.prompt;
  double side = apx_side_margin(b.size.width);
  _promptLabel.frame = CGRectMake(side, 6, b.size.width - 2 * side, prompt ? 18 : 0);

  _content.frame = CGRectMake(0, 0, b.size.width, CGRectGetMaxY(area));
  if (side != _side) _content.layoutMargins = UIEdgeInsetsMake(0, side, 0, side), _side = side;
  UIEdgeInsets margins = _content.layoutMargins;
  if (rtl) margins = UIEdgeInsetsMake(margins.top, margins.right, margins.bottom, margins.left);

  NSMutableSet<UIView *> *now = [NSMutableSet set];
  if (_renamed && _renamed != item) [self _apxCancelRenamingOf:_renamed];  // another page is on top
  // Documented: on an iPad the title of a browser and of an editor is on the leading side, and what is in the center there is in a menu elsewhere.
  BOOL wide = item.style != UINavigationItemStyleNavigator && self.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular;
  BOOL leads = item.titleAlignment == UINavigationItemTitleAlignmentLeading || (wide && item.titleAlignment == UINavigationItemTitleAlignmentAutomatic);
  // On an iPad the tabs may stand in this row: the title is before them then, and the buttons on both sides.
  CGRect tabs = apx_tabs_over(self);
  if (!CGRectIsNull(tabs)) {
    leads = YES;
    double from = rtl ? b.size.width - CGRectGetMaxX(tabs) : tabs.origin.x, to = from + tabs.size.width;
    // Where they stand over the beginning or the end of it, the rest is all that there is.
    if (from < CGRectGetMinX(area) + 60 && to < CGRectGetMaxX(area)) area.size.width = CGRectGetMaxX(area) - to, area.origin.x = to, tabs = CGRectNull;
    else if (to > CGRectGetMaxX(area) - 60 && from > CGRectGetMinX(area)) area.size.width = from - area.origin.x, tabs = CGRectNull;
  }
  double left = CGRectGetMinX(area) + margins.left, right = CGRectGetMaxX(area) - margins.right;
  NSArray<UIBarButtonItem *> *lefts = [item _apxLeading], *rights = [item _apxTrailing:wide];
  right = apx_place_items(self, _content, rights, look.buttonAppearance, look.doneButtonAppearance, right, YES, area);
  BOOL back = _items.count > 1 && !item.hidesBackButton && (!lefts.count || item.leftItemsSupplementBackButton);
  if (back) {
    double title_width = MIN([self _apxTitleWidth:look], area.size.width / 2);
    UIButton *button = [self _apxBackButton:look room:MAX(44, (area.size.width - title_width) / 2 - 8)];
    CGSize size = button.intrinsicContentSize;
    button.frame = CGRectMake(CGRectGetMinX(area) + 8, CGRectGetMidY(area) - 22, MAX(size.width, 44), 44);
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    button.titleEdgeInsets = rtl ? UIEdgeInsetsMake(0, -2, 0, 2) : UIEdgeInsetsMake(0, 2, 0, -2);
    if (button.superview != _content) [_content addSubview:button];
    [now addObject:button];
    left = CGRectGetMaxX(button.frame) + 8;
  }
  left = apx_place_items(self, _content, lefts, look.buttonAppearance, look.doneButtonAppearance, left, NO, area);
  for (UIBarButtonItem *i in lefts ?: @[]) if (i.view) [now addObject:i.view];
  for (UIBarButtonItem *i in rights ?: @[]) if (i.view) [now addObject:i.view];

  double beside = right;
  if (!CGRectIsNull(tabs)) right = MAX(left, MIN(right, (rtl ? b.size.width - CGRectGetMaxX(tabs) : tabs.origin.x) - 8));
  // The title is centred in the bar unless that would touch a button.
  BOOL inline_title = full <= 0 || large < 26;
  UIView *title = _renameField ?: item.titleView;
  _titleButton.hidden = YES;
  if (_renameField) {
    double w = MAX(0, MIN(right - left - 16, 420)), x = leads ? left + 8 : MAX(left + 8, MIN(CGRectGetMidX(area) - w / 2, right - 8 - w));
    title.frame = CGRectMake(apx_pixel(x), apx_pixel(CGRectGetMidY(area) - 17), w, 34);
    if (title.superview != _content) [_content addSubview:title];
    [now addObject:title];
  } else if (title) {
    CGSize size = title.bounds.size;
    if ([title isKindOfClass:[UISearchBar class]]) {  // fills what the buttons leave
      size = CGSizeMake(right - left, title.intrinsicContentSize.height);
    } else if (!title.translatesAutoresizingMaskIntoConstraints || size.width <= 0) {
      CGSize fit = [title systemLayoutSizeFittingSize:UILayoutFittingCompressedSize], own = title.intrinsicContentSize;
      size = CGSizeMake(MAX(fit.width, own.width), MAX(fit.height, own.height));
    }
    size.width = MIN(size.width, MAX(0, right - left - 16)), size.height = row > 0 ? MIN(size.height, row) : size.height;
    double x = CGRectIsNull(tabs) ? MAX(left + 8, MIN(CGRectGetMidX(area) - size.width / 2, right - 8 - size.width)) : left + 8;
    title.bounds = CGRectMake(0, 0, size.width, size.height);
    title.center = CGPointMake(apx_pixel(x + size.width / 2), apx_pixel(CGRectGetMidY(area)));
    if (title.superview != _content) [_content addSubview:title];
    [now addObject:title];
    title.alpha = inline_title ? 1 : 0;
  } else {
    [self _apxStyle:_titleLabel
               text:item.attributedTitle ?: item.title
               font:apx_title_font()
         attributes:@[ _titleTextAttributes ?: @{}, look.titleTextAttributes ?: @{} ]];
    double w = MIN(_titleLabel.intrinsicContentSize.width, MAX(0, right - left - 12));
    double x = leads ? left + 6 : MAX(left + 6, MIN(CGRectGetMidX(area) - w / 2, right - 6 - w)),
           h = _titleLabel.intrinsicContentSize.height;
    double middle = CGRectGetMidY(area) + _titleShift;
    // The subtitle is right under it, and the two together are in the middle.
    UIView *sub = inline_title ? item.subtitleView : nil;
    if (!sub && inline_title && item.subtitle.length) {
      if (!_subtitleLabel) {
        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _subtitleLabel.textAlignment = NSTextAlignmentCenter;
      }
      [self _apxStyleSubtitle:_subtitleLabel text:item.attributedSubtitle ?: item.subtitle size:12];
      sub = _subtitleLabel;
    }
    if (sub) {
      CGSize s = [self _apxSizeOf:sub];
      s = CGSizeMake(MIN(s.width, MAX(0, right - left - 12)), MIN(s.height, row / 2));
      if (!item.title.length && !item.attributedTitle.length) h = 0;
      middle -= s.height / 2;
      double sx = leads ? left + 6 : MAX(left + 6, MIN(CGRectGetMidX(area) - s.width / 2, right - 6 - s.width));
      sub.bounds = CGRectMake(0, 0, s.width, s.height);
      sub.center = CGPointMake(apx_pixel(sx + s.width / 2), apx_pixel(middle + h / 2 + s.height / 2));
      if (sub.superview != _content) [_content addSubview:sub];
      [now addObject:sub];
    }
    _titleLabel.frame = CGRectMake(apx_pixel(x), apx_pixel(middle - h / 2), w, h);
    _titleLabel.alpha = inline_title ? 1 : 0;
    // UNDOCUMENTED: a large title opens no menu; it is there when the title is in the row.
    if ([item _apxHasTitleMenu] && inline_title && !_searching && h > 0) {
      if (!_titleButton) {
        _titleButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_titleButton addTarget:self action:@selector(_apxTitleTapped) forControlEvents:UIControlEventTouchUpInside];
        [_content addSubview:_titleButton];
      }
      NSMutableAttributedString *s = [_titleLabel.attributedText mutableCopy];
      UIImage *mark = [[UIImage systemImageNamed:@"chevron.down.circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13]]
          imageWithTintColor:UIColor.secondaryLabelColor];
      NSTextAttachment *a = [NSTextAttachment textAttachmentWithImage:mark];
      a.bounds = CGRectMake(0, -2, mark.size.width, mark.size.height);
      double tail = mark.size.width + 6;
      _titleButton.titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
      [s appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
      [s appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
      if (![[_titleButton attributedTitleForState:UIControlStateNormal] isEqual:s]) [_titleButton setAttributedTitle:s forState:UIControlStateNormal];
      _titleButton.accessibilityLabel = _titleLabel.text;
      double bw = MIN(w + tail, MAX(0, right - left - 12)), bx = leads ? left + 6 : MAX(left + 6, MIN(CGRectGetMidX(area) - bw / 2, right - 6 - bw));
      _titleButton.frame = CGRectMake(apx_pixel(bx), apx_pixel(middle - h / 2), bw, h);
      _titleButton.hidden = NO;
      if (rtl) _titleButton.center = CGPointMake(b.size.width - _titleButton.center.x, _titleButton.center.y);
      w = bw, x = bx;
    }
    if (leads) left = x + w + 6;
  }
  if (!CGRectIsNull(tabs)) left = MIN(beside, (rtl ? b.size.width - tabs.origin.x : CGRectGetMaxX(tabs)) + 8), right = beside;  // what is in the center is behind them
  NSArray<UIBarButtonItem *> *center = wide ? [item _apxCenter] : nil;
  if (center.count) {
    double w = apx_place_items(self, _content, center, look.buttonAppearance, look.doneButtonAppearance, 0, NO, area);
    double x = leads || title == nil ? MAX(left + 8, MIN(CGRectGetMidX(area) - w / 2, right - 8 - w)) : left + 8;
    apx_place_items(self, _content, center, look.buttonAppearance, look.doneButtonAppearance, x, NO, area);
    for (UIBarButtonItem *i in center) if (i.view) [now addObject:i.view];
  }
  _titleLabel.hidden = title != nil || (_titleButton && !_titleButton.hidden) || (!item.title.length && !item.attributedTitle.length) || !inline_title;

  if (full > 0 && !_largeLabel) {
    _largeClip = [[_UINavigationBarLargeTitleView alloc] initWithFrame:CGRectZero];
    _largeClip.clipsToBounds = YES;
    _largeClip.userInteractionEnabled = NO;
    _largeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _largeLabel.accessibilityTraits = UIAccessibilityTraitHeader;
    [_largeClip addSubview:_largeLabel];
    [self insertSubview:_largeClip belowSubview:_content];
  }
  if (_largeLabel) {
    [self _apxStyle:_largeLabel text:item.largeTitle ?: item.attributedTitle ?: item.title font:[UIFont systemFontOfSize:34 weight:UIFontWeightBold]
         attributes:@[ _largeTitleTextAttributes ?: @{}, look.largeTitleTextAttributes ?: @{} ]];
    double top = CGRectGetMaxY(area);
    // A navigation controller's bar is taller than row and title where a search field stands under them.
    _largeClip.frame = CGRectMake(0, top, b.size.width, _large >= 0 ? _large : MAX(0, b.size.height - top));
    double more = full > 52 ? full - 52 : 0;
    UIView *sub = more ? [item _apxLargeSubtitle] : nil;
    if (more && !sub) {
      if (!_largeSubtitleLabel) _largeSubtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
      [self _apxStyleSubtitle:_largeSubtitleLabel text:[item _apxLargeSubtitleText] size:15];
      sub = _largeSubtitleLabel;
    }
    for (UIView *v in [_largeClip.subviews copy]) if (v != _largeLabel && v != sub) [v removeFromSuperview];
    if (sub && !(sub == item.subtitleView && inline_title)) {
      if (sub.superview != _largeClip) [_largeClip addSubview:sub];
      CGSize s = [self _apxSizeOf:sub];
      s.width = MIN(s.width, b.size.width - safe.left - safe.right - 2 * side);
      sub.frame = CGRectMake(rtl ? b.size.width - safe.left - side - s.width : safe.left + side, _largeClip.bounds.size.height - 8 - more + 2, s.width, more);
    }
    _largeLabel.frame =
        CGRectMake(safe.left + side, _largeClip.bounds.size.height - 49 - more, b.size.width - safe.left - safe.right - 2 * side, 41);
    _largeClip.hidden = full <= 0 || large < 26 || !(item.title.length || item.largeTitle.length);
  }
  if (rtl) {
    for (UIView *view in now) view.center = CGPointMake(b.size.width - view.center.x, view.center.y);
    _titleLabel.center = CGPointMake(b.size.width - _titleLabel.center.x, _titleLabel.center.y);
    _largeLabel.center = CGPointMake(b.size.width - _largeLabel.center.x, _largeLabel.center.y);
  }
  for (UIView *view in _placed)
    if (![now containsObject:view] && view.superview == _content) [view removeFromSuperview];
  _placed = now;
  for (UIView *view in now)
    if (view != title) view.alpha = _searching ? 0 : 1;
  if (_searching) title.alpha = _titleLabel.alpha = 0;
}
- (double)_apxTitleWidth:(UINavigationBarAppearance *)look {
  if (self.topItem.titleView) return self.topItem.titleView.bounds.size.width;
  NSString *title = self.topItem.title;
  return title.length ? [title sizeWithAttributes:@{NSFontAttributeName : apx_title_font()}].width : 0;
}
- (CGSize)_apxSizeOf:(UIView *)view {
  if (view.translatesAutoresizingMaskIntoConstraints) {
    CGSize s = [view sizeThatFits:CGSizeMake(self.bounds.size.width, CGFLOAT_MAX)];
    if (s.width > 0) return s;
  }
  CGSize fit = [view systemLayoutSizeFittingSize:UILayoutFittingCompressedSize], own = view.intrinsicContentSize;
  return CGSizeMake(MAX(fit.width, own.width), MAX(fit.height, own.height));
}
// UNDOCUMENTED: the sizes and the colour of a subtitle.
- (void)_apxStyleSubtitle:(UILabel *)label text:(id)text size:(double)size {
  [self _apxStyle:label text:text font:[UIFont systemFontOfSize:size] attributes:@[ @{NSForegroundColorAttributeName : _barStyle == UIBarStyleDefault ? UIColor.secondaryLabelColor : UIColor.lightTextColor} ]];
}
- (void)_apxStyle:(UILabel *)label
             text:(id)text
             font:(UIFont *)font
       attributes:(NSArray<NSDictionary *> *)more {
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSFontAttributeName] = font;
  a[NSForegroundColorAttributeName] = _barStyle == UIBarStyleDefault ? UIColor.labelColor : UIColor.whiteColor;
  for (NSDictionary *d in more) [a addEntriesFromDictionary:d];
  NSAttributedString *s;
  if ([text isKindOfClass:[NSAttributedString class]]) {  // its own attributes over the bar's
    NSMutableAttributedString *m = [[NSMutableAttributedString alloc] initWithString:[text string] attributes:a];
    [text enumerateAttributesInRange:NSMakeRange(0, [text length]) options:0 usingBlock:^(NSDictionary *own, NSRange r, BOOL *stop) { [m addAttributes:own range:r]; }];
    s = m;
  } else s = [[NSAttributedString alloc] initWithString:text ?: @"" attributes:a];
  if (![label.attributedText isEqual:s]) label.attributedText = s;
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:point withEvent:event];
  return hit == _backdrop || hit == _content ? self : hit;
}
@end
