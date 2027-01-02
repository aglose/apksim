// See ML_Tensor.h.
#import "ML_Tensor.h"

@implementation ApxTensor
- (void)dealloc { free(v); }
@end
id refuse(NSString **wrong, NSString *what) {
  if (wrong && !*wrong) *wrong = what;
  return nil;
}
ApxTensor *tensor(int rank, const NSInteger *dims, NSString **why) {
  NSInteger n = 1;
  if (rank < 0 || rank > kMostRank) return refuse(why, @"An array of the network has too many dimensions");
  for (int i = 0; i < rank; i++) if (dims[i] < 1 || __builtin_mul_overflow(n, dims[i], &n) || n > kMostNumbers) return refuse(why, @"An array of the network has no size, or is too large");
  ApxTensor *t = [ApxTensor new];
  t->rank = rank, t->count = n;
  memcpy(t->dims, dims, sizeof(NSInteger) * (size_t)rank);
  return (t->v = calloc((size_t)n, sizeof(float))) ? t : refuse(why, @"There is not enough memory for the network");
}
ApxTensor *like(ApxTensor *x, NSString **why) { return tensor(x->rank, x->dims, why); }
ApxTensor *shaped(ApxTensor *x, int rank, const NSInteger *dims, NSString **why) {  // the same numbers in another shape
  ApxTensor *y = tensor(rank, dims, why);
  if (y && y->count != x->count) return refuse(why, @"The new shape of an array does not hold its numbers");
  if (y) memcpy(y->v, x->v, (size_t)x->count * sizeof(float));
  return y;
}
int axisOf(int64_t axis, int rank) { return axis < -rank || axis >= rank ? -1 : (int)(axis < 0 ? axis + rank : axis); }
NSInteger product(const NSInteger *d, int from, int to) {
  NSInteger n = 1;
  for (int i = from; i < to; i++) n *= d[i];
  return n;
}
void stepsOf(ApxTensor *x, NSInteger *s) { for (int i = x->rank - 1; i >= 0; i--) s[i] = i == x->rank - 1 ? 1 : s[i + 1] * x->dims[i + 1]; }
// Numbers taken from `x` with these steps, beginning at `from`: what transposes, slices and stretches. The caller has checked that it stays inside.
ApxTensor *taken(ApxTensor *x, NSInteger from, int rank, const NSInteger *dims, const NSInteger *steps, NSString **why) {
  ApxTensor *y = tensor(rank, dims, why);
  if (!y) return nil;
  NSInteger at[kMostRank] = {0}, inner = rank ? dims[rank - 1] : 1, step = rank ? steps[rank - 1] : 1;
  for (NSInteger done = 0; done < y->count; done += inner) {
    for (NSInteger i = 0; i < inner; i++) y->v[done + i] = x->v[from + i * step];
    for (int d = rank - 2; d >= 0; d--) {
      from += steps[d];
      if (++at[d] < dims[d]) break;
      from -= steps[d] * dims[d];
      at[d] = 0;
    }
  }
  return y;
}
// Batch, channels and the size of a channel's plane of a blob whose last three dimensions are [C, H, W].
BOOL planes(ApxTensor *x, NSInteger *b, NSInteger *c, NSInteger *plane, NSString **why) {
  if (x->rank < 3) return refuse(why, @"A layer wants an array of at least three dimensions") != nil;
  *b = product(x->dims, 0, x->rank - 3), *c = x->dims[x->rank - 3], *plane = x->dims[x->rank - 2] * x->dims[x->rank - 1];
  return YES;
}

// The shape for `x` where -1 is what is left over and, when `keep`, 0 the dimension that was there.
ApxTensor *reshaped(ApxTensor *x, NSArray<NSNumber *> *to, BOOL keep, NSString **why) {
  NSInteger dims[kMostRank], known = 1;
  int open = -1;
  if (to.count > kMostRank) return refuse(why, @"An array of the network has too many dimensions");
  for (int i = 0; i < (int)to.count; i++) {
    dims[i] = to[(NSUInteger)i].integerValue;
    if (keep && dims[i] == 0 && i < x->rank) dims[i] = x->dims[i];
    if (dims[i] == -1 && open < 0) open = i;
    else if (dims[i] < 1 || __builtin_mul_overflow(known, dims[i], &known)) return refuse(why, @"An array cannot have this shape");
  }
  if (open >= 0) dims[open] = x->count / known;
  return shaped(x, (int)to.count, dims, why);
}

