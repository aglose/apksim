#import <UIKit/UIKit.h>
#include <stdlib.h>
#include <string.h>

const UIEdgeInsets UIEdgeInsetsZero = {0, 0, 0, 0};
const NSDirectionalEdgeInsets NSDirectionalEdgeInsetsZero = {0, 0, 0, 0};
const UIOffset UIOffsetZero = {0, 0};
const UIFloatRange UIFloatRangeZero = {0, 0}, UIFloatRangeInfinite = {-INFINITY, INFINITY};
BOOL UIFloatRangeIsInfinite(UIFloatRange range) { return isinf(range.minimum) && isinf(range.maximum); }

NSString *NSStringFromCGPoint(CGPoint p) { return [NSString stringWithFormat:@"{%.17g, %.17g}", p.x, p.y]; }
NSString *NSStringFromCGVector(CGVector v) { return [NSString stringWithFormat:@"{%.17g, %.17g}", v.dx, v.dy]; }
NSString *NSStringFromCGSize(CGSize s) { return [NSString stringWithFormat:@"{%.17g, %.17g}", s.width, s.height]; }
NSString *NSStringFromCGRect(CGRect r) {
  return [NSString
      stringWithFormat:@"{{%.17g, %.17g}, {%.17g, %.17g}}", r.origin.x, r.origin.y, r.size.width, r.size.height];
}
NSString *NSStringFromCGAffineTransform(CGAffineTransform t) {
  return [NSString stringWithFormat:@"[%.17g, %.17g, %.17g, %.17g, %.17g, %.17g]", t.a, t.b, t.c, t.d, t.tx, t.ty];
}
NSString *NSStringFromUIEdgeInsets(UIEdgeInsets i) {
  return [NSString stringWithFormat:@"{%.17g, %.17g, %.17g, %.17g}", i.top, i.left, i.bottom, i.right];
}
NSString *NSStringFromDirectionalEdgeInsets(NSDirectionalEdgeInsets i) {
  return [NSString stringWithFormat:@"{%.17g, %.17g, %.17g, %.17g}", i.top, i.leading, i.bottom, i.trailing];
}
NSString *NSStringFromUIOffset(UIOffset o) {
  return [NSString stringWithFormat:@"{%.17g, %.17g}", o.horizontal, o.vertical];
}

// The first n numbers of the text; all zero when there are fewer.
static BOOL numbers(NSString *text, double *out, int n) {
  const char *p = text.UTF8String;
  int got = 0;
  while (p && *p && got < n) {
    if (strchr("+-.0123456789", *p)) {
      char *end;
      out[got] = strtod(p, &end);
      if (end != p) {
        got++;
        p = end;
        continue;
      }
    }
    p++;
  }
  if (got == n) return YES;
  memset(out, 0, n * sizeof(double));
  return NO;
}
#define PARSE(type, name, n)          \
  type name##FromString(NSString *s) { \
    double v[n];                      \
    type r;                           \
    numbers(s, v, n);                 \
    memcpy(&r, v, sizeof r);          \
    return r;                         \
  }
PARSE(CGPoint, CGPoint, 2)
PARSE(CGVector, CGVector, 2)
PARSE(CGSize, CGSize, 2)
PARSE(CGRect, CGRect, 4)
PARSE(UIEdgeInsets, UIEdgeInsets, 4)
PARSE(NSDirectionalEdgeInsets, NSDirectionalEdgeInsets, 4)
PARSE(UIOffset, UIOffset, 2)
CGAffineTransform CGAffineTransformFromString(NSString *s) {
  double v[6];
  if (!numbers(s, v, 6)) return CGAffineTransformIdentity;
  return CGAffineTransformMake(v[0], v[1], v[2], v[3], v[4], v[5]);
}

@implementation NSValue (NSValueUIGeometryExtensions)
#define BOXED(type, Name, getter)                                     \
  +(NSValue *)valueWith##Name : (type)v {                             \
    return [NSValue valueWithBytes:&v objCType:@encode(type)];        \
  }                                                                   \
  -(type)getter {                                                     \
    type v;                                                           \
    memset(&v, 0, sizeof v);                                          \
    NSUInteger size = 0;                                              \
    NSGetSizeAndAlignment(self.objCType, &size, NULL);                \
    if (size == sizeof v) [self getValue:&v];                         \
    return v;                                                         \
  }
BOXED(CGPoint, CGPoint, CGPointValue)
BOXED(CGVector, CGVector, CGVectorValue)
BOXED(CGSize, CGSize, CGSizeValue)
BOXED(CGRect, CGRect, CGRectValue)
BOXED(CGAffineTransform, CGAffineTransform, CGAffineTransformValue)
BOXED(UIEdgeInsets, UIEdgeInsets, UIEdgeInsetsValue)
BOXED(NSDirectionalEdgeInsets, DirectionalEdgeInsets, directionalEdgeInsetsValue)
BOXED(UIOffset, UIOffset, UIOffsetValue)
@end

@implementation NSCoder (UIGeometryKeyedCoding)
#define CODED(type)                                                                \
  -(void)encode##type : (type)v forKey : (NSString *)key {                         \
    [self encodeObject:NSStringFrom##type(v) forKey:key];                          \
  }                                                                                \
  -(type)decode##type##ForKey : (NSString *)key {                                  \
    return type##FromString([self decodeObjectOfClass:[NSString class] forKey:key]); \
  }
CODED(CGPoint)
CODED(CGSize)
CODED(CGRect)
CODED(CGAffineTransform)
CODED(UIEdgeInsets)
@end
