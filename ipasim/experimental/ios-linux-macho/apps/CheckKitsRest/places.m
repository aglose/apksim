// Conditions, visits, updates to a block, sessions; and the sensors, which check.py moves when the app asks for it.
#import "Check.h"
#import <CoreLocation/CoreLocation.h>
#import <CoreMotion/CoreMotion.h>
@interface Visitor : NSObject <CLLocationManagerDelegate> {
 @public
  NSMutableArray<CLVisit *> *visits;
  NSError *ranging;
}
@end
@implementation Visitor
- (void)locationManager:(CLLocationManager *)m didVisit:(CLVisit *)v { [visits addObject:v]; }
- (void)locationManager:(CLLocationManager *)m didFailRangingBeaconsForConstraint:(CLBeaconIdentityConstraint *)c error:(NSError *)e { ranging = e; }
@end
void places(void) {
  CLLocationManager *m = [CLLocationManager new];
  Visitor *v = [Visitor new];
  v->visits = [NSMutableArray array];
  m.delegate = v;
  CLServiceSession *session = [CLServiceSession sessionRequiringAuthorization:CLServiceSessionAuthorizationRequirementWhenInUse];
  [m startMonitoringVisits];
  __block NSMutableArray<CLUpdate *> *updates = [NSMutableArray array];
  CLLocationUpdater *u = [CLLocationUpdater liveUpdaterWithQueue:dispatch_get_main_queue() handler:^(CLUpdate *x) { [updates addObject:x]; }];
  [u resume];
  __block CLMonitor *monitor;
  NSMutableArray<CLMonitoringEvent *> *events = [NSMutableArray array];
  [CLMonitor requestMonitorWithConfiguration:[CLMonitorConfiguration configWithMonitorName:@"Work" queue:dispatch_get_main_queue() eventHandler:^(CLMonitor *x, CLMonitoringEvent *e) { [events addObject:e]; }]
                                  completion:^(CLMonitor *x) { monitor = x; }];
  NEED(waits(^{ return (BOOL)(monitor && v->visits.count == 1 && updates.count == 1); }));
  SAME(v->visits.firstObject.departureDate, NSDate.distantFuture);
  NEAR(updates.firstObject.location.coordinate.latitude, 52.5, 1e-6);
  [monitor addConditionForMonitoring:[[CLCircularGeographicCondition alloc] initWithCenter:CLLocationCoordinate2DMake(52.5, 13.4) radius:200] identifier:@"desk"];
  NEED(waits(^{ return (BOOL)(events.count == 1); }) && events[0].state == CLMonitoringStateSatisfied);
  [monitor addConditionForMonitoring:[[CLBeaconIdentityCondition alloc] initWithUUID:NSUUID.UUID] identifier:@"door"];
  NEED(waits(^{ return (BOOL)(events.count == 2); }) && events[1].conditionUnsupported);
  NSLog(@"PLEASE location 52.6 13.4");
  NEED(waits(^{ return (BOOL)(events.count == 3 && v->visits.count == 3 && updates.count >= 2); }) && events[2].state == CLMonitoringStateUnsatisfied);
  CHECK([v->visits[1].departureDate timeIntervalSinceNow] > -5 && v->visits[2].coordinate.latitude == 52.6);
  CHECK([monitor monitoringRecordForIdentifier:@"desk"].lastEvent.state == CLMonitoringStateUnsatisfied);
  [u invalidate], [m stopMonitoringVisits], [session invalidate];
  CLBeaconIdentityConstraint *c = [[CLBeaconIdentityConstraint alloc] initWithUUID:NSUUID.UUID major:3 minor:4];
  [m startRangingBeaconsSatisfyingConstraint:c];
  NEED(waits(^{ return (BOOL)(v->ranging != nil); }) && v->ranging.code == kCLErrorRangingUnavailable);
  CLBeaconRegion *r = [[CLBeaconRegion alloc] initWithBeaconIdentityConstraint:c identifier:@"b"];
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:r requiringSecureCoding:YES error:nil];
  CLBeaconRegion *again = [NSKeyedUnarchiver unarchivedObjectOfClass:CLBeaconRegion.class fromData:d error:nil];
  CHECK([again.beaconIdentityConstraint isEqual:c] && [again.identifier isEqual:@"b"] && again.minor.intValue == 4);
}
void sensors(void) {
  CMMotionManager *m = [CMMotionManager new];
  CHECK(m.deviceMotionAvailable && m.accelerometerAvailable && !m.magnetometerAvailable);
  m.deviceMotionUpdateInterval = .02;
  __block CMDeviceMotion *last;
  __block int count = 0;
  [m startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *d, NSError *e) { last = d, count++; }];
  NEED(waits(^{ return (BOOL)(count > 5); }) && m.deviceMotionActive);
  NEAR(last.gravity.z, -1, 1e-6);
  CMAttitude *flat = last.attitude;
  NSLog(@"PLEASE motion tilt 0 90 0");
  NEED(waits(^{ return (BOOL)(last.gravity.y < -.99); }));  // upright: its lower edge is down
  NEAR(last.gravity.z, 0, 1e-6);
  NSLog(@"PLEASE motion tilt 20 30 40");
  NEED(waits(^{ return (BOOL)(last.attitude.yaw > .5); }));
  NEAR(last.attitude.roll * 180 / M_PI, 20, 1e-6);
  NEAR(last.attitude.pitch * 180 / M_PI, 30, 1e-6);
  NEAR(last.attitude.yaw * 180 / M_PI, 40, 1e-6);
  CMAttitude *by = [last.attitude copy];
  [by multiplyByInverseOfAttitude:last.attitude];
  NEAR(by.quaternion.w, 1, 1e-9);
  [by multiplyByInverseOfAttitude:flat];
  NEAR(by.yaw, 0, 1e-9);
  [m stopDeviceMotionUpdates];

  CMPedometer *p = [CMPedometer new];
  __block NSInteger steps = -1;
  [p startPedometerUpdatesFromDate:[NSDate dateWithTimeIntervalSinceNow:-60] withHandler:^(CMPedometerData *d, NSError *e) { steps = d.numberOfSteps.integerValue; }];
  CMAltimeter *a = [CMAltimeter new];
  __block double climbed = -1, sea = 0;
  [a startRelativeAltitudeUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMAltitudeData *d, NSError *e) { climbed = d.relativeAltitude.doubleValue; }];
  [a startAbsoluteAltitudeUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMAbsoluteAltitudeData *d, NSError *e) { sea = d.altitude; }];
  __block CMMotionActivity *does;
  CMMotionActivityManager *w = [CMMotionActivityManager new];
  [w startActivityUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMMotionActivity *x) { does = x; }];
  NEED(waits(^{ return (BOOL)(does.stationary && climbed == 0 && sea == 30); }));
  NSLog(@"PLEASE motion steps 120");
  NSLog(@"PLEASE motion altitude 34.5");
  NSLog(@"PLEASE motion activity walking");
  NEED(waits(^{ return (BOOL)(steps == 120 && climbed == 4.5 && does.walking); }));
  CHECK(![CMSensorRecorder isAccelerometerRecordingAvailable] && ![CMHeadphoneMotionManager new].deviceMotionAvailable);
}
