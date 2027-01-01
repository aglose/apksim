// Workouts, what builds them, routes and series, and the summaries of a day.
#import "HK_Private.h"

typedef void (^Done)(BOOL success, NSError *error);
static void later(void (^block)(void)) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), block); }

@implementation HKWorkoutConfiguration
@synthesize activityType = _activityType, locationType = _locationType, swimmingLocationType = _swimmingLocationType, lapLength = _lapLength;
- (instancetype)init {
  if ((self = [super init])) {
    _activityType = HKWorkoutActivityTypeOther;
    _locationType = HKWorkoutSessionLocationTypeUnknown;
    _swimmingLocationType = HKWorkoutSwimmingLocationTypeUnknown;
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [@{@"activity" : @(_activityType), @"location" : @(_locationType), @"swimming" : @(_swimmingLocationType)} mutableCopy];
  if (_lapLength) d[@"lap"] = ApxHKEncode(_lapLength);
  return d;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKWorkoutConfiguration *c = [self new];
  c.activityType = [p[@"activity"] unsignedIntegerValue];
  c.locationType = [p[@"location"] integerValue];
  c.swimmingLocationType = [p[@"swimming"] integerValue];
  if (p[@"lap"]) c.lapLength = ApxHKDecode(p[@"lap"]);
  return c;
}
- (id)copyWithZone:(NSZone *)zone { return [HKWorkoutConfiguration _apxFromPlist:[self _apxPlist]]; }
- (BOOL)isEqual:(HKWorkoutConfiguration *)o {
  return self == o || ([o isKindOfClass:[HKWorkoutConfiguration class]] && [[o _apxPlist] isEqual:[self _apxPlist]]);
}
- (NSUInteger)hash { return _activityType; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:[self _apxPlist] forKey:@"plist"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *plain = [NSSet setWithArray:@[ [NSDictionary class], [NSString class], [NSNumber class] ]];
  return [HKWorkoutConfiguration _apxFromPlist:[coder decodeObjectOfClasses:plain forKey:@"plist"]];
}
@end

@implementation HKWorkoutEvent {
  HKWorkoutEventType _type;
  NSDateInterval *_dateInterval;
  NSDictionary *_metadata;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)workoutEventWithType:(HKWorkoutEventType)type dateInterval:(NSDateInterval *)dateInterval metadata:(NSDictionary *)metadata {
  if (!dateInterval) ApxHKRaise(@"HKWorkoutEvent needs a date");
  HKWorkoutEvent *e = [self new];
  e->_type = type;
  e->_dateInterval = dateInterval;
  e->_metadata = [metadata copy];
  return e;
}
+ (instancetype)workoutEventWithType:(HKWorkoutEventType)type date:(NSDate *)date { return [self workoutEventWithType:type date:date metadata:nil]; }
+ (instancetype)workoutEventWithType:(HKWorkoutEventType)type date:(NSDate *)date metadata:(NSDictionary *)metadata {
  return [self workoutEventWithType:type dateInterval:[[NSDateInterval alloc] initWithStartDate:date duration:0] metadata:metadata];
}
- (HKWorkoutEventType)type { return _type; }
- (NSDateInterval *)dateInterval { return _dateInterval; }
- (NSDate *)date { return _dateInterval.startDate; }
- (NSDictionary *)metadata { return _metadata; }
- (NSDictionary *)_apxPlist {
  return @{@"type" : @(_type), @"start" : _dateInterval.startDate, @"end" : _dateInterval.endDate, @"metadata" : ApxHKEncode(_metadata ?: @{})};
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  NSDictionary *m = ApxHKDecode(p[@"metadata"]);
  return [self workoutEventWithType:[p[@"type"] integerValue]
                       dateInterval:[[NSDateInterval alloc] initWithStartDate:p[@"start"] endDate:p[@"end"]] metadata:m.count ? m : nil];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(HKWorkoutEvent *)o {
  return self == o || ([o isKindOfClass:[HKWorkoutEvent class]] && [[o _apxPlist] isEqual:[self _apxPlist]]);
}
- (NSUInteger)hash { return _dateInterval.hash; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:[self _apxPlist] forKey:@"plist"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *plain = [NSSet setWithArray:@[ [NSDictionary class], [NSString class], [NSNumber class], [NSDate class] ]];
  return [HKWorkoutEvent _apxFromPlist:[coder decodeObjectOfClasses:plain forKey:@"plist"]];
}
@end

NSTimeInterval ApxHKActiveTime(NSArray<HKWorkoutEvent *> *events, NSDate *start, NSDate *end) {
  if (!start || !end) return 0;
  events = [events sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"date" ascending:YES] ]];
  NSTimeInterval all = [end timeIntervalSinceDate:start];
  NSDate *paused = nil;
  for (HKWorkoutEvent *e in events) {
    NSDate *d = [[e.date laterDate:start] earlierDate:end];
    BOOL pause = e.type == HKWorkoutEventTypePause || e.type == HKWorkoutEventTypeMotionPaused;
    BOOL resume = e.type == HKWorkoutEventTypeResume || e.type == HKWorkoutEventTypeMotionResumed;
    if (pause && !paused) paused = d;
    if (resume && paused) {
      all -= [d timeIntervalSinceDate:paused];
      paused = nil;
    }
  }
  if (paused) all -= [end timeIntervalSinceDate:paused];
  return fmax(all, 0);
}
// Of samples of all types: the statistics that make sense for each.
static NSDictionary<HKQuantityType *, HKStatistics *> *statisticsOf(NSArray<HKSample *> *samples, NSDate *start, NSDate *end) {
  NSMutableDictionary<HKQuantityType *, NSMutableArray *> *by = [NSMutableDictionary dictionary];
  for (HKQuantitySample *s in samples) {
    if (![s isKindOfClass:[HKQuantitySample class]]) continue;
    if (!by[s.quantityType]) by[s.quantityType] = [NSMutableArray array];
    [by[s.quantityType] addObject:s];
  }
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  for (HKQuantityType *t in by) {
    BOOL sums = t.aggregationStyle == HKQuantityAggregationStyleCumulative;
    HKStatisticsOptions o = sums ? HKStatisticsOptionCumulativeSum
                                 : HKStatisticsOptionDiscreteAverage | HKStatisticsOptionDiscreteMin | HKStatisticsOptionDiscreteMax;
    out[t] = [HKStatistics _apxOf:by[t] type:t start:start end:end options:o | HKStatisticsOptionMostRecent clip:start != nil];
  }
  return out;
}

