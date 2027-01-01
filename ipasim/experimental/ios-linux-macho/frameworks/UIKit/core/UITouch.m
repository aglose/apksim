// Touches: from a finger's movement to the recognizers and the views. A window gives each change to the recognizers
// first; what they do not take or hold back goes to the view that was hit.
#import "UIKitCore_Private.h"
#include <math.h>
#include <stdlib.h>

static NSMutableArray<UITouch *> *gTouches;  // on the screen, or lifted with something the view was not told yet
static NSMutableArray<UIGestureRecognizer *> *gActive;  // recognizers of those touches, deepest view first
static NSMutableArray *gActions;                        // [recognizer, state]
static UIEvent *gEvent;
static int gDelivering;

// ---- Clock and timers ----
struct ApxTouchTimer { ApxTouchTimer *next; double due; void *block; ApxTimer *timer; };
static ApxTouchTimer *gTimers;
static double gLag, gScriptNow;
static BOOL gScript;

double ApxTouchNow(void) { return gScript ? gScriptNow : apx_now() - gLag; }
static void unlinkTimer(ApxTouchTimer *t) {
  for (ApxTouchTimer **p = &gTimers; *p; p = &(*p)->next) {
    if (*p != t) continue;
    *p = t->next;
    break;
  }
  if (t->timer) apx_timer_stop(t->timer);
  t->timer = NULL;
}
static void fire(ApxTouchTimer *t) {
  unlinkTimer(t);
  void (^block)(void) = (__bridge_transfer id)t->block;
  t->block = NULL;  // its owner sees that and frees nothing
  @autoreleasepool {
    block();
  }
  free(t);
}
static void timerDue(void *ctx) {
  ApxTouchTimer *t = ctx;
  t->timer = NULL;  // a one-shot is over by itself
  if (gScript) return;  // the script gets to it
  double left = t->due - ApxTouchNow();
  if (left > 0.001) t->timer = apx_timer_start(apx_now() + left, 0, timerDue, t);
  else fire(t);
}
ApxTouchTimer *ApxTouchTimerStart(double delay, void (^block)(void)) {
  ApxTouchTimer *t = calloc(1, sizeof *t);
  t->due = ApxTouchNow() + delay;
  t->block = (__bridge_retained void *)[block copy];
  t->next = gTimers;
  gTimers = t;
  t->timer = apx_timer_start(apx_now() + delay, 0, timerDue, t);
  return t;
}
void ApxTouchTimerStop(ApxTouchTimer **timer) {
  ApxTouchTimer *t = *timer;
  *timer = NULL;
  if (!t || !t->block) return;
  unlinkTimer(t);
  CFRelease(t->block);
  free(t);
}
void ApxTouchScript(double advance) {
  if (advance < 0) {
    if (!gScript) return;
    gLag = apx_now() - gScriptNow;
    gScript = NO;
    for (ApxTouchTimer *t = gTimers; t; t = t->next) {
      if (t->timer) apx_timer_stop(t->timer);
      t->timer = apx_timer_start(t->due + gLag, 0, timerDue, t);
    }
    return;
  }
  if (!gScript) gScriptNow = ApxTouchNow();
  gScript = YES;
  double until = gScriptNow + advance;
  for (;;) {
    ApxTouchTimer *first = NULL;
    for (ApxTouchTimer *t = gTimers; t; t = t->next) {
      if (t->due <= until && (!first || t->due < first->due)) first = t;
    }
    if (!first) break;
    gScriptNow = fmax(gScriptNow, first->due);
    fire(first);
  }
  gScriptNow = until;
}

// ---- Places ----
// Points of a window that lies at its frame's origin; views are transformed below it.
CGPoint ApxFromScreen(CGPoint p, UIView *view) {
  UIWindow *w = [view isKindOfClass:[UIWindow class]] ? (UIWindow *)view : view ? view->_window : ApxMainWindow();
  if (w) p = [((UIView *)w)->_layer convertPoint:p fromLayer:nil];
  return view && view != w ? [view convertPoint:p fromView:w] : p;
}
CGPoint ApxTouchesCentre(NSArray<UITouch *> *touches) {
  double x = 0, y = 0;
  NSUInteger n = touches.count;
  for (UITouch *t in touches) x += t->_at.x, y += t->_at.y;
  return n ? CGPointMake(x / n, y / n) : CGPointZero;
}
UIScrollView *ApxScrollViewAround(UIView *view) {
  for (UIView *v = view ? view->_superview : nil; v; v = v->_superview) {
    if ([v isKindOfClass:[UIScrollView class]]) return (UIScrollView *)v;
  }
  return nil;
}