// ---- Functions of one number ----
ApxTensor *each(ApxTensor *x, One f, NSString **why) {
  ApxTensor *y = like(x, why);
  for (NSInteger i = 0; y && i < y->count; i++) y->v[i] = f(x->v[i]);
  return y;
}

ApxTensor *stretched(ApxTensor *x, int rank, const NSInteger *dims, NSString **why) {  // as NumPy stretches dimensions of 1
  NSInteger steps[kMostRank], out[kMostRank];
  stepsOf(x, steps);
  for (int i = 0; i < rank; i++) {
    int from = i - (rank - x->rank);
    out[i] = from < 0 || x->dims[from] == 1 ? 0 : steps[from];
    if (from >= 0 && x->dims[from] != 1 && x->dims[from] != dims[i]) return refuse(why, @"The shapes of two arrays do not go together");
  }
  return taken(x, 0, rank, dims, out, why);
}
ApxTensor *combined(ApxTensor *a, ApxTensor *b, Two f, NSString **why) {
  NSInteger dims[kMostRank];
  int rank = MAX(a->rank, b->rank);
  for (int i = 0; i < rank; i++) {
    NSInteger x = i < rank - a->rank ? 1 : a->dims[i - rank + a->rank], y = i < rank - b->rank ? 1 : b->dims[i - rank + b->rank];
    dims[i] = x == 1 ? y : x;
  }
  NSInteger count = product(dims, 0, rank);
  if (a->rank != rank || a->count != count) a = stretched(a, rank, dims, why);
  if (a && (b->rank != rank || b->count != count)) b = stretched(b, rank, dims, why);
  ApxTensor *y = a && b ? tensor(rank, dims, why) : nil;
  for (NSInteger i = 0; y && i < count; i++) y->v[i] = f(a->v[i], b->v[i]);
  return y;
}

