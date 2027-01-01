// Points, vectors and circles, and the way between coordinates from 0 to 1 and pixels.
#import "Vision_Private.h"

bool VNNormalizedRectIsIdentityRect(CGRect r) { return CGRectEqualToRect(r, VNNormalizedIdentityRect); }
CGPoint VNImagePointForNormalizedPoint(CGPoint p, size_t w, size_t h) { return CGPointMake(p.x * w, p.y * h); }
CGPoint VNNormalizedPointForImagePoint(CGPoint p, size_t w, size_t h) { return CGPointMake(p.x / w, p.y / h); }
CGRect VNImageRectForNormalizedRect(CGRect r, size_t w, size_t h) { return CGRectMake(r.origin.x * w, r.origin.y * h, r.size.width * w, r.size.height * h); }
CGRect VNNormalizedRectForImageRect(CGRect r, size_t w, size_t h) { return CGRectMake(r.origin.x / w, r.origin.y / h, r.size.width / w, r.size.height / h); }
CGPoint VNImagePointForNormalizedPointUsingRegionOfInterest(CGPoint p, size_t w, size_t h, CGRect roi) {
  return CGPointMake((roi.origin.x + p.x * roi.size.width) * w, (roi.origin.y + p.y * roi.size.height) * h);
}
CGPoint VNNormalizedPointForImagePointUsingRegionOfInterest(CGPoint p, size_t w, size_t h, CGRect roi) {
  return CGPointMake((p.x / w - roi.origin.x) / roi.size.width, (p.y / h - roi.origin.y) / roi.size.height);
}
CGRect VNImageRectForNormalizedRectUsingRegionOfInterest(CGRect r, size_t w, size_t h, CGRect roi) {
  CGPoint p = VNImagePointForNormalizedPointUsingRegionOfInterest(r.origin, w, h, roi);
  return CGRectMake(p.x, p.y, r.size.width * roi.size.width * w, r.size.height * roi.size.height * h);
}
CGRect VNNormalizedRectForImageRectUsingRegionOfInterest(CGRect r, size_t w, size_t h, CGRect roi) {
  CGPoint p = VNNormalizedPointForImagePointUsingRegionOfInterest(r.origin, w, h, roi);
  return CGRectMake(p.x, p.y, r.size.width / w / roi.size.width, r.size.height / h / roi.size.height);
}
NSUInteger VNElementTypeSize(VNElementType t) { return t == VNElementTypeFloat ? 4 : t == VNElementTypeDouble ? 8 : 0; }

#define VALUE \
  +(BOOL)supportsSecureCoding { return YES; } \
  -(id)copyWithZone : (NSZone *)zone { return self; }
