// Heartbeats, electrocardiograms, states of mind, assessments, audiograms and prescriptions: samples that carry more than one value.
#import "HK_Private.h"

static void later(void (^block)(void)) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), block); }
static NSError *invalid(NSString *text) { return ApxHKError(HKErrorInvalidArgument, text); }
static HKQuantity *checked(HKQuantity *q, HKUnit *unit, NSString *what) {
  if (q && ![q isCompatibleWithUnit:unit]) ApxHKRaise(@"%@ must be in a unit compatible with %@, not %@", what, unit, q);
  return [q copy];
}
static HKQuantity *quantityIn(NSDictionary *p, NSString *key, HKUnit *unit) {
  HKQuantity *q = ApxHKDecode(p[key]);
  return [q isKindOfClass:[HKQuantity class]] && [q isCompatibleWithUnit:unit] ? q : nil;
}
static NSArray *numbersIn(NSDictionary *p, NSString *key) {
  NSArray *all = p[key];
  if (![all isKindOfClass:[NSArray class]]) return @[];
  for (id one in all)
    if (![one isKindOfClass:[NSNumber class]]) return @[];
  return all;
}
// ---- Heartbeats ----
@interface HKHeartbeatSeriesSample ()
- (NSArray<NSArray<NSNumber *> *> *)_apxBeats;  // the time since the start, and whether a gap came before it
@end
@implementation HKHeartbeatSeriesSample {
  NSArray<NSArray<NSNumber *> *> *_beats;
}
- (instancetype)_initApx:(NSArray *)beats start:(NSDate *)start device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  NSDate *end = [start dateByAddingTimeInterval:[[beats.lastObject firstObject] doubleValue]];
  if (!(self = [super _initApxType:[HKSeriesType heartbeatSeriesType] start:start end:end])) return nil;
  _beats = [beats copy];
  [self _apxSetDevice:device metadata:metadata];
  return self;
}
- (NSArray *)_apxBeats { return _beats; }
- (NSUInteger)count { return _beats.count; }
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  d[@"beats"] = _beats;
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  NSMutableArray *all = [NSMutableArray array];
  for (NSArray *beat in [p[@"beats"] isKindOfClass:[NSArray class]] ? p[@"beats"] : nil)
    if ([beat isKindOfClass:[NSArray class]] && beat.count == 2 && [beat[0] isKindOfClass:[NSNumber class]] && [beat[1] isKindOfClass:[NSNumber class]]) [all addObject:beat];
  _beats = all;
}
@end

typedef void (^Done)(BOOL, NSError *);
@implementation HKHeartbeatSeriesBuilder {
  HKDevice *_device;
  NSDate *_start;
  NSMutableArray<NSArray<NSNumber *> *> *_beats;
  NSMutableDictionary *_metadata;
  BOOL _over;
}
+ (NSUInteger)maximumCount { return 1 << 16; }  // UNDOCUMENTED: how many
- (instancetype)initWithHealthStore:(HKHealthStore *)healthStore device:(HKDevice *)device startDate:(NSDate *)startDate {
  if (!(self = [super init])) return nil;
  _device = device;
  _start = [startDate copy];
  _beats = [NSMutableArray array];
  _metadata = [NSMutableDictionary dictionary];
  return self;
}
- (NSError *)_apxProblem {
  if (_over) return invalid(@"The builder has finished");
  NSInteger a = [[HKHealthStore new] authorizationStatusForType:[HKSeriesType heartbeatSeriesType]];
  return a == HKAuthorizationStatusSharingAuthorized ? nil
         : ApxHKError(a == HKAuthorizationStatusSharingDenied ? HKErrorAuthorizationDenied : HKErrorAuthorizationNotDetermined, @"Not authorized");
}
- (void)discard {
  @synchronized(self) { _over = YES; }
}
- (void)addHeartbeatWithTimeIntervalSinceSeriesStartDate:(NSTimeInterval)time precededByGap:(BOOL)gap completion:(Done)completion {
  NSError *error;
  @synchronized(self) {
    error = [self _apxProblem];
    if (!error && _beats.count >= HKHeartbeatSeriesBuilder.maximumCount) error = invalid(@"The series has as many heartbeats as it can");
    if (!error && !(time >= [_beats.lastObject.firstObject doubleValue] && isfinite(time)))
      error = invalid(@"A heartbeat must not be before the last one");
    if (!error) [_beats addObject:@[ @(time), @(gap) ]];
  }
  later(^{ if (completion) completion(!error, error); });
}
- (void)addMetadata:(NSDictionary *)metadata completion:(Done)completion {
  NSError *error;
  @synchronized(self) {
    error = [self _apxProblem];
    if (!error) {
      @try {  // what a sample refuses, a sample that is thrown away refuses now: when the series ends it would be too late
        NSMutableDictionary *all = [_metadata mutableCopy];
        [all addEntriesFromDictionary:metadata];
        (void)[[HKHeartbeatSeriesSample alloc] _initApx:@[] start:_start device:nil metadata:all];
        _metadata = all;
      } @catch (NSException *e) {
        error = invalid(e.reason);
      }
    }
  }
  later(^{ if (completion) completion(!error, error); });
}
- (void)finishSeriesWithCompletion:(void (^)(HKHeartbeatSeriesSample *, NSError *))completion {
  later(^{
    NSError *error;
    HKHeartbeatSeriesSample *sample;
    @synchronized(self) {
      error = [self _apxProblem] ?: self->_beats.count ? nil : invalid(@"The series has no heartbeats");
      if (!error) {
        sample = [[HKHeartbeatSeriesSample alloc] _initApx:self->_beats start:self->_start device:self->_device metadata:self->_metadata];
        self->_over = YES;
      }
    }
    if (sample && !ApxHKSave(@[ sample ], [HKSourceRevision _apxMine], nil, &error)) sample = nil;
    completion(sample, sample ? nil : error);
  });
}
@end

