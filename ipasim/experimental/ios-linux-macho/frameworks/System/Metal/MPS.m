// MetalPerformanceShaders: filters for images, computed here in C and not by a shader. A filter says how many pixels around one it looks at and gives
// a block that works on a band of rows; bands run side by side. Pixels are four floats, whatever the format; a texture with sRGB's curve is read
// and written as light. A kernel may be used again at once, so the blocks keep what they need of it.
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import "Metal_Private.h"
#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef vector_float4 F4;
typedef struct { long left, right, up, down; } Around;
// `in` is the pixel over out[0]; what lies `Around` is there too. `row`: from one row of `in` to the next. out: w * h pixels.
typedef void (^Band)(const F4 *in, long row, long w, long h, F4 *out);
typedef struct { const GxTexture *t; long x, y, z; MPSImageEdgeMode edge; int level; } Source;  // x, y, z: what is read for the first pixel
typedef struct { long x, y, z, w, h, d; } Box;
#define NO_MEMORY "there is not enough memory for a filter"
static const float GRAY[3] = {0.299f, 0.587f, 0.114f};
const MTLRegion MPSRectNoClip = {{0, 0, 0}, {NSUIntegerMax, NSUIntegerMax, NSUIntegerMax}};
BOOL MPSSupportsMTLDevice(id<MTLDevice> device) { return device != nil; }

// ---- Pixels ----
static const GxTexture *readable(id<MTLTexture> texture) {  // what is in blocks is read from its plain copy
  ApxTexture *t = (ApxTexture *)texture;
  if (!t) ApxMetalMisuse(@"MPSKernel: there is no source texture");
  if (t->_gx.samples > 1 || t->_gx.format->depth || t->_gx.format->stencil) ApxMetalMisuse(@"MPSKernel: a source texture with several samples, or with depths");
  return t->_plain.format ? &t->_plain : &t->_gx;
}
static const GxTexture *writable(id<MTLTexture> texture) {
  ApxTexture *t = (ApxTexture *)texture;
  if (!t) ApxMetalMisuse(@"MPSKernel: there is no destination texture");
  if (t->_gx.samples > 1 || t->_gx.format->depth || t->_gx.format->stencil || t->_gx.format->block_w > 1) ApxMetalMisuse(@"MPSKernel: a destination texture of a format that cannot be written");
  return &t->_gx;
}
static long planes(const GxTexture *t, int level) { return t->type == GX_3D ? apxg_mip(t->depth, (unsigned)level) : t->slices; }
static void get(const GxTexture *t, int level, long x, long y, long z, GxColor *c) {
  apxg_load(t->format, apxg_texel(t, (unsigned)level, (uint32_t)x, (uint32_t)y, (uint32_t)z, 0), c);
  if (t->swizzled) apxg_swizzle(t, c);
}
static void put(const GxTexture *t, int level, long x, long y, long z, F4 v) {
  GxColor c;
  if (t->format->cls == GX_FLOAT) memcpy(&c, &v, 16);
  else for (int k = 0; k < 4; k++) if (t->format->cls == GX_UINT) c.u[k] = (uint32_t)(v[k] > 0 ? v[k] < 0x1p32f ? rintf(v[k]) : 0xffffff00u : 0); else c.i[k] = v[k] == v[k] ? (int32_t)rintf(fmaxf(-0x1p31f, fminf(v[k], 0x1.fffffep30f))) : 0;
  apxg_store(t->format, apxg_texel(t, (unsigned)level, (uint32_t)x, (uint32_t)y, (uint32_t)z, 0), &c);
}
// Where a pixel beside the image is taken from, or -1. UNDOCUMENTED: Mirror leaves the pixel at the edge out, MirrorWithEdge has it twice; the constant is 0.
static long place(long i, long n, MPSImageEdgeMode edge) {
  if (i >= 0 && i < n) return i;
  if (edge == MPSImageEdgeModeClamp) return i < 0 ? 0 : n - 1;
  if (edge != MPSImageEdgeModeMirror && edge != MPSImageEdgeModeMirrorWithEdge) return -1;
  long turn = edge == MPSImageEdgeModeMirror ? MAX(2 * (n - 1), 1l) : 2 * n;
  i = (i % turn + turn) % turn;
  return i < n ? i : edge == MPSImageEdgeModeMirror ? turn - i : turn - 1 - i;
}
static void get_row(const Source *s, long x, long y, long n, F4 *to) {
  const GxTexture *t = s->t;
  long w = apxg_mip(t->width, (unsigned)s->level), h = apxg_mip(t->height, (unsigned)s->level), row = place(y, h, s->edge), z = MAX(0l, MIN(s->z, planes(t, s->level) - 1));
  F4 outside = {0, 0, 0, t->format->comps == 4 ? 0 : 1};
  for (long k = 0; k < n; k++) {
    long column = row < 0 ? -1 : place(x + k, w, s->edge);
    if (column < 0) { to[k] = outside; continue; }
    GxColor c;
    get(t, s->level, column, row, z, &c);
    if (t->format->cls == GX_FLOAT) memcpy(&to[k], &c, 16);
    else for (int i = 0; i < 4; i++) to[k][i] = t->format->cls == GX_UINT ? (float)c.u[i] : (float)c.i[i];
  }
}
// The part of the destination that is written.
static Box meet(MTLRegion clip, long w, long h, long d) {
  Box b = {(long)MIN(clip.origin.x, (NSUInteger)w), (long)MIN(clip.origin.y, (NSUInteger)h), (long)MIN(clip.origin.z, (NSUInteger)d), 0, 0, 0};
  b.w = (long)MIN(clip.size.width, (NSUInteger)(w - b.x)), b.h = (long)MIN(clip.size.height, (NSUInteger)(h - b.y)), b.d = (long)MIN(clip.size.depth, (NSUInteger)(d - b.z));
  return b;
}
static Box meet_level(MTLRegion clip, const GxTexture *t, int level) { return meet(clip, apxg_mip(t->width, (unsigned)level), apxg_mip(t->height, (unsigned)level), planes(t, level)); }
static bool same_memory(const GxTexture *a, int la, const GxTexture *b, int lb) {
  uintptr_t p = (uintptr_t)a->level[la].data, q = (uintptr_t)b->level[lb].data;
  size_t n = a->level[la].image * (size_t)planes(a, la), m = b->level[lb].image * (size_t)planes(b, lb);
  if (!n) n = a->level[la].row * apxg_mip(a->height, (unsigned)la);
  if (!m) m = b->level[lb].row * apxg_mip(b->height, (unsigned)lb);
  return p < q + m && q < p + n;
}
// A source that is the destination too is read from a copy. The copy, for free(), or NULL; *failed: there is no memory for one.
static void *apart(Source *s, GxTexture *copy, const GxTexture *to, int level, bool *failed) {
  if (!same_memory(s->t, s->level, to, level)) return NULL;
  *copy = *s->t;
  uint32_t h = apxg_mip(copy->height, (unsigned)s->level);
  size_t row = copy->format->bytes * (size_t)apxg_mip(copy->width, (unsigned)s->level), image = row * h;
  long all = planes(copy, s->level);
  uint8_t *memory = malloc(image * (size_t)all);
  if (!memory) { *failed = true; return NULL; }
  for (long z = 0; z < all; z++) for (uint32_t y = 0; y < h; y++) memcpy(memory + image * (size_t)z + row * y, apxg_texel(s->t, (unsigned)s->level, 0, y, (uint32_t)z, 0), row);
  copy->level[s->level].data = memory, copy->level[s->level].row = row, copy->level[s->level].image = image;
  s->t = copy;
  return memory;
}
static bool in_bands(long h, long each, bool (^work)(long y, long n)) {
  __block _Atomic bool failed = false;
  dispatch_apply((size_t)((h + each - 1) / each), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t k) {
    long y = (long)k * each;
    if (!work(y, MIN(each, h - y))) failed = true;
  });
  return !failed;
}
static const char *filter(Source s, const GxTexture *to, int level, MTLRegion clip, Around a, Band band) {
  Box b = meet_level(clip, to, level);
  if (b.w <= 0 || b.h <= 0 || b.d <= 0) return NULL;
  GxTexture copy;
  bool failed = false;
  void *memory = apart(&s, &copy, to, level, &failed);
  if (failed) return NO_MEMORY;
  Source *from = &s;  // for the blocks: they end before this does
  for (long z = 0; z < b.d && !failed; z++) {
    s.z += z > 0;
    failed = !in_bands(b.h, MAX(32l, a.up + a.down), ^bool(long y, long n) {
      size_t wide = (size_t)(b.w + a.left + a.right), high = (size_t)(n + a.up + a.down);
      F4 *in = aligned_alloc(16, wide * high * 16), *out = aligned_alloc(16, (size_t)(b.w * n) * 16);
      if (in && out) {
        for (size_t r = 0; r < high; r++) get_row(from, from->x - a.left, from->y + y - a.up + (long)r, (long)wide, in + r * wide);
        band(in + (size_t)a.up * wide + a.left, (long)wide, b.w, n, out);
        for (long r = 0; r < n; r++) for (long x = 0; x < b.w; x++) put(to, level, b.x + x, b.y + y + r, b.z + z, out[r * b.w + x]);
      }
      bool ok = in && out;
      free(in), free(out);
      return ok;
    });
  }
  free(memory);
  return failed ? NO_MEMORY : NULL;
}

