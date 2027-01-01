// The objects behind the CG types. Manual reference counting (every file here is APX_NO_ARC): the C API is retain
// counts.
#import <Foundation/Foundation.h>
#include "CGPrivate.h"
#include "apx.h"
@class ApxFontFace;

@interface ApxCGColorSpace : NSObject {
 @public
  CGColorSpaceModel model;
  int components;
  NSString *name;
  ApxCGColorSpace *base;
  int gamut;  // 0 sRGB or device, 1 Display P3, 2 linear sRGB
  uint8_t *table;  // of an indexed space: the components in the base space of the indices up to `last`
  size_t last;
}
@end
// Components (alpha last) to and from sRGB, which is clamped to 0 and 1.
void ApxCGColorSpaceToSRGB(ApxCGColorSpace *s, const CGFloat *c, CGFloat out[4]);
bool ApxCGColorSpaceFromSRGB(ApxCGColorSpace *s, const CGFloat rgba[4], CGFloat out[5]);

// How a pixel of a rare format lies in memory (CGPixels.m).
typedef struct {
  ApxCGColorSpace *space;  // borrowed
  int bits, bpp, colors, width[5], at[5], turn;  // of the component after the colours: the alpha, or what is skipped
  bool isFloat, first, has, isReal, premultiplied, indexed;
  float table[256][3];
} ApxPixels;
bool ApxPixelsDescribe(ApxPixels *f, size_t bpc, size_t bpp, ApxCGColorSpace *space, uint32_t info);  // false: not known
// Pixel x of the row to premultiplied BGRA. `decode`, `masking`: NULL, or as an image has them
void ApxPixelToCairo(const ApxPixels *f, const uint8_t *row, size_t x, const CGFloat *decode, const CGFloat *masking, uint8_t out[4]);
void ApxPixelFromCairo(const ApxPixels *f, uint8_t *row, size_t x, const uint8_t in[4]);

@interface ApxCGPattern : NSObject {
 @public
  void *info;
  CGRect bounds;
  CGAffineTransform matrix;
  CGFloat xStep, yStep;
  bool colored;
  CGPatternCallbacks callbacks;
  CGImageRef image;  // UIColor's pattern images: tiled at scale, no callback
  CGFloat scale;
}
@end

@interface ApxCGColor : NSObject {
 @public
  ApxCGColorSpace *space;
  ApxCGPattern *pattern;
  CGFloat c[5];
}
@end

@interface ApxCGFunction : NSObject {
 @public
  void *info;
  size_t inputs, outputs;
  CGFloat domain[2], *range;
  CGFunctionCallbacks callbacks;
}
@end

void ApxCGDataConsumerPut(CGDataConsumerRef consumer, const void *bytes, size_t count);

typedef struct { CGFloat at, rgba[4]; } ApxStop;

// Also a CGShading: a gradient whose geometry came with it.
@interface ApxCGGradient : NSObject {
 @public
  size_t count;
  ApxStop *stops;
  bool shading, radial, extendStart, extendEnd;
  CGPoint start, end;
  CGFloat startRadius, endRadius;
}
@end
@interface ApxCGShading : ApxCGGradient
@end

@interface ApxCGPath : NSObject {
 @public
  uint8_t *types;
  CGPoint *points;
  size_t count, cap, pointCount, pointCap;
  CGPoint start, current;
  bool isMutable;
}
@end
static inline int ApxPathPoints(int type) { return type == kCGPathElementCloseSubpath ? 0 : type < 2 ? 1 : type; }

@interface ApxCGDataProvider : NSObject {
 @public
  NSData *data;
  void *info;
  const void *bytes;
  size_t size;
  CGDataProviderReleaseDataCallback release;
}
@end