@implementation UITouch
- (NSTimeInterval)timestamp {
  return _time;
}
- (UITouchPhase)phase {
  return _phase;
}
- (NSUInteger)tapCount {
  return _taps;
}
- (UITouchType)type {
  return UITouchTypeDirect;
}
- (CGFloat)majorRadius {
  return 20;
}
- (CGFloat)majorRadiusTolerance {
  return 5;
}
- (UIWindow *)window {
  return _window;
}
- (UIView *)view {
  return _view;
}
- (NSArray<UIGestureRecognizer *> *)gestureRecognizers {
  return [_recognizers copy] ?: @[];
}
- (CGPoint)locationInView:(UIView *)view {
  return ApxFromScreen(_at, view ?: _window);
}
- (CGPoint)previousLocationInView:(UIView *)view {
  return ApxFromScreen(_before, view ?: _window);
}
- (CGPoint)preciseLocationInView:(UIView *)view {
  return [self locationInView:view];
}
- (CGPoint)precisePreviousLocationInView:(UIView *)view {
  return [self previousLocationInView:view];
}
- (CGFloat)force {
  return 0;  // no 3D Touch
}
- (CGFloat)maximumPossibleForce {
  return 0;
}
- (CGFloat)azimuthAngleInView:(UIView *)view {
  return 0;
}
- (CGVector)azimuthUnitVectorInView:(UIView *)view {
  return CGVectorMake(1, 0);
}
- (CGFloat)altitudeAngle {
  return M_PI_2;
}
- (NSNumber *)estimationUpdateIndex {
  return nil;
}
- (UITouchProperties)estimatedProperties {
  return 0;
}
- (UITouchProperties)estimatedPropertiesExpectingUpdates {
  return 0;
}
- (NSString *)description {
  static const char *const phases[] = {"Began", "Moved", "Stationary", "Ended", "Cancelled"};
  CGPoint p = [self locationInView:nil];
  return [NSString
      stringWithFormat:@"<UITouch: %p> phase: %s tap count: %ld window: %p view: %p location in window: {%g, %g}", self,
                       phases[MIN((int)_phase, 4)], (long)_taps, _window, _view, p.x, p.y];
}
@end

@implementation UIEvent
- (instancetype)init {
  if ((self = [super init])) {
    _touches = [NSMutableSet set];
    _time = apx_now();
  }
  return self;
}
- (UIEventType)type {
  return _type;
}
- (UIEventSubtype)subtype {
  return _subtype;
}
- (NSTimeInterval)timestamp {
  return _time;
}
- (UIKeyModifierFlags)modifierFlags {
  return 0;
}
- (UIEventButtonMask)buttonMask {
  return 0;
}
- (NSSet<UITouch *> *)allTouches {
  return [_touches copy];
}
- (NSSet<UITouch *> *)touchesForWindow:(UIWindow *)window {
  return [_touches objectsPassingTest:^BOOL(UITouch *t, BOOL *stop) { return t->_window == window; }];
}
- (NSSet<UITouch *> *)touchesForView:(UIView *)view {
  return [_touches objectsPassingTest:^BOOL(UITouch *t, BOOL *stop) { return t->_view == view; }];
}
- (NSSet<UITouch *> *)touchesForGestureRecognizer:(UIGestureRecognizer *)g {
  return [_touches objectsPassingTest:^BOOL(UITouch *t, BOOL *stop) {
    return [t->_recognizers indexOfObjectIdenticalTo:g] != NSNotFound;
  }];
}
- (NSArray<UITouch *> *)coalescedTouchesForTouch:(UITouch *)touch {
  return touch ? @[ touch ] : nil;
}
- (NSArray<UITouch *> *)predictedTouchesForTouch:(UITouch *)touch {
  return @[];
}
@end

