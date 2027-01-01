// CGDataProvider, CGDataConsumer, CGImage: pixels in any of the formats apps make, converted to cairo's on first use.
// APX_NO_ARC
#import "CGInternal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// ---- Data providers and consumers ----

@implementation ApxCGDataProvider
- (void)dealloc {
  if (release) release(info, bytes, size);
  [data release];
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGDataProviderGetTypeID(); }
@end

CFTypeID CGDataProviderGetTypeID(void) { return (CFTypeID)[ApxCGDataProvider class]; }
CGDataProviderRef CGDataProviderCreateWithData(void *info, const void *data, size_t size,
                                               CGDataProviderReleaseDataCallback release) {
  ApxCGDataProvider *p = [[ApxCGDataProvider alloc] init];
  p->info = info;
  p->bytes = data;
  p->size = data ? size : 0;
  p->release = release;
  return (CGDataProviderRef)p;
}
CGDataProviderRef CGDataProviderCreateWithCFData(CFDataRef data) {
  if (!data) return NULL;
  ApxCGDataProvider *p = [[ApxCGDataProvider alloc] init];
  p->data = [(NSData *)data copy];
  p->bytes = [p->data bytes];
  p->size = [p->data length];
  return (CGDataProviderRef)p;
}
CGDataProviderRef CGDataProviderCreateWithURL(CFURLRef url) {
  return CGDataProviderCreateWithCFData((CFDataRef)[NSData dataWithContentsOfURL:(NSURL *)url]);
}
CGDataProviderRef CGDataProviderCreateWithFilename(const char *path) {
  return path ? CGDataProviderCreateWithCFData(
                    (CFDataRef)[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]])
              : NULL;
}
CGDataProviderRef CGDataProviderRetain(CGDataProviderRef p) { return (CGDataProviderRef)[(id)p retain]; }
void CGDataProviderRelease(CGDataProviderRef p) { [(id)p release]; }
CFDataRef CGDataProviderCopyData(CGDataProviderRef provider) {
  ApxCGDataProvider *p = (ApxCGDataProvider *)provider;
  if (!p) return NULL;
  return (CFDataRef)(p->data ? [p->data retain] : [[NSData alloc] initWithBytes:p->bytes length:p->size]);
}

@interface ApxCGDataConsumer : NSObject {
 @public
  NSMutableData *data;
  NSURL *url;
  void *info;
  CGDataConsumerCallbacks callbacks;
}
@end
@implementation ApxCGDataConsumer
- (void)dealloc {
  if (url) [data writeToURL:url atomically:YES];
  if (callbacks.releaseConsumer) callbacks.releaseConsumer(info);
  [data release];
  [url release];
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGDataConsumerGetTypeID(); }
@end
CFTypeID CGDataConsumerGetTypeID(void) { return (CFTypeID)[ApxCGDataConsumer class]; }
CGDataConsumerRef CGDataConsumerCreateWithCFData(CFMutableDataRef data) {
  if (!data) return NULL;
  ApxCGDataConsumer *c = [[ApxCGDataConsumer alloc] init];
  c->data = [(NSMutableData *)data retain];
  return (CGDataConsumerRef)c;
}
CGDataConsumerRef CGDataConsumerCreateWithURL(CFURLRef url) {
  if (!url) return NULL;
  ApxCGDataConsumer *c = [[ApxCGDataConsumer alloc] init];
  c->data = [[NSMutableData alloc] init];
  c->url = [(NSURL *)url retain];
  return (CGDataConsumerRef)c;
}
void ApxCGDataConsumerPut(CGDataConsumerRef ref, const void *bytes, size_t count) {
  ApxCGDataConsumer *c = (ApxCGDataConsumer *)ref;
  if (c->callbacks.putBytes) c->callbacks.putBytes(c->info, bytes, count);
  else [c->data appendBytes:bytes length:count];
}
CGDataConsumerRef CGDataConsumerCreate(void *info, const CGDataConsumerCallbacks *callbacks) {
  if (!callbacks || !callbacks->putBytes) return NULL;
  ApxCGDataConsumer *c = [[ApxCGDataConsumer alloc] init];
  c->info = info;
  c->callbacks = *callbacks;
  return (CGDataConsumerRef)c;
}
CGDataConsumerRef CGDataConsumerRetain(CGDataConsumerRef c) { return (CGDataConsumerRef)[(id)c retain]; }
void CGDataConsumerRelease(CGDataConsumerRef c) { [(id)c release]; }

