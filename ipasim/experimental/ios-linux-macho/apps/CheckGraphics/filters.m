// Core Image and vImage as image libraries use them: a CGImage in, a CGImage out.
#import "check.h"
#import <Accelerate/Accelerate.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#include <arpa/inet.h>
#include <zlib.h>

static CGImageRef halves(void) CF_RETURNS_RETAINED;  // 40 x 20: red on the left, blue on the right, the lower half white
static CGImageRef halves(void) {
  CGContextRef c = bitmap(40, 20);
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 10, 20, 10));
  CGContextSetRGBFillColor(c, 0, 0, 1, 1);
  CGContextFillRect(c, CGRectMake(20, 10, 20, 10));
  CGContextSetRGBFillColor(c, 1, 1, 1, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 40, 10));
  CGImageRef i = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  return i;
}

static void core_image(CGImageRef image) {
  CIContext *context = [CIContext contextWithOptions:nil];
  CIImage *in = [CIImage imageWithCGImage:image];
  RECT(in.extent, 0, 0, 40, 20, 0, "the extent of an image");
  CGImageRef out = [context createCGImage:in fromRect:in.extent];
  PIXEL(pixel(out, 2, 2), 255, 0, 0, 255, 1, "nothing done to it, left");
  PIXEL(pixel(out, 38, 2), 0, 0, 255, 255, 1, "nothing done to it, right");
  PIXEL(pixel(out, 2, 18), 255, 255, 255, 255, 1, "nothing done to it, below");
  CGImageRelease(out);
  CIFilter *f = [CIFilter filterWithName:@"CIColorInvert"];
  [f setValue:in forKey:kCIInputImageKey];
  out = [context createCGImage:f.outputImage fromRect:in.extent];
  PIXEL(pixel(out, 2, 2), 0, 255, 255, 255, 1, "inverted");
  CGImageRelease(out);
  out = [context createCGImage:[in imageByCroppingToRect:CGRectMake(20, 10, 20, 10)] fromRect:CGRectMake(20, 10, 20, 10)];
  CHECK(CGImageGetWidth(out) == 20 && CGImageGetHeight(out) == 10, "cropped", "%zu x %zu", CGImageGetWidth(out), CGImageGetHeight(out));
  PIXEL(pixel(out, 1, 1), 0, 0, 255, 255, 1, "y counts from below");
  CGImageRelease(out);
  CIImage *blurred = [[in imageByClampingToExtent] imageByApplyingFilter:@"CIGaussianBlur" withInputParameters:@{kCIInputRadiusKey : @6}];
  out = [context createCGImage:blurred fromRect:in.extent];
  Px p = pixel(out, 20, 0);
  CHECK(p.r > 60 && p.b > 60 && p.a == 255 && abs(p.r - p.b) < 25, "blurred", "%d %d %d %d", p.r, p.g, p.b, p.a);
  CGImageRelease(out);
  CIImage *over = [[CIImage imageWithColor:[CIColor colorWithRed:0 green:1 blue:0 alpha:1]] imageByCroppingToRect:CGRectMake(0, 0, 10, 20)];
  out = [context createCGImage:[over imageByCompositingOverImage:in] fromRect:in.extent];
  PIXEL(pixel(out, 2, 2), 0, 255, 0, 255, 1, "composited, above");
  PIXEL(pixel(out, 12, 2), 255, 0, 0, 255, 1, "composited, beside");
  CGImageRelease(out);
  UIImage *made = [UIImage imageWithCIImage:f.outputImage scale:2 orientation:UIImageOrientationUp];
  CHECK(!made.CGImage && made.CIImage && made.size.width == 20 && made.size.height == 10, "an image of a CIImage", "%g x %g", made.size.width, made.size.height);
  UIImage *drawn = [[[UIGraphicsImageRenderer alloc] initWithSize:made.size] imageWithActions:^(UIGraphicsImageRendererContext *c) { [made drawAtPoint:CGPointZero]; }];
  PIXEL(pixel(drawn.CGImage, 2, 2), 0, 255, 255, 255, 2, "and drawn");
}

