#import "HK_Private.h"

@implementation HKObjectType {
  NSString *_identifier;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApx:(NSString *)identifier {
  if ((self = [super init])) _identifier = [identifier copy];
  return self;
}
- (NSString *)identifier { return _identifier; }
- (BOOL)requiresPerObjectAuthorization { return NO; }
- (BOOL)isEqual:(HKObjectType *)other {
  return self == other || ([other isKindOfClass:[HKObjectType class]] && [other.identifier isEqual:_identifier]);
}
- (NSUInteger)hash { return _identifier.hash; }
- (NSString *)description { return _identifier; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_identifier forKey:@"identifier"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  return (id)[HKObjectType _apxTypeFor:[coder decodeObjectOfClass:[NSString class] forKey:@"identifier"]];
}

// One object for each identifier. nil: no such type.
static id typeOf(Class class, NSString *identifier) {
  static NSMutableDictionary<NSString *, HKObjectType *> *types;
  static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
  os_unfair_lock_lock(&lock);
  if (!types) types = [NSMutableDictionary dictionary];
  HKObjectType *t = types[identifier] ?: (types[identifier] = [[class alloc] _initApx:identifier]);
  os_unfair_lock_unlock(&lock);
  return t;
}
static NSString *without(NSString *prefix, NSString *identifier) {
  return [identifier hasPrefix:prefix] ? [identifier substringFromIndex:prefix.length] : nil;
}
static BOOL listed(const char *names, NSString *name) {
  return name.length && strstr(names, [NSString stringWithFormat:@" %@ ", name].UTF8String);
}
static const ApxHKQuantityInfo *infoOf(NSString *identifier) {
  const char *name = without(@"HKQuantityTypeIdentifier", identifier).UTF8String;
  for (const ApxHKQuantityInfo *i = kApxHKQuantities; name && i->name; i++)
    if (!strcmp(i->name, name)) return i;
  return NULL;
}
+ (HKQuantityType *)quantityTypeForIdentifier:(HKQuantityTypeIdentifier)identifier {
  return infoOf(identifier) ? typeOf([HKQuantityType class], identifier) : nil;
}
+ (HKCategoryType *)categoryTypeForIdentifier:(HKCategoryTypeIdentifier)identifier {
  BOOL known = listed(kApxHKCategories, without(@"HKCategoryTypeIdentifier", identifier));
  return known ? typeOf([HKCategoryType class], identifier) : nil;
}
+ (HKCharacteristicType *)characteristicTypeForIdentifier:(HKCharacteristicTypeIdentifier)identifier {
  BOOL known = listed(kApxHKCharacteristics, without(@"HKCharacteristicTypeIdentifier", identifier));
  return known ? typeOf([HKCharacteristicType class], identifier) : nil;
}
+ (HKCorrelationType *)correlationTypeForIdentifier:(HKCorrelationTypeIdentifier)identifier {
  BOOL known = [@[ HKCorrelationTypeIdentifierBloodPressure, HKCorrelationTypeIdentifierFood ] containsObject:identifier];
  return known ? typeOf([HKCorrelationType class], identifier) : nil;
}
+ (HKSeriesType *)seriesTypeForIdentifier:(NSString *)identifier {
  BOOL known = [@[ HKWorkoutRouteTypeIdentifier, HKDataTypeIdentifierHeartbeatSeries ] containsObject:identifier];
  return known ? typeOf([HKSeriesType class], identifier) : nil;
}
+ (HKClinicalType *)clinicalTypeForIdentifier:(HKClinicalTypeIdentifier)identifier {
  return [identifier hasPrefix:@"HKClinicalTypeIdentifier"] ? typeOf([HKClinicalType class], identifier) : nil;
}
+ (HKDocumentType *)documentTypeForIdentifier:(HKDocumentTypeIdentifier)identifier {
  return [identifier isEqual:HKDocumentTypeIdentifierCDA] ? typeOf([HKDocumentType class], identifier) : nil;
}
+ (HKScoredAssessmentType *)scoredAssessmentTypeForIdentifier:(HKScoredAssessmentTypeIdentifier)identifier {
  BOOL known = [identifier hasPrefix:@"HKScoredAssessmentTypeIdentifier"];
  return known ? typeOf([HKScoredAssessmentType class], identifier) : nil;
}
+ (HKWorkoutType *)workoutType { return typeOf([HKWorkoutType class], HKWorkoutTypeIdentifier); }
// The names of these are not documented.
+ (HKActivitySummaryType *)activitySummaryType {
  return typeOf([HKActivitySummaryType class], @"HKActivitySummaryTypeIdentifier");
}
+ (HKElectrocardiogramType *)electrocardiogramType {
  return typeOf([HKElectrocardiogramType class], @"HKDataTypeIdentifierElectrocardiogram");
}
+ (HKAudiogramSampleType *)audiogramSampleType {
  return typeOf([HKAudiogramSampleType class], @"HKDataTypeIdentifierAudiogram");
}
+ (HKPrescriptionType *)visionPrescriptionType {
  return typeOf([HKPrescriptionType class], HKVisionPrescriptionTypeIdentifier);
}
+ (HKMedicationDoseEventType *)medicationDoseEventType {
  return typeOf([HKMedicationDoseEventType class], HKMedicationDoseEventTypeIdentifierMedicationDoseEvent);
}
+ (HKUserAnnotatedMedicationType *)userAnnotatedMedicationType {
  return typeOf([HKUserAnnotatedMedicationType class], HKDataTypeIdentifierUserAnnotatedMedicationConcept);
}
+ (HKStateOfMindType *)stateOfMindType { return typeOf([HKStateOfMindType class], HKDataTypeIdentifierStateOfMind); }
+ (HKObjectType *)_apxTypeFor:(NSString *)identifier {
  if (![identifier isKindOfClass:[NSString class]]) return nil;
  HKObjectType *t = [self quantityTypeForIdentifier:identifier]    ?: [self categoryTypeForIdentifier:identifier]
                 ?: [self characteristicTypeForIdentifier:identifier] ?: [self correlationTypeForIdentifier:identifier]
                 ?: [self seriesTypeForIdentifier:identifier]      ?: [self clinicalTypeForIdentifier:identifier]
                 ?: [self documentTypeForIdentifier:identifier]    ?: [self scoredAssessmentTypeForIdentifier:identifier];
  if (t) return t;
  for (t in @[ self.workoutType, self.activitySummaryType, self.electrocardiogramType, self.audiogramSampleType,
               self.visionPrescriptionType, self.medicationDoseEventType, self.userAnnotatedMedicationType, self.stateOfMindType ])
    if ([t.identifier isEqual:identifier]) return t;
  return nil;
}
// As a person would call it: "Heart Rate".
- (NSString *)_apxTitle {
  NSString *name = _identifier;
  NSRange r = [name rangeOfString:@"TypeIdentifier"];
  name = NSMaxRange(r) < name.length && r.length ? [name substringFromIndex:NSMaxRange(r)] : [name substringToIndex:r.location];
  if ([name hasPrefix:@"HK"]) name = [name substringFromIndex:2];
  NSString *known = @{@"StepCount" : @"Steps", @"BodyMass" : @"Weight", @"ActiveEnergyBurned" : @"Active Energy",
                      @"BasalEnergyBurned" : @"Resting Energy", @"SleepAnalysis" : @"Sleep", @"Workout" : @"Workouts",
                      @"DistanceWalkingRunning" : @"Walking + Running Distance", @"MindfulSession" : @"Mindful Minutes",
                      @"WorkoutRoute" : @"Workout Routes", @"ActivitySummary" : @"Activity"}[name];
  if (known) return known;
  if ([name hasPrefix:@"Dietary"]) name = [name substringFromIndex:7];
  NSMutableString *words = [NSMutableString string];
  for (NSUInteger i = 0; i < name.length; i++) {
    unichar c = [name characterAtIndex:i], next = i + 1 < name.length ? [name characterAtIndex:i + 1] : 0;
    if (i && isupper(c) && (!isupper([name characterAtIndex:i - 1]) || islower(next))) [words appendString:@" "];
    [words appendFormat:@"%C", c];
  }
  return words;
}
@end

@implementation HKCharacteristicType
@end
@implementation HKSampleType
- (BOOL)isMinimumDurationRestricted { return NO; }
- (NSTimeInterval)minimumAllowedDuration { return 0; }
- (BOOL)isMaximumDurationRestricted { return NO; }
- (NSTimeInterval)maximumAllowedDuration { return DBL_MAX; }
- (BOOL)allowsRecalibrationForEstimates { return NO; }
@end
@implementation HKQuantityType {
  HKUnit *_unit;
  HKQuantityAggregationStyle _style;
}
- (instancetype)_initApx:(NSString *)identifier {
  if (!(self = [super _initApx:identifier])) return nil;
  const ApxHKQuantityInfo *info = infoOf(identifier);
  _unit = [HKUnit unitFromString:@(info->unit)];
  _style = info->style;
  return self;
}
- (HKUnit *)_apxUnit { return _unit; }
- (HKQuantityAggregationStyle)aggregationStyle { return _style; }
- (BOOL)isCompatibleWithUnit:(HKUnit *)unit { return [_unit _apxCompatible:unit]; }
@end
@implementation HKCategoryType
@end
@implementation HKCorrelationType
@end
@implementation HKActivitySummaryType
@end
@implementation HKAudiogramSampleType
@end
@implementation HKElectrocardiogramType
@end
@implementation HKSeriesType
+ (instancetype)workoutRouteType { return typeOf(self, HKWorkoutRouteTypeIdentifier); }
+ (instancetype)heartbeatSeriesType { return typeOf(self, HKDataTypeIdentifierHeartbeatSeries); }
@end
@implementation HKClinicalType
@end
@implementation HKWorkoutType
@end
@implementation HKDocumentType
@end
@implementation HKPrescriptionType
- (BOOL)requiresPerObjectAuthorization { return YES; }
@end
@implementation HKMedicationDoseEventType
@end
@implementation HKUserAnnotatedMedicationType
- (BOOL)requiresPerObjectAuthorization { return YES; }
@end
@implementation HKScoredAssessmentType
@end
@implementation HKStateOfMindType
@end
