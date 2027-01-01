// Finds codes and sheets in pictures as apps do: with requests on a queue of their own, from images, camera buffers and files, in any
// orientation, and with Core Image's detector. The codes of bars and the Aztec code were made by another program.
#import <CoreImage/CIFilterBuiltins.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>

static int failed;
#define CHECK(ok, ...) do { if (!(ok)) { failed++; NSLog(@"FAILED line %d: %s %@", __LINE__, #ok, [NSString stringWithFormat:@"" __VA_ARGS__]); } } while (0)

// Modules in rows, one bit each; `tall` for codes of bars.
typedef struct { const char *hex; int w, h, tall; } Code;
static const Code EAN = {"a353af7a259aa14285d2166a", 95, 1, 40}, C128 = {"d218a2c8650ca11ea6e4e6ce5d33664b090d0b2ef59c8b1c5aef63ac", 222, 1, 40}, AZTEC = {"073c52a1c029ffe301bafbf5154aafd45e6fa24076ffe830299eed5a80", 15, 15},
                  GS1 = {"3fcf02dc91cabc844203d532dffd4f017b2fa3cd1614aac0b4535efb02c05baffdc0f23433e54cbf41bb6aa0a90", 19, 19},  // 010401234512345621A%B
                  MATRIX = {"aaaaaab60e1198989fcadc8717e293d52b75e29bffa47acaebbdd2b6c7b403ae18b46acbffffff", 26, 12},  // the same
                  PDF417 = {"ff547abc3eaf95ef0f5787f453fea8f5787d5f2bde1eaf0fe8a7fd51eaf0fabe57bc3d5e1fd14ffaa3f51dc5c6f3647eae3fa29ff547ea3b8b8de6c8fd5c7f453fea8fd477171bcd91fab8fe8a7fd51d5f88f9a63ae3a8fdfd14ffaa3abf11f34c75c751fbfa29ff54757e23e698eb8ea3f7f453fea8af3c68983779d5e78fe8a7fd515e78d1306ef3abcf1fd14ffaa2bcf1a260dde7579e3fa29ff5475c3233e5f58eeb987f453fea8eb86467cbeb1dd730fe8a7fd51d70c8cf97d63bae61fd148", 103, 15};  // A
static void draw(Code c, CGFloat x, CGFloat y, CGFloat unit) {
  CGContextRef g = UIGraphicsGetCurrentContext();
  CGContextSetGrayFillColor(g, 0, 1);
  int tall = c.tall ?: 1;
  for (int i = 0; i < c.w * c.h; i++) {
    char digit[2] = {c.hex[i / 4], 0};
    if (strtol(digit, NULL, 16) >> (3 - i % 4) & 1) CGContextFillRect(g, CGRectMake(x + i % c.w * unit, y + i / c.w * unit, unit, unit * tall));
  }
}
static UIImage *picture(CGSize size, void (^with)(void)) {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1, f.opaque = YES;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [[UIColor whiteColor] setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    with();
  }];
}
static UIImage *qr_of(NSData *message, CGFloat unit) {
  CIFilter<CIQRCodeGenerator> *f = [CIFilter QRCodeGenerator];
  f.message = message;
  f.correctionLevel = @"M";
  CIImage *big = [f.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(unit, unit)];
  CGImageRef image = [[CIContext context] createCGImage:big fromRect:big.extent];
  UIImage *out = [UIImage imageWithCGImage:image];
  CGImageRelease(image);
  return out;
}
static UIImage *qr(NSString *text, CGFloat unit) { return qr_of([text dataUsingEncoding:NSUTF8StringEncoding], unit); }
static BOOL near(CGPoint a, CGPoint b, double by) { return fabs(a.x - b.x) <= by && fabs(a.y - b.y) <= by; }

