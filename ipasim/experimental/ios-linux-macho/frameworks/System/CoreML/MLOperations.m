// The operations of programs (https://apple.github.io/coremltools/source/coremltools.converters.mil.mil.ops.defs.html), on the processor and in 32-bit floats,
// whatever type a program declares: 16-bit programs come out a little more exact than on a phone.
#import "ML_Tensor.h"

@implementation ApxMLCall
@end
#define T(name) ((ApxTensor *)c->in[@ #name])
#define WHY c->why
static ApxTensor *maybe(ApxMLCall *c, NSString *name) { return [c->in[name] isKindOfClass:ApxTensor.class] ? c->in[name] : nil; }
static double number(ApxMLCall *c, NSString *name, double none) {
  ApxTensor *t = maybe(c, name);
  return t ? t->v[0] : none;
}
static NSInteger whole(ApxMLCall *c, NSString *name, NSInteger none) {
  double v = number(c, name, (double)none);
  return v > -1e9 && v < 1e9 ? (NSInteger)v : 0;
}
static NSString *text(ApxMLCall *c, NSString *name, NSString *none) { return [c->in[name] isKindOfClass:NSString.class] ? c->in[name] : none; }
static NSArray<NSNumber *> *numbers(ApxTensor *t) {  // of the short arrays with sizes, dimensions and the like
  NSMutableArray *all = t ? [NSMutableArray array] : nil;
  for (NSInteger i = 0; t && i < MIN(t->count, 4096); i++) [all addObject:@(fabsf(t->v[i]) < 1e15f ? (long long)t->v[i] : 0)];
  return all;
}
static NSArray<NSNumber *> *list(ApxMLCall *c, NSString *name) { return [c->in[name] isKindOfClass:NSArray.class] ? @[] : numbers(maybe(c, name)); }
static NSArray *several(ApxMLCall *c, NSString *name) {  // the arrays of a tuple; one alone is a tuple too
  id all = c->in[name];
  if ([all isKindOfClass:ApxTensor.class]) return @[ all ];
  if (![all isKindOfClass:NSArray.class] || ![all count]) return refuse(WHY, @"An operation was given no arrays");
  for (id one in all) if (![one isKindOfClass:ApxTensor.class]) return refuse(WHY, @"An operation was given something that is no array");
  return all;
}
static ApxTensor *ofNumbers(NSArray<NSNumber *> *all, NSString **why) {
  ApxTensor *t = tensor(1, (NSInteger[]){(NSInteger)all.count}, why);
  for (NSUInteger i = 0; t && i < all.count; i++) t->v[i] = all[i].floatValue;
  return t;
}
static unsigned maskOf(ApxMLCall *c, NSString *name, int rank, BOOL *ok) {  // the dimensions of a list; all of them when it is missing
  NSArray<NSNumber *> *all = list(c, name);
  unsigned mask = all ? 0 : (1u << rank) - 1;
  *ok = YES;
  for (NSNumber *a in all) {
    int i = axisOf(a.longLongValue, rank);
    if (i < 0) *ok = refuse(WHY, @"There is no such dimension") != nil;
    else mask |= 1u << i;
  }
  return mask;
}
static int axis(ApxMLCall *c, NSString *name, NSInteger none, int rank) {
  int at = axisOf(whole(c, name, none), rank);
  if (at < 0) refuse(WHY, @"There is no such dimension");
  return at;
}
// One dimension of `x` put together anew: number i is the one at index[i], or `value` where that is -1.
static ApxTensor *picked(ApxTensor *x, int along, const NSInteger *index, NSInteger n, float value, NSString **why) {
  NSInteger dims[kMostRank], inner = product(x->dims, along + 1, x->rank), size = x->dims[along];
  memcpy(dims, x->dims, sizeof dims);
  dims[along] = n;
  ApxTensor *y = tensor(x->rank, dims, why);
  for (NSInteger o = 0; y && o < x->count / (size * inner); o++)
    for (NSInteger i = 0; i < n; i++) {
      float *to = y->v + (o * n + i) * inner;
      if (index[i] >= 0) memcpy(to, x->v + (o * size + index[i]) * inner, (size_t)inner * sizeof(float));
      else for (NSInteger k = 0; k < inner; k++) to[k] = value;
    }
  return y;
}
static ApxTensor *padded(ApxTensor *x, int along, NSInteger before, NSInteger after, NSString *mode, float value, NSString **why) {
  NSInteger size = x->dims[along], n = size + before + after;
  BOOL reflect = [mode isEqual:@"reflect"], replicate = [mode isEqual:@"replicate"];
  if (before < 0 || after < 0 || before > 1 << 26 || after > 1 << 26 || (reflect && MAX(before, after) >= size)) return refuse(why, @"An array cannot be padded so");
  if (!before && !after) return x;
  NSInteger *index = malloc((size_t)n * sizeof *index);
  for (NSInteger i = 0; i < n; i++) {
    NSInteger at = i - before;
    index[i] = at >= 0 && at < size ? at : reflect ? (at < 0 ? -at : 2 * size - 2 - at) : replicate ? (at < 0 ? 0 : size - 1) : -1;
  }
  ApxTensor *y = picked(x, along, index, n, value, why);
  free(index);
  return y;
}
// A vector that goes with the dimension `along` of an array of this rank; a single number goes with all.
static ApxTensor *lying(ApxTensor *t, int along, int rank, NSString **why) {
  NSInteger dims[kMostRank] = {1, 1, 1, 1, 1, 1};
  if (t->count == 1) return shaped(t, 0, dims, why);
  dims[along] = t->count;
  return shaped(t, rank, dims, why);
}

// ---- Windows ----
// The window of a convolution or a pool over [n, C, *d]; `size` holds as many numbers as there are d.
static BOOL windowed(ApxMLCall *c, ApxTensor *x, NSArray<NSNumber *> *size, BOOL back, ApxWindow *w) {
  NSUInteger n = (NSUInteger)(x->rank - 2);
  NSArray<NSNumber *> *strides = list(c, @"strides"), *apart = list(c, @"dilations"), *pad = list(c, @"pad"), *fixed = list(c, @"output_shape");
  NSString *kind = text(c, @"pad_type", @"valid");
  BOOL custom = [kind isEqual:@"custom"], same = [kind hasPrefix:@"same"], up = whole(c, @"ceil_mode", 0) != 0;
  if (x->rank < 3 || x->rank > 5 || size.count != n || (strides && strides.count != n) || (apart && apart.count != n) || (custom && pad.count != 2 * n) || (fixed && fixed.count < n))
    return refuse(WHY, @"A window has not a size for each dimension") != nil;
  *w = (ApxWindow){{1, 1, 1}, {1, 1, 1}, {1, 1, 1}, {0}, {1, 1, 1}, {1, 1, 1}};
  for (NSUInteger i = 0; i < n; i++) {
    NSUInteger d = 3 - n + i;
    NSInteger in = w->in[d] = x->dims[2 + i], k = w->kernel[d] = size[i].integerValue, s = w->stride[d] = strides ? strides[i].integerValue : 1, a = w->apart[d] = apart ? apart[i].integerValue : 1;
    NSInteger before = custom ? pad[2 * i].integerValue : 0, after = custom ? pad[2 * i + 1].integerValue : 0;
    if (k < 1 || k > 1 << 20 || s < 1 || s > 1 << 20 || a < 1 || a > 1 << 20 || before < 0 || after < 0 || before > 1 << 20 || after > 1 << 20) return refuse(WHY, @"A window has sizes that do not go together") != nil;
    NSInteger span = (k - 1) * a + 1, out, total;
    if (back) {
      out = fixed ? fixed[fixed.count - n + i].integerValue : same ? in * s : (in - 1) * s + span - before - after;
      total = MAX((in - 1) * s + span - out, 0);
    } else {
      // UNDOCUMENTED: the two descriptions of "same" differ with strides; this is the one of the layers of networks.
      out = same ? (in + s - 1) / s : in + before + after < span ? 0 : (in + before + after - span + (up ? s - 1 : 0)) / s + 1;
      if (up && !same && before + after > 0 && (out - 1) * s >= in + before) out--;
      total = MAX((out - 1) * s + span - in, 0);
    }
    if (same) before = [kind isEqual:@"same_lower"] ? total - total / 2 : total / 2;
    if (out < 1) return refuse(WHY, @"A window is larger than what it goes over") != nil;
    w->before[d] = before, w->out[d] = out;
  }
  return YES;
}
static ApxTensor *spanned(ApxTensor *x, NSInteger channels, const ApxWindow *w, NSString **why) {  // the array that a window makes
  NSInteger dims[kMostRank] = {x->dims[0], channels};
  for (int i = 2; i < x->rank; i++) dims[i] = w->out[3 - x->rank + i];
  return tensor(x->rank, dims, why);
}
static id convolve(ApxMLCall *c, BOOL back) {
  ApxTensor *x = T(x), *w = T(weight), *bias = maybe(c, @"bias");
  NSInteger groups = whole(c, @"groups", 1);
  ApxWindow k;
  if (w->rank != x->rank) return refuse(WHY, @"The weights of a convolution have another number of dimensions than its input");
  NSMutableArray *size = [NSMutableArray array];
  for (int i = 2; i < w->rank; i++) [size addObject:@(w->dims[i])];
  if (!windowed(c, x, size, back, &k)) return nil;
  NSInteger inC = x->dims[1], outC = back ? w->dims[1] * MAX(groups, 1) : w->dims[0];
  if (groups < 1 || inC % groups || outC % groups || (back ? w->dims[0] != inC : w->dims[1] * groups != inC) || (bias && bias->count != outC)) return refuse(WHY, @"The channels of a convolution do not go together");
  ApxTensor *y = spanned(x, outC, &k, WHY);
  if (y) (back ? unfilter : filter)(x->v, x->dims[0], inC, w->v, outC, groups, &k, bias ? bias->v : NULL, y->v);
  return y;
}
static id pooled(ApxMLCall *c, int how) {
  ApxWindow k;
  if (!windowed(c, T(x), list(c, @"kernel_sizes"), NO, &k)) return nil;
  ApxTensor *y = spanned(T(x), T(x)->dims[1], &k, WHY);
  if (y) pool(T(x)->v, T(x)->dims[0] * T(x)->dims[1], &k, how, whole(c, @"exclude_padding_from_average", 0) != 0, y->v);
  return y;
}

// ---- Normalization ----
static ApxTensor *normal(ApxTensor *x, ApxTensor *mean, ApxTensor *variance, ApxTensor *gamma, ApxTensor *beta, float epsilon, NSString **why) {
  ApxTensor *y = combined(x, mean, minus, why), *scale = each(variance, ONE(1 / sqrtf(x + epsilon)), why);
  if (scale && gamma) scale = combined(scale, gamma, times, why);
  y = y && scale ? combined(y, scale, times, why) : nil;
  return y && beta ? combined(y, beta, plus, why) : y;
}
static ApxTensor *spread(ApxTensor *x, unsigned axes, ApxTensor **mean, NSString **why) {
  ApxTensor *m = *mean = reduced(x, axes, kMean, YES, 0, why), *off = m ? combined(x, m, minus, why) : nil;
  off = off ? each(off, ONE(x * x), why) : nil;
  return off ? reduced(off, axes, kMean, YES, 0, why) : nil;
}

