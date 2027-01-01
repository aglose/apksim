#import "UIKitCore_Private.h"
#import <UIKit/UITextInputMode.h>
#import <objc/runtime.h>


// The window a responder belongs to, through the chain: a view controller's is its view's.
static UIWindow *windowOf(UIResponder *r) {
  for (UIResponder *x = r; x; x = x.nextResponder) {
    if ([x isKindOfClass:[UIWindow class]]) return (UIWindow *)x;
    if ([x isKindOfClass:[UIView class]] && ((UIView *)x)->_window) return ((UIView *)x)->_window;
  }
  return nil;
}
UIResponder *ApxFirstResponder(void) {
  UIWindow *w = ApxKeyWindow;
  return w ? w->_firstResponder : nil;
}

@implementation UIResponder
- (UIResponder *)nextResponder {
  return nil;
}
- (BOOL)canBecomeFirstResponder {
  return NO;
}
- (BOOL)canResignFirstResponder {
  return YES;
}
- (BOOL)isFirstResponder {
  UIWindow *w = windowOf(self);
  return w && w->_firstResponder == self;
}
- (BOOL)becomeFirstResponder {
  UIWindow *w = windowOf(self);
  if (!w) {
    // A view that asks too soon, as in viewDidLoad, gets it when it comes into a window.
    static NSUInteger asked;
    if ([self isKindOfClass:[UIView class]]) ((UIView *)self)->_askedForFirst = ++asked;
    return NO;
  }
  UIResponder *before = w->_firstResponder;
  if (before == self) return YES;
  if (!self.canBecomeFirstResponder) return NO;
  if (before) {
    if (!before.canResignFirstResponder) return NO;
    // One responder hands over to the next without the keyboard going away between them.
    w->_handingOver = YES;
    BOOL gone = [before resignFirstResponder];
    w->_handingOver = NO;
    if (!gone && w->_firstResponder == before) {
      return NO;
    }
  }
  w->_firstResponder = self;
  if (!w.isKeyWindow && !w.hidden && w.canBecomeKeyWindow) [w makeKeyWindow];
  apx_first_responder_changed(before, self);
  return YES;
}
- (BOOL)resignFirstResponder {
  if ([self isKindOfClass:[UIView class]]) ((UIView *)self)->_askedForFirst = 0;
  UIWindow *w = windowOf(self);
  if (!w || w->_firstResponder != self) return YES;
  if (!self.canResignFirstResponder) return NO;
  UIResponder *keep = self;
  w->_firstResponder = nil;
  if (!w->_handingOver) apx_first_responder_changed(keep, nil);
  return YES;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self.nextResponder touchesBegan:touches withEvent:event];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self.nextResponder touchesMoved:touches withEvent:event];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self.nextResponder touchesEnded:touches withEvent:event];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self.nextResponder touchesCancelled:touches withEvent:event];
}
- (void)touchesEstimatedPropertiesUpdated:(NSSet<UITouch *> *)touches {
}
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  [self.nextResponder pressesBegan:presses withEvent:event];
}
- (void)pressesChanged:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  [self.nextResponder pressesChanged:presses withEvent:event];
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  [self.nextResponder pressesEnded:presses withEvent:event];
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  [self.nextResponder pressesCancelled:presses withEvent:event];
}
- (void)motionBegan:(UIEventSubtype)motion withEvent:(UIEvent *)event {
  [self.nextResponder motionBegan:motion withEvent:event];
}
- (void)motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
  [self.nextResponder motionEnded:motion withEvent:event];
}
- (void)motionCancelled:(UIEventSubtype)motion withEvent:(UIEvent *)event {
  [self.nextResponder motionCancelled:motion withEvent:event];
}
- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
  [self.nextResponder remoteControlReceivedWithEvent:event];
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
  return [self respondsToSelector:action];
}
- (id)targetForAction:(SEL)action withSender:(id)sender {
  for (UIResponder *r = self; r; r = r.nextResponder) {
    if ([r canPerformAction:action withSender:sender]) return r;
  }
  return nil;
}
- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)builder {
}
- (void)validateCommand:(id)command {
}
- (NSUndoManager *)undoManager {
  UIResponder *next = self.nextResponder;
  if (next) return next.undoManager;
  return nil;
}
- (NSArray<UIKeyCommand *> *)keyCommands {
  return nil;
}
- (UIView *)inputView {
  return nil;
}
- (UIView *)inputAccessoryView {
  return nil;
}
- (UITextInputAssistantItem *)inputAssistantItem {
  return nil;
}
- (UIInputViewController *)inputViewController {
  return nil;
}
- (UIInputViewController *)inputAccessoryViewController {
  return nil;
}
- (UITextInputMode *)textInputMode {
  return [UITextInputMode currentInputMode];
}
- (NSString *)textInputContextIdentifier {
  return nil;
}
+ (void)clearTextInputContextIdentifier:(NSString *)identifier {
}
- (void)reloadInputViews {
  if (self.isFirstResponder) apx_first_responder_changed(self, self);
}
static const char kActivity;
- (NSUserActivity *)userActivity {
  return objc_getAssociatedObject(self, &kActivity);
}
- (void)setUserActivity:(NSUserActivity *)activity {
  objc_setAssociatedObject(self, &kActivity, activity, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)updateUserActivityState:(NSUserActivity *)activity {
}
- (void)restoreUserActivityState:(NSUserActivity *)activity {
}
@end
