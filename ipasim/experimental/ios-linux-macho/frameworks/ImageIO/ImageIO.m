#import <ImageIO/ImageIO.h>
#import "CoreGraphics/CGPrivate.h"
#import "Flat.h"
#import "Gif.h"
#import "ImageIO_Private.h"
#include "apx.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

#define KEY(name, value) const CFStringRef name = CFSTR(value)
KEY(kCGImageSourceTypeIdentifierHint, "kCGImageSourceTypeIdentifierHint");
KEY(kCGImageSourceShouldCache, "kCGImageSourceShouldCache");
KEY(kCGImageSourceShouldCacheImmediately, "kCGImageSourceShouldCacheImmediately");
KEY(kCGImageSourceDecodeRequest, "kCGImageSourceDecodeRequest");
KEY(kCGImageSourceDecodeToSDR, "kCGImageSourceDecodeToSDR");
KEY(kCGImageSourceDecodeToHDR, "kCGImageSourceDecodeToHDR");
KEY(kCGImageSourceShouldAllowFloat, "kCGImageSourceShouldAllowFloat");
KEY(kCGImageSourceCreateThumbnailFromImageIfAbsent, "kCGImageSourceCreateThumbnailFromImageIfAbsent");
KEY(kCGImageSourceCreateThumbnailFromImageAlways, "kCGImageSourceCreateThumbnailFromImageAlways");
KEY(kCGImageSourceThumbnailMaxPixelSize, "kCGImageSourceThumbnailMaxPixelSize");
KEY(kCGImageSourceCreateThumbnailWithTransform, "kCGImageSourceCreateThumbnailWithTransform");
KEY(kCGImageSourceSubsampleFactor, "kCGImageSourceSubsampleFactor");
KEY(kCGImageDestinationLossyCompressionQuality, "kCGImageDestinationLossyCompressionQuality");
KEY(kCGImageDestinationBackgroundColor, "kCGImageDestinationBackgroundColor");
KEY(kCGImageDestinationEmbedThumbnail, "kCGImageDestinationEmbedThumbnail");
KEY(kCGImageDestinationImageMaxPixelSize, "kCGImageDestinationImageMaxPixelSize");
KEY(kCGImagePropertyFileSize, "FileSize");
KEY(kCGImagePropertyPixelWidth, "PixelWidth");
KEY(kCGImagePropertyPixelHeight, "PixelHeight");
KEY(kCGImagePropertyDPIWidth, "DPIWidth");
KEY(kCGImagePropertyDPIHeight, "DPIHeight");
KEY(kCGImagePropertyDepth, "Depth");
KEY(kCGImagePropertyOrientation, "Orientation");
KEY(kCGImagePropertyHasAlpha, "HasAlpha");
KEY(kCGImagePropertyColorModel, "ColorModel");
KEY(kCGImagePropertyColorModelRGB, "RGB");
KEY(kCGImagePropertyColorModelGray, "Gray");
KEY(kCGImagePropertyProfileName, "ProfileName");
KEY(kCGImagePropertyExifDictionary, "{Exif}");
KEY(kCGImagePropertyTIFFDictionary, "{TIFF}");
KEY(kCGImagePropertyGPSDictionary, "{GPS}");
KEY(kCGImagePropertyJFIFDictionary, "{JFIF}");
KEY(kCGImagePropertyJFIFIsProgressive, "IsProgressive");
KEY(kCGImagePropertyPNGDictionary, "{PNG}");
KEY(kCGImagePropertyPNGInterlaceType, "InterlaceType");
KEY(kCGImagePropertyGIFDictionary, "{GIF}");
KEY(kCGImagePropertyGIFLoopCount, "LoopCount");
KEY(kCGImagePropertyGIFDelayTime, "DelayTime");
KEY(kCGImagePropertyGIFUnclampedDelayTime, "UnclampedDelayTime");
KEY(kCGImagePropertyGIFHasGlobalColorMap, "HasGlobalColorMap");
KEY(kCGImagePropertyAPNGLoopCount, "LoopCount");
KEY(kCGImagePropertyAPNGDelayTime, "DelayTime");
KEY(kCGImagePropertyAPNGUnclampedDelayTime, "UnclampedDelayTime");
KEY(kCGImagePropertyHEICSLoopCount, "LoopCount");
KEY(kCGImagePropertyHEICSDelayTime, "DelayTime");
KEY(kCGImagePropertyHEICSUnclampedDelayTime, "UnclampedDelayTime");
KEY(kCGImagePropertyWebPLoopCount, "LoopCount");
KEY(kCGImagePropertyWebPDelayTime, "DelayTime");
KEY(kCGImagePropertyWebPUnclampedDelayTime, "UnclampedDelayTime");
KEY(kCGImagePropertyHEICSDictionary, "{HEICS}");
KEY(kCGImagePropertyWebPDictionary, "{WebP}");
KEY(kCGImagePropertyTIFFOrientation, "Orientation");
KEY(kCGImagePropertyTIFFMake, "Make");
KEY(kCGImagePropertyTIFFModel, "Model");