// ---- Taking and putting ----
// The place that a number means; what is out of its dimension is refused, or, when the program says that it need not be looked at, the nearest there is.
static BOOL placed(ApxMLCall *c, float v, NSInteger size, NSInteger *at) {
  if (v < 0) v += (float)size;
  if (v >= 0 && v < (float)size) return *at = (NSInteger)v, YES;
  if (maybe(c, @"validate_indices") && !whole(c, @"validate_indices", 0)) return *at = v > 0 ? size - 1 : 0, YES;
  return refuse(WHY, @"An operation was given a place that is none") != nil;
}
static id gather(ApxMLCall *c) {
  ApxTensor *x = T(x), *at = T(indices);
  int along = axis(c, @"axis", 0, x->rank), batch = (int)whole(c, @"batch_dims", 0), rank = x->rank - 1 + at->rank - batch;
  NSInteger dims[kMostRank];
  if (along < 0) return nil;
  if (batch < 0 || batch > along || batch > at->rank || rank > kMostRank) return refuse(WHY, @"An operation has no such dimension");
  for (int i = 0; i < batch; i++) if (x->dims[i] != at->dims[i]) return refuse(WHY, @"The shapes of two arrays do not go together");
  memcpy(dims, x->dims, (size_t)along * sizeof *dims);
  memcpy(dims + along, at->dims + batch, (size_t)(at->rank - batch) * sizeof *dims);
  memcpy(dims + along + at->rank - batch, x->dims + along + 1, (size_t)(x->rank - along - 1) * sizeof *dims);
  ApxTensor *y = tensor(rank, dims, WHY);
  NSInteger all = product(x->dims, 0, batch), outer = product(x->dims, batch, along), run = product(x->dims, along + 1, x->rank), size = x->dims[along], n = at->count / all, where;
  float *to = y ? y->v : NULL;
  for (NSInteger b = 0; y && b < all; b++)
    for (NSInteger o = 0; o < outer; o++)
      for (NSInteger i = 0; i < n; i++, to += run) {
        if (!placed(c, at->v[b * n + i], size, &where)) return nil;
        memcpy(to, x->v + ((b * outer + o) * size + where) * run, (size_t)run * sizeof(float));
      }
  return y;
}
// What a row of `at` means in an array of these dimensions, in runs of the dimensions after them.
static BOOL rowPlace(ApxMLCall *c, const float *row, NSInteger n, const NSInteger *dims, NSInteger *place) {
  *place = 0;
  for (NSInteger i = 0, one; i < n; i++) {
    if (!placed(c, row[i], dims[i], &one)) return NO;
    *place = *place * dims[i] + one;
  }
  return YES;
}
static id gatherRows(ApxMLCall *c) {
  ApxTensor *x = T(x), *at = T(indices);
  int batch = (int)whole(c, @"batch_dims", 0);
  NSInteger n = at->rank ? at->dims[at->rank - 1] : 0, dims[kMostRank], all, place;
  if (n < 1 || batch < 0 || batch + n > x->rank || batch >= at->rank || at->rank - 1 + x->rank - batch - n > kMostRank) return refuse(WHY, @"An operation was given places of too many dimensions");
  for (int i = 0; i < batch; i++) if (x->dims[i] != at->dims[i]) return refuse(WHY, @"The shapes of two arrays do not go together");
  int left = x->rank - batch - (int)n;
  memcpy(dims, at->dims, (size_t)(at->rank - 1) * sizeof *dims);
  memcpy(dims + at->rank - 1, x->dims + batch + n, (size_t)left * sizeof *dims);
  ApxTensor *y = tensor(at->rank - 1 + left, dims, WHY);
  NSInteger run = product(x->dims, batch + (int)n, x->rank), rows = at->count / n, each_ = x->count / (all = product(x->dims, 0, batch));
  for (NSInteger i = 0; y && i < rows; i++) {
    if (!rowPlace(c, at->v + i * n, n, x->dims + batch, &place)) return nil;
    memcpy(y->v + i * run, x->v + i / (rows / all) * each_ + place * run, (size_t)run * sizeof(float));
  }
  return y;
}
typedef enum { kUpdate, kAdd, kSub, kMul, kDiv, kMost, kLeast } Putting;
static BOOL putting(ApxMLCall *c, NSString *none, Putting *how) {
  NSUInteger i = [@[ @"update", @"add", @"sub", @"mul", @"div", @"max", @"min" ] indexOfObject:text(c, @"mode", none)];
  *how = (Putting)i;
  return i != NSNotFound || refuse(WHY, @"An operation puts numbers in no known way");
}
static float put(Putting how, float was, float v) { return how == kUpdate ? v : how == kAdd ? was + v : how == kSub ? was - v : how == kMul ? was * v : how == kDiv ? was / v : how == kMost ? fmaxf(was, v) : fminf(was, v); }
static id scatter(ApxMLCall *c) {
  ApxTensor *x = T(data), *at = T(indices), *with = T(updates), *y = shaped(x, x->rank, x->dims, WHY);
  int along = axis(c, @"axis", 0, x->rank);
  Putting mode;
  if (along < 0 || !y || !putting(c, @"update", &mode)) return nil;
  NSInteger size = x->dims[along], run = product(x->dims, along + 1, x->rank), outer = product(x->dims, 0, along), n = at->count, place;
  if (with->count != outer * n * run) return refuse(WHY, @"The new numbers do not go with their places");
  for (NSInteger i = 0; i < n; i++) {
    if (!placed(c, at->v[i], size, &place)) return nil;
    for (NSInteger o = 0; o < outer; o++)
      for (NSInteger k = 0; k < run; k++) {
        float *to = y->v + (o * size + place) * run + k;
        *to = put(mode, *to, with->v[(o * n + i) * run + k]);
      }
  }
  return y;
}
static id alongAxis(ApxMLCall *c, BOOL puts) {
  ApxTensor *x = c->in[puts ? @"data" : @"x"], *at = T(indices), *with = maybe(c, @"updates"), *y = puts ? shaped(x, x->rank, x->dims, WHY) : like(at, WHY);
  int along = axis(c, @"axis", 0, x->rank);
  Putting mode;
  NSInteger steps[kMostRank], spot[kMostRank] = {0}, place;
  if (along < 0 || !y || (puts && !putting(c, @"add", &mode))) return nil;
  if (at->rank != x->rank || (puts && (!with || with->count != at->count))) return refuse(WHY, @"The shapes of two arrays do not go together");
  for (int i = 0; i < x->rank; i++) if (i != along && at->dims[i] > x->dims[i]) return refuse(WHY, @"The shapes of two arrays do not go together");
  stepsOf(x, steps);
  for (NSInteger i = 0; i < at->count; i++) {
    NSInteger to = 0;
    if (!placed(c, at->v[i], x->dims[along], &place)) return nil;
    for (int d = 0; d < x->rank; d++) to += (d == along ? place : spot[d]) * steps[d];
    if (puts) y->v[to] = put(mode, y->v[to], with->v[i]);
    else y->v[i] = x->v[to];
    for (int d = x->rank - 1; d >= 0 && ++spot[d] == at->dims[d]; d--) spot[d] = 0;
  }
  return y;
}
static id scatterRows(ApxMLCall *c) {
  ApxTensor *x = T(data), *at = T(indices), *with = T(updates), *y = shaped(x, x->rank, x->dims, WHY);
  Putting mode;
  NSInteger n = at->rank ? at->dims[at->rank - 1] : 0, place;
  if (!y || !putting(c, @"add", &mode)) return nil;
  if (n < 1 || n > x->rank) return refuse(WHY, @"An operation was given places of too many dimensions");
  NSInteger run = product(x->dims, (int)n, x->rank), rows = at->count / n;
  if (with->count != rows * run) return refuse(WHY, @"The new numbers do not go with their places");
  for (NSInteger i = 0; i < rows; i++) {
    if (!rowPlace(c, at->v + i * n, n, x->dims, &place)) return nil;
    for (NSInteger k = 0; k < run; k++) y->v[place * run + k] = put(mode, y->v[place * run + k], with->v[i * run + k]);
  }
  return y;
}
typedef struct { float v; int32_t at; } Ranked;
static int upwards(const void *a, const void *b) {
  const Ranked *x = a, *y = b;
  return x->v < y->v ? -1 : x->v > y->v ? 1 : (x->at > y->at) - (x->at < y->at);
}
static int downwards(const void *a, const void *b) {
  const Ranked *x = a, *y = b;
  return x->v > y->v ? -1 : x->v < y->v ? 1 : (x->at > y->at) - (x->at < y->at);
}
static NSArray *sorted(ApxMLCall *c, NSInteger most) {  // the first `most` along a dimension (-1: all), and where they were
  ApxTensor *x = T(x);
  int along = axis(c, @"axis", -1, x->rank);
  if (along < 0) return nil;
  NSInteger n = x->dims[along], inner = product(x->dims, along + 1, x->rank), dims[kMostRank], k = most == -1 ? n : most;
  if (k < 1 || k > n) return refuse(WHY, @"There are not so many numbers in this dimension");
  memcpy(dims, x->dims, sizeof dims);
  dims[along] = k;
  ApxTensor *y = tensor(x->rank, dims, WHY), *at = y ? like(y, WHY) : nil;
  Ranked *all = at ? malloc((size_t)n * sizeof *all) : NULL;
  for (NSInteger i = 0; all && i < x->count / n; i++) {
    NSInteger from = i / inner * n * inner + i % inner, to = i / inner * k * inner + i % inner;
    for (NSInteger j = 0; j < n; j++) all[j] = (Ranked){isnan(x->v[from + j * inner]) ? -INFINITY : x->v[from + j * inner], (int32_t)j};
    qsort(all, (size_t)n, sizeof *all, whole(c, @"ascending", 0) ? upwards : downwards);
    for (NSInteger j = 0; j < k; j++) y->v[to + j * inner] = x->v[from + all[j].at * inner], at->v[to + j * inner] = (float)all[j].at;
  }
  free(all);
  return at ? @[ y, at ] : nil;
}

