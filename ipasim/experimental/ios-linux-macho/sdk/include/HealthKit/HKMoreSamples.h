// More kinds of samples: heartbeats, electrocardiograms, states of mind, assessments, audiograms and prescriptions for the eyes.
// UNDOCUMENTED: the numbers of the enums, in the order of the documentation or, where the names have one, in theirs.
#ifndef HK_MORE_SAMPLES_H
#define HK_MORE_SAMPLES_H
#import <HealthKit/HealthKit.h>
NS_ASSUME_NONNULL_BEGIN

// ---- Heartbeats ----
@interface HKHeartbeatSeriesSample : HKSeriesSample
@end
@interface HKHeartbeatSeriesBuilder : HKSeriesBuilder
@property (class, readonly) NSUInteger maximumCount;
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore device:(nullable HKDevice *)device startDate:(NSDate *)startDate
    NS_SWIFT_NAME(init(healthStore:device:start:));
- (void)addHeartbeatWithTimeIntervalSinceSeriesStartDate:(NSTimeInterval)timeIntervalSinceStart precededByGap:(BOOL)precededByGap
    completion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(addHeartbeatWithTimeInterval(sinceSeriesStartDate:precededByGap:completion:))
    NS_SWIFT_ASYNC_NAME(addHeartbeat(at:precededByGap:)) NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)addMetadata:(NSDictionary<NSString *, id> *)metadata completion:(void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_THROWS_ON_FALSE(1);
- (void)finishSeriesWithCompletion:(void (^)(HKHeartbeatSeriesSample *_Nullable heartbeatSeries, NSError *_Nullable error))completion;
@end
@interface HKHeartbeatSeriesQuery : HKQuery
- (instancetype)initWithHeartbeatSeries:(HKHeartbeatSeriesSample *)heartbeatSeries
    dataHandler:(void (^)(HKHeartbeatSeriesQuery *query, NSTimeInterval timeSinceSeriesStart, BOOL precededByGap, BOOL done,
        NSError *_Nullable error))dataHandler;
@end

// ---- Electrocardiograms: only a watch makes one; here `health ecg` does ----
typedef NS_ENUM(NSInteger, HKElectrocardiogramClassification) {
  HKElectrocardiogramClassificationNotSet, HKElectrocardiogramClassificationSinusRhythm,
  HKElectrocardiogramClassificationAtrialFibrillation, HKElectrocardiogramClassificationInconclusiveLowHeartRate,
  HKElectrocardiogramClassificationInconclusiveHighHeartRate, HKElectrocardiogramClassificationInconclusivePoorReading,
  HKElectrocardiogramClassificationInconclusiveOther, HKElectrocardiogramClassificationUnrecognized
} NS_SWIFT_NAME(HKElectrocardiogram.Classification);
typedef NS_ENUM(NSInteger, HKElectrocardiogramSymptomsStatus) {
  HKElectrocardiogramSymptomsStatusNotSet, HKElectrocardiogramSymptomsStatusNone,
  HKElectrocardiogramSymptomsStatusPresent
} NS_SWIFT_NAME(HKElectrocardiogram.SymptomsStatus);
typedef NS_ENUM(NSInteger, HKElectrocardiogramLead) { HKElectrocardiogramLeadAppleWatchSimilarToLeadI = 1 } NS_SWIFT_NAME(HKElectrocardiogram.Lead);
@interface HKElectrocardiogram : HKSample
@property (nonatomic, readonly) HKElectrocardiogramClassification classification;
@property (nonatomic, copy, readonly, nullable) HKQuantity *averageHeartRate, *samplingFrequency;
@property (nonatomic, readonly) HKElectrocardiogramSymptomsStatus symptomsStatus;
@property (nonatomic, readonly) NSInteger numberOfVoltageMeasurements;
@end
NS_SWIFT_NAME(HKElectrocardiogram.VoltageMeasurement)
@interface HKElectrocardiogramVoltageMeasurement : NSObject <NSCopying>
@property (nonatomic, readonly) NSTimeInterval timeSinceSampleStart;
- (nullable HKQuantity *)quantityForLead:(HKElectrocardiogramLead)lead NS_SWIFT_NAME(quantity(for:));
@end
@interface HKElectrocardiogramQuery : HKQuery
- (instancetype)initWithElectrocardiogram:(HKElectrocardiogram *)electrocardiogram
    dataHandler:(void (^)(HKElectrocardiogramQuery *query, HKElectrocardiogramVoltageMeasurement *_Nullable voltageMeasurement, BOOL done,
        NSError *_Nullable error))dataHandler;
@end

// ---- State of mind ----
typedef NS_ENUM(NSInteger, HKStateOfMindKind) { HKStateOfMindKindMomentaryEmotion = 1, HKStateOfMindKindDailyMood } NS_SWIFT_NAME(HKStateOfMind.Kind);
typedef NS_ENUM(NSInteger, HKStateOfMindValenceClassification) {
  HKStateOfMindValenceClassificationVeryUnpleasant = 1, HKStateOfMindValenceClassificationUnpleasant,
  HKStateOfMindValenceClassificationSlightlyUnpleasant, HKStateOfMindValenceClassificationNeutral,
  HKStateOfMindValenceClassificationSlightlyPleasant, HKStateOfMindValenceClassificationPleasant,
  HKStateOfMindValenceClassificationVeryPleasant
} NS_SWIFT_NAME(HKStateOfMind.ValenceClassification);
typedef NS_ENUM(NSInteger, HKStateOfMindLabel) {
  HKStateOfMindLabelAmazed = 1, HKStateOfMindLabelAmused, HKStateOfMindLabelAngry, HKStateOfMindLabelAnnoyed,
  HKStateOfMindLabelAnxious, HKStateOfMindLabelAshamed, HKStateOfMindLabelBrave, HKStateOfMindLabelCalm,
  HKStateOfMindLabelConfident, HKStateOfMindLabelContent, HKStateOfMindLabelDisappointed, HKStateOfMindLabelDiscouraged,
  HKStateOfMindLabelDisgusted, HKStateOfMindLabelDrained, HKStateOfMindLabelEmbarrassed, HKStateOfMindLabelExcited,
  HKStateOfMindLabelFrustrated, HKStateOfMindLabelGrateful, HKStateOfMindLabelGuilty, HKStateOfMindLabelHappy,
  HKStateOfMindLabelHopeful, HKStateOfMindLabelHopeless, HKStateOfMindLabelIndifferent, HKStateOfMindLabelIrritated,
  HKStateOfMindLabelJealous, HKStateOfMindLabelJoyful, HKStateOfMindLabelLonely, HKStateOfMindLabelOverwhelmed,
  HKStateOfMindLabelPassionate, HKStateOfMindLabelPeaceful, HKStateOfMindLabelProud, HKStateOfMindLabelRelieved,
  HKStateOfMindLabelSad, HKStateOfMindLabelSatisfied, HKStateOfMindLabelScared, HKStateOfMindLabelStressed,
  HKStateOfMindLabelSurprised, HKStateOfMindLabelWorried
} NS_SWIFT_NAME(HKStateOfMind.Label);
typedef NS_ENUM(NSInteger, HKStateOfMindAssociation) {
  HKStateOfMindAssociationCommunity = 1, HKStateOfMindAssociationCurrentEvents, HKStateOfMindAssociationDating,
  HKStateOfMindAssociationEducation, HKStateOfMindAssociationFamily, HKStateOfMindAssociationFitness,
  HKStateOfMindAssociationFriends, HKStateOfMindAssociationHealth, HKStateOfMindAssociationHobbies,
  HKStateOfMindAssociationIdentity, HKStateOfMindAssociationMoney, HKStateOfMindAssociationPartner,
  HKStateOfMindAssociationSelfCare, HKStateOfMindAssociationSpirituality, HKStateOfMindAssociationTasks,
  HKStateOfMindAssociationTravel, HKStateOfMindAssociationWeather, HKStateOfMindAssociationWork
} NS_SWIFT_NAME(HKStateOfMind.Association);
@interface HKStateOfMind : HKSample
@property (nonatomic, readonly) HKStateOfMindKind kind;
@property (nonatomic, readonly) double valence;  // -1 to 1
@property (nonatomic, readonly) HKStateOfMindValenceClassification valenceClassification;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *labels, *associations NS_REFINED_FOR_SWIFT;
+ (instancetype)stateOfMindWithDate:(NSDate *)date kind:(HKStateOfMindKind)kind valence:(double)valence labels:(NSArray<NSNumber *> *)labels
    associations:(NSArray<NSNumber *> *)associations NS_REFINED_FOR_SWIFT;
+ (instancetype)stateOfMindWithDate:(NSDate *)date kind:(HKStateOfMindKind)kind valence:(double)valence labels:(NSArray<NSNumber *> *)labels
    associations:(NSArray<NSNumber *> *)associations metadata:(nullable NSDictionary<NSString *, id> *)metadata NS_REFINED_FOR_SWIFT;
@end
// nil for one that is out of range
FOUNDATION_EXPORT NSNumber *_Nullable HKStateOfMindValenceClassificationForValence(double valence) NS_REFINED_FOR_SWIFT;

// ---- Assessments ----
@interface HKScoredAssessment : HKSample
@property (nonatomic, readonly) NSInteger score;
@end
typedef NS_ENUM(NSInteger, HKGAD7AssessmentAnswer) {
  HKGAD7AssessmentAnswerNotAtAll, HKGAD7AssessmentAnswerSeveralDays, HKGAD7AssessmentAnswerMoreThanHalfTheDays,
  HKGAD7AssessmentAnswerNearlyEveryDay
} NS_SWIFT_NAME(HKGAD7Assessment.Answer);
typedef NS_ENUM(NSInteger, HKGAD7AssessmentRisk) {
  HKGAD7AssessmentRiskNoneToMinimal = 1, HKGAD7AssessmentRiskMild, HKGAD7AssessmentRiskModerate,
  HKGAD7AssessmentRiskSevere
} NS_SWIFT_NAME(HKGAD7Assessment.Risk);
typedef NS_ENUM(NSInteger, HKPHQ9AssessmentAnswer) {
  HKPHQ9AssessmentAnswerNotAtAll, HKPHQ9AssessmentAnswerSeveralDays, HKPHQ9AssessmentAnswerMoreThanHalfTheDays,
  HKPHQ9AssessmentAnswerNearlyEveryDay, HKPHQ9AssessmentAnswerPreferNotToAnswer
} NS_SWIFT_NAME(HKPHQ9Assessment.Answer);
typedef NS_ENUM(NSInteger, HKPHQ9AssessmentRisk) {
  HKPHQ9AssessmentRiskNoneToMinimal = 1, HKPHQ9AssessmentRiskMild, HKPHQ9AssessmentRiskModerate,
  HKPHQ9AssessmentRiskModeratelySevere, HKPHQ9AssessmentRiskSevere
} NS_SWIFT_NAME(HKPHQ9Assessment.Risk);
@interface HKGAD7Assessment : HKScoredAssessment
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *answers NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) HKGAD7AssessmentRisk risk;
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers NS_REFINED_FOR_SWIFT;
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers
    metadata:(nullable NSDictionary<NSString *, id> *)metadata NS_REFINED_FOR_SWIFT;