// The counter of a shop: a QR code askew on a card, an EAN and a Code 128 label, an Aztec ticket. 600 by 800.
static const CGPoint QR_AT = {170, 180};
static UIImage *counter(void) {
  UIImage *code = qr(@"https://example.com/table/7?q=caf\u00e9", 6);
  return picture(CGSizeMake(600, 800), ^{
    [[UIColor colorWithRed:0.45 green:0.33 blue:0.22 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, 600, 800));
    CGContextRef g = UIGraphicsGetCurrentContext();
    CGContextSaveGState(g);
    CGContextTranslateCTM(g, QR_AT.x, QR_AT.y);
    CGContextRotateCTM(g, 0.3);
    [[UIColor whiteColor] setFill];
    UIRectFill(CGRectMake(-120, -120, 240, 240));
    [code drawAtPoint:CGPointMake(-code.size.width / 2, -code.size.height / 2)];
    CGContextRestoreGState(g);
    [[UIColor whiteColor] setFill];
    UIRectFill(CGRectMake(330, 80, 240, 130));
    draw(EAN, 355, 100, 2);
    [[UIColor whiteColor] setFill];
    UIRectFill(CGRectMake(40, 420, 520, 120));
    draw(C128, 80, 440, 2);
    [[UIColor whiteColor] setFill];
    UIRectFill(CGRectMake(200, 580, 200, 200));
    draw(AZTEC, 300 - AZTEC.w * 4, 680 - AZTEC.h * 4, 8);
  });
}

static NSArray<VNBarcodeObservation *> *scan(VNImageRequestHandler *handler, NSArray *only, CGRect region) {
  VNDetectBarcodesRequest *r = [VNDetectBarcodesRequest new];
  if (only) r.symbologies = only;
  r.regionOfInterest = region;
  NSError *error = nil;
  CHECK([handler performRequests:@[ r ] error:&error], @"%@", error);
  return r.results;
}
static VNBarcodeObservation *find(NSArray<VNBarcodeObservation *> *all, VNBarcodeSymbology kind) {
  for (VNBarcodeObservation *o in all) if ([o.symbology isEqual:kind]) return o;
  return nil;
}
static const CGRect ALL = {{0, 0}, {1, 1}};

