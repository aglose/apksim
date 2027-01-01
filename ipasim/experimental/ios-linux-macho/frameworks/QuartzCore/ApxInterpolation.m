// Arithmetic on the values that animations take: numbers, CG structs, transforms, colours, paths and arrays of them.
#import "QuartzCore_Private.h"
#import <UIKit/UIGeometry.h>
#include <math.h>
#include <string.h>

typedef enum { VNone, VNumber, VPoint, VSize, VRect, VTransform, VAffine, VInsets, VColor } VType;
typedef struct { VType type; int n; double v[16]; } Vec;

static BOOL isCF(id value, CFTypeID type) { return CFGetTypeID((__bridge CFTypeRef)value) == type; }

static Vec toVec(id value) {
  Vec r = {VNone, 0, {0}};
  if ([value isKindOfClass:[NSNumber class]]) {
    r.type = VNumber;
    r.n = 1;
    r.v[0] = [value doubleValue];
  } else if ([value isKindOfClass:[NSValue class]]) {
    const char *t = [value objCType];
    if (strcmp(t, @encode(CGPoint)) == 0) r.type = VPoint, r.n = 2;
    else if (strcmp(t, @encode(CGSize)) == 0) r.type = VSize, r.n = 2;
    else if (strcmp(t, @encode(CGRect)) == 0) r.type = VRect, r.n = 4;
    else if (strcmp(t, @encode(CATransform3D)) == 0) r.type = VTransform, r.n = 16;
    else if (strcmp(t, @encode(CGAffineTransform)) == 0) r.type = VAffine, r.n = 6;
    else if (strcmp(t, @encode(UIEdgeInsets)) == 0) r.type = VInsets, r.n = 4;
    if (r.n) [value getValue:r.v];
  } else if (value && isCF(value, CGColorGetTypeID())) {
    CGFloat c[4] = {0};
    ApxCGColorGetRGBA((__bridge CGColorRef)value, c);
    r.type = VColor;
    r.n = 4;
    memcpy(r.v, c, sizeof c);
  }
  return r;
}
static id fromVec(Vec r) {
  switch (r.type) {
    case VNumber: return @(r.v[0]);
    case VPoint: return [NSValue valueWithBytes:r.v objCType:@encode(CGPoint)];
    case VSize: return [NSValue valueWithBytes:r.v objCType:@encode(CGSize)];
    case VRect: return [NSValue valueWithBytes:r.v objCType:@encode(CGRect)];
    case VTransform: return [NSValue valueWithBytes:r.v objCType:@encode(CATransform3D)];
    case VAffine: return [NSValue valueWithBytes:r.v objCType:@encode(CGAffineTransform)];
    case VInsets: return [NSValue valueWithBytes:r.v objCType:@encode(UIEdgeInsets)];
    case VColor: {
      CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
      for (int i = 0; i < 4; i++) r.v[i] = fmin(1, fmax(0, r.v[i]));
      CGColorRef c = CGColorCreate(space, r.v);
      CGColorSpaceRelease(space);
      return (__bridge_transfer id)c;
    }
    case VNone: break;
  }
  return nil;
}

// ---- Transforms ----
static BOOL isFlat(CATransform3D t) { return CATransform3DIsAffine(t); }

