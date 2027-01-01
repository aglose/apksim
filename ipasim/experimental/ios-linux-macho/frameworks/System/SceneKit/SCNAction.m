// Actions of nodes. An action is a description; ApxSCNRun is one on its way. Time only goes forward: a run is told how far it has come, and changes the node by
// what is new since the last time, so that several actions can move one node at once.
#import "SceneKit_Private.h"

@interface CAMediaTimingFunction (ApxSCN)
- (double)_apxSolve:(double)x;
@end
typedef NS_ENUM(int, ApxKind) {
  ApxMoveBy, ApxMoveTo, ApxTurnBy, ApxTurnTo, ApxTurnToDirect, ApxTurnAxis, ApxTurnToAxis, ApxScaleBy, ApxScaleTo, ApxFadeBy, ApxFadeTo, ApxHide, ApxShow, ApxRemove, ApxSound, ApxCall, ApxCustom,
  ApxScript, ApxWait, ApxGroup, ApxSequence, ApxRepeat, ApxForever, ApxNothing
};
@implementation SCNAction {
 @package
  ApxKind _kind;
  NSTimeInterval _duration;
  CGFloat _speed;
  SCNActionTimingMode _timingMode;
  SCNActionTimingFunction _timingFunction;
  V4 _v;
  double _range;
  NSArray<SCNAction *> *_parts;
  NSUInteger _count;
  id _thing;  // a block, a sound or a script
  dispatch_queue_t _queue;
  BOOL _wait;
}
- (instancetype)init {
  if ((self = [super init])) _speed = 1, _kind = ApxNothing;
  return self;
}
static SCNAction *made(ApxKind kind, V4 v, double duration) {
  SCNAction *a = [SCNAction new];
  a->_kind = kind, a->_v = v, a->_duration = MAX(0, duration);
  return a;
}
+ (SCNAction *)moveByX:(CGFloat)x y:(CGFloat)y z:(CGFloat)z duration:(NSTimeInterval)t { return made(ApxMoveBy, (V4){x, y, z, 0}, t); }
+ (SCNAction *)moveBy:(SCNVector3)d duration:(NSTimeInterval)t { return made(ApxMoveBy, (V4){d.x, d.y, d.z, 0}, t); }
+ (SCNAction *)moveTo:(SCNVector3)p duration:(NSTimeInterval)t { return made(ApxMoveTo, (V4){p.x, p.y, p.z, 0}, t); }
+ (SCNAction *)rotateByX:(CGFloat)x y:(CGFloat)y z:(CGFloat)z duration:(NSTimeInterval)t { return made(ApxTurnBy, (V4){x, y, z, 0}, t); }
+ (SCNAction *)rotateToX:(CGFloat)x y:(CGFloat)y z:(CGFloat)z duration:(NSTimeInterval)t { return made(ApxTurnTo, (V4){x, y, z, 0}, t); }
+ (SCNAction *)rotateToX:(CGFloat)x y:(CGFloat)y z:(CGFloat)z duration:(NSTimeInterval)t shortestUnitArc:(BOOL)direct { return made(direct ? ApxTurnToDirect : ApxTurnTo, (V4){x, y, z, 0}, t); }
+ (SCNAction *)rotateByAngle:(CGFloat)angle aroundAxis:(SCNVector3)a duration:(NSTimeInterval)t { return made(ApxTurnAxis, (V4){a.x, a.y, a.z, angle}, t); }
+ (SCNAction *)rotateToAxisAngle:(SCNVector4)a duration:(NSTimeInterval)t { return made(ApxTurnToAxis, SCNVector4ToFloat4(a), t); }
+ (SCNAction *)scaleBy:(CGFloat)s duration:(NSTimeInterval)t { return made(ApxScaleBy, (V4){s, s, s, 0}, t); }
+ (SCNAction *)scaleTo:(CGFloat)s duration:(NSTimeInterval)t { return made(ApxScaleTo, (V4){s, s, s, 0}, t); }
+ (SCNAction *)fadeInWithDuration:(NSTimeInterval)t { return made(ApxFadeTo, (V4){1, 1, 0, 0}, t); }  // the second number: it can be reversed
+ (SCNAction *)fadeOutWithDuration:(NSTimeInterval)t { return made(ApxFadeTo, (V4){0, 1, 0, 0}, t); }
+ (SCNAction *)fadeOpacityBy:(CGFloat)by duration:(NSTimeInterval)t { return made(ApxFadeBy, (V4){by, 0, 0, 0}, t); }
+ (SCNAction *)fadeOpacityTo:(CGFloat)to duration:(NSTimeInterval)t { return made(ApxFadeTo, (V4){to, 0, 0, 0}, t); }
+ (SCNAction *)hide { return made(ApxHide, (V4){0, 0, 0, 0}, 0); }
+ (SCNAction *)unhide { return made(ApxShow, (V4){0, 0, 0, 0}, 0); }
+ (SCNAction *)removeFromParentNode { return made(ApxRemove, (V4){0, 0, 0, 0}, 0); }
+ (SCNAction *)waitForDuration:(NSTimeInterval)t { return made(ApxWait, (V4){0, 0, 0, 0}, t); }
+ (SCNAction *)waitForDuration:(NSTimeInterval)t withRange:(NSTimeInterval)range {
  SCNAction *a = made(ApxWait, (V4){0, 0, 0, 0}, t);
  a->_range = range;
  return a;
}
static SCNAction *with(ApxKind kind, id thing, double duration) {
  SCNAction *a = made(kind, (V4){0, 0, 0, 0}, duration);
  a->_thing = thing;
  return a;
}
+ (SCNAction *)runBlock:(void (^)(SCNNode *))block { return with(ApxCall, [block copy], 0); }
+ (SCNAction *)runBlock:(void (^)(SCNNode *))block queue:(dispatch_queue_t)queue {
  SCNAction *a = with(ApxCall, [block copy], 0);
  a->_queue = queue;
  return a;
}
+ (SCNAction *)customActionWithDuration:(NSTimeInterval)t actionBlock:(void (^)(SCNNode *, CGFloat))block { return with(ApxCustom, [block copy], t); }
+ (SCNAction *)javaScriptActionWithScript:(NSString *)script duration:(NSTimeInterval)t {
  apx_gap("SceneKit: actions written in JavaScript are not run");
  return with(ApxScript, [script copy], t);
}
+ (SCNAction *)playAudioSource:(SCNAudioSource *)source waitForCompletion:(BOOL)wait {
  SCNAction *a = with(ApxSound, source, 0);
  a->_wait = wait;
  return a;
}
static SCNAction *of(ApxKind kind, NSArray<SCNAction *> *parts, NSUInteger count) {
  SCNAction *a = made(kind, (V4){0, 0, 0, 0}, 0);
  a->_parts = [parts copy], a->_count = count;
  for (SCNAction *p in parts) {
    double t = p->_speed > 0 ? p->_duration / p->_speed : p->_duration;
    if (kind == ApxGroup) a->_duration = MAX(a->_duration, t);
    else a->_duration += t;
  }
  if (kind == ApxRepeat) a->_duration *= count;
  return a;
}
+ (SCNAction *)group:(NSArray<SCNAction *> *)actions { return of(ApxGroup, actions, 1); }
+ (SCNAction *)sequence:(NSArray<SCNAction *> *)actions { return of(ApxSequence, actions, 1); }
+ (SCNAction *)repeatAction:(SCNAction *)action count:(NSUInteger)count { return of(ApxRepeat, action ? @[action] : @[], count); }
+ (SCNAction *)repeatActionForever:(SCNAction *)action {
  SCNAction *a = of(ApxForever, action ? @[action] : @[], 0);
  a->_duration = INFINITY;  // UNDOCUMENTED
  return a;
}
- (id)copyWithZone:(NSZone *)zone {
  SCNAction *a = made(_kind, _v, _duration);
  a->_range = _range, a->_parts = _parts, a->_count = _count, a->_thing = _thing, a->_queue = _queue, a->_wait = _wait, a->_speed = _speed, a->_timingMode = _timingMode, a->_timingFunction = _timingFunction;
  return a;
}
- (SCNAction *)reversedAction {
  SCNAction *a = [self copy];
  switch (_kind) {
    case ApxMoveBy: case ApxTurnBy: case ApxScaleBy: case ApxFadeBy: a->_v = -_v; break;
    case ApxTurnAxis: a->_v.w = -_v.w; break;
    case ApxFadeTo:
      if (_v.y) a->_v.x = 1 - _v.x;
      else a->_kind = ApxNothing;
      break;
    case ApxMoveTo: case ApxTurnTo: case ApxTurnToDirect: case ApxTurnToAxis: case ApxScaleTo: a->_kind = ApxNothing; break;
    case ApxHide: a->_kind = ApxShow; break;
    case ApxShow: a->_kind = ApxHide; break;
    case ApxGroup: case ApxSequence: case ApxRepeat: case ApxForever: {
      NSMutableArray *parts = [NSMutableArray new];
      for (SCNAction *p in _kind == ApxSequence ? _parts.reverseObjectEnumerator : (id<NSFastEnumeration>)_parts) [parts addObject:[p reversedAction]];
      a->_parts = parts;
      break;
    }
    default: break;
  }
  return a;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {  // blocks cannot be kept: such an action does nothing afterwards
  BOOL lost = _kind == ApxCall || _kind == ApxCustom;
  [coder encodeInt:lost ? ApxNothing : _kind forKey:@"kind"];
  for (int i = 0; i < 4; i++) [coder encodeFloat:_v[i] forKey:[NSString stringWithFormat:@"v%d", i]];
  [coder encodeDouble:_duration forKey:@"duration"], [coder encodeDouble:_range forKey:@"range"], [coder encodeDouble:_speed forKey:@"speed"];
  [coder encodeInteger:_count forKey:@"count"], [coder encodeInteger:_timingMode forKey:@"timingMode"], [coder encodeBool:_wait forKey:@"wait"];
  if (_parts) [coder encodeObject:_parts forKey:@"parts"];
  if (_thing && !lost) [coder encodeObject:_thing forKey:@"thing"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    int kind = [coder decodeIntForKey:@"kind"];
    _kind = kind >= 0 && kind <= ApxNothing ? kind : ApxNothing;
    for (int i = 0; i < 4; i++) _v[i] = [coder decodeFloatForKey:[NSString stringWithFormat:@"v%d", i]];
    _duration = [coder decodeDoubleForKey:@"duration"], _range = [coder decodeDoubleForKey:@"range"], _speed = [coder decodeDoubleForKey:@"speed"];
    _count = [coder decodeIntegerForKey:@"count"], _timingMode = [coder decodeIntegerForKey:@"timingMode"], _wait = [coder decodeBoolForKey:@"wait"];
    NSArray *parts = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, SCNAction.class, nil] forKey:@"parts"];
    NSMutableArray *good = [NSMutableArray new];
    if ([parts isKindOfClass:NSArray.class]) for (id p in parts) if ([p isKindOfClass:SCNAction.class]) [good addObject:p];
    _parts = good;
    _thing = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSString.class, SCNAudioSource.class, nil] forKey:@"thing"];
    if ((_kind == ApxSound) != [_thing isKindOfClass:SCNAudioSource.class]) _kind = ApxNothing;
  }
  return self;
}
static double curved(SCNAction *a, double t) {
  if (a->_timingMode) {
    NSString *const names[] = {kCAMediaTimingFunctionLinear, kCAMediaTimingFunctionEaseIn, kCAMediaTimingFunctionEaseOut, kCAMediaTimingFunctionEaseInEaseOut};
    t = [[CAMediaTimingFunction functionWithName:names[a->_timingMode & 3]] _apxSolve:t];
  }
  return a->_timingFunction ? a->_timingFunction(t) : t;
}
@end