@implementation UIPress
@synthesize timestamp = _time, phase = _phase, type = _type, window = _window, responder = _responder, key = _key;
- (NSArray<UIGestureRecognizer *> *)gestureRecognizers {
  return @[];
}
- (CGFloat)force {
  return _phase == UIPressPhaseEnded ? 0 : 1;
}
@end
@implementation UIPressesEvent
@synthesize allPresses = _presses;
- (NSSet<UIPress *> *)pressesForGestureRecognizer:(UIGestureRecognizer *)gesture {
  return [NSSet set];
}
- (void)_apxTake { _taken = YES; }
@end

// ---- To the views ----
static BOOL undecided(UIGestureRecognizer *g) {
  return g->_state == UIGestureRecognizerStatePossible && (g->_wanted || g->_touches.count || [g _apxBetweenTouches]);
}
// A recognizer of the app's own kind says itself when it has failed: with no finger down it may wait for another stroke
// of a figure, or the second tap. Recognizers of its touches that need it to fail wait for that. Views are not kept
// waiting, and nor is `settle`, because many of these recognizers only watch the touches and never decide.
static BOOL decidesItself(UIGestureRecognizer *g) {
  if ([g isMemberOfClass:[UIGestureRecognizer class]]) return NO;
  Class kinds[] = {[UITapGestureRecognizer class],   [UILongPressGestureRecognizer class],
                   [UIPanGestureRecognizer class],   [UISwipeGestureRecognizer class],
                   [UIPinchGestureRecognizer class], [UIRotationGestureRecognizer class],
                   [UIHoverGestureRecognizer class]};
  for (size_t i = 0; i < sizeof kinds / sizeof *kinds; i++) {
    if ([g isKindOfClass:kinds[i]]) return NO;
  }
  return YES;
}
// Whether the view has to wait for what its touch is told next.
static BOOL blocked(UITouch *t, UITouchPhase phase) {
  if (phase == UITouchPhaseBegan) {
    if (t->_delayUntil > ApxTouchNow() && !t->_over) return YES;
    for (UIGestureRecognizer *g in t->_recognizers) {
      if (g->_delaysBegan && undecided(g)) return YES;
    }
  } else if (phase == UITouchPhaseEnded) {
    for (UIGestureRecognizer *g in t->_recognizers) {
      if (g->_delaysEnded && undecided(g)) return YES;
    }
  }
  return NO;
}
static void tellView(UIView *view, UITouchPhase phase, NSSet *touches) {
  UITouchPhase before[16];
  CGPoint at[16];
  int n = 0;
  for (UITouch *t in touches) {
    if (n < 16) before[n] = t->_phase, at[n++] = t->_at;
    t->_phase = phase;
    // A start that was held back is told where the finger went down; a move tells where it is now.
    if (phase == UITouchPhaseBegan) t->_at = t->_before = t->_downAt;
  }
  switch (phase) {
    case UITouchPhaseBegan: [view touchesBegan:touches withEvent:gEvent]; break;
    case UITouchPhaseMoved: [view touchesMoved:touches withEvent:gEvent]; break;
    case UITouchPhaseEnded: [view touchesEnded:touches withEvent:gEvent]; break;
    default: [view touchesCancelled:touches withEvent:gEvent];
  }
  n = 0;
  for (UITouch *t in touches) {
    if (n < 16) t->_phase = before[n], t->_at = at[n], n++;
  }
}
static void flushViews(void) {
  for (int round = 0; round < 8; round++) {
    BOOL any = NO;
    for (UITouch *t in [gTouches copy]) {
      if (!t->_queue.count) continue;
      UITouchPhase phase = (UITouchPhase)t->_queue[0].integerValue;
      if (blocked(t, phase)) continue;
      UIView *view = t->_view;
      if (phase == UITouchPhaseBegan) {
        UIScrollView *s = ApxScrollViewAround(view);
        if (s && ![s touchesShouldBegin:[NSSet setWithObject:t] withEvent:gEvent inContentView:view]) {
          t->_view = view = s;
        }
      }
      // Touches of one view at the same stage are told together.
      NSMutableSet *same = [NSMutableSet set];
      for (UITouch *u in gTouches) {
        if (u->_view != view || !u->_queue.count || u->_queue[0].integerValue != phase || blocked(u, phase)) continue;
        [same addObject:u];
        [u->_queue removeObjectAtIndex:0];
        if (phase == UITouchPhaseBegan) u->_beganSent = YES;
        if (phase >= UITouchPhaseEnded) u->_viewDone = YES;
      }
      any = YES;
      tellView(view, phase, same);
    }
    if (!any) break;
  }
  for (UITouch *t in [gTouches copy]) {
    if (t->_over && !t->_queue.count) {
      ApxTouchTimerStop(&t->_delayTimer);
      [gTouches removeObjectIdenticalTo:t];
    }
  }
}
// A recognizer took the touches: the view is told that they are gone, or never hears of them.
static void takeFromViews(NSArray<UITouch *> *touches) {
  NSMutableArray *told = [NSMutableArray array];
  for (UITouch *t in touches) {
    if (t->_viewDone) continue;
    t->_viewDone = YES;
    [t->_queue removeAllObjects];
    if (t->_beganSent) [told addObject:t];
  }
  while (told.count) {
    UIView *view = ((UITouch *)told[0])->_view;
    NSMutableSet *same = [NSMutableSet set];
    for (UITouch *t in [told copy]) {
      if (t->_view != view) continue;
      [same addObject:t];
      [told removeObjectIdenticalTo:t];
    }
    tellView(view, UITouchPhaseCancelled, same);
  }
}

