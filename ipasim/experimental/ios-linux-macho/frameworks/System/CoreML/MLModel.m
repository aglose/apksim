#import "ML_Private.h"

static NSString *const kStored = @"apksim.mlmodel";  // in a compiled model's folder: the model as it came
enum { kMostNested = 8 };
static id fail(NSError **error, MLModelError code, NSString *what) {
  if (error) *error = ApxMLError(code, what);
  return nil;
}

@implementation ApxMLLearner
@end
@implementation ApxMLAbout
@end

// ---- Making ----
static ApxMLRun make(ApxPB m, MLModelDescription **description, ApxMLAbout *about, int depth, NSString **wrong);
static ApxMLFeatures *worked(NSArray *runs, NSArray<MLModelDescription *> *all, NSUInteger n, ApxMLFeatures *in, NSString **why) {  // through the first n models of a pipeline
  NSMutableDictionary *pool = [in mutableCopy];
  for (NSUInteger i = 0; i < n; i++) {
    for (MLFeatureDescription *f in all[i]._apxInputs)
      if (!pool[f.name] && !f.optional) {
        *why = [f.name stringByAppendingString:@" is made by no model of the pipeline"];
        return nil;
      }
    ApxMLFeatures *out = ((ApxMLRun)runs[i])(pool, why);
    if (!out) return nil;
    [pool addEntriesFromDictionary:out];
  }
  return pool;
}
static ApxMLRun pipeline(ApxPB m, MLModelDescription *d, ApxMLAbout *about, int depth, NSString **wrong) {
  NSMutableArray *runs = [NSMutableArray array], *all = [NSMutableArray array];
  NSArray *labels = nil;
  ApxPB models = m;
  ApxMLLearner *learner = about->learner;
  NSUInteger count = 0;
  for (ApxPBField f; ApxPBNext(&m, &f);) count += f.field == 1 && f.wire == 2;
  for (ApxPBField f; ApxPBNext(&models, &f);) {
    if (f.field != 1 || f.wire != 2) continue;
    MLModelDescription *each;
    about->learner = runs.count == count - 1 ? learner : nil;  // only the last one learns
    ApxMLRun run = make(f.bytes, &each, about, depth + 1, wrong);
    about->learner = learner;
    if (!run) return nil;
    [runs addObject:run], [all addObject:each];
    if (each.classLabels) labels = each.classLabels;
  }
  if (!runs.count) *wrong = @"The pipeline is empty";
  if (!runs.count) return nil;
  [d _apxLabels:labels updatable:d.isUpdatable];
  if (d.isUpdatable) [d _apxParametersOf:all.lastObject];
  if (learner && learner->learn) {
    BOOL (^learn)(NSArray<ApxMLFeatures *> *, NSDictionary *, double *, NSString **) = learner->learn;
    learner->learn = ^BOOL(NSArray<ApxMLFeatures *> *examples, NSDictionary *parameters, double *loss, NSString **why) {
      NSMutableArray *ready = [NSMutableArray array];
      for (ApxMLFeatures *one in examples) {
        ApxMLFeatures *in = worked(runs, all, runs.count - 1, one, why);
        if (!in) return NO;
        [ready addObject:in];
      }
      return learn(ready, parameters, loss, why);
    };
  }
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) { return worked(runs, all, runs.count, in, why); };
}
uint32_t ApxMLKind(ApxPB m, ApxPB *sub) {
  uint32_t kind = 0;
  *sub = (ApxPB){0};
  for (ApxPBField f; ApxPBNext(&m, &f);) if (f.field >= 200 && f.wire == 2) kind = f.field, *sub = f.bytes;
  return kind;
}
static ApxMLRun make(ApxPB m, MLModelDescription **description, ApxMLAbout *how, int depth, NSString **wrong) {
  ApxPB about, sub;
  uint32_t kind = ApxMLKind(m, &sub);
  *wrong = @"The file is not a model";
  if (depth > kMostNested || !ApxPBHas(m, 2, &about) || ApxPBInt(m, 1, 0) < 1) return nil;
  MLModelDescription *d = *description = [[MLModelDescription alloc] initApxMessage:about function:how->function];
  [d _apxLabels:kind >= 400 && kind < 500 ? ApxMLLabels(sub) : nil updatable:ApxPBInt(m, 10, 0) != 0];
  *wrong = nil;
  ApxMLRun run;
  if (kind == 200 || kind == 201) run = pipeline(ApxPBSub(sub, 1), d, how, depth, wrong);
  else if (kind == 202) run = pipeline(sub, d, how, depth, wrong);
  else if (kind == 303 || kind == 403 || kind == 500) run = ApxMLMakeNetwork(kind, sub, d, how, wrong);
  else if (kind == 502) {
    ApxMLAbout *own = how;
    if (!how->function.length && ApxPBText(about, 21).length) own = [ApxMLAbout new], own->files = how->files, own->checking = how->checking, own->function = ApxPBText(about, 21);
    run = ApxMLMakeProgram(sub, d, own, wrong);
  } else if (kind == 555) run = ApxMLMakeCustom(sub, d, how, wrong);
  else run = ApxMLMakeSimple(kind, sub, d, how, wrong);
  if (!run && !*wrong) {
    if (kind) apx_gap([NSString stringWithFormat:@"CoreML: a model of kind %u does not run (2000 and up: Apple's own)", kind].UTF8String);
    *wrong = [NSString stringWithFormat:@"This Core ML does not run models of the kind %u", kind];
  }
  // What a model has learnt is written into the message that it lies in.
  if (run && how->learner && how->learner->result) {
    NSData *(^inner)(void) = how->learner->result;
    BOOL last = kind == 200 || kind == 201 || kind == 202;
    NSUInteger models = 0;
    for (ApxPB all = kind == 202 ? sub : ApxPBSub(sub, 1), *at = last ? &all : NULL; at; at = NULL) for (ApxPBField f; ApxPBNext(at, &f);) models += f.field == 1 && f.wire == 2;
    how->learner->result = ^NSData * {
      return ApxPBChanged(m, ^NSData *(ApxPBField f) {
        if (f.field != kind) return nil;
        if (!last) return inner();
        __block NSUInteger left = models;
        NSData *(^line)(ApxPB) = ^NSData *(ApxPB p) { return ApxPBChanged(p, ^NSData *(ApxPBField g) { return g.field == 1 && !--left ? inner() : nil; }); };
        return kind == 202 ? line(f.bytes) : ApxPBChanged(f.bytes, ^NSData *(ApxPBField g) { return g.field == 1 ? line(g.bytes) : nil; });
      });
    };
  }
  return run;
}

