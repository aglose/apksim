#import "UIKitCore_Private.h"
#include <math.h>

@implementation UICubicTimingParameters {
  UIViewAnimationCurve _curve;
  CGPoint _p1, _p2;
}
@synthesize animationCurve = _curve, controlPoint1 = _p1, controlPoint2 = _p2;
- (instancetype)init {
  return [self initWithAnimationCurve:UIViewAnimationCurveEaseInOut];
}
- (instancetype)initWithAnimationCurve:(UIViewAnimationCurve)curve {
  if ((self = [super init])) {
    _curve = curve;
    BOOL in = curve == UIViewAnimationCurveEaseInOut || curve == UIViewAnimationCurveEaseIn;
    BOOL out = curve == UIViewAnimationCurveEaseInOut || curve == UIViewAnimationCurveEaseOut;
    _p1 = CGPointMake(in ? 0.42 : 0, 0);
    _p2 = CGPointMake(out ? 0.58 : 1, 1);
  }
  return self;
}
- (instancetype)initWithControlPoint1:(CGPoint)a controlPoint2:(CGPoint)b {
  if ((self = [super init])) {
    _curve = (UIViewAnimationCurve)-1;
    _p1 = a;
    _p2 = b;
  }
  return self;
}
- (UITimingCurveType)timingCurveType {
  return (NSInteger)_curve >= 0 ? UITimingCurveTypeBuiltin : UITimingCurveTypeCubic;
}
- (UICubicTimingParameters *)cubicTimingParameters {
  return self;
}
- (UISpringTimingParameters *)springTimingParameters {
  return nil;
}
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithControlPoint1:[coder decodeCGPointForKey:@"p1"] controlPoint2:[coder decodeCGPointForKey:@"p2"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeCGPoint:_p1 forKey:@"p1"];
  [coder encodeCGPoint:_p2 forKey:@"p2"];
}
@end

@interface UISpringTimingParameters () {
 @package
  ApxSpring _spring;
  double _settles;  // 0: as long as the animator says
}
@end
@implementation UISpringTimingParameters {
  CGVector _velocity;
}
@synthesize initialVelocity = _velocity;
- (instancetype)init {
  return [self initWithMass:3 stiffness:1000 damping:500 initialVelocity:CGVectorMake(0, 0)];
}
- (instancetype)initWithDampingRatio:(CGFloat)ratio {
  return [self initWithDampingRatio:ratio initialVelocity:CGVectorMake(0, 0)];
}
- (instancetype)initWithDampingRatio:(CGFloat)ratio initialVelocity:(CGVector)v {
  if ((self = [super init])) {
    _velocity = v;
    _spring = (ApxSpring){.damping = ratio, .velocity = v.dx, .on = YES};
  }
  return self;
}
- (instancetype)initWithMass:(CGFloat)mass stiffness:(CGFloat)k damping:(CGFloat)c initialVelocity:(CGVector)v {
  if ((self = [super init])) {
    _velocity = v;
    _spring = (ApxSpring){.velocity = v.dx, .mass = mass, .stiffness = k, .c = c, .on = YES};
    _settles = ApxSpringSettling(mass, k, c, v.dx);
  }
  return self;
}
- (instancetype)initWithDuration:(NSTimeInterval)duration bounce:(CGFloat)bounce initialVelocity:(CGVector)v {
  double w = 2 * M_PI / fmax(0.001, duration);
  double ratio = bounce >= 0 ? fmax(0.05, 1 - bounce) : 1 / (1 + fmax(-0.95, bounce));
  return [self initWithMass:1 stiffness:w * w damping:2 * ratio * w initialVelocity:v];
}
- (instancetype)initWithDuration:(NSTimeInterval)duration bounce:(CGFloat)bounce {
  return [self initWithDuration:duration bounce:bounce initialVelocity:CGVectorMake(0, 0)];
}
- (UITimingCurveType)timingCurveType {
  return UITimingCurveTypeSpring;
}
- (UICubicTimingParameters *)cubicTimingParameters {
  return nil;
}
- (UISpringTimingParameters *)springTimingParameters {
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (![coder containsValueForKey:@"mass"]) return [self init];
  CGPoint v = [coder decodeCGPointForKey:@"velocity"];
  double mass = [coder decodeDoubleForKey:@"mass"], damping = [coder decodeDoubleForKey:@"damping"];
  // Without a mass only the ratio of the damping is known.
  if (!(mass > 0)) return [self initWithDampingRatio:damping initialVelocity:CGVectorMake(v.x, v.y)];
  return [self initWithMass:mass stiffness:[coder decodeDoubleForKey:@"stiffness"] damping:damping initialVelocity:CGVectorMake(v.x, v.y)];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeDouble:_spring.mass forKey:@"mass"];
  [coder encodeDouble:_spring.stiffness forKey:@"stiffness"];
  [coder encodeDouble:_spring.mass > 0 ? _spring.c : _spring.damping forKey:@"damping"];
  [coder encodeCGPoint:CGPointMake(_velocity.dx, _velocity.dy) forKey:@"velocity"];
}
@end