@implementation HKWorkoutActivity {
  NSUUID *_UUID;
  HKWorkoutConfiguration *_workoutConfiguration;
  NSDate *_startDate, *_endDate;
  NSDictionary *_metadata, *_statistics;
  NSArray<HKWorkoutEvent *> *_workoutEvents;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithWorkoutConfiguration:(HKWorkoutConfiguration *)configuration startDate:(NSDate *)startDate
                                     endDate:(NSDate *)endDate metadata:(NSDictionary *)metadata {
  if (!configuration || !startDate) ApxHKRaise(@"HKWorkoutActivity needs a configuration and a start date");
  if (endDate && [startDate compare:endDate] == NSOrderedDescending) ApxHKRaise(@"HKWorkoutActivity: startDate must not be after endDate");
  if (!(self = [super init])) return nil;
  _UUID = [NSUUID UUID];
  _workoutConfiguration = [configuration copy];
  _startDate = startDate;
  _endDate = endDate;
  _metadata = [metadata copy];
  _workoutEvents = @[];
  _statistics = @{};
  return self;
}
- (NSUUID *)UUID { return _UUID; }
- (NSDate *)startDate { return _startDate; }
- (NSDate *)endDate { return _endDate; }
- (NSTimeInterval)duration { return ApxHKActiveTime(_workoutEvents, _startDate, _endDate ?: [NSDate date]); }
- (NSDictionary *)allStatistics { return _statistics; }
- (HKStatistics *)statisticsForType:(HKQuantityType *)type { return _statistics[type]; }
- (NSDictionary *)metadata { return _metadata; }
- (HKWorkoutConfiguration *)workoutConfiguration { return _workoutConfiguration; }
- (NSArray<HKWorkoutEvent *> *)workoutEvents { return _workoutEvents; }
- (void)_apxSetEnd:(NSDate *)end { _endDate = end; }
- (void)_apxAddMetadata:(NSDictionary *)metadata {
  NSMutableDictionary *d = [_metadata mutableCopy] ?: [NSMutableDictionary dictionary];
  [d addEntriesFromDictionary:metadata];
  _metadata = d;
}
- (void)_apxSetStatistics:(NSDictionary *)statistics events:(NSArray<HKWorkoutEvent *> *)events {
  _statistics = statistics;
  _workoutEvents = [events copy];
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [@{@"id" : _UUID.UUIDString, @"configuration" : [_workoutConfiguration _apxPlist], @"start" : _startDate} mutableCopy];
  d[@"end"] = _endDate;
  d[@"metadata"] = _metadata ? ApxHKEncode(_metadata) : nil;
  return d;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKWorkoutActivity *a = [[self alloc] initWithWorkoutConfiguration:[HKWorkoutConfiguration _apxFromPlist:p[@"configuration"]]
                                                          startDate:p[@"start"] endDate:p[@"end"]
                                                           metadata:p[@"metadata"] ? ApxHKDecode(p[@"metadata"]) : nil];
  a->_UUID = [[NSUUID alloc] initWithUUIDString:p[@"id"]];
  return a;
}
- (id)copyWithZone:(NSZone *)zone {
  HKWorkoutActivity *a = [HKWorkoutActivity _apxFromPlist:[self _apxPlist]];
  [a _apxSetStatistics:_statistics events:_workoutEvents];
  return a;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:[self _apxPlist] forKey:@"plist"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *plain = [NSSet setWithArray:@[ [NSDictionary class], [NSString class], [NSNumber class], [NSDate class] ]];
  return [HKWorkoutActivity _apxFromPlist:[coder decodeObjectOfClasses:plain forKey:@"plist"]];
}
@end

static NSArray<HKWorkoutEvent *> *during(NSArray<HKWorkoutEvent *> *events, HKWorkoutActivity *a) {
  return [events filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(HKWorkoutEvent *e, NSDictionary *b) {
    return [e.date compare:a.startDate] != NSOrderedAscending && (!a.endDate || [e.date compare:a.endDate] != NSOrderedDescending);
  }]];
}

