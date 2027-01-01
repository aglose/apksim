// Programs in the published form (MIL), packages with their weights beside them, functions and states. The answers can be worked out by hand.
#import "Check.h"
#import "Proto.h"

enum { kBool = 1, kText = 2, kFloat = 11, kWhole = 23 };
#define S(...) (@[ __VA_ARGS__ ])
static NSArray *typeOf(int type, NSArray<NSNumber *> *dims) {
  NSMutableArray *t = [NSMutableArray arrayWithArray:@[ V(1, type), V(2, (int64_t)dims.count) ]];
  for (NSNumber *d in dims) [t addObject:M(3, @[ d.integerValue < 0 ? M(2, @[]) : M(1, @[ V(1, d.integerValue) ]) ])];
  return @[ M(1, t) ];
}
// What an operation is given: the value of a name, or one that lies in the program.
static NSData *name(NSString *n) { return M(1, @[ T(1, n) ]); }
static NSData *valueOf(int type, NSArray *dims, NSData *numbers) { return M(1, @[ M(2, @[ M(2, typeOf(type, dims)), M(3, @[ M(1, @[ numbers ]) ]) ]) ]); }
static NSData *reals(NSArray *dims, NSArray<NSNumber *> *n) { return valueOf(kFloat, dims, M(1, @[ Fs(1, n) ])); }
static NSData *wholes(NSArray *dims, NSArray<NSNumber *> *n) { return valueOf(kWhole, dims, M(2, @[ Is(1, n) ])); }
static NSData *flags(NSArray *dims, NSArray<NSNumber *> *n) { return valueOf(kBool, dims, M(3, @[ Is(1, n) ])); }
static NSData *word(NSString *s) { return valueOf(kText, @[], M(4, @[ T(1, s) ])); }
static NSData *f(double v) { return reals(@[], @[ @(v) ]); }
static NSData *i(int v) { return wholes(@[], @[ @(v) ]); }
static NSData *is(NSArray<NSNumber *> *n) { return wholes(@[ @(n.count) ], n); }
static NSData *yes(void) { return flags(@[], @[ @1 ]); }
static NSArray *made(NSString *n) { return @[ T(1, n), M(2, typeOf(kFloat, @[ @-1 ])) ]; }
static NSData *op(NSString *type, NSDictionary<NSString *, NSData *> *in, NSArray<NSString *> *out, NSArray<NSData *> *inner) {
  NSMutableArray *m = [NSMutableArray arrayWithObject:T(1, type)];
  for (NSString *k in in) [m addObject:M(2, @[ T(1, k), B(2, in[k]) ])];
  for (NSString *n in out) [m addObject:M(3, made(n))];
  for (NSData *b in inner) [m addObject:B(4, b)];
  return M(3, m);
}
static NSData *join(NSArray<NSData *> *all) {
  NSMutableData *d = [NSMutableData data];
  for (NSData *one in all) [d appendData:one];
  return d;
}
static NSData *block(NSArray<NSString *> *in, NSArray<NSData *> *ops, NSArray<NSString *> *out) {
  NSMutableArray *m = [NSMutableArray array];
  for (NSString *n in in) [m addObject:M(1, made(n))];
  for (NSString *n in out) [m addObject:T(2, n)];
  return join([m arrayByAddingObjectsFromArray:ops]);
}
static NSData *function(NSString *n, NSArray<NSString *> *in, NSArray<NSData *> *ops, NSArray<NSString *> *out) {
  NSMutableArray *m = [NSMutableArray array];
  for (NSString *one in in) [m addObject:M(1, made(one))];
  [m addObjectsFromArray:@[ T(2, @"CoreML7"), M(3, @[ T(1, @"CoreML7"), B(2, block(@[], ops, out)) ]) ]];
  return M(2, @[ T(1, n), M(2, m) ]);
}
static NSData *program(NSArray<NSData *> *in, NSArray<NSData *> *out, NSArray<NSString *> *ins, NSArray<NSData *> *ops, NSArray<NSString *> *outs) { return model(502, in, out, nil, nil, @[ V(1, 1), function(@"main", ins, ops, outs) ]); }
// The first output of one operation, given `x`, `x1` and so on.
static MLMultiArray *does(NSString *type, NSDictionary<NSString *, NSData *> *in, NSArray<NSString *> *outs, NSArray<MLMultiArray *> *given) {
  NSMutableArray *ins = [NSMutableArray array], *names = [NSMutableArray array];
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (MLMultiArray *a in given) {
    NSString *n = names.count ? [NSString stringWithFormat:@"x%lu", (unsigned long)names.count] : @"x";
    [names addObject:n], [ins addObject:array(n, a.shape)];
    values[n] = a;
  }
  NSError *e;
  MLModel *m = loaded(program(ins, @[ array(@"y", @[]) ], names, @[ op(type, in, outs, nil) ], @[ @"y" ]), &e);
  if (!m) check(NO, type.UTF8String, 0, e.localizedDescription);
  return m ? [ask(m, values) featureValueForName:@"y"].multiArrayValue : nil;
}
#define ANSWER(a, dims, ...) ({ MLMultiArray *a_ = (a); SAME(a_.shape, (dims)); CHECK(near(a_, __VA_ARGS__)); })
#define DOES(type, args, given, dims, ...) ANSWER(does(type, args, @[ @"y" ], given), dims, __VA_ARGS__)

