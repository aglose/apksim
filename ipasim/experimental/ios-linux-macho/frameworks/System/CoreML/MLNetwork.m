// Neural networks (https://apple.github.io/coremltools/mlmodel/Format/NeuralNetwork.html), layer by layer on the processor, in 32-bit floats. A layer that is
// not here refuses the model when it is compiled: none is left out in silence.
#import "ML_Tensor.h"

typedef NSArray *(^Step)(NSArray *in, NSUInteger outs, NSString **why);  // what a layer makes of its inputs
// What a layer of a network that learns has beside its step. `back`: from how the loss grows with the output, how it grows with each input; a layer that learns
// adds to the slopes of its weights as it goes.
typedef NSArray *(^Back)(NSArray *in, ApxTensor *out, ApxTensor *slope, NSString **why);
typedef NSArray *(^BackOfAll)(NSArray *in, NSArray *slopes, NSString **why);  // for a layer with several outputs: NSNull where the loss does not grow with one
@interface ApxTaught : NSObject {
@public
  BOOL learns;
  Back back;
  BackOfAll backOfAll;
  NSMutableData *w, *b, *gw, *gb, *held[4];  // the weights and the bias that the step reads, their slopes, and what the optimizer keeps
}
@end
@implementation ApxTaught
@end
static NSData *own(ApxTaught *t, NSMutableData *__strong *place, NSData *w) { return t && t->learns && w ? (*place = [w mutableCopy]) : w; }

// ---- Weights ----
// `last`: the scales of weights in few bits go with the last dimension, not the first.
static NSData *weights(ApxPB m, NSInteger need, NSInteger channels, BOOL last, NSString **wrong) {
  if (need < 1 || need > kMostNumbers) return refuse(wrong, @"A layer has weights of no size");
  NSData *plain = ApxPBFloats(m, 1);
  ApxPB half = ApxPBSub(m, 2), raw = ApxPBSub(m, 30), q;
  NSMutableData *w = [NSMutableData dataWithLength:(NSUInteger)need * sizeof(float)];
  float *to = w.mutableBytes;
  if (plain.length) return plain.length == w.length ? plain : refuse(wrong, @"A layer has more or fewer weights than its size");
  if (half.at != half.end) {
    if (half.end - half.at != need * 2) return refuse(wrong, @"A layer has more or fewer weights than its size");
    for (NSInteger i = 0; i < need; i++) {
      __fp16 h;
      memcpy(&h, half.at + 2 * i, 2);
      to[i] = h;
    }
    return w;
  }
  NSInteger bits = ApxPBHas(m, 40, &q) ? (NSInteger)ApxPBInt(q, 1, 0) : 0;
  if (bits < 1 || bits > 8 || raw.end - raw.at != (need * bits + 7) / 8) return refuse(wrong, @"A layer has no weights, or in a form that does not run");
  if (bits < 8) apx_gap("CoreML: weights of fewer than 8 bits are read with the lowest bits first, as those of programs are: for networks it is not documented");
  NSData *scale = ApxPBFloats(ApxPBSub(q, 101), 1), *bias = ApxPBFloats(ApxPBSub(q, 101), 2), *table = ApxPBFloats(ApxPBSub(q, 102), 1);
  NSInteger scales = (NSInteger)scale.length / 4, biases = (NSInteger)bias.length / 4;
  if (table.length ? table.length != 4u << bits : (scales != 1 && scales != channels) || (biases > 1 && biases != channels)) return refuse(wrong, @"The scales of quantized weights do not go with the layer");
  for (NSInteger i = 0; i < need; i++) {
    NSInteger at = last ? i % channels : i / (need / channels);
    NSInteger bit = i * bits, byte = bit / 8;
    unsigned two = raw.at[byte];
    if (bit % 8 + bits > 8) two |= (unsigned)raw.at[byte + 1] << 8;
    two = two >> bit % 8 & ((1u << bits) - 1);
    to[i] = table.length ? ((const float *)table.bytes)[two] : (float)two * ((const float *)scale.bytes)[scales == 1 ? 0 : at] + (biases ? ((const float *)bias.bytes)[biases == 1 ? 0 : at] : 0);
  }
  return w;
}
static NSInteger sized(ApxPB m, uint32_t field, NSInteger none) {  // a size: 0 when it is out of reason
  int64_t n = ApxPBInt(m, field, none);
  return n < 0 || n > 1 << 26 ? 0 : (NSInteger)n;
}
// A parameter of which the format says "defaults to ... if not set or set to 0".
static float small(ApxPB m, uint32_t field, float usual) {
  float v = (float)ApxPBReal(m, field, 0);
  return v == 0 ? usual : v;
}
static BOOL two(ApxPB m, uint32_t field, NSInteger none, NSInteger *out) {
  NSData *d = ApxPBInts(m, field);
  const int64_t *v = d.bytes;
  for (int i = 0; i < 2; i++) out[i] = d.length == 16 ? (NSInteger)v[i] : none;
  return (d.length == 0 || d.length == 16) && out[0] > 0 && out[1] > 0 && out[0] < 1 << 20 && out[1] < 1 << 20;
}
static BOOL edges(ApxPB m, NSInteger *e) {  // a BorderAmounts: top, bottom, left, right
  int n = 0;
  memset(e, 0, 4 * sizeof *e);
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 10) continue;
    if (n == 4) return NO;
    e[n++] = sized(f.bytes, 1, 0), e[n++] = sized(f.bytes, 2, 0);
  }
  return n == 0 || n == 4;
}

// The function of an ActivationParams; `channels` is for the kinds with a parameter for each channel, which come back as arrays instead.
static One activation(ApxPB m, NSData **alphas, NSData **betas, NSString **wrong) {
  ApxPBField f, got = {0};
  while (ApxPBNext(&m, &f)) if (f.wire == 2) got = f;
  ApxPB p = got.bytes;
  float a = (float)ApxPBReal(p, 1, 0), b = (float)ApxPBReal(p, 2, 0);
  switch (got.field) {
    case 5: return ONE(a * x + b);
    case 10: return ONE(x > 0 ? x : 0);
    case 15: return ONE(x >= 0 ? x : a * x);
    case 20: return ONE(x >= a ? x : 0);
    case 30: return ONE(tanhf(x));
    case 31: return ONE(a * tanhf(b * x));
    case 40: return ONE(1 / (1 + expf(-x)));
    case 41: return ONE(fminf(fmaxf(a * x + b, 0), 1));
    case 50: return ONE(x >= 0 ? x : a * (expf(x) - 1));
    case 60: return ONE(x / (1 + fabsf(x)));
    case 70: return ONE(x > 20 ? x : log1pf(expf(x)));
    case 25:
    case 71:
      if (!alphas) break;
      *alphas = ApxPBFloats(ApxPBSub(p, 1), 1), *betas = got.field == 71 ? ApxPBFloats(ApxPBSub(p, 2), 1) : nil;
      if ((*alphas).length && (got.field == 25 || (*betas).length)) return nil;
      break;
  }
  return refuse(wrong, @"An activation is of no known kind");
}
static One unary(uint32_t kind, ApxPB p) {
  float a = (float)ApxPBReal(p, 1, 0), b = (float)ApxPBReal(p, 2, 0);
  int64_t mode = ApxPBInt(p, 1, 0);
  switch (kind) {
    case 220: {
      float alpha = (float)ApxPBReal(p, 2, 0), epsilon = small(p, 3, 1e-6f), shift = (float)ApxPBReal(p, 4, 0), scale = small(p, 5, 1);
#define WITH(expression) ^float(float x) { x = scale * x + shift; return (float)(expression); }
      switch (mode) {
        case 0: return WITH(sqrtf(x));
        case 1: return WITH(1 / sqrtf(x + epsilon));
        case 2: return WITH(1 / (x + epsilon));
        case 3: return WITH(powf(x, alpha));
        case 4: return WITH(expf(x));
        case 5: return WITH(logf(x));
        case 6: return WITH(fabsf(x));
        case 7: return WITH(fmaxf(alpha, x));
      }
      return nil;
    }
    case 600: return ONE(x);
    case 660: return ONE(fminf(fmaxf(x, a), b));
    case 665: return ONE(ceilf(x));
    case 670: return ONE(floorf(x));
    case 680: return ONE(x > 0 ? 1 : x < 0 ? -1 : 0);
    case 685: return ONE(rintf(x));
    case 700: return ONE(exp2f(x));
    case 710: return ONE(sinf(x));
    case 715: return ONE(cosf(x));
    case 720: return ONE(tanf(x));
    case 730: return ONE(asinf(x));
    case 735: return ONE(acosf(x));
    case 740: return ONE(atanf(x));
    case 750: return ONE(sinhf(x));
    case 755: return ONE(coshf(x));
    case 760: return ONE(tanhf(x));
    case 770: return ONE(asinhf(x));
    case 775: return ONE(acoshf(x));
    case 780: return ONE(atanhf(x));
    case 790: return ONE(erff(x));
    case 795:
      if (mode == 1) return ONE(0.5 * x * (1 + tanh(sqrt(2 / M_PI) * (x + 0.044715 * x * x * x))));
      return mode == 2 ? ONE(x / (1 + exp(-1.702 * x))) : ONE(0.5 * x * (1 + erf(x / M_SQRT2)));
    case 850: return ONE(x == 0);
  }
  return nil;
}

static Two binary(uint32_t kind) {
  switch (kind) {
    case 230: case 240: case 880: return plus;
    case 231: case 900: return times;
    case 260: case 875: return most;
    case 261: case 870: return least;
    case 815: return equal;
    case 820: return unequal;
    case 825: return less;
    case 827: return lessEqual;
    case 830: return greater;
    case 832: return greaterEqual;
    case 840: return either;
    case 845: return oneOf;
    case 855: return both;
    case 865: return modulo;
    case 885: return powf;
    case 890: return over;
    case 895: return floorOver;
    case 905: return minus;
  }
  return NULL;
}
// ---- Windows: convolution and pooling ----
// How a kernel lies along one side: what is before the first number, and how often it fits.
typedef struct { BOOL same, heavyBefore; NSInteger edges[4]; } Border;
static BOOL border(ApxPB m, uint32_t valid, Border *b) {
  ApxPB p;
  memset(b, 0, sizeof *b);
  if (ApxPBHas(m, valid + 1, &p)) return b->same = YES, b->heavyBefore = ApxPBInt(p, 1, 0) == 1, YES;
  return edges(ApxPBSub(ApxPBSub(m, valid), 1), b->edges);
}
static NSInteger fits(const Border *b, int side, NSInteger in, NSInteger kernel, NSInteger stride, NSInteger *before) {
  *before = b->edges[2 * side];
  if (!b->same) return in + b->edges[2 * side] + b->edges[2 * side + 1] < kernel ? 0 : (in + b->edges[2 * side] + b->edges[2 * side + 1] - kernel) / stride + 1;
  NSInteger out = (in + stride - 1) / stride, total = MAX(0, (out - 1) * stride + kernel - in);
  *before = b->heavyBefore ? total - total / 2 : total / 2;
  return out;
}
static Step convolution(ApxPB p, ApxTaught *t, BOOL fed, NSString **wrong) {  // `fed`: the weights are an input
  NSInteger outC = sized(p, 1, 0), kernelC = sized(p, 2, 0), groups = sized(p, 10, 1) ?: 1, kernel[2], stride[2], apart[2], fixed[2], need;
  BOOL back = ApxPBInt(p, 60, 0) != 0, given = ApxPBInts(p, 100).length != 0, biased = ApxPBInt(p, 70, 0) != 0;
  Border b;
  if (!two(p, 20, 3, kernel) || !two(p, 30, 1, stride) || !two(p, 40, 1, apart) || !two(p, 100, 1, fixed) || !border(p, 50, &b) || !outC || !kernelC || outC % groups || (back && kernelC % groups) || kernel[0] > 4096 || kernel[1] > 4096)
    return refuse(wrong, @"A convolution has sizes that do not go together");
  if (back) apart[0] = apart[1] = 1;
  if (__builtin_mul_overflow(back ? outC / groups * kernelC : outC * kernelC, kernel[0] * kernel[1], &need)) need = 0;
  if (fed && back) return refuse(wrong, @"The weights of a transposed convolution cannot be an input");
  NSData *w = fed ? nil : weights(ApxPBSub(p, 90), need, back ? kernelC : outC, NO, wrong), *bias = biased ? weights(ApxPBSub(p, 91), outC, 1, NO, wrong) : nil;
  if ((!w && !fed) || (biased && !bias)) return nil;
  if (fed) t = nil;  // no way back through both
  if (t) w = own(t, &t->w, w), bias = own(t, &t->b, bias);
  ApxWindow window = {{1, kernel[0], kernel[1]}, {1, stride[0], stride[1]}, {1, apart[0], apart[1]}, {0}, {1}, {1, given ? fixed[0] : 0, given ? fixed[1] : 0}};
  NSInteger kernel0 = kernel[0], kernel1 = kernel[1];
  ApxTensor *(^lay)(ApxTensor *, ApxWindow *, NSString **) = ^ApxTensor *(ApxTensor *x, ApxWindow *to, NSString **why) {  // where the window goes, and an array for what it makes
    ApxWindow k = window;
    NSInteger batch, c, plane, dims[kMostRank];
    if (!planes(x, &batch, &c, &plane, why)) return nil;
    if (c != (back ? kernelC : kernelC * groups)) return refuse(why, @"A convolution was given another number of channels than it takes");
    memcpy(dims, x->dims, sizeof dims);
    dims[x->rank - 3] = outC;
    for (int i = 0; i < 2; i++) {
      NSInteger in = k.in[1 + i] = x->dims[x->rank - 2 + i], size = (k.kernel[1 + i] - 1) * k.apart[1 + i] + 1, *before = &k.before[1 + i];
      if (!back) k.out[1 + i] = fits(&b, i, in, size, k.stride[1 + i], before);
      else {
        NSInteger all = (in - 1) * k.stride[1 + i] + size, out = k.out[1 + i] ?: b.same ? in * k.stride[1 + i] : all - b.edges[2 * i] - b.edges[2 * i + 1], total = MAX(all - out, 0);
        k.out[1 + i] = out, *before = !b.same ? b.edges[2 * i] : b.heavyBefore ? total - total / 2 : total / 2;
      }
      dims[x->rank - 2 + i] = k.out[1 + i];
    }
    *to = k;
    return tensor(x->rank, dims, why);
  };
  __unsafe_unretained ApxTaught *me = t;  // holds the block
  if (t && !back) t->back = ^NSArray *(NSArray *in, ApxTensor *out, ApxTensor *slope, NSString **why) {
    ApxTensor *x = in[0], *dx = like(x, why);
    ApxWindow k, other;
    if (!dx || !lay(x, &k, why)) return nil;
    NSInteger ch = kernelC * groups, batch = x->count / (ch * k.in[1] * k.in[2]), outs = k.out[1] * k.out[2], size = k.kernel[1] * k.kernel[2];
    other = k;  // the same window the other way round
    memcpy(other.in, k.out, sizeof k.out), memcpy(other.out, k.in, sizeof k.in);
    unfilter(slope->v, batch, outC, w.bytes, ch, groups, &other, NULL, dx->v);
    float *gb = me->gb.mutableBytes, *gw = me->gw.mutableBytes;
    for (NSInteger i = 0; gb && i < slope->count; i++) gb[i / outs % outC] += slope->v[i];
    for (NSInteger i = 0; gw && i < batch * outC; i++)
      for (NSInteger n = 0; n < kernelC * size; n++) {
        NSInteger o = i % outC, from = (i / outC * ch + o / (outC / groups) * kernelC + n / size) * k.in[1] * k.in[2], ky = n % size / k.kernel[2] * k.apart[1] - k.before[1], kx = n % k.kernel[2] * k.apart[2] - k.before[2];
        float sum = 0;
        for (NSInteger oy = 0; oy < k.out[1]; oy++) {
          NSInteger iy = oy * k.stride[1] + ky;
          if (iy < 0 || iy >= k.in[1]) continue;
          for (NSInteger ox = 0, ix = kx; ox < k.out[2] && ix < k.in[2]; ox++, ix += k.stride[2]) if (ix >= 0) sum += slope->v[(i * k.out[1] + oy) * k.out[2] + ox] * x->v[from + iy * k.in[2] + ix];
        }
        gw[o * kernelC * size + n] += sum;
      }
    return @[ dx ];
  };
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    ApxTensor *x = in[0];
    ApxWindow k;
    ApxTensor *own = fed ? in[1] : nil;
    const NSInteger *size = own ? own->dims + own->rank - 4 : NULL;
    if (own && (own->rank < 4 || own->count != need || size[0] != outC || size[1] != kernelC || size[2] != kernel0 || size[3] != kernel1)) return refuse(why, @"A convolution was given weights of another size than it says");
    ApxTensor *y = lay(x, &k, why);
    NSInteger c = back ? kernelC : kernelC * groups;
    if (y) (back ? unfilter : filter)(x->v, x->count / (c * k.in[1] * k.in[2]), c, own ? own->v : w.bytes, outC, groups, &k, bias.bytes, y->v);
    return y ? @[ y ] : nil;
  };
}
static Step pooling(ApxPB p, ApxTaught *t, NSString **wrong) {
  int64_t how = ApxPBInt(p, 1, 0);
  NSInteger kernel[2], stride[2], around[2] = {0};
  BOOL global = ApxPBInt(p, 60, 0) != 0, inside = ApxPBInt(p, 50, 0) != 0, last = ApxPBHas(p, 32, NULL);
  Border b;
  NSData *pads = ApxPBInts(ApxPBSub(p, 32), 10);
  if (pads.length == 16) for (int i = 0; i < 2; i++) around[i] = (NSInteger)((const int64_t *)pads.bytes)[i];
  if (how < 0 || how > 2 || !two(p, 10, 3, kernel) || !two(p, 20, 1, stride) || !border(p, 30, &b) || around[0] < 0 || around[1] < 0 || around[0] > 4096 || around[1] > 4096)
    return refuse(wrong, @"A pooling layer has sizes that do not go together");
  ApxWindow window = {{1, kernel[0], kernel[1]}, {1, stride[0], stride[1]}, {1, 1, 1}, {0, around[0], around[1]}, {1}, {1}};
  ApxTensor *(^lay)(ApxTensor *, ApxWindow *, NSString **) = ^ApxTensor *(ApxTensor *x, ApxWindow *to, NSString **why) {
    ApxWindow k = window;
    NSInteger batch, c, plane, dims[kMostRank];
    if (!planes(x, &batch, &c, &plane, why)) return nil;
    memcpy(dims, x->dims, sizeof dims);
    for (int i = 1; i < 3; i++) {
      NSInteger along = k.in[i] = x->dims[x->rank - 3 + i], pad = k.before[i];
      k.before[i] = 0;
      if (global) k.kernel[i] = along, k.out[i] = 1;
      else if (last) {
        k.out[i] = along + 2 * pad < k.kernel[i] ? 0 : (along + 2 * pad - k.kernel[i] + k.stride[i] - 1) / k.stride[i] + 1;
        if ((window.before[1] || window.before[2]) && (k.out[i] - 1) * k.stride[i] >= along + pad) k.out[i]--;
        k.before[i] = pad;
      } else k.out[i] = fits(&b, i - 1, along, k.kernel[i], k.stride[i], &k.before[i]);
      dims[x->rank - 3 + i] = k.out[i];
    }
    *to = k;
    return tensor(x->rank, dims, why);
  };
  if (t && how < 2) t->back = ^NSArray *(NSArray *in, ApxTensor *out, ApxTensor *slope, NSString **why) {
    ApxTensor *x = in[0], *dx = like(x, why);
    ApxWindow k;
    if (!dx || !lay(x, &k, why)) return nil;
    NSInteger outs = k.out[1] * k.out[2];
    for (NSInteger i = 0; i < slope->count; i++) {
      const float *from = x->v + i / outs * k.in[1] * k.in[2];
      float *to = dx->v + (from - x->v);
      NSInteger y0 = i % outs / k.out[2] * k.stride[1] - k.before[1], x0 = i % k.out[2] * k.stride[2] - k.before[2], y1 = MIN(y0 + k.kernel[1], k.in[1]), x1 = MIN(x0 + k.kernel[2], k.in[2]), best = -1;
      y0 = MAX(y0, 0), x0 = MAX(x0, 0);
      float share = slope->v[i] / (float)(inside ? MAX((y1 - y0) * (x1 - x0), 1) : k.kernel[1] * k.kernel[2]);
      for (NSInteger iy = y0; iy < y1; iy++)
        for (NSInteger ix = x0; ix < x1; ix++) {
          NSInteger at = iy * k.in[2] + ix;
          if (how == 1) to[at] += share;
          else if (best < 0 || from[at] > from[best]) best = at;
        }
      if (best >= 0) to[best] += slope->v[i];
    }
    return @[ dx ];
  };
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    ApxTensor *x = in[0], *y;
    ApxWindow k;
    if ((y = lay(x, &k, why))) pool(x->v, x->count / (k.in[1] * k.in[2]), &k, (int)how, inside, y->v);
    return y ? @[ y ] : nil;
  };
}

