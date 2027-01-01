// Health data in a store of our own, in the app's data (frameworks/System/HealthKit/README.md).
#ifndef HEALTHKIT_H
#define HEALTHKIT_H
#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
#import <HealthKit/HKDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class HKHealthStore, HKBiologicalSexObject, HKBloodTypeObject, HKFitzpatrickSkinTypeObject, HKWheelchairUseObject,
    HKObjectType, HKCharacteristicType, HKSampleType, HKQuantityType, HKCategoryType, HKCorrelationType,
    HKActivitySummaryType, HKAudiogramSampleType, HKElectrocardiogramType, HKSeriesType, HKClinicalType,
    HKWorkoutType, HKObject, HKSample, HKQuantitySample, HKCumulativeQuantitySample, HKDiscreteQuantitySample,
    HKCategorySample, HKCorrelation, HKQuantity, HKUnit, HKQuantitySeriesSampleBuilder, HKSeriesBuilder,
    HKSeriesSample, HKDocumentType, HKPrescriptionType, HKCumulativeQuantitySeriesSample, HKQuery, HKSampleQuery,
    HKCorrelationQuery, HKQueryDescriptor, HKQuantitySeriesSampleQuery, HKWorkoutRouteQuery,
    HKActivitySummaryQuery, HKAnchoredObjectQuery, HKQueryAnchor, HKDeletedObject, HKObserverQuery,
    HKSourceRevision, HKSource, HKDevice, HKSourceQuery, HKStatisticsQuery, HKStatisticsCollectionQuery,
    HKStatistics, HKStatisticsCollection, HKMedicationDoseEventType, HKUserAnnotatedMedicationType, HKWorkout,
    HKWorkoutActivity, HKWorkoutBuilder, HKWorkoutEvent, HKWorkoutSession, HKWorkoutConfiguration,
    HKLiveWorkoutBuilder, HKLiveWorkoutDataSource, HKActivitySummary, HKActivityMoveModeObject,
    HKWorkoutRouteBuilder, HKWorkoutRoute, HKScoredAssessmentType, HKStateOfMindType, CLLocation, UIViewController;
@protocol HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate;
static const NSUInteger HKObjectQueryNoLimit = 0;
#define HKAnchoredObjectQueryNoAnchor (0)
#define HKUnitMolarMassBloodGlucose (180.15588)  // six C, twelve H and six O by their standard weights
typedef void (^HKObserverQueryCompletionHandler)(void);

@interface HKHealthStore : NSObject
- (HKAuthorizationStatus)authorizationStatusForType:(HKObjectType *)type;
+ (BOOL)isHealthDataAvailable;
- (BOOL)supportsHealthRecords;
- (void)handleAuthorizationForExtensionWithCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@property (nonatomic, weak, nullable) UIViewController *authorizationViewControllerPresenter;
- (void)getEarliestAuthorizedSampleDateForTypes:(NSSet<HKObjectType *> *)types
    completion:(void (^)(NSDictionary<HKObjectType *,NSDate *> *_Nullable earliestDates,
        NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(earliestAuthorizedSampleDate(for:));
- (NSDate *)earliestPermittedSampleDate;
- (void)executeQuery:(HKQuery *)query;
- (void)stopQuery:(HKQuery *)query;
- (nullable HKBiologicalSexObject *)biologicalSexWithError:(NSError **)error;
- (nullable HKBloodTypeObject *)bloodTypeWithError:(NSError **)error;
- (nullable NSDate *)dateOfBirthWithError:(NSError **)error;
- (nullable NSDateComponents *)dateOfBirthComponentsWithError:(NSError **)error;
- (nullable HKFitzpatrickSkinTypeObject *)fitzpatrickSkinTypeWithError:(NSError **)error;
- (nullable HKWheelchairUseObject *)wheelchairUseWithError:(NSError **)error;
- (void)deleteObject:(HKObject *)object withCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)deleteObjects:(NSArray<HKObject *> *)objects
    withCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)deleteObjectsOfType:(HKObjectType *)objectType predicate:(NSPredicate *)predicate
    withCompletion:(void (^)(BOOL success, NSUInteger deletedObjectCount, NSError *_Nullable error))completion;
- (void)saveObject:(HKObject *)object withCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)saveObjects:(NSArray<HKObject *> *)objects
    withCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)preferredUnitsForQuantityTypes:(NSSet<HKQuantityType *> *)quantityTypes
    completion:(void (^)(NSDictionary<HKQuantityType *,HKUnit *> *preferredUnits, NSError *_Nullable error))completion;
- (void)enableBackgroundDeliveryForType:(HKObjectType *)type frequency:(HKUpdateFrequency)frequency
    withCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)disableBackgroundDeliveryForType:(HKObjectType *)type
    withCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)disableAllBackgroundDeliveryWithCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)splitTotalEnergy:(HKQuantity *)totalEnergy startDate:(NSDate *)startDate endDate:(NSDate *)endDate
    resultsHandler:(void (^)(HKQuantity *_Nullable restingEnergy, HKQuantity *_Nullable activeEnergy,
        NSError *_Nullable error))resultsHandler;
- (void)recoverActiveWorkoutSessionWithCompletion:(void (^)(HKWorkoutSession *_Nullable_result session,
        NSError *_Nullable error))completion;
@property (nonatomic, copy, nullable) void (^workoutSessionMirroringStartHandler)(HKWorkoutSession *mirroredSession);
- (void)startWatchAppWithWorkoutConfiguration:(HKWorkoutConfiguration *)workoutConfiguration
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(startWatchApp(toHandle:)) NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)pauseWorkoutSession:(HKWorkoutSession *)workoutSession;
- (void)resumeWorkoutSession:(HKWorkoutSession *)workoutSession;
- (void)recalibrateEstimatesForSampleType:(HKSampleType *)sampleType atDate:(NSDate *)date
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(recalibrateEstimates(sampleType:date:completion:)) NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (nullable HKActivityMoveModeObject *)activityMoveModeWithError:(NSError **)error;
- (void)addSamples:(NSArray<HKSample *> *)samples toWorkout:(HKWorkout *)workout
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_NAME(addSamples(_:to:))
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)startWorkoutSession:(HKWorkoutSession *)workoutSession;
- (void)endWorkoutSession:(HKWorkoutSession *)workoutSession;
@end

