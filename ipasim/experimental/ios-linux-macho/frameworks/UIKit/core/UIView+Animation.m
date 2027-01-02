// Block animations. Inside a block every change of a view's layer adds an animation from what is shown to the new
// value. Numbers, points and rects are added onto the model value (as UIKit has done since iOS 8), so an animation that
// starts while another runs blends into it; the rest is animated from the value on the screen.
#import "UIKitCore_Private.h"
#include <math.h>
#include <pthread.h>
#include <string.h>
#include <objc/message.h>

BOOL ApxViewAnimationActive;
static NSMutableArray<ApxAnimState *> *gStack;  // the main thread's
static BOOL gDisabled;

@implementation ApxAnimState
@end
@implementation ApxChange
@end

@interface ApxKeyPath : NSObject {
 @package
  CALayer *_layer;
  NSString *_key;
  id _from;
  NSMutableArray<NSArray *> *_frames;
}
@end

// Every thread has blocks of its own. Only the main one's animate: on the others a block runs, and is over at once.
static void releaseStack(void *stack) { (void)(__bridge_transfer id)stack; }
static NSMutableArray<ApxAnimState *> *stack(void) {
  if (apx_is_main_thread()) return gStack ?: (gStack = [NSMutableArray array]);
  static pthread_key_t key;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ pthread_key_create(&key, releaseStack); });
  NSMutableArray *own = (__bridge id)pthread_getspecific(key);
  if (!own) pthread_setspecific(key, (__bridge_retained void *)(own = [NSMutableArray array]));
  return own;
}
static BOOL animates(ApxAnimState *s) {
  return s && s->_enabled && !gDisabled && (s->_duration > 0 || s->_clock) && apx_is_main_thread();
}
static void refresh(void) {
  if (apx_is_main_thread()) ApxViewAnimationActive = animates(gStack.lastObject);
}
ApxAnimState *ApxAnimCurrent(void) { return stack().lastObject; }
void ApxAnimPush(ApxAnimState *s) {
  [stack() addObject:s];
  refresh();
}
static void complete(ApxAnimState *s) {
  if (!s->_closed || s->_pending) return;
  s->_closed = NO;
  void (^done)(BOOL) = s->_completion;
  s->_completion = nil;
  if (done) done(s->_allFinished);
}
void ApxAnimPop(void) {
  ApxAnimState *s = ApxAnimCurrent();
  [stack() removeLastObject];
  refresh();
  s->_closed = YES;
  if (!s->_pending && s->_completion) dispatch_async(dispatch_get_main_queue(), ^{ complete(s); });
}

static CAMediaTimingFunction *curveFor(UIViewAnimationCurve c) {
  static CAMediaTimingFunction *made[4];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (int i = 0; i < 4; i++)
      made[i] = [CAMediaTimingFunction
          functionWithName:i == UIViewAnimationCurveEaseInOut ? kCAMediaTimingFunctionEaseInEaseOut
                           : i == UIViewAnimationCurveEaseIn  ? kCAMediaTimingFunctionEaseIn
                           : i == UIViewAnimationCurveEaseOut ? kCAMediaTimingFunctionEaseOut
                                                              : kCAMediaTimingFunctionLinear];
  });
  return made[c >= 0 && c < 4 ? c : 0];
}

