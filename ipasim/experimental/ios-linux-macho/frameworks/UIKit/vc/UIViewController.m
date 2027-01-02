#import "UITraits_Private.h"
#import "UIKitCore_Private.h"
#import "VC_Private.h"

NSNotificationName const UIViewControllerShowDetailTargetDidChangeNotification =
    @"UIViewControllerShowDetailTargetDidChangeNotification";
NSExceptionName const UIViewControllerHierarchyInconsistencyException =
    @"UIViewControllerHierarchyInconsistencyException";

// ---- Appearance ----

void apx_vc_begin(UIViewController *vc, BOOL appearing, BOOL animated) {
  ApxAppearance s = vc->_appearance;
  if (appearing ? s == ApxAppearing || s == ApxAppeared : s == ApxDisappearing || s == ApxDisappeared) return;
  vc->_appearance = appearing ? ApxAppearing : ApxDisappearing;
  vc->_appearAnimated = animated;
  vc->_saidAppearing = NO;
  if (appearing) {
    [vc loadViewIfNeeded];
    [vc viewWillAppear:animated];
    [vc _apxPrepareToAppear];
  } else {
    [vc viewWillDisappear:animated];
  }
  if (vc->_appearance == (appearing ? ApxDisappearing : ApxAppearing)) return;  // it has turned round there
  if (!vc.shouldAutomaticallyForwardAppearanceMethods) return;
  for (UIViewController *child in [vc _apxVisibleChildren])
    if (!child->_managed) apx_vc_begin(child, appearing, animated);
}

static void say_appearing(UIViewController *vc) {
  if (vc->_saidAppearing || vc->_appearance != ApxAppearing) return;
  vc->_saidAppearing = YES;
  [vc viewIsAppearing:vc->_appearAnimated];
}

void apx_vc_end(UIViewController *vc) {
  ApxAppearance s = vc->_appearance;
  if (s != ApxAppearing && s != ApxDisappearing) return;
  say_appearing(vc);
  if (vc.shouldAutomaticallyForwardAppearanceMethods)
    for (UIViewController *child in [vc->_children copy])
      if (!child->_managed && child->_appearance == s) apx_vc_end(child);
  if (vc->_appearance != s) return;
  if (s == ApxAppearing) {
    vc->_appearance = ApxAppeared;
    [vc viewDidAppear:vc->_appearAnimated];
    [vc _apxDidAppear];
  } else {
    vc->_appearance = ApxDisappeared;
    [vc viewDidDisappear:vc->_appearAnimated];
  }
  ApxAccessibilityScreenIsAnother();
}

void apx_vc_arrive(UIViewController *vc) {
  UIWindow *window = vc->_view.window;
  if (!window || window.hidden) apx_vc_begin(vc, NO, NO);
  apx_vc_end(vc);
}

UIViewController *apx_vc_root(UIViewController *vc) {
  while (vc->_parent) vc = vc->_parent;
  return vc;
}

static BOOL left_to_app(UIViewController *vc) {
  return vc->_parent && !vc->_parent.shouldAutomaticallyForwardAppearanceMethods;
}

// On iOS a controller has appeared after the layout pass of the turn in which its view came to the window: constraints
// and frames that are set right after addSubview: are in effect by then.
static void end_after_layout(UIViewController *vc) {
  [vc->_view.window setNeedsLayout];
  BOOL (^waits)(void) = ^BOOL {
    return vc->_appearance == ApxAppearing && !vc->_managed && vc->_view.window;
  };
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!waits()) return;
    [vc->_view.window layoutIfNeeded];
    if (waits()) apx_vc_end(vc);
  });
}

void apx_view_will_move_to_window(UIView *view, UIWindow *window) {
  if (window) apx_apply_appearance(view);
  UIViewController *vc = view._apxViewController;
  if (!vc || vc->_managed || left_to_app(vc) || (window != nil) == (view.window != nil)) return;
  UIViewController *parent = vc->_parent;
  // In the view of a controller that has not appeared yet, it appears when that one does: the presenter of a dismissal
  // whose view is back already, the root of a window that is hidden.
  if (window && parent && parent->_appearance == ApxDisappeared &&
      (window.hidden || [view isDescendantOfView:parent->_view]))
    return;
  apx_vc_begin(vc, window != nil, parent && parent->_appearance == ApxAppearing && parent->_appearAnimated);
}

void apx_view_did_move_in_window(UIView *view) {
  UIViewController *vc = view._apxViewController;
  if (vc && vc->_presented) apx_vc_view_moved(vc);
}
void apx_view_did_move_to_window(UIView *view) {
  UIViewController *vc = view._apxViewController;
  if (!vc) return;
  if (vc->_presented) apx_vc_view_moved(vc);
  if (view.window) say_appearing(vc);
  if (vc->_managed || left_to_app(vc)) return;
  ApxAppearance want = view.window ? ApxAppearing : ApxDisappearing;
  if (vc->_appearance != want) return;
  // It ends with its parent, unless it is taken out of one that is still there and may let go of it before its own end.
  UIViewController *parent = vc->_parent;
  if (parent && parent->_appearance == want && (want == ApxAppearing || !parent->_view.window)) return;
  if (want == ApxDisappearing) apx_vc_end(vc);
  else end_after_layout(vc);
}