// ---- Models of the app's own ----
NSDictionary<NSString *, id> *ApxMLOwnParameters(ApxPB m, uint32_t field) {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != field || f.wire != 2) continue;
    NSString *key = ApxPBText(f.bytes, 1) ?: @"";
    ApxPB v = ApxPBSub(f.bytes, 2);
    for (ApxPBField g; ApxPBNext(&v, &g);) {
      if (g.field == 10) all[key] = @(ApxPBReal(ApxPBSub(f.bytes, 2), 10, 0));
      if (g.field == 20) all[key] = ApxPBText(ApxPBSub(f.bytes, 2), 20) ?: @"";
      if (g.field == 30) all[key] = @((int)g.number);
      if (g.field == 40) all[key] = @((long long)g.number);
      if (g.field == 50) all[key] = @((BOOL)(g.number != 0));
      if (g.field == 60) all[key] = [NSData dataWithBytes:g.bytes.at length:(NSUInteger)(g.bytes.end - g.bytes.at)];
    }
  }
  return all;
}
Class ApxMLOwnClass(ApxPB m, Protocol *p, ApxMLAbout *about, MLModelError code, NSString **wrong) {
  NSString *name = ApxPBText(m, 10) ?: @"";
  Class c = NSClassFromString(name);
  if (about->checking || [c conformsToProtocol:p]) return c ?: NSObject.class;
  about->code = code;
  *wrong = [NSString stringWithFormat:@"The model wants a class %@ of the app that conforms to %@", name, NSStringFromProtocol(p)];
  return Nil;
}
ApxMLRun ApxMLMakeCustom(ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong) {
  Class c = ApxMLOwnClass(m, @protocol(MLCustomModel), about, MLModelErrorCustomModel, wrong);
  if (!c) return nil;
  if (about->checking) return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) { return nil; };
  NSError *e;
  id<MLCustomModel> own = [[c alloc] initWithModelDescription:d parameterDictionary:ApxMLOwnParameters(m, 30) error:&e];
  if (!own) {
    about->code = MLModelErrorCustomModel;
    *wrong = e.localizedDescription ?: @"The app's own model cannot be made";
    return nil;
  }
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSError *problem;
    MLDictionaryFeatureProvider *given = [[MLDictionaryFeatureProvider alloc] initWithDictionary:in error:&problem];
    id<MLFeatureProvider> made = given ? [own predictionFromFeatures:given options:[MLPredictionOptions new] error:&problem] : nil;
    if (!made) {
      *why = problem.localizedDescription ?: @"The app's own model does not run";
      return nil;
    }
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *n in made.featureNames) out[n] = [made featureValueForName:n];
    return out;
  };
}

