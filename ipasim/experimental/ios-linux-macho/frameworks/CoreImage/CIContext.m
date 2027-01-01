// CIContext: runs the blocks of an image and puts what they give in the format and color space asked for.
#import "CoreImage_Private.h"
#import <ImageIO/ImageIO.h>
#import "CoreGraphics/CGPrivate.h"
#include <math.h>

// What a pixel is made of, in its order; X is a place for alpha that says "opaque".
typedef struct { CIFormat format; char is[5]; char type; } Layout;  // type: 1 and 2 bytes, h and f
static BOOL layout_of(CIFormat format, Layout *l) {
  const Layout all[] = {
      {kCIFormatRGBA8, "RGBA", 1}, {kCIFormatBGRA8, "BGRA", 1},  {kCIFormatARGB8, "ARGB", 1},   {kCIFormatABGR8, "ABGR", 1},  {kCIFormatRGBX8, "RGBX", 1},
      {kCIFormatA8, "A", 1},       {kCIFormatA16, "A", 2},       {kCIFormatAh, "A", 'h'},       {kCIFormatAf, "A", 'f'},      {kCIFormatR8, "R", 1},
      {kCIFormatR16, "R", 2},      {kCIFormatRh, "R", 'h'},      {kCIFormatRf, "R", 'f'},       {kCIFormatRG8, "RG", 1},      {kCIFormatRG16, "RG", 2},
      {kCIFormatRGh, "RG", 'h'},   {kCIFormatRGf, "RG", 'f'},    {kCIFormatL8, "L", 1},         {kCIFormatL16, "L", 2},       {kCIFormatLh, "L", 'h'},
      {kCIFormatLf, "L", 'f'},     {kCIFormatLA8, "LA", 1},      {kCIFormatLA16, "LA", 2},      {kCIFormatLAh, "LA", 'h'},    {kCIFormatLAf, "LA", 'f'},
      {kCIFormatRGBA16, "RGBA", 2}, {kCIFormatRGBAh, "RGBA", 'h'}, {kCIFormatRGBAf, "RGBA", 'f'}, {kCIFormatRGBX16, "RGBX", 2}, {kCIFormatRGBXh, "RGBX", 'h'},
      {kCIFormatRGBXf, "RGBX", 'f'}};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++)
    if (all[i].format == format) return *l = all[i], YES;
  return NO;
}
static int bytes_of(char type) { return type == 'h' ? 2 : type == 'f' ? 4 : type; }

// ---- Color spaces ----

typedef enum { STANDARD, LINEAR, WIDE, OTHER, NOT_ONE } Way;
static BOOL is_one(CGColorSpaceRef space, const CFStringRef names[], int n) {
  CFStringRef name = CGColorSpaceCopyName(space);
  BOOL is = NO;
  for (int i = 0; name && i < n; i++) is = is || CFEqual(name, names[i]);
  if (name) CFRelease(name);
  return is;
}
static Way way_to(CGColorSpaceRef space) {
  if (!space) return STANDARD;
  CGColorSpaceModel model = CGColorSpaceGetModel(space);
  if (model == kCGColorSpaceModelMonochrome) return is_one(space, (const CFStringRef[]){kCGColorSpaceLinearGray}, 1) ? LINEAR : STANDARD;
  if (model != kCGColorSpaceModelRGB) return NOT_ONE;
  if (is_one(space, (const CFStringRef[]){kCGColorSpaceSRGB, kCGColorSpaceExtendedSRGB}, 2)) return STANDARD;
  if (is_one(space, (const CFStringRef[]){kCGColorSpaceLinearSRGB, kCGColorSpaceExtendedLinearSRGB}, 2)) return LINEAR;
  if (is_one(space, (const CFStringRef[]){kCGColorSpaceDisplayP3}, 1)) return WIDE;
  return OTHER;
}
// Colors outside of the space keep their sign and their size in the formats that have room for them.
static float encoded(float v) { return v < 0 ? -apx_ci_encoded(-v) : apx_ci_encoded(v); }
static F4 converted(F4 c, Way way, CGColorSpaceRef space) {
  if (way == LINEAR) return c;
  if (way == WIDE)  // from the primaries of sRGB to those of Display P3
    c = (F4){0.8224620f * c.x + 0.1775380f * c.y, 0.0331942f * c.x + 0.9668058f * c.y, 0.0170826f * c.x + 0.0723974f * c.y + 0.9105199f * c.z, c.w};
  F4 out = {encoded(c.x), encoded(c.y), encoded(c.z), c.w};
  if (way != OTHER) return out;
  CGFloat own[5];
  if (!ApxColorFromSRGB(space, (CGFloat[]){MIN(MAX(out.x, 0), 1), MIN(MAX(out.y, 0), 1), MIN(MAX(out.z, 0), 1), 1}, own)) return out;
  return (F4){(float)own[0], (float)own[1], (float)own[2], c.w};
}