// ---- Images ----

@implementation ApxCGImage
- (void)dealloc {
  if (surface) cairo_surface_destroy(surface);
  if (swapped) cairo_surface_destroy(swapped);
  [space release];
  [provider release];
  [file release];
  [parent release];
  [type release];
  free(decode);
  free(maskingColors);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGImageGetTypeID(); }
- (NSString *)description {
  return [NSString stringWithFormat:@"<CGImage %p> %zu x %zu, %zu bpc, %zu bpp, info 0x%x", (void *)self, width, height,
                                    bitsPerComponent, bitsPerPixel, (unsigned)bitmapInfo];
}
@end

CFTypeID CGImageGetTypeID(void) { return (CFTypeID)[ApxCGImage class]; }
static ApxCGImage *obj(CGImageRef i) { return (ApxCGImage *)i; }

CGImageRef CGImageCreate(size_t width, size_t height, size_t bpc, size_t bpp, size_t bpr, CGColorSpaceRef space,
                         CGBitmapInfo info, CGDataProviderRef provider, const CGFloat *decode, bool interpolate,
                         CGColorRenderingIntent intent) {
  if (!width || !height || !provider || !bpr || width > 65535 || height > 65535) return NULL;
  if (bpr < (width * bpp + 7) / 8) return NULL;
  ApxCGImage *i = [[ApxCGImage alloc] init];
  i->width = width;
  i->height = height;
  i->bitsPerComponent = bpc;
  i->bitsPerPixel = bpp;
  i->bytesPerRow = bpr;
  i->space = (ApxCGColorSpace *)(space ? CGColorSpaceRetain(space) : CGColorSpaceCreateDeviceRGB());
  i->bitmapInfo = info;
  i->provider = [(ApxCGDataProvider *)provider retain];
  if (decode) {
    i->decodeCount = CGColorSpaceGetNumberOfComponents((CGColorSpaceRef)i->space) * 2;
    i->decode = malloc(i->decodeCount * sizeof(CGFloat));
    memcpy(i->decode, decode, i->decodeCount * sizeof(CGFloat));
  }
  i->interpolate = interpolate;
  i->intent = intent;
  return (CGImageRef)i;
}

CGImageRef CGImageMaskCreate(size_t width, size_t height, size_t bpc, size_t bpp, size_t bpr,
                             CGDataProviderRef provider, const CGFloat *decode, bool interpolate) {
  CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
  CGImageRef image = CGImageCreate(width, height, bpc, bpp, bpr, gray, (CGBitmapInfo)kCGImageAlphaNone, provider,
                                   decode, interpolate, kCGRenderingIntentDefault);
  CGColorSpaceRelease(gray);
  ApxCGImage *i = obj(image);
  if (i) {
    i->isMask = true;
    [i->space release];
    i->space = nil;
  }
  return image;
}

CGImageRef ApxCGImageCreateWithSurface(cairo_surface_t *surface) {
  if (!surface || cairo_surface_status(surface)) return NULL;
  cairo_surface_flush(surface);
  ApxCGImage *i = [[ApxCGImage alloc] init];
  i->surface = cairo_surface_reference(surface);
  i->width = cairo_image_surface_get_width(surface);
  i->height = cairo_image_surface_get_height(surface);
  i->bitsPerComponent = 8;
  i->bitsPerPixel = 32;
  i->bytesPerRow = i->width * 4;
  i->space = (ApxCGColorSpace *)CGColorSpaceCreateDeviceRGB();
  i->bitmapInfo = (CGBitmapInfo)((cairo_image_surface_get_format(surface) == CAIRO_FORMAT_RGB24
                                      ? (uint32_t)kCGImageAlphaNoneSkipFirst
                                      : (uint32_t)kCGImageAlphaPremultipliedFirst) |
                                 kCGBitmapByteOrder32Little);
  return (CGImageRef)i;
}

