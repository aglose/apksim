// The queries. Each runs its handlers on a queue of its own; those that keep running hear of changes until they are stopped.
#import "HK_Private.h"

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableSet<HKQuery *> *gRunning;  // the store holds them, as apps often do not

@implementation HKQuery {
  NSPredicate *_predicate;
  HKObjectType *_objectType;
  dispatch_queue_t _queue;
  enum { kNew, kRunning, kStopped } _state;
}
- (instancetype)_initApx:(HKObjectType *)type predicate:(NSPredicate *)predicate {
  if (!(self = [super init])) return nil;
  _objectType = type;
  _predicate = [predicate copy];
  return self;
}
- (NSPredicate *)predicate { return _predicate; }
- (HKObjectType *)objectType { return _objectType; }
- (HKSampleType *)sampleType { return [_objectType isKindOfClass:[HKSampleType class]] ? (HKSampleType *)_objectType : nil; }
- (BOOL)_apxStopped {
  os_unfair_lock_lock(&gLock);
  BOOL stopped = _state == kStopped;
  os_unfair_lock_unlock(&gLock);
  return stopped;
}
- (void)_apxExecute {
  os_unfair_lock_lock(&gLock);
  BOOL first = _state == kNew;
  if (first) {
    _state = kRunning;
    if (!gRunning) gRunning = [NSMutableSet set];
    [gRunning addObject:self];
  }
  os_unfair_lock_unlock(&gLock);
  if (!first) ApxHKRaise(@"%@ has been executed before: a query runs once", self);
  _queue = dispatch_queue_create("HealthKit query", DISPATCH_QUEUE_SERIAL);
  if ([self _apxKeepsRunning]) {
    __weak HKQuery *weak = self;
    ApxHKObserve(self, ^(NSSet<HKSampleType *> *types) {
      HKQuery *query = weak;
      if (query) dispatch_async(query->_queue, ^{
        if (![query _apxStopped]) [query _apxChanged:types];
      });
    });
  }
  dispatch_async(_queue, ^{
    if (![self _apxStopped]) [self _apxStart];
    if (![self _apxKeepsRunning]) [self _apxStop];
  });
}
- (void)_apxStop {
  os_unfair_lock_lock(&gLock);
  _state = kStopped;
  [gRunning removeObject:self];
  os_unfair_lock_unlock(&gLock);
  ApxHKUnobserve(self);
}
- (BOOL)_apxKeepsRunning { return NO; }
- (void)_apxStart {}
- (void)_apxChanged:(NSSet<HKSampleType *> *)types {}
@end

@implementation HKQueryDescriptor {
  HKSampleType *_sampleType;
  NSPredicate *_predicate;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithSampleType:(HKSampleType *)sampleType predicate:(NSPredicate *)predicate {
  if ((self = [super init])) _sampleType = sampleType, _predicate = [predicate copy];
  return self;
}
- (HKSampleType *)sampleType { return _sampleType; }
- (NSPredicate *)predicate { return _predicate; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_sampleType forKey:@"type"];
  [coder encodeObject:_predicate forKey:@"predicate"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithSampleType:[coder decodeObjectOfClass:[HKObjectType class] forKey:@"type"]
                        predicate:[coder decodeObjectOfClass:[NSPredicate class] forKey:@"predicate"]];
}
@end
static NSError *readError(NSArray<HKQueryDescriptor *> *descriptors) {
  for (HKQueryDescriptor *d in descriptors) {
    HKErrorCode code = ApxHKReadError(d.sampleType);
    if (code) return ApxHKError(code, @"Authorization not determined");
  }
  return nil;
}
static NSArray<HKQueryDescriptor *> *one(HKSampleType *type, NSPredicate *predicate) {
  if (!type) ApxHKRaise(@"A query needs a sample type");
  return @[ [[HKQueryDescriptor alloc] initWithSampleType:type predicate:predicate] ];
}

