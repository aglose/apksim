// Where the phone is: --location "LAT,LON" or the command `location LAT LON [ALTITUDE]`, and `location none` for a
// phone that cannot tell. A manager that updates gets the place at once and again when a command moves the phone.
#import <CoreLocation/CoreLocation.h>
#import "ApxSystem_Private.h"
#include "UIKitCore_Private.h"

@interface CLVisit ()
+ (instancetype)_apxAt:(CLLocationCoordinate2D)c from:(NSDate *)arrival to:(NSDate *)departure;
@end

static NSString *const kService = @"location";  // answers: 1 while the app is used, 2 always, ApxPermissionThisTime
static NSHashTable<CLLocationManager *> *gManagers;
// Regions belong to the app, not to a manager: every manager's delegate hears of them. By identifier, and where the phone was last: in it or not.
static NSMutableDictionary<NSString *, CLCircularRegion *> *gRegions;
static NSMutableDictionary<NSString *, NSNumber *> *gInside;
static BOOL gAskedMore;  // the question about "always" comes once

static CLLocation *place(void) {
  const char *p = apx_param("location");
  double latitude, longitude, altitude = 0;
  if (!p) return nil;
  NSString *text = [@(p) stringByReplacingOccurrencesOfString:@"," withString:@" "];
  // XCUIDevice.location adds course, speed and accuracies to the ordinary simulated fix.
  double course, speed, horizontal, vertical, courseAccuracy, speedAccuracy;
  int fields = sscanf(text.UTF8String, "%lf %lf %lf xcui %lf %lf %lf %lf %lf %lf", &latitude, &longitude, &altitude,
                      &course, &speed, &horizontal, &vertical, &courseAccuracy, &speedAccuracy);
  if (fields < 2) return nil;
  CLLocationCoordinate2D c = {latitude, longitude};
  if (!CLLocationCoordinate2DIsValid(c)) return nil;
  if (fields == 9) {
    CLLocationSourceInformation *source = [[CLLocationSourceInformation alloc] initWithSoftwareSimulationState:YES andExternalAccessoryState:NO];
    return [[CLLocation alloc] initWithCoordinate:c altitude:altitude horizontalAccuracy:horizontal verticalAccuracy:vertical
                                          course:course courseAccuracy:courseAccuracy speed:speed speedAccuracy:speedAccuracy
                                       timestamp:[NSDate date] sourceInfo:source];
  }
  return [[CLLocation alloc] initWithCoordinate:c altitude:altitude horizontalAccuracy:5 verticalAccuracy:-1
                                      timestamp:[NSDate date]];
}
static CLAuthorizationStatus authorization(void) {
  switch (ApxPermission(kService)) {
    case -1: return kCLAuthorizationStatusDenied;
    case 1: case ApxPermissionThisTime: return kCLAuthorizationStatusAuthorizedWhenInUse;
    case 2: return kCLAuthorizationStatusAuthorizedAlways;
    default: return kCLAuthorizationStatusNotDetermined;
  }
}
static BOOL allowed(void) { return authorization() >= kCLAuthorizationStatusAuthorizedAlways; }
static NSError *failure(CLError code) { return [NSError errorWithDomain:kCLErrorDomain code:code userInfo:nil]; }

