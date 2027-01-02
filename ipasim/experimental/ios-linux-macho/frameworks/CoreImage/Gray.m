// Pictures of all sorts as gray ones, for what looks for codes and shapes, and the pixels of a camera or a video as an image.
#import "Barcode_Private.h"
#import "CoreImage_Private.h"

static CGColorSpaceRef device_rgb(void) {
  static CGColorSpaceRef rgb;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ rgb = CGColorSpaceCreateDeviceRGB(); });
  return rgb;
}
static uint8_t luma(int r, int g, int b) { return (uint8_t)((r * 77 + g * 150 + b * 29 + 128) >> 8); }

// Of premultiplied pixels, on white.
static NSData *flattened(const uint8_t *p, long w, long h, long row) {
  NSMutableData *gray = [NSMutableData dataWithLength:(NSUInteger)(w * h)];
  uint8_t *q = gray.mutableBytes;
  for (long y = 0; y < h; y++, p += row)
    for (long x = 0; x < w; x++, q++) *q = (uint8_t)MIN(255, luma(p[x * 4], p[x * 4 + 1], p[x * 4 + 2]) + 255 - p[x * 4 + 3]);
  return gray;
}

NSData *apx_gray_of_cgimage(CGImageRef image, long *w, long *h) {
  *w = (long)CGImageGetWidth(image), *h = (long)CGImageGetHeight(image);
  if (*w < 1 || *h < 1 || *w > 32768 || *h > 32768) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(*w * *h * 4)];
  CGContextRef c = CGBitmapContextCreate(d.mutableBytes, (size_t)*w, (size_t)*h, 8, (size_t)*w * 4, device_rgb(), kCGImageAlphaPremultipliedLast);
  if (!c) return nil;
  CGContextDrawImage(c, CGRectMake(0, 0, *w, *h), image);
  CGContextRelease(c);
  return flattened(d.bytes, *w, *h, *w * 4);
}

NSData *apx_gray_of_image(CIImage *image, long *w, long *h) {
  if (image.CGImage) return apx_gray_of_cgimage(image.CGImage, w, h);
  CGRect r = CGRectIntegral(image.extent);
  if (CGRectIsEmpty(r) || r.size.width > 16384 || r.size.height > 16384) return nil;
  *w = (long)r.size.width, *h = (long)r.size.height;
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(*w * *h * 4)];
  [[CIContext contextWithOptions:nil] render:image toBitmap:d.mutableBytes rowBytes:*w * 4 bounds:r format:kCIFormatRGBA8 colorSpace:NULL];
  return flattened(d.bytes, *w, *h, *w * 4);
}

// Where red, green, blue and alpha are in the pixels of a format, and whether they are premultiplied; false for the ones without.
static BOOL places(OSType f, int at[4], int *size) {
  static const struct { OSType f; int size, at[4]; } ALL[] = {{kCVPixelFormatType_32BGRA, 4, {2, 1, 0, 3}}, {kCVPixelFormatType_32RGBA, 4, {0, 1, 2, 3}},
      {kCVPixelFormatType_32ARGB, 4, {1, 2, 3, 0}}, {kCVPixelFormatType_32ABGR, 4, {3, 2, 1, 0}}, {kCVPixelFormatType_24RGB, 3, {0, 1, 2, -1}},
      {kCVPixelFormatType_24BGR, 3, {2, 1, 0, -1}}};
  for (size_t i = 0; i < sizeof ALL / sizeof *ALL; i++)
    if (ALL[i].f == f) return memcpy(at, ALL[i].at, 4 * sizeof *at), *size = ALL[i].size, YES;
  return NO;
}
static BOOL eight_bit_planes(OSType f, BOOL *full, BOOL *pairs) {
  *full = f == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || f == kCVPixelFormatType_420YpCbCr8PlanarFullRange;
  *pairs = f == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || f == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
  return *full || *pairs || f == kCVPixelFormatType_420YpCbCr8Planar;
}