// ---- The bands of filters ----
// Weights are applied as they lie over the image: the first belongs to the pixel at the top left. UNDOCUMENTED for a convolution; the listing of
// MPSImageDilate goes through its window that way.
static Around around(long w, long h) { return (Around){w / 2, w - 1 - w / 2, h / 2, h - 1 - h / 2}; }
static Band weighted(NSData *weights, long kw, long kh, float bias) {
  return ^(const F4 *in, long row, long w, long h, F4 *out) {
    const float *f = weights.bytes;
    for (long y = 0; y < h; y++) {
      F4 *to = out + y * w;
      for (long x = 0; x < w; x++) to[x] = (F4){bias, bias, bias, bias};
      for (long j = 0; j < kh; j++) for (long i = 0; i < kw; i++) {
        float v = f[j * kw + i];
        const F4 *from = in + (y + j - kh / 2) * row + i - kw / 2;
        if (v != 0) for (long x = 0; x < w; x++) to[x] += from[x] * v;
      }
    }
  };
}
typedef enum { SUM, MOST, LEAST } Join;
// One that can be done across and then down.
static Band separable(NSData *across, NSData *down, Join join) {
  long kw = (long)(across.length / 4), kh = (long)(down.length / 4);
  return ^(const F4 *in, long row, long w, long h, F4 *out) {
    const float *fx = across.bytes, *fy = down.bytes;
    F4 *line = aligned_alloc(16, (size_t)(w * (h + kh - 1)) * 16);
    if (!line) { memset(out, 0, (size_t)(w * h) * 16); return; }  // as large as what was there already: black is all that is left
    for (int pass = 0; pass < 2; pass++) for (long y = 0; y < (pass ? h : h + kh - 1); y++) {
      F4 *to = pass ? out + y * w : line + y * w;
      for (long k = 0; k < (pass ? kh : kw); k++) {
        const F4 *from = pass ? line + (y + k) * w : in + (y - kh / 2) * row + k - kw / 2;
        float v = pass ? fy[k] : fx[k];
        if (join == SUM) { if (k) for (long x = 0; x < w; x++) to[x] += from[x] * v; else for (long x = 0; x < w; x++) to[x] = from[x] * v; }
        else if (!k) memcpy(to, from, (size_t)w * 16);
        else if (join == MOST) for (long x = 0; x < w; x++) to[x] = __builtin_elementwise_max(to[x], from[x]);
        else for (long x = 0; x < w; x++) to[x] = __builtin_elementwise_min(to[x], from[x]);
      }
    }
    free(line);
  };
}
static NSData *normalized(long n, float (^at)(long i)) {
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)n * 4];
  float *f = d.mutableBytes, sum = 0;
  for (long i = 0; i < n; i++) sum += f[i] = at(i);
  for (long i = 0; i < n; i++) f[i] /= sum;
  return d;
}
static Band pixels(F4 (^one)(F4 c)) {
  return ^(const F4 *in, long row, long w, long h, F4 *out) { for (long y = 0; y < h; y++) for (long x = 0; x < w; x++) out[y * w + x] = one(in[y * row + x]); };
}
static float gray(F4 c, const float *t) { return c[0] * t[0] + c[1] * t[1] + c[2] * t[2]; }

// ---- Kernels: all that one is made with or set to is in the common class, which copies it ----
@interface MPSKernel () {
 @package
  NSUInteger _w, _h;
  NSData *_values;    // weights, or the numbers of the colours for a gray
  float _a, _b, _c, _d, _e;
  MPSOffset _at[2];
  MPSImageEdgeMode _edges[2];
  MTLRegion _clip, _from;
  MTLSize _strides[2];
  MPSScaleTransform _scale;
  BOOL _scaled, _flag;
  MPSImageHistogramInfo _info;
  F4 _least;
  NSMutableData *_curve;  // of a histogram: what each entry becomes, for the four colours
  MPSAlphaType _alphas[2];
}
@end
@implementation MPSKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device {
  if (!device) ApxMetalMisuse(@"MPSKernel: there is no device");
  if ((self = [super init])) _device = device, _clip = _from = MPSRectNoClip;
  return self;
}
- (instancetype)copyWithZone:(NSZone *)zone { return [self copyWithZone:zone device:nil]; }
- (instancetype)copyWithZone:(NSZone *)zone device:(id<MTLDevice>)device {
  MPSKernel *k = [[self.class alloc] initWithDevice:device ?: _device];
  k.options = _options, k.label = self.label;
  k->_w = _w, k->_h = _h, k->_values = _values, k->_a = _a, k->_b = _b, k->_c = _c, k->_d = _d, k->_e = _e, k->_clip = _clip, k->_from = _from, k->_scale = _scale, k->_scaled = _scaled,
  k->_flag = _flag, k->_info = _info, k->_least = _least, k->_curve = _curve;  // the curve is filled when the commands run, and never changed after that: each encodeTransform… makes another
  for (int i = 0; i < 2; i++) k->_at[i] = _at[i], k->_edges[i] = _edges[i], k->_strides[i] = _strides[i], k->_alphas[i] = _alphas[i];
  return k;
}
static void odd(NSUInteger w, NSUInteger h) {
  if (!(w & 1) || !(h & 1) || w > 8191 || h > 8191) ApxMetalMisuse([NSString stringWithFormat:@"MPSKernel: a window of %lu x %lu; both have to be odd", w, h]);
}
- (void)_apxWindow:(NSUInteger)w by:(NSUInteger)h values:(const float *)values {
  odd(w, h);
  if (values) _values = [NSData dataWithBytes:values length:w * h * 4];
  _w = w, _h = h;
}
@end
static MPSRegion region(MPSOffset at, MTLRegion clip, MTLSize size, Around a) {
  Box b = meet(clip, (long)MIN(size.width, 1ul << 40), (long)MIN(size.height, 1ul << 40), (long)MIN(size.depth, 1ul << 40));
  return (MPSRegion){{at.x - a.left, at.y - a.up, at.z}, {b.w + a.left + a.right, b.h + a.up + a.down, b.d}};
}

@implementation MPSUnaryImageKernel
- (MPSOffset)offset { return _at[0]; }
- (void)setOffset:(MPSOffset)o { _at[0] = o; }
- (MTLRegion)clipRect { return _clip; }
- (void)setClipRect:(MTLRegion)r { _clip = r; }
- (MPSImageEdgeMode)edgeMode { return _edges[0]; }
- (void)setEdgeMode:(MPSImageEdgeMode)m { _edges[0] = m; }
- (Around)_apxAround { return _w ? around((long)_w, (long)_h) : (Around){0}; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to { return pixels(^F4(F4 c) { return c; }); }
- (Source)_apxSource:(const GxTexture *)t { return (Source){t, _at[0].x, _at[0].y, _at[0].z, _edges[0], 0}; }
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to {
  Source s = [self _apxSource:from];
  Band band = [self _apxBand:from to:to];
  Around a = [self _apxAround];
  MTLRegion clip = _clip;
  return ^const char * { return filter(s, to, 0, clip, a, band); };
}
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)b sourceTexture:(id<MTLTexture>)from destinationTexture:(id<MTLTexture>)to {
  ApxEncode(b, @[from, to], [self _apxWork:readable(from) to:writable(to)]);
}
// UNDOCUMENTED: it always works in place, so that nobody asks for another texture
- (BOOL)encodeToCommandBuffer:(id<MTLCommandBuffer>)b inPlaceTexture:(id<MTLTexture> __strong *)t fallbackCopyAllocator:(MPSCopyAllocator)block {
  [self encodeToCommandBuffer:b sourceTexture:*t destinationTexture:*t];
  return YES;
}
- (MPSRegion)sourceRegionForDestinationSize:(MTLSize)size { return region(_at[0], _clip, size, [self _apxAround]); }
@end
#define WINDOW - (NSUInteger)kernelWidth { return _w; } \
- (NSUInteger)kernelHeight { return _h; }