// Those that no parent tells: the root controller and what is presented, also in the context of a child. A controller
// whose view a presentation has taken away is not among them.
static void add_shown(UIViewController *vc, UIWindow *window, NSMutableArray<UIViewController *> *all) {
  if (!vc->_parent && vc->_view.window == window) [all addObject:vc];
  for (UIViewController *child in vc->_children) add_shown(child, window, all);
  if (vc->_presented) add_shown(vc->_presented, window, all);
}
void apx_vc_window_hides(UIWindow *window, void (^hide)(void)) {
  NSMutableArray<UIViewController *> *all = [NSMutableArray array];
  if (window.rootViewController) add_shown(window.rootViewController, window, all);
  for (UIViewController *vc in all) apx_vc_begin(vc, NO, NO);
  hide();
  for (UIViewController *vc in all) apx_vc_end(vc);
}
void apx_vc_window_shown(UIWindow *window) {
  NSMutableArray<UIViewController *> *all = [NSMutableArray array];
  if (window.rootViewController) add_shown(window.rootViewController, window, all);
  for (UIViewController *vc in all) {
    if (vc->_appearance == ApxAppearing || vc->_appearance == ApxAppeared) continue;  // its view has just come
    apx_vc_begin(vc, YES, NO);
    end_after_layout(vc);
  }
}

UIEdgeInsets apx_vc_safe_area(UIViewController *vc, UIEdgeInsets inherited) {
  UIEdgeInsets i = vc->_parent ? [vc->_parent _apxInsetsForChild:vc inherited:inherited] : inherited;
  UIEdgeInsets more = vc.additionalSafeAreaInsets;
  return UIEdgeInsetsMake(i.top + more.top, i.left + more.left, i.bottom + more.bottom, i.right + more.right);
}

void apx_vc_find_content(UIViewController *vc) {
  if (![vc->_parent isKindOfClass:[UINavigationController class]]) return;
  UIView *v = vc->_view;
  while (v && ![v isKindOfClass:[UIScrollView class]]) v = v.subviews.firstObject;
  [(UIScrollView *)v _apxBecomePageContent];
}

UIViewController *apx_vc_top(UIWindow *window) {
  UIViewController *vc = window.rootViewController;
  while (vc) {
    UIViewController *next = vc->_presented && !vc->_presented->_beingDismissed ? vc->_presented : [vc _apxTopChild];
    if (!next) break;
    vc = next;
  }
  return vc;
}

UIViewController *apx_vc_that_turns(UIWindow *window) {
  UIViewController *found = window.rootViewController;
  for (UIViewController *vc = found; vc; vc = [vc _apxTopChild])
    for (; vc->_presented && !vc->_presented->_beingDismissed; ) {
      vc = vc->_presented;
      UIModalPresentationStyle style = vc.presentationController->_style;
      if (style == UIModalPresentationFullScreen || style == UIModalPresentationOverFullScreen) found = vc;
    }
  return found;
}

int apx_vc_back(UIWindow *window) {
  for (UIViewController *vc = apx_vc_top(window); vc; vc = vc->_parent ?: vc->_presenting)
    if ([vc _apxBack]) return 1;
  return 0;
}

// ---- Scroll views that bars follow ----

