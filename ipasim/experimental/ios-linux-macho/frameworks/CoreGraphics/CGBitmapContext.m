// Bitmap contexts, CGLayer and CGFont. APX_NO_ARC
//
// cairo draws in BGRA. Memory in that order it uses directly; RGBA too, with red and blue exchanged in every source it
// is given (ApxCGContext.swapped); other formats have a surface beside them that is converted before and after each
// drawing. Those with more than 8 bits a component keep their own values wherever nothing is drawn (CGPixels.m).
#import "CGInternal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static inline ApxCGContext *obj(CGContextRef c) { return (ApxCGContext *)c; }

static int bits_per_pixel(size_t bpc, CGColorSpaceModel model, uint32_t info) {
  CGImageAlphaInfo alpha = (CGImageAlphaInfo)(info & kCGBitmapAlphaInfoMask);
  bool isFloat = info & kCGBitmapFloatComponents;
  if (alpha == kCGImageAlphaOnly) return bpc == 8 && !isFloat ? 8 : 0;
  if (model == kCGColorSpaceModelMonochrome) return alpha == kCGImageAlphaNone && (isFloat ? bpc == 16 || bpc == 32 : bpc == 8 || bpc == 16) ? (int)bpc : 0;
  if (model != kCGColorSpaceModelRGB) return 0;
  if (bpc == 5) return alpha == kCGImageAlphaNoneSkipFirst && !isFloat ? 16 : 0;
  if (alpha != kCGImageAlphaPremultipliedFirst && alpha != kCGImageAlphaPremultipliedLast && alpha != kCGImageAlphaNoneSkipFirst && alpha != kCGImageAlphaNoneSkipLast) return 0;
  if (bpc == 10) return isFloat || (info & kCGImagePixelFormatMask) != kCGImagePixelFormatRGB101010 ? 0 : 32;
  return isFloat ? (bpc == 16 || bpc == 32 ? 4 * (int)bpc : 0) : bpc == 8 || bpc == 16 ? 4 * (int)bpc : 0;
}

CGContextRef CGBitmapContextCreateWithData(void *data, size_t width, size_t height, size_t bpc, size_t bpr,
                                           CGColorSpaceRef space, uint32_t info,
                                           CGBitmapContextReleaseDataCallback release, void *releaseInfo) {
  CGImageAlphaInfo alpha = (CGImageAlphaInfo)(info & kCGBitmapAlphaInfoMask);
  uint32_t order = info & kCGBitmapByteOrderMask;
  if (!width || !height || width > 32767 || height > 32767 || (!space && alpha != kCGImageAlphaOnly)) return NULL;
  int bpp = bits_per_pixel(bpc, CGColorSpaceGetModel(space), info);
  if (!bpp) {
    apx_log("CGBitmapContextCreate: unsupported parameter combination");  // iOS says the same and returns NULL
    return NULL;
  }
  size_t least = width * bpp / 8;
  if (!bpr) bpr = (least + 15) & ~(size_t)15;
  if (bpr < least) {
    apx_log("CGBitmapContextCreate: invalid data bytes/row");
    return NULL;
  }
  ApxCGContext *c = [[ApxCGContext alloc] init];
  c->bitmap = true;
  c->width = width;
  c->height = height;
  c->bitsPerComponent = bpc;
  c->bitsPerPixel = bpp;
  c->bytesPerRow = bpr;
  c->bitmapInfo = info;
  c->space = [(ApxCGColorSpace *)space retain];
  c->data = data;
  if (!data) {
    c->data = calloc(height, bpr);
    c->ownsData = true;
    if (!c->data) {
      CGContextRelease((CGContextRef)c);
      return NULL;
    }
  }
  c->releaseData = release;
  c->releaseInfo = releaseInfo;
  int format = CAIRO_FORMAT_ARGB32;
  bool direct = false;
  if (bpc > 8) {
    c->pixels = malloc(sizeof *c->pixels);
    if (!c->pixels || !ApxPixelsDescribe(c->pixels, bpc, (size_t)bpp, c->space, info)) {
      c->releaseData = NULL;
      CGContextRelease((CGContextRef)c);
      return NULL;
    }
    if (!c->pixels->isReal) format = CAIRO_FORMAT_RGB24;
  } else if (bpp == 32) {
    bool first = alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaNoneSkipFirst,
         little = order == kCGBitmapByteOrder32Little;
    direct = first == little;  // BGRA, or RGBA
    c->swapped = direct && !first;
    if (alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaNoneSkipLast) format = CAIRO_FORMAT_RGB24;
  } else if (alpha == kCGImageAlphaOnly) {
    format = CAIRO_FORMAT_A8;
    direct = true;
  } else {
    format = CAIRO_FORMAT_RGB24;
  }
  direct = direct && bpr % 4 == 0 && (uintptr_t)c->data % 4 == 0;
  if (direct) {
    c->surface = cairo_image_surface_create_for_data(c->data, format, (int)width, (int)height, (int)bpr);
  } else {
    c->copies = true;
    c->swapped = false;
    c->surface = cairo_image_surface_create(format, (int)width, (int)height);
  }
  if (cairo_surface_status(c->surface)) {
    c->ownsData = c->ownsData && c->data;
    c->releaseData = NULL;
    CGContextRelease((CGContextRef)c);
    return NULL;
  }
  if (c->copies) ApxBitmapLoad(c, NULL);
  cairo_matrix_init(&c->base, 1, 0, 0, -1, 0, height);
  ApxCGContextInit(c, cairo_create(c->surface));
  return (CGContextRef)c;
}

