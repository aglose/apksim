// CGContext over cairo. APX_NO_ARC
//
// Spaces: user -> (CTM) -> CG device space, y up from the bottom left as on iOS -> (base) -> cairo device space, y
// down. cairo's matrix is always CTM * base, and its save/restore stack (for the clip) goes with ours. The current path
// is kept in CG device space: like Core Graphics, points are transformed when they are added.
#import "CGInternal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>


@implementation ApxCGContext
- (void)dealloc {
  while (layers > 0) CGContextEndTransparencyLayer((CGContextRef)self);
  while (g) {
    ApxGState *next = g->next;
    if (next) cairo_restore(cr);
    [g->fill release];
    [g->stroke release];
    [g->fillSpace release];
    [g->strokeSpace release];
    [g->shadow release];
    [g->font release];
    if (g->mask) cairo_surface_destroy(g->mask);
    free(g->dashes);
    free(g);
    g = next;
  }
  if (cr) {
    if (!bitmap) cairo_restore(cr);  // see ApxCGContextCreateWithCairo
    cairo_destroy(cr);
  }
  if (surface) {
    cairo_surface_flush(surface);
    cairo_surface_destroy(surface);
  }
  if (releaseData) releaseData(releaseInfo, data);
  if (ownsData) free(data);
  free(pixels);
  [space release];
  [path release];
  [textClip release];
  [(id)pdf release];
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGContextGetTypeID(); }
@end

CFTypeID CGContextGetTypeID(void) { return (CFTypeID)[ApxCGContext class]; }
static inline ApxCGContext *obj(CGContextRef c) { return (ApxCGContext *)c; }

static void sync_matrix(ApxCGContext *c) {
  cairo_matrix_t m = ApxMatrix(c->g->ctm);
  cairo_matrix_multiply(&m, &m, &c->base);
  bool finite = isfinite(m.xx) && isfinite(m.xy) && isfinite(m.yx) && isfinite(m.yy) && isfinite(m.x0) && isfinite(m.y0);
  if (!finite || fabs(m.xx * m.yy - m.xy * m.yx) < 1e-12) {
    // cairo refuses a singular matrix and then draws nothing ever again. Scaled to nothing: draw (nearly) nothing.
    double x0 = m.x0, y0 = m.y0;
    cairo_matrix_init(&m, 1e-6, 0, 0, 1e-6, isfinite(x0) ? x0 : 0, isfinite(y0) ? y0 : 0);
  }
  cairo_set_matrix(c->cr, &m);
}

static void clip_to_text(ApxCGContext *c);
static void forget_text(ApxCGContext *c) {
  if (c->inText) return;
  [c->textClip release];
  c->textClip = nil;
}

void ApxCGContextInit(ApxCGContext *c, cairo_t *cr) {
  c->cr = cr;
  c->start = c->textMatrix = CGAffineTransformIdentity;
  c->path = (ApxCGPath *)CGPathCreateMutable();
  ApxGState *g = c->g = calloc(1, sizeof(ApxGState));
  if (!g) abort();
  g->ctm = CGAffineTransformIdentity;
  g->alpha = g->lineWidth = 1;
  g->miterLimit = 10;
  g->fontSize = 1;
  CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
  g->fill = (ApxCGColor *)CGColorCreate(gray, (CGFloat[]){0, 1});
  g->stroke = [g->fill retain];
  g->fillSpace = (ApxCGColorSpace *)gray;
  g->strokeSpace = [g->fillSpace retain];
  sync_matrix(c);
}

CGContextRef ApxCGContextCreateWithCairo(cairo_t *cr, CGFloat scale) {
  if (!cr || cairo_status(cr)) return NULL;
  ApxCGContext *c = [[ApxCGContext alloc] init];
  cairo_reference(cr);
  cairo_save(cr);
  cairo_matrix_t now;
  cairo_get_matrix(cr, &now);
  double x0, y0, x1, y1;
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  // UIKit's CTM for a context h points tall, and the base that makes the two together what cr had.
  if (scale <= 0) scale = 1;
  CGAffineTransform ui = {scale, 0, 0, -scale, 0, (isfinite(y1) ? y1 : 0) * scale}, back = CGAffineTransformInvert(ui);
  cairo_matrix_t m = ApxMatrix(back);
  cairo_matrix_multiply(&c->base, &m, &now);
  cairo_new_path(cr);
  ApxCGContextInit(c, cr);
  c->g->ctm = c->start = ui;
  sync_matrix(c);
  return (CGContextRef)c;
}

void ApxCGContextSetBase(CGContextRef c) {
  if (c) obj(c)->start = obj(c)->g->ctm;
}

CGColorRef ApxCGContextGetFillColor(CGContextRef c) { return c ? (CGColorRef)obj(c)->g->fill : NULL; }
cairo_t *ApxCGContextGetCairo(CGContextRef c) {
  if (!c) return NULL;
  clip_to_text(obj(c));
  return obj(c)->cr;
}

CGContextRef CGContextRetain(CGContextRef c) { return (CGContextRef)[(id)c retain]; }
void CGContextRelease(CGContextRef c) { [(id)c release]; }
void CGContextFlush(CGContextRef c) {
  if (c) cairo_surface_flush(cairo_get_target(obj(c)->cr));
}
void CGContextSynchronize(CGContextRef c) { CGContextFlush(c); }

// ---- State ----

void CGContextSaveGState(CGContextRef ref) {
  if (!ref) return;
  ApxCGContext *c = obj(ref);
  clip_to_text(c);
  ApxGState *g = malloc(sizeof *g);
  if (!g) abort();
  *g = *c->g;
  g->next = c->g;
  [g->fill retain];
  [g->stroke retain];
  [g->fillSpace retain];
  [g->strokeSpace retain];
  [g->shadow retain];
  [g->font retain];
  if (g->mask) cairo_surface_reference(g->mask);
  if (g->dashes) {
    g->dashes = malloc(g->dashCount * sizeof(CGFloat));
    memcpy(g->dashes, c->g->dashes, g->dashCount * sizeof(CGFloat));
  }
  c->g = g;
  cairo_save(c->cr);
}

void CGContextRestoreGState(CGContextRef ref) {
  if (!ref) return;
  ApxCGContext *c = obj(ref);
  ApxGState *g = c->g;
  if (!g->next) {
    apx_log("CGContextRestoreGState: invalid context: gstate stack underflow");
    return;
  }
  forget_text(c);  // that clips what follows in the state that ends
  c->g = g->next;
  [g->fill release];
  [g->stroke release];
  [g->fillSpace release];
  [g->strokeSpace release];
  [g->shadow release];
  [g->font release];
  if (g->mask) cairo_surface_destroy(g->mask);
  free(g->dashes);
  free(g);
  cairo_restore(c->cr);
  sync_matrix(c);
}

#define STATE(ref) \
  if (!ref) return; \
  ApxCGContext *c = obj(ref); \
  ApxGState *g = c->g; \
  (void)g

void CGContextSetLineWidth(CGContextRef ref, CGFloat v) { STATE(ref); g->lineWidth = v < 0 ? -v : v; }
void CGContextSetLineCap(CGContextRef ref, CGLineCap v) { STATE(ref); g->cap = v; }
void CGContextSetLineJoin(CGContextRef ref, CGLineJoin v) { STATE(ref); g->join = v; }
void CGContextSetMiterLimit(CGContextRef ref, CGFloat v) { STATE(ref); g->miterLimit = v; }
void CGContextSetLineDash(CGContextRef ref, CGFloat phase, const CGFloat *lengths, size_t count) {
  STATE(ref);
  free(g->dashes);
  g->dashes = NULL;
  g->dashCount = 0;
  g->dashPhase = phase;
  CGFloat sum = 0;
  for (size_t i = 0; lengths && i < count; i++) sum += lengths[i] >= 0 ? lengths[i] : NAN;
  if (!(sum > 0)) return;
  g->dashes = malloc(count * sizeof(CGFloat));
  memcpy(g->dashes, lengths, count * sizeof(CGFloat));
  g->dashCount = count;
}
void CGContextSetFlatness(CGContextRef ref, CGFloat v) {}
void CGContextSetAlpha(CGContextRef ref, CGFloat v) { STATE(ref); g->alpha = v < 0 ? 0 : v > 1 ? 1 : v; }
void CGContextSetBlendMode(CGContextRef ref, CGBlendMode v) { STATE(ref); g->blend = v; }
void CGContextSetShouldAntialias(CGContextRef ref, bool v) { STATE(ref); g->noAntialias = !v; }
void CGContextSetAllowsAntialiasing(CGContextRef ref, bool v) { STATE(ref); c->antialiasDisabled = !v; }

static int antialias(ApxCGContext *c) {
  return c->antialiasDisabled || c->g->noAntialias ? CAIRO_ANTIALIAS_NONE : CAIRO_ANTIALIAS_DEFAULT;
}
void CGContextSetInterpolationQuality(CGContextRef ref, CGInterpolationQuality v) { STATE(ref); g->interpolation = v; }
CGInterpolationQuality CGContextGetInterpolationQuality(CGContextRef c) {
  return c ? obj(c)->g->interpolation : kCGInterpolationDefault;
}
void CGContextSetRenderingIntent(CGContextRef ref, CGColorRenderingIntent v) {}
void CGContextSetShadowWithColor(CGContextRef ref, CGSize offset, CGFloat blur, CGColorRef color) {
  STATE(ref);
  [(id)color retain];
  [g->shadow release];
  g->shadow = (ApxCGColor *)color;
  g->shadowOffset = offset;
  g->shadowBlur = fmax(blur, 0);
}
void CGContextSetShadow(CGContextRef ref, CGSize offset, CGFloat blur) {
  CGColorRef black = CGColorCreateGenericGray(0, 1.0 / 3);
  CGContextSetShadowWithColor(ref, offset, blur, black);
  CGColorRelease(black);
}

// ---- Transform ----

void CGContextConcatCTM(CGContextRef ref, CGAffineTransform t) {
  STATE(ref);
  g->ctm = CGAffineTransformConcat(t, g->ctm);
  sync_matrix(c);
}
void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy) {
  CGContextConcatCTM(c, CGAffineTransformMakeScale(sx, sy));
}
void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty) {
  CGContextConcatCTM(c, CGAffineTransformMakeTranslation(tx, ty));
}
void CGContextRotateCTM(CGContextRef c, CGFloat angle) { CGContextConcatCTM(c, CGAffineTransformMakeRotation(angle)); }
CGAffineTransform CGContextGetCTM(CGContextRef c) { return c ? obj(c)->g->ctm : CGAffineTransformIdentity; }
CGAffineTransform CGContextGetUserSpaceToDeviceSpaceTransform(CGContextRef c) { return CGContextGetCTM(c); }
static CGAffineTransform back(CGContextRef c) { return CGAffineTransformInvert(CGContextGetCTM(c)); }
CGPoint CGContextConvertPointToDeviceSpace(CGContextRef c, CGPoint p) {
  return CGPointApplyAffineTransform(p, CGContextGetCTM(c));
}
CGPoint CGContextConvertPointToUserSpace(CGContextRef c, CGPoint p) { return CGPointApplyAffineTransform(p, back(c)); }
CGSize CGContextConvertSizeToDeviceSpace(CGContextRef c, CGSize s) {
  return CGSizeApplyAffineTransform(s, CGContextGetCTM(c));
}
CGSize CGContextConvertSizeToUserSpace(CGContextRef c, CGSize s) { return CGSizeApplyAffineTransform(s, back(c)); }
CGRect CGContextConvertRectToDeviceSpace(CGContextRef c, CGRect r) {
  return CGRectApplyAffineTransform(r, CGContextGetCTM(c));
}
CGRect CGContextConvertRectToUserSpace(CGContextRef c, CGRect r) { return CGRectApplyAffineTransform(r, back(c)); }

