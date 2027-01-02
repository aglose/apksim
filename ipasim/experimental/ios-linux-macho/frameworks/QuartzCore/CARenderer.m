// Draws layer trees with cairo: per layer the shadow, background, contents, sublayers and border, bottom to top.
#import "IOSurface_Private.h"
#import "QuartzCore_Private.h"
#include <math.h>
#include <string.h>

// Keep the underlying surfaces available while an offscreen group is being drawn.
// Only a backdrop filter needs to composite them. Painting into the group itself
// would apply the group's mask and opacity to the background a second time.
typedef struct Backdrop {
  cairo_surface_t *surface;
  const struct Backdrop *below;
  const CATransform3D *toParent;
} Backdrop;
typedef struct { cairo_t *cr; double now; BOOL presentation, inContext; const Backdrop *below; } Pen;  // inContext: for renderInContext:
static void drawLayer(Pen *pen, CALayer *layer, double alpha);
static void drawBody(Pen *pen, CALayer *layer, CALayer *p, double alpha);

static double alphaOf(CGColorRef c) { return c ? CGColorGetAlpha(c) : 0; }

// The opacity of a layer by itself, 0 when it is hidden.
static double opacityOf(CALayer *p) { return p->_v.hidden || p->_v.opacity <= 0.001 ? 0 : p->_v.opacity; }
static CATransition *transitionOf(Pen *pen, CALayer *layer, double *progress) {
  return pen->presentation && layer->_anims.count ? ApxLayerTransition(layer, pen->now, progress) : nil;
}
// What to draw its body with: a transition leads from one state of a layer to another, and either may be hidden or
// have an opacity, which is in its picture. So a layer that was hidden just now still shows until the end.
static double opacityOfBody(Pen *pen, CALayer *layer, CALayer *p) {
  double u;
  return transitionOf(pen, layer, &u) ? 1 : opacityOf(p);
}

static BOOL isRounded(const ApxLayerValues *v) { return v->cornerRadius > 0 || v->ownRadii; }
// The outline of `r`, the layer's bounds or what is `inset` within them, with its corners rounded.
static void addOutline(cairo_t *cr, CGRect r, const ApxLayerValues *v, double inset) {
  static const CACornerMask of[] = {kCALayerMinXMinYCorner, kCALayerMaxXMinYCorner, kCALayerMinXMaxYCorner, kCALayerMaxXMaxYCorner};
  double d[4], most = 0, half = fmin(r.size.width, r.size.height) / 2;
  for (int i = 0; i < 4; i++) {
    d[i] = v->ownRadii ? fmax(0, v->radii[i] - inset) : v->maskedCorners & of[i] ? fmin(fmax(0, v->cornerRadius - inset), half) : 0;
    most = fmax(most, d[i]);
  }
  if (most <= 0) {
    cairo_rectangle(cr, r.origin.x, r.origin.y, r.size.width, r.size.height);
    return;
  }
  // On the way from one size to another those of the end can be too large for now: they shrink together, as UIKit has them shrink
  double fits = fmin(fmin(r.size.width / fmax(d[0] + d[1], 1e-9), r.size.width / fmax(d[2] + d[3], 1e-9)), fmin(r.size.height / fmax(d[0] + d[2], 1e-9), r.size.height / fmax(d[1] + d[3], 1e-9)));
  for (int i = 0; i < 4 && fits < 1; i++) d[i] *= fits;
  double x0 = r.origin.x, y0 = r.origin.y, x1 = x0 + r.size.width, y1 = y0 + r.size.height;
  cairo_new_sub_path(cr);
  if (d[0] > 0) cairo_arc(cr, x0 + d[0], y0 + d[0], d[0], M_PI, 1.5 * M_PI);
  else cairo_line_to(cr, x0, y0);
  if (d[1] > 0) cairo_arc(cr, x1 - d[1], y0 + d[1], d[1], -M_PI / 2, 0);
  else cairo_line_to(cr, x1, y0);
  if (d[3] > 0) cairo_arc(cr, x1 - d[3], y1 - d[3], d[3], 0, M_PI / 2);
  else cairo_line_to(cr, x1, y1);
  if (d[2] > 0) cairo_arc(cr, x0 + d[2], y1 - d[2], d[2], M_PI / 2, M_PI);
  else cairo_line_to(cr, x0, y1);
  cairo_close_path(cr);
}

// Fills cr's path with a colour or a pattern colour.
static void fillPath(cairo_t *cr, CGColorRef color, double alpha) {
  CGFloat c[4];
  if (ApxCGColorGetRGBA(color, c)) {
    cairo_set_source_rgba(cr, c[0], c[1], c[2], c[3] * alpha);
    cairo_fill(cr);
    return;
  }
  cairo_save(cr);
  cairo_clip(cr);
  ApxCairoSetSource(cr, color);
  cairo_paint_with_alpha(cr, alpha);
  cairo_restore(cr);
}

// ---- Scaled image cache (LRU, capped at 32 MB) ----
// Keep both the immutable source and thumbnail within the budget. Skip pairs larger than 16 MB.
typedef struct ScaledEntry {
  cairo_surface_t *src;
  cairo_surface_t *scaled;
  int dst_w, dst_h;
  size_t bytes;
  uint64_t tick;
} ScaledEntry;
enum { SCALED_CAP = 32, SCALED_MAX_BYTES = 32 * 1024 * 1024 };
static ScaledEntry scaled_cache[SCALED_CAP];
static size_t scaled_bytes;
static uint64_t scaled_clock;

static void scaled_clear_slot(int idx) {
  if (!scaled_cache[idx].src) return;
  cairo_surface_destroy(scaled_cache[idx].src);
  cairo_surface_destroy(scaled_cache[idx].scaled);
  scaled_bytes -= scaled_cache[idx].bytes;
  scaled_cache[idx] = (ScaledEntry){0};
}

static cairo_surface_t *scaled_copy_for(cairo_surface_t *s, int dst_w, int dst_h) {
  if (dst_w < 16 || dst_h < 16 || dst_w > 1024 || dst_h > 1024) return NULL;
  if (cairo_surface_get_type(s) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
  for (int i = 0; i < SCALED_CAP; i++) {
    if (scaled_cache[i].src == s && scaled_cache[i].dst_w == dst_w && scaled_cache[i].dst_h == dst_h) {
      scaled_cache[i].tick = ++scaled_clock;
      return scaled_cache[i].scaled;
    }
  }
  int sw = cairo_image_surface_get_width(s), sh = cairo_image_surface_get_height(s);
  size_t bytes = ((size_t)dst_w * (size_t)dst_h + (size_t)sw * (size_t)sh) * 4;
  if (bytes > SCALED_MAX_BYTES / 2) return NULL;
  int slot = -1;
  uint64_t oldest = UINT64_MAX;
  for (int i = 0; i < SCALED_CAP; i++) {
    if (!scaled_cache[i].src) { slot = i; break; }
    if (scaled_cache[i].tick < oldest) oldest = scaled_cache[i].tick, slot = i;
  }
  while (scaled_bytes + bytes > SCALED_MAX_BYTES) {
    int victim = -1;
    uint64_t vt = UINT64_MAX;
    for (int i = 0; i < SCALED_CAP; i++)
      if (scaled_cache[i].src && scaled_cache[i].tick < vt) vt = scaled_cache[i].tick, victim = i;
    if (victim < 0) break;
    scaled_clear_slot(victim);
    slot = victim;
  }
  scaled_clear_slot(slot);
  cairo_surface_t *copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, dst_w, dst_h);
  if (cairo_surface_status(copy) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(copy);
    return NULL;
  }
  cairo_t *c = cairo_create(copy);
  cairo_scale(c, (double)dst_w / sw, (double)dst_h / sh);
  cairo_set_source_surface(c, s, 0, 0);
  cairo_pattern_set_filter(cairo_get_source(c), CAIRO_FILTER_GOOD);
  cairo_pattern_set_extend(cairo_get_source(c), CAIRO_EXTEND_PAD);
  cairo_paint(c);
  cairo_destroy(c);
  scaled_cache[slot] = (ScaledEntry){cairo_surface_reference(s), copy, dst_w, dst_h, bytes, ++scaled_clock};
  scaled_bytes += bytes;
  return copy;
}

