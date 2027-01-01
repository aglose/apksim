// Key-value coding of layers: struct key paths (transform.rotation.z, bounds.size.width), CF values, and keys the class
// does not know, which a layer keeps like a dictionary.
#import "QuartzCore_Private.h"
#include <math.h>
#include <string.h>

enum { kNone, kBounds, kPosition, kFrame, kAnchor, kContentsRect, kContentsCenter, kShadowOffset, kTransform, kSublayer,
       kOpacity, kCornerRadius, kZ, kHidden, kBackground, kBorderColor, kShadowColor, kShadowPath, kBorderWidth };

static int keyCode(NSString *key) {
  static NSDictionary *codes;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    codes = @{
      @"bounds" : @(kBounds),
      @"position" : @(kPosition),
      @"frame" : @(kFrame),
      @"anchorPoint" : @(kAnchor),
      @"contentsRect" : @(kContentsRect),
      @"contentsCenter" : @(kContentsCenter),
      @"shadowOffset" : @(kShadowOffset),
      @"transform" : @(kTransform),
      @"sublayerTransform" : @(kSublayer),
      @"opacity" : @(kOpacity),
      @"cornerRadius" : @(kCornerRadius),
      @"zPosition" : @(kZ),
      @"hidden" : @(kHidden),
      @"backgroundColor" : @(kBackground),
      @"borderColor" : @(kBorderColor),
      @"shadowColor" : @(kShadowColor),
      @"shadowPath" : @(kShadowPath),
      @"borderWidth" : @(kBorderWidth)
    };
  });
  return key ? [codes[key] intValue] : kNone;
}

// Rows of the upper 3x3 are scale * rotation; no shear.
typedef struct { double t[3], s[3], r[3]; } Parts;
static Parts split(CATransform3D m) {
  Parts p = {{m.m41, m.m42, m.m43}, {0}, {0}};
  p.s[0] = sqrt(m.m11 * m.m11 + m.m12 * m.m12 + m.m13 * m.m13);
  p.s[1] = sqrt(m.m21 * m.m21 + m.m22 * m.m22 + m.m23 * m.m23);
  p.s[2] = sqrt(m.m31 * m.m31 + m.m32 * m.m32 + m.m33 * m.m33);
  double det = m.m11 * (m.m22 * m.m33 - m.m23 * m.m32) - m.m12 * (m.m21 * m.m33 - m.m23 * m.m31) +
               m.m13 * (m.m21 * m.m32 - m.m22 * m.m31);
  if (det < 0) {  // mirrored: the axis that points backwards carries the sign
    int axis = m.m22 < 0 && m.m11 >= 0 ? 1 : m.m33 < 0 && m.m11 >= 0 ? 2 : 0;
    p.s[axis] = -p.s[axis];
  }
  double a = p.s[0] ?: 1, b = p.s[1] ?: 1, c = p.s[2] ?: 1;
  double r13 = m.m13 / a, r23 = m.m23 / b, r33 = m.m33 / c;
  p.r[1] = asin(fmax(-1, fmin(1, -r13)));
  if (fabs(r13) < 0.999999) {
    p.r[0] = atan2(r23, r33);
    p.r[2] = atan2(m.m12 / a, m.m11 / a);
  } else {
    p.r[2] = atan2(-m.m21 / b, m.m22 / b);
  }
  return p;
}
static CATransform3D join(Parts p) {
  CATransform3D m = CATransform3DMakeScale(p.s[0], p.s[1], p.s[2]);
  if (p.r[0] != 0) m = CATransform3DConcat(m, CATransform3DMakeRotation(p.r[0], 1, 0, 0));
  if (p.r[1] != 0) m = CATransform3DConcat(m, CATransform3DMakeRotation(p.r[1], 0, 1, 0));
  if (p.r[2] != 0) m = CATransform3DConcat(m, CATransform3DMakeRotation(p.r[2], 0, 0, 1));
  m.m41 = p.t[0];
  m.m42 = p.t[1];
  m.m43 = p.t[2];
  return m;
}
// The part that "rotation.z", "scale", "translation.x"... names; axis -1 is the whole.
static double *part(Parts *p, NSString *sub, int *axis) {
  NSArray *w = [sub componentsSeparatedByString:@"."];
  *axis = w.count < 2                   ? -1
          : [w[1] isEqualToString:@"x"] ? 0
          : [w[1] isEqualToString:@"y"] ? 1
          : [w[1] isEqualToString:@"z"] ? 2
                                        : -2;
  if (*axis == -2) return NULL;
  if ([w[0] isEqualToString:@"rotation"]) return p->r;
  if ([w[0] isEqualToString:@"scale"]) return p->s;
  if ([w[0] isEqualToString:@"translation"]) return p->t;
  return NULL;
}
static id transformPart(CATransform3D m, NSString *sub) {
  Parts p = split(m);
  int axis;
  double *v = part(&p, sub, &axis);
  if (!v) return nil;
  if (axis >= 0) return @(v[axis]);
  if (v == p.t) return [NSValue valueWithCGSize:CGSizeMake(p.t[0], p.t[1])];
  return v == p.s ? @((p.s[0] + p.s[1] + p.s[2]) / 3) : @(p.r[2]);
}
static BOOL setTransformPart(CATransform3D *m, NSString *sub, id value) {
  Parts p = split(*m);
  int axis;
  double *v = part(&p, sub, &axis);
  if (!v) return NO;
  if (axis < 0 && v == p.t) {
    CGSize s = CGSizeZero;
    if (strcmp([value objCType], @encode(CGPoint)) == 0) {
      CGPoint q = [value CGPointValue];
      s = CGSizeMake(q.x, q.y);
    } else if (strcmp([value objCType], @encode(CGSize)) == 0) {
      s = [value CGSizeValue];
    }
    m->m41 = s.width;
    m->m42 = s.height;
    return YES;
  }
  double d = [value doubleValue];
  if (v == p.t) {
    (&m->m41)[axis] = d;
    return YES;
  }
  if (axis >= 0) v[axis] = d;
  else if (v == p.s) v[0] = v[1] = v[2] = d;
  else v[2] = d;
  CATransform3D n = join(p);
  n.m14 = m->m14;
  n.m24 = m->m24;
  n.m34 = m->m34;
  n.m44 = m->m44;
  *m = n;
  return YES;
}