@interface ApxSCNRun : NSObject {
 @public
  SCNAction *_action;
  NSString *_key;
  void (^_done)(void);
  double _went, _length, _part;  // its own seconds; how many there are; the part of the change that was made
  BOOL _begun, _over;
  V4 _from;
  simd_quatf _fromTurn;
  NSMutableArray<ApxSCNRun *> *_runs;
  NSUInteger _round;
  SCNAudioPlayer *_player;
}
@end
@implementation ApxSCNRun
+ (instancetype)of:(SCNAction *)action key:(NSString *)key done:(void (^)(void))done {
  ApxSCNRun *r = [self new];
  r->_action = [action copy], r->_key = [key copy], r->_done = [done copy];  // changing an action does not change those that run
  return r;
}
- (NSString *)key { return _key; }
- (SCNAction *)action { return _action; }
- (void (^)(void))done { return _done; }
- (void)begin:(SCNNode *)node {
  SCNAction *a = _action;
  _begun = YES, _length = a->_duration;
  switch (a->_kind) {
    case ApxWait: _length = MAX(0, _length + a->_range * (ApxSCNRandom() - 0.5)); break;
    case ApxMoveTo: _from.xyz = node.simdPosition; break;
    case ApxTurnTo: _from.xyz = node.simdEulerAngles; break;
    case ApxTurnToDirect: _fromTurn = node.simdOrientation; break;
    case ApxTurnToAxis: _from = node.simdRotation, _fromTurn = node.simdOrientation; break;
    case ApxScaleTo: _from.xyz = node.simdScale; break;
    case ApxFadeTo: _from.x = node.opacity; break;
    case ApxSound: {
      _player = [SCNAudioPlayer audioPlayerWithSource:a->_thing];
      __weak ApxSCNRun *me = self;
      if (a->_wait) {
        void (^before)(void) = _player.didFinishPlayback;
        _player.didFinishPlayback = ^{
          ApxSCNRun *r = me;
          if (r) r->_over = YES;
          if (before) before();
        };
      }
      [node addAudioPlayer:_player];
      break;
    }
    case ApxGroup: case ApxSequence:
      _length = 0, _runs = [NSMutableArray new];
      for (SCNAction *p in a->_parts) [_runs addObject:[ApxSCNRun of:p key:nil done:nil]];
      break;
    case ApxRepeat: case ApxForever: _runs = [NSMutableArray new]; break;
    default: break;
  }
}
// Goes on by `dt` of its own seconds. Returns the seconds that were not needed, or -1 if it is not over.
- (double)on:(double)dt node:(SCNNode *)node {
  SCNAction *a = _action;
  if (_over) return dt;
  if (!_begun) [self begin:node];
  if (!(a->_speed > 0)) return -1;
  dt *= a->_speed;
  _went += dt;
  switch (a->_kind) {
    case ApxGroup: case ApxSequence: case ApxRepeat: case ApxForever: {
      double left = [self parts:node by:dt];
      if (left < 0) return -1;
      _over = YES;
      return left / a->_speed;
    }
    case ApxSound:
      if (a->_wait && !_over) return -1;
      break;
    case ApxCall: {
      void (^block)(SCNNode *) = a->_thing;
      if (a->_queue) dispatch_async(a->_queue, ^{ block(node); });
      else if (block) block(node);
      break;
    }
    case ApxHide: node.hidden = YES; break;
    case ApxShow: node.hidden = NO; break;
    case ApxRemove: [node removeFromParentNode]; break;
    case ApxCustom:
      if (a->_thing) ((void (^)(SCNNode *, CGFloat))a->_thing)(node, MIN(_went, _length));
      break;
    default: [self change:node to:curved(a, _length > 0 ? MIN(1, _went / _length) : 1)];
  }
  if (_went < _length) return -1;
  _over = YES;
  return (_went - _length) / a->_speed;
}
- (void)change:(SCNNode *)node to:(double)part {
  SCNAction *a = _action;
  V3 v = a->_v.xyz;
  float t = part, more = part - _part;
  switch (a->_kind) {
    case ApxMoveBy: node.simdPosition += v * more; break;
    case ApxMoveTo: node.simdPosition = _from.xyz + (v - _from.xyz) * t; break;
    case ApxScaleBy: node.simdScale += v * more; break;
    case ApxScaleTo: node.simdScale = _from.xyz + (v - _from.xyz) * t; break;
    case ApxFadeBy: node.opacity += v.x * more; break;
    case ApxFadeTo: node.opacity = _from.x + (v.x - _from.x) * t; break;
    case ApxTurnBy: node.simdOrientation = simd_mul(node.simdOrientation, simd_mul(simd_inverse(ApxSCNFromEuler(v * (float)_part)), ApxSCNFromEuler(v * t))); break;
    case ApxTurnAxis: node.simdOrientation = simd_mul(node.simdOrientation, simd_quaternion(a->_v.w * more, apx_unit(v, (V3){0, 1, 0}))); break;
    case ApxTurnTo: node.simdEulerAngles = _from.xyz + (v - _from.xyz) * t; break;
    case ApxTurnToDirect: node.simdOrientation = simd_slerp(_fromTurn, ApxSCNFromEuler(v), t); break;
    case ApxTurnToAxis: node.rotation = [ApxSCNMix([NSValue valueWithSCNVector4:SCNVector4FromFloat4(_from)], [NSValue valueWithSCNVector4:SCNVector4FromFloat4(a->_v)], t, @"rotation") SCNVector4Value]; break;
    default: break;
  }
  _part = part;
}
- (double)parts:(SCNNode *)node by:(double)dt {
  SCNAction *a = _action;
  // a curve over the whole changes how fast the parts go
  if ((a->_timingMode || a->_timingFunction) && a->_duration > 0 && isfinite(a->_duration)) {
    double to = curved(a, MIN(1, _went / a->_duration)) * a->_duration + MAX(0, _went - a->_duration);
    dt = MAX(0, to - _part), _part += dt;
  }
  if (a->_kind == ApxGroup) {
    double left = INFINITY;
    for (ApxSCNRun *r in _runs) {
      double l = r->_over ? 0 : [r on:dt node:node];
      left = r->_over ? MIN(left, l) : -1;
      if (left < 0) break;
    }
    // every part goes on, also behind one that is not over
    if (left < 0) {
      BOOL behind = NO;
      for (ApxSCNRun *r in _runs) {
        if (behind && !r->_over) [r on:dt node:node];
        else if (!r->_over) behind = YES;
      }
      for (ApxSCNRun *r in _runs) if (!r->_over) return -1;
      return 0;
    }
    return isinf(left) ? dt : left;
  }
  if (a->_kind == ApxSequence) {
    while (_runs.count) {
      double left = [_runs[0] on:dt node:node];
      if (left < 0) return -1;
      [_runs removeObjectAtIndex:0], dt = left;
    }
    return dt;
  }
  if (!a->_parts.count) return dt;
  for (int guard = 0; guard < 1000; guard++) {  // one without a duration would repeat for ever at once
    if (a->_kind == ApxRepeat && _round >= a->_count) return dt;
    if (!_runs.count) [_runs addObject:[ApxSCNRun of:a->_parts[0] key:nil done:nil]];
    double left = [_runs[0] on:dt node:node];
    if (left < 0) return -1;
    [_runs removeAllObjects], _round++;
    if (a->_kind == ApxForever && left >= dt && a->_parts[0]->_kind != ApxWait) return -1;
    dt = left;
  }
  return -1;
}
- (BOOL)go:(double)dt on:(SCNNode *)node { return [self on:dt node:node] < 0; }
- (void)stop:(SCNNode *)node {
  if (_player) [node removeAudioPlayer:_player];
  for (ApxSCNRun *r in _runs) [r stop:node];
}
@end