@implementation HKWorkout {
  HKWorkoutConfiguration *_configuration;
  NSTimeInterval _duration;
  NSArray<HKWorkoutEvent *> *_workoutEvents;
  NSArray<HKWorkoutActivity *> *_activities;
  NSDictionary<NSString *, HKQuantity *> *_totals;  // energy, distance, flights, strokes: as the app has given them
  NSMutableOrderedSet<NSString *> *_sampleIDs;
}
- (instancetype)_initApx:(HKWorkoutConfiguration *)configuration start:(NSDate *)start end:(NSDate *)end
                duration:(NSTimeInterval)duration events:(NSArray<HKWorkoutEvent *> *)events
              activities:(NSArray<HKWorkoutActivity *> *)activities totals:(NSDictionary<NSString *, HKQuantity *> *)totals {
  if (!(self = [super _initApxType:[HKObjectType workoutType] start:start end:end])) return nil;
  static NSString *const units[][2] = {{@"energy", @"kcal"}, {@"distance", @"m"}, {@"flights", @"count"}, {@"strokes", @"count"}};
  for (int i = 0; i < 4; i++)
    if (totals[units[i][0]] && ![totals[units[i][0]] isCompatibleWithUnit:[HKUnit unitFromString:units[i][1]]])
      ApxHKRaise(@"HKWorkout: the total %@ needs a unit such as %@, not %@", units[i][0], units[i][1], totals[units[i][0]]);
  _configuration = [configuration copy];
  _duration = duration;
  _workoutEvents = events.count ? [events copy] : nil;
  _activities = activities ?: @[ [[HKWorkoutActivity alloc] initWithWorkoutConfiguration:_configuration startDate:start endDate:end metadata:nil] ];
  _totals = [totals copy];
  _sampleIDs = [NSMutableOrderedSet orderedSet];
  return self;
}
static HKWorkout *make(HKWorkoutActivityType type, NSDate *start, NSDate *end, NSTimeInterval duration, NSArray *events, HKQuantity *energy,
                       HKQuantity *distance, HKQuantity *flights, HKQuantity *strokes, HKDevice *device, NSDictionary *metadata) {
  HKWorkoutConfiguration *c = [HKWorkoutConfiguration new];
  c.activityType = type;
  NSMutableDictionary *totals = [NSMutableDictionary dictionary];
  totals[@"energy"] = energy;
  totals[@"distance"] = distance;
  totals[@"flights"] = flights;
  totals[@"strokes"] = strokes;
  if (duration < 0) duration = ApxHKActiveTime(events, start, end);
  HKWorkout *w = [[HKWorkout alloc] _initApx:c start:start end:end duration:duration events:events activities:nil totals:totals];
  [w _apxSetDevice:device metadata:metadata];
  return w;
}
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)type startDate:(NSDate *)start endDate:(NSDate *)end {
  return (id)make(type, start, end, -1, nil, nil, nil, nil, nil, nil, nil);
}
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)type startDate:(NSDate *)start endDate:(NSDate *)end
                               duration:(NSTimeInterval)duration totalEnergyBurned:(HKQuantity *)energy
                          totalDistance:(HKQuantity *)distance metadata:(NSDictionary *)metadata {
  return (id)make(type, start, end, duration ?: -1, nil, energy, distance, nil, nil, nil, metadata);
}
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)type startDate:(NSDate *)start endDate:(NSDate *)end
                               duration:(NSTimeInterval)duration totalEnergyBurned:(HKQuantity *)energy
                          totalDistance:(HKQuantity *)distance device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  return (id)make(type, start, end, duration ?: -1, nil, energy, distance, nil, nil, device, metadata);
}
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)type startDate:(NSDate *)start endDate:(NSDate *)end
                          workoutEvents:(NSArray<HKWorkoutEvent *> *)events totalEnergyBurned:(HKQuantity *)energy
                          totalDistance:(HKQuantity *)distance metadata:(NSDictionary *)metadata {
  return (id)make(type, start, end, -1, events, energy, distance, nil, nil, nil, metadata);
}
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)type startDate:(NSDate *)start endDate:(NSDate *)end
                          workoutEvents:(NSArray<HKWorkoutEvent *> *)events totalEnergyBurned:(HKQuantity *)energy
                          totalDistance:(HKQuantity *)distance device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  return (id)make(type, start, end, -1, events, energy, distance, nil, nil, device, metadata);
}
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)type startDate:(NSDate *)start endDate:(NSDate *)end
                          workoutEvents:(NSArray<HKWorkoutEvent *> *)events totalEnergyBurned:(HKQuantity *)energy
                          totalDistance:(HKQuantity *)distance totalFlightsClimbed:(HKQuantity *)flights device:(HKDevice *)device
                               metadata:(NSDictionary *)metadata {
  return (id)make(type, start, end, -1, events, energy, distance, flights, nil, device, metadata);
}
+ (instancetype)workoutWithActivityType:(HKWorkoutActivityType)type startDate:(NSDate *)start endDate:(NSDate *)end
                          workoutEvents:(NSArray<HKWorkoutEvent *> *)events totalEnergyBurned:(HKQuantity *)energy
                          totalDistance:(HKQuantity *)distance totalSwimmingStrokeCount:(HKQuantity *)strokes device:(HKDevice *)device
                               metadata:(NSDictionary *)metadata {
  return (id)make(type, start, end, -1, events, energy, distance, nil, strokes, device, metadata);
}
- (NSTimeInterval)duration { return _duration; }
- (HKWorkoutActivityType)workoutActivityType { return _configuration.activityType; }
- (NSArray<HKWorkoutEvent *> *)workoutEvents { return _workoutEvents; }
- (NSArray<HKWorkoutActivity *> *)workoutActivities {
  NSArray *samples = ApxHKSamplesOf(self, nil);
  NSMutableArray *out = [NSMutableArray array];
  for (HKWorkoutActivity *one in _activities) {
    HKWorkoutActivity *a = [one copy];
    [a _apxSetStatistics:statisticsOf(samples, a.startDate, a.endDate ?: self.endDate) events:during(_workoutEvents ?: @[], a)];
    [out addObject:a];
  }
  return out;
}
// Of the samples that belong to it; what the app has given as a total counts where there are none.
- (NSDictionary<HKQuantityType *, HKStatistics *> *)allStatistics {
  NSMutableDictionary *all = [statisticsOf(ApxHKSamplesOf(self, nil), nil, nil) mutableCopy];
  static NSString *const types[][2] = {{@"energy", @"ActiveEnergyBurned"}, {@"flights", @"FlightsClimbed"}, {@"strokes", @"SwimmingStrokeCount"}};
  for (int i = 0; i < 3; i++) {
    HKQuantityType *t = [HKObjectType quantityTypeForIdentifier:[@"HKQuantityTypeIdentifier" stringByAppendingString:types[i][1]]];
    if (_totals[types[i][0]] && !all[t]) all[t] = [HKStatistics _apxSum:_totals[types[i][0]] type:t start:self.startDate end:self.endDate];
  }
  return all;
}
- (HKStatistics *)statisticsForType:(HKQuantityType *)type { return self.allStatistics[type]; }
- (HKQuantity *)_apxTotal:(NSString *)key of:(NSArray<HKQuantityTypeIdentifier> *)types {
  if (_totals[key]) return _totals[key];
  NSDictionary *all = _sampleIDs.count ? statisticsOf(ApxHKSamplesOf(self, nil), nil, nil) : nil;
  for (HKQuantityTypeIdentifier id in types) {
    HKQuantity *sum = [all[[HKObjectType quantityTypeForIdentifier:id]] sumQuantity];
    if (sum) return sum;
  }
  return nil;
}
- (HKQuantity *)totalEnergyBurned { return [self _apxTotal:@"energy" of:@[ HKQuantityTypeIdentifierActiveEnergyBurned ]]; }
- (HKQuantity *)totalDistance {
  return [self _apxTotal:@"distance" of:@[ HKQuantityTypeIdentifierDistanceWalkingRunning, HKQuantityTypeIdentifierDistanceCycling,
                                           HKQuantityTypeIdentifierDistanceSwimming, HKQuantityTypeIdentifierDistanceWheelchair ]];
}
- (HKQuantity *)totalFlightsClimbed { return [self _apxTotal:@"flights" of:@[ HKQuantityTypeIdentifierFlightsClimbed ]]; }
- (HKQuantity *)totalSwimmingStrokeCount { return [self _apxTotal:@"strokes" of:@[ HKQuantityTypeIdentifierSwimmingStrokeCount ]]; }
- (NSArray<NSString *> *)_apxSampleIDs {
  @synchronized(self) { return _sampleIDs.array.copy; }
}
- (BOOL)_apxHasSampleID:(NSString *)id {
  @synchronized(self) { return [_sampleIDs containsObject:id]; }
}
- (void)_apxAddSampleIDs:(NSArray<NSString *> *)ids {
  @synchronized(self) { [_sampleIDs addObjectsFromArray:ids]; }
}
static NSArray *plists(NSArray<id<ApxHKPlist>> *objects) {
  NSMutableArray *all = [NSMutableArray array];
  for (id<ApxHKPlist> o in objects) [all addObject:[o _apxPlist]];
  return all;
}
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  d[@"configuration"] = [_configuration _apxPlist];
  d[@"duration"] = @(_duration);
  d[@"events"] = plists(_workoutEvents);
  d[@"activities"] = plists(_activities);
  d[@"totals"] = ApxHKEncode(_totals);
  d[@"samples"] = [self _apxSampleIDs];
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _configuration = [HKWorkoutConfiguration _apxFromPlist:p[@"configuration"]];
  _duration = [p[@"duration"] doubleValue];
  NSMutableArray *events = [NSMutableArray array], *activities = [NSMutableArray array];
  for (NSDictionary *one in p[@"events"]) [events addObject:[HKWorkoutEvent _apxFromPlist:one]];
  for (NSDictionary *one in p[@"activities"]) [activities addObject:[HKWorkoutActivity _apxFromPlist:one]];
  _workoutEvents = events.count ? events : nil;
  _activities = activities;
  _totals = ApxHKDecode(p[@"totals"]);
  _sampleIDs = [NSMutableOrderedSet orderedSetWithArray:p[@"samples"]];
}
@end

