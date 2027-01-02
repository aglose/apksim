// CIImage as a chain of blocks that fill tiles of floats, which CIContext runs.
#import "CoreImage_Private.h"
#import <ImageIO/ImageIO.h>
#import "ImageIO/ImageIO_Private.h"
#include <math.h>

CIFormat kCIFormatARGB8 = 265, kCIFormatBGRA8 = 266, kCIFormatRGBA8 = 264, kCIFormatABGR8 = 267, kCIFormatRGBX8 = 268, kCIFormatA8 = 269,
         kCIFormatA16 = 270, kCIFormatAh = 271, kCIFormatAf = 272, kCIFormatR8 = 273, kCIFormatR16 = 274, kCIFormatRh = 275, kCIFormatRf = 276,
         kCIFormatRG8 = 277, kCIFormatRG16 = 278, kCIFormatRGh = 279, kCIFormatRGf = 280, kCIFormatL8 = 281, kCIFormatL16 = 282, kCIFormatLh = 283,
         kCIFormatLf = 284, kCIFormatLA8 = 285, kCIFormatLA16 = 286, kCIFormatLAh = 287, kCIFormatLAf = 288, kCIFormatRGBA16 = 289, kCIFormatRGBAh = 290,
         kCIFormatRGBAf = 291, kCIFormatRGBX16 = 292, kCIFormatRGBXh = 293, kCIFormatRGBXf = 294;
CIImageOption const kCIImageColorSpace = @"CIImageColorSpace", kCIImageProperties = @"CIImageProperties",
                    kCIImageApplyOrientationProperty = @"CIImageApplyOrientationProperty";
CIContextOption const kCIContextOutputColorSpace = @"output_color_space", kCIContextWorkingColorSpace = @"working_color_space",
                      kCIContextWorkingFormat = @"working_format", kCIContextHighQualityDownsample = @"high_quality_downsample",
                      kCIContextCacheIntermediates = @"kCIContextCacheIntermediates", kCIContextUseSoftwareRenderer = @"software_renderer",
                      kCIContextPriorityRequestLow = @"low_priority", kCIContextName = @"kCIContextName";

float apx_ci_linear(float v) { return v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f); }
float apx_ci_encoded(float v) { return v <= 0.0031308f ? v * 12.92f : 1.055f * powf(v, 1 / 2.4f) - 0.055f; }
static float from_byte[256];
static uint8_t to_byte[65536];
static void tables(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (int i = 0; i < 256; i++) from_byte[i] = apx_ci_linear(i / 255.0f);
    for (int i = 0; i < 65536; i++) to_byte[i] = (uint8_t)(apx_ci_encoded(i / 65535.0f) * 255 + 0.5f);
  });
}
const uint8_t *apx_ci_bytes(void) { return tables(), to_byte; }
F4 apx_ci_color(CIColor *c) {
  float a = (float)c.alpha;
  return (F4){apx_ci_linear((float)c.red) * a, apx_ci_linear((float)c.green) * a, apx_ci_linear((float)c.blue) * a, a};
}

static Tile meet(Tile a, Tile b) {
  long x = MAX(a.x, b.x), y = MAX(a.y, b.y), r = MIN(a.x + a.w, b.x + b.w), t = MIN(a.y + a.h, b.y + b.h);
  return r > x && t > y ? (Tile){x, y, r - x, t - y} : (Tile){x, y, 0, 0};
}
static BOOL endless(CGRect r) { return r.size.width > 1e8 || r.size.height > 1e8; }
Tile apx_ci_tile(CGRect r) {
  if (endless(r)) return (Tile){-(1L << 40), -(1L << 40), 1L << 41, 1L << 41};
  long x = (long)floor(r.origin.x + 1e-6), y = (long)floor(r.origin.y + 1e-6);
  return (Tile){x, y, (long)ceil(CGRectGetMaxX(r) - 1e-6) - x, (long)ceil(CGRectGetMaxY(r) - 1e-6) - y};
}

