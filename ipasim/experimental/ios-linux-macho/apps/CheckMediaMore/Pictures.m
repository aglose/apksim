// Codes that are drawn, files of pictures, and pixels in all the formats of a CIContext.
#import <Accelerate/Accelerate.h>
#import <CoreImage/CIFilterBuiltins.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import "Check.h"

static VNBarcodeObservation *seen(CIImage *code, CGFloat scale) {
  CIImage *large = [code imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
  VNDetectBarcodesRequest *r = [VNDetectBarcodesRequest new];
  CHECK([[[VNImageRequestHandler alloc] initWithCIImage:large options:@{}] performRequests:@[ r ] error:nil]);
  if (r.results.count != 1) NSLog(@"%lu codes in %@", (unsigned long)r.results.count, NSStringFromCGRect(large.extent));
  return r.results.count == 1 ? r.results[0] : nil;
}
static NSData *data(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

static void codes(void) {
  for (NSString *text in @[ @"Hello-128 abc123456", @"0123456789", @"12345", @"A\tb", @"x" ]) {
    CIFilter<CICode128BarcodeGenerator> *f = [CIFilter code128BarcodeGeneratorFilter];
    f.message = data(text);
    VNBarcodeObservation *o = seen(f.outputImage, 3);
    CHECK([o.symbology isEqual:VNBarcodeSymbologyCode128]);
    if (![o.payloadStringValue isEqual:text]) NSLog(@"FAIL code 128: %@ gave %@", text, o.payloadStringValue), failures++;
  }
  CIFilter *bars = [CIFilter filterWithName:@"CICode128BarcodeGenerator"];
  [bars setValue:data(@"12") forKey:@"inputMessage"];
  [bars setValue:@10 forKey:@"inputQuietSpace"];
  [bars setValue:@50 forKey:@"inputBarcodeHeight"];
  // Start, one pair of digits, the check character, and the longer stop, by their 11 modules
  CHECK(CGSizeEqualToSize(bars.outputImage.extent.size, CGSizeMake(20 + 11 * 3 + 13, 70)));
  [bars setValue:data(@"caf\u00e9") forKey:@"inputMessage"];
  CHECK(!bars.outputImage);

  NSMutableString *longer = [NSMutableString string];
  for (int i = 0; i < 40; i++) [longer appendFormat:@"Line %d: MiXed, 12345; ", i];
  for (NSString *text in @[ @"AB", @"https://example.com/table/7?q=1", @"0123456789012345", longer ]) {
    CIFilter<CIAztecCodeGenerator> *f = [CIFilter aztecCodeGeneratorFilter];
    f.message = data(text);
    VNBarcodeObservation *o = seen(f.outputImage, 4);
    CHECK([o.symbology isEqual:VNBarcodeSymbologyAztec]);
    if (![o.payloadStringValue isEqual:text]) NSLog(@"FAIL Aztec: %@ gave %@", text, o.payloadStringValue), failures++;
    CIBarcodeDescriptor *d = o.barcodeDescriptor;
    CHECK([d isKindOfClass:[CIAztecCodeDescriptor class]]);
    if (d) {
      CIFilter *again = [CIFilter filterWithName:@"CIBarcodeGenerator" withInputParameters:@{@"inputBarcodeDescriptor" : d}];
      CHECK([seen(again.outputImage, 4).payloadStringValue isEqual:text]);
    }
  }
  CIFilter<CIAztecCodeGenerator> *layers = [CIFilter aztecCodeGeneratorFilter];
  layers.message = data(@"AB");
  layers.layers = 5;
  layers.compactStyle = 0;
  CHECK([seen(layers.outputImage, 4).payloadStringValue isEqual:@"AB"]);

  for (NSString *text in @[ @"PDF417 has rows", @"01234567890123456789012345678901234567890123456789", @"UPPER lower 123 {x}; \u00e9", longer ]) {
    CIFilter<CIPDF417BarcodeGenerator> *f = [CIFilter PDF417BarcodeGenerator];
    f.message = data(text);
    VNBarcodeObservation *o = seen(f.outputImage, 3);
    CHECK([o.symbology isEqual:VNBarcodeSymbologyPDF417]);
    if (![o.payloadStringValue isEqual:text]) NSLog(@"FAIL PDF417: %@ gave %@", text, o.payloadStringValue), failures++;
    CIBarcodeDescriptor *d = o.barcodeDescriptor;
    CHECK([d isKindOfClass:[CIPDF417CodeDescriptor class]]);
    if (d) {
      CIFilter *again = [CIFilter filterWithName:@"CIBarcodeGenerator" withInputParameters:@{@"inputBarcodeDescriptor" : d}];
      CHECK([seen(again.outputImage, 3).payloadStringValue isEqual:text]);
    }
  }
  CIFilter<CIPDF417BarcodeGenerator> *f = [CIFilter PDF417BarcodeGenerator];
  f.message = data(@"some bytes");
  f.dataColumns = 4;
  f.correctionLevel = 3;
  f.compactionMode = 4;
  VNBarcodeObservation *o = seen(f.outputImage, 3);
  CHECK([o.payloadStringValue isEqual:@"some bytes"] && [(CIPDF417CodeDescriptor *)o.barcodeDescriptor columnCount] == 4);
}

// Texts of all lengths and mixtures; the seed is the same each time.
static void many_codes(int rounds) {
  uint32_t r = 7;
  for (int i = 0; i < rounds; i++) {
    NSMutableString *text = [NSMutableString string];
    int length = 1 + (int)((r = r * 1103515245 + 12345) >> 16) % 60, sort = 0;
    for (int k = 0; k < length; k++) {
      uint32_t v = (r = r * 1103515245 + 12345) >> 16;
      if (v % 5 == 0) sort = (int)(v / 5 % 4);
      [text appendFormat:@"%c", sort == 0 ? 'A' + v % 26 : sort == 1 ? 'a' + v % 26 : sort == 2 ? '0' + v % 10 : 33 + v % 94];
    }
    for (NSString *name in @[ @"CICode128BarcodeGenerator", @"CIAztecCodeGenerator", @"CIPDF417BarcodeGenerator" ]) {
      NSString *back = seen([CIFilter filterWithName:name withInputParameters:@{@"inputMessage" : data(text)}].outputImage, 3).payloadStringValue;
      if (![back isEqual:text]) NSLog(@"FAIL %@ %d: %@ gave %@", name, i, text, back), failures++;
    }
  }
}

static CGImageRef painted(BOOL alpha) CF_RETURNS_RETAINED {  // red and green above, blue and half of white below
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c = CGBitmapContextCreate(NULL, 7, 4, 8, 0, space, alpha ? kCGImageAlphaPremultipliedLast : kCGImageAlphaNoneSkipLast);
  CGFloat colors[4][4] = {{1, 0, 0, 1}, {0, 1, 0, 1}, {0, 0, 1, 1}, {1, 1, 1, alpha ? 0.5 : 1}};
  for (int i = 0; i < 4; i++) {
    CGContextSetRGBFillColor(c, colors[i][0], colors[i][1], colors[i][2], colors[i][3]);
    CGContextFillRect(c, CGRectMake(i % 2 * 3, i < 2 ? 2 : 0, i % 2 ? 4 : 3, 2));
  }
  CGImageRef image = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  return image;
}
static uint32_t pixel(CGImageRef image, int x, int y) {  // 0xRRGGBBAA, from the upper left
  uint8_t p[4] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, space, kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(c, CGRectMake(-x, y + 1 - (int)CGImageGetHeight(image), CGImageGetWidth(image), CGImageGetHeight(image)), image);
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static NSData *file(CFStringRef type, NSArray *images, NSDictionary *properties) {
  NSMutableData *d = [NSMutableData data];
  CGImageDestinationRef to = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)d, type, images.count, NULL);
  for (id i in images) CGImageDestinationAddImage(to, (__bridge CGImageRef)i, (__bridge CFDictionaryRef)properties);
  BOOL fine = to && CGImageDestinationFinalize(to);
  if (to) CFRelease(to);
  return fine ? d : nil;
}
static void files(void) {
  id clear = CFBridgingRelease(painted(YES)), solid = CFBridgingRelease(painted(NO));
  for (NSString *type in @[ @"public.tiff", @"com.microsoft.bmp" ])
    for (id image in @[ clear, solid ]) {
      NSData *d = file((__bridge CFStringRef)type, @[ image ], nil);
      CHECK(d);
      if (!d) continue;
      CGImageSourceRef s = CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL);
      CHECK([(__bridge NSString *)CGImageSourceGetType(s) isEqual:type] && CGImageSourceGetCount(s) == 1);
      NSDictionary *about = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 0, NULL));
      CHECK([about[(id)kCGImagePropertyPixelWidth] intValue] == 7 && [about[(id)kCGImagePropertyHasAlpha] boolValue] == (image == clear));
      CGImageRef back = CGImageSourceCreateImageAtIndex(s, 0, NULL);
      CHECK(back && CGImageGetWidth(back) == 7 && CGImageGetHeight(back) == 4);
      CHECK(pixel(back, 0, 0) == 0xFF0000FF && pixel(back, 6, 1) == 0x00FF00FF && pixel(back, 2, 3) == 0x0000FFFF);
      CHECK(pixel(back, 6, 3) == (image == clear ? 0x80808080 : 0xFFFFFFFF));
      CGImageRelease(back);
      CFRelease(s);
      UIImage *ui = [UIImage imageWithData:d];
      CHECK(ui.size.width == 7 && ui.size.height == 4);
      // What is cut off or damaged gives something or nothing.
      for (NSUInteger n = 0; n < d.length; n++) {
        (void)[UIImage imageWithData:[d subdataWithRange:NSMakeRange(0, n)]];
        NSMutableData *bad = [d mutableCopy];
        ((uint8_t *)bad.mutableBytes)[n] ^= 0xFF;
        if (type.length < 12 || n > 14) (void)[UIImage imageWithData:bad];
      }
    }
  // Several pages, and the way that a picture is turned
  NSData *pages = file(CFSTR("public.tiff"), @[ clear, solid, clear ], @{(id)kCGImagePropertyOrientation : @6});
  CGImageSourceRef s = CGImageSourceCreateWithData((__bridge CFDataRef)pages, NULL);
  CHECK(CGImageSourceGetCount(s) == 3);
  CGImageRef second = CGImageSourceCreateImageAtIndex(s, 1, NULL), none = CGImageSourceCreateImageAtIndex(s, 3, NULL);
  CHECK(second && pixel(second, 6, 3) == 0xFFFFFFFF && !none);
  CGImageRelease(second);
  NSDictionary *about = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 2, NULL));
  CHECK([about[(id)kCGImagePropertyOrientation] intValue] == 6);
  CFRelease(s);
  UIImage *turned = [UIImage imageWithData:pages];
  CHECK(turned.imageOrientation == UIImageOrientationRight && turned.size.width == 4);
  CHECK(!CGImageDestinationCreateWithData((__bridge CFMutableDataRef)[NSMutableData data], CFSTR("com.microsoft.bmp"), 2, NULL));
  // PackBits, of a page that another program could have written: one strip, black is 0
  const uint8_t packed[] = {'M', 'M', 0, 42, 0, 0, 0, 14, 0xFE, 200, 0, 50, 0, 0,  // three times 200, then one 50
                            0, 7, 1, 0, 0, 3, 0, 0, 0, 1, 0, 4, 0, 0, 1, 1, 0, 3, 0, 0, 0, 1, 0, 1, 0, 0, 1, 2, 0, 3, 0, 0, 0, 1, 0, 8, 0, 0,
                            1, 3, 0, 3, 0, 0, 0, 1, 0x80, 5, 0, 0, 1, 6, 0, 3, 0, 0, 0, 1, 0, 1, 0, 0, 1, 17, 0, 4, 0, 0, 0, 1, 0, 0, 0, 8,
                            1, 23, 0, 4, 0, 0, 0, 1, 0, 0, 0, 4, 0, 0, 0, 0};
  UIImage *gray = [UIImage imageWithData:[NSData dataWithBytes:packed length:sizeof packed]];
  CHECK(gray.size.width == 4 && pixel(gray.CGImage, 2, 0) == 0xC8C8C8FF && pixel(gray.CGImage, 3, 0) == 0x323232FF);

  // The first page of a PDF, as sharp as the screen
  UIGraphicsPDFRenderer *pdf = [[UIGraphicsPDFRenderer alloc] initWithBounds:CGRectMake(0, 0, 40, 20)];
  UIImage *page = [UIImage imageWithData:[pdf PDFDataWithActions:^(UIGraphicsPDFRendererContext *c) {
                             [c beginPage];
                             [UIColor.blueColor setFill];
                             UIRectFill(CGRectMake(0, 0, 20, 10));
                           }]];
  CHECK(CGSizeEqualToSize(page.size, CGSizeMake(40, 20)) && page.scale == UIScreen.mainScreen.scale);
  if (page) CHECK(pixel(page.CGImage, 5, 5) == 0x0000FFFF && pixel(page.CGImage, (int)(30 * page.scale), 5) == 0);
}