@implementation HKHeartbeatSeriesQuery {
  HKHeartbeatSeriesSample *_series;
  void (^_handler)(HKHeartbeatSeriesQuery *, NSTimeInterval, BOOL, BOOL, NSError *);
}
- (instancetype)initWithHeartbeatSeries:(HKHeartbeatSeriesSample *)series
                            dataHandler:(void (^)(HKHeartbeatSeriesQuery *, NSTimeInterval, BOOL, BOOL, NSError *))handler {
  if (!(self = [super _initApx:series.sampleType predicate:nil])) return nil;
  _series = series;
  _handler = [handler copy];
  return self;
}
- (void)_apxStart {
  NSArray<NSArray<NSNumber *> *> *beats = [_series _apxBeats];
  if (!beats.count) _handler(self, 0, NO, YES, nil);
  for (NSUInteger i = 0; i < beats.count && ![self _apxStopped]; i++)
    _handler(self, beats[i][0].doubleValue, beats[i][1].boolValue, i + 1 == beats.count, nil);
}
@end

// ---- Electrocardiograms ----
@interface HKElectrocardiogramVoltageMeasurement () {
 @public
  double _apxTime, _apxMicrovolts;
}
@end
@implementation HKElectrocardiogramVoltageMeasurement
- (NSTimeInterval)timeSinceSampleStart { return _apxTime; }
- (HKQuantity *)quantityForLead:(HKElectrocardiogramLead)lead {
  if (lead != HKElectrocardiogramLeadAppleWatchSimilarToLeadI) return nil;
  return [HKQuantity quantityWithUnit:[HKUnit voltUnit] doubleValue:_apxMicrovolts / 1e6];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation HKElectrocardiogram {
  NSData *_microvolts;  // an int16_t each
  double _frequency, _heartRate;
}
@synthesize classification = _classification, symptomsStatus = _symptomsStatus;
// A made-up curve: half a minute of a heart at that rate, each beat a P wave, a QRS complex and a T wave, as bells along its time.
+ (HKElectrocardiogram *)_apxAtRate:(double)rate classification:(HKElectrocardiogramClassification)classification end:(NSDate *)end {
  enum { Frequency = 512, Seconds = 30 };
  static const struct { double at, width, height; } waves[] = {{.16, .025, 110}, {.265, .008, -90}, {.29, .009, 950}, {.315, .009, -190}, {.5, .045, 230}};
  NSMutableData *data = [NSMutableData dataWithLength:Frequency * Seconds * sizeof(int16_t)];
  int16_t *to = data.mutableBytes;
  double period = 60 / rate, scale = fmin(1, period), start = 0, next = period;
  BOOL uneven = classification == HKElectrocardiogramClassificationAtrialFibrillation;  // no P wave, and no two beats alike in length
  for (int i = 0, beat = 0; i < Frequency * Seconds; i++) {
    double t = i / (double)Frequency, v = 0;
    if (t >= next) start = next, next += period * (uneven ? 1 + .3 * sin(++beat * 2.4) : 1);
    for (int w = uneven; w < 5; w++) {
      double x = ((t - start) / scale - waves[w].at) / waves[w].width;
      v += waves[w].height * exp(-x * x / 2);
    }
    to[i] = (int16_t)lround(v);
  }
  HKElectrocardiogram *e = [[self alloc] _initApxType:[HKObjectType electrocardiogramType] start:[end dateByAddingTimeInterval:-Seconds] end:end];
  e->_microvolts = data;
  e->_frequency = Frequency;
  e->_heartRate = rate;
  e->_classification = classification;
  e->_symptomsStatus = HKElectrocardiogramSymptomsStatusNone;
  return e;
}
- (HKQuantity *)averageHeartRate { return _heartRate > 0 ? [HKQuantity quantityWithUnit:[HKUnit unitFromString:@"count/min"] doubleValue:_heartRate] : nil; }
- (HKQuantity *)samplingFrequency { return _frequency > 0 ? [HKQuantity quantityWithUnit:[HKUnit hertzUnit] doubleValue:_frequency] : nil; }
- (NSInteger)numberOfVoltageMeasurements { return _microvolts.length / sizeof(int16_t); }
- (HKElectrocardiogramVoltageMeasurement *)_apxMeasurement:(NSInteger)index {
  HKElectrocardiogramVoltageMeasurement *m = [HKElectrocardiogramVoltageMeasurement new];
  m->_apxTime = index / _frequency;
  m->_apxMicrovolts = ((const int16_t *)_microvolts.bytes)[index];
  return m;
}
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  [d addEntriesFromDictionary:@{@"voltages" : _microvolts ?: [NSData data], @"frequency" : @(_frequency), @"rate" : @(_heartRate),
                                @"classification" : @(_classification), @"symptoms" : @(_symptomsStatus)}];
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _frequency = [p[@"frequency"] doubleValue];
  _microvolts = _frequency > 0 && [p[@"voltages"] isKindOfClass:[NSData class]] ? p[@"voltages"] : [NSData data];
  _heartRate = [p[@"rate"] doubleValue];
  _classification = [p[@"classification"] integerValue];
  _symptomsStatus = [p[@"symptoms"] integerValue];
}
@end
HKSample *ApxHKElectrocardiogram(double rate, NSInteger classification, NSDate *end) {
  return [HKElectrocardiogram _apxAtRate:rate classification:classification end:end];
}
@implementation HKElectrocardiogramQuery {
  HKElectrocardiogram *_ecg;
  void (^_handler)(HKElectrocardiogramQuery *, HKElectrocardiogramVoltageMeasurement *, BOOL, NSError *);
}
- (instancetype)initWithElectrocardiogram:(HKElectrocardiogram *)ecg
                              dataHandler:(void (^)(HKElectrocardiogramQuery *, HKElectrocardiogramVoltageMeasurement *, BOOL, NSError *))handler {
  if (!(self = [super _initApx:ecg.sampleType predicate:nil])) return nil;
  _ecg = ecg;
  _handler = [handler copy];
  return self;
}
- (void)_apxStart {
  NSInteger n = _ecg.numberOfVoltageMeasurements;
  for (NSInteger i = 0; i < n && ![self _apxStopped]; i++)
    @autoreleasepool { _handler(self, [_ecg _apxMeasurement:i], NO, nil); }
  if (![self _apxStopped]) _handler(self, nil, YES, nil);
}
@end