// ---- One change ----
static BOOL adds(id v) {
  if ([v isKindOfClass:[NSNumber class]]) return YES;
  if (![v isKindOfClass:[NSValue class]]) return NO;
  const char *t = [v objCType];
  return !strcmp(t, @encode(CGPoint)) || !strcmp(t, @encode(CGSize)) || !strcmp(t, @encode(CGRect));
}
static double springStiffness(double duration, double ratio, double velocity) {
  double lo = 0.01, hi = 1e5;  // of the frequency: the higher, the sooner it is at rest
  for (int i = 0; i < 60; i++) {
    double w = sqrt(lo * hi);
    if (ApxSpringSettling(1, w * w, 2 * ratio * w, velocity) > duration) lo = w;
    else hi = w;
  }
  return hi * hi;
}
// Now, for a layer that may run slower or faster than the clock (a window whose layer.speed was set).
static double layerNow(CALayer *l) { return [l convertTime:CACurrentMediaTime() fromLayer:nil]; }
CAAnimation *ApxAnimTimed(ApxAnimState *s, CABasicAnimation *a, CALayer *layer) {
  double duration = s->_duration;
  if (s->_spring.on) {
    CASpringAnimation *b = (CASpringAnimation *)a;
    double v = s->_spring.velocity;
    if (s->_spring.mass > 0) {
      b.mass = s->_spring.mass;
      b.stiffness = s->_spring.stiffness;
      b.damping = s->_spring.c;
    } else {
      double ratio = fmin(1, fmax(0.01, s->_spring.damping));
      b.mass = 1;
      b.stiffness = springStiffness(duration, ratio, v);
      b.damping = 2 * ratio * sqrt(b.stiffness);
    }
    b.initialVelocity = v;
  } else {
    a.timingFunction = s->_curve;
  }
  a.duration = duration;
  if (s->_clock) {
    a->_apxClock = s->_clock;
    a.beginTime = s->_delay;
    a.fillMode = kCAFillModeBoth;
  } else if (s->_delay > 0) {
    a.beginTime = layerNow(layer) + s->_delay;
    a->_apxDelay = s->_delay;
    a.fillMode = kCAFillModeBoth;
  }
  a.repeatCount = s->_repeatCount;
  a.autoreverses = s->_autoreverses;
  return a;
}
static CAAnimation *whole(ApxAnimState *s, CAAnimation *a, CALayer *layer) {  // all keyframes have the curve, delay and repeats of the block
  CAAnimationGroup *g = [CAAnimationGroup animation];
  g.animations = @[ a ];
  g.duration = s->_duration;
  g.timingFunction = s->_curve;
  if (s->_delay > 0) {
    g.beginTime = layerNow(layer) + s->_delay;
    g->_apxDelay = s->_delay;
    g.fillMode = kCAFillModeBoth;
  }
  g.repeatCount = s->_repeatCount;
  g.autoreverses = s->_autoreverses;
  return g;
}
static CAAnimation *keyframe(ApxAnimState *s, CABasicAnimation *a, NSString *key, CALayer *layer) {
  NSString *seen = [NSString stringWithFormat:@"%p %@", layer, key];
  double length = MAX(s->_frameLength, 1e-6) * s->_duration;
  NSUInteger mode = s->_options & (7 << 10);
  if (mode == UIViewKeyframeAnimationOptionCalculationModeDiscrete) {
    a.beginTime = s->_frameStart * s->_duration + length;
    length = 1e-6;
  } else {
    a.beginTime = s->_frameStart * s->_duration;
  }
  a.duration = length;
  a.fillMode = [s->_touched containsObject:seen] ? kCAFillModeForwards : kCAFillModeBoth;
  if (!s->_touched) s->_touched = [NSMutableSet set];
  [s->_touched addObject:seen];
  return whole(s, a, layer);
}
static BOOL repeats(CALayer *layer, NSString *key) {
  CAAnimation *a = layer->_anims.count ? [layer animationForKey:key] : nil;
  return a && (a->_repeatCount > 1 || a->_repeatDuration > 0);
}