CGContextRef CGBitmapContextCreate(void *data, size_t width, size_t height, size_t bpc, size_t bpr,
                                   CGColorSpaceRef space, uint32_t info) {
  return CGBitmapContextCreateWithData(data, width, height, bpc, bpr, space, info, NULL, NULL);
}

// Byte offsets of A, R, G, B in memory for the 32-bit formats.
static void offsets(uint32_t info, int out[4]) {
  CGImageAlphaInfo alpha = (CGImageAlphaInfo)(info & kCGBitmapAlphaInfoMask);
  bool first = alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaNoneSkipFirst;
  int order[4] = {first ? 0 : 3, first ? 1 : 0, first ? 2 : 1, first ? 3 : 2};
  for (int i = 0; i < 4; i++)
    out[i] = (info & kCGBitmapByteOrderMask) == kCGBitmapByteOrder32Little ? 3 - order[i] : order[i];
}

static bool inside(ApxCGContext *c, const int *area, size_t *x0, size_t *y0, size_t *x1, size_t *y1) {
  *x0 = area && area[0] > 0 ? (size_t)area[0] : 0, *y0 = area && area[1] > 0 ? (size_t)area[1] : 0;
  *x1 = !area ? c->width : area[2] < 0 ? 0 : (size_t)area[2] < c->width ? (size_t)area[2] : c->width;
  *y1 = !area ? c->height : area[3] < 0 ? 0 : (size_t)area[3] < c->height ? (size_t)area[3] : c->height;
  return *x0 < *x1 && *y0 < *y1;
}
void ApxBitmapLoad(ApxCGContext *c, const int *area) {
  size_t x0, y0, x1, y1;
  if (!inside(c, area, &x0, &y0, &x1, &y1)) return;
  cairo_surface_flush(c->surface);
  uint8_t *s = cairo_image_surface_get_data(c->surface), *d = c->data;
  int stride = cairo_image_surface_get_stride(c->surface), at[4];
  offsets(c->bitmapInfo, at);
  bool little16 = (c->bitmapInfo & kCGBitmapByteOrderMask) == kCGBitmapByteOrder16Little;
  bool alpha = cairo_image_surface_get_format(c->surface) == CAIRO_FORMAT_A8;
  for (size_t y = y0; y < y1; y++) {
    uint8_t *q = s + y * stride;
    const uint8_t *p = d + y * c->bytesPerRow;
    if (alpha) {
      memcpy(q, p, c->width);
      continue;
    }
    q += x0 * 4;
    for (size_t x = x0; x < x1; x++, q += 4) {
      if (c->pixels) {
        ApxPixelToCairo(c->pixels, p, x, NULL, NULL, q);
      } else if (c->bitsPerPixel == 32) {
        const uint8_t *v = p + x * 4;
        q[0] = v[at[3]], q[1] = v[at[2]], q[2] = v[at[1]], q[3] = v[at[0]];
      } else if (c->bitsPerPixel == 16) {
        unsigned v = little16 ? p[2 * x] | p[2 * x + 1] << 8 : p[2 * x] << 8 | p[2 * x + 1];
        q[2] = (v >> 10 & 31) * 255 / 31, q[1] = (v >> 5 & 31) * 255 / 31, q[0] = (v & 31) * 255 / 31, q[3] = 255;
      } else {
        q[0] = q[1] = q[2] = p[x], q[3] = 255;
      }
    }
  }
  cairo_surface_mark_dirty(c->surface);
}

