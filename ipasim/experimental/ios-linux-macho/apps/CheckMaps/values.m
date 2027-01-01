// Shapes, renderers, GeoJSON, cameras, configurations, filters and distances: nothing here needs a view or an answer from outside.
#import "Check.h"
#import <Contacts/Contacts.h>
#import <MapKit/MapKit.h>

static const CLLocationCoordinate2D kBerlin = {52.5, 13.4}, kPotsdam = {52.4, 13.06};
static MKMapPoint at(double lat, double lng) { return MKMapPointForCoordinate(CLLocationCoordinate2DMake(lat, lng)); }

@interface Canvas : NSObject {
 @public
  uint8_t px[100 * 100 * 4];
  CGContextRef context;
}
@end
@implementation Canvas
- (instancetype)init {
  if ((self = [super init])) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    context = CGBitmapContextCreate(px, 100, 100, 8, 400, rgb, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
  }
  return self;
}
- (void)dealloc { CGContextRelease(context); }
- (int)red:(int)x y:(int)y { return px[(y * 100 + x) * 4]; }
- (int)blue:(int)x y:(int)y { return px[(y * 100 + x) * 4 + 2]; }
- (int)alpha:(int)x y:(int)y { return px[(y * 100 + x) * 4 + 3]; }
@end
// Draws an overlay of 100 by 100 map points into 100 by 100 pixels. The rows go up or down: the checks look at the middle rows, or at both.
static Canvas *drawn(MKOverlayRenderer *r) {
  Canvas *c = [Canvas new];
  [r drawMapRect:r.overlay.boundingMapRect zoomScale:1 inContext:c->context];
  return c;
}
void shapes(void) {
  MKMapRect r = MKMapRectMake(10, 20, 100, 50), slice, rest;
  MKMapRectDivide(r, &slice, &rest, 30, CGRectMinXEdge);
  CHECK(slice.size.width == 30 && rest.origin.x == 40 && rest.size.width == 70);
  CHECK(MKMapRectContainsRect(r, MKMapRectMake(20, 30, 10, 10)) && !MKMapRectContainsRect(r, MKMapRectMake(100, 30, 20, 10)));
  CHECK(MKMapRectEqualToRect(MKMapRectIntersection(r, MKMapRectMake(100, 60, 100, 100)), MKMapRectMake(100, 60, 10, 10)));
  CHECK(MKMapRectIsNull(MKMapRectIntersection(r, MKMapRectMake(500, 60, 1, 1))));
  CHECK(MKMapRectEqualToRect(MKMapRectOffset(r, 5, -5), MKMapRectMake(15, 15, 100, 50)));
  double world = MKMapSizeWorld.width;
  MKMapRect over = MKMapRectMake(world - 10, 0, 30, 10);
  CHECK(MKMapRectSpans180thMeridian(over) && !MKMapRectSpans180thMeridian(r));
  CHECK(MKMapRectEqualToRect(MKMapRectRemainder(over), MKMapRectMake(0, 0, 20, 10)));

  // The shortest way from Tokyo to Los Angeles goes over the Pacific, and farther north than both.
  CLLocationCoordinate2D far[] = {{35.7, 139.7}, {34, -118.2}};
  MKGeodesicPolyline *g = [MKGeodesicPolyline polylineWithCoordinates:far count:2];
  CHECK(g.pointCount > 50);
  double top = 90;
  for (NSUInteger i = 0; i < g.pointCount; i++) top = MIN(top, MKCoordinateForMapPoint(g.points[i]).latitude == 90 ? 90 : -MKCoordinateForMapPoint(g.points[i]).latitude);
  CHECK(-top > 45);
  CHECK(g.boundingMapRect.size.width < world / 2);

  MKMapPoint outer[] = {{0, 0}, {100, 0}, {100, 100}, {0, 100}}, inner[] = {{30, 30}, {70, 30}, {70, 70}, {30, 70}};
  MKPolygon *hole = [MKPolygon polygonWithPoints:inner count:4], *ring = [MKPolygon polygonWithPoints:outer count:4 interiorPolygons:@[ hole ]];
  SAME(ring.interiorPolygons, @[ hole ]);
  MKPolygonRenderer *pr = [[MKPolygonRenderer alloc] initWithPolygon:ring];
  pr.fillColor = UIColor.redColor;
  Canvas *c = drawn(pr);
  CHECK([c red:10 y:50] == 255 && [c alpha:50 y:50] == 0);  // the hole is open

  MKMapPoint ends[] = {{0, 50}, {100, 50}};
  MKPolyline *line = [MKPolyline polylineWithPoints:ends count:2];
  NEAR([line locationAtPointIndex:1], 1, 1e-9);
  MKMapPoint a[] = {{0, 0}, {100, 100}}, b[] = {{0, 100}, {100, 0}};
  MKMultiPolyline *cross = [[MKMultiPolyline alloc] initWithPolylines:@[ [MKPolyline polylineWithPoints:a count:2], [MKPolyline polylineWithPoints:b count:2] ]];
  CHECK(cross.boundingMapRect.size.width == 100 && cross.polylines.count == 2);
  MKMultiPolylineRenderer *mr = [[MKMultiPolylineRenderer alloc] initWithMultiPolyline:cross];
  mr.strokeColor = UIColor.blueColor;
  mr.lineWidth = 6;
  c = drawn(mr);
  CHECK([c blue:20 y:20] == 255 && [c blue:20 y:79] == 255 && [c alpha:20 y:50] == 0);

  // A part of a line, and a line whose colour changes. The line's own rectangle has no height: draw it into that of the cross.
  MKMapPoint diagonal[] = {{0, 0}, {100, 100}};
  MKPolyline *slope = [MKPolyline polylineWithPoints:diagonal count:2];
  MKPolylineRenderer *part = [[MKPolylineRenderer alloc] initWithPolyline:slope];
  part.strokeColor = UIColor.redColor;
  part.lineWidth = 6;
  part.strokeStart = 0.5;
  c = drawn(part);
  int low = [c red:20 y:20] + [c red:20 y:79], high = [c red:80 y:80] + [c red:80 y:19];
  CHECK(low == 0 && high == 255);
  MKGradientPolylineRenderer *gr = [[MKGradientPolylineRenderer alloc] initWithPolyline:slope];
  [gr setColors:@[ UIColor.redColor, UIColor.blueColor ] atLocations:@[ @0, @1 ]];
  gr.lineWidth = 6;
  c = drawn(gr);
  int red = MAX([c red:10 y:10], [c red:10 y:89]), blue = MAX([c blue:90 y:90], [c blue:90 y:9]);
  CHECK(red > 200 && blue > 200);
  SAME(gr.locations, (@[ @0, @1 ]));
  MKMultiPolygon *two = [[MKMultiPolygon alloc] initWithPolygons:@[ ring, hole ]];
  CHECK([[MKMultiPolygonRenderer alloc] initWithMultiPolygon:two].multiPolygon == two && two.polygons.count == 2);
  MKCircle *circle = [MKCircle circleWithMapRect:MKMapRectMake(1e8, 1e8, 1000, 1000)];
  NEAR(MKMapPointForCoordinate(circle.coordinate).x, 1e8 + 500, 0.01);

  NSString *text = @"{\"type\":\"FeatureCollection\",\"features\":[{\"type\":\"Feature\",\"id\":7,\"properties\":{\"name\":\"x\"},\"geometry\":{\"type\":\"GeometryCollection\",\"geometries\":["
                    "{\"type\":\"Point\",\"coordinates\":[13.4,52.5]},{\"type\":\"LineString\",\"coordinates\":[[13,52],[14,53]]},"
                    "{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[9,0],[9,9],[0,0]],[[1,1],[2,1],[2,2],[1,1]]]},{\"type\":\"MultiPolygon\",\"coordinates\":[[[[0,0],[9,0],[9,9],[0,0]]]]}]}}]}";
  NSError *e = nil;
  NSArray *all = [[MKGeoJSONDecoder new] geoJSONObjectsWithData:[text dataUsingEncoding:NSUTF8StringEncoding] error:&e];
  NEED(all.count == 1 && [all[0] isKindOfClass:MKGeoJSONFeature.class]);
  MKGeoJSONFeature *f = all[0];
  SAME(f.identifier, @"7");
  SAME([NSJSONSerialization JSONObjectWithData:f.properties options:0 error:NULL], @{@"name" : @"x"});
  NEED(f.geometry.count == 4);
  NEAR(((MKPointAnnotation *)f.geometry[0]).coordinate.latitude, 52.5, 1e-9);
  CHECK([f.geometry[1] isKindOfClass:MKPolyline.class] && ((MKPolygon *)f.geometry[2]).interiorPolygons.count == 1 && [f.geometry[3] isKindOfClass:MKMultiPolygon.class]);
  for (NSString *bad in @[ @"[", @"{}", @"{\"type\":\"Point\",\"coordinates\":[1]}", @"{\"type\":\"Polygon\",\"coordinates\":[[[0,0]]]}", @"{\"type\":\"Feature\",\"geometry\":7}" ]) {
    e = nil;
    CHECK(![[MKGeoJSONDecoder new] geoJSONObjectsWithData:[bad dataUsingEncoding:NSUTF8StringEncoding] error:&e] && e.code == MKErrorDecodingFailed);
  }
}
static id again(id<NSSecureCoding> o) {
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:NULL];
  return d ? [NSKeyedUnarchiver unarchivedObjectOfClass:[(id)o class] fromData:d error:NULL] : nil;
}
void values(void) {
  MKMapCamera *c = [MKMapCamera cameraLookingAtCenterCoordinate:kBerlin fromDistance:2000 pitch:60 heading:-90];
  NEAR(c.heading, 270, 1e-9);
  NEAR(c.altitude, 1000, 1e-6);
  c.altitude = 2000;
  NEAR(c.centerCoordinateDistance, 4000, 1e-6);
  SAME(again(c), c);
  SAME([c copy], c);
  // From the south, as high as it is far.
  MKMapCamera *eye = [MKMapCamera cameraLookingAtCenterCoordinate:CLLocationCoordinate2DMake(10, 20) fromEyeCoordinate:CLLocationCoordinate2DMake(9.99, 20) eyeAltitude:1111];
  NEAR(eye.pitch, 45, 0.5);
  NEAR(eye.heading, 0, 0.01);
  CHECK(![[MKMapCameraZoomRange alloc] initWithMinCenterCoordinateDistance:10 maxCenterCoordinateDistance:5]);
  MKMapCameraZoomRange *z = again([[MKMapCameraZoomRange alloc] initWithMaxCenterCoordinateDistance:500]);
  CHECK(z.maxCenterCoordinateDistance == 500 && z.minCenterCoordinateDistance == MKMapCameraZoomDefault);

  MKPointOfInterestFilter *f = [[MKPointOfInterestFilter alloc] initIncludingCategories:@[ MKPointOfInterestCategoryCafe ]];
  CHECK([f includesCategory:MKPointOfInterestCategoryCafe] && [f excludesCategory:MKPointOfInterestCategoryBank]);
  CHECK([MKPointOfInterestFilter.filterIncludingAllCategories includesCategory:MKPointOfInterestCategoryBank]);
  SAME(again(f), f);
  MKAddressFilter *af = [[MKAddressFilter alloc] initExcludingOptions:MKAddressFilterOptionLocality];
  CHECK([af includesOptions:MKAddressFilterOptionCountry] && [af excludesOptions:MKAddressFilterOptionLocality]);

  MKStandardMapConfiguration *s = [[MKStandardMapConfiguration alloc] initWithElevationStyle:MKMapElevationStyleRealistic emphasisStyle:MKStandardMapEmphasisStyleMuted];
  s.pointOfInterestFilter = f;
  MKStandardMapConfiguration *t = again(s);
  CHECK(t.elevationStyle == MKMapElevationStyleRealistic && t.emphasisStyle == MKStandardMapEmphasisStyleMuted && [t.pointOfInterestFilter isEqual:f]);

  CNMutablePostalAddress *post = [CNMutablePostalAddress new];
  post.street = @"1 Main Street", post.city = @"Springfield", post.state = @"IL", post.postalCode = @"62701", post.country = @"United States", post.ISOCountryCode = @"US";
  MKPlacemark *mark = [[MKPlacemark alloc] initWithCoordinate:kBerlin postalAddress:post];
  SAME(mark.locality, @"Springfield");
  SAME(mark.countryCode, @"US");
  MKMapItem *item = [[MKMapItem alloc] initWithPlacemark:mark];
  SAME(item.addressRepresentations.cityName, @"Springfield");
  SAME([item.addressRepresentations cityWithContextUsingStyle:MKAddressRepresentationsContextStyleShort], @"Springfield, IL");
  SAME([item.addressRepresentations fullAddressIncludingRegion:YES singleLine:YES], @"1 Main Street, Springfield, IL 62701, United States");
  MKMapItem *own = [[MKMapItem alloc] initWithLocation:[[CLLocation alloc] initWithLatitude:1 longitude:2] address:[[MKAddress alloc] initWithFullAddress:@"Here 1" shortAddress:nil]];
  own.name = @"Own", own.pointOfInterestCategory = MKPointOfInterestCategoryCafe;
  MKMapItem *back = again(own);
  SAME(back.name, @"Own");
  SAME(back.address.fullAddress, @"Here 1");
  SAME(back.pointOfInterestCategory, MKPointOfInterestCategoryCafe);
  NEAR(back.location.coordinate.longitude, 2, 1e-9);
  CHECK([MKMapItem mapItemForCurrentLocation].isCurrentLocation && ![[MKAddress alloc] initWithFullAddress:@"" shortAddress:nil]);

  MKDistanceFormatter *d = [MKDistanceFormatter new];
  d.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
  d.units = MKDistanceFormatterUnitsMetric;
  SAME([d stringFromDistance:4321], @"4.3 km");
  SAME([d stringFromDistance:310], @"300 m");
  d.units = MKDistanceFormatterUnitsDefault;
  SAME([d stringFromDistance:16093.44], @"10 mi");
  d.unitStyle = MKDistanceFormatterUnitStyleFull;
  SAME([d stringFromDistance:16093.44], @"10 miles");
  NEAR([d distanceFromString:@"2 miles"], 3218.688, 0.001);
  NEAR([d distanceFromString:@"1.5 km"], 1500, 0.001);
  NEAR([d distanceFromString:@"far"], -1, 0);
  (void)at, (void)kPotsdam;
}
