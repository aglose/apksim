// The models that are not networks: linear, support vectors, trees, neighbours, and what makes features of features.
#import "ML_Tensor.h"

static ApxMLRun bad(NSString **wrong, NSString *what) {
  *wrong = what;
  return nil;
}
static ApxMLFeatures *none(NSString **wrong, NSString *what) {
  *wrong = what;
  return nil;
}
static inline const double *D(NSData *d) { return d.bytes; }
static inline NSInteger N(NSData *d) { return (NSInteger)(d.length / 8); }

// All numbers of the inputs in one row: a regressor has one array, or a number for each feature.
static NSData *row(MLModelDescription *d, ApxMLFeatures *in, NSInteger need, NSString **wrong) {
  NSMutableData *all = [NSMutableData data];
  for (MLFeatureDescription *f in d._apxInputs) {
    MLFeatureValue *v = in[f.name];
    double one = v.type == MLFeatureTypeInt64 ? (double)v.int64Value : v.doubleValue;
    MLMultiArray *a = v.multiArrayValue;
    if (a) ApxMLEach(a, ^(NSInteger i, void *at) { double x = ApxMLGet(at, a.dataType); [all appendBytes:&x length:8]; });
    else if (v.type == MLFeatureTypeInt64 || v.type == MLFeatureTypeDouble) [all appendBytes:&one length:8];
  }
  if (need < 0 || N(all) == need) return all;
  *wrong = [NSString stringWithFormat:@"The model takes %ld numbers and was given %ld", (long)need, (long)N(all)];
  return nil;
}
MLFeatureValue *ApxMLOut(MLFeatureDescription *f, const double *v, NSInteger n) {
  if (f.type == MLFeatureTypeInt64) return [MLFeatureValue featureValueWithInt64:n ? (int64_t)llround(v[0]) : 0];
  if (f.type != MLFeatureTypeMultiArray) return [MLFeatureValue featureValueWithDouble:n ? v[0] : 0];
  NSArray<NSNumber *> *shape = f.multiArrayConstraint.shape;
  NSInteger want = shape.count ? 1 : -1;
  for (NSNumber *s in shape) if (__builtin_mul_overflow(want, s.integerValue, &want)) want = -1;
  if (want != n) shape = @[ @(n) ];
  MLMultiArrayDataType type = f.multiArrayConstraint.dataType;
  MLMultiArray *a = [[MLMultiArray alloc] initWithShape:shape dataType:type error:NULL];
  int size = ApxMLSize(type);
  for (NSInteger i = 0; a && i < n; i++) ApxMLPut((char *)a.dataPointer + i * size, type, v[i]);
  return a ? [MLFeatureValue featureValueWithMultiArray:a] : nil;
}
ApxMLFeatures *ApxMLClassified(MLModelDescription *d, NSArray *labels, const double *p) {
  NSMutableDictionary *out = [NSMutableDictionary dictionary], *all = [NSMutableDictionary dictionary];
  NSUInteger best = 0;
  for (NSUInteger i = 0; i < labels.count; i++) {
    all[labels[i]] = @(p[i]);
    if (p[i] > p[best]) best = i;
  }
  if (d.predictedFeatureName && labels.count) out[d.predictedFeatureName] = ApxMLValue(labels[best]);
  if (d.predictedProbabilitiesName) out[d.predictedProbabilitiesName] = [MLFeatureValue featureValueWithDictionary:all error:NULL];
  return out;
}
static ApxMLFeatures *predicted(MLModelDescription *d, const double *v, NSInteger n) {
  NSString *name = d.predictedFeatureName ?: d._apxOutputs.firstObject.name;
  MLFeatureValue *out = name ? ApxMLOut(d.outputDescriptionsByName[name], v, n) : nil;
  return out ? @{name : out} : @{};
}
static double sigmoid(double x) { return 1 / (1 + exp(-x)); }
static double probit(double x) { return erfc(-x / M_SQRT2) / 2; }
static void softmax(double *v, NSInteger n) {
  double most = -INFINITY, sum = 0;
  for (NSInteger i = 0; i < n; i++) most = MAX(most, v[i]);
  for (NSInteger i = 0; i < n; i++) sum += v[i] = exp(v[i] - most);
  for (NSInteger i = 0; i < n; i++) v[i] /= sum;
}
static void share(double *v, NSInteger n) {
  double sum = 0;
  for (NSInteger i = 0; i < n; i++) sum += v[i];
  for (NSInteger i = 0; i < n; i++) v[i] = sum > 0 ? v[i] / sum : 1.0 / n;
}