// ---- State of mind ----
// UNDOCUMENTED: where the classes begin. Seven of the same width.
NSNumber *HKStateOfMindValenceClassificationForValence(double valence) {
  if (!(valence >= -1 && valence <= 1)) return nil;
  return @(HKStateOfMindValenceClassificationVeryUnpleasant + (NSInteger)fmin(6, floor((valence + 1) / 2 * 7)));
}
static void checkNumbers(NSArray<NSNumber *> *numbers, NSInteger low, NSInteger high, NSString *what) {
  for (NSNumber *n in numbers)
    if (n.integerValue < low || n.integerValue > high) ApxHKRaise(@"%@ is no %@", n, what);
}
@implementation HKStateOfMind
@synthesize kind = _kind, valence = _valence, labels = _labels, associations = _associations;
+ (instancetype)stateOfMindWithDate:(NSDate *)date kind:(HKStateOfMindKind)kind valence:(double)valence labels:(NSArray<NSNumber *> *)labels
                       associations:(NSArray<NSNumber *> *)associations {
  return [self stateOfMindWithDate:date kind:kind valence:valence labels:labels associations:associations metadata:nil];
}
+ (instancetype)stateOfMindWithDate:(NSDate *)date kind:(HKStateOfMindKind)kind valence:(double)valence labels:(NSArray<NSNumber *> *)labels
                       associations:(NSArray<NSNumber *> *)associations metadata:(NSDictionary *)metadata {
  if (!(valence >= -1 && valence <= 1)) ApxHKRaise(@"The valence %g is not from -1 to 1", valence);
  checkNumbers(labels, HKStateOfMindLabelAmazed, HKStateOfMindLabelWorried, @"label of a state of mind");
  checkNumbers(associations, HKStateOfMindAssociationCommunity, HKStateOfMindAssociationWork, @"association of a state of mind");
  HKStateOfMind *s = [[self alloc] _initApxType:[HKObjectType stateOfMindType] start:date end:date];
  s->_kind = kind;
  s->_valence = valence;
  s->_labels = [labels copy];
  s->_associations = [associations copy];
  [s _apxSetDevice:nil metadata:metadata];
  return s;
}
- (HKStateOfMindValenceClassification)valenceClassification { return HKStateOfMindValenceClassificationForValence(_valence).integerValue; }
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  [d addEntriesFromDictionary:@{@"kind" : @(_kind), @"valence" : @(_valence), @"labels" : _labels ?: @[], @"associations" : _associations ?: @[]}];
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _kind = [p[@"kind"] integerValue];
  double v = [p[@"valence"] doubleValue];
  _valence = v >= -1 && v <= 1 ? v : 0;
  _labels = numbersIn(p, @"labels");
  _associations = numbersIn(p, @"associations");
}
@end