@interface HKHealthStore (HKAuthorization)
- (void)requestPerObjectReadAuthorizationForType:(HKObjectType *)objectType
    predicate:(nullable NSPredicate *)predicate
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)getRequestStatusForAuthorizationToShareTypes:(NSSet<HKSampleType *> *)typesToShare
    readTypes:(NSSet<HKObjectType *> *)typesToRead
    completion:(void (^)(HKAuthorizationRequestStatus requestStatus, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(statusForAuthorizationRequest(toShare:read:));
- (void)requestAuthorizationToShareTypes:(nullable NSSet<HKSampleType *> *)typesToShare
    readTypes:(nullable NSSet<HKObjectType *> *)typesToRead
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion;
@end

@interface HKBiologicalSexObject : NSObject
@property (nonatomic, readonly) HKBiologicalSex biologicalSex;
@end

@interface HKBloodTypeObject : NSObject
@property (nonatomic, readonly) HKBloodType bloodType;
@end

@interface HKFitzpatrickSkinTypeObject : NSObject
@property (nonatomic, readonly) HKFitzpatrickSkinType skinType;
@end

@interface HKWheelchairUseObject : NSObject
@property (nonatomic, readonly) HKWheelchairUse wheelchairUse;
@end

@interface HKObjectType : NSObject <NSSecureCoding, NSCopying>
+ (nullable HKQuantityType *)quantityTypeForIdentifier:(HKQuantityTypeIdentifier)identifier;
+ (nullable HKCategoryType *)categoryTypeForIdentifier:(HKCategoryTypeIdentifier)identifier;
+ (nullable HKCharacteristicType *)characteristicTypeForIdentifier:(HKCharacteristicTypeIdentifier)identifier;
+ (nullable HKCorrelationType *)correlationTypeForIdentifier:(HKCorrelationTypeIdentifier)identifier;
+ (HKWorkoutType *)workoutType;
+ (HKActivitySummaryType *)activitySummaryType;
+ (HKElectrocardiogramType *)electrocardiogramType;
+ (HKAudiogramSampleType *)audiogramSampleType;
+ (HKPrescriptionType *)visionPrescriptionType;
+ (nullable HKClinicalType *)clinicalTypeForIdentifier:(HKClinicalTypeIdentifier)identifier;
+ (nullable HKSeriesType *)seriesTypeForIdentifier:(NSString *)identifier;
+ (nullable HKDocumentType *)documentTypeForIdentifier:(HKDocumentTypeIdentifier)identifier;
@property (nonatomic, readonly) NSString *identifier;
- (BOOL)requiresPerObjectAuthorization;
+ (HKMedicationDoseEventType *)medicationDoseEventType;
+ (HKStateOfMindType *)stateOfMindType;
+ (HKUserAnnotatedMedicationType *)userAnnotatedMedicationType;
+ (HKScoredAssessmentType *)scoredAssessmentTypeForIdentifier:(HKScoredAssessmentTypeIdentifier)identifier;
@end

@interface HKCharacteristicType : HKObjectType
@end

@interface HKSampleType : HKObjectType
@property (nonatomic, readonly) BOOL isMinimumDurationRestricted;
@property (nonatomic, readonly) NSTimeInterval minimumAllowedDuration;
@property (nonatomic, readonly) BOOL isMaximumDurationRestricted;
@property (nonatomic, readonly) NSTimeInterval maximumAllowedDuration;
@property (nonatomic, readonly) BOOL allowsRecalibrationForEstimates;
@end

@interface HKQuantityType : HKSampleType
@property (nonatomic, readonly) HKQuantityAggregationStyle aggregationStyle;
- (BOOL)isCompatibleWithUnit:(HKUnit *)unit;
@end

@interface HKCategoryType : HKSampleType
@end

@interface HKCorrelationType : HKSampleType
@end

@interface HKActivitySummaryType : HKObjectType
@end

@interface HKAudiogramSampleType : HKSampleType
@end

@interface HKElectrocardiogramType : HKSampleType
@end

@interface HKSeriesType : HKSampleType
+ (instancetype)workoutRouteType;
+ (instancetype)heartbeatSeriesType;
@end

@interface HKClinicalType : HKSampleType
@end

@interface HKWorkoutType : HKSampleType
@end

@interface HKObject : NSObject <NSSecureCoding>
@property (nonatomic, readonly) NSUUID *UUID;
@property (nonatomic, copy, readonly, nullable) NSDictionary<NSString *,id> *metadata;
@property (nonatomic, readonly, nullable) HKDevice *device;
@property (nonatomic, readonly) HKSourceRevision *sourceRevision;
@property (nonatomic, readonly) HKSource *source;
@end

@interface HKSample : HKObject
@property (nonatomic, readonly) NSDate *startDate;
@property (nonatomic, readonly) NSDate *endDate;
@property (nonatomic, readonly) BOOL hasUndeterminedDuration;
@property (nonatomic, copy, readonly) HKSampleType *sampleType;
@end

@interface HKQuantitySample : HKSample
+ (instancetype)quantitySampleWithType:(HKQuantityType *)quantityType quantity:(HKQuantity *)quantity
    startDate:(NSDate *)startDate endDate:(NSDate *)endDate;
+ (instancetype)quantitySampleWithType:(HKQuantityType *)quantityType quantity:(HKQuantity *)quantity
    startDate:(NSDate *)startDate endDate:(NSDate *)endDate metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)quantitySampleWithType:(HKQuantityType *)quantityType quantity:(HKQuantity *)quantity
    startDate:(NSDate *)startDate endDate:(NSDate *)endDate device:(nullable HKDevice *)device
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
@property (nonatomic, copy, readonly) HKQuantity *quantity;
@property (nonatomic, readonly) NSInteger count;
@property (nonatomic, copy, readonly) HKQuantityType *quantityType;
@end

@interface HKCumulativeQuantitySample : HKQuantitySample
@property (nonatomic, copy, readonly) HKQuantity *sumQuantity;
@end

@interface HKDiscreteQuantitySample : HKQuantitySample
@property (nonatomic, copy, readonly) HKQuantity *averageQuantity;
@property (nonatomic, copy, readonly) HKQuantity *maximumQuantity;
@property (nonatomic, copy, readonly) HKQuantity *minimumQuantity;
@property (nonatomic, copy, readonly) HKQuantity *mostRecentQuantity;
@property (nonatomic, copy, readonly) NSDateInterval *mostRecentQuantityDateInterval;
@end

@interface HKCategorySample : HKSample
+ (instancetype)categorySampleWithType:(HKCategoryType *)type value:(NSInteger)value startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate;
+ (instancetype)categorySampleWithType:(HKCategoryType *)type value:(NSInteger)value startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)categorySampleWithType:(HKCategoryType *)type value:(NSInteger)value startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate device:(nullable HKDevice *)device
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
@property (nonatomic, readonly) HKCategoryType *categoryType;
@property (nonatomic, readonly) NSInteger value;
@end

@interface HKCorrelation : HKSample
+ (instancetype)correlationWithType:(HKCorrelationType *)correlationType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate objects:(NSSet<HKSample *> *)objects;
+ (instancetype)correlationWithType:(HKCorrelationType *)correlationType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate objects:(NSSet<HKSample *> *)objects
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)correlationWithType:(HKCorrelationType *)correlationType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate objects:(NSSet<HKSample *> *)objects device:(nullable HKDevice *)device
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
@property (nonatomic, readonly) HKCorrelationType *correlationType;
@property (nonatomic, copy, readonly) NSSet<__kindof HKSample *> *objects;
- (NSSet<__kindof HKSample *> *)objectsForType:(HKObjectType *)objectType;
@end

@interface HKQuantity : NSObject <NSSecureCoding, NSCopying>
+ (instancetype)quantityWithUnit:(HKUnit *)unit doubleValue:(double)value;
- (BOOL)isCompatibleWithUnit:(HKUnit *)unit;
- (double)doubleValueForUnit:(HKUnit *)unit;
- (NSComparisonResult)compare:(HKQuantity *)quantity;
@end

@interface HKUnit : NSObject <NSSecureCoding, NSCopying>
+ (instancetype)unitFromString:(NSString *)string;
@property (nonatomic, readonly) NSString *unitString;
- (BOOL)isNull;
+ (NSEnergyFormatterUnit)energyFormatterUnitFromUnit:(HKUnit *)unit;
+ (instancetype)unitFromEnergyFormatterUnit:(NSEnergyFormatterUnit)energyFormatterUnit;
+ (NSLengthFormatterUnit)lengthFormatterUnitFromUnit:(HKUnit *)unit;
+ (instancetype)unitFromLengthFormatterUnit:(NSLengthFormatterUnit)lengthFormatterUnit;
+ (NSMassFormatterUnit)massFormatterUnitFromUnit:(HKUnit *)unit;
+ (instancetype)unitFromMassFormatterUnit:(NSMassFormatterUnit)massFormatterUnit;
+ (instancetype)gramUnit;
+ (instancetype)gramUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)ounceUnit;
+ (instancetype)poundUnit;
+ (instancetype)stoneUnit;
+ (instancetype)moleUnitWithMolarMass:(double)gramsPerMole;
+ (instancetype)moleUnitWithMetricPrefix:(HKMetricPrefix)prefix molarMass:(double)gramsPerMole;
+ (instancetype)meterUnit;
+ (instancetype)meterUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)inchUnit;
+ (instancetype)footUnit;
+ (instancetype)yardUnit;
+ (instancetype)mileUnit;
+ (instancetype)literUnit;
+ (instancetype)literUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)fluidOunceUSUnit;
+ (instancetype)fluidOunceImperialUnit;
+ (instancetype)cupUSUnit;
+ (instancetype)cupImperialUnit;
+ (instancetype)pintUSUnit;
+ (instancetype)pintImperialUnit;
+ (instancetype)pascalUnit;
+ (instancetype)pascalUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)millimeterOfMercuryUnit;
+ (instancetype)inchesOfMercuryUnit;
+ (instancetype)centimeterOfWaterUnit;
+ (instancetype)atmosphereUnit;
+ (instancetype)decibelAWeightedSoundPressureLevelUnit;
+ (instancetype)secondUnit;
+ (instancetype)secondUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)minuteUnit;
+ (instancetype)hourUnit;
+ (instancetype)dayUnit;
+ (instancetype)jouleUnit;
+ (instancetype)jouleUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)kilocalorieUnit;
+ (instancetype)largeCalorieUnit;
+ (instancetype)smallCalorieUnit;
+ (instancetype)calorieUnit;
+ (instancetype)wattUnit;
+ (instancetype)wattUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)degreeCelsiusUnit;
+ (instancetype)degreeFahrenheitUnit;
+ (instancetype)kelvinUnit;
+ (instancetype)decibelHearingLevelUnit;
+ (instancetype)hertzUnit;
+ (instancetype)hertzUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)diopterUnit;
+ (instancetype)prismDiopterUnit;
+ (instancetype)degreeAngleUnit;
+ (instancetype)radianAngleUnit;
+ (instancetype)radianAngleUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)siemenUnit;
+ (instancetype)siemenUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)voltUnit;
+ (instancetype)voltUnitWithMetricPrefix:(HKMetricPrefix)prefix;
+ (instancetype)internationalUnit NS_SWIFT_NAME(internationalUnit());
+ (instancetype)countUnit;
+ (instancetype)percentUnit;
- (HKUnit *)unitMultipliedByUnit:(HKUnit *)unit;
- (HKUnit *)unitDividedByUnit:(HKUnit *)unit;
- (HKUnit *)unitRaisedToPower:(NSInteger)power;
- (HKUnit *)reciprocalUnit;
+ (instancetype)appleEffortScoreUnit;
+ (instancetype)luxUnit;
+ (instancetype)luxUnitWithMetricPrefix:(HKMetricPrefix)prefix;
@end