// ---- Along dimensions ----
ApxTensor *reduced(ApxTensor *x, unsigned axes, Reduce how, BOOL keep, double epsilon, NSString **why) {
  NSInteger dims[kMostRank], steps[kMostRank], kept[kMostRank], at[kMostRank] = {0}, n = 1;
  int rank = x->rank, left = 0;
  for (int i = rank - 1; i >= 0; i--) dims[i] = axes >> i & 1 ? 1 : x->dims[i], steps[i] = axes >> i & 1 ? 0 : n, n *= dims[i];
  for (int i = 0; i < rank; i++) if (keep || !(axes >> i & 1)) kept[left++] = dims[i];
  if (!left) kept[left++] = 1;
  ApxTensor *y = tensor(left, kept, why);
  if (!y) return nil;
  double *all = malloc((size_t)n * 16), *place = all + n, start = how == kProduct ? 1 : how == kMax || how == kArgMax || how == kLogSumExp ? -INFINITY : how == kMin || how == kArgMin ? INFINITY : 0;
  for (NSInteger i = 0; i < n; i++) all[i] = start, place[i] = 0;
  NSInteger to = 0;
  for (NSInteger i = 0; i < x->count; i++) {
    double v = x->v[i], *a = all + to;
    switch (how) {
      case kSum: case kMean: *a += v; break;
      case kLogSum: *a += v + epsilon; break;
      case kProduct: *a *= v; break;
      case kSumSquare: case kL2: *a += v * v; break;
      case kL1: *a += fabs(v); break;
      case kMax: *a = MAX(*a, v); break;
      case kMin: *a = MIN(*a, v); break;
      case kArgMax: case kArgMin:
        if (how == kArgMax ? v > *a : v < *a) {
          *a = v;
          for (int d = 0; d < rank; d++) if (axes >> d & 1) place[to] = (double)at[d];
        }
        break;
      case kLogSumExp: *a = isinf(*a) && *a < 0 ? v : MAX(*a, v) + log1p(exp(-fabs(*a - v))); break;
    }
    for (int d = rank - 1; d >= 0; d--) {
      to += steps[d];
      if (++at[d] < x->dims[d]) break;
      to -= steps[d] * x->dims[d];
      at[d] = 0;
    }
  }
  for (NSInteger i = 0; i < n; i++) y->v[i] = (float)(how == kMean ? all[i] / (double)(x->count / n) : how == kLogSum ? log(all[i]) : how == kL2 ? sqrt(all[i]) : how == kArgMax || how == kArgMin ? place[i] : all[i]);
  free(all);
  return y;
}
ApxTensor *joined(NSArray<ApxTensor *> *all, int64_t axis, NSString **why) {
  ApxTensor *first = all.firstObject;
  int along = first ? axisOf(axis, first->rank) : -1;
  if (along < 0) return refuse(why, @"Arrays cannot be put together along this dimension");
  NSInteger dims[kMostRank], total = 0;
  memcpy(dims, first->dims, sizeof dims);
  for (ApxTensor *t in all) {
    for (int i = 0; i < first->rank; i++) if (t->rank != first->rank || (i != along && t->dims[i] != dims[i])) return refuse(why, @"Arrays of different shapes cannot be put together");
    total += t->dims[along];
  }
  dims[along] = total;
  ApxTensor *y = tensor(first->rank, dims, why);
  NSInteger outer = product(dims, 0, along), inner = product(dims, along + 1, first->rank), before = 0;
  for (ApxTensor *t in y ? all : @[]) {
    NSInteger run = t->dims[along] * inner;
    for (NSInteger o = 0; o < outer; o++) memcpy(y->v + o * total * inner + before, t->v + o * run, (size_t)run * sizeof(float));
    before += run;
  }
  return y;
}
ApxTensor *mixed(NSArray<ApxTensor *> *all, int64_t axis, NSString **why) {
  ApxTensor *y = joined(all, axis, why), *x = all[0];
  if (!y) return nil;
  int at = axisOf(axis, y->rank);
  NSInteger n = x->dims[at], count = (NSInteger)all.count, inner = product(y->dims, at + 1, y->rank), outer = product(y->dims, 0, at);
  ApxTensor *z = y->dims[at] == n * count ? like(y, why) : refuse(why, @"Only arrays of the same shape can be interleaved");
  for (NSInteger o = 0; z && o < outer; o++)
    for (NSInteger i = 0; i < n * count; i++) memcpy(z->v + (o * n * count + i) * inner, y->v + (o * n * count + i % count * n + i / count) * inner, (size_t)inner * sizeof(float));
  return z;
}
ApxTensor *cut(ApxTensor *x, int axis, NSInteger from, NSInteger step, NSInteger n, NSString **why) {
  NSInteger dims[kMostRank], steps[kMostRank];
  if (n < 1 || from < 0 || from >= x->dims[axis] || from + step * (n - 1) < 0 || from + step * (n - 1) >= x->dims[axis]) return refuse(why, @"A slice is empty, or reaches out of its array");
  stepsOf(x, steps);
  memcpy(dims, x->dims, sizeof dims);
  dims[axis] = n;
  NSInteger at = from * steps[axis];
  steps[axis] *= step;
  return taken(x, at, x->rank, dims, steps, why);
}
NSArray *split(ApxTensor *x, int64_t axis, NSUInteger parts, NSArray<NSNumber *> *sizes, NSString **why) {
  int along = axisOf(axis, x->rank);
  if (along < 0 || !parts || (!sizes.count && x->dims[along] % (NSInteger)parts)) return refuse(why, @"An array cannot be split so");
  NSMutableArray *all = [NSMutableArray array];
  NSInteger from = 0;
  for (NSUInteger i = 0; i < parts; i++) {
    NSInteger n = sizes.count ? sizes[i].integerValue : x->dims[along] / (NSInteger)parts;
    ApxTensor *t = cut(x, along, from, 1, n, why);
    if (!t) return nil;
    [all addObject:t];
    from += n;
  }
  return all;
}
ApxTensor *turned(ApxTensor *x, const int64_t *order, NSString **why) {
  NSInteger dims[kMostRank], steps[kMostRank], out[kMostRank];
  unsigned seen = 0;
  stepsOf(x, steps);
  for (int i = 0; i < x->rank; i++) {
    int from = axisOf(order[i], x->rank);
    if (from < 0 || seen >> from & 1) return refuse(why, @"An array cannot be turned so");
    seen |= 1u << from;
    dims[i] = x->dims[from], out[i] = steps[from];
  }
  return taken(x, 0, x->rank, dims, out, why);
}
void soften(ApxTensor *y, int axis) {
  NSInteger n = y->dims[axis], inner = product(y->dims, axis + 1, y->rank), outer = y->count / n / inner;
  for (NSInteger o = 0; o < outer; o++)
    for (NSInteger i = 0; i < inner; i++) {
      float *v = y->v + o * n * inner + i, top = -INFINITY, sum = 0;
      for (NSInteger k = 0; k < n; k++) top = fmaxf(top, v[k * inner]);
      for (NSInteger k = 0; k < n; k++) sum += v[k * inner] = expf(v[k * inner] - top);
      for (NSInteger k = 0; k < n; k++) v[k * inner] /= sum;
    }
}

