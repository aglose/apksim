// Learning on the device: the examples go through the model's learner, epoch by epoch, on a queue of their own.
#import "ML_Private.h"

@interface MLTask () {
@protected
  MLTaskState _state;
  NSError *_error;
}
@end
@implementation MLTask
@synthesize error = _error;
- (instancetype)init {
  if ((self = [super init])) _taskIdentifier = NSUUID.UUID.UUIDString, _state = MLTaskStateSuspended;
  return self;
}
- (MLTaskState)state {
  @synchronized(self) { return _state; }
}
- (NSError *)error {
  @synchronized(self) { return _error; }
}
- (void)resume {}
- (void)cancel {}
@end

@interface MLUpdateContext () {
@public
  NSData * (^_make)(void);
  MLModel * (^_from)(NSData *);
  NSData *_now;
}
- (instancetype)initApx:(MLUpdateTask *)task event:(MLUpdateProgressEvent)event metrics:(NSDictionary *)metrics parameters:(NSDictionary *)parameters;
@end
@implementation MLUpdateContext
@synthesize model = _model;
- (instancetype)initApx:(MLUpdateTask *)task event:(MLUpdateProgressEvent)event metrics:(NSDictionary *)metrics parameters:(NSDictionary *)parameters {
  if ((self = [super init])) _task = task, _event = event, _metrics = metrics, _parameters = parameters;
  return self;
}
- (MLModel<MLWritable> *)model {  // made when it is asked for: writing it down after each step would take longer than the step
  @synchronized(self) {
    if (!_model && _now) _model = (MLModel<MLWritable> *)_from(_now);
    else if (!_model && _make) _model = (MLModel<MLWritable> *)_from(_make());
    _now = nil;
    _make = nil;
    return _model;
  }
}
// The app keeps the context while the task goes on: its model stays that of the moment.
- (void)_apxKeep {
  @synchronized(self) {
    if (!_model && _make) _now = _make();
    _make = nil;
  }
}
@end
@interface MLUpdateProgressHandlers () {
@public
  MLUpdateProgressEvent _events;
  void (^_progress)(MLUpdateContext *);
  void (^_done)(MLUpdateContext *);
}
@end
@implementation MLUpdateProgressHandlers
- (instancetype)initForEvents:(MLUpdateProgressEvent)events progressHandler:(void (^)(MLUpdateContext *))progress completionHandler:(void (^)(MLUpdateContext *))done {
  if ((self = [super init])) _events = events, _progress = [progress copy], _done = [done copy];
  return self;
}
@end