@implementation VNPoint
VALUE
+ (VNPoint *)zeroPoint { return [[self alloc] initWithX:0 y:0]; }
- (instancetype)init { return [self initWithX:0 y:0]; }
- (instancetype)initWithX:(double)x y:(double)y {
  self = [super init];
  _x = x, _y = y;
  return self;
}
- (instancetype)initWithLocation:(CGPoint)p { return [self initWithX:p.x y:p.y]; }
- (instancetype)initWithCoder:(NSCoder *)d { return [self initWithX:[d decodeDoubleForKey:@"x"] y:[d decodeDoubleForKey:@"y"]]; }
- (void)encodeWithCoder:(NSCoder *)e { [e encodeDouble:_x forKey:@"x"], [e encodeDouble:_y forKey:@"y"]; }
- (CGPoint)location { return CGPointMake(_x, _y); }
+ (VNPoint *)pointByApplyingVector:(VNVector *)v toPoint:(VNPoint *)p { return [[self alloc] initWithX:p.x + v.x y:p.y + v.y]; }
- (double)distanceToPoint:(VNPoint *)p { return hypot(p.x - _x, p.y - _y); }
+ (double)distanceBetweenPoint:(VNPoint *)a point:(VNPoint *)b { return [a distanceToPoint:b]; }
- (BOOL)isEqual:(VNPoint *)o { return [o isKindOfClass:[VNPoint class]] && o.x == _x && o.y == _y; }
- (NSUInteger)hash { return @(_x * 31 + _y).hash; }
- (NSString *)description { return [NSString stringWithFormat:@"[%f, %f]", _x, _y]; }
@end
@implementation VNDetectedPoint @end
@implementation VNRecognizedPoint @end
@implementation VNPoint3D
VALUE
- (instancetype)init { return [self initWithPosition:(simd_float4x4){{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}}}]; }
- (instancetype)initWithPosition:(simd_float4x4)position {
  if ((self = [super init])) _position = position;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)d {
  NSUInteger n = 0;
  const uint8_t *b = [d decodeBytesForKey:@"position" returnedLength:&n];
  simd_float4x4 m;
  if (!b || n != sizeof m) return nil;
  memcpy(&m, b, n);
  return [self initWithPosition:m];
}
- (void)encodeWithCoder:(NSCoder *)e { [e encodeBytes:(const uint8_t *)&_position length:sizeof _position forKey:@"position"]; }
- (BOOL)isEqual:(VNPoint3D *)o {
  simd_float4x4 other = [o isKindOfClass:[VNPoint3D class]] ? o.position : (simd_float4x4){0};
  return self == o || ([o isKindOfClass:[VNPoint3D class]] && !memcmp(&other, &_position, sizeof other));
}
- (NSUInteger)hash { return @(_position.columns[3].x + _position.columns[3].y * 31 + _position.columns[3].z * 961).hash; }
- (NSString *)description { return [NSString stringWithFormat:@"[%f, %f, %f]", _position.columns[3].x, _position.columns[3].y, _position.columns[3].z]; }
@end
@implementation VNRecognizedPoint3D @end
@implementation VNHumanBodyRecognizedPoint3D @end

@implementation VNVector
VALUE
+ (VNVector *)zeroVector { return [[self alloc] initWithXComponent:0 yComponent:0]; }
- (instancetype)init { return [self initWithXComponent:0 yComponent:0]; }
- (instancetype)initWithXComponent:(double)x yComponent:(double)y {
  self = [super init];
  _x = x, _y = y;
  return self;
}
- (instancetype)initWithR:(double)r theta:(double)theta { return [self initWithXComponent:r * cos(theta) yComponent:r * sin(theta)]; }
- (instancetype)initWithVectorHead:(VNPoint *)head tail:(VNPoint *)tail { return [self initWithXComponent:head.x - tail.x yComponent:head.y - tail.y]; }
- (instancetype)initWithCoder:(NSCoder *)d { return [self initWithXComponent:[d decodeDoubleForKey:@"x"] yComponent:[d decodeDoubleForKey:@"y"]]; }
- (void)encodeWithCoder:(NSCoder *)e { [e encodeDouble:_x forKey:@"x"], [e encodeDouble:_y forKey:@"y"]; }
- (double)length { return hypot(_x, _y); }
- (double)squaredLength { return _x * _x + _y * _y; }
- (double)r { return self.length; }
- (double)theta { return atan2(_y, _x); }
+ (VNVector *)unitVectorForVector:(VNVector *)v {
  double n = v.length;
  return n > 0 ? [self vectorByMultiplyingVector:v byScalar:1 / n] : [self zeroVector];
}
+ (VNVector *)vectorByMultiplyingVector:(VNVector *)v byScalar:(double)k { return [[self alloc] initWithXComponent:v.x * k yComponent:v.y * k]; }
+ (VNVector *)vectorByAddingVector:(VNVector *)a toVector:(VNVector *)b { return [[self alloc] initWithXComponent:a.x + b.x yComponent:a.y + b.y]; }
+ (VNVector *)vectorBySubtractingVector:(VNVector *)a fromVector:(VNVector *)b { return [[self alloc] initWithXComponent:b.x - a.x yComponent:b.y - a.y]; }
+ (double)dotProductOfVector:(VNVector *)a vector:(VNVector *)b { return a.x * b.x + a.y * b.y; }
- (BOOL)isEqual:(VNVector *)o { return [o isKindOfClass:[VNVector class]] && o.x == _x && o.y == _y; }
- (NSUInteger)hash { return @(_x * 31 + _y).hash; }
- (NSString *)description { return [NSString stringWithFormat:@"[%f, %f]", _x, _y]; }
@end