@end
@interface HKPHQ9Assessment : HKScoredAssessment
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *answers NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) HKPHQ9AssessmentRisk risk;
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers NS_REFINED_FOR_SWIFT;
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers
    metadata:(nullable NSDictionary<NSString *, id> *)metadata NS_REFINED_FOR_SWIFT;
@end

// ---- Audiograms ----
typedef NS_ENUM(NSInteger, HKAudiogramConductionType) { HKAudiogramConductionTypeAir };
typedef NS_ENUM(NSInteger, HKAudiogramSensitivityTestSide) { HKAudiogramSensitivityTestSideLeft, HKAudiogramSensitivityTestSideRight };
@interface HKAudiogramSensitivityPointClampingRange : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly, nullable) HKQuantity *lowerBound, *upperBound;
+ (nullable instancetype)clampingRangeWithLowerBound:(nullable NSNumber *)lowerBound upperBound:(nullable NSNumber *)upperBound error:(NSError **)errorOut;
@end
@interface HKAudiogramSensitivityTest : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) HKQuantity *sensitivity;
@property (nonatomic, readonly) HKAudiogramConductionType type;
@property (nonatomic, readonly) BOOL masked;
@property (nonatomic, readonly) HKAudiogramSensitivityTestSide side;
@property (nonatomic, copy, readonly, nullable) HKAudiogramSensitivityPointClampingRange *clampingRange;
- (nullable instancetype)initWithSensitivity:(HKQuantity *)sensitivity type:(HKAudiogramConductionType)type masked:(BOOL)masked
    side:(HKAudiogramSensitivityTestSide)side clampingRange:(nullable HKAudiogramSensitivityPointClampingRange *)clampingRange error:(NSError **)errorOut;