static void v_image(CGImageRef image) {
  vImage_CGImageFormat rgba = {.bitsPerComponent = 8, .bitsPerPixel = 32, .bitmapInfo = kCGBitmapByteOrderDefault | kCGImageAlphaPremultipliedLast};
  vImage_Buffer in, out;
  CHECK(vImageBuffer_InitWithCGImage(&in, &rgba, NULL, image, kvImageNoFlags) == kvImageNoError, "a buffer of an image", "refused");
  CHECK(in.width == 40 && in.height == 20 && in.rowBytes >= 160, "its size", "%lu x %lu", in.width, in.height);
  CHECK(vImageBuffer_Init(&out, 10, 20, 32, kvImageNoFlags) == kvImageNoError, "a buffer", "refused");
  CHECK(vImageScale_ARGB8888(&in, &out, NULL, kvImageHighQualityResampling) == kvImageNoError, "scaling", "refused");
  vImage_Error error = 1;
  CGImageRef small = vImageCreateCGImageFromBuffer(&out, &rgba, NULL, NULL, kvImageNoFlags, &error);
  CHECK(!error && CGImageGetWidth(small) == 20 && CGImageGetHeight(small) == 10, "an image of a buffer", "error %ld", error);
  PIXEL(pixel(small, 1, 1), 255, 0, 0, 255, 2, "scaled, left");
  PIXEL(pixel(small, 18, 1), 0, 0, 255, 255, 2, "scaled, right");
  PIXEL(pixel(small, 10, 8), 255, 255, 255, 255, 2, "scaled, below");
  CGImageRelease(small);
  free(in.data), free(out.data);
}

static NSData *written(CFStringRef type, NSArray *images, NSDictionary *common, NSDictionary *each) {
  NSMutableData *out = [NSMutableData data];
  CGImageDestinationRef d = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, type, images.count, NULL);
  CGImageDestinationSetProperties(d, (__bridge CFDictionaryRef)common);
  for (id image in images) CGImageDestinationAddImage(d, (__bridge CGImageRef)image, (__bridge CFDictionaryRef)each);
  bool ok = CGImageDestinationFinalize(d);
  CFRelease(d);
  return ok ? out : nil;
}