@interface HKQuantitySeriesSampleBuilder : NSObject
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore quantityType:(HKQuantityType *)quantityType
    startDate:(NSDate *)startDate device:(nullable HKDevice *)device
    NS_SWIFT_NAME(init(healthStore:quantityType:startDate:device:));
@property (nonatomic, copy, readonly) HKQuantityType *quantityType;
@property (nonatomic, copy, readonly) NSDate *startDate;
@property (nonatomic, copy, readonly, nullable) HKDevice *device;
- (BOOL)insertQuantity:(HKQuantity *)quantity date:(NSDate *)date error:(NSError **)error
    NS_SWIFT_NAME(insert(_:at:));
- (BOOL)insertQuantity:(HKQuantity *)quantity dateInterval:(NSDateInterval *)dateInterval error:(NSError **)error
    NS_SWIFT_NAME(insert(_:for:));
- (void)discard;
- (void)finishSeriesWithMetadata:(nullable NSDictionary<NSString *,id> *)metadata
    completion:(void (^)(NSArray<__kindof HKQuantitySample *> *_Nullable samples, NSError *_Nullable error))completion
    NS_SWIFT_NAME(finishSeries(metadata:completion:));
- (void)finishSeriesWithMetadata:(nullable NSDictionary<NSString *,id> *)metadata endDate:(nullable NSDate *)endDate
    completion:(void (^)(NSArray<__kindof HKQuantitySample *> *_Nullable samples, NSError *_Nullable error))completion
    NS_SWIFT_NAME(finishSeries(metadata:endDate:completion:));
@end

@interface HKSeriesBuilder : NSObject
- (void)discard;
@end

@interface HKSeriesSample : HKSample
@property (nonatomic, readonly) NSUInteger count;
@end

@interface HKDocumentType : HKSampleType
@end

@interface HKPrescriptionType : HKSampleType
@end

@interface HKCumulativeQuantitySeriesSample : HKCumulativeQuantitySample
@property (nonatomic, copy, readonly) HKQuantity *sum;
@end

@interface HKQuery : NSObject
@property (nonatomic, readonly, nullable) NSPredicate *predicate;
@property (nonatomic, readonly, nullable) HKObjectType *objectType;
@property (nonatomic, readonly, nullable) HKSampleType *sampleType;
@end

@interface HKQuery (HKPredicates)
+ (NSPredicate *)predicateForObjectWithUUID:(NSUUID *)UUID;
+ (NSPredicate *)predicateForObjectsWithUUIDs:(NSSet<NSUUID *> *)UUIDs;
+ (NSPredicate *)predicateForObjectsFromSource:(HKSource *)source;
+ (NSPredicate *)predicateForObjectsFromSources:(NSSet<HKSource *> *)sources;
+ (NSPredicate *)predicateForObjectsFromDevices:(NSSet<HKDevice *> *)devices;
+ (NSPredicate *)predicateForObjectsWithDeviceProperty:(NSString *)key
    allowedValues:(NSSet<NSString *> *)allowedValues;
+ (NSPredicate *)predicateForObjectsFromSourceRevisions:(NSSet<HKSourceRevision *> *)sourceRevisions;
+ (NSPredicate *)predicateForObjectsWithMetadataKey:(NSString *)key;
+ (NSPredicate *)predicateForObjectsWithMetadataKey:(NSString *)key allowedValues:(NSArray *)allowedValues;
+ (NSPredicate *)predicateForObjectsWithMetadataKey:(NSString *)key operatorType:(NSPredicateOperatorType)operatorType
    value:(id)value;
+ (NSPredicate *)predicateForObjectsWithNoCorrelation;
+ (NSPredicate *)predicateForSamplesWithStartDate:(nullable NSDate *)startDate endDate:(nullable NSDate *)endDate
    options:(HKQueryOptions)options;
+ (NSPredicate *)predicateForQuantitySamplesWithOperatorType:(NSPredicateOperatorType)operatorType
    quantity:(HKQuantity *)quantity;
+ (NSPredicate *)predicateForCategorySamplesWithOperatorType:(NSPredicateOperatorType)operatorType
    value:(NSInteger)value;
+ (NSPredicate *)predicateForObjectsFromWorkout:(HKWorkout *)workout;
+ (NSPredicate *)predicateForWorkoutsWithWorkoutActivityType:(HKWorkoutActivityType)workoutActivityType;
+ (NSPredicate *)predicateForWorkoutsWithActivityPredicate:(NSPredicate *)activityPredicate
    NS_SWIFT_NAME(predicateForWorkouts(activityPredicate:));
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    duration:(NSTimeInterval)duration;
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType averageQuantity:(HKQuantity *)averageQuantity
    NS_SWIFT_NAME(predicateForWorkouts(operatorType:quantityType:averageQuantity:));
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType maximumQuantity:(HKQuantity *)maximumQuantity
    NS_SWIFT_NAME(predicateForWorkouts(operatorType:quantityType:maximumQuantity:));
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType minimumQuantity:(HKQuantity *)minimumQuantity
    NS_SWIFT_NAME(predicateForWorkouts(operatorType:quantityType:minimumQuantity:));
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType sumQuantity:(HKQuantity *)sumQuantity
    NS_SWIFT_NAME(predicateForWorkouts(operatorType:quantityType:sumQuantity:));
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    totalDistance:(HKQuantity *)totalDistance;
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    totalEnergyBurned:(HKQuantity *)totalEnergyBurned;
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    totalFlightsClimbed:(HKQuantity *)totalFlightsClimbed;
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)operatorType
    totalSwimmingStrokeCount:(HKQuantity *)totalSwimmingStrokeCount;
+ (NSPredicate *)predicateForWorkoutActivitiesWithWorkoutActivityType:(HKWorkoutActivityType)workoutActivityType
    NS_SWIFT_NAME(predicateForWorkoutActivities(workoutActivityType:));
+ (NSPredicate *)predicateForWorkoutActivitiesWithOperatorType:(NSPredicateOperatorType)operatorType
    duration:(NSTimeInterval)duration NS_SWIFT_NAME(predicateForWorkoutActivities(operatorType:duration:));
+ (NSPredicate *)predicateForWorkoutActivitiesWithStartDate:(nullable NSDate *)startDate
    endDate:(nullable NSDate *)endDate options:(HKQueryOptions)options
    NS_SWIFT_NAME(predicateForWorkoutActivities(start:end:options:));
+ (NSPredicate *)predicateForWorkoutActivitiesWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType averageQuantity:(HKQuantity *)averageQuantity
    NS_SWIFT_NAME(predicateForWorkoutActivities(operatorType:quantityType:averageQuantity:));
+ (NSPredicate *)predicateForWorkoutActivitiesWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType maximumQuantity:(HKQuantity *)maximumQuantity
    NS_SWIFT_NAME(predicateForWorkoutActivities(operatorType:quantityType:maximumQuantity:));
+ (NSPredicate *)predicateForWorkoutActivitiesWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType minimumQuantity:(HKQuantity *)minimumQuantity
    NS_SWIFT_NAME(predicateForWorkoutActivities(operatorType:quantityType:minimumQuantity:));
