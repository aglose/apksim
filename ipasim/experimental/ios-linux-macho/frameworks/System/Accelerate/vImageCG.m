// vImage's way between CGImage and buffers. An image is drawn as 32-bit sRGB and put in the layout asked for from
// there. APX_NO_ARC
#import <Foundation/Foundation.h>
#include <Accelerate/Accelerate.h>
#include <stdlib.h>
#include <string.h>
#include "apx.h"
#include "CoreGraphics/CGPrivate.h"

vImage_Error vImageBuffer_Init(vImage_Buffer *b, vImagePixelCount height, vImagePixelCount width, uint32_t bits, vImage_Flags flags) {
  if (!b) return kvImageNullPointerArgument;
  size_t row = ((width * bits + 7) / 8 + 63) & ~(size_t)63;
  *b = (vImage_Buffer){NULL, height, width, row};
  if (flags & kvImageNoAllocate) return 64;  // the alignment that is best
  b->data = malloc(row * height ?: 1);
  return b->data ? kvImageNoError : kvImageMemoryAllocationError;
}

// Where alpha and the first color are; -1: none. A byte that is at n in the big-endian pixel is at n ^ swapped.
typedef struct { int channels, alpha, color, premultiplied, bytes, swapped; } Layout;
static bool layout(const vImage_CGImageFormat *f, Layout *l) {
  CGImageAlphaInfo a = f->bitmapInfo & kCGBitmapAlphaInfoMask;
  uint32_t order = f->bitmapInfo & kCGBitmapByteOrderMask;
  bool gray = f->colorSpace && CGColorSpaceGetNumberOfComponents(f->colorSpace) == 1, first = a == kCGImageAlphaFirst || a == kCGImageAlphaPremultipliedFirst;
  l->bytes = (int)f->bitsPerComponent / 8;
  l->channels = l->bytes ? (int)(f->bitsPerPixel / f->bitsPerComponent) : 0;
  l->premultiplied = a == kCGImageAlphaPremultipliedFirst || a == kCGImageAlphaPremultipliedLast;
  l->swapped = order == kCGBitmapByteOrder32Little ? 3 : order == kCGBitmapByteOrder16Little ? 1 : 0;
  int colors = a == kCGImageAlphaOnly ? 0 : gray ? 1 : 3;
  l->alpha = a == kCGImageAlphaOnly || first ? 0 : a == kCGImageAlphaLast || a == kCGImageAlphaPremultipliedLast ? colors : -1;
  l->color = !colors ? -1 : first || a == kCGImageAlphaNoneSkipFirst ? 1 : 0;
  return (l->bytes == 1 || l->bytes == 2 || (l->bytes == 4 && f->bitmapInfo & kCGBitmapFloatComponents)) && f->bitsPerPixel % f->bitsPerComponent == 0 &&
         l->channels <= 4 && l->channels >= colors + (l->alpha >= 0) && l->bytes * l->channels % (l->swapped + 1) == 0;
}
static void put(uint8_t *pixel, const Layout *l, int channel, float v) {
  uint32_t u;
  if (l->bytes == 4) memcpy(&u, &v, 4);
  else u = (uint32_t)(v * (l->bytes == 1 ? 255 : 65535) + 0.5f);
  for (int i = 0; i < l->bytes; i++)
    pixel[(channel * l->bytes + i) ^ l->swapped] = (uint8_t)(u >> 8 * (l->bytes - 1 - i));
}
static float get(const uint8_t *pixel, const Layout *l, int channel) {
  uint32_t u = 0;
  for (int i = 0; i < l->bytes; i++)
    u |= (uint32_t)pixel[(channel * l->bytes + i) ^ l->swapped] << 8 * (l->bytes - 1 - i);
  if (l->bytes < 4) return (float)u / (l->bytes == 1 ? 255 : 65535);
  float v;
  memcpy(&v, &u, 4);
  return v;
}

