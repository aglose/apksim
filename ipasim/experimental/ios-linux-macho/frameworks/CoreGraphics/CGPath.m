// CGPath: a list of elements, as CGPathApply reports them. APX_NO_ARC
#import "CGInternal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define KAPPA 0.5522847498307936

@implementation ApxCGPath
- (void)dealloc {
  free(types);
  free(points);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGPathGetTypeID(); }
- (BOOL)isEqual:(id)other {
  return other == self ||
         ([other isKindOfClass:[ApxCGPath class]] && CGPathEqualToPath((CGPathRef)self, (CGPathRef)other));
}
- (NSUInteger)hash { return count * 31 + (pointCount ? (NSUInteger)(long)points[pointCount - 1].x : 0); }
@end

CFTypeID CGPathGetTypeID(void) { return (CFTypeID)[ApxCGPath class]; }

static ApxCGPath *obj(CGPathRef p) { return (ApxCGPath *)p; }

static void add(ApxCGPath *p, int type, const CGPoint *pts) {
  int n = ApxPathPoints(type);
  if (p->count == p->cap) {
    p->cap = p->cap ? p->cap * 2 : 8;
    p->types = realloc(p->types, p->cap);
  }
  if (p->pointCount + n > p->pointCap) {
    p->pointCap = p->pointCap ? p->pointCap * 2 : 16;
    p->points = realloc(p->points, p->pointCap * sizeof(CGPoint));
  }
  if (!p->types || !p->points) abort();
  p->types[p->count++] = type;
  for (int i = 0; i < n; i++) p->points[p->pointCount++] = pts[i];
  if (type == kCGPathElementMoveToPoint) p->start = pts[0];
  p->current = n ? pts[n - 1] : p->start;
}

static CGPoint map(const CGAffineTransform *m, CGFloat x, CGFloat y) {
  return m ? CGPointApplyAffineTransform(CGPointMake(x, y), *m) : CGPointMake(x, y);
}

CGMutablePathRef CGPathCreateMutable(void) {
  ApxCGPath *p = [[ApxCGPath alloc] init];
  p->isMutable = true;
  return (CGMutablePathRef)p;
}

CGPathRef CGPathRetain(CGPathRef p) { return (CGPathRef)[obj(p) retain]; }
void CGPathRelease(CGPathRef p) { [obj(p) release]; }

static ApxCGPath *copy(CGPathRef path, const CGAffineTransform *m, bool isMutable) {
  if (!path) return nil;
  ApxCGPath *from = obj(path), *p = [[ApxCGPath alloc] init];
  p->isMutable = isMutable;
  p->count = p->cap = from->count;
  p->pointCount = p->pointCap = from->pointCount;
  if (p->count) {
    p->types = malloc(p->count);
    memcpy(p->types, from->types, p->count);
  }
  if (p->pointCount) {
    p->points = malloc(p->pointCount * sizeof(CGPoint));
    for (size_t i = 0; i < p->pointCount; i++) p->points[i] = map(m, from->points[i].x, from->points[i].y);
  }
  p->start = map(m, from->start.x, from->start.y);
  p->current = map(m, from->current.x, from->current.y);
  return p;
}

CGPathRef CGPathCreateCopy(CGPathRef p) {
  return !p || !obj(p)->isMutable ? CGPathRetain(p) : (CGPathRef)copy(p, NULL, false);
}
CGPathRef CGPathCreateCopyByTransformingPath(CGPathRef p, const CGAffineTransform *m) {
  return (CGPathRef)copy(p, m, false);
}
CGMutablePathRef CGPathCreateMutableCopy(CGPathRef p) { return (CGMutablePathRef)copy(p, NULL, true); }
CGMutablePathRef CGPathCreateMutableCopyByTransformingPath(CGPathRef p, const CGAffineTransform *m) {
  return (CGMutablePathRef)copy(p, m, true);
}

static CGPathRef frozen(CGMutablePathRef p) {
  obj(p)->isMutable = false;
  return p;
}
CGPathRef CGPathCreateWithRect(CGRect r, const CGAffineTransform *m) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGPathAddRect(p, m, r);
  return frozen(p);
}
CGPathRef CGPathCreateWithEllipseInRect(CGRect r, const CGAffineTransform *m) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGPathAddEllipseInRect(p, m, r);
  return frozen(p);
}
CGPathRef CGPathCreateWithRoundedRect(CGRect r, CGFloat w, CGFloat h, const CGAffineTransform *m) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGPathAddRoundedRect(p, m, r, w, h);
  return frozen(p);
}

bool CGPathEqualToPath(CGPathRef a, CGPathRef b) {
  if (a == b) return true;
  if (!a || !b || obj(a)->count != obj(b)->count || obj(a)->pointCount != obj(b)->pointCount) return false;
  if (memcmp(obj(a)->types, obj(b)->types, obj(a)->count)) return false;
  for (size_t i = 0; i < obj(a)->pointCount; i++)
    if (!CGPointEqualToPoint(obj(a)->points[i], obj(b)->points[i])) return false;
  return true;
}

void CGPathMoveToPoint(CGMutablePathRef p, const CGAffineTransform *m, CGFloat x, CGFloat y) {
  if (!p) return;
  CGPoint q = map(m, x, y);
  ApxCGPath *o = obj(p);
  if (o->count && o->types[o->count - 1] == kCGPathElementMoveToPoint) o->count--, o->pointCount--;
  add(o, kCGPathElementMoveToPoint, &q);
}

// Lines and curves need a point to start from; without one Core Graphics logs "no current point" and ignores them.
static bool ready(CGMutablePathRef p) { return p && obj(p)->count > 0; }