static double *pointPart(CGPoint *p, NSString *sub) {
  return [sub isEqualToString:@"x"] ? &p->x : [sub isEqualToString:@"y"] ? &p->y : NULL;
}
static double *sizePart(CGSize *s, NSString *sub) {
  return [sub isEqualToString:@"width"] ? &s->width : [sub isEqualToString:@"height"] ? &s->height : NULL;
}
static double *rectPart(CGRect *r, NSString *sub) {
  if ([sub hasPrefix:@"origin."]) return pointPart(&r->origin, [sub substringFromIndex:7]);
  if ([sub hasPrefix:@"size."]) return sizePart(&r->size, [sub substringFromIndex:5]);
  return NULL;
}
static id rectGet(CGRect r, NSString *sub) {
  if (!sub) return [NSValue valueWithCGRect:r];
  if ([sub isEqualToString:@"origin"]) return [NSValue valueWithCGPoint:r.origin];
  if ([sub isEqualToString:@"size"]) return [NSValue valueWithCGSize:r.size];
  double *d = rectPart(&r, sub);
  return d ? @(*d) : nil;
}
static BOOL rectSet(CGRect *r, NSString *sub, id value) {
  if (!sub) *r = [value CGRectValue];
  else if ([sub isEqualToString:@"origin"]) r->origin = [value CGPointValue];
  else if ([sub isEqualToString:@"size"]) r->size = [value CGSizeValue];
  else {
    double *d = rectPart(r, sub);
    if (!d) return NO;
    *d = [value doubleValue];
  }
  return YES;
}