// Spaces whose numbers are taken as they are; the gray of a color of sRGB is its luma.
static bool plain(CGColorSpaceRef space) {
  static CGColorSpaceRef known[4];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    known[0] = CGColorSpaceCreateDeviceRGB();
    known[1] = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    known[2] = CGColorSpaceCreateDeviceGray();
    known[3] = CGColorSpaceCreateWithName(kCGColorSpaceGenericGrayGamma2_2);
  });
  bool is = !space;
  for (int i = 0; i < 4; i++) is = is || CFEqual(space, known[i]);
  return is;
}
static bool usable(CGColorSpaceRef space) {
  CGColorSpaceModel m = space ? CGColorSpaceGetModel(space) : kCGColorSpaceModelRGB;
  return m == kCGColorSpaceModelRGB || m == kCGColorSpaceModelMonochrome;
}
// Straight colors, three numbers that are equal for gray ones. NULL: sRGB.
static void convert(CGColorSpaceRef from, CGColorSpaceRef to, float v[3]) {
  CGFloat rgba[4] = {v[0], v[1], v[2], 1}, own[5];
  if (from) ApxColorToSRGB(from, CGColorSpaceGetNumberOfComponents(from) == 1 ? (CGFloat[]){v[0], 1} : (CGFloat[]){v[0], v[1], v[2], 1}, rgba);
  if (to && ApxColorFromSRGB(to, rgba, own)) {
    bool one = CGColorSpaceGetNumberOfComponents(to) == 1;
    for (int i = 0; i < 3; i++) rgba[i] = own[one ? 0 : i];
  }
  for (int i = 0; i < 3; i++) v[i] = (float)rgba[i];
}