// ---- Contents ----
static void drawPart(cairo_t *cr, cairo_surface_t *s, CGRect src, CGRect dst, double alpha, int filter) {
  if (dst.size.width <= 0 || dst.size.height <= 0 || src.size.width <= 0 || src.size.height <= 0) return;
  cairo_matrix_t m;
  double sx = src.size.width / dst.size.width, sy = src.size.height / dst.size.height;
  cairo_matrix_init(&m, sx, 0, 0, sy, src.origin.x - dst.origin.x * sx, src.origin.y - dst.origin.y * sy);
  cairo_pattern_t *p = cairo_pattern_create_for_surface(s);
  cairo_pattern_set_matrix(p, &m);
  cairo_pattern_set_filter(p, filter);
  cairo_pattern_set_extend(p, CAIRO_EXTEND_PAD);
  cairo_set_source(cr, p);
  cairo_pattern_destroy(p);
  cairo_rectangle(cr, dst.origin.x, dst.origin.y, dst.size.width, dst.size.height);
  if (alpha >= 1) {
    cairo_fill(cr);
  } else {
    cairo_save(cr);
    cairo_clip(cr);
    cairo_paint_with_alpha(cr, alpha);
    cairo_restore(cr);
  }
}
static BOOL shows(CALayer *p) { return p->_contents || p->_backing; }
static cairo_surface_t *surfaceOf(CALayer *p) {
  if (p->_contents) {
    if ([p->_contents isKindOfClass:IOSurface.class]) return [(IOSurface *)p->_contents _apxPicture];
    if (CFGetTypeID((__bridge CFTypeRef)p->_contents) != CGImageGetTypeID()) return NULL;
    return ApxCGImageGetSurface((__bridge CGImageRef)p->_contents);
  }
  return p->_backing;
}
static void drawContents(cairo_t *cr, CALayer *p, cairo_surface_t *s, double alpha, BOOL inContext) {
  const ApxLayerValues *v = &p->_v;
  double w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s), scale = v->contentsScale ?: 1;
  CGRect src = CGRectMake(v->contentsRect.origin.x * w, v->contentsRect.origin.y * h, v->contentsRect.size.width * w,
                          v->contentsRect.size.height * h);
  CGRect b = v->bounds, dst = b;
  CGSize own = CGSizeMake(src.size.width / scale, src.size.height / scale);
  NSString *g = p->_contentsGravity;
  if (!g || [g isEqualToString:kCAGravityResize]) {
    // A backing store is a whole number of pixels: do not squeeze the last one.
    if (!p->_contents && fabs(own.width - b.size.width) * scale < 1 && fabs(own.height - b.size.height) * scale < 1) {
      dst.size = own;
    }
  } else if ([g isEqualToString:kCAGravityResizeAspect] || [g isEqualToString:kCAGravityResizeAspectFill]) {
    double kx = b.size.width / own.width, ky = b.size.height / own.height;
    double k = [g isEqualToString:kCAGravityResizeAspect] ? fmin(kx, ky) : fmax(kx, ky);
    dst.size = CGSizeMake(own.width * k, own.height * k);
    dst.origin.x += (b.size.width - dst.size.width) / 2;
    dst.origin.y += (b.size.height - dst.size.height) / 2;
  } else {
    // The names are for y up, as in the documentation of the Mac: UIKit's top is Core Animation's bottom.
    double fx = [g hasSuffix:@"eft"] ? 0 : [g hasSuffix:@"ight"] ? 1 : 0.5;
    double fy = [g hasPrefix:@"bottom"] ? 0 : [g hasPrefix:@"top"] ? 1 : 0.5;
    dst.size = own;
    dst.origin.x += (b.size.width - own.width) * fx;
    dst.origin.y += (b.size.height - own.height) * fy;
  }
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  double shrink = src.size.width / fmax(1e-6, dst.size.width * hypot(m.xx, m.yx));
  int filter = [p->_magnificationFilter isEqualToString:kCAFilterNearest] && shrink <= 1 ? CAIRO_FILTER_NEAREST
               : shrink > 1.5                                                            ? CAIRO_FILTER_GOOD
                                                                                         : CAIRO_FILTER_BILINEAR;
  CGRect c = v->contentsCenter;
  if (c.size.width >= 1 && c.size.height >= 1) {
    // Outside the picture, drawPart must extend the edge pixels over the rest of dst.
    if (inContext && src.origin.x >= 0 && src.origin.y >= 0 && CGRectGetMaxX(src) <= w && CGRectGetMaxY(src) <= h &&
        src.size.width > 0 && src.size.height > 0 && dst.size.width > 0 && dst.size.height > 0) {
      // renderInContext: draws the whole picture and clips it to the part that shows. An edge within a pixel is smoothed by both where
      // the picture is not cut, so it is fainter than on the screen.
      double kx = dst.size.width / src.size.width, ky = dst.size.height / src.size.height;
      CGRect whole = CGRectMake(dst.origin.x - src.origin.x * kx, dst.origin.y - src.origin.y * ky, w * kx, h * ky);
      double x0 = INFINITY, y0 = INFINITY, x1 = -INFINITY, y1 = -INFINITY;
      for (int i = 0; i < 4; i++) {
        double x = dst.origin.x + (i & 1) * dst.size.width, y = dst.origin.y + (i >> 1) * dst.size.height;
        cairo_user_to_device(cr, &x, &y);
        x0 = fmin(x0, x), y0 = fmin(y0, y), x1 = fmax(x1, x), y1 = fmax(y1, y);
      }
      cairo_matrix_t m;
      cairo_get_matrix(cr, &m);
      cairo_save(cr);
      cairo_identity_matrix(cr);
      cairo_rectangle(cr, floor(x0), floor(y0), ceil(x1) - floor(x0), ceil(y1) - floor(y0));
      cairo_clip(cr);
      cairo_set_matrix(cr, &m);
      // In a group, as cairo makes one rectangle of a fill and a clip, which would be smoothed once.
      cairo_push_group(cr);
      drawPart(cr, s, CGRectMake(0, 0, w, h), whole, alpha, filter);
      cairo_pop_group_to_source(cr);
      cairo_rectangle(cr, dst.origin.x, dst.origin.y, dst.size.width, dst.size.height);
      cairo_fill(cr);
      cairo_restore(cr);
      return;
    }
    // Only main-thread draws of immutable images can reuse a scaled copy.
    // IOSurfaces and layer backing stores can change without changing address.
    if (!inContext && filter == CAIRO_FILTER_GOOD && p->_contents && apx_is_main_thread() &&
        CFGetTypeID((__bridge CFTypeRef)p->_contents) == CGImageGetTypeID() &&
        CGRectEqualToRect(src, CGRectMake(0, 0, w, h))) {
      double dw = dst.size.width * hypot(m.xx, m.yx), dh = dst.size.height * hypot(m.xy, m.yy);
      if (dw >= 16 && dh >= 16 && dw <= 1024 && dh <= 1024 && h > dh * 1.5) {
        int iw = (int)llround(dw), ih = (int)llround(dh);
        cairo_surface_t *cached = scaled_copy_for(s, iw, ih);
        if (cached) {
          s = cached;
          src = CGRectMake(0, 0, iw, ih);
          filter = CAIRO_FILTER_BILINEAR;
        }
      }
    }
    drawPart(cr, s, src, dst, alpha, filter);
    return;
  }
  // Nine parts: the corners keep their size.
  double sx[4] = {0, c.origin.x * src.size.width, (c.origin.x + c.size.width) * src.size.width, src.size.width};
  double sy[4] = {0, c.origin.y * src.size.height, (c.origin.y + c.size.height) * src.size.height, src.size.height};
  double dx[4] = {0, sx[1] / scale, dst.size.width - (sx[3] - sx[2]) / scale, dst.size.width};
  double dy[4] = {0, sy[1] / scale, dst.size.height - (sy[3] - sy[2]) / scale, dst.size.height};
  for (int j = 0; j < 3; j++) {
    for (int i = 0; i < 3; i++) {
      drawPart(cr, s, CGRectMake(src.origin.x + sx[i], src.origin.y + sy[j], sx[i + 1] - sx[i], sy[j + 1] - sy[j]),
               CGRectMake(dst.origin.x + dx[i], dst.origin.y + dy[j], dx[i + 1] - dx[i], dy[j + 1] - dy[j]), alpha,
               filter);
    }
  }
}

// ---- Shadow ----
static void drawShadow(Pen *pen, CALayer *layer, CALayer *p, double alpha) {
  cairo_t *cr = pen->cr;
  const ApxLayerValues *v = &p->_v;
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  double scale = sqrt(fabs(m.xx * m.yy - m.xy * m.yx)), sigma = fmax(0, v->shadowRadius);
  if (scale <= 0 || scale > 64) return;
  BOOL solid = !p->_shadowPath && alphaOf(p->_backgroundColor) > 0;
  CGRect shape = v->bounds;
  if (p->_shadowPath) {
    shape = CGPathGetBoundingBox(p->_shadowPath);
  } else if (!solid) {
    // The shape is that of everything the layer draws; sublayers may reach out of the bounds.
    double x0, y0, x1, y1;
    cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
    CGRect reach = v->bounds;
    double u;
    for (CALayer *s in layer->_sublayers) {
      if (s->_v.hidden && !transitionOf(pen, s, &u)) continue;
      reach = CGRectUnion(reach, ApxLayerRectToParent(s, s->_v.bounds));
    }
    shape = CGRectIntersection(reach, CGRectInset(CGRectMake(x0, y0, x1 - x0, y1 - y0), -4 * sigma, -4 * sigma));
  }
  if (CGRectIsNull(shape) || CGRectIsInfinite(shape) || CGRectIsEmpty(shape)) return;
  double pad = ceil(3 * sigma * scale) + 1;
  int w = (int)ceil(shape.size.width * scale + 2 * pad), h = (int)ceil(shape.size.height * scale + 2 * pad);
  if (w <= 0 || h <= 0 || w > 8192 || h > 8192) return;
  double key[12] = {shape.size.width,
                   shape.size.height,
                   scale,
                   sigma,
                   v->cornerRadius,
                   v->maskedCorners,
                   shape.origin.x - v->bounds.origin.x,
                   shape.origin.y - v->bounds.origin.y,
                   v->ownRadii ? v->radii[0] : 0,
                   v->ownRadii ? v->radii[1] : 0,
                   v->ownRadii ? v->radii[2] : 0,
                   v->ownRadii ? v->radii[3] : 0};
  BOOL cached = solid || p->_shadowPath;
  cairo_surface_t *s = NULL;
  // CGPathEqualToPath says YES at once for the same path, which is what a layer at rest has.
  if (cached && layer->_shadowCache && memcmp(key, layer->_shadowKey, sizeof key) == 0 &&
      CGPathEqualToPath(p->_shadowPath, layer->_shadowCachePath)) {
    s = cairo_surface_reference(layer->_shadowCache);
  } else {
    s = cairo_image_surface_create(CAIRO_FORMAT_A8, w, h);
    cairo_t *c = cairo_create(s);
    cairo_translate(c, pad, pad);
    cairo_scale(c, scale, scale);
    cairo_translate(c, -shape.origin.x, -shape.origin.y);
    if (p->_shadowPath) {
      ApxCairoAddPath(c, p->_shadowPath);
      cairo_fill(c);
    } else if (solid) {
      addOutline(c, v->bounds, v, 0);
      cairo_fill(c);
    } else {
      Pen inner = {c, pen->now, pen->presentation, pen->inContext};
      float opacity = p->_v.shadowOpacity;
      p->_v.shadowOpacity = 0;
      drawBody(&inner, layer, p, 1);
      p->_v.shadowOpacity = opacity;
    }
    cairo_destroy(c);
    cairo_surface_flush(s);
    if (sigma > 0) ApxBlurA8(s, sigma * scale);
    if (cached) {
      if (layer->_shadowCache) cairo_surface_destroy(layer->_shadowCache);
      layer->_shadowCache = cairo_surface_reference(s);
      memcpy(layer->_shadowKey, key, sizeof key);
      CGPathRelease(layer->_shadowCachePath);
      layer->_shadowCachePath = CGPathRetain(p->_shadowPath);
    }
  }
  CGFloat color[4];
  ApxCGColorGetRGBA(p->_shadowColor, color);
  double a = color[3] * v->shadowOpacity * alpha * (solid ? alphaOf(p->_backgroundColor) : 1);
  cairo_save(cr);
  cairo_translate(cr, shape.origin.x + v->shadowOffset.width, shape.origin.y + v->shadowOffset.height);
  cairo_scale(cr, 1 / scale, 1 / scale);
  cairo_set_source_rgba(cr, color[0], color[1], color[2], fmin(1, a));
  cairo_mask_surface(cr, s, -pad, -pad);
  cairo_restore(cr);
  cairo_surface_destroy(s);
}