@implementation CLLocationManager {
  BOOL _updating, _significant, _once, _told, _missed;
  CLAuthorizationStatus _lastStatus;
  CLLocation *_last;
  BOOL _visits;
  CLVisit *_stay;
}
+ (void)_apxChanged:(BOOL)moved {
  for (CLLocationManager *m in gManagers.allObjects) {
    [m _apxTellAuthorization];
    if (moved) [m _apxDeliver:NO], [m _apxVisit];
  }
  [self _apxCrossed];
  // For UserNotifications, whose requests at a place begin to look with the permission, however that was given.
  [[NSNotificationCenter defaultCenter] postNotificationName:@"_ApxLocationChanged" object:nil];
}
+ (void)_apxCrossed {
  CLLocation *here = allowed() ? place() : nil;
  if (!here) return;
  for (CLCircularRegion *r in gRegions.allValues) {
    NSNumber *was = gInside[r.identifier];
    BOOL in = [r containsCoordinate:here.coordinate];
    gInside[r.identifier] = @(in);
    // Documented: only a crossing is told, and `requestStateForRegion:` says where the phone is to begin with.
    if (!was || was.boolValue == in || !(in ? r.notifyOnEntry : r.notifyOnExit)) continue;
    for (CLLocationManager *m in gManagers.allObjects) {
      id<CLLocationManagerDelegate> d = m.delegate;
      if (in && [d respondsToSelector:@selector(locationManager:didEnterRegion:)])
        [d locationManager:m didEnterRegion:r];
      if (!in && [d respondsToSelector:@selector(locationManager:didExitRegion:)])
        [d locationManager:m didExitRegion:r];
    }
  }
}
- (instancetype)init {
  if ((self = [super init])) {
    _distanceFilter = kCLDistanceFilterNone;
    _desiredAccuracy = kCLLocationAccuracyBest;
    _pausesLocationUpdatesAutomatically = YES;
    _activityType = CLActivityTypeOther;
    _headingFilter = 1;
    _headingOrientation = CLDeviceOrientationPortrait;
    _lastStatus = authorization();
    @synchronized([CLLocationManager class]) {
      if (!gManagers) {
        gManagers = [NSHashTable weakObjectsHashTable];
        ApxParameterObserve(@"location", ^{ [CLLocationManager _apxChanged:YES]; });
        ApxParameterObserve(@"permissions", ^{ [CLLocationManager _apxChanged:NO]; });
        // Documented: what an app was not told in the background it hears when it runs again.
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil
                                                      usingBlock:^(NSNotification *n) {
          for (CLLocationManager *m in gManagers.allObjects)
            if (m->_missed) [m _apxDeliverSoon];
        }];
      }
      [gManagers addObject:self];
    }
  }
  return self;
}
- (void)setDelegate:(id<CLLocationManagerDelegate>)delegate {
  _delegate = delegate;
  if (_told || !delegate) return;
  // Every manager tells its delegate once how things stand.
  _told = YES;
  __weak CLLocationManager *weak = self;
  ApxOnMain(^{ [weak _apxSendAuthorization]; });
}
- (void)_apxSendAuthorization {
  _lastStatus = authorization();
  id<CLLocationManagerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(locationManagerDidChangeAuthorization:)])
    [d locationManagerDidChangeAuthorization:self];
  else if ([d respondsToSelector:@selector(locationManager:didChangeAuthorizationStatus:)])
    [d locationManager:self didChangeAuthorizationStatus:_lastStatus];
}
- (void)_apxTellAuthorization {
  CLAuthorizationStatus before = _lastStatus;
  if (authorization() == before) return;
  BOOL wanted = _updating || _once || _significant;
  [self _apxSendAuthorization];
  if (!wanted) return;  // what the delegate has just started delivers by itself
  if (before != kCLAuthorizationStatusAuthorizedWhenInUse && before != kCLAuthorizationStatusAuthorizedAlways)
    [self _apxDeliver:YES];
  else if (!allowed()) [self _apxDeliver:YES];
}

