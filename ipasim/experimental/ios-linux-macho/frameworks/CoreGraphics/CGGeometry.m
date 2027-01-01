// CGRect, CGPoint, CGSize and CGAffineTransform functions. APX_NO_ARC
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <math.h>

const CGPoint CGPointZero = {0, 0};
const CGSize CGSizeZero = {0, 0};
const CGRect CGRectZero = {{0, 0}, {0, 0}};
const CGRect CGRectNull = {{HUGE_VAL, HUGE_VAL}, {0, 0}};
const CGRect CGRectInfinite = {{-CGFLOAT_MAX / 2, -CGFLOAT_MAX / 2}, {CGFLOAT_MAX, CGFLOAT_MAX}};
const CGAffineTransform CGAffineTransformIdentity = {1, 0, 0, 1, 0, 0};

CGFloat CGRectGetMinX(CGRect r) { return r.size.width < 0 ? r.origin.x + r.size.width : r.origin.x; }
CGFloat CGRectGetMaxX(CGRect r) { return r.size.width < 0 ? r.origin.x : r.origin.x + r.size.width; }
CGFloat CGRectGetMidX(CGRect r) { return r.origin.x + r.size.width / 2; }
CGFloat CGRectGetMinY(CGRect r) { return r.size.height < 0 ? r.origin.y + r.size.height : r.origin.y; }
CGFloat CGRectGetMaxY(CGRect r) { return r.size.height < 0 ? r.origin.y : r.origin.y + r.size.height; }
CGFloat CGRectGetMidY(CGRect r) { return r.origin.y + r.size.height / 2; }
CGFloat CGRectGetWidth(CGRect r) { return fabs(r.size.width); }
CGFloat CGRectGetHeight(CGRect r) { return fabs(r.size.height); }

bool CGRectIsNull(CGRect r) { return r.origin.x == HUGE_VAL || r.origin.y == HUGE_VAL; }
bool CGRectIsEmpty(CGRect r) { return CGRectIsNull(r) || r.size.width == 0 || r.size.height == 0; }
bool CGRectIsInfinite(CGRect r) { return CGRectEqualToRect(r, CGRectInfinite); }

CGRect CGRectStandardize(CGRect r) {
  if (CGRectIsNull(r)) return CGRectNull;
  return CGRectMake(CGRectGetMinX(r), CGRectGetMinY(r), fabs(r.size.width), fabs(r.size.height));
}

// The header has these inline; Swift calls them as functions.
bool point_equal(CGPoint a, CGPoint b) __asm__("_CGPointEqualToPoint");
bool point_equal(CGPoint a, CGPoint b) { return CGPointEqualToPoint(a, b); }
bool size_equal(CGSize a, CGSize b) __asm__("_CGSizeEqualToSize");
bool size_equal(CGSize a, CGSize b) { return CGSizeEqualToSize(a, b); }

bool CGRectEqualToRect(CGRect a, CGRect b) {
  if (CGRectIsNull(a) || CGRectIsNull(b)) return CGRectIsNull(a) && CGRectIsNull(b);
  a = CGRectStandardize(a);
  b = CGRectStandardize(b);
  return a.origin.x == b.origin.x && a.origin.y == b.origin.y && a.size.width == b.size.width &&
         a.size.height == b.size.height;
}

CGRect CGRectIntegral(CGRect r) {
  if (CGRectIsNull(r) || CGRectIsInfinite(r)) return r;
  CGFloat x = floor(CGRectGetMinX(r)), y = floor(CGRectGetMinY(r));
  return CGRectMake(x, y, ceil(CGRectGetMaxX(r)) - x, ceil(CGRectGetMaxY(r)) - y);
}

CGRect CGRectInset(CGRect r, CGFloat dx, CGFloat dy) {
  if (CGRectIsNull(r)) return CGRectNull;
  r = CGRectStandardize(r);
  r.origin.x += dx;
  r.origin.y += dy;
  r.size.width -= 2 * dx;
  r.size.height -= 2 * dy;
  return r.size.width < 0 || r.size.height < 0 ? CGRectNull : r;
}

CGRect CGRectOffset(CGRect r, CGFloat dx, CGFloat dy) {
  if (CGRectIsNull(r)) return CGRectNull;
  r = CGRectStandardize(r);
  r.origin.x += dx;
  r.origin.y += dy;
  return r;
}

