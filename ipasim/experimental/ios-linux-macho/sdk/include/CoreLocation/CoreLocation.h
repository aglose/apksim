#ifndef APX_CORELOCATION_H
#define APX_CORELOCATION_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// ---- Values ----
typedef double CLLocationDegrees;
typedef double CLLocationAccuracy;
typedef double CLLocationSpeed;
typedef double CLLocationSpeedAccuracy;
typedef double CLLocationDirection;
typedef double CLLocationDirectionAccuracy;
typedef double CLLocationDistance;
typedef double CLHeadingComponentValue;
typedef struct CLLocationCoordinate2D {
  CLLocationDegrees latitude, longitude;
} CLLocationCoordinate2D;
FOUNDATION_EXPORT const CLLocationDistance kCLDistanceFilterNone, CLLocationDistanceMax;
FOUNDATION_EXPORT const NSTimeInterval CLTimeIntervalMax;
FOUNDATION_EXPORT const CLLocationDegrees kCLHeadingFilterNone;
FOUNDATION_EXPORT const CLLocationAccuracy kCLLocationAccuracyBestForNavigation, kCLLocationAccuracyBest,
    kCLLocationAccuracyNearestTenMeters, kCLLocationAccuracyHundredMeters, kCLLocationAccuracyKilometer,
    kCLLocationAccuracyThreeKilometers, kCLLocationAccuracyReduced;
FOUNDATION_EXPORT const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid;
FOUNDATION_EXPORT BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D coord);
FOUNDATION_EXPORT CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees latitude,
                                                                    CLLocationDegrees longitude);

// ---- Errors ----
FOUNDATION_EXPORT NSErrorDomain const kCLErrorDomain, CLLocationPushServiceErrorDomain;
FOUNDATION_EXPORT NSString *const kCLErrorUserInfoAlternateRegionKey;
typedef NS_ENUM(NSInteger, CLError) {
  kCLErrorLocationUnknown = 0,
  kCLErrorDenied,
  kCLErrorNetwork,
  kCLErrorHeadingFailure,
  kCLErrorRegionMonitoringDenied,
  kCLErrorRegionMonitoringFailure,
  kCLErrorRegionMonitoringSetupDelayed,
  kCLErrorRegionMonitoringResponseDelayed,
  kCLErrorGeocodeFoundNoResult,
  kCLErrorGeocodeFoundPartialResult,
  kCLErrorGeocodeCanceled,
  kCLErrorDeferredFailed,
  kCLErrorDeferredNotUpdatingLocation,
  kCLErrorDeferredAccuracyTooLow,
  kCLErrorDeferredDistanceFiltered,
  kCLErrorDeferredCanceled,
  kCLErrorRangingUnavailable,
  kCLErrorRangingFailure,
  kCLErrorPromptDeclined,
};

// ---- Places ----
// Where a location comes from, for what an app makes itself; those of this phone say nothing about it.
@interface CLLocationSourceInformation : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithSoftwareSimulationState:(BOOL)isSoftware andExternalAccessoryState:(BOOL)isAccessory;
@property (nonatomic, readonly) BOOL isSimulatedBySoftware;
@property (nonatomic, readonly) BOOL isProducedByAccessory;
@end
@interface CLFloor : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) NSInteger level;
@end
@interface CLLocation : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLatitude:(CLLocationDegrees)latitude longitude:(CLLocationDegrees)longitude;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                         timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                            course:(CLLocationDirection)course
                             speed:(CLLocationSpeed)speed
                         timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                            course:(CLLocationDirection)course
                    courseAccuracy:(CLLocationDirectionAccuracy)courseAccuracy
                             speed:(CLLocationSpeed)speed
                     speedAccuracy:(CLLocationSpeedAccuracy)speedAccuracy
                         timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                            course:(CLLocationDirection)course
                    courseAccuracy:(CLLocationDirectionAccuracy)courseAccuracy
                             speed:(CLLocationSpeed)speed
                     speedAccuracy:(CLLocationSpeedAccuracy)speedAccuracy
                         timestamp:(NSDate *)timestamp
                        sourceInfo:(CLLocationSourceInformation *)sourceInfo;
