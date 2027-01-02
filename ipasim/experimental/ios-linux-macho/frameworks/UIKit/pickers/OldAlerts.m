// UIAlertView and UIActionSheet, from before UIAlertController: views that are never in the window themselves. As on
// iOS 8 and later they show an alert controller in a window of its own, so the app's controllers do not present it.
#import "VC_Private.h"
#include <stdarg.h>

UIResponder *ApxFirstResponder(void);  // of the key window (core/UIResponder.m)

@interface UIAlertController (ApxOldAlerts)
@property(nonatomic, strong) UIViewController *contentViewController;
- (void)_apxBeforeDismissal:(void (^)(UIAlertAction *))choosing;  // when a button is tapped; handlers run after it
@end

// The buttons, their window and the order of the delegate's calls, which both classes share.
@interface ApxOldAlert : NSObject
@property(nonatomic, strong) UIAlertController *controller;
@property(nonatomic, strong) NSMutableArray<NSString *> *titles;
@property(nonatomic) NSInteger cancel, destructive;
@property(nonatomic) BOOL visible;
@property(nonatomic, strong) UIView *owner;  // while it shows: the app has often released it by then
@property(nonatomic, copy) void (^clicked)(NSInteger), (^willDismiss)(NSInteger), (^didDismiss)(NSInteger);
@property(nonatomic, strong) NSArray<UIAlertAction *> *actions;
@end
@implementation ApxOldAlert {
  UIWindow *_window;
  __weak UIWindow *_keyBefore;
  BOOL _leaving;
}
- (instancetype)init {
  if ((self = [super init])) {
    _titles = [NSMutableArray array];
    _cancel = _destructive = -1;
  }
  return self;
}
- (NSInteger)add:(NSString *)title {
  [_titles addObject:[title copy] ?: @""];
  NSInteger index = (NSInteger)_titles.count - 1;
  if (_visible) [self addAction:index];
  return index;
}
- (NSString *)titleAt:(NSInteger)index {
  return index >= 0 && index < (NSInteger)_titles.count ? _titles[(NSUInteger)index] : nil;
}
- (NSInteger)firstOther {
  for (NSInteger i = 0; i < (NSInteger)_titles.count; i++)
    if (i != _cancel && i != _destructive) return i;
  return -1;
}
- (void)addAction:(NSInteger)index {
  UIAlertActionStyle style = index == _cancel ? UIAlertActionStyleCancel
      : index == _destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault;
  __weak ApxOldAlert *weak = self;
  UIAlertAction *a = [UIAlertAction actionWithTitle:_titles[(NSUInteger)index]
                                              style:style
                                            handler:^(UIAlertAction *action) { [weak left:index]; }];
  [_controller addAction:a];
  _actions = [_actions ?: @[] arrayByAddingObject:a];
}
- (void)show:(UIView *)owner near:(UIWindow *)near animated:(BOOL)animated did:(void (^)(void))did {
  if (_visible) return;
  _visible = YES;
  _leaving = NO;
  _owner = owner;
  _actions = nil;
  for (NSInteger i = 0; i < (NSInteger)_titles.count; i++) [self addAction:i];
  __weak ApxOldAlert *weak = self;
  [_controller _apxBeforeDismissal:^(UIAlertAction *action) {
    ApxOldAlert *strong = weak;
    NSUInteger index = [strong.actions indexOfObjectIdenticalTo:action];
    if (index == NSNotFound) return;
    strong->_leaving = YES;  // a delegate that dismisses it itself in the click changes nothing
    if (strong.clicked) strong.clicked((NSInteger)index);
    if (strong.willDismiss) strong.willDismiss((NSInteger)index);
  }];
  _keyBefore = UIApplication.sharedApplication.keyWindow;
  UIWindow *beside = near ?: _keyBefore;
  _window = [[UIWindow alloc] initWithFrame:beside ? beside.frame : UIScreen.mainScreen.bounds];
  if (beside.windowScene) _window.windowScene = beside.windowScene;
  _window.windowLevel = UIWindowLevelAlert;
  if (beside.overrideUserInterfaceStyle) _window.overrideUserInterfaceStyle = beside.overrideUserInterfaceStyle;
  UIViewController *root = [[UIViewController alloc] init];
  root.view.backgroundColor = UIColor.clearColor;
  _window.rootViewController = root;
  [_keyBefore endEditing:YES];
  [_window makeKeyAndVisible];
  [root presentViewController:_controller animated:animated completion:did];
}
- (void)dismiss:(NSInteger)index animated:(BOOL)animated {
  if (!_visible || _leaving) return;
  _leaving = YES;
  if (_willDismiss) _willDismiss(index);
  [_window endEditing:YES];
  [_window.rootViewController dismissViewControllerAnimated:animated completion:^{ [self left:index]; }];
}
- (void)left:(NSInteger)index {
  if (!_visible) return;
  UIView *owner = _owner;
  _visible = NO;
  BOOL key = _window.isKeyWindow;
  _window.hidden = YES;
  _window.rootViewController = nil;
  _window = nil;
  if (key) [_keyBefore makeKeyWindow];
  UIResponder *first = ApxFirstResponder();
  if ([first isKindOfClass:[UIViewController class]] && [first resignFirstResponder])
    [first becomeFirstResponder];  // its accessory
  if (_didDismiss) _didDismiss(index);
  _owner = nil;
  (void)owner;  // alive until here
}
@end