// ---- Sublayers ----
static BOOL maskReach(Pen *pen, CALayer *mask, CGRect *reach);
// Layers with their red, green and blue multiplied: from a picture of them, no larger than what they reach. *kept is the picture of the
// instance before, which this one draws over when it is large enough.
static void drawTinted(Pen *pen, NSArray<CALayer *> *layers, const double tint[3], double alpha, cairo_surface_t **kept) {
  cairo_t *cr = pen->cr;
  cairo_matrix_t m;
  double x0, y0, x1, y1;
  cairo_save(cr);
  CGRect all = CGRectNull, r;
  for (CALayer *s in layers) all = maskReach(pen, s, &r) ? CGRectUnion(all, r) : CGRectInfinite;
  if (!CGRectIsNull(all) && !CGRectIsInfinite(all)) {
    cairo_rectangle(cr, all.origin.x, all.origin.y, all.size.width, all.size.height);
    cairo_clip(cr);
  }
  cairo_get_matrix(cr, &m);
  cairo_identity_matrix(cr);
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  x0 = floor(x0), y0 = floor(y0);
  int w = (int)fmin(ceil(x1) - x0, 8192), h = (int)fmin(ceil(y1) - y0, 8192);
  if (w > 0 && h > 0) {
    if (*kept && (cairo_image_surface_get_width(*kept) < w || cairo_image_surface_get_height(*kept) < h)) cairo_surface_destroy(*kept), *kept = NULL;
    cairo_surface_t *picture = *kept ?: cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    Pen inner = {cairo_create(picture), pen->now, pen->presentation, pen->inContext};
    cairo_rectangle(inner.cr, 0, 0, w, h);
    cairo_clip(inner.cr);
    if (*kept) {
      cairo_set_operator(inner.cr, CAIRO_OPERATOR_CLEAR);
      cairo_paint(inner.cr);
      cairo_set_operator(inner.cr, CAIRO_OPERATOR_OVER);
    }
    *kept = picture;
    cairo_translate(inner.cr, -x0, -y0);
    cairo_transform(inner.cr, &m);
    for (CALayer *s in layers) drawLayer(&inner, s, 1);
    cairo_destroy(inner.cr);
    cairo_surface_flush(picture);
    uint8_t *data = cairo_image_surface_get_data(picture);
    int stride = cairo_image_surface_get_stride(picture);
    uint32_t k[3];
    for (int i = 0; i < 3; i++) k[i] = (uint32_t)lround(tint[i] * 256);
    for (int y = 0; data && y < h; y++) {
      uint32_t *row = (uint32_t *)(data + (size_t)y * stride);
      for (int x = 0; x < w; x++) {
        uint32_t v = row[x];
        if (v) row[x] = (v & 0xFF000000) | ((v >> 16 & 255) * k[0] >> 8) << 16 | ((v >> 8 & 255) * k[1] >> 8) << 8 | (v & 255) * k[2] >> 8;
      }
    }
    cairo_surface_mark_dirty(picture);
    cairo_set_source_surface(cr, picture, x0, y0);
    cairo_rectangle(cr, x0, y0, w, h);
    cairo_clip(cr);
    cairo_paint_with_alpha(cr, alpha);
    cairo_set_source_rgb(cr, 0, 0, 0);
  }
  cairo_restore(cr);
}
static void drawSublayers(Pen *pen, CALayer *layer, double alpha) {
  NSArray<CALayer *> *subs = ApxLayerSorted(layer);
  if (!subs.count) return;
  if (![layer isKindOfClass:[CAReplicatorLayer class]]) {
    for (CALayer *s in subs) drawLayer(pen, s, alpha);
    return;
  }
  CALayer *shown = pen->presentation ? ApxLayerForRender(layer, pen->now) : layer;
  CAReplicatorLayer *r = (CAReplicatorLayer *)shown;
  CGRect b = r.bounds;
  CATransform3D t = r.instanceTransform;
  NSInteger n = r.instanceCount;
  double cx = b.origin.x + b.size.width * r.anchorPoint.x, cy = b.origin.y + b.size.height * r.anchorPoint.y;
  double start = pen->now;
  CGFloat color[4] = {1, 1, 1, 1};
  if (r.instanceColor) ApxCGColorGetRGBA(r.instanceColor, color);
  const float more[4] = {r.instanceRedOffset, r.instanceGreenOffset, r.instanceBlueOffset, r.instanceAlphaOffset};
  cairo_surface_t *kept = NULL;
  cairo_save(pen->cr);
  for (NSInteger i = 0; i < n; i++) {
    pen->now = start - i * r.instanceDelay;
    double c[4];
    for (int k = 0; k < 4; k++) c[k] = fmin(1, fmax(0, color[k] + i * more[k]));
    double shownAlpha = c[3];
    if (shownAlpha > 0 && (c[0] < 1 || c[1] < 1 || c[2] < 1)) {
      drawTinted(pen, subs, c, alpha * shownAlpha, &kept);
    } else if (shownAlpha > 0) {
      for (CALayer *s in subs) drawLayer(pen, s, alpha * shownAlpha);
    }
    cairo_matrix_t m;
    cairo_matrix_init(&m, t.m11, t.m12, t.m21, t.m22, t.m41, t.m42);
    if (fabs(t.m11 * t.m22 - t.m12 * t.m21) < 1e-9) break;
    cairo_translate(pen->cr, cx, cy);
    cairo_transform(pen->cr, &m);
    cairo_translate(pen->cr, -cx, -cy);
  }
  pen->now = start;
  cairo_restore(pen->cr);
  if (kept) cairo_surface_destroy(kept);
}

// What the layer itself shows, in its own coordinates. `p` has the animated values, `layer` the tree.
static BOOL drawBase(Pen *pen, CALayer *layer, CALayer *p, double alpha) {
  cairo_t *cr = pen->cr;
  const ApxLayerValues *v = &p->_v;
  CGRect b = v->bounds;
  BOOL rounded = isRounded(v), sized = b.size.width > 0 && b.size.height > 0;
  cairo_surface_t *s = surfaceOf(p);
  BOOL own = [p _apxHasOwnContent];
  if (v->masksToBounds) {
    if (!sized) return NO;
    if (!rounded || s || own || layer->_sublayers.count) {
      addOutline(cr, b, v, 0);
      cairo_clip(cr);
    }
  } else if (v->shadowOpacity > 0 && alphaOf(p->_shadowColor) > 0) {
    drawShadow(pen, layer, p, alpha);
  }
  if (sized && alphaOf(p->_backgroundColor) > 0) {
    addOutline(cr, b, v, 0);
    fillPath(cr, p->_backgroundColor, alpha);
  }
  if (s && sized) drawContents(cr, p, s, alpha, pen->inContext);
  if (own) {
    cairo_save(cr);
    if (rounded && !v->masksToBounds && [p isKindOfClass:[CAGradientLayer class]]) {
      addOutline(cr, b, v, 0);
      cairo_clip(cr);
    }
    [p _apxDrawContentInCairo:cr alpha:alpha];
    cairo_restore(cr);
  }
  return YES;
}
static void drawParts(Pen *pen, CALayer *layer, CALayer *p, double alpha) {
  if (!drawBase(pen, layer, p, alpha)) return;
  cairo_t *cr = pen->cr;
  const ApxLayerValues *v = &p->_v;
  CGRect b = v->bounds;
  BOOL sized = b.size.width > 0 && b.size.height > 0;
  drawSublayers(pen, layer, alpha);
  if (sized && v->borderWidth > 0 && alphaOf(p->_borderColor) > 0) {
    double w = fmin(v->borderWidth, fmin(b.size.width, b.size.height) / 2);
    addOutline(cr, b, v, 0);
    addOutline(cr, CGRectInset(b, w, w), v, w);
    cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
    fillPath(cr, p->_borderColor, alpha);
    cairo_set_fill_rule(cr, CAIRO_FILL_RULE_WINDING);
  }
}

// How many things are drawn on top of each other: with one, its opacity can go straight into its colour.
static int overlapping(Pen *pen, CALayer *layer, CALayer *p) {
  int n = (alphaOf(p->_backgroundColor) > 0) + shows(p) + ([p _apxHasOwnContent] ? 1 : 0) +
          (p->_v.borderWidth > 0 && alphaOf(p->_borderColor) > 0) + (p->_v.shadowOpacity > 0 && !p->_v.masksToBounds);
  for (CALayer *s in layer->_sublayers) n += opacityOfBody(pen, s, s) > 0;
  return n;
}
static void pushGroup(Pen *pen, Backdrop *under) {
  *under = (Backdrop){cairo_get_group_target(pen->cr), pen->below, NULL};
  pen->below = under;
  cairo_push_group(pen->cr);
}

// The parts with one opacity for them all, so that nothing shines through what covers it.
static void drawTogether(Pen *pen, CALayer *layer, CALayer *p, double alpha) {
  if (alpha >= 1 || !p->_v.allowsGroupOpacity || overlapping(pen, layer, p) <= 1) {
    drawParts(pen, layer, p, alpha);
    return;
  }
  cairo_t *cr = pen->cr;
  if (p->_v.masksToBounds) {  // keeps the group small
    CGRect b = p->_v.bounds;
    cairo_rectangle(cr, b.origin.x, b.origin.y, b.size.width, b.size.height);
    cairo_clip(cr);
  }
  Backdrop under;
  pushGroup(pen, &under);
  drawParts(pen, layer, p, 1);
  cairo_pop_group_to_source(cr);
  pen->below = under.below;
  cairo_paint_with_alpha(cr, alpha);
}