// After closing, drawing goes on from the subpath's start, as a new subpath.
static void reopen(ApxCGPath *p) {
  if (p->types[p->count - 1] == kCGPathElementCloseSubpath) {
    CGPoint s = p->start;
    add(p, kCGPathElementMoveToPoint, &s);
  }
}

void CGPathAddLineToPoint(CGMutablePathRef p, const CGAffineTransform *m, CGFloat x, CGFloat y) {
  if (!ready(p)) return;
  CGPoint q = map(m, x, y);
  reopen(obj(p));
  add(obj(p), kCGPathElementAddLineToPoint, &q);
}
void CGPathAddQuadCurveToPoint(CGMutablePathRef p, const CGAffineTransform *m, CGFloat cx, CGFloat cy, CGFloat x,
                               CGFloat y) {
  if (!ready(p)) return;
  CGPoint q[2] = {map(m, cx, cy), map(m, x, y)};
  reopen(obj(p));
  add(obj(p), kCGPathElementAddQuadCurveToPoint, q);
}
void CGPathAddCurveToPoint(CGMutablePathRef p, const CGAffineTransform *m, CGFloat ax, CGFloat ay, CGFloat bx,
                           CGFloat by, CGFloat x, CGFloat y) {
  if (!ready(p)) return;
  CGPoint q[3] = {map(m, ax, ay), map(m, bx, by), map(m, x, y)};
  reopen(obj(p));
  add(obj(p), kCGPathElementAddCurveToPoint, q);
}
void CGPathCloseSubpath(CGMutablePathRef p) {
  if (ready(p) && obj(p)->types[obj(p)->count - 1] != kCGPathElementCloseSubpath)
    add(obj(p), kCGPathElementCloseSubpath, NULL);
}

void CGPathAddRect(CGMutablePathRef p, const CGAffineTransform *m, CGRect r) {
  if (!p || CGRectIsNull(r)) return;
  CGPathMoveToPoint(p, m, r.origin.x, r.origin.y);
  CGPathAddLineToPoint(p, m, r.origin.x + r.size.width, r.origin.y);
  CGPathAddLineToPoint(p, m, r.origin.x + r.size.width, r.origin.y + r.size.height);
  CGPathAddLineToPoint(p, m, r.origin.x, r.origin.y + r.size.height);
  CGPathCloseSubpath(p);
}
void CGPathAddRects(CGMutablePathRef p, const CGAffineTransform *m, const CGRect *rects, size_t n) {
  for (size_t i = 0; rects && i < n; i++) CGPathAddRect(p, m, rects[i]);
}
void CGPathAddLines(CGMutablePathRef p, const CGAffineTransform *m, const CGPoint *pts, size_t n) {
  if (!pts || !n) return;
  CGPathMoveToPoint(p, m, pts[0].x, pts[0].y);
  for (size_t i = 1; i < n; i++) CGPathAddLineToPoint(p, m, pts[i].x, pts[i].y);
}

void CGPathAddRoundedRect(CGMutablePathRef p, const CGAffineTransform *m, CGRect r, CGFloat w, CGFloat h) {
  if (!p || CGRectIsNull(r)) return;
  r = CGRectStandardize(r);
  w = fmin(fmax(w, 0), r.size.width / 2);
  h = fmin(fmax(h, 0), r.size.height / 2);
  if (w == 0 || h == 0) {
    CGPathAddRect(p, m, r);
    return;
  }
  CGFloat x0 = r.origin.x, y0 = r.origin.y, x1 = x0 + r.size.width, y1 = y0 + r.size.height, kw = w * (1 - KAPPA),
          kh = h * (1 - KAPPA);
  CGPathMoveToPoint(p, m, x1, (y0 + y1) / 2);
  CGPathAddLineToPoint(p, m, x1, y1 - h);
  CGPathAddCurveToPoint(p, m, x1, y1 - kh, x1 - kw, y1, x1 - w, y1);
  CGPathAddLineToPoint(p, m, x0 + w, y1);
  CGPathAddCurveToPoint(p, m, x0 + kw, y1, x0, y1 - kh, x0, y1 - h);
  CGPathAddLineToPoint(p, m, x0, y0 + h);
  CGPathAddCurveToPoint(p, m, x0, y0 + kh, x0 + kw, y0, x0 + w, y0);
  CGPathAddLineToPoint(p, m, x1 - w, y0);
  CGPathAddCurveToPoint(p, m, x1 - kw, y0, x1, y0 + kh, x1, y0 + h);
  CGPathCloseSubpath(p);
}

void CGPathAddEllipseInRect(CGMutablePathRef p, const CGAffineTransform *m, CGRect r) {
  if (!p || CGRectIsNull(r)) return;
  r = CGRectStandardize(r);
  CGFloat rx = r.size.width / 2, ry = r.size.height / 2, cx = r.origin.x + rx, cy = r.origin.y + ry, kx = rx * KAPPA,
          ky = ry * KAPPA;
  CGPathMoveToPoint(p, m, cx + rx, cy);
  CGPathAddCurveToPoint(p, m, cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry);
  CGPathAddCurveToPoint(p, m, cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy);
  CGPathAddCurveToPoint(p, m, cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry);
  CGPathAddCurveToPoint(p, m, cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy);
  CGPathCloseSubpath(p);
}

