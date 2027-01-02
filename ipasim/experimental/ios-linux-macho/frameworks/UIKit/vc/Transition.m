// One running transition between two controllers: what a custom animator gets as its context, and the coordinator that
// controllers animate alongside.
#import "UIKitCore_Private.h"
#import "VC_Private.h"

UITransitionContextViewControllerKey const UITransitionContextFromViewControllerKey =
                                               @"UITransitionContextFromViewController",
                                           UITransitionContextToViewControllerKey =
                                               @"UITransitionContextToViewController";
UITransitionContextViewKey const UITransitionContextFromViewKey = @"UITransitionContextFromView",
    UITransitionContextToViewKey = @"UITransitionContextToView";

@implementation ApxContainerView
- (void)layoutSubviews {
  [super layoutSubviews];
  [self._apxViewController _apxLayoutContainer];
}
@end

@implementation ApxTransition {
  NSMutableArray *_alongside, *_completions, *_changes;
  BOOL _done, _running, _cancelled;
  BOOL _held, _wasHeld;  // the user moves it, now or at its start
  // What a finger does to a transition: an animator that can be interrupted is paused and moved itself. Otherwise the time of the
  // container's layer stands still, and moves as the finger does; _base is what it was at the start.
  id<UIViewImplicitlyAnimating> _property;
  BOOL _scrubbed, _frozen;
  double _base, _backAt;
  CADisplayLink *_back;
  CGFloat _percent, _speed;
  NSMutableArray<void (^)(void)> *_undo;  // what the alongside animations of an interactive transition changed
}
- (instancetype)init {
  if ((self = [super init])) {
    _alongside = [NSMutableArray array];
    _completions = [NSMutableArray array];
    _changes = [NSMutableArray array];
    _duration = 0.35;
    _speed = 1;
    _style = UIModalPresentationNone;
  }
  return self;
}

- (void)_apxRunAlongside {
  NSArray *blocks = [_alongside copy];
  [_alongside removeAllObjects];
  for (void (^block)(id) in blocks) block(self);
}

- (void)run {
  _running = YES;
  BOOL animates = _animates && UIView.areAnimationsEnabled && _container.window;
  _animates = animates;
  if ((_animator || _interactor) && animates) {
    if (_animator) _duration = [_animator transitionDuration:self];
    // Callers add their alongside animations right after push or present returns: start on the next turn of the loop,
    // but the animator itself now, as it may set up views.
    if (_interactor) {
      _held = _wasHeld = ![_interactor respondsToSelector:@selector(wantsInteractiveStart)] || _interactor.wantsInteractiveStart;
      [_interactor startInteractiveTransition:self];
    } else {
      [self _apxStart];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!self->_done) [self _apxAnimateAlongside];
    });
    return;
  }
  if (!animates) {
    if (_animations) _animations();
    // Still not at once: "completion" and viewDidAppear: come after the code that asked for the transition.
    dispatch_async(dispatch_get_main_queue(), ^{ [self completeTransition:YES]; });
    return;
  }
  if (_before) [UIView performWithoutAnimation:_before];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_done) return;
    [UIView animateWithDuration:self->_duration delay:0
                        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
      if (self->_animations) self->_animations();
      [self _apxRunAlongside];
    } completion:^(BOOL finished) { [self completeTransition:YES]; }];
  });
}

