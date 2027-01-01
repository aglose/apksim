#ifndef APX_COREMOTION_H
#define APX_COREMOTION_H
#import <CoreLocation/CoreLocation.h>
#import <Foundation/Foundation.h>
// No sensors, unless `--motion` or the command `motion` says what they tell.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const CMErrorDomain;
typedef enum {
  CMErrorNULL = 100,
  CMErrorDeviceRequiresMovement,
  CMErrorTrueNorthNotAvailable,
  CMErrorUnknown,
  CMErrorMotionActivityNotAvailable,
  CMErrorMotionActivityNotAuthorized,
  CMErrorMotionActivityNotEntitled,
  CMErrorInvalidParameter,
  CMErrorInvalidAction,
  CMErrorNotAvailable,
  CMErrorNotEntitled,
  CMErrorNotAuthorized,
} CMError;
typedef NS_ENUM(NSInteger, CMAuthorizationStatus) {
  CMAuthorizationStatusNotDetermined = 0,
  CMAuthorizationStatusRestricted,
  CMAuthorizationStatusDenied,
  CMAuthorizationStatusAuthorized,
};
typedef struct { double x, y, z; } CMAcceleration;
typedef struct { double x, y, z; } CMRotationRate;
typedef struct { double x, y, z; } CMMagneticField;
typedef struct { double x, y, z, w; } CMQuaternion;
typedef struct { double m11, m12, m13, m21, m22, m23, m31, m32, m33; } CMRotationMatrix;
typedef NS_ENUM(int, CMMagneticFieldCalibrationAccuracy) {
  CMMagneticFieldCalibrationAccuracyUncalibrated = -1,
  CMMagneticFieldCalibrationAccuracyLow,
  CMMagneticFieldCalibrationAccuracyMedium,
  CMMagneticFieldCalibrationAccuracyHigh
};
typedef struct { CMMagneticField field; CMMagneticFieldCalibrationAccuracy accuracy; } CMCalibratedMagneticField;
typedef NS_OPTIONS(NSUInteger, CMAttitudeReferenceFrame) {
  CMAttitudeReferenceFrameXArbitraryZVertical = 1 << 0,
  CMAttitudeReferenceFrameXArbitraryCorrectedZVertical = 1 << 1,
  CMAttitudeReferenceFrameXMagneticNorthZVertical = 1 << 2,
  CMAttitudeReferenceFrameXTrueNorthZVertical = 1 << 3,
};
@interface CMLogItem : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic, readonly) NSTimeInterval timestamp;
@end
@interface CMAccelerometerData : CMLogItem
@property (nonatomic, readonly) CMAcceleration acceleration;
@end
@interface CMGyroData : CMLogItem
@property (nonatomic, readonly) CMRotationRate rotationRate;
@end
@interface CMMagnetometerData : CMLogItem
@property (nonatomic, readonly) CMMagneticField magneticField;
@end
@interface CMAttitude : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) double roll, pitch, yaw;
@property (nonatomic, readonly) CMRotationMatrix rotationMatrix;
@property (nonatomic, readonly) CMQuaternion quaternion;
- (void)multiplyByInverseOfAttitude:(CMAttitude *)attitude;
@end
typedef NS_ENUM(NSInteger, CMDeviceMotionSensorLocation) {
  CMDeviceMotionSensorLocationDefault,
  CMDeviceMotionSensorLocationHeadphoneLeft,
  CMDeviceMotionSensorLocationHeadphoneRight
};
@interface CMDeviceMotion : CMLogItem
@property (nonatomic, readonly) CMAttitude *attitude;
@property (nonatomic, readonly) CMRotationRate rotationRate;
@property (nonatomic, readonly) CMAcceleration gravity, userAcceleration;
@property (nonatomic, readonly) CMCalibratedMagneticField magneticField;
@property (nonatomic, readonly) double heading;
@property (nonatomic, readonly) CMDeviceMotionSensorLocation sensorLocation;
@end
typedef void (^CMAccelerometerHandler)(CMAccelerometerData *_Nullable data, NSError *_Nullable error);
typedef void (^CMGyroHandler)(CMGyroData *_Nullable data, NSError *_Nullable error);
typedef void (^CMMagnetometerHandler)(CMMagnetometerData *_Nullable data, NSError *_Nullable error);
typedef void (^CMDeviceMotionHandler)(CMDeviceMotion *_Nullable motion, NSError *_Nullable error);
@interface CMMotionManager : NSObject
@property (nonatomic) NSTimeInterval accelerometerUpdateInterval, gyroUpdateInterval, magnetometerUpdateInterval,
    deviceMotionUpdateInterval;
