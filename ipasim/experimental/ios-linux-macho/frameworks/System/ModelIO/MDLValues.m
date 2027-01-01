// Values over time, transforms, and lists of matrices.
#import "ModelIO_Private.h"

static simd_quatd slerp(simd_quatd a, simd_quatd b, double t) { return simd_length_squared(a.vector) > 0 && simd_length_squared(b.vector) > 0 ? simd_slerp(simd_normalize(a), simd_normalize(b), t) : b; }

@implementation MDLAnimatedValue
- (instancetype)init { return [self _initApxParts:1 wide:1 count:1]; }
- (instancetype)_initApxParts:(int)parts wide:(int)wide count:(NSUInteger)count {
  if ((self = [super init])) {
    _parts = parts, _wide = wide, _elements = MIN(count, (NSUInteger)1 << 26), _interpolation = MDLAnimatedValueInterpolationLinear;  // UNDOCUMENTED: which one it begins with
    _times = [NSMutableArray new], _samples = [NSMutableArray new];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  MDLAnimatedValue *o = [[self.class alloc] _initApxParts:_parts wide:_wide count:_elements];
  o->_turns = _turns, o->_times = [_times mutableCopy], o->_samples = [_samples mutableCopy], o->_plain = [_plain mutableCopy], o->_interpolation = _interpolation, o->_precision = _precision;
  return o;
}
- (NSUInteger)timeSampleCount { return _times.count; }
- (NSTimeInterval)minimumTime { return _times.firstObject.doubleValue; }
- (NSTimeInterval)maximumTime { return _times.lastObject.doubleValue; }
- (NSArray<NSNumber *> *)keyTimes { return [_times copy]; }
- (BOOL)isAnimated { return _times.count > 1; }
- (void)clear { [_times removeAllObjects], [_samples removeAllObjects], _plain = nil, _precision = MDLDataPrecisionUndefined; }
- (NSUInteger)getTimes:(NSTimeInterval *)times maxCount:(NSUInteger)most {
  NSUInteger n = MIN(most, _times.count);
  for (NSUInteger i = 0; i < n; i++) times[i] = _times[i].doubleValue;
  return n;
}
- (NSUInteger)_apxAfter:(double)t {  // the first sample that is later
  NSUInteger low = 0, high = _times.count;
  while (low < high) { NSUInteger m = (low + high) / 2; if (_times[m].doubleValue <= t) low = m + 1; else high = m; }
  return low;
}
- (void)_apxSet:(const void *)from doubles:(BOOL)doubles count:(NSUInteger)count at:(double)time {
  if (!from || !isfinite(time)) return;
  NSMutableData *d = [NSMutableData dataWithLength:_elements * _parts * 8];
  double *to = d.mutableBytes;
  for (NSUInteger i = 0; i < MIN(count, _elements); i++)
    for (int k = 0; k < _parts; k++) to[i * _parts + k] = doubles ? ((const double *)from)[i * _wide + k] : ((const float *)from)[i * _wide + k];
  NSUInteger at = [self _apxAfter:time];
  if (at && _times[at - 1].doubleValue == time) _samples[at - 1] = d;
  else [_times insertObject:@(time) atIndex:at], [_samples insertObject:d atIndex:at];
  _precision = doubles ? MDLDataPrecisionDouble : MDLDataPrecisionFloat;
}
- (NSUInteger)_apxGet:(void *)to doubles:(BOOL)doubles most:(NSUInteger)most at:(double)time {
  NSUInteger n = MIN(most, _elements), later = [self _apxAfter:isnan(time) ? 0 : time];
  const double *a = NULL, *b = NULL;
  double t = 0;
  if (_times.count) {
    NSUInteger i = later ? later - 1 : 0, j = MIN(later, _times.count - 1);
    a = _samples[i].bytes, b = _samples[j].bytes;
    double t0 = _times[i].doubleValue, t1 = _times[j].doubleValue;
    if (t1 > t0 && _interpolation == MDLAnimatedValueInterpolationLinear) t = MAX(0, (time - t0) / (t1 - t0));
  }
  for (NSUInteger i = 0; i < n; i++) {
    double v[16] = {0};
    if (_turns && a && t > 0) {
      simd_quatd q[2] = {0};
      memcpy(q, a + i * 4, 32), memcpy(q + 1, b + i * 4, 32);
      q[0] = slerp(q[0], q[1], t), memcpy(v, q, 32);
    } else for (int k = 0; k < _parts; k++) {
      v[k] = a ? a[i * _parts + k] : _parts == 16 ? k % 5 == 0 : _turns ? k == 3 : 0;  // UNDOCUMENTED: a matrix or a turn that was never set changes nothing
      if (a && t > 0) v[k] += (b[i * _parts + k] - v[k]) * t;
    }
    for (int k = 0; k < _wide; k++)
      if (doubles) ((double *)to)[i * _wide + k] = v[k];
      else ((float *)to)[i * _wide + k] = v[k];
  }
  return n;
}
- (void)_apxReset:(const void *)from doubles:(BOOL)doubles count:(NSUInteger)count times:(const NSTimeInterval *)times count:(NSUInteger)n {
  [self clear];
  size_t step = _elements * _wide * (doubles ? 8 : 4);
  for (NSUInteger i = 0; i < n && times; i++) {
    NSUInteger before = i * _elements;
    if (count <= before) break;
    [self _apxSet:(const char *)from + i * step doubles:doubles count:count - before at:times[i]];
  }
}
- (NSUInteger)_apxAll:(void *)to doubles:(BOOL)doubles most:(NSUInteger)most {
  NSUInteger done = 0;
  for (NSUInteger s = 0; s < _samples.count && done < most; s++) {
    const double *from = _samples[s].bytes;
    for (NSUInteger i = 0; i < _elements && done < most; i++, done++)
      for (int k = 0; k < _wide; k++) {
        double v = k < _parts ? from[i * _parts + k] : 0;
        if (doubles) ((double *)to)[done * _wide + k] = v; else ((float *)to)[done * _wide + k] = v;
      }
  }
  return done;
}
@end

#define ONE(W, T, name, DOUBLES) \
  - (void)set##W:(T)v atTime:(NSTimeInterval)time { [self _apxSet:&v doubles:DOUBLES count:1 at:time]; } \
  - (T)name##AtTime:(NSTimeInterval)time { T v = {0}; [self _apxGet:&v doubles:DOUBLES most:1 at:time]; return v; } \
  - (void)resetWith##W##Array:(const T *)v atTimes:(const NSTimeInterval *)times count:(NSUInteger)count { [self _apxReset:v doubles:DOUBLES count:count times:times count:count]; } \
  - (NSUInteger)get##W##Array:(T *)v maxCount:(NSUInteger)most { return [self _apxAll:v doubles:DOUBLES most:most]; }
#define MANY(W, T, DOUBLES) \
  - (void)set##W##Array:(const T *)v count:(NSUInteger)count atTime:(NSTimeInterval)time { [self _apxSet:v doubles:DOUBLES count:count at:time]; } \
  - (void)resetWith##W##Array:(const T *)v count:(NSUInteger)count atTimes:(const NSTimeInterval *)times count:(NSUInteger)n { [self _apxReset:v doubles:DOUBLES count:count times:times count:n]; } \
  - (NSUInteger)get##W##Array:(T *)v maxCount:(NSUInteger)most atTime:(NSTimeInterval)time { return [self _apxGet:v doubles:DOUBLES most:most at:time]; } \
  - (NSUInteger)get##W##Array:(T *)v maxCount:(NSUInteger)most { return [self _apxAll:v doubles:DOUBLES most:most]; }
@implementation MDLAnimatedScalar
ONE(Float, float, float, NO) ONE(Double, double, double, YES)
@end
@implementation MDLAnimatedVector2
- (instancetype)init { return [self _initApxParts:2 wide:2 count:1]; }
ONE(Float2, vector_float2, float2, NO) ONE(Double2, vector_double2, double2, YES)
@end
@implementation MDLAnimatedVector3
- (instancetype)init { return [self _initApxParts:3 wide:4 count:1]; }
ONE(Float3, vector_float3, float3, NO) ONE(Double3, vector_double3, double3, YES)
@end
@implementation MDLAnimatedVector4
- (instancetype)init { return [self _initApxParts:4 wide:4 count:1]; }
ONE(Float4, vector_float4, float4, NO) ONE(Double4, vector_double4, double4, YES)
@end
@implementation MDLAnimatedMatrix4x4
- (instancetype)init { return [self _initApxParts:16 wide:16 count:1]; }
ONE(Float4x4, matrix_float4x4, float4x4, NO) ONE(Double4x4, matrix_double4x4, double4x4, YES)
@end
@implementation MDLAnimatedQuaternion
- (instancetype)init { if ((self = [self _initApxParts:4 wide:4 count:1])) _turns = YES; return self; }
ONE(FloatQuaternion, simd_quatf, floatQuaternion, NO) ONE(DoubleQuaternion, simd_quatd, doubleQuaternion, YES)
@end
@implementation MDLAnimatedScalarArray
- (id)initWithElementCount:(NSUInteger)n { return [self _initApxParts:1 wide:1 count:n]; }
- (NSUInteger)elementCount { return _elements; }
MANY(Float, float, NO) MANY(Double, double, YES)
@end
@implementation MDLAnimatedVector3Array
- (id)initWithElementCount:(NSUInteger)n { return [self _initApxParts:3 wide:4 count:n]; }
- (NSUInteger)elementCount { return _elements; }
MANY(Float3, vector_float3, NO) MANY(Double3, vector_double3, YES)
@end
@implementation MDLAnimatedQuaternionArray
- (id)initWithElementCount:(NSUInteger)n { if ((self = [self _initApxParts:4 wide:4 count:n])) _turns = YES; return self; }
- (NSUInteger)elementCount { return _elements; }
MANY(FloatQuaternion, simd_quatf, NO) MANY(DoubleQuaternion, simd_quatd, YES)
@end

@implementation MDLMatrix4x4Array {
  NSMutableData *_all;  // doubles
}
- (instancetype)initWithElementCount:(NSUInteger)n {
  if ((self = [super init])) _elementCount = MIN(n, (NSUInteger)1 << 22), [self clear];
  return self;
}
- (instancetype)init { return [self initWithElementCount:0]; }
- (void)clear {  // UNDOCUMENTED: the count stays, and the matrices change nothing
  _all = [NSMutableData dataWithLength:_elementCount * 128], _precision = MDLDataPrecisionUndefined;
  for (NSUInteger i = 0; i < _elementCount * 16; i++) if (i % 16 % 5 == 0) ((double *)_all.mutableBytes)[i] = 1;
}
- (id)copyWithZone:(NSZone *)zone {
  MDLMatrix4x4Array *o = [[self.class alloc] initWithElementCount:_elementCount];
  o->_all = [_all mutableCopy], o->_precision = _precision;
  return o;
}
- (void)setFloat4x4Array:(const matrix_float4x4 *)v count:(NSUInteger)n { for (NSUInteger i = 0; i < MIN(n, _elementCount) * 16; i++) ((double *)_all.mutableBytes)[i] = ((const float *)v)[i]; _precision = MDLDataPrecisionFloat; }
- (void)setDouble4x4Array:(const matrix_double4x4 *)v count:(NSUInteger)n { memcpy(_all.mutableBytes, v, MIN(n, _elementCount) * 128), _precision = MDLDataPrecisionDouble; }
- (NSUInteger)getFloat4x4Array:(matrix_float4x4 *)v maxCount:(NSUInteger)most { NSUInteger n = MIN(most, _elementCount); for (NSUInteger i = 0; i < n * 16; i++) ((float *)v)[i] = ((const double *)_all.bytes)[i]; return n; }
- (NSUInteger)getDouble4x4Array:(matrix_double4x4 *)v maxCount:(NSUInteger)most { NSUInteger n = MIN(most, _elementCount); if (n) memcpy(v, _all.bytes, n * 128); return n; }
@end

// ---- Transforms ----
static simd_double4x4 turned(int axis, double a) {
  double c = cos(a), s = sin(a);
  int j = (axis + 1) % 3, k = (axis + 2) % 3;
  simd_double4x4 m = matrix_identity_double4x4;
  m.columns[j][j] = c, m.columns[j][k] = s, m.columns[k][j] = -s, m.columns[k][k] = c;
  return m;
}
static simd_double4x4 moved(simd_double3 t) { simd_double4x4 m = matrix_identity_double4x4; m.columns[3] = simd_make_double4(t, 1); return m; }
static simd_double4x4 sized(simd_double3 s) { simd_double4x4 m = matrix_identity_double4x4; for (int i = 0; i < 3; i++) m.columns[i][i] = s[i]; return m; }
static matrix_float4x4 narrow(simd_double4x4 m) { matrix_float4x4 r; for (int i = 0; i < 4; i++) r.columns[i] = (vector_float4){m.columns[i].x, m.columns[i].y, m.columns[i].z, m.columns[i].w}; return r; }

typedef struct { V3 t, r, h, s; } Factors;
// UNDOCUMENTED: a point is scaled, sheared (x by y, x by z, y by z), turned about x, then y, then z, and moved.
static M4 whole(Factors f) {
  simd_double4x4 shear = matrix_identity_double4x4;
  shear.columns[1].x = f.h.x, shear.columns[2].x = f.h.y, shear.columns[2].y = f.h.z;
  simd_double4x4 m = simd_mul(shear, sized((simd_double3){f.s.x, f.s.y, f.s.z}));
  m = simd_mul(simd_mul(simd_mul(turned(2, f.r.z), turned(1, f.r.y)), turned(0, f.r.x)), m);
  return narrow(simd_mul(moved((simd_double3){f.t.x, f.t.y, f.t.z}), m));
}
static Factors factors(M4 m) {
  Factors f = {{0, 0, 0}, {0, 0, 0}, {0, 0, 0}, {1, 1, 1}};
  if (m.columns[0].w || m.columns[1].w || m.columns[2].w || m.columns[3].w != 1) return f;  // documented: those of no change
  V3 x = m.columns[0].xyz, y = m.columns[1].xyz, z = m.columns[2].xyz;
  f.t = m.columns[3].xyz;
  // each axis without what it has of those before it
  f.s.x = simd_length(x);
  V3 u = apx_unit(x, (V3){1, 0, 0});
  f.h.x = simd_dot(u, y), y -= u * f.h.x, f.s.y = simd_length(y);
  V3 v = apx_unit(y, apx_across(u));
  f.h.y = simd_dot(u, z), z -= u * f.h.y, f.h.z = simd_dot(v, z), z -= v * f.h.z, f.s.z = simd_length(z);
  V3 w = apx_unit(z, simd_cross(u, v));
  if (simd_dot(simd_cross(u, v), w) < 0) u = -u, f.s.x = -f.s.x, f.h.x = -f.h.x, f.h.y = -f.h.y;  // a mirror
  if (f.s.y) f.h.x /= f.s.y;
  if (f.s.z) f.h.y /= f.s.z, f.h.z /= f.s.z;
  f.r.y = asinf(MAX(-1, MIN(1, -u.z)));
  if (fabsf(u.z) < 0.99999f) f.r.x = atan2f(v.z, w.z), f.r.z = atan2f(u.y, u.x);
  else f.r.x = atan2f(-w.y, v.y);
  return f;
}
@implementation MDLTransform {
  MDLAnimatedVector3 *_t, *_r, *_h, *_s;
  MDLAnimatedMatrix4x4 *_m;  // whole matrices; what is set last counts
  M4 _still;
  int _keyed;  // which of the four have times that an app gave; the others have one value
}
@synthesize resetsTransform = _resetsTransform;
- (instancetype)init { return [self initWithMatrix:matrix_identity_float4x4]; }
- (instancetype)initWithIdentity { return [self init]; }
- (instancetype)initWithMatrix:(M4)m { return [self initWithMatrix:m resetsTransform:NO]; }
- (instancetype)initWithMatrix:(M4)m resetsTransform:(BOOL)resets {
  if ((self = [super init])) [self setMatrix:m], _resetsTransform = resets;
  return self;
}
- (instancetype)initWithTransformComponent:(id<MDLTransformComponent>)c { return [self initWithTransformComponent:c resetsTransform:c.resetsTransform]; }
- (instancetype)initWithTransformComponent:(id<MDLTransformComponent>)c resetsTransform:(BOOL)resets {
  if (!(self = [self initWithMatrix:c ? c.matrix : matrix_identity_float4x4 resetsTransform:resets])) return nil;
  if ([(id)c isKindOfClass:MDLTransform.class]) {
    MDLTransform *o = (MDLTransform *)c;
    _t = [o->_t copy], _r = [o->_r copy], _h = [o->_h copy], _s = [o->_s copy], _m = [o->_m copy], _still = o->_still, _keyed = o->_keyed;
  } else if ([(id)c respondsToSelector:@selector(localTransformAtTime:)]) for (NSNumber *k in c.keyTimes) [self setMatrix:[c localTransformAtTime:k.doubleValue] forTime:k.doubleValue];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithTransformComponent:self]; }