void CGPathAddRelativeArc(CGMutablePathRef p, const CGAffineTransform *m, CGFloat x, CGFloat y, CGFloat radius,
                          CGFloat a, CGFloat delta) {
  if (!p || !isfinite(a) || !isfinite(delta)) return;
  CGFloat sx = x + radius * cos(a), sy = y + radius * sin(a);
  if (obj(p)->count) CGPathAddLineToPoint(p, m, sx, sy); else CGPathMoveToPoint(p, m, sx, sy);
  // More than one turn draws the same circle again.
  if (delta > 2 * M_PI) delta = 2 * M_PI + fmod(delta, 2 * M_PI);
  if (delta < -2 * M_PI) delta = -2 * M_PI + fmod(delta, 2 * M_PI);
  int n = (int)ceil(fabs(delta) / M_PI_2 - 1e-9);
  if (n < 1) return;
  CGFloat step = delta / n, k = 4.0 / 3 * tan(step / 4) * radius;
  for (int i = 0; i < n; i++, a += step) {
    CGFloat b = a + step, c0 = cos(a), s0 = sin(a), c1 = cos(b), s1 = sin(b);
    CGPathAddCurveToPoint(p, m, x + radius * c0 - k * s0, y + radius * s0 + k * c0, x + radius * c1 + k * s1,
                          y + radius * s1 - k * c1, x + radius * c1, y + radius * s1);
  }
}

void CGPathAddArc(CGMutablePathRef p, const CGAffineTransform *m, CGFloat x, CGFloat y, CGFloat radius, CGFloat a,
                  CGFloat b, bool clockwise) {
  if (!isfinite(a) || !isfinite(b)) return;
  // clockwise is as seen with y up: angles going down.
  CGFloat delta = b - a;
  if (clockwise && delta > 0) delta = fmod(delta, 2 * M_PI) - 2 * M_PI;
  if (!clockwise && delta < 0) delta = fmod(delta, 2 * M_PI) + 2 * M_PI;
  if (fabs(delta) > 2 * M_PI) delta = delta < 0 ? -2 * M_PI : 2 * M_PI;
  CGPathAddRelativeArc(p, m, x, y, radius, a, delta);
}

void CGPathAddArcToPoint(CGMutablePathRef p, const CGAffineTransform *m, CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2,
                         CGFloat radius) {
  if (!ready(p)) return;
  CGPoint s = obj(p)->current;
  if (m) s = CGPointApplyAffineTransform(s, CGAffineTransformInvert(*m));
  CGFloat ax = s.x - x1, ay = s.y - y1, bx = x2 - x1, by = y2 - y1, la = hypot(ax, ay), lb = hypot(bx, by);
  CGFloat cross = ax * by - ay * bx;
  if (la == 0 || lb == 0 || radius <= 0 || fabs(cross) < 1e-9 * la * lb) {
    CGPathAddLineToPoint(p, m, x1, y1);
    return;
  }
  ax /= la, ay /= la, bx /= lb, by /= lb;
  CGFloat angle = acos(fmax(-1, fmin(1, ax * bx + ay * by))), t = radius / tan(angle / 2);
  CGPoint from = {x1 + ax * t, y1 + ay * t}, to = {x1 + bx * t, y1 + by * t};
  CGFloat side = cross > 0 ? 1 : -1;  // the centre is on the inside of the corner
  CGPoint c = {from.x - ay * radius * side, from.y + ax * radius * side};
  CGFloat a = atan2(from.y - c.y, from.x - c.x), b = atan2(to.y - c.y, to.x - c.x), d = b - a;
  while (d > M_PI) d -= 2 * M_PI;
  while (d < -M_PI) d += 2 * M_PI;
  CGPathAddRelativeArc(p, m, c.x, c.y, radius, a, d);
}

void CGPathAddPath(CGMutablePathRef p, const CGAffineTransform *m, CGPathRef other) {
  if (!p || !other) return;
  ApxCGPath *from = obj(other), *to = obj(p);
  if (from == to) {
    CGPathRef twin = (CGPathRef)copy(other, NULL, false);
    CGPathAddPath(p, m, twin);
    CGPathRelease(twin);
    return;
  }
  const CGPoint *q = from->points;
  for (size_t i = 0; i < from->count; i++) {
    CGPoint t[3];
    int n = ApxPathPoints(from->types[i]);
    for (int k = 0; k < n; k++) t[k] = map(m, q[k].x, q[k].y);
    add(to, from->types[i], t);
    q += n;
  }
}

bool CGPathIsEmpty(CGPathRef p) { return !p || obj(p)->count == 0; }
CGPoint CGPathGetCurrentPoint(CGPathRef p) { return CGPathIsEmpty(p) ? CGPointZero : obj(p)->current; }

bool CGPathIsRect(CGPathRef path, CGRect *rect) {
  if (!path) return false;
  ApxCGPath *p = obj(path);
  if ((p->count != 5 && p->count != 4) || p->types[0] != kCGPathElementMoveToPoint) return false;
  for (int i = 1; i < 4; i++)
    if (p->types[i] != kCGPathElementAddLineToPoint) return false;
  if (p->count == 5 && p->types[4] == kCGPathElementAddLineToPoint && !CGPointEqualToPoint(p->points[4], p->points[0]))
    return false;
  if (p->count == 5 && p->types[4] > kCGPathElementAddLineToPoint && p->types[4] != kCGPathElementCloseSubpath)
    return false;
  const CGPoint *q = p->points;
  bool a = q[0].y == q[1].y && q[1].x == q[2].x && q[2].y == q[3].y && q[3].x == q[0].x;
  bool b = q[0].x == q[1].x && q[1].y == q[2].y && q[2].x == q[3].x && q[3].y == q[0].y;
  if (!a && !b) return false;
  if (rect) *rect = CGRectStandardize(CGRectMake(q[0].x, q[0].y, q[2].x - q[0].x, q[2].y - q[0].y));
  return true;
}