// ---- Linear ----
static ApxMLRun linear(ApxPB m, BOOL classes, MLModelDescription *d, NSString **wrong) {
  NSMutableArray<NSData *> *weights = [NSMutableArray array];
  for (ApxPB all = m, *at = &all; at; at = NULL)
    for (ApxPBField f; ApxPBNext(at, &f);) if (f.field == 1 && f.wire == 2) [weights addObject:ApxPBDoubles(f.bytes, 1)];
  NSData *offset = ApxPBDoubles(m, 2);
  int64_t after = ApxPBInt(m, 3, 0), encoding = ApxPBInt(m, 4, 0);
  NSInteger rows = (NSInteger)weights.count, wide = N(weights.firstObject);
  for (NSData *w in weights) if (N(w) != wide) return bad(wrong, @"The rows of weights have different lengths");
  if (!rows || N(offset) != rows) return bad(wrong, @"There is not an offset for each row of weights");
  NSArray *labels = classes ? ApxMLLabels(m) : nil;
  NSInteger n = (NSInteger)labels.count;
  if (classes && (n < 2 || !(rows == n - 1 ? n == 2 || encoding == 0 : rows == n && encoding == 1))) return bad(wrong, @"The number of classes does not go with the rows of weights");
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSData *x = row(d, in, wide, why);
    if (!x) return nil;
    NSMutableData *made = [NSMutableData dataWithLength:(NSUInteger)(MAX(rows, n)) * 8];
    double *v = made.mutableBytes, *y = classes && rows < n ? v + 1 : v;  // UNDOCUMENTED: the first class is the one of reference
    for (NSInteger r = 0; r < rows; r++) {
      const double *w = D(weights[(NSUInteger)r]);
      y[r] = D(offset)[r];
      for (NSInteger i = 0; i < wide; i++) y[r] += w[i] * D(x)[i];
    }
    if (!classes) {
      for (NSInteger r = 0; r < rows; r++) v[r] = after == 1 ? sigmoid(v[r]) : after == 2 ? probit(v[r]) : v[r];
      return predicted(d, v, rows);
    }
    if (rows < n && n > 2 && after == 0) softmax(v, n);
    else {
      for (NSInteger r = 0; r < rows; r++) y[r] = after == 0 ? sigmoid(y[r]) : probit(y[r]);
      if (rows < n) {  // UNDOCUMENTED for more than two classes: the class of reference has what the others leave
        for (NSInteger r = 0; r < rows; r++) v[0] += y[r];
        v[0] = MAX(1 - v[0], 0);
        if (n > 2) share(v, n);
      }
      else share(v, n);
    }
    return ApxMLClassified(d, labels, v);
  };
}

