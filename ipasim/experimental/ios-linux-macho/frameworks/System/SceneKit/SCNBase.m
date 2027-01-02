// Vectors and matrices, values, archives, and transactions.
#import "SceneKit_Private.h"
#import <objc/runtime.h>

const SCNVector3 SCNVector3Zero = {0, 0, 0};
const SCNVector4 SCNVector4Zero = {0, 0, 0, 0};
const SCNMatrix4 SCNMatrix4Identity = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
bool SCNVector3EqualToVector3(SCNVector3 a, SCNVector3 b) { return a.x == b.x && a.y == b.y && a.z == b.z; }
bool SCNVector4EqualToVector4(SCNVector4 a, SCNVector4 b) { return a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w; }
bool SCNMatrix4EqualToMatrix4(SCNMatrix4 a, SCNMatrix4 b) {
  const float *p = &a.m11, *q = &b.m11;
  for (int i = 0; i < 16; i++) if (p[i] != q[i]) return false;
  return true;
}
bool SCNMatrix4IsIdentity(SCNMatrix4 m) { return SCNMatrix4EqualToMatrix4(m, SCNMatrix4Identity); }
SCNMatrix4 SCNMatrix4MakeRotation(float angle, float x, float y, float z) {
  V3 axis = apx_unit((V3){x, y, z}, (V3){0, 0, 0});
  return simd_length_squared(axis) > 0 ? M4To(simd_matrix4x4(simd_quaternion(angle, axis))) : SCNMatrix4Identity;
}
SCNMatrix4 SCNMatrix4Mult(SCNMatrix4 a, SCNMatrix4 b) { return M4To(simd_mul(M4From(b), M4From(a))); }  // first `a`, then `b`
SCNMatrix4 SCNMatrix4Scale(SCNMatrix4 m, float x, float y, float z) { return SCNMatrix4Mult(m, SCNMatrix4MakeScale(x, y, z)); }
SCNMatrix4 SCNMatrix4Rotate(SCNMatrix4 m, float angle, float x, float y, float z) { return SCNMatrix4Mult(m, SCNMatrix4MakeRotation(angle, x, y, z)); }
SCNMatrix4 SCNMatrix4Invert(SCNMatrix4 m) {  // UNDOCUMENTED: one that has no inverse is returned as it is
  M4 a = M4From(m);
  return fabsf(simd_determinant(a)) > 0 ? M4To(simd_inverse(a)) : m;
}
void SCNExportJavaScriptModule(JSContext *context) { apx_gap("SceneKit: its classes are not available to JavaScript"); }

M4 ApxSCNCompose(V3 p, simd_quatf q, V3 s) {
  M4 m = simd_matrix4x4(q);
  m.columns[0] *= s.x, m.columns[1] *= s.y, m.columns[2] *= s.z, m.columns[3] = simd_make_float4(p, 1);
  return m;
}
ApxPlace ApxSCNParts(M4 m) {
  ApxPlace r = {m.columns[3].xyz, {{0, 0, 0, 1}}, {simd_length(m.columns[0].xyz), simd_length(m.columns[1].xyz), simd_length(m.columns[2].xyz)}};
  M3 turn = {{m.columns[0].xyz, m.columns[1].xyz, m.columns[2].xyz}};
  if (simd_determinant(turn) < 0) r.scale.x = -r.scale.x;
  if (r.scale.x == 0 || r.scale.y == 0 || r.scale.z == 0) return r;
  r.turn = simd_quaternion((M3){{turn.columns[0] / r.scale.x, turn.columns[1] / r.scale.y, turn.columns[2] / r.scale.z}});
  return r;
}
simd_quatf ApxSCNFromEuler(V3 a) {
  return simd_mul(simd_quaternion(a.x, (V3){1, 0, 0}), simd_mul(simd_quaternion(a.y, (V3){0, 1, 0}), simd_quaternion(a.z, (V3){0, 0, 1})));
}
V3 ApxSCNEuler(simd_quatf q) {
  M3 m = simd_matrix3x3(q);
  float s = m.columns[2].x;
  if (fabsf(s) > 0.99999f) return (V3){atan2f(m.columns[1].z, m.columns[1].y), s > 0 ? (float)M_PI_2 : -(float)M_PI_2, 0};  // pitch and roll turn about the same axis
  return (V3){atan2f(-m.columns[2].y, m.columns[2].z), asinf(s), atan2f(-m.columns[1].x, m.columns[0].x)};
}
simd_quatf ApxSCNLook(V3 direction, V3 up, V3 front) {
  V3 d = apx_unit(direction, front), f = apx_unit(front, (V3){0, 0, -1});
  // the directions of a node that looks along -z with y up, for the front and for where it has to look
  V3 (^side)(V3, V3) = ^V3(V3 along, V3 above) {
    V3 r = simd_cross(along, above);
    if (simd_length_squared(r) < 1e-10f) r = simd_cross(along, fabsf(along.y) < 0.9f ? (V3){0, 1, 0} : (V3){0, 0, along.y > 0 ? 1 : -1});
    return simd_normalize(r);
  };
  V3 own = side(f, (V3){0, 1, 0}), there = side(d, up);
  M3 a = {{own, simd_cross(own, f), -f}}, b = {{there, simd_cross(there, d), -d}};
  return simd_quaternion(simd_mul(b, simd_transpose(a)));
}
ApxBox ApxSCNMoved(ApxBox box, M4 m) {
  if (!apx_has_box(box)) return box;
  ApxBox r = ApxNoBox;
  for (int i = 0; i < 8; i++) {
    V3 p = apx_point(m, (V3){i & 1 ? box.high.x : box.low.x, i & 2 ? box.high.y : box.low.y, i & 4 ? box.high.z : box.low.z});
    r.low = apx_min(r.low, p), r.high = apx_max(r.high, p);
  }
  return r;
}
double ApxSCNRandom(void) { return arc4random() / 4294967295.0; }
V4 ApxSCNColor(id color) {
  if ([color isKindOfClass:NSNumber.class]) {
    float v = [color floatValue];
    return (V4){v, v, v, 1};
  }
  if (color && ![color isKindOfClass:UIColor.class] && CFGetTypeID((__bridge CFTypeRef)color) == CGColorGetTypeID()) color = [UIColor colorWithCGColor:(__bridge CGColorRef)color];
  CGFloat r = 0, g = 0, b = 0, a = 1;
  if (![color isKindOfClass:UIColor.class] || ![color getRed:&r green:&g blue:&b alpha:&a]) return (V4){0, 0, 0, 1};
  return (V4){apx_linear(r), apx_linear(g), apx_linear(b), a};
}

