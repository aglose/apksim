// CIRAWFilter with digital negatives that are made here, and chains of filters as one.
#import <CoreImage/CoreImage.h>
#import "more.h"

@interface PicturesPage : Page
@end

typedef struct { uint16_t tag, type; uint32_t count, value; } Tag;
static void put2(NSMutableData *d, uint16_t v) { [d appendBytes:&v length:2]; }
static void put4(NSMutableData *d, uint32_t v) { [d appendBytes:&v length:4]; }

// Lossless JPEG with two components, that is two neighbours of a row for each of its places; every length of a difference has a code of five bits.
static NSData *squeezed(const uint16_t *v, int w, int h) {
  NSMutableData *d = [NSMutableData data];
  __block uint64_t bits = 0;
  __block int many = 0;
  void (^byte)(int) = ^(int b) { uint8_t c = (uint8_t)b; [d appendBytes:&c length:1]; };
  void (^write)(uint32_t, int) = ^(uint32_t b, int n) {
    bits = bits << n | (b & ((1u << n) - 1)), many += n;
    while (many >= 8) {
      int c = bits >> (many - 8) & 255;
      byte(c), many -= 8;
      if (c == 255) byte(0);
    }
  };
  static const uint8_t start[] = {0xFF, 0xD8, 0xFF, 0xC4, 0, 19 + 16, 0, 0, 0, 0, 0, 16, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
  [d appendBytes:start length:sizeof start];
  for (int i = 0; i < 16; i++) byte(i);
  const uint8_t frame[] = {0xFF, 0xC3, 0, 14, 16, h >> 8, h & 255, w / 2 >> 8, w / 2 & 255, 2, 0, 0x11, 0, 1, 0x11, 0, 0xFF, 0xDA, 0, 10, 2, 0, 0, 1, 0, 1, 0, 0};
  [d appendBytes:frame length:sizeof frame];
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      int guess = x >= 2 ? v[y * w + x - 2] : y ? v[(y - 1) * w + x] : 1 << 15, off = (int16_t)(v[y * w + x] - guess), n = 0;
      while (abs(off) >> n) n++;
      write(n, 5);
      if (n) write(off < 0 ? off + (1 << n) - 1 : off, n);
    }
  if (many) write(0x7F, 8 - many);
  byte(0xFF), byte(0xD9);
  return d;
}
// 64 x 48 places, red green / green blue: grey to the left, red to the right, with a row of white at the top. `turn` is EXIF's.
// With `masked`, two places at every edge are ones that get no light, and the file says so.
static NSData *negative(BOOL jpeg, int turn, const int neutral[3], BOOL masked) {
  enum { W = 64, H = 48 };
  uint16_t v[W * H];
  for (int y = 0; y < H; y++)
    for (int x = 0; x < W; x++) {
      int c = (y & 1) + (x & 1);
      double light = y < 8 ? 1 : x < W / 2 ? 0.25 : c == 0 ? 0.5 : 0.05;
      v[y * W + x] = (uint16_t)(1000 + light * neutral[c] / 100.0 * 60000);  // the brightest colour of the light is 100
    }
  if (masked)
    for (int i = 0; i < W * H; i++) if (i % W < 2 || i % W >= W - 2 || i / W < 2 || i / W >= H - 2) v[i] = 0;
  NSData *pixels = jpeg ? squeezed(v, W, H) : [NSData dataWithBytes:v length:sizeof v];
  NSMutableData *d = [NSMutableData dataWithBytes:"II*\0" length:4], *more = [NSMutableData data];
  // sRGB's matrix, from XYZ, in 10000ths
  static const int matrix[9] = {32405, -15371, -4985, -9693, 18760, 416, 556, -2040, 10572};
  Tag tags[32];
  int n = 0;
  uint32_t body = 8 + 2 + 12 * (masked ? 23 : 22) + 4;
#define ADD(...) tags[n++] = (Tag){__VA_ARGS__}
  uint32_t at = body;
  uint32_t matrixAt = at, neutralAt = at + 72, makeAt = neutralAt + 24, modelAt = makeAt + 8, areaAt = modelAt + 12, pixelsAt = areaAt + 16;
  for (int i = 0; i < 9; i++) put4(more, (uint32_t)matrix[i]), put4(more, 10000);
  for (int i = 0; i < 3; i++) put4(more, (uint32_t)neutral[i]), put4(more, 100);
  [more appendBytes:"Checker\0" length:8], [more appendBytes:"Leftover 1\0\0" length:12];
  put4(more, 2), put4(more, 2), put4(more, H - 2), put4(more, W - 2);  // top, left, bottom, right
  [more appendData:pixels];
  ADD(254, 4, 1, 0); ADD(256, 4, 1, W); ADD(257, 4, 1, H); ADD(258, 3, 1, 16); ADD(259, 3, 1, jpeg ? 7 : 1); ADD(262, 3, 1, 32803);
  ADD(271, 2, 8, makeAt); ADD(272, 2, 11, modelAt); ADD(273, 4, 1, pixelsAt); ADD(274, 3, 1, turn); ADD(277, 3, 1, 1); ADD(278, 4, 1, H); ADD(279, 4, 1, (uint32_t)pixels.length);
  ADD(33421, 3, 2, 2 | 2 << 16); ADD(33422, 1, 4, 0 | 1 << 8 | 1 << 16 | 2 << 24); ADD(50706, 1, 4, 1 | 4 << 8); ADD(50714, 4, 1, 1000); ADD(50717, 4, 1, 61000);
  ADD(50721, 10, 9, matrixAt); ADD(50728, 5, 3, neutralAt); ADD(50778, 3, 1, 21); ADD(50779, 3, 1, 0);
  if (masked) ADD(50829, 4, 4, areaAt);
  put4(d, 8), put2(d, (uint16_t)n);
  for (int i = 0; i < n; i++) put2(d, tags[i].tag), put2(d, tags[i].type), put4(d, tags[i].count), put4(d, tags[i].value);
  put4(d, 0);
  NSCAssert(d.length == body, @"%lu bytes before the values, not %u", (unsigned long)d.length, body);
  [d appendData:more];
  return d;
}
static void look(CIImage *image, double x, double y, int out[3]) {  // sRGB, 0...255
  static CIContext *context;
  if (!context) context = [CIContext context];
  uint8_t p[4] = {0};
  CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  [context render:image toBitmap:p rowBytes:4 bounds:CGRectMake(x, y, 1, 1) format:kCIFormatRGBA8 colorSpace:s];
  CGColorSpaceRelease(s);
  for (int i = 0; i < 3; i++) out[i] = p[i];
}
static BOOL near(const int a[3], int r, int g, int b) { return abs(a[0] - r) <= 3 && abs(a[1] - g) <= 3 && abs(a[2] - b) <= 3; }