// ---- Path ----

#define PATH(ref) (CGMutablePathRef)obj(ref)->path, &obj(ref)->g->ctm

void CGContextBeginPath(CGContextRef c) {
  if (c) obj(c)->path->count = obj(c)->path->pointCount = 0;
}
void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y) { if (c) CGPathMoveToPoint(PATH(c), x, y); }
void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y) { if (c) CGPathAddLineToPoint(PATH(c), x, y); }
void CGContextAddCurveToPoint(CGContextRef c, CGFloat ax, CGFloat ay, CGFloat bx, CGFloat by, CGFloat x, CGFloat y) {
  if (c) CGPathAddCurveToPoint(PATH(c), ax, ay, bx, by, x, y);
}
void CGContextAddQuadCurveToPoint(CGContextRef c, CGFloat cx, CGFloat cy, CGFloat x, CGFloat y) {
  if (c) CGPathAddQuadCurveToPoint(PATH(c), cx, cy, x, y);
}
void CGContextClosePath(CGContextRef c) { if (c) CGPathCloseSubpath((CGMutablePathRef)obj(c)->path); }
void CGContextAddRect(CGContextRef c, CGRect r) { if (c) CGPathAddRect(PATH(c), r); }
void CGContextAddRects(CGContextRef c, const CGRect *r, size_t n) { if (c) CGPathAddRects(PATH(c), r, n); }
void CGContextAddLines(CGContextRef c, const CGPoint *p, size_t n) { if (c) CGPathAddLines(PATH(c), p, n); }
void CGContextAddEllipseInRect(CGContextRef c, CGRect r) { if (c) CGPathAddEllipseInRect(PATH(c), r); }
void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat r, CGFloat a, CGFloat b, int clockwise) {
  if (c) CGPathAddArc(PATH(c), x, y, r, a, b, clockwise != 0);
}
void CGContextAddArcToPoint(CGContextRef c, CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2, CGFloat r) {
  if (c) CGPathAddArcToPoint(PATH(c), x1, y1, x2, y2, r);
}
void CGContextAddPath(CGContextRef c, CGPathRef p) { if (c) CGPathAddPath(PATH(c), p); }
bool CGContextIsPathEmpty(CGContextRef c) { return !c || CGPathIsEmpty((CGPathRef)obj(c)->path); }
CGPoint CGContextGetPathCurrentPoint(CGContextRef c) {
  return CGContextIsPathEmpty(c) ? CGPointZero : CGContextConvertPointToUserSpace(c, obj(c)->path->current);
}
CGPathRef CGContextCopyPath(CGContextRef c) {
  if (CGContextIsPathEmpty(c)) return NULL;
  CGAffineTransform t = back(c);
  return CGPathCreateCopyByTransformingPath((CGPathRef)obj(c)->path, &t);
}
CGRect CGContextGetPathBoundingBox(CGContextRef c) {
  CGPathRef p = CGContextCopyPath(c);
  CGRect r = CGPathGetBoundingBox(p);
  CGPathRelease(p);
  return r;
}
void CGContextReplacePathWithStrokedPath(CGContextRef c) {
  CGPathRef p = CGContextCopyPath(c);
  if (!p) return;
  ApxGState *g = obj(c)->g;
  if (g->dashCount) {
    CGPathRef dashed = CGPathCreateCopyByDashingPath(p, NULL, g->dashPhase, g->dashes, g->dashCount);
    CGPathRelease(p);
    p = dashed;
  }
  CGPathRef stroked = CGPathCreateCopyByStrokingPath(p, NULL, g->lineWidth, g->cap, g->join, g->miterLimit);
  CGContextBeginPath(c);
  CGContextAddPath(c, stroked);
  CGPathRelease(p);
  CGPathRelease(stroked);
}
bool CGContextPathContainsPoint(CGContextRef c, CGPoint pt, CGPathDrawingMode mode) {
  CGPathRef p = CGContextCopyPath(c);
  if (!p) return false;
  bool hit = false;
  if (mode != kCGPathStroke)
    hit = CGPathContainsPoint(p, NULL, pt, mode == kCGPathEOFill || mode == kCGPathEOFillStroke);
  if (!hit && mode >= kCGPathStroke) {
    ApxGState *g = obj(c)->g;
    CGPathRef s = CGPathCreateCopyByStrokingPath(p, NULL, g->lineWidth, g->cap, g->join, g->miterLimit);
    hit = CGPathContainsPoint(s, NULL, pt, false);
    CGPathRelease(s);
  }
  CGPathRelease(p);
  return hit;
}

// ---- Sources ----

// One cell of a pattern as an image, and the matrix from pattern space to its pixels.
static cairo_surface_t *pattern_cell(ApxCGPattern *p, const CGFloat *tint, double sx, double sy,
                                     ApxCGContext *parent, cairo_matrix_t *m) {
  sx = fmin(fmax(sx, 0.01), 4096 / fmax(p->xStep, 1e-3));
  sy = fmin(fmax(sy, 0.01), 4096 / fmax(p->yStep, 1e-3));
  int w = (int)fmax(1, round(p->xStep * sx)), h = (int)fmax(1, round(p->yStep * sy));
  sx = w / p->xStep;
  sy = h / p->yStep;
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  ApxCGContext *c = [[ApxCGContext alloc] init];
  c->swapped = parent && parent->swapped;
  // Pattern space has y up, like any CG space: its bottom row is the cell's last.
  cairo_matrix_init(&c->base, 1, 0, 0, -1, 0, h);
  c->bitmap = true;
  ApxCGContextInit(c, cairo_create(s));
  if (parent) {
    c->antialiasDisabled = parent->antialiasDisabled;
    c->g->noAntialias = parent->g->noAntialias;
  }
  CGContextScaleCTM((CGContextRef)c, sx, sy);
  CGContextTranslateCTM((CGContextRef)c, -p->bounds.origin.x, -p->bounds.origin.y);
  if (tint) {
    // set_source applies the tint alpha once to the finished cell, including overlapping marks.
    CGContextSetRGBFillColor((CGContextRef)c, tint[0], tint[1], tint[2], 1);
    CGContextSetRGBStrokeColor((CGContextRef)c, tint[0], tint[1], tint[2], 1);
  }
  CGContextClipToRect((CGContextRef)c, p->bounds);
  p->callbacks.drawPattern(p->info, (CGContextRef)c);
  CGContextRelease((CGContextRef)c);
  cairo_surface_flush(s);
  cairo_matrix_init(m, sx, 0, 0, -sy, -p->bounds.origin.x * sx, h + p->bounds.origin.y * sy);
  return s;
}

// Sets the source; cr's matrix must be pattern space's (it is not looked at for plain colours).
static void set_source(cairo_t *cr, ApxCGColor *color, ApxCGContext *parent, double alpha) {
  bool swapped = parent && parent->swapped;
  if (!color) {
    cairo_set_source_rgba(cr, 0, 0, 0, 0);
    return;
  }
  CGFloat c[4];
  bool plain = ApxCGColorGetRGBA((CGColorRef)color, c);
  if (plain) {
    cairo_set_source_rgba(cr, swapped ? c[2] : c[0], c[1], swapped ? c[0] : c[2], c[3] * alpha);
    return;
  }
  ApxCGPattern *p = color->pattern;
  cairo_surface_t *cell;
  cairo_matrix_t m;
  if (p->image) {
    cell = ApxCGImageSurfaceFor((ApxCGImage *)p->image, swapped);
    if (cell) cairo_surface_reference(cell);
    // The tile stands upright whichever way y goes.
    cairo_matrix_t now;
    cairo_get_matrix(cr, &now);
    cairo_matrix_init_scale(&m, p->scale, now.xx * now.yy - now.xy * now.yx < 0 ? -p->scale : p->scale);
  } else {
    cairo_matrix_t now;
    cairo_get_matrix(cr, &now);
    cairo_matrix_t pm = ApxMatrix(p->matrix), full;
    cairo_matrix_multiply(&full, &pm, &now);
    cell = pattern_cell(p, p->colored ? NULL : c, hypot(full.xx, full.yx), hypot(full.xy, full.yy), parent, &m);
    cairo_matrix_t inverse = pm;
    if (!cairo_matrix_invert(&inverse)) cairo_matrix_multiply(&m, &inverse, &m);
  }
  if (!cell) {
    cairo_set_source_rgba(cr, 0, 0, 0, 0);
    return;
  }
  double a = CGColorGetAlpha((CGColorRef)color) * alpha;
  if (a < 0.999) {
    // cairo has no source alpha for surfaces: fade a copy of the cell.
    cairo_surface_t *faded = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, cairo_image_surface_get_width(cell),
                                                        cairo_image_surface_get_height(cell));
    cairo_t *f = cairo_create(faded);
    cairo_set_source_surface(f, cell, 0, 0);
    cairo_paint_with_alpha(f, a);
    cairo_destroy(f);
    cairo_surface_destroy(cell);
    cell = faded;
  }
  cairo_pattern_t *pattern = cairo_pattern_create_for_surface(cell);
  cairo_pattern_set_extend(pattern, CAIRO_EXTEND_REPEAT);
  cairo_pattern_set_matrix(pattern, &m);
  cairo_set_source(cr, pattern);
  cairo_pattern_destroy(pattern);
  cairo_surface_destroy(cell);
}

void ApxCairoSetSource(cairo_t *cr, CGColorRef color) { set_source(cr, (ApxCGColor *)color, nil, 1); }

static void set_paint(ApxCGContext *c, cairo_t *cr, ApxCGColor *color, double alpha) {
  if (color && color->pattern) {
    // Patterns hang from the context's own origin, not the current transform.
    cairo_matrix_t keep, m = ApxMatrix(c->start), target;
    cairo_get_matrix(cr, &keep);
    // keep = CTM * base (perhaps with an offset for a group): take the CTM out again to find where start * base lies.
    cairo_matrix_t inverse = ApxMatrix(c->g->ctm);
    if (!cairo_matrix_invert(&inverse)) {
      cairo_matrix_multiply(&target, &inverse, &keep);
      cairo_matrix_multiply(&target, &m, &target);
      cairo_matrix_t phase;
      cairo_matrix_init_translate(&phase, c->g->patternPhase.width, c->g->patternPhase.height);
      cairo_matrix_multiply(&target, &phase, &target);
      cairo_set_matrix(cr, &target);
    }
    set_source(cr, color, c, alpha);
    cairo_set_matrix(cr, &keep);
  } else {
    set_source(cr, color, c, alpha);
  }
}

// ---- The painting pipeline: shadow, mask, blend mode ----

