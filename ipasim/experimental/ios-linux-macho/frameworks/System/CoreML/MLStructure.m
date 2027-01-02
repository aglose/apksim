// What a model is made of, for an app that wants to look at it, and what of the work each operation is.
#import "ML_Private.h"

enum { kMostNested = 16 };
// The oneof `layer` of a NeuralNetworkLayer. UNDOCUMENTED: that the type of a layer is its name there.
static const struct { uint32_t kind; const char *name; } kLayers[] = {
    {100, "convolution"}, {120, "pooling"}, {130, "activation"}, {140, "innerProduct"}, {150, "embedding"}, {160, "batchnorm"}, {165, "mvn"},
    {170, "l2normalize"}, {175, "softmax"}, {180, "lrn"}, {190, "crop"}, {200, "padding"}, {210, "upsample"}, {211, "resizeBilinear"},
    {212, "cropResize"}, {220, "unary"}, {230, "add"}, {231, "multiply"}, {240, "average"}, {245, "scale"}, {250, "bias"}, {260, "max"}, {261, "min"},
    {270, "dot"}, {280, "reduce"}, {290, "loadConstant"}, {300, "reshape"}, {301, "flatten"}, {310, "permute"}, {320, "concat"}, {330, "split"},
    {340, "sequenceRepeat"}, {345, "reorganizeData"}, {350, "slice"}, {400, "simpleRecurrent"}, {410, "gru"}, {420, "uniDirectionalLSTM"},
    {430, "biDirectionalLSTM"}, {500, "custom"}, {600, "copy"}, {605, "branch"}, {615, "loop"}, {620, "loopBreak"}, {625, "loopContinue"},
    {635, "rangeStatic"}, {640, "rangeDynamic"}, {660, "clip"}, {665, "ceil"}, {670, "floor"}, {680, "sign"}, {685, "round"}, {700, "exp2"},
    {710, "sin"}, {715, "cos"}, {720, "tan"}, {730, "asin"}, {735, "acos"}, {740, "atan"}, {750, "sinh"}, {755, "cosh"}, {760, "tanh"}, {770, "asinh"},
    {775, "acosh"}, {780, "atanh"}, {790, "erf"}, {795, "gelu"}, {815, "equal"}, {820, "notEqual"}, {825, "lessThan"}, {827, "lessEqual"},
    {830, "greaterThan"}, {832, "greaterEqual"}, {840, "logicalOr"}, {845, "logicalXor"}, {850, "logicalNot"}, {855, "logicalAnd"},
    {865, "modBroadcastable"}, {870, "minBroadcastable"}, {875, "maxBroadcastable"}, {880, "addBroadcastable"}, {885, "powBroadcastable"},
    {890, "divideBroadcastable"}, {895, "floorDivBroadcastable"}, {900, "multiplyBroadcastable"}, {905, "subtractBroadcastable"}, {920, "tile"},
    {925, "stack"}, {930, "gather"}, {935, "scatter"}, {940, "gatherND"}, {945, "scatterND"}, {950, "softmaxND"}, {952, "gatherAlongAxis"},
    {954, "scatterAlongAxis"}, {960, "reverse"}, {965, "reverseSeq"}, {975, "splitND"}, {980, "concatND"}, {985, "transpose"}, {995, "sliceStatic"},
    {1000, "sliceDynamic"}, {1005, "slidingWindows"}, {1015, "topK"}, {1020, "argMin"}, {1025, "argMax"}, {1040, "embeddingND"}, {1045, "batchedMatmul"},
    {1065, "getShape"}, {1070, "loadConstantND"}, {1080, "fillLike"}, {1085, "fillStatic"}, {1090, "fillDynamic"}, {1100, "broadcastToLike"},
    {1105, "broadcastToStatic"}, {1110, "broadcastToDynamic"}, {1120, "squeeze"}, {1125, "expandDims"}, {1130, "flattenTo2D"}, {1135, "reshapeLike"},
    {1140, "reshapeStatic"}, {1145, "reshapeDynamic"}, {1150, "rankPreservingReshape"}, {1155, "constantPad"}, {1170, "randomNormalLike"},
    {1175, "randomNormalStatic"}, {1180, "randomNormalDynamic"}, {1190, "randomUniformLike"}, {1195, "randomUniformStatic"},
    {1200, "randomUniformDynamic"}, {1210, "randomBernoulliLike"}, {1215, "randomBernoulliStatic"}, {1220, "randomBernoulliDynamic"},
    {1230, "categoricalDistribution"}, {1250, "reduceL1"}, {1255, "reduceL2"}, {1260, "reduceMax"}, {1265, "reduceMin"}, {1270, "reduceSum"},
    {1275, "reduceProd"}, {1280, "reduceMean"}, {1285, "reduceLogSum"}, {1290, "reduceSumSquare"}, {1295, "reduceLogSumExp"}, {1313, "whereNonZero"},
    {1315, "matrixBandPart"}, {1320, "lowerTriangular"}, {1325, "upperTriangular"}, {1330, "whereBroadcastable"}, {1350, "layerNormalization"},
    {1400, "NonMaximumSuppression"}, {1450, "oneHot"}, {1455, "cumSum"}, {1460, "clampedReLU"}, {1461, "argSort"}, {1465, "pooling3d"},
    {1466, "globalPooling3d"}, {1470, "sliceBySize"}, {1471, "convolution3d"},
};

