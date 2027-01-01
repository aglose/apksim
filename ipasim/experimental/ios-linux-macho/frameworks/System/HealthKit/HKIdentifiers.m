// The identifiers. Their values are not documented: a type's is its name, as apps' exported data and log lines show, and the
// others are what our own objects are asked for (key paths) or what exported data has (metadata).
#import "HK_Private.h"

// name, one of its units, and how it adds up: Cumulative, Discrete, Weighted by time, equivalent Level. The documentation of
// each type says so but for the effort scores, breathing disturbances, RMSSD and the hip (UNDOCUMENTED). PaddleSportsSpeed is
// cumulative by its page, unlike the other speeds.
#define QUANTITIES(Q) \
    Q(StepCount, "count", C) Q(DistanceWalkingRunning, "m", C) Q(RunningGroundContactTime, "s", D)                    \
    Q(RunningPower, "W", D) Q(RunningSpeed, "m/s", D) Q(RunningStrideLength, "m", D)                                  \
    Q(RunningVerticalOscillation, "m", D) Q(DistanceCycling, "m", C) Q(PushCount, "count", C)                         \
    Q(DistanceWheelchair, "m", C) Q(SwimmingStrokeCount, "count", C) Q(DistanceSwimming, "m", C)                      \
    Q(DistanceDownhillSnowSports, "m", C) Q(BasalEnergyBurned, "kcal", C) Q(ActiveEnergyBurned, "kcal", C)            \
    Q(FlightsClimbed, "count", C) Q(NikeFuel, "count", C) Q(AppleExerciseTime, "s", C) Q(AppleMoveTime, "s", C)       \
    Q(AppleStandTime, "s", C) Q(VO2Max, "mL/kg.min", D) Q(CrossCountrySkiingSpeed, "m/s", D)                          \
    Q(CyclingCadence, "count/min", D) Q(CyclingFunctionalThresholdPower, "W", D) Q(CyclingPower, "W", D)              \
    Q(CyclingSpeed, "m/s", D) Q(DistanceCrossCountrySkiing, "m", C) Q(DistancePaddleSports, "m", C)                   \
    Q(DistanceRowing, "m", C) Q(DistanceSkatingSports, "m", C)                                                        \
    Q(EstimatedWorkoutEffortScore, "appleEffortScore", D) Q(PaddleSportsSpeed, "m/s", C)                              \
    Q(PhysicalEffort, "kcal/kg.hr", D) Q(RowingSpeed, "m/s", D) Q(WorkoutEffortScore, "appleEffortScore", D)          \
    Q(Height, "m", D) Q(BodyMass, "kg", D) Q(BodyMassIndex, "count", D) Q(LeanBodyMass, "kg", D)                      \
    Q(BodyFatPercentage, "%", D) Q(WaistCircumference, "m", D) Q(AppleSleepingWristTemperature, "degC", D)            \
    Q(BasalBodyTemperature, "degC", D) Q(EnvironmentalAudioExposure, "dBASPL", L)                                     \
    Q(EnvironmentalSoundReduction, "dBASPL", D) Q(HeadphoneAudioExposure, "dBASPL", L) Q(HeartRate, "count/min", W)   \
    Q(RestingHeartRate, "count/min", D) Q(WalkingHeartRateAverage, "count/min", D)                                    \
    Q(HeartRateVariabilitySDNN, "s", D) Q(HeartRateRecoveryOneMinute, "count/min", D)                                 \
    Q(AtrialFibrillationBurden, "%", D) Q(OxygenSaturation, "%", D) Q(BodyTemperature, "degC", D)                     \
    Q(BloodPressureDiastolic, "mmHg", D) Q(BloodPressureSystolic, "mmHg", D) Q(RespiratoryRate, "count/min", D)       \
    Q(BloodGlucose, "mg/dL", D) Q(ElectrodermalActivity, "S", D) Q(ForcedExpiratoryVolume1, "L", D)                   \
    Q(ForcedVitalCapacity, "L", D) Q(InhalerUsage, "count", C) Q(InsulinDelivery, "IU", C)                            \
    Q(NumberOfTimesFallen, "count", C) Q(PeakExpiratoryFlowRate, "L/min", D) Q(PeripheralPerfusionIndex, "%", D)      \
    Q(AppleSleepingBreathingDisturbances, "count", D) Q(DietaryBiotin, "g", C) Q(DietaryCaffeine, "g", C)             \
    Q(DietaryCalcium, "g", C) Q(DietaryCarbohydrates, "g", C) Q(DietaryChloride, "g", C)                              \
    Q(DietaryCholesterol, "g", C) Q(DietaryChromium, "g", C) Q(DietaryCopper, "g", C)                                 \
    Q(DietaryEnergyConsumed, "kcal", C) Q(DietaryFatMonounsaturated, "g", C) Q(DietaryFatPolyunsaturated, "g", C)     \
    Q(DietaryFatSaturated, "g", C) Q(DietaryFatTotal, "g", C) Q(DietaryFiber, "g", C) Q(DietaryFolate, "g", C)        \
    Q(DietaryIodine, "g", C) Q(DietaryIron, "g", C) Q(DietaryMagnesium, "g", C) Q(DietaryManganese, "g", C)           \
    Q(DietaryMolybdenum, "g", C) Q(DietaryNiacin, "g", C) Q(DietaryPantothenicAcid, "g", C)                           \
    Q(DietaryPhosphorus, "g", C) Q(DietaryPotassium, "g", C) Q(DietaryProtein, "g", C) Q(DietaryRiboflavin, "g", C)   \
    Q(DietarySelenium, "g", C) Q(DietarySodium, "g", C) Q(DietarySugar, "g", C) Q(DietaryThiamin, "g", C)             \
    Q(DietaryVitaminA, "g", C) Q(DietaryVitaminB12, "g", C) Q(DietaryVitaminB6, "g", C) Q(DietaryVitaminC, "g", C)    \
    Q(DietaryVitaminD, "g", C) Q(DietaryVitaminE, "g", C) Q(DietaryVitaminK, "g", C) Q(DietaryWater, "L", C)          \
    Q(DietaryZinc, "g", C) Q(BloodAlcoholContent, "%", D) Q(NumberOfAlcoholicBeverages, "count", C)                   \
    Q(AppleWalkingSteadiness, "%", D) Q(SixMinuteWalkTestDistance, "m", D) Q(WalkingSpeed, "m/s", D)                  \
    Q(WalkingStepLength, "m", D) Q(WalkingAsymmetryPercentage, "%", D) Q(WalkingDoubleSupportPercentage, "%", D)      \
    Q(StairAscentSpeed, "m/s", D) Q(StairDescentSpeed, "m/s", D) Q(TimeInDaylight, "s", C)                            \
    Q(UVExposure, "count", D) Q(UnderwaterDepth, "m", D) Q(WaterTemperature, "degC", D)                               \
    Q(HeartRateVariabilityRMSSD, "s", D) Q(HipCircumference, "m", D)