static bool opaque(cairo_surface_t *s) {
  int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s),
      stride = cairo_image_surface_get_stride(s);
  const uint8_t *p = cairo_image_surface_get_data(s);
  for (int y = 0; y < h; y++, p += stride)
    for (int x = 0; x < w; x++)
      if (p[x * 4 + 3] != 255) return false;
  return true;
}

CGImageRef ApxCGImageCreateDecoded(cairo_surface_t *surface, CFStringRef type, bool opaque) {
  CGImageRef image = ApxCGImageCreateWithSurface(surface);
  if (!image) return NULL;
  // What ImageIO says of a decoded file: RGBA in that order, not premultiplied; the bytes are made when asked for.
  obj(image)->bitmapInfo = (CGBitmapInfo)(opaque ? kCGImageAlphaNoneSkipLast : kCGImageAlphaLast);
  obj(image)->type = [(id)type copy];
  return image;
}

static CGImageRef decode_file(CGDataProviderRef provider, NSString *type) {
  ApxCGDataProvider *p = (ApxCGDataProvider *)provider;
  if (!p) return NULL;
  cairo_surface_t *s = apx_image_decode(p->bytes, p->size);
  if (!s) return NULL;
  CGImageRef image = ApxCGImageCreateDecoded(s, (CFStringRef)type, opaque(s));
  cairo_surface_destroy(s);
  if ([type isEqualToString:@"public.png"] && obj(image)->bitmapInfo == (CGBitmapInfo)kCGImageAlphaLast)
    obj(image)->file = [p retain];
  return image;
}
CGImageRef CGImageCreateWithPNGDataProvider(CGDataProviderRef p, const CGFloat *decode, bool interpolate,
                                            CGColorRenderingIntent intent) {
  ApxCGDataProvider *d = (ApxCGDataProvider *)p;
  return d && d->size > 8 && !memcmp(d->bytes, "\x89PNG", 4) ? decode_file(p, @"public.png") : NULL;
}
CGImageRef CGImageCreateWithJPEGDataProvider(CGDataProviderRef p, const CGFloat *decode, bool interpolate,
                                             CGColorRenderingIntent intent) {
  ApxCGDataProvider *d = (ApxCGDataProvider *)p;
  return d && d->size > 4 && !memcmp(d->bytes, "\xFF\xD8", 2) ? decode_file(p, @"public.jpeg") : NULL;
}

CGImageRef CGImageRetain(CGImageRef i) { return (CGImageRef)[(id)i retain]; }
void CGImageRelease(CGImageRef i) { [(id)i release]; }
CGImageRef CGImageCreateCopy(CGImageRef i) { return CGImageRetain(i); }

static ApxCGImage *twin(ApxCGImage *from) {
  ApxCGImage *i = [[ApxCGImage alloc] init];
  i->width = from->width, i->height = from->height;
  i->bitsPerComponent = from->bitsPerComponent, i->bitsPerPixel = from->bitsPerPixel,
  i->bytesPerRow = from->bytesPerRow;
  i->space = [from->space retain];
  i->bitmapInfo = from->bitmapInfo;
  i->provider = [from->provider retain];
  i->isMask = from->isMask, i->interpolate = from->interpolate, i->intent = from->intent;
  i->type = [from->type retain];
  return i;
}

CGImageRef CGImageCreateCopyWithColorSpace(CGImageRef image, CGColorSpaceRef space) {
  if (!image || !space || obj(image)->isMask) return NULL;
  if (CGColorSpaceGetNumberOfComponents(space) != CGColorSpaceGetNumberOfComponents((CGColorSpaceRef)obj(image)->space))
    return NULL;
  cairo_surface_t *s = ApxCGImageGetSurface(image);
  ApxCGImage *i = twin(obj(image));
  [i->space release];
  i->space = [(ApxCGColorSpace *)space retain];
  if (s) i->surface = cairo_surface_reference(s);
  return (CGImageRef)i;
}

