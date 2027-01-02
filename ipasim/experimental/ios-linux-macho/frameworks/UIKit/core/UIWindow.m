#import "UIKitCore_Private.h"

const UIWindowLevel UIWindowLevelNormal = 0, UIWindowLevelAlert = 2000, UIWindowLevelStatusBar = 1000;
NSNotificationName const UIWindowDidBecomeVisibleNotification = @"UIWindowDidBecomeVisibleNotification",
                         UIWindowDidBecomeHiddenNotification = @"UIWindowDidBecomeHiddenNotification",
                         UIWindowDidBecomeKeyNotification = @"UIWindowDidBecomeKeyNotification",
                         UIWindowDidResignKeyNotification = @"UIWindowDidResignKeyNotification";
NSNotificationName const UIKeyboardWillShowNotification = @"UIKeyboardWillShowNotification",
                         UIKeyboardDidShowNotification = @"UIKeyboardDidShowNotification",
                         UIKeyboardWillHideNotification = @"UIKeyboardWillHideNotification",
                         UIKeyboardDidHideNotification = @"UIKeyboardDidHideNotification",
                         UIKeyboardWillChangeFrameNotification = @"UIKeyboardWillChangeFrameNotification",
                         UIKeyboardDidChangeFrameNotification = @"UIKeyboardDidChangeFrameNotification";
NSString *const UIKeyboardFrameBeginUserInfoKey = @"UIKeyboardFrameBeginUserInfoKey",
                *const UIKeyboardFrameEndUserInfoKey = @"UIKeyboardFrameEndUserInfoKey",
                *const UIKeyboardAnimationDurationUserInfoKey = @"UIKeyboardAnimationDurationUserInfoKey",
                *const UIKeyboardAnimationCurveUserInfoKey = @"UIKeyboardAnimationCurveUserInfoKey",
                *const UIKeyboardIsLocalUserInfoKey = @"UIKeyboardIsLocalUserInfoKey",
                *const UIKeyboardCenterBeginUserInfoKey = @"UIKeyboardCenterBeginUserInfoKey",
                *const UIKeyboardCenterEndUserInfoKey = @"UIKeyboardCenterEndUserInfoKey",
                *const UIKeyboardBoundsUserInfoKey = @"UIKeyboardBoundsUserInfoKey";

NSMutableArray<UIWindow *> *ApxWindows;
__weak UIWindow *ApxKeyWindow;
static NSUInteger gOrder;

UIWindow *ApxMainWindow(void) {
  UIWindow *key = ApxKeyWindow;
  if (key && !key.hidden) return key;
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator) {
    if (w->_level == UIWindowLevelNormal) return w;
  }
  return ApxWindows.lastObject;
}
static void post(NSString *name, UIWindow *w) {
  [[NSNotificationCenter defaultCenter] postNotificationName:name object:w];
}
static void sortWindows(void) {
  [ApxWindows sortUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
    if (a->_level != b->_level) return a->_level < b->_level ? NSOrderedAscending : NSOrderedDescending;
    return a->_order < b->_order ? NSOrderedAscending : a->_order > b->_order ? NSOrderedDescending : NSOrderedSame;
  }];
  ApxCASetDirty();
}
static NSArray *rootLayers(void) {
  NSMutableArray *all = [NSMutableArray arrayWithCapacity:ApxWindows.count];
  for (UIWindow *w in ApxWindows) [all addObject:((UIView *)w)->_layer];
  return all;
}
static void prepareLayout(CALayer *root) {
  UIView *v = ApxViewOfLayer(root);
  apx_input_views_layout();
  if (v) apx_layout_prepare(v);
}

NSArray<UIWindow *> *apx_app_windows(void) {
  NSMutableArray *all = [NSMutableArray arrayWithCapacity:ApxWindows.count];
  for (UIWindow *w in ApxWindows)
    if (![w _apxIsSystem]) [all addObject:w];
  return all;
}
@implementation UIWindow
// Private on iOS too, and asked for by many apps and inspectors.
+ (NSArray<UIWindow *> *)allWindowsIncludingInternalWindows:(BOOL)internal onlyVisibleWindows:(BOOL)visible {
  NSMutableArray *all = [NSMutableArray array];
  for (UIWindow *w in ApxWindows)
    if (!visible || !w.hidden) [all addObject:w];
  return all;
}
- (UIResponder *)firstResponder { return _firstResponder; }
// "By default, every window of an application has an undo manager."
- (NSUndoManager *)undoManager {
  if (!_undo) _undo = [NSUndoManager new];
  return _undo;
}
- (BOOL)_apxIsSystem { return NO; }
+ (void)initialize {
  if (self != [UIWindow class]) return;
  ApxWindows = [NSMutableArray array];
  ApxCARoots = rootLayers;
  ApxCAPrepareLayout = prepareLayout;
}
- (instancetype)init {
  return [self initWithFrame:[UIScreen mainScreen].bounds];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _window = self;
    _layer->_isRoot = 1;
    _layer->_v.hidden = 1;
    _layer->_v.opaque = 1;
    _screenSized = CGRectEqualToRect(frame, [UIScreen mainScreen].bounds);
    _safeArea = [self _apxInheritedSafeArea];
  }
  return self;
}
- (instancetype)initWithWindowScene:(UIWindowScene *)scene {
  if ((self = [self initWithFrame:[UIScreen mainScreen].bounds])) {
    _scene = scene;
    if (apx_vc_overrides_traits) _told = ApxTraitsOfView(self);
  }
  return self;
}
- (UIResponder *)nextResponder {
  return _scene ?: (UIResponder *)[UIApplication sharedApplication];
}
- (UIWindowScene *)windowScene {
  return _scene;
}
- (void)setWindowScene:(UIWindowScene *)scene {
  _scene = scene;
  [self _apxCatchUpWithTraits];
  BOOL shown = [ApxWindows containsObject:self];
  if (scene && !shown && !self.hidden) [self _apxShow];
}
- (UIScreen *)screen {
  return [UIScreen mainScreen];
}
- (void)setScreen:(UIScreen *)screen {
}
- (BOOL)canResizeToFitContent {
  return NO;
}
- (void)setCanResizeToFitContent:(BOOL)on {
}
- (UIEdgeInsets)_apxInheritedSafeArea {
  UIEdgeInsets s = ApxScreenSafeArea();
  CGRect f = self.frame, b = [UIScreen mainScreen].bounds;
  return UIEdgeInsetsMake(MAX(0, s.top - f.origin.y), MAX(0, s.left - f.origin.x),
                          MAX(0, s.bottom - (b.size.height - CGRectGetMaxY(f))),
                          MAX(0, s.right - (b.size.width - CGRectGetMaxX(f))));
}
// A window of the screen's size follows the screen.
- (void)_apxScreenChanged {
  if (_screenSized) self.frame = [UIScreen mainScreen].bounds;
  [self _apxInvalidateSafeArea];
  [self setNeedsLayout];
}
- (void)setFrame:(CGRect)frame {
  [super setFrame:frame];
  _screenSized = CGRectEqualToRect(frame, [UIScreen mainScreen].bounds);
  [self _apxSafeAreaFromParent];
}

