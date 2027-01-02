#import "UIKitCore_Private.h"
#import <objc/message.h>
#include <math.h>

// Apple's names for the class, its parts and the array they are in: apps find a recognizer's target with key-value coding,
// to give a recognizer of their own the same one.
@interface UIGestureRecognizerTarget : NSObject {
 @package
  __weak id _target;
  SEL _action;
}
@end
@implementation UIGestureRecognizerTarget
@end

@implementation UIGestureRecognizer
- (instancetype)init {
  return [self initWithTarget:nil action:NULL];
}
- (instancetype)initWithTarget:(id)target action:(SEL)action {
  if ((self = [super init])) {
    _enabled = _cancels = _delaysEnded = _exclusive = YES;
    _touches = [NSMutableArray array];
    _seen = [NSMutableArray array];
    _types = @[ @(UITouchTypeDirect), @(UITouchTypeIndirect), @(UITouchTypePencil), @(UITouchTypeIndirectPointer) ];
    if (target && action) [self addTarget:target action:action];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self initWithTarget:nil action:NULL])) apx_nib_decode_gesture(self, coder);
  return self;
}
- (void)addTarget:(id)target action:(SEL)action {
  if (!target || !action) return;
  for (UIGestureRecognizerTarget *t in _targets) {
    if (t->_target == target && t->_action == action) return;
  }
  UIGestureRecognizerTarget *t = [UIGestureRecognizerTarget new];
  t->_target = target;
  t->_action = action;
  if (!_targets) _targets = [NSMutableArray array];
  [_targets addObject:t];
}
- (void)removeTarget:(id)target action:(SEL)action {
  for (UIGestureRecognizerTarget *t in [_targets copy]) {
    if ((!target || t->_target == target) && (!action || t->_action == action)) [_targets removeObjectIdenticalTo:t];
  }
}
// Views for pull to refresh observe the state of a scroll view's pan, to know when the finger lets go.
+ (BOOL)automaticallyNotifiesObserversOfState { return NO; }
- (void)_apxTellState:(UIGestureRecognizerState)state {
  _state = _told;
  [self willChangeValueForKey:@"state"];
  _state = _told = state;
  [self didChangeValueForKey:@"state"];
}
- (void)_apxFire {
  for (UIGestureRecognizerTarget *t in [_targets copy]) {
    id object = t->_target;
    if (object) ((void (*)(id, SEL, id))objc_msgSend)(object, t->_action, self);
  }
}
- (UIGestureRecognizerState)state {
  return _state;
}
- (void)setState:(UIGestureRecognizerState)state {
  ApxGestureSetState(self, state);
}
- (id<UIGestureRecognizerDelegate>)delegate {
  return _delegate;
}
- (void)setDelegate:(id<UIGestureRecognizerDelegate>)delegate {
  _delegate = delegate;
}
- (BOOL)isEnabled {
  return _enabled;
}
- (void)setEnabled:(BOOL)on {
  if (_enabled == on) return;
  _enabled = on;
  if (!on) ApxGestureForget(self);  // ends a gesture under way as cancelled
}
- (UIView *)view {
  return _view;
}
- (BOOL)cancelsTouchesInView {
  return _cancels;
}
- (void)setCancelsTouchesInView:(BOOL)on {
  _cancels = on;
}
- (BOOL)delaysTouchesBegan {
  return _delaysBegan;
}
- (void)setDelaysTouchesBegan:(BOOL)on {
  _delaysBegan = on;
}
- (BOOL)delaysTouchesEnded {
  return _delaysEnded;
}
- (void)setDelaysTouchesEnded:(BOOL)on {
  _delaysEnded = on;
}
- (NSArray<NSNumber *> *)allowedTouchTypes {
  return _types;
}
- (void)setAllowedTouchTypes:(NSArray<NSNumber *> *)types {
  _types = [types copy];
}
- (NSArray<NSNumber *> *)allowedPressTypes {
  return _pressTypes ?: @[];
}
- (void)setAllowedPressTypes:(NSArray<NSNumber *> *)types {
  _pressTypes = [types copy];
}
- (BOOL)requiresExclusiveTouchType {
  return _exclusive;
}
- (void)setRequiresExclusiveTouchType:(BOOL)on {
  _exclusive = on;
}
- (NSString *)name {
  return _name;
}
- (void)setName:(NSString *)name {
  _name = [name copy];
}
- (UIKeyModifierFlags)modifierFlags {
  return 0;
}
- (UIEventButtonMask)buttonMask {
  return 0;
}
- (void)requireGestureRecognizerToFail:(UIGestureRecognizer *)other {
  if (!other) return;
  if (!_waitsFor) _waitsFor = [NSHashTable weakObjectsHashTable];
  [_waitsFor addObject:other];
}
- (NSUInteger)numberOfTouches {
  return _touches.count;
}
- (CGPoint)locationInView:(UIView *)view {
  return ApxFromScreen(_touches.count ? ApxTouchesCentre(_touches) : _lastAt, view);
}
- (CGPoint)locationOfTouch:(NSUInteger)index inView:(UIView *)view {
  if (index >= _touches.count) {
    if (index == 0) return [self locationInView:view];
    [NSException raise:NSInvalidArgumentException
                format:@"-[%@ locationOfTouch:inView:]: index (%lu) beyond bounds (%lu)", [self class],
                       (unsigned long)index, (unsigned long)_touches.count];
  }
  return [_touches[index] locationInView:view];
}
- (NSString *)description {
  static const char *const states[] = {"Possible", "Began", "Changed", "Ended", "Cancelled", "Failed"};
  return [NSString stringWithFormat:@"<%@: %p; state = %s; view = <%@ %p>>", [self class], self, states[_state % 6],
                                    [_view class], _view];
}