- (void)setIdentity { self.matrix = matrix_identity_float4x4; }
- (void)setMatrix:(M4)m {
  _still = m, _m = nil, _keyed = 0;
  Factors f = factors(m);
  V3 v[4] = {f.t, f.r, f.h, f.s};
  MDLAnimatedVector3 *__strong *all[4] = {&_t, &_r, &_h, &_s};
  for (int i = 0; i < 4; i++) *all[i] = [MDLAnimatedVector3 new], [*all[i] setFloat3:v[i] atTime:0];
}
- (void)setLocalTransform:(M4)m { self.matrix = m; }
- (NSArray<NSNumber *> *)keyTimes {
  NSMutableOrderedSet *all = [NSMutableOrderedSet new];
  if (_m) [all addObjectsFromArray:_m.keyTimes];
  else for (MDLAnimatedVector3 *v in @[_t, _r, _h, _s]) if (v.isAnimated || v.minimumTime) [all addObjectsFromArray:v.keyTimes];
  [all sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [a compare:b]; }];
  return all.array;
}
- (NSTimeInterval)minimumTime { return self.keyTimes.firstObject.doubleValue; }
- (NSTimeInterval)maximumTime { return self.keyTimes.lastObject.doubleValue; }
- (M4)matrix { return [self localTransformAtTime:self.minimumTime]; }
- (M4)localTransformAtTime:(NSTimeInterval)time {
  if (_m) return [_m float4x4AtTime:time];
  if (_still.columns[3].w) return _still;  // as it was given, to the last bit
  return whole([self _apxFactors:time]);
}
- (Factors)_apxFactors:(NSTimeInterval)t { return _m ? factors([_m float4x4AtTime:t]) : (Factors){[_t float3AtTime:t], [_r float3AtTime:t], [_h float3AtTime:t], [_s float3AtTime:t]}; }
- (void)setMatrix:(M4)m forTime:(NSTimeInterval)time {
  if (!_m) _m = [MDLAnimatedMatrix4x4 new];
  [_m setFloat4x4:m atTime:time];
}
- (void)setLocalTransform:(M4)m forTime:(NSTimeInterval)time { [self setMatrix:m forTime:time]; }
- (void)_apxApart {  // one of the factors is set: the matrices become factors
  _still = (M4){0};
  if (!_m) return;
  MDLAnimatedMatrix4x4 *m = _m;
  _keyed = 15, _m = nil, _t = [MDLAnimatedVector3 new], _r = [MDLAnimatedVector3 new], _h = [MDLAnimatedVector3 new], _s = [MDLAnimatedVector3 new];
  for (NSNumber *k in m.keyTimes) {
    double t = k.doubleValue;
    Factors f = factors([m float4x4AtTime:t]);
    [_t setFloat3:f.t atTime:t], [_r setFloat3:f.r atTime:t], [_h setFloat3:f.h atTime:t], [_s setFloat3:f.s atTime:t];
  }
}
#define FACTOR(name, Name, ivar, field, bit) \
  - (V3)name { return [self name##AtTime:self.minimumTime]; } \
  - (V3)name##AtTime:(NSTimeInterval)t { return [self _apxFactors:t].field; } \
  - (void)set##Name:(V3)v { [self _apxApart]; _keyed &= ~bit, ivar = [MDLAnimatedVector3 new]; [ivar setFloat3:v atTime:0]; } \
  - (void)set##Name:(V3)v forTime:(NSTimeInterval)t { [self _apxApart]; if (!(_keyed & bit)) _keyed |= bit, [ivar clear]; [ivar setFloat3:v atTime:t]; }
FACTOR(translation, Translation, _t, t, 1) FACTOR(rotation, Rotation, _r, r, 2) FACTOR(shear, Shear, _h, h, 4) FACTOR(scale, Scale, _s, s, 8)
- (M4)rotationMatrixAtTime:(NSTimeInterval)t { return whole((Factors){{0, 0, 0}, [self rotationAtTime:t], {0, 0, 0}, {1, 1, 1}}); }
+ (M4)globalTransformWithObject:(MDLObject *)o atTime:(NSTimeInterval)time {
  M4 m = matrix_identity_float4x4;
  for (int n = 0; o && n < ApxMostDepth; o = o.parent, n++) {
    id<MDLTransformComponent> t = o.transform;
    if (!t) continue;
    m = simd_mul([(id)t respondsToSelector:@selector(localTransformAtTime:)] ? [t localTransformAtTime:time] : t.matrix, m);
    if (t.resetsTransform) break;
  }
  return m;
}
@end

// ---- Transforms made of steps, as OpenUSD has them ----
@interface ApxMDLStep : NSObject {
 @public
  NSString *_name;
  MDLAnimatedValue *_value;
  bool _inverse;
  int _order;
}
@end
@implementation ApxMDLStep
- (instancetype)initWithName:(NSString *)name value:(MDLAnimatedValue *)value inverse:(bool)inverse { if ((self = [super init])) _name = [name copy], _value = value, _inverse = inverse; return self; }
- (NSString *)name { return _name; }
- (id)animatedValue { return _value; }
- (bool)IsInverseOp { return _inverse; }
- (simd_double4x4)make:(NSTimeInterval)t { return matrix_identity_double4x4; }
- (matrix_double4x4)double4x4AtTime:(NSTimeInterval)t { simd_double4x4 m = _value.timeSampleCount ? [self make:t] : matrix_identity_double4x4; return _inverse ? simd_inverse(m) : m; }
- (matrix_float4x4)float4x4AtTime:(NSTimeInterval)t { return narrow([self double4x4AtTime:t]); }
- (id)copyWithZone:(NSZone *)zone { ApxMDLStep *o = [[self.class alloc] initWithName:_name value:[_value copy] inverse:_inverse]; o->_order = _order; return o; }
@end
#define STEP(cls, V, ...) \
  @interface cls##Made : ApxMDLStep @end \
  @implementation cls##Made \
  - (simd_double4x4)make:(NSTimeInterval)t { V *v = (V *)_value; __VA_ARGS__ } \
  @end
// The classes of the documentation have no common class above them but NSObject: each hands over to a step.
#define OP(cls, V) \
  @interface cls () { @public ApxMDLStep *_step; } @end \
  @implementation cls \
  - (NSString *)name { return _step.name; } \
  - (V *)animatedValue { return (V *)_step.animatedValue; } \
  - (bool)IsInverseOp { return [_step IsInverseOp]; } \
  - (matrix_float4x4)float4x4AtTime:(NSTimeInterval)t { return _step ? [_step float4x4AtTime:t] : matrix_identity_float4x4; } \
  - (matrix_double4x4)double4x4AtTime:(NSTimeInterval)t { return _step ? [_step double4x4AtTime:t] : matrix_identity_double4x4; } \
  - (id)copyWithZone:(NSZone *)zone { cls *o = [cls new]; o->_step = [_step copy]; return o; } \
  @end
STEP(MDLTransformRotateXOp, MDLAnimatedScalar, return turned(0, [v doubleAtTime:t]);)  // UNDOCUMENTED: in radians, as MDLTransform's
STEP(MDLTransformRotateYOp, MDLAnimatedScalar, return turned(1, [v doubleAtTime:t]);)
STEP(MDLTransformRotateZOp, MDLAnimatedScalar, return turned(2, [v doubleAtTime:t]);)
STEP(MDLTransformRotateOp, MDLAnimatedVector3, {
  static const uint8_t orders[6][3] = {{0, 1, 2}, {0, 2, 1}, {1, 0, 2}, {1, 2, 0}, {2, 0, 1}, {2, 1, 0}};  // the first turns first
  vector_double3 a = [v double3AtTime:t];
  const uint8_t *o = orders[_order >= 0 && _order < 6 ? _order : 0];
  return simd_mul(simd_mul(turned(o[2], a[o[2]]), turned(o[1], a[o[1]])), turned(o[0], a[o[0]]));
})
STEP(MDLTransformTranslateOp, MDLAnimatedVector3, return moved([v double3AtTime:t]);)
STEP(MDLTransformScaleOp, MDLAnimatedVector3, return sized([v double3AtTime:t]);)
STEP(MDLTransformMatrixOp, MDLAnimatedMatrix4x4, return [v double4x4AtTime:t];)
STEP(MDLTransformOrientOp, MDLAnimatedQuaternion, { simd_quatd q = [v doubleQuaternionAtTime:t]; return simd_length_squared(q.vector) > 0 ? simd_matrix4x4(simd_normalize(q)) : matrix_identity_double4x4; })
OP(MDLTransformRotateXOp, MDLAnimatedScalar) OP(MDLTransformRotateYOp, MDLAnimatedScalar) OP(MDLTransformRotateZOp, MDLAnimatedScalar) OP(MDLTransformRotateOp, MDLAnimatedVector3) OP(MDLTransformTranslateOp, MDLAnimatedVector3)
OP(MDLTransformScaleOp, MDLAnimatedVector3) OP(MDLTransformMatrixOp, MDLAnimatedMatrix4x4) OP(MDLTransformOrientOp, MDLAnimatedQuaternion)

@implementation MDLTransformStack {
  NSMutableArray<id<MDLTransformOp>> *_ops;
}
@synthesize resetsTransform = _resetsTransform;
- (id)init { if ((self = [super init])) _ops = [NSMutableArray new]; return self; }
- (id)copyWithZone:(NSZone *)zone { MDLTransformStack *o = [self.class new]; for (id op in _ops) [o->_ops addObject:[op copy]]; o->_resetsTransform = _resetsTransform; return o; }
#define ADD(method, cls, V, ...) - (cls *)method { cls *op = [cls new]; op->_step = [[cls##Made alloc] initWithName:name value:[V new] inverse:inverse]; __VA_ARGS__ [_ops addObject:op]; return op; }
ADD(addTranslateOp:(NSString *)name inverse:(bool)inverse, MDLTransformTranslateOp, MDLAnimatedVector3)
ADD(addRotateXOp:(NSString *)name inverse:(bool)inverse, MDLTransformRotateXOp, MDLAnimatedScalar)
ADD(addRotateYOp:(NSString *)name inverse:(bool)inverse, MDLTransformRotateYOp, MDLAnimatedScalar)
ADD(addRotateZOp:(NSString *)name inverse:(bool)inverse, MDLTransformRotateZOp, MDLAnimatedScalar)
ADD(addRotateOp:(NSString *)name order:(MDLTransformOpRotationOrder)order inverse:(bool)inverse, MDLTransformRotateOp, MDLAnimatedVector3, op->_step->_order = (int)order;)
ADD(addScaleOp:(NSString *)name inverse:(bool)inverse, MDLTransformScaleOp, MDLAnimatedVector3)
ADD(addMatrixOp:(NSString *)name inverse:(bool)inverse, MDLTransformMatrixOp, MDLAnimatedMatrix4x4)
ADD(addOrientOp:(NSString *)name inverse:(bool)inverse, MDLTransformOrientOp, MDLAnimatedQuaternion)
- (MDLAnimatedValue *)animatedValueWithName:(NSString *)name { for (id op in _ops) if ([[op name] isEqual:name]) return [op animatedValue]; return nil; }
- (NSUInteger)count { return _ops.count; }
- (NSArray<id<MDLTransformOp>> *)transformOps { return [_ops copy]; }
- (matrix_double4x4)double4x4AtTime:(NSTimeInterval)t {  // as in OpenUSD: the last step is the first that a point meets
  matrix_double4x4 m = matrix_identity_double4x4;
  for (id<MDLTransformOp> op in _ops) m = simd_mul(m, [op double4x4AtTime:t]);
  return m;
}
- (matrix_float4x4)float4x4AtTime:(NSTimeInterval)t { return narrow([self double4x4AtTime:t]); }
- (NSArray<NSNumber *> *)keyTimes {
  NSMutableSet *all = [NSMutableSet new];
  for (id op in _ops) { MDLAnimatedValue *v = [op animatedValue]; if (v.isAnimated) [all addObjectsFromArray:v.keyTimes]; }
  return [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
}
- (NSTimeInterval)minimumTime { return self.keyTimes.firstObject.doubleValue; }
- (NSTimeInterval)maximumTime { return self.keyTimes.lastObject.doubleValue; }
- (M4)matrix { return [self float4x4AtTime:self.minimumTime]; }
- (M4)localTransformAtTime:(NSTimeInterval)t { return [self float4x4AtTime:t]; }
- (void)setMatrix:(M4)m { [_ops removeAllObjects]; [[self addMatrixOp:@"transform" inverse:false].animatedValue setFloat4x4:m atTime:0]; }  // UNDOCUMENTED: all steps become one
- (void)setLocalTransform:(M4)m { self.matrix = m; }
- (void)setLocalTransform:(M4)m forTime:(NSTimeInterval)t {
  MDLTransformMatrixOp *op = _ops.count == 1 && [(id)_ops[0] isKindOfClass:MDLTransformMatrixOp.class] ? (id)_ops[0] : nil;
  if (!op) [_ops removeAllObjects], op = [self addMatrixOp:@"transform" inverse:false];
  [op.animatedValue setFloat4x4:m atTime:t];
}
+ (M4)globalTransformWithObject:(MDLObject *)o atTime:(NSTimeInterval)t { return [MDLTransform globalTransformWithObject:o atTime:t]; }
@end

void ApxModelIOHere(void) {}  // what the libraries that load this one ask for