static void operations(void) {
  NSData *x = name(@"x");
  MLMultiArray *six = shaped(S(@2, @3), @[ @1, @2, @3, @4, @5, @6 ]), *line = row(@[ @3, @1, @2 ]);
  MLMultiArray *nine = shaped(S(@1, @1, @3, @3), @[ @1, @2, @3, @4, @5, @6, @7, @8, @9 ]);
  // Pictures.
  DOES(@"conv", (@{@"x" : x, @"weight" : reals(S(@1, @1, @2, @2), @[ @1, @0, @0, @1 ])}), @[ nine ], S(@1, @1, @2, @2), @[ @6, @8, @12, @14 ]);
  DOES(@"conv", (@{@"x" : x, @"weight" : reals(S(@1, @1, @2, @2), @[ @1, @0, @0, @1 ]), @"bias" : reals(@[ @1 ], @[ @1 ]), @"pad_type" : word(@"same"), @"strides" : is(@[ @1, @1 ])}), @[ nine ], S(@1, @1, @3, @3), @[ @7, @9, @4, @13, @15, @7, @8, @9, @10 ]);
  DOES(@"conv", (@{@"x" : x, @"weight" : reals(S(@1, @1, @2), @[ @1, @10 ]), @"pad_type" : word(@"custom"), @"pad" : is(@[ @1, @0 ])}), @[ shaped(S(@1, @1, @3), @[ @1, @2, @3 ]) ], S(@1, @1, @3), @[ @10, @21, @32 ]);
  DOES(@"conv_transpose", (@{@"x" : x, @"weight" : reals(S(@1, @1, @2), @[ @1, @10 ]), @"strides" : is(@[ @2 ])}), @[ shaped(S(@1, @1, @2), @[ @1, @2 ]) ], S(@1, @1, @4), @[ @1, @10, @2, @20 ]);
  DOES(@"max_pool", (@{@"x" : x, @"kernel_sizes" : is(@[ @2, @2 ]), @"strides" : is(@[ @1, @1 ]), @"pad_type" : word(@"valid")}), @[ nine ], S(@1, @1, @2, @2), @[ @5, @6, @8, @9 ]);
  DOES(@"avg_pool", (@{@"x" : x, @"kernel_sizes" : is(@[ @2, @2 ]), @"strides" : is(@[ @2, @2 ]), @"pad_type" : word(@"custom"), @"pad" : is(@[ @0, @1, @0, @1 ]), @"exclude_padding_from_average" : yes()}), @[ nine ], S(@1, @1, @2, @2), @[ @3, @4.5, @7.5, @9 ]);
  DOES(@"upsample_nearest_neighbor", (@{@"x" : x, @"scale_factor_height" : i(1), @"scale_factor_width" : i(2)}), @[ shaped(S(@1, @1, @1, @2), @[ @1, @3 ]) ], S(@1, @1, @1, @4), @[ @1, @1, @3, @3 ]);
  DOES(@"upsample_bilinear", (@{@"x" : x, @"scale_factor_height" : i(1), @"scale_factor_width" : i(2), @"align_corners" : yes()}), @[ shaped(S(@1, @1, @1, @2), @[ @1, @4 ]) ], S(@1, @1, @1, @4), @[ @1, @2, @3, @4 ]);
  DOES(@"resize_bilinear", (@{@"x" : x, @"target_size_height" : i(1), @"target_size_width" : i(3), @"sampling_mode" : word(@"STRICT_ALIGN_CORNERS")}), @[ shaped(S(@1, @1, @1, @2), @[ @1, @3 ]) ], S(@1, @1, @1, @3), @[ @1, @2, @3 ]);
  DOES(@"pixel_shuffle", (@{@"x" : x, @"upscale_factor" : i(2)}), @[ shaped(S(@1, @4, @1, @1), @[ @1, @2, @3, @4 ]) ], S(@1, @1, @2, @2), @[ @1, @2, @3, @4 ]);
  DOES(@"crop", (@{@"x" : x, @"crop_height" : is(@[ @1, @0 ]), @"crop_width" : is(@[ @0, @2 ])}), @[ nine ], S(@1, @1, @2, @1), @[ @4, @7 ]);
  // Numbers one by one, and normalizing.
  DOES(@"relu", @{@"x" : x}, @[ row(@[ @-1, @2 ]) ], S(@2), @[ @0, @2 ]);
  DOES(@"clip", (@{@"x" : x, @"alpha" : f(0), @"beta" : f(2.5)}), @[ line ], S(@3), @[ @2.5, @1, @2 ]);
  DOES(@"gelu", @{@"x" : x}, @[ row(@[ @1 ]) ], S(@1), @[ @0.841345 ]);
  DOES(@"silu", @{@"x" : x}, @[ row(@[ @0, @2 ]) ], S(@2), @[ @0, @1.761594 ]);
  DOES(@"softmax", (@{@"x" : x, @"axis" : i(-1)}), @[ row(@[ @0, @2 ]) ], S(@2), @[ @0.119203, @0.880797 ]);
  DOES(@"cast", (@{@"x" : x, @"dtype" : word(@"int32")}), @[ row(@[ @1.7, @-1.7 ]) ], S(@2), @[ @1, @-1 ]);
  DOES(@"batch_norm", (@{@"x" : x, @"mean" : reals(@[ @2 ], @[ @1, @1 ]), @"variance" : reals(@[ @2 ], @[ @4, @1 ]), @"gamma" : reals(@[ @2 ], @[ @1, @2 ]), @"beta" : reals(@[ @2 ], @[ @0, @1 ]), @"epsilon" : f(0)}), @[ shaped(S(@1, @2, @1, @1), @[ @3, @5 ]) ], S(@1, @2, @1, @1), @[ @1, @9 ]);
  DOES(@"layer_norm", (@{@"x" : x, @"axes" : is(@[ @-1 ]), @"epsilon" : f(0)}), @[ shaped(S(@2, @2), @[ @1, @3, @0, @8 ]) ], S(@2, @2), @[ @-1, @1, @-1, @1 ]);
  // Two arrays.
  DOES(@"add", (@{@"x" : x, @"y" : reals(@[ @3 ], @[ @10, @20, @30 ])}), @[ six ], S(@2, @3), @[ @11, @22, @33, @14, @25, @36 ]);
  DOES(@"real_div", (@{@"x" : f(6), @"y" : x}), @[ line ], S(@3), @[ @2, @6, @3 ]);
  DOES(@"floor_div", (@{@"x" : x, @"y" : f(2)}), @[ row(@[ @-3, @5 ]) ], S(@2), @[ @-2, @2 ]);
  DOES(@"select", (@{@"cond" : flags(@[ @3 ], @[ @1, @0, @1 ]), @"a" : x, @"b" : f(0)}), @[ line ], S(@3), @[ @3, @0, @2 ]);
  DOES(@"matmul", (@{@"x" : x, @"y" : reals(S(@2, @3), @[ @1, @0, @0, @0, @1, @0 ]), @"transpose_y" : yes()}), @[ six ], S(@2, @2), @[ @1, @2, @4, @5 ]);
  DOES(@"linear", (@{@"x" : x, @"weight" : reals(S(@2, @3), @[ @1, @1, @1, @1, @0, @-1 ]), @"bias" : reals(@[ @2 ], @[ @0, @1 ])}), @[ six ], S(@2, @2), @[ @6, @-1, @15, @-1 ]);
  DOES(@"einsum", (@{@"values" : join(@[ x, name(@"x1") ]), @"equation" : word(@"ab,bc->ac")}), (@[ six, shaped(S(@3, @1), @[ @1, @0, @2 ]) ]), S(@2, @1), @[ @7, @16 ]);
  DOES(@"scaled_dot_product_attention", (@{@"query" : x, @"key" : x, @"value" : x, @"attn_mask" : flags(S(@2, @2), @[ @1, @0, @1, @1 ])}), @[ shaped(S(@1, @2, @1), @[ @0, @1 ]) ], S(@1, @2, @1), @[ @0, @0.731059 ]);
  // Fewer dimensions.
  DOES(@"reduce_mean", (@{@"x" : x, @"axes" : is(@[ @-1 ]), @"keep_dims" : yes()}), @[ six ], S(@2, @1), @[ @2, @5 ]);
  DOES(@"reduce_sum", @{@"x" : x}, @[ six ], S(@1), @[ @21 ]);
  DOES(@"reduce_argmax", (@{@"x" : x, @"axis" : i(1), @"keep_dims" : flags(@[], @[ @0 ])}), @[ shaped(S(@2, @2), @[ @1, @2, @4, @3 ]) ], S(@2), @[ @1, @0 ]);
  // Shapes.
  DOES(@"reshape", (@{@"x" : x, @"shape" : is(@[ @3, @-1 ])}), @[ six ], S(@3, @2), @[ @1, @2, @3, @4, @5, @6 ]);
  DOES(@"transpose", (@{@"x" : x, @"perm" : is(@[ @1, @0 ])}), @[ six ], S(@3, @2), @[ @1, @4, @2, @5, @3, @6 ]);
  DOES(@"expand_dims", (@{@"x" : x, @"axes" : is(@[ @0, @-1 ])}), @[ line ], S(@1, @3, @1), @[ @3, @1, @2 ]);
  DOES(@"squeeze", @{@"x" : x}, @[ shaped(S(@1, @3, @1), @[ @3, @1, @2 ]) ], S(@3), @[ @3, @1, @2 ]);
  DOES(@"concat", (@{@"values" : join(@[ x, x ]), @"axis" : i(0), @"interleave" : flags(@[], @[ @0 ])}), @[ line ], S(@6), @[ @3, @1, @2, @3, @1, @2 ]);
  DOES(@"stack", (@{@"values" : join(@[ x, x ]), @"axis" : i(1)}), @[ line ], S(@3, @2), @[ @3, @3, @1, @1, @2, @2 ]);
  ANSWER(does(@"split", (@{@"x" : x, @"split_sizes" : is(@[ @1, @2 ]), @"axis" : i(1)}), @[ @"a", @"y" ], @[ six ]), S(@2, @2), @[ @2, @3, @5, @6 ]);
  DOES(@"slice_by_index", (@{@"x" : x, @"begin" : is(@[ @1, @-1 ]), @"end" : is(@[ @2, @0 ]), @"stride" : is(@[ @1, @-1 ]), @"end_mask" : flags(@[ @2 ], @[ @0, @1 ]), @"squeeze_mask" : flags(@[ @2 ], @[ @1, @0 ])}), @[ six ], S(@3), @[ @6, @5, @4 ]);
  DOES(@"slice_by_size", (@{@"x" : x, @"begin" : is(@[ @0, @1 ]), @"size" : is(@[ @-1, @1 ])}), @[ six ], S(@2, @1), @[ @2, @5 ]);
  DOES(@"slice_update", (@{@"x" : x, @"update" : f(9), @"begin" : is(@[ @1 ]), @"end" : is(@[ @2 ])}), @[ line ], S(@3), @[ @3, @9, @2 ]);
  DOES(@"pad", (@{@"x" : x, @"pad" : is(@[ @1, @2 ]), @"mode" : word(@"reflect"), @"constant_val" : f(0)}), @[ line ], S(@6), @[ @1, @3, @1, @2, @1, @3 ]);
  DOES(@"tile", (@{@"x" : x, @"reps" : is(@[ @2 ])}), @[ line ], S(@6), @[ @3, @1, @2, @3, @1, @2 ]);
  DOES(@"reverse", (@{@"x" : x, @"axes" : is(@[ @1 ])}), @[ six ], S(@2, @3), @[ @3, @2, @1, @6, @5, @4 ]);
  DOES(@"sliding_windows", (@{@"x" : x, @"axis" : i(0), @"size" : i(2)}), @[ line ], S(@2, @2), @[ @3, @1, @1, @2 ]);
  // Places.
  DOES(@"gather", (@{@"x" : x, @"indices" : is(@[ @2, @0 ]), @"axis" : i(1)}), @[ six ], S(@2, @2), @[ @3, @1, @6, @4 ]);
  DOES(@"gather_along_axis", (@{@"x" : x, @"indices" : wholes(S(@2, @1), @[ @0, @2 ]), @"axis" : i(1)}), @[ six ], S(@2, @1), @[ @1, @6 ]);
  DOES(@"gather_nd", (@{@"x" : x, @"indices" : wholes(S(@2, @2), @[ @0, @1, @1, @2 ])}), @[ six ], S(@2), @[ @2, @6 ]);
  DOES(@"scatter", (@{@"data" : x, @"indices" : is(@[ @1 ]), @"updates" : reals(@[ @1 ], @[ @5 ]), @"axis" : i(0), @"mode" : word(@"add")}), @[ line ], S(@3), @[ @3, @6, @2 ]);
  DOES(@"scatter_nd", (@{@"data" : x, @"indices" : wholes(S(@1, @1), @[ @2 ]), @"updates" : reals(@[ @1 ], @[ @5 ]), @"mode" : word(@"update")}), @[ line ], S(@3), @[ @3, @1, @5 ]);
  ANSWER(does(@"topk", (@{@"x" : x, @"k" : i(2), @"axis" : i(0), @"ascending" : flags(@[], @[ @0 ])}), @[ @"v", @"y" ], @[ line ]), S(@2), @[ @0, @2 ]);
  DOES(@"argsort", (@{@"x" : x, @"axis" : i(0), @"ascending" : yes()}), @[ line ], S(@3), @[ @1, @2, @0 ]);
  DOES(@"one_hot", (@{@"indices" : x, @"one_hot_vector_size" : i(3)}), @[ row(@[ @2, @0 ]) ], S(@2, @3), @[ @0, @0, @1, @1, @0, @0 ]);
  DOES(@"cumsum", (@{@"x" : x, @"axis" : i(0), @"exclusive" : yes()}), @[ line ], S(@3), @[ @0, @3, @4 ]);
  DOES(@"band_part", (@{@"x" : x, @"lower" : i(-1), @"upper" : i(0)}), @[ six ], S(@2, @3), @[ @1, @0, @0, @4, @5, @0 ]);
  DOES(@"range_1d", (@{@"start" : f(1), @"end" : name(@"x"), @"step" : f(2)}), @[ row(@[ @6 ]) ], S(@3), @[ @1, @3, @5 ]);
  DOES(@"shape", @{@"x" : x}, @[ six ], S(@2), @[ @2, @3 ]);
  DOES(@"random_uniform", (@{@"shape" : is(@[ @2 ]), @"low" : x, @"high" : x, @"seed" : i(3)}), @[ row(@[ @4 ]) ], S(@2), @[ @4, @4 ]);
  // One step of an LSTM whose gates are all half open: c = ½·0 + ½·tanh(0), so all is 0; with a bias of the cell it is ½·tanh(1), and h = ½·tanh(c).
  NSMutableArray *nought = [NSMutableArray array];
  for (int k = 0; k < 4; k++) [nought addObject:@0];
  DOES(@"lstm", (@{@"x" : x, @"initial_h" : reals(S(@1, @1), @[ @0 ]), @"initial_c" : reals(S(@1, @1), @[ @0 ]), @"weight_ih" : reals(S(@4, @1), nought), @"weight_hh" : reals(S(@4, @1), nought), @"bias" : reals(@[ @4 ], @[ @0, @0, @0, @1 ]), @"output_sequence" : yes()}),
       @[ shaped(S(@1, @1, @1), @[ @1 ]) ], S(@1, @1, @1), @[ @(0.5 * tanh(0.5 * tanh(1))) ]);
  // Boxes: two that lie on each other, and one apart.
  ANSWER(does(@"non_maximum_suppression", (@{@"boxes" : x, @"scores" : name(@"x1"), @"iou_threshold" : f(.5), @"score_threshold" : f(.1), @"max_boxes" : i(3), @"per_class_suppression" : flags(@[], @[ @0 ])}), S(@"b", @"s", @"y", @"n"),
              (@[ shaped(S(@1, @3, @4), @[ @5, @5, @2, @2, @5, @5, @2, @2.2, @20, @20, @2, @2 ]), shaped(S(@1, @3, @1), @[ @.5, @.9, @.3 ]) ])), S(@1, @3), @[ @1, @2, @-1 ]);
  // Weights in fewer bits: a table of two numbers, one bit for each place.
  DOES(@"constexpr_affine_dequantize", (@{@"quantized_data" : is(@[ @1, @3 ]), @"scale" : f(.5), @"zero_point" : i(1), @"axis" : i(0)}), @[], S(@2), @[ @0, @1 ]);
  DOES(@"constexpr_lut_to_dense", (@{@"indices" : is(@[ @5 ]), @"lut" : reals(@[ @2 ], @[ @-1, @4 ]), @"shape" : is(@[ @3 ])}), @[], S(@3), @[ @4, @-1, @4 ]);
}

