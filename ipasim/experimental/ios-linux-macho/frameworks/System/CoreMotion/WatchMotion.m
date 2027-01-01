// What only a watch has: every "available" is NO, as documented for other devices, and a question that nobody can answer ends with an error.
#import <CoreMotion/CoreMotion.h>
#include "apx.h"

static NSError *none(const char *what) {
  apx_gap(what);
  return [NSError errorWithDomain:CMErrorDomain code:CMErrorNotAvailable userInfo:nil];
}
static void later(void (^block)(void)) { dispatch_async(dispatch_get_global_queue(0, 0), block); }

@implementation CMBatchedSensorManager
+ (CMAuthorizationStatus)authorizationStatus { return CMAuthorizationStatusNotDetermined; }
+ (BOOL)isAccelerometerSupported { return NO; }
+ (BOOL)isDeviceMotionSupported { return NO; }
- (BOOL)isAccelerometerActive { return NO; }
- (BOOL)isDeviceMotionActive { return NO; }
- (void)startAccelerometerUpdates { none("CoreMotion: batches of values, which only a watch gives"); }
- (void)startAccelerometerUpdatesWithHandler:(void (^)(NSArray<CMAccelerometerData *> *, NSError *))handler {
  NSError *e = none("CoreMotion: batches of values, which only a watch gives");
  later(^{ handler(nil, e); });
}
- (void)stopAccelerometerUpdates {}
- (void)startDeviceMotionUpdates { none("CoreMotion: batches of values, which only a watch gives"); }
- (void)startDeviceMotionUpdatesWithHandler:(void (^)(NSArray<CMDeviceMotion *> *, NSError *))handler {
  NSError *e = none("CoreMotion: batches of values, which only a watch gives");
  later(^{ handler(nil, e); });
}
- (void)stopDeviceMotionUpdates {}
@end

@implementation CMFallDetectionManager
+ (BOOL)isAvailable { return NO; }
- (CMAuthorizationStatus)authorizationStatus { return CMAuthorizationStatusNotDetermined; }
- (void)requestAuthorizationWithHandler:(void (^)(CMAuthorizationStatus))handler {  // UNDOCUMENTED: what it says where there is none; nobody can allow it
  none("CoreMotion: falls, which only a watch notices");
  dispatch_async(dispatch_get_main_queue(), ^{ handler(CMAuthorizationStatusRestricted); });
}
@end

@implementation CMMovementDisorderManager
+ (BOOL)isAvailable { return NO; }
+ (CMAuthorizationStatus)authorizationStatus { return CMAuthorizationStatusNotDetermined; }
+ (NSString *)version { return nil; }  // as documented where it is not available
- (void)monitorKinesiasForDuration:(NSTimeInterval)duration { none("CoreMotion: movement disorders, which only a watch records"); }
- (NSDate *)monitorKinesiasExpirationDate { return nil; }
- (NSDate *)lastProcessedDate { return nil; }
- (void)queryTremorFromDate:(NSDate *)from toDate:(NSDate *)to withHandler:(CMTremorResultHandler)handler {
  NSError *e = none("CoreMotion: movement disorders, which only a watch records");
  later(^{ handler(nil, e); });
}
- (void)queryDyskineticSymptomFromDate:(NSDate *)from toDate:(NSDate *)to withHandler:(CMDyskineticSymptomResultHandler)handler {
  NSError *e = none("CoreMotion: movement disorders, which only a watch records");
  later(^{ handler(nil, e); });
}
@end

@implementation CMWaterSubmersionManager
+ (BOOL)waterSubmersionAvailable { return NO; }
+ (CMAuthorizationStatus)authorizationStatus { return CMAuthorizationStatusNotDetermined; }
- (NSMeasurement<NSUnitLength *> *)maximumDepth { return nil; }
- (void)setDelegate:(id<CMWaterSubmersionManagerDelegate>)delegate {
  _delegate = delegate;
  if (!delegate) return;
  NSError *e = none("CoreMotion: depths under water, which only a watch measures");
  __weak CMWaterSubmersionManager *weak = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    CMWaterSubmersionManager *m = weak;
    if (m) [m.delegate manager:m errorOccurred:e];
  });
}
@end

// Values, which are read from an archive at most: the names of their properties are the keys.
static void put(id o, NSCoder *c, NSArray<NSString *> *names) {
  for (NSString *n in names) if ([o valueForKey:n]) [c encodeObject:[o valueForKey:n] forKey:n];
}
static void take(id o, NSCoder *c, NSArray<NSString *> *names) {
  NSSet *plain = [NSSet setWithObjects:[NSDate class], [NSNumber class], [NSMeasurement class], nil];
  for (NSString *n in names) {
    id v = [c decodeObjectOfClasses:plain forKey:n];
    if (v) [o setValue:v forKey:n];  // into the variable, as there is no setter
  }
}
#define VALUE(Class, ...)                                                       \
  @implementation Class                                                         \
  +(BOOL)supportsSecureCoding { return YES; }                                   \
  -(void)encodeWithCoder : (NSCoder *)c { put(self, c, @[ __VA_ARGS__ ]); }     \
  -(instancetype)initWithCoder : (NSCoder *)c {                                 \
    if ((self = [super init])) take(self, c, @[ __VA_ARGS__ ]);                 \
    return self;                                                                \
  }                                                                             \
  -(id)copyWithZone : (NSZone *)zone { return self; }                           \
  @end
VALUE(CMFallDetectionEvent, @"date", @"resolution")
VALUE(CMTremorResult, @"startDate", @"endDate", @"percentUnknown", @"percentNone", @"percentSlight", @"percentMild", @"percentModerate", @"percentStrong")
VALUE(CMDyskineticSymptomResult, @"startDate", @"endDate", @"percentUnlikely", @"percentLikely")
VALUE(CMWaterSubmersionEvent, @"date", @"state")
VALUE(CMWaterSubmersionMeasurement, @"date", @"depth", @"pressure", @"surfacePressure", @"submersionState")
VALUE(CMWaterTemperature, @"date", @"temperature", @"temperatureUncertainty")
VALUE(CMOdometerData, @"startDate", @"endDate", @"gpsDate", @"deltaDistance", @"deltaAltitude", @"deltaDistanceAccuracy", @"verticalAccuracy", @"speed", @"speedAccuracy", @"originDevice")
@implementation CMHighFrequencyHeartRateData
@end
@implementation CMRecordedDeviceMotion
@end
@implementation CMRecordedPressureData
@end
@implementation CMRecordedRotationRateData
@end