@implementation HKSampleQuery {
  NSArray<HKQueryDescriptor *> *_descriptors;
  NSUInteger _limit;
  NSArray<NSSortDescriptor *> *_sortDescriptors;
  void (^_handler)(HKSampleQuery *, NSArray<__kindof HKSample *> *, NSError *);
}
- (instancetype)_initApx:(NSArray<HKQueryDescriptor *> *)descriptors limit:(NSUInteger)limit
                    sort:(NSArray<NSSortDescriptor *> *)sort handler:(void (^)(HKSampleQuery *, NSArray<__kindof HKSample *> *, NSError *))handler {
  BOOL single = descriptors.count == 1;
  if (!(self = [super _initApx:single ? descriptors[0].sampleType : nil predicate:single ? descriptors[0].predicate : nil])) return nil;
  _descriptors = [descriptors copy];
  _limit = limit;
  _sortDescriptors = [sort copy];
  _handler = [handler copy];
  return self;
}
- (instancetype)initWithSampleType:(HKSampleType *)type predicate:(NSPredicate *)predicate limit:(NSUInteger)limit
                   sortDescriptors:(NSArray<NSSortDescriptor *> *)sort
                    resultsHandler:(void (^)(HKSampleQuery *, NSArray<__kindof HKSample *> *, NSError *))handler {
  return [self _initApx:one(type, predicate) limit:limit sort:sort handler:handler];
}
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)descriptors limit:(NSInteger)limit
                          resultsHandler:(void (^)(HKSampleQuery *, NSArray<__kindof HKSample *> *, NSError *))handler {
  return [self _initApx:descriptors limit:MAX(limit, 0) sort:nil handler:handler];
}
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)descriptors limit:(NSInteger)limit
                         sortDescriptors:(NSArray<NSSortDescriptor *> *)sort
                          resultsHandler:(void (^)(HKSampleQuery *, NSArray<__kindof HKSample *> *, NSError *))handler {
  return [self _initApx:descriptors limit:MAX(limit, 0) sort:sort handler:handler];
}
- (NSUInteger)limit { return _limit; }
- (NSArray<NSSortDescriptor *> *)sortDescriptors { return _sortDescriptors; }
- (void)_apxStart {
  NSError *error = readError(_descriptors);
  if (error) return _handler(self, nil, error);
  NSMutableArray *all = [NSMutableArray array];
  for (HKQueryDescriptor *d in _descriptors)
    for (HKSample *s in ApxHKSamples(d.sampleType, d.predicate, 0))
      if (_descriptors.count == 1 || ![all containsObject:s]) [all addObject:s];
  if (_sortDescriptors.count) [all sortUsingDescriptors:_sortDescriptors];
  if (_limit && all.count > _limit) [all removeObjectsInRange:NSMakeRange(_limit, all.count - _limit)];
  _handler(self, all, nil);
}
@end

@implementation HKCorrelationQuery {
  NSDictionary<HKSampleType *, NSPredicate *> *_samplePredicates;
  void (^_handler)(HKCorrelationQuery *, NSArray<__kindof HKSample *> *, NSError *);
}
- (instancetype)initWithType:(HKCorrelationType *)type predicate:(NSPredicate *)predicate
            samplePredicates:(NSDictionary<HKSampleType *, NSPredicate *> *)samplePredicates
                  completion:(void (^)(HKCorrelationQuery *, NSArray<HKCorrelation *> *, NSError *))completion {
  if (!(self = [super _initApx:type predicate:predicate])) return nil;
  _samplePredicates = [samplePredicates copy];
  _handler = [completion copy];
  return self;
}
- (HKCorrelationType *)correlationType { return (HKCorrelationType *)self.objectType; }
- (NSDictionary *)samplePredicates { return _samplePredicates; }
- (void)_apxStart {
  NSError *error = readError(one(self.correlationType, nil));
  if (error) return _handler(self, nil, error);
  NSArray *all = ApxHKSamples(self.correlationType, self.predicate, 0);
  _handler(self, [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(HKCorrelation *c, NSDictionary *b) {
    for (HKSampleType *t in self->_samplePredicates)
      if (![[c objectsForType:t] filteredSetUsingPredicate:self->_samplePredicates[t]].count) return NO;
    return YES;
  }]], nil);
}
@end

@implementation HKSourceQuery {
  void (^_handler)(HKSourceQuery *, NSSet<HKSource *> *, NSError *);
}
- (instancetype)initWithSampleType:(HKSampleType *)type samplePredicate:(NSPredicate *)predicate
                 completionHandler:(void (^)(HKSourceQuery *, NSSet<HKSource *> *, NSError *))handler {
  if ((self = [super _initApx:type predicate:predicate])) _handler = [handler copy];
  return self;
}
- (void)_apxStart {
  NSError *error = readError(one(self.sampleType, nil));
  if (error) return _handler(self, nil, error);
  _handler(self, [NSSet setWithArray:[ApxHKSamples(self.sampleType, self.predicate, 0) valueForKeyPath:@"sourceRevision.source"]], nil);
}
@end

