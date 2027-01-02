// Networks with loops and branches, the layers that programs have operations for, layers and models of the app's own, and models that learn.
#import "Check.h"
#import "Proto.h"

static NSData *fields(NSString *name, NSArray<NSString *> *in, NSArray<NSString *> *out, int kind, NSArray<NSData *> *params, BOOL learns) {
  NSMutableArray *m = [NSMutableArray arrayWithObject:T(1, name)];
  for (NSString *n in in) [m addObject:T(2, n)];
  for (NSString *n in out) [m addObject:T(3, n)];
  if (learns) [m addObject:V(10, 1)];
  [m addObject:M(kind, params)];
  return M(1, m);
}
static NSData *layer(NSArray<NSString *> *in, NSArray<NSString *> *out, int kind, NSArray<NSData *> *params) { return fields(out.firstObject ?: @"flow", in, out, kind, params, NO); }
static NSData *W(int field, NSArray<NSNumber *> *w) { return M(field, @[ Fs(1, w) ]); }
static MLMultiArray *one(int kind, NSArray<NSData *> *params, NSArray<NSString *> *outs, NSArray<MLMultiArray *> *given) {
  NSMutableArray *in = [NSMutableArray array], *names = [NSMutableArray array];
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (MLMultiArray *a in given) {
    NSString *name = [NSString stringWithFormat:@"x%lu", (unsigned long)names.count];
    [names addObject:name], [in addObject:array(name, a.shape)];
    values[name] = a;
  }
  NSError *e;
  MLModel *m = loaded(model(500, in, @[ array(@"y", @[]) ], nil, nil, @[ layer(names, outs, kind, params), V(5, 1) ]), &e);
  if (!m) check(NO, "one", kind, e.localizedDescription);
  return m ? [ask(m, values) featureValueForName:@"y"].multiArrayValue : nil;
}
#define S(...) (@[ __VA_ARGS__ ])
#define IS(a, dims, ...) ({ MLMultiArray *a_ = (a); SAME(a_.shape, (dims)); CHECK(near(a_, __VA_ARGS__)); })
#define ONE(kind, params, given, dims, ...) IS(one(kind, params, @[ @"y" ], given), dims, __VA_ARGS__)

// ---- Of the app's own ----
@interface OwnLayer : NSObject <MLCustomLayer>
@end
@implementation OwnLayer {
  double _times;
  float _more;
}
- (instancetype)initWithParameterDictionary:(NSDictionary<NSString *, id> *)parameters error:(NSError **)error {
  if ((self = [super init])) _times = [parameters[@"times"] doubleValue];
  if (parameters[@"never"]) {
    if (error) *error = [NSError errorWithDomain:@"Own" code:1 userInfo:@{NSLocalizedDescriptionKey : @"it will not"}];
    return nil;
  }
  return self;
}
- (BOOL)setWeightData:(NSArray<NSData *> *)weights error:(NSError **)error {
  if (weights.count == 1) memcpy(&_more, weights[0].bytes, 4);
  return YES;
}
- (NSArray<NSArray<NSNumber *> *> *)outputShapesForInputShapes:(NSArray<NSArray<NSNumber *> *> *)in error:(NSError **)error { return @[ @[ in[0][0], @2 ] ]; }
- (BOOL)evaluateOnCPUWithInputs:(NSArray<MLMultiArray *> *)in outputs:(NSArray<MLMultiArray *> *)out error:(NSError **)error {
  for (NSInteger i = 0; i < in[0].count; i++) out[0][2 * i] = @(in[0][i].doubleValue * _times), out[0][2 * i + 1] = @(in[0][i].doubleValue + _more);
  return YES;
}
@end
@interface OwnModel : NSObject <MLCustomModel>
@end
@implementation OwnModel {
  NSString *_say;
}
- (instancetype)initWithModelDescription:(MLModelDescription *)d parameterDictionary:(NSDictionary<NSString *, id> *)parameters error:(NSError **)error {
  if ((self = [super init])) _say = parameters[@"say"] ?: @"";
  return d.inputDescriptionsByName[@"x"] ? self : nil;
}
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)in options:(MLPredictionOptions *)options error:(NSError **)error {
  return [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"y" : [_say stringByAppendingString:[in featureValueForName:@"x"].stringValue ?: @""]} error:error];
}
@end

static void own(void) {
  NSError *e;
  NSArray *in = @[ array(@"x", @[ @2 ]) ], *out = @[ array(@"y", S(@2, @2)) ];
  NSData *(^with)(NSString *, NSString *) = ^(NSString *class, NSString *key) { return layer(@[ @"x" ], @[ @"y" ], 500, @[ T(10, class), W(20, @[ @100 ]), M(30, @[ T(1, key), M(2, @[ R(10, 3) ]) ]) ]); };
  MLModel *m = loaded(model(500, in, out, nil, nil, @[ with(@"OwnLayer", @"times"), V(5, 1) ]), &e);
  CHECK(near([ask(m, @{@"x" : row(@[ @1, @2 ])}) featureValueForName:@"y"].multiArrayValue, @[ @3, @101, @6, @102 ]));
  CHECK(!loaded(model(500, in, out, nil, nil, @[ with(@"OwnLayer", @"never"), V(5, 1) ]), &e) && e.code == MLModelErrorCustomLayer && [e.localizedDescription hasPrefix:@"it will not"]);
  CHECK(!loaded(model(500, in, out, nil, nil, @[ with(@"NobodysLayer", @"times"), V(5, 1) ]), &e) && e.code == MLModelErrorCustomLayer);
  NSData *say = M(30, @[ T(1, @"say"), M(2, @[ T(20, @"hello ") ]) ]);
  m = loaded(model(555, @[ text(@"x") ], @[ text(@"y") ], nil, nil, @[ T(10, @"OwnModel"), say ]), &e);
  SAME([ask(m, @{@"x" : @"you"}) featureValueForName:@"y"].stringValue, @"hello you");
  CHECK(!loaded(model(555, @[ text(@"x") ], @[ text(@"y") ], nil, nil, @[ T(10, @"NobodysModel"), say ]), &e) && e.code == MLModelErrorCustomModel);
}

