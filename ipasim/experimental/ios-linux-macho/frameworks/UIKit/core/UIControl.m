#import "UIKitCore_Private.h"
#import <objc/message.h>
#include <math.h>

@interface UIAction (Apx)
- (void)_apxPerformWithSender:(id)sender;
@end

@interface ApxControlTarget : NSObject {
 @package
  __weak id _target;
  BOOL _toNil;  // through the responder chain
  SEL _selector;
  UIAction *_action;
  UIControlEvents _events;
}
@end
@implementation ApxControlTarget
@end

@implementation UIControl {
  NSMutableArray<ApxControlTarget *> *_targetActions;
  UIControlContentVerticalAlignment _vertical;
  UIControlContentHorizontalAlignment _horizontal;
  NSString *_toolTip;
  __weak UITouch *_touch;
  BOOL _disabled, _selectedNow, _highlightedNow, _trackingNow, _inside, _contextMenu, _menuIsPrimary;
}
@synthesize toolTip = _toolTip, contextMenuInteractionEnabled = _contextMenu, showsMenuAsPrimaryAction = _menuIsPrimary;
- (instancetype)initWithFrame:(CGRect)frame { return [super initWithFrame:frame]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (instancetype)initWithFrame:(CGRect)frame primaryAction:(UIAction *)action {
  if ((self = [self initWithFrame:frame]) && action) {
    [self addAction:action forControlEvents:UIControlEventPrimaryActionTriggered];
  }
  return self;
}

// ---- State ----
- (BOOL)isEnabled {
  return !_disabled;
}
- (void)setEnabled:(BOOL)on {
  if (_disabled == !on) return;
  _disabled = !on;
  [self setNeedsLayout];
}
- (BOOL)isSelected {
  return _selectedNow;
}
- (void)setSelected:(BOOL)on {
  if (_selectedNow == on) return;
  _selectedNow = on;
  [self setNeedsLayout];
}
- (BOOL)isHighlighted {
  return _highlightedNow;
}
- (void)setHighlighted:(BOOL)on {
  if (_highlightedNow == on) return;
  _highlightedNow = on;
  [self setNeedsLayout];
}
- (UIControlState)state {
  return (self.highlighted ? UIControlStateHighlighted : 0) | (self.enabled ? 0 : UIControlStateDisabled) |
         (self.selected ? UIControlStateSelected : 0);
}
- (UIControlContentVerticalAlignment)contentVerticalAlignment {
  return _vertical;
}
- (void)setContentVerticalAlignment:(UIControlContentVerticalAlignment)a {
  _vertical = a;
  [self setNeedsLayout];
}
- (UIControlContentHorizontalAlignment)contentHorizontalAlignment {
  return _horizontal;
}
- (void)setContentHorizontalAlignment:(UIControlContentHorizontalAlignment)a {
  _horizontal = a;
  [self setNeedsLayout];
}
- (UIControlContentHorizontalAlignment)effectiveContentHorizontalAlignment {
  BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
  if (_horizontal == UIControlContentHorizontalAlignmentLeading) {
    return rtl ? UIControlContentHorizontalAlignmentRight : UIControlContentHorizontalAlignmentLeft;
  }
  if (_horizontal == UIControlContentHorizontalAlignmentTrailing) {
    return rtl ? UIControlContentHorizontalAlignmentLeft : UIControlContentHorizontalAlignmentRight;
  }
  return _horizontal;
}

// ---- Targets ----
- (void)addTarget:(id)target action:(SEL)selector forControlEvents:(UIControlEvents)events {
  if (!selector) return;
  for (ApxControlTarget *e in _targetActions) {
    if (e->_selector != selector || e->_toNil != !target || e->_target != target) continue;
    e->_events |= events;
    return;
  }
  ApxControlTarget *e = [ApxControlTarget new];
  e->_target = target;
  e->_toNil = !target;
  e->_selector = selector;
  e->_events = events;
  if (!_targetActions) _targetActions = [NSMutableArray array];
  [_targetActions addObject:e];
}
- (void)removeTarget:(id)target action:(SEL)selector forControlEvents:(UIControlEvents)events {
  for (ApxControlTarget *e in [_targetActions copy]) {
    if (e->_action || (target && e->_target != target) || (selector && e->_selector != selector)) continue;
    e->_events &= ~events;
    if (!e->_events) [_targetActions removeObjectIdenticalTo:e];
  }
}
- (void)addAction:(UIAction *)action forControlEvents:(UIControlEvents)events {
  if (!action) return;
  for (ApxControlTarget *e in [_targetActions copy]) {
    if (![e->_action.identifier isEqual:action.identifier]) continue;
    if (e->_action == action) {
      e->_events |= events;
      return;
    }
    [self removeActionForIdentifier:action.identifier forControlEvents:events];  // the new one replaces it
  }
  ApxControlTarget *e = [ApxControlTarget new];
  e->_action = action;
  e->_events = events;
  if (!_targetActions) _targetActions = [NSMutableArray array];
  [_targetActions addObject:e];
}
- (void)removeAction:(UIAction *)action forControlEvents:(UIControlEvents)events {
  [self removeActionForIdentifier:action.identifier forControlEvents:events];
}
- (void)removeActionForIdentifier:(NSString *)identifier forControlEvents:(UIControlEvents)events {
  for (ApxControlTarget *e in [_targetActions copy]) {
    if (!e->_action || ![e->_action.identifier isEqual:identifier]) continue;
    e->_events &= ~events;
    if (!e->_events) [_targetActions removeObjectIdenticalTo:e];
  }
}
- (NSSet *)allTargets {
  NSMutableSet *all = [NSMutableSet set];
  for (ApxControlTarget *e in _targetActions) {
    if (!e->_action) [all addObject:e->_target ?: [NSNull null]];
  }
  return all;
}
- (UIControlEvents)allControlEvents {
  UIControlEvents all = 0;
  for (ApxControlTarget *e in _targetActions) all |= e->_events;
  return all;
}
- (NSArray<NSString *> *)actionsForTarget:(id)target forControlEvent:(UIControlEvents)event {
  NSMutableArray *names = nil;
  for (ApxControlTarget *e in _targetActions) {
    if (e->_action || !(e->_events & event) || e->_toNil != !target || e->_target != target) continue;
    if (!names) names = [NSMutableArray array];
    [names addObject:NSStringFromSelector(e->_selector)];
  }
  return names;
}
- (void)enumerateEventHandlers:(void (^)(UIAction *, id, SEL, UIControlEvents, BOOL *))block {
  BOOL stop = NO;
  for (ApxControlTarget *e in [_targetActions copy]) {
    block(e->_action, e->_target, e->_selector, e->_events, &stop);
    if (stop) return;
  }
}
- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
  [[UIApplication sharedApplication] sendAction:action to:target from:self forEvent:event];
}
- (void)sendAction:(UIAction *)action {
  [action _apxPerformWithSender:self];
}
- (void)_apxSend:(UIControlEvents)events for:(UIEvent *)event {
  for (ApxControlTarget *e in [_targetActions copy]) {
    if (!(e->_events & events)) continue;
    if (e->_action) {
      [self sendAction:e->_action];
      continue;
    }
    id target = e->_target;
    if (target || e->_toNil) [self sendAction:e->_selector to:target forEvent:event];
  }
}
- (void)sendActionsForControlEvents:(UIControlEvents)events {
  [self _apxSend:events for:nil];
}