// ---- Matrices ----
// y (n × out) = x (n × in) · w, where w is [out, in], or [in, out] when `across`.
void multiply(const float *x, NSInteger n, NSInteger in, const float *w, NSInteger out, BOOL across, const float *bias, float *y) {
  for (NSInteger r = 0; r < n; r++, x += in, y += out) {
    for (NSInteger o = 0; o < out; o++) y[o] = bias ? bias[o] : 0;
    if (across) for (NSInteger i = 0; i < in; i++) for (NSInteger o = 0; o < out; o++) y[o] += x[i] * w[i * out + o];
    else for (NSInteger o = 0; o < out; o++) {
      float sum = 0;
      for (NSInteger i = 0; i < in; i++) sum += x[i] * w[o * in + i];
      y[o] += sum;
    }
  }
}

ApxTensor *flipped(ApxTensor *x, NSString **why) {  // the last two dimensions, one for the other
  int64_t order[kMostRank];
  for (int i = 0; i < x->rank; i++) order[i] = i;
  order[x->rank - 1] = x->rank - 2, order[x->rank - 2] = x->rank - 1;
  return turned(x, order, why);
}
// Rows of the one times columns of the other, the dimensions before the last two stretched, and what a single row or column becomes.
ApxTensor *matrices(ApxTensor *a, ApxTensor *b, BOOL ta, BOOL tb, NSString **why) {
  NSInteger dims[kMostRank], big[kMostRank], other[kMostRank];
  if (!a->rank || !b->rank) return refuse(why, @"A product of matrices was given a single number");
  if (a->rank == 1) a = shaped(a, 2, (NSInteger[]){1, a->dims[0]}, why);
  else if (ta) a = flipped(a, why);
  if (b->rank == 1) b = shaped(b, 2, (NSInteger[]){b->dims[0], 1}, why);
  else if (tb) b = flipped(b, why);
  if (!a || !b) return nil;
  int rank = MAX(a->rank, b->rank);
  NSInteger n = a->dims[a->rank - 2], k = a->dims[a->rank - 1], m = b->dims[b->rank - 1];
  if (b->dims[b->rank - 2] != k) return refuse(why, @"Two matrices do not go together");
  for (int i = 0; i < rank - 2; i++) {
    NSInteger x = i < rank - a->rank ? 1 : a->dims[i - rank + a->rank], y = i < rank - b->rank ? 1 : b->dims[i - rank + b->rank];
    dims[i] = big[i] = other[i] = x == 1 ? y : x;
  }
  big[rank - 2] = n, big[rank - 1] = k, other[rank - 2] = k, other[rank - 1] = m, dims[rank - 2] = n, dims[rank - 1] = m;
  a = stretched(a, rank, big, why), b = a ? stretched(b, rank, other, why) : nil;
  ApxTensor *y = b ? tensor(rank, dims, why) : nil;
  for (NSInteger i = 0; y && i < y->count / (n * m); i++) multiply(a->v + i * n * k, n, k, b->v + i * k * m, m, YES, NULL, y->v + i * n * m);
  return y;
}

// ---- Slices ----
BOOL slicing(ApxTensor *x, ApxSliced s, ApxSlice *to, NSString **why) {
  NSUInteger r = (NSUInteger)x->rank;
  for (NSArray *a in @[ s.begins ?: @[], s.ends ?: @[], s.strides ?: s.begins ?: @[], s.beginMasks ?: s.begins ?: @[], s.endMasks ?: s.begins ?: @[], s.squeeze ?: s.begins ?: @[] ])
    if (a.count != r) return refuse(why, @"A slice has not a value for each dimension") != nil;
  *to = (ApxSlice){0};
  NSInteger steps[kMostRank];
  stepsOf(x, steps);
  for (NSUInteger i = 0; i < r; i++) {
    NSInteger size = x->dims[i], step = s.strides ? s.strides[i].integerValue : 1, a = s.begins[i].integerValue, b = s.ends[i].integerValue, count = 1;
    if (a < 0) a += size;
    if (b < 0) b += size;
    BOOL one = [s.squeeze[i] boolValue];
    if (!one) {
      if (!step || step > 1 << 26 || step < -(1 << 26)) return refuse(why, @"A slice has a step of nothing") != nil;
      if ([s.beginMasks[i] boolValue]) a = step > 0 ? 0 : size - 1;
      if ([s.endMasks[i] boolValue]) b = step > 0 ? size : -1;
      a = MIN(MAX(a, 0), size - (step < 0)), b = MIN(MAX(b, -1), size);
      count = step > 0 ? (b - a + step - 1) / step : (a - b - step - 1) / -step;
    }
    if (count < 1 || a < 0 || a >= size) return refuse(why, @"A slice is empty, or reaches out of its array") != nil;
    to->from += a * steps[i];
    if (!one) to->dims[to->rank] = count, to->steps[to->rank++] = step * steps[i];
  }
  return YES;
}

