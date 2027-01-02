// Neural networks of a few layers whose answers can be worked out by hand.
#import "Check.h"
#import "Proto.h"

static NSData *layer(NSString *name, NSArray<NSString *> *in, NSArray<NSString *> *out, int kind, NSArray<NSData *> *params) {
  NSMutableArray *m = [NSMutableArray arrayWithObject:T(1, name)];
  for (NSString *n in in) [m addObject:T(2, n)];
  for (NSString *n in out) [m addObject:T(3, n)];
  [m addObject:M(kind, params)];
  return M(1, m);
}
static NSData *W(int field, NSArray<NSNumber *> *w) { return M(field, @[ Fs(1, w) ]); }
// The answer of a network with this one layer, whose arrays keep their shapes.
static MLMultiArray *one(int kind, NSArray<NSData *> *params, NSArray<MLMultiArray *> *given) {
  NSMutableArray *in = [NSMutableArray array], *names = [NSMutableArray array];
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (MLMultiArray *a in given) {
    NSString *name = [NSString stringWithFormat:@"x%lu", (unsigned long)names.count];
    [names addObject:name], [in addObject:array(name, a.shape)];
    values[name] = a;
  }
  NSError *e;
  MLModel *m = loaded(model(500, in, @[ array(@"y", @[]) ], nil, nil, @[ layer(@"l", names, @[ @"y" ], kind, params), V(5, 1) ]), &e);
  if (!m) check(NO, "one", kind, e.localizedDescription);
  return m ? [ask(m, values) featureValueForName:@"y"].multiArrayValue : nil;
}
#define IS(a, dims, ...) ({ MLMultiArray *a_ = (a); SAME(a_.shape, (dims)); CHECK(near(a_, __VA_ARGS__)); })
#define S(...) @[ __VA_ARGS__ ]