// ---- For subclasses ----
- (BOOL)_apxBetweenTouches {
  return NO;
}
- (void)reset {
}
- (void)ignoreTouch:(UITouch *)touch forEvent:(UIEvent *)event {
  [_touches removeObjectIdenticalTo:touch];
  [_seen removeObjectIdenticalTo:touch];
  [touch->_recognizers removeObjectIdenticalTo:self];
}
- (void)ignorePress:(UIPress *)press forEvent:(UIPressesEvent *)event {
}
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other {
  return YES;
}
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other {
  return YES;
}
- (BOOL)shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)other {
  return NO;
}
- (BOOL)shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
  return NO;
}
- (BOOL)shouldReceiveEvent:(UIEvent *)event {
  return YES;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
- (void)touchesEstimatedPropertiesUpdated:(NSSet<UITouch *> *)touches {
}
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
}
- (void)pressesChanged:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
}
@end

@implementation UIView (UIViewGestureRecognizers)
- (NSArray<UIGestureRecognizer *> *)gestureRecognizers {
  return _gestureRecognizers.count ? [_gestureRecognizers copy] : nil;
}
- (void)setGestureRecognizers:(NSArray<UIGestureRecognizer *> *)all {
  for (UIGestureRecognizer *g in [_gestureRecognizers copy]) [self removeGestureRecognizer:g];
  for (UIGestureRecognizer *g in all) [self addGestureRecognizer:g];
}
- (void)addGestureRecognizer:(UIGestureRecognizer *)g {
  if (!g || g->_view == self) return;
  if (g->_view) [g->_view removeGestureRecognizer:g];
  if (!_gestureRecognizers) _gestureRecognizers = [NSMutableArray array];
  [_gestureRecognizers addObject:g];
  g->_view = self;
}
- (void)removeGestureRecognizer:(UIGestureRecognizer *)g {
  if (!g || g->_view != self) return;
  UIGestureRecognizer *keep = g;
  ApxGestureForget(keep);
  [_gestureRecognizers removeObjectIdenticalTo:keep];
  keep->_view = nil;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  return YES;
}
@end