// ---- The animator ----
@implementation UIViewPropertyAnimator {
  id<UITimingCurveProvider> _timing;
  double _duration, _delay;
  NSMutableArray *_blocks;       // [block, delay factor], run when the animator starts
  NSMutableArray *_completions;
  ApxClock *_clock;
  NSMutableArray<ApxChange *> *_changes;
  UIViewAnimatingState _state;
  BOOL _running, _reversed, _toStart;  // _toStart: the clock's end is the start position (continued while reversed)
  UIViewAnimationOptions _options;
  dispatch_block_t _startLater;
  ApxTimer *_timer;
  UIViewPropertyAnimator *_self;  // lives while it runs
}
@synthesize timingParameters = _timing, duration = _duration, delay = _delay, state = _state, running = _running,
            userInteractionEnabled = _interaction, manualHitTestingEnabled = _manualHits,
            interruptible = _interruptible, scrubsLinearly = _linear, pausesOnCompletion = _pauses;
- (instancetype)init {
  return [self initWithDuration:0.2 timingParameters:[UICubicTimingParameters new]];
}
- (instancetype)initWithDuration:(NSTimeInterval)duration timingParameters:(id<UITimingCurveProvider>)parameters {
  if ((self = [super init])) {
    _timing = parameters;
    double settles = parameters.springTimingParameters ? parameters.springTimingParameters->_settles : 0;
    _duration = settles > 0 ? settles : duration;
    _interaction = _interruptible = _linear = YES;
    _blocks = [NSMutableArray array];
    _completions = [NSMutableArray array];
    _changes = [NSMutableArray array];
  }
  return self;
}
- (instancetype)initWithDuration:(NSTimeInterval)duration
                           curve:(UIViewAnimationCurve)curve
                      animations:(void (^)(void))block {
  self = [self initWithDuration:duration
               timingParameters:[[UICubicTimingParameters alloc] initWithAnimationCurve:curve]];
  if (block) [self addAnimations:block];
  return self;
}
- (instancetype)initWithDuration:(NSTimeInterval)duration
                   controlPoint1:(CGPoint)a
                   controlPoint2:(CGPoint)b
                      animations:(void (^)(void))block {
  self = [self initWithDuration:duration
               timingParameters:[[UICubicTimingParameters alloc] initWithControlPoint1:a controlPoint2:b]];
  if (block) [self addAnimations:block];
  return self;
}
- (instancetype)initWithDuration:(NSTimeInterval)duration dampingRatio:(CGFloat)ratio animations:(void (^)(void))block {
  self = [self initWithDuration:duration
               timingParameters:[[UISpringTimingParameters alloc] initWithDampingRatio:ratio]];
  if (block) [self addAnimations:block];
  return self;
}
+ (instancetype)runningPropertyAnimatorWithDuration:(NSTimeInterval)duration
                                              delay:(NSTimeInterval)delay
                                            options:(UIViewAnimationOptions)options
                                         animations:(void (^)(void))animations
                                         completion:(void (^)(UIViewAnimatingPosition finalPosition))completion {
  UIViewAnimationCurve curve = (UIViewAnimationCurve)((options >> 16) & 3);
  UIViewPropertyAnimator *a = [[self alloc] initWithDuration:duration curve:curve animations:animations];
  a->_options = options;
  if (completion) [a addCompletion:completion];
  [a startAnimationAfterDelay:delay];
  return a;
}
- (void)dealloc {
  if (_timer) apx_timer_stop(_timer);
}