int apx_ci_size(CIFormat format) {
  Layout l;
  return layout_of(format, &l) ? (int)strlen(l.is) * bytes_of(l.type) : 0;
}
static float plain(float v) { return v < 0 ? -apx_ci_linear(-v) : apx_ci_linear(v); }
BOOL apx_ci_read(const void *data, ptrdiff_t rowBytes, CIFormat format, CGColorSpaceRef space, F4 *out, long w, long h) {
  Layout l;
  if (!layout_of(format, &l)) return NO;
  Way way = way_to(space);
  if (way == OTHER || way == NOT_ONE) apx_gap("CIImage: pixels in this color space (sRGB is used)");
  int n = (int)strlen(l.is), step = bytes_of(l.type);
  for (long y = 0; y < h; y++) {
    const uint8_t *p = (const uint8_t *)data + (h - 1 - y) * rowBytes;
    for (long x = 0; x < w; x++, out++) {
      F4 c = {0, 0, 0, 1};
      for (int k = 0; k < n; k++, p += step) {
        float v = l.type == 1 ? *p / 255.0f : l.type == 2 ? *(const uint16_t *)p / 65535.0f : l.type == 'h' ? (float)*(const __fp16 *)p : *(const float *)p;
        switch (l.is[k]) {
          case 'R': c.x = v; break;
          case 'G': c.y = v; break;
          case 'B': c.z = v; break;
          case 'L': c.xyz = v; break;
          case 'A': c.w = v; break;
        }
      }
      if (way != LINEAR && c.w > 0) {
        F4 one = c / c.w;
        c = (F4){plain(one.x), plain(one.y), plain(one.z), 1} * c.w;
      }
      if (way == WIDE) c = (F4){1.2249401f * c.x - 0.2249404f * c.y, -0.0420569f * c.x + 1.0420571f * c.y, -0.0196376f * c.x - 0.0786361f * c.y + 1.0982735f * c.z, c.w};
      *out = c;
    }
  }
  return YES;
}

@implementation CIContext {
  CGContextRef _target;
  CGColorSpaceRef _output, _working;  // NULL: sRGB, linear sRGB
}
+ (CIContext *)context { return [self new]; }
+ (CIContext *)contextWithOptions:(NSDictionary *)options { return [[self alloc] initWithOptions:options]; }
+ (CIContext *)contextWithCGContext:(CGContextRef)context options:(NSDictionary *)options {
  CIContext *c = [[self alloc] initWithOptions:options];
  c->_target = CGContextRetain(context);
  return c;
}
- (instancetype)init { return [self initWithOptions:nil]; }
- (instancetype)initWithOptions:(NSDictionary *)options {
  if (!(self = [super init])) return nil;
  id output = options[kCIContextOutputColorSpace], working = options[kCIContextWorkingColorSpace];
  if ([output isKindOfClass:[NSNull class]]) output = nil;
  if (output) _output = CGColorSpaceRetain((__bridge CGColorSpaceRef)output);
  // Filters run on the linear values of sRGB, and these reach beyond 0 and 1. Any other space would change what every filter gives.
  if (working && ([working isKindOfClass:[NSNull class]] || way_to((__bridge CGColorSpaceRef)working) != LINEAR))
    apx_gap("CIContext: kCIContextWorkingColorSpace other than linear sRGB, which is used");
  else if (working) _working = CGColorSpaceRetain((__bridge CGColorSpaceRef)working);
  return self;
}
- (void)dealloc {
  CGContextRelease(_target);
  CGColorSpaceRelease(_output);
  CGColorSpaceRelease(_working);
}
- (CGColorSpaceRef)workingColorSpace {
  static CGColorSpaceRef linear;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ linear = CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB); });
  return _working ?: linear;
}
- (CIFormat)workingFormat { return kCIFormatRGBAf; }
- (CGSize)inputImageMaximumSize { return CGSizeMake(16384, 16384); }
- (CGSize)outputImageMaximumSize { return CGSizeMake(16384, 16384); }
- (void)clearCaches {}
- (void)reclaimResources {}