+ (NSPredicate *)predicateForWorkoutActivitiesWithOperatorType:(NSPredicateOperatorType)operatorType
    quantityType:(HKQuantityType *)quantityType sumQuantity:(HKQuantity *)sumQuantity
    NS_SWIFT_NAME(predicateForWorkoutActivities(operatorType:quantityType:sumQuantity:));
+ (NSPredicate *)predicateForActivitySummaryWithDateComponents:(NSDateComponents *)dateComponents;
+ (NSPredicate *)predicateForActivitySummariesBetweenStartDateComponents:(NSDateComponents *)startDateComponents
    endDateComponents:(NSDateComponents *)endDateComponents;
+ (NSPredicate *)predicateForCategorySamplesEqualToValues:(NSSet<NSNumber *> *)values;
@end

@interface HKSampleQuery : HKQuery
- (instancetype)initWithSampleType:(HKSampleType *)sampleType predicate:(nullable NSPredicate *)predicate
    limit:(NSUInteger)limit sortDescriptors:(nullable NSArray<NSSortDescriptor *> *)sortDescriptors
    resultsHandler:(void (^)(HKSampleQuery *query, NSArray<__kindof HKSample *> *_Nullable results,
        NSError *_Nullable error))resultsHandler;
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)queryDescriptors limit:(NSInteger)limit
    resultsHandler:(void (^)(HKSampleQuery *query, NSArray<__kindof HKSample *> *_Nullable results,
        NSError *_Nullable error))resultsHandler;
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)queryDescriptors limit:(NSInteger)limit
    sortDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors
    resultsHandler:(void (^)(HKSampleQuery *query, NSArray<__kindof HKSample *> *_Nullable results,
        NSError *_Nullable error))resultsHandler;
@property (nonatomic, readonly) NSUInteger limit;
@property (nonatomic, copy, readonly, nullable) NSArray<NSSortDescriptor *> *sortDescriptors;
@end

@interface HKCorrelationQuery : HKQuery
- (instancetype)initWithType:(HKCorrelationType *)correlationType predicate:(nullable NSPredicate *)predicate
    samplePredicates:(nullable NSDictionary<HKSampleType *,NSPredicate *> *)samplePredicates
    completion:(void (^)(HKCorrelationQuery *query, NSArray<HKCorrelation *> *_Nullable correlations,
        NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) HKCorrelationType *correlationType;
@property (nonatomic, copy, readonly, nullable) NSDictionary<__kindof HKSampleType *,NSPredicate *> *samplePredicates;
@end

@interface HKQueryDescriptor : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithSampleType:(HKSampleType *)sampleType predicate:(nullable NSPredicate *)predicate;
@property (nonatomic, copy, readonly, nullable) NSPredicate *predicate;
@property (nonatomic, copy, readonly) HKSampleType *sampleType;
@end

@interface HKQuantitySeriesSampleQuery : HKQuery
- (instancetype)initWithQuantityType:(HKQuantityType *)quantityType predicate:(nullable NSPredicate *)predicate
    quantityHandler:(void (^)(HKQuantitySeriesSampleQuery *query, HKQuantity *_Nullable quantity,
        NSDateInterval *_Nullable dateInterval, HKQuantitySample *_Nullable quantitySample, BOOL done,
        NSError *_Nullable error))quantityHandler;
@property (nonatomic) BOOL includeSample;
@property (nonatomic) BOOL orderByQuantitySampleStartDate;
- (instancetype)initWithSample:(HKQuantitySample *)quantitySample
    quantityHandler:(void (^)(HKQuantitySeriesSampleQuery *query, HKQuantity *_Nullable quantity,
        NSDate *_Nullable date, BOOL done, NSError *_Nullable error))quantityHandler;
@end

@interface HKWorkoutRouteQuery : HKQuery
- (instancetype)initWithRoute:(HKWorkoutRoute *)workoutRoute
    dataHandler:(void (^)(HKWorkoutRouteQuery *query, NSArray<CLLocation *> *_Nullable routeData, BOOL done,
        NSError *_Nullable error))dataHandler;
- (instancetype)initWithRoute:(HKWorkoutRoute *)workoutRoute dateInterval:(NSDateInterval *)dateInterval
    dataHandler:(void (^)(HKWorkoutRouteQuery *query, NSArray<CLLocation *> *_Nullable routeData, BOOL done,
        NSError *_Nullable error))dataHandler;
@end

@interface HKActivitySummaryQuery : HKQuery
- (instancetype)initWithPredicate:(nullable NSPredicate *)predicate
    resultsHandler:(void (^)(HKActivitySummaryQuery *query,
        NSArray<HKActivitySummary *> *_Nullable activitySummaries, NSError *_Nullable error))handler;
@property (nonatomic, copy, nullable) void (^updateHandler)(HKActivitySummaryQuery *query,
        NSArray<HKActivitySummary *> *_Nullable updatedActivitySummaries, NSError *_Nullable error);
@end

@interface HKAnchoredObjectQuery : HKQuery
- (instancetype)initWithType:(HKSampleType *)type predicate:(nullable NSPredicate *)predicate
    anchor:(nullable HKQueryAnchor *)anchor limit:(NSUInteger)limit
    resultsHandler:(void (^)(HKAnchoredObjectQuery *query, NSArray<__kindof HKSample *> *_Nullable sampleObjects,
        NSArray<HKDeletedObject *> *_Nullable deletedObjects, HKQueryAnchor *_Nullable newAnchor,
        NSError *_Nullable error))handler;
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)queryDescriptors
    anchor:(nullable HKQueryAnchor *)anchor limit:(NSInteger)limit
    resultsHandler:(void (^)(HKAnchoredObjectQuery *query, NSArray<__kindof HKSample *> *_Nullable sampleObjects,
        NSArray<HKDeletedObject *> *_Nullable deletedObjects, HKQueryAnchor *_Nullable newAnchor,
        NSError *_Nullable error))handler;
- (instancetype)initWithType:(HKSampleType *)type predicate:(nullable NSPredicate *)predicate
    anchor:(NSUInteger)anchor limit:(NSUInteger)limit
    completionHandler:(void (^)(HKAnchoredObjectQuery *query, NSArray<__kindof HKSample *> *_Nullable results,
        NSUInteger newAnchor, NSError *_Nullable error))handler;
@property (nonatomic, copy, nullable) void (^updateHandler)(HKAnchoredObjectQuery *query,
        NSArray<__kindof HKSample *> *_Nullable addedObjects, NSArray<HKDeletedObject *> *_Nullable deletedObjects,
        HKQueryAnchor *_Nullable newAnchor, NSError *_Nullable error);
@end

@interface HKQueryAnchor : NSObject <NSSecureCoding, NSCopying>
+ (instancetype)anchorFromValue:(NSUInteger)value;
@end

@interface HKDeletedObject : NSObject <NSSecureCoding>
@property (nonatomic, readonly) NSUUID *UUID;
@property (nonatomic, copy, readonly, nullable) NSDictionary<NSString *,id> *metadata;
@end

@interface HKObserverQuery : HKQuery
- (instancetype)initWithSampleType:(HKSampleType *)sampleType predicate:(nullable NSPredicate *)predicate
    updateHandler:(void (^)(HKObserverQuery *query, HKObserverQueryCompletionHandler completionHandler,
        NSError *_Nullable error))updateHandler;
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)queryDescriptors
    updateHandler:(void (^)(HKObserverQuery *query, NSSet<HKSampleType *> *_Nullable sampleTypesAdded,
        HKObserverQueryCompletionHandler completionHandler, NSError *_Nullable error))updateHandler;
@end

@interface HKSourceRevision : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithSource:(HKSource *)source version:(nullable NSString *)version;
- (instancetype)initWithSource:(HKSource *)source version:(nullable NSString *)version
    productType:(nullable NSString *)productType
    operatingSystemVersion:(NSOperatingSystemVersion)operatingSystemVersion;
@property (nonatomic, readonly) HKSource *source;
@property (nonatomic, readonly, nullable) NSString *version;
@property (nonatomic, readonly) NSOperatingSystemVersion operatingSystemVersion;
@property (nonatomic, copy, readonly, nullable) NSString *productType;
@end

@interface HKSource : NSObject <NSSecureCoding, NSCopying>
+ (HKSource *)defaultSource;
@property (nonatomic, readonly) NSString *bundleIdentifier;
@property (nonatomic, readonly) NSString *name;
@end

