// Animations of nodes, materials, lights and the rest: those of Core Animation and SCNAnimation, and the implicit ones of a transaction. Before a picture is
// drawn, every running animation gives its value for that time. A value is never left in the object: nodes keep it as what they show, others only while drawn.
#import "SceneKit_Private.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

@interface CAMediaTimingFunction (ApxSCN)
- (double)_apxSolve:(double)x;
@end
@interface CASpringAnimation (ApxSCN)
- (double)_apxValueAt:(double)t;
@end

// ---- Values ----
static int numbers(id v, double *n, const char **type) {  // the numbers of a value, up to 16; 0 for one that has none
  if ([v isKindOfClass:NSNumber.class]) return n[0] = [v doubleValue], *type = NULL, 1;
  if (![v isKindOfClass:NSValue.class]) return 0;
  const char *t = [v objCType];
  NSUInteger size = 0;
  NSGetSizeAndAlignment(t, &size, NULL);
  if (*t != '{' || size > 128) return 0;
  char kind = 0;
  for (const char *p = t; *p; p++) {  // names end with =, what is left are the kinds of the fields
    if (*p == '{') p = strchr(p, '=') ?: p;
    else if (*p == 'f' || *p == 'd') {
      if (kind && kind != *p) return 0;
      kind = *p;
    } else if (*p != '}') return 0;
  }
  int count = kind == 'f' ? (int)size / 4 : kind == 'd' ? (int)size / 8 : 0;
  union { float f[32]; double d[16]; } u;
  if (!count || count > 16) return 0;
  [v getValue:&u];
  for (int i = 0; i < count; i++) n[i] = kind == 'f' ? u.f[i] : u.d[i];
  *type = t;
  if (kind == 'd' && count == 16) *type = @encode(SCNMatrix4);  // a CATransform3D
  return count;
}
static id value(const double *n, int count, const char *type) {
  if (!type) return @(n[0]);
  union { float f[16]; double d[16]; } u;
  BOOL small = strchr(strchr(type, '=') ?: type, 'f') != NULL;
  for (int i = 0; i < count; i++) {
    if (small) u.f[i] = n[i];
    else u.d[i] = n[i];
  }
  return [NSValue valueWithBytes:&u objCType:type];
}
static BOOL isColor(id v) { return v && ([v isKindOfClass:UIColor.class] || CFGetTypeID((__bridge CFTypeRef)v) == CGColorGetTypeID()); }
static UIColor *asColor(id v) { return [v isKindOfClass:UIColor.class] ? v : [UIColor colorWithCGColor:(__bridge CGColorRef)v]; }
id ApxSCNMix(id a, id b, double t, NSString *key) {
  if (!a || !b) return b ?: a;
  if (isColor(a) && isColor(b)) {
    CGFloat p[4] = {0, 0, 0, 1}, q[4] = {0, 0, 0, 1};
    [asColor(a) getRed:p green:p + 1 blue:p + 2 alpha:p + 3];
    [asColor(b) getRed:q green:q + 1 blue:q + 2 alpha:q + 3];
    for (int i = 0; i < 4; i++) p[i] = MIN(1, MAX(0, p[i] + (q[i] - p[i]) * t));
    return [UIColor colorWithRed:p[0] green:p[1] blue:p[2] alpha:p[3]];
  }
  double p[16], q[16];
  const char *ta = NULL, *tb = NULL;
  int n = numbers(a, p, &ta);
  if (!n || numbers(b, q, &tb) != n) return t < 1 ? a : b;
  if (n == 16) {
    M4 m[2];
    for (int i = 0; i < 16; i++) ((float *)&m[0])[i] = p[i], ((float *)&m[1])[i] = q[i];
    ApxPlace x = ApxSCNParts(m[0]), y = ApxSCNParts(m[1]);
    return [NSValue valueWithSCNMatrix4:M4To(ApxSCNCompose(x.position + (y.position - x.position) * (float)t, simd_slerp(x.turn, y.turn, t), x.scale + (y.scale - x.scale) * (float)t))];
  }
  if (n == 4 && ([key hasSuffix:@"rientation"] || [key hasSuffix:@"rotation"])) {
    simd_quatf x = {{p[0], p[1], p[2], p[3]}}, y = {{q[0], q[1], q[2], q[3]}};
    if ([key hasSuffix:@"rotation"]) {  // about one axis the angle is what changes, so that it may go round more than once
      V3 u = apx_unit((V3){p[0], p[1], p[2]}, (V3){0, 0, 0}), v = apx_unit((V3){q[0], q[1], q[2]}, (V3){0, 0, 0});
      if (p[3] == 0 || simd_length_squared(u) == 0) u = v, p[3] = 0;
      if (q[3] == 0 || simd_length_squared(v) == 0) v = u, q[3] = 0;
      if (simd_dot(u, v) > 0.99999f || simd_length_squared(u) == 0) return [NSValue valueWithSCNVector4:(SCNVector4){v.x, v.y, v.z, p[3] + (q[3] - p[3]) * t}];
      simd_quatf r = simd_slerp(simd_quaternion((float)p[3], u), simd_quaternion((float)q[3], v), t);
      float angle = simd_angle(r);
      V3 axis = apx_unit(simd_imag(r), (V3){0, 1, 0});
      return [NSValue valueWithSCNVector4:(SCNVector4){axis.x, axis.y, axis.z, angle}];
    }
    if (simd_length(x) > 0 && simd_length(y) > 0) return [NSValue valueWithSCNVector4:SCNVector4FromFloat4(simd_slerp(x, y, t).vector)];
  }
  for (int i = 0; i < n; i++) p[i] += (q[i] - p[i]) * t;
  return value(p, n, ta);
}
static id sum(id a, id b, double times) {  // a + b * times
  double p[16], q[16];
  const char *ta = NULL, *tb = NULL;
  int n = a ? numbers(a, p, &ta) : 0;
  if (!n || !b || numbers(b, q, &tb) != n) return times ? b ?: a : a;
  if (n == 16 && times == 1) {
    SCNMatrix4 x = [a SCNMatrix4Value], y = [b SCNMatrix4Value];
    return [NSValue valueWithSCNMatrix4:SCNMatrix4Mult(y, x)];
  }
  for (int i = 0; i < n; i++) p[i] += q[i] * times;
  return value(p, n, ta);
}