// ---- Assessments: the published questionnaires, whose answers count 0 to 3 ----
@interface HKScoredAssessment () {
 @package
  NSArray<NSNumber *> *_apxAnswers;
}
@end
@implementation HKScoredAssessment
+ (instancetype)_apxWith:(NSArray<NSNumber *> *)answers date:(NSDate *)date metadata:(NSDictionary *)metadata count:(NSUInteger)count
                    type:(HKScoredAssessmentTypeIdentifier)type {
  if (answers.count != count) ApxHKRaise(@"%@ has %lu answers, not %lu", self, (unsigned long)count, (unsigned long)answers.count);
  HKScoredAssessment *a = [[self alloc] _initApxType:[HKObjectType scoredAssessmentTypeForIdentifier:type] start:date end:date];
  a->_apxAnswers = [answers copy];
  [a _apxSetDevice:nil metadata:metadata];
  return a;
}
- (NSInteger)score {
  NSInteger sum = 0;
  for (NSNumber *a in _apxAnswers) sum += a.integerValue <= 3 ? a.integerValue : 0;
  return sum;
}
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  d[@"answers"] = _apxAnswers ?: @[];
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _apxAnswers = numbersIn(p, @"answers");
}
@end
@implementation HKGAD7Assessment
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers { return [self assessmentWithDate:date answers:answers metadata:nil]; }
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers metadata:(NSDictionary *)metadata {
  checkNumbers(answers, HKGAD7AssessmentAnswerNotAtAll, HKGAD7AssessmentAnswerNearlyEveryDay, @"answer");
  return [self _apxWith:answers date:date metadata:metadata count:7 type:HKScoredAssessmentTypeIdentifierGAD7];
}
- (NSArray<NSNumber *> *)answers { return _apxAnswers; }
- (HKGAD7AssessmentRisk)risk { return HKGAD7AssessmentRiskNoneToMinimal + MIN(self.score / 5, 3); }
@end
@implementation HKPHQ9Assessment
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers { return [self assessmentWithDate:date answers:answers metadata:nil]; }
+ (instancetype)assessmentWithDate:(NSDate *)date answers:(NSArray<NSNumber *> *)answers metadata:(NSDictionary *)metadata {
  checkNumbers(answers, HKPHQ9AssessmentAnswerNotAtAll, HKPHQ9AssessmentAnswerPreferNotToAnswer, @"answer");
  return [self _apxWith:answers date:date metadata:metadata count:9 type:HKScoredAssessmentTypeIdentifierPHQ9];
}
- (NSArray<NSNumber *> *)answers { return _apxAnswers; }
- (HKPHQ9AssessmentRisk)risk { return HKPHQ9AssessmentRiskNoneToMinimal + MIN(self.score / 5, 4); }
@end

// ---- Audiograms ----
#define DBHL [HKUnit decibelHearingLevelUnit]
#define FAIL(text)                     \
  do {                                 \
    if (error) *error = invalid(text); \
    return nil;                        \
  } while (0)
