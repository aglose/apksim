// Enumerations and options, with the values that Microsoft's documentation of .NET for iOS publishes.
#ifndef HK_DEFINES_H
#define HK_DEFINES_H
#import <HealthKit/HKTypeIdentifiers.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, HKAuthorizationStatus) {
  HKAuthorizationStatusNotDetermined = 0, HKAuthorizationStatusSharingDenied = 1,
  HKAuthorizationStatusSharingAuthorized = 2,
};
typedef NS_ENUM(NSInteger, HKAuthorizationRequestStatus) {
  HKAuthorizationRequestStatusUnknown = 0, HKAuthorizationRequestStatusShouldRequest = 1,
  HKAuthorizationRequestStatusUnnecessary = 2,
};
typedef NS_ENUM(NSInteger, HKBiologicalSex) {
  HKBiologicalSexNotSet = 0, HKBiologicalSexFemale = 1, HKBiologicalSexMale = 2, HKBiologicalSexOther = 3,
};
typedef NS_ENUM(NSInteger, HKBloodType) {
  HKBloodTypeNotSet = 0, HKBloodTypeAPositive = 1, HKBloodTypeANegative = 2, HKBloodTypeBPositive = 3,
  HKBloodTypeBNegative = 4, HKBloodTypeABPositive = 5, HKBloodTypeABNegative = 6, HKBloodTypeOPositive = 7,
  HKBloodTypeONegative = 8,
};
typedef NS_ENUM(NSInteger, HKFitzpatrickSkinType) {
  HKFitzpatrickSkinTypeNotSet = 0, HKFitzpatrickSkinTypeI = 1, HKFitzpatrickSkinTypeII = 2,
  HKFitzpatrickSkinTypeIII = 3, HKFitzpatrickSkinTypeIV = 4, HKFitzpatrickSkinTypeV = 5, HKFitzpatrickSkinTypeVI = 6,
};
typedef NS_ENUM(NSInteger, HKWheelchairUse) {
  HKWheelchairUseNotSet = 0, HKWheelchairUseNo = 1, HKWheelchairUseYes = 2,
};
typedef NS_ENUM(NSInteger, HKUpdateFrequency) {
  HKUpdateFrequencyImmediate = 1, HKUpdateFrequencyHourly = 2, HKUpdateFrequencyDaily = 3,
  HKUpdateFrequencyWeekly = 4,
};
typedef NS_ENUM(NSInteger, HKQuantityAggregationStyle) {
  HKQuantityAggregationStyleCumulative = 0, HKQuantityAggregationStyleDiscreteArithmetic = 1,
  HKQuantityAggregationStyleDiscrete = 1, HKQuantityAggregationStyleDiscreteTemporallyWeighted = 2,
  HKQuantityAggregationStyleDiscreteEquivalentContinuousLevel = 3,
};
typedef NS_ENUM(NSInteger, HKVO2MaxTestType) {
  HKVO2MaxTestTypeMaxExercise = 1, HKVO2MaxTestTypePredictionSubMaxExercise = 2,
  HKVO2MaxTestTypePredictionNonExercise = 3, HKVO2MaxTestTypePredictionStepTest = 4,
};
typedef NS_ENUM(NSInteger, HKHeartRateSensorLocation) {
  HKHeartRateSensorLocationOther = 0, HKHeartRateSensorLocationChest = 1, HKHeartRateSensorLocationWrist = 2,
  HKHeartRateSensorLocationFinger = 3, HKHeartRateSensorLocationHand = 4, HKHeartRateSensorLocationEarLobe = 5,
  HKHeartRateSensorLocationFoot = 6,
};
typedef NS_ENUM(NSInteger, HKHeartRateMotionContext) {
  HKHeartRateMotionContextNotSet = 0, HKHeartRateMotionContextSedentary = 1, HKHeartRateMotionContextActive = 2,
};
typedef NS_ENUM(NSInteger, HKBodyTemperatureSensorLocation) {
  HKBodyTemperatureSensorLocationOther = 0, HKBodyTemperatureSensorLocationArmpit = 1,
  HKBodyTemperatureSensorLocationBody = 2, HKBodyTemperatureSensorLocationEar = 3,
  HKBodyTemperatureSensorLocationFinger = 4, HKBodyTemperatureSensorLocationGastroIntestinal = 5,
  HKBodyTemperatureSensorLocationMouth = 6, HKBodyTemperatureSensorLocationRectum = 7,
  HKBodyTemperatureSensorLocationToe = 8, HKBodyTemperatureSensorLocationEarDrum = 9,
  HKBodyTemperatureSensorLocationTemporalArtery = 10, HKBodyTemperatureSensorLocationForehead = 11,
};
typedef NS_ENUM(NSInteger, HKBloodGlucoseMealTime) {
  HKBloodGlucoseMealTimePreprandial = 1, HKBloodGlucoseMealTimePostprandial = 2,
};
typedef NS_ENUM(NSInteger, HKInsulinDeliveryReason) {
  HKInsulinDeliveryReasonBasal = 1, HKInsulinDeliveryReasonBolus = 2,
};
typedef NS_ENUM(NSInteger, HKCategoryValueEnvironmentalAudioExposureEvent) {
  HKCategoryValueEnvironmentalAudioExposureEventMomentaryLimit = 1,
};
typedef NS_ENUM(NSInteger, HKCategoryValueHeadphoneAudioExposureEvent) {
  HKCategoryValueHeadphoneAudioExposureEventSevenDayLimit = 1,
};
typedef NS_ENUM(NSInteger, HKCategoryValueVaginalBleeding) {
  HKCategoryValueVaginalBleedingUnspecified = 1, HKCategoryValueVaginalBleedingLight = 2,
  HKCategoryValueVaginalBleedingMedium = 3, HKCategoryValueVaginalBleedingHeavy = 4,
  HKCategoryValueVaginalBleedingNone = 5,
};
typedef NS_ENUM(NSInteger, HKCategoryValueMenopausalState) {
  HKCategoryValueMenopausalStateMenopause = 1, HKCategoryValueMenopausalStatePerimenopause = 2,
  HKCategoryValueMenopausalStateNone = 3,
};
typedef NS_ENUM(NSInteger, HKAppleSleepingBreathingDisturbancesClassification) {
  HKAppleSleepingBreathingDisturbancesClassificationNotElevated = 0,
  HKAppleSleepingBreathingDisturbancesClassificationElevated = 1,
};
typedef NS_ENUM(NSInteger, HKCategoryValue) {
  HKCategoryValueNotApplicable = 0,
};
typedef NS_ENUM(NSInteger, HKCategoryValueCervicalMucusQuality) {
  HKCategoryValueCervicalMucusQualityDry = 1, HKCategoryValueCervicalMucusQualitySticky = 2,
  HKCategoryValueCervicalMucusQualityCreamy = 3, HKCategoryValueCervicalMucusQualityWatery = 4,
  HKCategoryValueCervicalMucusQualityEggWhite = 5,
};
typedef NS_ENUM(NSInteger, HKCategoryValueMenstrualFlow) {
  HKCategoryValueMenstrualFlowUnspecified = 1, HKCategoryValueMenstrualFlowLight = 2,
  HKCategoryValueMenstrualFlowMedium = 3, HKCategoryValueMenstrualFlowHeavy = 4, HKCategoryValueMenstrualFlowNone = 5,
};
typedef NS_ENUM(NSInteger, HKCategoryValueOvulationTestResult) {
  HKCategoryValueOvulationTestResultNegative = 1, HKCategoryValueOvulationTestResultLuteinizingHormoneSurge = 2,
  HKCategoryValueOvulationTestResultPositive = 2, HKCategoryValueOvulationTestResultIndeterminate = 3,
  HKCategoryValueOvulationTestResultEstrogenSurge = 4,
};
typedef NS_ENUM(NSInteger, HKCategoryValueContraceptive) {
  HKCategoryValueContraceptiveUnspecified = 1, HKCategoryValueContraceptiveImplant = 2,
  HKCategoryValueContraceptiveInjection = 3, HKCategoryValueContraceptiveIntrauterineDevice = 4,
  HKCategoryValueContraceptiveIntravaginalRing = 5, HKCategoryValueContraceptiveOral = 6,
  HKCategoryValueContraceptivePatch = 7,
};
typedef NS_ENUM(NSInteger, HKCategoryValueSleepAnalysis) {
  HKCategoryValueSleepAnalysisInBed = 0, HKCategoryValueSleepAnalysisAwake = 2,
  HKCategoryValueSleepAnalysisAsleepCore = 3, HKCategoryValueSleepAnalysisAsleepDeep = 4,
  HKCategoryValueSleepAnalysisAsleepREM = 5, HKCategoryValueSleepAnalysisAsleepUnspecified = 1,
  HKCategoryValueSleepAnalysisAsleep = 1,
};
typedef NS_ENUM(NSInteger, HKCategoryValueAppetiteChanges) {
  HKCategoryValueAppetiteChangesUnspecified = 0, HKCategoryValueAppetiteChangesNoChange = 1,
  HKCategoryValueAppetiteChangesDecreased = 2, HKCategoryValueAppetiteChangesIncreased = 3,
};
typedef NS_ENUM(NSInteger, HKCategoryValuePresence) {
  HKCategoryValuePresencePresent = 0, HKCategoryValuePresenceNotPresent = 1,
};
typedef NS_ENUM(NSInteger, HKCategoryValueSeverity) {
  HKCategoryValueSeverityUnspecified = 0, HKCategoryValueSeverityNotPresent = 1, HKCategoryValueSeverityMild = 2,
  HKCategoryValueSeverityModerate = 3, HKCategoryValueSeveritySevere = 4,
};
typedef NS_ENUM(NSInteger, HKCategoryValueLowCardioFitnessEvent) {
  HKCategoryValueLowCardioFitnessEventLowFitness = 1,
};
typedef NS_ENUM(NSInteger, HKAppleWalkingSteadinessClassification) {
  HKAppleWalkingSteadinessClassificationOK NS_SWIFT_NAME(ok) = 1, HKAppleWalkingSteadinessClassificationLow = 2,
  HKAppleWalkingSteadinessClassificationVeryLow = 3,
};
typedef NS_ENUM(NSInteger, HKCategoryValueAppleWalkingSteadinessEvent) {
  HKCategoryValueAppleWalkingSteadinessEventInitialLow = 1,
  HKCategoryValueAppleWalkingSteadinessEventInitialVeryLow = 2,
  HKCategoryValueAppleWalkingSteadinessEventRepeatLow = 3,
  HKCategoryValueAppleWalkingSteadinessEventRepeatVeryLow = 4,
};
typedef NS_ENUM(NSInteger, HKCategoryValuePregnancyTestResult) {
  HKCategoryValuePregnancyTestResultNegative = 1, HKCategoryValuePregnancyTestResultPositive = 2,
  HKCategoryValuePregnancyTestResultIndeterminate = 3,
};
typedef NS_ENUM(NSInteger, HKCategoryValueProgesteroneTestResult) {
  HKCategoryValueProgesteroneTestResultNegative = 1, HKCategoryValueProgesteroneTestResultPositive = 2,
  HKCategoryValueProgesteroneTestResultIndeterminate = 3,
};
typedef NS_ENUM(NSInteger, HKCategoryValueAudioExposureEvent) {
  HKCategoryValueAudioExposureEventLoudEnvironment = 1,
};
typedef NS_ENUM(NSInteger, HKMetricPrefix) {
  HKMetricPrefixNone = 0, HKMetricPrefixPico = 1, HKMetricPrefixNano = 2, HKMetricPrefixMicro = 3,
  HKMetricPrefixMilli = 4, HKMetricPrefixCenti = 5, HKMetricPrefixDeci = 6, HKMetricPrefixDeca = 7,
  HKMetricPrefixHecto = 8, HKMetricPrefixKilo = 9, HKMetricPrefixMega = 10, HKMetricPrefixGiga = 11,
  HKMetricPrefixTera = 12, HKMetricPrefixFemto = 13,
};
typedef NS_ENUM(NSInteger, HKDevicePlacementSide) {
  HKDevicePlacementSideUnknown = 0, HKDevicePlacementSideLeft = 1, HKDevicePlacementSideRight = 2,
  HKDevicePlacementSideCentral = 3,
};
typedef NS_ENUM(NSInteger, HKWeatherCondition) {
  HKWeatherConditionNone = 0, HKWeatherConditionClear = 1, HKWeatherConditionFair = 2,
  HKWeatherConditionPartlyCloudy = 3, HKWeatherConditionMostlyCloudy = 4, HKWeatherConditionCloudy = 5,
  HKWeatherConditionFoggy = 6, HKWeatherConditionHaze = 7, HKWeatherConditionWindy = 8,
  HKWeatherConditionBlustery = 9, HKWeatherConditionSmoky = 10, HKWeatherConditionDust = 11,
  HKWeatherConditionSnow = 12, HKWeatherConditionHail = 13, HKWeatherConditionSleet = 14,
  HKWeatherConditionFreezingDrizzle = 15, HKWeatherConditionFreezingRain = 16,
  HKWeatherConditionMixedRainAndHail = 17, HKWeatherConditionMixedRainAndSnow = 18,
  HKWeatherConditionMixedRainAndSleet = 19, HKWeatherConditionMixedSnowAndSleet = 20, HKWeatherConditionDrizzle = 21,
  HKWeatherConditionScatteredShowers = 22, HKWeatherConditionShowers = 23, HKWeatherConditionThunderstorms = 24,
  HKWeatherConditionTropicalStorm = 25, HKWeatherConditionHurricane = 26, HKWeatherConditionTornado = 27,
};
typedef NS_ENUM(NSInteger, HKCyclingFunctionalThresholdPowerTestType) {
  HKCyclingFunctionalThresholdPowerTestTypeMaxExercise60Minute = 1,
  HKCyclingFunctionalThresholdPowerTestTypeMaxExercise20Minute = 2,
  HKCyclingFunctionalThresholdPowerTestTypeRampTest = 3,
  HKCyclingFunctionalThresholdPowerTestTypePredictionExercise = 4,
};
typedef NS_ENUM(NSInteger, HKPhysicalEffortEstimationType) {
  HKPhysicalEffortEstimationTypeActivityLookup = 1, HKPhysicalEffortEstimationTypeDeviceSensed = 2,
};
typedef NS_ENUM(NSInteger, HKWorkoutSwimmingLocationType) {
  HKWorkoutSwimmingLocationTypeUnknown = 0, HKWorkoutSwimmingLocationTypePool = 1,
  HKWorkoutSwimmingLocationTypeOpenWater = 2,
};
typedef NS_ENUM(NSInteger, HKSwimmingStrokeStyle) {
  HKSwimmingStrokeStyleUnknown = 0, HKSwimmingStrokeStyleMixed = 1, HKSwimmingStrokeStyleFreestyle = 2,
  HKSwimmingStrokeStyleBackstroke = 3, HKSwimmingStrokeStyleBreaststroke = 4, HKSwimmingStrokeStyleButterfly = 5,
  HKSwimmingStrokeStyleKickboard = 6,
};
typedef NS_ENUM(NSInteger, HKWaterSalinity) {
  HKWaterSalinityFreshWater = 1, HKWaterSalinitySaltWater = 2,
};
typedef NS_ENUM(NSInteger, HKUserMotionContext) {
  HKUserMotionContextNotSet = 0, HKUserMotionContextStationary = 1, HKUserMotionContextActive = 2,
};
typedef NS_ENUM(NSInteger, HKHeartRateRecoveryTestType) {
  HKHeartRateRecoveryTestTypeMaxExercise = 1, HKHeartRateRecoveryTestTypePredictionSubMaxExercise = 2,
  HKHeartRateRecoveryTestTypePredictionNonExercise = 3, HKHeartRateRecoveryTestTypeStepTest = 4,
};
typedef NS_ENUM(NSInteger, HKAppleECGAlgorithmVersion) {
  HKAppleECGAlgorithmVersion1 = 1, HKAppleECGAlgorithmVersion2 = 2,
};
typedef NS_ENUM(NSUInteger, HKVisionPrescriptionType) {
  HKVisionPrescriptionTypeGlasses = 1, HKVisionPrescriptionTypeContacts = 2,
};
typedef NS_OPTIONS(NSUInteger, HKQueryOptions) {
  HKQueryOptionNone = 0, HKQueryOptionStrictStartDate = 1, HKQueryOptionStrictEndDate = 2,
};
typedef NS_OPTIONS(NSUInteger, HKStatisticsOptions) {
  HKStatisticsOptionNone = 0, HKStatisticsOptionSeparateBySource = 1, HKStatisticsOptionDiscreteAverage = 2,
  HKStatisticsOptionDiscreteMin = 4, HKStatisticsOptionDiscreteMax = 8, HKStatisticsOptionCumulativeSum = 16,
  HKStatisticsOptionMostRecent = 32, HKStatisticsOptionDuration = 64,
  HKStatisticsOptionDiscreteMostRecent = HKStatisticsOptionMostRecent,
};
typedef NS_ENUM(NSUInteger, HKWorkoutActivityType) {
  HKWorkoutActivityTypeAmericanFootball = 1, HKWorkoutActivityTypeArchery = 2,
  HKWorkoutActivityTypeAustralianFootball = 3, HKWorkoutActivityTypeBadminton = 4, HKWorkoutActivityTypeBaseball = 5,
  HKWorkoutActivityTypeBasketball = 6, HKWorkoutActivityTypeBowling = 7, HKWorkoutActivityTypeBoxing = 8,
  HKWorkoutActivityTypeClimbing = 9, HKWorkoutActivityTypeCricket = 10, HKWorkoutActivityTypeCrossTraining = 11,
  HKWorkoutActivityTypeCurling = 12, HKWorkoutActivityTypeCycling = 13, HKWorkoutActivityTypeDance = 14,
  HKWorkoutActivityTypeDanceInspiredTraining = 15, HKWorkoutActivityTypeElliptical = 16,
  HKWorkoutActivityTypeEquestrianSports = 17, HKWorkoutActivityTypeFencing = 18, HKWorkoutActivityTypeFishing = 19,
  HKWorkoutActivityTypeFunctionalStrengthTraining = 20, HKWorkoutActivityTypeGolf = 21,
  HKWorkoutActivityTypeGymnastics = 22, HKWorkoutActivityTypeHandball = 23, HKWorkoutActivityTypeHiking = 24,
  HKWorkoutActivityTypeHockey = 25, HKWorkoutActivityTypeHunting = 26, HKWorkoutActivityTypeLacrosse = 27,
  HKWorkoutActivityTypeMartialArts = 28, HKWorkoutActivityTypeMindAndBody = 29,
  HKWorkoutActivityTypeMixedMetabolicCardioTraining = 30, HKWorkoutActivityTypePaddleSports = 31,
  HKWorkoutActivityTypePlay = 32, HKWorkoutActivityTypePreparationAndRecovery = 33,
  HKWorkoutActivityTypeRacquetball = 34, HKWorkoutActivityTypeRowing = 35, HKWorkoutActivityTypeRugby = 36,
  HKWorkoutActivityTypeRunning = 37, HKWorkoutActivityTypeSailing = 38, HKWorkoutActivityTypeSkatingSports = 39,
  HKWorkoutActivityTypeSnowSports = 40, HKWorkoutActivityTypeSoccer = 41, HKWorkoutActivityTypeSoftball = 42,
  HKWorkoutActivityTypeSquash = 43, HKWorkoutActivityTypeStairClimbing = 44, HKWorkoutActivityTypeSurfingSports = 45,
  HKWorkoutActivityTypeSwimming = 46, HKWorkoutActivityTypeTableTennis = 47, HKWorkoutActivityTypeTennis = 48,
  HKWorkoutActivityTypeTrackAndField = 49, HKWorkoutActivityTypeTraditionalStrengthTraining = 50,
  HKWorkoutActivityTypeVolleyball = 51, HKWorkoutActivityTypeWalking = 52, HKWorkoutActivityTypeWaterFitness = 53,
  HKWorkoutActivityTypeWaterPolo = 54, HKWorkoutActivityTypeWaterSports = 55, HKWorkoutActivityTypeWrestling = 56,
  HKWorkoutActivityTypeYoga = 57, HKWorkoutActivityTypeBarre = 58, HKWorkoutActivityTypeCoreTraining = 59,
  HKWorkoutActivityTypeCrossCountrySkiing = 60, HKWorkoutActivityTypeDownhillSkiing = 61,
  HKWorkoutActivityTypeFlexibility = 62, HKWorkoutActivityTypeHighIntensityIntervalTraining = 63,
  HKWorkoutActivityTypeJumpRope = 64, HKWorkoutActivityTypeKickboxing = 65, HKWorkoutActivityTypePilates = 66,
  HKWorkoutActivityTypeSnowboarding = 67, HKWorkoutActivityTypeStairs = 68, HKWorkoutActivityTypeStepTraining = 69,
  HKWorkoutActivityTypeWheelchairWalkPace = 70, HKWorkoutActivityTypeWheelchairRunPace = 71,
  HKWorkoutActivityTypeTaiChi = 72, HKWorkoutActivityTypeMixedCardio = 73, HKWorkoutActivityTypeHandCycling = 74,
  HKWorkoutActivityTypeDiscSports = 75, HKWorkoutActivityTypeFitnessGaming = 76,
  HKWorkoutActivityTypeCardioDance = 77, HKWorkoutActivityTypeSocialDance = 78, HKWorkoutActivityTypePickleball = 79,
  HKWorkoutActivityTypeCooldown = 80, HKWorkoutActivityTypeSwimBikeRun = 82, HKWorkoutActivityTypeTransition = 83,
  HKWorkoutActivityTypeUnderwaterDiving = 84, HKWorkoutActivityTypeOther = 3000,
};
typedef NS_ENUM(NSInteger, HKWorkoutSessionType) {
  HKWorkoutSessionTypePrimary = 0, HKWorkoutSessionTypeMirrored = 1,
};
typedef NS_ENUM(NSInteger, HKWorkoutEventType) {
  HKWorkoutEventTypePause = 1, HKWorkoutEventTypeResume = 2, HKWorkoutEventTypeLap = 3, HKWorkoutEventTypeMarker = 4,
  HKWorkoutEventTypeMotionPaused = 5, HKWorkoutEventTypeMotionResumed = 6, HKWorkoutEventTypeSegment = 7,
  HKWorkoutEventTypePauseOrResumeRequest = 8,
};
typedef NS_ENUM(NSInteger, HKWorkoutSessionLocationType) {
  HKWorkoutSessionLocationTypeUnknown = 1, HKWorkoutSessionLocationTypeIndoor = 2,
  HKWorkoutSessionLocationTypeOutdoor = 3,
};
typedef NS_ENUM(NSInteger, HKWorkoutSessionState) {
  HKWorkoutSessionStateNotStarted = 1, HKWorkoutSessionStateRunning = 2, HKWorkoutSessionStateEnded = 3,
  HKWorkoutSessionStatePaused = 4, HKWorkoutSessionStatePrepared = 5, HKWorkoutSessionStateStopped = 6,
};
typedef NS_ENUM(NSInteger, HKActivityMoveMode) {
  HKActivityMoveModeActiveEnergy = 1, HKActivityMoveModeAppleMoveTime = 2,
};
typedef NS_ENUM(NSInteger, HKCategoryValueAppleStandHour) {
  HKCategoryValueAppleStandHourStood = 0, HKCategoryValueAppleStandHourIdle = 1,
};
typedef NS_ERROR_ENUM(HKErrorDomain, HKErrorCode) {
  HKErrorHealthDataUnavailable = 1, HKErrorHealthDataRestricted = 2, HKErrorInvalidArgument = 3,
  HKErrorAuthorizationDenied = 4, HKErrorAuthorizationNotDetermined = 5, HKErrorDatabaseInaccessible = 6,
  HKErrorUserCanceled = 7, HKErrorAnotherWorkoutSessionStarted = 8, HKErrorUserExitedWorkoutSession = 9,
  HKErrorRequiredAuthorizationDenied = 10, HKErrorNoData = 11, HKErrorWorkoutActivityNotAllowed = 12,
  HKErrorDataSizeExceeded = 13, HKErrorBackgroundWorkoutSessionNotAllowed = 14,
  HKErrorNotPermissibleForGuestUserMode = 15, HKUnknownError = 0, HKNoError = 0,
};
NS_ASSUME_NONNULL_END
#endif