// ---- Conversion to cairo's formats ----

static int sample(const uint8_t *row, size_t x, int bits) {  // to 8 bits
  switch (bits) {
    case 1: return row[x >> 3] >> (7 - (x & 7)) & 1 ? 255 : 0;
    case 2: return (row[x >> 2] >> (6 - 2 * (x & 3)) & 3) * 85;
    case 4: return (row[x >> 1] >> (x & 1 ? 0 : 4) & 15) * 17;
    default: return row[x];
  }
}
static int decoded(const CGFloat *d, int channel, int v) {
  if (!d) return v;
  CGFloat f = d[2 * channel] + (d[2 * channel + 1] - d[2 * channel]) * v / 255;
  return f <= 0 ? 0 : f >= 1 ? 255 : (int)(f * 255 + 0.5);
}

static cairo_surface_t *convert_rare(ApxCGImage *i, const uint8_t *bytes, size_t size) {
  ApxPixels *f = malloc(sizeof *f);
  cairo_surface_t *s = NULL;
  if (!f || !ApxPixelsDescribe(f, i->bitsPerComponent, i->bitsPerPixel, i->space, i->bitmapInfo)) {
    apx_gap("CGImage: a pixel format without a meaning here");
  } else {
    s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)i->width, (int)i->height);
    uint8_t *out = cairo_image_surface_get_data(s);
    size_t stride = (size_t)cairo_image_surface_get_stride(s), row = (i->width * i->bitsPerPixel + 7) / 8;
    for (size_t y = 0; out && y < i->height && y * i->bytesPerRow + row <= size; y++)  // short data: the rest stays transparent
      for (size_t x = 0; x < i->width; x++) ApxPixelToCairo(f, bytes + y * i->bytesPerRow, x, i->decode, i->maskingColors, out + y * stride + x * 4);
    cairo_surface_mark_dirty(s);
  }
  free(f);
  return s;
}