- (void)render:(CIImage *)image toBitmap:(void *)data rowBytes:(ptrdiff_t)rowBytes bounds:(CGRect)bounds format:(CIFormat)format
    colorSpace:(CGColorSpaceRef)space {
  if (!space) space = _output;
  Layout l;
  Way way = way_to(space);
  if (!layout_of(format, &l)) { apx_gap("CIContext: this pixel format"); return; }
  if (way == NOT_ONE) { apx_gap("CIContext: a color space that is neither RGB nor gray"); return; }
  Tile all = apx_ci_tile(bounds);
  if (all.w < 1 || all.h < 1 || all.w > 16384 || all.h > 16384 || !data) return;
  F4 *out = malloc((size_t)(all.w * all.h) * sizeof *out);
  if (!out) return;
  [image _apxFill:out tile:all];
  int n = (int)strlen(l.is), step = bytes_of(l.type);
  BOOL limited = l.type <= 2, opaque = strchr(l.is, 'X') != NULL, gray = l.is[0] == 'L', eight = l.type == 1 && way == STANDARD && !gray;
  int at[4];  // where red, green, blue and alpha are, for the bytes of sRGB, which most ask for
  for (int k = 0; k < 4; k++) {
    const char *is = strchr(l.is, "RGBA"[k]);
    at[k] = is ? (int)(is - l.is) : -1;
  }
  const uint8_t *to_byte = apx_ci_bytes();
  for (long y = 0; y < all.h; y++) {
    const F4 *p = out + (all.h - 1 - y) * all.w;
    uint8_t *q = (uint8_t *)data + y * rowBytes;
    for (long x = 0; x < all.w; x++, p++, q += n * step) {
      F4 c = *p;
      float alpha = MIN(MAX(c.w, 0), 1);
      if (eight) {
        int byte = opaque ? 255 : (int)(alpha * 255 + 0.5f);
        if (opaque) q[3] = 255;
        if (at[3] >= 0) q[at[3]] = (uint8_t)byte;
        // On black where there is no room for alpha
        for (int k = 0; k < 3; k++)
          if (at[k] >= 0) q[at[k]] = !byte ? 0 : (uint8_t)((to_byte[(int)(MIN(MAX(opaque ? c[k] : c[k] / c.w, 0), 1) * 65535 + 0.5f)] * byte + 127) / 255);
        continue;
      }
      if (!opaque && c.w > 0) c = (F4){c.x / c.w, c.y / c.w, c.z / c.w, c.w};
      if (gray) c.x = c.y = c.z = 0.2126f * c.x + 0.7152f * c.y + 0.0722f * c.z;
      F4 v = c.w > 0 || opaque ? converted(c, way, space) : (F4)0;
      float a = opaque ? 1 : limited ? alpha : c.w;
      for (int k = 0; k < n; k++, q += step) {
        char is = l.is[k];
        float one = is == 'A' || is == 'X' ? a : (is == 'G' ? v.y : is == 'B' ? v.z : v.x);
        if (is != 'A' && is != 'X') one = (limited ? MIN(MAX(one, 0), 1) : one) * a;
        if (l.type == 1) *q = (uint8_t)(one * 255 + 0.5f);
        else if (l.type == 2) *(uint16_t *)q = (uint16_t)(one * 65535 + 0.5f);
        else if (l.type == 'h') *(__fp16 *)q = (__fp16)one;
        else *(float *)q = one;
      }
      q -= n * step;
    }
  }
  free(out);
}