static char kWatcher;
static BOOL watching;
@interface ApxWeakVC : NSObject {
 @public
  __weak UIViewController *vc;
}
@end
@implementation ApxWeakVC
@end
void apx_vc_watch_scroll(UIScrollView *scroll, UIViewController *watcher) {
  if (!scroll) return;
  ApxWeakVC *box = nil;
  if (watcher) {
    watching = YES;
    box = [[ApxWeakVC alloc] init];
    box->vc = watcher;
  }
  objc_setAssociatedObject(scroll, &kWatcher, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
void apx_vc_scrolled(UIView *view) {
  if (!watching) return;
  ApxWeakVC *box = objc_getAssociatedObject(view, &kWatcher);
  if (box) [box->vc _apxScrolled:(UIScrollView *)view];
}

double apx_vc_visible_top(UIScrollView *scroll) {
  double top = scroll.adjustedContentInset.top;
  ApxWeakVC *box = watching ? objc_getAssociatedObject(scroll, &kWatcher) : nil;
  UIViewController *vc = box ? box->vc : nil;
  return top - vc._apxCollapsed;
}
static UIScrollView *first_scroll(UIView *view, int depth) {
  if ([view isKindOfClass:[UIScrollView class]]) return (UIScrollView *)view;
  if (depth <= 0) return nil;
  for (UIView *sub in view.subviews) {
    if (sub.hidden) continue;
    UIScrollView *found = first_scroll(sub, depth - 1);
    if (found && [found convertRect:found.bounds toView:view].origin.y <= view.safeAreaInsets.top + 1) return found;
  }
  return nil;
}
UIScrollView *apx_vc_content_scroll(UIViewController *vc) {
  if (!vc) return nil;
  UIScrollView *own = [vc contentScrollViewForEdge:NSDirectionalRectEdgeTop];
  return own ?: vc->_view ? first_scroll(vc->_view, 2) : nil;
}
BOOL apx_vc_in_sheet(UIViewController *vc) {
  vc = apx_vc_root(vc);
  return vc->_presenting && [vc->_presentationController isKindOfClass:[UISheetPresentationController class]] &&
         vc->_view.window && vc->_view.safeAreaInsets.top == 0;
}

// ---- UIViewController ----

void apx_vc_status_bar_changed(void) {}

@implementation UIViewController {
  NSString *_title;
  UIBarButtonItem *_editButton;
  BOOL _editing;
  UIEdgeInsets _extraInsets;
  __weak UIScrollView *_contentScroll;
  UITraitCollection *_traitsForParent, *_toldTraits;
  __weak UIViewController *_traitsParent;  // who set them; they count while it is the parent
  BOOL _viewRespectsSystemMinimumLayoutMargins, _hidesBottomBarWhenPushed;
  NSArray<UIBarButtonItem *> *_toolbarItems;
  NSExtensionContext *_extensionContext;
  __weak id<UIViewControllerTransitioningDelegate> _transitioningDelegate;
}
@synthesize preferredContentSize = _preferredContentSize;

- (void)_apxSetUp {
  _modalPresentationStyle = UIModalPresentationAutomatic;
  _edgesForExtendedLayout = UIRectEdgeAll;
  _automaticallyAdjustsScrollViewInsets = YES;
  _viewRespectsSystemMinimumLayoutMargins = YES;
  _restoresFocusAfterTransition = YES;
  _children = [NSMutableArray array];
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super init])) {
    [self _apxSetUp];
    _nib = [nib copy];
    _bundle = bundle;
  }
  return self;
}
- (instancetype)init { return [self initWithNibName:nil bundle:nil]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    [self _apxSetUp];
    apx_nib_decode_controller(self, c);
    _nib = [[c decodeObjectForKey:@"UINibName"] copy];
    _title = [[c decodeObjectForKey:@"UITitle"] copy];
    _navigationItem = [c decodeObjectForKey:@"UINavigationItem"];
    _tabBarItem = [c decodeObjectForKey:@"UITabBarItem"];
    if ([c containsValueForKey:@"UIModalPresentationStyle"])
      _modalPresentationStyle = [c decodeIntegerForKey:@"UIModalPresentationStyle"];
    _modalTransitionStyle = [c decodeIntegerForKey:@"UIModalTransitionStyle"];
    _hidesBottomBarWhenPushed = [c decodeBoolForKey:@"UIHidesBottomBarWhenPushed"];
    UIView *view = [c decodeObjectForKey:@"UIView"];
    if (view) self.view = view;
    for (UIViewController *child in [c decodeObjectForKey:@"apx.children"])
      if ([child isKindOfClass:[UIViewController class]] && child != self && !child->_parent) [self addChildViewController:child];
  }
  return self;
}
// UNDOCUMENTED: a view that is loaded is in the archive with what it shows, and is not loaded again after reading; that of a container of the
// kit is not, as the container makes it.
- (void)encodeWithCoder:(NSCoder *)c {
  if (_nib) [c encodeObject:_nib forKey:@"UINibName"];
  if (_title) [c encodeObject:_title forKey:@"UITitle"];
  if (_navigationItem) [c encodeObject:_navigationItem forKey:@"UINavigationItem"];
  if (_tabBarItem) [c encodeObject:_tabBarItem forKey:@"UITabBarItem"];
  [c encodeInteger:_modalPresentationStyle forKey:@"UIModalPresentationStyle"];
  [c encodeInteger:_modalTransitionStyle forKey:@"UIModalTransitionStyle"];
  [c encodeBool:_hidesBottomBarWhenPushed forKey:@"UIHidesBottomBarWhenPushed"];
  [c encodeInteger:self.edgesForExtendedLayout forKey:@"UIKeyEdgesForExtendedLayout"];
  [c encodeBool:self.extendedLayoutIncludesOpaqueBars forKey:@"UIKeyExtendedLayoutIncludesOpaqueBars"];
  [c encodeBool:self.definesPresentationContext forKey:@"UIDefinesPresentationContext"];
  [c encodeBool:self.providesPresentationContextTransitionStyle forKey:@"UIProvidesPresentationContextTransitionStyle"];
  if (!CGSizeEqualToSize(_preferredContentSize, CGSizeZero)) [c encodeCGSize:_preferredContentSize forKey:@"UIPreferredContentSize"];
  if (self.restorationIdentifier) [c encodeObject:self.restorationIdentifier forKey:@"UIRestorationIdentifier"];
  if ([self isKindOfClass:[UINavigationController class]] || [self isKindOfClass:[UITabBarController class]])
    return [c encodeObject:[_children copy] ?: @[] forKey:@"UIViewControllers"];
  if (_view && ![_view isKindOfClass:[ApxContainerView class]]) [c encodeObject:_view forKey:@"UIView"];
  if (_children.count) [c encodeObject:[_children copy] forKey:@"apx.children"];
}
- (void)dealloc {
  for (UIViewController *child in _children) child->_parent = nil;
  if (_presented) _presented->_presenting = nil;
  // Not asked of the view: its getter would retain and autorelease self, which is going away.
  if (_ownsView) _view._apxViewController = nil;
}

// ---- The view ----