// ---- Sizes ----
@implementation MPSImageScale
- (instancetype)initWithDevice:(id<MTLDevice>)d { if ((self = [super initWithDevice:d])) _edges[0] = MPSImageEdgeModeClamp; return self; }  // UNDOCUMENTED: else the edges would become dark
- (const MPSScaleTransform *)scaleTransform { return _scaled ? &_scale : NULL; }
- (void)setScaleTransform:(const MPSScaleTransform *)t { if ((_scaled = t != NULL)) _scale = *t; }
- (BOOL)_apxLanczos { return NO; }
// For each place of the destination the first of the pixels that are read, and their weights. UNDOCUMENTED: a pixel stands for its centre, and the
// destination is the source times the scale plus the translation; the Lanczos window has three lobes, wider by as much as the image becomes smaller.
static bool taps(long n, double scale, double move, bool lanczos, long *count, long **first, float **weights) {
  double inverse = 1 / scale, wide = lanczos ? 3 * MAX(1.0, fabs(inverse)) : 1;
  if (!(fabs(inverse) < 1e5) || !(fabs(move * inverse) < 1e9)) return false;
  long k = *count = lanczos ? (long)ceil(2 * wide) + 1 : 2;
  *first = malloc((size_t)n * sizeof(long)), *weights = malloc((size_t)(n * k) * 4);
  if (!*first || !*weights) return false;
  for (long x = 0; x < n; x++) {
    double at = ((double)x + 0.5 - move) * inverse - 0.5, sum = 0;
    long from = (*first)[x] = (long)floor(lanczos ? at - wide + 1 : at);
    float *w = *weights + x * k;
    for (long i = 0; i < k; i++) {
      double d = fabs((double)(from + i) - at) / (wide / (lanczos ? 3 : 1));
      double v = !lanczos ? MAX(0.0, 1 - d) : d < 1e-9 ? 1 : d < 3 ? 3 * sin(M_PI * d) * sin(M_PI * d / 3) / (M_PI * M_PI * d * d) : 0;
      w[i] = (float)v, sum += v;
    }
    for (long i = 0; i < k; i++) w[i] = (float)(w[i] / sum);
  }
  return true;
}
- (void)_apxFrom:(const GxTexture *)from width:(double)w height:(double)h scale:(MPSScaleTransform *)t {
  *t = _scaled ? _scale : (MPSScaleTransform){w / from->width, h / from->height, 0, 0};
}
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to {
  Source s = [self _apxSource:from];
  MTLRegion clip = _clip;
  MPSScaleTransform t;
  [self _apxFrom:from width:to->width height:to->height scale:&t];
  if (!(t.scaleX > 0) || !(t.scaleY > 0)) ApxMetalMisuse(@"MPSImageScale: a scale that is not more than 0");
  bool lanczos = [self _apxLanczos];
  return ^const char * {
    Box b = meet_level(clip, to, 0);
    if (b.w <= 0 || b.h <= 0 || b.d <= 0) return NULL;
    Source from = s;
    GxTexture copy;
    bool failed = false;
    void *memory = apart(&from, &copy, to, 0, &failed);
    long nx = 0, ny = 0, *fx = NULL, *fy = NULL;
    float *wx = NULL, *wy = NULL;
    failed = failed || !taps(b.w, t.scaleX, t.translateX, lanczos, &nx, &fx, &wx) || !taps(b.h, t.scaleY, t.translateY, lanczos, &ny, &fy, &wy);
    const Source *source = &from;
    for (long z = 0; z < b.d && !failed; z++) {
      from.z = s.z + z;
      failed = !in_bands(b.h, 32, ^bool(long y, long n) {
        long left = fx[0], right = fx[b.w - 1] + nx, up = fy[y], down = fy[y + n - 1] + ny, wide = right - left;
        F4 *line = aligned_alloc(16, (size_t)wide * 16), *rows = aligned_alloc(16, (size_t)(b.w * (down - up)) * 16);
        if (line && rows) {
          for (long r = 0; r < down - up; r++) {
            get_row(source, source->x + left, source->y + up + r, wide, line);
            for (long x = 0; x < b.w; x++) { F4 v = {0}; const F4 *p = line + (fx[x] - left); const float *w = wx + x * nx; for (long i = 0; i < nx; i++) v += p[i] * w[i]; rows[r * b.w + x] = v; }
          }
          for (long r = 0; r < n; r++) for (long x = 0; x < b.w; x++) {
            F4 v = {0};
            const F4 *p = rows + (fy[y + r] - up) * b.w + x;
            for (long i = 0; i < ny; i++) v += p[i * b.w] * wy[(y + r) * ny + i];
            put(to, 0, b.x + x, b.y + y + r, b.z + z, v);
          }
        }
        bool ok = line && rows;
        free(line), free(rows);
        return ok;
      });
    }
    free(memory), free(fx), free(fy), free(wx), free(wy);
    return failed ? NO_MEMORY : NULL;
  };
}
- (MPSRegion)sourceRegionForDestinationSize:(MTLSize)size {  // of a source whose size nobody told, so only with a transform
  if (!_scaled) return region(_at[0], _clip, size, (Around){0});
  Box b = meet(_clip, (long)MIN(size.width, 1ul << 40), (long)MIN(size.height, 1ul << 40), (long)MIN(size.depth, 1ul << 40));
  double more = [self _apxLanczos] ? 3 * MAX(1.0, 1 / _scale.scaleX) : 0.5, high = [self _apxLanczos] ? 3 * MAX(1.0, 1 / _scale.scaleY) : 0.5;
  return (MPSRegion){{(double)_at[0].x + (0.5 - _scale.translateX) / _scale.scaleX - more, (double)_at[0].y + (0.5 - _scale.translateY) / _scale.scaleY - high, _at[0].z},
                     {(double)(b.w - 1) / _scale.scaleX + 2 * more, (double)(b.h - 1) / _scale.scaleY + 2 * high, b.d}};
}
@end
@implementation MPSImageBilinearScale
@end
@implementation MPSImageLanczosScale
- (BOOL)_apxLanczos { return YES; }
@end
@implementation MPSImageTranspose
- (MPSRegion)sourceRegionForDestinationSize:(MTLSize)size {
  MPSRegion r = [super sourceRegionForDestinationSize:size];
  return (MPSRegion){r.origin, {r.size.height, r.size.width, r.size.depth}};
}
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to {
  Source s = [self _apxSource:from];
  MTLRegion clip = _clip;
  return ^const char * {
    Box b = meet_level(clip, to, 0);
    Source from = s;
    GxTexture copy;
    bool failed = false;
    void *memory = apart(&from, &copy, to, 0, &failed);
    if (failed) return NO_MEMORY;
    for (long z = 0; z < b.d; z++) for (long y = 0; y < b.h; y++) for (long x = 0; x < b.w; x++) {
      GxColor c;  // integers go through as they are
      long i = place(from.x + y, from.t->width, from.edge), j = place(from.y + x, from.t->height, from.edge);
      if (i < 0 || j < 0) memset(&c, 0, sizeof c); else get(from.t, 0, i, j, MAX(0l, MIN(from.z + z, planes(from.t, 0) - 1)), &c);
      apxg_store(to->format, apxg_texel(to, 0, (uint32_t)(b.x + x), (uint32_t)(b.y + y), (uint32_t)(b.z + z), 0), &c);
    }
    free(memory);
    return NULL;
  };
}
@end
@implementation MPSImagePyramid
WINDOW
- (instancetype)initWithDevice:(id<MTLDevice>)d { return [self initWithDevice:d centerWeight:0.375f]; }
- (instancetype)initWithDevice:(id<MTLDevice>)d centerWeight:(float)a {
  float w[5] = {0.25f - a / 2, 0.25f, a, 0.25f, 0.25f - a / 2}, all[25];
  for (int k = 0; k < 25; k++) all[k] = w[k / 5] * w[k % 5];
  return [self initWithDevice:d kernelWidth:5 kernelHeight:5 weights:all];
}
- (instancetype)initWithDevice:(id<MTLDevice>)d kernelWidth:(NSUInteger)w kernelHeight:(NSUInteger)h weights:(const float *)f {
  if ((self = [super initWithDevice:d])) _edges[0] = MPSImageEdgeModeClamp, [self _apxWindow:w by:h values:f];
  return self;
}
// Each level is every other pixel of the filtered level before it. Two textures: the first level is copied before that. UNDOCUMENTED
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to {
  Source s = {from, 0, 0, 0, _edges[0], 0};
  long kw = (long)_w, kh = (long)_h;
  NSData *weights = _values;
  Band band = weighted(weights, kw, kh, 0);
  return ^const char * {
    const char *why = same_memory(from, 0, to, 0) ? NULL : filter(s, to, 0, MPSRectNoClip, (Around){0}, pixels(^F4(F4 c) { return c; }));
    for (int l = 1; l < to->levels && !why; l++) {
      long w = apxg_mip(to->width, (unsigned)l), h = apxg_mip(to->height, (unsigned)l);
      Around a = around(kw, kh);
      for (long z = 0; z < planes(to, l) && !why; z++) {
        Source before = {to, 0, 0, z, s.edge, l - 1};
        const Source *source = &before;
        if (!in_bands(h, 16, ^bool(long y, long n) {
          long wide = 2 * w + kw, high = kh;
          F4 *in = aligned_alloc(16, (size_t)(wide * high) * 16), *out = aligned_alloc(16, (size_t)(2 * w) * 16);
          for (long r = 0; r < n && in && out; r++) {
            for (long k = 0; k < high; k++) get_row(source, -a.left, 2 * (y + r) - a.up + k, wide, in + k * wide);
            band(in + a.up * wide + a.left, wide, 2 * w, 1, out);
            for (long x = 0; x < w; x++) put(to, l, x, y + r, z, out[2 * x]);
          }
          bool ok = in && out;
          free(in), free(out);
          return ok;
        })) why = NO_MEMORY;
      }
    }
    return why;
  };
}
@end
@implementation MPSImageGaussianPyramid
@end

