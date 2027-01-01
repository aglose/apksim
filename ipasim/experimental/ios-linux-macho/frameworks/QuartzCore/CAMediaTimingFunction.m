#import "QuartzCore_Private.h"
#include <math.h>

CAMediaTimingFillMode const kCAFillModeForwards = @"forwards", kCAFillModeBackwards = @"backwards",
                            kCAFillModeBoth = @"both", kCAFillModeRemoved = @"removed";
CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear = @"linear", kCAMediaTimingFunctionEaseIn = @"easeIn",
                                kCAMediaTimingFunctionEaseOut = @"easeOut",
                                kCAMediaTimingFunctionEaseInEaseOut = @"easeInEaseOut",
                                kCAMediaTimingFunctionDefault = @"default";

CFTimeInterval CACurrentMediaTime(void) { return apx_now(); }

@implementation CAMediaTimingFunction {
  float _c[4];
}
+ (BOOL)supportsSecureCoding {
  return YES;
}
+ (instancetype)functionWithName:(NSString *)name {
  static NSMutableDictionary *named;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    named = [NSMutableDictionary dictionary];
    named[kCAMediaTimingFunctionLinear] = [[CAMediaTimingFunction alloc] initWithControlPoints:0:0:1:1];
    named[kCAMediaTimingFunctionEaseIn] = [[CAMediaTimingFunction alloc] initWithControlPoints:0.42:0:1:1];
    named[kCAMediaTimingFunctionEaseOut] = [[CAMediaTimingFunction alloc] initWithControlPoints:0:0:0.58:1];
    named[kCAMediaTimingFunctionEaseInEaseOut] = [[CAMediaTimingFunction alloc] initWithControlPoints:0.42:0:0.58:1];
    named[kCAMediaTimingFunctionDefault] = [[CAMediaTimingFunction alloc] initWithControlPoints:0.25:0.1:0.25:1];
  });
  CAMediaTimingFunction *f = name ? named[name] : nil;
  if (!f) {
    [NSException raise:NSInvalidArgumentException format:@"CAMediaTimingFunction: unknown function name %@", name];
  }
  return f;
}
+ (instancetype)functionWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y {
  return [[self alloc] initWithControlPoints:c1x:c1y:c2x:c2y];
}
- (instancetype)initWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y {
  if ((self = [super init])) {
    _c[0] = c1x;
    _c[1] = c1y;
    _c[2] = c2x;
    _c[3] = c2y;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithControlPoints:[coder decodeFloatForKey:@"c1x"]:[coder decodeFloatForKey:@"c1y"
                                    ]:[coder decodeFloatForKey:@"c2x"]:[coder decodeFloatForKey:@"c2y"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeFloat:_c[0] forKey:@"c1x"];
  [coder encodeFloat:_c[1] forKey:@"c1y"];
  [coder encodeFloat:_c[2] forKey:@"c2x"];
  [coder encodeFloat:_c[3] forKey:@"c2y"];
}
- (void)getControlPointAtIndex:(size_t)idx values:(float[2])ptr {
  ptr[0] = idx == 0 ? 0 : idx >= 3 ? 1 : _c[(idx - 1) * 2];
  ptr[1] = idx == 0 ? 0 : idx >= 3 ? 1 : _c[(idx - 1) * 2 + 1];
}
static double bezier(double a, double b, double t) {
  double u = 1 - t;
  return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t;
}
- (double)_apxSolve:(double)x {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  if (_c[0] == _c[1] && _c[2] == _c[3]) return x;
  double lo = 0, hi = 1, t = x;
  for (int i = 0; i < 40 && hi - lo > 1e-7; i++) {
    if (bezier(_c[0], _c[2], t) < x) lo = t;
    else hi = t;
    t = (lo + hi) / 2;
  }
  return bezier(_c[1], _c[3], t);
}
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[CAMediaTimingFunction class]]) return NO;
  CAMediaTimingFunction *f = o;
  return _c[0] == f->_c[0] && _c[1] == f->_c[1] && _c[2] == f->_c[2] && _c[3] == f->_c[3];
}
- (NSUInteger)hash {
  return (NSUInteger)((_c[0] + _c[1] * 3 + _c[2] * 7 + _c[3] * 13) * 4096);
}
- (NSString *)description {
  for (NSString *n in @[ kCAMediaTimingFunctionLinear, kCAMediaTimingFunctionEaseIn, kCAMediaTimingFunctionEaseOut,
                         kCAMediaTimingFunctionEaseInEaseOut, kCAMediaTimingFunctionDefault ]) {
    if ([self isEqual:[CAMediaTimingFunction functionWithName:n]]) return n;
  }
  return [NSString stringWithFormat:@"(%g, %g, %g, %g)", _c[0], _c[1], _c[2], _c[3]];
}
@end
