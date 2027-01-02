// The sensors. A phone here has none until `--motion` or the command `motion` says what they tell:
//   motion on | none            a phone that lies still on a table; one without sensors
//   motion tilt ROLL PITCH YAW  its attitude, in degrees
//   motion shake X Y Z          what the user adds to gravity, in g
//   motion steps N              so many more steps
//   motion altitude METRES      above the sea
//   motion activity NAME        stationary, walking, running, cycling, automotive or unknown
//   motion headphones on | off  headphones that tell how the head is held, which is `tilt`'s too, or none at the moment
#import <CoreMotion/CoreMotion.h>
#import "ApxSystem_Private.h"

NSErrorDomain const CMErrorDomain = @"CMErrorDomain";
static NSString *const kChanged = @"_ApxMotionChanged";  // object: the word of the command
static NSString *const kService = @"motion";
static void gap(void) { apx_gap("CoreMotion (this phone has no sensors: nothing is available and no updates come)"); }
static NSError *failure(NSInteger code) { return [NSError errorWithDomain:CMErrorDomain code:code userInfo:nil]; }

// ---- What the sensors tell ----
typedef struct { NSTimeInterval when; long steps; } Walk;
static struct {
  BOOL on;
  double roll, pitch, yaw, altitude;
  CMAcceleration user;
  char activity[16];
  NSTimeInterval since;  // of the activity
  int walks;
  Walk walk[512];  // the last ones
  int ears;        // 0: this phone knows nothing of such headphones; 1 they are there, 2 they are not
} g;
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;

static BOOL isActivity(const char *name) {
  static const char *const all[] = {"stationary", "walking", "running", "cycling", "automotive", "unknown"};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) if (!strcmp(name, all[i])) return YES;
  return NO;
}
static BOOL apply(NSString *command) {
  char word[16] = "", name[16] = "", more[2];
  double v[3] = {0, 0, 0};
  const char *text = command.UTF8String;
  int n = text && sscanf(text, "%15s", word) == 1 ? sscanf(text, "%*s %lf %lf %lf", &v[0], &v[1], &v[2]) : -2;
  BOOL fine = YES;
  for (int i = 0; i < 3; i++) fine = fine && fabs(v[i]) < 1e6;
  if (!fine) return NO;
  os_unfair_lock_lock(&gLock);
  BOOL on = YES;
  if (!strcmp(word, "none")) on = NO, g.on = NO;
  else if (!strcmp(word, "on")) {}
  else if (!strcmp(word, "tilt") && n == 3) g.roll = v[0] * M_PI / 180, g.pitch = v[1] * M_PI / 180, g.yaw = v[2] * M_PI / 180;
  else if (!strcmp(word, "shake") && n == 3) g.user = (CMAcceleration){v[0], v[1], v[2]};
  else if (!strcmp(word, "altitude") && n == 1) g.altitude = v[0];
  else if (!strcmp(word, "steps") && n == 1 && v[0] >= 1) {
    if (g.walks == 512) memmove(g.walk, g.walk + 1, sizeof(Walk) * (size_t)--g.walks);
    g.walk[g.walks++] = (Walk){NSDate.date.timeIntervalSinceReferenceDate, (long)v[0]};
  } else if (!strcmp(word, "activity") && sscanf(text, "%*s %15s %1s", name, more) == 1 && isActivity(name)) {
    strlcpy(g.activity, name, sizeof g.activity), g.since = NSDate.date.timeIntervalSinceReferenceDate;
  } else if (!strcmp(word, "headphones") && sscanf(text, "%*s %15s %1s", name, more) == 1 && (!strcmp(name, "on") || !strcmp(name, "off"))) {
    g.ears = !strcmp(name, "on") ? 1 : 2, on = NO;
  } else fine = NO;
  if (fine && on) g.on = YES;
  os_unfair_lock_unlock(&gLock);
  NSString *what = @(word);
  if (fine) ApxOnMain(^{ [NSNotificationCenter.defaultCenter postNotificationName:kChanged object:what]; });
  return fine;
}
static void begin(void) {  // what --motion says, once
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *p = apx_param("motion");
    if (p) for (NSString *c in [@(p) componentsSeparatedByString:@";"]) if (!apply(c)) apx_log("--motion: this is not known");
  });
}
char *ApxMotionCommand(const char *arguments) {
  begin();
  return strdup(apply(@(arguments ?: "")) ? "ok" : "error: motion on|none|tilt ROLL PITCH YAW|shake X Y Z|steps N|altitude METRES|activity NAME|headphones on|off");
}
static BOOL has(void) {
  begin();
  os_unfair_lock_lock(&gLock);
  BOOL on = g.on;
  os_unfair_lock_unlock(&gLock);
  return on;
}
static int ears(void) {
  begin();
  os_unfair_lock_lock(&gLock);
  int e = g.ears;
  os_unfair_lock_unlock(&gLock);
  return e;
}
static NSTimeInterval uptime(void) { return NSProcessInfo.processInfo.systemUptime; }

