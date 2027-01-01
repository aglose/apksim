// WebP files that were written for this test: without loss and with, with alpha, turned by EXIF, moving.
#import <ImageIO/ImageIO.h>
#import "check.h"

static NSData *file(NSString *text) { return [[NSData alloc] initWithBase64EncodedString:text options:0]; }
static NSString *const LOSSLESS = @"UklGRjYAAABXRUJQVlA4TCoAAAAvA0AAEB8gJCCI/g92Q0hAEP0fTEiQkP3/V4EAIZ1yMXbgVeJclRH9jwA=";
static NSString *const LOSSY = @"UklGRjwAAABXRUJQVlA4IDAAAAAQAgCdASoQAAgAAUAmJaACdLoB+AH4AAPIAP7scN/97BU5Nb/wff/bs2yr4/lMAAA=";
static NSString *const ALPHA = @"UklGRnAAAABXRUJQVlA4WAoAAAAQAAAADwAADwAAQUxQSBIAAAABDzD/ERFCLJjMX7o7g4j+hy5WUDggOAAAABACAJ0BKhAAEAAAwBIloAJ0ugH4AfqAA8gA/vdm//86m3/2Mw2pvjN/9Nm//h/sk5EV/9yVAAAA";
static NSString *const TURNED = @"UklGRlIAAABXRUJQVlA4WAoAAAAIAAAABwAAAwAAVlA4TBEAAAAvB8AAAAdQiirUo/+BiOh/AABFWElGGgAAAE1NACoAAAAIAAEBEgADAAAAAQAGAAAAAAAA";
static NSString *const MOVING = @"UklGRrYAAABXRUJQVlA4WAoAAAASAAAABwAABwAAQU5JTQYAAAAAAAAAAwBBTk1GKAAAAAAAAAAAAAcAAAcAACgAAAJWUDhMDwAAAC8HwAEABxD9j/4HIqL/AQBBTk1GKAAAAAEAAAEAAAMAAAMAAHgAAABWUDhMDwAAAC8DwAAABxDR//4HIqL/AQBBTk1GKgAAAAAAAAAAAAcAAAcAAPQBAAJWUDhMEQAAAC8HwAEQDzD/EfMfjMJH9D8AAA==";

void webp(void) {
  UIImage *i = [UIImage imageWithData:file(LOSSLESS)];
  CHECK(CGSizeEqualToSize(i.size, CGSizeMake(4, 2)), "size without loss", "%g x %g", i.size.width, i.size.height);
  PIXEL(pixel(i.CGImage, 0, 0), 255, 0, 0, 255, 0, "red");
  PIXEL(pixel(i.CGImage, 3, 0), 0, 0, 255, 128, 1, "half clear blue");
  PIXEL(pixel(i.CGImage, 0, 1), 0, 255, 0, 255, 0, "green");
  PIXEL(pixel(i.CGImage, 1, 1), 0, 0, 0, 0, 0, "clear");
  i = [UIImage imageWithData:file(LOSSY)];
  CHECK(i.size.width == 16 && i.size.height == 8, "size with loss", "%g x %g", i.size.width, i.size.height);
  PIXEL(pixel(i.CGImage, 8, 4), 0, 128, 255, 255, 6, "with loss");
  i = [UIImage imageWithData:file(ALPHA)];
  PIXEL(pixel(i.CGImage, 2, 8), 0, 0, 0, 0, 0, "alpha beside a picture with loss");
  PIXEL(pixel(i.CGImage, 13, 8), 0, 200, 0, 255, 8, "opaque beside it");
  i = [UIImage imageWithData:file(TURNED)];
  CHECK(i.imageOrientation == UIImageOrientationRight && i.size.width == 4 && i.size.height == 8, "EXIF", "%ld, %g x %g", (long)i.imageOrientation, i.size.width, i.size.height);

  CGImageSourceRef s = CGImageSourceCreateWithData((__bridge CFDataRef)file(MOVING), NULL);
  SAME((__bridge id)CGImageSourceGetType(s), @"org.webmproject.webp", "type");
  CHECK(CGImageSourceGetCount(s) == 3, "frames", "%zu", CGImageSourceGetCount(s));
  NSDictionary *all = CFBridgingRelease(CGImageSourceCopyProperties(s, NULL)), *first = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 0, NULL)),
               *second = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 1, NULL));
  NSString *own = (__bridge id)kCGImagePropertyWebPDictionary;
  SAME(all[own][(__bridge id)kCGImagePropertyWebPLoopCount], @3, "loops");
  NEAR([first[own][(__bridge id)kCGImagePropertyWebPUnclampedDelayTime] doubleValue], .04, 1e-6, "delay as it is");
  NEAR([first[own][(__bridge id)kCGImagePropertyWebPDelayTime] doubleValue], .1, 1e-6, "least delay");
  NEAR([second[own][(__bridge id)kCGImagePropertyWebPDelayTime] doubleValue], .12, 1e-6, "delay");
  for (int k = 2; k >= 0; k--) {  // backwards, so that what lies below is made anew
    CGImageRef frame = CGImageSourceCreateImageAtIndex(s, (size_t)k, NULL);
    if (k == 2) { PIXEL(pixel(frame, 1, 1), 0, 0, 0, 0, 0, "third, left"); PIXEL(pixel(frame, 6, 1), 0, 255, 0, 255, 0, "third, right"); }
    if (k == 1) { PIXEL(pixel(frame, 0, 0), 255, 0, 0, 255, 0, "second, around"); PIXEL(pixel(frame, 3, 3), 0, 0, 255, 255, 0, "second, within"); }
    if (k == 0) PIXEL(pixel(frame, 3, 3), 255, 0, 0, 255, 0, "first");
    CGImageRelease(frame);
  }
  CFRelease(s);
  // Broken ones: cut off anywhere, and a size that no memory is asked for
  NSData *whole = file(ALPHA);
  for (NSUInteger n = 0; n < whole.length; n++) CHECK(![UIImage imageWithData:[whole subdataWithRange:NSMakeRange(0, n)]], "cut off", "at %lu", (unsigned long)n);
  NSMutableData *vast = [file(MOVING) mutableCopy];
  memset((uint8_t *)vast.mutableBytes + 24, 0xFF, 6);
  CHECK(![UIImage imageWithData:vast], "vast", "there is a picture");
}
