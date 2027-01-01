// QR codes and rectangles are looked for (Scan.h). Faces and text are not: their detectors are there and find nothing.
#import "Barcode_Private.h"
#import "Foundation/Foundation_Private.h"

#define NAME(n) NSString *const n = @ #n;
NAME(CIDetectorTypeFace) NAME(CIDetectorTypeRectangle) NAME(CIDetectorTypeQRCode) NAME(CIDetectorTypeText)
NAME(CIDetectorAccuracy) NAME(CIDetectorAccuracyLow) NAME(CIDetectorAccuracyHigh) NAME(CIDetectorTracking) NAME(CIDetectorMinFeatureSize)
NAME(CIDetectorMaxFeatureCount) NAME(CIDetectorNumberOfAngles) NAME(CIDetectorImageOrientation) NAME(CIDetectorEyeBlink) NAME(CIDetectorSmile)
NAME(CIDetectorFocalLength) NAME(CIDetectorAspectRatio) NAME(CIDetectorReturnSubFeatures)
// UNDOCUMENTED: what the strings say.
NSString *const CIFeatureTypeFace = @"Face", *const CIFeatureTypeRectangle = @"Rectangle", *const CIFeatureTypeQRCode = @"QRCode", *const CIFeatureTypeText = @"Text";

static CGRect around(const CGPoint p[4]) {
  CGFloat x0 = p[0].x, x1 = x0, y0 = p[0].y, y1 = y0;
  for (int i = 1; i < 4; i++) x0 = MIN(x0, p[i].x), x1 = MAX(x1, p[i].x), y0 = MIN(y0, p[i].y), y1 = MAX(y1, p[i].y);
  return CGRectMake(x0, y0, x1 - x0, y1 - y0);
}

@implementation CIFeature
- (NSString *)type { return @""; }
- (CGRect)bounds { return CGRectZero; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; %@>", self.class, self, NSStringFromCGRect(self.bounds)]; }
@end
@implementation CIFaceFeature
@synthesize bounds;
- (NSString *)type { return CIFeatureTypeFace; }
@end

#define CORNERS \
  -(CGPoint)topLeft { return _corner[0]; } \
  -(CGPoint)topRight { return _corner[1]; } \
  -(CGPoint)bottomRight { return _corner[2]; } \
  -(CGPoint)bottomLeft { return _corner[3]; } \
  -(CGRect)bounds { return around(_corner); }
@implementation CIRectangleFeature { @public CGPoint _corner[4]; }
CORNERS
- (NSString *)type { return CIFeatureTypeRectangle; }
@end
@implementation CITextFeature { @public CGPoint _corner[4]; }
CORNERS
- (NSString *)type { return CIFeatureTypeText; }
- (NSArray *)subFeatures { return nil; }
@end
@implementation CIQRCodeFeature { @public CGPoint _corner[4]; NSString *_text; CIQRCodeDescriptor *_code; }
CORNERS
+ (BOOL)supportsSecureCoding { return YES; }
- (NSString *)type { return CIFeatureTypeQRCode; }
- (NSString *)messageString { return _text; }
- (CIQRCodeDescriptor *)symbolDescriptor { return _code; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (instancetype)initWithCoder:(NSCoder *)d {
  self = [super init];
  _text = [d decodeObjectOfClass:[NSString class] forKey:@"message"];
  _code = [d decodeObjectOfClass:[CIQRCodeDescriptor class] forKey:@"code"];
  for (int i = 0; i < 4; i++) {
    _corner[i].x = [d decodeDoubleForKey:[NSString stringWithFormat:@"x%d", i]];
    _corner[i].y = [d decodeDoubleForKey:[NSString stringWithFormat:@"y%d", i]];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e {
  [e encodeObject:_text forKey:@"message"];
  [e encodeObject:_code forKey:@"code"];
  for (int i = 0; i < 4; i++) {
    [e encodeDouble:_corner[i].x forKey:[NSString stringWithFormat:@"x%d", i]];
    [e encodeDouble:_corner[i].y forKey:[NSString stringWithFormat:@"y%d", i]];
  }
}
@end

@implementation CIDetector { NSString *_type; NSDictionary *_options; }
+ (CIDetector *)detectorOfType:(NSString *)type context:(CIContext *)context options:(NSDictionary *)options {
  if (![@[ CIDetectorTypeFace, CIDetectorTypeRectangle, CIDetectorTypeQRCode, CIDetectorTypeText ] containsObject:type ?: @""]) return nil;
  CIDetector *d = [self new];
  d->_type = [type copy], d->_options = [options copy];
  return d;
}
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image { return [self featuresInImage:image options:nil]; }
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image options:(NSDictionary *)options {
  if ([_type isEqual:CIDetectorTypeFace] || [_type isEqual:CIDetectorTypeText]) {
    apx_gap([_type isEqual:CIDetectorTypeFace] ? "CIDetector: faces are not found" : "CIDetector: text is not found");
    return @[];
  }
  long w = 0, h = 0;
  NSData *gray = image ? apx_gray_of_image(image, &w, &h) : nil;
  if (!gray) return @[];
  CGRect e = CGRectIntegral(image.extent);
  NSMutableArray *all = [NSMutableArray array];
#define PLACE(to, from) for (int i = 0; i < 4; i++) (to)[i] = CGPointMake(e.origin.x + (from)[i].x, e.origin.y + h - (from)[i].y)
  if ([_type isEqual:CIDetectorTypeQRCode]) {
    ApxCode *codes = apx_codes_find(gray.bytes, (int)w, (int)h, APX_CODE_QR);
    for (ApxCode *c = codes; c; c = c->next) {
      CIQRCodeFeature *f = [CIQRCodeFeature new];
      PLACE(f->_corner, c->corner);
      f->_text = apx_code_text(c);
      f->_code = (CIQRCodeDescriptor *)apx_code_descriptor(c);
      [all addObject:f];
    }
    apx_codes_free(codes);
    return all;
  }
  id size = _options[CIDetectorMinFeatureSize], count = _options[CIDetectorMaxFeatureCount], ratio = options[CIDetectorAspectRatio] ?: _options[CIDetectorAspectRatio];
  double want = [ratio doubleValue];  // width by height
  if (want > 1) want = 1 / want;
  // UNDOCUMENTED: how near the ratio must be, and what is looked for without one; one rectangle, unless more are asked for.
  ApxQuadRules rules = {want > 0 ? want * 0.8 : 0.2, want > 0 ? MIN(1, want * 1.25) : 1, size ? [size doubleValue] : 0.2, 30, 0};
  int most = MIN(MAX(count ? [count intValue] : 1, 1), 256);
  ApxQuad *found = calloc((size_t)most, sizeof *found);
  int n = apx_quads_find(gray.bytes, (int)w, (int)h, &rules, found, most);
  for (int k = 0; k < n; k++) {
    CIRectangleFeature *f = [CIRectangleFeature new];
    PLACE(f->_corner, found[k].corner);
    [all addObject:f];
  }
  free(found);
  return all;
}
@end