@property (nonatomic, readonly, getter=isAccelerometerAvailable) BOOL accelerometerAvailable;
@property (nonatomic, readonly, getter=isAccelerometerActive) BOOL accelerometerActive;
@property (nonatomic, readonly, getter=isGyroAvailable) BOOL gyroAvailable;
@property (nonatomic, readonly, getter=isGyroActive) BOOL gyroActive;
@property (nonatomic, readonly, getter=isMagnetometerAvailable) BOOL magnetometerAvailable;
@property (nonatomic, readonly, getter=isMagnetometerActive) BOOL magnetometerActive;
@property (nonatomic, readonly, getter=isDeviceMotionAvailable) BOOL deviceMotionAvailable;
@property (nonatomic, readonly, getter=isDeviceMotionActive) BOOL deviceMotionActive;
@property (readonly, nullable) CMAccelerometerData *accelerometerData;
@property (readonly, nullable) CMGyroData *gyroData;
@property (readonly, nullable) CMMagnetometerData *magnetometerData;
@property (readonly, nullable) CMDeviceMotion *deviceMotion;
@property (nonatomic) BOOL showsDeviceMovementDisplay;
+ (CMAttitudeReferenceFrame)availableAttitudeReferenceFrames;
- (void)startAccelerometerUpdates;
- (void)startAccelerometerUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMAccelerometerHandler)handler;
- (void)stopAccelerometerUpdates;
- (void)startGyroUpdates;
- (void)startGyroUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMGyroHandler)handler;
- (void)stopGyroUpdates;
- (void)startMagnetometerUpdates;
- (void)startMagnetometerUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMMagnetometerHandler)handler;
- (void)stopMagnetometerUpdates;
- (void)startDeviceMotionUpdates;
- (void)startDeviceMotionUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMDeviceMotionHandler)handler;
- (void)startDeviceMotionUpdatesUsingReferenceFrame:(CMAttitudeReferenceFrame)referenceFrame;
- (void)startDeviceMotionUpdatesUsingReferenceFrame:(CMAttitudeReferenceFrame)referenceFrame
                                            toQueue:(NSOperationQueue *)queue
                                        withHandler:(CMDeviceMotionHandler)handler;
