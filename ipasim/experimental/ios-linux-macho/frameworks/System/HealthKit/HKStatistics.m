#import "HK_Private.h"

static HKQuantity *quantity(HKQuantityType *type, double value) {
  return [HKQuantity quantityWithUnit:type._apxUnit doubleValue:value];
}
// What the options ask for, of some points in the order of their time: average, minimum, maximum, sum, recent, interval, duration.
static NSDictionary *calculate(NSArray<ApxHKPoint *> *points, HKQuantityType *type, HKStatisticsOptions options) {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  if (!points.count) return d;
  HKQuantityAggregationStyle style = type.aggregationStyle;
  double min = INFINITY, max = -INFINITY, sum = 0, time = 0, weighted = 0, moments = 0;
  NSUInteger instants = 0;  // readings of one moment
  for (ApxHKPoint *p in points) {
    double seconds = [p.end timeIntervalSinceDate:p.start], v = p.value;
    min = fmin(min, v);
    max = fmax(max, v);
    double x = style == HKQuantityAggregationStyleDiscreteEquivalentContinuousLevel ? pow(10, v / 10) : v;
    sum += x;
    weighted += x * seconds;
    time += seconds;
    if (!(seconds > 0)) moments += x, instants++;
  }
  // By time where the type wants it and the samples have any; the equivalent level is that of the mean energy. A reading of one
  // moment counts as much as one that lasts as long as the others do on average (UNDOCUMENTED).
  double mean = sum / points.count;
  if (time > 0 && style != HKQuantityAggregationStyleDiscreteArithmetic) {
    double each = time / (points.count - instants);
    mean = (weighted + moments * each) / (time + instants * each);
  }
  if (style == HKQuantityAggregationStyleDiscreteEquivalentContinuousLevel) mean = 10 * log10(mean);
  if (options & HKStatisticsOptionDiscreteAverage) d[@"average"] = quantity(type, mean);
  if (options & HKStatisticsOptionDiscreteMin) d[@"minimum"] = quantity(type, min);
  if (options & HKStatisticsOptionDiscreteMax) d[@"maximum"] = quantity(type, max);
  if (options & HKStatisticsOptionCumulativeSum) d[@"sum"] = quantity(type, sum);
  if (options & HKStatisticsOptionDuration) d[@"duration"] = [HKQuantity quantityWithUnit:[HKUnit secondUnit] doubleValue:time];
  if (options & HKStatisticsOptionMostRecent) {
    ApxHKPoint *last = points[0];
    for (ApxHKPoint *p in points)
      if ([p.end compare:last.end] != NSOrderedAscending) last = p;
    d[@"recent"] = quantity(type, last.value);
    d[@"interval"] = [[NSDateInterval alloc] initWithStartDate:last.start endDate:last.end];
  }
  return d;
}
// Two sources may have counted the same steps. Where they overlap in time the first one's count: the phone's own and what
// was put in by hand before the apps, and of those the one that began. HealthKit's order is the user's choice; the rest is
// UNDOCUMENTED.
static NSArray<ApxHKPoint *> *merge(NSDictionary<HKSource *, NSArray<ApxHKPoint *> *> *bySource) {
  if (bySource.count < 2) return bySource.allValues.firstObject;
  NSArray *order = [bySource.allKeys sortedArrayUsingComparator:^NSComparisonResult(HKSource *a, HKSource *b) {
    BOOL x = [a.bundleIdentifier hasPrefix:@"com.apple."], y = [b.bundleIdentifier hasPrefix:@"com.apple."];
    if (x != y) return x ? NSOrderedAscending : NSOrderedDescending;
    return [bySource[a][0].start compare:bySource[b][0].start] ?: [a.bundleIdentifier compare:b.bundleIdentifier];
  }];
  NSMutableArray<ApxHKPoint *> *all = [NSMutableArray array];
  for (HKSource *s in order) {
    NSArray<ApxHKPoint *> *before = [all copy];  // in the order of time
    NSUInteger from = 0;
    for (ApxHKPoint *p in bySource[s]) {
      double a = p.start.timeIntervalSinceReferenceDate, b = p.end.timeIntervalSinceReferenceDate, covered = 0, reached = a;
      while (from < before.count && before[from].end.timeIntervalSinceReferenceDate <= a) from++;
      for (NSUInteger i = from; i < before.count; i++) {
        double x = fmax(reached, before[i].start.timeIntervalSinceReferenceDate),
               y = fmin(b, before[i].end.timeIntervalSinceReferenceDate);
        if (before[i].start.timeIntervalSinceReferenceDate > b) break;
        if (y > x) covered += y - x, reached = y;
        else if (a == b && y >= a) covered = 1;
      }
      double left = b > a ? 1 - covered / (b - a) : 1 - covered;
      if (left <= 1e-9) continue;
      ApxHKPoint *q = [ApxHKPoint new];
      q.value = p.value * left;
      q.start = p.start;
      q.end = p.end;
      [all addObject:q];
    }
    [all sortUsingComparator:^NSComparisonResult(ApxHKPoint *p, ApxHKPoint *q) { return [p.start compare:q.start]; }];
  }
  return all;
}