@interface HKDevice : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithName:(nullable NSString *)name manufacturer:(nullable NSString *)manufacturer
    model:(nullable NSString *)model hardwareVersion:(nullable NSString *)hardwareVersion
    firmwareVersion:(nullable NSString *)firmwareVersion softwareVersion:(nullable NSString *)softwareVersion
    localIdentifier:(nullable NSString *)localIdentifier UDIDeviceIdentifier:(nullable NSString *)UDIDeviceIdentifier;
+ (HKDevice *)localDevice;
@property (nonatomic, readonly, nullable) NSString *UDIDeviceIdentifier;
@property (nonatomic, readonly, nullable) NSString *firmwareVersion;
@property (nonatomic, readonly, nullable) NSString *hardwareVersion;
@property (nonatomic, readonly, nullable) NSString *localIdentifier;
@property (nonatomic, readonly, nullable) NSString *manufacturer;
@property (nonatomic, readonly, nullable) NSString *model;
@property (nonatomic, readonly, nullable) NSString *name;
@property (nonatomic, readonly, nullable) NSString *softwareVersion;
@end

@interface HKSourceQuery : HKQuery
- (instancetype)initWithSampleType:(HKSampleType *)sampleType samplePredicate:(nullable NSPredicate *)objectPredicate
    completionHandler:(void (^)(HKSourceQuery *query, NSSet<HKSource *> *_Nullable sources,
        NSError *_Nullable error))completionHandler;
@end

@interface HKStatisticsQuery : HKQuery
- (instancetype)initWithQuantityType:(HKQuantityType *)quantityType
    quantitySamplePredicate:(nullable NSPredicate *)quantitySamplePredicate options:(HKStatisticsOptions)options
    completionHandler:(void (^)(HKStatisticsQuery *query, HKStatistics *_Nullable result,
        NSError *_Nullable error))handler;
@end

@interface HKStatisticsCollectionQuery : HKQuery
- (instancetype)initWithQuantityType:(HKQuantityType *)quantityType
    quantitySamplePredicate:(nullable NSPredicate *)quantitySamplePredicate options:(HKStatisticsOptions)options
    anchorDate:(NSDate *)anchorDate intervalComponents:(NSDateComponents *)intervalComponents;
@property (nonatomic, copy, nullable) void (^initialResultsHandler)(HKStatisticsCollectionQuery *query,
        HKStatisticsCollection *_Nullable result, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^statisticsUpdateHandler)(HKStatisticsCollectionQuery *query,
        HKStatistics *_Nullable statistics, HKStatisticsCollection *_Nullable collection, NSError *_Nullable error);
@property (nonatomic, readonly) NSDate *anchorDate;
@property (nonatomic, copy, readonly) NSDateComponents *intervalComponents;
@property (nonatomic, readonly) HKStatisticsOptions options;
@end

@interface HKStatistics : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic, readonly) NSDate *startDate;
@property (nonatomic, readonly) NSDate *endDate;
@property (nonatomic, readonly) HKQuantityType *quantityType;
@property (nonatomic, readonly, nullable) NSArray<HKSource *> *sources;
- (nullable HKQuantity *)averageQuantity;
- (nullable HKQuantity *)averageQuantityForSource:(HKSource *)source;
- (nullable HKQuantity *)maximumQuantity;
- (nullable HKQuantity *)maximumQuantityForSource:(HKSource *)source;
- (nullable HKQuantity *)minimumQuantity;
- (nullable HKQuantity *)minimumQuantityForSource:(HKSource *)source;
- (nullable HKQuantity *)sumQuantity;
- (nullable HKQuantity *)sumQuantityForSource:(HKSource *)source;
- (nullable HKQuantity *)duration;
- (nullable HKQuantity *)durationForSource:(HKSource *)source;
- (nullable HKQuantity *)mostRecentQuantity;
- (nullable HKQuantity *)mostRecentQuantityForSource:(HKSource *)source;
- (nullable NSDateInterval *)mostRecentQuantityDateInterval;
- (nullable NSDateInterval *)mostRecentQuantityDateIntervalForSource:(HKSource *)source;
@end

@interface HKStatisticsCollection : NSObject
- (NSArray<HKStatistics *> *)statistics;
- (nullable HKStatistics *)statisticsForDate:(NSDate *)date;
- (void)enumerateStatisticsFromDate:(NSDate *)startDate toDate:(NSDate *)endDate
    withBlock:(void (^)(HKStatistics *result, BOOL *stop))block;
- (NSSet<HKSource *> *)sources;
@end

@interface HKMedicationDoseEventType : HKSampleType
@end

@interface HKUserAnnotatedMedicationType : HKObjectType
@end

@interface HKWorkout : HKSample
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)workoutActivityType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate;
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)workoutActivityType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate duration:(NSTimeInterval)duration
    totalEnergyBurned:(nullable HKQuantity *)totalEnergyBurned totalDistance:(nullable HKQuantity *)totalDistance
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)workoutActivityType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate workoutEvents:(nullable NSArray<HKWorkoutEvent *> *)workoutEvents
    totalEnergyBurned:(nullable HKQuantity *)totalEnergyBurned totalDistance:(nullable HKQuantity *)totalDistance
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)workoutActivityType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate duration:(NSTimeInterval)duration
    totalEnergyBurned:(nullable HKQuantity *)totalEnergyBurned totalDistance:(nullable HKQuantity *)totalDistance
    device:(nullable HKDevice *)device metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)workoutActivityType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate workoutEvents:(nullable NSArray<HKWorkoutEvent *> *)workoutEvents
    totalEnergyBurned:(nullable HKQuantity *)totalEnergyBurned totalDistance:(nullable HKQuantity *)totalDistance
    device:(nullable HKDevice *)device metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)workoutActivityType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate workoutEvents:(nullable NSArray<HKWorkoutEvent *> *)workoutEvents
    totalEnergyBurned:(nullable HKQuantity *)totalEnergyBurned totalDistance:(nullable HKQuantity *)totalDistance
    totalFlightsClimbed:(nullable HKQuantity *)totalFlightsClimbed device:(nullable HKDevice *)device
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)workoutActivityType startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate workoutEvents:(nullable NSArray<HKWorkoutEvent *> *)workoutEvents
    totalEnergyBurned:(nullable HKQuantity *)totalEnergyBurned totalDistance:(nullable HKQuantity *)totalDistance
    totalSwimmingStrokeCount:(nullable HKQuantity *)totalSwimmingStrokeCount device:(nullable HKDevice *)device
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly) HKWorkoutActivityType workoutActivityType;
@property (nonatomic, copy, readonly) NSArray<HKWorkoutActivity *> *workoutActivities;
@property (nonatomic, copy, readonly, nullable) NSArray<HKWorkoutEvent *> *workoutEvents;
- (nullable HKStatistics *)statisticsForType:(HKQuantityType *)quantityType;
@property (nonatomic, copy, readonly) NSDictionary<HKQuantityType *,HKStatistics *> *allStatistics;
@property (nonatomic, readonly, nullable) HKQuantity *totalDistance;
@property (nonatomic, readonly, nullable) HKQuantity *totalEnergyBurned;
@property (nonatomic, readonly, nullable) HKQuantity *totalFlightsClimbed;
@property (nonatomic, readonly, nullable) HKQuantity *totalSwimmingStrokeCount;
@end

@interface HKWorkoutActivity : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithWorkoutConfiguration:(HKWorkoutConfiguration *)workoutConfiguration
    startDate:(NSDate *)startDate endDate:(nullable NSDate *)endDate
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
@property (nonatomic, copy, readonly) NSUUID *UUID;
@property (nonatomic, copy, readonly) NSDate *startDate;
@property (nonatomic, copy, readonly, nullable) NSDate *endDate;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, copy, readonly) NSDictionary<HKQuantityType *,HKStatistics *> *allStatistics;
- (nullable HKStatistics *)statisticsForType:(HKQuantityType *)quantityType;
@property (nonatomic, copy, readonly, nullable) NSDictionary<NSString *,id> *metadata;
@property (nonatomic, copy, readonly) HKWorkoutConfiguration *workoutConfiguration;
@property (nonatomic, copy, readonly) NSArray<HKWorkoutEvent *> *workoutEvents;
@end

@interface HKWorkoutBuilder : NSObject
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore configuration:(HKWorkoutConfiguration *)configuration
    device:(nullable HKDevice *)device;
