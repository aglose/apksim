#import "check.h"
#import <UIKit/UIBezierPath.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIGraphics.h>

static void geometry(void) {
  CGRect r = CGRectMake(10, 20, 30, 40);
  RECT(CGRectIntersection(r, CGRectMake(20, 10, 100, 20)), 20, 20, 20, 10, 0, "CGRectIntersection");
  CHECK(CGRectIsNull(CGRectIntersection(r, CGRectMake(100, 100, 1, 1))), "CGRectIntersection apart", "not null");
  RECT(CGRectUnion(r, CGRectMake(0, 0, 5, 5)), 0, 0, 40, 60, 0, "CGRectUnion");
  RECT(CGRectUnion(CGRectNull, r), 10, 20, 30, 40, 0, "CGRectUnion null");
  RECT(CGRectInset(r, 5, 10), 15, 30, 20, 20, 0, "CGRectInset");
  CHECK(CGRectIsNull(CGRectInset(r, 16, 0)), "CGRectInset too far", "not null");
  RECT(CGRectIntegral(CGRectMake(0.5, 0.5, 1, 1)), 0, 0, 2, 2, 0, "CGRectIntegral");
  RECT(CGRectStandardize(CGRectMake(10, 10, -5, -6)), 5, 4, 5, 6, 0, "CGRectStandardize");
  CHECK(CGRectContainsPoint(r, CGPointMake(10, 20)) && !CGRectContainsPoint(r, CGPointMake(40, 20)),
        "CGRectContainsPoint", "edges");
  CHECK(CGRectIntersectsRect(r, r) && !CGRectIntersectsRect(r, CGRectMake(40, 20, 5, 5)), "CGRectIntersectsRect",
        "touching rects");
  CHECK(CGRectContainsRect(r, CGRectNull) && !CGRectContainsRect(CGRectNull, r) && CGRectContainsRect(r, CGRectMake(40, 60, 0, 0)) &&
            !CGRectContainsRect(r, CGRectMake(50, 20, 0, 0)), "CGRectContainsRect", "null or empty ones");
  int outside = 0;
  for (int i = 1; i < 1000; i++) {  // the far edges, rounded, are no reason to be outside
    CGRect inner = CGRectMake(i / 7.0, i / 11.0, i / 13.0, i / 17.0);
    outside += !CGRectContainsRect(CGRectInset(inner, -0.1, -0.1), inner) || CGRectContainsRect(CGRectInset(inner, 0.01, 0.01), inner);
  }
  CHECK(!outside, "CGRectContainsRect of fractions", "%d of 999 are wrong", outside);
  CHECK(CGRectEqualToRect(CGRectMake(5, 5, -5, -5), CGRectMake(0, 0, 5, 5)), "CGRectEqualToRect",
        "standardised rects are equal");
  CHECK(CGRectIsEmpty(CGRectMake(1, 1, 0, 5)) && CGRectIsEmpty(CGRectNull), "CGRectIsEmpty", "wrong");
  CGRect slice, rest;
  CGRectDivide(r, &slice, &rest, 10, CGRectMaxXEdge);
  RECT(slice, 30, 20, 10, 40, 0, "CGRectDivide slice");
  RECT(rest, 10, 20, 20, 40, 0, "CGRectDivide remainder");

  CGAffineTransform t = CGAffineTransformScale(CGAffineTransformMakeTranslation(10, 20), 2, 3);
  CGPoint p = CGPointApplyAffineTransform(CGPointMake(1, 1), t);
  CHECK(p.x == 12 && p.y == 23, "CGAffineTransformScale", "scales first: got %g %g", p.x, p.y);
  p = CGPointApplyAffineTransform(p, CGAffineTransformInvert(t));
  CHECK(fabs(p.x - 1) < 1e-9 && fabs(p.y - 1) < 1e-9, "CGAffineTransformInvert", "got %g %g", p.x, p.y);
  p = CGPointApplyAffineTransform(CGPointMake(1, 0), CGAffineTransformMakeRotation(M_PI_2));
  CHECK(fabs(p.x) < 1e-9 && fabs(p.y - 1) < 1e-9, "CGAffineTransformMakeRotation", "got %g %g", p.x, p.y);
  CGAffineTransform none = CGAffineTransformMake(0, 0, 0, 0, 1, 1);
  CHECK(CGAffineTransformEqualToTransform(CGAffineTransformInvert(none), none), "CGAffineTransformInvert singular",
        "must return its argument");
  RECT(CGRectApplyAffineTransform(CGRectMake(0, 0, 2, 1), CGAffineTransformMakeRotation(M_PI_2)), -1, 0, 1, 2, 1e-9,
       "CGRectApplyAffineTransform");
  CGRect back;
  NSDictionary *d = CFBridgingRelease(CGRectCreateDictionaryRepresentation(r));
  CHECK(CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)d, &back) && CGRectEqualToRect(back, r),
        "CGRect dictionary", "%s", d.description.UTF8String);
}