// Nothing here is made for one shape or one speed beforehand, so what an app expects of its model changes nothing.
@implementation MLOptimizationHints
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)z {
  MLOptimizationHints *h = [[self.class allocWithZone:z] init];
  h.reshapeFrequency = _reshapeFrequency, h.specializationStrategy = _specializationStrategy;
  return h;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _reshapeFrequency = [c decodeIntegerForKey:@"reshape"], _specializationStrategy = [c decodeIntegerForKey:@"strategy"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInteger:_reshapeFrequency forKey:@"reshape"], [c encodeInteger:_specializationStrategy forKey:@"strategy"]; }
@end
@implementation MLModelConfiguration
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _computeUnits = MLComputeUnitsAll, _optimizationHints = [MLOptimizationHints new];
  return self;
}
- (id)copyWithZone:(NSZone *)z {
  MLModelConfiguration *c = [[self.class allocWithZone:z] init];
  for (NSString *k in @[ @"modelDisplayName", @"computeUnits", @"allowLowPrecisionAccumulationOnGPU", @"preferredMetalDevice", @"parameters", @"functionName", @"optimizationHints" ]) [c setValue:[self valueForKey:k] forKey:k];
  return c;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  _modelDisplayName = [c decodeObjectOfClass:NSString.class forKey:@"name"];
  _functionName = [c decodeObjectOfClass:NSString.class forKey:@"function"];
  _computeUnits = [c decodeIntegerForKey:@"units"];
  _allowLowPrecisionAccumulationOnGPU = [c decodeBoolForKey:@"low"];
  _optimizationHints = [c decodeObjectOfClass:MLOptimizationHints.class forKey:@"hints"] ?: _optimizationHints;
  _parameters = [c decodeObjectOfClasses:[NSSet setWithObjects:NSDictionary.class, MLParameterKey.class, NSNumber.class, NSString.class, nil] forKey:@"parameters"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_modelDisplayName forKey:@"name"];
  [c encodeObject:_functionName forKey:@"function"];
  [c encodeInteger:_computeUnits forKey:@"units"];
  [c encodeBool:_allowLowPrecisionAccumulationOnGPU forKey:@"low"];
  [c encodeObject:_optimizationHints forKey:@"hints"];
  [c encodeObject:_parameters forKey:@"parameters"];
}
@end
@implementation MLPredictionOptions
- (instancetype)init {
  if ((self = [super init])) _outputBackings = @{};
  return self;
}
@end
@implementation MLCPUComputeDevice
@end
// Apps ask what kind of device one is: there is never one of these.
@implementation MLGPUComputeDevice
@end
@implementation MLNeuralEngineComputeDevice
@end
NSArray<id<MLComputeDeviceProtocol>> *MLAllComputeDevices(void) { return @[ [MLCPUComputeDevice new] ]; }