// ---- Permission ----
+ (CLAuthorizationStatus)authorizationStatus { return authorization(); }
- (CLAuthorizationStatus)authorizationStatus { return authorization(); }
- (CLAccuracyAuthorization)accuracyAuthorization { return CLAccuracyAuthorizationFullAccuracy; }
- (BOOL)isAuthorizedForWidgetUpdates { return NO; }
- (NSString *)_apxUsage:(NSArray<NSString *> *)keys {
  for (NSString *key in keys) {
    if (ApxUsage(key).length) continue;
    // Unlike other services, this one only says so and does nothing.
    apx_log(
        [NSString
            stringWithFormat:@"This app has attempted to access privacy-sensitive data without a usage description. "
                             @"The app's Info.plist must contain an “%@” key with a string value explaining to the "
                             @"user how the app uses this "
                             @"data",
                             key]
            .UTF8String);
    return nil;
  }
  return ApxUsage(keys[0]);
}
- (void)_apxAskWithMessage:(NSString *)message {
  ApxPermissionAsk(kService, nil, [NSString stringWithFormat:@"Allow “%@” to use your location?", ApxAppName()],
                   message, @[ @"Allow Once", @"Allow While Using App", @"Don’t Allow" ],
                   @[ @(ApxPermissionThisTime), @1, @-1 ], ^(NSInteger answer) { [CLLocationManager _apxChanged:NO]; });
}
- (void)requestWhenInUseAuthorization {
  if (authorization() != kCLAuthorizationStatusNotDetermined) return;
  NSString *text = [self _apxUsage:@[ @"NSLocationWhenInUseUsageDescription" ]];
  if (text) [self _apxAskWithMessage:text];
}
- (void)requestAlwaysAuthorization {
  CLAuthorizationStatus now = authorization();
  if (now != kCLAuthorizationStatusNotDetermined && now != kCLAuthorizationStatusAuthorizedWhenInUse) return;
  NSString *text =
      [self _apxUsage:@[ @"NSLocationAlwaysAndWhenInUseUsageDescription", @"NSLocationWhenInUseUsageDescription" ]];
  if (!text) return;
  if (now == kCLAuthorizationStatusNotDetermined) {
    [self _apxAskWithMessage:text];
  } else if (ApxPermission(kService) != ApxPermissionThisTime && !gAskedMore) {
    gAskedMore = YES;
    ApxSystemAlert(
        [NSString stringWithFormat:@"Allow “%@” to also use your location even when you are not using the app?",
                                   ApxAppName()],
        text, @[ @"Keep Only While Using", @"Change to Always Allow" ], ^(NSInteger index) {
          if (index == 1) ApxPermissionSet(kService, 2);
          [CLLocationManager _apxChanged:NO];
        });
  }
}
- (void)requestTemporaryFullAccuracyAuthorizationWithPurposeKey:(NSString *)key
                                                     completion:(void (^)(NSError *))completion {
  if (completion) ApxOnMain(^{ completion(nil); });
}

// ---- Places ----
+ (BOOL)locationServicesEnabled { return YES; }
- (CLLocation *)location { return allowed() ? place() : nil; }
- (void)_apxDeliver:(BOOL)first {  // on the main thread
  if (!_updating && !_once && !_significant) return;
  if (authorization() == kCLAuthorizationStatusNotDetermined) return;  // waits for the answer
  _missed = ApxAppState() == UIApplicationStateBackground && !_allowsBackgroundLocationUpdates && !_significant;
  if (_missed) return;
  id<CLLocationManagerDelegate> d = _delegate;
  CLLocation *here = allowed() ? place() : nil;
  if (!here) {
    _once = NO;
    if ([d respondsToSelector:@selector(locationManager:didFailWithError:)])
      [d locationManager:self didFailWithError:failure(allowed() ? kCLErrorLocationUnknown : kCLErrorDenied)];
    return;
  }
  if (!first && !_once && _last && _distanceFilter > 0 && [here distanceFromLocation:_last] < _distanceFilter) return;
  CLLocation *before = _last;
  _once = NO;
  _last = here;
  if ([d respondsToSelector:@selector(locationManager:didUpdateLocations:)])
    [d locationManager:self didUpdateLocations:@[ here ]];
  else if ([d respondsToSelector:@selector(locationManager:didUpdateToLocation:fromLocation:)])
    [d locationManager:self didUpdateToLocation:here fromLocation:before];
}
- (void)_apxDeliverSoon {
  __weak CLLocationManager *weak = self;
  ApxOnMain(^{ [weak _apxDeliver:YES]; });
}
- (void)startUpdatingLocation {
  if (_updating) return;
  _updating = YES;
  [self _apxDeliverSoon];
}
- (void)stopUpdatingLocation { _updating = _once = NO; }
- (void)requestLocation {
  if (![_delegate respondsToSelector:@selector(locationManager:didUpdateLocations:)])
    [NSException raise:NSInternalInconsistencyException
                format:@"Delegate must respond to locationManager:didUpdateLocations:"];
  if (![_delegate respondsToSelector:@selector(locationManager:didFailWithError:)])
    [NSException raise:NSInternalInconsistencyException
                format:@"Delegate must respond to locationManager:didFailWithError:"];
  if (_once) return;
  _once = YES;
  [self _apxDeliverSoon];
}
- (void)setAllowsBackgroundLocationUpdates:(BOOL)allows {
  if (allows && ![[[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIBackgroundModes"] containsObject:@"location"])
    [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: !stayUp || "
     @"CLClientIsBackgroundable(internal->fClient) || _CFMZEnabled()"];
  _allowsBackgroundLocationUpdates = allows;
}
+ (BOOL)significantLocationChangeMonitoringAvailable { return YES; }
- (void)startMonitoringSignificantLocationChanges {
  _significant = YES;
  [self _apxDeliverSoon];
}
- (void)stopMonitoringSignificantLocationChanges { _significant = NO; }

// ---- Visits ----
- (void)startMonitoringVisits {
  if (_visits) return;
  _visits = YES;
  ApxOnMain(^{ [self _apxVisit]; });
}
- (void)stopMonitoringVisits { _visits = NO, _stay = nil; }
// The place at the start has been arrived at before anybody looked, for which the documentation gives distantPast.
- (void)_apxVisit {
  CLLocation *here = _visits && allowed() ? place() : nil;
  if (!here) return;
  id<CLLocationManagerDelegate> d = _delegate;
  BOOL tells = [d respondsToSelector:@selector(locationManager:didVisit:)];
  CLVisit *before = _stay;
  if (before && [here distanceFromLocation:[[CLLocation alloc] initWithLatitude:before.coordinate.latitude longitude:before.coordinate.longitude]] < 100) return;
  if (before && tells) [d locationManager:self didVisit:[CLVisit _apxAt:before.coordinate from:before.arrivalDate to:NSDate.date]];
  _stay = [CLVisit _apxAt:here.coordinate from:before ? NSDate.date : NSDate.distantPast to:NSDate.distantFuture];
  if (tells) [d locationManager:self didVisit:_stay];
}
// ---- Beacons: ranging fails, as is told where there is no Bluetooth ----
- (NSSet *)rangedBeaconConstraints { return NSSet.set; }
- (NSSet *)rangedRegions { return NSSet.set; }
- (void)startRangingBeaconsSatisfyingConstraint:(CLBeaconIdentityConstraint *)c {
  ApxOnMain(^{
    id<CLLocationManagerDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(locationManager:didFailRangingBeaconsForConstraint:error:)]) [d locationManager:self didFailRangingBeaconsForConstraint:c error:failure(kCLErrorRangingUnavailable)];
  });
}
- (void)stopRangingBeaconsSatisfyingConstraint:(CLBeaconIdentityConstraint *)c {}
- (void)startRangingBeaconsInRegion:(CLBeaconRegion *)r {
  ApxOnMain(^{
    id<CLLocationManagerDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(locationManager:rangingBeaconsDidFailForRegion:withError:)]) [d locationManager:self rangingBeaconsDidFailForRegion:r withError:failure(kCLErrorRangingUnavailable)];
  });
}
- (void)stopRangingBeaconsInRegion:(CLBeaconRegion *)r {}