// ---- Key paths ----
// The object and the property that a path ends at. A number of a vector (position.x, eulerAngles.y) is told by `part`, a place in an array (weights[0]) by `index`.
typedef struct { __unsafe_unretained id object; __unsafe_unretained NSString *key; int part, index; } ApxTarget;
static int partOf(NSString *name) {
  static NSString *const all[] = {@"x", @"y", @"z", @"w"};
  for (int i = 0; i < 4; i++) if ([name isEqualToString:all[i]]) return i;
  return -1;
}
static id item(id object, NSString *step) {  // one step of a path, which may have a place in brackets
  NSRange r = [step rangeOfString:@"["];
  @try {
    if (r.location == NSNotFound && [object isKindOfClass:NSArray.class]) {  // filters of a node go by their names
      for (id one in object) if ([one respondsToSelector:@selector(name)] && [[one name] isEqual:step]) return one;
      return nil;
    }
    if (r.location == NSNotFound) return [object valueForKey:step];
    id all = [object valueForKey:[step substringToIndex:r.location]];
    NSUInteger i = MAX(0, [step substringFromIndex:r.location + 1].integerValue);
    return [all isKindOfClass:NSArray.class] && i < [all count] ? all[i] : nil;
  } @catch (NSException *e) { return nil; }
}
static BOOL find(id object, NSString *path, ApxTarget *t, NSMutableArray *keep) {
  if ([path hasPrefix:@"/"]) {  // the name of a node below, and a path from there
    NSRange dot = [path rangeOfString:@"."];
    if (dot.location == NSNotFound || ![object isKindOfClass:SCNNode.class]) return NO;
    NSString *name = [path substringWithRange:NSMakeRange(1, dot.location - 1)];
    object = [[object name] isEqualToString:name] ? object : [object childNodeWithName:name recursively:YES];
    path = [path substringFromIndex:dot.location + 1];
  }
  NSArray<NSString *> *steps = [path componentsSeparatedByString:@"."];
  *t = (ApxTarget){nil, nil, -1, -1};
  if (steps.count > 1 && partOf(steps.lastObject) >= 0) t->part = partOf(steps.lastObject), steps = [steps subarrayWithRange:NSMakeRange(0, steps.count - 1)];
  if (steps.count > 16) return NO;
  for (NSUInteger i = 0; i + 1 < steps.count && object; i++) object = item(object, steps[i]);
  NSString *key = steps.lastObject;
  NSRange r = [key rangeOfString:@"["];
  if (r.location != NSNotFound) t->index = MAX(0, [key substringFromIndex:r.location + 1].intValue), key = [key substringToIndex:r.location];
  if (!object || !key.length) return NO;
  [keep addObject:object], [keep addObject:key];
  t->object = object, t->key = key;
  return YES;
}
static id get(ApxTarget t) {
  id v = nil;
  @try { v = [t.object valueForKey:t.key]; } @catch (NSException *e) { return nil; }
  if (t.index >= 0) v = [v isKindOfClass:NSArray.class] && t.index < (NSInteger)[v count] ? v[t.index] : nil;
  if (t.part < 0) return v;
  double n[16];
  const char *type;
  int count = numbers(v, n, &type);
  return t.part < count ? @(n[t.part]) : nil;
}
static _Thread_local int quiet;
static void set(ApxTarget t, id v) {
  quiet++;
  @try {
    if (t.part >= 0) {
      double n[16];
      const char *type;
      id whole = [t.object valueForKey:t.key];
      int count = numbers(whole, n, &type);
      if (t.part < count && [v isKindOfClass:NSNumber.class]) n[t.part] = [v doubleValue], [t.object setValue:value(n, count, type) forKey:t.key];
    } else if (t.index >= 0) {
      NSMutableArray *all = [[t.object valueForKey:t.key] mutableCopy];
      if (v && t.index < (NSInteger)all.count) all[t.index] = v, [t.object setValue:all forKey:t.key];
    } else [t.object setValue:v forKey:t.key];
  } @catch (NSException *e) {}  // no such property, or not one of this kind
  quiet--;
}