@implementation NSValue (SceneKitAdditions)
+ (NSValue *)valueWithSCNVector3:(SCNVector3)v { return [NSValue valueWithBytes:&v objCType:@encode(SCNVector3)]; }
+ (NSValue *)valueWithSCNVector4:(SCNVector4)v { return [NSValue valueWithBytes:&v objCType:@encode(SCNVector4)]; }
+ (NSValue *)valueWithSCNMatrix4:(SCNMatrix4)v { return [NSValue valueWithBytes:&v objCType:@encode(SCNMatrix4)]; }
#define READ(type) \
  type v; \
  memset(&v, 0, sizeof v); \
  NSUInteger size = 0; \
  NSGetSizeAndAlignment(self.objCType, &size, NULL); \
  if (size == sizeof v) [self getValue:&v]; \
  return v;
- (SCNVector3)SCNVector3Value { READ(SCNVector3) }
- (SCNVector4)SCNVector4Value { READ(SCNVector4) }
- (SCNMatrix4)SCNMatrix4Value { READ(SCNMatrix4) }
@end

// ---- Copies and archives ----
static NSArray<NSString *> *names(id object) { return [[object class] performSelector:@selector(_apxKeys)]; }
void ApxSCNCopy(id from, id to) {
  for (NSString *k in names(from)) [to setValue:[from valueForKey:k] forKey:k];
}
// Vectors and matrices are kept as their numbers.
static BOOL floats(const char *type, NSUInteger *size) {
  if (*type != '{') return NO;
  NSGetSizeAndAlignment(type, size, NULL);
  for (const char *p = strchr(type, '='); p && *++p != '}';) if (*p != 'f') return NO;
  return *size == 12 || *size == 16 || *size == 64;
}
static id packed(id v) {
  NSUInteger size = 0;
  if ([v isKindOfClass:NSValue.class] && ![v isKindOfClass:NSNumber.class] && floats([v objCType], &size)) {
    float f[16];
    [v getValue:f];
    return @{@"floats" : [NSData dataWithBytes:f length:size]};
  }
  if ([v isKindOfClass:NSArray.class]) {
    NSMutableArray *a = [NSMutableArray new];
    for (id e in v) [a addObject:packed(e)];
    return a;
  }
  return v;
}
static id unpacked(id v) {
  if ([v isKindOfClass:NSDictionary.class] && [v count] == 1 && [v[@"floats"] isKindOfClass:NSData.class]) {
    NSData *d = v[@"floats"];
    const char *type = d.length == 12 ? @encode(SCNVector3) : d.length == 16 ? @encode(SCNVector4) : d.length == 64 ? @encode(SCNMatrix4) : NULL;
    return type ? [NSValue valueWithBytes:d.bytes objCType:type] : nil;
  }
  if ([v isKindOfClass:NSArray.class]) {
    NSMutableArray *a = [NSMutableArray new];
    for (id e in v) {
      id one = unpacked(e);
      if (one) [a addObject:one];
    }
    return a;
  }
  return v;
}
void ApxSCNEncode(id object, NSCoder *coder) {
  for (NSString *k in names(object)) {
    id v = packed([object valueForKey:k]);
    if (v) [coder encodeObject:v forKey:k];
  }
}
NSSet *ApxSCNClasses(void) {
  static NSSet *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableSet *s = [NSMutableSet setWithObjects:NSNumber.class, NSValue.class, NSString.class, NSData.class, NSURL.class, NSArray.class, NSDictionary.class, NSAttributedString.class, UIColor.class,
                       UIImage.class, UIFont.class, UIBezierPath.class, CAAnimation.class, CAMediaTimingFunction.class, nil];
    for (NSString *n in @[@"SCNNode", @"SCNGeometry", @"SCNMaterial", @"SCNMaterialProperty", @"SCNLight", @"SCNCamera", @"SCNConstraint", @"SCNGeometrySource", @"SCNGeometryElement", @"SCNLevelOfDetail",
                           @"SCNMorpher", @"SCNSkinner", @"SCNPhysicsBody", @"SCNPhysicsShape", @"SCNPhysicsField", @"SCNPhysicsWorld", @"SCNPhysicsBehavior", @"SCNPhysicsVehicleWheel", @"SCNParticleSystem",
                           @"SCNParticlePropertyController", @"SCNAnimation", @"SCNAnimationPlayer", @"SCNTimingFunction", @"SCNAction", @"SCNGeometryTessellator", @"SCNAudioSource", @"SCNProgram"])
      [s addObject:NSClassFromString(n)];
    all = s;
  });
  return all;
}
void ApxSCNDecode(id object, NSCoder *coder) {
  for (NSString *k in names(object)) {
    if (![coder containsValueForKey:k]) continue;
    id v = unpacked(coder.requiresSecureCoding ? [coder decodeObjectOfClasses:ApxSCNClasses() forKey:k] : [coder decodeObjectForKey:k]);
    @try {
      if (v) [object setValue:v forKey:k];
    } @catch (NSException *e) {}  // of another kind than the property
  }
}