typedef struct { CGFloat x0, y0, x1, y1; } Box;
static void grow(Box *b, CGFloat x, CGFloat y) {
  b->x0 = fmin(b->x0, x), b->y0 = fmin(b->y0, y), b->x1 = fmax(b->x1, x), b->y1 = fmax(b->y1, y);
}
static CGRect boxed(Box b) { return b.x1 < b.x0 ? CGRectNull : CGRectMake(b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0); }

CGRect CGPathGetBoundingBox(CGPathRef p) {
  Box b = {HUGE_VAL, HUGE_VAL, -HUGE_VAL, -HUGE_VAL};
  for (size_t i = 0; p && i < obj(p)->pointCount; i++) grow(&b, obj(p)->points[i].x, obj(p)->points[i].y);
  return boxed(b);
}

static CGFloat cubic(CGFloat a, CGFloat b, CGFloat c, CGFloat d, CGFloat t) {
  CGFloat u = 1 - t;
  return u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;
}

static void raise(const CGPoint q[2], CGPoint from, CGPoint out[3]) {  // quadratic to cubic
  out[0] = CGPointMake(from.x + 2.0 / 3 * (q[0].x - from.x), from.y + 2.0 / 3 * (q[0].y - from.y));
  out[1] = CGPointMake(q[1].x + 2.0 / 3 * (q[0].x - q[1].x), q[1].y + 2.0 / 3 * (q[0].y - q[1].y));
  out[2] = q[1];
}

CGRect CGPathGetPathBoundingBox(CGPathRef path) {
  Box b = {HUGE_VAL, HUGE_VAL, -HUGE_VAL, -HUGE_VAL};
  if (!path) return CGRectNull;
  ApxCGPath *p = obj(path);
  const CGPoint *q = p->points;
  CGPoint from = {0, 0};
  for (size_t i = 0; i < p->count; i++) {
    int type = p->types[i], n = ApxPathPoints(type);
    if (n >= 2) {
      CGPoint c[3];
      if (n == 2) raise(q, from, c); else memcpy(c, q, sizeof c);
      for (int axis = 0; axis < 2; axis++) {
        CGFloat p0 = axis ? from.y : from.x, p1 = axis ? c[0].y : c[0].x, p2 = axis ? c[1].y : c[1].x,
                p3 = axis ? c[2].y : c[2].x;
        CGFloat A = -p0 + 3 * p1 - 3 * p2 + p3, B = 2 * (p0 - 2 * p1 + p2), C = p1 - p0, roots[2];
        int k = 0;
        if (fabs(A) < 1e-12) {
          if (fabs(B) > 1e-12) roots[k++] = -C / B;
        } else {
          CGFloat disc = B * B - 4 * A * C;
          if (disc >= 0) roots[k++] = (-B + sqrt(disc)) / (2 * A), roots[k++] = (-B - sqrt(disc)) / (2 * A);
        }
        while (k--)
          if (roots[k] > 0 && roots[k] < 1)
            grow(&b, cubic(from.x, c[0].x, c[1].x, c[2].x, roots[k]), cubic(from.y, c[0].y, c[1].y, c[2].y, roots[k]));
      }
    }
    if (n) from = q[n - 1], grow(&b, from.x, from.y);
    q += n;
  }
  return boxed(b);
}

void CGPathApply(CGPathRef path, void *info, CGPathApplierFunction f) {
  if (!path || !f) return;
  ApxCGPath *p = obj(path);
  CGPoint *q = p->points;
  for (size_t i = 0; i < p->count; i++) {
    CGPathElement e = {p->types[i], q};
    f(info, &e);
    q += ApxPathPoints(p->types[i]);
  }
}
static void call_block(void *info, const CGPathElement *e) { ((CGPathApplyBlock)info)(e); }
void CGPathApplyWithBlock(CGPathRef path, CGPathApplyBlock block) { CGPathApply(path, (void *)block, call_block); }

// ---- Flattened paths: polylines, for hit testing, stroking and dashing ----

typedef struct { CGPoint *p; size_t n, cap; bool closed; } Line;
typedef struct { Line *lines; size_t n, cap; } Lines;

static void put(Line *l, CGPoint q) {
  if (l->n && CGPointEqualToPoint(l->p[l->n - 1], q)) return;
  if (l->n == l->cap) l->p = realloc(l->p, (l->cap = l->cap ? l->cap * 2 : 16) * sizeof *l->p);
  l->p[l->n++] = q;
}
static Line *begin(Lines *all, CGPoint q) {
  if (all->n == all->cap) all->lines = realloc(all->lines, (all->cap = all->cap ? all->cap * 2 : 4) * sizeof(Line));
  Line *l = &all->lines[all->n++];
  *l = (Line){0};
  put(l, q);
  return l;
}
static void free_lines(Lines *all) {
  for (size_t i = 0; i < all->n; i++) free(all->lines[i].p);
  free(all->lines);
}

static Lines flatten(ApxCGPath *p) {
  Lines all = {0};
  Line *l = NULL;
  const CGPoint *q = p->points;
  CGPoint from = {0, 0}, start = {0, 0};
  for (size_t i = 0; i < p->count; i++) {
    int type = p->types[i], n = ApxPathPoints(type);
    if (type == kCGPathElementMoveToPoint) {
      start = q[0];
      l = begin(&all, start);
    } else if (type == kCGPathElementCloseSubpath) {
      if (l) l->closed = true;
      from = start;
      l = NULL;
      continue;
    } else {
      if (!l) l = begin(&all, from);
      if (n == 1) {
        put(l, q[0]);
      } else {
        CGPoint c[3];
        if (n == 2) raise(q, from, c); else memcpy(c, q, sizeof c);
        CGFloat span = hypot(c[0].x - from.x, c[0].y - from.y) + hypot(c[1].x - c[0].x, c[1].y - c[0].y) +
                       hypot(c[2].x - c[1].x, c[2].y - c[1].y);
        int steps = (int)fmin(200, fmax(8, 3 * sqrt(span)));
        for (int k = 1; k < steps; k++) {
          CGFloat t = (CGFloat)k / steps;
          put(l, CGPointMake(cubic(from.x, c[0].x, c[1].x, c[2].x, t), cubic(from.y, c[0].y, c[1].y, c[2].y, t)));
        }
        put(l, c[2]);
      }
    }
    from = q[n - 1];
    q += n;
  }
  return all;
}