@implementation MLUpdateTask {
  ApxMLLearner *_learner;
  MLModel *_model;
  MLUpdateProgressHandlers *_handlers;
  NSArray<ApxMLFeatures *> *_examples;
  NSMutableDictionary<MLParameterKey *, id> *_parameters;
  dispatch_queue_t _queue;
  uint64_t _dice;
}
static id refused(NSError **error, NSString *what) {
  if (error) *error = ApxMLError(MLModelErrorUpdate, what);
  return nil;
}
static NSString *notTaken(MLModelDescription *d, NSDictionary<MLParameterKey *, id> *all) {  // of the parameters, or nil
  for (MLParameterKey *k in all) {
    MLParameterDescription *p = d.parameterDescriptionsByKey[k];
    if (!p) return [NSString stringWithFormat:@"The model has no parameter %@", k];
    NSNumber *v = all[k];
    MLNumericConstraint *c = p.numericConstraint;
    if (![v isKindOfClass:NSNumber.class] || (c.enumeratedNumbers ? ![c.enumeratedNumbers containsObject:v] : c && (v.doubleValue < c.minNumber.doubleValue || v.doubleValue > c.maxNumber.doubleValue)))
      return [NSString stringWithFormat:@"The model does not take %@ for %@", v, k];
  }
  return nil;
}
+ (instancetype)updateTaskForModelAtURL:(NSURL *)url trainingData:(id<MLBatchProvider>)data configuration:(MLModelConfiguration *)configuration progressHandlers:(MLUpdateProgressHandlers *)handlers
                                  error:(NSError **)error {
  NSData *d = ApxMLCompiled(url, error);
  if (!d) return nil;
  ApxMLAbout *about = [ApxMLAbout new];
  about->learner = [ApxMLLearner new];
  MLModel *m = [[MLModel alloc] initApx:d files:url configuration:configuration ?: [MLModelConfiguration new] about:about error:error];
  if (!m) return nil;
  if (!m.modelDescription.isUpdatable || !about->learner->learn) return refused(error, @"The model is not one that can be updated");
  NSString *wrong = notTaken(m.modelDescription, configuration.parameters);
  if (wrong) return refused(error, wrong);
  NSMutableArray *examples = [NSMutableArray array];
  NSDictionary<NSString *, MLFeatureDescription *> *wanted = m.modelDescription.trainingInputDescriptionsByName;
  if (!data.count) return refused(error, @"There is nothing to learn from");
  if (!wanted.count) return refused(error, @"The model does not say what it learns from");
  for (NSInteger i = 0; i < data.count; i++) {
    NSMutableDictionary *one = [NSMutableDictionary dictionary];
    id<MLFeatureProvider> given = [data featuresAtIndex:i];
    for (NSString *n in wanted) {
      MLFeatureValue *v = [given featureValueForName:n];
      NSString *why = v ? [wanted[n] _apxWrong:v] : wanted[n].optional ? nil : [n stringByAppendingString:@" is missing"];
      if (why) return refused(error, [NSString stringWithFormat:@"Example %ld: %@", (long)i, why]);
      if (v) one[n] = v;
    }
    [examples addObject:one];
  }
  MLUpdateTask *t = [self new];
  t->_learner = about->learner, t->_model = m, t->_handlers = handlers, t->_examples = examples;
  t->_queue = dispatch_queue_create("apksim.coreml.update", DISPATCH_QUEUE_SERIAL);
  t->_parameters = [NSMutableDictionary dictionary];
  for (MLParameterKey *k in m.modelDescription.parameterDescriptionsByKey) t->_parameters[k] = m.modelDescription.parameterDescriptionsByKey[k].defaultValue;
  [t->_parameters addEntriesFromDictionary:configuration.parameters ?: @{}];
  return t;
}
+ (instancetype)updateTaskForModelAtURL:(NSURL *)url trainingData:(id<MLBatchProvider>)data configuration:(MLModelConfiguration *)c completionHandler:(void (^)(MLUpdateContext *))handler error:(NSError **)error {
  return [self updateTaskForModelAtURL:url trainingData:data configuration:c progressHandlers:[[MLUpdateProgressHandlers alloc] initForEvents:0 progressHandler:nil completionHandler:handler] error:error];
}
+ (instancetype)updateTaskForModelAtURL:(NSURL *)url trainingData:(id<MLBatchProvider>)data completionHandler:(void (^)(MLUpdateContext *))handler error:(NSError **)error {
  return [self updateTaskForModelAtURL:url trainingData:data configuration:nil completionHandler:handler error:error];
}
+ (instancetype)updateTaskForModelAtURL:(NSURL *)url trainingData:(id<MLBatchProvider>)data progressHandlers:(MLUpdateProgressHandlers *)handlers error:(NSError **)error {
  return [self updateTaskForModelAtURL:url trainingData:data configuration:nil progressHandlers:handlers error:error];
}