static void drawImage(cairo_t *cr, id image, CGRect b, double alpha) {
  cairo_surface_t *s = image ? ApxCGImageGetSurface((__bridge CGImageRef)image) : NULL;
  if (!s) return;
  CGRect src = CGRectMake(0, 0, cairo_image_surface_get_width(s), cairo_image_surface_get_height(s));
  drawPart(cr, s, src, b, alpha, CAIRO_FILTER_BILINEAR);
}
// The second picture of a transition: the layer as it is now.
static void drawNew(Pen *pen, CALayer *layer, CALayer *p, double alpha) {
  alpha *= opacityOf(p);
  if (alpha > 0) drawTogether(pen, layer, p, alpha);
}
// The strip of a page from a to b, counted from the edge that holds it, and a shadow that is darkest at a.
static CGRect strip(CGRect r, CGRectEdge spine, double a, double b) {
  if (spine == CGRectMinXEdge) return CGRectMake(r.origin.x + a, r.origin.y, b - a, r.size.height);
  if (spine == CGRectMaxXEdge) return CGRectMake(CGRectGetMaxX(r) - b, r.origin.y, b - a, r.size.height);
  if (spine == CGRectMinYEdge) return CGRectMake(r.origin.x, r.origin.y + a, r.size.width, b - a);
  return CGRectMake(r.origin.x, CGRectGetMaxY(r) - b, r.size.width, b - a);
}
static void clipTo(cairo_t *cr, CGRect r) {
  cairo_rectangle(cr, r.origin.x, r.origin.y, MAX(0, r.size.width), MAX(0, r.size.height));
  cairo_clip(cr);
}
static void drawShade(cairo_t *cr, CGRect b, CGRectEdge spine, double from, double to, double dark, double alpha) {
  CGRect r = strip(b, spine, MIN(from, to), MAX(from, to)), p = strip(b, spine, from, from), q = strip(b, spine, to, to);
  BOOL across = spine == CGRectMinXEdge || spine == CGRectMaxXEdge;
  cairo_pattern_t *g = across ? cairo_pattern_create_linear(p.origin.x, 0, q.origin.x, 0) : cairo_pattern_create_linear(0, p.origin.y, 0, q.origin.y);
  cairo_pattern_add_color_stop_rgba(g, 0, 0, 0, 0, dark * alpha);
  cairo_pattern_add_color_stop_rgba(g, 1, 0, 0, 0, 0);
  cairo_save(cr);
  clipTo(cr, r);
  cairo_set_source(cr, g);
  cairo_paint(cr);
  cairo_restore(cr);
  cairo_pattern_destroy(g);
}
// UNDOCUMENTED: the page is folded over along a line that runs from its free edge to the spine, with shadows on both sides of its back.
static void drawCurl(Pen *pen, CALayer *layer, CALayer *p, CATransition *t, double u, double alpha) {
  cairo_t *cr = pen->cr;
  CGRect b = p->_v.bounds;
  ApxCurl c = t->_apxCurl;
  BOOL across = c.spine == CGRectMinXEdge || c.spine == CGRectMaxXEdge;
  double turned = c.comes ? 1 - u : u, whole = across ? b.size.width : b.size.height, page = c.middle ? whole / 2 : whole;
  double fold = whole - page * turned, over = whole - fold;
  if (c.roll > 0) over = MIN(over, c.roll);
  double edge = MAX(0, fold - over), sign = c.spine == CGRectMinXEdge || c.spine == CGRectMinYEdge ? 1 : -1;
  void (^page_)(BOOL) = ^(BOOL turns) {  // the state with the page, or the one without
    if (turns == c.comes) drawNew(pen, layer, p, alpha);
    else drawImage(cr, t->_apxFrom, b, alpha);
  };
  clipTo(cr, b);
  cairo_save(cr);
  clipTo(cr, strip(b, c.spine, 0, fold));
  page_(YES);
  cairo_restore(cr);
  if (over <= 0) return;
  cairo_save(cr);
  clipTo(cr, strip(b, c.spine, fold, whole));
  page_(NO);
  cairo_restore(cr);
  drawShade(cr, b, c.spine, fold, MIN(whole, fold + 40), 0.35, alpha);
  drawShade(cr, b, c.spine, edge, MAX(0, edge - 24), 0.25, alpha);
  cairo_save(cr);
  clipTo(cr, strip(b, c.spine, edge, fold));
  Backdrop under;
  pushGroup(pen, &under);
  double moved = sign * (2 * fold - whole);
  if (c.middle || t->_apxBack) {
    cairo_translate(cr, across ? moved : 0, across ? 0 : moved);
    if (c.middle) page_(NO);
    else drawImage(cr, t->_apxBack, b, alpha);
  } else {  // the front of the page, seen from behind
    CGRect line = strip(b, c.spine, fold, fold);
    cairo_matrix_t m;
    if (across) cairo_matrix_init(&m, -1, 0, 0, 1, 2 * line.origin.x, 0);
    else cairo_matrix_init(&m, 1, 0, 0, -1, 0, 2 * line.origin.y);
    cairo_transform(cr, &m);
    page_(YES);
    cairo_set_source_rgba(cr, 1, 1, 1, 0.85 * alpha);
    cairo_paint(cr);
  }
  cairo_pop_group_to_source(cr);
  pen->below = under.below;
  cairo_paint(cr);
  drawShade(cr, b, c.spine, fold, MAX(edge, fold - 50), 0.3, alpha);
  cairo_restore(cr);
}
static void drawTransition(Pen *pen, CALayer *layer, CALayer *p, CATransition *t, double u, double alpha) {
  cairo_t *cr = pen->cr;
  CGRect b = p->_v.bounds;
  NSString *type = t.type, *from = t.subtype;
  if (t->_apxCurl.on) return drawCurl(pen, layer, p, t, u, alpha);
  if (t->_apxFlip) {
    double c = cos(M_PI * u), k = fmax(1e-3, fabs(c)), x = CGRectGetMidX(b), y = CGRectGetMidY(b);
    cairo_translate(cr, x, y);
    if (t->_apxFlip <= 2) cairo_scale(cr, k, 1);
    else cairo_scale(cr, 1, k);
    cairo_translate(cr, -x, -y);
    if (c > 0) drawImage(cr, t->_apxFrom, b, alpha);
    else drawNew(pen, layer, p, alpha);
    return;
  }
  if ([type isEqualToString:kCATransitionPush] || [type isEqualToString:kCATransitionMoveIn] ||
      [type isEqualToString:kCATransitionReveal]) {
    double dx = 0, dy = 0;
    if ([from isEqualToString:kCATransitionFromRight]) dx = b.size.width;
    else if ([from isEqualToString:kCATransitionFromTop]) dy = b.size.height;  // y up in the constants' names
    else if ([from isEqualToString:kCATransitionFromBottom]) dy = -b.size.height;
    else dx = -b.size.width;
    BOOL reveal = [type isEqualToString:kCATransitionReveal], push = [type isEqualToString:kCATransitionPush];
    CGRect old = b;
    if (reveal || push) old = CGRectOffset(b, -dx * u, -dy * u);
    cairo_rectangle(cr, b.origin.x, b.origin.y, b.size.width, b.size.height);
    cairo_clip(cr);
    if (!reveal) drawImage(cr, t->_apxFrom, old, alpha);
    cairo_save(cr);
    if (!reveal) cairo_translate(cr, dx * (1 - u), dy * (1 - u));
    drawNew(pen, layer, p, alpha);
    cairo_restore(cr);
    if (reveal) drawImage(cr, t->_apxFrom, old, alpha);
    return;
  }
  Backdrop under;
  pushGroup(pen, &under);
  cairo_push_group(cr);
  drawNew(pen, layer, p, 1);
  cairo_pop_group_to_source(cr);
  pen->below = under.below;
  cairo_paint_with_alpha(cr, u);
  cairo_set_operator(cr, CAIRO_OPERATOR_ADD);
  drawImage(cr, t->_apxFrom, b, 1 - u);
  cairo_pop_group_to_source(cr);
  cairo_paint_with_alpha(cr, alpha);
}

// Where a mask can let something through, in the masked layer's coordinates. NO: it takes more than its own picture to
// say.
static BOOL maskReach(Pen *pen, CALayer *mask, CGRect *reach) {
  CALayer *p = pen->presentation ? ApxLayerForRender(mask, pen->now) : mask;
  CGRect r = p->_v.bounds;
  if (!p->_v.masksToBounds) {
    NSString *g = p->_contentsGravity;
    if (mask->_sublayers.count || p->_v.shadowOpacity > 0) return NO;
    if (shows(p) && g && ![g isEqualToString:kCAGravityResize]) return NO;
    r = [p _apxContentReach];
  }
  if (CGRectIsNull(r) || CGRectIsInfinite(r)) return NO;
  *reach = CGRectInset(ApxLayerRectToParent(p, r), -1, -1);
  return YES;
}

// ---- Effects: `filters` and `backgroundFilters` hold arrays of numbers:
//   1: [1, radius(, opaque)] gaussian blur
//   2: [2, m0..m19] 4x5 color matrix
//   4: [4, materialKind, dark] system material (luminance curve + chroma + per-style blur)
//   5: [5, glassStyle, dark, r, g, b, a] Liquid Glass (bevel refraction + wide blur + response + rim light)
static NSArray<NSNumber *> *effectOf(id e) {
  if (![e isKindOfClass:[NSArray class]] || ![[e firstObject] isKindOfClass:[NSNumber class]]) return nil;
  int kind = [[e firstObject] intValue];
  NSUInteger n = [e count];
  return (kind == 1 && (n == 2 || n == 3)) || (kind == 2 && n == 21) ||
                 (kind == 4 && n == 3) || (kind == 5 && n == 7)
             ? e
             : nil;
}
static id<ApxPictureFilter> filterOf(id e) {
  return [e respondsToSelector:@selector(_apxFilter:width:height:row:matrix:bounds:)] ? e : nil;
}
static BOOL hasEffects(NSArray *list) {
  for (id e in list) {
    if (effectOf(e) || filterOf(e)) return YES;
  }
  return NO;
}
BOOL ApxCAKnowsFilters(NSArray *list) {
  for (id e in list) {
    if (!effectOf(e) && !filterOf(e)) return NO;
  }
  return YES;
}
static void applyMatrix(cairo_surface_t *s, NSArray<NSNumber *> *e) {
  int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
  int stride = cairo_image_surface_get_stride(s);
  uint8_t *data = cairo_image_surface_get_data(s);
  float m[20];
  for (int i = 0; i < 20; i++) m[i] = e[i + 1].floatValue;
  cairo_surface_flush(s);
  for (int y = 0; y < h; y++) {
    uint32_t *row = (uint32_t *)(data + (size_t)y * stride), last = 0, made = 0;
    for (int x = 0; x < w; x++) {
      uint32_t v = row[x];
      if (!v) continue;  // SwiftUI's leave alone what is clear
      if (v != last) {
        float a = v >> 24, c[4] = {(v >> 16 & 255) / a, (v >> 8 & 255) / a, (v & 255) / a, a / 255}, out[4];
        for (int i = 0; i < 4; i++) {
          const float *k = m + 5 * i;
          out[i] = fminf(1, fmaxf(0, k[0] * c[0] + k[1] * c[1] + k[2] * c[2] + k[3] * c[3] + k[4]));
        }
        last = v;
        made = (uint32_t)lroundf(out[3] * 255) << 24;
        for (int i = 0; i < 3; i++) made |= (uint32_t)lroundf(out[i] * out[3] * 255) << (16 - 8 * i);
      }
      row[x] = made;
    }
  }
  cairo_surface_mark_dirty(s);
}
// `m` takes the layer's coordinates to those of what `s` is a piece of.
static void applyFilter(cairo_surface_t *s, id<ApxPictureFilter> filter, const cairo_matrix_t *m, CGRect bounds) {
  double dx, dy;
  cairo_surface_get_device_offset(s, &dx, &dy);
  cairo_surface_flush(s);
  [filter _apxFilter:(uint32_t *)(void *)cairo_image_surface_get_data(s) width:cairo_image_surface_get_width(s) height:cairo_image_surface_get_height(s)
                 row:(size_t)cairo_image_surface_get_stride(s) matrix:(CGAffineTransform){m->xx, m->yx, m->xy, m->yy, m->x0 + dx, m->y0 + dy} bounds:bounds];
  cairo_surface_mark_dirty(s);
}
// What an opaque blur leaves within the layer: its colours without their alpha.
static void makeOpaque(cairo_surface_t *s, const cairo_matrix_t *m, CGRect bounds) {
  double dx, dy;
  cairo_surface_get_device_offset(s, &dx, &dy);
  cairo_matrix_t back = *m;
  if (cairo_matrix_invert(&back)) return;
  cairo_surface_flush(s);
  int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s), stride = cairo_image_surface_get_stride(s);
  for (int j = 0; j < h; j++) {
    uint32_t *row = (uint32_t *)(void *)(cairo_image_surface_get_data(s) + (size_t)j * stride);
    for (int i = 0; i < w; i++) {
      uint32_t v = row[i], a = v >> 24, made = 0xFF000000;
      if (a == 255) continue;
      double x = i + 0.5 - dx, y = j + 0.5 - dy;
      cairo_matrix_transform_point(&back, &x, &y);
      if (!CGRectContainsPoint(bounds, CGPointMake(x, y))) continue;
      if (a) for (int k = 0; k < 24; k += 8) made |= (uint32_t)MIN(255, ((v >> k & 255) * 255 + a / 2) / a) << k;
      row[i] = made;
    }
  }
  cairo_surface_mark_dirty(s);
}
static void applyEffects(cairo_surface_t *s, NSArray *list, double scale, const cairo_matrix_t *m, CGRect bounds) {
  if (cairo_surface_get_type(s) != CAIRO_SURFACE_TYPE_IMAGE) return;
  for (id each in list) {
    id<ApxPictureFilter> own = m ? filterOf(each) : nil;
    if (own) applyFilter(s, own, m, bounds);
    NSArray<NSNumber *> *e = effectOf(each);
    if (!e) continue;
    if (e[0].intValue != 1) { applyMatrix(s, e); continue; }
    ApxBlurColors(s, e[1].doubleValue * scale);
    if (e.count > 2 && m) makeOpaque(s, m, bounds);
  }
}
// `[3, name]`, our own form, with the names of macOS: a name alone does nothing on iOS, whose layers have no compositing filters.
// -1 for what is not one.
static int compositingOperator(id filter) {
  static NSDictionary<NSString *, NSNumber *> *ops;
  if (![filter isKindOfClass:[NSArray class]] || [filter count] != 2 || ![[filter firstObject] isEqual:@3]) return -1;
  if (!ops) {
    ops = @{
      @"multiplyBlendMode" : @(CAIRO_OPERATOR_MULTIPLY), @"screenBlendMode" : @(CAIRO_OPERATOR_SCREEN),
      @"overlayBlendMode" : @(CAIRO_OPERATOR_OVERLAY), @"darkenBlendMode" : @(CAIRO_OPERATOR_DARKEN),
      @"lightenBlendMode" : @(CAIRO_OPERATOR_LIGHTEN), @"colorDodgeBlendMode" : @(CAIRO_OPERATOR_COLOR_DODGE),
      @"colorBurnBlendMode" : @(CAIRO_OPERATOR_COLOR_BURN), @"softLightBlendMode" : @(CAIRO_OPERATOR_SOFT_LIGHT),
      @"hardLightBlendMode" : @(CAIRO_OPERATOR_HARD_LIGHT), @"differenceBlendMode" : @(CAIRO_OPERATOR_DIFFERENCE),
      @"exclusionBlendMode" : @(CAIRO_OPERATOR_EXCLUSION), @"hueBlendMode" : @(CAIRO_OPERATOR_HSL_HUE),
      @"saturationBlendMode" : @(CAIRO_OPERATOR_HSL_SATURATION), @"colorBlendMode" : @(CAIRO_OPERATOR_HSL_COLOR),
      @"luminosityBlendMode" : @(CAIRO_OPERATOR_HSL_LUMINOSITY), @"sourceAtop" : @(CAIRO_OPERATOR_ATOP),
      @"destOver" : @(CAIRO_OPERATOR_DEST_OVER), @"destOut" : @(CAIRO_OPERATOR_DEST_OUT),
      @"plusL" : @(CAIRO_OPERATOR_ADD), @"plusD" : @(CAIRO_OPERATOR_COLOR_BURN)
    };
  }
  NSNumber *op = ops[[filter lastObject]];
  return op ? op.intValue : -1;
}
BOOL ApxCAKnowsCompositing(id filter) {
  return compositingOperator(filter) >= 0;
}
// Fitted iOS system material tables (blur radius pt, chroma factor, 9-point luminance curve). Light, then dark.
typedef struct {
  double blur;
  float chroma;
  float curve[9];
} ApxMaterialSpec;