static Step inner(ApxPB p, ApxTaught *t, NSString **wrong) {
  NSInteger inC = sized(p, 1, 0), outC = sized(p, 2, 0), need;
  if (ApxPBInt(p, 22, 0)) return refuse(wrong, @"This Core ML does not run layers that quantize as they go");
  if (__builtin_mul_overflow(inC, outC, &need)) need = 0;
  NSData *w = weights(ApxPBSub(p, 20), need, outC, NO, wrong), *b = ApxPBInt(p, 10, 0) ? weights(ApxPBSub(p, 21), outC, 1, NO, wrong) : nil;
  if (!w || (ApxPBInt(p, 10, 0) && !b)) return nil;
  __unsafe_unretained ApxTaught *me = t;  // holds the block
  if (t) w = own(t, &t->w, w), b = own(t, &t->b, b), t->back = ^NSArray *(NSArray *in, ApxTensor *out, ApxTensor *slope, NSString **why) {
    ApxTensor *x = in[0], *dx = like(x, why);
    float *gw = me->gw.mutableBytes, *gb = me->gb.mutableBytes;
    for (NSInteger i = 0; dx && i < slope->count; i++) {
      NSInteger n = i / outC, o = i % outC;
      const float *row = (const float *)w.bytes + o * inC, *from = x->v + n * inC;
      for (NSInteger k = 0; k < inC; k++) dx->v[n * inC + k] += slope->v[i] * row[k];
      for (NSInteger k = 0; gw && k < inC; k++) gw[o * inC + k] += slope->v[i] * from[k];
      if (gb) gb[o] += slope->v[i];
    }
    return dx ? @[ dx ] : nil;
  };
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    ApxTensor *x = in[0];
    int from = x->rank >= 4 ? x->rank - 3 : MAX(x->rank - 1, 0);  // where the channels begin
    NSInteger dims[kMostRank] = {1, 1, 1, 1, 1, 1};
    if (product(x->dims, from, x->rank) != inC) return refuse(why, @"An inner product was given another number of channels than it takes");
    memcpy(dims, x->dims, (size_t)from * sizeof *dims);
    dims[from] = outC;
    ApxTensor *y = tensor(MAX(x->rank, 1), dims, why);
    if (y) multiply(x->v, x->count / inC, inC, w.bytes, outC, NO, b.bytes, y->v);
    return y ? @[ y ] : nil;
  };
}
static Step embedding(ApxPB p, BOOL any, NSString **wrong) {
  NSInteger words = sized(p, 1, 0), size = sized(p, 2, 0), need;
  BOOL biased = ApxPBInt(p, any ? 3 : 10, 0) != 0;
  if (__builtin_mul_overflow(words, size, &need)) need = 0;
  NSData *w = weights(ApxPBSub(p, 20), need, size, NO, wrong), *b = biased ? weights(ApxPBSub(p, 21), size, 1, NO, wrong) : nil;
  if (!w || (biased && !b)) return nil;
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    ApxTensor *x = in[0];
    int at = x->rank - (any ? 1 : 3);
    NSInteger dims[kMostRank];
    memcpy(dims, x->dims, sizeof dims);
    if (at < 0 || product(dims, at, x->rank) != 1) return refuse(why, @"An embedding was given more than one word for a place");
    dims[at] = size;
    ApxTensor *y = tensor(x->rank, dims, why);
    for (NSInteger i = 0; y && i < x->count; i++) {
      if (!(x->v[i] >= 0 && x->v[i] < words)) return refuse(why, @"An embedding was given a word that it does not have");
      for (NSInteger o = 0; o < size; o++) y->v[i * size + o] = ((const float *)w.bytes)[o * words + (NSInteger)x->v[i]] + (b ? ((const float *)b.bytes)[o] : 0);
    }
    return y ? @[ y ] : nil;
  };
}
static Step matmul(ApxPB p, NSString **wrong) {
  BOOL ta = ApxPBInt(p, 1, 0) != 0, tb = ApxPBInt(p, 2, 0) != 0, own = ApxPBHas(p, 8, NULL), biased = ApxPBInt(p, 7, 0) != 0;
  NSInteger rows = sized(p, 5, 0), columns = sized(p, 6, 0), need;
  if (ApxPBInt(p, 10, 0)) return refuse(wrong, @"This Core ML does not run layers that quantize as they go");
  if (__builtin_mul_overflow(rows, columns, &need)) need = 0;
  NSData *w = own ? weights(ApxPBSub(p, 8), need, columns, NO, wrong) : nil, *bias = own && biased ? weights(ApxPBSub(p, 9), columns, 1, NO, wrong) : nil;
  if (own && (!w || (biased && !bias))) return nil;
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    ApxTensor *a = in[0], *b = in.count > 1 ? in[1] : nil;
    NSInteger dims[kMostRank];
    if (own && !b) {
      if (!a->rank || a->dims[a->rank - 1] != rows) return refuse(why, @"A matrix was given a row of another length");
      memcpy(dims, a->dims, sizeof dims);
      dims[a->rank - 1] = columns;
      ApxTensor *y = tensor(a->rank, dims, why);
      if (y) multiply(a->v, a->count / rows, rows, w.bytes, columns, NO, bias.bytes, y->v);  // [rows, columns] stored column by column
      return y ? @[ y ] : nil;
    }
    if (!b || !a->rank || !b->rank) return refuse(why, @"A product of matrices lacks its second one");
    // A single row or column is turned like any other matrix.
    if (a->rank == 1) a = shaped(a, 2, (NSInteger[]){1, a->dims[0]}, why);
    if (b->rank == 1) b = shaped(b, 2, (NSInteger[]){b->dims[0], 1}, why);
    ApxTensor *y = a && b ? matrices(a, b, ta, tb, why) : nil;
    return y ? @[ y ] : nil;
  };
}

