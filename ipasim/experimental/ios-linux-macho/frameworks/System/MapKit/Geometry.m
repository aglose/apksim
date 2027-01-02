// Map points: a Mercator square of 2^28 points a side, x to the east from 180°W and y to the south.
#import "MapKit_Private.h"

#define WORLD 268435456.0
#define EARTH 6378137.0
const MKMapSize MKMapSizeWorld = {WORLD, WORLD};
const MKMapRect MKMapRectWorld = {{0, 0}, {WORLD, WORLD}}, MKMapRectNull = {{INFINITY, INFINITY}, {0, 0}};

MKMapPoint MKMapPointForCoordinate(CLLocationCoordinate2D c) {
  if (!CLLocationCoordinate2DIsValid(c)) return (MKMapPoint){-1, -1};
  double s = sin(c.latitude * M_PI / 180), y = 0.5 - log((1 + s) / (1 - s)) / (4 * M_PI);
  return (MKMapPoint){(c.longitude + 180) / 360 * WORLD, MIN(1, MAX(0, y)) * WORLD};
}
CLLocationCoordinate2D MKCoordinateForMapPoint(MKMapPoint p) {
  double y = (0.5 - p.y / WORLD) * 2 * M_PI, x = p.x / WORLD;
  if (x < 0 || x > 1) x -= floor(x);  // a rectangle may go on across 180°: once around is the same place
  return CLLocationCoordinate2DMake(90 - 360 * atan(exp(-y)) / M_PI, x * 360 - 180);
}
CLLocationDistance MKMetersPerMapPointAtLatitude(CLLocationDegrees latitude) {
  return 2 * M_PI * EARTH * cos(latitude * M_PI / 180) / WORLD;
}
double MKMapPointsPerMeterAtLatitude(CLLocationDegrees latitude) { return 1 / MKMetersPerMapPointAtLatitude(latitude); }
CLLocationDistance MKMetersBetweenMapPoints(MKMapPoint a, MKMapPoint b) {
  CLLocationCoordinate2D p = MKCoordinateForMapPoint(a), q = MKCoordinateForMapPoint(b);
  CLLocation *from = [[CLLocation alloc] initWithLatitude:p.latitude longitude:p.longitude];
  return [from distanceFromLocation:[[CLLocation alloc] initWithLatitude:q.latitude longitude:q.longitude]];
}
// The lengths of a degree on WGS 84.
MKCoordinateRegion MKCoordinateRegionMakeWithDistance(CLLocationCoordinate2D center, CLLocationDistance high,
                                                      CLLocationDistance wide) {
  double f = center.latitude * M_PI / 180;
  double north = 111132.954 - 559.822 * cos(2 * f) + 1.175 * cos(4 * f), east = 111412.84 * cos(f) - 93.5 * cos(3 * f);
  return MKCoordinateRegionMake(center, MKCoordinateSpanMake(high / north, east > 0 ? MIN(360, wide / east) : 360));
}
MKCoordinateRegion MKCoordinateRegionForMapRect(MKMapRect r) {
  CLLocationCoordinate2D a = MKCoordinateForMapPoint(r.origin);
  CLLocationCoordinate2D b =
      MKCoordinateForMapPoint((MKMapPoint){r.origin.x + r.size.width, r.origin.y + r.size.height});
  CLLocationCoordinate2D middle = MKCoordinateForMapPoint(apx_middle(r));
  return MKCoordinateRegionMake(middle, MKCoordinateSpanMake(a.latitude - b.latitude, r.size.width / WORLD * 360));
}
MKMapRect apx_rect_of_region(MKCoordinateRegion region) {
  double lat = region.center.latitude, up = region.span.latitudeDelta / 2, side = region.span.longitudeDelta / 2;
  MKMapPoint a = MKMapPointForCoordinate(CLLocationCoordinate2DMake(MIN(90, lat + up), region.center.longitude));
  MKMapPoint b = MKMapPointForCoordinate(CLLocationCoordinate2DMake(MAX(-90, lat - up), region.center.longitude));
  double half = side / 360 * WORLD;  // y ends near 85°, for a, b and what is beyond them alike
  return (MKMapRect){{a.x - half, a.y}, {2 * half, b.y - a.y}};
}
BOOL MKMapRectIsNull(MKMapRect r) { return isinf(r.origin.x) || isinf(r.origin.y); }
BOOL MKMapRectIsEmpty(MKMapRect r) { return MKMapRectIsNull(r) || r.size.width == 0 || r.size.height == 0; }
MKMapRect MKMapRectUnion(MKMapRect a, MKMapRect b) {
  if (MKMapRectIsNull(a)) return b;
  if (MKMapRectIsNull(b)) return a;
  double x = MIN(a.origin.x, b.origin.x), y = MIN(a.origin.y, b.origin.y);
  double right = MAX(a.origin.x + a.size.width, b.origin.x + b.size.width);
  return (MKMapRect){{x, y}, {right - x, MAX(a.origin.y + a.size.height, b.origin.y + b.size.height) - y}};
}
MKMapRect MKMapRectInset(MKMapRect r, double dx, double dy) {
  if (MKMapRectIsNull(r) || r.size.width < 2 * dx || r.size.height < 2 * dy) return MKMapRectNull;
  return (MKMapRect){{r.origin.x + dx, r.origin.y + dy}, {r.size.width - 2 * dx, r.size.height - 2 * dy}};
}
BOOL MKMapRectContainsPoint(MKMapRect r, MKMapPoint p) {
  return p.x >= r.origin.x && p.y >= r.origin.y && p.x < r.origin.x + r.size.width && p.y < r.origin.y + r.size.height;
}
BOOL MKMapRectIntersectsRect(MKMapRect a, MKMapRect b) {
  return !MKMapRectIsNull(a) && !MKMapRectIsNull(b) && a.origin.x < b.origin.x + b.size.width &&
         b.origin.x < a.origin.x + a.size.width && a.origin.y < b.origin.y + b.size.height &&
         b.origin.y < a.origin.y + a.size.height;
}
BOOL MKMapRectSpans180thMeridian(MKMapRect r) { return !MKMapRectIsNull(r) && (r.origin.x < 0 || r.origin.x + r.size.width > WORLD); }
BOOL MKMapRectContainsRect(MKMapRect a, MKMapRect b) {
  return !MKMapRectIsNull(a) && !MKMapRectIsNull(b) && b.origin.x >= a.origin.x && b.origin.y >= a.origin.y &&
         b.origin.x + b.size.width <= a.origin.x + a.size.width && b.origin.y + b.size.height <= a.origin.y + a.size.height;
}
MKMapRect MKMapRectIntersection(MKMapRect a, MKMapRect b) {
  if (MKMapRectIsNull(a) || MKMapRectIsNull(b)) return MKMapRectNull;
  double x = MAX(a.origin.x, b.origin.x), y = MAX(a.origin.y, b.origin.y);
  double w = MIN(a.origin.x + a.size.width, b.origin.x + b.size.width) - x, h = MIN(a.origin.y + a.size.height, b.origin.y + b.size.height) - y;
  return w < 0 || h < 0 ? MKMapRectNull : (MKMapRect){{x, y}, {w, h}};
}
MKMapRect MKMapRectOffset(MKMapRect r, double dx, double dy) {
  if (!MKMapRectIsNull(r)) r.origin.x += dx, r.origin.y += dy;
  return r;
}
// What lies beyond 180 degrees, where it is on the world's other side.
MKMapRect MKMapRectRemainder(MKMapRect r) {
  if (!MKMapRectSpans180thMeridian(r)) return MKMapRectNull;
  if (r.origin.x < 0) return (MKMapRect){{r.origin.x + WORLD, r.origin.y}, {MIN(-r.origin.x, r.size.width), r.size.height}};
  double over = MIN(r.origin.x + r.size.width - WORLD, r.size.width);
  return (MKMapRect){{MAX(0, r.origin.x - WORLD), r.origin.y}, {over, r.size.height}};
}
void MKMapRectDivide(MKMapRect r, MKMapRect *slice, MKMapRect *remainder, double amount, CGRectEdge edge) {
  MKMapRect a = r, b = r;
  if (!MKMapRectIsNull(r)) {
    BOOL wide = edge == CGRectMinXEdge || edge == CGRectMaxXEdge;
    double all = wide ? r.size.width : r.size.height, cut = MIN(all, MAX(0, amount));
    if (wide) a.size.width = cut, b.size.width = all - cut;
    else a.size.height = cut, b.size.height = all - cut;
    if (edge == CGRectMinXEdge) b.origin.x += cut;
    if (edge == CGRectMaxXEdge) a.origin.x += all - cut;
    if (edge == CGRectMinYEdge) b.origin.y += cut;
    if (edge == CGRectMaxYEdge) a.origin.y += all - cut;
  }
  if (slice) *slice = a;
  if (remainder) *remainder = b;
}
// UNDOCUMENTED: how wide. A road is three points wide from afar and twenty metres from near, whichever is more. In map points.
CGFloat MKRoadWidthAtZoomScale(CGFloat zoomScale) { return zoomScale > 0 ? MAX(3 / zoomScale, 20 * MKMapPointsPerMeterAtLatitude(0)) : 0; }
double apx_metres_between(CLLocationCoordinate2D a, CLLocationCoordinate2D b) {
  return [[[CLLocation alloc] initWithLatitude:a.latitude longitude:a.longitude] distanceFromLocation:[[CLLocation alloc] initWithLatitude:b.latitude longitude:b.longitude]];
}