static void images(void) {
  UIImage *photo = counter();
  NSArray<VNBarcodeObservation *> *all = scan([[VNImageRequestHandler alloc] initWithCGImage:photo.CGImage options:@{}], nil, ALL);
  CHECK(all.count == 4, @"%@", all);
  VNBarcodeObservation *q = find(all, VNBarcodeSymbologyQR);
  CHECK([q.payloadStringValue isEqual:@"https://example.com/table/7?q=caf\u00e9"], @"%@", q);
  CHECK([find(all, VNBarcodeSymbologyEAN13).payloadStringValue isEqual:@"4006381333931"]);
  CHECK([find(all, VNBarcodeSymbologyCode128).payloadStringValue isEqual:@"Hello-128 abc123456"]);
  CHECK([find(all, VNBarcodeSymbologyAztec).payloadStringValue isEqual:@"AB"]);
  // From 0 to 1, from the lower left: the middle of the code, and its first corner up and to the left of it, as it is turned.
  CGPoint middle = {CGRectGetMidX(q.boundingBox) * 600, (1 - CGRectGetMidY(q.boundingBox)) * 800};
  CHECK(near(middle, QR_AT, 3), @"%@", NSStringFromCGPoint(middle));
  double half = [(CIQRCodeDescriptor *)q.barcodeDescriptor symbolVersion] * 4 + 17, c = cos(0.3), s = sin(0.3);
  half = half * 6 / 2;
  CGPoint corner = VNImagePointForNormalizedPoint(q.topLeft, 600, 800);
  corner.y = 800 - corner.y;
  CHECK(near(corner, CGPointMake(QR_AT.x - half * c + half * s, QR_AT.y - half * s - half * c), 3), @"%@", NSStringFromCGPoint(corner));
  CHECK(q.confidence > 0 && q.uuid && q.payloadData.length && !q.isColorInverted);

  // Only what is asked for, only where it is asked for; what is found in a part is told in the part's own coordinates.
  VNImageRequestHandler *h = [[VNImageRequestHandler alloc] initWithCGImage:photo.CGImage options:@{}];
  CHECK(scan(h, @[ VNBarcodeSymbologyEAN13 ], ALL).count == 1);
  CGRect part = CGRectMake(0.5, 0.7, 0.5, 0.3);
  all = scan(h, nil, part);
  CHECK(all.count == 1 && [all[0].symbology isEqual:VNBarcodeSymbologyEAN13], @"%@", all);
  CGRect box = VNImageRectForNormalizedRectUsingRegionOfInterest(all[0].boundingBox, 600, 800, part);
  CHECK(fabs(CGRectGetMidX(box) - 450) < 4 && box.size.width > 180 && box.size.width < 200, @"%@", NSStringFromCGRect(box));
  VNDetectBarcodesRequest *wrong = [VNDetectBarcodesRequest new];
  wrong.regionOfInterest = CGRectMake(0.5, 0.5, 0.7, 0.2);
  NSError *error = nil;
  CHECK(![h performRequests:@[ wrong ] error:&error] && [error.domain isEqual:VNErrorDomain] && error.code == VNErrorInvalidArgument, @"%@", error);
  // What an earlier picture had is not there after a call that fails.
  __block NSArray *seen = nil;
  VNDetectBarcodesRequest *again_ = [[VNDetectBarcodesRequest alloc] initWithCompletionHandler:^(VNRequest *r, NSError *e) { seen = r.results; }];
  CHECK([h performRequests:@[ again_ ] error:nil] && seen.count == 4 && again_.results.count == 4);
  again_.regionOfInterest = wrong.regionOfInterest;
  CHECK(![h performRequests:@[ again_ ] error:nil] && !seen && !again_.results, @"%@ %@", seen, again_.results);

  if (!q.barcodeDescriptor) return;
  // The descriptor makes the same code again.
  CIFilter *again = [CIFilter filterWithName:@"CIBarcodeGenerator" withInputParameters:@{@"inputBarcodeDescriptor" : q.barcodeDescriptor}];
  CIImage *small = [again.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(4, 4)];
  all = scan([[VNImageRequestHandler alloc] initWithCIImage:small options:@{}], nil, ALL);
  CHECK(all.count == 1 && [all[0].payloadStringValue isEqual:q.payloadStringValue], @"%@", all);
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:q requiringSecureCoding:YES error:&error];
  VNBarcodeObservation *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[VNBarcodeObservation class] fromData:kept error:&error];
  CHECK([back isEqual:q] && [back.payloadStringValue isEqual:q.payloadStringValue] && CGPointEqualToPoint(back.topLeft, q.topLeft) &&
        [back.barcodeDescriptor isEqual:q.barcodeDescriptor], @"%@ %@", back, error);
}