@implementation CIImage {
  Fill _fill;
  BOOL _sharp;  // made larger, its pixels stay squares: the generators of codes
  CGRect _extent;
  CGImageRef _source;
  NSDictionary *_properties;
  NSURL *_url;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)_apxWithExtent:(CGRect)extent fill:(Fill)fill {
  CIImage *i = [self new];
  i->_extent = extent;
  i->_fill = [fill copy];
  return i;
}
- (void)_apxFill:(F4 *)out tile:(Tile)t {
  Tile in = meet(t, apx_ci_tile(_extent));
  if (!_fill) in.w = 0;
  if (in.w != t.w || in.h != t.h) memset(out, 0, (size_t)(t.w * t.h) * sizeof *out);
  if (!in.w || !in.h) return;
  if (in.w == t.w) {
    _fill(out + (in.y - t.y) * t.w, in);
    return;
  }
  F4 *part = malloc((size_t)(in.w * in.h) * sizeof *part);
  _fill(part, in);
  for (long y = 0; y < in.h; y++)
    memcpy(out + (in.y - t.y + y) * t.w + in.x - t.x, part + y * in.w, (size_t)in.w * sizeof *part);
  free(part);
}
- (instancetype)init {
  if ((self = [super init])) _extent = CGRectNull;
  return self;
}
- (void)dealloc { CGImageRelease(_source); }
- (id)copyWithZone:(NSZone *)zone { return self; }

- (instancetype)initWithCGImage:(CGImageRef)image options:(NSDictionary *)options {
  if (!image) return nil;
  self = [super init];
  _source = CGImageRetain(image);
  _properties = [options[kCIImageProperties] isKindOfClass:[NSDictionary class]] ? options[kCIImageProperties] : @{};
  long w = (long)CGImageGetWidth(image), h = (long)CGImageGetHeight(image);
  _extent = CGRectMake(0, 0, w, h);
  id held = (__bridge id)image;
  __block NSData *drawn;
  NSObject *lock = [NSObject new];
  _fill = ^(F4 *out, Tile t) {
    @synchronized(lock) {
      if (!drawn) {
        tables();
        NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(w * h * 4)];
        CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
        CGContextRef c = CGBitmapContextCreate(d.mutableBytes, (size_t)w, (size_t)h, 8, (size_t)w * 4, rgb, kCGImageAlphaPremultipliedLast);
        CGContextDrawImage(c, CGRectMake(0, 0, w, h), (__bridge CGImageRef)held);
        CGContextRelease(c);
        CGColorSpaceRelease(rgb);
        drawn = d;
      }
    }
    for (long y = 0; y < t.h; y++) {
      const uint8_t *p = (const uint8_t *)drawn.bytes + ((h - 1 - t.y - y) * w + t.x) * 4;
      for (long x = 0; x < t.w; x++, p += 4, out++) {
        if (p[3] == 255) *out = (F4){from_byte[p[0]], from_byte[p[1]], from_byte[p[2]], 1};
        else if (!p[3]) *out = 0;
        else {
          float a = p[3] / 255.0f;
          *out = (F4){apx_ci_linear(p[0] / 255.0f / a) * a, apx_ci_linear(p[1] / 255.0f / a) * a, apx_ci_linear(p[2] / 255.0f / a) * a, a};
        }
      }
    }
  };
  return self;
}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options {
  int orientation = 1;
  CGImageRef image = data ? ApxImageDecode(data, &orientation) : NULL;
  if (!image) return nil;
  self = [self initWithCGImage:image options:options];
  CGImageRelease(image);
  CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
  _properties = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, 0, NULL) ?: @{};
  CFRelease(source);
  return [options[kCIImageApplyOrientationProperty] boolValue] ? [self imageByApplyingOrientation:orientation] : self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url options:(NSDictionary *)options {
  self = [self initWithData:[NSData dataWithContentsOfURL:url] options:options];
  if (self) _url = url;
  return self;
}
- (instancetype)initWithColor:(CIColor *)color {
  self = [super init];
  _extent = CGRectInfinite;
  F4 c = apx_ci_color(color);
  _fill = ^(F4 *out, Tile t) { for (long i = 0; i < t.w * t.h; i++) out[i] = c; };
  return self;
}
- (instancetype)initWithCGImage:(CGImageRef)image { return [self initWithCGImage:image options:nil]; }
- (instancetype)initWithData:(NSData *)data { return [self initWithData:data options:nil]; }
- (instancetype)initWithContentsOfURL:(NSURL *)url { return [self initWithContentsOfURL:url options:nil]; }
+ (CIImage *)imageWithCGImage:(CGImageRef)image { return [[self alloc] initWithCGImage:image options:nil]; }
+ (CIImage *)imageWithCGImage:(CGImageRef)image options:(NSDictionary *)options { return [[self alloc] initWithCGImage:image options:options]; }
+ (CIImage *)imageWithData:(NSData *)data { return [[self alloc] initWithData:data options:nil]; }
+ (CIImage *)imageWithData:(NSData *)data options:(NSDictionary *)options { return [[self alloc] initWithData:data options:options]; }
+ (CIImage *)imageWithContentsOfURL:(NSURL *)url { return [[self alloc] initWithContentsOfURL:url options:nil]; }
+ (CIImage *)imageWithContentsOfURL:(NSURL *)url options:(NSDictionary *)options { return [[self alloc] initWithContentsOfURL:url options:options]; }
+ (CIImage *)imageWithColor:(CIColor *)color { return [[self alloc] initWithColor:color]; }
+ (CIImage *)emptyImage { return [self new]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithData:[coder decodeObjectOfClass:[NSData class] forKey:@"data"] options:nil];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  CGImageRef image = [[CIContext context] createCGImage:self fromRect:_extent];
  if (image) [coder encodeObject:ApxImageEncode(image, NO, 1, 1) forKey:@"data"];
  CGImageRelease(image);
}