- (UIView *)view {
  [self loadViewIfNeeded];
  return _view;
}
- (UIView *)viewIfLoaded { return _view; }
- (BOOL)isViewLoaded { return _view != nil; }
- (void)setView:(UIView *)view {
  if (view == _view) return;
  if (_ownsView) _view._apxViewController = nil;
  UIViewController *other = view._apxViewController;
  if (other) other->_ownsView = NO;
  _view = view;
  _ownsView = view != nil;
  view._apxViewController = self;
  if (view) [view setNeedsLayout];
  if (view.window && _overrideUserInterfaceStyle) [view _apxTraitsChanged:ApxMainTraits()];
}
- (void)loadViewIfNeeded {
  if (_view) return;
  _loadingView = YES;
  @try {
    [self _apxLoadView];
  } @finally {
    _loadingView = NO;
  }
}
- (void)_apxLoadView {
  [self loadView];
  if (!_view) {
    if (_nib || _storyboardSource)
      [NSException raise:NSInternalInconsistencyException
                  format:@"-[UIViewController _loadViewFromNibNamed:bundle:] loaded the \"%@\" nib but the view outlet "
                         @"was not set.",
                         _nib];
    return;
  }
  [self viewDidLoad];
}
- (void)loadView {
  if (apx_load_controller_nib(self)) return;
  UIView *v = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.view = v;
}
- (NSString *)nibName { return _nib; }
- (NSBundle *)nibBundle { return _bundle; }
- (UIStoryboard *)storyboard { return _storyboard; }
- (NSExtensionContext *)extensionContext {
  for (UIViewController *vc = self; vc; vc = vc->_parent)
    if (vc->_extensionContext) return vc->_extensionContext;
  return nil;
}
- (void)_apxSetExtensionContext:(NSExtensionContext *)context { _extensionContext = context; }
- (void)viewDidLoad {}
- (void)viewWillAppear:(BOOL)animated {}
- (void)viewIsAppearing:(BOOL)animated {}
- (void)viewDidAppear:(BOOL)animated {}
- (void)viewWillDisappear:(BOOL)animated {}
- (void)viewDidDisappear:(BOOL)animated {}
- (void)viewWillLayoutSubviews {}
- (void)viewDidLayoutSubviews {}
- (void)updateViewConstraints { [self.view updateConstraints]; }
- (void)viewWillUnload {}
- (void)viewDidUnload {}
- (UIView *)rotatingHeaderView { return self.navigationController.navigationBar; }
- (UIView *)rotatingFooterView { return self.tabBarController.tabBar; }
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)to { return to == UIInterfaceOrientationPortrait; }
- (CGSize)contentSizeForViewInPopover { return self.preferredContentSize; }
- (void)setContentSizeForViewInPopover:(CGSize)size { self.preferredContentSize = size; }
- (void)didReceiveMemoryWarning {}

// ---- Responder chain and traits ----

- (UIResponder *)nextResponder { return _view.superview; }
- (UITraitCollection *)traitCollection {
  UITraitCollection *t = [self _apxTraits];
  ApxTraitsReadCollection(t);
  return t;
}
- (UITraitCollection *)_apxTraits {
  UITraitCollection *t = _view.window ? ApxTraitsAround(_view)
                         : _parent    ? _parent.traitCollection
                                      : UIScreen.mainScreen.traitCollection;
  UITraitCollection *own = _view.window ? nil : apx_vc_override_traits(self);
  if (own) t = [UITraitCollection traitCollectionWithTraitsFromCollections:@[ t, own ]];
  if (_overrideUserInterfaceStyle && t.userInterfaceStyle != _overrideUserInterfaceStyle)
    t = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
      t, [UITraitCollection traitCollectionWithUserInterfaceStyle:_overrideUserInterfaceStyle]
    ]];
  return t;
}
BOOL apx_vc_tell_traits(UIViewController *vc, UITraitCollection *before) {
  return ApxTellOwner(vc, &vc->_toldTraits, before, [vc _apxTraits]);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {}
- (void)setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)style {
  if (style == _overrideUserInterfaceStyle) return;
  _overrideUserInterfaceStyle = style;
  ApxStylesVary = YES;
  // Views take it from their controller, so a view that is not loaded yet has it from the start.
  [_view _apxTraitsChanged:ApxMainTraits()];
}
- (UIUserInterfaceStyle)preferredUserInterfaceStyle { return UIUserInterfaceStyleUnspecified; }
- (void)setOverrideTraitCollection:(UITraitCollection *)traits forChildViewController:(UIViewController *)child {
  if (!child) return;
  if (traits) apx_vc_overrides_traits = YES;
  child->_traitsForParent = traits;
  child->_traitsParent = self;
  if (child.viewIfLoaded.window) [child->_view _apxTraitsChanged:child->_view.traitCollection];
}
- (void)_apxSetOwnTraits:(UITraitCollection *)traits forChild:(UIViewController *)child {
  if (!child) return;
  if (traits) apx_vc_overrides_traits = YES;
  child->_containerTraits = traits;
  child->_containerOfTraits = self;
  if (child.viewIfLoaded.window) [child->_view _apxTraitsChanged:child->_view.traitCollection];
}
- (UITraitCollection *)overrideTraitCollectionForChildViewController:(UIViewController *)child {
  return child && child->_traitsParent == self ? child->_traitsForParent : nil;
}

// ---- Layout ----