void ApxBitmapStore(ApxCGContext *c, const int *area) {
  size_t x0, y0, x1, y1;
  if (!inside(c, area, &x0, &y0, &x1, &y1)) return;
  cairo_surface_flush(c->surface);
  const uint8_t *s = cairo_image_surface_get_data(c->surface);
  uint8_t *d = c->data;
  int stride = cairo_image_surface_get_stride(c->surface), at[4];
  offsets(c->bitmapInfo, at);
  bool little16 = (c->bitmapInfo & kCGBitmapByteOrderMask) == kCGBitmapByteOrder16Little;
  bool alpha = cairo_image_surface_get_format(c->surface) == CAIRO_FORMAT_A8;
  for (size_t y = y0; y < y1; y++) {
    const uint8_t *q = s + y * stride;
    uint8_t *p = d + y * c->bytesPerRow;
    if (alpha) {
      memcpy(p, q, c->width);
      continue;
    }
    q += x0 * 4;
    for (size_t x = x0; x < x1; x++, q += 4) {
      if (c->pixels) {
        ApxPixelFromCairo(c->pixels, p, x, q);
      } else if (c->bitsPerPixel == 32) {
        uint8_t *v = p + x * 4;
        v[at[3]] = q[0], v[at[2]] = q[1], v[at[1]] = q[2], v[at[0]] = q[3];
      } else if (c->bitsPerPixel == 16) {
        unsigned v = (q[2] * 31 + 127) / 255 << 10 | (q[1] * 31 + 127) / 255 << 5 | (q[0] * 31 + 127) / 255;
        p[2 * x + (little16 ? 0 : 1)] = v & 255;
        p[2 * x + (little16 ? 1 : 0)] = v >> 8;
      } else {
        p[x] = (q[2] * 77 + q[1] * 151 + q[0] * 28 + 128) >> 8;
      }
    }
  }
}

// What is drawn so far, for a context made around cairo's too, which is no bitmap for an app. NULL: there are no pixels, as in a PDF.
CGImageRef ApxCGContextCreatePicture(CGContextRef ref) {
  if (!ref || obj(ref)->surface) return CGBitmapContextCreateImage(ref);
  cairo_surface_t *from = obj(ref)->cr ? cairo_get_group_target(obj(ref)->cr) : NULL;
  if (!from || cairo_surface_get_type(from) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
  cairo_surface_t *copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, cairo_image_surface_get_width(from), cairo_image_surface_get_height(from));
  if (cairo_surface_status(copy)) return NULL;
  cairo_t *cr = cairo_create(copy);
  cairo_set_source_surface(cr, from, 0, 0);
  cairo_paint(cr);
  cairo_destroy(cr);
  CGImageRef image = ApxCGImageCreateWithSurface(copy);
  cairo_surface_destroy(copy);
  return image;
}
CGImageRef CGBitmapContextCreateImage(CGContextRef ref) {
  if (!ref || !obj(ref)->surface) return NULL;
  ApxCGContext *c = obj(ref);
  cairo_surface_flush(c->surface);
  CGImageAlphaInfo alpha = (CGImageAlphaInfo)(c->bitmapInfo & kCGBitmapAlphaInfoMask);
  if (!c->copies && !c->swapped && alpha != kCGImageAlphaOnly) {
    cairo_surface_t *copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)c->width, (int)c->height);
    if (cairo_surface_status(copy)) return NULL;
    uint8_t *to = cairo_image_surface_get_data(copy);
    int stride = cairo_image_surface_get_stride(copy);
    bool opaque = alpha == kCGImageAlphaNoneSkipFirst;
    for (size_t y = 0; y < c->height; y++) {
      memcpy(to + y * stride, (uint8_t *)c->data + y * c->bytesPerRow, c->width * 4);
      for (size_t x = 0; opaque && x < c->width; x++) to[y * stride + x * 4 + 3] = 255;
    }
    cairo_surface_mark_dirty(copy);
    CGImageRef image = ApxCGImageCreateWithSurface(copy);
    ((ApxCGImage *)image)->bitmapInfo = (CGBitmapInfo)c->bitmapInfo;
    CGColorSpaceRelease((CGColorSpaceRef)((ApxCGImage *)image)->space);
    ((ApxCGImage *)image)->space = [c->space retain];
    cairo_surface_destroy(copy);
    return image;
  }
  NSData *bytes = [[NSData alloc] initWithBytes:c->data length:c->bytesPerRow * c->height];
  CGDataProviderRef provider = CGDataProviderCreateWithCFData((CFDataRef)bytes);
  CGColorSpaceRef gray = c->space ? NULL : CGColorSpaceCreateDeviceGray();
  CGImageRef image = CGImageCreate(c->width, c->height, c->bitsPerComponent, c->bitsPerPixel, c->bytesPerRow,
                                   gray ? gray : (CGColorSpaceRef)c->space, (CGBitmapInfo)c->bitmapInfo, provider, NULL,
                                   true, kCGRenderingIntentDefault);
  CGColorSpaceRelease(gray);
  CGDataProviderRelease(provider);
  [bytes release];
  return image;
}