// Bytes of which the code does not say what characters they are, and data after GS1's rules.
static void characters(void) {
  const struct { NSString *text; NSStringEncoding as; } ALL_[] = {
      {@"Stra\u00dfe \u00c4\u00d6\u00dc", NSISOLatin1StringEncoding}, {@"\u00e9lan, pi\u00f1ata", NSISOLatin1StringEncoding}, {@"Gr\u00f6\u00dfe", NSUTF8StringEncoding},
      {@"\u6771\u4eac\u99c5", NSShiftJISStringEncoding}, {@"\u30ab\u30e1\u30e9 100\u5186", NSShiftJISStringEncoding}};
  for (size_t i = 0; i < sizeof ALL_ / sizeof *ALL_; i++) {
    UIImage *code = qr_of([ALL_[i].text dataUsingEncoding:ALL_[i].as], 5);
    UIImage *photo = picture(CGSizeMake(code.size.width + 60, code.size.height + 60), ^{ [code drawAtPoint:CGPointMake(30, 30)]; });
    NSString *got = scan([[VNImageRequestHandler alloc] initWithCGImage:photo.CGImage options:@{}], nil, ALL).firstObject.payloadStringValue;
    CHECK([got isEqual:ALL_[i].text], @"%@, not %@", got, ALL_[i].text);
  }
  UIImage *photo = picture(CGSizeMake(200, 200), ^{ draw(GS1, 40, 40, 6); });
  VNBarcodeObservation *o = scan([[VNImageRequestHandler alloc] initWithCGImage:photo.CGImage options:@{}], nil, ALL).firstObject;
  CHECK(o.isGS1DataCarrier && [o.payloadStringValue isEqual:@"010401234512345621A%B"], @"%@ %d", o.payloadStringValue, o.isGS1DataCarrier);
  photo = picture(CGSizeMake(300, 200), ^{ draw(MATRIX, 60, 40, 6); });
  o = scan([[VNImageRequestHandler alloc] initWithCGImage:photo.CGImage options:@{}], nil, ALL).firstObject;
  CHECK(o.isGS1DataCarrier && [o.payloadStringValue isEqual:@"010401234512345621A%B"] && [o.symbology isEqual:VNBarcodeSymbologyDataMatrix], @"%@", o);
  photo = picture(CGSizeMake(460, 160), ^{ draw(PDF417, 24, 40, 4); });
  VNBarcodeObservation *stacked = scan([[VNImageRequestHandler alloc] initWithCGImage:photo.CGImage options:@{}], nil, ALL).firstObject;
  CIPDF417CodeDescriptor *rows = (id)stacked.barcodeDescriptor;
  CHECK([stacked.payloadStringValue isEqual:@"A"] && [stacked.symbology isEqual:VNBarcodeSymbologyPDF417], @"%@", stacked);
  CHECK([rows isKindOfClass:CIPDF417CodeDescriptor.class] && rows.rowCount == 5 && rows.columnCount == 2 && !rows.isCompact);
  CIDataMatrixCodeDescriptor *d = (id)o.barcodeDescriptor;
  CHECK([d isKindOfClass:CIDataMatrixCodeDescriptor.class] && d.rowCount == 12 && d.columnCount == 26 && d.eccVersion == CIDataMatrixCodeECCVersion200 && d.errorCorrectedPayload.length == 16);
  CHECK(near(o.topLeft, CGPointMake(60 / 300.0, 1 - 40 / 200.0), 0.01) && near(o.bottomRight, CGPointMake((60 + 6 * 26) / 300.0, 1 - (40 + 6 * 12) / 200.0), 0.01), @"%@", o);
}

