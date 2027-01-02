// CGContextSetTextDrawingMode with the modes that clip.
#import "check.h"
#import <CoreText/CoreText.h>

static CTLineRef line(NSString *s, CGFloat size) CF_RETURNS_RETAINED {
  NSDictionary *a = @{NSFontAttributeName : [UIFont boldSystemFontOfSize:size], (id)kCTForegroundColorFromContextAttributeName : @YES};
  return CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:s attributes:a]);
}
static void show(CGContextRef c, NSString *s, CGPoint p) {
  CTLineRef l = line(s, 60);
  CGContextSetTextPosition(c, p.x, p.y);
  CTLineDraw(l, c);
  CFRelease(l);
}
static void blue(CGContextRef c) {
  CGContextSetRGBFillColor(c, 0, 0, 1, 1);
  CGContextFillRect(c, CGRectMake(-1000, -1000, 3000, 3000));
}
static const CGRect LEFT = {{0, 0}, {100, 100}}, RIGHT = {{100, 0}, {100, 100}}, ALL = {{0, 0}, {200, 100}};

void clipped_text(void) {
  CGContextRef plain = bitmap(200, 100), c = bitmap(200, 100);
  show(plain, @"HO", CGPointMake(5, 20));
  int ink = covered(plain, ALL);
  CHECK(ink > 500, "text", "%d pixels", ink);

  CGContextSaveGState(c);
  CGContextSetTextDrawingMode(c, kCGTextClip);
  show(c, @"HO", CGPointMake(5, 20));
  CHECK(!covered(c, ALL), "kCGTextClip draws nothing", "%d pixels", covered(c, ALL));
  blue(c);
  NEAR(covered(c, ALL), ink, ink / 20 + 5, "what is drawn after the text has its shape");
  int wrong = 0;
  for (int y = 0; y < 100; y++) for (int x = 0; x < 200; x++) wrong += abs(at(c, x, y).a - at(plain, x, y).a) > 60;
  CHECK(wrong < 20, "in its place", "%d pixels differ", wrong);
  CGContextRestoreGState(c);
  blue(c);
  CHECK(covered(c, ALL) == 20000, "the clip ends with the state", "%d pixels", covered(c, ALL));
  CGContextRelease(c);

  // Filled first; two lines one after the other are one text
  c = bitmap(200, 100);
  CGContextSetTextDrawingMode(c, kCGTextFillClip);
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  show(c, @"H", CGPointMake(5, 20));
  show(c, @"H", CGPointMake(105, 20));
  NEAR(covered(c, LEFT), covered(c, RIGHT), 20, "both are filled");
  int red = covered(c, ALL);
  CGContextSetRGBFillColor(c, 0, 1, 0, 1);
  CGContextFillRect(c, ALL);
  NEAR(covered(c, ALL), red, 60, "both clip");
  CHECK(covered(c, LEFT) > 200 && covered(c, RIGHT) > 200, "the clip has both", "%d and %d", covered(c, LEFT), covered(c, RIGHT));
  CGRect box = CGContextGetClipBoundingBox(c);
  CHECK(box.origin.x > 5 && CGRectGetMaxX(box) < 200 && box.origin.y >= 18, "the clip's box", "%s", NSStringFromCGRect(box).UTF8String);
  CGContextRelease(c);

  // Stroked; the clip is the letters, not the lines
  c = bitmap(200, 100);
  CGContextSetTextDrawingMode(c, kCGTextStrokeClip);
  CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
  CGContextSetLineWidth(c, 1);
  show(c, @"H", CGPointMake(5, 20));
  int lines = covered(c, ALL);
  blue(c);
  CHECK(covered(c, ALL) > lines && covered(c, ALL) < 6000, "kCGTextStrokeClip", "%d, then %d", lines, covered(c, ALL));
  CGContextRelease(c);

  // UIKit's drawing and the old functions
  UIGraphicsImageRendererFormat *one = [UIGraphicsImageRendererFormat preferredFormat];
  one.scale = 1;
  UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(200, 100) format:one] imageWithActions:^(UIGraphicsImageRendererContext *r) {
    CGContextSetTextDrawingMode(r.CGContext, kCGTextClip);
    [@"H" drawAtPoint:CGPointMake(5, 10) withAttributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:60]}];
    [UIColor.blueColor setFill];
    UIRectFill(CGRectMake(0, 0, 200, 100));
  }];
  c = bitmap(200, 100);
  CGContextDrawImage(c, ALL, image.CGImage);
  CHECK(covered(c, ALL) > 200 && covered(c, ALL) < 3000 && !covered(c, RIGHT), "a string of UIKit clips", "%d pixels", covered(c, ALL));
  CGContextRelease(c);
  c = bitmap(200, 100);
  CGFontRef font = CGFontCreateWithFontName(CFSTR("Helvetica-Bold"));
  CGContextSetFont(c, font);
  CGContextSetFontSize(c, 60);
  CGContextSetTextDrawingMode(c, kCGTextClip);
  CGGlyph glyphs[2];
  CTFontRef ct = CTFontCreateWithGraphicsFont(font, 60, NULL, NULL);
  CTFontGetGlyphsForCharacters(ct, (UniChar[]){'H', 'E'}, glyphs, 2);
  CFRelease(ct);
  CGContextShowGlyphsAtPositions(c, glyphs, (CGPoint[]){{5, 20}, {105, 20}}, 2);
  blue(c);
  CHECK(covered(c, LEFT) > 200 && covered(c, RIGHT) > 200 && covered(c, ALL) < 6000, "glyphs clip", "%d and %d", covered(c, LEFT), covered(c, RIGHT));
  CGContextRelease(c);
  // Nothing to be seen in the text lets nothing through
  c = bitmap(200, 100);
  CGContextSetFont(c, font);
  CGFontRelease(font);
  CGContextSetTextDrawingMode(c, kCGTextClip);
  show(c, @" ", CGPointMake(5, 20));
  blue(c);
  CHECK(!covered(c, ALL), "a space clips everything away", "%d pixels", covered(c, ALL));
  CGContextRelease(c);

  // In a PDF file, written and read
  NSMutableData *file = [NSMutableData data];
  CGDataConsumerRef to = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)file);
  CGRect page = ALL;
  c = CGPDFContextCreate(to, &page, NULL);
  CGPDFContextBeginPage(c, NULL);
  CGContextSetTextDrawingMode(c, kCGTextClip);
  show(c, @"HO", CGPointMake(5, 20));
  blue(c);
  CGPDFContextEndPage(c);
  CGPDFContextClose(c);
  CGContextRelease(c);
  CGDataConsumerRelease(to);
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)file);
  CGPDFDocumentRef d = CGPDFDocumentCreateWithProvider(from);
  c = bitmap(200, 100);
  CGContextDrawPDFPage(c, CGPDFDocumentGetPage(d, 1));
  NEAR(covered(c, ALL), ink, ink / 20 + 5, "text that clips in a PDF file");
  CGContextRelease(c);
  CGPDFDocumentRelease(d);
  CGDataProviderRelease(from);
  CGContextRelease(plain);
}