@end
@interface HKAudiogramSensitivityPoint : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) HKQuantity *frequency;
@property (nonatomic, copy, readonly, nullable) HKQuantity *leftEarSensitivity, *rightEarSensitivity;
@property (nonatomic, copy, readonly) NSArray<HKAudiogramSensitivityTest *> *tests;
+ (nullable instancetype)sensitivityPointWithFrequency:(HKQuantity *)frequency leftEarSensitivity:(nullable HKQuantity *)leftEarSensitivity
    rightEarSensitivity:(nullable HKQuantity *)rightEarSensitivity error:(NSError **)error;
+ (nullable instancetype)sensitivityPointWithFrequency:(HKQuantity *)frequency tests:(NSArray<HKAudiogramSensitivityTest *> *)tests error:(NSError **)errorOut;
@end
@interface HKAudiogramSample : HKSample
@property (nonatomic, copy, readonly) NSArray<HKAudiogramSensitivityPoint *> *sensitivityPoints;
+ (instancetype)audiogramSampleWithSensitivityPoints:(NSArray<HKAudiogramSensitivityPoint *> *)sensitivityPoints startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate metadata:(nullable NSDictionary<NSString *, id> *)metadata;
+ (instancetype)audiogramSampleWithSensitivityPoints:(NSArray<HKAudiogramSensitivityPoint *> *)sensitivityPoints startDate:(NSDate *)startDate
    endDate:(NSDate *)endDate device:(nullable HKDevice *)device metadata:(nullable NSDictionary<NSString *, id> *)metadata;