// What a program is made of, and what each operation costs: a convolution of 8 numbers with kernels of 4 beside 8 numbers that are looked at.
static NSData *sized(NSString *type, NSDictionary<NSString *, NSData *> *in, NSString *out, NSArray *dims, NSArray<NSData *> *inner) {
  NSMutableArray *m = [NSMutableArray arrayWithArray:@[ T(1, type), M(3, @[ T(1, out), M(2, typeOf(kFloat, dims)) ]) ]];
  for (NSString *k in in) [m addObject:M(2, @[ T(1, k), B(2, in[k]) ])];
  for (NSData *b in inner) [m addObject:B(4, b)];
  return M(3, m);
}
static MLComputePlan *plan(MLModelAsset *a, MLModelConfiguration *c, NSError **error) {
  __block MLComputePlan *made;
  __block NSError *bad;
  [MLComputePlan loadModelAsset:a configuration:c completionHandler:^(MLComputePlan *it, NSError *e) { made = it, bad = e; }];
  CHECK(waits(^{ return (BOOL)(made || bad); }));
  if (error) *error = bad;
  return made;
}
static void structures(void) {
  NSError *e;
  NSArray *big = S(@1, @1, @3, @3), *small = S(@1, @2, @2, @2);
  NSArray *ops = @[
    sized(@"const", @{@"val" : reals(S(@2, @1, @2, @2), @[ @1, @0, @0, @1, @0, @1, @1, @0 ])}, @"w", S(@2, @1, @2, @2), nil), sized(@"conv", (@{@"x" : name(@"x"), @"weight" : name(@"w")}), @"c", small, nil), sized(@"relu", @{@"x" : name(@"c")}, @"y", small, nil) ];
  NSData *in = M(1, @[ T(1, @"x"), M(2, typeOf(kFloat, big)) ]);
  NSData *(^called)(NSString *, NSArray *) = ^(NSString *n, NSArray *body) { return M(2, @[ T(1, n), M(2, @[ in, T(2, @"CoreML7"), M(3, @[ T(1, @"CoreML7"), B(2, block(@[], body, @[ @"y" ])) ]) ]) ]); };
  NSData *made = model(502, @[ array(@"x", big) ], @[ array(@"y", small) ], nil, nil, @[ V(1, 1), called(@"main", ops), called(@"other", @[ sized(@"relu", @{@"x" : name(@"x")}, @"y", big, nil) ]) ]);
  MLModelAsset *asset = [MLModelAsset modelAssetWithSpecificationData:made error:&e];
  NEED(asset != nil);
  MLComputePlan *p = plan(asset, [MLModelConfiguration new], &e);
  MLModelStructure *s = p.modelStructure;
  CHECK(s.program.functions.count == 2 && !s.neuralNetwork && !s.pipeline);
  MLModelStructureProgramFunction *whole1 = s.program.functions[@"main"];
  SAME(whole1.inputs.firstObject.name, @"x");
  SAME(whole1.block.outputNames, @[ @"y" ]);
  NEED(whole1.block.operations.count == 3);
  MLModelStructureProgramOperation *conv = whole1.block.operations[1];
  SAME(conv.operatorName, @"conv");
  SAME([conv.outputs valueForKey:@"name"], @[ @"c" ]);
  CHECK([conv.inputs[@"weight"].bindings.firstObject.name isEqual:@"w"] && !conv.inputs[@"weight"].bindings.firstObject.value && whole1.block.operations[0].inputs[@"val"].bindings.firstObject.value);
  double costs[3];
  for (NSUInteger i = 0; i < 3; i++) costs[i] = [p estimatedCostOfMLProgramOperation:whole1.block.operations[i]].weight;
  CHECK(costs[0] == 0);
  NEAR(costs[1], .8, 1e-9);
  NEAR(costs[2], .2, 1e-9);
  MLComputePlanDeviceUsage *usage = [p computeDeviceUsageForMLProgramOperation:conv];
  CHECK(usage.supportedComputeDevices.count == 1 && [(id)usage.preferredComputeDevice isKindOfClass:MLCPUComputeDevice.class]);
  // Of the function that does not run nothing is known; with its name it is the other way round.
  MLModelStructureProgramOperation *(^alone)(MLComputePlan *) = ^(MLComputePlan *it) { return it.modelStructure.program.functions[@"other"].block.operations.firstObject; };
  CHECK(alone(p) && ![p estimatedCostOfMLProgramOperation:alone(p)] && ![p computeDeviceUsageForMLProgramOperation:alone(p)]);
  MLModelConfiguration *c = [MLModelConfiguration new];
  c.functionName = @"other";
  CHECK(c.optimizationHints.reshapeFrequency == MLReshapeFrequencyHintFrequent && c.optimizationHints.specializationStrategy == MLSpecializationStrategyDefault);
  c.optimizationHints.reshapeFrequency = MLReshapeFrequencyHintInfrequent;
  CHECK([[c copy] optimizationHints].reshapeFrequency == MLReshapeFrequencyHintInfrequent);
  p = plan(asset, c, &e);
  NEAR([p estimatedCostOfMLProgramOperation:alone(p)].weight, 1, 0);
  // A condition holds both of its ways, and costs as much as they do.
  NSArray *ways = @[ block(@[], @[ sized(@"relu", @{@"x" : name(@"x")}, @"a", big, nil) ], @[ @"a" ]), block(@[], @[ sized(@"identity", @{@"x" : name(@"x")}, @"b", big, nil) ], @[ @"b" ]) ];
  made = program(@[ array(@"x", big) ], @[ array(@"y", big) ], @[ @"x" ], @[ sized(@"reduce_sum", @{@"x" : name(@"x")}, @"s", @[], nil), sized(@"greater", (@{@"x" : name(@"s"), @"y" : f(0)}), @"p", @[], nil), sized(@"cond", @{@"pred" : name(@"p")}, @"y", big, ways) ], @[ @"y" ]);
  asset = [MLModelAsset modelAssetWithSpecificationData:made error:&e];
  p = asset ? plan(asset, [MLModelConfiguration new], &e) : nil;
  NSArray<MLModelStructureProgramOperation *> *all = p.modelStructure.program.functions[@"main"].block.operations;
  NEED(all.count == 3 && all[2].blocks.count == 2);
  double whole = [p estimatedCostOfMLProgramOperation:all[2]].weight, half = [p estimatedCostOfMLProgramOperation:all[2].blocks[0].operations[0]].weight;
  CHECK(whole > 0 && fabs(whole - 2 * half) < 1e-9);
  // Networks, in a pipeline that names them.
  NSData *(^net)(NSString *, NSString *) = ^(NSString *from, NSString *to) { return model(500, @[ array(from, @[ @2 ]) ], @[ array(to, @[ @2 ]) ], nil, nil, @[ M(1, @[ T(1, @"first"), T(2, from), T(3, to), M(230, @[ M(1, @[]) ]) ]) ]); };
  made = model(202, @[ array(@"x", @[ @2 ]) ], @[ array(@"z", @[ @2 ]) ], nil, nil, @[ B(1, net(@"x", @"y")), B(1, net(@"y", @"z")), T(2, @"one"), T(2, @"two") ]);
  asset = [MLModelAsset modelAssetWithSpecificationData:made error:&e];
  p = asset ? plan(asset, [MLModelConfiguration new], &e) : nil;
  SAME(p.modelStructure.pipeline.subModelNames, (@[ @"one", @"two" ]));
  MLModelStructureNeuralNetworkLayer *l = p.modelStructure.pipeline.subModels.lastObject.neuralNetwork.layers.firstObject;
  CHECK([l.type isEqual:@"add"] && [l.name isEqual:@"first"] && [l.inputNames isEqual:@[ @"y" ]] && [l.outputNames isEqual:@[ @"z" ]]);
  CHECK([p computeDeviceUsageForNeuralNetworkLayer:l].supportedComputeDevices.count == 1);
  // What is no model has no structure, and a folder that is not there no plan.
  __block NSError *bad;
  [MLComputePlan loadContentsOfURL:[NSURL fileURLWithPath:@"/none.mlmodelc"] configuration:c completionHandler:^(MLComputePlan *it, NSError *why) { bad = it ? nil : why; }];
  CHECK(waits(^{ return (BOOL)(bad != nil); }));
}