// ---- A look at the map ----
CGPoint apx_sight_spin(ApxSight s, CGPoint v, BOOL back) {
  if (s.heading == 0) return v;
  double a = s.heading * M_PI / 180, c = cos(a), d = back ? -sin(a) : sin(a);
  return CGPointMake(v.x * c + v.y * d, v.y * c - v.x * d);
}
BOOL apx_sight_ok(ApxSight s) { return isfinite(s.middle.x) && isfinite(s.middle.y) && isfinite(s.heading) && isfinite(s.scale) && s.scale > 0; }
double apx_sight_turn(ApxSight s, double x) { return -WORLD * round((x - s.middle.x) / WORLD); }
CGPoint apx_sight_place(ApxSight s, MKMapPoint p) {
  CGPoint v = apx_sight_spin(s, CGPointMake((p.x + apx_sight_turn(s, p.x) - s.middle.x) / s.scale, (p.y - s.middle.y) / s.scale), NO);
  return CGPointMake(v.x + s.size.width / 2, v.y + s.size.height / 2);
}
MKMapPoint apx_sight_point(ApxSight s, CGPoint p) {
  CGPoint v = apx_sight_spin(s, CGPointMake(p.x - s.size.width / 2, p.y - s.size.height / 2), YES);
  return (MKMapPoint){s.middle.x + v.x * s.scale, s.middle.y + v.y * s.scale};
}
MKMapRect apx_sight_rect(ApxSight s) {
  double a = s.heading * M_PI / 180, c = fabs(cos(a)), d = fabs(sin(a));
  if (s.heading == 0) c = 1, d = 0;
  double w = (s.size.width * c + s.size.height * d) * s.scale, h = (s.size.width * d + s.size.height * c) * s.scale;
  return (MKMapRect){{s.middle.x - w / 2, s.middle.y - h / 2}, {w, h}};
}
ApxSight apx_sight_fit(MKMapRect r, CGSize size, UIEdgeInsets insets) {
  double w = MAX(1, size.width - insets.left - insets.right), h = MAX(1, size.height - insets.top - insets.bottom);
  MKMapPoint m = apx_middle(r);
  // From a few metres to the whole world.
  double scale = MIN(WORLD / MAX(1, size.width), MAX(0.5, MAX(r.size.width / w, r.size.height / h)));
  return (ApxSight){{m.x + (insets.right - insets.left) / 2 * scale, m.y + (insets.bottom - insets.top) / 2 * scale}, scale, 0, size};
}
// UNDOCUMENTED: the camera's angle, for which 30 degrees are taken: what is seen from top to bottom is this part of its distance.
#define OPENING 0.5358983848622454
double apx_sight_distance(ApxSight s) {
  return s.size.height * s.scale * MKMetersPerMapPointAtLatitude(MKCoordinateForMapPoint(s.middle).latitude) / OPENING;
}
double apx_scale_of_distance(double metres, CLLocationDegrees latitude, double height) {
  return metres * OPENING * MKMapPointsPerMeterAtLatitude(latitude) / MAX(1, height);
}
@implementation NSValue (NSValueMapKitGeometryExtensions)
+ (NSValue *)valueWithMKCoordinate:(CLLocationCoordinate2D)c {
  return [self valueWithBytes:&c objCType:@encode(CLLocationCoordinate2D)];
}
+ (NSValue *)valueWithMKCoordinateSpan:(MKCoordinateSpan)s {
  return [self valueWithBytes:&s objCType:@encode(MKCoordinateSpan)];
}
- (CLLocationCoordinate2D)MKCoordinateValue {
  CLLocationCoordinate2D c;
  [self getValue:&c size:sizeof c];
  return c;
}
- (MKCoordinateSpan)MKCoordinateSpanValue {
  MKCoordinateSpan s;
  [self getValue:&s size:sizeof s];
  return s;
}
@end