@end

// ---- Prescriptions for the eyes ----
typedef NS_ENUM(NSInteger, HKVisionEye) { HKVisionEyeLeft = 1, HKVisionEyeRight };
typedef NS_ENUM(NSInteger, HKPrismBase) { HKPrismBaseNone, HKPrismBaseUp, HKPrismBaseDown, HKPrismBaseIn, HKPrismBaseOut };
@interface HKVisionPrism : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) HKQuantity *amount, *angle, *verticalAmount, *horizontalAmount;
@property (nonatomic, readonly) HKPrismBase verticalBase, horizontalBase;
@property (nonatomic, readonly) HKVisionEye eye;
- (instancetype)initWithAmount:(HKQuantity *)amount angle:(HKQuantity *)angle eye:(HKVisionEye)eye;
- (instancetype)initWithVerticalAmount:(HKQuantity *)verticalAmount verticalBase:(HKPrismBase)verticalBase
    horizontalAmount:(HKQuantity *)horizontalAmount horizontalBase:(HKPrismBase)horizontalBase eye:(HKVisionEye)eye;
@end
@interface HKLensSpecification : NSObject
@property (nonatomic, copy, readonly) HKQuantity *sphere;
@property (nonatomic, copy, readonly, nullable) HKQuantity *cylinder, *axis, *addPower;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface HKGlassesLensSpecification : HKLensSpecification <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly, nullable) HKQuantity *vertexDistance, *farPupillaryDistance, *nearPupillaryDistance;
@property (nonatomic, copy, readonly, nullable) HKVisionPrism *prism;
- (instancetype)initWithSphere:(HKQuantity *)sphere cylinder:(nullable HKQuantity *)cylinder axis:(nullable HKQuantity *)axis
    addPower:(nullable HKQuantity *)addPower vertexDistance:(nullable HKQuantity *)vertexDistance prism:(nullable HKVisionPrism *)prism
    farPupillaryDistance:(nullable HKQuantity *)farPupillaryDistance nearPupillaryDistance:(nullable HKQuantity *)nearPupillaryDistance;
