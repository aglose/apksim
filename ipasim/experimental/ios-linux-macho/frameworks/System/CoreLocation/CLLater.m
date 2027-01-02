// What came to Core Location after its delegate: conditions and their monitor, updates to a block, sessions, visits and the values of beacons.
// All of them look at a manager of their own, and hear of changes as UserNotifications does.
#import <CoreLocation/CoreLocation.h>
#import "ApxSystem_Private.h"

@implementation CLVisit
+ (instancetype)_apxAt:(CLLocationCoordinate2D)c from:(NSDate *)arrival to:(NSDate *)departure {
  CLVisit *v = [self new];
  v->_coordinate = c, v->_arrivalDate = arrival, v->_departureDate = departure, v->_horizontalAccuracy = 5;
  return v;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeDouble:_coordinate.latitude forKey:@"lat"], [c encodeDouble:_coordinate.longitude forKey:@"lon"];
  [c encodeObject:_arrivalDate forKey:@"arrival"], [c encodeObject:_departureDate forKey:@"departure"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [CLVisit _apxAt:CLLocationCoordinate2DMake([c decodeDoubleForKey:@"lat"], [c decodeDoubleForKey:@"lon"]) from:[c decodeObjectOfClass:NSDate.class forKey:@"arrival"]
                      to:[c decodeObjectOfClass:NSDate.class forKey:@"departure"]];
}
- (id)copyWithZone:(NSZone *)z { return self; }
@end

// ---- Conditions ----
@implementation CLCondition
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (instancetype)initWithCoder:(NSCoder *)c { return [super init]; }
- (id)copyWithZone:(NSZone *)z { return self; }
@end
@implementation CLCircularGeographicCondition
- (instancetype)initWithCenter:(CLLocationCoordinate2D)center radius:(CLLocationDistance)radius {
  if ((self = [super init])) _center = center, _radius = radius;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeDouble:_center.latitude forKey:@"lat"], [c encodeDouble:_center.longitude forKey:@"lon"], [c encodeDouble:_radius forKey:@"radius"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithCenter:CLLocationCoordinate2DMake([c decodeDoubleForKey:@"lat"], [c decodeDoubleForKey:@"lon"]) radius:[c decodeDoubleForKey:@"radius"]];
}
- (BOOL)isEqual:(id)o {
  CLCircularGeographicCondition *c = o;
  return [o isKindOfClass:CLCircularGeographicCondition.class] && c.radius == _radius && c.center.latitude == _center.latitude && c.center.longitude == _center.longitude;
}
- (NSUInteger)hash { return (NSUInteger)(fabs(_center.latitude) * 1e5); }
@end
@implementation CLBeaconIdentityCondition
- (instancetype)_apxInit:(NSUUID *)uuid major:(NSNumber *)major minor:(NSNumber *)minor __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _UUID = [uuid copy], _major = major, _minor = minor;
  return self;
}
- (instancetype)initWithUUID:(NSUUID *)uuid { return [self _apxInit:uuid major:nil minor:nil]; }
- (instancetype)initWithUUID:(NSUUID *)uuid major:(CLBeaconMajorValue)major { return [self _apxInit:uuid major:@(major) minor:nil]; }
- (instancetype)initWithUUID:(NSUUID *)uuid major:(CLBeaconMajorValue)major minor:(CLBeaconMinorValue)minor { return [self _apxInit:uuid major:@(major) minor:@(minor)]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_UUID forKey:@"uuid"], [c encodeObject:_major forKey:@"major"], [c encodeObject:_minor forKey:@"minor"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self _apxInit:[c decodeObjectOfClass:NSUUID.class forKey:@"uuid"] major:[c decodeObjectOfClass:NSNumber.class forKey:@"major"] minor:[c decodeObjectOfClass:NSNumber.class forKey:@"minor"]];
}
static BOOL same(id a, id b) { return a == b || [a isEqual:b]; }
- (BOOL)isEqual:(id)o {
  CLBeaconIdentityCondition *c = o;
  return [o isKindOfClass:CLBeaconIdentityCondition.class] && same(c.UUID, _UUID) && same(c.major, _major) && same(c.minor, _minor);
}
- (NSUInteger)hash { return _UUID.hash; }
@end
@implementation CLBeaconIdentityConstraint
@end
@implementation CLBeacon
- (NSUUID *)proximityUUID { return _UUID; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_UUID forKey:@"uuid"], [c encodeObject:_major forKey:@"major"], [c encodeObject:_minor forKey:@"minor"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init]))
    _UUID = [c decodeObjectOfClass:NSUUID.class forKey:@"uuid"], _major = [c decodeObjectOfClass:NSNumber.class forKey:@"major"], _minor = [c decodeObjectOfClass:NSNumber.class forKey:@"minor"];
  return self;
}
- (id)copyWithZone:(NSZone *)z { return self; }
@end
@implementation CLBeaconRegion
- (instancetype)initWithBeaconIdentityConstraint:(CLBeaconIdentityConstraint *)c identifier:(NSString *)identifier {
  if ((self = [super init])) {
    [self setValue:[identifier copy] forKey:@"identifier"];
    _beaconIdentityConstraint = c;
  }
  return self;
}
- (instancetype)initWithUUID:(NSUUID *)u identifier:(NSString *)i { return [self initWithBeaconIdentityConstraint:[[CLBeaconIdentityConstraint alloc] initWithUUID:u] identifier:i]; }
- (instancetype)initWithUUID:(NSUUID *)u major:(CLBeaconMajorValue)a identifier:(NSString *)i { return [self initWithBeaconIdentityConstraint:[[CLBeaconIdentityConstraint alloc] initWithUUID:u major:a] identifier:i]; }
- (instancetype)initWithUUID:(NSUUID *)u major:(CLBeaconMajorValue)a minor:(CLBeaconMinorValue)b identifier:(NSString *)i {
  return [self initWithBeaconIdentityConstraint:[[CLBeaconIdentityConstraint alloc] initWithUUID:u major:a minor:b] identifier:i];
}
- (instancetype)initWithProximityUUID:(NSUUID *)u identifier:(NSString *)i { return [self initWithUUID:u identifier:i]; }
- (instancetype)initWithProximityUUID:(NSUUID *)u major:(CLBeaconMajorValue)a identifier:(NSString *)i { return [self initWithUUID:u major:a identifier:i]; }
- (instancetype)initWithProximityUUID:(NSUUID *)u major:(CLBeaconMajorValue)a minor:(CLBeaconMinorValue)b identifier:(NSString *)i { return [self initWithUUID:u major:a minor:b identifier:i]; }
- (NSUUID *)UUID { return _beaconIdentityConstraint.UUID; }
- (NSUUID *)proximityUUID { return self.UUID; }
- (NSNumber *)major { return _beaconIdentityConstraint.major; }
- (NSNumber *)minor { return _beaconIdentityConstraint.minor; }
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeObject:_beaconIdentityConstraint forKey:@"constraint"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _beaconIdentityConstraint = [c decodeObjectOfClass:CLBeaconIdentityConstraint.class forKey:@"constraint"];
  return self;
}
- (id)copyWithZone:(NSZone *)z {
  CLBeaconRegion *r = [super copyWithZone:z];
  r->_beaconIdentityConstraint = _beaconIdentityConstraint, r->_notifyEntryStateOnDisplay = _notifyEntryStateOnDisplay;
  return r;
}
@end