CGRect CGRectUnion(CGRect a, CGRect b) {
  if (CGRectIsNull(a)) return CGRectStandardize(b);
  if (CGRectIsNull(b)) return CGRectStandardize(a);
  CGFloat x = fmin(CGRectGetMinX(a), CGRectGetMinX(b)), y = fmin(CGRectGetMinY(a), CGRectGetMinY(b));
  return CGRectMake(x, y, fmax(CGRectGetMaxX(a), CGRectGetMaxX(b)) - x, fmax(CGRectGetMaxY(a), CGRectGetMaxY(b)) - y);
}

CGRect CGRectIntersection(CGRect a, CGRect b) {
  if (CGRectIsNull(a) || CGRectIsNull(b)) return CGRectNull;
  // Infinity is not a rectangle to compute with: its far edge rounds.
  if (CGRectIsInfinite(a)) return CGRectStandardize(b);
  if (CGRectIsInfinite(b)) return CGRectStandardize(a);
  CGFloat x = fmax(CGRectGetMinX(a), CGRectGetMinX(b)), y = fmax(CGRectGetMinY(a), CGRectGetMinY(b));
  CGFloat x2 = fmin(CGRectGetMaxX(a), CGRectGetMaxX(b)), y2 = fmin(CGRectGetMaxY(a), CGRectGetMaxY(b));
  return x2 < x || y2 < y ? CGRectNull : CGRectMake(x, y, x2 - x, y2 - y);
}

bool CGRectIntersectsRect(CGRect a, CGRect b) {
  if (CGRectIsNull(a) || CGRectIsNull(b)) return false;
  return CGRectGetMinX(a) < CGRectGetMaxX(b) && CGRectGetMinX(b) < CGRectGetMaxX(a) &&
         CGRectGetMinY(a) < CGRectGetMaxY(b) && CGRectGetMinY(b) < CGRectGetMaxY(a);
}

bool CGRectContainsPoint(CGRect r, CGPoint p) {
  return !CGRectIsNull(r) && p.x >= CGRectGetMinX(r) && p.x < CGRectGetMaxX(r) && p.y >= CGRectGetMinY(r) &&
         p.y < CGRectGetMaxY(r);
}

// By the edges, as on iOS: the union of two rectangles can differ from the larger one in the last digit.
bool CGRectContainsRect(CGRect a, CGRect b) {
  if (CGRectIsNull(b)) return true;
  return !CGRectIsNull(a) && CGRectGetMinX(a) <= CGRectGetMinX(b) && CGRectGetMinY(a) <= CGRectGetMinY(b) &&
         CGRectGetMaxX(a) >= CGRectGetMaxX(b) && CGRectGetMaxY(a) >= CGRectGetMaxY(b);
}

void CGRectDivide(CGRect r, CGRect *slice, CGRect *rest, CGFloat amount, CGRectEdge edge) {
  CGRect s = CGRectStandardize(r), t = s;
  if (!CGRectIsNull(r)) {
    bool across = edge == CGRectMinXEdge || edge == CGRectMaxXEdge;
    CGFloat whole = across ? s.size.width : s.size.height, n = amount < 0 ? 0 : amount > whole ? whole : amount;
    if (across) {
      s.size.width = n;
      t.size.width = whole - n;
      if (edge == CGRectMinXEdge) t.origin.x += n; else s.origin.x += whole - n;
    } else {
      s.size.height = n;
      t.size.height = whole - n;
      if (edge == CGRectMinYEdge) t.origin.y += n; else s.origin.y += whole - n;
    }
  }
  if (slice) *slice = s;
  if (rest) *rest = t;
}

static NSNumber *num(CGFloat v) { return [NSNumber numberWithDouble:v]; }

CFDictionaryRef CGPointCreateDictionaryRepresentation(CGPoint p) {
  return (CFDictionaryRef)[[NSDictionary alloc] initWithObjectsAndKeys:num(p.x), @"X", num(p.y), @"Y", nil];
}
CFDictionaryRef CGSizeCreateDictionaryRepresentation(CGSize s) {
  return (CFDictionaryRef)
      [[NSDictionary alloc] initWithObjectsAndKeys:num(s.width), @"Width", num(s.height), @"Height", nil];
}
CFDictionaryRef CGRectCreateDictionaryRepresentation(CGRect r) {
  return (CFDictionaryRef)
      [[NSDictionary alloc] initWithObjectsAndKeys:num(r.origin.x), @"X", num(r.origin.y), @"Y", num(r.size.width),
                                                   @"Width", num(r.size.height), @"Height", nil];
}
static bool get(CFDictionaryRef d, NSString *key, CGFloat *out) {
  id v = [(NSDictionary *)d objectForKey:key];
  if (![v respondsToSelector:@selector(doubleValue)]) return false;
  *out = [v doubleValue];
  return true;
}
bool CGPointMakeWithDictionaryRepresentation(CFDictionaryRef d, CGPoint *p) {
  return get(d, @"X", &p->x) && get(d, @"Y", &p->y);
}
bool CGSizeMakeWithDictionaryRepresentation(CFDictionaryRef d, CGSize *s) {
  return get(d, @"Width", &s->width) && get(d, @"Height", &s->height);
}
bool CGRectMakeWithDictionaryRepresentation(CFDictionaryRef d, CGRect *r) {
  return CGPointMakeWithDictionaryRepresentation(d, &r->origin) && CGSizeMakeWithDictionaryRepresentation(d, &r->size);
}

