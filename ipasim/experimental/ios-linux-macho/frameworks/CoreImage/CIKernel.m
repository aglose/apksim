// CIKernel and its kinds: programs of the app that run for each pixel (KernelLanguage.c), and the blend kernels that are there without one.
#import "CoreImage_Private.h"
#include "KernelLanguage.h"
#include <math.h>

CISamplerOption const kCISamplerAffineMatrix = @"affine", kCISamplerWrapMode = @"wrap", kCISamplerFilterMode = @"filter", kCISamplerColorSpace = @"color_space";
NSString *const kCISamplerWrapBlack = @"black", *const kCISamplerWrapClamp = @"clamp", *const kCISamplerFilterNearest = @"nearest", *const kCISamplerFilterLinear = @"linear";

@implementation CIFilterShape
+ (instancetype)shapeWithRect:(CGRect)r { return [[self alloc] initWithRect:r]; }
- (instancetype)initWithRect:(CGRect)r {
  if ((self = [super init])) _extent = CGRectStandardize(r);
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (CIFilterShape *)transformBy:(CGAffineTransform)m interior:(BOOL)inside {
  CGRect r = CGRectApplyAffineTransform(_extent, m);
  return [CIFilterShape shapeWithRect:inside ? CGRectMake(ceil(r.origin.x), ceil(r.origin.y), floor(CGRectGetMaxX(r)) - ceil(r.origin.x), floor(CGRectGetMaxY(r)) - ceil(r.origin.y)) : CGRectIntegral(r)];
}
- (CIFilterShape *)insetByX:(int)dx Y:(int)dy { return [CIFilterShape shapeWithRect:CGRectInset(_extent, dx, dy)]; }
- (CIFilterShape *)unionWithRect:(CGRect)r { return [CIFilterShape shapeWithRect:CGRectUnion(_extent, r)]; }
- (CIFilterShape *)unionWith:(CIFilterShape *)s { return [self unionWithRect:s.extent]; }
- (CIFilterShape *)intersectWithRect:(CGRect)r { return [CIFilterShape shapeWithRect:CGRectIntersection(_extent, r)]; }
- (CIFilterShape *)intersectWith:(CIFilterShape *)s { return [self intersectWithRect:s.extent]; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:CIFilterShape.class] && CGRectEqualToRect(_extent, ((CIFilterShape *)o).extent); }
- (NSUInteger)hash { return (NSUInteger)_extent.size.width; }
@end