// ---- Neighbours ----
@implementation MPSImageConvolution
WINDOW
- (instancetype)initWithDevice:(id<MTLDevice>)d kernelWidth:(NSUInteger)w kernelHeight:(NSUInteger)h weights:(const float *)f {
  if ((self = [super initWithDevice:d])) [self _apxWindow:w by:h values:f];
  return self;
}
- (float)bias { return _a; }
- (void)setBias:(float)b { _a = b; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  if (!_values) ApxMetalMisuse(@"MPSImageConvolution: there are no weights");
  return weighted(_values, (long)_w, (long)_h, _a);
}
@end
@implementation MPSImageLaplacian
- (instancetype)initWithDevice:(id<MTLDevice>)d {
  if ((self = [super initWithDevice:d])) [self _apxWindow:3 by:3 values:(float[]){0, 1, 0, 1, -4, 1, 0, 1, 0}];
  return self;
}
- (float)bias { return _a; }
- (void)setBias:(float)b { _a = b; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to { return weighted(_values, 3, 3, _a); }
@end
@implementation MPSImageBox
WINDOW
- (instancetype)initWithDevice:(id<MTLDevice>)d kernelWidth:(NSUInteger)w kernelHeight:(NSUInteger)h {
  if ((self = [super initWithDevice:d])) [self _apxWindow:w by:h values:NULL];
  return self;
}
- (float)_apxAt:(long)i of:(long)n { return 1; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  long w = (long)_w, h = (long)_h;
  if (!w) ApxMetalMisuse(@"MPSImageBox: a filter without a size");
  return separable(normalized(w, ^(long i) { return [self _apxAt:i of:w]; }), normalized(h, ^(long i) { return [self _apxAt:i of:h]; }), SUM);
}
@end
@implementation MPSImageTent
- (float)_apxAt:(long)i of:(long)n { return (float)(i <= n / 2 ? i + 1 : n - i); }
@end
@implementation MPSImageGaussianBlur
- (instancetype)initWithDevice:(id<MTLDevice>)d sigma:(float)sigma {
  if (!(self = [super initWithDevice:d])) return nil;
  _a = sigma > 0 ? MIN(sigma, 1000.0f) : 0;
  NSUInteger w = 2 * (NSUInteger)ceilf(3 * _a) + 1;
  [self _apxWindow:w by:w values:NULL];
  return self;
}
- (float)sigma { return _a; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  if (!_w) ApxMetalMisuse(@"MPSImageGaussianBlur: a filter without a sigma");
  long middle = (long)_w / 2;
  float s = _a;
  NSData *line = normalized((long)_w, ^(long i) { return s > 0 ? expf(-(float)((i - middle) * (i - middle)) / (2 * s * s)) : 1; });
  return separable(line, line, SUM);
}
@end
@implementation MPSImageSobel
- (instancetype)initWithDevice:(id<MTLDevice>)d { return [self initWithDevice:d linearGrayColorTransform:GRAY]; }
- (instancetype)initWithDevice:(id<MTLDevice>)d linearGrayColorTransform:(const float *)t {
  if ((self = [super initWithDevice:d])) _values = [NSData dataWithBytes:t ?: GRAY length:12], _w = _h = 3;
  return self;
}
- (const float *)colorTransform { return _values.bytes; }
// UNDOCUMENTED: the length of the two differences, each with the weights 1, 2, 1; alpha stays
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  NSData *values = _values;
  bool one = to->format->comps == 1 && from->format->comps > 1;
  return ^(const F4 *in, long row, long w, long h, F4 *out) {
    const float *t = values.bytes;
    for (long y = 0; y < h; y++) for (long x = 0; x < w; x++) {
      const F4 *p = in + y * row + x, *u = p - row, *d = p + row;
      F4 across = u[1] + 2 * p[1] + d[1] - u[-1] - 2 * p[-1] - d[-1], down = d[-1] + 2 * d[0] + d[1] - u[-1] - 2 * u[0] - u[1];
      if (one) { across[0] = gray(across, t), down[0] = gray(down, t); }
      F4 v = __builtin_elementwise_sqrt(across * across + down * down);
      v[3] = p[0][3];
      out[y * w + x] = v;
    }
  };
}
@end
@implementation MPSImageMedian
+ (NSUInteger)minKernelDiameter { return 3; }
+ (NSUInteger)maxKernelDiameter { return 9; }  // UNDOCUMENTED, both; so a larger one works too, only slowly
- (instancetype)initWithDevice:(id<MTLDevice>)d kernelDiameter:(NSUInteger)n {
  if ((self = [super initWithDevice:d])) [self _apxWindow:n by:n values:NULL];
  return self;
}
- (NSUInteger)kernelDiameter { return _w; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  if (!_w) ApxMetalMisuse(@"MPSImageMedian: a filter without a size");
  if (!apxg_fixed(from->format) || from->format->bytes > from->format->comps + (from->format->comps == 3)) ApxMetalMisuse(@"MPSImageMedian: images of 8 bits or less for a colour");
  long r = (long)_w / 2, half = (long)(_w * _w) / 2;
  bool curved = from->format->srgb;  // the order is the same, but the steps are the format's
  return ^(const F4 *in, long row, long w, long h, F4 *out) {
#define STEP(v) (uint8_t)((k < 3 && curved ? apxg_to_srgb(v) : (v)) * 255 + 0.5f)
    for (int k = 0; k < 4; k++) for (long y = 0; y < h; y++) {  // the counts of a window that moves along the row
      uint32_t counts[256] = {0};
      for (long j = -r; j <= r; j++) for (long i = -r; i < r; i++) counts[STEP(in[(y + j) * row + i][k])]++;
      for (long x = 0; x < w; x++) {
        for (long j = -r; j <= r; j++) counts[STEP(in[(y + j) * row + x + r][k])]++;
        long seen = 0;
        int v = 0;
        while ((seen += counts[v]) <= half) v++;
        out[y * w + x][k] = k < 3 && curved ? apxg_from_srgb(gx_byte[v]) : gx_byte[v];
        for (long j = -r; j <= r; j++) counts[STEP(in[(y + j) * row + x - r][k])]--;
      }
    }
  };
}
@end
@implementation MPSImageAreaMax
WINDOW
- (instancetype)initWithDevice:(id<MTLDevice>)d kernelWidth:(NSUInteger)w kernelHeight:(NSUInteger)h {
  if ((self = [super initWithDevice:d])) [self _apxWindow:w by:h values:NULL];
  return self;
}
- (Source)_apxSource:(const GxTexture *)t { Source s = [super _apxSource:t]; s.edge = MPSImageEdgeModeClamp; return s; }
- (Join)_apxJoin { return MOST; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  if (!_w) ApxMetalMisuse(@"MPSImageAreaMax: a filter without a size");
  return separable([NSMutableData dataWithLength:_w * 4], [NSMutableData dataWithLength:_h * 4], [self _apxJoin]);
}
@end
@implementation MPSImageAreaMin
- (Join)_apxJoin { return LEAST; }
@end
@implementation MPSImageDilate
WINDOW
- (instancetype)initWithDevice:(id<MTLDevice>)d kernelWidth:(NSUInteger)w kernelHeight:(NSUInteger)h values:(const float *)f {
  if ((self = [super initWithDevice:d])) [self _apxWindow:w by:h values:f];
  return self;
}
- (Source)_apxSource:(const GxTexture *)t { Source s = [super _apxSource:t]; s.edge = MPSImageEdgeModeClamp; return s; }
- (float)_apxSign { return -1; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  if (!_values) ApxMetalMisuse(@"MPSImageDilate: there are no values");
  NSData *values = _values;
  long kw = (long)_w, kh = (long)_h;
  float sign = [self _apxSign];
  return ^(const F4 *in, long row, long w, long h, F4 *out) {
    const float *f = values.bytes;
    for (long j = 0; j < kh; j++) for (long i = 0; i < kw; i++) {
      float v = i == kw / 2 && j == kh / 2 ? 0 : sign * f[j * kw + i];
      for (long y = 0; y < h; y++) {
        const F4 *p = in + (y + j - kh / 2) * row + i - kw / 2;
        F4 *to = out + y * w;
        if (!i && !j) for (long x = 0; x < w; x++) to[x] = p[x] + v;
        else if (sign < 0) for (long x = 0; x < w; x++) to[x] = __builtin_elementwise_max(to[x], p[x] + v);
        else for (long x = 0; x < w; x++) to[x] = __builtin_elementwise_min(to[x], p[x] + v);
      }
    }
  };
}
@end
@implementation MPSImageErode
- (float)_apxSign { return 1; }
@end

