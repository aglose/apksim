// The effects of symbols for Objective-C. They look as Swift's do (overlays/UIKit/SymbolEffects.swift): all layers move as one, but for those that
// light up in turn. UNDOCUMENTED: how far and how fast.
#import "Bars_Private.h"
#import <UIKit/NSSymbolEffect.h>
#import <objc/runtime.h>

@interface NSSymbolEffectOptionsRepeatBehavior () {
 @public
  NSInteger _count;  // 0: for ever
  double _delay;
}
@end
@implementation NSSymbolEffectOptionsRepeatBehavior
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)behaviorContinuous { return [self behaviorPeriodicWithCount:0 delay:0]; }
+ (instancetype)behaviorPeriodic { return [self behaviorPeriodicWithCount:0 delay:0]; }
+ (instancetype)behaviorPeriodicWithCount:(NSInteger)count { return [self behaviorPeriodicWithCount:MAX(1, count) delay:0]; }
+ (instancetype)behaviorPeriodicWithDelay:(double)delay { return [self behaviorPeriodicWithCount:0 delay:delay]; }
+ (instancetype)behaviorPeriodicWithCount:(NSInteger)count delay:(double)delay {
  NSSymbolEffectOptionsRepeatBehavior *b = [[self alloc] _apxInit];
  b->_count = MAX(0, count), b->_delay = isfinite(delay) ? MAX(0, delay) : 0;
  return b;
}
- (instancetype)_apxInit __attribute__((objc_method_family(init))) { return [super init]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self.class behaviorPeriodicWithCount:[c decodeIntegerForKey:@"count"] delay:[c decodeDoubleForKey:@"delay"]];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInteger:_count forKey:@"count"], [c encodeDouble:_delay forKey:@"delay"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(NSSymbolEffectOptionsRepeatBehavior *)o { return [o isKindOfClass:NSSymbolEffectOptionsRepeatBehavior.class] && o->_count == _count && o->_delay == _delay; }
- (NSUInteger)hash { return (NSUInteger)_count; }
@end

@interface NSSymbolEffectOptions () {
 @public
  double _speed;
  NSInteger _again;  // -1: as is usual for the effect, 0: for ever
  double _delay;
}
@end
@implementation NSSymbolEffectOptions
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_apxInit __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _speed = 1, _again = -1;
  return self;
}
+ (instancetype)options { return [[self alloc] _apxInit]; }
- (instancetype)_apxWith:(void (^)(NSSymbolEffectOptions *o))change {
  NSSymbolEffectOptions *o = [[self.class alloc] _apxInit];
  o->_speed = _speed, o->_again = _again, o->_delay = _delay;
  change(o);
  return o;
}
- (instancetype)optionsWithRepeating { return [self _apxWith:^(NSSymbolEffectOptions *o) { o->_again = 0, o->_delay = 0; }]; }
- (instancetype)optionsWithNonRepeating { return [self optionsWithRepeatCount:1]; }
- (instancetype)optionsWithRepeatCount:(NSInteger)count { return [self _apxWith:^(NSSymbolEffectOptions *o) { o->_again = MAX(1, count), o->_delay = 0; }]; }
- (instancetype)optionsWithSpeed:(double)speed { return [self _apxWith:^(NSSymbolEffectOptions *o) { o->_speed = speed > 0 && isfinite(speed) ? speed : 1; }]; }
- (instancetype)optionsWithRepeatBehavior:(NSSymbolEffectOptionsRepeatBehavior *)b {
  return [self _apxWith:^(NSSymbolEffectOptions *o) { o->_again = b->_count, o->_delay = b->_delay; }];
}
+ (instancetype)optionsWithRepeating { return [self.options optionsWithRepeating]; }
+ (instancetype)optionsWithNonRepeating { return [self.options optionsWithNonRepeating]; }
+ (instancetype)optionsWithRepeatCount:(NSInteger)count { return [self.options optionsWithRepeatCount:count]; }
+ (instancetype)optionsWithSpeed:(double)speed { return [self.options optionsWithSpeed:speed]; }
+ (instancetype)optionsWithRepeatBehavior:(NSSymbolEffectOptionsRepeatBehavior *)b { return [self.options optionsWithRepeatBehavior:b]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSymbolEffectOptions *o = [[self _apxInit] optionsWithSpeed:[c decodeDoubleForKey:@"speed"]];
  double delay = [c decodeDoubleForKey:@"delay"];
  o->_again = MAX(-1, [c decodeIntegerForKey:@"again"]), o->_delay = isfinite(delay) ? MAX(0, delay) : 0;
  return o;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeDouble:_speed forKey:@"speed"], [c encodeInteger:_again forKey:@"again"], [c encodeDouble:_delay forKey:@"delay"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(NSSymbolEffectOptions *)o {
  return [o isKindOfClass:NSSymbolEffectOptions.class] && o->_speed == _speed && o->_again == _again && o->_delay == _delay;
}
- (NSUInteger)hash { return (NSUInteger)(_again + 1) * 31 + (NSUInteger)(_speed * 100); }
@end

// What effects and transitions are: the class says which one, and here is what was chosen of its variants.
@interface NSSymbolEffect () {
 @public
  NSSet<NSString *> *_kind;
}
+ (instancetype)_apxOf:(NSString *)kind;
- (instancetype)_apxAnd:(NSString *)kind without:(NSString *)other;
@end
@interface NSSymbolContentTransition () {
 @public
  NSSet<NSString *> *_kind;
}
+ (instancetype)_apxOf:(NSString *)kind;
- (instancetype)_apxAnd:(NSString *)kind without:(NSString *)other;
@end
#define VALUE(type)                                                                                                                          \
  +(BOOL)supportsSecureCoding { return YES; }                                                                                                \
  +(instancetype)_apxOf : (NSString *)s {                                                                                                    \
    type *e = [[self alloc] _apxInit];                                                                                                       \
    e->_kind = s ? [NSSet setWithObject:s] : [NSSet set];                                                                                    \
    return e;                                                                                                                                \
  }                                                                                                                                          \
  -(instancetype)_apxInit __attribute__((objc_method_family(init))) { return [super init]; }                                                 \
  -(instancetype)_apxAnd : (NSString *)s without : (NSString *)other {                                                                       \
    type *e = [[self.class alloc] _apxInit];                                                                                                 \
    NSMutableSet *all = [_kind mutableCopy];                                                                                                 \
    [all addObject:s];                                                                                                                       \
    if (other) [all removeObject:other];                                                                                                     \
    e->_kind = all;                                                                                                                          \
    return e;                                                                                                                                \
  }                                                                                                                                          \
  -(instancetype)initWithCoder : (NSCoder *)c {                                                                                              \
    if ((self = [self _apxInit])) _kind = [c decodeObjectOfClasses:[NSSet setWithObjects:NSSet.class, NSString.class, nil] forKey:@"kind"] ?: [NSSet set]; \
    return self;                                                                                                                             \
  }                                                                                                                                          \
  -(void)encodeWithCoder : (NSCoder *)c { [c encodeObject:_kind forKey:@"kind"]; }                                                           \
  -(id)copyWithZone : (NSZone *)zone { return self; }                                                                                        \
  -(BOOL)isEqual : (type *)o { return [o class] == self.class && [o->_kind isEqual:_kind]; }                                                 \
  -(NSUInteger)hash { return _kind.hash; }
@implementation NSSymbolEffect
VALUE(NSSymbolEffect)
@end
@implementation NSSymbolContentTransition
VALUE(NSSymbolContentTransition)
@end
#define MAKES(name, kind) +(instancetype)name { return [self _apxOf:kind]; }
#define VARIES(name, kind, other) -(instancetype)name { return [self _apxAnd:kind without:other]; }
#define SCOPE VARIES(effectWithByLayer, @"byLayer", @"wholeSymbol") VARIES(effectWithWholeSymbol, @"wholeSymbol", @"byLayer")
@implementation NSSymbolPulseEffect
MAKES(effect, nil) SCOPE
@end
@implementation NSSymbolBounceEffect
MAKES(effect, nil) MAKES(bounceUpEffect, @"up") MAKES(bounceDownEffect, @"down") SCOPE
@end
@implementation NSSymbolVariableColorEffect
MAKES(effect, nil)
VARIES(effectWithIterative, @"iterative", @"cumulative") VARIES(effectWithCumulative, @"cumulative", @"iterative")
VARIES(effectWithReversing, @"reversing", @"nonReversing") VARIES(effectWithNonReversing, @"nonReversing", @"reversing")
VARIES(effectWithHideInactiveLayers, @"hideInactiveLayers", @"dimInactiveLayers") VARIES(effectWithDimInactiveLayers, @"dimInactiveLayers", @"hideInactiveLayers")
@end
@implementation NSSymbolScaleEffect
MAKES(effect, nil) MAKES(scaleUpEffect, @"up") MAKES(scaleDownEffect, @"down") SCOPE
@end
@implementation NSSymbolAppearEffect
MAKES(effect, nil) MAKES(appearUpEffect, @"up") MAKES(appearDownEffect, @"down") SCOPE
@end
@implementation NSSymbolDisappearEffect
MAKES(effect, nil) MAKES(disappearUpEffect, @"up") MAKES(disappearDownEffect, @"down") SCOPE
@end
@implementation NSSymbolBreatheEffect
MAKES(effect, nil) MAKES(breathePulseEffect, @"pulse") MAKES(breathePlainEffect, @"plain") SCOPE
@end
@implementation NSSymbolRotateEffect
MAKES(effect, nil) MAKES(rotateClockwiseEffect, @"clockwise") MAKES(rotateCounterClockwiseEffect, @"counterClockwise") SCOPE
@end
@implementation NSSymbolWiggleEffect
MAKES(effect, nil) MAKES(wiggleClockwiseEffect, @"clockwise") MAKES(wiggleCounterClockwiseEffect, @"counterClockwise")
MAKES(wiggleLeftEffect, @"left") MAKES(wiggleRightEffect, @"right") MAKES(wiggleUpEffect, @"up") MAKES(wiggleDownEffect, @"down")
MAKES(wiggleForwardEffect, @"forward") MAKES(wiggleBackwardEffect, @"backward") SCOPE
+ (instancetype)wiggleCustomAngleEffect:(double)angle { return [self _apxOf:[NSString stringWithFormat:@"angle %g", angle]]; }
@end
@implementation NSSymbolDrawOnEffect
MAKES(effect, nil) SCOPE VARIES(effectWithIndividually, @"individually", nil)
@end
@implementation NSSymbolDrawOffEffect
MAKES(effect, nil) SCOPE VARIES(effectWithIndividually, @"individually", nil)
VARIES(effectWithReversed, @"reversed", @"nonReversed") VARIES(effectWithNonReversed, @"nonReversed", @"reversed")
@end
@implementation NSSymbolAutomaticContentTransition
MAKES(transition, nil)
@end
@implementation NSSymbolMagicReplaceContentTransition
@end
@implementation NSSymbolReplaceContentTransition
MAKES(transition, nil) MAKES(replaceDownUpTransition, @"downUp") MAKES(replaceUpUpTransition, @"upUp") MAKES(replaceOffUpTransition, @"offUp")
VARIES(transitionWithByLayer, @"byLayer", @"wholeSymbol") VARIES(transitionWithWholeSymbol, @"wholeSymbol", @"byLayer")
+ (NSSymbolMagicReplaceContentTransition *)magicTransitionWithFallback:(NSSymbolReplaceContentTransition *)fallback {
  NSSymbolMagicReplaceContentTransition *t = [NSSymbolMagicReplaceContentTransition _apxOf:nil];
  t->_kind = fallback->_kind ?: t->_kind;
  return t;
}
@end

@implementation UISymbolEffectCompletionContext
- (instancetype)_apxInitWithSender:(id)sender effect:(NSSymbolEffect *)effect transition:(NSSymbolContentTransition *)transition __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _sender = sender, _effect = effect, _contentTransition = transition, _finished = YES;
  return self;
}
@end