@end
@interface HKContactsLensSpecification : HKLensSpecification <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly, nullable) HKQuantity *baseCurve, *diameter;
- (instancetype)initWithSphere:(HKQuantity *)sphere cylinder:(nullable HKQuantity *)cylinder axis:(nullable HKQuantity *)axis
    addPower:(nullable HKQuantity *)addPower baseCurve:(nullable HKQuantity *)baseCurve diameter:(nullable HKQuantity *)diameter;
@end
@interface HKVisionPrescription : HKSample
@property (nonatomic, readonly) HKVisionPrescriptionType prescriptionType;
@property (nonatomic, copy, readonly) NSDate *dateIssued;
@property (nonatomic, copy, readonly, nullable) NSDate *expirationDate;
+ (instancetype)prescriptionWithType:(HKVisionPrescriptionType)type dateIssued:(NSDate *)dateIssued expirationDate:(nullable NSDate *)expirationDate
    device:(nullable HKDevice *)device metadata:(nullable NSDictionary<NSString *, id> *)metadata;
@end
@interface HKGlassesPrescription : HKVisionPrescription
@property (nonatomic, copy, readonly, nullable) HKGlassesLensSpecification *rightEye, *leftEye;
+ (instancetype)prescriptionWithRightEyeSpecification:(nullable HKGlassesLensSpecification *)rightEyeSpecification
    leftEyeSpecification:(nullable HKGlassesLensSpecification *)leftEyeSpecification dateIssued:(NSDate *)dateIssued
    expirationDate:(nullable NSDate *)expirationDate device:(nullable HKDevice *)device metadata:(nullable NSDictionary<NSString *, id> *)metadata;
@end
@interface HKContactsPrescription : HKVisionPrescription
@property (nonatomic, copy, readonly, nullable) HKContactsLensSpecification *rightEye, *leftEye;
@property (nonatomic, copy, readonly) NSString *brand;
+ (instancetype)prescriptionWithRightEyeSpecification:(nullable HKContactsLensSpecification *)rightEyeSpecification
    leftEyeSpecification:(nullable HKContactsLensSpecification *)leftEyeSpecification brand:(NSString *)brand dateIssued:(NSDate *)dateIssued
    expirationDate:(nullable NSDate *)expirationDate device:(nullable HKDevice *)device metadata:(nullable NSDictionary<NSString *, id> *)metadata;
@end

// ---- Documents ----
@interface HKCDADocument : NSObject
@property (nonatomic, copy, readonly, nullable) NSData *documentData;
@property (nonatomic, copy, readonly) NSString *title, *patientName, *authorName, *custodianName;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface HKDocumentSample : HKSample
@property (nonatomic, strong, readonly) HKDocumentType *documentType;
@end
@interface HKCDADocumentSample : HKDocumentSample
@property (nonatomic, readonly, nullable) HKCDADocument *document;
+ (nullable instancetype)CDADocumentSampleWithData:(NSData *)documentData startDate:(NSDate *)startDate endDate:(NSDate *)endDate
    metadata:(nullable NSDictionary<NSString *, id> *)metadata validationError:(NSError **)validationError NS_SWIFT_NAME(init(data:start:end:metadata:));
@end
@interface HKDocumentQuery : HKQuery
@property (nonatomic, readonly) NSUInteger limit;
@property (nonatomic, copy, readonly, nullable) NSArray<NSSortDescriptor *> *sortDescriptors;
@property (nonatomic, readonly) BOOL includeDocumentData;
- (instancetype)initWithDocumentType:(HKDocumentType *)documentType predicate:(nullable NSPredicate *)predicate limit:(NSUInteger)limit
    sortDescriptors:(nullable NSArray<NSSortDescriptor *> *)sortDescriptors includeDocumentData:(BOOL)includeDocumentData
    resultsHandler:(void (^)(HKDocumentQuery *query, NSArray<__kindof HKDocumentSample *> *_Nullable results, BOOL done, NSError *_Nullable error))resultsHandler;
@end
FOUNDATION_EXPORT NSString *const HKPredicateKeyPathCDATitle, *const HKPredicateKeyPathCDAPatientName, *const HKPredicateKeyPathCDAAuthorName, *const HKPredicateKeyPathCDACustodianName;
FOUNDATION_EXPORT NSString *const HKDetailedCDAValidationErrorKey;
NS_ASSUME_NONNULL_END
#endif