typedef enum { UNKNOWN, PNG, JPEG, GIF, TIFF, BMP, PDF, WEBP } Kind;
static Kind kind_of(NSData *d) {
  const uint8_t *b = d.bytes;
  NSUInteger n = d.length;
  if (n > 8 && !memcmp(b, "\x89PNG", 4)) return PNG;
  if (n > 4 && b[0] == 0xFF && b[1] == 0xD8) return JPEG;
  if (n > 12 && !memcmp(b, "GIF8", 4)) return GIF;
  if (n > 12 && !memcmp(b, "RIFF", 4) && !memcmp(b + 8, "WEBP", 4)) return WEBP;
  if (n > 12 && !memcmp(b + 4, "ftyphei", 7)) apx_gap("ImageIO: HEIC");
  if (n > 4 && !memcmp(b, "%PDF", 4)) return PDF;
  if (n > 8 && (!memcmp(b, "II*\0", 4) || !memcmp(b, "MM\0*", 4))) return TIFF;
  if (n > 26 && b[0] == 'B' && b[1] == 'M' && (b[14] == 12 || b[14] >= 40) && !b[15] && !b[16] && !b[17]) return BMP;
  return UNKNOWN;
}

// EXIF's orientation, 1...8. t: the data from its byte order on.
static int exif_orientation(const uint8_t *t, size_t size) {
  if (size < 14) return 1;
  bool big = t[0] == 'M';
#define U16(o) (big ? t[o] << 8 | t[(o) + 1] : t[o] | t[(o) + 1] << 8)
#define U32(o) (big ? (uint32_t)U16(o) << 16 | (uint32_t)U16((o) + 2) : (uint32_t)U16(o) | (uint32_t)U16((o) + 2) << 16)
  size_t at = U32(4);
  if (at > size - 2) return 1;
  int entries = U16(at);
  for (at += 2; entries-- > 0 && at + 12 <= size; at += 12)
    if (U16(at) == 0x112) {
      int v = U16(at + 8);
      return v >= 1 && v <= 8 ? v : 1;
    }
  return 1;
}
// From a JPEG's APP1 segment.
static int jpeg_orientation(const uint8_t *b, size_t n) {
  for (size_t p = 2; p + 4 <= n && b[p] == 0xFF;) {
    if (b[p + 1] == 0xDA) break;
    size_t len = b[p + 2] << 8 | b[p + 3], end = p + 2 + len;
    if (len < 2 || end > n) break;
    if (b[p + 1] == 0xE1 && len >= 16 && !memcmp(b + p + 4, "Exif\0\0", 6)) {
      return exif_orientation(b + p + 10, end - (p + 10));
    }
    p = end;
  }
  return 1;
}
// From a PNG's eXIf chunk, which holds the data without the mark of a JPEG.
static int png_orientation(const uint8_t *b, size_t n) {
  size_t p = ApxPngHeader(b, n);
  if (!p) return 1;
  for (p += 17; n >= 12 && p <= n - 12;) {  // behind IHDR's 13 bytes and their sum
    size_t size = (size_t)b[p] << 24 | (size_t)b[p + 1] << 16 | (size_t)b[p + 2] << 8 | b[p + 3];
    if (size > n - p - 12) break;
    if (!memcmp(b + p + 4, "eXIf", 4)) return exif_orientation(b + p + 8, size);
    p += size + 12;
  }
  return 1;
}

static ApxFlatResult flat_info(NSData *d, Kind kind, int page, ApxFlat *f) {
  return kind == TIFF ? apx_tiff_info(d.bytes, d.length, page, f) : apx_bmp_info(d.bytes, d.length, f);
}

// The size from the first bytes of a file: known before the picture is, and without decoding it. passes: the picture comes
// in several of them, each finer than the one before.
static bool size_of(NSData *data, Kind kind, int *w, int *h, bool *passes) {
  const uint8_t *b = data.bytes;
  size_t n = data.length;
  uint32_t width = 0, height = 0;
#define BE16(p) ((uint32_t)b[p] << 8 | b[(p) + 1])
  if (kind == PNG) {
    size_t p = ApxPngHeader(b, n);
    if (p) width = BE16(p) << 16 | BE16(p + 2), height = BE16(p + 4) << 16 | BE16(p + 6);
    *passes = p && n > p + 12 && b[p + 12];  // Adam7
  } else if (kind == JPEG) {
    for (size_t p = 2; p + 9 <= n && b[p] == 0xFF; p += 2 + (size_t)BE16(p + 2)) {
      while (b[p + 1] == 0xFF && p + 10 <= n) p++;  // a marker may have more than one
      int m = b[p + 1];
      if (m < 0xC0 || m > 0xCF || m == 0xC4 || m == 0xC8 || m == 0xCC) continue;
      height = BE16(p + 5), width = BE16(p + 7);
      *passes = m == 0xC2;
      break;
    }
  } else if (kind == GIF && n >= 10) {
    width = b[6] | (uint32_t)b[7] << 8, height = b[8] | (uint32_t)b[9] << 8;
  } else if (kind == TIFF || kind == BMP) {
    ApxFlat f = {0};
    flat_info(data, kind, 0, &f);
    width = f.width, height = f.height;
  }
  if (!width || !height || width > INT32_MAX || height > INT32_MAX) return false;
  *w = (int)width, *h = (int)height;
  return true;
}

// In the order of Kind.
static const CFStringRef TYPES[] = {NULL, CFSTR("public.png"), CFSTR("public.jpeg"), CFSTR("com.compuserve.gif"),
                                    CFSTR("public.tiff"), CFSTR("com.microsoft.bmp"), CFSTR("com.adobe.pdf"), CFSTR("org.webmproject.webp")};

