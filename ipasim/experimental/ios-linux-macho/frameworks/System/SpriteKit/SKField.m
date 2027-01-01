// Forces that fill a place. UNDOCUMENTED: distances count in metres of 150 points, so that a strength of 1 is felt.
#import "SpriteKit_Private.h"

static const double kMetre = 150;
typedef NS_ENUM(NSInteger, ApxField) {
  ApxFieldDrag, ApxFieldElectric, ApxFieldLinear, ApxFieldMagnetic, ApxFieldNoise, ApxFieldRadial, ApxFieldSpring, ApxFieldTurbulence, ApxFieldVelocity, ApxFieldVortex, ApxFieldCustom
};
@interface SKFieldNode ()
@property (nonatomic) NSInteger _apxKind;
@end
@implementation SKFieldNode {
  SKFieldForceEvaluator _block;
  double _time;
  NSData *_pixels;  // of the texture
  size_t _wide, _high;
}
+ (NSArray *)_apxKeys {
  return [@[@"_apxKind", @"enabled", @"exclusive", @"region", @"minimumRadius", @"categoryBitMask", @"strength", @"falloff", @"animationSpeed", @"smoothness", @"_apxWay", @"texture"]
      arrayByAddingObjectsFromArray:[super _apxKeys]];
}
- (NSArray *)_apxWay { return @[@(_direction.x), @(_direction.y), @(_direction.z)]; }
- (void)set_apxWay:(NSArray *)v { if (v.count == 3) _direction = (vector_float3){[v[0] floatValue], [v[1] floatValue], [v[2] floatValue]}; }
- (instancetype)init {
  if ((self = [super init])) {
    __apxKind = ApxFieldCustom;
    _enabled = YES;
    _strength = 1;
    _minimumRadius = 1e-5;
    _categoryBitMask = UINT32_MAX;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  SKFieldNode *f = [super copyWithZone:zone];
  f->_block = _block;
  return f;
}
static SKFieldNode *make(Class class, ApxField kind, float falloff) {
  SKFieldNode *f = [class new];
  f._apxKind = kind, f.falloff = falloff;
  return f;
}
+ (SKFieldNode *)dragField { return make(self, ApxFieldDrag, 0); }
+ (SKFieldNode *)electricField { return make(self, ApxFieldElectric, 2); }
+ (SKFieldNode *)magneticField { return make(self, ApxFieldMagnetic, 2); }
+ (SKFieldNode *)radialGravityField { return make(self, ApxFieldRadial, 2); }
+ (SKFieldNode *)springField { return make(self, ApxFieldSpring, -1); }
+ (SKFieldNode *)vortexField { return make(self, ApxFieldVortex, 2); }
+ (SKFieldNode *)linearGravityFieldWithVector:(vector_float3)v {
  SKFieldNode *f = make(self, ApxFieldLinear, 0);
  f.direction = v;
  return f;
}
+ (SKFieldNode *)velocityFieldWithVector:(vector_float3)v {
  SKFieldNode *f = make(self, ApxFieldVelocity, 0);
  f.direction = v;
  return f;
}
+ (SKFieldNode *)velocityFieldWithTexture:(SKTexture *)texture {
  SKFieldNode *f = make(self, ApxFieldVelocity, 0);
  f.texture = texture;
  f.region = [[SKRegion alloc] initWithSize:texture.size];
  return f;
}
+ (SKFieldNode *)noiseFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed {
  SKFieldNode *f = make(self, ApxFieldNoise, 0);
  f.smoothness = smoothness, f.animationSpeed = speed;
  return f;
}
+ (SKFieldNode *)turbulenceFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed {
  SKFieldNode *f = [self noiseFieldWithSmoothness:smoothness animationSpeed:speed];
  f._apxKind = ApxFieldTurbulence;
  return f;
}
+ (SKFieldNode *)customFieldWithEvaluationBlock:(SKFieldForceEvaluator)block {
  SKFieldNode *f = make(self, ApxFieldCustom, 0);
  f->_block = [block copy];
  return f;
}
- (void)setTexture:(SKTexture *)texture { _texture = texture, _pixels = nil; }
- (void)_apxTick:(double)dt { _time += dt * _animationSpeed; }

// A value between -1 and 1 that changes slowly from place to place and in time.
static double wave(double x, double y, double t, int seed) {
  return (sin(x + 1.7 * seed + t) + sin(1.3 * y - 0.9 * seed + 1.1 * t) + sin(0.7 * (x + y) + 2.3 * seed - 0.8 * t)) / 3;
}
- (vector_float3)_apxPixel:(CGPoint)p {
  if (!_pixels) {
    CGFloat scale = 1;
    CGImageRef image = _texture.CGImage;
    CGSize size = _texture.size;
    CGImageRef plain = image ? ApxSKPicture(CGRectMake(0, 0, size.width, size.height), &scale, ^(CGContextRef c) { CGContextDrawImage(c, CGRectMake(0, 0, size.width, size.height), image); }) : NULL;
    _pixels = plain ? CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(plain))) : [NSData data];
    _wide = plain ? CGImageGetWidth(plain) : 0, _high = plain ? CGImageGetHeight(plain) : 0;
    CGImageRelease(plain);
  }
  CGSize s = _texture.size;
  if (!_wide || !_high || _pixels.length < _wide * _high * 4 || !s.width || !s.height) return (vector_float3){0, 0, 0};
  size_t row = _pixels.length / _high, x = MIN(_wide - 1, (size_t)MAX(0, (p.x / s.width + 0.5) * _wide)), y = MIN(_high - 1, (size_t)MAX(0, (0.5 - p.y / s.height) * _high));
  const uint8_t *q = (const uint8_t *)_pixels.bytes + y * row + x * 4;
  return (vector_float3){q[0] / 127.5f - 1, q[1] / 127.5f - 1, 0};
}
// The force on a body at p in the scene, in points: an acceleration times its mass, or its charge.
- (vector_float3)_apxForceAt:(CGPoint)p speed:(CGVector)v mass:(float)mass charge:(float)charge dt:(double)dt space:(CGT)t {
  if (t.a * t.d - t.b * t.c == 0) return (vector_float3){0, 0, 0};
  CGPoint own = CGPointApplyAffineTransform(p, CGAffineTransformInvert(t));
  double dx = t.tx - p.x, dy = t.ty - p.y, far = hypot(dx, dy), d = MAX(far, MAX(_minimumRadius, 1e-3)) / kMetre;
  double turn = atan2(t.b, t.a), by = _strength * (_falloff ? pow(d, -_falloff) : 1), x = 0, y = 0;
  double nx = far > 1e-6 ? dx / far : 0, ny = far > 1e-6 ? dy / far : 0;  // to the field's middle
  by = MIN(1e6, MAX(-1e6, by));
  switch (__apxKind) {
    case ApxFieldDrag: return (vector_float3){-v.dx * by, -v.dy * by, 0};
    case ApxFieldElectric: x = nx * by * charge / mass, y = ny * by * charge / mass; break;
    case ApxFieldMagnetic: x = -v.dy / kMetre * by * charge / mass, y = v.dx / kMetre * by * charge / mass; break;
    case ApxFieldRadial: case ApxFieldSpring: x = nx * by, y = ny * by; break;
    case ApxFieldVortex: x = ny * by, y = -nx * by; break;  // counterclockwise round the middle
    case ApxFieldLinear: case ApxFieldVelocity: {
      vector_float3 way = _direction;
      if (__apxKind == ApxFieldVelocity && _texture) way = [self _apxPixel:own];
      x = (way.x * cos(turn) - way.y * sin(turn)) * _strength, y = (way.x * sin(turn) + way.y * cos(turn)) * _strength;
      if (__apxKind == ApxFieldVelocity && dt > 0) x = (x * kMetre - v.dx) / dt / kMetre, y = (y * kMetre - v.dy) / dt / kMetre;
      break;
    }
    case ApxFieldNoise: case ApxFieldTurbulence: {
      double fine = 0.02 + 0.2 * (1 - MAX(0, MIN(1, _smoothness)));
      x = wave(own.x * fine, own.y * fine, _time, 1) * by, y = wave(own.x * fine, own.y * fine, _time, 2) * by;
      if (__apxKind == ApxFieldTurbulence) x *= hypot(v.dx, v.dy) / kMetre, y *= hypot(v.dx, v.dy) / kMetre;
      break;
    }
    case ApxFieldCustom: return _block ? _block((vector_float3){own.x, own.y, 0}, (vector_float3){v.dx, v.dy, 0}, mass, charge, dt) : (vector_float3){0, 0, 0};
  }
  return (vector_float3){x * mass * kMetre, y * mass * kMetre, 0};
}
@end