@implementation HKStatistics {
  NSDate *_startDate, *_endDate;
  HKQuantityType *_quantityType;
  NSDictionary<NSString *, id> *_values;
  NSDictionary<HKSource *, NSDictionary<NSString *, id> *> *_bySource;  // nil: not asked for
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (HKStatistics *)_apxOf:(NSArray<HKQuantitySample *> *)samples type:(HKQuantityType *)type start:(NSDate *)start
                     end:(NSDate *)end options:(HKStatisticsOptions)options clip:(BOOL)clip {
  BOOL sums = type.aggregationStyle == HKQuantityAggregationStyleCumulative;
  NSMutableDictionary<HKSource *, NSMutableArray<ApxHKPoint *> *> *by = [NSMutableDictionary dictionary];
  for (HKQuantitySample *s in samples)
    for (ApxHKPoint *p in [s _apxPoints]) {
      ApxHKPoint *q = p;
      if (clip) {
        if ([p.start compare:end] != NSOrderedAscending || [p.end compare:start] == NSOrderedAscending) continue;
        NSDate *a = [p.start compare:start] == NSOrderedAscending ? start : p.start, *b = [p.end compare:end] == NSOrderedDescending ? end : p.end;
        double whole = [p.end timeIntervalSinceDate:p.start], part = [b timeIntervalSinceDate:a];
        if (whole > 0 && part <= 0) continue;
        if (part < whole) {  // it goes on in another interval, where the rest of a sum belongs
          q = [ApxHKPoint new];
          q.value = sums ? p.value * part / whole : p.value;
          q.start = a;
          q.end = b;
        }
      }
      if (!by[s.source]) by[s.source] = [NSMutableArray array];
      [by[s.source] addObject:q];
    }
  NSMutableArray<ApxHKPoint *> *all = [NSMutableArray array];
  for (HKSource *s in by) {
    [by[s] sortUsingComparator:^NSComparisonResult(ApxHKPoint *a, ApxHKPoint *b) { return [a.start compare:b.start]; }];
    [all addObjectsFromArray:by[s]];
  }
  HKStatistics *r = [self new];
  r->_quantityType = type;
  r->_startDate = start ?: [all valueForKeyPath:@"@min.start"];
  r->_endDate = end ?: [all valueForKeyPath:@"@max.end"];
  r->_values = calculate(sums ? merge(by) : all, type, options);
  if (options & HKStatisticsOptionSeparateBySource) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (HKSource *s in by) d[s] = calculate(by[s], type, options);
    r->_bySource = d;
  }
  return r;
}
+ (HKStatistics *)_apxSum:(HKQuantity *)sum type:(HKQuantityType *)type start:(NSDate *)start end:(NSDate *)end {
  HKStatistics *r = [self new];
  r->_quantityType = type;
  r->_startDate = start;
  r->_endDate = end;
  r->_values = @{@"sum" : sum};
  return r;
}
- (BOOL)_apxEmpty { return !_values.count && !_bySource.count; }
- (NSDate *)startDate { return _startDate; }
- (NSDate *)endDate { return _endDate; }
- (HKQuantityType *)quantityType { return _quantityType; }
- (NSArray<HKSource *> *)sources { return _bySource.allKeys; }
#define VALUE(type, method, key)              \
  -(type *)method { return _values[@key]; } \
  -(type *)method##ForSource : (HKSource *)source { return source ? _bySource[source][@key] : nil; }
VALUE(HKQuantity, averageQuantity, "average")
VALUE(HKQuantity, minimumQuantity, "minimum")
VALUE(HKQuantity, maximumQuantity, "maximum")
VALUE(HKQuantity, sumQuantity, "sum")
VALUE(HKQuantity, duration, "duration")
VALUE(HKQuantity, mostRecentQuantity, "recent")
VALUE(NSDateInterval, mostRecentQuantityDateInterval, "interval")
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_startDate forKey:@"start"];
  [coder encodeObject:_endDate forKey:@"end"];
  [coder encodeObject:_quantityType forKey:@"type"];
  [coder encodeObject:_values forKey:@"values"];
  [coder encodeObject:_bySource forKey:@"sources"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super init])) return nil;
  NSSet *classes = [NSSet setWithArray:@[ [NSDictionary class], [NSString class], [HKQuantity class], [HKSource class], [NSDateInterval class] ]];
  _startDate = [coder decodeObjectOfClass:[NSDate class] forKey:@"start"];
  _endDate = [coder decodeObjectOfClass:[NSDate class] forKey:@"end"];
  _quantityType = [coder decodeObjectOfClass:[HKObjectType class] forKey:@"type"];
  _values = [coder decodeObjectOfClasses:classes forKey:@"values"];
  _bySource = [coder decodeObjectOfClasses:classes forKey:@"sources"];
  return self;
}
- (NSString *)description {
  return [NSString stringWithFormat:@"%@ Statistics on %@ (%@ - %@): %@", [self class], _quantityType, _startDate, _endDate, _values];
}
@end