@interface MLModelStructureProgramValueType () {
@public
  double _numbers;  // 1 for each dimension that is not known; 0: no array
  NSArray<NSNumber *> *_dims;
}
@end
@interface MLModelStructureProgramValue () {
@public
  MLModelStructureProgramValueType *_type;
}
@end
@interface MLModelStructureProgramNamedValueType ()
@property (copy, nonatomic) NSString *name;
@property (strong, nonatomic) MLModelStructureProgramValueType *type;
@end
@interface MLModelStructureProgramBinding ()
@property (copy, nonatomic) NSString *name;
@property (strong, nonatomic) MLModelStructureProgramValue *value;
@end
@interface MLModelStructureProgramArgument ()
@property (copy, nonatomic) NSArray<MLModelStructureProgramBinding *> *bindings;
@end
@interface MLModelStructureProgramOperation ()
@property (copy, nonatomic) NSString *operatorName;
@property (copy, nonatomic) NSDictionary<NSString *, MLModelStructureProgramArgument *> *inputs;
@property (copy, nonatomic) NSArray<MLModelStructureProgramNamedValueType *> *outputs;
@property (copy, nonatomic) NSArray<MLModelStructureProgramBlock *> *blocks;
@end
@interface MLModelStructureProgramBlock ()
@property (copy, nonatomic) NSArray<MLModelStructureProgramNamedValueType *> *inputs;
@property (copy, nonatomic) NSArray<MLModelStructureProgramOperation *> *operations;
@property (copy, nonatomic) NSArray<NSString *> *outputNames;
@end
@interface MLModelStructureProgramFunction ()
@property (copy, nonatomic) NSArray<MLModelStructureProgramNamedValueType *> *inputs;
@property (strong, nonatomic) MLModelStructureProgramBlock *block;
@end
@interface MLModelStructureProgram ()
@property (copy, nonatomic) NSDictionary<NSString *, MLModelStructureProgramFunction *> *functions;
@end
@interface MLModelStructureNeuralNetworkLayer ()
@property (copy, nonatomic) NSString *name, *type;
@property (copy, nonatomic) NSArray<NSString *> *inputNames, *outputNames;
@end
@interface MLModelStructureNeuralNetwork ()
@property (copy, nonatomic) NSArray<MLModelStructureNeuralNetworkLayer *> *layers;
@end
@interface MLModelStructurePipeline ()
@property (copy, nonatomic) NSArray<NSString *> *subModelNames;
@property (copy, nonatomic) NSArray<MLModelStructure *> *subModels;
@end
@interface MLModelStructure () {
@public
  NSString *_function;  // the one that runs when nobody names one
}
@property (strong, nonatomic) MLModelStructureNeuralNetwork *neuralNetwork;
@property (strong, nonatomic) MLModelStructurePipeline *pipeline;
@property (strong, nonatomic) MLModelStructureProgram *program;
@end
@implementation MLModelStructureProgramValueType
@end
@implementation MLModelStructureProgramValue
@end
@implementation MLModelStructureProgramNamedValueType
@end
@implementation MLModelStructureProgramBinding
@end
@implementation MLModelStructureProgramArgument
@end
@implementation MLModelStructureProgramOperation
@end
@implementation MLModelStructureProgramBlock
@end
@implementation MLModelStructureProgramFunction
@end
@implementation MLModelStructureProgram
@end
@implementation MLModelStructureNeuralNetworkLayer
@end
@implementation MLModelStructureNeuralNetwork
@end
@implementation MLModelStructurePipeline
@end