static void animations(CGImageRef halves) {
  UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
  format.scale = 1;
  UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(40, 20) format:format];
  UIImage *many = [renderer imageWithActions:^(UIGraphicsImageRendererContext *c) {
    for (int i = 0; i < 800; i++) {
      [[UIColor colorWithRed:i % 40 / 39.0 green:i / 40 / 19.0 blue:0.5 alpha:1] setFill];
      [c fillRect:CGRectMake(i % 40, i / 40, 1, 1)];
    }
  }];
  UIImage *hole = [renderer imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.greenColor setFill];
    [c fillRect:CGRectMake(0, 0, 20, 20)];
  }];
  NSArray *frames = @[ (__bridge id)halves, (__bridge id)many.CGImage, (__bridge id)hole.CGImage ];
  for (int png = 0; png < 2; png++) {
    CFStringRef group = png ? kCGImagePropertyPNGDictionary : kCGImagePropertyGIFDictionary;
    NSString *key = (__bridge NSString *)group, *what = png ? @"APNG" : @"GIF";
    NSData *file = written(png ? CFSTR("public.png") : CFSTR("com.compuserve.gif"), frames, @{key : @{@"LoopCount" : @4}}, @{key : @{@"DelayTime" : @0.25}});
    CGImageSourceRef in = CGImageSourceCreateWithData((__bridge CFDataRef)file ?: (__bridge CFDataRef)[NSData data], NULL);
    CHECK(CGImageSourceGetCount(in) == 3, "written animation", "%s: %zu frames, %lu bytes", what.UTF8String, CGImageSourceGetCount(in), file.length);
    NSDictionary *common = CFBridgingRelease(CGImageSourceCopyProperties(in, NULL)), *own = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(in, 1, NULL));
    CHECK([common[key][@"LoopCount"] intValue] == 4 && fabs([own[key][@"UnclampedDelayTime"] doubleValue] - 0.25) < 1e-6, "its loops and delays", "%s", [NSString stringWithFormat:@"%@ %@", common, own].UTF8String);
    CGImageRef a = CGImageSourceCreateImageAtIndex(in, 0, NULL), b = CGImageSourceCreateImageAtIndex(in, 1, NULL), c = CGImageSourceCreateImageAtIndex(in, 2, NULL);
    PIXEL(pixel(a, 2, 2), 255, 0, 0, 255, 0, "frame 1, left");
    PIXEL(pixel(a, 38, 2), 0, 0, 255, 255, 0, "frame 1, right");
    PIXEL(pixel(b, 1, 18), 7, 242, 128, 255, png ? 1 : 16, "frame 2, of 800 colours");
    PIXEL(pixel(b, 38, 1), 248, 13, 128, 255, png ? 1 : 16, "frame 2, of 800 colours");
    PIXEL(pixel(c, 2, 2), 0, 255, 0, 255, 0, "frame 3, left");
    PIXEL(pixel(c, 38, 2), 0, 0, 0, 0, 0, "frame 3, nothing there");
    CGImageRelease(a), CGImageRelease(b), CGImageRelease(c);
    CFRelease(in);
  }

  CGContextRef noise = bitmap(64, 64);
  uint32_t seed = 1;
  for (int i = 0; i < 4096; i++) {
    seed = seed * 1103515245 + 12345;
    CGContextSetRGBFillColor(noise, i < 64 ? 1 : (seed >> 16 & 255) / 255.0, i < 64 ? 0 : (seed >> 8 & 255) / 255.0, i < 4032 ? 0 : 1, 1);
    CGContextFillRect(noise, CGRectMake(i % 64, 63 - i / 64, 1, 1));
  }
  CGImageRef noisy = CGBitmapContextCreateImage(noise);
  NSData *whole = UIImagePNGRepresentation([UIImage imageWithCGImage:noisy]);
  CGImageRelease(noisy);
  CGContextRelease(noise);
  CGImageSourceRef growing = CGImageSourceCreateIncremental(NULL);
  CGImageSourceUpdateData(growing, (__bridge CFDataRef)[whole subdataWithRange:NSMakeRange(0, 33)], false);
  NSDictionary *early = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(growing, 0, NULL));
  CHECK([early[@"PixelWidth"] intValue] == 64 && [early[@"PixelHeight"] intValue] == 64, "the size from the first bytes", "%s", early.description.UTF8String);
  CGImageSourceUpdateData(growing, (__bridge CFDataRef)[whole subdataWithRange:NSMakeRange(0, whole.length / 2)], false);
  CHECK(CGImageSourceGetStatus(growing) == kCGImageStatusIncomplete, "half a file", "status %d", CGImageSourceGetStatus(growing));
  CGImageRef half = CGImageSourceCreateImageAtIndex(growing, 0, NULL);
  CHECK(CGImageGetWidth(half) == 64 && CGImageGetHeight(half) == 64, "is a whole picture", "%zu x %zu", CGImageGetWidth(half), CGImageGetHeight(half));
  PIXEL(pixel(half, 38, 0), 255, 0, 0, 255, 0, "with what is there");
  PIXEL(pixel(half, 38, 63), 0, 0, 0, 0, 0, "and nothing below");
  CGImageRelease(half);
  CGImageSourceUpdateData(growing, (__bridge CFDataRef)whole, true);
  half = CGImageSourceCreateImageAtIndex(growing, 0, NULL);
  Px last = pixel(half, 38, 63);
  CHECK(last.b == 255 && last.a == 255, "until the rest comes", "%d %d", last.b, last.a);
  CHECK(CGImageSourceGetStatus(growing) == kCGImageStatusComplete, "all of the file", "status %d", CGImageSourceGetStatus(growing));
  CGImageRelease(half);
  CFRelease(growing);
}