// ---- Loops and branches ----
static NSData *copy(NSString *from, NSString *to) { return layer(@[ from ], @[ to ], 600, @[]); }
static NSData *plus(NSString *a, NSString *b, NSString *to) { return layer(@[ a, b ], @[ to ], 880, @[]); }
static void flows(void) {
  NSError *e;
  NSArray *in = @[ array(@"x", @[ @1 ]) ], *out = @[ array(@"y", @[ @1 ]) ];
  double (^answer)(NSArray *, double) = ^double(NSArray *layers, double x) {
    NSError *bad;
    MLModel *m = loaded(model(500, in, out, nil, nil, [layers arrayByAddingObject:V(5, 1)]), &bad);
    if (!m) check(NO, "flows", 0, bad.localizedDescription);
    return m ? [ask(m, @{@"x" : row(@[ @(x) ])}) featureValueForName:@"y"].multiArrayValue[0].doubleValue : NAN;
  };
  // y = x, three times doubled; then as often as x says.
  NSArray *twice = @[ plus(@"y", @"y", @"t"), copy(@"t", @"y") ];
  NEAR(answer(@[ copy(@"x", @"y"), layer(@[], @[], 615, @[ V(1, 3), M(4, twice) ]) ], 5), 40, 0);
  NEAR(answer(@[ copy(@"x", @"y"), layer(@[ @"x" ], @[], 615, @[ V(1, 9), M(4, twice) ]) ], 2), 8, 0);
  // While y is under 100, and at most twice.
  NSData *small = layer(@[ @"y" ], @[ @"go" ], 825, @[ F(2, 100) ]);
  NEAR(answer(@[ copy(@"x", @"y"), layer(@[], @[], 615, @[ T(2, @"go"), M(3, @[ small ]), M(4, twice) ]) ], 5), 160, 0);
  NEAR(answer(@[ copy(@"x", @"y"), layer(@[], @[], 615, @[ V(1, 2), T(2, @"go"), M(3, @[ small ]), M(4, twice) ]) ], 5), 20, 0);
  // A branch, with and without its other side.
  NSData *over = layer(@[ @"x" ], @[ @"over" ], 830, @[ F(2, 0) ]);
  NSData *less = layer(@[ @"x" ], @[ @"y" ], 220, @[ V(1, 6) ]), *zero = layer(@[ @"x" ], @[ @"y" ], 220, @[ V(1, 7), F(2, 50) ]);
  NEAR(answer(@[ over, layer(@[ @"over" ], @[], 605, @[ M(1, @[ zero ]), M(2, @[ less ]) ]) ], 5), 50, 0);
  NEAR(answer(@[ over, layer(@[ @"over" ], @[], 605, @[ M(1, @[ zero ]), M(2, @[ less ]) ]) ], -5), 5, 0);
  NEAR(answer(@[ over, copy(@"x", @"y"), layer(@[ @"over" ], @[], 605, @[ M(1, @[ zero ]) ]) ], -5), -5, 0);
  // Out of a loop from within a branch, and on to the next turn.
  NSData *enough = layer(@[ @"y" ], @[ @"much" ], 830, @[ F(2, 30) ]);
  NEAR(answer(@[ copy(@"x", @"y"), layer(@[], @[], 615, @[ V(1, 9), M(4, [twice arrayByAddingObjectsFromArray:@[ enough, layer(@[ @"much" ], @[], 605, @[ M(1, @[ layer(@[], @[], 620, @[]) ]) ]) ]]) ]) ], 5), 40, 0);
  NEAR(answer(@[ copy(@"x", @"y"), layer(@[], @[], 615, @[ V(1, 9), M(4, [@[ enough, layer(@[ @"much" ], @[], 605, @[ M(1, @[ layer(@[], @[], 625, @[]) ]) ]) ] arrayByAddingObjectsFromArray:twice]) ]) ], 5), 40, 0);
  // What makes no sense, and what never ends.
  CHECK(!loaded(model(500, in, out, nil, nil, @[ copy(@"x", @"y"), layer(@[], @[], 620, @[]) ]), &e) && [e.localizedDescription containsString:@"loop"]);
  MLModel *m = loaded(model(500, in, out, nil, nil, @[ copy(@"x", @"y"), layer(@[], @[], 615, @[ T(2, @"go"), M(3, @[ small ]), M(4, @[ copy(@"x", @"z") ]) ]) ]), &e);
  CHECK(![m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : row(@[ @1 ])} error:NULL] error:&e] && [e.localizedDescription containsString:@"end"]);
}