// nil: not one of the keys handled here.
static id get(CALayer *l, NSString *key, NSString *sub) {
  const ApxLayerValues *v = &l->_v;
  double *d = NULL;
  switch (keyCode(key)) {
    case kBounds: return rectGet(v->bounds, sub);
    case kFrame: return rectGet(l.frame, sub);
    case kContentsRect: return rectGet(v->contentsRect, sub);
    case kContentsCenter: return rectGet(v->contentsCenter, sub);
    case kPosition:
    case kAnchor: {
      CGPoint p = keyCode(key) == kPosition ? v->position : v->anchorPoint;
      if (!sub) return [NSValue valueWithCGPoint:p];
      d = pointPart(&p, sub);
      return d ? @(*d) : nil;
    }
    case kShadowOffset: {
      CGSize s = v->shadowOffset;
      if (!sub) return [NSValue valueWithCGSize:s];
      d = sizePart(&s, sub);
      return d ? @(*d) : nil;
    }
    case kTransform: return sub ? transformPart(v->transform, sub) : [NSValue valueWithCATransform3D:v->transform];
    case kSublayer:
      return sub ? transformPart(v->sublayerTransform, sub) : [NSValue valueWithCATransform3D:v->sublayerTransform];
  }
  if (sub) return nil;
  switch (keyCode(key)) {
    case kOpacity: return @(v->opacity);
    case kCornerRadius: return @(v->cornerRadius);
    case kBorderWidth: return @(v->borderWidth);
    case kZ: return @(v->zPosition);
    case kHidden: return @((BOOL)v->hidden);
    case kBackground: return (__bridge id)l->_backgroundColor;
    case kBorderColor: return (__bridge id)l->_borderColor;
    case kShadowColor: return (__bridge id)l->_shadowColor;
    case kShadowPath: return (__bridge id)l->_shadowPath;
  }
  return nil;
}
static BOOL set(CALayer *l, NSString *key, NSString *sub, id value) {
  const ApxLayerValues *v = &l->_v;
  CGRect r;
  CATransform3D t;
  int code = keyCode(key);
  switch (code) {
    case kNone: return NO;
    case kBounds:
    case kFrame:
    case kContentsRect:
    case kContentsCenter:
      r = code == kBounds         ? v->bounds
          : code == kFrame        ? l.frame
          : code == kContentsRect ? v->contentsRect
                                  : v->contentsCenter;
      if (!rectSet(&r, sub, value)) return NO;
      if (code == kBounds) l.bounds = r;
      else if (code == kFrame) l.frame = r;
      else if (code == kContentsRect) l.contentsRect = r;
      else l.contentsCenter = r;
      return YES;
    case kPosition:
    case kAnchor: {
      CGPoint p = code == kPosition ? v->position : v->anchorPoint;
      double *d = sub ? pointPart(&p, sub) : NULL;
      if (sub && !d) return NO;
      if (sub) *d = [value doubleValue];
      else p = [value CGPointValue];
      if (code == kPosition) l.position = p;
      else l.anchorPoint = p;
      return YES;
    }
    case kShadowOffset: {
      CGSize s = v->shadowOffset;
      double *d = sub ? sizePart(&s, sub) : NULL;
      if (sub && !d) return NO;
      if (sub) *d = [value doubleValue];
      else s = [value CGSizeValue];
      l.shadowOffset = s;
      return YES;
    }
    case kTransform:
    case kSublayer:
      t = code == kTransform ? v->transform : v->sublayerTransform;
      if (sub) {
        if (!setTransformPart(&t, sub, value)) return NO;
      } else if (value && strcmp([value objCType], @encode(CGAffineTransform)) == 0) {
        t = CATransform3DMakeAffineTransform([value CGAffineTransformValue]);
      } else {
        t = value ? [value CATransform3DValue] : CATransform3DIdentity;
      }
      if (code == kTransform) l.transform = t;
      else l.sublayerTransform = t;
      return YES;
  }
  if (sub) return NO;
  switch (code) {
    case kOpacity: l.opacity = [value floatValue]; break;
    case kCornerRadius: l.cornerRadius = [value doubleValue]; break;
    case kBorderWidth: l.borderWidth = [value doubleValue]; break;
    case kZ: l.zPosition = [value doubleValue]; break;
    case kHidden: l.hidden = [value boolValue]; break;
    case kBackground: l.backgroundColor = (__bridge CGColorRef)value; break;
    case kBorderColor: l.borderColor = (__bridge CGColorRef)value; break;
    case kShadowColor: l.shadowColor = (__bridge CGColorRef)value; break;
    case kShadowPath: l.shadowPath = (__bridge CGPathRef)value; break;
  }
  return YES;
}
static NSString *splitPath(NSString *path, NSString **sub) {
  NSRange dot = [path rangeOfString:@"."];
  *sub = nil;
  if (dot.location == NSNotFound) return path;
  *sub = [path substringFromIndex:dot.location + 1];
  return [path substringToIndex:dot.location];
}

// Colours and the shadow's path may be nil, which NSObject would turn into a value that holds a null pointer.
static BOOL mayBeNil(NSString *key) {
  int code = keyCode(key);
  return code == kBackground || code == kBorderColor || code == kShadowColor || code == kShadowPath;
}
id ApxLayerValue(CALayer *layer, NSString *path) {
  if (!layer || !path) return nil;
  NSString *sub, *key = splitPath(path, &sub);
  id value = get(layer, key, sub);
  return value || (!sub && mayBeNil(key)) ? value : [layer valueForKeyPath:path];
}
// What an animation starts from or goes to: no colour fades like a clear one.
id ApxLayerValueToAnimate(CALayer *layer, NSString *path) {
  id value = ApxLayerValue(layer, path);
  if (value || !layer || !mayBeNil(path) || keyCode(path) == kShadowPath) return value;
  static CGColorRef clear;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    clear = CGColorCreate(rgb, (CGFloat[]){0, 0, 0, 0});
    CGColorSpaceRelease(rgb);
  });
  return (__bridge id)clear;
}
void ApxLayerSetPresentationValue(CALayer *layer, NSString *path, id value) {
  NSString *sub, *key = splitPath(path, &sub);
  if (!set(layer, key, sub, value)) [layer setValue:value forKeyPath:path];
}

@implementation CALayer (KVC)
- (id)valueForKey:(NSString *)key {
  id value = get(self, key, nil);
  return value || mayBeNil(key) ? value : [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
  if (!set(self, key, nil, value)) [super setValue:value forKey:key];
}
- (id)valueForKeyPath:(NSString *)path {
  NSString *sub, *key = splitPath(path, &sub);
  return (sub ? get(self, key, sub) : nil) ?: [super valueForKeyPath:path];
}
- (void)setValue:(id)value forKeyPath:(NSString *)path {
  NSString *sub, *key = splitPath(path, &sub);
  if (!sub || !set(self, key, sub, value)) [super setValue:value forKeyPath:path];
}
- (id)valueForUndefinedKey:(NSString *)key {
  return _extra[key] ?: [[self class] defaultValueForKey:key];
}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
  id<CAAction> action = ApxLayerWillChangeExtra(self, key);
  if (!_extra) _extra = [NSMutableDictionary dictionary];
  _extra[key] = value;
  if (!_model && [[self class] needsDisplayForKey:key]) [self setNeedsDisplay];
  ApxLayerDidChange(self, key, action);
}
@end