// The values of one property of a layer at the keyframes that change it, in the order of the calls.
@implementation ApxKeyPath
@end
static BOOL goesThrough(ApxAnimState *s) {  // cubic, paced or both
  return s->_keyframes && (s->_options & (7 << 10)) >= UIViewKeyframeAnimationOptionCalculationModePaced;
}
static NSString *freeName(CALayer *layer, NSString *key) {
  NSString *name = key;
  for (int i = 2; layer->_anims.count && [layer animationForKey:name]; i++) name = [NSString stringWithFormat:@"%@-%d", key, i];
  return name;
}
static void add(ApxAnimState *s, CAAnimation *a, CALayer *layer, NSString *name) {
  a->_apxTouchThrough = (s->_options & UIViewAnimationOptionAllowUserInteraction) != 0;
  s->_pending++;
  a->_apxDone = ^(BOOL finished) {
    s->_pending--;
    if (!finished) s->_allFinished = NO;
    complete(s);
  };
  [layer addAnimation:a forKey:name];
}
static void addPaths(ApxAnimState *s) {
  NSUInteger mode = s->_options & (7 << 10);
  BOOL paced = mode != UIViewKeyframeAnimationOptionCalculationModeCubic;
  for (ApxKeyPath *p in s->_paths.allValues) {
    NSArray *frames = [p->_frames sortedArrayWithOptions:NSSortStable usingComparator:^(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    NSMutableArray *times = [NSMutableArray arrayWithObject:@0], *values = [NSMutableArray arrayWithObject:p->_from];
    for (NSArray *f in frames) {  // start, end, value
      double last = [times.lastObject doubleValue], start = [f[0] doubleValue], end = fmax(last, [f[1] doubleValue]);
      if (!paced && start > last + 1e-6) {  // it rests until the keyframe begins
        [times addObject:@(start)];
        [values addObject:values.lastObject];
      }
      [times addObject:@(end)];
      [values addObject:f[2]];
    }
    if ([times.lastObject doubleValue] < 1) {
      [times addObject:@1];
      if (!paced) [values addObject:values.lastObject];
    }
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:p->_key];
    a.values = values;
    if (!paced) a.keyTimes = times;
    a.calculationMode = !paced ? kCAAnimationCubic : mode == UIViewKeyframeAnimationOptionCalculationModePaced ? kCAAnimationPaced : kCAAnimationCubicPaced;
    a.duration = s->_duration;
    a.fillMode = kCAFillModeBoth;
    add(s, whole(s, a, p->_layer), p->_layer, s->_repeatCount > 1 ? p->_key : freeName(p->_layer, p->_key));
  }
  s->_paths = nil;
}

@interface ApxViewAction : NSObject <CAAction> {
 @package
  id _old, _shown;
  ApxAnimState *_state;
}
@end
@implementation ApxViewAction
- (void)runActionForKey:(NSString *)key object:(id)object arguments:(NSDictionary *)arguments {
  CALayer *layer = object;
  ApxAnimState *s = _state;
  id now = ApxLayerValue(layer, key);
  if (!now != !_old && CFGetTypeID((__bridge CFTypeRef)(now ?: _old)) == CGColorGetTypeID()) {
    id clear = (__bridge id)UIColor.clearColor.CGColor;  // no colour fades like a clear one
    if (now) _old = clear;
    else now = clear;
  }
  if (!s || !now || [now isEqual:_old]) return;
  if (goesThrough(s)) {
    NSString *name = [NSString stringWithFormat:@"%p %@", layer, key];
    ApxKeyPath *p = s->_paths[name];
    if (!p) {
      p = [ApxKeyPath new];
      p->_layer = layer;
      p->_key = key;
      p->_from = _old;
      p->_frames = [NSMutableArray array];
      if (!s->_paths) s->_paths = [NSMutableDictionary dictionary];
      s->_paths[name] = p;
    }
    [p->_frames addObject:@[ @(s->_frameStart), @(s->_frameStart + s->_frameLength), now ]];
    return;
  }
  BOOL loops = s->_repeatCount > 1, replaces = loops || repeats(layer, key);
  BOOL additive = !s->_keyframes && !replaces && adds(now) && adds(_old);
  id from = additive ? ApxValueSubtract(_old, now) : replaces || !s->_keyframes ? _shown ?: _old : _old;
  id to = additive ? ApxValueSubtract(now, now) : now;
  if (!from || !to) return;
  CABasicAnimation *a = s->_spring.on && !s->_keyframes ? [CASpringAnimation animationWithKeyPath:key]
                                                        : [CABasicAnimation animationWithKeyPath:key];
  a.fromValue = from;
  a.toValue = to;
  a.additive = additive;
  CAAnimation *timed = s->_keyframes ? keyframe(s, a, key, layer) : ApxAnimTimed(s, a, layer);
  NSString *name = replaces ? key : freeName(layer, key);
  if (s->_clock) {
    timed->_apxTouchThrough = (s->_options & UIViewAnimationOptionAllowUserInteraction) != 0;
    ApxChange *c = [ApxChange new];
    c->_layer = layer;
    c->_key = key;
    c->_animKey = name;
    c->_from = _old;
    c->_to = now;
    [s->_changes addObject:c];
    timed->_apxDone = ^(BOOL finished) {};  // hit testing looks for it
    [layer addAnimation:timed forKey:name];
  } else {
    add(s, timed, layer, name);
  }
}
@end

static NSSet *animatable(void) {
  static NSSet *keys;
  if (!keys) {
    keys = [NSSet setWithObjects:@"position", @"bounds", @"transform", @"opacity", @"backgroundColor", @"cornerRadius",
                                 @"borderWidth", @"borderColor", @"shadowOpacity", @"shadowRadius", @"shadowOffset",
                                 @"shadowColor", @"shadowPath", @"zPosition", @"anchorPoint", @"contentsRect",
                                 @"contentsCenter", @"sublayerTransform", @"contentsScale", nil];
  }
  return keys;
}

static ApxAnimState *makeState(double duration, double delay, UIViewAnimationOptions options,
                               void (^completion)(BOOL)) {
  ApxAnimState *s = [ApxAnimState new], *outer = ApxAnimCurrent();
  s->_enabled = s->_allFinished = YES;
  s->_duration = duration;
  s->_delay = delay;
  s->_options = options;
  s->_completion = [completion copy];
  s->_curve = curveFor((UIViewAnimationCurve)((options >> 16) & 7));
  if (outer && outer->_enabled && (outer->_duration > 0 || outer->_clock)) {
    if (!(options & UIViewAnimationOptionOverrideInheritedDuration)) s->_duration = outer->_duration;
    if (!(options & UIViewAnimationOptionOverrideInheritedCurve)) {
      s->_curve = outer->_curve;
      s->_spring = outer->_spring;
    }
  } else if (outer && !outer->_enabled) {
    s->_enabled = NO;
  }
  if (options & UIViewAnimationOptionRepeat) s->_repeatCount = HUGE_VAL;
  s->_autoreverses = (options & UIViewAnimationOptionAutoreverse) != 0;
  return s;
}
// In a block that does not animate, areAnimationsEnabled is NO: what an app puts back there with setAnimationsEnabled: counts
// only up to its end.
static void run(ApxAnimState *s, void (^block)(void)) {
  BOOL disabled = gDisabled;
  ApxAnimPush(s);
  if (block) block();
  ApxAnimPop();
  if (s->_enabled || gDisabled == disabled) return;
  gDisabled = disabled;
  ApxViewAnimationActive = animates(ApxAnimCurrent());
}

@implementation UIView (UIViewAnimation)
- (id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)key {
  ApxAnimState *s = ApxAnimCurrent();
  if (!animates(s) || layer != _layer || ![animatable() containsObject:key])
    return (id<CAAction>)[NSNull null];
  ApxViewAction *a = [ApxViewAction new];
  a->_state = s;
  a->_old = ApxLayerValue(layer, key);
  // The value on the screen only where something moves it.
  if (layer->_anims.count) a->_shown = ApxLayerValue(ApxLayerForRender(layer, apx_now()), key);
  return a;
}
+ (void)beginAnimations:(NSString *)name context:(void *)context {
  ApxAnimState *s = makeState(0.2, 0, UIViewAnimationOptionCurveEaseInOut, nil);
  s->_name = [name copy];
  s->_context = context;
  ApxAnimPush(s);
}
+ (void)commitAnimations {
  ApxAnimState *s = ApxAnimCurrent();
  if (!s) return;
  id target = s->_delegate;
  SEL start = s->_willStart, stop = s->_didStop;
  NSString *name = s->_name;
  void *context = s->_context;
  if (start && [target respondsToSelector:start]) {
    ((void (*)(id, SEL, id, void *))objc_msgSend)(target, start, name, context);
  }
  if (stop && target) {
    s->_completion = ^(BOOL finished) {
      if (![target respondsToSelector:stop]) return;
      ((void (*)(id, SEL, id, id, void *))objc_msgSend)(target, stop, name, @(finished), context);
    };
  }
  ApxAnimPop();
}
+ (void)setAnimationDelegate:(id)delegate {
  ApxAnimState *s = ApxAnimCurrent();
  if (s) s->_delegate = delegate;
}
+ (void)setAnimationWillStartSelector:(SEL)selector {
  ApxAnimState *s = ApxAnimCurrent();
  if (s) s->_willStart = selector;
}
+ (void)setAnimationDidStopSelector:(SEL)selector {
  ApxAnimState *s = ApxAnimCurrent();
  if (s) s->_didStop = selector;
}
+ (void)setAnimationDuration:(NSTimeInterval)duration {
  ApxAnimState *s = ApxAnimCurrent();
  if (!s) return;
  s->_duration = duration;
  refresh();
}
+ (void)setAnimationDelay:(NSTimeInterval)delay {
  ApxAnimState *s = ApxAnimCurrent();
  if (s) s->_delay = delay;
}
+ (void)setAnimationStartDate:(NSDate *)date {
  [self setAnimationDelay:MAX(0, date.timeIntervalSinceNow)];
}
+ (void)setAnimationCurve:(UIViewAnimationCurve)curve {
  ApxAnimState *s = ApxAnimCurrent();
  if (s) s->_curve = curveFor(curve);
}
+ (void)setAnimationRepeatCount:(float)count {
  ApxAnimState *s = ApxAnimCurrent();
  if (s) s->_repeatCount = count;
}
+ (void)setAnimationRepeatAutoreverses:(BOOL)on {
  ApxAnimState *s = ApxAnimCurrent();
  if (s) s->_autoreverses = on;
}
+ (void)setAnimationBeginsFromCurrentState:(BOOL)on {
}
+ (void)setAnimationTransition:(UIViewAnimationTransition)transition forView:(UIView *)view cache:(BOOL)cache {
  ApxAnimState *s = ApxAnimCurrent();
  if (!s || transition == UIViewAnimationTransitionNone) return;
  [self _apxAddTransition:(UIViewAnimationOptions)transition << 20 to:view state:s];
}
+ (void)setAnimationsEnabled:(BOOL)enabled {
  gDisabled = !enabled;
  refresh();
}
+ (BOOL)areAnimationsEnabled {
  ApxAnimState *s = ApxAnimCurrent();
  return !gDisabled && (!s || s->_enabled);
}
+ (void)performWithoutAnimation:(NS_NOESCAPE void (^)(void))block {
  ApxAnimState *s = [ApxAnimState new];
  run(s, block);
}
+ (NSTimeInterval)inheritedAnimationDuration {
  ApxAnimState *s = ApxAnimCurrent();
  return s && s->_enabled ? s->_duration : 0;
}

CGImageRef ApxViewPicture(UIView *view) {
  ApxCADisplayTree(view->_layer);
  return ApxCAStateOf(view->_layer);
}
void ApxViewCurl(UIView *view, id from, ApxCurl curl, id back, double start, double end, double duration, CAMediaTimingFunction *timing,
                 void (^done)(BOOL)) {
  CATransition *t = [CATransition animation];
  t->_apxFrom = from;
  t->_apxCurl = curl;
  t->_apxBack = back;
  t.startProgress = start;
  t.endProgress = end;
  t.duration = duration;
  t.timingFunction = timing;
  if (end < 1) t.fillMode = kCAFillModeForwards, t.removedOnCompletion = NO;  // it stays like this
  __weak CALayer *layer = view->_layer;
  if (done) t->_apxDone = ^(BOOL finished) {
    if (end <= 0) [layer removeAnimationForKey:kCATransition];  // flat again; it would keep `done` and all that this knows
    done(finished);
  };
  [view->_layer addAnimation:t forKey:kCATransition];
}

// The picture of the view before the change, moved or faded away over what it shows afterwards.
+ (void)_apxAddTransition:(UIViewAnimationOptions)kind to:(UIView *)view state:(ApxAnimState *)s {
  if (!animates(s) || !view.window) return;
  CATransition *t = [CATransition animation];
  ApxCADisplayTree(view->_layer);
  t->_apxFrom = (__bridge_transfer id)ApxCAStateOf(view->_layer);
  t.type = kCATransitionFade;
  if (kind == UIViewAnimationOptionTransitionFlipFromLeft) t->_apxFlip = 1;
  if (kind == UIViewAnimationOptionTransitionFlipFromRight) t->_apxFlip = 2;
  if (kind == UIViewAnimationOptionTransitionFlipFromTop) t->_apxFlip = 3;
  if (kind == UIViewAnimationOptionTransitionFlipFromBottom) t->_apxFlip = 4;
  if (kind == UIViewAnimationOptionTransitionCurlUp || kind == UIViewAnimationOptionTransitionCurlDown) {
    t->_apxCurl = (ApxCurl){.on = YES, .comes = kind == UIViewAnimationOptionTransitionCurlDown, .spine = CGRectMinYEdge,
                            .roll = view.bounds.size.height * 0.2};
  }
  t.duration = s->_duration;
  t.timingFunction = s->_curve;
  if (s->_delay > 0) {
    t.beginTime = layerNow(view->_layer) + s->_delay;
    t->_apxDelay = s->_delay;
    t.fillMode = kCAFillModeBoth;
  }
  t->_apxTouchThrough = (s->_options & UIViewAnimationOptionAllowUserInteraction) != 0;
  s->_pending++;
  t->_apxDone = ^(BOOL finished) {
    s->_pending--;
    if (!finished) s->_allFinished = NO;
    complete(s);
  };
  [view->_layer addAnimation:t forKey:kCATransition];
}
@end

@implementation UIView (UIViewAnimationWithBlocks)
+ (void)animateWithDuration:(NSTimeInterval)duration
                      delay:(NSTimeInterval)delay
                    options:(UIViewAnimationOptions)options
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL finished))completion {
  run(makeState(duration, delay, options, completion), animations);
}
+ (void)animateWithDuration:(NSTimeInterval)duration
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL finished))completion {
  run(makeState(duration, 0, UIViewAnimationOptionCurveEaseInOut, completion), animations);
}
+ (void)animateWithDuration:(NSTimeInterval)duration animations:(void (^)(void))animations {
  run(makeState(duration, 0, UIViewAnimationOptionCurveEaseInOut, nil), animations);
}
+ (void)animateWithDuration:(NSTimeInterval)duration
                      delay:(NSTimeInterval)delay
     usingSpringWithDamping:(CGFloat)dampingRatio
      initialSpringVelocity:(CGFloat)velocity
                    options:(UIViewAnimationOptions)options
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL finished))completion {
  ApxAnimState *s = makeState(duration, delay, options, completion);
  s->_spring = (ApxSpring){.damping = dampingRatio, .velocity = velocity, .on = YES};
  run(s, animations);
}
+ (void)animateWithSpringDuration:(NSTimeInterval)duration
                           bounce:(CGFloat)bounce
            initialSpringVelocity:(CGFloat)velocity
                            delay:(NSTimeInterval)delay
                          options:(UIViewAnimationOptions)options
                       animations:(void (^)(void))animations
                       completion:(void (^)(BOOL finished))completion {
  ApxAnimState *s = makeState(duration, delay, options, completion);
  if (duration > 0) {
    // Here the duration is the spring's period; it is at rest some time later.
    double w = 2 * M_PI / duration, ratio = bounce >= 0 ? fmax(0.05, 1 - bounce) : 1 / (1 + fmax(-0.95, bounce));
    s->_spring = (ApxSpring){.velocity = velocity, .mass = 1, .stiffness = w * w, .c = 2 * ratio * w, .on = YES};
    s->_duration = ApxSpringSettling(1, w * w, 2 * ratio * w, velocity);
  }
  run(s, animations);
}
+ (void)transitionWithView:(UIView *)view
                  duration:(NSTimeInterval)duration
                   options:(UIViewAnimationOptions)options
                animations:(void (^)(void))animations
                completion:(void (^)(BOOL finished))completion {
  ApxAnimState *s = makeState(duration, 0, options, completion);
  UIViewAnimationOptions kind = options & (7 << 20);
  ApxAnimPush(s);
  if (kind) [self _apxAddTransition:kind to:view state:s];
  if (!kind || (options & UIViewAnimationOptionAllowAnimatedContent)) {
    if (animations) animations();
  } else if (animations) {
    [self performWithoutAnimation:animations];
    // The new content is laid out now, or its layout would come after the transition began.
    [self performWithoutAnimation:^{ [view layoutIfNeeded]; }];
  }
  ApxAnimPop();
}
+ (void)transitionFromView:(UIView *)from
                    toView:(UIView *)to
                  duration:(NSTimeInterval)duration
                   options:(UIViewAnimationOptions)options
                completion:(void (^)(BOOL finished))completion {
  UIView *container = from.superview;
  [self transitionWithView:container
                  duration:duration
                   options:options
                animations:^{
                  if (options & UIViewAnimationOptionShowHideTransitionViews) {
                    from.hidden = YES;
                    to.hidden = NO;
                    return;
                  }
                  if (to.superview != container) [container insertSubview:to aboveSubview:from];
                  [from removeFromSuperview];
                }
                completion:completion];
}
+ (void)performSystemAnimation:(UISystemAnimation)animation
                       onViews:(NSArray<__kindof UIView *> *)views
                       options:(UIViewAnimationOptions)options
                    animations:(void (^)(void))parallel
                    completion:(void (^)(BOOL finished))completion {
  [self animateWithDuration:0.3
      delay:0
      options:options
      animations:^{
        for (UIView *v in views) {
          v.alpha = 0;
          v.transform = CGAffineTransformScale(v.transform, 0.7, 0.7);
        }
        if (parallel) parallel();
      }
      completion:^(BOOL finished) {
        for (UIView *v in views) [v removeFromSuperview];
        if (completion) completion(finished);
      }];
}
+ (void)modifyAnimationsWithRepeatCount:(CGFloat)count
                           autoreverses:(BOOL)autoreverses
                             animations:(NS_NOESCAPE void (^)(void))animations {
  ApxAnimState *s = ApxAnimCurrent();
  if (!s) {
    if (animations) animations();
    return;
  }
  double before = s->_repeatCount;
  BOOL back = s->_autoreverses;
  s->_repeatCount = count;
  s->_autoreverses = autoreverses;
  if (animations) animations();
  s->_repeatCount = before;
  s->_autoreverses = back;
}
@end

@implementation UIView (UIViewKeyframeAnimations)
+ (void)animateKeyframesWithDuration:(NSTimeInterval)duration
                               delay:(NSTimeInterval)delay
                             options:(UIViewKeyframeAnimationOptions)options
                          animations:(void (^)(void))animations
                          completion:(void (^)(BOOL finished))completion {
  ApxAnimState *s = makeState(duration, delay, (UIViewAnimationOptions)options, completion);
  s->_keyframes = YES;
  s->_frameLength = 1;
  s->_spring.on = NO;
  run(s, ^{
    if (animations) animations();
    addPaths(s);
  });
}
+ (void)addKeyframeWithRelativeStartTime:(double)start
                        relativeDuration:(double)length
                              animations:(void (^)(void))animations {
  ApxAnimState *s = ApxAnimCurrent();
  if (!animations) return;
  if (!s || !s->_keyframes) {
    animations();
    return;
  }
  double a = s->_frameStart, b = s->_frameLength;
  s->_frameStart = fmin(1, fmax(0, start));
  s->_frameLength = fmin(1 - s->_frameStart, fmax(0, length));
  animations();
  s->_frameStart = a;
  s->_frameLength = b;
}
@end