static void layers(void) {
  MLMultiArray *line = row(@[ @3, @1, @2 ]), *six = shaped(S(@2, @3), @[ @1, @2, @3, @4, @5, @6 ]);
  ONE(640, (@[ F(2, 1), F(3, 2) ]), @[ row(@[ @6 ]) ], S(@3), @[ @1, @3, @5 ]);
  ONE(920, @[ Is(1, @[ @2 ]) ], @[ six ], S(@2, @6), @[ @1, @2, @3, @1, @2, @3, @4, @5, @6, @4, @5, @6 ]);
  ONE(935, (@[ V(1, 0), V(2, 1) ]), (@[ line, row(@[ @1 ]), row(@[ @5 ]) ]), S(@3), @[ @3, @6, @2 ]);
  ONE(940, @[], (@[ six, shaped(S(@2, @2), @[ @0, @1, @1, @2 ]) ]), S(@2), @[ @2, @6 ]);
  ONE(945, @[], (@[ line, shaped(S(@1, @1), @[ @2 ]), row(@[ @5 ]) ]), S(@3), @[ @3, @1, @5 ]);
  ONE(952, @[ V(1, 1) ], (@[ six, shaped(S(@2, @1), @[ @0, @2 ]) ]), S(@2, @1), @[ @1, @6 ]);
  ONE(960, @[ Is(1, @[ @0, @1 ]) ], @[ six ], S(@2, @3), @[ @3, @2, @1, @6, @5, @4 ]);
  ONE(965, @[ V(2, 1) ], (@[ six, row(@[ @2, @3 ]) ]), S(@2, @3), @[ @2, @1, @3, @6, @5, @4 ]);
  ONE(1000, (@[ Is(3, @[ @2, @3 ]) ]), (@[ six, row(@[ @1, @1 ]) ]), S(@1, @2), @[ @5, @6 ]);
  ONE(1005, (@[ V(1, 0), V(2, 2), V(3, 1) ]), @[ line ], S(@2, @2), @[ @3, @1, @1, @2 ]);
  IS(one(1015, (@[ V(1, 0), V(2, 2) ]), S(@"y", @"at"), @[ line ]), S(@2), @[ @3, @2 ]);
  ONE(1065, @[], @[ six ], S(@2), @[ @2, @3 ]);
  ONE(1080, @[ F(1, 7) ], @[ line ], S(@3), @[ @7, @7, @7 ]);
  ONE(1085, (@[ F(1, 7), Is(2, @[ @2 ]) ]), @[], S(@2), @[ @7, @7 ]);
  ONE(1105, @[ Is(1, @[ @2, @3 ]) ], @[ line ], S(@2, @3), @[ @3, @1, @2, @3, @1, @2 ]);
  ONE(1135, @[], (@[ six, shaped(S(@3, @2), @[]) ]), S(@3, @2), @[ @1, @2, @3, @4, @5, @6 ]);
  ONE(1145, @[], (@[ six, row(@[ @6 ]) ]), S(@6), @[ @1, @2, @3, @4, @5, @6 ]);
  ONE(1155, (@[ F(1, 9), Is(2, @[ @1, @2 ]) ]), @[ line ], S(@6), @[ @9, @3, @1, @2, @9, @9 ]);
  ONE(1155, (@[ F(1, 9), Is(2, @[ @0, @5 ]), V(3, 1) ]), @[ line ], S(@5), @[ @3, @1, @2, @9, @9 ]);
  ONE(1195, (@[ F(2, 4), F(3, 4), Is(4, @[ @2 ]) ]), @[], S(@2), @[ @4, @4 ]);
  ONE(1313, @[], @[ row(@[ @0, @5, @6 ]) ], S(@2, @1), @[ @1, @2 ]);
  ONE(1320, @[ V(1, -1) ], @[ six ], S(@2, @3), @[ @0, @0, @0, @4, @0, @0 ]);
  ONE(1325, @[ V(1, 1) ], @[ six ], S(@2, @3), @[ @0, @2, @3, @0, @0, @6 ]);
  ONE(1330, @[], (@[ row(@[ @1, @0, @1 ]), line, row(@[ @7, @8, @9 ]) ]), S(@3), @[ @3, @8, @2 ]);
  ONE(1450, (@[ V(1, 3), V(2, -1), F(3, 1) ]), @[ row(@[ @2, @0 ]) ], S(@2, @3), @[ @0, @0, @1, @1, @0, @0 ]);
  ONE(1455, @[ V(3, 1) ], @[ line ], S(@3), @[ @6, @3, @2 ]);
  ONE(1460, (@[ F(1, .5), F(2, 2.5) ]), @[ row(@[ @-2, @3 ]) ], S(@2), @[ @-1, @2.5 ]);
  ONE(1461, @[ V(2, 1) ], @[ line ], S(@3), @[ @0, @2, @1 ]);
  ONE(1470, (@[ V(2, 2), V(3, 1) ]), (@[ six, row(@[ @1 ]) ]), S(@2, @2), @[ @2, @3, @5, @6 ]);
  MLMultiArray *cube = shaped(S(@1, @1, @2, @2, @2), @[ @1, @2, @3, @4, @5, @6, @7, @8 ]);
  ONE(1465, (@[ V(1, 1), V(2, 2), V(3, 2), V(4, 2), V(15, 1) ]), @[ cube ], S(@1, @1, @1, @1, @1), @[ @4.5 ]);
  ONE(1466, @[], @[ cube ], S(@1, @1, @1, @1, @1), @[ @8 ]);
  ONE(1471, (@[ V(1, 1), V(2, 1), V(20, 2), V(21, 1), V(22, 1), V(50, 1), W(60, @[ @1, @1 ]), W(61, @[ @.5 ]), V(70, 1) ]), @[ cube ], S(@1, @1, @1, @2, @2), @[ @6.5, @8.5, @10.5, @12.5 ]);
  // The other way round, with weights that lie as in two dimensions; a convolution whose weights come in; and weights of 1, 3 and 4 bits.
  ONE(1471, (@[ V(1, 1), V(2, 1), V(20, 2), V(21, 1), V(22, 1), V(31, 2), W(60, @[ @1, @10 ]), V(70, 1), V(86, 1) ]), @[ shaped(S(@1, @1, @2, @1, @1), @[ @1, @2 ]) ], S(@1, @1, @4, @1, @1), @[ @1, @10, @2, @20 ]);
  MLMultiArray *twelve = shaped(S(@1, @1, @2, @2), @[ @1, @2, @3, @4 ]);
  NSArray *flat = @[ V(1, 2), V(2, 1), Is(20, @[ @1, @2 ]), M(50, @[]) ];
  ONE(100, flat, (@[ twelve, shaped(S(@2, @1, @1, @2), @[ @1, @1, @1, @-1 ]) ]), S(@1, @2, @2, @1), @[ @3, @7, @-1, @-1 ]);
  NSData *(^few)(int, const char *, NSUInteger, NSData *) = ^(int bits, const char *raw, NSUInteger n, NSData *how) { return M(90, @[ B(30, [NSData dataWithBytes:raw length:n]), M(40, @[ V(1, bits), how ]) ]); };
  ONE(100, ([flat arrayByAddingObject:few(1, "\x07", 1, M(102, @[ Fs(1, @[ @-1, @1 ]) ]))]), @[ twelve ], S(@1, @2, @2, @1), @[ @3, @7, @-1, @-1 ]);
  ONE(100, ([flat arrayByAddingObject:few(4, "\x21\x03", 2, M(101, @[ Fs(1, @[ @1, @2 ]), Fs(2, @[ @0, @-1 ]) ]))]), @[ twelve ], S(@1, @2, @2, @1), @[ @5, @11, @3, @11 ]);
  ONE(100, ([flat arrayByAddingObject:few(3, "\x88\x06", 2, M(101, @[ Fs(1, @[ @1 ]) ]))]), @[ twelve ], S(@1, @2, @2, @1), @[ @2, @4, @8, @18 ]);
  // Boxes: of three one lies on a better one; when none is good enough the best stays all the same.
  MLMultiArray *places = shaped(S(@1, @3, @4), @[ @5, @5, @2, @2, @5, @5, @2, @2.2, @20, @20, @2, @2 ]), *scores = shaped(S(@1, @3, @1), @[ @.5, @.9, @.3 ]);
  NSArray *outs = S(@"b", @"s", @"y", @"n");
  IS(one(1400, (@[ F(1, .5), F(2, .1), V(3, 3) ]), outs, (@[ places, scores ])), S(@1, @3), @[ @1, @2, @-1 ]);
  IS(one(1400, (@[ F(1, .5), F(2, 2), V(3, 2) ]), outs, (@[ places, scores ])), S(@1, @2), @[ @1, @-1 ]);
  // Deconvolution: [1, 2] with a stride of 2 and a kernel of [1, 10].
  ONE(100, (@[ V(1, 1), V(2, 1), Is(20, @[ @1, @2 ]), Is(30, @[ @1, @2 ]), V(60, 1), M(50, @[]), W(90, @[ @1, @10 ]) ]), @[ shaped(S(@1, @1, @1, @2), @[ @1, @2 ]) ], S(@1, @1, @1, @4), @[ @1, @10, @2, @20 ]);
  ONE(345, (@[ V(1, 1), V(2, 2) ]), @[ shaped(S(@1, @4, @1, @1), @[ @1, @2, @3, @4 ]) ], S(@1, @1, @2, @2), @[ @1, @2, @3, @4 ]);
}