@implementation UISymbolContentTransition (NSSymbolEffects)
+ (instancetype)transitionWithContentTransition:(NSSymbolContentTransition *)t { return [self transitionWithContentTransition:t options:NSSymbolEffectOptions.options]; }
+ (instancetype)transitionWithContentTransition:(NSSymbolContentTransition *)t options:(NSSymbolEffectOptions *)o {
  return [[self alloc] initWith_apxStart:[t->_kind containsObject:@"upUp"] ? 1.4 : .6 speed:o->_speed effect:@[ t, o ]];
}
- (NSArray *)_apxPair { return [self._apxEffect isKindOfClass:NSArray.class] ? self._apxEffect : nil; }  // else one of Swift's
- (NSSymbolContentTransition *)contentTransition { return self._apxPair.firstObject ?: NSSymbolAutomaticContentTransition.transition; }
- (NSSymbolEffectOptions *)options { return self._apxPair.lastObject ?: NSSymbolEffectOptions.options; }
@end
@implementation UIBarButtonItem (NSSymbolEffects)
- (void)setSymbolImage:(UIImage *)image withContentTransition:(NSSymbolContentTransition *)t { [self setSymbolImage:image withContentTransition:t options:NSSymbolEffectOptions.options]; }
- (void)setSymbolImage:(UIImage *)image withContentTransition:(NSSymbolContentTransition *)t options:(NSSymbolEffectOptions *)o {
  [self _apxSetSymbolImage:image transition:[UISymbolContentTransition transitionWithContentTransition:t options:o]];
}
@end