- (CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)rect { return [self createCGImage:image fromRect:rect format:kCIFormatRGBA8 colorSpace:NULL]; }
- (CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)rect format:(CIFormat)format colorSpace:(CGColorSpaceRef)space deferred:(BOOL)deferred {
  return [self createCGImage:image fromRect:rect format:format colorSpace:space];
}
- (CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)rect format:(CIFormat)format colorSpace:(CGColorSpaceRef)space {
  Tile t = apx_ci_tile(rect);
  Layout l;
  if (!image || CGRectIsEmpty(rect) || t.w > 16384 || t.h > 16384) return NULL;
  if (!space) space = _output;
  if (!layout_of(format, &l) || (l.is[0] == 'R' && strlen(l.is) < 3)) {  // Core Graphics has no images of red alone
    apx_gap("CIContext createCGImage: this pixel format (RGBA8 is used)");
    layout_of(format = kCIFormatRGBA8, &l);
  }
  BOOL gray = l.is[0] == 'L', first = l.is[0] == 'A' && l.is[1], swapped = !strcmp(l.is, "BGRA") || !strcmp(l.is, "ABGR"), alone = l.is[0] == 'A' && !l.is[1];
  if (space && !alone && (CGColorSpaceGetModel(space) == kCGColorSpaceModelMonochrome) != gray) return NULL;  // the format has no place for its colors
  size_t n = strlen(l.is), step = (size_t)bytes_of(l.type), row = (size_t)t.w * n * step;
  NSMutableData *data = [NSMutableData dataWithLength:row * (size_t)t.h];
  [self render:image toBitmap:data.mutableBytes rowBytes:(ptrdiff_t)row bounds:rect format:format colorSpace:space];
  uint32_t info = l.type == 'h' || l.type == 'f' ? (uint32_t)kCGBitmapFloatComponents : 0;
  if (l.type == 2 || l.type == 'h') info |= (uint32_t)kCGBitmapByteOrder16Little;
  else if (l.type == 'f' || swapped) info |= (uint32_t)kCGBitmapByteOrder32Little;
  // The bytes of BGRA are ARGB from the other end.
  if (alone) info |= kCGImageAlphaOnly;
  else if (first != swapped) info |= kCGImageAlphaPremultipliedFirst;
  else if (strchr(l.is, 'A')) info |= kCGImageAlphaPremultipliedLast;
  else if (strchr(l.is, 'X')) info |= kCGImageAlphaNoneSkipLast;
  CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  CGColorSpaceRef own = space ? CGColorSpaceRetain(space) : gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB();
  CGImageRef out = CGImageCreate((size_t)t.w, (size_t)t.h, step * 8, n * step * 8, row, own, (CGBitmapInfo)info, provider, NULL, true, kCGRenderingIntentDefault);
  CGColorSpaceRelease(own);
  CGDataProviderRelease(provider);
  return out;
}

- (void)drawImage:(CIImage *)image inRect:(CGRect)inRect fromRect:(CGRect)fromRect {
  CGImageRef drawn = _target ? [self createCGImage:image fromRect:fromRect] : NULL;
  if (drawn) CGContextDrawImage(_target, inRect, drawn);
  else if (!_target) apx_gap("CIContext drawImage: without a CGContext");
  CGImageRelease(drawn);
}
- (void)drawImage:(CIImage *)image atPoint:(CGPoint)at fromRect:(CGRect)from { [self drawImage:image inRect:(CGRect){at, from.size} fromRect:from]; }

// ---- Pixel buffers ----

- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer {
  if (buffer) [self render:image toCVPixelBuffer:buffer bounds:CGRectMake(0, 0, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)) colorSpace:NULL];
}
// UNDOCUMENTED: that a place of the image goes to the same place of the buffer, both told from the lower left.
- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer bounds:(CGRect)bounds colorSpace:(CGColorSpaceRef)space {
  if (!buffer || !image) return;
  long w = (long)CVPixelBufferGetWidth(buffer), h = (long)CVPixelBufferGetHeight(buffer);
  bounds = CGRectIntersection(CGRectIntegral(bounds), CGRectMake(0, 0, w, h));
  if (CGRectIsEmpty(bounds)) return;
  OSType f = CVPixelBufferGetPixelFormatType(buffer);
  const struct { OSType f; CIFormat as; int size; } same[] = {
      {kCVPixelFormatType_32BGRA, kCIFormatBGRA8, 4},  {kCVPixelFormatType_32RGBA, kCIFormatRGBA8, 4},      {kCVPixelFormatType_32ARGB, kCIFormatARGB8, 4},
      {kCVPixelFormatType_32ABGR, kCIFormatABGR8, 4},  {kCVPixelFormatType_OneComponent8, kCIFormatR8, 1},  {kCVPixelFormatType_64RGBAHalf, kCIFormatRGBAh, 8},
      {kCVPixelFormatType_OneComponent16Half, kCIFormatRh, 2}, {kCVPixelFormatType_OneComponent32Float, kCIFormatRf, 4}};
  long x = (long)bounds.origin.x, from = h - (long)CGRectGetMaxY(bounds), bw = (long)bounds.size.width, bh = (long)bounds.size.height;
  CVPixelBufferLockBaseAddress(buffer, 0);
  BOOL done = NO;
  for (size_t i = 0; i < sizeof same / sizeof *same && !done; i++)
    if (same[i].f == f) {
      size_t row = CVPixelBufferGetBytesPerRow(buffer);
      uint8_t *to = (uint8_t *)CVPixelBufferGetBaseAddress(buffer) + (size_t)from * row + x * same[i].size;
      [self render:image toBitmap:to rowBytes:(ptrdiff_t)row bounds:bounds format:same[i].as colorSpace:space];
      done = YES;
    }
  if (!done && apx_has_planes(f)) {
    NSMutableData *pixels = [NSMutableData dataWithLength:(NSUInteger)(bw * bh * 4)];
    [self render:image toBitmap:pixels.mutableBytes rowBytes:bw * 4 bounds:bounds format:kCIFormatRGBX8 colorSpace:space];
    apx_fill_planes(buffer, pixels.bytes, x, from, bw, bh);
    done = YES;
  }
  CVPixelBufferUnlockBaseAddress(buffer, 0);
  if (!done) apx_gap("CIContext render:toCVPixelBuffer: a buffer of this format");
}