static One slopeOf(ApxPB m) {  // of an activation
  ApxPBField f, got = {0};
  while (ApxPBNext(&m, &f)) if (f.wire == 2) got = f;
  float a = (float)ApxPBReal(got.bytes, 1, 0), b = (float)ApxPBReal(got.bytes, 2, 0);
  switch (got.field) {
    case 5: return ONE(((void)x, a));
    case 10: return ONE(x > 0);
    case 15: return ONE(x >= 0 ? 1 : a);
    case 20: return ONE(x >= a);
    case 30: return ONE(1 - tanhf(x) * tanhf(x));
    case 31: return ONE(a * b * (1 - tanhf(b * x) * tanhf(b * x)));
    case 40: return ONE(1 / (1 + expf(-x)) * (1 - 1 / (1 + expf(-x))));
    case 41: return ONE(a * x + b > 0 && a * x + b < 1 ? a : 0);
    case 50: return ONE(x >= 0 ? 1 : a * expf(x));
    case 60: return ONE(1 / ((1 + fabsf(x)) * (1 + fabsf(x))));
    case 70: return ONE(1 / (1 + expf(-x)));
  }
  return nil;
}
// ---- Recurrent layers ----
// The gates of a layer: `parts` triples of a weight matrix [out, in], a recursion matrix [out, out] and a bias.
typedef struct { const float *w, *r, *b, *p; } Gate;
static BOOL gate(NSMutableArray *keep, ApxPB m, const uint32_t *fields, BOOL biased, BOOL peeps, NSInteger in, NSInteger out, Gate *g, NSString **wrong) {
  NSData *w = weights(ApxPBSub(m, fields[0]), in * out, out, NO, wrong), *r = weights(ApxPBSub(m, fields[1]), out * out, out, NO, wrong);
  NSData *b = biased ? weights(ApxPBSub(m, fields[2]), out, 1, NO, wrong) : nil, *p = peeps && fields[3] ? weights(ApxPBSub(m, fields[3]), out, 1, NO, wrong) : nil;
  if (!w || !r || (biased && !b) || (peeps && fields[3] && !p)) return NO;
  [keep addObjectsFromArray:@[ w, r ]];
  if (b) [keep addObject:b];
  if (p) [keep addObject:p];
  *g = (Gate){w.bytes, r.bytes, b.bytes, p.bytes};
  return YES;
}
static float summed(const Gate *g, NSInteger o, const float *x, NSInteger in, const float *y, NSInteger out, const float *cell, float extra) {
  float sum = (g->b ? g->b[o] : 0) + extra + (g->p && cell ? g->p[o] * cell[o] : 0);
  for (NSInteger i = 0; i < in; i++) sum += g->w[o * in + i] * x[i];
  for (NSInteger i = 0; i < out; i++) sum += g->r[o * out + i] * y[i];
  return sum;
}
static void through(const Gate *g, const float *x, NSInteger in, const float *y, NSInteger out, const float *cell, float extra, One f, float *to) {
  for (NSInteger o = 0; o < out; o++) to[o] = f(fminf(fmaxf(summed(g, o, x, in, y, out, cell, extra), -50), 50));
}
// The other way: from how the loss grows with what the gate gives, how it grows with all that it was given.
static void behind(const Gate *g, const float *x, NSInteger in, const float *y, NSInteger out, const float *cell, float extra, One slope, const float *d, float *dx, float *dy, float *dcell) {
  for (NSInteger o = 0; o < out; o++) {
    float sum = summed(g, o, x, in, y, out, cell, extra), by = fabsf(sum) < 50 ? slope(sum) * d[o] : 0;
    for (NSInteger i = 0; i < in; i++) dx[i] += g->w[o * in + i] * by;
    for (NSInteger i = 0; i < out; i++) dy[i] += g->r[o * out + i] * by;
    if (g->p && cell && dcell) dcell[o] += g->p[o] * by;
  }
}
typedef void (^Advance)(const float *x, float *y, float *cell, float *room);  // one step for one of the batch; `room` holds 4 rows
typedef struct { NSInteger in, out; BOOL sequence, cells; } Recurrent;
static NSArray *run(ApxTensor *x, NSArray *states, NSUInteger from, Recurrent r, BOOL back, Advance advance, NSString **why) {  // the output, the last state and the last cells
  if (x->rank != 5 || x->dims[2] * x->dims[3] * x->dims[4] != r.in) return refuse(why, @"A recurrent layer wants an array [sequence, batch, vector, 1, 1]");
  NSInteger n = x->dims[0], batch = x->dims[1];
  ApxTensor *y = tensor(5, (NSInteger[]){r.sequence ? n : 1, batch, r.out, 1, 1}, why), *state[2];
  for (NSUInteger i = 0; i < 2; i++) {
    if (!(state[i] = tensor(5, (NSInteger[]){1, batch, r.out, 1, 1}, why))) return nil;
    ApxTensor *given = from + i < states.count && (i == 0 || r.cells) && states[from + i] != NSNull.null ? states[from + i] : nil;
    if (given && given->count != state[i]->count) return refuse(why, @"The state of a recurrent layer has another size");
    if (given) memcpy(state[i]->v, given->v, (size_t)given->count * sizeof(float));
  }
  float *room = malloc((size_t)r.out * 4 * sizeof(float));
  for (NSInteger t = 0; y && t < n; t++)
    for (NSInteger b = 0; b < batch; b++) {
      float *now = state[0]->v + b * r.out;
      advance(x->v + ((back ? n - 1 - t : t) * batch + b) * r.in, now, state[1]->v + b * r.out, room);
      if (r.sequence || t == n - 1) memcpy(y->v + ((r.sequence ? t : 0) * batch + b) * r.out, now, (size_t)r.out * sizeof(float));
    }
  free(room);
  return y ? @[ y, state[0], state[1] ] : nil;
}
// One step back: y and cell are what the step began with; dy and dcell are of what it made, and then of what it began with; dx is added to. `room`: 8 rows.
typedef void (^Undo)(const float *x, const float *y, const float *cell, float *dy, float *dcell, float *dx, float *room);
// The way back through all steps of one direction. The slope of its outputs begins at `at` in each row of `slope`, those of its last state and cells are
// `last` and `cells`; each may be missing. `flip`: the rows are in the order of the
// words, though it went through them from the end.
static BOOL unrun(NSArray *in, NSUInteger from, Recurrent r, BOOL back, Advance advance, Undo undo, ApxTensor *slope, ApxTensor *last, ApxTensor *cells, NSInteger at, BOOL flip, NSArray<ApxTensor *> *to, NSString **why) {
  ApxTensor *x = in[0];
  NSInteger n = x->dims[0], batch = x->dims[1], row = slope ? slope->count / (batch * (r.sequence ? n : 1)) : 0, out = r.out;
  if ((last && last->count != batch * out) || (cells && cells->count != batch * out)) return refuse(why, @"The state of a recurrent layer has another size") != nil;
  if (slope && (row < at + out || slope->count != batch * (r.sequence ? n : 1) * row)) return refuse(why, @"The output of a recurrent layer has another size") != nil;  // two outputs of one name
  ApxTensor *states = tensor(3, (NSInteger[]){n + 1, 2, out}, why), *d = tensor(2, (NSInteger[]){10, out}, why);
  if (!states || !d) return NO;
  for (NSInteger b = 0; b < batch; b++) {
    float *dy = d->v, *dcell = d->v + out, *room = d->v + 2 * out;
    memset(states->v, 0, (size_t)(2 * out) * sizeof(float)), memset(d->v, 0, (size_t)(2 * out) * sizeof(float));
    if (last) memcpy(dy, last->v + b * out, (size_t)out * sizeof(float));
    if (cells && r.cells) memcpy(dcell, cells->v + b * out, (size_t)out * sizeof(float));
    for (NSUInteger i = 0; i < 2; i++)
      if (from + i < in.count && (i == 0 || r.cells) && in[from + i] != NSNull.null) memcpy(states->v + (NSInteger)i * out, ((ApxTensor *)in[from + i])->v + b * out, (size_t)out * sizeof(float));
    for (NSInteger t = 0; t < n; t++) {
      float *now = states->v + t * 2 * out, *next = now + 2 * out;
      memcpy(next, now, (size_t)(2 * out) * sizeof(float));
      advance(x->v + ((back ? n - 1 - t : t) * batch + b) * r.in, next, next + out, room);
    }
    for (NSInteger t = n - 1; t >= 0; t--) {
      const float *now = states->v + t * 2 * out;
      NSInteger word = back ? n - 1 - t : t, line = (r.sequence ? (flip ? n - 1 - t : t) : 0) * batch + b;
      if (slope && (r.sequence || t == n - 1)) for (NSInteger k = 0; k < out; k++) dy[k] += slope->v[line * row + at + k];
      undo(x->v + (word * batch + b) * r.in, now, now + out, dy, dcell, to[0]->v + (word * batch + b) * r.in, room);
    }
    for (NSUInteger i = 0; i < 2; i++) if (from + i < in.count && (i == 0 || r.cells) && in[from + i] != NSNull.null) memcpy(to[from + i]->v + b * out, d->v + (NSInteger)i * out, (size_t)out * sizeof(float));
  }
  return YES;
}
static NSArray<One> *slopesOf(ApxPB m, uint32_t field) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != field || f.wire != 2) continue;
    One one = slopeOf(f.bytes);
    if (!one) return nil;
    [all addObject:one];
  }
  return all;
}
static NSArray<One> *functions(ApxPB m, uint32_t field, NSUInteger need, NSString **wrong) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != field || f.wire != 2) continue;
    One one = activation(f.bytes, NULL, NULL, wrong);
    if (!one) return nil;
    [all addObject:one];
  }
  return all.count == need ? all : refuse(wrong, @"A recurrent layer has more or fewer activations than it needs");
}
static Advance lstm(ApxPB m, ApxPB how, NSArray<One> *f, NSArray<One> *s, NSInteger in, NSInteger out, Undo *undo, NSString **wrong) {
  static const uint32_t fields[4][4] = {{1, 20, 40, 60}, {2, 21, 41, 61}, {3, 22, 42, 0}, {4, 23, 43, 62}};  // input, forget, block input, output
  NSMutableArray *keep = [NSMutableArray array];
  NSMutableData *room = [NSMutableData dataWithLength:4 * sizeof(Gate)];
  if (ApxPBInt(how, 50, 0)) return refuse(wrong, @"This Core ML does not run LSTM layers whose gates are coupled");
  for (int i = 0; i < 4; i++) if (!f || !gate(keep, m, fields[i], ApxPBInt(how, 20, 0) != 0, ApxPBInt(how, 40, 0) != 0, in, out, (Gate *)room.mutableBytes + i, wrong)) return nil;
  float extra = ApxPBInt(how, 30, 0) ? 1 : 0, most = fabsf(small(how, 60, 50));
  if (undo && s.count == 3) *undo = ^(const float *x, const float *y, const float *cell, float *dy, float *dcell, float *dx, float *r) {
    const Gate *g = room.bytes;
    float *i = r, *forget = r + out, *z = r + 2 * out, *o = r + 3 * out, *now = r + 4 * out, *di = r + 5 * out, *dz = r + 6 * out, *df = r + 7 * out;
    (void)keep;
    through(g, x, in, y, out, cell, 0, f[0], i), through(g + 1, x, in, y, out, cell, extra, f[0], forget), through(g + 2, x, in, y, out, NULL, 0, f[1], z);
    for (NSInteger k = 0; k < out; k++) now[k] = fminf(fmaxf(cell[k] * forget[k] + i[k] * z[k], -most), most);
    through(g + 3, x, in, y, out, now, 0, f[0], o);
    for (NSInteger k = 0; k < out; k++) dcell[k] += dy[k] * o[k] * s[2](now[k]), di[k] = dy[k] * f[2](now[k]), dy[k] = 0;
    behind(g + 3, x, in, y, out, now, 0, s[0], di, dx, dy, dcell);
    for (NSInteger k = 0; k < out; k++) {
      float d = fabsf(now[k]) < most ? dcell[k] : 0;
      di[k] = d * z[k], dz[k] = d * i[k], df[k] = d * cell[k], dcell[k] = d * forget[k];
    }
    behind(g, x, in, y, out, cell, 0, s[0], di, dx, dy, dcell), behind(g + 1, x, in, y, out, cell, extra, s[0], df, dx, dy, dcell), behind(g + 2, x, in, y, out, NULL, 0, s[1], dz, dx, dy, NULL);
  };
  return ^(const float *x, float *y, float *cell, float *r) {
    const Gate *g = room.bytes;
    float *i = r, *forget = r + out, *z = r + 2 * out, *o = r + 3 * out;
    (void)keep;  // what the gates point into
    through(g, x, in, y, out, cell, 0, f[0], i);
    through(g + 1, x, in, y, out, cell, extra, f[0], forget);
    through(g + 2, x, in, y, out, NULL, 0, f[1], z);
    for (NSInteger k = 0; k < out; k++) {
      cell[k] = cell[k] * forget[k] + i[k] * z[k];
      cell[k] = fminf(fmaxf(cell[k], -most), most);
    }
    through(g + 3, x, in, y, out, cell, 0, f[0], o);
    for (NSInteger k = 0; k < out; k++) y[k] = f[2](cell[k]) * o[k];
  };
}
static NSArray *some(NSArray *all, NSUInteger n, NSString **why) { return !all ? nil : n <= all.count ? [all subarrayWithRange:NSMakeRange(0, n)] : refuse(why, @"A layer has more outputs than it makes"); }
static Step recurrent(uint32_t kind, ApxPB p, ApxTaught *t, NSString **wrong) {
  Recurrent r = {sized(p, 1, 0), sized(p, 2, 0), ApxPBInt(p, 15, 0) != 0, NO};
  if (!r.in || !r.out || r.in > 1 << 16 || r.out > 1 << 14) return refuse(wrong, @"A recurrent layer has no size");
  BOOL back = ApxPBInt(p, 100, 0) != 0;
  Advance one, other = nil;
  Undo undo = nil, second = nil;  // nil: with a function that has no slope here
  NSArray<One> *s = slopesOf(p, 10);
  if (kind == 400) {
    One f = activation(ApxPBSub(p, 10), NULL, NULL, wrong);
    NSMutableArray *keep = [NSMutableArray array];
    Gate g;
    if (!f || !gate(keep, p, (const uint32_t[]){30, 31, 32, 0}, ApxPBInt(p, 20, 0) != 0, NO, r.in, r.out, &g, wrong)) return nil;
    one = ^(const float *x, float *y, float *cell, float *room) {
      (void)keep;
      through(&g, x, r.in, y, r.out, NULL, 0, f, room);
      memcpy(y, room, (size_t)r.out * sizeof(float));
    };
    if (s.count == 1) undo = ^(const float *x, const float *y, const float *cell, float *dy, float *dcell, float *dx, float *room) {
      (void)keep;
      memcpy(room, dy, (size_t)r.out * sizeof(float)), memset(dy, 0, (size_t)r.out * sizeof(float));
      behind(&g, x, r.in, y, r.out, NULL, 0, s[0], room, dx, dy, NULL);
    };
  } else if (kind == 410) {
    NSArray<One> *f = functions(p, 10, 2, wrong);
    NSMutableArray *keep = [NSMutableArray array];
    Gate z, reset, o;
    BOOL biased = ApxPBInt(p, 20, 0) != 0;
    if (!f || !gate(keep, p, (const uint32_t[]){30, 50, 70, 0}, biased, NO, r.in, r.out, &z, wrong) || !gate(keep, p, (const uint32_t[]){31, 51, 71, 0}, biased, NO, r.in, r.out, &reset, wrong) ||
        !gate(keep, p, (const uint32_t[]){32, 52, 72, 0}, biased, NO, r.in, r.out, &o, wrong)) return nil;
    one = ^(const float *x, float *y, float *cell, float *room) {
      float *zt = room, *rt = room + r.out, *ot = room + 2 * r.out;
      (void)keep;
      through(&z, x, r.in, y, r.out, NULL, 0, f[0], zt);
      through(&reset, x, r.in, y, r.out, NULL, 0, f[0], rt);
      for (NSInteger k = 0; k < r.out; k++) rt[k] *= y[k];
      through(&o, x, r.in, rt, r.out, NULL, 0, f[1], ot);
      for (NSInteger k = 0; k < r.out; k++) y[k] = (1 - zt[k]) * ot[k] + zt[k] * y[k];
    };
    if (s.count == 2) undo = ^(const float *x, const float *y, const float *cell, float *dy, float *dcell, float *dx, float *room) {
      float *zt = room, *rt = room + r.out, *ot = room + 2 * r.out, *dz = room + 3 * r.out, *dr = room + 4 * r.out, *dot = room + 5 * r.out, *was = room + 6 * r.out;
      (void)keep;
      through(&z, x, r.in, y, r.out, NULL, 0, f[0], zt), through(&reset, x, r.in, y, r.out, NULL, 0, f[0], rt);
      for (NSInteger k = 0; k < r.out; k++) was[k] = rt[k] * y[k];
      through(&o, x, r.in, was, r.out, NULL, 0, f[1], ot);
      for (NSInteger k = 0; k < r.out; k++) dz[k] = dy[k] * (y[k] - ot[k]), dot[k] = dy[k] * (1 - zt[k]), dy[k] *= zt[k], dr[k] = 0;
      behind(&o, x, r.in, was, r.out, NULL, 0, s[1], dot, dx, dr, NULL);
      for (NSInteger k = 0; k < r.out; k++) dy[k] += dr[k] * rt[k], dr[k] *= y[k];
      behind(&z, x, r.in, y, r.out, NULL, 0, s[0], dz, dx, dy, NULL), behind(&reset, x, r.in, y, r.out, NULL, 0, s[0], dr, dx, dy, NULL);
    };
  } else {
    ApxPB how = ApxPBSub(p, 15), sides[2] = {{0}, {0}};
    int n = 0;
    r.sequence = ApxPBInt(how, 10, 0) != 0, r.cells = YES;
    for (ApxPB all = p, *at = &all; at; at = NULL) for (ApxPBField f; ApxPBNext(at, &f);) if (f.field == 20 && n < 2) sides[n++] = f.bytes;
    one = lstm(sides[0], how, functions(p, 10, 3, wrong), s, r.in, r.out, &undo, wrong);
    if (kind == 430) {
      back = NO;
      other = one ? lstm(sides[1], how, functions(p, 11, 3, wrong), slopesOf(p, 11), r.in, r.out, &second, wrong) : nil;
      if (!other) return nil;
    }
  }
  if (!one) return nil;
  // Its own weights stay as they are; what lies before it learns through it.
  if (t && !t->learns && undo && (!other || second)) t->backOfAll = ^NSArray *(NSArray *in, NSArray *slopes, NSString **why) {
    ApxTensor *(^of)(NSUInteger) = ^ApxTensor *(NSUInteger i) { return i < slopes.count && slopes[i] != NSNull.null ? slopes[i] : nil; };
    NSMutableArray<ApxTensor *> *to = [NSMutableArray array];
    for (id one in in) {
      ApxTensor *d = one == NSNull.null ? tensor(1, (NSInteger[]){1}, why) : like(one, why);
      if (!d) return nil;
      [to addObject:d];
    }
    if (!unrun(in, 1, r, back, one, undo, of(0), of(1), of(2), 0, NO, to, why) || (other && !unrun(in, 3, r, YES, other, second, of(0), of(3), of(4), r.out, YES, to, why))) return nil;
    return to;
  };
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    NSArray *all = run(in[0], in, 1, r, back, one, why), *behind = all && other ? run(in[0], in, 3, r, YES, other, why) : nil;
    if (!other) return some(all, outs, why);
    if (!behind) return nil;
    ApxTensor *b = behind[0];
    if (r.sequence) {  // the backward outputs go with the words that they end at
      NSInteger steps[kMostRank];
      stepsOf(b, steps);
      NSInteger from = (b->dims[0] - 1) * steps[0];
      steps[0] = -steps[0];
      b = taken(b, from, 5, b->dims, steps, why);
    }
    ApxTensor *y = b ? joined(@[ all[0], b ], 2, why) : nil;
    return y ? some(@[ y, all[1], all[2], behind[1], behind[2] ], outs, why) : nil;
  };
}