// ---- Series ----
@implementation HKSeriesBuilder
- (void)discard {}
@end
@implementation HKSeriesSample
- (NSUInteger)count { return 0; }
@end
@implementation HKWorkoutRoute {
  NSArray<CLLocation *> *_locations;
}
- (instancetype)_initApx:(NSArray<CLLocation *> *)locations device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  locations = [locations sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"timestamp" ascending:YES] ]];
  if (!(self = [super _initApxType:[HKSeriesType workoutRouteType] start:locations.firstObject.timestamp
                               end:locations.lastObject.timestamp])) return nil;
  _locations = locations;
  [self _apxSetDevice:device metadata:metadata];
  return self;
}
- (NSArray<CLLocation *> *)_apxLocations { return _locations; }
- (NSUInteger)count { return _locations.count; }
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  NSMutableArray *all = [NSMutableArray array];
  for (CLLocation *l in _locations)
    [all addObject:@[ @(l.coordinate.latitude), @(l.coordinate.longitude), @(l.altitude), @(l.horizontalAccuracy),
                      @(l.verticalAccuracy), @(l.course), @(l.speed), l.timestamp ]];
  d[@"locations"] = all;
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  NSMutableArray *all = [NSMutableArray array];
  for (NSArray *l in p[@"locations"])
    [all addObject:[[CLLocation alloc] initWithCoordinate:CLLocationCoordinate2DMake([l[0] doubleValue], [l[1] doubleValue])
                                                 altitude:[l[2] doubleValue] horizontalAccuracy:[l[3] doubleValue]
                                         verticalAccuracy:[l[4] doubleValue] course:[l[5] doubleValue] speed:[l[6] doubleValue]
                                                timestamp:l[7]]];
  _locations = all;
}
@end
static NSError *mayNotShare(HKObjectType *type) {
  NSInteger a = [[HKHealthStore new] authorizationStatusForType:type];
  return a == HKAuthorizationStatusSharingAuthorized ? nil
         : ApxHKError(a == HKAuthorizationStatusSharingDenied ? HKErrorAuthorizationDenied : HKErrorAuthorizationNotDetermined, @"Not authorized");
}
static NSError *over(void) { return ApxHKError(HKErrorInvalidArgument, @"The builder has finished"); }

@implementation HKWorkoutRouteBuilder {
  HKDevice *_device;
  NSMutableArray<CLLocation *> *_locations;
  NSMutableDictionary *_metadata;
  BOOL _over;
}
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore device:(HKDevice *)device {
  if (!(self = [super init])) return nil;
  _device = device;
  _locations = [NSMutableArray array];
  _metadata = [NSMutableDictionary dictionary];
  return self;
}
- (void)discard {
  @synchronized(self) { _over = YES; }
}
- (void)insertRouteData:(NSArray<CLLocation *> *)routeData completion:(Done)completion {
  NSError *error = mayNotShare([HKSeriesType workoutRouteType]);
  @synchronized(self) {
    if (_over) error = over();
    if (!error) [_locations addObjectsFromArray:routeData];
  }
  later(^{ if (completion) completion(!error, error); });
}
- (void)addMetadata:(NSDictionary *)metadata completion:(Done)completion {
  @synchronized(self) { [_metadata addEntriesFromDictionary:metadata]; }
  later(^{ if (completion) completion(YES, nil); });
}
- (void)finishRouteWithWorkout:(HKWorkout *)workout metadata:(NSDictionary *)metadata
                    completion:(void (^)(HKWorkoutRoute *, NSError *))completion {
  later(^{
    NSError *error = mayNotShare([HKSeriesType workoutRouteType]);
    HKWorkoutRoute *route;
    @synchronized(self) {
      if (self->_over) error = over();
      else if (!self->_locations.count) error = ApxHKError(HKErrorInvalidArgument, @"The route has no locations");
      if (!error) {
        [self->_metadata addEntriesFromDictionary:metadata ?: @{}];
        route = [[HKWorkoutRoute alloc] _initApx:self->_locations device:self->_device metadata:self->_metadata];
        self->_over = YES;
      }
    }
    BOOL ok = route && ApxHKSave(@[ route ], [HKSourceRevision _apxMine], workout, &error);
    completion(ok ? route : nil, ok ? nil : error);
  });
}
@end

@implementation HKQuantitySeriesSampleBuilder {
  HKQuantityType *_quantityType;
  NSDate *_startDate;
  HKDevice *_device;
  NSMutableDictionary<NSDate *, ApxHKPoint *> *_points;
  BOOL _over;
}
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore quantityType:(HKQuantityType *)quantityType startDate:(NSDate *)startDate
                             device:(HKDevice *)device {
  if (!(self = [super init])) return nil;
  _quantityType = quantityType;
  _startDate = startDate;
  _device = device;
  _points = [NSMutableDictionary dictionary];
  return self;
}
- (HKQuantityType *)quantityType { return _quantityType; }
- (NSDate *)startDate { return _startDate; }
- (HKDevice *)device { return _device; }
- (BOOL)insertQuantity:(HKQuantity *)quantity date:(NSDate *)date error:(NSError **)error {
  return [self insertQuantity:quantity dateInterval:[[NSDateInterval alloc] initWithStartDate:date duration:0] error:error];
}
- (BOOL)insertQuantity:(HKQuantity *)quantity dateInterval:(NSDateInterval *)interval error:(NSError **)error {
  NSString *problem = [interval.startDate compare:_startDate] == NSOrderedAscending  ? @"The date is before the start of the series"
                      : ![_quantityType isCompatibleWithUnit:quantity._apxUnit] ? @"The unit does not fit the type of the series"
                      : _over                                                   ? @"The builder has finished"
                                                                                : nil;
  if (problem) {
    if (error) *error = ApxHKError(HKErrorInvalidArgument, problem);
    return NO;
  }
  ApxHKPoint *p = [ApxHKPoint new];
  p.value = [quantity doubleValueForUnit:_quantityType._apxUnit];
  p.start = interval.startDate;
  p.end = interval.endDate;
  @synchronized(self) { _points[p.start] = p; }
  return YES;
}
- (void)discard { _over = YES; }
- (void)finishSeriesWithMetadata:(NSDictionary *)metadata completion:(void (^)(NSArray<__kindof HKQuantitySample *> *, NSError *))completion {
  [self finishSeriesWithMetadata:metadata endDate:nil completion:completion];
}
- (void)finishSeriesWithMetadata:(NSDictionary *)metadata endDate:(NSDate *)endDate completion:(void (^)(NSArray<__kindof HKQuantitySample *> *, NSError *))completion {
  later(^{
    NSError *error = self->_over ? over() : mayNotShare(self->_quantityType);
    NSArray *points;
    @synchronized(self) {
      points = [self->_points.allValues sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"start" ascending:YES] ]];
      self->_over = YES;
    }
    if (!error && !points.count) error = ApxHKError(HKErrorInvalidArgument, @"The series is empty");
    if (error) return completion(nil, error);
    NSDate *last = [points valueForKeyPath:@"@max.end"];
    HKQuantitySample *s = [HKQuantitySample _apxSeries:self->_quantityType points:points end:[last laterDate:endDate ?: last]
                                                device:self->_device metadata:metadata];
    BOOL ok = ApxHKSave(@[ s ], [HKSourceRevision _apxMine], nil, &error);
    completion(ok ? @[ s ] : nil, ok ? nil : error);
  });
}
@end