static CGImageRef frame(ApxMovie *m, int i) CF_RETURNS_RETAINED {
  if (!m || i >= m->count) return NULL;
  if (m->width > APX_PICTURE_SIDE || m->height > APX_PICTURE_SIDE || (size_t)m->width * m->height > APX_PICTURE_AREA) {
    apx_gap("image: a side of more than 32767 pixels, or more than 100 million of them");  // as in runtime/gfx.c
    return NULL;
  }
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, m->width, m->height);
  uint8_t *to = cairo_image_surface_get_data(s);
  CGImageRef image = NULL;
  if (to && ApxMovieDraw(m, i, (uint32_t *)to)) {  // the rows of such a surface have nothing between them
    cairo_surface_mark_dirty(s);
    image = ApxCGImageCreateDecoded(s, TYPES[m->png ? PNG : m->webp ? WEBP : GIF], m->frames[i].opaque);
  } else if (to && m->costly) {
    apx_gap("image: a frame of an animation that needs billions of pixels of the frames before it");
  }
  cairo_surface_destroy(s);
  return image;
}

static CGImageRef flat(NSData *data, Kind kind, int page) CF_RETURNS_RETAINED {
  ApxFlat f = {0};
  ApxFlatResult known = flat_info(data, kind, page, &f);
  CGImageRef image = NULL;
  if (!known && (f.width > APX_PICTURE_SIDE || f.height > APX_PICTURE_SIDE || (size_t)f.width * f.height > APX_PICTURE_AREA)) {
    apx_gap("image: a side of more than 32767 pixels, or more than 100 million of them");
    return NULL;
  }
  if (!known) {
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)f.width, (int)f.height);
    uint32_t *to = (uint32_t *)cairo_image_surface_get_data(s);
    if (to) known = kind == TIFF ? apx_tiff_read(data.bytes, data.length, page, to) : apx_bmp_read(data.bytes, data.length, to);
    if (to && !known) {
      cairo_surface_mark_dirty(s);
      image = ApxCGImageCreateDecoded(s, TYPES[kind], !f.alpha);
    }
    cairo_surface_destroy(s);
  }
  if (known == APX_FLAT_OTHER) apx_gap("ImageIO: a TIFF or BMP file with compressed pixels, tiles, planes, floats or colours that are not RGB");
  return image;
}

static CGImageRef decode(NSData *data, Kind kind) CF_RETURNS_RETAINED {
  if (kind == TIFF || kind == BMP) return flat(data, kind, 0);
  CGDataProviderRef p = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  CGImageRef image = kind == PNG    ? CGImageCreateWithPNGDataProvider(p, NULL, true, kCGRenderingIntentDefault)
                     : kind == JPEG ? CGImageCreateWithJPEGDataProvider(p, NULL, true, kCGRenderingIntentDefault)
                                    : NULL;
  CGDataProviderRelease(p);
  if (image || kind == JPEG) return image;
  // A GIF or WebP, or a PNG that is cut off, for which the host's decoder gives nothing.
  ApxMovie *m = ApxMovieRead(data.bytes, data.length);
  image = frame(m, 0);
  ApxMovieFree(m);
  return image;
}

// A page of a PDF as it lies in its crop box, a pixel for a point or as long as `most` along its longer side. What it leaves free stays clear.
// UNDOCUMENTED: the scale, and that the thumbnail of a page is drawn for its size, also where that is more than the page has.
static CGSize page_size(CGPDFPageRef page) {
  CGSize s = CGPDFPageGetBoxRect(page, kCGPDFCropBox).size;
  return CGPDFPageGetRotationAngle(page) % 180 ? CGSizeMake(s.height, s.width) : s;
}
static CGImageRef draw_page(CGPDFPageRef page, size_t most) CF_RETURNS_RETAINED {
  CGSize s = page_size(page);
  if (!(s.width > 0 && s.height > 0)) return NULL;
  double k = most ? most / fmax(s.width, s.height) : 1, w = fmax(1, round(s.width * k)), h = fmax(1, round(s.height * k));
  if (w > APX_PICTURE_SIDE || h > APX_PICTURE_SIDE || w * h > APX_PICTURE_AREA) {
    apx_gap("image: a side of more than 32767 pixels, or more than 100 million of them");
    return NULL;
  }
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, (size_t)w, (size_t)h, 8, 0, space, kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(space);
  if (!c) return NULL;
  // The drawing transform makes a page smaller but never larger
  CGContextScaleCTM(c, w / s.width, h / s.height);
  CGContextConcatCTM(c, CGPDFPageGetDrawingTransform(page, kCGPDFCropBox, (CGRect){CGPointZero, s}, 0, true));
  CGContextDrawPDFPage(c, page);
  CGImageRef image = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  return image;
}

