// The requests. Barcodes and rectangles are looked for with the code in frameworks/CoreImage/Scan*.c; every other request answers that it
// is not supported, and names itself as a gap.
#import "VNObservation_Private.h"

// ---- Barcodes ----
static NSArray<VNBarcodeSymbology> *readable(void) {
  return @[
    VNBarcodeSymbologyAztec, VNBarcodeSymbologyDataMatrix, VNBarcodeSymbologyPDF417, VNBarcodeSymbologyCode39, VNBarcodeSymbologyCode39Checksum, VNBarcodeSymbologyCode39FullASCII,
    VNBarcodeSymbologyCode39FullASCIIChecksum, VNBarcodeSymbologyCode93, VNBarcodeSymbologyCode128, VNBarcodeSymbologyEAN8, VNBarcodeSymbologyEAN13,
    VNBarcodeSymbologyI2of5, VNBarcodeSymbologyI2of5Checksum, VNBarcodeSymbologyITF14, VNBarcodeSymbologyQR, VNBarcodeSymbologyUPCE, VNBarcodeSymbologyCodabar
  ];
}
static const char LETTERS39[] = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-. $/+%";
static NSString *without_check39(NSString *s) {  // nil when the last letter is none
  if (s.length < 2) return nil;
  long sum = 0;
  for (NSUInteger i = 0; i < s.length; i++) {
    const char *at = strchr(LETTERS39, [s characterAtIndex:i]);
    if (!at || !*at) return nil;
    if (i + 1 == s.length) return sum % 43 == at - LETTERS39 ? [s substringToIndex:i] : nil;
    sum += at - LETTERS39;
  }
  return nil;
}
static NSString *full39(NSString *s) {  // two letters for the characters that Code 39 has not (ISO/IEC 16388, annex)
  NSMutableString *out = [NSMutableString string];
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i], n = i + 1 < s.length ? [s characterAtIndex:i + 1] : 0;
    if ((c == '$' || c == '%' || c == '/' || c == '+') && n >= 'A' && n <= 'Z') {
      static const char percent[] = "\x1B\x1C\x1D\x1E\x1F;<=>?[\\]^_{|}~\x7F\0@`\x7F\x7F\x7F";
      if (c == '/' && n > 'O' && n != 'Z') return nil;
      c = c == '$' ? n - 'A' + 1 : c == '+' ? n - 'A' + 'a' : c == '/' ? (n == 'Z' ? ':' : n - 'A' + '!') : (unichar)percent[n - 'A'];
      i++;
    } else if (c == '$' || c == '%' || c == '+') return nil;
    [out appendString:[NSString stringWithCharacters:&c length:1]];
  }
  return out;
}
static BOOL checked10(NSString *s) {  // GS1's check digit
  int sum = 0;
  for (NSUInteger i = 0; i < s.length; i++) sum += ([s characterAtIndex:s.length - 1 - i] - '0') * (i % 2 ? 3 : 1);
  return s.length > 1 && sum % 10 == 0;
}
// The name under which a code is reported, of those that were asked for. UNDOCUMENTED: which one, when several fit.
static VNBarcodeSymbology name_of(int kind, NSString **text, NSSet *asked) {
#define ASKED(n) [asked containsObject:VNBarcodeSymbology##n]
  NSString *s = *text;
  switch (kind) {
    case APX_CODE_QR: return VNBarcodeSymbologyQR;
    case APX_CODE_MATRIX: return VNBarcodeSymbologyDataMatrix;
    case APX_CODE_PDF417: return VNBarcodeSymbologyPDF417;
    case APX_CODE_AZTEC: return VNBarcodeSymbologyAztec;
    case APX_CODE_128: return VNBarcodeSymbologyCode128;
    case APX_CODE_93: return VNBarcodeSymbologyCode93;
    case APX_CODE_EAN13: return VNBarcodeSymbologyEAN13;
    case APX_CODE_EAN8: return VNBarcodeSymbologyEAN8;
    case APX_CODE_UPCE: return VNBarcodeSymbologyUPCE;
    case APX_CODE_CODABAR: return VNBarcodeSymbologyCodabar;
    case APX_CODE_ITF:
      if (ASKED(ITF14) && s.length == 14 && checked10(s)) return VNBarcodeSymbologyITF14;
      if (ASKED(I2of5)) return VNBarcodeSymbologyI2of5;
      return ASKED(I2of5Checksum) && checked10(s) ? VNBarcodeSymbologyI2of5Checksum : nil;
    case APX_CODE_39: {
      if (ASKED(Code39)) return VNBarcodeSymbologyCode39;
      NSString *plain = without_check39(s), *full;
      if (ASKED(Code39Checksum) && plain) return *text = plain, VNBarcodeSymbologyCode39Checksum;
      if (ASKED(Code39FullASCIIChecksum) && plain && (full = full39(plain))) return *text = full, VNBarcodeSymbologyCode39FullASCIIChecksum;
      if (ASKED(Code39FullASCII) && (full = full39(s))) return *text = full, VNBarcodeSymbologyCode39FullASCII;
      return nil;
    }
  }
  return nil;
}
static CGPoint place(ApxDot p, long w, long h) { return CGPointMake(p.x / w, 1 - p.y / h); }