#define DEFINE(name, unit, style) HKQuantityTypeIdentifier const HKQuantityTypeIdentifier##name = @"HKQuantityTypeIdentifier" #name;
QUANTITIES(DEFINE)
enum { C = HKQuantityAggregationStyleCumulative, D = HKQuantityAggregationStyleDiscreteArithmetic, W = HKQuantityAggregationStyleDiscreteTemporallyWeighted, L = HKQuantityAggregationStyleDiscreteEquivalentContinuousLevel };
const ApxHKQuantityInfo kApxHKQuantities[] = {
#define ROW(name, unit, style) {#name, unit, style},
    QUANTITIES(ROW){NULL}};

#define T(name) HKCategoryTypeIdentifier const HKCategoryTypeIdentifier##name = @"HKCategoryTypeIdentifier" #name;
T(AppleStandHour) T(LowCardioFitnessEvent) T(MenstrualFlow) T(IntermenstrualBleeding) T(InfrequentMenstrualCycles)
T(IrregularMenstrualCycles) T(PersistentIntermenstrualBleeding) T(ProlongedMenstrualPeriods) T(CervicalMucusQuality)
T(OvulationTestResult) T(ProgesteroneTestResult) T(SexualActivity) T(Contraceptive) T(Pregnancy)
T(PregnancyTestResult) T(Lactation) T(MenopausalState) T(BleedingAfterMenopause) T(EnvironmentalAudioExposureEvent)
T(HeadphoneAudioExposureEvent) T(AudioExposureEvent) T(LowHeartRateEvent) T(HighHeartRateEvent)
T(IrregularHeartRhythmEvent) T(AppleWalkingSteadinessEvent) T(AbdominalCramps) T(Bloating) T(Constipation)
T(Diarrhea) T(Heartburn) T(Nausea) T(Vomiting) T(AppetiteChanges) T(Chills) T(Dizziness) T(Fainting) T(Fatigue)
T(Fever) T(GeneralizedBodyAche) T(HotFlashes) T(ChestTightnessOrPain) T(Coughing)
T(RapidPoundingOrFlutteringHeartbeat) T(ShortnessOfBreath) T(SkippedHeartbeat) T(Wheezing) T(LowerBackPain)
T(Headache) T(MemoryLapse) T(MoodChanges) T(LossOfSmell) T(LossOfTaste) T(RunnyNose) T(SoreThroat) T(SinusCongestion)
T(BreastPain) T(PelvicPain) T(VaginalDryness) T(Acne) T(DrySkin) T(HairLoss) T(NightSweats) T(SleepChanges)
T(BladderIncontinence) T(MindfulSession) T(SleepAnalysis) T(ToothbrushingEvent) T(HandwashingEvent)
T(HypertensionEvent) T(BleedingAfterPregnancy) T(BleedingDuringPregnancy) T(SleepApneaEvent)
#undef T
const char kApxHKCategories[] =
    " AppleStandHour LowCardioFitnessEvent MenstrualFlow IntermenstrualBleeding InfrequentMenstrualCycles "
    "IrregularMenstrualCycles PersistentIntermenstrualBleeding ProlongedMenstrualPeriods CervicalMucusQuality "
    "OvulationTestResult ProgesteroneTestResult SexualActivity Contraceptive Pregnancy PregnancyTestResult "
    "Lactation MenopausalState BleedingAfterMenopause EnvironmentalAudioExposureEvent "
    "HeadphoneAudioExposureEvent AudioExposureEvent LowHeartRateEvent HighHeartRateEvent "
    "IrregularHeartRhythmEvent AppleWalkingSteadinessEvent AbdominalCramps Bloating Constipation Diarrhea "
    "Heartburn Nausea Vomiting AppetiteChanges Chills Dizziness Fainting Fatigue Fever GeneralizedBodyAche "
    "HotFlashes ChestTightnessOrPain Coughing RapidPoundingOrFlutteringHeartbeat ShortnessOfBreath "
    "SkippedHeartbeat Wheezing LowerBackPain Headache MemoryLapse MoodChanges LossOfSmell LossOfTaste RunnyNose "
    "SoreThroat SinusCongestion BreastPain PelvicPain VaginalDryness Acne DrySkin HairLoss NightSweats "
    "SleepChanges BladderIncontinence MindfulSession SleepAnalysis ToothbrushingEvent HandwashingEvent "
    "HypertensionEvent BleedingAfterPregnancy BleedingDuringPregnancy SleepApneaEvent ";