// ---- Equations: any product of two arrays whose dimensions have letters ----
static id einsum(ApxMLCall *c) {
  NSArray<ApxTensor *> *in = several(c, @"values");
  NSString *e = [text(c, @"equation", @"") stringByReplacingOccurrencesOfString:@" " withString:@""];
  NSArray<NSString *> *sides = [e componentsSeparatedByString:@"->"], *terms = [sides[0] componentsSeparatedByString:@","];
  NSInteger size[128] = {0}, steps[3][128] = {{0}}, own[kMostRank], dims[kMostRank], work = 1;
  char order[2 * kMostRank + 1];
  int n = 0, outs = 0;
  if (!in) return nil;
  if (sides.count != 2 || terms.count != 2 || in.count != 2) return refuse(WHY, @"This Core ML does not run equations of this form");
  for (NSUInteger t = 0; t < 2; t++) {
    ApxTensor *x = in[t];
    const char *s = terms[t].UTF8String;
    if ((int)strlen(s) != x->rank) return refuse(WHY, @"An equation has not a letter for each dimension");
    stepsOf(x, own);
    for (int i = 0; i < x->rank; i++) {
      int l = s[i];
      if (l <= 32 || steps[t][l]) return refuse(WHY, @"This Core ML does not run equations of this form");
      if (size[l] > 1 && x->dims[i] > 1 && size[l] != x->dims[i]) return refuse(WHY, @"The shapes of two arrays do not go together");
      size[l] = MAX(size[l], x->dims[i]);
      steps[t][l] = own[i];
    }
    for (int i = 0; i < x->rank; i++) if (x->dims[i] == 1) steps[t][(int)s[i]] = 0;
  }
  const char *s = sides[1].UTF8String;
  for (; s[outs]; outs++) {
    if (outs >= kMostRank || (unsigned char)s[outs] > 127 || !size[(int)s[outs]] || strchr(sides[1].UTF8String, s[outs]) != s + outs) return refuse(WHY, @"This Core ML does not run equations of this form");
    order[n++] = s[outs], dims[outs] = size[(int)s[outs]];
  }
  for (int l = 33; l < 128; l++) {
    if (size[l] && !memchr(order, l, (size_t)n)) order[n++] = (char)l;
    if (size[l] && __builtin_mul_overflow(work, size[l], &work)) work = INT64_MAX;
  }
  ApxTensor *y = work < (NSInteger)1 << 38 ? tensor(outs, dims, WHY) : refuse(WHY, @"An equation is too large");
  if (!y || !n) return y;
  // The last letter, a summed one when there is any, is the innermost loop.
  int l = order[n - 1];
  NSInteger inner = size[l], sa = steps[0][l], sb = steps[1][l], at[2 * kMostRank] = {0}, a = 0, b = 0;
  for (NSInteger done = 0; done < work; done += inner) {
    NSInteger to = 0;
    for (int i = 0; i < outs; i++) to = to * dims[i] + at[i];
    float sum = 0;
    if (n > outs) {
      for (NSInteger i = 0; i < inner; i++) sum += in[0]->v[a + i * sa] * in[1]->v[b + i * sb];
      y->v[to] += sum;
    } else for (NSInteger i = 0; i < inner; i++) y->v[to + i] += in[0]->v[a + i * sa] * in[1]->v[b + i * sb];
    for (int d = n - 2; d >= 0; d--) {
      int m = order[d];
      a += steps[0][m], b += steps[1][m];
      if (++at[d] < size[m]) break;
      a -= steps[0][m] * size[m], b -= steps[1][m] * size[m], at[d] = 0;
    }
  }
  return y;
}
static id matmul(ApxMLCall *c) {
  ApxTensor *x = T(x), *y = T(y), *z = matrices(x, y, x->rank > 1 && whole(c, @"transpose_x", 0), y->rank > 1 && whole(c, @"transpose_y", 0), WHY);
  if (!z || (x->rank > 1 && y->rank > 1)) return z;
  NSInteger dims[kMostRank];
  int left = 0;  // the dimension that a single row or column was given goes again
  for (int i = 0; i < z->rank; i++) if (!((i == z->rank - 2 && x->rank == 1) || (i == z->rank - 1 && y->rank == 1))) dims[left++] = z->dims[i];
  return shaped(z, left, dims, WHY);
}

// ---- Recurrent ----
static One functionOf(ApxMLCall *c, NSString *name, NSString *none) {
  NSString *f = text(c, name, none);
  if ([f isEqual:@"sigmoid"]) return ONE(1 / (1 + expf(-x)));
  if ([f isEqual:@"tanh"]) return ONE(tanhf(x));
  if ([f isEqual:@"relu"]) return ONE(x > 0 ? x : 0);
  if ([f isEqual:@"linear"]) return ONE(x);
  // UNDOCUMENTED: the two numbers of these, which an operation cannot give; they are the usual ones of the converters.
  if ([f isEqual:@"hard_sigmoid"] || [f isEqual:@"sigmoid_hard"]) return ONE(fminf(fmaxf(0.2f * x + 0.5f, 0), 1));
  if ([f isEqual:@"scaled_tanh"]) return ONE(1.7159f * tanhf(2.0f / 3 * x));
  return refuse(WHY, @"A recurrent operation has an activation of no known kind");
}
static void gate(const float *w, NSInteger in, const float *x, const float *r, NSInteger out, const float *h, const float *bias, float *to) {
  multiply(x, 1, in, w, out, NO, bias, to);
  for (NSInteger o = 0; r && o < out; o++) for (NSInteger i = 0; i < out; i++) to[o] += r[o * out + i] * h[i];
}
// One direction. kind 1: a simple one, 3: GRU, 4: LSTM, which is the number of its gates. `h` and `cell` ([batch, out]) come out as they are at the end.
static ApxTensor *recur(ApxMLCall *c, int kind, NSString *behind, BOOL back, NSInteger out, float *h, float *cell) {
  ApxTensor *x = T(x), *w = maybe(c, [@"weight_ih" stringByAppendingString:behind]), *r = maybe(c, [@"weight_hh" stringByAppendingString:behind]), *bias = maybe(c, [@"bias" stringByAppendingString:behind]);
  ApxTensor *peep = maybe(c, [@"peephole" stringByAppendingString:behind]), *second = maybe(c, @"input_bias");
  NSInteger n = x->dims[0], batch = x->dims[1], in = x->dims[2], all = kind * out;
  BOOL every = whole(c, @"output_sequence", 0) != 0, after = whole(c, @"reset_after", 0) != 0;
  float limit = (float)number(c, @"clip", INFINITY);
  One f = kind == 1 ? functionOf(c, @"activation", @"tanh") : functionOf(c, @"recurrent_activation", @"sigmoid"), g = functionOf(c, @"activation", @"tanh"), z = functionOf(c, @"cell_activation", @"tanh");
  if (!f || !g || !z) return nil;
  if (!w || !r || w->count != all * in || r->count != all * out || (bias && bias->count != all) || (second && second->count != all) || (peep && peep->count != 3 * out)) return refuse(WHY, @"A recurrent operation has weights of other sizes than its input");
  ApxTensor *y = tensor(3, (NSInteger[]){every ? n : 1, batch, out}, WHY);
  float *room = y ? malloc((size_t)(6 * out) * sizeof(float)) : NULL, *held = room + 4 * out, *reset = room + 5 * out;
  const float *b = bias ? bias->v : NULL, *p = peep ? peep->v : NULL;
#define GATE(i, state) gate(w->v + (i) * out * in, in, now, r->v + (i) * out * out, out, state, b ? b + (i) * out : NULL, room + (i) * out)
  for (NSInteger t = 0; room && t < n; t++)
    for (NSInteger k = 0; k < batch; k++) {
      NSInteger when = back ? n - 1 - t : t;
      const float *now = x->v + (when * batch + k) * in;
      float *state = h + k * out, *own = cell + k * out;
      if (kind == 1) {
        GATE(0, state);
        for (NSInteger o = 0; o < out; o++) state[o] = f(room[o]);
      } else if (kind == 3) {  // reset, output, update
        GATE(0, state), GATE(2, state);
        for (NSInteger o = 0; o < out; o++) reset[o] = f(room[o] + (second ? second->v[o] : 0)), room[2 * out + o] = f(room[2 * out + o] + (second ? second->v[2 * out + o] : 0));
        if (after) {  // UNDOCUMENTED: the bias of the state is reset with it, and the bias of the input is not
          memset(held, 0, (size_t)out * sizeof(float));
          gate(w->v + out * in, in, now, NULL, out, NULL, second ? second->v + out : NULL, room + out);
          gate(w->v, 0, now, r->v + out * out, out, state, b ? b + out : NULL, held);
          for (NSInteger o = 0; o < out; o++) room[out + o] += reset[o] * held[o];
        } else {
          for (NSInteger o = 0; o < out; o++) held[o] = reset[o] * state[o];
          GATE(1, held);
          for (NSInteger o = 0; second && o < out; o++) room[out + o] += second->v[out + o];
        }
        for (NSInteger o = 0; o < out; o++) state[o] = (1 - room[2 * out + o]) * g(room[out + o]) + room[2 * out + o] * state[o];
      } else {  // input, forget, output, cell
        for (int i = 0; i < 4; i++) GATE(i, state);
        for (NSInteger o = 0; o < out; o++) {
          float i_ = f(room[o] + (p ? p[o] * own[o] : 0)), forget = f(room[out + o] + (p ? p[out + o] * own[o] : 0));
          own[o] = fminf(fmaxf(forget * own[o] + i_ * z(room[3 * out + o]), -limit), limit);
          state[o] = f(room[2 * out + o] + (p ? p[2 * out + o] * own[o] : 0)) * g(own[o]);
        }
      }
      if (every || t == n - 1) memcpy(y->v + ((every ? when : 0) * batch + k) * out, state, (size_t)out * sizeof(float));
    }
#undef GATE
  free(room);
  return y;
}
static id recurrent(ApxMLCall *c, int kind) {
  ApxTensor *x = T(x), *h = T(initial_h), *cell = kind == 4 ? maybe(c, @"initial_c") : nil;
  NSString *way = text(c, @"direction", @"forward");
  BOOL both = [way isEqual:@"bidirectional"];
  if (x->rank != 3 || h->rank != 2 || h->dims[0] != x->dims[1] || (both && (kind != 4 || h->dims[1] % 2)) || (kind == 4 && (!cell || cell->count != h->count))) return refuse(WHY, @"A recurrent operation wants an array [sequence, batch, vector] and a state for each of the batch");
  int ways = both ? 2 : 1;
  NSInteger out = h->dims[1] / ways;
  NSMutableArray *ys = [NSMutableArray array], *hs = [NSMutableArray array], *cs = [NSMutableArray array];
  for (int i = 0; i < ways; i++) {
    ApxTensor *own = cut(h, 1, i * out, 1, out, WHY), *kept = cell ? cut(cell, 1, i * out, 1, out, WHY) : own ? like(own, WHY) : nil;
    ApxTensor *y = own && kept ? recur(c, kind, i ? @"_back" : @"", both ? i == 1 : ![way isEqual:@"forward"], out, own->v, kept->v) : nil;
    if (!y) return nil;
    [ys addObject:y], [hs addObject:own], [cs addObject:kept];
  }
  // UNDOCUMENTED: what goes backwards comes out in the order of its input.
  NSArray *all = @[ joined(ys, 2, WHY) ?: (id)NSNull.null, joined(hs, 1, WHY) ?: (id)NSNull.null, joined(cs, 1, WHY) ?: (id)NSNull.null ];
  return [all containsObject:NSNull.null] ? nil : [all subarrayWithRange:NSMakeRange(0, kind == 4 ? 3 : 2)];
}