static int cairo_op(CGBlendMode m) {
  static const uint8_t ops[] = {CAIRO_OPERATOR_OVER,        CAIRO_OPERATOR_MULTIPLY,
                                CAIRO_OPERATOR_SCREEN,      CAIRO_OPERATOR_OVERLAY,
                                CAIRO_OPERATOR_DARKEN,      CAIRO_OPERATOR_LIGHTEN,
                                CAIRO_OPERATOR_COLOR_DODGE, CAIRO_OPERATOR_COLOR_BURN,
                                CAIRO_OPERATOR_SOFT_LIGHT,  CAIRO_OPERATOR_HARD_LIGHT,
                                CAIRO_OPERATOR_DIFFERENCE,  CAIRO_OPERATOR_EXCLUSION,
                                CAIRO_OPERATOR_HSL_HUE,     CAIRO_OPERATOR_HSL_SATURATION,
                                CAIRO_OPERATOR_HSL_COLOR,   CAIRO_OPERATOR_HSL_LUMINOSITY,
                                CAIRO_OPERATOR_CLEAR,       CAIRO_OPERATOR_SOURCE,
                                CAIRO_OPERATOR_IN,          CAIRO_OPERATOR_OUT,
                                CAIRO_OPERATOR_ATOP,        CAIRO_OPERATOR_DEST_OVER,
                                CAIRO_OPERATOR_DEST_IN,     CAIRO_OPERATOR_DEST_OUT,
                                CAIRO_OPERATOR_DEST_ATOP,   CAIRO_OPERATOR_XOR,
                                CAIRO_OPERATOR_COLOR_BURN,  CAIRO_OPERATOR_ADD};
  return m >= 0 && m < (int)sizeof ops ? ops[m] : CAIRO_OPERATOR_OVER;
}
// Operators that in cairo also change what the shape does not cover; Core Graphics changes only what it covers.
static bool unbounded(int op) {
  return op == CAIRO_OPERATOR_IN || op == CAIRO_OPERATOR_OUT || op == CAIRO_OPERATOR_DEST_IN ||
         op == CAIRO_OPERATOR_DEST_ATOP;
}

static void box_blur(uint8_t *data, int n, int step, int radius, uint8_t *line) {
  if (radius < 1) return;
  int window = 2 * radius + 1, sum = 0;
  for (int i = 0; i < n; i++) line[i] = data[(size_t)i * step];
  for (int i = 0; i <= radius && i < n; i++) sum += line[i];
  for (int i = 0; i < n; i++) {
    data[(size_t)i * step] = (sum + window / 2) / window;
    if (i + radius + 1 < n) sum += line[i + radius + 1];
    if (i - radius >= 0) sum -= line[i - radius];
  }
}

// Three boxes, one after the other, whose variances add up to sigma's.
static void blur_bytes(uint8_t *p, int w, int h, int stride, double sigma, int channels) {
  uint8_t *line = malloc(w > h ? w : h);
  if (!line) return;
  int wide = (int)floor(sqrt(4 * sigma * sigma + 1)), low = (wide - 1) / 2;
  double have = (2 * low + 1) * (2 * low + 1) - 1, more = (2 * low + 3) * (2 * low + 3) - 1;
  int high = (int)round((12 * sigma * sigma - 3 * have) / (more - have));
  int radii[3] = {low + (high > 0), low + (high > 1), low + (high > 2)};
  for (int pass = 0; pass < 3; pass++) {
    for (int y = 0; y < h; y++) {
      for (int c = 0; c < channels; c++) box_blur(p + (size_t)y * stride + c, w, channels, radii[pass], line);
    }
    for (int x = 0; x < w * channels; x++) box_blur(p + x, h, stride, radii[pass], line);
  }
  free(line);
}
// The means of squares of k by k pixels; past the end there is nothing.
static void shrink(const uint8_t *p, int w, int h, int stride, uint8_t *to, int sw, int sh, int k, int channels) {
  uint32_t *sums = malloc((size_t)sw * channels * sizeof *sums);
  if (!sums) return;
  for (int y = 0; y < sh; y++) {
    memset(sums, 0, (size_t)sw * channels * sizeof *sums);
    for (int v = y * k; v < (y + 1) * k && v < h; v++) {
      const uint8_t *from = p + (size_t)v * stride;
      for (int x = 0; x < w; x++)
        for (int c = 0; c < channels; c++) sums[x / k * channels + c] += *from++;
    }
    for (int x = 0; x < sw * channels; x++) *to++ = (sums[x] + k * k / 2) / (k * k);
  }
  free(sums);
}
// Back to the full size, with straight lines from the middle of one square to the next.
static void grow(const uint8_t *from, int sw, int sh, uint8_t *p, int w, int h, int stride, int k, int channels) {
  int *at = malloc((size_t)w * 2 * sizeof *at), *row = malloc((size_t)sw * channels * sizeof *row);
  for (int x = 0; at && x < w; x++) {
    double s = fmin(fmax((x + 0.5) / k - 0.5, 0), sw - 1);
    at[2 * x] = (int)s, at[2 * x + 1] = (int)((s - (int)s) * 256);
  }
  for (int y = 0; at && row && y < h; y++) {
    double s = fmin(fmax((y + 0.5) / k - 0.5, 0), sh - 1);
    int above = (int)s, part = (int)((s - above) * 256), below = above + 1 < sh ? above + 1 : above;
    const uint8_t *a = from + (size_t)above * sw * channels, *b = from + (size_t)below * sw * channels;
    for (int i = 0; i < sw * channels; i++) row[i] = a[i] * (256 - part) + b[i] * part;
    uint8_t *to = p + (size_t)y * stride;
    for (int x = 0; x < w; x++) {
      const int *l = row + at[2 * x] * channels, *r = at[2 * x] + 1 < sw ? l + channels : l;
      for (int c = 0; c < channels; c++) *to++ = (l[c] * (256 - at[2 * x + 1]) + r[c] * at[2 * x + 1] + 32768) >> 16;
    }
  }
  free(at);
  free(row);
}
static void blur(cairo_surface_t *s, double sigma, int channels) {
  cairo_surface_flush(s);
  int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s),
      stride = cairo_image_surface_get_stride(s);
  uint8_t *p = cairo_image_surface_get_data(s);
  if (!p || w < 1 || h < 1) return;
  apx_count(APX_COUNT_blurs);
  // A wide blur leaves nothing fine to see: it is made of a smaller picture, k times in each direction. The means and the straight
  // lines blur too, with a variance of k * k / 4, which is taken off.
  int k = (int)fmin(sigma / 4, 16);
  uint8_t *little = NULL;
  int sw = 0, sh = 0;
  if (k > 1) sw = (w + k - 1) / k, sh = (h + k - 1) / k, little = malloc((size_t)sw * sh * channels);
  if (little) {
    shrink(p, w, h, stride, little, sw, sh, k, channels);
    blur_bytes(little, sw, sh, sw * channels, sqrt(sigma * sigma / (k * k) - 0.25), channels);
    grow(little, sw, sh, p, w, h, stride, k, channels);
    free(little);
  } else {
    blur_bytes(p, w, h, stride, sigma, channels);
  }
  cairo_surface_mark_dirty(s);
}

void ApxBlurA8(cairo_surface_t *s, double sigma) {
  if (s && sigma >= 0.3 && cairo_image_surface_get_format(s) == CAIRO_FORMAT_A8) blur(s, sigma, 1);
}
void ApxBlurColors(cairo_surface_t *s, double sigma) {
  if (s && sigma >= 0.3 && cairo_image_surface_get_format(s) == CAIRO_FORMAT_ARGB32) blur(s, sigma, 4);
}

typedef void (*DrawFn)(ApxCGContext *c, cairo_t *cr, void *ctx);

// Clip bounds in cairo's device pixels.
static void device_clip(cairo_t *cr, int out[4]) {
  double x0, y0, x1, y1;
  cairo_save(cr);
  cairo_identity_matrix(cr);
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  cairo_restore(cr);
  out[0] = (int)fmax(floor(x0), -32000), out[1] = (int)fmax(floor(y0), -32000);
  out[2] = (int)fmin(ceil(x1), 32000), out[3] = (int)fmin(ceil(y1), 32000);
}

// R = MAX(0, 1 - ((1 - D) + (1 - S))), as the documentation has it, for colours that are multiplied by their alpha, which adds up.
bool ApxPaintDarker(cairo_t *cr, cairo_pattern_t *source, double alpha, cairo_surface_t *mask, double x, double y) {
  cairo_surface_t *under = cairo_get_group_target(cr);
  if (cairo_surface_get_type(under) != CAIRO_SURFACE_TYPE_IMAGE) {
    apx_gap("kCGBlendModePlusDarker where there are no pixels to darken, as in a PDF: drawn as colour burn");
    return false;
  }
  int clip[4];
  device_clip(cr, clip);
  int w = clip[2] - clip[0], h = clip[3] - clip[1];
  if (w < 1 || h < 1) return true;
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h), *d = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  m.x0 -= clip[0], m.y0 -= clip[1];
  cairo_t *t = cairo_create(s);
  cairo_set_matrix(t, &m);
  cairo_set_source(t, source);
  cairo_paint_with_alpha(t, alpha);
  cairo_destroy(t);
  t = cairo_create(d);
  cairo_set_source_surface(t, under, -clip[0], -clip[1]);
  cairo_paint(t);
  cairo_destroy(t);
  cairo_surface_flush(s), cairo_surface_flush(d);
  int row = cairo_image_surface_get_stride(s);
  for (int j = 0; j < h; j++) {
    const uint32_t *a = (const uint32_t *)(void *)(cairo_image_surface_get_data(s) + (size_t)j * row);
    uint32_t *b = (uint32_t *)(void *)(cairo_image_surface_get_data(d) + (size_t)j * row);
    for (int i = 0; i < w; i++) {
      if (!a[i]) continue;
      int sa = a[i] >> 24, da = b[i] >> 24, all = sa + da < 255 ? sa + da : 255;
      uint32_t made = (uint32_t)all << 24;
      for (int k = 0; k < 24; k += 8) {
        int v = all - (sa - (int)(a[i] >> k & 255)) - (da - (int)(b[i] >> k & 255));
        if (v > 0) made |= (uint32_t)(v < all ? v : all) << k;
      }
      b[i] = made;
    }
  }
  cairo_surface_mark_dirty(d);
  cairo_save(cr);
  cairo_identity_matrix(cr);
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_surface(cr, d, clip[0], clip[1]);
  cairo_new_path(cr);
  cairo_rectangle(cr, clip[0], clip[1], w, h);
  cairo_clip(cr);
  if (mask) cairo_mask_surface(cr, mask, x, y); else cairo_paint(cr);
  cairo_restore(cr);
  cairo_surface_destroy(s), cairo_surface_destroy(d);
  return true;
}

// The same of one colour in the shape of a mask.
static bool paint_darker_shape(cairo_t *cr, cairo_pattern_t *color, cairo_surface_t *shape, double x, double y) {
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, cairo_image_surface_get_width(shape), cairo_image_surface_get_height(shape));
  cairo_t *t = cairo_create(s);
  cairo_set_source(t, color);
  cairo_mask_surface(t, shape, 0, 0);
  cairo_destroy(t);
  cairo_pattern_t *p = cairo_pattern_create_for_surface(s);
  cairo_matrix_t m;
  cairo_matrix_init_translate(&m, -x, -y);
  cairo_pattern_set_matrix(p, &m);
  bool done = ApxPaintDarker(cr, p, 1, NULL, 0, 0);
  cairo_pattern_destroy(p);
  cairo_surface_destroy(s);
  return done;
}