// ---- Taps ----
@implementation UITapGestureRecognizer {
  NSUInteger _done, _down;
  CGPoint _first;
  NSMutableDictionary<NSValue *, NSValue *> *_starts;
  ApxTouchTimer *_timer;
  UIEventButtonMask _mask;
}
@synthesize numberOfTapsRequired = _taps, numberOfTouchesRequired = _fingers, buttonMaskRequired = _mask;
- (instancetype)initWithTarget:(id)target action:(SEL)action {
  if ((self = [super initWithTarget:target action:action])) {
    _taps = _fingers = 1;
    _mask = UIEventButtonMaskPrimary;
  }
  return self;
}
- (void)dealloc {
  ApxTouchTimerStop(&_timer);
}
- (void)_apxFailAfter:(double)seconds {
  ApxTouchTimerStop(&_timer);
  __weak UITapGestureRecognizer *weak = self;
  _timer = ApxTouchTimerStart(seconds, ^{
    UITapGestureRecognizer *g = weak;
    if (!g) return;
    g->_timer = NULL;
    g.state = UIGestureRecognizerStateFailed;
  });
}
- (BOOL)_apxBetweenTouches {
  return _done > 0 && _timer;
}
- (NSUInteger)numberOfTouches {
  return _state == UIGestureRecognizerStateEnded ? _fingers : [super numberOfTouches];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count > _fingers) {
    self.state = UIGestureRecognizerStateFailed;
    return;
  }
  CGPoint at = ApxTouchesCentre(_touches);
  if (!_done && _touches.count == touches.count) {
    _first = at;
  } else if (_done && _touches.count == _fingers && hypot(at.x - _first.x, at.y - _first.y) > 45) {
    self.state = UIGestureRecognizerStateFailed;
    return;
  }
  _down = MAX(_down, _touches.count);
  [self _apxFailAfter:0.75];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  for (UITouch *t in touches) {
    if (hypot(t->_at.x - t->_downAt.x, t->_at.y - t->_downAt.y) > 45) {
      self.state = UIGestureRecognizerStateFailed;
      return;
    }
  }
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count > touches.count) return;  // the other fingers of the tap
  if (_down != _fingers) {
    self.state = UIGestureRecognizerStateFailed;
    return;
  }
  _down = 0;
  if (++_done >= _taps) {
    ApxTouchTimerStop(&_timer);
    self.state = UIGestureRecognizerStateEnded;
  } else {
    [self _apxFailAfter:0.35];
  }
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  self.state = UIGestureRecognizerStateFailed;
}
- (void)reset {
  [super reset];
  ApxTouchTimerStop(&_timer);
  _done = _down = 0;
}
// A tap does not stop a double tap on the same view from being recognised with the next one.
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other {
  if ([other isKindOfClass:[UITapGestureRecognizer class]]) {
    return ((UITapGestureRecognizer *)other)->_taps <= _taps;
  }
  return YES;
}
@end

// ---- Long press ----
@implementation UILongPressGestureRecognizer {
  NSUInteger _done;
  ApxTouchTimer *_timer;
}
@synthesize numberOfTapsRequired = _taps, numberOfTouchesRequired = _fingers, minimumPressDuration = _duration,
            allowableMovement = _movement;
