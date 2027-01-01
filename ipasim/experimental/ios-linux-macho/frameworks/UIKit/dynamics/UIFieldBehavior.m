// Fields: what pushes every item inside a region. The documentation says which way each kind pushes and what it grows
// with, but no units. UNDOCUMENTED, ours: a mass of 1 is 100 by 100 points at a density of 1, forces are in points per
// second each second for that mass, distances are in points, and falloff divides by (distance / 100) to its power.
#include <math.h>
#import <UIKit/UIFieldBehavior.h>
#import "Dynamics_Private.h"

typedef NS_ENUM(int, Kind) {
  Drag, Vortex, RadialGravity, LinearGravity, Velocity, Noise, Turbulence, Spring, Electric, Magnetic, Own
};
typedef CGVector (^Evaluate)(UIFieldBehavior *, CGPoint, CGVector, CGFloat, CGFloat, NSTimeInterval);

// Smooth noise from -1 to 1: values at whole numbers, and curves between them.
static double corner(int64_t x, int64_t y, int64_t z) {
  uint64_t h = (uint64_t)x * 0x9E3779B97F4A7C15u ^ (uint64_t)y * 0xC2B2AE3D27D4EB4Fu ^ (uint64_t)z * 0x165667B19E3779F9u;
  h = (h ^ h >> 30) * 0xBF58476D1CE4E5B9u;
  h = (h ^ h >> 27) * 0x94D049BB133111EBu;
  return (double)((h ^ h >> 31) >> 11) / (double)(1ull << 52) - 1;
}
static double noise(double x, double y, double z) {
  double p[] = {x, y, z}, w[3];
  int64_t c[3];
  for (int i = 0; i < 3; i++) {
    double low = floor(p[i] = fmax(-1e12, fmin(1e12, p[i]))), t = p[i] - low;
    c[i] = (int64_t)low;
    w[i] = t * t * t * (t * (t * 6 - 15) + 10);
  }
  double sum = 0;
  for (int k = 0; k < 8; k++)
    sum += corner(c[0] + (k & 1), c[1] + (k >> 1 & 1), c[2] + (k >> 2)) * (k & 1 ? w[0] : 1 - w[0]) *
           (k & 2 ? w[1] : 1 - w[1]) * (k & 4 ? w[2] : 1 - w[2]);
  return sum;
}

@implementation UIFieldBehavior {
  Kind _kind;
  Evaluate _own;
  CGPoint _position;
  UIRegion *_region;
  CGFloat _strength, _falloff, _least, _smoothness, _speed;
  CGVector _direction;
  double _time;
}
@synthesize position = _position, region = _region, strength = _strength, falloff = _falloff, minimumRadius = _least,
            direction = _direction, smoothness = _smoothness, animationSpeed = _speed;
static UIFieldBehavior *field(Class c, Kind kind) {
  UIFieldBehavior *f = [[c alloc] _apxInitField];
  f->_kind = kind;
  return f;
}
- (instancetype)_apxInitField __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _strength = 1;
    _least = 0.01;  // UNDOCUMENTED: "very small, but not zero"
    _region = [UIRegion infiniteRegion];
  }
  return self;
}
+ (instancetype)dragField { return field(self, Drag); }
+ (instancetype)vortexField { return field(self, Vortex); }
+ (instancetype)springField { return field(self, Spring); }
+ (instancetype)electricField { return field(self, Electric); }
+ (instancetype)magneticField { return field(self, Magnetic); }
+ (instancetype)radialGravityFieldWithPosition:(CGPoint)position {
  UIFieldBehavior *f = field(self, RadialGravity);
  f->_position = position;
  return f;
}
+ (instancetype)linearGravityFieldWithVector:(CGVector)direction {
  UIFieldBehavior *f = field(self, LinearGravity);
  f->_direction = direction;
  return f;
}
+ (instancetype)velocityFieldWithVector:(CGVector)direction {
  UIFieldBehavior *f = field(self, Velocity);
  f->_direction = direction;
  return f;
}
+ (instancetype)noiseFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed {
  UIFieldBehavior *f = field(self, Noise);
  f.smoothness = smoothness;
  f->_speed = speed;
  return f;
}
+ (instancetype)turbulenceFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed {
  UIFieldBehavior *f = field(self, Turbulence);
  f.smoothness = smoothness;
  f->_speed = speed;
  return f;
}
+ (instancetype)fieldWithEvaluationBlock:(Evaluate)block {
  UIFieldBehavior *f = field(self, Own);
  f->_own = [block copy];
  return f;
}
- (NSArray *)items { return [_all copy]; }
- (void)addItem:(id<UIDynamicItem>)item { [self _apxAdd:item]; }
- (void)removeItem:(id<UIDynamicItem>)item { [self _apxRemove:item]; }
#define WAKES(type, Name, _ivar)   \
  -(void)set##Name : (type)value { \
    _ivar = value;                 \
    [_animator _apxWake];          \
  }