// Translation, scale, shear and rotation apart, so that a half turn turns instead of shrinking to nothing.
static CATransform3D lerpFlat(CATransform3D a, CATransform3D b, double p) {
  CATransform3D m[2] = {a, b};
  double sx[2], sy[2], sh[2], ang[2];
  for (int i = 0; i < 2; i++) {
    double x1 = m[i].m11, y1 = m[i].m12, x2 = m[i].m21, y2 = m[i].m22;
    double det = x1 * y2 - y1 * x2;
    sx[i] = hypot(x1, y1);
    if (sx[i] > 1e-12) {
      ang[i] = atan2(y1, x1);
      sy[i] = det / sx[i];
      sh[i] = (x1 * x2 + y1 * y2) / sx[i];
    } else {
      ang[i] = hypot(x2, y2) > 1e-12 ? atan2(-x2, y2) : 0;
      sy[i] = hypot(x2, y2);
      sh[i] = 0;
    }
    if (det < 0 && y2 >= 0 && x1 < 0) {  // mirrored left to right rather than top to bottom and turned around
      sx[i] = -sx[i];
      sy[i] = -sy[i];
      sh[i] = -sh[i];
      ang[i] += ang[i] > 0 ? -M_PI : M_PI;
    }
  }
  // A size of zero has no direction: it takes the other end's.
  if (fabs(sx[0]) < 1e-9 && fabs(sy[0]) < 1e-9) ang[0] = ang[1];
  if (fabs(sx[1]) < 1e-9 && fabs(sy[1]) < 1e-9) ang[1] = ang[0];
  double d = ang[1] - ang[0];
  if (d > M_PI + 1e-9) d -= 2 * M_PI;
  if (d < -M_PI - 1e-9) d += 2 * M_PI;
  double an = ang[0] + d * p, x = sx[0] + (sx[1] - sx[0]) * p, y = sy[0] + (sy[1] - sy[0]) * p,
         k = sh[0] + (sh[1] - sh[0]) * p;
  double c = cos(an), s = sin(an);
  CATransform3D r = CATransform3DIdentity;
  r.m11 = x * c;
  r.m12 = x * s;
  r.m21 = k * c - y * s;
  r.m22 = k * s + y * c;
  r.m41 = a.m41 + (b.m41 - a.m41) * p;
  r.m42 = a.m42 + (b.m42 - a.m42) * p;
  return r;
}

typedef struct { double q[4], s[3]; } Turn;
static Turn turnOf(CATransform3D m) {
  Turn t;
  double r[3][3] = {{m.m11, m.m12, m.m13}, {m.m21, m.m22, m.m23}, {m.m31, m.m32, m.m33}};
  double det = r[0][0] * (r[1][1] * r[2][2] - r[1][2] * r[2][1]) - r[0][1] * (r[1][0] * r[2][2] - r[1][2] * r[2][0]) +
               r[0][2] * (r[1][0] * r[2][1] - r[1][1] * r[2][0]);
  for (int i = 0; i < 3; i++) {
    t.s[i] = sqrt(r[i][0] * r[i][0] + r[i][1] * r[i][1] + r[i][2] * r[i][2]);
    if (i == 2 && det < 0) t.s[i] = -t.s[i];
    for (int j = 0; j < 3; j++) r[i][j] = t.s[i] != 0 ? r[i][j] / t.s[i] : i == j;
  }
  double tr = r[0][0] + r[1][1] + r[2][2];
  if (tr > 0) {
    double s = 2 * sqrt(tr + 1);
    t.q[3] = s / 4;
    t.q[0] = (r[1][2] - r[2][1]) / s;
    t.q[1] = (r[2][0] - r[0][2]) / s;
    t.q[2] = (r[0][1] - r[1][0]) / s;
  } else {
    int i = r[0][0] > r[1][1] ? (r[0][0] > r[2][2] ? 0 : 2) : (r[1][1] > r[2][2] ? 1 : 2), j = (i + 1) % 3,
        k = (i + 2) % 3;
    double s = 2 * sqrt(fmax(1e-12, 1 + r[i][i] - r[j][j] - r[k][k]));
    t.q[i] = s / 4;
    t.q[3] = (r[j][k] - r[k][j]) / s;
    t.q[j] = (r[i][j] + r[j][i]) / s;
    t.q[k] = (r[i][k] + r[k][i]) / s;
  }
  return t;
}
static CATransform3D lerpSolid(CATransform3D a, CATransform3D b, double p) {
  Turn x = turnOf(a), y = turnOf(b);
  double dot = 0, q[4], len = 0;
  for (int i = 0; i < 4; i++) dot += x.q[i] * y.q[i];
  double sign = dot < 0 ? -1 : 1, th = acos(fmin(1, fabs(dot)));
  double ka = th < 1e-6 ? 1 - p : sin((1 - p) * th) / sin(th), kb = th < 1e-6 ? p : sin(p * th) / sin(th);
  for (int i = 0; i < 4; i++) {
    q[i] = ka * x.q[i] + sign * kb * y.q[i];
    len += q[i] * q[i];
  }
  len = sqrt(len) ?: 1;
  double X = q[0] / len, Y = q[1] / len, Z = q[2] / len, W = q[3] / len;
  double r[3][3] = {{1 - 2 * (Y * Y + Z * Z), 2 * (X * Y + Z * W), 2 * (X * Z - Y * W)},
                    {2 * (X * Y - Z * W), 1 - 2 * (X * X + Z * Z), 2 * (Y * Z + X * W)},
                    {2 * (X * Z + Y * W), 2 * (Y * Z - X * W), 1 - 2 * (X * X + Y * Y)}};
  CATransform3D m = CATransform3DIdentity;
  CGFloat *o = &m.m11;
  for (int i = 0; i < 3; i++) {
    for (int j = 0; j < 3; j++) o[i * 4 + j] = r[i][j] * (x.s[i] + (y.s[i] - x.s[i]) * p);
  }
  const CGFloat *f = &a.m11, *t = &b.m11;
  int plain[] = {3, 7, 11, 12, 13, 14, 15};
  for (int i = 0; i < 7; i++) o[plain[i]] = f[plain[i]] + (t[plain[i]] - f[plain[i]]) * p;
  return m;
}

