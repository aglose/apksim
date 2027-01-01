// Bitmap contexts and images whose components are not bytes.
#import "check.h"

static CGContextRef context(void *data, size_t w, size_t h, size_t bits, size_t row, CFStringRef space, uint32_t info) CF_RETURNS_RETAINED {
  CGColorSpaceRef s = CGColorSpaceCreateWithName(space);
  CGContextRef c = CGBitmapContextCreate(data, w, h, bits, row, s, info);
  CGColorSpaceRelease(s);
  return c;
}
static CGImageRef image(const void *data, size_t n, size_t w, size_t h, size_t bits, size_t all, size_t row, CGColorSpaceRef space, uint32_t info, const CGFloat *decode) CF_RETURNS_RETAINED {
  CGDataProviderRef p = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:data length:n]);
  CGImageRef i = CGImageCreate(w, h, bits, all, row, space, info, p, decode, false, kCGRenderingIntentDefault);
  CGDataProviderRelease(p);
  return i;
}
#define FLOATS (kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents)
#define FLOAT32 (FLOATS | kCGBitmapByteOrder32Little)

static void contexts(void) {
  // Floats that the app wrote itself stay as they are where nothing is drawn, also those above 1
  float px[4 * 4 * 4];
  for (int i = 0; i < 64; i++) px[i] = i % 4 == 3 ? 1 : 0.12345f;
  px[0] = 2.5f;
  CGContextRef c = context(px, 4, 4, 32, 64, kCGColorSpaceExtendedSRGB, FLOAT32);
  CHECK(c, "a context of floats", "was not made");
  if (!c) return;
  CGContextSetRGBFillColor(c, 1, 0.5, 0, 1);
  CGContextFillRect(c, CGRectMake(2, 0, 2, 2));  // y up: the lower right
  float *p = CGBitmapContextGetData(c);
  CHECK(p == px, "its memory", "is another");
  NEAR(p[0], 2.5, 0, "a value above 1 that nothing was drawn on");
  NEAR(p[1], 0.12345, 1e-6, "a value that nothing was drawn on");
  const float *q = p + (3 * 4 + 3) * 4;
  NEAR(q[0], 1, 0.001, "red as a float");
  NEAR(q[1], 0.5, 0.003, "green as a float");
  NEAR(q[2], 0, 0.001, "blue as a float");
  NEAR(q[3], 1, 0, "alpha as a float");
  // Written between two drawings
  p[(1 * 4 + 1) * 4 + 2] = 0.75f;
  CGContextSetRGBFillColor(c, 0, 0, 0, 0.5);
  CGContextFillRect(c, CGRectMake(0, 0, 4, 4));
  NEAR(p[(1 * 4 + 1) * 4 + 2], 0.375, 0.004, "what the app wrote is drawn on");
  CGImageRef i = CGBitmapContextCreateImage(c);
  CHECK(CGImageGetBitsPerComponent(i) == 32 && CGImageGetBitsPerPixel(i) == 128 && CGImageGetBitmapInfo(i) & kCGBitmapFloatComponents, "its image", "%zu bits", CGImageGetBitsPerPixel(i));
  PIXEL(pixel(i, 3, 3), 128, 64, 0, 255, 2, "the image drawn");
  CGImageRelease(i);
  CGContextRelease(c);

  c = context(NULL, 2, 2, 16, 0, kCGColorSpaceSRGB, FLOATS | kCGBitmapByteOrder16Little);
  CGContextSetRGBFillColor(c, 0, 1, 0, 0.5);
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  const uint16_t *half = CGBitmapContextGetData(c);
  CHECK(CGBitmapContextGetBitsPerPixel(c) == 64 && !half[0] && abs(half[1] - 0x3800) < 8 && abs(half[3] - 0x3800) < 8, "half floats", "%x %x %x %x", half[0], half[1], half[2], half[3]);
  CGContextRelease(c);

  c = context(NULL, 2, 2, 16, 0, kCGColorSpaceSRGB, kCGImageAlphaPremultipliedLast);  // the high byte first
  CGContextSetRGBFillColor(c, 1, 0, 0.2, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  const uint8_t *b = CGBitmapContextGetData(c);
  CHECK(b[0] == 255 && b[1] == 255 && !b[2] && b[4] == 0x33 && b[5] == 0x33 && b[7] == 255, "16 bits", "%x %x %x %x %x", b[0], b[1], b[2], b[4], b[5]);
  i = CGBitmapContextCreateImage(c);
  PIXEL(pixel(i, 0, 0), 255, 0, 51, 255, 1, "an image of 16 bits");
  CGImageRelease(i);
  CGContextRelease(c);

  // Linear values: half as much light is brighter than half of sRGB
  c = context(NULL, 2, 2, 32, 0, kCGColorSpaceExtendedLinearSRGB, FLOAT32);
  CGContextSetRGBFillColor(c, 0.5, 0.5, 0.5, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  NEAR(((float *)CGBitmapContextGetData(c))[0], 0.214, 0.004, "sRGB in a linear context");
  i = CGBitmapContextCreateImage(c);
  PIXEL(pixel(i, 0, 0), 128, 128, 128, 255, 1, "and back");
  CGImageRelease(i);
  CGContextRelease(c);

  c = context(NULL, 2, 2, 32, 0, kCGColorSpaceGenericGrayGamma2_2, kCGImageAlphaNone | kCGBitmapFloatComponents | kCGBitmapByteOrder32Little);
  CGContextSetGrayFillColor(c, 0.25, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  NEAR(((float *)CGBitmapContextGetData(c))[0], 0.25, 0.003, "grey floats");
  CGContextRelease(c);
  c = context(NULL, 2, 2, 10, 0, kCGColorSpaceSRGB, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little | kCGImagePixelFormatRGB101010);
  CGContextSetRGBFillColor(c, 1, 0, 1, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  CHECK(c && (*(uint32_t *)CGBitmapContextGetData(c) & 0x3fffffff) == 0x3ff003ff, "ten bits", "%x", c ? *(uint32_t *)CGBitmapContextGetData(c) : 0);
  CGContextRelease(c);
  CHECK(!context(NULL, 2, 2, 16, 0, kCGColorSpaceSRGB, kCGImageAlphaLast), "alpha that is not multiplied in", "is taken by a context");
}

static void images(void) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(), gray = CGColorSpaceCreateDeviceGray();
  const uint8_t table[] = {255, 0, 0, 0, 255, 0, 0, 0, 255, 10, 20, 30};
  CGColorSpaceRef four = CGColorSpaceCreateIndexed(rgb, 3, table), same = CGColorSpaceCreateIndexed(rgb, 3, table);
  CHECK(CGColorSpaceGetModel(four) == kCGColorSpaceModelIndexed && CGColorSpaceGetNumberOfComponents(four) == 1 && CGColorSpaceGetColorTableCount(four) == 4, "an indexed space", "has %zu colours", CGColorSpaceGetColorTableCount(four));
  uint8_t back[12] = {0};
  CGColorSpaceGetColorTable(four, back);
  CHECK(!memcmp(back, table, 12) && CGColorSpaceGetBaseColorSpace(four) == rgb && CFEqual(four, same), "its table and base", "are others");
  CHECK(!CGColorSpaceCreateIndexed(rgb, 256, table) && !CGColorSpaceCreateIndexed(four, 3, table), "what is no indexed space", "was made");
  const uint8_t two = 0x1b;  // 0, 1, 2, 3 in two bits each
  CGImageRef i = image(&two, 1, 4, 1, 2, 2, 1, four, kCGImageAlphaNone, NULL);
  PIXEL(pixel(i, 0, 0), 255, 0, 0, 255, 0, "index 0");
  PIXEL(pixel(i, 2, 0), 0, 0, 255, 255, 0, "index 2");
  PIXEL(pixel(i, 3, 0), 10, 20, 30, 255, 0, "index 3");
  CGImageRef cut = CGImageCreateWithImageInRect(i, CGRectMake(1, 0, 2, 1));
  PIXEL(pixel(cut, 0, 0), 0, 255, 0, 255, 0, "a part of it");
  CGImageRelease(cut);
  CGImageRef less = CGImageCreateWithMaskingColors(i, (CGFloat[]){2, 2});
  CHECK(pixel(less, 2, 0).a == 0 && pixel(less, 1, 0).a == 255, "an index masked out", "%d %d", pixel(less, 2, 0).a, pixel(less, 1, 0).a);
  CGImageRelease(less);
  CGImageRelease(i);
  i = image((uint8_t[]){1, 0, 9, 3}, 4, 4, 1, 8, 8, 4, four, kCGImageAlphaNone, (CGFloat[]){3, -252});  // 3 - index
  PIXEL(pixel(i, 0, 0), 0, 0, 255, 255, 0, "decoded to another index");
  PIXEL(pixel(i, 2, 0), 255, 0, 0, 255, 0, "an index outside of the table");
  CGImageRelease(i);

  const float f[] = {1, 0.5, 0, 0.25, 0.25, 4};
  i = image(f, sizeof f, 2, 1, 32, 96, 24, rgb, kCGBitmapFloatComponents | kCGBitmapByteOrder32Little, NULL);
  PIXEL(pixel(i, 0, 0), 255, 128, 0, 255, 0, "three floats");
  PIXEL(pixel(i, 1, 0), 64, 64, 255, 255, 0, "a float above 1");
  CGImageRelease(i);
  const uint16_t half[] = {0x3c00, 0, 0x3800, 0x3800};
  i = image(half, 8, 1, 1, 16, 64, 8, rgb, kCGImageAlphaLast | kCGBitmapFloatComponents | kCGBitmapByteOrder16Little, NULL);
  PIXEL(pixel(i, 0, 0), 255, 0, 128, 128, 1, "half floats with alpha");
  CGImageRelease(i);
  const uint16_t wide[] = {0x0000, 0x8000, 0xffff};
  i = image(wide, 6, 3, 1, 16, 16, 6, gray, kCGImageAlphaNone | kCGBitmapByteOrder16Little, NULL);
  PIXEL(pixel(i, 1, 0), 128, 128, 128, 255, 0, "grey of 16 bits");
  CGImageRelease(i);
  const uint8_t green[] = {0xe0, 0x07};
  i = image(green, 2, 1, 1, 5, 16, 2, rgb, kCGImagePixelFormatRGB565 | kCGBitmapByteOrder16Little, NULL);
  PIXEL(pixel(i, 0, 0), 0, 255, 0, 255, 0, "565");
  CGImageRelease(i);
  const uint8_t nibbles[] = {0xf0, 0x80, 0xff};  // f08, 0ff
  i = image(nibbles, 3, 2, 1, 4, 12, 3, rgb, kCGImageAlphaNone, NULL);
  PIXEL(pixel(i, 0, 0), 255, 0, 136, 255, 0, "three times four bits");
  PIXEL(pixel(i, 1, 0), 0, 255, 255, 255, 0, "the next, which begins inside a byte");
  CGImageRelease(i);
  i = image(half, 8, 2, 2, 16, 64, 16, rgb, kCGImageAlphaLast | kCGBitmapFloatComponents | kCGBitmapByteOrder16Little, NULL);
  CHECK(pixel(i, 1, 1).a == 0, "data that is too short", "has something");
  CGImageRelease(i);
  CGColorSpaceRelease(four);
  CGColorSpaceRelease(same);
  CGColorSpaceRelease(rgb);
  CGColorSpaceRelease(gray);
}
void formats(void) {
  contexts();
  images();
}