// Runs fn, which paints with cr's current operator, with the state's shadow, mask and blend mode. dirty: what it can
// touch, in user space (null = anything). bounded: fn leaves pixels outside its shape alone whatever the operator is.
static void draw_run(ApxCGContext *c, cairo_t *cr, void *ctx);
static void paint(ApxCGContext *c, CGRect dirty, bool bounded, DrawFn fn, void *ctx) {
  ApxGState *g = c->g;
  if (fn != draw_run || g->textMode < kCGTextFillClip) clip_to_text(c);
  cairo_t *cr = c->cr;
  int touched[4];
  if (c->copies) {  // only what can change is converted
    device_clip(cr, touched);
    if (!CGRectIsNull(dirty) && !g->shadow) {
      cairo_matrix_t m;
      cairo_get_matrix(cr, &m);
      CGRect d = CGRectApplyAffineTransform(dirty, (CGAffineTransform){m.xx, m.yx, m.xy, m.yy, m.x0, m.y0});
      touched[0] = (int)fmax(touched[0], floor(CGRectGetMinX(d)) - 1), touched[1] = (int)fmax(touched[1], floor(CGRectGetMinY(d)) - 1);
      touched[2] = (int)fmin(touched[2], ceil(CGRectGetMaxX(d)) + 1), touched[3] = (int)fmin(touched[3], ceil(CGRectGetMaxY(d)) + 1);
    }
    ApxBitmapLoad(c, touched);
  }
  int op = cairo_op(g->blend);
  bool darker = g->blend == kCGBlendModePlusDarker;
  CGFloat shade[4] = {0};
  if (g->shadow) ApxCGColorGetRGBA((CGColorRef)g->shadow, shade);
  cairo_save(cr);
  cairo_set_antialias(cr, antialias(c));
  bool shadowed = g->shadow && shade[3] > 0;
  if (!shadowed && !g->mask && !darker && (bounded || !unbounded(op))) {
    cairo_set_operator(cr, op);
    fn(c, cr, ctx);
  } else {
    int clip[4];
    device_clip(cr, clip);
    cairo_matrix_t m;
    cairo_get_matrix(cr, &m);
    double sx = hypot(c->start.a, c->start.b);
    // The offset is in the base space (points, y down, in a UIKit context), untouched by the current transform.
    double dx = g->shadowOffset.width, dy = g->shadowOffset.height;
    CGSize shift = CGSizeApplyAffineTransform(CGSizeMake(dx, dy), c->start);
    dx = shift.width * c->base.xx + shift.height * c->base.xy;
    dy = shift.width * c->base.yx + shift.height * c->base.yy;
    double sigma = g->shadowBlur / 2 * sx * hypot(c->base.xx, c->base.yx);
    int spread = shadowed ? (int)ceil(sigma * 3) + 1 : 0;
    // Only the part of the shape that can reach the clip, itself or by its shadow.
    int area[4] = {clip[0], clip[1], clip[2], clip[3]};
    if (shadowed) {
      area[0] = (int)floor(fmin(clip[0], clip[0] - dx)) - spread,
      area[1] = (int)floor(fmin(clip[1], clip[1] - dy)) - spread;
      area[2] = (int)ceil(fmax(clip[2], clip[2] - dx)) + spread,
      area[3] = (int)ceil(fmax(clip[3], clip[3] - dy)) + spread;
    }
    if (!CGRectIsNull(dirty)) {
      CGRect d = CGRectApplyAffineTransform(dirty, (CGAffineTransform){m.xx, m.yx, m.xy, m.yy, m.x0, m.y0});
      area[0] = (int)fmax(area[0], floor(CGRectGetMinX(d)) - 1),
      area[1] = (int)fmax(area[1], floor(CGRectGetMinY(d)) - 1);
      area[2] = (int)fmin(area[2], ceil(CGRectGetMaxX(d)) + 1),
      area[3] = (int)fmin(area[3], ceil(CGRectGetMaxY(d)) + 1);
    }
    int w = area[2] - area[0], h = area[3] - area[1];
    if (w > 0 && h > 0) {
      cairo_surface_t *group = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
      cairo_t *sub = cairo_create(group);
      cairo_matrix_t offset = m;
      offset.x0 -= area[0], offset.y0 -= area[1];
      cairo_set_matrix(sub, &offset);
      cairo_set_antialias(sub, antialias(c));
      fn(c, sub, ctx);
      cairo_destroy(sub);
      cairo_surface_flush(group);
      cairo_identity_matrix(cr);
      if (shadowed) {
        int pw = w + 2 * spread, ph = h + 2 * spread;
        cairo_surface_t *blur = cairo_image_surface_create(CAIRO_FORMAT_A8, pw, ph);
        cairo_t *b = cairo_create(blur);
        cairo_set_source_surface(b, group, spread, spread);
        cairo_paint(b);
        cairo_destroy(b);
        ApxBlurA8(blur, sigma);
        if (g->mask) {
          cairo_t *cut = cairo_create(blur);
          cairo_set_operator(cut, CAIRO_OPERATOR_DEST_IN);
          cairo_set_source_surface(cut, g->mask, g->maskX - (area[0] - spread + dx),
                                   g->maskY - (area[1] - spread + dy));
          cairo_paint(cut);
          cairo_destroy(cut);
        }
        cairo_set_operator(cr, op == CAIRO_OPERATOR_CLEAR ? CAIRO_OPERATOR_DEST : op);
        cairo_set_source_rgba(cr, c->swapped ? shade[2] : shade[0], shade[1], c->swapped ? shade[0] : shade[2],
                              shade[3]);
        if (unbounded(op)) {
          cairo_new_path(cr);
          cairo_rectangle(cr, area[0] - spread + dx, area[1] - spread + dy, pw, ph);
          cairo_clip(cr);
        }
        cairo_pattern_t *full = darker ? cairo_pattern_reference(cairo_get_source(cr)) : NULL;
        if (!full || !paint_darker_shape(cr, full, blur, area[0] - spread + dx, area[1] - spread + dy))
          cairo_mask_surface(cr, blur, area[0] - spread + dx, area[1] - spread + dy);
        if (full) cairo_pattern_destroy(full);
        cairo_surface_destroy(blur);
      }
      cairo_set_operator(cr, op);
      cairo_set_source_surface(cr, group, area[0], area[1]);
      if (unbounded(op) || op == CAIRO_OPERATOR_SOURCE || op == CAIRO_OPERATOR_CLEAR) {
        // Only inside the shape: its own alpha is the best record of where that is.
        cairo_new_path(cr);
        cairo_rectangle(cr, area[0], area[1], w, h);
        cairo_clip(cr);
      }
      if (darker && ApxPaintDarker(cr, cairo_get_source(cr), 1, g->mask, g->maskX, g->maskY)) {}
      else if (g->mask) cairo_mask_surface(cr, g->mask, g->maskX, g->maskY);
      else cairo_paint(cr);
      cairo_surface_destroy(group);
    }
  }
  cairo_restore(cr);
  cairo_new_path(cr);
  if (c->copies) ApxBitmapStore(c, touched);
}

// ---- Filling and stroking ----

typedef struct {
  ApxCGPath *path;    // device space, or
  const CGRect *rect; // user space
  bool eo, stroke;
} Shape;

static void trace(ApxCGContext *c, cairo_t *cr, const Shape *s) {
  cairo_new_path(cr);
  if (s->rect) {
    CGRect r = CGRectStandardize(*s->rect);
    cairo_rectangle(cr, r.origin.x, r.origin.y, r.size.width, r.size.height);
    return;
  }
  // The path was transformed when it was made: undo the CTM that cr's matrix would apply again.
  cairo_matrix_t keep, inverse = ApxMatrix(c->g->ctm), m;
  cairo_get_matrix(cr, &keep);
  if (cairo_matrix_invert(&inverse)) return;
  cairo_matrix_multiply(&m, &inverse, &keep);
  cairo_set_matrix(cr, &m);
  ApxCairoAddPath(cr, (CGPathRef)s->path);
  cairo_set_matrix(cr, &keep);
}

static void draw_shape(ApxCGContext *c, cairo_t *cr, void *ctx) {
  Shape *s = ctx;
  ApxGState *g = c->g;
  set_paint(c, cr, s->stroke ? g->stroke : g->fill, g->alpha);
  trace(c, cr, s);
  if (s->stroke) {
    double w = g->lineWidth;
    if (w == 0) {  // the thinnest line there is
      double x = 1, y = 0;
      cairo_device_to_user(cr, &x, &y);
      double ox = 0, oy = 0;
      cairo_device_to_user(cr, &ox, &oy);
      w = hypot(x - ox, y - oy);
    }
    cairo_set_line_width(cr, w);
    cairo_set_line_cap(cr, g->cap);
    cairo_set_line_join(cr, g->join);
    cairo_set_miter_limit(cr, g->miterLimit);
    cairo_set_dash(cr, g->dashes, (int)g->dashCount, g->dashPhase);
    cairo_stroke(cr);
  } else {
    cairo_set_fill_rule(cr, s->eo ? CAIRO_FILL_RULE_EVEN_ODD : CAIRO_FILL_RULE_WINDING);
    if (cr == c->cr && unbounded(cairo_get_operator(cr))) {
      cairo_clip(cr);
      cairo_paint(cr);
    } else {
      cairo_fill(cr);
    }
  }
}

static void shape(ApxCGContext *c, const Shape *s) {
  CGRect box = s->rect ? CGRectStandardize(*s->rect)
                       : CGRectApplyAffineTransform(CGPathGetBoundingBox((CGPathRef)s->path),
                                                    CGAffineTransformInvert(c->g->ctm));
  if (s->stroke && !CGRectIsNull(box)) {
    CGFloat out = fmax(c->g->lineWidth, 1) / 2 * (c->g->join == kCGLineJoinMiter ? fmax(c->g->miterLimit, 1.5) : 1.5);
    box = CGRectInset(box, -out, -out);
  }
  if (CGRectIsNull(box)) return;
  paint(c, box, !s->stroke, draw_shape, (void *)s);
}

void CGContextDrawPath(CGContextRef ref, CGPathDrawingMode mode) {
  STATE(ref);
  bool eo = mode == kCGPathEOFill || mode == kCGPathEOFillStroke;
  if (c->path->count) {
    if (mode != kCGPathStroke) shape(c, &(Shape){.path = c->path, .eo = eo});
    if (mode >= kCGPathStroke) shape(c, &(Shape){.path = c->path, .stroke = true});
  }
  CGContextBeginPath(ref);
}
void CGContextFillPath(CGContextRef c) { CGContextDrawPath(c, kCGPathFill); }
void CGContextEOFillPath(CGContextRef c) { CGContextDrawPath(c, kCGPathEOFill); }
void CGContextStrokePath(CGContextRef c) { CGContextDrawPath(c, kCGPathStroke); }

void CGContextFillRect(CGContextRef ref, CGRect r) {
  STATE(ref);
  CGContextBeginPath(ref);
  if (!CGRectIsNull(r)) shape(c, &(Shape){.rect = &r});
}
void CGContextFillRects(CGContextRef c, const CGRect *r, size_t n) {
  CGContextBeginPath(c);
  CGContextAddRects(c, r, n);
  CGContextFillPath(c);
}
void CGContextStrokeRect(CGContextRef ref, CGRect r) {
  STATE(ref);
  CGContextBeginPath(ref);
  if (!CGRectIsNull(r)) shape(c, &(Shape){.rect = &r, .stroke = true});
}
void CGContextStrokeRectWithWidth(CGContextRef c, CGRect r, CGFloat w) {
  CGContextSaveGState(c);
  CGContextSetLineWidth(c, w);
  CGContextStrokeRect(c, r);
  CGContextRestoreGState(c);
}
void CGContextClearRect(CGContextRef ref, CGRect r) {
  STATE(ref);
  CGContextBeginPath(ref);
  if (CGRectIsNull(r)) return;
  clip_to_text(c);
  if (c->copies) ApxBitmapLoad(c, NULL);
  r = CGRectStandardize(r);
  cairo_save(c->cr);
  cairo_set_operator(c->cr, CAIRO_OPERATOR_CLEAR);
  cairo_new_path(c->cr);
  cairo_rectangle(c->cr, r.origin.x, r.origin.y, r.size.width, r.size.height);
  cairo_fill(c->cr);
  cairo_restore(c->cr);
  if (c->copies) ApxBitmapStore(c, NULL);
}
void CGContextFillEllipseInRect(CGContextRef c, CGRect r) {
  CGContextBeginPath(c);
  CGContextAddEllipseInRect(c, r);
  CGContextFillPath(c);
}
void CGContextStrokeEllipseInRect(CGContextRef c, CGRect r) {
  CGContextBeginPath(c);
  CGContextAddEllipseInRect(c, r);
  CGContextStrokePath(c);
}
void CGContextStrokeLineSegments(CGContextRef c, const CGPoint *p, size_t n) {
  CGContextBeginPath(c);
  for (size_t i = 0; p && i + 1 < n; i += 2) {
    CGContextMoveToPoint(c, p[i].x, p[i].y);
    CGContextAddLineToPoint(c, p[i + 1].x, p[i + 1].y);
  }
  CGContextStrokePath(c);
}