static cairo_surface_t *convert(ApxCGImage *i) {
  const uint8_t *bytes = i->provider ? i->provider->bytes : NULL;
  size_t size = i->provider ? i->provider->size : 0;
  int w = (int)i->width, h = (int)i->height;
  if (!bytes) return NULL;
  if (i->isMask) {
    if (i->bitsPerPixel != 1 && i->bitsPerPixel != 2 && i->bitsPerPixel != 4 && i->bitsPerPixel != 8) return NULL;
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_A8, w, h);
    if (cairo_surface_status(s)) return s;
    uint8_t *out = cairo_image_surface_get_data(s);
    int stride = cairo_image_surface_get_stride(s);
    for (int y = 0; y < h && (y + 1) * i->bytesPerRow <= size; y++)
      for (int x = 0; x < w; x++)
        out[y * stride + x] = 255 - decoded(i->decode, 0, sample(bytes + y * i->bytesPerRow, x, (int)i->bitsPerPixel));
    cairo_surface_mark_dirty(s);
    return s;
  }
  CGImageAlphaInfo alpha = (CGImageAlphaInfo)(i->bitmapInfo & kCGBitmapAlphaInfoMask);
  uint32_t order = i->bitmapInfo & kCGBitmapByteOrderMask;
  CGColorSpaceModel model = i->space->model;
  int color = model == kCGColorSpaceModelMonochrome ? 1 : model == kCGColorSpaceModelCMYK ? 4 : 3;
  if (alpha == kCGImageAlphaOnly) color = 0;
  bool first =
      alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaFirst || alpha == kCGImageAlphaNoneSkipFirst;
  bool has = alpha != kCGImageAlphaNone,
       real = has && alpha != kCGImageAlphaNoneSkipLast && alpha != kCGImageAlphaNoneSkipFirst;
  bool premultiplied = alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaPremultipliedLast;
  int channels = color + (has ? 1 : 0), bits = (int)i->bitsPerComponent, bpp = (int)i->bitsPerPixel;
  bool packed = bits == 5 && bpp == 16, small = bits < 8 && !packed;
  if ((i->bitmapInfo & (kCGBitmapFloatComponents | kCGImagePixelFormatMask)) || (!packed && !small && bits != 8) ||
      (small && (channels != 1 || bpp != bits)) || (!packed && bpp < bits * channels) || model > kCGColorSpaceModelCMYK)
    return convert_rare(i, bytes, size);
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  if (cairo_surface_status(s)) return s;
  uint8_t *out = cairo_image_surface_get_data(s);
  int stride = cairo_image_surface_get_stride(s), step = bpp / 8;
  bool little32 = order == kCGBitmapByteOrder32Little && bpp == 32, little16 = order == kCGBitmapByteOrder16Little;
  for (int y = 0; y < h; y++) {
    if ((size_t)y * i->bytesPerRow + ((size_t)w * bpp + 7) / 8 > size) break;  // short data: the rest stays transparent
    const uint8_t *row = bytes + (size_t)y * i->bytesPerRow;
    uint8_t *q = out + (size_t)y * stride;
    if (little32 && premultiplied && first && color == 3 && !i->decode && !i->maskingColors && bits == 8) {
      memcpy(q, row, (size_t)w * 4);
      continue;
    }
    for (int x = 0; x < w; x++, q += 4) {
      int c[5] = {0, 0, 0, 0, 0}, a = 255;
      if (packed) {
        unsigned v = little16 ? row[2 * x] | row[2 * x + 1] << 8 : row[2 * x] << 8 | row[2 * x + 1];
        for (int k = 0; k < 3; k++) c[k] = (v >> (10 - 5 * k) & 31) * 255 / 31;
        if (real) a = v >> 15 ? 255 : 0;
      } else if (small) {
        c[0] = sample(row, x, bits);
      } else {
        const uint8_t *p = row + (size_t)x * step;
        for (int k = 0; k < channels; k++) {
          int v = little32 ? p[3 - k] : p[k];
          int slot = has ? (first ? k - 1 : k) : k;
          if (has && slot == (first ? -1 : color)) a = v; else if (slot >= 0) c[slot] = v;
        }
        if (!real) a = 255;
      }
      if (color == 0) {
        q[0] = q[1] = q[2] = 0, q[3] = a;
        continue;
      }
      if (i->maskingColors) {
        bool inside = true;
        for (int k = 0; k < color; k++)
          inside = inside && c[k] >= i->maskingColors[2 * k] && c[k] <= i->maskingColors[2 * k + 1];
        if (inside) {
          q[0] = q[1] = q[2] = q[3] = 0;
          continue;
        }
      }
      if (i->decode)
        for (int k = 0; k < color; k++) c[k] = decoded(i->decode, k, c[k]);
      if (color == 1) c[1] = c[2] = c[0];
      if (color == 4)
        for (int k = 0; k < 3; k++) c[k] = (255 - c[k]) * (255 - c[3]) / 255;
      for (int k = 0; k < 3; k++) {
        int v = premultiplied ? (c[k] < a ? c[k] : a) : (c[k] * a + 127) / 255;
        q[2 - k] = v;
      }
      q[3] = a;
    }
  }
  cairo_surface_mark_dirty(s);
  return s;
}

cairo_surface_t *ApxCGImageGetSurface(CGImageRef image) {
  ApxCGImage *i = obj(image);
  if (!i) return NULL;
  @synchronized(i) {
    if (!i->surface && !i->failed) {
      cairo_surface_t *s = convert(i);
      if (s && cairo_surface_status(s)) {
        cairo_surface_destroy(s);
        s = NULL;
      }
      i->surface = s;
      i->failed = !s;
    }
  }
  return i->surface;
}