static void collect(void *info, const CGPathElement *e) {
  static const char names[] = "MLQCZ";
  size_t n = strlen(info);
  ((char *)info)[n] = names[e->type];
  ((char *)info)[n + 1] = 0;
}

static void paths(void) {
  CGMutablePathRef p = CGPathCreateMutable();
  CHECK(CGPathIsEmpty(p) && CGRectIsNull(CGPathGetBoundingBox(p)), "empty path", "bounding box is not null");
  CGPathMoveToPoint(p, NULL, 0, 0);
  CGPathAddCurveToPoint(p, NULL, 0, 40, 30, 40, 30, 0);
  RECT(CGPathGetBoundingBox(p), 0, 0, 30, 40, 1e-9, "CGPathGetBoundingBox");
  RECT(CGPathGetPathBoundingBox(p), 0, 0, 30, 30, 1e-6, "CGPathGetPathBoundingBox");
  CGPathCloseSubpath(p);
  CGPathAddRect(p, NULL, CGRectMake(50, 50, 10, 10));
  char kinds[64] = "";
  CGPathApply(p, kinds, collect);
  CHECK(!strcmp(kinds, "MCZMLLLZ"), "CGPathApply", "%s", kinds);
  CHECK(CGPathContainsPoint(p, NULL, CGPointMake(15, 10), false) &&
            !CGPathContainsPoint(p, NULL, CGPointMake(15, 35), false),
        "CGPathContainsPoint", "curve");
  CGMutablePathRef copy = CGPathCreateMutableCopy(p);
  CHECK(CGPathEqualToPath(p, copy), "CGPathEqualToPath", "copy differs");
  CGPathAddLineToPoint(copy, NULL, 1, 1);
  CHECK(!CGPathEqualToPath(p, copy), "CGPathEqualToPath", "a longer path is equal");
  CGPathRelease(copy);
  CGPathRelease(p);

  p = CGPathCreateMutable();
  CGPathAddRect(p, NULL, CGRectMake(0, 0, 30, 30));
  CGPathAddRect(p, NULL, CGRectMake(10, 10, 10, 10));
  CHECK(CGPathContainsPoint(p, NULL, CGPointMake(15, 15), false) &&
            !CGPathContainsPoint(p, NULL, CGPointMake(15, 15), true),
        "even-odd", "hole");
  CHECK(!CGPathIsRect(p, NULL), "CGPathIsRect", "two rectangles");
  CGPathRelease(p);

  CGPathRef e = CGPathCreateWithEllipseInRect(CGRectMake(0, 0, 20, 10), NULL);
  RECT(CGPathGetPathBoundingBox(e), 0, 0, 20, 10, 1e-6, "ellipse bounds");
  CHECK(!CGPathContainsPoint(e, NULL, CGPointMake(1, 1), false), "ellipse corner", "inside");
  CGPathRelease(e);
  CGPathRef rounded = CGPathCreateWithRoundedRect(CGRectMake(0, 0, 40, 20), 10, 10, NULL);
  RECT(CGPathGetPathBoundingBox(rounded), 0, 0, 40, 20, 1e-6, "rounded rect bounds");
  CHECK(!CGPathContainsPoint(rounded, NULL, CGPointMake(1, 1), false) &&
            CGPathContainsPoint(rounded, NULL, CGPointMake(5, 5), false),
        "rounded rect corner", "wrong");
  CGPathRelease(rounded);

  p = CGPathCreateMutable();
  CGPathAddArc(p, NULL, 0, 0, 10, 0, M_PI_2, false);  // the short way in y-up space: the first quadrant
  RECT(CGPathGetPathBoundingBox(p), 0, 0, 10, 10, 1e-3, "CGPathAddArc counterclockwise");
  CGPathRelease(p);
  p = CGPathCreateMutable();
  CGPathAddArc(p, NULL, 0, 0, 10, 0, M_PI_2, true);
  RECT(CGPathGetPathBoundingBox(p), -10, -10, 20, 20, 1e-3, "CGPathAddArc clockwise");
  CGPathRelease(p);
  p = CGPathCreateMutable();
  CGPathMoveToPoint(p, NULL, 0, 0);
  CGPathAddArcToPoint(p, NULL, 20, 0, 20, 20, 5);
  CGPoint end = CGPathGetCurrentPoint(p);
  CHECK(fabs(end.x - 20) < 1e-6 && fabs(end.y - 5) < 1e-6, "CGPathAddArcToPoint", "ends at %g %g", end.x, end.y);
  CGPathRelease(p);

  UIBezierPath *b = [UIBezierPath bezierPathWithArcCenter:CGPointZero
                                                   radius:10
                                               startAngle:0
                                                 endAngle:M_PI_2
                                                clockwise:YES];
  RECT(b.bounds, 0, 0, 10, 10, 1e-3, "UIBezierPath arc clockwise");
  CHECK(fabs(b.currentPoint.x) < 1e-6 && fabs(b.currentPoint.y - 10) < 1e-6, "UIBezierPath.currentPoint", "%g %g",
        b.currentPoint.x, b.currentPoint.y);
  b = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 40, 40)
                            byRoundingCorners:UIRectCornerTopLeft
                                  cornerRadii:CGSizeMake(20, 20)];
  CHECK(![b containsPoint:CGPointMake(2, 2)] && [b containsPoint:CGPointMake(38, 2)] &&
            [b containsPoint:CGPointMake(2, 38)],
        "byRoundingCorners", "wrong corner");
  b = [UIBezierPath bezierPath];
  [b moveToPoint:CGPointMake(1, 2)];
  [b addLineToPoint:CGPointMake(5, 6)];
  UIBezierPath *other = [b bezierPathByReversingPath];
  CHECK(other.currentPoint.x == 1 && other.currentPoint.y == 2, "bezierPathByReversingPath", "ends at %g %g",
        other.currentPoint.x, other.currentPoint.y);
  [b applyTransform:CGAffineTransformMakeScale(2, 2)];
  RECT(b.bounds, 2, 4, 8, 8, 1e-9, "applyTransform:");
  CHECK(b.lineWidth == 1 && b.miterLimit == 10 && b.lineCapStyle == kCGLineCapButt, "UIBezierPath defaults", "wrong");
}