bool CGPathContainsPoint(CGPathRef path, const CGAffineTransform *m, CGPoint pt, bool eo) {
  if (CGPathIsEmpty(path)) return false;
  // m applies to the path; moving the point back is the same question.
  if (m) {
    CGFloat det = m->a * m->d - m->b * m->c;
    if (det == 0) return false;
    pt = CGPointApplyAffineTransform(pt, CGAffineTransformInvert(*m));
  }
  if (!CGRectContainsPoint(CGRectInset(CGPathGetBoundingBox(path), -1e-6, -1e-6), pt)) return false;
  Lines all = flatten(obj(path));
  int winding = 0, crossings = 0;
  for (size_t i = 0; i < all.n; i++) {
    Line *l = &all.lines[i];
    for (size_t k = 0; k < l->n && l->n > 1; k++) {
      CGPoint a = l->p[k], b = l->p[(k + 1) % l->n];
      if ((a.y <= pt.y) == (b.y <= pt.y)) continue;
      if (a.x + (pt.y - a.y) / (b.y - a.y) * (b.x - a.x) <= pt.x) continue;
      crossings++;
      winding += b.y > a.y ? 1 : -1;
    }
  }
  free_lines(&all);
  return eo ? crossings & 1 : winding != 0;
}

// The outline is a union of pieces (one quadrilateral per segment, one shape per join and cap), all wound the same way,
// so filling it with the winding rule, clipping to it and hit testing are right. Its element list is not Apple's.
static void piece(CGMutablePathRef out, const CGAffineTransform *m, CGPoint *p, int n) {
  CGFloat area = 0;
  for (int i = 0; i < n; i++) area += p[i].x * p[(i + 1) % n].y - p[(i + 1) % n].x * p[i].y;
  if (area == 0) return;
  if (area < 0)
    for (int i = 0; i < n / 2; i++) {
      CGPoint t = p[i];
      p[i] = p[n - 1 - i];
      p[n - 1 - i] = t;
    }
  CGPathAddLines(out, m, p, n);
  CGPathCloseSubpath(out);
}

static void stroke_line(CGMutablePathRef out, const CGAffineTransform *m, const Line *l, CGFloat r, CGLineCap cap,
                        CGLineJoin join, CGFloat miter) {
  size_t n = l->n, segments = l->closed && n > 1 ? n : n - 1;
  if (n == 1) {
    CGPoint c = l->p[0];
    if (cap == kCGLineCapRound) CGPathAddEllipseInRect(out, m, CGRectMake(c.x - r, c.y - r, 2 * r, 2 * r));
    if (cap == kCGLineCapSquare) CGPathAddRect(out, m, CGRectMake(c.x - r, c.y - r, 2 * r, 2 * r));
    return;
  }
  for (size_t i = 0; i < segments; i++) {
    CGPoint a = l->p[i], b = l->p[(i + 1) % n];
    CGFloat len = hypot(b.x - a.x, b.y - a.y);
    if (len == 0) continue;
    CGFloat dx = (b.x - a.x) / len, dy = (b.y - a.y) / len;
    bool first = !l->closed && i == 0, last = !l->closed && i == segments - 1;
    CGPoint a1 = a, b1 = b;
    if (cap == kCGLineCapSquare) {
      if (first) a1 = CGPointMake(a.x - dx * r, a.y - dy * r);
      if (last) b1 = CGPointMake(b.x + dx * r, b.y + dy * r);
    }
    CGPoint quad[4] = {{a1.x - dy * r, a1.y + dx * r},
                       {b1.x - dy * r, b1.y + dx * r},
                       {b1.x + dy * r, b1.y - dx * r},
                       {a1.x + dy * r, a1.y - dx * r}};
    piece(out, m, quad, 4);
    if (cap == kCGLineCapRound && first) CGPathAddEllipseInRect(out, m, CGRectMake(a.x - r, a.y - r, 2 * r, 2 * r));
    if (cap == kCGLineCapRound && last) CGPathAddEllipseInRect(out, m, CGRectMake(b.x - r, b.y - r, 2 * r, 2 * r));
    if (last) break;
    CGPoint c = l->p[(i + 2) % n];
    CGFloat len2 = hypot(c.x - b.x, c.y - b.y);
    if (len2 == 0) continue;
    CGFloat ex = (c.x - b.x) / len2, ey = (c.y - b.y) / len2, turn = dx * ey - dy * ex, dot = dx * ex + dy * ey;
    if (fabs(turn) < 1e-6 && dot > 0) continue;
    if (join == kCGLineJoinRound) {
      CGPathAddEllipseInRect(out, m, CGRectMake(b.x - r, b.y - r, 2 * r, 2 * r));
      continue;
    }
    CGFloat s = turn > 0 ? -r : r;  // the outer side
    CGPoint o1 = {b.x - dy * s, b.y + dx * s}, o2 = {b.x - ey * s, b.y + ex * s};
    CGFloat half = sqrt(fmax(0, (1 + dot) / 2));  // cos of half the turn: miter length over width = 1 / half
    if (join == kCGLineJoinMiter && half > 1e-6 && 1 / half <= miter) {
      CGFloat mx = (o1.x + o2.x) / 2 - b.x, my = (o1.y + o2.y) / 2 - b.y, ml = hypot(mx, my), want = r / half;
      CGPoint corner[4] = {b, o1, {b.x + mx / ml * want, b.y + my / ml * want}, o2};
      piece(out, m, corner, 4);
    } else {
      CGPoint corner[3] = {b, o1, o2};
      piece(out, m, corner, 3);
    }
  }
}