// ---- Gradients ----

typedef struct {
  ApxCGGradient *g;
  CGPoint a, b;
  CGFloat r0, r1;
  bool radial, before, after;
} Ramp;

static void add_stops(cairo_pattern_t *p, ApxCGGradient *g, bool swapped) {
  // Before the first and after the last location, Core Graphics continues their colours up to 0 and 1.
  const ApxStop *s = g->stops;
  int r = swapped ? 2 : 0, b = swapped ? 0 : 2;
  if (s[0].at > 0) cairo_pattern_add_color_stop_rgba(p, 0, s[0].rgba[r], s[0].rgba[1], s[0].rgba[b], s[0].rgba[3]);
  for (size_t i = 0; i < g->count; i++)
    cairo_pattern_add_color_stop_rgba(p, s[i].at, s[i].rgba[r], s[i].rgba[1], s[i].rgba[b], s[i].rgba[3]);
  s += g->count - 1;
  if (s->at < 1) cairo_pattern_add_color_stop_rgba(p, 1, s->rgba[r], s->rgba[1], s->rgba[b], s->rgba[3]);
}

// The place in the gradient of each pixel here, in place of pixman's, which works each one out with a dozen floating-point operations and
// a search. Along a row a line moves on by the same amount, and the square of the distance to a centre by an amount that grows by the same,
// so two additions and a step in a table of the colours do. Circles around two centres, and what is not a picture in memory, are pixman's.
static bool draw_ramp_here(ApxCGContext *c, cairo_t *cr, const Ramp *r, double alpha) {
  enum { MOST = 4096 };
  if (cairo_surface_get_type(cairo_get_group_target(cr)) != CAIRO_SURFACE_TYPE_IMAGE) return false;
  double dx = r->b.x - r->a.x, dy = r->b.y - r->a.y, len2 = dx * dx + dy * dy;
  if (r->radial ? len2 > 1e-12 || r->r1 - r->r0 < 1e-6 : len2 < 1e-12) return false;
  cairo_matrix_t m, back;
  cairo_get_matrix(cr, &m);
  back = m;
  if (cairo_matrix_invert(&back) != CAIRO_STATUS_SUCCESS) return false;
  double x0, y0, x1, y1;
  cairo_save(cr);
  cairo_identity_matrix(cr);
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  x0 = floor(x0), y0 = floor(y0);
  double wide = ceil(x1) - x0, high = ceil(y1) - y0;
  if (!(wide >= 1 && high >= 1 && wide <= 16384 && high <= 16384)) {
    cairo_restore(cr);
    return wide < 1 || high < 1;  // nothing to see
  }
  int w = (int)wide, h = (int)high;
  // As many colours as the ramp has pixels, within reason.
  double px = (r->radial ? r->r1 - r->r0 : sqrt(len2)) * sqrt(fabs(m.xx * m.yy - m.xy * m.yx));
  int n = (int)fmin(MOST, fmax(256, px * 1.5));
  uint32_t colours[MOST + 2];  // [0] before the start, [n + 1] after the end
  size_t s = 0;
  const ApxStop *stops = r->g->stops;
  bool opaque = true;
  for (int i = 0; i < n + 2; i++) {
    double t = i == 0 ? 0 : i == n + 1 ? 1 : (i - 0.5) / n, v[4];
    if (i == n + 1) s = r->g->count - 1;
    else while (s + 1 < r->g->count && i && stops[s + 1].at <= t) s++;
    const ApxStop *a = &stops[s], *b = s + 1 < r->g->count ? a + 1 : a;
    double f = b->at > a->at ? fmin(1, fmax(0, (t - a->at) / (b->at - a->at))) : 0;
    for (int k = 0; k < 4; k++) v[k] = fmin(1, fmax(0, a->rgba[k] + (b->rgba[k] - a->rgba[k]) * f));
    uint32_t p[4] = {lround(v[c->swapped ? 2 : 0] * v[3] * 255), lround(v[1] * v[3] * 255), lround(v[c->swapped ? 0 : 2] * v[3] * 255), lround(v[3] * 255)};
    if (p[3] < 255) opaque = false;
    colours[i] = p[3] << 24 | p[0] << 16 | p[1] << 8 | p[2];
  }
  cairo_surface_t *made = cairo_image_surface_create(opaque ? CAIRO_FORMAT_RGB24 : CAIRO_FORMAT_ARGB32, w, h);
  if (cairo_surface_status(made) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(made);
    cairo_restore(cr);
    return false;
  }
  unsigned char *data = cairo_image_surface_get_data(made);
  int stride = cairo_image_surface_get_stride(made);
  double far[MOST + 1];  // the square of the distance at which the colour `i + 1` begins
  if (r->radial)
    for (int i = 0; i <= n; i++) { double d = r->r0 + (r->r1 - r->r0) * i / n; far[i] = d * d; }
  for (int y = 0; y < h; y++) {
    uint32_t *row = (uint32_t *)(data + (size_t)y * stride);
    double X = x0 + 0.5, Y = y0 + y + 0.5;
    double ux = back.xx * X + back.xy * Y + back.x0 - r->a.x, uy = back.yx * X + back.yy * Y + back.y0 - r->a.y;
    if (r->radial) {
      double d = ux * ux + uy * uy, second = 2 * (back.xx * back.xx + back.yx * back.yx);
      double step = 2 * (ux * back.xx + uy * back.yx) + second / 2;
      int i = 0;
      for (int x = 0; x < w; x++) {
        while (i <= n && d >= far[i]) i++;
        while (i > 0 && d < far[i - 1]) i--;
        row[x] = colours[i];
        d += step;
        step += second;
      }
    } else {
      // 32 bits after the point: exact enough for any row, and a shift in place of a conversion.
      double t = (ux * dx + uy * dy) / len2 * n, by = (back.xx * dx + back.yx * dy) / len2 * n;
      if (fabs(t) > 1e9 || fabs(by) > 1e5) {
        for (int x = 0; x < w; x++) { double at = t + by * x; row[x] = colours[at < 0 ? 0 : at >= n ? n + 1 : (int)at + 1]; }
        continue;
      }
      int64_t at = (int64_t)(t * 4294967296.0), more = (int64_t)(by * 4294967296.0);
      if (!more) {
        int64_t i = at >> 32;
        uint32_t one = colours[i < 0 ? 0 : i >= n ? n + 1 : i + 1];
        for (int x = 0; x < w; x++) row[x] = one;
      } else {
        for (int x = 0; x < w; x++, at += more) { int64_t i = at >> 32; row[x] = colours[i < 0 ? 0 : i >= n ? n + 1 : i + 1]; }
      }
    }
  }
  cairo_surface_mark_dirty(made);
  cairo_set_source_surface(cr, made, x0, y0);
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_NEAREST);
  if (alpha < 1) cairo_paint_with_alpha(cr, alpha); else cairo_paint(cr);
  cairo_restore(cr);
  cairo_surface_destroy(made);
  return true;
}

static void draw_ramp(ApxCGContext *c, cairo_t *cr, void *ctx) {
  Ramp *r = ctx;
  double alpha = c->g->alpha;
  cairo_pattern_t *p = r->radial ? cairo_pattern_create_radial(r->a.x, r->a.y, r->r0, r->b.x, r->b.y, r->r1)
                                 : cairo_pattern_create_linear(r->a.x, r->a.y, r->b.x, r->b.y);
  add_stops(p, r->g, c->swapped);
  cairo_save(cr);
  bool before = r->before, after = r->after;
  if (r->radial) {
    // A circle that starts from nothing has nothing before it.
    bool inside = hypot(r->a.x - r->b.x, r->a.y - r->b.y) + r->r0 <= r->r1;
    if (inside && r->r0 == 0) before = after;
    if (before != after && inside) {
      // One end only: the other is cut off by a clip.
      cairo_new_path(cr);
      if (before) {
        cairo_arc(cr, r->b.x, r->b.y, r->r1, 0, 2 * M_PI);
      } else {
        cairo_rectangle(cr, -1e5, -1e5, 2e5, 2e5);
        cairo_new_sub_path(cr);
        cairo_arc(cr, r->a.x, r->a.y, r->r0, 0, 2 * M_PI);
        cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
      }
      cairo_clip(cr);
      before = after = true;
    }
  } else if (before != after) {
    CGFloat dx = r->b.x - r->a.x, dy = r->b.y - r->a.y, len = hypot(dx, dy);
    if (len > 0) {
      dx /= len, dy /= len;
      CGPoint o = after ? r->a : r->b;
      CGFloat s = after ? 1 : -1, big = 1e5;
      cairo_new_path(cr);
      cairo_move_to(cr, o.x - dy * big, o.y + dx * big);
      cairo_line_to(cr, o.x + dy * big, o.y - dx * big);
      cairo_line_to(cr, o.x + dy * big + s * dx * big, o.y - dx * big + s * dy * big);
      cairo_line_to(cr, o.x - dy * big + s * dx * big, o.y + dx * big + s * dy * big);
      cairo_close_path(cr);
      cairo_clip(cr);
    }
    before = after = true;
  }
  if (!(before && after && draw_ramp_here(c, cr, r, alpha))) {
    cairo_pattern_set_extend(p, before && after ? CAIRO_EXTEND_PAD : CAIRO_EXTEND_NONE);
    cairo_set_source(cr, p);
    if (alpha < 1) cairo_paint_with_alpha(cr, alpha); else cairo_paint(cr);
  }
  cairo_restore(cr);
  cairo_pattern_destroy(p);
}

static void ramp(CGContextRef ref, Ramp *r) {
  if (!ref || !r->g || !r->g->count) return;
  paint(obj(ref), CGRectNull, true, draw_ramp, r);
}
void CGContextDrawLinearGradient(CGContextRef c, CGGradientRef g, CGPoint a, CGPoint b, CGGradientDrawingOptions o) {
  ramp(c, &(Ramp){(ApxCGGradient *)g, a, b, 0, 0, false, o & kCGGradientDrawsBeforeStartLocation,
                  o & kCGGradientDrawsAfterEndLocation});
}
void CGContextDrawRadialGradient(CGContextRef c, CGGradientRef g, CGPoint a, CGFloat r0, CGPoint b, CGFloat r1,
                                 CGGradientDrawingOptions o) {
  ramp(c, &(Ramp){(ApxCGGradient *)g, a, b, fmax(r0, 0), fmax(r1, 0), true, o & kCGGradientDrawsBeforeStartLocation,
                  o & kCGGradientDrawsAfterEndLocation});
}
void CGContextDrawShading(CGContextRef c, CGShadingRef shading) {
  ApxCGShading *s = (ApxCGShading *)shading;
  if (s) ramp(c, &(Ramp){s, s->start, s->end, s->startRadius, s->endRadius, s->radial, s->extendStart, s->extendEnd});
}