// ---- Permission: for steps, activities and heights, not for the sensors themselves ----
static CMAuthorizationStatus status(void) {
  NSInteger p = ApxPermission(kService);
  return p < 0 ? CMAuthorizationStatusDenied : p ? CMAuthorizationStatusAuthorized : CMAuthorizationStatusNotDetermined;
}
static void asked(BOOL there, void (^then)(NSError *)) {  // on the main thread
  if (!there) {
    gap();
    ApxOnMain(^{ then(failure(CMErrorNotAvailable)); });
    return;
  }
  ApxOnMain(^{
    ApxPermissionAskSimple(kService, @"NSMotionUsageDescription", @"Access Your Motion & Fitness Activity", ^(NSInteger a) { then(a > 0 ? nil : failure(CMErrorMotionActivityNotAuthorized)); });
  });
}

static void allowed(void (^then)(NSError *)) { asked(has(), then); }
// The same for updates that go on: the answer about the permission comes later, and what was stopped or started again by then does not begin.
// `turn` counts the starts and stops, and `owner` has it.
static void begins(id owner, _Atomic int *turn, void (^then)(NSError *)) {
  int mine = ++*turn;
  allowed(^(NSError *e) { if (owner && mine == *turn) then(e); });
}

// ---- Values ----
@implementation CMLogItem {
 @package
  NSTimeInterval _timestamp;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeDouble:_timestamp forKey:@"timestamp"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _timestamp = [c decodeDoubleForKey:@"timestamp"];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
#define VALUE(Class, type, name)                                                                                                          \
  @implementation Class {                                                                                                                 \
    @package type _##name;                                                                                                                \
  }                                                                                                                                       \
  -(void)encodeWithCoder : (NSCoder *)c { [super encodeWithCoder:c], [c encodeBytes:(const uint8_t *)&_##name length:sizeof _##name forKey:@#name]; } \
  -(instancetype)initWithCoder : (NSCoder *)c {                                                                                           \
    if ((self = [super initWithCoder:c])) {                                                                                               \
      NSUInteger n = 0;                                                                                                                   \
      const uint8_t *b = [c decodeBytesForKey:@#name returnedLength:&n];                                                                  \
      if (b && n == sizeof _##name) memcpy(&_##name, b, n);                                                                               \
    }                                                                                                                                     \
    return self;                                                                                                                          \
  }                                                                                                                                       \
  @end
VALUE(CMAccelerometerData, CMAcceleration, acceleration)
VALUE(CMGyroData, CMRotationRate, rotationRate)
VALUE(CMRotationRateData, CMRotationRate, rotationRate)
VALUE(CMMagnetometerData, CMMagneticField, magneticField)
@implementation CMAmbientPressureData
@end

// A rotation of the frame of reference to the phone. UNDOCUMENTED: the order: yaw about z first, then pitch about x, then roll about y.
@implementation CMAttitude
+ (instancetype)_apxOf:(CMQuaternion)q {
  CMAttitude *a = [self new];
  a->_quaternion = q;
  return a;
}
static CMQuaternion times(CMQuaternion a, CMQuaternion b) {
  return (CMQuaternion){a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y, a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x, a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
                        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z};
}
static CMQuaternion quaternion(double roll, double pitch, double yaw) {
  return times(times((CMQuaternion){0, 0, sin(yaw / 2), cos(yaw / 2)}, (CMQuaternion){sin(pitch / 2), 0, 0, cos(pitch / 2)}), (CMQuaternion){0, sin(roll / 2), 0, cos(roll / 2)});
}
- (CMRotationMatrix)rotationMatrix {  // its columns are the axes of the frame of reference as the phone sees them
  double x = _quaternion.x, y = _quaternion.y, z = _quaternion.z, w = _quaternion.w;
  return (CMRotationMatrix){1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w),
                            2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)};
}
- (double)pitch { return asin(MAX(-1, MIN(1, self.rotationMatrix.m23))); }
- (double)roll { CMRotationMatrix m = self.rotationMatrix; return atan2(-m.m13, m.m33); }
- (double)yaw { CMRotationMatrix m = self.rotationMatrix; return atan2(-m.m21, m.m22); }
- (void)multiplyByInverseOfAttitude:(CMAttitude *)a {
  CMQuaternion q = a.quaternion;
  _quaternion = times((CMQuaternion){-q.x, -q.y, -q.z, q.w}, _quaternion);
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeBytes:(const uint8_t *)&_quaternion length:sizeof _quaternion forKey:@"quaternion"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  NSUInteger n = 0;
  const uint8_t *b = [c decodeBytesForKey:@"quaternion" returnedLength:&n];
  if (b && n == sizeof _quaternion) memcpy(&_quaternion, b, n);
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [CMAttitude _apxOf:_quaternion]; }
@end
@implementation CMDeviceMotion {
 @package
  CMAcceleration _gravity, _userAcceleration;
  CMAttitude *_attitude;
  CMDeviceMotionSensorLocation _sensorLocation;
}
- (double)heading { return -1; }  // documented for a frame that does not know the north
- (CMCalibratedMagneticField)magneticField { return (CMCalibratedMagneticField){{0, 0, 0}, CMMagneticFieldCalibrationAccuracyUncalibrated}; }
@end
static CMDeviceMotion *device_motion(void) {
  CMDeviceMotion *d = [CMDeviceMotion new];
  os_unfair_lock_lock(&gLock);
  CMQuaternion q = quaternion(g.roll, g.pitch, g.yaw);
  d->_userAcceleration = g.user;
  os_unfair_lock_unlock(&gLock);
  d->_timestamp = uptime();
  d->_attitude = [CMAttitude _apxOf:q];
  CMRotationMatrix m = d->_attitude.rotationMatrix;
  d->_gravity = (CMAcceleration){-m.m13, -m.m23, -m.m33};  // down is -z of the frame of reference
  return d;
}

// ---- The manager ----
enum { ACCELERATION, GYRO, MAGNET, MOTION, KINDS };
@implementation CMMotionManager {
  dispatch_source_t _timers[KINDS];
  BOOL _runs[KINDS];
}
+ (CMAttitudeReferenceFrame)availableAttitudeReferenceFrames {
  return has() ? CMAttitudeReferenceFrameXArbitraryZVertical | CMAttitudeReferenceFrameXArbitraryCorrectedZVertical : 0;
}
- (void)dealloc {
  for (int i = 0; i < KINDS; i++) if (_timers[i]) dispatch_source_cancel(_timers[i]);
}
- (id)_apxValue:(int)kind {
  if (kind == MOTION) return device_motion();
  if (kind == GYRO) {  // the phone jumps from one attitude to the next, and is still in between
    CMGyroData *d = [CMGyroData new];
    d->_timestamp = uptime();
    return d;
  }
  CMDeviceMotion *m = device_motion();
  CMAccelerometerData *d = [CMAccelerometerData new];
  d->_timestamp = m->_timestamp;
  d->_acceleration = (CMAcceleration){m->_gravity.x + m->_userAcceleration.x, m->_gravity.y + m->_userAcceleration.y, m->_gravity.z + m->_userAcceleration.z};
  return d;
}
- (void)_apxStart:(int)kind every:(NSTimeInterval)every queue:(NSOperationQueue *)queue handler:(void (^)(id, NSError *))handler {
  if (kind == MAGNET || !has()) return gap();
  [self _apxStop:kind];
  _runs[kind] = YES;
  if (!handler || !queue) return;  // to be read
  if (!(every >= 0.01)) every = 0.01;  // as fast as a phone's
  handler = [handler copy];
  dispatch_source_t t = _timers[kind] = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(0, 0));
  dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 0), (uint64_t)(every * NSEC_PER_SEC), 1000000);
  __weak CMMotionManager *weak = self;
  dispatch_source_set_event_handler(t, ^{
    id value = [weak _apxValue:kind];
    if (value && queue.operationCount < 4) [queue addOperationWithBlock:^{ if (!dispatch_source_testcancel(t)) handler(value, nil); }];
  });
  dispatch_resume(t);
}
- (void)_apxStop:(int)kind {
  if (_timers[kind]) dispatch_source_cancel(_timers[kind]);
  _timers[kind] = nil, _runs[kind] = NO;
}
- (BOOL)isAccelerometerAvailable { return has(); }
- (BOOL)isGyroAvailable { return has(); }
- (BOOL)isMagnetometerAvailable { return NO; }
- (BOOL)isDeviceMotionAvailable { return has(); }
- (BOOL)isAccelerometerActive { return _runs[ACCELERATION]; }
- (BOOL)isGyroActive { return _runs[GYRO]; }
- (BOOL)isMagnetometerActive { return NO; }
- (BOOL)isDeviceMotionActive { return _runs[MOTION]; }
- (CMAccelerometerData *)accelerometerData { return _runs[ACCELERATION] ? [self _apxValue:ACCELERATION] : nil; }
- (CMGyroData *)gyroData { return _runs[GYRO] ? [self _apxValue:GYRO] : nil; }
- (CMMagnetometerData *)magnetometerData { return nil; }
- (CMDeviceMotion *)deviceMotion { return _runs[MOTION] ? [self _apxValue:MOTION] : nil; }
- (void)startAccelerometerUpdates { [self _apxStart:ACCELERATION every:0 queue:nil handler:nil]; }
- (void)startAccelerometerUpdatesToQueue:(NSOperationQueue *)q withHandler:(CMAccelerometerHandler)h { [self _apxStart:ACCELERATION every:self.accelerometerUpdateInterval queue:q handler:h]; }
- (void)stopAccelerometerUpdates { [self _apxStop:ACCELERATION]; }
- (void)startGyroUpdates { [self _apxStart:GYRO every:0 queue:nil handler:nil]; }
- (void)startGyroUpdatesToQueue:(NSOperationQueue *)q withHandler:(CMGyroHandler)h { [self _apxStart:GYRO every:self.gyroUpdateInterval queue:q handler:h]; }
- (void)stopGyroUpdates { [self _apxStop:GYRO]; }
- (void)startMagnetometerUpdates { [self _apxStart:MAGNET every:0 queue:nil handler:nil]; }
- (void)startMagnetometerUpdatesToQueue:(NSOperationQueue *)q withHandler:(CMMagnetometerHandler)h { [self _apxStart:MAGNET every:0 queue:q handler:h]; }
- (void)stopMagnetometerUpdates {}
- (void)startDeviceMotionUpdates { [self _apxStart:MOTION every:0 queue:nil handler:nil]; }
- (void)startDeviceMotionUpdatesToQueue:(NSOperationQueue *)q withHandler:(CMDeviceMotionHandler)h { [self _apxStart:MOTION every:self.deviceMotionUpdateInterval queue:q handler:h]; }
- (void)startDeviceMotionUpdatesUsingReferenceFrame:(CMAttitudeReferenceFrame)frame { [self startDeviceMotionUpdates]; }
- (void)startDeviceMotionUpdatesUsingReferenceFrame:(CMAttitudeReferenceFrame)frame toQueue:(NSOperationQueue *)q withHandler:(CMDeviceMotionHandler)h {
  if (frame == CMAttitudeReferenceFrameXMagneticNorthZVertical || frame == CMAttitudeReferenceFrameXTrueNorthZVertical) {
    [q addOperationWithBlock:^{ h(nil, failure(CMErrorTrueNorthNotAvailable)); }];
    return;
  }
  [self startDeviceMotionUpdatesToQueue:q withHandler:h];
}
- (void)stopDeviceMotionUpdates { [self _apxStop:MOTION]; }
@end