@implementation HKObserverQuery {
  NSArray<HKQueryDescriptor *> *_descriptors;
  void (^_handler)(HKObserverQuery *, NSSet<HKSampleType *> *, HKObserverQueryCompletionHandler, NSError *);
}
- (instancetype)initWithSampleType:(HKSampleType *)type predicate:(NSPredicate *)predicate
                     updateHandler:(void (^)(HKObserverQuery *, HKObserverQueryCompletionHandler, NSError *))handler {
  if (!(self = [super _initApx:type predicate:predicate])) return nil;
  _descriptors = one(type, predicate);
  _handler = ^(HKObserverQuery *q, NSSet *types, HKObserverQueryCompletionHandler done, NSError *error) { handler(q, done, error); };
  return self;
}
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)descriptors
                           updateHandler:(void (^)(HKObserverQuery *, NSSet<HKSampleType *> *, HKObserverQueryCompletionHandler, NSError *))handler {
  if (!(self = [super _initApx:nil predicate:nil])) return nil;
  _descriptors = [descriptors copy];
  _handler = [handler copy];
  return self;
}
- (BOOL)_apxKeepsRunning { return YES; }
// It is called once when it starts, which the documentation does not say and apps count on.
- (void)_apxStart {
  NSError *error = readError(_descriptors);
  _handler(self, error ? nil : [NSSet setWithArray:[_descriptors valueForKey:@"sampleType"]], ^{}, error);
}
- (void)_apxChanged:(NSSet<HKSampleType *> *)types {
  NSMutableSet *mine = [NSMutableSet setWithArray:[_descriptors valueForKey:@"sampleType"]];
  [mine intersectSet:types];
  if (mine.count) _handler(self, mine, ^{}, nil);
}
@end

@implementation HKQueryAnchor {
  NSUInteger _value;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)anchorFromValue:(NSUInteger)value {
  HKQueryAnchor *a = [self new];
  a->_value = value;
  return a;
}
- (NSUInteger)_apxValue { return _value; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(HKQueryAnchor *)o { return self == o || ([o isKindOfClass:[HKQueryAnchor class]] && o->_value == _value); }
- (NSUInteger)hash { return _value; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInteger:_value forKey:@"anchor"]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [HKQueryAnchor anchorFromValue:[coder decodeIntegerForKey:@"anchor"]]; }
@end