- (UIWindowLevel)windowLevel {
  return _level;
}
- (void)setWindowLevel:(UIWindowLevel)level {
  if (level == _level) return;
  _level = level;
  if ([ApxWindows containsObject:self]) sortWindows();
}
- (void)setHidden:(BOOL)hidden {
  if (hidden == self.hidden) return;
  if (hidden) {
    apx_vc_window_hides(self, ^{
      [super setHidden:YES];
      if (ApxKeyWindow == self) [self _apxGiveUpKey];
      [ApxWindows removeObjectIdenticalTo:self];
      ApxCASetDirty();
    });
    post(UIWindowDidBecomeHiddenNotification, self);
    return;
  }
  [super setHidden:NO];
  _order = ++gOrder;
  if (!ApxSceneShows(self)) return;
  [self _apxShow];
}
- (void)_apxShow {
  [self _apxCatchUpWithTraits];
  [ApxWindows addObject:self];
  sortWindows();
  ApxFollowTop();  // before the first controller's view is made, which then has its size from the start
  [self _apxLoadRoot];
  apx_vc_window_shown(self);
  post(UIWindowDidBecomeVisibleNotification, self);
}
- (void)_apxGiveUpKey {
  [self resignKeyWindow];
  ApxKeyWindow = nil;
  post(UIWindowDidResignKeyNotification, self);
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator) {
    if (w == self || !w.canBecomeKeyWindow || w->_level != UIWindowLevelNormal) continue;
    [w makeKeyWindow];
    break;
  }
}
- (BOOL)isKeyWindow {
  return ApxKeyWindow == self;
}
- (BOOL)canBecomeKeyWindow {
  return YES;
}
- (void)becomeKeyWindow {
}
- (void)resignKeyWindow {
}
- (void)makeKeyWindow {
  UIWindow *before = ApxKeyWindow;
  if (before == self || !self.canBecomeKeyWindow) return;
  if (before) {
    [before resignKeyWindow];
    ApxKeyWindow = nil;
    post(UIWindowDidResignKeyNotification, before);
  }
  ApxKeyWindow = self;
  [self becomeKeyWindow];
  post(UIWindowDidBecomeKeyNotification, self);
  dispatch_async(dispatch_get_main_queue(), ^{ ApxFollowTop(); });
}
- (void)makeKeyAndVisible {
  if (self.hidden) {
    self.hidden = NO;
  } else {
    _order = ++gOrder;
    sortWindows();
  }
  [self makeKeyWindow];
}

- (UIViewController *)rootViewController {
  return _rootController;
}
- (void)setRootViewController:(UIViewController *)controller {
  if (controller == _rootController) return;
  UIViewController *old = _rootController;
  UIView *oldView = old.viewIfLoaded;
  _rootController = controller;
  if (oldView.superview == self) [oldView removeFromSuperview];
  else if (old) apx_vc_loses_place(old);
  // On a device the view is loaded when the window is shown.
  if (self.hidden) return;
  [self _apxLoadRoot];
  dispatch_async(dispatch_get_main_queue(), ^{ ApxFollowTop(); });
}
- (void)_apxLoadRoot {
  if (_rootController && apx_vc_view_is_away(_rootController)) return;
  UIView *v = _rootController.view;
  if (!v || v.superview == self) return;
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  v.frame = self.bounds;
  [self insertSubview:v atIndex:0];
}

- (void)sendEvent:(UIEvent *)event {
  ApxWindowDeliver(self, event);
}
- (CGPoint)convertPoint:(CGPoint)p toWindow:(UIWindow *)w {
  return [self convertPoint:p toView:w];
}
- (CGPoint)convertPoint:(CGPoint)p fromWindow:(UIWindow *)w {
  return [self convertPoint:p fromView:w];
}
- (CGRect)convertRect:(CGRect)r toWindow:(UIWindow *)w {
  return [self convertRect:r toView:w];
}
- (CGRect)convertRect:(CGRect)r fromWindow:(UIWindow *)w {
  return [self convertRect:r fromView:w];
}
@end