// ---- Shapes ----
static Step padding(ApxPB p, NSString **wrong) {
  NSInteger e[4];
  if (!edges(ApxPBSub(p, 10), e)) return refuse(wrong, @"A padding layer has sizes that do not go together");
  int how = ApxPBHas(p, 2, NULL) ? 2 : ApxPBHas(p, 3, NULL) ? 3 : 1;
  float value = (float)ApxPBReal(ApxPBSub(p, 1), 1, 0);
  NSInteger top = e[0], bottom = e[1], left = e[2], right = e[3];
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    ApxTensor *x = in[0];
    NSInteger dims[kMostRank];
    if (x->rank < 2) return refuse(why, @"A padding layer wants a height and a width");
    memcpy(dims, x->dims, sizeof dims);
    NSInteger h = dims[x->rank - 2], w = dims[x->rank - 1], oh = dims[x->rank - 2] += top + bottom, ow = dims[x->rank - 1] += left + right;
    if (how == 2 && (MAX(top, bottom) >= h || MAX(left, right) >= w)) return refuse(why, @"A padding layer reflects more than there is");
    ApxTensor *y = tensor(x->rank, dims, why);
    for (NSInteger i = 0; y && i < y->count; i++) {
      NSInteger iy = i / ow % oh - top, ix = i % ow - left;
      BOOL inside = iy >= 0 && iy < h && ix >= 0 && ix < w;
      if (how == 2) iy = iy < 0 ? -iy : iy >= h ? 2 * h - 2 - iy : iy, ix = ix < 0 ? -ix : ix >= w ? 2 * w - 2 - ix : ix;
      if (how == 3) iy = MIN(MAX(iy, 0), h - 1), ix = MIN(MAX(ix, 0), w - 1);
      y->v[i] = inside || how != 1 ? x->v[(i / (ow * oh) * h + iy) * w + ix] : value;
    }
    return y ? @[ y ] : nil;
  };
}
static Step upsample(ApxPB p, NSString **wrong) {
  NSInteger by[2];
  int64_t mode = ApxPBInt(p, 5, 0), how = ApxPBInt(p, 6, 0);
  NSData *parts = ApxPBFloats(p, 7);
  float fy = 1, fx = 1;
  if (parts.length == 8) fy = ((const float *)parts.bytes)[0], fx = ((const float *)parts.bytes)[1];
  if (!two(p, 1, 1, by) || by[0] > 1024 || by[1] > 1024 || (parts.length && parts.length != 8) || !(fy > 0 && fy <= 1024 && fx > 0 && fx <= 1024) || mode < 0 || mode > 1 || how < 0 || how > 2)
    return refuse(wrong, @"An upsample layer has sizes that do not go together");
  fy *= (float)by[0], fx *= (float)by[1];
  Sampling s = !mode || !how ? kUpsample : how == 1 ? kStrictEnds : kHalfPixels;
  // A size that is no whole number is cut off; UNDOCUMENTED.
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    ApxTensor *x = in[0], *y = x->rank < 3 ? refuse(why, @"A layer wants an array of at least three dimensions") : resized(x, (NSInteger)((float)x->dims[x->rank - 2] * fy), (NSInteger)((float)x->dims[x->rank - 1] * fx), !mode, s, why);
    return y ? @[ y ] : nil;
  };
}

// ---- A layer ----
#define X ((ApxTensor *)in[0])
#define STEP(expression) ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) { ApxTensor *y = expression; return y ? @[ y ] : nil; }
static Step normalize(uint32_t kind, ApxPB p, NSString **wrong) {
  float epsilon = small(p, kind == 170 ? 1 : kind == 160 ? 10 : 3, kind == 160 ? 1e-5f : 1e-6f);
  if (kind == 160) {
    NSInteger n = sized(p, 1, 0);
    BOOL own = ApxPBInt(p, 5, 0) != 0, single = ApxPBInt(p, 6, 0) != 0;
    if (own && !single) return refuse(wrong, @"This Core ML does not run a batch normalization that computes its mean over the batch");
    NSData *gamma = weights(ApxPBSub(p, 15), n, 1, NO, wrong), *beta = weights(ApxPBSub(p, 16), n, 1, NO, wrong);
    NSData *mean = own ? nil : weights(ApxPBSub(p, 17), n, 1, NO, wrong), *variance = own ? nil : weights(ApxPBSub(p, 18), n, 1, NO, wrong);
    if (!gamma || !beta || (!own && (!mean || !variance))) return nil;
    return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
      NSInteger b, c, plane;
      if (!planes(X, &b, &c, &plane, why)) return nil;
      if (c != n) return refuse(why, @"A batch normalization was given another number of channels than it takes");
      ApxTensor *y = like(X, why);
      for (NSInteger i = 0; y && i < b * c; i++) {
        const float *from = X->v + i * plane;
        double sum = 0, square = 0;
        if (own) for (NSInteger k = 0; k < plane; k++) sum += from[k];
        float m = own ? (float)(sum / plane) : ((const float *)mean.bytes)[i % c];
        if (own) for (NSInteger k = 0; k < plane; k++) square += (from[k] - m) * (from[k] - m);
        float s = ((const float *)gamma.bytes)[i % c] / sqrtf((own ? (float)(square / plane) : ((const float *)variance.bytes)[i % c]) + epsilon);
        for (NSInteger k = 0; k < plane; k++) y->v[i * plane + k] = (from[k] - m) * s + ((const float *)beta.bytes)[i % c];
      }
      return y ? @[ y ] : nil;
    };
  }
  BOOL across = kind == 170 || ApxPBInt(p, 1, 0), spread = kind == 170 || ApxPBInt(p, 2, 0);
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {  // 165 and 170
    NSInteger b, c, plane;
    if (!planes(X, &b, &c, &plane, why)) return nil;
    ApxTensor *y = like(X, why);
    NSInteger n = across ? c * plane : plane;
    for (NSInteger i = 0; y && i < X->count / n; i++) {
      const float *from = X->v + i * n;
      double sum = 0, square = 0;
      if (kind == 165) for (NSInteger k = 0; k < n; k++) sum += from[k];
      float m = (float)(sum / n);
      for (NSInteger k = 0; k < n; k++) square += (from[k] - m) * (from[k] - m);
      float s = spread ? 1 / sqrtf((float)(kind == 165 ? square / n : square) + epsilon) : 1;
      for (NSInteger k = 0; k < n; k++) y->v[i * n + k] = (from[k] - m) * s;
    }
    return y ? @[ y ] : nil;
  };
}
static unsigned axesOf(NSArray<NSNumber *> *axes, int rank, BOOL all, BOOL *ok) {
  unsigned mask = all ? (1u << rank) - 1 : 0;
  *ok = YES;
  for (NSNumber *a in all ? @[] : axes) {
    int i = axisOf(a.longLongValue, rank);
    if (i < 0) *ok = NO;
    else mask |= 1u << i;
  }
  return mask;
}
static ApxTensor *constant(ApxPB shape, uint32_t field, ApxPB data, int least, NSString **wrong) {
  NSArray<NSNumber *> *d = ApxPBNumbers(shape, field);
  NSInteger dims[kMostRank];
  if (d.count == 1 && least >= 3) d = @[ d[0], @1, @1 ];  // [C] goes with the channels, not with the width
  int before = MAX(0, least - (int)d.count);
  if (d.count > kMostRank || (int)d.count + before > kMostRank) return refuse(wrong, @"An array of the network has too many dimensions");
  for (int i = 0; i < before; i++) dims[i] = 1;
  for (NSUInteger i = 0; i < d.count; i++) dims[(NSUInteger)before + i] = d[i].integerValue;
  ApxTensor *t = tensor((int)d.count + before, dims, wrong);
  NSData *w = t ? weights(data, t->count, 1, NO, wrong) : nil;
  if (w) memcpy(t->v, w.bytes, w.length);
  return w ? t : nil;
}
// ---- The way back, for layers that have no weights to learn ----
static ApxTensor *shrunk(ApxTensor *slope, ApxTensor *x, NSString **why) {  // of an input that was stretched to the size of the others
  unsigned axes = 0;
  if (slope->rank != x->rank) return slope->count == x->count ? shaped(slope, x->rank, x->dims, why) : refuse(why, @"A network does not learn through arrays of another number of dimensions");
  for (int i = 0; i < x->rank; i++) if (x->dims[i] != slope->dims[i]) axes |= 1u << i;
  return axes ? reduced(slope, axes, kSum, YES, 0, why) : slope;
}
static Back backwards(uint32_t kind, ApxPB p, NSUInteger ins) {
#define BACK ^NSArray *(NSArray *in, ApxTensor *out, ApxTensor *slope, NSString **why)
  switch (kind) {
    case 130: {
      One f = slopeOf(p);
      return f ? BACK {
        ApxTensor *dx = each(X, f, why);
        for (NSInteger i = 0; dx && i < dx->count; i++) dx->v[i] *= slope->v[i];
        return dx ? @[ dx ] : nil;
      } : nil;
    }
    case 160: {
      NSData *gamma = ApxPBFloats(ApxPBSub(p, 15), 1), *variance = ApxPBFloats(ApxPBSub(p, 18), 1);
      float epsilon = small(p, 10, 1e-5f);
      NSInteger n = sized(p, 1, 0);
      if (ApxPBInt(p, 5, 0) || ApxPBInt(p, 6, 0) || !n || (NSInteger)gamma.length / 4 != n || (NSInteger)variance.length / 4 != n) return nil;
      return BACK {
        ApxTensor *dx = like(X, why);
        NSInteger plane = X->dims[X->rank - 1] * X->dims[X->rank - 2];
        for (NSInteger i = 0; dx && i < dx->count; i++) dx->v[i] = slope->v[i] * ((const float *)gamma.bytes)[i / plane % n] / sqrtf(((const float *)variance.bytes)[i / plane % n] + epsilon);
        return dx ? @[ dx ] : nil;
      };
    }
    case 175: return BACK {
      ApxTensor *dx = like(X, why);
      int at = axisOf(-3, X->rank);
      NSInteger n = X->dims[at], inner = product(X->dims, at + 1, X->rank);
      for (NSInteger i = 0; dx && i < X->count / n; i++) {
        NSInteger from = i / inner * n * inner + i % inner;
        double all = 0;
        for (NSInteger k = 0; k < n; k++) all += out->v[from + k * inner] * slope->v[from + k * inner];
        for (NSInteger k = 0; k < n; k++) dx->v[from + k * inner] = out->v[from + k * inner] * (float)(slope->v[from + k * inner] - all);
      }
      return dx ? @[ dx ] : nil;
    };
    case 300: case 301: if (ApxPBInt(p, kind == 300 ? 2 : 1, 0)) return nil;  // the channels last: the order changes
    case 600: case 1120: case 1125: case 1130: case 1140: case 1150: return BACK {
      ApxTensor *dx = shaped(slope, X->rank, X->dims, why);
      return dx ? @[ dx ] : nil;
    };
    case 230: case 880: return BACK {
      NSMutableArray *all = [NSMutableArray array];
      for (ApxTensor *x in in) {
        ApxTensor *dx = shrunk(slope, x, why);
        if (!dx) return nil;
        [all addObject:dx];
      }
      return all;
    };
    case 320: {
      int64_t axis = ApxPBInt(p, 100, 0) ? -5 : -3;
      return BACK {
        NSMutableArray *sizes = [NSMutableArray array];
        int at = axisOf(axis, slope->rank);
        for (ApxTensor *x in in) [sizes addObject:@(x->dims[at])];
        return split(slope, axis, in.count, sizes, why);
      };
    }
  }
  return nil;
}