// ---- Building a workout ----
@interface HKWorkoutBuilder ()
- (NSArray<HKSample *> *)_apxSamples;
- (NSError *)_apxAdd:(NSArray<HKSample *> *)samples;  // that are in the store, or to be saved with the workout
- (void)_apxBegin:(HKWorkoutActivity *)activity;
- (HKWorkoutActivity *)_apxEndCurrent:(NSDate *)date;
@end
@implementation HKWorkoutBuilder {
 @protected
  HKHealthStore *_healthStore;
  HKDevice *_device;
  HKWorkoutConfiguration *_configuration;
  NSDate *_startDate, *_endDate;
  NSMutableDictionary<NSUUID *, HKSample *> *_samples;
  NSMutableDictionary *_metadata;
  NSMutableArray<HKWorkoutEvent *> *_events;
  NSMutableArray<HKWorkoutActivity *> *_activities;
  HKWorkoutRouteBuilder *_route;
  BOOL _over;
}
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore configuration:(HKWorkoutConfiguration *)configuration device:(HKDevice *)device {
  if (!(self = [super init])) return nil;
  _healthStore = healthStore;
  _configuration = [configuration copy];
  _device = device;
  _samples = [NSMutableDictionary dictionary];
  _metadata = [NSMutableDictionary dictionary];
  _events = [NSMutableArray array];
  _activities = [NSMutableArray array];
  return self;
}
- (HKDevice *)device { return _device; }
- (HKWorkoutConfiguration *)workoutConfiguration { return [_configuration copy]; }
- (NSDate *)startDate { return _startDate; }
- (NSDate *)endDate { return _endDate; }
- (NSDictionary *)metadata {
  @synchronized(self) { return [_metadata copy]; }
}
- (NSArray<HKWorkoutEvent *> *)workoutEvents {
  @synchronized(self) { return [_events copy]; }
}
- (NSArray<HKWorkoutActivity *> *)workoutActivities {
  @synchronized(self) { return [[NSArray alloc] initWithArray:_activities copyItems:YES]; }
}
- (NSArray<HKSample *> *)_apxSamples {
  @synchronized(self) { return _samples.allValues; }
}
- (NSDictionary *)allStatistics { return statisticsOf([self _apxSamples], nil, nil); }
- (HKStatistics *)statisticsForType:(HKQuantityType *)type { return self.allStatistics[type]; }
- (NSTimeInterval)elapsedTimeAtDate:(NSDate *)date {
  @synchronized(self) {
    return !_startDate || [date compare:_startDate] == NSOrderedAscending ? 0 : ApxHKActiveTime(_events, _startDate, date);
  }
}
- (void)_apxDo:(NSError * (^)(void))work completion:(Done)completion {
  NSError *error;
  @synchronized(self) { error = _over ? over() : work(); }
  later(^{ if (completion) completion(!error, error); });
}
- (void)beginCollectionWithStartDate:(NSDate *)startDate completion:(Done)completion {
  [self _apxDo:^NSError * {
    if (self->_startDate) return ApxHKError(HKErrorInvalidArgument, @"The collection has begun before");
    NSError *no = mayNotShare([HKObjectType workoutType]);
    if (!no) self->_startDate = startDate;
    return no;
  } completion:completion];
}
- (NSError *)_apxAdd:(NSArray<HKSample *> *)samples {
  NSError *no;
  if (!ApxHKMayShare(samples, &no)) return no;
  for (HKSample *s in samples) _samples[s.UUID] = s;
  return nil;
}
- (void)addSamples:(NSArray<HKSample *> *)samples completion:(Done)completion {
  [self _apxDo:^NSError * {
    if (!self->_startDate) return ApxHKError(HKErrorInvalidArgument, @"The collection has not begun");
    return [self _apxAdd:samples];
  } completion:completion];
}
- (void)addMetadata:(NSDictionary *)metadata completion:(Done)completion {
  [self _apxDo:^NSError * { return [self->_metadata addEntriesFromDictionary:metadata], nil; } completion:completion];
}
- (void)addWorkoutEvents:(NSArray<HKWorkoutEvent *> *)workoutEvents completion:(Done)completion {
  [self _apxDo:^NSError * { return [self->_events addObjectsFromArray:workoutEvents], nil; } completion:completion];
}
- (void)addWorkoutActivity:(HKWorkoutActivity *)workoutActivity completion:(Done)completion {
  [self _apxDo:^NSError * { return [self->_activities addObject:[workoutActivity copy]], nil; } completion:completion];
}
- (void)_apxActivity:(NSUUID *)UUID change:(void (^)(HKWorkoutActivity *))change completion:(Done)completion {
  [self _apxDo:^NSError * {
    for (HKWorkoutActivity *a in self->_activities)
      if ([a.UUID isEqual:UUID]) return change(a), nil;
    return ApxHKError(HKErrorInvalidArgument, @"The workout has no such activity");
  } completion:completion];
}
- (void)updateActivityWithUUID:(NSUUID *)UUID addMedatata:(NSDictionary *)metadata completion:(Done)completion {
  [self _apxActivity:UUID change:^(HKWorkoutActivity *a) { [a _apxAddMetadata:metadata]; } completion:completion];
}
- (void)updateActivityWithUUID:(NSUUID *)UUID endDate:(NSDate *)endDate completion:(Done)completion {
  [self _apxActivity:UUID change:^(HKWorkoutActivity *a) { [a _apxSetEnd:endDate]; } completion:completion];
}
- (void)_apxBegin:(HKWorkoutActivity *)activity {
  @synchronized(self) { [_activities addObject:activity]; }
}
- (HKWorkoutActivity *)_apxEndCurrent:(NSDate *)date {
  @synchronized(self) {
    HKWorkoutActivity *a = _activities.lastObject;
    if (!a || a.endDate) return nil;
    [a _apxSetEnd:[date laterDate:a.startDate]];
    return a;
  }
}
- (HKSeriesBuilder *)seriesBuilderForType:(HKSeriesType *)type {
  if (![type isEqual:[HKSeriesType workoutRouteType]]) return nil;
  @synchronized(self) {
    return _route ?: (_route = [[HKWorkoutRouteBuilder alloc] initWithHealthStore:_healthStore device:_device]);
  }
}
- (void)endCollectionWithEndDate:(NSDate *)endDate completion:(Done)completion {
  [self _apxDo:^NSError * {
    if (!self->_startDate || [endDate compare:self->_startDate] == NSOrderedAscending)
      return ApxHKError(HKErrorInvalidArgument, @"The collection has not begun, or it ends before that");
    self->_endDate = endDate;
    return nil;
  } completion:completion];
}
- (void)discardWorkout {
  @synchronized(self) { _over = YES; }
}
- (void)finishWorkoutWithCompletion:(void (^)(HKWorkout *, NSError *))completion {
  later(^{
    NSError *error;
    HKWorkout *w;
    NSArray *samples;
    @synchronized(self) {
      if (self->_over) error = over();
      else if (!self->_endDate) error = ApxHKError(HKErrorInvalidArgument, @"The collection has not ended");
      if (!error) {
        self->_over = YES;
        samples = self->_samples.allValues;
        NSDate *start = self->_startDate, *end = self->_endDate;
        for (HKWorkoutActivity *a in self->_activities)
          if (!a.endDate) [a _apxSetEnd:end];
        w = [[HKWorkout alloc] _initApx:self->_configuration start:start end:end duration:ApxHKActiveTime(self->_events, start, end)
                                 events:self->_events activities:self->_activities.count ? self->_activities : nil totals:@{}];
        [w _apxSetDevice:self->_device metadata:self->_metadata];
      }
    }
    HKSourceRevision *mine = [HKSourceRevision _apxMine];
    BOOL ok = w && ApxHKSave(@[ w ], mine, nil, &error) && (!samples.count || ApxHKSave(samples, mine, w, &error));
    // The one from the store, which knows its samples.
    HKWorkout *stored = ok ? (HKWorkout *)ApxHKSamples([HKObjectType workoutType], [HKQuery predicateForObjectWithUUID:w.UUID], 0).firstObject : nil;
    completion(stored, ok ? nil : error);
  });
}
@end