static const ApxMaterialSpec *materialSpec(int kind, int dark) {
  static const ApxMaterialSpec table[5][2] = {
      // 0: ultraThin
      {{22.5, 0.551f, {0.3449f, 0.4282f, 0.5070f, 0.5879f, 0.6665f, 0.7440f, 0.8175f, 0.8913f, 0.9621f}},
       {22.5, 0.550f, {0.1224f, 0.1840f, 0.2510f, 0.3188f, 0.3919f, 0.4648f, 0.5395f, 0.6159f, 0.6961f}}},
      // 1: thin
      {{29.5, 0.541f, {0.5549f, 0.6223f, 0.6837f, 0.7382f, 0.7846f, 0.8325f, 0.8732f, 0.9135f, 0.9593f}},
       {29.5, 0.540f, {0.1230f, 0.1689f, 0.2131f, 0.2554f, 0.2962f, 0.3372f, 0.3834f, 0.4323f, 0.4881f}}},
      // 2: regular
      {{29.5, 0.375f, {0.7726f, 0.7895f, 0.8166f, 0.8471f, 0.8782f, 0.9099f, 0.9367f, 0.9540f, 0.9619f}},
       {29.5, 0.374f, {0.1229f, 0.1734f, 0.2077f, 0.2349f, 0.2505f, 0.2663f, 0.2802f, 0.2988f, 0.3259f}}},
      // 3: thick / ultraThick
      {{45.0, 0.178f, {0.9142f, 0.9176f, 0.9287f, 0.9374f, 0.9501f, 0.9569f, 0.9650f, 0.9661f, 0.9591f}},
       {45.0, 0.180f, {0.1190f, 0.1437f, 0.1553f, 0.1620f, 0.1656f, 0.1639f, 0.1614f, 0.1538f, 0.1474f}}},
      // 4: chrome / bar
      {{22.5, 0.275f, {0.6984f, 0.7628f, 0.8267f, 0.8879f, 0.9417f, 0.9816f, 1.0018f, 1.0008f, 0.9724f}},
       {22.5, 0.500f, {0.0762f, 0.1713f, 0.2339f, 0.2727f, 0.2939f, 0.3042f, 0.3111f, 0.3203f, 0.3425f}}},
  };
  int k = kind < 0 || kind > 4 ? 2 : kind;
  return &table[k][dark ? 1 : 0];
}

static void applyMaterialRemap(cairo_surface_t *s, const ApxMaterialSpec *m) {
  int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
  int stride = cairo_image_surface_get_stride(s);
  uint8_t *data = cairo_image_surface_get_data(s);
  if (!data) return;
  float lut[257];
  for (int i = 0; i <= 256; i++) {
    float x = (float)i / 256.0f * 8.0f;
    int n = (int)x;
    if (n > 7) n = 7;
    lut[i] = 255.0f * (m->curve[n] + (x - n) * (m->curve[n + 1] - m->curve[n]));
  }
  float chroma = m->chroma;
  cairo_surface_flush(s);
  for (int y = 0; y < h; y++) {
    uint32_t *row = (uint32_t *)(void *)(data + (size_t)y * stride);
    for (int x = 0; x < w; x++) {
      uint32_t v = row[x];
      // Cairo stores premultiplied colour. Preserve coverage inside transparent groups.
      float a = (float)(v >> 24);
      if (!a) continue;
      float r = (float)(v >> 16 & 255), g = (float)(v >> 8 & 255), b = (float)(v & 255);
      float lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;
      int idx = (int)(lum * (255.0f / a) + 0.5f);
      if (idx < 0) idx = 0; else if (idx > 256) idx = 256;
      float base = lut[idx] * (a / 255.0f) - chroma * lum;
      int or_ = (int)(fminf(a, fmaxf(0.0f, base + chroma * r)) + 0.5f);
      int og_ = (int)(fminf(a, fmaxf(0.0f, base + chroma * g)) + 0.5f);
      int ob_ = (int)(fminf(a, fmaxf(0.0f, base + chroma * b)) + 0.5f);
      row[x] = (v & 0xff000000u) | ((uint32_t)or_ << 16) | ((uint32_t)og_ << 8) | (uint32_t)ob_;
    }
  }
  cairo_surface_mark_dirty(s);
}

static inline void sampleBilinear(const uint8_t *data, int w, int h, int stride, float fx, float fy, float out[3]) {
  if (fx < 0) fx = 0; else if (fx > w - 1) fx = (float)(w - 1);
  if (fy < 0) fy = 0; else if (fy > h - 1) fy = (float)(h - 1);
  int x0 = (int)fx, y0 = (int)fy;
  int x1 = x0 + 1 < w ? x0 + 1 : x0, y1 = y0 + 1 < h ? y0 + 1 : y0;
  float tx = fx - x0, ty = fy - y0;
  const uint32_t *r0 = (const uint32_t *)(const void *)(data + (size_t)y0 * stride);
  const uint32_t *r1 = (const uint32_t *)(const void *)(data + (size_t)y1 * stride);
  uint32_t p00 = r0[x0], p10 = r0[x1], p01 = r1[x0], p11 = r1[x1];
  float w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty;
  out[0] = ((p00 >> 16 & 255) * w00 + (p10 >> 16 & 255) * w10 + (p01 >> 16 & 255) * w01 + (p11 >> 16 & 255) * w11) / 255.0f;
  out[1] = ((p00 >> 8 & 255) * w00 + (p10 >> 8 & 255) * w10 + (p01 >> 8 & 255) * w01 + (p11 >> 8 & 255) * w11) / 255.0f;
  out[2] = ((p00 & 255) * w00 + (p10 & 255) * w10 + (p01 & 255) * w01 + (p11 & 255) * w11) / 255.0f;
}