// UNDOCUMENTED: that a PDF file gives its first page. With `scale` pixels for each point.
CGImageRef ApxImagePage(NSData *data, CGFloat scale) {
  if (kind_of(data) != PDF) return NULL;
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  CGPDFDocumentRef document = CGPDFDocumentCreateWithProvider(from);
  CGPDFPageRef page = CGPDFDocumentGetPage(document, 1);
  CGSize s = page ? page_size(page) : CGSizeZero;
  CGImageRef image = page ? draw_page(page, (size_t)fmin(fmax(1, round(fmax(s.width, s.height) * scale)), 1 << 20)) : NULL;
  CGPDFDocumentRelease(document);
  CGDataProviderRelease(from);
  return image;
}
static int webp_orientation(NSData *data) {
  size_t n = 0;
  const uint8_t *t = ApxWebpChunk(data.bytes, data.length, "EXIF", &n);
  if (t && n > 6 && !memcmp(t, "Exif\0\0", 6)) t += 6, n -= 6;  // some writers put the mark of a JPEG before it
  return t ? exif_orientation(t, n) : 1;
}
static int orientation_of(NSData *data, Kind kind, int page) {
  ApxFlat f;
  return kind == JPEG ? jpeg_orientation(data.bytes, data.length) : kind == TIFF && !flat_info(data, kind, page, &f) ? f.turn : kind == WEBP ? webp_orientation(data)
         : kind == PNG ? png_orientation(data.bytes, data.length) : 1;
}
CGImageRef ApxImageDecode(NSData *data, int *orientation) {
  Kind kind = kind_of(data);
  if (orientation) *orientation = orientation_of(data, kind, 0);
  return kind == PDF ? ApxImagePage(data, 1) : kind ? decode(data, kind) : NULL;
}

NSData *ApxImageEncode(CGImageRef image, BOOL jpeg, CGFloat quality, int orientation) {
  cairo_surface_t *s = ApxCGImageGetSurface(image);
  if (!s) return nil;
  size_t n = 0;
  int q = (int)lround(quality * 100);
  uint8_t *bytes = jpeg ? apx_image_encode_jpeg(s, q < 1 ? 1 : q > 100 ? 100 : q, &n) : apx_image_encode_png(s, &n);
  if (!bytes) return nil;
  size_t head = jpeg ? 2 : 8 + 25;  // the mark of the file, and a PNG's IHDR
  if (orientation <= 1 || orientation > 8 || n < head) return [NSData dataWithBytesNoCopy:bytes length:n freeWhenDone:YES];
  uint8_t exif[] = {0xFF, 0xE1, 0, 34, 'E', 'x', 'i', 'f', 0, 0, 'M', 'M', 0, 42, 0, 0, 0, 8, 0, 1,
                    1, 0x12, 0, 3, 0, 0, 0, 1, 0, (uint8_t)orientation, 0, 0, 0, 0, 0, 0};
  uint8_t chunk[12 + sizeof exif - 10] = {0, 0, 0, sizeof exif - 10, 'e', 'X', 'I', 'f'};
  memcpy(chunk + 8, exif + 10, sizeof exif - 10);
  uint32_t sum = (uint32_t)crc32(0, chunk + 4, sizeof chunk - 8);
  for (int i = 0; i < 4; i++) chunk[sizeof chunk - 4 + i] = (uint8_t)(sum >> (24 - 8 * i));
  NSMutableData *out = [NSMutableData dataWithCapacity:n + sizeof exif];
  [out appendBytes:bytes length:head];
  [out appendBytes:jpeg ? exif : chunk length:jpeg ? sizeof exif : sizeof chunk];
  [out appendBytes:bytes + head length:n - head];
  free(bytes);
  return out;
}

// ---- CGImageSource ----

@interface ApxCGImageSource : NSObject {
 @public
  NSData *data;
  Kind kind;
  BOOL incomplete;
  ApxMovie *movie;  // what is known of the frames of a GIF, PNG or WebP; it borrows the data
  CGPDFDocumentRef document;
  NSMutableDictionary<NSNumber *, id> *images;
  NSMutableArray<NSNumber *> *kept;  // which images there are, the oldest first
}
- (int)count;
@end
@implementation ApxCGImageSource
- (void)dealloc {
  ApxMovieFree(movie);
  CGPDFDocumentRelease(document);
}
- (CFTypeID)_cfTypeID { return CGImageSourceGetTypeID(); }
- (BOOL)moving { return kind == GIF || (movie && movie->animated); }
- (int)count { return !kind ? 0 : kind == PDF ? (int)CGPDFDocumentGetNumberOfPages(document) : kind == TIFF ? apx_tiff_pages(data.bytes, data.length) : [self moving] ? movie ? movie->count : 0 : 1; }
- (void)forget:(NSNumber *)i {
  [images removeObjectForKey:i];
  [kept removeObject:i];
}
- (void)load:(NSData *)d {
  @synchronized(self) {
    // A file that is loading comes again with every piece. What was drawn of its beginning stays.
    BOOL more = data.length && d.length >= data.length && !memcmp(data.bytes, d.bytes, data.length);
    if (more && d.length == data.length) return;
    ApxMovie *before = movie;
    data = [d copy];
    kind = kind_of(data);
    movie = kind == GIF || kind == PNG || kind == WEBP ? ApxMovieRead(data.bytes, data.length) : NULL;
    CGPDFDocumentRelease(document);
    document = NULL;
    if (kind == PDF) {
      CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
      document = CGPDFDocumentCreateWithProvider(from);
      CGDataProviderRelease(from);
    }
    if (!images) images = [NSMutableDictionary dictionary], kept = [NSMutableArray array];
    // Without memory for its list, a movie has fewer frames than the images that were kept of the one before it.
    for (NSNumber *i in [kept copy])
      if (!more || !before || i.intValue >= before->count || !before->frames[i.intValue].whole) [self forget:i];
    if (more && before && movie) ApxMovieGoOn(movie, before);
    ApxMovieFree(before);
  }
}
- (id)imageAt:(size_t)i {
  @synchronized(self) {
    id image = images[@(i)];
    if (image || i >= (size_t)self.count) return image;
    // The last ones are kept, so that an animation that goes round is decoded once if it is small; always one, which
    // most callers ask for several times. Room is made before the next one is decoded.
    enum { KEEP = 8 << 20 };  // pixels
    int w = 1, h = 1;
    bool passes;
    CGPDFPageRef page = kind == PDF ? CGPDFDocumentGetPage(document, i + 1) : NULL;
    if (kind == PDF && !page) return nil;
    if (page) w = (int)fmin(fmax(1, page_size(page).width), 1 << 20), h = (int)fmin(fmax(1, page_size(page).height), 1 << 20);
    else if (kind == WEBP && movie) w = movie->width, h = movie->height;
    else size_of(data, kind, &w, &h, &passes);
    if (kind == TIFF) {
      ApxFlat f;
      if (flat_info(data, kind, (int)i, &f)) f.width = f.height = 1;
      w = (int)MIN(f.width, 1u << 20), h = (int)MIN(f.height, 1u << 20);
    }
    size_t area = (size_t)w * (size_t)h, fit = area < KEEP ? KEEP / area : 1;
    while (kept.count >= fit) [self forget:kept[0]];
    image = (__bridge_transfer id)(page ? draw_page(page, 0) : kind == TIFF ? flat(data, kind, (int)i) : [self moving] ? frame(movie, (int)i) : decode(data, kind));
    if (image) images[@(i)] = image, [kept addObject:@(i)];
    return image;
  }
}
@end