@implementation CISampler {
 @package
  CIImage *_image;
  CGAffineTransform _matrix;  // from the working space to that of the image
  BOOL _nearest, _clamps;
}
+ (instancetype)samplerWithImage:(CIImage *)i { return [[self alloc] initWithImage:i options:nil]; }
+ (instancetype)samplerWithImage:(CIImage *)i options:(NSDictionary *)o { return [[self alloc] initWithImage:i options:o]; }
static NSDictionary *pairs(id key, va_list rest) {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (; key; key = va_arg(rest, id)) {
    id value = va_arg(rest, id);
    if (!value) break;
    d[key] = value;
  }
  return d;
}
+ (instancetype)samplerWithImage:(CIImage *)i keysAndValues:(id)key, ... {
  va_list v;
  va_start(v, key);
  NSDictionary *d = pairs(key, v);
  va_end(v);
  return [[self alloc] initWithImage:i options:d];
}
- (instancetype)initWithImage:(CIImage *)i keysAndValues:(id)key, ... {
  va_list v;
  va_start(v, key);
  NSDictionary *d = pairs(key, v);
  va_end(v);
  return [self initWithImage:i options:d];
}
- (instancetype)initWithImage:(CIImage *)i { return [self initWithImage:i options:nil]; }
- (instancetype)initWithImage:(CIImage *)i options:(NSDictionary *)o {
  if (!(self = [super init])) return nil;
  _image = i;
  _matrix = CGAffineTransformIdentity;
  // UNDOCUMENTED: that the six numbers move the image, so that their inverse finds its pixels.
  NSArray *m = o[kCISamplerAffineMatrix];
  if ([m isKindOfClass:NSArray.class] && m.count == 6) _matrix = CGAffineTransformInvert(CGAffineTransformMake([m[0] doubleValue], [m[1] doubleValue], [m[2] doubleValue], [m[3] doubleValue], [m[4] doubleValue], [m[5] doubleValue]));
  _nearest = [o[kCISamplerFilterMode] isEqual:kCISamplerFilterNearest];
  _clamps = [o[kCISamplerWrapMode] isEqual:kCISamplerWrapClamp];
  if (o[kCISamplerColorSpace]) apx_gap("CISampler: a color space of its own");
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (CGRect)extent { return CGRectApplyAffineTransform(_image.extent, CGAffineTransformInvert(_matrix)); }
- (CIFilterShape *)definition { return [CIFilterShape shapeWithRect:self.extent]; }
@end

// The pixels of one sampler that are needed for a tile.
typedef struct { F4 *pixels; Tile t; CGAffineTransform m; CGRect extent; BOOL nearest; } Source;
static F4 pixel(const Source *s, long x, long y) {
  x -= s->t.x, y -= s->t.y;
  return x < 0 || y < 0 || x >= s->t.w || y >= s->t.h ? (F4)0 : s->pixels[y * s->t.w + x];
}
static F4 color_at(const Source *s, double x, double y) {
  if (!s->pixels || !(fabs(x) < 1e9 && fabs(y) < 1e9)) return (F4)0;
  if (s->nearest) return pixel(s, (long)floor(x), (long)floor(y));
  x -= 0.5, y -= 0.5;
  long ix = (long)floor(x + 1e-4), iy = (long)floor(y + 1e-4);
  float fx = fmaxf((float)(x - ix), 0), fy = fmaxf((float)(y - iy), 0);
  if (fx < 1e-3f && fy < 1e-3f) return pixel(s, ix, iy);
  F4 low = pixel(s, ix, iy) * (1 - fx) + pixel(s, ix + 1, iy) * fx, high = pixel(s, ix, iy + 1) * (1 - fx) + pixel(s, ix + 1, iy + 1) * fx;
  return low * (1 - fy) + high * fy;
}
static F4 sample(void *c, int i, float x, float y) { return color_at((Source *)c + i, x, y); }
static F4 place(void *c, int i, float x, float y) {
  CGPoint p = CGPointApplyAffineTransform(CGPointMake(x, y), ((Source *)c)[i].m);
  return (F4){(float)p.x, (float)p.y, 0, 0};
}
static F4 extent_of(void *c, int i) {
  CGRect r = ((Source *)c)[i].extent;
  return (F4){(float)r.origin.x, (float)r.origin.y, (float)r.size.width, (float)r.size.height};
}
static Source source_for(CISampler *s, CGRect needed) {
  Source out = {.m = s->_matrix, .extent = s.extent, .nearest = s->_nearest};
  CIImage *i = s->_image;
  if (CGRectIsNull(needed) || CGRectIsEmpty(i.extent)) return out;
  if (s->_clamps) i = [i imageByClampingToExtent];
  CGRect r = CGRectInset(CGRectApplyAffineTransform(needed, s->_matrix), -1, -1);
  if (!s->_clamps) r = CGRectIntersection(r, CGRectInset(i.extent, -1, -1));
  if (CGRectIsNull(r)) return out;
  Tile t = apx_ci_tile(r);
  if (t.w < 1 || t.h < 1 || t.w > 16384 || t.h > 16384 || !(out.pixels = malloc((size_t)(t.w * t.h) * sizeof(F4)))) return out;
  [i _apxFill:out.pixels tile:t];
  out.t = t;
  return out;
}

@interface ApxKernelProgram : NSObject {
 @public
  ApxKernels *kernels;
}
@end
@implementation ApxKernelProgram
- (void)dealloc { apx_kernels_free(kernels); }
@end
@interface CIKernel ()
@property (atomic, readwrite) NSString *name;
@end
@implementation CIKernel {
 @package
  ApxKernelProgram *_program;
  int _index;
}
static const ApxKernelInfo *info_of(CIKernel *k) { return k->_program ? apx_kernels_info(k->_program->kernels, k->_index) : NULL; }
static int count_of(const ApxKernelInfo *k, ApxKernelType type) {
  int n = 0;
  for (int i = 0; i < k->count; i++) n += k->takes[i] == type;
  return n;
}
+ (Class)_apxKindOf:(const ApxKernelInfo *)k {
  if (k->gives == K_VEC2) return CIWarpKernel.class;
  return count_of(k, K_SAMPLER) || !count_of(k, K_PIXEL) ? CIKernel.class : CIColorKernel.class;
}
+ (BOOL)_apxTakes:(const ApxKernelInfo *)k { return YES; }
+ (NSArray<CIKernel *> *)kernelsWithString:(NSString *)text {
  NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
  char message[200];
  ApxKernelProgram *p = [ApxKernelProgram new];
  if (utf8) p->kernels = apx_kernels_read(utf8.bytes, utf8.length, message);
  if (!p->kernels) {
    if (utf8) NSLog(@"CIKernel: %s", message);
    return nil;
  }
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < apx_kernels_count(p->kernels); i++) {
    const ApxKernelInfo *info = apx_kernels_info(p->kernels, i);
    CIKernel *k = [[self _apxKindOf:info] new];
    k->_program = p, k->_index = i, k.name = @(info->name);
    [all addObject:k];
  }
  return all;
}
// The first kernel of the text that is of this kind.
+ (instancetype)kernelWithString:(NSString *)text {
  for (CIKernel *k in [CIKernel kernelsWithString:text]) {
    if (![self _apxTakes:info_of(k)]) continue;
    if ([k isKindOfClass:self]) return k;
    CIKernel *own = [self new];
    own->_program = k->_program, own->_index = k->_index, own.name = k.name;
    return own;
  }
  return nil;
}
static id no_metal(NSError **error) {
  apx_gap("CIKernel: kernels written in Metal's language");
  if (error) *error = [NSError errorWithDomain:@"CIKernel" code:1 userInfo:@{NSLocalizedDescriptionKey : @"Kernels of a Metal library cannot run here."}];
  return nil;
}
+ (instancetype)kernelWithFunctionName:(NSString *)name fromMetalLibraryData:(NSData *)data error:(NSError **)error { return no_metal(error); }
+ (instancetype)kernelWithFunctionName:(NSString *)name fromMetalLibraryData:(NSData *)data outputPixelFormat:(CIFormat)format error:(NSError **)error { return no_metal(error); }
+ (NSArray<NSString *> *)kernelNamesFromMetalLibraryData:(NSData *)data { return no_metal(NULL) ?: @[]; }
+ (NSArray<CIKernel *> *)kernelsWithMetalString:(NSString *)source error:(NSError **)error { return no_metal(error); }
- (void)setROISelector:(SEL)method {}  // the callback says the same, and is always there