// ---- What moves ----
- (ApxAnimState *)_apxStateFrom:(double)begin length:(double)length {
  ApxAnimState *s = [ApxAnimState new];
  s->_enabled = YES;
  s->_clock = _clock;
  s->_changes = _changes;
  s->_delay = begin;
  s->_duration = length;
  s->_options = _options | (_interaction ? UIViewAnimationOptionAllowUserInteraction : 0);
  UISpringTimingParameters *spring = _timing.springTimingParameters;
  UICubicTimingParameters *cubic = _timing.cubicTimingParameters;
  if (spring) s->_spring = spring->_spring;
  CGPoint a = cubic ? cubic.controlPoint1 : CGPointMake(0.42, 0),
          b = cubic ? cubic.controlPoint2 : CGPointMake(0.58, 1);
  s->_curve = [CAMediaTimingFunction functionWithControlPoints:a.x:a.y:b.x:b.y];
  return s;
}
- (void)_apxRun:(void (^)(void))block factor:(double)factor {
  double now = _state == UIViewAnimatingStateActive ? [_clock now] : 0, left = _duration - now;
  ApxAnimPush([self _apxStateFrom:now + left * factor length:fmax(1e-6, left * (1 - factor))]);
  block();
  ApxAnimPop();
}
- (void)addAnimations:(void (^)(void))block {
  [self addAnimations:block delayFactor:0];
}
- (void)addAnimations:(void (^)(void))block delayFactor:(CGFloat)factor {
  if (!block) return;
  if (_state == UIViewAnimatingStateStopped) {
    [NSException raise:NSInternalInconsistencyException
                format:@"It is an error to add animations to a stopped animator"];
  }
  if (_state == UIViewAnimatingStateActive) [self _apxRun:block factor:factor];
  else [_blocks addObject:@[ [block copy], @(factor) ]];
}
- (void)addCompletion:(void (^)(UIViewAnimatingPosition))completion {
  if (completion) [_completions addObject:[completion copy]];
}
- (void)_apxActivate {
  if (_state == UIViewAnimatingStateActive) return;
  _clock = [ApxClock new];
  _clock->_length = _duration;
  _state = UIViewAnimatingStateInactive;
  _toStart = NO;
  NSArray *blocks = _blocks;
  _blocks = [NSMutableArray array];
  for (NSArray *b in blocks) [self _apxRun:b[0] factor:[b[1] doubleValue]];
  _state = UIViewAnimatingStateActive;
  _self = self;
}