// ---- Tracking ----
- (BOOL)isTracking {
  return _trackingNow;
}
- (BOOL)isTouchInside {
  return _inside;
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  return YES;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
}
// A finger that is on the control may stray 70 points from it before it counts as outside.
- (BOOL)_apxHolds:(UITouch *)touch event:(UIEvent *)event {
  CGPoint p = [touch locationInView:self];
  return [self pointInside:p withEvent:event] || CGRectContainsPoint(CGRectInset(self.bounds, -70, -70), p);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touch || !self.enabled) return;
  UITouch *t = touches.anyObject;
  _touch = t;
  _inside = YES;
  _trackingNow = [self beginTrackingWithTouch:t withEvent:event];
  if (!_trackingNow) return;
  self.highlighted = YES;
  [self _apxSend:UIControlEventTouchDown | (t.tapCount > 1 ? UIControlEventTouchDownRepeat : 0) for:event];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  UITouch *t = _touch;
  if (!_trackingNow || !t || ![touches containsObject:t]) return;
  BOOL before = _inside, now = [self _apxHolds:t event:event];
  _inside = now;
  if (![self continueTrackingWithTouch:t withEvent:event]) {
    _trackingNow = NO;
    self.highlighted = NO;
    return;
  }
  if (now != before) self.highlighted = now;
  UIControlEvents drag = now ? UIControlEventTouchDragInside : UIControlEventTouchDragOutside;
  if (now != before) drag |= now ? UIControlEventTouchDragEnter : UIControlEventTouchDragExit;
  [self _apxSend:drag for:event];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  UITouch *t = _touch;
  if (!t || ![touches containsObject:t]) return;
  _touch = nil;
  if (!_trackingNow) return;
  BOOL inside = _inside = [self _apxHolds:t event:event];
  [self endTrackingWithTouch:t withEvent:event];
  _trackingNow = NO;
  self.highlighted = NO;
  UIControlEvents up = inside ? UIControlEventTouchUpInside : UIControlEventTouchUpOutside;
  if (inside && [self isKindOfClass:[UIButton class]]) up |= UIControlEventPrimaryActionTriggered;
  [self _apxSend:up for:event];
  _inside = NO;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  UITouch *t = _touch;
  if (!t || ![touches containsObject:t]) return;
  _touch = nil;
  if (!_trackingNow) return;
  [self cancelTrackingWithEvent:event];
  _trackingNow = _inside = NO;
  self.highlighted = NO;
  [self _apxSend:UIControlEventTouchCancel for:event];
}
- (BOOL)_apxActsOnTap {
  return NO;
}
// Tapping a button works also when a view around it recognises taps.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g.view != self && self.enabled && [self _apxActsOnTap] && [g isKindOfClass:[UITapGestureRecognizer class]]) {
    UITapGestureRecognizer *tap = (UITapGestureRecognizer *)g;
    return tap.numberOfTapsRequired != 1 || tap.numberOfTouchesRequired != 1;
  }
  return YES;
}
@end