- (void)follow {
  [_container layoutIfNeeded];
  if (!_alongside.count) {
    dispatch_async(dispatch_get_main_queue(), ^{ [self completeTransition:YES]; });
    return;
  }
  [UIView animateWithDuration:_duration animations:^{ [self _apxRunAlongside]; }
                   completion:^(BOOL finished) { [self completeTransition:YES]; }];
}
void (^apx_vc_screen_will_change(CGSize size, UITraitCollection *traits, UIInterfaceOrientation to))(void) {
  NSMutableArray<ApxTransition *> *all = [NSMutableArray array];
  CGRect screen = UIScreen.mainScreen.bounds;
  for (UIWindow *w in [ApxWindows copy]) {
    UITraitCollection *old = w.traitCollection;
    BOOL classes =
        traits.horizontalSizeClass != old.horizontalSizeClass || traits.verticalSizeClass != old.verticalSizeClass;
    if (!w.rootViewController.viewIfLoaded || !CGRectEqualToRect(w.frame, screen)) continue;
    if (!classes && CGSizeEqualToSize(size, screen.size) && to == ApxOrientation) continue;
    ApxTransition *t = [[ApxTransition alloc] init];
    t.container = w;
    t.animates = YES;
    if (to != ApxOrientation) { t.turnsFrom = ApxOrientation; t.turnsTo = to; }
    [all addObject:t];
    UIViewController *vc = w.rootViewController;
    if (classes) [vc willTransitionToTraitCollection:traits withTransitionCoordinator:t];
    [vc viewWillTransitionToSize:size withTransitionCoordinator:t];
    while ((vc = vc.presentedViewController)) {
      UIPresentationController *p = vc.presentationController;
      if (classes) [p willTransitionToTraitCollection:traits withTransitionCoordinator:t];
      [p viewWillTransitionToSize:size withTransitionCoordinator:t];
    }
  }
  return ^{ for (ApxTransition *t in all) [t follow]; };
}

- (BOOL)_apxStarting { return !_running && !_done; }
- (void)finishNow {
  if (_done) return;
  if (_animations) [UIView performWithoutAnimation:_animations];
  [self completeTransition:YES];
}

// ---- Under a finger ----