CGPathRef CGPathCreateCopyByStrokingPath(CGPathRef path, const CGAffineTransform *m, CGFloat width, CGLineCap cap,
                                         CGLineJoin join, CGFloat miter) {
  if (!path) return NULL;
  CGMutablePathRef out = CGPathCreateMutable();
  Lines all = flatten(obj(path));
  for (size_t i = 0; i < all.n; i++) stroke_line(out, m, &all.lines[i], width / 2, cap, join, miter);
  free_lines(&all);
  return frozen(out);
}

CGPathRef CGPathCreateCopyByDashingPath(CGPathRef path, const CGAffineTransform *m, CGFloat phase,
                                        const CGFloat *lengths, size_t count) {
  if (!path) return NULL;
  CGFloat total = 0;
  for (size_t i = 0; i < count; i++) total += fabs(lengths[i]);
  if (!count || total <= 0) return CGPathCreateCopyByTransformingPath(path, m);
  CGMutablePathRef out = CGPathCreateMutable();
  Lines all = flatten(obj(path));
  for (size_t i = 0; i < all.n; i++) {
    Line *l = &all.lines[i];
    size_t k = 0;
    CGFloat left = fmod(phase, total * (count & 1 ? 2 : 1));
    if (left < 0) left += total * (count & 1 ? 2 : 1);
    while (left >= fabs(lengths[k % count])) left -= fabs(lengths[k++ % count]);
    left = fabs(lengths[k % count]) - left;
    if (!(k & 1)) CGPathMoveToPoint(out, m, l->p[0].x, l->p[0].y);
    size_t segments = l->closed ? l->n : l->n - 1;
    for (size_t s = 0; s < segments; s++) {
      CGPoint a = l->p[s], b = l->p[(s + 1) % l->n];
      CGFloat len = hypot(b.x - a.x, b.y - a.y), at = 0;
      while (len - at > left) {
        at += left;
        CGPoint q = {a.x + (b.x - a.x) * at / len, a.y + (b.y - a.y) * at / len};
        if (k & 1) CGPathMoveToPoint(out, m, q.x, q.y); else CGPathAddLineToPoint(out, m, q.x, q.y);
        left = fmax(fabs(lengths[++k % count]), 1e-6);
      }
      left -= len - at;
      if (!(k & 1)) CGPathAddLineToPoint(out, m, b.x, b.y);
    }
  }
  free_lines(&all);
  return frozen(out);
}

// ---- Sets ----

// The edges of both, cut where they meet, and of those the ones that have what is wanted on one side only. The curves come out as the
// lines they are drawn with (Apple keeps them as curves).
typedef struct { CGPoint a, b; int own; } Edge;
typedef struct { int from, to; bool used; } Side;
typedef struct { Edge *edges; size_t n; } Edges;
typedef enum { kUnion, kIntersection, kDifference, kEither } SetKind;

