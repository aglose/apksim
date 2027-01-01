// Points, paths, inks and strokes. Between control points a cubic uniform B-spline, as Apple's documentation has it.
#import "PencilKit_Private.h"

PKInkType const PKInkTypePen = @"com.apple.ink.pen";  // UNDOCUMENTED, all of these: only their names are
PKInkType const PKInkTypePencil = @"com.apple.ink.pencil";
PKInkType const PKInkTypeMarker = @"com.apple.ink.marker";
PKInkType const PKInkTypeMonoline = @"com.apple.ink.monoline";
PKInkType const PKInkTypeFountainPen = @"com.apple.ink.fountainpen";
PKInkType const PKInkTypeWatercolor = @"com.apple.ink.watercolor";
PKInkType const PKInkTypeCrayon = @"com.apple.ink.crayon";
PKInkType const PKInkTypeReed = @"com.apple.ink.reed";

@implementation PKFloatRange
- (instancetype)initWithLowerBound:(CGFloat)low upperBound:(CGFloat)high {
  if ((self = [super init])) _lowerBound = low, _upperBound = high;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(PKFloatRange *)o { return [o isKindOfClass:PKFloatRange.class] && o.lowerBound == _lowerBound && o.upperBound == _upperBound; }
- (NSUInteger)hash { return @(_lowerBound).hash ^ @(_upperBound).hash * 31; }
- (NSString *)description { return [NSString stringWithFormat:@"%g...%g", _lowerBound, _upperBound]; }
@end

@implementation PKInk
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color {
  if ((self = [super init])) _inkType = [type copy], _color = color;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(PKInk *)o { return [o isKindOfClass:PKInk.class] && [o.inkType isEqual:_inkType] && [o.color isEqual:_color]; }
- (NSUInteger)hash { return _inkType.hash; }
- (PKContentVersion)requiredContentVersion {
  if ([@[ PKInkTypePen, PKInkTypePencil, PKInkTypeMarker ] containsObject:_inkType]) return PKContentVersion1;
  return [_inkType isEqual:PKInkTypeReed] ? PKContentVersion4 : PKContentVersion2;
}
- (NSString *)description { return [NSString stringWithFormat:@"<PKInk: %p %@ %@>", self, _inkType, _color]; }
@end

@implementation PKStrokePoint { ApxPoint _p; }
- (instancetype)_initApx:(ApxPoint)p {
  if ((self = [super init])) _p = p;
  return self;
}
- (instancetype)initWithLocation:(CGPoint)at timeOffset:(NSTimeInterval)time size:(CGSize)size opacity:(CGFloat)opacity force:(CGFloat)force
    azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude secondaryScale:(CGFloat)second threshold:(CGFloat)threshold {
  return [self _initApx:(ApxPoint){at.x, at.y, time, size.width, size.height, opacity, force, azimuth, altitude, second, threshold}];
}
- (instancetype)initWithLocation:(CGPoint)at timeOffset:(NSTimeInterval)time size:(CGSize)size opacity:(CGFloat)opacity force:(CGFloat)force
    azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude secondaryScale:(CGFloat)second {
  return [self initWithLocation:at timeOffset:time size:size opacity:opacity force:force azimuth:azimuth altitude:altitude secondaryScale:second threshold:0];
}
- (instancetype)initWithLocation:(CGPoint)at timeOffset:(NSTimeInterval)time size:(CGSize)size opacity:(CGFloat)opacity force:(CGFloat)force
    azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude {
  return [self initWithLocation:at timeOffset:time size:size opacity:opacity force:force azimuth:azimuth altitude:altitude secondaryScale:1 threshold:0];
}
- (ApxPoint)_apxPoint { return _p; }
- (CGPoint)location { return CGPointMake(_p.x, _p.y); }
- (NSTimeInterval)timeOffset { return _p.time; }
- (CGSize)size { return CGSizeMake(_p.w, _p.h); }
- (CGFloat)opacity { return _p.opacity; }
- (CGFloat)force { return _p.force; }
- (CGFloat)azimuth { return _p.azimuth; }
- (CGFloat)altitude { return _p.altitude; }
- (CGFloat)secondaryScale { return _p.second; }
- (CGFloat)threshold { return _p.threshold; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(PKStrokePoint *)o { return [o isKindOfClass:PKStrokePoint.class] && !memcmp(&o->_p, &_p, sizeof _p); }
- (NSUInteger)hash { return @(_p.x).hash ^ @(_p.y).hash * 31; }
- (NSString *)description { return [NSString stringWithFormat:@"<PKStrokePoint: %p (%g, %g) at %g s, %g x %g>", self, _p.x, _p.y, _p.time, _p.w, _p.h]; }
@end

// The curve begins at the first control point and ends at the last (UNDOCUMENTED), as if there were one more on either side.
ApxPoint apx_point_at(const ApxPoint *p, NSUInteger n, double u) {
  if (!n) return (ApxPoint){0};
  if (n == 1 || !(u > 0)) return p[0];
  if (u >= n - 1) return p[n - 1];
  NSUInteger i = (NSUInteger)u;
  double t = u - i, s = 1 - t;
  double b[4] = {s * s * s / 6, (3 * t * t * t - 6 * t * t + 4) / 6, (-3 * t * t * t + 3 * t * t + 3 * t + 1) / 6, t * t * t / 6};
  ApxPoint out;
  const double *p0 = (const double *)&p[i], *p1 = (const double *)&p[i + 1];
  const double *before = i ? (const double *)&p[i - 1] : NULL, *after = i + 2 < n ? (const double *)&p[i + 2] : NULL;
  for (size_t k = 0; k < sizeof out / sizeof(double); k++) {
    double low = before ? before[k] : 2 * p0[k] - p1[k], high = after ? after[k] : 2 * p1[k] - p0[k];
    ((double *)&out)[k] = b[0] * low + b[1] * p0[k] + b[2] * p1[k] + b[3] * high;
  }
  out.w = fmax(out.w, 0);
  out.h = fmax(out.h, 0);
  out.opacity = fmin(1, fmax(0, out.opacity));
  return out;
}

@implementation PKStrokePath { NSData *_points; }
- (instancetype)init { return [self initWithControlPoints:@[] creationDate:[NSDate date]]; }
- (instancetype)initWithControlPoints:(NSArray<PKStrokePoint *> *)points creationDate:(NSDate *)date {
  NSMutableData *all = [NSMutableData dataWithLength:points.count * sizeof(ApxPoint)];
  ApxPoint *to = all.mutableBytes;
  for (PKStrokePoint *p in points) *to++ = p._apxPoint;
  if ((self = [super init])) _points = all, _creationDate = [date copy];
  return self;
}
- (instancetype)_initApx:(NSData *)points date:(NSDate *)date {
  if ((self = [self initWithControlPoints:@[] creationDate:date])) _points = [points copy];
  return self;
}
- (const ApxPoint *)_apxPoints { return _points.bytes; }
- (NSUInteger)count { return _points.length / sizeof(ApxPoint); }
- (PKStrokePoint *)pointAtIndex:(NSUInteger)i {
  if (i >= self.count) [NSException raise:NSRangeException format:@"*** -[PKStrokePath pointAtIndex:]: index %lu beyond bounds", (unsigned long)i];
  return [[PKStrokePoint alloc] _initApx:self._apxPoints[i]];
}
- (PKStrokePoint *)objectAtIndexedSubscript:(NSUInteger)i { return [self pointAtIndex:i]; }
- (CGPoint)interpolatedLocationAt:(CGFloat)u {
  ApxPoint p = apx_point_at(self._apxPoints, self.count, u);
  return CGPointMake(p.x, p.y);
}
- (PKStrokePoint *)interpolatedPointAt:(CGFloat)u { return [[PKStrokePoint alloc] _initApx:apx_point_at(self._apxPoints, self.count, u)]; }

// Along the curve in small steps, until as much has gone by.
- (CGFloat)_apxFrom:(double)u by:(double)step of:(double (^)(ApxPoint a, ApxPoint b))measure {
  const ApxPoint *p = self._apxPoints;
  NSUInteger n = self.count;
  double last = n ? n - 1 : 0, way = step < 0 ? -1 : 1, left = fabs(step), d = 1.0 / 32;
  u = fmin(last, fmax(0, u));
  ApxPoint at = apx_point_at(p, n, u);
  while (left > 0) {
    double next = fmin(last, fmax(0, u + way * d));
    if (next == u) break;
    ApxPoint to = apx_point_at(p, n, next);
    double l = fabs(measure(at, to));
    if (l >= left) return u + (next - u) * left / l;
    left -= l;
    u = next;
    at = to;
  }
  return u;
}
- (CGFloat)parametricValue:(CGFloat)u offsetByDistance:(CGFloat)step {
  return [self _apxFrom:u by:step of:^(ApxPoint a, ApxPoint b) { return hypot(b.x - a.x, b.y - a.y); }];
}
- (CGFloat)parametricValue:(CGFloat)u offsetByTime:(NSTimeInterval)step {
  return [self _apxFrom:u by:step of:^(ApxPoint a, ApxPoint b) { return b.time - a.time; }];
}
- (void)_apxIn:(PKFloatRange *)range next:(CGFloat (^)(CGFloat))next block:(void (NS_NOESCAPE ^)(PKStrokePoint *, BOOL *))block {
  if (!self.count) return;
  double end = fmin(range.upperBound, self.count - 1), u = fmax(0, range.lowerBound);
  BOOL stop = NO;
  while (u <= end && !stop) {
    block([self interpolatedPointAt:u], &stop);
    double to = next(u);
    if (!(to > u)) break;
    u = to;
  }
}
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByDistance:(CGFloat)step usingBlock:(void (NS_NOESCAPE ^)(PKStrokePoint *, BOOL *))block {
  [self _apxIn:range next:^(CGFloat u) { return [self parametricValue:u offsetByDistance:step]; } block:block];
}
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByTime:(NSTimeInterval)step usingBlock:(void (NS_NOESCAPE ^)(PKStrokePoint *, BOOL *))block {
  [self _apxIn:range next:^(CGFloat u) { return [self parametricValue:u offsetByTime:step]; } block:block];
}
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByParametricStep:(CGFloat)step
    usingBlock:(void (NS_NOESCAPE ^)(PKStrokePoint *, BOOL *))block {
  [self _apxIn:range next:^(CGFloat u) { return u + step; } block:block];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(PKStrokePath *)o { return [o isKindOfClass:PKStrokePath.class] && [o->_points isEqual:_points] && [o.creationDate isEqual:_creationDate]; }
- (NSUInteger)hash { return _points.hash; }
@end

@implementation PKStroke { CGRect _bounds; BOOL _measured; }
- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)path transform:(CGAffineTransform)transform mask:(UIBezierPath *)mask {
  return [self initWithInk:ink strokePath:path transform:transform mask:mask randomSeed:arc4random()];
}
- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)path transform:(CGAffineTransform)transform mask:(UIBezierPath *)mask
    randomSeed:(uint32_t)seed {
  if ((self = [super init])) _ink = ink, _path = path, _transform = transform, _mask = [mask copy], _randomSeed = seed;
  return self;
}
- (PKStroke *)_apxMasked:(UIBezierPath *)mask {
  return [[PKStroke alloc] initWithInk:_ink strokePath:_path transform:_transform mask:mask randomSeed:_randomSeed];
}
- (PKContentVersion)requiredContentVersion { return _ink.requiredContentVersion; }
- (CGRect)renderBounds {
  if (!_measured) {
    const ApxPoint *p = _path._apxPoints;
    CGRect all = CGRectNull;
    for (NSUInteger i = 0; i < _path.count; i++) {  // the curve stays within its control points
      double r = fmax(fmax(p[i].w, p[i].h) / 2, 0.5);
      all = CGRectUnion(all, CGRectMake(p[i].x - r, p[i].y - r, 2 * r, 2 * r));
    }
    if (_mask && !CGRectIsNull(all)) all = CGRectIntersection(all, _mask.bounds);
    _bounds = CGRectIsNull(all) ? all : CGRectApplyAffineTransform(all, _transform);
    _measured = YES;
  }
  return _bounds;
}
- (NSArray<PKFloatRange *> *)maskedPathRanges {
  NSUInteger n = _path.count;
  if (!n) return @[];
  double last = n - 1;
  if (!_mask) return @[ [[PKFloatRange alloc] initWithLowerBound:0 upperBound:last] ];
  NSMutableArray *all = [NSMutableArray array];
  double from = -1, before = 0;
  for (double u = 0;; u = fmin(last, u + 1.0 / 16)) {
    BOOL in = [_mask containsPoint:[_path interpolatedLocationAt:u]];
    if (in && from < 0) from = u;
    if (!in && from >= 0) [all addObject:[[PKFloatRange alloc] initWithLowerBound:from upperBound:before]], from = -1;
    before = u;
    if (u >= last) break;
  }
  if (from >= 0) [all addObject:[[PKFloatRange alloc] initWithLowerBound:from upperBound:last]];
  return all;
}
static double away(CGPoint p, CGPoint a, CGPoint b) {
  double dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy, t = l > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / l : 0;
  t = fmin(1, fmax(0, t));
  return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy);
}
static CGRect around(const CGPoint *p, NSUInteger n) {
  double x0 = INFINITY, y0 = INFINITY, x1 = -INFINITY, y1 = -INFINITY;
  for (NSUInteger i = 0; i < n; i++) x0 = fmin(x0, p[i].x), y0 = fmin(y0, p[i].y), x1 = fmax(x1, p[i].x), y1 = fmax(y1, p[i].y);
  return CGRectMake(x0, y0, fmax(x1 - x0, 0.01), fmax(y1 - y0, 0.01));
}
static double side(CGPoint a, CGPoint b, CGPoint p) { return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x); }
// Whether there is ink that the mask leaves, within `r` of the line; anywhere without one. The places that are looked at are at most a point
// apart, or a sixteenth of the ink's width, along it as across: what is left may be a narrow band at its edge.
- (BOOL)_apxInkNear:(const CGPoint *)line count:(NSUInteger)count radius:(double)r {
  const ApxPoint *points = _path._apxPoints;
  NSUInteger n = _path.count;
  CGRect mask = _mask.bounds;
  double scale = sqrt(fabs(_transform.a * _transform.d - _transform.b * _transform.c));
  for (double u = 0; n;) {
    ApxPoint p = apx_point_at(points, n, u);
    double size = fmax(fmax(p.w, p.h), 1), step = fmax(1, size / 16), c = cos(p.azimuth), s = sin(p.azimuth);
    CGPoint middle = CGPointApplyAffineTransform(CGPointMake(p.x, p.y), _transform);
    NSUInteger first = count, last = 0;  // the parts of the line that may be near enough
    for (NSUInteger i = 0; i < count; i++)
      if (away(middle, line[i ? i - 1 : 0], line[i]) <= r + scale * size) first = MIN(first, i), last = i;
    if ((!line || first < count) && CGRectIntersectsRect(mask, CGRectMake(p.x - size / 2, p.y - size / 2, size, size))) {
      int across = (int)ceil(p.w / 2 / step), down = (int)ceil(p.h / 2 / step);
      for (int i = -across; i <= across; i++)
        for (int j = -down; j <= down; j++) {
          double x = across ? 0.98 * i / across : 0, y = down ? 0.98 * j / down : 0;
          if (x * x + y * y > 1) continue;
          x *= p.w / 2, y *= p.h / 2;
          CGPoint q = CGPointMake(p.x + x * c - y * s, p.y + x * s + y * c), at = CGPointApplyAffineTransform(q, _transform);
          BOOL near = !line;
          for (NSUInteger k = first; k <= last && k < count && !near; k++) near = away(at, line[k ? k - 1 : 0], line[k]) <= r;
          if (near && [_mask containsPoint:q]) return YES;
        }
    }
    if (u >= n - 1) break;
    NSUInteger k = MIN((NSUInteger)u, n - 2);
    double far = hypot(points[k + 1].x - points[k].x, points[k + 1].y - points[k].y);
    u = fmin(n - 1, u + fmin(0.25, fmax(1.0 / 4096, step / fmax(far, 0.01))));
  }
  return NO;
}
- (BOOL)_apxShows { return _mask ? [self _apxInkNear:NULL count:0 radius:0] : _path.count > 0; }
- (BOOL)_apxTouches:(const CGPoint *)line count:(NSUInteger)n radius:(double)r {
  NSUInteger count = _path.count;
  double scale = sqrt(fabs(_transform.a * _transform.d - _transform.b * _transform.c));
  if (_mask) return CGRectIntersectsRect(CGRectInset(self.renderBounds, -r, -r), around(line, n)) && [self _apxInkNear:line count:n radius:r];
  CGPoint before = CGPointZero;
  for (double u = 0; count; u = fmin(count - 1, u + 0.25)) {
    ApxPoint p = apx_point_at(_path._apxPoints, count, u);
    CGPoint at = CGPointApplyAffineTransform(CGPointMake(p.x, p.y), _transform);
    if (!u) before = at;
    double reach = r + scale * fmax(p.w, p.h) / 2;
    for (NSUInteger i = 0; i < n; i++) {
      CGPoint a = line[i ? i - 1 : 0], b = line[i];
      BOOL near = away(at, a, b) <= reach || away(b, before, at) <= reach ||
                  (side(a, b, before) * side(a, b, at) < 0 && side(before, at, a) * side(before, at, b) < 0);
      if (near) return YES;
    }
    before = at;
    if (u >= count - 1) break;
  }
  return NO;
}
- (BOOL)_apxWithin:(const CGPoint *)loop count:(NSUInteger)n {
  NSUInteger count = _path.count, all = 0, in = 0;
  if (n < 3 || !count || !CGRectIntersectsRect(self.renderBounds, around(loop, n))) return NO;
  for (double u = 0;; u = fmin(count - 1, u + 0.25)) {
    ApxPoint p = apx_point_at(_path._apxPoints, count, u);
    if (!_mask || [_mask containsPoint:CGPointMake(p.x, p.y)]) {
      CGPoint at = CGPointApplyAffineTransform(CGPointMake(p.x, p.y), _transform);
      int turns = 0;
      for (NSUInteger i = 0, j = n - 1; i < n; j = i++) {
        CGPoint a = loop[j], b = loop[i];
        if (a.y <= at.y && b.y > at.y && side(a, b, at) > 0) turns++;
        if (a.y > at.y && b.y <= at.y && side(a, b, at) < 0) turns--;
      }
      all++, in += turns != 0;
    }
    if (u >= count - 1) break;
  }
  return all && in * 2 >= all;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(PKStroke *)o {
  return self == o || ([o isKindOfClass:PKStroke.class] && [o.ink isEqual:_ink] && [o.path isEqual:_path] && CGAffineTransformEqualToTransform(o.transform, _transform) &&
      (o.mask == _mask || CGPathEqualToPath(o.mask.CGPath, _mask.CGPath)) && o.randomSeed == _randomSeed);
}
- (NSUInteger)hash { return _path.hash; }
@end
