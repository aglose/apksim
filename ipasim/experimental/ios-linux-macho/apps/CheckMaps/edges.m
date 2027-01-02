// What a map does with places that are none, with a delegate that changes things while it is told, at 180 degrees, and with many tiles.
#import "Check.h"
#import <MapKit/MapKit.h>

static const CLLocationCoordinate2D kBerlin = {52.5, 13.4};
@interface Meddler : NSObject <MKMapViewDelegate>
@property NSMutableArray *list;  // the app's own, which it changes while the map walks it
@property int will, did;
@property BOOL stops;            // no more scrolling as soon as something moves
@end
@implementation Meddler
- (MKAnnotationView *)mapView:(MKMapView *)map viewForAnnotation:(id<MKAnnotation>)a {
  [_list removeObjectIdenticalTo:a];
  if ([(id)a isKindOfClass:MKClusterAnnotation.class]) return nil;
  MKMarkerAnnotationView *v = [[MKMarkerAnnotationView alloc] initWithAnnotation:a reuseIdentifier:nil];
  v.clusteringIdentifier = @"all";
  v.displayPriority = MKFeatureDisplayPriorityRequired;
  return v;
}
- (void)mapView:(MKMapView *)map regionWillChangeAnimated:(BOOL)animated { _will++; }
- (void)mapView:(MKMapView *)map regionDidChangeAnimated:(BOOL)animated { _did++; }
- (void)mapViewDidChangeVisibleRegion:(MKMapView *)map { if (_stops) map.scrollEnabled = NO; }
@end
@interface Tiles : MKTileOverlay
@property int asked;
@end
@implementation Tiles
- (void)loadTileAtPath:(MKTileOverlayPath)path result:(void (^)(NSData *, NSError *))result { _asked++; }
@end
static MKPointAnnotation *at(double lat, double lng) { return [[MKPointAnnotation alloc] initWithCoordinate:CLLocationCoordinate2DMake(lat, lng)]; }
static MKMapView *map_with(Meddler *m) {
  MKMapView *map = [[MKMapView alloc] initWithFrame:CGRectMake(10, 100, 300, 300)];
  map.delegate = m;
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 6000, 6000);
  return map;
}
static BOOL near(MKMapView *map, CLLocationCoordinate2D c) { return fabs(map.centerCoordinate.latitude - c.latitude) < 1e-3 && fabs(map.centerCoordinate.longitude - c.longitude) < 1e-3; }