// ---- Layers that programs have an operation for ----
// The inputs by the operation's names, and the fields that are its parameters: i a whole number, f a real one, b a flag, n its opposite, l a list, a the places
// of the flags that are set, m a ScatterMode, c whether the numbers are logits; s0 is the shape of the first input.
static const struct { uint32_t kind; const char *op, *in, *more; } kSame[] = {
  {635, "range_1d", "", "end=f1 start=f2 step=f3"},
  {640, "range_1d", "end start step", "start=f2 step=f3"},
  {920, "tile", "x reps", "reps=l1"},
  {935, "scatter", "data indices updates", "axis=i1 mode=m2"},
  {940, "gather_nd", "x indices", ""},
  {945, "scatter_nd", "data indices updates", "mode=m1"},
  {952, "gather_along_axis", "x indices", "axis=i1"},
  {954, "scatter_along_axis", "data indices updates", "axis=i1 mode=m2"},
  {960, "reverse", "x", "axes=a1"},
  {965, "reverse_sequence", "x lengths", "batch_axis=i1 seq_axis=i2"},
  {1000, "slice_by_index", "x begin end stride begin_mask end_mask squeeze_mask", "end=l3 stride=l5 begin_mask=l2 end_mask=l4 squeeze_mask=l6"},
  {1005, "sliding_windows", "x", "axis=i1 size=i2 stride=i3"},
  {1015, "topk", "x k", "axis=i1 k=i2 ascending=b3"},
  {1065, "shape", "x", ""},
  {1080, "fill_like", "ref_tensor", "value=f1"},
  {1085, "fill", "", "value=f1 shape=l2"},
  {1090, "fill", "shape", "value=f1"},
  {1145, "reshape", "x shape", ""},
  {1170, "random_normal", "", "seed=i1 mean=f2 stddev=f3 shape=s0"},
  {1175, "random_normal", "", "seed=i1 mean=f2 stddev=f3 shape=l4"},
  {1180, "random_normal", "shape", "seed=i1 mean=f2 stddev=f3"},
  {1190, "random_uniform", "", "seed=i1 low=f2 high=f3 shape=s0"},
  {1195, "random_uniform", "", "seed=i1 low=f2 high=f3 shape=l4"},
  {1200, "random_uniform", "shape", "seed=i1 low=f2 high=f3"},
  {1210, "random_bernoulli", "", "seed=i1 prob=f2 shape=s0"},
  {1215, "random_bernoulli", "", "seed=i1 prob=f2 shape=l3"},
  {1220, "random_bernoulli", "shape", "seed=i1 prob=f2"},
  {1230, "random_categorical", "x", "seed=i1 size=i2 mode=c3"},
  {1313, "non_zero", "x", ""},
  {1315, "band_part", "x", "lower=i1 upper=i2"},
  {1330, "select", "cond a b", ""},
  {1400, "non_maximum_suppression", "boxes scores iou_threshold score_threshold max_boxes", "iou_threshold=f1 score_threshold=f2 max_boxes=i3 per_class_suppression=b4"},
  {1450, "one_hot", "indices one_hot_vector_size", "one_hot_vector_size=i1 axis=i2 on_value=f3 off_value=f4"},
  {1455, "cumsum", "x axis", "axis=i1 exclusive=b2 reverse=b3"},
  {1460, "clamped_relu", "x", "alpha=f1 beta=f2"},
  {1461, "argsort", "x", "axis=i1 ascending=n2"},
};
static id listed(NSArray<NSNumber *> *all) {  // an array, or an empty list: there are no arrays of nothing
  ApxTensor *t = all.count ? tensor(1, (NSInteger[]){(NSInteger)all.count}, NULL) : nil;
  for (NSUInteger i = 0; t && i < all.count; i++) t->v[i] = all[i].floatValue;
  return t ?: (id) @[];
}
static NSArray *asked(NSString *name, NSDictionary *in, NSUInteger outs, NSMutableData *dice, NSString **why) {
  NSArray<NSString *> *needs;
  ApxOperation run = ApxMLOperation(name, &needs);
  for (NSString *n in needs) if (![in[n] isKindOfClass:ApxTensor.class]) return refuse(why, @"A layer has fewer inputs than it takes");
  ApxMLCall *c = [ApxMLCall new];
  c->in = in, c->outs = outs, c->why = why, c->dice = dice.mutableBytes;
  id made = run(c);
  NSArray *all = !made || [made isKindOfClass:NSArray.class] ? made : @[ made ];
  for (ApxTensor *t in all) if (!t->rank) t->rank = 1, t->dims[0] = 1;  // a blob has a dimension
  return some(all, outs, why);
}
static NSString *whole3(NSMutableDictionary *in, ApxPB p, const uint32_t *f, uint32_t padding, uint32_t edges, NSString *size) {  // the window of a layer in three dimensions
  NSMutableArray *kernel = [NSMutableArray array], *stride = [NSMutableArray array], *apart = [NSMutableArray array], *pad = [NSMutableArray array];
  for (uint32_t i = 0; i < 3; i++) {
    [kernel addObject:@(sized(p, f[0] + i, 0) ?: 3)], [stride addObject:@(sized(p, f[1] + i, 0) ?: 1)];
    if (f[2]) [apart addObject:@(sized(p, f[2] + i, 0) ?: 1)];
  }
  for (uint32_t i = 0; i < 6; i++) [pad addObject:@(sized(p, edges + i, 0))];
  int64_t how = ApxPBInt(p, padding, 0);
  if (size) in[size] = listed(kernel);
  in[@"strides"] = listed(stride), in[@"pad"] = listed(pad), in[@"pad_type"] = how == 1 ? @"valid" : how == 2 ? @"same" : @"custom";
  if (f[2]) in[@"dilations"] = listed(apart);
  return how < 0 || how > 2 ? @"A layer in three dimensions is padded in no known way" : nil;
}
static Step operation(uint32_t kind, ApxPB p, NSUInteger ins, NSString **wrong) {
  NSMutableData *dice = [NSMutableData dataWithLength:8];
  NSMutableDictionary *fixed = [NSMutableDictionary dictionary];
  int64_t axis = ApxPBInt(p, 1, 0);
  switch (kind) {
    case 1100: case 1105: case 1110: case 1135: {  // the shape is that of the second input, a parameter, or the numbers of the second input
      NSArray<NSNumber *> *list = ApxPBNumbers(p, 1);
      if (ins != (kind == 1105 ? 1 : 2)) return refuse(wrong, @"A layer has fewer inputs than it takes");
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *x = in[0], *to = kind == 1105 ? nil : in[1];
        NSInteger dims[kMostRank], rank = kind == 1105 ? (NSInteger)list.count : kind == 1110 ? to->count : to->rank;
        if (rank > kMostRank || rank < 1 || (kind != 1135 && rank < x->rank)) return refuse(why, @"An array cannot have this shape");
        for (NSInteger i = 0; i < rank; i++) dims[i] = kind == 1105 ? list[(NSUInteger)i].integerValue : kind == 1110 ? (fabsf(to->v[i]) < 1e9f ? (NSInteger)to->v[i] : 0) : to->dims[i];
        ApxTensor *y = (kind == 1135 ? shaped : stretched)(x, (int)rank, dims, why);
        return y ? @[ y ] : nil;
      };
    }
    case 1155: {
      float value = (float)ApxPBReal(p, 1, 0);
      NSArray<NSNumber *> *list = ApxPBNumbers(p, 2);
      BOOL full = ApxPBInt(p, 3, 0) != 0;
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *x = in[0], *own = in.count > 1 ? in[1] : listed(list), *pad;
        if (![own isKindOfClass:ApxTensor.class] || own->count != 2 * x->rank || !(pad = shaped(own, own->rank, own->dims, why))) return refuse(why, @"A padding layer has not two sizes for each dimension");
        for (int i = 0; full && i < x->rank; i++) {  // they are the sizes that the dimensions are to have
          float more = fmaxf(pad->v[2 * i] + pad->v[2 * i + 1] - (float)x->dims[i], 0);
          BOOL before = pad->v[2 * i] > 0;
          pad->v[2 * i] = before ? more : 0, pad->v[2 * i + 1] = before ? 0 : more;
        }
        return asked(@"pad", @{@"x" : x, @"pad" : pad, @"constant_val" : listed(@[ @(value) ])}, outs, nil, why);
      };
    }
    case 1320: case 1325: return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {  // what is above, or below, a diagonal becomes 0
      ApxTensor *x = in[0], *y = x->rank > 1 ? like(x, why) : refuse(why, @"A layer wants a matrix");
      for (NSInteger i = 0; y && i < x->count; i++) {
        NSInteger off = i % x->dims[x->rank - 1] - i / x->dims[x->rank - 1] % x->dims[x->rank - 2];
        y->v[i] = (kind == 1320 ? off <= axis : off >= axis) ? x->v[i] : 0;
      }
      return y ? @[ y ] : nil;
    };
    case 1470: {
      int64_t size = ApxPBInt(p, 2, 0), along = ApxPBInt(p, 3, 0);
      if (ins != 2) return refuse(wrong, @"A layer has fewer inputs than it takes");
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *x = in[0], *begin = in[1];
        int at = axisOf(along, x->rank);
        float from = at < 0 ? 0 : begin->v[0] < 0 ? begin->v[0] + (float)x->dims[at] : begin->v[0];
        if (at < 0 || !(from >= 0 && from < (float)x->dims[at]) || size < 1 || size > x->dims[at]) return refuse(why, @"A slice layer has no such dimension");
        ApxTensor *y = cut(x, at, (NSInteger)from, 1, (NSInteger)size, why);
        return y ? @[ y ] : nil;
      };
    }
    case 1465: {
      NSString *bad = whole3(fixed, p, (const uint32_t[]){2, 5, 0}, 15, 8, @"kernel_sizes");
      if (bad || axis < 0 || axis > 1) return refuse(wrong, bad ?: @"A pooling layer is of no known kind");
      fixed[@"exclude_padding_from_average"] = listed(@[ @(ApxPBInt(p, 14, 0) != 0) ]);
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        NSMutableDictionary *all = [fixed mutableCopy];
        all[@"x"] = in[0];
        return asked(axis ? @"avg_pool" : @"max_pool", all, outs, nil, why);
      };
    }
    case 1466: return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
      ApxTensor *x = in[0], *y = x->rank < 4 ? refuse(why, @"A pooling layer wants a depth, a height and a width") : reduced(x, 7u << (x->rank - 3), axis ? kMean : kMax, YES, 0, why);
      return y ? @[ y ] : nil;
    };
    case 1471: {
      NSInteger dims[] = {sized(p, 1, 0), sized(p, 2, 0), sized(p, 20, 0) ?: 3, sized(p, 21, 0) ?: 3, sized(p, 22, 0) ?: 3}, groups = sized(p, 10, 0) ?: 1;
      BOOL turn = ApxPBInt(p, 86, 0) != 0;
      if (!dims[0] || !dims[1] || dims[1] % groups || dims[0] % groups || whole3(fixed, p, (const uint32_t[]){20, 31, 40}, 70, 80, nil)) return refuse(wrong, @"A convolution has sizes that do not go together");
      if (turn) {
        apx_gap("CoreML: the weights of a transposed convolution in three dimensions are taken to lie as in two: the order is not documented");
        NSArray<NSNumber *> *size = ApxPBNumbers(p, 87);
        NSInteger outC = dims[0];
        dims[0] = dims[1], dims[1] = outC / groups;
        if (size.count == 3) fixed[@"output_shape"] = listed(@[ @1, @(outC), size[0], size[1], size[2] ]);
        [fixed removeObjectForKey:@"dilations"];
      } else dims[1] /= groups;
      ApxTensor *w = tensor(5, dims, wrong), *b = ApxPBInt(p, 50, 0) ? tensor(1, (NSInteger[]){sized(p, 1, 0)}, wrong) : nil;
      NSData *numbers = w ? weights(ApxPBSub(p, 60), w->count, dims[0], NO, wrong) : nil, *bias = b ? weights(ApxPBSub(p, 61), b->count, 1, NO, wrong) : nil;
      if (!numbers || (ApxPBInt(p, 50, 0) && !bias)) return nil;
      memcpy(w->v, numbers.bytes, numbers.length);
      if (b) memcpy(b->v, bias.bytes, bias.length), fixed[@"bias"] = b;
      fixed[@"weight"] = w, fixed[@"groups"] = listed(@[ @(groups) ]);
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        NSMutableDictionary *all = [fixed mutableCopy];
        all[@"x"] = in[0];
        return asked(turn ? @"conv_transpose" : @"conv", all, outs, nil, why);
      };
    }
  }
  for (size_t row = 0; row < sizeof kSame / sizeof *kSame; row++) {
    if (kSame[row].kind != kind) continue;
    NSArray<NSString *> *names = *kSame[row].in ? [@(kSame[row].in) componentsSeparatedByString:@" "] : @[];
    NSString *name = @(kSame[row].op);
    BOOL shape = NO;
    for (NSString *one in *kSame[row].more ? [@(kSame[row].more) componentsSeparatedByString:@" "] : @[]) {
      NSArray<NSString *> *parts = [one componentsSeparatedByString:@"="];
      uint32_t field = (uint32_t)[parts[1] substringFromIndex:1].intValue;
      NSArray<NSNumber *> *list = ApxPBNumbers(p, field);
      int64_t n = ApxPBInt(p, field, 0);
      NSMutableArray *set = [NSMutableArray array];
      id v = nil;
      switch ([parts[1] characterAtIndex:0]) {
        case 'i': v = listed(@[ @(n) ]); break;
        case 'f': v = listed(@[ @(ApxPBReal(p, field, 0)) ]); break;
        case 'b': v = listed(@[ @(n != 0) ]); break;
        case 'n': v = listed(@[ @(n == 0) ]); break;
        case 'l': v = list.count ? listed(list) : nil; break;
        case 'm': v = n >= 0 && n < 7 ? @[ @"update", @"add", @"sub", @"mul", @"div", @"max", @"min" ][(NSUInteger)n] : @"?"; break;
        case 'c': v = n ? @"logits" : @"probs"; break;
        case 's': shape = YES; break;
        case 'a':
          for (NSUInteger i = 0; i < list.count; i++) if (list[i].boolValue) [set addObject:@(i)];
          v = listed(set);
      }
      if (v) fixed[parts[0]] = v;
    }
    if (kind == 1400) fixed[@" one"] = @1;  // the best box stays, however unsure it is
    float warm = kind == 1230 ? small(p, 5, 1) : 1;
    if (warm != 1) return apx_gap("CoreML: a layer that draws with a temperature"), refuse(wrong, @"This Core ML does not draw with a temperature");
    if (ins > names.count + shape || (shape && !ins)) return refuse(wrong, @"A layer has other inputs than it takes");
    return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
      NSMutableDictionary *all = [fixed mutableCopy];
      if (shape) all[@"shape"] = asked(@"shape", @{@"x" : in[0]}, 1, nil, why)[0];
      else for (NSUInteger i = 0; i < in.count; i++) all[names[i]] = in[i];
      return asked(name, all, outs, dice, why);
    };
  }
  apx_gap([NSString stringWithFormat:@"CoreML: a network's layer of kind %u does not run", kind].UTF8String);
  return refuse(wrong, [NSString stringWithFormat:@"This Core ML does not run layers of the kind %u", kind]);
}
// A layer that the app has a class for (MLCustomLayer), on the processor.
static Step ownLayer(ApxPB p, ApxMLAbout *about, NSString **wrong) {
  Class c = ApxMLOwnClass(p, @protocol(MLCustomLayer), about, MLModelErrorCustomLayer, wrong);
  if (!c) return nil;
  if (about->checking) return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) { return nil; };
  NSMutableArray<NSData *> *all = [NSMutableArray array];
  for (ApxPB fields = p, *at = &fields; at; at = NULL)
    for (ApxPBField f; ApxPBNext(at, &f);) {
      if (f.field != 20 || f.wire != 2) continue;
      NSData *floats = ApxPBFloats(f.bytes, 1);
      ApxPB raw;
      if (!floats.length && (ApxPBHas(f.bytes, 2, &raw) || ApxPBHas(f.bytes, 30, &raw) || ApxPBHas(f.bytes, 31, &raw))) floats = [NSData dataWithBytes:raw.at length:(NSUInteger)(raw.end - raw.at)];
      [all addObject:floats ?: NSData.data];
    }
  NSError *e;
  id<MLCustomLayer> own = [[c alloc] initWithParameterDictionary:ApxMLOwnParameters(p, 30) error:&e];
  if (!own || ![own setWeightData:all error:&e]) {
    about->code = MLModelErrorCustomLayer;
    return refuse(wrong, e.localizedDescription ?: @"The app's own layer cannot be made");
  }
  return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
    NSMutableArray *shapes = [NSMutableArray array], *given = [NSMutableArray array], *room = [NSMutableArray array], *made = [NSMutableArray array];
    NSError *problem;
    for (ApxTensor *t in in) {
      NSMutableArray *shape = [NSMutableArray array];
      for (int i = 0; i < t->rank; i++) [shape addObject:@(t->dims[i])];
      MLMultiArray *a = [[MLMultiArray alloc] initWithShape:shape dataType:MLMultiArrayDataTypeFloat32 error:&problem];
      if (!a) return refuse(why, problem.localizedDescription);
      memcpy(a.dataPointer, t->v, (size_t)t->count * sizeof(float));
      [shapes addObject:shape], [given addObject:a];
    }
    NSArray<NSArray<NSNumber *> *> *to = [own outputShapesForInputShapes:shapes error:&problem];
    if (!to || to.count != outs) return refuse(why, problem.localizedDescription ?: @"The app's own layer has not a shape for each output");
    for (NSArray<NSNumber *> *shape in to) {
      NSInteger dims[kMostRank];
      for (NSUInteger i = 0; i < MIN(shape.count, (NSUInteger)kMostRank); i++) dims[i] = shape[i].integerValue;
      ApxTensor *t = shape.count && shape.count <= kMostRank ? tensor((int)shape.count, dims, why) : refuse(why, @"The app's own layer makes an array of too many dimensions");
      MLMultiArray *a = t ? [[MLMultiArray alloc] initWithShape:shape dataType:MLMultiArrayDataTypeFloat32 error:&problem] : nil;
      if (!a) return refuse(why, problem.localizedDescription);
      [made addObject:t], [room addObject:a];
    }
    if (![own evaluateOnCPUWithInputs:given outputs:room error:&problem]) return refuse(why, problem.localizedDescription ?: @"The app's own layer does not run");
    for (NSUInteger i = 0; i < room.count; i++) memcpy(((ApxTensor *)made[i])->v, [room[i] dataPointer], (size_t)((ApxTensor *)made[i])->count * sizeof(float));
    return made;
  };
}