#define T(name) HKCharacteristicTypeIdentifier const HKCharacteristicTypeIdentifier##name = @"HKCharacteristicTypeIdentifier" #name;
T(ActivityMoveMode) T(BiologicalSex) T(BloodType) T(DateOfBirth) T(FitzpatrickSkinType) T(WheelchairUse)
T(ReferenceSex)
#undef T
const char kApxHKCharacteristics[] =
    " ActivityMoveMode BiologicalSex BloodType DateOfBirth FitzpatrickSkinType WheelchairUse ReferenceSex ";
#define T(name) HKCorrelationTypeIdentifier const HKCorrelationTypeIdentifier##name = @"HKCorrelationTypeIdentifier" #name;
T(BloodPressure) T(Food)
#undef T
#define T(name) HKDocumentTypeIdentifier const HKDocumentTypeIdentifier##name = @"HKDocumentTypeIdentifier" #name;
T(CDA)
#undef T
#define T(name) HKClinicalTypeIdentifier const HKClinicalTypeIdentifier##name = @"HKClinicalTypeIdentifier" #name;
T(AllergyRecord) T(ClinicalNoteRecord) T(ConditionRecord) T(ImmunizationRecord) T(LabResultRecord)
T(MedicationRecord) T(ProcedureRecord) T(VitalSignRecord) T(CoverageRecord)
#undef T
#define T(name) HKScoredAssessmentTypeIdentifier const HKScoredAssessmentTypeIdentifier##name = @"HKScoredAssessmentTypeIdentifier" #name;
T(GAD7) T(PHQ9)
#undef T