- (void)setPreferredContentSize:(CGSize)size {
  if (CGSizeEqualToSize(size, _preferredContentSize)) return;
  _preferredContentSize = size;
  if (_parent) [_parent preferredContentSizeDidChangeForChildContentContainer:self];
  if (_presentationController && _presenting)
    [_presentationController preferredContentSizeDidChangeForChildContentContainer:self];
}
- (void)preferredContentSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container {}
- (CGSize)sizeForChildContentContainer:(id<UIContentContainer>)container withParentContainerSize:(CGSize)size {
  return size;
}
- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)to duration:(NSTimeInterval)duration {}
- (void)willAnimateRotationToInterfaceOrientation:(UIInterfaceOrientation)to duration:(NSTimeInterval)duration {}
- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)from {}
- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  ApxTransition *turn = [(id)coordinator isKindOfClass:[ApxTransition class]] ? (ApxTransition *)coordinator : nil;
  if (turn.turnsTo) {
    UIInterfaceOrientation to = turn.turnsTo, from = turn.turnsFrom;
    [self willRotateToInterfaceOrientation:to duration:turn.duration];
    [turn animateAlongsideTransition:^(id context) {
      [self willAnimateRotationToInterfaceOrientation:to duration:turn.duration];
    } completion:^(id context) { [self didRotateFromInterfaceOrientation:from]; }];
  }
  for (UIViewController *child in [_children copy]) {  // one may leave when it hears of it
    CGSize old = child->_view ? child->_view.bounds.size : CGSizeZero, now = [self sizeForChildContentContainer:child
                                                                                        withParentContainerSize:size];
    if (CGSizeEqualToSize(old, now)) continue;
    UIPresentationController *pc = apx_vc_in_context(child);
    [child viewWillTransitionToSize:now withTransitionCoordinator:coordinator];
    [pc viewWillTransitionToSize:now withTransitionCoordinator:coordinator];
  }
}
- (void)willTransitionToTraitCollection:(UITraitCollection *)traits
              withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  for (UIViewController *child in [_children copy]) {
    UIPresentationController *pc = apx_vc_in_context(child);
    [child willTransitionToTraitCollection:traits withTransitionCoordinator:coordinator];
    [pc willTransitionToTraitCollection:traits withTransitionCoordinator:coordinator];
  }
}
- (UIEdgeInsets)additionalSafeAreaInsets { return _extraInsets; }
- (void)setAdditionalSafeAreaInsets:(UIEdgeInsets)insets {
  if (UIEdgeInsetsEqualToEdgeInsets(insets, _extraInsets)) return;
  _extraInsets = insets;
  [_view _apxInvalidateSafeArea];
}
- (UIEdgeInsets)_apxInsetsForChild:(UIViewController *)child inherited:(UIEdgeInsets)inherited { return inherited; }
- (NSDirectionalEdgeInsets)systemMinimumLayoutMargins {
  double side = apx_side_margin(_view.bounds.size.width);
  return NSDirectionalEdgeInsetsMake(0, side, 0, side);
}
- (void)viewLayoutMarginsDidChange {}
- (void)viewSafeAreaInsetsDidChange {}
- (id<UILayoutSupport>)topLayoutGuide { return apx_layout_support(self, NO); }
- (id<UILayoutSupport>)bottomLayoutGuide { return apx_layout_support(self, YES); }
- (void)setContentScrollView:(UIScrollView *)scroll forEdge:(NSDirectionalRectEdge)edge {
  if (edge & NSDirectionalRectEdgeTop) _contentScroll = scroll;
  [_parent _apxItemChanged];
}
- (UIScrollView *)contentScrollViewForEdge:(NSDirectionalRectEdge)edge { return _contentScroll; }
- (void)_apxLayoutContainer {}
- (void)_apxScrolled:(UIScrollView *)scroll {}

- (BOOL)viewRespectsSystemMinimumLayoutMargins { return _viewRespectsSystemMinimumLayoutMargins; }
- (void)setViewRespectsSystemMinimumLayoutMargins:(BOOL)value { _viewRespectsSystemMinimumLayoutMargins = value; }

// ---- Items, title, editing ----

- (BOOL)hidesBottomBarWhenPushed { return _hidesBottomBarWhenPushed; }
- (void)setHidesBottomBarWhenPushed:(BOOL)hides { _hidesBottomBarWhenPushed = hides; }
- (NSArray<UIBarButtonItem *> *)toolbarItems { return _toolbarItems; }

- (NSString *)title { return _title; }
- (void)setTitle:(NSString *)title {
  _title = [title copy];
  self.navigationItem.title = _title;
  if (_tabBarItem || [_parent isKindOfClass:[UITabBarController class]]) self.tabBarItem.title = _title;
}
- (UINavigationItem *)navigationItem {
  if (!_navigationItem) _navigationItem = [[UINavigationItem alloc] initWithTitle:_title];
  return _navigationItem;
}
- (UITabBarItem *)tabBarItem {
  if (!_tabBarItem) {
    // A navigation controller without an item of its own shows its first controller's.
    if ([self isKindOfClass:[UINavigationController class]] && _children.count) {
      UIViewController *first = _children[0];
      if (first->_tabBarItem) return first->_tabBarItem;
    }
    NSString *title = _title;
    if (!title && [self isKindOfClass:[UINavigationController class]] && _children.count) title = _children[0].title;
    _tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:nil tag:0];
  }
  return _tabBarItem;
}
- (void)setTabBarItem:(UITabBarItem *)item {
  _tabBarItem = item;
  [self.tabBarController _apxItemChanged];
}
- (void)_apxItemChanged {}
- (void)_apxDidAppear {}
- (double)_apxCollapsed { return 0; }
- (void)_apxAnimateIn:(ApxTransition *)transition {}
- (void)_apxAnimateOut:(ApxTransition *)transition {}
- (BOOL)_apxHasOwnAnimation { return NO; }
- (BOOL)_apxHidesBottomBar { return self.hidesBottomBarWhenPushed; }
- (void)setToolbarItems:(NSArray<UIBarButtonItem *> *)items { [self setToolbarItems:items animated:NO]; }
- (void)setToolbarItems:(NSArray<UIBarButtonItem *> *)items animated:(BOOL)animated {
  _toolbarItems = [items copy];
  [_parent _apxItemChanged];
}
- (BOOL)isEditing { return _editing; }
- (void)setEditing:(BOOL)editing { [self setEditing:editing animated:NO]; }
- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
  _editing = editing;
  [self _apxUpdateEditButton];
}
- (void)_apxUpdateEditButton {
  _editButton.title = apx_kit_string(_editing ? @"Done" : @"Edit");
  _editButton.style = _editing ? UIBarButtonItemStyleDone : UIBarButtonItemStylePlain;
}
- (UIBarButtonItem *)editButtonItem {
  if (!_editButton) {
    _editButton = [[UIBarButtonItem alloc] initWithTitle:@"Edit"
                                                   style:UIBarButtonItemStylePlain
                                                  target:self
                                                  action:@selector(_apxToggleEditing)];
    [self _apxUpdateEditButton];
  }
  return _editButton;
}
- (void)_apxToggleEditing { [self setEditing:!self.editing animated:YES]; }