@interface HKAudiogramSensitivityPointClampingRange () <ApxHKPlist>
@end
@implementation HKAudiogramSensitivityPointClampingRange
APX_HK_VALUE
+ (instancetype)clampingRangeWithLowerBound:(NSNumber *)lower upperBound:(NSNumber *)upper error:(NSError **)error {
  if (!lower && !upper) FAIL(@"A clamping range needs a bound");
  if (lower && upper && lower.doubleValue >= upper.doubleValue) FAIL(@"The lower bound must be below the upper bound");
  HKAudiogramSensitivityPointClampingRange *r = [self new];
  if (lower) r->_lowerBound = [HKQuantity quantityWithUnit:DBHL doubleValue:lower.doubleValue];
  if (upper) r->_upperBound = [HKQuantity quantityWithUnit:DBHL doubleValue:upper.doubleValue];
  return r;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  if (_lowerBound) d[@"lower"] = @([_lowerBound doubleValueForUnit:DBHL]);
  if (_upperBound) d[@"upper"] = @([_upperBound doubleValueForUnit:DBHL]);
  return d;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p { return [self clampingRangeWithLowerBound:p[@"lower"] upperBound:p[@"upper"] error:NULL]; }
@end
@interface HKAudiogramSensitivityTest () <ApxHKPlist>
@end
@implementation HKAudiogramSensitivityTest
APX_HK_VALUE
- (instancetype)initWithSensitivity:(HKQuantity *)sensitivity type:(HKAudiogramConductionType)type masked:(BOOL)masked
                               side:(HKAudiogramSensitivityTestSide)side
                      clampingRange:(HKAudiogramSensitivityPointClampingRange *)range error:(NSError **)error {
  if (![sensitivity isCompatibleWithUnit:DBHL]) FAIL(@"A sensitivity must be in dBHL");
  if (!(self = [super init])) return nil;
  _sensitivity = [sensitivity copy];
  _type = type;
  _masked = masked;
  _side = side;
  _clampingRange = range;
  return self;
}
- (NSDictionary *)_apxPlist {
  return @{@"level" : @([_sensitivity doubleValueForUnit:DBHL]), @"type" : @(_type), @"masked" : @(_masked), @"side" : @(_side),
           @"range" : [_clampingRange _apxPlist] ?: @{}};
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  return [[self alloc] initWithSensitivity:[HKQuantity quantityWithUnit:DBHL doubleValue:[p[@"level"] doubleValue]] type:[p[@"type"] integerValue]
                                    masked:[p[@"masked"] boolValue] side:[p[@"side"] integerValue]
                             clampingRange:[HKAudiogramSensitivityPointClampingRange _apxFromPlist:p[@"range"]] error:NULL];
}
@end
@interface HKAudiogramSensitivityPoint () <ApxHKPlist>
@end
@implementation HKAudiogramSensitivityPoint
APX_HK_VALUE
+ (instancetype)sensitivityPointWithFrequency:(HKQuantity *)frequency leftEarSensitivity:(HKQuantity *)left rightEarSensitivity:(HKQuantity *)right
                                        error:(NSError **)error {
  NSMutableArray *tests = [NSMutableArray array];
  HKQuantity *of[] = {left, right};
  for (int side = 0; side < 2; side++) {
    if (!of[side]) continue;
    HKAudiogramSensitivityTest *t = [[HKAudiogramSensitivityTest alloc] initWithSensitivity:of[side] type:HKAudiogramConductionTypeAir masked:NO side:side
                                                                              clampingRange:nil error:error];
    if (!t) return nil;
    [tests addObject:t];
  }
  return [self sensitivityPointWithFrequency:frequency tests:tests error:error];
}
+ (instancetype)sensitivityPointWithFrequency:(HKQuantity *)frequency tests:(NSArray<HKAudiogramSensitivityTest *> *)tests error:(NSError **)error {
  if (![frequency isCompatibleWithUnit:[HKUnit hertzUnit]]) FAIL(@"A frequency must be in hertz");
  if (!([frequency doubleValueForUnit:[HKUnit hertzUnit]] > 0)) FAIL(@"A frequency must be above zero");
  if (!tests.count) FAIL(@"A point needs the sensitivity of an ear");
  HKAudiogramSensitivityPoint *p = [self new];
  p->_frequency = [frequency copy];
  p->_tests = [tests copy];
  return p;
}
- (HKQuantity *)_apxOf:(HKAudiogramSensitivityTestSide)side {
  for (HKAudiogramSensitivityTest *t in _tests)
    if (t.side == side) return t.sensitivity;
  return nil;
}
- (HKQuantity *)leftEarSensitivity { return [self _apxOf:HKAudiogramSensitivityTestSideLeft]; }
- (HKQuantity *)rightEarSensitivity { return [self _apxOf:HKAudiogramSensitivityTestSideRight]; }
- (NSDictionary *)_apxPlist {
  return @{@"hertz" : @([_frequency doubleValueForUnit:[HKUnit hertzUnit]]), @"tests" : [_tests valueForKey:@"_apxPlist"]};
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  NSMutableArray *tests = [NSMutableArray array];
  for (NSDictionary *one in p[@"tests"]) [tests addObject:[HKAudiogramSensitivityTest _apxFromPlist:one]];
  return [self sensitivityPointWithFrequency:[HKQuantity quantityWithUnit:[HKUnit hertzUnit] doubleValue:[p[@"hertz"] doubleValue]] tests:tests error:NULL];
}
@end
@implementation HKAudiogramSample
@synthesize sensitivityPoints = _sensitivityPoints;
+ (instancetype)audiogramSampleWithSensitivityPoints:(NSArray *)points startDate:(NSDate *)start endDate:(NSDate *)end metadata:(NSDictionary *)metadata {
  return [self audiogramSampleWithSensitivityPoints:points startDate:start endDate:end device:nil metadata:metadata];
}
+ (instancetype)audiogramSampleWithSensitivityPoints:(NSArray<HKAudiogramSensitivityPoint *> *)points startDate:(NSDate *)start endDate:(NSDate *)end
                                              device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  if (!points.count) ApxHKRaise(@"An audiogram needs a sensitivity point");
  HKAudiogramSample *s = [[self alloc] _initApxType:[HKObjectType audiogramSampleType] start:start end:end];
  s->_sensitivityPoints = [points sortedArrayUsingComparator:^(HKAudiogramSensitivityPoint *a, HKAudiogramSensitivityPoint *b) {
    return [a.frequency compare:b.frequency];
  }];
  [s _apxSetDevice:device metadata:metadata];
  return s;
}
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  d[@"points"] = [_sensitivityPoints valueForKey:@"_apxPlist"];
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary *one in p[@"points"]) {
    id point = [HKAudiogramSensitivityPoint _apxFromPlist:one];
    if (point) [all addObject:point];
  }
  _sensitivityPoints = all;
}
@end