static Step layer(uint32_t kind, ApxPB p, NSUInteger ins, NSUInteger outs, ApxTaught *t, NSString **wrong) {
  if (t) t->back = backwards(kind, p, ins);
  One f = unary(kind, p);
  if (f) return STEP(each(X, f, why));
  Two g = binary(kind);
  if (g) {
    float alpha = (float)ApxPBReal(p, kind == 230 || kind == 231 || kind == 815 || kind == 820 ? 1 : 2, 0);
    if (ins == 1 && (kind == 230 || kind == 231 || (kind >= 815 && kind <= 832))) return STEP(each(X, ^float(float x) { return g(x, alpha); }, why));
    if (ins < 2) return refuse(wrong, @"A layer that puts arrays together has one");
    return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
      ApxTensor *y = X;
      for (NSUInteger i = 1; y && i < in.count; i++) y = combined(y, in[i], g, why);
      if (y && kind == 240) for (NSInteger i = 0; i < y->count; i++) y->v[i] /= (float)in.count;
      return y ? @[ y ] : nil;
    };
  }
  int64_t axis = ApxPBInt(p, 1, 0);
  NSArray<NSNumber *> *list = ApxPBNumbers(p, 1);
  switch (kind) {
    case 100: return convolution(p, t, ins > 1, wrong);
    case 120: return pooling(p, t, wrong);
    case 130: {
      NSData *a = nil, *b = nil;
      One act = activation(p, &a, &b, wrong);
      if (act) return STEP(each(X, act, why));
      if (!a) return nil;
      NSInteger an = (NSInteger)a.length / 4, bn = (NSInteger)b.length / 4;
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        NSInteger n, c, plane;
        if (!planes(X, &n, &c, &plane, why)) return nil;
        if ((an != 1 && an != c) || (b && bn != 1 && bn != c)) return refuse(why, @"An activation has not a parameter for each channel");
        ApxTensor *y = like(X, why);
        for (NSInteger i = 0; y && i < y->count; i++) {
          NSInteger at = i / plane % c;
          float x = X->v[i], alpha = ((const float *)a.bytes)[an == 1 ? 0 : at], beta = b ? ((const float *)b.bytes)[bn == 1 ? 0 : at] : 0;
          y->v[i] = b ? alpha * (beta * x > 20 ? beta * x : log1pf(expf(beta * x))) : x >= 0 ? x : alpha * x;
        }
        return y ? @[ y ] : nil;
      };
    }
    case 140: return inner(p, t, wrong);
    case 150: return embedding(p, NO, wrong);
    case 1040: return embedding(p, YES, wrong);
    case 160: case 165: case 170: return normalize(kind, p, wrong);
    case 175:
    case 950: return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
      int at = axisOf(kind == 175 ? -3 : axis, X->rank);
      ApxTensor *y = at < 0 ? refuse(why, @"A softmax has no such dimension") : shaped(X, X->rank, X->dims, why);
      if (y) soften(y, at);
      return y ? @[ y ] : nil;
    };
    case 180: {
      float alpha = (float)ApxPBReal(p, 1, 0), beta = (float)ApxPBReal(p, 2, 0), k = small(p, 4, 1);
      NSInteger size = MAX(sized(p, 3, 1), 1);
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        NSInteger b, c, plane;
        if (!planes(X, &b, &c, &plane, why)) return nil;
        ApxTensor *y = like(X, why);
        for (NSInteger i = 0; y && i < y->count; i++) {
          NSInteger at = i / plane % c;
          float sum = 0;
          for (NSInteger j = MAX(at - size / 2, 0); j <= MIN(at + size / 2, c - 1); j++) sum += X->v[i + (j - at) * plane] * X->v[i + (j - at) * plane];
          y->v[i] = X->v[i] / powf(k + alpha / (float)size * sum, beta);
        }
        return y ? @[ y ] : nil;
      };
    }
    case 190: {
      NSInteger e[4], at[2] = {0};
      NSData *offset = ApxPBInts(p, 5);
      if (!edges(ApxPBSub(p, 1), e)) return refuse(wrong, @"A crop layer has sizes that do not go together");
      if (offset.length == 16) for (int i = 0; i < 2; i++) at[i] = (NSInteger)MIN(MAX(((const int64_t *)offset.bytes)[i], 0), 1 << 26);
      NSInteger top = e[0], bottom = e[1], left = e[2], right = e[3], y0 = at[0], x0 = at[1];
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        int r = X->rank;
        ApxTensor *model = in.count > 1 ? in[1] : nil;
        if (r < 3 || (model && model->rank != r)) return refuse(why, @"A crop layer wants arrays of the same number of dimensions");
        NSInteger h = X->dims[r - 2], w = X->dims[r - 1];
        ApxTensor *y = cut(X, r - 2, model ? y0 : top, 1, model ? model->dims[r - 2] : h - top - bottom, why);
        y = y ? cut(y, r - 1, model ? x0 : left, 1, model ? model->dims[r - 1] : w - left - right, why) : nil;
        return y ? @[ y ] : nil;
      };
    }
    case 200: return padding(p, wrong);
    case 210: return upsample(p, wrong);
    case 211: {
      NSInteger to[2];
      int64_t how = ApxPBInt(ApxPBSub(p, 2), 1, 0);
      if (!two(p, 1, 1, to) || how < 0 || how > kRoi) return refuse(wrong, @"A layer that resizes has sizes that do not go together");
      NSInteger h = to[0], w = to[1];
      return STEP(resized(X, h, w, NO, (Sampling)how, why));
    }
    case 212: {
      NSInteger to[2];
      int64_t how = ApxPBInt(ApxPBSub(p, 3), 1, 0), order = ApxPBInt(ApxPBSub(p, 4), 1, 0);
      BOOL normal = ApxPBInt(p, 2, 0) != 0;
      float scale = small(p, 5, 1);
      if (ins != 2 || !two(p, 1, 1, to) || how < 0 || how > kRoi) return refuse(wrong, @"A layer that crops and resizes has sizes that do not go together");
      NSInteger h = to[0], w = to[1];
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *boxes = in[1];
        if (X->rank != 5 || X->dims[0] != 1 || boxes->rank != 5 || boxes->dims[1] * boxes->dims[3] * boxes->dims[4] != 1) return refuse(why, @"A layer that crops wants an array [1, batch, C, H, W] and boxes [N, 1, 4 or 5, 1, 1]");
        ApxTensor *y = cropped(X, boxes, h, w, normal, scale, order, (Sampling)how, NAN, why);
        return y ? @[ y ] : nil;
      };
    }
    case 345: {
      static const Blocks how[] = {kSpaceToDepth, kDepthToSpace, kPixelShuffle};
      NSInteger size = sized(p, 2, 0);
      if (axis < 0 || axis > 2 || size < 2) return refuse(wrong, @"A layer that reorganizes is of no known kind");
      Blocks b = how[axis];
      return STEP(blocks(X, size, b, why));
    }
    case 245:
    case 250: {
      BOOL scales = kind == 245;
      ApxTensor *a = constant(p, 1, ApxPBSub(p, 2), 3, wrong), *b = a && scales && ApxPBInt(p, 3, 0) ? constant(p, 4, ApxPBSub(p, 5), 3, wrong) : nil;
      if (!a || (scales && ApxPBInt(p, 3, 0) && !b)) return nil;
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *y = combined(X, a, scales ? times : plus, why);
        if (y && b) y = combined(y, b, plus, why);
        return y ? @[ y ] : nil;
      };
    }
    case 270: {
      BOOL cosine = ApxPBInt(p, 1, 0) != 0;
      if (ins != 2) return refuse(wrong, @"A dot product takes two arrays");
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *a = X, *b = in[1];
        if (a->rank < 3) return refuse(why, @"A layer wants an array of at least three dimensions");
        unsigned c = 1u << (a->rank - 3);
        ApxTensor *all = combined(a, b, times, why), *y = all ? reduced(all, c, kSum, YES, 0, why) : nil;
        if (y && cosine) {
          ApxTensor *x1 = reduced(a, c, kL2, YES, 0, why), *x2 = reduced(b, c, kL2, YES, 0, why), *both = x1 && x2 ? combined(x1, x2, times, why) : nil;
          y = both ? combined(y, both, over, why) : nil;
        }
        return y ? @[ y ] : nil;
      };
    }
    case 280: {
      int64_t mode = ApxPBInt(p, 1, 0), which = ApxPBInt(p, 3, 0);
      double epsilon = small(p, 2, 1e-6f);
      if (mode < 0 || mode > 9 || which < 0 || which > 4 || (mode == 9 && which < 2)) return refuse(wrong, @"A reduce layer is of no known kind");
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        static const unsigned masks[] = {7, 3, 4, 2, 1};  // of W, H and C, from the last dimension
        unsigned axes = 0;
        for (int i = 0; i < 3; i++) if (masks[which] >> i & 1) {
          if (i >= X->rank) return refuse(why, @"A reduce layer was given an array of too few dimensions");
          axes |= 1u << (X->rank - 1 - i);
        }
        ApxTensor *y = reduced(X, axes, (Reduce)mode, YES, epsilon, why);
        return y ? @[ y ] : nil;
      };
    }
    case 1250: case 1255: case 1260: case 1265: case 1270: case 1275: case 1280: case 1285: case 1290: case 1295: {
      static const Reduce how[] = {kL1, kL2, kMax, kMin, kSum, kProduct, kMean, kLogSum, kSumSquare, kLogSumExp};
      Reduce r = how[(kind - 1250) / 5];
      BOOL keep = ApxPBInt(p, 2, 0) != 0, all = ApxPBInt(p, 3, 0) != 0;
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        BOOL ok;
        unsigned axes = axesOf(list, X->rank, all, &ok);
        ApxTensor *y = ok ? reduced(X, axes, r, keep, 0, why) : refuse(why, @"A reduce layer has no such dimension");
        return y ? @[ y ] : nil;
      };
    }
    case 1020:
    case 1025: {
      BOOL gone = ApxPBInt(p, 2, 0) != 0;
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        int at = axisOf(axis, X->rank);
        ApxTensor *y = at < 0 ? refuse(why, @"There is no such dimension") : reduced(X, 1u << at, kind == 1025 ? kArgMax : kArgMin, !gone, 0, why);
        return y ? @[ y ] : nil;
      };
    }
    case 290:
    case 1070: {
      ApxTensor *t = constant(p, 1, ApxPBSub(p, 2), kind == 290 ? 5 : 0, wrong);
      return t ? ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) { return @[ t ]; } : nil;
    }
    case 300: {
      BOOL lastFirst = ApxPBInt(p, 2, 0) == 1;
      if (list.count != 3 && list.count != 4) return refuse(wrong, @"A reshape layer wants three or four sizes");

      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *x = X;
        if (x->rank < 3) return refuse(why, @"A layer wants an array of at least three dimensions");
        NSMutableArray *to = [list mutableCopy];
        if (list.count == 3) [to insertObject:@(product(x->dims, 0, x->rank - 3)) atIndex:0];
        [to insertObject:@1 atIndex:1];  // [Seq, 1, C, H, W]
        if (!lastFirst) return (x = reshaped(x, to, NO, why)) ? @[ x ] : nil;
        int64_t order[kMostRank];
        for (int i = 0; i < x->rank; i++) order[i] = i;
        order[x->rank - 3] = -2, order[x->rank - 2] = -1, order[x->rank - 1] = x->rank - 3;
        x = turned(x, order, why);
        x = x ? reshaped(x, @[ to[0], @1, to[3], to[4], to[2] ], NO, why) : nil;
        x = x ? turned(x, (int64_t[]){0, 1, 4, 2, 3}, why) : nil;
        return x ? @[ x ] : nil;
      };
    }
    case 301: return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
      ApxTensor *x = X;
      NSInteger b, c, plane, dims[kMostRank];
      if (!planes(x, &b, &c, &plane, why)) return nil;
      memcpy(dims, x->dims, sizeof dims);
      dims[x->rank - 3] = c * plane, dims[x->rank - 2] = dims[x->rank - 1] = 1;
      if (axis == 1) {
        int64_t order[kMostRank];
        for (int i = 0; i < x->rank; i++) order[i] = i;
        order[x->rank - 3] = -2, order[x->rank - 2] = -1, order[x->rank - 1] = x->rank - 3;
        if (!(x = turned(x, order, why))) return nil;
      }
      return (x = shaped(x, x->rank, dims, why)) ? @[ x ] : nil;
    };
    case 310: {
      if (list.count && list.count != 4) return refuse(wrong, @"A permute layer wants four dimensions");
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        if (X->rank != 5) return refuse(why, @"A permute layer wants an array of five dimensions");
        int64_t order[5] = {0, 1, 2, 3, 4};
        static const int64_t place[] = {0, 2, 3, 4};  // of Seq, C, H and W: the batch stays
        for (NSUInteger i = 0; i < list.count; i++) order[place[i]] = list[i].unsignedLongValue < 4 ? place[list[i].unsignedLongValue] : 1;
        ApxTensor *y = turned(X, order, why);
        return y ? @[ y ] : nil;
      };
    }
    case 320: axis = ApxPBInt(p, 100, 0) ? -5 : -3;  // fall through
    case 980: {
      BOOL inTurn = kind == 980 && ApxPBInt(p, 2, 0) != 0;
      return STEP((inTurn ? mixed : joined)(in, axis, why));
    }
    case 330: return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) { return (int64_t)n == axis ? split(X, -3, n, nil, why) : refuse(why, @"A split layer has another number of outputs"); };
    case 975: {
      NSArray *sizes = ApxPBNumbers(p, 3);
      if (sizes.count && sizes.count != outs) return refuse(wrong, @"A split layer has another number of outputs");
      return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) { return split(X, axis, n, sizes, why); };
    }
    case 340: {
      if (!axis) axis = 1;
      if (axis < 1 || axis > 4096) return refuse(wrong, @"A layer repeats its input no number of times");
      return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
        NSMutableArray *all = [NSMutableArray array];
        for (int64_t i = 0; i < axis; i++) [all addObject:X];
        ApxTensor *y = X->rank == 5 ? joined(all, 0, why) : refuse(why, @"A layer that repeats wants an array of five dimensions");
        return y ? @[ y ] : nil;
      };
    }
    case 350: {
      int64_t from = ApxPBInt(p, 1, 0), to = ApxPBInt(p, 2, 0), step = MIN(MAX(ApxPBInt(p, 3, 1), 1), 1 << 26), which = ApxPBInt(p, 4, 0);
      if (which < 0 || which > 2) return refuse(wrong, @"A slice layer has no such dimension");
      return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
        int at = axisOf(which - 3, X->rank);
        if (at < 0) return refuse(why, @"A slice layer has no such dimension");
        NSInteger size = X->dims[at], a = (NSInteger)(from < 0 ? MAX(from + size, 0) : MIN(from, size)), b = (NSInteger)(to < 0 ? to + size : MIN(to, size));
        ApxTensor *y = cut(X, at, a, (NSInteger)step, b > a ? (b - a + (NSInteger)step - 1) / (NSInteger)step : 0, why);
        return y ? @[ y ] : nil;
      };
    }
    case 995: {
      ApxSliced s = {list, ApxPBNumbers(p, 3), ApxPBNumbers(p, 5), ApxPBNumbers(p, 2), ApxPBNumbers(p, 4), ApxPBNumbers(p, 6)};
      if (!s.squeeze.count) s.squeeze = nil;
      return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
        ApxSlice to;
        if (!slicing(X, s, &to, why)) return nil;
        if (!to.rank) to.dims[0] = to.steps[0] = to.rank = 1;
        ApxTensor *y = taken(X, to.from, to.rank, to.dims, to.steps, why);
        return y ? @[ y ] : nil;
      };
    }
    case 400: case 410: case 420: case 430: return recurrent(kind, p, t, wrong);
    case 925: return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
      int at = axisOf(axis, X->rank + 1);
      NSMutableArray *all = [NSMutableArray array];
      if (at < 0 || X->rank >= kMostRank) return refuse(why, @"Arrays cannot be stacked along this dimension");
      for (ApxTensor *t in in) {
        NSInteger dims[kMostRank];
        if (t->rank != X->rank) return refuse(why, @"Arrays of different shapes cannot be put together");
        for (int i = 0; i <= t->rank; i++) dims[i] = i == at ? 1 : t->dims[i - (i > at)];
        ApxTensor *one = shaped(t, t->rank + 1, dims, why);
        if (!one) return nil;
        [all addObject:one];
      }
      ApxTensor *y = joined(all, at, why);
      return y ? @[ y ] : nil;
    };
    case 930: {
      if (ins != 2) return refuse(wrong, @"A gather layer takes two arrays");
      return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
        ApxTensor *x = X, *at = in[1];
        int along = axisOf(axis, x->rank), rank = x->rank - 1 + at->rank;
        NSInteger dims[kMostRank];
        if (along < 0 || rank > kMostRank) return refuse(why, @"A gather layer has no such dimension");
        memcpy(dims, x->dims, (size_t)along * sizeof *dims);
        memcpy(dims + along, at->dims, (size_t)at->rank * sizeof *dims);
        memcpy(dims + along + at->rank, x->dims + along + 1, (size_t)(x->rank - along - 1) * sizeof *dims);
        ApxTensor *y = tensor(rank, dims, why);
        NSInteger outer = product(x->dims, 0, along), run = product(x->dims, along + 1, x->rank), size = x->dims[along];
        for (NSInteger o = 0; y && o < outer; o++)
          for (NSInteger i = 0; i < at->count; i++) {
            float which = at->v[i] < 0 ? at->v[i] + (float)size : at->v[i];
            if (!(which >= 0 && which < size)) return refuse(why, @"A gather layer was given a place that is none");
            memcpy(y->v + (o * at->count + i) * run, x->v + (o * size + (NSInteger)which) * run, (size_t)run * sizeof(float));
          }
        return y ? @[ y ] : nil;
      };
    }
    case 985: return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
      int64_t order[kMostRank];
      if ((int)list.count != X->rank) return refuse(why, @"A transpose has not a value for each dimension");
      for (NSUInteger i = 0; i < list.count; i++) order[i] = list[i].longLongValue;
      ApxTensor *y = turned(X, order, why);
      return y ? @[ y ] : nil;
    };
    case 1045: return matmul(p, wrong);
    case 1120:
    case 1125: {
      BOOL every = ApxPBInt(p, 2, 0) != 0;
      return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
        int rank = X->rank, to = 0, from = 0, full = rank + (int)list.count;
        NSInteger dims[kMostRank];
        BOOL ok;
        if (kind == 1125) {
          unsigned added = full <= kMostRank ? axesOf(list, full, NO, &ok) : 0;
          if (full > kMostRank || !ok || __builtin_popcount(added) != (int)list.count) return refuse(why, @"An array cannot be widened so");
          for (int i = 0; i < full; i++) dims[to++] = added >> i & 1 ? 1 : X->dims[from++];
        } else {
          unsigned gone = axesOf(list, rank, NO, &ok);
          for (int i = 0; i < rank; i++) {
            if (gone >> i & 1 && !every && X->dims[i] != 1) ok = NO;
            if (every ? X->dims[i] != 1 : !(gone >> i & 1)) dims[to++] = X->dims[i];
          }
          if (!ok && !every) return refuse(why, @"A dimension that is not 1 cannot be taken away");
          if (!to) dims[to++] = 1;
        }
        ApxTensor *y = shaped(X, to, dims, why);
        return y ? @[ y ] : nil;
      };
    }
    case 1130: return ^NSArray *(NSArray *in, NSUInteger n, NSString **why) {
      int at = axis == X->rank ? X->rank : axisOf(axis, X->rank);
      if (at < 0) return refuse(why, @"There is no such dimension");
      ApxTensor *y = shaped(X, 2, (NSInteger[]){product(X->dims, 0, at), product(X->dims, at, X->rank)}, why);
      return y ? @[ y ] : nil;
    };
    case 1140:
    case 1150: return STEP(reshaped(X, list, kind == 1150, why));
    case 1350: {
      NSInteger n = 1;
      for (NSNumber *d in list) if (d.integerValue < 1 || __builtin_mul_overflow(n, d.integerValue, &n)) n = 0;
      NSData *gamma = weights(ApxPBSub(p, 3), n, 1, NO, wrong), *beta = weights(ApxPBSub(p, 4), n, 1, NO, wrong);
      float epsilon = (float)ApxPBReal(p, 2, 0);
      if (!gamma || !beta) return nil;
      return ^NSArray *(NSArray *in, NSUInteger outs, NSString **why) {
        ApxTensor *y = like(X, why);
        for (NSUInteger i = 0; i < list.count; i++) if ((int)list.count > X->rank || X->dims[X->rank - (int)list.count + (int)i] != list[i].integerValue) return refuse(why, @"A layer normalization was given another shape than it takes");
        for (NSInteger o = 0; y && o < X->count / n; o++) {
          const float *x = X->v + o * n;
          double sum = 0, square = 0;
          for (NSInteger i = 0; i < n; i++) sum += x[i];
          double m = sum / n;
          for (NSInteger i = 0; i < n; i++) square += (x[i] - m) * (x[i] - m);
          float s = 1 / sqrtf((float)(square / n) + epsilon);
          for (NSInteger i = 0; i < n; i++) y->v[o * n + i] = ((const float *)gamma.bytes)[i] * (x[i] - (float)m) * s + ((const float *)beta.bytes)[i];
        }
        return y ? @[ y ] : nil;
      };
    }
  }
  return operation(kind, p, ins, wrong);
}