WAKES(CGPoint, Position, _position)
WAKES(CGFloat, Strength, _strength)
WAKES(CGFloat, Falloff, _falloff)
WAKES(CGFloat, MinimumRadius, _least)
WAKES(CGVector, Direction, _direction)
- (void)setRegion:(UIRegion *)region {
  _region = region ?: [UIRegion infiniteRegion];
  [_animator _apxWake];
}
- (void)setSmoothness:(CGFloat)s {
  _smoothness = s > 0 ? fmin(s, 1) : 0;
  [_animator _apxWake];
}
- (CGFloat)animationSpeed { return _kind == Noise || _kind == Turbulence ? _speed : 0; }
- (void)setAnimationSpeed:(CGFloat)speed {
  _speed = speed;
  [_animator _apxWake];
}
// The items inside, with the way there from the middle.
- (void)_apxInside:(void (^)(ApxItem *item, double dx, double dy))block {
  for (id<UIDynamicItem> item in [_all copy]) {
    ApxItem *i = [_animator _apxOf:item];
    double dx = i->_b.at.x - _position.x, dy = i->_b.at.y - _position.y;
    if (i->_b.light && [_region containsPoint:CGPointMake(dx, dy)]) block(i, dx, dy);
  }
}
- (void)_apxPush:(double)h {
  if (_kind == Velocity) return;
  _time += h * _speed;
  [self _apxInside:^(ApxItem *i, double dx, double dy) {
    ApxBody *b = &i->_b;
    double far = hypot(dx, dy), r = fmax(far, _least), s = _strength;
    // Nearer than the least radius counts as being there.
    if (far > 0 && far < r) dx *= r / far, dy *= r / far;
    if (_falloff && r > 0) s *= pow(r / 100, -_falloff);
    double ax = 0, ay = 0, light = b->light;
    switch (_kind) {
      case Drag: {
        double keep = 1 / (1 + fmax(0, s * light * h));  // never past standing still
        ax = b->v.x * (keep - 1) / h, ay = b->v.y * (keep - 1) / h;
        break;
      }
      case Vortex: ax = s * dy, ay = -s * dx; break;  // counterclockwise, y goes down
      case RadialGravity: ax = -s * dx, ay = -s * dy; break;
      case LinearGravity: ax = s * _direction.dx * 1000, ay = s * _direction.dy * 1000; break;  // as gravity
      case Spring: ax = -s * dx * light, ay = -s * dy * light; break;
      case Electric:
        if (far > 0) ax = s * i->_charge * light * 100 * dx / r, ay = s * i->_charge * light * 100 * dy / r;
        break;
      case Magnetic: {  // turns the velocity, and makes it neither more nor less
        ApxV2 v = ApxTurned(b->v, fmax(-M_PI, fmin(M_PI, -s * i->_charge * light * h)));
        if (isfinite(v.x) && isfinite(v.y)) b->v = v;
        return;
      }
      case Noise:
      case Turbulence: {
        double cell = 10 + 190 * _smoothness, x = b->at.x / cell, y = b->at.y / cell;
        double by = _kind == Noise ? 100 : hypot(b->v.x, b->v.y);
        ax = s * by * noise(x, y, _time), ay = s * by * noise(x + 1000.5, y + 1000.5, _time);
        break;
      }
      case Own: {
        CGVector f = _own ? _own(self, CGPointMake(b->at.x, b->at.y), CGVectorMake(b->v.x, b->v.y), 1 / light,
                                 i->_charge, h)
                          : CGVectorMake(0, 0);
        ax = f.dx * light, ay = f.dy * light;
        break;
      }
      case Velocity: return;
    }
    if (!isfinite(ax) || !isfinite(ay)) return;
    double much = hypot(ax, ay), most = 1e6;
    if (much > most) ax *= most / much, ay *= most / much;
    b->v.x += ax * h, b->v.y += ay * h;
  }];
}
- (void)_apxRule:(double)h {
  if (_kind != Velocity) return;
  [self _apxInside:^(ApxItem *i, double dx, double dy) {
    double r = fmax(hypot(dx, dy), _least), s = _falloff && r > 0 ? _strength * pow(r / 100, -_falloff) : _strength;
    ApxV2 v = {_direction.dx * s, _direction.dy * s};
    if (isfinite(v.x) && isfinite(v.y)) i->_b.v = v;
  }];
}
@end