// ---- Prescriptions for the eyes ----
#define DIOPTER [HKUnit diopterUnit]
#define DEGREE [HKUnit degreeAngleUnit]
#define PRISM [HKUnit prismDiopterUnit]
#define MM [HKUnit meterUnitWithMetricPrefix:HKMetricPrefixMilli]
@interface HKVisionPrism () <ApxHKPlist>
@end
@implementation HKVisionPrism
APX_HK_VALUE
// The angle is the usual one of prescriptions: counterclockwise from the right as who faces the patient sees it, 90 for a base that is up. The nose is
// on that right for the right eye and on the left for the left one. UNDOCUMENTED.
- (instancetype)initWithAmount:(HKQuantity *)amount angle:(HKQuantity *)angle eye:(HKVisionEye)eye {
  if (!(self = [super init])) return nil;
  _amount = checked(amount, PRISM, @"The amount of a prism");
  _angle = checked(angle, DEGREE, @"The angle of a prism");
  _eye = eye;
  double size = [amount doubleValueForUnit:PRISM], a = [angle doubleValueForUnit:DEGREE] * M_PI / 180;
  double up = size * sin(a), right = size * cos(a), small = 1e-9 * fmax(1, fabs(size));
  if (fabs(up) < small) up = 0;
  if (fabs(right) < small) right = 0;
  _verticalAmount = [HKQuantity quantityWithUnit:PRISM doubleValue:fabs(up)];
  _horizontalAmount = [HKQuantity quantityWithUnit:PRISM doubleValue:fabs(right)];
  _verticalBase = !up ? HKPrismBaseNone : up > 0 ? HKPrismBaseUp : HKPrismBaseDown;
  _horizontalBase = !right ? HKPrismBaseNone : (right > 0) == (eye == HKVisionEyeRight) ? HKPrismBaseIn : HKPrismBaseOut;
  return self;
}
- (instancetype)initWithVerticalAmount:(HKQuantity *)vertical verticalBase:(HKPrismBase)verticalBase horizontalAmount:(HKQuantity *)horizontal
                        horizontalBase:(HKPrismBase)horizontalBase eye:(HKVisionEye)eye {
  if (!(self = [super init])) return nil;
  _verticalAmount = checked(vertical, PRISM, @"The vertical amount of a prism");
  _horizontalAmount = checked(horizontal, PRISM, @"The horizontal amount of a prism");
  if (verticalBase == HKPrismBaseIn || verticalBase == HKPrismBaseOut) ApxHKRaise(@"The vertical base of a prism is up or down");
  if (horizontalBase == HKPrismBaseUp || horizontalBase == HKPrismBaseDown) ApxHKRaise(@"The horizontal base of a prism is in or out");
  _verticalBase = verticalBase;
  _horizontalBase = horizontalBase;
  _eye = eye;
  double up = verticalBase ? [vertical doubleValueForUnit:PRISM] * (verticalBase == HKPrismBaseUp ? 1 : -1) : 0;
  double right = horizontalBase ? [horizontal doubleValueForUnit:PRISM] * ((horizontalBase == HKPrismBaseIn) == (eye == HKVisionEyeRight) ? 1 : -1) : 0;
  double angle = up || right ? atan2(up, right) * 180 / M_PI : 0;
  _amount = [HKQuantity quantityWithUnit:PRISM doubleValue:hypot(up, right)];
  _angle = [HKQuantity quantityWithUnit:DEGREE doubleValue:angle < 0 ? angle + 360 : angle];
  return self;
}
- (NSDictionary *)_apxPlist {
  return ApxHKEncode(@{@"vertical" : _verticalAmount, @"verticalBase" : @(_verticalBase), @"horizontal" : _horizontalAmount,
                       @"horizontalBase" : @(_horizontalBase), @"eye" : @(_eye)});
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKQuantity *v = quantityIn(p, @"vertical", PRISM), *h = quantityIn(p, @"horizontal", PRISM);
  NSInteger vb = [p[@"verticalBase"] integerValue], hb = [p[@"horizontalBase"] integerValue];
  if (!v || !h || vb == HKPrismBaseIn || vb == HKPrismBaseOut || hb == HKPrismBaseUp || hb == HKPrismBaseDown) return nil;
  return [[self alloc] initWithVerticalAmount:v verticalBase:vb horizontalAmount:h horizontalBase:hb eye:[p[@"eye"] integerValue]];
}
@end