typedef struct { ApxCGGradient *g; CGPoint center; CGFloat angle; } Cone;
static void draw_cone(ApxCGContext *c, cairo_t *cr, void *ctx) {
  Cone *k = ctx;
  // Thin triangles, each of one colour, overlapping the next so that no seam shows.
  enum { STEPS = 360 };
  size_t s = 0;
  double x0, y0, x1, y1;
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  double far = 2 * (hypot(x1 - x0, y1 - y0) + fabs(k->center.x - x0) + fabs(k->center.y - y0));
  cairo_set_antialias(cr, CAIRO_ANTIALIAS_NONE);
  for (int i = 0; i < STEPS; i++) {
    CGFloat t = (i + 0.5) / STEPS;
    while (s + 1 < k->g->count && k->g->stops[s + 1].at < t) s++;
    const ApxStop *a = &k->g->stops[s], *b = s + 1 < k->g->count ? a + 1 : a;
    CGFloat f = b->at > a->at ? fmin(1, fmax(0, (t - a->at) / (b->at - a->at))) : 0, v[4];
    for (int n = 0; n < 4; n++) v[n] = a->rgba[n] + (b->rgba[n] - a->rgba[n]) * f;
    cairo_set_source_rgba(cr, v[c->swapped ? 2 : 0], v[1], v[c->swapped ? 0 : 2], v[3] * c->g->alpha);
    CGFloat from = k->angle + 2 * M_PI * i / STEPS, to = k->angle + 2 * M_PI * (i + 1) / STEPS;
    cairo_new_path(cr);
    cairo_move_to(cr, k->center.x, k->center.y);
    cairo_line_to(cr, k->center.x + far * cos(from), k->center.y + far * sin(from));
    cairo_line_to(cr, k->center.x + far * cos(to), k->center.y + far * sin(to));
    cairo_fill(cr);
  }
}
void CGContextDrawConicGradient(CGContextRef c, CGGradientRef g, CGPoint center, CGFloat angle) {
  if (c && g) paint(obj(c), CGRectNull, true, draw_cone, &(Cone){(ApxCGGradient *)g, center, angle});
}

// ---- Images ----

typedef struct { CGRect rect; ApxCGImage *image; bool tiled; } Picture;

// Core Graphics enlarges with steps, whatever the quality: between the centres of two pixels there are 16 places, and the share of
// the second pixel doubles from one to the next but one, as measured on the simulator. So the middle of a pixel keeps its colour.
static const uint8_t STEPS[16] = {0, 1, 1, 2, 2, 4, 4, 8, 8, 12, 12, 14, 14, 15, 15, 16};  // of 16
// Which way a place on the border of two steps goes, as measured: to the higher one where the scale is a power of two, else to the lower.
static double border(double step) {
  double e = log2(step);
  return fabs(e - round(e)) < 1e-9 ? 1e-7 : -1e-7;
}
// The part of an enlarged picture that the clip shows, in the pixels of cr; m leads from cr's user space to the picture's pixels.
static cairo_surface_t *enlarged(cairo_t *cr, cairo_surface_t *s, const cairo_matrix_t *m, CGRect rect, int *left, int *top) {
  int clip[4], w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s), from = cairo_image_surface_get_stride(s) / 4;
  cairo_matrix_t user, back;
  cairo_get_matrix(cr, &user);
  back = user;
  int format = cairo_image_surface_get_format(s);
  if (cairo_surface_get_type(cairo_get_group_target(cr)) != CAIRO_SURFACE_TYPE_IMAGE ||
      (format != CAIRO_FORMAT_ARGB32 && format != CAIRO_FORMAT_RGB24) || cairo_matrix_invert(&back)) return NULL;
  cairo_matrix_multiply(&back, &back, m);
  // Not one that is made smaller either way, which has to take in more than two pixels.
  if (hypot(back.xx, back.yx) > 0.9999 || hypot(back.xy, back.yy) > 0.9999) return NULL;
  double across = border(hypot(back.xx, back.xy)), down = border(hypot(back.yx, back.yy));
  device_clip(cr, clip);
  CGRect d = CGRectApplyAffineTransform(rect, (CGAffineTransform){user.xx, user.yx, user.xy, user.yy, user.x0, user.y0});
  int x0 = (int)fmax(clip[0], floor(CGRectGetMinX(d))), y0 = (int)fmax(clip[1], floor(CGRectGetMinY(d))),
      x1 = (int)fmin(clip[2], ceil(CGRectGetMaxX(d))), y1 = (int)fmin(clip[3], ceil(CGRectGetMaxY(d)));
  if (x1 <= x0 || y1 <= y0) return NULL;
  cairo_surface_t *out = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, x1 - x0, y1 - y0);
  if (cairo_surface_status(out)) {
    cairo_surface_destroy(out);
    return NULL;
  }
  cairo_surface_flush(s);
  const uint32_t *in = (const uint32_t *)cairo_image_surface_get_data(s);
  uint32_t *to = (uint32_t *)cairo_image_surface_get_data(out);
  int stride = cairo_image_surface_get_stride(out) / 4;
  for (int y = y0; y < y1; y++, to += stride) {
    for (int x = x0; x < x1; x++) {
      double px = x + 0.5, py = y + 0.5, sx = back.xx * px + back.xy * py + back.x0 - 0.5, sy = back.yx * px + back.yy * py + back.y0 - 0.5;
      sx = fmin(fmax(sx + across, 0), w - 1), sy = fmin(fmax(sy + down, 0), h - 1);  // the edge goes on outside
      int ix = (int)sx, iy = (int)sy, right = ix + 1 < w ? ix + 1 : ix, below = iy + 1 < h ? iy + 1 : iy;
      uint32_t fx = STEPS[(int)((sx - ix) * 16)], fy = STEPS[(int)((sy - iy) * 16)];
      uint32_t a = in[iy * from + ix], b = in[iy * from + right], c = in[below * from + ix], e = in[below * from + right];
      uint32_t wa = (16 - fx) * (16 - fy), wb = fx * (16 - fy), wc = (16 - fx) * fy, we = fx * fy;  // together 256
      uint32_t odd = ((a >> 8 & 0xFF00FF) * wa + (b >> 8 & 0xFF00FF) * wb + (c >> 8 & 0xFF00FF) * wc + (e >> 8 & 0xFF00FF) * we) & 0xFF00FF00;
      uint32_t even = ((a & 0xFF00FF) * wa + (b & 0xFF00FF) * wb + (c & 0xFF00FF) * wc + (e & 0xFF00FF) * we) >> 8 & 0xFF00FF;
      to[x - x0] = odd | even | (format == CAIRO_FORMAT_RGB24 ? 0xff000000u : 0);
    }
  }
  cairo_surface_mark_dirty(out);
  *left = x0, *top = y0;
  return out;
}

static void draw_picture(ApxCGContext *c, cairo_t *cr, void *ctx) {
  Picture *p = ctx;
  cairo_surface_t *s = ApxCGImageSurfaceFor(p->image, c->swapped);
  if (!s) return;
  double w = p->image->width, h = p->image->height;
  cairo_pattern_t *pattern = cairo_pattern_create_for_surface(s);
  cairo_matrix_t m;
  // Row 0 is at the top of the rectangle where y goes up. (With UIKit's y down, that is upside down, as on iOS.)
  cairo_matrix_init(&m, w / p->rect.size.width, 0, 0, -h / p->rect.size.height,
                    -p->rect.origin.x * w / p->rect.size.width,
                    (p->rect.origin.y + p->rect.size.height) * h / p->rect.size.height);
  cairo_pattern_set_matrix(pattern, &m);
  cairo_pattern_set_filter(pattern,
                           c->g->interpolation == kCGInterpolationNone ? CAIRO_FILTER_NEAREST : CAIRO_FILTER_GOOD);
  cairo_pattern_set_extend(pattern,
                           p->tiled ? CAIRO_EXTEND_REPEAT : CAIRO_EXTEND_PAD);  // PAD: no fading edges when enlarged
  cairo_surface_t *large = NULL;
  int left, top;
  if (!p->tiled && !p->image->isMask && c->g->interpolation != kCGInterpolationNone && (large = enlarged(cr, s, &m, p->rect, &left, &top))) {
    cairo_matrix_t user;
    cairo_get_matrix(cr, &user);
    user.x0 -= left, user.y0 -= top;
    cairo_pattern_destroy(pattern);
    pattern = cairo_pattern_create_for_surface(large);
    cairo_pattern_set_matrix(pattern, &user);
    cairo_pattern_set_filter(pattern, CAIRO_FILTER_NEAREST);
    cairo_pattern_set_extend(pattern, CAIRO_EXTEND_PAD);
    cairo_surface_destroy(large);  // the pattern keeps it
  }
  cairo_save(cr);
  if (!p->tiled) {
    cairo_new_path(cr);
    cairo_rectangle(cr, p->rect.origin.x, p->rect.origin.y, p->rect.size.width, p->rect.size.height);
  }
  if (p->image->isMask) {
    if (!p->tiled) cairo_clip(cr);
    set_paint(c, cr, c->g->fill, c->g->alpha);
    cairo_mask(cr, pattern);
  } else {
    cairo_set_source(cr, pattern);
    if (!p->tiled && c->g->alpha >= 1 && !unbounded(cairo_get_operator(cr))) {
      cairo_fill(cr);
    } else {
      if (!p->tiled) cairo_clip(cr);
      if (c->g->alpha < 1) cairo_paint_with_alpha(cr, c->g->alpha); else cairo_paint(cr);
    }
  }
  cairo_restore(cr);
  cairo_pattern_destroy(pattern);
}

void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image) {
  rect = CGRectStandardize(rect);
  if (!c || !image || CGRectIsEmpty(rect) || !isfinite(rect.size.width) || !isfinite(rect.size.height)) return;
  paint(obj(c), rect, true, draw_picture, &(Picture){rect, (ApxCGImage *)image, false});
}
void CGContextDrawTiledImage(CGContextRef c, CGRect rect, CGImageRef image) {
  rect = CGRectStandardize(rect);
  if (!c || !image || CGRectIsEmpty(rect)) return;
  paint(obj(c), CGRectNull, true, draw_picture, &(Picture){rect, (ApxCGImage *)image, true});
}

// ---- Clip ----