@implementation HKAnchoredObjectQuery {
  NSArray<HKQueryDescriptor *> *_descriptors;
  NSUInteger _anchor, _limit;
  void (^_handler)(HKAnchoredObjectQuery *, NSArray<__kindof HKSample *> *, NSArray<HKDeletedObject *> *, HKQueryAnchor *, NSError *);
}
@synthesize updateHandler = _updateHandler;
- (instancetype)initWithQueryDescriptors:(NSArray<HKQueryDescriptor *> *)descriptors anchor:(HKQueryAnchor *)anchor limit:(NSInteger)limit
                          resultsHandler:(void (^)(HKAnchoredObjectQuery *, NSArray<__kindof HKSample *> *, NSArray<HKDeletedObject *> *, HKQueryAnchor *, NSError *))handler {
  BOOL single = descriptors.count == 1;
  if (!(self = [super _initApx:single ? descriptors[0].sampleType : nil predicate:single ? descriptors[0].predicate : nil])) return nil;
  _descriptors = [descriptors copy];
  _anchor = [anchor _apxValue];
  _limit = MAX(limit, 0);
  _handler = [handler copy];
  return self;
}
- (instancetype)initWithType:(HKSampleType *)type predicate:(NSPredicate *)predicate anchor:(HKQueryAnchor *)anchor limit:(NSUInteger)limit
              resultsHandler:(void (^)(HKAnchoredObjectQuery *, NSArray<__kindof HKSample *> *, NSArray<HKDeletedObject *> *, HKQueryAnchor *, NSError *))handler {
  return [self initWithQueryDescriptors:one(type, predicate) anchor:anchor limit:limit resultsHandler:handler];
}
- (instancetype)initWithType:(HKSampleType *)type predicate:(NSPredicate *)predicate anchor:(NSUInteger)anchor limit:(NSUInteger)limit
           completionHandler:(void (^)(HKAnchoredObjectQuery *, NSArray<__kindof HKSample *> *, NSUInteger, NSError *))handler {
  return [self initWithType:type predicate:predicate anchor:[HKQueryAnchor anchorFromValue:anchor] limit:limit
             resultsHandler:^(HKAnchoredObjectQuery *q, NSArray *added, NSArray *deleted, HKQueryAnchor *new, NSError *error) {
               handler(q, added, [new _apxValue], error);
             }];
}
- (BOOL)_apxKeepsRunning { return _updateHandler != nil; }
// What is new since the anchor, which moves on. Returns whether there is anything.
- (BOOL)_apxNext:(NSArray **)added deleted:(NSArray **)deleted {
  NSUInteger now = ApxHKAnchor();
  NSMutableArray<HKSample *> *a = [NSMutableArray array];
  NSMutableArray<HKDeletedObject *> *d = [NSMutableArray array];
  for (HKQueryDescriptor *q in _descriptors) {
    [a addObjectsFromArray:ApxHKSamples(q.sampleType, q.predicate, _anchor)];
    for (HKDeletedObject *o in ApxHKDeleted(q.sampleType, _anchor)) {
      HKObject *was = [o _apxObject];  // unknown for one of an earlier run
      if (!q.predicate || !was || [q.predicate evaluateWithObject:was]) [d addObject:o];
    }
  }
  if (_descriptors.count > 1)
    [a sortUsingComparator:^NSComparisonResult(HKSample *x, HKSample *y) {
      return x->_apxAnchor < y->_apxAnchor ? NSOrderedAscending : x->_apxAnchor > y->_apxAnchor ? NSOrderedDescending : NSOrderedSame;
    }];
  if (_limit && a.count > _limit) {
    // What was saved at one go has one anchor and stays together, so that nothing is left out the next time.
    NSUInteger end = _limit;
    now = a[end - 1]->_apxAnchor;
    while (end < a.count && a[end]->_apxAnchor == now) end++;
    [a removeObjectsInRange:NSMakeRange(end, a.count - end)];
  }
  _anchor = MAX(_anchor, now);
  *added = a;
  *deleted = d;
  return a.count || d.count;
}
- (void)_apxStart {
  NSError *error = readError(_descriptors);
  if (error) return _handler(self, nil, nil, nil, error);
  NSArray *added, *deleted;
  [self _apxNext:&added deleted:&deleted];
  _handler(self, added, deleted, [HKQueryAnchor anchorFromValue:_anchor], nil);
}
- (void)_apxChanged:(NSSet<HKSampleType *> *)types {
  NSArray *added, *deleted;
  if ([self _apxNext:&added deleted:&deleted])
    _updateHandler(self, added, deleted, [HKQueryAnchor anchorFromValue:_anchor], nil);
}
@end

void ApxHKCheckOptions(HKQuantityType *type, HKStatisticsOptions options) {
  BOOL sums = type.aggregationStyle == HKQuantityAggregationStyleCumulative;
  HKStatisticsOptions discrete = HKStatisticsOptionDiscreteAverage | HKStatisticsOptionDiscreteMin | HKStatisticsOptionDiscreteMax;
  if (options & (sums ? discrete : HKStatisticsOptionCumulativeSum))
    ApxHKRaise(@"Statistics options for %@ data types cannot be specified for %@", sums ? @"discrete" : @"cumulative", type);
}
static HKQuantityType *quantityType(HKQuantityType *type, HKStatisticsOptions options) {
  if (![type isKindOfClass:[HKQuantityType class]]) ApxHKRaise(@"Statistics are of a quantity type, not %@", type);
  ApxHKCheckOptions(type, options);
  return type;
}
@implementation HKStatisticsQuery {
  HKStatisticsOptions _options;
  void (^_handler)(HKStatisticsQuery *, HKStatistics *, NSError *);
}
- (instancetype)initWithQuantityType:(HKQuantityType *)type quantitySamplePredicate:(NSPredicate *)predicate
                             options:(HKStatisticsOptions)options
                   completionHandler:(void (^)(HKStatisticsQuery *, HKStatistics *, NSError *))handler {
  if (!(self = [super _initApx:quantityType(type, options) predicate:predicate])) return nil;
  _options = options;
  _handler = [handler copy];
  return self;
}
- (void)_apxStart {
  NSError *error = readError(one(self.sampleType, nil));
  if (error) return _handler(self, nil, error);
  NSArray *all = ApxHKSamples(self.sampleType, self.predicate, 0);
  if (!all.count) return _handler(self, nil, ApxHKError(HKErrorNoData, @"No data available for the specified predicate."));
  _handler(self, [HKStatistics _apxOf:all type:(HKQuantityType *)self.sampleType start:nil end:nil options:_options clip:NO], nil);
}
@end