// The factors of red and blue in luma: ITU-R BT.601, or BT.709 when the buffer says so.
static void factors(CVPixelBufferRef b, double *kr, double *kb) {
  BOOL hd = [(__bridge_transfer id)CVBufferCopyAttachment(b, kCVImageBufferYCbCrMatrixKey, NULL) isEqual:(__bridge id)kCVImageBufferYCbCrMatrix_ITU_R_709_2];
  *kr = hd ? 0.2126 : 0.299, *kb = hd ? 0.0722 : 0.114;
}
BOOL apx_has_planes(OSType f) {
  BOOL full, pairs;
  return eight_bit_planes(f, &full, &pairs);
}
void apx_fill_planes(CVPixelBufferRef b, const uint8_t *pixels, long x0, long y0, long w, long h) {
  BOOL full, pairs;
  eight_bit_planes(CVPixelBufferGetPixelFormatType(b), &full, &pairs);
  double kr, kb, sy = full ? 1 : 219 / 255.0, sc = full ? 1 : 224 / 255.0;
  factors(b, &kr, &kb);
  double kg = 1 - kr - kb, low = full ? 0 : 16;
  uint8_t *p = CVPixelBufferGetBaseAddressOfPlane(b, 0), *u = CVPixelBufferGetBaseAddressOfPlane(b, 1), *v = pairs ? u + 1 : CVPixelBufferGetBaseAddressOfPlane(b, 2);
  size_t row = CVPixelBufferGetBytesPerRowOfPlane(b, 0), half = CVPixelBufferGetBytesPerRowOfPlane(b, 1), step = pairs ? 2 : 1;
  for (long y = 0; y < h; y++)
    for (long x = 0; x < w; x++) {
      const uint8_t *c = pixels + (y * w + x) * 4;
      p[(size_t)(y0 + y) * row + (size_t)(x0 + x)] = (uint8_t)lround(low + sy * (kr * c[0] + kg * c[1] + kb * c[2]));
    }
  // A color is the mean of those of its four pixels that are drawn.
  for (long y = y0 / 2; y <= (y0 + h - 1) / 2; y++)
    for (long x = x0 / 2; x <= (x0 + w - 1) / 2; x++) {
      double sum[3] = {0}, n = 0;
      for (long py = MAX(2 * y, y0); py < MIN(2 * y + 2, y0 + h); py++)
        for (long px = MAX(2 * x, x0); px < MIN(2 * x + 2, x0 + w); px++, n++)
          for (int k = 0; k < 3; k++) sum[k] += pixels[((py - y0) * w + px - x0) * 4 + k];
      double r = sum[0] / n, g = sum[1] / n, bl = sum[2] / n, l = kr * r + kg * g + kb * bl;
      size_t at = (size_t)y * half + (size_t)x * step;
      u[at] = (uint8_t)MIN(255, MAX(0, lround(128 + sc * (bl - l) / (2 * (1 - kb)))));
      v[at] = (uint8_t)MIN(255, MAX(0, lround(128 + sc * (r - l) / (2 * (1 - kr)))));
    }
}