static ApxCGImageSource *src(CGImageSourceRef s) { return (__bridge ApxCGImageSource *)s; }
CFTypeID CGImageSourceGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCGImageSource class]; }
CFArrayRef CGImageSourceCopyTypeIdentifiers(void) {
  return (__bridge_retained CFArrayRef) @[ @"public.png", @"public.jpeg", @"com.compuserve.gif", @"public.tiff", @"com.microsoft.bmp", @"com.adobe.pdf", @"org.webmproject.webp" ];
}
CGImageSourceRef CGImageSourceCreateWithData(CFDataRef data, CFDictionaryRef options) {
  if (!data) return NULL;
  ApxCGImageSource *s = [[ApxCGImageSource alloc] init];
  [s load:(__bridge NSData *)data];
  return (__bridge_retained CGImageSourceRef)s;
}
CGImageSourceRef CGImageSourceCreateWithDataProvider(CGDataProviderRef provider, CFDictionaryRef options) {
  NSData *d = (__bridge_transfer NSData *)CGDataProviderCopyData(provider);
  return d ? CGImageSourceCreateWithData((__bridge CFDataRef)d, options) : NULL;
}
CGImageSourceRef CGImageSourceCreateWithURL(CFURLRef url, CFDictionaryRef options) {
  NSData *d = url ? [NSData dataWithContentsOfURL:(__bridge NSURL *)url] : nil;
  return d ? CGImageSourceCreateWithData((__bridge CFDataRef)d, options) : NULL;
}
CGImageSourceRef CGImageSourceCreateIncremental(CFDictionaryRef options) {
  ApxCGImageSource *s = [[ApxCGImageSource alloc] init];
  s->incomplete = YES;
  return (__bridge_retained CGImageSourceRef)s;
}
void CGImageSourceUpdateData(CGImageSourceRef s, CFDataRef data, bool final) {
  if (!s) return;
  [src(s) load:(__bridge NSData *)data];
  src(s)->incomplete = !final;
}
CFStringRef CGImageSourceGetType(CGImageSourceRef s) {
  return s ? TYPES[src(s)->kind] : NULL;
}
size_t CGImageSourceGetCount(CGImageSourceRef s) {
  if (!s) return 0;
  @synchronized(src(s)) { return (size_t)src(s).count; }
}
size_t CGImageSourceGetPrimaryImageIndex(CGImageSourceRef s) { return 0; }
CGImageSourceStatus CGImageSourceGetStatus(CGImageSourceRef s) {
  if (!s || !src(s)->data.length) return kCGImageStatusReadingHeader;
  if (!src(s)->kind) return kCGImageStatusUnknownType;
  return src(s)->incomplete ? kCGImageStatusIncomplete : kCGImageStatusComplete;
}
CGImageSourceStatus CGImageSourceGetStatusAtIndex(CGImageSourceRef s, size_t index) {
  // While a file is loading, a frame is there when the next one has begun.
  return index + 1 < CGImageSourceGetCount(s) ? kCGImageStatusComplete : CGImageSourceGetStatus(s);
}
CGImageRef CGImageSourceCreateImageAtIndex(CGImageSourceRef s, size_t index, CFDictionaryRef options) {
  return s ? (__bridge_retained CGImageRef)[src(s) imageAt:index] : NULL;
}
void CGImageSourceRemoveCacheAtIndex(CGImageSourceRef s, size_t index) {
  if (!s) return;
  @synchronized(src(s)) { [src(s) forget:@(index)]; }
}
static CFStringRef own_key(Kind k) { return k == GIF ? kCGImagePropertyGIFDictionary : k == WEBP ? kCGImagePropertyWebPDictionary : kCGImagePropertyPNGDictionary; }
static NSDictionary *common_properties(ApxCGImageSource *o) {
  if (!o->kind) return nil;
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[(__bridge id)kCGImagePropertyFileSize] = @(o->data.length);
  if (o->movie && [o moving]) {
    NSMutableDictionary *own = [NSMutableDictionary dictionary];
    // The key is the same for all.
    if (o->movie->loops >= 0) own[(__bridge id)kCGImagePropertyGIFLoopCount] = @(o->movie->loops);
    if (o->kind == GIF) own[(__bridge id)kCGImagePropertyGIFHasGlobalColorMap] = @(o->movie->colours);
    d[(__bridge id)own_key(o->kind)] = [own copy];
  }
  return [d copy];
}
CFDictionaryRef CGImageSourceCopyProperties(CGImageSourceRef s, CFDictionaryRef options) {
  if (!s) return NULL;
  @synchronized(src(s)) { return (__bridge_retained CFDictionaryRef)common_properties(src(s)); }
}
static NSDictionary *properties_at(ApxCGImageSource *o, size_t index) {
  if (index && index >= (size_t)o.count) return nil;
  const ApxFrame *f = o->movie && index < (size_t)o->movie->count ? &o->movie->frames[index] : NULL;
  if (o->kind == PDF) {
    CGPDFPageRef page = CGPDFDocumentGetPage(o->document, index + 1);
    if (!page) return nil;
    return @{
      (__bridge id)kCGImagePropertyPixelWidth : @(round(page_size(page).width)),
      (__bridge id)kCGImagePropertyPixelHeight : @(round(page_size(page).height)),
      (__bridge id)kCGImagePropertyDepth : @8,
      (__bridge id)kCGImagePropertyColorModel : (__bridge id)kCGImagePropertyColorModelRGB,
      (__bridge id)kCGImagePropertyHasAlpha : @YES,
      (__bridge id)kCGImagePropertyDPIWidth : @72,
      (__bridge id)kCGImagePropertyDPIHeight : @72,
    };
  }
  if (o->kind == TIFF || o->kind == BMP) {
    ApxFlat a = {0};
    if (flat_info(o->data, o->kind, (int)index, &a) == APX_FLAT_BROKEN) return nil;
    NSMutableDictionary *d = [@{
      (__bridge id)kCGImagePropertyPixelWidth : @(a.width),
      (__bridge id)kCGImagePropertyPixelHeight : @(a.height),
      (__bridge id)kCGImagePropertyDepth : @8,
      (__bridge id)kCGImagePropertyColorModel : (__bridge id)(a.gray ? kCGImagePropertyColorModelGray : kCGImagePropertyColorModelRGB),
      (__bridge id)kCGImagePropertyHasAlpha : @(a.alpha),
    } mutableCopy];
    if (o->kind == TIFF) {
      d[(__bridge id)kCGImagePropertyOrientation] = @(a.turn);
      d[(__bridge id)kCGImagePropertyTIFFDictionary] = @{(__bridge id)kCGImagePropertyTIFFOrientation : @(a.turn)};
    }
    return [d copy];
  }
  int w, h;
  bool passes = false;
  bool alpha = f && !f->opaque;  // whether the format has room for it: nothing is decoded to answer this
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  if (o->kind == WEBP) {
    if (!o->movie) return nil;
    w = o->movie->width, h = o->movie->height;
  } else if (!size_of(o->data, o->kind, &w, &h, &passes)) {
    CGImageRef image = (__bridge CGImageRef)[o imageAt:index];
    if (!image) return nil;
    CGImageAlphaInfo a = CGImageGetAlphaInfo(image);
    w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
    alpha = a != kCGImageAlphaNone && a != kCGImageAlphaNoneSkipLast && a != kCGImageAlphaNoneSkipFirst;
  }
  d[(__bridge id)kCGImagePropertyPixelWidth] = @(w);
  d[(__bridge id)kCGImagePropertyPixelHeight] = @(h);
  if (!f && o->kind != JPEG) return [d copy];  // more is not there yet
  d[(__bridge id)kCGImagePropertyDepth] = @8;
  d[(__bridge id)kCGImagePropertyColorModel] = (__bridge id)kCGImagePropertyColorModelRGB;
  d[(__bridge id)kCGImagePropertyHasAlpha] = @(alpha);
  if (o->kind == JPEG || o->kind == WEBP || o->kind == PNG) {
    int turn = orientation_of(o->data, o->kind, 0);
    if (turn > 1) {
      d[(__bridge id)kCGImagePropertyOrientation] = @(turn);
      d[(__bridge id)kCGImagePropertyTIFFDictionary] = @{(__bridge id)kCGImagePropertyTIFFOrientation : @(turn)};
    }
  }
  NSMutableDictionary *own = [NSMutableDictionary dictionary];
  if (o->kind == PNG) own[(__bridge id)kCGImagePropertyPNGInterlaceType] = @(passes);
  if (o->kind == JPEG && passes)
    d[(__bridge id)kCGImagePropertyJFIFDictionary] = @{(__bridge id)kCGImagePropertyJFIFIsProgressive : @YES};
  if (f && [o moving]) {  // the keys are the same for all
    double least = o->kind == PNG ? 0.05 : 0.1;  // as Apple documents the two keys
    own[(__bridge id)kCGImagePropertyGIFDelayTime] = @(f->delay < least ? least : f->delay);
    own[(__bridge id)kCGImagePropertyGIFUnclampedDelayTime] = @(f->delay);
  }
  if (own.count)
    d[(__bridge id)own_key(o->kind)] = [own copy];
  return [d copy];
}
CFDictionaryRef CGImageSourceCopyPropertiesAtIndex(CGImageSourceRef s, size_t index, CFDictionaryRef options) {
  if (!s) return NULL;
  @synchronized(src(s)) { return (__bridge_retained CFDictionaryRef)properties_at(src(s), index); }
}
CGImageRef CGImageSourceCreateThumbnailAtIndex(CGImageSourceRef s, size_t index, CFDictionaryRef options) {
  NSDictionary *o = (__bridge NSDictionary *)options;
  if (!s || !([o[(__bridge id)kCGImageSourceCreateThumbnailFromImageAlways] boolValue] ||
              [o[(__bridge id)kCGImageSourceCreateThumbnailFromImageIfAbsent] boolValue]))
    return NULL;
  if (src(s)->kind == PDF) {
    CGPDFPageRef page = CGPDFDocumentGetPage(src(s)->document, index + 1);
    return page ? draw_page(page, [o[(__bridge id)kCGImageSourceThumbnailMaxPixelSize] unsignedIntegerValue]) : NULL;
  }
  id held = [src(s) imageAt:index];
  CGImageRef image = (__bridge CGImageRef)held;
  if (!image) return NULL;
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image),
         max = [o[(__bridge id)kCGImageSourceThumbnailMaxPixelSize] unsignedIntegerValue];
  CGFloat k = max && max < (w > h ? w : h) ? (CGFloat)max / (w > h ? w : h) : 1;
  size_t tw = fmax(1, round(w * k)), th = fmax(1, round(h * k));
  int turn = [o[(__bridge id)kCGImageSourceCreateThumbnailWithTransform] boolValue] ? orientation_of(src(s)->data, src(s)->kind, (int)index) : 1;
  bool aside = turn >= 5;
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, aside ? th : tw, aside ? tw : th, 8, 0, space,
                                         kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(space);
  if (!c) return NULL;
  // y up: where the unit square of the picture goes for each EXIF orientation.
  static const CGAffineTransform turns[] = {{1, 0, 0, 1, 0, 0},  {-1, 0, 0, 1, 1, 0},  {-1, 0, 0, -1, 1, 1},
                                            {1, 0, 0, -1, 0, 1}, {0, -1, -1, 0, 1, 1}, {0, -1, 1, 0, 0, 1},
                                            {0, 1, 1, 0, 0, 0},  {0, 1, -1, 0, 1, 0}};
  CGContextScaleCTM(c, aside ? th : tw, aside ? tw : th);
  CGContextConcatCTM(c, turns[turn - 1]);
  CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), image);
  CGImageRef small = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  return small;
}