// ---- Paths ----
@interface ApxPathElements : NSObject {
 @package
  NSMutableData *_points;  // CGPoint
  NSMutableData *_types;   // int
}
@end
@implementation ApxPathElements
@end
static void collect(void *info, const CGPathElement *e) {
  ApxPathElements *l = (__bridge ApxPathElements *)info;
  static const int count[] = {1, 1, 2, 3, 0};
  int type = e->type;
  [l->_types appendBytes:&type length:sizeof type];
  [l->_points appendBytes:e->points length:count[type] * sizeof(CGPoint)];
}
static ApxPathElements *elements(CGPathRef path) {
  ApxPathElements *l = [ApxPathElements new];
  l->_points = [NSMutableData data];
  l->_types = [NSMutableData data];
  CGPathApply(path, (__bridge void *)l, collect);
  return l;
}
static id lerpPath(id a, id b, double p) {
  ApxPathElements *x = elements((__bridge CGPathRef)a), *y = elements((__bridge CGPathRef)b);
  // Paths of different shapes are undefined in Core Animation; it does not blend them.
  if (![x->_types isEqualToData:y->_types]) return p < 1 ? a : b;
  const int *types = x->_types.bytes;
  const CGPoint *f = x->_points.bytes, *t = y->_points.bytes;
  CGMutablePathRef out = CGPathCreateMutable();
  for (NSUInteger i = 0, k = 0; i < x->_types.length / sizeof(int); i++) {
    CGPoint q[3];
    int n = types[i] == kCGPathElementAddCurveToPoint ? 3 : types[i] == kCGPathElementAddQuadCurveToPoint ? 2
            : types[i] == kCGPathElementCloseSubpath ? 0 : 1;
    for (int j = 0; j < n; j++, k++) q[j] = CGPointMake(f[k].x + (t[k].x - f[k].x) * p, f[k].y + (t[k].y - f[k].y) * p);
    switch (types[i]) {
      case kCGPathElementMoveToPoint: CGPathMoveToPoint(out, NULL, q[0].x, q[0].y); break;
      case kCGPathElementAddLineToPoint: CGPathAddLineToPoint(out, NULL, q[0].x, q[0].y); break;
      case kCGPathElementAddQuadCurveToPoint:
        CGPathAddQuadCurveToPoint(out, NULL, q[0].x, q[0].y, q[1].x, q[1].y);
        break;
      case kCGPathElementAddCurveToPoint:
        CGPathAddCurveToPoint(out, NULL, q[0].x, q[0].y, q[1].x, q[1].y, q[2].x, q[2].y);
        break;
      default: CGPathCloseSubpath(out);
    }
  }
  return (__bridge_transfer id)(CGPathRef)out;
}