// ---- Files made by hand ----

static void add(NSMutableData *d, const char *bytes, NSUInteger n) { [d appendBytes:bytes length:n]; }
static void add_word(NSMutableData *d, int v) { add(d, (char[]){(char)v, (char)(v >> 8)}, 2); }
static NSMutableData *gif_head(int w, int h) {
  NSMutableData *d = [NSMutableData dataWithBytes:"GIF89a" length:6];
  add_word(d, w), add_word(d, h), add(d, "\x80\0\0\xff\0\0\0\xff\0", 9);
  return d;
}
// A frame of which only the first pixel is there, red or green.
static void add_frame(NSMutableData *d, CGRect at, bool green, int delay, int after) {
  add(d, "\x21\xf9\4", 3), add(d, (char[]){(char)(after << 2)}, 1), add_word(d, delay), add(d, "\0\0\x2c", 3);
  add_word(d, (int)at.origin.x), add_word(d, (int)at.origin.y);
  add_word(d, (int)at.size.width), add_word(d, (int)at.size.height);
  add(d, green ? "\0\2\2\x4c\1\0" : "\0\2\2\x44\1\0", 6);  // clear, 0 or 1, end
}
// A GIF without a loop count; its frames are one pixel each, red and green in turn, one row below the other.
static NSMutableData *gif(int w, int h, int frames, int delay, int after) {
  NSMutableData *d = gif_head(w, h);
  for (int i = 0; i < frames; i++) add_frame(d, CGRectMake(0, i, 1, 1), i % 2, delay, after);
  add(d, "\x3b", 1);
  return d;
}
static void add_chunk(NSMutableData *d, const char *name, const void *body, uint32_t n) {
  uint32_t size = htonl(n), sum = htonl((uint32_t)crc32(crc32(0, (const Bytef *)name, 4), body, n));
  [d appendBytes:&size length:4], [d appendBytes:name length:4];
  [d appendBytes:body length:n], [d appendBytes:&sum length:4];
}
// A PNG of one colour, not compressed, so that half of the file is half of the picture. As Xcode puts one into an app, it
// begins with a chunk of its own and its data is in two parts and has no zlib header; the colour is then premultiplied,
// blue first.
static NSMutableData *png_of(bool xcode, uint32_t w, uint32_t h, int channels, const char *colour) {
  NSMutableData *d = [NSMutableData dataWithBytes:"\x89PNG\r\n\x1a\n" length:8], *raw = [NSMutableData data];
  if (xcode) add_chunk(d, "CgBI", "P\0 \6", 4);
  uint32_t head[] = {htonl(w), htonl(h), htonl(8 << 24 | (channels == 4 ? 6 : 2) << 16), 0};
  add_chunk(d, "IHDR", head, 13);
  for (uint32_t i = 0; i < (colour ? w * h : 0); i++) {
    if (i % w == 0) add(raw, "", 1);
    add(raw, colour, (NSUInteger)channels);
  }
  uLongf n = compressBound(raw.length);
  Bytef *packed = malloc(n);
  if (colour && compress2(packed, &n, raw.bytes, raw.length, 0) == Z_OK) {
    uint32_t size = (uint32_t)n - (xcode ? 6 : 0), first = xcode ? 100 : size;
    add_chunk(d, "IDAT", packed + (xcode ? 2 : 0), first);
    if (xcode) add_chunk(d, "IDAT", packed + 2 + first, size - first);
    add_chunk(d, "IEND", "", 0);
  }
  free(packed);
  return d;
}
static NSMutableData *png(uint32_t w, uint32_t h, int channels, const char *colour) {
  return png_of(false, w, h, channels, colour);
}
static CGImageSourceRef source(NSData *d) CF_RETURNS_RETAINED {
  return CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL);
}
static NSDictionary *own(CGImageSourceRef s, size_t i) {
  return CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, i, NULL));
}
static NSDictionary *common(CGImageSourceRef s) { return CFBridgingRelease(CGImageSourceCopyProperties(s, NULL)); }
static Px of(CGImageSourceRef s, size_t i, int x, int y) {
  CGImageRef image = CGImageSourceCreateImageAtIndex(s, i, NULL);
  Px p = image ? pixel(image, x, y) : (Px){-1, -1, -1, -1};
  CGImageRelease(image);
  return p;
}