CGAffineTransform CGAffineTransformMake(CGFloat a, CGFloat b, CGFloat c, CGFloat d, CGFloat tx, CGFloat ty) {
  return (CGAffineTransform){a, b, c, d, tx, ty};
}
CGAffineTransform CGAffineTransformMakeTranslation(CGFloat tx, CGFloat ty) {
  return (CGAffineTransform){1, 0, 0, 1, tx, ty};
}
CGAffineTransform CGAffineTransformMakeScale(CGFloat sx, CGFloat sy) { return (CGAffineTransform){sx, 0, 0, sy, 0, 0}; }
CGAffineTransform CGAffineTransformMakeRotation(CGFloat angle) {
  CGFloat s = sin(angle), c = cos(angle);
  return (CGAffineTransform){c, s, -s, c, 0, 0};
}
bool CGAffineTransformEqualToTransform(CGAffineTransform t, CGAffineTransform u) {
  return t.a == u.a && t.b == u.b && t.c == u.c && t.d == u.d && t.tx == u.tx && t.ty == u.ty;
}
bool CGAffineTransformIsIdentity(CGAffineTransform t) {
  return CGAffineTransformEqualToTransform(t, CGAffineTransformIdentity);
}
CGAffineTransform CGAffineTransformConcat(CGAffineTransform t, CGAffineTransform u) {
  return (CGAffineTransform){t.a * u.a + t.b * u.c, t.a * u.b + t.b * u.d,          t.c * u.a + t.d * u.c,
                             t.c * u.b + t.d * u.d, t.tx * u.a + t.ty * u.c + u.tx, t.tx * u.b + t.ty * u.d + u.ty};
}
CGAffineTransform CGAffineTransformTranslate(CGAffineTransform t, CGFloat tx, CGFloat ty) {
  return CGAffineTransformConcat(CGAffineTransformMakeTranslation(tx, ty), t);
}
CGAffineTransform CGAffineTransformScale(CGAffineTransform t, CGFloat sx, CGFloat sy) {
  return (CGAffineTransform){t.a * sx, t.b * sx, t.c * sy, t.d * sy, t.tx, t.ty};
}
CGAffineTransform CGAffineTransformRotate(CGAffineTransform t, CGFloat angle) {
  return CGAffineTransformConcat(CGAffineTransformMakeRotation(angle), t);
}
CGAffineTransform CGAffineTransformInvert(CGAffineTransform t) {
  CGFloat det = t.a * t.d - t.b * t.c;
  if (det == 0 || !isfinite(det)) return t;
  return (CGAffineTransform){
      t.d / det, -t.b / det, -t.c / det, t.a / det, (t.c * t.ty - t.d * t.tx) / det, (t.b * t.tx - t.a * t.ty) / det};
}
CGPoint CGPointApplyAffineTransform(CGPoint p, CGAffineTransform t) {
  return CGPointMake(t.a * p.x + t.c * p.y + t.tx, t.b * p.x + t.d * p.y + t.ty);
}
CGSize CGSizeApplyAffineTransform(CGSize s, CGAffineTransform t) {
  return CGSizeMake(t.a * s.width + t.c * s.height, t.b * s.width + t.d * s.height);
}
CGRect CGRectApplyAffineTransform(CGRect r, CGAffineTransform t) {
  if (CGRectIsNull(r) || CGRectIsInfinite(r) || CGAffineTransformIsIdentity(t)) return r;
  CGFloat x0 = HUGE_VAL, y0 = HUGE_VAL, x1 = -HUGE_VAL, y1 = -HUGE_VAL;
  for (int i = 0; i < 4; i++) {
    CGPoint p = CGPointApplyAffineTransform(
        CGPointMake(r.origin.x + (i & 1 ? r.size.width : 0), r.origin.y + (i & 2 ? r.size.height : 0)), t);
    x0 = fmin(x0, p.x), y0 = fmin(y0, p.y), x1 = fmax(x1, p.x), y1 = fmax(y1, p.y);
  }
  return CGRectMake(x0, y0, x1 - x0, y1 - y0);
}