// ---- Recognizers: who may recognise ----
static BOOL share(UIGestureRecognizer *a, UIGestureRecognizer *b) {
  for (UITouch *t in a->_seen) {
    if ([b->_seen indexOfObjectIdenticalTo:t] != NSNotFound) return YES;
  }
  return NO;
}
BOOL ApxGoTogether(UIGestureRecognizer *a, UIGestureRecognizer *b) {
  id<UIGestureRecognizerDelegate> d = a->_delegate, e = b->_delegate;
  SEL s = @selector(gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:);
  return ([d respondsToSelector:s] && [d gestureRecognizer:a shouldRecognizeSimultaneouslyWithGestureRecognizer:b]) ||
         ([e respondsToSelector:s] && [e gestureRecognizer:b shouldRecognizeSimultaneouslyWithGestureRecognizer:a]);
}
static BOOL prevents(UIGestureRecognizer *a, UIGestureRecognizer *b) {
  return [a canPreventGestureRecognizer:b] && [b canBePreventedByGestureRecognizer:a] && !ApxGoTogether(a, b);
}
static BOOL mayBegin(UIGestureRecognizer *g) {
  UITouch *t = g->_seen.firstObject;
  for (UIView *v = t ? t->_view : g->_view; v; v = v->_superview) {
    if (![v gestureRecognizerShouldBegin:g]) return NO;
    if (v == g->_view) break;
  }
  id<UIGestureRecognizerDelegate> d = g->_delegate;
  if ((id)d == g->_view) return YES;  // a scroll view is the delegate of its own recognizers
  return ![d respondsToSelector:@selector(gestureRecognizerShouldBegin:)] || [d gestureRecognizerShouldBegin:g];
}
static BOOL mustWait(UIGestureRecognizer *g, UIGestureRecognizer *o) {
  if ([g->_waitsFor containsObject:o]) return YES;
  if (!share(g, o)) return NO;
  if ([g shouldRequireFailureOfGestureRecognizer:o] || [o shouldBeRequiredToFailByGestureRecognizer:g]) return YES;
  id<UIGestureRecognizerDelegate> d = g->_delegate, e = o->_delegate;
  return ([d respondsToSelector:@selector(gestureRecognizer:shouldRequireFailureOfGestureRecognizer:)] &&
          [d gestureRecognizer:g shouldRequireFailureOfGestureRecognizer:o]) ||
         ([e respondsToSelector:@selector(gestureRecognizer:shouldBeRequiredToFailByGestureRecognizer:)] &&
          [e gestureRecognizer:o shouldBeRequiredToFailByGestureRecognizer:g]);
}
// Whether `o`, one of the app's own kind, still has to decide about a touch of `g`'s. If it waits since another touch,
// `g` has nothing to wait for. Two that both wait with no finger down have let go of their touches (forgetOldTouches),
// which were the same if they belong to one view.
static BOOL stillDecides(UIGestureRecognizer *o, UIGestureRecognizer *g) {
  return o->_state == UIGestureRecognizerStatePossible && decidesItself(o) &&
         (share(g, o) || (!g->_seen.count && g->_view == o->_view));
}
static void fail(UIGestureRecognizer *g) {
  g->_wanted = 0;
  g->_state = UIGestureRecognizerStateFailed;
}
static void queueAction(UIGestureRecognizer *g) {
  if (!gActions) gActions = [NSMutableArray array];
  [gActions addObject:@[ g, @(g->_state) ]];
}
static void tryRecognise(UIGestureRecognizer *g) {
  if (!g->_asked) {
    g->_asked = YES;
    if (!mayBegin(g)) {
      fail(g);
      return;
    }
  }
  NSArray<UIGestureRecognizer *> *all = [gActive copy];
  for (UIGestureRecognizer *o in all) {
    if (o == g || !o->_recognised) continue;
    if ([g->_waitsFor containsObject:o] || (share(g, o) && prevents(o, g))) {
      fail(g);
      return;
    }
  }
  for (UIGestureRecognizer *o in all) {
    BOOL open = undecided(o) || stillDecides(o, g);
    if (o != g && open && mustWait(g, o) && ![o->_waitsFor containsObject:g]) return;
  }
  g->_state = g->_wanted;
  g->_wanted = 0;
  g->_recognised = YES;
  for (UIGestureRecognizer *o in all) {
    if (o != g && o->_state == UIGestureRecognizerStatePossible && share(g, o) && prevents(g, o)) fail(o);
  }
  if (g->_cancels) takeFromViews(g->_seen);
  queueAction(g);
}
// The one way a recognizer changes its state.
static void change(UIGestureRecognizer *g, UIGestureRecognizerState to) {
  UIGestureRecognizerState now = g->_state;
  if (to == UIGestureRecognizerStatePossible) {
    g->_state = to;
    return;
  }
  if (now == UIGestureRecognizerStatePossible) {
    if (to == UIGestureRecognizerStateFailed || to == UIGestureRecognizerStateCancelled) {
      fail(g);
    } else if (g->_wanted) {  // it began, but others are not decided
      if (g->_wanted == UIGestureRecognizerStateBegan && to == UIGestureRecognizerStateEnded) fail(g);
    } else {
      g->_wanted = to == UIGestureRecognizerStateChanged ? UIGestureRecognizerStateBegan : to;
      tryRecognise(g);
    }
  } else if (now == UIGestureRecognizerStateBegan || now == UIGestureRecognizerStateChanged) {
    g->_state = to == UIGestureRecognizerStateFailed  ? UIGestureRecognizerStateCancelled
                : to == UIGestureRecognizerStateBegan ? UIGestureRecognizerStateChanged
                                                      : to;
    queueAction(g);
  }
  if (!gDelivering) ApxGesturesProcess();
}

