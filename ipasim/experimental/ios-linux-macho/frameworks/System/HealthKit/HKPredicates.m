// The predicates that HKQuery makes. They ask an object of ours, so they are blocks; the documented key paths work in an app's own.
#import "HK_Private.h"

@implementation HKObject (ApxPredicates)
- (id)apxWorkout { return ApxHKWorkoutOf(self); }
- (id)apxCorrelation { return _apxCorrelation; }
@end
// How a format names a type for the statistics of a workout is not documented.
#define NO_STATISTICS(Class)                                                                                           \
  @implementation Class (ApxKeyPaths)                                                                                  \
  -(id)valueForUndefinedKey : (NSString *)key {                                                                        \
    if (![key hasPrefix:@"HKPredicateKeyPath"]) return [super valueForUndefinedKey:key];                               \
    apx_gap("HealthKit: the statistics of a workout in a predicate's format (HKQuery's methods for them work)");       \
    return nil;                                                                                                        \
  }                                                                                                                    \
  @end
NO_STATISTICS(HKObject)
NO_STATISTICS(HKWorkoutActivity)
static NSPredicate *test(BOOL (^block)(id object)) {
  return [NSPredicate predicateWithBlock:^BOOL(id object, id bindings) { return block(object); }];
}
static BOOL holds(NSPredicateOperatorType type, NSComparisonResult r) {
  switch (type) {
    case NSLessThanPredicateOperatorType: return r < 0;
    case NSLessThanOrEqualToPredicateOperatorType: return r <= 0;
    case NSGreaterThanPredicateOperatorType: return r > 0;
    case NSGreaterThanOrEqualToPredicateOperatorType: return r >= 0;
    case NSEqualToPredicateOperatorType: return r == 0;
    case NSNotEqualToPredicateOperatorType: return r != 0;
    default: ApxHKRaise(@"Unsupported predicate operator type: %ld", (long)type);
  }
}
static BOOL quantityHolds(HKQuantity *q, NSPredicateOperatorType type, HKQuantity *with) {
  return q && [q isCompatibleWithUnit:with._apxUnit] && holds(type, [q compare:with]);
}
static BOOL overlaps(NSDate *start, NSDate *end, NSDate *from, NSDate *to, HKQueryOptions options) {
  NSTimeInterval a = start.timeIntervalSinceReferenceDate, b = end ? end.timeIntervalSinceReferenceDate : INFINITY,
                 f = from ? from.timeIntervalSinceReferenceDate : -INFINITY, t = to ? to.timeIntervalSinceReferenceDate : INFINITY;
  if (options & HKQueryOptionStrictStartDate && !(a >= f && a < t)) return NO;
  if (options & HKQueryOptionStrictEndDate && !(b >= f && (b < t || (isinf(b) && isinf(t))))) return NO;
  return (b > f || a == f) && a < t;
}