// ---- Boxes ----
static id leftOver(ApxMLCall *c) {
  ApxTensor *box = T(boxes), *scores = T(scores);
  BOOL last = !maybe(c, @"score_threshold");  // from iOS 17 on: the boxes are the last dimension, and none is refused for its score
  if (last && box->rank == 3 && scores->rank == 3) box = flipped(box, WHY), scores = box ? flipped(scores, WHY) : nil;
  NSInteger limit = whole(c, @"max_boxes", 0);
  if (!scores) return nil;
  if (box->rank != 3 || scores->rank != 3 || box->dims[2] != 4 || box->dims[0] != scores->dims[0] || box->dims[1] != scores->dims[1] || limit < 1 || limit > 1 << 20) return refuse(WHY, @"Boxes and their scores do not go together");
  NSInteger n = box->dims[0], b = box->dims[1], k = scores->dims[2];
  ApxTensor *left = tensor(3, (NSInteger[]){n, limit, 4}, WHY), *of = tensor(3, (NSInteger[]){n, limit, k}, WHY), *at = tensor(2, (NSInteger[]){n, limit}, WHY), *count = tensor(1, &n, WHY);
  if (!left || !of || !at || !count) return nil;
  for (NSInteger i = 0; i < n; i++) {
    NSArray<NSNumber *> *kept = suppress(box->v + i * b * 4, scores->v + i * b * k, b, k, (float)number(c, @"iou_threshold", 0.45), last ? -INFINITY : (float)number(c, @"score_threshold", 0), whole(c, @"per_class_suppression", 0) != 0, limit);
    if (!kept.count && c->in[@" one"]) kept = suppress(box->v + i * b * 4, scores->v + i * b * k, b, k, 1, -INFINITY, NO, 1);
    count->v[i] = (float)kept.count;
    for (NSInteger j = 0; j < limit; j++) {
      NSInteger from = j < (NSInteger)kept.count ? kept[(NSUInteger)j].integerValue : -1;
      at->v[i * limit + j] = (float)from;  // UNDOCUMENTED: what fills up has the place -1, and zeros
      if (from < 0) continue;
      memcpy(left->v + (i * limit + j) * 4, box->v + (i * b + from) * 4, 16);
      memcpy(of->v + (i * limit + j) * k, scores->v + (i * b + from) * k, (size_t)k * 4);
    }
  }
  if (last) left = flipped(left, WHY), of = left ? flipped(of, WHY) : nil;
  return of ? last ? @[ left, of, at ] : @[ left, of, at, count ] : nil;
}

// ---- Pictures ----
static BOOL samplingOf(ApxMLCall *c, Sampling *how) {
  NSUInteger i = [@[ @"STRICT_ALIGN_CORNERS", @"ALIGN_CORNERS", @"DEFAULT", @"OFFSET_CORNERS", @"UNALIGN_CORNERS" ] indexOfObject:text(c, @"sampling_mode", @"DEFAULT")];
  *how = (Sampling)i;
  return i != NSNotFound || refuse(WHY, @"A picture is resized in no known way");
}
static id resizeTo(ApxMLCall *c, double h, double w, BOOL nearest, Sampling how) { return h >= 1 && w >= 1 && h <= 65536 && w <= 65536 ? resized(T(x), (NSInteger)h, (NSInteger)w, nearest, how, WHY) : refuse(WHY, @"An image cannot have this size"); }
static id scaleBy(ApxMLCall *c, BOOL nearest, Sampling how) {
  int r = T(x)->rank;
  return r < 3 ? refuse(WHY, @"An operation wants an array of at least three dimensions") : resizeTo(c, floor((double)T(x)->dims[r - 2] * number(c, @"scale_factor_height", 1)), floor((double)T(x)->dims[r - 1] * number(c, @"scale_factor_width", 1)), nearest, how);
}
static float inPicture(float v, NSInteger size, int kind, BOOL corners) {  // kind 0: as it is, 1: -1 to 1, 2: 0 to 1
  float n = (float)size;
  if (!kind) return v;
  if (kind == 1) v = (v + 1) / 2;
  return corners ? v * (n - 1) : v * n - 0.5f;
}
static id resample(ApxMLCall *c, ApxTensor *points) {
  NSUInteger kind = [@[ @"unnormalized", @"normalized_minus_one_to_one", @"normalized_zero_to_one" ] indexOfObject:text(c, @"coordinates_mode", @"unnormalized")];
  NSUInteger outside = [@[ @"constant", @"border", @"reflection", @"symmetric" ] indexOfObject:text(c, @"padding_mode", @"constant")];
  BOOL corners = whole(c, @"align_corners", 1) != 0;
  if (kind == NSNotFound || outside == NSNotFound) return refuse(WHY, @"A picture is sampled in no known way");
  if (!points || !(points = shaped(points, points->rank, points->dims, WHY))) return nil;
  if (T(x)->rank != 4) return refuse(WHY, @"An operation wants an array of four dimensions");
  for (NSInteger i = 0; i < points->count; i++) points->v[i] = inPicture(points->v[i], T(x)->dims[i % 2 ? 2 : 3], (int)kind, corners);
  return sampled(T(x), points, [text(c, @"sampling_mode", @"bilinear") hasPrefix:@"nearest"], (Outside)outside, (float)number(c, @"padding_value", 0), WHY);
}
static id affine(ApxMLCall *c) {
  ApxTensor *m = T(transform_matrix);
  NSInteger h = whole(c, @"output_height", 0), w = whole(c, @"output_width", 0);
  if (m->rank != 2 || m->dims[1] != 6 || h < 1 || w < 1 || h > 65536 || w > 65536) return refuse(WHY, @"A picture is transformed in no known way");
  ApxTensor *points = tensor(4, (NSInteger[]){m->dims[0], h, w, 2}, WHY);
  for (NSInteger i = 0; points && i < points->count / 2; i++) {
    const float *a = m->v + i / (h * w) * 6;
    float x = w > 1 ? 2 * (float)(i % w) / (float)(w - 1) - 1 : 0, y = h > 1 ? 2 * (float)(i / w % h) / (float)(h - 1) - 1 : 0;
    points->v[2 * i] = a[0] * x + a[1] * y + a[2], points->v[2 * i + 1] = a[3] * x + a[4] * y + a[5];
  }
  return resample(c, points);
}
static id cropResize(ApxMLCall *c) {
  NSUInteger order = [@[ @"CORNERS_HEIGHT_FIRST", @"CORNERS_WIDTH_FIRST", @"CENTER_SIZE_HEIGHT_FIRST", @"CENTER_SIZE_WIDTH_FIRST" ] indexOfObject:text(c, @"box_coordinate_mode", @"CORNERS_HEIGHT_FIRST")];
  ApxTensor *roi = maybe(c, @"roi"), *own = maybe(c, @"boxes"), *of = maybe(c, @"box_indices");
  Sampling how;
  if (order == NSNotFound) return refuse(WHY, @"Boxes are given in no known way");
  if (!samplingOf(c, &how)) return nil;
  if (T(x)->rank != 4 || (!roi && (!own || own->rank != 2 || own->dims[1] != 4 || (of && of->count != own->dims[0])))) return refuse(WHY, @"Boxes and images do not go together");
  if (!roi) {
    roi = tensor(2, (NSInteger[]){own->dims[0], 5}, WHY);
    for (NSInteger i = 0; roi && i < own->dims[0]; i++) roi->v[5 * i] = of ? of->v[i] : (float)i, memcpy(roi->v + 5 * i + 1, own->v + 4 * i, 16);
  }
  ApxTensor *y = roi && roi->rank ? cropped(T(x), roi, whole(c, @"target_height", 1), whole(c, @"target_width", 1), whole(c, @"normalized_coordinates", 0) != 0, (float)number(c, @"spatial_scale", 1), (int64_t)order, how,
                                      own ? (float)number(c, @"pad_value", 0) : (float)number(c, @"pad_value", NAN), WHY) : nil;
  return y && own ? shaped(y, 4, (NSInteger[]){y->dims[0], y->dims[2], y->dims[3], y->dims[4]}, WHY) : y;
}