// ---- Single pixels ----
// UNDOCUMENTED: into a texture with more colours the result goes as a gray without transparency; a source of one colour is taken as it is.
static Band threshold(MPSKernel *k, const GxTexture *from, float (^of)(float v)) {
  NSData *values = k->_values;
  bool one = from->format->comps == 1;
  return pixels(^F4(F4 c) { float v = of(one ? c[0] : gray(c, values.bytes)); return (F4){v, v, v, 1}; });
}
#define THRESHOLD(name, result) \
@implementation MPSImageThreshold##name \
- (instancetype)_apxInitWith:(id<MTLDevice>)d value:(float)t maximum:(float)m gray:(const float *)f __attribute__((objc_method_family(init))) { \
  if ((self = [super initWithDevice:d])) _a = t, _b = m, _values = [NSData dataWithBytes:f ?: GRAY length:12]; \
  return self; \
} \
- (float)thresholdValue { return _a; } \
- (const float *)transform { return _values.bytes; } \
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to { \
  if (!_values) ApxMetalMisuse(@"MPSImageThreshold" #name @": a filter without a threshold"); \
  float t = _a, m = _b; \
  (void)m; \
  return threshold(self, from, ^float(float v) { return result; }); \
}
#define THRESHOLD_ONE(name, result) THRESHOLD(name, result) \
- (instancetype)initWithDevice:(id<MTLDevice>)d thresholdValue:(float)t linearGrayColorTransform:(const float *)f { return [self _apxInitWith:d value:t maximum:0 gray:f]; } \
@end
#define THRESHOLD_TWO(name, result) THRESHOLD(name, result) \
- (float)maximumValue { return _b; } \
- (instancetype)initWithDevice:(id<MTLDevice>)d thresholdValue:(float)t maximumValue:(float)m linearGrayColorTransform:(const float *)f { return [self _apxInitWith:d value:t maximum:m gray:f]; } \
@end
THRESHOLD_TWO(Binary, v > t ? m : 0)
THRESHOLD_TWO(BinaryInverse, v > t ? 0 : m)
THRESHOLD_ONE(Truncate, v > t ? t : v)
THRESHOLD_ONE(ToZero, v > t ? v : 0)
THRESHOLD_ONE(ToZeroInverse, v > t ? 0 : v)
@implementation MPSImageConversion
- (instancetype)initWithDevice:(id<MTLDevice>)d srcAlpha:(MPSAlphaType)from destAlpha:(MPSAlphaType)to backgroundColor:(CGFloat *)back conversionInfo:(CGColorConversionInfoRef)info {
  if (info) apx_gap("MPSImageConversion: another colour space");
  if (!(self = [super initWithDevice:d])) return nil;
  _alphas[0] = from, _alphas[1] = to;
  if (back) _least = (F4){(float)back[0], (float)back[1], (float)back[2], 1};
  return self;
}
- (MPSAlphaType)sourceAlpha { return _alphas[0]; }
- (MPSAlphaType)destinationAlpha { return _alphas[1]; }
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to {
  MPSAlphaType a = _alphas[0], b = _alphas[1];
  F4 back = _least;  // UNDOCUMENTED: what an image without alpha is laid over; black when none is given
  return pixels(^F4(F4 c) {
    float alpha = a == MPSAlphaTypeAlphaIsOne ? 1 : c[3];
    if (a == MPSAlphaTypeNonPremultiplied) c *= alpha;
    c[3] = alpha;
    if (b == MPSAlphaTypeAlphaIsOne) { c += back * (1 - alpha); c[3] = 1; }
    else if (b == MPSAlphaTypeNonPremultiplied) { if (alpha > 0) c /= alpha; c[3] = alpha; }
    return c;
  });
}
@end

// ---- Two images ----
@implementation MPSBinaryImageKernel
- (MPSOffset)primaryOffset { return _at[0]; }
- (void)setPrimaryOffset:(MPSOffset)o { _at[0] = o; }
- (MPSOffset)secondaryOffset { return _at[1]; }
- (void)setSecondaryOffset:(MPSOffset)o { _at[1] = o; }
- (MPSImageEdgeMode)primaryEdgeMode { return _edges[0]; }
- (void)setPrimaryEdgeMode:(MPSImageEdgeMode)m { _edges[0] = m; }
- (MPSImageEdgeMode)secondaryEdgeMode { return _edges[1]; }
- (void)setSecondaryEdgeMode:(MPSImageEdgeMode)m { _edges[1] = m; }
- (MTLRegion)clipRect { return _clip; }
- (void)setClipRect:(MTLRegion)r { _clip = r; }
- (F4 (^)(F4 a, F4 b))_apxJoin { ApxMetalMisuse(@"MPSBinaryImageKernel: one of its subclasses is to be used"); }
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)b primaryTexture:(id<MTLTexture>)first secondaryTexture:(id<MTLTexture>)second destinationTexture:(id<MTLTexture>)to {
  Source one = {readable(first), _at[0].x, _at[0].y, _at[0].z, _edges[0], 0}, two = {readable(second), _at[1].x, _at[1].y, _at[1].z, _edges[1], 0};
  const GxTexture *into = writable(to);
  F4 (^join)(F4, F4) = [self _apxJoin];
  MTLRegion clip = _clip;
  long sx[2], sy[2];
  for (int k = 0; k < 2; k++) sx[k] = (long)MIN(_strides[k].width, 1ul << 20), sy[k] = (long)MIN(_strides[k].height, 1ul << 20);
  long ax = sx[0], bx = sx[1], ay = sy[0], by = sy[1];
  ApxEncode(b, @[first, second, to], ^const char * {
    Box box = meet_level(clip, into, 0);
    if (box.w <= 0 || box.h <= 0 || box.d <= 0) return NULL;
    Source s[2] = {one, two};
    GxTexture copies[2];
    void *memory[2];
    bool failed = false;
    for (int k = 0; k < 2; k++) memory[k] = apart(&s[k], &copies[k], into, 0, &failed);
    const Source *from = s;
    for (long z = 0; z < box.d && !failed; z++) {
      s[0].z = one.z + z, s[1].z = two.z + z;
      failed = !in_bands(box.h, 32, ^bool(long y, long n) {
        F4 *line = aligned_alloc(16, (size_t)box.w * 32), *other = line + box.w;
        for (long r = y; r < y + n && line; r++) {
          if (ax == 1) get_row(from, from->x, from->y + r * ay, box.w, line); else for (long x = 0; x < box.w; x++) get_row(from, from->x + x * ax, from->y + r * ay, 1, line + x);
          if (bx == 1) get_row(from + 1, from[1].x, from[1].y + r * by, box.w, other); else for (long x = 0; x < box.w; x++) get_row(from + 1, from[1].x + x * bx, from[1].y + r * by, 1, other + x);
          for (long x = 0; x < box.w; x++) put(into, 0, box.x + x, box.y + r, box.z + z, join(line[x], other[x]));
        }
        bool ok = line != NULL;
        free(line);
        return ok;
      });
    }
    free(memory[0]), free(memory[1]);
    return failed ? NO_MEMORY : NULL;
  });
}
- (BOOL)encodeToCommandBuffer:(id<MTLCommandBuffer>)b primaryTexture:(id<MTLTexture>)first inPlaceSecondaryTexture:(id<MTLTexture> __strong *)second fallbackCopyAllocator:(MPSCopyAllocator)block {
  [self encodeToCommandBuffer:b primaryTexture:first secondaryTexture:*second destinationTexture:*second];
  return YES;
}
- (BOOL)encodeToCommandBuffer:(id<MTLCommandBuffer>)b inPlacePrimaryTexture:(id<MTLTexture> __strong *)first secondaryTexture:(id<MTLTexture>)second fallbackCopyAllocator:(MPSCopyAllocator)block {
  [self encodeToCommandBuffer:b primaryTexture:*first secondaryTexture:second destinationTexture:*first];
  return YES;
}
- (MPSRegion)primarySourceRegionForDestinationSize:(MTLSize)size { return region(_at[0], _clip, size, (Around){0}); }
- (MPSRegion)secondarySourceRegionForDestinationSize:(MTLSize)size { return region(_at[1], _clip, size, (Around){0}); }
@end
// UNDOCUMENTED: the scales come first, the bias after the operation, the limits last; a stride of 0 takes the same pixel for all.
@implementation MPSImageArithmetic
- (instancetype)initWithDevice:(id<MTLDevice>)d {
  if ((self = [super initWithDevice:d])) _a = _b = 1, _d = -FLT_MAX, _e = FLT_MAX, _strides[0] = _strides[1] = MTLSizeMake(1, 1, 1);
  return self;
}
#define NUMBER(name, set, where) - (float)name { return where; } \
- (void)set:(float)v { where = v; }
NUMBER(primaryScale, setPrimaryScale, _a)
NUMBER(secondaryScale, setSecondaryScale, _b)
NUMBER(bias, setBias, _c)
NUMBER(minimumValue, setMinimumValue, _d)
NUMBER(maximumValue, setMaximumValue, _e)
- (MTLSize)primaryStrideInPixels { return _strides[0]; }
- (void)setPrimaryStrideInPixels:(MTLSize)s { _strides[0] = s; }
- (MTLSize)secondaryStrideInPixels { return _strides[1]; }
- (void)setSecondaryStrideInPixels:(MTLSize)s { _strides[1] = s; }
@end
#define ARITHMETIC(name, result) @implementation MPSImage##name \
- (F4 (^)(F4 a, F4 b))_apxJoin { \
  float one = _a, two = _b, bias = _c, least = _d, most = _e; \
  return ^F4(F4 a, F4 b) { \
    a *= one, b *= two; \
    return __builtin_elementwise_min(__builtin_elementwise_max((result) + bias, (F4){least, least, least, least}), (F4){most, most, most, most}); \
  }; \
} \
@end
ARITHMETIC(Add, a + b)
ARITHMETIC(Subtract, a - b)
ARITHMETIC(Multiply, a * b)
ARITHMETIC(Divide, a / b)