static void what_files_say(void) {
  // Delays: the ones that Apple documents as never less than 0.1 s in a GIF and 0.05 s in a PNG
  for (int delay = 0; delay < 15; delay += 7) {
    CGImageSourceRef in = source(gif(4, 4, 2, delay, 0));
    NSDictionary *d = own(in, 1)[@"{GIF}"];
    NEAR([d[@"DelayTime"] doubleValue], fmax(delay / 100.0, 0.1), 1e-6, "a delay in a GIF");
    NEAR([d[@"UnclampedDelayTime"] doubleValue], delay / 100.0, 1e-6, "as it is in the file");
    SAME(common(in)[@"{GIF}"], (@{@"HasGlobalColorMap" : @YES}), "no loop count in the file");
    CFRelease(in);
    CGImageRef one = halves();
    NSArray *twice = @[ (__bridge id)one, (__bridge id)one ];
    NSDictionary *each = @{@"{PNG}" : @{@"UnclampedDelayTime" : @(delay / 100.0)}};
    in = source(written(CFSTR("public.png"), twice, @{@"{PNG}" : @{@"LoopCount" : @0}}, each));
    d = own(in, 1)[@"{PNG}"];
    NEAR([d[@"DelayTime"] doubleValue], fmax(delay / 100.0, 0.05), 1e-6, "a delay in a PNG");
    NEAR([d[@"UnclampedDelayTime"] doubleValue], delay / 100.0, 1e-6, "as it is in the file");
    SAME(common(in)[@"{PNG}"], @{@"LoopCount" : @0}, "for ever is said");
    CFRelease(in);
    CGImageRelease(one);
  }
  // Alpha and type, also of a picture that is not all there
  NSData *rgb = png(20, 20, 3, "\xff\0\0"), *rgba = png(20, 20, 4, "\0\xff\0\x80");
  for (int half = 0; half < 2; half++) {
    CGImageSourceRef a = source(half ? [rgb subdataWithRange:NSMakeRange(0, rgb.length / 2)] : rgb),
                     b = source(half ? [rgba subdataWithRange:NSMakeRange(0, rgba.length / 2)] : rgba);
    SAME(own(a, 0)[@"HasAlpha"], @NO, "RGB has no alpha");
    SAME(own(b, 0)[@"HasAlpha"], @YES, "RGBA has");
    CGImageRef red = CGImageSourceCreateImageAtIndex(a, 0, NULL), green = CGImageSourceCreateImageAtIndex(b, 0, NULL);
    CHECK(CGImageGetAlphaInfo(red) == kCGImageAlphaNoneSkipLast && CGImageGetAlphaInfo(green) == kCGImageAlphaLast,
          "neither has the image", "%d %d", CGImageGetAlphaInfo(red), CGImageGetAlphaInfo(green));
    SAME((__bridge id)CGImageGetUTType(red), @"public.png", "where it is from");
    PIXEL(pixel(red, 3, 3), 255, 0, 0, 255, 0, "its upper half");
    PIXEL(pixel(red, 3, 18), half ? 0 : 255, 0, 0, half ? 0 : 255, 0, "its lower half");
    CGImageRelease(red), CGImageRelease(green);
    CFRelease(a), CFRelease(b);
  }
  // The same of the pictures that Xcode puts into an app
  for (int i = 0; i < 4; i++) {
    int channels = i % 2 ? 4 : 3;
    NSData *file = png_of(true, 20, 30, channels, "\x10\x20\x40\x80");
    if (i > 1) file = [file subdataWithRange:NSMakeRange(0, file.length / 2)];
    CGImageSourceRef app = source(file);
    NSDictionary *want = @{
      @"PixelWidth" : @20, @"PixelHeight" : @30, @"Depth" : @8, @"ColorModel" : @"RGB", @"HasAlpha" : @(channels == 4),
      @"{PNG}" : @{@"InterlaceType" : @0}
    };
    SAME(own(app, 0), want, "a PNG of an app");
    SAME([CIImage imageWithData:file].properties, want, "Core Image's of it");
    int a = channels == 4 ? 128 : 255, r = channels == 4 ? 128 : 64;
    PIXEL(of(app, 0, 3, 3), r, r / 2, r / 4, a, 1, "its picture");
    PIXEL(of(app, 0, 3, 28), i > 1 ? 0 : r, i > 1 ? 0 : r / 2, i > 1 ? 0 : r / 4, i > 1 ? 0 : a, 1, "its last rows");
    CFRelease(app);
  }
  CGImageSourceRef in = source(gif(1, 1, 1, 0, 0)), larger = source(gif(2, 2, 1, 0, 0));
  SAME(own(in, 0)[@"HasAlpha"], @NO, "a full GIF");
  SAME(own(larger, 0)[@"HasAlpha"], @YES, "a GIF with nothing in places");
  CFRelease(in), CFRelease(larger);
  // Sizes that are none
  for (int i = 0; i < 4; i++) {
    in = source(png((uint32_t[]){0, 0xFFFF0000, 5, 5}[i], (uint32_t[]){5, 5, 0, 0x80000001}[i], 4, NULL));
    CHECK(!own(in, 0), "no size", "%s", own(in, 0).description.UTF8String);
    CFRelease(in);
  }
}