// ---- Who hears of changes ----
@interface ApxPlaceWatch : NSObject
@property (nonatomic, readonly) CLLocationManager *manager;
- (instancetype)initWithChange:(void (^)(void))change;
- (void)end;
@end
@implementation ApxPlaceWatch {
  id _token;
}
- (instancetype)initWithChange:(void (^)(void))change {
  if ((self = [super init])) {
    _manager = [CLLocationManager new];
    _token = [NSNotificationCenter.defaultCenter addObserverForName:@"_ApxLocationChanged" object:nil queue:nil usingBlock:^(NSNotification *n) { change(); }];
  }
  return self;
}
- (void)end {
  if (_token) [NSNotificationCenter.defaultCenter removeObserver:_token];
  _token = nil;
}
- (void)dealloc { [self end]; }
- (BOOL)denied { return _manager.authorizationStatus == kCLAuthorizationStatusDenied; }
- (BOOL)asked { return _manager.authorizationStatus != kCLAuthorizationStatusNotDetermined; }
@end
static NSInteger gSessions[3];  // that wait for an answer or have one, by what they need
static BOOL ask(CLLocationManager *m) {
  if (m.authorizationStatus != kCLAuthorizationStatusNotDetermined) return NO;
  [m requestWhenInUseAuthorization];
  return YES;
}