@property (nonatomic, readonly, nullable) CLLocationSourceInformation *sourceInformation;
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
@property (nonatomic, readonly) CLLocationDistance altitude;
@property (nonatomic, readonly) CLLocationDistance ellipsoidalAltitude;
@property (nonatomic, readonly) CLLocationAccuracy horizontalAccuracy;
@property (nonatomic, readonly) CLLocationAccuracy verticalAccuracy;
@property (nonatomic, readonly) CLLocationDirection course;
@property (nonatomic, readonly) CLLocationDirectionAccuracy courseAccuracy;
@property (nonatomic, readonly) CLLocationSpeed speed;
@property (nonatomic, readonly) CLLocationSpeedAccuracy speedAccuracy;
@property (nonatomic, readonly, copy) NSDate *timestamp;
@property (nonatomic, readonly, copy, nullable) CLFloor *floor;
- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location;
@end
@interface CLHeading : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) CLLocationDirection magneticHeading;
@property (nonatomic, readonly) CLLocationDirection trueHeading;
@property (nonatomic, readonly) CLLocationDirection headingAccuracy;
@property (nonatomic, readonly) CLHeadingComponentValue x, y, z;
@property (nonatomic, readonly, copy) NSDate *timestamp;
@end
typedef NS_ENUM(NSInteger, CLRegionState) { CLRegionStateUnknown, CLRegionStateInside, CLRegionStateOutside };
// What Swift's CLMonitor.Event.State stands for.
typedef NS_ENUM(NSUInteger, CLMonitoringState) {
  CLMonitoringStateUnknown = 0,
  CLMonitoringStateSatisfied,
  CLMonitoringStateUnsatisfied,
  CLMonitoringStateUnmonitored
} NS_REFINED_FOR_SWIFT;
@interface CLRegion : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic) BOOL notifyOnEntry;
@property (nonatomic) BOOL notifyOnExit;
@end
@interface CLCircularRegion : CLRegion
- (instancetype)initWithCenter:(CLLocationCoordinate2D)center
                        radius:(CLLocationDistance)radius
                    identifier:(NSString *)identifier;
