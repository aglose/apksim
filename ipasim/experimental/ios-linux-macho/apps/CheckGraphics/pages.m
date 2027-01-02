// Pages that are written as PDF, and pixels that are converted, turned and stretched by vImage.
#import "check.h"
#import <Accelerate/Accelerate.h>
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>
#include <zlib.h>

// What page n of a PDF file draws: the data of the page's stream.
static NSString *drawing(NSData *file, int n) {
  NSData *start = [@"stream\n" dataUsingEncoding:NSASCIIStringEncoding];
  for (NSUInteger from = 0; from < file.length;) {
    NSRange r = [file rangeOfData:start options:0 range:NSMakeRange(from, file.length - from)];
    if (r.location == NSNotFound) break;
    from = NSMaxRange(r);
    char text[4096] = "";
    uLongf size = sizeof text - 1;
    if (uncompress((Bytef *)text, &size, (const Bytef *)file.bytes + from, file.length - from) != Z_OK) continue;
    text[size] = 0;
    if (strstr(text, " cm") && !n--) return [NSString stringWithUTF8String:text];
  }
  return nil;
}
static int count(NSData *in, const char *what) {
  int n = 0;
  NSUInteger from = 0;
  NSData *w = [NSData dataWithBytes:what length:strlen(what)];
  for (;; n++) {
    NSRange r = [in rangeOfData:w options:0 range:NSMakeRange(from, in.length - from)];
    if (r.location == NSNotFound) return n;
    from = NSMaxRange(r);
  }
}
static void documents(void) {
  NSMutableData *data = [NSMutableData data];
  CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
  CGRect box = CGRectMake(0, 0, 300, 200);
  CGContextRef c =
      CGPDFContextCreate(consumer, &box, (__bridge CFDictionaryRef) @{(__bridge id)kCGPDFContextTitle : @"Two pages"});
  CGDataConsumerRelease(consumer);
  for (int i = 0; i < 2; i++) {
    CGPDFContextBeginPage(c, NULL);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextFillRect(c, CGRectMake(10, 10, 50, 50));
    CGPDFContextEndPage(c);
  }
  CGPDFContextClose(c);
  CGContextRelease(c);
  CHECK(data.length > 200 && !memcmp(data.bytes, "%PDF-1.", 7) && count(data, "%%EOF"), "CGPDFContext writes a file",
        "%lu bytes", (unsigned long)data.length);
  CHECK(count(data, "/Type /Page ") == 2 && count(data, "0 0 300 200"), "its pages and their size", "%d",
        count(data, "/Type /Page "));

  // Pages of different sizes, as a file of pictures has them, each with its origin at the bottom left. The file is
  // there when the context is closed.
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"pages.pdf"]];
  c = CGPDFContextCreateWithURL((__bridge CFURLRef)url, &box, NULL);
  CGRect high = CGRectMake(0, 0, 200, 400);
  for (int i = 0; i < 2; i++) {
    CGContextBeginPage(c, i ? &high : &box);
    CGContextSaveGState(c);  // never restored
    CGContextFillRect(c, CGRectMake(10, 10, 50, 50));
    CGContextTranslateCTM(c, 500, 500);
    CGContextEndPage(c);
  }
  CGPDFContextClose(c);
  NSData *file = [NSData dataWithContentsOfURL:url];
  CGContextRelease(c);
  NSString *first = drawing(file, 0), *second = drawing(file, 1);
  CHECK([first containsString:@"0 200 cm"] && [first containsString:@"10 140 50 50 re"], "a PDF page's origin", "%s",
        first.UTF8String);
  CHECK([second containsString:@"0 400 cm"] && [second containsString:@"10 340 50 50 re"],
        "that of a page of another size", "%s", second.UTF8String);

  UIGraphicsPDFRenderer *renderer = [[UIGraphicsPDFRenderer alloc] initWithBounds:CGRectMake(0, 0, 612, 792)];
  NSData *drawn = [renderer PDFDataWithActions:^(UIGraphicsPDFRendererContext *page) {
    [page beginPage];
    [@"Hello" drawAtPoint:CGPointMake(20, 20) withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:20]}];
  }];
  CHECK(count(drawn, "%PDF-1.") == 1 && count(drawn, "/Type /Page ") == 1 && count(drawn, "/Font"),
        "UIGraphicsPDFRenderer", "%lu bytes", (unsigned long)drawn.length);
  data = [NSMutableData data];
  UIGraphicsBeginPDFContextToData(data, CGRectZero, nil);
  UIGraphicsBeginPDFPage();
  CGRect page = UIGraphicsGetPDFContextBounds();
  UIGraphicsBeginPDFPageWithInfo(CGRectMake(0, 0, 100, 100), nil);
  UIRectFill(CGRectMake(5, 5, 20, 30));
  UIGraphicsEndPDFContext();
  RECT(page, 0, 0, 612, 792, 0, "a PDF page without a size is a letter");
  CHECK(count(data, "/Type /Page ") == 2, "UIGraphicsBeginPDFPage", "%d", count(data, "/Type /Page "));
  second = drawing(data, 1);
  CHECK([second containsString:@"5 5 20 30 re"], "UIKit counts from the top of every page", "%s", second.UTF8String);
}