// ---- Classes ----
#define TIED(name) objc_getAssociatedObject(self, @selector(name))
#define TIE(name, v) objc_setAssociatedObject(self, @selector(name), v, OBJC_ASSOCIATION_COPY_NONATOMIC)
@implementation CAAnimation (SceneKitAdditions)
+ (CAAnimation *)animationWithSCNAnimation:(SCNAnimation *)animation { return [[animation valueForKey:@"_apxCore"] copy]; }
- (BOOL)usesSceneTimeBase { return [TIED(usesSceneTimeBase) boolValue]; }
- (void)setUsesSceneTimeBase:(BOOL)v { TIE(usesSceneTimeBase, @(v)); }
- (CGFloat)fadeInDuration { return [TIED(fadeInDuration) doubleValue]; }
- (void)setFadeInDuration:(CGFloat)v { TIE(fadeInDuration, @(v)); }
- (CGFloat)fadeOutDuration { return [TIED(fadeOutDuration) doubleValue]; }
- (void)setFadeOutDuration:(CGFloat)v { TIE(fadeOutDuration, @(v)); }
- (NSArray<SCNAnimationEvent *> *)animationEvents { return TIED(animationEvents); }
- (void)setAnimationEvents:(NSArray<SCNAnimationEvent *> *)v { TIE(animationEvents, v); }
@end

@implementation SCNAnimationEvent {
 @package
  double _time;
  SCNAnimationEventBlock _block;
}
+ (instancetype)animationEventWithKeyTime:(CGFloat)time block:(SCNAnimationEventBlock)block {
  SCNAnimationEvent *e = [self new];
  e->_time = time, e->_block = [block copy];
  return e;
}
@end

@implementation SCNTimingFunction {
 @package
  CAMediaTimingFunction *_curve;
}
+ (SCNTimingFunction *)functionWithCAMediaTimingFunction:(CAMediaTimingFunction *)curve {
  SCNTimingFunction *f = [self new];
  f->_curve = curve;
  return f;
}
+ (SCNTimingFunction *)functionWithTimingMode:(SCNActionTimingMode)mode {
  NSString *const names[] = {kCAMediaTimingFunctionLinear, kCAMediaTimingFunctionEaseIn, kCAMediaTimingFunctionEaseOut, kCAMediaTimingFunctionEaseInEaseOut};
  return [self functionWithCAMediaTimingFunction:[CAMediaTimingFunction functionWithName:names[mode & 3]]];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) _curve = [coder decodeObjectOfClass:CAMediaTimingFunction.class forKey:@"curve"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_curve forKey:@"curve"]; }
@end