static void drawing(void) {
  CGContextRef c = bitmap(20, 20);
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 10, 5));
  PIXEL(at(c, 2, 18), 255, 0, 0, 255, 0, "y up: bottom left");
  PIXEL(at(c, 2, 2), 0, 0, 0, 0, 0, "y up: top left");
  const uint8_t *raw = CGBitmapContextGetData(c);
  CHECK(raw[19 * 80] == 255 && raw[19 * 80 + 1] == 0 && raw[19 * 80 + 3] == 255, "RGBA order", "%d %d %d %d",
        raw[19 * 80], raw[19 * 80 + 1], raw[19 * 80 + 2], raw[19 * 80 + 3]);
  CGContextClearRect(c, CGRectMake(0, 0, 5, 5));
  PIXEL(at(c, 2, 18), 0, 0, 0, 0, 0, "CGContextClearRect");
  CGContextSetRGBFillColor(c, 0, 0, 1, 0.5);
  CGContextFillRect(c, CGRectMake(5, 0, 5, 5));
  PIXEL(at(c, 7, 18), 128, 0, 128, 255, 1, "source over");
  CGContextFillRect(c, CGRectMake(12, 10, 0.5, 10));
  NEAR(at(c, 12, 5).a, 64, 2, "half a pixel, half transparent");

  CGContextSaveGState(c);
  CGContextTranslateCTM(c, 10, 10);
  CGContextScaleCTM(c, 2, 2);
  RECT(CGContextGetClipBoundingBox(c), -5, -5, 10, 10, 1e-9, "CGContextGetClipBoundingBox");
  CGContextClipToRect(c, CGRectMake(0, 0, 2, 2));
  CGContextSetRGBFillColor(c, 0, 1, 0, 1);
  CGContextFillRect(c, CGRectMake(-5, -5, 10, 10));
  CGContextRestoreGState(c);
  PIXEL(at(c, 11, 8), 0, 255, 0, 255, 0, "clip inside");
  PIXEL(at(c, 15, 8), 0, 0, 0, 0, 0, "clip outside");
  CGAffineTransform m = CGContextGetCTM(c);
  CHECK(CGAffineTransformIsIdentity(m), "restore CTM", "%g %g %g %g %g %g", m.a, m.b, m.c, m.d, m.tx, m.ty);
  CGContextRelease(c);

  c = bitmap(20, 20);
  CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
  CGContextSetLineWidth(c, 2);
  CGContextStrokeRect(c, CGRectMake(5, 5, 10, 10));
  CHECK(at(c, 4, 10).a == 255 && at(c, 5, 10).a == 255 && at(c, 6, 10).a == 0 && at(c, 3, 10).a == 0, "stroke width",
        "%d %d %d", at(c, 4, 10).a, at(c, 5, 10).a, at(c, 6, 10).a);
  CGFloat dash[] = {4, 2};
  CGContextSetLineDash(c, 0, dash, 2);
  CGContextMoveToPoint(c, 0, 19);
  CGContextAddLineToPoint(c, 20, 19);
  CGContextStrokePath(c);
  CHECK(at(c, 1, 1).a == 255 && at(c, 4, 1).a == 0 && at(c, 5, 1).a == 0 && at(c, 6, 1).a == 255, "dash", "%d %d %d",
        at(c, 1, 1).a, at(c, 4, 1).a, at(c, 6, 1).a);
  CHECK(CGContextIsPathEmpty(c), "stroke ends the path", "path is still there");
  CGContextRelease(c);

  c = bitmap(30, 30);
  CGContextAddRect(c, CGRectMake(0, 0, 30, 30));
  CGContextAddRect(c, CGRectMake(10, 10, 10, 10));
  CGContextEOFillPath(c);
  CHECK(at(c, 5, 5).a == 255 && at(c, 15, 15).a == 0, "EOFill", "%d %d", at(c, 5, 5).a, at(c, 15, 15).a);
  CGContextRelease(c);
}