@interface HKLensSpecification () <ApxHKPlist> {
 @package
  NSMutableDictionary<NSString *, id> *_apxValues;
}
@end
static NSDictionary<NSString *, HKUnit *> *lensUnits(void) {
  return @{@"sphere" : DIOPTER, @"cylinder" : DIOPTER, @"axis" : DEGREE, @"addPower" : DIOPTER, @"vertexDistance" : MM,
           @"farPupillaryDistance" : MM, @"nearPupillaryDistance" : MM, @"baseCurve" : MM, @"diameter" : MM};
}
#define PART(name) - (HKQuantity *)name { return _apxValues[@#name]; }
@implementation HKLensSpecification
APX_HK_VALUE
PART(sphere) PART(cylinder) PART(axis) PART(addPower)
- (instancetype)_initApx:(NSDictionary<NSString *, id> *)values {
  if (!(self = [super init])) return nil;
  if (!values[@"sphere"]) ApxHKRaise(@"A lens needs a sphere");
  NSDictionary *units = lensUnits();
  for (NSString *key in values)
    if (units[key]) checked(values[key], units[key], key);
  _apxValues = [values mutableCopy];
  return self;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *key in _apxValues) d[key] = [key isEqual:@"prism"] ? [_apxValues[key] _apxPlist] : ApxHKEncode(_apxValues[key]);
  return d;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  if (![p isKindOfClass:[NSDictionary class]]) return nil;
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  NSDictionary *units = lensUnits();
  for (NSString *key in units) values[key] = quantityIn(p, key, units[key]);
  if (p[@"prism"]) values[@"prism"] = [HKVisionPrism _apxFromPlist:p[@"prism"]];
  return values[@"sphere"] ? [[self alloc] _initApx:values] : nil;
}
@end
static NSMutableDictionary *lens(HKQuantity *sphere, HKQuantity *cylinder, HKQuantity *axis, HKQuantity *addPower) {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"sphere"] = sphere, d[@"cylinder"] = cylinder, d[@"axis"] = axis, d[@"addPower"] = addPower;
  return d;
}
@implementation HKGlassesLensSpecification
PART(vertexDistance) PART(farPupillaryDistance) PART(nearPupillaryDistance)
- (HKVisionPrism *)prism { return _apxValues[@"prism"]; }
- (instancetype)initWithSphere:(HKQuantity *)sphere cylinder:(HKQuantity *)cylinder axis:(HKQuantity *)axis addPower:(HKQuantity *)addPower
                vertexDistance:(HKQuantity *)vertexDistance prism:(HKVisionPrism *)prism farPupillaryDistance:(HKQuantity *)farDistance
         nearPupillaryDistance:(HKQuantity *)nearDistance {
  NSMutableDictionary *d = lens(sphere, cylinder, axis, addPower);
  d[@"vertexDistance"] = vertexDistance, d[@"prism"] = prism, d[@"farPupillaryDistance"] = farDistance, d[@"nearPupillaryDistance"] = nearDistance;
  return [self _initApx:d];
}
@end
@implementation HKContactsLensSpecification
PART(baseCurve) PART(diameter)
- (instancetype)initWithSphere:(HKQuantity *)sphere cylinder:(HKQuantity *)cylinder axis:(HKQuantity *)axis addPower:(HKQuantity *)addPower
                     baseCurve:(HKQuantity *)baseCurve diameter:(HKQuantity *)diameter {
  NSMutableDictionary *d = lens(sphere, cylinder, axis, addPower);
  d[@"baseCurve"] = baseCurve, d[@"diameter"] = diameter;
  return [self _initApx:d];
}
@end