- (CGRect)extent { return _extent; }
- (NSDictionary *)properties { return _properties ?: @{}; }
- (NSURL *)url { return _url; }
- (CGImageRef)CGImage { return _source; }
- (CGColorSpaceRef)colorSpace { return _source ? CGImageGetColorSpace(_source) : NULL; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<CIImage: %p extent [%g %g %g %g]>", self, _extent.origin.x, _extent.origin.y, _extent.size.width, _extent.size.height];
}

- (CIImage *)_apxSharp {
  _sharp = YES;
  return self;
}
- (CIImage *)imageByApplyingTransform:(CGAffineTransform)m {
  if (CGAffineTransformIsIdentity(m) || CGRectIsNull(_extent)) return self;
  CGRect extent = endless(_extent) ? _extent : CGRectApplyAffineTransform(_extent, m);
  CGAffineTransform back = CGAffineTransformInvert(m);
  BOOL whole = m.a == 1 && m.d == 1 && !m.b && !m.c && m.tx == round(m.tx) && m.ty == round(m.ty);
  BOOL sharp = _sharp;
  CIImage *moved = [CIImage _apxWithExtent:extent fill:^(F4 *out, Tile t) {
    if (whole) {
      [self _apxFill:out tile:(Tile){t.x - (long)m.tx, t.y - (long)m.ty, t.w, t.h}];
      return;
    }
    Tile from = apx_ci_tile(CGRectInset(CGRectApplyAffineTransform(CGRectMake(t.x, t.y, t.w, t.h), back), -1, -1));
    if (!endless(self->_extent)) from = meet(from, apx_ci_tile(CGRectInset(self->_extent, -1, -1)));
    if (from.w <= 0 || from.h <= 0 || endless(self->_extent)) {
      if (endless(self->_extent)) [self _apxFill:out tile:t];  // one color, or edges that go on
      else memset(out, 0, (size_t)(t.w * t.h) * sizeof *out);
      return;
    }
    F4 *in = malloc((size_t)(from.w * from.h) * sizeof *in);
    [self _apxFill:in tile:from];
    F4 (^at)(long, long) = ^F4(long x, long y) { return x < 0 || y < 0 || x >= from.w || y >= from.h ? (F4)0 : in[y * from.w + x]; };
    for (long y = 0; y < t.h; y++)
      for (long x = 0; x < t.w; x++) {
        CGPoint p = CGPointApplyAffineTransform(CGPointMake(t.x + x + 0.5, t.y + y + 0.5), back);
        double px = p.x - 0.5 - from.x, py = p.y - 0.5 - from.y;
        if (sharp) px = round(px), py = round(py);
        long ix = (long)floor(px), iy = (long)floor(py);
        float fx = (float)(px - ix), fy = (float)(py - iy);
        F4 low = at(ix, iy) * (1 - fx), high = at(ix, iy + 1) * (1 - fx);
        if (fx > 0) { low += at(ix + 1, iy) * fx; high += at(ix + 1, iy + 1) * fx; }
        *out++ = low * (1 - fy) + high * fy;
      }
    free(in);
  }];
  moved->_sharp = sharp;
  return moved;
}
- (CGAffineTransform)imageTransformForOrientation:(int)o {
  // As the EXIF orientations are defined, and back to the origin of the extent.
  static const CGAffineTransform turns[] = {{1, 0, 0, 1, 0, 0},  {-1, 0, 0, 1, 0, 0}, {-1, 0, 0, -1, 0, 0}, {1, 0, 0, -1, 0, 0},
                                            {0, -1, -1, 0, 0, 0}, {0, -1, 1, 0, 0, 0}, {0, 1, 1, 0, 0, 0},   {0, 1, -1, 0, 0, 0}};
  CGAffineTransform t = o < 1 || o > 8 ? CGAffineTransformIdentity : turns[o - 1];
  CGRect r = CGRectApplyAffineTransform(_extent, t);
  t.tx = _extent.origin.x - r.origin.x;
  t.ty = _extent.origin.y - r.origin.y;
  return t;
}
- (CIImage *)imageByApplyingOrientation:(int)o { return [self imageByApplyingTransform:[self imageTransformForOrientation:o]]; }
- (CIImage *)imageByApplyingCGOrientation:(CGImagePropertyOrientation)o { return [self imageByApplyingOrientation:(int)o]; }
- (CIImage *)imageByCroppingToRect:(CGRect)rect {
  CGRect r = CGRectIntersection(rect, _extent);
  if (CGRectEqualToRect(r, _extent)) return self;
  return CGRectIsEmpty(r) ? [CIImage emptyImage] : [CIImage _apxWithExtent:r fill:^(F4 *out, Tile t) { [self _apxFill:out tile:t]; }];
}
- (CIImage *)imageByClampingToRect:(CGRect)rect { return [[self imageByCroppingToRect:rect] imageByClampingToExtent]; }
- (CIImage *)imageByClampingToExtent {
  if (CGRectIsEmpty(_extent) || endless(_extent)) return self;
  Tile all = apx_ci_tile(_extent);
  return [CIImage _apxWithExtent:CGRectInfinite fill:^(F4 *out, Tile t) {
    long x0 = MIN(MAX(t.x, all.x), all.x + all.w - 1), x1 = MIN(MAX(t.x + t.w - 1, all.x), all.x + all.w - 1);
    long y0 = MIN(MAX(t.y, all.y), all.y + all.h - 1), y1 = MIN(MAX(t.y + t.h - 1, all.y), all.y + all.h - 1);
    Tile from = {x0, y0, x1 - x0 + 1, y1 - y0 + 1};
    F4 *in = malloc((size_t)(from.w * from.h) * sizeof *in);
    [self _apxFill:in tile:from];
    for (long y = t.y; y < t.y + t.h; y++)
      for (long x = t.x; x < t.x + t.w; x++) *out++ = in[(MIN(MAX(y, y0), y1) - y0) * from.w + MIN(MAX(x, x0), x1) - x0];
    free(in);
  }];
}
- (CIImage *)imageByCompositingOverImage:(CIImage *)back { return apx_ci_combine(self, back, ^F4(F4 f, F4 b) { return f + b * (1 - f.w); }); }
- (CIImage *)imageByApplyingFilter:(NSString *)name withInputParameters:(NSDictionary *)parameters {
  CIFilter *f = [CIFilter filterWithName:name];
  [f setDefaults];
  [f setValue:self forKey:kCIInputImageKey];
  [parameters enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) { [f setValue:value forKey:key]; }];
  return f.outputImage ?: [CIImage emptyImage];
}
- (CIImage *)imageByApplyingFilter:(NSString *)name { return [self imageByApplyingFilter:name withInputParameters:nil]; }
- (CIImage *)imageByApplyingGaussianBlurWithSigma:(double)sigma { return apx_ci_blur(self, sigma, NO); }
- (CIImage *)imageBySettingAlphaOneInExtent:(CGRect)extent {
  return [CIImage _apxWithExtent:extent fill:^(F4 *out, Tile t) {
    [self _apxFill:out tile:t];
    for (long i = 0; i < t.w * t.h; i++) out[i].w = 1;
  }];
}
@end