// ---- Support vectors ----
typedef double (^Kernel)(NSInteger vector, const double *x);
// `count` gets the number of vectors and `wide` the length of the longest.
static Kernel kernel(ApxPB m, uint32_t sparse, NSInteger *count, NSInteger *wide, NSString **wrong) {
  NSMutableArray<NSData *> *vectors = [NSMutableArray array];  // dense: values; sparse: pairs of an index from 0 and a value
  ApxPB all;
  BOOL pairs = ApxPBHas(m, sparse, &all);
  if (!pairs) all = ApxPBSub(m, sparse + 1);
  *wide = 0;
  for (ApxPBField f; ApxPBNext(&all, &f);) {
    if (f.field != 1 || f.wire != 2) continue;
    NSMutableData *v = pairs ? [NSMutableData data] : (id)ApxPBDoubles(f.bytes, 1);
    for (ApxPBField node; pairs && ApxPBNext(&f.bytes, &node);) {
      double pair[2] = {(double)ApxPBInt(node.bytes, 1, 0) - 1, ApxPBReal(node.bytes, 2, 0)};
      if (pair[0] < 0 || pair[0] > 1 << 24) return bad(wrong, @"A support vector has an index that is none"), nil;
      [v appendBytes:pair length:16];
      *wide = MAX(*wide, (NSInteger)pair[0] + 1);
    }
    if (!pairs) *wide = MAX(*wide, N(v));
    [vectors addObject:v];
  }
  *count = (NSInteger)vectors.count;
  ApxPB k = ApxPBSub(m, 1), sub = {0};
  uint32_t kind = 1;
  for (uint32_t i = 1; i <= 4; i++) if (ApxPBHas(k, i, &sub)) kind = i;
  sub = ApxPBSub(k, kind);
  double gamma = ApxPBReal(sub, kind == 3 ? 3 : 1, 0), c = ApxPBReal(sub, 2, 0), degree = (double)ApxPBInt(sub, 1, 0);
  NSInteger width = *wide;
  return ^double(NSInteger i, const double *x) {
    NSData *v = vectors[(NSUInteger)i];
    const double *s = D(v);
    double dot = 0, apart = 0;
    if (kind == 2) {  // |x - s|² = |x|² - 2xs + |s|², as the vectors may be sparse
      for (NSInteger j = 0; j < width; j++) apart += x[j] * x[j];
      for (NSInteger j = 0; j < (pairs ? N(v) / 2 : N(v)); j++) {
        double at = pairs ? x[(NSInteger)s[2 * j]] : x[j], w = pairs ? s[2 * j + 1] : s[j];
        apart += (at - w) * (at - w) - at * at;
      }
      return exp(-gamma * apart);
    }
    for (NSInteger j = 0; j < (pairs ? N(v) / 2 : N(v)); j++) dot += pairs ? x[(NSInteger)s[2 * j]] * s[2 * j + 1] : x[j] * s[j];
    return kind == 1 ? dot : kind == 3 ? pow(gamma * dot + c, degree) : tanh(gamma * dot + c);
  };
}
// A row for the kernel: sparse vectors do not tell how long the input is, only the least.
static NSData *enough(MLModelDescription *d, ApxMLFeatures *in, NSInteger wide, NSString **why) {
  NSMutableData *x = (id)row(d, in, -1, why);
  if (N(x) >= wide) return x;
  *why = [NSString stringWithFormat:@"The model takes %ld numbers and was given %ld", (long)wide, (long)N(x)];
  return nil;
}
static ApxMLRun vectorRegressor(ApxPB m, MLModelDescription *d, NSString **wrong) {
  NSInteger count, wide;
  Kernel k = kernel(m, 2, &count, &wide, wrong);
  NSData *alpha = ApxPBDoubles(ApxPBSub(m, 4), 1);
  double rho = ApxPBReal(m, 5, 0);
  if (!k) return nil;
  if (N(alpha) != count) return bad(wrong, @"There is not a coefficient for each support vector");
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSData *x = enough(d, in, wide, why);
    double sum = -rho;
    for (NSInteger i = 0; x && i < count; i++) sum += D(alpha)[i] * k(i, D(x));
    return x ? predicted(d, &sum, 1) : nil;
  };
}
// The chances of n classes from those of each pair: the second method of Wu, Lin and Weng, "Probability estimates for multi-class classification by
// pairwise coupling" (Journal of Machine Learning Research 5, 2004). r[i * n + j]: i rather than j.
static void couple(const double *r, NSInteger n, double *p) {
  double *q = calloc((size_t)(n * n + n), 8), *qp = q + n * n;
  for (NSInteger i = 0; i < n; i++) {
    p[i] = 1.0 / n;
    for (NSInteger j = 0; j < n; j++) {
      if (j == i) continue;
      q[i * n + i] += r[j * n + i] * r[j * n + i];
      q[i * n + j] = -r[j * n + i] * r[i * n + j];
    }
  }
  for (int round = 0; round < 100; round++) {
    double pqp = 0, most = 0;
    for (NSInteger i = 0; i < n; i++) {
      qp[i] = 0;
      for (NSInteger j = 0; j < n; j++) qp[i] += q[i * n + j] * p[j];
      pqp += p[i] * qp[i];
    }
    for (NSInteger i = 0; i < n; i++) most = MAX(most, fabs(qp[i] - pqp));
    if (most < 0.005 / n) break;
    for (NSInteger i = 0; i < n; i++) {
      double step = (pqp - qp[i]) / q[i * n + i];
      p[i] += step;
      pqp = (pqp + step * (step * q[i * n + i] + 2 * qp[i])) / (1 + step) / (1 + step);
      for (NSInteger j = 0; j < n; j++) qp[j] = (qp[j] + step * q[i * n + j]) / (1 + step), p[j] /= 1 + step;
    }
  }
  free(q);
}
static ApxMLRun vectorClassifier(ApxPB m, MLModelDescription *d, NSString **wrong) {
  NSInteger count, wide;
  Kernel k = kernel(m, 3, &count, &wide, wrong);
  if (!k) return nil;
  NSArray *labels = ApxMLLabels(m);
  NSInteger n = (NSInteger)labels.count, total = 0;
  NSData *per = ApxPBInts(m, 2), *rho = ApxPBDoubles(m, 6), *a = ApxPBDoubles(m, 7), *b = ApxPBDoubles(m, 8);
  NSMutableArray<NSData *> *alpha = [NSMutableArray array];
  for (ApxPB all = m, *at = &all; at; at = NULL)
    for (ApxPBField f; ApxPBNext(at, &f);) if (f.field == 5 && f.wire == 2) [alpha addObject:ApxPBDoubles(f.bytes, 1)];
  const int64_t *each = per.bytes;
  BOOL ok = n >= 2 && n <= 1000 && N(per) == n && (NSInteger)alpha.count == n - 1 && N(rho) == n * (n - 1) / 2 && (!a.length || (N(a) == N(rho) && N(b) == N(rho)));
  for (NSInteger i = 0; ok && i < n; i++) ok = each[i] >= 0 && each[i] <= count - total && (total += each[i], YES);
  for (NSData *row in alpha) if (N(row) != count) ok = NO;
  if (!ok || total != count) return bad(wrong, @"The support vectors, the coefficients and the classes do not go together");
  // One against one, the coefficients stored as those of a libsvm model (https://github.com/cjlin1/libsvm, README): for the pair i and j row j - 1 has
  // those of i's vectors and row i those of j's.
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSData *x = enough(d, in, wide, why);
    if (!x) return nil;
    const int64_t *size = per.bytes;
    NSMutableData *room = [NSMutableData dataWithLength:(NSUInteger)(count + 2 * n + n * n) * 8];
    double *near = room.mutableBytes, *votes = near + count, *start = votes + n, *pairs = start + n;
    for (NSInteger i = 0; i < count; i++) near[i] = k(i, D(x));
    for (NSInteger i = 1; i < n; i++) start[i] = start[i - 1] + (double)size[i - 1];
    NSInteger pair = 0;
    for (NSInteger i = 0; i < n; i++)
      for (NSInteger j = i + 1; j < n; j++, pair++) {
        double sum = -D(rho)[pair];
        NSInteger si = (NSInteger)start[i], sj = (NSInteger)start[j];
        for (NSInteger s = 0; s < size[i]; s++) sum += D(alpha[(NSUInteger)j - 1])[si + s] * near[si + s];
        for (NSInteger s = 0; s < size[j]; s++) sum += D(alpha[(NSUInteger)i])[sj + s] * near[sj + s];
        votes[sum > 0 ? i : j]++;
        if (a.length) {
          double p = MIN(MAX(sigmoid(-(D(a)[pair] * sum + D(b)[pair])), 1e-7), 1 - 1e-7);
          pairs[i * n + j] = p, pairs[j * n + i] = 1 - p;
        }
      }
    if (a.length) couple(pairs, n, votes);
    else share(votes, n);
    return ApxMLClassified(d, labels, votes);
  };
}