static void turned(CGImageRef image) {  // the orientation in a PNG, as in a JPEG
  for (int i = 1; i <= 8; i++) {
    NSData *file = written(CFSTR("public.png"), @[ (__bridge id)image ], nil, @{(__bridge id)kCGImagePropertyOrientation : @(i)});
    CGImageSourceRef s = CGImageSourceCreateWithData((__bridge CFDataRef)file, NULL);
    NSDictionary *d = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 0, NULL));
    CHECK([d[(__bridge id)kCGImagePropertyOrientation] ?: @1 intValue] == i, "the orientation of a PNG", "%s", d.description.UTF8String);
    static const UIImageOrientation as[] = {UIImageOrientationUp, UIImageOrientationUpMirrored, UIImageOrientationDown, UIImageOrientationDownMirrored,
                                            UIImageOrientationLeftMirrored, UIImageOrientationRight, UIImageOrientationRightMirrored, UIImageOrientationLeft};
    CHECK([UIImage imageWithData:file].imageOrientation == as[i - 1], "the imageOrientation of a PNG", "%d: %ld", i,
          (long)[UIImage imageWithData:file].imageOrientation);
    CFRelease(s);
  }
}
static void large_animations(void) {
  // 4 KB that stand for 40 GB of pixels: what is asked here is known without decoding any
  CGImageSourceRef in = source(gif(10000, 10000, 99, 5, 3));
  CHECK(CGImageSourceGetCount(in) == 99, "all frames of 10000 x 10000", "%zu", CGImageSourceGetCount(in));
  for (size_t i = 0; i < 99; i++)
    CHECK([own(in, i)[@"PixelWidth"] intValue] == 10000, "its size", "%s", own(in, i).description.UTF8String);
  CFRelease(in);
  in = source(gif(1920, 1080, 300, 5, 0));
  CHECK(CGImageSourceGetCount(in) == 300, "all frames of a long animation", "%zu", CGImageSourceGetCount(in));
  PIXEL(of(in, 299, 0, 299), 0, 255, 0, 255, 0, "its last frame");
  PIXEL(of(in, 299, 0, 0), 255, 0, 0, 255, 0, "over the first one");
  PIXEL(of(in, 10, 0, 10), 255, 0, 0, 255, 0, "and back to an earlier one");
  PIXEL(of(in, 10, 0, 11), 0, 0, 0, 0, 0, "without those after it");
  CHECK(!CGImageSourceCreateImageAtIndex(in, 300, NULL) && !own(in, 300), "no more than that", "one more");
  CFRelease(in);
  // More than cairo can hold: a gap that check.py expects
  in = source(gif(40000, 10, 1, 0, 0));
  CHECK([own(in, 0)[@"PixelWidth"] intValue] == 40000 && !CGImageSourceCreateImageAtIndex(in, 0, NULL),
        "a very wide picture", "%s", own(in, 0).description.UTF8String);
  CFRelease(in);
  // Two corners stay, and what is between them is cleared again and again. To draw the last frame at once is another gap;
  // when it is asked for again it is there.
  NSMutableData *d = gif_head(2000, 2000);
  add_frame(d, CGRectMake(0, 0, 1, 1), true, 5, 0), add_frame(d, CGRectMake(1999, 1999, 1, 1), true, 5, 0);
  for (int i = 0; i < 700; i++) add_frame(d, CGRectMake(1, 0, 1998, 2000), false, 5, 2);
  in = source(d);
  CHECK(CGImageSourceGetCount(in) == 702 && !CGImageSourceCreateImageAtIndex(in, 701, NULL), "too much work", "%zu",
        CGImageSourceGetCount(in));
  PIXEL(of(in, 701, 0, 0), 0, 255, 0, 255, 0, "a corner that stayed");
  PIXEL(of(in, 701, 1, 0), 255, 0, 0, 255, 0, "the last frame");
  CFRelease(in);
}