static void leave(UIGestureRecognizer *g) {
  for (UITouch *t in g->_seen) [t->_recognizers removeObjectIdenticalTo:g];
  [g->_seen removeAllObjects];
  [g->_touches removeAllObjects];
  [gActive removeObjectIdenticalTo:g];
  g->_state = g->_told = UIGestureRecognizerStatePossible;
  g->_wanted = 0;
  g->_asked = g->_recognised = NO;
}
// A recognizer that waits, perhaps without an end, does not keep the touches that are over, and with them their views.
// It still needs those that another one has to decide about.
static void forgetOldTouches(void) {
  for (UIGestureRecognizer *g in [gActive copy]) {
    if (g->_touches.count || g->_wanted || g->_state != UIGestureRecognizerStatePossible || !decidesItself(g)) continue;
    if (!g->_view) {
      leave(g);
      [g reset];
      continue;
    }
    for (UITouch *t in [g->_seen copy]) {
      BOOL needed = [gTouches indexOfObjectIdenticalTo:t] != NSNotFound;
      for (UIGestureRecognizer *o in t->_recognizers) needed |= o != g && undecided(o);
      if (needed) continue;
      [t->_recognizers removeObjectIdenticalTo:g];
      [g->_seen removeObjectIdenticalTo:t];
    }
  }
}
void ApxGesturesProcess(void) {
  if (gDelivering) return;
  gDelivering++;
  for (int round = 0; round < 32; round++) {
    BOOL changed = NO;
    for (UIGestureRecognizer *g in [gActive copy]) {
      if (g->_state != UIGestureRecognizerStatePossible) continue;
      if (g->_wanted) {
        tryRecognise(g);
        changed |= !g->_wanted;
      } else if (!g->_touches.count && ![g _apxBetweenTouches] && !decidesItself(g)) {
        fail(g);
        changed = YES;
      }
    }
    NSArray *actions = gActions;
    gActions = nil;
    for (NSArray *a in actions) {
      UIGestureRecognizer *g = a[0];
      UIGestureRecognizerState after = g->_state;
      [g _apxTellState:[a[1] integerValue]];
      [g _apxFire];
      if (g->_state == [a[1] integerValue]) g->_state = after;
      changed = YES;
    }
    if (!changed && !gActions.count) break;
  }
  for (UIGestureRecognizer *g in [gActive copy]) {
    if (g->_touches.count || g->_state == UIGestureRecognizerStatePossible) continue;
    if (g->_state == UIGestureRecognizerStateBegan || g->_state == UIGestureRecognizerStateChanged) continue;
    leave(g);
    [g reset];
  }
  gDelivering--;
  flushViews();
  forgetOldTouches();
}
void ApxGestureForget(UIGestureRecognizer *g) {
  if ([gActive indexOfObjectIdenticalTo:g] == NSNotFound) return;
  if (g->_state == UIGestureRecognizerStateBegan || g->_state == UIGestureRecognizerStateChanged) {
    [g _apxTellState:UIGestureRecognizerStateCancelled];
    [g _apxFire];
  }
  leave(g);
  [g reset];
  if (!gDelivering) ApxGesturesProcess();
}
int ApxGesturesPending(void) {
  for (UIGestureRecognizer *g in gActive) {
    if (undecided(g)) return 1;
  }
  return gTouches.count > 0;
}