static Edges edges_of(CGPathRef a, CGPathRef b, bool closed) {
  Edges e = {0};
  for (int own = 0; own < 2; own++) {
    CGPathRef p = own ? b : a;
    if (!p) continue;
    Lines all = flatten(obj(p));
    for (size_t i = 0; i < all.n; i++) {
      Line *l = &all.lines[i];
      e.edges = realloc(e.edges, (e.n + l->n + 1) * sizeof *e.edges);
      size_t sides = l->n < 2 ? 0 : closed || l->closed || own ? l->n : l->n - 1;
      for (size_t k = 0; k < sides; k++) {
        CGPoint x = l->p[k], y = l->p[(k + 1) % l->n];
        if (!CGPointEqualToPoint(x, y)) e.edges[e.n++] = (Edge){x, y, own};
      }
    }
    free_lines(&all);
  }
  return e;
}
static bool in_edges(Edges e, int own, CGPoint q, bool eo) {
  int winding = 0, crossings = 0;
  for (size_t i = 0; i < e.n; i++) {
    if (e.edges[i].own != own) continue;
    CGPoint a = e.edges[i].a, b = e.edges[i].b;
    if ((a.y <= q.y) == (b.y <= q.y)) continue;
    if (a.x + (q.y - a.y) / (b.y - a.y) * (b.x - a.x) > q.x) crossings++, winding += b.y > a.y ? 1 : -1;
  }
  return eo ? crossings & 1 : winding != 0;
}
static double extent(Edges e) {
  double most = 1e-3;
  for (size_t i = 0; i < e.n; i++)
    most = fmax(most, fmax(fmax(fabs(e.edges[i].a.x), fabs(e.edges[i].a.y)), fmax(fabs(e.edges[i].b.x), fabs(e.edges[i].b.y))));
  return most;
}
static bool near(CGPoint a, CGPoint b, double slack) { return fabs(a.x - b.x) <= slack && fabs(a.y - b.y) <= slack; }
static bool on(CGPoint q, Edge e, double slack) {
  double dx = e.b.x - e.a.x, dy = e.b.y - e.a.y, len = hypot(dx, dy), t = ((q.x - e.a.x) * dx + (q.y - e.a.y) * dy) / len;
  return t > slack && t < len - slack && fabs((q.x - e.a.x) * dy - (q.y - e.a.y) * dx) / len <= slack;
}
/// The points at which others cut an edge, in its direction, with its ends.
static CGPoint *cuts(Edges all, size_t i, double slack, size_t *count) {
  Edge e = all.edges[i];
  size_t n = 1, cap = 8;
  CGPoint *p = malloc(cap * sizeof *p);
  p[0] = e.a;
  double dx = e.b.x - e.a.x, dy = e.b.y - e.a.y;
  Box box = {fmin(e.a.x, e.b.x) - slack, fmin(e.a.y, e.b.y) - slack, fmax(e.a.x, e.b.x) + slack, fmax(e.a.y, e.b.y) + slack};
  for (size_t j = 0; j < all.n; j++) {
    Edge o = all.edges[j];
    if (j == i || fmax(o.a.x, o.b.x) < box.x0 || fmin(o.a.x, o.b.x) > box.x1 || fmax(o.a.y, o.b.y) < box.y0 ||
        fmin(o.a.y, o.b.y) > box.y1)
      continue;
    CGPoint found[3];
    int k = 0;
    if (on(o.a, e, slack)) found[k++] = o.a;
    if (on(o.b, e, slack)) found[k++] = o.b;
    // In the order of the two, so that both get the same point.
    Edge s = i < j ? e : o, r = i < j ? o : e;
    double sx = s.b.x - s.a.x, sy = s.b.y - s.a.y, rx = r.b.x - r.a.x, ry = r.b.y - r.a.y, det = sx * ry - sy * rx;
    if (!k && fabs(det) > 1e-12 * hypot(sx, sy) * hypot(rx, ry)) {
      double t = ((r.a.x - s.a.x) * ry - (r.a.y - s.a.y) * rx) / det, u = ((r.a.x - s.a.x) * sy - (r.a.y - s.a.y) * sx) / det;
      CGPoint q = {s.a.x + t * sx, s.a.y + t * sy};
      if (t > 0 && t < 1 && u > 0 && u < 1 && !on(e.a, o, slack) && !on(e.b, o, slack)) found[k++] = q;
    }
    if (n + 4 > cap) p = realloc(p, (cap *= 2) * sizeof *p);
    while (k) p[n++] = found[--k];
  }
#define along(q) (((q).x - e.a.x) * dx + ((q).y - e.a.y) * dy)
  for (size_t x = 2; x < n; x++)
    for (size_t y = x; y > 1 && along(p[y]) < along(p[y - 1]); y--) {
      CGPoint t = p[y];
      p[y] = p[y - 1], p[y - 1] = t;
    }
#undef along
  p[n++] = e.b;
  *count = n;
  return p;
}