void checkNetworks(void) {
  NSError *e;
  // A classifier in the old shapes: [2] → inner product → ReLU → inner product → softmax.
  NSData *net = model(403, @[ array(@"x", @[ @2 ]) ], @[ text(@"label"), dictionary(@"p", YES) ], @"label", @"p", @[
    layer(@"in", @[ @"x" ], @[ @"h" ], 140, @[ V(1, 2), V(2, 2), V(10, 1), W(20, @[ @1, @2, @-1, @0 ]), W(21, @[ @1, @0 ]) ]),
    layer(@"act", @[ @"h" ], @[ @"r" ], 130, @[ M(10, @[]) ]),
    layer(@"out", @[ @"r" ], @[ @"s" ], 140, @[ V(1, 2), V(2, 2), W(20, @[ @1, @0, @0, @1 ]) ]),
    layer(@"soft", @[ @"s" ], @[ @"probs" ], 175, @[]), M(100, @[ T(1, @"left"), T(1, @"right") ]), T(200, @"probs") ]);
  MLModel *m = loaded(net, &e);
  id<MLFeatureProvider> out = ask(m, @{@"x" : row(@[ @-1, @.5 ])});  // h = [1, 1], and then 1 : 1
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"left"].doubleValue, .5, 1e-6);
  out = ask(m, @{@"x" : row(@[ @-2, @.5 ])});  // h = [0, 2]
  SAME([out featureValueForName:@"label"].stringValue, @"right");
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"right"].doubleValue, 0.880797, 1e-5);

  // A picture, 3 × 3 with one channel: a convolution, pooling, and an image back.
  MLMultiArray *nine = shaped(S(@1, @1, @3, @3), @[ @1, @2, @3, @4, @5, @6, @7, @8, @9 ]);
  NSArray *kernel = @[ V(1, 1), V(2, 1), Is(20, @[ @2, @2 ]), W(90, @[ @1, @0, @0, @1 ]) ];
  IS(one(100, [kernel arrayByAddingObject:M(50, @[])], @[ nine ]), S(@1, @1, @2, @2), @[ @6, @8, @12, @14 ]);
  IS(one(100, [kernel arrayByAddingObjectsFromArray:@[ M(51, @[]), V(70, 1), W(91, @[ @1 ]) ]], @[ nine ]), S(@1, @1, @3, @3), @[ @7, @9, @4, @13, @15, @7, @8, @9, @10 ]);
  IS(one(100, [kernel arrayByAddingObjectsFromArray:@[ Is(30, @[ @2, @2 ]), M(51, @[]) ]], @[ nine ]), S(@1, @1, @2, @2), @[ @6, @3, @7, @9 ]);
  IS(one(100, [kernel arrayByAddingObject:Is(40, @[ @2, @2 ])], @[ nine ]), S(@1, @1, @1, @1), @[ @10 ]);
  MLMultiArray *pair = shaped(S(@1, @2, @1, @1), @[ @3, @5 ]);
  IS(one(100, @[ V(1, 2), V(2, 1), V(10, 2), Is(20, @[ @1, @1 ]), W(90, @[ @2, @10 ]) ], @[ pair ]), S(@1, @2, @1, @1), @[ @6, @50 ]);  // in groups
  IS(one(100, @[ V(1, 2), V(2, 2), Is(20, @[ @1, @1 ]), M(90, @[ B(30, [NSData dataWithBytes:(uint8_t[]){0, 1, 2, 3} length:4]), M(40, @[ V(1, 8), M(101, @[ Fs(1, @[ @1, @2 ]), Fs(2, @[ @0, @1 ]) ]) ]) ]) ], @[ pair ]), S(@1, @2, @1, @1), @[ @5, @50 ]);  // 2 · [2, 3] + 1 = [5, 7], of [3, 5]
  IS(one(120, @[ Is(10, @[ @2, @2 ]), Is(20, @[ @1, @1 ]), M(30, @[]) ], @[ nine ]), S(@1, @1, @2, @2), @[ @5, @6, @8, @9 ]);
  IS(one(120, @[ V(1, 1), Is(10, @[ @2, @2 ]), Is(20, @[ @2, @2 ]), M(31, @[]), V(50, 1) ], @[ nine ]), S(@1, @1, @2, @2), @[ @3, @4.5, @7.5, @9 ]);
  IS(one(120, @[ V(1, 1), V(60, 1) ], @[ nine ]), S(@1, @1, @1, @1), @[ @5 ]);
  IS(one(200, @[ M(2, @[]), M(10, @[ M(10, @[ V(1, 1) ]), M(10, @[ V(1, 1) ]) ]) ], @[ nine ]), S(@1, @1, @4, @4), @[ @5, @4, @5, @6, @2, @1, @2, @3, @5, @4, @5, @6, @8, @7, @8, @9 ]);
  IS(one(190, @[ M(1, @[ M(10, @[ V(1, 1) ]), M(10, @[ V(2, 2) ]) ]) ], @[ nine ]), S(@1, @1, @2, @1), @[ @4, @7 ]);
  IS(one(210, @[ Is(1, @[ @1, @2 ]) ], @[ shaped(S(@1, @1, @1, @2), @[ @1, @3 ]) ]), S(@1, @1, @1, @4), @[ @1, @1, @3, @3 ]);
  IS(one(210, @[ Is(1, @[ @1, @2 ]), V(5, 1), V(6, 1) ], @[ shaped(S(@1, @1, @1, @2), @[ @1, @4 ]) ]), S(@1, @1, @1, @4), @[ @1, @2, @3, @4 ]);

  // Normalizing.
  IS(one(160, @[ V(1, 2), W(15, @[ @1, @2 ]), W(16, @[ @0, @1 ]), W(17, @[ @1, @1 ]), W(18, @[ @4, @1 ]) ], @[ pair ]), S(@1, @2, @1, @1), @[ @1, @9 ]);
  IS(one(170, @[], @[ shaped(S(@2, @1, @1), @[ @3, @4 ]) ]), S(@2, @1, @1), @[ @.6, @.8 ]);
  IS(one(165, @[ V(1, 1), V(2, 1) ], @[ pair ]), S(@1, @2, @1, @1), @[ @-1, @1 ]);
  IS(one(1350, @[ Is(1, @[ @2 ]), W(3, @[ @1, @1 ]), W(4, @[ @0, @1 ]) ], @[ shaped(S(@2, @2), @[ @1, @3, @0, @8 ]) ]), S(@2, @2), @[ @-1, @2, @-1, @2 ]);

  // Numbers one by one, and arrays put together.
  MLMultiArray *four = shaped(S(@2, @2), @[ @1, @2, @3, @4 ]), *two = row(@[ @10, @20 ]);
  IS(one(130, @[ M(15, @[ F(1, .5) ]) ], @[ row(@[ @-2, @2 ]) ]), S(@2), @[ @-1, @2 ]);
  IS(one(130, @[ M(25, @[ W(1, @[ @2, @3 ]) ]) ], @[ shaped(S(@2, @1, @1), @[ @-1, @-1 ]) ]), S(@2, @1, @1), @[ @-2, @-3 ]);
  IS(one(220, @[ V(1, 3), F(2, 2), F(5, 2) ], @[ two ]), S(@2), @[ @400, @1600 ]);
  IS(one(795, @[], @[ row(@[ @1 ]) ]), S(@1), @[ @0.841345 ]);
  IS(one(880, @[], @[ four, two ]), S(@2, @2), @[ @11, @22, @13, @24 ]);
  IS(one(890, @[], @[ two, four ]), S(@2, @2), @[ @10, @10, @(10 / 3.0), @5 ]);
  IS(one(220, @[ V(1, 2) ], @[ row(@[ @4, @0 ]) ]), S(@2), @[ @.25, @1e6 ]);  // one over x, with the scale and the epsilon of "not set"
  MLMultiArray *twins = shaped(S(@2, @1, @2), @[ @1, @2, @3, @4 ]);
  IS(one(245, @[ Is(1, @[ @2 ]), W(2, @[ @2, @10 ]), V(3, 1), Is(4, @[ @2 ]), W(5, @[ @0, @1 ]) ], @[ twins ]), S(@2, @1, @2), @[ @2, @4, @31, @41 ]);  // [C] of [C, H, W]
  IS(one(830, @[ F(2, 2.5) ], @[ four ]), S(@2, @2), @[ @0, @0, @1, @1 ]);
  IS(one(240, @[], @[ two, row(@[ @0, @10 ]) ]), S(@2), @[ @5, @15 ]);
  IS(one(280, @[ V(1, 9), V(3, 4) ], @[ four ]), S(@2, @1), @[ @1, @1 ]);
  IS(one(1280, @[ Is(1, @[ @0 ]) ], @[ four ]), S(@2), @[ @2, @3 ]);
  IS(one(1295, @[ V(3, 1) ], @[ row(@[ @0, @0 ]) ]), S(@1), @[ @0.693147 ]);
  IS(one(1025, @[ V(1, 1), V(2, 1) ], @[ four ]), S(@2), @[ @1, @1 ]);
  IS(one(1045, @[], @[ four, four ]), S(@2, @2), @[ @7, @10, @15, @22 ]);
  IS(one(1045, @[ V(5, 2), V(6, 1), W(8, @[ @1, @-1 ]), V(7, 1), W(9, @[ @5 ]) ], @[ four ]), S(@2, @1), @[ @4, @4 ]);
  IS(one(1045, @[ V(5, 2), V(6, 2), W(8, @[ @1, @2, @3, @4 ]) ], @[ four ]), S(@2, @2), @[ @5, @11, @11, @25 ]);  // stored column by column: [1, 3], [2, 4]
  IS(one(950, @[ V(1, -1) ], @[ shaped(S(@1, @2), @[ @0, @(log(3)) ]) ]), S(@1, @2), @[ @.25, @.75 ]);

  // Shapes.
  MLMultiArray *six = shaped(S(@2, @3), @[ @1, @2, @3, @4, @5, @6 ]);
  IS(one(985, @[ Is(1, @[ @1, @0 ]) ], @[ six ]), S(@3, @2), @[ @1, @4, @2, @5, @3, @6 ]);
  IS(one(1140, @[ Is(1, @[ @3, @-1 ]) ], @[ six ]), S(@3, @2), @[ @1, @2, @3, @4, @5, @6 ]);
  IS(one(995, @[ Is(1, @[ @0, @2 ]), Is(2, @[ @1, @0 ]), Is(3, @[ @0, @0 ]), Is(4, @[ @1, @1 ]), Is(5, @[ @1, @-1 ]) ], @[ six ]), S(@2, @3), @[ @3, @2, @1, @6, @5, @4 ]);
  IS(one(995, @[ Is(1, @[ @1, @0 ]), Is(2, @[ @0, @0 ]), Is(3, @[ @0, @3 ]), Is(4, @[ @0, @0 ]), Is(5, @[ @1, @2 ]), Is(6, @[ @1, @0 ]) ], @[ six ]), S(@2), @[ @4, @6 ]);
  IS(one(1125, @[ Is(1, @[ @0, @-1 ]) ], @[ two ]), S(@1, @2, @1), @[ @10, @20 ]);
  IS(one(980, @[ V(1, 0) ], @[ six, shaped(S(@1, @3), @[ @7, @8, @9 ]) ]), S(@3, @3), @[ @1, @2, @3, @4, @5, @6, @7, @8, @9 ]);
  IS(one(980, @[ V(1, 0), V(2, 1) ], @[ row(@[ @1, @2, @3 ]), row(@[ @4, @5, @6 ]) ]), S(@6), @[ @1, @4, @2, @5, @3, @6 ]);
  IS(one(925, @[ V(1, -1) ], @[ two, two ]), S(@2, @2), @[ @10, @10, @20, @20 ]);
  IS(one(930, @[ V(1, 1) ], @[ six, row(@[ @-1, @0 ]) ]), S(@2, @2), @[ @3, @1, @6, @4 ]);
  IS(one(1040, @[ V(1, 3), V(2, 2), W(20, @[ @1, @2, @3, @4, @5, @6 ]) ], @[ shaped(S(@2, @1), @[ @2, @0 ]) ]), S(@2, @2), @[ @3, @6, @1, @4 ]);
  MLMultiArray *cube = shaped(S(@1, @1, @2, @1, @2), @[ @1, @2, @3, @4 ]);
  IS(one(310, @[ Is(1, @[ @0, @3, @1, @2 ]) ], @[ cube ]), S(@1, @1, @2, @2, @1), @[ @1, @3, @2, @4 ]);
  IS(one(301, @[ V(1, 1) ], @[ cube ]), S(@1, @1, @4, @1, @1), @[ @1, @3, @2, @4 ]);
  IS(one(300, @[ Is(1, @[ @4, @1, @1 ]) ], @[ cube ]), S(@1, @1, @4, @1, @1), @[ @1, @2, @3, @4 ]);

  // Recurrent, on the words 1 and 2: y = x + y₋₁; a GRU that always lets the new in; an LSTM whose gates stand open.
  MLMultiArray *words = shaped(S(@2, @1, @1, @1, @1), @[ @1, @2 ]);
  NSData *line = M(10, @[ M(5, @[ F(1, 1) ]) ]), *wide = M(10, @[ M(5, @[ F(1, 1) ]) ]), *open = M(10, @[ M(5, @[ F(2, 1) ]) ]), *shut = M(10, @[ M(5, @[]) ]);
  NSArray *simple = @[ V(1, 1), V(2, 1), line, W(30, @[ @1 ]), W(31, @[ @1 ]) ];
  IS(one(400, [simple arrayByAddingObject:V(15, 1)], @[ words ]), S(@2, @1, @1, @1, @1), @[ @1, @3 ]);
  IS(one(400, simple, @[ words ]), S(@1, @1, @1, @1, @1), @[ @3 ]);
  IS(one(400, [simple arrayByAddingObjectsFromArray:@[ V(15, 1), V(100, 1) ]], @[ words ]), S(@2, @1, @1, @1, @1), @[ @2, @3 ]);
  NSMutableArray *gru = [NSMutableArray arrayWithArray:@[ V(1, 1), V(2, 1), shut, wide ]];
  for (NSNumber *f in @[ @30, @31, @32, @50, @51, @52 ]) [gru addObject:W(f.intValue, @[ @2 ])];
  IS(one(410, gru, @[ words ]), S(@1, @1, @1, @1, @1), @[ @4 ]);
  NSMutableArray *gates = [NSMutableArray array];
  for (NSNumber *f in @[ @1, @2, @3, @4 ]) [gates addObject:W(f.intValue, @[ @1 ])];
  for (NSNumber *f in @[ @20, @21, @22, @23 ]) [gates addObject:W(f.intValue, @[ @0 ])];
  NSArray *lstm = @[ V(1, 1), V(2, 1), open, wide, wide, M(15, @[ V(10, 1) ]), M(20, gates) ];
  IS(one(420, lstm, @[ words ]), S(@2, @1, @1, @1, @1), @[ @1, @3 ]);  // the cell adds up
  NSData *back = M(11, @[ M(5, @[ F(1, 1) ]) ]);
  NSArray *twice = [lstm arrayByAddingObjectsFromArray:@[ M(11, @[ M(5, @[ F(2, 1) ]) ]), back, back, M(20, gates) ]];
  IS(one(430, twice, @[ words ]), S(@2, @1, @2, @1, @1), @[ @1, @3, @3, @2 ]);

  // An image in, scaled as the model says, and an image out.
  NSData *see = model(500, @[ image(@"x", 2, 1, 20) ], @[ array(@"y", @[ @3, @1, @2 ]), image(@"z", 2, 1, 20) ], nil, nil,
                      @[ layer(@"copy", @[ @"x" ], @[ @"y" ], 230, @[]), layer(@"again", @[ @"y" ], @[ @"z" ], 231, @[ F(1, 2) ]), M(2, @[ M(10, @[ F(10, .5), F(20, 1), F(22, 3) ]) ]) ]);
  m = loaded(see, &e);
  NEED(m != nil);
  CVPixelBufferRef b;
  CVPixelBufferCreate(NULL, 2, 1, kCVPixelFormatType_32BGRA, NULL, &b);
  CVPixelBufferLockBaseAddress(b, 0);
  memcpy(CVPixelBufferGetBaseAddress(b), (uint8_t[]){10, 20, 30, 255, 40, 50, 60, 255}, 8);
  CVPixelBufferUnlockBaseAddress(b, 0);
  MLImageConstraint *c = m.modelDescription.inputDescriptionsByName[@"x"].imageConstraint;
  CHECK(c.pixelsWide == 2 && c.pixelsHigh == 1 && c.pixelFormatType == kCVPixelFormatType_32BGRA);
  out = ask(m, @{@"x" : (__bridge id)b});
  CHECK(near([out featureValueForName:@"y"].multiArrayValue, @[ @18, @33, @10, @25, @6, @21 ]));
  CVPixelBufferRef z = [out featureValueForName:@"z"].imageBufferValue;
  NEED(z && CVPixelBufferGetWidth(z) == 2);
  CVPixelBufferLockBaseAddress(z, 0);
  const uint8_t *p = CVPixelBufferGetBaseAddress(z);
  CHECK(p[0] == 12 && p[1] == 20 && p[2] == 36 && p[3] == 255 && p[4] == 42);
  CVPixelBufferUnlockBaseAddress(z, 0);
  CVPixelBufferRelease(b);

  // Grey in halves, and a pipeline whose second network wants an array where the first got a picture.
  NSData *half = model(500, @[ image(@"x", 2, 1, 40) ], @[ image(@"y", 2, 1, 40) ], nil, nil, @[ layer(@"more", @[ @"x" ], @[ @"y" ], 230, @[ F(1, .5) ]) ]);
  m = loaded(half, &e);
  NEED(m != nil);
  CVPixelBufferCreate(NULL, 2, 1, kCVPixelFormatType_OneComponent16Half, NULL, &b);
  CVPixelBufferLockBaseAddress(b, 0);
  memcpy(CVPixelBufferGetBaseAddress(b), (__fp16[]){.25, 2}, 4);
  CVPixelBufferUnlockBaseAddress(b, 0);
  z = [ask(m, @{@"x" : (__bridge id)b}) featureValueForName:@"y"].imageBufferValue;
  NEED(z && CVPixelBufferGetPixelFormatType(z) == kCVPixelFormatType_OneComponent16Half);
  CVPixelBufferLockBaseAddress(z, 0);
  const __fp16 *grey = CVPixelBufferGetBaseAddress(z);
  CHECK(grey[0] == .75 && grey[1] == 2.5);
  CVPixelBufferUnlockBaseAddress(z, 0);
  NSData *sums = model(500, @[ array(@"x", @[ @1, @1, @2 ]) ], @[ array(@"w", @[ @1, @1, @2 ]) ], nil, nil, @[ layer(@"l", @[ @"x" ], @[ @"w" ], 230, @[ F(1, 1) ]) ]);
  m = loaded(model(202, @[ image(@"x", 2, 1, 40) ], @[ array(@"w", @[ @1, @1, @2 ]) ], nil, nil, @[ B(1, half), B(1, sums) ]), &e);
  if (m) CHECK(![m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : (__bridge id)b} error:NULL] error:&e] && e);
  CVPixelBufferRelease(b);

  // One model asked by many at once: reshaping keeps nothing of one question for the next.
  m = loaded(model(500, @[ array(@"x", @[]) ], @[ array(@"y", @[]) ], nil, nil, @[ layer(@"l", @[ @"x" ], @[ @"y" ], 300, @[ Is(1, @[ @2, @1, @1 ]) ]) ]), &e);
  NEED(m != nil);
  __block _Atomic int right = 0;
  dispatch_apply(200, dispatch_get_global_queue(0, 0), ^(size_t i) {
    NSInteger n = 1 + (NSInteger)i % 3;
    MLMultiArray *x = [[MLMultiArray alloc] initWithShape:@[ @(n), @1, @1, @2 ] dataType:MLMultiArrayDataTypeFloat32 error:NULL];
    MLMultiArray *y = [[m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : x} error:NULL] error:NULL] featureValueForName:@"y"].multiArrayValue;
    if (y.count == n * 2) right++;
  });
  CHECK(right == 200);

  // Outputs into the app's own array, and what is refused.
  MLPredictionOptions *into = [MLPredictionOptions new];
  MLMultiArray *mine = [[MLMultiArray alloc] initWithShape:@[ @2 ] dataType:MLMultiArrayDataTypeFloat32 error:NULL];
  into.outputBackings = @{@"y" : mine};
  m = loaded(model(500, @[ array(@"x", @[ @2 ]) ], @[ array(@"y", @[ @2 ]) ], nil, nil, @[ layer(@"l", @[ @"x" ], @[ @"y" ], 230, @[ F(1, 1) ]) ]), &e);
  out = [m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : two} error:NULL] options:into error:&e];
  CHECK([out featureValueForName:@"y"].multiArrayValue == mine && near(mine, @[ @11, @21 ]));
  CHECK(!loaded(model(500, @[ array(@"x", @[ @2 ]) ], @[ array(@"y", @[ @2 ]) ], nil, nil, @[ layer(@"loop", @[ @"x" ], @[ @"y" ], 615, @[]) ]), &e) && [e.localizedDescription containsString:@"loop"]);
  CHECK(!loaded(model(500, @[ array(@"x", @[ @2 ]) ], @[ array(@"y", @[ @2 ]) ], nil, nil, @[ layer(@"big", @[ @"x" ], @[ @"y" ], 140, @[ V(1, 1 << 25), V(2, 1 << 25), W(20, @[ @1 ]) ]) ]), &e));
  for (NSUInteger cut = 3; cut < net.length; cut += 5) (void)loaded([net subdataWithRange:NSMakeRange(0, cut)], &e);
}