static void growing_animation(void) {
  NSData *whole = gif(300, 300, 100, 10, 0);
  NSUInteger frame = (whole.length - 1 - 19) / 100;
  CGImageSourceRef in = CGImageSourceCreateIncremental(NULL);
  CGImageSourceUpdateData(in, (__bridge CFDataRef)[whole subdataWithRange:NSMakeRange(0, 13)], false);
  CHECK(CGImageSourceGetCount(in) == 0 && [own(in, 0)[@"PixelWidth"] intValue] == 300, "only its head", "%zu",
        CGImageSourceGetCount(in));
  CGImageRef early = NULL;
  for (size_t n = 1; n <= 100; n++) {
    // The last byte of a frame, which ends it, is not there yet.
    CGImageSourceUpdateData(in, (__bridge CFDataRef)[whole subdataWithRange:NSMakeRange(0, 19 + n * frame - 1)], false);
    CHECK(CGImageSourceGetCount(in) == n, "frames so far", "%zu, not %zu", CGImageSourceGetCount(in), n);
    CHECK(CGImageSourceGetStatus(in) == kCGImageStatusIncomplete &&
              CGImageSourceGetStatusAtIndex(in, n - 1) == kCGImageStatusIncomplete,
          "the last one is not all there", "%d", CGImageSourceGetStatusAtIndex(in, n - 1));
    if (n > 1)
      CHECK(CGImageSourceGetStatusAtIndex(in, 0) == kCGImageStatusComplete &&
                CGImageSourceGetStatusAtIndex(in, n - 2) == kCGImageStatusComplete,
            "those before it are", "%d", CGImageSourceGetStatusAtIndex(in, 0));
    PIXEL(of(in, n - 1, 0, (int)n - 1), n % 2 ? 255 : 0, n % 2 ? 0 : 255, 0, 255, 0, "what came last");
    CGImageRef first = CGImageSourceCreateImageAtIndex(in, 0, NULL);
    if (n == 3) early = CGImageRetain(first);
    if (n == 60) CHECK(first == early, "the first is not decoded again", "it was");
    CGImageRelease(first);
  }
  CGImageRelease(early);
  CGImageSourceUpdateData(in, (__bridge CFDataRef)whole, true);
  CHECK(CGImageSourceGetCount(in) == 100 && CGImageSourceGetStatusAtIndex(in, 99) == kCGImageStatusComplete,
        "all of it", "%d", CGImageSourceGetStatusAtIndex(in, 99));
  PIXEL(of(in, 99, 0, 0), 255, 0, 0, 255, 0, "over the first frame");
  // Another file in the same source: nothing of the old one stays
  CGImageSourceUpdateData(in, (__bridge CFDataRef)gif(300, 300, 1, 0, 0), true);
  PIXEL(of(in, 0, 0, 1), 0, 0, 0, 0, 0, "another file");
  CFRelease(in);
}