static void not_numbers(void) {  // a matrix with one draws nothing, and does no harm to what comes after it
  CGContextRef c = bitmap(8, 8);
  for (int i = 0; i < 2; i++) {
    CGContextSaveGState(c);
    CGContextConcatCTM(c, i ? CGAffineTransformMake(1, 0, 0, 1, INFINITY, 0) : CGAffineTransformMake(NAN, 0, 0, 1, 0, 0));
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextFillRect(c, CGRectMake(0, 0, 8, 8));
    CGContextRestoreGState(c);
    PIXEL(at(c, 4, 4), 0, 0, 0, 0, 0, i ? "a matrix with an infinity" : "a matrix with a NaN");
  }
  CGContextSetRGBFillColor(c, 0, 1, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 8, 8));
  PIXEL(at(c, 4, 4), 0, 255, 0, 255, 0, "after such a matrix");
  CGContextRelease(c);
}

static Px blend(CGBlendMode mode, CGFloat r, CGFloat a) {
  CGContextRef c = bitmap(2, 2);
  CGContextSetRGBFillColor(c, 0.5, 0.5, 0.5, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 1, 2));
  CGContextSetBlendMode(c, mode);
  CGContextSetRGBFillColor(c, r, 0, 0, a);
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  Px p = at(c, 0, 0);
  CGContextRelease(c);
  return p;
}
static void blending(void) {
  PIXEL(blend(kCGBlendModeMultiply, 1, 1), 128, 0, 0, 255, 1, "multiply");
  PIXEL(blend(kCGBlendModeScreen, 1, 1), 255, 128, 128, 255, 1, "screen");
  PIXEL(blend(kCGBlendModeDarken, 1, 1), 128, 0, 0, 255, 1, "darken");
  PIXEL(blend(kCGBlendModeCopy, 1, 0.5), 255, 0, 0, 128, 2, "copy");
  PIXEL(blend(kCGBlendModeClear, 1, 1), 0, 0, 0, 0, 0, "clear");
  PIXEL(blend(kCGBlendModeDestinationOut, 1, 0.5), 128, 128, 128, 128, 2, "destination out");
  PIXEL(blend(kCGBlendModeSourceIn, 1, 1), 255, 0, 0, 255, 1, "source in");
  PIXEL(blend(kCGBlendModeDifference, 1, 1), 128, 128, 128, 255, 1, "difference");

  CGContextRef c = bitmap(10, 10);  // a layer is composed as one picture
  CGContextSetAlpha(c, 0.5);
  CGContextBeginTransparencyLayer(c, NULL);
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 10, 10));
  CGContextSetRGBFillColor(c, 0, 0, 1, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 5, 10));
  CGContextEndTransparencyLayer(c);
  PIXEL(at(c, 2, 2), 0, 0, 255, 128, 2, "transparency layer");
  CGContextRelease(c);
}

static void gradients_and_shadows(void) {
  CGContextRef c = bitmap(100, 10);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGFloat parts[] = {1, 0, 0, 1, 0, 0, 1, 1};
  CGGradientRef g = CGGradientCreateWithColorComponents(rgb, parts, NULL, 2);
  CGContextDrawLinearGradient(c, g, CGPointMake(20, 0), CGPointMake(80, 0), 0);
  CHECK(at(c, 10, 5).a == 0 && at(c, 90, 5).a == 0, "gradient without options",
        "drawn before the start or after the end");
  PIXEL(at(c, 50, 5), 126, 0, 129, 255, 3, "gradient middle");
  CGContextDrawLinearGradient(c, g, CGPointMake(20, 0), CGPointMake(80, 0),
                              kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
  PIXEL(at(c, 10, 5), 255, 0, 0, 255, 0, "gradient before start");
  PIXEL(at(c, 90, 5), 0, 0, 255, 255, 0, "gradient after end");
  CGGradientRelease(g);
  NSArray *colors =
      @[ (__bridge id)[UIColor whiteColor].CGColor, (__bridge id)[UIColor blackColor].CGColor ];  // gray to gray
  g = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, (CGFloat[]){0, 1});
  CGContextClearRect(c, CGRectMake(0, 0, 100, 10));
  CGContextDrawRadialGradient(c, g, CGPointMake(50, 5), 0, CGPointMake(50, 5), 20, 0);
  NEAR(at(c, 50, 5).r, 250, 8, "radial gradient centre");
  NEAR(at(c, 60, 5).r, 127, 12, "radial gradient half way");
  CHECK(at(c, 75, 5).a == 0, "radial gradient outside", "drawn");
  CGGradientRelease(g);
  CGColorSpaceRelease(rgb);
  CGContextRelease(c);

  UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 1);
  c = UIGraphicsGetCurrentContext();
  CGContextSetShadowWithColor(c, CGSizeMake(10, 10), 0, [UIColor blueColor].CGColor);
  [[UIColor redColor] setFill];
  UIRectFillUsingBlendMode(CGRectMake(5, 5, 10, 10), kCGBlendModeNormal);
  CGImageRef shot = CGBitmapContextCreateImage(c);
  PIXEL(pixel(shot, 7, 7), 255, 0, 0, 255, 0, "shadow: the shape");
  PIXEL(pixel(shot, 20, 20), 0, 0, 255, 255, 0, "shadow: down and right in UIKit");
  PIXEL(pixel(shot, 28, 28), 0, 0, 0, 0, 0, "shadow: nothing beyond");
  CGImageRelease(shot);
  UIGraphicsEndImageContext();
}