- (void)stopDeviceMotionUpdates;
@end
@interface CMPedometerData : NSObject
@property (nonatomic, readonly) NSDate *startDate;
@property (nonatomic, readonly) NSDate *endDate;
@property (nonatomic, readonly) NSNumber *numberOfSteps;
@property (nonatomic, readonly, nullable) NSNumber *distance;
@property (nonatomic, readonly, nullable) NSNumber *currentPace;
@property (nonatomic, readonly, nullable) NSNumber *currentCadence;
@property (nonatomic, readonly, nullable) NSNumber *averageActivePace;
@property (nonatomic, readonly, nullable) NSNumber *floorsAscended;
@property (nonatomic, readonly, nullable) NSNumber *floorsDescended;
@end
typedef void (^CMPedometerHandler)(CMPedometerData *_Nullable pedometerData, NSError *_Nullable error);
typedef NS_ENUM(NSInteger, CMPedometerEventType) { CMPedometerEventTypePause, CMPedometerEventTypeResume };
@interface CMPedometerEvent : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) CMPedometerEventType type;
@end
typedef void (^CMPedometerEventHandler)(CMPedometerEvent *_Nullable pedometerEvent, NSError *_Nullable error);
@interface CMPedometer : NSObject
+ (BOOL)isPedometerEventTrackingAvailable;
- (void)startPedometerEventUpdatesWithHandler:(CMPedometerEventHandler)handler;
- (void)stopPedometerEventUpdates;
+ (BOOL)isStepCountingAvailable;
+ (BOOL)isDistanceAvailable;
+ (BOOL)isFloorCountingAvailable;
+ (BOOL)isPaceAvailable;
+ (BOOL)isCadenceAvailable;
+ (CMAuthorizationStatus)authorizationStatus;
- (void)queryPedometerDataFromDate:(NSDate *)start toDate:(NSDate *)end withHandler:(CMPedometerHandler)handler;
- (void)startPedometerUpdatesFromDate:(NSDate *)start withHandler:(CMPedometerHandler)handler;
- (void)stopPedometerUpdates;
@end
typedef NS_ENUM(NSInteger, CMMotionActivityConfidence) { CMMotionActivityConfidenceLow = 0, CMMotionActivityConfidenceMedium, CMMotionActivityConfidenceHigh };
@interface CMMotionActivity : CMLogItem
@property (nonatomic, readonly) CMMotionActivityConfidence confidence;
@property (nonatomic, readonly) NSDate *startDate;
@property (nonatomic, readonly) BOOL unknown, stationary, walking, running, automotive, cycling;
@end
@interface CMMotionActivityManager : NSObject
+ (BOOL)isActivityAvailable;
+ (CMAuthorizationStatus)authorizationStatus;
- (void)queryActivityStartingFromDate:(NSDate *)start
                               toDate:(NSDate *)end
                              toQueue:(NSOperationQueue *)queue
                          withHandler:(void (^)(NSArray<CMMotionActivity *> *_Nullable, NSError *_Nullable))handler;
- (void)startActivityUpdatesToQueue:(NSOperationQueue *)queue
                        withHandler:(void (^)(CMMotionActivity *_Nullable))handler;
- (void)stopActivityUpdates;
@end
@interface CMAltitudeData : CMLogItem
@property (nonatomic, readonly) NSNumber *relativeAltitude;
@property (nonatomic, readonly) NSNumber *pressure;
@end
@interface CMAbsoluteAltitudeData : CMLogItem
@property (nonatomic, readonly) double altitude, accuracy, precision;
@end
typedef void (^CMAbsoluteAltitudeHandler)(CMAbsoluteAltitudeData *_Nullable altitudeData, NSError *_Nullable error);
@interface CMAltimeter : NSObject
+ (BOOL)isAbsoluteAltitudeAvailable;
- (void)startAbsoluteAltitudeUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMAbsoluteAltitudeHandler)handler;
- (void)stopAbsoluteAltitudeUpdates;
+ (BOOL)isRelativeAltitudeAvailable;
+ (CMAuthorizationStatus)authorizationStatus;
- (void)startRelativeAltitudeUpdatesToQueue:(NSOperationQueue *)queue
                                withHandler:(void (^)(CMAltitudeData *_Nullable, NSError *_Nullable))handler;
