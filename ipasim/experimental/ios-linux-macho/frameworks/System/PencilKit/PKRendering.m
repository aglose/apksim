// How each ink looks. Apple's documentation has names and a few words for them: the looks are ours.
#import "PencilKit_Private.h"

double apx_ink_opacity(PKInkType type) {
  if ([type isEqual:PKInkTypeMarker]) return 0.55;
  if ([type isEqual:PKInkTypeWatercolor]) return 0.4;
  if ([type isEqual:PKInkTypePencil]) return 0.85;
  return 1;
}
ApxInkLook apx_ink_look(PKInkType type, uint32_t seed, CGAffineTransform to) {
  double k = sqrt(fabs(to.a * to.d - to.b * to.c));
  ApxInkLook l = {.grainScale = fmax(0.5, 0.7 * k), .gx = to.tx, .gy = to.ty, .seed = seed};
  if ([type isEqual:PKInkTypePencil]) l.grain = 0.55, l.soft = 0.5;
  if ([type isEqual:PKInkTypeCrayon]) l.grain = 0.95, l.grainScale *= 1.6;
  if ([type isEqual:PKInkTypeWatercolor]) l.soft = 0.6, l.grain = 0.15, l.grainScale *= 6;
  return l;
}
// Dark where it was light, with the same hue: what is black on white becomes white on black.
static UIColor *turned(UIColor *color) {
  CGFloat r, g, b, a;
  if (![color getRed:&r green:&g blue:&b alpha:&a]) return color;
  double shift = 1 - fmax(r, fmax(g, b)) - fmin(r, fmin(g, b));
  return [UIColor colorWithRed:r + shift green:g + shift blue:b + shift alpha:a];
}
void apx_ink_color(PKInk *ink, BOOL dark, double rgba[4]) {
  CGFloat c[4] = {0, 0, 0, 1};
  UIColor *color = dark ? turned(ink.color) : ink.color;
  [color getRed:&c[0] green:&c[1] blue:&c[2] alpha:&c[3]];
  double k = apx_ink_opacity(ink.inkType);
  for (int i = 0; i < 4; i++) rgba[i] = fmin(1, fmax(0, c[i])) * (i == 3 ? k : 1);
}
UIColor *apx_ink_turned(UIColor *color) { return turned(color); }

void apx_ink_curve(ApxInkMask *m, const ApxPoint *p, NSUInteger n, double u, double v, CGAffineTransform to, const ApxInkLook *look) {
  if (!n) return;
  double k = sqrt(fabs(to.a * to.d - to.b * to.c)), turn = atan2(to.b, to.a);
  ApxInkDot (^dot)(double) = ^(double at) {
    ApxPoint q = apx_point_at(p, n, at);
    CGPoint c = CGPointApplyAffineTransform(CGPointMake(q.x, q.y), to);
    return (ApxInkDot){c.x, c.y, q.w * k, q.h * k, q.azimuth + turn, q.opacity};
  };
  if (n == 1) {
    apx_ink_line(m, dot(0), dot(0), look);
    return;
  }
  ApxInkDot from = dot(u);
  for (double at = u; at < v;) {
    double end = fmin(v, floor(at) + 1);
    ApxInkDot to = dot(end), middle = dot((at + end) / 2);
    double length = hypot(middle.x - from.x, middle.y - from.y) + hypot(to.x - middle.x, to.y - middle.y);
    // A straight one needs no steps, a bent one so many that nobody sees them.
    double bend = hypot(middle.x - (from.x + to.x) / 2, middle.y - (from.y + to.y) / 2);
    int steps = bend < 0.1 ? 1 : (int)fmin(fmin(24, length), ceil(sqrt(bend / 0.1)) + 1);
    for (int i = 1; i <= steps; i++) {
      ApxInkDot next = i == steps ? to : dot(at + (end - at) * i / steps);
      apx_ink_line(m, from, next, look);
      from = next;
    }
    at = end;
  }
}

static void cut(ApxInkMask *m, UIBezierPath *path, CGAffineTransform to) {
  int w = m->x1 - m->x0, h = m->y1 - m->y0;
  CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
  CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, gray, kCGImageAlphaNone);
  CGColorSpaceRelease(gray);
  if (!c) return;
  CGContextTranslateCTM(c, 0, h);
  CGContextScaleCTM(c, 1, -1);
  CGContextTranslateCTM(c, -(m->x + m->x0), -(m->y + m->y0));
  CGContextConcatCTM(c, to);
  CGContextSetGrayFillColor(c, 1, 1);
  CGContextAddPath(c, path.CGPath);
  if (path.usesEvenOddFillRule) CGContextEOFillPath(c);
  else CGContextFillPath(c);
  const uint8_t *from = CGBitmapContextGetData(c);
  size_t row = CGBitmapContextGetBytesPerRow(c);
  for (int y = 0; y < h; y++) {
    uint8_t *a = &m->a[(size_t)(y + m->y0) * m->w + m->x0];
    for (int x = 0; x < w; x++) a[x] = a[x] * from[y * row + x] / 255;
  }
  CGContextRelease(c);
}

void apx_stroke_over(PKStroke *s, uint8_t *bgra, ApxInkMask *m, CGAffineTransform to, BOOL dark) {
  CGRect b = s.renderBounds;
  if (CGRectIsNull(b)) return;
  b = CGRectInset(CGRectApplyAffineTransform(b, to), -2, -2);
  if (!CGRectIntersectsRect(b, CGRectMake(m->x, m->y, m->w, m->h))) return;
  CGAffineTransform own = CGAffineTransformConcat(s.transform, to);
  ApxInkLook look = apx_ink_look(s.ink.inkType, s.randomSeed, own);
  double rgba[4];
  apx_ink_color(s.ink, dark, rgba);
  NSUInteger n = s.path.count;
  apx_ink_curve(m, s.path._apxPoints, n, 0, n ? n - 1 : 0, own, &look);
  if (m->x1 <= m->x0) return;
  if (s.mask) cut(m, s.mask, own);
  apx_ink_over(bgra, m, rgba);
  for (int y = m->y0; y < m->y1; y++) memset(&m->a[(size_t)y * m->w + m->x0], 0, m->x1 - m->x0);
  m->x0 = m->x1 = m->y0 = m->y1 = 0;
}

CGImageRef apx_ink_image(uint8_t *bgra, int w, int h) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(bgra, w, h, 8, w * 4, rgb, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(rgb);
  CGImageRef image = c ? CGBitmapContextCreateImage(c) : NULL;
  CGContextRelease(c);
  return image;
}