static void contexts(void) {
  CIContext *c = [CIContext context];
  CIImage *image = [[CIImage imageWithColor:[CIColor colorWithRed:1 green:0.5 blue:0 alpha:0.5]] imageByCroppingToRect:CGRectMake(0, 0, 2, 2)];
  CGColorSpaceRef linear = CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB), wide = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3), gray = CGColorSpaceCreateDeviceGray();
  CGRect one = CGRectMake(0, 0, 1, 1);
  uint8_t b[4];
  uint16_t s[4];
  __fp16 h[4];
  float f[4];
  [c render:image toBitmap:b rowBytes:4 bounds:one format:kCIFormatBGRA8 colorSpace:NULL];
  CHECK(b[0] == 0 && abs(b[1] - 64) <= 1 && b[2] == 128 && b[3] == 128);
  [c render:image toBitmap:s rowBytes:8 bounds:one format:kCIFormatRGBA16 colorSpace:NULL];
  NEAR(s[0], 32768, 2); NEAR(s[1], 16384, 8); NEAR(s[3], 32768, 2);
  [c render:image toBitmap:h rowBytes:8 bounds:one format:kCIFormatRGBAh colorSpace:linear];
  NEAR(h[0], 0.5, 1e-3); NEAR(h[1], 0.10702, 1e-3); NEAR(h[3], 0.5, 1e-3);
  [c render:image toBitmap:f rowBytes:16 bounds:one format:kCIFormatRGBAf colorSpace:NULL];
  NEAR(f[1], 0.25, 1e-4);
  [c render:image toBitmap:f rowBytes:4 bounds:one format:kCIFormatAf colorSpace:NULL];
  NEAR(f[0], 0.5, 1e-4);
  [c render:image toBitmap:b rowBytes:2 bounds:one format:kCIFormatRG8 colorSpace:NULL];
  CHECK(b[0] == 128 && abs(b[1] - 64) <= 1);
  CIImage *red = [[CIImage imageWithColor:[CIColor colorWithRed:1 green:0 blue:0 alpha:1]] imageByCroppingToRect:CGRectMake(0, 0, 4, 4)];
  [c render:red toBitmap:f rowBytes:16 bounds:one format:kCIFormatRGBAf colorSpace:wide];
  NEAR(f[0], 0.9175, 1e-3); NEAR(f[1], 0.2003, 1e-3); NEAR(f[2], 0.1387, 1e-3);
  [c render:red toBitmap:b rowBytes:1 bounds:one format:kCIFormatL8 colorSpace:gray];
  NEAR(b[0], 127, 1);
  // Images that keep the format, as sources of more
  const struct { CIFormat format; CGColorSpaceRef space; size_t bits; } made[] = {
      {kCIFormatRGBA8, NULL, 8}, {kCIFormatBGRA8, NULL, 8}, {kCIFormatARGB8, NULL, 8}, {kCIFormatRGBAh, linear, 16}, {kCIFormatRGBAf, NULL, 32},
      {kCIFormatRGBA16, wide, 16}, {kCIFormatRGBX16, NULL, 16}};
  for (size_t i = 0; i < sizeof made / sizeof *made; i++) {
    CGImageRef cg = [c createCGImage:red fromRect:red.extent format:made[i].format colorSpace:made[i].space];
    CHECK(cg && CGImageGetBitsPerComponent(cg) == made[i].bits);
    uint32_t p = cg ? pixel(cg, 1, 1) : 0;
    if ((p >> 24) < 254 || (p >> 16 & 255) > 2 || (p >> 8 & 255) > 2 || (p & 255) != 255) NSLog(@"FAIL image %zu: %08x", i, p), failures++;
    CGImageRelease(cg);
  }
  CGImageRef l = [c createCGImage:red fromRect:red.extent format:kCIFormatL8 colorSpace:gray];
  CHECK(l && CGImageGetBitsPerPixel(l) == 8 && !([c createCGImage:red fromRect:red.extent format:kCIFormatL8 colorSpace:wide]));
  CGImageRelease(l);
  CIContext *own = [CIContext contextWithOptions:@{kCIContextWorkingColorSpace : (__bridge id)linear, kCIContextOutputColorSpace : (__bridge id)linear}];
  [own render:image toBitmap:f rowBytes:16 bounds:one format:kCIFormatRGBAf colorSpace:NULL];
  NEAR(f[1], 0.10702, 1e-3);

  // Pixel buffers: a part of one, from the lower left, and one of a video
  CIImage *left = [red imageByCroppingToRect:CGRectMake(0, 0, 2, 4)];
  for (NSNumber *format in @[ @(kCVPixelFormatType_32BGRA), @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) ]) {
    CVPixelBufferRef buffer = NULL;
    CVPixelBufferCreate(NULL, 4, 4, format.unsignedIntValue, NULL, &buffer);
    [c render:left toCVPixelBuffer:buffer];
    CIImage *back = [CIImage imageWithCVPixelBuffer:buffer];
    [c render:back toBitmap:b rowBytes:4 bounds:one format:kCIFormatRGBA8 colorSpace:NULL];
    CHECK(b[0] > 250 && b[1] < 5 && b[2] < 5);
    [c render:back toBitmap:b rowBytes:4 bounds:CGRectMake(3, 3, 1, 1) format:kCIFormatRGBA8 colorSpace:NULL];
    CHECK(b[0] < 5 && b[1] < 5 && b[2] < 5);
    [c render:red toCVPixelBuffer:buffer bounds:CGRectMake(2, 2, 2, 2) colorSpace:NULL];
    back = [CIImage imageWithCVPixelBuffer:buffer];
    [c render:back toBitmap:b rowBytes:4 bounds:CGRectMake(3, 3, 1, 1) format:kCIFormatRGBA8 colorSpace:NULL];
    CHECK(b[0] > 250);
    [c render:back toBitmap:b rowBytes:4 bounds:CGRectMake(3, 0, 1, 1) format:kCIFormatRGBA8 colorSpace:NULL];
    CHECK(b[0] < 5);
    CVPixelBufferRelease(buffer);
  }

  CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  NSData *tiff = [c TIFFRepresentationOfImage:red format:kCIFormatRGBA8 colorSpace:srgb options:@{}],
         *png = [c PNGRepresentationOfImage:red format:kCIFormatRGBA8 colorSpace:srgb options:@{}],
         *jpeg = [c JPEGRepresentationOfImage:red colorSpace:srgb options:@{(id)kCGImageDestinationLossyCompressionQuality : @1}];
  for (NSData *d in @[ tiff ?: NSData.data, png ?: NSData.data, jpeg ?: NSData.data ]) CHECK([UIImage imageWithData:d].size.width == 4);
  CHECK(![c PNGRepresentationOfImage:[CIImage imageWithColor:CIColor.redColor] format:kCIFormatRGBA8 colorSpace:srgb options:@{}]);
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"red.png"]];
  CHECK([c writePNGRepresentationOfImage:red toURL:url format:kCIFormatRGBA8 colorSpace:srgb options:@{} error:nil] && [UIImage imageWithContentsOfFile:url.path]);

  CGContextRef target = CGBitmapContextCreate(NULL, 8, 8, 8, 0, srgb, kCGImageAlphaPremultipliedLast);
  [[CIContext contextWithCGContext:target options:nil] drawImage:red atPoint:CGPointMake(4, 0) fromRect:red.extent];
  CGImageRef drawn = CGBitmapContextCreateImage(target);
  CHECK(pixel(drawn, 5, 6) == 0xFF0000FF && pixel(drawn, 1, 6) == 0 && pixel(drawn, 5, 1) == 0);
  CGImageRelease(drawn);
  CGContextRelease(target);

  CGColorSpaceRef cmyk = CGColorSpaceCreateDeviceCMYK();
  CGColorRef ink = CGColorCreate(cmyk, (CGFloat[]){0, 1, 1, 0, 1});
  CIColor *color = [CIColor colorWithCGColor:ink];
  CHECK(color.red > 0.8 && color.green < 0.4 && color.blue < 0.4);

  // vImage between the spaces
  vImage_CGImageFormat from = {8, 32, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast}, to = {8, 32, wide, (CGBitmapInfo)kCGImageAlphaPremultipliedLast};
  uint8_t in[8] = {128, 0, 0, 128, 255, 255, 255, 255}, out[8] = {0}, again[8] = {0};
  vImage_Error error = 1;
  vImageConverterRef v = vImageConverter_CreateWithCGImageFormat(&from, &to, NULL, kvImageNoFlags, &error);
  vImage_Buffer source = {in, 1, 2, 8}, dest = {out, 1, 2, 8}, last = {again, 1, 2, 8};
  CHECK(!error && !vImageConvert_AnyToAny(v, &source, &dest, NULL, kvImageNoFlags));
  NEAR(out[0], 117, 2); NEAR(out[1], 26, 2); NEAR(out[2], 18, 2); CHECK(out[3] == 128 && out[4] == 255 && out[5] == 255);
  vImageConverter_Release(v);
  v = vImageConverter_CreateWithCGImageFormat(&to, &from, NULL, kvImageNoFlags, &error);
  CHECK(!error && !vImageConvert_AnyToAny(v, &dest, &last, NULL, kvImageNoFlags));
  NEAR(again[0], 128, 1); NEAR(again[1], 0, 2); CHECK(again[4] == 255);
  vImageConverter_Release(v);
  CGColorRelease(ink);
  CGColorSpaceRelease(cmyk);
  CGColorSpaceRelease(srgb);
  CGColorSpaceRelease(linear);
  CGColorSpaceRelease(wide);
  CGColorSpaceRelease(gray);
}

void checkPictures(void) {
  codes();
  many_codes(10);
  NSLog(@"Codes: %d failures", failures);
  files();
  NSLog(@"Files: %d failures", failures);
  contexts();
}