// ---- A session ----
// A device's sensors would measure. Here the source of live data is the store: what comes in there during the session, from
// the control command `health` or from the app, is collected.
@interface HKLiveWorkoutDataSource ()
- (NSPredicate *)_apxPredicate:(HKQuantityType *)type;
@end
@implementation HKLiveWorkoutDataSource {
  NSMutableDictionary<HKQuantityType *, id> *_types;  // to a predicate, or null
}
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore workoutConfiguration:(HKWorkoutConfiguration *)configuration {
  if (!(self = [super init])) return nil;
  _types = [NSMutableDictionary dictionary];
  if (!configuration) return self;
  NSMutableArray *ids = [@[ HKQuantityTypeIdentifierActiveEnergyBurned, HKQuantityTypeIdentifierBasalEnergyBurned, HKQuantityTypeIdentifierHeartRate ] mutableCopy];
  switch (configuration.activityType) {
    case HKWorkoutActivityTypeCycling: [ids addObject:HKQuantityTypeIdentifierDistanceCycling]; break;
    case HKWorkoutActivityTypeSwimming:
      [ids addObjectsFromArray:@[ HKQuantityTypeIdentifierDistanceSwimming, HKQuantityTypeIdentifierSwimmingStrokeCount ]];
      break;
    case HKWorkoutActivityTypeWheelchairWalkPace:
    case HKWorkoutActivityTypeWheelchairRunPace: [ids addObject:HKQuantityTypeIdentifierDistanceWheelchair]; break;
    case HKWorkoutActivityTypeRunning:
    case HKWorkoutActivityTypeWalking:
    case HKWorkoutActivityTypeHiking:
      [ids addObjectsFromArray:@[ HKQuantityTypeIdentifierDistanceWalkingRunning, HKQuantityTypeIdentifierStepCount ]];
      break;
    default: break;
  }
  for (HKQuantityTypeIdentifier id in ids) _types[[HKObjectType quantityTypeForIdentifier:id]] = [NSNull null];
  return self;
}
- (NSSet<HKQuantityType *> *)typesToCollect {
  @synchronized(self) { return [NSSet setWithArray:_types.allKeys]; }
}
- (void)enableCollectionForType:(HKQuantityType *)type predicate:(NSPredicate *)predicate {
  @synchronized(self) { _types[type] = predicate ?: [NSNull null]; }
}
- (void)disableCollectionForType:(HKQuantityType *)type {
  @synchronized(self) { [_types removeObjectForKey:type]; }
}
- (NSPredicate *)_apxPredicate:(HKQuantityType *)type {
  @synchronized(self) { return [_types[type] isKindOfClass:[NSPredicate class]] ? _types[type] : nil; }
}
@end

@interface HKLiveWorkoutBuilder ()
- (void)_apxSetSession:(HKWorkoutSession *)session;
- (void)_apxEvent:(HKWorkoutEvent *)event;
@end
@interface HKWorkoutSession ()
- (dispatch_queue_t)_apxQueue;
- (BOOL)_apxRanAt:(NSDate *)date;  // not in a pause, nor after its end
@end
@implementation HKLiveWorkoutBuilder {
  NSUInteger _seen;
  BOOL _collecting;
}
@synthesize dataSource = _dataSource, workoutSession = _workoutSession, delegate = _delegate, shouldCollectWorkoutEvents = _shouldCollectWorkoutEvents;
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore configuration:(HKWorkoutConfiguration *)configuration device:(HKDevice *)device {
  if ((self = [super initWithHealthStore:healthStore configuration:configuration device:device])) _shouldCollectWorkoutEvents = YES;
  return self;
}
- (void)_apxSetSession:(HKWorkoutSession *)session { _workoutSession = session; }
- (HKWorkoutActivity *)currentWorkoutActivity {
  HKWorkoutActivity *a = self.workoutActivities.lastObject;
  return a.endDate ? nil : a;
}
- (NSTimeInterval)elapsedTime { return [self elapsedTimeAtDate:self.endDate ?: [NSDate date]]; }
- (void)beginCollectionWithStartDate:(NSDate *)startDate completion:(Done)completion {
  [super beginCollectionWithStartDate:startDate completion:^(BOOL ok, NSError *error) {
    if (ok) {
      self->_seen = ApxHKAnchor();
      self->_collecting = YES;
      __weak HKLiveWorkoutBuilder *weak = self;
      ApxHKObserve(self, ^(NSSet<HKSampleType *> *types) { [weak _apxCollect:types]; });
    }
    if (completion) completion(ok, error);
  }];
}
- (void)_apxCollect:(NSSet<HKSampleType *> *)types {
  if (!_collecting || !_dataSource) return;
  NSMutableSet *got = [NSMutableSet set];
  NSUInteger now = ApxHKAnchor();
  // What was measured before it began, in a pause or after the end is not of this workout. A sample counts where it ends: one
  // may cover the minute before.
  NSPredicate *during = [NSPredicate predicateWithBlock:^BOOL(HKSample *s, NSDictionary *b) {
    return [s.endDate compare:self.startDate] != NSOrderedAscending && (!self->_workoutSession || [self->_workoutSession _apxRanAt:s.endDate]);
  }];
  for (HKQuantityType *t in _dataSource.typesToCollect) {
    if (![types containsObject:t]) continue;
    NSArray *new = [ApxHKSamples(t, [_dataSource _apxPredicate:t], _seen) filteredArrayUsingPredicate:during];
    BOOL ok;
    @synchronized(self) { ok = new.count && ![self _apxAdd:new]; }
    if (ok) [got addObject:t];
  }
  _seen = now;
  if (got.count) dispatch_async([_workoutSession _apxQueue] ?: dispatch_get_global_queue(0, 0), ^{ [self.delegate workoutBuilder:self didCollectDataOfTypes:got]; });
}
- (void)_apxEvent:(HKWorkoutEvent *)event {
  if (!_shouldCollectWorkoutEvents || !self.startDate) return;
  __weak HKLiveWorkoutBuilder *weak = self;
  [self addWorkoutEvents:@[ event ] completion:^(BOOL ok, NSError *error) {
    HKLiveWorkoutBuilder *self = weak;
    if (ok) [self.delegate workoutBuilderDidCollectEvent:self];
  }];
}
- (void)endCollectionWithEndDate:(NSDate *)endDate completion:(Done)completion {
  _collecting = NO;
  ApxHKUnobserve(self);
  [super endCollectionWithEndDate:endDate completion:completion];
}
- (void)discardWorkout {
  _collecting = NO;
  ApxHKUnobserve(self);
  [super discardWorkout];
}
@end

