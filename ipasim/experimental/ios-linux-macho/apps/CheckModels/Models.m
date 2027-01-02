// Values, and the models that are no networks. Each answer was worked out by hand from the formulas of the published format.
#import "Check.h"
#import "Proto.h"

static NSArray *labels(NSArray *names) {
  NSMutableArray *all = [NSMutableArray array];
  for (id n in names) [all addObject:[n isKindOfClass:NSString.class] ? T(1, n) : V(1, [n longLongValue])];
  return all;
}
#define OUT(m, ...) [ask(m, __VA_ARGS__) featureValueForName:@"y"]

void checkValues(void) {
  NSError *e;
  MLMultiArray *a = [[MLMultiArray alloc] initWithShape:@[ @2, @3 ] dataType:MLMultiArrayDataTypeFloat32 error:&e];
  NEED(a != nil);
  SAME(a.strides, (@[ @3, @1 ]));
  CHECK(a.count == 6 && [a[5] isEqual:@0]);
  a[@[ @1, @2 ]] = @2.5;
  NEAR(a[5].doubleValue, 2.5, 0);
  NEAR(((float *)a.dataPointer)[5], 2.5, 0);
  __block NSInteger size = 0;
  [a getBytesWithHandler:^(const void *b, NSInteger n) { size = n; }];
  CHECK(size == 24);
  CHECK(![[MLMultiArray alloc] initWithShape:@[ @-1 ] dataType:MLMultiArrayDataTypeFloat32 error:&e] && [e.domain isEqual:MLModelErrorDomain]);
  CHECK(![[MLMultiArray alloc] initWithShape:@[ @(1LL << 40), @(1LL << 40) ] dataType:MLMultiArrayDataTypeFloat32 error:&e]);
  @try {
    (void)a[6];
    CHECK(NO);
  } @catch (NSException *x) { SAME(x.name, NSRangeException); }

  static int32_t raw[] = {1, 2, 9, 3, 4, 9};
  __block BOOL freed = NO;
  @autoreleasepool {
    MLMultiArray *b = [[MLMultiArray alloc] initWithDataPointer:raw shape:@[ @2, @2 ] dataType:MLMultiArrayDataTypeInt32 strides:@[ @3, @1 ] deallocator:^(void *p) { freed = p == raw; } error:&e];
    CHECK([b[2] isEqual:@3] && b.count == 4);
    MLMultiArray *c = [MLMultiArray multiArrayByConcatenatingMultiArrays:@[ b, b ] alongAxis:1 dataType:MLMultiArrayDataTypeDouble];
    SAME(c.shape, (@[ @2, @4 ]));
    CHECK(near(c, @[ @1, @2, @1, @2, @3, @4, @3, @4 ]));
    MLMultiArray *half = [[MLMultiArray alloc] initWithShape:@[ @2, @2 ] dataType:MLMultiArrayDataTypeFloat16 error:NULL];
    [b transferToMultiArray:half];
    CHECK(near(half, @[ @1, @2, @3, @4 ]));
    NSData *d = [NSKeyedArchiver archivedDataWithRootObject:b requiringSecureCoding:YES error:&e];
    SAME([NSKeyedUnarchiver unarchivedObjectOfClass:MLMultiArray.class fromData:d error:&e], b);
  }
  CHECK(freed);

  MLFeatureValue *v = [MLFeatureValue featureValueWithDouble:1.5];
  CHECK(v.type == MLFeatureTypeDouble && v.doubleValue == 1.5 && v.int64Value == 0 && !v.multiArrayValue && !v.undefined);
  SAME(v, [MLFeatureValue featureValueWithDouble:1.5]);
  CHECK([MLFeatureValue undefinedFeatureValueWithType:MLFeatureTypeString].undefined);
  NSKeyedArchiver *odd = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  [odd encodeObject:@"a text" forKey:@"value"];
  [odd encodeInteger:MLFeatureTypeMultiArray forKey:@"type"];
  CHECK(![[MLFeatureValue alloc] initWithCoder:[[NSKeyedUnarchiver alloc] initForReadingFromData:odd.encodedData error:NULL]]);
  CHECK(![MLFeatureValue featureValueWithDictionary:@{@"a" : @1, @2 : @2} error:&e] && e.code == MLModelErrorFeatureType);
  MLDictionaryFeatureProvider *p = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"i" : @3, @"d" : @3.5, @"s" : @"x", @"a" : a} error:&e];
  CHECK(p[@"i"].type == MLFeatureTypeInt64 && p[@"d"].type == MLFeatureTypeDouble && p[@"s"].type == MLFeatureTypeString && p[@"a"].multiArrayValue == a && p.featureNames.count == 4);
  CHECK(![[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : NSDate.date} error:&e]);
  MLArrayBatchProvider *batch = [[MLArrayBatchProvider alloc] initWithDictionary:@{@"x" : @[ @1, @2 ], @"y" : @[ @3, @4 ]} error:&e];
  CHECK(batch.count == 2 && [[batch featuresAtIndex:1] featureValueForName:@"y"].int64Value == 4);
  CHECK([MLSequence sequenceWithStringArray:@[ @"a" ]].type == MLFeatureTypeString && [MLSequence emptySequenceWithType:MLFeatureTypeInt64].int64Values.count == 0);

  UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 4) format:({ UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new]; f.scale = 1; f; })];
  UIImage *i = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.redColor setFill];
    UIRectFill(CGRectMake(0, 0, 4, 4));
    [UIColor.blueColor setFill];
    UIRectFill(CGRectMake(4, 0, 4, 4));
  }];
  MLFeatureValue *picture = [MLFeatureValue featureValueWithCGImage:i.CGImage pixelsWide:4 pixelsHigh:4 pixelFormatType:kCVPixelFormatType_32BGRA options:@{MLFeatureValueImageOptionCropRect : @(CGRectMake(.5, 0, .5, 1))} error:&e];
  CVPixelBufferRef b = picture.imageBufferValue;
  NEED(b && CVPixelBufferGetWidth(b) == 4);
  CVPixelBufferLockBaseAddress(b, 0);
  const uint8_t *at = CVPixelBufferGetBaseAddress(b);
  CHECK(at[0] > 250 && at[2] < 5);  // blue
  CVPixelBufferUnlockBaseAddress(b, 0);

  MLModelConfiguration *c = [MLModelConfiguration new];
  CHECK(c.computeUnits == MLComputeUnitsAll);
  c.computeUnits = MLComputeUnitsCPUOnly;
  c.parameters = @{MLParameterKey.numberOfNeighbors : @2};
  c = [c copy];
  CHECK(c.computeUnits == MLComputeUnitsCPUOnly && [c.parameters[MLParameterKey.numberOfNeighbors] isEqual:@2]);
  CHECK(![[MLParameterKey.weights scopedTo:@"a"] isEqual:MLParameterKey.weights]);
}