// What the arguments are; nil when they do not fit. An image is taken for a sampler and the other way round.
- (NSData *)_apxValues:(NSArray *)args samplers:(NSMutableDictionary<NSNumber *, CISampler *> *)samplers {
  const ApxKernelInfo *k = info_of(self);
  if (!k || (int)args.count != k->count) return nil;
  NSMutableData *data = [NSMutableData dataWithLength:sizeof(F4) * APX_KERNEL_ARGUMENTS];
  F4 *v = data.mutableBytes;
  for (int i = 0; i < k->count; i++) {
    id a = args[(NSUInteger)i];
    ApxKernelType type = k->takes[i];
    if (type == K_SAMPLER || type == K_PIXEL) {
      if ([a isKindOfClass:CIImage.class]) a = [CISampler samplerWithImage:a];
      if (![a isKindOfClass:CISampler.class]) return nil;
      samplers[@(i)] = a;
    } else if (type == K_COLOR) {
      if (![a isKindOfClass:CIColor.class]) return nil;
      v[i] = apx_ci_color(a);
    } else if ([a isKindOfClass:NSNumber.class] && (type == K_FLOAT || type == K_INT || type == K_BOOL)) {
      v[i] = (F4)[a floatValue];
    } else if ([a isKindOfClass:CIVector.class] && (int)[a count] == (type <= K_VEC4 ? (int)type : 1)) {
      CIVector *c = a;
      v[i] = type == K_FLOAT ? (F4)(float)c.X : (F4){(float)c.X, (float)c.Y, (float)c.Z, (float)c.W};
    } else if ([a isKindOfClass:CIColor.class] && type == K_VEC4) {
      CIColor *c = a;
      v[i] = (F4){(float)c.red, (float)c.green, (float)c.blue, (float)c.alpha};
    } else return nil;
  }
  return data;
}
- (CIImage *)_apxImage:(CGRect)extent region:(CIKernelROICallback)region arguments:(NSArray *)args {
  NSMutableDictionary<NSNumber *, CISampler *> *samplers = [NSMutableDictionary dictionary];
  NSData *values = [self _apxValues:args samplers:samplers];
  if (!values) {
    NSLog(@"CIKernel %@: the arguments are not what it takes", self.name);
    return nil;
  }
  ApxKernelProgram *program = _program;
  int index = _index, count = info_of(self)->count;
  region = [region copy];
  return [CIImage _apxWithExtent:extent fill:^(F4 *out, Tile t) {
    Source sources[APX_KERNEL_ARGUMENTS] = {0};
    F4 v[APX_KERNEL_ARGUMENTS];
    memcpy(v, values.bytes, sizeof v);
    int nth = 0;
    const ApxKernelInfo *k = apx_kernels_info(program->kernels, index);
    for (int i = 0; i < count; i++) {
      CISampler *s = samplers[@(i)];
      if (!s) continue;
      CGRect here = CGRectMake(t.x, t.y, t.w, t.h);
      sources[i] = source_for(s, k->takes[i] == K_SAMPLER && region ? region(nth, here) : here);
      nth++;
    }
    ApxKernelWorld world = {sources, sample, place, extent_of};
    for (long y = 0; y < t.h; y++)
      for (long x = 0; x < t.w; x++) {
        float px = (float)(t.x + x) + 0.5f, py = (float)(t.y + y) + 0.5f;
        for (int i = 0; i < count; i++)
          if (k->takes[i] == K_PIXEL) {
            CGPoint p = CGPointApplyAffineTransform(CGPointMake(px, py), sources[i].m);
            v[i] = color_at(&sources[i], p.x, p.y);
          }
        *out++ = apx_kernel_run(program->kernels, index, v, &world, px, py);
      }
    for (int i = 0; i < count; i++) free(sources[i].pixels);
  }];
}
- (CIImage *)applyWithExtent:(CGRect)extent roiCallback:(CIKernelROICallback)callback arguments:(NSArray *)args {
  return [self _apxImage:extent region:callback arguments:args];
}
@end