// ---- Steps ----
static id watch(NSString *word, void (^changed)(void)) {
  return [NSNotificationCenter.defaultCenter addObserverForName:kChanged object:nil queue:nil usingBlock:^(NSNotification *n) { if ([n.object isEqual:word]) changed(); }];
}
static void unwatch(id __strong *token) {
  if (*token) [NSNotificationCenter.defaultCenter removeObserver:*token];
  *token = nil;
}
@implementation CMPedometerData {
 @package
  NSDate *_startDate, *_endDate;
  NSNumber *_numberOfSteps, *_distance;
}
@end
@implementation CMPedometerEvent
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_date forKey:@"date"], [c encodeInteger:_type forKey:@"type"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _date = [c decodeObjectOfClass:NSDate.class forKey:@"date"], _type = [c decodeIntegerForKey:@"type"];
  return self;
}
- (id)copyWithZone:(NSZone *)z { return self; }
@end
static CMPedometerData *walked(NSDate *from, NSDate *to) {
  CMPedometerData *d = [CMPedometerData new];
  long steps = 0;
  double a = from.timeIntervalSinceReferenceDate, b = to.timeIntervalSinceReferenceDate;
  os_unfair_lock_lock(&gLock);
  for (int i = 0; i < g.walks; i++) if (g.walk[i].when >= a && g.walk[i].when <= b) steps += g.walk[i].steps;
  os_unfair_lock_unlock(&gLock);
  d->_startDate = from, d->_endDate = to, d->_numberOfSteps = @(steps), d->_distance = @(steps * 0.7);  // a usual step
  return d;
}
@implementation CMPedometer {
  id _token;
  _Atomic int _turn;
}
+ (BOOL)isStepCountingAvailable { return has(); }
+ (BOOL)isDistanceAvailable { return has(); }
+ (BOOL)isFloorCountingAvailable { return NO; }
+ (BOOL)isPaceAvailable { return NO; }
+ (BOOL)isCadenceAvailable { return NO; }
+ (BOOL)isPedometerEventTrackingAvailable { return NO; }
+ (CMAuthorizationStatus)authorizationStatus { return status(); }
- (void)queryPedometerDataFromDate:(NSDate *)start toDate:(NSDate *)end withHandler:(CMPedometerHandler)handler {
  allowed(^(NSError *e) { dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(e ? nil : walked(start, end), e); }); });
}
- (void)startPedometerUpdatesFromDate:(NSDate *)start withHandler:(CMPedometerHandler)handler {
  begins(self, &_turn, ^(NSError *e) {
    void (^tell)(void) = ^{ dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(e ? nil : walked(start, NSDate.date), e); }); };
    unwatch(&self->_token);
    if (!e) self->_token = watch(@"steps", tell);
    if (e || walked(start, NSDate.date).numberOfSteps.integerValue) tell();
  });
}
- (void)stopPedometerUpdates { _turn++, ApxOnMain(^{ unwatch(&self->_token); }); }
- (void)startPedometerEventUpdatesWithHandler:(CMPedometerEventHandler)handler { dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(nil, failure(CMErrorNotAvailable)); }); }
- (void)stopPedometerEventUpdates {}
- (void)dealloc { unwatch(&_token); }
@end