// ---- Slices ----
static ApxSliced slicedOf(ApxMLCall *c) { return (ApxSliced){list(c, @"begin"), list(c, @"end"), list(c, @"stride"), list(c, @"begin_mask"), list(c, @"end_mask"), list(c, @"squeeze_mask")}; }
static id sliceUpdate(ApxMLCall *c) {
  ApxTensor *x = T(x), *with = T(update), *y = shaped(x, x->rank, x->dims, WHY);
  ApxSlice s;
  if (!y || !slicing(x, slicedOf(c), &s, WHY)) return nil;
  if (with->count != product(s.dims, 0, s.rank)) return refuse(WHY, @"What is put into a slice has another size");
  NSInteger at[kMostRank] = {0}, to = s.from;
  for (NSInteger i = 0; i < with->count; i++) {
    y->v[to] = with->v[i];
    for (int d = s.rank - 1; d >= 0; d--) {
      to += s.steps[d];
      if (++at[d] < s.dims[d]) break;
      to -= s.steps[d] * s.dims[d], at[d] = 0;
    }
  }
  return y;
}
static id squeeze(ApxMLCall *c) {
  ApxTensor *x = T(x);
  NSInteger dims[kMostRank];
  int left = 0;
  BOOL ok;
  unsigned gone = maskOf(c, @"axes", x->rank, &ok);
  for (int i = 0; i < x->rank; i++) if (!(gone >> i & 1) || x->dims[i] != 1) dims[left++] = x->dims[i];
  return ok ? shaped(x, left, dims, WHY) : nil;
}
static id widen(ApxMLCall *c) {
  ApxTensor *x = T(x);
  int full = x->rank + (int)list(c, @"axes").count, from = 0;
  NSInteger dims[kMostRank];
  BOOL ok = NO;
  if (full > kMostRank) return refuse(WHY, @"An array of the network has too many dimensions");
  unsigned added = maskOf(c, @"axes", full, &ok);
  if (!ok || __builtin_popcount(added) != full - x->rank) return refuse(WHY, @"An array cannot be widened so");
  for (int i = 0; i < full; i++) dims[i] = added >> i & 1 ? 1 : x->dims[from++];
  return shaped(x, full, dims, WHY);
}
static id reshapeLike(ApxMLCall *c) {
  NSArray *refs = several(c, @"ref_tensors"), *begins = several(c, @"begins"), *ends = several(c, @"ends"), *masks = several(c, @"end_masks");
  NSMutableArray *to = [NSMutableArray array];
  if (!refs || !begins || !ends || !masks) return nil;
  // The lists of single numbers may have come as one array.
#define ENTRY(all, i) (all.count == refs.count ? ((ApxTensor *)all[i])->v[0] : (NSInteger)(i) < ((ApxTensor *)all[0])->count ? ((ApxTensor *)all[0])->v[i] : 0)
  for (NSUInteger i = 0; i < refs.count; i++) {
    ApxTensor *r = refs[i];
    int a = (int)ENTRY(begins, i), b = ENTRY(masks, i) != 0 ? r->rank : (int)ENTRY(ends, i);
    if (a < 0) a += r->rank;
    if (b < 0) b += r->rank;
    for (int d = MAX(a, 0); d < MIN(b, r->rank); d++) [to addObject:@(r->dims[d])];
  }
  return reshaped(T(x), to, NO, WHY);
}
static id betweenBatch(ApxMLCall *c, BOOL back) {
  ApxTensor *x = T(x);
  NSArray<NSNumber *> *block = list(c, @"block_shape"), *edge = list(c, back ? @"crops" : @"paddings");
  if (x->rank != 4 || block.count != 2 || edge.count != 4 || block[0].integerValue < 1 || block[1].integerValue < 1 || block[0].integerValue > 65536 || block[1].integerValue > 65536) return refuse(WHY, @"A batch cannot be parted so");
  NSInteger p = block[0].integerValue, q = block[1].integerValue, n = x->dims[0], ch = x->dims[1], h = x->dims[2], w = x->dims[3];
  if (back) {
    if (n % (p * q)) return refuse(WHY, @"A batch cannot be parted so");
    x = shaped(x, 6, (NSInteger[]){p, q, n / (p * q), ch, h, w}, WHY);
    x = x ? turned(x, (int64_t[]){2, 3, 4, 0, 5, 1}, WHY) : nil;
    x = x ? shaped(x, 4, (NSInteger[]){n / (p * q), ch, h * p, w * q}, WHY) : nil;
    x = x ? cut(x, 2, edge[0].integerValue, 1, h * p - edge[0].integerValue - edge[1].integerValue, WHY) : nil;
    return x ? cut(x, 3, edge[2].integerValue, 1, w * q - edge[2].integerValue - edge[3].integerValue, WHY) : nil;
  }
  for (int i = 0; x && i < 2; i++) x = padded(x, 2 + i, edge[(NSUInteger)(2 * i)].integerValue, edge[(NSUInteger)(2 * i + 1)].integerValue, @"constant", 0, WHY);
  if (!x) return nil;
  h = x->dims[2], w = x->dims[3];
  if (h % p || w % q) return refuse(WHY, @"A batch cannot be parted so");
  x = shaped(x, 6, (NSInteger[]){n, ch, h / p, p, w / q, q}, WHY);
  x = x ? turned(x, (int64_t[]){3, 5, 0, 1, 2, 4}, WHY) : nil;
  return x ? shaped(x, 4, (NSInteger[]){n * p * q, ch, h / p, w / q}, WHY) : nil;
}
static id padAll(ApxMLCall *c) {
  ApxTensor *x = T(x);
  NSArray<NSNumber *> *pad = list(c, @"pad");
  int n = (int)pad.count / 2;
  if (pad.count % 2 || n > x->rank) return refuse(WHY, @"An array cannot be padded so");
  for (int i = 0; x && i < n; i++) x = padded(x, x->rank - n + i, pad[(NSUInteger)(2 * i)].integerValue, pad[(NSUInteger)(2 * i + 1)].integerValue, text(c, @"mode", @"constant"), (float)number(c, @"constant_val", 0), WHY);
  return x;
}
static id tile(ApxMLCall *c) {
  ApxTensor *x = T(x);
  NSArray<NSNumber *> *reps = list(c, @"reps");
  if ((int)reps.count > x->rank || !reps.count) return refuse(WHY, @"An array is to be repeated along other dimensions than it has");
  while ((int)reps.count < x->rank) reps = [@[ @1 ] arrayByAddingObjectsFromArray:reps];
  for (int d = 0; x && d < x->rank; d++) {
    NSInteger n = reps[(NSUInteger)d].integerValue, size = x->dims[d];
    if (n < 1 || n > 1 << 26 || n * size > kMostNumbers) return refuse(WHY, @"An array of the network has no size, or is too large");
    if (n == 1) continue;
    NSInteger *index = malloc((size_t)(n * size) * sizeof *index);
    for (NSInteger i = 0; i < n * size; i++) index[i] = i % size;
    x = picked(x, d, index, n * size, 0, WHY);
    free(index);
  }
  return x;
}
static id reverse(ApxMLCall *c, NSArray<NSNumber *> *lengths) {
  ApxTensor *x = T(x);
  BOOL ok;
  if (!lengths) {
    unsigned axes = maskOf(c, @"axes", x->rank, &ok);
    NSInteger from = 0, steps[kMostRank];
    stepsOf(x, steps);
    for (int d = 0; d < x->rank; d++) if (axes >> d & 1) from += (x->dims[d] - 1) * steps[d], steps[d] = -steps[d];
    return ok ? taken(x, from, x->rank, x->dims, steps, WHY) : nil;
  }
  int along = axis(c, @"seq_axis", 0, x->rank), batch = axis(c, @"batch_axis", 0, x->rank);
  if (along < 0 || batch < 0) return nil;
  if (along == batch || (NSInteger)lengths.count != x->dims[batch]) return refuse(WHY, @"There is not a length for each of the batch");
  NSMutableArray *parts = [NSMutableArray array];
  NSInteger n = x->dims[along], *index = malloc((size_t)n * sizeof *index);
  for (NSUInteger b = 0; b < lengths.count; b++) {
    NSInteger l = lengths[b].integerValue;
    for (NSInteger i = 0; i < n; i++) index[i] = i < l ? l - 1 - i : i;
    ApxTensor *one = l < 0 || l > n ? refuse(WHY, @"A sequence is longer than its array") : cut(x, batch, (NSInteger)b, 1, 1, WHY);
    if (!one || !(one = picked(one, along, index, n, 0, WHY))) break;
    [parts addObject:one];
  }
  free(index);
  return parts.count == lengths.count ? joined(parts, batch, WHY) : nil;
}
static id stack(NSArray<ApxTensor *> *all, int64_t axis, NSString **why) {
  NSMutableArray *parts = [NSMutableArray array];
  for (ApxTensor *t in all) {
    NSInteger dims[kMostRank];
    int at = axisOf(axis, t->rank + 1);
    if (at < 0 || t->rank >= kMostRank || t->rank != all[0]->rank) return refuse(why, @"Arrays cannot be stacked along this dimension");
    for (int i = 0; i <= t->rank; i++) dims[i] = i == at ? 1 : t->dims[i - (i > at)];
    ApxTensor *one = shaped(t, t->rank + 1, dims, why);
    if (!one) return nil;
    [parts addObject:one];
  }
  return parts.count ? joined(parts, axis, why) : nil;
}

// ---- Making numbers ----
static ApxTensor *filled(NSArray<NSNumber *> *shape, float value, NSString **why) {
  NSInteger dims[kMostRank];
  if (shape.count > kMostRank) return refuse(why, @"An array of the network has too many dimensions");
  for (NSUInteger i = 0; i < shape.count; i++) dims[i] = shape[i].integerValue;
  ApxTensor *t = tensor((int)shape.count, dims, why);
  for (NSInteger i = 0; t && value != 0 && i < t->count; i++) t->v[i] = value;
  return t;
}
static double chance(ApxMLCall *c) {  // from 0 up to 1; a seed gives the same row each time the model is loaded
  uint64_t none = 0, *s = c->dice ?: &none;
  if (!*s) {
    NSInteger seed = whole(c, @"seed", -1);
    if (seed >= 0) *s = (uint64_t)seed * 2 + 1;
    else arc4random_buf(s, 8), *s |= 1;
  }
  uint64_t z = *s += 0x9e3779b97f4a7c16;  // even, so that it never comes back to 0; the generator is splitmix64
  z = (z ^ z >> 30) * 0xbf58476d1ce4e5b9, z = (z ^ z >> 27) * 0x94d049bb133111eb, z ^= z >> 31;
  return (double)(z >> 11) / 9007199254740992.0;
}
static double bell(ApxMLCall *c) {
  double u = 1 - chance(c), v = chance(c);
  return sqrt(-2 * log(u)) * cos(2 * M_PI * v);
}
static id categorical(ApxMLCall *c) {
  ApxTensor *x = T(x);
  NSInteger n = x->rank ? x->dims[x->rank - 1] : 1, size = whole(c, @"size", 1), dims[kMostRank];
  BOOL probs = [text(c, @"mode", @"logits") isEqual:@"probs"];
  if (!x->rank || size < 1) return refuse(WHY, @"There is nothing to draw from");
  memcpy(dims, x->dims, sizeof dims);
  dims[x->rank - 1] = size;
  ApxTensor *y = tensor(x->rank, dims, WHY), *p = y ? shaped(x, x->rank, x->dims, WHY) : nil;
  if (!p) return nil;
  if (!probs) soften(p, p->rank - 1);
  for (NSInteger i = 0; i < y->count; i++) {
    const float *row = p->v + i / size * n;
    double all = 0, sum = 0;
    for (NSInteger k = 0; k < n; k++) all += row[k];
    double want = chance(c) * all;
    NSInteger k = 0;
    while (k < n - 1 && (sum += row[k]) <= want) k++;
    y->v[i] = (float)k;
  }
  return y;
}

// ---- Weights in fewer bits ----
static id unpalette(ApxMLCall *c) {
  ApxTensor *at = T(indices), *lut = T(lut), *shape = maybe(c, @"shape");
  if (shape) {  // up to iOS 17: one table, and the places packed into bytes, the lowest bits first
    ApxTensor *y = filled(numbers(shape), 0, WHY);
    int bits = 0;
    while (1 << bits < lut->count) bits++;
    if (!y) return nil;
    if (bits < 1 || bits > 8 || 1 << bits != lut->count || at->count != (y->count * bits + 7) / 8) return refuse(WHY, @"A table of weights does not go with its places");
    for (NSInteger i = 0; i < y->count; i++) {
      NSInteger bit = i * bits, byte = bit / 8;
      unsigned two = (unsigned)at->v[byte] & 255;
      if (byte + 1 < at->count) two |= ((unsigned)at->v[byte + 1] & 255) << 8;
      y->v[i] = lut->v[two >> bit % 8 & (unsigned)(lut->count - 1)];
    }
    return y;
  }
  int k = at->rank, along = maybe(c, @"vector_axis") ? axis(c, @"vector_axis", 0, k) : k - 1;
  if (along < 0 || lut->rank != k + 2 || !k) return refuse(WHY, @"A table of weights does not go with its places");
  NSInteger wide = lut->dims[k + 1], entries = lut->dims[k], dims[kMostRank], steps[kMostRank], spot[kMostRank] = {0};
  for (int d = 0; d < k; d++) if (at->dims[d] % lut->dims[d]) return refuse(WHY, @"A table of weights does not go with its places");
  memcpy(dims, at->dims, sizeof dims);
  dims[along] *= wide;
  ApxTensor *y = tensor(k, dims, WHY);
  if (!y) return nil;
  stepsOf(y, steps);
  for (NSInteger i = 0; i < at->count; i++) {
    NSInteger which = 0, to = 0, entry = (NSInteger)at->v[i];
    for (int d = 0; d < k; d++) which = which * lut->dims[d] + spot[d] / (at->dims[d] / lut->dims[d]), to += spot[d] * (d == along ? wide : 1) * steps[d];
    if (entry < 0 || entry >= entries) return refuse(WHY, @"A table of weights does not go with its places");
    for (NSInteger j = 0; j < wide; j++) y->v[to + j * steps[along]] = lut->v[(which * entries + entry) * wide + j];
    for (int d = k - 1; d >= 0 && ++spot[d] == at->dims[d]; d--) spot[d] = 0;
  }
  return y;
}
static id unsparse(ApxMLCall *c) {
  ApxTensor *mask = T(mask), *data = T(nonzero_data), *shape = maybe(c, @"shape"), *y = shape ? filled(numbers(shape), 0, WHY) : like(mask, WHY);
  NSInteger next = 0;
  if (y && shape && mask->count != (y->count + 7) / 8) return refuse(WHY, @"The mask of weights has another size than they");
  for (NSInteger i = 0; y && i < y->count; i++) {
    if (!(shape ? (unsigned)mask->v[i / 8] >> i % 8 & 1 : mask->v[i] != 0)) continue;
    if (next >= data->count) return refuse(WHY, @"The mask of weights has another size than they");
    y->v[i] = data->v[next++];
  }
  return y;
}
static id linearly(ApxMLCall *c, ApxTensor *x, ApxTensor *scale, ApxTensor *zero, BOOL back) {  // back: from whole numbers
  int along = maybe(c, @"axis") ? axis(c, @"axis", 0, x->rank) : 0;
  if (along < 0 || !(scale = lying(scale, along, x->rank, WHY)) || (zero && !(zero = lying(zero, along, x->rank, WHY)))) return nil;
  if (back) return (x = zero ? combined(x, zero, minus, WHY) : x) ? combined(x, scale, times, WHY) : nil;
  BOOL sign = [text(c, @"output_dtype", @"int8") hasPrefix:@"int"];
  float least = sign ? -128 : 0, top = sign ? 127 : 255;
  x = combined(x, scale, over, WHY), x = x ? each(x, ONE(rintf(x)), WHY) : nil;
  if (x && zero) x = combined(x, zero, plus, WHY);
  return x ? each(x, ONE(fminf(fmaxf(x, least), top)), WHY) : nil;
}
static id blockwise(ApxMLCall *c) {
  ApxTensor *x = T(data), *scale = T(scale), *zero = maybe(c, @"offset"), *y = like(x, WHY);
  NSInteger spot[kMostRank] = {0};
  if (!y) return nil;
  for (int d = 0; d < x->rank; d++) if (scale->rank != x->rank || x->dims[d] % scale->dims[d] || (zero && zero->count != scale->count)) return refuse(WHY, @"The scales of quantized weights do not go with them");
  for (NSInteger i = 0; i < x->count; i++) {
    NSInteger at = 0;
    for (int d = 0; d < x->rank; d++) at = at * scale->dims[d] + spot[d] / (x->dims[d] / scale->dims[d]);
    y->v[i] = scale->v[at] * (x->v[i] - (zero ? zero->v[at] : 0));
    for (int d = x->rank - 1; d >= 0 && ++spot[d] == x->dims[d]; d--) spot[d] = 0;
  }
  return y;
}
static id attention(ApxMLCall *c) {
  ApxTensor *q = T(query), *k = T(key), *v = T(value), *mask = maybe(c, @"attn_mask");
  if (q->rank < 2) return refuse(WHY, @"Two matrices do not go together");
  float scale = 1 / sqrtf((float)q->dims[q->rank - 1]);
  ApxTensor *w = matrices(q, k, NO, YES, WHY);
  for (NSInteger i = 0; w && i < w->count; i++) w->v[i] *= scale;
  if (w && mask) {
    BOOL logical = mask->type == 1;
    mask = each(mask, ONE(logical ? (x != 0 ? 0 : -INFINITY) : x), WHY);
    w = mask ? combined(w, mask, plus, WHY) : nil;
  }
  if (!w) return nil;
  soften(w, w->rank - 1);
  return matrices(w, v, NO, NO, WHY);
}