static void clip_to(ApxCGContext *c, const Shape *s) {
  clip_to_text(c);
  trace(c, c->cr, s);
  cairo_set_fill_rule(c->cr, s->eo ? CAIRO_FILL_RULE_EVEN_ODD : CAIRO_FILL_RULE_WINDING);
  cairo_set_antialias(c->cr, antialias(c));
  cairo_clip(c->cr);
}
// UNDOCUMENTED: text that is shown in several parts, one after the other, clips as one, until something else is drawn or the state is saved. With a
// clip that each part cut down, two of them would leave nothing.
static void clip_to_text(ApxCGContext *c) {
  if (!c->textClip || c->inText) return;
  ApxCGPath *text = c->textClip;
  c->textClip = nil;
  clip_to(c, &(Shape){.path = text});
  [text release];
}
void CGContextClip(CGContextRef ref) {
  STATE(ref);
  if (c->path->count) clip_to(c, &(Shape){.path = c->path});  // an empty path does not clip
  CGContextBeginPath(ref);
}
void CGContextEOClip(CGContextRef ref) {
  STATE(ref);
  if (c->path->count) clip_to(c, &(Shape){.path = c->path, .eo = true});
  CGContextBeginPath(ref);
}
void CGContextClipToRect(CGContextRef ref, CGRect r) {
  STATE(ref);
  CGContextBeginPath(ref);
  if (CGRectIsNull(r)) r = CGRectZero;
  clip_to(c, &(Shape){.rect = &r});
}
void CGContextClipToRects(CGContextRef c, const CGRect *r, size_t n) {
  CGContextBeginPath(c);
  CGContextAddRects(c, r, n);
  CGContextClip(c);
}
void CGContextResetClip(CGContextRef ref) {
  STATE(ref);
  forget_text(c);
  cairo_reset_clip(c->cr);
  if (g->mask) cairo_surface_destroy(g->mask);
  g->mask = NULL;
}
CGRect CGContextGetClipBoundingBox(CGContextRef c) {
  if (!c) return CGRectNull;
  clip_to_text(obj(c));
  double x0, y0, x1, y1;
  cairo_clip_extents(obj(c)->cr, &x0, &y0, &x1, &y1);
  return x1 <= x0 || y1 <= y0 ? CGRectNull : CGRectMake(x0, y0, x1 - x0, y1 - y0);
}