@implementation VNDetectBarcodesRequest
@dynamic results;
+ (NSArray<VNBarcodeSymbology> *)supportedSymbologies { return readable(); }
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  _symbologies = readable();
  return self;
}
- (void)setRevision:(NSUInteger)revision {
  super.revision = revision;
  _symbologies = readable();
}
- (NSArray<VNBarcodeSymbology> *)supportedSymbologiesAndReturnError:(NSError **)error { return readable(); }
- (NSArray *)_apxResultsOf:(ApxVisionPicture *)picture error:(NSError **)error {
  NSDictionary<NSString *, NSNumber *> *kinds = @{
    VNBarcodeSymbologyQR : @(APX_CODE_QR), VNBarcodeSymbologyAztec : @(APX_CODE_AZTEC), VNBarcodeSymbologyDataMatrix : @(APX_CODE_MATRIX),
    VNBarcodeSymbologyPDF417 : @(APX_CODE_PDF417), VNBarcodeSymbologyCode128 : @(APX_CODE_128), VNBarcodeSymbologyCode93 : @(APX_CODE_93), VNBarcodeSymbologyEAN13 : @(APX_CODE_EAN13), VNBarcodeSymbologyEAN8 : @(APX_CODE_EAN8),
    VNBarcodeSymbologyUPCE : @(APX_CODE_UPCE), VNBarcodeSymbologyCodabar : @(APX_CODE_CODABAR), VNBarcodeSymbologyITF14 : @(APX_CODE_ITF),
    VNBarcodeSymbologyI2of5 : @(APX_CODE_ITF), VNBarcodeSymbologyI2of5Checksum : @(APX_CODE_ITF), VNBarcodeSymbologyCode39 : @(APX_CODE_39),
    VNBarcodeSymbologyCode39Checksum : @(APX_CODE_39), VNBarcodeSymbologyCode39FullASCII : @(APX_CODE_39), VNBarcodeSymbologyCode39FullASCIIChecksum : @(APX_CODE_39)
  };
  unsigned wanted = 0;
  for (VNBarcodeSymbology s in _symbologies) {
    if (!kinds[s]) apx_gap([NSString stringWithFormat:@"Vision: barcodes of the kind %@ are not read", s].UTF8String);
    wanted |= kinds[s].unsignedIntValue;
  }
  if (!wanted) return @[];
  long w = 0, h = 0;
  NSData *gray = [picture gray:self.regionOfInterest width:&w height:&h error:error];
  if (!gray) return nil;
  NSMutableArray *all = [NSMutableArray array];
  NSSet *asked = [NSSet setWithArray:_symbologies];
  ApxCode *codes = apx_codes_find(gray.bytes, (int)w, (int)h, wanted);
  for (ApxCode *c = codes; c; c = c->next) {
    NSString *text = apx_code_text(c);
    VNBarcodeSymbology name = name_of(c->kind, &text, asked);
    if (!name) continue;
    VNBarcodeObservation *o = [VNBarcodeObservation rectangleObservationWithRequestRevision:self.revision topLeft:place(c->corner[0], w, h)
        topRight:place(c->corner[1], w, h) bottomRight:place(c->corner[2], w, h) bottomLeft:place(c->corner[3], w, h)];
    o->_symbology = name, o->_payloadStringValue = text, o->_payloadData = [NSData dataWithBytes:c->message length:c->length];
    o->_barcodeDescriptor = apx_code_descriptor(c), o->_isGS1DataCarrier = c->gs1, o->_isColorInverted = c->inverted;
    [all addObject:o];
  }
  apx_codes_free(codes);
  return all;
}
@end