cairo_surface_t *ApxCGImageSurfaceFor(ApxCGImage *i, bool swapped) {
  cairo_surface_t *s = ApxCGImageGetSurface((CGImageRef)i);
  if (!swapped || !s || i->isMask) return s;
  @synchronized(i) {
    if (!i->swapped) {
      int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
      cairo_surface_t *t = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
      if (cairo_surface_status(t)) return s;
      const uint8_t *from = cairo_image_surface_get_data(s);
      uint8_t *to = cairo_image_surface_get_data(t);
      int fs = cairo_image_surface_get_stride(s), ts = cairo_image_surface_get_stride(t);
      for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
          const uint8_t *p = from + (size_t)y * fs + x * 4;
          uint8_t *q = to + (size_t)y * ts + x * 4;
          q[0] = p[2], q[1] = p[1], q[2] = p[0], q[3] = p[3];
        }
      cairo_surface_mark_dirty(t);
      i->swapped = t;
    }
  }
  return i->swapped;
}

// The bytes of an image that exists only as a surface, in the format the image says it has.
static ApxCGDataProvider *make_provider(ApxCGImage *i) {
  cairo_surface_t *s = ApxCGImageGetSurface((CGImageRef)i);
  if (!s) return nil;
  size_t w = i->width, h = i->height;
  const uint8_t *from = cairo_image_surface_get_data(s);
  int stride = cairo_image_surface_get_stride(s);
  NSMutableData *data = [NSMutableData dataWithLength:i->bytesPerRow * h];
  uint8_t *to = [data mutableBytes];
  if (i->file && apx_png_straight(i->file->bytes, i->file->size, to, w, h))
    return (ApxCGDataProvider *)CGDataProviderCreateWithCFData((CFDataRef)data);
  bool rgba = !(i->bitmapInfo & kCGBitmapByteOrder32Little),
       straight = (i->bitmapInfo & kCGBitmapAlphaInfoMask) == kCGImageAlphaLast;
  bool mask = cairo_image_surface_get_format(s) == CAIRO_FORMAT_A8;
  for (size_t y = 0; y < h; y++) {
    const uint8_t *p = from + y * stride;
    uint8_t *q = to + y * i->bytesPerRow;
    if (mask) {  // the surface has what lets paint through, a mask's samples what keeps it back
      for (size_t x = 0; x < w; x++) q[x] = 255 - p[x];
      continue;
    }
    if (!rgba) {
      memcpy(q, p, w * 4);
      continue;
    }
    for (size_t x = 0; x < w; x++, p += 4, q += 4) {
      int a = p[3];
      for (int k = 0; k < 3; k++) q[k] = straight && a && a < 255 ? (p[2 - k] * 255 + a / 2) / a : p[2 - k];
      q[3] = a;
    }
  }
  return (ApxCGDataProvider *)CGDataProviderCreateWithCFData((CFDataRef)data);
}

CGDataProviderRef CGImageGetDataProvider(CGImageRef image) {
  ApxCGImage *i = obj(image);
  if (!i) return NULL;
  @synchronized(i) {
    if (!i->provider) i->provider = make_provider(i);
  }
  return (CGDataProviderRef)i->provider;
}