static void refuse_scenes(UIView *alert) {
  if (NSBundle.mainBundle.infoDictionary[@"UIApplicationSceneManifest"])
    [NSException raise:@"NSObjectInaccessibleException"
                format:@"%@ is deprecated and unavailable for UIScene based applications, please use UIAlertController!",
                       alert.class];
}

@implementation UIAlertView {
  ApxOldAlert *_alert;
  UIView *_accessoryView;
}
- (id)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithTitle:(NSString *)title
                      message:(NSString *)message
                     delegate:(id)delegate
            cancelButtonTitle:(NSString *)cancel
            otherButtonTitles:(NSString *)other, ... {
  if ((self = [self initWithFrame:CGRectZero])) {
    self.title = title;
    self.message = message;
    _delegate = delegate;
    if (cancel) _alert.cancel = [_alert add:cancel];
    va_list args;
    va_start(args, other);
    for (NSString *t = other; t; t = va_arg(args, NSString *)) [_alert add:t];
    va_end(args);
  }
  return self;
}
// A view of the app's own below the message. It has never been public, but key-value coding finds it.
- (UIView *)accessoryView { return _accessoryView; }
- (void)setAccessoryView:(UIView *)view {
  _accessoryView = view;
  UIViewController *holder = nil;
  if (view) {
    holder = [[UIViewController alloc] init];
    holder.view = [[UIView alloc] initWithFrame:view.bounds];
    holder.preferredContentSize = view.bounds.size;
    view.center = CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds));
    view.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [holder.view addSubview:view];
  }
  _alert.controller.contentViewController = holder;
}
- (void)_apxSetUp {
  refuse_scenes(self);
  _alert = [[ApxOldAlert alloc] init];
  __weak UIAlertView *weak = self;
  _alert.clicked = ^(NSInteger i) {
    id<UIAlertViewDelegate> d = weak.delegate;
    if ([d respondsToSelector:@selector(alertView:clickedButtonAtIndex:)]) [d alertView:weak clickedButtonAtIndex:i];
  };
  _alert.willDismiss = ^(NSInteger i) {
    id<UIAlertViewDelegate> d = weak.delegate;
    if ([d respondsToSelector:@selector(alertView:willDismissWithButtonIndex:)])
      [d alertView:weak willDismissWithButtonIndex:i];
  };
  _alert.didDismiss = ^(NSInteger i) {
    id<UIAlertViewDelegate> d = weak.delegate;
    if ([d respondsToSelector:@selector(alertView:didDismissWithButtonIndex:)])
      [d alertView:weak didDismissWithButtonIndex:i];
  };
  [self _apxMakeController];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxFieldChanged:)
                                             name:UITextFieldTextDidChangeNotification object:nil];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)_apxMakeController {
  UIAlertController *c = [UIAlertController alertControllerWithTitle:_title message:_message
                                                      preferredStyle:UIAlertControllerStyleAlert];
  if (_alertViewStyle == UIAlertViewStyleLoginAndPasswordInput)
    [c addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Login"; }];
  if (_alertViewStyle == UIAlertViewStylePlainTextInput) [c addTextFieldWithConfigurationHandler:nil];
  if (_alertViewStyle == UIAlertViewStyleSecureTextInput || _alertViewStyle == UIAlertViewStyleLoginAndPasswordInput)
    [c addTextFieldWithConfigurationHandler:^(UITextField *f) {
      f.secureTextEntry = YES;
      f.placeholder = apx_kit_string(@"Password");
    }];
  _alert.controller = c;
  if (_accessoryView) self.accessoryView = _accessoryView;
}
- (void)setAlertViewStyle:(UIAlertViewStyle)style {
  if (style == _alertViewStyle || _alert.visible) return;
  _alertViewStyle = style;
  [self _apxMakeController];
}
- (void)setTitle:(NSString *)title {
  _title = [title copy];
  _alert.controller.title = title;
}
- (void)setMessage:(NSString *)message {
  _message = [message copy];
  _alert.controller.message = message;
}
- (NSInteger)addButtonWithTitle:(NSString *)title { return [_alert add:title]; }
- (NSString *)buttonTitleAtIndex:(NSInteger)index { return [_alert titleAt:index]; }
- (NSInteger)numberOfButtons { return (NSInteger)_alert.titles.count; }
- (NSInteger)cancelButtonIndex { return _alert.cancel; }
- (void)setCancelButtonIndex:(NSInteger)index { _alert.cancel = index; }
- (NSInteger)firstOtherButtonIndex { return [_alert firstOther]; }
- (BOOL)isVisible { return _alert.visible; }
- (UITextField *)textFieldAtIndex:(NSInteger)index {
  NSArray<UITextField *> *fields = _alert.controller.textFields;
  if (index < 0 || index >= (NSInteger)fields.count)
    [NSException raise:NSInvalidArgumentException
                format:@"textFieldIndex (%ld) is outside of the bounds of the array of text fields", (long)index];
  return fields[(NSUInteger)index];
}
- (void)show {
  if (_alert.visible) return;
  id<UIAlertViewDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(willPresentAlertView:)]) [d willPresentAlertView:self];
  [_alert show:self near:nil animated:YES did:^{
    id<UIAlertViewDelegate> now = self.delegate;
    if ([now respondsToSelector:@selector(didPresentAlertView:)]) [now didPresentAlertView:self];
  }];
  [self _apxAskAboutFirstButton];
}
- (void)_apxFieldChanged:(NSNotification *)note {
  if (_alert.visible && [_alert.controller.textFields containsObject:note.object]) [self _apxAskAboutFirstButton];
}
- (void)_apxAskAboutFirstButton {
  id<UIAlertViewDelegate> d = _delegate;
  NSInteger first = [_alert firstOther];
  if (first < 0 || first >= (NSInteger)_alert.actions.count) return;
  if ([d respondsToSelector:@selector(alertViewShouldEnableFirstOtherButton:)])
    _alert.actions[(NSUInteger)first].enabled = [d alertViewShouldEnableFirstOtherButton:self];
}
- (void)dismissWithClickedButtonIndex:(NSInteger)index animated:(BOOL)animated {
  [_alert dismiss:index animated:animated];
}
@end