@interface HKVisionPrescription () {
 @package
  HKLensSpecification *_apxRight, *_apxLeft;
  NSString *_apxBrand;
}
@end
@implementation HKVisionPrescription
@synthesize prescriptionType = _prescriptionType, dateIssued = _dateIssued, expirationDate = _expirationDate;
// UNDOCUMENTED: the dates of the sample. It is of the moment at which it was issued.
+ (instancetype)prescriptionWithType:(HKVisionPrescriptionType)type dateIssued:(NSDate *)issued expirationDate:(NSDate *)expiration
                              device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  if (expiration && [expiration compare:issued] == NSOrderedAscending) ApxHKRaise(@"A prescription must not expire before it is issued");
  HKVisionPrescription *p = [[self alloc] _initApxType:[HKObjectType visionPrescriptionType] start:issued end:issued];
  p->_prescriptionType = type;
  p->_dateIssued = [issued copy];
  p->_expirationDate = [expiration copy];
  [p _apxSetDevice:device metadata:metadata];
  return p;
}
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  d[@"kind"] = @(_prescriptionType);
  d[@"expires"] = _expirationDate;
  d[@"right"] = [_apxRight _apxPlist];
  d[@"left"] = [_apxLeft _apxPlist];
  d[@"brand"] = _apxBrand;
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _prescriptionType = [p[@"kind"] unsignedIntegerValue];
  _dateIssued = p[@"start"];
  _expirationDate = p[@"expires"];
  Class lens = _prescriptionType == HKVisionPrescriptionTypeContacts ? [HKContactsLensSpecification class] : [HKGlassesLensSpecification class];
  _apxRight = [lens _apxFromPlist:p[@"right"]];
  _apxLeft = [lens _apxFromPlist:p[@"left"]];
  _apxBrand = p[@"brand"];
}
@end
#define EYES(Class) - (Class *)rightEye { return (Class *)_apxRight; } - (Class *)leftEye { return (Class *)_apxLeft; }
@implementation HKGlassesPrescription
EYES(HKGlassesLensSpecification)
+ (instancetype)prescriptionWithRightEyeSpecification:(HKGlassesLensSpecification *)right leftEyeSpecification:(HKGlassesLensSpecification *)left
                                           dateIssued:(NSDate *)issued expirationDate:(NSDate *)expiration device:(HKDevice *)device
                                             metadata:(NSDictionary *)metadata {
  HKGlassesPrescription *p = [self prescriptionWithType:HKVisionPrescriptionTypeGlasses dateIssued:issued expirationDate:expiration device:device metadata:metadata];
  p->_apxRight = right;
  p->_apxLeft = left;
  return p;
}
@end
@implementation HKContactsPrescription
EYES(HKContactsLensSpecification)
+ (instancetype)prescriptionWithRightEyeSpecification:(HKContactsLensSpecification *)right leftEyeSpecification:(HKContactsLensSpecification *)left
                                                brand:(NSString *)brand dateIssued:(NSDate *)issued expirationDate:(NSDate *)expiration
                                               device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  HKContactsPrescription *p = [self prescriptionWithType:HKVisionPrescriptionTypeContacts dateIssued:issued expirationDate:expiration device:device metadata:metadata];
  p->_apxRight = right;
  p->_apxLeft = left;
  p->_apxBrand = [brand copy];
  return p;
}
- (NSString *)brand { return _apxBrand; }
@end