void checkPrograms(void) {
  NSError *e;
  NSData *x = name(@"x"), *in = array(@"x", @[ @2 ]), *y = array(@"y", @[ @2 ]);
  operations();
  structures();

  // Conditions and loops: x doubles until it is over 10, and what is over 0 at first gets a minus.
  NSData *over = op(@"greater", (@{@"x" : x, @"y" : f(0)}), @[ @"p" ], nil);
  NSData *way = op(@"cond", @{@"pred" : name(@"p")}, @[ @"z" ], @[ block(@[], @[ op(@"mul", (@{@"x" : x, @"y" : f(-1)}), @[ @"n" ], nil) ], @[ @"n" ]), block(@[], @[ op(@"identity", @{@"x" : x}, @[ @"s" ], nil) ], @[ @"s" ]) ]);
  MLModel *m = loaded(program(@[ number(@"x") ], @[ number(@"y") ], @[ @"x" ], @[ over, way, op(@"identity", @{@"x" : name(@"z")}, @[ @"y" ], nil) ], @[ @"y" ]), &e);
  NEAR([ask(m, @{@"x" : @3.0}) featureValueForName:@"y"].doubleValue, -3, 0);
  NEAR([ask(m, @{@"x" : @-3.0}) featureValueForName:@"y"].doubleValue, -3, 0);
  NSData *go = block(@[ @"a" ], @[ op(@"less_equal", (@{@"x" : name(@"a"), @"y" : f(10)}), @[ @"c" ], nil) ], @[ @"c" ]), *body = block(@[ @"a" ], @[ op(@"add", (@{@"x" : name(@"a"), @"y" : name(@"a")}), @[ @"b" ], nil) ], @[ @"b" ]);
  m = loaded(program(@[ number(@"x") ], @[ number(@"y") ], @[ @"x" ], @[ op(@"while_loop", @{@"loop_vars" : x}, @[ @"y" ], @[ go, body ]) ], @[ @"y" ]), &e);
  NEAR([ask(m, @{@"x" : @3.0}) featureValueForName:@"y"].doubleValue, 12, 0);
  // A loop that never ends is stopped.
  NSData *stuck = block(@[ @"a" ], @[ op(@"identity", @{@"x" : name(@"a")}, @[ @"b" ], nil) ], @[ @"b" ]);
  m = loaded(program(@[ number(@"x") ], @[ number(@"y") ], @[ @"x" ], @[ op(@"while_loop", @{@"loop_vars" : x}, @[ @"y" ], @[ go, stuck ]) ], @[ @"y" ]), &e);
  CHECK(![m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : @1.0} error:NULL] error:&e] && [e.localizedDescription containsString:@"end"]);
  // Nor do two of which one ends each time.
  NSData *few = block(@[ @"i" ], @[ op(@"less", (@{@"x" : name(@"i"), @"y" : f(1000)}), @[ @"h" ], nil) ], @[ @"h" ]), *count = block(@[ @"i" ], @[ op(@"add", (@{@"x" : name(@"i"), @"y" : f(1)}), @[ @"j" ], nil) ], @[ @"j" ]);
  NSData *slow = block(@[ @"a" ], @[ op(@"while_loop", @{@"loop_vars" : f(0)}, @[ @"n" ], @[ few, count ]), op(@"identity", @{@"x" : name(@"a")}, @[ @"b" ], nil) ], @[ @"b" ]);
  m = loaded(program(@[ number(@"x") ], @[ number(@"y") ], @[ @"x" ], @[ op(@"while_loop", @{@"loop_vars" : x}, @[ @"y" ], @[ go, slow ]) ], @[ @"y" ]), &e);
  CHECK(m && ![m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : @1.0} error:NULL] error:&e] && [e.localizedDescription containsString:@"end"]);
  // A list that is written and read.
  NSArray *ls = @[ op(@"make_list", (@{@"init_length" : i(2), @"elem_shape" : is(@[ @2 ])}), @[ @"l" ], nil), op(@"list_write", (@{@"ls" : name(@"l"), @"index" : i(1), @"value" : x}), @[ @"k" ], nil), op(@"list_gather", (@{@"ls" : name(@"k"), @"indices" : is(@[ @1, @0 ])}), @[ @"y" ], nil) ];
  m = loaded(program(@[ in ], @[ array(@"y", S(@2, @2)) ], @[ @"x" ], ls, @[ @"y" ]), &e);
  CHECK(near([ask(m, @{@"x" : row(@[ @3, @4 ])}) featureValueForName:@"y"].multiArrayValue, @[ @3, @4, @0, @0 ]));
  // A classifier.
  NSData *names = valueOf(kText, @[ @2 ], M(4, @[ T(1, @"no"), T(1, @"yes") ]));
  NSData *classify = op(@"classify", (@{@"probabilities" : name(@"s"), @"classes" : names}), @[ @"label", @"p" ], nil);
  m = loaded(model(502, @[ in ], @[ text(@"label"), dictionary(@"p", YES) ], @"label", @"p", @[ V(1, 1), function(@"main", @[ @"x" ], @[ op(@"softmax", @{@"x" : x}, @[ @"s" ], nil), classify ], @[ @"label", @"p" ]) ]), &e);
  id<MLFeatureProvider> out = ask(m, @{@"x" : row(@[ @0, @2 ])});
  SAME([out featureValueForName:@"label"].stringValue, @"yes");
  NEAR([out featureValueForName:@"p"].dictionaryValue[@"no"].doubleValue, 0.119203, 1e-5);
  SAME(m.modelDescription.classLabels, (@[ @"no", @"yes" ]));

  // Two functions, each with what it takes and gives, and a state that the second adds up in.
  NSData *(^about)(NSString *, NSArray *) = ^(NSString *n, NSArray *more) { return M(20, [@[ T(1, n), B(2, in), B(3, y) ] arrayByAddingObjectsFromArray:more]); };
  NSData *sum = M(6, @[ T(1, @"sum"), M(3, @[ M(8, @[ M(1, @[ Is(1, @[ @2 ]), V(2, 65568) ]) ]) ]) ]);
  NSData *twice = function(@"twice", @[ @"x" ], @[ op(@"add", (@{@"x" : x, @"y" : x}), @[ @"y" ], nil) ], @[ @"y" ]);
  NSData *total = function(@"total", @[ @"x", @"sum" ], @[ op(@"read_state", @{@"input" : name(@"sum")}, @[ @"was" ], nil), op(@"add", (@{@"x" : x, @"y" : name(@"was")}), @[ @"y" ], nil), op(@"write_state", (@{@"input" : name(@"sum"), @"data" : name(@"y"), @"state" : name(@"sum"), @"value" : name(@"y")}), @[], nil) ], @[ @"y" ]);
  NSData *several = join(@[ V(1, 9), M(2, @[ about(@"twice", @[]), about(@"total", @[ sum ]), T(21, @"twice") ]), M(502, @[ V(1, 1), twice, total ]) ]);
  m = loaded(several, &e);
  CHECK(near([ask(m, @{@"x" : row(@[ @3, @4 ])}) featureValueForName:@"y"].multiArrayValue, @[ @6, @8 ]));
  MLModelAsset *asset = [MLModelAsset modelAssetWithSpecificationData:several error:&e];
  __block NSArray *found;
  [asset functionNamesWithCompletionHandler:^(NSArray<NSString *> *all, NSError *bad) { found = all; }];
  CHECK(waits(^{ return (BOOL)(found != nil); }) && [found isEqual:@[ @"total", @"twice" ]]);
  MLModelConfiguration *c = [MLModelConfiguration new];
  c.functionName = @"total";
  __block MLModel *second;
  [MLModel loadModelAsset:asset configuration:c completionHandler:^(MLModel *it, NSError *bad) { second = it; }];
  CHECK(waits(^{ return (BOOL)(second != nil); }));
  MLStateConstraint *held = second.modelDescription.stateDescriptionsByName[@"sum"].stateConstraint;
  CHECK([held.bufferShape isEqual:@[ @2 ]] && held.dataType == MLMultiArrayDataTypeFloat32);
  MLState *state = [second newState];
  id<MLFeatureProvider> given = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x" : row(@[ @1, @2 ])} error:NULL];
  for (int k = 0; k < 2; k++) out = [second predictionFromFeatures:given usingState:state error:&e];
  CHECK(near([out featureValueForName:@"y"].multiArrayValue, @[ @2, @4 ]));
  [state getMultiArrayForStateNamed:@"sum" handler:^(MLMultiArray *a) {
    CHECK(near(a, @[ @2, @4 ]));
    a[0] = @10;
  }];
  out = [second predictionFromFeatures:given usingState:state error:&e];
  CHECK(near([out featureValueForName:@"y"].multiArrayValue, @[ @11, @6 ]));
  MLState *none = nil;
  CHECK(near([[second predictionFromFeatures:given usingState:none error:&e] featureValueForName:@"y"].multiArrayValue, @[ @1, @2 ]));

  CHECK(near([[second predictionFromFeatures:given error:&e] featureValueForName:@"y"].multiArrayValue, @[ @1, @2 ]));  // without a state

  // A package: the model with its weights in a file beside it.
  NSData *beside = M(1, @[ M(2, @[ M(2, typeOf(kFloat, @[ @2 ])), M(5, @[ T(1, @"@model_path/weights/weight.bin"), V(2, 64) ]) ]) ]);
  NSData *packed = program(@[ in ], @[ y ], @[ @"x" ], @[ op(@"const", @{@"val" : beside}, @[ @"w" ], nil), op(@"mul", (@{@"x" : x, @"y" : name(@"w")}), @[ @"y" ], nil) ], @[ @"y" ]);
  NSURL *package = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"Made.mlpackage"], *data = [package URLByAppendingPathComponent:@"Data/com.apple.CoreML"];
  NSFileManager *files = NSFileManager.defaultManager;
  [files removeItemAtURL:package error:NULL];
  [files createDirectoryAtURL:[data URLByAppendingPathComponent:@"weights"] withIntermediateDirectories:YES attributes:nil error:NULL];
  struct { uint32_t count, version; uint64_t none[7]; uint32_t mark, type; uint64_t size, offset, more[5]; float w[2]; } file = {1, 2, {0}, 0xDEADBEEF, 2, 8, 128, {0}, {3, 10}};
  NSData *weights = [NSData dataWithBytes:&file length:136];
  [weights writeToURL:[data URLByAppendingPathComponent:@"weights/weight.bin"] atomically:YES];
  [packed writeToURL:[data URLByAppendingPathComponent:@"model.mlmodel"] atomically:YES];
  NSDictionary *(^item)(NSString *) = ^(NSString *path) { return @{@"author" : @"com.apple.CoreML", @"description" : @"", @"name" : path.lastPathComponent, @"path" : path}; };
  NSDictionary *manifest = @{@"fileFormatVersion" : @"1.0.0", @"rootModelIdentifier" : @"A", @"itemInfoEntries" : @{@"A" : item(@"com.apple.CoreML/model.mlmodel"), @"B" : item(@"com.apple.CoreML/weights")}};
  NSURL *list = [package URLByAppendingPathComponent:@"Manifest.json"];
  [[NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL] writeToURL:list atomically:YES];
  NSURL *folder = [MLModel compileModelAtURL:package error:&e];
  SAME(folder.lastPathComponent, @"Made.mlmodelc");
  [files removeItemAtURL:[data URLByAppendingPathComponent:@"weights/weight.bin"] error:NULL];
  m = folder ? [MLModel modelWithContentsOfURL:folder error:&e] : nil;
  CHECK(near([ask(m, @{@"x" : row(@[ @1, @2 ])}) featureValueForName:@"y"].multiArrayValue, @[ @3, @20 ]));
  CHECK(![MLModel compileModelAtURL:package error:&e] && [e.localizedDescription containsString:@"weight.bin"]);
  asset = [MLModelAsset modelAssetWithSpecificationData:packed blobMapping:@{[NSURL URLWithString:@"weights/weight.bin"] : weights} error:&e];
  CHECK(asset != nil);
  // A package that points outside of itself, and one without a list.
  NSDictionary *outside = @{@"fileFormatVersion" : @"1.0.0", @"rootModelIdentifier" : @"A", @"itemInfoEntries" : @{@"A" : item(@"../../Made.mlmodel")}};
  [[NSJSONSerialization dataWithJSONObject:outside options:0 error:NULL] writeToURL:list atomically:YES];
  CHECK(![MLModel compileModelAtURL:package error:&e] && e.code == MLModelErrorIO);
  [files removeItemAtURL:list error:NULL];
  CHECK(![MLModel compileModelAtURL:package error:&e] && e.code == MLModelErrorIO);

  // What does not run is refused by name; and what is cut short does no harm.
  CHECK(!loaded(program(@[ in ], @[ y ], @[ @"x" ], @[ op(@"of_no_kind", @{@"x" : x}, @[ @"y" ], nil) ], @[ @"y" ]), &e) && [e.localizedDescription containsString:@"of_no_kind"]);
  for (NSUInteger cut = 1; cut < several.length; cut += 5) (void)loaded([several subdataWithRange:NSMakeRange(0, cut)], &e);
}