// ---- Sums ----
// The sum of what is above and to the left, without the row and the column of the pixel itself: the size of the rectangle is the pixel's position.
static const char *integral(Source s, const GxTexture *to, MTLRegion clip, bool squares) {
  Box b = meet_level(clip, to, 0);
  if (b.w <= 0 || b.h <= 0 || b.d <= 0) return NULL;
  GxTexture copy;
  bool failed = false;
  void *memory = apart(&s, &copy, to, 0, &failed);
  double *above = calloc((size_t)b.w * 4, sizeof(double));  // the last row of sums
  for (long z = 0; z < b.d && above && !failed; z++) for (long y = 0; y < b.h; y++) {
    double line[4] = {0};
    if (!y) memset(above, 0, (size_t)b.w * 4 * sizeof(double));
    long row = y ? place(s.y + y - 1, s.t->height, s.edge) : -1;
    for (long x = 0; x < b.w; x++) {
      long column = x && row >= 0 ? place(s.x + x - 1, s.t->width, s.edge) : -1;
      GxColor c, o;
      if (column >= 0) get(s.t, 0, column, row, MAX(0l, MIN(s.z + z, planes(s.t, 0) - 1)), &c);
      for (int k = 0; k < 4; k++) {
        double v = column < 0 ? 0 : s.t->format->cls == GX_FLOAT ? (double)c.f[k] : s.t->format->cls == GX_UINT ? (double)c.u[k] : (double)c.i[k];
        line[k] += squares ? v * v : v;
        v = above[x * 4 + k] += line[k];
        if (to->format->cls == GX_FLOAT) o.f[k] = (float)v; else if (to->format->cls == GX_UINT) o.u[k] = (uint32_t)(int64_t)fmax(-0x1p62, fmin(v, 0x1p62)); else o.i[k] = (int32_t)(int64_t)fmax(-0x1p62, fmin(v, 0x1p62));
      }
      apxg_store(to->format, apxg_texel(to, 0, (uint32_t)(b.x + x), (uint32_t)(b.y + y), (uint32_t)(b.z + z), 0), &o);
    }
  }
  failed |= !above;
  free(above), free(memory);
  return failed ? NO_MEMORY : NULL;
}
@implementation MPSImageIntegral
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to { Source s = [self _apxSource:from]; MTLRegion clip = _clip; return ^{ return integral(s, to, clip, false); }; }
@end
@implementation MPSImageIntegralOfSquares
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to { Source s = [self _apxSource:from]; MTLRegion clip = _clip; return ^{ return integral(s, to, clip, true); }; }
@end

// ---- Histograms: for each colour the counts of all entries, 32 bits each, red first (UNDOCUMENTED) ----
static int colours(const GxFormat *f, const MPSImageHistogramInfo *i) { return f->comps < 4 ? f->comps : i->histogramForAlpha ? 4 : 3; }
static long entry(float v, const MPSImageHistogramInfo *i, int k) {  // UNDOCUMENTED: the nearest entry
  float least = i->minPixelValue[k], most = i->maxPixelValue[k], at = most > least ? (v - least) / (most - least) : 0;
  return (long)((at > 0 ? at < 1 ? at : 1 : 0) * (float)(i->numberOfHistogramEntries - 1) + 0.5f);
}
static void look(const MPSImageHistogramInfo *i) {
  if (!i || !i->numberOfHistogramEntries || i->numberOfHistogramEntries > 1 << 20) ApxMetalMisuse(@"MPSImageHistogram: a histogram without entries, or with too many");
}
static uint32_t *counts_of(id<MTLBuffer> b, NSUInteger offset, size_t size) {
  if (!b || offset & 3 || offset > b.length || size > b.length - offset) ApxMetalMisuse(@"MPSImageHistogram: the buffer has no room for the histogram there");
  return (uint32_t *)(void *)(((ApxBuffer *)b)->_bytes + offset);
}
@implementation MPSImageHistogram
- (instancetype)initWithDevice:(id<MTLDevice>)d histogramInfo:(const MPSImageHistogramInfo *)i {
  look(i);
  if ((self = [super initWithDevice:d])) _info = *i, _flag = YES;
  return self;
}
- (MTLRegion)clipRectSource { return _from; }
- (void)setClipRectSource:(MTLRegion)r { _from = r; }
- (BOOL)zeroHistogram { return _flag; }
- (void)setZeroHistogram:(BOOL)z { _flag = z; }
- (vector_float4)minPixelThresholdValue { return _least; }
- (void)setMinPixelThresholdValue:(vector_float4)v { _least = v; }
- (MPSImageHistogramInfo)histogramInfo { return _info; }
- (size_t)histogramSizeForSourceFormat:(MTLPixelFormat)f {
  const GxFormat *g = apxg_format((int)f);
  return g ? (size_t)colours(g, &_info) * _info.numberOfHistogramEntries * 4 : 0;
}
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)b sourceTexture:(id<MTLTexture>)from histogram:(id<MTLBuffer>)h histogramOffset:(NSUInteger)offset {
  look(&_info);
  const GxTexture *t = readable(from);
  MPSImageHistogramInfo info = _info;
  int n = colours(t->format, &info);
  size_t each = info.numberOfHistogramEntries, size = (size_t)n * each * 4;
  uint32_t *to = counts_of(h, offset, size);
  MTLRegion clip = _from;
  F4 least = _least;  // UNDOCUMENTED: a colour below its threshold is not counted, where the threshold is more than 0
  BOOL zero = _flag;
  ApxEncode(b, @[from, h], ^const char * {
    if (zero) memset(to, 0, size);
    Box box = meet_level(clip, t, 0);
    if (box.w <= 0 || box.h <= 0) return NULL;
    os_unfair_lock_t lock = &(os_unfair_lock){0};
    return in_bands(box.h, 64, ^bool(long y, long rows) {
      F4 *line = aligned_alloc(16, (size_t)box.w * 16);
      uint32_t *mine = calloc(1, size);
      bool ok = line && mine;
      for (long r = y; r < y + rows && ok; r++) {
        get_row(&(Source){t, 0, 0, box.z, MPSImageEdgeModeClamp, 0}, box.x, box.y + r, box.w, line);
        for (long x = 0; x < box.w; x++) for (int k = 0; k < n; k++) if (!(least[k] > 0) || line[x][k] >= least[k]) mine[(size_t)k * each + (size_t)entry(line[x][k], &info, k)]++;
      }
      if (ok) { os_unfair_lock_lock(lock); for (size_t i = 0; i < size / 4; i++) to[i] += mine[i]; os_unfair_lock_unlock(lock); }
      free(line), free(mine);
      return ok;
    }) ? NULL : NO_MEMORY;
  });
}
@end
// The part of all pixels that each entry and those before it have. `total` 0: all 0.
static void shares(const uint32_t *counts, size_t n, float *to) {
  double all = 0, sum = 0;
  for (size_t i = 0; i < n; i++) all += counts[i];
  for (size_t i = 0; i < n; i++) sum += counts[i], to[i] = all > 0 ? (float)(sum / all) : 0;
}
static Band curved(MPSKernel *k, const GxTexture *from) {
  if (!k->_curve) ApxMetalMisuse(@"MPSImageHistogram: encodeTransform… comes before the image");
  NSMutableData *curve = k->_curve;
  MPSImageHistogramInfo info = k->_info;
  int n = MIN(colours(from->format, &info), 4);
  return pixels(^F4(F4 c) {
    const float *f = curve.bytes;
    for (int i = 0; i < n; i++) c[i] = f[(size_t)i * info.numberOfHistogramEntries + (size_t)entry(c[i], &info, i)];
    return c;
  });
}
@implementation MPSImageHistogramEqualization
- (instancetype)initWithDevice:(id<MTLDevice>)d histogramInfo:(const MPSImageHistogramInfo *)i { look(i); if ((self = [super initWithDevice:d])) _info = *i; return self; }
- (MPSImageHistogramInfo)histogramInfo { return _info; }
- (void)encodeTransformToCommandBuffer:(id<MTLCommandBuffer>)b sourceTexture:(id<MTLTexture>)from histogram:(id<MTLBuffer>)h histogramOffset:(NSUInteger)offset {
  look(&_info);
  MPSImageHistogramInfo info = _info;
  int n = colours(readable(from)->format, &info);
  size_t each = info.numberOfHistogramEntries;
  const uint32_t *counts = counts_of(h, offset, (size_t)n * each * 4);
  NSMutableData *curve = _curve = [NSMutableData dataWithLength:each * 16];
  ApxEncode(b, @[from, h], ^const char * {
    float *f = curve.mutableBytes;
    for (int k = 0; k < n; k++) {
      shares(counts + (size_t)k * each, each, f + (size_t)k * each);
      for (size_t i = 0; i < each; i++) f[(size_t)k * each + i] = info.minPixelValue[k] + f[(size_t)k * each + i] * (info.maxPixelValue[k] - info.minPixelValue[k]);
    }
    return NULL;
  });
}
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to { return curved(self, from); }
@end
@implementation MPSImageHistogramSpecification
- (instancetype)initWithDevice:(id<MTLDevice>)d histogramInfo:(const MPSImageHistogramInfo *)i { look(i); if ((self = [super initWithDevice:d])) _info = *i; return self; }
- (MPSImageHistogramInfo)histogramInfo { return _info; }
- (void)encodeTransformToCommandBuffer:(id<MTLCommandBuffer>)b sourceTexture:(id<MTLTexture>)from sourceHistogram:(id<MTLBuffer>)h sourceHistogramOffset:(NSUInteger)offset
                      desiredHistogram:(id<MTLBuffer>)wanted desiredHistogramOffset:(NSUInteger)other {
  look(&_info);
  MPSImageHistogramInfo info = _info;
  int n = colours(readable(from)->format, &info);
  size_t each = info.numberOfHistogramEntries, size = (size_t)n * each * 4;
  const uint32_t *counts = counts_of(h, offset, size), *wish = counts_of(wanted, other, size);
  NSMutableData *curve = _curve = [NSMutableData dataWithLength:each * 16];
  ApxEncode(b, @[from, h, wanted], ^const char * {
    float *share = malloc(each * 8), *goal = share + each;
    if (!share) return NO_MEMORY;
    for (int k = 0; k < n; k++) {
      shares(counts + (size_t)k * each, each, share);
      shares(wish + (size_t)k * each, each, goal);
      for (size_t i = 0, at = 0; i < each; i++) {  // the first entry up to which at least as many are wanted as there are
        while (at + 1 < each && goal[at] < share[i]) at++;
        ((float *)curve.mutableBytes)[(size_t)k * each + i] = info.minPixelValue[k] + (info.maxPixelValue[k] - info.minPixelValue[k]) * (each > 1 ? (float)at / (float)(each - 1) : 0);
      }
    }
    free(share);
    return NULL;
  });
}
- (Band)_apxBand:(const GxTexture *)from to:(const GxTexture *)to { return curved(self, from); }
@end