// Numbers from the simulator (iOS 26): two pixels enlarged to 40, and four to 32, where each place is on the border of two steps.
static void enlarged(void) {
  static const uint8_t two[40] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 15, 15, 31, 31, 63, 63, 63, 127, 128, 192, 192, 192, 224, 224, 240, 240,
                                  240, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255},
                       four[32] = {0, 0, 0, 0, 15, 31, 63, 127, 192, 224, 240, 255, 240, 224, 192, 128, 63, 31, 15, 0, 15, 31, 63, 127, 192, 224,
                                   240, 255, 255, 255, 255, 255};
  for (int i = 0; i < 2; i++) {
    int n = i ? 4 : 2, w = i ? 32 : 40, wrong = 0;
    CGContextRef small = bitmap(n, 1), c = bitmap(w, 4);
    CGContextSetRGBFillColor(small, 0, 0, 0, 1);
    CGContextFillRect(small, CGRectMake(0, 0, n, 1));
    CGContextSetRGBFillColor(small, 1, 1, 1, 1);
    for (int x = 1; x < n; x += 2) CGContextFillRect(small, CGRectMake(x, 0, 1, 1));
    CGImageRef image = CGBitmapContextCreateImage(small);
    CGContextDrawImage(c, CGRectMake(0, 0, w, 4), image);
    for (int x = 0; x < w; x++) wrong += abs(at(c, x, 2).r - (i ? four : two)[x]) > 2;
    CHECK(!wrong, i ? "four pixels enlarged" : "two pixels enlarged", "%d of %d differ", wrong, w);
    CGImageRelease(image);
    CGContextRelease(small);
    CGContextRelease(c);
  }
}