@interface ApxCGImage : NSObject {
 @public
  size_t width, height, bitsPerComponent, bitsPerPixel, bytesPerRow;
  ApxCGColorSpace *space;
  CGBitmapInfo bitmapInfo;
  ApxCGDataProvider *provider;
  ApxCGDataProvider *file;  // of a PNG with transparency, whose own bytes say more than the premultiplied surface
  CGFloat *decode;
  size_t decodeCount;
  CGFloat *maskingColors;
  bool isMask, interpolate, failed;
  CGColorRenderingIntent intent;
  cairo_surface_t *surface;  // ARGB32, or A8 (how much paint goes through) for a mask
  cairo_surface_t *swapped;  // red and blue exchanged, for contexts whose memory is RGBA
  ApxCGImage *parent;        // owns the pixels of a cropped image
  NSString *type;
}
@end
// The pixels for a context of either channel order. Borrowed.
cairo_surface_t *ApxCGImageSurfaceFor(ApxCGImage *image, bool swapped);
cairo_surface_t *ApxCGImageCreateCoverage(CGImageRef mask, int w, int h);

@interface ApxCGFont : NSObject {
 @public
  ApxFontFace *face;
  ApxFont *font;
}
@end
CGFontRef ApxCGFontCreateWithFace(ApxFontFace *face);
ApxFontFace *ApxCGFontGetFace(CGFontRef f);

// What a PDF context has beside the drawing.
@class ApxCGPDF;

typedef struct ApxGState {
  struct ApxGState *next;
  CGAffineTransform ctm;
  ApxCGColor *fill, *stroke;
  ApxCGColorSpace *fillSpace, *strokeSpace;
  ApxCGColor *shadow;
  CGSize shadowOffset;
  CGFloat shadowBlur;
  CGFloat alpha, lineWidth, miterLimit, dashPhase, *dashes;
  size_t dashCount;
  CGLineCap cap;
  CGLineJoin join;
  CGBlendMode blend;
  bool noAntialias;
  CGInterpolationQuality interpolation;
  CGSize patternPhase;
  cairo_surface_t *mask;  // A8, device pixels, from CGContextClipToMask
  int maskX, maskY;
  CGFloat fontSize, spacing;
  ApxCGFont *font;
  CGTextDrawingMode textMode;
} ApxGState;

@interface ApxCGContext : NSObject {
 @public
  cairo_t *cr;
  cairo_matrix_t base;       // CG device space to cairo's device space
  CGAffineTransform start;   // the CTM UIKit (or nobody) set up: what shadows and patterns are relative to
  ApxGState *g;
  ApxCGPath *path;           // in CG device space
  CGAffineTransform textMatrix;
  bool swapped;              // memory is RGBA, cairo writes BGRA: every source has red and blue exchanged
  bool antialiasDisabled;   // Context-wide veto, independent of the saved drawing state.
  int layers;
  ApxCGPath *textClip;       // text that is to clip what comes after it (kCGTextClip), in CG device space; NULL: none
  int inText;                // whether several runs are being drawn that are one text
  // Bitmap contexts
  bool bitmap, ownsData, copies;  // copies: cairo cannot draw in this format; surface is converted to and from data
  void *data;
  size_t width, height, bitsPerComponent, bitsPerPixel, bytesPerRow;
  ApxCGColorSpace *space;
  uint32_t bitmapInfo;
  cairo_surface_t *surface;
  ApxPixels *pixels;         // of a format with more than 8 bits a component
  CGBitmapContextReleaseDataCallback releaseData;
  void *releaseInfo;
  ApxCGPDF *pdf;
}
@end
void ApxCGContextInit(ApxCGContext *c, cairo_t *cr);
// The bitmap context's own memory from or to the surface, for formats cairo cannot draw in.
// `area`: from x and y to x and y, or NULL for everything.
void ApxBitmapLoad(ApxCGContext *c, const int *area);
void ApxBitmapStore(ApxCGContext *c, const int *area);
static inline cairo_matrix_t ApxMatrix(CGAffineTransform t) { return (cairo_matrix_t){t.a, t.b, t.c, t.d, t.tx, t.ty}; }