#define S(name, value) NSString *const name = @value;
S(HKMetadataKeyVO2MaxTestType, "HKVO2MaxTestType")
S(HKMetadataKeyHeartRateSensorLocation, "HKHeartRateSensorLocation")
S(HKMetadataKeyHeartRateMotionContext, "HKMetadataKeyHeartRateMotionContext")
S(HKMetadataKeyAlgorithmVersion, "HKMetadataKeyAlgorithmVersion")
S(HKMetadataKeyBodyTemperatureSensorLocation, "HKBodyTemperatureSensorLocation")
S(HKMetadataKeyBloodGlucoseMealTime, "HKBloodGlucoseMealTime")
S(HKMetadataKeyInsulinDeliveryReason, "HKInsulinDeliveryReason")
S(HKMetadataKeyDateOfEarliestDataUsedForEstimate, "HKMetadataKeyDateOfEarliestDataUsedForEstimate")
S(HKMetadataKeyMenstrualCycleStart, "HKMenstrualCycleStart")
S(HKMetadataKeySexualActivityProtectionUsed, "HKSexualActivityProtectionUsed")
S(HKMetadataKeyAudioExposureLevel, "HKMetadataKeyAudioExposureLevel")
S(HKMetadataKeyAudioExposureDuration, "HKMetadataKeyAudioExposureDuration")
S(HKMetadataKeyHeartRateEventThreshold, "HKMetadataKeyHeartRateEventThreshold")
S(HKDataTypeIdentifierHeartbeatSeries, "HKDataTypeIdentifierHeartbeatSeries") S(HKMetadataKeyFoodType, "HKFoodType")
S(HKWorkoutTypeIdentifier, "HKWorkoutTypeIdentifier") S(HKWorkoutRouteTypeIdentifier, "HKWorkoutRouteTypeIdentifier")
S(HKVisionPrescriptionTypeIdentifier, "HKVisionPrescriptionTypeIdentifier")
S(HKPredicateKeyPathMin, "minimumQuantity") S(HKPredicateKeyPathAverage, "averageQuantity")
S(HKPredicateKeyPathMax, "maximumQuantity") S(HKPredicateKeyPathMostRecent, "mostRecentQuantity")
S(HKPredicateKeyPathMostRecentStartDate, "mostRecentQuantityDateInterval.startDate")
S(HKPredicateKeyPathMostRecentEndDate, "mostRecentQuantityDateInterval.endDate")
S(HKPredicateKeyPathMostRecentDuration, "mostRecentQuantityDateInterval.duration")
S(HKPredicateKeyPathQuantity, "quantity") S(HKPredicateKeyPathCount, "count")
S(HKPredicateKeyPathCategoryValue, "value") S(HKPredicateKeyPathCorrelation, "apxCorrelation")
S(HKMetadataKeyExternalUUID, "HKExternalUUID") S(HKMetadataKeyTimeZone, "HKTimeZone")
S(HKMetadataKeyWasUserEntered, "HKWasUserEntered")
S(HKMetadataKeyQuantityClampedToLowerBound, "HKMetadataKeyQuantityClampedToLowerBound")
S(HKMetadataKeyQuantityClampedToUpperBound, "HKMetadataKeyQuantityClampedToUpperBound")
S(HKMetadataKeySessionEstimate, "HKMetadataKeySessionEstimate")
S(HKMetadataKeyDeviceSerialNumber, "HKDeviceSerialNumber")
S(HKMetadataKeyUDIDeviceIdentifier, "HKUDIDeviceIdentifier")
S(HKMetadataKeyUDIProductionIdentifier, "HKUDIProductionIdentifier")
S(HKMetadataKeyDigitalSignature, "HKDigitalSignature") S(HKMetadataKeyDeviceName, "HKDeviceName")
S(HKMetadataKeyDeviceManufacturerName, "HKDeviceManufacturerName")
S(HKMetadataKeyDevicePlacementSide, "HKMetadataKeyDevicePlacementSide")
S(HKMetadataKeyAppleDeviceCalibrated, "HKMetadataKeyAppleDeviceCalibrated")
S(HKMetadataKeySyncIdentifier, "HKMetadataKeySyncIdentifier") S(HKMetadataKeySyncVersion, "HKMetadataKeySyncVersion")
S(HKMetadataKeyWasTakenInLab, "HKWasTakenInLab")
S(HKMetadataKeyReferenceRangeLowerLimit, "HKReferenceRangeLowerLimit")
S(HKMetadataKeyReferenceRangeUpperLimit, "HKReferenceRangeUpperLimit")
S(HKMetadataKeyBarometricPressure, "HKMetadataKeyBarometricPressure")
S(HKMetadataKeyWeatherCondition, "HKWeatherCondition") S(HKMetadataKeyWeatherHumidity, "HKWeatherHumidity")
S(HKMetadataKeyWeatherTemperature, "HKWeatherTemperature") S(HKMetadataKeyActivityType, "HKMetadataKeyActivityType")
S(HKMetadataKeyAppleFitnessPlusSession, "HKMetadataKeyAppleFitnessPlusSession")
S(HKMetadataKeyCoachedWorkout, "HKCoachedWorkout") S(HKMetadataKeyGroupFitness, "HKGroupFitness")
S(HKMetadataKeyIndoorWorkout, "HKIndoorWorkout") S(HKMetadataKeyWorkoutBrandName, "HKWorkoutBrandName")
S(HKMetadataKeyCyclingFunctionalThresholdPowerTestType, "HKMetadataKeyCyclingFunctionalThresholdPowerTestType")
S(HKMetadataKeyFitnessMachineDuration, "HKFitnessMachineDuration")
S(HKMetadataKeyCrossTrainerDistance, "HKCrossTrainerDistance")
S(HKMetadataKeyIndoorBikeDistance, "HKIndoorBikeDistance") S(HKMetadataKeyAverageMETs, "HKAverageMETs")
S(HKMetadataKeyPhysicalEffortEstimationType, "HKMetadataKeyPhysicalEffortEstimationType")
S(HKMetadataKeyAlpineSlopeGrade, "HKAlpineSlopeGrade") S(HKMetadataKeyElevationAscended, "HKElevationAscended")
S(HKMetadataKeyElevationDescended, "HKElevationDescended") S(HKMetadataKeyAverageSpeed, "HKAverageSpeed")
S(HKMetadataKeyMaximumSpeed, "HKMaximumSpeed") S(HKMetadataKeySwimmingLocationType, "HKSwimmingLocationType")
S(HKMetadataKeySwimmingStrokeStyle, "HKSwimmingStrokeStyle") S(HKMetadataKeyLapLength, "HKLapLength")
S(HKMetadataKeySWOLFScore, "HKMetadataKeySWOLFScore") S(HKMetadataKeyWaterSalinity, "HKMetadataKeyWaterSalinity")
S(HKMetadataKeyVO2MaxValue, "HKMetadataKeyVO2MaxValue")
S(HKMetadataKeyLowCardioFitnessEventThreshold, "HKMetadataKeyLowCardioFitnessEventThreshold")
S(HKMetadataKeyUserMotionContext, "HKMetadataKeyUserMotionContext")
S(HKMetadataKeyHeartRateRecoveryActivityDuration, "HKMetadataKeyHeartRateRecoveryActivityDuration")
S(HKMetadataKeyHeartRateRecoveryActivityType, "HKMetadataKeyHeartRateRecoveryActivityType")
S(HKMetadataKeyHeartRateRecoveryMaxObservedRecoveryHeartRate, "HKMetadataKeyHeartRateRecoveryMaxObservedRecoveryHeartRate")
S(HKMetadataKeyHeartRateRecoveryTestType, "HKMetadataKeyHeartRateRecoveryTestType")
S(HKMetadataKeyHeadphoneGain, "HKMetadataKeyHeadphoneGain")
S(HKMetadataKeyAppleECGAlgorithmVersion, "HKMetadataKeyAppleECGAlgorithmVersion")
S(HKSampleSortIdentifierStartDate, "startDate") S(HKSampleSortIdentifierEndDate, "endDate")
S(HKPredicateKeyPathCDATitle, "document.title") S(HKPredicateKeyPathCDAPatientName, "document.patientName") S(HKPredicateKeyPathCDAAuthorName, "document.authorName")
S(HKPredicateKeyPathCDACustodianName, "document.custodianName") S(HKDetailedCDAValidationErrorKey, "HKDetailedCDAValidationErrorKey")
S(HKPredicateKeyPathStartDate, "startDate") S(HKPredicateKeyPathEndDate, "endDate") S(HKPredicateKeyPathUUID, "UUID")
S(HKPredicateKeyPathMetadata, "metadata") S(HKPredicateKeyPathSum, "sumQuantity")
S(HKWorkoutSortIdentifierDuration, "duration") S(HKWorkoutSortIdentifierTotalDistance, "totalDistance")
S(HKWorkoutSortIdentifierTotalFlightsClimbed, "totalFlightsClimbed")
S(HKWorkoutSortIdentifierTotalEnergyBurned, "totalEnergyBurned")
S(HKWorkoutSortIdentifierTotalSwimmingStrokeCount, "totalSwimmingStrokeCount") S(HKDevicePropertyKeyName, "name")
S(HKDevicePropertyKeyManufacturer, "manufacturer") S(HKDevicePropertyKeyModel, "model")
S(HKDevicePropertyKeyHardwareVersion, "hardwareVersion") S(HKDevicePropertyKeyFirmwareVersion, "firmwareVersion")
S(HKDevicePropertyKeySoftwareVersion, "softwareVersion") S(HKDevicePropertyKeyLocalIdentifier, "localIdentifier")
S(HKDevicePropertyKeyUDIDeviceIdentifier, "UDIDeviceIdentifier") S(HKPredicateKeyPathDevice, "device")
S(HKPredicateKeyPathSource, "sourceRevision.source") S(HKPredicateKeyPathSourceRevision, "sourceRevision")
S(HKPredicateKeyPathDateComponents, "apxDateComponents") S(HKPredicateKeyPathWorkout, "apxWorkout")
S(HKPredicateKeyPathWorkoutType, "workoutActivityType") S(HKPredicateKeyPathWorkoutDuration, "duration")
S(HKPredicateKeyPathWorkoutAverageQuantity, "HKPredicateKeyPathWorkoutAverageQuantity")
S(HKPredicateKeyPathWorkoutMaximumQuantity, "HKPredicateKeyPathWorkoutMaximumQuantity")
S(HKPredicateKeyPathWorkoutMinimumQuantity, "HKPredicateKeyPathWorkoutMinimumQuantity")
S(HKPredicateKeyPathWorkoutSumQuantity, "HKPredicateKeyPathWorkoutSumQuantity")
S(HKPredicateKeyPathWorkoutTotalDistance, "totalDistance")
S(HKPredicateKeyPathWorkoutTotalEnergyBurned, "totalEnergyBurned")
S(HKPredicateKeyPathWorkoutTotalFlightsClimbed, "totalFlightsClimbed")
S(HKPredicateKeyPathWorkoutTotalSwimmingStrokeCount, "totalSwimmingStrokeCount")
S(HKPredicateKeyPathWorkoutActivity, "workoutActivities")
S(HKPredicateKeyPathWorkoutActivityType, "workoutConfiguration.activityType")
S(HKPredicateKeyPathWorkoutActivityStartDate, "startDate") S(HKPredicateKeyPathWorkoutActivityEndDate, "endDate")
S(HKPredicateKeyPathWorkoutActivityDuration, "duration")
S(HKPredicateKeyPathWorkoutActivityAverageQuantity, "HKPredicateKeyPathWorkoutActivityAverageQuantity")
S(HKPredicateKeyPathWorkoutActivityMaximumQuantity, "HKPredicateKeyPathWorkoutActivityMaximumQuantity")
S(HKPredicateKeyPathWorkoutActivityMinimumQuantity, "HKPredicateKeyPathWorkoutActivityMinimumQuantity")
S(HKPredicateKeyPathWorkoutActivitySumQuantity, "HKPredicateKeyPathWorkoutActivitySumQuantity")
S(HKSourceRevisionAnyVersion, "HKSourceRevisionAnyVersion")
S(HKSourceRevisionAnyProductType, "HKSourceRevisionAnyProductType") S(HKErrorDomain, "com.apple.healthkit")
S(HKDataTypeIdentifierStateOfMind, "HKDataTypeIdentifierStateOfMind")
S(HKMetadataKeyAppleFitnessPlusCatalogIdentifier, "HKMetadataKeyAppleFitnessPlusCatalogIdentifier")
S(HKMetadataKeyMaximumLightIntensity, "HKMetadataKeyMaximumLightIntensity")
S(HKDataTypeIdentifierUserAnnotatedMedicationConcept, "HKDataTypeIdentifierUserAnnotatedMedicationConcept")
S(HKMedicationDoseEventTypeIdentifierMedicationDoseEvent, "HKMedicationDoseEventTypeIdentifierMedicationDoseEvent")
S(HKUserPreferencesDidChangeNotification, "HKUserPreferencesDidChangeNotification")
const NSOperatingSystemVersion HKSourceRevisionAnyOperatingSystem = {-1, -1, -1};