// ---- Reading ----
static MLModelStructureProgramValueType *typeOf(ApxPB m) {
  MLModelStructureProgramValueType *t = [MLModelStructureProgramValueType new];
  NSMutableArray *dims = [NSMutableArray array];
  ApxPB array;
  if (!ApxPBHas(m, 1, &array)) return t;
  t->_numbers = 1;
  for (ApxPBField f; ApxPBNext(&array, &f);) {
    if (f.field != 3 || f.wire != 2) continue;
    int64_t n = MAX(ApxPBInt(ApxPBSub(f.bytes, 1), 1, 1), 1);
    [dims addObject:@(n)], t->_numbers *= (double)n;
  }
  t->_dims = dims;
  return t;
}
static NSArray<MLModelStructureProgramNamedValueType *> *named(ApxPB m, uint32_t field) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != field || f.wire != 2) continue;
    MLModelStructureProgramNamedValueType *n = [MLModelStructureProgramNamedValueType new];
    n.name = ApxPBText(f.bytes, 1) ?: @"", n.type = typeOf(ApxPBSub(f.bytes, 2));
    [all addObject:n];
  }
  return all;
}
static MLModelStructureProgramArgument *argument(ApxPB m) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 1 || f.wire != 2) continue;
    MLModelStructureProgramBinding *b = [MLModelStructureProgramBinding new];
    ApxPB value;
    if (ApxPBHas(f.bytes, 2, &value)) b.value = [MLModelStructureProgramValue new], b.value->_type = typeOf(ApxPBSub(value, 2));
    else b.name = ApxPBText(f.bytes, 1) ?: @"";
    [all addObject:b];
  }
  MLModelStructureProgramArgument *a = [MLModelStructureProgramArgument new];
  a.bindings = all;
  return a;
}
static MLModelStructureProgramBlock *block(ApxPB m, int depth) {
  MLModelStructureProgramBlock *b = [MLModelStructureProgramBlock new];
  NSMutableArray *all = [NSMutableArray array];
  b.inputs = named(m, 1), b.outputNames = ApxPBTexts(m, 2);
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 3 || f.wire != 2) continue;
    MLModelStructureProgramOperation *o = [MLModelStructureProgramOperation new];
    NSMutableDictionary *in = [NSMutableDictionary dictionary];
    NSMutableArray *inner = [NSMutableArray array];
    o.operatorName = ApxPBText(f.bytes, 1) ?: @"", o.outputs = named(f.bytes, 3);
    for (ApxPB fields = f.bytes, *at = &fields; at; at = NULL)
      for (ApxPBField g; ApxPBNext(at, &g);) {
        if (g.wire != 2) continue;
        if (g.field == 2) in[ApxPBText(g.bytes, 1) ?: @""] = argument(ApxPBSub(g.bytes, 2));
        if (g.field == 4 && depth < kMostNested) [inner addObject:block(g.bytes, depth + 1)];
      }
    o.inputs = in, o.blocks = inner;
    [all addObject:o];
  }
  b.operations = all;
  return b;
}
static MLModelStructureProgram *program(ApxPB m) {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 2 || f.wire != 2) continue;
    ApxPB body = ApxPBSub(f.bytes, 2);
    MLModelStructureProgramFunction *one = [MLModelStructureProgramFunction new];
    one.inputs = named(body, 1), one.block = block(ApxMLActive(body), 0);
    all[ApxPBText(f.bytes, 1) ?: @""] = one;
  }
  MLModelStructureProgram *p = [MLModelStructureProgram new];
  p.functions = all;
  return p;
}
static MLModelStructureNeuralNetwork *network(ApxPB m) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 1 || f.wire != 2) continue;
    MLModelStructureNeuralNetworkLayer *l = [MLModelStructureNeuralNetworkLayer new];
    l.name = ApxPBText(f.bytes, 1) ?: @"", l.type = @"", l.inputNames = ApxPBTexts(f.bytes, 2), l.outputNames = ApxPBTexts(f.bytes, 3);
    for (ApxPB fields = f.bytes, *at = &fields; at; at = NULL)
      for (ApxPBField g; ApxPBNext(at, &g);)
        if (g.field >= 100 && g.wire == 2)
          for (size_t i = 0; i < sizeof kLayers / sizeof *kLayers; i++) if (kLayers[i].kind == g.field) l.type = @(kLayers[i].name);
    [all addObject:l];
  }
  MLModelStructureNeuralNetwork *n = [MLModelStructureNeuralNetwork new];
  n.layers = all;
  return n;
}
static MLModelStructure *structure(ApxPB m, int depth) {
  MLModelStructure *s = [MLModelStructure new];
  ApxPB sub;
  uint32_t kind = ApxMLKind(m, &sub);
  if (kind == 303 || kind == 403 || kind == 500) s.neuralNetwork = network(sub);
  if (kind == 502) s.program = program(sub), s->_function = ApxPBText(ApxPBSub(m, 2), 21);
  if (kind < 200 || kind > 202) return s;
  if (kind != 202) sub = ApxPBSub(sub, 1);
  NSMutableArray *all = [NSMutableArray array], *names = [ApxPBTexts(sub, 2) mutableCopy];
  for (ApxPBField f; depth < kMostNested && ApxPBNext(&sub, &f);) if (f.field == 1 && f.wire == 2) [all addObject:structure(f.bytes, depth + 1)];
  // UNDOCUMENTED: the names of models that have none in the file.
  while (names.count < all.count) [names addObject:@""];
  s.pipeline = [MLModelStructurePipeline new];
  s.pipeline.subModels = all, s.pipeline.subModelNames = names;
  return s;
}
@implementation MLModelStructure
+ (void)loadContentsOfURL:(NSURL *)url completionHandler:(void (^)(MLModelStructure *, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSError *e;
    MLModelAsset *a = [MLModelAsset modelAssetWithURL:url error:&e];
    if (a) [self loadModelAsset:a completionHandler:handler];
    else handler(nil, e);
  });
}
+ (void)loadModelAsset:(MLModelAsset *)asset completionHandler:(void (^)(MLModelStructure *, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSData *d = asset._apxData;
    ApxPB m = ApxPBOf(d), sub;
    BOOL good = ApxMLKind(m, &sub) != 0;
    handler(good ? structure(m, 0) : nil, good ? nil : ApxMLError(MLModelErrorGeneric, @"The file is not a model"));
  });
}
@end