- (instancetype)initWithTarget:(id)target action:(SEL)action {
  if ((self = [super initWithTarget:target action:action])) {
    _fingers = 1;
    _duration = 0.5;
    _movement = 10;
  }
  return self;
}
- (void)dealloc {
  ApxTouchTimerStop(&_timer);
}
- (void)_apxAfter:(double)seconds set:(UIGestureRecognizerState)state {
  ApxTouchTimerStop(&_timer);
  __weak UILongPressGestureRecognizer *weak = self;
  _timer = ApxTouchTimerStart(seconds, ^{
    UILongPressGestureRecognizer *g = weak;
    if (!g) return;
    g->_timer = NULL;
    g.state = state;
  });
}
- (BOOL)_apxBetweenTouches {
  return _done > 0 && _timer;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_state != UIGestureRecognizerStatePossible) return;
  if (_touches.count > _fingers) {
    self.state = UIGestureRecognizerStateFailed;
  } else if (_touches.count == _fingers) {
    if (_done < _taps) [self _apxAfter:0.75 set:UIGestureRecognizerStateFailed];
    else if (_duration <= 0) self.state = UIGestureRecognizerStateBegan;
    else [self _apxAfter:_duration set:UIGestureRecognizerStateBegan];
  }
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_state != UIGestureRecognizerStatePossible) {
    self.state = UIGestureRecognizerStateChanged;
    return;
  }
  for (UITouch *t in touches) {
    if (hypot(t->_at.x - t->_downAt.x, t->_at.y - t->_downAt.y) > _movement) {
      self.state = UIGestureRecognizerStateFailed;
      return;
    }
  }
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_state != UIGestureRecognizerStatePossible) {
    self.state = UIGestureRecognizerStateEnded;
  } else if (_done < _taps) {
    if (_touches.count > touches.count) return;
    _done++;
    [self _apxAfter:0.35 set:UIGestureRecognizerStateFailed];
  } else {
    self.state = UIGestureRecognizerStateFailed;
  }
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  self.state = UIGestureRecognizerStateCancelled;
}
- (void)reset {
  [super reset];
  ApxTouchTimerStop(&_timer);
  _done = 0;
}
@end

// ---- Movement ----
// The last tenth of a second of a point: its velocity, 0 when it was held still before the finger went up.
typedef struct { double at[8]; CGPoint p[8]; int n; } Trace;
static void traceAdd(Trace *t, double at, CGPoint p) {
  if (t->n == 8) {
    for (int i = 1; i < 8; i++) t->at[i - 1] = t->at[i], t->p[i - 1] = t->p[i];
    t->n--;
  }
  t->at[t->n] = at;
  t->p[t->n++] = p;
}
static CGPoint traceVelocity(const Trace *t, double now) {
  int first = 0;
  while (first < t->n && now - t->at[first] > 0.1) first++;
  if (first >= t->n) return CGPointZero;
  if (first > 0 && now - t->at[first - 1] < 0.12) first--;
  int last = t->n - 1;
  double dt = t->at[last] - t->at[first];
  if (dt < 0.001) return CGPointZero;
  return CGPointMake((t->p[last].x - t->p[first].x) / dt, (t->p[last].y - t->p[first].y) / dt);
}
// An app that starts the count again at each move, as with setTranslation:CGPointZero, still asks for the velocity when the
// finger leaves: the points so far count from the new start.
static void traceFrom(Trace *t, double times, CGPoint by) {
  for (int i = 0; i < t->n; i++) t->p[i] = CGPointMake(t->p[i].x * times + by.x, t->p[i].y * times + by.y);
}