// CPU Liquid Glass: bevel lens refraction + wide backdrop blur + Apple colour response + directional rim light.
static void drawGlassBackdrop(Pen *pen, CALayer *p, NSArray<NSNumber *> *glass, double alpha, cairo_surface_t *under) {
  cairo_t *cr = pen->cr;
  if (cairo_surface_get_type(under) != CAIRO_SURFACE_TYPE_IMAGE) return;
  int format = cairo_image_surface_get_format(under);
  if (format != CAIRO_FORMAT_ARGB32 && format != CAIRO_FORMAT_RGB24) return;
  double offsetX, offsetY;
  cairo_surface_get_device_offset(under, &offsetX, &offsetY);
  int style = glass[1].intValue;  // 0 = regular, 1 = clear
  int dark = glass[2].intValue;
  float tint[4] = {glass[3].floatValue, glass[4].floatValue, glass[5].floatValue, glass[6].floatValue};
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  double scale = sqrt(fabs(m.xx * m.yy - m.xy * m.yx));
  if (scale <= 0) return;
  CGRect b = p->_v.bounds;
  if (b.size.width <= 0 || b.size.height <= 0) return;
  cairo_save(cr);
  if ([p isKindOfClass:[CAShapeLayer class]] && ((CAShapeLayer *)p).path) {
    cairo_new_path(cr);
    ApxCairoAddPath(cr, ((CAShapeLayer *)p).path);
  } else {
    addOutline(cr, b, &p->_v, 0);
  }
  cairo_clip(cr);
  cairo_identity_matrix(cr);
  double x0, y0, x1, y1;
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  int ix0 = (int)floor(x0), iy0 = (int)floor(y0);
  int w = (int)(ceil(x1) - ix0), h = (int)(ceil(y1) - iy0);
  if (w <= 0 || h <= 0 || w > 4096 || h > 4096) {
    cairo_restore(cr);
    return;
  }
  cairo_surface_flush(under);
  int uw = cairo_image_surface_get_width(under), uh = cairo_image_surface_get_height(under);
  int ustride = cairo_image_surface_get_stride(under);
  const uint8_t *udata = cairo_image_surface_get_data(under);

  if (!udata || uw <= 0 || uh <= 0) {
    cairo_restore(cr);
    return;
  }

  // Build 4x-downsampled wide blur W for regular glass (sigma = 15 pt).
  cairo_surface_t *wide = NULL;
  int wk = 4, wpad = 0, ww = 0, wh = 0, wstride = 0;
  const uint8_t *wdata = NULL;
  if (style == 0) {
    double reach = 3.0 * 15.0 * scale;
    wpad = (int)ceil(fmin(reach, 240.0) / wk);
    ww = (w + wk - 1) / wk + 2 * wpad;
    wh = (h + wk - 1) / wk + 2 * wpad;
    wide = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, ww, wh);
    if (cairo_surface_status(wide) != CAIRO_STATUS_SUCCESS) {
      cairo_surface_destroy(wide);
      cairo_restore(cr);
      return;
    }
    cairo_t *wc = cairo_create(wide);
    cairo_scale(wc, 1.0 / wk, 1.0 / wk);
    cairo_set_source_surface(wc, under, wpad * wk - ix0, wpad * wk - iy0);
    cairo_pattern_set_extend(cairo_get_source(wc), CAIRO_EXTEND_PAD);
    cairo_paint(wc);
    cairo_destroy(wc);
    ApxBlurColors(wide, 15.0 * scale / wk);
    cairo_surface_flush(wide);
    wdata = cairo_image_surface_get_data(wide);
    wstride = cairo_image_surface_get_stride(wide);
  }

  cairo_matrix_t inv = m;
  BOOL hasInv = cairo_matrix_invert(&inv) == CAIRO_STATUS_SUCCESS;
  float hw = (float)(b.size.width * 0.5), hh = (float)(b.size.height * 0.5);
  float cx = (float)(b.origin.x + hw), cy = (float)(b.origin.y + hh);
  float rad = (float)fmin(fmin(hw, hh), p->_v.cornerRadius > 0 ? p->_v.cornerRadius : 0);
  float qx = fmaxf(0.0f, hw - rad), qy = fmaxf(0.0f, hh - rad);
  float bevel = fminf(14.0f, fminf(hw, hh) * 0.55f);
  float minSide = (float)fmin(b.size.width, b.size.height);
  float largeT = fminf(1.0f, fmaxf(0.0f, (minSide - 62.0f) / (160.0f - 62.0f)));
  // Fitted colour response coefficients (regular small/medium/large, light & dark).
  static const float kResp[2][11] = {
      {0.5227f, -0.0884f, -0.3692f, -0.0543f, -0.0398f, 0.1054f, 0.1375f, 0.8236f, 0.3763f, 0.1946f, -0.6184f},
      {0.1299f, -0.2971f, -0.0163f, 0.0864f, -0.3156f, 0.0300f, 0.6095f, 0.7015f, -0.4521f, -0.1819f, 0.4321f}};
  static const float kRim[3][12] = {
      {29, 32, 22, 10, 8, 7, 5.5f, 4.6f, 3.8f, 2.6f, 1.4f, 0},  // regular light
      {37, 38, 25, 11, 9, 8, 5.5f, 4.5f, 3.6f, 2.4f, 1.2f, 0},  // regular dark
      {53, 74, 50, 20, 16, 13, 9, 7, 5.5f, 3.5f, 1.8f, 0}};     // clear
  const float *rc = kResp[dark ? 1 : 0];
  const float *rimTab = kRim[style == 1 ? 2 : (dark ? 1 : 0)];

  cairo_surface_t *out = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  if (cairo_surface_status(out) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(out);
    if (wide) cairo_surface_destroy(wide);
    cairo_restore(cr);
    return;
  }
  uint8_t *odata = cairo_image_surface_get_data(out);
  int ostride = cairo_image_surface_get_stride(out);
  float strength = style == 1 ? 0.30f : 0.22f;
  float dispScale = (float)scale;

  for (int py = 0; py < h; py++) {
    uint32_t *orow = (uint32_t *)(void *)(odata + (size_t)py * ostride);
    float devY = (float)(iy0 + py) + 0.5f;
    for (int px = 0; px < w; px++) {
      float devX = (float)(ix0 + px) + 0.5f;
      double lx = devX, ly = devY;
      if (hasInv) cairo_matrix_transform_point(&inv, &lx, &ly);
      // Signed distance inward from rounded rect boundary & inward unit normal.
      float dx = (float)lx - cx, dy = (float)ly - cy;
      float ax = fabsf(dx) - qx, ay = fabsf(dy) - qy;
      float distIn = 0.0f, nx = 0.0f, ny = 0.0f;
      if (ax > 0 && ay > 0) {
        float rlen = hypotf(ax, ay);
        distIn = rad - rlen;
        if (rlen > 1e-4f) {
          nx = (dx > 0 ? -ax : ax) / rlen;
          ny = (dy > 0 ? -ay : ay) / rlen;
        }
      } else if (ax > ay) {
        distIn = rad - ax;
        nx = dx > 0 ? -1.0f : 1.0f;
      } else {
        distIn = rad - ay;
        ny = dy > 0 ? -1.0f : 1.0f;
      }
      if (distIn < 0) distIn = 0;

      // Lens refraction & subtle chromatic dispersion inside bevel.
      // Raw image indices start at the centre of pixel zero, relative to the group.
      float sx = devX + (float)offsetX - 0.5f, sy = devY + (float)offsetY - 0.5f;
      float S[3];
      if (distIn < bevel && bevel > 0.5f) {
        float u = 1.0f - distIn / bevel;
        float disp = bevel * strength * u * u * dispScale;
        float split = 0.45f * u * dispScale;
        float sr[3], sg[3], sb[3];
        sampleBilinear(udata, uw, uh, ustride, sx + nx * (disp + split), sy + ny * (disp + split), sr);
        sampleBilinear(udata, uw, uh, ustride, sx + nx * disp, sy + ny * disp, sg);
        sampleBilinear(udata, uw, uh, ustride, sx + nx * (disp - split), sy + ny * (disp - split), sb);
        S[0] = sr[0]; S[1] = sg[1]; S[2] = sb[2];
      } else {
        sampleBilinear(udata, uw, uh, ustride, sx, sy, S);
      }

      float res[3];
      if (style == 1) {
        float aLum = 0.2126f * S[0] + 0.7152f * S[1] + 0.0722f * S[2];
        for (int c = 0; c < 3; c++) res[c] = 0.1248f + 0.9561f * aLum + 1.0605f * (S[c] - aLum);
      } else {
        float W[3];
        sampleBilinear(wdata, ww, wh, wstride, (float)px / wk + wpad, (float)py / wk + wpad, W);
        float aLum = 0.2126f * S[0] + 0.7152f * S[1] + 0.0722f * S[2];
        float bLum = 0.2126f * W[0] + 0.7152f * W[1] + 0.0722f * W[2];
        float sBlend = 1.0f - 0.65f * largeT;
        for (int c = 0; c < 3; c++) {
          float sv = W[c] + fminf(0.5f, fmaxf(-0.5f, (S[c] - W[c]) * sBlend));
          float wv = W[c];
          res[c] = rc[0] + rc[1] * aLum + rc[2] * bLum + rc[3] * aLum * aLum + rc[4] * bLum * bLum +
                   rc[5] * aLum * bLum + rc[6] * sv + rc[7] * wv + rc[8] * sv * sv + rc[9] * wv * wv + rc[10] * sv * wv;
        }
      }

      // Optional tint blend.
      if (tint[3] > 0.001f) {
        // Keep the tint strengths used by UIGlassEffect when transparency is reduced.
        float ta = tint[3] * (style == 1 ? 0.40f : 0.82f);
        for (int c = 0; c < 3; c++) res[c] = res[c] * (1.0f - ta) + tint[c] * ta;
      }

      // Directional specular rim light (brightest along top/bottom bevel facing).
      float depthSteps = distIn * 2.0f;
      if (depthSteps < 11.0f) {
        int ri = (int)depthSteps;
        float rf = depthSteps - ri;
        float rim = (rimTab[ri] + (rimTab[ri + 1] - rimTab[ri]) * rf) / 255.0f;
        float facing = 0.30f + 0.70f * fabsf(ny) + (ny > 0 ? 0.15f * ny : 0.0f);
        float add = rim * facing;
        for (int c = 0; c < 3; c++) res[c] += add;
      }

      uint32_t or_ = (uint32_t)(fminf(1.0f, fmaxf(0.0f, res[0])) * 255.0f + 0.5f);
      uint32_t og_ = (uint32_t)(fminf(1.0f, fmaxf(0.0f, res[1])) * 255.0f + 0.5f);
      uint32_t ob_ = (uint32_t)(fminf(1.0f, fmaxf(0.0f, res[2])) * 255.0f + 0.5f);
      orow[px] = 0xFF000000u | (or_ << 16) | (og_ << 8) | ob_;
    }
  }
  cairo_surface_mark_dirty(out);
  cairo_set_source_surface(cr, out, ix0, iy0);
  cairo_paint_with_alpha(cr, alpha);
  cairo_surface_destroy(out);
  if (wide) cairo_surface_destroy(wide);
  cairo_restore(cr);
}

// Cairo groups share device coordinates (including the offsets of clipped
// groups). A perspective layer starts a new coordinate system on a flat image.
static cairo_surface_t *backdropImage(cairo_surface_t *target, const Backdrop *below, CGRect samples) {
  if (!below) return cairo_surface_reference(target);
  cairo_surface_t *copy;
  if (below->toParent || !below->below) {
    cairo_surface_t *base = below->toParent ? target : below->surface;
    double x, y;
    cairo_surface_get_device_offset(base, &x, &y);
    CGRect region = CGRectMake(-x, -y, cairo_image_surface_get_width(base), cairo_image_surface_get_height(base));
    if (!below->toParent) region = CGRectIntersection(region, samples);
    if (CGRectIsEmpty(region) || CGRectIsNull(region)) return cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 0, 0);
    copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, region.size.width, region.size.height);
    cairo_surface_set_device_offset(copy, -region.origin.x, -region.origin.y);
    if (below->toParent) {
      cairo_surface_t *parent = backdropImage(below->surface, below->below, CGRectInfinite);
      cairo_surface_flush(parent);
      if (cairo_surface_get_type(parent) == CAIRO_SURFACE_TYPE_IMAGE && cairo_image_surface_get_format(parent) == CAIRO_FORMAT_ARGB32)
        ApxCAPaintThrough(parent, copy, CATransform3DInvert(*below->toParent), NULL, NO);
      cairo_surface_destroy(parent);
    } else {
      cairo_t *c = cairo_create(copy);
      cairo_set_source_surface(c, base, 0, 0);
      cairo_paint(c);
      cairo_destroy(c);
    }
  } else {
    copy = backdropImage(below->surface, below->below, samples);
  }
  cairo_t *c = cairo_create(copy);
  cairo_set_source_surface(c, target, 0, 0);
  cairo_paint(c);
  cairo_destroy(c);
  return copy;
}