CGImageRef CGImageCreateWithImageInRect(CGImageRef image, CGRect rect) {
  if (!image) return NULL;
  ApxCGImage *from = obj(image);
  rect = CGRectIntersection(CGRectIntegral(rect), CGRectMake(0, 0, from->width, from->height));
  if (CGRectIsEmpty(rect)) return NULL;
  cairo_surface_t *s = ApxCGImageGetSurface(image);
  if (!s) return NULL;
  size_t x = rect.origin.x, y = rect.origin.y, w = rect.size.width, h = rect.size.height;
  ApxCGImage *i = twin(from);
  [i->provider release];
  i->provider = nil;
  i->width = w;
  i->height = h;
  i->parent = [from retain];
  int stride = cairo_image_surface_get_stride(s), format = cairo_image_surface_get_format(s);
  if (format == CAIRO_FORMAT_A8) {
    i->surface = cairo_image_surface_create(CAIRO_FORMAT_A8, (int)w, (int)h);
    for (size_t r = 0; r < h; r++)
      memcpy(cairo_image_surface_get_data(i->surface) + r * cairo_image_surface_get_stride(i->surface),
             cairo_image_surface_get_data(s) + (y + r) * stride + x, w);
    cairo_surface_mark_dirty(i->surface);
    i->bitsPerComponent = i->bitsPerPixel = 8;  // the bytes made for it later, whatever the whole mask had
    i->bytesPerRow = w;
  } else {
    i->surface = cairo_image_surface_create_for_data(cairo_image_surface_get_data(s) + y * stride + x * 4, format,
                                                     (int)w, (int)h, stride);
    if (i->bitsPerPixel != 32 || i->bitsPerComponent != 8 || i->space->model != kCGColorSpaceModelRGB) {  // the bytes made for it later are RGBA
      i->bitsPerPixel = 32;
      i->bitsPerComponent = 8;
      i->bitmapInfo = (CGBitmapInfo)kCGImageAlphaPremultipliedLast;
      CGColorSpaceRelease((CGColorSpaceRef)i->space);
      i->space = (ApxCGColorSpace *)CGColorSpaceCreateDeviceRGB();
    } else if (i->bitmapInfo != (kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little)) {
      CGImageAlphaInfo a = (CGImageAlphaInfo)(i->bitmapInfo & kCGBitmapAlphaInfoMask);
      if (a != kCGImageAlphaLast && a != kCGImageAlphaNoneSkipLast)
        i->bitmapInfo = (CGBitmapInfo)kCGImageAlphaPremultipliedLast;
    }
    i->bytesPerRow = w * 4;
  }
  return (CGImageRef)i;
}

// How much of the paint a mask lets through, w by h, as A8. An image mask: 0 lets it through; any other image: its
// alpha, or its brightness when it has none.
static cairo_surface_t *coverage(ApxCGImage *mask, int w, int h) {
  cairo_surface_t *s = ApxCGImageGetSurface((CGImageRef)mask), *out = cairo_image_surface_create(CAIRO_FORMAT_A8, w, h);
  if (!s || cairo_surface_status(out)) return out;
  CGImageAlphaInfo a = (CGImageAlphaInfo)(mask->bitmapInfo & kCGBitmapAlphaInfoMask);
  bool bright =
      !mask->isMask && (a == kCGImageAlphaNone || a == kCGImageAlphaNoneSkipLast || a == kCGImageAlphaNoneSkipFirst);
  cairo_surface_t *scaled = s;
  if (bright || (int)mask->width != w || (int)mask->height != h) {
    scaled = cairo_image_surface_create(bright ? CAIRO_FORMAT_RGB24 : CAIRO_FORMAT_A8, w, h);
    cairo_t *cr = cairo_create(scaled);
    cairo_scale(cr, (double)w / mask->width, (double)h / mask->height);
    cairo_set_source_surface(cr, s, 0, 0);
    cairo_pattern_set_extend(cairo_get_source(cr), CAIRO_EXTEND_PAD);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_flush(scaled);
  }
  if (!bright) {
    cairo_t *cr = cairo_create(out);
    cairo_set_source_surface(cr, scaled, 0, 0);
    cairo_paint(cr);
    cairo_destroy(cr);
  } else {
    const uint8_t *p = cairo_image_surface_get_data(scaled);
    uint8_t *q = cairo_image_surface_get_data(out);
    int ps = cairo_image_surface_get_stride(scaled), qs = cairo_image_surface_get_stride(out);
    for (int y = 0; y < h; y++)
      for (int x = 0; x < w; x++) {
        const uint8_t *c = p + y * ps + x * 4;
        q[y * qs + x] = (c[2] * 77 + c[1] * 151 + c[0] * 28 + 128) >> 8;
      }
    cairo_surface_mark_dirty(out);
  }
  if (scaled != s) cairo_surface_destroy(scaled);
  return out;
}
cairo_surface_t *ApxCGImageCreateCoverage(CGImageRef mask, int w, int h) { return coverage(obj(mask), w, h); }