@implementation UIPanGestureRecognizer {
  Trace _trace;
  // The centre jumps when a finger comes or goes: what was covered before is in _covered.
  CGPoint _covered, _from, _now;
}
@synthesize minimumNumberOfTouches = _least, maximumNumberOfTouches = _most, allowedScrollTypesMask = _scrollTypes;
- (instancetype)initWithTarget:(id)target action:(SEL)action {
  if ((self = [super initWithTarget:target action:action])) {
    _least = 1;
    _most = NSUIntegerMax;
  }
  return self;
}
- (void)_apxRebase:(NSArray<UITouch *> *)touches {
  _covered.x += _now.x - _from.x;
  _covered.y += _now.y - _from.y;
  _from = _now = ApxTouchesCentre(touches);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count > _most) {
    if (_state == UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateFailed;
    else self.state = UIGestureRecognizerStateEnded;
    return;
  }
  if (_touches.count == touches.count) {
    _from = _now = ApxTouchesCentre(_touches);
    _covered = CGPointZero;
    _trace.n = 0;
  } else {
    [self _apxRebase:_touches];
  }
  traceAdd(&_trace, event.timestamp, [self _apxTotal]);
}
- (CGPoint)_apxTotal {
  return CGPointMake(_covered.x + _now.x - _from.x, _covered.y + _now.y - _from.y);
}
- (BOOL)_apxFarEnough:(CGPoint)d {
  return hypot(d.x, d.y) >= 10;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  _now = ApxTouchesCentre(_touches);
  traceAdd(&_trace, event.timestamp, [self _apxTotal]);
  if (_state != UIGestureRecognizerStatePossible) {
    self.state = UIGestureRecognizerStateChanged;
  } else if (_touches.count >= _least && !_wanted && [self _apxFarEnough:[self _apxTotal]]) {
    self.state = UIGestureRecognizerStateBegan;
  }
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  NSMutableArray *left = [_touches mutableCopy];
  for (UITouch *t in touches) [left removeObjectIdenticalTo:t];
  // Lifting a finger often moves it a little first.
  _now = ApxTouchesCentre(_touches);
  if (left.count && left.count >= _least) {
    [self _apxRebase:left];
    return;
  }
  if (_state == UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateFailed;
  else self.state = UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  self.state = UIGestureRecognizerStateCancelled;
}
static CGPoint vectorIn(UIView *view, CGPoint d) {
  if (!view) return d;
  CGPoint a = ApxFromScreen(CGPointZero, view), b = ApxFromScreen(d, view);
  return CGPointMake(b.x - a.x, b.y - a.y);
}
static CGPoint vectorFrom(UIView *view, CGPoint d) {
  if (!view) return d;
  UIWindow *w = view.window ?: ApxMainWindow();
  CGPoint a = [view convertPoint:CGPointZero toView:w], b = [view convertPoint:d toView:w];
  return CGPointMake(b.x - a.x, b.y - a.y);
}
- (CGPoint)translationInView:(UIView *)view {
  return vectorIn(view, [self _apxTotal]);
}
- (void)setTranslation:(CGPoint)translation inView:(UIView *)view {
  CGPoint was = [self _apxTotal];
  _covered = vectorFrom(view, translation);
  _from = _now;
  traceFrom(&_trace, 1, CGPointMake(_covered.x - was.x, _covered.y - was.y));
}
- (CGPoint)velocityInView:(UIView *)view {
  return vectorIn(view, traceVelocity(&_trace, ApxTouchNow()));
}
@end

@implementation UIScreenEdgePanGestureRecognizer {
  UIRectEdge _edges;
}
@synthesize edges = _edges;
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesBegan:touches withEvent:event];
  if (_state != UIGestureRecognizerStatePossible) return;
  CGPoint p = ApxTouchesCentre(_touches);
  CGSize s = [UIScreen mainScreen].bounds.size;
  const double near = 20;
  BOOL at = ((_edges & UIRectEdgeLeft) && p.x <= near) || ((_edges & UIRectEdgeRight) && p.x >= s.width - near) ||
            ((_edges & UIRectEdgeTop) && p.y <= near) || ((_edges & UIRectEdgeBottom) && p.y >= s.height - near);
  if (!at) self.state = UIGestureRecognizerStateFailed;
}
- (BOOL)_apxFarEnough:(CGPoint)d {
  BOOL sideways = (_edges & (UIRectEdgeLeft | UIRectEdgeRight)) != 0;
  return fabs(sideways ? d.x : d.y) >= 10;
}
@end

// ---- Swipes ----
@implementation UISwipeGestureRecognizer {
  double _began;
}
@synthesize direction = _direction, numberOfTouchesRequired = _fingers;
- (instancetype)initWithTarget:(id)target action:(SEL)action {
  if ((self = [super initWithTarget:target action:action])) {
    _direction = UISwipeGestureRecognizerDirectionRight;
    _fingers = 1;
  }
  return self;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count > _fingers) self.state = UIGestureRecognizerStateFailed;
  else if (_touches.count == touches.count) _began = event.timestamp;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (event.timestamp - _began > 0.5) {
    self.state = UIGestureRecognizerStateFailed;
    return;
  }
  if (_touches.count < _fingers) return;
  double x = 0, y = 0;
  for (UITouch *t in _touches) x += t->_at.x - t->_downAt.x, y += t->_at.y - t->_downAt.y;
  x /= _touches.count;
  y /= _touches.count;
  BOOL across = fabs(x) >= fabs(y);
  double along = across ? fabs(x) : fabs(y), aside = across ? fabs(y) : fabs(x);
  if (along < 50) return;
  UISwipeGestureRecognizerDirection d =
      across ? (x > 0 ? UISwipeGestureRecognizerDirectionRight : UISwipeGestureRecognizerDirectionLeft)
             : (y > 0 ? UISwipeGestureRecognizerDirectionDown : UISwipeGestureRecognizerDirectionUp);
  self.state = (d & _direction) && aside < along * 0.7 ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  self.state = UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  self.state = UIGestureRecognizerStateFailed;
}
@end