@implementation HKStatisticsCollection {
  HKQuantityType *_type;
  HKStatisticsOptions _options;
  NSDate *_anchor;
  NSDateComponents *_components;
  NSCalendar *_calendar;
  NSTimeInterval _length;                                    // of one interval, about
  NSMutableDictionary<NSNumber *, NSDate *> *_starts;        // of intervals, once calculated
  NSMutableDictionary<NSNumber *, HKStatistics *> *_filled;  // those with samples
}
- (NSDate *)_apxStart:(NSInteger)i {
  NSDate *d = _starts[@(i)];
  if (d) return d;
  NSDateComponents *c = [NSDateComponents new];
#define TIMES(unit) \
  if (_components.unit != NSDateComponentUndefined) c.unit = _components.unit * i;
  TIMES(era) TIMES(year) TIMES(quarter) TIMES(month) TIMES(weekOfYear) TIMES(day) TIMES(hour) TIMES(minute) TIMES(second)
  TIMES(nanosecond)
  d = [_calendar dateByAddingComponents:c toDate:_anchor options:0];
  return _starts[@(i)] = d;
}
- (NSInteger)_apxIndex:(NSDate *)date {
  NSInteger i = floor([date timeIntervalSinceDate:_anchor] / _length);
  while ([[self _apxStart:i] compare:date] == NSOrderedDescending) i--;
  while ([[self _apxStart:i + 1] compare:date] != NSOrderedDescending) i++;
  return i;
}
- (NSArray<NSNumber *> *)_apxIndexesOf:(HKSample *)s {
  NSInteger from = [self _apxIndex:s.startDate], to = from;
  if (!s.hasUndeterminedDuration && ![s.endDate isEqual:s.startDate]) {
    to = [self _apxIndex:s.endDate];
    if (to > from && [[self _apxStart:to] isEqual:s.endDate] && ((HKQuantitySample *)s).count == 1) to--;  // it ends where that one begins
  }
  NSMutableArray *all = [NSMutableArray array];
  for (NSInteger i = from; i <= to; i++) [all addObject:@(i)];
  return all;
}
- (instancetype)_initApx:(NSArray<HKQuantitySample *> *)samples type:(HKQuantityType *)type options:(HKStatisticsOptions)options
                  anchor:(NSDate *)anchor components:(NSDateComponents *)components {
  if (!(self = [super init])) return nil;
  _type = type;
  _options = options;
  _anchor = anchor;
  _components = components;
  _calendar = components.calendar ?: [NSCalendar currentCalendar];
  _starts = [NSMutableDictionary dictionary];
  _filled = [NSMutableDictionary dictionary];
  _length = [[self _apxStart:1] timeIntervalSinceDate:anchor];
  if (!(_length > 0)) ApxHKRaise(@"The interval components of a statistics collection must say how long an interval is");
  NSMutableDictionary<NSNumber *, NSMutableArray *> *parts = [NSMutableDictionary dictionary];
  for (HKQuantitySample *s in samples) {
    for (NSNumber *i in [self _apxIndexesOf:s]) {
      if (!parts[i]) parts[i] = [NSMutableArray array];
      [parts[i] addObject:s];
    }
  }
  for (NSNumber *i in parts) {
    HKStatistics *one = [HKStatistics _apxOf:parts[i] type:type start:[self _apxStart:i.integerValue]
                                         end:[self _apxStart:i.integerValue + 1] options:options clip:YES];
    if (![one _apxEmpty]) _filled[i] = one;
  }
  return self;
}
- (HKStatistics *)_apxAt:(NSInteger)i {
  return _filled[@(i)] ?: [HKStatistics _apxOf:@[] type:_type start:[self _apxStart:i] end:[self _apxStart:i + 1] options:_options clip:YES];
}
- (NSArray<HKStatistics *> *)statistics {
  NSMutableArray *all = [NSMutableArray array];
  for (NSNumber *i in [_filled.allKeys sortedArrayUsingSelector:@selector(compare:)]) [all addObject:_filled[i]];
  return all;
}
- (HKStatistics *)statisticsForDate:(NSDate *)date { return [self _apxAt:[self _apxIndex:date]]; }
- (void)enumerateStatisticsFromDate:(NSDate *)from toDate:(NSDate *)to withBlock:(void (^)(HKStatistics *, BOOL *))block {
  if ([from compare:to] == NSOrderedDescending) return;
  BOOL stop = NO;
  for (NSInteger i = [self _apxIndex:from], end = [self _apxIndex:to]; i <= end && !stop; i++) block([self _apxAt:i], &stop);
}
- (NSSet<HKSource *> *)sources {
  NSMutableSet *all = [NSMutableSet set];
  for (HKStatistics *s in _filled.allValues) [all addObjectsFromArray:s.sources ?: @[]];
  return all;
}
@end