// ---- Time ----
static void animatorEnd(void *ctx) {
  UIViewPropertyAnimator *a = (__bridge UIViewPropertyAnimator *)ctx;
  a->_timer = NULL;
  [a _apxReachedEnd];
}
- (void)_apxSetRate:(double)rate {
  if (_timer) apx_timer_stop(_timer);
  _timer = NULL;
  if (!_clock) return;
  _clock->_time = [_clock now];
  _clock->_since = apx_now();
  // animscale: the clock runs faster or slower.
  _clock->_rate = rate == 0 ? 0 : ApxAnimScale > 0 ? rate / ApxAnimScale : rate * 1e6;
  _running = rate != 0;
  ApxCASetDirty();
  if (rate == 0) return;
  double left = (rate > 0 ? _clock->_length - _clock->_time : _clock->_time) / fabs(_clock->_rate);
  _timer = apx_timer_start(apx_now() + left, 0, animatorEnd, (__bridge void *)self);
}
- (void)_apxReachedEnd {
  _clock->_time = _clock->_rate > 0 ? _clock->_length : 0;
  _clock->_rate = 0;
  _running = NO;
  if (_pauses) return;
  BOOL atEnd = _clock->_time > 0;
  [self _apxFinishAt:atEnd != _toStart ? UIViewAnimatingPositionEnd : UIViewAnimatingPositionStart];
}
- (void)startAnimation {
  if (_state == UIViewAnimatingStateStopped) {
    [NSException raise:NSInternalInconsistencyException format:@"It is an error to start a stopped animator"];
  }
  [self _apxCancelDelay];
  [self _apxActivate];
  [self _apxSetRate:_reversed ? -1 : 1];
}
- (void)_apxCancelDelay {
  if (_startLater) dispatch_block_cancel(_startLater);
  _startLater = nil;
}
- (void)startAnimationAfterDelay:(NSTimeInterval)delay {
  if (delay <= 0) {
    [self startAnimation];
    return;
  }
  _delay = delay;
  // The changes are made now and what was there before is shown until the delay is over.
  [self _apxActivate];
  _running = YES;
  [self _apxCancelDelay];
  __weak UIViewPropertyAnimator *weak = self;
  _startLater = dispatch_block_create(0, ^{ [weak startAnimation]; });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * ApxAnimScale * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), _startLater);
}
- (void)pauseAnimation {
  if (_state == UIViewAnimatingStateStopped) {
    [NSException raise:NSInternalInconsistencyException format:@"It is an error to pause a stopped animator"];
  }
  [self _apxCancelDelay];
  [self _apxActivate];
  [self _apxSetRate:0];
}
- (double)_apxProgressAt:(double)time {
  UISpringTimingParameters *spring = _timing.springTimingParameters;
  if (spring) {
    CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:@"opacity"];
    ApxAnimState *s = [self _apxStateFrom:0 length:_clock->_length];
    ApxAnimTimed(s, a, nil);
    return [a _apxValueAt:time];
  }
  CGPoint a = _timing.cubicTimingParameters.controlPoint1, b = _timing.cubicTimingParameters.controlPoint2;
  return
      [[CAMediaTimingFunction functionWithControlPoints:a.x:a.y:b.x:b.y] _apxSolve:time / fmax(1e-9, _clock->_length)];
}
- (CGFloat)fractionComplete {
  if (!_clock || _state == UIViewAnimatingStateInactive) return 0;
  double t = [_clock now], f = t <= 0                 ? 0
                               : t >= _clock->_length ? 1
                               : _linear              ? [self _apxProgressAt:t]
                                                      : t / _clock->_length;
  return _toStart ? 1 - f : f;
}
- (void)setFractionComplete:(CGFloat)fraction {
  if (_state == UIViewAnimatingStateStopped) return;
  [self pauseAnimation];
  double f = fmin(1, fmax(0, _toStart ? 1 - fraction : fraction)), t = f * _clock->_length;
  if (_linear && f > 0 && f < 1) {  // the moment at which the curve has come this far
    double lo = 0, hi = _clock->_length, step = hi / 64;
    for (double x = step; x < hi; x += step) {
      if ([self _apxProgressAt:x] >= f) {
        hi = x;
        break;
      }
      lo = x;
    }
    for (int i = 0; i < 30; i++) {
      t = (lo + hi) / 2;
      if ([self _apxProgressAt:t] < f) lo = t;
      else hi = t;
    }
  }
  _clock->_time = t;
  ApxCASetDirty();
}
- (BOOL)isReversed {
  return _reversed;
}
- (void)setReversed:(BOOL)reversed {
  if (reversed == _reversed) return;
  _reversed = reversed;
  if (_clock && _clock->_rate != 0) [self _apxSetRate:_clock->_rate > 0 ? -1 : 1];
}
- (void)continueAnimationWithTimingParameters:(id<UITimingCurveProvider>)parameters durationFactor:(CGFloat)factor {
  if (_state != UIViewAnimatingStateActive) return;
  if (!parameters && factor <= 0) {
    [self startAnimation];
    return;
  }
  [self _apxSetRate:0];
  double f = self.fractionComplete, left = factor > 0 ? factor * _duration : (_reversed ? f : 1 - f) * _duration;
  if (parameters) _timing = parameters;
  // What is shown now becomes the start of new animations that end where the animator was going.
  ApxClock *clock = [ApxClock new];
  clock->_length = fmax(0.001, left);
  for (ApxChange *c in _changes) {
    id shown = ApxLayerValue(ApxLayerForRender(c->_layer, apx_now()), c->_key), target = _reversed ? c->_from : c->_to;
    [c->_layer removeAnimationForKey:c->_animKey];
    if (!shown) continue;
    ApxAnimState *s = [self _apxStateFrom:0 length:clock->_length];
    CABasicAnimation *a = s->_spring.on ? [CASpringAnimation animationWithKeyPath:c->_key]
                                        : [CABasicAnimation animationWithKeyPath:c->_key];
    a.fromValue = shown;
    a.toValue = target;
    CAAnimation *timed = ApxAnimTimed(s, a, c->_layer);
    timed->_apxClock = clock;
    timed->_apxDone = ^(BOOL finished) {};
    timed->_apxTouchThrough = _interaction;
    [c->_layer addAnimation:timed forKey:c->_animKey];
  }
  _clock = clock;
  _toStart = _reversed;
  [self _apxSetRate:1];
}