// A camera's picture lies on its side; what is found is told of the picture as one looks at it.
static void buffers(void) {
  UIImage *upright = picture(CGSizeMake(320, 480), ^{ [qr(@"upright", 5) drawAtPoint:CGPointMake(20, 30)]; });
  size_t w = 480, h = 320;
  CVPixelBufferRef b = NULL;
  NSDictionary *how = @{(id)kCVPixelBufferIOSurfacePropertiesKey : @{}};
  CHECK(CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, (__bridge CFDictionaryRef)how, &b) == kCVReturnSuccess);
  UInt8 *plain = calloc(320 * 480, 4);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(plain, 320, 480, 8, 320 * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(c, CGRectMake(0, 0, 320, 480), upright.CGImage);
  CGContextRelease(c);
  CGColorSpaceRelease(rgb);
  CVPixelBufferLockBaseAddress(b, 0);
  UInt8 *y = CVPixelBufferGetBaseAddressOfPlane(b, 0), *u = CVPixelBufferGetBaseAddressOfPlane(b, 1);
  // To be turned by 90 degrees clockwise when it is shown (kCGImagePropertyOrientationRight).
  for (size_t r = 0; r < h; r++)
    for (size_t x = 0; x < w; x++) y[r * CVPixelBufferGetBytesPerRowOfPlane(b, 0) + x] = plain[(x * 320 + (319 - r)) * 4];
  memset(u, 128, CVPixelBufferGetBytesPerRowOfPlane(b, 1) * h / 2);
  CVPixelBufferUnlockBaseAddress(b, 0);
  free(plain);
  VNSequenceRequestHandler *sequence = [VNSequenceRequestHandler new];
  __block int called = 0;
  VNDetectBarcodesRequest *r = [[VNDetectBarcodesRequest alloc] initWithCompletionHandler:^(VNRequest *q, NSError *e) {
    called += !e && q.results.count == 1;
  }];
  NSError *error = nil;
  CHECK([sequence performRequests:@[ r ] onCVPixelBuffer:b orientation:kCGImagePropertyOrientationRight error:&error] && called == 1, @"%@", error);
  VNBarcodeObservation *o = r.results.firstObject;
  CGPoint p = VNImagePointForNormalizedPoint(o.topLeft, 320, 480);
  CHECK([o.payloadStringValue isEqual:@"upright"] && near(p, CGPointMake(25, 480 - 35), 2), @"%@ %@", o, NSStringFromCGPoint(p));
  // The same without the turn: the code is read, and its corner is where it is in the buffer.
  CHECK([sequence performRequests:@[ r ] onCVPixelBuffer:b error:&error] && called == 2);
  p = VNImagePointForNormalizedPoint([r.results.firstObject topLeft], 480, 320);
  CHECK(near(p, CGPointMake(35, 25), 2), @"%@", NSStringFromCGPoint(p));
  // As an image of Core Image, with the colours of the planes.
  CIImage *image = [CIImage imageWithCVPixelBuffer:b];
  CHECK(CGRectEqualToRect(image.extent, CGRectMake(0, 0, 480, 320)));
  UInt8 px[4];
  [[CIContext context] render:image toBitmap:px rowBytes:4 bounds:CGRectMake(470, 10, 1, 1) format:kCIFormatRGBA8 colorSpace:NULL];
  CHECK(px[0] > 250 && px[1] > 250 && px[2] > 250 && px[3] == 255, @"%d %d %d", px[0], px[1], px[2]);
  CVPixelBufferRelease(b);

  NSData *png = UIImagePNGRepresentation(upright);
  CHECK(scan([[VNImageRequestHandler alloc] initWithData:png options:@{}], nil, ALL).count == 1);
  NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"code.png"]];
  [png writeToURL:file atomically:YES];
  CHECK(scan([[VNImageRequestHandler alloc] initWithURL:file options:@{}], nil, ALL).count == 1);
  VNImageRequestHandler *none = [[VNImageRequestHandler alloc] initWithData:[@"no picture" dataUsingEncoding:NSUTF8StringEncoding] options:@{}];
  CHECK(![none performRequests:@[ [VNDetectBarcodesRequest new] ] error:&error] && error.code == VNErrorInvalidImage, @"%@", error);
}