@implementation VNCircle
VALUE
+ (VNCircle *)zeroCircle { return [[self alloc] initWithCenter:VNPoint.zeroPoint radius:0]; }
- (instancetype)init { return [self initWithCenter:VNPoint.zeroPoint radius:0]; }
- (instancetype)initWithCenter:(VNPoint *)center radius:(double)radius {
  self = [super init];
  _center = center, _radius = radius;
  return self;
}
- (instancetype)initWithCenter:(VNPoint *)center diameter:(double)diameter { return [self initWithCenter:center radius:diameter / 2]; }
- (instancetype)initWithCoder:(NSCoder *)d {
  return [self initWithCenter:[d decodeObjectOfClass:[VNPoint class] forKey:@"center"] ?: VNPoint.zeroPoint radius:[d decodeDoubleForKey:@"radius"]];
}
- (void)encodeWithCoder:(NSCoder *)e { [e encodeObject:_center forKey:@"center"], [e encodeDouble:_radius forKey:@"radius"]; }
- (double)diameter { return _radius * 2; }
- (BOOL)containsPoint:(VNPoint *)p { return [_center distanceToPoint:p] <= _radius; }
- (BOOL)containsPoint:(VNPoint *)p inCircumferentialRingOfWidth:(double)width { return fabs([_center distanceToPoint:p] - _radius) <= width / 2; }
- (BOOL)isEqual:(VNCircle *)o { return [o isKindOfClass:[VNCircle class]] && [o.center isEqual:_center] && o.radius == _radius; }
- (NSUInteger)hash { return _center.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"%@, radius %f", _center, _radius]; }
@end

typedef struct { double x, y, r; } Round;
static BOOL holds(Round c, VNPoint *p) { return hypot(p.x - c.x, p.y - c.y) <= c.r * (1 + 1e-12) + 1e-12; }
static Round through(VNPoint *a, VNPoint *b, VNPoint *c) {
  double bx = b.x - a.x, by = b.y - a.y, cx = c.x - a.x, cy = c.y - a.y, d = 2 * (bx * cy - by * cx);
  if (fabs(d) < 1e-300) return (Round){0, 0, INFINITY};
  double x = (cy * (bx * bx + by * by) - by * (cx * cx + cy * cy)) / d, y = (bx * (cx * cx + cy * cy) - cx * (bx * bx + by * by)) / d;
  return (Round){a.x + x, a.y + y, hypot(x, y)};
}
static Round between(VNPoint *a, VNPoint *b) { return (Round){(a.x + b.x) / 2, (a.y + b.y) / 2, [a distanceToPoint:b] / 2}; }

@implementation VNGeometryUtils
+ (VNCircle *)boundingCircleForPoints:(NSArray<VNPoint *> *)p error:(NSError **)error {  // after Welzl: a point outside is on the edge of the next one
  if (!p.count) {
    if (error) *error = apx_vision_error(VNErrorInvalidArgument, @"There are no points");
    return nil;
  }
  Round c = {p[0].x, p[0].y, 0};
  for (NSUInteger i = 1; i < p.count; i++) {
    if (holds(c, p[i])) continue;
    c = (Round){p[i].x, p[i].y, 0};
    for (NSUInteger j = 0; j < i; j++) {
      if (holds(c, p[j])) continue;
      c = between(p[i], p[j]);
      for (NSUInteger k = 0; k < j; k++)
        if (!holds(c, p[k])) c = through(p[i], p[j], p[k]);
    }
  }
  return [[VNCircle alloc] initWithCenter:[[VNPoint alloc] initWithX:c.x y:c.y] radius:c.r];
}
static BOOL none(NSError **error) {
  NSError *e = apx_vision_missing(@"VNContour");
  if (error) *error = e;
  return NO;
}
+ (VNCircle *)boundingCircleForContour:(VNContour *)contour error:(NSError **)error { return none(error), nil; }
+ (BOOL)calculateArea:(double *)area forContour:(VNContour *)contour orientedArea:(BOOL)oriented error:(NSError **)error { return none(error); }
+ (BOOL)calculatePerimeter:(double *)perimeter forContour:(VNContour *)contour error:(NSError **)error { return none(error); }
@end
