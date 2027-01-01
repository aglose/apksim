// PDFs with passwords of any letters, and with their pictures made smaller.
#import "Check.h"
#import <PDFKit/PDFKit.h>

static PDFDocument *opened(PDFDocument *d, NSDictionary *options) { return [[PDFDocument alloc] initWithData:[d dataRepresentationWithOptions:options]]; }
static UIImage *speckled(size_t side, BOOL clear) {  // of many colours, so that it is large without loss; `clear`: its right half
  NSMutableData *px = [NSMutableData dataWithLength:side * side * 4];
  uint8_t *p = px.mutableBytes;
  uint32_t r = 1;
  for (size_t i = 0; i < side * side; i++, p += 4) {
    r = r * 1664525 + 1013904223;
    if (clear && i % side >= side / 2) continue;
    p[0] = 190 + (r >> 27), p[1] = 20 + (r >> 20 & 31), p[2] = 20, p[3] = 255;
  }
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px.mutableBytes, side, side, 8, side * 4, space, (CGBitmapInfo)(clear ? kCGImageAlphaPremultipliedLast : kCGImageAlphaNoneSkipLast));
  CGImageRef i = CGBitmapContextCreateImage(c);
  UIImage *made = [UIImage imageWithCGImage:i];
  CGImageRelease(i);
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  return made;
}
static NSData *sheet(UIImage *image) {
  return [[[UIGraphicsPDFRenderer alloc] initWithBounds:CGRectMake(0, 0, 100, 100)] PDFDataWithActions:^(UIGraphicsPDFRendererContext *c) {
    [c beginPage];
    [UIColor.blueColor setFill];
    UIRectFill(CGRectMake(0, 0, 100, 100));
    [image drawInRect:CGRectMake(0, 0, 100, 100)];
  }];
}
static void colour(PDFDocument *d, CGPoint at, CGFloat rgb[3]) {
  uint8_t px[4 * 100 * 100] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px, 100, 100, 8, 400, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  [[d pageAtIndex:0] drawWithBox:kPDFDisplayBoxMediaBox toContext:c];
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  double sum[3] = {0};
  for (int y = 0; y < 20; y++) for (int x = 0; x < 20; x++) for (int i = 0; i < 3; i++) sum[i] += px[(((int)at.y + y) * 100 + (int)at.x + x) * 4 + i];
  for (int i = 0; i < 3; i++) rgb[i] = sum[i] / 400 / 255;
}
static void same_look(PDFDocument *a, PDFDocument *b) {
  CGPoint places[] = {{10, 40}, {70, 40}};
  for (int k = 0; k < 2; k++) {
    CGFloat x[3], y[3];
    colour(a, places[k], x), colour(b, places[k], y);
    for (int i = 0; i < 3; i++) NEAR(x[i], y[i], .04);
  }
}
void pdfs(void) {
  PDFDocument *d = [[PDFDocument alloc] initWithData:sheet(speckled(400, NO))];
  d.documentAttributes = @{PDFDocumentTitleAttribute : @"Grüße"};
  NSString *user = @"пароль 秘密", *owner = @"Straße";
  PDFDocument *one = opened(d, @{PDFDocumentUserPasswordOption : user, PDFDocumentOwnerPasswordOption : owner, PDFDocumentAccessPermissionsOption : @(PDFAllowsContentCopying)});
  CHECK(one.isEncrypted && one.isLocked && ![one unlockWithPassword:@"пароль"] && one.isLocked);
  SAME(one.documentAttributes[PDFDocumentTitleAttribute] ?: @"", @"");
  CHECK([one unlockWithPassword:user] && !one.isLocked && one.allowsCopying && !one.allowsPrinting);
  SAME(one.documentAttributes[PDFDocumentTitleAttribute], @"Grüße");
  same_look(one, d);
  one = opened(d, @{PDFDocumentUserPasswordOption : user, PDFDocumentOwnerPasswordOption : owner});
  CHECK([one unlockWithPassword:[owner decomposedStringWithCanonicalMapping]] && one.allowsPrinting);
  // The same letters said in another way: one of them as two, and a wide space
  one = opened(d, @{PDFDocumentUserPasswordOption : @"é ﬁ"});
  CHECK([one unlockWithPassword:@"e\u0301\u3000fi"]);
  one = opened(d, @{PDFDocumentUserPasswordOption : @"plain"});
  CHECK(one.majorVersion == 1 && [one unlockWithPassword:@"plain"]);

  // Pictures
  NSData *was = [d dataRepresentation], *jpeg = [d dataRepresentationWithOptions:@{PDFDocumentSaveImagesAsJPEGOption : @YES}], *screen = [d dataRepresentationWithOptions:@{PDFDocumentOptimizeImagesForScreenOption : @YES}];
  NSLog(@"CheckRestMore: a page of %lu bytes, %lu with JPEG, %lu for the screen", was.length, jpeg.length, screen.length);
  CHECK(jpeg.length < was.length && screen.length < jpeg.length);
  same_look([[PDFDocument alloc] initWithData:jpeg], d);
  same_look([[PDFDocument alloc] initWithData:screen], d);
  d = [[PDFDocument alloc] initWithData:sheet(speckled(400, YES))];  // with a mask, which stays as it is
  one = opened(d, @{PDFDocumentOptimizeImagesForScreenOption : @YES});
  same_look(one, d);
  CGFloat rgb[3];
  colour(one, CGPointMake(70, 40), rgb);
  CHECK(rgb[2] > .95 && rgb[0] < .05);
}