// ---- Rectangles ----
@implementation VNDetectRectanglesRequest
@dynamic results;
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  // UNDOCUMENTED: the greatest ratio. The documentation says 0.5, as for the least one, with which only one shape would be found.
  _minimumAspectRatio = 0.5, _maximumAspectRatio = 1, _quadratureTolerance = 30, _minimumSize = 0.2, _minimumConfidence = 0, _maximumObservations = 1;
  return self;
}
- (NSArray *)_apxResultsOf:(ApxVisionPicture *)picture error:(NSError **)error {
  long w = 0, h = 0;
  NSData *gray = [picture gray:self.regionOfInterest width:&w height:&h error:error];
  if (!gray) return nil;
  ApxQuadRules rules = {_minimumAspectRatio, _maximumAspectRatio, _minimumSize, _quadratureTolerance, _minimumConfidence};
  int most = _maximumObservations ? (int)MIN(_maximumObservations, 256u) : 256;  // UNDOCUMENTED: that 0 means all
  ApxQuad *found = calloc((size_t)most, sizeof *found);
  int n = apx_quads_find(gray.bytes, (int)w, (int)h, &rules, found, most);
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < n; i++) {
    const ApxDot *p = found[i].corner;
    VNRectangleObservation *o = [VNRectangleObservation rectangleObservationWithRequestRevision:self.revision topLeft:place(p[0], w, h)
        topRight:place(p[1], w, h) bottomRight:place(p[2], w, h) bottomLeft:place(p[3], w, h)];
    o->_confidence = (VNConfidence)found[i].confidence;
    [all addObject:o];
  }
  free(found);
  return all;
}
@end

// ---- The others ----
#define REQUEST(name, ...) @implementation name @dynamic results; __VA_ARGS__ @end
#define NONE(what) do { NSError *e_ = apx_vision_missing(what); if (error) *error = e_; } while (0)
REQUEST(VNCalculateImageAestheticsScoresRequest)
REQUEST(VNDetectAnimalBodyPoseRequest)
REQUEST(VNDetectDocumentSegmentationRequest)
REQUEST(VNDetectFaceCaptureQualityRequest)
REQUEST(VNDetectFaceRectanglesRequest)
REQUEST(VNDetectHorizonRequest)
REQUEST(VNDetectHumanRectanglesRequest)
REQUEST(VNDetectTextRectanglesRequest)
REQUEST(VNGenerateAttentionBasedSaliencyImageRequest)
REQUEST(VNGenerateForegroundInstanceMaskRequest)
REQUEST(VNGenerateImageFeaturePrintRequest)
REQUEST(VNGenerateObjectnessBasedSaliencyImageRequest)
REQUEST(VNGeneratePersonInstanceMaskRequest)
REQUEST(VNGenerateOpticalFlowRequest)
REQUEST(VNHomographicImageRegistrationRequest)
REQUEST(VNTranslationalImageRegistrationRequest)
@implementation VNImageRegistrationRequest @end
@implementation VNClassifyImageRequest
@dynamic results;
+ (NSArray *)knownClassificationsForRevision:(NSUInteger)revision error:(NSError **)error { NONE(@"VNClassifyImageRequest"); return nil; }
- (NSArray *)supportedIdentifiersAndReturnError:(NSError **)error { NONE(@"VNClassifyImageRequest"); return nil; }
@end
@implementation VNRecognizeAnimalsRequest
@dynamic results;
+ (NSArray *)knownAnimalIdentifiersForRevision:(NSUInteger)revision error:(NSError **)error { NONE(@"VNRecognizeAnimalsRequest"); return nil; }
- (NSArray *)supportedIdentifiersAndReturnError:(NSError **)error { NONE(@"VNRecognizeAnimalsRequest"); return nil; }
@end
@implementation VNDetectContoursRequest
@dynamic results;
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  _contrastAdjustment = 2, _contrastPivot = @0.5, _detectsDarkOnLight = YES, _maximumImageDimension = 512;
  return self;
}
- (BOOL)detectDarkOnLight { return _detectsDarkOnLight; }
- (void)setDetectDarkOnLight:(BOOL)on { _detectsDarkOnLight = on; }
@end
@implementation VNDetectFaceLandmarksRequest
@dynamic results;
+ (BOOL)revision:(NSUInteger)revision supportsConstellation:(VNRequestFaceLandmarksConstellation)c { return c != VNRequestFaceLandmarksConstellation76Points || revision == 3; }
@end
#define JOINTS(name) \
  @implementation name \
  @dynamic results; \
  +(NSArray *)supportedJointNamesForRevision : (NSUInteger)revision error : (NSError **)error { NONE(@ #name); return nil; } \
  +(NSArray *)supportedJointsGroupNamesForRevision : (NSUInteger)revision error : (NSError **)error { NONE(@ #name); return nil; }
JOINTS(VNDetectHumanBodyPoseRequest) @end
JOINTS(VNDetectHumanHandPoseRequest)
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  _maximumHandCount = 2;
  return self;
}
@end
@implementation VNRecognizeTextRequest
@dynamic results;
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  _recognitionLanguages = @[ @"en-US" ], _customWords = @[], _usesLanguageCorrection = YES;  // UNDOCUMENTED: the language
  return self;
}
- (NSArray *)supportedRecognitionLanguagesAndReturnError:(NSError **)error { NONE(@"VNRecognizeTextRequest"); return nil; }
+ (NSArray *)supportedRecognitionLanguagesForTextRecognitionLevel:(VNRequestTextRecognitionLevel)level revision:(NSUInteger)revision error:(NSError **)error {
  NONE(@"VNRecognizeTextRequest");
  return nil;
}
@end

@implementation VNStatefulRequest
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler { return [self initWithFrameAnalysisSpacing:kCMTimeZero completionHandler:handler]; }
- (instancetype)initWithFrameAnalysisSpacing:(CMTime)spacing completionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  _frameAnalysisSpacing = spacing;
  return self;
}
- (NSInteger)minimumLatencyFrameCount { return 1; }
@end
JOINTS(VNDetectHumanBodyPose3DRequest)
- (instancetype)init { return [self initWithCompletionHandler:nil]; }
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler { return [super initWithCompletionHandler:handler]; }
@end
@implementation VNCoreMLModel
+ (instancetype)modelForMLModel:(MLModel *)model error:(NSError **)error {  // no such object can be made here, unless by an app's own copy of Core ML
  apx_gap("Vision: VNCoreMLModel (there is no Core ML)");
  if (error) *error = [NSError errorWithDomain:VNErrorDomain code:VNErrorInvalidModel userInfo:@{NSLocalizedDescriptionKey:@"There is no Core ML that could use this model."}];
  return nil;
}
@end
@implementation VNCoreMLRequest
- (instancetype)initWithModel:(VNCoreMLModel *)model { return [self initWithModel:model completionHandler:nil]; }
- (instancetype)initWithModel:(VNCoreMLModel *)model completionHandler:(VNRequestCompletionHandler)handler {
  if ((self = [super initWithCompletionHandler:handler])) _model = model;
  return self;
}
@end
@implementation VNDetectTrajectoriesRequest
@dynamic results;
- (instancetype)initWithFrameAnalysisSpacing:(CMTime)spacing trajectoryLength:(NSInteger)length completionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithFrameAnalysisSpacing:spacing completionHandler:handler];
  _trajectoryLength = length;
  return self;
}
@end
@implementation VNGeneratePersonSegmentationRequest
@dynamic results;
- (instancetype)initWithFrameAnalysisSpacing:(CMTime)spacing completionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithFrameAnalysisSpacing:spacing completionHandler:handler];
  _outputPixelFormat = kCVPixelFormatType_OneComponent8;
  return self;
}
- (NSArray *)supportedOutputPixelFormatsAndReturnError:(NSError **)error { NONE(@"VNGeneratePersonSegmentationRequest"); return nil; }
@end
REQUEST(VNTrackHomographicImageRegistrationRequest)
REQUEST(VNTrackOpticalFlowRequest)
REQUEST(VNTrackTranslationalImageRegistrationRequest)