@property (nonatomic, copy, readonly, nullable) HKDevice *device;
@property (nonatomic, copy, readonly) HKWorkoutConfiguration *workoutConfiguration;
- (void)beginCollectionWithStartDate:(NSDate *)startDate
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_NAME(beginCollection(at:))
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@property (nonatomic, copy, readonly, nullable) NSDate *startDate;
- (NSTimeInterval)elapsedTimeAtDate:(NSDate *)date;
- (void)addSamples:(NSArray<HKSample *> *)samples
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_NAME(addSamples(_:))
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (nullable HKSeriesBuilder *)seriesBuilderForType:(HKSeriesType *)seriesType;
- (nullable HKStatistics *)statisticsForType:(HKQuantityType *)quantityType;
- (void)addMetadata:(NSDictionary<NSString *,id> *)metadata
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@property (nonatomic, copy, readonly) NSDictionary<NSString *,id> *metadata;
- (void)addWorkoutEvents:(NSArray<HKWorkoutEvent *> *)workoutEvents
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@property (nonatomic, copy, readonly) NSArray<HKWorkoutEvent *> *workoutEvents;
- (void)addWorkoutActivity:(HKWorkoutActivity *)workoutActivity
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)updateActivityWithUUID:(NSUUID *)UUID addMedatata:(NSDictionary<NSString *,id> *)metadata
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(updateActivity(uuid:adding:completion:)) NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)updateActivityWithUUID:(NSUUID *)UUID endDate:(NSDate *)endDate
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(updateActivity(uuid:end:completion:)) NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@property (nonatomic, copy, readonly) NSArray<HKWorkoutActivity *> *workoutActivities;
- (void)endCollectionWithEndDate:(NSDate *)endDate
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_NAME(endCollection(at:))
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@property (nonatomic, copy, readonly, nullable) NSDate *endDate;
- (void)finishWorkoutWithCompletion:(void (^)(HKWorkout *_Nullable_result workout, NSError *_Nullable error))completion;
- (void)discardWorkout;
@property (nonatomic, copy, readonly) NSDictionary<HKQuantityType *,HKStatistics *> *allStatistics;
@end

@interface HKWorkoutEvent : NSObject <NSSecureCoding, NSCopying>
+ (instancetype)workoutEventWithType:(HKWorkoutEventType)type dateInterval:(NSDateInterval *)dateInterval
    metadata:(nullable NSDictionary<NSString *,id> *)metadata;
@property (nonatomic, copy, readonly) NSDateInterval *dateInterval;
@property (nonatomic, readonly) HKWorkoutEventType type;
@property (nonatomic, copy, readonly, nullable) NSDictionary<NSString *,id> *metadata;
+ (instancetype)workoutEventWithType:(HKWorkoutEventType)type date:(NSDate *)date;
+ (instancetype)workoutEventWithType:(HKWorkoutEventType)type date:(NSDate *)date
    metadata:(NSDictionary<NSString *,id> *)metadata;
@property (nonatomic, copy, readonly) NSDate *date;
@end

@interface HKWorkoutSession : NSObject
- (nullable instancetype)initWithHealthStore:(HKHealthStore *)healthStore
    configuration:(HKWorkoutConfiguration *)workoutConfiguration error:(NSError **)error;
@property (nonatomic, weak, nullable) id<HKWorkoutSessionDelegate> delegate;
- (HKLiveWorkoutBuilder *)associatedWorkoutBuilder;
- (void)prepare;
- (void)startActivityWithDate:(nullable NSDate *)date;
- (void)pause;
- (void)resume;
- (void)stopActivityWithDate:(nullable NSDate *)date;
- (void)end;
- (void)startMirroringToCompanionDeviceWithCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)stopMirroringToCompanionDeviceWithCompletion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)sendDataToRemoteWorkoutSession:(NSData *)data
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(sendToRemoteWorkoutSession(data:completion:)) NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@property (nonatomic, copy, readonly) HKWorkoutConfiguration *workoutConfiguration;
@property (nonatomic, readonly, nullable) NSDate *endDate;
@property (nonatomic, readonly, nullable) NSDate *startDate;
@property (nonatomic, readonly) HKWorkoutSessionState state;
@property (nonatomic, readonly) HKWorkoutSessionType type;
@property (nonatomic, readonly) HKWorkoutActivityType activityType;
@property (nonatomic, readonly) HKWorkoutSessionLocationType locationType;
@property (nonatomic, copy, readonly) HKWorkoutActivity *currentActivity;
- (void)beginNewActivityWithConfiguration:(HKWorkoutConfiguration *)workoutConfiguration date:(NSDate *)date
    metadata:(nullable NSDictionary<NSString *,id> *)metadata
    NS_SWIFT_NAME(beginNewActivity(configuration:date:metadata:));
- (void)endCurrentActivityOnDate:(NSDate *)date;
- (instancetype)initWithActivityType:(HKWorkoutActivityType)activityType
    locationType:(HKWorkoutSessionLocationType)locationType;
- (nullable instancetype)initWithConfiguration:(HKWorkoutConfiguration *)workoutConfiguration error:(NSError **)error;
@end

@protocol HKWorkoutSessionDelegate <NSObject>
- (void)workoutSession:(HKWorkoutSession *)workoutSession didChangeToState:(HKWorkoutSessionState)toState
    fromState:(HKWorkoutSessionState)fromState date:(NSDate *)date;
- (void)workoutSession:(HKWorkoutSession *)workoutSession didFailWithError:(NSError *)error;
@optional
- (void)workoutSession:(HKWorkoutSession *)workoutSession didGenerateEvent:(HKWorkoutEvent *)event;
- (void)workoutSession:(HKWorkoutSession *)workoutSession
    didBeginActivityWithConfiguration:(HKWorkoutConfiguration *)workoutConfiguration date:(NSDate *)date;
- (void)workoutSession:(HKWorkoutSession *)workoutSession
    didEndActivityWithConfiguration:(HKWorkoutConfiguration *)workoutConfiguration date:(NSDate *)date;
- (void)workoutSession:(HKWorkoutSession *)workoutSession
    didDisconnectFromRemoteDeviceWithError:(nullable NSError *)error;
- (void)workoutSession:(HKWorkoutSession *)workoutSession
    didReceiveDataFromRemoteWorkoutSession:(NSArray<NSData *> *)data;
@end

@interface HKWorkoutConfiguration : NSObject <NSSecureCoding, NSCopying>
@property  HKWorkoutActivityType activityType;
@property  HKWorkoutSessionLocationType locationType;
@property  HKWorkoutSwimmingLocationType swimmingLocationType;
@property (nonatomic, copy, nullable) HKQuantity *lapLength;
@end

@interface HKLiveWorkoutBuilder : HKWorkoutBuilder
@property (nonatomic, nullable) HKLiveWorkoutDataSource *dataSource;
@property (nonatomic, weak, readonly) HKWorkoutSession *workoutSession;
@property (nonatomic, weak) id<HKLiveWorkoutBuilderDelegate> delegate;
@property (nonatomic, copy, readonly, nullable) HKWorkoutActivity *currentWorkoutActivity;
@property  BOOL shouldCollectWorkoutEvents;
@property (nonatomic, readonly) NSTimeInterval elapsedTime;
@end

@protocol HKLiveWorkoutBuilderDelegate <NSObject>
- (void)workoutBuilder:(HKLiveWorkoutBuilder *)workoutBuilder
    didCollectDataOfTypes:(NSSet<HKSampleType *> *)collectedTypes;
- (void)workoutBuilderDidCollectEvent:(HKLiveWorkoutBuilder *)workoutBuilder;
@optional
- (void)workoutBuilder:(HKLiveWorkoutBuilder *)workoutBuilder didBeginActivity:(HKWorkoutActivity *)workoutActivity;
- (void)workoutBuilder:(HKLiveWorkoutBuilder *)workoutBuilder didEndActivity:(HKWorkoutActivity *)workoutActivity;
@end

@interface HKLiveWorkoutDataSource : NSObject
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore
    workoutConfiguration:(nullable HKWorkoutConfiguration *)configuration;
@property (nonatomic, copy, readonly) NSSet<HKQuantityType *> *typesToCollect;
- (void)enableCollectionForType:(HKQuantityType *)quantityType predicate:(nullable NSPredicate *)predicate;
- (void)disableCollectionForType:(HKQuantityType *)quantityType;
@end