// ---- Two fingers ----
static double distanceOf(NSArray<UITouch *> *t) { return hypot(t[1]->_at.x - t[0]->_at.x, t[1]->_at.y - t[0]->_at.y); }
static double angleOf(NSArray<UITouch *> *t) { return atan2(t[1]->_at.y - t[0]->_at.y, t[1]->_at.x - t[0]->_at.x); }

@implementation UIPinchGestureRecognizer {
  double _start, _base, _scale;
  Trace _trace;
}
- (instancetype)initWithTarget:(id)target action:(SEL)action {
  if ((self = [super initWithTarget:target action:action])) _scale = _base = 1;
  return self;
}
- (CGFloat)scale {
  return _scale;
}
- (void)setScale:(CGFloat)scale {
  traceFrom(&_trace, _scale > 0 ? scale / _scale : 1, CGPointZero);
  _scale = _base = scale;
  if (_touches.count >= 2) _start = distanceOf(_touches);
}
- (CGFloat)velocity {
  return traceVelocity(&_trace, ApxTouchNow()).x;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count < 2) return;
  if (_touches.count > 2) {
    [self ignoreTouch:touches.anyObject forEvent:event];
    return;
  }
  _start = fmax(1, distanceOf(_touches));
  _base = _scale;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count < 2) return;
  double d = distanceOf(_touches);
  if (_state == UIGestureRecognizerStatePossible) {
    if (_wanted || fabs(d - _start) < 8) return;
    _trace.n = 0;
    _scale = _base * d / _start;
    self.state = UIGestureRecognizerStateBegan;
  } else {
    _scale = _base * d / _start;
    self.state = UIGestureRecognizerStateChanged;
  }
  traceAdd(&_trace, event.timestamp, CGPointMake(_scale, 0));
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_state != UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateEnded;
  else if (_touches.count <= touches.count) self.state = UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  self.state = UIGestureRecognizerStateCancelled;
}
- (void)reset {
  [super reset];
  _scale = _base = 1;
  _trace.n = 0;
}
@end

@implementation UIRotationGestureRecognizer {
  double _last, _rotation;
  Trace _trace;
}
- (CGFloat)rotation {
  return _rotation;
}
- (void)setRotation:(CGFloat)rotation {
  traceFrom(&_trace, 1, CGPointMake(rotation - _rotation, 0));
  _rotation = rotation;
}
- (CGFloat)velocity {
  return traceVelocity(&_trace, ApxTouchNow()).x;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count < 2) return;
  if (_touches.count > 2) [self ignoreTouch:touches.anyObject forEvent:event];
  else _last = angleOf(_touches);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touches.count < 2) return;
  double a = angleOf(_touches), turn = remainder(a - _last, 2 * M_PI);
  _last = a;
  _rotation += turn;
  if (_state != UIGestureRecognizerStatePossible) {
    self.state = UIGestureRecognizerStateChanged;
  } else if (!_wanted && fabs(_rotation) * distanceOf(_touches) / 2 > 8) {
    self.state = UIGestureRecognizerStateBegan;
  }
  traceAdd(&_trace, event.timestamp, CGPointMake(_rotation, 0));
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_state != UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateEnded;
  else if (_touches.count <= touches.count) self.state = UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  self.state = UIGestureRecognizerStateCancelled;
}
- (void)reset {
  [super reset];
  _rotation = 0;
  _trace.n = 0;
}
@end

@implementation UIHoverGestureRecognizer  // no pointer hovers over a touch screen
@end