static void sheets(void) {
  UIImage *desk = picture(CGSizeMake(500, 700), ^{
    [[UIColor colorWithWhite:0.25 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, 500, 700));
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(90, 110)];
    [p addLineToPoint:CGPointMake(400, 80)];
    [p addLineToPoint:CGPointMake(440, 560)];
    [p addLineToPoint:CGPointMake(70, 600)];
    [p closePath];
    [[UIColor colorWithWhite:0.95 alpha:1] setFill];
    [p fill];
    [@"Invoice 2041" drawAtPoint:CGPointMake(130, 160) withAttributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:28]}];
    [@"Two chairs and a table" drawAtPoint:CGPointMake(130, 220) withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:18]}];
  });
  __block VNRectangleObservation *sheet = nil;
  VNDetectRectanglesRequest *r = [[VNDetectRectanglesRequest alloc] initWithCompletionHandler:^(VNRequest *q, NSError *e) { sheet = q.results.firstObject; }];
  CHECK([[[VNImageRequestHandler alloc] initWithCGImage:desk.CGImage options:@{}] performRequests:@[ r ] error:nil]);
  CHECK(r.results.count == 1 && near(sheet.topLeft, CGPointMake(90 / 500.0, 1 - 110 / 700.0), 0.004) && near(sheet.topRight, CGPointMake(400 / 500.0, 1 - 80 / 700.0), 0.004) &&
        near(sheet.bottomRight, CGPointMake(440 / 500.0, 1 - 560 / 700.0), 0.004) && near(sheet.bottomLeft, CGPointMake(70 / 500.0, 1 - 600 / 700.0), 0.004), @"%@", r.results);
  r.minimumSize = 0.9;  // it is smaller
  CHECK([[[VNImageRequestHandler alloc] initWithCGImage:desk.CGImage options:@{}] performRequests:@[ r ] error:nil] && !r.results.count);
  CIDetector *d = [CIDetector detectorOfType:CIDetectorTypeRectangle context:nil options:@{CIDetectorAccuracy : CIDetectorAccuracyHigh}];
  CIRectangleFeature *f = (CIRectangleFeature *)[d featuresInImage:[CIImage imageWithCGImage:desk.CGImage]].firstObject;
  CHECK([f.type isEqual:CIFeatureTypeRectangle] && near(f.topLeft, CGPointMake(90, 590), 2) && near(f.bottomRight, CGPointMake(440, 140), 2), @"%@", f);
}

static void detector(void) {
  CIDetector *d = [CIDetector detectorOfType:CIDetectorTypeQRCode context:[CIContext context] options:@{CIDetectorAccuracy : CIDetectorAccuracyHigh}];
  CIImage *image = [[CIImage imageWithCGImage:counter().CGImage] imageByApplyingTransform:CGAffineTransformMakeTranslation(1000, 50)];
  NSArray<CIFeature *> *all = [d featuresInImage:image];
  CIQRCodeFeature *q = (CIQRCodeFeature *)all.firstObject;
  CHECK(all.count == 1 && [q isKindOfClass:[CIQRCodeFeature class]] && [q.type isEqual:CIFeatureTypeQRCode] && [q.messageString hasSuffix:@"caf\u00e9"], @"%@", all);
  CHECK(near(CGPointMake(CGRectGetMidX(q.bounds), CGRectGetMidY(q.bounds)), CGPointMake(1000 + QR_AT.x, 50 + 800 - QR_AT.y), 3), @"%@", NSStringFromCGRect(q.bounds));
  CHECK(q.symbolDescriptor.errorCorrectionLevel == CIQRCodeErrorCorrectionLevelM && q.symbolDescriptor.symbolVersion >= 2);
  CHECK(![CIDetector detectorOfType:@"nonsense" context:nil options:nil]);
  CHECK([[CIDetector detectorOfType:CIDetectorTypeFace context:nil options:nil] featuresInImage:image].count == 0);
}