static __weak HKWorkoutSession *gCurrent;  // a second one ends the first
@implementation HKWorkoutSession {
  HKWorkoutConfiguration *_configuration;
  HKLiveWorkoutBuilder *_builder;
  HKWorkoutSessionState _state;
  NSDate *_startDate, *_endDate;
  NSMutableArray<NSDate *> *_pauses;  // the start and the end of each, the last perhaps without one
  dispatch_queue_t _queue;
}
@synthesize delegate = _delegate;
- (BOOL)_apxRanAt:(NSDate *)date {
  @synchronized(self) {
    if (_endDate && [date compare:_endDate] == NSOrderedDescending) return NO;
    for (NSUInteger i = 0; i < _pauses.count; i += 2)
      if ([date compare:_pauses[i]] == NSOrderedDescending && (i + 1 == _pauses.count || [date compare:_pauses[i + 1]] == NSOrderedAscending)) return NO;
    return YES;
  }
}
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore configuration:(HKWorkoutConfiguration *)configuration error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _configuration = [configuration copy];
  _state = HKWorkoutSessionStateNotStarted;
  _pauses = [NSMutableArray array];
  _queue = dispatch_queue_create("HealthKit session", DISPATCH_QUEUE_SERIAL);
  _builder = [[HKLiveWorkoutBuilder alloc] initWithHealthStore:healthStore ?: [HKHealthStore new] configuration:_configuration device:[HKDevice localDevice]];
  [_builder _apxSetSession:self];
  return self;
}
- (instancetype)initWithConfiguration:(HKWorkoutConfiguration *)configuration error:(NSError **)error {
  return [self initWithHealthStore:nil configuration:configuration error:error];
}
- (instancetype)initWithActivityType:(HKWorkoutActivityType)activityType locationType:(HKWorkoutSessionLocationType)locationType {
  HKWorkoutConfiguration *c = [HKWorkoutConfiguration new];
  c.activityType = activityType;
  c.locationType = locationType;
  return [self initWithHealthStore:nil configuration:c error:NULL];
}
- (dispatch_queue_t)_apxQueue { return _queue; }
- (HKLiveWorkoutBuilder *)associatedWorkoutBuilder { return _builder; }
- (HKWorkoutConfiguration *)workoutConfiguration { return [_configuration copy]; }
- (HKWorkoutActivityType)activityType { return _configuration.activityType; }
- (HKWorkoutSessionLocationType)locationType { return _configuration.locationType; }
- (HKWorkoutSessionType)type { return HKWorkoutSessionTypePrimary; }
- (HKWorkoutSessionState)state {
  @synchronized(self) { return _state; }
}
- (NSDate *)startDate { return _startDate; }
- (NSDate *)endDate { return _endDate; }
- (HKWorkoutActivity *)currentActivity { return _builder.currentWorkoutActivity; }
// The change happens now, and the delegate hears of it on its queue.
- (void)_apxGo:(HKWorkoutSessionState)to from:(NSArray<NSNumber *> *)allowed date:(NSDate *)date event:(HKWorkoutEventType)event {
  HKWorkoutSessionState from;
  @synchronized(self) {
    from = _state;
    if (![allowed containsObject:@(from)]) return;
    _state = to;
    if (to == HKWorkoutSessionStateRunning && !_startDate) _startDate = date;
    if (to == HKWorkoutSessionStatePaused || from == HKWorkoutSessionStatePaused) [_pauses addObject:date];
    if (to == HKWorkoutSessionStateStopped || (to == HKWorkoutSessionStateEnded && !_endDate)) _endDate = date;
  }
  HKWorkoutEvent *e = event ? [HKWorkoutEvent workoutEventWithType:event date:date] : nil;
  if (e) [_builder _apxEvent:e];
  dispatch_async(_queue, ^{
    [self.delegate workoutSession:self didChangeToState:to fromState:from date:date];
    if (e && [self.delegate respondsToSelector:@selector(workoutSession:didGenerateEvent:)]) [self.delegate workoutSession:self didGenerateEvent:e];
  });
}
#define FROM(...) (@[ __VA_ARGS__ ])
- (void)prepare {
  [self _apxGo:HKWorkoutSessionStatePrepared from:FROM(@(HKWorkoutSessionStateNotStarted)) date:[NSDate date] event:0];
}
- (void)startActivityWithDate:(NSDate *)date {
  HKWorkoutSession *other = gCurrent;
  if (other && other != self && other.state != HKWorkoutSessionStateEnded && other.state != HKWorkoutSessionStateNotStarted) {
    dispatch_async([other _apxQueue], ^{
      [other.delegate workoutSession:other didFailWithError:ApxHKError(HKErrorAnotherWorkoutSessionStarted, @"Another workout session has started")];
    });
    [other end];
  }
  gCurrent = self;
  [self _apxGo:HKWorkoutSessionStateRunning from:FROM(@(HKWorkoutSessionStateNotStarted), @(HKWorkoutSessionStatePrepared))
          date:date ?: [NSDate date] event:0];
}
- (void)pause {
  [self _apxGo:HKWorkoutSessionStatePaused from:FROM(@(HKWorkoutSessionStateRunning)) date:[NSDate date] event:HKWorkoutEventTypePause];
}
- (void)resume {
  [self _apxGo:HKWorkoutSessionStateRunning from:FROM(@(HKWorkoutSessionStatePaused)) date:[NSDate date] event:HKWorkoutEventTypeResume];
}
- (void)stopActivityWithDate:(NSDate *)date {
  [self _apxGo:HKWorkoutSessionStateStopped from:FROM(@(HKWorkoutSessionStateRunning), @(HKWorkoutSessionStatePaused))
          date:date ?: [NSDate date] event:0];
}
- (void)end {
  [self _apxGo:HKWorkoutSessionStateEnded
          from:FROM(@(HKWorkoutSessionStateNotStarted), @(HKWorkoutSessionStatePrepared), @(HKWorkoutSessionStateRunning),
                    @(HKWorkoutSessionStatePaused), @(HKWorkoutSessionStateStopped))
          date:[NSDate date] event:0];
}
- (void)beginNewActivityWithConfiguration:(HKWorkoutConfiguration *)configuration date:(NSDate *)date metadata:(NSDictionary *)metadata {
  [self endCurrentActivityOnDate:date];
  HKWorkoutActivity *a = [[HKWorkoutActivity alloc] initWithWorkoutConfiguration:configuration startDate:date endDate:nil metadata:metadata];
  [_builder _apxBegin:a];
  dispatch_async(_queue, ^{
    if ([self.delegate respondsToSelector:@selector(workoutSession:didBeginActivityWithConfiguration:date:)])
      [self.delegate workoutSession:self didBeginActivityWithConfiguration:configuration date:date];
    if ([self->_builder.delegate respondsToSelector:@selector(workoutBuilder:didBeginActivity:)])
      [self->_builder.delegate workoutBuilder:self->_builder didBeginActivity:a];
  });
}
- (void)endCurrentActivityOnDate:(NSDate *)date {
  HKWorkoutActivity *a = [_builder _apxEndCurrent:date];
  if (!a) return;
  dispatch_async(_queue, ^{
    if ([self.delegate respondsToSelector:@selector(workoutSession:didEndActivityWithConfiguration:date:)])
      [self.delegate workoutSession:self didEndActivityWithConfiguration:a.workoutConfiguration date:date];
    if ([self->_builder.delegate respondsToSelector:@selector(workoutBuilder:didEndActivity:)])
      [self->_builder.delegate workoutBuilder:self->_builder didEndActivity:a];
  });
}
static void noWatch(Done completion) {
  later(^{ if (completion) completion(NO, ApxHKError(HKErrorHealthDataUnavailable, @"There is no paired device")); });
}
- (void)startMirroringToCompanionDeviceWithCompletion:(Done)completion { noWatch(completion); }
- (void)stopMirroringToCompanionDeviceWithCompletion:(Done)completion { noWatch(completion); }
- (void)sendDataToRemoteWorkoutSession:(NSData *)data completion:(Done)completion { noWatch(completion); }
@end