static void raw(PicturesPage *page) {
  static const int plain[3] = {100, 100, 100}, warm[3] = {100, 83, 50};
  int c[3];
  for (int jpeg = 0; jpeg < 2; jpeg++) {
    CIRAWFilter *f = [CIRAWFilter filterWithImageData:negative(jpeg, 1, plain, NO) identifierHint:@"com.adobe.raw-image"];
    CHECK(f && f.nativeSize.width == 64 && f.nativeSize.height == 48, "a negative, %s", jpeg ? "lossless JPEG" : "plain");
    f.boostAmount = 0;
    CIImage *i = f.outputImage;
    CHECK(CGRectEqualToRect(i.extent, CGRectMake(0, 0, 64, 48)), "its image: %@", NSStringFromCGRect(i.extent));
    look(i, 12, 10, c);
    CHECK(near(c, 137, 137, 137), "a quarter of the light: %d %d %d", c[0], c[1], c[2]);
    look(i, 50, 10, c);
    CHECK(near(c, 188, 63, 63), "red: %d %d %d", c[0], c[1], c[2]);
    look(i, 20, 45, c);
    CHECK(near(c, 255, 255, 255), "white, at the top: %d %d %d", c[0], c[1], c[2]);
    f.exposure = 1;
    look(f.outputImage, 12, 10, c);
    CHECK(near(c, 188, 188, 188), "a stop more: %d %d %d", c[0], c[1], c[2]);
    f.exposure = 0, f.boostAmount = 1;
    look(f.outputImage, 50, 10, c);
    CHECK(c[0] > 188, "the curve makes it brighter: %d %d %d", c[0], c[1], c[2]);
  }
  CIRAWFilter *edged = [CIRAWFilter filterWithImageData:negative(NO, 1, plain, YES) identifierHint:nil];
  edged.boostAmount = 0;
  CHECK(CGRectEqualToRect(edged.outputImage.extent, CGRectMake(0, 0, 60, 44)), "without the edge that got no light: %@", NSStringFromCGRect(edged.outputImage.extent));
  look(edged.outputImage, 59, 10, c);
  CHECK(near(c, 188, 63, 63), "the last column has only colours from inside: %d %d %d", c[0], c[1], c[2]);
  look(edged.outputImage, 12, 0, c);
  CHECK(near(c, 137, 137, 137), "and so has the last row: %d %d %d", c[0], c[1], c[2]);
  CIRAWFilter *f = [CIRAWFilter filterWithImageData:negative(NO, 6, warm, NO) identifierHint:nil];
  f.boostAmount = 0;
  CHECK(f.orientation == 6 && CGRectEqualToRect(f.outputImage.extent, CGRectMake(0, 0, 48, 64)) && f.nativeSize.width == 64, "it is turned: %@", NSStringFromCGRect(f.outputImage.extent));
  look(f.outputImage, 10, 50, c);
  CHECK(near(c, 137, 137, 137), "what the camera sees of white is balanced: %d %d %d", c[0], c[1], c[2]);
  float was = f.neutralTemperature;
  f.neutralTemperature = was + 2000;
  look(f.outputImage, 10, 50, c);
  CHECK(c[0] > c[2] + 5, "for a colder light the image is warmer: %d %d %d", c[0], c[1], c[2]);
  CHECK(fabsf(f.neutralTemperature - was - 2000) < 100, "%f and then %f", was, f.neutralTemperature);
  f.neutralLocation = CGPointMake(10, 50);
  look(f.outputImage, 10, 50, c);
  CHECK(abs(c[0] - c[1]) <= 3 && abs(c[2] - c[1]) <= 3, "the place that was chosen is grey: %d %d %d", c[0], c[1], c[2]);
  f.scaleFactor = 0.25;
  CHECK(CGRectEqualToRect(CGRectIntegral(f.outputImage.extent), CGRectMake(0, 0, 12, 16)), "a quarter: %@", NSStringFromCGRect(f.outputImage.extent));
  CHECK([f.properties[(id)kCGImagePropertyTIFFDictionary][(id)kCGImagePropertyTIFFModel] isEqual:@"Leftover 1"], "%@", f.properties);
  f.scaleFactor = 1, f.linearSpaceFilter = [CIFilter filterWithName:@"CIColorInvert"];
  look(f.outputImage, 10, 50, c);
  CHECK(c[0] > 200, "a filter before the curve: %d %d %d", c[0], c[1], c[2]);
  CHECK(!f.sharpnessSupported && !f.previewImage && !f.semanticSegmentationSkyMatte, "what is not there says so");
  f.decoderVersion = CIRAWDecoderVersionNone;
  CHECK(!f.outputImage, "no image for a version that is not supported");
  CHECK(![CIRAWFilter filterWithImageData:[@"not a picture" dataUsingEncoding:NSUTF8StringEncoding] identifierHint:nil], "no filter for anything else");
  NSData *whole = negative(YES, 1, plain, NO);
  int made = 0;
  for (NSUInteger cut = 0; cut < whole.length; cut += 37) {  // files that end too soon, and with other bytes in them
    NSMutableData *bad = [[whole subdataWithRange:NSMakeRange(0, cut)] mutableCopy];
    made += [CIRAWFilter filterWithImageData:bad identifierHint:nil] != nil;
    bad = [whole mutableCopy];
    ((uint8_t *)bad.mutableBytes)[cut] ^= 0x5A;
    [[CIRAWFilter filterWithImageData:bad identifierHint:nil].outputImage extent];
  }
  CHECK(YES, "broken files do no harm: %d that ended too soon were read as far as they went", made);
  UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(40, 100, 256, 192)];
  v.image = [UIImage imageWithCGImage:(__bridge CGImageRef)CFBridgingRelease([[CIContext context] createCGImage:[CIRAWFilter filterWithImageData:whole identifierHint:nil].outputImage fromRect:CGRectMake(0, 0, 64, 48)])];
  [page.view addSubview:v];
}