static double lengthOf(CAAnimation *a) {  // of one round
  if (a.duration > 0) return a.duration;
  if ([a isKindOfClass:CASpringAnimation.class]) return ((CASpringAnimation *)a).settlingDuration;
  return 0.25;
}
@implementation SCNAnimation {  // its settings are those of the animation it holds
 @package
  CAAnimation *_apxCore;
}
- (instancetype)init { return [self _apxInitWithCore:[CABasicAnimation animation]]; }
- (instancetype)_apxInitWithCore:(CAAnimation *)core __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _apxCore = [core copy];
    _apxCore.usesSceneTimeBase = core.usesSceneTimeBase, _apxCore.fadeInDuration = core.fadeInDuration, _apxCore.fadeOutDuration = core.fadeOutDuration, _apxCore.animationEvents = core.animationEvents;
  }
  return self;
}
+ (SCNAnimation *)animationWithCAAnimation:(CAAnimation *)animation { return [[self alloc] _apxInitWithCore:animation]; }
+ (SCNAnimation *)animationWithContentsOfURL:(NSURL *)url {  // all that move in a file, as one
  SCNScene *scene = url ? [SCNScene sceneWithURL:url options:nil error:NULL] : nil;
  NSMutableArray *all = [NSMutableArray new];
  [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) {
    for (NSString *key in n.animationKeys) {
      CAAnimation *a = [[n animationForKey:key] copy];
      if (![a isKindOfClass:CAPropertyAnimation.class] || !n.name) continue;
      ((CAPropertyAnimation *)a).keyPath = [NSString stringWithFormat:@"/%@.%@", n.name, ((CAPropertyAnimation *)a).keyPath];
      [all addObject:a];
    }
  }];
  if (!all.count) return nil;
  CAAnimationGroup *g = [CAAnimationGroup animation];
  g.animations = all;
  for (CAAnimation *a in all) g.duration = MAX(g.duration, lengthOf(a));
  return [self animationWithCAAnimation:g];
}
+ (SCNAnimation *)animationNamed:(NSString *)name { return [self animationWithContentsOfURL:[NSBundle.mainBundle URLForResource:name withExtension:nil]]; }
- (CAPropertyAnimation *)_apxProperty { return [_apxCore isKindOfClass:CAPropertyAnimation.class] ? (id)_apxCore : nil; }
- (NSString *)keyPath { return self._apxProperty.keyPath; }
- (void)setKeyPath:(NSString *)v { self._apxProperty.keyPath = v; }
- (BOOL)isAdditive { return self._apxProperty.additive; }
- (void)setAdditive:(BOOL)v { self._apxProperty.additive = v; }
- (BOOL)isCumulative { return self._apxProperty.cumulative; }
- (void)setCumulative:(BOOL)v { self._apxProperty.cumulative = v; }
- (NSTimeInterval)duration { return _apxCore.duration; }
- (void)setDuration:(NSTimeInterval)v { _apxCore.duration = v; }
- (CGFloat)repeatCount { return _apxCore.repeatCount; }
- (void)setRepeatCount:(CGFloat)v { _apxCore.repeatCount = v; }
- (BOOL)autoreverses { return _apxCore.autoreverses; }
- (void)setAutoreverses:(BOOL)v { _apxCore.autoreverses = v; }
- (NSTimeInterval)startDelay { return _apxCore.beginTime; }
- (void)setStartDelay:(NSTimeInterval)v { _apxCore.beginTime = v; }
- (NSTimeInterval)timeOffset { return _apxCore.timeOffset; }
- (void)setTimeOffset:(NSTimeInterval)v { _apxCore.timeOffset = v; }
- (BOOL)fillsForward { return [_apxCore.fillMode isEqual:kCAFillModeForwards] || [_apxCore.fillMode isEqual:kCAFillModeBoth]; }
- (BOOL)fillsBackward { return [_apxCore.fillMode isEqual:kCAFillModeBackwards] || [_apxCore.fillMode isEqual:kCAFillModeBoth]; }
- (void)_apxFill:(BOOL)forward back:(BOOL)back { _apxCore.fillMode = forward ? back ? kCAFillModeBoth : kCAFillModeForwards : back ? kCAFillModeBackwards : kCAFillModeRemoved; }
- (void)setFillsForward:(BOOL)v { [self _apxFill:v back:self.fillsBackward]; }
- (void)setFillsBackward:(BOOL)v { [self _apxFill:self.fillsForward back:v]; }
- (BOOL)isRemovedOnCompletion { return _apxCore.removedOnCompletion; }
- (void)setRemovedOnCompletion:(BOOL)v { _apxCore.removedOnCompletion = v; }
- (NSTimeInterval)blendInDuration { return _apxCore.fadeInDuration; }
- (void)setBlendInDuration:(NSTimeInterval)v { _apxCore.fadeInDuration = v; }
- (NSTimeInterval)blendOutDuration { return _apxCore.fadeOutDuration; }
- (void)setBlendOutDuration:(NSTimeInterval)v { _apxCore.fadeOutDuration = v; }
- (NSArray<SCNAnimationEvent *> *)animationEvents { return _apxCore.animationEvents; }
- (void)setAnimationEvents:(NSArray<SCNAnimationEvent *> *)v { _apxCore.animationEvents = v; }
- (BOOL)usesSceneTimeBase { return _apxCore.usesSceneTimeBase; }
- (void)setUsesSceneTimeBase:(BOOL)v { _apxCore.usesSceneTimeBase = v; }
- (SCNTimingFunction *)timingFunction { return [SCNTimingFunction functionWithCAMediaTimingFunction:_apxCore.timingFunction ?: [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear]]; }
- (void)setTimingFunction:(SCNTimingFunction *)f { _apxCore.timingFunction = f ? f->_curve : nil; }
- (id)copyWithZone:(NSZone *)zone {
  SCNAnimation *a = [[self.class alloc] _apxInitWithCore:_apxCore];
  a.animationDidStart = _animationDidStart, a.animationDidStop = _animationDidStop, a.appliedOnCompletion = _appliedOnCompletion;
  return a;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self _apxInitWithCore:[coder decodeObjectOfClass:CAAnimation.class forKey:@"core"] ?: [CABasicAnimation animation]]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_apxCore forKey:@"core"]; }
@end

@implementation SCNAnimationPlayer {
 @package
  SCNAnimation *_animation;
  BOOL _stopped;
  double _leaving;  // how long it takes to fade out, once stopped
}
APX_ANIMATABLE
- (instancetype)init {
  if ((self = [super init])) _speed = _blendFactor = 1;
  return self;
}
+ (SCNAnimationPlayer *)animationPlayerWithAnimation:(SCNAnimation *)animation {
  SCNAnimationPlayer *p = [self new];
  p->_animation = animation;
  return p;
}
- (SCNAnimation *)animation { return _animation; }
APX_ANIMATED(CGFloat, blendFactor, setBlendFactor)
APX_ANIMATED(CGFloat, speed, setSpeed)
- (void)setPaused:(BOOL)v { _paused = v, ApxSCNChanged(); }
- (void)play { _stopped = _paused = NO, ApxSCNChanged(); }
- (void)stop { [self stopWithBlendOutDuration:0]; }
- (void)stopWithBlendOutDuration:(NSTimeInterval)duration { _stopped = YES, _leaving = duration, ApxSCNChanged(); }
- (id)copyWithZone:(NSZone *)zone {
  SCNAnimationPlayer *p = [self.class animationPlayerWithAnimation:[_animation copy]];
  p->_speed = _speed, p->_blendFactor = _blendFactor, p->_paused = _paused;
  return p;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) _animation = [coder decodeObjectOfClass:SCNAnimation.class forKey:@"animation"], _speed = [coder decodeDoubleForKey:@"speed"], _blendFactor = [coder decodeDoubleForKey:@"blendFactor"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_animation forKey:@"animation"], [coder encodeDouble:_speed forKey:@"speed"], [coder encodeDouble:_blendFactor forKey:@"blendFactor"]; }
@end