// ---- Activity ----
// The day of a summary, in a predicate of an app's own: it is compared with date components, in their calendar.
@interface ApxHKDay : NSObject
@end
@implementation ApxHKDay {
  HKActivitySummary *_summary;
}
- (instancetype)initWithSummary:(HKActivitySummary *)summary {
  if ((self = [super init])) _summary = summary;
  return self;
}
- (NSComparisonResult)compare:(NSDateComponents *)with {
  if (![with isKindOfClass:[NSDateComponents class]]) ApxHKRaise(@"The day of an activity summary is compared with NSDateComponents, not %@", [with class]);
  return [@(ApxHKDayOf([_summary dateComponentsForCalendar:with.calendar ?: [NSCalendar currentCalendar]])) compare:@(ApxHKDayOf(with))];
}
- (BOOL)isEqual:(id)with { return [with isKindOfClass:[NSDateComponents class]] && [self compare:with] == NSOrderedSame; }
- (NSUInteger)hash { return 0; }
@end
@implementation HKActivitySummary {
  NSDate *_day;
}
@synthesize activityMoveMode = _activityMoveMode, activeEnergyBurned = _activeEnergyBurned, activeEnergyBurnedGoal = _activeEnergyBurnedGoal,
            appleMoveTime = _appleMoveTime, appleMoveTimeGoal = _appleMoveTimeGoal, appleExerciseTime = _appleExerciseTime,
            exerciseTimeGoal = _exerciseTimeGoal, appleStandHours = _appleStandHours, standHoursGoal = _standHoursGoal, paused = _paused;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if (!(self = [super init])) return nil;
  HKQuantity *kcal = [HKQuantity quantityWithUnit:[HKUnit kilocalorieUnit] doubleValue:0],
             *minutes = [HKQuantity quantityWithUnit:[HKUnit minuteUnit] doubleValue:0],
             *hours = [HKQuantity quantityWithUnit:[HKUnit countUnit] doubleValue:0];
  _activityMoveMode = HKActivityMoveModeActiveEnergy;
  _activeEnergyBurned = _activeEnergyBurnedGoal = kcal;
  _appleMoveTime = _appleMoveTimeGoal = _appleExerciseTime = minutes;
  _appleStandHours = hours;
  return self;
}
- (HKQuantity *)appleExerciseTimeGoal { return _exerciseTimeGoal ?: [HKQuantity quantityWithUnit:[HKUnit minuteUnit] doubleValue:0]; }
- (void)setAppleExerciseTimeGoal:(HKQuantity *)goal { _exerciseTimeGoal = goal; }
- (HKQuantity *)appleStandHoursGoal { return _standHoursGoal ?: [HKQuantity quantityWithUnit:[HKUnit countUnit] doubleValue:0]; }
- (void)setAppleStandHoursGoal:(HKQuantity *)goal { _standHoursGoal = goal; }
- (id)apxDateComponents { return [[ApxHKDay alloc] initWithSummary:self]; }  // for HKPredicateKeyPathDateComponents
- (NSDateComponents *)dateComponentsForCalendar:(NSCalendar *)calendar {
  NSDateComponents *c = [calendar components:NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                                    fromDate:_day ?: [NSDate date]];
  c.calendar = calendar;
  return c;
}
+ (NSArray<HKActivitySummary *> *)_apxAll {
  NSCalendar *calendar = [NSCalendar currentCalendar];
  NSDateComponents *day = [NSDateComponents new];
  day.day = 1;
  NSDate *anchor = [calendar startOfDayForDate:[NSDate date]];
  HKStatisticsCollection * (^byDay)(HKQuantityTypeIdentifier) = ^(HKQuantityTypeIdentifier id) {
    HKQuantityType *t = [HKObjectType quantityTypeForIdentifier:id];
    return [[HKStatisticsCollection alloc] _initApx:ApxHKSamples(t, nil, 0) type:t options:HKStatisticsOptionCumulativeSum anchor:anchor
                                         components:day];
  };
  HKStatisticsCollection *energy = byDay(HKQuantityTypeIdentifierActiveEnergyBurned), *exercise = byDay(HKQuantityTypeIdentifierAppleExerciseTime);
  NSMutableArray *out = [NSMutableArray array];
  for (HKStatistics *s in energy.statistics) {  // the goals are the user's, of whom nobody has asked any: 0
    HKActivitySummary *one = [self new];
    one->_day = s.startDate;
    one.activeEnergyBurned = s.sumQuantity;
    HKQuantity *time = [exercise statisticsForDate:s.startDate].sumQuantity;
    if (time) one.appleExerciseTime = time;
    [out addObject:one];
  }
  return out;
}
#define EACH(X)                                                                                                              \
  X(activeEnergyBurned) X(activeEnergyBurnedGoal) X(appleMoveTime) X(appleMoveTimeGoal) X(appleExerciseTime) X(exerciseTimeGoal) \
  X(appleStandHours) X(standHoursGoal)
- (id)copyWithZone:(NSZone *)zone {
  HKActivitySummary *s = [HKActivitySummary new];
  s->_day = _day;
  s->_activityMoveMode = _activityMoveMode;
  s->_paused = _paused;
#define COPY(name) s->_##name = _##name;
  EACH(COPY)
  return s;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_day forKey:@"day"];
  [coder encodeInteger:_activityMoveMode forKey:@"mode"];
  [coder encodeBool:_paused forKey:@"paused"];
#define WRITE(name) [coder encodeObject:_##name forKey:@#name];
  EACH(WRITE)
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  _day = [coder decodeObjectOfClass:[NSDate class] forKey:@"day"];
  _activityMoveMode = [coder decodeIntegerForKey:@"mode"];
  _paused = [coder decodeBoolForKey:@"paused"];
#define READ(name) _##name = [coder decodeObjectOfClass:[HKQuantity class] forKey:@#name];
  EACH(READ)
  return self;
}
@end