@property (nonatomic, readonly) CLLocationCoordinate2D center;
@property (nonatomic, readonly) CLLocationDistance radius;
- (BOOL)containsCoordinate:(CLLocationCoordinate2D)coordinate;
@end
// ---- Conditions, and beacons: this phone hears none ----
@interface CLCondition : NSObject <NSSecureCoding, NSCopying>
@end
NS_REFINED_FOR_SWIFT
@interface CLCircularGeographicCondition : CLCondition
@property (readonly, nonatomic) CLLocationCoordinate2D center;
@property (readonly, nonatomic) CLLocationDistance radius;
- (instancetype)initWithCenter:(CLLocationCoordinate2D)center radius:(CLLocationDistance)radius;
@end
typedef uint16_t CLBeaconMajorValue;
typedef uint16_t CLBeaconMinorValue;
NS_REFINED_FOR_SWIFT
@interface CLBeaconIdentityCondition : CLCondition
@property (nonatomic, copy, readonly) NSUUID *UUID;
@property (nonatomic, copy, readonly, nullable) NSNumber *major;
@property (nonatomic, copy, readonly, nullable) NSNumber *minor;
- (instancetype)initWithUUID:(NSUUID *)uuid;
- (instancetype)initWithUUID:(NSUUID *)uuid major:(CLBeaconMajorValue)major;
- (instancetype)initWithUUID:(NSUUID *)uuid major:(CLBeaconMajorValue)major minor:(CLBeaconMinorValue)minor;
@end
@interface CLBeaconIdentityConstraint : CLBeaconIdentityCondition
@end
@interface CLBeaconRegion : CLRegion
- (instancetype)initWithUUID:(NSUUID *)uuid identifier:(NSString *)identifier;
- (instancetype)initWithUUID:(NSUUID *)uuid major:(CLBeaconMajorValue)major identifier:(NSString *)identifier;
- (instancetype)initWithUUID:(NSUUID *)uuid major:(CLBeaconMajorValue)major minor:(CLBeaconMinorValue)minor identifier:(NSString *)identifier;
- (instancetype)initWithProximityUUID:(NSUUID *)proximityUUID identifier:(NSString *)identifier;
- (instancetype)initWithProximityUUID:(NSUUID *)proximityUUID major:(CLBeaconMajorValue)major identifier:(NSString *)identifier;
- (instancetype)initWithProximityUUID:(NSUUID *)proximityUUID major:(CLBeaconMajorValue)major minor:(CLBeaconMinorValue)minor identifier:(NSString *)identifier;
- (instancetype)initWithBeaconIdentityConstraint:(CLBeaconIdentityConstraint *)beaconIdentityConstraint identifier:(NSString *)identifier;
@property (nonatomic, copy, readonly) CLBeaconIdentityConstraint *beaconIdentityConstraint;
@property (nonatomic, copy, readonly) NSUUID *UUID, *proximityUUID;
@property (nonatomic, copy, readonly, nullable) NSNumber *major, *minor;
@property (nonatomic, assign) BOOL notifyEntryStateOnDisplay;
@end
typedef NS_ENUM(NSInteger, CLProximity) { CLProximityUnknown, CLProximityImmediate, CLProximityNear, CLProximityFar };
@interface CLBeacon : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) NSUUID *UUID, *proximityUUID;
@property (nonatomic, copy, readonly) NSNumber *major, *minor;
@property (nonatomic, readonly) CLProximity proximity;
@property (nonatomic, readonly) CLLocationAccuracy accuracy;
@property (nonatomic, readonly) NSInteger rssi;
@property (nonatomic, copy, readonly) NSDate *timestamp;
@end
// A stay at a place. Moving the phone by more than a hundred metres ends one and begins the next.
@interface CLVisit : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic, readonly, copy) NSDate *arrivalDate, *departureDate;
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
@property (nonatomic, readonly) CLLocationAccuracy horizontalAccuracy;
@end
@interface CLPlacemark : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithPlacemark:(CLPlacemark *)placemark;
@property (nonatomic, readonly, copy, nullable) CLLocation *location;
@property (nonatomic, readonly, copy, nullable) CLRegion *region;
@property (nonatomic, readonly, copy, nullable) NSTimeZone *timeZone;
@property (nonatomic, readonly, copy, nullable) NSString *name, *thoroughfare, *subThoroughfare, *locality,
    *subLocality, *administrativeArea, *subAdministrativeArea, *postalCode, *ISOcountryCode, *country, *inlandWater,
    *ocean;
@property (nonatomic, readonly, copy, nullable) NSArray<NSString *> *areasOfInterest;
@end
typedef void (^CLGeocodeCompletionHandler)(NSArray<CLPlacemark *> *_Nullable placemarks, NSError *_Nullable error);
@interface CLGeocoder : NSObject  // answers kCLErrorNetwork: there is no geocoding service here
@property (nonatomic, readonly, getter=isGeocoding) BOOL geocoding;
- (void)reverseGeocodeLocation:(CLLocation *)location completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)reverseGeocodeLocation:(CLLocation *)location
               preferredLocale:(nullable NSLocale *)locale
             completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressDictionary:(NSDictionary *)addressDictionary
               completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressString:(NSString *)addressString completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressString:(NSString *)addressString
                    inRegion:(nullable CLRegion *)region
           completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressString:(NSString *)addressString
                    inRegion:(nullable CLRegion *)region
             preferredLocale:(nullable NSLocale *)locale
           completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)cancelGeocode;
@end

