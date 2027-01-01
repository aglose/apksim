#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <string.h>

const CATransform3D CATransform3DIdentity = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};

bool CATransform3DEqualToTransform(CATransform3D a, CATransform3D b) {
  const CGFloat *p = &a.m11, *q = &b.m11;
  for (int i = 0; i < 16; i++) {
    if (p[i] != q[i]) return false;
  }
  return true;
}
bool CATransform3DIsIdentity(CATransform3D t) { return CATransform3DEqualToTransform(t, CATransform3DIdentity); }
CATransform3D CATransform3DMakeTranslation(CGFloat tx, CGFloat ty, CGFloat tz) {
  CATransform3D t = CATransform3DIdentity;
  t.m41 = tx;
  t.m42 = ty;
  t.m43 = tz;
  return t;
}
CATransform3D CATransform3DMakeScale(CGFloat sx, CGFloat sy, CGFloat sz) {
  CATransform3D t = CATransform3DIdentity;
  t.m11 = sx;
  t.m22 = sy;
  t.m33 = sz;
  return t;
}
CATransform3D CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z) {
  double len = sqrt(x * x + y * y + z * z);
  if (len == 0) return CATransform3DIdentity;
  x /= len;
  y /= len;
  z /= len;
  double s = sin(angle), c = cos(angle), n = 1 - c;
  CATransform3D t = CATransform3DIdentity;
  t.m11 = c + x * x * n;
  t.m12 = x * y * n + z * s;
  t.m13 = x * z * n - y * s;
  t.m21 = x * y * n - z * s;
  t.m22 = c + y * y * n;
  t.m23 = y * z * n + x * s;
  t.m31 = x * z * n + y * s;
  t.m32 = y * z * n - x * s;
  t.m33 = c + z * z * n;
  return t;
}
CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b) {
  CATransform3D r;
  const CGFloat *p = &a.m11, *q = &b.m11;
  CGFloat *o = &r.m11;
  for (int i = 0; i < 4; i++) {
    for (int j = 0; j < 4; j++) {
      o[i * 4 + j] = p[i * 4] * q[j] + p[i * 4 + 1] * q[4 + j] + p[i * 4 + 2] * q[8 + j] + p[i * 4 + 3] * q[12 + j];
    }
  }
  return r;
}
CATransform3D CATransform3DTranslate(CATransform3D t, CGFloat tx, CGFloat ty, CGFloat tz) {
  return CATransform3DConcat(CATransform3DMakeTranslation(tx, ty, tz), t);
}
CATransform3D CATransform3DScale(CATransform3D t, CGFloat sx, CGFloat sy, CGFloat sz) {
  return CATransform3DConcat(CATransform3DMakeScale(sx, sy, sz), t);
}
CATransform3D CATransform3DRotate(CATransform3D t, CGFloat angle, CGFloat x, CGFloat y, CGFloat z) {
  return CATransform3DConcat(CATransform3DMakeRotation(angle, x, y, z), t);
}
CATransform3D CATransform3DInvert(CATransform3D t) {  // Gauss-Jordan; a singular matrix is returned unchanged
  double a[4][8];
  const CGFloat *p = &t.m11;
  for (int i = 0; i < 4; i++) {
    for (int j = 0; j < 4; j++) {
      a[i][j] = p[i * 4 + j];
      a[i][j + 4] = i == j;
    }
  }
  for (int c = 0; c < 4; c++) {
    int best = c;
    for (int r = c + 1; r < 4; r++) {
      if (fabs(a[r][c]) > fabs(a[best][c])) best = r;
    }
    if (a[best][c] == 0) return t;
    if (best != c) {
      double row[8];
      memcpy(row, a[c], sizeof row);
      memcpy(a[c], a[best], sizeof row);
      memcpy(a[best], row, sizeof row);
    }
    double d = a[c][c];
    for (int j = 0; j < 8; j++) a[c][j] /= d;
    for (int r = 0; r < 4; r++) {
      double f = a[r][c];
      if (r == c || f == 0) continue;
      for (int j = 0; j < 8; j++) a[r][j] -= f * a[c][j];
    }
  }
  CATransform3D out;
  CGFloat *o = &out.m11;
  for (int i = 0; i < 4; i++) {
    for (int j = 0; j < 4; j++) o[i * 4 + j] = a[i][j + 4];
  }
  return out;
}
CATransform3D CATransform3DMakeAffineTransform(CGAffineTransform m) {
  CATransform3D t = CATransform3DIdentity;
  t.m11 = m.a;
  t.m12 = m.b;
  t.m21 = m.c;
  t.m22 = m.d;
  t.m41 = m.tx;
  t.m42 = m.ty;
  return t;
}
bool CATransform3DIsAffine(CATransform3D t) {
  return t.m13 == 0 && t.m14 == 0 && t.m23 == 0 && t.m24 == 0 && t.m31 == 0 && t.m32 == 0 && t.m33 == 1 && t.m34 == 0 &&
         t.m43 == 0 && t.m44 == 1;
}
CGAffineTransform CATransform3DGetAffineTransform(CATransform3D t) {
  CGAffineTransform m = {t.m11, t.m12, t.m21, t.m22, t.m41, t.m42};
  return m;
}

@implementation NSValue (CATransform3DAdditions)
+ (NSValue *)valueWithCATransform3D:(CATransform3D)t {
  return [NSValue valueWithBytes:&t objCType:@encode(CATransform3D)];
}
- (CATransform3D)CATransform3DValue {
  CATransform3D t = CATransform3DIdentity;
  if (strcmp(self.objCType, @encode(CATransform3D)) == 0) [self getValue:&t];
  return t;
}
@end