static ApxCGContext *bitmap(CGContextRef c) { return c && obj(c)->surface ? obj(c) : nil; }
void *CGBitmapContextGetData(CGContextRef c) {
  if (!bitmap(c)) return NULL;
  cairo_surface_flush(obj(c)->surface);
  return obj(c)->data;
}
size_t CGBitmapContextGetWidth(CGContextRef c) { return bitmap(c) ? obj(c)->width : 0; }
size_t CGBitmapContextGetHeight(CGContextRef c) { return bitmap(c) ? obj(c)->height : 0; }
size_t CGBitmapContextGetBitsPerComponent(CGContextRef c) { return bitmap(c) ? obj(c)->bitsPerComponent : 0; }
size_t CGBitmapContextGetBitsPerPixel(CGContextRef c) { return bitmap(c) ? obj(c)->bitsPerPixel : 0; }
size_t CGBitmapContextGetBytesPerRow(CGContextRef c) { return bitmap(c) ? obj(c)->bytesPerRow : 0; }
CGColorSpaceRef CGBitmapContextGetColorSpace(CGContextRef c) {
  return bitmap(c) ? (CGColorSpaceRef)obj(c)->space : NULL;
}
CGImageAlphaInfo CGBitmapContextGetAlphaInfo(CGContextRef c) {
  return (CGImageAlphaInfo)(bitmap(c) ? obj(c)->bitmapInfo & kCGBitmapAlphaInfoMask : 0);
}
CGBitmapInfo CGBitmapContextGetBitmapInfo(CGContextRef c) { return (CGBitmapInfo)(bitmap(c) ? obj(c)->bitmapInfo : 0); }

// ---- Layers ----

@interface ApxCGLayer : NSObject {
 @public
  CGSize size;
  CGFloat scale;
  CGContextRef context;
}
@end
@implementation ApxCGLayer
- (void)dealloc {
  CGContextRelease(context);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGLayerGetTypeID(); }
@end

CFTypeID CGLayerGetTypeID(void) { return (CFTypeID)[ApxCGLayer class]; }
CGLayerRef CGLayerCreateWithContext(CGContextRef like, CGSize size, CFDictionaryRef info) {
  if (!(size.width > 0) || !(size.height > 0)) return NULL;
  ApxCGLayer *l = [[ApxCGLayer alloc] init];
  l->size = size;
  l->scale = like ? fmax(hypot(obj(like)->start.a, obj(like)->start.b), 1) : 1;
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  l->context = CGBitmapContextCreate(NULL, ceil(size.width * l->scale), ceil(size.height * l->scale), 8, 0, rgb,
                                     kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(rgb);
  if (!l->context) {
    [l release];
    return NULL;
  }
  CGContextScaleCTM(l->context, l->scale, l->scale);
  ApxCGContextSetBase(l->context);
  return (CGLayerRef)l;
}
CGLayerRef CGLayerRetain(CGLayerRef l) { return (CGLayerRef)[(id)l retain]; }
void CGLayerRelease(CGLayerRef l) { [(id)l release]; }
CGSize CGLayerGetSize(CGLayerRef l) { return l ? ((ApxCGLayer *)l)->size : CGSizeZero; }
CGContextRef CGLayerGetContext(CGLayerRef l) { return l ? ((ApxCGLayer *)l)->context : NULL; }
void CGContextDrawLayerInRect(CGContextRef c, CGRect rect, CGLayerRef l) {
  if (!c || !l) return;
  CGImageRef image = CGBitmapContextCreateImage(((ApxCGLayer *)l)->context);
  CGContextDrawImage(c, rect, image);
  CGImageRelease(image);
}
void CGContextDrawLayerAtPoint(CGContextRef c, CGPoint p, CGLayerRef l) {
  CGSize s = CGLayerGetSize(l);
  CGContextDrawLayerInRect(c, CGRectMake(p.x, p.y, s.width, s.height), l);
}