// ---- Windows: convolution and pooling ----
// Along a side: from which place of the output on, and up to which, a number of the kernel that lies `at` numbers in meets the input.
static void meets(NSInteger at, NSInteger stride, NSInteger in, NSInteger out, NSInteger *first, NSInteger *end) {
  *first = at < 0 ? (-at + stride - 1) / stride : 0;
  *end = MIN(out, in > at ? (in - at + stride - 1) / stride : 0);
}
void filter(const float *x, NSInteger batch, NSInteger inC, const float *w, NSInteger outC, NSInteger groups, const ApxWindow *k, const float *bias, float *y) {
  NSInteger kernelC = inC / groups, plane = product(k->in, 0, 3), to = product(k->out, 0, 3), size = product(k->kernel, 0, 3), sw = k->stride[2];
  for (NSInteger n = 0; n < batch; n++)
    for (NSInteger o = 0; o < outC; o++, y += to) {
      for (NSInteger i = 0; bias && i < to; i++) y[i] = bias[o];
      const float *from = x + (n * inC + o / (outC / groups) * kernelC) * plane;
      for (NSInteger i = 0; i < kernelC * size; i++) {
        float weight = w[o * kernelC * size + i];
        if (weight == 0) continue;
        NSInteger at[3] = {i % size / (k->kernel[1] * k->kernel[2]), i / k->kernel[2] % k->kernel[1], i % k->kernel[2]}, first[3], end[3];
        for (int d = 0; d < 3; d++) at[d] = at[d] * k->apart[d] - k->before[d], meets(at[d], k->stride[d], k->in[d], k->out[d], first + d, end + d);
        for (NSInteger od = first[0]; od < end[0]; od++)
          for (NSInteger oy = first[1]; oy < end[1]; oy++) {
            const float *line = from + i / size * plane + ((od * k->stride[0] + at[0]) * k->in[1] + oy * k->stride[1] + at[1]) * k->in[2] + at[2];
            float *out = y + (od * k->out[1] + oy) * k->out[2];
            if (sw == 1) for (NSInteger ox = first[2]; ox < end[2]; ox++) out[ox] += weight * line[ox];
            else for (NSInteger ox = first[2]; ox < end[2]; ox++) out[ox] += weight * line[ox * sw];
          }
      }
    }
}
void unfilter(const float *x, NSInteger batch, NSInteger inC, const float *w, NSInteger outC, NSInteger groups, const ApxWindow *k, const float *bias, float *y) {
  NSInteger kernelC = outC / groups, plane = product(k->in, 0, 3), to = product(k->out, 0, 3), size = product(k->kernel, 0, 3), sw = k->stride[2];
  for (NSInteger i = 0; bias && i < batch * outC * to; i++) y[i] = bias[i / to % outC];
  for (NSInteger n = 0; n < batch; n++)
    for (NSInteger c = 0; c < inC; c++) {
      const float *from = x + (n * inC + c) * plane;
      for (NSInteger i = 0; i < kernelC * size; i++) {
        float weight = w[c * kernelC * size + i];
        if (weight == 0) continue;
        float *part = y + (n * outC + c / (inC / groups) * kernelC + i / size) * to;
        NSInteger at[3] = {i % size / (k->kernel[1] * k->kernel[2]), i / k->kernel[2] % k->kernel[1], i % k->kernel[2]}, first[3], end[3];
        // Where a number of the input goes is where one of the output came from.
        for (int d = 0; d < 3; d++) at[d] = at[d] * k->apart[d] - k->before[d], meets(at[d], k->stride[d], k->out[d], k->in[d], first + d, end + d);
        for (NSInteger id = first[0]; id < end[0]; id++)
          for (NSInteger iy = first[1]; iy < end[1]; iy++) {
            const float *line = from + (id * k->in[1] + iy) * k->in[2];
            float *out = part + ((id * k->stride[0] + at[0]) * k->out[1] + iy * k->stride[1] + at[1]) * k->out[2] + at[2];
            for (NSInteger ix = first[2]; ix < end[2]; ix++) out[ix * sw] += weight * line[ix];
          }
      }
    }
}
void pool(const float *x, NSInteger parts, const ApxWindow *k, int how, BOOL inside, float *y) {
  NSInteger plane = product(k->in, 0, 3), all = product(k->kernel, 0, 3);
  for (NSInteger part = 0; part < parts; part++, x += plane)
    for (NSInteger od = 0; od < k->out[0]; od++)
      for (NSInteger oy = 0; oy < k->out[1]; oy++)
        for (NSInteger ox = 0; ox < k->out[2]; ox++) {
          NSInteger place[3] = {od, oy, ox}, from[3], to[3], used = 1;
          for (int d = 0; d < 3; d++) {
            from[d] = place[d] * k->stride[d] - k->before[d], to[d] = MIN(from[d] + k->kernel[d], k->in[d]), from[d] = MAX(from[d], 0);
            used *= MAX(to[d] - from[d], 0);
          }
          float a = how == 0 ? -INFINITY : 0;
          for (NSInteger iz = from[0]; iz < to[0]; iz++)
            for (NSInteger iy = from[1]; iy < to[1]; iy++) {
              const float *line = x + (iz * k->in[1] + iy) * k->in[2];
              for (NSInteger ix = from[2]; ix < to[2]; ix++) a = how == 0 ? fmaxf(a, line[ix]) : how == 1 ? a + line[ix] : a + line[ix] * line[ix];
            }
          *y++ = how == 0 ? (used ? a : 0) : how == 2 ? sqrtf(a) : a / (float)(inside ? MAX(used, 1) : all);
        }
}