// ---- The end ----
- (void)stopAnimation:(BOOL)withoutFinishing {
  if (_state != UIViewAnimatingStateActive) return;
  [self _apxCancelDelay];
  [self _apxSetRate:0];
  // Views stay where they are.
  [self _apxSettleAt:UIViewAnimatingPositionCurrent];
  if (withoutFinishing) {
    [_completions removeAllObjects];
    [_changes removeAllObjects];
    _state = UIViewAnimatingStateInactive;
    _self = nil;
  } else {
    _state = UIViewAnimatingStateStopped;
  }
}
- (void)_apxSettleAt:(UIViewAnimatingPosition)position {
  NSArray<ApxChange *> *changes =
      position == UIViewAnimatingPositionEnd ? _changes : _changes.reverseObjectEnumerator.allObjects;
  NSMutableArray *values = [NSMutableArray array];
  for (ApxChange *c in changes) {
    id v = position == UIViewAnimatingPositionEnd     ? c->_to
           : position == UIViewAnimatingPositionStart ? c->_from
                                                      : ApxLayerValue(ApxLayerForRender(c->_layer, apx_now()), c->_key);
    [values addObject:v ?: [NSNull null]];
  }
  [UIView performWithoutAnimation:^{
    [changes enumerateObjectsUsingBlock:^(ApxChange *c, NSUInteger i, BOOL *stop) {
      [c->_layer removeAnimationForKey:c->_animKey];
      // At the end the model has its value already, or a later one of the app's.
      if (position != UIViewAnimatingPositionEnd && values[i] != [NSNull null])
        [c->_layer setValue:values[i] forKeyPath:c->_key];
    }];
  }];
}
- (void)_apxFinishAt:(UIViewAnimatingPosition)position {
  UIViewPropertyAnimator *keep = self;
  if (_state == UIViewAnimatingStateStopped) {  // the views were left where they were
    if (position != UIViewAnimatingPositionCurrent) {
      [UIView performWithoutAnimation:^{
        NSEnumerator *all = position == UIViewAnimatingPositionEnd ? keep->_changes.objectEnumerator
                                                                   : keep->_changes.reverseObjectEnumerator;
        for (ApxChange *c in all) {
          id v = position == UIViewAnimatingPositionEnd ? c->_to : c->_from;
          if (v) [c->_layer setValue:v forKeyPath:c->_key];
        }
      }];
    }
  } else {
    [self _apxSettleAt:position];
  }
  if (_timer) apx_timer_stop(_timer);
  _timer = NULL;
  [_changes removeAllObjects];
  _state = UIViewAnimatingStateInactive;
  _running = NO;
  _clock = nil;
  NSArray *done = [_completions copy];
  [_completions removeAllObjects];
  _self = nil;
  for (void (^block)(UIViewAnimatingPosition) in done) block(position);
}
- (void)finishAnimationAtPosition:(UIViewAnimatingPosition)position {
  if (_state != UIViewAnimatingStateStopped) {
    [NSException raise:NSInternalInconsistencyException
                format:@"finishAnimationAtPosition: should only be called on a stopped animator!"];
  }
  [self _apxFinishAt:position];
}
- (id)copyWithZone:(NSZone *)zone {
  UIViewPropertyAnimator *c = [[[self class] alloc] initWithDuration:_duration timingParameters:_timing];
  [c->_blocks addObjectsFromArray:_blocks];
  return c;
}
@end