@implementation CIColorKernel
+ (BOOL)_apxTakes:(const ApxKernelInfo *)k { return k->gives == K_VEC4 && !count_of(k, K_SAMPLER); }
+ (instancetype)kernelWithString:(NSString *)text { return [super kernelWithString:text]; }
- (CIImage *)applyWithExtent:(CGRect)extent arguments:(NSArray *)args { return [self _apxImage:extent region:nil arguments:args]; }
@end

@implementation CIWarpKernel
+ (BOOL)_apxTakes:(const ApxKernelInfo *)k { return k->gives == K_VEC2 && !count_of(k, K_SAMPLER) && !count_of(k, K_PIXEL); }
+ (instancetype)kernelWithString:(NSString *)text { return [super kernelWithString:text]; }
- (CIImage *)applyWithExtent:(CGRect)extent roiCallback:(CIKernelROICallback)callback inputImage:(CIImage *)image arguments:(NSArray *)args {
  CIImage *where = image ? [self _apxImage:extent region:nil arguments:args ?: @[]] : nil;  // the places, as if they were colors
  if (!where) return nil;
  CISampler *from = [CISampler samplerWithImage:image];
  callback = [callback copy];
  return [CIImage _apxWithExtent:extent fill:^(F4 *out, Tile t) {
    [where _apxFill:out tile:t];
    CGRect here = CGRectMake(t.x, t.y, t.w, t.h);
    Source s = source_for(from, callback ? callback(0, here) : here);
    for (long i = 0; i < t.w * t.h; i++) out[i] = color_at(&s, out[i].x, out[i].y);
    free(s.pixels);
  }];
}
@end

