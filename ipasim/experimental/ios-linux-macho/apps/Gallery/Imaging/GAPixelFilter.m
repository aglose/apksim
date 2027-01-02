#import "GAPixelFilter.h"

typedef struct {
  size_t width, height;
  uint8_t *bytes;  // RGBA, 4 * width a row; malloc'd
} GABitmap;

static CGContextRef GABitmapContext(GABitmap bitmap) {
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef context = CGBitmapContextCreate(bitmap.bytes, bitmap.width, bitmap.height, 8, 4 * bitmap.width, space,
                                               (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGColorSpaceRelease(space);
  return context;
}

static GABitmap GABitmapFromImage(CGImageRef image) {
  GABitmap bitmap = {CGImageGetWidth(image), CGImageGetHeight(image), NULL};
  bitmap.bytes = calloc(bitmap.height, 4 * bitmap.width);
  CGContextRef context = GABitmapContext(bitmap);
  CGContextSetBlendMode(context, kCGBlendModeCopy);
  CGContextDrawImage(context, CGRectMake(0, 0, bitmap.width, bitmap.height), image);
  CGContextRelease(context);
  return bitmap;
}

static inline uint8_t GAClamp(int value) { return value < 0 ? 0 : value > 255 ? 255 : (uint8_t)value; }

// One direction of a box blur: running sums, so that the radius costs nothing.
static void GABlurLine(uint8_t *line, size_t count, size_t stride, int radius, uint8_t *copy) {
  for (int channel = 0; channel < 3; channel++) {
    for (size_t i = 0; i < count; i++) copy[i] = line[i * stride + (size_t)channel];
    int sum = 0;
    for (int i = -radius; i <= radius; i++) sum += copy[MIN(MAX(i, 0), (int)count - 1)];
    for (int i = 0; i < (int)count; i++) {
      line[(size_t)i * stride + (size_t)channel] = (uint8_t)(sum / (2 * radius + 1));
      sum += copy[MIN(i + radius + 1, (int)count - 1)] - copy[MAX(i - radius, 0)];
    }
  }
}

@implementation GAPixelFilter

+ (NSString *)nameOfFilter:(GAFilter)filter {
  return @[ @"None", @"Mono", @"Invert", @"Sepia", @"Blur" ][(NSUInteger)filter];
}

+ (UIImage *)imageByApplyingFilter:(GAFilter)filter toImage:(UIImage *)image {
  if (filter == GAFilterNone) return image;
  GABitmap bitmap = GABitmapFromImage(image.CGImage);
  size_t count = bitmap.width * bitmap.height;
  switch (filter) {
    case GAFilterMono:
    case GAFilterSepia:
      for (uint8_t *p = bitmap.bytes, *end = p + 4 * count; p < end; p += 4) {
        int grey = (299 * p[0] + 587 * p[1] + 114 * p[2] + 500) / 1000;
        BOOL sepia = filter == GAFilterSepia;
        p[0] = sepia ? GAClamp(grey + 40) : (uint8_t)grey;
        p[1] = sepia ? GAClamp(grey + 15) : (uint8_t)grey;
        p[2] = sepia ? GAClamp(grey - 20) : (uint8_t)grey;
      }
      break;
    case GAFilterInvert:
      for (uint8_t *p = bitmap.bytes, *end = p + 4 * count; p < end; p += 4) {
        // Premultiplied: a colour value is never above its alpha.
        for (int channel = 0; channel < 3; channel++) p[channel] = p[3] - p[channel];
      }
      break;
    case GAFilterBlur: {
      uint8_t *copy = malloc(MAX(bitmap.width, bitmap.height));
      for (int pass = 0; pass < 2; pass++) {
        for (size_t y = 0; y < bitmap.height; y++) GABlurLine(bitmap.bytes + 4 * bitmap.width * y, bitmap.width, 4, 8, copy);
        for (size_t x = 0; x < bitmap.width; x++) GABlurLine(bitmap.bytes + 4 * x, bitmap.height, 4 * bitmap.width, 8, copy);
      }
      free(copy);
      break;
    }
    case GAFilterNone:
      break;
  }
  CGContextRef context = GABitmapContext(bitmap);
  CGImageRef filtered = CGBitmapContextCreateImage(context);  // copies the bytes
  CGContextRelease(context);
  free(bitmap.bytes);
  UIImage *result = [UIImage imageWithCGImage:filtered scale:image.scale orientation:image.imageOrientation];
  CGImageRelease(filtered);
  return result;
}

+ (void)compareImage:(UIImage *)a withImage:(UIImage *)b largest:(double *)largest mean:(double *)mean {
  GABitmap first = GABitmapFromImage(a.CGImage), second = GABitmapFromImage(b.CGImage);
  *largest = *mean = NAN;
  if (first.width == second.width && first.height == second.height) {
    int most = 0;
    uint64_t sum = 0;
    size_t length = 4 * first.width * first.height;
    for (size_t i = 0; i < length; i++) {
      int difference = abs(first.bytes[i] - second.bytes[i]);
      most = MAX(most, difference);
      sum += (uint64_t)difference;
    }
    *largest = most;
    *mean = (double)sum / (double)(length / 4 * 3);
  }
  free(first.bytes);
  free(second.bytes);
}

@end