static NSData *leaf(int id, NSArray *values) {
  NSMutableArray *m = [NSMutableArray arrayWithArray:@[ V(2, id), V(3, 6) ]];
  for (NSUInteger i = 0; i < values.count; i++) [m addObject:M(20, @[ V(1, (int64_t)i), R(2, [values[i] doubleValue]) ])];
  return M(1, m);
}
static NSData *branch(int id, int how, int feature, double value, int yes, int no) { return M(1, @[ V(2, id), V(3, how), V(10, feature), R(11, value), V(12, yes), V(13, no) ]); }

void checkModels(void) {
  NSError *e;
  NSData *x = array(@"x", @[ @2 ]);
  NSData *linear = model(300, @[ x ], @[ number(@"y") ], @"y", nil, @[ M(1, @[ Rs(1, @[ @2, @-1 ]) ]), Rs(2, @[ @0.5 ]) ]);
  MLModel *m = loaded(linear, &e);
  NEED(m != nil);
  NEAR(OUT(m, @{@"x" : row(@[ @3, @4 ])}).doubleValue, 2.5, 1e-9);
  MLModelDescription *d = m.modelDescription;
  MLFeatureDescription *f = d.inputDescriptionsByName[@"x"];
  CHECK(f.type == MLFeatureTypeMultiArray && [f.multiArrayConstraint.shape isEqual:@[ @2 ]] && f.multiArrayConstraint.dataType == MLMultiArrayDataTypeDouble && !f.optional);
  CHECK([f isAllowedValue:[MLFeatureValue featureValueWithMultiArray:row(@[ @1, @2 ])]] && ![f isAllowedValue:[MLFeatureValue featureValueWithMultiArray:row(@[ @1 ])]] && ![f isAllowedValue:[MLFeatureValue featureValueWithDouble:1]]);
  SAME(d.predictedFeatureName, @"y");
  SAME(d.metadata[MLModelAuthorKey], @"Whoever");
  SAME(d.metadata[MLModelCreatorDefinedKey], @{@"key" : @"value"});
  CHECK(!d.isUpdatable && !d.classLabels && d.outputDescriptionsByName.count == 1);

  id<MLFeatureProvider> wrong = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : row(@[ @1 ])} error:NULL];
  CHECK(![m predictionFromFeatures:wrong error:&e] && e.code == MLModelErrorFeatureType);
  CHECK(![m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{} error:NULL] error:&e] && e.code == MLModelErrorFeatureType);
  __block double answer = 0;
  __block BOOL main = YES;
  [m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : row(@[ @1, @1 ])} error:NULL] completionHandler:^(id<MLFeatureProvider> out, NSError *bad) {
    main = NSThread.isMainThread;
    answer = [out featureValueForName:@"y"].doubleValue;
  }];
  CHECK(waits(^{ return (BOOL)(answer == 1.5); }) && !main);
  id<MLBatchProvider> many = [m predictionsFromBatch:[[MLArrayBatchProvider alloc] initWithDictionary:@{@"x" : @[ row(@[ @0, @0 ]), row(@[ @1, @0 ]) ]} error:NULL] error:&e];
  CHECK(many.count == 2 && [[many featuresAtIndex:1] featureValueForName:@"y"].doubleValue == 2.5);
  CHECK(![m parameterValueForKey:MLParameterKey.epochs error:&e] && e.code == MLModelErrorParameters);

  // What is no model, in part a model, or of a kind that does not run.
  CHECK(!loaded([@"nonsense" dataUsingEncoding:NSUTF8StringEncoding], &e) && [e.domain isEqual:MLModelErrorDomain]);
  for (NSUInteger cut = 1; cut < linear.length; cut += 7) (void)loaded([linear subdataWithRange:NSMakeRange(0, cut)], &e);
  CHECK(!loaded(model(502, @[ x ], @[ number(@"y") ], nil, nil, @[]), &e));
  NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"Xcode.mlmodelc"];
  CHECK(![MLModel modelWithContentsOfURL:folder error:&e] && e.code == MLModelErrorIO);
  [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  __block NSError *late;
  [MLModel loadContentsOfURL:folder configuration:[MLModelConfiguration new] completionHandler:^(MLModel *none, NSError *bad) { late = none ? nil : bad; }];
  CHECK(waits(^{ return (BOOL)(late.code == MLModelErrorIO); }));
  CHECK([MLModelAsset modelAssetWithSpecificationData:linear error:&e] != nil);

  // Linear classifiers: two classes of one row, three of two rows against the first, three of a row each.
  NSArray *outs = @[ text(@"y"), dictionary(@"p", YES) ];
  m = loaded(model(400, @[ x ], outs, @"y", @"p", @[ M(1, @[ Rs(1, @[ @1, @1 ]) ]), Rs(2, @[ @0 ]), M(100, labels(@[ @"no", @"yes" ])) ]), &e);
  id<MLFeatureProvider> out = ask(m, @{@"x" : row(@[ @1, @1 ])});
  SAME([out featureValueForName:@"y"].stringValue, @"yes");
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"yes"].doubleValue, 0.880797, 1e-6);
  SAME(m.modelDescription.classLabels, (@[ @"no", @"yes" ]));
  m = loaded(model(400, @[ x ], outs, @"y", @"p", @[ M(1, @[ Rs(1, @[ @1, @0 ]) ]), M(1, @[ Rs(1, @[ @0, @1 ]) ]), Rs(2, @[ @0, @0 ]), M(100, labels(@[ @"a", @"b", @"c" ])) ]), &e);
  out = ask(m, @{@"x" : row(@[ @1, @2 ])});  // 1, e, e² over their sum
  SAME([out featureValueForName:@"y"].stringValue, @"c");
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"a"].doubleValue, 0.0900306, 1e-6);
  m = loaded(model(400, @[ x ], @[ whole(@"y"), dictionary(@"p", NO) ], @"y", @"p", @[ M(1, @[ Rs(1, @[ @1, @0 ]) ]), M(1, @[ Rs(1, @[ @0, @1 ]) ]), M(1, @[ Rs(1, @[ @0, @0 ]) ]), Rs(2, @[ @0, @0, @0 ]), V(4, 1), M(101, labels(@[ @7, @8, @9 ])) ]), &e);
  out = ask(m, @{@"x" : row(@[ @0, @3 ])});  // 0.5, 0.952574, 0.5
  CHECK([out featureValueForName:@"y"].int64Value == 8);
  NEAR([out featureValueForName:@"p"].dictionaryValue[@9].doubleValue, 0.5 / 1.952574, 1e-6);

  m = loaded(model(400, @[ x ], outs, @"y", @"p", @[ M(1, @[ Rs(1, @[ @1, @0 ]) ]), M(1, @[ Rs(1, @[ @0, @1 ]) ]), Rs(2, @[ @0, @0 ]), V(3, 1), M(100, labels(@[ @"a", @"b", @"c" ])) ]), &e);
  out = ask(m, @{@"x" : row(@[ @-1, @-1 ])});  // 0.158655 twice, and the class of reference has the rest
  SAME([out featureValueForName:@"y"].stringValue, @"a");
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"a"].doubleValue, 0.682690, 1e-5);

  // Trees: x₀ ≤ 1 ? 10 : (x₁ > 5 ? 20 : 30), and a second tree that adds 1.
  NSArray *nodes = @[ branch(0, 0, 0, 1, 1, 2), leaf(1, @[ @10 ]), branch(2, 3, 1, 5, 3, 4), leaf(3, @[ @20 ]), leaf(4, @[ @30 ]), M(1, @[ V(1, 1), V(2, 0), V(3, 6), M(20, @[ V(1, 0), R(2, 1) ]) ]), V(2, 1), Rs(3, @[ @0.5 ]) ];
  m = loaded(model(302, @[ x ], @[ number(@"y") ], @"y", nil, @[ M(1, nodes) ]), &e);
  NEAR(OUT(m, @{@"x" : row(@[ @1, @9 ])}).doubleValue, 11.5, 1e-9);
  NEAR(OUT(m, @{@"x" : row(@[ @2, @9 ])}).doubleValue, 21.5, 1e-9);
  NEAR(OUT(m, @{@"x" : row(@[ @2, @5 ])}).doubleValue, 31.5, 1e-9);
  NEAR(OUT(m, @{@"x" : row(@[ @(NAN), @5 ])}).doubleValue, 31.5, 1e-9);
  CHECK(!loaded(model(302, @[ x ], @[ number(@"y") ], @"y", nil, @[ M(1, @[ branch(0, 0, 0, 1, 1, 1), leaf(1, @[ @1 ]) ]) ]), &e));  // a node with two parents
  CHECK(!loaded(model(302, @[ x ], @[ number(@"y") ], @"y", nil, @[ M(1, @[ branch(0, 0, 0, 1, 1, 0), leaf(1, @[ @1 ]) ]) ]), &e));  // a loop
  m = loaded(model(402, @[ x ], outs, @"y", @"p", @[ M(1, @[ branch(0, 1, 0, 0, 1, 2), leaf(1, @[ @1, @0, @0 ]), leaf(2, @[ @0, @0, @2 ]), V(2, 3) ]), V(2, 1), M(100, labels(@[ @"a", @"b", @"c" ])) ]), &e);
  out = ask(m, @{@"x" : row(@[ @1, @0 ])});
  SAME([out featureValueForName:@"y"].stringValue, @"c");
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"c"].doubleValue, 0.786986, 1e-5);

  // Support vectors: 2·K(x, [1, 0]) - K(x, [0, 1]) - 0.5, linear and Gaussian, dense and sparse.
  NSData *dense = M(3, @[ M(1, @[ Rs(1, @[ @1, @0 ]) ]), M(1, @[ Rs(1, @[ @0, @1 ]) ]) ]);
  NSData *sparse = M(2, @[ M(1, @[ M(1, @[ V(1, 1), R(2, 1) ]) ]), M(1, @[ M(1, @[ V(1, 2), R(2, 1) ]) ]) ]);
  for (NSData *vectors in @[ dense, sparse ]) {
    m = loaded(model(301, @[ x ], @[ number(@"y") ], @"y", nil, @[ M(1, @[ M(1, @[]) ]), vectors, M(4, @[ Rs(1, @[ @2, @-1 ]) ]), R(5, 0.5) ]), &e);
    NEAR(OUT(m, @{@"x" : row(@[ @3, @4 ])}).doubleValue, 1.5, 1e-9);
    m = loaded(model(301, @[ x ], @[ number(@"y") ], @"y", nil, @[ M(1, @[ M(2, @[ R(1, 0.5) ]) ]), vectors, M(4, @[ Rs(1, @[ @2, @-1 ]) ]), R(5, 0.5) ]), &e);
    NEAR(OUT(m, @{@"x" : row(@[ @1, @0 ])}).doubleValue, 2 - exp(-1) - 0.5, 1e-9);
  }
  dense = M(4, @[ M(1, @[ Rs(1, @[ @1, @0 ]) ]), M(1, @[ Rs(1, @[ @0, @1 ]) ]), M(1, @[ Rs(1, @[ @-1, @-1 ]) ]) ]);
  // Three classes with a vector each: of every pair the one whose vector is nearer.
  NSArray *votes = @[ M(1, @[ M(1, @[]) ]), Is(2, @[ @1, @1, @1 ]), dense, M(5, @[ Rs(1, @[ @1, @-1, @-1 ]) ]), M(5, @[ Rs(1, @[ @1, @1, @-1 ]) ]), Rs(6, @[ @0, @0, @0 ]), M(100, labels(@[ @"a", @"b", @"c" ])) ];
  m = loaded(model(401, @[ x ], outs, @"y", @"p", votes), &e);
  SAME(OUT(m, @{@"x" : row(@[ @2, @0.1 ])}).stringValue, @"a");
  SAME(OUT(m, @{@"x" : row(@[ @0.1, @2 ])}).stringValue, @"b");
  SAME(OUT(m, @{@"x" : row(@[ @-1, @-2 ])}).stringValue, @"c");
  m = loaded(model(401, @[ x ], outs, @"y", @"p", [votes arrayByAddingObjectsFromArray:@[ Rs(7, @[ @-1, @-1, @-1 ]), Rs(8, @[ @0, @0, @0 ]) ]]), &e);
  out = ask(m, @{@"x" : row(@[ @2, @0.1 ])});
  SAME([out featureValueForName:@"y"].stringValue, @"a");
  double sum = 0;
  for (NSNumber *p in [out featureValueForName:@"p"].dictionaryValue.allValues) sum += p.doubleValue;
  NEAR(sum, 1, 1e-6);

  // Neighbours: three near samples, two of them "a".
  NSData *index = M(1, @[ V(1, 1), M(2, @[ Fs(1, @[ @0 ]) ]), M(2, @[ Fs(1, @[ @1 ]) ]), M(2, @[ Fs(1, @[ @1.5 ]) ]), M(2, @[ Fs(1, @[ @9 ]) ]), M(200, @[]) ]);
  NSData *closest = model(404, @[ array(@"x", @[ @1 ]) ], outs, @"y", @"p", @[ index, M(3, @[ V(1, 3), M(10, @[ V(1, 1), V(2, 5) ]) ]), M(100, labels(@[ @"a", @"a", @"b", @"b" ])), M(200, @[]) ]);
  m = loaded(closest, &e);
  out = ask(m, @{@"x" : row(@[ @1.4 ])});
  SAME([out featureValueForName:@"y"].stringValue, @"a");
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"b"].doubleValue, 1.0 / 3, 1e-9);
  SAME(m.modelDescription.classLabels, (@[ @"a", @"b" ]));

  // Features of features.
  NSArray *y2 = @[ array(@"y", @[ @2 ]) ], *y3 = @[ array(@"y", @[ @3 ]) ];
  m = loaded(model(604, @[ x ], y2, nil, nil, @[ Rs(1, @[ @1, @2 ]), Rs(2, @[ @10 ]) ]), &e);
  CHECK(near(OUT(m, @{@"x" : row(@[ @1, @1 ])}).multiArrayValue, @[ @20, @30 ]));
  m = loaded(model(607, @[ x ], y2, nil, nil, @[ V(1, 2) ]), &e);
  CHECK(near(OUT(m, @{@"x" : row(@[ @3, @4 ])}).multiArrayValue, @[ @0.6, @0.8 ]));
  m = loaded(model(601, @[ x ], y2, nil, nil, @[ M(4, @[ Rs(1, @[ @5, @6 ]) ]), R(11, NAN) ]), &e);
  CHECK(near(OUT(m, @{@"x" : row(@[ @1, @(NAN) ])}).multiArrayValue, @[ @1, @6 ]));
  NSMutableData *maybe = [T(1, @"x") mutableCopy];
  [maybe appendData:M(3, @[ M(6, @[ M(2, @[]) ]), V(1000, 1) ])];
  m = loaded(model(601, @[ maybe ], @[ dictionary(@"y", YES) ], nil, nil, @[ M(6, @[ M(1, @[ T(1, @"a") ]), M(1, @[ T(1, @"b"), R(2, 2) ]) ]) ]), &e);
  SAME(OUT(m, @{}).dictionaryValue, (@{@"a" : @0, @"b" : @2}));  // a value that is not there is nought
  CHECK(!loaded(model(601, @[ maybe ], @[ dictionary(@"y", YES) ], nil, nil, @[]), &e));  // nothing to put in
  m = loaded(model(600, @[ text(@"x") ], y3, nil, nil, @[ M(1, labels(@[ @"r", @"g", @"b" ])) ]), &e);
  CHECK(near(OUT(m, @{@"x" : @"g"}).multiArrayValue, @[ @0, @1, @0 ]));
  CHECK(![m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : @"?"} error:NULL] error:&e]);
  m = loaded(model(603, @[ dictionary(@"x", YES) ], @[ array(@"y", @[ @4 ]) ], nil, nil, @[ M(1, labels(@[ @"a", @"c", @"b", @"z" ])) ]), &e);
  CHECK(near(OUT(m, (@{@"x" : @{@"a" : @4, @"c" : @8}})).multiArrayValue, @[ @4, @8, @0, @0 ]));  // the example of the documentation
  m = loaded(model(606, @[ text(@"x") ], @[ whole(@"y") ], nil, nil, @[ M(1, @[ M(1, @[ T(1, @"one"), V(2, 1) ]) ]), V(102, -1) ]), &e);
  CHECK(OUT(m, @{@"x" : @"one"}).int64Value == 1 && OUT(m, @{@"x" : @"?"}).int64Value == -1);
  m = loaded(model(609, @[ array(@"x", @[ @3 ]) ], y2, nil, nil, @[ Is(1, @[ @2, @0 ]) ]), &e);
  CHECK(near(OUT(m, @{@"x" : row(@[ @5, @6, @7 ])}).multiArrayValue, @[ @7, @5 ]));
  m = loaded(model(602, @[ number(@"a"), array(@"b", @[ @2 ]) ], y3, nil, nil, @[ M(1, @[ T(1, @"b"), V(2, 2) ]), M(1, @[ T(1, @"a"), V(2, 1) ]) ]), &e);
  CHECK(near(OUT(m, (@{@"a" : @1, @"b" : row(@[ @2, @3 ])})).multiArrayValue, @[ @2, @3, @1 ]));
  m = loaded(model(900, @[ number(@"y") ], @[ number(@"y") ], nil, nil, @[]), &e);
  NEAR(OUT(m, @{@"y" : @4}).doubleValue, 4, 0);  // a whole number where a real one is wanted

  // A pipeline: the vectorizer, a scaler, the linear classifier.
  NSData *first = model(602, @[ number(@"a"), number(@"b") ], @[ array(@"v", @[ @2 ]) ], nil, nil, @[ M(1, @[ T(1, @"a"), V(2, 1) ]), M(1, @[ T(1, @"b"), V(2, 1) ]) ]);
  NSData *second = model(604, @[ array(@"v", @[ @2 ]) ], @[ x ], nil, nil, @[ Rs(2, @[ @0.5 ]) ]);
  NSData *third = model(400, @[ x ], outs, @"y", @"p", @[ M(1, @[ Rs(1, @[ @1, @1 ]) ]), Rs(2, @[ @0 ]), M(100, labels(@[ @"no", @"yes" ])) ]);
  m = loaded(model(200, @[ number(@"a"), number(@"b") ], outs, @"y", @"p", @[ M(1, @[ B(1, first), B(1, second), B(1, third) ]) ]), &e);
  out = ask(m, (@{@"a" : @3.0, @"b" : @1.0}));
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"yes"].doubleValue, 0.880797, 1e-6);
  SAME(m.modelDescription.classLabels, (@[ @"no", @"yes" ]));
}