// ---- Files ----

- (NSData *)_apxFile:(NSString *)type of:(CIImage *)image format:(CIFormat)format space:(CGColorSpaceRef)space options:(NSDictionary *)options {
  if (!image || CGRectIsInfinite(image.extent)) return nil;
  CGImageRef drawn = [self createCGImage:image fromRect:image.extent format:format colorSpace:space];
  if (!drawn) return nil;
  NSMutableData *data = [NSMutableData data];
  CGImageDestinationRef to = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, (__bridge CFStringRef)type, 1, NULL);
  BOOL fine = NO;
  if (to) {
    CGImageDestinationAddImage(to, drawn, (__bridge CFDictionaryRef)options);
    fine = CGImageDestinationFinalize(to);
    CFRelease(to);
  }
  CGImageRelease(drawn);
  return fine ? data : nil;
}
- (NSData *)TIFFRepresentationOfImage:(CIImage *)image format:(CIFormat)format colorSpace:(CGColorSpaceRef)space options:(NSDictionary *)options {
  return [self _apxFile:@"public.tiff" of:image format:format space:space options:options];
}
- (NSData *)PNGRepresentationOfImage:(CIImage *)image format:(CIFormat)format colorSpace:(CGColorSpaceRef)space options:(NSDictionary *)options {
  return [self _apxFile:@"public.png" of:image format:format space:space options:options];
}
- (NSData *)JPEGRepresentationOfImage:(CIImage *)image colorSpace:(CGColorSpaceRef)space options:(NSDictionary *)options {
  BOOL gray = space && CGColorSpaceGetModel(space) == kCGColorSpaceModelMonochrome;
  return [self _apxFile:@"public.jpeg" of:image format:gray ? kCIFormatL8 : kCIFormatRGBA8 space:space options:options];
}
static BOOL kept(NSData *file, NSURL *url, NSError **error) {
  if (file) return [file writeToURL:url options:NSDataWritingAtomic error:error];
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
  return NO;
}
- (BOOL)writeTIFFRepresentationOfImage:(CIImage *)image toURL:(NSURL *)url format:(CIFormat)format colorSpace:(CGColorSpaceRef)space options:(NSDictionary *)options
                                 error:(NSError **)error {
  return kept([self TIFFRepresentationOfImage:image format:format colorSpace:space options:options], url, error);
}
- (BOOL)writePNGRepresentationOfImage:(CIImage *)image toURL:(NSURL *)url format:(CIFormat)format colorSpace:(CGColorSpaceRef)space options:(NSDictionary *)options
                                error:(NSError **)error {
  return kept([self PNGRepresentationOfImage:image format:format colorSpace:space options:options], url, error);
}
- (BOOL)writeJPEGRepresentationOfImage:(CIImage *)image toURL:(NSURL *)url colorSpace:(CGColorSpaceRef)space options:(NSDictionary *)options error:(NSError **)error {
  return kept([self JPEGRepresentationOfImage:image colorSpace:space options:options], url, error);
}
@end