// ---- Trees ----
typedef struct { uint64_t tree, id; int64_t how, feature, yes, no; double value; BOOL missing, inner; NSInteger leaf, leaves; } Node;
typedef struct { NSInteger index; double value; } Leaf;
static int byName(const void *a, const void *b) {
  const Node *x = a, *y = b;
  return x->tree != y->tree ? (x->tree < y->tree ? -1 : 1) : x->id != y->id ? (x->id < y->id ? -1 : 1) : 0;
}
static ApxMLRun trees(ApxPB m, BOOL classes, MLModelDescription *d, NSString **wrong) {
  ApxPB t = ApxPBSub(m, 1);
  NSMutableData *nodes = [NSMutableData data], *leaves = [NSMutableData data];
  int64_t after = ApxPBInt(m, 2, 0), dims = ApxPBInt(t, 2, 1);
  NSData *base = ApxPBDoubles(t, 3);
  NSArray *labels = classes ? ApxMLLabels(m) : nil;
  NSInteger n = (NSInteger)labels.count, wide = 0;
  if (dims < 1 || dims > 1 << 20 || (base.length && N(base) != dims) || (classes && !(dims == n || (dims == 1 && n == 2)))) return bad(wrong, @"The numbers that the trees give do not go with the classes");
  for (ApxPBField f; ApxPBNext(&t, &f);) {
    if (f.field != 1 || f.wire != 2) continue;
    ApxPB one = f.bytes;
    Node x = {(uint64_t)ApxPBInt(one, 1, 0), (uint64_t)ApxPBInt(one, 2, 0), ApxPBInt(one, 3, 0), ApxPBInt(one, 10, 0), ApxPBInt(one, 12, 0), ApxPBInt(one, 13, 0), ApxPBReal(one, 11, 0), ApxPBInt(one, 14, 0) != 0,
              NO, (NSInteger)(leaves.length / sizeof(Leaf)), 0};
    for (ApxPBField e; ApxPBNext(&one, &e);) {
      if (e.field != 20) continue;
      Leaf leaf = {ApxPBInt(e.bytes, 1, 0), ApxPBReal(e.bytes, 2, 0)};
      if (leaf.index < 0 || leaf.index >= dims) return bad(wrong, @"A leaf adds to a number that is none");
      [leaves appendBytes:&leaf length:sizeof leaf];
      x.leaves++;
    }
    if (x.how < 0 || x.how > 6 || x.feature < 0 || x.feature > 1 << 24) return bad(wrong, @"A node of a tree is of no known kind");
    if (x.how != 6) wide = MAX(wide, (NSInteger)x.feature + 1);
    [nodes appendBytes:&x length:sizeof x];
  }
  Node *all = nodes.mutableBytes;
  size_t count = nodes.length / sizeof(Node);
  if (!count) return bad(wrong, @"There is no tree");
  qsort(all, count, sizeof(Node), byName);
  for (size_t i = 0; i < count; i++) {  // a name becomes a place
    if (all[i].how == 6) continue;
    int64_t *way[2] = {&all[i].yes, &all[i].no};
    for (int w = 0; w < 2; w++) {
      Node key = {.tree = all[i].tree, .id = (uint64_t)*way[w]}, *to = bsearch(&key, all, count, sizeof(Node), byName);
      if (!to || to->inner || to == &all[i]) return bad(wrong, @"A branch of a tree leads to no node, or two lead to one");
      to->inner = YES;  // no node has two parents: there is no way round
      *way[w] = to - all;
    }
  }
  NSMutableData *roots = [NSMutableData data];
  for (size_t i = 0; i < count; i++) if (!all[i].inner) [roots appendBytes:&(int64_t){(int64_t)i} length:8];
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSData *x = enough(d, in, wide, why);
    if (!x) return nil;
    const Node *node = nodes.bytes;
    const Leaf *leaf = leaves.bytes;
    NSMutableData *made = [NSMutableData dataWithLength:(NSUInteger)MAX((NSInteger)dims, n) * 8];
    double *v = made.mutableBytes;
    if (base.length) memcpy(v, base.bytes, base.length);
    for (NSUInteger r = 0; r < roots.length / 8; r++) {
      const Node *at = node + ((const int64_t *)roots.bytes)[r];
      while (at->how != 6) {
        double a = D(x)[at->feature], b = at->value;
        BOOL yes = a != a ? at->missing : at->how == 0 ? a <= b : at->how == 1 ? a < b : at->how == 2 ? a >= b : at->how == 3 ? a > b : at->how == 4 ? a == b : a != b;
        at = node + (yes ? at->yes : at->no);
      }
      for (NSInteger i = 0; i < at->leaves; i++) v[leaf[at->leaf + i].index] += leaf[at->leaf + i].value;
    }
    if (classes && dims == 1) {  // one number for two classes: that of the second
      double s = v[0];
      v[1] = after ? sigmoid(s) : s;
      v[0] = 1 - v[1];
    } else if (after == 2) for (NSInteger i = 0; i < dims; i++) v[i] = sigmoid(v[i]);
    else if (after == 1) softmax(v, (NSInteger)dims);
    else if (after == 3) v[0] = 0, softmax(v, (NSInteger)dims);
    return classes ? ApxMLClassified(d, labels, v) : predicted(d, v, (NSInteger)dims);
  };
}