// ---- On an image view ----

static const char kAdded, kLights;  // {class name: effect} of what stays until it is removed; the effect that lights up the layers
@implementation UIImageView (NSSymbolEffects)
- (NSMutableDictionary<NSString *, NSSymbolEffect *> *)_apxAddedEffects {
  NSMutableDictionary *all = objc_getAssociatedObject(self, &kAdded);
  if (!all) objc_setAssociatedObject(self, &kAdded, all = [NSMutableDictionary dictionary], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return all;
}
- (void)_apxTell:(UISymbolEffectCompletion)done after:(double)time effect:(NSSymbolEffect *)e transition:(NSSymbolContentTransition *)t {
  if (!done) return;
  __weak UIImageView *me = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(time * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    done([[UISymbolEffectCompletionContext alloc] _apxInitWithSender:me effect:e transition:t]);
  });
}
// The state that such an effect leaves the symbol in, until it is removed.
- (void)_apxStay:(NSString *)path value:(double)value animated:(BOOL)animated {
  if (animated) {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:path];
    a.fromValue = [self.layer valueForKeyPath:path], a.toValue = @(value), a.duration = .3;
    [self.layer addAnimation:a forKey:[@"symbolState." stringByAppendingString:path]];
  }
  [self.layer setValue:@(value) forKeyPath:path];
}
- (void)_apxEndLights {
  objc_setAssociatedObject(self, &kLights, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  self._apxImageChanged = nil;
  [self stopAnimating];
  self.animationImages = nil;
}
// The layers one after the other. -1: the symbol has none.
- (double)_apxLight:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o {
  double step = .25 / MAX(.01, o->_speed);
  BOOL endless = o->_again <= 0;
  NSArray *(^frames)(UIImage *) = ^NSArray *(UIImage *image) {
    NSArray *each = [image _apxFramesOfLayers:([e->_kind containsObject:@"hideInactiveLayers"] ? 1 : 0) | ([e->_kind containsObject:@"cumulative"] ? 0 : 2)];
    if (!each) return nil;
    NSMutableArray *all = [each mutableCopy];
    if ([e->_kind containsObject:@"reversing"])
      for (NSInteger i = (NSInteger)each.count - 2; i > 0; i--) [all addObject:each[(NSUInteger)i]];
    for (int i = (int)ceil(MIN(o->_delay, 60) / step); i > 0 && all.count < 1000; i--) [all addObject:image];
    return all;
  };
  NSArray *all = frames(self.image);
  if (!all) return -1;
  void (^begin)(UIImageView *, NSArray *) = ^(UIImageView *v, NSArray *pictures) {
    [v stopAnimating];
    v.animationImages = pictures, v.animationDuration = step * pictures.count, v.animationRepeatCount = endless ? 0 : o->_again;
    [v startAnimating];
  };
  begin(self, all);
  objc_setAssociatedObject(self, &kLights, e, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  __weak UIImageView *me = self;
  self._apxImageChanged = ^{  // another image has other layers
    UIImageView *v = me;
    NSArray *next = v && (endless || v.isAnimating) ? frames(v.image) : nil;
    if (!next) [v _apxEndLights];
    else begin(v, next);
  };
  return endless ? INFINITY : self.animationDuration * self.animationRepeatCount;
}
// The seconds that it takes; infinity: until it is removed.
- (double)_apxPlay:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o key:(NSString *)key {
  BOOL (^has)(NSString *) = ^(NSString *s) { return [e->_kind containsObject:s]; };
  NSString *path = @"transform.scale";
  NSArray *values;
  double time = .6, angle = NAN;
  for (NSString *s in e->_kind) if ([s hasPrefix:@"angle "]) angle = [s substringFromIndex:6].doubleValue;
  if ([e isKindOfClass:NSSymbolBounceEffect.class]) values = has(@"down") ? @[ @1, @.8, @1.05, @1 ] : @[ @1, @1.2, @.95, @1 ];
  else if ([e isKindOfClass:NSSymbolPulseEffect.class]) path = @"opacity", values = @[ @1, @.35, @1 ], time = 1.2;
  else if ([e isKindOfClass:NSSymbolBreatheEffect.class]) values = @[ @1, @1.12, @1 ], time = 2;
  else if ([e isKindOfClass:NSSymbolRotateEffect.class]) path = @"transform.rotation.z", values = @[ @0, @(has(@"counterClockwise") ? -2 * M_PI : 2 * M_PI) ], time = 1.5;
  else if ([e isKindOfClass:NSSymbolWiggleEffect.class]) {
    BOOL upright = has(@"up") || has(@"down") || fabs(sin(angle * M_PI / 180)) > .71, level = has(@"left") || has(@"right") || has(@"forward") || has(@"backward") || isfinite(angle);
    BOOL back = has(@"up") || has(@"left") || has(@"backward") || (isfinite(angle) && (upright ? sin(angle * M_PI / 180) : cos(angle * M_PI / 180)) < 0) || has(@"counterClockwise");
    if (upright || level) path = upright ? @"transform.translation.y" : @"transform.translation.x", values = back ? @[ @0, @-3, @2, @-1, @0 ] : @[ @0, @3, @-2, @1, @0 ];
    else path = @"transform.rotation.z", values = back ? @[ @0, @-.2, @.15, @-.08, @0 ] : @[ @0, @.2, @-.15, @.08, @0 ];
  } else if ([e isKindOfClass:NSSymbolVariableColorEffect.class]) {
    double lights = [self _apxLight:e options:o];
    if (lights >= 0) return lights;
    path = @"opacity", values = @[ @1, @.5, @1 ], time = 1.2;  // a symbol without such layers is one layer
  } else return 0;
  CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:path];
  a.values = values, a.duration = time / MAX(.01, o->_speed);
  // Documented for a bounce: it is transitory. The others go on until they are removed, unless the options say how often.
  double count = o->_again > 0 ? (double)o->_again : o->_again < 0 && [e isKindOfClass:NSSymbolBounceEffect.class] ? 1 : INFINITY, one = a.duration + o->_delay;
  a.repeatCount = (float)count;
  if (o->_delay > 0 && count != 1) {  // the pause is a part of what repeats
    CAAnimationGroup *g = [CAAnimationGroup animation];
    a.repeatCount = 1, g.animations = @[ a ], g.duration = one, g.repeatCount = (float)count;
    [self.layer addAnimation:g forKey:key];
  } else [self.layer addAnimation:a forKey:key];
  return isinf(count) ? INFINITY : one * count - o->_delay;
}
static NSString *key_of(NSString *name) { return [@"addedEffect." stringByAppendingString:name]; }
// The time that it takes.
- (double)_apxTake:(NSString *)name animated:(BOOL)animated forNew:(BOOL)another {
  NSSymbolEffect *e = self._apxAddedEffects[name];
  if (!e) return 0;
  [self._apxAddedEffects removeObjectForKey:name];
  [self.layer removeAnimationForKey:key_of(name)];
  if (objc_getAssociatedObject(self, &kLights) == e) [self _apxEndLights];
  BOOL scaled = [e isKindOfClass:NSSymbolScaleEffect.class], hidden = [e isKindOfClass:NSSymbolDisappearEffect.class] || [e isKindOfClass:NSSymbolDrawOffEffect.class] || [e isKindOfClass:NSSymbolDrawOnEffect.class];
  if (another || !(scaled || hidden)) return 0;
  [self _apxStay:scaled ? @"transform.scale" : @"opacity" value:1 animated:animated];
  return animated ? .3 : 0;
}
- (void)addSymbolEffect:(NSSymbolEffect *)e { [self addSymbolEffect:e options:NSSymbolEffectOptions.options animated:YES completion:nil]; }
- (void)addSymbolEffect:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o { [self addSymbolEffect:e options:o animated:YES completion:nil]; }
- (void)addSymbolEffect:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o animated:(BOOL)animated { [self addSymbolEffect:e options:o animated:animated completion:nil]; }
- (void)addSymbolEffect:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o animated:(BOOL)animated completion:(UISymbolEffectCompletion)done {
  if (!e) return;
  o = o ?: NSSymbolEffectOptions.options;
  NSString *name = NSStringFromClass(e.class);
  [self _apxTake:name animated:NO forNew:YES];  // a new one of a kind takes the place of the one that is there
  double time = animated ? .3 : 0;
  if ([e isKindOfClass:NSSymbolScaleEffect.class]) {
    [self _apxStay:@"transform.scale" value:[e->_kind containsObject:@"down"] ? .8 : [e->_kind containsObject:@"up"] ? 1.25 : 1 animated:animated];
    self._apxAddedEffects[name] = e;
  } else if ([e isKindOfClass:NSSymbolDisappearEffect.class] || [e isKindOfClass:NSSymbolDrawOffEffect.class] || [e isKindOfClass:NSSymbolDrawOnEffect.class]) {
    [self _apxStay:@"opacity" value:0 animated:animated];
    self._apxAddedEffects[name] = e;
  } else if ([e isKindOfClass:NSSymbolAppearEffect.class]) {
    [self _apxStay:@"opacity" value:1 animated:animated];
  } else {
    self._apxAddedEffects[name] = e;
    time = [self _apxPlay:e options:o key:key_of(name)];
  }
  if (isfinite(time)) [self _apxTell:done after:time effect:e transition:nil];
}
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)e { [self removeSymbolEffectOfType:e options:NSSymbolEffectOptions.options animated:YES completion:nil]; }
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o { [self removeSymbolEffectOfType:e options:o animated:YES completion:nil]; }
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o animated:(BOOL)animated { [self removeSymbolEffectOfType:e options:o animated:animated completion:nil]; }
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)e options:(NSSymbolEffectOptions *)o animated:(BOOL)animated completion:(UISymbolEffectCompletion)done {
  if (e) [self _apxTell:done after:[self _apxTake:NSStringFromClass(e.class) animated:animated forNew:NO] effect:e transition:nil];
}
- (void)removeAllSymbolEffects { [self removeAllSymbolEffectsWithOptions:NSSymbolEffectOptions.options animated:YES]; }
- (void)removeAllSymbolEffectsWithOptions:(NSSymbolEffectOptions *)o { [self removeAllSymbolEffectsWithOptions:o animated:YES]; }
- (void)removeAllSymbolEffectsWithOptions:(NSSymbolEffectOptions *)o animated:(BOOL)animated {
  for (NSString *name in self._apxAddedEffects.allKeys) [self _apxTake:name animated:animated forNew:NO];
}
- (void)setSymbolImage:(UIImage *)image withContentTransition:(NSSymbolContentTransition *)t { [self setSymbolImage:image withContentTransition:t options:NSSymbolEffectOptions.options completion:nil]; }
- (void)setSymbolImage:(UIImage *)image withContentTransition:(NSSymbolContentTransition *)t options:(NSSymbolEffectOptions *)o { [self setSymbolImage:image withContentTransition:t options:o completion:nil]; }
- (void)setSymbolImage:(UIImage *)image withContentTransition:(NSSymbolContentTransition *)t options:(NSSymbolEffectOptions *)o completion:(UISymbolEffectCompletion)done {
  o = o ?: NSSymbolEffectOptions.options;
  BOOL moves = self.image && self.window;
  self.image = image;
  if (moves) [[UISymbolContentTransition transitionWithContentTransition:t options:o] _apxPlayOn:self];
  [self _apxTell:done after:moves ? .35 / MAX(.01, o->_speed) : 0 effect:nil transition:t];
}
@end