@implementation HKQuery (HKPredicates)
+ (NSPredicate *)predicateForObjectWithUUID:(NSUUID *)UUID { return [self predicateForObjectsWithUUIDs:[NSSet setWithObject:UUID]]; }
+ (NSPredicate *)predicateForObjectsWithUUIDs:(NSSet<NSUUID *> *)UUIDs {
  return test(^(HKObject *o) { return [UUIDs containsObject:o.UUID]; });
}
+ (NSPredicate *)predicateForObjectsFromSource:(HKSource *)source {
  return [self predicateForObjectsFromSources:[NSSet setWithObject:source]];
}
+ (NSPredicate *)predicateForObjectsFromSources:(NSSet<HKSource *> *)sources {
  return test(^(HKObject *o) { return [sources containsObject:o.sourceRevision.source]; });
}
+ (NSPredicate *)predicateForObjectsFromDevices:(NSSet<HKDevice *> *)devices {
  return test(^(HKObject *o) {
    for (HKDevice *d in devices)
      if ([d _apxMatches:o.device]) return YES;
    return NO;
  });
}
+ (NSPredicate *)predicateForObjectsWithDeviceProperty:(NSString *)key allowedValues:(NSSet<NSString *> *)allowedValues {
  return test(^(HKObject *o) { return [allowedValues containsObject:[o.device _apxPlist][key] ?: @""]; });
}
+ (NSPredicate *)predicateForObjectsFromSourceRevisions:(NSSet<HKSourceRevision *> *)sourceRevisions {
  return test(^(HKObject *o) {
    for (HKSourceRevision *r in sourceRevisions)
      if ([r _apxMatches:o.sourceRevision]) return YES;
    return NO;
  });
}
+ (NSPredicate *)predicateForObjectsWithMetadataKey:(NSString *)key {
  return test(^(HKObject *o) { return (BOOL)(o.metadata[key] != nil); });
}
+ (NSPredicate *)predicateForObjectsWithMetadataKey:(NSString *)key allowedValues:(NSArray *)allowedValues {
  return test(^(HKObject *o) { return (BOOL)(o.metadata[key] && [allowedValues containsObject:o.metadata[key]]); });
}
+ (NSPredicate *)predicateForObjectsWithMetadataKey:(NSString *)key operatorType:(NSPredicateOperatorType)type value:(id)value {
  if ([value isKindOfClass:[HKQuantity class]])
    return test(^(HKObject *o) {
      id v = o.metadata[key];
      return (BOOL)([v isKindOfClass:[HKQuantity class]] && quantityHolds(v, type, value));
    });
  // Not by a key path: there may be dots in the key.
  NSPredicate *compares = [NSComparisonPredicate predicateWithLeftExpression:[NSExpression expressionForEvaluatedObject]
                                                             rightExpression:[NSExpression expressionForConstantValue:value]
                                                                    modifier:NSDirectPredicateModifier type:type options:0];
  return test(^(HKObject *o) { return [compares evaluateWithObject:o.metadata[key]]; });
}
+ (NSPredicate *)predicateForObjectsWithNoCorrelation {
  return [NSPredicate predicateWithFormat:@"%K == nil", HKPredicateKeyPathCorrelation];
}
+ (NSPredicate *)predicateForSamplesWithStartDate:(NSDate *)start endDate:(NSDate *)end options:(HKQueryOptions)options {
  return test(^(HKSample *s) { return overlaps(s.startDate, s.endDate, start, end, options); });
}
+ (NSPredicate *)predicateForQuantitySamplesWithOperatorType:(NSPredicateOperatorType)type quantity:(HKQuantity *)quantity {
  return test(^(HKQuantitySample *s) {
    return (BOOL)([s isKindOfClass:[HKQuantitySample class]] && quantityHolds(s.quantity, type, quantity));
  });
}
+ (NSPredicate *)predicateForCategorySamplesWithOperatorType:(NSPredicateOperatorType)type value:(NSInteger)value {
  return test(^(HKCategorySample *s) {
    return (BOOL)([s isKindOfClass:[HKCategorySample class]] && holds(type, [@(s.value) compare:@(value)]));
  });
}
+ (NSPredicate *)predicateForCategorySamplesEqualToValues:(NSSet<NSNumber *> *)values {
  return test(^(HKCategorySample *s) {
    return (BOOL)([s isKindOfClass:[HKCategorySample class]] && [values containsObject:@(s.value)]);
  });
}