@implementation UIActionSheet {
  ApxOldAlert *_alert;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithTitle:(NSString *)title
                     delegate:(id<UIActionSheetDelegate>)delegate
            cancelButtonTitle:(NSString *)cancel
       destructiveButtonTitle:(NSString *)destructive
            otherButtonTitles:(NSString *)other, ... {
  if ((self = [self initWithFrame:CGRectZero])) {
    self.title = title;
    _delegate = delegate;
    if (destructive) _alert.destructive = [_alert add:destructive];
    va_list args;
    va_start(args, other);
    for (NSString *t = other; t; t = va_arg(args, NSString *)) [_alert add:t];
    va_end(args);
    if (cancel) _alert.cancel = [_alert add:cancel];
  }
  return self;
}
- (void)_apxSetUp {
  refuse_scenes(self);
  _actionSheetStyle = UIActionSheetStyleAutomatic;
  _alert = [[ApxOldAlert alloc] init];
  _alert.controller = [UIAlertController alertControllerWithTitle:nil message:nil
                                                   preferredStyle:UIAlertControllerStyleActionSheet];
  __weak UIActionSheet *weak = self;
  _alert.clicked = ^(NSInteger i) {
    id<UIActionSheetDelegate> d = weak.delegate;
    if ([d respondsToSelector:@selector(actionSheet:clickedButtonAtIndex:)])
      [d actionSheet:weak clickedButtonAtIndex:i];
  };
  _alert.willDismiss = ^(NSInteger i) {
    id<UIActionSheetDelegate> d = weak.delegate;
    if ([d respondsToSelector:@selector(actionSheet:willDismissWithButtonIndex:)])
      [d actionSheet:weak willDismissWithButtonIndex:i];
  };
  _alert.didDismiss = ^(NSInteger i) {
    id<UIActionSheetDelegate> d = weak.delegate;
    if ([d respondsToSelector:@selector(actionSheet:didDismissWithButtonIndex:)])
      [d actionSheet:weak didDismissWithButtonIndex:i];
  };
}
- (void)setTitle:(NSString *)title {
  _title = [title copy];
  _alert.controller.title = title;
}
- (NSInteger)addButtonWithTitle:(NSString *)title { return [_alert add:title]; }
- (NSString *)buttonTitleAtIndex:(NSInteger)index { return [_alert titleAt:index]; }
- (NSInteger)numberOfButtons { return (NSInteger)_alert.titles.count; }
- (NSInteger)cancelButtonIndex { return _alert.cancel; }
- (void)setCancelButtonIndex:(NSInteger)index { _alert.cancel = index; }
- (NSInteger)destructiveButtonIndex { return _alert.destructive; }
- (void)setDestructiveButtonIndex:(NSInteger)index { _alert.destructive = index; }
- (NSInteger)firstOtherButtonIndex { return [_alert firstOther]; }
- (BOOL)isVisible { return _alert.visible; }
- (void)_apxShowNear:(UIWindow *)window animated:(BOOL)animated {
  if (_alert.visible) return;
  id<UIActionSheetDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(willPresentActionSheet:)]) [d willPresentActionSheet:self];
  [_alert show:self near:window animated:animated did:^{
    id<UIActionSheetDelegate> now = self.delegate;
    if ([now respondsToSelector:@selector(didPresentActionSheet:)]) [now didPresentActionSheet:self];
  }];
}
- (void)showInView:(UIView *)view { [self _apxShowNear:view.window animated:YES]; }
- (void)showFromToolbar:(UIToolbar *)view { [self _apxShowNear:view.window animated:YES]; }
- (void)showFromTabBar:(UITabBar *)view { [self _apxShowNear:view.window animated:YES]; }
- (void)showFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
  [self _apxShowNear:nil animated:animated];
}
- (void)showFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated {
  [self _apxShowNear:view.window animated:animated];
}
- (void)dismissWithClickedButtonIndex:(NSInteger)index animated:(BOOL)animated {
  [_alert dismiss:index animated:animated];
}
@end

@implementation UIViewController (UIModalViewControllers)
- (UIViewController *)modalViewController { return self.presentedViewController; }
- (void)presentModalViewController:(UIViewController *)controller animated:(BOOL)animated {
  [self presentViewController:controller animated:animated completion:nil];
}
- (void)dismissModalViewControllerAnimated:(BOOL)animated {
  [self dismissViewControllerAnimated:animated completion:nil];
}
@end