static void images_in_cg(void) {
  enlarged();
  // 2 x 2, top row red green, bottom row blue white
  uint8_t bytes[] = {255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGDataProviderRef data =
      CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:bytes length:sizeof bytes]);
  CGImageRef image = CGImageCreate(2, 2, 8, 32, 8, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast, data, NULL, false,
                                   kCGRenderingIntentDefault);
  CHECK(CGImageGetWidth(image) == 2 && CGImageGetBytesPerRow(image) == 8 &&
            CGImageGetAlphaInfo(image) == kCGImageAlphaPremultipliedLast,
        "CGImage properties", "wrong");
  CGContextRef c = bitmap(20, 20);
  CGContextSetInterpolationQuality(c, kCGInterpolationNone);
  CGContextDrawImage(c, CGRectMake(0, 0, 20, 20), image);
  PIXEL(at(c, 5, 5), 255, 0, 0, 255, 0, "image upright: top left");
  PIXEL(at(c, 15, 5), 0, 255, 0, 255, 0, "image upright: top right");
  PIXEL(at(c, 5, 15), 0, 0, 255, 255, 0, "image upright: bottom left");
  CGImageRef part = CGImageCreateWithImageInRect(image, CGRectMake(1, 0, 1, 1));
  CHECK(CGImageGetWidth(part) == 1 && CGImageGetHeight(part) == 1, "CGImageCreateWithImageInRect", "size");
  PIXEL(pixel(part, 0, 0), 0, 255, 0, 255, 0, "CGImageCreateWithImageInRect pixel");
  CHECK(!CGImageCreateWithImageInRect(image, CGRectMake(5, 5, 1, 1)), "CGImageCreateWithImageInRect outside",
        "not NULL");
  NSData *copy = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
  CHECK(copy.length == 16 && !memcmp(copy.bytes, bytes, 16), "CGDataProviderCopyData", "%lu bytes",
        (unsigned long)copy.length);
  // Two pixels of a palette, the first a fifth opaque: the bytes of a file are what is in it, not what a premultiplied
  // image has left of that.
  NSString *file = @"iVBORw0KGgoAAAANSUhEUgAAAAIAAAABAQMAAADO7O3JAAAABlBMVEXIZDIBAgPEsZ2+AAAAAnRSTlMy/7bhdsQA"
                    "AAAKSURBVHicY3AAAABCAEEpN/TvAAAAAElFTkSuQmCC";
  NSData *png = [[NSData alloc] initWithBase64EncodedString:file options:0];
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)png);
  CGImageRef clear = CGImageCreateWithPNGDataProvider(from, NULL, false, kCGRenderingIntentDefault);
  copy = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(clear)));
  CHECK(CGImageGetAlphaInfo(clear) == kCGImageAlphaLast && copy.length == 8 &&
            !memcmp(copy.bytes, (uint8_t[]){200, 100, 50, 50, 1, 2, 3, 255}, 8),
        "the bytes of a PNG", "%s", copy.description.UTF8String);
  CGImageRelease(clear);
  CGDataProviderRelease(from);

  // a snapshot does not change with the context
  CGImageRef shot = CGBitmapContextCreateImage(c);
  CGContextClearRect(c, CGRectMake(0, 0, 20, 20));
  PIXEL(pixel(shot, 5, 5), 255, 0, 0, 255, 0, "CGBitmapContextCreateImage is a copy");
  CGImageRelease(shot);

  // an image mask: 0 paints, 1 does not
  uint8_t mask[] = {0, 255};
  CGDataProviderRef md = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:mask length:2]);
  CGImageRef m = CGImageMaskCreate(2, 1, 8, 8, 2, md, NULL, false);
  CGContextSaveGState(c);
  CGContextClipToMask(c, CGRectMake(0, 0, 20, 20), m);
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 20, 20));
  CGContextRestoreGState(c);
  CHECK(at(c, 2, 10).a == 255 && at(c, 18, 10).a == 0, "CGContextClipToMask", "%d %d", at(c, 2, 10).a, at(c, 18, 10).a);
  CGContextClearRect(c, CGRectMake(0, 0, 20, 20));
  CGImageRef masked = CGImageCreateWithMask(image, m);
  CGContextDrawImage(c, CGRectMake(0, 0, 20, 20), masked);
  CHECK(at(c, 2, 5).a == 255 && at(c, 18, 5).a == 0, "CGImageCreateWithMask", "%d %d", at(c, 2, 5).a, at(c, 18, 5).a);
  CGImageRelease(masked);
  CGImageRelease(m);
  CGDataProviderRelease(md);
  CGContextRelease(c);

  // a part of an image mask has bytes of its own, one a pixel, that say the same as the whole one's
  uint8_t coarse[4 * 3], fine[3] = {0x0F, 0xA5, 0xF0};
  for (int i = 0; i < 12; i++) coarse[i] = i * 20;
  md = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:coarse length:12]);
  m = CGImageMaskCreate(4, 3, 8, 8, 4, md, NULL, false);
  masked = CGImageCreateWithImageInRect(m, CGRectMake(1, 1, 2, 2));
  copy = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(masked)));
  CHECK(CGImageIsMask(masked) && CGImageGetBytesPerRow(masked) == 2, "part of an image mask",
        "mask %d, %zu bytes a row", CGImageIsMask(masked), CGImageGetBytesPerRow(masked));
  SAME(copy, ([NSData dataWithBytes:(uint8_t[]){100, 120, 180, 200} length:4]), "bytes of a part of an image mask");
  CGImageRelease(masked);
  CGImageRelease(m);
  CGDataProviderRelease(md);
  md = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:fine length:3]);
  m = CGImageMaskCreate(8, 3, 1, 1, 1, md, NULL, false);
  masked = CGImageCreateWithImageInRect(m, CGRectMake(2, 0, 4, 2));
  copy = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(masked)));
  CHECK(CGImageGetBitsPerPixel(masked) == 8 && CGImageGetBitsPerComponent(masked) == 8 &&
            CGImageGetBytesPerRow(masked) == 4,
        "part of a mask of bits", "%zu bits a pixel, %zu bytes a row", CGImageGetBitsPerPixel(masked),
        CGImageGetBytesPerRow(masked));
  SAME(copy, ([NSData dataWithBytes:(uint8_t[]){0, 0, 255, 255, 255, 0, 0, 255} length:8]),
       "bytes of a part of a mask of bits");
  CGImageRelease(masked);
  CGImageRelease(m);
  CGDataProviderRelease(md);

  // a part of a CMYK image, whose pixels have four bytes too, is RGB
  uint8_t ink[] = {0, 255, 255, 0, 255, 0, 255, 0};
  CGColorSpaceRef cmyk = CGColorSpaceCreateDeviceCMYK();
  md = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:ink length:8]);
  m = CGImageCreate(2, 1, 8, 32, 8, cmyk, (CGBitmapInfo)kCGImageAlphaNone, md, NULL, false, kCGRenderingIntentDefault);
  masked = CGImageCreateWithImageInRect(m, CGRectMake(1, 0, 1, 1));
  copy = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(masked)));
  CHECK(CGColorSpaceGetModel(CGImageGetColorSpace(masked)) == kCGColorSpaceModelRGB, "part of a CMYK image",
        "colour space model %d", CGColorSpaceGetModel(CGImageGetColorSpace(masked)));
  SAME(copy, ([NSData dataWithBytes:(uint8_t[]){0, 255, 0, 255} length:4]), "bytes of a part of a CMYK image");
  CGImageRelease(masked);
  CGImageRelease(m);
  CGDataProviderRelease(md);
  CGColorSpaceRelease(cmyk);

  // other formats
  uint32_t argb[4] = {0};
  c = CGBitmapContextCreate(argb, 2, 2, 8, 8, rgb,
                            kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little);
  CGContextSetRGBFillColor(c, 1, 0.5, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  CHECK(argb[0] == 0xFFFF8000 || argb[0] == 0xFFFF7F00, "BGRA memory", "%08x", argb[0]);
  CGContextRelease(c);
  uint8_t gray[4] = {0};
  CGColorSpaceRef g = CGColorSpaceCreateDeviceGray();
  c = CGBitmapContextCreate(gray, 2, 2, 8, 2, g, (CGBitmapInfo)kCGImageAlphaNone);
  CGContextSetGrayFillColor(c, 0.5, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 1, 2));
  CHECK(abs(gray[0] - 128) <= 1 && gray[1] == 0, "gray bitmap", "%d %d", gray[0], gray[1]);
  CGContextRelease(c);
  uint8_t alpha[4] = {0};
  c = CGBitmapContextCreate(alpha, 2, 2, 8, 2, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
  CGContextSetGrayFillColor(c, 0, 0.5);
  CGContextFillRect(c, CGRectMake(0, 0, 1, 2));
  CHECK(abs(alpha[0] - 128) <= 1 && alpha[1] == 0, "alpha-only bitmap", "%d %d", alpha[0], alpha[1]);
  CGContextRelease(c);
  CHECK(!CGBitmapContextCreate(NULL, 2, 2, 8, 3, rgb, kCGImageAlphaPremultipliedLast), "bytes per row too small",
        "a context");
  CGColorSpaceRelease(g);
  CGImageRelease(part);
  CGImageRelease(image);
  CGDataProviderRelease(data);
  CGColorSpaceRelease(rgb);
}