// ---- Activities ----
@implementation CMMotionActivity {
  NSString *_kind;
}
+ (instancetype)_apxNow {
  CMMotionActivity *a = [self new];
  os_unfair_lock_lock(&gLock);
  a->_kind = g.activity[0] ? @(g.activity) : @"stationary";
  double since = g.since;
  os_unfair_lock_unlock(&gLock);
  a->_startDate = since ? [NSDate dateWithTimeIntervalSinceReferenceDate:since] : NSDate.date;
  a->_timestamp = uptime();
  a->_confidence = CMMotionActivityConfidenceHigh;
  return a;
}
- (BOOL)stationary { return [_kind isEqual:@"stationary"]; }
- (BOOL)walking { return [_kind isEqual:@"walking"]; }
- (BOOL)running { return [_kind isEqual:@"running"]; }
- (BOOL)cycling { return [_kind isEqual:@"cycling"]; }
- (BOOL)automotive { return [_kind isEqual:@"automotive"]; }
- (BOOL)unknown { return [_kind isEqual:@"unknown"]; }
@end
@implementation CMMotionActivityManager {
  id _token;
  _Atomic int _turn;
}
+ (BOOL)isActivityAvailable { return has(); }
+ (CMAuthorizationStatus)authorizationStatus { return status(); }
// There is no history: the activity of now counts when it began before the end.
- (void)queryActivityStartingFromDate:(NSDate *)start toDate:(NSDate *)end toQueue:(NSOperationQueue *)queue withHandler:(void (^)(NSArray<CMMotionActivity *> *, NSError *))handler {
  allowed(^(NSError *e) {
    CMMotionActivity *now = e ? nil : CMMotionActivity._apxNow;
    [queue addOperationWithBlock:^{ handler(e ? nil : [now.startDate compare:end] == NSOrderedAscending ? @[now] : @[], e); }];
  });
}
- (void)startActivityUpdatesToQueue:(NSOperationQueue *)queue withHandler:(void (^)(CMMotionActivity *))handler {
  begins(self, &_turn, ^(NSError *e) {
    if (e) return;
    void (^tell)(void) = ^{
      CMMotionActivity *now = CMMotionActivity._apxNow;
      [queue addOperationWithBlock:^{ handler(now); }];
    };
    unwatch(&self->_token);
    self->_token = watch(@"activity", tell);
    tell();
  });
}
- (void)stopActivityUpdates { _turn++, ApxOnMain(^{ unwatch(&self->_token); }); }
- (void)dealloc { unwatch(&_token); }
@end