// ---- Lists ----
static NSMutableArray *listOf(ApxMLCall *c) { return [c->in[@"ls"] isKindOfClass:NSArray.class] ? [c->in[@"ls"] mutableCopy] : refuse(WHY, @"An operation was given no list"); }
static BOOL listPut(ApxMLCall *c, NSMutableArray *ls, float at, ApxTensor *value) {
  if (!(at >= 0 && at < 1 << 20)) return refuse(WHY, @"A list has no such place") != nil;
  while (ls.count <= (NSUInteger)at) [ls addObject:NSNull.null];
  ls[(NSUInteger)at] = value;
  return YES;
}
static ApxTensor *listGet(ApxMLCall *c, NSArray *ls, float at) { return at >= 0 && at < (float)ls.count && ls[(NSUInteger)at] != NSNull.null ? ls[(NSUInteger)at] : refuse(WHY, @"A list has nothing at this place"); }

// ---- The table ----
static void op(NSMutableDictionary *t, NSString *names, NSString *needs, ApxOperation run) {
  NSArray *all = needs.length ? [needs componentsSeparatedByString:@" "] : @[];
  for (NSString *n in [names componentsSeparatedByString:@" "]) t[n] = @[ all, [run copy] ];
}
#define OP(names, needs, ...) op(t, names, needs, ^id(ApxMLCall *c) { __VA_ARGS__; });
#define UNARY(name, expression) OP(name, @"x", return each(T(x), ONE(expression), WHY))
static NSDictionary *table(void) {
  NSMutableDictionary *t = [NSMutableDictionary dictionary];
  UNARY(@"relu", x > 0 ? x : 0)
  UNARY(@"relu6", fminf(fmaxf(x, 0), 6))
  UNARY(@"tanh", tanhf(x))
  UNARY(@"sigmoid", 1 / (1 + expf(-x)))
  UNARY(@"softplus", x > 20 ? x : log1pf(expf(x)))
  UNARY(@"softsign", x / (1 + fabsf(x)))
  UNARY(@"silu", x / (1 + expf(-x)))
  UNARY(@"abs", fabsf(x))
  UNARY(@"acos", acosf(x))
  UNARY(@"asin", asinf(x))
  UNARY(@"atan", atanf(x))
  UNARY(@"atanh", atanhf(x))
  UNARY(@"ceil", ceilf(x))
  UNARY(@"cos", cosf(x))
  UNARY(@"cosh", coshf(x))
  UNARY(@"erf", erff(x))
  UNARY(@"exp", expf(x))
  UNARY(@"exp2", exp2f(x))
  UNARY(@"floor", floorf(x))
  UNARY(@"logical_not", x == 0)
  UNARY(@"round", rintf(x))
  UNARY(@"sign", x > 0 ? 1 : x < 0 ? -1 : 0)
  UNARY(@"sin", sinf(x))
  UNARY(@"sinh", sinhf(x))
  UNARY(@"sqrt", sqrtf(x))
  UNARY(@"square", x * x)
  UNARY(@"tan", tanf(x))
  // The numbers `alpha`, `beta` and `epsilon` of an operation are a and b, and e with what it is when not given.
#define WITH(name, small, expression) OP(name, @"x", float a = (float)number(c, @"alpha", 0), b = (float)number(c, @"beta", 0), e = (float)number(c, @"epsilon", small); (void)a, (void)b, (void)e; return each(T(x), ONE(expression), WHY))
  WITH(@"inverse", 1e-4, 1 / (x + e))
  WITH(@"log", 1e-45, logf(x + e))
  WITH(@"rsqrt", 1e-12, 1 / sqrtf(x + e))
  WITH(@"clip", 0, fminf(fmaxf(x, a), b))
  WITH(@"threshold", 0, fmaxf(x, a))
  WITH(@"clamped_relu", 0, fminf(b, x >= 0 ? x : a * x))
  WITH(@"elu", 0, x > 0 ? x : a * (expf(x) - 1))
  WITH(@"leaky_relu", 0, x >= 0 ? x : a * x)
  WITH(@"linear_activation", 0, x * a + b)
  WITH(@"scaled_tanh", 0, a * tanhf(b * x))
  WITH(@"sigmoid_hard", 0, fminf(fmaxf(a * x + b, 0), 1))
  WITH(@"thresholded_relu", 0, x >= a ? x : 0)
  OP(@"gelu", @"x", {
    NSString *mode = text(c, @"mode", @"EXACT");
    One f = [mode isEqual:@"TANH_APPROXIMATION"] ? ONE(0.5 * x * (1 + tanh(sqrt(2 / M_PI) * (x + 0.044715 * x * x * x)))) : [mode isEqual:@"SIGMOID_APPROXIMATION"] ? ONE(x / (1 + exp(-1.702 * x))) : ONE(0.5 * x * (1 + erf(x / M_SQRT2)));
    return each(T(x), f, WHY);
  })
  OP(@"prelu softplus_parametric", @"x alpha", {
    ApxTensor *x = T(x), *beta = maybe(c, @"beta"), *y = like(x, WHY);
    NSInteger n = x->rank > 1 ? x->dims[1] : 0, plane = x->rank > 1 ? product(x->dims, 2, x->rank) : 1;
    if (!y || (T(alpha)->count != n && T(alpha)->count != 1) || (beta && beta->count != T(alpha)->count)) return refuse(WHY, @"An activation has not a parameter for each channel");
    for (NSInteger i = 0; i < x->count; i++) {
      NSInteger at = T(alpha)->count == 1 ? 0 : i / plane % n;
      float v = x->v[i], a = T(alpha)->v[at], z = beta ? beta->v[at] * v : 0;
      y->v[i] = beta ? a * (z > 20 ? z : log1pf(expf(z))) : v > 0 ? v : a * v;
    }
    return y;
  })
  OP(@"softmax", @"x", {
    int at = axis(c, @"axis", -1, T(x)->rank);
    ApxTensor *y = at < 0 ? nil : shaped(T(x), T(x)->rank, T(x)->dims, WHY);
    if (y) soften(y, at);
    return y;
  })
  OP(@"cast constexpr_cast", @"", {
    ApxTensor *x = maybe(c, @"x") ?: maybe(c, @"source_val");
    NSString *to = text(c, @"dtype", text(c, @"output_dtype", @"fp32"));
    if (!x) return refuse(WHY, @"An operation was given something that is no array");
    return [to isEqual:@"bool"] ? each(x, ONE(x != 0), WHY) : [to hasPrefix:@"int"] || [to hasPrefix:@"uint"] ? each(x, ONE(truncf(x)), WHY) : shaped(x, x->rank, x->dims, WHY);
  })
  OP(@"identity", @"x", return T(x))

  NSDictionary<NSString *, NSValue *> *two = @{
    @"add" : [NSValue valueWithPointer:(void *)plus], @"sub" : [NSValue valueWithPointer:(void *)minus], @"mul" : [NSValue valueWithPointer:(void *)times], @"real_div" : [NSValue valueWithPointer:(void *)over],
    @"floor_div" : [NSValue valueWithPointer:(void *)floorOver], @"mod" : [NSValue valueWithPointer:(void *)modulo], @"pow" : [NSValue valueWithPointer:(void *)powf], @"maximum" : [NSValue valueWithPointer:(void *)most],
    @"minimum" : [NSValue valueWithPointer:(void *)least], @"equal" : [NSValue valueWithPointer:(void *)equal], @"not_equal" : [NSValue valueWithPointer:(void *)unequal], @"less" : [NSValue valueWithPointer:(void *)less],
    @"less_equal" : [NSValue valueWithPointer:(void *)lessEqual], @"greater" : [NSValue valueWithPointer:(void *)greater], @"greater_equal" : [NSValue valueWithPointer:(void *)greaterEqual],
    @"logical_and" : [NSValue valueWithPointer:(void *)both], @"logical_or" : [NSValue valueWithPointer:(void *)either], @"logical_xor" : [NSValue valueWithPointer:(void *)oneOf]
  };
  for (NSString *name in two) {
    Two f = (Two)two[name].pointerValue;
    OP(name, @"x y", return combined(T(x), T(y), f, WHY))
  }
  OP(@"select", @"cond", {
    ApxTensor *a = maybe(c, @"a"), *b = maybe(c, @"b"), *which = T(cond);
    if (!a || !b) return ApxMLOperation(@"non_zero", NULL)(({ ApxMLCall *n = [ApxMLCall new]; n->in = @{@"x" : which}, n->why = c->why; n; })) ?: refuse(WHY, @"No number is chosen");
    ApxTensor *x = combined(which, a, unequal, WHY);  // for the shape that the first two make
    ApxTensor *y = x ? combined(x, b, plus, WHY) : nil, *z;
    which = y ? stretched(which, y->rank, y->dims, WHY) : nil, a = which ? stretched(a, y->rank, y->dims, WHY) : nil, z = a ? stretched(b, y->rank, y->dims, WHY) : nil;
    for (NSInteger i = 0; z && i < z->count; i++) if (which->v[i] != 0) z->v[i] = a->v[i];
    return z;
  })

  NSArray *reductions = @[ @"reduce_sum", @"reduce_mean", @"reduce_prod", @"reduce_log_sum", @"reduce_sum_square", @"reduce_l1_norm", @"reduce_l2_norm", @"reduce_max", @"reduce_min", @"reduce_argmax", @"reduce_argmin", @"reduce_log_sum_exp" ];
  [reductions enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
    BOOL one = i == kArgMax || i == kArgMin;
    OP(name, @"x", {
      ApxTensor *x = T(x);
      BOOL ok = YES, keep = whole(c, @"keep_dims", 0) != 0;
      int at = one ? axis(c, @"axis", -1, x->rank) : 0;
      unsigned axes = one ? at < 0 ? 0 : 1u << at : maskOf(c, @"axes", x->rank, &ok);
      if (at < 0 || !ok) return nil;
      ApxTensor *y = reduced(x, axes, (Reduce)i, keep, 0, WHY);
      if (y && !keep && axes == (1u << x->rank) - 1) y->rank = 0;
      return y;
    })
  }];

  OP(@"linear", @"x weight", {
    ApxTensor *x = T(x), *w = T(weight), *b = maybe(c, @"bias");
    NSInteger dims[kMostRank];
    if (!x->rank || w->rank != 2 || x->dims[x->rank - 1] != w->dims[1] || (b && b->count != w->dims[0])) return refuse(WHY, @"A matrix was given a row of another length");
    memcpy(dims, x->dims, sizeof dims);
    dims[x->rank - 1] = w->dims[0];
    ApxTensor *y = tensor(x->rank, dims, WHY);
    if (y) multiply(x->v, x->count / w->dims[1], w->dims[1], w->v, w->dims[0], NO, b ? b->v : NULL, y->v);
    return y;
  })
  OP(@"matmul", @"x y", return matmul(c))
  OP(@"einsum", @"", return einsum(c))
  OP(@"conv", @"x weight", return convolve(c, NO))
  OP(@"conv_transpose", @"x weight", return convolve(c, YES))
  OP(@"max_pool", @"x kernel_sizes", return pooled(c, 0))
  OP(@"avg_pool", @"x kernel_sizes", return pooled(c, 1))
  OP(@"l2_pool", @"x kernel_sizes", return pooled(c, 2))
  OP(@"scaled_dot_product_attention", @"query key value", return attention(c))
  OP(@"rnn", @"x initial_h", return recurrent(c, 1))
  OP(@"gru", @"x initial_h", return recurrent(c, 3))
  OP(@"lstm", @"x initial_h", return recurrent(c, 4))

  OP(@"batch_norm instance_norm", @"x", {
    ApxTensor *x = T(x), *mean = maybe(c, @"mean"), *variance = maybe(c, @"variance"), *gamma = maybe(c, @"gamma"), *beta = maybe(c, @"beta");
    if (x->rank < 3) return refuse(WHY, @"An operation wants an array of at least three dimensions");
    for (ApxTensor *t in @[ mean ?: x, variance ?: x, gamma ?: x, beta ?: x ]) if (t != x && t->count != x->dims[1] && t->count != 1) return refuse(WHY, @"A normalization has not a number for each channel");
    if (!mean || !variance) variance = spread(x, (1u << x->rank) - 4, &mean, WHY);
    else mean = lying(mean, 1, x->rank, WHY), variance = lying(variance, 1, x->rank, WHY);
    if (gamma) gamma = lying(gamma, 1, x->rank, WHY);
    if (beta) beta = lying(beta, 1, x->rank, WHY);
    return mean && variance ? normal(x, mean, variance, gamma, beta, (float)number(c, @"epsilon", 1e-5), WHY) : nil;
  })
  OP(@"layer_norm", @"x", {
    ApxTensor *x = T(x), *gamma = maybe(c, @"gamma"), *beta = maybe(c, @"beta"), *mean, *variance;
    NSInteger dims[kMostRank];
    BOOL ok;
    unsigned axes = maskOf(c, @"axes", x->rank, &ok);
    if (!ok || !(variance = spread(x, axes, &mean, WHY))) return nil;
    for (int i = 0; i < x->rank; i++) dims[i] = axes >> i & 1 ? x->dims[i] : 1;
    if ((gamma && !(gamma = shaped(gamma, x->rank, dims, WHY))) || (beta && !(beta = shaped(beta, x->rank, dims, WHY)))) return nil;
    return normal(x, mean, variance, gamma, beta, (float)number(c, @"epsilon", 1e-5), WHY);
  })
  OP(@"l2_norm", @"x", {
    ApxTensor *x = T(x);
    if (x->rank < 3) return refuse(WHY, @"An operation wants an array of at least three dimensions");
    float e = (float)number(c, @"epsilon", 1e-6);
    ApxTensor *all = reduced(x, 7u << (x->rank - 3), kSumSquare, YES, 0, WHY);
    all = all ? each(all, ONE(sqrtf(x + e)), WHY) : nil;
    return all ? combined(x, all, over, WHY) : nil;
  })
  OP(@"local_response_norm", @"x size", {
    ApxTensor *x = T(x), *y = x->rank > 1 ? like(x, WHY) : refuse(WHY, @"An operation wants an array of at least three dimensions");
    float a = (float)number(c, @"alpha", 1e-4), b = (float)number(c, @"beta", 0.75), k = (float)number(c, @"k", 1);
    NSInteger size = MAX(whole(c, @"size", 1), 1), n = x->rank > 1 ? x->dims[1] : 1, plane = x->count / n / x->dims[0];
    for (NSInteger i = 0; y && i < x->count; i++) {
      NSInteger at = i / plane % n;
      float sum = 0;
      for (NSInteger j = MAX(at - size / 2, 0); j <= MIN(at + size / 2, n - 1); j++) sum += x->v[i + (j - at) * plane] * x->v[i + (j - at) * plane];
      y->v[i] = x->v[i] / powf(k + a / (float)size * sum, b);
    }
    return y;
  })

  OP(@"crop", @"x crop_height crop_width", {
    ApxTensor *x = T(x);
    NSArray<NSNumber *> *h = list(c, @"crop_height"), *w = list(c, @"crop_width");
    if (x->rank < 2 || h.count != 2 || w.count != 2) return refuse(WHY, @"A picture cannot be cropped so");
    x = cut(x, x->rank - 2, h[0].integerValue, 1, x->dims[x->rank - 2] - h[0].integerValue - h[1].integerValue, WHY);
    return x ? cut(x, x->rank - 1, w[0].integerValue, 1, x->dims[x->rank - 1] - w[0].integerValue - w[1].integerValue, WHY) : nil;
  })
  OP(@"crop_resize", @"x", return cropResize(c))
  OP(@"resample", @"x coordinates", return resample(c, T(coordinates)))
  OP(@"affine", @"x transform_matrix", return affine(c))
  OP(@"resize_nearest_neighbor", @"x", return resizeTo(c, number(c, @"target_size_height", 1), number(c, @"target_size_width", 1), YES, kUpsample))
  OP(@"resize_bilinear", @"x", Sampling how; return samplingOf(c, &how) ? resizeTo(c, number(c, @"target_size_height", 1), number(c, @"target_size_width", 1), NO, how) : nil)
  OP(@"upsample_nearest_neighbor", @"x", return scaleBy(c, YES, kUpsample))
  OP(@"upsample_bilinear", @"x", {
    BOOL corners = whole(c, @"align_corners", 1) != 0;
    return scaleBy(c, NO, corners ? kStrictEnds : whole(c, @"half_pixel_centers", 1) ? kHalfPixels : kUpsample);
  })
  OP(@"resize", @"x shape resized_dims", {
    ApxTensor *x = T(x);
    NSArray<NSNumber *> *shape = list(c, @"shape");
    NSInteger n = whole(c, @"resized_dims", 0), dims[kMostRank], lead;
    Sampling how;
    if (!samplingOf(c, &how)) return nil;
    if (n < 0 || n > (NSInteger)shape.count || n > x->rank) return refuse(WHY, @"An array cannot have this shape");
    memcpy(dims, x->dims, sizeof dims);
    for (NSInteger i = 1; i <= n; i++) {
      NSInteger to = shape[shape.count - (NSUInteger)i].integerValue;
      if (to) dims[x->rank - i] = to;
    }
    // Only the last two may have a new size: that is what the interpolation goes over.
    lead = 1;
    for (int i = 0; i < x->rank; i++) if (i < x->rank - 2) {
      if (dims[i] != x->dims[i]) return refuse(WHY, @"This Core ML resizes only the last two dimensions");
      lead *= dims[i];
    }
    if (x->rank < 1) return x;
    ApxTensor *flat = shaped(x, 3, (NSInteger[]){lead, x->rank > 1 ? x->dims[x->rank - 2] : 1, x->dims[x->rank - 1]}, WHY);
    flat = flat ? resized(flat, x->rank > 1 ? dims[x->rank - 2] : 1, dims[x->rank - 1], [text(c, @"interpolation_mode", @"LINEAR") isEqual:@"NEAREST_NEIGHBOR"], how, WHY) : nil;
    return flat ? shaped(flat, x->rank, dims, WHY) : nil;
  })

  OP(@"gather", @"x indices", return gather(c))
  OP(@"gather_nd", @"x indices", return gatherRows(c))
  OP(@"gather_along_axis", @"x indices", return alongAxis(c, NO))
  OP(@"scatter", @"data indices updates", return scatter(c))
  OP(@"scatter_nd", @"data indices updates", return scatterRows(c))
  OP(@"scatter_along_axis", @"data indices updates", return alongAxis(c, YES))
  OP(@"argsort", @"x", return [sorted(c, -1) lastObject])
  OP(@"topk", @"x", {
    NSArray *all = sorted(c, whole(c, @"k", 1));
    return all && !whole(c, @"return_indices", 1) ? @[ all[0] ] : all;
  })
  OP(@"non_maximum_suppression", @"boxes scores", return leftOver(c))
  OP(@"non_zero", @"x", {
    ApxTensor *x = T(x);
    NSInteger n = 0, steps[kMostRank];
    for (NSInteger i = 0; i < x->count; i++) n += x->v[i] != 0;
    ApxTensor *y = tensor(2, (NSInteger[]){n, MAX(x->rank, 1)}, WHY);
    stepsOf(x, steps);
    float *to = y ? y->v : NULL;
    for (NSInteger i = 0; y && i < x->count; i++) if (x->v[i] != 0) for (int d = 0; d < x->rank; d++) *to++ = (float)(i / steps[d] % x->dims[d]);
    return y;
  })
  OP(@"one_hot", @"indices one_hot_vector_size", {
    ApxTensor *x = T(indices);
    NSInteger n = whole(c, @"one_hot_vector_size", 0), dims[kMostRank];
    int at = axis(c, @"axis", -1, x->rank + 1);
    if (at < 0) return nil;
    if (n < 1 || x->rank >= kMostRank) return refuse(WHY, @"An array of the network has no size, or is too large");
    for (int i = 0; i <= x->rank; i++) dims[i] = i == at ? n : x->dims[i - (i > at)];
    ApxTensor *y = tensor(x->rank + 1, dims, WHY);
    NSInteger inner = product(x->dims, at, x->rank);
    float on = (float)number(c, @"on_value", 1), off = (float)number(c, @"off_value", 0);
    for (NSInteger i = 0; y && i < y->count; i++) y->v[i] = x->v[i / (inner * n) * inner + i % inner] == (float)(i / inner % n) ? on : off;
    return y;
  })
  OP(@"band_part", @"x", {
    ApxTensor *x = T(x), *y = x->rank > 1 ? like(x, WHY) : refuse(WHY, @"An operation wants a matrix");
    NSInteger below = whole(c, @"lower", -1), above = whole(c, @"upper", -1), h = x->rank > 1 ? x->dims[x->rank - 2] : 1, w = x->rank ? x->dims[x->rank - 1] : 1;
    for (NSInteger i = 0; y && i < x->count; i++) {
      NSInteger m = i / w % h, n = i % w;
      if ((below < 0 || m - n <= below) && (above < 0 || n - m <= above)) y->v[i] = x->v[i];
    }
    return y;
  })
  OP(@"cumsum", @"x", {
    ApxTensor *x = T(x), *y = like(x, WHY);
    int at = axis(c, @"axis", 0, x->rank);
    BOOL without = whole(c, @"exclusive", 0) != 0, back = whole(c, @"reverse", 0) != 0;
    if (at < 0 || !y) return nil;
    NSInteger n = x->dims[at], inner = product(x->dims, at + 1, x->rank);
    for (NSInteger i = 0; i < x->count / n; i++) {
      double sum = 0;
      for (NSInteger k = 0; k < n; k++) {
        NSInteger p = i / inner * n * inner + (back ? n - 1 - k : k) * inner + i % inner;
        if (!without) sum += x->v[p];
        y->v[p] = (float)sum;
        if (without) sum += x->v[p];
      }
    }
    return y;
  })
  OP(@"concat", @"", NSArray *all = several(c, @"values"); return all ? (whole(c, @"interleave", 0) ? mixed : joined)(all, whole(c, @"axis", 0), WHY) : nil)
  OP(@"stack", @"", NSArray *all = several(c, @"values"); return all ? stack(all, whole(c, @"axis", 0), WHY) : nil)
  OP(@"split", @"x", {
    NSArray *sizes = list(c, @"split_sizes");
    NSUInteger n = sizes.count ?: (NSUInteger)MAX(whole(c, @"num_splits", 0), 0);
    return n > 65536 ? refuse(WHY, @"An array cannot be split so") : split(T(x), whole(c, @"axis", 0), n, sizes, WHY);
  })
  OP(@"pad", @"x", return padAll(c))
  OP(@"tile", @"x reps", return tile(c))
  OP(@"fill", @"", return filled(list(c, @"shape") ?: @[], (float)number(c, @"value", 0), WHY))
  OP(@"fill_like", @"ref_tensor", {
    NSMutableArray *shape = [NSMutableArray array];
    for (int i = 0; i < T(ref_tensor)->rank; i++) [shape addObject:@(T(ref_tensor)->dims[i])];
    return filled(shape, (float)number(c, @"value", 0), WHY);
  })
  OP(@"range_1d", @"start end step", {
    double a = number(c, @"start", 0), b = number(c, @"end", 0), step = number(c, @"step", 1), n = step != 0 ? ceil((b - a) / step) : 0;
    ApxTensor *y = n >= 1 && n <= kMostNumbers ? tensor(1, (NSInteger[]){(NSInteger)n}, WHY) : refuse(WHY, @"A range has no numbers, or too many");
    for (NSInteger i = 0; y && i < y->count; i++) y->v[i] = (float)(a + (double)i * step);
    return y;
  })
  OP(@"shape", @"x", {
    NSMutableArray *shape = [NSMutableArray array];
    for (int i = 0; i < T(x)->rank; i++) [shape addObject:@(T(x)->dims[i])];
    return ofNumbers(shape, WHY);
  })
  OP(@"flatten2d", @"x", {
    ApxTensor *x = T(x);
    int at = whole(c, @"axis", 1) == x->rank ? x->rank : axis(c, @"axis", 1, x->rank);
    return at < 0 ? nil : shaped(x, 2, (NSInteger[]){product(x->dims, 0, at), product(x->dims, at, x->rank)}, WHY);
  })
  OP(@"batch_to_space", @"x", return betweenBatch(c, YES))
  OP(@"space_to_batch", @"x", return betweenBatch(c, NO))
  OP(@"depth_to_space", @"x", return blocks(T(x), whole(c, @"block_size", 0), kDepthToSpace, WHY))
  OP(@"space_to_depth", @"x", return blocks(T(x), whole(c, @"block_size", 0), kSpaceToDepth, WHY))
  OP(@"pixel_shuffle", @"x", return blocks(T(x), whole(c, @"upscale_factor", 0), kPixelShuffle, WHY))
  OP(@"pixel_unshuffle", @"x", return blocks(T(x), whole(c, @"downscale_factor", 0), kPixelUnshuffle, WHY))
  OP(@"expand_dims", @"x", return widen(c))
  OP(@"squeeze", @"x", return squeeze(c))
  OP(@"reshape", @"x", return reshaped(T(x), list(c, @"shape") ?: @[], YES, WHY))
  OP(@"reshape_like", @"x", return reshapeLike(c))
  OP(@"reverse", @"x", return reverse(c, nil))
  OP(@"reverse_sequence", @"x lengths", return reverse(c, list(c, @"lengths")))
  OP(@"slice_by_index", @"x begin end", ApxSlice s; return slicing(T(x), slicedOf(c), &s, WHY) ? taken(T(x), s.from, s.rank, s.dims, s.steps, WHY) : nil)
  OP(@"slice_by_size", @"x begin size", {
    NSArray<NSNumber *> *a = list(c, @"begin"), *n = list(c, @"size");
    ApxTensor *x = T(x);
    if ((int)a.count != x->rank || (int)n.count != x->rank) return refuse(WHY, @"A slice has not a value for each dimension");
    for (NSUInteger i = 0; x && i < a.count; i++) {
      NSInteger from = a[i].integerValue + (a[i].integerValue < 0 ? x->dims[i] : 0);
      x = cut(x, (int)i, from, 1, n[i].integerValue == -1 ? x->dims[i] - from : n[i].integerValue, WHY);
    }
    return x;
  })
  OP(@"slice_update", @"x update begin end", return sliceUpdate(c))
  OP(@"sliding_windows", @"x", {
    ApxTensor *x = T(x);
    int at = axis(c, @"axis", 0, x->rank);
    NSInteger size = whole(c, @"size", 0), stride = whole(c, @"stride", 1), dims[kMostRank], steps[kMostRank], own[kMostRank];
    if (at < 0) return nil;
    if (size < 1 || stride < 1 || size > x->dims[at] || x->rank >= kMostRank) return refuse(WHY, @"A window is larger than what it goes over");
    stepsOf(x, own);
    for (int i = 0; i <= x->rank; i++) {
      int from = i - (i > at);
      dims[i] = i == at ? (x->dims[at] - size) / stride + 1 : i == at + 1 ? size : x->dims[from];
      steps[i] = i == at ? own[at] * stride : own[from];
    }
    return taken(x, 0, x->rank + 1, dims, steps, WHY);
  })
  OP(@"transpose", @"x perm", {
    int64_t order[kMostRank];
    NSArray<NSNumber *> *perm = list(c, @"perm");
    if ((int)perm.count != T(x)->rank) return refuse(WHY, @"A transpose has not a value for each dimension");
    for (NSUInteger i = 0; i < perm.count; i++) order[i] = perm[i].longLongValue;
    return turned(T(x), order, WHY);
  })

  OP(@"random_uniform", @"", {
    double a = number(c, @"low", 0), b = number(c, @"high", 1);
    ApxTensor *y = filled(list(c, @"shape") ?: @[], 0, WHY);
    for (NSInteger i = 0; y && i < y->count; i++) y->v[i] = (float)(a + (b - a) * chance(c));
    return y;
  })
  OP(@"random_normal", @"", {
    double mean = number(c, @"mean", 0), wide = number(c, @"stddev", 1);
    ApxTensor *y = filled(list(c, @"shape") ?: @[], 0, WHY);
    for (NSInteger i = 0; y && i < y->count; i++) y->v[i] = (float)(mean + wide * bell(c));
    return y;
  })
  OP(@"random_bernoulli", @"", {
    double p = number(c, @"prob", 0.5);
    ApxTensor *y = filled(list(c, @"shape") ?: @[], 0, WHY);
    for (NSInteger i = 0; y && i < y->count; i++) y->v[i] = chance(c) < p;
    return y;
  })
  OP(@"random_categorical", @"x", return categorical(c))

  OP(@"quantize", @"input scale", return linearly(c, T(input), T(scale), maybe(c, @"zero_point"), NO))
  OP(@"dequantize", @"input scale", return linearly(c, T(input), T(scale), maybe(c, @"zero_point"), YES))
  OP(@"constexpr_affine_dequantize", @"quantized_data scale", return linearly(c, T(quantized_data), T(scale), maybe(c, @"zero_point"), YES))
  OP(@"constexpr_blockwise_shift_scale", @"data scale", return blockwise(c))
  OP(@"constexpr_lut_to_dense", @"indices lut", return unpalette(c))
  OP(@"constexpr_sparse_to_dense", @"nonzero_data mask", return unsparse(c))

  OP(@"make_list", @"", {
    NSInteger n = whole(c, @"init_length", 1);
    id shape = c->in[@"elem_shape"];
    // A shape with a text in it is known only when something is written.
    ApxTensor *empty = [shape isKindOfClass:ApxTensor.class] ? filled(numbers(shape), 0, WHY) : nil;
    NSMutableArray *ls = [NSMutableArray array];
    if (n < 0 || n > 1 << 20) return refuse(WHY, @"A list is too long");
    for (NSInteger i = 0; i < n; i++) [ls addObject:empty ?: (id)NSNull.null];
    *c->why = nil;
    return @[ ls ];
  })
  OP(@"list_length", @"", NSArray *ls = listOf(c); return ls ? filled(@[], (float)ls.count, WHY) : nil)
  OP(@"list_read", @"index", NSArray *ls = listOf(c); return ls ? listGet(c, ls, T(index)->v[0]) : nil)
  OP(@"list_write", @"index value", NSMutableArray *ls = listOf(c); return ls && listPut(c, ls, T(index)->v[0], T(value)) ? @[ ls ] : nil)
  OP(@"list_gather", @"indices", {
    NSArray *ls = listOf(c);
    NSMutableArray *all = [NSMutableArray array];
    for (NSInteger i = 0; ls && i < T(indices)->count; i++) {
      ApxTensor *one = listGet(c, ls, T(indices)->v[i]);
      if (!one) return nil;
      [all addObject:one];
    }
    return ls ? stack(all, 0, WHY) : nil;
  })
  OP(@"list_scatter", @"indices value", {
    NSMutableArray *ls = listOf(c);
    ApxTensor *all = T(value);
    if (!ls) return nil;
    if (!all->rank || all->dims[0] != T(indices)->count) return refuse(WHY, @"There is not a place for each new entry of a list");
    for (NSInteger i = 0; i < all->dims[0]; i++) {
      ApxTensor *one = cut(all, 0, i, 1, 1, WHY);
      if (!one || !(one = shaped(one, all->rank - 1, all->dims + 1, WHY)) || !listPut(c, ls, T(indices)->v[i], one)) return nil;
    }
    return @[ ls ];
  })
  return t;
}
ApxOperation ApxMLOperation(NSString *name, NSArray<NSString *> **needs) {
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = table(); });
  NSArray *found = all[name];
  if (needs) *needs = found[0];
  return found[1];
}