- (void)stopRelativeAltitudeUpdates;
@end
@interface CMRotationRateData : CMLogItem
@property (nonatomic, readonly) CMRotationRate rotationRate;
@end
@interface CMAmbientPressureData : CMLogItem
@property (nonatomic, strong, readonly) NSMeasurement<NSUnitPressure *> *pressure;
@property (nonatomic, strong, readonly) NSMeasurement<NSUnitTemperature *> *temperature;
@end
// ---- What a phone alone does not have: nothing is available ----
@interface CMRecordedAccelerometerData : CMAccelerometerData
@property (nonatomic, readonly) uint64_t identifier;
@property (nonatomic, readonly) NSDate *startDate;
@end
@interface CMSensorDataList : NSObject <NSFastEnumeration>
@end
@interface CMSensorRecorder : NSObject
+ (BOOL)isAccelerometerRecordingAvailable;
+ (CMAuthorizationStatus)authorizationStatus;
+ (BOOL)isAuthorizedForRecording;
- (nullable CMSensorDataList *)accelerometerDataFromDate:(NSDate *)fromDate toDate:(NSDate *)toDate;
- (void)recordAccelerometerForDuration:(NSTimeInterval)duration;
@end
@class CMHeadphoneMotionManager;
@protocol CMHeadphoneMotionManagerDelegate <NSObject>
@optional
- (void)headphoneMotionManagerDidConnect:(CMHeadphoneMotionManager *)manager;
- (void)headphoneMotionManagerDidDisconnect:(CMHeadphoneMotionManager *)manager;
@end
typedef void (^CMHeadphoneDeviceMotionHandler)(CMDeviceMotion *_Nullable motion, NSError *_Nullable error);
@interface CMHeadphoneMotionManager : NSObject
+ (CMAuthorizationStatus)authorizationStatus;
@property (nonatomic, weak, nullable) id<CMHeadphoneMotionManagerDelegate> delegate;
@property (nonatomic, readonly, getter=isDeviceMotionAvailable) BOOL deviceMotionAvailable;
@property (nonatomic, readonly, getter=isDeviceMotionActive) BOOL deviceMotionActive;
@property (nonatomic, readonly, getter=isConnectionStatusActive) BOOL connectionStatusActive;
@property (readonly, nullable) CMDeviceMotion *deviceMotion;
- (void)startDeviceMotionUpdates;
- (void)startDeviceMotionUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMHeadphoneDeviceMotionHandler)handler;
- (void)stopDeviceMotionUpdates;
- (void)startConnectionStatusUpdates;
- (void)stopConnectionStatusUpdates;
@end
// Whether headphones that tell of the head are there, and what their wearer does: the command `motion headphones on|off`, and `motion activity`.
typedef NS_ENUM(NSInteger, CMHeadphoneActivityStatus) { CMHeadphoneActivityStatusDisconnected, CMHeadphoneActivityStatusConnected } NS_SWIFT_NAME(CMHeadphoneActivityManager.Status);
typedef void (^CMHeadphoneActivityHandler)(CMMotionActivity *_Nullable activity, NSError *_Nullable error);
typedef void (^CMHeadphoneActivityStatusHandler)(CMHeadphoneActivityStatus status, NSError *_Nullable error);
@interface CMHeadphoneActivityManager : NSObject
+ (CMAuthorizationStatus)authorizationStatus;
@property (nonatomic, readonly, getter=isActivityAvailable) BOOL activityAvailable;
@property (nonatomic, readonly, getter=isActivityActive) BOOL activityActive;
@property (nonatomic, readonly, getter=isStatusAvailable) BOOL statusAvailable;
@property (nonatomic, readonly, getter=isStatusActive) BOOL statusActive;
- (void)startActivityUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMHeadphoneActivityHandler)handler NS_SWIFT_NAME(startActivityUpdates(to:withHandler:));
- (void)stopActivityUpdates;
- (void)startStatusUpdatesToQueue:(NSOperationQueue *)queue withHandler:(CMHeadphoneActivityStatusHandler)handler NS_SWIFT_NAME(startStatusUpdates(to:withHandler:));
- (void)stopStatusUpdates;
@end
// ---- What only a watch has. As documented for every other device it is not available, and who asks nevertheless gets CMErrorNotAvailable. ----
@interface CMBatchedSensorManager : NSObject
@property (class, nonatomic, readonly) CMAuthorizationStatus authorizationStatus;
@property (class, nonatomic, readonly, getter=isAccelerometerSupported) BOOL accelerometerSupported;
@property (class, nonatomic, readonly, getter=isDeviceMotionSupported) BOOL deviceMotionSupported;
@property (nonatomic, readonly) NSInteger accelerometerDataFrequency, deviceMotionDataFrequency;
@property (nonatomic, readonly, getter=isAccelerometerActive) BOOL accelerometerActive;
@property (nonatomic, readonly, getter=isDeviceMotionActive) BOOL deviceMotionActive;
@property (readonly, nullable) NSArray<CMAccelerometerData *> *accelerometerBatch;
@property (readonly, nullable) NSArray<CMDeviceMotion *> *deviceMotionBatch;
- (void)startAccelerometerUpdates;
- (void)startAccelerometerUpdatesWithHandler:(void (^)(NSArray<CMAccelerometerData *> *_Nullable data, NSError *_Nullable error))handler NS_SWIFT_NAME(startAccelerometerUpdates(handler:));
- (void)stopAccelerometerUpdates;
- (void)startDeviceMotionUpdates;
- (void)startDeviceMotionUpdatesWithHandler:(void (^)(NSArray<CMDeviceMotion *> *_Nullable data, NSError *_Nullable error))handler NS_SWIFT_NAME(startDeviceMotionUpdates(handler:));
- (void)stopDeviceMotionUpdates;
@end
// UNDOCUMENTED: the numbers of these.
typedef NS_ENUM(NSInteger, CMFallDetectionEventUserResolution) {
  CMFallDetectionEventUserResolutionConfirmed, CMFallDetectionEventUserResolutionDismissed, CMFallDetectionEventUserResolutionRejected, CMFallDetectionEventUserResolutionUnresponsive,
} NS_SWIFT_NAME(CMFallDetectionEvent.UserResolution);
@interface CMFallDetectionEvent : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) CMFallDetectionEventUserResolution resolution;
@end
@class CMFallDetectionManager;
@protocol CMFallDetectionDelegate <NSObject>
@optional
- (void)fallDetectionManager:(CMFallDetectionManager *)fallDetectionManager didDetectEvent:(CMFallDetectionEvent *)event completionHandler:(void (^)(void))handler
    NS_SWIFT_NAME(fallDetectionManager(_:didDetect:completionHandler:));