CIImage *apx_ci_map(CIImage *image, F4 (^f)(F4)) {
  if (!image) return nil;
  return [CIImage _apxWithExtent:image.extent fill:^(F4 *out, Tile t) {
    [image _apxFill:out tile:t];
    for (long i = 0; i < t.w * t.h; i++) {
      float a = out[i].w;
      F4 c = a > 0 ? out[i] / a : (F4)0;
      c.w = a;
      c = f(c);
      out[i] = c * c.w;
      out[i].w = c.w;
    }
  }];
}
CIImage *apx_ci_combine(CIImage *front, CIImage *back, F4 (^f)(F4, F4)) {
  if (!front || !back) return front ?: back;
  return [CIImage _apxWithExtent:CGRectUnion(front.extent, back.extent) fill:^(F4 *out, Tile t) {
    F4 *under = malloc((size_t)(t.w * t.h) * sizeof *under);
    [front _apxFill:out tile:t];
    [back _apxFill:under tile:t];
    for (long i = 0; i < t.w * t.h; i++) out[i] = f(out[i], under[i]);
    free(under);
  }];
}

// One pass over a line of n + 2 * r values, which gives n.
static void smooth(const F4 *in, F4 *out, long n, long r, const float *kernel) {
  if (kernel) {
    for (long i = 0; i < n; i++) {
      F4 sum = 0;
      for (long k = 0; k <= 2 * r; k++) sum += in[i + k] * kernel[k];
      out[i] = sum;
    }
    return;
  }
  F4 sum = 0;
  float by = 1.0f / (float)(2 * r + 1);
  for (long k = 0; k < 2 * r; k++) sum += in[k];
  for (long i = 0; i < n; i++) {
    sum += in[i + 2 * r];
    out[i] = sum * by;
    sum -= in[i];
  }
}
// A Gaussian: its own kernel when narrow, three boxes of the same variance when wide.
CIImage *apx_ci_blur(CIImage *image, double sigma, BOOL box) {
  if (!image || sigma <= 0) return image;
  long radius[3] = {0, 0, 0};
  NSMutableData *kernel = nil;
  if (box) radius[0] = MAX(1, lround(sigma));
  else if (sigma < 4) {
    radius[0] = (long)ceil(3 * sigma);
    kernel = [NSMutableData dataWithLength:(NSUInteger)(2 * radius[0] + 1) * sizeof(float)];
    float *k = kernel.mutableBytes, sum = 0;
    for (long i = -radius[0]; i <= radius[0]; i++) sum += k[i + radius[0]] = (float)exp(-(double)(i * i) / (2 * sigma * sigma));
    for (long i = 0; i <= 2 * radius[0]; i++) k[i] /= sum;
  } else {
    long small = (long)floor((sqrt(4 * sigma * sigma + 1) - 1) / 2);  // boxes of width w have the variance (w * w - 1) / 12
    double have = 3 * (pow(2 * small + 1, 2) - 1) / 12, step = (pow(2 * small + 3, 2) - pow(2 * small + 1, 2)) / 12;
    long wider = MIN(3, MAX(0, lround((sigma * sigma - have) / step)));
    for (int i = 0; i < 3; i++) radius[i] = small + (i < wider);
  }
  long reach = radius[0] + radius[1] + radius[2], r0 = radius[0], r1 = radius[1], r2 = radius[2];
  CGRect extent = endless(image.extent) ? image.extent : CGRectInset(image.extent, -reach, -reach);
  return [CIImage _apxWithExtent:extent fill:^(F4 *out, Tile t) {
    long w = t.w + 2 * reach, h = t.h + 2 * reach, r[3] = {r0, r1, r2};
    F4 *in = malloc((size_t)(w * h) * sizeof *in), *a = malloc((size_t)MAX(w, h) * sizeof *a), *b = malloc((size_t)MAX(w, h) * sizeof *b);
    [image _apxFill:in tile:(Tile){t.x - reach, t.y - reach, w, h}];
    for (int pass = 0; pass < 2; pass++) {
      long lines = pass ? t.w : h, n = pass ? h : w;
      for (long line = 0; line < lines; line++) {
        for (long i = 0; i < n; i++) a[i] = pass ? in[i * w + line] : in[line * w + i];
        long left = n;
        for (int k = 0; k < 3 && r[k]; k++) {
          left -= 2 * r[k];
          smooth(a, b, left, r[k], kernel.bytes);
          F4 *swap = a;
          a = b;
          b = swap;
        }
        for (long i = 0; i < left; i++)
          if (pass) out[i * t.w + line] = a[i];
          else in[line * w + i] = a[i];
      }
    }
    free(in);
    free(a);
    free(b);
  }];
}

\n