static void chain(void) {
  int c[3];
  CIImage *grey = [[CIImage imageWithColor:[CIColor colorWithRed:0.2 green:0.4 blue:0.6]] imageByCroppingToRect:CGRectMake(0, 0, 8, 8)];
  CIFilter *invert = [CIFilter filterWithName:@"CIColorInvert"], *mono = [CIFilter filterWithName:@"CIColorControls"];
  CIFilterGenerator *g = [CIFilterGenerator filterGenerator];
  [g connectObject:invert withKey:kCIOutputImageKey toObject:mono withKey:kCIInputImageKey];
  [g exportKey:kCIInputImageKey fromObject:invert withName:nil];
  [g exportKey:kCIInputSaturationKey fromObject:mono withName:@"inputStrength"];
  [g exportKey:kCIOutputImageKey fromObject:mono withName:nil];
  [g setAttributes:@{kCIAttributeDisplayName:@"Strength"} forExportedKey:@"inputStrength"];
  g.classAttributes = @{kCIAttributeFilterDisplayName:@"Inverse", kCIAttributeFilterCategories:@[ kCICategoryColorEffect ]};
  CHECK(g.exportedKeys.count == 3 && [g.exportedKeys[@"inputStrength"][kCIFilterGeneratorExportedKey] isEqual:kCIInputSaturationKey], "%@", g.exportedKeys);
  CIFilter *f = [g filter];
  CHECK(([f.inputKeys isEqual:@[ kCIInputImageKey, @"inputStrength" ]]) && [f.outputKeys isEqual:@[ kCIOutputImageKey ]], "%@ %@", f.inputKeys, f.outputKeys);
  CHECK([f.attributes[@"inputStrength"][kCIAttributeDisplayName] isEqual:@"Strength"], "%@", f.attributes);
  [f setValue:grey forKey:kCIInputImageKey];
  look(f.outputImage, 4, 4, c);
  CHECK(c[0] > c[1] && c[1] > c[2], "inverted: %d %d %d", c[0], c[1], c[2]);
  CIFilter *other = [f copy];
  [other setValue:@0 forKey:@"inputStrength"];
  look(other.outputImage, 4, 4, c);
  CHECK(abs(c[0] - c[2]) < 3, "a copy without its colours: %d %d %d", c[0], c[1], c[2]);
  look(f.outputImage, 4, 4, c);
  CHECK(c[0] > c[2] + 20 && ![invert valueForKey:kCIInputImageKey], "the first one, and the app's own, are as they were: %d %d %d", c[0], c[1], c[2]);
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"chain.cifilter"]];
  CHECK([g writeToURL:url atomically:YES], "it is written");
  CIFilterGenerator *read = [CIFilterGenerator filterGeneratorWithContentsOfURL:url];
  CHECK(read.exportedKeys.count == 3, "and read: %@", read.exportedKeys);
  [read registerFilterName:@"CheckInverse"];
  f = [CIFilter filterWithName:@"CheckInverse" keysAndValues:kCIInputImageKey, grey, @"inputStrength", @0, nil];
  look(f.outputImage, 4, 4, c);
  CHECK([f.name isEqual:@"CheckInverse"] && c[0] && abs(c[0] - c[2]) < 3, "by its name: %d %d %d", c[0], c[1], c[2]);
  CHECK([[CIFilter filterNamesInCategory:kCICategoryColorEffect] containsObject:@"CheckInverse"], "among the names");
  [g disconnectObject:invert withKey:kCIOutputImageKey toObject:mono withKey:kCIInputImageKey];
  [g removeExportedKey:@"inputStrength"];
  f = [g filter];
  [f setValue:grey forKey:kCIInputImageKey];
  CHECK(!f.outputImage && g.exportedKeys.count == 2, "taken apart");
  // One that goes round in a circle ends.
  [g connectObject:invert withKey:kCIOutputImageKey toObject:mono withKey:kCIInputImageKey];
  [g connectObject:mono withKey:kCIOutputImageKey toObject:invert withKey:kCIInputImageKey];
  (void)[g filter].outputImage;
  CHECK(YES, "a circle");
  // The defaults are those of the keys that the filter shows; what is set inside belongs to the chain.
  CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"], *dull = [CIFilter filterWithName:@"CIColorControls"];
  [blur setValue:@30 forKey:kCIInputRadiusKey], [dull setValue:@0.25 forKey:kCIInputSaturationKey];
  g = [CIFilterGenerator filterGenerator];
  [g connectObject:blur withKey:kCIOutputImageKey toObject:dull withKey:kCIInputImageKey];
  [g exportKey:kCIInputImageKey fromObject:blur withName:nil];
  [g exportKey:kCIInputSaturationKey fromObject:dull withName:@"inputStrength"];
  [g exportKey:kCIOutputImageKey fromObject:dull withName:nil];
  f = [g filter];
  [f setValue:grey forKey:kCIInputImageKey];
  CGRect before = f.outputImage.extent;
  [f setDefaults];
  CHECK(before.size.width > 8 && CGRectEqualToRect(f.outputImage.extent, before), "the radius that nobody sees stays: %@ %@", NSStringFromCGRect(before), NSStringFromCGRect(f.outputImage.extent));
  CHECK([[f valueForKey:@"inputStrength"] doubleValue] == 1, "a key that is shown gets its default: %@", [f valueForKey:@"inputStrength"]);
}

@implementation PicturesPage
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  raw(self), chain();
  NSLog(@"done Pictures");
}
@end