// ---- Containment ----

- (UIViewController *)parentViewController { return _parent; }
- (NSArray<UIViewController *> *)childViewControllers { return [_children copy]; }
- (BOOL)shouldAutomaticallyForwardAppearanceMethods { return YES; }
- (void)willMoveToParentViewController:(UIViewController *)parent {}
- (void)didMoveToParentViewController:(UIViewController *)parent {}
- (void)addChildViewController:(UIViewController *)child { [self _apxAddChild:child]; }
- (void)_apxAddChild:(UIViewController *)child {
  if (!child) return;
  if (child == self || [self _apxHasAncestor:child])
    [NSException raise:NSInvalidArgumentException
                format:@"A view controller cannot be added as a child of itself or its descendant: %@", child];
  child->_removed = NO;
  if (child->_parent == self) {
    [_children removeObjectIdenticalTo:child];
    [_children addObject:child];
    return;
  }
  apx_vc_gone_first(child);  // the end of its dismissal would take its view away again
  [child willMoveToParentViewController:self];
  if (child->_parent) {
    UIViewController *old = child->_parent;
    child->_parent = nil;
    [old->_children removeObjectIdenticalTo:child];
  }
  [_children addObject:child];
  child->_parent = self;
  // Now its parent holds it. A presentation that began when it had none does so too, but would not let go of it.
  UIPresentationController *pc = apx_vc_in_context(child);
  if (pc) pc->_presentingVC = nil;
  apx_vc_view_moved(child);  // the app may have moved it while its old container still had it
}
- (BOOL)_apxHasAncestor:(UIViewController *)vc {
  for (UIViewController *p = _parent; p; p = p->_parent)
    if (p == vc) return YES;
  return NO;
}
- (void)removeFromParentViewController {
  _removed = _parent != nil;
  if (![_parent _apxLetGoOf:self]) [self _apxLeaveParent];
}
- (BOOL)_apxPlacesChildren { return NO; }
- (BOOL)_apxLetGoOf:(UIViewController *)child { return NO; }
- (void)_apxLeaveParent {
  UIViewController *old = _parent;
  if (!old) return;
  UIViewController *keep = self;
  if (_removed) apx_vc_context_leaves(self);
  else apx_vc_context_ends(self);
  _removed = NO;
  _parent = nil;
  [old->_children removeObjectIdenticalTo:self];
  apx_vc_view_moved(keep);
  [keep didMoveToParentViewController:nil];
}
// By their views, also in the containers of UIKit: an app may give those a child of its own beside the one they show.
- (NSArray<UIViewController *> *)_apxVisibleChildren {
  NSMutableArray *found = [NSMutableArray array];
  for (UIViewController *child in _children)
    if (child->_view && [child->_view isDescendantOfView:_view]) [found addObject:child];
  return found;
}
- (void)_apxPrepareToAppear {}
- (UIViewController *)_apxTopChild { return nil; }
- (void)beginAppearanceTransition:(BOOL)appearing animated:(BOOL)animated {
  _managed = YES;
  apx_vc_begin(self, appearing, animated);
}
- (void)endAppearanceTransition {
  apx_vc_end(self);
  _managed = NO;
}
- (void)transitionFromViewController:(UIViewController *)from toViewController:(UIViewController *)to
                            duration:(NSTimeInterval)duration options:(UIViewAnimationOptions)options
                          animations:(void (^)(void))animations completion:(void (^)(BOOL))completion {
  if (from->_parent != self || to->_parent != self)
    [NSException raise:NSInvalidArgumentException
                format:@"Children view controllers %@ and %@ must have a common parent view controller when calling "
                       @"-[UIViewController "
                       @"transitionFromViewController:toViewController:duration:options:animations:completion:]",
                       from, to];
  BOOL animated = duration > 0, forward = self.shouldAutomaticallyForwardAppearanceMethods;
  from->_managed = to->_managed = YES;
  if (forward) {
    apx_vc_begin(from, NO, animated);
    if (!apx_vc_is_covered(to)) apx_vc_begin(to, YES, animated);
  }
  UIView *container = apx_vc_is_covered(from) ? apx_vc_in_context(from)->_container.superview : from.view.superview;
  void (^add)(void) = ^{
    CGRect frame = to.view.frame;
    [container addSubview:apx_vc_gather(to)];
    apx_vc_show(to, self, container, frame);
  };
  void (^done)(BOOL) = ^(BOOL finished) {
    apx_vc_take_out(from, self, NO, YES);
    apx_vc_place(to, to.view.frame);  // the app may have moved it
    if (forward) apx_vc_end(from), apx_vc_arrive(to);
    apx_vc_release(from), apx_vc_release(to);
    if (completion) completion(finished);
  };
  if (options & (7 << 20) && animated) {
    [UIView transitionWithView:container duration:duration options:options animations:^{
      add();
      if (animations) animations();
    } completion:done];
    return;
  }
  add();
  [UIView animateWithDuration:duration delay:0 options:options animations:animations ?: ^{} completion:done];
}

// ---- Relations ----