// ---- Sizes of images ----
void grid(Sampling how, float from, float to, NSInteger n, float *points) {
  float side = to - from + 1, spacing = how == kStrictEnds || how == kEnds ? (n > 1 ? (side - 1) / (float)(n - 1) : 0) : how == kRoi ? fmaxf(1, side - 1) / (float)n : side / (float)n;
  float start = how == kEnds && n == 1 ? (side - 1) / 2 : how == kRoi ? spacing / 2 : how == kHalfPixels ? spacing / 2 - 0.5f : 0;
  for (NSInteger i = 0; i < n; i++) points[i] = from + fminf(fmaxf(start + (float)i * spacing, 0), side - 1);
}
// One channel at the points of a grid; `around` is what lies outside, NAN for the nearest number of the edge.
static void sample(const float *from, NSInteger h, NSInteger w, const float *ys, NSInteger oh, const float *xs, NSInteger ow, BOOL nearest, float around, float *to) {
  for (NSInteger oy = 0; oy < oh; oy++)
    for (NSInteger ox = 0; ox < ow; ox++) {
      float y = ys[oy], x = xs[ox];
      BOOL inside = y >= 0 && y <= (float)(h - 1) && x >= 0 && x <= (float)(w - 1);
      if (!inside && !isnan(around)) {
        *to++ = around;
        continue;
      }
      y = fminf(fmaxf(y, 0), (float)(h - 1)), x = fminf(fmaxf(x, 0), (float)(w - 1));
      NSInteger y0 = (NSInteger)y, x0 = (NSInteger)x, y1 = MIN(y0 + 1, h - 1), x1 = MIN(x0 + 1, w - 1);
      float ty = y - (float)y0, tx = x - (float)x0;
      *to++ = nearest ? from[y0 * w + x0] : (from[y0 * w + x0] * (1 - tx) + from[y0 * w + x1] * tx) * (1 - ty) + (from[y1 * w + x0] * (1 - tx) + from[y1 * w + x1] * tx) * ty;
    }
}
ApxTensor *resized(ApxTensor *x, NSInteger h, NSInteger w, BOOL nearest, Sampling how, NSString **why) {
  NSInteger b, c, plane, dims[kMostRank];
  if (!planes(x, &b, &c, &plane, why)) return nil;
  if (h < 1 || w < 1 || h > 1 << 16 || w > 1 << 16) return refuse(why, @"An image cannot have this size");
  memcpy(dims, x->dims, sizeof dims);
  dims[x->rank - 2] = h, dims[x->rank - 1] = w;
  ApxTensor *y = tensor(x->rank, dims, why);
  if (!y) return nil;
  float *ys = malloc((size_t)(h + w) * sizeof(float)), *xs = ys + h;
  NSInteger ih = x->dims[x->rank - 2], iw = x->dims[x->rank - 1];
  if (nearest && how == kUpsample) {  // in whole numbers: 3 · (1 / 3) is less than 1
    for (NSInteger i = 0; i < h; i++) ys[i] = (float)(i * ih / h);
    for (NSInteger i = 0; i < w; i++) xs[i] = (float)(i * iw / w);
  } else {
    grid(how, 0, (float)(ih - 1), h, ys), grid(how, 0, (float)(iw - 1), w, xs);
    for (NSInteger i = 0; nearest && i < h + w; i++) ys[i] = rintf(ys[i]);  // UNDOCUMENTED: the nearer of two
  }
  for (NSInteger i = 0; i < b * c; i++) sample(x->v + i * plane, ih, iw, ys, h, xs, w, nearest, NAN, y->v + i * h * w);
  free(ys);
  return y;
}
ApxTensor *cropped(ApxTensor *x, ApxTensor *boxes, NSInteger h, NSInteger w, BOOL normal, float scale, int64_t order, Sampling how, float around, NSString **why) {
  NSInteger n = boxes->dims[0], each_ = boxes->count / n, b, c, plane;
  if ((each_ != 4 && each_ != 5) || x->rank < 4 || h < 1 || w < 1 || h > 1 << 16 || w > 1 << 16 || order < 0 || order > 3 || !planes(x, &b, &c, &plane, why)) return refuse(why, @"Boxes and images do not go together");
  NSInteger ih = x->dims[x->rank - 2], iw = x->dims[x->rank - 1], many = each_ == 5 ? 1 : b;
  ApxTensor *y = tensor(5, (NSInteger[]){n, many, c, h, w}, why);
  float *ys = y ? malloc((size_t)(h + w) * sizeof(float)) : NULL, *xs = ys + h;
  for (NSInteger i = 0; y && i < n; i++) {
    const float *box = boxes->v + i * each_ + (each_ == 5);
    float image = each_ == 5 ? box[-1] : 0, a[4];
    if (!(image >= 0 && image < (float)b)) {
      free(ys);
      return refuse(why, @"A box is of an image that is not there");
    }
    BOOL wide = order == 1 || order == 3;
    for (int k = 0; k < 4; k++) a[k] = box[wide ? k ^ 1 : k];  // [y, x, y or height, x or width]
    if (order >= 2) for (int k = 0; k < 2; k++) {
      float middle = a[k], size = a[k + 2];
      a[k] = middle - size / 2, a[k + 2] = middle + size / 2;
    }
    for (int k = 0; k < 4; k++) a[k] *= scale * (normal ? (float)((k & 1 ? iw : ih) - 1) : 1);
    grid(how, a[0], a[2], h, ys), grid(how, a[1], a[3], w, xs);
    for (NSInteger m = 0; m < many; m++)
      for (NSInteger k = 0; k < c; k++) sample(x->v + ((each_ == 5 ? (NSInteger)image : m) * c + k) * plane, ih, iw, ys, h, xs, w, NO, around, y->v + ((i * many + m) * c + k) * h * w);
  }
  free(ys);
  return y;
}
static NSInteger folded(NSInteger i, NSInteger n, Outside how) {  // -1: outside
  if (i >= 0 && i < n) return i;
  if (how == kAround) return -1;
  if (how == kBorder || n == 1) return i < 0 ? 0 : n - 1;
  NSInteger all = how == kReflection ? 2 * (n - 1) : 2 * n, at = (i % all + all) % all;
  return at < n ? at : how == kReflection ? all - at : all - 1 - at;
}
ApxTensor *sampled(ApxTensor *x, ApxTensor *points, BOOL nearest, Outside outside, float around, NSString **why) {
  if (x->rank != 4 || points->rank != 4 || points->dims[3] != 2 || (points->dims[0] != 1 && points->dims[0] != x->dims[0])) return refuse(why, @"The points of a picture do not go with it");
  NSInteger b = x->dims[0], c = x->dims[1], h = x->dims[2], w = x->dims[3], n = points->dims[1] * points->dims[2];
  ApxTensor *y = tensor(4, (NSInteger[]){b, c, points->dims[1], points->dims[2]}, why);
  for (NSInteger i = 0; y && i < b; i++)
    for (NSInteger k = 0; k < n; k++) {
      const float *point = points->v + ((points->dims[0] == 1 ? 0 : i) * n + k) * 2;
      float px = point[0], py = point[1];
      if (!(fabsf(px) < 1e9f && fabsf(py) < 1e9f)) px = py = -1e6f;
      if (nearest) px = rintf(px), py = rintf(py);
      NSInteger x0 = (NSInteger)floorf(px), y0 = (NSInteger)floorf(py), xs[2] = {folded(x0, w, outside), folded(x0 + 1, w, outside)}, ys[2] = {folded(y0, h, outside), folded(y0 + 1, h, outside)};
      float tx = px - (float)x0, ty = py - (float)y0;
      for (NSInteger channel = 0; channel < c; channel++) {
        const float *from = x->v + (i * c + channel) * h * w;
        float sum = 0;
        for (int q = 0; q < 4; q++) {
          float part = (q & 1 ? tx : 1 - tx) * (q & 2 ? ty : 1 - ty);
          if (part != 0) sum += part * (xs[q & 1] < 0 || ys[q >> 1] < 0 ? around : from[ys[q >> 1] * w + xs[q & 1]]);
        }
        y->v[(i * c + channel) * n + k] = sum;
      }
    }
  return y;
}
ApxTensor *blocks(ApxTensor *x, NSInteger size, Blocks how, NSString **why) {
  NSInteger b, c, plane, dims[kMostRank], s = size;
  if (!planes(x, &b, &c, &plane, why)) return nil;
  NSInteger h = x->dims[x->rank - 2], w = x->dims[x->rank - 1];
  BOOL deep = how == kSpaceToDepth || how == kPixelUnshuffle;
  if (s < 1 || s > 4096 || (deep ? h % s || w % s : c % (s * s))) return refuse(why, @"An array cannot be parted into blocks of this size");
  memcpy(dims, x->dims, sizeof dims);
  dims[x->rank - 3] = deep ? c * s * s : c / (s * s), dims[x->rank - 2] = deep ? h / s : h * s, dims[x->rank - 1] = deep ? w / s : w * s;
  // The blocks of depth and space count the channels last, those of the shuffle first.
  static const int64_t orders[][6] = {{0, 3, 5, 1, 2, 4}, {0, 3, 4, 1, 5, 2}, {0, 1, 4, 2, 5, 3}, {0, 1, 3, 5, 2, 4}};
  NSInteger parts[] = {b, c, h / s, s, w / s, s}, shuffled[] = {b, c / (s * s), s, s, h, w}, back[] = {b, s, s, c / (s * s), h, w};
  ApxTensor *y = shaped(x, 6, deep ? parts : how == kDepthToSpace ? back : shuffled, why);
  y = y ? turned(y, orders[how], why) : nil;
  return y ? shaped(y, x->rank, dims, why) : nil;
}
NSArray<NSNumber *> *suppress(const float *boxes, const float *scores, NSInteger n, NSInteger classes, float overlap, float floor, BOOL perClass, NSInteger most) {
  NSMutableArray<NSNumber *> *order = [NSMutableArray array], *kept = [NSMutableArray array];
  NSMutableData *room = [NSMutableData dataWithLength:(NSUInteger)n * 16];
  float *best = room.mutableBytes;
  NSInteger *kind = (NSInteger *)(void *)(best + 2 * n);
  for (NSInteger i = 0; i < n; i++) {
    best[i] = -INFINITY;
    for (NSInteger k = 0; k < classes; k++) if (scores[i * classes + k] > best[i]) best[i] = scores[i * classes + k], kind[i] = k;
    if (best[i] >= floor) [order addObject:@(i)];
  }
  [order sortWithOptions:NSSortStable usingComparator:^(NSNumber *a, NSNumber *b) { return [@(best[b.integerValue]) compare:@(best[a.integerValue])]; }];
  for (NSNumber *one in order) {
    if ((NSInteger)kept.count >= most) break;
    const float *a = boxes + one.integerValue * 4;
    BOOL free_ = YES;
    for (NSNumber *other in kept) {
      const float *b = boxes + other.integerValue * 4;
      if (perClass && kind[one.integerValue] != kind[other.integerValue]) continue;
      float w = fminf(a[0] + a[2] / 2, b[0] + b[2] / 2) - fmaxf(a[0] - a[2] / 2, b[0] - b[2] / 2), h = fminf(a[1] + a[3] / 2, b[1] + b[3] / 2) - fmaxf(a[1] - a[3] / 2, b[1] - b[3] / 2);
      float shared = fmaxf(w, 0) * fmaxf(h, 0), all = a[2] * a[3] + b[2] * b[3] - shared;
      if (all > 0 && shared / all > overlap) {
        free_ = NO;
        break;
      }
    }
    if (free_) [kept addObject:one];
  }
  return kept;
}