@implementation HKStatisticsCollectionQuery {
  HKStatisticsOptions _options;
  NSDate *_anchorDate;
  NSDateComponents *_intervalComponents;
  NSUInteger _seen;
}
@synthesize initialResultsHandler = _initialResultsHandler, statisticsUpdateHandler = _statisticsUpdateHandler;
- (instancetype)initWithQuantityType:(HKQuantityType *)type quantitySamplePredicate:(NSPredicate *)predicate
                             options:(HKStatisticsOptions)options anchorDate:(NSDate *)anchorDate
                  intervalComponents:(NSDateComponents *)intervalComponents {
  if (!(self = [super _initApx:quantityType(type, options) predicate:predicate])) return nil;
  if (!anchorDate || !intervalComponents) ApxHKRaise(@"HKStatisticsCollectionQuery needs an anchorDate and intervalComponents");
  _options = options;
  _anchorDate = anchorDate;
  _intervalComponents = [intervalComponents copy];
  return self;
}
- (NSDate *)anchorDate { return _anchorDate; }
- (NSDateComponents *)intervalComponents { return _intervalComponents; }
- (HKStatisticsOptions)options { return _options; }
- (BOOL)_apxKeepsRunning { return _statisticsUpdateHandler != nil; }
- (HKStatisticsCollection *)_apxCollection {
  return [[HKStatisticsCollection alloc] _initApx:ApxHKSamples(self.sampleType, self.predicate, 0) type:(HKQuantityType *)self.sampleType
                                          options:_options anchor:_anchorDate components:_intervalComponents];
}
- (void)_apxStart {
  NSError *error = readError(one(self.sampleType, nil));
  _seen = ApxHKAnchor();
  if (_initialResultsHandler) _initialResultsHandler(self, error ? nil : [self _apxCollection], error);
}
- (void)_apxChanged:(NSSet<HKSampleType *> *)types {
  if (![types containsObject:self.sampleType]) return;
  NSArray<HKSample *> *new = ApxHKSamples(self.sampleType, self.predicate, _seen);
  NSArray *gone = ApxHKDeleted(self.sampleType, _seen);
  _seen = ApxHKAnchor();
  if (!new.count && !gone.count) return;
  HKStatisticsCollection *all = [self _apxCollection];
  if (!new.count) return _statisticsUpdateHandler(self, nil, all, nil);
  // Once for each interval that has got something.
  NSMutableOrderedSet<NSNumber *> *touched = [NSMutableOrderedSet orderedSet];
  for (HKSample *s in new) [touched addObjectsFromArray:[all _apxIndexesOf:s]];
  for (NSNumber *i in touched) _statisticsUpdateHandler(self, [all _apxAt:i.integerValue], all, nil);
}
@end