// ---- A window's part of an event ----
static void findRecognizers(UITouch *t) {
  t->_recognizers = [NSMutableArray array];
  for (UIView *v = t->_view; v; v = v->_superview) {
    for (UIGestureRecognizer *g in v->_gestureRecognizers.reverseObjectEnumerator.allObjects) {
      if (!g->_enabled || g->_state != UIGestureRecognizerStatePossible || g->_wanted) {
        if (!(g->_enabled &&
              (g->_state == UIGestureRecognizerStateBegan || g->_state == UIGestureRecognizerStateChanged))) {
          continue;
        }
      }
      if (![g->_types containsObject:@(UITouchTypeDirect)]) continue;
      id<UIGestureRecognizerDelegate> d = g->_delegate;
      if (![g shouldReceiveEvent:gEvent]) continue;
      if ([d respondsToSelector:@selector(gestureRecognizer:shouldReceiveEvent:)] &&
          ![d gestureRecognizer:g shouldReceiveEvent:gEvent]) {
        continue;
      }
      if ([d respondsToSelector:@selector(gestureRecognizer:shouldReceiveTouch:)] &&
          ![d gestureRecognizer:g shouldReceiveTouch:t]) {
        continue;
      }
      [t->_recognizers addObject:g];
      [g->_touches addObject:t];
      [g->_seen addObject:t];
      if (!gActive) gActive = [NSMutableArray array];
      [gActive removeObjectIdenticalTo:g];  // one that is there since an earlier touch comes after deeper ones too
      [gActive addObject:g];
    }
  }
}
static void toRecognizer(UIGestureRecognizer *g, NSArray<UITouch *> *touches) {
  NSMutableSet *sets[5] = {nil};
  for (UITouch *t in touches) {
    if ([g->_touches indexOfObjectIdenticalTo:t] == NSNotFound) continue;
    int p = (int)t->_phase;
    if (!sets[p]) sets[p] = [NSMutableSet set];
    [sets[p] addObject:t];
  }
  g->_lastAt = ApxTouchesCentre(g->_touches);
  for (int p = 0; p < 5; p++) {
    if (!sets[p]) continue;
    UIGestureRecognizerState s = g->_state;
    if (s == UIGestureRecognizerStateFailed || s == UIGestureRecognizerStateEnded ||
        s == UIGestureRecognizerStateCancelled) {
      break;
    }
    switch (p) {
      case UITouchPhaseBegan: [g touchesBegan:sets[p] withEvent:gEvent]; break;
      case UITouchPhaseMoved: [g touchesMoved:sets[p] withEvent:gEvent]; break;
      case UITouchPhaseEnded: [g touchesEnded:sets[p] withEvent:gEvent]; break;
      case UITouchPhaseCancelled: [g touchesCancelled:sets[p] withEvent:gEvent]; break;
    }
  }
}
void ApxWindowDeliver(UIWindow *window, UIEvent *event) {
  if (event != gEvent) return;
  NSMutableArray<UITouch *> *now = [NSMutableArray array];
  for (UITouch *t in gTouches) {
    if (t->_window == window && !t->_over && t->_phase != UITouchPhaseStationary) [now addObject:t];
  }
  if (!now.count) return;
  gDelivering++;
  for (UITouch *t in now) {
    if (t->_phase == UITouchPhaseBegan) findRecognizers(t);
  }
  for (UIGestureRecognizer *g in [gActive copy]) toRecognizer(g, now);
  for (UITouch *t in now) {
    if (t->_phase != UITouchPhaseEnded && t->_phase != UITouchPhaseCancelled) continue;
    t->_over = YES;
    for (UIGestureRecognizer *g in t->_recognizers) [g->_touches removeObjectIdenticalTo:t];
  }
  // What views are told waits in a queue: recognizers may take the touch or hold it back.
  for (UITouch *t in now) {
    if (t->_viewDone) continue;
    NSNumber *phase = @(t->_phase);
    if (t->_phase == UITouchPhaseMoved && [t->_queue.lastObject isEqual:phase]) continue;
    if (t->_phase == UITouchPhaseCancelled) {
      if (!t->_beganSent) t->_viewDone = YES;
      [t->_queue removeAllObjects];
      if (t->_viewDone) continue;
    }
    [t->_queue addObject:phase];
  }
  gDelivering--;
  ApxGesturesProcess();
}