@interface HKActivitySummary : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic) HKActivityMoveMode activityMoveMode;
@property (nonatomic) HKQuantity *activeEnergyBurned;
@property (nonatomic) HKQuantity *activeEnergyBurnedGoal;
@property (nonatomic) HKQuantity *appleMoveTime;
@property (nonatomic) HKQuantity *appleMoveTimeGoal;
@property (nonatomic) HKQuantity *appleExerciseTime;
@property (nonatomic) HKQuantity *appleExerciseTimeGoal;
@property (nonatomic, nullable) HKQuantity *exerciseTimeGoal;
@property (nonatomic) HKQuantity *appleStandHours;
@property (nonatomic, nullable) HKQuantity *standHoursGoal;
@property (nonatomic) HKQuantity *appleStandHoursGoal;
- (NSDateComponents *)dateComponentsForCalendar:(NSCalendar *)calendar;
@property (nonatomic, getter=isPaused) BOOL paused;
@end

@interface HKActivityMoveModeObject : NSObject
@property (nonatomic, readonly) HKActivityMoveMode activityMoveMode;
@end

@interface HKWorkoutRouteBuilder : HKSeriesBuilder
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore device:(nullable HKDevice *)device;
- (void)finishRouteWithWorkout:(HKWorkout *)workout metadata:(nullable NSDictionary<NSString *,id> *)metadata
    completion:(void (^)(HKWorkoutRoute *_Nullable workoutRoute, NSError *_Nullable error))completion;
- (void)insertRouteData:(NSArray<CLLocation *> *)routeData
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)addMetadata:(NSDictionary<NSString *,id> *)metadata
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
@end

@interface HKWorkoutRoute : HKSeriesSample
@end

@interface HKScoredAssessmentType : HKSampleType
@end

@interface HKStateOfMindType : HKSampleType
@end
// ---- Clinical records ----
typedef NSString *HKFHIRRelease NS_TYPED_ENUM;
FOUNDATION_EXPORT HKFHIRRelease const HKFHIRReleaseDSTU2, HKFHIRReleaseR4, HKFHIRReleaseUnknown;
typedef NSString *HKFHIRResourceType NS_TYPED_ENUM;
FOUNDATION_EXPORT HKFHIRResourceType const HKFHIRResourceTypeAllergyIntolerance, HKFHIRResourceTypeCondition,
    HKFHIRResourceTypeDiagnosticReport, HKFHIRResourceTypeDocumentReference, HKFHIRResourceTypeImmunization,
    HKFHIRResourceTypeMedicationOrder, HKFHIRResourceTypeMedicationDispense, HKFHIRResourceTypeMedicationStatement,
    HKFHIRResourceTypeMedicationRequest, HKFHIRResourceTypeObservation, HKFHIRResourceTypeProcedure,
    HKFHIRResourceTypeCoverage;
@interface HKFHIRVersion : NSObject <NSCopying, NSSecureCoding>
+ (nullable instancetype)versionFromVersionString:(NSString *)versionString error:(NSError **)errorOut;
+ (instancetype)primaryDSTU2Version;
+ (instancetype)primaryR4Version;
@property (nonatomic, readonly) NSInteger majorVersion, minorVersion, patchVersion;
@property (nonatomic, readonly, copy) NSString *stringRepresentation;
@property (nonatomic, readonly, strong) HKFHIRRelease FHIRRelease;
@end
@interface HKFHIRResource : NSObject <NSCopying, NSSecureCoding>
@property (readonly, copy) HKFHIRVersion *FHIRVersion;
@property (readonly, copy) HKFHIRResourceType resourceType;
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSData *data;
@property (readonly, copy, nullable) NSURL *sourceURL;
@end
@interface HKClinicalRecord : HKSample
@property (readonly, copy) HKClinicalType *clinicalType;
@property (readonly, copy) NSString *displayName;
@property (readonly, copy, nullable) HKFHIRResource *FHIRResource;
@end
typedef NSString *HKVerifiableClinicalRecordSourceType NS_TYPED_ENUM;
FOUNDATION_EXPORT HKVerifiableClinicalRecordSourceType const HKVerifiableClinicalRecordSourceTypeSMARTHealthCard,
    HKVerifiableClinicalRecordSourceTypeEUDigitalCOVIDCertificate;
typedef NSString *HKVerifiableClinicalRecordCredentialType NS_TYPED_ENUM;
FOUNDATION_EXPORT HKVerifiableClinicalRecordCredentialType const HKVerifiableClinicalRecordCredentialTypeCOVID19,
    HKVerifiableClinicalRecordCredentialTypeImmunization, HKVerifiableClinicalRecordCredentialTypeLaboratory,
    HKVerifiableClinicalRecordCredentialTypeRecovery;
@interface HKVerifiableClinicalRecordSubject : NSObject <NSCopying, NSSecureCoding>
@property (readonly, copy) NSString *fullName;
@property (readonly, copy, nullable) NSDateComponents *dateOfBirthComponents;
@end
@interface HKVerifiableClinicalRecord : HKSample
@property (readonly, copy) NSArray<NSString *> *recordTypes, *itemNames;
@property (readonly, copy) NSString *issuerIdentifier;
@property (readonly, copy) HKVerifiableClinicalRecordSubject *subject;
@property (readonly, copy) NSDate *issuedDate, *relevantDate;
@property (readonly, copy, nullable) NSDate *expirationDate;
@property (readonly, copy, nullable) HKVerifiableClinicalRecordSourceType sourceType;
@property (readonly, copy) NSData *dataRepresentation, *JWSRepresentation;
@end
@interface HKVerifiableClinicalRecordQuery : HKQuery
@property (readonly, copy) NSArray<NSString *> *recordTypes, *sourceTypes;
- (instancetype)initWithRecordTypes:(NSArray<NSString *> *)recordTypes predicate:(nullable NSPredicate *)predicate
    resultsHandler:(void (^)(HKVerifiableClinicalRecordQuery *query, NSArray<HKVerifiableClinicalRecord *> *_Nullable records, NSError *_Nullable error))resultsHandler;
- (instancetype)initWithRecordTypes:(NSArray<NSString *> *)recordTypes sourceTypes:(NSArray<NSString *> *)sourceTypes predicate:(nullable NSPredicate *)predicate
    resultsHandler:(void (^)(HKVerifiableClinicalRecordQuery *query, NSArray<HKVerifiableClinicalRecord *> *_Nullable records, NSError *_Nullable error))resultsHandler;
@end

// ---- Medication ----
// UNDOCUMENTED: the numbers, here in the order of the names
typedef NSString *HKHealthConceptDomain NS_TYPED_ENUM;
FOUNDATION_EXPORT HKHealthConceptDomain const HKHealthConceptDomainMedication;
typedef NSString *HKMedicationGeneralForm NS_TYPED_ENUM;
FOUNDATION_EXPORT HKMedicationGeneralForm const HKMedicationGeneralFormCapsule, HKMedicationGeneralFormCream,
    HKMedicationGeneralFormDevice, HKMedicationGeneralFormDrops, HKMedicationGeneralFormFoam, HKMedicationGeneralFormGel,
    HKMedicationGeneralFormInhaler, HKMedicationGeneralFormInjection, HKMedicationGeneralFormLiquid,
    HKMedicationGeneralFormLotion, HKMedicationGeneralFormOintment, HKMedicationGeneralFormPatch,
    HKMedicationGeneralFormPowder, HKMedicationGeneralFormSpray, HKMedicationGeneralFormSuppository,
    HKMedicationGeneralFormTablet, HKMedicationGeneralFormTopical, HKMedicationGeneralFormUnknown;
@interface HKHealthConceptIdentifier : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) HKHealthConceptDomain domain;
@end
@interface HKClinicalCoding : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *system, *code;
@property (nonatomic, readonly, copy, nullable) NSString *version;
- (instancetype)initWithSystem:(NSString *)system version:(nullable NSString *)version code:(NSString *)code;
@end
@interface HKMedicationConcept : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) HKHealthConceptIdentifier *identifier;
@property (nonatomic, readonly, copy) NSString *displayText;
@property (nonatomic, readonly, copy) HKMedicationGeneralForm generalForm;
@property (nonatomic, readonly, copy) NSSet<HKClinicalCoding *> *relatedCodings;
@end
@interface HKUserAnnotatedMedication : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy, nullable) NSString *nickname;
@property (nonatomic, readonly) BOOL isArchived, hasSchedule;
@property (nonatomic, readonly, copy) HKMedicationConcept *medication;
@end
@interface HKUserAnnotatedMedicationQuery : HKQuery
- (instancetype)initWithPredicate:(nullable NSPredicate *)predicate limit:(NSUInteger)limit
    resultsHandler:(void (^)(HKUserAnnotatedMedicationQuery *query, HKUserAnnotatedMedication *_Nullable userAnnotatedMedication, BOOL done, NSError *_Nullable error))resultsHandler;