// ---- Running ----
@interface ApxSCNEntry : NSObject {  // one animation of one object
 @public
  NSString *_key;
  SCNAnimationPlayer *_player;
  double _went, _last, _added, _fade, _faded, _delay;  // _fade: how long it fades out, or -1
  BOOL _begun, _over, _removing;
  double _place;  // where it was in the last frame: rounds and a part of one
  id _from;       // of an implicit one, which has no player
  double _duration;
  CAMediaTimingFunction *_curve;
}
@end
@implementation ApxSCNEntry
@end
@interface ApxSCNAnimations () {
 @public
  __weak id _owner;
  NSMutableArray<ApxSCNEntry *> *_all;
  double _seen;
}
@end
static NSHashTable<ApxSCNAnimations *> *running;
unsigned ApxSCNChanges;
void ApxSCNChanged(void) {
  if (quiet) return;
  __atomic_add_fetch(&ApxSCNChanges, 1, __ATOMIC_RELAXED);
  static BOOL told;
  if (__atomic_exchange_n(&told, YES, __ATOMIC_ACQ_REL)) return;
  dispatch_async(dispatch_get_main_queue(), ^{ __atomic_store_n(&told, NO, __ATOMIC_RELEASE), [NSNotificationCenter.defaultCenter postNotificationName:@"ApxSCNChanged" object:nil]; });
}
void ApxSCNQuietly(void (^block)(void)) {
  quiet++;
  @try { block(); }
  @finally { quiet--; }
}
ApxSCNAnimations *ApxSCNAnimationsOf(id object, BOOL make) {
  static char key;
  APX_LOCKED {
    ApxSCNAnimations *a = objc_getAssociatedObject(object, &key);
    if (!a && make) {
      a = [ApxSCNAnimations new];
      a->_owner = object, a->_all = [NSMutableArray new];
      objc_setAssociatedObject(object, &key, a, OBJC_ASSOCIATION_RETAIN);
    }
    return a;
  }
}
@interface ApxSCNPending : NSObject {  // a value for something that is not a node
 @public
  id _object, _value, _old;
  NSString *_key;
  int _part, _index;
}
@end
@implementation ApxSCNPending
@end
static NSArray<ApxSCNPending *> *pending;  // a new list for each frame

void ApxSCNWillChange(id object, NSString *key) {
  if (quiet) return;
  ApxSCNChanged();
  double duration = SCNTransaction.animationDuration;
  if (!(duration > 0) || SCNTransaction.disableActions) return;
  id seen = nil;
  NSArray<ApxSCNPending *> *now;
  APX_LOCKED { now = pending; }
  for (ApxSCNPending *p in now) if (p->_object == object && p->_part < 0 && p->_index < 0 && [p->_key isEqualToString:key]) seen = p->_value;
  if (!seen) seen = [([object isKindOfClass:SCNNode.class] && ((SCNNode *)object)->_apxMoved ? [object presentationNode] : object) valueForKey:key];
  [ApxSCNAnimationsOf(object, YES) change:key from:seen];
}

