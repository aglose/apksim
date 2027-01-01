#import "MapKit_Private.h"

@implementation MKShape
- (CLLocationCoordinate2D)coordinate { return kCLLocationCoordinate2DInvalid; }
@end
@implementation MKPointAnnotation
@synthesize coordinate = _coordinate;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c {
  return [self initWithCoordinate:c title:nil subtitle:nil];
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c title:(NSString *)title subtitle:(NSString *)subtitle {
  if ((self = [super init])) {
    _coordinate = c;
    self.title = title;
    self.subtitle = subtitle;
  }
  return self;
}
@end
@interface MKMultiPoint (ApxParts)
- (double)_apxLengthTo:(NSUInteger)last;
@end
@implementation MKMultiPoint {
  NSMutableData *_points;
}
+ (instancetype)apxPoints:(const MKMapPoint *)points count:(NSUInteger)count {
  MKMultiPoint *m = [self new];
  m->_points = [NSMutableData dataWithBytes:points length:count * sizeof *points];
  return m;
}
+ (instancetype)apxCoordinates:(const CLLocationCoordinate2D *)coordinates count:(NSUInteger)count {
  MKMultiPoint *m = [self new];
  m->_points = [NSMutableData dataWithLength:count * sizeof(MKMapPoint)];
  MKMapPoint *p = m->_points.mutableBytes;
  for (NSUInteger i = 0; i < count; i++) p[i] = MKMapPointForCoordinate(coordinates[i]);
  return m;
}
- (MKMapPoint *)points { return _points.mutableBytes; }
- (NSUInteger)pointCount { return _points.length / sizeof(MKMapPoint); }
- (void)getCoordinates:(CLLocationCoordinate2D *)coordinates range:(NSRange)range {
  if (NSMaxRange(range) > self.pointCount)
    [NSException raise:NSRangeException format:@"range %@ is out of bounds", NSStringFromRange(range)];
  const MKMapPoint *p = _points.bytes;
  for (NSUInteger i = 0; i < range.length; i++) coordinates[i] = MKCoordinateForMapPoint(p[range.location + i]);
}
- (CGFloat)locationAtPointIndex:(NSUInteger)index {
  double all = [self _apxLengthTo:NSUIntegerMax];
  return all > 0 ? [self _apxLengthTo:index] / all : 0;
}
- (NSArray<NSNumber *> *)locationsAtPointIndexes:(NSIndexSet *)indexes {
  NSMutableArray *each = [NSMutableArray array];
  const MKMapPoint *p = _points.bytes;
  double all = [self _apxLengthTo:NSUIntegerMax], sum = 0;
  for (NSUInteger i = 0, n = self.pointCount; i < n; i++) {
    if (i) sum += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y);
    if ([indexes containsIndex:i]) [each addObject:@(all > 0 ? sum / all : 0)];
  }
  return each;
}
- (MKMapRect)boundingMapRect {
  const MKMapPoint *p = _points.bytes;
  MKMapRect r = MKMapRectNull;
  for (NSUInteger i = 0, n = self.pointCount; i < n; i++) r = MKMapRectUnion(r, (MKMapRect){p[i], {0, 0}});
  return r;
}
- (CLLocationCoordinate2D)coordinate {
  return self.pointCount ? MKCoordinateForMapPoint(apx_middle([self boundingMapRect])) : kCLLocationCoordinate2DInvalid;
}
@end
@implementation MKMultiPoint (ApxParts)
// The length of a line up to each of its points, of all: on the map, not on the ground. UNDOCUMENTED: which of the two.
- (double)_apxLengthTo:(NSUInteger)last {
  const MKMapPoint *p = self.points;
  double sum = 0;
  for (NSUInteger i = 1, n = self.pointCount; i < n && i <= last; i++) sum += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y);
  return sum;
}
@end
@implementation MKPolyline
@dynamic coordinate, boundingMapRect;
+ (instancetype)polylineWithPoints:(const MKMapPoint *)points count:(NSUInteger)count {
  return [self apxPoints:points count:count];
}
+ (instancetype)polylineWithCoordinates:(const CLLocationCoordinate2D *)c count:(NSUInteger)count {
  return [self apxCoordinates:c count:count];
}
- (MKMapPoint)_apxPointAt:(double)part {
  const MKMapPoint *p = self.points;
  NSUInteger n = self.pointCount;
  double left = MIN(1, MAX(0, part)) * [self _apxLengthTo:NSUIntegerMax];
  for (NSUInteger i = 1; i < n; i++) {
    double l = hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y);
    if (left <= l && l > 0) return (MKMapPoint){p[i - 1].x + (p[i].x - p[i - 1].x) * left / l, p[i - 1].y + (p[i].y - p[i - 1].y) * left / l};
    left -= l;
  }
  return n ? p[n - 1] : (MKMapPoint){0, 0};
}
@end
// The shortest ways between the points, with more points on them: one for each degree of the way (UNDOCUMENTED). Across 180 degrees the line goes
// on beyond the world's edge, as map rectangles do.
@implementation MKGeodesicPolyline
+ (instancetype)polylineWithPoints:(const MKMapPoint *)points count:(NSUInteger)count {
  NSMutableData *d = [NSMutableData dataWithLength:MAX(1, count) * sizeof(CLLocationCoordinate2D)];
  CLLocationCoordinate2D *c = d.mutableBytes;
  for (NSUInteger i = 0; i < count; i++) c[i] = MKCoordinateForMapPoint(points[i]);
  return [self polylineWithCoordinates:c count:count];
}
+ (instancetype)polylineWithCoordinates:(const CLLocationCoordinate2D *)c count:(NSUInteger)count {
  NSMutableData *way = [NSMutableData data];
  double before = 0;
  for (NSUInteger i = 0; i < count; i++) {
    CLLocationCoordinate2D a = c[i ? i - 1 : 0], b = c[i];
    double f = a.latitude * M_PI / 180, l = a.longitude * M_PI / 180, g = b.latitude * M_PI / 180, m = b.longitude * M_PI / 180;
    double x = cos(f) * cos(l), y = cos(f) * sin(l), z = sin(f), u = cos(g) * cos(m), v = cos(g) * sin(m), w = sin(g);
    double angle = acos(MIN(1, MAX(-1, x * u + y * v + z * w)));
    // Opposite points have no shortest way: a straight line will do.
    NSUInteger steps = i && isfinite(angle) && angle > 1e-6 && angle < M_PI - 1e-6 ? (NSUInteger)ceil(angle * 180 / M_PI) : 1;
    for (NSUInteger k = i ? 1 : steps; k <= steps; k++) {
      CLLocationCoordinate2D at = b;
      if (k < steps) {
        double p = sin(angle * (steps - k) / steps) / sin(angle), q = sin(angle * k / steps) / sin(angle);
        double X = p * x + q * u, Y = p * y + q * v, Z = p * z + q * w;
        at = CLLocationCoordinate2DMake(atan2(Z, hypot(X, Y)) * 180 / M_PI, atan2(Y, X) * 180 / M_PI);
      }
      MKMapPoint point = MKMapPointForCoordinate(at);
      if (way.length) point.x += MKMapSizeWorld.width * round((before - point.x) / MKMapSizeWorld.width);
      before = point.x;
      [way appendBytes:&point length:sizeof point];
    }
  }
  return [self apxPoints:way.bytes count:way.length / sizeof(MKMapPoint)];
}
@end
@implementation MKPolygon
@dynamic coordinate, boundingMapRect;
+ (instancetype)polygonWithPoints:(const MKMapPoint *)points count:(NSUInteger)count interiorPolygons:(NSArray<MKPolygon *> *)inside {
  MKPolygon *p = [self polygonWithPoints:points count:count];
  p->_interiorPolygons = [inside copy];
  return p;
}
+ (instancetype)polygonWithCoordinates:(const CLLocationCoordinate2D *)c count:(NSUInteger)count interiorPolygons:(NSArray<MKPolygon *> *)inside {
  MKPolygon *p = [self polygonWithCoordinates:c count:count];
  p->_interiorPolygons = [inside copy];
  return p;
}
+ (instancetype)polygonWithPoints:(const MKMapPoint *)points count:(NSUInteger)count {
  return [self apxPoints:points count:count];
}
+ (instancetype)polygonWithCoordinates:(const CLLocationCoordinate2D *)c count:(NSUInteger)count {
  return [self apxCoordinates:c count:count];
}
@end
@implementation MKCircle
@synthesize coordinate = _coordinate;
+ (instancetype)circleWithCenterCoordinate:(CLLocationCoordinate2D)c radius:(CLLocationDistance)radius {
  MKCircle *circle = [self new];
  circle->_coordinate = c;
  circle->_radius = radius;
  return circle;
}
+ (instancetype)circleWithMapRect:(MKMapRect)r {
  CLLocationCoordinate2D c = MKCoordinateForMapPoint(apx_middle(r));
  return [self circleWithCenterCoordinate:c radius:MAX(r.size.width, r.size.height) / 2 * MKMetersPerMapPointAtLatitude(c.latitude)];
}
- (MKMapRect)boundingMapRect {
  double r = _radius * MKMapPointsPerMeterAtLatitude(_coordinate.latitude);
  MKMapPoint p = MKMapPointForCoordinate(_coordinate);
  return (MKMapRect){{p.x - r, p.y - r}, {2 * r, 2 * r}};
}
@end
#define SEVERAL(Class, Part, name)                                                                                     \
  @implementation Class                                                                                                \
  -(instancetype)initWith##Part : (NSArray *)all {                                                                     \
    if ((self = [super init])) _##name = [all copy];                                                                   \
    return self;                                                                                                       \
  }                                                                                                                    \
  -(MKMapRect)boundingMapRect {                                                                                        \
    MKMapRect r = MKMapRectNull;                                                                                       \
    for (id<MKOverlay> one in _##name) r = MKMapRectUnion(r, one.boundingMapRect);                                     \
    return r;                                                                                                          \
  }                                                                                                                    \
  -(CLLocationCoordinate2D)coordinate {                                                                                \
    MKMapRect r = self.boundingMapRect;                                                                                \
    return MKMapRectIsNull(r) ? kCLLocationCoordinate2DInvalid : MKCoordinateForMapPoint(apx_middle(r));               \
  }                                                                                                                    \
  @end
SEVERAL(MKMultiPolyline, Polylines, polylines)
SEVERAL(MKMultiPolygon, Polygons, polygons)
@implementation MKUserLocation
- (CLLocationCoordinate2D)coordinate { return _location ? _location.coordinate : kCLLocationCoordinate2DInvalid; }
- (NSString *)title { return _title ?: @"My Location"; }
@end

\n