// ---- Updates ----
@implementation CLUpdate
- (BOOL)stationary { return _isStationary; }
+ (instancetype)_apxFrom:(ApxPlaceWatch *)w {
  CLUpdate *u = [self new];
  u->_location = w.manager.location;
  u->_authorizationDenied = w.denied;
  u->_authorizationRequestInProgress = !w.asked && gSessions[1] + gSessions[2] > 0;
  u->_serviceSessionRequired = !w.asked && !u->_authorizationRequestInProgress;
  u->_locationUnavailable = !u->_location && w.asked && !w.denied;
  u->_isStationary = u->_location != nil;  // it stands until somebody moves it
  return u;
}
@end
@implementation CLLocationUpdater {
  ApxPlaceWatch *_watch;
  dispatch_queue_t _queue;
  void (^_handler)(CLUpdate *);
  BOOL _runs;
}
+ (instancetype)liveUpdaterWithQueue:(dispatch_queue_t)q handler:(void (^)(CLUpdate *))h { return [self liveUpdaterWithConfiguration:CLLiveUpdateConfigurationDefault queue:q handler:h]; }
+ (instancetype)liveUpdaterWithConfiguration:(CLLiveUpdateConfiguration)c queue:(dispatch_queue_t)q handler:(void (^)(CLUpdate *))h {
  if (!q || !h) return nil;
  CLLocationUpdater *u = [self new];
  u->_queue = q, u->_handler = [h copy];
  return u;
}
- (void)_apxTell {
  CLUpdate *update = [CLUpdate _apxFrom:_watch];
  void (^handler)(CLUpdate *) = _handler;
  if (_runs && handler) dispatch_async(_queue, ^{ handler(update); });
}
- (void)resume {
  __weak CLLocationUpdater *weak = self;
  ApxOnMain(^{
    CLLocationUpdater *me = weak;
    if (!me || me->_runs || !me->_handler) return;
    me->_runs = YES;
    me->_watch = [[ApxPlaceWatch alloc] initWithChange:^{ [weak _apxTell]; }];
    [me _apxTell];
  });
}
- (void)pause { ApxOnMain(^{ self->_runs = NO, self->_watch = nil; }); }
- (void)invalidate { ApxOnMain(^{ self->_runs = NO, self->_watch = nil, self->_handler = nil; }); }
@end