// Opaque pixels, or premultiplied ones: red, green, blue, alpha. nil for other formats.
static NSData *colours(CVPixelBufferRef b, long *w, long *h) {
  OSType f = CVPixelBufferGetPixelFormatType(b);
  *w = (long)CVPixelBufferGetWidth(b), *h = (long)CVPixelBufferGetHeight(b);
  int at[4], size;
  BOOL full, pairs, planes = eight_bit_planes(f, &full, &pairs), packed = places(f, at, &size), gray = f == kCVPixelFormatType_OneComponent8;
  if (!planes && !packed && !gray) {
    apx_gap([NSString stringWithFormat:@"CoreImage: pixel buffers of the format %c%c%c%c", (char)(f >> 24 ?: ' '), (char)(f >> 16 ?: ' '), (char)(f >> 8 ?: ' '), (char)f].UTF8String);
    return nil;
  }
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(*w * *h * 4)];
  uint8_t *q = d.mutableBytes;
  CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  if (planes) {
    double kr, kb;
    factors(b, &kr, &kb);
    double kg = 1 - kr - kb, sy = full ? 1 : 255 / 219.0, sc = full ? 1 : 255 / 224.0;
    int rv = (int)lround(2 * (1 - kr) * sc * 65536), bu = (int)lround(2 * (1 - kb) * sc * 65536), gu = (int)lround(2 * (1 - kb) * kb / kg * sc * 65536),
        gv = (int)lround(2 * (1 - kr) * kr / kg * sc * 65536), yy = (int)lround(sy * 65536);
    const uint8_t *p = CVPixelBufferGetBaseAddressOfPlane(b, 0), *u = CVPixelBufferGetBaseAddressOfPlane(b, 1), *v = pairs ? u + 1 : CVPixelBufferGetBaseAddressOfPlane(b, 2);
    size_t row = CVPixelBufferGetBytesPerRowOfPlane(b, 0), half = CVPixelBufferGetBytesPerRowOfPlane(b, 1);
    for (long y = 0; y < *h; y++)
      for (long x = 0; x < *w; x++, q += 4) {
        size_t c = (size_t)(y / 2) * half + (size_t)(x / 2) * (pairs ? 2 : 1);
        int l = (p[(size_t)y * row + (size_t)x] - (full ? 0 : 16)) * yy + 32768, cb = u[c] - 128, cr = v[c] - 128;
        q[0] = (uint8_t)MIN(MAX((l + rv * cr) >> 16, 0), 255);
        q[1] = (uint8_t)MIN(MAX((l - gu * cb - gv * cr) >> 16, 0), 255);
        q[2] = (uint8_t)MIN(MAX((l + bu * cb) >> 16, 0), 255);
        q[3] = 255;
      }
  } else {
    const uint8_t *p = CVPixelBufferGetBaseAddress(b);
    size_t row = CVPixelBufferGetBytesPerRow(b);
    for (long y = 0; y < *h; y++, p += row)
      for (long x = 0; x < *w; x++, q += 4)
        for (int k = 0; k < 4; k++) q[k] = gray ? (k < 3 ? p[x] : 255) : at[k] < 0 ? 255 : p[x * size + at[k]];
  }
  CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  return d;
}

NSData *apx_gray_of_pixels(CVPixelBufferRef b, long *w, long *h) {
  OSType f = CVPixelBufferGetPixelFormatType(b);
  BOOL full, pairs, planes = eight_bit_planes(f, &full, &pairs);
  if (!planes && f != kCVPixelFormatType_OneComponent8) {
    NSData *d = colours(b, w, h);
    return d ? flattened(d.bytes, *w, *h, *w * 4) : nil;
  }
  *w = (long)CVPixelBufferGetWidth(b), *h = (long)CVPixelBufferGetHeight(b);  // the brightness is there already
  NSMutableData *gray = [NSMutableData dataWithLength:(NSUInteger)(*w * *h)];
  CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  const uint8_t *p = planes ? CVPixelBufferGetBaseAddressOfPlane(b, 0) : CVPixelBufferGetBaseAddress(b);
  size_t row = planes ? CVPixelBufferGetBytesPerRowOfPlane(b, 0) : CVPixelBufferGetBytesPerRow(b);
  for (long y = 0; y < *h; y++) memcpy((uint8_t *)gray.mutableBytes + y * *w, p + (size_t)y * row, (size_t)*w);
  CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  return gray;
}

CGImageRef apx_image_of_pixels(CVPixelBufferRef b) {
  long w = 0, h = 0;
  NSData *d = colours(b, &w, &h);
  if (!d) return NULL;
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
  CGImageRef image = CGImageCreate((size_t)w, (size_t)h, 8, 32, (size_t)w * 4, device_rgb(), (CGBitmapInfo)kCGImageAlphaPremultipliedLast, from, NULL, true,
                                   kCGRenderingIntentDefault);
  CGDataProviderRelease(from);
  return image;
}

@implementation CIImage (ApxPixelBuffer)
+ (CIImage *)imageWithCVPixelBuffer:(CVPixelBufferRef)b { return [[self alloc] initWithCVPixelBuffer:b options:nil]; }
+ (CIImage *)imageWithCVPixelBuffer:(CVPixelBufferRef)b options:(NSDictionary *)options { return [[self alloc] initWithCVPixelBuffer:b options:options]; }
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)b { return [self initWithCVPixelBuffer:b options:nil]; }
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)b options:(NSDictionary *)options {
  CGImageRef image = b ? apx_image_of_pixels(b) : NULL;
  self = [self initWithCGImage:image options:options];
  CGImageRelease(image);
  return self;
}
@end