// ---- Statistics ----
typedef struct { F4 least, most; double sum[4], squares[4]; } Told;
static void add(Told *t, F4 v) {
  t->least = __builtin_elementwise_min(t->least, v), t->most = __builtin_elementwise_max(t->most, v);
  for (int k = 0; k < 4; k++) t->sum[k] += v[k], t->squares[k] += (double)v[k] * v[k];
}
static const Told NOTHING = {{FLT_MAX, FLT_MAX, FLT_MAX, FLT_MAX}, {-FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX}, {0}, {0}};
// What the rows, or the columns, or (both) all pixels of a part tell. to: one for each, or one.
static bool tell(const GxTexture *t, Box b, bool across, bool down, Told *to) {
  F4 *line = aligned_alloc(16, (size_t)b.w * 16);
  if (!line) return false;
  for (long k = 0; k < (across && down ? 1 : across ? b.h : b.w); k++) to[k] = NOTHING;
  for (long y = 0; y < b.h; y++) {
    get_row(&(Source){t, 0, 0, b.z, MPSImageEdgeModeClamp, 0}, b.x, b.y + y, b.w, line);
    for (long x = 0; x < b.w; x++) add(&to[across && down ? 0 : across ? y : x], line[x]);
  }
  free(line);
  return true;
}
static F4 told(const Told *t, int which, double n) {  // 0 least, 1 most, 2 sum, 3 mean, 4 variance
  if (which < 2) return which ? t->most : t->least;
  F4 v;
  for (int k = 0; k < 4; k++) { double mean = t->sum[k] / n; v[k] = (float)(which == 2 ? t->sum[k] : which == 3 ? mean : MAX(0.0, t->squares[k] / n - mean * mean)); }
  return v;
}
// `which`: what goes into the first and the second pixel; -1: nothing. They stand at the origin of clipRect.
static const char *(^statistics(MPSKernel *k, const GxTexture *from, const GxTexture *to, int first, int second))(void) {
  MTLRegion part = k->_from, clip = k->_clip;
  return ^const char * {
    Box b = meet_level(part, from, 0), c = meet_level(clip, to, 0);
    if (b.w <= 0 || b.h <= 0 || c.w <= 0 || c.h <= 0) return NULL;
    Told t;
    if (!tell(from, b, true, true, &t)) return NO_MEMORY;
    double n = (double)b.w * (double)b.h;
    put(to, 0, c.x, c.y, c.z, told(&t, first, n));
    if (second >= 0 && c.w > 1) put(to, 0, c.x + 1, c.y, c.z, told(&t, second, n));
    return NULL;
  };
}
#define PART - (MTLRegion)clipRectSource { return _from; } \
- (void)setClipRectSource:(MTLRegion)r { _from = r; } \
- (MPSRegion)sourceRegionForDestinationSize:(MTLSize)size {  /* all of the part, however little is written */ \
  return (MPSRegion){{_from.origin.x, _from.origin.y, _from.origin.z}, {_from.size.width, _from.size.height, _from.size.depth}}; \
}
#define STATISTICS(name, first, second) @implementation MPSImageStatistics##name \
PART \
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to { return statistics(self, from, to, first, second); } \
@end
STATISTICS(MinAndMax, 0, 1)
STATISTICS(MeanAndVariance, 3, 4)
STATISTICS(Mean, 3, -1)
@implementation MPSImageReduceUnary
PART
- (int)_apxWhich { ApxMetalMisuse(@"MPSImageReduceUnary: one of its subclasses is to be used"); }
- (BOOL)_apxRows { return NO; }
- (const char *(^)(void))_apxWork:(const GxTexture *)from to:(const GxTexture *)to {
  MTLRegion part = _from, clip = _clip;
  bool rows = [self _apxRows];
  int which = [self _apxWhich];
  return ^const char * {  // a row becomes one pixel of a column, and a column one of a row
    Box b = meet_level(part, from, 0), c = meet_level(clip, to, 0);
    long n = rows ? b.h : b.w;
    if (b.w <= 0 || b.h <= 0 || c.w <= 0 || c.h <= 0) return NULL;
    Told *t = aligned_alloc(16, (size_t)n * sizeof(Told));
    if (!t || !tell(from, b, rows, !rows, t)) { free(t); return NO_MEMORY; }
    for (long k = 0; k < MIN(n, rows ? c.h : c.w); k++) put(to, 0, c.x + (rows ? 0 : k), c.y + (rows ? k : 0), c.z, told(&t[k], which, rows ? (double)b.w : (double)b.h));
    free(t);
    return NULL;
  };
}
@end
#define REDUCE(name, rows, which) @implementation MPSImageReduce##name \
- (int)_apxWhich { return which; } \
- (BOOL)_apxRows { return rows; } \
@end
REDUCE(RowMin, YES, 0)
REDUCE(RowMax, YES, 1)
REDUCE(RowSum, YES, 2)
REDUCE(RowMean, YES, 3)
REDUCE(ColumnMin, NO, 0)
REDUCE(ColumnMax, NO, 1)
REDUCE(ColumnSum, NO, 2)
REDUCE(ColumnMean, NO, 3)