// ---- Learning ----
static NSData *parameter(int field, NSData *value) { return M(field, @[ value ]); }
static NSData *steady(int field, int64_t v) { return parameter(field, V(1, v)); }
static NSURL *compiled(NSData *model, NSError **error) {
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"Learner.mlmodel"];
  [model writeToURL:file atomically:YES];
  return [MLModel compileModelAtURL:file error:error];
}
// A model of this kind that is updatable; `description` is all of its ModelDescription but the metadata.
static NSData *updatable(int kind, NSArray<NSData *> *description, NSArray<NSData *> *message) {
  NSMutableData *d = [NSMutableData data];
  for (NSData *one in @[ V(1, 4), M(2, description), V(10, 1), M(kind, message) ]) [d appendData:one];
  return d;
}
static MLUpdateContext *learn(NSURL *url, NSArray<NSDictionary *> *examples, MLModelConfiguration *c, MLUpdateProgressHandlers *(^handlers)(void (^done)(MLUpdateContext *)), NSError **error) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary *one in examples) [all addObject:[[MLDictionaryFeatureProvider alloc] initWithDictionary:one error:NULL]];
  __block MLUpdateContext *end;
  void (^done)(MLUpdateContext *) = ^(MLUpdateContext *it) { end = it; };
  MLArrayBatchProvider *data = [[MLArrayBatchProvider alloc] initWithFeatureProviderArray:all];
  MLUpdateTask *t = handlers ? [MLUpdateTask updateTaskForModelAtURL:url trainingData:data configuration:c progressHandlers:handlers(done) error:error] : [MLUpdateTask updateTaskForModelAtURL:url trainingData:data configuration:c completionHandler:done error:error];
  if (!t) return nil;
  CHECK(t.state == MLTaskStateSuspended && t.taskIdentifier.length);
  [t resume];
  CHECK(waits(^{ return (BOOL)(end != nil); }));
  return end;
}
static void learning(void) {
  NSError *e;
  NSArray *line = @[ array(@"x", @[ @1 ]) ];
  // y = w·x + b from nothing, by hand: with x = 1 and a target of 1, w and b go up by 2·rate at first.
  NSArray *rate = @[ parameter(1, R(1, .25)), steady(2, 1), parameter(3, R(1, 0)) ];
  NSArray *(^how)(int64_t, NSArray *, int, NSData *) = ^(int64_t epochs, NSArray *optimizer, int kind, NSData *loss) { return @[ M(10, @[ loss, M(2, @[ M(kind, optimizer) ]), steady(3, epochs), M(10, @[ V(1, 0) ]) ]) ]; };
  NSData *square = M(1, @[ T(1, @"loss"), M(11, @[ T(1, @"y"), T(2, @"y_true") ]) ]);
  NSData *(^regressor)(int64_t, NSArray *, int) = ^(int64_t epochs, NSArray *optimizer, int kind) {
    return updatable(500, @[ B(1, line[0]), B(10, array(@"y", @[ @1 ])), B(50, line[0]), B(50, array(@"y_true", @[ @1 ])) ],
                     [@[ fields(@"in", @[ @"x" ], @[ @"y" ], 140, @[ V(1, 1), V(2, 1), V(10, 1), M(20, @[ Fs(1, @[ @0 ]), V(50, 1) ]), M(21, @[ Fs(1, @[ @0 ]), V(50, 1) ]) ], YES) ] arrayByAddingObjectsFromArray:how(epochs, optimizer, kind, square)]);
  };
  NSURL *url = compiled(regressor(1, rate, 10), &e);
  NEED(url != nil);
  MLModel *m = [MLModel modelWithContentsOfURL:url error:&e];
  CHECK(m.modelDescription.isUpdatable && m.modelDescription.trainingInputDescriptionsByName.count == 2 && [[m parameterValueForKey:MLParameterKey.learningRate error:&e] doubleValue] == .25);
  NSDictionary *example = @{@"x" : row(@[ @1 ]), @"y_true" : row(@[ @1 ])};
  MLUpdateContext *c = learn(url, @[ example ], nil, nil, &e);
  CHECK(c.task.state == MLTaskStateCompleted && !c.task.error);
  NEAR([c.metrics[MLMetricKey.lossValue] doubleValue], 1, 1e-6);
  NEAR([ask(c.model, @{@"x" : row(@[ @3 ])}) featureValueForName:@"y"].multiArrayValue[0].doubleValue, 2, 1e-6);  // 0.5·3 + 0.5
  // With Adam the first step is as long as the rate, whatever the slope.
  url = compiled(regressor(1, @[ parameter(1, R(1, .1)), steady(2, 1), parameter(3, R(1, .9)), parameter(4, R(1, .999)), parameter(5, R(1, 1e-8)) ], 11), &e);
  c = learn(url, @[ example ], nil, nil, &e);
  NEAR([ask(c.model, @{@"x" : row(@[ @3 ])}) featureValueForName:@"y"].multiArrayValue[0].doubleValue, .4, 1e-5);
  // A line through three points, with what the app sets; the model is written, and loads again as it is.
  MLModelConfiguration *set = [MLModelConfiguration new];
  set.parameters = @{MLParameterKey.epochs : @200, MLParameterKey.learningRate : @.1, MLParameterKey.miniBatchSize : @3, MLParameterKey.momentum : @.5};
  __block int begun = 0, batches = 0, rounds = 0;
  __block double loss = 1e9;
  url = compiled(regressor(1, rate, 10), &e);
  NSMutableArray *points = [NSMutableArray array];
  for (int i = 0; i < 3; i++) [points addObject:@{@"x" : row(@[ @(i) ]), @"y_true" : row(@[ @(2 * i - 1) ])}];
  c = learn(url, points, set, ^(void (^done)(MLUpdateContext *)) {
    return [[MLUpdateProgressHandlers alloc] initForEvents:MLUpdateProgressEventTrainingBegin | MLUpdateProgressEventMiniBatchEnd | MLUpdateProgressEventEpochEnd progressHandler:^(MLUpdateContext *now) {
      if (now.event == MLUpdateProgressEventTrainingBegin) begun++;
      if (now.event == MLUpdateProgressEventMiniBatchEnd) batches++;
      if (now.event == MLUpdateProgressEventEpochEnd) rounds++, loss = [now.metrics[MLMetricKey.lossValue] doubleValue];
    } completionHandler:done];
  }, &e);
  CHECK(begun == 1 && batches == 200 && rounds == 200 && loss < 1e-6);
  NSURL *to = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"Learnt.mlmodelc"];
  CHECK([c.model writeToURL:to error:&e]);
  m = [MLModel modelWithContentsOfURL:to error:&e];
  NEAR([ask(m, @{@"x" : row(@[ @10 ])}) featureValueForName:@"y"].multiArrayValue[0].doubleValue, 19, .01);
  // What it does not take, and what is stopped.
  set.parameters = @{MLParameterKey.beta1 : @1};
  CHECK(!learn(url, points, set, nil, &e) && e.code == MLModelErrorUpdate);
  CHECK(!learn(url, @[ @{@"x" : row(@[ @1 ])} ], nil, nil, &e) && [e.localizedDescription containsString:@"y_true"]);
  set.parameters = @{MLParameterKey.epochs : @1000000};
  c = learn(url, points, set, ^(void (^done)(MLUpdateContext *)) {
    return [[MLUpdateProgressHandlers alloc] initForEvents:MLUpdateProgressEventEpochEnd progressHandler:^(MLUpdateContext *now) { [now.task cancel]; } completionHandler:done];
  }, &e);
  CHECK(c.task.state == MLTaskStateFailed && c.task.error.code == MLModelErrorUpdate);
  // One that is stopped before it began ends too, and a context that is kept has the model of its moment.
  __block MLUpdateContext *never;
  MLUpdateTask *t = [MLUpdateTask updateTaskForModelAtURL:url trainingData:[[MLArrayBatchProvider alloc] initWithFeatureProviderArray:@[ [[MLDictionaryFeatureProvider alloc] initWithDictionary:example error:NULL] ]]
                                        completionHandler:^(MLUpdateContext *it) { never = it; } error:&e];
  [t cancel];
  CHECK(waits(^{ return (BOOL)(never != nil); }) && never.task.state == MLTaskStateFailed && never.task.error);
  // Without anybody to tell it learns all the same.
  MLUpdateProgressHandlers *nobody = nil;
  t = [MLUpdateTask updateTaskForModelAtURL:url trainingData:[[MLArrayBatchProvider alloc] initWithFeatureProviderArray:@[ [[MLDictionaryFeatureProvider alloc] initWithDictionary:example error:NULL] ]] progressHandlers:nobody error:&e];
  [t resume];
  CHECK(t && waits(^{ return (BOOL)(t.state == MLTaskStateCompleted); }));
  __block MLUpdateContext *first;
  set.parameters = @{MLParameterKey.epochs : @3};
  c = learn(compiled(regressor(1, rate, 10), &e), @[ example ], set, ^(void (^done)(MLUpdateContext *)) {
    return [[MLUpdateProgressHandlers alloc] initForEvents:MLUpdateProgressEventEpochEnd progressHandler:^(MLUpdateContext *now) { if (!first) first = now; } completionHandler:done];
  }, &e);
  NEAR([ask(first.model, @{@"x" : row(@[ @3 ])}) featureValueForName:@"y"].multiArrayValue[0].doubleValue, 2, 1e-6);
  // A branch behind what learns is refused.
  NSData *branched = updatable(500, @[ B(1, line[0]), B(10, array(@"y", @[ @1 ])), B(50, line[0]), B(50, array(@"y_true", @[ @1 ])) ],
      [@[ fields(@"in", @[ @"x" ], @[ @"h" ], 140, @[ V(1, 1), V(2, 1), V(10, 1), M(20, @[ Fs(1, @[ @0 ]), V(50, 1) ]), M(21, @[ Fs(1, @[ @0 ]), V(50, 1) ]) ], YES),
          layer(@[ @"h" ], @[ @"y" ], 605, @[ M(1, @[ layer(@[ @"h" ], @[ @"y" ], 600, @[]) ]) ]) ] arrayByAddingObjectsFromArray:how(1, rate, 10, square)]);
  NSURL *refused = compiled(branched, &e);
  if (refused) CHECK(!learn(refused, @[ example ], nil, nil, &e));
  CHECK([e.localizedDescription containsString:@"branches"]);

  // Recurrent layers pass on what is to be learnt before them. Held against the loss itself: each weight of an inner product moved a little to either side.
  NSArray *steps = S(@3, @1, @2, @1, @1);
  NSData *tanh1 = M(10, @[ M(30, @[]) ]), *sigmoid = M(10, @[ M(40, @[]) ]), *ends = M(11, @[ M(30, @[]) ]), *half = M(11, @[ M(40, @[]) ]);
  NSData *(^square2)(int, double) = ^(int field, double by) { return W(field, @[ @(.3 * by), @(-.5 * by), @(.7 * by), @(.2 * by) ]); };
  NSMutableArray *simple = [NSMutableArray arrayWithArray:@[ V(1, 2), V(2, 2), tanh1, V(100, 1), V(15, 1), square2(30, 1), square2(31, .8) ]], *gru = [NSMutableArray arrayWithArray:@[ V(1, 2), V(2, 2), sigmoid, tanh1 ]], *gates = [NSMutableArray array];
  for (int k = 0; k < 3; k++) [gru addObjectsFromArray:@[ square2(30 + k, 1 + .3 * k), square2(50 + k, .9 - .4 * k) ]];
  for (int k = 0; k < 4; k++) [gates addObjectsFromArray:@[ square2(1 + k, 1 - .3 * k), square2(20 + k, .4 + .3 * k), W(40 + k, @[ @.1, @-.2 ]) ]];
  for (int k = 0; k < 3; k++) [gates addObject:W(60 + k, @[ @.5, @-.4 ])];
  NSArray *lstm = @[ V(1, 2), V(2, 2), sigmoid, tanh1, tanh1, M(15, @[ V(10, 1), V(20, 1), V(30, 1), V(40, 1) ]), M(20, gates) ];
  NSArray *tested = @[ @[ @400, simple, @6 ], @[ @410, gru, @2 ], @[ @420, lstm, @6 ], @[ @430, [lstm arrayByAddingObjectsFromArray:@[ half, ends, ends, M(20, gates) ]], @12 ] ];
  // And through what a loss asks of their last states: of h alone, of the cells alone, of all outputs together, of both directions.
  NSData *(^behind)(NSArray *) = ^(NSArray *names) { return fields(@"all", names, @[ @"y" ], 320, @[ V(100, 1) ], NO); };
  NSArray *twice = tested[3][1];
  tested = [tested arrayByAddingObjectsFromArray:@[
    @[ @400, simple, @2, @[ @"o", @"y" ] ], @[ @410, gru, @4, @[ @"o", @"s" ], behind(@[ @"o", @"s" ]) ], @[ @420, lstm, @2, @[ @"o", @"y" ] ], @[ @420, lstm, @2, @[ @"o", @"s", @"y" ] ],
    @[ @420, lstm, @10, @[ @"o", @"s", @"k" ], behind(@[ @"o", @"s", @"k" ]) ], @[ @430, twice, @8, @[ @"o", @"s", @"k", @"t", @"l" ], behind(@[ @"s", @"k", @"t", @"l" ]) ], @[ @430, twice, @2, @[ @"o", @"s", @"k", @"t", @"y" ] ],
    @[ @400, simple, @2, @[ @"y", @"y" ] ]
  ]];
  for (NSArray *kind in tested) {
    NSMutableArray *aim = [NSMutableArray array];
    for (int k = 0; k < [kind[2] intValue]; k++) [aim addObject:@(.1 * k - .3)];
    NSDictionary *given = @{@"x" : shaped(steps, @[ @1, @0, @0, @1, @0, @0 ]), @"y_true" : row(aim)};
    MLUpdateContext *(^with)(int, double) = ^MLUpdateContext *(int moved, double by) {
      double w[6] = {.4, -.3, .2, .6, .1, -.1};
      if (moved >= 0) w[moved] += by;
      NSArray *body = @[ fields(@"in", @[ @"x" ], @[ @"h" ], 140, @[ V(1, 2), V(2, 2), V(10, 1), M(20, @[ Fs(1, @[ @(w[0]), @(w[1]), @(w[2]), @(w[3]) ]), V(50, 1) ]), M(21, @[ Fs(1, @[ @(w[4]), @(w[5]) ]), V(50, 1) ]) ], YES), fields(@"re", @[ @"h" ], kind.count > 3 ? kind[3] : @[ @"y" ], [kind[0] intValue], kind[1], NO), V(5, 1) ];
      if (kind.count > 4) body = [body arrayByAddingObject:kind[4]];
      NSData *x = array(@"x", steps);
      NSURL *u = compiled(updatable(500, @[ B(1, x), B(10, array(@"y", @[])), B(10, array(@"h", steps)), B(50, x), B(50, array(@"y_true", @[ kind[2] ])) ], [body arrayByAddingObjectsFromArray:how(1, @[ parameter(1, R(1, 1)), steady(2, 1), parameter(3, R(1, 0)) ], 10, square)]), NULL);
      return u ? learn(u, @[ given ], nil, nil, NULL) : nil;
    };
    if (kind.count > 3 && [kind[3][0] isEqual:@"y"]) {  // two outputs of one name: what the loss asks of the second has not the size of the first
      MLUpdateContext *c = with(-1, 0);
      CHECK(c && c.task.state == MLTaskStateFailed && c.task.error);
      continue;
    }
    MLMultiArray *h = [ask(with(-1, 0).model, @{@"x" : given[@"x"]}) featureValueForName:@"h"].multiArrayValue;  // rows: the first weights and the bias, the second and the bias, the bias
    NEED(h.count == 6);
    double least = 1e9;
    for (int k = 0; k < 6; k++) {
      static const double was[] = {.4, -.3, .2, .6, .1, -.1};
      int o = k < 4 ? k / 2 : k - 4;
      double now = k < 4 ? h[k % 2 * 2 + o].doubleValue - h[4 + o].doubleValue : h[4 + o].doubleValue;
      double slope = ([with(k, .02).metrics[MLMetricKey.lossValue] doubleValue] - [with(k, -.02).metrics[MLMetricKey.lossValue] doubleValue]) / .04;
      NEAR(was[k] - now, slope, 1e-3 + .01 * fabs(slope));
      least = fmin(least, fabs(slope));
    }
    CHECK(least > 1e-5);
  }

  // A picture classifier: a convolution, the activation, pooling and an inner product learn which of two pixels is bright. What the way back computes is
  // held against the loss itself: a small step along it makes the loss less in every round.
  NSData *cross = M(1, @[ T(1, @"loss"), M(10, @[ T(1, @"probs"), T(2, @"label") ]) ]);
  NSData *picture = array(@"x", S(@1, @2, @2));
  NSData *(^weights)(int, NSArray *) = ^(int field, NSArray *w) { return M(field, @[ Fs(1, w), V(50, 1) ]); };
  NSMutableArray *net = [NSMutableArray arrayWithArray:@[
    fields(@"conv", @[ @"x" ], @[ @"c" ], 100, @[ V(1, 2), V(2, 1), Is(20, @[ @1, @2 ]), M(51, @[]), V(70, 1), weights(90, @[ @.5, @-.25, @-.5, @.25 ]), weights(91, @[ @.1, @.2 ]) ], YES), fields(@"act", @[ @"c" ], @[ @"a" ], 130, @[ M(15, @[ F(1, .1) ]) ], NO),
    fields(@"pool", @[ @"a" ], @[ @"p" ], 120, @[ V(1, 1), Is(10, @[ @2, @1 ]), M(30, @[]) ], NO), fields(@"flat", @[ @"p" ], @[ @"f" ], 301, @[], NO),
    fields(@"out", @[ @"f" ], @[ @"s" ], 140, @[ V(1, 4), V(2, 2), weights(20, @[ @.1, @.2, @-.1, @.3, @-.2, @.1, @.1, @-.3 ]) ], YES), fields(@"soft", @[ @"s" ], @[ @"probs" ], 175, @[], NO), M(100, @[ T(1, @"left"), T(1, @"right") ]), T(200, @"probs") ]];
  [net addObjectsFromArray:how(60, @[ parameter(1, R(1, .3)), steady(2, 4), parameter(3, R(1, .9)) ], 10, cross)];
  url = compiled(updatable(403, @[ B(1, picture), B(10, text(@"label")), B(10, dictionary(@"p", YES)), T(11, @"label"), T(12, @"p"), B(50, picture), B(50, text(@"label")) ], net), &e);
  if (!url) check(NO, "learning", 0, e.localizedDescription);
  NSArray *pictures = @[ @{@"x" : shaped(S(@1, @2, @2), @[ @1, @0, @0, @0 ]), @"label" : @"left"}, @{@"x" : shaped(S(@1, @2, @2), @[ @0, @1, @0, @0 ]), @"label" : @"right"}, @{@"x" : shaped(S(@1, @2, @2), @[ @0, @0, @1, @0 ]), @"label" : @"left"}, @{@"x" : shaped(S(@1, @2, @2), @[ @0, @0, @0, @1 ]), @"label" : @"right"} ];
  c = url ? learn(url, pictures, nil, nil, &e) : nil;
  CHECK([c.metrics[MLMetricKey.lossValue] doubleValue] < .2);
  for (NSDictionary *one in pictures) SAME([ask(c.model, @{@"x" : one[@"x"]}) featureValueForName:@"label"].stringValue, one[@"label"]);

  // Neighbours: a class that the model did not know comes in with its examples.
  NSData *near1 = array(@"x", @[ @1 ]);
  NSData *index = M(1, @[ V(1, 1), M(2, @[ Fs(1, @[ @0 ]) ]), M(100, @[]), M(200, @[]) ]);
  NSData *closest = updatable(404, @[ B(1, near1), B(10, text(@"label")), B(10, dictionary(@"p", YES)), T(11, @"label"), T(12, @"p"), B(50, near1), B(50, text(@"label")) ], @[ index, M(3, @[ V(1, 1), M(10, @[ V(1, 1), V(2, 5) ]) ]), M(100, @[ T(1, @"a") ]), T(110, @"?"), M(200, @[]) ]);
  url = compiled(closest, &e);
  if (!url) check(NO, "learning", 0, e.localizedDescription);
  c = url ? learn(url, @[ @{@"x" : row(@[ @5 ]), @"label" : @"b"} ], nil, nil, &e) : nil;
  CHECK(c.task.state == MLTaskStateCompleted);
  CHECK([c.model writeToURL:to error:&e]);
  m = [MLModel modelWithContentsOfURL:to error:&e];
  SAME([ask(m, @{@"x" : row(@[ @4 ])}) featureValueForName:@"label"].stringValue, @"b");
  SAME([ask(m, @{@"x" : row(@[ @1 ])}) featureValueForName:@"label"].stringValue, @"a");
  // A model that cannot be updated.
  url = compiled(model(300, line, @[ number(@"y") ], @"y", nil, @[ M(1, @[ Rs(1, @[ @1 ]) ]), Rs(2, @[ @0 ]) ]), &e);
  CHECK(!learn(url, @[ @{@"x" : row(@[ @1 ])} ], nil, nil, &e) && e.code == MLModelErrorUpdate);
}