// What is not there says so, as a request that fails.
static void missing(void) {
  UIImage *photo = counter();
  VNImageRequestHandler *h = [[VNImageRequestHandler alloc] initWithCGImage:photo.CGImage options:@{}];
  __block NSError *told = nil;
  VNRecognizeTextRequest *text = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:^(VNRequest *r, NSError *e) { told = e; }];
  text.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
  VNDetectFaceRectanglesRequest *faces = [VNDetectFaceRectanglesRequest new];
  VNDetectBarcodesRequest *codes = [VNDetectBarcodesRequest new];
  codes.symbologies = @[ VNBarcodeSymbologyQR, VNBarcodeSymbologyMicroPDF417 ];
  NSError *error = nil;
  BOOL all = [h performRequests:@[ text, faces, codes ] error:&error];
  CHECK(!all && error.code == VNErrorUnsupportedRequest && [told isEqual:error], @"%@", error);
  CHECK(!text.results && !faces.results && codes.results.count == 1);
  [codes cancel];
  CHECK(![h performRequests:@[ codes ] error:&error] && error.code == VNErrorRequestCancelled, @"%@", error);
  VNDetectBarcodesRequest *copy = [codes copy];
  CHECK([copy.symbologies isEqual:codes.symbologies] && copy.revision == VNDetectBarcodesRequestRevision4);
  VNCircle *c = [VNGeometryUtils boundingCircleForPoints:@[ [[VNPoint alloc] initWithX:0 y:0], [[VNPoint alloc] initWithX:4 y:0], [[VNPoint alloc] initWithX:2 y:1] ] error:nil];
  CHECK(fabs(c.radius - 2) < 1e-9 && fabs(c.center.x - 2) < 1e-9 && [c containsPoint:VNPoint.zeroPoint]);
}

@interface CounterController : UIViewController
@end
@implementation CounterController {
  UIImageView *_photo;
  UILabel *_label;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor systemBackgroundColor];
  _photo = [[UIImageView alloc] initWithImage:counter()];
  _photo.frame = CGRectMake(20, 60, 360, 480);
  _label = [[UILabel alloc] initWithFrame:CGRectMake(20, 600, 360, 120)];
  _label.numberOfLines = 0;
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:@"Scan" forState:UIControlStateNormal];
  b.frame = CGRectMake(20, 550, 360, 44);
  [b addTarget:self action:@selector(scan) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_photo];
  [self.view addSubview:_label];
  [self.view addSubview:b];
}
- (void)scan {
  CGImageRef image = CGImageRetain(_photo.image.CGImage);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    VNDetectBarcodesRequest *r = [[VNDetectBarcodesRequest alloc] initWithCompletionHandler:^(VNRequest *q, NSError *e) {
      dispatch_async(dispatch_get_main_queue(), ^{ [self show:q.results]; });
    }];
    [[[VNImageRequestHandler alloc] initWithCGImage:image options:@{}] performRequests:@[ r ] error:nil];
    CGImageRelease(image);
  });
}
- (void)show:(NSArray<VNBarcodeObservation *> *)all {
  NSMutableArray *lines = [NSMutableArray array];
  CGAffineTransform t = CGAffineTransformMake(360, 0, 0, -480, 0, 480);
  for (VNBarcodeObservation *o in all) {
    [lines addObject:o.payloadStringValue];
    CGMutablePathRef p = CGPathCreateMutable();
    const CGPoint corners[4] = {o.topLeft, o.topRight, o.bottomRight, o.bottomLeft};
    CGPathAddLines(p, &t, corners, 4);
    CGPathCloseSubpath(p);
    CAShapeLayer *l = [CAShapeLayer layer];
    l.path = p, l.fillColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.3].CGColor, l.strokeColor = UIColor.systemGreenColor.CGColor, l.lineWidth = 3;
    CGPathRelease(p);
    [_photo.layer addSublayer:l];
  }
  _label.text = [lines componentsJoinedByString:@"\n"];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [CounterController new];
  [self.window makeKeyAndVisible];
  // Not here: it takes seconds, a minute under emulation, and the main thread has a screen to show.
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const struct { const char *name; void (*run)(void); } PARTS[] = {
        {"images", images}, {"characters", characters}, {"buffers", buffers}, {"sheets", sheets}, {"detector", detector}, {"missing", missing}};
    for (size_t i = 0; i < sizeof PARTS / sizeof *PARTS; i++) {
      @autoreleasepool { PARTS[i].run(); }
      NSLog(@"vision: did %s", PARTS[i].name);  // check.py waits for one after the other
    }
    NSLog(failed ? @"vision: %d failed" : @"vision passed", failed);
  });
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