// What is there already, blurred or remapped as a system material / Liquid Glass, within the outline of the layer.
static void drawBackdrop(Pen *pen, CALayer *p, double alpha) {
  cairo_t *cr = pen->cr;
  cairo_surface_t *target = cairo_get_group_target(cr);
  if (cairo_surface_get_type(target) != CAIRO_SURFACE_TYPE_IMAGE) return;
  for (id each in p->_backgroundFilters) {
    NSArray<NSNumber *> *e = effectOf(each);
    if (e && e[0].intValue == 5) {
      cairo_surface_t *under;
      if (pen->below) {
        cairo_matrix_t m;
        cairo_get_matrix(cr, &m);
        double scale = sqrt(fabs(m.xx * m.yy - m.xy * m.yx)), x0, y0, x1, y1;
        // Clear glass reads the bevel. Regular glass also samples a 15 pt blur.
        double pad = ceil(fmax(5 * scale, e[1].intValue == 0 ? fmin(45 * scale, 240) : 0)) + 8;
        cairo_save(cr);
        clipTo(cr, p->_v.bounds);
        cairo_identity_matrix(cr);
        cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
        cairo_restore(cr);
        under = backdropImage(target, pen->below, CGRectIntegral(CGRectMake(x0 - pad, y0 - pad, x1 - x0 + 2 * pad, y1 - y0 + 2 * pad)));
      } else under = cairo_surface_reference(target);
      drawGlassBackdrop(pen, p, e, alpha, under);
      cairo_surface_destroy(under);
      return;
    }
  }
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  double scale = sqrt(fabs(m.xx * m.yy - m.xy * m.yx)), x0, y0, x1, y1;
  cairo_save(cr);
  if ([p isKindOfClass:[CAShapeLayer class]] && ((CAShapeLayer *)p).path) {
    cairo_new_path(cr);
    ApxCairoAddPath(cr, ((CAShapeLayer *)p).path);
  } else {
    addOutline(cr, p->_v.bounds, &p->_v, 0);
  }
  cairo_clip(cr);
  cairo_identity_matrix(cr);
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  int w = (int)(ceil(x1) - floor(x0)), h = (int)(ceil(y1) - floor(y0));
  if (w > 0 && h > 0) {
    double reach = 0;
    const ApxMaterialSpec *mat = NULL;
    for (id each in p->_backgroundFilters) {
      NSArray<NSNumber *> *e = effectOf(each);
      if (!e) continue;
      if (e[0].intValue == 1) reach += 3 * e[1].doubleValue * scale;
      else if (e[0].intValue == 4) {
        mat = materialSpec(e[1].intValue, e[2].intValue);
        reach += 3 * mat->blur * scale;
      }
    }
    int k = 4, more = (int)ceil(fmin(reach, 400) / k), sw = (w + k - 1) / k + 2 * more, sh = (h + k - 1) / k + 2 * more;
    CGRect samples = CGRectMake(floor(x0) - more * k, floor(y0) - more * k, sw * k, sh * k);
    cairo_surface_t *under = backdropImage(target, pen->below, samples);
    cairo_surface_flush(under);
    cairo_surface_t *copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, sw, sh);
    cairo_t *c = cairo_create(copy);
    cairo_scale(c, 1.0 / k, 1.0 / k);
    cairo_set_source_surface(c, under, more * k - floor(x0), more * k - floor(y0));
    cairo_pattern_set_extend(cairo_get_source(c), CAIRO_EXTEND_PAD);
    cairo_paint(c);
    cairo_destroy(c);
    cairo_surface_destroy(under);
    if (mat) {
      applyMaterialRemap(copy, mat);
      ApxBlurColors(copy, mat->blur * scale / k);
    } else {
      applyEffects(copy, p->_backgroundFilters, scale / k, NULL, CGRectZero);
    }
    cairo_translate(cr, floor(x0) - more * k, floor(y0) - more * k);
    cairo_scale(cr, k, k);
    cairo_set_source_surface(cr, copy, 0, 0);
    cairo_pattern_set_extend(cairo_get_source(cr), CAIRO_EXTEND_PAD);
    cairo_paint_with_alpha(cr, alpha);
    cairo_surface_destroy(copy);
  }
  cairo_restore(cr);
}
static void drawPlain(Pen *pen, CALayer *layer, CALayer *p, double alpha);
static void drawBody(Pen *pen, CALayer *layer, CALayer *p, double alpha) {
  if (p->_backgroundFilters && hasEffects(p->_backgroundFilters)) drawBackdrop(pen, p, alpha);
  int op = compositingOperator(p->_compositingFilter);
  if (op < 0 && !(p->_filters && hasEffects(p->_filters))) {
    drawPlain(pen, layer, p, alpha);
    return;
  }
  cairo_t *cr = pen->cr;
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  Backdrop under;
  pushGroup(pen, &under);
  drawPlain(pen, layer, p, 1);
  cairo_pattern_t *drawn = cairo_pop_group(cr);
  pen->below = under.below;
  cairo_surface_t *s;
  if (cairo_pattern_get_surface(drawn, &s) == CAIRO_STATUS_SUCCESS)
    applyEffects(s, p->_filters, sqrt(fabs(m.xx * m.yy - m.xy * m.yx)), &m, p->_v.bounds);
  if (op < 0 || ![[p->_compositingFilter lastObject] isEqual:@"plusD"] || !ApxPaintDarker(cr, drawn, alpha, NULL, 0, 0)) {
    if (op >= 0) cairo_set_operator(cr, op);
    cairo_set_source(cr, drawn);
    cairo_paint_with_alpha(cr, alpha);
  }
  cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
  cairo_pattern_destroy(drawn);
}
static void drawPlain(Pen *pen, CALayer *layer, CALayer *p, double alpha) {
  cairo_t *cr = pen->cr;
  CALayer *mask = p->_mask;
  double u;
  CATransition *t = transitionOf(pen, layer, &u);
  if (mask) {
    if (mask->_v.hidden) return;
    CGRect reach;
    if (maskReach(pen, mask, &reach)) {  // keeps the groups small
      cairo_rectangle(cr, reach.origin.x, reach.origin.y, reach.size.width, reach.size.height);
      cairo_clip(cr);
    }
    Backdrop under;
    pushGroup(pen, &under);
    if (t) drawTransition(pen, layer, p, t, u, 1);
    else drawParts(pen, layer, p, 1);
    cairo_pattern_t *body = cairo_pop_group(cr);
    pen->below = under.below;
    cairo_push_group_with_content(cr, CAIRO_CONTENT_ALPHA);
    drawLayer(pen, mask, alpha);
    cairo_pattern_t *shape = cairo_pop_group(cr);
    cairo_set_source(cr, body);
    cairo_mask(cr, shape);
    cairo_pattern_destroy(body);
    cairo_pattern_destroy(shape);
    return;
  }
  if (t) drawTransition(pen, layer, p, t, u, alpha);
  else drawTogether(pen, layer, p, alpha);
}

// ---- Perspective: the layer and what is in it are drawn flat, and that picture is mapped onto the screen ----
// What a layer covers, in its own coordinates, with sublayers and shadows that reach out of it.
static CGRect treeReach(Pen *pen, CALayer *layer, CALayer *p) {
  const ApxLayerValues *v = &p->_v;
  CGRect r = v->bounds;
  if (v->masksToBounds) return r;
  r = CGRectUnion(r, [p _apxContentReach]);
  for (CALayer *s in layer->_sublayers) {
    CALayer *q = pen->presentation ? ApxLayerForRender(s, pen->now) : s;
    if (opacityOfBody(pen, s, q) > 0) r = CGRectUnion(r, ApxLayerRectToParent(q, treeReach(pen, s, q)));
  }
  for (id each in p->_filters) {
    NSArray<NSNumber *> *e = effectOf(each);
    if (e && e[0].intValue == 1) r = CGRectInset(r, -3 * e[1].doubleValue, -3 * e[1].doubleValue);
    CGSize more = filterOf(each) ? [filterOf(each) _apxReach] : CGSizeZero;
    r = CGRectInset(r, -more.width, -more.height);
  }
  if (v->shadowOpacity > 0) {
    if (p->_shadowPath) r = CGRectUnion(r, CGPathGetBoundingBox(p->_shadowPath));
    double d = 3 * v->shadowRadius;
    r = CGRectUnion(r, CGRectInset(CGRectOffset(r, v->shadowOffset.width, v->shadowOffset.height), -d, -d));
  }
  return r;
}
// The box around the projected corners, as far as they are in front of the eye.
static CGRect projectedBox(CATransform3D m, CGRect r) {
  double x[4], y[4], w[4], near = 1e-3, x0 = INFINITY, y0 = INFINITY, x1 = -INFINITY, y1 = -INFINITY;
  for (int i = 0; i < 4; i++) {
    double u = r.origin.x + (i == 1 || i == 2) * r.size.width, v = r.origin.y + (i > 1) * r.size.height;
    x[i] = u * m.m11 + v * m.m21 + m.m41;
    y[i] = u * m.m12 + v * m.m22 + m.m42;
    w[i] = u * m.m14 + v * m.m24 + m.m44;
  }
  for (int i = 0; i < 4; i++) {
    int j = (i + 1) % 4;
    double f = (w[i] < near) != (w[j] < near) ? (near - w[i]) / (w[j] - w[i]) : 0;  // where the side goes behind it
    for (int k = 0; k < 2; k++) {
      double at = k ? f : 0, d = w[i] + (w[j] - w[i]) * at;
      if (d < near * 0.999) continue;
      double px = (x[i] + (x[j] - x[i]) * at) / d, py = (y[i] + (y[j] - y[i]) * at) / d;
      x0 = fmin(x0, px), x1 = fmax(x1, px), y0 = fmin(y0, py), y1 = fmax(y1, py);
    }
  }
  return x0 > x1 ? CGRectNull : CGRectMake(x0, y0, x1 - x0, y1 - y0);
}
void ApxCAPaintThrough(cairo_surface_t *from, cairo_surface_t *to, CATransform3D m, const double *color, BOOL add) {
  CATransform3D n = CATransform3DInvert(m);
  const uint8_t *src = cairo_image_surface_get_data(from);
  uint8_t *dst = cairo_image_surface_get_data(to);
  int sw = cairo_image_surface_get_width(from), sh = cairo_image_surface_get_height(from);
  int ss = cairo_image_surface_get_stride(from) / 4, ds = cairo_image_surface_get_stride(to);
  int w = cairo_image_surface_get_width(to), h = cairo_image_surface_get_height(to);
  CGRect box = CGRectInset(projectedBox(m, CGRectMake(0, 0, sw, sh)), -1, -1);
  if (CGRectIsNull(box) || !src || !dst) return;
  int x0 = (int)fmax(0, floor(box.origin.x)), x1 = (int)fmin(w, ceil(CGRectGetMaxX(box)));
  int y0 = (int)fmax(0, floor(box.origin.y)), y1 = (int)fmin(h, ceil(CGRectGetMaxY(box)));
  uint32_t tint[4] = {256, 256, 256, 256};  // blue, green, red, alpha, as in the pixels
  for (int c = 0; color && c < 4; c++) tint[c] = (uint32_t)lround(256 * color[3] * (c == 3 ? 1 : color[2 - c]));
  for (int j = y0; j < y1; j++) {
    uint32_t *out = (uint32_t *)(dst + (size_t)j * ds);
    for (int i = x0; i < x1; i++) {
      double x = i + 0.5, y = j + 0.5, k = x * n.m14 + y * n.m24 + n.m44;
      if (k <= 1e-9) continue;  // behind the eye
      double u = (x * n.m11 + y * n.m21 + n.m41) / k - 0.5, v = (x * n.m12 + y * n.m22 + n.m42) / k - 0.5;
      if (!(u > -1 && v > -1 && u < sw && v < sh)) continue;
      int a = (int)floor(u), b = (int)floor(v);
      uint32_t fu = (uint32_t)((u - a) * 256), fv = (uint32_t)((v - b) * 256);
      BOOL left = a >= 0, right = a + 1 < sw, top = b >= 0, bottom = b + 1 < sh;  // outside there is nothing
      const uint32_t *p = (const uint32_t *)src + (ptrdiff_t)b * ss + a;
      uint32_t p00 = left && top ? p[0] : 0, p01 = right && top ? p[1] : 0;
      uint32_t p10 = left && bottom ? p[ss] : 0, p11 = right && bottom ? p[ss + 1] : 0;
      uint32_t w00 = (256 - fu) * (256 - fv), w01 = fu * (256 - fv), w10 = (256 - fu) * fv, w11 = fu * fv;
      uint32_t part[4], pixel = 0, below = out[i];
      for (int c = 0; c < 4; c++) {
        int at = c * 8;
        uint32_t sum = (p00 >> at & 255) * w00 + (p01 >> at & 255) * w01;
        sum += (p10 >> at & 255) * w10 + (p11 >> at & 255) * w11;
        part[c] = ((sum + 32768) >> 16) * tint[c] >> 8;
      }
      if (!part[3]) continue;
      for (int c = 0; c < 4; c++) {
        uint32_t old = below >> c * 8 & 255, sum = part[c] + (add ? old : (old * (255 - part[3]) + 127) / 255);
        pixel |= MIN(sum, 255u) << c * 8;
      }
      out[i] = pixel;
    }
  }
  cairo_surface_mark_dirty(to);
}
static void drawInPerspective(Pen *pen, CALayer *layer, CALayer *p, CATransform3D m, double alpha) {
  // A negative determinant turns the outline round: the back is what is seen.
  double det = m.m11 * (m.m22 * m.m44 - m.m24 * m.m42) - m.m12 * (m.m21 * m.m44 - m.m24 * m.m41) +
               m.m14 * (m.m21 * m.m42 - m.m22 * m.m41);
  if (fabs(det) < 1e-9 || (!p->_v.doubleSided && det < 0)) return;
  CGRect r = treeReach(pen, layer, p);
  if (CGRectIsNull(r) || CGRectIsInfinite(r) || CGRectIsEmpty(r)) return;
  cairo_t *cr = pen->cr;
  cairo_matrix_t c;
  cairo_get_matrix(cr, &c);
  m = CATransform3DConcat(m, CATransform3DMakeAffineTransform((CGAffineTransform){c.xx, c.yx, c.xy, c.yy, c.x0, c.y0}));
  cairo_save(cr);
  cairo_identity_matrix(cr);
  double x0, y0, x1, y1;
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  CGRect box = CGRectIntersection(CGRectInset(projectedBox(m, r), -1, -1), CGRectMake(x0, y0, x1 - x0, y1 - y0));
  if (!CGRectIsNull(box) && !CGRectIsEmpty(box)) {
    box = CGRectIntegral(box);
    double scale = sqrt(fabs(c.xx * c.yy - c.xy * c.yx)) * 1.5;  // the near parts are larger than the layer
    scale = fmin(scale, 4096 / fmax(r.size.width, r.size.height));
    int w = (int)ceil(r.size.width * scale) + 2, h = (int)ceil(r.size.height * scale) + 2;
    cairo_surface_t *flat = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_surface_t *seen = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)box.size.width, (int)box.size.height);
    Pen inner = {cairo_create(flat), pen->now, pen->presentation, pen->inContext};
    cairo_rectangle(inner.cr, 1, 1, w - 2, h - 2);
    cairo_clip(inner.cr);
    cairo_translate(inner.cr, 1, 1);
    cairo_scale(inner.cr, scale, scale);
    cairo_translate(inner.cr, -r.origin.x, -r.origin.y);
    CATransform3D t = CATransform3DMakeTranslation(-1, -1, 0);
    t = CATransform3DConcat(t, CATransform3DMakeScale(1 / scale, 1 / scale, 1));
    t = CATransform3DConcat(t, CATransform3DMakeTranslation(r.origin.x, r.origin.y, 0));
    t = CATransform3DConcat(t, m);
    Backdrop under = {cairo_get_group_target(cr), pen->below, &t};
    inner.below = &under;
    drawBody(&inner, layer, p, 1);
    cairo_destroy(inner.cr);
    cairo_surface_flush(flat);
    t = CATransform3DConcat(t, CATransform3DMakeTranslation(-box.origin.x, -box.origin.y, 0));
    ApxCAPaintThrough(flat, seen, t, NULL, NO);
    cairo_set_source_surface(cr, seen, box.origin.x, box.origin.y);
    cairo_paint_with_alpha(cr, alpha);
    cairo_surface_destroy(flat);
    cairo_surface_destroy(seen);
  }
  cairo_restore(cr);
}