static bool freed;
static void on_free(void *info, const void *data, size_t size) { freed = true; }
static void memory(void) {
  static uint8_t bytes[4] = {1, 2, 3, 255};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  @autoreleasepool {
    CGDataProviderRef p = CGDataProviderCreateWithData(NULL, bytes, 4, on_free);
    CGImageRef i =
        CGImageCreate(1, 1, 8, 32, 4, rgb, (CGBitmapInfo)kCGImageAlphaLast, p, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(p);
    CHECK(!freed, "provider kept by its image", "freed");
    @autoreleasepool {
      id object = (__bridge id)i;
      NSArray *list = @[ object ];
      CGImageRelease(i);
      CHECK(CGImageGetWidth((__bridge CGImageRef)list[0]) == 1, "CGImage in an NSArray", "gone");
      CHECK(CFGetTypeID((__bridge CFTypeRef)list[0]) == CGImageGetTypeID(), "CFGetTypeID", "%lu",
            (unsigned long)CFGetTypeID((__bridge CFTypeRef)list[0]));
    }
  }
  CHECK(freed, "release callback", "not called");
  CGColorRef red = CGColorCreate(rgb, (CGFloat[]){1, 0, 0, 1}), also = [UIColor redColor].CGColor;
  CHECK(CFGetTypeID(red) == CGColorGetTypeID() && CFGetTypeID(also) == CGColorGetTypeID(), "CGColorGetTypeID", "wrong");
  CGColorRelease(red);
  CGColorSpaceRelease(rgb);
}

static void antialiasing(void) {
  // A diagonal bisects the top left pixel (128 on Quartz, 136 on cairo). Without smoothing either side may own it.
  for (int clip = 0; clip <= 1; clip++) {
    for (int test = 0; test < 5; test++) {
      CGContextRef c = bitmap(4, 4);
      if (test == 1) {
        CGContextSetAllowsAntialiasing(c, false);
        CGContextSetShouldAntialias(c, true);
      } else if (test == 2) {
        CGContextSetShouldAntialias(c, false);
        CGContextSetAllowsAntialiasing(c, true);
      } else if (test >= 3) {
        CGContextSaveGState(c);
        if (test == 3) CGContextSetAllowsAntialiasing(c, false);
        else CGContextSetShouldAntialias(c, false);
        CGContextRestoreGState(c);
      }
      CGContextMoveToPoint(c, 0, 0);
      CGContextAddLineToPoint(c, 4, 0);
      CGContextAddLineToPoint(c, 0, 4);
      CGContextClosePath(c);
      if (clip) {
        CGContextClip(c);
        CGContextFillRect(c, CGRectMake(0, 0, 4, 4));
      } else {
        CGContextFillPath(c);
      }
      int a = at(c, 0, 0).a;
      CHECK((test == 0 || test == 4) ? abs(a - 128) <= 10 : (a == 0 || a == 255),
            "diagonal antialiasing", "clip %d case %d alpha %d", clip, test, a);
      CHECK(at(c, 0, 3).a == 255 && at(c, 3, 0).a == 0, "diagonal coverage", "clip %d case %d", clip, test);
      CGContextRelease(c);
    }
  }
}

static void tile(void *info, CGContextRef c) {
  CGContextFillRect(c, CGRectMake(0, 0, 2, 2));
  CGContextFillRect(c, CGRectMake(1, 0, 1, 2));
  CGContextMoveToPoint(c, 2.5, 0);
  CGContextAddLineToPoint(c, 2.5, 2);
  CGContextStrokePath(c);
}

static void diagonal_tile(void *info, CGContextRef c) {
  if (info) CGContextSetShouldAntialias(c, true);
  CGContextMoveToPoint(c, 0, 0);
  CGContextAddLineToPoint(c, 4, 0);
  CGContextAddLineToPoint(c, 0, 4);
  CGContextFillPath(c);
}

static void pattern_edges(void) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(), space = CGColorSpaceCreatePattern(rgb);
  CGPatternCallbacks callbacks = {0, diagonal_tile, NULL};
  for (int override = 0; override <= 1; override++) {
    CGPatternRef pattern = CGPatternCreate(override ? &override : NULL, CGRectMake(0, 0, 4, 4),
        CGAffineTransformIdentity, 4, 4, kCGPatternTilingConstantSpacing, false, &callbacks);
    for (int veto = 0; veto <= 1; veto++) {
      CGContextRef c = bitmap(4, 4);
      if (veto) CGContextSetAllowsAntialiasing(c, false);
      else CGContextSetShouldAntialias(c, false);
      CGContextSetFillColorSpace(c, space);
      CGContextSetFillPattern(c, pattern, (CGFloat[]){1, 0, 0, 1});
      CGContextFillRect(c, CGRectMake(0, 0, 4, 4));
      int a = at(c, 0, 0).a;
      CHECK((override && !veto) ? abs(a - 128) <= 10 : (a == 0 || a == 255),
            "tile antialiasing", "override %d veto %d alpha %d", override, veto, a);
      CGContextRelease(c);
    }
    CGPatternRelease(pattern);
  }
  CGColorSpaceRelease(space);
  CGColorSpaceRelease(rgb);
}