static void glyphs(void) {
  CGFontRef font = CGFontCreateWithFontName(CFSTR("Courier"));
  CGContextRef c = bitmap(100, 40);
  CGContextSetFont(c, font);
  CGContextSetFontSize(c, 20);
  CTFontRef f = CTFontCreateWithGraphicsFont(font, 20, NULL, NULL);
  CGGlyph g[2];
  CTFontGetGlyphsForCharacters(f, (const UniChar[]){'H', 'H'}, g, 2);
  CGContextShowGlyphsAtPositions(c, g, (const CGPoint[]){{10, 10}, {60, 10}}, 2);
  int first = 0, middle = 0, second = 0;
  for (int y = 0; y < 40; y++)
    for (int x = 0; x < 100; x++)
      if (at(c, x, y).a > 100) x < 25 ? first++ : x < 60 ? middle++ : second++;
  CHECK(first > 10 && !middle && abs(first - second) < 5, "CGContextShowGlyphsAtPositions", "%d %d %d", first, middle,
        second);
  CGContextRelease(c);
  CFRelease(f);
  CGFontRelease(font);
}

static vImage_Buffer buffer(void *p, vImagePixelCount w, vImagePixelCount h) { return (vImage_Buffer){p, h, w, w * 4}; }
#define PIXELS(got, ...)                                                                                        \
  CHECK(!memcmp(got, ((uint8_t[]){__VA_ARGS__}), sizeof((uint8_t[]){__VA_ARGS__})), #got " is " #__VA_ARGS__,   \
        "%d %d %d %d %d %d %d %d", got[0], got[1], got[2], got[3], got[4], got[5], got[6], got[7])
static void pixels(void) {
  uint8_t from[8] = {128, 200, 100, 50, 255, 1, 2, 3}, to[8] = {0};
  vImage_Buffer a = buffer(from, 2, 1), b = buffer(to, 2, 1);
  vImagePremultiplyData_ARGB8888(&a, &b, 0);
  PIXELS(to, 128, 100, 50, 25, 255, 1, 2, 3);
  vImageUnpremultiplyData_ARGB8888(&b, &b, 0);
  PIXELS(to, 128, 199, 100, 50, 255, 1, 2, 3);
  vImageHorizontalReflect_ARGB8888(&a, &b, 0);
  PIXELS(to, 255, 1, 2, 3, 128, 200, 100, 50);
  a = buffer(from, 1, 2), b = buffer(to, 1, 2);
  memset(to, 0, 8);
  vImageVerticalReflect_ARGB8888(&a, &b, 0);
  PIXELS(to, 255, 1, 2, 3, 128, 200, 100, 50);
  a = buffer(from, 2, 1), b = buffer(to, 2, 1);
  // One pixel to the right; what comes from outside is the background.
  vImage_CGAffineTransform right = {1, 0, 0, 1, 1, 0};
  vImageAffineWarpCG_ARGB8888(&a, &b, NULL, &right, (Pixel_8888){9, 9, 9, 9}, kvImageBackgroundColorFill);
  PIXELS(to, 9, 9, 9, 9, 128, 200, 100, 50);

  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(), grey = CGColorSpaceCreateDeviceGray();
  vImage_CGImageFormat bgra = {8, 32,   rgb, kCGImageAlphaPremultipliedFirst | (CGBitmapInfo)kCGBitmapByteOrder32Little,
                               0, NULL, 0},
                       rgba = {8, 32, rgb, (CGBitmapInfo)kCGImageAlphaLast, 0, NULL, 0};
  vImage_Error error = kvImageNoError;
  vImageConverterRef v = vImageConverter_CreateWithCGImageFormat(&rgba, &bgra, NULL, 0, &error);
  uint8_t straight[8] = {200, 100, 50, 128, 1, 2, 3, 255};
  a = buffer(straight, 2, 1);
  CHECK(v && !error && vImageConverter_GetNumberOfSourceBuffers(v) == 1, "vImageConverter_CreateWithCGImageFormat",
        "%ld", (long)error);
  CHECK(v && !vImageConvert_AnyToAny(v, &a, &b, NULL, 0), "vImageConvert_AnyToAny", "an error");
  PIXELS(to, 25, 50, 100, 128, 3, 2, 1, 255);
  if (v) CFRelease(v);
  uint8_t light[2] = {40, 255};
  vImage_CGImageFormat one = {8, 8, grey, (CGBitmapInfo)kCGImageAlphaNone, 0, NULL, 0};
  a = (vImage_Buffer){light, 1, 2, 2};
  v = vImageConverter_CreateWithCGImageFormat(&one, &bgra, NULL, 0, &error);
  if (v) vImageConvert_AnyToAny(v, &a, &b, NULL, 0);
  PIXELS(to, 40, 40, 40, 255, 255, 255, 255, 255);
  if (v) CFRelease(v);
  CGColorSpaceRelease(rgb);
  CGColorSpaceRelease(grey);

  // The inverse of a matrix, by columns.
  double m[] = {4, 2, 7, 6}, work[2];
  int n = 2, pivots[2], info = 1;
  dgetrf_(&n, &n, m, &n, pivots, &info);
  if (!info) dgetri_(&n, m, &n, pivots, work, &n, &info);
  CHECK(!info && fabs(m[0] - 0.6) < 1e-12 && fabs(m[1] + 0.2) < 1e-12 && fabs(m[2] + 0.7) < 1e-12 &&
            fabs(m[3] - 0.4) < 1e-12,
        "the inverse of a matrix", "%g %g %g %g", m[0], m[1], m[2], m[3]);
}

void pages(void) {
  documents();
  glyphs();
  pixels();
}