// ---- Plans ----
@interface MLComputePlanCost ()
@property (assign, nonatomic) double weight;
@end
@interface MLComputePlanDeviceUsage ()
@property (copy, nonatomic) NSArray<id<MLComputeDeviceProtocol>> *supportedComputeDevices;
@property (strong, nonatomic) id<MLComputeDeviceProtocol> preferredComputeDevice;
@end
@implementation MLComputePlanCost
@end
@implementation MLComputePlanDeviceUsage
@end
typedef NSMutableDictionary<NSString *, MLModelStructureProgramValueType *> Types;
static MLModelStructureProgramValueType *given(MLModelStructureProgramOperation *o, NSString *key, Types *types) {
  MLModelStructureProgramBinding *b = o.inputs[key].bindings.firstObject;
  return b.value ? b.value->_type : b.name ? types[b.name] : nil;
}
static double side(MLModelStructureProgramValueType *t, NSInteger fromEnd) {
  NSInteger n = (NSInteger)(t ? t->_dims.count : 0);
  return fromEnd > 0 && n >= fromEnd ? t->_dims[(NSUInteger)(n - fromEnd)].doubleValue : 1;
}
// UNDOCUMENTED: how the cost is estimated. Here it is how many numbers are multiplied, or, where that is not the work, how many are read or written,
// whichever are more; what is made when the model is loaded costs nothing, and a loop is counted as if it went round once.
static double work(MLModelStructureProgramOperation *o, Types *types, NSMapTable *costs);
static double blockWork(MLModelStructureProgramBlock *b, Types *types, NSMapTable *costs) {
  double sum = 0;
  for (MLModelStructureProgramNamedValueType *n in b.inputs) types[n.name] = n.type;
  for (MLModelStructureProgramOperation *o in b.operations) sum += work(o, types, costs);
  return sum;
}
static double work(MLModelStructureProgramOperation *o, Types *types, NSMapTable *costs) {
  NSString *name = o.operatorName;
  double out = 0, in = 0, all = 0;
  for (MLModelStructureProgramNamedValueType *n in o.outputs) types[n.name] = n.type, out += n.type->_numbers;
  MLModelStructureProgramValueType *x = given(o, @"x", types), *w = given(o, @"weight", types);
  for (NSString *k in o.inputs)
    for (MLModelStructureProgramBinding *b in o.inputs[k].bindings) {
      MLModelStructureProgramValueType *t = b.value ? b.value->_type : types[b.name];
      if (t) in = MAX(in, t->_numbers);
    }
  if ([name isEqual:@"const"] || [name hasPrefix:@"constexpr_"]) all = 0;
  else if (o.blocks.count) for (MLModelStructureProgramBlock *b in o.blocks) all += blockWork(b, types, costs);
  else if ([name isEqual:@"conv"] && w) all = out * w->_numbers / side(w, (NSInteger)w->_dims.count);
  else if ([name isEqual:@"conv_transpose"] && x && w) all = x->_numbers * w->_numbers / side(w, (NSInteger)w->_dims.count);
  else if ([name isEqual:@"linear"]) all = out * side(w, 1);
  else if ([name isEqual:@"matmul"]) {  // what is multiplied over is in both, but not in what comes out
    MLModelStructureProgramValueType *y = given(o, @"y", types);
    double both = side(x, 1) * side(x, 2) * side(y, 1) * side(y, 2), edges = side(o.outputs.firstObject.type, 1) * side(o.outputs.firstObject.type, 2);
    all = out * sqrt(MAX(both / edges, 1));
  } else if ([name isEqual:@"scaled_dot_product_attention"]) all = 2 * out * side(given(o, @"key", types), 2);
  else if ([@[ @"lstm", @"gru", @"rnn" ] containsObject:name]) {
    MLModelStructureProgramValueType *ih = given(o, @"weight_ih", types), *hh = given(o, @"weight_hh", types);
    all = side(x, 3) * side(x, 2) * ((ih ? ih->_numbers : 0) + (hh ? hh->_numbers : 0));
  } else all = MAX(out, in);
  if (!isfinite(all)) all = 0;
  [costs setObject:@(all) forKey:o];
  return all;
}
@implementation MLComputePlan {
  NSMapTable *_costs;  // of the operations of the functions that run
  double _all;
  MLComputePlanDeviceUsage *_usage;
}
static double modelWork(MLModelStructure *s, NSString *function, NSMapTable *costs) {
  double sum = 0;
  for (MLModelStructure *one in s.pipeline.subModels) sum += modelWork(one, nil, costs);
  MLModelStructureProgramFunction *f = s.program.functions[function ?: (s->_function.length ? s->_function : @"main")];
  if (!f) return sum;
  Types *types = [NSMutableDictionary dictionary];
  for (MLModelStructureProgramNamedValueType *n in f.inputs) types[n.name] = n.type;
  return sum + blockWork(f.block, types, costs);
}
+ (void)loadContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)c completionHandler:(void (^)(MLComputePlan *, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSError *e;
    MLModelAsset *a = [MLModelAsset modelAssetWithURL:url error:&e];
    if (a) [self loadModelAsset:a configuration:c completionHandler:handler];
    else handler(nil, e);
  });
}
+ (void)loadModelAsset:(MLModelAsset *)asset configuration:(MLModelConfiguration *)c completionHandler:(void (^)(MLComputePlan *, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSError *e;
    if (![asset _apxModel:c checking:YES error:&e]) return handler(nil, e);  // there is no plan for what does not run
    [MLModelStructure loadModelAsset:asset completionHandler:^(MLModelStructure *s, NSError *bad) {
      if (!s) return handler(nil, bad);
      MLComputePlan *p = [self new];
      p->_modelStructure = s, p->_costs = [NSMapTable strongToStrongObjectsMapTable];
      p->_all = modelWork(s, c.functionName, p->_costs);
      p->_usage = [MLComputePlanDeviceUsage new];
      p->_usage.supportedComputeDevices = MLAllComputeDevices(), p->_usage.preferredComputeDevice = p->_usage.supportedComputeDevices.firstObject;
      handler(p, nil);
    }];
  });
}
- (MLComputePlanCost *)estimatedCostOfMLProgramOperation:(MLModelStructureProgramOperation *)o {
  NSNumber *n = [_costs objectForKey:o];
  if (!n) return nil;
  MLComputePlanCost *c = [MLComputePlanCost new];
  c.weight = _all > 0 ? MIN(n.doubleValue / _all, 1) : 0;
  return c;
}
- (MLComputePlanDeviceUsage *)computeDeviceUsageForMLProgramOperation:(MLModelStructureProgramOperation *)o { return [_costs objectForKey:o] ? _usage : nil; }
static BOOL has(MLModelStructure *s, MLModelStructureNeuralNetworkLayer *l) {
  for (MLModelStructure *one in s.pipeline.subModels) if (has(one, l)) return YES;
  return [s.neuralNetwork.layers indexOfObjectIdenticalTo:l] != NSNotFound && s.neuralNetwork;
}
- (MLComputePlanDeviceUsage *)computeDeviceUsageForNeuralNetworkLayer:(MLModelStructureNeuralNetworkLayer *)l { return has(_modelStructure, l) ? _usage : nil; }
@end