// ---- The manager ----
typedef NS_ENUM(int, CLAuthorizationStatus) {
  kCLAuthorizationStatusNotDetermined = 0,
  kCLAuthorizationStatusRestricted,
  kCLAuthorizationStatusDenied,
  kCLAuthorizationStatusAuthorizedAlways,
  kCLAuthorizationStatusAuthorizedWhenInUse,
  kCLAuthorizationStatusAuthorized = kCLAuthorizationStatusAuthorizedAlways,
};
typedef NS_ENUM(NSInteger, CLAccuracyAuthorization) {
  CLAccuracyAuthorizationFullAccuracy,
  CLAccuracyAuthorizationReducedAccuracy
};
typedef NS_ENUM(NSInteger, CLActivityType) {
  CLActivityTypeOther = 1,
  CLActivityTypeAutomotiveNavigation,
  CLActivityTypeFitness,
  CLActivityTypeOtherNavigation,
  CLActivityTypeAirborne,
};
typedef NS_ENUM(int, CLDeviceOrientation) {
  CLDeviceOrientationUnknown = 0,
  CLDeviceOrientationPortrait,
  CLDeviceOrientationPortraitUpsideDown,
  CLDeviceOrientationLandscapeLeft,
  CLDeviceOrientationLandscapeRight,
  CLDeviceOrientationFaceUp,
  CLDeviceOrientationFaceDown,
};
@class CLLocationManager;
@protocol CLLocationManagerDelegate <NSObject>
@optional
- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations;
- (void)locationManager:(CLLocationManager *)manager
    didUpdateToLocation:(CLLocation *)newLocation
           fromLocation:(CLLocation *)oldLocation;
- (void)locationManager:(CLLocationManager *)manager didUpdateHeading:(CLHeading *)newHeading;
- (BOOL)locationManagerShouldDisplayHeadingCalibration:(CLLocationManager *)manager;
- (void)locationManager:(CLLocationManager *)manager
      didDetermineState:(CLRegionState)state
              forRegion:(CLRegion *)region;
- (void)locationManager:(CLLocationManager *)manager didEnterRegion:(CLRegion *)region;
- (void)locationManager:(CLLocationManager *)manager didExitRegion:(CLRegion *)region;
- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error;
- (void)locationManager:(CLLocationManager *)manager
    monitoringDidFailForRegion:(nullable CLRegion *)region
                     withError:(NSError *)error;
- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status;
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager;
- (void)locationManager:(CLLocationManager *)manager didStartMonitoringForRegion:(CLRegion *)region;
- (void)locationManager:(CLLocationManager *)manager didVisit:(CLVisit *)visit;
- (void)locationManager:(CLLocationManager *)manager didRangeBeacons:(NSArray<CLBeacon *> *)beacons satisfyingConstraint:(CLBeaconIdentityConstraint *)beaconConstraint;
- (void)locationManager:(CLLocationManager *)manager didFailRangingBeaconsForConstraint:(CLBeaconIdentityConstraint *)beaconConstraint error:(NSError *)error;
- (void)locationManager:(CLLocationManager *)manager didRangeBeacons:(NSArray<CLBeacon *> *)beacons inRegion:(CLBeaconRegion *)region;
- (void)locationManager:(CLLocationManager *)manager rangingBeaconsDidFailForRegion:(CLBeaconRegion *)region withError:(NSError *)error;
- (void)locationManagerDidPauseLocationUpdates:(CLLocationManager *)manager;
- (void)locationManagerDidResumeLocationUpdates:(CLLocationManager *)manager;
- (void)locationManager:(CLLocationManager *)manager didFinishDeferredUpdatesWithError:(nullable NSError *)error;
@end
@interface CLLocationManager : NSObject
+ (CLAuthorizationStatus)authorizationStatus;
@property (nonatomic, readonly) CLAuthorizationStatus authorizationStatus;
@property (nonatomic, readonly) CLAccuracyAuthorization accuracyAuthorization;
@property (nonatomic, readonly, getter=isAuthorizedForWidgetUpdates) BOOL authorizedForWidgetUpdates;
+ (BOOL)locationServicesEnabled;
+ (BOOL)headingAvailable;
+ (BOOL)significantLocationChangeMonitoringAvailable;
+ (BOOL)isMonitoringAvailableForClass:(Class)regionClass;
+ (BOOL)isRangingAvailable;
+ (BOOL)deferredLocationUpdatesAvailable;
@property (weak, nonatomic, nullable) id<CLLocationManagerDelegate> delegate;
@property (nonatomic) CLActivityType activityType;
@property (nonatomic) CLLocationDistance distanceFilter;
@property (nonatomic) CLLocationAccuracy desiredAccuracy;
@property (nonatomic) BOOL pausesLocationUpdatesAutomatically;
@property (nonatomic) BOOL allowsBackgroundLocationUpdates;
@property (nonatomic) BOOL showsBackgroundLocationIndicator;
@property (nonatomic, readonly, copy, nullable) CLLocation *location;
@property (nonatomic) CLLocationDegrees headingFilter;
@property (nonatomic) CLDeviceOrientation headingOrientation;
@property (nonatomic, readonly, copy, nullable) CLHeading *heading;
@property (nonatomic, readonly) CLLocationDistance maximumRegionMonitoringDistance;
@property (nonatomic, readonly, copy) NSSet<__kindof CLRegion *> *monitoredRegions;
- (void)requestWhenInUseAuthorization;
- (void)requestAlwaysAuthorization;
- (void)requestTemporaryFullAccuracyAuthorizationWithPurposeKey:(NSString *)purposeKey
                                                     completion:(void (^_Nullable)(NSError *_Nullable))completion;