// ---- Heights ----
@implementation CMAltitudeData {
 @package
  NSNumber *_relativeAltitude, *_pressure;
}
@end
@implementation CMAbsoluteAltitudeData {
 @package
  double _altitude;
}
- (double)accuracy { return 1; }
- (double)precision { return 0.1; }
@end
static double altitude(void) {
  os_unfair_lock_lock(&gLock);
  double a = g.altitude;
  os_unfair_lock_unlock(&gLock);
  return a;
}
@implementation CMAltimeter {
  id _relative, _absolute;
  _Atomic int _relativeTurn, _absoluteTurn;
}
+ (BOOL)isRelativeAltitudeAvailable { return has(); }
+ (BOOL)isAbsoluteAltitudeAvailable { return has(); }
+ (CMAuthorizationStatus)authorizationStatus { return status(); }
- (void)startRelativeAltitudeUpdatesToQueue:(NSOperationQueue *)queue withHandler:(void (^)(CMAltitudeData *, NSError *))handler {
  begins(self, &_relativeTurn, ^(NSError *e) {
    if (e) return [queue addOperationWithBlock:^{ handler(nil, e); }];
    double first = altitude();
    void (^tell)(void) = ^{
      CMAltitudeData *d = [CMAltitudeData new];
      double now = altitude();
      d->_timestamp = uptime(), d->_relativeAltitude = @(now - first);
      d->_pressure = @(101.325 * pow(MAX(0, 1 - now / 44330.77), 5.25588));  // kPa: the International Standard Atmosphere
      [queue addOperationWithBlock:^{ handler(d, nil); }];
    };
    unwatch(&self->_relative);
    self->_relative = watch(@"altitude", tell);
    tell();
  });
}
- (void)stopRelativeAltitudeUpdates { _relativeTurn++, ApxOnMain(^{ unwatch(&self->_relative); }); }
- (void)startAbsoluteAltitudeUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMAbsoluteAltitudeHandler)handler {
  begins(self, &_absoluteTurn, ^(NSError *e) {
    if (e) return [queue addOperationWithBlock:^{ handler(nil, e); }];
    void (^tell)(void) = ^{
      CMAbsoluteAltitudeData *d = [CMAbsoluteAltitudeData new];
      d->_timestamp = uptime(), d->_altitude = altitude();
      [queue addOperationWithBlock:^{ handler(d, nil); }];
    };
    unwatch(&self->_absolute);
    self->_absolute = watch(@"altitude", tell);
    tell();
  });
}
- (void)stopAbsoluteAltitudeUpdates { _absoluteTurn++, ApxOnMain(^{ unwatch(&self->_absolute); }); }
- (void)dealloc { unwatch(&_relative), unwatch(&_absolute); }
@end