// ---- Neighbours ----
static ApxMLRun neighbours(ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong) {
  ApxPB index = ApxPBSub(m, 1);
  int64_t wide = ApxPBInt(index, 1, 0), k = ApxPBInt(ApxPBSub(m, 3), 1, 1);
  id wanted = about->parameters[MLParameterKey.numberOfNeighbors];
  if ([wanted isKindOfClass:NSNumber.class]) k = [wanted longLongValue];
  if (d.isUpdatable) [d _apxParameter:MLParameterKey.numberOfNeighbors message:ApxPBSub(m, 3) kind:0];
  NSMutableArray<NSData *> *samples = [NSMutableArray array];
  for (ApxPBField f; ApxPBNext(&index, &f);) if (f.field == 2 && f.wire == 2) [samples addObject:ApxPBFloats(f.bytes, 1)];
  NSMutableArray *of = [ApxMLLabels(m) mutableCopy] ?: [NSMutableArray array], *labels = [[NSOrderedSet orderedSetWithArray:of].array mutableCopy];  // `of`: that of each sample
  id other = ApxPBHas(m, 110, NULL) ? ApxPBText(m, 110) : ApxPBHas(m, 111, NULL) ? @(ApxPBInt(m, 111, 0)) : nil;
  BOOL weighted = ApxPBHas(m, 210, NULL), ok = wide > 0 && k > 0 && of.count == samples.count;
  for (NSData *s in samples) if ((int64_t)s.length != wide * 4) ok = NO;
  if (!ok) return bad(wrong, @"The samples, their labels and the number of dimensions do not go together");
  [d _apxLabels:labels updatable:d.isUpdatable];
  NSMutableDictionary<id, NSNumber *> *place = [NSMutableDictionary dictionary];
  for (id l in labels) place[l] = @(place.count);
  if (about->learner && d.isUpdatable) {
    BOOL texts = !ApxPBHas(m, 101, NULL);
    NSUInteger had = samples.count;
    about->learner->learn = ^BOOL(NSArray<ApxMLFeatures *> *examples, NSDictionary *parameters, double *loss, NSString **why) {
      for (ApxMLFeatures *one in examples) {
        NSData *x = row(d, one, (NSInteger)wide, why);
        MLFeatureValue *v = one[d.predictedFeatureName ?: @""];
        id label = v.type == MLFeatureTypeString ? v.stringValue : v.type == MLFeatureTypeInt64 ? @(v.int64Value) : nil;
        if (!x) return NO;
        if (!label || [label isKindOfClass:NSString.class] != texts) return none(why, @"An example has no label of the kind that the model has") != nil;
        NSMutableData *s = [NSMutableData dataWithLength:(NSUInteger)wide * 4];
        for (NSInteger i = 0; i < wide; i++) ((float *)s.mutableBytes)[i] = (float)D(x)[i];
        [samples addObject:s], [of addObject:label];
        if (!place[label]) place[label] = @(place.count), [labels addObject:label];
      }
      [d _apxLabels:labels updatable:YES];
      return YES;
    };
    about->learner->result = ^NSData * {
      // The new samples go behind the others, and so do their labels.
      NSMutableData *all = [[NSData dataWithBytes:ApxPBSub(m, 1).at length:(NSUInteger)(ApxPBSub(m, 1).end - ApxPBSub(m, 1).at)] mutableCopy], *names = [NSMutableData data];
      for (NSUInteger i = had; i < samples.count; i++) {
        NSMutableData *s = [NSMutableData data];
        ApxPBPut(s, 1, samples[i].bytes, samples[i].length);
        ApxPBPut(all, 2, s.bytes, s.length);
      }
      for (id l in of) {
        if (!texts) ApxPBPutInt(names, 1, [l longLongValue]);
        else ApxPBPut(names, 1, [l UTF8String], strlen([l UTF8String]));
      }
      NSMutableData *to = [NSMutableData data];
      ApxPB rest = m;
      const uint8_t *from = rest.at;
      for (ApxPBField f; ApxPBNext(&rest, &f); from = rest.at) if (f.field != 1 && f.field != 100 && f.field != 101) [to appendBytes:from length:(NSUInteger)(rest.at - from)];
      ApxPBPut(to, 1, all.bytes, all.length), ApxPBPut(to, texts ? 100 : 101, names.bytes, names.length);
      return to;
    };
  }
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSData *x = row(d, in, (NSInteger)wide, why);
    if (!x) return nil;
    if (!samples.count) return d.predictedFeatureName && other ? @{d.predictedFeatureName : ApxMLValue(other)} : none(why, @"The model has no samples yet");
    NSMutableArray<NSArray<NSNumber *> *> *near = [NSMutableArray array];
    for (NSUInteger i = 0; i < samples.count; i++) {
      const float *s = samples[i].bytes;
      double apart = 0;
      for (NSInteger j = 0; j < wide; j++) apart += (D(x)[j] - s[j]) * (D(x)[j] - s[j]);
      [near addObject:@[ @(apart), @(i) ]];
    }
    [near sortWithOptions:NSSortStable usingComparator:^(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    NSMutableData *votes = [NSMutableData dataWithLength:labels.count * 8];
    double *v = votes.mutableBytes;
    for (NSUInteger i = 0; i < MIN((NSUInteger)k, near.count); i++) v[place[of[near[i][1].unsignedIntegerValue]].unsignedIntegerValue] += weighted ? 1 / MAX(near[i][0].doubleValue, 1e-12) : 1;
    share(v, (NSInteger)labels.count);
    return ApxMLClassified(d, labels, v);
  };
}

// ---- Features of features ----
static NSDictionary *map(ApxPB m, BOOL texts, BOOL toTexts) {  // field 1 of StringToInt64Map and the like: entries with a key and a value, each of its kind
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 1) continue;
    id sides[2] = {texts ? @"" : @0, toTexts ? @"" : @0};  // a side that is not there has the value of nothing
    for (ApxPBField side; ApxPBNext(&f.bytes, &side);)
      if ((side.field == 1 || side.field == 2) && (side.wire == 2) == (side.field == 1 ? texts : toTexts)) {
        double real = 0;
        if (side.wire == 1) memcpy(&real, &side.number, 8);
        sides[side.field - 1] = side.wire == 2 ? ([[NSString alloc] initWithBytes:side.bytes.at length:(NSUInteger)(side.bytes.end - side.bytes.at) encoding:NSUTF8StringEncoding] ?: @"") : side.wire == 1 ? @(real) : @((int64_t)side.number);
      }
    all[sides[0]] = sides[1];
  }
  return all;
}
// ---- Boxes that lie on each other ----
static NSInteger rowsOf(MLModelDescription *d, NSString *name, NSInteger found) {  // how many the description wants
  MLMultiArrayConstraint *c = d.outputDescriptionsByName[name].multiArrayConstraint;
  NSRange r = c.shapeConstraint.type == MLMultiArrayShapeConstraintTypeRange && c.shapeConstraint.sizeRangeForDimension.count ? c.shapeConstraint.sizeRangeForDimension[0].rangeValue : NSMakeRange(0, 0);
  if (r.length) return MIN(MAX(found, (NSInteger)r.location), (NSInteger)(r.location + r.length - 1));
  return c.shape.count == 2 && c.shape[0].integerValue > 0 ? c.shape[0].integerValue : found;
}
static ApxMLRun boxes(ApxPB m, MLModelDescription *d, NSString **wrong) {
  NSString *(^name)(uint32_t) = ^(uint32_t f) { return ApxPBText(m, f) ?: @""; };
  NSString *scoresIn = name(200), *placesIn = name(201), *overlapIn = name(202), *leastIn = name(203), *scoresOut = name(210), *placesOut = name(211);
  double overlap = ApxPBReal(m, 110, 0), least = ApxPBReal(m, 111, 0);
  BOOL perClass = ApxPBInt(ApxPBSub(m, 1), 1, 0) != 0;
  if (!scoresIn.length || !placesIn.length || !scoresOut.length || !placesOut.length) return bad(wrong, @"The model does not say where its boxes come from and go to");
  [d _apxLabels:ApxMLLabels(m) updatable:NO];
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    MLMultiArray *scores = in[scoresIn].multiArrayValue, *places = in[placesIn].multiArrayValue;
    if (scores.shape.count != 2 || places.shape.count != 2 || places.shape[1].integerValue != 4 || ![scores.shape[0] isEqual:places.shape[0]]) return none(why, @"Boxes and their confidences do not go together");
    NSInteger n = scores.shape[0].integerValue, k = scores.shape[1].integerValue;
    NSMutableData *p = [NSMutableData dataWithLength:(NSUInteger)(n * 4) * 4], *s = [NSMutableData dataWithLength:(NSUInteger)(n * k) * 4];
    float *pv = p.mutableBytes, *sv = s.mutableBytes;
    ApxMLEach(places, ^(NSInteger i, void *at) { pv[i] = (float)ApxMLGet(at, places.dataType); });
    ApxMLEach(scores, ^(NSInteger i, void *at) { sv[i] = (float)ApxMLGet(at, scores.dataType); });
    // UNDOCUMENTED: a box is as sure as its likeliest class is.
    NSArray<NSNumber *> *kept = suppress(pv, sv, n, k, (float)(in[overlapIn] ? in[overlapIn].doubleValue : overlap), (float)(in[leastIn] ? in[leastIn].doubleValue : least), perClass, NSIntegerMax);
    NSInteger rows = MAX(rowsOf(d, scoresOut, (NSInteger)kept.count), rowsOf(d, placesOut, (NSInteger)kept.count));
    if (rows > 1 << 24) return none(why, @"The model wants too many boxes");
    MLMultiArray *a = [[MLMultiArray alloc] initWithShape:@[ @(rows), @(k) ] dataType:scores.dataType error:NULL], *b = [[MLMultiArray alloc] initWithShape:@[ @(rows), @4 ] dataType:places.dataType error:NULL];
    if (!a || !b) return none(why, @"There is not enough memory for the boxes");
    for (NSInteger i = 0; i < rows; i++) {
      NSInteger from = i < (NSInteger)kept.count ? kept[(NSUInteger)i].integerValue : -1;
      for (NSInteger j = 0; j < k; j++) ApxMLPut((char *)a.dataPointer + (i * k + j) * ApxMLSize(a.dataType), a.dataType, from < 0 ? 0 : sv[from * k + j]);
      for (NSInteger j = 0; j < 4; j++) ApxMLPut((char *)b.dataPointer + (i * 4 + j) * ApxMLSize(b.dataType), b.dataType, from < 0 ? 0 : pv[from * 4 + j]);
    }
    return @{scoresOut : [MLFeatureValue featureValueWithMultiArray:a], placesOut : [MLFeatureValue featureValueWithMultiArray:b]};
  };
}