// ---- CGImageDestination ----

@interface ApxCGImageDestination : NSObject {
 @public
  NSMutableData *out;
  NSURL *url;
  Kind kind;
  size_t room;
  NSMutableArray *images;
  NSMutableArray<NSDictionary *> *properties;  // of each image
  NSDictionary *common;
}
@end
@implementation ApxCGImageDestination
- (CFTypeID)_cfTypeID { return CGImageDestinationGetTypeID(); }
@end
static ApxCGImageDestination *dst(CGImageDestinationRef d) { return (__bridge ApxCGImageDestination *)d; }
CFTypeID CGImageDestinationGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCGImageDestination class]; }
static NSArray *written(void) { return @[ @"public.png", @"public.jpeg", @"com.compuserve.gif", @"public.tiff", @"com.microsoft.bmp" ]; }  // in the order of Kind
CFArrayRef CGImageDestinationCopyTypeIdentifiers(void) { return (__bridge_retained CFArrayRef)written(); }
static CGImageDestinationRef destination(NSMutableData *data, NSURL *url, NSString *type, size_t count) CF_RETURNS_RETAINED {
  NSUInteger at = [written() indexOfObject:type];
  if (at == NSNotFound) {
    apx_gap("CGImageDestination: only PNG, JPEG, GIF, TIFF and BMP are written");
    return NULL;
  }
  if (!count || (count > 1 && (at + 1 == JPEG || at + 1 == BMP))) return NULL;
  ApxCGImageDestination *d = [[ApxCGImageDestination alloc] init];
  d->out = data;
  d->url = url;
  d->kind = (Kind)(at + 1);
  d->room = count;
  d->images = [NSMutableArray array];
  d->properties = [NSMutableArray array];
  return (__bridge_retained CGImageDestinationRef)d;
}
CGImageDestinationRef CGImageDestinationCreateWithData(CFMutableDataRef data, CFStringRef type, size_t count,
                                                       CFDictionaryRef options) {
  return data && type ? destination((__bridge NSMutableData *)data, nil, (__bridge NSString *)type, count) : NULL;
}
CGImageDestinationRef CGImageDestinationCreateWithURL(CFURLRef url, CFStringRef type, size_t count,
                                                      CFDictionaryRef options) {
  return url && type ? destination(nil, (__bridge NSURL *)url, (__bridge NSString *)type, count) : NULL;
}
void CGImageDestinationSetProperties(CGImageDestinationRef d, CFDictionaryRef properties) {
  if (d) dst(d)->common = [(__bridge NSDictionary *)properties copy];
}
void CGImageDestinationAddImage(CGImageDestinationRef d, CGImageRef image, CFDictionaryRef properties) {
  if (!d || !image) return;
  ApxCGImageDestination *o = dst(d);
  if (o->images.count == o->room) {
    NSLog(@"CGImageDestinationAddImage: the destination was made for %zu image(s)", o->room);
    return;
  }
  [o->images addObject:(__bridge id)image];
  [o->properties addObject:[(__bridge NSDictionary *)properties copy] ?: @{}];
}
void CGImageDestinationAddImageFromSource(CGImageDestinationRef d, CGImageSourceRef s, size_t index,
                                          CFDictionaryRef properties) {
  id image = d && s ? [src(s) imageAt:index] : nil;
  if (!image) return;
  NSMutableDictionary *all = [(__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(s, index, NULL) mutableCopy];
  [all addEntriesFromDictionary:(__bridge NSDictionary *)properties ?: @{}];
  CGImageDestinationAddImage(d, (__bridge CGImageRef)image, (__bridge CFDictionaryRef)all);
}

// A picture as straight rows of premultiplied ARGB, at the size of the whole animation. free() it.
static uint32_t *pixels_of(CGImageRef image, size_t w, size_t h) {
  uint32_t *pixels = calloc(w * h, 4);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = pixels ? CGBitmapContextCreate(pixels, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little) : NULL;
  CGColorSpaceRelease(space);
  if (!c) {
    free(pixels);
    return NULL;
  }
  CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
  CGContextRelease(c);
  return pixels;
}

static uint32_t *image_of(void *destination, int i) {
  ApxCGImageDestination *o = (__bridge ApxCGImageDestination *)destination;
  CGImageRef first = (__bridge CGImageRef)o->images[0];
  return pixels_of((__bridge CGImageRef)o->images[(NSUInteger)i], CGImageGetWidth(first), CGImageGetHeight(first));
}

static NSData *animation(ApxCGImageDestination *o) {
  CGImageRef first = (__bridge CGImageRef)o->images[0];
  NSString *group = (__bridge NSString *)(o->kind == GIF ? kCGImagePropertyGIFDictionary : kCGImagePropertyPNGDictionary);
  NSNumber *loops = o->common[group][(__bridge id)kCGImagePropertyGIFLoopCount];
  double *delays = calloc(o->images.count, sizeof *delays);
  if (!delays) return nil;
  for (NSUInteger i = 0; i < o->images.count; i++) {
    NSDictionary *own = o->properties[i][group];
    NSNumber *delay = own[(__bridge id)kCGImagePropertyGIFUnclampedDelayTime] ?: own[(__bridge id)kCGImagePropertyGIFDelayTime];
    delays[i] = delay ? delay.doubleValue : 0.1;
  }
  ApxFilm film = {.count = (int)o->images.count, .loops = loops ? loops.intValue : -1, .delays = delays};
  film.width = (int)CGImageGetWidth(first), film.height = (int)CGImageGetHeight(first);
  film.frame = image_of, film.context = (__bridge void *)o;
  size_t n = 0;
  uint8_t *bytes = o->kind == GIF ? ApxGifEncode(&film, &n) : ApxPngEncode(&film, &n);
  free(delays);
  return bytes ? [NSData dataWithBytesNoCopy:bytes length:n freeWhenDone:YES] : nil;
}

static NSData *flat_file(ApxCGImageDestination *o) {
  uint8_t *file = NULL;
  size_t n = 0;
  bool fine = true;
  for (NSUInteger i = 0; i < o->images.count && fine; i++) {
    CGImageRef image = (__bridge CGImageRef)o->images[i];
    CGImageAlphaInfo a = CGImageGetAlphaInfo(image);
    CGColorSpaceRef space = CGImageGetColorSpace(image);
    int turn = [o->properties[i][(__bridge id)kCGImagePropertyOrientation] intValue];
    ApxFlat f = {(uint32_t)CGImageGetWidth(image), (uint32_t)CGImageGetHeight(image), turn >= 1 && turn <= 8 ? turn : 1,
                 a != kCGImageAlphaNone && a != kCGImageAlphaNoneSkipLast && a != kCGImageAlphaNoneSkipFirst, space && CGColorSpaceGetModel(space) == kCGColorSpaceModelMonochrome};
    uint32_t *pixels = pixels_of(image, f.width, f.height);
    if (!pixels) fine = false;
    else if (o->kind == TIFF) fine = apx_tiff_add(&file, &n, pixels, &f);
    else fine = (file = apx_bmp_make(pixels, &f, &n)) != NULL;
    free(pixels);
  }
  if (!fine) {
    free(file);
    return nil;
  }
  return [NSData dataWithBytesNoCopy:file length:n freeWhenDone:YES];
}

bool CGImageDestinationFinalize(CGImageDestinationRef d) {
  ApxCGImageDestination *o = dst(d);
  if (!o || !o->images.count) return false;
  NSDictionary *own = o->properties[0];
  NSNumber *quality = own[(__bridge id)kCGImageDestinationLossyCompressionQuality]
                          ?: o->common[(__bridge id)kCGImageDestinationLossyCompressionQuality];
  NSNumber *turn = own[(__bridge id)kCGImagePropertyOrientation];
  NSData *file = o->kind == TIFF || o->kind == BMP ? flat_file(o)
                 : o->kind == GIF || o->images.count > 1
                     ? animation(o)
                     : ApxImageEncode((__bridge CGImageRef)o->images[0], o->kind == JPEG, quality ? quality.doubleValue : 0.8, turn ? turn.intValue : 1);
  if (!file) return false;
  if (o->url) return [file writeToURL:o->url atomically:YES];
  [o->out appendData:file];
  return true;
}