@interface ApxImageConverter : NSObject {
 @public
  Layout from, to;
  float background[3];
  CGColorSpaceRef from_space, to_space;  // NULL: plain
}
@end
@implementation ApxImageConverter
- (CFTypeID)_cfTypeID { return vImageConverter_GetTypeID(); }
- (void)dealloc {
  CGColorSpaceRelease(from_space);
  CGColorSpaceRelease(to_space);
  [super dealloc];
}
@end
CFTypeID vImageConverter_GetTypeID(void) { return (CFTypeID)[ApxImageConverter class]; }
vImageConverterRef vImageConverter_CreateWithCGImageFormat(const vImage_CGImageFormat *from,
                                                           const vImage_CGImageFormat *to, const CGFloat *background,
                                                           vImage_Flags flags, vImage_Error *error) {
  vImage_Error none;
  if (!error) error = &none;
  ApxImageConverter *c = [[ApxImageConverter alloc] init];
  *error = !from || !to ? kvImageNullPointerArgument
           : layout(from, &c->from) && layout(to, &c->to) ? kvImageNoError : kvImageInvalidImageFormat;
  if (*error) {
    [c release];
    return NULL;
  }
  if (!usable(from->colorSpace) || !usable(to->colorSpace)) apx_gap("vImageConverter: color spaces that are neither RGB nor gray; taken as sRGB");
  else if (from->colorSpace != to->colorSpace && !(from->colorSpace && to->colorSpace && CFEqual(from->colorSpace, to->colorSpace))) {
    if (!plain(from->colorSpace)) c->from_space = CGColorSpaceRetain(from->colorSpace);
    if (!plain(to->colorSpace)) c->to_space = CGColorSpaceRetain(to->colorSpace);
  }
  for (int i = 0; background && i < 3; i++)
    c->background[i] = (float)background[c->to.channels - (c->to.alpha >= 0) < 3 ? 0 : i];
  return (vImageConverterRef)c;
}
void vImageConverter_Retain(vImageConverterRef c) { if (c) CFRetain(c); }
void vImageConverter_Release(vImageConverterRef c) { if (c) CFRelease(c); }
unsigned long vImageConverter_GetNumberOfSourceBuffers(vImageConverterRef c) { return 1; }
unsigned long vImageConverter_GetNumberOfDestinationBuffers(vImageConverterRef c) { return 1; }
vImage_Error vImageConverter_MustOperateOutOfPlace(vImageConverterRef converter, const vImage_Buffer *s,
                                                   const vImage_Buffer *d, vImage_Flags flags) {
  const ApxImageConverter *c = (const ApxImageConverter *)converter;
  return c->from.bytes * c->from.channels == c->to.bytes * c->to.channels ? kvImageNoError
                                                                          : kvImageOutOfPlaceOperationRequired;
}
vImage_Error vImageConvert_AnyToAny(vImageConverterRef converter, const vImage_Buffer *src, const vImage_Buffer *dest,
                                    void *temp, vImage_Flags flags) {
  if (flags & kvImageGetTempBufferSize) return 0;
  const ApxImageConverter *c = (const ApxImageConverter *)converter;
  if (!c || !src || !dest || !src->data || !dest->data) return kvImageNullPointerArgument;
  if (dest->width > src->width || dest->height > src->height) return kvImageRoiLargerThanInputBuffer;
  const Layout *from = &c->from, *to = &c->to;
  size_t in = (size_t)(from->bytes * from->channels), out = (size_t)(to->bytes * to->channels);
  bool gray = from->color >= 0 && from->channels - (from->alpha >= 0) < 3,
       to_gray = to->color >= 0 && to->channels - (to->alpha >= 0) < 3;
  bool turns = (c->from_space || c->to_space) && from->color >= 0;
  float before[3] = {0, 0, 0}, after[3] = {0, 0, 0};  // neighbours are often alike
  if (turns) convert(c->from_space, c->to_space, after);
  for (size_t y = 0; y < dest->height; y++) {
    const uint8_t *p = (const uint8_t *)src->data + y * src->rowBytes;
    uint8_t *q = (uint8_t *)dest->data + y * dest->rowBytes;
    for (size_t x = 0; x < dest->width; x++, p += in, q += out) {
      float v[3] = {0, 0, 0}, a = from->alpha >= 0 ? get(p, from, from->alpha) : 1;
      for (int i = 0; from->color >= 0 && i < 3; i++) v[i] = get(p, from, from->color + (gray ? 0 : i));
      if (turns) {
        float k = from->premultiplied ? a : 1;
        for (int i = 0; i < 3; i++) v[i] = k > 0 ? v[i] / k : 0;
        if (memcmp(v, before, sizeof v)) {
          memcpy(before, v, sizeof v);
          memcpy(after, v, sizeof v);
          convert(c->from_space, c->to_space, after);
        }
        for (int i = 0; i < 3; i++) v[i] = after[i] * k;
      }
      // Colors go without alpha in between, and one on top of the background when there is no room for alpha.
      for (int i = 0; i < 3; i++) {
        if (to->alpha < 0) v[i] = (from->premultiplied ? v[i] : v[i] * a) + (1 - a) * c->background[i];
        else if (from->premultiplied && !to->premultiplied) v[i] = a > 0 ? (v[i] > a ? 1 : v[i] / a) : 0;
        else if (!from->premultiplied && to->premultiplied) v[i] *= a;
      }
      uint8_t pixel[16];
      memset(pixel, 255, sizeof pixel);
      if (to->alpha >= 0) put(pixel, to, to->alpha, a);
      if (to_gray) put(pixel, to, to->color, gray || c->to_space ? v[0] : 0.2126f * v[0] + 0.7152f * v[1] + 0.0722f * v[2]);
      else if (to->color >= 0) for (int i = 0; i < 3; i++) put(pixel, to, to->color + i, v[i]);
      memcpy(q, pixel, out);
    }
  }
  return kvImageNoError;
}