// Between `b` and `c`, on the curve through all four (Catmull-Rom); nil for what is not a row of plain numbers.
id ApxCurveThrough(id a, id b, id c, id d, double p) {
  Vec v[4] = {toVec(a), toVec(b), toVec(c), toVec(d)}, r = v[1];
  if (r.type == VNone || r.type == VTransform) return nil;
  for (int k = 0; k < 4; k++) {
    if (v[k].type != r.type) return nil;
    if (r.type == VColor) for (int i = 0; i < 3; i++) v[k].v[i] *= v[k].v[3];
  }
  double q = p * p, s = q * p, w[4] = {(-s + 2 * q - p) / 2, (3 * s - 5 * q + 2) / 2, (-3 * s + 4 * q + p) / 2, (s - q) / 2};
  for (int i = 0; i < r.n; i++) r.v[i] = v[0].v[i] * w[0] + v[1].v[i] * w[1] + v[2].v[i] * w[2] + v[3].v[i] * w[3];
  if (r.type == VColor && r.v[3] > 0) for (int i = 0; i < 3; i++) r.v[i] /= r.v[3];
  return fromVec(r);
}
id ApxInterpolate(id from, id to, double p) {
  if (!from || !to) return p < 0.5 ? (from ?: to) : (to ?: from);
  if ([from isKindOfClass:[NSArray class]] && [to isKindOfClass:[NSArray class]]) {
    NSUInteger n = [from count];
    if (n != [to count]) return p < 1 ? from : to;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:n];
    for (NSUInteger i = 0; i < n; i++) [out addObject:ApxInterpolate(from[i], to[i], p)];
    return out;
  }
  Vec a = toVec(from), b = toVec(to);
  if (a.type != VNone && a.type == b.type) {
    if (a.type == VTransform) {
      CATransform3D x, y;
      memcpy(&x, a.v, sizeof x);
      memcpy(&y, b.v, sizeof y);
      return [NSValue valueWithCATransform3D:isFlat(x) && isFlat(y) ? lerpFlat(x, y, p) : lerpSolid(x, y, p)];
    }
    if (a.type == VColor) {  // premultiplied, so that a fade from clear keeps the hue
      double alpha = a.v[3] + (b.v[3] - a.v[3]) * p;
      for (int i = 0; i < 3; i++) {
        double c = a.v[i] * a.v[3] + (b.v[i] * b.v[3] - a.v[i] * a.v[3]) * p;
        a.v[i] = alpha > 0 ? c / alpha : b.v[i];
      }
      a.v[3] = alpha;
      return fromVec(a);
    }
    for (int i = 0; i < a.n; i++) a.v[i] += (b.v[i] - a.v[i]) * p;
    return fromVec(a);
  }
  if (a.type == VNone && isCF(from, CGPathGetTypeID()) && isCF(to, CGPathGetTypeID())) return lerpPath(from, to, p);
  return p < 0.5 ? from : to;
}

static id combine(id a, id b, double sign) {
  if (!a || !b) return a;
  if ([a isKindOfClass:[NSArray class]] && [b isKindOfClass:[NSArray class]] && [a count] == [b count]) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < [a count]; i++) [out addObject:combine(a[i], b[i], sign)];
    return out;
  }
  Vec x = toVec(a), y = toVec(b);
  if (x.type == VNone || x.type != y.type) {
    // A size added to a point: transform.translation takes both.
    if (!(x.n == 2 && y.n == 2)) return a;
  }
  if (x.type == VTransform) {
    CATransform3D m, n;
    memcpy(&m, x.v, sizeof m);
    memcpy(&n, y.v, sizeof n);
    return [NSValue valueWithCATransform3D:CATransform3DConcat(m, sign < 0 ? CATransform3DInvert(n) : n)];
  }
  for (int i = 0; i < x.n; i++) x.v[i] += sign * y.v[i];
  return fromVec(x);
}
BOOL ApxValueIsFinite(id value) {
  Vec v = toVec(value);
  for (int i = 0; i < v.n; i++) if (!isfinite(v.v[i])) return NO;
  return YES;
}
id ApxValueAdd(id a, id b) { return combine(a, b, 1); }
id ApxValueSubtract(id a, id b) { return combine(a, b, -1); }