// ---- Models ----
static NSString *const kModelPath = @"@model_path";
// A file that a program names, in the folder of the compiled model.
static ApxMLFile filesIn(NSURL *folder) {
  if (!folder) return nil;
  NSMutableDictionary<NSString *, NSData *> *seen = [NSMutableDictionary dictionary];
  return ^NSData *(NSString *name) {
    NSString *path = [name hasPrefix:kModelPath] ? [name substringFromIndex:kModelPath.length] : name;
    if ([path.pathComponents containsObject:@".."]) return nil;
    @synchronized(seen) {  // models of one asset are made at the same time
      if (!seen[name]) seen[name] = [NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:path] options:NSDataReadingMappedIfSafe error:NULL];
      return seen[name];
    }
  };
}
@interface MLModelAsset () {
@public
  NSData *_data;
  NSURL *_folder;
  ApxMLFile _files;
}
@end
NSData *ApxMLCompiled(NSURL *url, NSError **error) {
  NSData *d = url.isFileURL ? [NSData dataWithContentsOfURL:[url URLByAppendingPathComponent:kStored] options:NSDataReadingMappedIfSafe error:NULL] : nil;
  if (d) return d;
  BOOL folder = NO;
  if (![NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&folder]) return fail(error, MLModelErrorIO, [NSString stringWithFormat:@"There is no model at %@", url.path]);
  if (!folder) return fail(error, MLModelErrorIO, @"A model has to be compiled before it is loaded: MLModel's compileModelAtURL:");
  apx_gap("CoreML: a model that Xcode compiled is of a layout that is not public: only one that the app compiles itself (compileModelAtURL:) loads");
  return fail(error, MLModelErrorIO, @"This compiled model is of a layout that is not known here");
}
static void later(void (^work)(void)) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), work); }
@implementation MLModelAsset
+ (instancetype)_apx:(NSData *)d folder:(NSURL *)folder files:(ApxMLFile)files {
  MLModelAsset *a = d ? [self new] : nil;
  if (a) a->_data = d, a->_folder = folder, a->_files = files ?: filesIn(folder);
  return a;
}
- (NSData *)_apxData { return _data; }
- (MLModel *)_apxModel:(MLModelConfiguration *)c checking:(BOOL)checking error:(NSError **)error {
  ApxMLAbout *about = [ApxMLAbout new];
  about->files = _files, about->checking = checking;
  return [[MLModel alloc] initApx:_data files:_folder configuration:c about:about error:error];
}
+ (instancetype)modelAssetWithSpecificationData:(NSData *)d error:(NSError **)error { return [self modelAssetWithSpecificationData:d blobMapping:@{} error:error]; }
+ (instancetype)modelAssetWithSpecificationData:(NSData *)d blobMapping:(NSDictionary<NSURL *, NSData *> *)blobs error:(NSError **)error {
  NSMutableDictionary *named = [NSMutableDictionary dictionary];
  for (NSURL *u in blobs) named[u.relativeString.stringByRemovingPercentEncoding ?: @""] = [blobs[u] copy];
  // UNDOCUMENTED: how a location goes with the name in the program. The same text, or a path that ends like it.
  MLModelAsset *a = [self _apx:[d copy] folder:nil files:^NSData *(NSString *name) {
    if (named[name]) return named[name];
    NSString *path = [name hasPrefix:kModelPath] ? [name substringFromIndex:kModelPath.length] : [@"/" stringByAppendingString:name];
    for (NSString *n in named) if ([[@"/" stringByAppendingString:n] hasSuffix:path]) return named[n];
    return nil;
  }];
  return [a _apxModel:[MLModelConfiguration new] checking:YES error:error] ? a : nil;
}
+ (instancetype)modelAssetWithURL:(NSURL *)url error:(NSError **)error { return [self _apx:ApxMLCompiled(url, error) folder:url files:nil]; }
- (void)modelDescriptionWithCompletionHandler:(void (^)(MLModelDescription *, NSError *))handler { [self modelDescriptionOfFunctionNamed:@"" completionHandler:handler]; }
- (void)modelDescriptionOfFunctionNamed:(NSString *)name completionHandler:(void (^)(MLModelDescription *, NSError *))handler {
  later(^{
    NSError *e;
    MLModelConfiguration *c = [MLModelConfiguration new];
    c.functionName = name.length ? name : nil;
    MLModel *m = [self _apxModel:c checking:YES error:&e];
    handler(m.modelDescription, m ? nil : e);
  });
}
- (void)functionNamesWithCompletionHandler:(void (^)(NSArray<NSString *> *, NSError *))handler {
  later(^{
    NSMutableArray *names = [NSMutableArray array];
    ApxPB m = ApxPBOf(self->_data), about = ApxPBSub(m, 2), program = ApxPBSub(m, 502);
    for (ApxPBField f; ApxPBNext(&about, &f);) if (f.field == 20 && f.wire == 2) [names addObject:ApxPBText(f.bytes, 1) ?: @""];
    if (!names.count) for (ApxPBField f; ApxPBNext(&program, &f);) if (f.field == 2 && f.wire == 2) [names addObject:ApxPBText(f.bytes, 1) ?: @""];
    handler([names sortedArrayUsingSelector:@selector(compare:)], nil);
  });
}
@end
@implementation MLState {
@public
  ApxMLStates *_states;
  MLModelDescription *_about;
  NSLock *_lock;  // a prediction with the state has it to itself
}
- (void)getMultiArrayForStateNamed:(NSString *)name handler:(void (NS_NOESCAPE ^)(MLMultiArray *))handler {
  MLStateConstraint *c = _about.stateDescriptionsByName[name].stateConstraint;
  MLMultiArray *a = c ? [[MLMultiArray alloc] initWithShape:c.bufferShape dataType:c.dataType error:NULL] : nil;
  if (!a) [NSException raise:NSInvalidArgumentException format:@"The model has no state %@", name];
  [_lock lock];
  [_about _apxCopy:_states name:name array:a back:NO];
  handler(a);
  [_about _apxCopy:_states name:name array:a back:YES];
  [_lock unlock];
}
@end