- (BOOL)_apxDone { return _done; }
- (BOOL)_apxHeld { return _held && !_done; }
// The animator that can be interrupted, when there is one: what moves the transition after a pause, or from the start under a finger.
- (id<UIViewImplicitlyAnimating>)_apxProperty {
  if (!_property && [_animator respondsToSelector:@selector(interruptibleAnimatorForTransition:)])
    _property = [_animator interruptibleAnimatorForTransition:self];
  return _property;
}
// Animations that are added while time stands still begin at the time it shows: at the very start, then.
- (void)_apxAtStart:(void (^)(void))block {
  CALayer *l = _container.layer;
  double at = l.timeOffset;
  l.timeOffset = _base;
  block();
  [CATransaction flush];
  l.timeOffset = at;
}
- (void)_apxMove:(UIViewAnimationOptions)curve {
  if (_animator) return [_animator animateTransition:self];
  [UIView animateWithDuration:_duration delay:0 options:curve | UIViewAnimationOptionAllowUserInteraction
                   animations:_animations ?: ^{}
                   completion:^(BOOL finished) { [self completeTransition:!self->_cancelled]; }];
}
- (void)_apxStart {
  _base = [_container.layer convertTime:CACurrentMediaTime() fromLayer:nil];
  if (_before) [UIView performWithoutAnimation:_before];
  [self _apxMove:UIViewAnimationOptionCurveEaseInOut];
  // An app keeps its animator for as long as the transition lasts, and animateTransition: has started it. Another one is of no use.
  if (!_done && self._apxProperty.state != UIViewAnimatingStateActive) _property = nil;
}
- (void)_apxScrub {
  if ([_animator respondsToSelector:@selector(interruptibleAnimatorForTransition:)]) {
    [_animator animateTransition:self];  // the app's views are put in place there
    if (_done || !self._apxProperty) return;
    [_property pauseAnimation];
    _property.fractionComplete = 0;
    return;
  }
  _scrubbed = _frozen = YES;
  CALayer *l = _container.layer;
  l.speed = 0;
  l.beginTime = _base = 0;
  if (_before) [UIView performWithoutAnimation:_before];
  [self _apxAtStart:^{ [self _apxMove:UIViewAnimationOptionCurveLinear]; }];
}
- (void)_apxAnimateAlongside {
  if (_property && _property.state == UIViewAnimatingStateActive && [_property respondsToSelector:@selector(addAnimations:)]) {
    [_property addAnimations:^{ [self _apxRunAlongside]; }];
    return;
  }
  if (_interactor || _animator) [self _apxRemember];
  void (^animate)(void) = ^{
    [UIView animateWithDuration:self->_duration delay:0
                        options:self->_frozen ? UIViewAnimationOptionCurveLinear : UIViewAnimationOptionCurveEaseInOut
                     animations:^{ [self _apxRunAlongside]; } completion:nil];
  };
  if (_frozen) [self _apxAtStart:animate];
  else animate();
}
// A transition that is cancelled takes back what it changed beside the two views, which are the animator's.
- (void)_apxRemember {
  _undo = [NSMutableArray array];
  NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:_container];
  for (NSUInteger i = 0; i < views.count; i++) {
    UIView *v = views[i];
    if (v == _fromView || v == _toView || v == _from.viewIfLoaded || v == _to.viewIfLoaded) continue;
    if (i) {
      CGFloat alpha = v.alpha;
      CGPoint center = v.center;
      CGRect bounds = v.bounds;
      CGAffineTransform transform = v.transform;
      UIColor *color = v.backgroundColor;
      [_undo addObject:^{
        if (v.alpha != alpha) v.alpha = alpha;
        if (!CGPointEqualToPoint(v.center, center)) v.center = center;
        if (!CGRectEqualToRect(v.bounds, bounds)) v.bounds = bounds;
        if (!CGAffineTransformEqualToTransform(v.transform, transform)) v.transform = transform;
        if (v.backgroundColor != color && ![v.backgroundColor isEqual:color]) v.backgroundColor = color;
      }];
    }
    [views addObjectsFromArray:v.subviews];
  }
}
- (void)_apxSeek:(double)percent {
  _percent = percent;
  if (_done) return;
  if (_property) _property.fractionComplete = percent;
  // Not quite to the end, where the animations would be over with the finger still down.
  else if (_scrubbed) _container.layer.timeOffset = _base + MIN(percent, 0.999) * _duration;
}
- (void)_apxStopBack {
  [_back invalidate];
  _back = nil;
}
- (void)pauseInteractiveTransition {
  if (_done || _held || !(_animator || _interactor)) return;
  if (_property) {
    [_property pauseAnimation];
    _percent = _property.fractionComplete;
  } else {
    [self _apxStopBack];
    CALayer *l = _container.layer;
    double at = [l convertTime:CACurrentMediaTime() fromLayer:nil];
    if (!_frozen) {
      l.speed = 0;
      l.beginTime = 0;
      l.timeOffset = at;
    }
    _scrubbed = _frozen = YES;
    [self _apxSeek:MAX(0, MIN(1, (at - _base) / MAX(_duration, 1e-3)))];
  }
  _held = YES;
  _cancelled = NO;
  [self _apxInteractionChanged];
}
// On from here by itself, to the end or back to the start.
- (void)_apxGoOn:(BOOL)on speed:(double)speed timing:(id<UITimingCurveProvider>)timing {
  if (_done) return;
  _speed = speed > 0 ? speed : 1;
  if (_property) {
    double left = on ? 1 - _property.fractionComplete : _property.fractionComplete;
    _property.reversed = !on;
    if ([_property respondsToSelector:@selector(continueAnimationWithTimingParameters:durationFactor:)])
      [_property continueAnimationWithTimingParameters:timing durationFactor:timing || _speed != 1 ? MAX(left, 0.001) / _speed : 0];
    else [_property startAnimation];
    return;
  }
  if (!_frozen) return;
  [self _apxStopBack];
  if (on) {
    CALayer *l = _container.layer;
    _frozen = NO;
    l.beginTime = [l.superlayer convertTime:CACurrentMediaTime() fromLayer:nil];
    l.speed = _speed;
    return;
  }
  _backAt = CACurrentMediaTime();
  _back = [CADisplayLink displayLinkWithTarget:self selector:@selector(_apxBack:)];
  [_back addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
static void remove_animations(CALayer *l) {
  for (CALayer *s in [l.sublayers copy]) remove_animations(s);
  [l removeAllAnimations];
}
- (void)_apxBack:(CADisplayLink *)link {
  double now = CACurrentMediaTime();
  _percent -= (now - _backAt) / MAX(_duration, 1e-3) * _speed;
  _backAt = now;
  if (_percent > 0 && !_done) return [self _apxSeek:_percent];
  [self _apxStopBack];
  _percent = 0;
  if (!_done) remove_animations(_container.layer);  // which ends them, and so the animator says that the transition is complete
}

- (void)completeTransition:(BOOL)completed {
  if (_done) return;
  _done = YES;
  _held = NO;
  _cancelled = !completed;
  [self _apxStopBack];
  if (_scrubbed) {
    CALayer *l = _container.layer;
    l.speed = 1;
    l.timeOffset = l.beginTime = 0;
  }
  if (_property && _property.state != UIViewAnimatingStateInactive) {  // it is over although the animator is not
    id<UIViewImplicitlyAnimating> p = _property;
    if (p.state == UIViewAnimatingStateActive) [p stopAnimation:NO];
    if (p.state == UIViewAnimatingStateStopped) [p finishAnimationAtPosition:completed ? UIViewAnimatingPositionEnd : UIViewAnimatingPositionStart];
  }
  if (!completed && _undo) [UIView performWithoutAnimation:^{ for (void (^undo)(void) in self->_undo) undo(); }];
  _undo = nil;
  [self _apxRunAlongside];
  if ([_animator respondsToSelector:@selector(animationEnded:)]) [_animator animationEnded:completed];
  void (^finished)(BOOL) = _finished;
  _finished = nil;
  if (finished) finished(completed);
  if ([_interactor isKindOfClass:[UIPercentDrivenInteractiveTransition class]]) [(UIPercentDrivenInteractiveTransition *)_interactor _apxLetGo:self];
  _interactor = nil;
  _property = nil;
  NSArray *blocks = [_completions copy];
  [_completions removeAllObjects];
  for (void (^block)(id) in blocks) block(self);
  _before = _animations = nil;
}

// ---- Context ----

static int quarter(UIInterfaceOrientation o) {
  return o == UIInterfaceOrientationLandscapeRight ? 1 : o == UIInterfaceOrientationLandscapeLeft ? -1
         : o == UIInterfaceOrientationPortraitUpsideDown ? 2 : 0;
}
- (UIView *)containerView { return _container; }
- (BOOL)isAnimated { return _animates; }
- (BOOL)isInteractive { return self._apxHeld; }
- (BOOL)initiallyInteractive { return _wasHeld; }
- (BOOL)isInterruptible { return _property || [_animator respondsToSelector:@selector(interruptibleAnimatorForTransition:)]; }
- (CGFloat)completionVelocity { return _speed; }
- (UIViewAnimationCurve)completionCurve {
  return [_interactor respondsToSelector:@selector(completionCurve)] ? _interactor.completionCurve : UIViewAnimationCurveEaseInOut;
}
- (CGAffineTransform)targetTransform {
  if (!_turnsTo || _turnsTo == _turnsFrom) return CGAffineTransformIdentity;
  return CGAffineTransformMakeRotation((quarter(_turnsTo) - quarter(_turnsFrom)) * M_PI_2);
}
- (BOOL)transitionWasCancelled { return _cancelled; }
- (BOOL)isCancelled { return _cancelled; }
- (UIModalPresentationStyle)presentationStyle { return _style; }
- (NSTimeInterval)transitionDuration { return _animates ? _duration : 0; }
- (CGFloat)percentComplete { return _percent; }
- (void)updateInteractiveTransition:(CGFloat)percent { _percent = percent; }
- (void)_apxInteractionChanged {
  for (void (^block)(id) in [_changes copy]) block(self);
}
- (void)_apxDecide:(BOOL)cancels {
  if (_done || !_held) return;
  _held = NO;
  _cancelled = cancels;
  [self _apxInteractionChanged];
  // An interactor of the app's own moves what it started itself; what was paused here goes on here.
  UIPercentDrivenInteractiveTransition *hand = [_interactor isKindOfClass:[UIPercentDrivenInteractiveTransition class]] ? (id)_interactor : nil;
  if (hand ? !hand->_deciding : _frozen) [self _apxGoOn:!cancels speed:hand ? hand.completionSpeed : 1 timing:hand.timingCurve];
}
- (void)finishInteractiveTransition { [self _apxDecide:NO]; }
- (void)cancelInteractiveTransition { [self _apxDecide:YES]; }
- (UIViewController *)viewControllerForKey:(UITransitionContextViewControllerKey)key {
  return [key isEqualToString:UITransitionContextFromViewControllerKey] ? _from
         : [key isEqualToString:UITransitionContextToViewControllerKey] ? _to : nil;
}
- (UIView *)viewForKey:(UITransitionContextViewKey)key {
  return [key isEqualToString:UITransitionContextFromViewKey] ? _fromView
         : [key isEqualToString:UITransitionContextToViewKey] ? _toView : nil;
}
- (CGRect)initialFrameForViewController:(UIViewController *)vc {
  return vc == _from ? _fromStart : vc == _to ? _toStart : CGRectZero;
}
- (CGRect)finalFrameForViewController:(UIViewController *)vc {
  return vc == _to ? _toEnd : vc == _from ? _fromEnd : CGRectZero;
}

// ---- Coordinator ----

- (BOOL)animateAlongsideTransition:(void (^)(id<UIViewControllerTransitionCoordinatorContext>))animation
                        completion:(void (^)(id<UIViewControllerTransitionCoordinatorContext>))completion {
  if (_done) return NO;
  if (animation) [_alongside addObject:[animation copy]];
  if (completion) [_completions addObject:[completion copy]];
  return YES;
}
- (BOOL)animateAlongsideTransitionInView:(UIView *)view
                               animation:(void (^)(id<UIViewControllerTransitionCoordinatorContext>))animation
                              completion:(void (^)(id<UIViewControllerTransitionCoordinatorContext>))completion {
  return [self animateAlongsideTransition:animation completion:completion];
}
- (void)notifyWhenInteractionChangesUsingBlock:(void (^)(id<UIViewControllerTransitionCoordinatorContext>))handler {
  if (handler) [_changes addObject:[handler copy]];
}
- (void)notifyWhenInteractionEndsUsingBlock:(void (^)(id<UIViewControllerTransitionCoordinatorContext>))handler {
  if (handler) [_changes addObject:^(id<UIViewControllerTransitionCoordinatorContext> c) { if (!c.interactive) handler(c); }];
}
@end

// Drives the animations of the animator, as iOS does: see "Under a finger".
@implementation UIPercentDrivenInteractiveTransition
- (instancetype)init {
  if ((self = [super init])) {
    _completionSpeed = 1;
    _wantsInteractiveStart = YES;
  }
  return self;
}
- (CGFloat)duration { return _context.transitionDuration; }
- (void)startInteractiveTransition:(id<UIViewControllerContextTransitioning>)context {
  _context = (ApxTransition *)context;
  _percentComplete = 0;
  if (_wantsInteractiveStart) [_context _apxScrub];
  else [_context _apxStart];
}
- (void)_apxLetGo:(ApxTransition *)context {
  if (context == _context) _context = nil;
}
- (void)updateInteractiveTransition:(CGFloat)percent {
  if (!_context._apxHeld) return;
  _percentComplete = MAX(0, MIN(1, percent));
  [_context updateInteractiveTransition:_percentComplete];
  [_context _apxSeek:_percentComplete];
}
- (void)pauseInteractiveTransition {
  if (!_context || _context._apxHeld) return;
  [_context pauseInteractiveTransition];
  _percentComplete = _context.percentComplete;
}
- (void)finishInteractiveTransition { [self _apxDecide:YES]; }
- (void)cancelInteractiveTransition { [self _apxDecide:NO]; }
- (void)_apxDecide:(BOOL)on {
  ApxTransition *c = _context;
  if (!c._apxHeld) return;
  _deciding = YES;
  if (on) [c finishInteractiveTransition];
  else [c cancelInteractiveTransition];
  _deciding = NO;
  [c _apxGoOn:on speed:_completionSpeed timing:_timingCurve];
}
@end