// ---- What this phone does not have: a compass and beacons. Regions are watched while the app runs, and do not start it. ----
+ (BOOL)headingAvailable { return NO; }
- (CLHeading *)heading { return nil; }
- (void)startUpdatingHeading { apx_gap("CLLocationManager: the compass (headingAvailable is NO)"); }
- (void)stopUpdatingHeading {}
- (void)dismissHeadingCalibrationDisplay {}
+ (BOOL)isRangingAvailable { return NO; }
+ (BOOL)deferredLocationUpdatesAvailable { return NO; }
+ (BOOL)isMonitoringAvailableForClass:(Class)regionClass { return [regionClass isSubclassOfClass:[CLCircularRegion class]]; }
- (CLLocationDistance)maximumRegionMonitoringDistance { return 1000000; }  // UNDOCUMENTED: a phone says some such number
- (NSSet<CLRegion *> *)monitoredRegions { return [NSSet setWithArray:gRegions.allValues ?: @[]]; }
- (void)startMonitoringForRegion:(CLRegion *)region {
  BOOL circle = [region isKindOfClass:[CLCircularRegion class]];
  if (!circle) apx_gap("CLLocationManager: monitoring regions that are no circles (isMonitoringAvailableForClass: is NO)");
  CLRegion *r = [region copy];
  ApxOnMain(^{
    id<CLLocationManagerDelegate> d = self.delegate;
    CLAuthorizationStatus status = authorization();
    // Documented: an app can have twenty at once.
    BOOL full = !gRegions[r.identifier] && gRegions.count >= 20;
    if (!circle || !r.identifier || full || status == kCLAuthorizationStatusDenied) {
      if ([d respondsToSelector:@selector(locationManager:monitoringDidFailForRegion:withError:)])
        [d locationManager:self monitoringDidFailForRegion:r
                 withError:failure(circle && r.identifier && !full ? kCLErrorRegionMonitoringDenied : kCLErrorRegionMonitoringFailure)];
      return;
    }
    if (!gRegions) {
      gRegions = [NSMutableDictionary dictionary];
      gInside = [NSMutableDictionary dictionary];
    }
    gRegions[r.identifier] = (CLCircularRegion *)r;
    gInside[r.identifier] = nil;
    if ([d respondsToSelector:@selector(locationManager:didStartMonitoringForRegion:)])
      [d locationManager:self didStartMonitoringForRegion:r];
    [CLLocationManager _apxCrossed];
  });
}
- (void)stopMonitoringForRegion:(CLRegion *)region {
  NSString *name = region.identifier;
  ApxOnMain(^{
    if (!name) return;
    gRegions[name] = nil;
    gInside[name] = nil;
  });
}
- (void)requestStateForRegion:(CLRegion *)region {
  ApxOnMain(^{
    CLRegionState state = CLRegionStateUnknown;
    CLLocation *here = self.location;
    if (here && [region isKindOfClass:[CLCircularRegion class]])
      state =
          [(CLCircularRegion *)region containsCoordinate:here.coordinate] ? CLRegionStateInside : CLRegionStateOutside;
    if ([self.delegate respondsToSelector:@selector(locationManager:didDetermineState:forRegion:)])
      [self.delegate locationManager:self didDetermineState:state forRegion:region];
  });
}
@end