static void nowhere(void) {
  MKMapView *map = map_with(nil);
  const CLLocationCoordinate2D none[] = {kCLLocationCoordinate2DInvalid, {NAN, 0}, {0, NAN}};
  // Before the map has a place, and after.
  map.camera = [MKMapCamera cameraLookingAtCenterCoordinate:none[0] fromDistance:5000 pitch:0 heading:0];
  [window.rootViewController.view addSubview:map];
  [map layoutIfNeeded];
  CHECK(near(map, kBerlin));
  NEAR(map.camera.centerCoordinateDistance, 5000, 50);
  for (int i = 0; i < 3; i++) {
    map.camera = [MKMapCamera cameraLookingAtCenterCoordinate:none[i] fromDistance:8000 + i * 1000 pitch:0 heading:0];
    CHECK(near(map, kBerlin));
    NEAR(map.camera.centerCoordinateDistance, 8000 + i * 1000, 50);
  }
  const MKMapRect odd[] = {MKMapRectNull, {{NAN, 0}, {1000, 1000}}, {{0, 0}, {NAN, 1000}}, {{0, 0}, {INFINITY, 1000}}};
  for (int i = 0; i < 4; i++) {
    map.visibleMapRect = odd[i];
    CHECK(near(map, kBerlin) && isfinite(map.camera.centerCoordinateDistance));
    CHECK(isfinite([map mapRectThatFits:odd[i]].origin.x) || !i || i == 1);  // it may give back what it was given
    CHECK(![[MKMapCameraBoundary alloc] initWithMapRect:odd[i]]);
    // A picture of nothing ends with an error, instead of never.
    MKMapSnapshotOptions *o = [MKMapSnapshotOptions new];
    o.mapRect = odd[i];
    if (i < 3) o.camera = [MKMapCamera cameraLookingAtCenterCoordinate:none[i] fromDistance:5000 pitch:0 heading:0], o.mapRect = i ? odd[i] : MKMapRectNull;
    __block BOOL done = NO, failed = NO;
    [[[MKMapSnapshotter alloc] initWithOptions:o] startWithCompletionHandler:^(MKMapSnapshot *shot, NSError *e) { done = YES, failed = !shot && e; }];
    CHECK(waits(^{ return done; }) && failed);
    if (i > 2) continue;
    o.camera = [MKMapCamera cameraLookingAtCenterCoordinate:none[i] fromDistance:5000 pitch:0 heading:0];
    done = failed = NO;
    [[[MKMapSnapshotter alloc] initWithOptions:o] startWithCompletionHandler:^(MKMapSnapshot *shot, NSError *e) { done = YES, failed = !shot && e; }];
    CHECK(waits(^{ return done; }) && failed);
  }
  [map removeFromSuperview];
}
static void clusters(void) {
  Meddler *m = [Meddler new];
  MKMapView *map = map_with(m);
  [window.rootViewController.view addSubview:map];
  MKPointAnnotation *a = at(52.5, 13.4), *b = at(52.5003, 13.4);
  m.list = [@[ a, b ] mutableCopy];
  [map addAnnotations:m.list];
  CHECK(map.annotations.count == 2 && !m.list.count);
  [map layoutIfNeeded];
  MKClusterAnnotation *both = (id)[map viewForAnnotation:a].clusterAnnotationView.annotation;
  CHECK([both isKindOfClass:MKClusterAnnotation.class]);
  a.coordinate = CLLocationCoordinate2DMake(52.51, 13.41), b.coordinate = CLLocationCoordinate2DMake(52.5103, 13.41);  // both drive on
  CHECK(waits(^{ return (BOOL)(fabs(((MKClusterAnnotation *)[map viewForAnnotation:a].clusterAnnotationView.annotation).coordinate.latitude - 52.51015) < 1e-4); }));
  MKAnnotationView *v = [map viewForAnnotation:a].clusterAnnotationView;
  CGPoint p = [map convertCoordinate:a.coordinate toPointToView:map];
  CHECK(v && !v.hidden && fabs(v.center.x - v.centerOffset.x - p.x) < 2 && fabs(v.center.y - v.centerOffset.y - p.y) < 4);
  [map removeAnnotations:map.annotations];

  // On both sides of 180 degrees
  map.region = MKCoordinateRegionMakeWithDistance(CLLocationCoordinate2DMake(0, 180), 60000, 60000);
  MKPointAnnotation *east = at(0, 179.999), *west = at(0, -179.999);
  [map addAnnotations:@[ east, west ]];
  [map layoutIfNeeded];
  v = [map viewForAnnotation:west].clusterAnnotationView;
  CHECK(v && [map viewForAnnotation:east].clusterAnnotationView == v);
  CHECK(180 - fabs(((MKClusterAnnotation *)v.annotation).coordinate.longitude) < 0.01 && !v.hidden);
  [map removeFromSuperview];
}
static void fingers(void) {
  Meddler *m = [Meddler new];
  MKMapView *map = map_with(m);
  [window.rootViewController.view addSubview:map];
  [map layoutIfNeeded];
  CGFloat px = UIScreen.mainScreen.scale;
  for (int i = 0; i < 2; i++) {
    m.stops = !i;
    map.scrollEnabled = YES;
    m.will = m.did = 0;
    NSLog(@"PLEASE swipe %.0f %.0f %.0f %.0f 200", 100 * px, 200 * px, 220 * px, 260 * px);
    CHECK(waits(^{ return (BOOL)(m.did > 0); }));
    CHECK(m.will == 1 && m.did == 1);
    CHECK(map.scrollEnabled == !m.stops);
  }
  [map removeFromSuperview];
}
static void tiles(void) {
  Tiles *t = [[Tiles alloc] initWithURLTemplate:nil];
  MKTileOverlayRenderer *r = [[MKTileOverlayRenderer alloc] initWithTileOverlay:t];
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(8, 8), YES, 1);
  CGContextRef c = UIGraphicsGetCurrentContext();
  // As large as a big map that is turned: ten by ten tiles, and one that needs more than are drawn at once.
  double span = MKMapSizeWorld.width / 1024;
  [r drawMapRect:MKMapRectMake(300 * span + 1, 300 * span + 1, 9.5 * span, 9.5 * span) zoomScale:256 / span inContext:c];
  CHECK(t.asked >= 100);
  int before = t.asked;
  [r drawMapRect:MKMapRectMake(600 * span + 1, 300 * span + 1, 30 * span, 30 * span) zoomScale:256 / span inContext:c];
  CHECK(t.asked > before && t.asked <= before + 128);
  before = t.asked;
  [r drawMapRect:MKMapRectNull zoomScale:256 / span inContext:c];
  CHECK(t.asked == before);
  UIGraphicsEndImageContext();
}
static void geocoder(void) {
  CLGeocoder *g = [CLGeocoder new];
  __block NSArray *names = nil;
  [g geocodeAddressString:@"cafe" completionHandler:^(NSArray<CLPlacemark *> *all, NSError *e) { names = [all valueForKey:@"name"]; }];
  CHECK(waits(^{ return (BOOL)(names != nil); }));
  SAME(names, (@[ @"Bean Café", @"Far Café" ]));
  names = nil;
  CLCircularRegion *here = [[CLCircularRegion alloc] initWithCenter:CLLocationCoordinate2DMake(52.51, 13.5) radius:1000 identifier:@"far"];
  [g geocodeAddressString:@"cafe" inRegion:here completionHandler:^(NSArray<CLPlacemark *> *all, NSError *e) { names = [all valueForKey:@"name"]; }];
  CHECK(waits(^{ return (BOOL)(names != nil); }));
  SAME(names, (@[ @"Far Café", @"Bean Café" ]));
  __block NSInteger first = 0;
  __block int count = 0;
  [g geocodeAddressString:@"cafe" completionHandler:^(NSArray<CLPlacemark *> *all, NSError *e) { first = e.code, count++; CHECK(g.geocoding); }];
  [g cancelGeocode];
  CHECK(!g.geocoding);
  names = nil;
  [g geocodeAddressString:@"havel" completionHandler:^(NSArray<CLPlacemark *> *all, NSError *e) { names = [all valueForKey:@"name"], count++; }];
  CHECK(waits(^{ return (BOOL)(count == 2); }) && first == kCLErrorGeocodeCanceled && !g.geocoding);
  SAME(names, @[ @"Havel" ]);
}
void edges(void) {
  nowhere();
  clusters();
  fingers();
  tiles();
  geocoder();
}