- (void)startUpdatingLocation;
- (void)stopUpdatingLocation;
- (void)requestLocation;
- (void)startUpdatingHeading;
- (void)stopUpdatingHeading;
- (void)dismissHeadingCalibrationDisplay;
- (void)startMonitoringSignificantLocationChanges;
- (void)stopMonitoringSignificantLocationChanges;
- (void)startMonitoringForRegion:(CLRegion *)region;
- (void)stopMonitoringForRegion:(CLRegion *)region;
- (void)requestStateForRegion:(CLRegion *)region;
- (void)startMonitoringVisits;
- (void)stopMonitoringVisits;
- (void)startRangingBeaconsSatisfyingConstraint:(CLBeaconIdentityConstraint *)constraint;
- (void)stopRangingBeaconsSatisfyingConstraint:(CLBeaconIdentityConstraint *)constraint;
- (void)startRangingBeaconsInRegion:(CLBeaconRegion *)region;
- (void)stopRangingBeaconsInRegion:(CLBeaconRegion *)region;
@property (nonatomic, readonly, copy) NSSet<CLBeaconIdentityConstraint *> *rangedBeaconConstraints;
@property (nonatomic, readonly, copy) NSSet<__kindof CLRegion *> *rangedRegions;
@end

// ---- Updates to a block ----
@interface CLUpdate : NSObject
@property (nonatomic, readonly) BOOL isStationary, stationary;
@property (nonatomic, readonly, nullable) CLLocation *location;
@property (nonatomic, readonly) BOOL authorizationDenied, authorizationDeniedGlobally, authorizationRestricted, insufficientlyInUse, locationUnavailable, accuracyLimited,
    serviceSessionRequired, authorizationRequestInProgress;
@end
typedef NS_ENUM(NSInteger, CLLiveUpdateConfiguration) {
  CLLiveUpdateConfigurationDefault,
  CLLiveUpdateConfigurationAutomotiveNavigation,
  CLLiveUpdateConfigurationOtherNavigation,
  CLLiveUpdateConfigurationFitness,
  CLLiveUpdateConfigurationAirborne
};
@interface CLLocationUpdater : NSObject
+ (nullable instancetype)liveUpdaterWithQueue:(dispatch_queue_t)queue handler:(void (^)(CLUpdate *_Nullable update))handler;
+ (nullable instancetype)liveUpdaterWithConfiguration:(CLLiveUpdateConfiguration)configuration queue:(dispatch_queue_t)queue
                                              handler:(void (^)(CLUpdate *_Nullable update))handler;