vImage_Error vImageBuffer_InitWithCGImage(vImage_Buffer *b, vImage_CGImageFormat *f, const CGFloat *background, CGImageRef image, vImage_Flags flags) {
  if (!b || !f || !image) return kvImageNullPointerArgument;
  if (!f->bitsPerComponent && !f->bitsPerPixel) {  // an empty format takes the image's own
    f->bitsPerComponent = (uint32_t)CGImageGetBitsPerComponent(image);
    f->bitsPerPixel = (uint32_t)CGImageGetBitsPerPixel(image);
    f->colorSpace = CGColorSpaceRetain(CGImageGetColorSpace(image));
    f->bitmapInfo = CGImageGetBitmapInfo(image);
  }
  Layout l;
  if (!layout(f, &l)) return kvImageInvalidImageFormat;
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  vImage_Error e = kvImageNoError;
  if (!(flags & kvImageNoAllocate)) e = vImageBuffer_Init(b, h, w, f->bitsPerPixel, 0);
  else if (!b->data || b->width != w || b->height != h) e = kvImageBufferSizeMismatch;
  if (e) return e;
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  uint8_t *drawn = calloc(w * h ?: 1, 4);
  CGContextRef c = drawn ? CGBitmapContextCreate(drawn, w, h, 8, w * 4, rgb, kCGImageAlphaPremultipliedLast) : NULL;
  CGColorSpaceRelease(rgb);
  if (!c) {
    free(drawn);
    if (!(flags & kvImageNoAllocate)) { free(b->data); b->data = NULL; }
    return kvImageMemoryAllocationError;
  }
  CGRect all = CGRectMake(0, 0, w, h);
  if (l.alpha < 0 && background) {
    CGContextSetRGBFillColor(c, background[0], background[1], background[2], 1);
    CGContextFillRect(c, all);
  }
  CGContextDrawImage(c, all, image);
  CGContextRelease(c);
  bool gray = l.color >= 0 && l.channels - (l.alpha >= 0) < 3;
  size_t size = (size_t)(l.channels * l.bytes);
  bool turns = usable(f->colorSpace) && !plain(f->colorSpace);
  uint8_t before[4] = {0};
  float after[3] = {0};
  for (size_t y = 0; y < h; y++) {
    const uint8_t *p = drawn + y * w * 4;
    uint8_t *q = (uint8_t *)b->data + y * b->rowBytes;
    memset(q, 255, w * size);
    for (size_t x = 0; x < w; x++, p += 4, q += size) {
      float v[3], a = p[3] / 255.0f;
      for (int i = 0; i < 3; i++) v[i] = l.premultiplied || l.alpha < 0 ? p[i] / 255.0f : p[3] ? (p[i] > p[3] ? 1 : (float)p[i] / p[3]) : 0;
      if (turns && a > 0) {
        if (memcmp(p, before, 4)) {
          memcpy(before, p, 4);
          for (int i = 0; i < 3; i++) after[i] = p[i] > p[3] ? 1 : (float)p[i] / p[3];
          convert(NULL, f->colorSpace, after);
        }
        for (int i = 0; i < 3; i++) v[i] = after[i] * (l.premultiplied || l.alpha < 0 ? a : 1);
      }
      if (l.alpha >= 0) put(q, &l, l.alpha, a);
      if (gray) put(q, &l, l.color, turns ? v[0] : 0.2126f * v[0] + 0.7152f * v[1] + 0.0722f * v[2]);
      else if (l.color >= 0)
        for (int i = 0; i < 3; i++) put(q, &l, l.color + i, v[i]);
    }
  }
  free(drawn);
  return kvImageNoError;
}

typedef struct { void (*callback)(void *, void *); void *user; } Owner;
static void let_go(void *info, const void *data, size_t size) {
  Owner *o = info;
  if (o->callback) o->callback(o->user, (void *)data);
  else free((void *)data);
  free(o);
}
CGImageRef vImageCreateCGImageFromBuffer(const vImage_Buffer *b, const vImage_CGImageFormat *f, void (*callback)(void *, void *), void *user,
                                         vImage_Flags flags, vImage_Error *error) {
  vImage_Error none;
  if (!error) error = &none;
  if (!b || !b->data || !f) { *error = kvImageNullPointerArgument; return NULL; }
  size_t bytes = b->rowBytes * b->height;
  void *data = b->data;
  Owner *o = calloc(1, sizeof *o);
  if (flags & kvImageNoAllocate) *o = (Owner){callback, user};  // the image takes the buffer
  else {
    data = malloc(bytes);
    memcpy(data, b->data, bytes);
  }
  CGDataProviderRef provider = CGDataProviderCreateWithData(o, data, bytes, let_go);
  CGColorSpaceRef space = f->colorSpace ? CGColorSpaceRetain(f->colorSpace) : CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate(b->width, b->height, f->bitsPerComponent, f->bitsPerPixel, b->rowBytes, space, f->bitmapInfo, provider, f->decode,
                                   false, f->renderingIntent);
  CGColorSpaceRelease(space);
  CGDataProviderRelease(provider);
  *error = image ? kvImageNoError : kvImageInvalidImageFormat;
  return image;
}