// ---- From fingers to touches ----
static UITouch *gLastTap;  // for tapCount
static UIWindow *windowAt(CGPoint p, UIView *__strong *view) {
  for (UIWindow *w in [ApxWindows.reverseObjectEnumerator allObjects]) {
    UIView *hit = [w hitTest:ApxFromScreen(p, w) withEvent:gEvent];
    if (!hit) continue;
    *view = hit;
    return w;
  }
  return nil;
}
static UITouch *touchFor(int finger) {
  for (UITouch *t in gTouches) {
    if (t->_finger == finger && !t->_over) return t;
  }
  return nil;
}
static UITouch *begin(const ApxFinger *f, double now) {
  UIView *view = nil;
  UIWindow *w = windowAt(f->at, &view);
  if (!w) return nil;
  BOOL told = YES;
  for (UITouch *o in gTouches) {
    if (o->_over || o->_viewDone) continue;
    // A view gets one finger unless it asks for more; an exclusive one has the window to itself.
    if (o->_view == view && !view.multipleTouchEnabled) told = NO;
    if (o->_view != view && (view.exclusiveTouch || (o->_view.exclusiveTouch && o->_window == w))) return nil;
  }
  UITouch *t = [UITouch new];
  t->_finger = f->id;
  t->_at = t->_before = t->_downAt = f->at;
  t->_time = t->_downTime = now;
  t->_phase = UITouchPhaseBegan;
  t->_window = w;
  t->_view = view;
  t->_queue = [NSMutableArray array];
  t->_viewDone = !told;
  UITouch *l = gLastTap;
  BOOL again = l && now - l->_time < 0.35 && hypot(l->_at.x - f->at.x, l->_at.y - f->at.y) < 45;
  t->_taps = again ? l->_taps + 1 : 1;
  UIScrollView *s = ApxScrollViewAround(view);
  while (s && !s.scrollEnabled) s = ApxScrollViewAround(s);
  if (s && s.delaysContentTouches) {
    t->_delayUntil = now + 0.15;
    __unsafe_unretained UITouch *weak = t;  // the timer stops when the touch goes
    t->_delayTimer = ApxTouchTimerStart(0.15, ^{
      weak->_delayTimer = NULL;
      weak->_delayUntil = 0;
      flushViews();
    });
  }
  return t;
}
void ApxTouchesSend(const ApxFinger *fingers, int count) {
  // A finger comes long after what a timer has just changed is on the screen. A busy main thread may have both in one turn.
  ApxCACommitPending();
  UIApplication *app = [UIApplication sharedApplication];
  BOOL ignoring = app.ignoringInteractionEvents;
  double now = ApxTouchNow();
  if (!gTouches) gTouches = [NSMutableArray array];
  if (!gEvent) gEvent = [UIEvent new];
  if (!ApxTouchesDown()) gEvent = [UIEvent new];
  gEvent->_time = now;
  BOOL any = NO;
  for (UITouch *t in gTouches) {
    if (!t->_over) t->_phase = UITouchPhaseStationary;
  }
  for (int i = 0; i < count; i++) {
    const ApxFinger *f = &fingers[i];
    UITouch *t = touchFor(f->id);
    if (f->phase == UITouchPhaseBegan) {
      if (t || ignoring) continue;
      t = begin(f, now);
      if (!t) continue;
      [gTouches addObject:t];
      any = YES;
      continue;
    }
    if (!t) continue;
    if (f->phase == UITouchPhaseMoved && (ignoring || CGPointEqualToPoint(f->at, t->_at))) continue;
    t->_before = t->_at;
    t->_at = f->at;
    t->_time = now;
    // While the app ignores events nothing starts and nothing moves, but the views and recognizers that have the finger
    // still have to hear that it is gone.
    t->_phase = ignoring ? UITouchPhaseCancelled : f->phase;
    if (hypot(t->_at.x - t->_downAt.x, t->_at.y - t->_downAt.y) > 45) t->_taps = 0;
    any = YES;
  }
  if (!any) return;
  [gEvent->_touches removeAllObjects];
  for (UITouch *t in gTouches) {
    if (!t->_over) [gEvent->_touches addObject:t];
  }
  [app sendEvent:gEvent];
  // An app may swallow the event: the touch ends all the same.
  for (UITouch *t in [gTouches copy]) {
    if (t->_over || (t->_phase != UITouchPhaseEnded && t->_phase != UITouchPhaseCancelled)) continue;
    t->_over = YES;
    for (UIGestureRecognizer *g in t->_recognizers) [g->_touches removeObjectIdenticalTo:t];
    ApxGesturesProcess();
  }
  for (int i = 0; i < count; i++) {
    if (fingers[i].phase != UITouchPhaseEnded) continue;
    for (UITouch *t in gEvent->_touches) {
      if (t->_finger == fingers[i].id && t->_phase == UITouchPhaseEnded) gLastTap = t;
    }
  }
}
int ApxTouchesDown(void) {
  int n = 0;
  for (UITouch *t in gTouches) n += !t->_over;
  return n;
}
void ApxTouchesReset(void) {
  ApxFinger f[16];
  int n = 0;
  for (UITouch *t in gTouches) {
    if (!t->_over && n < 16) f[n++] = (ApxFinger){t->_finger, UITouchPhaseCancelled, t->_at};
  }
  if (n) ApxTouchesSend(f, n);
}
void ApxGestureSetState(UIGestureRecognizer *g, UIGestureRecognizerState state) { change(g, state); }