- (void)fallDetectionManagerDidChangeAuthorization:(CMFallDetectionManager *)fallDetectionManager;
@end
@interface CMFallDetectionManager : NSObject
@property (class, nonatomic, readonly, getter=isAvailable) BOOL available;
@property (nonatomic, readonly) CMAuthorizationStatus authorizationStatus;
@property (nonatomic, weak, nullable) id<CMFallDetectionDelegate> delegate;
- (void)requestAuthorizationWithHandler:(void (^)(CMAuthorizationStatus status))handler NS_SWIFT_NAME(requestAuthorization(handler:));
@end
@interface CMTremorResult : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) NSDate *startDate, *endDate;
@property (nonatomic, readonly) float percentUnknown, percentNone, percentSlight, percentMild, percentModerate, percentStrong;
@end
@interface CMDyskineticSymptomResult : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) NSDate *startDate, *endDate;
@property (nonatomic, readonly) float percentUnlikely, percentLikely;
@end
typedef void (^CMTremorResultHandler)(NSArray<CMTremorResult *> *_Nullable tremorResult, NSError *_Nullable error);
typedef void (^CMDyskineticSymptomResultHandler)(NSArray<CMDyskineticSymptomResult *> *_Nullable dyskineticSymptomResult, NSError *_Nullable error);
@interface CMMovementDisorderManager : NSObject
+ (BOOL)isAvailable;
+ (CMAuthorizationStatus)authorizationStatus;
+ (nullable NSString *)version;
- (void)monitorKinesiasForDuration:(NSTimeInterval)duration;
- (nullable NSDate *)monitorKinesiasExpirationDate;
- (nullable NSDate *)lastProcessedDate;
- (void)queryTremorFromDate:(NSDate *)fromDate toDate:(NSDate *)toDate withHandler:(CMTremorResultHandler)handler;
- (void)queryDyskineticSymptomFromDate:(NSDate *)fromDate toDate:(NSDate *)toDate withHandler:(CMDyskineticSymptomResultHandler)handler;
@end
typedef NS_ENUM(NSInteger, CMWaterSubmersionState) {
  CMWaterSubmersionStateUnknown, CMWaterSubmersionStateNotSubmerged, CMWaterSubmersionStateSubmerged,
} NS_SWIFT_NAME(CMWaterSubmersionEvent.State);
typedef NS_ENUM(NSInteger, CMWaterSubmersionDepthState) {
  CMWaterSubmersionDepthStateUnknown, CMWaterSubmersionDepthStateNotSubmerged, CMWaterSubmersionDepthStateSubmergedShallow, CMWaterSubmersionDepthStateSubmergedDeep,
  CMWaterSubmersionDepthStateApproachingMaxDepth, CMWaterSubmersionDepthStatePastMaxDepth, CMWaterSubmersionDepthStateSensorDepthError,
} NS_SWIFT_NAME(CMWaterSubmersionMeasurement.DepthState);
@interface CMWaterSubmersionEvent : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) CMWaterSubmersionState state;
@end
@interface CMWaterSubmersionMeasurement : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly, nullable) NSMeasurement<NSUnitLength *> *depth;
@property (nonatomic, readonly, nullable) NSMeasurement<NSUnitPressure *> *pressure;
@property (nonatomic, readonly) NSMeasurement<NSUnitPressure *> *surfacePressure;
@property (nonatomic, readonly) CMWaterSubmersionDepthState submersionState;
@end
@interface CMWaterTemperature : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) NSMeasurement<NSUnitTemperature *> *temperature, *temperatureUncertainty;
@end
@class CMWaterSubmersionManager;
@protocol CMWaterSubmersionManagerDelegate <NSObject>
- (void)manager:(CMWaterSubmersionManager *)manager didUpdateEvent:(CMWaterSubmersionEvent *)event;
- (void)manager:(CMWaterSubmersionManager *)manager didUpdateMeasurement:(CMWaterSubmersionMeasurement *)measurement;
- (void)manager:(CMWaterSubmersionManager *)manager didUpdateTemperature:(CMWaterTemperature *)measurement;
- (void)manager:(CMWaterSubmersionManager *)manager errorOccurred:(NSError *)error;
@end
@interface CMWaterSubmersionManager : NSObject
@property (class, nonatomic, readonly) BOOL waterSubmersionAvailable;
@property (class, nonatomic, readonly) CMAuthorizationStatus authorizationStatus;
@property (nonatomic, weak, nullable) id<CMWaterSubmersionManagerDelegate> delegate;
@property (nonatomic, readonly, nullable) NSMeasurement<NSUnitLength *> *maximumDepth;
@end
// Values that a watch records; nothing here makes one.
typedef NS_ENUM(NSInteger, CMHighFrequencyHeartRateDataConfidence) {
  CMHighFrequencyHeartRateDataConfidenceLow, CMHighFrequencyHeartRateDataConfidenceMedium, CMHighFrequencyHeartRateDataConfidenceHigh, CMHighFrequencyHeartRateDataConfidenceHighest,
};
@interface CMHighFrequencyHeartRateData : CMLogItem
@property (nonatomic, readonly) double heartRate;
@property (nonatomic, readonly) CMHighFrequencyHeartRateDataConfidence confidence;
@property (nonatomic, readonly, nullable) NSDate *date;
@end
typedef NS_ENUM(NSInteger, CMOdometerOriginDevice) { CMOdometerOriginDeviceUnknown, CMOdometerOriginDeviceLocal, CMOdometerOriginDeviceRemote };
@interface CMOdometerData : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, strong, readonly) NSDate *startDate, *endDate, *gpsDate;
@property (nonatomic, readonly) CLLocationDistance deltaDistance, deltaAltitude;
@property (nonatomic, readonly) CLLocationAccuracy deltaDistanceAccuracy, verticalAccuracy;
@property (nonatomic, readonly) CLLocationSpeed speed;
@property (nonatomic, readonly) CLLocationSpeedAccuracy speedAccuracy;
@property (nonatomic, assign, readonly) CMOdometerOriginDevice originDevice;
@end
@interface CMRecordedDeviceMotion : CMDeviceMotion
@property (readonly) uint64_t identifier;
@property (readonly) NSDate *startDate;
@end
@interface CMRecordedPressureData : CMAmbientPressureData
@property (readonly) uint64_t identifier;
@property (readonly) NSDate *startDate;
@end
@interface CMRecordedRotationRateData : CMRotationRateData
@property (readonly) NSDate *startDate;
@end
NS_ASSUME_NONNULL_END
#endif