ApxMLRun ApxMLMakeSimple(uint32_t kind, ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong) {
  switch (kind) {
    case 300: return linear(m, NO, d, wrong);
    case 400: return linear(m, YES, d, wrong);
    case 301: return vectorRegressor(m, d, wrong);
    case 401: return vectorClassifier(m, d, wrong);
    case 302: return trees(m, NO, d, wrong);
    case 402: return trees(m, YES, d, wrong);
    case 404: return neighbours(m, d, about, wrong);
    case 610: return boxes(m, d, wrong);
    case 900: return ^(ApxMLFeatures *in, NSString **why) { return in; };
  }
  MLFeatureDescription *from = d._apxInputs.firstObject, *to = d._apxOutputs.firstObject;
  if (!from || !to) return bad(wrong, @"The model has no input or no output");
  NSString *name = to.name;
  ApxMLFeatures *(^made)(NSData *) = ^(NSData *v) { return @{name : ApxMLOut(to, v.bytes, N(v)) ?: [MLFeatureValue undefinedFeatureValueWithType:to.type]}; };
  switch (kind) {
    case 600: {
      NSArray *all = ApxPBHas(m, 1, NULL) ? (NSArray *)ApxPBTexts(ApxPBSub(m, 1), 1) : ApxPBNumbers(ApxPBSub(m, 2), 1);
      BOOL sparse = ApxPBInt(m, 10, 0) != 0, ignore = ApxPBInt(m, 11, 0) == 1;
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        MLFeatureValue *v = in[from.name];
        id key = v.type == MLFeatureTypeString ? v.stringValue : @(v.type == MLFeatureTypeDouble ? (int64_t)v.doubleValue : v.int64Value);
        NSUInteger at = [all indexOfObject:key];
        if (at == NSNotFound && !ignore) return none(why, [NSString stringWithFormat:@"%@ is none of the categories", key]);
        if (sparse) return @{name : [MLFeatureValue featureValueWithDictionary:at == NSNotFound ? @{} : @{@(at) : @1.0} error:NULL]};
        NSMutableData *out = [NSMutableData dataWithLength:all.count * 8];
        if (at != NSNotFound) ((double *)out.mutableBytes)[at] = 1;
        return made(out);
      };
    }
    case 601: {
      uint32_t field = 0;
      for (uint32_t i = 1; i <= 7; i++) if (ApxPBHas(m, i, NULL)) field = i;
      NSData *fill = field == 1 ? [NSData dataWithBytes:&(double){ApxPBReal(m, 1, 0)} length:8] : field == 4 ? ApxPBDoubles(ApxPBSub(m, 4), 1) : nil;
      if (field == 2 || field == 5) {
        NSMutableData *whole = [NSMutableData data];
        for (NSNumber *i in field == 2 ? @[ @(ApxPBInt(m, 2, 0)) ] : ApxPBNumbers(ApxPBSub(m, 5), 1)) [whole appendBytes:&(double){i.doubleValue} length:8];
        fill = whole;
      }
      NSString *text = ApxPBText(m, 3), *gone = ApxPBText(m, 13);
      MLFeatureValue *entries = field >= 6 ? [MLFeatureValue featureValueWithDictionary:map(ApxPBSub(m, field), field == 6, NO) error:NULL] : nil;
      if (!field || (field >= 6 && !entries) || (fill && !N(fill))) return bad(wrong, @"There is nothing to put in for a missing value");
      double lost = ApxPBHas(m, 12, NULL) ? (double)ApxPBInt(m, 12, 0) : ApxPBReal(m, 11, NAN);
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        MLFeatureValue *v = in[from.name];
        if (field == 3) return @{name : !v || v.undefined || [v.stringValue isEqual:gone] ? [MLFeatureValue featureValueWithString:text] : v};
        if (entries) return @{name : !v || v.undefined ? entries : v};
        if (!v || v.undefined) return made(fill);
        NSMutableData *x = (id)row(d, in, -1, why);
        if (N(fill) != 1 && N(fill) != N(x)) return none(why, @"There is not a value to put in for each place");
        double *at = x.mutableBytes;
        for (NSInteger i = 0; i < N(x); i++) if (at[i] == lost || (lost != lost && at[i] != at[i])) at[i] = D(fill)[N(fill) == 1 ? 0 : i];
        return made(x);
      };
    }
    case 602: {  // the inputs of the list in its order, each as long as it says
      NSMutableArray *names = [NSMutableArray array];
      for (ApxPBField f; ApxPBNext(&m, &f);) if (f.field == 1) [names addObject:@[ ApxPBText(f.bytes, 1) ?: @"", @(ApxPBInt(f.bytes, 2, 0)) ]];
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        NSMutableData *all = [NSMutableData data];
        for (NSArray *one in names) {
          MLFeatureValue *v = in[one[0]];
          NSUInteger before = all.length;
          if (v.type == MLFeatureTypeDictionary) {  // whole numbers as places in a row of zeros
            [all increaseLengthBy:(NSUInteger)MIN(MAX([one[1] longLongValue], 0), 1 << 24) * 8];
            NSUInteger room = (all.length - before) / 8;
            for (NSNumber *k in v.dictionaryValue) if ([k isKindOfClass:NSNumber.class] && k.unsignedIntegerValue < room) ((double *)all.mutableBytes)[before / 8 + k.unsignedIntegerValue] = v.dictionaryValue[k].doubleValue;
          } else if (v.multiArrayValue) ApxMLEach(v.multiArrayValue, ^(NSInteger i, void *at) { double x = ApxMLGet(at, v.multiArrayValue.dataType); [all appendBytes:&x length:8]; });
          else if (v.type == MLFeatureTypeDouble || v.type == MLFeatureTypeInt64) [all appendBytes:&(double){v.type == MLFeatureTypeDouble ? v.doubleValue : (double)v.int64Value} length:8];
          if ((int64_t)(all.length - before) / 8 != [one[1] longLongValue]) return none(why, [NSString stringWithFormat:@"%@ does not have %@ numbers", one[0], one[1]]);
        }
        return made(all);
      };
    }
    case 603: {
      NSArray *all = ApxPBHas(m, 1, NULL) ? (NSArray *)ApxPBTexts(ApxPBSub(m, 1), 1) : ApxPBNumbers(ApxPBSub(m, 2), 1);
      NSMutableDictionary<id, NSNumber *> *place = [NSMutableDictionary dictionary];
      for (id k in all) if (!place[k]) place[k] = @([place count]);
      if (place.count != all.count) return bad(wrong, @"A key is listed twice");
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        NSDictionary<id, NSNumber *> *v = in[from.name].dictionaryValue;
        NSMutableData *out = [NSMutableData dataWithLength:all.count * 8];
        for (id k in v) {
          if (!place[k]) return none(why, [NSString stringWithFormat:@"%@ is none of the keys", k]);
          ((double *)out.mutableBytes)[place[k].unsignedIntegerValue] = v[k].doubleValue;
        }
        return made(out);
      };
    }
    case 604: {
      NSData *shift = ApxPBDoubles(m, 1), *scale = ApxPBDoubles(m, 2);
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        NSMutableData *x = (id)row(d, in, -1, why);
        NSInteger n = N(x);
        if ((N(shift) > 1 && N(shift) != n) || (N(scale) > 1 && N(scale) != n)) return none(why, @"There is not a scale for each number");
        double *at = x.mutableBytes;
        for (NSInteger i = 0; i < n; i++) {
          at[i] = (at[i] + (N(shift) ? D(shift)[N(shift) == 1 ? 0 : i] : 0)) * (N(scale) ? D(scale)[N(scale) == 1 ? 0 : i] : 1);
          if (to.type == MLFeatureTypeInt64 && at[i] != trunc(at[i])) return none(why, @"The scaled number is not a whole one");
        }
        return made(x);
      };
    }
    case 606: {
      BOOL texts = ApxPBHas(m, 1, NULL);
      NSDictionary *all = map(ApxPBSub(m, texts ? 1 : 2), texts, !texts);
      id other = ApxPBHas(m, 101, NULL) ? ApxPBText(m, 101) : ApxPBHas(m, 102, NULL) ? @(ApxPBInt(m, 102, 0)) : nil;
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        MLFeatureValue *v = in[from.name];
        id key = texts ? v.stringValue : @(v.int64Value), found = all[key] ?: other;
        return found ? @{name : ApxMLValue(found)} : none(why, [NSString stringWithFormat:@"%@ is none of the categories", key]);
      };
    }
    case 607: {
      int64_t how = ApxPBInt(m, 1, 0);
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        NSMutableData *x = (id)row(d, in, -1, why);
        double *at = x.mutableBytes, z = how ? 0 : -INFINITY;
        for (NSInteger i = 0; i < N(x); i++) z = how == 0 ? MAX(z, at[i]) : how == 1 ? z + fabs(at[i]) : z + at[i] * at[i];
        if (how == 2) z = sqrt(z);
        for (NSInteger i = 0; z != 0 && i < N(x); i++) at[i] /= z;
        return made(x);
      };
    }
    case 609: {
      NSData *which = ApxPBInts(m, 1);
      return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
        NSData *x = row(d, in, -1, why);
        NSMutableData *out = [NSMutableData data];
        for (NSInteger i = 0; i < N(which); i++) {
          int64_t at = ((const int64_t *)which.bytes)[i];
          if (at < 0 || at >= N(x)) return none(why, @"There is no number at the place to take");
          [out appendBytes:D(x) + at length:8];
        }
        return made(out);
      };
    }
  }
  return bad(wrong, nil);
}