// ---- Monitors ----
@implementation CLMonitoringEvent
+ (instancetype)_apxOf:(NSString *)identifier state:(CLMonitoringState)state {
  CLMonitoringEvent *e = [self new];
  e->_identifier = [identifier copy], e->_state = state, e->_date = NSDate.date;
  return e;
}
- (void)_apxDenied:(BOOL)denied unsupported:(BOOL)unsupported full:(BOOL)full { _authorizationDenied = denied, _conditionUnsupported = unsupported, _conditionLimitExceeded = full; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_identifier forKey:@"identifier"], [c encodeInteger:(NSInteger)_state forKey:@"state"], [c encodeObject:_date forKey:@"date"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _identifier = [c decodeObjectOfClass:NSString.class forKey:@"identifier"], _date = [c decodeObjectOfClass:NSDate.class forKey:@"date"];
    _state = (CLMonitoringState)MAX(0, MIN([c decodeIntegerForKey:@"state"], 3));
  }
  return self;
}
@end
@implementation CLMonitoringRecord
+ (instancetype)_apxOf:(CLCondition *)c event:(CLMonitoringEvent *)e {
  CLMonitoringRecord *r = [self new];
  r->_condition = c, r->_lastEvent = e;
  return r;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_condition forKey:@"condition"], [c encodeObject:_lastEvent forKey:@"event"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _condition = [c decodeObjectOfClass:CLCondition.class forKey:@"condition"], _lastEvent = [c decodeObjectOfClass:CLMonitoringEvent.class forKey:@"event"];
    if (!_condition || !_lastEvent) return nil;
  }
  return self;
}
@end
@implementation CLMonitorConfiguration
+ (CLMonitorConfiguration *)configWithMonitorName:(NSString *)name queue:(dispatch_queue_t)queue eventHandler:(void (^)(CLMonitor *, CLMonitoringEvent *))handler {
  CLMonitorConfiguration *c = [self new];
  c->_name = [name copy], c->_queue = queue, c->_eventHandler = [handler copy];
  return c;
}
@end
@implementation CLMonitor {
  CLMonitorConfiguration *_config;
  NSMutableDictionary<NSString *, CLMonitoringRecord *> *_records;  // under @synchronized
  ApxPlaceWatch *_watch;
}
+ (void)requestMonitorWithConfiguration:(CLMonitorConfiguration *)config completion:(void (^)(CLMonitor *))completion {
  ApxOnMain(^{
    CLMonitor *m = [self new];
    m->_config = config, m->_name = config.name ?: @"";
    NSData *kept = ApxStoreRead([m _apxFile]);
    NSSet *classes = [NSSet setWithObjects:NSDictionary.class, NSString.class, CLMonitoringRecord.class, nil];
    NSDictionary *d = [kept isKindOfClass:NSData.class] ? [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:kept error:NULL] : nil;
    m->_records = [NSMutableDictionary dictionary];
    if ([d isKindOfClass:NSDictionary.class])
      [d enumerateKeysAndObjectsUsingBlock:^(id k, id r, BOOL *stop) { if ([k isKindOfClass:NSString.class] && [r isKindOfClass:CLMonitoringRecord.class]) m->_records[k] = r; }];
    __weak CLMonitor *weak = m;
    m->_watch = [[ApxPlaceWatch alloc] initWithChange:^{ [weak _apxLook]; }];
    dispatch_async(config.queue ?: dispatch_get_main_queue(), ^{ completion(m); });
    ApxOnMain(^{ [weak _apxLook]; });
  });
}
- (NSString *)_apxFile { return [@"monitor-" stringByAppendingString:[[_name dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]]; }
- (void)_apxKeep {
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:[_records copy] requiringSecureCoding:YES error:NULL];
  NSString *file = [self _apxFile];
  if (![file containsString:@"/"] && file.length < 200) ApxStoreWrite(file, _records.count ? d : nil);
}
- (NSArray *)monitoredIdentifiers { @synchronized(self) { return _records.allKeys; } }
- (void)addConditionForMonitoring:(CLCondition *)c identifier:(NSString *)i { [self addConditionForMonitoring:c identifier:i assumedState:CLMonitoringStateUnknown]; }
- (void)addConditionForMonitoring:(CLCondition *)c identifier:(NSString *)i assumedState:(CLMonitoringState)state {
  if (!c || !i) return;
  i = [i copy];
  @synchronized(self) {
    BOOL full = !_records[i] && _records.count >= 20, circle = [c isKindOfClass:CLCircularGeographicCondition.class];  // as many as regions
    if (full || !circle) {
      CLMonitoringEvent *e = [CLMonitoringEvent _apxOf:i state:CLMonitoringStateUnmonitored];
      [e _apxDenied:NO unsupported:!circle full:full];
      if (!full) _records[i] = [CLMonitoringRecord _apxOf:c event:e];
      [self _apxTell:e];
      return;
    }
    _records[i] = [CLMonitoringRecord _apxOf:c event:[CLMonitoringEvent _apxOf:i state:state]];
    [self _apxKeep];
  }
  __weak CLMonitor *weak = self;
  ApxOnMain(^{ [weak _apxLook]; });
}
- (void)removeConditionFromMonitoringWithIdentifier:(NSString *)i {
  @synchronized(self) {
    if (!i || !_records[i]) return;
    _records[i] = nil;
    [self _apxKeep];
  }
}
- (CLMonitoringRecord *)monitoringRecordForIdentifier:(NSString *)i { @synchronized(self) { return i ? _records[i] : nil; } }
- (void)_apxTell:(CLMonitoringEvent *)e {
  void (^handler)(CLMonitor *, CLMonitoringEvent *) = _config.eventHandler;
  if (handler) dispatch_async(_config.queue ?: dispatch_get_main_queue(), ^{ handler(self, e); });
}
- (void)_apxLook {  // an event for every state that is not what it was
  CLLocation *here = _watch.manager.location;
  @synchronized(self) {
    BOOL changed = NO;
    for (NSString *i in _records.allKeys) {
      CLCircularGeographicCondition *c = (id)_records[i].condition;
      if (![c isKindOfClass:CLCircularGeographicCondition.class]) continue;
      CLLocation *middle = [[CLLocation alloc] initWithLatitude:c.center.latitude longitude:c.center.longitude];
      CLMonitoringState now = !here ? CLMonitoringStateUnknown : [here distanceFromLocation:middle] <= c.radius ? CLMonitoringStateSatisfied : CLMonitoringStateUnsatisfied;
      if (now == _records[i].lastEvent.state) continue;
      CLMonitoringEvent *e = [CLMonitoringEvent _apxOf:i state:now];
      [e _apxDenied:_watch.denied unsupported:NO full:NO];
      _records[i] = [CLMonitoringRecord _apxOf:c event:e];
      changed = YES;
      [self _apxTell:e];
    }
    if (changed) [self _apxKeep];
  }
}
@end