@implementation CLGeocoder {
  NSUInteger _asked, _cancelled;  // how many requests there were, and up to which of them they are cancelled
}
// The answer comes from the places that the command `map` gave (MapKit/Places.m).
- (void)_apxAnswer:(CLGeocodeCompletionHandler)done text:(NSString *)text near:(CLLocation *)near region:(CLRegion *)region {
  _geocoding = YES;
  NSUInteger mine = ++_asked;
  ApxOnMain(^{
    if (mine == self->_asked) self->_geocoding = NO;
    if (!done) return;
    if (mine <= self->_cancelled) return done(nil, failure(kCLErrorGeocodeCanceled));
    NSArray<CLPlacemark *> *found = ApxMapPlacemarks(text, near, region);
    if (!found) apx_gap("CLGeocoder (there is no geocoding service, and the request ends with kCLErrorNetwork; the command `map` gives places)");
    if (found.count) done(found, nil);
    else done(nil, failure(found ? kCLErrorGeocodeFoundNoResult : kCLErrorNetwork));
  });
}
- (void)cancelGeocode { _cancelled = _asked, _geocoding = NO; }
- (void)reverseGeocodeLocation:(CLLocation *)l completionHandler:(CLGeocodeCompletionHandler)done { [self _apxAnswer:done text:nil near:l region:nil]; }
- (void)reverseGeocodeLocation:(CLLocation *)l preferredLocale:(NSLocale *)locale completionHandler:(CLGeocodeCompletionHandler)done {
  [self _apxAnswer:done text:nil near:l region:nil];
}
- (void)geocodeAddressDictionary:(NSDictionary *)address completionHandler:(CLGeocodeCompletionHandler)done {
  NSMutableArray *parts = [NSMutableArray array];
  for (NSString *key in @[ @"Street", @"City", @"State", @"ZIP", @"Country" ]) if ([address[key] isKindOfClass:NSString.class]) [parts addObject:address[key]];
  [self _apxAnswer:done text:[parts componentsJoinedByString:@" "] near:nil region:nil];
}
- (void)geocodeAddressString:(NSString *)address completionHandler:(CLGeocodeCompletionHandler)done { [self _apxAnswer:done text:address near:nil region:nil]; }
- (void)geocodeAddressString:(NSString *)address inRegion:(CLRegion *)region completionHandler:(CLGeocodeCompletionHandler)done {
  [self _apxAnswer:done text:address near:nil region:region];
}
- (void)geocodeAddressString:(NSString *)address inRegion:(CLRegion *)region preferredLocale:(NSLocale *)locale completionHandler:(CLGeocodeCompletionHandler)done {
  [self _apxAnswer:done text:address near:nil region:region];
}
@end