static void pattern_alpha(void) {
  CGContextRef c = bitmap(8, 4);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(), space = CGColorSpaceCreatePattern(rgb);
  CGPatternCallbacks callbacks = {0, tile, NULL};
  CGPatternRef pattern = CGPatternCreate(NULL, CGRectMake(0, 0, 4, 2), CGAffineTransformIdentity, 4, 2,
                                         kCGPatternTilingConstantSpacing, false, &callbacks);
  CGContextSetFillColorSpace(c, space);
  CGContextSetFillPattern(c, pattern, (CGFloat[]){1, 0, 0, 0.5});
  CGContextFillRect(c, CGRectMake(0, 0, 8, 2));
  CGContextSetAlpha(c, 0.5);
  CGContextFillRect(c, CGRectMake(0, 2, 8, 2));
  for (int x = 0; x < 8; x += 4) {
    PIXEL(at(c, x, 3), 255, 0, 0, 128, 1, "uncolored tile");
    PIXEL(at(c, x, 0), 255, 0, 0, 64, 1, "uncolored tile with context alpha");
    PIXEL(at(c, x + 1, 3), 255, 0, 0, 128, 1, "overlapping fills in a tile");
    PIXEL(at(c, x + 2, 3), 255, 0, 0, 128, 1, "stroke in a tile");
    CHECK(!at(c, x + 3, 3).a, "gap between tiles", "x %d", x + 3);
  }
  CGPatternRelease(pattern);
  CGColorSpaceRelease(space);
  CGColorSpaceRelease(rgb);
  CGContextRelease(c);
}

void core_graphics(void) {
  antialiasing();
  pattern_alpha();
  pattern_edges();
  geometry();
  paths();
  drawing();
  not_numbers();
  blending();
  gradients_and_shadows();
  images_in_cg();
  memory();
}