// ---- Sessions ----
@implementation CLBackgroundActivitySessionDiagnostic {
 @package
  BOOL _authorizationDenied, _serviceSessionRequired;
}
@end
@implementation CLBackgroundActivitySession {
  ApxPlaceWatch *_watch;
  dispatch_queue_t _queue;
  void (^_handler)(CLBackgroundActivitySessionDiagnostic *);
}
+ (instancetype)backgroundActivitySession { return [self backgroundActivitySessionWithQueue:nil handler:nil]; }
+ (instancetype)backgroundActivitySessionWithQueue:(dispatch_queue_t)q handler:(void (^)(CLBackgroundActivitySessionDiagnostic *))h {
  CLBackgroundActivitySession *s = [self new];
  s->_queue = q ?: dispatch_get_main_queue(), s->_handler = [h copy];
  __weak CLBackgroundActivitySession *weak = s;
  ApxOnMain(^{
    CLBackgroundActivitySession *me = weak;
    if (!me || !me->_handler) return;
    me->_watch = [[ApxPlaceWatch alloc] initWithChange:^{ [weak _apxTell]; }];
    [me _apxTell];
  });
  return s;
}
- (void)_apxTell {
  CLBackgroundActivitySessionDiagnostic *d = [CLBackgroundActivitySessionDiagnostic new];
  d->_authorizationDenied = _watch.denied, d->_serviceSessionRequired = !_watch.asked;
  void (^handler)(CLBackgroundActivitySessionDiagnostic *) = _handler;
  if (handler) dispatch_async(_queue, ^{ handler(d); });
}
- (void)invalidate { ApxOnMain(^{ self->_watch = nil, self->_handler = nil; }); }
@end
@implementation CLServiceSessionDiagnostic {
 @package
  BOOL _authorizationDenied, _authorizationRequestInProgress, _alwaysAuthorizationDenied;
}
@end
@implementation CLServiceSession {
  ApxPlaceWatch *_watch;
  dispatch_queue_t _queue;
  void (^_handler)(CLServiceSessionDiagnostic *);
  NSInteger _needs;
  BOOL _over;
}
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)r { return [self sessionRequiringAuthorization:r queue:nil handler:nil]; }
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)r fullAccuracyPurposeKey:(NSString *)k { return [self sessionRequiringAuthorization:r]; }
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)r fullAccuracyPurposeKey:(NSString *)k queue:(dispatch_queue_t)q
                                            handler:(void (^)(CLServiceSessionDiagnostic *))h {
  return [self sessionRequiringAuthorization:r queue:q handler:h];  // locations are always exact here
}
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)r queue:(dispatch_queue_t)q handler:(void (^)(CLServiceSessionDiagnostic *))h {
  CLServiceSession *s = [self new];
  s->_queue = q ?: dispatch_get_main_queue(), s->_handler = [h copy], s->_needs = MAX(0, MIN((NSInteger)r, 2));
  gSessions[s->_needs]++;
  __weak CLServiceSession *weak = s;
  ApxOnMain(^{
    CLServiceSession *me = weak;
    if (!me || me->_over) return;
    me->_watch = [[ApxPlaceWatch alloc] initWithChange:^{ [weak _apxTell]; }];
    [me _apxTell];
    if (me->_needs == CLServiceSessionAuthorizationRequirementAlways) [me->_watch.manager requestAlwaysAuthorization];
    else if (me->_needs) ask(me->_watch.manager);
  });
  return s;
}
- (void)_apxTell {
  CLServiceSessionDiagnostic *d = [CLServiceSessionDiagnostic new];
  CLAuthorizationStatus now = _watch.manager.authorizationStatus;
  d->_authorizationDenied = _watch.denied, d->_authorizationRequestInProgress = !_watch.asked && _needs;
  d->_alwaysAuthorizationDenied = _needs == 2 && _watch.asked && now != kCLAuthorizationStatusAuthorizedAlways;
  void (^handler)(CLServiceSessionDiagnostic *) = _handler;
  if (handler) dispatch_async(_queue, ^{ handler(d); });
}
- (void)_apxEnd {
  if (!_over) gSessions[_needs]--;
  _over = YES, _watch = nil, _handler = nil;
}
- (void)invalidate { ApxOnMain(^{ [self _apxEnd]; }); }
- (void)dealloc { [self _apxEnd]; }
@end