@implementation HKQuantitySeriesSampleQuery {
  void (^_handler)(HKQuantitySeriesSampleQuery *, HKQuantity *, NSDateInterval *, HKQuantitySample *, BOOL, NSError *);
}
@synthesize includeSample = _includeSample, orderByQuantitySampleStartDate = _orderByQuantitySampleStartDate;
- (instancetype)initWithQuantityType:(HKQuantityType *)type predicate:(NSPredicate *)predicate
                     quantityHandler:(void (^)(HKQuantitySeriesSampleQuery *, HKQuantity *, NSDateInterval *, HKQuantitySample *, BOOL, NSError *))handler {
  if ((self = [super _initApx:type predicate:predicate])) _handler = [handler copy];
  return self;
}
- (instancetype)initWithSample:(HKQuantitySample *)sample
               quantityHandler:(void (^)(HKQuantitySeriesSampleQuery *, HKQuantity *, NSDate *, BOOL, NSError *))handler {
  return [self initWithQuantityType:sample.quantityType predicate:[HKQuery predicateForObjectWithUUID:sample.UUID]
                    quantityHandler:^(HKQuantitySeriesSampleQuery *q, HKQuantity *v, NSDateInterval *i, HKQuantitySample *s, BOOL done, NSError *error) {
                      handler(q, v, i.startDate, done, error);
                    }];
}
- (void)_apxStart {
  NSError *error = readError(one(self.sampleType, nil));
  if (error) return _handler(self, nil, nil, nil, YES, error);
  NSArray<HKQuantitySample *> *samples = (id)[ApxHKSamples(self.sampleType, self.predicate, 0)
      sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"startDate" ascending:YES] ]];
  NSMutableArray *all = [NSMutableArray array];
  for (HKQuantitySample *s in samples)
    for (ApxHKPoint *p in [s _apxPoints]) [all addObject:@[ p, s ]];
  if (!_orderByQuantitySampleStartDate)
    [all sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
      return [((ApxHKPoint *)a[0]).start compare:((ApxHKPoint *)b[0]).start];
    }];
  if (!all.count) return _handler(self, nil, nil, nil, YES, nil);
  for (NSUInteger i = 0; i < all.count && ![self _apxStopped]; i++) {
    ApxHKPoint *p = all[i][0];
    _handler(self, [HKQuantity quantityWithUnit:((HKQuantityType *)self.sampleType)._apxUnit doubleValue:p.value],
             [[NSDateInterval alloc] initWithStartDate:p.start endDate:p.end], _includeSample ? all[i][1] : nil, i + 1 == all.count, nil);
  }
}
@end

@implementation HKWorkoutRouteQuery {
  HKWorkoutRoute *_route;
  NSDateInterval *_interval;
  void (^_handler)(HKWorkoutRouteQuery *, NSArray<CLLocation *> *, BOOL, NSError *);
}
- (instancetype)initWithRoute:(HKWorkoutRoute *)route
                  dataHandler:(void (^)(HKWorkoutRouteQuery *, NSArray<CLLocation *> *, BOOL, NSError *))handler {
  return [self initWithRoute:route dateInterval:nil dataHandler:handler];
}
- (instancetype)initWithRoute:(HKWorkoutRoute *)route dateInterval:(NSDateInterval *)interval
                  dataHandler:(void (^)(HKWorkoutRouteQuery *, NSArray<CLLocation *> *, BOOL, NSError *))handler {
  if (!(self = [super _initApx:route.sampleType predicate:nil])) return nil;
  _route = route;
  _interval = interval;
  _handler = [handler copy];
  return self;
}
- (void)_apxStart {
  NSArray<CLLocation *> *all = [_route _apxLocations];
  if (_interval)
    all = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CLLocation *l, NSDictionary *b) {
      return [self->_interval containsDate:l.timestamp];
    }]];
  NSUInteger at = 0;
  do {  // in parts, as documented
    NSUInteger n = MIN(all.count - at, 100);
    _handler(self, [all subarrayWithRange:NSMakeRange(at, n)], at + n == all.count, nil);
    at += n;
  } while (at < all.count && ![self _apxStopped]);
}
@end

@implementation HKActivitySummaryQuery {
  void (^_handler)(HKActivitySummaryQuery *, NSArray<HKActivitySummary *> *, NSError *);
}
@synthesize updateHandler = _updateHandler;
- (instancetype)initWithPredicate:(NSPredicate *)predicate
                   resultsHandler:(void (^)(HKActivitySummaryQuery *, NSArray<HKActivitySummary *> *, NSError *))handler {
  if ((self = [super _initApx:[HKObjectType activitySummaryType] predicate:predicate])) _handler = [handler copy];
  return self;
}
- (BOOL)_apxKeepsRunning { return _updateHandler != nil; }
- (NSArray<HKActivitySummary *> *)_apxSummaries {
  NSArray *all = [HKActivitySummary _apxAll];
  return self.predicate ? [all filteredArrayUsingPredicate:self.predicate] : all;
}
- (void)_apxStart {
  HKErrorCode code = ApxHKReadError(self.objectType);
  _handler(self, code ? nil : [self _apxSummaries], code ? ApxHKError(code, @"Authorization not determined") : nil);
}
- (void)_apxChanged:(NSSet<HKSampleType *> *)types {
  if ([types containsObject:[HKObjectType quantityTypeForIdentifier:HKQuantityTypeIdentifierActiveEnergyBurned]])
    _updateHandler(self, [self _apxSummaries], nil);
}
@end