static void drawLayer(Pen *pen, CALayer *layer, double alpha) {
  CALayer *p = pen->presentation ? ApxLayerForRender(layer, pen->now) : layer;
  const ApxLayerValues *v = &p->_v;
  double opacity = opacityOfBody(pen, layer, p);
  if (opacity <= 0) return;
  alpha *= opacity;
  CATransform3D deep;
  if (ApxLayerPerspective(p, &deep)) {
    drawInPerspective(pen, layer, p, deep, alpha);
    return;
  }
  CGAffineTransform t = ApxLayerToParent(p);
  double det = t.a * t.d - t.b * t.c;
  if (fabs(det) < 1e-9 || (!v->doubleSided && det < 0)) return;
  cairo_t *cr = pen->cr;
  cairo_save(cr);
  cairo_matrix_t m;
  cairo_matrix_init(&m, t.a, t.b, t.c, t.d, t.tx, t.ty);
  cairo_transform(cr, &m);
  if (v->masksToBounds || !layer->_sublayers.count) {
    double x0, y0, x1, y1, d = v->shadowOpacity > 0 ? 3 * v->shadowRadius + fmax(fabs(v->shadowOffset.width),
                                                                                  fabs(v->shadowOffset.height)) : 0;
    cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
    CGRect b = v->bounds;
    BOOL free = !v->masksToBounds && ([p _apxHasOwnContent] || p->_shadowPath || p->_filters.count);
    if (!free &&
        (b.origin.x - d >= x1 || b.origin.y - d >= y1 || CGRectGetMaxX(b) + d <= x0 || CGRectGetMaxY(b) + d <= y0)) {
      cairo_restore(cr);
      return;
    }
  }
  drawBody(pen, layer, p, alpha);
  cairo_restore(cr);
}

void ApxCARenderRoots(cairo_t *cr, double scale) {
  Pen pen = {cr, apx_now(), YES, NO};
  cairo_save(cr);
  cairo_scale(cr, scale, scale);
  for (CALayer *root in ApxCARoots ? ApxCARoots() : nil) drawLayer(&pen, root, 1);
  cairo_restore(cr);
}
static BOOL needsBackdrop(CALayer *layer) {
  if (layer->_backgroundFilters.count) return YES;
  for (CALayer *child in layer->_sublayers) if (needsBackdrop(child)) return YES;
  return NO;
}

// An attached view's snapshot has no screen to sample. Replay just the ancestors'
// content and earlier siblings into a separate surface, in snapshot coordinates.
static void drawBehind(Pen *pen, CALayer *layer) {
  CALayer *parent = layer->_superlayer;
  if (!parent) return;
  CALayer *p = pen->presentation ? ApxLayerForRender(layer, pen->now) : layer;
  CGAffineTransform t = ApxLayerToParent(p);
  cairo_matrix_t m;
  cairo_matrix_init(&m, t.a, t.b, t.c, t.d, t.tx, t.ty);
  if (cairo_matrix_invert(&m) != CAIRO_STATUS_SUCCESS) return;
  cairo_save(pen->cr);
  cairo_transform(pen->cr, &m);
  drawBehind(pen, parent);
  CALayer *shown = pen->presentation ? ApxLayerForRender(parent, pen->now) : parent;
  if (drawBase(pen, parent, shown, 1)) {
    for (CALayer *s in ApxLayerSorted(parent)) {
      if (s == layer) break;
      drawLayer(pen, s, 1);
    }
  }
  cairo_restore(pen->cr);
}

static void drawAt(CALayer *layer, cairo_t *cr, BOOL presentation, BOOL inContext, double now, BOOL snapshot);
void ApxCARenderLayer(CALayer *layer, cairo_t *cr, BOOL presentation, BOOL snapshot) { drawAt(layer, cr, presentation, NO, apx_now(), snapshot); }
void ApxCARenderInContext(CALayer *layer, cairo_t *cr) { drawAt(layer, cr, NO, YES, apx_now(), NO); }
static void drawAt(CALayer *layer, cairo_t *cr, BOOL presentation, BOOL inContext, double now, BOOL snapshot) {
  Pen pen = {cr, now, presentation, inContext};
  CALayer *model = layer->_model ?: layer;
  Backdrop behind = {0};
  cairo_surface_t *target = cairo_get_group_target(cr);
  // Echo tiles render an isolated source. Replaying preceding siblings there
  // would draw the echo again for every tile of its own source.
  static _Thread_local BOOL replaying;
  if (snapshot && !replaying && model->_superlayer && needsBackdrop(model) && cairo_surface_get_type(target) == CAIRO_SURFACE_TYPE_IMAGE) {
    behind.surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, cairo_image_surface_get_width(target), cairo_image_surface_get_height(target));
    cairo_matrix_t m;
    cairo_get_matrix(cr, &m);
    Pen background = {cairo_create(behind.surface), now, presentation, NO};
    cairo_set_matrix(background.cr, &m);
    replaying = YES;
    drawBehind(&background, model);
    replaying = NO;
    cairo_destroy(background.cr);
    pen.below = &behind;
  }
  drawBody(&pen, model, layer->_model ? layer : presentation ? ApxLayerForRender(model, pen.now) : model, 1);
  if (behind.surface) cairo_surface_destroy(behind.surface);
}
void ApxCARenderFilmLayer(CALayer *layer, cairo_t *cr, double time) {
  ApxDrawingFilm = YES;
  drawAt(layer, cr, YES, NO, time, NO);
  ApxDrawingFilm = NO;
}
static CGImageRef pictureOf(CGRect rect, double scale, void (^draw)(cairo_t *cr, double scale)) {
  if (scale <= 0) {
    int w, h;
    ApxScreenSize(&w, &h, &scale);
  }
  int w = (int)ceil(rect.size.width * scale), h = (int)ceil(rect.size.height * scale);
  if (w <= 0 || h <= 0 || w > 16384 || h > 16384) return NULL;
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cairo_t *cr = cairo_create(s);
  cairo_scale(cr, scale, scale);
  cairo_translate(cr, -rect.origin.x, -rect.origin.y);
  draw(cr, scale);
  cairo_destroy(cr);
  cairo_surface_flush(s);
  CGImageRef image = ApxCGImageCreateWithSurface(s);
  cairo_surface_destroy(s);
  return image;
}
CGImageRef ApxCASnapshot(CALayer *layer, CGRect rect, double scale, BOOL presentation) {
  return pictureOf(rect, scale, ^(cairo_t *cr, double k) { ApxCARenderLayer(layer, cr, presentation, YES); });
}
CGImageRef ApxCAStateOf(CALayer *layer) {
  return pictureOf(layer->_v.bounds, 0, ^(cairo_t *cr, double k) {
    Pen pen = {cr, apx_now(), YES, NO};
    CALayer *p = ApxLayerForRender(layer, pen.now);
    double opacity = opacityOfBody(&pen, layer, p);
    if (opacity > 0) drawBody(&pen, layer, p, opacity);
  });
}