// ---- What goes in and out ----
static ApxTensor *pixels(CVPixelBufferRef b, int64_t space, BOOL four, ApxPB prepare, NSString *name, NSString **why) {
  OSType format = CVPixelBufferGetPixelFormatType(b);
  BOOL grey = space == 10 || space == 40;
  if (grey ? format != kCVPixelFormatType_OneComponent8 && format != kCVPixelFormatType_OneComponent16Half : format != kCVPixelFormatType_32BGRA && format != kCVPixelFormatType_32ARGB) return refuse(why, [NSString stringWithFormat:@"The image %@ has another pixel format than the model takes", name]);
  NSInteger w = (NSInteger)CVPixelBufferGetWidth(b), h = (NSInteger)CVPixelBufferGetHeight(b), c = grey ? 1 : 3;
  ApxTensor *t = tensor(four ? 4 : 5, four ? (NSInteger[]){1, c, h, w} : (NSInteger[]){1, 1, c, h, w}, why);
  if (!t) return nil;
  CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  const uint8_t *base = CVPixelBufferGetBaseAddress(b);
  size_t row = CVPixelBufferGetBytesPerRow(b);
  BOOL alphaFirst = format == kCVPixelFormatType_32ARGB, half = format == kCVPixelFormatType_OneComponent16Half;
  for (NSInteger i = 0; half && i < t->count; i++) t->v[i] = ((const __fp16 *)(const void *)(base + (size_t)(i / w) * row))[i % w];
  for (NSInteger k = 0; k < c && !half; k++) {
    NSInteger red = alphaFirst ? 1 : 2, blue = alphaFirst ? 3 : 0, green = alphaFirst ? 2 : 1, at = grey ? 0 : k == 1 ? green : (k == 0) == (space == 30) ? blue : red;
    for (NSInteger y = 0; y < h; y++) for (NSInteger x = 0; x < w; x++) t->v[(k * h + y) * w + x] = base[(size_t)y * row + (size_t)(x * (grey ? 1 : 4) + at)];
  }
  CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  for (ApxPBField f; ApxPBNext(&prepare, &f);) {  // the preprocessing with this image's name, or with none
    NSString *whose = f.field == 2 ? ApxPBText(f.bytes, 1) : nil;
    if (f.field != 2 || (whose.length && ![whose isEqual:name])) continue;
    ApxPB scaler;
    NSData *mean = ApxPBFloats(ApxPBSub(f.bytes, 11), 1);
    if (ApxPBHas(f.bytes, 10, &scaler)) {
      float s = (float)ApxPBReal(scaler, 10, 1), add[3] = {(float)ApxPBReal(scaler, grey ? 30 : space == 30 ? 20 : 22, 0), (float)ApxPBReal(scaler, 21, 0), (float)ApxPBReal(scaler, space == 30 ? 22 : 20, 0)};
      for (NSInteger i = 0; i < t->count; i++) t->v[i] = t->v[i] * s + add[i / (w * h)];
    } else if ((NSInteger)mean.length / 4 == t->count) for (NSInteger i = 0; i < t->count; i++) t->v[i] -= ((const float *)mean.bytes)[i];
  }
  return t;
}
ApxTensor *entering(MLFeatureDescription *f, MLFeatureValue *v, BOOL exact, BOOL four, ApxPB prepare, NSString **why) {
  if (v.type == MLFeatureTypeImage && (!f.imageConstraint || !v.imageBufferValue)) return refuse(why, [f.name stringByAppendingString:@" is a picture, and the network does not take one there"]);
  if (v.type == MLFeatureTypeImage) return pixels(v.imageBufferValue, f.imageConstraint->_space, four, prepare, f.name, why);
  NSInteger dims[kMostRank] = {1, 1, 1, 1, 1, 1};
  MLMultiArray *a = v.multiArrayValue;
  if (!a) {
    ApxTensor *t = tensor(exact ? 1 : 5, dims, why);
    if (v.type != MLFeatureTypeDouble && v.type != MLFeatureTypeInt64) return refuse(why, @"A network takes arrays, images and numbers");
    if (t) t->v[0] = v.type == MLFeatureTypeDouble ? (float)v.doubleValue : (float)v.int64Value;
    return t;
  }
  NSUInteger n = a.shape.count, usual = f.multiArrayConstraint.shape.count;
  if (n > (exact ? kMostRank : 5)) return refuse(why, @"An array of the network has too many dimensions");
  // [C], [C, H, W], or either with a sequence and a batch before.
  NSUInteger from = exact ? 0 : n == 1 ? 2 : n == 3 ? (usual == 1 ? 0 : 2) : 5 - n;
  for (NSUInteger i = 0; i < n; i++) dims[from + i] = a.shape[i].integerValue;
  ApxTensor *t = tensor(exact ? (int)n : 5, dims, why);
  if (t) ApxMLEach(a, ^(NSInteger i, void *at) { t->v[i] = (float)ApxMLGet(at, a.dataType); });
  return t;
}
MLFeatureValue *leaving(MLFeatureDescription *f, ApxTensor *t, BOOL exact, NSString **why) {
  if (f.type == MLFeatureTypeInt64) return [MLFeatureValue featureValueWithInt64:llroundf(t->v[0])];
  if (f.type == MLFeatureTypeDouble) return [MLFeatureValue featureValueWithDouble:t->v[0]];
  NSMutableArray<NSNumber *> *shape = [NSMutableArray array];
  for (int i = 0; i < t->rank; i++) [shape addObject:@(t->dims[i])];
  if (f.type == MLFeatureTypeImage) {
    NSInteger b, c, plane, w = t->rank ? t->dims[t->rank - 1] : 0;
    OSType format = f.imageConstraint.pixelFormatType;
    BOOL half = format == kCVPixelFormatType_OneComponent16Half, grey = half || format == kCVPixelFormatType_OneComponent8;
    CVPixelBufferRef buffer = NULL;
    if (!planes(t, &b, &c, &plane, why)) return nil;
    if (b != 1 || c != (grey ? 1 : 3) || w > 16384 || plane / w > 16384 || CVPixelBufferCreate(NULL, (size_t)w, (size_t)(plane / w), format, NULL, &buffer))
      return refuse(why, [NSString stringWithFormat:@"The output %@ is no picture", f.name]);
    CVPixelBufferLockBaseAddress(buffer, 0);
    uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
    size_t row = CVPixelBufferGetBytesPerRow(buffer);
    BOOL blueFirst = f.imageConstraint->_space == 30;
    for (NSInteger i = 0; i < plane; i++) {
      uint8_t *p = base + (size_t)(i / w) * row + (size_t)(i % w) * (half ? 2 : grey ? 1 : 4);
      if (half) {
        *(__fp16 *)(void *)p = (__fp16)t->v[i];
        continue;
      }
      for (NSInteger k = 0; k < c; k++) p[grey ? 0 : blueFirst ? k : 2 - k] = (uint8_t)lrintf(fminf(fmaxf(t->v[k * plane + i], 0), 255));
      if (!grey) p[3] = 255;
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    MLFeatureValue *v = [MLFeatureValue featureValueWithPixelBuffer:buffer];
    CVPixelBufferRelease(buffer);
    return v;
  }
  NSInteger want = f.multiArrayConstraint.shape.count ? 1 : 0;
  for (NSNumber *d in f.multiArrayConstraint.shape) if (__builtin_mul_overflow(want, d.integerValue, &want)) want = 0;
  if (want == t->count) shape = [f.multiArrayConstraint.shape mutableCopy];
  else if (!exact && t->rank == 5) {  // a legacy shape: [C] or [C, H, W], and the sequence and the batch when there are any
    if (shape[3].integerValue == 1 && shape[4].integerValue == 1) [shape removeObjectsInRange:NSMakeRange(3, 2)];
    if (shape[0].integerValue == 1 && shape[1].integerValue == 1) [shape removeObjectsInRange:NSMakeRange(0, 2)];
  }
  MLMultiArrayDataType type = f.multiArrayConstraint.dataType;
  MLMultiArray *a = [[MLMultiArray alloc] initWithShape:shape dataType:type error:NULL];
  if (!a) return refuse(why, @"There is not enough memory for the network");
  int size = ApxMLSize(type);
  for (NSInteger i = 0; i < t->count; i++) ApxMLPut((char *)a.dataPointer + i * size, type, t->v[i]);
  return [MLFeatureValue featureValueWithMultiArray:a];
}

// ---- Running ----
@interface ApxLayer : NSObject {
@public
  uint32_t kind;
  Step step;
  NSArray<NSString *> *ins, *outs, *done;  // done: what no later layer reads
  BOOL loose;                              // an input may be missing
  ApxTaught *taught;                       // of a network that is to learn
  // Of a branch, the two networks; of a loop, its condition, the name of what that makes, its body, and how often at most.
  NSArray<ApxLayer *> *first, *second;
  NSString *verdict;
  int64_t most;
}
@end
@implementation ApxLayer
@end
typedef enum { kFailed, kOn, kBreak, kContinue } Flow;
enum { kMostNested = 8 };

static NSArray<ApxLayer *> *layersOf(ApxPB m, int depth, BOOL looped, ApxMLAbout *about, NSString **wrong) {
  NSMutableArray<ApxLayer *> *layers = [NSMutableArray array];
  if (depth > kMostNested) return refuse(wrong, @"The networks of loops and branches lie too deep in each other");
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 1 || f.wire != 2) continue;
    ApxLayer *l = [ApxLayer new];
    ApxPB fields = f.bytes, params = {0};
    for (ApxPBField g; ApxPBNext(&fields, &g);) if (g.field >= 100 && g.wire == 2) l->kind = g.field, params = g.bytes;
    l->ins = ApxPBTexts(f.bytes, 2), l->outs = ApxPBTexts(f.bytes, 3);
    l->loose = l->kind >= 400 && l->kind <= 430;
    NSString *problem;
    switch (l->kind) {
      case 605:
        if (l->ins.count != 1 || !ApxPBHas(params, 1, NULL)) problem = @"A branch lacks its condition or its network";
        else if ((l->first = layersOf(ApxPBSub(params, 1), depth + 1, looped, about, &problem))) l->second = layersOf(ApxPBSub(params, 2), depth + 1, looped, about, &problem);
        break;
      case 615:
        l->verdict = ApxPBText(params, 2), l->most = ApxPBInt(params, 1, 0);
        if (l->ins.count > 1 || !ApxPBHas(params, 4, NULL) || (l->verdict.length != 0) != ApxPBHas(params, 3, NULL)) problem = @"A loop lacks its body or its condition";
        else if (!l->verdict.length || (l->first = layersOf(ApxPBSub(params, 3), depth + 1, NO, about, &problem))) l->second = layersOf(ApxPBSub(params, 4), depth + 1, YES, about, &problem);
        break;
      case 620: case 625:
        if (!looped) problem = @"A layer that ends a loop lies in none";
        break;
      default:
        if (!l->outs.count || (!l->ins.count && l->kind != 290 && l->kind != 1070 && l->kind != 635 && l->kind != 1085 && l->kind != 1175 && l->kind != 1195 && l->kind != 1215)) problem = @"A layer has no input or no output";
        else {
          if (about->learner && !depth) l->taught = [ApxTaught new], l->taught->learns = ApxPBInt(f.bytes, 10, 0) != 0;
          l->step = l->kind == 500 ? ownLayer(params, about, &problem) : layer(l->kind, params, l->ins.count, l->outs.count, l->taught, &problem);
          if (!l->step && !problem) problem = @"A layer does not run";
        }
    }
    if (problem) return refuse(wrong, [NSString stringWithFormat:@"%@ (layer %@)", problem, ApxPBText(f.bytes, 1) ?: @""]);
    [layers addObject:l];
  }
  return layers;
}
static void names(NSArray<ApxLayer *> *layers, NSMutableArray *to) {  // all that they read and make
  for (ApxLayer *l in layers) {
    [to addObjectsFromArray:l->ins], [to addObjectsFromArray:l->outs];
    if (l->verdict) [to addObject:l->verdict];
    names(l->first, to), names(l->second, to);
  }
}
static NSArray *stepped(ApxLayer *l, NSDictionary<NSString *, ApxTensor *> *blobs, NSArray **read, NSString **why) {
  NSMutableArray *given = [NSMutableArray array];
  for (NSString *n in l->ins) {
    if (!blobs[n] && (!l->loose || !given.count)) return refuse(why, [NSString stringWithFormat:@"No layer makes %@", n]);
    [given addObject:blobs[n] ?: (id)NSNull.null];
  }
  if (read) *read = given;
  NSArray *made = l->step(given, l->outs.count, why);
  return made.count >= l->outs.count ? made : refuse(why, @"A layer did not make all of its outputs");
}
static Flow flowing(NSArray<ApxLayer *> *layers, NSMutableDictionary<NSString *, ApxTensor *> *blobs, NSInteger *turns, NSString **why);
static Flow turning(ApxLayer *l, NSMutableDictionary<NSString *, ApxTensor *> *blobs, NSInteger *turns, NSString **why) {
  ApxTensor *given = l->ins.count ? blobs[l->ins[0]] : nil;
  if (l->ins.count && !given) return refuse(why, [NSString stringWithFormat:@"No layer makes %@", l->ins[0]]), kFailed;
  if (l->kind == 605) return flowing(fabsf(given->v[0]) > 1e-6f ? l->first : l->second, blobs, turns, why);
  double most = given ? given->v[0] : l->verdict.length && !l->most ? INFINITY : (double)l->most;
  for (double i = 0; i < most; i++) {
    if (++*turns > ApxMLMostRounds()) return refuse(why, @"A loop of the network does not end"), kFailed;
    if (l->verdict.length) {
      if (flowing(l->first, blobs, turns, why) == kFailed) return kFailed;
      if (!blobs[l->verdict]) return refuse(why, [NSString stringWithFormat:@"No layer makes %@", l->verdict]), kFailed;
      if (fabsf(blobs[l->verdict]->v[0]) <= 1e-6f) break;
    }
    Flow f = flowing(l->second, blobs, turns, why);
    if (f == kFailed) return f;
    if (f == kBreak) break;
  }
  return kOn;
}
static Flow flowing(NSArray<ApxLayer *> *layers, NSMutableDictionary<NSString *, ApxTensor *> *blobs, NSInteger *turns, NSString **why) {
  Flow f = kOn;
  NSString *problem;  // outlives the pools
  for (ApxLayer *l in layers) {
    @autoreleasepool {
      if (l->kind == 620 || l->kind == 625) f = l->kind == 620 ? kBreak : kContinue;
      else if (!l->step) f = turning(l, blobs, turns, &problem);
      else {
        NSArray *made = stepped(l, blobs, NULL, &problem);
        for (NSUInteger i = 0; made && i < l->outs.count; i++) blobs[l->outs[i]] = made[i];
        if (!made) f = kFailed;
      }
      if (l->done) [blobs removeObjectsForKeys:l->done];
    }
    if (f != kOn) break;
  }
  if (f == kFailed) refuse(why, problem);
  return f;
}
static NSMutableDictionary<NSString *, ApxTensor *> *entered(MLModelDescription *d, ApxPB m, ApxMLFeatures *in, NSString **why) {
  NSMutableDictionary<NSString *, ApxTensor *> *blobs = [NSMutableDictionary dictionary];
  BOOL exact = ApxPBInt(m, 5, 0) == 1, four = ApxPBInt(m, 6, 0) == 1;
  for (MLFeatureDescription *f in d._apxInputs) {
    MLFeatureValue *v = in[f.name];
    if (!v || v.undefined) continue;
    if (!(blobs[f.name] = entering(f, v, exact, four, m, why))) return nil;
  }
  return blobs;
}