CGImageRef CGImageCreateWithMask(CGImageRef image, CGImageRef mask) {
  if (!image || !mask) return NULL;
  cairo_surface_t *s = ApxCGImageGetSurface(image);
  if (!s) return NULL;
  // The mask keeps its own resolution on iOS; here the result has the image's.
  int w = (int)obj(image)->width, h = (int)obj(image)->height;
  cairo_surface_t *cover = coverage(obj(mask), w, h), *out = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cairo_t *cr = cairo_create(out);
  cairo_set_source_surface(cr, s, 0, 0);
  cairo_mask_surface(cr, cover, 0, 0);
  cairo_destroy(cr);
  CGImageRef result = ApxCGImageCreateWithSurface(out);
  cairo_surface_destroy(cover);
  cairo_surface_destroy(out);
  return result;
}

CGImageRef CGImageCreateWithMaskingColors(CGImageRef image, const CGFloat *components) {
  if (!image || !components || obj(image)->isMask) return NULL;
  ApxCGImage *from = obj(image);
  CGImageAlphaInfo a = CGImageGetAlphaInfo(image);
  if (a != kCGImageAlphaNone && a != kCGImageAlphaNoneSkipLast && a != kCGImageAlphaNoneSkipFirst)
    return NULL;  // as documented
  CGImageGetDataProvider(image);
  ApxCGImage *i = twin(from);
  size_t n = CGColorSpaceGetNumberOfComponents((CGColorSpaceRef)i->space) * 2;
  i->maskingColors = malloc(n * sizeof(CGFloat));
  memcpy(i->maskingColors, components, n * sizeof(CGFloat));
  return (CGImageRef)i;
}

bool CGImageIsMask(CGImageRef i) { return i && obj(i)->isMask; }
size_t CGImageGetWidth(CGImageRef i) { return i ? obj(i)->width : 0; }
size_t CGImageGetHeight(CGImageRef i) { return i ? obj(i)->height : 0; }
size_t CGImageGetBitsPerComponent(CGImageRef i) { return i ? obj(i)->bitsPerComponent : 0; }
size_t CGImageGetBitsPerPixel(CGImageRef i) { return i ? obj(i)->bitsPerPixel : 0; }
size_t CGImageGetBytesPerRow(CGImageRef i) { return i ? obj(i)->bytesPerRow : 0; }
CGColorSpaceRef CGImageGetColorSpace(CGImageRef i) { return i ? (CGColorSpaceRef)obj(i)->space : NULL; }
CGImageAlphaInfo CGImageGetAlphaInfo(CGImageRef i) {
  return (CGImageAlphaInfo)(i ? obj(i)->bitmapInfo & kCGBitmapAlphaInfoMask : 0);
}
CGImagePixelFormatInfo CGImageGetPixelFormatInfo(CGImageRef i) { return (CGImagePixelFormatInfo)(CGImageGetBitmapInfo(i) & kCGImagePixelFormatMask); }
CGBitmapInfo CGImageGetBitmapInfo(CGImageRef i) { return i ? obj(i)->bitmapInfo : (CGBitmapInfo)0; }
CGImageByteOrderInfo CGImageGetByteOrderInfo(CGImageRef i) {
  return (CGImageByteOrderInfo)(i ? obj(i)->bitmapInfo & kCGBitmapByteOrderMask : 0);
}
const CGFloat *CGImageGetDecode(CGImageRef i) { return i ? obj(i)->decode : NULL; }
bool CGImageGetShouldInterpolate(CGImageRef i) { return i && obj(i)->interpolate; }
CGColorRenderingIntent CGImageGetRenderingIntent(CGImageRef i) {
  return i ? obj(i)->intent : kCGRenderingIntentDefault;
}
CFStringRef CGImageGetUTType(CGImageRef i) { return i ? (CFStringRef)obj(i)->type : NULL; }