static CGPathRef combined(CGPathRef a, CGPathRef b, bool eo, SetKind kind) {
  Edges all = edges_of(a, b, true);
  double most = extent(all), slack = most * 1e-9, aside = most * 1e-7;
  CGPoint *corners = NULL;
  Side *sides = NULL;
  size_t nc = 0, ns = 0, capc = 0, caps = 0;
  for (size_t i = 0; i < all.n; i++) {
    size_t n;
    CGPoint *p = cuts(all, i, slack, &n);
    int was = -1;
    for (size_t k = 0; k < n; k++) {
      int c = -1;
      for (size_t x = nc; x-- > 0 && c < 0;)
        if (near(corners[x], p[k], slack * 4)) c = (int)x;
      if (c < 0) {
        if (nc == capc) corners = realloc(corners, (capc = capc ? capc * 2 : 64) * sizeof *corners);
        corners[c = (int)nc++] = p[k];
      }
      int from = was;
      was = c;
      if (from < 0 || from == c) continue;
      bool there = false;
      for (size_t x = 0; x < ns && !there; x++)
        there = (sides[x].from == from && sides[x].to == c) || (sides[x].from == c && sides[x].to == from);
      if (there) continue;
      if (ns == caps) sides = realloc(sides, (caps = caps ? caps * 2 : 64) * sizeof *sides);
      sides[ns++] = (Side){from, c, false};
    }
    free(p);
  }
  size_t kept = 0;
  for (size_t i = 0; i < ns; i++) {
    CGPoint u = corners[sides[i].from], v = corners[sides[i].to];
    double len = hypot(v.x - u.x, v.y - u.y), nx = -(v.y - u.y) / len * aside, ny = (v.x - u.x) / len * aside;
    bool want[2];
    for (int s = 0; s < 2; s++) {
      CGPoint q = {(u.x + v.x) / 2 + (s ? -nx : nx), (u.y + v.y) / 2 + (s ? -ny : ny)};
      bool x = in_edges(all, 0, q, eo), y = in_edges(all, 1, q, eo);
      want[s] = kind == kUnion ? x || y : kind == kIntersection ? x && y : kind == kDifference ? x && !y : x != y;
    }
    if (want[0] == want[1]) continue;
    sides[kept++] = want[0] ? sides[i] : (Side){sides[i].to, sides[i].from, false};
  }
  CGMutablePathRef out = CGPathCreateMutable();
  for (size_t i = 0; i < kept; i++) {
    if (sides[i].used) continue;
    Line l = {0};
    for (int at = sides[i].from, start = at;;) {
      size_t k = 0;
      while (k < kept && (sides[k].used || sides[k].from != at)) k++;
      if (k == kept) break;
      sides[k].used = true;
      // What was only a cut is not a corner of the result.
      size_t n = l.n;
      CGPoint q = corners[sides[k].to];
      if (n > 1 && on(l.p[n - 1], (Edge){l.p[n - 2], q, 0}, slack)) l.p[n - 1] = q;
      else { if (!n) put(&l, corners[at]); put(&l, q); }
      if ((at = sides[k].to) == start) break;
    }
    if (l.n > 2) {
      if (near(l.p[0], l.p[l.n - 1], slack * 4)) l.n--;
      size_t first = l.n > 3 && on(l.p[0], (Edge){l.p[l.n - 1], l.p[1], 0}, slack) ? 1 : 0;
      for (size_t k = first; k < l.n; k++)
        if (k == first) CGPathMoveToPoint(out, NULL, l.p[k].x, l.p[k].y); else CGPathAddLineToPoint(out, NULL, l.p[k].x, l.p[k].y);
      CGPathCloseSubpath(out);
    }
    free(l.p);
  }
  free(corners), free(sides), free(all.edges);
  return frozen(out);
}
/// Of the lines of the first what is inside the other, or outside.
static CGPathRef lines_cut(CGPathRef a, CGPathRef b, bool eo, bool inside) {
  Edges all = edges_of(a, b, false);
  double slack = extent(all) * 1e-9;
  CGMutablePathRef out = CGPathCreateMutable();
  for (size_t i = 0; i < all.n; i++) {
    if (all.edges[i].own) continue;
    size_t n;
    CGPoint *p = cuts(all, i, slack, &n);
    for (size_t k = 1; k < n; k++) {
      if (near(p[k], p[k - 1], slack) || in_edges(all, 1, (CGPoint){(p[k].x + p[k - 1].x) / 2, (p[k].y + p[k - 1].y) / 2}, eo) != inside) continue;
      if (CGPathIsEmpty(out) || !near(CGPathGetCurrentPoint(out), p[k - 1], slack)) CGPathMoveToPoint(out, NULL, p[k - 1].x, p[k - 1].y);
      CGPathAddLineToPoint(out, NULL, p[k].x, p[k].y);
    }
    free(p);
  }
  free(all.edges);
  return frozen(out);
}
CGPathRef CGPathCreateCopyByNormalizing(CGPathRef p, bool eo) { return combined(p, NULL, eo, kUnion); }
CGPathRef CGPathCreateCopyByUnioningPath(CGPathRef p, CGPathRef mask, bool eo) { return combined(p, mask, eo, kUnion); }
CGPathRef CGPathCreateCopyByIntersectingPath(CGPathRef p, CGPathRef mask, bool eo) { return combined(p, mask, eo, kIntersection); }
CGPathRef CGPathCreateCopyBySubtractingPath(CGPathRef p, CGPathRef mask, bool eo) { return combined(p, mask, eo, kDifference); }
CGPathRef CGPathCreateCopyBySymmetricDifferenceOfPath(CGPathRef p, CGPathRef mask, bool eo) { return combined(p, mask, eo, kEither); }
CGPathRef CGPathCreateCopyOfLineBySubtractingPath(CGPathRef p, CGPathRef mask, bool eo) { return lines_cut(p, mask, eo, false); }
CGPathRef CGPathCreateCopyOfLineByIntersectingPath(CGPathRef p, CGPathRef mask, bool eo) { return lines_cut(p, mask, eo, true); }
bool CGPathIntersectsPath(CGPathRef a, CGPathRef b, bool eo) {
  if (!CGRectIntersectsRect(CGPathGetPathBoundingBox(a), CGPathGetPathBoundingBox(b))) return false;
  CGPathRef both = combined(a, b, eo, kIntersection);
  bool is = !CGPathIsEmpty(both);
  CGPathRelease(both);
  return is;
}

// ---- cairo ----

void ApxCairoAddPath(cairo_t *cr, CGPathRef path) {
  if (!path) return;
  ApxCGPath *p = obj(path);
  const CGPoint *q = p->points;
  CGPoint from = {0, 0}, start = {0, 0};
  for (size_t i = 0; i < p->count; i++) {
    int n = ApxPathPoints(p->types[i]);
    CGPoint c[3];
    switch (p->types[i]) {
      case kCGPathElementMoveToPoint:
        cairo_move_to(cr, q[0].x, q[0].y);
        start = q[0];
        break;
      case kCGPathElementAddLineToPoint: cairo_line_to(cr, q[0].x, q[0].y); break;
      case kCGPathElementAddQuadCurveToPoint:
        raise(q, from, c);
        cairo_curve_to(cr, c[0].x, c[0].y, c[1].x, c[1].y, c[2].x, c[2].y);
        break;
      case kCGPathElementAddCurveToPoint: cairo_curve_to(cr, q[0].x, q[0].y, q[1].x, q[1].y, q[2].x, q[2].y); break;
      case kCGPathElementCloseSubpath:
        cairo_close_path(cr);
        from = start;
        continue;
    }
    from = q[n - 1];
    q += n;
  }
}

void ApxCairoAddRoundedRect(cairo_t *cr, CGRect r, CGFloat radius) {
  r = CGRectStandardize(r);
  radius = fmin(fmax(radius, 0), fmin(r.size.width, r.size.height) / 2);
  CGFloat x0 = r.origin.x, y0 = r.origin.y, x1 = x0 + r.size.width, y1 = y0 + r.size.height;
  if (radius == 0) {
    cairo_rectangle(cr, x0, y0, r.size.width, r.size.height);
    return;
  }
  cairo_new_sub_path(cr);
  cairo_arc(cr, x1 - radius, y0 + radius, radius, -M_PI_2, 0);
  cairo_arc(cr, x1 - radius, y1 - radius, radius, 0, M_PI_2);
  cairo_arc(cr, x0 + radius, y1 - radius, radius, M_PI_2, M_PI);
  cairo_arc(cr, x0 + radius, y0 + radius, radius, M_PI, 3 * M_PI_2);
  cairo_close_path(cr);
}