// Clinical records and medication. The resource types are named by the FHIR standard. UNDOCUMENTED: the strings of the others.
#define F(name) HKFHIRResourceType const HKFHIRResourceType##name = @#name;
F(AllergyIntolerance) F(Condition) F(DiagnosticReport) F(DocumentReference) F(Immunization) F(MedicationOrder) F(MedicationDispense) F(MedicationStatement)
F(MedicationRequest) F(Observation) F(Procedure) F(Coverage)
#define M(name, string) HKMedicationGeneralForm const HKMedicationGeneralForm##name = @string;
M(Capsule, "capsule") M(Cream, "cream") M(Device, "device") M(Drops, "drops") M(Foam, "foam") M(Gel, "gel") M(Inhaler, "inhaler") M(Injection, "injection") M(Liquid, "liquid") M(Lotion, "lotion")
M(Ointment, "ointment") M(Patch, "patch") M(Powder, "powder") M(Spray, "spray") M(Suppository, "suppository") M(Tablet, "tablet") M(Topical, "topical") M(Unknown, "unknown")
S(HKFHIRReleaseDSTU2, "DSTU2") S(HKFHIRReleaseR4, "R4") S(HKFHIRReleaseUnknown, "Unknown") S(HKHealthConceptDomainMedication, "HKHealthConceptDomainMedication")
S(HKVerifiableClinicalRecordSourceTypeSMARTHealthCard, "SMARTHealthCard") S(HKVerifiableClinicalRecordSourceTypeEUDigitalCOVIDCertificate, "EUDigitalCOVIDCertificate")
S(HKVerifiableClinicalRecordCredentialTypeCOVID19, "COVID19") S(HKVerifiableClinicalRecordCredentialTypeImmunization, "Immunization")
S(HKVerifiableClinicalRecordCredentialTypeLaboratory, "Laboratory") S(HKVerifiableClinicalRecordCredentialTypeRecovery, "Recovery")
S(HKPredicateKeyPathClinicalRecordFHIRResourceType, "FHIRResource.resourceType") S(HKPredicateKeyPathClinicalRecordFHIRResourceIdentifier, "FHIRResource.identifier")
S(HKPredicateKeyPathStatus, "logStatus") S(HKPredicateKeyPathScheduledDate, "scheduledDate") S(HKPredicateKeyPathMedicationConceptIdentifier, "medicationConceptIdentifier")
S(HKPredicateKeyPathWorkoutEffortRelationship, "_apxEffortWorkout")
#undef S