// The modules of "https://example.com" at level M, a row in each number, as another encoder has them.
static const uint32_t CODE[25] = {
    0x1fc397f, 0x1044f41, 0x175a45d, 0x1750e5d, 0x175c95d, 0x1052641, 0x1fd557f, 0x0010500, 0x17c107c,
    0x09968a2, 0x1f58f2b, 0x1b96b61, 0x0e436d7, 0x1f1412a, 0x106727b, 0x12227f1, 0x14de1f4, 0x0019f18,
    0x1fc0d57, 0x105991a, 0x175d7f5, 0x17502df, 0x175f20d, 0x10425b9, 0x1fda0ff};
static void codes(void) {
  CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
  CHECK(f && !f.outputImage, "a code without a message", "is there");
  [f setValue:[@"https://example.com" dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
  CIImage *code = f.outputImage;
  RECT(code.extent, 0, 0, 27, 27, 0, "the extent of a code: 25 modules and one of white on each side");
  // As apps show it: enlarged, and drawn by UIKit.
  UIImage *large = [UIImage imageWithCIImage:[code imageByApplyingTransform:CGAffineTransformMakeScale(4, 4)]];
  UIGraphicsBeginImageContextWithOptions(large.size, YES, 1);
  [large drawAtPoint:CGPointZero];
  CGImageRef drawn = UIGraphicsGetImageFromCurrentImageContext().CGImage;
  CHECK(CGImageGetWidth(drawn) == 108, "a code four times as large", "%zu", CGImageGetWidth(drawn));
  int wrong = 0;  // enlarging blends linear light: a dark one among white ones is up to 133 there, the opposite 227
  for (int y = -1; y < 26; y++)
    for (int x = -1; x < 26; x++) {
      bool dark = x >= 0 && y >= 0 && x < 25 && y < 25 && CODE[y] >> (24 - x) & 1;
      wrong += (pixel(drawn, 4 * x + 6, 4 * y + 6).r < 180) != dark;
    }
  CHECK(!wrong, "its modules", "%d of 729 differ", wrong);
  UIGraphicsEndImageContext();
  [f setValue:@"H" forKey:@"inputCorrectionLevel"];
  RECT(f.outputImage.extent, 0, 0, 31, 31, 0, "a code that forgives more is larger");
  [f setValue:[NSMutableData dataWithLength:3000] forKey:@"inputMessage"];
  CHECK(!f.outputImage, "too long a message for a code", "has one");
}

void filters(void) {
  codes();
  CGImageRef image = halves();
  core_image(image);
  v_image(image);
  animations(image);
  what_files_say();
  turned(image);
  large_animations();
  growing_animation();
  CGImageRelease(image);
  NSValue *box = @(CGRectMake(1, 2, 3, 4)), *insets = @(UIEdgeInsetsMake(1, 2, 3, 4));
  RECT(box.CGRectValue, 1, 2, 3, 4, 0, "a boxed rectangle");
  CHECK(insets.UIEdgeInsetsValue.right == 4 && [insets isEqual:[NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake(1, 2, 3, 4)]], "boxed insets", "differ");
}