@implementation MLModel {
  ApxMLRun _run;
  NSData *_data;    // what the messages point into
  NSURL *_folder;  // where the other files of the model are, when it has a folder
}
+ (NSArray<id<MLComputeDeviceProtocol>> *)availableComputeDevices { return MLAllComputeDevices(); }
- (instancetype)initApx:(NSData *)data files:(NSURL *)folder configuration:(MLModelConfiguration *)configuration about:(ApxMLAbout *)about error:(NSError **)error {
  if (!(self = [super init])) return nil;
  NSString *wrong;
  MLModelDescription *d;
  _data = data, _folder = folder;
  _configuration = [configuration copy];
  if (!about) about = [ApxMLAbout new];
  if (!about->files) about->files = filesIn(folder);
  about->parameters = configuration.parameters, about->function = configuration.functionName;
  _run = make(ApxPBOf(data), &d, about, 0, &wrong);
  _modelDescription = d;
  return _run ? self : fail(error, about->code, wrong ?: @"The file is not a model");
}
+ (instancetype)modelWithContentsOfURL:(NSURL *)url error:(NSError **)error { return [self modelWithContentsOfURL:url configuration:[MLModelConfiguration new] error:error]; }
+ (instancetype)modelWithContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration error:(NSError **)error {
  NSData *d = ApxMLCompiled(url, error);
  return d ? [[self alloc] initApx:d files:url configuration:configuration about:nil error:error] : nil;
}
+ (void)loadContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)c completionHandler:(void (^)(MLModel *, NSError *))handler {
  later(^{
    NSError *e;
    MLModel *m = [self modelWithContentsOfURL:url configuration:c error:&e];
    handler(m, m ? nil : e);
  });
}
+ (void)loadModelAsset:(MLModelAsset *)asset configuration:(MLModelConfiguration *)c completionHandler:(void (^)(MLModel *, NSError *))handler {
  later(^{
    NSError *e;
    MLModel *m = [asset _apxModel:c checking:NO error:&e];
    handler(m, m ? nil : e);
  });
}
// A package (coremltools' ModelPackage): a manifest that names its items, which lie in "Data". Gives the model, and the folder with the files that go with it.
static NSURL *unpacked(NSURL *url, NSMutableArray<NSString *> *items, NSError **error) {
  NSData *d = [NSData dataWithContentsOfURL:[url URLByAppendingPathComponent:@"Manifest.json"]];
  NSDictionary *manifest = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil, *all = [manifest isKindOfClass:NSDictionary.class] ? manifest[@"itemInfoEntries"] : nil;
  if (![all isKindOfClass:NSDictionary.class]) return fail(error, MLModelErrorIO, @"The model package has no manifest");
  NSString *version = manifest[@"fileFormatVersion"], *root = manifest[@"rootModelIdentifier"];
  if (![version isKindOfClass:NSString.class] || version.integerValue != 1) return fail(error, MLModelErrorIO, @"The model package is of another version than this Core ML knows");
  NSString *(^pathOf)(id) = ^NSString *(id item) {
    NSString *path = [item isKindOfClass:NSDictionary.class] ? item[@"path"] : nil;
    return [path isKindOfClass:NSString.class] && path.length && !path.isAbsolutePath && ![path.pathComponents containsObject:@".."] ? path : nil;
  };
  NSString *model = [root isKindOfClass:NSString.class] ? pathOf(all[root]) : nil, *folder = model.stringByDeletingLastPathComponent;
  if (!model) return fail(error, MLModelErrorIO, @"The model package names no model");
  for (NSString *k in all) {
    NSString *path = pathOf(all[k]);
    if (!path) return fail(error, MLModelErrorIO, @"The model package names a file that it cannot have");
    if (path != model && ![path isEqual:model] && (!folder.length || [path hasPrefix:[folder stringByAppendingString:@"/"]])) [items addObject:folder.length ? [path substringFromIndex:folder.length + 1] : path];
  }
  return [[url URLByAppendingPathComponent:@"Data"] URLByAppendingPathComponent:model];
}
+ (NSURL *)compileModelAtURL:(NSURL *)url error:(NSError **)error {
  NSError *io;
  NSMutableArray<NSString *> *items = [NSMutableArray array];
  BOOL package = [url.pathExtension.lowercaseString isEqual:@"mlpackage"];
  NSURL *from = package ? unpacked(url, items, error) : url;
  if (!from) return nil;
  NSData *d = [NSData dataWithContentsOfURL:from options:NSDataReadingMappedIfSafe error:&io];
  if (!d) return fail(error, MLModelErrorIO, io.localizedDescription ?: @"The model cannot be read");
  ApxMLAbout *about = [ApxMLAbout new];
  about->checking = YES, about->files = package ? filesIn(from.URLByDeletingLastPathComponent) : nil;
  MLModel *m = [[MLModel alloc] initApx:d files:nil configuration:[MLModelConfiguration new] about:about error:error];
  if (!m) return nil;
  NSURL *folder = [[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString]
      URLByAppendingPathComponent:[url.lastPathComponent.stringByDeletingPathExtension stringByAppendingPathExtension:@"mlmodelc"] isDirectory:YES];
  if (![m writeToURL:folder error:error]) return nil;
  for (NSString *path in items) {
    NSURL *to = [folder URLByAppendingPathComponent:path];
    [NSFileManager.defaultManager createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![NSFileManager.defaultManager copyItemAtURL:[from.URLByDeletingLastPathComponent URLByAppendingPathComponent:path] toURL:to error:&io]) return fail(error, MLModelErrorIO, io.localizedDescription ?: @"The model cannot be written");
  }
  return folder;
}
// UNDOCUMENTED: what is there already is written over.
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error {
  NSError *io;
  if ([NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:&io] && [_data writeToURL:[url URLByAppendingPathComponent:kStored] options:NSDataWritingAtomic error:&io]) return YES;
  return fail(error, MLModelErrorIO, io.localizedDescription ?: @"The model cannot be written") != nil;
}
+ (void)compileModelAtURL:(NSURL *)url completionHandler:(void (^)(NSURL *, NSError *))handler {
  later(^{
    NSError *e;
    NSURL *u = [self compileModelAtURL:url error:&e];
    handler(u, u ? nil : e);
  });
}