// Boxes that lie on each other, as a model of its own: of two classes' scores and three boxes.
static void boxes(void) {
  NSError *e;
  NSArray *message = @[ M(1, @[]), M(100, @[ T(1, @"cat"), T(1, @"dog") ]), R(110, .5), R(111, .2), T(200, @"s"), T(201, @"b"), T(202, @"iou"), T(210, @"confidence"), T(211, @"coordinates") ];
  NSArray *in = @[ array(@"s", S(@3, @2)), array(@"b", S(@3, @4)), optional(@"iou") ], *out = @[ array(@"confidence", @[]), array(@"coordinates", @[]) ];
  MLMultiArray *scores = shaped(S(@3, @2), @[ @.5, @.1, @.2, @.6, @.1, @.1 ]), *places = shaped(S(@3, @4), @[ @5, @5, @2, @2, @5, @5, @2, @2.2, @20, @20, @2, @2 ]);
  MLModel *m = loaded(model(610, in, out, nil, nil, message), &e);
  id<MLFeatureProvider> made = ask(m, (@{@"s" : scores, @"b" : places}));
  IS([made featureValueForName:@"confidence"].multiArrayValue, S(@1, @2), @[ @.2, @.6 ]);
  IS([made featureValueForName:@"coordinates"].multiArrayValue, S(@1, @4), @[ @5, @5, @2, @2.2 ]);
  IS([ask(m, (@{@"s" : scores, @"b" : places, @"iou" : @.95})) featureValueForName:@"confidence"].multiArrayValue, S(@2, @2), @[ @.2, @.6, @.5, @.1 ]);
  // Each class for itself, and an output of three rows, filled up with noughts.
  m = loaded(model(610, in, @[ array(@"confidence", S(@3, @2)), array(@"coordinates", @[]) ], nil, nil, [@[ M(1, @[ V(1, 1) ]) ] arrayByAddingObjectsFromArray:[message subarrayWithRange:NSMakeRange(1, message.count - 1)]]), &e);
  IS([ask(m, (@{@"s" : scores, @"b" : places})) featureValueForName:@"confidence"].multiArrayValue, S(@3, @2), @[ @.2, @.6, @.5, @.1, @0, @0 ]);
}

void checkLayers(void) {
  layers();
  flows();
  own();
  learning();
  boxes();
}