+ (NSPredicate *)predicateForObjectsFromWorkout:(HKWorkout *)workout {
  // The workout as it is when the query runs: samples may have been added since the app got this one.
  NSUUID *id = workout.UUID;
  __block NSUInteger at = NSNotFound;  // read again when the store has changed
  __block NSSet<NSString *> *samples;
  NSObject *lock = [NSObject new];
  return test(^(HKObject *o) {
    @synchronized(lock) {
      NSUInteger now = ApxHKAnchor();
      if (at != now) {
        HKWorkout *w = ApxHKSamples([HKObjectType workoutType], [HKQuery predicateForObjectWithUUID:id], 0).firstObject;
        samples = [NSSet setWithArray:w ? [w _apxSampleIDs] : @[]];
        at = now;
      }
      return [samples containsObject:o.UUID.UUIDString];
    }
  });
}
typedef HKQuantity * (^Reads)(HKWorkout *w);
static NSPredicate *workouts(NSPredicateOperatorType type, HKQuantity *with, Reads reads) {
  return test(^(HKWorkout *w) { return (BOOL)([w isKindOfClass:[HKWorkout class]] && quantityHolds(reads(w), type, with)); });
}
+ (NSPredicate *)predicateForWorkoutsWithWorkoutActivityType:(HKWorkoutActivityType)activity {
  return test(^(HKWorkout *w) {
    return (BOOL)([w isKindOfClass:[HKWorkout class]] && w.workoutActivityType == activity);
  });
}
+ (NSPredicate *)predicateForWorkoutsWithActivityPredicate:(NSPredicate *)activityPredicate {
  return test(^(HKWorkout *w) {
    return (BOOL)([w isKindOfClass:[HKWorkout class]] && [w.workoutActivities filteredArrayUsingPredicate:activityPredicate].count);
  });
}
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)type duration:(NSTimeInterval)duration {
  return test(^(HKWorkout *w) {
    return (BOOL)([w isKindOfClass:[HKWorkout class]] && holds(type, [@(w.duration) compare:@(duration)]));
  });
}
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)type totalDistance:(HKQuantity *)q {
  return workouts(type, q, ^(HKWorkout *w) { return w.totalDistance; });
}
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)type totalEnergyBurned:(HKQuantity *)q {
  return workouts(type, q, ^(HKWorkout *w) { return w.totalEnergyBurned; });
}
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)type totalFlightsClimbed:(HKQuantity *)q {
  return workouts(type, q, ^(HKWorkout *w) { return w.totalFlightsClimbed; });
}
+ (NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)type totalSwimmingStrokeCount:(HKQuantity *)q {
  return workouts(type, q, ^(HKWorkout *w) { return w.totalSwimmingStrokeCount; });
}
+ (NSPredicate *)predicateForWorkoutActivitiesWithWorkoutActivityType:(HKWorkoutActivityType)activity {
  return test(^(HKWorkoutActivity *a) { return (BOOL)(a.workoutConfiguration.activityType == activity); });
}
+ (NSPredicate *)predicateForWorkoutActivitiesWithOperatorType:(NSPredicateOperatorType)type duration:(NSTimeInterval)duration {
  return test(^(HKWorkoutActivity *a) { return holds(type, [@(a.duration) compare:@(duration)]); });
}
+ (NSPredicate *)predicateForWorkoutActivitiesWithStartDate:(NSDate *)start endDate:(NSDate *)end options:(HKQueryOptions)options {
  return test(^(HKWorkoutActivity *a) { return overlaps(a.startDate, a.endDate, start, end, options); });
}
// A workout and an activity answer the same question.
#define BY_STATISTIC(statistic, reads)                                                                                     \
  +(NSPredicate *)predicateForWorkoutsWithOperatorType:(NSPredicateOperatorType)type quantityType:(HKQuantityType *)quantityType \
                                             statistic:(HKQuantity *)q {                                                   \
    return test(^(HKWorkout *w) {                                                                                          \
      return (BOOL)([w isKindOfClass:[HKWorkout class]] && quantityHolds([w statisticsForType:quantityType].reads, type, q)); \
    });                                                                                                                    \
  }                                                                                                                        \
  +(NSPredicate *)predicateForWorkoutActivitiesWithOperatorType:(NSPredicateOperatorType)type                              \
                                                   quantityType:(HKQuantityType *)quantityType statistic:(HKQuantity *)q { \
    return test(^(HKWorkoutActivity *a) { return quantityHolds([a statisticsForType:quantityType].reads, type, q); });     \
  }
BY_STATISTIC(averageQuantity, averageQuantity)
BY_STATISTIC(maximumQuantity, maximumQuantity)
BY_STATISTIC(minimumQuantity, minimumQuantity)
BY_STATISTIC(sumQuantity, sumQuantity)

// By day: a summary's is a number such as 20260131.
NSInteger ApxHKDayOf(NSDateComponents *c) { return c.year * 10000 + c.month * 100 + c.day; }
+ (NSPredicate *)predicateForActivitySummaryWithDateComponents:(NSDateComponents *)c {
  return [self predicateForActivitySummariesBetweenStartDateComponents:c endDateComponents:c];
}
+ (NSPredicate *)predicateForActivitySummariesBetweenStartDateComponents:(NSDateComponents *)start
                                                       endDateComponents:(NSDateComponents *)end {
  if (!start.calendar || !end.calendar) ApxHKRaise(@"The date components of an activity summary need a calendar");
  NSInteger from = ApxHKDayOf(start), to = ApxHKDayOf(end);
  return test(^(HKActivitySummary *s) {
    NSInteger day = ApxHKDayOf([s dateComponentsForCalendar:start.calendar]);
    return (BOOL)(day >= from && day <= to);
  });
}
@end