// ---- Predictions ----
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input error:(NSError **)error { return [self predictionFromFeatures:input options:[MLPredictionOptions new] error:error]; }
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input options:(MLPredictionOptions *)options error:(NSError **)error { return [self _apxPredict:input state:nil options:options error:error]; }
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input usingState:(MLState *)state error:(NSError **)error { return [self predictionFromFeatures:input usingState:state options:[MLPredictionOptions new] error:error]; }
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input usingState:(MLState *)state options:(MLPredictionOptions *)options error:(NSError **)error {
  if (state) [state->_lock lock];
  id<MLFeatureProvider> out = [self _apxPredict:input state:state options:options error:error];
  if (state) [state->_lock unlock];
  return out;
}
- (void)predictionFromFeatures:(id<MLFeatureProvider>)input usingState:(MLState *)state options:(MLPredictionOptions *)options completionHandler:(void (^)(id<MLFeatureProvider>, NSError *))handler {
  later(^{
    NSError *e;
    id<MLFeatureProvider> out = [self predictionFromFeatures:input usingState:state options:options error:&e];
    handler(out, out ? nil : e);
  });
}
- (MLState *)newState {
  MLState *s = [MLState new];
  s->_states = [ApxMLStates new], s->_about = _modelDescription, s->_lock = [NSLock new];
  s->_states->all = [NSMutableDictionary dictionary];
  for (NSString *n in _modelDescription.stateDescriptionsByName) s->_states->all[n] = [_modelDescription _apxHeld:n why:NULL];
  return s;
}
- (id<MLFeatureProvider>)_apxPredict:(id<MLFeatureProvider>)input state:(MLState *)state options:(MLPredictionOptions *)options error:(NSError **)error {
  NSMutableDictionary *in = [NSMutableDictionary dictionary], *out = [NSMutableDictionary dictionary];
  for (MLFeatureDescription *f in _modelDescription._apxInputs) {
    MLFeatureValue *v = [input featureValueForName:f.name];
    if (v.type == MLFeatureTypeInt64 && f.type == MLFeatureTypeDouble && !v.undefined) v = [MLFeatureValue featureValueWithDouble:(double)v.int64Value];
    if (!v && f.optional) continue;
    NSString *wrong = v ? [f _apxWrong:v] : [NSString stringWithFormat:@"The feature %@ is missing", f.name];
    if (wrong) return fail(error, MLModelErrorFeatureType, wrong);
    in[f.name] = v;
  }
  if (state) in[kApxMLStates] = state->_states;
  NSString *wrong;
  ApxMLFeatures *made = _run(in, &wrong);
  if (!made) return fail(error, MLModelErrorGeneric, wrong ?: @"The model does not run");
  for (MLFeatureDescription *f in _modelDescription._apxOutputs) {
    MLFeatureValue *v = made[f.name];
    if (!v) return fail(error, MLModelErrorGeneric, [NSString stringWithFormat:@"The model does not make its output %@", f.name]);
    id own = options.outputBackings[f.name];
    if ([own isKindOfClass:MLMultiArray.class] && [[own shape] isEqual:v.multiArrayValue.shape]) {
      [v.multiArrayValue transferToMultiArray:own];
      v = [MLFeatureValue featureValueWithMultiArray:own];
    }
    out[f.name] = v;
  }
  return [[MLDictionaryFeatureProvider alloc] initWithDictionary:out error:error];
}
- (void)predictionFromFeatures:(id<MLFeatureProvider>)input completionHandler:(void (^)(id<MLFeatureProvider>, NSError *))handler {
  [self predictionFromFeatures:input options:[MLPredictionOptions new] completionHandler:handler];
}
- (void)predictionFromFeatures:(id<MLFeatureProvider>)input options:(MLPredictionOptions *)options completionHandler:(void (^)(id<MLFeatureProvider>, NSError *))handler {
  later(^{
    NSError *e;
    id<MLFeatureProvider> out = [self predictionFromFeatures:input options:options error:&e];
    handler(out, out ? nil : e);
  });
}
- (id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)batch error:(NSError **)error { return [self predictionsFromBatch:batch options:[MLPredictionOptions new] error:error]; }
- (id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)batch options:(MLPredictionOptions *)options error:(NSError **)error {
  NSMutableArray *all = [NSMutableArray array];
  for (NSInteger i = 0; i < batch.count; i++) {
    id<MLFeatureProvider> out = [self predictionFromFeatures:[batch featuresAtIndex:i] options:options error:error];
    if (!out) return nil;
    [all addObject:out];
  }
  return [[MLArrayBatchProvider alloc] initWithFeatureProviderArray:all];
}
- (id)parameterValueForKey:(MLParameterKey *)key error:(NSError **)error {
  id v = _configuration.parameters[key] ?: [_modelDescription.parameterDescriptionsByKey[key] defaultValue];
  return v ?: fail(error, MLModelErrorParameters, [NSString stringWithFormat:@"The model has no parameter %@", key]);
}
@end