- (UIViewController *)_apxNearest:(Class)kind {
  for (UIViewController *p = _parent; p; p = p->_parent)
    if ([p isKindOfClass:kind]) return p;
  return nil;
}
- (UINavigationController *)navigationController {
  return (UINavigationController *)[self _apxNearest:[UINavigationController class]];
}
- (UITabBarController *)tabBarController { return (UITabBarController *)[self _apxNearest:[UITabBarController class]]; }
- (UISplitViewController *)splitViewController {
  return (UISplitViewController *)[self _apxNearest:[UISplitViewController class]];
}
- (UISearchDisplayController *)searchDisplayController { return nil; }
- (UIViewController *)presentedViewController {
  for (UIViewController *p = self; p; p = p->_parent)
    if (p->_presented) return p->_presented;
  return nil;
}
- (UIViewController *)presentingViewController {
  for (UIViewController *p = self; p; p = p->_parent)
    if (p->_presenting) return p->_presenting;
  return nil;
}
- (BOOL)isBeingPresented { return _beingPresented; }
- (BOOL)isBeingDismissed { return _beingDismissed; }
- (BOOL)isMovingToParentViewController { return _movingToParent; }
- (BOOL)isMovingFromParentViewController { return _movingFromParent; }

// ---- Presenting ----

- (id<UIViewControllerTransitioningDelegate>)transitioningDelegate { return _transitioningDelegate; }
// Also while it is being told that it no longer is: the presentation controller is needed until then.
- (BOOL)_apxIsPresented { return _presenting || (_presentationController && _presentationController->_container); }
- (void)setTransitioningDelegate:(id<UIViewControllerTransitioningDelegate>)delegate {
  _transitioningDelegate = delegate;
  if (![self _apxIsPresented] && _modalPresentationStyle == UIModalPresentationCustom) _presentationController = nil;
}

- (void)presentViewController:(UIViewController *)vc animated:(BOOL)animated completion:(void (^)(void))completion {
  apx_present(vc, self, animated, completion);
  dispatch_async(dispatch_get_main_queue(), ^{ ApxFollowTop(); });
}
- (void)dismissViewControllerAnimated:(BOOL)animated completion:(void (^)(void))completion {
  UIViewController *presenter = nil;
  for (UIViewController *p = self; p && !presenter; p = p->_parent)
    if (p->_presented) presenter = p;
  if (!presenter) presenter = self.presentingViewController;
  if (!presenter) {
    if (completion) dispatch_async(dispatch_get_main_queue(), completion);
    return;
  }
  // Asked of the presenter itself or of what it presents: either way what it presents goes, with all above it.
  apx_dismiss(presenter, animated, completion);
  dispatch_async(dispatch_get_main_queue(), ^{ ApxFollowTop(); });
}
- (void)setModalPresentationStyle:(UIModalPresentationStyle)style {
  if (style == _modalPresentationStyle) return;
  _modalPresentationStyle = style;
  if (![self _apxIsPresented]) _presentationController = nil;
}
- (UIPresentationController *)presentationController {
  if (!_presentationController) {
    if (!_presenting && _parent) return _parent.presentationController;
    _presentationController = apx_make_presentation(self, nil, nil);
  }
  return _presentationController;
}
- (UIPresentationController *)activePresentationController {
  for (UIViewController *p = self; p; p = p->_parent)
    if (p->_presenting) return p->_presentationController;
  return nil;
}
- (UIPopoverPresentationController *)popoverPresentationController {
  UIPresentationController *c = self.presentationController;
  if ([c isKindOfClass:[UIPopoverPresentationController class]]) return (UIPopoverPresentationController *)c;
  // Asked of an action sheet (or anything else) for an iPad's sake: an object to configure that an iPhone ignores.
  static char key;
  if (![self isKindOfClass:[UIAlertController class]] && ![self isKindOfClass:[UIActivityViewController class]])
    return nil;
  c = objc_getAssociatedObject(self, &key);
  if (!c) {
    c = [[UIPopoverPresentationController alloc] initWithPresentedViewController:self presentingViewController:nil];
    objc_setAssociatedObject(self, &key, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  return (UIPopoverPresentationController *)c;
}
- (UISheetPresentationController *)sheetPresentationController {
  UIPresentationController *c = self.presentationController;
  return [c isKindOfClass:[UISheetPresentationController class]] ? (UISheetPresentationController *)c : nil;
}
- (id<UIViewControllerTransitionCoordinator>)transitionCoordinator {
  // One that has ended is there until all have heard of it.
  if (_transition && !_transition._apxDone) return _transition;
  ApxTransition *t = _presenting ? _presenting->_transition : nil;
  if (t && !t._apxDone) return t;
  // The parent may be a stack or tabs with a move of its own, or with one to begin now: not before the view is loaded.
  return _loadingView ? nil : [_parent transitionCoordinator];
}

// "Back" dismisses what may be swiped away, as the gesture would, and goes up from there.
- (BOOL)_apxBack {
  if (!_presenting || _beingDismissed) return NO;
  UIPresentationController *pc = _presentationController;  // which is gone when the delegate dismisses it itself
  if (!pc || [pc _apxUserDismiss]) return pc != nil;
  return pc->_style != UIModalPresentationFullScreen;  // it answered no
}

// ---- Showing by context ----

- (UIViewController *)targetViewControllerForAction:(SEL)action sender:(id)sender {
  IMP base = class_getMethodImplementation([UIViewController class], action);
  for (UIViewController *p = _parent; p; p = p->_parent)
    if ([p respondsToSelector:action] && class_getMethodImplementation(object_getClass(p), action) != base) return p;
  return nil;
}
- (void)showViewController:(UIViewController *)vc sender:(id)sender {
  UIViewController *target = [self targetViewControllerForAction:_cmd sender:sender];
  if (target) [target showViewController:vc sender:sender];
  else [self presentViewController:vc animated:YES completion:nil];
}
- (void)showDetailViewController:(UIViewController *)vc sender:(id)sender {
  UIViewController *target = [self targetViewControllerForAction:_cmd sender:sender];
  if (target) [target showDetailViewController:vc sender:sender];
  else [self presentViewController:vc animated:YES completion:nil];
}

// ---- Status bar, home indicator, orientation ----

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleDefault; }
- (BOOL)prefersStatusBarHidden { return NO; }
- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation { return UIStatusBarAnimationFade; }
- (void)setNeedsStatusBarAppearanceUpdate { apx_vc_status_bar_changed(); }
- (UIViewController *)childViewControllerForStatusBarStyle { return nil; }
- (UIViewController *)childViewControllerForStatusBarHidden { return nil; }
- (UIViewController *)childViewControllerForHomeIndicatorAutoHidden { return nil; }
- (BOOL)prefersHomeIndicatorAutoHidden { return NO; }
- (BOOL)prefersPointerLocked { return NO; }  // there is no pointer: nobody asks
- (UIViewController *)childViewControllerForPointerLock { return nil; }
- (void)setNeedsUpdateOfPrefersPointerLocked {}
- (void)setNeedsUpdateOfHomeIndicatorAutoHidden {}
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeNone; }
- (void)setNeedsUpdateOfScreenEdgesDeferringSystemGestures {}
+ (void)attemptRotationToDeviceOrientation { ApxFollowDevice(); }
- (void)setNeedsUpdateOfSupportedInterfaceOrientations {
  dispatch_async(dispatch_get_main_queue(), ^{ ApxFollowDevice(); });
}
- (BOOL)prefersInterfaceOrientationLocked { return NO; }
- (UIViewController *)childViewControllerForInterfaceOrientationLock { return nil; }
- (void)setNeedsUpdateOfPrefersInterfaceOrientationLocked {
  dispatch_async(dispatch_get_main_queue(), ^{ ApxFollowTop(); });
}
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationPortrait; }
- (UIInterfaceOrientation)interfaceOrientation {
  CGSize s = UIScreen.mainScreen.bounds.size;
  return s.width > s.height ? UIInterfaceOrientationLandscapeRight : UIInterfaceOrientationPortrait;
}