// ---- Matrices ----
static size_t size_of(MPSDataType t) { return (t & 0xffff) / 8; }
@implementation MPSMatrixDescriptor { NSUInteger _matrixBytes; }
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns matrices:(NSUInteger)n rowBytes:(NSUInteger)row matrixBytes:(NSUInteger)bytes dataType:(MPSDataType)t {
  MPSMatrixDescriptor *d = [self new];
  d->_rows = rows, d->_columns = columns, d->_matrices = n, d->_rowBytes = row, d->_matrixBytes = bytes, d->_dataType = t;
  return d;
}
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns rowBytes:(NSUInteger)row dataType:(MPSDataType)t {
  return [self matrixDescriptorWithRows:rows columns:columns matrices:1 rowBytes:row matrixBytes:0 dataType:t];
}
+ (instancetype)matrixDescriptorWithDimensions:(NSUInteger)rows columns:(NSUInteger)columns rowBytes:(NSUInteger)row dataType:(MPSDataType)t {
  return [self matrixDescriptorWithRows:rows columns:columns rowBytes:row dataType:t];
}
+ (size_t)rowBytesForColumns:(NSUInteger)columns dataType:(MPSDataType)t { return (columns * size_of(t) + 15) & ~15ul; }  // UNDOCUMENTED: a multiple of 16
+ (size_t)rowBytesFromColumns:(NSUInteger)columns dataType:(MPSDataType)t { return [self rowBytesForColumns:columns dataType:t]; }
- (NSUInteger)matrixBytes { return _matrixBytes ?: _rows * _rowBytes; }
@end
@implementation MPSMatrix
- (instancetype)initWithBuffer:(id<MTLBuffer>)b descriptor:(MPSMatrixDescriptor *)d { return [self initWithBuffer:b offset:0 descriptor:d]; }
- (instancetype)initWithBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset descriptor:(MPSMatrixDescriptor *)d {
  if (!(self = [super init])) return nil;
  _data = b, _offset = offset, _rows = d.rows, _columns = d.columns, _matrices = d.matrices, _rowBytes = d.rowBytes, _matrixBytes = d.matrixBytes, _dataType = d.dataType;
  size_t each = size_of(_dataType), wide, all, end;
  BOOL bad = !b || !_rows || !_columns || !_matrices || !each || _rowBytes % each || _matrixBytes % each || offset % each || __builtin_mul_overflow(_columns, each, &wide) || wide > _rowBytes ||
    __builtin_mul_overflow(_rowBytes, _rows - 1, &all) || __builtin_mul_overflow(_matrixBytes, _matrices - 1, &end) || __builtin_add_overflow(all, wide, &all) || __builtin_add_overflow(all, end, &all) ||
    offset > b.length || all > b.length - offset;
  if (bad) ApxMetalMisuse(@"MPSMatrix: the buffer is too short for the matrix, or a size of it is wrong");
  return self;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MPSMatrixDescriptor *)d {
  size_t n;
  if (__builtin_mul_overflow(MAX(d.matrixBytes, d.rows * d.rowBytes), d.matrices, &n)) n = 0;
  return [self initWithBuffer:[device newBufferWithLength:n options:MTLResourceStorageModeShared] descriptor:d];
}
- (id<MTLDevice>)device { return _data.device; }
- (void)synchronizeOnCommandBuffer:(id<MTLCommandBuffer>)b {}  // one memory for both
- (NSUInteger)resourceSize { return _data.allocatedSize; }
@end
static float number(const uint8_t *p, bool half) { if (!half) { float f; memcpy(&f, p, 4); return f; } uint16_t h; memcpy(&h, p, 2); return apxg_half_to_float(h); }
@implementation MPSMatrixMultiplication {
  BOOL _turned[2];
  NSUInteger _rows, _columns, _between;
  double _alpha, _beta;
}
- (instancetype)initWithDevice:(id<MTLDevice>)d resultRows:(NSUInteger)rows resultColumns:(NSUInteger)columns interiorColumns:(NSUInteger)n {
  return [self initWithDevice:d transposeLeft:NO transposeRight:NO resultRows:rows resultColumns:columns interiorColumns:n alpha:1 beta:0];
}
- (instancetype)initWithDevice:(id<MTLDevice>)d transposeLeft:(BOOL)left transposeRight:(BOOL)right resultRows:(NSUInteger)rows resultColumns:(NSUInteger)columns
               interiorColumns:(NSUInteger)n alpha:(double)alpha beta:(double)beta {
  if ((self = [super initWithDevice:d])) _turned[0] = left, _turned[1] = right, _rows = rows, _columns = columns, _between = n, _alpha = alpha, _beta = beta, _batchSize = NSUIntegerMax;
  return self;
}
- (instancetype)copyWithZone:(NSZone *)zone device:(id<MTLDevice>)device {
  MPSMatrixMultiplication *m = [super copyWithZone:zone device:device];
  m->_turned[0] = _turned[0], m->_turned[1] = _turned[1], m->_rows = _rows, m->_columns = _columns, m->_between = _between, m->_alpha = _alpha, m->_beta = _beta;
  m->_leftMatrixOrigin = _leftMatrixOrigin, m->_rightMatrixOrigin = _rightMatrixOrigin, m->_resultMatrixOrigin = _resultMatrixOrigin, m->_batchStart = _batchStart, m->_batchSize = _batchSize;
  return m;
}
// UNDOCUMENTED: x of an origin is a row and y a column; the batch goes to the end of the shortest of the three.
static uint8_t *corner(MPSMatrix *m, MTLOrigin o, NSUInteger rows, NSUInteger columns) {
  if (m.dataType != MPSDataTypeFloat32 && m.dataType != MPSDataTypeFloat16) ApxMetalMisuse(@"MPSMatrixMultiplication: matrices are of Float32 or Float16");
  if (o.x > m.rows || rows > m.rows - o.x || o.y > m.columns || columns > m.columns - o.y) ApxMetalMisuse(@"MPSMatrixMultiplication: a matrix is smaller than what is to be multiplied");
  return ((ApxBuffer *)m.data)->_bytes + m.offset + o.x * m.rowBytes + o.y * size_of(m.dataType);
}
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)b leftMatrix:(MPSMatrix *)left rightMatrix:(MPSMatrix *)right resultMatrix:(MPSMatrix *)result {
  if (!left || !right || !result) ApxMetalMisuse(@"MPSMatrixMultiplication: a matrix is missing");
  size_t rows = _rows, columns = _columns, n = _between;
  bool tl = _turned[0], tr = _turned[1], hl = left.dataType == MPSDataTypeFloat16, hr = right.dataType == MPSDataTypeFloat16, hc = result.dataType == MPSDataTypeFloat16;
  uint8_t *l = corner(left, _leftMatrixOrigin, tl ? n : rows, tl ? rows : n), *r = corner(right, _rightMatrixOrigin, tr ? columns : n, tr ? n : columns), *c = corner(result, _resultMatrixOrigin, rows, columns);
  size_t all = MIN(MIN(left.matrices, right.matrices), result.matrices), first = MIN(_batchStart, all), count = MIN(_batchSize, all - first);
  size_t ls = size_of(left.dataType), rs = size_of(right.dataType), cs = size_of(result.dataType), lr = left.rowBytes, rr = right.rowBytes, cr = result.rowBytes;
  size_t lm = left.matrixBytes, rm = right.matrixBytes, cm = result.matrixBytes;
  float alpha = (float)_alpha, beta = (float)_beta;
  if (!rows || !columns) return;
  ApxEncode(b, @[left.data, right.data, result.data], ^const char * {
    float *flat = malloc(MAX(n * columns, 1ul) * 4), *sums = malloc(rows * columns * 4);  // the result may be one of the two
    for (size_t m = first; m < first + count && flat && sums; m++) {
      for (size_t i = 0; i < n; i++) for (size_t j = 0; j < columns; j++) flat[i * columns + j] = number(r + m * rm + (tr ? j * rr + i * rs : i * rr + j * rs), hr);
      dispatch_apply(rows, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
        float *to = sums + i * columns;
        memset(to, 0, columns * 4);
        for (size_t k = 0; k < n; k++) {
          float v = alpha * number(l + m * lm + (tl ? k * lr + i * ls : i * lr + k * ls), hl);
          const float *from = flat + k * columns;
          for (size_t j = 0; j < columns; j++) to[j] += v * from[j];
        }
      });
      for (size_t i = 0; i < rows; i++) for (size_t j = 0; j < columns; j++) {
        uint8_t *at = c + m * cm + i * cr + j * cs;
        float v = sums[i * columns + j] + (beta != 0 ? beta * number(at, hc) : 0);
        if (hc) { uint16_t h = apxg_float_to_half(v); memcpy(at, &h, 2); } else memcpy(at, &v, 4);
      }
    }
    bool ok = flat && sums;
    free(flat), free(sums);
    return ok ? NULL : NO_MEMORY;
  });
}
@end
