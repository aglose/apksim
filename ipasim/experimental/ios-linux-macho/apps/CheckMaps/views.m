// A map view: its camera, clusters, priorities, levels of overlays, controls, the map's own places; and what fingers do, which check.py sends.
#import "Check.h"
#import <MapKit/MapKit.h>

static const CLLocationCoordinate2D kBerlin = {52.5, 13.4};
@interface Pilot : NSObject <MKMapViewDelegate>
@property NSMutableArray *said, *drags;
@property BOOL sheets;
@end
@implementation Pilot
- (instancetype)init {
  if ((self = [super init])) _said = [NSMutableArray array], _drags = [NSMutableArray array];
  return self;
}
- (void)mapViewDidFinishLoadingMap:(MKMapView *)map { [_said addObject:@"loaded"]; }
- (void)mapViewDidFinishRenderingMap:(MKMapView *)map fullyRendered:(BOOL)full { [_said addObject:full ? @"rendered" : @"partly"]; }
- (void)mapView:(MKMapView *)map didAddOverlayRenderers:(NSArray<MKOverlayRenderer *> *)r { [_said addObject:@"renderer"]; }
- (void)mapView:(MKMapView *)map didChangeUserTrackingMode:(MKUserTrackingMode)m animated:(BOOL)animated { [_said addObject:[NSString stringWithFormat:@"tracking %d", (int)m]]; }
- (void)mapViewWillStartLocatingUser:(MKMapView *)map { [_said addObject:@"locating"]; }
- (void)mapViewDidStopLocatingUser:(MKMapView *)map { [_said addObject:@"located"]; }
- (void)mapView:(MKMapView *)map didSelectAnnotation:(id<MKAnnotation>)a { [_said addObject:[@"select " stringByAppendingString:a.title ?: @""]]; }
- (void)mapView:(MKMapView *)map annotationView:(MKAnnotationView *)v didChangeDragState:(MKAnnotationViewDragState)now fromOldState:(MKAnnotationViewDragState)old { [_drags addObject:@(now)]; }
- (MKOverlayRenderer *)mapView:(MKMapView *)map rendererForOverlay:(id<MKOverlay>)o { return [[MKCircleRenderer alloc] initWithCircle:(MKCircle *)o]; }
- (MKAnnotationView *)mapView:(MKMapView *)map viewForAnnotation:(id<MKAnnotation>)a {
  if (![(id)a isKindOfClass:MKPointAnnotation.class]) return nil;
  MKMarkerAnnotationView *v = (id)[map dequeueReusableAnnotationViewWithIdentifier:@"point"] ?: [[MKMarkerAnnotationView alloc] initWithAnnotation:a reuseIdentifier:@"point"];
  v.clusteringIdentifier = [a.title hasPrefix:@"Stop"] ? @"stops" : nil;
  v.displayPriority = [a.title hasPrefix:@"Extra"] ? MKFeatureDisplayPriorityDefaultLow : MKFeatureDisplayPriorityRequired;
  v.draggable = [a.title isEqual:@"Loose"];
  return v;
}
- (MKSelectionAccessory *)mapView:(MKMapView *)map selectionAccessoryForAnnotation:(id<MKAnnotation>)a {
  if ([(id)a isKindOfClass:MKPointAnnotation.class]) return nil;
  return [MKSelectionAccessory mapItemDetailWithPresentationStyle:_sheets ? [MKMapItemDetailSelectionAccessoryPresentationStyle sheetPresentedFromViewController:window.rootViewController]
                                                                          : MKMapItemDetailSelectionAccessoryPresentationStyle.callout];
}
@end
static MKPointAnnotation *point(NSString *title, double lat, double lng) {
  MKPointAnnotation *a = [[MKPointAnnotation alloc] initWithCoordinate:CLLocationCoordinate2DMake(lat, lng)];
  a.title = title;
  return a;
}
static UIView *inside(UIView *v, Class kind) {
  if ([v isKindOfClass:kind]) return v;
  for (UIView *s in v.subviews) {
    UIView *f = inside(s, kind);
    if (f) return f;
  }
  return nil;
}
static BOOL shows(UIView *v, NSString *text) {
  if ([v isKindOfClass:UILabel.class] && [((UILabel *)v).text isEqual:text]) return YES;
  for (UIView *s in v.subviews) if (shows(s, text)) return YES;
  return NO;
}
void views(void) {
  UIView *root = window.rootViewController.view;
  Pilot *pilot = [Pilot new];
  MKMapView *map = [[MKMapView alloc] initWithFrame:CGRectMake(10, 100, 300, 300)];
  map.delegate = pilot;
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 6000, 6000);
  [root addSubview:map];
  [map layoutIfNeeded];
  CHECK(waits(^{ return [pilot.said containsObject:@"rendered"]; }) && [pilot.said containsObject:@"loaded"]);

  // The camera: east is up, and a point to the east lies above the middle.
  MKMapCamera *c = map.camera;
  NEAR(c.centerCoordinate.latitude, 52.5, 1e-4);
  double far = c.centerCoordinateDistance;
  CHECK(far > 6000 && far < 20000);
  c.heading = 90;
  map.camera = c;
  CGPoint east = [map convertCoordinate:CLLocationCoordinate2DMake(52.5, 13.42) toPointToView:map];
  CHECK(fabs(east.x - 150) < 0.5 && east.y < 100);
  CLLocationCoordinate2D back = [map convertPoint:east toCoordinateFromView:map];
  NEAR(back.longitude, 13.42, 1e-6);
  NEAR(map.camera.centerCoordinateDistance, far, 1);
  MKCompassButton *compass = (id)inside(map, MKCompassButton.class);
  CHECK(compass && compass.alpha == 1);
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 6000, 6000);  // north is up again
  CHECK(map.camera.heading == 0 && compass.alpha == 0);
  CGRect box = [map convertRegion:map.region toRectToView:map];
  NEAR(box.size.width, 300, 0.01);
  NEAR([map convertRect:CGRectMake(0, 0, 150, 300) toRegionFromView:map].span.longitudeDelta, map.region.span.longitudeDelta / 2, 1e-9);

  map.cameraZoomRange = [[MKMapCameraZoomRange alloc] initWithMinCenterCoordinateDistance:5000 maxCenterCoordinateDistance:50000];
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 10, 10);
  NEAR(map.camera.centerCoordinateDistance, 5000, 5);
  map.cameraZoomRange = nil;
  map.cameraBoundary = [[MKMapCameraBoundary alloc] initWithCoordinateRegion:MKCoordinateRegionMakeWithDistance(kBerlin, 2000, 2000)];
  map.centerCoordinate = CLLocationCoordinate2DMake(50, 10);
  CHECK(fabs(map.centerCoordinate.latitude - 52.5) < 0.02 && fabs(map.centerCoordinate.longitude - 13.4) < 0.02);
  map.cameraBoundary = nil;
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 6000, 6000);

  // Configurations and the older properties say the same.
  map.preferredConfiguration = [MKHybridMapConfiguration new];
  CHECK(map.mapType == MKMapTypeHybrid);
  map.mapType = MKMapTypeMutedStandard;
  CHECK([map.preferredConfiguration isKindOfClass:MKStandardMapConfiguration.class] && ((MKStandardMapConfiguration *)map.preferredConfiguration).emphasisStyle == MKStandardMapEmphasisStyleMuted);
  map.mapType = MKMapTypeStandard;

  // Two stops near each other are one cluster, until one looks closer.
  NSArray *stops = @[ point(@"Stop 1", 52.5, 13.4), point(@"Stop 2", 52.5005, 13.4), point(@"Stop 3", 52.52, 13.4) ];
  [map addAnnotations:stops];
  [map layoutIfNeeded];
  MKAnnotationView *cluster = [map viewForAnnotation:stops[0]].clusterAnnotationView;
  NEED(cluster);
  MKClusterAnnotation *both = (id)cluster.annotation;
  CHECK([both isKindOfClass:MKClusterAnnotation.class] && both.memberAnnotations.count == 2 && !cluster.hidden && [map viewForAnnotation:stops[1]].hidden && ![map viewForAnnotation:stops[2]].hidden);
  CHECK(map.annotations.count == 3 && [map viewForAnnotation:stops[1]].clusterAnnotationView == cluster);
  map.centerCoordinate = CLLocationCoordinate2DMake(52.501, 13.401);
  CHECK([map viewForAnnotation:stops[0]].clusterAnnotationView == cluster);  // moved, not remade
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 200, 200);
  CHECK(![map viewForAnnotation:stops[0]].clusterAnnotationView && ![map viewForAnnotation:stops[0]].hidden && !cluster.superview);
  SAME([map annotationsInMapRect:map.visibleMapRect], ([NSSet setWithArray:@[ stops[0], stops[1] ]]));
  [map removeAnnotations:stops];

  // One that matters less gives way.
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 6000, 6000);
  MKPointAnnotation *need = point(@"Need", 52.5, 13.4), *extra = point(@"Extra", 52.5002, 13.4);
  [map addAnnotations:@[ extra, need ]];
  CHECK([map viewForAnnotation:extra].hidden && ![map viewForAnnotation:need].hidden);
  [map selectAnnotation:extra animated:NO];
  CHECK(![map viewForAnnotation:extra].hidden && [pilot.said.lastObject isEqual:@"select Extra"]);
  [map removeAnnotations:@[ extra, need ]];

  // Levels
  MKCircle *a = [MKCircle circleWithCenterCoordinate:kBerlin radius:100], *b = [MKCircle circleWithCenterCoordinate:kBerlin radius:200], *d = [MKCircle circleWithCenterCoordinate:kBerlin radius:300];
  [map addOverlay:a];
  [map addOverlay:b level:MKOverlayLevelAboveRoads];
  [map insertOverlay:d belowOverlay:a];
  SAME(map.overlays, (@[ b, d, a ]));
  SAME([map overlaysInLevel:MKOverlayLevelAboveRoads], @[ b ]);
  [map exchangeOverlay:a withOverlay:b];
  SAME(map.overlays, (@[ a, d, b ]));
  CHECK([pilot.said containsObject:@"renderer"]);
  [map removeOverlays:map.overlays];
  CHECK(!map.overlays.count);

  // Where the user is: check.py says 52.5, 13.4
  map.showsUserTrackingButton = map.showsZoomControls = map.showsScale = YES;
  map.userTrackingMode = MKUserTrackingModeFollow;
  CHECK(waits(^{ return map.isUserLocationVisible; }));
  CHECK([[map viewForAnnotation:map.userLocation] isKindOfClass:MKUserLocationView.class] && [pilot.said containsObject:@"tracking 1"] && [pilot.said containsObject:@"locating"]);
  map.showsUserLocation = NO;
  CHECK([pilot.said containsObject:@"located"] && [pilot.said containsObject:@"tracking 0"]);
  [map layoutIfNeeded];
  CHECK(inside(map, MKZoomControl.class) && inside(map, MKUserTrackingButton.class) && inside(map, MKScaleView.class));
  far = map.camera.centerCoordinateDistance;
  NSLog(@"PLEASE tap-text Zoom In");
  CHECK(waits(^{ return (BOOL)(map.camera.centerCoordinateDistance < far * 0.6); }));
  map.showsZoomControls = map.showsUserTrackingButton = NO;

  // The map's own places are chosen with a finger, and say what they are.
  map.region = MKCoordinateRegionMakeWithDistance(kBerlin, 6000, 6000);
  map.selectableMapFeatures = MKMapFeatureOptionPointsOfInterest;
  CGPoint p = [map convertCoordinate:CLLocationCoordinate2DMake(52.5, 13.41) toPointToView:nil];
  CGFloat px = UIScreen.mainScreen.scale;  // commands count pixels
  NSLog(@"PLEASE tap %.0f %.0f", p.x * px, p.y * px);
  NEED(waits(^{ return [pilot.said.lastObject isEqual:@"select Bean Café"]; }));
  MKMapFeatureAnnotation *f = map.selectedAnnotations.firstObject;
  CHECK([f isKindOfClass:MKMapFeatureAnnotation.class] && f.featureType == MKMapFeatureTypePointOfInterest && f.iconStyle.image);
  SAME(f.pointOfInterestCategory, MKPointOfInterestCategoryCafe);
  CHECK(shows([map viewForAnnotation:f], @"+49 30 1"));  // the callout
  __block MKMapItem *item = nil;
  [[[MKMapItemRequest alloc] initWithMapFeatureAnnotation:f] getMapItemWithCompletionHandler:^(MKMapItem *m, NSError *e) { item = m; }];
  CHECK(waits(^{ return (BOOL)(item != nil); }) && [item.phoneNumber isEqual:@"+49 30 1"]);
  [map deselectAnnotation:f animated:NO];
  CHECK(![map viewForAnnotation:f]);
  pilot.sheets = YES;
  MKMapItemAnnotation *own = [[MKMapItemAnnotation alloc] initWithMapItem:item];
  [map addAnnotation:own];
  [map selectAnnotation:own animated:NO];
  UIViewController *sheet = window.rootViewController.presentedViewController;
  CHECK([sheet isKindOfClass:MKMapItemDetailViewController.class] && shows(sheet.view, @"Bean Café"));
  NSLog(@"PLEASE tap-text Close");
  CHECK(waits(^{ return (BOOL)(window.rootViewController.presentedViewController == nil); }));
  [map removeAnnotation:own];

  // A marker that is held moves with the finger, and its annotation is where it is put.
  MKPointAnnotation *loose = point(@"Loose", 52.5, 13.4);
  [map addAnnotation:loose];
  p = [map convertPoint:[map viewForAnnotation:loose].center toView:nil];
  NSLog(@"PLEASE touch down %.0f %.0f", p.x * px, p.y * px);
  CHECK(waits(^{ return (BOOL)(pilot.drags.count >= 2); }));
  NSLog(@"PLEASE touch move %.0f %.0f", (p.x + 60) * px, p.y * px);
  waits(^{ return (BOOL)([map viewForAnnotation:loose].center.x > 200); });
  NSLog(@"PLEASE touch up %.0f %.0f", (p.x + 60) * px, p.y * px);
  CHECK(waits(^{ return (BOOL)(pilot.drags.count >= 4); }));
  SAME(pilot.drags, (@[ @(MKAnnotationViewDragStateStarting), @(MKAnnotationViewDragStateDragging), @(MKAnnotationViewDragStateEnding), @(MKAnnotationViewDragStateNone) ]));
  NEAR([map convertCoordinate:loose.coordinate toPointToView:map].x, 210, 2);
  [map removeFromSuperview];
}
