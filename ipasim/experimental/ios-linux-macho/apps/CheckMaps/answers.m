// What asks for places and routes: first without any, then with those that check.py gives.
#import "Check.h"
#import <MapKit/MapKit.h>

static const CLLocationCoordinate2D kBerlin = {52.5, 13.4};
#define ASKED(Type, call) ({ __block Type got_ = nil; __block NSError *e_ = nil; __block BOOL done_ = NO; \
  void (^done)(Type, NSError *) = ^(Type v, NSError *e) { got_ = v, e_ = e, done_ = YES; }; call; waits(^{ return done_; }); error = e_; got_; })
static NSArray *names(NSArray<MKMapItem *> *items) { return [items valueForKey:@"name"]; }

@interface Listener : NSObject <MKLocalSearchCompleterDelegate>
@property int updates;
@property NSError *error;
@end
@implementation Listener
- (void)completerDidUpdateResults:(MKLocalSearchCompleter *)c { _updates++; }
- (void)completer:(MKLocalSearchCompleter *)c didFailWithError:(NSError *)e { _error = e; }
@end
static MKLocalSearch *search(NSString *words, MKLocalSearchResultType types) {
  MKLocalSearchRequest *r = [[MKLocalSearchRequest alloc] initWithNaturalLanguageQuery:words region:MKCoordinateRegionMakeWithDistance(kBerlin, 20000, 20000)];
  r.resultTypes = types;
  return [[MKLocalSearch alloc] initWithRequest:r];
}
static MKDirectionsRequest *way(MKDirectionsTransportType type) {
  MKDirectionsRequest *r = [MKDirectionsRequest new];
  r.source = [[MKMapItem alloc] initWithPlacemark:[[MKPlacemark alloc] initWithCoordinate:kBerlin]];
  r.destination = [[MKMapItem alloc] initWithPlacemark:[[MKPlacemark alloc] initWithCoordinate:CLLocationCoordinate2DMake(52.4, 13.06)]];
  r.transportType = type;
  return r;
}
void answers(void) {
  NSError *error = nil;
  const MKLocalSearchResultType both = MKLocalSearchResultTypeAddress | MKLocalSearchResultTypePointOfInterest;
  CHECK(!ASKED(MKLocalSearchResponse *, [search(@"coffee", both) startWithCompletionHandler:done]) && error.code == MKErrorServerFailure && [error.domain isEqual:MKErrorDomain]);
  CHECK(!ASKED(MKDirectionsResponse *, [[[MKDirections alloc] initWithRequest:way(MKDirectionsTransportTypeAny)] calculateDirectionsWithCompletionHandler:done]) && error.code == MKErrorServerFailure);
  CHECK(!ASKED(NSArray *, [[CLGeocoder new] geocodeAddressString:@"Bean" completionHandler:done]) && error.code == kCLErrorNetwork);

  NSLog(@"PLEASE map {\"places\":[{\"name\":\"Bean Café\",\"latitude\":52.5,\"longitude\":13.41,\"category\":\"cafe\",\"street\":\"Hauptstraße\",\"city\":\"Berlin\",\"country\":\"Germany\",\"countryCode\":\"DE\",\"phone\":\"+49 30 1\",\"url\":\"https://bean.example\",\"timeZone\":\"Europe/Berlin\",\"id\":\"bean\",\"lookAround\":true},"
        "{\"name\":\"Far Café\",\"latitude\":52.51,\"longitude\":13.5,\"category\":\"cafe\"},{\"name\":\"Gas Corner\",\"latitude\":52.49,\"longitude\":13.4,\"category\":\"gasStation\"},"
        "{\"name\":\"Berlin\",\"latitude\":52.52,\"longitude\":13.4,\"kind\":\"territory\",\"city\":\"Berlin\",\"country\":\"Germany\"},{\"name\":\"Havel\",\"latitude\":52.45,\"longitude\":13.2,\"kind\":\"physical\"}],"
        "\"routes\":[{\"name\":\"A 115\",\"distance\":35000,\"time\":2400,\"highways\":true,\"tolls\":true,\"notices\":[\"Tolls\"],\"steps\":[{\"instructions\":\"Go west\",\"points\":[[52.5,13.4],[52.45,13.2]]},{\"instructions\":\"Arrive\",\"notice\":\"Slow\",\"points\":[[52.45,13.2],[52.4,13.06]]}]},"
        "{\"name\":\"B 1\",\"points\":[[52.5,13.4],[52.4,13.06]]},{\"transport\":\"walking\",\"points\":[[52.5,13.4],[52.4,13.06]]}]}");
  __block NSArray *found = nil;
  BOOL there = waits(^{
    NSError *error = nil;
    found = ASKED(MKLocalSearchResponse *, [search(@"cafe", both) startWithCompletionHandler:done]).mapItems;
    return (BOOL)(found.count > 0);
  });
  NEED(there);
  SAME(names(found), (@[ @"Bean Café", @"Far Café" ]));  // the nearest first, and without the accent
  MKMapItem *bean = found[0];
  SAME(bean.pointOfInterestCategory, MKPointOfInterestCategoryCafe);
  SAME(bean.timeZone.name, @"Europe/Berlin");
  SAME(bean.identifier.identifierString, @"bean");
  SAME(bean.address.fullAddress, @"Hauptstraße\nBerlin\nGermany");
  CHECK(!ASKED(MKLocalSearchResponse *, [search(@"zebra", both) startWithCompletionHandler:done]) && error.code == MKErrorPlacemarkNotFound);
  CHECK(!ASKED(MKLocalSearchResponse *, [search(@"havel", both) startWithCompletionHandler:done]));
  SAME(names(ASKED(MKLocalSearchResponse *, [search(@"havel", MKLocalSearchResultTypePhysicalFeature) startWithCompletionHandler:done]).mapItems), @[ @"Havel" ]);
  MKLocalSearch *twice = search(@"cafe", both);
  [twice startWithCompletionHandler:^(MKLocalSearchResponse *r, NSError *e) {}];
  CHECK(twice.isSearching && !ASKED(MKLocalSearchResponse *, [twice startWithCompletionHandler:done]) && error.code == MKErrorLoadingThrottled);
  [twice cancel];
  CHECK(!twice.isSearching);
  MKLocalPointsOfInterestRequest *near = [[MKLocalPointsOfInterestRequest alloc] initWithCenterCoordinate:kBerlin radius:2000];
  SAME([NSSet setWithArray:names(ASKED(MKLocalSearchResponse *, [[[MKLocalSearch alloc] initWithPointsOfInterestRequest:near] startWithCompletionHandler:done]).mapItems)],
       ([NSSet setWithArray:@[ @"Bean Café", @"Gas Corner" ]]));
  near.pointOfInterestFilter = [[MKPointOfInterestFilter alloc] initExcludingCategories:@[ MKPointOfInterestCategoryCafe ]];
  SAME(names(ASKED(MKLocalSearchResponse *, [[[MKLocalSearch alloc] initWithPointsOfInterestRequest:near] startWithCompletionHandler:done]).mapItems), @[ @"Gas Corner" ]);

  Listener *l = [Listener new];
  MKLocalSearchCompleter *completer = [MKLocalSearchCompleter new];
  completer.delegate = l;
  completer.region = MKCoordinateRegionMakeWithDistance(kBerlin, 20000, 20000);
  completer.queryFragment = @"be";
  completer.queryFragment = @"bea";
  CHECK(completer.isSearching && waits(^{ return (BOOL)(l.updates > 0); }));
  CHECK(l.updates == 1);  // the first text was not looked for
  MKLocalSearchCompletion *hit = nil;
  for (MKLocalSearchCompletion *c in completer.results) if ([c.title isEqual:@"Bean Café"]) hit = c;
  NEED(hit);
  SAME(hit.titleHighlightRanges, @[ [NSValue valueWithRange:NSMakeRange(0, 3)] ]);
  CHECK([[completer.results valueForKey:@"title"] containsObject:@"Beach"]);
  SAME(names(ASKED(MKLocalSearchResponse *, [[[MKLocalSearch alloc] initWithRequest:[[MKLocalSearchRequest alloc] initWithCompletion:hit]] startWithCompletionHandler:done]).mapItems), @[ @"Bean Café" ]);
  completer.queryFragment = @"";
  CHECK(!completer.results.count && !completer.isSearching);

  SAME(names(ASKED(NSArray *, [[[MKGeocodingRequest alloc] initWithAddressString:@"Hauptstraße, Berlin"] getMapItemsWithCompletionHandler:done])), @[ @"Bean Café" ]);
  CLLocation *here = [[CLLocation alloc] initWithLatitude:52.5001 longitude:13.41];
  SAME(names(ASKED(NSArray *, [[[MKReverseGeocodingRequest alloc] initWithLocation:here] getMapItemsWithCompletionHandler:done])), @[ @"Bean Café" ]);
  SAME((ASKED(MKMapItem *, [[[MKMapItemRequest alloc] initWithMapItemIdentifier:bean.identifier] getMapItemWithCompletionHandler:done])).name, @"Bean Café");
  SAME(((CLPlacemark *)ASKED(NSArray *, [[CLGeocoder new] geocodeAddressString:@"hauptstrasse" completionHandler:done]).firstObject).locality, @"Berlin");
  SAME(((CLPlacemark *)ASKED(NSArray *, [[CLGeocoder new] reverseGeocodeLocation:here completionHandler:done]).firstObject).name, @"Bean Café");
  CHECK(!ASKED(NSArray *, [[CLGeocoder new] geocodeAddressString:@"zebra" completionHandler:done]) && error.code == kCLErrorGeocodeFoundNoResult);

  MKDirectionsRequest *q = way(MKDirectionsTransportTypeAutomobile);
  MKDirectionsResponse *d = ASKED(MKDirectionsResponse *, [[[MKDirections alloc] initWithRequest:q] calculateDirectionsWithCompletionHandler:done]);
  NEED(d.routes.count == 1);
  MKRoute *r = d.routes[0];
  SAME(r.name, @"A 115");
  CHECK(r.distance == 35000 && r.expectedTravelTime == 2400 && r.hasTolls && r.steps.count == 2 && r.polyline.pointCount == 4);
  SAME(r.advisoryNotices, @[ @"Tolls" ]);
  SAME(r.steps[1].notice, @"Slow");
  CHECK(r.steps[0].distance > 10000 && r.steps[0].polyline.pointCount == 2);
  q.requestsAlternateRoutes = YES;
  q.tollPreference = MKDirectionsRoutePreferenceAvoid;
  SAME([ASKED(MKDirectionsResponse *, [[[MKDirections alloc] initWithRequest:q] calculateDirectionsWithCompletionHandler:done]).routes valueForKey:@"name"], (@[ @"B 1", @"A 115" ]));
  MKDirectionsRequest *walk = way(MKDirectionsTransportTypeWalking);
  walk.departureDate = [NSDate dateWithTimeIntervalSince1970:1e9];
  MKETAResponse *eta = ASKED(MKETAResponse *, [[[MKDirections alloc] initWithRequest:walk] calculateETAWithCompletionHandler:done]);
  CHECK(eta.transportType == MKDirectionsTransportTypeWalking && eta.distance > 20000);
  NEAR([eta.expectedArrivalDate timeIntervalSinceDate:eta.expectedDepartureDate], eta.expectedTravelTime, 1e-3);
  CHECK(!ASKED(MKDirectionsResponse *, [[[MKDirections alloc] initWithRequest:way(MKDirectionsTransportTypeTransit)] calculateDirectionsWithCompletionHandler:done]) && error.code == MKErrorDirectionsNotFound);
}
void pictures(void) {
  NSError *error = nil;
  MKMapSnapshotOptions *o = [MKMapSnapshotOptions new];
  o.region = MKCoordinateRegionMakeWithDistance(kBerlin, 4000, 4000);
  o.size = CGSizeMake(200, 100);
  o.scale = 2;
  MKMapSnapshotter *s = [[MKMapSnapshotter alloc] initWithOptions:o];
  o.size = CGSizeMake(7, 7);  // its own by now
  MKMapSnapshot *shot = ASKED(MKMapSnapshot *, [s startWithCompletionHandler:done]);
  NEED(shot);
  CHECK(CGSizeEqualToSize(shot.image.size, CGSizeMake(200, 100)) && shot.image.scale == 2 && !s.loading);
  CGPoint p = [shot pointForCoordinate:kBerlin];
  NEAR(p.x, 100, 0.01);
  NEAR(p.y, 50, 0.05);
  o.size = CGSizeMake(200, 200);
  o.camera = [MKMapCamera cameraLookingAtCenterCoordinate:kBerlin fromDistance:5000 pitch:0 heading:90];
  __block BOOL onQueue = NO;
  dispatch_queue_t queue = dispatch_queue_create("shots", NULL);
  s = [[MKMapSnapshotter alloc] initWithOptions:o];
  __block MKMapSnapshot *turned = nil;
  [s startWithQueue:queue completionHandler:^(MKMapSnapshot *shot, NSError *e) { turned = shot, onQueue = !NSThread.isMainThread; }];
  CHECK(waits(^{ return (BOOL)(turned != nil); }) && onQueue);
  p = [turned pointForCoordinate:CLLocationCoordinate2DMake(kBerlin.latitude, kBerlin.longitude + 0.01)];
  CHECK(fabs(p.x - 100) < 0.5 && p.y < 90);  // east is up
  s = [[MKMapSnapshotter alloc] initWithOptions:o];
  shot = ASKED(MKMapSnapshot *, ({ [s startWithCompletionHandler:done]; [s cancel]; }));
  CHECK(!shot && error);

  MKLookAroundScene *scene = ASKED(MKLookAroundScene *, [[[MKLookAroundSceneRequest alloc] initWithCoordinate:CLLocationCoordinate2DMake(52.5, 13.41)] getSceneWithCompletionHandler:done]);
  NEED(scene);
  CHECK(!ASKED(MKLookAroundScene *, [[[MKLookAroundSceneRequest alloc] initWithCoordinate:kBerlin] getSceneWithCompletionHandler:done]) && !error);
  CHECK(![[MKLookAroundSceneRequest alloc] initWithCoordinate:kCLLocationCoordinate2DInvalid]);
  MKLookAroundSnapshotOptions *lo = [MKLookAroundSnapshotOptions new];
  lo.size = CGSizeMake(120, 80);
  CHECK(CGSizeEqualToSize(ASKED(MKLookAroundSnapshot *, [[[MKLookAroundSnapshotter alloc] initWithScene:scene options:lo] getSnapshotWithCompletionHandler:done]).image.size, lo.size));
  MKLookAroundViewController *look = [[MKLookAroundViewController alloc] initWithScene:scene];
  look.view.frame = CGRectMake(0, 0, 200, 150);
  [look.view layoutIfNeeded];
  CHECK(look.isNavigationEnabled && look.view.subviews.count == 2);
}