// ---- What only a watch or headphones have ----
@implementation CMRecordedAccelerometerData
@end
@implementation CMSensorDataList
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id __unsafe_unretained[])b count:(NSUInteger)n { return 0; }
@end
@implementation CMSensorRecorder
+ (BOOL)isAccelerometerRecordingAvailable { return NO; }
+ (CMAuthorizationStatus)authorizationStatus { return CMAuthorizationStatusNotDetermined; }
+ (BOOL)isAuthorizedForRecording { return NO; }
- (CMSensorDataList *)accelerometerDataFromDate:(NSDate *)a toDate:(NSDate *)b { return nil; }
- (void)recordAccelerometerForDuration:(NSTimeInterval)d {}
@end
// Its axes are those of the phone, as `tilt` says them. UNDOCUMENTED: how often values come (here 25 times a second), and that the delegate is told of headphones that
// are there already.
@implementation CMHeadphoneMotionManager {
  dispatch_source_t _timer;
  id _token;
  BOOL _reads, _tells;
  _Atomic int _turn;  // counts starts and stops: only the last start begins, when the answer about the permission comes
}
+ (CMAuthorizationStatus)authorizationStatus { return status(); }
- (BOOL)isDeviceMotionAvailable { return ears() != 0; }
- (BOOL)isDeviceMotionActive { return _reads; }
- (BOOL)isConnectionStatusActive { return _tells; }
static CMDeviceMotion *head_motion(void) {
  if (ears() != 1) return nil;
  CMDeviceMotion *d = device_motion();
  d->_sensorLocation = CMDeviceMotionSensorLocationHeadphoneLeft;
  return d;
}
- (CMDeviceMotion *)deviceMotion { return _reads ? head_motion() : nil; }
- (void)_apxListen {  // on the main thread
  if (_token || !(_reads || _tells)) return;
  __weak CMHeadphoneMotionManager *weak = self;
  void (^tell)(void) = ^{
    CMHeadphoneMotionManager *m = weak;
    id<CMHeadphoneMotionManagerDelegate> d = m.delegate;
    if (!m || !(m->_reads || m->_tells)) return;
    if (ears() == 1) { if ([d respondsToSelector:@selector(headphoneMotionManagerDidConnect:)]) [d headphoneMotionManagerDidConnect:m]; }
    else if ([d respondsToSelector:@selector(headphoneMotionManagerDidDisconnect:)]) [d headphoneMotionManagerDidDisconnect:m];
  };
  _token = watch(@"headphones", tell);
  if (ears() == 1) tell();
}
- (void)_apxLeave { if (!_reads && !_tells) unwatch(&_token); }
- (void)startDeviceMotionUpdates { [self _apxStart:nil handler:nil]; }
- (void)startDeviceMotionUpdatesToQueue:(NSOperationQueue *)q withHandler:(CMHeadphoneDeviceMotionHandler)h { [self _apxStart:q handler:h]; }
- (void)_apxStart:(NSOperationQueue *)queue handler:(CMHeadphoneDeviceMotionHandler)handler {
  int turn = ++_turn;
  asked(ears() != 0, ^(NSError *e) {
    if (turn != self->_turn) return;
    if (e) {
      if (handler) [queue addOperationWithBlock:^{ handler(nil, e); }];
      return;
    }
    [self _apxStop];
    self->_reads = YES;
    [self _apxListen];
    if (!handler || !queue) return;
    dispatch_source_t t = self->_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(0, 0));
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 0), NSEC_PER_SEC / 25, 1000000);
    dispatch_source_set_event_handler(t, ^{
      CMDeviceMotion *d = head_motion();
      if (d && queue.operationCount < 4) [queue addOperationWithBlock:^{ if (!dispatch_source_testcancel(t)) handler(d, nil); }];
    });
    dispatch_resume(t);
  });
}
- (void)stopDeviceMotionUpdates {
  _turn++;
  [self _apxStop];
}
- (void)_apxStop {
  if (_timer) dispatch_source_cancel(_timer);
  _timer = nil, _reads = NO;
  [self _apxLeave];
}
- (void)startConnectionStatusUpdates {
  if (!ears()) return gap();
  _tells = YES;
  ApxOnMain(^{ [self _apxListen]; });
}
- (void)stopConnectionStatusUpdates {
  _tells = NO;
  [self _apxLeave];
}
- (void)dealloc {
  if (_timer) dispatch_source_cancel(_timer);
  unwatch(&_token);
}
@end
@implementation CMHeadphoneActivityManager {
  id _status, _activity, _worn;
  _Atomic int _statusTurn, _activityTurn;  // as above
}
+ (CMAuthorizationStatus)authorizationStatus { return status(); }
- (BOOL)isActivityAvailable { return ears() != 0; }
- (BOOL)isStatusAvailable { return ears() != 0; }
- (BOOL)isActivityActive { return _activity != nil; }
- (BOOL)isStatusActive { return _status != nil; }
- (void)startStatusUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMHeadphoneActivityStatusHandler)handler {
  int turn = ++_statusTurn;
  asked(ears() != 0, ^(NSError *e) {
    if (turn != self->_statusTurn) return;
    if (e) return [queue addOperationWithBlock:^{ handler(CMHeadphoneActivityStatusDisconnected, e); }];
    void (^tell)(void) = ^{
      BOOL on = ears() == 1;
      [queue addOperationWithBlock:^{ handler(on ? CMHeadphoneActivityStatusConnected : CMHeadphoneActivityStatusDisconnected, nil); }];
    };
    unwatch(&self->_status);
    self->_status = watch(@"headphones", tell);
    if (ears() == 1) tell();  // as documented only of those that are there
  });
}
- (void)stopStatusUpdates {
  _statusTurn++;
  ApxOnMain(^{ unwatch(&self->_status); });
}
- (void)startActivityUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMHeadphoneActivityHandler)handler {
  int turn = ++_activityTurn;
  asked(ears() != 0, ^(NSError *e) {
    if (turn != self->_activityTurn) return;
    if (e) return [queue addOperationWithBlock:^{ handler(nil, e); }];
    void (^tell)(void) = ^{
      if (ears() != 1) return;
      CMMotionActivity *now = CMMotionActivity._apxNow;
      [queue addOperationWithBlock:^{ handler(now, nil); }];
    };
    unwatch(&self->_activity), unwatch(&self->_worn);
    self->_activity = watch(@"activity", tell), self->_worn = watch(@"headphones", tell);
    tell();
  });
}
- (void)stopActivityUpdates {
  _activityTurn++;
  ApxOnMain(^{ unwatch(&self->_activity), unwatch(&self->_worn); });
}
- (void)dealloc { unwatch(&_status), unwatch(&_activity), unwatch(&_worn); }
@end