@implementation VNTrackingRequest
- (NSUInteger)supportedNumberOfTrackersAndReturnError:(NSError **)error { NONE(NSStringFromClass(self.class)); return 0; }
@end
@implementation VNTrackObjectRequest
- (instancetype)initWithDetectedObjectObservation:(VNDetectedObjectObservation *)o { return [self initWithDetectedObjectObservation:o completionHandler:nil]; }
- (instancetype)initWithDetectedObjectObservation:(VNDetectedObjectObservation *)o completionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  self.inputObservation = o;
  return self;
}
@end
@implementation VNTrackRectangleRequest
- (instancetype)initWithRectangleObservation:(VNRectangleObservation *)o { return [self initWithRectangleObservation:o completionHandler:nil]; }
- (instancetype)initWithRectangleObservation:(VNRectangleObservation *)o completionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  self.inputObservation = o;
  return self;
}
@end

@implementation VNTargetedImageRequest  // the picture is not needed: what compares it is not there
#define TARGETED(one, type) \
  -(instancetype)one : (type)image options : (NSDictionary *)options completionHandler : (VNRequestCompletionHandler)handler { return [self initWithCompletionHandler:handler]; } \
  -(instancetype)one : (type)image orientation : (CGImagePropertyOrientation)o options : (NSDictionary *)options completionHandler : (VNRequestCompletionHandler)handler { \
    return [self initWithCompletionHandler:handler]; \
  }
TARGETED(initWithTargetedCGImage, CGImageRef)
TARGETED(initWithTargetedCIImage, CIImage *)
TARGETED(initWithTargetedCVPixelBuffer, CVPixelBufferRef)
TARGETED(initWithTargetedCMSampleBuffer, CMSampleBufferRef)
TARGETED(initWithTargetedImageData, NSData *)
TARGETED(initWithTargetedImageURL, NSURL *)
@end