// ---- Learning ----
@interface ApxLoss : NSObject {
@public
  BOOL square;  // the mean squared error; else the cross entropy
  NSString *input, *target;
}
@end
@implementation ApxLoss
@end
// How far the output is from the target, and which way it grows.
static ApxTensor *lossOf(ApxLoss *l, ApxTensor *x, MLFeatureValue *v, NSArray *labels, double *loss, NSString **why) {
  ApxTensor *slope = like(x, why);
  MLMultiArray *a = v.multiArrayValue;
  if (!slope) return nil;
  if (l->square) {
    if (a ? a.count != x->count : (v.type != MLFeatureTypeDouble && v.type != MLFeatureTypeInt64) || x->count != 1) return refuse(why, [l->target stringByAppendingString:@" has another size than what the network makes"]);
    __block double sum = 0;
    void (^visit)(NSInteger, double) = ^(NSInteger i, double want) {
      double off = x->v[i] - want;
      sum += off * off, slope->v[i] = (float)(2 * off / (double)x->count);
    };
    if (a) ApxMLEach(a, ^(NSInteger i, void *at) { visit(i, ApxMLGet(at, a.dataType)); });
    else visit(0, v.type == MLFeatureTypeDouble ? v.doubleValue : (double)v.int64Value);
    *loss += sum / (double)x->count;
    return slope;
  }
  id one = v.type == MLFeatureTypeString ? (id)v.stringValue : v.type == MLFeatureTypeInt64 ? @(v.int64Value) : v.type == MLFeatureTypeDouble ? @(v.doubleValue) : a.count == 1 ? a[0] : nil;
  double which = labels ? (double)(one ? [labels indexOfObject:one] : NSNotFound) : [one isKindOfClass:NSNumber.class] ? [one doubleValue] : -1;
  if (!(which >= 0 && which < (double)x->count)) return refuse(why, [l->target stringByAppendingString:@" is none of the classes"]);
  float p = fmaxf(x->v[(NSInteger)which], 1e-7f);
  *loss -= log(p), slope->v[(NSInteger)which] = -1 / p;
  return slope;
}
static void teach(NSMutableData *w, NSMutableData *slope, NSMutableData *__strong *held, double share, BOOL adam, NSDictionary<MLParameterKey *, id> *p, uint64_t round) {
  if (!w) return;
  for (int i = 0; i < 2; i++) if (!held[i]) held[i] = [NSMutableData dataWithLength:w.length];
  float *to = w.mutableBytes, *g = slope.mutableBytes, *v = held[0].mutableBytes, *s = held[1].mutableBytes;
  double rate = [p[MLParameterKey.learningRate] doubleValue], momentum = [p[MLParameterKey.momentum] doubleValue], b1 = [p[MLParameterKey.beta1] doubleValue], b2 = [p[MLParameterKey.beta2] doubleValue], e = [p[MLParameterKey.eps] doubleValue];
  for (NSUInteger i = 0; i < w.length / 4; i++) {
    double now = g[i] * share;
    if (!adam) v[i] = (float)(momentum * v[i] - rate * now), to[i] += v[i];  // UNDOCUMENTED: which of the usual forms of momentum it is
    else {
      v[i] = (float)(b1 * v[i] + (1 - b1) * now), s[i] = (float)(b2 * s[i] + (1 - b2) * now * now);
      to[i] -= (float)(rate * (v[i] / (1 - pow(b1, (double)round))) / (sqrt(s[i] / (1 - pow(b2, (double)round))) + e));
    }
  }
}
static BOOL learning(ApxPB m, NSArray<ApxLayer *> *layers, MLModelDescription *d, NSArray *labels, ApxMLLearner *learner, NSString **wrong) {
  ApxPB how = ApxPBSub(m, 10), line = how, optimizer = ApxPBSub(how, 2);
  NSMutableArray<ApxLoss *> *losses = [NSMutableArray array];
  NSMutableSet *moving = [NSMutableSet set], *wanted = [NSMutableSet set];
  NSMutableArray<ApxLayer *> *learnt = [NSMutableArray array];
  NSMutableIndexSet *active = [NSMutableIndexSet indexSet];
  BOOL adam = ApxPBHas(optimizer, 11, NULL);
  for (ApxPBField f; ApxPBNext(&line, &f);) {
    if (f.field != 1 || f.wire != 2) continue;
    ApxLoss *l = [ApxLoss new];
    ApxPB p;
    l->square = ApxPBHas(f.bytes, 11, &p);
    if (!l->square && !ApxPBHas(f.bytes, 10, &p)) return refuse(wrong, @"A loss layer is of no known kind") != nil;
    l->input = ApxPBText(p, 1) ?: @"", l->target = ApxPBText(p, 2) ?: @"";
    [losses addObject:l], [wanted addObject:l->input];
  }
  // The layers between what learns and what the loss is of.
  [layers enumerateObjectsUsingBlock:^(ApxLayer *l, NSUInteger i, BOOL *stop) {
    BOOL reached = l->taught && l->taught->learns;
    for (NSString *n in l->ins) reached |= [moving containsObject:n];
    if (reached) [active addIndex:i], [moving addObjectsFromArray:l->outs];
  }];
  __block NSString *problem = losses.count ? nil : @"The network says no loss that it is to make less";
  [layers enumerateObjectsWithOptions:NSEnumerationReverse usingBlock:^(ApxLayer *l, NSUInteger i, BOOL *stop) {
    BOOL needed = NO;
    for (NSString *n in l->outs) needed |= [wanted containsObject:n];
    if (l->kind == 605 || l->kind == 615) {  // these have nothing of what learns
      problem = @"This Core ML does not teach networks with loops and branches", *stop = YES;
      return;
    }
    if (!needed) [active removeIndex:i];
    if (!needed || ![active containsIndex:i]) return;
    [wanted addObjectsFromArray:l->ins];
    if (!(l->taught->back || l->taught->backOfAll) || (l->taught->learns && !l->taught->w)) {
      apx_gap([NSString stringWithFormat:@"CoreML: a network does not learn through layers of kind %u", l->kind].UTF8String);
      problem = [NSString stringWithFormat:@"This Core ML does not teach layers of the kind %u, or what lies before them", l->kind];
    } else if (l->taught->learns) [learnt addObject:l];
  }];
  if (!problem && !learnt.count) problem = @"No layer of the network is to learn";
  if (problem) return refuse(wrong, problem) != nil;
  __block uint64_t round = 0;
  learner->rounds = YES;
  learner->learn = ^BOOL(NSArray<ApxMLFeatures *> *examples, NSDictionary<MLParameterKey *, id> *parameters, double *loss, NSString **why) {
    __block NSString *trouble;
    *loss = 0;
    for (ApxLayer *l in learnt) {
      ApxTaught *t = l->taught;
      t->gw = [NSMutableData dataWithLength:t->w.length], t->gb = t->b ? [NSMutableData dataWithLength:t->b.length] : nil;
    }
    for (ApxMLFeatures *one in examples) {
      @autoreleasepool {
        NSMutableDictionary<NSString *, ApxTensor *> *blobs = entered(d, m, one, &trouble), *slopes = [NSMutableDictionary dictionary];
        NSMutableArray *given = [NSMutableArray array], *all = [NSMutableArray array];
        if (!blobs) break;
        for (ApxLayer *l in layers) {
          NSArray *read, *made = stepped(l, blobs, &read, &trouble);
          if (!made) break;
          [given addObject:read], [all addObject:made];
          for (NSUInteger i = 0; i < l->outs.count; i++) blobs[l->outs[i]] = made[i];
        }
        if (all.count < layers.count) break;
        for (ApxLoss *l in losses) {
          ApxTensor *x = blobs[l->input], *slope = x && one[l->target] ? lossOf(l, x, one[l->target], [l->target isEqual:d.predictedFeatureName] ? labels : nil, loss, &trouble) : refuse(&trouble, @"What a loss is of is missing");
          if (!slope || (slopes[l->input] && !(slope = combined(slope, slopes[l->input], plus, &trouble)))) break;
          slopes[l->input] = slope;
        }
        if (trouble) break;
        [active enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger i, BOOL *stop) {
          ApxLayer *l = layers[i];
          NSMutableArray *grown = [NSMutableArray array];
          for (NSString *n in l->outs) [grown addObject:slopes[n] ?: (id)NSNull.null], [slopes removeObjectForKey:n];
          if ([grown indexOfObjectPassingTest:^BOOL(id s, NSUInteger k, BOOL *stop) { return s != NSNull.null; }] == NSNotFound) return;
          NSArray *back = l->taught->backOfAll ? l->taught->backOfAll(given[i], grown, &trouble) : l->taught->back(given[i], all[i][0], grown[0], &trouble);
          for (NSUInteger k = 0; k < MIN(back.count, l->ins.count); k++) {
            NSString *n = l->ins[k];
            ApxTensor *more = slopes[n] ? combined(slopes[n], back[k], plus, &trouble) : back[k];
            if (more) slopes[n] = more;
          }
          *stop = trouble != nil;
        }];
        if (trouble) break;
      }
    }
    if (trouble) return refuse(why, trouble) != nil;
    *loss /= (double)examples.count;
    if (!isfinite(*loss)) return refuse(why, @"The loss is no number any more") != nil;
    round++;
    for (ApxLayer *l in learnt) {
      ApxTaught *t = l->taught;
      teach(t->w, t->gw, t->held, 1 / (double)examples.count, adam, parameters, round), teach(t->b, t->gb, t->held + 2, 1 / (double)examples.count, adam, parameters, round);
    }
    return YES;
  };
  learner->result = ^NSData * {
    __block NSUInteger at = 0;
    return ApxPBChanged(m, ^NSData *(ApxPBField f) {
      if (f.field != 1) return nil;
      ApxLayer *l = layers[at++];
      ApxTaught *t = l->taught;
      if (!t->w || !t->learns) return nil;
      return ApxPBChanged(f.bytes, ^NSData *(ApxPBField g) {
        if (g.field != l->kind) return nil;
        return ApxPBChanged(g.bytes, ^NSData *(ApxPBField h) {
          NSData *now = h.field == (l->kind == 100 ? 90 : 20) ? t->w : h.field == (l->kind == 100 ? 91 : 21) ? t->b : nil;
          if (!now) return nil;
          NSMutableData *to = [NSMutableData data];
          ApxPBPut(to, 1, now.bytes, now.length), ApxPBPutInt(to, 50, 1);
          return to;
        });
      });
    });
  };
  return YES;
}
static void described(ApxPB m, MLModelDescription *d) {  // what an app may set before the network learns
  ApxPB how = ApxPBSub(m, 10), optimizer = ApxPBSub(how, 2), p;
  BOOL adam = ApxPBHas(optimizer, 11, &p);
  if (!adam) p = ApxPBSub(optimizer, 10);
  NSArray<MLParameterKey *> *own = adam ? @[ MLParameterKey.learningRate, MLParameterKey.miniBatchSize, MLParameterKey.beta1, MLParameterKey.beta2, MLParameterKey.eps ] : @[ MLParameterKey.learningRate, MLParameterKey.miniBatchSize, MLParameterKey.momentum ];
  for (NSUInteger i = 0; i < own.count; i++) if (ApxPBHas(p, (uint32_t)i + 1, NULL)) [d _apxParameter:own[i] message:ApxPBSub(p, (uint32_t)i + 1) kind:i != 1];
  if (ApxPBHas(how, 3, NULL)) [d _apxParameter:MLParameterKey.epochs message:ApxPBSub(how, 3) kind:0];
  if (ApxPBHas(how, 10, NULL)) [d _apxParameter:MLParameterKey.shuffle message:ApxPBSub(how, 10) kind:2];
  if (ApxPBHas(how, 20, NULL)) [d _apxParameter:MLParameterKey.seed message:ApxPBSub(how, 20) kind:0];
}

ApxMLRun ApxMLMakeNetwork(uint32_t kind, ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong) {
  NSArray<ApxLayer *> *layers = layersOf(m, 0, NO, about, wrong);
  NSArray *labels = kind == 403 ? ApxMLLabels(m) : nil;
  NSString *chances = kind == 403 ? ApxPBText(m, 200) : nil, *last;
  if (!layers) return nil;
  if (!layers.count || (kind == 403 && !labels.count)) return refuse(wrong, @"A network has no layers, or a classifier no classes");
  for (ApxLayer *l in layers) if (l->outs.count) last = l->outs.lastObject;
  if (!chances.length) chances = last;  // UNDOCUMENTED: a classifier that does not name the output with its chances has them in the last one
  if (d.isUpdatable) described(m, d);
  if (d.isUpdatable && about->learner && !learning(m, layers, d, labels, about->learner, wrong)) return nil;
  NSMutableSet *read = [NSMutableSet setWithArray:[d._apxOutputs valueForKey:@"name"]];
  [read addObjectsFromArray:last ? @[ chances, last ] : @[]];
  for (ApxLayer *l in layers.reverseObjectEnumerator) {
    NSMutableArray *done = [NSMutableArray array], *all = [NSMutableArray array];
    names(@[ l ], all);
    for (NSString *n in all) if (![read containsObject:n]) [done addObject:n], [read addObject:n];
    l->done = done;
  }
  BOOL exact = ApxPBInt(m, 5, 0) == 1;
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSInteger turns = 0;
    *why = nil;
    NSMutableDictionary<NSString *, ApxTensor *> *blobs = entered(d, m, in, why);
    if (!blobs || flowing(layers, blobs, &turns, why) == kFailed) return nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if (labels) {
      ApxTensor *t = chances ? blobs[chances] : nil;
      if (!t || t->count != (NSInteger)labels.count) return refuse(why, @"The network does not make a chance for each class");
      NSMutableData *p = [NSMutableData dataWithLength:labels.count * 8];
      for (NSInteger i = 0; i < t->count; i++) ((double *)p.mutableBytes)[i] = t->v[i];
      [out addEntriesFromDictionary:ApxMLClassified(d, labels, p.bytes)];
    }
    for (MLFeatureDescription *f in d._apxOutputs) {
      ApxTensor *t = blobs[f.name] ?: kind == 303 && last ? blobs[last] : nil;
      if (out[f.name] || !t) continue;
      MLFeatureValue *v = leaving(f, t, exact, why);
      if (!v) return nil;
      out[f.name] = v;
    }
    return out;
  };
}