void CGContextClipToMask(CGContextRef ref, CGRect rect, CGImageRef image) {
  STATE(ref);
  rect = CGRectStandardize(rect);
  if (!image || CGRectIsEmpty(rect)) {
    CGContextClipToRect(ref, CGRectZero);
    return;
  }
  int area[4];
  CGContextClipToRect(ref, rect);
  device_clip(c->cr, area);
  int w = area[2] - area[0], h = area[3] - area[1];
  if (w <= 0 || h <= 0) return;
  cairo_surface_t *cover = ApxCGImageCreateCoverage(image, (int)CGImageGetWidth(image), (int)CGImageGetHeight(image));
  cairo_surface_t *mask = cairo_image_surface_create(CAIRO_FORMAT_A8, w, h);
  cairo_t *cr = cairo_create(mask);
  cairo_matrix_t m;
  cairo_get_matrix(c->cr, &m);
  m.x0 -= area[0], m.y0 -= area[1];
  cairo_set_matrix(cr, &m);
  double iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
  cairo_pattern_t *p = cairo_pattern_create_for_surface(cover);
  cairo_matrix_init(&m, iw / rect.size.width, 0, 0, -ih / rect.size.height, -rect.origin.x * iw / rect.size.width,
                    (rect.origin.y + rect.size.height) * ih / rect.size.height);
  cairo_pattern_set_matrix(p, &m);
  cairo_pattern_set_extend(p, CAIRO_EXTEND_PAD);
  cairo_pattern_set_filter(p, g->interpolation == kCGInterpolationNone ? CAIRO_FILTER_NEAREST : CAIRO_FILTER_GOOD);
  cairo_rectangle(cr, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
  cairo_set_source(cr, p);
  cairo_fill(cr);
  if (g->mask) {  // both masks
    cairo_identity_matrix(cr);
    cairo_set_operator(cr, CAIRO_OPERATOR_DEST_IN);
    cairo_set_source_surface(cr, g->mask, g->maskX - area[0], g->maskY - area[1]);
    cairo_paint(cr);
    cairo_surface_destroy(g->mask);
  }
  cairo_destroy(cr);
  cairo_pattern_destroy(p);
  cairo_surface_destroy(cover);
  g->mask = mask;
  g->maskX = area[0];
  g->maskY = area[1];
}

// ---- Colour ----

static void set_color(ApxCGColor **slot, CGColorRef color) {
  [(id)color retain];
  [*slot release];
  *slot = (ApxCGColor *)color;
}
void CGContextSetFillColorWithColor(CGContextRef ref, CGColorRef v) { STATE(ref); set_color(&g->fill, v); }
void CGContextSetStrokeColorWithColor(CGContextRef ref, CGColorRef v) { STATE(ref); set_color(&g->stroke, v); }

static void set_space(ApxCGColorSpace **slot, ApxCGColor **color, CGColorSpaceRef space) {
  if (!space) return;
  [(id)space retain];
  [*slot release];
  *slot = (ApxCGColorSpace *)space;
  CGFloat black[5] = {0, 0, 0, 0, 0};
  size_t n = CGColorSpaceGetNumberOfComponents(space);
  if (n > 4) return;
  if (n == 4) black[3] = 1;
  black[n] = 1;
  CGColorRef c = CGColorCreate(space, black);
  set_color(color, c);
  CGColorRelease(c);
}
void CGContextSetFillColorSpace(CGContextRef ref, CGColorSpaceRef v) {
  STATE(ref);
  set_space(&g->fillSpace, &g->fill, v);
}
void CGContextSetStrokeColorSpace(CGContextRef ref, CGColorSpaceRef v) {
  STATE(ref);
  set_space(&g->strokeSpace, &g->stroke, v);
}
void CGContextSetFillColor(CGContextRef ref, const CGFloat *v) {
  STATE(ref);
  CGColorRef color = CGColorCreate((CGColorSpaceRef)g->fillSpace, v);
  if (color) set_color(&g->fill, color);
  CGColorRelease(color);
}
void CGContextSetStrokeColor(CGContextRef ref, const CGFloat *v) {
  STATE(ref);
  CGColorRef color = CGColorCreate((CGColorSpaceRef)g->strokeSpace, v);
  if (color) set_color(&g->stroke, color);
  CGColorRelease(color);
}
static void set_pattern(ApxCGColorSpace *space, ApxCGColor **slot, CGPatternRef pattern, const CGFloat *v) {
  CGColorSpaceRef made = NULL;
  if (space->model != kCGColorSpaceModelPattern) space = (ApxCGColorSpace *)(made = CGColorSpaceCreatePattern(NULL));
  CGColorRef color = CGColorCreateWithPattern((CGColorSpaceRef)space, pattern, v);
  if (color) set_color(slot, color);
  CGColorRelease(color);
  CGColorSpaceRelease(made);
}
void CGContextSetFillPattern(CGContextRef ref, CGPatternRef p, const CGFloat *v) {
  STATE(ref);
  set_pattern(g->fillSpace, &g->fill, p, v);
}
void CGContextSetStrokePattern(CGContextRef ref, CGPatternRef p, const CGFloat *v) {
  STATE(ref);
  set_pattern(g->strokeSpace, &g->stroke, p, v);
}
void CGContextSetPatternPhase(CGContextRef ref, CGSize v) { STATE(ref); g->patternPhase = v; }

static void components(ApxCGColorSpace **space, ApxCGColor **slot, CGColorSpaceRef made, const CGFloat *v) {
  CGColorRef color = CGColorCreate(made, v);
  set_color(slot, color);
  CGColorRelease(color);
  [*space release];
  *space = (ApxCGColorSpace *)made;
}
void CGContextSetGrayFillColor(CGContextRef ref, CGFloat w, CGFloat a) {
  STATE(ref);
  components(&g->fillSpace, &g->fill, CGColorSpaceCreateDeviceGray(), (CGFloat[]){w, a});
}
void CGContextSetGrayStrokeColor(CGContextRef ref, CGFloat w, CGFloat a) {
  STATE(ref);
  components(&g->strokeSpace, &g->stroke, CGColorSpaceCreateDeviceGray(), (CGFloat[]){w, a});
}
void CGContextSetRGBFillColor(CGContextRef ref, CGFloat r, CGFloat gr, CGFloat b, CGFloat a) {
  STATE(ref);
  components(&g->fillSpace, &g->fill, CGColorSpaceCreateDeviceRGB(), (CGFloat[]){r, gr, b, a});
}
void CGContextSetRGBStrokeColor(CGContextRef ref, CGFloat r, CGFloat gr, CGFloat b, CGFloat a) {
  STATE(ref);
  components(&g->strokeSpace, &g->stroke, CGColorSpaceCreateDeviceRGB(), (CGFloat[]){r, gr, b, a});
}
void CGContextSetCMYKFillColor(CGContextRef ref, CGFloat cy, CGFloat m, CGFloat y, CGFloat k, CGFloat a) {
  STATE(ref);
  components(&g->fillSpace, &g->fill, CGColorSpaceCreateDeviceCMYK(), (CGFloat[]){cy, m, y, k, a});
}
void CGContextSetCMYKStrokeColor(CGContextRef ref, CGFloat cy, CGFloat m, CGFloat y, CGFloat k, CGFloat a) {
  STATE(ref);
  components(&g->strokeSpace, &g->stroke, CGColorSpaceCreateDeviceCMYK(), (CGFloat[]){cy, m, y, k, a});
}

// ---- Text ----

// Shared with UIKit's string drawing and Core Text: one run of one font, with everything the state says (shadow, alpha,
// blend mode, text drawing mode). y grows down in the text (flip = false) when the context is UIKit's.
typedef struct {
  ApxFont *font;
  CGFloat size, x, baseline, spacing;
  const uint16_t *text;
  size_t n;
  bool flip, stroke, matrix;
  int glyph;  // instead of text
} Run;

void apx_text_path(void *cr, ApxFont *font, double size, const uint16_t *text, size_t n, double x, double baseline);

static void run_pieces(cairo_t *cr, Run *r, bool path) {
  if (!r->text) {
    apx_glyph_out(cr, r->font, r->size, r->glyph, r->x, r->baseline, path);
    return;
  }
  if (r->spacing == 0) {
    (path ? apx_text_path : apx_text_draw)(cr, r->font, r->size, r->text, r->n, r->x, r->baseline);
    return;
  }
  // Extra space after every character: each is drawn on its own.
  double *advances = malloc(r->n * sizeof *advances), x = r->x;
  if (!advances) abort();
  apx_text_width(r->font, r->size, r->text, r->n, advances);
  for (size_t i = 0; i < r->n;) {
    size_t k = i + 1;
    while (k < r->n && advances[k] == 0) k++;
    (path ? apx_text_path : apx_text_draw)(cr, r->font, r->size, r->text + i, k - i, x, r->baseline);
    x += advances[i] + (advances[i] > 0 ? r->spacing : 0);
    i = k;
  }
  free(advances);
}

static void place_run(ApxCGContext *c, cairo_t *cr, Run *r) {
  if (r->matrix) {
    cairo_matrix_t t = ApxMatrix(c->textMatrix);
    cairo_transform(cr, &t);
  }
  if (r->flip) {
    cairo_translate(cr, r->x, r->baseline);
    cairo_scale(cr, 1, -1);
    r->x = r->baseline = 0;
  }
}
// Whether a colour picture can be in it: cairo draws those without the alpha of the source.
static bool may_have_pictures(const Run *r) {
  if (!r->text) return true;
  for (size_t i = 0; i < r->n; i++) if (r->text[i] >= 0x2000) return true;
  return false;
}
static void draw_run(ApxCGContext *c, cairo_t *cr, void *ctx) {
  Run *r = ctx;
  ApxCGColor *color = r->stroke ? c->g->stroke : c->g->fill;
  // As on a device: an emoji has the alpha of the context but not that of the text's colour, unless that is 0.
  // Other operators need the original destination and the glyph mask, even with transparent ink.
  bool normal = c->g->blend == kCGBlendModeNormal;
  if (normal && color && CGColorGetAlpha((CGColorRef)color) <= 0) return;
  bool together = normal && !r->stroke && c->g->alpha < 1 && may_have_pictures(r);
  cairo_save(cr);
  if (together) cairo_push_group(cr);
  set_paint(c, cr, color, together ? 1 : c->g->alpha);
  place_run(c, cr, r);
  if (r->stroke) {
    cairo_new_path(cr);
    run_pieces(cr, r, true);
    cairo_set_line_width(cr, c->g->lineWidth);
    cairo_set_line_join(cr, c->g->join);
    cairo_set_miter_limit(cr, c->g->miterLimit);
    cairo_stroke(cr);
  } else {
    run_pieces(cr, r, false);
  }
  if (together) {
    cairo_pop_group_to_source(cr);
    cairo_paint_with_alpha(cr, c->g->alpha);
  }
  cairo_restore(cr);
}

// Adds the run's outlines to the text that clips. What has none, as a colour picture, lets nothing through.
static void clip_run(ApxCGContext *c, Run r) {
  if (c->g->textMode < kCGTextFillClip) return;
  if (!c->textClip) c->textClip = (ApxCGPath *)CGPathCreateMutable();
  cairo_t *cr = c->cr;
  cairo_save(cr);
  cairo_new_path(cr);
  place_run(c, cr, &r);
  run_pieces(cr, &r, true);
  cairo_set_matrix(cr, &c->base);  // so that the path is told in CG device space
  cairo_path_t *all = cairo_copy_path(cr);
  CGMutablePathRef to = (CGMutablePathRef)c->textClip;
  for (int i = 0; !all->status && i < all->num_data && all->data[i].header.length > 0; i += all->data[i].header.length) {
    const cairo_path_data_t *d = &all->data[i];
    switch (d->header.type) {
      case CAIRO_PATH_MOVE_TO: CGPathMoveToPoint(to, NULL, d[1].point.x, d[1].point.y); break;
      case CAIRO_PATH_LINE_TO: CGPathAddLineToPoint(to, NULL, d[1].point.x, d[1].point.y); break;
      case CAIRO_PATH_CURVE_TO: CGPathAddCurveToPoint(to, NULL, d[1].point.x, d[1].point.y, d[2].point.x, d[2].point.y, d[3].point.x, d[3].point.y); break;
      default: CGPathCloseSubpath(to);
    }
  }
  cairo_path_destroy(all);
  cairo_new_path(cr);
  cairo_restore(cr);
}
void ApxCGContextBeginText(CGContextRef ref) {
  STATE(ref);
  if (g->textMode < kCGTextFillClip) clip_to_text(c);
  c->inText++;
  CGContextSaveGState(ref);
}
void ApxCGContextEndText(CGContextRef ref) {
  if (!ref) return;
  CGContextRestoreGState(ref);
  if (obj(ref)->inText > 0) obj(ref)->inText--;
}
void ApxCGContextClipText(CGContextRef ref, ApxFont *font, CGFloat size, const uint16_t *text, size_t n, CGFloat x, CGFloat baseline, CGFloat spacing) {
  if (ref && font && n) clip_run(obj(ref), (Run){font, size, x, baseline, spacing, text, n});
}

void ApxCGContextDrawText(CGContextRef ref, ApxFont *font, CGFloat size, const uint16_t *text, size_t n, CGFloat x,
                          CGFloat baseline, CGFloat spacing, bool stroke) {
  if (!ref || !font || !n) return;
  Run r = {font, size, x, baseline, spacing, text, n, false, stroke, false};
  double width = apx_text_width(font, size, text, n, NULL) + fabs(spacing) * n;
  paint(obj(ref), CGRectMake(x - size, baseline - 2 * size, width + 2 * size, 3 * size), !stroke, draw_run, &r);
}

void CGContextSetCharacterSpacing(CGContextRef ref, CGFloat v) { STATE(ref); g->spacing = v; }
void CGContextSetTextPosition(CGContextRef ref, CGFloat x, CGFloat y) {
  STATE(ref);
  c->textMatrix.tx = x;
  c->textMatrix.ty = y;
}
CGPoint CGContextGetTextPosition(CGContextRef c) {
  return c ? CGPointMake(obj(c)->textMatrix.tx, obj(c)->textMatrix.ty) : CGPointZero;
}
void CGContextSetTextMatrix(CGContextRef ref, CGAffineTransform t) { STATE(ref); c->textMatrix = t; }
CGAffineTransform CGContextGetTextMatrix(CGContextRef c) { return c ? obj(c)->textMatrix : CGAffineTransformIdentity; }
void CGContextSetTextDrawingMode(CGContextRef ref, CGTextDrawingMode v) { STATE(ref); g->textMode = v; }
void ApxCGContextGetTextMode(CGContextRef ref, bool *fill, bool *stroke) {
  CGTextDrawingMode mode = ref ? obj(ref)->g->textMode : kCGTextFill;
  *fill = mode == kCGTextFill || mode == kCGTextFillStroke || mode == kCGTextFillClip || mode == kCGTextFillStrokeClip;
  *stroke =
      mode == kCGTextStroke || mode == kCGTextFillStroke || mode == kCGTextStrokeClip || mode == kCGTextFillStrokeClip;
}
void CGContextSetFont(CGContextRef ref, CGFontRef v) {
  STATE(ref);
  [(id)v retain];
  [g->font release];
  g->font = (ApxCGFont *)v;
}
void CGContextSetFontSize(CGContextRef ref, CGFloat v) { STATE(ref); g->fontSize = v; }
void CGContextSelectFont(CGContextRef ref, const char *name, CGFloat size, CGTextEncoding encoding) {
  if (!ref || !name) return;
  CGFontRef f = CGFontCreateWithFontName((CFStringRef)[NSString stringWithUTF8String:name]);
  CGContextSetFont(ref, f);
  CGContextSetFontSize(ref, size);
  CGFontRelease(f);
}

// Text at the text matrix, y up in its own space: what Core Text and the old text functions draw. Moves the text
// position.
void ApxCGContextShowText(CGContextRef ref, ApxFont *font, CGFloat size, const uint16_t *text, size_t n) {
  STATE(ref);
  if (!font || !n) return;
  bool fill, stroke;
  ApxCGContextGetTextMode(ref, &fill, &stroke);
  double width = apx_text_width(font, size, text, n, NULL);
  CGRect box =
      CGRectApplyAffineTransform(CGRectMake(-size, -size, width + g->spacing * n + 2 * size, 3 * size), c->textMatrix);
  for (int pass = 0; pass < 2; pass++)
    if (pass ? stroke : fill) {
      Run r = {font, size, 0, 0, g->spacing, text, n, true, pass == 1, true};
      paint(c, box, true, draw_run, &r);
    }
  clip_run(c, (Run){font, size, 0, 0, g->spacing, text, n, true, false, true});
  c->textMatrix = CGAffineTransformTranslate(c->textMatrix, width + g->spacing * n, 0);
}
// The same for a glyph of the font, also one that it takes from others.
void ApxCGContextShowGlyph(CGContextRef ref, ApxFont *font, CGFloat size, CGGlyph glyph) {
  STATE(ref);
  if (!font) return;
  uint16_t text[40];
  size_t units = ApxCTGlyphText(font, glyph, text);
  if (units) {
    ApxCGContextShowText(ref, font, size, text, units);
    return;
  }
  bool fill, stroke;
  ApxCGContextGetTextMode(ref, &fill, &stroke);
  double width = apx_glyph_advance(font, size, glyph);
  CGRect box = CGRectApplyAffineTransform(CGRectMake(-size, -size, width + 2 * size, 3 * size), c->textMatrix);
  for (int pass = 0; pass < 2; pass++)
    if (pass ? stroke : fill) {
      Run r = {.font = font, .size = size, .flip = true, .stroke = pass == 1, .matrix = true, .glyph = glyph};
      paint(c, box, true, draw_run, &r);
    }
  clip_run(c, (Run){.font = font, .size = size, .flip = true, .matrix = true, .glyph = glyph});
  c->textMatrix = CGAffineTransformTranslate(c->textMatrix, width + g->spacing, 0);
}
void CGContextShowText(CGContextRef c, const char *string, size_t length) {
  if (!c || !string || !length) return;
  uint16_t *text = malloc(length * 2);  // Mac Roman and Latin 1 agree on ASCII, which is all this is used for
  if (!text) abort();
  for (size_t i = 0; i < length; i++) text[i] = (uint8_t)string[i];
  ApxCGFont *f = obj(c)->g->font;
  ApxCGContextShowText(c, f ? f->font : apx_font(NULL, 400, 0), obj(c)->g->fontSize, text, length);
  free(text);
}
// The positions are in text space.
void CGContextShowGlyphsAtPositions(CGContextRef c, const CGGlyph *glyphs, const CGPoint *at, size_t count) {
  if (!c || !glyphs || !at) return;
  ApxCGFont *f = obj(c)->g->font;
  if (!f) return;
  CGAffineTransform m = obj(c)->textMatrix;
  for (size_t i = 0; i < count; i++) {
    CGPoint p = CGPointApplyAffineTransform(at[i], m);
    obj(c)->textMatrix.tx = p.x;
    obj(c)->textMatrix.ty = p.y;
    ApxCGContextShowGlyph(c, f->font, obj(c)->g->fontSize, glyphs[i]);
    obj(c)->textMatrix = m;
  }
}
void CGContextShowTextAtPoint(CGContextRef c, CGFloat x, CGFloat y, const char *string, size_t length) {
  CGContextSetTextPosition(c, x, y);
  CGContextShowText(c, string, length);
}
// Glyphs are always antialiased in grey and placed at fractions of a pixel.
void CGContextSetShouldSmoothFonts(CGContextRef c, bool v) {}
void CGContextSetAllowsFontSmoothing(CGContextRef c, bool v) {}
void CGContextSetShouldSubpixelPositionFonts(CGContextRef c, bool v) {}
void CGContextSetAllowsFontSubpixelPositioning(CGContextRef c, bool v) {}
void CGContextSetShouldSubpixelQuantizeFonts(CGContextRef c, bool v) {}
void CGContextSetAllowsFontSubpixelQuantization(CGContextRef c, bool v) {}

// ---- Transparency layers ----

void CGContextBeginTransparencyLayer(CGContextRef ref, CFDictionaryRef info) {
  CGContextSaveGState(ref);
  STATE(ref);
  cairo_push_group(c->cr);
  c->layers++;
  g->alpha = 1;
  g->blend = kCGBlendModeNormal;
  [g->shadow release];
  g->shadow = nil;
  if (g->mask) cairo_surface_destroy(g->mask);
  g->mask = NULL;
}
void CGContextBeginTransparencyLayerWithRect(CGContextRef c, CGRect rect, CFDictionaryRef info) {
  CGContextBeginTransparencyLayer(c, info);
  CGContextClipToRect(c, rect);
}
static void draw_group(ApxCGContext *c, cairo_t *cr, void *ctx) {
  cairo_save(cr);
  // The group was made under c's matrix; on another surface only the offset differs, which cr's matrix has.
  cairo_set_source(cr, ctx);
  if (c->g->alpha < 1) cairo_paint_with_alpha(cr, c->g->alpha); else cairo_paint(cr);
  cairo_restore(cr);
}
void CGContextEndTransparencyLayer(CGContextRef ref) {
  STATE(ref);
  if (c->layers <= 0 || !g->next) return;
  c->layers--;
  cairo_pattern_t *group = cairo_pop_group(c->cr);
  CGContextRestoreGState(ref);
  paint(c, CGRectNull, true, draw_group, group);
  cairo_pattern_destroy(group);
}