// ---- Transactions ----
@interface ApxSCNTurn : NSObject {  // one transaction
 @public
  double _duration;
  CAMediaTimingFunction *_curve;
  BOOL _still, _stillSet;
  void (^_done)(void);
  NSMutableDictionary *_values;
}
@end
@implementation ApxSCNTurn
@end
static NSMutableArray<ApxSCNTurn *> *turns(void) {  // those of the thread, the first of which has no end
  NSMutableDictionary *d = NSThread.currentThread.threadDictionary;
  NSMutableArray *a = d[@"ApxSCNTurns"];
  if (!a) d[@"ApxSCNTurns"] = a = [NSMutableArray arrayWithObject:[ApxSCNTurn new]];
  return a;
}
static NSRecursiveLock *lock(void) {
  static NSRecursiveLock *l;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ l = [NSRecursiveLock new]; });
  return l;
}
@implementation SCNTransaction
+ (void)begin {
  ApxSCNTurn *t = [ApxSCNTurn new];
  t->_duration = 0.25;
  [turns() addObject:t];
}
+ (void)commit {
  NSMutableArray<ApxSCNTurn *> *all = turns();
  ApxSCNTurn *t = all.lastObject;
  if (all.count < 2) return;
  [all removeLastObject];
  if (t->_done) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0, t->_duration) * 1e9)), dispatch_get_main_queue(), t->_done);
}
+ (void)flush { ApxSCNChanged(); }  // changes count from the moment they are made
+ (CFTimeInterval)animationDuration { return turns().lastObject->_duration; }
+ (void)setAnimationDuration:(CFTimeInterval)duration {
  turns().lastObject->_duration = duration;
  if (turns().count == 1) dispatch_async(dispatch_get_main_queue(), ^{ turns()[0]->_duration = 0; });  // the automatic one ends with the pass of the run loop
}
+ (CAMediaTimingFunction *)animationTimingFunction { return turns().lastObject->_curve; }
+ (void)setAnimationTimingFunction:(CAMediaTimingFunction *)curve { turns().lastObject->_curve = curve; }
+ (BOOL)disableActions {
  for (ApxSCNTurn *t in turns().reverseObjectEnumerator) if (t->_stillSet) return t->_still;
  return NO;
}
+ (void)setDisableActions:(BOOL)still { turns().lastObject->_still = still, turns().lastObject->_stillSet = YES; }
+ (void (^)(void))completionBlock { return turns().lastObject->_done; }
+ (void)setCompletionBlock:(void (^)(void))block {
  ApxSCNTurn *t = turns().lastObject;
  t->_done = [block copy];
  if (turns().count > 1 || !block) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    void (^done)(void) = t->_done;
    t->_done = nil;
    if (done) done();
  });
}
+ (void)lock { [lock() lock]; }
+ (void)unlock { @try { [lock() unlock]; } @catch (NSException *e) {} }
+ (void)setValue:(id)value forKey:(NSString *)key {
  ApxSCNTurn *t = turns().lastObject;
  if (!t->_values) t->_values = [NSMutableDictionary new];
  if (key) t->_values[key] = value;
}
+ (id)valueForKey:(NSString *)key {
  for (ApxSCNTurn *t in turns().reverseObjectEnumerator) if (key && t->_values[key]) return t->_values[key];
  return nil;
}
@end
