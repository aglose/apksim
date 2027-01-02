// Core Text: what stands beside annotated text, bounds of lines, and columns.
#import "Check.h"
#import <CoreText/CoreText.h>

static NSAttributedString *text(NSString *s, NSDictionary *more) {
  NSMutableDictionary *a = [@{NSFontAttributeName : [UIFont systemFontOfSize:40]} mutableCopy];
  [a addEntriesFromDictionary:more ?: @{}];
  return [[NSAttributedString alloc] initWithString:s attributes:a];
}
// The ink of what is drawn on a page of 200 by 200, y down from its top.
static CGRect ink(void (^draw)(CGContextRef c)) {
  static uint8_t p[200 * 200];
  memset(p, 0, sizeof p);
  CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
  CGContextRef c = CGBitmapContextCreate(p, 200, 200, 8, 200, gray, (CGBitmapInfo)kCGImageAlphaNone);
  CGColorSpaceRelease(gray);
  CGContextSetGrayFillColor(c, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 200, 200));
  draw(c);
  CGContextRelease(c);
  int x0 = 200, y0 = 200, x1 = 0, y1 = 0;
  for (int i = 0; i < 200 * 200; i++) if (p[i] > 100) x0 = MIN(x0, i % 200), x1 = MAX(x1, i % 200 + 1), y0 = MIN(y0, i / 200), y1 = MAX(y1, i / 200 + 1);
  return x1 > x0 ? CGRectMake(x0, y0, x1 - x0, y1 - y0) : CGRectNull;
}
static CGRect line_ink(NSAttributedString *s) {
  return ink(^(CGContextRef c) {
    CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s);
    CGContextSetTextPosition(c, 20, 100);
    CTLineDraw(l, c);
    CFRelease(l);
  });
}
static CGRect column_ink(NSAttributedString *s) {
  return ink(^(CGContextRef c) {
    CTFramesetterRef f = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)s);
    CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, 200, 200), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(f, CFRangeMake(0, 0), path, (__bridge CFDictionaryRef)@{(__bridge id)kCTFrameProgressionAttributeName : @(kCTFrameProgressionRightToLeft)});
    CTFrameDraw(frame, c);
    CFRelease(frame);
    CGPathRelease(path);
    CFRelease(f);
  });
}
static double width(NSAttributedString *s) {
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  double w = CTLineGetTypographicBounds(l, NULL, NULL, NULL);
  CFRelease(l);
  return w;
}

void columns(void) {
  NSDictionary *white = @{NSForegroundColorAttributeName : UIColor.whiteColor};
  NSAttributedString *(^noted)(CTRubyPosition) = ^(CTRubyPosition place) {
    CTRubyAnnotationRef r = CTRubyAnnotationCreateWithAttributes(kCTRubyAlignmentCenter, kCTRubyOverhangNone, place, CFSTR("HHH"), NULL);
    NSMutableDictionary *a = [white mutableCopy];
    a[(__bridge NSString *)kCTRubyAnnotationAttributeName] = CFBridgingRelease(r);
    return text(@"H", a);
  };
  double h = width(text(@"H", nil));
  CGRect plain = line_ink(text(@"H", white)), beside = line_ink(noted(kCTRubyPositionInterCharacter)), after = line_ink(noted(kCTRubyPositionInline));
  // Three small letters over each other, half as wide as one; or three as large, in the line.
  NEAR(width(noted(kCTRubyPositionInterCharacter)), h * 1.5, 1);
  NEAR(CGRectGetMaxX(beside), 20 + h * 1.5, 4);
  CHECK(CGRectGetMinY(beside) < CGRectGetMinY(plain) - 5 && CGRectGetMaxY(beside) > CGRectGetMaxY(plain) + 5);
  NEAR(width(noted(kCTRubyPositionInline)), h * 4, 0.5);
  NEAR(CGRectGetMaxX(after), 20 + h * 4, 6);
  NEAR(after.size.height, plain.size.height, 1);
  NEAR(after.origin.y, plain.origin.y, 1);

  // Bounds of a line: a leaning letter reaches out of its place.
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text(@"H", @{NSFontAttributeName : [UIFont italicSystemFontOfSize:40]}));
  CGRect place = CTLineGetBoundsWithOptions(l, 0), all = CTLineGetBoundsWithOptions(l, kCTLineBoundsIncludeLanguageExtents);
  CHECK(CGRectContainsRect(all, place) && CGRectContainsRect(all, CGRectInset(CTLineGetBoundsWithOptions(l, kCTLineBoundsUseGlyphPathBounds), .01, .01)));
  CHECK(CGRectEqualToRect(CTLineGetBoundsWithOptions(l, kCTLineBoundsUseOpticalBounds | kCTLineBoundsUseGlyphPathBounds), place));
  CFRelease(l);

  // In a column a Latin letter lies and a sign of the class U stands.
  CGRect lies = column_ink(text(@"T", white));
  CGRect across = line_ink(text(@"T", white));
  NEAR(lies.size.width, across.size.height, 1);
  NEAR(lies.size.height, across.size.width, 1);
  CGRect sign = line_ink(text(@"\u00A7", white)), stands = column_ink(text(@"\u00A7", white));
  CHECK(sign.size.height > sign.size.width + 5);
  NEAR(stands.size.width, sign.size.width, 1.5);
  NEAR(stands.size.height, sign.size.height, 1.5);
  CHECK(CGRectGetMaxX(stands) <= 200 && CGRectGetMinX(stands) > 130);
  // Each takes a square of the column, 40 points.
  CGRect two = column_ink(text(@"\u00A7\u00A7", white));
  NEAR(two.size.height - stands.size.height, 40, 1);
  CHECK(CGRectGetMidY(column_ink(text(@"\u2122", white))) < 16);  // at the top of its square, not at the bottom
  // By the attribute the same letter is turned to the left in a line, for a context that is turned.
  CGRect turned = line_ink(text(@"\u00A7", @{NSForegroundColorAttributeName : UIColor.whiteColor, (__bridge NSString *)kCTVerticalFormsAttributeName : @YES}));
  NEAR(turned.size.width, sign.size.height, 1.5);
}