- (MLUpdateContext *)_apxContext:(MLUpdateProgressEvent)event metrics:(NSDictionary *)metrics {
  NSDictionary *now;
  @synchronized(self) { now = [_parameters copy]; }
  MLUpdateContext *c = [[MLUpdateContext alloc] initApx:self event:event metrics:metrics parameters:now];
  ApxMLLearner *learner = _learner;
  MLModelConfiguration *configuration = _model.configuration;
  c->_make = learner->result;
  c->_from = ^MLModel *(NSData *d) { return [[MLModel alloc] initApx:d files:nil configuration:configuration about:nil error:NULL]; };
  return c;
}
- (void)_apxTell:(MLUpdateProgressEvent)event metrics:(NSDictionary *)metrics {
  if (!_handlers || !(_handlers->_events & event) || !_handlers->_progress) return;
  __weak MLUpdateContext *kept;
  @autoreleasepool {
    MLUpdateContext *c = [self _apxContext:event metrics:metrics];
    kept = c;
    _handlers->_progress(c);
  }
  [kept _apxKeep];
}
- (BOOL)_apxGoesOn {
  @synchronized(self) { return _state == MLTaskStateRunning; }
}
- (id)_apxNow:(MLParameterKey *)key {
  @synchronized(self) { return _parameters[key]; }
}
- (void)_apxLearn {
  NSDictionary *metrics = @{};
  NSString *wrong;
  [self _apxTell:MLUpdateProgressEventTrainingBegin metrics:metrics];
  NSMutableArray<NSNumber *> *order = [NSMutableArray array];
  for (NSUInteger i = 0; i < _examples.count; i++) [order addObject:@(i)];
  _dice = [[self _apxNow:MLParameterKey.seed] unsignedLongLongValue] * 2 + 1;
  // The app may change the parameters in its handlers, so they are read anew each time.
  for (int64_t epoch = 0; [self _apxGoesOn] && !wrong && epoch < (_learner->rounds ? [[self _apxNow:MLParameterKey.epochs] longLongValue] : 1); epoch++) {
    if ([[self _apxNow:MLParameterKey.shuffle] boolValue]) for (NSUInteger i = order.count - 1; i > 0; i--) {
      _dice = _dice * 6364136223846793005u + 1442695040888963407u;
      [order exchangeObjectAtIndex:i withObjectAtIndex:(NSUInteger)(_dice >> 33) % (i + 1)];
    }
    double all = 0;
    int64_t batch = 0;
    for (NSUInteger from = 0, n; from < order.count && [self _apxGoesOn]; from += n, batch++) {
      @autoreleasepool {
        int64_t size = _learner->rounds ? MAX([[self _apxNow:MLParameterKey.miniBatchSize] longLongValue], 1) : (int64_t)order.count;
        n = MIN((NSUInteger)size, order.count - from);
        NSMutableArray *some = [NSMutableArray array];
        for (NSUInteger i = 0; i < n; i++) [some addObject:_examples[order[from + i].unsignedIntegerValue]];
        NSDictionary *now;
        @synchronized(self) { now = [_parameters copy]; }
        double loss = 0;
        NSString *problem;
        if (!_learner->learn(some, now, &loss, &problem)) {
          wrong = problem ?: @"The model did not learn";
          break;
        }
        all += loss * (double)n;
        metrics = _learner->rounds ? @{MLMetricKey.lossValue : @(loss), MLMetricKey.epochIndex : @(epoch), MLMetricKey.miniBatchIndex : @(batch)} : @{};
        [self _apxTell:MLUpdateProgressEventMiniBatchEnd metrics:metrics];
      }
    }
    if (wrong || ![self _apxGoesOn]) break;
    if (_learner->rounds) metrics = @{MLMetricKey.lossValue : @(all / (double)order.count), MLMetricKey.epochIndex : @(epoch), MLMetricKey.miniBatchIndex : @(batch - 1)};
    [self _apxTell:MLUpdateProgressEventEpochEnd metrics:metrics];
  }
  @synchronized(self) {
    if (wrong) _error = ApxMLError(MLModelErrorUpdate, wrong);
    else if (_state == MLTaskStateCancelling) _error = ApxMLError(MLModelErrorUpdate, @"The update was cancelled");
    _state = _error ? MLTaskStateFailed : MLTaskStateCompleted;
  }
  [self _apxEnd:metrics];
}
- (void)_apxEnd:(NSDictionary *)metrics {
  MLUpdateContext *c = [self _apxContext:MLUpdateProgressEventEpochEnd metrics:metrics];
  [c model];
  if (_handlers && _handlers->_done) _handlers->_done(c);
}
- (void)resume {
  @synchronized(self) {
    if (_state != MLTaskStateSuspended) return;
    _state = MLTaskStateRunning;
  }
  dispatch_async(_queue, ^{ [self _apxLearn]; });
}
- (void)resumeWithParameters:(NSDictionary<MLParameterKey *, id> *)parameters {
  NSString *wrong = notTaken(_model.modelDescription, parameters);
  if (wrong) [NSException raise:NSInvalidArgumentException format:@"%@", wrong];
  @synchronized(self) { [_parameters addEntriesFromDictionary:parameters]; }
  [self resume];
}
- (void)cancel {
  @synchronized(self) {
    if (_state == MLTaskStateRunning) _state = MLTaskStateCancelling;
    if (_state != MLTaskStateSuspended) return;
    _state = MLTaskStateFailed, _error = ApxMLError(MLModelErrorUpdate, @"The update was cancelled");
  }
  dispatch_async(_queue, ^{ [self _apxEnd:@{}]; });
}
@end