- (void)resume;
- (void)pause;
- (void)invalidate;
@end
@class CLMonitor;
NS_REFINED_FOR_SWIFT
@interface CLMonitoringEvent : NSObject <NSSecureCoding>
@property (nonatomic, readonly) NSString *identifier;
@property (nonatomic, readonly, nullable) CLCondition *refinement;
@property (nonatomic, readonly) CLMonitoringState state;
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) BOOL authorizationDenied, authorizationDeniedGlobally, authorizationRestricted, insufficientlyInUse, accuracyLimited, conditionUnsupported,
    conditionLimitExceeded, persistenceUnavailable, serviceSessionRequired, authorizationRequestInProgress;
@end
NS_REFINED_FOR_SWIFT
@interface CLMonitoringRecord : NSObject <NSSecureCoding>
@property (nonatomic, readonly) CLCondition *condition;
@property (nonatomic, readonly) CLMonitoringEvent *lastEvent;
@end
NS_REFINED_FOR_SWIFT
@interface CLMonitorConfiguration : NSObject
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) dispatch_queue_t queue;
@property (nonatomic, readonly) void (^eventHandler)(CLMonitor *monitor, CLMonitoringEvent *event);
+ (CLMonitorConfiguration *)configWithMonitorName:(NSString *)name queue:(dispatch_queue_t)queue eventHandler:(void (^)(CLMonitor *monitor, CLMonitoringEvent *event))eventHandler;
@end
// Conditions that are looked at while the app runs. What was monitored under a name is there again after the next launch.
NS_REFINED_FOR_SWIFT
@interface CLMonitor : NSObject
+ (void)requestMonitorWithConfiguration:(CLMonitorConfiguration *)config completion:(void (^)(CLMonitor *monitor))completionHandler;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSArray<NSString *> *monitoredIdentifiers;
- (void)addConditionForMonitoring:(CLCondition *)condition identifier:(NSString *)identifier;
- (void)addConditionForMonitoring:(CLCondition *)condition identifier:(NSString *)identifier assumedState:(CLMonitoringState)state;
- (void)removeConditionFromMonitoringWithIdentifier:(NSString *)identifier;
- (nullable CLMonitoringRecord *)monitoringRecordForIdentifier:(NSString *)identifier;
@end
@interface CLBackgroundActivitySessionDiagnostic : NSObject
@property (nonatomic, readonly) BOOL authorizationDenied, authorizationDeniedGlobally, authorizationRestricted, insufficientlyInUse, serviceSessionRequired, authorizationRequestInProgress;
@end
@interface CLBackgroundActivitySession : NSObject
+ (instancetype)backgroundActivitySession;
+ (instancetype)backgroundActivitySessionWithQueue:(dispatch_queue_t)queue handler:(void (^)(CLBackgroundActivitySessionDiagnostic *_Nullable diagnostic))handler;
- (void)invalidate;
@end
typedef NS_ENUM(NSInteger, CLServiceSessionAuthorizationRequirement) {
  CLServiceSessionAuthorizationRequirementNone,
  CLServiceSessionAuthorizationRequirementWhenInUse,
  CLServiceSessionAuthorizationRequirementAlways
};
@interface CLServiceSessionDiagnostic : NSObject
@property (nonatomic, readonly) BOOL authorizationDenied, authorizationDeniedGlobally, authorizationRestricted, insufficientlyInUse, serviceSessionRequired, fullAccuracyDenied,
    alwaysAuthorizationDenied, authorizationRequestInProgress;
@end
// While there is one, the user has been asked for what it needs.
@interface CLServiceSession : NSObject
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)authorizationRequirement;
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)authorizationRequirement queue:(dispatch_queue_t)queue
                                            handler:(void (^)(CLServiceSessionDiagnostic *_Nullable diagnostic))handler;
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)authorizationRequirement fullAccuracyPurposeKey:(NSString *)purposeKey;
+ (CLServiceSession *)sessionRequiringAuthorization:(CLServiceSessionAuthorizationRequirement)authorizationRequirement fullAccuracyPurposeKey:(NSString *)purposeKey
                                              queue:(dispatch_queue_t)queue handler:(void (^)(CLServiceSessionDiagnostic *_Nullable diagnostic))handler;
- (void)invalidate;
@end
NS_ASSUME_NONNULL_END
#endif