// ---- Segues ----

- (void)performSegueWithIdentifier:(NSString *)identifier sender:(id)sender {
  apx_perform_segue(self, identifier, sender);
}
- (BOOL)shouldPerformSegueWithIdentifier:(NSString *)identifier sender:(id)sender { return YES; }
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {}
@end

BOOL apx_vc_overrides_traits;
UITraitCollection *apx_vc_override_traits(UIViewController *vc) {
  UITraitCollection *t = vc->_parent ? [vc->_parent overrideTraitCollectionForChildViewController:vc] : nil;
  if (vc->_parent && vc->_containerOfTraits == vc->_parent) t = ApxMergedTraits(vc->_containerTraits, t);  // the app has the last word
  UIPresentationController *p = apx_vc_shown_by(vc);
  if (p) t = ApxMergedTraits(ApxMergedTraits(p.overrideTraitCollection, ApxOverridesOf(p)), t);
  return ApxMergedTraits(t, ApxOverridesOf(vc));
}
UIPresentationController *apx_vc_shown_by(UIViewController *vc) { return vc->_presentationController; }

UIStatusBarStyle apx_vc_status_bar_style(UIWindow *window) {
  UIViewController *vc = window.rootViewController;
  while (vc && vc->_presented && (vc->_presented->_presentationController.shouldRemovePresentersView ||
                            vc->_presented.modalPresentationCapturesStatusBarAppearance))
    vc = vc->_presented;
  for (UIViewController *child; vc && (child = vc.childViewControllerForStatusBarStyle);) vc = child;
  return vc ? vc.preferredStatusBarStyle : UIStatusBarStyleDefault;
}
int apx_vc_status_bar_hidden(UIWindow *window) {
  UIViewController *vc = window.rootViewController;
  while (vc && vc->_presented && vc->_presented->_presentationController.shouldRemovePresentersView)
    vc = vc->_presented;
  for (UIViewController *child; vc && (child = vc.childViewControllerForStatusBarHidden);) vc = child;
  return vc.prefersStatusBarHidden;
}

// ---- topLayoutGuide, bottomLayoutGuide ----

@interface ApxLayoutSupport : UILayoutGuide <UILayoutSupport>
@property(nonatomic) BOOL bottom;
@end
@implementation ApxLayoutSupport
- (CGFloat)length {
  UIEdgeInsets i = self.owningView.safeAreaInsets;
  return _bottom ? i.bottom : i.top;
}
@end
id<UILayoutSupport> apx_layout_support(UIViewController *vc, BOOL bottom) {
  static char keys[2];
  ApxLayoutSupport *g = objc_getAssociatedObject(vc, &keys[bottom]);
  if (g) return g;
  UIView *view = vc.view;
  g = [[ApxLayoutSupport alloc] init];
  g.bottom = bottom;
  [view addLayoutGuide:g];
  UILayoutGuide *safe = view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [g.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
    [g.widthAnchor constraintEqualToConstant:0],
    bottom ? [g.bottomAnchor constraintEqualToAnchor:view.bottomAnchor]
           : [g.topAnchor constraintEqualToAnchor:view.topAnchor],
    bottom ? [g.topAnchor constraintEqualToAnchor:safe.bottomAnchor]
           : [g.bottomAnchor constraintEqualToAnchor:safe.topAnchor],
  ]];
  objc_setAssociatedObject(vc, &keys[bottom], g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return g;
}