@end
typedef NS_ENUM(NSInteger, HKMedicationDoseEventLogStatus) {
  HKMedicationDoseEventLogStatusNotInteracted = 1, HKMedicationDoseEventLogStatusNotLogged,
  HKMedicationDoseEventLogStatusNotificationNotSent, HKMedicationDoseEventLogStatusSkipped,
  HKMedicationDoseEventLogStatusSnoozed, HKMedicationDoseEventLogStatusTaken
} NS_SWIFT_NAME(HKMedicationDoseEvent.LogStatus);
typedef NS_ENUM(NSInteger, HKMedicationDoseEventScheduleType) {
  HKMedicationDoseEventScheduleTypeAsNeeded = 1, HKMedicationDoseEventScheduleTypeSchedule
} NS_SWIFT_NAME(HKMedicationDoseEvent.ScheduleType);
@interface HKMedicationDoseEvent : HKSample
@property (readonly, copy) HKMedicationDoseEventType *medicationDoseEventType;
@property (nonatomic, readonly) HKMedicationDoseEventScheduleType scheduleType;
@property (nonatomic, readonly, copy) HKHealthConceptIdentifier *medicationConceptIdentifier;
@property (nonatomic, readonly, copy, nullable) NSDate *scheduledDate;
@property (nonatomic, readonly, copy, nullable) NSNumber *scheduledDoseQuantity NS_REFINED_FOR_SWIFT, *doseQuantity NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) HKMedicationDoseEventLogStatus logStatus;
@property (nonatomic, readonly, copy) HKUnit *unit;
@end

// ---- Attachments ----
@class UTType;
@interface HKAttachment : NSObject <NSCopying, NSSecureCoding>
@property (readonly, copy) NSUUID *identifier;
@property (readonly, copy) NSString *name;
@property (readonly, copy) UTType *contentType;
@property (readonly) NSInteger size;
@property (readonly, copy) NSDate *creationDate;
@property (readonly, copy, nullable) NSDictionary<NSString *, id> *metadata;
@end
@interface HKAttachmentStore : NSObject
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore;
- (void)addAttachmentToObject:(HKObject *)object name:(NSString *)name contentType:(UTType *)contentType URL:(NSURL *)URL
    metadata:(nullable NSDictionary<NSString *, id> *)metadata
    completion:(void (^)(HKAttachment *_Nullable attachment, NSError *_Nullable error))completion;
- (void)removeAttachment:(HKAttachment *)attachment fromObject:(HKObject *)object
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)getAttachmentsForObject:(HKObject *)object
    completion:(void (^)(NSArray<HKAttachment *> *_Nullable attachments, NSError *_Nullable error))completion;
- (NSProgress *)getDataForAttachment:(HKAttachment *)attachment
    completion:(void (^)(NSData *_Nullable attachmentData, NSError *_Nullable error))completion;
- (NSProgress *)streamDataForAttachment:(HKAttachment *)attachment
    dataHandler:(void (^)(NSData *_Nullable dataChunk, NSError *_Nullable error, BOOL done))dataHandler;
@end

// ---- How hard a workout was ----
typedef NS_ENUM(NSInteger, HKWorkoutEffortRelationshipQueryOptions) {
  HKWorkoutEffortRelationshipQueryOptionsDefault = 0, HKWorkoutEffortRelationshipQueryOptionsMostRelevant = 1 << 0
};
@interface HKWorkoutEffortRelationship : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) HKWorkout *workout;
@property (nonatomic, readonly, copy, nullable) HKWorkoutActivity *activity;
@property (nonatomic, readonly, copy, nullable) NSArray<HKSample *> *samples;
@end
@interface HKWorkoutEffortRelationshipQuery : HKQuery
- (instancetype)initWithPredicate:(nullable NSPredicate *)predicate anchor:(nullable HKQueryAnchor *)anchor options:(HKWorkoutEffortRelationshipQueryOptions)options
    resultsHandler:(void (^)(HKWorkoutEffortRelationshipQuery *query, NSArray<HKWorkoutEffortRelationship *> *_Nullable relationships, HKQueryAnchor *_Nullable newAnchor, NSError *_Nullable error))resultsHandler;
@end
@interface HKHealthStore (HKEffort)
- (void)relateWorkoutEffortSample:(HKSample *)sample withWorkout:(HKWorkout *)workout activity:(nullable HKWorkoutActivity *)activity
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)unrelateWorkoutEffortSample:(HKSample *)sample fromWorkout:(HKWorkout *)workout activity:(nullable HKWorkoutActivity *)activity
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion;
@end

FOUNDATION_EXPORT NSString *const HKPredicateKeyPathClinicalRecordFHIRResourceType, *const HKPredicateKeyPathClinicalRecordFHIRResourceIdentifier,
    *const HKPredicateKeyPathStatus, *const HKPredicateKeyPathScheduledDate, *const HKPredicateKeyPathMedicationConceptIdentifier,
    *const HKPredicateKeyPathWorkoutEffortRelationship;
@interface HKQuery (HKRecordPredicates)
+ (NSPredicate *)predicateForClinicalRecordsWithFHIRResourceType:(HKFHIRResourceType)resourceType;
+ (NSPredicate *)predicateForClinicalRecordsFromSource:(HKSource *)source FHIRResourceType:(HKFHIRResourceType)resourceType identifier:(NSString *)identifier;
+ (NSPredicate *)predicateForVerifiableClinicalRecordsWithRelevantDateWithinDateInterval:(NSDateInterval *)dateInterval;
+ (NSPredicate *)predicateForMedicationDoseEventWithStatus:(HKMedicationDoseEventLogStatus)status NS_SWIFT_NAME(predicateForMedicationDoseEvent(status:));
+ (NSPredicate *)predicateForMedicationDoseEventWithStatuses:(NSSet<NSNumber *> *)statuses NS_SWIFT_NAME(predicateForMedicationDoseEvent(statuses:));
+ (NSPredicate *)predicateForMedicationDoseEventWithScheduledDate:(NSDate *)scheduledDate NS_SWIFT_NAME(predicateForMedicationDoseEvent(scheduledDate:));
+ (NSPredicate *)predicateForMedicationDoseEventWithScheduledDates:(NSSet<NSDate *> *)scheduledDates NS_SWIFT_NAME(predicateForMedicationDoseEvent(scheduledDates:));
+ (NSPredicate *)predicateForMedicationDoseEventWithScheduledStartDate:(nullable NSDate *)startDate endDate:(nullable NSDate *)endDate NS_SWIFT_NAME(predicateForMedicationDoseEvent(scheduledStart:end:));
+ (NSPredicate *)predicateForMedicationDoseEventWithMedicationConceptIdentifier:(HKHealthConceptIdentifier *)medicationConceptIdentifier NS_SWIFT_NAME(predicateForMedicationDoseEvent(medicationConceptIdentifier:));
+ (NSPredicate *)predicateForMedicationDoseEventWithMedicationConceptIdentifiers:(NSSet<HKHealthConceptIdentifier *> *)medicationConceptIdentifiers NS_SWIFT_NAME(predicateForMedicationDoseEvent(medicationConceptIdentifiers:));
+ (NSPredicate *)predicateForUserAnnotatedMedicationsWithIsArchived:(BOOL)isArchived NS_SWIFT_NAME(predicateForUserAnnotatedMedications(isArchived:));
+ (NSPredicate *)predicateForUserAnnotatedMedicationsWithHasSchedule:(BOOL)hasSchedule NS_SWIFT_NAME(predicateForUserAnnotatedMedications(hasSchedule:));
+ (NSPredicate *)predicateForWorkoutEffortSamplesRelatedToWorkout:(HKWorkout *)workout activity:(nullable HKWorkoutActivity *)activity NS_SWIFT_NAME(predicateForWorkoutEffortSamplesRelated(workout:activity:));
@end
NS_ASSUME_NONNULL_END
#import <HealthKit/HKMoreSamples.h>
#endif