// ---- Blending ----
typedef CIImage *(^Blend)(CIImage *front, CIImage *back);
@implementation CIBlendKernel {
  Blend _blend;
}
+ (BOOL)_apxTakes:(const ApxKernelInfo *)k { return k->gives == K_VEC4 && k->count == 2 && count_of(k, K_PIXEL) == 2; }
+ (instancetype)kernelWithString:(NSString *)text { return [super kernelWithString:text]; }
- (CIImage *)applyWithExtent:(CGRect)extent arguments:(NSArray *)args {
  if (!_blend) return [super applyWithExtent:extent arguments:args];
  return args.count == 2 ? [_blend(args[0], args[1]) imageByCroppingToRect:extent] : nil;
}
- (CIImage *)applyWithForeground:(CIImage *)front background:(CIImage *)back {
  if (!front || !back) return nil;
  return _blend ? _blend(front, back) : [self applyWithExtent:CGRectUnion(front.extent, back.extent) arguments:@[front, back]];
}
// Colors are written as the space has them, blended, and read again. Of the curves only that of sRGB is there.
- (CIImage *)applyWithForeground:(CIImage *)front background:(CIImage *)back colorSpace:(CGColorSpaceRef)space {
  CFStringRef name = space ? CGColorSpaceCopyName(space) : NULL;
  BOOL linear = !name || CFEqual(name, kCGColorSpaceLinearSRGB) || CFEqual(name, kCGColorSpaceExtendedLinearSRGB);
  if (name) CFRelease(name);
  if (linear) return [self applyWithForeground:front background:back];
  CIImage *(^curved)(CIImage *, float (*)(float)) = ^(CIImage *i, float (*f)(float)) {
    return apx_ci_map(i, ^F4(F4 c) { return (F4){f(fmaxf(c.x, 0)), f(fmaxf(c.y, 0)), f(fmaxf(c.z, 0)), c.w}; });
  };
  return curved([self applyWithForeground:curved(front, apx_ci_encoded) background:curved(back, apx_ci_encoded)], apx_ci_linear);
}
static CIBlendKernel *known(NSString *name, Blend blend) {
  static NSMutableDictionary *all;
  @synchronized(CIBlendKernel.class) {
    if (!all) all = [NSMutableDictionary dictionary];
    CIBlendKernel *k = all[name];
    if (!k) k = all[name] = [CIBlendKernel new], k->_blend = [blend copy], k.name = name;
    return k;
  }
}
#define FILTER(name, filter) + (CIBlendKernel *)name { return known(@#name, ^(CIImage *f, CIImage *b) { return apx_ci_blend(filter, f, b); }); }
#define PIXELS(name, formula) + (CIBlendKernel *)name { return known(@#name, ^(CIImage *f, CIImage *b) { return apx_ci_combine(f, b, ^F4(F4 s, F4 d) { return formula; }); }); }
static float light(F4 c) { return c.w > 0 ? (0.2126f * c.x + 0.7152f * c.y + 0.0722f * c.z) / c.w : 0; }
static F4 one_of(F4 s, F4 d, BOOL front) {  // the color of one where both are, and over each other elsewhere
  F4 c = (front ? s * d.w : d * s.w) + s * (1 - d.w) + d * (1 - s.w);
  c.w = s.w + d.w - s.w * d.w;
  return c;
}
@end
@implementation CIBlendKernel (BuiltIn)
FILTER(componentAdd, @"CIAdditionCompositing") FILTER(componentMultiply, @"CIMultiplyCompositing") FILTER(componentMin, @"CIMinimumCompositing")
FILTER(componentMax, @"CIMaximumCompositing") PIXELS(clear, (F4)0) PIXELS(source, s) PIXELS(destination, d) FILTER(sourceOver, @"CISourceOverCompositing")
PIXELS(destinationOver, d + s * (1 - d.w)) FILTER(sourceIn, @"CISourceInCompositing") PIXELS(destinationIn, d * s.w) FILTER(sourceOut, @"CISourceOutCompositing")
PIXELS(destinationOut, d * (1 - s.w)) FILTER(sourceAtop, @"CISourceAtopCompositing") PIXELS(destinationAtop, d * s.w + s * (1 - d.w))
PIXELS(exclusiveOr, s * (1 - d.w) + d * (1 - s.w)) FILTER(multiply, @"CIMultiplyBlendMode") FILTER(screen, @"CIScreenBlendMode") FILTER(overlay, @"CIOverlayBlendMode")
FILTER(darken, @"CIDarkenBlendMode") FILTER(lighten, @"CILightenBlendMode") FILTER(colorDodge, @"CIColorDodgeBlendMode") FILTER(colorBurn, @"CIColorBurnBlendMode")
FILTER(hardLight, @"CIHardLightBlendMode") FILTER(softLight, @"CISoftLightBlendMode") FILTER(difference, @"CIDifferenceBlendMode")
FILTER(exclusion, @"CIExclusionBlendMode") FILTER(hue, @"CIHueBlendMode") FILTER(saturation, @"CISaturationBlendMode") FILTER(color, @"CIColorBlendMode")
FILTER(luminosity, @"CILuminosityBlendMode") FILTER(subtract, @"CISubtractBlendMode") FILTER(divide, @"CIDivideBlendMode") FILTER(linearBurn, @"CILinearBurnBlendMode")
FILTER(linearDodge, @"CILinearDodgeBlendMode") FILTER(vividLight, @"CIVividLightBlendMode") FILTER(linearLight, @"CILinearLightBlendMode")
FILTER(pinLight, @"CIPinLightBlendMode") FILTER(hardMix, @"CIHardMixBlendMode") PIXELS(darkerColor, one_of(s, d, light(s) < light(d)))
PIXELS(lighterColor, one_of(s, d, light(s) >= light(d)))
@end