@implementation ApxSCNAnimations
- (NSArray<ApxSCNEntry *> *)now { APX_LOCKED { return [_all copy]; } }
- (void)drop:(ApxSCNEntry *)e { APX_LOCKED { [_all removeObjectIdenticalTo:e]; } }
- (BOOL)active { return self.now.count > 0; }
- (ApxSCNEntry *)entry:(NSString *)key {
  for (ApxSCNEntry *e in self.now) if (e->_player && !e->_removing && [e->_key isEqualToString:key]) return e;
  return nil;
}
- (void)put:(ApxSCNEntry *)e {
  e->_added = CACurrentMediaTime(), e->_last = NAN, e->_fade = -1, e->_place = -1;
  APX_LOCKED {
    if (!running) running = [NSHashTable weakObjectsHashTable];
    [_all addObject:e];
    [running addObject:self];
  }
  ApxSCNChanged();
}
- (void)add:(id)animation forKey:(NSString *)key {
  SCNAnimation *a = [animation isKindOfClass:SCNAnimation.class] ? [animation copy] : [animation isKindOfClass:CAAnimation.class] ? [SCNAnimation animationWithCAAnimation:animation] : nil;
  if ([animation isKindOfClass:SCNAnimationPlayer.class]) return [self addPlayer:animation forKey:key];
  if (a) [self addPlayer:[SCNAnimationPlayer animationPlayerWithAnimation:a] forKey:key];
}
- (void)addPlayer:(SCNAnimationPlayer *)player forKey:(NSString *)key {
  if (!player) return;
  if (key) [self removeKey:key over:0];
  ApxSCNEntry *e = [ApxSCNEntry new];
  e->_player = player, e->_key = [key copy] ?: NSUUID.UUID.UUIDString;
  [self put:e];
  SCNAnimation *a = player.animation;  // a player that was only made has none
  double begin = a ? a->_apxCore.beginTime : 0;  // a time of the clock, or a delay
  e->_delay = begin > 0 && begin > e->_added - 1 ? MAX(0, begin - e->_added) : MAX(0, begin);
}
- (void)change:(NSString *)key from:(id)value {
  double n[16];
  const char *type;
  for (ApxSCNEntry *e in self.now) if (!e->_player && [e->_key isEqualToString:key]) [self drop:e];
  if (!value || (!isColor(value) && !numbers(value, n, &type))) return;  // nothing between two of these
  ApxSCNEntry *e = [ApxSCNEntry new];
  e->_key = key, e->_from = value, e->_duration = SCNTransaction.animationDuration, e->_curve = SCNTransaction.animationTimingFunction ?: [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  [self put:e];
}
- (SCNAnimationPlayer *)playerForKey:(NSString *)key { ApxSCNEntry *e = [self entry:key]; return e ? e->_player : nil; }
- (CAAnimation *)animationForKey:(NSString *)key { SCNAnimation *a = [self playerForKey:key].animation; return a ? a->_apxCore : nil; }
- (NSArray<NSString *> *)keys {
  NSMutableArray *a = [NSMutableArray new];
  for (ApxSCNEntry *e in self.now) if (e->_player && !e->_removing) [a addObject:e->_key];
  return a;
}
- (void)finish:(ApxSCNEntry *)e whole:(BOOL)whole {
  SCNAnimation *a = e->_player.animation;
  id owner = _owner;
  if (!e->_begun || e->_over) return;
  e->_over = YES;
  id<CAAnimationDelegate> d = a->_apxCore.delegate;
  dispatch_async(dispatch_get_main_queue(), ^{
    if ([d respondsToSelector:@selector(animationDidStop:finished:)]) [d animationDidStop:a->_apxCore finished:whole];
    if (a.animationDidStop && owner) a.animationDidStop(a, owner, whole);
  });
}
- (void)removeKey:(NSString *)key over:(double)seconds {
  ApxSCNEntry *e = [self entry:key];
  if (!e) return;
  ApxSCNChanged();
  if (seconds > 0 && e->_begun) e->_fade = seconds, e->_faded = 0, e->_removing = YES;
  else [self finish:e whole:NO], [self drop:e];
}
- (void)removeAllOver:(double)seconds {
  for (NSString *key in self.keys) [self removeKey:key over:seconds];
  for (ApxSCNEntry *e in self.now) if (!e->_player) [self drop:e];
}

static id keyframe(CAKeyframeAnimation *a, double t, NSString *key) {
  NSArray *values = a.values;
  NSUInteger n = values.count;
  if (!n) return nil;
  NSArray<NSNumber *> *times = a.keyTimes;
  BOOL steps = [a.calculationMode isEqualToString:kCAAnimationDiscrete];
  if (n == 1) return values[0];
  NSUInteger i = 0, parts = steps ? n : n - 1;
  double from = 0, to = 1;
  if (times.count >= n) {
    while (i + 1 < parts && t >= times[i + 1].doubleValue) i++;
    from = times[i].doubleValue, to = i + 1 < times.count ? times[i + 1].doubleValue : 1;
    if (t < from) return values[0];
  } else i = MIN(parts - 1, (NSUInteger)(t * parts)), from = (double)i / parts, to = (i + 1.0) / parts;
  if (steps) return values[i];
  double u = to > from ? MIN(1, (t - from) / (to - from)) : 1;
  if (i < a.timingFunctions.count) u = [a.timingFunctions[i] _apxSolve:u];
  if ([a.calculationMode isEqualToString:kCAAnimationCubic] || [a.calculationMode isEqualToString:kCAAnimationCubicPaced]) {  // Catmull-Rom through the neighbors
    double p[4][16];
    const char *type = NULL;
    int count = 0;
    for (int k = 0; k < 4; k++) {
      NSInteger at = (NSInteger)i + k - 1;
      int c = numbers(values[at < 0 ? 0 : at >= (NSInteger)n ? n - 1 : at], p[k], &type);
      if (!c || (k && c != count)) return ApxSCNMix(values[i], values[i + 1], u, key);
      count = c;
    }
    if (count != 16) {
      for (int c = 0; c < count; c++)
        p[0][c] = 0.5 * (2 * p[1][c] + (p[2][c] - p[0][c]) * u + (2 * p[0][c] - 5 * p[1][c] + 4 * p[2][c] - p[3][c]) * u * u + (3 * p[1][c] - p[0][c] - 3 * p[2][c] + p[3][c]) * u * u * u);
      return value(p[0], count, type);
    }
  }
  return ApxSCNMix(values[i], values[i + 1], u, key);
}
static id basic(CABasicAnimation *a, double u, id base, NSString *key) {
  id from = a.fromValue, to = a.toValue, by = a.byValue;
  if (from && !to && by) to = sum(from, by, 1);
  else if (!from && to && by) from = sum(to, by, -1);
  else if (!from && !to && by) from = base, to = sum(base, by, 1);
  return ApxSCNMix(from ?: base, to ?: base, u, key);
}
id ApxSCNAnimated(CAAnimation *a, double t, id base) {  // the value at `t` of its duration, for one that belongs to no object
  if ([a isKindOfClass:CAKeyframeAnimation.class]) return keyframe((id)a, t, @"") ?: base;
  if ([a isKindOfClass:CABasicAnimation.class]) return basic((id)a, a.timingFunction ? [a.timingFunction _apxSolve:t] : t, base, @"");
  return base;
}
// The values of an animation at a time since its begin. Returns NO once it is over. `place` is set to the rounds that are done and the part of the one that runs.
- (BOOL)evaluate:(CAAnimation *)a at:(double)t top:(BOOL)top weight:(double)weight keep:(NSMutableArray *)keep place:(double *)place into:(void (^)(ApxTarget target, id value))use {
  if (!top) t = (t - a.beginTime) * a.speed;
  t += a.timeOffset;
  double length = MAX(1e-6, lengthOf(a)), round = length * (a.autoreverses ? 2 : 1);
  double total = a.repeatDuration > 0 ? a.repeatDuration : round * (a.repeatCount > 0 ? a.repeatCount : 1);
  BOOL over = t >= total, before = t < 0;
  if (before && ![a.fillMode isEqual:kCAFillModeBackwards] && ![a.fillMode isEqual:kCAFillModeBoth]) return YES;
  t = MAX(0, MIN(t, total));
  double rounds = floor(t / round), in = t - rounds * round;
  if (over && in == 0 && rounds > 0) rounds--, in = round;
  if (place) *place = rounds + in / round;
  if (a.autoreverses && in > length) in = 2 * length - in;
  if (!(over && top) || [a.fillMode isEqual:kCAFillModeForwards] || [a.fillMode isEqual:kCAFillModeBoth] || !a.removedOnCompletion) {
    if ([a isKindOfClass:CAAnimationGroup.class]) {
      for (CAAnimation *one in ((CAAnimationGroup *)a).animations) [self evaluate:one at:a.timingFunction ? [a.timingFunction _apxSolve:in / length] * length : in top:NO weight:weight keep:keep place:NULL into:use];
    } else if ([a isKindOfClass:CAPropertyAnimation.class] && (top || !over || [a.fillMode isEqual:kCAFillModeForwards] || [a.fillMode isEqual:kCAFillModeBoth] || t >= total)) {
      CAPropertyAnimation *p = (id)a;
      ApxTarget target;
      if (!p.keyPath || !find(_owner, p.keyPath, &target, keep)) return !over;
      id base = get(target), v = nil;
      double u = in / length;
      BOOL spring = [a isKindOfClass:CASpringAnimation.class];
      if (spring) u = [(CASpringAnimation *)a _apxValueAt:in];
      else if (a.timingFunction) u = [a.timingFunction _apxSolve:u];
      if ([a isKindOfClass:CAKeyframeAnimation.class]) v = keyframe((id)a, u, target.key);
      else if ([a isKindOfClass:CABasicAnimation.class]) v = basic((id)a, u, base, target.key);
      if (v && p.cumulative && rounds > 0)
        v = sum(v, [a isKindOfClass:CAKeyframeAnimation.class] ? ((CAKeyframeAnimation *)a).values.lastObject : basic((id)a, 1, base, target.key), rounds);
      if (v && p.additive) v = sum(base, v, 1);
      if (v && weight < 1) v = ApxSCNMix(base, v, weight, target.key);
      if (v) use(target, v);
    }
  }
  return !over;
}
- (void)events:(ApxSCNEntry *)e to:(double)place {
  NSArray<SCNAnimationEvent *> *events = e->_player.animation.animationEvents;
  double from = e->_place;
  e->_place = place;
  if (!events.count || place <= from) return;
  id owner = _owner;
  CAAnimation *a = e->_player.animation->_apxCore;
  if (place - from > 8) from = place - 8;  // after a long pause
  for (double round = floor(MAX(0, from)); round <= place; round++)
    for (SCNAnimationEvent *one in events)
      for (int back = 0; back <= (a.autoreverses ? 1 : 0); back++) {
        double at = round + (a.autoreverses ? (back ? 2 - one->_time : one->_time) / 2 : one->_time);
        if (one->_block && at > from && at <= place) dispatch_async(dispatch_get_main_queue(), ^{ one->_block(e->_player.animation, owner, back); });
      }
}
- (void)runAt:(double)now sceneTime:(double)sceneTime still:(BOOL)still keep:(NSMutableArray *)keep into:(void (^)(ApxTarget target, id value))use ends:(NSMutableArray<void (^)(void)> *)ends {
  for (ApxSCNEntry *e in self.now) {
    double dt = isnan(e->_last) ? 0 : MAX(0, now - e->_last);
    e->_last = now;
    if (still) dt = 0;
    if (!e->_player) {  // implicit: from what was seen to the value that the property has
      e->_went += dt;
      double u = MIN(1, e->_went / e->_duration);
      if (u >= 1) { [self drop:e]; continue; }
      ApxTarget t = {_owner, e->_key, -1, -1};
      id v = ApxSCNMix(e->_from, get(t), [e->_curve _apxSolve:u], e->_key);
      if (v) use(t, v);
      continue;
    }
    SCNAnimationPlayer *p = e->_player;
    SCNAnimation *a = p.animation;
    if (!a) continue;
    if (p->_stopped && e->_fade < 0) e->_fade = p->_leaving, e->_faded = 0;
    if (!p->_stopped && !e->_removing) e->_fade = -1;
    if (e->_fade >= 0 && (e->_faded += dt) >= e->_fade) {
      if (e->_removing) [self finish:e whole:NO], [self drop:e];
      e->_went = 0, e->_place = -1;  // it starts anew if it is played again
      continue;
    }
    if (!p.paused) e->_went += dt * p.speed * a->_apxCore.speed;
    double at = a.usesSceneTimeBase ? sceneTime : e->_went - e->_delay, weight = p.blendFactor, place = 0;
    if (at < 0 && !a.fillsBackward) continue;
    if (!e->_begun) {
      e->_begun = YES;
      id<CAAnimationDelegate> d = a->_apxCore.delegate;
      id owner = _owner;
      dispatch_async(dispatch_get_main_queue(), ^{
        if ([d respondsToSelector:@selector(animationDidStart:)]) [d animationDidStart:a->_apxCore];
        if (a.animationDidStart && owner) a.animationDidStart(a, owner);
      });
    }
    if (a.blendInDuration > 0) weight *= MIN(1, MAX(0, at) / a.blendInDuration);
    if (e->_fade > 0) weight *= 1 - e->_faded / e->_fade;
    BOOL more = [self evaluate:a->_apxCore at:at top:YES weight:weight keep:keep place:&place into:use];
    [self events:e to:place];
    if (more || a.usesSceneTimeBase) continue;
    if (a.appliedOnCompletion && !e->_over) {
      CAAnimation *last = [a->_apxCore copy];
      last.fillMode = kCAFillModeForwards;
      double factor = p.blendFactor;
      BOOL shown = a.fillsForward || !a.removedOnCompletion;
      // the properties get the values once what is only shown in this frame is taken back from them
      [self evaluate:last at:at top:YES weight:factor keep:keep place:NULL into:^(ApxTarget t, id v) {
        id object = t.object;
        NSString *key = t.key;
        int part = t.part, index = t.index;
        [ends addObject:^{ set((ApxTarget){object, key, part, index}, v); }];
        if (!shown) use(t, v);
      }];
    }
    [self finish:e whole:YES];
    if (a.removedOnCompletion) [self drop:e];
  }
  APX_LOCKED { if (!_all.count) [running removeObject:self]; }
}
@end

@implementation ApxSCNStage
// If a scene shows something that moves. Of what can be elsewhere than at its nodes, such as a camera or the contents of a material, nobody knows: yes.
static BOOL shows(SCNScene *scene, id owner, NSMutableSet **known) {
  if (![owner isKindOfClass:SCNMaterial.class] && ![owner isKindOfClass:SCNGeometry.class] && ![owner isKindOfClass:SCNLight.class] && ![owner isKindOfClass:SCNMorpher.class]) return YES;
  if (!*known) {
    NSMutableSet *all = *known = [NSMutableSet new];
    void (^add)(SCNGeometry *) = ^(SCNGeometry *g) { if (g) [all addObject:[NSValue valueWithNonretainedObject:g]]; for (SCNMaterial *m in g.materials) [all addObject:[NSValue valueWithNonretainedObject:m]]; };
    [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) {
      add(n.geometry);
      for (SCNLevelOfDetail *d in n.geometry.levelsOfDetail) add(d.geometry);
      if (n.skinner) add(n.skinner.baseGeometry);
      for (SCNGeometry *g in n.morpher.targets) add(g);
      if (n.light) [all addObject:[NSValue valueWithNonretainedObject:n.light]];
      if (n.morpher) [all addObject:[NSValue valueWithNonretainedObject:n.morpher]];
    }];
  }
  return [*known containsObject:[NSValue valueWithNonretainedObject:owner]];
}
+ (BOOL)animate:(SCNScene *)scene at:(double)now sceneTime:(double)sceneTime {
  NSMutableArray<ApxSCNPending *> *next = [NSMutableArray new];
  NSMutableArray<void (^)(void)> *ends = [NSMutableArray new];
  NSMutableArray *keep = [NSMutableArray new];
  NSArray<ApxSCNAnimations *> *those;
  APX_LOCKED { pending = nil, those = running.allObjects; }
  BOOL moves = NO;
  NSMutableSet *known = nil;
  // what nodes are set to for a moment, and what they had before
  NSMapTable<SCNNode *, SCNNode *> *before = [NSMapTable strongToStrongObjectsMapTable];
  for (ApxSCNAnimations *a in those) {
    id owner = a->_owner;
    if (!owner) continue;
    BOOL node = [owner isKindOfClass:SCNNode.class];
    if (node && [owner _apxTop] != scene.rootNode) continue;
    BOOL still = scene.paused;
    if (node)
      for (SCNNode *n = owner; n && !still; n = n->_apxAbove) still = n.paused;
    [a runAt:now sceneTime:sceneTime still:still keep:keep into:^(ApxTarget t, id v) {
      if ([t.object isKindOfClass:SCNNode.class]) {
        SCNNode *n = t.object;
        if (![before objectForKey:n]) [before setObject:[n performSelector:@selector(_apxSaved)] forKey:n];
        set(t, v);
        return;
      }
      ApxSCNPending *p = [ApxSCNPending new];
      p->_object = t.object, p->_key = t.key, p->_part = t.part, p->_index = t.index, p->_value = v;
      [next addObject:p];
    } ends:ends];
    BOOL own = NO;
    for (ApxSCNEntry *e in a.now) own |= !e->_player || !(e->_player.paused || e->_player->_stopped || e->_over);
    if (own && !moves) moves = shows(scene, owner, &known);
  }
  for (SCNNode *n in before) [n performSelector:@selector(_apxShowInsteadOf:) withObject:[before objectForKey:n]];
  for (void (^end)(void) in ends) end();
  APX_LOCKED { pending = next; }
  return moves;
}
+ (void)apply:(void (^)(void))draw {
  NSArray<ApxSCNPending *> *all;
  APX_LOCKED { all = pending; }
  for (ApxSCNPending *p in all) {
    ApxTarget t = {p->_object, p->_key, -1, -1};
    p->_old = get(t);
    t.part = p->_part, t.index = p->_index;
    set(t, p->_value);
  }
  @try { ApxSCNQuietly(draw); }
  @finally {
    for (ApxSCNPending *p in all.reverseObjectEnumerator) set((ApxTarget){p->_object, p->_key, -1, -1}, p->_old);
  }
}
@end
